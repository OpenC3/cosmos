# Copyright 2026 OpenC3, Inc.
# All Rights Reserved.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
# See LICENSE.md for more details.

# This file may also be used under the terms of a commercial license
# if purchased from OpenC3, Inc.

import copy
import json
import re
import sys
from typing import Any

from openc3.config.config_parser import ConfigParser
from openc3.conversions.conversion import Conversion
from openc3.packets.custom_limits import CustomLimits
from openc3.packets.packet_item_limits import PacketItemLimits
from openc3.packets.structure_item import StructureItem
from openc3.utilities.string import quote_if_necessary, simple_formatted


def _quote_custom_value(value: str) -> str:
    """Quote a custom limits filename or parameter so it parses back the same.

    The config parser would otherwise split it (whitespace), drop it (empty),
    read it as a comment (leading #), or strip its own quotes (leading quote).
    The parser doesn't unescape, so a value containing double quotes is put in
    single quotes.

    Args:
        value: The filename or parameter from the LIMITS keyword.

    Returns:
        The value, quoted if necessary.
    """
    if value and not re.search(r"\s", value) and not value.startswith(("#", '"', "'")):
        return value
    if '"' in value:
        return f"'{value}'"
    return f'"{value}"'


class PacketItem(StructureItem):
    # The allowable state colors
    VALID_STATE_COLORS = ["GREEN", "YELLOW", "RED", "BLUE"]

    # Default values (case insensitive) meaning a REQUIRED parameter has no default
    NIL_DEFAULTS = ("NIL", "NONE", "NULL")

    # See StructureItem for why slots are used
    __slots__ = (
        "__format_string",
        "__read_conversion",
        "__write_conversion",
        "__id_value",
        "__states",
        "__states_by_value",
        "__description",
        "__units_full",
        "__units",
        "__hazardous",
        "__messages_disabled",
        "__state_colors",
        "__limits",
        "__meta",
        "default",
        "minimum",
        "maximum",
        "required",
        "obfuscate",
        "persistence_setting",
        "persistence_count",
    )

    def __init__(
        self,
        name,
        bit_offset,
        bit_size,
        data_type,
        endianness,
        array_size=None,
        overflow="ERROR",
    ):
        super().__init__(name, bit_offset, bit_size, data_type, endianness, array_size, overflow)
        self.format_string = None
        self.read_conversion = None
        self.write_conversion = None
        self.id_value = None
        self.states = None
        self.description = None
        self.units_full = None
        self.units = None
        self.default = None
        # self.range = None
        self.minimum = None
        self.maximum = None
        self.required = False
        self.hazardous = None
        self.messages_disabled = None
        self.state_colors = None
        self.limits = None
        self.persistence_setting = 1
        self.persistence_count = 0
        self.meta = None
        self.obfuscate = False

    @property
    def format_string(self):
        return self.__format_string

    @format_string.setter
    def format_string(self, format_string):
        if format_string:
            if not isinstance(format_string, str):
                raise TypeError(f"{self.name}: format_string must be a str but is a {format_string.__class__.__name__}")
            if not re.search(r"%.*(b|B|d|i|o|u|x|X|e|E|f|g|G|a|A|c|p|s|%)", format_string):
                raise ValueError(f"{self.name}: format_string invalid '{format_string}'")
            self.__format_string = format_string
        else:
            self.__format_string = None

    @property
    def read_conversion(self):
        return self.__read_conversion

    @read_conversion.setter
    def read_conversion(self, read_conversion):
        if read_conversion:
            if not isinstance(read_conversion, Conversion):
                raise TypeError(
                    f"{self.name}: read_conversion must be a Conversion but is a {read_conversion.__class__.__name__}"
                )
            self.__read_conversion = read_conversion
        else:
            self.__read_conversion = None

    @property
    def write_conversion(self):
        return self.__write_conversion

    @write_conversion.setter
    def write_conversion(self, write_conversion):
        if write_conversion:
            if not isinstance(write_conversion, Conversion):
                raise TypeError(
                    f"{self.name}: write_conversion must be a Conversion but is a {write_conversion.__class__.__name__}"
                )
            self.__write_conversion = write_conversion
        else:
            self.__write_conversion = None

    @property
    def id_value(self):
        return self.__id_value

    @id_value.setter
    def id_value(self, id_value):
        if id_value is not None:
            self.__id_value = self.convert(id_value, self.data_type)
        else:
            self.__id_value = None

    # Assignment operator for states to make sure it is a dict with uppercase keys
    @property
    def states(self):
        return self.__states

    @states.setter
    def states(self, states):
        if states is not None:
            if not isinstance(states, dict):
                raise TypeError(f"{self.name}: states must be a dict but is a {states.__class__.__name__}")

            # Make sure all states are in upper case
            self.__states = {}
            self.__states_by_value = {}
            for key, value in states.items():
                # Intern since many items share the same state names
                upper = sys.intern(key.upper())
                self.__states[upper] = value
                self.__states_by_value[value] = upper
        else:
            self.__states = None
            self.__states_by_value = None

    def states_by_value(self):
        return self.__states_by_value

    @property
    def description(self):
        return self.__description

    @description.setter
    def description(self, description):
        if description:
            if not isinstance(description, str):
                raise TypeError(f"{self.name}: description must be a str but is a {description.__class__.__name__}")
            self.__description = description
        else:
            self.__description = None

    @property
    def units_full(self):
        return self.__units_full

    @units_full.setter
    def units_full(self, units_full):
        if units_full:
            if not isinstance(units_full, str):
                raise TypeError(f"{self.name}: units_full must be a str but is a {units_full.__class__.__name__}")
            self.__units_full = units_full
        else:
            self.__units_full = None

    @property
    def units(self):
        return self.__units

    @units.setter
    def units(self, units):
        if units:
            if not isinstance(units, str):
                raise TypeError(f"{self.name}: units must be a str but is a {units.__class__.__name__}")
            self.__units = units
        else:
            self.__units = None

    def check_default_and_range_data_types(self):
        if self.default is not None and self.write_conversion is None:
            if self.array_size is not None:
                if not isinstance(self.default, list):
                    raise TypeError(f"{self.name}: default must be a list but is a {self.default.__class__.__name__}")
            else:
                match self.data_type:
                    case "INT" | "UINT":
                        if not isinstance(self.default, int):
                            raise TypeError(
                                f"{self.name}: default must be a int but is a {self.default.__class__.__name__}"
                            )
                        if not isinstance(self.minimum, int):
                            raise TypeError(
                                f"{self.name}: minimum must be a int but is a {self.minimum.__class__.__name__}"
                            )
                        if not isinstance(self.maximum, int):
                            raise TypeError(
                                f"{self.name}: maximum must be a int but is a {self.maximum.__class__.__name__}"
                            )
                    case "FLOAT":
                        if not isinstance(self.default, float | int):
                            raise TypeError(
                                f"{self.name}: default must be a float but is a {self.default.__class__.__name__}"
                            )

                        self.default = float(self.default)

                        if not isinstance(self.minimum, int | float):
                            raise TypeError(
                                f"{self.name}: minimum must be a float but is a {self.minimum.__class__.__name__}"
                            )
                        if not isinstance(self.maximum, int | float):
                            raise TypeError(
                                f"{self.name}: maximum must be a float but is a {self.maximum.__class__.__name__}"
                            )
                    case "BLOCK" | "STRING":
                        if not isinstance(self.default, str | bytes | bytearray):
                            raise TypeError(
                                f"{self.name}: default must be a str but is a {self.default.__class__.__name__}"
                            )
                    case "ARRAY":
                        if not isinstance(self.default, list):
                            raise TypeError(
                                f"{self.name}: default must be a list but is a {self.default.__class__.__name__}"
                            )
                    case "OBJECT":
                        if not isinstance(self.default, dict):
                            raise TypeError(
                                f"{self.name}: default must be a dict but is a {self.default.__class__.__name__}"
                            )
                    case "BOOL":
                        if not isinstance(self.default, bool):
                            raise TypeError(
                                f"{self.name}: default must be a bool but is a {self.default.__class__.__name__}"
                            )

    @property
    def hazardous(self):
        return self.__hazardous

    @hazardous.setter
    def hazardous(self, hazardous):
        if hazardous is not None:
            if not isinstance(hazardous, dict):
                raise TypeError(f"{self.name}: hazardous must be a dict but is a {hazardous.__class__.__name__}")
            self.__hazardous = hazardous
        else:
            self.__hazardous = None

    @property
    def messages_disabled(self):
        return self.__messages_disabled

    @messages_disabled.setter
    def messages_disabled(self, messages_disabled):
        if messages_disabled is not None:
            if not isinstance(messages_disabled, dict):
                raise TypeError(
                    f"{self.name}: messages_disabled must be a dict but is a {messages_disabled.__class__.__name__}"
                )

            self.__messages_disabled = messages_disabled
        else:
            self.__messages_disabled = None

    @property
    def state_colors(self):
        return self.__state_colors

    @state_colors.setter
    def state_colors(self, state_colors):
        if state_colors is not None:
            if not isinstance(state_colors, dict):
                raise TypeError(f"{self.name}: state_colors must be a dict but is a {state_colors.__class__.__name__}")

            self.__state_colors = state_colors
        else:
            self.__state_colors = None

    # PacketItemLimits is created on first access since most items have no
    # limits and large definitions have hundreds of thousands of items.
    @property
    def limits(self):
        if self.__limits is None:
            self.__limits = PacketItemLimits()
        return self.__limits

    # The limits state without creating PacketItemLimits
    @property
    def limits_state(self):
        return self.__limits.state if self.__limits is not None else None

    # The limits values without creating PacketItemLimits
    @property
    def limits_values(self):
        return self.__limits.values if self.__limits is not None else None

    # The change limits type without creating PacketItemLimits
    @property
    def limits_change_type(self):
        return self.__limits.change_type if self.__limits is not None else None

    @property
    def limits_custom(self) -> dict[str, CustomLimits] | None:
        """The custom limits by limits set, without creating PacketItemLimits.

        Returns:
            The custom limits by limits set, or None if the item has no limits
        """
        return self.__limits.custom if self.__limits is not None else None

    @property
    def limits_state_colors(self) -> dict[str, dict[str, str]] | None:
        """The state colors by limits set without creating PacketItemLimits.

        Returns:
            The state colors given as {LIMITS_SET: {STATE_NAME: COLOR}} or None.
        """
        return self.__limits.state_colors if self.__limits is not None else None

    @limits.setter
    def limits(self, limits):
        if limits is not None:
            if not isinstance(limits, PacketItemLimits):
                raise TypeError(f"{self.name}: limits must be a PacketItemLimits but is a {limits.__class__.__name__}")

            self.__limits = limits
        else:
            self.__limits = None

    # Created on first access like limits since most items have no meta
    @property
    def meta(self):
        if self.__meta is None:
            self.__meta = {}
        return self.__meta

    @meta.setter
    def meta(self, meta):
        if meta is not None:
            if not isinstance(meta, dict):
                raise TypeError(f"{self.name}: meta must be a dict but is a {meta.__class__.__name__}")

            self.__meta = meta
        else:
            self.__meta = None

    # Make a light weight clone of this item
    def clone(self):
        item = copy.copy(self)
        # Each clone gets its own limits state, as in Ruby
        if self.__limits is not None:
            item.limits = self.__limits.clone()
        # Since we're copying and not calling the constructor
        # we have to manually update the create_index
        item.create_index = StructureItem._next_create_index
        StructureItem._next_create_index += 1
        return item

    # def calculate_range(self):
    #     first = self.range.first
    #     last = self.range.last
    #     if self.data_type == "FLOAT":
    #         if self.bit_size == 32:
    #             if self.range.first == -3.402823e38:
    #                 first = "MIN"
    #             if self.range.last == 3.402823e38:
    #                 last = "MAX"
    #         else:
    #             if self.range.first == -sys.float_info.max:
    #                 first = "MIN"
    #             if self.range.last == sys.float_info.max:
    #                 last = "MAX"
    #     return [first, last]

    def to_config(self, cmd_or_tlm: str, default_endianness: str) -> str:
        """Return the item definition in the configuration file format.

        Includes STATE, LIMITS (with LIMITS_STATE for the limits sets of an item
        with STATE) and the other item keywords. Custom limits are written as
        LIMITS <SET> <PERSISTENCE> <ENABLED/DISABLED> CUSTOM <FILENAME>
        <PARAMS...>, one line per limits set.

        Args:
            cmd_or_tlm: COMMAND or TELEMETRY.
            default_endianness: The packet's default endianness. The item's
                endianness is only written if it differs.

        Returns:
            The item's configuration lines.
        """
        config = ""
        if self.description:
            description = self.description.replace('"', "'")
        else:
            description = ""
        if cmd_or_tlm == "TELEMETRY":
            if self.array_size is not None:
                config += f'  ARRAY_ITEM {quote_if_necessary(self.name)} {self.bit_offset} {self.bit_size} {self.data_type} {self.array_size} "{description}"'
            elif self.id_value:
                id_value = self.id_value
                if self.data_type == "BLOCK" or self.data_type == "STRING":
                    if not self.id_value.isascii():
                        id_value = "0x" + simple_formatted(self.id_value)
                    else:
                        id_value = f'"{self.id_value}"'
                config += f'  ID_ITEM {quote_if_necessary(self.name)} {self.bit_offset} {self.bit_size} {self.data_type} {id_value} "{description}"'
            else:
                config += f'  ITEM {quote_if_necessary(self.name)} {self.bit_offset} {self.bit_size} {self.data_type} "{description}"'
        else:  # 'COMMAND'
            if self.array_size is not None:
                config += f'  ARRAY_PARAMETER {quote_if_necessary(self.name)} {self.bit_offset} {self.bit_size} {self.data_type} {self.array_size} "{description}"'
            else:
                config += self.parameter_config()
        if self.endianness != default_endianness and self.data_type != "STRING" and self.data_type != "BLOCK":
            config += f" {self.endianness}"
        config += "\n"

        if self.required:
            config += "    REQUIRED\n"
        if self.format_string:
            config += f"    FORMAT_STRING {quote_if_necessary(self.format_string)}\n"
        if self.units:
            config += f"    UNITS {quote_if_necessary(self.units_full)} {quote_if_necessary(self.units)}\n"
        if self.overflow != "ERROR":
            config += f"    OVERFLOW {self.overflow}\n"
        if self.obfuscate:
            config += "    OBFUSCATE\n"

        if self.states:
            for state_name, state_value in self.states.items():
                config += f"    STATE {quote_if_necessary(state_name)} {quote_if_necessary(str(state_value))}"
                # Only write the attributes STATE accepts for this packet type so the config parses back
                if cmd_or_tlm == "TELEMETRY":
                    if self.state_colors and self.state_colors.get(state_name):
                        config += f" {self.state_colors[state_name]}"
                else:
                    if self.hazardous and self.hazardous.get(state_name) is not None:
                        config += " HAZARDOUS"
                        if self.hazardous[state_name]:
                            config += f" {quote_if_necessary(self.hazardous[state_name])}"
                    if self.messages_disabled and self.messages_disabled.get(state_name):
                        config += " DISABLE_MESSAGES"
                config += "\n"

        if self.read_conversion:
            config += self.read_conversion.to_config("READ")
        if self.write_conversion:
            config += self.write_conversion.to_config("WRITE")

        limits = self.__limits
        if limits:
            if limits.values:
                for limits_set, limits_values in limits.values.items():
                    # Undefined red and yellow limits are written as NONE
                    red_yellow = " ".join("NONE" if value is None else str(value) for value in limits_values[0:4])
                    # Limits set names can contain spaces when quoted in the config
                    config += f"    LIMITS {quote_if_necessary(limits_set)} {limits.persistence_setting} {'ENABLED' if limits.enabled else 'DISABLED'} {red_yellow}"
                    if len(limits_values) > 4 and limits_values[4] is not None and limits_values[5] is not None:
                        config += f" {limits_values[4]} {limits_values[5]}\n"
                    else:
                        config += "\n"
            elif limits.change_type:
                config += f"    LIMITS DEFAULT {limits.persistence_setting} {'ENABLED' if limits.enabled else 'DISABLED'} {limits.change_type} {limits.change_color}"
                if limits.change_type == "SEQUENCE" and limits.sequence_step != 1:
                    config += f" {limits.sequence_step}"
                config += "\n"
            elif limits.state_colors is not None:
                # The DEFAULT colors were written on the STATE lines above
                for limits_set, colors in limits.state_colors.items():
                    config += f"    LIMITS {quote_if_necessary(limits_set)} {limits.persistence_setting} {'ENABLED' if limits.enabled else 'DISABLED'}\n"
                    for state_name, color in colors.items():
                        config += f"      LIMITS_STATE {quote_if_necessary(state_name)} {color}\n"
            if limits.custom:
                for limits_set in limits.custom:
                    config += f"    LIMITS {quote_if_necessary(limits_set)} {limits.persistence_setting} {'ENABLED' if limits.enabled else 'DISABLED'} CUSTOM {_quote_custom_value(str(limits.custom_filename(limits_set)))}"
                    for param in limits.custom_params(limits_set):
                        config += f" {_quote_custom_value(str(param))}"
                    config += "\n"
            if limits.response:
                config += limits.response.to_config()

        if self.__meta:
            for key, values in self.__meta.items():
                vals = " ".join([quote_if_necessary(x) for x in values])
                config += f"    META {quote_if_necessary(key)} {vals}\n"

        return config

    def as_json(self) -> dict[str, Any]:
        """Return the item as a JSON-serializable dict.

        The limits key holds each limits set's values, or for an item with STATE
        each named limits set's state colors (the DEFAULT colors are on the
        states). Custom limits are listed under limits as {limits set:
        {"custom", "filename", "params"}}.

        Returns:
            The item's attributes.
        """
        config = super().as_json()
        config["description"] = self.description
        if self.id_value is not None:
            config["id_value"] = self.id_value
        if self.default is not None:
            config["default"] = self.default
        config["minimum"] = self.minimum
        config["maximum"] = self.maximum
        config["required"] = self.required
        if self.format_string:
            config["format_string"] = self.format_string
        if self.units:
            config["units"] = self.units
            config["units_full"] = self.units_full
        if self.states:
            states = {}
            config["states"] = states
            for state_name, state_value in self.states.items():
                state = {}
                states[state_name] = state
                state["value"] = state_value
                if self.hazardous and self.hazardous.get(state_name) is not None:
                    state["hazardous"] = self.hazardous[state_name]
                if self.messages_disabled and self.messages_disabled.get(state_name) is not None:
                    state["messages_disabled"] = self.messages_disabled[state_name]
                if self.state_colors and self.state_colors.get(state_name) is not None:
                    state["color"] = self.state_colors[state_name]

        if self.read_conversion:
            config["read_conversion"] = self.read_conversion.as_json()
        if self.write_conversion:
            config["write_conversion"] = self.write_conversion.as_json()

        # Items without limits act like default PacketItemLimits (disabled, no values)
        item_limits = self.__limits
        config["limits"] = {}
        if item_limits and item_limits.enabled:
            config["limits"]["enabled"] = True
        else:
            config["limits"]["enabled"] = False
        if item_limits:
            if (
                item_limits.values
                or item_limits.change_type
                or item_limits.custom
                or item_limits.state_colors is not None
            ):
                config["limits"]["persistence_setting"] = item_limits.persistence_setting
                if item_limits.response:
                    config["limits"]["response"] = str(item_limits.response)
            if item_limits.values:
                for limits_set, limits_values in item_limits.values.items():
                    limits = {}
                    limits["red_low"] = limits_values[0]
                    limits["yellow_low"] = limits_values[1]
                    limits["yellow_high"] = limits_values[2]
                    limits["red_high"] = limits_values[3]
                    if len(limits_values) > 4:
                        limits["green_low"] = limits_values[4]
                        limits["green_high"] = limits_values[5]
                    config["limits"][limits_set] = limits
            elif item_limits.change_type:
                config["limits"]["DEFAULT"] = {
                    "change_type": item_limits.change_type,
                    "change_color": item_limits.change_color,
                }
                if item_limits.change_type == "SEQUENCE":
                    config["limits"]["DEFAULT"]["sequence_step"] = item_limits.sequence_step
            elif item_limits.state_colors is not None:
                # The DEFAULT colors are given by each state's color
                for limits_set, colors in item_limits.state_colors.items():
                    if limits_set != "DEFAULT":
                        config["limits"][limits_set] = {"state_colors": dict(colors)}
            if item_limits.custom:
                for limits_set, custom in item_limits.custom.items():
                    config["limits"][limits_set] = {
                        "custom": PacketItemLimits.custom_name(custom),
                        "filename": item_limits.custom_filename(limits_set),
                        "params": item_limits.custom_params(limits_set),
                    }
            if item_limits.response:
                config["limits_response"] = item_limits.response.as_json()

        if self.__meta:
            config["meta"] = self.__meta

        if self.obfuscate:
            config["obfuscate"] = self.obfuscate
        return config

    def parameter_config(self):
        if self.id_value:
            value = self.id_value
            config = "  ID_PARAMETER "
        else:
            value = self.default
            config = "  PARAMETER "
        config += f"{quote_if_necessary(self.name)} {self.bit_offset} {self.bit_size} {self.data_type} "

        if value is None:
            # Only REQUIRED parameters have no default. Only numeric types have a range.
            if self.data_type in ("INT", "UINT", "FLOAT"):
                config += f"{self.minimum} {self.maximum} "
            val_string = "nil"
        elif self.data_type == "BLOCK" or self.data_type == "STRING":
            if not value.isascii():
                val_string = "0x" + simple_formatted(value)
            else:
                val_string = f'"{value}"'
        elif self.data_type in ("ARRAY", "OBJECT"):
            val_string = f"'{json.dumps(value)}'"
        else:
            # first, last = self.calculate_range()
            # config += f"{first} {last} "
            # BOOL and ANY have no range
            if self.minimum is not None:
                config += f"{self.minimum} {self.maximum} "
            val_string = quote_if_necessary(str(value)) if self.data_type == "ANY" else value
        if self.description:
            description = self.description.replace('"', "'")
            config += f'{val_string} "{description}"'
        else:
            config += f"{val_string}"
        return config

    # Convert a value into the given data type
    def convert(self, value, data_type):
        try:
            match data_type:
                case "INT" | "UINT":
                    return int(value)
                case "FLOAT":
                    return float(value)
                case "STRING":
                    return value
                case "BLOCK":
                    if isinstance(value, str):
                        return bytearray(value.encode())
                    else:
                        return bytearray(value)
                case "BOOL":
                    return ConfigParser.handle_true_false(value)
                case _:
                    return value
        except ValueError as error:
            raise ValueError(f"{self.name}: Invalid value: {value} for data type: {data_type}") from error
