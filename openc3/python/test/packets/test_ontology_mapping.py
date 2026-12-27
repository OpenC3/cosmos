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


import os
import tempfile
import unittest
from datetime import UTC, datetime, timedelta
from unittest.mock import Mock

from openc3.config.config_parser import ConfigParser
from openc3.packets.packet import Packet
from openc3.packets.packet_config import PacketConfig


PAD = """
TELEMETRY TGT RAW BIG_ENDIAN "Raw"
  APPEND_ITEM LEFT_X 8 UINT "X"
  APPEND_ITEM TOP 8 UINT "Top"
    STATE OFF 0
    STATE ON 1
  APPEND_ITEM VOLTS 8 UINT "Volts"
    POLY_READ_CONVERSION 0 0.5
  APPEND_ITEM LABEL 64 STRING "Label"
  APPEND_ARRAY_ITEM LIST 8 UINT 24 "List"
TELEMETRY TGT ALT BIG_ENDIAN "Alternate"
  APPEND_ITEM LEFT_X 8 UINT "X"
  APPEND_ITEM TOP 8 UINT "Top"
TELEMETRY TGT PAD_STATE BIG_ENDIAN "Pad"
  APPEND_ITEM X 32 FLOAT "X"
    META RANGE -1.0 1.0
  APPEND_ITEM BUTTON 8 UINT "Button"
    STATE RELEASED 0
    STATE PRESSED 1
  APPEND_ITEM VOLTAGE 8 UINT "Voltage"
  APPEND_ITEM NAME 64 STRING "Name"
  APPEND_ARRAY_ITEM AXES 32 FLOAT 96 "Axes"
  ONTOLOGY PAD 1.0 STATE
  MAP_TLM RAW
    MAP_ITEM X LEFT_X
      POLY_READ_CONVERSION -1.0 0.0078431373
    MAP_ITEM BUTTON TOP
    MAP_ITEM VOLTAGE VOLTS
    MAP_ITEM NAME LEFT_X
    MAP_ITEM AXES LIST
      POLY_READ_CONVERSION 0 0.5
  MAP_TLM ALT
    MAP_ITEM X LEFT_X
    MAP_ITEM BUTTON TOP
    MAP_ITEM VOLTAGE
    MAP_ITEM NAME
    MAP_ITEM AXES
"""

BATTERY = """
TELEMETRY TGT HEALTH BIG_ENDIAN "Health"
  APPEND_ITEM PERCENT 8 UINT "Charge"
TELEMETRY TGT POWER BIG_ENDIAN "Power"
  APPEND_ITEM VOLTS 8 UINT "Volts"
TELEMETRY TGT BATTERY_STATUS BIG_ENDIAN "Battery"
  APPEND_ITEM LEVEL 8 UINT "Level"
  APPEND_ITEM VOLTAGE 8 UINT "Voltage"
  ONTOLOGY BATTERY 1.0 STATUS
  MAP_TLM HEALTH
    MAP_ITEM LEVEL PERCENT
  MAP_TLM POWER
    MAP_ITEM VOLTAGE VOLTS
"""


def load(text: str) -> PacketConfig:
    config = PacketConfig()
    with tempfile.TemporaryDirectory() as folder:
        filename = os.path.join(folder, "tlm.txt")
        with open(filename, "w") as file:
            file.write(text)
        config.process_file(filename, "TGT")
    return config


class TestOntologyMapping(unittest.TestCase):
    def setUp(self):
        self.config = load(PAD)
        self.source = self.config.telemetry["TGT"]["RAW"]
        self.source.received_time = datetime(2026, 1, 1, tzinfo=UTC)
        self.source.write("LEFT_X", 255)
        self.source.write("TOP", "ON")
        self.source.write("VOLTS", 25, "RAW")
        self.source.write("LIST", [2, 4, 6])
        self.mapping = self.config.ontology_mappings["TGT"]["RAW"][0]

    def test_reads_converted_values_or_raw_ones_of_items_with_states(self):
        packet = self.mapping.apply(self.source)
        self.assertEqual(packet.packet_name, "PAD_STATE")
        self.assertAlmostEqual(packet.read("X"), 1.0, places=4)
        self.assertEqual(packet.read("BUTTON"), "PRESSED")
        # 12.5 volts rounds to fit the ontology's integer, up like Ruby does
        self.assertEqual(packet.read("VOLTAGE"), 13)
        self.assertEqual(packet.read("NAME"), "255")
        self.assertEqual(packet.read("AXES"), [1.0, 2.0, 3.0])
        self.assertEqual(packet.missing_items, [])
        self.assertEqual(packet.received_time, self.source.received_time)

    def test_accepts_a_state_name_or_a_boolean_from_a_conversion(self):
        mapping = self.mapping.add_item(self.mapping.packet.get_item("BUTTON"), "TOP")
        mapping.read_conversion = Mock()
        mapping.read_conversion.call.return_value = "pressed"
        self.assertEqual(self.mapping.apply(self.source).read("BUTTON"), "PRESSED")
        mapping.read_conversion.call.return_value = False
        self.assertEqual(self.mapping.apply(self.source).read("BUTTON"), "RELEASED")

    def test_gives_items_the_native_packet_doesnt_have_none_instead_of_an_old_value(self):
        self.mapping.apply(self.source)
        packet = self.config.ontology_mappings["TGT"]["ALT"][0].apply(self.config.telemetry["TGT"]["ALT"])
        self.assertEqual(packet.missing_items, ["VOLTAGE", "NAME", "AXES"])
        json = packet.decom()
        for name in ["VOLTAGE", "NAME", "AXES"]:
            self.assertIn(name, json)
            self.assertIsNone(json[name])
        self.assertEqual(json["BUTTON__C"], "RELEASED")

    def test_gives_an_item_none_when_a_redefined_native_packet_no_longer_has_it(self):
        self.source.delete_item("VOLTS")
        self.assertEqual(self.mapping.apply(self.source).missing_items, ["VOLTAGE"])

    def test_copies_the_limits_state_and_clears_it_again(self):
        self.source.get_item("LEFT_X").limits.state = "RED_HIGH"
        packet = self.mapping.apply(self.source)
        self.assertEqual(packet.get_item("X").limits.state, "RED_HIGH")
        self.assertIsNone(packet.get_item("BUTTON").limits_state)
        self.source.get_item("LEFT_X").limits.state = None
        self.mapping.apply(self.source)
        self.assertIsNone(packet.get_item("X").limits.state)

    def test_shares_a_lock_between_the_mappings_of_a_packet(self):
        # Decoms of different native packets can be threads in one process
        self.assertIs(self.mapping.values.lock, self.config.ontology_mappings["TGT"]["ALT"][0].values.lock)

    def test_copies_whether_the_packet_is_stored(self):
        self.source.stored = True
        self.source.extra = {"A": 1}
        packet = self.mapping.apply(self.source)
        self.assertTrue(packet.stored)
        self.assertEqual(packet.extra, {"A": 1})


class TestOntologyMappingFromDifferentPackets(unittest.TestCase):
    def setUp(self):
        self.config = load(BATTERY)
        self.time = datetime(2026, 1, 1, tzinfo=UTC)

    def apply(self, packet_name: str, item_name: str, value: int, stored: bool = False) -> Packet:
        self.time += timedelta(seconds=1)
        source = self.config.telemetry["TGT"][packet_name]
        source.received_time = self.time
        source.stored = stored
        source.write(item_name, value)
        return self.config.ontology_mappings["TGT"][packet_name][0].apply(source)

    def assert_values(self, packet: Packet, level: int | None, voltage: int | None) -> None:
        json = packet.decom()
        self.assertEqual((json["LEVEL"], json["VOLTAGE"]), (level, voltage))

    def test_keeps_the_last_value_of_each_item(self):
        self.assert_values(self.apply("HEALTH", "PERCENT", 80), 80, None)
        packet = self.apply("POWER", "VOLTS", 12)
        self.assert_values(packet, 80, 12)
        self.assertEqual(packet.received_time, self.time)
        self.assert_values(self.apply("POWER", "VOLTS", 11), 80, 11)
        self.assert_values(self.apply("HEALTH", "PERCENT", 79), 79, 11)

    def test_keeps_the_limits_state_of_each_item(self):
        limits = self.config.telemetry["TGT"]["HEALTH"].get_item("PERCENT").limits
        limits.state = "RED_LOW"
        self.apply("HEALTH", "PERCENT", 5)
        packet = self.apply("POWER", "VOLTS", 12)
        self.assertEqual(packet.get_item("LEVEL").limits.state, "RED_LOW")
        self.assertIsNone(packet.get_item("VOLTAGE").limits.state)
        limits.state = None
        self.apply("HEALTH", "PERCENT", 50)
        self.assertIsNone(self.apply("POWER", "VOLTS", 12).get_item("LEVEL").limits.state)

    def test_never_fills_in_a_live_packet_from_a_stored_one(self):
        self.apply("HEALTH", "PERCENT", 5, stored=True)
        self.assert_values(self.apply("POWER", "VOLTS", 12), None, 12)
        self.apply("HEALTH", "PERCENT", 80)
        self.assert_values(self.apply("POWER", "VOLTS", 9, stored=True), 5, 9)
        self.assert_values(self.apply("HEALTH", "PERCENT", 79), 79, 12)

    def test_keeps_working_for_a_native_packet_when_another_has_a_bad_value(self):
        self.apply("HEALTH", "PERCENT", 80)
        mapping = self.config.ontology_mappings["TGT"]["HEALTH"][0]
        conversion = Mock()
        conversion.call.return_value = "not a number"
        mapping.add_item(mapping.packet.get_item("LEVEL"), "PERCENT").read_conversion = conversion
        with self.assertRaises(ValueError):
            self.apply("HEALTH", "PERCENT", 70)
        self.assert_values(self.apply("POWER", "VOLTS", 12), 80, 12)


class TestOntologyInstances(unittest.TestCase):
    def test_fills_in_a_packet_for_each_from_the_same_native_packet(self):
        generated = "".join(
            f"TELEMETRY TGT SUPPLY_CH{channel}_STATUS BIG_ENDIAN\n"
            "  APPEND_ITEM VOLTAGE 32 FLOAT\n  APPEND_ITEM CURRENT 32 FLOAT\n"
            f"  ONTOLOGY SUPPLY 1.0 STATUS ch{channel} \"Channel '{channel}' #1\"\n"
            f"  MAP_TLM MEAS\n    MAP_ITEM VOLTAGE VOLTS_{channel}\n"
            for channel in (1, 2)
        )
        config = load(
            "TELEMETRY TGT MEAS BIG_ENDIAN\n  APPEND_ITEM VOLTS_1 8 UINT\n  APPEND_ITEM VOLTS_2 8 UINT\n" + generated
        )
        source = config.telemetry["TGT"]["MEAS"]
        source.received_time = datetime(2026, 1, 1, tzinfo=UTC)
        source.write("VOLTS_1", 5)
        source.write("VOLTS_2", 12)
        first, second = config.ontology_mappings["TGT"]["MEAS"]
        self.assertIsNot(first.values, second.values)
        self.assertEqual([first.apply(source).read("VOLTAGE"), second.apply(source).read("VOLTAGE")], [5.0, 12.0])
        ontology = {"name": "SUPPLY", "version": "1.0", "packet": "STATUS", "instance": "CH2"}
        self.assertEqual(second.packet.packet_name, "SUPPLY_CH2_STATUS")
        self.assertEqual(second.packet.as_json()["ontology"], {**ontology, "label": "Channel '2' #1"})

    def test_the_label_is_optional(self):
        config = load("COMMAND TGT SUPPLY_CH1_ON BIG_ENDIAN\n  ONTOLOGY SUPPLY 1.0 ON CH1\n")
        ontology = {"name": "SUPPLY", "version": "1.0", "packet": "ON", "instance": "CH1", "label": None}
        self.assertEqual(config.commands["TGT"]["SUPPLY_CH1_ON"].ontology, ontology)


class TestOntologyKeywords(unittest.TestCase):
    def test_describes_the_ontology_packet(self):
        config = load(PAD)
        packet = config.telemetry["TGT"]["PAD_STATE"]
        ontology = {"name": "PAD", "version": "1.0", "packet": "STATE", "instance": None, "label": None}
        self.assertEqual(packet.as_json()["ontology"], ontology)
        self.assertTrue(packet.ontology_generated)
        self.assertFalse(packet.hidden)
        self.assertFalse(packet.disabled)
        self.assertNotIn("ontology", config.telemetry["TGT"]["RAW"].as_json())

    def test_latest_never_resolves_to_a_generated_packet(self):
        config = load(PAD.replace("APPEND_ITEM LEFT_X", "APPEND_ITEM X").replace("X LEFT_X", "X X"))
        names = [packet.packet_name for packet in config.latest_data["TGT"]["X"]]
        self.assertEqual(names, ["RAW", "ALT"])
        self.assertNotIn("BUTTON", config.latest_data["TGT"])

    def test_leaves_generated_packets_out_of_written_config(self):
        config = load(PAD.replace("    POLY_READ_CONVERSION 0 0.5\n", "", 1))
        with tempfile.TemporaryDirectory() as folder:
            config.to_config(folder)
            with open(os.path.join(folder, "TGT", "cmd_tlm", "tgt_tlm.txt")) as file:
                text = file.read()
        self.assertIn("TELEMETRY TGT RAW", text)
        self.assertNotIn("PAD_STATE", text)

    def test_keeps_a_native_packet_which_matches_the_ontology(self):
        config = load(
            "TELEMETRY TGT PAD_STATE BIG_ENDIAN\n  APPEND_ITEM X 8 UINT\n"
            "SELECT_TELEMETRY TGT PAD_STATE\n  ONTOLOGY PAD 1.0 STATE\n"
        )
        packet = config.telemetry["TGT"]["PAD_STATE"]
        self.assertFalse(packet.ontology_generated)
        self.assertEqual(config.latest_data["TGT"]["X"], [packet])
        self.assertEqual(config.ontology_mappings, {})

    def test_complains_about_misplaced_keywords(self):
        packet = "TELEMETRY TGT PAD_STATE BIG_ENDIAN\n  APPEND_ITEM X 8 UINT\n"
        for text, error in [
            ("  MAP_TLM RAW\n", "MAP_TLM requires ONTOLOGY"),
            ("  ONTOLOGY PAD 1.0 STATE\n  MAP_ITEM X X\n", "MAP_ITEM requires MAP_TLM"),
            ("  ONTOLOGY PAD 1.0 STATE\n  MAP_TLM RAW\n    MAP_ITEM NOPE X\n", "NOPE not found"),
            ("  ONTOLOGY PAD 1.0 STATE\n  MAP_TLM RAW\n  APPEND_ITEM Y 8 UINT\n", "can't be used after MAP_TLM"),
            (
                "  ONTOLOGY PAD 1.0 STATE\n  MAP_TLM RAW\n    MAP_ITEM X X\n      UNITS Volts V\n",
                "can't be used after MAP_TLM",
            ),
        ]:
            with self.subTest(error=error), self.assertRaisesRegex(ConfigParser.Error, error):
                load(packet + text)
