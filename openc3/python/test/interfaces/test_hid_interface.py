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

import unittest
from unittest.mock import Mock

from openc3.interfaces.hid_interface import HidInterface
from openc3.interfaces.protocols.hid_protocol import HidProtocol
from openc3.packets.packet import Packet
from openc3.streams.hid_stream import HidStream


class FakeStream(HidStream):
    """Returns its reports and then waits until it is disconnected"""

    created = []

    def __init__(self, *args):
        super().__init__(*args)
        self.args = args
        self.open = False
        self.reports = []
        self.written = []
        self.created.append(self)

    def connect(self):
        self.open = True

    def connected(self):
        return self.open

    def disconnect(self):
        self.open = False

    def read(self):
        return self.reports.pop(0) if self.reports else b""

    def write(self, data):
        self.written.append(data)


class TestHidInterface(unittest.TestCase):
    def setUp(self):
        FakeStream.created = []

    def test_takes_the_parameters_of_plugin_txt(self):
        interface = HidInterface("0x045E", "2835", "09710185645637", "5.0", "Burst")
        self.assertEqual(interface.vendor_id, 0x045E)
        self.assertEqual(interface.product_id, 0x0B13)
        self.assertEqual(interface.serial_number, "09710185645637")
        self.assertEqual(interface.read_timeout, 5.0)
        self.assertEqual(interface.read_protocols[0].__class__.__name__, "BurstProtocol")
        self.assertEqual(interface.connection_string(), "HID 045E:0B13 09710185645637")

    def test_uses_the_first_device_and_waits_forever_by_default(self):
        for interface in (HidInterface(0x045E, 0x0B13), HidInterface("0x045E", "0x0B13", "None", "nil")):
            self.assertIsNone(interface.serial_number)
            self.assertIsNone(interface.read_timeout)
            self.assertEqual(interface.connection_string(), "HID 045E:0B13")

    def test_creates_the_stream_with_its_settings(self):
        interface = HidInterface("0x045E", "0x0B13", "111", "5.0")
        interface.stream_class = FakeStream
        interface.set_option("REPEAT_REPORT", ["0x01", "0.5"])
        interface.connect()
        self.addCleanup(interface.disconnect)
        self.assertTrue(interface.connected())
        self.assertEqual(interface.stream.args, (0x045E, 0x0B13, "111", 5.0, 1, 0.5))

    def test_repeats_every_second_unless_told_otherwise(self):
        interface = HidInterface(1, 2)
        self.assertIsNone(interface.repeat_report_id)
        interface.set_option("repeat_report", ["0"])
        self.assertEqual((interface.repeat_report_id, interface.repeat_interval), (0, 1.0))

    def test_closes_the_old_stream_when_connecting_again(self):
        interface = HidInterface(1, 2)
        interface.stream_class = FakeStream
        interface.connect()
        interface.connect()
        self.addCleanup(interface.disconnect)
        self.assertEqual([stream.open for stream in FakeStream.created], [False, True])

    def test_keeps_reports_apart_together_with_its_protocol(self):
        interface = HidInterface(1, 2)
        interface.stream_class = Mock(return_value=FakeStream(1, 2))
        interface.stream_class.return_value.reports = [b"\x01\x10", b"\x04\x87\x00", b"\x01\x11"]
        interface.add_protocol(HidProtocol, ["0x01:2", "0x03:3"], "READ_WRITE")
        interface.connect()
        self.addCleanup(interface.disconnect)
        self.assertEqual([interface.read().buffer, interface.read().buffer], [b"\x01\x10", b"\x01\x11"])
        interface.write(Packet(None, None, "BIG_ENDIAN", None, b"\x03\x01\x02\x03\x04\x05"))
        self.assertEqual(interface.stream.written, [b"\x03\x01\x02", b"\x03\x04\x05"])

    def test_details(self):
        interface = HidInterface("0x045E", "0x0B13", "111", "5.0")
        interface.set_option("REPEAT_REPORT", ["1"])
        details = interface.details()
        expected = {
            "vendor_id": 0x045E,
            "product_id": 0x0B13,
            "serial_number": "111",
            "read_timeout": 5.0,
            "repeat_report_id": 1,
            "repeat_interval": 1.0,
        }
        self.assertEqual({name: details[name] for name in expected}, expected)
