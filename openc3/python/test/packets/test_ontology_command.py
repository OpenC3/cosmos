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

import json
import os
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace

from openc3.conversions.polynomial_conversion import PolynomialConversion
from openc3.packets.commands import Commands
from openc3.packets.ontology_command import OntologyCommand
from openc3.packets.packet import Packet
from openc3.packets.packet_config import PacketConfig
from openc3.packets.packet_item import PacketItem
from test.test_helper import *


# The Ruby spec runs the same examples
EXAMPLES = json.loads((Path(__file__).parents[3] / "spec/packets/ontology_command_examples.json").read_text())


class TestOntologyCommand(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        config = PacketConfig()
        for key in ("native", "generated"):
            with tempfile.NamedTemporaryFile(mode="w", suffix=".txt", delete=False) as file:
                file.write("\n".join(EXAMPLES[key]))
            config.process_file(file.name, "TGT")
            os.unlink(file.name)
        system = SimpleNamespace()
        cls.commands = Commands(config, system)
        system.commands = cls.commands

    def send_example(self, example: dict) -> Packet:
        range_check = example.get("range_check", True)
        command = self.commands.build_cmd(
            "TGT", example["command"], example["params"], range_check, example.get("raw", False)
        )
        return self.commands.native_cmd(command, range_check)

    def test_sends_the_examples_like_ruby(self) -> None:
        for example in EXAMPLES["examples"]:
            with self.subTest(example["name"]):
                if "error" in example:
                    with self.assertRaises(ValueError) as error:
                        self.send_example(example)
                    self.assertEqual(str(error.exception), example["error"])
                    continue
                native = self.send_example(example)
                self.assertEqual(native.packet_name, example["native_command"])
                if "native_params" in example:
                    self.assertEqual(native.given_values, example["native_params"])
                    for name, value in example["native_params"].items():
                        self.assertIs(type(native.given_values[name]), type(value))
                if "buffer" in example:
                    self.assertEqual(native.buffer.hex(), example["buffer"])
                if "text" in example:
                    self.assertEqual(native.buffer.decode(), example["text"])
                self.assertFalse(native.raw)

    def test_returns_other_commands_as_they_are(self) -> None:
        command = self.commands.build_cmd("TGT", "POWER")
        self.assertIs(self.commands.native_cmd(command), command)

    def test_never_identifies_a_buffer_as_an_ontology_command(self) -> None:
        command = self.commands.native_cmd(self.commands.build_cmd("TGT", "RIG_ON"))
        identified = self.commands.identify(command.buffer, ["TGT"])
        self.assertEqual(identified.packet_name, "POWER")


class TestCoerce(unittest.TestCase):
    def test_converts_to_the_type_of_the_native_parameter(self) -> None:
        def coerce(value, data_type):
            return OntologyCommand.coerce(value, PacketItem("ITEM", 0, 32, data_type, "BIG_ENDIAN"))

        self.assertIs(type(coerce(True, "UINT")), int)
        self.assertEqual(coerce(True, "UINT"), 1)
        self.assertEqual(coerce(2.5, "FLOAT"), 2.5)
        self.assertEqual(coerce(2, "STRING"), "2")
        self.assertEqual(coerce(b"\x01", "BLOCK"), b"\x01")
        item = PacketItem("ITEM", 0, 32, "UINT", "BIG_ENDIAN")
        item.write_conversion = PolynomialConversion(0, 2)
        self.assertEqual(OntologyCommand.coerce(2.5, item), 2.5)

    def test_rejects_a_number_an_integer_cant_be(self) -> None:
        item = PacketItem("ITEM", 0, 32, "UINT", "BIG_ENDIAN")
        for value in (float("nan"), float("inf")):
            with self.assertRaises((ValueError, OverflowError)):
                OntologyCommand.coerce(value, item)


class TestConstant(unittest.TestCase):
    def test_converts_text_to_the_type_of_the_native_parameter(self) -> None:
        for (data_type, bit_size), values in {
            ("UINT", 8): {"5": 5, "0x10": 16, "MAX": 255, "ON": "ON"},
            ("FLOAT", 32): {"1.5": 1.5, "MIN": -3.402823e38},
            ("STRING", 32): {"5": "5", "0x4142": b"AB"},
            ("BOOL", 8): {"true": True, "FALSE": False},
        }.items():
            item = PacketItem("ITEM", 0, bit_size, data_type, "BIG_ENDIAN")
            for text, value in values.items():
                self.assertEqual(OntologyCommand.constant(item, text), value)


class TestPacketConfigKeywords(unittest.TestCase):
    def assert_error(self, text: str, error: str) -> None:
        with tempfile.NamedTemporaryFile(mode="w", suffix=".txt", delete=False) as file:
            file.write(text)
        try:
            with self.assertRaisesRegex(Exception, error):
                PacketConfig().process_file(file.name, "TGT")
        finally:
            os.unlink(file.name)

    def test_checks_where_the_mapping_keywords_are(self) -> None:
        native = "COMMAND TGT CMD BIG_ENDIAN\n  APPEND_PARAMETER P 8 UINT 0 1 0\n"
        ontology = f"{native}COMMAND TGT RIG_ON BIG_ENDIAN\n  ONTOLOGY RIG 1.0 ON\n"
        self.assert_error(f"{native}  MAP_CMD CMD\n", "MAP_CMD requires ONTOLOGY")
        self.assert_error(f"{ontology}  MAP_PARAM P P\n", "MAP_PARAM requires MAP_CMD")
        self.assert_error(f"{ontology}  SET_PARAM P 1\n", "SET_PARAM requires MAP_CMD")
        self.assert_error(f"{ontology}  MAP_TLM CMD\n", "MAP_TLM requires ONTOLOGY")
        self.assert_error(f"{ontology}  MAP_CMD CMD\n  MAP_ITEM P P\n", "MAP_ITEM can't be used after MAP_CMD")
        self.assert_error(f"{ontology}  MAP_CMD CMD\n  HAZARDOUS\n", "HAZARDOUS can't be used after MAP_CMD")
        self.assert_error(f"{ontology}  MAP_CMD CMD\n  SET_PARAM NOPE 1\n", "NOPE not found in command packet TGT CMD")
        self.assert_error(f"{ontology}  MAP_CMD NOPE\n  SET_PARAM P 1\n", "P not found in command packet TGT NOPE")
