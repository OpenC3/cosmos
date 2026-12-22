# Copyright 2026 OpenC3, Inc.
# All Rights Reserved.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
# See LICENSE.md for more details.

# This file may also be used under the terms of a commercial license
# if purchased from OpenC3, Inc.

import tempfile
import unittest
from unittest.mock import *

from openc3.packets.commands import Commands
from openc3.packets.packet_config import PacketConfig
from openc3.system.target import Target
from test.test_helper import *


class TestCommands(unittest.TestCase):
    def setUp(self):
        mock_redis(self)
        setup_system()

        tf = tempfile.NamedTemporaryFile(mode="w")
        tf.write("# This is a comment\n")
        tf.write("#\n")
        tf.write('COMMAND tgt1 pkt1 LITTLE_ENDIAN "TGT1 PKT1 Description"\n')
        tf.write('  APPEND_ID_PARAMETER item1 8 UINT 1 1 1 "Item1"\n')
        tf.write('  APPEND_PARAMETER item2 8 UINT 0 200 2 "Item2"\n')
        tf.write('  APPEND_PARAMETER item3 8 UINT 0 200 3 "Item3"\n')
        tf.write('  APPEND_PARAMETER item4 8 UINT 0 200 4 "Item4"\n')
        tf.write('COMMAND tgt1 pkt2 LITTLE_ENDIAN "TGT1 PKT2 Description"\n')
        tf.write('  APPEND_ID_PARAMETER item1 8 UINT 2 2 2 "Item1"\n')
        tf.write('  APPEND_PARAMETER item2 8 UINT 0 255 2 "Item2"\n')
        tf.write('    STATE BAD1 0 HAZARDOUS "Hazardous"\n')
        tf.write("    STATE BAD2 1 HAZARDOUS\n")
        tf.write("    STATE GOOD 2 DISABLE_MESSAGES\n")
        tf.write('  APPEND_PARAMETER item3 32 FLOAT 0 1 0 "Item3"\n')
        tf.write("    STATE S1 0.0\n")
        tf.write("    STATE S2 0.25\n")
        tf.write("    STATE S3 0.5\n")
        tf.write("    STATE S4 0.75\n")
        tf.write("    STATE S5 1.0\n")
        tf.write('  APPEND_PARAMETER item4 40 STRING "HELLO"\n')
        tf.write("    STATE HI HELLO\n")
        tf.write("    STATE WO WORLD\n")
        tf.write("    STATE JA JASON\n")
        tf.write('COMMAND tgt2 pkt3 LITTLE_ENDIAN "TGT2 PKT3 Description"\n')
        tf.write('  HAZARDOUS "Hazardous"\n')
        tf.write('  APPEND_ID_PARAMETER item1 8 UINT 3 3 3 "Item1"\n')
        tf.write('  APPEND_PARAMETER item2 8 UINT 0 255 2 "Item2"\n')
        tf.write("    REQUIRED\n")
        tf.write('COMMAND tgt2 pkt4 LITTLE_ENDIAN "TGT2 PKT4 Description"\n')
        tf.write('  APPEND_ID_PARAMETER item1 8 UINT 4 4 4 "Item1"\n')
        tf.write('  APPEND_PARAMETER item2 2056 STRING "Item2"\n')
        tf.write("    OVERFLOW TRUNCATE\n")
        tf.write('COMMAND tgt2 pkt5 LITTLE_ENDIAN "TGT2 PKT5 Description"\n')
        tf.write('  APPEND_ID_PARAMETER item1 8 UINT 5 5 5 "Item1"\n')
        tf.write('  APPEND_PARAMETER item2 8 UINT 0 100 0 "Item2"\n')
        tf.write("    POLY_WRITE_CONVERSION 0 2\n")
        tf.write('COMMAND tgt2 pkt6 BIG_ENDIAN "TGT2 PKT6 Description"\n')
        tf.write('  APPEND_ID_PARAMETER item1 16 UINT 6 6 6 "Item1"\n')
        tf.write('  APPEND_PARAMETER item2 16 UINT MIN MAX 0 "Item2" LITTLE_ENDIAN\n')
        tf.write('  APPEND_PARAMETER item3 16 UINT MIN MAX 0 "Item3"\n')
        tf.write('COMMAND tgt2 pkt7 BIG_ENDIAN "TGT2 PKT7 Description"\n')
        tf.write('  APPEND_ID_PARAMETER item1 16 UINT 6 6 6 "Item1"\n')
        tf.write('  APPEND_PARAMETER item2 16 UINT MIN MAX 0 "Item2" LITTLE_ENDIAN\n')
        tf.write('  APPEND_PARAMETER item3 16 UINT MIN MAX 0 "Item3"\n')
        tf.write("    OBFUSCATE\n")
        tf.write('COMMAND tgt2 JSONSTRUCT BIG_ENDIAN "JSON Structure"\n')
        tf.write("  VIRTUAL\n")
        tf.write("  ACCESSOR JsonAccessor\n")
        tf.write(
            '  TEMPLATE \'{"id_item":1, "item1":101, "more": { "item2":12, "item3":3.14, "item4":"Example", "item5":[4, 3, 2, 1] } }\'\n'
        )
        tf.write('  APPEND_PARAMETER ITEM0 32 INT 1 1 1 "Int Item"\n')
        tf.write("    KEY $.id_item\n")
        tf.write('  APPEND_PARAMETER ITEM1 16 UINT MIN MAX 101 "Int Item 2"\n')
        tf.write("    KEY $.item1\n")
        tf.write("    UNITS CELSIUS C\n")
        tf.write('  APPEND_PARAMETER ITEM2 16 UINT MIN MAX 12 "Int Item 3"\n')
        tf.write("    KEY $.more.item2\n")
        tf.write('    FORMAT_STRING "0x%X"\n')
        tf.write('  APPEND_PARAMETER ITEM3 64 FLOAT MIN MAX 3.14 "Float Item"\n')
        tf.write("    KEY $.more.item3\n")
        tf.write('  APPEND_PARAMETER ITEM4 128 STRING "Example" "String Item"\n')
        tf.write("    KEY $.more.item4\n")
        tf.write('  APPEND_ARRAY_PARAMETER ITEM5 8 UINT 0 "Array Item"\n')
        tf.write("    KEY $.more.item5\n")
        tf.write('COMMAND tgt2 CBORSTRUCT BIG_ENDIAN "CBOR Structure"\n')
        tf.write("  VIRTUAL\n")
        tf.write("  ACCESSOR CborAccessor\n")
        tf.write(
            "  TEMPLATE_BASE64 o2dpZF9pdGVtAmVpdGVtMRhlZG1vcmWkZWl0ZW0yDGVpdGVtM/tACR64UeuFH2VpdGVtNGdFeGFtcGxlZWl0ZW01hAQDAgE=\n"
        )
        tf.write('  APPEND_PARAMETER ITEM0 32 INT 2 2 2 "Int Item"\n')
        tf.write("    KEY $.id_item\n")
        tf.write('  APPEND_PARAMETER ITEM1 16 UINT MIN MAX 101 "Int Item 2"\n')
        tf.write("    KEY $.item1\n")
        tf.write("    UNITS CELSIUS C\n")
        tf.write('  APPEND_PARAMETER ITEM2 16 UINT MIN MAX 12 "Int Item 3"\n')
        tf.write("    KEY $.more.item2\n")
        tf.write('    FORMAT_STRING "0x%X"\n')
        tf.write('  APPEND_PARAMETER ITEM3 64 FLOAT MIN MAX 3.14 "Float Item"\n')
        tf.write("    KEY $.more.item3\n")
        tf.write('  APPEND_PARAMETER ITEM4 128 STRING "Example" "String Item"\n')
        tf.write("    KEY $.more.item4\n")
        tf.write('  APPEND_ARRAY_PARAMETER ITEM5 8 UINT 0 "Array Item"\n')
        tf.write("    KEY $.more.item5\n")
        tf.write('COMMAND tgt2 HYBRIDCMD BIG_ENDIAN "Hybrid Accessor Command"\n')
        tf.write("  APPEND_ID_PARAMETER ID 32 UINT MIN MAX 0\n")
        tf.write("  APPEND_PARAMETER JSON_LENGTH 32 UINT MIN MAX 0\n")
        tf.write("    HIDDEN\n")
        tf.write("  APPEND_STRUCTURE JSON 0 CMD tgt2 JSONSTRUCT\n")
        tf.write("    VARIABLE_BIT_SIZE JSON_LENGTH\n")
        tf.write("  APPEND_PARAMETER CBOR_LENGTH 32 UINT MIN MAX 0\n")
        tf.write("    HIDDEN\n")
        tf.write("  APPEND_STRUCTURE CBOR 0 CMD tgt2 CBORSTRUCT\n")
        tf.write("    VARIABLE_BIT_SIZE CBOR_LENGTH\n")
        tf.seek(0)

        pc = PacketConfig()
        pc.process_file(tf.name, "SYSTEM")
        System.targets["TGT1"] = Target("TGT1", os.getcwd())
        self.cmd = Commands(pc, System)
        tf.close()

    def test_target_names_returns_an_empty_array_if_no_targets(self):
        self.assertEqual(len(Commands(PacketConfig(), System).warnings()), 0)
        self.assertEqual(Commands(PacketConfig(), System).target_names(), [])

    def test_target_names_returns_all_target_names(self):
        self.assertEqual(self.cmd.target_names(), ["TGT1", "TGT2"])

    def test_packets_complains_about_non_existant_targets(self):
        with self.assertRaisesRegex(RuntimeError, r"Command target 'TGTX' does not exist \(packets lookup\)"):
            self.cmd.packets("tgtX")

    def test_packets_returns_all_packets_target_tgt1(self):
        pkts = self.cmd.packets("TGT1")
        self.assertEqual(len(pkts), 2)
        self.assertIn("PKT1", pkts.keys())
        self.assertIn("PKT2", pkts.keys())

    def test_packets_returns_all_packets_target_tgt2(self):
        pkts = self.cmd.packets("TGT2")
        self.assertEqual(len(pkts), 8)
        self.assertIn("PKT3", pkts.keys())
        self.assertIn("PKT4", pkts.keys())
        self.assertIn("PKT5", pkts.keys())
        self.assertIn("PKT6", pkts.keys())
        self.assertIn("PKT7", pkts.keys())
        self.assertIn("JSONSTRUCT", pkts.keys())
        self.assertIn("CBORSTRUCT", pkts.keys())
        self.assertIn("HYBRIDCMD", pkts.keys())

    def test_params_complains_about_non_existant_targets(self):
        with self.assertRaisesRegex(RuntimeError, r"Command target 'TGTX' does not exist \(packets lookup\)"):
            self.cmd.params("TGTX", "PKT1")

    def test_params_complains_about_non_existant_packets(self):
        with self.assertRaisesRegex(RuntimeError, r"Command packet 'TGT1 PKTX' does not exist \(packet lookup\)"):
            self.cmd.params("TGT1", "PKTX")

    def test_params_returns_all_items_from_packet_tgt1_pkt1(self):
        items = self.cmd.params("TGT1", "PKT1")
        self.assertEqual(len(items), 9)
        # These are the reserved items that are auto-added to packets.
        # Note: TIMESTAMP and RX_TIMESTAMP are in RESERVED_ITEM_NAMES but
        # are not auto-added - they're just reserved to prevent user collision.
        auto_added_items = [
            "PACKET_TIMESECONDS",
            "PACKET_TIMEFORMATTED",
            "RECEIVED_TIMESECONDS",
            "RECEIVED_TIMEFORMATTED",
            "RECEIVED_COUNT",
        ]
        for reserved in auto_added_items:
            self.assertIn(reserved, [item.name for item in items])
        self.assertEqual(items[5].name, "ITEM1")
        self.assertEqual(items[6].name, "ITEM2")
        self.assertEqual(items[7].name, "ITEM3")
        self.assertEqual(items[8].name, "ITEM4")

    def test_packet_complains_about_non_existant_targets(self):
        with self.assertRaisesRegex(RuntimeError, r"Command target 'TGTX' does not exist \(packets lookup\)"):
            self.cmd.packet("tgtX", "pkt1")

    def test_packet_complains_about_non_existant_packets(self):
        with self.assertRaisesRegex(RuntimeError, r"Command packet 'TGT1 PKTX' does not exist \(packet lookup\)"):
            self.cmd.packet("TGT1", "PKTX")

    def test_packet_returns_the_specified_packet(self):
        pkt = self.cmd.packet("TGT1", "PKT1")
        self.assertEqual(pkt.target_name, "TGT1")
        self.assertEqual(pkt.packet_name, "PKT1")

    def test_identify_return_None_with_a_None_buffer(self):
        self.assertIsNone(self.cmd.identify(None))

    def test_identify_only_checks_the_targets_given(self):
        buffer = b"\x01\x02\x03\x04"
        pkt = self.cmd.identify(buffer, ["TGT1"])
        self.assertEqual(pkt.read("item1"), 1)
        self.assertEqual(pkt.read("item2"), 2)
        self.assertEqual(pkt.read("item3"), 3)
        self.assertEqual(pkt.read("item4"), 4)

    def test_identify_works_in_unique_id_mode_or_not(self):
        System.targets["TGT1"] = Target("TGT1", os.getcwd())
        target = System.targets["TGT1"]
        target.cmd_unique_id_mode = False
        buffer = b"\x01\x02\x03\x04"
        pkt = self.cmd.identify(buffer, ["TGT1"])
        self.assertEqual(pkt.read("item1"), 1)
        self.assertEqual(pkt.read("item2"), 2)
        self.assertEqual(pkt.read("item3"), 3)
        self.assertEqual(pkt.read("item4"), 4)
        target.cmd_unique_id_mode = True
        buffer = b"\x01\x02\x01\x02"
        pkt = self.cmd.identify(buffer, ["TGT1"])
        self.assertEqual(pkt.read("item1"), 1)
        self.assertEqual(pkt.read("item2"), 2)
        self.assertEqual(pkt.read("item3"), 1)
        self.assertEqual(pkt.read("item4"), 2)
        target.cmd_unique_id_mode = False

    def test_identify_returns_None_with_unknown_targets_given(self):
        buffer = b"\x01\x02\x03\x04"
        self.assertIsNone(self.cmd.identify(buffer, ["TGTX"]))

    def test_identify_logs_an_invalid_sized_buffer1(self):
        for stdout in capture_io():
            buffer = b"\x01\x02\x03"
            pkt = self.cmd.identify(buffer)
            self.assertEqual(pkt.read("item1"), 1)
            self.assertEqual(pkt.read("item2"), 2)
            self.assertEqual(pkt.read("item3"), 3)
            self.assertIsNone(pkt.read("item4"))
            self.assertIn(
                "TGT1 PKT1 buffer (<class 'bytes'>) received with actual packet length of 3 but defined length of 4",
                stdout.getvalue(),
            )

    def test_identify_logs_an_invalid_sized_buffer2(self):
        for stdout in capture_io():
            buffer = b"\x01\x02\x03\x04\x05"
            pkt = self.cmd.identify(buffer)
            self.assertEqual(pkt.read("item1"), 1)
            self.assertEqual(pkt.read("item2"), 2)
            self.assertEqual(pkt.read("item3"), 3)
            self.assertEqual(pkt.read("item4"), 4)
            self.assertIn(
                "TGT1 PKT1 buffer (<class 'bytes'>) received with actual packet length of 5 but defined length of 4",
                stdout.getvalue(),
            )

    def test_identifies_tgt1_pkt1_but_not_affect_the_latest_data_table(self):
        buffer = b"\x01\x02\x03\x04"
        pkt = self.cmd.identify(buffer)
        self.assertEqual(pkt.read("item1"), 1)
        self.assertEqual(pkt.read("item2"), 2)
        self.assertEqual(pkt.read("item3"), 3)
        self.assertEqual(pkt.read("item4"), 4)

        # Now request the packet from the latest data table
        pkt = self.cmd.packet("TGT1", "PKT1")
        self.assertEqual(pkt.read("item1"), 0)
        self.assertEqual(pkt.read("item2"), 0)
        self.assertEqual(pkt.read("item3"), 0)
        self.assertEqual(pkt.read("item4"), 0)

    def test_identifies_tgt1_pkt2(self):
        buffer = b"\x02\x02"
        pkt = self.cmd.identify(buffer)
        self.assertEqual(pkt.read("item1"), 2)
        self.assertEqual(pkt.read("item2"), "GOOD")

    def test_identifies_tgt2_pkt1(self):
        buffer = b"\x03\x02"
        pkt = self.cmd.identify(buffer)
        self.assertEqual(pkt.read("item1"), 3)
        self.assertEqual(pkt.read("item2"), 2)

    def test_build_cmd_complains_about_non_existant_targets(self):
        for range_checking in [True, False]:
            for raw in [True, False]:
                with self.assertRaisesRegex(RuntimeError, r"Command target 'TGTX' does not exist \(build_cmd\)"):
                    self.cmd.build_cmd("tgtX", "pkt1", {}, range_checking, raw)

    def test_build_cmd_complains_about_non_existant_packets(self):
        for range_checking in [True, False]:
            for raw in [True, False]:
                with self.assertRaisesRegex(RuntimeError, r"Command packet 'TGT1 PKTX' does not exist \(build_cmd\)"):
                    self.cmd.build_cmd("tgt1", "pktX", {}, range_checking, raw)

    def test_build_cmd_complains_about_non_existant_items(self):
        for range_checking in [True, False]:
            for raw in [True, False]:
                with self.assertRaisesRegex(RuntimeError, r"Item 'TGT1 PKT1 ITEMX' does not exist \(Packet\)"):
                    self.cmd.build_cmd("tgt1", "pkt1", {"itemX": 1}, range_checking, raw)

    def test_build_cmd_complains_about_missing_required_parameters(self):
        for range_checking in [True, False]:
            for raw in [True, False]:
                with self.assertRaisesRegex(
                    ValueError,
                    "Required command parameter 'TGT2 PKT3 ITEM2' not given",
                ):
                    self.cmd.build_cmd("tgt2", "pkt3", {}, range_checking, raw)

    def test_creates_a_command_packet_with_mixed_endianness(self):
        for range_checking in [True, False]:
            for raw in [True, False]:
                items = {"ITEM2": 0xABCD, "ITEM3": 0x6789}
                cmd = self.cmd.build_cmd("TGT2", "PKT6", items, range_checking, raw)
                self.assertEqual(cmd.read("item1"), 6)
                self.assertEqual(cmd.read("item2"), 0xABCD)
                self.assertEqual(cmd.read("item3"), 0x6789)
                self.assertEqual(cmd.buffer, b"\x00\x06\xcd\xab\x67\x89")

    def test_build_cmd_resets_the_buffer_size(self):
        for range_checking in [True, False]:
            for raw in [True, False]:
                packet = self.cmd.packet("TGT1", "PKT1")
                packet.buffer = b"\x00" * (packet.defined_length + 1)
                self.assertEqual(len(packet.buffer), 5)
                items = {"ITEM2": 10}
                cmd = self.cmd.build_cmd("TGT1", "PKT1", items, range_checking, raw)
                self.assertEqual(cmd.read("ITEM2"), 10)
                self.assertEqual(len(cmd.buffer), 4)

    def test_build_cmd_creates_a_populated_command_packet_with_default_values(self):
        for range_checking in [True, False]:
            for raw in [True, False]:
                cmd = self.cmd.build_cmd("TGT1", "PKT1", {}, range_checking, raw)
                self.assertEqual(cmd.read("item1"), 1)
                self.assertEqual(cmd.read("item2"), 2)
                self.assertEqual(cmd.read("item3"), 3)
                self.assertEqual(cmd.read("item4"), 4)
        cmd = self.cmd.build_cmd("TGT2", "HYBRIDCMD")
        self.assertEqual(cmd.read("JSON_LENGTH"), 106)
        self.assertEqual(cmd.read("CBOR_LENGTH"), 71)
        self.assertEqual(cmd.read("JSON.ITEM0"), 1)
        self.assertEqual(cmd.read("CBOR.ITEM0"), 2)

    def test_build_cmd_creates_a_command_packet_with_override_item_values(self):
        for range_checking in [True, False]:
            for raw in [True, False]:
                items = {"ITEM2": 10, "ITEM4": 11}
                cmd = self.cmd.build_cmd("TGT1", "PKT1", items, range_checking, raw)
                self.assertEqual(cmd.read("item1"), 1)
                self.assertEqual(cmd.read("item2"), 10)
                self.assertEqual(cmd.read("item3"), 3)
                self.assertEqual(cmd.read("item4"), 11)

    def test_build_cmd_creates_a_command_packet_with_override_item_value_states(self):
        for range_checking in [True, False]:
            for raw in [True, False]:
                if raw:
                    items = {"ITEM2": 2, "ITEM3": 0.5, "ITEM4": "WORLD"}
                else:
                    # Converted (not raw) can take either states or values
                    items = {"ITEM2": 2, "ITEM3": "S3", "ITEM4": "WO"}
                cmd = self.cmd.build_cmd("TGT1", "PKT2", items, range_checking, raw)
                self.assertEqual(cmd.read("item1"), 2)
                self.assertEqual(cmd.read("item2"), "GOOD")
                self.assertEqual(cmd.read("ITEM2", "RAW"), 2)
                self.assertEqual(cmd.read("item3"), "S3")
                self.assertEqual(cmd.read("ITEM3", "RAW"), 0.5)
                self.assertEqual(cmd.read("item4"), "WO")
                self.assertEqual(cmd.read("ITEM4", "RAW"), "WORLD")

    def test_build_cmd_complains_about_out_of_range_item_values(self):
        for raw in [True, False]:
            with self.assertRaisesRegex(
                ValueError,
                "Command parameter 'TGT1 PKT1 ITEM2' = 255 not in valid range of 0 to 200",
            ):
                self.cmd.build_cmd("tgt1", "pkt1", {"item2": 255}, True, raw)

    def test_build_cmd_complains_about_out_of_range_item_states(self):
        for raw in [True, False]:
            items = {"ITEM2": 3, "ITEM3": 0.0, "ITEM4": "WORLD"}
            if raw:
                with self.assertRaisesRegex(
                    ValueError,
                    "Command parameter 'TGT1 PKT2 ITEM2' = 3 not one of 0, 1, 2",
                ):
                    self.cmd.build_cmd("tgt1", "pkt2", items, True, raw)
            else:
                with self.assertRaisesRegex(
                    ValueError,
                    "Command parameter 'TGT1 PKT2 ITEM2' = 3 not one of BAD1, BAD2, GOOD",
                ):
                    self.cmd.build_cmd("tgt1", "pkt2", items, True, raw)

            items = {"ITEM2": 0, "ITEM3": 2.0, "ITEM4": "WORLD"}
            if raw:
                with self.assertRaisesRegex(
                    ValueError,
                    "Command parameter 'TGT1 PKT2 ITEM3' = 2.0 not one of 0.0, 0.25, 0.5, 0.75, 1.0",
                ):
                    self.cmd.build_cmd("tgt1", "pkt2", items, True, raw)
            else:
                with self.assertRaisesRegex(
                    ValueError,
                    "Command parameter 'TGT1 PKT2 ITEM3' = 2.0 not one of S1, S2, S3, S4, S5",
                ):
                    self.cmd.build_cmd("tgt1", "pkt2", items, True, raw)

            items = {"ITEM2": 0, "ITEM3": 0.0, "ITEM4": "TESTY"}
            if raw:
                with self.assertRaisesRegex(
                    ValueError,
                    "Command parameter 'TGT1 PKT2 ITEM4' = TESTY not one of HELLO, WORLD, JASON",
                ):
                    self.cmd.build_cmd("tgt1", "pkt2", items, True, raw)
            else:
                with self.assertRaisesRegex(
                    ValueError,
                    "Command parameter 'TGT1 PKT2 ITEM4' = TESTY not one of HI, WO, JA",
                ):
                    self.cmd.build_cmd("tgt1", "pkt2", items, True, raw)

    def test_build_cmd_does_not_match_a_none_value_to_a_state_named_none(self):
        # Ruby's nil.to_s.upcase is "" which never matches a state, but str(None).upper() is "NONE"
        self.cmd.packet("TGT1", "PKT2").get_item("ITEM2").states["NONE"] = 2
        for raw in [True, False]:
            items = {"ITEM2": None, "ITEM3": 0.0, "ITEM4": "WORLD"}
            with self.assertRaisesRegex(ValueError, "Command parameter 'TGT1 PKT2 ITEM2' = None not one of"):
                self.cmd.build_cmd("tgt1", "pkt2", items, True, raw)

    def test_build_cmd_ignores_about_out_of_range_item_values(self):
        for raw in [True, False]:
            cmd = self.cmd.build_cmd("tgt1", "pkt1", {"item2": 255}, False, raw)
            self.assertEqual(cmd.read("item1"), 1)
            self.assertEqual(cmd.read("item2"), 255)
            self.assertEqual(cmd.read("item3"), 3)
            self.assertEqual(cmd.read("item4"), 4)

    def test_build_cmd_ignores_out_of_range_item_states(self):
        for raw in [True, False]:
            items = {"ITEM2": 3, "ITEM3": 0.0, "ITEM4": "WORLD"}
            cmd = self.cmd.build_cmd("tgt1", "pkt2", items, False, raw)
            self.assertEqual(cmd.read("item2", "RAW"), 3)
            self.assertEqual(cmd.read("item3", "RAW"), 0.0)
            self.assertEqual(cmd.read("item4", "RAW"), "WORLD")

            items = {"ITEM2": 0, "ITEM3": 2.0, "ITEM4": "WORLD"}
            cmd = self.cmd.build_cmd("tgt1", "pkt2", items, False, raw)
            self.assertEqual(cmd.read("item2", "RAW"), 0)
            self.assertEqual(cmd.read("item3", "RAW"), 2.0)
            self.assertEqual(cmd.read("item4", "RAW"), "WORLD")

            items = {"ITEM2": 0, "ITEM3": 0.0, "ITEM4": "TESTY"}
            cmd = self.cmd.build_cmd("tgt1", "pkt2", items, False, raw)
            self.assertEqual(cmd.read("item2", "RAW"), 0)
            self.assertEqual(cmd.read("item3", "RAW"), 0.0)
            self.assertEqual(cmd.read("item4", "RAW"), "TESTY")

    def test_build_cmd_supports_building_raw_commands(self):
        items = {"ITEM2": 10}
        cmd = self.cmd.build_cmd("TGT2", "PKT5", items, False, False)
        self.assertEqual(cmd.raw, False)
        self.assertEqual(cmd.read("ITEM2"), 20)
        items = {"ITEM2": 10}
        cmd = self.cmd.build_cmd("TGT1", "PKT1", items, False, True)
        self.assertEqual(cmd.raw, True)
        self.assertEqual(cmd.read("ITEM2"), 10)

    def test_format_creates_a_string_representation_of_a_command(self):
        pkt = self.cmd.packet("TGT1", "PKT1")
        self.assertEqual(
            self.cmd.format(pkt),
            'cmd("TGT1 PKT1 with ITEM1 0, ITEM2 0, ITEM3 0, ITEM4 0")',
        )

        pkt = self.cmd.packet("TGT2", "PKT4")
        pkt.write("ITEM2", "HELLO WORLD")
        self.assertEqual(self.cmd.format(pkt), "cmd(\"TGT2 PKT4 with ITEM1 0, ITEM2 'HELLO WORLD'\")")

        pkt = self.cmd.packet("TGT2", "PKT4")
        pkt.write("ITEM2", "HELLO WORLD")
        pkt.raw = True
        self.assertEqual(
            self.cmd.format(pkt),
            "cmd_raw(\"TGT2 PKT4 with ITEM1 0, ITEM2 'HELLO WORLD'\")",
        )

        # If the string is too big it should truncate it
        string = ""
        for _i in range(0, 256):
            string += "A"
        pkt.write("ITEM2", string)
        pkt.raw = False
        result = self.cmd.format(pkt)
        self.assertIn("cmd(\"TGT2 PKT4 with ITEM1 0, ITEM2 'AAAAAAAAAAA", result)
        self.assertIn("AAAAAAAAAAA...", result)

    def test_format_ignores_parameters(self):
        pkt = self.cmd.packet("TGT1", "PKT1")
        self.assertEqual(
            self.cmd.format(pkt, ["ITEM3", "ITEM4"]),
            'cmd("TGT1 PKT1 with ITEM1 0, ITEM2 0")',
        )

    def test_cmd_hazardous_complains_about_non_existant_targets(self):
        with self.assertRaisesRegex(RuntimeError, r"Command target 'TGTX' does not exist \(build_cmd\)"):
            self.cmd.cmd_hazardous("tgtX", "pkt1")

    def test_cmd_hazardous_complains_about_non_existant_packets(self):
        with self.assertRaisesRegex(RuntimeError, r"Command packet 'TGT1 PKTX' does not exist \(build_cmd\)"):
            self.cmd.cmd_hazardous("tgt1", "pktX")

    def test_cmd_hazardous_complains_about_non_existant_items(self):
        with self.assertRaisesRegex(RuntimeError, "Item 'TGT1 PKT1 ITEMX' does not exist"):
            self.cmd.cmd_hazardous("tgt1", "pkt1", {"itemX": 1})

    def test_cmd_hazardous_returns_true_if_the_command_overall_is_hazardous(self):
        hazardous, description = self.cmd.cmd_hazardous("TGT1", "PKT1")
        self.assertFalse(hazardous)
        self.assertIsNone(description)
        hazardous, description = self.cmd.cmd_hazardous("tgt2", "pkt3")
        self.assertTrue(hazardous)
        self.assertEqual(description, "Hazardous")

    def test_cmd_hazardous_returns_true_if_a_command_parameter_is_hazardous(self):
        hazardous, description = self.cmd.cmd_hazardous("TGT1", "PKT2", {"ITEM2": 0})
        self.assertTrue(hazardous)
        self.assertEqual(description, "Hazardous")
        hazardous, description = self.cmd.cmd_hazardous("TGT1", "PKT2", {"ITEM2": 1})
        self.assertTrue(hazardous)
        self.assertEqual(description, "")
        hazardous, description = self.cmd.cmd_hazardous("TGT1", "PKT2", {"ITEM2": 2})
        self.assertFalse(hazardous)
        self.assertIsNone(description)

    def test_returns_all_packets(self):
        self.assertEqual(list(self.cmd.all().keys()), ["UNKNOWN", "TGT1", "TGT2"])

    def test_handles_obfuscated_items(self):
        pkt = self.cmd.packet("TGT2", "PKT7")
        self.assertEqual(
            self.cmd.format(pkt, []),
            'cmd("TGT2 PKT7 with ITEM1 0, ITEM2 0, ITEM3 *****")',
        )

    def test_identify_with_subpackets_false_excludes_subpackets(self):
        # Create config with normal command and subpacket
        import tempfile

        tf = tempfile.NamedTemporaryFile(mode="w", suffix=".txt", delete=False)
        tf.write("COMMAND TGT1 PKT1 BIG_ENDIAN\n")
        tf.write("  APPEND_ID_PARAMETER ITEM1 8 UINT 1 1 1\n")
        tf.write("COMMAND TGT1 SUB1 BIG_ENDIAN\n")
        tf.write("  SUBPACKET\n")
        tf.write("  APPEND_ID_PARAMETER ITEM1 8 UINT 10 10 10\n")
        tf.seek(0)
        pc = PacketConfig()
        pc.process_file(tf.name, "TGT1")
        tf.close()

        # Create commands with this config
        from openc3.packets.commands import Commands
        from openc3.system.system import System

        cmd = Commands(pc, System)

        # Packet with ID 1 should identify as PKT1, not SUB1
        packet_data = b"\x01"
        identified = cmd.identify(packet_data, ["TGT1"], subpackets=False)
        self.assertIsNotNone(identified)
        self.assertEqual(identified.packet_name, "PKT1")

    def test_identify_with_subpackets_true_only_identifies_subpackets(self):
        # Create config with normal command and subpacket
        import tempfile

        tf = tempfile.NamedTemporaryFile(mode="w", suffix=".txt", delete=False)
        tf.write("COMMAND TGT1 PKT1 BIG_ENDIAN\n")
        tf.write("  APPEND_ID_PARAMETER ITEM1 8 UINT 1 1 1\n")
        tf.write("COMMAND TGT1 SUB1 BIG_ENDIAN\n")
        tf.write("  SUBPACKET\n")
        tf.write("  APPEND_ID_PARAMETER ITEM1 8 UINT 10 10 10\n")
        tf.seek(0)
        pc = PacketConfig()
        pc.process_file(tf.name, "TGT1")
        tf.close()

        # Create commands with this config
        from openc3.packets.commands import Commands
        from openc3.system.system import System

        cmd = Commands(pc, System)

        # Packet with ID 10 should identify as SUB1
        packet_data = b"\x0a"
        identified = cmd.identify(packet_data, ["TGT1"], subpackets=True)
        self.assertIsNotNone(identified)
        self.assertEqual(identified.packet_name, "SUB1")

        # Packet with ID 1 should NOT be identified when looking for subpackets
        packet_data = b"\x01"
        identified = cmd.identify(packet_data, ["TGT1"], subpackets=True)
        self.assertIsNone(identified)

    def test_cmd_unique_id_mode_returns_mode_for_target(self):
        import tempfile

        tf = tempfile.NamedTemporaryFile(mode="w", suffix=".txt", delete=False)
        # Two packets with same ID but different layouts triggers unique_id_mode
        tf.write("COMMAND TGT1 PKT1 BIG_ENDIAN\n")
        tf.write("  APPEND_ID_PARAMETER ITEM1 8 UINT 1 1 1\n")
        tf.write("COMMAND TGT1 PKT2 BIG_ENDIAN\n")
        tf.write("  APPEND_ID_PARAMETER ITEM1 16 UINT 1 1 1\n")
        tf.seek(0)
        pc = PacketConfig()
        pc.process_file(tf.name, "TGT1")
        tf.close()

        from openc3.packets.commands import Commands
        from openc3.system.system import System

        cmd = Commands(pc, System)
        self.assertTrue(cmd.cmd_unique_id_mode("TGT1"))

    def test_cmd_subpacket_unique_id_mode_returns_mode_for_target(self):
        import tempfile

        tf = tempfile.NamedTemporaryFile(mode="w", suffix=".txt", delete=False)
        # Two subpackets with same ID but different layouts triggers subpacket unique_id_mode
        tf.write("COMMAND TGT1 SUB1 BIG_ENDIAN\n")
        tf.write("  SUBPACKET\n")
        tf.write("  APPEND_ID_PARAMETER ITEM1 8 UINT 1 1 1\n")
        tf.write("COMMAND TGT1 SUB2 BIG_ENDIAN\n")
        tf.write("  SUBPACKET\n")
        tf.write("  APPEND_ID_PARAMETER ITEM1 16 UINT 1 1 1\n")
        tf.seek(0)
        pc = PacketConfig()
        pc.process_file(tf.name, "TGT1")
        tf.close()

        from openc3.packets.commands import Commands
        from openc3.system.system import System

        cmd = Commands(pc, System)
        self.assertTrue(cmd.cmd_subpacket_unique_id_mode("TGT1"))

    def test_build_cmd_skips_auto_managed_length_fields_for_variable_bit_size_arrays(
        self,
    ):
        """
        Test that build_cmd skips writing length fields that are auto-managed by
        variable_bit_size arrays. This prevents the bug where writing the length
        field before the array causes adjustment=0, leading to incorrect bit_offsets.

        Without the fix, passing both ARRAY1_LENGTH and ARRAY1 to build_cmd would:
        1. Write ARRAY1_LENGTH = 3 to the buffer
        2. Write ARRAY1 = [1,2,3], which reads ARRAY1_LENGTH=3, calculates adjustment=0
        3. ARRAY2_LENGTH's bit_offset doesn't get adjusted, causing errors

        With the fix, the explicit ARRAY1_LENGTH value is ignored and set by the
        array write, ensuring proper bit_offset adjustment.
        """
        import tempfile

        tf = tempfile.NamedTemporaryFile(mode="w", suffix=".txt", delete=False)
        tf.write("COMMAND TGT1 VARARRAYS BIG_ENDIAN\n")
        tf.write("  APPEND_PARAMETER ARRAY1_LENGTH 32 UINT 0 100 0\n")
        tf.write("  APPEND_ARRAY_PARAMETER ARRAY1 8 UINT 0\n")
        tf.write("    VARIABLE_BIT_SIZE ARRAY1_LENGTH 8 0\n")
        tf.write("  APPEND_PARAMETER ARRAY2_LENGTH 32 UINT 0 100 0\n")
        tf.write("  APPEND_ARRAY_PARAMETER ARRAY2 8 UINT 0\n")
        tf.write("    VARIABLE_BIT_SIZE ARRAY2_LENGTH 8 0\n")
        tf.seek(0)
        pc = PacketConfig()
        pc.process_file(tf.name, "TGT1")
        tf.close()

        from openc3.packets.commands import Commands
        from openc3.system.system import System

        cmd = Commands(pc, System)

        # Build command with explicit length values AND array data
        # The length values should be IGNORED and derived from the array data
        items = {
            "ARRAY1_LENGTH": 99,  # This should be ignored, actual length is 3
            "ARRAY1": [0x01, 0x02, 0x03],
            "ARRAY2_LENGTH": 88,  # This should be ignored, actual length is 2
            "ARRAY2": [0xAA, 0xBB],
        }
        command = cmd.build_cmd("TGT1", "VARARRAYS", items, False, False)

        # Verify the lengths were derived from array data, not explicit values
        self.assertEqual(command.read("ARRAY1_LENGTH"), 3)  # Not 99
        self.assertEqual(command.read("ARRAY2_LENGTH"), 2)  # Not 88
        self.assertEqual(command.read("ARRAY1"), [0x01, 0x02, 0x03])
        self.assertEqual(command.read("ARRAY2"), [0xAA, 0xBB])

    def test_build_cmd_correctly_builds_multiple_variable_bit_size_array_commands(self):
        """
        This test ensures that using deep_copy prevents the template from being
        corrupted between builds. Without deep_copy, the shared items would have
        their bit_offsets modified during the first build, causing the second build
        to fail or produce incorrect results.
        """
        import tempfile

        tf = tempfile.NamedTemporaryFile(mode="w", suffix=".txt", delete=False)
        tf.write("COMMAND TGT1 VARARRAYS BIG_ENDIAN\n")
        tf.write("  APPEND_PARAMETER ARRAY1_LENGTH 32 UINT 0 100 0\n")
        tf.write("  APPEND_ARRAY_PARAMETER ARRAY1 8 UINT 0\n")
        tf.write("    VARIABLE_BIT_SIZE ARRAY1_LENGTH 8 0\n")
        tf.write("  APPEND_PARAMETER ARRAY2_LENGTH 32 UINT 0 100 0\n")
        tf.write("  APPEND_ARRAY_PARAMETER ARRAY2 8 UINT 0\n")
        tf.write("    VARIABLE_BIT_SIZE ARRAY2_LENGTH 8 0\n")
        tf.seek(0)
        pc = PacketConfig()
        pc.process_file(tf.name, "TGT1")
        tf.close()

        from openc3.packets.commands import Commands
        from openc3.system.system import System

        cmd = Commands(pc, System)

        # Build first command
        command1 = cmd.build_cmd(
            "TGT1",
            "VARARRAYS",
            {"ARRAY1": [0x01, 0x02, 0x03], "ARRAY2": [0x04, 0x05]},
            False,
            False,
        )

        # Verify first command buffer layout
        # Expected: ARRAY1_LENGTH(4 bytes) + ARRAY1(3 bytes) + ARRAY2_LENGTH(4 bytes) + ARRAY2(2 bytes) = 13 bytes
        self.assertEqual(len(command1.buffer), 13)
        self.assertEqual(command1.read("ARRAY1_LENGTH"), 3)
        self.assertEqual(command1.read("ARRAY1"), [0x01, 0x02, 0x03])
        self.assertEqual(command1.read("ARRAY2_LENGTH"), 2)
        self.assertEqual(command1.read("ARRAY2"), [0x04, 0x05])

        # Verify byte layout
        buffer = command1.buffer
        # ARRAY1_LENGTH = 3 (big endian 32-bit)
        self.assertEqual(buffer[0:4], bytearray(b"\x00\x00\x00\x03"))
        # ARRAY1 = [1, 2, 3]
        self.assertEqual(buffer[4:7], bytearray(b"\x01\x02\x03"))
        # ARRAY2_LENGTH = 2 (big endian 32-bit)
        self.assertEqual(buffer[7:11], bytearray(b"\x00\x00\x00\x02"))
        # ARRAY2 = [4, 5]
        self.assertEqual(buffer[11:13], bytearray(b"\x04\x05"))

        # Build second command with different array sizes
        # This verifies the template wasn't corrupted by the first build
        command2 = cmd.build_cmd(
            "TGT1",
            "VARARRAYS",
            {"ARRAY1": [0xAA], "ARRAY2": [0xBB, 0xCC, 0xDD, 0xEE]},
            False,
            False,
        )

        # Verify second command
        self.assertEqual(len(command2.buffer), 13)
        self.assertEqual(command2.read("ARRAY1_LENGTH"), 1)
        self.assertEqual(command2.read("ARRAY1"), [0xAA])
        self.assertEqual(command2.read("ARRAY2_LENGTH"), 4)
        self.assertEqual(command2.read("ARRAY2"), [0xBB, 0xCC, 0xDD, 0xEE])

        # First command should still be unchanged
        self.assertEqual(command1.read("ARRAY1"), [0x01, 0x02, 0x03])
        self.assertEqual(command1.read("ARRAY2"), [0x04, 0x05])


class TestCommandsRequiredParameters(unittest.TestCase):
    def setUp(self):
        mock_redis(self)
        setup_system()
        tf = tempfile.NamedTemporaryFile(mode="w")
        tf.write("COMMAND TGT1 STAT_FILE BIG_ENDIAN\n")
        tf.write("  APPEND_ID_PARAMETER OPCODE 8 UINT 1 1 1\n")
        tf.write('  APPEND_PARAMETER OPTION1 1024 STRING "Default" "Option 1"\n')
        tf.write("    REQUIRED\n")
        tf.write('  APPEND_PARAMETER OPTION2 256 STRING nil "Option 2"\n')
        tf.write("    REQUIRED\n")
        tf.write('  APPEND_PARAMETER OPTION3 16 UINT MIN MAX NONE "Option 3"\n')
        tf.write("    REQUIRED\n")
        tf.seek(0)
        pc = PacketConfig()
        pc.process_file(tf.name, "TGT1")
        tf.close()
        self.cmd = Commands(pc, System)

    def test_reports_missing_required_parameters_before_writing_defaults(self):
        with self.assertRaisesRegex(ValueError, "Required command parameter 'TGT1 STAT_FILE OPTION2' not given"):
            self.cmd.build_cmd("TGT1", "STAT_FILE", {"OPTION1": "test", "OPTION3": 1})
        # A default that can't be written must not hide the missing parameter
        self.cmd.packet("TGT1", "STAT_FILE").get_item("OPTION2").default = "X" * 50
        with self.assertRaisesRegex(ValueError, "Required command parameter 'TGT1 STAT_FILE OPTION2' not given"):
            self.cmd.build_cmd("TGT1", "STAT_FILE", {"OPTION1": "test", "OPTION3": 1})
        # Lowercase names count as given
        cmd = self.cmd.build_cmd("TGT1", "STAT_FILE", {"option1": "test", "option2": "value", "Option3": 3})
        self.assertEqual(cmd.read("OPTION1"), "test")
        self.assertEqual(cmd.read("OPTION2"), "value")
        self.assertEqual(cmd.read("OPTION3"), 3)

    def test_skips_nil_defaults_when_required_parameters_are_not_checked(self):
        cmd = self.cmd.build_cmd("TGT1", "STAT_FILE", {}, True, False, False)
        self.assertEqual(cmd.read("OPTION1"), "Default")
        self.assertEqual(cmd.read("OPTION2"), "")
        self.assertEqual(cmd.read("OPTION3"), 0)

    def test_names_the_parameter_when_a_given_value_does_not_fit(self):
        with self.assertRaisesRegex(
            ValueError,
            r"Command parameter 'TGT1 STAT_FILE OPTION2': value of 33 bytes does not fit into 32 bytes for data_type STRING",
        ):
            self.cmd.build_cmd("TGT1", "STAT_FILE", {"OPTION1": "test", "OPTION2": "X" * 33, "OPTION3": 1})

    def test_names_the_parameter_when_its_default_does_not_fit(self):
        self.cmd.packet("TGT1", "STAT_FILE").get_item("OPTION2").default = "X" * 50
        with self.assertRaisesRegex(
            ValueError,
            "TGT1 STAT_FILE OPTION2 default value: value of 50 bytes does not fit into 32 bytes for data_type STRING",
        ):
            self.cmd.build_cmd("TGT1", "STAT_FILE", {"OPTION1": "test"}, True, False, False)


class TestCommandsCatchAll(unittest.TestCase):
    CATCHALL = "COMMAND TGT1 CATCH BIG_ENDIAN\n  CATCHALL\n  APPEND_PARAMETER VALUE 8 UINT 0 255 0\n"
    PKT1 = "COMMAND TGT1 PKT1 BIG_ENDIAN\n  APPEND_ID_PARAMETER id 8 UINT 1 1 1\n"
    PKT2 = "COMMAND TGT1 PKT2 BIG_ENDIAN\n  APPEND_ID_PARAMETER id 8 UINT 2 2 2\n"
    # Different ID size than PKT1 which triggers unique_id_mode
    PKT3 = "COMMAND TGT1 PKT3 BIG_ENDIAN\n  APPEND_ID_PARAMETER id 16 UINT 768 768 768\n"

    def build(self, *definitions: str) -> Commands:
        with tempfile.NamedTemporaryFile(mode="w", suffix=".txt") as tf:
            tf.write("".join(definitions))
            tf.flush()
            pc = PacketConfig()
            # SYSTEM keeps the target names in the definitions
            pc.process_file(tf.name, "SYSTEM")
        return Commands(pc, Mock())

    def assert_identifies(
        self,
        cmd: Commands,
        data: bytes,
        name: str | None,
        targets: tuple[str, ...] = ("TGT1",),
        subpackets: bool = False,
    ) -> None:
        packet = cmd.identify(data, list(targets), subpackets=subpackets)
        self.assertEqual(packet.packet_name if packet else None, name)

    def test_matches_the_catchall_last_regardless_of_definition_order(self):
        for definitions in (
            (self.CATCHALL, self.PKT1, self.PKT2),
            (self.PKT1, self.CATCHALL, self.PKT2),
            (self.PKT1, self.PKT2, self.CATCHALL),
        ):
            with self.subTest(definitions=definitions):
                cmd = self.build(*definitions)
                self.assertFalse(cmd.cmd_unique_id_mode("TGT1"))
                self.assert_identifies(cmd, b"\x01\x00", "PKT1")
                self.assert_identifies(cmd, b"\x02\x00", "PKT2")
                self.assert_identifies(cmd, b"\x09\x00", "CATCH")

    def test_matches_the_catchall_last_in_unique_id_mode(self):
        for definitions in (
            (self.CATCHALL, self.PKT1, self.PKT3),
            (self.PKT1, self.CATCHALL, self.PKT3),
            (self.PKT1, self.PKT3, self.CATCHALL),
        ):
            with self.subTest(definitions=definitions):
                cmd = self.build(*definitions)
                self.assertTrue(cmd.cmd_unique_id_mode("TGT1"))
                self.assert_identifies(cmd, b"\x01\x00", "PKT1")
                self.assert_identifies(cmd, b"\x03\x00", "PKT3")
                self.assert_identifies(cmd, b"\x09\x00", "CATCH")

    def test_matches_packets_with_ids_in_later_targets_before_the_catchall(self):
        other = "COMMAND TGT2 OTHER BIG_ENDIAN\n  APPEND_ID_PARAMETER id 8 UINT 5 5 5\n"
        for definitions in (
            (self.CATCHALL, self.PKT1, other),
            (self.CATCHALL, self.PKT1, self.PKT3, other),
            (self.CATCHALL, other),
        ):
            with self.subTest(definitions=definitions):
                cmd = self.build(*definitions)
                self.assert_identifies(cmd, b"\x05\x00", "OTHER", targets=("TGT1", "TGT2"))
                self.assert_identifies(cmd, b"\x09\x00", "CATCH", targets=("TGT1", "TGT2"))

    def test_matches_catchall_subpackets_last(self):
        sub = "COMMAND TGT1 SUB BIG_ENDIAN\n  SUBPACKET\n  APPEND_ID_PARAMETER id 8 UINT 1 1 1\n"
        subcatch = (
            "COMMAND TGT1 SUBCATCH BIG_ENDIAN\n  SUBPACKET\n  CATCHALL\n  APPEND_PARAMETER VALUE 8 UINT 0 255 0\n"
        )
        cmd = self.build(self.PKT1, subcatch, sub)
        self.assert_identifies(cmd, b"\x01\x00", "SUB", subpackets=True)
        self.assert_identifies(cmd, b"\x09\x00", "SUBCATCH", subpackets=True)
        self.assert_identifies(cmd, b"\x09\x00", None)

    def test_never_matches_a_virtual_packet_without_ids(self):
        virtual = "COMMAND TGT1 VIRT BIG_ENDIAN\n  VIRTUAL\n  APPEND_PARAMETER VALUE 8 UINT 0 255 0\n"
        for definitions in ((virtual, self.PKT1), (virtual, self.PKT1, self.PKT3)):
            with self.subTest(definitions=definitions):
                self.assert_identifies(self.build(*definitions), b"\x09\x00", None)
