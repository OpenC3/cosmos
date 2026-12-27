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

from datetime import UTC, datetime

from openc3.packets.packet import Packet
from openc3.utilities.cmd_log import _build_cmd_output_string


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

    # @param config [PacketConfig] Packet configuration to use to access the
    #  commands
    def __init__(self, config, system):
        self.config = config
        self.system = system

    # (see PacketConfig#warnings)
    def warnings(self):
        return self.config.warnings

    # @return [Array<String>] The command target names (excluding UNKNOWN)
    def target_names(self):
        result = list(self.config.commands.keys())
        if "UNKNOWN" in result:
            result.remove("UNKNOWN")
        return result

    # @param target_name [String] The target name
    # @return [Hash<packet_name=>Packet>] Hash of the command packets for the given
    #   target name keyed by the packet name
    def packets(self, target_name):
        target_packets = self.config.commands.get(target_name.upper(), None)
        if target_packets is None:
            raise RuntimeError(f"Command target '{target_name.upper()}' does not exist (packets lookup)")
        return target_packets

    # @param target_name [String] The target name
    # @param packet_name [String] The packet name. Must be a defined packet name
    #   and not 'LATEST'.
    # @return [Packet] The command packet for the given target and packet name
    def packet(self, target_name, packet_name):
        target_packets = self.packets(target_name)
        packet = target_packets.get(packet_name.upper(), None)
        if packet is None:
            raise RuntimeError(
                f"Command packet '{target_name.upper()} {packet_name.upper()}' does not exist (packet lookup)"
            )
        return packet

    # @param target_name (see #packet)
    # @param packet_name (see #packet)
    # @return [Array<PacketItem>] The command parameters for the given target and packet name
    def params(self, target_name, packet_name):
        return self.packet(target_name, packet_name).sorted_items

    # Identifies an unknown buffer of data as a defined command and sets the
    # commands's data to the given buffer. Identifying a command uses the fields
    # marked as ID_PARAMETER to identify if the buffer passed represents the
    # command defined. Incorrectly sized buffers are still processed but an
    # error is logged.
    #
    # Note: Subsequent requests for the command (using packet) will return
    # an uninitialized copy of the command. Thus you must use the return value
    # of this method.
    #
    # Note: this method does not increment received_count and it should be
    # incremented externally if needed.
    #
    # @param (see #identify_tlm!)
    # @return (see #identify_tlm!)
    def identify(self, packet_data, target_names=None, subpackets=False):
        identified_packet = None

        if target_names is None:
            target_names = self.target_names()

        for target_name in target_names:
            target_name = str(target_name).upper()
            target_packets = None
            try:
                target_packets = self.packets(target_name)
            except Exception:
                # No commands for this target
                continue

            if (not subpackets and self.cmd_unique_id_mode(target_name)) or (
                subpackets and self.cmd_subpacket_unique_id_mode(target_name)
            ):
                # Iterate through the packets and see if any represent the buffer
                for _, packet in target_packets.items():
                    if subpackets:
                        if not packet.subpacket:
                            continue
                    else:
                        if packet.subpacket:
                            continue
                    if packet.identify(packet_data):  # Handles virtual
                        identified_packet = packet
                        break
            else:
                # Do a lookup to quickly identify the packet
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

    # Returns a copy of the specified command packet with the parameters
    # initialized to the given params values.
    #
    # Note: this method does not increment received_count and it should be
    # incremented externally if needed.
    #
    # @param target_name (see #packet)
    # @param packet_name (see #packet)
    # @param params [Hash<param_name=>param_value>] Parameter items to override
    #   in the given command.
    # @param range_checking [Boolean] Whether to perform range checking on the
    #   passed in parameters.
    # @param raw [Boolean] Indicates whether or not to run conversions on command parameters
    # @param check_required_params [Boolean] Indicates whether or not to check
    #   that the required command parameters are present
    def build_cmd(
        self,
        target_name,
        packet_name,
        params=None,
        range_checking=True,
        raw=False,
        check_required_params=True,
    ):
        if params is None:
            params = {}
        target_upcase = target_name.upper()
        packet_upcase = packet_name.upper()

        # Inline packet lookup to avoid redundant .upper() calls through method chain
        target_packets = self.config.commands.get(target_upcase)
        if target_packets is None:
            raise RuntimeError(f"Command target '{target_upcase}' does not exist (build_cmd)")
        pkt = target_packets.get(packet_upcase)
        if pkt is None:
            raise RuntimeError(f"Command packet '{target_upcase} {packet_upcase}' does not exist (build_cmd)")

        # Use deep_copy to avoid shared item modifications affecting the template
        # This is critical for variable_bit_size items where handle_write_variable_bit_size
        # modifies item.bit_offset and item.array_size during writes
        command = pkt.deep_copy()

        # Restore the command's buffer to a zeroed string of defined length
        # This will undo any side effects from earlier commands that may have altered the size
        # of the buffer
        command.buffer = bytearray(b"\x00" * command.defined_length)

        # Set time, parameters, and restore defaults
        command.received_time = datetime.now(UTC)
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

    def native_cmd(self, command: Packet, range_checking: bool = True) -> Packet:
        """Translate a command COSMOS generated for an ontology into the target's own command.

        Args:
            command: Command returned by build_cmd.
            range_checking: Whether to range check the target's own command too.

        Returns:
            The target's own command, which is the same one if it isn't translated.

        Raises:
            ValueError: If a parameter isn't supported by the target or is out of range.
        """
        ontology_command = self.config.ontology_commands.get(command.target_name, {}).get(command.packet_name)
        if ontology_command is None:
            return command

        native = self.packet(command.target_name, ontology_command.native_name)
        # Raw only applies to the ontology command, since the other one gets converted values
        return self.build_cmd(
            command.target_name,
            ontology_command.native_name,
            ontology_command.translate(command, native),
            range_checking,
        )

    # Formatted version of a command
    def format(self, packet, ignored_parameters=None):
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

    def build_cmd_output_string(self, target_name, cmd_name, cmd_params, raw=False, packet=None):
        method_name = "cmd_raw" if raw else "cmd"
        target_name = target_name if target_name else "UNKNOWN"
        cmd_name = cmd_name if cmd_name else "UNKNOWN"
        packet_hash = packet.as_json() if packet else {}
        return _build_cmd_output_string(method_name, target_name, cmd_name, cmd_params, packet_hash)

    # Returns whether the given command is hazardous. Commands are hazardous
    # if they are marked hazardous overall or if any of their hardardous states
    # are set. Thus any given parameter values are first applied to the command
    # and then checked for hazardous states.
    #
    # @param command [Packet] The command to check for hazardous
    def cmd_pkt_hazardous(self, command):
        if command.hazardous:
            return (True, command.hazardous_description)

        # Check each item for hazardous states
        for item_name, item_def in command.items.items():
            if item_def.hazardous:
                state_name = command.read(item_name)
                # Nominally the command.read will return a valid state_name
                # If it doesn't, the if check will fail and we'll fall through to
                # the bottom where we return [false, nil] which means this
                # command is not hazardous.
                if item_def.hazardous.get(state_name) is not None:
                    return (True, item_def.hazardous[state_name])

        return (False, None)

    # Returns whether the given command is hazardous. Commands are hazardous
    # if they are marked hazardous overall or if any of their hardardous states
    # are set. Thus any given parameter values are first applied to the command
    # and then checked for hazardous states.
    #
    # @param target_name (see #packet)
    # @param packet_name (see #packet)
    # @param params (see #build_cmd)
    def cmd_hazardous(self, target_name, packet_name, params=None):
        # Build a command without range checking, perform conversions, and don't
        # check required parameters since we're not actually using the command.
        if params is None:
            params = {}
        return self.cmd_pkt_hazardous(self.build_cmd(target_name, packet_name, params, False, False, False))

    def all(self):
        return self.config.commands

    def dynamic_add_packet(self, packet, affect_ids=False):
        self.config.dynamic_add_packet(packet, "COMMAND", affect_ids=affect_ids)

    def cmd_unique_id_mode(self, target_name):
        return self.config.cmd_unique_id_mode.get(target_name.upper())

    def cmd_subpacket_unique_id_mode(self, target_name):
        return self.config.cmd_subpacket_unique_id_mode.get(target_name.upper())

    def _set_parameters(self, command, params, range_checking):
        # Identify length fields that are auto-managed by variable_bit_size arrays
        # These should not be written directly - the array write will auto-update them
        auto_length_fields = set()
        for item in command.sorted_items:
            if item.variable_bit_size:
                auto_length_fields.add(item.variable_bit_size["length_item_name"].upper())

        for item_name, value in params.items():
            item_upcase = item_name.upper()

            # Skip auto-managed length fields - they will be set when the array is written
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
                                # Raw commands report missing value maps
                                raise ValueError(
                                    f"Command parameter '{command.target_name} {command.packet_name} {item_upcase}' = {value} not one of {', '.join(map(str, item.states.values()))}"
                                )
                            else:
                                # Normal commands report missing state maps
                                raise ValueError(
                                    f"Command parameter '{command.target_name} {command.packet_name} {item_upcase}' = {value} not one of {', '.join(item.states.keys())}"
                                )

                # Only range check if we have a min, max and not a string default value
                minimum = item.minimum
                maximum = item.maximum
                # Perform Range Check on command parameter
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

            # Update parameter in command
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

    def _check_required_params(self, command, given_item_names):
        # Script Runner could call this command with only some parameters
        # so make sure any required parameters were actually passed in.
        for item_name, item_def in command.items.items():
            if item_def.required and item_name not in given_item_names:
                raise ValueError(
                    f"Required command parameter '{command.target_name} {command.packet_name} {item_name}' not given"
                )
