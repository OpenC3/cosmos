# Copyright 2026 OpenC3, Inc.
# All Rights Reserved.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
# See LICENSE.md for more details.

# This file may also be used under the terms of a commercial license
# if purchased from OpenC3, Inc.

from typing import Any

from openc3.packets.packet_item_limits import PacketItemLimits
from openc3.utilities.logger import Logger


class LimitsParser:
    # self.param parser [ConfigParser] Configuration parser
    # self.param packet [Packet] The current packet
    # self.param cmd_or_tlm [String] Whether this is a command or telemetry packet
    # self.param item [PacketItem] The packet item to create limits on
    # self.param warnings [Array<String>] Array of string warnings which will be
    #   appended with any warnings found case parsing the limits:
    @classmethod
    def parse(cls, parser, packet, cmd_or_tlm, item, warnings):
        if item.states:
            raise parser.error("Items with STATE can't define LIMITS")

        parser = LimitsParser(parser)
        parser.verify_parameters(cmd_or_tlm)
        return parser.create_limits(packet, item, warnings)

    def __init__(self, parser):
        self.parser = parser

    # self.param cmd_or_tlm [String] Whether this is a command or telemetry packet
    def verify_parameters(self, cmd_or_tlm):
        if cmd_or_tlm == "Command":
            raise self.parser.error("LIMITS only applies to telemetry items")

        if self._change_limits():
            self.usage = "LIMITS <LIMITS SET> <PERSISTENCE> <ENABLED/DISABLED> <SEQUENCE/CHANGE/STATIC> <RED/YELLOW> <SEQUENCE STEP (Optional)>"
            self.parser.verify_num_parameters(5, 6, self.usage)
        else:
            self.usage = "LIMITS <LIMITS SET> <PERSISTENCE> <ENABLED/DISABLED> <RED LOW LIMIT or NONE> <YELLOW LOW LIMIT or NONE> <YELLOW HIGH LIMIT or NONE> <RED HIGH LIMIT or NONE> <GREEN LOW LIMIT (Optional)> <GREEN HIGH LIMIT (Optional)>"
            self.parser.verify_num_parameters(7, 9, self.usage)

    # self.param packet [Packet] The packet the item should be added to
    def create_limits(self, packet, item, warnings):
        if self._change_limits():
            return self._create_change_limits(packet, item)

        if item.limits.change_type:
            raise self.parser.error(
                f"Item {item.name} already has {item.limits.change_type} limits and can't also define numeric LIMITS",
                self.usage,
            )

        # Parse everything before changing the item so an error doesn't leave it partially updated
        limits_set = self._get_limits_set()
        values = self._get_values()
        enabled = self._get_enabled()
        persistence = self._get_persistence()

        first_set = item.limits.values is None
        self._initialize_limits_values(item)
        if not first_set:
            self._ensure_consistency_with_previous_set(packet, item, warnings)

        # Remove first so a redefined set moves to the end, keeping the sets in
        # the order they were last defined (see _ensure_consistency_with_previous_set)
        item.limits.values.pop(limits_set, None)
        item.limits.values[limits_set] = values
        item.limits.enabled = enabled
        item.limits.persistence_setting = persistence
        item.limits.persistence_count = 0

        packet.update_limits_items_cache(item)
        return limits_set

    # Whether the LIMITS keyword defines change limits (SEQUENCE, CHANGE, or STATIC)
    # rather than numeric limits
    def _change_limits(self):
        params = self.parser.parameters
        return len(params) > 3 and params[3].upper() in PacketItemLimits.CHANGE_TYPES

    def _create_change_limits(self, packet, item):
        limits_set = self._get_limits_set()
        change_type = self.parser.parameters[3].upper()
        if limits_set != "DEFAULT":
            raise self.parser.error(f"{change_type} limits can only be defined in the DEFAULT limits set", self.usage)
        if item.limits.values is not None or item.limits.change_type:
            raise self.parser.error(f"Item {item.name} already has LIMITS defined", self.usage)

        if change_type == "SEQUENCE" and item.array_size is not None:
            raise self.parser.error("SEQUENCE limits can't be applied to array items", self.usage)
        if change_type == "SEQUENCE" and item.data_type not in ["INT", "UINT", "FLOAT", "DERIVED"]:
            raise self.parser.error(
                "SEQUENCE limits can only be applied to INT, UINT, FLOAT, or DERIVED items", self.usage
            )

        change_color = self.parser.parameters[4].upper()
        if change_color not in PacketItemLimits.CHANGE_COLORS:
            raise self.parser.error(f"{change_type} limits color must be RED or YELLOW", self.usage)

        sequence_step = self._get_sequence_step(change_type)

        item.limits.change_type = change_type
        item.limits.change_color = change_color
        item.limits.sequence_step = sequence_step
        item.limits.enabled = self._get_enabled()
        item.limits.persistence_setting = self._get_persistence()

        packet.update_limits_items_cache(item)
        return limits_set

    def _get_sequence_step(self, change_type):
        params = self.parser.parameters
        if len(params) < 6:
            return 1
        if change_type != "SEQUENCE":
            raise self.parser.error("Only SEQUENCE limits take a step parameter", self.usage)

        try:
            step = int(params[5])
        except ValueError as error:
            raise self.parser.error("SEQUENCE step must be an integer", self.usage) from error
        if step == 0:
            raise self.parser.error("SEQUENCE step can't be zero", self.usage)
        return step

    def _initialize_limits_values(self, item: Any) -> None:
        """Initialize the item's limits values if this is its first limits set.

        An item doesn't have to define the DEFAULT limits set. An item without
        limits for the current limits set (or DEFAULT) has no limits state.

        Args:
            item: The packet item getting limits
        """
        if item.limits.values is None:
            item.limits.values = {}

    def _ensure_consistency_with_previous_set(self, packet: Any, item: Any, warnings: list[str]) -> None:
        """Warn if this limits set's enable or persistence differs from the previous set's.

        Every LIMITS line sets the item's single enabled and persistence setting, so
        the current settings came from the most recently defined limits set.

        Args:
            packet: The packet containing the item
            item: The packet item getting limits
            warnings: List of warnings to append to
        """
        limits_set = self._get_limits_set()
        other_sets = [name for name in item.limits.values if name != limits_set]
        if not other_sets:
            return
        previous_set = other_sets[-1]

        msg = f"TELEMETRY Item {packet.target_name} {packet.packet_name} {item.name} {limits_set} limits _TYPE_ setting conflict with {previous_set}"
        # XOR our setting with the items current setting
        # If it returns True then we have a mismatch and log the error
        if self._get_enabled() ^ item.limits.enabled:
            warnings.append(msg.replace("_TYPE_", "enable"))
            Logger.warn(warnings[-1])
        if item.limits.persistence_setting != self._get_persistence():
            warnings.append(msg.replace("_TYPE_", "persistence"))
            Logger.warn(warnings[-1])

    def _get_limits_set(self):
        return self.parser.parameters[0].upper()

    def _get_persistence(self):
        try:
            return int(self.parser.parameters[1])
        except ValueError as error:
            raise self.parser.error("Persistence must be an integer.", self.usage) from error

    def _get_enabled(self):
        enabled = self.parser.parameters[2].upper()
        if enabled != "ENABLED" and enabled != "DISABLED":
            raise self.parser.error("Initial LIMITS state must be ENABLED or DISABLED.", self.usage)
        return enabled == "ENABLED"

    def _get_values(self):
        values = self._get_red_yellow_values()
        return values + self._get_green_values(values)

    def _get_red_yellow_values(self):
        params = self.parser.parameters
        red_low = self._get_red_yellow_value(params[3], "red low")
        yellow_low = self._get_red_yellow_value(params[4], "yellow low")
        yellow_high = self._get_red_yellow_value(params[5], "yellow high")
        red_high = self._get_red_yellow_value(params[6], "red high")
        self._check_values(red_low, yellow_low, yellow_high, red_high)
        return [red_low, yellow_low, yellow_high, red_high]

    @staticmethod
    def _parse_limit(value: str) -> int | float:
        """Keep integer thresholds exact beyond the precision of a float.

        Args:
            value: A numeric LIMITS parameter.

        Returns:
            An integer outside ±2**53 for decimal integer input, otherwise a float.

        Raises:
            ValueError: If the parameter is not numeric.
        """
        try:
            integer = int(value)
        except ValueError:
            return float(value)
        return integer if abs(integer) > 2**53 else float(value)

    def _get_red_yellow_value(self, value: str, name: str) -> int | float | None:
        """Convert a red or yellow limit, which can be NIL, NULL, or NONE to leave the limit undefined.

        Args:
            value: The limit value from the configuration
            name: The limit name used in the error message

        Returns:
            The limit or None if it is undefined

        Raises:
            ConfigParser.Error: If the value isn't a number or NIL, NULL, or NONE
        """
        if str(value).upper() in PacketItemLimits.NIL_LIMITS_VALUES:
            return None
        try:
            return self._parse_limit(value)
        except ValueError as error:
            raise self.parser.error(
                f"Invalid {name} limit value. Limits can be integers, floats, or NONE.",
                self.usage,
            ) from error

    def _check_values(self, *values: float | None) -> None:
        """Verify the limits values, raising a configuration error if they are invalid.

        Args:
            *values: The red low, yellow low, yellow high, red high, and optional
                green low and green high limits

        Raises:
            ConfigParser.Error: If the limits are invalid
        """
        try:
            PacketItemLimits.check_values(*values)
        except ValueError as error:
            raise self.parser.error(str(error), self.usage) from error

    def _get_green_values(self, red_yellow: list[int | float | None]) -> list[int | float]:
        """Parse optional green limits and check them against the other limits.

        Args:
            red_yellow: Red and yellow limits, including any undefined values.

        Returns:
            Both green limits or an empty list if omitted.

        Raises:
            ConfigParser.Error: If the pair is incomplete, nonnumeric, or out of range.
        """
        params = self.parser.parameters
        # Since our initial parameter check verifies between 7 and 9 we do a
        # special check for 8 parameters which is an error
        if len(params) == 8:
            raise self.parser.error("Must give both a green low and green high value.", self.usage)
        if len(params) != 9:
            return []

        try:
            err = "green low"
            green_low = self._parse_limit(params[7])
            err = "green high"
            green_high = self._parse_limit(params[8])
        except ValueError as error:
            raise self.parser.error(
                f"Invalid {err} limit value. Limits can be integers or floats.",
                self.usage,
            ) from error

        self._check_values(*red_yellow, green_low, green_high)
        return [green_low, green_high]
