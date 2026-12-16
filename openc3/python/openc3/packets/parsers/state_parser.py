# Copyright 2026 OpenC3, Inc.
# All Rights Reserved.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
# See LICENSE.md for more details.

# This file may also be used under the terms of a commercial license
# if purchased from OpenC3, Inc.

import sys
from typing import Any

from openc3.packets.packet_item import PacketItem
from openc3.utilities.extract import convert_to_value
from openc3.utilities.logger import Logger


class StateParser:
    COMMAND = "Command"
    TELEMETRY = "Telemetry"

    @classmethod
    def parse(cls, parser: Any, packet: Any, cmd_or_tlm: str, item: PacketItem, warnings: list[str]) -> None:
        """Parse a STATE keyword and add the state to the item.

        Args:
            parser: The configuration parser.
            packet: The current packet.
            cmd_or_tlm: Whether this is a Command or Telemetry packet.
            item: The packet item to create the state on.
            warnings: Appended with any warnings found while parsing.

        Raises:
            ConfigParser.Error: If the item has LIMITS (including custom limits)
                or UNITS, or the STATE parameters are invalid.
        """
        if item.limits_values or item.limits_change_type or item.limits_custom:
            raise parser.error("Items with LIMITS can't define STATE")
        if item.units:
            raise parser.error("Items with UNITS can't define STATE")

        state_parser = StateParser(parser)
        state_parser.verify_parameters(cmd_or_tlm)
        state_parser.create_state(packet, cmd_or_tlm, item, warnings)

    # self.param parser [ConfigParser] Configuration parser
    def __init__(self, parser):
        self.parser = parser

    def verify_parameters(self, cmd_or_tlm: str | None) -> None:
        """Verify the number of parameters of a STATE keyword.

        Command STATE takes optional HAZARDOUS or DISABLE_MESSAGES settings and
        telemetry STATE takes an optional color.

        Args:
            cmd_or_tlm: Whether this is a command or telemetry packet

        Raises:
            ConfigParser.Error: If the number of parameters is wrong
        """
        self.usage = "STATE <STATE NAME> <STATE VALUE> "
        if cmd_or_tlm == StateParser.COMMAND:
            self.usage += "<HAZARDOUS / DISABLE_MESSAGES (Optional)> <Hazardous Description (Optional)>"
            self.parser.verify_num_parameters(2, 4, self.usage)
        else:
            self.usage += f"<COLOR: {'/'.join(PacketItem.VALID_STATE_COLORS)} (Optional)>"
            self.parser.verify_num_parameters(2, 3, self.usage)

    # self.param packet [Packet] The current packet
    # self.param cmd_or_tlm [String] Whether this is a command or telemetry packet
    # self.param item [PacketItem] The packet item to create states on
    # self.param warnings [Array<String>] Array of string warnings which will be
    #   appended with any warnings found case parsing the limits:
    def create_state(self, packet, cmd_or_tlm, item, warnings):
        if item.states is None:
            item.states = {}

        # Intern since many items share the same state names
        state_name = sys.intern(self._get_state_name())
        self._check_for_duplicate_states(item, warnings)
        # Update states and states_by_value in place rather than reassigning
        # item.states, which rebuilds both dicts for every STATE line
        states = item.states
        value = self._get_state_value(item.data_type)
        if state_name in states:
            # Duplicate state (rare) so rebuild both dicts through the setter
            # to keep states_by_value consistent with other states sharing a value
            states[state_name] = value
            item.states = states
        else:
            states[state_name] = value
            item.states_by_value()[value] = state_name
        self._parse_additional_parameters(packet, cmd_or_tlm, item)

    def _get_state_name(self):
        return self.parser.parameters[0].upper()

    def _get_state_value(self, data_type):
        if data_type == "STRING" or data_type == "BLOCK":
            return self.parser.parameters[1]
        else:
            value = convert_to_value(self.parser.parameters[1])
            # Check if the value is a string, which indicates an error in parsing
            # except for 'ANY' which is a valid state value
            if isinstance(value, str) and value != "ANY":
                raise self.parser.error(
                    f"Invalid state value {value} for data type {data_type}.",
                    self.usage,
                )
            return value

    def _check_for_duplicate_states(self, item, warnings):
        if item.states.get(self._get_state_name()) is not None:
            msg = f"Duplicate state defined on line {self.parser.line_number}: {self.parser.line}"
            Logger.warn(msg)
            warnings.append(msg)

    def _parse_additional_parameters(self, packet, cmd_or_tlm, item):
        if not len(self.parser.parameters) > 2:
            return

        if cmd_or_tlm == StateParser.COMMAND:
            self._get_hazardous_or_disable_messages(item)
        else:
            self._get_state_colors(item)
            packet.update_limits_items_cache(item)

    def _get_hazardous_or_disable_messages(self, item):
        match self.parser.parameters[2].upper():
            case "HAZARDOUS":
                if item.hazardous is None:
                    item.hazardous = {}
                if len(self.parser.parameters) >= 4:
                    item.hazardous[self._get_state_name()] = self.parser.parameters[3]
                else:
                    item.hazardous[self._get_state_name()] = ""
            case "DISABLE_MESSAGES":
                if item.messages_disabled is None:
                    item.messages_disabled = {}
                item.messages_disabled[self._get_state_name()] = True
            case _:
                raise self.parser.error(
                    "HAZARDOUS or DISABLE_MESSAGES expected as third parameter for this line.",
                    self.usage,
                )

    def _get_state_colors(self, item: PacketItem) -> None:
        """Set the DEFAULT color of the current state from the STATE keyword.

        A state color enables limits on the item unless a LIMITS keyword has
        already set whether they are enabled.

        Args:
            item: The packet item with the state

        Raises:
            ConfigParser.Error: If the color is invalid
        """
        color = self.parser.parameters[2].upper()
        if color not in PacketItem.VALID_STATE_COLORS:
            raise self.parser.error(
                f"Invalid state color '{color}'. Must be one of {', '.join(PacketItem.VALID_STATE_COLORS)}.",
                self.usage,
            )

        # A LIMITS keyword sets whether limits are enabled
        if item.limits.state_colors is None:
            item.limits.enabled = True
        if item.state_colors is None:
            item.state_colors = {}
        item.state_colors[self._get_state_name()] = color
