# Copyright 2026 OpenC3, Inc.
# All Rights Reserved.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
# See LICENSE.md for more details.

# This file may also be used under the terms of a commercial license
# if purchased from OpenC3, Inc.

import itertools
import tempfile
import unittest
from datetime import datetime, timezone
from unittest.mock import *

from openc3.interfaces.protocols.fixed_protocol import FixedProtocol
from openc3.interfaces.stream_interface import StreamInterface
from openc3.packets.commands import Commands
from openc3.packets.packet_config import PacketConfig
from openc3.packets.telemetry import Telemetry
from openc3.streams.stream import Stream
from openc3.system.system import System
from test.test_helper import *


class TestFixedProtocol(unittest.TestCase):
    index = 0

    class FixedStream(Stream):
        def connect(self):
            pass

        def connected(self):
            return True

        def disconnect(self):
            pass

        def read(self):
            match TestFixedProtocol.index:
                case 0:
                    return b"\x00"  # UNKNOWN
                case 1:
                    return b"\x01"  # SYSTEM META
                case 2:
                    return b"\x02"  # SYSTEM LIMITS

    class MyInterface(StreamInterface):
        def connected(self):
            return True

    def setUp(self):
        mock_redis(self)
        setup_system()
        self.interface = TestFixedProtocol.MyInterface()

        # The stub streams below return data forever so cap the read queue
        # rather than letting the read thread buffer the full default budget
        self.interface.set_option("READ_QUEUE_MAX_SIZE", ["65536"])

    def tearDown(self):
        # Stop the StreamInterface read thread started by reading
        self.interface.stop_read_queue_thread()

    def test_initializes_attributes(self):
        self.interface.add_protocol(FixedProtocol, [2, 1, "0xDEADBEEF", False, True], "READ_WRITE")
        self.assertEqual(self.interface.read_protocols[0].data, b"")
        self.assertEqual(self.interface.read_protocols[0].min_id_size, 2)
        self.assertEqual(self.interface.read_protocols[0].discard_leading_bytes, 1)
        self.assertEqual(self.interface.read_protocols[0].sync_pattern, b"\xde\xad\xbe\xef")
        self.assertFalse(self.interface.read_protocols[0].telemetry)
        self.assertTrue(self.interface.read_protocols[0].fill_fields)

    def test_returns_unknown_packets(self):
        self.interface.add_protocol(FixedProtocol, [1], "READ")
        self.interface.stream = TestFixedProtocol.FixedStream()
        self.interface.target_names = ["SYSTEM"]
        self.interface.cmd_target_names = ["SYSTEM"]
        self.interface.tlm_target_names = ["SYSTEM"]
        # Initialize the read with a packet identified as SYSTEM META
        TestFixedProtocol.index = 1
        packet = self.interface.read()
        self.assertNotEqual(packet.received_time.timestamp(), 0.0)
        self.assertEqual(packet.target_name, "SYSTEM")
        self.assertEqual(packet.packet_name, "META")
        self.assertEqual(packet.buffer[0], 1)
        # Return zeros which will not be identified
        TestFixedProtocol.index = 0
        # The read thread buffers ahead so flush it to pick up the new data
        self.interface.stop_read_queue_thread()
        packet = self.interface.read()
        # Unknown packets are timestamped with when their data was read
        self.assertIsNotNone(packet.received_time)
        self.assertEqual(packet.received_time, self.interface.read_queue_data_time)
        self.assertIsNone(packet.target_name)
        self.assertIsNone(packet.packet_name)
        self.assertEqual(packet.buffer, b"\x00")

    # TODO: Only works when run by itself
    # def test_raises_an_exception_if_unknown_packet(self):
    #     self.interface.add_protocol(
    #         FixedProtocol, [1, 0, None, True, False, True], "READ"
    #     )
    #     self.interface.stream = TestFixedProtocol.FixedStream()
    #     self.interface.target_names = ["SYSTEM"]
    #     self.interface.cmd_target_names = ["SYSTEM"]
    #     self.interface.tlm_target_names = ["SYSTEM"]
    #     with self.assertRaisesRegex(RuntimeError, "Unknown data"):
    #         self.interface.read()

    def test_handles_targets_with_no_defined_telemetry(self):
        self.interface.add_protocol(FixedProtocol, [1], "READ")
        self.interface.stream = TestFixedProtocol.FixedStream()
        self.interface.target_names = ["EMPTY"]
        self.interface.cmd_target_names = ["EMPTY"]
        self.interface.tlm_target_names = ["EMPTY"]
        TestFixedProtocol.index = 1
        packet = self.interface.read()
        # Unknown packets are timestamped with when their data was read
        self.assertIsNotNone(packet.received_time)
        self.assertEqual(packet.received_time, self.interface.read_queue_data_time)
        self.assertIsNone(packet.target_name)
        self.assertIsNone(packet.packet_name)
        self.assertEqual(packet.buffer, b"\x01")

    def test_reads_telemetry_data_from_the_stream(self):
        target = System.targets["SYSTEM"]
        self.interface.add_protocol(FixedProtocol, [1], "READ_WRITE")
        self.interface.stream = TestFixedProtocol.FixedStream()
        self.interface.target_names = ["SYSTEM"]
        self.interface.cmd_target_names = ["SYSTEM"]
        self.interface.tlm_target_names = ["SYSTEM"]
        TestFixedProtocol.index = 1
        packet = self.interface.read()
        self.assertLess(
            datetime.now(timezone.utc).timestamp() - packet.received_time.timestamp(),
            0.1,
        )
        self.assertEqual(packet.target_name, "SYSTEM")
        self.assertEqual(packet.packet_name, "META")
        TestFixedProtocol.index = 2
        # The read thread buffers ahead so flush it to pick up the new data
        self.interface.stop_read_queue_thread()
        packet = self.interface.read()
        self.assertLess(
            datetime.now(timezone.utc).timestamp() - packet.received_time.timestamp(),
            0.1,
        )
        self.assertEqual(packet.target_name, "SYSTEM")
        self.assertEqual(packet.packet_name, "LIMITS_CHANGE")
        target.tlm_unique_id_mode = True
        TestFixedProtocol.index = 1
        # The read thread buffers ahead so flush it to pick up the new data
        self.interface.stop_read_queue_thread()
        packet = self.interface.read()
        self.assertLess(
            datetime.now(timezone.utc).timestamp() - packet.received_time.timestamp(),
            0.1,
        )
        self.assertEqual(packet.target_name, "SYSTEM")
        self.assertEqual(packet.packet_name, "META")
        TestFixedProtocol.index = 2
        # The read thread buffers ahead so flush it to pick up the new data
        self.interface.stop_read_queue_thread()
        packet = self.interface.read()
        self.assertLess(
            datetime.now(timezone.utc).timestamp() - packet.received_time.timestamp(),
            0.1,
        )
        self.assertEqual(packet.target_name, "SYSTEM")
        self.assertEqual(packet.packet_name, "LIMITS_CHANGE")
        target.tlm_unique_id_mode = False

    def test_reads_command_data_from_the_stream(self):
        target = System.targets["SYSTEM"]
        packet = System.commands.packet("SYSTEM", "STARTLOGGING")
        packet.restore_defaults()
        buffer = packet.buffer[:]

        class FixedStream2(Stream):
            def connect(self):
                pass

            def connected(self):
                return True

            def read(self):
                # Prepend a matching sync pattern to test the discard
                return b"\x1a\xcf\xfc\x1d\x55\x55" + buffer

        # Require 8 bytes, discard 6 leading bytes, use 0x1ACFFC1D sync, telemetry = False (command)
        self.interface.add_protocol(FixedProtocol, [8, 6, "0x1ACFFC1D", False], "READ_WRITE")
        self.interface.stream = FixedStream2()
        self.interface.target_names = ["SYSTEM"]
        self.interface.cmd_target_names = ["SYSTEM"]
        self.interface.tlm_target_names = ["SYSTEM"]
        target.cmd_unique_id_mode = False
        packet = self.interface.read()
        self.assertLess(
            datetime.now(timezone.utc).timestamp() - packet.received_time.timestamp(),
            0.1,
        )
        self.assertEqual(packet.target_name, "SYSTEM")
        self.assertEqual(packet.packet_name, "STARTLOGGING")
        self.assertEqual(packet.buffer, buffer)
        target.cmd_unique_id_mode = True
        packet = self.interface.read()
        self.assertLess(
            datetime.now(timezone.utc).timestamp() - packet.received_time.timestamp(),
            0.1,
        )
        self.assertEqual(packet.target_name, "SYSTEM")
        self.assertEqual(packet.packet_name, "STARTLOGGING")
        self.assertEqual(packet.buffer, buffer)
        target.cmd_unique_id_mode = False

    def test_write_details_returns_correct_information(self):
        self.interface.add_protocol(FixedProtocol, [8, 2, "0xDEADBEEF", True, False, True], "READ_WRITE")
        protocol = self.interface.write_protocols[0]
        details = protocol.write_details()

        # Check that it returns a dictionary
        self.assertIsInstance(details, dict)

        # Check base protocol fields from super()
        self.assertIn("name", details)
        self.assertEqual(details["name"], "FixedProtocol")
        self.assertIn("write_data_input_time", details)
        self.assertIn("write_data_input", details)
        self.assertIn("write_data_output_time", details)
        self.assertIn("write_data_output", details)

        # Check fixed protocol specific fields
        self.assertIn("min_id_size", details)
        self.assertEqual(details["min_id_size"], 8)
        self.assertIn("telemetry", details)
        self.assertEqual(details["telemetry"], True)
        self.assertIn("unknown_raise", details)
        self.assertEqual(details["unknown_raise"], True)

    def test_read_details_returns_correct_information(self):
        self.interface.add_protocol(FixedProtocol, [4, 1, "0xABCD", False, True, False], "READ_WRITE")
        protocol = self.interface.read_protocols[0]
        details = protocol.read_details()

        # Check that it returns a dictionary
        self.assertIsInstance(details, dict)

        # Check base protocol fields from super()
        self.assertIn("name", details)
        self.assertEqual(details["name"], "FixedProtocol")
        self.assertIn("read_data_input_time", details)
        self.assertIn("read_data_input", details)
        self.assertIn("read_data_output_time", details)
        self.assertIn("read_data_output", details)

        # Check fixed protocol specific read fields (same as write for this protocol)
        self.assertIn("min_id_size", details)
        self.assertEqual(details["min_id_size"], 4)
        self.assertIn("telemetry", details)
        self.assertEqual(details["telemetry"], False)
        self.assertIn("unknown_raise", details)
        self.assertEqual(details["unknown_raise"], False)

    def test_identifies_normal_packets_but_not_subpackets(self):
        import tempfile

        from openc3.packets.packet_config import PacketConfig

        tf = tempfile.NamedTemporaryFile(mode="w", suffix=".txt", delete=False)
        tf.write("TELEMETRY TEST PKT1 BIG_ENDIAN 'Normal Packet'\n")
        tf.write("  APPEND_ID_ITEM item1 8 UINT 1 'Item1'\n")
        tf.write("  APPEND_ITEM item2 8 UINT 'Item2'\n")
        tf.write("TELEMETRY TEST SUB1 BIG_ENDIAN 'Subpacket'\n")
        tf.write("  SUBPACKET\n")
        tf.write("  APPEND_ID_ITEM item1 8 UINT 10 'Item1'\n")
        tf.write("  APPEND_ITEM item2 8 UINT 'Item2'\n")
        tf.write("TELEMETRY TEST VIRTUAL_PKT BIG_ENDIAN 'Virtual Packet'\n")
        tf.write("  VIRTUAL\n")
        tf.write("  APPEND_ID_ITEM item1 8 UINT 99 'Item1'\n")
        tf.write("  APPEND_ITEM item2 8 UINT 'Item2'\n")
        tf.seek(0)

        pc = PacketConfig()
        pc.process_file(tf.name, "TEST")
        tf.close()

        from openc3.packets.telemetry import Telemetry
        from openc3.system.system import System

        System.telemetry = Telemetry(pc, System)
        System.telemetry.config = pc

        # Create interface with fixed protocol
        from openc3.interfaces.protocols.fixed_protocol import FixedProtocol
        from openc3.interfaces.stream_interface import StreamInterface

        interface = StreamInterface()
        # The mock streams below return data forever so stop the read thread
        self.addCleanup(interface.stop_read_queue_thread)
        interface.add_protocol(FixedProtocol, [2, 0, None, True], "READ_WRITE")
        interface.target_names = ["TEST"]
        interface.tlm_target_names = ["TEST"]

        # Test normal packet PKT1 (ID=1)
        class MockStream1:
            def __init__(self):
                self.data = b"\x01\x05"
                self.index = 0

            def read(self, count=None):
                return self.data

            def connected(self):
                return True

        interface.stream = MockStream1()
        packet = interface.read()
        self.assertIsNotNone(packet)
        self.assertEqual(packet.buffer, b"\x01\x05")
        self.assertEqual(packet.target_name, "TEST")
        self.assertEqual(packet.packet_name, "PKT1")

        # Test subpacket SUB1 (ID=10) - should not be identified
        class MockStream2:
            def __init__(self):
                self.data = b"\x0a\x06"
                self.index = 0

            def read(self, count=None):
                return self.data

            def connected(self):
                return True

        interface.stream = MockStream2()
        packet = interface.read()
        self.assertIsNone(packet.target_name)
        self.assertIsNone(packet.packet_name)

        # Test virtual packet (ID=99) - should not be identified
        class MockStream3:
            def __init__(self):
                self.data = b"\x63\x07"
                self.index = 0

            def read(self, count=None):
                return self.data

            def connected(self):
                return True

        interface.stream = MockStream3()
        packet = interface.read()
        self.assertIsNone(packet.target_name)
        self.assertIsNone(packet.packet_name)

    def test_accepts_hex_string_for_min_id_size(self):
        self.interface.add_protocol(FixedProtocol, ["0x4"], "READ_WRITE")
        self.assertEqual(self.interface.read_protocols[0].min_id_size, 4)


class TestFixedProtocolCatchAll(unittest.TestCase):
    def build_config(self, keyword: str, catch_first: bool, mixed: bool) -> PacketConfig:
        if keyword == "TELEMETRY":
            item = "APPEND_ITEM VALUE 8 UINT"
            id_item = "APPEND_ID_ITEM ID {0} UINT {1}"
        else:
            item = "APPEND_PARAMETER VALUE 8 UINT 0 255 0"
            id_item = "APPEND_ID_PARAMETER ID {0} UINT {1} {1} {1}"
        catchall = f"{keyword} TEST CATCH BIG_ENDIAN\n  CATCHALL\n  {item}\n"
        packets = [f"{keyword} TEST PKT1 BIG_ENDIAN\n  {id_item.format(8, 1)}\n  {item}\n"]
        if mixed:
            # A different ID size triggers unique_id_mode
            packets.append(f"{keyword} TEST PKT2 BIG_ENDIAN\n  {id_item.format(16, 0x0200)}\n")
        packets.insert(0 if catch_first else len(packets), catchall)
        packets.append(f"{keyword} OTHER PKT3 BIG_ENDIAN\n  {id_item.format(8, 3)}\n  {item}\n")
        pc = PacketConfig()
        with tempfile.NamedTemporaryFile(mode="w", suffix=".txt") as tf:
            tf.write("".join(packets))
            tf.flush()
            # SYSTEM keeps the target names in the definitions
            pc.process_file(tf.name, "SYSTEM")
        return pc

    def identify(self, data: bytes, telemetry: bool) -> tuple[str | None, bytes]:
        protocol = FixedProtocol(1)
        protocol.interface = Mock(tlm_target_names=["TEST", "OTHER"], cmd_target_names=["TEST", "OTHER"])
        protocol.telemetry = telemetry
        protocol.data = data
        packet_data, _extra = protocol.identify_and_finish_packet()
        return protocol.packet_name, packet_data

    def test_matches_the_catchall_last(self):
        for catch_first, mixed in itertools.product((True, False), repeat=2):
            tlm = Telemetry(self.build_config("TELEMETRY", catch_first, mixed), Mock())
            cmd = Commands(self.build_config("COMMAND", catch_first, mixed), Mock())
            with patch.object(System, "instance_obj", Mock(telemetry=tlm, commands=cmd)):
                for telemetry in (True, False):
                    with self.subTest(catch_first=catch_first, mixed=mixed, telemetry=telemetry):
                        self.assertEqual(self.identify(b"\x01\x05", telemetry), ("PKT1", b"\x01\x05"))
                        if mixed:
                            self.assertEqual(self.identify(b"\x02\x00", telemetry), ("PKT2", b"\x02\x00"))
                        # In a later target than the catch-all
                        self.assertEqual(self.identify(b"\x03\x05", telemetry), ("PKT3", b"\x03\x05"))
                        # CATCH is only 1 byte long
                        self.assertEqual(self.identify(b"\x09\x05", telemetry), ("CATCH", b"\x09"))
