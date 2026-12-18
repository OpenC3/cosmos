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

import math
import unittest
from datetime import datetime, timezone
from unittest.mock import *

from cbor2 import dumps

from openc3.accessors.cbor_accessor import CborAccessor
from openc3.accessors.json_accessor import JsonAccessor
from openc3.conversions.generic_conversion import GenericConversion
from openc3.conversions.packet_time_seconds_conversion import (
    PacketTimeSecondsConversion,
)
from openc3.conversions.received_time_seconds_conversion import (
    ReceivedTimeSecondsConversion,
)
from openc3.packets.custom_limits import CustomLimits
from openc3.packets.packet import Packet
from openc3.packets.packet_item import PacketItem
from openc3.packets.structure import VariableBitSizeError
from openc3.processors.processor import Processor
from openc3.utilities.logger import Logger
from test.test_helper import *


class TestPacket(unittest.TestCase):
    def test_sets_the_template(self):
        p = Packet("tgt", "pkt")
        p.template = b"\x00\x01\x02\x03"
        self.assertEqual(p.template, b"\x00\x01\x02\x03")

        p.template = None
        self.assertEqual(p.template, None)

    def test_complains_if_the_given_template_is_not_a_string(self):
        p = Packet("tgt", "pkt")
        with self.assertRaisesRegex(TypeError, "template must be bytes but is a int"):
            p.template = 1


class Packed(unittest.TestCase):
    def test_is_true_when_each_item_starts_where_the_one_before_it_ends(self):
        p = Packet("tgt", "pkt")
        p.append_item("LEN", 8, "UINT")
        p.append_item("VALUE", 16, "UINT")
        self.assertTrue(p.packed())

    def test_is_false_when_an_item_after_a_zero_sized_item_doesnt_start_where_it_does(self):
        p = Packet("tgt", "pkt")
        p.append_item("LEN", 8, "UINT")
        p.append_item("DATA", 0, "BLOCK")
        p.define_item("TAIL", 24, 8, "UINT")
        self.assertFalse(p.packed())


class Buffer(unittest.TestCase):
    def setUp(self):
        mock_redis(self)

    def test_sets_the_buffer(self):
        p = Packet("tgt", "pkt")
        p.buffer = b"\x00\x01\x02\x03"
        self.assertEqual(p.buffer, b"\x00\x01\x02\x03")

    def test_raises_and_keeps_the_previous_buffer_when_a_variable_size_is_larger_than_the_buffer(self):
        p = Packet("tgt", "pkt")
        p.append_item("LENGTH", 32, "UINT")
        item = p.append_item("DATA", 0, "BLOCK")
        item.variable_bit_size = {
            "length_item_name": "LENGTH",
            "length_bits_per_count": 8,
            "length_value_bit_offset": 0,
        }
        p.set_item(item)
        p.append_item("TRAILER", 32, "UINT")
        p.buffer = b"\x00\x00\x00\x02\x01\x02\xde\xad\xbe\xef"

        with self.assertRaises(VariableBitSizeError):
            p.buffer = b"\x00\x01\x00\x00\x03\x04\x11\x11\x11\x11"
        self.assertEqual(p.read("LENGTH"), 2)
        self.assertEqual(p.read("TRAILER"), 0xDEADBEEF)

    def converted_length_packet(self):
        p = Packet("tgt", "pkt")
        length = p.append_item("LENGTH", 32, "UINT")
        length.read_conversion = GenericConversion("value")
        item = p.append_item("DATA", 0, "BLOCK")
        item.variable_bit_size = {
            "length_item_name": "LENGTH",
            "length_bits_per_count": 8,
            "length_value_bit_offset": 0,
        }
        p.set_item(item)
        p.append_item("TRAILER", 32, "UINT")
        return p

    def test_keeps_the_previous_buffer_when_a_converted_length_is_larger_than_the_buffer(self):
        p = self.converted_length_packet()
        good_buffer = b"\x00\x00\x00\x02\x01\x02\xde\xad\xbe\xef"
        p.buffer = good_buffer

        bad_buffer = b"\x00\x01\x00\x00\x03\x04\x11\x11\x11\x11"
        with self.assertRaises(VariableBitSizeError):
            p.buffer = bad_buffer
        self.assertEqual(p.buffer, good_buffer)
        self.assertEqual(p.read("LENGTH"), 2)
        self.assertEqual(p.read("TRAILER"), 0xDEADBEEF)

        # The next good buffer is laid out with its own length
        p.buffer = b"\x00\x00\x00\x01\x05\xca\xfe\xba\xbe"
        self.assertEqual(p.read("DATA"), b"\x05")
        self.assertEqual(p.read("TRAILER"), 0xCAFEBABE)

    def test_lays_out_a_new_buffer_with_its_own_converted_length_after_the_old_one_was_read(self):
        p = self.converted_length_packet()
        p.buffer = b"\x00\x00\x00\x02\x01\x02\xde\xad\xbe\xef"
        self.assertEqual(p.read("LENGTH"), 2)  # Caches the converted length

        p.buffer = b"\x00\x00\x00\x01\x05\xca\xfe\xba\xbe"
        self.assertEqual(p.read("DATA"), b"\x05")
        self.assertEqual(p.read("TRAILER"), 0xCAFEBABE)

    def test_raises_and_unsets_the_buffer_when_the_previous_buffer_cant_be_restored(self):
        p = Packet("tgt", "pkt")
        p.append_item("LENGTH", 32, "UINT")
        item = p.append_item("DATA", 0, "BLOCK")
        item.variable_bit_size = {
            "length_item_name": "LENGTH",
            "length_bits_per_count": 8,
            "length_value_bit_offset": 0,
        }
        p.set_item(item)
        p.append_item("TRAILER", 32, "UINT")
        for _stdout in capture_io():
            # Too short to hold LENGTH, which is logged and kept
            p.buffer = b"\x00\x01"
        self.assertEqual(p.buffer_no_copy(), b"\x00\x01")

        with self.assertRaises(VariableBitSizeError):
            p.buffer = b"\x00\x01\x00\x00\x03\x04\x11\x11\x11\x11"
        self.assertEqual(p.get_item("TRAILER").bit_offset, 32)
        self.assertNotIn(b"\x03\x04", p.buffer_no_copy())

    def test_complains_if_the_given_buffer_is_too_big(self):
        for stdout in capture_io():
            p = Packet("tgt", "pkt")
            p.append_item("test1", 16, "UINT")

            p.buffer = b"\x00\x00\x00"
            self.assertIn(
                "TGT PKT buffer (<class 'bytes'>) received with actual packet length of 3 but defined length of 2",
                stdout.getvalue(),
            )

    def test_does_not_complains_if_array_with_size_0(self):
        for stdout in capture_io():
            p = Packet("tgt", "pkt")
            p.append_item("test1", 8, "UINT")
            p.append_item("test2", 16, "UINT", 0)
            p.define_item("test3", -8, 8, "UINT")

            p.buffer = b"\xaa\x00\x00\x01\x01\x55"
            self.assertNotIn(
                "received with actual packet length",
                stdout.getvalue(),
            )

    def test_sets_the_target_name_to_an_uppermatch_string(self):
        p = Packet("tgt", "pkt")
        self.assertEqual(p.target_name, "TGT")

    def test_sets_target_name_to_None(self):
        p = Packet(None, "pkt")
        self.assertIsNone(p.target_name)

    def test_complains_about_non_string_target_names(self):
        with self.assertRaisesRegex(TypeError, "target_name must be a str but is a float"):
            Packet(5.1, "pkt")

    def test_sets_the_packet_name_to_an_uppermatch_string(self):
        p = Packet("tgt", "pkt")
        self.assertEqual(p.packet_name, "PKT")

    def test_sets_packet_name_to_None(self):
        p = Packet("tgt", None)
        self.assertIsNone(p.packet_name)

    def test_complains_about_non_string_packet_names(self):
        with self.assertRaisesRegex(TypeError, "packet_name must be a str but is a float"):
            Packet("tgt", 5.1)

    def test_sets_the_description_to_a_string(self):
        p = Packet("tgt", "pkt", "BIG_ENDIAN", "This is a description")
        self.assertEqual(p.description, "This is a description")

    def test_sets_description_to_None(self):
        p = Packet("tgt", "pkt")
        p.description = None
        self.assertIsNone(p.description)

    def test_complains_about_non_string_descriptions(self):
        p = Packet("tgt", "pkt")
        with self.assertRaisesRegex(TypeError, "description must be a str but is a float"):
            p.description = 5.1

    def test_sets_the_received_time_fast_to_a_time(self):
        p = Packet("tgt", "pkt")
        t = datetime.now(timezone.utc)
        p.set_received_time_fast(t)
        self.assertEqual(p.received_time, t)

    def test_sets_the_received_time_to_a_time(self):
        p = Packet("tgt", "pkt")
        t = datetime.now(timezone.utc)
        p.received_time = t
        self.assertEqual(p.received_time, t)

    def test_sets_received_time_to_None(self):
        p = Packet("tgt", "pkt")
        p.received_time = None
        self.assertIsNone(p.received_time)

    def test_complains_about_non_time_received_times(self):
        p = Packet("tgt", "pkt")
        with self.assertRaisesRegex(TypeError, "received_time must be a datetime but is a str"):
            p.received_time = "1pm"

    def test_sets_the_received_count_to_a_fixnum(self):
        p = Packet("tgt", "pkt")
        p.received_count = 10
        self.assertEqual(p.received_count, 10)

    def test_complains_about_none_received_count(self):
        p = Packet("tgt", "pkt")
        with self.assertRaisesRegex(TypeError, "received_count must be an int but is a NoneType"):
            p.received_count = None

    def test_complains_about_non_fixnum_received_counts(self):
        p = Packet("tgt", "pkt")
        with self.assertRaisesRegex(TypeError, "received_count must be an int but is a str"):
            p.received_count = "5"

    def test_sets_the_hazardous_description_to_a_string(self):
        p = Packet("tgt", "pkt")
        p.hazardous_description = "This is a description"
        self.assertEqual(p.hazardous_description, "This is a description")

    def test_sets_hazardous_description_to_None(self):
        p = Packet("tgt", "pkt")
        p.hazardous_description = None
        self.assertIsNone(p.hazardous_description)

    def test_complains_about_non_string_hazardous_descriptions(self):
        p = Packet("tgt", "pkt")
        with self.assertRaisesRegex(TypeError, "hazardous_description must be a str but is a float"):
            p.hazardous_description = 5.1

    def test_sets_the_given_values_to_a_hash(self):
        p = Packet("tgt", "pkt")
        gv = {}
        p.given_values = gv
        self.assertEqual(p.given_values, gv)

    def test_sets_given_values_to_None(self):
        p = Packet("tgt", "pkt")
        p.given_values = None
        self.assertIsNone(p.given_values)

    def test_complains_about_non_hash_given_valuess(self):
        p = Packet("tgt", "pkt")
        with self.assertRaisesRegex(TypeError, "given_values must be a dict but is a list"):
            p.given_values = []

    def test_allows_adding_items_to_the_meta_hash(self):
        p = Packet("tgt", "pkt")
        p.meta["TYPE"] = "float32"
        self.assertEqual(p.meta["TYPE"], "float32")

    def test_sets_the_limits_change_callback_to_a_method(self):
        p = Packet("tgt", "pkt")

        def my_limits_change_callback(self):
            pass

        p.limits_change_callback = my_limits_change_callback

    def test_sets_limits_change_callback_to_none(self):
        p = Packet("tgt", "pkt")
        p.limits_change_callback = None

    def test_takes_a_format_string_read_conversion_write_conversion_and_id_value(self):
        p = Packet("tgt", "pkt")
        rc = GenericConversion("value / 2")
        wc = GenericConversion("value * 2")
        p.define_item("item", 0, 32, "FLOAT", None, "BIG_ENDIAN", "ERROR", "%5.1f", rc, wc, 5)
        i = p.get_item("ITEM")
        self.assertEqual(i.format_string, "%5.1f")
        self.assertEqual(str(i.read_conversion), str(rc))
        self.assertEqual(str(i.write_conversion), str(wc))
        self.assertEqual(i.id_value, 5.0)

    def test_init_format_string_read_conversion_write_conversion_and_id_value_to_none(
        self,
    ):
        p = Packet("tgt", "pkt")
        p.define_item("item", 0, 32, "FLOAT")
        i = p.get_item("ITEM")
        self.assertIsNone(i.format_string)
        self.assertIsNone(i.read_conversion)
        self.assertIsNone(i.write_conversion)
        self.assertIsNone(i.id_value)

    def test_adds_a_packetitem_to_a_packet(self):
        p = Packet("tgt", "pkt")
        rc = GenericConversion("value / 2")
        wc = GenericConversion("value * 2")
        pi = PacketItem("item1", 0, 32, "FLOAT", "BIG_ENDIAN", None, "ERROR")
        pi.format_string = "%5.1f"
        pi.read_conversion = rc
        pi.write_conversion = wc
        pi.state_colors = {"RED": 0}
        pi.id_value = 5
        p.define(pi)
        i = p.get_item("ITEM1")
        self.assertEqual(i.format_string, "%5.1f")
        self.assertEqual(str(i.read_conversion), str(rc))
        self.assertEqual(str(i.write_conversion), str(wc))
        self.assertEqual(i.id_value, 5.0)
        self.assertEqual(len(p.id_items), 1)
        self.assertEqual(p.id_items[0].name, "ITEM1")
        self.assertEqual(p.limits_items[0].name, "ITEM1")
        self.assertEqual(p.defined_length, 4)

    def test_allows_packetitems_to_be_defined_on_top_of_each_other(self):
        p = Packet("tgt", "pkt")
        pi = PacketItem("item1", 0, 8, "UINT", "BIG_ENDIAN")
        p.define(pi)
        pi = PacketItem("item2", 0, 32, "UINT", "BIG_ENDIAN")
        p.define(pi)
        self.assertEqual(p.defined_length, 4)
        buffer = b"\x01\x02\x03\x04"
        self.assertEqual(p.read_item(p.get_item("item1"), "RAW", buffer), 1)
        self.assertEqual(p.read_item(p.get_item("item2"), "RAW", buffer), 0x1020304)

    def test_append_takes_a_format_string_read_conversion_write_conversion_and_id_value(
        self,
    ):
        p = Packet("tgt", "pkt")
        rc = GenericConversion("value / 2")
        wc = GenericConversion("value * 2")
        p.append_item("item", 32, "FLOAT", None, "BIG_ENDIAN", "ERROR", "%5.1f", rc, wc, 5)
        i = p.get_item("ITEM")
        self.assertEqual(i.format_string, "%5.1f")
        self.assertEqual(str(i.read_conversion), str(rc))
        self.assertEqual(str(i.write_conversion), str(wc))
        self.assertEqual(i.id_value, 5.0)

    def test_append_inits_format_string_read_conversion_write_conversion_and_id_value_to_none(
        self,
    ):
        p = Packet("tgt", "pkt")
        p.append_item("item", 32, "FLOAT")
        i = p.get_item("ITEM")
        self.assertIsNone(i.format_string)
        self.assertIsNone(i.read_conversion)
        self.assertIsNone(i.write_conversion)
        self.assertIsNone(i.id_value)

    def test_adds_a_packetitem_to_the_end_of_a_packet(self):
        p = Packet("tgt", "pkt")
        pi = PacketItem("item1", 0, 32, "FLOAT", "BIG_ENDIAN", None, "ERROR")
        pi.format_string = "%5.1f"
        pi.limits.values = {"DEFAULT": [0, 1, 2, 3]}
        pi.id_value = 5
        p.append(pi)
        i = p.get_item("ITEM1")
        self.assertEqual(i.format_string, "%5.1f")
        self.assertEqual(i.id_value, 5.0)
        self.assertEqual(len(p.id_items), 1)
        self.assertEqual(p.id_items[0].name, "ITEM1")
        self.assertEqual(p.limits_items[0].name, "ITEM1")
        self.assertEqual(p.defined_length, 4)

        pi = PacketItem("item2", 0, 32, "FLOAT", "BIG_ENDIAN", None, "ERROR")
        p.append(pi)
        i = p.get_item("ITEM2")
        self.assertEqual(i.bit_offset, 32)  # offset updated inside the PacketItem
        self.assertIsNone(i.format_string)
        self.assertIsNone(i.read_conversion)
        self.assertIsNone(i.write_conversion)
        self.assertIsNone(i.id_value)
        self.assertEqual(len(p.id_items), 1)
        self.assertEqual(p.defined_length, 8)

    def test_complains_if_an_item_doesnt_exist(self):
        p = Packet("tgt", "pkt")
        with self.assertRaisesRegex(RuntimeError, r"Item 'TGT PKT TEST' does not exist \(Packet\)"):
            p.get_item("test")


class PacketReadReadItem(unittest.TestCase):
    def setUp(self):
        self.p = Packet("tgt", "pkt")

    def test_complains_about_unknown_value_type(self):
        self.p.append_item("item", 32, "UINT")
        i = self.p.get_item("ITEM")
        with self.assertRaisesRegex(
            ValueError,
            "Unknown value type 'MINE', must be 'RAW', 'CONVERTED', or 'FORMATTED'",
        ):
            self.p.read("ITEM", "MINE", b"\x01\x02\x03\x04")
        with self.assertRaisesRegex(
            ValueError,
            "Unknown value type 'MINE', must be 'RAW', 'CONVERTED', or 'FORMATTED'",
        ):
            self.p.read("ITEM", "MINE", b"\x01\x02\x03\x04")
        with self.assertRaisesRegex(
            ValueError,
            "Unknown value type 'MINE', must be 'RAW', 'CONVERTED', or 'FORMATTED'",
        ):
            self.p.read_item(i, "MINE", b"\x01\x02\x03\x04")
        with self.assertRaisesRegex(
            ValueError,
            "Unknown value type 'ABCDEFGHIJ...', must be 'RAW', 'CONVERTED', or 'FORMATTED'",
        ):
            self.p.read_item(i, "ABCDEFGHIJKLMNOPQRSTUVWXYZ", b"\x01\x02\x03\x04")
        with self.assertRaisesRegex(
            ValueError,
            "Unknown value type '.*', must be 'RAW', 'CONVERTED', or 'FORMATTED'",
        ):
            self.p.read("ITEM", b"\00")

    def test_reads_the_raw_value(self):
        self.p.append_item("item", 32, "UINT")
        i = self.p.get_item("ITEM")
        self.assertEqual(self.p.read("ITEM", "RAW", b"\x01\x02\x03\x04"), 0x01020304)
        self.assertEqual(self.p.read_item(i, "RAW", b"\x01\x02\x03\x04"), 0x01020304)
        self.assertEqual(self.p.read_item(i, "RAW", b"\x01\x02\x03\x04", 5), 5)

    def test_reads_the_converted_value(self):
        self.p.append_item("item", 8, "UINT")
        i = self.p.get_item("ITEM")
        self.assertEqual(self.p.read("ITEM", "CONVERTED", b"\x02"), 2)
        self.assertEqual(self.p.read_item(i, "CONVERTED", b"\x02"), 2)
        self.assertEqual(self.p.read_item(i, "CONVERTED", b"\x02", 4), 4)
        i.read_conversion = GenericConversion("value / 2")
        self.assertEqual(self.p.read("ITEM", "CONVERTED", b"\x02"), 1)
        self.assertEqual(self.p.read_item(i, "CONVERTED", b"\x02"), 1)
        self.assertEqual(self.p.read_item(i, "CONVERTED", b"\x02", 4), 2)

    def test_clears_the_read_conversion_cache_on_clone(self):
        self.p.append_item("item", 8, "UINT")
        i = self.p.get_item("ITEM")
        i.read_conversion = GenericConversion("value / 2")
        self.p.buffer = b"\x02"
        self.assertEqual(self.p.read("ITEM", "CONVERTED"), 1)
        self.assertEqual(self.p.read_item(i, "CONVERTED"), 1)
        cloned = self.p.clone()
        cloned.buffer = b"\x04"
        self.assertEqual(self.p.read("ITEM", "CONVERTED"), 1)
        self.assertEqual(self.p.read_item(i, "CONVERTED"), 1)
        self.assertEqual(cloned.read("ITEM", "CONVERTED"), 2)
        self.assertEqual(cloned.read_item(i, "CONVERTED"), 2)

    def test_prevents_the_read_conversion_cache_from_being_corrupted(self):
        self.p.append_item("item", 8, "UINT")
        i = self.p.get_item("ITEM")
        i.read_conversion = GenericConversion("'A str'")
        i.units = "with units"
        value = self.p.read_item(i, "CONVERTED")
        self.assertEqual(value, "A str")
        value += "That got modified"
        value = self.p.read_item(i, "WITH_UNITS")
        self.assertEqual(value, "A str with units")
        value += "That got modified"
        self.assertEqual(self.p.read_item(i, "WITH_UNITS"), "A str with units")
        value = self.p.read_item(i, "WITH_UNITS")
        value += " more things"
        self.assertEqual(self.p.read_item(i, "WITH_UNITS"), "A str with units")

        self.p.buffer = b"\x00"
        i.read_conversion = GenericConversion("['A', 'B', 'C']")
        value = self.p.read_item(i, "CONVERTED")
        self.assertEqual(value, ["A", "B", "C"])
        value = self.p.read_item(i, "WITH_UNITS")
        self.assertEqual(value, ["A with units", "B with units", "C with units"])
        self.assertEqual(
            self.p.read_item(i, "WITH_UNITS"),
            ["A with units", "B with units", "C with units"],
        )
        value = self.p.read_item(i, "WITH_UNITS")
        self.assertEqual(
            self.p.read_item(i, "WITH_UNITS"),
            ["A with units", "B with units", "C with units"],
        )

    def test_reads_the_converted_value_with_states(self):
        self.p.append_item("item", 8, "UINT")
        i = self.p.get_item("ITEM")
        i.states = {"TRUE": 1, "FALSE": 2}
        self.assertEqual(self.p.read("ITEM", "CONVERTED", b"\x00"), 0)
        self.assertEqual(self.p.read_item(i, "CONVERTED", b"\x00"), 0)
        self.assertEqual(self.p.read("ITEM", "CONVERTED", b"\x01"), "TRUE")
        self.assertEqual(self.p.read_item(i, "CONVERTED", b"\x01"), "TRUE")
        self.assertEqual(self.p.read_item(i, "CONVERTED", b"\x01", 2), "FALSE")
        i.read_conversion = GenericConversion("value / 2")
        self.assertEqual(self.p.read("ITEM", "CONVERTED", b"\x04"), "FALSE")
        self.assertEqual(self.p.read_item(i, "CONVERTED", b"\x04"), "FALSE")
        self.assertEqual(self.p.read_item(i, "CONVERTED", b"\x04", 2), "TRUE")

    def test_handles_an_any_state(self):
        self.p.append_item("item", 8, "UINT")
        i = self.p.get_item("ITEM")
        i.states = {"TRUE": 1, "FALSE": 2, "ERROR": "ANY"}
        self.assertEqual(self.p.read("ITEM", "CONVERTED", b"\x00"), "ERROR")
        self.assertEqual(self.p.read_item(i, "CONVERTED", b"\x00"), "ERROR")
        self.assertEqual(self.p.read("ITEM", "CONVERTED", b"\x01"), "TRUE")
        self.assertEqual(self.p.read_item(i, "CONVERTED", b"\x01"), "TRUE")
        self.assertEqual(self.p.read("ITEM", "CONVERTED", b"\x02"), "FALSE")
        self.assertEqual(self.p.read_item(i, "CONVERTED", b"\x02"), "FALSE")
        self.assertEqual(self.p.read("ITEM", "CONVERTED", b"\x03"), "ERROR")
        self.assertEqual(self.p.read_item(i, "CONVERTED", b"\x03"), "ERROR")

    def test_reads_the_formatted_value(self):
        self.p.append_item("item", 8, "UINT")
        i = self.p.get_item("ITEM")
        i.units = "V"
        self.assertEqual(self.p.read("ITEM", "FORMATTED", b"\x02"), "2 V")
        self.assertEqual(self.p.read_item(i, "FORMATTED", b"\x02"), "2 V")
        i.format_string = "0x%x"
        self.assertEqual(self.p.read("ITEM", "FORMATTED", b"\x02"), "0x2 V")
        self.assertEqual(self.p.read_item(i, "FORMATTED", b"\x02"), "0x2 V")
        self.assertEqual(self.p.read_item(i, "FORMATTED", b"\x02", 1), "0x1 V")
        i.states = {"TRUE": 1, "FALSE": 2}
        self.assertEqual(self.p.read("ITEM", "FORMATTED", b"\x01"), "TRUE")
        self.assertEqual(self.p.read_item(i, "FORMATTED", b"\x01"), "TRUE")
        self.assertEqual(self.p.read("ITEM", "FORMATTED", b"\x02"), "FALSE")
        self.assertEqual(self.p.read_item(i, "FORMATTED", b"\x02"), "FALSE")
        self.assertEqual(self.p.read("ITEM", "FORMATTED", b"\x04"), "0x4 V")
        self.assertEqual(self.p.read_item(i, "FORMATTED", b"\x04"), "0x4 V")
        i.read_conversion = GenericConversion("value / 2")
        self.assertEqual(self.p.read("ITEM", "FORMATTED", b"\x04"), "FALSE")
        self.assertEqual(self.p.read_item(i, "FORMATTED", b"\x04"), "FALSE")

    def test_reads_the_with_units_value(self):
        self.p.append_item("item", 8, "UINT")
        i = self.p.get_item("ITEM")
        i.units = "V"
        self.assertEqual(self.p.read("ITEM", "WITH_UNITS", b"\x02"), "2 V")
        self.assertEqual(self.p.read_item(i, "WITH_UNITS", b"\x02"), "2 V")
        i.format_string = "0x%x"
        self.assertEqual(self.p.read("ITEM", "WITH_UNITS", b"\x02"), "0x2 V")
        self.assertEqual(self.p.read_item(i, "WITH_UNITS", b"\x02"), "0x2 V")
        i.states = {"TRUE": 1, "FALSE": 2}
        self.assertEqual(self.p.read("ITEM", "WITH_UNITS", b"\x01"), "TRUE")
        self.assertEqual(self.p.read_item(i, "WITH_UNITS", b"\x01"), "TRUE")
        self.assertEqual(self.p.read("ITEM", "WITH_UNITS", b"\x02"), "FALSE")
        self.assertEqual(self.p.read_item(i, "WITH_UNITS", b"\x02"), "FALSE")
        self.assertEqual(self.p.read("ITEM", "WITH_UNITS", b"\x04"), "0x4 V")
        self.assertEqual(self.p.read_item(i, "WITH_UNITS", b"\x04"), "0x4 V")
        i.read_conversion = GenericConversion("value / 2")
        self.assertEqual(self.p.read("ITEM", "WITH_UNITS", b"\x04"), "FALSE")
        self.assertEqual(self.p.read_item(i, "WITH_UNITS", b"\x04"), "FALSE")

    def test_reads_the_with_units_array_value(self):
        self.p.append_item("item", 8, "UINT", 16)
        i = self.p.get_item("ITEM")
        i.units = "V"
        self.assertEqual(self.p.read("ITEM", "WITH_UNITS", b"\x01\x02"), ["1 V", "2 V"])
        self.assertEqual(self.p.read_item(i, "WITH_UNITS", b"\x01\x02"), ["1 V", "2 V"])
        i.format_string = "0x%x"
        self.assertEqual(self.p.read("ITEM", "WITH_UNITS", b"\x01\x02"), ["0x1 V", "0x2 V"])
        self.assertEqual(self.p.read_item(i, "WITH_UNITS", b"\x01\x02"), ["0x1 V", "0x2 V"])
        i.states = {"TRUE": 1, "FALSE": 2}
        self.assertEqual(self.p.read("ITEM", "WITH_UNITS", b"\x01\x02"), ["TRUE", "FALSE"])
        self.assertEqual(self.p.read_item(i, "WITH_UNITS", b"\x01\x02"), ["TRUE", "FALSE"])
        self.assertEqual(self.p.read("ITEM", "WITH_UNITS", b"\x00\x01"), ["0x0 V", "TRUE"])
        self.assertEqual(self.p.read_item(i, "WITH_UNITS", b"\x00\x01"), ["0x0 V", "TRUE"])
        self.assertEqual(self.p.read("ITEM", "WITH_UNITS", b"\x02\x03"), ["FALSE", "0x3 V"])
        self.assertEqual(self.p.read_item(i, "WITH_UNITS", b"\x02\x03"), ["FALSE", "0x3 V"])
        # Python doesn't support reading 1 byte when two are defined
        # self.assertEqual(self.p.read("ITEM", "WITH_UNITS", b"\x04"), ["0x4 V"])
        # self.assertEqual(self.p.read_item(i, "WITH_UNITS", b"\x04"), ["0x4 V"])
        # self.assertEqual(self.p.read("ITEM", "WITH_UNITS", b"\x04"), ["0x4 V"])
        # self.assertEqual(self.p.read_item(i, "WITH_UNITS", b"\x04"), ["0x4 V"])
        i.read_conversion = GenericConversion("value / 2")
        self.assertEqual(self.p.read("ITEM", "WITH_UNITS", b"\x02\x04"), ["TRUE", "FALSE"])
        self.assertEqual(self.p.read_item(i, "WITH_UNITS", b"\x02\x04"), ["TRUE", "FALSE"])
        # self.assertEqual(self.p.read("ITEM", "WITH_UNITS", b"\x08"), ["0x4 V"])
        # self.assertEqual(self.p.read_item(i, "WITH_UNITS", b"\x08"), ["0x4 V"])
        self.p.define_item("item2", 0, 0, "DERIVED")
        i = self.p.get_item("ITEM2")
        i.units = "V"
        i.read_conversion = GenericConversion("[1,2,3,4,5]")
        self.assertEqual(self.p.read("ITEM2", "FORMATTED", ""), ["1 V", "2 V", "3 V", "4 V", "5 V"])
        self.assertEqual(self.p.read("ITEM2", "WITH_UNITS", ""), ["1 V", "2 V", "3 V", "4 V", "5 V"])


class PacketReadDerived(unittest.TestCase):
    def setUp(self):
        self.p = Packet("tgt", "pkt")

    def test_returns_none_if_no_read_conversion_defined(self):
        self.p.append_item("item", 0, "DERIVED")
        i = self.p.get_item("ITEM")
        i.format_string = "0x%x"
        i.states = {"TRUE": 1, "FALSE": 0}
        i.units = "V"
        self.assertIsNone(self.p.read("ITEM", "RAW", ""))
        self.assertIsNone(self.p.read_item(i, "RAW", ""))

    def test_reads_the_raw_value(self):
        self.p.append_item("item", 0, "DERIVED")
        i = self.p.get_item("ITEM")
        i.format_string = "0x%x"
        i.states = {"TRUE": 1, "FALSE": 0}
        i.units = "V"
        i.read_conversion = GenericConversion("0")
        self.assertEqual(self.p.read("ITEM", "RAW", ""), 0)
        self.assertEqual(self.p.read_item(i, "RAW", ""), 0)
        i.read_conversion = GenericConversion("1")
        self.assertEqual(self.p.read("ITEM", "RAW", ""), 1)
        self.assertEqual(self.p.read_item(i, "RAW", ""), 1)

    def test_reads_the_converted_value(self):
        self.p.append_item("item", 0, "DERIVED")
        i = self.p.get_item("ITEM")
        i.format_string = "0x%x"
        i.states = {"TRUE": 1, "FALSE": 0}
        i.units = "V"
        i.read_conversion = GenericConversion("0")
        self.assertEqual(self.p.read("ITEM", "CONVERTED", ""), "FALSE")
        self.assertEqual(self.p.read_item(i, "CONVERTED", ""), "FALSE")
        i.read_conversion = GenericConversion("1")
        self.assertEqual(self.p.read("ITEM", "CONVERTED", ""), "TRUE")
        self.assertEqual(self.p.read_item(i, "CONVERTED", ""), "TRUE")

    def test_reads_the_formatted_value(self):
        self.p.append_item("item", 0, "DERIVED")
        i = self.p.get_item("ITEM")
        i.format_string = "0x%x"
        i.states = {"TRUE": 1, "FALSE": 0}
        i.units = "V"
        i.read_conversion = GenericConversion("3")
        self.assertEqual(self.p.read("ITEM", "FORMATTED", ""), "0x3 V")
        self.assertEqual(self.p.read_item(i, "FORMATTED", ""), "0x3 V")

    def test_reads_the_with_units_value(self):
        self.p.append_item("item", 0, "DERIVED")
        i = self.p.get_item("ITEM")
        i.format_string = "0x%x"
        i.states = {"TRUE": 1, "FALSE": 0}
        i.units = "V"
        i.read_conversion = GenericConversion("3")
        self.assertEqual(self.p.read("ITEM", "WITH_UNITS", ""), "0x3 V")
        self.assertEqual(self.p.read_item(i, "WITH_UNITS", ""), "0x3 V")

    def test_reads_the_time(self):
        self.p.define_item(
            "PACKET_TIMESECONDS",
            0,
            0,
            "DERIVED",
            None,
            "BIG_ENDIAN",
            "ERROR",
            "%0.6f",
            PacketTimeSecondsConversion(),
        )
        self.p.define_item(
            "RECEIVED_TIMESECONDS",
            0,
            0,
            "DERIVED",
            None,
            "BIG_ENDIAN",
            "ERROR",
            "%0.6f",
            ReceivedTimeSecondsConversion(),
        )
        seconds = self.p.read("PACKET_TIMESECONDS")
        self.assertEqual(0, seconds)
        seconds = self.p.read("RECEIVED_TIMESECONDS")
        self.assertEqual(0, seconds)
        time = datetime.now(timezone.utc)
        self.p.received_time = time
        seconds = self.p.read("PACKET_TIMESECONDS")
        self.assertEqual(time.timestamp(), seconds)
        seconds = self.p.read("RECEIVED_TIMESECONDS")
        self.assertEqual(time.timestamp(), seconds)

        time2 = datetime.now(timezone.utc)
        self.p.packet_time = time2
        seconds = self.p.read("PACKET_TIMESECONDS")
        self.assertAlmostEqual(time2.timestamp(), seconds, 3)
        seconds = self.p.read("RECEIVED_TIMESECONDS")
        self.assertEqual(time.timestamp(), seconds)


class PacketWrite(unittest.TestCase):
    def setUp(self):
        self.p = Packet("tgt", "pkt")
        self.buffer = bytearray(b"\x00\x00\x00\x00")

    def test_complains_about_unknown_value_type(self):
        self.p.append_item("item", 32, "UINT")
        i = self.p.get_item("ITEM")
        with self.assertRaisesRegex(
            ValueError,
            "Unknown value type 'MINE', must be 'RAW', 'CONVERTED', or 'FORMATTED'",
        ):
            self.p.write("ITEM", 0, "MINE")
        with self.assertRaisesRegex(
            ValueError,
            "Unknown value type 'MINE', must be 'RAW', 'CONVERTED', or 'FORMATTED'",
        ):
            self.p.write("ITEM", 0, "MINE")
        with self.assertRaisesRegex(
            ValueError,
            "Unknown value type 'MINE', must be 'RAW', 'CONVERTED', or 'FORMATTED'",
        ):
            self.p.write_item(i, 0, "MINE")
        with self.assertRaisesRegex(
            ValueError,
            "Unknown value type 'ABCDEFGHIJ...', must be 'RAW', 'CONVERTED', or 'FORMATTED'",
        ):
            self.p.write_item(i, 0, "ABCDEFGHIJKLMNOPQRSTUVWXYZ")
        with self.assertRaisesRegex(
            ValueError,
            "Unknown value type '.*', must be 'RAW', 'CONVERTED', or 'FORMATTED'",
        ):
            self.p.write("ITEM", 0x01020304, "\x00")

    def test_writes_the_raw_value(self):
        self.p.append_item("item", 32, "UINT")
        i = self.p.get_item("ITEM")
        self.p.write("ITEM", 0x01020304, "RAW", self.buffer)
        self.assertEqual(self.buffer, b"\x01\x02\x03\x04")
        self.p.write_item(i, 0x05060708, "RAW", self.buffer)
        self.assertEqual(self.buffer, b"\x05\x06\x07\x08")

    def test_clears_the_read_cache(self):
        self.p.append_item("item", 8, "UINT")
        i = self.p.get_item("ITEM")
        self.p.buffer = b"\x04"
        cache = self.p.read_conversion_cache
        i.read_conversion = GenericConversion("value / 2")
        self.assertEqual(cache, {})
        self.assertEqual(self.p.read("ITEM"), 2)
        cache = self.p.read_conversion_cache
        self.assertEqual(cache[i.name], 2)
        self.p.write("ITEM", 0x08, "RAW")
        self.assertEqual(self.p.buffer, bytearray(b"\x08"))
        cache = self.p.read_conversion_cache
        self.assertIsNone(cache.get(i.name))
        self.assertEqual(self.p.read("ITEM"), 4)
        self.assertEqual(cache[i.name], 4)

    def test_writes_the_converted_value(self):
        self.p.append_item("item", 8, "UINT")
        i = self.p.get_item("ITEM")
        self.p.write("ITEM", 1, "CONVERTED", self.buffer)
        self.assertEqual(self.buffer, b"\x01\x00\x00\x00")
        self.p.write_item(i, 2, "CONVERTED", self.buffer)
        self.assertEqual(self.buffer, b"\x02\x00\x00\x00")
        i.write_conversion = GenericConversion("value / 2")
        self.p.write("ITEM", 1, "CONVERTED", self.buffer)
        self.assertEqual(self.buffer, b"\x00\x00\x00\x00")
        self.p.write_item(i, 2, "CONVERTED", self.buffer)
        self.assertEqual(self.buffer, b"\x01\x00\x00\x00")

    def test_writes_the_converted_value_with_states(self):
        self.p.append_item("item", 8, "UINT")
        i = self.p.get_item("ITEM")
        i.states = {"TRUE": 1, "FALSE": 2}
        self.p.write("ITEM", 3, "CONVERTED", self.buffer)
        self.assertEqual(self.buffer, b"\x03\x00\x00\x00")
        self.p.write_item(i, 4, "CONVERTED", self.buffer)
        self.assertEqual(self.buffer, b"\x04\x00\x00\x00")
        self.p.write("ITEM", "TRUE", "CONVERTED", self.buffer)
        self.assertEqual(self.buffer, b"\x01\x00\x00\x00")
        self.p.write_item(i, "FALSE", "CONVERTED", self.buffer)
        self.assertEqual(self.buffer, b"\x02\x00\x00\x00")
        with self.assertRaisesRegex(ValueError, "Unknown state 'BLAH' for ITEM"):
            self.p.write_item(i, "BLAH", "CONVERTED", self.buffer)
        i.write_conversion = GenericConversion("value / 2")
        self.p.write("ITEM", 4, "CONVERTED", self.buffer)
        self.assertEqual(self.buffer, b"\x02\x00\x00\x00")
        self.p.write("ITEM", "TRUE", "CONVERTED", self.buffer)
        self.assertEqual(self.buffer, b"\x00\x00\x00\x00")
        self.p.write_item(i, "FALSE", "CONVERTED", self.buffer)
        self.assertEqual(self.buffer, b"\x01\x00\x00\x00")

    def test_does_not_write_a_none_value_as_a_state_named_none(self):
        # Ruby's nil.to_s.upcase is "" which never matches a state, but str(None).upper() is "NONE"
        self.p.append_item("item", 8, "UINT")
        i = self.p.get_item("ITEM")
        i.states = {"NONE": 1, "TRUE": 2}
        with self.assertRaises(TypeError):
            self.p.write_item(i, None, "CONVERTED", self.buffer)
        self.assertEqual(self.buffer, b"\x00\x00\x00\x00")

    def test_writes_the_converted_value_with_states_no_buffer(self):
        self.p.append_item("item", 8, "UINT")
        i = self.p.get_item("ITEM")
        i.states = {"ZERO": 0, "TRUE": 1, "FALSE": 2}
        self.p.write("ITEM", 3)
        self.assertEqual(self.p.buffer, b"\x03")
        self.p.write_item(i, 4)
        self.assertEqual(self.p.buffer, b"\x04")
        self.p.write("ITEM", "TRUE")
        self.assertEqual(self.p.buffer, b"\x01")
        self.p.write_item(i, "FALSE")
        self.assertEqual(self.p.buffer, b"\x02")
        self.p.write_item(i, "ZERO")
        self.assertEqual(self.p.buffer, b"\x00")

    def test_writes_a_float_value_with_nan_infinite(self):
        self.p.append_item("item", 32, "FLOAT")
        self.assertEqual(len(self.p.buffer), 4)
        self.p.write("ITEM", 5.5)
        self.assertEqual(5.5, self.p.read("ITEM"))
        self.assertEqual(len(self.p.buffer), 4)
        self.p.write("ITEM", float("nan"))
        self.assertTrue(math.isnan(self.p.read("ITEM")))
        self.assertEqual(len(self.p.buffer), 4)
        self.p.write("ITEM", float("inf"))
        self.assertTrue(math.isinf(self.p.read("ITEM")))
        self.assertEqual(len(self.p.buffer), 4)
        self.p.write("ITEM", float("-inf"))
        self.assertTrue(math.isinf(-self.p.read("ITEM")))
        self.assertEqual(len(self.p.buffer), 4)

    def test_complains_about_the_formatted_value_type(self):
        self.p.append_item("item", 8, "UINT")
        i = self.p.get_item("ITEM")
        with self.assertRaisesRegex(ValueError, "Invalid value type on write: FORMATTED"):
            self.p.write("ITEM", 3, "FORMATTED", self.buffer)
        with self.assertRaisesRegex(ValueError, "Invalid value type on write: FORMATTED"):
            self.p.write_item(i, 3, "FORMATTED", self.buffer)

    def test_complains_about_the_with_units_value_type(self):
        self.p.append_item("item", 8, "UINT")
        i = self.p.get_item("ITEM")
        with self.assertRaisesRegex(ValueError, "Invalid value type on write: WITH_UNITS"):
            self.p.write("ITEM", 3, "WITH_UNITS", self.buffer)
        with self.assertRaisesRegex(ValueError, "Invalid value type on write: WITH_UNITS"):
            self.p.write_item(i, 3, "WITH_UNITS", self.buffer)


class PacketReadItems(unittest.TestCase):
    def test_reads_lists_of_items(self):
        p = Packet("tgt", "pkt")
        i1 = p.append_item("test1", 8, "UINT", 16)
        i2 = p.append_item("test2", 16, "UINT")
        i2.states = {"TRUE": 0x0304}
        i3 = p.append_item("test3", 32, "UINT")
        i3.read_conversion = GenericConversion("value / 2")
        i4 = p.define_item("test4", 0, 0, "DERIVED")
        i4.read_conversion = GenericConversion("packet.read('TEST1')")

        p.buffer = b"\x01\x02\x03\x04\x04\x06\x08\x0a"
        vals = p.read_items([i1, i2, i3, i4], "RAW")
        self.assertEqual(vals["TEST1"], [1, 2])
        self.assertEqual(vals["TEST2"], 0x0304)
        self.assertEqual(vals["TEST3"], 0x0406080A)
        self.assertEqual(vals["TEST4"], [1, 2])

        vals = p.read_items([i1, i2, i3, i4], "CONVERTED")
        self.assertEqual(vals["TEST1"], [1, 2])
        self.assertEqual(vals["TEST2"], "TRUE")
        self.assertEqual(vals["TEST3"], 0x02030405)
        self.assertEqual(vals["TEST4"], [1, 2])


class PacketWriteItems(unittest.TestCase):
    def test_writes_lists_of_items(self):
        p = Packet("tgt", "pkt")
        i1 = p.append_item("test1", 8, "UINT", 16)
        i2 = p.append_item("test2", 16, "UINT")
        i2.states = {"TRUE": 0x0304}
        i3 = p.append_item("test3", 32, "UINT")
        i3.read_conversion = GenericConversion("value / 2")
        i4 = p.define_item("test4", 0, 0, "DERIVED")
        i4.read_conversion = GenericConversion("packet.read('TEST1')")

        p.buffer = b"\x01\x02\x03\x04\x04\x06\x08\x0a"
        p.write_items([i1, i2, i3, i4], [[3, 4], 2, 1, None], "RAW")
        vals = p.read_items([i1, i2, i3, i4], "RAW")
        self.assertEqual(vals["TEST1"], [3, 4])
        self.assertEqual(vals["TEST2"], 0x0002)
        self.assertEqual(vals["TEST3"], 0x00000001)
        self.assertEqual(vals["TEST4"], [3, 4])

        p.write_items([i1, i2, i3], [[3, 4], 2, 1, None], "CONVERTED")
        vals = p.read_items([i1, i2, i3, i4], "RAW")
        self.assertEqual(vals["TEST1"], [3, 4])
        self.assertEqual(vals["TEST2"], 0x0002)
        self.assertEqual(vals["TEST3"], 0x00000001)
        self.assertEqual(vals["TEST4"], [3, 4])


class PacketReadAll(unittest.TestCase):
    def test_defaults_to_read_all_converted_items(self):
        p = Packet("tgt", "pkt")
        p.append_item("test1", 8, "UINT", 16)
        p.append_item("test2", 16, "UINT")
        i = p.get_item("TEST2")
        i.states = {"TRUE": 0x0304}
        p.append_item("test3", 32, "UINT")
        i = p.get_item("TEST3")
        i.read_conversion = GenericConversion("value / 2")

        p.buffer = b"\x01\x02\x03\x04\x04\x06\x08\x0a"
        vals = p.read_all()
        self.assertEqual(vals[0][0], "TEST1")
        self.assertEqual(vals[1][0], "TEST2")
        self.assertEqual(vals[2][0], "TEST3")
        self.assertEqual(vals[0][1], [1, 2])
        self.assertEqual(vals[1][1], "TRUE")
        self.assertEqual(vals[2][1], 0x02030405)


class PacketReadAllWithLimitsStates(unittest.TestCase):
    def test_returns_an_array_of_items_with_their_limit_states(self):
        p = Packet("tgt", "pkt")
        p.append_item("test1", 8, "UINT")
        i = p.get_item("TEST1")
        i.states = {"TRUE": 1, "FALSE": 0}
        i.state_colors = {"TRUE": "GREEN", "FALSE": "RED"}
        p.update_limits_items_cache(i)
        p.write("TEST1", 0)
        p.enable_limits("TEST1")
        p.append_item("test2", 16, "UINT")
        i = p.get_item("TEST2")
        i.limits.values = {"DEFAULT": [1, 2, 4, 5]}
        p.write("TEST2", 3)
        p.enable_limits("TEST2")
        p.update_limits_items_cache(i)
        p.check_limits()

        vals = p.read_all_with_limits_states()
        self.assertEqual(vals[0][0], "TEST1")
        self.assertEqual(vals[1][0], "TEST2")
        self.assertEqual(vals[0][1], "FALSE")
        self.assertEqual(vals[1][1], 3)
        self.assertEqual(vals[0][2], "RED")
        self.assertEqual(vals[1][2], "GREEN")


class PacketFormatted(unittest.TestCase):
    def test_prints_out_all_the_items(self):
        p = Packet("tgt", "pkt")
        p.append_item("test1", 8, "UINT", 16)
        p.write("test1", [1, 2])
        p.append_item("test2", 16, "UINT")
        i = p.get_item("TEST2")
        i.states = {"TRUE": 0x0304}
        p.write("test2", 0x0304)
        p.append_item("test3", 32, "UINT")
        i = p.get_item("TEST3")
        i.read_conversion = GenericConversion("value / 2")
        p.write("test3", 0x0406080A)
        p.append_item("test4", 32, "BLOCK")
        i = p.get_item("TEST4")
        i.read_conversion = GenericConversion("str(value)")
        p.write("test4", b"Test")
        self.assertIn("TEST1: [1, 2]", p.formatted())
        self.assertIn("TEST2: TRUE", p.formatted())
        self.assertIn(f"TEST3: {0x02030405}", p.formatted())
        self.assertIn("TEST4: bytearray(b'Test')", p.formatted())
        # Test the data_type parameter
        self.assertIn("TEST1: [1, 2]", p.formatted("RAW"))
        self.assertIn(f"TEST2: {0x0304}", p.formatted("RAW"))
        self.assertIn(f"TEST3: {0x0406080A}", p.formatted("RAW"))
        self.assertIn("00000000: 54 65 73 74", p.formatted("RAW"))
        # Test the indent parameter
        self.assertIn("    TEST1: [1, 2]", p.formatted("CONVERTED", 4))
        # Test the buffer parameter
        buffer = b"\x02\x03\x04\x05\x00\x00\x00\x02\x44\x45\x41\x44"
        self.assertIn("TEST1: [2, 3]", p.formatted("CONVERTED", 0, buffer))
        self.assertIn(f"TEST2: {0x0405}", p.formatted("CONVERTED", 0, buffer))
        self.assertIn("TEST3: 1", p.formatted("CONVERTED", 0, buffer))
        self.assertIn("TEST4: b'DEAD'", p.formatted("CONVERTED", 0, buffer))
        # Test the ignored parameter
        string = p.formatted("CONVERTED", 0, p.buffer, ["TEST1", "TEST4"])
        self.assertNotIn("TEST1", string)
        self.assertIn("TEST2: TRUE", string)
        self.assertIn(f"TEST3: {0x02030405}", string)
        self.assertNotIn("TEST4", string)


class PacketCheckBitOffsets(unittest.TestCase):
    def test_complains_about_overlapping_items(self):
        p = Packet("tgt1", "pkt1")
        p.define_item("item1", 0, 8, "UINT")
        p.define_item("item2", 0, 8, "UINT")
        offsets = p.check_bit_offsets()
        # This is a bit overkill for test cocde but it makes SonarQube happy
        if len(offsets) > 0:
            self.assertEqual(
                offsets[0],
                "Bit definition overlap at bit offset 0 for packet TGT1 PKT1 items ITEM2 and ITEM1",
            )
        else:
            self.fail("No overlap detected")

    def test_does_not_complain_with_non_overlapping_negative_offsets(self):
        p = Packet("tgt1", "pkt1")
        p.define_item("item1", 0, 8, "UINT")
        p.define_item("item2", 8, -16, "BLOCK")
        p.define_item("item3", -16, 16, "UINT")
        offsets = p.check_bit_offsets()
        self.assertEqual(offsets, [])

    def test_complains_with_overlapping_negative_offsets(self):
        p = Packet("tgt1", "pkt1")
        p.define_item("item1", 0, 8, "UINT")
        p.define_item("item2", 8, -16, "BLOCK")
        p.define_item("item3", -17, 16, "UINT")
        offsets = p.check_bit_offsets()
        if len(offsets) > 0:
            self.assertEqual(
                offsets[0],
                "Bit definition overlap at bit offset -17 for packet TGT1 PKT1 items ITEM3 and ITEM2",
            )
        else:
            self.fail("No overlap detected")

    def test_complains_about_intersecting_items(self):
        p = Packet("tgt1", "pkt1")
        p.define_item("item1", 0, 32, "UINT")
        p.define_item("item2", 16, 32, "UINT")
        offsets = p.check_bit_offsets()
        if len(offsets) > 0:
            self.assertEqual(
                offsets[0],
                "Bit definition overlap at bit offset 16 for packet TGT1 PKT1 items ITEM2 and ITEM1",
            )
        else:
            self.fail("No overlap detected")

    def test_complains_about_array_overlapping_items(self):
        p = Packet("tgt1", "pkt1")
        p.define_item("item1", 0, 8, "UINT", 32)
        p.define_item("item2", 0, 8, "UINT", 32)
        offsets = p.check_bit_offsets()
        if len(offsets) > 0:
            self.assertEqual(
                offsets[0],
                "Bit definition overlap at bit offset 0 for packet TGT1 PKT1 items ITEM2 and ITEM1",
            )
        else:
            self.fail("No overlap detected")

    def test_does_not_complain_with_array_non_overlapping_negative_offsets(self):
        p = Packet("tgt1", "pkt1")
        p.define_item("item1", 0, 8, "UINT")
        p.define_item("item2", 8, 8, "INT", -16)
        p.define_item("item3", -16, 16, "UINT")
        offsets = p.check_bit_offsets()
        self.assertEqual(offsets, [])

    def test_complains_with_array_overlapping_negative_offsets(self):
        p = Packet("tgt1", "pkt1")
        p.define_item("item1", 0, 8, "UINT")
        p.define_item("item2", 8, 8, "INT", -16)
        p.define_item("item3", -17, 16, "UINT")
        offsets = p.check_bit_offsets()
        if len(offsets) > 0:
            self.assertEqual(
                offsets[0],
                "Bit definition overlap at bit offset -17 for packet TGT1 PKT1 items ITEM3 and ITEM2",
            )
        else:
            self.fail("No overlap detected")

    def test_complains_about_array_intersecting_items(self):
        p = Packet("tgt1", "pkt1")
        p.define_item("item1", 0, 8, "UINT", 32)
        p.define_item("item2", 16, 8, "UINT", 32)
        offsets = p.check_bit_offsets()
        if len(offsets) > 0:
            self.assertEqual(
                offsets[0],
                "Bit definition overlap at bit offset 16 for packet TGT1 PKT1 items ITEM2 and ITEM1",
            )
        else:
            self.fail("No overlap detected")

    def test_does_not_complain_about_nonoverlapping_big_endian_bitfields(self):
        p = Packet("tgt1", "pkt1")
        p.define_item("item1", 0, 12, "UINT", None, "BIG_ENDIAN")
        p.define_item("item2", 12, 4, "UINT", None, "BIG_ENDIAN")
        p.define_item("item3", 16, 16, "UINT", None, "BIG_ENDIAN")
        offsets = p.check_bit_offsets()
        self.assertEqual(offsets, [])

    def test_complains_about_overlapping_big_endian_bitfields(self):
        p = Packet("tgt1", "pkt1")
        p.define_item("item1", 0, 12, "UINT", None, "BIG_ENDIAN")
        p.define_item("item2", 10, 6, "UINT", None, "BIG_ENDIAN")
        p.define_item("item3", 16, 16, "UINT", None, "BIG_ENDIAN")
        offsets = p.check_bit_offsets()
        if len(offsets) > 0:
            self.assertEqual(
                offsets[0],
                "Bit definition overlap at bit offset 10 for packet TGT1 PKT1 items ITEM2 and ITEM1",
            )
        else:
            self.fail("No overlap detected")

    def test_does_not_complain_about_nonoverlapping_little_endian_bitfields(self):
        p = Packet("tgt1", "pkt1")
        # bit offset in LITTLE_ENDIAN refers to MSB
        p.define_item("item1", 12, 12, "UINT", None, "LITTLE_ENDIAN")
        p.define_item("item2", 16, 16, "UINT", None, "LITTLE_ENDIAN")
        offsets = p.check_bit_offsets()
        self.assertEqual(offsets, [])

    def test_complains_about_overlapping_little_endian_bitfields(self):
        p = Packet("tgt1", "pkt1")
        # bit offset in LITTLE_ENDIAN refers to MSB
        p.define_item("item1", 12, 12, "UINT", None, "LITTLE_ENDIAN")
        p.define_item("item2", 10, 10, "UINT", None, "LITTLE_ENDIAN")
        offsets = p.check_bit_offsets()
        if len(offsets) > 0:
            self.assertEqual(
                offsets[0],
                "Bit definition overlap at bit offset 12 for packet TGT1 PKT1 items ITEM1 and ITEM2",
            )
        else:
            self.fail("No overlap detected")

    def test_does_not_complain_about_items_with_parent_item(self):
        # Items with parent_item are accessor-based items within a structure (e.g., JSON, CBOR)
        # that don't have meaningful bit positions - they share the parent's bit_offset
        p = Packet("tgt1", "pkt1")
        p.define_item("header", 0, 32, "UINT")
        p.define_item("json_struct", 32, 0, "BLOCK")

        # Simulate what structurize_item does: create child items with same bit_offset and parent_item reference
        item1 = p.define_item("json_struct.item1", 32, 0, "UINT")
        item1.parent_item = "JSON_STRUCT"
        item2 = p.define_item("json_struct.item2", 32, 0, "STRING")
        item2.parent_item = "JSON_STRUCT"
        item3 = p.define_item("json_struct.item3", 32, 0, "INT")
        item3.parent_item = "JSON_STRUCT"

        # Should not complain about the items with parent_item even though they share bit_offset
        offsets = p.check_bit_offsets()
        self.assertEqual(offsets, [])


class PacketIdItems(unittest.TestCase):
    def test_returns_an_array_of_the_identifying_items(self):
        p = Packet("tgt", "pkt")
        p.define_item(
            "item1",
            0,
            32,
            "FLOAT",
            None,
            "BIG_ENDIAN",
            "ERROR",
            "%5.1f",
            None,
            None,
            None,
        )
        p.define_item(
            "item2",
            64,
            32,
            "FLOAT",
            None,
            "BIG_ENDIAN",
            "ERROR",
            "%5.1f",
            None,
            None,
            5,
        )
        p.define_item(
            "item3",
            96,
            32,
            "FLOAT",
            None,
            "BIG_ENDIAN",
            "ERROR",
            "%5.1f",
            None,
            None,
            None,
        )
        p.define_item(
            "item4",
            32,
            32,
            "FLOAT",
            None,
            "BIG_ENDIAN",
            "ERROR",
            "%5.1f",
            None,
            None,
            6,
        )
        self.assertIsInstance(p.id_items, list)
        self.assertEqual(p.id_items[0].name, "ITEM4")
        self.assertEqual(p.id_items[1].name, "ITEM2")


class PacketReadIdValues(unittest.TestCase):
    def test_to_read_the_right_values(self):
        buffer = b"\x00\x00\x00\x04\x00\x00\x00\x03\x00\x00\x00\x02\x00\x00\x00\x01"
        p = Packet("tgt", "pkt")
        p.define_item("item1", 0, 32, "UINT", None, "BIG_ENDIAN", "ERROR", None, None, None, None)
        p.define_item("item2", 64, 32, "UINT", None, "BIG_ENDIAN", "ERROR", None, None, None, 0)
        p.define_item("item3", 96, 32, "UINT", None, "BIG_ENDIAN", "ERROR", None, None, None, None)
        p.define_item("item4", 32, 32, "UINT", None, "BIG_ENDIAN", "ERROR", None, None, None, 6)
        values = p.read_id_values(buffer)
        self.assertEqual(values[0], 3)
        self.assertEqual(values[1], 2)


class PacketIdentify(unittest.TestCase):
    def test_identifies_a_buffer_based_on_id_items(self):
        p = Packet("tgt", "pkt")
        p.append_item("item1", 8, "UINT")
        p.append_item("item2", 16, "UINT", None, "BIG_ENDIAN", "ERROR", None, None, None, 5)
        p.append_item("item3", 32, "UINT")
        self.assertTrue(p.identify(b"\x00\x00\x05\x01\x02\x03\x04"))
        self.assertFalse(p.identify(b"\x00\x00\x04\x01\x02\x03\x04"))
        self.assertFalse(p.identify(b"\x00"))

    def test_identifies_if_the_buffer_is_too_short(self):
        p = Packet("tgt", "pkt")
        p.append_item("item1", 8, "UINT")
        p.append_item("item2", 16, "UINT", None, "BIG_ENDIAN", "ERROR", None, None, None, 5)
        p.append_item("item3", 32, "UINT")
        self.assertTrue(p.identify(b"\x00\x00\x05\x01\x02\x03"))

    def test_identifies_if_the_buffer_is_too_long(self):
        p = Packet("tgt", "pkt")
        p.append_item("item1", 8, "UINT")
        p.append_item("item2", 16, "UINT", None, "BIG_ENDIAN", "ERROR", None, None, None, 5)
        p.append_item("item3", 32, "UINT")
        self.assertTrue(p.identify(b"\x00\x00\x05\x01\x02\x03\x04\x05"))


class PacketIdentified(unittest.TestCase):
    def test_returns_True_if_the_target_name_and_packet_name_are_set(self):
        self.assertFalse(Packet("TGT", None).identified())
        self.assertFalse(Packet(None, "PKT").identified())
        self.assertTrue(Packet("TGT", "PKT").identified())


class PacketRestoreDefaults(unittest.TestCase):
    def test_loads_a_template(self):
        p = Packet("tgt", "pkt")
        p.template = b'{"test": 1, "other": "value"}'
        self.assertEqual(p.buffer, b"")
        p.restore_defaults()
        self.assertEqual(p.buffer, b'{"test": 1, "other": "value"}')

    def test_writes_all_the_items_back_to_their_default_values(self):
        p = Packet("tgt", "pkt")
        p.append_item("test1", 8, "UINT", 16)
        i = p.get_item("TEST1")
        i.default = [3, 4]
        p.write("test1", [1, 2])
        p.append_item("test2", 16, "UINT")
        i = p.get_item("TEST2")
        i.default = 0x0102
        i.states = {"TRUE": 0x0304}
        p.write("test2", 0x0304)
        p.append_item("test3", 32, "UINT")
        i = p.get_item("TEST3")
        i.default = 0x02030405
        i.write_conversion = GenericConversion("value * 2")
        p.write("test3", 0x01020304)
        self.assertEqual(p.buffer, b"\x01\x02\x03\x04\x02\x04\x06\x08")
        p.restore_defaults()
        self.assertEqual(p.buffer, b"\x03\x04\x01\x02\x04\x06\x08\x0a")

    def test_writes_all_except_skipped_items_back_to_their_default_values(self):
        p = Packet("tgt", "pkt")
        p.append_item("test1", 8, "UINT", 16)
        i = p.get_item("TEST1")
        i.default = [3, 4]
        p.write("test1", [1, 2])
        p.append_item("test2", 16, "UINT")
        i = p.get_item("TEST2")
        i.default = 0x0102
        i.states = {"TRUE": 0x0304}
        p.write("test2", 0x0304)
        p.append_item("test3", 32, "UINT")
        i = p.get_item("TEST3")
        i.default = 0x02030405
        i.write_conversion = GenericConversion("value * 2")
        p.write("test3", 0x01020304)
        self.assertEqual(p.buffer, b"\x01\x02\x03\x04\x02\x04\x06\x08")
        p.restore_defaults(p.buffer_no_copy(), ["test1", "test2", "test3"])
        self.assertEqual(p.buffer, b"\x01\x02\x03\x04\x02\x04\x06\x08")
        p.restore_defaults(p.buffer_no_copy(), ["test1", "test3"])
        self.assertEqual(p.buffer, b"\x01\x02\x01\x02\x02\x04\x06\x08")
        p.restore_defaults(p.buffer_no_copy(), ["test3"])
        self.assertEqual(p.buffer, b"\x03\x04\x01\x02\x02\x04\x06\x08")
        p.restore_defaults(p.buffer_no_copy())
        self.assertEqual(p.buffer, b"\x03\x04\x01\x02\x04\x06\x08\x0a")

    def test_resets_the_packet_to_just_derived_items(self):
        p = Packet("tgt", "pkt")
        p.append_item("test1", 8, "UINT", 16)
        p.append_item("test2", 16, "UINT")
        i3 = p.define_item("test3", 0, 0, "DERIVED")
        i3.read_conversion = GenericConversion("packet.read('TEST1')")
        self.assertEqual(list(p.items.keys()), ["TEST1", "TEST2", "TEST3"])
        p.clear_all_non_derived_items()
        self.assertEqual(list(p.items.keys()), ["TEST3"])


class PacketLimits(unittest.TestCase):
    def test_enables_limits_on_each_packet_item(self):
        p = Packet("tgt", "pkt")
        p.append_item("test1", 8, "UINT", 16)
        p.append_item("test2", 16, "UINT")
        self.assertFalse(p.get_item("TEST1").limits.enabled)
        self.assertFalse(p.get_item("TEST2").limits.enabled)
        p.enable_limits("TEST1")
        self.assertTrue(p.get_item("TEST1").limits.enabled)
        self.assertFalse(p.get_item("TEST2").limits.enabled)
        p.enable_limits("TEST2")
        self.assertTrue(p.get_item("TEST1").limits.enabled)
        self.assertTrue(p.get_item("TEST2").limits.enabled)

    def test_disables_limits_on_each_packet_item(self):
        p = Packet("tgt", "pkt")
        p.append_item("test1", 8, "UINT")
        p.append_item("test2", 16, "UINT")
        p.enable_limits("TEST1")
        p.enable_limits("TEST2")
        self.assertTrue(p.get_item("TEST1").limits.enabled)
        self.assertTrue(p.get_item("TEST2").limits.enabled)
        p.disable_limits("TEST1")
        self.assertFalse(p.get_item("TEST1").limits.enabled)
        self.assertTrue(p.get_item("TEST2").limits.enabled)
        p.disable_limits("TEST2")
        self.assertFalse(p.get_item("TEST1").limits.enabled)
        self.assertFalse(p.get_item("TEST2").limits.enabled)

    def test_calls_the_limits_change_callback_for_items_with_a_limits_state(self):
        p = Packet("tgt", "pkt")
        p.append_item("test1", 8, "UINT")
        i = p.get_item("TEST1")
        i.limits.values = {"DEFAULT": [1, 2, 4, 5]}
        p.update_limits_items_cache(i)
        p.append_item("test2", 16, "UINT")
        i = p.get_item("TEST2")
        i.limits.values = {"DEFAULT": [1, 2, 4, 5]}
        p.update_limits_items_cache(i)
        p.write("TEST1", 3)
        p.write("TEST2", 3)
        p.enable_limits("TEST1")
        p.enable_limits("TEST2")

        mock = Mock()
        p.limits_change_callback = mock
        p.check_limits()
        calls = [
            call.call(p, p.get_item("TEST1"), None, 3, True),
            call.call(p, p.get_item("TEST2"), None, 3, True),
        ]
        mock.assert_has_calls(calls)
        p.disable_limits("TEST1")
        p.disable_limits("TEST2")
        calls = [
            call.call(p, p.get_item("TEST1"), "GREEN", None, False),
            call.call(p, p.get_item("TEST2"), "GREEN", None, False),
        ]
        mock.assert_has_calls(calls)
        self.assertFalse(p.get_item("TEST1").limits.enabled)
        self.assertFalse(p.get_item("TEST2").limits.enabled)

    def test_does_not_call_the_limits_change_callback_for_items_without_a_limits_state(self):
        p = Packet("tgt", "pkt")
        p.append_item("test1", 8, "UINT")
        i = p.get_item("TEST1")
        i.limits.values = {"DEFAULT": [1, 2, 4, 5]}
        p.update_limits_items_cache(i)
        mock = Mock()
        p.limits_change_callback = mock
        p.disable_limits("TEST1")  # Never checked so no state
        self.assertFalse(i.limits.enabled)
        self.assertEqual(mock.mock_calls, [])

    def test_returns_all_items_with_limits(self):
        p = Packet("tgt", "pkt")
        p.append_item("test1", 8, "UINT")
        p.enable_limits("TEST1")
        p.append_item("test2", 16, "UINT")
        p.enable_limits("TEST2")
        self.assertEqual(p.limits_items, [])

        test1 = p.get_item("TEST1")
        test1.limits.values = {"DEFAULT": [1, 2, 4, 5]}
        p.update_limits_items_cache(test1)
        self.assertEqual(p.limits_items, [test1])
        test2 = p.get_item("TEST2")
        test2.limits.values = {"DEFAULT": [1, 2, 4, 5]}
        p.update_limits_items_cache(test2)
        self.assertEqual(p.limits_items, [test1, test2])

    def test_returns_an_array_indicating_all_items_out_of_limits(self):
        p = Packet("tgt", "pkt")
        p.append_item("test1", 8, "UINT")
        i = p.get_item("TEST1")
        i.limits.values = {"DEFAULT": [1, 2, 4, 5]}
        p.update_limits_items_cache(i)
        p.enable_limits("TEST1")
        p.write("TEST1", 3)
        p.append_item("test2", 16, "UINT")
        i = p.get_item("TEST2")
        i.limits.values = {"DEFAULT": [1, 2, 4, 5]}
        p.update_limits_items_cache(i)
        p.write("TEST2", 3)
        p.enable_limits("TEST2")
        p.check_limits()
        self.assertEqual(p.out_of_limits(), [])

        p.write("TEST1", 6)
        p.check_limits()
        self.assertEqual(p.out_of_limits(), [["TGT", "PKT", "TEST1", "RED_HIGH"]])
        p.write("TEST2", 2)
        p.check_limits()
        self.assertEqual(
            p.out_of_limits(),
            [
                ["TGT", "PKT", "TEST1", "RED_HIGH"],
                ["TGT", "PKT", "TEST2", "YELLOW_LOW"],
            ],
        )


class PacketCheckLimits(unittest.TestCase):
    def setUp(self):
        self.p = Packet("tgt", "pkt")
        self.p.append_item("test1", 8, "UINT")
        self.p.append_item("test2", 16, "UINT")
        self.p.append_item("test3", 32, "FLOAT")

    def test_does_not_call_the_limits_change_callback_if_limits_are_disabled(self):
        self.assertFalse(self.p.get_item("TEST1").limits.enabled)
        self.assertFalse(self.p.get_item("TEST2").limits.enabled)
        mock = Mock()
        self.p.limits_change_callback = mock
        self.p.check_limits()
        mock.assert_not_called()

    def test_handles_states_without_state_colors_on_an_item_with_limits_values(self):
        test1 = self.p.get_item("TEST1")
        test1.states = {"TRUE": 1, "FALSE": 0}
        test1.limits.values = {"DEFAULT": [1, 2, 4, 5]}
        self.p.update_limits_items_cache(test1)
        self.p.enable_limits("TEST1")
        self.p.write("TEST1", 0)
        self.p.check_limits()
        self.assertIsNone(test1.limits.state)

    def test_calls_the_limits_change_callback(self):
        test1 = self.p.get_item("TEST1")
        self.assertFalse(test1.limits.enabled)
        test1.states = {"TRUE": 1, "FALSE": 0}
        test1.state_colors = {"TRUE": "GREEN", "FALSE": "RED"}
        self.p.update_limits_items_cache(test1)
        self.p.write("TEST1", 0)
        self.p.enable_limits("TEST1")
        test2 = self.p.get_item("TEST2")
        self.assertFalse(test2.limits.enabled)
        test2.states = {"TRUE": 1, "FALSE": 0}
        test2.state_colors = {"TRUE": "RED", "FALSE": "GREEN"}
        self.p.write("TEST2", 0)
        self.p.enable_limits("TEST2")
        self.p.update_limits_items_cache(test2)

        # Mock the callback so we can see if it is called properly:
        mock = Mock()
        self.p.limits_change_callback = mock

        # Check the limits for the first time, TEST1 should be 'RED' and TEST2
        # should be 'GREEN'
        self.p.check_limits()
        self.assertEqual(test1.limits.state, "RED")
        self.assertEqual(test2.limits.state, "GREEN")
        calls = [
            call(self.p, test1, None, "FALSE", True),
            call(self.p, test2, None, "FALSE", True),
        ]
        mock.assert_has_calls(calls)

        # Change the TEST2 state to 'RED', we were previously 'GREEN'
        self.p.write("TEST2", 1)
        self.p.check_limits()
        self.assertEqual(test2.limits.state, "RED")
        mock.assert_called_with(self.p, test2, "GREEN", "TRUE", True)

        # # Change the TEST2 value to something that doesn't map to a state
        self.p.write("TEST2", 2)
        self.p.check_limits()
        self.assertIsNone(test2.limits.state)
        mock.assert_called_with(self.p, test2, "RED", 2, False)

    def test_uses_the_state_colors_of_the_limits_set_and_falls_back_to_default(self):
        test1 = self.p.get_item("TEST1")
        test1.states = {"ON": 1, "OFF": 0, "ERROR": 2}
        test1.state_colors = {"ON": "GREEN", "OFF": "YELLOW"}
        test1.limits.state_colors = {"TVAC": {"ON": "RED", "ERROR": "BLUE"}}
        self.p.update_limits_items_cache(test1)
        self.p.enable_limits("TEST1")

        expected = [
            (1, "DEFAULT", "GREEN"),
            (1, "TVAC", "RED"),
            (0, "TVAC", "YELLOW"),  # Not in TVAC so uses the DEFAULT color
            (2, "DEFAULT", None),
            (2, "TVAC", "BLUE"),
            (1, "UNKNOWN", "GREEN"),  # A set without state colors uses DEFAULT
        ]
        for value, limits_set, state in expected:
            self.p.write("TEST1", value)
            self.p.check_limits(limits_set)
            self.assertEqual(test1.limits.state, state, f"value {value} in {limits_set}")

    def test_checks_an_item_whose_only_state_colors_are_in_a_limits_set(self):
        test1 = self.p.get_item("TEST1")
        test1.states = {"ON": 1, "OFF": 0}
        # LIMITS TVAC with LIMITS_STATE and no STATE colors or DEFAULT set
        test1.limits.state_colors = {"TVAC": {"ON": "RED"}}
        self.p.update_limits_items_cache(test1)
        self.p.enable_limits("TEST1")
        self.p.write("TEST1", 1)
        self.p.check_limits("DEFAULT")
        self.assertIsNone(test1.limits.state)
        self.p.check_limits("TVAC")
        self.assertEqual(test1.limits.state, "RED")
        self.p.check_limits("DEFAULT")
        self.assertIsNone(test1.limits.state)

    def test_clears_the_state_of_an_item_whose_only_state_colors_are_in_another_limits_set(self):
        test1 = self.p.get_item("TEST1")
        test1.states = {"ON": 1, "OFF": 0}
        test1.limits.state_colors = {"TVAC": {"ON": "RED"}}
        self.p.update_limits_items_cache(test1)
        self.p.enable_limits("TEST1")
        self.p.write("TEST1", 1)
        self.p.check_limits("TVAC")
        self.assertEqual(test1.limits.state, "RED")

        mock = Mock()
        self.p.limits_change_callback = mock
        self.p.clear_limits_states_without_set("TVAC")
        self.assertEqual(test1.limits.state, "RED")
        self.p.clear_limits_states_without_set("DEFAULT")
        self.assertIsNone(test1.limits.state)
        # Already cleared so the callback isn't called again
        self.p.clear_limits_states_without_set("DEFAULT")
        mock.assert_called_once_with(self.p, test1, "RED", None, False)

    def test_clears_the_state_of_an_item_without_colors_in_the_limits_set_without_reading_the_packet(self):
        test1 = self.p.get_item("TEST1")
        test1.states = {"ON": 1, "OFF": 0}
        test1.limits.state_colors = {"TVAC": {"ON": "RED"}}
        self.p.update_limits_items_cache(test1)
        self.p.enable_limits("TEST1")
        self.p.write("TEST1", 1)
        self.p.check_limits("TVAC")
        self.assertEqual(test1.limits.state, "RED")

        # e.g. a short packet or a read conversion that raises
        with patch.object(self.p, "read_item") as read_item:
            self.p.clear_limits_states_without_set("DEFAULT")
        read_item.assert_not_called()
        self.assertIsNone(test1.limits.state)

    def test_checks_the_last_limits_checked_state_rather_than_a_stored_packet_in_the_buffer(self):
        test1 = self.p.get_item("TEST1")
        test1.states = {"ON": 1, "OFF": 0}
        test1.state_colors = {"ON": "RED"}
        test1.limits.state_colors = {"TVAC": {"ON": "GREEN"}}
        self.p.update_limits_items_cache(test1)
        self.p.enable_limits("TEST1")
        self.p.write("TEST1", 1)
        self.p.check_limits("DEFAULT")
        self.assertEqual(test1.limits.state, "RED")

        # A stored packet decommutated without limits checking (stored limits
        # mode DISABLE) leaves OFF, which has no color, in the buffer
        self.p.stored = True
        self.p.write("TEST1", 0)
        self.p.clear_limits_states_without_set("TVAC")
        # The realtime ON still has a color so its state isn't cleared
        self.assertEqual(test1.limits.state, "RED")

    def test_clears_later_items_when_an_item_with_state_cant_be_read(self):
        test1 = self.p.get_item("TEST1")
        test1.states = {"ON": 1, "OFF": 0}
        test1.state_colors = {"ON": "RED"}
        test1.limits.state_colors = {"TVAC": {"ON": "GREEN"}}
        # Raises ZeroDivisionError when the value is 0
        test1.read_conversion = GenericConversion("value // value")
        test2 = self.p.get_item("TEST2")
        test2.states = {"ON": 1, "OFF": 0}
        test2.limits.state_colors = {"TVAC": {"ON": "RED"}}
        self.p.update_limits_items_cache(test1)
        self.p.update_limits_items_cache(test2)
        self.p.enable_limits("TEST1")
        self.p.enable_limits("TEST2")
        self.p.write("TEST1", 1)
        self.p.write("TEST2", 1)
        self.p.check_limits("TVAC")
        self.assertEqual(test1.limits.state, "GREEN")
        self.assertEqual(test2.limits.state, "RED")

        # The conversion raises on the buffer, e.g. one that is all zeros
        self.p.write("TEST1", 0)
        self.p.clear_limits_states_without_set("DEFAULT")
        self.assertEqual(test1.limits.state, "GREEN")
        self.assertIsNone(test2.limits.state)

    def test_resets_a_pending_persistence_count_when_the_limits_set_has_no_colors(self):
        test1 = self.p.get_item("TEST1")
        test1.states = {"ON": 1, "OFF": 0}
        test1.limits.state_colors = {"TVAC": {"ON": "RED"}}
        test1.limits.persistence_setting = 3
        self.p.update_limits_items_cache(test1)
        self.p.enable_limits("TEST1")
        self.p.write("TEST1", 1)
        for _ in range(2):
            self.p.check_limits("TVAC")
        self.assertEqual(test1.limits.persistence_count, 2)

        self.p.clear_limits_states_without_set("DEFAULT")
        self.assertEqual(test1.limits.persistence_count, 0)
        self.p.check_limits("TVAC")
        self.assertIsNone(test1.limits.state)

    def test_clears_the_state_of_an_item_whose_current_state_has_no_color_in_the_limits_set(self):
        test1 = self.p.get_item("TEST1")
        test1.states = {"ON": 1, "OFF": 0, "ERROR": 2}
        test1.state_colors = {"ON": "GREEN"}
        test1.limits.state_colors = {"TVAC": {"ON": "RED", "ERROR": "BLUE"}}
        self.p.update_limits_items_cache(test1)
        self.p.enable_limits("TEST1")

        # ON has a DEFAULT color so it keeps its state until its next check
        self.p.write("TEST1", 1)
        self.p.check_limits("TVAC")
        self.assertEqual(test1.limits.state, "RED")
        self.p.clear_limits_states_without_set("DEFAULT")
        self.assertEqual(test1.limits.state, "RED")

        # ERROR only has a TVAC color
        self.p.write("TEST1", 2)
        self.p.check_limits("TVAC")
        self.assertEqual(test1.limits.state, "BLUE")
        self.p.clear_limits_states_without_set("SAFE")
        self.assertIsNone(test1.limits.state)

    def test_restarts_persistence_when_limits_are_disabled_and_re_enabled(self):
        test1 = self.p.get_item("TEST1")
        test1.states = {"ON": 1, "OFF": 0}
        test1.state_colors = {"ON": "RED"}
        test1.limits.persistence_setting = 3
        self.p.update_limits_items_cache(test1)
        self.p.enable_limits("TEST1")
        self.p.write("TEST1", 1)
        for _ in range(2):
            self.p.check_limits()
        self.assertIsNone(test1.limits.state)
        self.assertEqual(test1.limits.persistence_count, 2)

        self.p.disable_limits("TEST1")
        self.assertEqual(test1.limits.persistence_count, 0)
        self.p.enable_limits("TEST1")
        self.p.check_limits()
        self.assertIsNone(test1.limits.state)
        for _ in range(2):
            self.p.check_limits()
        self.assertEqual(test1.limits.state, "RED")

    def test_doesnt_color_array_items_with_state(self):
        self.p.append_item("ARR", 8, "UINT", 16)
        arr = self.p.get_item("ARR")
        arr.states = {"ON": 1, "OFF": 0}
        arr.state_colors = {"ON": "RED"}
        arr.limits.state_colors = {"TVAC": {"OFF": "YELLOW"}}
        self.p.update_limits_items_cache(arr)
        self.p.enable_limits("ARR")
        self.p.write("ARR", [1, 0])
        self.p.check_limits("DEFAULT")
        self.assertIsNone(arr.limits.state)
        self.p.check_limits("TVAC")
        self.assertIsNone(arr.limits.state)

    def test_applies_persistence_to_state_colors(self):
        test1 = self.p.get_item("TEST1")
        test1.states = {"ON": 1, "OFF": 0}
        test1.state_colors = {"ON": "GREEN", "OFF": "RED"}
        test1.limits.state_colors = {"DEFAULT": {}}
        test1.limits.persistence_setting = 3
        self.p.update_limits_items_cache(test1)
        self.p.enable_limits("TEST1")
        mock = Mock()
        self.p.limits_change_callback = mock

        self.p.write("TEST1", 0)
        self.p.check_limits()
        self.p.check_limits()
        mock.assert_not_called()
        self.assertIsNone(test1.limits.state)
        self.assertEqual(test1.limits.persistence_count, 2)

        self.p.check_limits()
        mock.assert_called_once_with(self.p, test1, None, "OFF", True)
        self.assertEqual(test1.limits.state, "RED")
        self.assertEqual(test1.limits.persistence_count, 0)

        # A value back in the current state clears the persistence count
        self.p.write("TEST1", 1)
        self.p.check_limits()
        self.assertEqual(test1.limits.persistence_count, 1)
        self.p.write("TEST1", 0)
        self.p.check_limits()
        self.assertEqual(test1.limits.persistence_count, 0)

        # ignore_persistence changes the state on the first sample
        self.p.write("TEST1", 1)
        self.p.check_limits("DEFAULT", True)
        self.assertEqual(mock.call_count, 2)
        mock.assert_called_with(self.p, test1, "RED", "ON", True)
        self.assertEqual(test1.limits.state, "GREEN")


class PacketCheckLimitsWithoutDefault(unittest.TestCase):
    def setUp(self):
        self.p = Packet("tgt", "pkt")
        self.p.append_item("test1", 8, "UINT")
        self.test1 = self.p.get_item("TEST1")
        self.test1.limits.values = {"TVAC": [1, 2, 4, 5]}
        self.test1.limits.persistence_setting = 3
        self.p.update_limits_items_cache(self.test1)
        self.p.enable_limits("TEST1")
        self.p.write("TEST1", 10)

    def test_has_no_limits_state_outside_the_limits_sets_it_defines(self):
        mock = Mock()
        self.p.limits_change_callback = mock
        self.p.check_limits("DEFAULT")
        self.assertIsNone(self.test1.limits.state)
        self.p.check_limits("SAFE")
        self.assertIsNone(self.test1.limits.state)
        mock.assert_not_called()

    def test_checks_the_limits_sets_it_defines(self):
        self.p.check_limits("TVAC", True)
        self.assertEqual(self.test1.limits.state, "RED_HIGH")

    def test_clears_the_state_right_away_when_checked_against_a_set_it_doesnt_define(self):
        self.p.check_limits("TVAC", True)
        mock = Mock()
        self.p.limits_change_callback = mock
        # Clearing ignores persistence (3) and isn't logged
        self.p.check_limits("DEFAULT")
        mock.assert_called_once_with(self.p, self.test1, "RED_HIGH", None, False)
        self.assertIsNone(self.test1.limits.state)
        self.assertEqual(self.test1.limits.persistence_count, 0)

    def test_clears_the_state_of_items_without_the_limits_set(self):
        self.p.append_item("test4", 16, "INT")
        test4 = self.p.get_item("TEST4")
        test4.limits.values = {"DEFAULT": [1, 2, 4, 5], "TVAC": [1, 2, 4, 5]}
        self.p.update_limits_items_cache(test4)
        self.p.enable_limits("TEST4")
        self.p.write("TEST4", 10)
        self.p.check_limits("TVAC", True)
        self.assertEqual(self.test1.limits.state, "RED_HIGH")
        self.assertEqual(test4.limits.state, "RED_HIGH")

        mock = Mock()
        self.p.limits_change_callback = mock
        self.p.clear_limits_states_without_set("SAFE")
        mock.assert_called_once_with(self.p, self.test1, "RED_HIGH", None, False)
        self.assertIsNone(self.test1.limits.state)
        # TEST4 falls back to DEFAULT so it keeps its state until its next check
        self.assertEqual(test4.limits.state, "RED_HIGH")

        # Already cleared so the callback isn't called again
        self.p.clear_limits_states_without_set("SAFE")
        mock.assert_called_once()

    def test_keeps_the_state_of_items_with_the_limits_set(self):
        self.p.check_limits("TVAC", True)
        self.p.clear_limits_states_without_set("tvac")
        self.assertEqual(self.test1.limits.state, "RED_HIGH")

    def test_doesnt_report_the_clear_as_stored_data_when_the_last_packet_was_stored(self):
        self.p.check_limits("TVAC", True)
        self.p.stored = True
        stored_in_callback = []
        self.p.limits_change_callback = lambda packet, *_: stored_in_callback.append(packet.stored)
        self.p.clear_limits_states_without_set("SAFE")
        # The decom callback suppresses current limits updates for stored packets
        self.assertEqual(stored_in_callback, [False])
        self.assertTrue(self.p.stored)


class PacketCheckChangeLimits(unittest.TestCase):
    def setUp(self):
        self.p = Packet("tgt", "pkt")
        self.p.append_item("test1", 8, "UINT")
        self.p.append_item("test2", 16, "UINT")
        self.p.append_item("test3", 32, "FLOAT")
        self.states = []
        self.p.limits_change_callback = lambda _packet, item, _old_state, _value, _log_change: self.states.append(
            item.limits.state
        )

    def check_values(self, name, values):
        for value in values:
            self.p.write(name, value)
            self.p.check_limits()
        return self.p.get_item(name).limits.state

    def set_change_limits(self, name, change_type, color="RED", persistence=1, step=1):
        item = self.p.get_item(name)
        item.limits.change_type = change_type
        item.limits.change_color = color
        item.limits.sequence_step = step
        item.limits.persistence_setting = persistence
        item.limits.enabled = True
        self.p.update_limits_items_cache(item)
        return item

    def test_detects_sequence_violations_and_recovers_on_the_next_increment(self):
        self.set_change_limits("TEST2", "SEQUENCE")
        self.assertEqual(self.check_values("TEST2", [0, 1, 2]), "GREEN")
        self.assertEqual(self.check_values("TEST2", [4]), "RED")
        self.assertEqual(self.check_values("TEST2", [5]), "GREEN")
        self.assertEqual(self.check_values("TEST2", [5]), "RED")
        self.assertEqual(self.states, ["GREEN", "RED", "GREEN", "RED"])

    def test_rolls_over_raw_uint_and_int_sequence_values(self):
        self.set_change_limits("TEST1", "SEQUENCE")
        self.assertEqual(self.check_values("TEST1", [254, 255, 0]), "GREEN")
        self.assertEqual(self.check_values("TEST1", [1]), "GREEN")
        self.p.append_item("test4", 8, "INT")
        self.set_change_limits("TEST4", "SEQUENCE")
        self.assertEqual(self.check_values("TEST4", [126, 127, -128]), "GREEN")
        self.assertEqual(self.check_values("TEST4", [-127]), "GREEN")

    def test_detects_sequence_violations_with_a_step(self):
        self.set_change_limits("TEST2", "SEQUENCE", "RED", 1, 2)
        self.assertEqual(self.check_values("TEST2", [2, 4, 6, 8]), "GREEN")
        self.assertEqual(self.check_values("TEST2", [9]), "RED")
        self.assertEqual(self.check_values("TEST2", [11]), "GREEN")

    def test_detects_sequence_violations_with_a_negative_step(self):
        self.set_change_limits("TEST2", "SEQUENCE", "RED", 1, -1)
        self.assertEqual(self.check_values("TEST2", [3, 2, 1]), "GREEN")
        self.assertEqual(self.check_values("TEST2", [2]), "RED")

    def test_rolls_over_raw_uint_and_int_sequence_values_with_a_step(self):
        self.set_change_limits("TEST1", "SEQUENCE", "RED", 1, 3)
        self.assertEqual(self.check_values("TEST1", [252, 255, 2]), "GREEN")
        self.p.append_item("test4", 8, "INT")
        self.set_change_limits("TEST4", "SEQUENCE", "RED", 1, 3)
        self.assertEqual(self.check_values("TEST4", [125, -128]), "GREEN")
        self.assertEqual(self.check_values("TEST4", [-125]), "GREEN")
        self.set_change_limits("TEST4", "SEQUENCE", "RED", 1, -2)
        self.assertEqual(self.check_values("TEST4", [-127, 127]), "GREEN")
        self.set_change_limits("TEST1", "SEQUENCE", "RED", 1, -1)
        self.assertEqual(self.check_values("TEST1", [0, 255]), "GREEN")

    def test_detects_sequence_violations_on_raw_float_values(self):
        self.set_change_limits("TEST3", "SEQUENCE")
        self.assertEqual(self.check_values("TEST3", [1.5, 2.5]), "GREEN")
        self.assertEqual(self.check_values("TEST3", [4.5]), "RED")

    def test_detects_sequence_violations_on_boolean_values(self):
        item = self.set_change_limits("TEST1", "SEQUENCE")
        item.read_conversion = GenericConversion("value == 1")
        self.assertEqual(self.check_values("TEST1", [0]), "GREEN")
        self.assertEqual(self.check_values("TEST1", [1]), "RED")

    def test_does_not_roll_over_items_with_a_read_conversion(self):
        item = self.set_change_limits("TEST1", "SEQUENCE")
        item.read_conversion = GenericConversion("value")
        self.assertEqual(self.check_values("TEST1", [255, 0]), "RED")

    def test_detects_change_violations_with_a_yellow_color(self):
        self.set_change_limits("TEST3", "CHANGE", "YELLOW")
        self.assertEqual(self.check_values("TEST3", [1.5, 2.5]), "GREEN")
        self.assertEqual(self.check_values("TEST3", [2.5]), "YELLOW")
        self.assertEqual(self.check_values("TEST3", [1.5]), "GREEN")

    def test_detects_static_violations(self):
        self.set_change_limits("TEST2", "STATIC")
        self.assertEqual(self.check_values("TEST2", [10, 10]), "GREEN")
        self.assertEqual(self.check_values("TEST2", [11]), "RED")
        self.assertEqual(self.check_values("TEST2", [11]), "GREEN")

    def test_applies_persistence(self):
        self.set_change_limits("TEST2", "CHANGE", "RED", 2)
        self.assertEqual(self.check_values("TEST2", [10, 11]), "GREEN")
        self.assertEqual(self.check_values("TEST2", [11]), "GREEN")
        self.assertEqual(self.check_values("TEST2", [11]), "RED")

    def test_compares_stored_and_realtime_values_separately(self):
        self.set_change_limits("TEST2", "SEQUENCE")
        self.assertEqual(self.check_values("TEST2", [0, 1]), "GREEN")
        self.p.stored = True
        self.assertEqual(self.check_values("TEST2", [100, 101]), "GREEN")
        self.p.stored = False
        self.assertEqual(self.check_values("TEST2", [2]), "GREEN")
        self.p.stored = True
        self.assertEqual(self.check_values("TEST2", [102]), "GREEN")
        self.assertEqual(self.check_values("TEST2", [104]), "RED")
        self.p.stored = False
        self.assertEqual(self.check_values("TEST2", [3]), "GREEN")

    def test_forgets_the_previous_value_when_limits_are_disabled(self):
        self.set_change_limits("TEST2", "SEQUENCE")
        self.assertEqual(self.check_values("TEST2", [0, 1]), "GREEN")
        self.p.stored = True
        self.assertEqual(self.check_values("TEST2", [50]), "GREEN")
        self.p.stored = False
        self.p.disable_limits("TEST2")
        self.p.enable_limits("TEST2")
        self.assertEqual(self.check_values("TEST2", [10]), "GREEN")
        self.assertEqual(self.check_values("TEST2", [11]), "GREEN")
        self.p.stored = True
        self.assertEqual(self.check_values("TEST2", [70]), "GREEN")

    def test_reports_out_of_limits_items(self):
        self.set_change_limits("TEST2", "STATIC")
        self.check_values("TEST2", [1, 2])
        self.assertEqual(self.p.out_of_limits(), [["TGT", "PKT", "TEST2", "RED"]])


class PacketCheckLimitsValues(unittest.TestCase):
    def setUp(self):
        self.p = Packet("tgt", "pkt")
        self.p.append_item("test1", 8, "UINT")
        self.p.append_item("test2", 16, "UINT")
        self.p.append_item("test3", 32, "FLOAT")
        self.test1 = self.p.get_item("TEST1")
        self.assertFalse(self.test1.limits.enabled)
        self.test1.limits.values = {"DEFAULT": [1, 2, 4, 5]}  # red yellow
        self.p.update_limits_items_cache(self.test1)
        self.p.enable_limits("TEST1")

        self.test2 = self.p.get_item("TEST2")
        self.assertFalse(self.test2.limits.enabled)
        self.test2.limits.values = {"DEFAULT": [1, 2, 6, 7, 3, 5]}  # red yellow and blue
        self.p.update_limits_items_cache(self.test2)
        self.p.enable_limits("TEST2")

        self.test3 = self.p.get_item("TEST3")
        self.assertFalse(self.test3.limits.enabled)
        self.test3.limits.values = {"DEFAULT": [1, 1.5, 2.5, 3]}  # red yellow
        self.p.update_limits_items_cache(self.test3)
        self.p.enable_limits("TEST3")

        # Mock the callback so we can see if it is called properly:
        self.mock = Mock()
        self.p.limits_change_callback = self.mock

    def test_detects_initial_low_states(self):
        self.p.write("TEST1", 0)
        self.p.write("TEST2", 3)
        self.p.write("TEST3", 1.25)
        self.p.check_limits()
        self.assertEqual(self.p.get_item("TEST1").limits.state, "RED_LOW")
        self.assertEqual(self.p.get_item("TEST2").limits.state, "GREEN_LOW")
        self.assertEqual(self.p.get_item("TEST3").limits.state, "YELLOW_LOW")

    def test_detects_initial_high_states(self):
        self.p.write("TEST1", 6)
        self.p.write("TEST2", 5)
        self.p.write("TEST3", 2.75)
        self.p.check_limits()
        self.assertEqual(self.p.get_item("TEST1").limits.state, "RED_HIGH")
        self.assertEqual(self.p.get_item("TEST2").limits.state, "GREEN_HIGH")
        self.assertEqual(self.p.get_item("TEST3").limits.state, "YELLOW_HIGH")

    def test_detects_initial_middle_states(self):
        self.p.write("TEST1", 3)
        self.p.write("TEST2", 4)
        self.p.write("TEST3", 2.0)
        self.p.check_limits()
        self.assertEqual(self.p.get_item("TEST1").limits.state, "GREEN")
        self.assertEqual(self.p.get_item("TEST2").limits.state, "BLUE")
        self.assertEqual(self.p.get_item("TEST3").limits.state, "GREEN")

    def test_limit_boundaries_with_zero_green_low(self):
        self.p.append_item("test4", 16, "INT")
        test4 = self.p.get_item("TEST4")
        test4.limits.values = {"DEFAULT": [-4, -2, 4, 6, 0, 2]}
        self.p.update_limits_items_cache(test4)
        self.p.enable_limits("TEST4")
        # A value equal to a limit is in the outer (more severe) state
        expected = {
            -5: "RED_LOW",
            -4: "RED_LOW",
            -3: "YELLOW_LOW",
            -2: "YELLOW_LOW",
            -1: "GREEN_LOW",
            0: "GREEN_LOW",
            1: "BLUE",
            2: "GREEN_HIGH",
            3: "GREEN_HIGH",
            4: "YELLOW_HIGH",
            5: "YELLOW_HIGH",
            6: "RED_HIGH",
            7: "RED_HIGH",
        }
        for value, state in expected.items():
            self.p.write("TEST4", value)
            self.p.check_limits(ignore_persistence=True)
            self.assertEqual(test4.limits.state, state, f"value {value}")

    def test_undefined_none_limits(self):
        # A value equal to a limit is in the outer (more severe) state
        cases = {
            "yellow only": (
                [None, -2, 4, None],
                {-100: "YELLOW_LOW", -2: "YELLOW_LOW", -1: "GREEN", 3: "GREEN", 4: "YELLOW_HIGH", 100: "YELLOW_HIGH"},
            ),
            "high only": (
                [None, None, 4, 6],
                {-100: "GREEN", 3: "GREEN", 4: "YELLOW_HIGH", 5: "YELLOW_HIGH", 6: "RED_HIGH", 100: "RED_HIGH"},
            ),
            "low only": (
                [-4, -2, None, None],
                {-100: "RED_LOW", -4: "RED_LOW", -3: "YELLOW_LOW", -2: "YELLOW_LOW", -1: "GREEN", 100: "GREEN"},
            ),
            "red only": (
                [-4, None, None, 6],
                {-5: "RED_LOW", -4: "RED_LOW", -3: "GREEN", 5: "GREEN", 6: "RED_HIGH", 7: "RED_HIGH"},
            ),
            "red high only": ([None, None, None, 6], {-100: "GREEN", 5: "GREEN", 6: "RED_HIGH"}),
            "yellow only with green": (
                [None, -2, 4, None, 0, 2],
                {
                    -3: "YELLOW_LOW",
                    -1: "GREEN_LOW",
                    0: "GREEN_LOW",
                    1: "BLUE",
                    2: "GREEN_HIGH",
                    3: "GREEN_HIGH",
                    4: "YELLOW_HIGH",
                },
            ),
        }
        self.p.append_item("test4", 16, "INT")
        test4 = self.p.get_item("TEST4")
        self.p.enable_limits("TEST4")
        for description, (values, expected) in cases.items():
            test4.limits.values = {"DEFAULT": values}
            self.p.update_limits_items_cache(test4)
            for value, state in expected.items():
                self.p.write("TEST4", value)
                self.p.check_limits(ignore_persistence=True)
                self.assertEqual(test4.limits.state, state, f"{description} value {value}")

    def test_clears_persistence_case_initial_state_is_None(self):
        self.p.get_item("TEST1").limits.persistence_count = 2
        self.p.get_item("TEST2").limits.persistence_count = 3
        self.p.get_item("TEST3").limits.persistence_count = 4
        self.p.check_limits()
        self.assertEqual(self.p.get_item("TEST1").limits.persistence_count, 0)
        self.assertEqual(self.p.get_item("TEST2").limits.persistence_count, 0)
        self.assertEqual(self.p.get_item("TEST3").limits.persistence_count, 0)

    def test_initializes_call_for_everything(self):
        self.p.write("TEST1", 0)
        self.p.write("TEST2", 4)
        self.p.write("TEST3", 1.25)

        # Check the limits for the first time, TEST1 should be 'RED_LOW', TEST2
        # should be 'BLUE', TEST3 should be YELLOW_LOW
        self.p.check_limits()
        self.assertEqual(self.test1.limits.state, "RED_LOW")
        self.assertEqual(self.test2.limits.state, "BLUE")
        self.assertEqual(self.test3.limits.state, "YELLOW_LOW")
        calls = [
            call(self.p, self.test1, None, 0, True),
            call(self.p, self.test2, None, 4, True),
            call(self.p, self.test3, None, 1.25, True),
        ]
        self.mock.assert_has_calls(calls)

    def test_calls_case_limits_change_states(self):
        self.p.write("TEST1", 0)
        self.p.write("TEST2", 4)
        self.p.write("TEST3", 1.25)
        self.p.check_limits()

        # Make TEST2 be GREEN_LOW, we were previously 'BLUE'
        self.p.write("TEST2", 3)
        self.p.check_limits()
        self.mock.assert_called_with(self.p, self.test2, "BLUE", 3, True)

    def test_calls_only_case_persistence_is_achieved(self):
        # First establish the green state case coming from None
        self.p.get_item("TEST1").limits.persistence_setting = 1
        self.p.get_item("TEST2").limits.persistence_setting = 1
        self.p.get_item("TEST3").limits.persistence_setting = 1
        self.p.write("TEST1", 3)
        self.p.write("TEST2", 4)
        self.p.write("TEST3", 2.0)
        self.p.check_limits()
        calls = [
            call(self.p, self.test1, None, 3, True),
            call(self.p, self.test2, None, 4, True),
            call(self.p, self.test3, None, 2.0, True),
        ]
        self.mock.assert_has_calls(calls)

        self.assertEqual(self.test1.limits.state, "GREEN")
        self.assertEqual(self.test2.limits.state, "BLUE")
        self.assertEqual(self.test3.limits.state, "GREEN")

        # Now test the persistence setting by going out of limits
        self.p.get_item("TEST1").limits.persistence_setting = 2
        self.p.get_item("TEST2").limits.persistence_setting = 3
        self.p.get_item("TEST3").limits.persistence_setting = 4

        self.p.write("TEST1", 0)
        self.p.write("TEST2", 8)
        self.p.write("TEST3", 1.25)
        self.p.check_limits()
        self.assertEqual(self.test1.limits.state, "GREEN")
        self.assertEqual(self.test2.limits.state, "BLUE")
        self.assertEqual(self.test3.limits.state, "GREEN")

        self.p.write("TEST1", 0)
        self.p.write("TEST2", 8)
        self.p.write("TEST3", 1.25)
        self.p.check_limits()
        self.mock.assert_called_with(self.p, self.test1, "GREEN", 0, True)
        self.assertEqual(self.test1.limits.state, "RED_LOW")
        self.assertEqual(self.test2.limits.state, "BLUE")
        self.assertEqual(self.test3.limits.state, "GREEN")

        self.p.write("TEST1", 0)
        self.p.write("TEST2", 8)
        self.p.write("TEST3", 1.25)
        self.p.check_limits()
        self.mock.assert_called_with(self.p, self.test2, "BLUE", 8, True)
        self.assertEqual(self.test1.limits.state, "RED_LOW")
        self.assertEqual(self.test2.limits.state, "RED_HIGH")
        self.assertEqual(self.test3.limits.state, "GREEN")

        self.p.write("TEST1", 0)
        self.p.write("TEST2", 8)
        self.p.write("TEST3", 1.25)
        self.p.check_limits()
        self.mock.assert_called_with(self.p, self.test3, "GREEN", 1.25, True)
        self.assertEqual(self.test1.limits.state, "RED_LOW")
        self.assertEqual(self.test2.limits.state, "RED_HIGH")
        self.assertEqual(self.test3.limits.state, "YELLOW_LOW")

        # Now go back to good on everything and verify persistence still applies
        self.mock.reset_mock()
        self.p.write("TEST1", 3)
        self.p.write("TEST2", 4)
        self.p.write("TEST3", 2.0)
        self.p.check_limits()
        self.mock.assert_not_called()
        self.assertEqual(self.test1.limits.state, "RED_LOW")
        self.assertEqual(self.test2.limits.state, "RED_HIGH")
        self.assertEqual(self.test3.limits.state, "YELLOW_LOW")

        self.p.write("TEST1", 3)
        self.p.write("TEST2", 4)
        self.p.write("TEST3", 2.0)
        self.p.check_limits()
        self.mock.assert_called_with(self.p, self.test1, "RED_LOW", 3, True)
        self.assertEqual(self.test1.limits.state, "GREEN")
        self.assertEqual(self.test2.limits.state, "RED_HIGH")
        self.assertEqual(self.test3.limits.state, "YELLOW_LOW")

        self.p.write("TEST1", 3)
        self.p.write("TEST2", 4)
        self.p.write("TEST3", 2.0)
        self.p.check_limits()
        self.mock.assert_called_with(self.p, self.test2, "RED_HIGH", 4, True)
        self.assertEqual(self.test1.limits.state, "GREEN")
        self.assertEqual(self.test2.limits.state, "BLUE")
        self.assertEqual(self.test3.limits.state, "YELLOW_LOW")

        self.p.write("TEST1", 3)
        self.p.write("TEST2", 4)
        self.p.write("TEST3", 2.0)
        self.p.check_limits()
        self.mock.assert_called_with(self.p, self.test3, "YELLOW_LOW", 2.0, True)
        self.assertEqual(self.test1.limits.state, "GREEN")
        self.assertEqual(self.test2.limits.state, "BLUE")
        self.assertEqual(self.test3.limits.state, "GREEN")

    def test_does_not_call_case_state_changes_before_persistence_is_achieved(self):
        # First establish the green state case coming from None
        self.p.get_item("TEST1").limits.persistence_setting = 1
        self.p.get_item("TEST2").limits.persistence_setting = 1
        self.p.get_item("TEST3").limits.persistence_setting = 1
        self.p.write("TEST1", 3)
        self.p.write("TEST2", 4)
        self.p.write("TEST3", 2.0)
        self.p.check_limits()
        calls = [
            call(self.p, self.test1, None, 3, True),
            call(self.p, self.test2, None, 4, True),
            call(self.p, self.test3, None, 2.0, True),
        ]
        self.mock.assert_has_calls(calls)
        self.assertEqual(self.test1.limits.state, "GREEN")
        self.assertEqual(self.test2.limits.state, "BLUE")
        self.assertEqual(self.test3.limits.state, "GREEN")

        # Set all persistence the same
        self.p.get_item("TEST1").limits.persistence_setting = 3
        self.p.get_item("TEST2").limits.persistence_setting = 3
        self.p.get_item("TEST3").limits.persistence_setting = 3

        self.mock.reset_mock()

        # Write bad values twice
        self.p.write("TEST1", 0)
        self.p.write("TEST2", 8)
        self.p.write("TEST3", 1.25)
        self.p.check_limits()
        self.mock.assert_not_called()
        self.assertEqual(self.test1.limits.state, "GREEN")
        self.assertEqual(self.test2.limits.state, "BLUE")
        self.assertEqual(self.test3.limits.state, "GREEN")

        self.p.write("TEST1", 0)
        self.p.write("TEST2", 8)
        self.p.write("TEST3", 1.25)
        self.p.check_limits()
        self.mock.assert_not_called()
        self.assertEqual(self.test1.limits.state, "GREEN")
        self.assertEqual(self.test2.limits.state, "BLUE")
        self.assertEqual(self.test3.limits.state, "GREEN")

        # Set the values back to good
        self.p.write("TEST1", 3)
        self.p.write("TEST2", 4)
        self.p.write("TEST3", 2.0)
        self.p.check_limits()
        self.mock.assert_not_called()
        self.assertEqual(self.test1.limits.state, "GREEN")
        self.assertEqual(self.test2.limits.state, "BLUE")
        self.assertEqual(self.test3.limits.state, "GREEN")

        # Write bad values twice
        self.p.write("TEST1", 0)
        self.p.write("TEST2", 8)
        self.p.write("TEST3", 1.25)
        self.p.check_limits()
        self.mock.assert_not_called()
        self.assertEqual(self.test1.limits.state, "GREEN")
        self.assertEqual(self.test2.limits.state, "BLUE")
        self.assertEqual(self.test3.limits.state, "GREEN")

        self.p.write("TEST1", 0)
        self.p.write("TEST2", 8)
        self.p.write("TEST3", 1.25)
        self.p.check_limits()
        self.mock.assert_not_called()
        self.assertEqual(self.test1.limits.state, "GREEN")
        self.assertEqual(self.test2.limits.state, "BLUE")
        self.assertEqual(self.test3.limits.state, "GREEN")

        # Set the values back to good
        self.p.write("TEST1", 3)
        self.p.write("TEST2", 4)
        self.p.write("TEST3", 2.0)
        self.p.check_limits()
        self.mock.assert_not_called()
        self.assertEqual(self.test1.limits.state, "GREEN")
        self.assertEqual(self.test2.limits.state, "BLUE")
        self.assertEqual(self.test3.limits.state, "GREEN")


class Clone(unittest.TestCase):
    def test_duplicates_the_packet(self):
        p = Packet("tgt", "pkt")
        p.processors["PROCESSOR"] = Processor()
        p.processors["PROCESSOR"].name = "TestProcessor"
        p2 = p.clone()
        # No comparison operator
        # self.assertEqual(p, p2)
        self.assertIsNot(p, p2)
        self.assertEqual(p2.target_name, "TGT")
        self.assertEqual(p2.packet_name, "PKT")
        # No comparison operator
        # self.assertEqual(p2.processors['PROCESSOR'], p.processors['PROCESSOR'])
        self.assertIsNot(p2.processors["PROCESSOR"], p.processors["PROCESSOR"])
        self.assertEqual(p2.processors["PROCESSOR"].name, p.processors["PROCESSOR"].name)


class Reset(unittest.TestCase):
    def test_does_nothing_to_the_system_meta_packet(self):
        p = Packet("SYSTEM", "META")
        time = datetime.now(timezone.utc)
        p.received_time = time
        p.received_count = 50
        p.reset()
        self.assertEqual(p.received_time, time)
        self.assertEqual(p.received_count, 50)

    def test_resets_the_received_time_and_received_count(self):
        p = Packet("tgt", "pkt")
        # p.processors['processor'] = double("reset", :reset : True)
        p.received_time = datetime.now(timezone.utc)
        p.received_count = 50
        p.reset()
        self.assertEqual(p.received_time, None)
        self.assertEqual(p.received_count, 0)

    def test_clears_the_read_conversion_cache(self):
        p = Packet("tgt", "pkt")
        p.append_item("item", 8, "UINT")
        i = p.get_item("ITEM")
        p.buffer = b"\x04"
        i.read_conversion = GenericConversion("value / 2")
        self.assertEqual(p.read("ITEM"), 2)
        self.assertEqual(p.read_conversion_cache[i.name], 2)
        p.reset()
        self.assertEqual(p.read_conversion_cache, {})


class PacketJson(unittest.TestCase):
    def test_creates_a_hash(self):
        packet = Packet("tgt", "pkt")
        packet.template = b"\x00\x01\x02\x03"
        json = packet.as_json()
        self.assertEqual(json["target_name"], "TGT")
        self.assertEqual(json["packet_name"], "PKT")
        self.assertEqual(json["items"], [])
        self.assertIn("BinaryAccessor", json["accessor"])
        # self.assertEqual(json['template'], Base64.encode64("\x00\x01\x02\x03"))

    def test_extracts_default_values_from_template_for_accessor_based_items(self):
        from openc3.accessors.json_accessor import JsonAccessor

        packet = Packet("tgt", "pkt")
        packet.accessor = JsonAccessor()
        template = b'{"id_item":31, "item1":101, "more": { "item2":12, "item3":3.14, "item4":"Example", "item5":[4, 3, 2, 1] } }'
        packet.template = template

        # Add items with keys
        item1 = packet.append_item("ID_ITEM", 32, "INT")
        item1.key = "$.id_item"
        item1.default = 0  # Placeholder default

        item2 = packet.append_item("ITEM1", 16, "UINT")
        item2.key = "$.item1"
        item2.default = 0  # Placeholder default

        item3 = packet.append_item("ITEM5", 8, "UINT", 0)  # Array parameter
        item3.key = "$.more.item5"
        item3.default = 0  # Placeholder default

        json = packet.as_json()

        # Verify that defaults are extracted from the template
        id_item_json = next(i for i in json["items"] if i["name"] == "ID_ITEM")
        self.assertEqual(id_item_json["default"], 31)

        item1_json = next(i for i in json["items"] if i["name"] == "ITEM1")
        self.assertEqual(item1_json["default"], 101)

        item5_json = next(i for i in json["items"] if i["name"] == "ITEM5")
        self.assertEqual(item5_json["default"], [4, 3, 2, 1])

    def test_keeps_original_default_when_template_read_fails(self):
        from openc3.accessors.json_accessor import JsonAccessor

        packet = Packet("tgt", "pkt")
        packet.accessor = JsonAccessor()
        packet.template = b'{"item1":101}'

        # Add an item with a key that doesn't exist in the template
        item1 = packet.append_item("ITEM1", 16, "UINT")
        item1.key = "$.nonexistent"
        item1.default = 99

        json = packet.as_json()

        # Should keep the original default since template read fails
        item1_json = next(i for i in json["items"] if i["name"] == "ITEM1")
        self.assertEqual(item1_json["default"], 99)


class PacketDecom(unittest.TestCase):
    def test_creates_decommutated_array_data(self):
        p = Packet("tgt", "pkt")
        i1 = p.append_item("test1", 8, "UINT", 16)
        i1.read_conversion = GenericConversion("value * 2")
        i1.format_string = "0x%X"
        i1.units = "C"

        p.buffer = b"\x01\x02"
        vals = p.decom()
        self.assertEqual(len(vals), 3)
        self.assertEqual(vals["TEST1"], [1, 2])
        self.assertEqual(vals["TEST1__C"], [2, 4])
        self.assertEqual(vals["TEST1__F"], ["0x2 C", "0x4 C"])

    def test_creates_decommutated_block_data(self):
        p = Packet("tgt", "pkt")
        p.append_item("block", 40, "BLOCK")
        p.buffer = b"\x01\x02\x03\x04\05"
        vals = p.decom()
        self.assertEqual(vals["BLOCK"], b"\x01\x02\x03\x04\x05")

    def test_creates_decommutated_data(self):
        p = Packet("tgt", "pkt")
        i1 = p.append_item("test1", 8, "UINT", 16)
        i1.format_string = "0x%X"
        i1.units = "C"
        i2 = p.append_item("test2", 16, "UINT")
        i2.states = {"TRUE": 0x0304}
        i3 = p.append_item("test3", 32, "UINT")
        i3.read_conversion = GenericConversion("value / 2")
        i3.limits.state = "RED"
        i4 = p.define_item("test4", 0, 0, "DERIVED")
        i4.read_conversion = GenericConversion("packet.read('TEST1')")

        p.buffer = b"\x01\x02\x03\x04\x04\x06\x08\x0a"
        vals = p.decom()
        self.assertEqual(vals["TEST1"], [1, 2])
        self.assertEqual(vals["TEST2"], 0x0304)
        self.assertEqual(vals["TEST3"], 0x0406080A)
        self.assertEqual(vals["TEST4"], [1, 2])

        self.assertEqual(vals.get("TEST1__C"), None)
        self.assertEqual(vals.get("TEST2__C"), "TRUE")
        self.assertEqual(vals.get("TEST3__C"), 0x02030405)
        self.assertEqual(vals.get("TEST4__C"), None)

        self.assertEqual(vals.get("TEST1__F"), ["0x1 C", "0x2 C"])
        self.assertEqual(vals.get("TEST2__F"), None)
        self.assertEqual(vals.get("TEST3__F"), None)
        self.assertEqual(vals.get("TEST4__F"), None)

        self.assertEqual(vals["TEST3__L"], "RED")

        p.accessor = JsonAccessor(p)
        p.buffer = b'{"test1": [1, 2], "test2": 5, "test3": 104}'
        vals = p.decom()
        self.assertEqual(vals.get("TEST1"), [1, 2])
        self.assertEqual(vals.get("TEST2"), 5)
        self.assertEqual(vals.get("TEST3"), 104)
        self.assertEqual(vals.get("TEST4"), [1, 2])

        self.assertEqual(vals.get("TEST1__C"), None)
        self.assertEqual(vals.get("TEST2__C"), 5)
        self.assertEqual(vals.get("TEST3__C"), 52)
        self.assertEqual(vals.get("TEST4__C"), None)

        self.assertEqual(vals.get("TEST1__F"), ["0x1 C", "0x2 C"])
        self.assertEqual(vals.get("TEST2__F"), None)
        self.assertEqual(vals.get("TEST3__F"), None)
        self.assertEqual(vals.get("TEST4__F"), None)

        self.assertEqual(vals.get("TEST3__L"), "RED")

    def test_decom_omits_limits_states_when_include_limits_states_is_false(self):
        p = Packet("tgt", "pkt")
        i1 = p.append_item("test1", 8, "UINT")
        i1.limits.state = "GREEN"
        i2 = p.append_item("test2", 16, "UINT")
        i2.read_conversion = GenericConversion("value * 2")
        i2.limits.state = "RED_HIGH"

        p.buffer = b"\x01\x00\x03"

        # Default: limits states included
        vals = p.decom()
        self.assertEqual(vals["TEST1__L"], "GREEN")
        self.assertEqual(vals["TEST2__L"], "RED_HIGH")

        # With include_limits_states=False, __L keys are omitted
        vals = p.decom(include_limits_states=False)
        self.assertNotIn("TEST1__L", vals)
        self.assertNotIn("TEST2__L", vals)
        # Other value types are still present
        self.assertEqual(vals["TEST1"], 1)
        self.assertEqual(vals["TEST2"], 3)
        self.assertEqual(vals["TEST2__C"], 6)

    def test_decom_includes_limits_states_by_default(self):
        p = Packet("tgt", "pkt")
        i1 = p.append_item("test1", 8, "UINT")
        i1.limits.state = "YELLOW_LOW"

        p.buffer = b"\x05"
        vals = p.decom()
        self.assertEqual(vals["TEST1__L"], "YELLOW_LOW")


class PacketObfuscation(unittest.TestCase):
    def test_does_nothing_if_no_buffer_exists(self):
        p = Packet("tgt", "pkt")
        p.append_item("test1", 8, "UINT")
        p.get_item("TEST1").obfuscate = True
        # Should not raise an error
        p.obfuscate()

    def test_does_nothing_if_no_obfuscated_items_exist(self):
        p = Packet("tgt", "pkt")
        p.append_item("test1", 8, "UINT")
        p.buffer = b"\x01\x02\x03\x04"
        p.obfuscate()
        self.assertEqual(p.buffer, b"\x01\x02\x03\x04")

    def test_obfuscates_a_single_uint_item(self):
        p = Packet("tgt", "pkt")
        p.append_item("test1", 8, "UINT")
        i = p.get_item("TEST1")
        i.obfuscate = True
        p.update_obfuscated_items_cache(i)
        p.buffer = b"\x01\x02\x03\x04"
        # Given values of obfuscated items are removed regardless of key case
        p.given_values = {"test1": 1, "TEST2": 2}
        p.obfuscate()
        self.assertEqual(p.buffer, b"\x00\x02\x03\x04")
        self.assertEqual(p.given_values, {"TEST2": 2})

    def test_obfuscates_multiple_items(self):
        p = Packet("tgt", "pkt")
        p.append_item("test1", 8, "UINT")
        p.append_item("test2", 16, "UINT")
        p.append_item("test3", 8, "UINT")
        i1 = p.get_item("TEST1")
        i1.obfuscate = True
        i2 = p.get_item("TEST3")
        i2.obfuscate = True
        p.update_obfuscated_items_cache(i1)
        p.update_obfuscated_items_cache(i2)
        p.buffer = b"\x01\x02\x03\x04"
        p.obfuscate()
        self.assertEqual(p.buffer, b"\x00\x02\x03\x00")

    def test_obfuscates_int_items(self):
        p = Packet("tgt", "pkt")
        p.append_item("test1", 16, "INT")
        i = p.get_item("TEST1")
        i.obfuscate = True
        p.update_obfuscated_items_cache(i)
        p.buffer = b"\xff\xfe\x03\x04"
        p.obfuscate()
        self.assertEqual(p.buffer, b"\x00\x00\x03\x04")

    def test_obfuscates_float_items(self):
        p = Packet("tgt", "pkt")
        p.append_item("test1", 32, "FLOAT")
        i = p.get_item("TEST1")
        i.obfuscate = True
        p.update_obfuscated_items_cache(i)
        p.buffer = b"\x40\x49\x0f\xdb"
        p.obfuscate()
        self.assertEqual(p.buffer, b"\x00\x00\x00\x00")

    def test_obfuscates_string_items(self):
        p = Packet("tgt", "pkt")
        p.append_item("test1", 32, "STRING")
        i = p.get_item("TEST1")
        i.obfuscate = True
        p.update_obfuscated_items_cache(i)
        p.buffer = b"TEST"
        p.obfuscate()
        self.assertEqual(p.buffer, b"\x00\x00\x00\x00")

    def test_obfuscates_block_items(self):
        p = Packet("tgt", "pkt")
        p.append_item("test1", 24, "BLOCK")
        i = p.get_item("TEST1")
        i.obfuscate = True
        p.update_obfuscated_items_cache(i)
        p.buffer = b"\x01\x02\x03\x04"
        p.obfuscate()
        self.assertEqual(p.buffer, b"\x00\x00\x00\x04")

    def test_obfuscates_array_items(self):
        p = Packet("tgt", "pkt")
        p.append_item("test1", 8, "UINT", 24)
        i = p.get_item("TEST1")
        i.obfuscate = True
        p.update_obfuscated_items_cache(i)
        p.buffer = b"\x01\x02\x03\x04"
        p.obfuscate()
        self.assertEqual(p.buffer, b"\x00\x00\x00\x04")

    def test_obfuscates_array_int_items(self):
        p = Packet("tgt", "pkt")
        p.append_item("test1", 8, "INT", 24)
        i = p.get_item("TEST1")
        i.obfuscate = True
        p.update_obfuscated_items_cache(i)
        p.buffer = b"\x01\x02\x03\x04"
        p.obfuscate()
        self.assertEqual(p.buffer, b"\x00\x00\x00\x04")

    def test_obfuscates_array_float_items(self):
        p = Packet("tgt", "pkt")
        p.append_item("test1", 32, "FLOAT", 64)
        i = p.get_item("TEST1")
        i.obfuscate = True
        p.update_obfuscated_items_cache(i)
        p.buffer = b"\x01\x02\x03\x04\x01\x02\x03\x04"
        p.obfuscate()
        self.assertEqual(p.buffer, b"\x00\x00\x00\x00\x00\x00\x00\x00")

    def test_obfuscates_array_string_items(self):
        p = Packet("tgt", "pkt")
        p.append_item("test1", 32, "STRING", 96)
        i = p.get_item("TEST1")
        i.obfuscate = True
        p.update_obfuscated_items_cache(i)
        p.buffer = b"TESTTESTTEST"
        p.obfuscate()
        self.assertEqual(p.buffer, b"\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00")

    def test_obfuscates_array_block_items(self):
        p = Packet("tgt", "pkt")
        p.append_item("test1", 8, "BLOCK", 24)
        i = p.get_item("TEST1")
        i.obfuscate = True
        p.update_obfuscated_items_cache(i)
        p.buffer = b"\x01\x02\x03\x01\x02\x03\x01\x02\x03"
        p.obfuscate()
        self.assertEqual(p.buffer, b"\x00\x00\x00\x01\x02\x03\x01\x02\x03")

    def test_skips_derived_items(self):
        p = Packet("tgt", "pkt")
        p.append_item("test1", 8, "UINT")
        p.define_item("test2", 0, 0, "DERIVED")
        i1 = p.get_item("TEST1")
        i1.obfuscate = True
        i2 = p.get_item("TEST2")
        i2.obfuscate = True
        p.update_obfuscated_items_cache(i1)
        p.update_obfuscated_items_cache(i2)
        p.buffer = b"\x01\x02\x03\x04"
        p.obfuscate()
        self.assertEqual(p.buffer, b"\x00\x02\x03\x04")

    def test_handles_mixed_obfuscated_and_non_obfuscated_items(self):
        p = Packet("tgt", "pkt")
        p.append_item("normal1", 8, "UINT")
        p.append_item("secret1", 16, "UINT")
        p.append_item("normal2", 8, "UINT")
        p.append_item("secret2", 8, "UINT")
        i1 = p.get_item("SECRET1")
        i1.obfuscate = True
        i2 = p.get_item("SECRET2")
        i2.obfuscate = True
        p.update_obfuscated_items_cache(i1)
        p.update_obfuscated_items_cache(i2)
        p.buffer = b"\x01\x02\x03\x04\x05"
        p.obfuscate()
        self.assertEqual(p.buffer, b"\x01\x00\x00\x04\x00")

    def test_handles_obfuscation_errors(self):
        p = Packet("tgt", "pkt")
        p.append_item("normal1", 8, "UINT")
        p.append_item("secret1", 16, "UINT")
        p.append_item("normal2", 8, "UINT")
        p.append_item("secret2", 8, "UINT")
        i1 = p.get_item("SECRET1")
        i1.obfuscate = True
        i2 = p.get_item("SECRET2")
        i2.obfuscate = True
        p.update_obfuscated_items_cache(i1)
        p.update_obfuscated_items_cache(i2)
        p.buffer = b"\x01\x02\x03\x04\x05"

        def mock_read_side_effect(name, conversion):
            if name == "SECRET1":
                raise TypeError("Obfuscation failed")
            elif name == "SECRET2":
                return 0x05
            return 0

        with patch.object(p, "read", side_effect=mock_read_side_effect):
            with patch.object(Logger.instance(), "error") as mock_logger:
                p.obfuscate()
                mock_logger.assert_called_once()
                self.assertIn(
                    "SECRET1 obfuscation failed with error: TypeError('Obfuscation failed')",
                    mock_logger.call_args[0][0],
                )
                self.assertEqual(p.buffer, b"\x01\x02\x03\x04\x00")

    def test_subpacketize_returns_array_with_single_packet_when_no_subpacketizer(self):
        p = Packet("tgt", "pkt")
        p.append_item("item1", 8, "UINT")
        p.buffer = b"\x01"
        result = p.subpacketize()
        self.assertIsInstance(result, list)
        self.assertEqual(len(result), 1)
        self.assertEqual(result[0], p)

    def test_subpacketize_calls_subpacketizer_when_present(self):
        from openc3.subpacketizers.subpacketizer import Subpacketizer

        class TestSubpacketizer(Subpacketizer):
            def call(self, packet):
                # Create two subpackets
                sub1 = Packet("tgt", "sub1")
                sub1.append_item("item1", 8, "UINT")
                sub1.buffer = packet.buffer[0:1]
                sub2 = Packet("tgt", "sub2")
                sub2.append_item("item1", 8, "UINT")
                sub2.buffer = packet.buffer[1:2]
                return [sub1, sub2]

        p = Packet("tgt", "pkt")
        p.append_item("item1", 16, "UINT")
        p.buffer = b"\x01\x02"
        p.subpacketizer = TestSubpacketizer()

        result = p.subpacketize()
        self.assertIsInstance(result, list)
        self.assertEqual(len(result), 2)
        self.assertEqual(result[0].packet_name, "SUB1")
        self.assertEqual(result[1].packet_name, "SUB2")

    def test_subpacket_attribute_defaults_to_false(self):
        p = Packet("tgt", "pkt")
        self.assertFalse(p.subpacket)

    def test_subpacket_attribute_can_be_set(self):
        p = Packet("tgt", "pkt")
        p.subpacket = True
        self.assertTrue(p.subpacket)

    def test_subpacketizer_attribute_defaults_to_none(self):
        p = Packet("tgt", "pkt")
        self.assertIsNone(p.subpacketizer)

    def test_subpacketize_item(self):
        json_struct = Packet()
        json_struct.accessor = JsonAccessor(json_struct)
        json_struct.virtual = True
        json_template = bytearray(
            '{"id_item":1,"item1":101,"more":{"item2":12,"item3":3.14,"item4":"Example","item5":[]}}',
            "ascii",
        )
        json_struct.template = json_template
        item = json_struct.append_item("ITEM0", 32, "INT")
        item.default = 1
        item.key = "$.id_item"
        item = json_struct.append_item("ITEM1", 16, "UINT")
        item.default = 101
        item.key = "$.item1"
        item = json_struct.append_item("ITEM2", 16, "UINT")
        item.default = 12
        item.key = "$.more.item2"
        item = json_struct.append_item("ITEM3", 64, "FLOAT")
        item.default = 3.14
        item.key = "$.more.item3"
        item = json_struct.append_item("ITEM4", 128, "STRING")
        item.default = "Example"
        item.key = "$.more.item4"
        item = json_struct.append_item("ITEM5", 8, "UINT")
        item.array_size = 0
        item.default = []
        item.key = "$.more.item5"

        cbor_struct = Packet()
        cbor_struct.accessor = CborAccessor(cbor_struct)
        cbor_struct.virtual = True
        cbor_template = dumps(
            {
                "id_item": 2,
                "item1": 101,
                "more": {"item2": 12, "item3": 3.14, "item4": "Example", "item5": []},
            }
        )
        cbor_struct.template = cbor_template
        item = cbor_struct.append_item("ITEM0", 32, "INT")
        item.default = 2
        item.key = "$.id_item"
        item = cbor_struct.append_item("ITEM1", 16, "UINT")
        item.default = 101
        item.key = "$.item1"
        item = cbor_struct.append_item("ITEM2", 16, "UINT")
        item.default = 12
        item.key = "$.more.item2"
        item = cbor_struct.append_item("ITEM3", 64, "FLOAT")
        item.default = 3.14
        item.key = "$.more.item3"
        item = cbor_struct.append_item("ITEM4", 128, "STRING")
        item.default = "Example"
        item.key = "$.more.item4"
        item = cbor_struct.append_item("ITEM5", 8, "UINT")
        item.array_size = 0
        item.default = []
        item.key = "$.more.item5"

        packet = Packet()
        item = packet.append_item("JSON_LENGTH", 32, "UINT")
        item.default = 0
        item = packet.append_item("JSON", 0, "BLOCK")
        item.default = ""
        item.variable_bit_size = {
            "length_item_name": "JSON_LENGTH",
            "length_bits_per_count": 8,
            "length_value_bit_offset": 0,
        }
        packet.structurize_item(item, json_struct)
        item = packet.append_item("CBOR_LENGTH", 32, "UINT")
        item.default = 0
        item = packet.append_item("CBOR", 0, "BLOCK")
        item.default = ""
        item.variable_bit_size = {
            "length_item_name": "CBOR_LENGTH",
            "length_bits_per_count": 8,
            "length_value_bit_offset": 0,
        }
        packet.structurize_item(item, cbor_struct)

        packet.restore_defaults()
        self.assertEqual(packet.read("JSON_LENGTH"), len(json_template))
        self.assertEqual(packet.read("JSON.ITEM0"), 1)
        self.assertEqual(packet.read("JSON.ITEM1"), 101)
        self.assertEqual(packet.read("JSON.ITEM2"), 12)
        self.assertAlmostEqual(packet.read("JSON.ITEM3"), 3.14)
        self.assertEqual(packet.read("JSON.ITEM4"), "Example")
        self.assertEqual(packet.read("JSON.ITEM5"), [])
        self.assertEqual(packet.read("CBOR_LENGTH"), len(cbor_template))
        self.assertEqual(packet.read("CBOR.ITEM0"), 2)
        self.assertEqual(packet.read("CBOR.ITEM1"), 101)
        self.assertEqual(packet.read("CBOR.ITEM2"), 12)
        self.assertAlmostEqual(packet.read("CBOR.ITEM3"), 3.14)
        self.assertEqual(packet.read("CBOR.ITEM4"), "Example")
        self.assertEqual(packet.read("CBOR.ITEM5"), [])

        packet.write("JSON.ITEM2", 202)
        self.assertEqual(packet.read("JSON.ITEM2"), 202)
        self.assertEqual(packet.read("JSON_LENGTH"), (len(json_template) + 1))
        packet.write("CBOR.ITEM2", 202)
        self.assertEqual(packet.read("CBOR.ITEM2"), 202)
        self.assertEqual(packet.read("CBOR_LENGTH"), (len(cbor_template) + 1))

        packet.restore_defaults()
        self.assertEqual(packet.read("JSON_LENGTH"), len(json_template))
        self.assertEqual(packet.read("JSON.ITEM0"), 1)
        self.assertEqual(packet.read("JSON.ITEM1"), 101)
        self.assertEqual(packet.read("JSON.ITEM2"), 12)
        self.assertAlmostEqual(packet.read("JSON.ITEM3"), 3.14)
        self.assertEqual(packet.read("JSON.ITEM4"), "Example")
        self.assertEqual(packet.read("JSON.ITEM5"), [])
        self.assertEqual(packet.read("CBOR_LENGTH"), len(cbor_template))
        self.assertEqual(packet.read("CBOR.ITEM0"), 2)
        self.assertEqual(packet.read("CBOR.ITEM1"), 101)
        self.assertEqual(packet.read("CBOR.ITEM2"), 12)
        self.assertAlmostEqual(packet.read("CBOR.ITEM3"), 3.14)
        self.assertEqual(packet.read("CBOR.ITEM4"), "Example")
        self.assertEqual(packet.read("CBOR.ITEM5"), [])


class TestPacketShortBufferAllowed(unittest.TestCase):
    def setUp(self):
        self.packet = Packet("TGT", "PKT")
        self.packet.append_item("ID", 16, "UINT")
        item = self.packet.append_item("VAL", 16, "UINT")
        item.read_conversion = GenericConversion("value * 2")
        item.states = {"GOOD": 1}
        item.units = "V"
        item.format_string = "%0.1f"
        item.limits.values = {"DEFAULT": [1, 2, 4, 5]}
        item.limits.enabled = True
        self.packet.short_buffer_allowed = True
        self.packet.buffer = b"\x00\x01"

    def test_returns_none_for_all_value_types_of_an_item_outside_the_buffer(self):
        self.assertEqual(self.packet.read("ID"), 1)
        # Conversions, states, format strings and units must not be applied to None
        self.assertIsNone(self.packet.read("VAL", "RAW"))
        self.assertIsNone(self.packet.read("VAL", "CONVERTED"))
        self.assertIsNone(self.packet.read("VAL", "FORMATTED"))
        self.assertIsNone(self.packet.read("VAL", "WITH_UNITS"))

    def test_reads_all_items_with_limits_states_without_raising(self):
        self.assertEqual(self.packet.read_all("CONVERTED"), [["ID", 1], ["VAL", None]])
        self.assertEqual(
            self.packet.read_all_with_limits_states("CONVERTED"),
            [["ID", 1, None], ["VAL", None, None]],
        )

    def test_checks_limits_without_raising(self):
        self.packet.check_limits()
        self.assertIsNone(self.packet.get_item("VAL").limits.state)

    def test_does_not_identify_a_packet_whose_id_item_is_outside_the_buffer(self):
        packet = Packet("TGT", "PKT")
        packet.append_item("ID1", 16, "UINT")
        item = packet.append_item("ID2", 16, "UINT")
        item.id_value = 5
        packet.update_id_items(item)
        packet.short_buffer_allowed = True

        self.assertFalse(packet.identify(b"\x00\x01"))
        self.assertTrue(packet.identify(b"\x00\x01\x00\x05"))
        self.assertFalse(packet.identify(b"\x00\x01\x00\x06"))


class TestPacketProcessors(unittest.TestCase):
    def test_reset_resets_each_processor(self):
        p = Packet("TGT", "PKT")
        processor = Processor()
        processor.reset = Mock()
        p.processors["PROC"] = processor
        p.reset()
        processor.reset.assert_called_once()

    def test_as_json_includes_each_processor(self):
        p = Packet("TGT", "PKT")
        p.processors["PROC"] = Processor()
        self.assertEqual(p.as_json()["processors"], [Processor().as_json()])


class TestPacketToConfig(unittest.TestCase):
    def test_writes_processors_and_meta(self):
        p = Packet("TGT", "PKT")
        p.append_item("ITEM", 8, "UINT")
        p.processors["PROC"] = Processor()
        p.meta["TYPE"] = ["SENSOR", "LIGHT"]
        config = p.to_config("TELEMETRY")
        self.assertIn("  PROCESSOR PROCESSOR openc3/processors/processor.py CONVERTED\n", config)
        self.assertIn("  META TYPE SENSOR LIGHT\n", config)


class RecordingLimits(CustomLimits):
    def __init__(self):
        super().__init__()
        self.states = []
        self.calls = []
        self.resets = 0

    def call(self, value, packet, item, limits_set):
        self.calls.append((value, packet, item, limits_set))
        state = self.states.pop(0)
        if isinstance(state, Exception):
            raise state
        return state

    def reset(self):
        self.resets += 1


class TestPacketCustomLimits(unittest.TestCase):
    def setUp(self):
        self.p = Packet("tgt", "pkt")
        self.p.append_item("test1", 8, "UINT")
        self.p.append_item("test2", 16, "UINT")
        self.changes = []
        self.p.limits_change_callback = lambda _packet, item, old_state, _value, _log_change: self.changes.append(
            (old_state, item.limits.state)
        )
        self.test1 = self.p.get_item("TEST1")
        self.custom = RecordingLimits()

    def set_custom_limits(self, custom, numeric=None, persistence=1):
        self.test1.limits.custom = custom
        self.test1.limits.values = numeric
        self.test1.limits.persistence_setting = persistence
        self.test1.limits.enabled = True
        self.p.update_limits_items_cache(self.test1)

    def test_restarts_persistence_when_the_custom_limits_return_none(self):
        self.set_custom_limits({"DEFAULT": self.custom}, None, 2)
        self.custom.states = ["RED", None, "RED"]
        for _ in range(3):
            self.p.check_limits()
        self.assertIsNone(self.test1.limits.state)

    def test_gives_each_structure_item_its_own_custom_limits(self):
        struct = Packet("tgt", "struct")
        temp = struct.append_item("temp", 8, "UINT")
        temp.limits.set_custom("TVAC", self.custom, "my_limits.py", [])
        temp.limits.enabled = True
        a = self.p.append_item("a", 8, "BLOCK")
        self.p.structurize_item(a, struct)
        b = self.p.append_item("b", 8, "BLOCK")
        self.p.structurize_item(b, struct)
        a_custom = (self.p.get_item("A.TEMP").limits.custom or {})["TVAC"]
        b_custom = (self.p.get_item("B.TEMP").limits.custom or {})["TVAC"]
        self.assertIsInstance(a_custom, RecordingLimits)
        self.assertIsInstance(b_custom, RecordingLimits)
        self.assertIsNot(a_custom, self.custom)
        self.assertIsNot(a_custom, b_custom)
        self.assertIs((temp.limits.custom or {})["TVAC"], self.custom)
        self.assertEqual(self.p.get_item("A.TEMP").limits.custom_filename("TVAC"), "my_limits.py")

    def test_gives_each_structure_item_its_own_state_limits(self):
        struct = Packet("tgt", "struct")
        mode = struct.append_item("mode", 8, "UINT")
        mode.states = {"ON": 1, "OFF": 0}
        mode.limits.state_colors = {"TVAC": {"ON": "RED", "OFF": "GREEN"}}
        mode.limits.enabled = True
        first = self.p.append_item("first", 8, "BLOCK")
        self.p.structurize_item(first, struct)
        second = self.p.append_item("second", 8, "BLOCK")
        self.p.structurize_item(second, struct)
        first_mode = self.p.get_item("FIRST.MODE")
        second_mode = self.p.get_item("SECOND.MODE")
        self.assertIsNot(first_mode.limits, second_mode.limits)
        self.assertIsNot(first_mode.limits, mode.limits)

        self.p.write("FIRST.MODE", 1)
        self.p.write("SECOND.MODE", 0)
        self.p.check_limits("TVAC")
        self.assertEqual(first_mode.limits.state, "RED")
        self.assertEqual(second_mode.limits.state, "GREEN")
        self.assertIsNone(mode.limits.state)

    def test_doesnt_create_limits_for_items_without_limits(self):
        item = self.p.append_item("no_limits", 8, "UINT")
        self.assertIsNone(item._PacketItem__limits)

    def test_uses_the_custom_limits_for_their_limits_set(self):
        self.set_custom_limits({"TVAC": self.custom}, {"DEFAULT": [1, 2, 4, 5]})
        self.custom.states = ["RED_HIGH"]
        self.p.write("TEST1", 3)
        self.p.check_limits("TVAC")
        self.assertEqual(self.test1.limits.state, "RED_HIGH")
        self.assertEqual(self.custom.calls, [(3, self.p, self.test1, "TVAC")])

    def test_uses_the_numeric_limits_in_other_limits_sets(self):
        self.set_custom_limits({"TVAC": self.custom}, {"DEFAULT": [1, 2, 4, 5]})
        self.p.write("TEST1", 3)
        self.p.check_limits("DEFAULT")
        self.assertEqual(self.test1.limits.state, "GREEN")
        self.assertEqual(self.custom.calls, [])

    def test_falls_back_to_default_custom_limits(self):
        self.set_custom_limits({"DEFAULT": self.custom})
        self.custom.states = ["YELLOW"]
        self.p.check_limits("TVAC")
        self.assertEqual(self.test1.limits.state, "YELLOW")
        self.assertEqual(self.custom.calls[0][3], "DEFAULT")

    def test_applies_persistence(self):
        self.set_custom_limits({"DEFAULT": self.custom}, None, 2)
        self.custom.states = ["RED", "RED"]
        self.p.check_limits()
        self.assertIsNone(self.test1.limits.state)
        self.p.check_limits()
        self.assertEqual(self.test1.limits.state, "RED")
        self.assertEqual(self.changes, [(None, "RED")])

    def test_accepts_limits_states_returned_in_any_case(self):
        self.set_custom_limits({"DEFAULT": self.custom})
        self.custom.states = ["red", "Yellow_Low", "GREEN"]
        self.p.check_limits()
        self.assertEqual(self.test1.limits.state, "RED")
        self.p.check_limits()
        self.assertEqual(self.test1.limits.state, "YELLOW_LOW")
        self.p.check_limits()
        self.assertEqual(self.test1.limits.state, "GREEN")

    def test_resets_the_custom_limits_of_inactive_limits_sets_after_a_limits_set_change(self):
        other = RecordingLimits()
        self.set_custom_limits({"DEFAULT": self.custom, "TVAC": other})
        self.p.clear_limits_states_without_set("TVAC")
        self.assertEqual(self.custom.resets, 1)
        self.assertEqual(other.resets, 0)
        # Changing to the same set again keeps the active history
        self.p.clear_limits_states_without_set("tvac")
        self.assertEqual(other.resets, 0)
        self.p.clear_limits_states_without_set("SAFE")
        self.assertEqual(self.custom.resets, 2)  # SAFE falls back to DEFAULT
        self.assertEqual(other.resets, 1)

    def test_resets_the_custom_limits_based_on_the_set_a_queued_limits_set_change_switched_to(self):
        other = RecordingLimits()
        self.set_custom_limits({"DEFAULT": self.custom, "TVAC": other})
        # Changes to DEFAULT and then TVAC handled after TVAC is already current
        self.p.clear_limits_states_without_set("TVAC", changed_to="DEFAULT")
        self.assertEqual(self.custom.resets, 0)
        self.assertEqual(other.resets, 1)
        self.p.clear_limits_states_without_set("TVAC", changed_to="tvac")
        self.assertEqual(self.custom.resets, 1)
        self.assertEqual(other.resets, 1)

    def test_resets_the_custom_limits_when_changing_to_a_limits_set_with_numeric_limits(self):
        self.set_custom_limits({"TVAC": self.custom}, {"DEFAULT": [1, 2, 4, 5]})
        self.p.clear_limits_states_without_set("TVAC")
        self.assertEqual(self.custom.resets, 0)
        self.p.clear_limits_states_without_set("DEFAULT")
        self.assertEqual(self.custom.resets, 1)

    def test_isnt_called_while_limits_are_disabled(self):
        self.set_custom_limits({"DEFAULT": self.custom})
        self.test1.limits.enabled = False
        self.p.check_limits()
        self.assertEqual(self.custom.calls, [])

    def test_resets_every_custom_limits_object_when_limits_are_disabled(self):
        other = RecordingLimits()
        self.set_custom_limits({"DEFAULT": self.custom, "TVAC": other})
        self.custom.states = ["RED"]
        self.p.check_limits()
        self.p.disable_limits("TEST1")
        self.assertEqual(self.custom.resets, 1)
        self.assertEqual(other.resets, 1)
        self.assertIsNone(self.test1.limits.state)

    def test_logs_an_error_from_reset_and_still_disables_limits(self):
        self.set_custom_limits({"DEFAULT": self.custom})
        self.custom.reset = Mock(side_effect=RuntimeError("bad reset"))
        with patch.object(Logger.instance(), "error") as error:
            self.p.disable_limits("TEST1")
        self.assertIn("TGT PKT TEST1 custom limits reset failed: bad reset", error.call_args[0][0])
        self.assertFalse(self.test1.limits.enabled)

    def test_clears_the_state_and_logs_once_a_minute_for_an_invalid_state(self):
        self.set_custom_limits({"DEFAULT": self.custom})
        self.custom.states = ["RED", "PURPLE", "PINK"]
        with patch.object(Logger.instance(), "error") as error:
            self.p.check_limits()
            self.assertEqual(self.test1.limits.state, "RED")
            self.p.check_limits()
            self.assertIsNone(self.test1.limits.state)
            self.p.check_limits()
            self.assertIsNone(self.test1.limits.state)
        self.assertEqual(error.call_count, 1)
        self.assertIn(
            "TGT PKT TEST1 custom limits RecordingLimits returned invalid limits state 'PURPLE'", error.call_args[0][0]
        )

    def test_clears_the_state_and_logs_when_the_custom_limits_raise(self):
        self.set_custom_limits({"DEFAULT": self.custom})
        self.custom.states = ["RED", RuntimeError("broken"), RuntimeError("broken")]
        with patch.object(Logger.instance(), "error") as error:
            self.p.check_limits()
            self.p.check_limits()
            self.assertIsNone(self.test1.limits.state)
            self.p.check_limits()
        self.assertEqual(error.call_count, 1)
        self.assertIn("TGT PKT TEST1 custom limits RecordingLimits failed: broken", error.call_args[0][0])

    def test_logs_again_after_a_minute(self):
        self.set_custom_limits({"DEFAULT": self.custom})
        self.custom.states = [RuntimeError("broken"), RuntimeError("broken")]
        with (
            patch.object(Logger.instance(), "error") as error,
            patch("openc3.packets.packet.time.monotonic") as monotonic,
        ):
            monotonic.return_value = 1000.0
            self.p.check_limits()
            monotonic.return_value = 1061.0
            self.p.check_limits()
        self.assertEqual(error.call_count, 2)

    def test_keeps_the_state_of_items_with_custom_limits_for_the_new_limits_set(self):
        other = self.p.get_item("TEST2")
        other_custom = RecordingLimits()
        other.limits.custom = {"TVAC": other_custom}
        other.limits.enabled = True
        self.p.update_limits_items_cache(other)
        self.set_custom_limits({"DEFAULT": self.custom})
        self.custom.states = ["RED"]
        other_custom.states = ["RED"]
        self.p.check_limits("TVAC")
        self.assertEqual(self.test1.limits.state, "RED")
        self.assertEqual(other.limits.state, "RED")
        self.p.clear_limits_states_without_set("SAFE")
        self.assertEqual(self.test1.limits.state, "RED")
        self.assertIsNone(other.limits.state)
