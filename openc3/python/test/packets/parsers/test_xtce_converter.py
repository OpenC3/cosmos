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
import re
import shutil
import sys
import tempfile
import unittest

from lxml import etree

from openc3.config.config_parser import ConfigParser
from openc3.packets.packet_config import PacketConfig
from openc3.packets.parsers.xtce_converter import XtceConverter


class TestXtceConverter(unittest.TestCase):
    """Test the XtceConverter class"""

    # The schema is vendored once, in the Ruby gem's data directory, so the two
    # implementations can't drift onto different copies. Tests aren't packaged, so
    # reaching across the repo here is fine.
    SCHEMA_PATH = os.path.join(
        os.path.dirname(__file__), "..", "..", "..", "..", "data", "xtce_schemas", "SpaceSystem_20250214.xsd"
    )

    @classmethod
    def setUpClass(cls):
        cls._schema = etree.XMLSchema(etree.parse(cls.SCHEMA_PATH))

    def setUp(self):
        self.pc = PacketConfig()

    def process_config(self, config, target="TGT1"):
        """Write a config string to a temp file, process it, and clean up the file."""
        with tempfile.NamedTemporaryFile(mode="w", suffix=".txt", delete=False) as tf:
            tf.write(config)
            path = tf.name
        try:
            self.pc.process_file(path, target)
        finally:
            os.unlink(path)

    def assert_schema_valid(self, xtce_file):
        """Assert the generated XTCE file validates against the OMG XTCE 1.3 schema."""
        doc = etree.parse(xtce_file)
        if not self._schema.validate(doc):
            errors = "\n".join(f"line {e.line}: {e.message}" for e in self._schema.error_log)
            self.fail(f"XTCE 1.3 schema validation errors:\n{errors}")

    def test_converter_creates_output_directory(self):
        """Test that converter creates the output directory"""
        with tempfile.TemporaryDirectory() as base_dir:
            output_dir = os.path.join(base_dir, "new_output")
            self.assertFalse(os.path.exists(output_dir))

            XtceConverter.convert({}, {}, output_dir)
            self.assertTrue(os.path.exists(output_dir))

    def test_converter_skips_unknown_target(self):
        """Test that converter skips UNKNOWN target"""
        self.process_config('TELEMETRY TGT1 PKT1 LITTLE_ENDIAN "Test"\n  APPEND_ITEM ITEM1 8 UINT "Item"\n')

        with tempfile.TemporaryDirectory() as output_dir:
            XtceConverter.convert(self.pc.commands, self.pc.telemetry, output_dir)

            # UNKNOWN directory should not exist
            unknown_dir = os.path.join(output_dir, "UNKNOWN")
            self.assertFalse(os.path.exists(unknown_dir))

    def test_converter_creates_xtce_file_for_telemetry(self):
        """Test that converter creates XTCE file for telemetry packets"""
        self.process_config('TELEMETRY TGT1 PKT1 LITTLE_ENDIAN "Test Packet"\n  APPEND_ITEM ITEM1 16 UINT "Item 1"\n')

        with tempfile.TemporaryDirectory() as output_dir:
            XtceConverter.convert(self.pc.commands, self.pc.telemetry, output_dir)

            # XTCE file should exist
            xtce_file = os.path.join(output_dir, "TGT1", "cmd_tlm", "tgt1.xtce")
            self.assertTrue(os.path.exists(xtce_file))
            self.assert_schema_valid(xtce_file)

    def test_converter_creates_xtce_file_for_commands(self):
        """Test that converter creates XTCE file for command packets"""
        self.process_config(
            'COMMAND TGT1 CMD1 LITTLE_ENDIAN "Test Command"\n  APPEND_PARAMETER PARAM1 16 UINT 0 10 5 "Parameter 1"\n'
        )

        with tempfile.TemporaryDirectory() as output_dir:
            XtceConverter.convert(self.pc.commands, self.pc.telemetry, output_dir)

            # XTCE file should exist
            xtce_file = os.path.join(output_dir, "TGT1", "cmd_tlm", "tgt1.xtce")
            self.assertTrue(os.path.exists(xtce_file))
            self.assert_schema_valid(xtce_file)

    def test_xtce_file_is_valid_xml(self):
        """Test that generated XTCE file is valid XML"""
        self.process_config('TELEMETRY TGT1 PKT1 LITTLE_ENDIAN "Test"\n  APPEND_ITEM ITEM1 8 UINT "Item"\n')

        with tempfile.TemporaryDirectory() as output_dir:
            XtceConverter.convert(self.pc.commands, self.pc.telemetry, output_dir)

            xtce_file = os.path.join(output_dir, "TGT1", "cmd_tlm", "tgt1.xtce")
            # Should parse without errors
            self.assert_schema_valid(xtce_file)
            tree = etree.parse(xtce_file)
            root = tree.getroot()
            self.assertIsNotNone(root)

    def test_xtce_has_correct_namespace(self):
        """Test that XTCE file has correct namespace"""
        self.process_config('TELEMETRY TGT1 PKT1 LITTLE_ENDIAN "Test"\n  APPEND_ITEM ITEM1 8 UINT "Item"\n')

        with tempfile.TemporaryDirectory() as output_dir:
            XtceConverter.convert(self.pc.commands, self.pc.telemetry, output_dir)

            xtce_file = os.path.join(output_dir, "TGT1", "cmd_tlm", "tgt1.xtce")
            self.assert_schema_valid(xtce_file)
            tree = etree.parse(xtce_file)
            root = tree.getroot()

            # Check namespace
            self.assertEqual(root.tag, f"{{{XtceConverter.XTCE_NAMESPACE}}}SpaceSystem")
            self.assertEqual(root.get("name"), "TGT1")

    def test_xtce_contains_telemetry_metadata(self):
        """Test that XTCE contains TelemetryMetaData section"""
        self.process_config('TELEMETRY TGT1 PKT1 LITTLE_ENDIAN "Test"\n  APPEND_ITEM ITEM1 8 UINT "Item"\n')

        with tempfile.TemporaryDirectory() as output_dir:
            XtceConverter.convert(self.pc.commands, self.pc.telemetry, output_dir)

            xtce_file = os.path.join(output_dir, "TGT1", "cmd_tlm", "tgt1.xtce")
            self.assert_schema_valid(xtce_file)
            tree = etree.parse(xtce_file)
            nsmap = {"xtce": XtceConverter.XTCE_NAMESPACE}

            tlm_meta = tree.find(".//xtce:TelemetryMetaData", namespaces=nsmap)
            self.assertIsNotNone(tlm_meta)

    def test_xtce_contains_parameter_type_set(self):
        """Test that XTCE contains ParameterTypeSet"""
        self.process_config('TELEMETRY TGT1 PKT1 LITTLE_ENDIAN "Test"\n  APPEND_ITEM ITEM1 8 UINT "Item"\n')

        with tempfile.TemporaryDirectory() as output_dir:
            XtceConverter.convert(self.pc.commands, self.pc.telemetry, output_dir)

            xtce_file = os.path.join(output_dir, "TGT1", "cmd_tlm", "tgt1.xtce")
            self.assert_schema_valid(xtce_file)
            tree = etree.parse(xtce_file)
            nsmap = {"xtce": XtceConverter.XTCE_NAMESPACE}

            param_type_set = tree.find(".//xtce:ParameterTypeSet", namespaces=nsmap)
            self.assertIsNotNone(param_type_set)

    def test_xtce_contains_parameter_set(self):
        """Test that XTCE contains ParameterSet"""
        self.process_config('TELEMETRY TGT1 PKT1 LITTLE_ENDIAN "Test"\n  APPEND_ITEM ITEM1 8 UINT "Item"\n')

        with tempfile.TemporaryDirectory() as output_dir:
            XtceConverter.convert(self.pc.commands, self.pc.telemetry, output_dir)

            xtce_file = os.path.join(output_dir, "TGT1", "cmd_tlm", "tgt1.xtce")
            self.assert_schema_valid(xtce_file)
            tree = etree.parse(xtce_file)
            nsmap = {"xtce": XtceConverter.XTCE_NAMESPACE}

            param_set = tree.find(".//xtce:ParameterSet", namespaces=nsmap)
            self.assertIsNotNone(param_set)

    def test_xtce_contains_container_set(self):
        """Test that XTCE contains ContainerSet"""
        self.process_config('TELEMETRY TGT1 PKT1 LITTLE_ENDIAN "Test"\n  APPEND_ITEM ITEM1 8 UINT "Item"\n')

        with tempfile.TemporaryDirectory() as output_dir:
            XtceConverter.convert(self.pc.commands, self.pc.telemetry, output_dir)

            xtce_file = os.path.join(output_dir, "TGT1", "cmd_tlm", "tgt1.xtce")
            self.assert_schema_valid(xtce_file)
            tree = etree.parse(xtce_file)
            nsmap = {"xtce": XtceConverter.XTCE_NAMESPACE}

            container_set = tree.find(".//xtce:ContainerSet", namespaces=nsmap)
            self.assertIsNotNone(container_set)

    def test_xtce_uint_item_type(self):
        """Test that UINT items are converted correctly"""
        self.process_config('TELEMETRY TGT1 PKT1 LITTLE_ENDIAN "Test"\n  APPEND_ITEM ITEM1 16 UINT "Item"\n')

        with tempfile.TemporaryDirectory() as output_dir:
            XtceConverter.convert(self.pc.commands, self.pc.telemetry, output_dir)

            xtce_file = os.path.join(output_dir, "TGT1", "cmd_tlm", "tgt1.xtce")
            self.assert_schema_valid(xtce_file)
            tree = etree.parse(xtce_file)
            nsmap = {"xtce": XtceConverter.XTCE_NAMESPACE}

            # Find IntegerParameterType
            int_type = tree.find('.//xtce:IntegerParameterType[@name="ITEM1_Type"]', namespaces=nsmap)
            self.assertIsNotNone(int_type)
            self.assertEqual(int_type.get("signed"), "false")

    def test_xtce_undefined_none_limits_are_one_sided_alarm_ranges(self):
        """Test that undefined (None) limits are left out of the alarm ranges"""
        self.process_config(
            'TELEMETRY TGT1 PKT1 LITTLE_ENDIAN "Test"\n'
            '  APPEND_ITEM YELLOW_ONLY 16 INT "No red limits"\n'
            "    LIMITS DEFAULT 1 ENABLED NONE -70.0 60.0 NONE\n"
            '  APPEND_ITEM HIGH_ONLY 16 INT "Only high limits"\n'
            "    LIMITS DEFAULT 1 ENABLED NONE NONE 60.0 80.0\n"
        )

        with tempfile.TemporaryDirectory() as output_dir:
            XtceConverter.convert(self.pc.commands, self.pc.telemetry, output_dir)

            xtce_file = os.path.join(output_dir, "TGT1", "cmd_tlm", "tgt1.xtce")
            self.assert_schema_valid(xtce_file)
            tree = etree.parse(xtce_file)
            nsmap = {"xtce": XtceConverter.XTCE_NAMESPACE}

            def ranges(name):
                item_type = tree.find(f'.//xtce:IntegerParameterType[@name="{name}_Type"]', namespaces=nsmap)
                return {
                    element.tag.split("}")[1]: dict(element.attrib)
                    for element in item_type.iterfind(".//xtce:StaticAlarmRanges/*", namespaces=nsmap)
                }

            self.assertEqual(ranges("YELLOW_ONLY"), {"WarningRange": {"minInclusive": "-70.0", "maxInclusive": "60.0"}})
            self.assertEqual(
                ranges("HIGH_ONLY"),
                {"WarningRange": {"maxInclusive": "60.0"}, "CriticalRange": {"maxInclusive": "80.0"}},
            )

    def test_xtce_int_item_type(self):
        """Test that INT items are converted correctly"""
        self.process_config('TELEMETRY TGT1 PKT1 LITTLE_ENDIAN "Test"\n  APPEND_ITEM ITEM1 16 INT "Item"\n')

        with tempfile.TemporaryDirectory() as output_dir:
            XtceConverter.convert(self.pc.commands, self.pc.telemetry, output_dir)

            xtce_file = os.path.join(output_dir, "TGT1", "cmd_tlm", "tgt1.xtce")
            self.assert_schema_valid(xtce_file)
            tree = etree.parse(xtce_file)
            nsmap = {"xtce": XtceConverter.XTCE_NAMESPACE}

            # Find IntegerParameterType
            int_type = tree.find('.//xtce:IntegerParameterType[@name="ITEM1_Type"]', namespaces=nsmap)
            self.assertIsNotNone(int_type)
            self.assertEqual(int_type.get("signed"), "true")

    def test_xtce_float_item_type(self):
        """Test that FLOAT items are converted correctly"""
        self.process_config('TELEMETRY TGT1 PKT1 LITTLE_ENDIAN "Test"\n  APPEND_ITEM ITEM1 32 FLOAT "Item"\n')

        with tempfile.TemporaryDirectory() as output_dir:
            XtceConverter.convert(self.pc.commands, self.pc.telemetry, output_dir)

            xtce_file = os.path.join(output_dir, "TGT1", "cmd_tlm", "tgt1.xtce")
            self.assert_schema_valid(xtce_file)
            tree = etree.parse(xtce_file)
            nsmap = {"xtce": XtceConverter.XTCE_NAMESPACE}

            # Find FloatParameterType
            float_type = tree.find('.//xtce:FloatParameterType[@name="ITEM1_Type"]', namespaces=nsmap)
            self.assertIsNotNone(float_type)
            self.assertEqual(float_type.get("sizeInBits"), "32")

    def test_xtce_string_item_type(self):
        """Test that STRING items are converted correctly"""
        self.process_config('TELEMETRY TGT1 PKT1 LITTLE_ENDIAN "Test"\n  APPEND_ITEM ITEM1 64 STRING "Item"\n')

        with tempfile.TemporaryDirectory() as output_dir:
            XtceConverter.convert(self.pc.commands, self.pc.telemetry, output_dir)

            xtce_file = os.path.join(output_dir, "TGT1", "cmd_tlm", "tgt1.xtce")
            self.assert_schema_valid(xtce_file)
            tree = etree.parse(xtce_file)
            nsmap = {"xtce": XtceConverter.XTCE_NAMESPACE}

            # Find StringParameterType
            str_type = tree.find('.//xtce:StringParameterType[@name="ITEM1_Type"]', namespaces=nsmap)
            self.assertIsNotNone(str_type)
            self.assertEqual(str_type.get("characterWidth"), "8")

    def test_xtce_block_item_type(self):
        """Test that BLOCK items are converted correctly"""
        self.process_config('TELEMETRY TGT1 PKT1 LITTLE_ENDIAN "Test"\n  APPEND_ITEM ITEM1 64 BLOCK "Item"\n')

        with tempfile.TemporaryDirectory() as output_dir:
            XtceConverter.convert(self.pc.commands, self.pc.telemetry, output_dir)

            xtce_file = os.path.join(output_dir, "TGT1", "cmd_tlm", "tgt1.xtce")
            self.assert_schema_valid(xtce_file)
            tree = etree.parse(xtce_file)
            nsmap = {"xtce": XtceConverter.XTCE_NAMESPACE}

            # Find BinaryParameterType
            bin_type = tree.find('.//xtce:BinaryParameterType[@name="ITEM1_Type"]', namespaces=nsmap)
            self.assertIsNotNone(bin_type)

    def test_xtce_enumerated_item(self):
        """Test that enumerated items are converted correctly"""
        self.process_config(
            'TELEMETRY TGT1 PKT1 LITTLE_ENDIAN "Test"\n'
            '  APPEND_ITEM ITEM1 8 UINT "Item"\n'
            "    STATE OFF 0\n"
            "    STATE ON 1\n"
        )

        with tempfile.TemporaryDirectory() as output_dir:
            XtceConverter.convert(self.pc.commands, self.pc.telemetry, output_dir)

            xtce_file = os.path.join(output_dir, "TGT1", "cmd_tlm", "tgt1.xtce")
            self.assert_schema_valid(xtce_file)
            tree = etree.parse(xtce_file)
            nsmap = {"xtce": XtceConverter.XTCE_NAMESPACE}

            # Find EnumeratedParameterType
            enum_type = tree.find('.//xtce:EnumeratedParameterType[@name="ITEM1_Type"]', namespaces=nsmap)
            self.assertIsNotNone(enum_type)

            # Find EnumerationList
            enum_list = enum_type.find(".//xtce:EnumerationList", namespaces=nsmap)
            self.assertIsNotNone(enum_list)

            # Find Enumeration elements
            enums = enum_list.findall(".//xtce:Enumeration", namespaces=nsmap)
            self.assertEqual(len(enums), 2)

    def test_xtce_id_comparison_uses_raw_value_for_states(self):
        """ID Comparisons on items with states turn off useCalibratedValue so the value is raw"""
        self.process_config(
            'TELEMETRY TGT1 PKT1 BIG_ENDIAN "Test"\n'
            '  APPEND_ID_ITEM MODE 8 UINT 2 "Mode"\n'
            '    STATE "2" 1\n'
            "    STATE OTHER 2\n"
            'TELEMETRY TGT1 PKT2 BIG_ENDIAN "Test"\n'
            '  APPEND_ID_ITEM ID 8 UINT 1 "Identifier"\n'
        )

        with tempfile.TemporaryDirectory() as output_dir:
            XtceConverter.convert(self.pc.commands, self.pc.telemetry, output_dir)

            xtce_file = os.path.join(output_dir, "TGT1", "cmd_tlm", "tgt1.xtce")
            self.assert_schema_valid(xtce_file)
            tree = etree.parse(xtce_file)
            nsmap = {"xtce": XtceConverter.XTCE_NAMESPACE}

            mode = tree.find('.//xtce:Comparison[@parameterRef="MODE"]', namespaces=nsmap)
            self.assertEqual(mode.get("value"), "2")
            self.assertEqual(mode.get("useCalibratedValue"), "false")

            id_comparison = tree.find('.//xtce:Comparison[@parameterRef="ID"]', namespaces=nsmap)
            self.assertEqual(id_comparison.get("value"), "1")
            self.assertIsNone(id_comparison.get("useCalibratedValue"))

    def test_xtce_command_metadata(self):
        """Test that command metadata is created correctly"""
        self.process_config('COMMAND TGT1 CMD1 LITTLE_ENDIAN "Test"\n  APPEND_PARAMETER PARAM1 8 UINT 0 10 5 "Param"\n')

        with tempfile.TemporaryDirectory() as output_dir:
            XtceConverter.convert(self.pc.commands, self.pc.telemetry, output_dir)

            xtce_file = os.path.join(output_dir, "TGT1", "cmd_tlm", "tgt1.xtce")
            self.assert_schema_valid(xtce_file)
            tree = etree.parse(xtce_file)
            nsmap = {"xtce": XtceConverter.XTCE_NAMESPACE}

            # Find CommandMetaData
            cmd_meta = tree.find(".//xtce:CommandMetaData", namespaces=nsmap)
            self.assertIsNotNone(cmd_meta)

    def test_xtce_argument_type_set(self):
        """Test that ArgumentTypeSet is created correctly"""
        self.process_config('COMMAND TGT1 CMD1 LITTLE_ENDIAN "Test"\n  APPEND_PARAMETER PARAM1 8 UINT 0 10 5 "Param"\n')

        with tempfile.TemporaryDirectory() as output_dir:
            XtceConverter.convert(self.pc.commands, self.pc.telemetry, output_dir)

            xtce_file = os.path.join(output_dir, "TGT1", "cmd_tlm", "tgt1.xtce")
            self.assert_schema_valid(xtce_file)
            tree = etree.parse(xtce_file)
            nsmap = {"xtce": XtceConverter.XTCE_NAMESPACE}

            # Find ArgumentTypeSet
            arg_type_set = tree.find(".//xtce:ArgumentTypeSet", namespaces=nsmap)
            self.assertIsNotNone(arg_type_set)

    def test_xtce_meta_command_set(self):
        """Test that MetaCommandSet is created correctly"""
        self.process_config('COMMAND TGT1 CMD1 LITTLE_ENDIAN "Test"\n  APPEND_PARAMETER PARAM1 8 UINT 0 10 5 "Param"\n')

        with tempfile.TemporaryDirectory() as output_dir:
            XtceConverter.convert(self.pc.commands, self.pc.telemetry, output_dir)

            xtce_file = os.path.join(output_dir, "TGT1", "cmd_tlm", "tgt1.xtce")
            self.assert_schema_valid(xtce_file)
            tree = etree.parse(xtce_file)
            nsmap = {"xtce": XtceConverter.XTCE_NAMESPACE}

            # Find MetaCommandSet
            meta_cmd_set = tree.find(".//xtce:MetaCommandSet", namespaces=nsmap)
            self.assertIsNotNone(meta_cmd_set)

    def test_xtce_includes_packet_description(self):
        """Test that packet descriptions are included in XTCE"""
        self.process_config('TELEMETRY TGT1 PKT1 LITTLE_ENDIAN "Test Description"\n  APPEND_ITEM ITEM1 8 UINT "Item"\n')

        with tempfile.TemporaryDirectory() as output_dir:
            XtceConverter.convert(self.pc.commands, self.pc.telemetry, output_dir)

            xtce_file = os.path.join(output_dir, "TGT1", "cmd_tlm", "tgt1.xtce")
            self.assert_schema_valid(xtce_file)
            tree = etree.parse(xtce_file)
            nsmap = {"xtce": XtceConverter.XTCE_NAMESPACE}

            # Find SequenceContainer with shortDescription
            container = tree.find('.//xtce:SequenceContainer[@name="PKT1"]', namespaces=nsmap)
            self.assertIsNotNone(container)
            self.assertEqual(container.get("shortDescription"), "Test Description")

    def test_packet_config_to_xtce_integration(self):
        """Test integration with PacketConfig.to_xtce()"""
        self.process_config('TELEMETRY TGT1 PKT1 LITTLE_ENDIAN "Test"\n  APPEND_ITEM ITEM1 8 UINT "Item"\n')

        with tempfile.TemporaryDirectory() as output_dir:
            # Call through PacketConfig.to_xtce()
            self.pc.to_xtce(output_dir)

            # Verify file was created
            xtce_file = os.path.join(output_dir, "TGT1", "cmd_tlm", "tgt1.xtce")
            self.assertTrue(os.path.exists(xtce_file))
            self.assert_schema_valid(xtce_file)

    def test_xtce_declares_version_1_3(self):
        """The converter declares XTCE 1.3, matching the Ruby converter"""
        self.assertEqual(XtceConverter.XTCE_NAMESPACE, "http://www.omg.org/spec/XTCE/20250214")

        self.process_config('TELEMETRY TGT1 PKT1 LITTLE_ENDIAN "Test"\n  APPEND_ITEM ITEM1 8 UINT "Item"\n')

        with tempfile.TemporaryDirectory() as output_dir:
            XtceConverter.convert(self.pc.commands, self.pc.telemetry, output_dir)

            xtce_file = os.path.join(output_dir, "TGT1", "cmd_tlm", "tgt1.xtce")
            root = etree.parse(xtce_file).getroot()
            schema_location = root.get(f"{{{XtceConverter.XSI_NAMESPACE}}}schemaLocation")
            self.assertEqual(
                schema_location,
                "http://www.omg.org/spec/XTCE/20250214 https://www.omg.org/spec/XTCE/20250214/SpaceSystem.xsd",
            )
            self.assert_schema_valid(xtce_file)

    def test_xtce_leaves_out_argument_default_outside_xs_long(self):
        """XTCE 1.3 types an integer argument's initialValue as xs:long, so a 64-bit
        unsigned default above the xs:long maximum is left out rather than written invalid.
        """
        self.process_config(
            'COMMAND TGT1 CMDPKT BIG_ENDIAN "Command"\n'
            '  PARAMETER BIG 0 64 UINT MIN MAX MAX "Big"\n'
            '  PARAMETER SMALL 64 8 UINT 0 10 5 "Small"\n'
        )

        with tempfile.TemporaryDirectory() as output_dir:
            XtceConverter.convert(self.pc.commands, self.pc.telemetry, output_dir)
            xtce_file = os.path.join(output_dir, "TGT1", "cmd_tlm", "tgt1.xtce")
            tree = etree.parse(xtce_file)
            nsmap = {"xtce": XtceConverter.XTCE_NAMESPACE}
            big = tree.find('.//xtce:IntegerArgumentType[@name="CMDPKT_BIG_Type"]', namespaces=nsmap)
            self.assertIsNone(big.get("initialValue"))
            small = tree.find('.//xtce:IntegerArgumentType[@name="CMDPKT_SMALL_Type"]', namespaces=nsmap)
            self.assertEqual(small.get("initialValue"), "5")
            # The Argument's initialValue is a string in XTCE 1.3, so it keeps the default
            big_argument = tree.find('.//xtce:Argument[@name="BIG"]', namespaces=nsmap)
            self.assertEqual(big_argument.get("initialValue"), "18446744073709551615")
            small_argument = tree.find('.//xtce:Argument[@name="SMALL"]', namespaces=nsmap)
            self.assertEqual(small_argument.get("initialValue"), "5")
            self.assert_schema_valid(xtce_file)

    def test_xtce_little_endian_byte_order(self):
        """Little endian items larger than a byte set byteOrder on the DataEncoding.

        XTCE 1.2 removed ByteOrderList in favor of the byteOrder attribute.
        """
        self.process_config(
            'TELEMETRY TGT1 PKT1 LITTLE_ENDIAN "Test"\n'
            '  APPEND_ITEM ITEM1 16 UINT "Integer"\n'
            '  APPEND_ITEM ITEM2 32 FLOAT "Float"\n'
            '  APPEND_ITEM ITEM3 16 UINT "Enumerated"\n'
            "    STATE OFF 0\n"
        )

        with tempfile.TemporaryDirectory() as output_dir:
            XtceConverter.convert(self.pc.commands, self.pc.telemetry, output_dir)

            xtce_file = os.path.join(output_dir, "TGT1", "cmd_tlm", "tgt1.xtce")
            self.assert_schema_valid(xtce_file)
            tree = etree.parse(xtce_file)
            nsmap = {"xtce": XtceConverter.XTCE_NAMESPACE}

            # ByteOrderList does not exist in XTCE 1.2
            self.assertEqual(tree.findall(".//xtce:ByteOrderList", namespaces=nsmap), [])

            for type_name, encoding_name, item_name in [
                ("IntegerParameterType", "IntegerDataEncoding", "ITEM1_Type"),
                ("FloatParameterType", "FloatDataEncoding", "ITEM2_Type"),
                ("EnumeratedParameterType", "IntegerDataEncoding", "ITEM3_Type"),
            ]:
                item_type = tree.find(f'.//xtce:{type_name}[@name="{item_name}"]', namespaces=nsmap)
                encoding = item_type.find(f"xtce:{encoding_name}", namespaces=nsmap)
                self.assertEqual(encoding.get("byteOrder"), "leastSignificantByteFirst", item_name)

    def test_xtce_big_endian_omits_byte_order(self):
        """Big endian and single byte items omit byteOrder (mostSignificantByteFirst is the default)"""
        self.process_config(
            'TELEMETRY TGT1 PKT1 BIG_ENDIAN "Test"\n'
            '  APPEND_ITEM ITEM1 16 UINT "Big endian"\n'
            'TELEMETRY TGT1 PKT2 LITTLE_ENDIAN "Test"\n'
            '  APPEND_ITEM ITEM2 8 UINT "Single byte little endian"\n'
        )

        with tempfile.TemporaryDirectory() as output_dir:
            XtceConverter.convert(self.pc.commands, self.pc.telemetry, output_dir)

            xtce_file = os.path.join(output_dir, "TGT1", "cmd_tlm", "tgt1.xtce")
            self.assert_schema_valid(xtce_file)
            tree = etree.parse(xtce_file)
            nsmap = {"xtce": XtceConverter.XTCE_NAMESPACE}

            for item_name in ["ITEM1_Type", "ITEM2_Type"]:
                item_type = tree.find(f'.//xtce:IntegerParameterType[@name="{item_name}"]', namespaces=nsmap)
                encoding = item_type.find("xtce:IntegerDataEncoding", namespaces=nsmap)
                self.assertIsNone(encoding.get("byteOrder"), item_name)

    def test_xtce_signed_integer_encoding(self):
        """Signed integers use the XTCE 1.2 twosComplement spelling"""
        self.process_config('TELEMETRY TGT1 PKT1 BIG_ENDIAN "Test"\n  APPEND_ITEM ITEM1 16 INT "Item"\n')

        with tempfile.TemporaryDirectory() as output_dir:
            XtceConverter.convert(self.pc.commands, self.pc.telemetry, output_dir)

            xtce_file = os.path.join(output_dir, "TGT1", "cmd_tlm", "tgt1.xtce")
            self.assert_schema_valid(xtce_file)
            tree = etree.parse(xtce_file)
            nsmap = {"xtce": XtceConverter.XTCE_NAMESPACE}

            encoding = tree.find(
                './/xtce:IntegerParameterType[@name="ITEM1_Type"]/xtce:IntegerDataEncoding', namespaces=nsmap
            )
            self.assertEqual(encoding.get("encoding"), "twosComplement")

    def test_xtce_array_type_dimension_list(self):
        """Array types use a DimensionList instead of the 1.0 numberOfDimensions attribute"""
        self.process_config(
            'TELEMETRY TGT1 PKT1 BIG_ENDIAN "Test"\n'
            '  ARRAY_ITEM ARRAY_ITEM 0 8 UINT 80 "Array"\n'
            'COMMAND TGT1 CMD1 BIG_ENDIAN "Test"\n'
            '  ARRAY_PARAMETER CMD_ARRAY 0 64 FLOAT 640 "Array"\n'
        )

        with tempfile.TemporaryDirectory() as output_dir:
            XtceConverter.convert(self.pc.commands, self.pc.telemetry, output_dir)

            xtce_file = os.path.join(output_dir, "TGT1", "cmd_tlm", "tgt1.xtce")
            self.assert_schema_valid(xtce_file)
            tree = etree.parse(xtce_file)
            nsmap = {"xtce": XtceConverter.XTCE_NAMESPACE}

            # Both arrays hold 10 elements (80 bits of 8, 640 bits of 64), so the
            # inclusive ending index is 9. The single Dimension is what makes the array
            # one-dimensional; the indices give that dimension's length.
            # Argument types are named for their command
            for type_name, item_name in [
                ("ArrayParameterType", "ARRAY_ITEM"),
                ("ArrayArgumentType", "CMD1_CMD_ARRAY"),
            ]:
                array_type = tree.find(f'.//xtce:{type_name}[@name="{item_name}_ArrayType"]', namespaces=nsmap)
                self.assertIsNotNone(array_type, item_name)
                self.assertEqual(array_type.get("arrayTypeRef"), f"{item_name}_Type")
                self.assertIsNone(array_type.get("numberOfDimensions"), item_name)
                dimensions = array_type.findall("xtce:DimensionList/xtce:Dimension", namespaces=nsmap)
                self.assertEqual(len(dimensions), 1, item_name)
                start = dimensions[0].find("xtce:StartingIndex/xtce:FixedValue", namespaces=nsmap)
                end = dimensions[0].find("xtce:EndingIndex/xtce:FixedValue", namespaces=nsmap)
                self.assertEqual(start.text, "0")
                self.assertEqual(end.text, "9", item_name)

    def test_xtce_array_ref_entries(self):
        """Whole fixed command arrays use their type dimensions; other arrays keep entry dimensions"""
        self.process_config(
            'TELEMETRY TGT1 PKT1 BIG_ENDIAN "Test"\n'
            '  ID_ITEM OPCODE 0 8 UINT 1 "Opcode"\n'
            '  ARRAY_ITEM ARRAY_ITEM 8 8 UINT 80 "Array"\n'
            'COMMAND TGT1 CMD1 BIG_ENDIAN "Test"\n'
            '  ARRAY_PARAMETER CMD_ARRAY 0 64 FLOAT 640 "Array"\n'
            'COMMAND TGT1 CMD2 BIG_ENDIAN "Variable count"\n'
            "  APPEND_PARAMETER COUNT 8 UINT 0 255 1\n"
            "  APPEND_ARRAY_PARAMETER SAMPLES 16 UINT 0\n"
            "    VARIABLE_BIT_SIZE COUNT 16\n"
        )

        with tempfile.TemporaryDirectory() as output_dir:
            XtceConverter.convert(self.pc.commands, self.pc.telemetry, output_dir)

            xtce_file = os.path.join(output_dir, "TGT1", "cmd_tlm", "tgt1.xtce")
            self.assert_schema_valid(xtce_file)
            tree = etree.parse(xtce_file)
            nsmap = {"xtce": XtceConverter.XTCE_NAMESPACE}

            arg_entry = tree.find('.//xtce:ArgumentRefEntry[@argumentRef="CMD_ARRAY"]', namespaces=nsmap)
            self.assertIsNotNone(arg_entry)
            self.assertIsNone(arg_entry.find("xtce:DimensionList", namespaces=nsmap))
            self.assertIsNone(tree.find('.//xtce:ArrayArgumentRefEntry[@argumentRef="CMD_ARRAY"]', namespaces=nsmap))

            dynamic = tree.find('.//xtce:ArrayArgumentRefEntry[@argumentRef="SAMPLES"]', namespaces=nsmap)
            self.assertIsNotNone(dynamic)
            self.assertIsNotNone(dynamic.find(".//xtce:EndingIndex/xtce:DynamicValue", namespaces=nsmap))

            param_entry = tree.find(".//xtce:ArrayParameterRefEntry", namespaces=nsmap)
            self.assertIsNotNone(param_entry)
            self.assertEqual(param_entry.get("parameterRef"), "ARRAY_ITEM")

    def test_converter_overwrites_existing_file(self):
        """Converting twice into the same directory replaces the existing file"""
        self.process_config('TELEMETRY TGT1 PKT1 BIG_ENDIAN "Test"\n  APPEND_ITEM ITEM1 8 UINT "Item"\n')

        with tempfile.TemporaryDirectory() as output_dir:
            XtceConverter.convert(self.pc.commands, self.pc.telemetry, output_dir)
            xtce_file = os.path.join(output_dir, "TGT1", "cmd_tlm", "tgt1.xtce")
            first = os.path.getsize(xtce_file)

            XtceConverter.convert(self.pc.commands, self.pc.telemetry, output_dir)
            self.assertTrue(os.path.exists(xtce_file))
            self.assertEqual(os.path.getsize(xtce_file), first)
            self.assert_schema_valid(xtce_file)

    def test_xtce_duplicate_item_names(self):
        """An item name appearing in multiple packets produces a single type"""
        self.process_config(
            'TELEMETRY TGT1 PKT1 BIG_ENDIAN "Test"\n'
            '  APPEND_ITEM SHARED 8 UINT "Shared"\n'
            'TELEMETRY TGT1 PKT2 BIG_ENDIAN "Test"\n'
            '  APPEND_ITEM SHARED 8 UINT "Shared"\n'
        )

        with tempfile.TemporaryDirectory() as output_dir:
            XtceConverter.convert(self.pc.commands, self.pc.telemetry, output_dir)

            xtce_file = os.path.join(output_dir, "TGT1", "cmd_tlm", "tgt1.xtce")
            self.assert_schema_valid(xtce_file)
            tree = etree.parse(xtce_file)
            nsmap = {"xtce": XtceConverter.XTCE_NAMESPACE}

            types = tree.findall('.//xtce:IntegerParameterType[@name="SHARED_Type"]', namespaces=nsmap)
            self.assertEqual(len(types), 1)

    def test_xtce_unpacked_items_have_fixed_locations(self):
        """Items in a packet with gaps get LocationInContainerInBits entries"""
        self.process_config(
            'TELEMETRY TGT1 PKT1 BIG_ENDIAN "Test"\n'
            '  ITEM ITEM1 0 8 UINT "Item"\n'
            '  ITEM ITEM2 16 8 UINT "Item after a gap"\n'
            '  ARRAY_ITEM ARRAY_ITEM 32 8 UINT 16 "Array after a gap"\n'
            '  ITEM PADDING 48 16 UINT "Padding so TRAILER does not overlap"\n'
            '  ITEM TRAILER -16 16 UINT "Item relative to the end of the packet"\n'
        )

        with tempfile.TemporaryDirectory() as output_dir:
            XtceConverter.convert(self.pc.commands, self.pc.telemetry, output_dir)

            xtce_file = os.path.join(output_dir, "TGT1", "cmd_tlm", "tgt1.xtce")
            self.assert_schema_valid(xtce_file)
            tree = etree.parse(xtce_file)
            nsmap = {"xtce": XtceConverter.XTCE_NAMESPACE}

            entry = tree.find('.//xtce:ParameterRefEntry[@parameterRef="ITEM2"]', namespaces=nsmap)
            location = entry.find("xtce:LocationInContainerInBits", namespaces=nsmap)
            self.assertEqual(location.get("referenceLocation"), "containerStart")
            self.assertEqual(location.find("xtce:FixedValue", namespaces=nsmap).text, "16")

            array_entry = tree.find('.//xtce:ArrayParameterRefEntry[@parameterRef="ARRAY_ITEM"]', namespaces=nsmap)
            array_location = array_entry.find("xtce:LocationInContainerInBits", namespaces=nsmap)
            self.assertEqual(array_location.find("xtce:FixedValue", namespaces=nsmap).text, "32")

            trailer = tree.find('.//xtce:ParameterRefEntry[@parameterRef="TRAILER"]', namespaces=nsmap)
            trailer_location = trailer.find("xtce:LocationInContainerInBits", namespaces=nsmap)
            self.assertEqual(trailer_location.get("referenceLocation"), "containerEnd")
            self.assertEqual(trailer_location.find("xtce:FixedValue", namespaces=nsmap).text, "16")

    def test_xtce_derived_type_raises(self):
        """DERIVED items cannot be represented in XTCE"""
        self.process_config(
            'TELEMETRY TGT1 PKT1 BIG_ENDIAN "Test"\n'
            '  APPEND_ITEM ITEM1 8 UINT "Item"\n'
            '  ITEM DERIVED_ITEM 0 0 DERIVED "Derived"\n'
        )
        packet = self.pc.telemetry["TGT1"]["PKT1"]
        derived = packet.get_item("DERIVED_ITEM")
        converter = XtceConverter({}, {}, tempfile.mkdtemp())
        root = etree.Element("root")

        with self.assertRaisesRegex(ValueError, "DERIVED data type not supported in XTCE"):
            converter._to_xtce_type(derived, "Parameter", root, "DERIVED_ITEM")

    def test_xtce_enumerated_initial_value_and_any_state(self):
        """Enumerated defaults use the state name and the special ANY state is skipped"""
        self.process_config(
            'COMMAND TGT1 CMD1 BIG_ENDIAN "Test"\n'
            '  APPEND_PARAMETER PARAM1 8 UINT 0 2 1 "Param"\n'
            "    STATE OFF 0\n"
            "    STATE ON 1\n"
            "    STATE UNKNOWN ANY\n"
        )

        with tempfile.TemporaryDirectory() as output_dir:
            XtceConverter.convert(self.pc.commands, self.pc.telemetry, output_dir)

            xtce_file = os.path.join(output_dir, "TGT1", "cmd_tlm", "tgt1.xtce")
            self.assert_schema_valid(xtce_file)
            tree = etree.parse(xtce_file)
            nsmap = {"xtce": XtceConverter.XTCE_NAMESPACE}

            enum_type = tree.find('.//xtce:EnumeratedArgumentType[@name="CMD1_PARAM1_Type"]', namespaces=nsmap)
            self.assertEqual(enum_type.get("initialValue"), "ON")
            labels = [e.get("label") for e in enum_type.findall(".//xtce:Enumeration", namespaces=nsmap)]
            self.assertEqual(labels, ["OFF", "ON"])

    def test_xtce_polynomial_conversion(self):
        """Items with a polynomial conversion become float types with a calibrator"""
        self.process_config(
            'TELEMETRY TGT1 PKT1 BIG_ENDIAN "Test"\n'
            '  APPEND_ITEM ITEM1 16 UINT "Integer with conversion"\n'
            "    POLY_READ_CONVERSION 10.0 0.5\n"
            '  APPEND_ITEM ITEM2 32 FLOAT "Float with conversion"\n'
            "    POLY_READ_CONVERSION 1.0 2.0\n"
        )

        with tempfile.TemporaryDirectory() as output_dir:
            XtceConverter.convert(self.pc.commands, self.pc.telemetry, output_dir)

            xtce_file = os.path.join(output_dir, "TGT1", "cmd_tlm", "tgt1.xtce")
            self.assert_schema_valid(xtce_file)
            tree = etree.parse(xtce_file)
            nsmap = {"xtce": XtceConverter.XTCE_NAMESPACE}

            # An integer with a polynomial conversion is exported as a float type
            int_type = tree.find('.//xtce:FloatParameterType[@name="ITEM1_Type"]', namespaces=nsmap)
            self.assertIsNotNone(int_type)
            terms = int_type.findall(
                "xtce:IntegerDataEncoding/xtce:DefaultCalibrator/xtce:PolynomialCalibrator/xtce:Term",
                namespaces=nsmap,
            )
            self.assertEqual([t.get("coefficient") for t in terms], ["10.0", "0.5"])

            float_type = tree.find('.//xtce:FloatParameterType[@name="ITEM2_Type"]', namespaces=nsmap)
            float_terms = float_type.findall(
                "xtce:FloatDataEncoding/xtce:DefaultCalibrator/xtce:PolynomialCalibrator/xtce:Term",
                namespaces=nsmap,
            )
            self.assertEqual([t.get("exponent") for t in float_terms], ["0", "1"])

    def test_xtce_valid_range_and_defaults(self):
        """Command parameter ranges become ValidRange and defaults become initialValue"""
        self.process_config(
            'COMMAND TGT1 CMD1 BIG_ENDIAN "Test"\n'
            '  APPEND_PARAMETER INT_PARAM 16 INT -100 100 5 "Int"\n'
            '  APPEND_PARAMETER FLOAT_PARAM 32 FLOAT -1.5 1.5 0.5 "Float"\n'
        )

        with tempfile.TemporaryDirectory() as output_dir:
            XtceConverter.convert(self.pc.commands, self.pc.telemetry, output_dir)

            xtce_file = os.path.join(output_dir, "TGT1", "cmd_tlm", "tgt1.xtce")
            self.assert_schema_valid(xtce_file)
            tree = etree.parse(xtce_file)
            nsmap = {"xtce": XtceConverter.XTCE_NAMESPACE}

            # Arguments wrap the range in a ValidRangeSet per the XTCE schema
            int_type = tree.find('.//xtce:IntegerArgumentType[@name="CMD1_INT_PARAM_Type"]', namespaces=nsmap)
            self.assertEqual(int_type.get("initialValue"), "5")
            int_range = int_type.find("xtce:ValidRangeSet/xtce:ValidRange", namespaces=nsmap)
            self.assertEqual(int_range.get("minInclusive"), "-100")
            self.assertEqual(int_range.get("maxInclusive"), "100")

            float_type = tree.find('.//xtce:FloatArgumentType[@name="CMD1_FLOAT_PARAM_Type"]', namespaces=nsmap)
            self.assertEqual(float_type.get("initialValue"), "0.5")
            self.assertIsNotNone(float_type.find("xtce:ValidRangeSet/xtce:ValidRange", namespaces=nsmap))

    def test_xtce_string_and_binary_defaults(self):
        """String and binary defaults are exported as initialValue"""
        self.process_config(
            'COMMAND TGT1 CMD1 BIG_ENDIAN "Test"\n'
            '  APPEND_PARAMETER STR_PARAM 32 STRING "DEAD" "Printable string"\n'
            '  APPEND_PARAMETER BIN_PARAM 32 BLOCK 0xDEADBEEF "Binary"\n'
            '  APPEND_PARAMETER PRINTABLE_PARAM 32 STRING 0x44454144 "String given as printable bytes"\n'
            '  APPEND_PARAMETER UNPRINTABLE_PARAM 16 STRING 0xDEAD "String given as unprintable bytes"\n'
        )

        with tempfile.TemporaryDirectory() as output_dir:
            XtceConverter.convert(self.pc.commands, self.pc.telemetry, output_dir)

            xtce_file = os.path.join(output_dir, "TGT1", "cmd_tlm", "tgt1.xtce")
            self.assert_schema_valid(xtce_file)
            tree = etree.parse(xtce_file)
            nsmap = {"xtce": XtceConverter.XTCE_NAMESPACE}

            # String initialValue is the value itself. Quoting it would make the quotes
            # part of the default for every reader but our own importer.
            str_type = tree.find('.//xtce:StringArgumentType[@name="CMD1_STR_PARAM_Type"]', namespaces=nsmap)
            self.assertEqual(str_type.get("initialValue"), "DEAD")

            # Binary initialValue is xs:hexBinary: raw hex digits, no 0x prefix, upper
            # case (hexBinary's canonical form, and what the Ruby converter writes)
            bin_type = tree.find('.//xtce:BinaryArgumentType[@name="CMD1_BIN_PARAM_Type"]', namespaces=nsmap)
            self.assertEqual(bin_type.get("initialValue"), "DEADBEEF")

            # A string default given as printable bytes round trips as text
            printable = tree.find('.//xtce:StringArgumentType[@name="CMD1_PRINTABLE_PARAM_Type"]', namespaces=nsmap)
            self.assertEqual(printable.get("initialValue"), "DEAD")

            # A string default that isn't printable falls back to a hex literal
            unprintable = tree.find('.//xtce:StringArgumentType[@name="CMD1_UNPRINTABLE_PARAM_Type"]', namespaces=nsmap)
            self.assertEqual(unprintable.get("initialValue"), "0xDEAD")

    def test_xtce_unrepresentable_default_is_skipped(self):
        """A default that cannot be rendered is omitted rather than raising"""

        class BadDefault:
            def __str__(self):
                raise RuntimeError("cannot render")

            def __bool__(self):
                return True

        self.process_config(
            'COMMAND TGT1 CMD1 BIG_ENDIAN "Test"\n  APPEND_PARAMETER STR_PARAM 32 STRING "DEAD" "Str"\n'
        )
        item = self.pc.commands["TGT1"]["CMD1"].get_item("STR_PARAM")
        item.default = BadDefault()

        converter = XtceConverter({}, {}, tempfile.mkdtemp())
        root = etree.Element("root")
        converter._to_xtce_string(item, "Argument", root, "String", "CMD_ITEM")

        self.assertIsNone(root[0].get("initialValue"))

    def test_xtce_valid_range_skipped_when_unrepresentable(self):
        """An integer range wider than xs:long is skipped, a wide float range is not"""
        self.process_config(
            'COMMAND TGT1 CMD1 BIG_ENDIAN "Test"\n'
            '  APPEND_PARAMETER FLOAT_PARAM 64 FLOAT MIN MAX 0.0 "Float"\n'
            '  APPEND_PARAMETER UINT_PARAM 64 UINT MIN MAX 0 "Uint"\n'
        )

        with tempfile.TemporaryDirectory() as output_dir:
            XtceConverter.convert(self.pc.commands, self.pc.telemetry, output_dir)

            xtce_file = os.path.join(output_dir, "TGT1", "cmd_tlm", "tgt1.xtce")
            self.assert_schema_valid(xtce_file)
            tree = etree.parse(xtce_file)
            nsmap = {"xtce": XtceConverter.XTCE_NAMESPACE}

            # A full 64 bit UINT range exceeds IntegerRangeType's xs:long bounds, so
            # emitting it would be schema invalid
            uint_type = tree.find('.//xtce:IntegerArgumentType[@name="CMD1_UINT_PARAM_Type"]', namespaces=nsmap)
            self.assertIsNone(uint_type.find("xtce:ValidRangeSet", namespaces=nsmap))

            # FloatRangeType is xs:double, so even the FLOAT MIN / MAX defaults fit
            float_type = tree.find('.//xtce:FloatArgumentType[@name="CMD1_FLOAT_PARAM_Type"]', namespaces=nsmap)
            float_range = float_type.find("xtce:ValidRangeSet/xtce:ValidRange", namespaces=nsmap)
            self.assertIsNotNone(float_range)
            self.assertEqual(float(float_range.get("minInclusive")), -sys.float_info.max)
            self.assertEqual(float(float_range.get("maxInclusive")), sys.float_info.max)

    def test_xtce_valid_range_skipped_when_not_finite(self):
        """A non-finite float range has no valid xs:double form, so it is skipped"""
        self.process_config('COMMAND TGT1 CMD1 BIG_ENDIAN "Test"\n  APPEND_PARAMETER F 64 FLOAT 0.0 1.0 0.0 "F"\n')
        item = self.pc.commands["TGT1"]["CMD1"].get_item("F")
        item.minimum = float("-inf")
        item.maximum = float("inf")

        converter = XtceConverter({}, {}, tempfile.mkdtemp())
        root = etree.Element("root")
        converter._to_xtce_valid_range(item, "Argument", root)

        self.assertEqual(len(root), 0)

    def test_xtce_parameter_valid_range_is_not_wrapped(self):
        """Parameters emit a bare ValidRange while arguments use a ValidRangeSet"""
        self.process_config('TELEMETRY TGT1 PKT1 BIG_ENDIAN "Test"\n  APPEND_ITEM ITEM1 16 INT "Item"\n')
        item = self.pc.telemetry["TGT1"]["PKT1"].get_item("ITEM1")
        item.minimum = -10
        item.maximum = 10

        converter = XtceConverter({}, {}, tempfile.mkdtemp())
        root = etree.Element("root")
        converter._to_xtce_valid_range(item, "Parameter", root)

        self.assertEqual(len(root), 1)
        self.assertEqual(root[0].tag, f"{{{XtceConverter.XTCE_NAMESPACE}}}ValidRange")
        self.assertEqual(root[0].get("minInclusive"), "-10")
        self.assertEqual(root[0].get("maxInclusive"), "10")

    def test_xtce_units_and_limits(self):
        """Units and DEFAULT limits are exported"""
        self.process_config(
            'TELEMETRY TGT1 PKT1 BIG_ENDIAN "Test"\n'
            '  APPEND_ITEM ITEM1 32 FLOAT "Item"\n'
            "    UNITS Celsius C\n"
            "    LIMITS DEFAULT 1 ENABLED -80.0 -70.0 60.0 80.0\n"
        )

        with tempfile.TemporaryDirectory() as output_dir:
            XtceConverter.convert(self.pc.commands, self.pc.telemetry, output_dir)

            xtce_file = os.path.join(output_dir, "TGT1", "cmd_tlm", "tgt1.xtce")
            self.assert_schema_valid(xtce_file)
            tree = etree.parse(xtce_file)
            nsmap = {"xtce": XtceConverter.XTCE_NAMESPACE}

            float_type = tree.find('.//xtce:FloatParameterType[@name="ITEM1_Type"]', namespaces=nsmap)
            unit = float_type.find("xtce:UnitSet/xtce:Unit", namespaces=nsmap)
            self.assertEqual(unit.text, "C")
            self.assertEqual(unit.get("description"), "Celsius")

            warning = float_type.find("xtce:DefaultAlarm/xtce:StaticAlarmRanges/xtce:WarningRange", namespaces=nsmap)
            self.assertEqual(warning.get("minInclusive"), "-70.0")
            self.assertEqual(warning.get("maxInclusive"), "60.0")
            critical = float_type.find("xtce:DefaultAlarm/xtce:StaticAlarmRanges/xtce:CriticalRange", namespaces=nsmap)
            self.assertEqual(critical.get("minInclusive"), "-80.0")
            self.assertEqual(critical.get("maxInclusive"), "80.0")

    def test_xtce_abstract_meta_command_only_with_id_items(self):
        """The abstract MetaCommand exists to carry ArgumentAssignments for ID items"""
        self.process_config(
            'COMMAND TGT1 WITHID BIG_ENDIAN "Has an ID"\n'
            '  APPEND_ID_PARAMETER OPCODE 8 UINT 7 7 7 "Opcode"\n'
            '  APPEND_PARAMETER VAL 16 UINT 0 100 5 "Val"\n'
            'COMMAND TGT1 NOID BIG_ENDIAN "No ID"\n'
            '  APPEND_PARAMETER VAL 16 UINT 0 100 5 "Val"\n'
        )

        with tempfile.TemporaryDirectory() as output_dir:
            XtceConverter.convert(self.pc.commands, self.pc.telemetry, output_dir)

            xtce_file = os.path.join(output_dir, "TGT1", "cmd_tlm", "tgt1.xtce")
            self.assert_schema_valid(xtce_file)
            tree = etree.parse(xtce_file)
            nsmap = {"xtce": XtceConverter.XTCE_NAMESPACE}

            self.assertIsNotNone(tree.find('.//xtce:MetaCommand[@name="WITHID_Base"]', namespaces=nsmap))
            assignment = tree.find(
                './/xtce:MetaCommand[@name="WITHID"]/xtce:BaseMetaCommand'
                "/xtce:ArgumentAssignmentList/xtce:ArgumentAssignment",
                namespaces=nsmap,
            )
            self.assertEqual(assignment.get("argumentName"), "OPCODE")
            self.assertEqual(assignment.get("argumentValue"), "7")

            # No ID items, so no abstract command and the arguments and entries are on
            # the concrete one
            self.assertIsNone(tree.find('.//xtce:MetaCommand[@name="NOID_Base"]', namespaces=nsmap))
            no_id = tree.find('.//xtce:MetaCommand[@name="NOID"]', namespaces=nsmap)
            self.assertIsNone(no_id.find("xtce:BaseMetaCommand", namespaces=nsmap))
            self.assertIsNotNone(no_id.find('xtce:ArgumentList/xtce:Argument[@name="VAL"]', namespaces=nsmap))
            self.assertIsNotNone(no_id.find("xtce:CommandContainer/xtce:EntryList", namespaces=nsmap))

    def test_xtce_valid_range_comes_before_limits(self):
        """An item with both a range and limits emits ValidRange before DefaultAlarm.

        ValidRange is on the base {Integer,Float}DataType and DefaultAlarm on the
        extending {Integer,Float}ParameterType, so the XSD rejects the other order.
        An item imported from XTCE carries both.
        """
        self.process_config(
            'TELEMETRY TGT1 PKT1 BIG_ENDIAN "Test"\n'
            '  APPEND_ID_ITEM ID 8 UINT 1 "Id"\n'
            '  APPEND_ITEM INTVAL 16 UINT "Int"\n'
            "    LIMITS DEFAULT 1 ENABLED 1 2 8 9\n"
            '  APPEND_ITEM FLTVAL 32 FLOAT "Float"\n'
            "    LIMITS DEFAULT 1 ENABLED 1.0 2.0 8.0 9.0\n"
        )
        packet = self.pc.telemetry["TGT1"]["PKT1"]
        packet.get_item("INTVAL").minimum = 0
        packet.get_item("INTVAL").maximum = 100
        packet.get_item("FLTVAL").minimum = 0.0
        packet.get_item("FLTVAL").maximum = 100.0

        with tempfile.TemporaryDirectory() as output_dir:
            XtceConverter.convert(self.pc.commands, self.pc.telemetry, output_dir)

            xtce_file = os.path.join(output_dir, "TGT1", "cmd_tlm", "tgt1.xtce")
            self.assert_schema_valid(xtce_file)
            tree = etree.parse(xtce_file)
            nsmap = {"xtce": XtceConverter.XTCE_NAMESPACE}

            for type_name in ('IntegerParameterType[@name="INTVAL_Type"]', 'FloatParameterType[@name="FLTVAL_Type"]'):
                item_type = tree.find(f".//xtce:{type_name}", namespaces=nsmap)
                tags = [etree.QName(child).localname for child in item_type]
                self.assertLess(tags.index("ValidRange"), tags.index("DefaultAlarm"))

    def test_xtce_string_default_starting_with_0x_is_escaped(self):
        """A STRING default that starts with 0x goes out as a hex escape.

        Written as itself it would come back from the importer as the bytes it spells,
        so it uses the same escape as a non printable default.
        """
        self.process_config(
            'COMMAND TGT1 CMD1 BIG_ENDIAN "Test"\n'
            '  APPEND_ID_PARAMETER OPCODE 8 UINT 1 1 1 "Opcode"\n'
            '  APPEND_PARAMETER STR 48 STRING "0xABCD" "Hex looking string"\n'
            '  APPEND_PARAMETER STR2 40 STRING "HELLO" "Plain string"\n'
        )

        with tempfile.TemporaryDirectory() as output_dir:
            XtceConverter.convert(self.pc.commands, self.pc.telemetry, output_dir)

            xtce_file = os.path.join(output_dir, "TGT1", "cmd_tlm", "tgt1.xtce")
            self.assert_schema_valid(xtce_file)
            tree = etree.parse(xtce_file)
            nsmap = {"xtce": XtceConverter.XTCE_NAMESPACE}

            escaped = tree.find('.//xtce:StringArgumentType[@name="CMD1_STR_Type"]', namespaces=nsmap)
            self.assertEqual(escaped.get("initialValue"), "0x" + b"0xABCD".hex().upper())
            plain = tree.find('.//xtce:StringArgumentType[@name="CMD1_STR2_Type"]', namespaces=nsmap)
            self.assertEqual(plain.get("initialValue"), "HELLO")

    def test_xtce_validates_against_schema(self):
        """Generated XTCE validates against the OMG XTCE 1.3 schema.

        Exercises little-endian multi-byte integer/float, an enumeration, a string,
        and both telemetry and command array items so the byteOrder attribute and
        Array{Parameter,Argument}RefEntry references are covered.
        """
        self.process_config(
            'TELEMETRY TGT1 TLMPKT BIG_ENDIAN "Telemetry"\n'
            '  ID_ITEM OPCODE 0 8 UINT 1 "Opcode"\n'
            '  ITEM UNSIGNED 8 16 UINT "Unsigned"\n'
            "    STATE FALSE 0\n"
            "    STATE TRUE 1\n"
            '  ITEM FLOATER 24 32 FLOAT "Float"\n'
            "    POLY_READ_CONVERSION 10.0 0.5\n"
            '  ITEM STR 56 32 STRING "String"\n'
            '  ARRAY_ITEM ARRAY_ITEM 88 8 UINT 80 "Array"\n'
            'COMMAND TGT1 CMDPKT LITTLE_ENDIAN "Command"\n'
            '  ID_PARAMETER OPCODE 0 16 UINT 0 0 0 "Opcode"\n'
            '  PARAMETER CMD_SIGNED 16 16 INT -100 100 0 "Signed"\n'
            '  ARRAY_PARAMETER CMD_ARRAY 32 64 FLOAT 640 "Array of 10 64bit floats"\n'
        )

        with tempfile.TemporaryDirectory() as output_dir:
            XtceConverter.convert(self.pc.commands, self.pc.telemetry, output_dir)
            xtce_file = os.path.join(output_dir, "TGT1", "cmd_tlm", "tgt1.xtce")
            self.assert_schema_valid(xtce_file)

    # Every COSMOS feature here either maps to XTCE or is carried in COSMOS AncillaryData
    ROUND_TRIP_CONFIG = (
        'TELEMETRY TGT1 PKT BIG_ENDIAN "pkt"\n'
        '  APPEND_ID_ITEM ID 8 UINT 1 "id"\n'
        '  APPEND_ITEM LEN 8 UINT "length"\n'
        '  APPEND_ITEM VAR 0 BLOCK "variable block"\n'
        "    VARIABLE_BIT_SIZE LEN\n"
        '  APPEND_ITEM SLEN 16 UINT "string length"\n'
        '  APPEND_ITEM VSTR 0 STRING "variable string"\n'
        "    VARIABLE_BIT_SIZE SLEN 8 16\n"
        '  APPEND_ITEM COUNT 8 UINT "array count"\n'
        '  APPEND_ARRAY_ITEM ARR 16 UINT 0 "variable array"\n'
        "    VARIABLE_BIT_SIZE COUNT 16\n"
        '  APPEND_ITEM TEMP 16 UINT "temp"\n'
        "    SEG_POLY_READ_CONVERSION 0 0 1\n"
        "    SEG_POLY_READ_CONVERSION 100 50 2\n"
        '    FORMAT_STRING "%0.2f"\n'
        "    LIMITS DEFAULT 3 ENABLED 10 20 80 90 40 60\n"
        "    LIMITS COLD 3 ENABLED 0 5 50 60\n"
        '  APPEND_ITEM VOLTS 16 INT "volts"\n'
        "    POLY_READ_CONVERSION 1.5 0.25\n"
        '    FORMAT_STRING "%.3f"\n'
        "    LIMITS DEFAULT 1 DISABLED -10 -5 5 10\n"
        '  APPEND_ITEM HEX 16 UINT "hex"\n'
        '    FORMAT_STRING "0x%04x"\n'
        '  APPEND_ITEM MODE 8 UINT "mode"\n'
        "    STATE SAFE 0 GREEN\n"
        "    STATE WARN 1 YELLOW\n"
        "    STATE BAD 2 RED\n"
        '  APPEND_ITEM SECS 32 UINT "time"\n'
        "    READ_CONVERSION openc3/conversions/unix_time_conversion.py SECS\n"
        'COMMAND TGT1 CMD BIG_ENDIAN "cmd"\n'
        '  APPEND_ID_PARAMETER OP 8 UINT 1 1 1 "op"\n'
        '  APPEND_PARAMETER FIRE 8 UINT 0 2 0 "fire"\n'
        "    STATE NO 0\n"
        '    STATE YES 1 HAZARDOUS "Really fire?"\n'
        "    STATE QUIET 2 DISABLE_MESSAGES\n"
        '  APPEND_PARAMETER GAIN 16 UINT 0 1000 0 "gain"\n'
        "    SEG_POLY_WRITE_CONVERSION 0 0 1\n"
        "    SEG_POLY_WRITE_CONVERSION 10 5 2\n"
        '  APPEND_PARAMETER NLEN 8 UINT 0 255 0 "name length"\n'
        '  APPEND_PARAMETER NAME 0 STRING "" "name"\n'
        "    VARIABLE_BIT_SIZE NLEN\n"
        '  HAZARDOUS "Dangerous command"\n'
        'COMMAND TGT1 RCMD BIG_ENDIAN "restricted cmd"\n'
        '  APPEND_ID_PARAMETER OP 8 UINT 2 2 2 "op"\n'
        "  RESTRICTED\n"
    )

    def export_xtce(self, config):
        """Process a config, export it, check it against the schema and return its text."""
        self.process_config(config)
        output_dir = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, output_dir)
        XtceConverter.convert(self.pc.commands, self.pc.telemetry, output_dir)
        xtce_file = os.path.join(output_dir, "TGT1", "cmd_tlm", "tgt1.xtce")
        self.assert_schema_valid(xtce_file)
        with open(xtce_file) as file:
            return file.read()

    def test_xtce_writes_cosmos_features_xtce_can_express(self):
        """COSMOS features with an XTCE form are written as XTCE"""
        xml = self.export_xtce(self.ROUND_TRIP_CONFIG)
        self.assertIn(
            '<xtce:DefaultSignificance consequenceLevel="critical" reasonForWarning="Dangerous command"/>', xml
        )
        self.assertIn('<xtce:DefaultSignificance consequenceLevel="vital"/>', xml)
        self.assertIn('<xtce:EnumerationAlarm alarmLevel="critical" enumerationLabel="BAD"/>', xml)
        self.assertIn('<xtce:DefaultAlarm minViolations="3">', xml)
        self.assertIn('<xtce:DefaultAlarm disabled="true">', xml)
        self.assertIn('comparisonOperator="&gt;=" value="100.0"/>', xml)
        self.assertIn("<xtce:Epoch>UNIX</xtce:Epoch>", xml)
        self.assertIn(
            '<xtce:NumberFormat numberBase="Hexadecimal" minimumIntegerDigits="4" positivePrefix="0x" negativePrefix="0x-"/>',
            xml,
        )
        self.assertIn('<xtce:NumberFormat minimumFractionDigits="3" maximumFractionDigits="3"/>', xml)
        # Variable sizes come from the length item
        self.assertIn('<xtce:LinearAdjustment slope="8" intercept="16"/>', xml)
        self.assertIn('<xtce:Variable maxSizeInBits="524296">', xml)
        self.assertIn('<xtce:ArgumentInstanceRef argumentRef="NLEN"/>', xml)
        self.assertIn('<xtce:LinearAdjustment slope="1" intercept="-1"/>', xml)

    def test_xtce_writes_cosmos_ancillary_data(self):
        """COSMOS features XTCE can't express go in COSMOS AncillaryData"""
        xml = self.export_xtce(self.ROUND_TRIP_CONFIG)
        for line in [
            "LIMITS DEFAULT 3 ENABLED 10.0 20.0 80.0 90.0 40.0 60.0",
            "LIMITS COLD 3 ENABLED 0.0 5.0 50.0 60.0",
            "FORMAT_STRING %0.2f",
            'STATE YES 1 HAZARDOUS "Really fire?"',
            "STATE QUIET 2 DISABLE_MESSAGES",
            "SEG_POLY_WRITE_CONVERSION 10.0 5 2",
        ]:
            self.assertIn(f'<xtce:AncillaryData name="COSMOS">{line}</xtce:AncillaryData>', xml)
        # A format string with a NumberFormat form isn't written twice
        self.assertNotIn("FORMAT_STRING 0x%04x", xml)

    def test_format_string_number_format(self):
        """Format strings convert to NumberFormat attributes and back"""
        for format_string, float_type, attrs in [
            ("%0.2f", True, {"minimumFractionDigits": "2", "maximumFractionDigits": "2"}),
            ("%08.3f", True, {"minimumFractionDigits": "3", "maximumFractionDigits": "3", "minimumIntegerDigits": "4"}),
            ("%e", True, {"notation": "scientific", "minimumFractionDigits": "6", "maximumFractionDigits": "6"}),
            ("%d", False, {}),
            ("%04X", False, None),
            (
                "0x%04x",
                False,
                {
                    "numberBase": "Hexadecimal",
                    "minimumIntegerDigits": "4",
                    "positivePrefix": "0x",
                    "negativePrefix": "0x-",
                },
            ),
            ("%5d", False, None),
            ("%s", False, None),
            (
                "%.2f V",
                True,
                {
                    "minimumFractionDigits": "2",
                    "maximumFractionDigits": "2",
                    "positiveSuffix": " V",
                    "negativeSuffix": " V",
                },
            ),
        ]:
            self.assertEqual(
                XtceConverter.format_string_to_number_format(format_string, float_type), attrs, format_string
            )
        self.assertEqual(
            XtceConverter.number_format_to_format_string(
                {"minimumFractionDigits": "2", "maximumFractionDigits": "2"}, True
            ),
            "%.2f",
        )
        self.assertEqual(XtceConverter.number_format_to_format_string({"numberBase": "Octal"}, False), "%o")
        self.assertIsNone(XtceConverter.number_format_to_format_string({"showThousandsGrouping": "true"}, False))

    def test_xtce_argument_types_are_per_command(self):
        """Arguments with the same name in different commands get their own types"""
        xml = self.export_xtce(
            'COMMAND TGT1 CMD1 BIG_ENDIAN "one"\n'
            '  APPEND_PARAMETER VALUE 8 UINT 0 10 0 "small"\n'
            'COMMAND TGT1 CMD2 BIG_ENDIAN "two"\n'
            '  APPEND_PARAMETER VALUE 32 FLOAT 0 1000 0 "big"\n'
        )
        self.assertIn('<xtce:IntegerArgumentType name="CMD1_VALUE_Type"', xml)
        self.assertIn('<xtce:FloatArgumentType name="CMD2_VALUE_Type"', xml)
        # Each command's VALUE argument uses its own command's type
        self.assertEqual(self.argument_type_refs(xml, "CMD1"), {"VALUE": "CMD1_VALUE_Type"})
        self.assertEqual(self.argument_type_refs(xml, "CMD2"), {"VALUE": "CMD2_VALUE_Type"})

    def argument_type_refs(self, xml, command_name):
        """The argumentTypeRef of each Argument a MetaCommand declares, by argument name."""
        root = etree.fromstring(xml.encode())
        nsmap = {"xtce": XtceConverter.XTCE_NAMESPACE}
        arguments = root.findall(
            f'.//xtce:MetaCommand[@name="{command_name}"]/xtce:ArgumentList/xtce:Argument', namespaces=nsmap
        )
        return {argument.get("name"): argument.get("argumentTypeRef") for argument in arguments}

    def test_xtce_id_only_command_declares_id_argument(self):
        """An ID-only command declares its ID items as arguments of its abstract base"""
        xml = self.export_xtce('COMMAND TGT1 PING BIG_ENDIAN "ping"\n  APPEND_ID_PARAMETER OP 8 UINT 3 3 3 "op"\n')
        self.assertIn('argumentName="OP" argumentValue="3"', xml)
        self.assertEqual(self.argument_type_refs(xml, "PING_Base"), {"OP": "PING_OP_Type"})
        self.assertIn('<xtce:IntegerArgumentType name="PING_OP_Type"', xml)

    def test_xtce_argument_type_names_stay_distinct(self):
        """Command A's argument B_C and command A_B's argument C don't share a type name"""
        xml = self.export_xtce(
            'COMMAND TGT1 A BIG_ENDIAN "a"\n'
            '  APPEND_PARAMETER B_C 8 UINT 0 10 0 "small"\n'
            'COMMAND TGT1 A_B BIG_ENDIAN "a_b"\n'
            '  APPEND_PARAMETER C 16 UINT 0 1000 0 "big"\n'
        )
        # The commands are written in reverse order, so A_B's C gets the name first
        refs = self.argument_type_refs(xml, "A") | self.argument_type_refs(xml, "A_B")
        self.assertEqual(refs, {"C": "A_B_C_Type", "B_C": "A_B_C_2_Type"})
        self.assertEqual(xml.count('<xtce:IntegerArgumentType name="A_B_C_Type"'), 1)
        self.assertIn('<xtce:IntegerDataEncoding sizeInBits="8"', xml.split('name="A_B_C_2_Type"')[1])

    def test_xtce_argument_names_that_become_the_same_stay_distinct(self):
        """Arguments A:B and A_B in one command get distinct names and keep their own"""
        xml = self.export_xtce(
            'COMMAND TGT1 CMD BIG_ENDIAN "cmd"\n'
            '  APPEND_PARAMETER A:B 8 UINT 0 10 0 "colon"\n'
            '  APPEND_PARAMETER A_B 16 UINT 0 1000 0 "underscore"\n'
        )
        self.assertEqual(self.argument_type_refs(xml, "CMD"), {"A_B_2": "CMD_A_B_2_Type", "A_B": "CMD_A_B_Type"})
        self.assertIn('<xtce:Alias nameSpace="COSMOS" alias="A:B"/>', xml)

    def test_xtce_leaves_out_items_with_no_binary_encoding(self):
        """BOOL and OBJECT items have no binary encoding, so they aren't exported"""
        xml = self.export_xtce(
            'COMMAND TGT1 JCMD BIG_ENDIAN "json"\n'
            '  APPEND_PARAMETER FLAG 8 BOOL true "flag"\n'
            '  APPEND_PARAMETER DATA 0 OBJECT {} "data"\n'
            '  APPEND_PARAMETER COUNT 8 UINT 0 10 0 "count"\n'
        )
        self.assertIn("<!-- COSMOS BOOL item FLAG has no binary encoding and is not exported -->", xml)
        self.assertIn("<!-- COSMOS OBJECT item DATA has no binary encoding and is not exported -->", xml)
        self.assertNotIn('name="FLAG"', xml)
        self.assertIn('<xtce:Argument name="COUNT"', xml)

    def test_xtce_renames_names_xtce_forbids(self):
        """Names with characters XTCE forbids are written with underscores and a COSMOS alias"""
        xml = self.export_xtce(
            'TELEMETRY TGT1 PKT.ONE BIG_ENDIAN "dotted packet"\n'
            '  APPEND_ID_ITEM HDR.ID 8 UINT 1 "id"\n'
            '  APPEND_ITEM DATA/LEN 8 UINT "length"\n'
            '  APPEND_ITEM DATA[0] 0 BLOCK "data"\n'
            "    VARIABLE_BIT_SIZE DATA/LEN\n"
            'COMMAND TGT1 CMD.ONE BIG_ENDIAN "dotted command"\n'
            '  APPEND_ID_PARAMETER OP.CODE 8 UINT 1 1 1 "op"\n'
            '  APPEND_PARAMETER A:B 8 UINT 0 255 0 "colon"\n'
        )
        for name, xtce_name in [("HDR.ID", "HDR_ID"), ("DATA/LEN", "DATA_LEN"), ("DATA[0]", "DATA_0_")]:
            self.assertIn(f'<xtce:Parameter name="{xtce_name}" parameterTypeRef="{xtce_name}_Type">', xml)
            self.assertIn(f'<xtce:Alias nameSpace="COSMOS" alias="{name}"/>', xml)
        for name, xtce_name in [("OP.CODE", "OP_CODE"), ("A:B", "A_B")]:
            self.assertIn(f'<xtce:Argument name="{xtce_name}" argumentTypeRef="CMD_ONE_{xtce_name}_Type"', xml)
            self.assertIn(f'<xtce:Alias nameSpace="COSMOS" alias="{name}"/>', xml)
        # References use the XTCE names
        self.assertIn('<xtce:ParameterInstanceRef parameterRef="DATA_LEN"/>', xml)
        self.assertIn('<xtce:Comparison parameterRef="HDR_ID" value="1"/>', xml)
        self.assertIn('<xtce:ArgumentAssignment argumentName="OP_CODE" argumentValue="1"/>', xml)
        self.assertIn('<xtce:SequenceContainer name="PKT_ONE" shortDescription="dotted packet">', xml)
        self.assertIn('<xtce:BaseContainer containerRef="PKT_ONE_Base">', xml)
        self.assertIn('<xtce:Alias nameSpace="COSMOS" alias="PKT.ONE"/>', xml)
        self.assertIn('<xtce:MetaCommand name="CMD_ONE" shortDescription="dotted command">', xml)
        self.assertIn('<xtce:BaseMetaCommand metaCommandRef="CMD_ONE_Base">', xml)
        self.assertIn('<xtce:Alias nameSpace="COSMOS" alias="CMD.ONE"/>', xml)
        # Names XTCE allows get no alias
        self.assertNotIn('alias="TGT1"', xml)

    def test_xtce_names_that_become_the_same_stay_distinct(self):
        """Distinct items whose XTCE names would be the same get their own Parameters"""
        xml = self.export_xtce(
            'TELEMETRY TGT1 PKT1 BIG_ENDIAN "one"\n'
            '  APPEND_ITEM A.B 8 UINT "dotted"\n'
            'TELEMETRY TGT1 PKT2 BIG_ENDIAN "two"\n'
            '  APPEND_ITEM A_B 16 UINT "underscored"\n'
        )
        # The name XTCE already allows keeps it, and the changed name gets a number
        self.assertIn('<xtce:Parameter name="A_B" parameterTypeRef="A_B_Type"/>', xml)
        self.assertIn('<xtce:Parameter name="A_B_2" parameterTypeRef="A_B_2_Type">', xml)
        self.assertIn('<xtce:Alias nameSpace="COSMOS" alias="A.B"/>', xml)
        self.assertIn('<xtce:ParameterRefEntry parameterRef="A_B_2"/>', xml)
        self.assertIn('<xtce:ParameterRefEntry parameterRef="A_B"/>', xml)

    def test_xtce_shares_a_parameter_only_when_defined_the_same_way(self):
        """Variable sized items sized by different length items get their own Parameters"""
        xml = self.export_xtce(
            'TELEMETRY TGT1 PKT1 BIG_ENDIAN "one"\n'
            '  APPEND_ITEM LEN_A 8 UINT "length"\n'
            '  APPEND_ITEM DATA 0 BLOCK "data"\n'
            "    VARIABLE_BIT_SIZE LEN_A\n"
            '  APPEND_ITEM SAME 8 UINT "same"\n'
            'TELEMETRY TGT1 PKT2 BIG_ENDIAN "two"\n'
            '  APPEND_ITEM LEN_B 8 UINT "length"\n'
            '  APPEND_ITEM DATA 0 BLOCK "data"\n'
            "    VARIABLE_BIT_SIZE LEN_B\n"
            '  APPEND_ITEM SAME 8 UINT "same"\n'
        )
        root = etree.fromstring(xml.encode())
        nsmap = {"xtce": XtceConverter.XTCE_NAMESPACE}

        def length_ref(type_name):
            return root.find(
                f'.//xtce:BinaryParameterType[@name="{type_name}"]//xtce:ParameterInstanceRef', namespaces=nsmap
            ).get("parameterRef")

        # The packets are written in reverse order
        self.assertEqual(length_ref("DATA_Type"), "LEN_B")
        self.assertEqual(length_ref("DATA_2_Type"), "LEN_A")
        self.assertIn('<xtce:Alias nameSpace="COSMOS" alias="DATA"/>', xml)
        # Items defined the same way still share one
        self.assertEqual(xml.count('<xtce:Parameter name="SAME"'), 1)
        self.assertNotIn("SAME_2", xml)

    def test_xtce_keeps_undefined_limits_in_place(self):
        """Undefined (NONE) limits are written as NONE, and a DEFAULT set with a green range is kept"""
        xml = self.export_xtce(
            'TELEMETRY TGT1 PKT BIG_ENDIAN "limits"\n'
            '  APPEND_ITEM PRESSURE 16 UINT "pressure"\n'
            "    LIMITS DEFAULT 1 ENABLED NONE 20 80 NONE 40 60\n"
            "    LIMITS HOT 1 ENABLED 10 20 NONE NONE\n"
        )
        self.assertIn(
            '<xtce:AncillaryData name="COSMOS">LIMITS DEFAULT 1 ENABLED NONE 20.0 80.0 NONE 40.0 60.0</xtce:AncillaryData>',
            xml,
        )
        self.assertIn(
            '<xtce:AncillaryData name="COSMOS">LIMITS HOT 1 ENABLED 10.0 20.0 NONE NONE</xtce:AncillaryData>', xml
        )

    def test_xtce_allow_short(self):
        """ALLOW_SHORT is AncillaryData on the telemetry container"""
        xml = self.export_xtce('TELEMETRY TGT1 PKT BIG_ENDIAN "short"\n  ALLOW_SHORT\n  APPEND_ITEM A 8 UINT "a"\n')
        self.assertIn('<xtce:AncillaryData name="ALLOW_SHORT">true</xtce:AncillaryData>', xml)

    def test_xtce_variable_string_max_size_is_never_too_small(self):
        """A string whose length item has no bound XTCE can hold gets the largest maxSizeInBits"""
        xml = self.export_xtce(
            'TELEMETRY TGT1 PKT BIG_ENDIAN "strings"\n'
            '  APPEND_ITEM WIDE 64 UINT "64 bit byte count"\n'
            '  APPEND_ITEM WSTR 0 STRING "string"\n'
            "    VARIABLE_BIT_SIZE WIDE\n"
            '  APPEND_ITEM CONV 8 UINT "converted byte count"\n'
            "    POLY_READ_CONVERSION 0 2\n"
            '  APPEND_ITEM CSTR 0 STRING "string"\n'
            "    VARIABLE_BIT_SIZE CONV\n"
        )
        self.assertEqual(xml.count('<xtce:Variable maxSizeInBits="9223372036854775807">'), 2)
        self.assertNotIn('maxSizeInBits="2048"', xml)

    def test_format_string_number_format_bounds(self):
        """Fraction digits with no maximum, zero precision and scientific widths"""
        # A minimum alone allows more digits than a printf precision would show
        self.assertIsNone(XtceConverter.number_format_to_format_string({"minimumFractionDigits": "2"}, True))
        self.assertEqual(
            XtceConverter.number_format_to_format_string(
                {"minimumFractionDigits": "2", "maximumFractionDigits": "2"}, True
            ),
            "%.2f",
        )
        # No decimal point is printed with no fraction digits
        attrs = XtceConverter.format_string_to_number_format("%06.0f", True)
        self.assertEqual(
            attrs, {"minimumFractionDigits": "0", "maximumFractionDigits": "0", "minimumIntegerDigits": "6"}
        )
        assert attrs is not None
        self.assertEqual(XtceConverter.number_format_to_format_string(attrs, True), "%06.0f")
        # A scientific width counts the exponent
        self.assertIsNone(XtceConverter.format_string_to_number_format("%012.3e", True))
        # A range of fraction digits, or none at all, has no printf precision
        to_format = XtceConverter.number_format_to_format_string
        self.assertIsNone(to_format({"minimumFractionDigits": "1", "maximumFractionDigits": "3"}, True))
        self.assertIsNone(to_format({"maximumFractionDigits": "3"}, True))
        self.assertIsNone(to_format({}, True))
        self.assertEqual(to_format({"maximumFractionDigits": "0"}, True), "%.0f")
        # A printf conversion with no precision shows six fraction digits
        self.assertEqual(
            XtceConverter.format_string_to_number_format("%f", True),
            {"minimumFractionDigits": "6", "maximumFractionDigits": "6"},
        )
        self.assertEqual(
            XtceConverter.format_string_to_number_format("%e", True),
            {"notation": "scientific", "minimumFractionDigits": "6", "maximumFractionDigits": "6"},
        )
        self.assertEqual(
            XtceConverter.format_string_to_number_format("%010f", True),
            {"minimumFractionDigits": "6", "maximumFractionDigits": "6", "minimumIntegerDigits": "3"},
        )

    def test_xtce_quotes_ancillary_values_with_both_quote_characters(self):
        """A value with both quote characters stays one parameter of its keyword line"""
        xml = self.export_xtce(
            'TELEMETRY TGT1 PKT BIG_ENDIAN "pkt"\n'
            '  APPEND_ITEM TEXT 64 STRING "text"\n'
            # An unquoted parameter is the only way a definition file holds both quotes
            "    FORMAT_STRING %s'ok'\"q\"\n"
        )
        root = etree.fromstring(xml.encode())
        nsmap = {"xtce": XtceConverter.XTCE_NAMESPACE}
        line = root.find('.//xtce:AncillaryData[@name="COSMOS"]', namespaces=nsmap).text
        self.assertEqual(line, 'FORMAT_STRING "%s\'ok\'\\"q\\""')
        tokens = re.findall(ConfigParser.PARSING_REGEX, line, re.VERBOSE)
        self.assertEqual(len(tokens), 2)

    def test_xtce_keeps_segmented_conversion_of_enumerated_items(self):
        """An enumerated type has no calibrator, so its segmented conversion is AncillaryData"""
        xml = self.export_xtce(
            'TELEMETRY TGT1 PKT BIG_ENDIAN "pkt"\n'
            '  APPEND_ITEM MODE 8 UINT "mode"\n'
            "    STATE SAFE 0\n"
            "    STATE ARMED 1\n"
            "    SEG_POLY_READ_CONVERSION 0 0 1\n"
            "    SEG_POLY_READ_CONVERSION 10 5 2\n"
        )
        self.assertIn('<xtce:AncillaryData name="COSMOS">SEG_POLY_READ_CONVERSION 0.0 0 1</xtce:AncillaryData>', xml)
        self.assertIn('<xtce:AncillaryData name="COSMOS">SEG_POLY_READ_CONVERSION 10.0 5 2</xtce:AncillaryData>', xml)
        self.assertNotIn("ContextCalibratorList", xml)

    def test_xtce_command_id_segmented_conversion_is_ancillary_data(self):
        """A command ID item is an argument, which has no context calibrators"""
        xml = self.export_xtce(
            'COMMAND TGT1 CMD BIG_ENDIAN "cmd"\n'
            '  APPEND_ID_PARAMETER OP 8 UINT 0 255 1 "op"\n'
            "    SEG_POLY_READ_CONVERSION 0 0 1\n"
            "    SEG_POLY_READ_CONVERSION 10 5 2\n"
        )
        self.assertNotIn("ContextCalibratorList", xml)
        self.assertIn('<xtce:AncillaryData name="COSMOS">SEG_POLY_READ_CONVERSION 10.0 5 2</xtce:AncillaryData>', xml)

    def test_xtce_keeps_default_limits_of_types_with_no_alarm(self):
        """An absolute time type has no DefaultAlarm, so its DEFAULT limits are AncillaryData"""
        xml = self.export_xtce(
            'TELEMETRY TGT1 PKT BIG_ENDIAN "pkt"\n'
            '  APPEND_ITEM SECS 32 UINT "time"\n'
            "    READ_CONVERSION openc3/conversions/unix_time_conversion.py SECS\n"
            "    LIMITS DEFAULT 1 ENABLED 0 10 90 100\n"
        )
        self.assertIn("<xtce:AbsoluteTimeParameterType", xml)
        self.assertIn(
            '<xtce:AncillaryData name="COSMOS">LIMITS DEFAULT 1 ENABLED 0.0 10.0 90.0 100.0</xtce:AncillaryData>', xml
        )

    def test_xtce_packets_whose_names_become_the_same_stay_distinct(self):
        """TLM:PKT and TLM_PKT get different SequenceContainer names, and the same for commands"""
        xml = self.export_xtce(
            'TELEMETRY TGT1 TLM:PKT BIG_ENDIAN "colon"\n  APPEND_ID_ITEM ID 8 UINT 1 "id"\n'
            'TELEMETRY TGT1 TLM_PKT BIG_ENDIAN "underscore"\n  APPEND_ID_ITEM ID 8 UINT 2 "id"\n'
            'COMMAND TGT1 CMD:ONE BIG_ENDIAN "colon"\n  APPEND_ID_PARAMETER OP 8 UINT 1 1 1 "op"\n'
            'COMMAND TGT1 CMD_ONE BIG_ENDIAN "underscore"\n  APPEND_ID_PARAMETER OP 8 UINT 2 2 2 "op"\n'
        )
        # The name XTCE already allows keeps it, and the changed name gets a number
        self.assertIn('<xtce:SequenceContainer name="TLM_PKT" shortDescription="underscore">', xml)
        self.assertIn('<xtce:SequenceContainer name="TLM_PKT_2" shortDescription="colon">', xml)
        self.assertIn('<xtce:Alias nameSpace="COSMOS" alias="TLM:PKT"/>', xml)
        self.assertIn('<xtce:MetaCommand name="CMD_ONE" shortDescription="underscore">', xml)
        self.assertIn('<xtce:MetaCommand name="CMD_ONE_2" shortDescription="colon">', xml)

    def test_xtce_id_item_with_no_binary_encoding_fails(self):
        """XTCE can't compare a BOOL ID item, so the export names the packet and item"""
        for config in (
            'TELEMETRY TGT1 PKT BIG_ENDIAN "pkt"\n  APPEND_ID_ITEM FLAG 8 BOOL true "flag"\n',
            'COMMAND TGT1 CMD BIG_ENDIAN "cmd"\n  APPEND_ID_PARAMETER FLAG 8 BOOL true "flag"\n',
        ):
            self.pc = PacketConfig()
            with self.assertRaisesRegex(
                RuntimeError, r"TGT1 (PKT|CMD): XTCE can't identify the packet by BOOL item FLAG"
            ):
                self.export_xtce(config)

    def test_xtce_variable_string_longer_than_xtce_allows_is_noted(self):
        """A string whose length item can count past an xs:long of bits gets a comment"""
        xml = self.export_xtce(
            'TELEMETRY TGT1 PKT BIG_ENDIAN "strings"\n'
            '  APPEND_ITEM WIDE 64 UINT "64 bit byte count"\n'
            '  APPEND_ITEM WSTR 0 STRING "string"\n'
            "    VARIABLE_BIT_SIZE WIDE\n"
            '  APPEND_ITEM NARROW 8 UINT "8 bit byte count"\n'
            '  APPEND_ITEM NSTR 0 STRING "string"\n'
            "    VARIABLE_BIT_SIZE NARROW\n"
        )
        self.assertIn("<!-- COSMOS STRING item WSTR can be longer than the largest maxSizeInBits XTCE allows -->", xml)
        self.assertNotIn("item NSTR can be longer", xml)

    def test_xtce_comments_stay_valid_with_two_hyphens_in_a_name(self):
        """XML comments can't hold two hyphens in a row, which an item name can"""
        xml = self.export_xtce(
            'TELEMETRY TGT1 PKT BIG_ENDIAN "hyphens"\n'
            '  APPEND_ITEM FLAG--A 8 BOOL "flag"\n'
            '  APPEND_ITEM WIDE 64 UINT "64 bit byte count"\n'
            '  APPEND_ITEM TEXT---RAW 0 STRING "string"\n'
            "    VARIABLE_BIT_SIZE WIDE\n"
        )
        self.assertIn("<!-- COSMOS BOOL item FLAG- -A has no binary encoding and is not exported -->", xml)
        self.assertIn(
            "<!-- COSMOS STRING item TEXT- - -RAW can be longer than the largest maxSizeInBits XTCE allows -->", xml
        )

    def test_xtce_variable_string_bound_covers_every_length(self):
        """With a negative size per count, the largest string comes from a length of 0"""
        xml = self.export_xtce(
            'TELEMETRY TGT1 PKT BIG_ENDIAN "strings"\n'
            '  APPEND_ITEM LEN 8 UINT "byte count"\n'
            '  APPEND_ITEM STR 0 STRING "string"\n'
            "    VARIABLE_BIT_SIZE LEN -8 4096\n"
        )
        self.assertIn('<xtce:Variable maxSizeInBits="4096">', xml)

    def test_converter_records_the_files_it_writes(self):
        """The files an export writes are recorded, so the CLI can combine only those"""
        XtceConverter.written_files.clear()
        self.export_xtce('TELEMETRY TGT1 PKT BIG_ENDIAN "pkt"\n  APPEND_ITEM A 8 UINT "a"\n')
        self.assertEqual(len(XtceConverter.written_files), 1)
        self.assertTrue(XtceConverter.written_files[0].endswith(os.path.join("TGT1", "cmd_tlm", "tgt1.xtce")))

    def test_number_format_with_grouping_or_line_break_has_no_format_string(self):
        """Thousands grouping, written true or 1, and line breaks have no format string"""
        for grouping in ("true", "1"):
            self.assertIsNone(XtceConverter.number_format_to_format_string({"showThousandsGrouping": grouping}, False))
        for grouping in ("false", "0"):
            self.assertEqual(
                XtceConverter.number_format_to_format_string({"showThousandsGrouping": grouping}, False), "%d"
            )
        # A line break would split the FORMAT_STRING line of a definition file
        self.assertIsNone(
            XtceConverter.number_format_to_format_string({"positivePrefix": "\n", "negativePrefix": "\n-"}, False)
        )
        self.assertIsNone(
            XtceConverter.number_format_to_format_string({"positiveSuffix": "\rV", "negativeSuffix": "\rV"}, False)
        )

    def test_converter_keeps_existing_file_when_an_id_item_fails(self):
        """An export that fails on an ID item leaves the file a previous export wrote"""
        output_dir = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, output_dir)
        xtce_file = os.path.join(output_dir, "TGT1", "cmd_tlm", "tgt1.xtce")
        os.makedirs(os.path.dirname(xtce_file))
        with open(xtce_file, "w") as file:
            file.write("previous export")
        self.process_config('TELEMETRY TGT1 PKT BIG_ENDIAN "pkt"\n  APPEND_ID_ITEM FLAG 8 BOOL true "flag"\n')
        with self.assertRaisesRegex(RuntimeError, "XTCE can't identify the packet by BOOL item FLAG"):
            XtceConverter.convert(self.pc.commands, self.pc.telemetry, output_dir)
        with open(xtce_file) as file:
            self.assertEqual(file.read(), "previous export")

    def test_xtce_calibrated_id_comparison_uses_raw_value(self):
        """A calibrator changes an ID item's calibrated value, so the raw value is compared"""
        xml = self.export_xtce(
            'TELEMETRY TGT1 PKT BIG_ENDIAN "pkt"\n'
            '  APPEND_ID_ITEM ID 8 UINT 7 "id"\n'
            "    POLY_READ_CONVERSION 100 1\n"
            '  APPEND_ITEM VAL 8 UINT "value"\n'
        )
        self.assertIn('<xtce:Comparison parameterRef="ID" value="7" useCalibratedValue="false"/>', xml)

    def test_xtce_entry_after_variable_item_is_placed_from_the_entry_before_it(self):
        """COSMOS moves an entry after a variable sized one, as previousEntry does"""
        xml = self.export_xtce(
            'TELEMETRY TGT1 PKT BIG_ENDIAN "gap"\n'
            '  APPEND_ITEM LEN 8 UINT "byte count"\n'
            '  APPEND_ITEM DATA 0 BLOCK "data"\n'
            "    VARIABLE_BIT_SIZE LEN\n"
            '  ITEM TAIL 24 8 UINT "tail"\n'
        )
        root = etree.fromstring(xml.encode())
        nsmap = {"xtce": XtceConverter.XTCE_NAMESPACE}

        def location(name):
            return root.find(
                f'.//xtce:ParameterRefEntry[@parameterRef="{name}"]/xtce:LocationInContainerInBits', namespaces=nsmap
            )

        self.assertEqual(location("LEN").get("referenceLocation"), "containerStart")
        self.assertEqual(location("TAIL").get("referenceLocation"), "previousEntry")
        self.assertEqual(location("TAIL").find("xtce:FixedValue", namespaces=nsmap).text, "16")

    def test_xtce_segments_with_the_same_lower_bound_are_ancillary_data(self):
        """XTCE can't say which of two contexts at one bound COSMOS uses"""
        xml = self.export_xtce(
            'TELEMETRY TGT1 PKT BIG_ENDIAN "pkt"\n'
            '  APPEND_ITEM TEMP 16 UINT "temp"\n'
            "    SEG_POLY_READ_CONVERSION 10 1\n"
            "    SEG_POLY_READ_CONVERSION 10 2\n"
            "    SEG_POLY_READ_CONVERSION 0 5\n"
        )
        self.assertNotIn("ContextCalibratorList", xml)
        self.assertEqual(xml.count('<xtce:AncillaryData name="COSMOS">SEG_POLY_READ_CONVERSION 10'), 2)
        self.assertIn('<xtce:AncillaryData name="COSMOS">SEG_POLY_READ_CONVERSION 0', xml)

    def test_xtce_any_state_color_is_ancillary_data(self):
        """XTCE has no enumeration for any other value, so its color is a COSMOS STATE line"""
        xml = self.export_xtce(
            'TELEMETRY TGT1 PKT BIG_ENDIAN "pkt"\n'
            '  APPEND_ITEM MODE 8 UINT "mode"\n'
            "    STATE SAFE 0 GREEN\n"
            "    STATE UNKNOWN ANY RED\n"
            '  APPEND_ITEM OTHER 8 UINT "other"\n'
            "    STATE ON 1\n"
            "    STATE ELSE ANY YELLOW\n"
        )
        self.assertIn('<xtce:EnumerationAlarm alarmLevel="normal" enumerationLabel="SAFE"/>', xml)
        self.assertNotIn('enumerationLabel="UNKNOWN"', xml)
        self.assertNotIn('enumerationLabel="ELSE"', xml)
        self.assertIn('<xtce:AncillaryData name="COSMOS">STATE UNKNOWN ANY RED</xtce:AncillaryData>', xml)
        self.assertIn('<xtce:AncillaryData name="COSMOS">STATE ELSE ANY YELLOW</xtce:AncillaryData>', xml)

    def test_xtce_variable_type_is_shared_only_with_the_same_length(self):
        """A length after its item has no Parameter name yet when the types are compared"""
        xml = self.export_xtce(
            'TELEMETRY TGT1 PKT1 BIG_ENDIAN "one"\n'
            '  ITEM LEN -8 8 UINT "byte count"\n'
            '  ITEM DATA 0 0 BLOCK "data"\n'
            "    VARIABLE_BIT_SIZE LEN\n"
            'TELEMETRY TGT1 PKT2 BIG_ENDIAN "two"\n'
            '  ITEM LEN -16 16 UINT "byte count"\n'
            '  ITEM DATA 0 0 BLOCK "data"\n'
            "    VARIABLE_BIT_SIZE LEN\n"
        )
        root = etree.fromstring(xml.encode())
        nsmap = {"xtce": XtceConverter.XTCE_NAMESPACE}
        for container_name in ("PKT1", "PKT2"):
            container = root.find(f'.//xtce:SequenceContainer[@name="{container_name}"]', namespaces=nsmap)
            refs = [
                entry.get("parameterRef") for entry in container.findall(".//xtce:ParameterRefEntry", namespaces=nsmap)
            ]
            data = next(ref for ref in refs if ref.startswith("DATA"))
            length = next(ref for ref in refs if ref.startswith("LEN"))
            type_name = root.find(f'.//xtce:Parameter[@name="{data}"]', namespaces=nsmap).get("parameterTypeRef")
            data_type = root.find(f'.//xtce:BinaryParameterType[@name="{type_name}"]', namespaces=nsmap)
            self.assertEqual(
                data_type.find(".//xtce:ParameterInstanceRef", namespaces=nsmap).get("parameterRef"), length
            )


if __name__ == "__main__":
    unittest.main()
