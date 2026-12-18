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
# See https://github.com/OpenC3/cosmos/pull/1953

import os
import re
import shutil
import tempfile
import unittest
from unittest.mock import patch

from cbor2 import dump, loads

from openc3.config.config_parser import ConfigParser
from openc3.packets.packet_config import PacketConfig
from openc3.subpacketizers.subpacketizer import Subpacketizer
from test.test_helper import mock_redis, setup_system


class DummySubpacketizer(Subpacketizer):
    """Test subpacketizer class for unit tests"""

    def __init__(self, packet, *args):
        super().__init__()
        self.packet = packet
        self.args = list(args)

    def call(self, packet):
        return [packet]


class TestPacketConfig(unittest.TestCase):
    def setUp(self):
        mock_redis(self)
        setup_system()
        self.pc = PacketConfig()

    def test_complains_about_unknown_keywords(self):
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write("BLAH")
            tf.seek(0)
            with self.assertRaisesRegex(ConfigParser.Error, "Unknown keyword 'BLAH'"):
                self.pc.process_file(tf.name, "SYSTEM")

    def test_raises_not_implemented_for_xtce_files(self):
        """Test that XTCE files raise NotImplementedError"""
        with tempfile.NamedTemporaryFile(mode="w", suffix=".xtce", delete=False) as tf:
            tf.write('<?xml version="1.0" encoding="UTF-8"?>')

        with self.assertRaisesRegex(NotImplementedError, "XTCE file parsing is not yet implemented"):
            self.pc.process_file(tf.name, "SYSTEM")

        os.unlink(tf.name)

    def test_drops_descriptions_when_descriptions_is_false(self):
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('TELEMETRY TGT PKT BIG_ENDIAN "Tlm packet"\n')
            tf.write('  APPEND_ITEM ITEM 16 UINT "Tlm item"\n')
            tf.write("  APPEND_ITEM ITEM2 16 UINT\n")
            tf.write('    DESCRIPTION "Tlm item 2"\n')
            tf.write('COMMAND TGT CMD BIG_ENDIAN "Cmd packet"\n')
            tf.write('  APPEND_PARAMETER PARAM 16 UINT MIN MAX 0 "Cmd param"\n')
            tf.write("SELECT_TELEMETRY TGT PKT\n")
            tf.write("  SELECT_ITEM ITEM\n")
            tf.write('    DESCRIPTION "Selected item"\n')
            tf.seek(0)

            pc = PacketConfig(descriptions=False)
            pc.process_file(tf.name, "TGT")
            tlm = pc.telemetry["TGT"]["PKT"]
            cmd = pc.commands["TGT"]["CMD"]
            self.assertIsNone(tlm.description)
            self.assertIsNone(tlm.get_item("ITEM").description)
            self.assertIsNone(tlm.get_item("ITEM2").description)
            self.assertIsNone(tlm.get_item("PACKET_TIMESECONDS").description)
            self.assertIsNone(tlm.get_item("RECEIVED_COUNT").description)
            self.assertIsNone(cmd.description)
            self.assertIsNone(cmd.get_item("PARAM").description)
            self.assertIsNone(cmd.get_item("RECEIVED_TIMEFORMATTED").description)

            self.pc.process_file(tf.name, "TGT")
            tlm = self.pc.telemetry["TGT"]["PKT"]
            self.assertEqual(tlm.description, "Tlm packet")
            self.assertEqual(tlm.get_item("ITEM").description, "Selected item")
            self.assertEqual(tlm.get_item("ITEM2").description, "Tlm item 2")
            self.assertEqual(tlm.get_item("RECEIVED_COUNT").description, "OpenC3 packet received count")
            self.assertEqual(self.pc.commands["TGT"]["CMD"].get_item("PARAM").description, "Cmd param")

    def test_creates_unknown_cmd_tlm_packets(self):
        # Only one target called "UNKNOWN"
        self.assertEqual(list(self.pc.commands.keys()), ["UNKNOWN"])
        self.assertEqual(list(self.pc.telemetry.keys()), ["UNKNOWN"])
        # Only one cmd/tlm packet called "UNKNOWN"
        self.assertEqual(list(self.pc.commands["UNKNOWN"].keys()), ["UNKNOWN"])
        self.assertEqual(list(self.pc.telemetry["UNKNOWN"].keys()), ["UNKNOWN"])

    # def test_outputs_parsed_definitions_back_to_a_file(self):
    #     with tempfile.NamedTemporaryFile(mode="w") as tf:
    #     tlm = (
    #         'TELEMETRY TGT1 PKT1 LITTLE_ENDIAN "Telemetry"\n'
    #         '  ITEM BYTE 0 8 UINT "Item"\n'
    #     )
    #     tf.write(tlm)
    #     cmd = (
    #         'COMMAND TGT1 PKT1 LITTLE_ENDIAN "Command"\n'
    #         '  PARAMETER PARAM 0 16 UINT 0 0 0 "Param"\n'
    #     )
    #     tf.write(cmd)
    #     limits = "LIMITS_GROUP TVAC\n" "  LIMITS_GROUP_ITEM TGT1 PKT1 ITEM1\n"
    #     tf.write(limits)
    #     tf.seek(0)
    #     self.pc.process_file(tf.name, "TGT1")
    #     self.pc.to_config(TEST_DIR)
    #     data = ""
    #     with open(
    #         os.path.join(
    #             TEST_DIR,
    #             "TGT1",
    #             "cmd_tlm",
    #             "tg1_cmd.txt",
    #         ),
    #         "r",
    #     ) as f:
    #         data = f.read()
    #     self.assertEqual(cmd.strip(), data.strip())
    #     self.assertEqual(tlm.strip(),  File.read(File.join(OpenC3:'USERPATH', 'TGT1', 'cmd_tlm', 'tgt1_tlm.txt')).strip())
    #     self.assertEqual(limits.strip(),  File.read(File.join(OpenC3:'USERPATH', 'SYSTEM', 'cmd_tlm', 'limits_groups.txt')).strip())
    #     tf.close()
    #     shutil.rmtree(os.path.join(TEST_DIR, "TGT1"))

    # context "with all telemetry keywords" do
    #   before(:all) do
    # Top level keywords (don't require current packet or item)
    top_keywords = [
        "SELECT_COMMAND",
        "SELECT_TELEMETRY",
        "LIMITS_GROUP",
        "LIMITS_GROUP_ITEM",
        "NESTED_LIMITS_GROUP",
    ]
    # Keywords that require a current TELEMETRY packet (telemetry-specific ITEM keywords)
    tlm_keywords = [
        "SELECT_ITEM",
        "DELETE_ITEM",
        "ITEM",
        "ID_ITEM",
        "ARRAY_ITEM",
        "APPEND_ITEM",
        "APPEND_ID_ITEM",
        "APPEND_ARRAY_ITEM",
        "ALLOW_SHORT",
        "PROCESSOR",
        "META",
    ]
    # Keywords that require a current COMMAND packet (command-specific PARAMETER keywords)
    cmd_keywords = [
        "SELECT_PARAMETER",
        "DELETE_PARAMETER",
        "PARAMETER",
        "ID_PARAMETER",
        "ARRAY_PARAMETER",
        "APPEND_PARAMETER",
        "APPEND_ID_PARAMETER",
        "APPEND_ARRAY_PARAMETER",
    ]
    # Keywords that apply to both COMMAND and TELEMETRY packets
    packet_keywords = [
        "HAZARDOUS",
        "RESTRICTED",
        "DISABLE_MESSAGES",
        "HIDDEN",
        "DISABLED",
        "VIRTUAL",
        "ACCESSOR",
        "VALIDATOR",
        "TEMPLATE",
        "TEMPLATE_FILE",
        "RESPONSE",
        "ERROR_RESPONSE",
        "SCREEN",
        "RELATED_ITEM",
        "IGNORE_OVERLAP",
    ]
    # Keywords that require both a current packet and current item
    item_keywords = [
        "STATE",
        "READ_CONVERSION",
        "WRITE_CONVERSION",
        "POLY_READ_CONVERSION",
        "POLY_WRITE_CONVERSION",
        "SEG_POLY_READ_CONVERSION",
        "SEG_POLY_WRITE_CONVERSION",
        "GENERIC_READ_CONVERSION_START",
        "GENERIC_WRITE_CONVERSION_START",
        "REQUIRED",
        "LIMITS",
        "LIMITS_RESPONSE",
        "UNITS",
        "FORMAT_STRING",
        "DESCRIPTION",
        "MINIMUM_VALUE",
        "MAXIMUM_VALUE",
        "DEFAULT_VALUE",
        "OVERFLOW",
        "OVERLAP",
        "KEY",
        "VARIABLE_BIT_SIZE",
        "OBFUSCATE",
    ]

    def test_complains_if_a_current_packet_is_not_defined(self):
        # Check for missing TELEMETRY line
        for keyword in TestPacketConfig.tlm_keywords:
            with tempfile.NamedTemporaryFile(mode="w") as tf:
                tf.write(keyword)
                tf.seek(0)
                with self.assertRaisesRegex(ConfigParser.Error, f"No current packet for {keyword}"):
                    self.pc.process_file(tf.name, "SYSTEM")

    def test_complains_if_a_current_item_is_not_defined(self):
        # Check for missing ITEM definitions
        for keyword in TestPacketConfig.item_keywords:
            with tempfile.NamedTemporaryFile(mode="w") as tf:
                tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
                tf.write(keyword)
                tf.seek(0)
                with self.assertRaisesRegex(ConfigParser.Error, f"No current item for {keyword}"):
                    self.pc.process_file(tf.name, "TGT1")

    def test_complains_if_there_are_not_enough_parameters(self):
        for keyword in TestPacketConfig.top_keywords:
            with tempfile.NamedTemporaryFile(mode="w") as tf:
                tf.write(keyword)
                tf.seek(0)
                with self.assertRaisesRegex(ConfigParser.Error, f"Not enough parameters for {keyword}"):
                    self.pc.process_file(tf.name, "SYSTEM")

        for keyword in TestPacketConfig.tlm_keywords:
            # Skip keywords that don't require parameters or are tested elsewhere
            ignore_tlm = ["PROCESSOR", "META", "ALLOW_SHORT"]
            if keyword in ignore_tlm:
                continue

            with tempfile.NamedTemporaryFile(mode="w") as tf:
                tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
                tf.write(keyword)
                tf.seek(0)
                with self.assertRaisesRegex(ConfigParser.Error, f"Not enough parameters for {keyword}"):
                    self.pc.process_file(tf.name, "TGT1")

        for keyword in TestPacketConfig.item_keywords:
            ignore = ["GENERIC_READ_CONVERSION_START", "GENERIC_WRITE_CONVERSION_START"]
            # The following have 0 parameters
            ignore.append("OVERLAP")
            # The following are command only
            ignore.extend(
                [
                    "REQUIRED",
                    "MINIMUM_VALUE",
                    "MAXIMUM_VALUE",
                    "DEFAULT_VALUE",
                    "OBFUSCATE",
                ]
            )
            if keyword in ignore:
                continue

            with tempfile.NamedTemporaryFile(mode="w") as tf:
                tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
                tf.write('ITEM myitem 0 8 UINT "Test Item"\n')
                tf.write(keyword)
                tf.seek(0)
                with self.assertRaisesRegex(ConfigParser.Error, f"Not enough parameters for {keyword}"):
                    self.pc.process_file(tf.name, "TGT1")

    def test_builds_the_id_value_hash(self):
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('TELEMETRY tgt1 pkt1 BIG_ENDIAN "Packet"\n')
            tf.write('ID_ITEM myitem 0 8 UINT 13 "Test Item id=1"\n')
            tf.write('APPEND_ID_ITEM myitem 8 UINT 114 "Test Item id=1"\n')
            tf.write('COMMAND tgt1 pkt1 BIG_ENDIAN "Packet"\n')
            tf.write('ID_PARAMETER myitem 0 8 UINT 12 12 12 "Test Item id=1"\n')
            tf.write('APPEND_ID_PARAMETER myitem 8 UINT 115 115 115 "Test Item id=1"\n')
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")
            expected_tlm_hash = {}
            expected_tlm_hash["TGT1"] = {}
            expected_tlm_hash["TGT1"]["[13, 114]"] = self.pc.telemetry["TGT1"]["PKT1"]
            expected_cmd_hash = {}
            expected_cmd_hash["TGT1"] = {}
            expected_cmd_hash["TGT1"]["[12, 115]"] = self.pc.commands["TGT1"]["PKT1"]
            self.assertEqual(self.pc.tlm_id_value_hash, expected_tlm_hash)
            self.assertEqual(self.pc.cmd_id_value_hash, expected_cmd_hash)

    def test_complains_if_there_are_too_many_parameters(self):
        for keyword in TestPacketConfig.top_keywords:
            with tempfile.NamedTemporaryFile(mode="w") as tf:
                match keyword:
                    case "SELECT_COMMAND":
                        tf.write("SELECT_COMMAND tgt1 pkt1 extra\n")
                    case "SELECT_TELEMETRY":
                        tf.write("SELECT_TELEMETRY tgt1 pkt1 extra\n")
                    case "LIMITS_GROUP":
                        tf.write("LIMITS_GROUP name extra")
                    case "LIMITS_GROUP_ITEM":
                        tf.write("LIMITS_GROUP_ITEM target packet item extra")
                    case "NESTED_LIMITS_GROUP":
                        tf.write("NESTED_LIMITS_GROUP target group extra")
                tf.seek(0)
                with self.assertRaisesRegex(ConfigParser.Error, f"Too many parameters for {keyword}"):
                    self.pc.process_file(tf.name, "TGT1")

        for keyword in TestPacketConfig.tlm_keywords:
            if keyword == "PROCESSOR" or keyword == "META":
                continue

            with tempfile.NamedTemporaryFile(mode="w") as tf:
                tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
                match keyword:
                    case "ITEM":
                        tf.write('ITEM myitem 0 8 UINT "Test Item" BIG_ENDIAN extra\n')
                    case "APPEND_ITEM":
                        tf.write('APPEND_ITEM myitem 8 UINT "Test Item" BIG_ENDIAN extra\n')
                    case "ID_ITEM":
                        tf.write('ID_ITEM myitem 0 8 UINT 1 "Test Item id=1" LITTLE_ENDIAN extra\n')
                    case "APPEND_ID_ITEM":
                        tf.write('APPEND_ID_ITEM myitem 8 UINT 1 "Test Item id=1" BIG_ENDIAN extra\n')
                    case "ARRAY_ITEM":
                        tf.write('ARRAY_ITEM myitem 0 8 UINT 24 "Test Item array" LITTLE_ENDIAN extra\n')
                    case "APPEND_ARRAY_ITEM":
                        tf.write('APPEND_ARRAY_ITEM myitem 0 8 UINT 24 "Test Item array" BIG_ENDIAN extra\n')
                    case "SELECT_ITEM":
                        tf.write("ITEM myitem 0 8 UINT\n")
                        tf.write("SELECT_ITEM myitem extra\n")
                    case "DELETE_ITEM":
                        tf.write("DELETE_ITEM myitem extra\n")
                    case "ALLOW_SHORT":
                        tf.write("ALLOW_SHORT extra\n")
                tf.seek(0)
                with self.assertRaisesRegex(ConfigParser.Error, f"Too many parameters for {keyword}"):
                    self.pc.process_file(tf.name, "TGT1")

        for keyword in TestPacketConfig.item_keywords:
            # The following can have an "unlimited" number of arguments
            if keyword in [
                "POLY_READ_CONVERSION",
                "POLY_WRITE_CONVERSION",
                "READ_CONVERSION",
                "WRITE_CONVERSION",
                "SEG_POLY_READ_CONVERSION",
                "SEG_POLY_WRITE_CONVERSION",
                "LIMITS_RESPONSE",
                "META",
                # The following are command only
                "REQUIRED",
                "MINIMUM_VALUE",
                "MAXIMUM_VALUE",
                "DEFAULT_VALUE",
            ]:
                continue

            with tempfile.NamedTemporaryFile(mode="w") as tf:
                tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
                tf.write('ITEM myitem 0 8 UINT "Test Item"\n')
                match keyword:
                    case "STATE":
                        tf.write("STATE mystate 0 RED extra\n")
                    case "GENERIC_READ_CONVERSION_START" | "GENERIC_WRITE_CONVERSION_START":
                        tf.write(f"{keyword} FLOAT 64 extra\n")
                    case "LIMITS":
                        tf.write("LIMITS mylimits 1 ENABLED 0 10 20 30 12 18 20\n")
                    case "UNITS":
                        tf.write("UNITS degrees deg extra\n")
                    case "FORMAT_STRING" | "DESCRIPTION" | "OVERFLOW" | "KEY":
                        tf.write(f"{keyword} 'string' extra\n")
                    case "VARIABLE_BIT_SIZE":
                        tf.write(f"{keyword} LEN 8 0 extra\n")
                    case _:
                        tf.write(f"{keyword} extra\n")
                tf.seek(0)
                with self.assertRaisesRegex(ConfigParser.Error, f"Too many parameters for {keyword}"):
                    self.pc.process_file(tf.name, "TGT1")

    def test_select_complains_if_the_packet_is_not_found(self):
        for keyword in ["SELECT_COMMAND", "SELECT_TELEMETRY"]:
            with tempfile.NamedTemporaryFile(mode="w") as tf:
                tf.write(keyword + " tgt1 pkt1\n")
                tf.write("SELECT_ITEM ITEM1\n")
                tf.write('  DESCRIPTION "New description"\n')
                tf.seek(0)
                with self.assertRaisesRegex(ConfigParser.Error, "Packet not found"):
                    self.pc.process_file(tf.name, "TGT1")

    def test_selects_a_packet_for_modification(self):
        for keyword in ["SELECT_COMMAND", "SELECT_TELEMETRY"]:
            with tempfile.NamedTemporaryFile(mode="w") as tf:
                tf.write('COMMAND tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
                tf.write('  APPEND_PARAMETER item1 16 UINT 0 0 0 "Item"\n')
                tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
                tf.write('  APPEND_ITEM item1 16 UINT "Item"\n')
                tf.seek(0)
                self.pc.process_file(tf.name, "TGT1")
                if keyword == "SELECT_COMMAND":
                    pkt = self.pc.commands["TGT1"]["PKT1"]
                if keyword == "SELECT_TELEMETRY":
                    pkt = self.pc.telemetry["TGT1"]["PKT1"]
                self.assertEqual(pkt.get_item("ITEM1").description, "Item")

            with tempfile.NamedTemporaryFile(mode="w") as tf:
                tf.write(keyword + " tgt1 pkt1\n")
                if keyword == "SELECT_COMMAND":
                    tf.write("SELECT_PARAMETER ITEM1\n")
                if keyword == "SELECT_TELEMETRY":
                    tf.write("SELECT_ITEM ITEM1\n")
                tf.write('  DESCRIPTION "New description"\n')
                tf.seek(0)
                self.pc.process_file(tf.name, "TGT1")
                if keyword == "SELECT_COMMAND":
                    pkt = self.pc.commands["TGT1"]["PKT1"]
                if keyword == "SELECT_TELEMETRY":
                    pkt = self.pc.telemetry["TGT1"]["PKT1"]
                self.assertEqual(pkt.get_item("ITEM1").description, "New description")

    def test_substitutes_the_target_name(self):
        for keyword in ["SELECT_COMMAND", "SELECT_TELEMETRY"]:
            with tempfile.NamedTemporaryFile(mode="w") as tf:
                tf.write('COMMAND tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
                tf.write('  APPEND_PARAMETER item1 16 UINT 0 0 0 "Item"\n')
                tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
                tf.write('  APPEND_ITEM item1 16 UINT "Item"\n')
                tf.seek(0)
                self.pc.process_file(tf.name, "NEW")
                if keyword == "SELECT_COMMAND":
                    pkt = self.pc.commands["NEW"]["PKT1"]
                if keyword == "SELECT_TELEMETRY":
                    pkt = self.pc.telemetry["NEW"]["PKT1"]
                self.assertEqual(pkt.get_item("ITEM1").description, "Item")

            with tempfile.NamedTemporaryFile(mode="w") as tf:
                tf.write(keyword + " tgt1 pkt1\n")
                if keyword == "SELECT_COMMAND":
                    tf.write("SELECT_PARAMETER ITEM1\n")
                if keyword == "SELECT_TELEMETRY":
                    tf.write("SELECT_ITEM ITEM1\n")
                tf.write('  DESCRIPTION "New description"\n')
                tf.seek(0)
                self.pc.process_file(tf.name, "NEW")
                if keyword == "SELECT_COMMAND":
                    pkt = self.pc.commands["NEW"]["PKT1"]
                if keyword == "SELECT_TELEMETRY":
                    pkt = self.pc.telemetry["NEW"]["PKT1"]
                self.assertEqual(pkt.get_item("ITEM1").description, "New description")

    def test_complains_if_used_with_select_telemetry(self):
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('TELEMETRY TGT PKT LITTLE_ENDIAN "Packet"\n')
            tf.write('  APPEND_ITEM ITEM 16 UINT "Item"\n')
            tf.write("SELECT_TELEMETRY TGT PKT\n")
            tf.write("  SELECT_PARAMETER ITEM\n")
            tf.seek(0)
            with self.assertRaisesRegex(ConfigParser.Error, "SELECT_PARAMETER only applies to command packets"):
                self.pc.process_file(tf.name, "TGT")

    def test_complains_if_the_parameter_is_not_found(self):
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('COMMAND TGT PKT LITTLE_ENDIAN "Packet"\n')
            tf.write('  APPEND_PARAMETER PARAM 16 UINT 0 0 0 "Param"\n')
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT")
            pkt = self.pc.commands["TGT"]["PKT"]
            self.assertEqual(pkt.get_item("PARAM").description, "Param")

        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write("SELECT_COMMAND TGT PKT\n")
            tf.write("  SELECT_PARAMETER PARAMX\n")
            tf.write('    DESCRIPTION "New description"\n')
            tf.seek(0)
            with self.assertRaisesRegex(ConfigParser.Error, "PARAMX not found in command packet TGT PKT"):
                self.pc.process_file(tf.name, "TGT")

    def test_select_item_complains_if_used_with_select_command(self):
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('COMMAND TGT PKT LITTLE_ENDIAN "Packet"\n')
            tf.write('  APPEND_PARAMETER PARAM 16 UINT 0 0 0 "Param"\n')
            tf.write("SELECT_COMMAND TGT PKT\n")
            tf.write("  SELECT_ITEM PARAM\n")
            tf.seek(0)
            with self.assertRaisesRegex(ConfigParser.Error, "SELECT_ITEM only applies to telemetry packets"):
                self.pc.process_file(tf.name, "TGT")

    def test_select_item_complains_if_the_item_is_not_found(self):
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('TELEMETRY TGT PKT LITTLE_ENDIAN "Packet"\n')
            tf.write('  APPEND_ITEM ITEM 16 UINT "Item"\n')
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT")
            pkt = self.pc.telemetry["TGT"]["PKT"]
            self.assertEqual(pkt.get_item("ITEM").description, "Item")

        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write("SELECT_TELEMETRY TGT PKT\n")
            tf.write("  SELECT_ITEM ITEMX\n")
            tf.write('    DESCRIPTION "New description"\n')
            tf.seek(0)
            with self.assertRaisesRegex(ConfigParser.Error, "ITEMX not found in telemetry packet TGT PKT"):
                self.pc.process_file(tf.name, "TGT")

    def test_delete_item_removes_an_item(self):
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('TELEMETRY TGT PKT LITTLE_ENDIAN "Packet"\n')
            tf.write('  APPEND_ITEM ITEM1 16 UINT "Item"\n')
            tf.write('  APPEND_ITEM ITEM2 16 UINT "Item"\n')
            tf.write(" DELETE_ITEM ITEM1\n")
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT")
            items = self.pc.telemetry["TGT"]["PKT"].items.keys()
            self.assertNotIn("ITEM1", items)
            self.assertIn("ITEM2", items)

    def test_creates_a_new_limits_group(self):
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write("LIMITS_GROUP TVAC\n")
            tf.write("LIMITS_GROUP VIBE\n")
            tf.seek(0)
            self.assertEqual(len(self.pc.limits_groups), 0)
            self.pc.process_file(tf.name, "TGT1")
            self.assertEqual(list(self.pc.limits_groups["TGT1"].keys()), ["TVAC", "VIBE"])

    def test_keeps_the_limits_groups_of_each_target_separate(self):
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write("LIMITS_GROUP TEMPS\n")
            tf.write("  LIMITS_GROUP_ITEM TGT1 PKT1 ITEM1\n")
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")
            self.pc.process_file(tf.name, "TGT2")
            self.assertEqual(
                self.pc.limits_groups,
                {"TGT1": {"TEMPS": [["TGT1", "PKT1", "ITEM1"]]}, "TGT2": {"TEMPS": [["TGT1", "PKT1", "ITEM1"]]}},
            )

    def test_skips_with_a_warning_group_names_which_cant_be_limits_group_items(self):
        bad_names = {
            "TEMP__A": "cannot contain a double underscore",
            "TEMP_": "cannot end with an underscore",
            "FOO_ENABLED": "LIMITS_GROUP FOO_ENABLED cannot end with _ENABLED",
            "received_count": "LIMITS_GROUP RECEIVED_COUNT is a reserved item name",
            "packet_time": "LIMITS_GROUP PACKET_TIME would replace the packet time of LIMITS_GROUP",
            "A" * 120: "must be 119 characters or less",
            # These would share a column with TEMP_A
            "TEMP.A": "cannot contain '\\.' since the time-series database replaces it with an underscore",
            "TEMP-A": "cannot contain '-' since the time-series database replaces it with an underscore",
        }
        for name, error in bad_names.items():
            with (
                self.subTest(name=name),
                tempfile.NamedTemporaryFile(mode="w") as tf,
                patch("openc3.packets.packet_config.Logger") as logger,
            ):
                tf.write(f"LIMITS_GROUP {name}\n")
                # The group's members are skipped too
                tf.write("  LIMITS_GROUP_ITEM TGT1 PKT1 ITEM1\n")
                tf.seek(0)
                self.pc.process_file(tf.name, "TGT1")
                message = logger.warn.call_args[0][0]
                self.assertRegex(message, error)
                self.assertIn(f"Skipping the group. ({tf.name}:1)", message)
                self.assertEqual(self.pc.warnings[-1], message)
                self.assertNotIn("TGT1", self.pc.limits_groups)
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write(f"LIMITS_GROUP {'A' * 119}\n")
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")
            self.assertIn("A" * 119, self.pc.limits_groups["TGT1"])

    def test_rejects_exactly_the_group_name_characters_the_time_series_database_replaces(self):
        from openc3.utilities.questdb_client import QuestDBClient

        chars = [chr(code) for code in range(32, 127)]
        replaced = [char for char in chars if QuestDBClient.sanitize_column_name(f"A{char}B") != f"A{char}B"]
        rejected = [char for char in chars if re.search(PacketConfig.LIMITS_GROUP_COLUMN_INVALID_CHARS, char)]
        self.assertEqual(rejected, replaced)

    def test_adds_a_nested_group_with_nested_limits_group_as_its_limits_group_item(self):
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write("LIMITS_GROUP SPACECRAFT\n")
            tf.write("NESTED_LIMITS_GROUP thermal\n")
            tf.write("NESTED_LIMITS_GROUP tgt2 POWER\n")
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")
            self.assertEqual(
                self.pc.limits_groups["TGT1"]["SPACECRAFT"],
                [["TGT1", "LIMITS_GROUP", "THERMAL"], ["TGT2", "LIMITS_GROUP", "POWER"]],
            )

    def test_skips_with_a_warning_a_limits_group_item_in_a_limits_group_packet(self):
        with (
            tempfile.NamedTemporaryFile(mode="w") as tf,
            patch("openc3.packets.packet_config.Logger") as logger,
        ):
            tf.write("LIMITS_GROUP SPACECRAFT\n")
            tf.write("LIMITS_GROUP_ITEM TGT2 LIMITS_GROUP POWER\n")
            tf.write("LIMITS_GROUP_ITEM TGT1 PKT1 ITEM1\n")
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")
            self.assertRegex(
                logger.warn.call_args[0][0],
                "LIMITS_GROUP SPACECRAFT member TGT2 LIMITS_GROUP POWER: use NESTED_LIMITS_GROUP TGT2 POWER to nest a limits group. Skipping the member",
            )
            self.assertEqual(self.pc.limits_groups["TGT1"]["SPACECRAFT"], [["TGT1", "PKT1", "ITEM1"]])

    def test_complains_about_a_limits_group_item_with_one_parameter(self):
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write("LIMITS_GROUP SPACECRAFT\n")
            tf.write("LIMITS_GROUP_ITEM THERMAL\n")
            tf.seek(0)
            with self.assertRaisesRegex(ConfigParser.Error, "Not enough parameters for LIMITS_GROUP_ITEM"):
                self.pc.process_file(tf.name, "TGT1")

    def test_skips_with_a_warning_a_nested_group_name_limits_group_does_not_accept(self):
        for member in [
            '"CHILD GROUP"',
            'TGT2 "CHILD GROUP"',
            "CHILD__GROUP",
            "TGT2 CHILD_ENABLED",
            "RECEIVED_COUNT",
        ]:
            pc = PacketConfig()
            with (
                self.subTest(member=member),
                tempfile.NamedTemporaryFile(mode="w") as tf,
                patch("openc3.packets.packet_config.Logger") as logger,
            ):
                tf.write("LIMITS_GROUP SPACECRAFT\n")
                tf.write(f"NESTED_LIMITS_GROUP {member}\n")
                tf.write("LIMITS_GROUP_ITEM TGT1 PKT1 ITEM1\n")
                tf.seek(0)
                pc.process_file(tf.name, "TGT1")
                self.assertRegex(
                    logger.warn.call_args[0][0],
                    "LIMITS_GROUP SPACECRAFT member NESTED_LIMITS_GROUP .* Skipping the member",
                )
                self.assertEqual(pc.limits_groups["TGT1"]["SPACECRAFT"], [["TGT1", "PKT1", "ITEM1"]])
        # Items of other packets aren't group names
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write("LIMITS_GROUP SPACECRAFT\n")
            tf.write('LIMITS_GROUP_ITEM TGT2 PKT "ITEM NAME"\n')
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")
            self.assertEqual(self.pc.limits_groups["TGT1"]["SPACECRAFT"], [["TGT2", "PKT", "ITEM NAME"]])

    def test_build_limits_group_packet_adds_nothing_without_limits_groups(self):
        self.pc.build_limits_group_packet("TGT1")
        self.assertNotIn("TGT1", self.pc.telemetry)

    def test_build_limits_group_packet_adds_a_visible_packet_which_is_never_identified(self):
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('TELEMETRY TGT1 PKT1 BIG_ENDIAN "Packet"\n')
            tf.write("  ITEM ITEM1 0 8 UINT\n")
            tf.write("LIMITS_GROUP VIBE\n")
            tf.write("LIMITS_GROUP TVAC\n")
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")
        self.pc.build_limits_group_packet("TGT1")
        packet = self.pc.telemetry["TGT1"]["LIMITS_GROUP"]
        self.assertEqual(packet.target_name, "TGT1")
        self.assertTrue(packet.virtual)
        self.assertFalse(packet.hidden)
        self.assertFalse(packet.disabled)
        self.assertFalse(packet.identify(b"\x00"))
        names = [item.name for item in packet.sorted_items]
        for name in ["TVAC", "TVAC_ENABLED", "VIBE", "VIBE_ENABLED", "RECEIVED_COUNT"]:
            self.assertIn(name, names)
        self.assertEqual(packet.get_item("TVAC").states, {"GREEN": 0, "YELLOW": 1, "RED": 2, "BLUE": 3, "DISABLED": 4})
        self.assertEqual(packet.get_item("TVAC_ENABLED").states, {"FALSE": 0, "TRUE": 1, "PARTIAL": 2})

    def test_rejects_a_telemetry_packet_named_limits_group(self):
        # With or without limits groups, and in any case
        for groups in ["", "LIMITS_GROUP TVAC\n"]:
            with tempfile.NamedTemporaryFile(mode="w") as tf:
                tf.write('TELEMETRY TGT1 limits_group BIG_ENDIAN "Packet"\n')
                tf.write("  ITEM ITEM1 0 8 UINT\n")
                tf.write(groups)
                tf.seek(0)
                with self.assertRaisesRegex(ConfigParser.Error, "Telemetry packet name LIMITS_GROUP is reserved"):
                    self.pc.process_file(tf.name, "TGT1")

    def test_allows_a_command_packet_named_limits_group(self):
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('COMMAND TGT1 LIMITS_GROUP BIG_ENDIAN "Packet"\n')
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")
        self.assertIsNotNone(self.pc.commands["TGT1"]["LIMITS_GROUP"])

    def test_limits_group_item_complains_about_two_parameters(self):
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write("LIMITS_GROUP TVAC\n")
            tf.write("LIMITS_GROUP_ITEM TGT1 PKT1\n")
            tf.seek(0)
            with self.assertRaisesRegex(ConfigParser.Error, "Not enough parameters for LIMITS_GROUP_ITEM"):
                self.pc.process_file(tf.name, "TGT1")

    def test_adds_a_new_limits_item_to_the_group(self):
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write("LIMITS_GROUP TVAC\n")
            tf.write("LIMITS_GROUP_ITEM TGT1 PKT1 ITEM1\n")
            tf.seek(0)
            self.assertEqual(len(self.pc.limits_groups), 0)
            self.pc.process_file(tf.name, "TGT1")
            self.assertEqual(self.pc.limits_groups["TGT1"]["TVAC"], [["TGT1", "PKT1", "ITEM1"]])

        # Show we can 're-open' the group and add items
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write("LIMITS_GROUP TVAC\n")
            tf.write("LIMITS_GROUP_ITEM TGT1 PKT1 ITEM2\n")
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")
            self.assertEqual(
                self.pc.limits_groups["TGT1"]["TVAC"],
                [["TGT1", "PKT1", "ITEM1"], ["TGT1", "PKT1", "ITEM2"]],
            )

    def test_marks_the_packet_as_allowing_short_buffers(self):
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Description"\n')
            tf.write("ALLOW_SHORT\n")
            tf.write('TELEMETRY tgt1 pkt2 LITTLE_ENDIAN "Description"\n')
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")
            self.assertTrue(self.pc.telemetry["TGT1"]["PKT1"].short_buffer_allowed)
            self.assertFalse(self.pc.telemetry["TGT1"]["PKT2"].short_buffer_allowed)

    def test_saves_metadata(self):
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Description"\n')
            tf.write('META TYPE "struct packet"\n')
            tf.write('TELEMETRY tgt1 pkt2 LITTLE_ENDIAN "Description"\n')
            tf.write('META TYPE "struct packet2"\n')
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")
            self.assertEqual(self.pc.telemetry["TGT1"]["PKT1"].meta["TYPE"], ["struct packet"])
            self.assertEqual(self.pc.telemetry["TGT1"]["PKT2"].meta["TYPE"], ["struct packet2"])

    def test_marks_the_packet_as_messages_disabled(self):
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('COMMAND tgt1 pkt1 LITTLE_ENDIAN "Description"\n')
            tf.write("DISABLE_MESSAGES\n")
            tf.write('COMMAND tgt1 pkt2 LITTLE_ENDIAN "Description"\n')
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")
            self.assertTrue(self.pc.commands["TGT1"]["PKT1"].messages_disabled)
            self.assertFalse(self.pc.commands["TGT1"]["PKT2"].messages_disabled)

    def test_marks_the_packet_as_hidden(self):
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('COMMAND tgt1 pkt1 LITTLE_ENDIAN "Description"\n')
            tf.write("HIDDEN\n")
            tf.write('COMMAND tgt1 pkt2 LITTLE_ENDIAN "Description"\n')
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")
            self.assertTrue(self.pc.commands["TGT1"]["PKT1"].hidden)
            self.assertFalse(self.pc.commands["TGT1"]["PKT1"].disabled)
            self.assertFalse(self.pc.commands["TGT1"]["PKT2"].hidden)
            self.assertFalse(self.pc.commands["TGT1"]["PKT2"].disabled)

    def test_marks_the_packet_as_disabled(self):
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('COMMAND tgt1 pkt1 LITTLE_ENDIAN "Description"\n')
            tf.write("DISABLED\n")
            tf.write('COMMAND tgt1 pkt2 LITTLE_ENDIAN "Description"\n')
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")
            self.assertTrue(self.pc.commands["TGT1"]["PKT1"].hidden)
            self.assertTrue(self.pc.commands["TGT1"]["PKT1"].disabled)
            self.assertFalse(self.pc.commands["TGT1"]["PKT2"].hidden)
            self.assertFalse(self.pc.commands["TGT1"]["PKT2"].disabled)

    def test_marks_the_packet_as_a_virtual_packet(self):
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Description"\n')
            tf.write("VIRTUAL\n")
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")
            self.assertTrue(self.pc.telemetry["TGT1"]["PKT1"].hidden)
            self.assertTrue(self.pc.telemetry["TGT1"]["PKT1"].disabled)
            self.assertTrue(self.pc.telemetry["TGT1"]["PKT1"].virtual)

    def test_warns_for_telemetry_packet_with_no_id_items(self):
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Description"\n')
            tf.write("  ITEM item1 0 8 UINT\n")
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")
            self.assertIn(
                "Telemetry packet TGT1 PKT1 has no ID_ITEMS and will match all buffers",
                self.pc.warnings,
            )

    def test_warns_for_command_packet_with_no_id_items(self):
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('COMMAND tgt1 pkt1 LITTLE_ENDIAN "Description"\n')
            tf.write("  PARAMETER item1 0 8 UINT 0 255 0\n")
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")
            self.assertIn(
                "Command packet TGT1 PKT1 has no ID_ITEMS and will match all buffers",
                self.pc.warnings,
            )

    def test_does_not_warn_for_packets_with_id_items(self):
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Description"\n')
            tf.write("  APPEND_ID_ITEM item1 8 UINT 1\n")
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")
            no_id_warnings = [w for w in self.pc.warnings if "no ID_ITEMS" in w]
            self.assertEqual(len(no_id_warnings), 0)

    def test_does_not_warn_for_virtual_packets(self):
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Description"\n')
            tf.write("  VIRTUAL\n")
            tf.write("  ITEM item1 0 8 UINT\n")
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")
            no_id_warnings = [w for w in self.pc.warnings if "no ID_ITEMS" in w]
            self.assertEqual(len(no_id_warnings), 0)

    def test_does_not_warn_for_disabled_packets(self):
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('COMMAND tgt1 pkt1 LITTLE_ENDIAN "Description"\n')
            tf.write("  DISABLED\n")
            tf.write("  PARAMETER item1 0 8 UINT 0 255 0\n")
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")
            no_id_warnings = [w for w in self.pc.warnings if "no ID_ITEMS" in w]
            self.assertEqual(len(no_id_warnings), 0)

    def test_does_not_warn_for_catchall_packets(self):
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Description"\n')
            tf.write("  CATCHALL\n")
            tf.write("  ITEM item1 0 8 UINT\n")
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")
            no_id_warnings = [w for w in self.pc.warnings if "no ID_ITEMS" in w]
            self.assertEqual(len(no_id_warnings), 0)

    def test_sets_the_accessor_for_the_packet(self):
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Description"\n')
            tf.write("ACCESSOR openc3/accessors/xml_accessor.py\n")
            tf.write('COMMAND tgt2 pkt1 LITTLE_ENDIAN "Description"\n')
            tf.write("ACCESSOR CborAccessor\n")  # Still works with the deprecated class name syntax
            tf.seek(0)
            self.pc.process_file(tf.name, "SYSTEM")
            self.assertEqual(
                self.pc.telemetry["TGT1"]["PKT1"].accessor.__class__.__name__,
                "XmlAccessor",
            )
            self.assertEqual(
                self.pc.commands["TGT2"]["PKT1"].accessor.__class__.__name__,
                "CborAccessor",
            )

    def test_handles_bad_accessors(self):
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Description"\n')
            tf.write("ACCESSOR openc3/accessors/nope_accessor.py\n")
            tf.seek(0)
            with self.assertRaisesRegex(
                ConfigParser.Error,
                "ModuleNotFoundError parsing openc3/accessors/nope_accessor.py. Usage: ACCESSOR",
            ):
                self.pc.process_file(tf.name, "SYSTEM")

    def test_response_only_applies_to_commands(self):
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
            tf.write("  ITEM item1 0 8 UINT\n")
            tf.write("  RESPONSE TGT1 PKT1\n")
            tf.seek(0)
            with self.assertRaisesRegex(ConfigParser.Error, "RESPONSE only applies to command packets"):
                self.pc.process_file(tf.name, "TGT1")

    def test_response_requires_two_params(self):
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
            tf.write("  ITEM item1 0 8 UINT\n")
            tf.write("  RESPONSE TGT1\n")
            tf.seek(0)
            with self.assertRaisesRegex(ConfigParser.Error, "Not enough parameters for RESPONSE"):
                self.pc.process_file(tf.name, "TGT1")

        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
            tf.write("  ITEM item1 0 8 UINT\n")
            tf.write("  RESPONSE TGT1 PKT1 ITEM1\n")
            tf.seek(0)
            with self.assertRaisesRegex(ConfigParser.Error, "Too many parameters for RESPONSE"):
                self.pc.process_file(tf.name, "TGT1")

    def test_response_sets_the_packet_response(self):
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('COMMAND tgt1 pkt1 LITTLE_ENDIAN "Description"\n')
            tf.write("RESPONSE TGT2 PKT2\n")
            tf.seek(0)
            self.pc.process_file(tf.name, "SYSTEM")
            self.assertEqual(self.pc.commands["TGT1"]["PKT1"].response, ["TGT2", "PKT2"])
            self.assertIsNone(self.pc.commands["TGT1"]["PKT1"].error_response)

    def test_error_response_only_applies_to_commands(self):
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
            tf.write("  ITEM item1 0 8 UINT\n")
            tf.write("  ERROR_RESPONSE TGT1 PKT1\n")
            tf.seek(0)
            with self.assertRaisesRegex(ConfigParser.Error, "ERROR_RESPONSE only applies to command packets"):
                self.pc.process_file(tf.name, "TGT1")

    def test_error_response_sets_the_packet_error_response(self):
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('COMMAND tgt1 pkt1 LITTLE_ENDIAN "Description"\n')
            tf.write("ERROR_RESPONSE TGT2 PKT2\n")
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")
            self.assertEqual(self.pc.commands["TGT1"]["PKT1"].error_response, ["TGT2", "PKT2"])
            self.assertIsNone(self.pc.commands["TGT1"]["PKT1"].response)

    def test_screen_only_applies_to_commands(self):
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
            tf.write("  ITEM item1 0 8 UINT\n")
            tf.write("  SCREEN TGT1 screen\n")
            tf.seek(0)
            with self.assertRaisesRegex(ConfigParser.Error, "SCREEN only applies to command packets"):
                self.pc.process_file(tf.name, "TGT1")

    def test_screen_requires_two_params(self):
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
            tf.write("  ITEM item1 0 8 UINT\n")
            tf.write("  SCREEN TGT1\n")
            tf.seek(0)
            with self.assertRaisesRegex(ConfigParser.Error, "Not enough parameters for SCREEN"):
                self.pc.process_file(tf.name, "TGT1")

        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
            tf.write("  ITEM item1 0 8 UINT\n")
            tf.write("  SCREEN TGT1 SCREEN ANOTHER\n")
            tf.seek(0)
            with self.assertRaisesRegex(ConfigParser.Error, "Too many parameters for SCREEN"):
                self.pc.process_file(tf.name, "TGT1")

    def test_screen_sets_the_command_screen(self):
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('COMMAND tgt1 pkt1 LITTLE_ENDIAN "Description"\n')
            tf.write("SCREEN TGT2 SCREEN\n")
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")
            self.assertEqual(self.pc.commands["TGT1"]["PKT1"].screen, ["TGT2", "SCREEN"])

    def test_related_item_only_applies_to_commands(self):
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
            tf.write("  ITEM item1 0 8 UINT\n")
            tf.write("  RELATED_ITEM TGT1 PKT1 ITEM1\n")
            tf.seek(0)
            with self.assertRaisesRegex(ConfigParser.Error, "RELATED_ITEM only applies to command packets"):
                self.pc.process_file(tf.name, "TGT1")

    def test_related_item_requires_three_params(self):
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
            tf.write("  ITEM item1 0 8 UINT\n")
            tf.write("  RELATED_ITEM TGT1\n")
            tf.seek(0)
            with self.assertRaisesRegex(ConfigParser.Error, "Not enough parameters for RELATED_ITEM"):
                self.pc.process_file(tf.name, "TGT1")

        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
            tf.write("  ITEM item1 0 8 UINT\n")
            tf.write("  RELATED_ITEM TGT1 PKT1\n")
            tf.seek(0)
            with self.assertRaisesRegex(ConfigParser.Error, "Not enough parameters for RELATED_ITEM"):
                self.pc.process_file(tf.name, "TGT1")

        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
            tf.write("  ITEM item1 0 8 UINT\n")
            tf.write("  RELATED_ITEM TGT1 PKT1 ITEM1 RAW\n")
            tf.seek(0)
            with self.assertRaisesRegex(ConfigParser.Error, "Too many parameters for RELATED_ITEM"):
                self.pc.process_file(tf.name, "TGT1")

    def test_related_item_sets_the_command_related_item(self):
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('COMMAND tgt1 pkt1 LITTLE_ENDIAN "Description"\n')
            tf.write("  RELATED_ITEM TGT1 PKT1 ITEM1\n")
            tf.write("  RELATED_ITEM TGT1 PKT1 ITEM2\n")
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")
            self.assertEqual(
                self.pc.commands["TGT1"]["PKT1"].related_items,
                [["TGT1", "PKT1", "ITEM1"], ["TGT1", "PKT1", "ITEM2"]],
            )

    def test_sets_the_template(self):
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Description"\n')
            tf.write('TEMPLATE "This is a template"\n')
            tf.write('COMMAND tgt1 pkt1 LITTLE_ENDIAN "Description"\n')
            tf.write('TEMPLATE "Another Template"\n')
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")
            self.assertEqual(self.pc.telemetry["TGT1"]["PKT1"].template, b"This is a template")
            self.assertEqual(self.pc.commands["TGT1"]["PKT1"].template, b"Another Template")

    def test_uses_json_template(self):
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('COMMAND tgt1 pkt99 LITTLE_ENDIAN "Description"\n')
            tf.write("ACCESSOR openc3/accessors/json_accessor.py\n")
            tf.write(
                'TEMPLATE \'{"id_item":1, "item1":101, "more": { "item2":12, "item3":3.14, "item4":"Example", "item5":[4, 3, 2, 1] } }\'\n'
            )
            tf.write('APPEND_ID_PARAMETER ID_ITEM 32 INT 1 1 1 "Int Item"\n')
            tf.write("  KEY $.id_item\n")
            tf.write('APPEND_PARAMETER ITEM1 16 UINT MIN MAX 101 "Int Item 2"\n')
            tf.write("  KEY $.item1\n")
            tf.write("  UNITS CELSIUS C\n")
            tf.write('APPEND_PARAMETER ITEM2 16 UINT MIN MAX 12 "Int Item 3"\n')
            tf.write("  KEY $.more.item2\n")
            tf.write('  FORMAT_STRING "0x%X"\n')
            tf.write('APPEND_PARAMETER ITEM3 64 FLOAT MIN MAX 3.14 "Float Item"\n')
            tf.write("  KEY $.more.item3\n")
            tf.write('APPEND_PARAMETER ITEM4 128 STRING "Example" "String Item"\n')
            tf.write("  KEY $.more.item4\n")
            tf.write('APPEND_ARRAY_PARAMETER ITEM5 8 UINT 0 "Array Item"\n')
            tf.write("  KEY $.more.item5\n")
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")

        self.pc.commands["TGT1"]["PKT99"].restore_defaults()
        self.assertEqual(
            self.pc.commands["TGT1"]["PKT99"].buffer,
            # The formatting of this string has to be precise
            # Template values are preserved for accessor-based items with explicit keys
            bytearray(
                b'{"id_item":1, "item1":101, "more": { "item2":12, "item3":3.14, "item4":"Example", "item5":[4, 3, 2, 1] } }'
            ),
        )
        self.pc.commands["TGT1"]["PKT99"].write("item1", 202)
        self.pc.commands["TGT1"]["PKT99"].write("item2", 333)
        self.pc.commands["TGT1"]["PKT99"].write("item3", 7.89)
        self.pc.commands["TGT1"]["PKT99"].write("item4", "TEST")
        self.pc.commands["TGT1"]["PKT99"].write("item5", [6, 7, 8, 9])
        self.assertEqual(
            self.pc.commands["TGT1"]["PKT99"].buffer,
            # The formatting of this string has to be precise
            bytearray(b'{"id_item":1,"item1":202,"more":{"item2":333,"item3":7.89,"item4":"TEST","item5":[6,7,8,9]}}'),
        )

    def test_sets_the_template_via_file(self):
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            subdir = os.path.join(os.path.dirname(tf.name), "templates")
            os.makedirs(subdir, exist_ok=True)
            with open(os.path.join(subdir, "unittest.txt"), "w+") as data_file:
                data_file.write("File data")
            filename = "datafile2.txt"
            with open(os.path.dirname(tf.name) + "/" + filename, "wb") as fp:
                data = {
                    "id_item": 2,
                    "item1": 101,
                    "more": {
                        "item2": 12,
                        "item3": 3.14,
                        "item4": "Example",
                        "item5": [4, 3, 2, 1],
                    },
                }
                dump(data, fp)
            tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Description"\n')
            tf.write("TEMPLATE_FILE templates/unittest.txt\n")
            tf.write('COMMAND tgt1 pkt1 LITTLE_ENDIAN "Description"\n')
            tf.write("ACCESSOR openc3/accessors/cbor_accessor.py\n")
            tf.write(f"TEMPLATE_FILE {filename}\n")
            tf.write('APPEND_ID_PARAMETER ID_ITEM 32 INT 1 1 1 "Int Item"\n')
            tf.write("  KEY $.id_item\n")
            tf.write('APPEND_PARAMETER ITEM1 16 UINT MIN MAX 101 "Int Item 2"\n')
            tf.write("  KEY $.item1\n")
            tf.write("  UNITS CELSIUS C\n")
            tf.write('APPEND_PARAMETER ITEM2 16 UINT MIN MAX 12 "Int Item 3"\n')
            tf.write("  KEY $.more.item2\n")
            tf.write('  FORMAT_STRING "0x%X"\n')
            tf.write('APPEND_PARAMETER ITEM3 64 FLOAT MIN MAX 3.14 "Float Item"\n')
            tf.write("  KEY $.more.item3\n")
            tf.write('APPEND_PARAMETER ITEM4 128 STRING "Example" "String Item"\n')
            tf.write("  KEY $.more.item4\n")
            tf.write('APPEND_ARRAY_PARAMETER ITEM5 8 UINT 0 "Array Item"\n')
            tf.write("  KEY $.more.item5\n")
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")
        self.assertEqual(self.pc.telemetry["TGT1"]["PKT1"].template, b"File data")
        self.pc.commands["TGT1"]["PKT1"].restore_defaults()
        self.assertEqual(
            loads(self.pc.commands["TGT1"]["PKT1"].buffer),
            # Template values are preserved for accessor-based items with explicit keys
            {
                "id_item": 2,
                "item1": 101,
                "more": {
                    "item2": 12,
                    "item3": 3.14,
                    "item4": "Example",
                    "item5": [4, 3, 2, 1],
                },
            },
        )
        self.pc.commands["TGT1"]["PKT1"].write("item1", 202)
        self.pc.commands["TGT1"]["PKT1"].write("item2", 333)
        self.pc.commands["TGT1"]["PKT1"].write("item3", 7.89)
        self.pc.commands["TGT1"]["PKT1"].write("item4", "TEST")
        self.pc.commands["TGT1"]["PKT1"].write("item5", [6, 7, 8, 9])
        self.assertEqual(
            loads(self.pc.commands["TGT1"]["PKT1"].buffer),
            # id_item remains 2 from template since it wasn't written
            {
                "id_item": 2,
                "item1": 202,
                "more": {
                    "item2": 333,
                    "item3": 7.89,
                    "item4": "TEST",
                    "item5": [6, 7, 8, 9],
                },
            },
        )
        shutil.rmtree(subdir)

    def test_rejects_absolute_template_files(self):
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Description"\n')
            tf.write(f"TEMPLATE_FILE {os.path.join(os.getcwd(), 'unittest.txt')}\n")
            tf.seek(0)
            with self.assertRaisesRegex(ConfigParser.Error, "Absolute paths are not allowed"):
                self.pc.process_file(tf.name, "TGT1")

    def test_rejects_template_files_outside_the_config_directory(self):
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Description"\n')
            tf.write("TEMPLATE_FILE ../../../../etc/passwd\n")
            tf.seek(0)
            with self.assertRaisesRegex(ConfigParser.Error, "Path traversal is not allowed"):
                self.pc.process_file(tf.name, "TGT1")

    def test_handles_bad_template_files(self):
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Description"\n')
            tf.write("TEMPLATE_FILE nope.txt\n")
            tf.seek(0)
            with self.assertRaisesRegex(ConfigParser.Error, "No such file or directory"):
                self.pc.process_file(tf.name, "TGT1")

    def test_marks_the_packet_as_hazardous(self):
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Description"\n')
            tf.write("HAZARDOUS\n")
            tf.write('TELEMETRY tgt1 pkt2 LITTLE_ENDIAN "Description"\n')
            tf.write('COMMAND tgt2 pkt1 LITTLE_ENDIAN "Description"\n')
            tf.write("HAZARDOUS\n")
            tf.write('COMMAND tgt2 pkt2 LITTLE_ENDIAN "Description"\n')
            tf.seek(0)
            self.pc.process_file(tf.name, "SYSTEM")
            self.assertTrue(self.pc.telemetry["TGT1"]["PKT1"].hazardous)
            self.assertFalse(self.pc.telemetry["TGT1"]["PKT2"].hazardous)
            self.assertTrue(self.pc.commands["TGT2"]["PKT1"].hazardous)
            self.assertFalse(self.pc.commands["TGT2"]["PKT2"].hazardous)

    def test_hazardous_takes_a_description(self):
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('COMMAND tgt1 pkt1 LITTLE_ENDIAN "Description"\n')
            tf.write('HAZARDOUS "Hazardous description"\n')
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")
            self.assertTrue(self.pc.commands["TGT1"]["PKT1"].hazardous)
            self.assertEqual(
                self.pc.commands["TGT1"]["PKT1"].hazardous_description,
                "Hazardous description",
            )

    def test_marks_the_packet_as_restricted(self):
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('COMMAND tgt2 pkt1 LITTLE_ENDIAN "Description"\n')
            tf.write("RESTRICTED\n")
            tf.write('COMMAND tgt2 pkt2 LITTLE_ENDIAN "Description"\n')
            tf.seek(0)
            self.pc.process_file(tf.name, "SYSTEM")
            self.assertTrue(self.pc.commands["TGT2"]["PKT1"].restricted)
            self.assertFalse(self.pc.commands["TGT2"]["PKT2"].restricted)

    def test_complains_about_missing_conversion_file(self):
        self.pc = PacketConfig()

        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
            tf.write('  ITEM item1 0 16 INT "Integer Item"\n')
            tf.write("  READ_CONVERSION openc3/missing.py\n")
            tf.seek(0)
            with self.assertRaisesRegex(
                ConfigParser.Error,
                "No module named 'openc3.missing'",
            ):
                self.pc.process_file(tf.name, "TGT1")

        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('COMMAND tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
            tf.write("  PARAMETER item1 0 16 INT 0 0 0\n")
            tf.write("  WRITE_CONVERSION openc3/missing.rb\n")
            tf.seek(0)
            with self.assertRaisesRegex(
                ConfigParser.Error,
                "No module named 'openc3.missing'",
            ):
                self.pc.process_file(tf.name, "TGT1")

    def test_complains_about_a_non_openc3_conversion_class(self):
        filename = os.path.join(os.path.dirname(__file__), "../../openc3/test_convert.py")
        if os.path.isfile(filename):
            os.remove(filename)
        with open(filename, "a") as file:
            file.write("class TestConvert:\n  pass")

        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
            tf.write('  ITEM item1 0 16 INT "Integer Item"\n')
            tf.write("  READ_CONVERSION openc3/test_convert.py\n")
            tf.seek(0)
            with self.assertRaisesRegex(
                ConfigParser.Error,
                "read_conversion must be a Conversion but is a TestConvert",
            ):
                self.pc.process_file(tf.name, "TGT1")

        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('COMMAND tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
            tf.write("  PARAMETER item1 0 16 INT 0 0 0\n")
            tf.write("  WRITE_CONVERSION openc3/test_convert.py\n")
            tf.seek(0)
            with self.assertRaisesRegex(
                ConfigParser.Error,
                "write_conversion must be a Conversion but is a TestConvert",
            ):
                self.pc.process_file(tf.name, "TGT1")
        os.remove(filename)

    def test_parses_the_conversion(self):
        filename = os.path.join(os.path.dirname(__file__), "../../openc3/test_real_conversion.py")
        if os.path.isfile(filename):
            os.remove(filename)
        with open(filename, "a") as file:
            file.write("from openc3.conversions.conversion import Conversion\n")
            file.write("class TestRealConversion(Conversion):\n")
            file.write("  def call(self, value, packet, buffer):\n")
            file.write("    return value * 2\n")

        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
            tf.write('  ITEM item1 0 16 INT "Integer Item"\n')
            tf.write("  READ_CONVERSION openc3/test_real_conversion.py\n")
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")
            self.pc.telemetry["TGT1"]["PKT1"].buffer = b"\x01\x00"
            self.assertEqual(self.pc.telemetry["TGT1"]["PKT1"].read("ITEM1"), 2)

        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('COMMAND tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
            tf.write("  PARAMETER item1 0 16 INT 0 0 0\n")
            tf.write("  WRITE_CONVERSION openc3/test_real_conversion.py\n")
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")
            self.pc.commands["TGT1"]["PKT1"].write("ITEM1", 3)
            self.assertEqual(self.pc.commands["TGT1"]["PKT1"].read("ITEM1"), 6)
        os.remove(filename)

    def test_performs_a_polynomial_conversion(self):
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
            tf.write('  ITEM item1 0 16 INT "Integer Item"\n')
            tf.write("  POLY_READ_CONVERSION 5 2\n")
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")
            self.pc.telemetry["TGT1"]["PKT1"].buffer = b"\x01\x00"
            self.assertEqual(self.pc.telemetry["TGT1"]["PKT1"].read("ITEM1"), 7.0)

        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('COMMAND tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
            tf.write("  PARAMETER item1 0 16 INT 0 0 0\n")
            tf.write("  POLY_WRITE_CONVERSION 5 2\n")
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")
            self.pc.commands["TGT1"]["PKT1"].write("ITEM1", 3)
            self.assertEqual(self.pc.commands["TGT1"]["PKT1"].read("ITEM1"), 11)

    def test_performs_a_segmented_polynomial_conversion(self):
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
            tf.write('  ITEM item1 0 16 INT "Integer Item"\n')
            tf.write("  SEG_POLY_READ_CONVERSION 0 1 2\n")
            tf.write("  SEG_POLY_READ_CONVERSION 5 2 3\n")
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")
            self.pc.telemetry["TGT1"]["PKT1"].buffer = b"\x01\x00"
            self.assertEqual(self.pc.telemetry["TGT1"]["PKT1"].read("ITEM1"), 3.0)
            self.pc.telemetry["TGT1"]["PKT1"].buffer = b"\x05\x00"
            self.assertEqual(self.pc.telemetry["TGT1"]["PKT1"].read("ITEM1"), 17.0)

        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('COMMAND tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
            tf.write("  PARAMETER item1 0 16 INT 0 0 0\n")
            tf.write("  SEG_POLY_WRITE_CONVERSION 0 1 2\n")
            tf.write("  SEG_POLY_WRITE_CONVERSION 5 2 3\n")
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")
            self.pc.commands["TGT1"]["PKT1"].write("ITEM1", 1)
            self.assertEqual(self.pc.commands["TGT1"]["PKT1"].read("ITEM1"), 3)
            self.pc.commands["TGT1"]["PKT1"].write("ITEM1", 5)
            self.assertEqual(self.pc.commands["TGT1"]["PKT1"].read("ITEM1"), 17)

    def test_processes_a_generic_conversion(self):
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
            tf.write('  APPEND_ITEM item1 16 UINT "Item"\n')
            tf.write("    GENERIC_WRITE_CONVERSION_START\n")
            tf.write("      2.0 * value\n")
            tf.write("    GENERIC_WRITE_CONVERSION_END\n")
            tf.write('  APPEND_ITEM item2 8 UINT "Item"\n')
            tf.write("    GENERIC_READ_CONVERSION_START\n")
            tf.write('      f"Number {value}"\n')
            tf.write("    GENERIC_READ_CONVERSION_END\n")
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")
            pkt = self.pc.telemetry["TGT1"]["PKT1"]
            pkt.write("item1", 2)
            self.assertEqual(pkt.read("item1"), 4)
            self.assertEqual(pkt.read("item2"), "Number 0")

    def test_processes_a_generic_conversion_with_a_defined_type(self):
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
            tf.write('  APPEND_ITEM item1 16 UINT "Item"\n')
            tf.write("    GENERIC_WRITE_CONVERSION_START UINT 8\n")
            tf.write("      2.0 * value\n")
            tf.write("    GENERIC_WRITE_CONVERSION_END\n")
            tf.write('  APPEND_ITEM item2 64 FLOAT "Item"\n')
            tf.write("    GENERIC_READ_CONVERSION_START FLOAT 32\n")
            tf.write("      2.0 * value\n")
            tf.write("    GENERIC_READ_CONVERSION_END\n")
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")
            pkt = self.pc.telemetry["TGT1"]["PKT1"]
            pkt.write("item1", 400)
            self.assertEqual(pkt.read("item1"), 800)
            pkt.write("item2", 400)
            self.assertEqual(pkt.read("item2"), 800.0)

    def test_processes_a_generic_conversion_with_bad_type(self):
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
            tf.write('  APPEND_ITEM item1 16 UINT "Item"\n')
            tf.write("    GENERIC_WRITE_CONVERSION_START RAW 8\n")
            tf.write("      2.0 * value\n")
            tf.write("    GENERIC_WRITE_CONVERSION_END\n")
            tf.seek(0)
            with self.assertRaisesRegex(
                ConfigParser.Error,
                "Invalid converted_type: RAW",
            ):
                self.pc.process_file(tf.name, "TGT1")

    def test_ensures_limits_sets_have_unique_names(self):
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
            tf.write('  APPEND_ITEM item1 16 UINT "Item"\n')
            tf.write("    LIMITS DEFAULT 1 ENABLED 1 2 6 7\n")
            tf.write("    LIMITS TVAC 1 ENABLED 1 2 6 7\n")
            tf.write("    LIMITS DEFAULT 1 ENABLED 8 9 12 13\n")
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")
            item = self.pc.telemetry["TGT1"]["PKT1"].items["ITEM1"]
            self.assertEqual(len(item.limits.values), 2)
            # Verify the last defined DEFAULT limits wins
            self.pc.telemetry["TGT1"]["PKT1"].buffer = b"\x04\x00"
            self.pc.telemetry["TGT1"]["PKT1"].enable_limits("ITEM1")
            self.pc.telemetry["TGT1"]["PKT1"].check_limits()
            self.assertEqual(item.limits.state, "RED_LOW")

    def test_apply_units_when_read_with_units(self):
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
            tf.write("  ITEM item1 0 8 UINT\n")
            tf.write("    UNITS Volts V\n")
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")
            self.assertEqual(self.pc.telemetry["TGT1"]["PKT1"].read("ITEM1", "WITH_UNITS"), "0 V")

    def test_saves_key(self):
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
            tf.write("  ITEM item1 0 8 UINT\n")
            tf.write("    KEY mykey\n")
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")
            self.assertEqual(self.pc.telemetry["TGT1"]["PKT1"].get_item("ITEM1").key, "mykey")

    def test_saves_metadata_for_items(self):
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
            tf.write("  ITEM item1 0 8 UINT\n")
            tf.write('    META TYPE "unsigned int"\n')
            tf.write("    META OTHER\n")
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")
            self.assertEqual(
                self.pc.telemetry["TGT1"]["PKT1"].get_item("item1").meta["TYPE"],
                ["unsigned int"],
            )
            self.assertEqual(self.pc.telemetry["TGT1"]["PKT1"].get_item("item1").meta["OTHER"], [])

    def test_sets_the_overflow_type_for_items(self):
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
            tf.write("  ITEM item1 0 8 UINT\n")
            tf.write("    OVERFLOW TRUNCATE\n")
            tf.write("  ITEM item2 8 8 UINT\n")
            tf.write("    OVERFLOW SATURATE\n")
            tf.write("  ITEM item3 16 8 UINT\n")
            tf.write("    OVERFLOW ERROR\n")
            tf.write("  ITEM item4 24 8 INT\n")
            tf.write("    OVERFLOW ERROR_ALLOW_HEX\n")
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")
            self.assertEqual(self.pc.telemetry["TGT1"]["PKT1"].get_item("item1").overflow, "TRUNCATE")
            self.assertEqual(self.pc.telemetry["TGT1"]["PKT1"].get_item("item2").overflow, "SATURATE")
            self.assertEqual(self.pc.telemetry["TGT1"]["PKT1"].get_item("item3").overflow, "ERROR")
            self.assertEqual(
                self.pc.telemetry["TGT1"]["PKT1"].get_item("item4").overflow,
                "ERROR_ALLOW_HEX",
            )

    def test_sets_the_variable_bit_size_variables(self):
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
            tf.write("  ITEM item1 0 8 UINT\n")
            tf.write("    VARIABLE_BIT_SIZE LEN 16 8\n")
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")
            vbs = {
                "length_item_name": "LEN",
                "length_bits_per_count": 16,
                "length_value_bit_offset": 8,
            }
            self.assertEqual(
                self.pc.telemetry["TGT1"]["PKT1"].get_item("item1").variable_bit_size,
                vbs,
            )

    def test_allows_item_overlap(self):
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('TELEMETRY tgt1 pkt2 LITTLE_ENDIAN "Packet"\n')
            tf.write("  ITEM item1 0 8 UINT\n")
            tf.write("    OVERLAP\n")
            tf.write("  ITEM item2 0 2 UINT\n")
            tf.write("    OVERLAP\n")
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")
            overlap_warnings = [w for w in self.pc.warnings if "overlap" in w]
            self.assertEqual(len(overlap_warnings), 0)

        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
            tf.write("  ITEM item1 0 8 UINT\n")
            tf.write("  ITEM item2 0 2 UINT\n")
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")
            # Items with same bit_offset are sorted by create_index, so item1 comes first
            # When item2 is checked, it overlaps with item1
            self.assertIn(
                "Bit definition overlap at bit offset 0 for packet TGT1 PKT1 items ITEM2 and ITEM1",
                self.pc.warnings,
            )

    def test_required_only_applies_to_a_command_parameter(self):
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
            tf.write("  ITEM item1 0 8 UINT\n")
            tf.write("    REQUIRED\n")
            tf.seek(0)
            with self.assertRaisesRegex(ConfigParser.Error, "REQUIRED only applies to command parameters"):
                self.pc.process_file(tf.name, "TGT1")

        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('COMMAND tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
            tf.write("  REQUIRED\n")
            tf.seek(0)
            with self.assertRaisesRegex(ConfigParser.Error, "No current item for REQUIRED"):
                self.pc.process_file(tf.name, "TGT1")

    def test_marks_a_command_parameter_as_required(self):
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('COMMAND tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
            tf.write("  PARAMETER item1 0 8 UINT 0 1 1\n")
            tf.write("    REQUIRED\n")
            tf.write("  PARAMETER item2 0 8 UINT 0 1 1\n")
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")
            self.assertTrue(self.pc.commands["TGT1"]["PKT1"].items["ITEM1"].required)
            self.assertFalse(self.pc.commands["TGT1"]["PKT1"].items["ITEM2"].required)

    def test_min_max_defaul_complains_if_used_on_telemetry_items(self):
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
            tf.write("  APPEND_ITEM item1 16 UINT\n")
            tf.write("    MINIMUM_VALUE 1\n")
            tf.seek(0)
            with self.assertRaisesRegex(ConfigParser.Error, "MINIMUM_VALUE only applies to command parameters"):
                self.pc.process_file(tf.name, "TGT1")

        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
            tf.write("  APPEND_ITEM item1 16 UINT\n")
            tf.write("    MAXIMUM_VALUE 3\n")
            tf.seek(0)
            with self.assertRaisesRegex(ConfigParser.Error, "MAXIMUM_VALUE only applies to command parameters"):
                self.pc.process_file(tf.name, "TGT1")

    def test_allows_overriding_the_defined_value(self):
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('COMMAND tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
            tf.write("  APPEND_PARAMETER item1 16 UINT 0 1 1\n")
            tf.write('  APPEND_PARAMETER item2 16 STRING "HI"\n')
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")
            self.pc.commands["TGT1"]["PKT1"].restore_defaults()
            self.assertEqual(self.pc.commands["TGT1"]["PKT1"].read("ITEM1"), 1)
            self.assertEqual(self.pc.commands["TGT1"]["PKT1"].items["ITEM1"].minimum, 0)
            self.assertEqual(self.pc.commands["TGT1"]["PKT1"].items["ITEM1"].maximum, 1)
            self.assertEqual(self.pc.commands["TGT1"]["PKT1"].read("ITEM2"), "HI")

        # Now override the values from above
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write("SELECT_COMMAND tgt1 pkt1\n")
            tf.write("SELECT_PARAMETER item1\n")
            tf.write("  MINIMUM_VALUE 1\n")
            tf.write("  MAXIMUM_VALUE 3\n")
            tf.write("  DEFAULT_VALUE 2\n")
            tf.write("SELECT_PARAMETER item2\n")
            tf.write('  DEFAULT_VALUE "NO"\n')
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")
            self.pc.commands["TGT1"]["PKT1"].restore_defaults()
            self.assertEqual(self.pc.commands["TGT1"]["PKT1"].read("ITEM1"), 2)
            self.assertEqual(self.pc.commands["TGT1"]["PKT1"].items["ITEM1"].minimum, 1)
            self.assertEqual(self.pc.commands["TGT1"]["PKT1"].items["ITEM1"].maximum, 3)
            self.assertEqual(self.pc.commands["TGT1"]["PKT1"].read("ITEM2"), "NO")

    def test_supports_hex_values_in_min_max_default(self):
        """Test that MINIMUM_VALUE, MAXIMUM_VALUE, and DEFAULT_VALUE support hexadecimal notation"""
        # Test basic hex values with lowercase 0x
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('COMMAND tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
            tf.write("  APPEND_PARAMETER item1 16 UINT 0 65535 0\n")
            tf.write("  MINIMUM_VALUE 0x10\n")
            tf.write("  MAXIMUM_VALUE 0xff\n")
            tf.write("  DEFAULT_VALUE 0x80\n")
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")
            self.pc.commands["TGT1"]["PKT1"].restore_defaults()
            self.assertEqual(self.pc.commands["TGT1"]["PKT1"].items["ITEM1"].minimum, 0x10)
            self.assertEqual(self.pc.commands["TGT1"]["PKT1"].items["ITEM1"].maximum, 0xFF)
            self.assertEqual(self.pc.commands["TGT1"]["PKT1"].read("ITEM1"), 0x80)

        # Test uppercase 0X notation
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('COMMAND tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
            tf.write("  APPEND_PARAMETER item1 32 UINT 0 4294967295 0\n")
            tf.write("  MINIMUM_VALUE 0X100\n")
            tf.write("  MAXIMUM_VALUE 0XFFFF\n")
            tf.write("  DEFAULT_VALUE 0X1000\n")
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")
            self.pc.commands["TGT1"]["PKT1"].restore_defaults()
            self.assertEqual(self.pc.commands["TGT1"]["PKT1"].items["ITEM1"].minimum, 0x100)
            self.assertEqual(self.pc.commands["TGT1"]["PKT1"].items["ITEM1"].maximum, 0xFFFF)
            self.assertEqual(self.pc.commands["TGT1"]["PKT1"].read("ITEM1"), 0x1000)

        # Test mixed case hex digits
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('COMMAND tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
            tf.write("  APPEND_PARAMETER item1 32 UINT 0 4294967295 0\n")
            tf.write("  MINIMUM_VALUE 0xAbC\n")
            tf.write("  MAXIMUM_VALUE 0xDeAdBeEf\n")
            tf.write("  DEFAULT_VALUE 0xCaFeBaBe\n")
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")
            self.pc.commands["TGT1"]["PKT1"].restore_defaults()
            self.assertEqual(self.pc.commands["TGT1"]["PKT1"].items["ITEM1"].minimum, 0xABC)
            self.assertEqual(self.pc.commands["TGT1"]["PKT1"].items["ITEM1"].maximum, 0xDEADBEEF)
            self.assertEqual(self.pc.commands["TGT1"]["PKT1"].read("ITEM1"), 0xCAFEBABE)

        # Test hex with SELECT_PARAMETER
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('COMMAND tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
            tf.write("  APPEND_PARAMETER item1 8 UINT 0 255 0\n")
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")

        # Override with hex values
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write("SELECT_COMMAND tgt1 pkt1\n")
            tf.write("SELECT_PARAMETER item1\n")
            tf.write("  MINIMUM_VALUE 0x01\n")
            tf.write("  MAXIMUM_VALUE 0xFE\n")
            tf.write("  DEFAULT_VALUE 0x7F\n")
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")
            self.pc.commands["TGT1"]["PKT1"].restore_defaults()
            self.assertEqual(self.pc.commands["TGT1"]["PKT1"].items["ITEM1"].minimum, 0x01)
            self.assertEqual(self.pc.commands["TGT1"]["PKT1"].items["ITEM1"].maximum, 0xFE)
            self.assertEqual(self.pc.commands["TGT1"]["PKT1"].read("ITEM1"), 0x7F)

        # Test single digit hex
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('COMMAND tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
            tf.write("  APPEND_PARAMETER item1 8 UINT 0 255 0\n")
            tf.write("  MINIMUM_VALUE 0x0\n")
            tf.write("  MAXIMUM_VALUE 0xF\n")
            tf.write("  DEFAULT_VALUE 0xA\n")
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")
            self.pc.commands["TGT1"]["PKT1"].restore_defaults()
            self.assertEqual(self.pc.commands["TGT1"]["PKT1"].items["ITEM1"].minimum, 0x0)
            self.assertEqual(self.pc.commands["TGT1"]["PKT1"].items["ITEM1"].maximum, 0xF)
            self.assertEqual(self.pc.commands["TGT1"]["PKT1"].read("ITEM1"), 0xA)

        # Test hex values with INT type (signed)
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('COMMAND tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
            tf.write("  APPEND_PARAMETER item1 16 INT -32768 32767 0\n")
            tf.write("  MINIMUM_VALUE 0x10\n")
            tf.write("  MAXIMUM_VALUE 0x7FFF\n")
            tf.write("  DEFAULT_VALUE 0x100\n")
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")
            self.pc.commands["TGT1"]["PKT1"].restore_defaults()
            self.assertEqual(self.pc.commands["TGT1"]["PKT1"].items["ITEM1"].minimum, 0x10)
            self.assertEqual(self.pc.commands["TGT1"]["PKT1"].items["ITEM1"].maximum, 0x7FFF)
            self.assertEqual(self.pc.commands["TGT1"]["PKT1"].read("ITEM1"), 0x100)

    def test_allows_appending_derived_items(self):
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
            tf.write("  APPEND_ITEM item1 0 DERIVED\n")
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")
            self.assertEqual(self.pc.telemetry["TGT1"]["PKT1"].items["ITEM1"].data_type, "DERIVED")

    def test_detects_overlapping_items_without_IGNORE_OVERLAP(self):
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
            tf.write("  ITEM item1 0 8 UINT\n")
            tf.write("  ITEM item2 4 4 UINT\n")
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")
            self.assertIn(
                "Bit definition overlap at bit offset 4 for packet TGT1 PKT1 items ITEM2 and ITEM1",
                self.pc.warnings,
            )

    def test_ignores_overlapping_items_with_IGNORE_OVERLAP(self):
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"\n')
            tf.write("  IGNORE_OVERLAP\n")
            tf.write("  ITEM item1 0 8 UINT\n")
            tf.write("  ITEM item2 4 4 UINT\n")
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")
            overlap_warnings = [w for w in self.pc.warnings if "overlap" in w]
            self.assertEqual(len(overlap_warnings), 0)

    def test_hex_states(self):
        with tempfile.NamedTemporaryFile(mode="w") as tf:
            tf.write('TELEMETRY tgt1 pkt1 BIG_ENDIAN "Packet"\n')
            tf.write("  ITEM item1 0 8 UINT\n")
            tf.write("    STATE ZERO 0x00\n")
            tf.write("    STATE ONE 0x01\n")
            tf.write("    STATE TWO 0x02\n")
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")
            item = self.pc.telemetry["TGT1"]["PKT1"].get_item("ITEM1")
            self.assertEqual(item.states, {"ZERO": 0x00, "ONE": 0x01, "TWO": 0x02})

    def test_processes_subpacket_keyword(self):
        with tempfile.NamedTemporaryFile(mode="w", suffix=".txt", delete=False) as tf:
            tf.write("TELEMETRY TGT1 PKT1 BIG_ENDIAN\n")
            tf.write("  SUBPACKET\n")
            tf.write("  APPEND_ID_ITEM ITEM1 8 UINT 1\n")
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")
            packet = self.pc.telemetry["TGT1"]["PKT1"]
            self.assertTrue(packet.subpacket)

        os.unlink(tf.name)

    def test_processes_subpacketizer_keyword(self):
        # Directly set the subpacketizer on a packet to test it works
        with tempfile.NamedTemporaryFile(mode="w", suffix=".txt", delete=False) as tf:
            tf.write("TELEMETRY TGT1 PKT1 BIG_ENDIAN\n")
            tf.write("  APPEND_ID_ITEM ITEM1 8 UINT 1\n")
            tf.seek(0)

            self.pc.process_file(tf.name, "TGT1")
            packet = self.pc.telemetry["TGT1"]["PKT1"]

            # Manually set subpacketizer to test the attribute works
            packet.subpacketizer = DummySubpacketizer(packet, "arg1", "arg2")

            self.assertIsNotNone(packet.subpacketizer)
            self.assertIsInstance(packet.subpacketizer, DummySubpacketizer)
            self.assertEqual(packet.subpacketizer.args, ["arg1", "arg2"])

        os.unlink(tf.name)

    def test_unique_id_mode_autodetection_for_commands(self):
        with tempfile.NamedTemporaryFile(mode="w", suffix=".txt", delete=False) as tf:
            # Two packets with same ID but different field layouts - should trigger unique_id_mode
            tf.write("COMMAND TGT1 PKT1 BIG_ENDIAN\n")
            tf.write("  APPEND_ID_PARAMETER PARAM1 8 UINT 1 1 1\n")
            tf.write("  APPEND_PARAMETER PARAM2 8 UINT 0 0 0\n")
            tf.write("COMMAND TGT1 PKT2 BIG_ENDIAN\n")
            tf.write("  APPEND_ID_PARAMETER PARAM1 16 UINT 1 1 1\n")
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")
            self.assertTrue(self.pc.cmd_unique_id_mode.get("TGT1"))

    def test_unique_id_mode_autodetection_for_telemetry(self):
        with tempfile.NamedTemporaryFile(mode="w", suffix=".txt", delete=False) as tf:
            # Two packets with same ID but different field layouts - should trigger unique_id_mode
            tf.write("TELEMETRY TGT1 PKT1 BIG_ENDIAN\n")
            tf.write("  APPEND_ID_ITEM ITEM1 8 UINT 1\n")
            tf.write("  APPEND_ITEM ITEM2 8 UINT\n")
            tf.write("TELEMETRY TGT1 PKT2 BIG_ENDIAN\n")
            tf.write("  APPEND_ID_ITEM ITEM1 16 UINT 1\n")
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")
            self.assertTrue(self.pc.tlm_unique_id_mode.get("TGT1"))

        os.unlink(tf.name)

    def test_unique_id_mode_autodetection_for_mixed_accessors(self):
        # Packets with identical ID layouts but different accessors (e.g. CBOR + JSON)
        # must trigger unique_id_mode. Otherwise the hash-lookup path uses the first
        # packet's accessor for every incoming buffer, which fails when the buffer's
        # encoding differs from that accessor's expected format. See issue #3178.
        with tempfile.NamedTemporaryFile(mode="w", suffix=".txt", delete=False) as tf:
            tf.write("TELEMETRY TGT1 CBOR_PKT BIG_ENDIAN\n")
            tf.write("  ACCESSOR CborAccessor\n")
            tf.write("  APPEND_ID_ITEM ID 16 UINT 100\n")
            tf.write("    KEY $.id\n")
            tf.write("TELEMETRY TGT1 JSON_PKT BIG_ENDIAN\n")
            tf.write("  ACCESSOR JsonAccessor\n")
            tf.write("  APPEND_ID_ITEM ID 16 UINT 101\n")
            tf.write("    KEY $.id\n")
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")
            self.assertTrue(self.pc.tlm_unique_id_mode.get("TGT1"))

        os.unlink(tf.name)

    def test_unique_id_mode_autodetection_for_mixed_accessor_args(self):
        # Same accessor class with different args (e.g. HttpAccessor wrapping
        # JsonAccessor vs CborAccessor) still decodes the buffer differently,
        # so unique_id_mode must trigger. Without args in the signature both
        # packets would look identical and the wrong accessor would be used
        # for any buffer that doesn't match the first-registered packet's body.
        with tempfile.NamedTemporaryFile(mode="w", suffix=".txt", delete=False) as tf:
            tf.write("TELEMETRY TGT1 HTTP_JSON BIG_ENDIAN\n")
            tf.write("  ACCESSOR HttpAccessor JsonAccessor\n")
            tf.write("  APPEND_ID_ITEM ID 16 UINT 100\n")
            tf.write("    KEY $.id\n")
            tf.write("TELEMETRY TGT1 HTTP_CBOR BIG_ENDIAN\n")
            tf.write("  ACCESSOR HttpAccessor CborAccessor\n")
            tf.write("  APPEND_ID_ITEM ID 16 UINT 101\n")
            tf.write("    KEY $.id\n")
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")
            self.assertTrue(self.pc.tlm_unique_id_mode.get("TGT1"))

        os.unlink(tf.name)

    def test_unique_id_mode_autodetection_for_mixed_structure_accessors(self):
        # Two packets with the same outer (default Binary) accessor but
        # STRUCTUREs whose source packets have different accessors must
        # trigger unique_id_mode. The cloned structure id_items are decoded
        # via the parent's structure accessor, so the structure accessor
        # belongs in the signature.
        with tempfile.NamedTemporaryFile(mode="w", suffix=".txt", delete=False) as tf:
            tf.write("TELEMETRY TGT1 SUB_A BIG_ENDIAN\n")
            tf.write("  SUBPACKET\n")
            tf.write("  ACCESSOR JsonAccessor\n")
            tf.write("  APPEND_ID_ITEM ID 16 UINT 100\n")
            tf.write("    KEY $.id\n")
            tf.write("TELEMETRY TGT1 SUB_B BIG_ENDIAN\n")
            tf.write("  SUBPACKET\n")
            tf.write("  ACCESSOR CborAccessor\n")
            tf.write("  APPEND_ID_ITEM ID 16 UINT 101\n")
            tf.write("    KEY $.id\n")
            tf.write("TELEMETRY TGT1 PKT_A BIG_ENDIAN\n")
            tf.write("  APPEND_STRUCTURE MY_STRUCT 16 TLM TGT1 SUB_A\n")
            tf.write("TELEMETRY TGT1 PKT_B BIG_ENDIAN\n")
            tf.write("  APPEND_STRUCTURE MY_STRUCT 16 TLM TGT1 SUB_B\n")
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")
            self.assertTrue(self.pc.tlm_unique_id_mode.get("TGT1"))

        os.unlink(tf.name)

    def test_unique_id_mode_not_triggered_when_structure_accessors_match(self):
        # Two packets with the same outer accessor AND structures with the
        # same accessor (and same args) must NOT trigger unique_id_mode --
        # the signature should match so the shared hash-lookup path is used.
        with tempfile.NamedTemporaryFile(mode="w", suffix=".txt", delete=False) as tf:
            tf.write("TELEMETRY TGT1 SUB_A BIG_ENDIAN\n")
            tf.write("  SUBPACKET\n")
            tf.write("  ACCESSOR JsonAccessor\n")
            tf.write("  APPEND_ID_ITEM ID 16 UINT 100\n")
            tf.write("    KEY $.id\n")
            tf.write("TELEMETRY TGT1 SUB_B BIG_ENDIAN\n")
            tf.write("  SUBPACKET\n")
            tf.write("  ACCESSOR JsonAccessor\n")
            tf.write("  APPEND_ID_ITEM ID 16 UINT 101\n")
            tf.write("    KEY $.id\n")
            tf.write("TELEMETRY TGT1 PKT_A BIG_ENDIAN\n")
            tf.write("  APPEND_STRUCTURE MY_STRUCT 16 TLM TGT1 SUB_A\n")
            tf.write("TELEMETRY TGT1 PKT_B BIG_ENDIAN\n")
            tf.write("  APPEND_STRUCTURE MY_STRUCT 16 TLM TGT1 SUB_B\n")
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")
            self.assertFalse(self.pc.tlm_unique_id_mode.get("TGT1"))

        os.unlink(tf.name)

    def test_subpacket_id_value_hash_separation(self):
        with tempfile.NamedTemporaryFile(mode="w", suffix=".txt", delete=False) as tf:
            # Create a normal packet and a subpacket with the same ID
            tf.write("TELEMETRY TGT1 PKT1 BIG_ENDIAN\n")
            tf.write("  APPEND_ID_ITEM ITEM1 8 UINT 1\n")
            tf.write("TELEMETRY TGT1 SUB1 BIG_ENDIAN\n")
            tf.write("  SUBPACKET\n")
            tf.write("  APPEND_ID_ITEM ITEM1 8 UINT 1\n")
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")
            # Both should be in separate hashes
            self.assertIn("TGT1", self.pc.tlm_id_value_hash)
            self.assertIn("TGT1", self.pc.tlm_subpacket_id_value_hash)
            # Normal packet should be in main hash
            self.assertIn(repr([1]), self.pc.tlm_id_value_hash["TGT1"])
            # Subpacket should be in subpacket hash
            self.assertIn(repr([1]), self.pc.tlm_subpacket_id_value_hash["TGT1"])

    def test_to_config_exports_telemetry_packets(self):
        """Test that to_config exports telemetry packets to files"""
        with tempfile.NamedTemporaryFile(mode="w", suffix=".txt", delete=False) as tf:
            tf.write('TELEMETRY TGT1 PKT1 LITTLE_ENDIAN "Test Packet"\n')
            tf.write('  APPEND_ITEM ITEM1 16 UINT "Item 1"\n')
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")

        # Export to a temporary directory
        with tempfile.TemporaryDirectory() as output_dir:
            self.pc.to_config(output_dir)

            # Verify telemetry file was created
            tlm_file = os.path.join(output_dir, "TGT1", "cmd_tlm", "tgt1_tlm.txt")
            self.assertTrue(os.path.exists(tlm_file))

            # Verify file contains the packet definition
            with open(tlm_file) as f:
                content = f.read()
                self.assertIn("TELEMETRY", content)
                self.assertIn("TGT1", content)
                self.assertIn("PKT1", content)

    def test_to_config_exports_command_packets(self):
        """Test that to_config exports command packets to files"""
        with tempfile.NamedTemporaryFile(mode="w", suffix=".txt", delete=False) as tf:
            tf.write('COMMAND TGT1 CMD1 LITTLE_ENDIAN "Test Command"\n')
            tf.write('  APPEND_PARAMETER PARAM1 16 UINT 0 10 5 "Parameter 1"\n')
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")

        # Export to a temporary directory
        with tempfile.TemporaryDirectory() as output_dir:
            self.pc.to_config(output_dir)

            # Verify command file was created
            cmd_file = os.path.join(output_dir, "TGT1", "cmd_tlm", "tgt1_cmd.txt")
            self.assertTrue(os.path.exists(cmd_file))

            # Verify file contains the packet definition
            with open(cmd_file) as f:
                content = f.read()
                self.assertIn("COMMAND", content)
                self.assertIn("TGT1", content)
                self.assertIn("CMD1", content)

        os.unlink(tf.name)

    def test_to_config_exports_limits_groups(self):
        """Test that to_config exports limits groups"""
        with tempfile.NamedTemporaryFile(mode="w", suffix=".txt", delete=False) as tf:
            tf.write("LIMITS_GROUP GROUP1\n")
            tf.write("  LIMITS_GROUP_ITEM TGT1 PKT1 ITEM1\n")
            tf.write("LIMITS_GROUP GROUP2\n")
            tf.write("  LIMITS_GROUP_ITEM TGT2 PKT2 ITEM2\n")
            tf.write("  NESTED_LIMITS_GROUP GROUP1\n")
            tf.write("  NESTED_LIMITS_GROUP TGT2 GROUP3\n")
            tf.seek(0)
            self.pc.process_file(tf.name, "SYSTEM")
        self.pc.build_limits_group_packet("SYSTEM")

        # Export to a temporary directory
        with tempfile.TemporaryDirectory() as output_dir:
            self.pc.to_config(output_dir)
            # The generated LIMITS_GROUP packet isn't written since the limits groups recreate it
            self.assertFalse(os.path.exists(os.path.join(output_dir, "SYSTEM", "cmd_tlm", "system_tlm.txt")))

            # Verify limits groups file was created
            limits_file = os.path.join(output_dir, "SYSTEM", "cmd_tlm", "limits_groups.txt")
            self.assertTrue(os.path.exists(limits_file))

            # Verify file contains the limits groups
            with open(limits_file) as f:
                content = f.read()
                self.assertIn("LIMITS_GROUP GROUP1", content)
                self.assertIn("LIMITS_GROUP_ITEM TGT1 PKT1 ITEM1", content)
                self.assertIn("LIMITS_GROUP GROUP2", content)
                self.assertIn("LIMITS_GROUP_ITEM TGT2 PKT2 ITEM2", content)
                self.assertIn("  NESTED_LIMITS_GROUP GROUP1\n", content)
                self.assertIn("  NESTED_LIMITS_GROUP TGT2 GROUP3\n", content)

        os.unlink(tf.name)

    def test_to_config_output_parses_back_to_the_same_classes(self):
        """Test that keywords naming a class are written as a filename the parser can load"""
        with tempfile.NamedTemporaryFile(mode="w", suffix=".txt", delete=False) as tf:
            tf.write('TELEMETRY TGT1 PKT1 BIG_ENDIAN "Packet"\n')
            tf.write("  SUBPACKETIZER openc3/subpacketizers/subpacketizer.py\n")
            tf.write("  PROCESSOR WATER openc3/processors/watermark_processor.py ITEM1\n")
            tf.write("  PROCESSOR STATS openc3/processors/statistics_processor.py ITEM1 10\n")
            tf.write("  ITEM ITEM1 0 16 UINT\n")
            tf.write("    READ_CONVERSION openc3/conversions/received_count_conversion.py\n")
            tf.write("  ITEM ITEM2 16 16 UINT\n")
            tf.write("    READ_CONVERSION openc3/conversions/unix_time_conversion.py ITEM1\n")
            tf.write("  ITEM ITEM3 32 16 UINT\n")
            tf.write("    READ_CONVERSION openc3/conversions/processor_conversion.py WATER HIGH_WATER UINT 16\n")
            tf.write("    LIMITS DEFAULT 1 ENABLED 1 2 6 7\n")
            tf.write("    LIMITS_RESPONSE openc3/packets/limits_response.py\n")
            tf.write('TELEMETRY TGT1 PKT2 BIG_ENDIAN "Packet"\n')
            tf.write("  ACCESSOR openc3/accessors/json_accessor.py\n")
            tf.write("  ITEM ITEM1 0 0 UINT\n")
            tf.write("    KEY $.item1\n")
            tf.write('COMMAND TGT1 CMD1 BIG_ENDIAN "Command"\n')
            tf.write("  VALIDATOR openc3/packets/command_validator.py\n")
            tf.write('  PARAMETER PARAM1 0 32 STRING "1.2.3.4"\n')
            tf.write("    WRITE_CONVERSION openc3/conversions/ip_write_conversion.py\n")
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")

        with tempfile.TemporaryDirectory() as output_dir:
            self.pc.to_config(output_dir)
            pc = PacketConfig()
            pc.process_file(os.path.join(output_dir, "TGT1", "cmd_tlm", "tgt1_tlm.txt"), "TGT1")
            pc.process_file(os.path.join(output_dir, "TGT1", "cmd_tlm", "tgt1_cmd.txt"), "TGT1")

        def classes(packets):
            pkt1 = packets.telemetry["TGT1"]["PKT1"]
            cmd1 = packets.commands["TGT1"]["CMD1"]
            return {
                "subpacketizer": pkt1.subpacketizer.as_json(),
                "processors": [processor.as_json() for processor in pkt1.processors.values()],
                "conversions": [pkt1.get_item(name).read_conversion.as_json() for name in ["ITEM1", "ITEM2", "ITEM3"]],
                "limits_response": pkt1.get_item("ITEM3").limits.response.as_json(),
                "accessor": packets.telemetry["TGT1"]["PKT2"].accessor.__class__.__name__,
                "validator": cmd1.validator.__class__.__name__,
                "write_conversion": cmd1.get_item("PARAM1").write_conversion.as_json(),
            }

        self.assertEqual(classes(pc), classes(self.pc))

        os.unlink(tf.name)

    def test_to_config_skips_unknown_target(self):
        """Test that to_config skips UNKNOWN target"""
        # PacketConfig always creates UNKNOWN target/packets by default
        with tempfile.TemporaryDirectory() as output_dir:
            self.pc.to_config(output_dir)

            # Verify UNKNOWN directory was not created
            unknown_dir = os.path.join(output_dir, "UNKNOWN")
            self.assertFalse(os.path.exists(unknown_dir))

    def test_to_config_quotes_names_with_spaces(self):
        """Test that to_config quotes names with spaces"""
        with tempfile.NamedTemporaryFile(mode="w", suffix=".txt", delete=False) as tf:
            # Group names can't contain spaces but their members can
            tf.write("LIMITS_GROUP GROUP\n")
            tf.write('  LIMITS_GROUP_ITEM "TARGET NAME" "PACKET NAME" "ITEM NAME"\n')
            tf.write("  NESTED_LIMITS_GROUP CHILD_GROUP\n")
            tf.seek(0)
            self.pc.process_file(tf.name, "SYSTEM")

        # Export to a temporary directory
        with tempfile.TemporaryDirectory() as output_dir:
            self.pc.to_config(output_dir)

            # Verify limits groups file contains quoted names
            limits_file = os.path.join(output_dir, "SYSTEM", "cmd_tlm", "limits_groups.txt")
            with open(limits_file) as f:
                content = f.read()
                self.assertIn("  NESTED_LIMITS_GROUP CHILD_GROUP\n", content)
                self.assertIn('"TARGET NAME"', content)
                self.assertIn('"PACKET NAME"', content)
                self.assertIn('"ITEM NAME"', content)

        os.unlink(tf.name)

    def test_to_config_quotes_limits_set_names_with_spaces_or_a_leading_hash(self):
        with tempfile.NamedTemporaryFile(mode="w", suffix=".txt", delete=False) as tf:
            tf.write('TELEMETRY TGT1 PKT1 BIG_ENDIAN "Telemetry"\n')
            tf.write('  APPEND_ITEM TEMP 16 INT "Temp"\n')
            tf.write("    LIMITS DEFAULT 1 ENABLED -80 -70 60 80\n")
            tf.write('    LIMITS "Thermal vac" 1 ENABLED -50 -40 40 50\n')
            tf.write('    LIMITS "#TVAC" 1 ENABLED -30 -20 20 30\n')
            tf.write('  APPEND_ITEM MODE 8 UINT "Mode"\n')
            tf.write("    STATE ON 1 GREEN\n")
            tf.write("    STATE OFF 0 YELLOW\n")
            tf.write('    LIMITS "Thermal vac" 1 ENABLED\n')
            tf.write("      LIMITS_STATE ON RED\n")
            tf.write('    LIMITS "#TVAC" 1 ENABLED\n')
            tf.write("      LIMITS_STATE OFF RED\n")
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")

        with tempfile.TemporaryDirectory() as output_dir:
            self.pc.to_config(output_dir)
            pc = PacketConfig()
            pc.process_file(os.path.join(output_dir, "TGT1", "cmd_tlm", "tgt1_tlm.txt"), "TGT1")

        packet = pc.telemetry["TGT1"]["PKT1"]
        self.assertEqual(
            packet.get_item("TEMP").limits.values,
            {
                "DEFAULT": [-80.0, -70.0, 60.0, 80.0],
                "THERMAL VAC": [-50.0, -40.0, 40.0, 50.0],
                "#TVAC": [-30.0, -20.0, 20.0, 30.0],
            },
        )
        self.assertEqual(
            packet.get_item("MODE").limits.state_colors, {"THERMAL VAC": {"ON": "RED"}, "#TVAC": {"OFF": "RED"}}
        )

        os.unlink(tf.name)

    def test_to_config_replaces_existing_files(self):
        """Test that to_config replaces existing files"""
        with tempfile.NamedTemporaryFile(mode="w", suffix=".txt", delete=False) as tf:
            tf.write('TELEMETRY TGT1 PKT1 LITTLE_ENDIAN "Test"\n')
            tf.write('  APPEND_ITEM ITEM1 8 UINT "Item"\n')
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")

        with tempfile.TemporaryDirectory() as output_dir:
            # Create existing file with different content
            tlm_file = os.path.join(output_dir, "TGT1", "cmd_tlm", "tgt1_tlm.txt")
            os.makedirs(os.path.dirname(tlm_file), exist_ok=True)
            with open(tlm_file, "w") as f:
                f.write("OLD CONTENT\n")

            # Export should replace the file
            self.pc.to_config(output_dir)

            # Verify new content
            with open(tlm_file) as f:
                content = f.read()
                self.assertNotIn("OLD CONTENT", content)
                self.assertIn("TELEMETRY", content)

        os.unlink(tf.name)

    def test_to_config_creates_output_directory(self):
        """Test that to_config creates the output directory if it doesn't exist"""
        with tempfile.TemporaryDirectory() as base_dir:
            output_dir = os.path.join(base_dir, "new_output_dir")
            self.assertFalse(os.path.exists(output_dir))

            # Should create the directory
            self.pc.to_config(output_dir)
            self.assertTrue(os.path.exists(output_dir))

    def test_to_xtce_exports_to_xtce_format(self):
        """Test that to_xtce exports packets to XTCE format"""
        with tempfile.NamedTemporaryFile(mode="w", suffix=".txt", delete=False) as tf:
            tf.write('TELEMETRY TGT1 PKT1 LITTLE_ENDIAN "Test"\n')
            tf.write('  APPEND_ITEM ITEM1 8 UINT "Item"\n')
            tf.seek(0)
            self.pc.process_file(tf.name, "TGT1")

        with tempfile.TemporaryDirectory() as output_dir:
            self.pc.to_xtce(output_dir)

            # Verify XTCE file was created
            xtce_file = os.path.join(output_dir, "TGT1", "cmd_tlm", "tgt1.xtce")
            self.assertTrue(os.path.exists(xtce_file))

            # Verify it's valid XML
            from lxml import etree

            tree = etree.parse(xtce_file)
            root = tree.getroot()
            self.assertIsNotNone(root)

        os.unlink(tf.name)

    def test_packet_keywords_require_current_packet(self):
        """Test that packet-level keywords raise errors when used outside packet definitions"""
        keywords_to_test = [
            "HIDDEN",
            "DISABLED",
            "VIRTUAL",
            "SUBPACKET",
            "RESTRICTED",
            "ALLOW_SHORT",
            "HAZARDOUS",
            "DISABLE_MESSAGES",
            "META TEST_META",
        ]

        for keyword in keywords_to_test:
            with tempfile.NamedTemporaryFile(mode="w", suffix=".txt", delete=False) as tf:
                tf.write(f"{keyword}\n")
            with self.assertRaises(Exception) as context:
                self.pc.process_file(tf.name, "TGT1")
            self.assertIn("No current packet for", str(context.exception))
            os.unlink(tf.name)

        # Verify these keywords work correctly INSIDE a packet definition
        with tempfile.NamedTemporaryFile(mode="w", suffix=".txt", delete=False) as tf:
            tf.write('TELEMETRY TGT1 PKT1 LITTLE_ENDIAN "Test"\n')
            tf.write("  HIDDEN\n")
            tf.write("  DISABLED\n")
            tf.write("  VIRTUAL\n")
            tf.write("  SUBPACKET\n")
            tf.write("  RESTRICTED\n")
            tf.write("  ALLOW_SHORT\n")
            tf.write("  HAZARDOUS\n")
            tf.write("  DISABLE_MESSAGES\n")
            tf.write("  META TEST_META test_value\n")
        # Should not raise an error
        self.pc.process_file(tf.name, "TGT1")
        packet = self.pc.telemetry["TGT1"]["PKT1"]
        self.assertTrue(packet.hidden)
        self.assertTrue(packet.disabled)
        self.assertTrue(packet.virtual)
        self.assertTrue(packet.subpacket)
        self.assertTrue(packet.restricted)
        self.assertTrue(packet.short_buffer_allowed)
        self.assertTrue(packet.hazardous)
        self.assertTrue(packet.messages_disabled)
        self.assertEqual(packet.meta["TEST_META"], ["test_value"])
        os.unlink(tf.name)
