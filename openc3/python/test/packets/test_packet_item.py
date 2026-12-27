# Copyright 2026 OpenC3, Inc.
# All Rights Reserved.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
# See LICENSE.md for more details.

# This file may also be used under the terms of a commercial license
# if purchased from OpenC3, Inc.

import os
import tempfile
import unittest
from typing import Any
from unittest.mock import *

from openc3.conversions.conversion import Conversion
from openc3.packets.limits_response import LimitsResponse
from openc3.packets.packet_config import PacketConfig
from openc3.packets.packet_item import PacketItem
from openc3.packets.packet_item_limits import PacketItemLimits
from test.test_helper import *


class TestPacketItem(unittest.TestCase):
    def setUp(self):
        self.pi = PacketItem("test", 0, 32, "UINT", "BIG_ENDIAN", None)

    def test_sets_the_format_string(self):
        self.pi.format_string = "%5.1f"
        self.assertEqual(self.pi.format_string, "%5.1f")
        self.assertIn("FORMAT_STRING %5.1f", self.pi.to_config("TELEMETRY", "BIG_ENDIAN"))

    def test_sets_the_format_string_to_None(self):
        self.pi.format_string = None
        self.assertIsNone(self.pi.format_string)

    def test_complains_about_non_string_format_strings(self):
        with self.assertRaisesRegex(
            TypeError,
            f"{self.pi.name}: format_string must be a str but is a float",
        ):
            self.pi.format_string = 5.1

    def test_complains_about_badly_formatted_format_strings(self):
        with self.assertRaisesRegex(ValueError, f"{self.pi.name}: format_string invalid '%'"):
            self.pi.format_string = "%"
        with self.assertRaisesRegex(ValueError, f"{self.pi.name}: format_string invalid '5'"):
            self.pi.format_string = "5"
        with self.assertRaisesRegex(ValueError, f"{self.pi.name}: format_string invalid '%Q'"):
            self.pi.format_string = "%Q"

    def test_accepts_read_conversion_instances(self):
        c = Conversion()
        self.pi.read_conversion = c
        config = self.pi.to_config("TELEMETRY", "BIG_ENDIAN")
        self.assertIn("READ_CONVERSION openc3/conversions/conversion.py\n", config)

    def test_sets_the_read_conversion_to_None(self):
        self.pi.read_conversion = None
        self.assertIsNone(self.pi.read_conversion)

    def test_complains_about_non_conversion_read_conversions(self):
        with self.assertRaisesRegex(
            TypeError,
            f"{self.pi.name}: read_conversion must be a Conversion but is a str",
        ):
            self.pi.read_conversion = "HI"

    def test_accepts_write_conversion_instances(self):
        c = Conversion()
        self.pi.write_conversion = c
        config = self.pi.to_config("TELEMETRY", "BIG_ENDIAN")
        self.assertIn("WRITE_CONVERSION openc3/conversions/conversion.py\n", config)

    def test_sets_the_write_conversion_to_None(self):
        self.pi.write_conversion = None
        self.assertIsNone(self.pi.write_conversion)

    def test_complains_about_non_conversion_write_conversions(self):
        with self.assertRaisesRegex(
            TypeError,
            f"{self.pi.name}: write_conversion must be a Conversion but is a str",
        ):
            self.pi.write_conversion = "HI"

    def test_accepts_id_values_according_to_data_type(self):
        self.pi.minimum = 0
        self.pi.maximum = 10
        self.pi.id_value = 10
        self.assertEqual(self.pi.id_value, 10)
        self.pi.data_type = "FLOAT"
        self.pi.id_value = 10.0
        self.assertEqual(self.pi.id_value, 10.0)
        self.assertIn(
            "ID_PARAMETER TEST 0 32 FLOAT 0 10 10.0",
            self.pi.to_config("COMMAND", "BIG_ENDIAN"),
        )
        self.assertIn("ID_ITEM TEST 0 32 FLOAT 10.0", self.pi.to_config("TELEMETRY", "BIG_ENDIAN"))
        self.pi.data_type = "STRING"
        self.pi.id_value = "HI"
        self.assertEqual(self.pi.id_value, "HI")
        self.assertIn(
            'ID_PARAMETER TEST 0 32 STRING "HI"',
            self.pi.to_config("COMMAND", "BIG_ENDIAN"),
        )
        self.assertIn(
            'ID_ITEM TEST 0 32 STRING "HI"',
            self.pi.to_config("TELEMETRY", "BIG_ENDIAN"),
        )
        self.pi.id_value = b"\xde\xad\xbe\xef"  # binary
        self.assertIn(
            "ID_PARAMETER TEST 0 32 STRING 0xDEADBEEF",
            self.pi.to_config("COMMAND", "BIG_ENDIAN"),
        )
        self.assertIn(
            "ID_ITEM TEST 0 32 STRING 0xDEADBEEF",
            self.pi.to_config("TELEMETRY", "BIG_ENDIAN"),
        )

    def test_sets_the_id_value_to_None(self):
        self.pi.id_value = None
        self.assertIsNone(self.pi.id_value)

    def test_sets_the_id_value_to_zero(self):
        self.pi.id_value = 0
        self.assertEqual(self.pi.id_value, 0)

    def test_complains_about_id_values_that_dont_match_the_data_type(self):
        with self.assertRaisesRegex(ValueError, f"{self.pi.name}: Invalid value: HI for data type: UINT"):
            self.pi.id_value = "HI"
        self.pi.data_type = "FLOAT"
        with self.assertRaisesRegex(ValueError, f"{self.pi.name}: Invalid value: HI for data type: FLOAT"):
            self.pi.id_value = "HI"

    def test_accepts_states_as_a_hash(self):
        states = {"TRUE": 1, "FALSE": 0}
        self.pi.states = states
        self.assertEqual(self.pi.states, states)
        config = self.pi.to_config("TELEMETRY", "BIG_ENDIAN")
        self.assertIn("STATE TRUE 1", config)
        self.assertIn("STATE FALSE 0", config)
        self.assertEqual(self.pi.states["TRUE"], 1)
        self.assertEqual(self.pi.states["FALSE"], 0)
        self.assertEqual(self.pi.states_by_value()[1], "TRUE")
        self.assertEqual(self.pi.states_by_value()[0], "FALSE")

    def test_sets_the_states_to_None(self):
        self.pi.states = None
        self.assertIsNone(self.pi.states)

    def test_does_not_create_state_colors_and_interns_state_names(self):
        self.pi.states = {"true": 1, "false": 0}
        self.assertIsNone(self.pi.state_colors)
        other = PacketItem("other", 0, 8, "UINT", "BIG_ENDIAN", None)
        other.states = {"true".upper(): 1}
        self.assertIs(list(other.states.keys())[0], list(self.pi.states.keys())[0])

    def test_complains_about_states_that_arent_hashes(self):
        with self.assertRaisesRegex(TypeError, f"{self.pi.name}: states must be a dict but is a str"):
            self.pi.states = "state"

    def test_accepts_description_as_a_string(self):
        description = "this is it"
        self.pi.description = description
        self.assertEqual(self.pi.description, description)
        self.assertIn(
            'ITEM TEST 0 32 UINT "this is it"',
            self.pi.to_config("TELEMETRY", "BIG_ENDIAN"),
        )

    def test_sets_the_description_to_None(self):
        self.pi.description = None
        self.assertIsNone(self.pi.description)

    def test_complains_about_description_that_arent_strings(self):
        with self.assertRaisesRegex(
            TypeError,
            f"{self.pi.name}: description must be a str but is a float",
        ):
            self.pi.description = 5.1

    def test_accepts_units_full_as_a_string(self):
        units_full = "Volts"
        self.pi.units_full = units_full
        self.assertEqual(self.pi.units_full, units_full)

    def test_sets_the_units_full_to_None(self):
        self.pi.units_full = None
        self.assertIsNone(self.pi.units_full)

    def test_complains_about_units_full_that_arent_strings(self):
        with self.assertRaisesRegex(
            TypeError,
            f"{self.pi.name}: units_full must be a str but is a float",
        ):
            self.pi.units_full = 5.1

    def test_accepts_units_as_a_string(self):
        units = "V"
        self.pi.units = units
        self.assertEqual(self.pi.units, units)
        self.pi.units_full = "Volts"
        self.assertIn("UNITS Volts V", self.pi.to_config("TELEMETRY", "BIG_ENDIAN"))

    def test_sets_the_units_to_None(self):
        self.pi.units = None
        self.assertIsNone(self.pi.units)

    def test_complains_about_units_that_arent_strings(self):
        with self.assertRaisesRegex(TypeError, f"{self.pi.name}: units must be a str but is a float"):
            self.pi.units = 5.1

    def test_writes_defaults_without_a_range_which_can_be_parsed_back(self) -> None:
        for data_type, default in {
            "BOOL": False,
            "ARRAY": [1, "two words"],
            "OBJECT": {"a": [1.5, None]},
            "ANY": "two words",
        }.items():
            with self.subTest(data_type):
                pi: Any = PacketItem("test", 0, 8, data_type, "BIG_ENDIAN")
                pi.default = default
                with tempfile.NamedTemporaryFile(mode="w", suffix=".txt", delete=False) as file:
                    file.write("COMMAND TGT PKT BIG_ENDIAN\n  ACCESSOR JsonAccessor\n")
                    file.write(pi.to_config("COMMAND", "BIG_ENDIAN"))
                self.addCleanup(os.unlink, file.name)
                config = PacketConfig()
                config.process_file(file.name, "TGT")
                self.assertEqual(config.commands["TGT"]["PKT"].get_item("TEST").default, default)

    def test_accepts_default_according_to_the_data_type(self):
        pi = PacketItem("test", 0, 8, "INT", "BIG_ENDIAN", 16)
        pi.default = [1, -1]
        self.assertEqual(pi.default, [1, -1])
        self.assertIn("ARRAY_PARAMETER TEST 0 8 INT 16", pi.to_config("COMMAND", "BIG_ENDIAN"))
        self.assertIn("ARRAY_ITEM TEST 0 8 INT 16", pi.to_config("TELEMETRY", "BIG_ENDIAN"))
        pi = PacketItem("test", 0, 32, "UINT", "BIG_ENDIAN", None)
        pi.minimum = 0
        pi.maximum = 10
        pi.default = 0x01020304
        self.assertEqual(pi.default, 0x01020304)
        self.assertIn(
            "PARAMETER TEST 0 32 UINT 0 10 16909060",
            pi.to_config("COMMAND", "BIG_ENDIAN"),
        )
        pi = PacketItem("test", 0, 32, "FLOAT", "BIG_ENDIAN", None)
        pi.minimum = -10
        pi.maximum = 10
        pi.default = 5.5
        self.assertEqual(pi.default, 5.5)
        self.assertIn(
            "PARAMETER TEST 0 32 FLOAT -10 10 5.5",
            pi.to_config("COMMAND", "BIG_ENDIAN"),
        )
        pi = PacketItem("test", 0, 32, "STRING", "BIG_ENDIAN", None)
        pi.default = "HI"
        self.assertEqual(pi.default, "HI")
        self.assertIn('PARAMETER TEST 0 32 STRING "HI"', pi.to_config("COMMAND", "BIG_ENDIAN"))
        pi = PacketItem("test", 0, 32, "STRING", "BIG_ENDIAN", None)
        pi.default = b"\xde\xad\xbe\xef"
        self.assertIn(
            "PARAMETER TEST 0 32 STRING 0xDEADBEEF",
            pi.to_config("COMMAND", "BIG_ENDIAN"),
        )

    def test_sets_the_default_to_None(self):
        self.pi.default = None
        self.assertIsNone(self.pi.default)

    def test_complains_about_default_not_matching_data_type(self):
        pi = PacketItem("test", 0, 8, "UINT", "BIG_ENDIAN", 16)
        pi.minimum = 0
        pi.maximum = 0xFFFF
        pi.default = 1.1
        with self.assertRaisesRegex(TypeError, "TEST: default must be a list but is a float"):
            pi.check_default_and_range_data_types()
        pi = PacketItem("test", 0, 8, "UINT", "BIG_ENDIAN", 16)
        pi.minimum = 0
        pi.maximum = 0xFFFF
        pi.default = []
        pi.check_default_and_range_data_types()
        pi = PacketItem("test", 0, 32, "UINT", "BIG_ENDIAN", None)
        pi.minimum = 0
        pi.maximum = 0xFFFF
        pi.default = 5.5
        with self.assertRaisesRegex(TypeError, "TEST: default must be a int but is a float"):
            pi.check_default_and_range_data_types()
        pi = PacketItem("test", 0, 32, "UINT", "BIG_ENDIAN", None)
        pi.minimum = 0
        pi.maximum = 0xFFFF
        pi.default = 5
        pi.check_default_and_range_data_types()
        pi = PacketItem("test", 0, 32, "FLOAT", "BIG_ENDIAN", None)
        pi.minimum = 0
        pi.maximum = 0xFFFF
        pi.default = "test"
        with self.assertRaisesRegex(TypeError, "TEST: default must be a float but is a str"):
            pi.check_default_and_range_data_types()
        pi = PacketItem("test", 0, 32, "FLOAT", "BIG_ENDIAN", None)
        pi.minimum = 0
        pi.maximum = 0xFFFF
        pi.default = 5
        pi.check_default_and_range_data_types()
        pi = PacketItem("test", 0, 32, "FLOAT", "BIG_ENDIAN", None)
        pi.minimum = 0
        pi.maximum = 0xFFFF
        pi.default = 5.5
        pi.check_default_and_range_data_types()
        pi = PacketItem("test", 0, 32, "STRING", "BIG_ENDIAN", None)
        pi.minimum = 0
        pi.maximum = 0xFFFF
        pi.default = 5.1
        with self.assertRaisesRegex(TypeError, "TEST: default must be a str but is a float"):
            pi.check_default_and_range_data_types()
        pi = PacketItem("test", 0, 32, "STRING", "BIG_ENDIAN", None)
        pi.minimum = 0
        pi.maximum = 0xFFFF
        pi.default = ""
        pi.check_default_and_range_data_types()
        pi = PacketItem("test", 0, 32, "BLOCK", "BIG_ENDIAN", None)
        pi.minimum = 0
        pi.maximum = 0xFFFF
        pi.default = 5.5
        with self.assertRaisesRegex(TypeError, "TEST: default must be a str but is a float"):
            pi.check_default_and_range_data_types()
        pi = PacketItem("test", 0, 32, "BLOCK", "BIG_ENDIAN", None)
        pi.minimum = 0
        pi.maximum = 0xFFFF
        pi.default = ""
        pi.check_default_and_range_data_types()

    def test_complains_about_bool_default_not_matching_data_type(self):
        pi = PacketItem("test", 0, 0, "BOOL", "BIG_ENDIAN", None)
        pi.default = "true"
        with self.assertRaisesRegex(TypeError, "TEST: default must be a bool but is a str"):
            pi.check_default_and_range_data_types()
        pi = PacketItem("test", 0, 0, "BOOL", "BIG_ENDIAN", None)
        pi.default = 1
        with self.assertRaisesRegex(TypeError, "TEST: default must be a bool but is a int"):
            pi.check_default_and_range_data_types()
        pi = PacketItem("test", 0, 0, "BOOL", "BIG_ENDIAN", None)
        pi.default = True
        pi.check_default_and_range_data_types()
        pi = PacketItem("test", 0, 0, "BOOL", "BIG_ENDIAN", None)
        pi.default = False
        pi.check_default_and_range_data_types()

    def test_complains_about_array_default_not_matching_data_type(self):
        pi = PacketItem("test", 0, 0, "ARRAY", "BIG_ENDIAN", None)
        pi.default = "[]"
        with self.assertRaisesRegex(TypeError, "TEST: default must be a list but is a str"):
            pi.check_default_and_range_data_types()
        pi = PacketItem("test", 0, 0, "ARRAY", "BIG_ENDIAN", None)
        pi.default = {}
        with self.assertRaisesRegex(TypeError, "TEST: default must be a list but is a dict"):
            pi.check_default_and_range_data_types()
        pi = PacketItem("test", 0, 0, "ARRAY", "BIG_ENDIAN", None)
        pi.default = []
        pi.check_default_and_range_data_types()
        pi = PacketItem("test", 0, 0, "ARRAY", "BIG_ENDIAN", None)
        pi.default = [1, 2, 3]
        pi.check_default_and_range_data_types()

    def test_complains_about_object_default_not_matching_data_type(self):
        pi = PacketItem("test", 0, 0, "OBJECT", "BIG_ENDIAN", None)
        pi.default = "{}"
        with self.assertRaisesRegex(TypeError, "TEST: default must be a dict but is a str"):
            pi.check_default_and_range_data_types()
        pi = PacketItem("test", 0, 0, "OBJECT", "BIG_ENDIAN", None)
        pi.default = []
        with self.assertRaisesRegex(TypeError, "TEST: default must be a dict but is a list"):
            pi.check_default_and_range_data_types()
        pi = PacketItem("test", 0, 0, "OBJECT", "BIG_ENDIAN", None)
        pi.default = {}
        pi.check_default_and_range_data_types()
        pi = PacketItem("test", 0, 0, "OBJECT", "BIG_ENDIAN", None)
        pi.default = {"key": "value"}
        pi.check_default_and_range_data_types()

    def test_complains_about_range_not_matching_data_type(self):
        pi = PacketItem("test", 0, 32, "UINT", "BIG_ENDIAN", None)
        pi.default = 5
        pi.minimum = 5.5
        pi.maximum = 10
        with self.assertRaisesRegex(TypeError, "TEST: minimum must be a int but is a float"):
            pi.check_default_and_range_data_types()
        pi.minimum = 5
        pi.maximum = 10.5
        with self.assertRaisesRegex(TypeError, "TEST: maximum must be a int but is a float"):
            pi.check_default_and_range_data_types()
        pi = PacketItem("test", 0, 32, "FLOAT", "BIG_ENDIAN", None)
        pi.default = 5.5
        pi.minimum = 5
        pi.maximum = 10
        pi.check_default_and_range_data_types()
        pi.minimum = "a"
        pi.maximum = "z"
        with self.assertRaisesRegex(TypeError, "TEST: minimum must be a float but is a str"):
            pi.check_default_and_range_data_types()
        pi.minimum = 5
        with self.assertRaisesRegex(TypeError, "TEST: maximum must be a float but is a str"):
            pi.check_default_and_range_data_types()

    def test_accepts_hazardous_as_a_hash(self):
        hazardous = {"TRUE": None, "FALSE": "NO FALSE ALLOWED"}
        self.pi.hazardous = hazardous
        self.assertEqual(self.pi.hazardous, hazardous)
        self.assertEqual(self.pi.hazardous["TRUE"], hazardous["TRUE"])
        self.assertEqual(self.pi.hazardous["FALSE"], hazardous["FALSE"])

        self.pi.minimum = 0
        self.pi.maximum = 1
        self.pi.states = {"TRUE": 1, "FALSE": 0}
        config = self.pi.to_config("COMMAND", "BIG_ENDIAN")
        self.assertIn("STATE TRUE 1", config)
        self.assertIn('STATE FALSE 0 HAZARDOUS "NO FALSE ALLOWED"', config)

    def test_sets_hazardous_to_None(self):
        self.pi.hazardous = None
        self.assertIsNone(self.pi.hazardous)

    def test_complains_about_hazardous_that_arent_hashes(self):
        with self.assertRaisesRegex(TypeError, f"{self.pi.name}: hazardous must be a dict but is a str"):
            self.pi.hazardous = ""

    def test_accepts_messages_disabled_as_a_hash(self):
        messages_disabled = {"TRUE": True, "FALSE": None}
        self.pi.messages_disabled = messages_disabled
        self.assertEqual(self.pi.messages_disabled, messages_disabled)
        self.assertTrue(self.pi.messages_disabled["TRUE"])
        self.assertFalse(self.pi.messages_disabled["FALSE"])

        self.pi.minimum = 0
        self.pi.maximum = 1
        self.pi.states = {"TRUE": 1, "FALSE": 0}
        config = self.pi.to_config("COMMAND", "BIG_ENDIAN")
        self.assertIn("STATE TRUE 1 DISABLE_MESSAGES", config)
        self.assertIn("STATE FALSE 0", config)

    def test_sets_messages_disabled_to_None(self):
        self.pi.messages_disabled = None
        self.assertIsNone(self.pi.messages_disabled)

    def test_complains_about_messages_disabled_that_arent_hashes(self):
        with self.assertRaisesRegex(
            TypeError,
            f"{self.pi.name}: messages_disabled must be a dict but is a str",
        ):
            self.pi.messages_disabled = ""

    def test_accepts_state_colors_as_a_hash(self):
        state_colors = {"TRUE": "GREEN", "FALSE": "RED"}
        self.pi.state_colors = state_colors
        self.assertEqual(self.pi.state_colors, state_colors)

        self.pi.minimum = 0
        self.pi.maximum = 1
        self.pi.states = {"TRUE": 1, "FALSE": 0}
        config = self.pi.to_config("TELEMETRY", "BIG_ENDIAN")
        self.assertIn("STATE TRUE 1 GREEN", config)
        self.assertIn("STATE FALSE 0 RED", config)

    def test_to_config_writes_the_limits_response_for_an_item_with_only_state_colors(self):
        self.pi.minimum = 0
        self.pi.maximum = 1
        self.pi.states = {"TRUE": 1, "FALSE": 0}
        self.pi.state_colors = {"TRUE": "GREEN", "FALSE": "RED"}
        self.pi.limits.response = LimitsResponse()
        self.assertIn(
            "    LIMITS_RESPONSE openc3/packets/limits_response.py\n", self.pi.to_config("TELEMETRY", "BIG_ENDIAN")
        )

    def test_to_config_with_command_attributes_on_only_some_states(self):
        self.pi.minimum = 0
        self.pi.maximum = 2
        self.pi.states = {"OFF": 0, "ON": 1, "FAULT": 2}
        self.pi.hazardous = {"FAULT": ""}
        self.pi.messages_disabled = {"ON": True}
        self.pi.state_colors = {"ON": "GREEN"}
        config = self.pi.to_config("COMMAND", "BIG_ENDIAN")
        self.assertIn("    STATE OFF 0\n", config)
        self.assertIn("    STATE ON 1 DISABLE_MESSAGES\n", config)
        self.assertIn("    STATE FAULT 2 HAZARDOUS\n", config)

    def test_to_config_with_telemetry_colors_on_only_some_states(self):
        self.pi.minimum = 0
        self.pi.maximum = 2
        self.pi.states = {"OFF": 0, "ON": 1, "FAULT": 2}
        self.pi.state_colors = {"ON": "GREEN"}
        self.pi.hazardous = {"FAULT": ""}
        self.pi.messages_disabled = {"ON": True}
        config = self.pi.to_config("TELEMETRY", "BIG_ENDIAN")
        self.assertIn("    STATE OFF 0\n", config)
        self.assertIn("    STATE ON 1 GREEN\n", config)
        self.assertIn("    STATE FAULT 2\n", config)

    def test_to_config_writes_non_default_endianness(self):
        pi = PacketItem("test", 0, 32, "UINT", "LITTLE_ENDIAN", None)
        self.assertIn('ITEM TEST 0 32 UINT "" LITTLE_ENDIAN\n', pi.to_config("TELEMETRY", "BIG_ENDIAN"))
        self.assertNotIn("ENDIAN", pi.to_config("TELEMETRY", "LITTLE_ENDIAN"))

    def test_sets_the_state_colors_to_None(self):
        self.pi.state_colors = None
        self.assertIsNone(self.pi.state_colors)

    def test_complains_about_state_colors_that_arent_hashes(self):
        with self.assertRaisesRegex(TypeError, f"{self.pi.name}: state_colors must be a dict but is a str"):
            self.pi.state_colors = ""

    def test_accepts_limits_as_a_packetitemlimits(self):
        limits = PacketItemLimits()
        limits.values = {
            "DEFAULT": [10, 20, 80, 90, 40, 50],
            "TVAC": [100, 200, 800, 900],
        }
        self.pi.limits = limits
        config = self.pi.to_config("TELEMETRY", "BIG_ENDIAN")
        self.assertIn("LIMITS DEFAULT 1 DISABLED 10 20 80 90 40 50", config)
        self.assertIn("LIMITS TVAC 1 DISABLED 100 200 800 900", config)
        self.pi.limits.enabled = True
        self.pi.limits.persistence_setting = 3
        config = self.pi.to_config("TELEMETRY", "BIG_ENDIAN")
        self.assertIn("LIMITS DEFAULT 3 ENABLED 10 20 80 90 40 50", config)
        self.assertIn("LIMITS TVAC 3 ENABLED 100 200 800 900", config)

    def test_resets_to_default_limits_when_set_to_none(self):
        limits = PacketItemLimits()
        limits.values = {"DEFAULT": [10, 20, 80, 90]}
        self.pi.limits = limits
        self.pi.limits = None
        self.assertIsNone(self.pi.limits_values)
        self.assertIsInstance(self.pi.limits, PacketItemLimits)
        self.assertIsNone(self.pi.limits.values)

    def test_only_creates_limits_when_accessed(self):
        self.assertIsNone(self.pi._PacketItem__limits)
        self.assertIsNone(self.pi.limits_state)
        self.assertIsNone(self.pi.limits_values)
        self.assertEqual(self.pi.as_json()["limits"], {"enabled": False})
        self.pi.to_config("TELEMETRY", "BIG_ENDIAN")
        self.assertIsNone(self.pi._PacketItem__limits)
        self.pi.limits.state = "RED"
        self.assertEqual(self.pi.limits_state, "RED")

    def test_complains_about_limits_that_arent_packetitemlimits(self):
        with self.assertRaisesRegex(
            TypeError,
            f"{self.pi.name}: limits must be a PacketItemLimits but is a str",
        ):
            self.pi.limits = ""

    def test_only_allows_a_hash(self):
        with self.assertRaisesRegex(
            TypeError,
            f"{self.pi.name}: meta must be a dict but is a int",
        ):
            self.pi.meta = 1

    def test_sets_the_meta_hash(self):
        self.pi.meta = {"TYPE": ["float32", "uint8"], "TEST": ["test string"]}
        self.assertEqual(self.pi.meta["TYPE"], ["float32", "uint8"])
        self.assertEqual(self.pi.meta["TEST"], ["test string"])
        config = self.pi.to_config("TELEMETRY", "BIG_ENDIAN")
        self.assertIn("META TYPE float32 uint8", config)
        self.assertIn('META TEST "test string"', config)
        self.pi.meta = None  # Clear the meta hash
        self.assertEqual(len(self.pi.meta), 0)  # Clearing it results in empty hash

    def test_duplicates_the_entire_packet_item(self):
        pi2 = self.pi.clone()
        self.assertIsInstance(pi2, PacketItem)

    def test_converts_to_a_hash(self):
        self.pi.format_string = "%5.1f"
        self.pi.id_value = 10
        self.pi.original_array_size = 64
        self.pi.array_size = 64
        self.pi.states = {"TRUE": 1, "FALSE": 0}
        self.pi.read_conversion = Conversion()
        self.pi.write_conversion = Conversion()
        self.pi.description = "description"
        self.pi.units_full = "Celsius"
        self.pi.units = "C"
        self.pi.default = 0
        self.pi.minimum = 0
        self.pi.maximum = 100
        self.pi.required = True
        self.pi.hazardous = {"TRUE": None, "FALSE": "NO!"}
        self.pi.messages_disabled = {"TRUE": True, "FALSE": None}
        self.pi.state_colors = {"TRUE": "GREEN", "FALSE": "RED"}
        pil = PacketItemLimits()
        pil.enabled = False
        pil.values = {"DEFAULT": [0, 1, 2, 3, 4, 5]}
        pil.state = "RED_LOW"
        r = LimitsResponse()
        pil.response = r
        pil.persistence_setting = 1
        pil.persistence_count = 2
        self.pi.limits = pil
        self.pi.obfuscate = True

        item = self.pi.as_json()
        self.assertEqual(item["name"], "TEST")
        self.assertEqual(item["bit_offset"], 0)
        self.assertEqual(item["bit_size"], 32)
        self.assertEqual(item["data_type"], "UINT")
        self.assertEqual(item["endianness"], "BIG_ENDIAN")
        self.assertEqual(item["array_size"], 64)
        self.assertEqual(item["overflow"], "ERROR")
        self.assertEqual(item["format_string"], "%5.1f")
        self.assertIsInstance(item["read_conversion"], dict)
        self.assertIsInstance(item["write_conversion"], dict)
        self.assertEqual(item["id_value"], 10)
        true_hash = {"value": 1, "color": "GREEN", "messages_disabled": True}
        false_hash = {"value": 0, "hazardous": "NO!", "color": "RED"}
        self.assertEqual(item["states"], {"TRUE": true_hash, "FALSE": false_hash})
        self.assertEqual(item["description"], "description")
        self.assertEqual(item["units_full"], "Celsius")
        self.assertEqual(item["units"], "C")
        self.assertEqual(item["default"], 0)
        # range turns into minimum and maximum
        self.assertEqual(item["minimum"], 0)
        self.assertEqual(item["maximum"], 100)
        self.assertTrue(item["required"])
        self.assertFalse(item["limits"]["enabled"])
        # State is actually stored in Redis so it doesn't make sense to return via PacketItemLimits
        self.assertIn("LimitsResponse", item["limits"]["response"])
        self.assertEqual(item["limits"]["persistence_setting"], 1)
        # limits values are broken out by set and individual values
        self.assertEqual(item["limits"]["DEFAULT"]["red_low"], 0)
        self.assertEqual(item["limits"]["DEFAULT"]["yellow_low"], 1)
        self.assertEqual(item["limits"]["DEFAULT"]["yellow_high"], 2)
        self.assertEqual(item["limits"]["DEFAULT"]["red_high"], 3)
        self.assertEqual(item["limits"]["DEFAULT"]["green_low"], 4)
        self.assertEqual(item["limits"]["DEFAULT"]["green_high"], 5)
        self.assertTrue(item["obfuscate"])
        self.assertIsNone(item.get("meta"))
