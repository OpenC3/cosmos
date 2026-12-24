# Copyright 2026 OpenC3, Inc.
# All Rights Reserved.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
# See LICENSE.md for more details.
#
# This file may also be used under the terms of a commercial license
# if purchased from OpenC3, Inc.
#
# A portion of this file was funded by Blue Origin Enterprises, L.P.
# See https://github.com/OpenC3/cosmos/pull/1953 and https://github.com/OpenC3/cosmos/pull/1963

from __future__ import annotations

from datetime import datetime, timezone
from typing import TYPE_CHECKING, Any, TypeGuard

from openc3.accessors.binary_accessor import BinaryAccessor
from openc3.utilities.cmd_log import _build_cmd_output_string


if TYPE_CHECKING:
    from openc3.packets.packet import Packet
    from openc3.packets.packet_config import PacketConfig
    from openc3.packets.packet_item import PacketItem
    from openc3.system.system import System


class Commands:
    """Commands uses PacketConfig to parse the command and telemetry
    configuration files. It contains all the knowledge of which command packets
    exist in the system and how to access them. This class is the API layer
    which other classes use to access commands.

    This should not be confused with the Api module which implements the JSON
    API that is used by tools when accessing the Server. The Api module always
    provides Ruby primitives where the PacketConfig class can return actual
    Packet or PacketItem objects. While there are some overlapping methods between
    the two, these are separate interfaces into the system."""

    LATEST_PACKET_NAME = "LATEST"

    def __init__(self, config: PacketConfig, system: System | type[System] | None) -> None:
        """Creates the command API layer for a packet configuration.

        Args:
            config: Packet configuration to use to access the commands.
            system: The System which owns these commands.
        """
        self.config = config
        self.system = system

    def warnings(self) -> list[str]:
        """Returns the warnings generated while parsing the packet configuration.

        Returns:
            The warning messages.
        """
        return self.config.warnings

    def target_names(self) -> list[str]:
        """Returns the names of the targets which have commands.

        Returns:
            The command target names, excluding UNKNOWN.
        """
        result = list(self.config.commands.keys())
        if "UNKNOWN" in result:
            result.remove("UNKNOWN")
        return result

    def packets(self, target_name: str) -> dict[str, Packet]:
        """Returns the command packets for a target.

        Args:
            target_name: The target name.

        Returns:
            The target's command packets keyed by packet name.

        Raises:
            RuntimeError: If the target does not exist.
        """
        target_packets = self.config.commands.get(target_name.upper(), None)
        if target_packets is None:
            raise RuntimeError(f"Command target '{target_name.upper()}' does not exist (packets lookup)")
        return target_packets

    def packet(self, target_name: str, packet_name: str) -> Packet:
        """Returns a command packet.

        Args:
            target_name: The target name.
            packet_name: The packet name. Must be a defined packet name and not 'LATEST'.

        Returns:
            The command packet for the given target and packet name.

        Raises:
            RuntimeError: If the target or packet does not exist.
        """
        target_packets = self.packets(target_name)
        packet = target_packets.get(packet_name.upper(), None)
        if packet is None:
            raise RuntimeError(
                f"Command packet '{target_name.upper()} {packet_name.upper()}' does not exist (packet lookup)"
            )
        return packet

    def params(self, target_name: str, packet_name: str) -> list[PacketItem]:
        """Returns the parameters of a command.

        Args:
            target_name: The target name.
            packet_name: The packet name. Must be a defined packet name and not 'LATEST'.

        Returns:
            The command parameters for the given target and packet name.

        Raises:
            RuntimeError: If the target or packet does not exist.
        """
        return self.packet(target_name, packet_name).sorted_items

    def identify(
        self, packet_data: bytes | bytearray | None, target_names: list[str] | None = None, subpackets: bool = False
    ) -> Packet | None:
        """Identifies an unknown buffer of data as a defined command.

        Uses the fields marked as ID_PARAMETER to identify the command and sets
        the command's data to the given buffer. Incorrectly sized buffers are
        still processed but an error is logged.

        Subsequent requests for the command (using packet) return an
        uninitialized copy, so use the return value of this method. This does
        not increment received_count, which should be incremented externally if
        needed.

        Args:
            packet_data: The binary packet data to identify.
            target_names: Targets to search. Defaults to all command targets.
            subpackets: Whether to match only subpackets instead of only packets.

        Returns:
            A copy of the identified command, or None if nothing matched.

        Raises:
            TypeError: If packet_data is None and a target has a catchall command.
            VariableBitSizeError: If a length field in the data claims more data
                than there is.
        """
        identified_packet = None

        if target_names is None:
            target_names = self.target_names()

        for target_name in target_names:
            target_name = str(target_name).upper()
            target_packets = None
            try:
                target_packets = self.packets(target_name)
            except Exception:
                continue

            if (not subpackets and self.cmd_unique_id_mode(target_name)) or (
                subpackets and self.cmd_subpacket_unique_id_mode(target_name)
            ):
                for _, packet in target_packets.items():
                    if subpackets:
                        if not packet.subpacket:
                            continue
                    else:
                        if packet.subpacket:
                            continue
                    # Returns False for virtual packets
                    if packet.identify(packet_data):
                        identified_packet = packet
                        break
            else:
                packet = None
                for _, target_packet in target_packets.items():
                    if target_packet.virtual:
                        continue
                    if subpackets:
                        if not target_packet.subpacket:
                            continue
                    else:
                        if target_packet.subpacket:
                            continue
                    packet = target_packet
                    break
                if packet:
                    key = packet.read_id_values(packet_data)
                    if subpackets:
                        id_values = self.config.cmd_subpacket_id_value_hash[target_name]
                    else:
                        id_values = self.config.cmd_id_value_hash[target_name]
                    identified_packet = id_values.get(repr(key))
                    if identified_packet is None:
                        identified_packet = id_values.get("CATCHALL")

            if identified_packet is not None:
                identified_packet = identified_packet.clone()
                identified_packet.received_time = None
                identified_packet.stored = False
                identified_packet.extra = None
                identified_packet.buffer = packet_data
                break

        return identified_packet

    def build_cmd(
        self,
        target_name: str,
        packet_name: str,
        params: dict[str, Any] | None = None,
        range_checking: bool = True,
        raw: bool = False,
        check_required_params: bool = True,
    ) -> Packet:
        """Returns a copy of a command initialized with the given parameters.

        This does not increment received_count, which should be incremented
        externally if needed.

        Args:
            target_name: The target name.
            packet_name: The packet name. Must be a defined packet name and not 'LATEST'.
            params: Parameter values to override in the command. Values for
                length fields named by VARIABLE_BIT_SIZE are ignored because
                they are derived from the variable sized data.
            range_checking: Whether to range check the given parameters.
            raw: Whether to write the parameters without running conversions.
            check_required_params: Whether to check that the required parameters
                are given.

        Returns:
            The built command.

        Raises:
            RuntimeError: If the target or packet does not exist.
            ValueError: If a required parameter is not given, a given parameter
                does not exist, or a value is out of range, not a valid state,
                or can't be written.
        """
        if params is None:
            params = {}
        target_upcase = target_name.upper()
        packet_upcase = packet_name.upper()

        # Inlines packet() to avoid its redundant upper calls
        target_packets = self.config.commands.get(target_upcase)
        if target_packets is None:
            raise RuntimeError(f"Command target '{target_upcase}' does not exist (build_cmd)")
        pkt = target_packets.get(packet_upcase)
        if pkt is None:
            raise RuntimeError(f"Command packet '{target_upcase} {packet_upcase}' does not exist (build_cmd)")

        # Writing a variable_bit_size item modifies the packet's items, which clone
        # would share with the template
        command = pkt.deep_copy()
        # Identified commands are clones, so writing them can leave the template's offsets shifted
        for item in command.sorted_items:
            if item.parent_item is None:
                item.bit_offset = item.original_bit_offset

        buffer = self._buffer_with_length_defaults(command)
        command.buffer = bytearray(command.defined_length) if buffer is None else buffer
        if buffer is None:
            self._write_given_lengths(command, params)

        command.received_time = datetime.now(timezone.utc)
        command.stored = False
        command.extra = None
        command.given_values = params
        # Check required parameters before writing defaults. A required
        # parameter's default is never used, so it shouldn't be able to
        # cause an error that hides the missing parameter.
        if check_required_params:
            self._check_required_params(command, [name.upper() for name in params])
        command.restore_defaults(command.buffer_no_copy(), list(params.keys()))
        command.raw = raw

        self._set_parameters(command, params, range_checking)

        return command

    def format(self, packet: Packet, ignored_parameters: list[str] | None = None) -> str:
        """Formats a command as the script call which would send it.

        Args:
            packet: The command to format.
            ignored_parameters: Names of parameters to leave out.

        Returns:
            The formatted command.
        """
        if ignored_parameters is None:
            ignored_parameters = []
        if packet.raw:
            items = packet.read_all("RAW")
            raw = True
        else:
            items = packet.read_all("FORMATTED")
            raw = False
        items = [item for item in items if item[0] not in ignored_parameters]
        items_dict = {item[0]: item[1] for item in items}
        return self.build_cmd_output_string(packet.target_name, packet.packet_name, items_dict, raw, packet)

    def build_cmd_output_string(
        self,
        target_name: str | None,
        cmd_name: str | None,
        cmd_params: dict[str, Any] | None,
        raw: bool = False,
        packet: Packet | None = None,
    ) -> str:
        """Builds the script call which would send a command.

        Args:
            target_name: The target name. UNKNOWN if not given.
            cmd_name: The command name. UNKNOWN if not given.
            cmd_params: The parameter values to include.
            raw: Whether to format the call as cmd_raw instead of cmd.
            packet: The command, used to format values by type and hide
                obfuscated ones.

        Returns:
            The formatted command.
        """
        method_name = "cmd_raw" if raw else "cmd"
        target_name = target_name if target_name else "UNKNOWN"
        cmd_name = cmd_name if cmd_name else "UNKNOWN"
        packet_hash = packet.as_json() if packet else {}
        return _build_cmd_output_string(method_name, target_name, cmd_name, cmd_params, packet_hash)

    def cmd_pkt_hazardous(self, command: Packet) -> tuple[bool, str | None]:
        """Returns whether a command is hazardous.

        A command is hazardous if it is marked hazardous overall or if any of its
        parameters are set to a hazardous state.

        Args:
            command: The command to check.

        Returns:
            Whether the command is hazardous, and the hazardous description if any.
        """
        if command.hazardous:
            return (True, command.hazardous_description)

        for item_name, item_def in command.items.items():
            if item_def.hazardous:
                state_name = command.read(item_name)
                if item_def.hazardous.get(state_name) is not None:
                    return (True, item_def.hazardous[state_name])

        return (False, None)

    def cmd_hazardous(
        self, target_name: str, packet_name: str, params: dict[str, Any] | None = None
    ) -> tuple[bool, str | None]:
        """Returns whether a command is hazardous.

        A command is hazardous if it is marked hazardous overall or if any of its
        parameters are set to a hazardous state.

        Args:
            target_name: The target name.
            packet_name: The packet name. Must be a defined packet name and not 'LATEST'.
            params: Parameter values to apply before checking (see build_cmd).

        Returns:
            Whether the command is hazardous, and the hazardous description if any.

        Raises:
            RuntimeError: If the target or packet does not exist.
            ValueError: If a parameter does not exist or can't be written.
        """
        if params is None:
            params = {}
        # The command is never sent, so skip the range and required checks
        return self.cmd_pkt_hazardous(self.build_cmd(target_name, packet_name, params, False, False, False))

    def all(self) -> dict[str, dict[str, Packet]]:
        """Returns every command.

        Returns:
            The command packets keyed by target name, then packet name.
        """
        return self.config.commands

    def dynamic_add_packet(self, packet: Packet, affect_ids: bool = False) -> None:
        """Adds a command to the packet configuration at runtime.

        Args:
            packet: The command to add.
            affect_ids: Whether to also use the command to identify packets.
        """
        self.config.dynamic_add_packet(packet, "COMMAND", affect_ids=affect_ids)

    def cmd_unique_id_mode(self, target_name: str) -> bool | None:
        """Returns whether a target's commands must be identified one by one.

        This is needed when they don't all share the same ID field layout.

        Args:
            target_name: The target name.

        Returns:
            True if they must be checked one by one, or None if it was never set
            for the target.
        """
        return self.config.cmd_unique_id_mode.get(target_name.upper())

    def cmd_subpacket_unique_id_mode(self, target_name: str) -> bool | None:
        """Returns whether a target's command subpackets must be identified one by one.

        This is needed when they don't all share the same ID field layout.

        Args:
            target_name: The target name.

        Returns:
            True if they must be checked one by one, or None if it was never set
            for the target.
        """
        return self.config.cmd_subpacket_unique_id_mode.get(target_name.upper())

    def _buffer_with_length_defaults(self, command: Packet) -> bytearray | None:
        """Returns a zeroed buffer with the length field defaults written.

        Setting the buffer and writing a variable sized item both read the item's
        current size from its length field, so a length of 0 can misplace data.

        Args:
            command: Deep copy of the command to build.

        Returns:
            The buffer, or None unless the defaults all describe the defined size
            of their item. Mixing correct lengths with zeros would misplace the
            items after a zero one.
        """
        if not self._zeroed_lengths_sized(command):
            return None

        length_items = []
        for item in self._variable_sized_items(command):
            length_item = command.items.get(item.variable_bit_size["length_item_name"].upper())
            if not self._plain_length(length_item) or length_item.write_conversion:
                return None
            if not isinstance(length_item.default, int) or length_item.default != self._defined_length(item):
                return None
            length_items.append(length_item)

        buffer = bytearray(command.defined_length)
        try:
            for length_item in length_items:
                command.write_item(length_item, length_item.default, "CONVERTED", buffer)
        except ValueError:
            # The default doesn't fit its field, which only matters if it ends up used
            return None
        return buffer

    def _write_given_lengths(self, command: Packet, params: dict[str, Any]) -> None:
        """Writes the length fields which won't get their default because they are given.

        They are written to describe the defined size of their item.

        Args:
            command: Deep copy of the command to build, with a zeroed buffer.
            params: The given parameters.
        """
        # Setting the buffer of a packet without a fixed size already moved its items
        # to fit lengths of 0
        if not command.fixed_size or not self._zeroed_lengths_sized(command):
            return

        given_names = [name.upper() for name in params]
        for item in self._variable_sized_items(command):
            length_name = item.variable_bit_size["length_item_name"].upper()
            length = self._defined_length(item)
            length_item = command.items.get(length_name)
            if length is None or length_name not in given_names or not self._plain_length(length_item):
                continue
            try:
                # RAW because a write conversion can depend on defaults not restored yet
                command.write_item(length_item, length, "RAW")
            except ValueError:
                # The defined size is larger than the field can hold, but the value may not be
                continue

    def _zeroed_lengths_sized(self, command: Packet) -> bool:
        """Returns whether item sizes come from lengths in the zeroed buffer.

        Args:
            command: The command to check.

        Returns:
            False if they come from a template or a text based accessor instead.
        """
        return command.template is None and isinstance(command.accessor, BinaryAccessor)

    def _variable_sized_items(self, command: Packet) -> list[PacketItem]:
        """Returns the items sized by a length field.

        Args:
            command: The command to search.

        Returns:
            The variable sized items, in packet order.
        """
        return [item for item in command.sorted_items if item.variable_bit_size and item.parent_item is None]

    def _plain_length(self, length_item: PacketItem | None) -> TypeGuard[PacketItem]:
        """Returns whether a number written to a length field early reads back unchanged.

        Early means before the command has its other defaults.

        Args:
            length_item: Length field of a variable sized item, if it exists.

        Returns:
            Whether it does.
        """
        if length_item is None or length_item.states or length_item.read_conversion:
            return False
        return not length_item.variable_bit_size and length_item.parent_item is None

    def _defined_length(self, item: PacketItem) -> int | None:
        """Returns the length field value for an item's defined size.

        Args:
            item: Item with a variable_bit_size.

        Returns:
            The length, or None if no length describes the defined size.
        """
        if item.data_type in ("INT", "UINT") and item.original_array_size is None:
            # QUIC length encoding, see BinaryAccessor.handle_write_variable_bit_size
            return {6: 0, 14: 1, 30: 2, 62: 3}.get(item.original_bit_size)

        defined_bits = item.original_bit_size if item.original_array_size is None else item.original_array_size
        length_bits = defined_bits - item.variable_bit_size["length_value_bit_offset"]
        length, remainder = divmod(length_bits, item.variable_bit_size["length_bits_per_count"])
        return length if length >= 0 and remainder == 0 else None

    def _set_parameters(self, command: Packet, params: dict[str, Any], range_checking: bool) -> None:
        """Writes the given parameter values to a command.

        Skips length fields, which are set by writing their variable sized item.

        Args:
            command: The command to write to.
            params: The parameter values to write.
            range_checking: Whether to range check the values.

        Raises:
            ValueError: If a parameter does not exist, or its value is out of
                range, not a valid state, or can't be written.
        """
        auto_length_fields = set()
        for item in command.sorted_items:
            if item.variable_bit_size:
                auto_length_fields.add(item.variable_bit_size["length_item_name"].upper())

        for item_name, value in params.items():
            item_upcase = item_name.upper()

            # Writing the variable sized item sets its length field
            if item_upcase in auto_length_fields:
                continue

            item = command.get_item(item_upcase)
            range_check_value = value

            if range_checking:
                if item.states:
                    # None never matches a state, like Ruby's nil.to_s ("") and unlike str(None) ("None")
                    state_name = "" if value is None else str(value).upper()
                    if item.states.get(state_name) is not None:
                        range_check_value = item.states[state_name]
                    else:
                        if value not in item.states.values():
                            if command.raw:
                                raise ValueError(
                                    f"Command parameter '{command.target_name} {command.packet_name} {item_upcase}' = {value} not one of {', '.join(map(str, item.states.values()))}"
                                )
                            else:
                                raise ValueError(
                                    f"Command parameter '{command.target_name} {command.packet_name} {item_upcase}' = {value} not one of {', '.join(item.states.keys())}"
                                )

                minimum = item.minimum
                maximum = item.maximum
                if (
                    minimum is not None
                    and maximum is not None
                    and not isinstance(item.default, str)
                    and (
                        isinstance(range_check_value, str) or range_check_value < minimum or range_check_value > maximum
                    )
                ):
                    if isinstance(range_check_value, str):
                        range_check_value = f"'{range_check_value}'"
                    raise ValueError(
                        f"Command parameter '{command.target_name} {command.packet_name} {item_upcase}' = {range_check_value} not in valid range of {minimum} to {maximum}"
                    )

            try:
                if command.raw:
                    command.write(item_upcase, value, "RAW")
                else:
                    command.write(item_upcase, value, "CONVERTED")
            except (ValueError, TypeError) as error:
                # Name the parameter since the accessor error doesn't. TypeError
                # is a bad value type like a non-list for an array parameter.
                raise ValueError(
                    f"Command parameter '{command.target_name} {command.packet_name} {item_upcase}': {error}"
                ) from error

    def _check_required_params(self, command: Packet, given_item_names: list[str]) -> None:
        """Checks that every required parameter was given.

        Args:
            command: The command to check.
            given_item_names: The upper case names of the given parameters.

        Raises:
            ValueError: If a required parameter was not given.
        """
        # Script Runner can send a command with only some of its parameters
        for item_name, item_def in command.items.items():
            if item_def.required and item_name not in given_item_names:
                raise ValueError(
                    f"Required command parameter '{command.target_name} {command.packet_name} {item_name}' not given"
                )
