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

from openc3.interfaces.protocols.hid_protocol import HidProtocol


class TestHidProtocol(unittest.TestCase):
    def protocol(self, *args, klass=HidProtocol):
        protocol = klass(*args)
        protocol.interface = Mock()
        protocol.interface.read_protocols = [protocol]
        return protocol

    def written(self, protocol):
        return [call.args[0] for call in protocol.interface.write_interface.call_args_list]

    def test_passes_on_reports_with_their_size(self):
        protocol = self.protocol("0x01:3,4:2")
        for report in (b"\x01\x02\x03", b"\x04\x87"):
            self.assertEqual(protocol.read_data(report, "extra"), (report, "extra"))

    def test_drops_reports_with_another_size_or_id(self):
        protocol = self.protocol("0x01:3,4:2")
        for report in (b"\x01\x02", b"\x01\x02\x03\x04", b"\x04\x02\x03", b"\x02\x02\x03"):
            self.assertEqual(protocol.read_data(report), ("STOP", None))

    def test_only_checks_the_size_without_report_ids(self):
        protocol = self.protocol("0:3")
        self.assertEqual(protocol.read_data(b"\x07\x02\x03"), (b"\x07\x02\x03", None))
        self.assertEqual(protocol.read_data(b"\x07\x02"), ("STOP", None))

    def test_passes_on_every_report_without_sizes(self):
        for protocol in (self.protocol(), self.protocol("None", "0x03:2")):
            self.assertEqual(protocol.read_data(b"\x09"), (b"\x09", None))

    def test_does_not_make_a_packet_of_nothing(self):
        self.assertEqual(self.protocol("0x01:3").read_data(b""), ("STOP", None))

    def test_splits_reports_which_arrive_together(self):
        protocol = self.protocol(None, "0x03:3,0x05:1")
        self.assertEqual(protocol.write_data(b"\x03\x01\x02\x05\x03\x04\x05", "extra"), ("STOP", "extra"))
        self.assertEqual(self.written(protocol), [b"\x03\x01\x02", b"\x05", b"\x03\x04\x05"])

    def test_joins_a_report_which_arrives_in_parts(self):
        protocol = self.protocol(None, "0x03:3")
        protocol.write_data(b"\x03\x01\x02\x03")
        self.assertEqual(self.written(protocol), [b"\x03\x01\x02"])
        protocol.write_data(b"\x04")
        protocol.write_data(b"\x05")
        self.assertEqual(self.written(protocol), [b"\x03\x01\x02", b"\x03\x04\x05"])
        protocol.write_data(b"\x03\x06\x07")
        self.assertEqual(self.written(protocol)[2:], [b"\x03\x06\x07"])

    def test_forgets_a_part_of_a_report_when_reset(self):
        protocol = self.protocol(None, "0x03:3")
        protocol.write_data(b"\x03\x01")
        protocol.reset()
        protocol.write_data(b"\x03\x04\x05")
        self.assertEqual(self.written(protocol), [b"\x03\x04\x05"])

    def test_sends_unknown_reports_unchanged(self):
        protocol = self.protocol(None, "0x03:3")
        protocol.write_data(b"\x03\x01\x02\x07\x01\x02\x03\x04")
        self.assertEqual(self.written(protocol), [b"\x03\x01\x02", b"\x07\x01\x02\x03\x04"])
        protocol = self.protocol("0x01:3")
        protocol.write_data(b"\x03\x01\x02")
        self.assertEqual(self.written(protocol), [b"\x03\x01\x02"])

    def test_subclasses_can_change_reports(self):
        class ReversingProtocol(HidProtocol):
            def write_report(self, report):
                self.interface.write_interface(report[::-1])

        protocol = self.protocol(None, {3: 2}, klass=ReversingProtocol)
        protocol.write_data(b"\x03\x01\x03\x02")
        self.assertEqual(self.written(protocol), [b"\x01\x03", b"\x02\x03"])

    def test_explains_sizes_it_does_not_understand(self):
        for reports in ("0x01", "0x01=17", "0x01:", "0x01:17,"):
            with self.assertRaisesRegex(ValueError, "ID:SIZE,ID:SIZE but were"):
                HidProtocol(reports)

    def test_refuses_sizes_which_would_never_end(self):
        for reports in ("0x03:9,0x05:0", "0x03:-1", {3: 0}):
            with self.assertRaisesRegex(ValueError, "at least 1"):
                HidProtocol(None, reports)
            with self.assertRaisesRegex(ValueError, "at least 1"):
                HidProtocol(reports)
