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

import math
from typing import TYPE_CHECKING, Any

from openc3.config.config_parser import ConfigParser
from openc3.utilities.extract import convert_to_value, hex_to_byte_string


if TYPE_CHECKING:
    from openc3.conversions.conversion import Conversion
    from openc3.packets.packet import Packet
    from openc3.packets.packet_item import PacketItem


class OntologyParameter:
    """A native parameter which gets the value of an ontology parameter."""

    def __init__(self, name: str) -> None:
        """Create a mapping.

        Args:
            name: Name of the ontology parameter.
        """
        self.name = name
        # Applied to the ontology parameter's value
        self.write_conversion: Conversion | None = None


class OntologyCommand:
    """Translates an ontology command into the target's own command.

    PacketConfig creates these from the file the Ruby OntologyGenerator writes.
    spec/packets/ontology_command_examples.json has examples which the Ruby version must
    translate the same way.
    """

    def __init__(self, native_name: str) -> None:
        """Create a translation without any parameters.

        Args:
            native_name: Name of the native command.
        """
        self.native_name = native_name
        self._params: dict[str, Any] = {}

    def map_param(self, name: str, native_param_name: str) -> OntologyParameter:
        """Give a native parameter the value of an ontology parameter.

        Args:
            name: Name of the ontology parameter.
            native_param_name: Name of the native parameter.

        Returns:
            The parameter's mapping.
        """
        parameter = OntologyParameter(name)
        self._params[native_param_name] = parameter
        return parameter

    def set_param(self, native_param_name: str, value: Any) -> None:
        """Always give a native parameter the same value.

        Args:
            native_param_name: Name of the native parameter.
            value: Its value (see constant).
        """
        self._params[native_param_name] = value

    @staticmethod
    def constant(item: "PacketItem", text: str) -> Any:
        """Convert text from a configuration file to a value for a native parameter.

        Args:
            item: Native parameter.
            text: Its value in the file.

        Returns:
            The value, or the text if it isn't one the parameter's type can have.
        """
        if item.data_type in ("STRING", "BLOCK"):
            return hex_to_byte_string(text) if text.startswith(("0x", "0X")) else text
        if item.data_type == "BOOL":
            return ConfigParser.handle_true_false(text)
        return ConfigParser.handle_defined_constants(convert_to_value(text), item.data_type, item.bit_size)

    @staticmethod
    def coerce(value: Any, item: "PacketItem") -> Any:
        """Convert a value to the type of a native parameter.

        Args:
            value: Value for the parameter.
            item: Native parameter.

        Returns:
            The value to write.
        """
        # A write conversion can take any type, and needs the fraction of a number
        if item.write_conversion is not None:
            return value
        if item.data_type in ("INT", "UINT"):
            if isinstance(value, bool):
                return int(value)
            if isinstance(value, float):
                # Writing a float truncates it. This rounds halves away from zero like Ruby,
                # and round() rounds them to even.
                return int(math.copysign(math.floor(abs(value) + 0.5), value))
        elif item.data_type in ("STRING", "BLOCK") and not isinstance(value, (str, bytes, bytearray)):
            return str(value)
        return value

    def translate(self, command: "Packet", native: "Packet") -> dict[str, Any]:
        """Translate the parameters of an ontology command.

        Args:
            command: Ontology command from Commands.build_cmd.
            native: Definition of the native command.

        Returns:
            Parameters for the native command.

        Raises:
            ValueError: If a parameter the target doesn't support has another value than its default.
        """
        given_values = {name.upper(): value for name, value in (command.given_values or {}).items()}
        self._check_unsupported(command, given_values)

        params = {}
        for native_param_name, source in self._params.items():
            value = source
            if isinstance(source, OntologyParameter):
                value = self._read(source, command, given_values)
                if value is None:
                    continue
            params[native_param_name] = self.coerce(value, native.get_item(native_param_name))
        return params

    def _read(self, parameter: OntologyParameter, command: "Packet", given_values: dict[str, Any]) -> Any:
        """Read a parameter's value as it was given, because the packet rounds floats to 32 bits.

        Args:
            parameter: Mapping of the parameter.
            command: Ontology command.
            given_values: The values given for its parameters by upper case name.

        Returns:
            The converted value, or None if there is none.
        """
        item = command.get_item(parameter.name)
        value = self._state_value(item, given_values.get(parameter.name, item.default))
        if value is None or parameter.write_conversion is None:
            return value
        return parameter.write_conversion.call(value, command, command.buffer_no_copy())

    @staticmethod
    def _state_value(item: "PacketItem", value: Any) -> Any:
        """Get the value of a state, because state names differ between devices (ON and PRESSED).

        Args:
            item: Ontology parameter.
            value: Its value or the name of one of its states.

        Returns:
            The state's value, or the same value if it isn't the name of a state.
        """
        if item.states and isinstance(value, str):
            return item.states.get(value.upper(), value)
        return value

    def _check_unsupported(self, command: "Packet", given_values: dict[str, Any]) -> None:
        """Check that only parameters the target supports are given another value than their default.

        Args:
            command: Ontology command.
            given_values: The values given for its parameters by upper case name.

        Raises:
            ValueError: If another one is.
        """
        supported = {source.name for source in self._params.values() if isinstance(source, OntologyParameter)}
        for item in command.sorted_items:
            if item.data_type == "DERIVED" or item.name in supported or item.name not in given_values:
                continue
            if self._state_value(item, given_values[item.name]) == self._state_value(item, item.default):
                continue
            raise ValueError(
                f"Command parameter '{command.target_name} {command.packet_name} {item.name}' isn't supported by this target, "
                f"so it can only be {item.default}"
            )
