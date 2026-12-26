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

import tempfile
import threading
import time
import unittest
from unittest.mock import *

from openc3.accessors.template_accessor import TemplateAccessor
from openc3.interfaces.protocols.cmd_response_protocol import CmdResponseProtocol
from openc3.interfaces.stream_interface import StreamInterface
from openc3.packets.packet import Packet
from openc3.packets.packet_config import PacketConfig
from openc3.packets.structure import VariableBitSizeError
from openc3.packets.telemetry import Telemetry
from openc3.streams.stream import Stream
from test.test_helper import *


class TestCmdResponseProtocol(unittest.TestCase):
    write_buffer = ""
    read_buffer: str | bytes = ""

    class CmdResponseStream(Stream):
        def connect(self):
            pass

        def connected(self):
            return True

        def disconnect(self):
            pass

        def read_nonblock(self):
            return []

        def write(self, buffer):
            TestCmdResponseProtocol.write_buffer = buffer

        def read(self):
            return TestCmdResponseProtocol.read_buffer

    class MyInterface(StreamInterface):
        def connected(self):
            return True

    def setUp(self):
        self.interface = self.MyInterface()
        TestCmdResponseProtocol.write_buffer = ""
        TestCmdResponseProtocol.read_buffer = ""
        self.read_cnt = 0
        self.read_result = None

        # The stub streams below return data forever so cap the read queue
        # rather than letting the read thread buffer the full default budget
        self.interface.set_option("READ_QUEUE_MAX_SIZE", ["65536"])

    def tearDown(self):
        # Stop the StreamInterface read thread started by reading
        self.interface.stop_read_queue_thread()

    def test_unblocks_writes_waiting_for_responses(self):
        self.interface.stream = self.CmdResponseStream()
        self.interface.add_protocol(CmdResponseProtocol, [], "READ_WRITE")
        packet = Packet("TGT", "CMD")
        packet.template = b"SOUR:VOLT"
        packet.response = ["TGT", "READ_VOLTAGE"]
        packet.restore_defaults()

        # write blocks waiting for the response so spawn a thread
        def my_write():
            self.interface.write(packet)

        thread = threading.Thread(target=my_write)
        thread.start()

        time.sleep(0.001)
        self.interface.disconnect()
        thread.join()

    def test_works_without_a_response(self):
        self.interface.stream = self.CmdResponseStream()
        self.interface.add_protocol(CmdResponseProtocol, [], "READ_WRITE")
        packet = Packet("TGT", "CMD")
        packet.append_item("VOLTAGE", 16, "UINT")
        packet.get_item("VOLTAGE").default = 1
        packet.append_item("CHANNEL", 16, "UINT")
        packet.get_item("CHANNEL").default = 2
        packet.template = b"SOUR:VOLT <VOLTAGE>, (@<CHANNEL>)"
        packet.accessor = TemplateAccessor(packet)
        packet.restore_defaults()
        self.interface.write(packet)
        self.assertEqual(TestCmdResponseProtocol.write_buffer, b"SOUR:VOLT 1, (@2)")

    def test_logs_an_error_if_it_doesnt_receive_a_response(self):
        self.interface.stream = self.CmdResponseStream()
        self.interface.add_protocol(CmdResponseProtocol, [0.03, 0.02, True], "READ_WRITE")
        self.interface.target_names = ["TGT"]
        packet = Packet("TGT", "CMD")
        packet.template = b"GO"
        packet.response = ["TGT", "DATA"]
        packet.restore_defaults()
        self.interface.connect()
        start = time.time()
        with self.assertRaisesRegex(RuntimeError, "Timeout waiting for response"):
            self.interface.write(packet)
        self.assertAlmostEqual(time.time() - start, 0.03, places=1)

    def test_disconnects_if_it_doesnt_receive_a_response(self):
        self.interface.stream = self.CmdResponseStream()
        self.interface.add_protocol(CmdResponseProtocol, [0.03, 0.02, True], "READ_WRITE")
        self.interface.target_names = ["TGT"]
        packet = Packet("TGT", "CMD")
        packet.template = b"GO"
        packet.response = ["TGT", "DATA"]
        packet.restore_defaults()
        self.interface.connect
        start = time.time()
        with self.assertRaisesRegex(RuntimeError, "Timeout waiting for response"):
            self.interface.write(packet)
        self.assertAlmostEqual(time.time() - start, 0.03, places=1)

    def test_doesnt_expect_responses_for_empty_response_fields(self):
        self.interface.stream = self.CmdResponseStream()
        self.interface.add_protocol(CmdResponseProtocol, [], "READ_WRITE")
        self.interface.target_names = ["TGT"]
        packet = Packet("TGT", "CMD")
        packet.template = b"GO"
        packet.restore_defaults()
        self.interface.connect
        self.interface.write(packet)

    @patch("openc3.interfaces.protocols.cmd_response_protocol.System")
    def test_processes_responses_with_no_id_fields(self, mock_system):
        tf = tempfile.NamedTemporaryFile(mode="w")
        tf.write("TELEMETRY TGT READ_VOLTAGE BIG_ENDIAN\n")
        tf.write("  ACCESSOR TemplateAccessor\n")
        tf.write('  TEMPLATE "<VOLTAGE>"\n')
        tf.write("  APPEND_ITEM VOLTAGE 16 UINT\n")
        tf.seek(0)
        pc = PacketConfig()
        pc.process_file(tf.name, "SYSTEM")
        tf.close()

        mock_system.telemetry = Telemetry(pc, mock_system)
        self.interface.stream = self.CmdResponseStream()
        # Use the default response timeout (matches the Ruby spec). This test expects a
        # successful response, so a short timeout flakes under load when the read thread
        # has not delivered the response yet.
        self.interface.add_protocol(CmdResponseProtocol, [], "READ_WRITE")
        # Add extra target names to the interface to ensure we grab the correct one
        self.interface.target_names = ["BLAH", "TGT", "OTHER"]
        packet = Packet("TGT", "CMD")
        packet.accessor = TemplateAccessor(packet)
        packet.append_item("VOLTAGE", 16, "UINT")
        packet.get_item("VOLTAGE").default = 11
        packet.append_item("CHANNEL", 16, "UINT")
        packet.get_item("CHANNEL").default = 1
        packet.template = b"SOUR:VOLT <VOLTAGE>, (@<CHANNEL>)"
        packet.response = ["TGT", "READ_VOLTAGE"]
        packet.restore_defaults()
        TestCmdResponseProtocol.read_buffer = b"\x31\x30"  # ASCII 31, 30 is '10'
        self.interface.connect()
        self.read_result = None

        protocol = self.interface.read_protocols[0]

        # write blocks waiting for the response so spawn a thread
        def my_read():
            # Data read before the write isn't identified as its response
            deadline = time.time() + 5
            while protocol.response_packet is None and time.time() < deadline:
                time.sleep(0.001)
            self.read_result = self.interface.read()

        thread = threading.Thread(target=my_read)
        thread.start()

        self.interface.write(packet)
        thread.join()
        self.assertEqual(TestCmdResponseProtocol.write_buffer, b"SOUR:VOLT 11, (@1)")
        self.assertEqual(self.read_result.read("VOLTAGE"), (10))

    @patch("openc3.interfaces.protocols.cmd_response_protocol.System")
    def test_releases_a_write_with_no_response_timeout_when_its_response_is_rejected(self, mock_system):
        response = Packet("TGT", "READ_VOLTAGE")
        response.append_item("LENGTH", 32, "UINT")
        item = response.append_item("DATA", 0, "BLOCK")
        item.variable_bit_size = {
            "length_item_name": "LENGTH",
            "length_bits_per_count": 8,
            "length_value_bit_offset": 0,
        }
        response.set_item(item)
        mock_system.telemetry.packet.return_value = response

        self.interface.stream = self.CmdResponseStream()
        # No response timeout so the write waits until a response arrives
        self.interface.add_protocol(CmdResponseProtocol, [None], "READ_WRITE")
        protocol = self.interface.read_protocols[0]
        self.interface.target_names = ["TGT"]
        packet = Packet("TGT", "CMD")
        packet.template = b"GO"
        packet.response = ["TGT", "READ_VOLTAGE"]
        packet.restore_defaults()
        # LENGTH claims 65536 bytes of DATA but only 2 follow
        TestCmdResponseProtocol.read_buffer = b"\x00\x01\x00\x00\x03\x04"
        self.interface.connect()
        write_thread = threading.Thread(target=self.interface.write, args=(packet,))
        write_thread.start()
        try:
            deadline = time.time() + 5
            while protocol.response_packet is None and time.time() < deadline:
                time.sleep(0.01)
            with self.assertRaises(VariableBitSizeError):
                self.interface.read()
            write_thread.join(5)
            self.assertFalse(write_thread.is_alive())
            self.assertEqual(TestCmdResponseProtocol.write_buffer, b"GO")
        finally:
            # Without the fix the write never returns, so disconnect to release it
            self.interface.disconnect()
            write_thread.join(5)

    def test_write_details_returns_correct_information(self):
        self.interface.add_protocol(CmdResponseProtocol, [0.5, 0.02, True], "READ_WRITE")
        protocol = self.interface.write_protocols[0]
        details = protocol.write_details()

        # Check that it returns a dictionary
        self.assertIsInstance(details, dict)

        # Check base protocol fields from super()
        self.assertIn("name", details)
        self.assertEqual(details["name"], "CmdResponseProtocol")
        self.assertIn("write_data_input_time", details)
        self.assertIn("write_data_input", details)
        self.assertIn("write_data_output_time", details)
        self.assertIn("write_data_output", details)

        # Check cmd response protocol specific fields
        self.assertIn("response_timeout", details)
        self.assertEqual(details["response_timeout"], 0.5)
        self.assertIn("response_polling_period", details)
        self.assertEqual(details["response_polling_period"], 0.02)
        self.assertIn("raise_exceptions", details)
        self.assertEqual(details["raise_exceptions"], True)
        self.assertIn("response_packet", details)

    def test_read_details_returns_correct_information(self):
        self.interface.add_protocol(CmdResponseProtocol, [1.0, 0.1, False], "READ_WRITE")
        protocol = self.interface.read_protocols[0]
        details = protocol.read_details()

        # Check that it returns a dictionary
        self.assertIsInstance(details, dict)

        # Check base protocol fields from super()
        self.assertIn("name", details)
        self.assertEqual(details["name"], "CmdResponseProtocol")
        self.assertIn("read_data_input_time", details)
        self.assertIn("read_data_input", details)
        self.assertIn("read_data_output_time", details)
        self.assertIn("read_data_output", details)

        # Check cmd response protocol specific read fields (same as write for this protocol)
        self.assertIn("response_timeout", details)
        self.assertEqual(details["response_timeout"], 1.0)
        self.assertIn("response_polling_period", details)
        self.assertEqual(details["response_polling_period"], 0.1)
        self.assertIn("raise_exceptions", details)
        self.assertEqual(details["raise_exceptions"], False)
        self.assertIn("response_packet", details)
