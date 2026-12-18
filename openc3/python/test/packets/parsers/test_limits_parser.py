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
import tempfile
import unittest
from unittest.mock import *

from openc3.config.config_parser import ConfigParser
from openc3.packets.packet_config import PacketConfig
from openc3.top_level import get_class_from_module
from openc3.utilities.string import filename_to_module
from test.test_helper import *


class TestLimitsParser(unittest.TestCase):
    def setUp(self):
        self.pc = PacketConfig()

    def test_complains_if_a_current_item_is_not_defined(self):
        tf = tempfile.NamedTemporaryFile(mode="w")
        tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
        tf.write("  LIMITS mylimits 1 ENABLED 0 10 20 30 12 18\n")
        tf.seek(0)
        with self.assertRaisesRegex(ConfigParser.Error, "No current item for LIMITS"):
            self.pc.process_file(tf.name, "TGT1")
        tf.close()

    def test_complains_if_there_are_not_enough_parameters(self):
        tf = tempfile.NamedTemporaryFile(mode="w")
        tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
        tf.write('  ITEM myitem 0 8 UINT "Test Item"\n')
        tf.write("    LIMITS DEFAULT 1 ENABLED 0 10 20 30 12\n")
        tf.seek(0)
        with self.assertRaisesRegex(ConfigParser.Error, "Must give both a green low and green high"):
            self.pc.process_file(tf.name, "TGT1")
        tf.close()

        tf = tempfile.NamedTemporaryFile(mode="w")
        tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
        tf.write('  ITEM myitem 0 8 UINT "Test Item"\n')
        tf.write("    LIMITS DEFAULT 1 ENABLED 0 10 20\n")
        tf.seek(0)
        with self.assertRaisesRegex(ConfigParser.Error, "Not enough parameters for LIMITS"):
            self.pc.process_file(tf.name, "TGT1")
        tf.close()

    def test_complains_if_there_are_too_many_parameters(self):
        tf = tempfile.NamedTemporaryFile(mode="w")
        tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
        tf.write('  ITEM myitem 0 8 UINT "Test Item"\n')
        tf.write("    LIMITS DEFAULT 1 ENABLED 0 10 20 30 12 18 20\n")
        tf.seek(0)
        with self.assertRaisesRegex(ConfigParser.Error, "Too many parameters for LIMITS"):
            self.pc.process_file(tf.name, "TGT1")
        tf.close()

    def test_complains_if_applied_to_a_command_parameter(self):
        tf = tempfile.NamedTemporaryFile(mode="w")
        tf.write('COMMAND tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
        tf.write('  APPEND_PARAMETER item1 16 UINT 0 0 0 "Item"\n')
        tf.write("    LIMITS DEFAULT 3 ENABLED 1 2 6 7 3 5\n")
        tf.seek(0)
        with self.assertRaisesRegex(ConfigParser.Error, "LIMITS only applies to telemetry items"):
            self.pc.process_file(tf.name, "TGT1")
        tf.close()

    def test_distinguishes_adjacent_uint64_alarm_thresholds(self):
        red = 2**64 - 2
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('TELEMETRY tgt1 pkt1 BIG_ENDIAN "Packet"\n')
            tf.write('  APPEND_ITEM count 64 UINT "Counter"\n')
            tf.write(f"    LIMITS SAFE 1 ENABLED NONE NONE {red - 1} {red}\n")
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")

        packet = self.pc.telemetry["TGT1"]["PKT1"]
        for value, state in [(red - 2, "GREEN"), (red - 1, "YELLOW_HIGH"), (red, "RED_HIGH"), (red + 1, "RED_HIGH")]:
            with self.subTest(value=value):
                packet.buffer = bytearray(value.to_bytes(8, "big"))
                packet.check_limits("SAFE")
                self.assertEqual(packet.read("COUNT"), value)
                self.assertEqual(packet.get_item("COUNT").limits.state, state)

    def test_creates_limits_without_a_default_limits_set(self):
        tf = tempfile.NamedTemporaryFile(mode="w")
        tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
        tf.write('  APPEND_ITEM item1 16 UINT "Item"\n')
        tf.write("    LIMITS TVAC 3 ENABLED 1 2 6 7 3 5\n")
        tf.seek(0)
        self.pc.process_file(tf.name, "TGT1")
        pkt = self.pc.telemetry["TGT1"]["PKT1"]
        item = pkt.items["ITEM1"]
        self.assertEqual(item.limits.values, {"TVAC": [1.0, 2.0, 6.0, 7.0, 3.0, 5.0]})
        self.assertTrue(item.limits.enabled)
        self.assertEqual(item.limits.persistence_setting, 3)
        self.assertIn(item, pkt.limits_items)
        self.assertIn("TVAC", self.pc.limits_sets)
        limits = item.as_json()["limits"]
        self.assertEqual(
            limits["TVAC"],
            {
                "red_low": 1.0,
                "yellow_low": 2.0,
                "yellow_high": 6.0,
                "red_high": 7.0,
                "green_low": 3.0,
                "green_high": 5.0,
            },
        )
        self.assertNotIn("DEFAULT", limits)
        tf.close()

    def test_complains_if_states_are_defined(self):
        tf = tempfile.NamedTemporaryFile(mode="w")
        tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
        tf.write('  APPEND_ITEM item1 16 UINT "Item"\n')
        tf.write("    STATE ONE 1\n")
        tf.write("    LIMITS TVAC 3 ENABLED 1 2 6 7 3 5\n")
        tf.seek(0)
        with self.assertRaisesRegex(ConfigParser.Error, "Items with STATE can't define LIMITS values"):
            self.pc.process_file(tf.name, "TGT1")
        tf.close()

    def test_sets_a_warning_if_a_new_limits_set_persistence_isnt_consistent_with_default(
        self,
    ):
        tf = tempfile.NamedTemporaryFile(mode="w")
        tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
        tf.write('  APPEND_ID_ITEM item1 16 UINT 1 "Item"\n')
        tf.write("    LIMITS DEFAULT 3 ENABLED 1 2 6 7 3 5\n")
        tf.write("    LIMITS TVAC 1 ENABLED 1 2 6 7 3 5\n")
        tf.seek(0)
        self.pc.process_file(tf.name, "TGT1")
        self.assertIn("persistence setting conflict with DEFAULT", self.pc.warnings[-1])
        tf.close()

    def test_sets_a_warning_if_a_new_limits_set_enable_isnt_consistent_with_default(
        self,
    ):
        tf = tempfile.NamedTemporaryFile(mode="w")
        tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
        tf.write('  APPEND_ID_ITEM item1 16 UINT 1 "Item"\n')
        tf.write("    LIMITS DEFAULT 3 ENABLED 1 2 6 7 3 5\n")
        tf.write("    LIMITS TVAC 3 DISABLED 1 2 6 7 3 5\n")
        tf.seek(0)
        self.pc.process_file(tf.name, "TGT1")
        self.assertIn("enable setting conflict with DEFAULT", self.pc.warnings[-1])
        tf.close()

    def test_records_2_warnings_if_a_new_limits_set_persistence_and_enable_isnt_consistent_with_default(
        self,
    ):
        tf = tempfile.NamedTemporaryFile(mode="w")
        tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
        tf.write('  APPEND_ID_ITEM item1 16 UINT 1 "Item"\n')
        tf.write("    LIMITS DEFAULT 3 ENABLED 1 2 6 7 3 5\n")
        tf.write("    LIMITS TVAC 1 DISABLED 1 2 6 7 3 5\n")
        tf.seek(0)
        self.pc.process_file(tf.name, "TGT1")
        self.assertEqual(len(self.pc.warnings), 2)
        tf.close()

    def test_complains_if_the_second_parameter_isnt_a_number(self):
        tf = tempfile.NamedTemporaryFile(mode="w")
        tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
        tf.write('  APPEND_ITEM item1 16 UINT "Item"\n')
        tf.write("    LIMITS DEFAULT TRUE ENABLED 1 2 6 7 3 5\n")
        tf.seek(0)
        with self.assertRaisesRegex(ConfigParser.Error, "Persistence must be an integer"):
            self.pc.process_file(tf.name, "TGT1")
        tf.close()

    def test_complains_if_the_third_parameter_isnt_enabled_or_disabled(self):
        tf = tempfile.NamedTemporaryFile(mode="w")
        tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
        tf.write('  APPEND_ITEM item1 16 UINT "Item"\n')
        tf.write("    LIMITS DEFAULT 3 TRUE 1 2 6 7 3 5\n")
        tf.seek(0)
        with self.assertRaisesRegex(ConfigParser.Error, "Initial LIMITS state must be ENABLED or DISABLED"):
            self.pc.process_file(tf.name, "TGT1")
        tf.close()

    def test_complains_if_the_fourth_through_ninth_parameter_arent_numbers(self):
        msgs = [
            "",
            "",
            "",
            "",
            "red low",
            "yellow low",
            "yellow high",
            "red high",
            "green low",
            "green high",
        ]
        for index in range(4, 10):
            tf = tempfile.NamedTemporaryFile(mode="w")
            tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
            tf.write('  APPEND_ITEM item1 16 UINT "Item"\n')
            limits = ["LIMITS", "DEFAULT", "3", "ENABLED", "1", "2", "6", "7", "3", "5"]
            limits[index] = "X"
            tf.write(" ".join(limits))
            tf.seek(0)
            with self.assertRaisesRegex(ConfigParser.Error, f"Invalid {msgs[index]} limit value"):
                self.pc.process_file(tf.name, "TGT1")
            tf.close()

    def test_complains_if_the_4_limits_are_out_of_order(self):
        tf = tempfile.NamedTemporaryFile(mode="w")
        tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
        tf.write('  APPEND_ITEM item1 16 UINT "Item"\n')
        tf.write("    LIMITS DEFAULT 3 ENABLED 2 1 3 4\n")
        tf.seek(0)
        with self.assertRaisesRegex(
            ConfigParser.Error,
            "Invalid limits specified. Ensure yellow limits are within red limits.",
        ):
            self.pc.process_file(tf.name, "TGT1")
        tf.close()

        tf = tempfile.NamedTemporaryFile(mode="w")
        tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
        tf.write('  APPEND_ITEM item1 16 UINT "Item"\n')
        tf.write("    LIMITS DEFAULT 3 ENABLED 1 5 3 7\n")
        tf.seek(0)
        with self.assertRaisesRegex(
            ConfigParser.Error,
            "Invalid limits specified. Ensure yellow limits are within red limits.",
        ):
            self.pc.process_file(tf.name, "TGT1")
        tf.close()

        tf = tempfile.NamedTemporaryFile(mode="w")
        tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
        tf.write('  APPEND_ITEM item1 16 UINT "Item"\n')
        tf.write("    LIMITS DEFAULT 3 ENABLED 1 2 5 4\n")
        tf.seek(0)
        with self.assertRaisesRegex(
            ConfigParser.Error,
            "Invalid limits specified. Ensure yellow limits are within red limits.",
        ):
            self.pc.process_file(tf.name, "TGT1")
        tf.close()

        tf = tempfile.NamedTemporaryFile(mode="w")
        tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
        tf.write('  APPEND_ITEM item1 16 UINT "Item"\n')
        tf.write("    LIMITS DEFAULT 3 ENABLED 1 2 3 0\n")
        tf.seek(0)
        with self.assertRaisesRegex(
            ConfigParser.Error,
            "Invalid limits specified. Ensure yellow limits are within red limits.",
        ):
            self.pc.process_file(tf.name, "TGT1")
        tf.close()

    def test_complains_if_the_6_limits_are_out_of_order(self):
        tf = tempfile.NamedTemporaryFile(mode="w")
        tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
        tf.write('  APPEND_ITEM item1 16 UINT "Item"\n')
        tf.write("    LIMITS DEFAULT 3 ENABLED 1 2 6 7 0 5\n")
        tf.seek(0)
        with self.assertRaisesRegex(
            ConfigParser.Error,
            "Invalid limits specified. Ensure green limits are within yellow limits.",
        ):
            self.pc.process_file(tf.name, "TGT1")
        tf.close()

        tf = tempfile.NamedTemporaryFile(mode="w")
        tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
        tf.write('  APPEND_ITEM item1 16 UINT "Item"\n')
        tf.write("    LIMITS DEFAULT 3 ENABLED 1 3 6 7 2 5\n")
        tf.seek(0)
        with self.assertRaisesRegex(
            ConfigParser.Error,
            "Invalid limits specified. Ensure green limits are within yellow limits.",
        ):
            self.pc.process_file(tf.name, "TGT1")
        tf.close()

        tf = tempfile.NamedTemporaryFile(mode="w")
        tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
        tf.write('  APPEND_ITEM item1 16 UINT "Item"\n')
        tf.write("    LIMITS DEFAULT 3 ENABLED 1 2 6 8 3 7\n")
        tf.seek(0)
        with self.assertRaisesRegex(
            ConfigParser.Error,
            "Invalid limits specified. Ensure green limits are within yellow limits.",
        ):
            self.pc.process_file(tf.name, "TGT1")
        tf.close()

        tf = tempfile.NamedTemporaryFile(mode="w")
        tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
        tf.write('  APPEND_ITEM item1 16 UINT "Item"\n')
        tf.write("    LIMITS DEFAULT 3 ENABLED 1 2 6 8 3 9\n")
        tf.seek(0)
        with self.assertRaisesRegex(
            ConfigParser.Error,
            "Invalid limits specified. Ensure green limits are within yellow limits.",
        ):
            self.pc.process_file(tf.name, "TGT1")
        tf.close()

        tf = tempfile.NamedTemporaryFile(mode="w")
        tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
        tf.write('  APPEND_ITEM item1 16 UINT "Item"\n')
        tf.write("    LIMITS DEFAULT 3 ENABLED 1 2 6 8 4 3\n")
        tf.seek(0)
        with self.assertRaisesRegex(
            ConfigParser.Error,
            "Invalid limits specified. Ensure green limits are within yellow limits.",
        ):
            self.pc.process_file(tf.name, "TGT1")
        tf.close()

    def test_takes_4_limits_values(self):
        tf = tempfile.NamedTemporaryFile(mode="w")
        tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
        tf.write('  APPEND_ITEM item1 16 UINT "Item"\n')
        tf.write("    LIMITS DEFAULT 1 ENABLED 1 2 6 7\n")
        tf.seek(0)
        self.pc.process_file(tf.name, "TGT1")
        item = self.pc.telemetry["TGT1"]["PKT1"].items["ITEM1"]
        self.assertIsNotNone(item.limits.values["DEFAULT"])
        self.pc.telemetry["TGT1"]["PKT1"].buffer = b"\x04\x00"
        self.pc.telemetry["TGT1"]["PKT1"].enable_limits("ITEM1")
        self.pc.telemetry["TGT1"]["PKT1"].check_limits()
        self.assertEqual(item.limits.state, "GREEN")
        self.assertEqual(self.pc.telemetry["TGT1"]["PKT1"].limits_items, [item])
        tf.close()

    def test_takes_6_limits_values(self):
        tf = tempfile.NamedTemporaryFile(mode="w")
        tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
        tf.write('  APPEND_ITEM item1 16 UINT "Item"\n')
        tf.write("    LIMITS DEFAULT 1 ENABLED 1 2 6 7 3 5\n")
        tf.seek(0)
        self.pc.process_file(tf.name, "TGT1")
        item = self.pc.telemetry["TGT1"]["PKT1"].items["ITEM1"]
        self.assertIsNotNone(item.limits.values["DEFAULT"])
        self.pc.telemetry["TGT1"]["PKT1"].buffer = b"\x04\x00"
        self.pc.telemetry["TGT1"]["PKT1"].enable_limits("ITEM1")
        self.pc.telemetry["TGT1"]["PKT1"].check_limits()
        self.assertEqual(item.limits.state, "BLUE")
        self.assertEqual(self.pc.telemetry["TGT1"]["PKT1"].limits_items, [item])
        tf.close()

    def test_create_multiple_limits_sets(self):
        tf = tempfile.NamedTemporaryFile(mode="w")
        tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
        tf.write('  APPEND_ITEM item1 16 UINT "Item"\n')
        tf.write("    LIMITS DEFAULT 1 ENABLED 1 2 6 7\n")
        tf.write("    LIMITS TVAC 1 ENABLED 1 2 6 7\n")
        tf.seek(0)
        self.pc.process_file(tf.name, "TGT1")
        item = self.pc.telemetry["TGT1"]["PKT1"].items["ITEM1"]
        self.assertEqual(len(item.limits.values), 2)
        self.assertIsNotNone(item.limits.values.get("DEFAULT"))
        self.assertIsNotNone(item.limits.values.get("TVAC"))
        tf.close()

    def process_lines(self, *lines):
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            for line in lines:
                tf.write(f"{line}\n")
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")

    def test_creates_limits_sets_defined_before_default(self):
        self.process_lines(
            'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"',
            '  APPEND_ITEM item1 16 UINT "Item"',
            "    LIMITS TVAC 1 ENABLED 1 2 6 7",
            "    LIMITS DEFAULT 1 ENABLED 0 3 5 8",
            '  APPEND_ITEM item2 16 UINT "Item"',
            "    LIMITS DEFAULT 1 ENABLED 1 2 6 7",
        )
        item = self.pc.telemetry["TGT1"]["PKT1"].items["ITEM1"]
        self.assertEqual(item.limits.values, {"TVAC": [1.0, 2.0, 6.0, 7.0], "DEFAULT": [0.0, 3.0, 5.0, 8.0]})
        self.assertEqual([warning for warning in self.pc.warnings if "limits" in warning], [])

    def test_creates_multiple_limits_sets_without_default(self):
        self.process_lines(
            'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"',
            '  APPEND_ITEM item1 16 UINT "Item"',
            "    LIMITS TVAC 1 ENABLED 1 2 6 7",
            "    LIMITS SAFE 1 ENABLED 1 2 6 7",
            '  APPEND_ITEM item2 16 UINT "Item"',
        )
        item = self.pc.telemetry["TGT1"]["PKT1"].items["ITEM1"]
        self.assertEqual(item.limits.values, {"TVAC": [1.0, 2.0, 6.0, 7.0], "SAFE": [1.0, 2.0, 6.0, 7.0]})
        self.assertEqual([warning for warning in self.pc.warnings if "limits" in warning], [])

    def test_sets_a_warning_if_limits_sets_without_default_arent_consistent(self):
        self.process_lines(
            'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"',
            '  APPEND_ITEM item1 16 UINT "Item"',
            "    LIMITS TVAC 1 ENABLED 1 2 6 7",
            "    LIMITS SAFE 2 ENABLED 1 2 6 7",
        )
        self.assertEqual(
            [warning for warning in self.pc.warnings if "limits" in warning],
            ["TELEMETRY Item TGT1 PKT1 ITEM1 SAFE limits persistence setting conflict with TVAC"],
        )

    def test_sets_a_warning_if_default_defined_after_another_limits_set_isnt_consistent(self):
        self.process_lines(
            'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"',
            '  APPEND_ITEM item1 16 UINT "Item"',
            "    LIMITS TVAC 3 ENABLED 1 2 6 7",
            "    LIMITS DEFAULT 1 ENABLED 1 2 6 7",
        )
        self.assertEqual(
            [warning for warning in self.pc.warnings if "limits" in warning],
            ["TELEMETRY Item TGT1 PKT1 ITEM1 DEFAULT limits persistence setting conflict with TVAC"],
        )
        self.assertEqual(self.pc.telemetry["TGT1"]["PKT1"].items["ITEM1"].limits.persistence_setting, 1)

    def test_names_the_previous_limits_set_in_the_warning(self):
        self.process_lines(
            'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"',
            '  APPEND_ITEM item1 16 UINT "Item"',
            "    LIMITS DEFAULT 1 ENABLED 1 2 6 7",
            "    LIMITS TVAC 2 ENABLED 1 2 6 7",
            # SAFE matches DEFAULT but the persistence is now TVAC's
            "    LIMITS SAFE 1 ENABLED 1 2 6 7",
        )
        self.assertEqual(
            [warning for warning in self.pc.warnings if "limits" in warning],
            [
                "TELEMETRY Item TGT1 PKT1 ITEM1 TVAC limits persistence setting conflict with DEFAULT",
                "TELEMETRY Item TGT1 PKT1 ITEM1 SAFE limits persistence setting conflict with TVAC",
            ],
        )

    def test_names_a_redefined_limits_set_as_the_previous_set(self):
        self.process_lines(
            'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"',
            '  APPEND_ITEM item1 16 UINT "Item"',
            "    LIMITS DEFAULT 1 ENABLED 1 2 6 7",
            "    LIMITS TVAC 1 ENABLED 1 2 6 7",
            "    LIMITS DEFAULT 2 ENABLED 1 2 6 7",
            # SAFE matches TVAC but the persistence is now the redefined DEFAULT's
            "    LIMITS SAFE 1 ENABLED 1 2 6 7",
        )
        self.assertEqual(
            [warning for warning in self.pc.warnings if "limits" in warning],
            [
                "TELEMETRY Item TGT1 PKT1 ITEM1 DEFAULT limits persistence setting conflict with TVAC",
                "TELEMETRY Item TGT1 PKT1 ITEM1 SAFE limits persistence setting conflict with DEFAULT",
            ],
        )


class TestLimitsParserUndefinedLimits(unittest.TestCase):
    def setUp(self):
        self.pc = PacketConfig()

    def parse_limits(self, *limits_lines):
        self.pc = PacketConfig()
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
            tf.write('  APPEND_ITEM item1 16 INT "Item"\n')
            for line in limits_lines:
                tf.write(f"    LIMITS {line}\n")
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")
        return self.pc.telemetry["TGT1"]["PKT1"].items["ITEM1"]

    def test_accepts_nil_null_and_none_in_any_case_for_the_red_and_yellow_limits(self):
        for word in ["nil", "NIL", "null", "Null", "none", "NONE", "None"]:
            item = self.parse_limits(f"DEFAULT 1 ENABLED {word} 10 90 {word}")
            self.assertEqual(item.limits.values["DEFAULT"], [None, 10.0, 90.0, None])

    def test_allows_only_high_or_only_low_limits(self):
        item = self.parse_limits("DEFAULT 1 ENABLED NONE NONE 90 100", "LOW 1 ENABLED 0 10 NONE NONE")
        self.assertEqual(item.limits.values["DEFAULT"], [None, None, 90.0, 100.0])
        self.assertEqual(item.limits.values["LOW"], [0.0, 10.0, None, None])

    def test_preserves_large_negative_and_green_limits(self):
        high = 2**53 + 1
        item = self.parse_limits(f"DEFAULT 1 ENABLED {-high - 2} {-high} NONE NONE 1.5 {high}")
        self.assertEqual(item.limits.values["DEFAULT"], [-high - 2, -high, None, None, 1.5, high])

    def test_allows_green_limits_with_undefined_red_limits(self):
        item = self.parse_limits("DEFAULT 1 ENABLED NONE 10 90 NONE 40 60")
        self.assertEqual(item.limits.values["DEFAULT"], [None, 10.0, 90.0, None, 40.0, 60.0])
        item = self.parse_limits("DEFAULT 1 ENABLED NONE NONE 90 NONE 40 60")
        self.assertEqual(item.limits.values["DEFAULT"], [None, None, 90.0, None, 40.0, 60.0])

    def test_checks_the_limits_state(self):
        item = self.parse_limits("DEFAULT 1 ENABLED NONE 10 90 NONE")
        packet = self.pc.telemetry["TGT1"]["PKT1"]
        packet.enable_limits("ITEM1")
        for value, state in {-1000: "YELLOW_LOW", 50: "GREEN", 1000: "YELLOW_HIGH"}.items():
            packet.write("ITEM1", value)
            packet.check_limits(ignore_persistence=True)
            self.assertEqual(item.limits.state, state)

    def test_complains_if_all_the_red_and_yellow_limits_are_undefined(self):
        for values in ["NONE NONE NONE NONE", "NONE NONE NONE NONE 1 2"]:
            with self.assertRaisesRegex(ConfigParser.Error, "At least one red or yellow limit must be defined"):
                self.parse_limits(f"DEFAULT 1 ENABLED {values}")

    def test_complains_if_the_defined_limits_are_out_of_order(self):
        for values in [
            "NONE 5 3 NONE",
            "5 NONE NONE 3",
            "5 NONE NONE 5",
            "NONE NONE 5 4",
            "2 1 NONE NONE",
            "NONE 5 NONE 3",
            "5 NONE 3 NONE",
        ]:
            with self.assertRaisesRegex(ConfigParser.Error, "Ensure yellow limits are within red limits", msg=values):
                self.parse_limits(f"DEFAULT 1 ENABLED {values}")

    def test_complains_if_the_green_limits_are_outside_the_defined_limits(self):
        for values in [
            "NONE 10 90 NONE 5 60",
            "NONE 10 90 NONE 40 95",
            "0 NONE NONE 100 -1 50",
            "NONE NONE 90 NONE 40 95",
        ]:
            with self.assertRaisesRegex(ConfigParser.Error, "Ensure green limits are within yellow limits", msg=values):
                self.parse_limits(f"DEFAULT 1 ENABLED {values}")

    def test_round_trips_undefined_limits_through_to_config(self):
        item = self.parse_limits("DEFAULT 1 ENABLED NONE 10 90 NONE", "HIGH 1 ENABLED NONE NONE 90 100 40 60")
        config = item.to_config("TELEMETRY", "BIG_ENDIAN")
        self.assertIn("LIMITS DEFAULT 1 ENABLED NONE 10.0 90.0 NONE\n", config)
        self.assertIn("LIMITS HIGH 1 ENABLED NONE NONE 90.0 100.0 40.0 60.0\n", config)
        self.assertEqual(
            item.as_json()["limits"]["DEFAULT"],
            {"red_low": None, "yellow_low": 10.0, "yellow_high": 90.0, "red_high": None},
        )
        lines = [line.strip().removeprefix("LIMITS ") for line in config.splitlines() if "LIMITS" in line]
        reparsed = self.parse_limits(*lines)
        self.assertEqual(reparsed.limits.values, item.limits.values)


class TestLimitsParserChangeLimits(unittest.TestCase):
    def setUp(self):
        self.pc = PacketConfig()

    def parse_limits(self, item_def, *limits_lines):
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
            tf.write(f"  {item_def}\n")
            for line in limits_lines:
                tf.write(f"    {line}\n")
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")
        return self.pc.telemetry["TGT1"]["PKT1"].items["ITEM1"]

    def test_creates_sequence_change_and_static_limits(self):
        for change_type in ["SEQUENCE", "CHANGE", "STATIC"]:
            self.pc = PacketConfig()
            item = self.parse_limits(
                'APPEND_ITEM item1 16 UINT "Item"', f"LIMITS DEFAULT 2 DISABLED {change_type.lower()} yellow"
            )
            self.assertEqual(item.limits.change_type, change_type)
            self.assertEqual(item.limits.change_color, "YELLOW")
            self.assertIsNone(item.limits.values)
            self.assertFalse(item.limits.enabled)
            self.assertEqual(item.limits.persistence_setting, 2)
            self.assertIn(item, self.pc.telemetry["TGT1"]["PKT1"].limits_items)

    def test_keeps_persistence_above_1_without_warning(self):
        for change_type in ["SEQUENCE", "CHANGE", "STATIC"]:
            self.pc = PacketConfig()
            item = self.parse_limits('APPEND_ITEM item1 16 UINT "Item"', f"LIMITS DEFAULT 3 ENABLED {change_type} RED")
            self.assertEqual(item.limits.persistence_setting, 3)
            self.assertFalse(any("persistence" in warning for warning in self.pc.warnings))

    def test_allows_change_and_static_on_string_items(self):
        item = self.parse_limits('APPEND_ITEM item1 64 STRING "Item"', "LIMITS DEFAULT 1 ENABLED STATIC RED")
        self.assertEqual(item.limits.change_type, "STATIC")

    def test_complains_about_sequence_on_non_numeric_or_array_items(self):
        with self.assertRaisesRegex(
            ConfigParser.Error, "SEQUENCE limits can only be applied to INT, UINT, FLOAT, or DERIVED items"
        ):
            self.parse_limits('APPEND_ITEM item1 64 STRING "Item"', "LIMITS DEFAULT 1 ENABLED SEQUENCE RED")
        with self.assertRaisesRegex(ConfigParser.Error, "SEQUENCE limits can't be applied to array items"):
            self.parse_limits('APPEND_ARRAY_ITEM item1 8 UINT 64 "Item"', "LIMITS DEFAULT 1 ENABLED SEQUENCE RED")

    def test_complains_about_invalid_colors(self):
        with self.assertRaisesRegex(ConfigParser.Error, "SEQUENCE limits color must be RED or YELLOW"):
            self.parse_limits('APPEND_ITEM item1 16 UINT "Item"', "LIMITS DEFAULT 1 ENABLED SEQUENCE GREEN")

    def test_complains_about_the_wrong_number_of_parameters(self):
        with self.assertRaisesRegex(ConfigParser.Error, "Not enough parameters for LIMITS"):
            self.parse_limits('APPEND_ITEM item1 16 UINT "Item"', "LIMITS DEFAULT 1 ENABLED SEQUENCE")
        with self.assertRaisesRegex(ConfigParser.Error, "Too many parameters for LIMITS"):
            self.parse_limits('APPEND_ITEM item1 16 UINT "Item"', "LIMITS DEFAULT 1 ENABLED SEQUENCE RED 5 6")

    def test_defaults_the_sequence_step_to_1(self):
        item = self.parse_limits('APPEND_ITEM item1 16 UINT "Item"', "LIMITS DEFAULT 1 ENABLED SEQUENCE RED")
        self.assertEqual(item.limits.sequence_step, 1)
        self.assertIn("LIMITS DEFAULT 1 ENABLED SEQUENCE RED\n", item.to_config("TELEMETRY", "BIG_ENDIAN"))
        self.assertEqual(
            item.as_json()["limits"]["DEFAULT"],
            {"change_type": "SEQUENCE", "change_color": "RED", "sequence_step": 1},
        )

    def test_creates_sequence_limits_with_a_step(self):
        item = self.parse_limits('APPEND_ITEM item1 16 INT "Item"', "LIMITS DEFAULT 1 ENABLED SEQUENCE RED -2")
        self.assertEqual(item.limits.sequence_step, -2)
        self.assertIn("LIMITS DEFAULT 1 ENABLED SEQUENCE RED -2\n", item.to_config("TELEMETRY", "BIG_ENDIAN"))
        self.assertEqual(item.as_json()["limits"]["DEFAULT"]["sequence_step"], -2)
        self.assertEqual(item.limits.as_json()["sequence_step"], -2)

    def test_complains_about_invalid_sequence_steps(self):
        with self.assertRaisesRegex(ConfigParser.Error, "SEQUENCE step must be an integer"):
            self.parse_limits('APPEND_ITEM item1 16 UINT "Item"', "LIMITS DEFAULT 1 ENABLED SEQUENCE RED 1.5")
        with self.assertRaisesRegex(ConfigParser.Error, "SEQUENCE step can't be zero"):
            self.parse_limits('APPEND_ITEM item1 16 UINT "Item"', "LIMITS DEFAULT 1 ENABLED SEQUENCE RED 0")
        with self.assertRaisesRegex(ConfigParser.Error, "SEQUENCE step must be an integer"):
            self.parse_limits('APPEND_ITEM item1 16 UINT "Item"', "LIMITS DEFAULT 1 ENABLED SEQUENCE RED 0x10")

    def test_parses_a_zero_prefixed_sequence_step_as_decimal(self):
        item = self.parse_limits('APPEND_ITEM item1 16 UINT "Item"', "LIMITS DEFAULT 1 ENABLED SEQUENCE RED 010")
        self.assertEqual(item.limits.sequence_step, 10)

    def test_complains_about_a_step_on_change_and_static(self):
        for change_type in ["CHANGE", "STATIC"]:
            with self.assertRaisesRegex(ConfigParser.Error, "Only SEQUENCE limits take a step parameter"):
                self.parse_limits('APPEND_ITEM item1 16 UINT "Item"', f"LIMITS DEFAULT 1 ENABLED {change_type} RED 2")

    def test_complains_if_not_in_the_default_limits_set(self):
        with self.assertRaisesRegex(
            ConfigParser.Error, "SEQUENCE limits can only be defined in the DEFAULT limits set"
        ):
            self.parse_limits('APPEND_ITEM item1 16 UINT "Item"', "LIMITS TVAC 1 ENABLED SEQUENCE RED")

    def test_complains_if_combined_with_numeric_limits(self):
        with self.assertRaisesRegex(ConfigParser.Error, "already has LIMITS defined"):
            self.parse_limits(
                'APPEND_ITEM item1 16 UINT "Item"',
                "LIMITS DEFAULT 1 ENABLED 1 2 6 7",
                "LIMITS DEFAULT 1 ENABLED CHANGE RED",
            )
        self.pc = PacketConfig()
        with self.assertRaisesRegex(
            ConfigParser.Error, "already has CHANGE limits and can't also define numeric LIMITS"
        ):
            self.parse_limits(
                'APPEND_ITEM item1 16 UINT "Item"',
                "LIMITS DEFAULT 1 ENABLED CHANGE RED",
                "LIMITS TVAC 1 ENABLED 1 2 6 7",
            )

    def test_complains_if_combined_with_state(self):
        with self.assertRaisesRegex(ConfigParser.Error, "Items with LIMITS can't define STATE"):
            self.parse_limits('APPEND_ITEM item1 16 UINT "Item"', "LIMITS DEFAULT 1 ENABLED CHANGE RED", "STATE ON 1")

    def test_round_trips_through_to_config_and_as_json(self):
        item = self.parse_limits('APPEND_ITEM item1 16 UINT "Item"', "LIMITS DEFAULT 3 ENABLED CHANGE RED")
        self.assertIn("LIMITS DEFAULT 3 ENABLED CHANGE RED\n", item.to_config("TELEMETRY", "BIG_ENDIAN"))
        json = item.as_json()
        self.assertTrue(json["limits"]["enabled"])
        self.assertEqual(json["limits"]["persistence_setting"], 3)
        self.assertEqual(json["limits"]["DEFAULT"], {"change_type": "CHANGE", "change_color": "RED"})


GNC_MODE = [
    'APPEND_ITEM GNC_MODE 8 UINT "GNC System Internal Mode"',
    "  STATE STANDBY 1 BLUE",
    "  STATE IDLE 2 GREEN",
    "  STATE ATTITUDE_HOLD 3 YELLOW",
    "  STATE MVT_BURN 4 RED",
    "  STATE RCS_OPS 5 RED",
    "  STATE RESERVED ANY",
]


class TestStateLimitsParser(unittest.TestCase):
    def setUp(self):
        self.pc = PacketConfig()

    def parse_item(self, *lines, cmd_or_tlm="TELEMETRY"):
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write(f'{cmd_or_tlm} tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
            for line in lines:
                tf.write(f"  {line}\n")
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")
        packets = self.pc.telemetry if cmd_or_tlm == "TELEMETRY" else self.pc.commands
        return list(packets["TGT1"]["PKT1"].items.values())[-1]

    def test_defines_state_colors_in_limits_sets(self):
        item = self.parse_item(
            *GNC_MODE,
            "  LIMITS STATION_KEEPING 1 ENABLED",
            "    LIMITS_STATE STANDBY RED",
            "    LIMITS_STATE idle RED",
            "  LIMITS THRUSTER_MANEUVER 1 ENABLED",
            "    LIMITS_STATE STANDBY YELLOW",
            "    LIMITS_STATE IDLE YELLOW",
            "    LIMITS_STATE MVT_BURN GREEN",
            "    LIMITS_STATE RCS_OPS yellow",
        )
        self.assertEqual(
            item.state_colors,
            {"STANDBY": "BLUE", "IDLE": "GREEN", "ATTITUDE_HOLD": "YELLOW", "MVT_BURN": "RED", "RCS_OPS": "RED"},
        )
        self.assertEqual(
            item.limits.state_colors,
            {
                "STATION_KEEPING": {"STANDBY": "RED", "IDLE": "RED"},
                "THRUSTER_MANEUVER": {"STANDBY": "YELLOW", "IDLE": "YELLOW", "MVT_BURN": "GREEN", "RCS_OPS": "YELLOW"},
            },
        )
        self.assertTrue(item.limits.enabled)
        self.assertEqual(item.limits.persistence_setting, 1)
        self.assertIn("STATION_KEEPING", self.pc.limits_sets)
        self.assertIn("THRUSTER_MANEUVER", self.pc.limits_sets)
        self.assertEqual([warning for warning in self.pc.warnings if "conflict" in warning], [])
        self.assertIn(item, self.pc.telemetry["TGT1"]["PKT1"].limits_items or [])

    def test_overrides_the_state_colors_with_limits_state_in_the_default_set(self):
        item = self.parse_item(
            *GNC_MODE, "  LIMITS DEFAULT 1 DISABLED", "    LIMITS_STATE IDLE YELLOW", "    LIMITS_STATE RESERVED RED"
        )
        self.assertEqual(item.state_colors["IDLE"], "YELLOW")
        self.assertEqual(item.state_colors["RESERVED"], "RED")
        self.assertEqual(item.limits.state_colors, {"DEFAULT": {}})
        self.assertFalse(item.limits.enabled)

    def test_keeps_limits_disabled_when_a_state_color_follows_limits_disabled(self):
        item = self.parse_item(
            'APPEND_ITEM ITEM1 8 UINT "Item"', "  STATE ON 1", "  LIMITS DEFAULT 1 DISABLED", "  STATE OFF 0 RED"
        )
        self.assertEqual(item.state_colors, {"OFF": "RED"})
        self.assertFalse(item.limits.enabled)

    def test_checks_items_whose_only_state_colors_are_in_a_limits_set(self):
        item = self.parse_item(
            'APPEND_ITEM ITEM1 8 UINT "Item"',
            "  STATE ON 1",
            "  STATE OFF 0",
            "  LIMITS TVAC 1 ENABLED",
            "    LIMITS_STATE ON RED",
        )
        self.assertIsNone(item.state_colors)
        self.assertTrue(item.limits.enabled)
        self.assertIn(item, self.pc.telemetry["TGT1"]["PKT1"].limits_items or [])

    def test_warns_if_the_limits_sets_have_different_persistence_or_enabled_settings(self):
        self.parse_item(*GNC_MODE, "  LIMITS STATION_KEEPING 1 ENABLED", "  LIMITS THRUSTER_MANEUVER 3 DISABLED")
        self.assertIn(
            "TELEMETRY Item TGT1 PKT1 GNC_MODE THRUSTER_MANEUVER limits enable setting conflict with STATION_KEEPING",
            self.pc.warnings,
        )
        self.assertIn(
            "TELEMETRY Item TGT1 PKT1 GNC_MODE THRUSTER_MANEUVER limits persistence setting conflict with STATION_KEEPING",
            self.pc.warnings,
        )

    def test_names_the_most_recently_defined_limits_set_in_setting_conflict_warnings(self):
        self.parse_item(
            *GNC_MODE,
            "  LIMITS TVAC 3 ENABLED",
            "  LIMITS SAFE 1 ENABLED",
            "  LIMITS SURVIVAL 1 ENABLED",
            "  LIMITS TVAC 3 ENABLED",
            "  LIMITS SAFE 1 ENABLED",
        )
        self.assertEqual(
            [w for w in self.pc.warnings if "conflict" in w],
            [
                "TELEMETRY Item TGT1 PKT1 GNC_MODE TVAC limits persistence setting conflict with DEFAULT",
                "TELEMETRY Item TGT1 PKT1 GNC_MODE SAFE limits persistence setting conflict with TVAC",
                "TELEMETRY Item TGT1 PKT1 GNC_MODE TVAC limits persistence setting conflict with SURVIVAL",
                # TVAC was redefined after SURVIVAL so it's the previous set
                "TELEMETRY Item TGT1 PKT1 GNC_MODE SAFE limits persistence setting conflict with TVAC",
            ],
        )

    # Colors on the STATE keywords make the DEFAULT set, with persistence 1 and limits enabled
    def test_warns_if_a_limits_set_doesnt_match_the_default_set_from_the_state_colors(self):
        self.parse_item(*GNC_MODE, "  LIMITS TVAC 3 ENABLED")
        self.assertEqual(
            [w for w in self.pc.warnings if "conflict" in w],
            ["TELEMETRY Item TGT1 PKT1 GNC_MODE TVAC limits persistence setting conflict with DEFAULT"],
        )
        self.pc = PacketConfig()
        self.parse_item(*GNC_MODE, "  LIMITS TVAC 1 DISABLED")
        self.assertEqual(
            [w for w in self.pc.warnings if "conflict" in w],
            ["TELEMETRY Item TGT1 PKT1 GNC_MODE TVAC limits enable setting conflict with DEFAULT"],
        )

    def test_doesnt_warn_about_a_default_set_when_the_state_keywords_have_no_colors(self):
        self.parse_item(
            'APPEND_ITEM ITEM1 8 UINT "Item"',
            "  STATE ON 1",
            "  STATE OFF 0",
            "  LIMITS TVAC 3 ENABLED",
            "    LIMITS_STATE ON RED",
        )
        self.assertEqual([w for w in self.pc.warnings if "conflict" in w], [])

    def test_complains_about_limits_values(self):
        with self.assertRaisesRegex(ConfigParser.Error, "Items with STATE can't define LIMITS values"):
            self.parse_item(*GNC_MODE, "  LIMITS DEFAULT 1 ENABLED 1 2 3 4")

    def test_complains_about_bad_parameters(self):
        with self.assertRaisesRegex(ConfigParser.Error, "Not enough parameters for LIMITS"):
            self.parse_item(*GNC_MODE, "  LIMITS DEFAULT 1")
        with self.assertRaisesRegex(ConfigParser.Error, "Persistence must be an integer"):
            self.parse_item(*GNC_MODE, "  LIMITS DEFAULT X ENABLED")
        with self.assertRaisesRegex(ConfigParser.Error, "Initial LIMITS state must be ENABLED or DISABLED"):
            self.parse_item(*GNC_MODE, "  LIMITS DEFAULT 1 MAYBE")

    def test_complains_about_limits_without_values_on_an_item_without_state(self):
        with self.assertRaisesRegex(
            ConfigParser.Error, "LIMITS without limits values is only allowed on items with STATE"
        ):
            self.parse_item('APPEND_ITEM ITEM1 8 UINT "Item"', "  LIMITS DEFAULT 1 ENABLED")

    def test_complains_about_limits_state_without_a_limits_before_it(self):
        message = "LIMITS_STATE must follow a LIMITS keyword on an item with STATE"
        with self.assertRaisesRegex(ConfigParser.Error, message):
            self.parse_item(*GNC_MODE, "  LIMITS_STATE IDLE RED")
        # The LIMITS on the previous item doesn't apply
        with self.assertRaisesRegex(ConfigParser.Error, message):
            self.parse_item(
                *GNC_MODE,
                "  LIMITS TVAC 1 ENABLED",
                'APPEND_ITEM ITEM2 8 UINT "Item"',
                "  STATE ON 1",
                "  LIMITS_STATE ON RED",
            )
        with self.assertRaisesRegex(ConfigParser.Error, message):
            self.parse_item(
                'APPEND_ITEM ITEM1 8 UINT "Item"', "  LIMITS DEFAULT 1 ENABLED 1 2 3 4", "  LIMITS_STATE ON RED"
            )

    def test_complains_about_bad_limits_state_parameters(self):
        with self.assertRaisesRegex(ConfigParser.Error, "Not enough parameters for LIMITS_STATE"):
            self.parse_item(*GNC_MODE, "  LIMITS TVAC 1 ENABLED", "    LIMITS_STATE IDLE")
        with self.assertRaisesRegex(ConfigParser.Error, "State 'NOPE' does not exist for item GNC_MODE"):
            self.parse_item(*GNC_MODE, "  LIMITS TVAC 1 ENABLED", "    LIMITS_STATE NOPE RED")
        with self.assertRaisesRegex(
            ConfigParser.Error, "Invalid state color 'PURPLE'. Must be one of GREEN, YELLOW, RED, BLUE"
        ):
            self.parse_item(*GNC_MODE, "  LIMITS TVAC 1 ENABLED", "    LIMITS_STATE IDLE PURPLE")
        with self.assertRaisesRegex(ConfigParser.Error, "LIMITS_STATE only applies to telemetry items"):
            self.parse_item(
                'APPEND_PARAMETER ITEM1 8 UINT 0 2 0 "Item"',
                "  STATE ON 1",
                "  LIMITS_STATE ON RED",
                cmd_or_tlm="COMMAND",
            )

    def test_round_trips_through_to_config_and_as_json(self):
        item = self.parse_item(
            *GNC_MODE,
            "  LIMITS DEFAULT 2 ENABLED",
            "  LIMITS STATION_KEEPING 2 ENABLED",
            "    LIMITS_STATE STANDBY RED",
            '    LIMITS_STATE "IDLE" RED',
        )
        config = item.to_config("TELEMETRY", "LITTLE_ENDIAN")
        self.assertIn("    STATE STANDBY 1 BLUE\n", config)
        self.assertIn(
            "    LIMITS DEFAULT 2 ENABLED\n    LIMITS STATION_KEEPING 2 ENABLED\n      LIMITS_STATE STANDBY RED\n      LIMITS_STATE IDLE RED\n",
            config,
        )

        json = item.as_json()
        self.assertEqual(json["states"]["STANDBY"]["color"], "BLUE")
        self.assertEqual(json["limits"]["persistence_setting"], 2)
        self.assertEqual(json["limits"]["STATION_KEEPING"], {"state_colors": {"STANDBY": "RED", "IDLE": "RED"}})
        self.assertNotIn("DEFAULT", json["limits"])

        self.pc = PacketConfig()
        reparsed = self.parse_item(*[line.strip() for line in config.splitlines()])
        self.assertEqual(reparsed.state_colors, item.state_colors)
        self.assertEqual(reparsed.limits.state_colors, item.limits.state_colors)
        self.assertEqual(reparsed.limits.persistence_setting, 2)


CUSTOM_FILE = "test/packets/parsers/my_custom_limits.py"


class TestLimitsParserCustomLimits(unittest.TestCase):
    def setUp(self):
        self.pc = PacketConfig()

    def parse_limits(self, *limits_lines, cmd_or_tlm="TELEMETRY"):
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write(f'{cmd_or_tlm} tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
            if cmd_or_tlm == "COMMAND":
                tf.write('  APPEND_PARAMETER item1 16 UINT 0 0 0 "Item"\n')
            else:
                tf.write('  APPEND_ITEM item1 16 UINT "Item"\n')
            for line in limits_lines:
                tf.write(f"    {line}\n")
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")
        return self.pc.telemetry["TGT1"]["PKT1"].items["ITEM1"]

    def limits_warnings(self):
        return [warning for warning in self.pc.warnings if "limits" in warning]

    def test_creates_custom_limits_for_the_limits_set(self):
        item = self.parse_limits(f"LIMITS TVAC 2 DISABLED CUSTOM {CUSTOM_FILE} 1 2")
        custom = item.limits.custom["TVAC"]
        self.assertEqual(custom.__class__.__name__, "MyCustomLimits")
        self.assertEqual(custom.args, ["1", "2"])
        self.assertEqual(item.limits.custom_filename("TVAC"), CUSTOM_FILE)
        self.assertEqual(item.limits.custom_params("TVAC"), ["1", "2"])
        self.assertIsNone(item.limits.values)
        self.assertEqual(item.limits.persistence_setting, 2)
        self.assertFalse(item.limits.enabled)
        self.assertIn(item, self.pc.telemetry["TGT1"]["PKT1"].limits_items or [])
        self.assertIn("TVAC", self.pc.limits_sets)

    def test_creates_custom_limits_without_parameters(self):
        item = self.parse_limits(f"LIMITS DEFAULT 1 ENABLED CUSTOM {CUSTOM_FILE}")
        self.assertEqual(item.limits.custom_params("DEFAULT"), [])
        self.assertTrue(item.limits.enabled)

    def test_leaves_the_custom_limits_class_own_filename_and_params_alone(self):
        own_file = "test/packets/parsers/own_params_custom_limits.py"
        item = self.parse_limits(f"LIMITS TVAC 1 ENABLED CUSTOM {own_file} 1 2")
        custom = item.limits.custom["TVAC"]
        self.assertEqual(custom.filename, "mine")
        self.assertEqual(custom.params, [1.0, 2.0])
        self.assertEqual(item.limits.custom_filename("TVAC"), own_file)
        self.assertEqual(item.limits.custom_params("TVAC"), ["1", "2"])
        self.assertIn(f"LIMITS TVAC 1 ENABLED CUSTOM {own_file} 1 2\n", item.to_config("TELEMETRY", "BIG_ENDIAN"))

    def test_keeps_numeric_and_custom_limits_in_different_limits_sets(self):
        item = self.parse_limits("LIMITS DEFAULT 1 ENABLED 1 2 6 7", f"LIMITS TVAC 1 ENABLED CUSTOM {CUSTOM_FILE}")
        self.assertEqual(item.limits.values, {"DEFAULT": [1.0, 2.0, 6.0, 7.0]})
        self.assertEqual(list(item.limits.custom.keys()), ["TVAC"])
        self.assertEqual(self.limits_warnings(), [])

    def test_replaces_numeric_limits_in_the_same_limits_set_with_a_warning(self):
        item = self.parse_limits("LIMITS DEFAULT 1 ENABLED 1 2 6 7", f"LIMITS DEFAULT 1 ENABLED CUSTOM {CUSTOM_FILE}")
        self.assertIsNone(item.limits.values)
        self.assertEqual(list(item.limits.custom.keys()), ["DEFAULT"])
        self.assertIn("DEFAULT custom limits replace numeric limits", self.limits_warnings()[-1])

    def test_ignores_numeric_limits_after_custom_limits_in_the_same_limits_set(self):
        item = self.parse_limits(
            f"LIMITS TVAC 1 ENABLED CUSTOM {CUSTOM_FILE}",
            "LIMITS TVAC 1 ENABLED 1 2 6 7",
            "LIMITS DEFAULT 1 ENABLED 1 2 6 7",
        )
        self.assertEqual(item.limits.values, {"DEFAULT": [1.0, 2.0, 6.0, 7.0]})
        self.assertEqual(list(item.limits.custom.keys()), ["TVAC"])
        self.assertTrue(
            any("TVAC numeric limits ignored because custom limits are defined" in w for w in self.limits_warnings())
        )

    def test_warns_if_settings_conflict_with_another_limits_set(self):
        self.parse_limits("LIMITS DEFAULT 1 ENABLED 1 2 6 7", f"LIMITS TVAC 3 DISABLED CUSTOM {CUSTOM_FILE}")
        warnings = self.limits_warnings()
        self.assertTrue(any("TVAC limits enable setting conflict with DEFAULT" in w for w in warnings))
        self.assertTrue(any("TVAC limits persistence setting conflict with DEFAULT" in w for w in warnings))

    def test_complains_if_combined_with_change_limits(self):
        with self.assertRaisesRegex(
            ConfigParser.Error, "already has CHANGE limits and can't also define custom LIMITS"
        ):
            self.parse_limits("LIMITS DEFAULT 1 ENABLED CHANGE RED", f"LIMITS TVAC 1 ENABLED CUSTOM {CUSTOM_FILE}")
        self.pc = PacketConfig()
        with self.assertRaisesRegex(ConfigParser.Error, "already has LIMITS defined"):
            self.parse_limits(f"LIMITS TVAC 1 ENABLED CUSTOM {CUSTOM_FILE}", "LIMITS DEFAULT 1 ENABLED CHANGE RED")

    def test_complains_if_applied_to_a_command(self):
        with self.assertRaisesRegex(ConfigParser.Error, "LIMITS only applies to telemetry items"):
            self.parse_limits(f"LIMITS DEFAULT 1 ENABLED CUSTOM {CUSTOM_FILE}", cmd_or_tlm="COMMAND")

    def test_writes_custom_limits_in_to_config_and_as_json(self):
        item = self.parse_limits(
            "LIMITS DEFAULT 2 ENABLED 1 2 6 7", f'LIMITS TVAC 2 ENABLED CUSTOM {CUSTOM_FILE} 1 "a b"'
        )
        config = item.to_config("TELEMETRY", "BIG_ENDIAN")
        self.assertIn("LIMITS DEFAULT 2 ENABLED 1.0 2.0 6.0 7.0\n", config)
        self.assertIn(f'LIMITS TVAC 2 ENABLED CUSTOM {CUSTOM_FILE} 1 "a b"\n', config)
        json = item.as_json()
        self.assertTrue(json["limits"]["enabled"])
        self.assertEqual(json["limits"]["persistence_setting"], 2)
        self.assertEqual(
            json["limits"]["TVAC"], {"custom": "MyCustomLimits", "filename": CUSTOM_FILE, "params": ["1", "a b"]}
        )
        self.assertEqual(
            json["limits"]["DEFAULT"], {"red_low": 1.0, "yellow_low": 2.0, "yellow_high": 6.0, "red_high": 7.0}
        )

        self.pc = PacketConfig()
        lines = [line.strip() for line in config.splitlines() if "LIMITS" in line]
        reparsed = self.parse_limits(*lines)
        self.assertEqual(reparsed.limits.values, item.limits.values)
        self.assertEqual(reparsed.limits.custom_filename("TVAC"), CUSTOM_FILE)
        self.assertEqual(reparsed.limits.custom_params("TVAC"), ["1", "a b"])
        self.assertEqual(reparsed.limits.persistence_setting, 2)
        self.assertTrue(reparsed.limits.enabled)

    def test_writes_custom_only_limits_in_as_json(self):
        item = self.parse_limits(f"LIMITS DEFAULT 3 DISABLED CUSTOM {CUSTOM_FILE}")
        json = item.as_json()
        self.assertFalse(json["limits"]["enabled"])
        self.assertEqual(json["limits"]["persistence_setting"], 3)
        self.assertEqual(json["limits"]["DEFAULT"]["custom"], "MyCustomLimits")
        self.assertIn(f"LIMITS DEFAULT 3 DISABLED CUSTOM {CUSTOM_FILE}\n", item.to_config("TELEMETRY", "BIG_ENDIAN"))

    def test_accepts_a_lower_case_custom_keyword(self):
        item = self.parse_limits(f"LIMITS TVAC 1 ENABLED custom {CUSTOM_FILE}")
        self.assertEqual(type(item.limits.custom["TVAC"]).__name__, "MyCustomLimits")

    def test_complains_if_custom_has_no_filename(self):
        with self.assertRaisesRegex(ConfigParser.Error, "Not enough parameters for LIMITS"):
            self.parse_limits("LIMITS TVAC 1 ENABLED CUSTOM")

    def test_doesnt_treat_a_filename_without_custom_as_custom_limits(self):
        with self.assertRaisesRegex(ConfigParser.Error, "Not enough parameters for LIMITS"):
            self.parse_limits(f"LIMITS TVAC 1 ENABLED {CUSTOM_FILE}")

    def test_writes_parameters_which_start_with_hash_or_are_empty_so_they_parse_again(self):
        item = self.parse_limits(f'LIMITS TVAC 1 ENABLED CUSTOM {CUSTOM_FILE} "#" "" 5')
        self.assertEqual((item.limits.custom or {})["TVAC"].args, ["#", "", "5"])
        config = item.to_config("TELEMETRY", "BIG_ENDIAN")
        self.assertIn(f'LIMITS TVAC 1 ENABLED CUSTOM {CUSTOM_FILE} "#" "" 5\n', config)
        self.pc = PacketConfig()
        reparsed = self.parse_limits(*[line.strip() for line in config.splitlines() if "LIMITS" in line])
        self.assertEqual((reparsed.limits.custom or {})["TVAC"].args, ["#", "", "5"])

    def test_writes_parameters_with_tabs_or_quotes_so_they_parse_again(self):
        item = self.parse_limits(f'LIMITS TVAC 1 ENABLED CUSTOM {CUSTOM_FILE} "a\tb" \'"sensor"\' "\'x\' y" it\'s')
        args = ["a\tb", '"sensor"', "'x' y", "it's"]
        self.assertEqual((item.limits.custom or {})["TVAC"].args, args)
        config = item.to_config("TELEMETRY", "BIG_ENDIAN")
        self.assertIn(f'CUSTOM {CUSTOM_FILE} "a\tb" \'"sensor"\' "\'x\' y" it\'s\n', config)
        self.pc = PacketConfig()
        reparsed = self.parse_limits(*[line.strip() for line in config.splitlines() if "LIMITS" in line])
        self.assertEqual((reparsed.limits.custom or {})["TVAC"].args, args)

    def test_writes_a_limits_set_name_with_spaces_so_it_parses_again(self):
        item = self.parse_limits(f'LIMITS "THERMAL VAC" 1 ENABLED CUSTOM {CUSTOM_FILE} 5')
        config = item.to_config("TELEMETRY", "BIG_ENDIAN")
        self.assertIn(f'LIMITS "THERMAL VAC" 1 ENABLED CUSTOM {CUSTOM_FILE} 5\n', config)
        self.pc = PacketConfig()
        reparsed = self.parse_limits(*[line.strip() for line in config.splitlines() if "LIMITS" in line])
        self.assertEqual(list(reparsed.limits.custom or {}), ["THERMAL VAC"])

    def test_writes_a_filename_with_spaces_so_it_parses_again(self):
        spaced_file = "limits helpers/my_custom_limits.py"
        # Register the test class under the spaced module name rather than create the directory
        module = sys.modules[get_class_from_module(filename_to_module(CUSTOM_FILE), "MyCustomLimits").__module__]
        with patch.dict(sys.modules, {filename_to_module(spaced_file): module}):
            item = self.parse_limits(f'LIMITS TVAC 1 ENABLED CUSTOM "{spaced_file}" 5')
            self.assertEqual(item.limits.custom_filename("TVAC"), spaced_file)
            config = item.to_config("TELEMETRY", "BIG_ENDIAN")
            self.assertIn(f'CUSTOM "{spaced_file}" 5\n', config)
            self.pc = PacketConfig()
            reparsed = self.parse_limits(*[line.strip() for line in config.splitlines() if "LIMITS" in line])
            self.assertEqual(reparsed.limits.custom_filename("TVAC"), spaced_file)
            self.assertEqual(reparsed.limits.custom_params("TVAC"), ["5"])

    def test_complains_if_the_class_cant_be_loaded(self):
        with self.assertRaisesRegex(ConfigParser.Error, "does_not_exist_limits"):
            self.parse_limits("LIMITS DEFAULT 1 ENABLED CUSTOM does_not_exist_limits.py")
