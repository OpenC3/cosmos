# Copyright 2026 OpenC3, Inc.
# All Rights Reserved.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
# See LICENSE.md for more details.

# This file may also be used under the terms of a commercial license
# if purchased from OpenC3, Inc.

import errno
import json
import math
import os
import tempfile
import threading
import time
import unittest
from datetime import UTC, datetime
from unittest.mock import *

from openc3.config.config_parser import ConfigParser
from openc3.interfaces.interface import Interface
from openc3.interfaces.protocols.protocol import Protocol
from openc3.microservices.interface_microservice import InterfaceCmdHandlerThread, InterfaceMicroservice
from openc3.models.cvt_model import CvtModel
from openc3.models.interface_model import InterfaceModel
from openc3.models.interface_status_model import InterfaceStatusModel
from openc3.models.microservice_model import MicroserviceModel
from openc3.models.target_model import TargetModel
from openc3.packets.command_validator import CommandValidatorResult
from openc3.packets.packet import Packet
from openc3.packets.structure import VariableBitSizeError
from openc3.system.system import System
from openc3.topics.interface_topic import InterfaceTopic
from openc3.topics.telemetry_decom_topic import TelemetryDecomTopic
from openc3.topics.topic import Topic
from openc3.utilities.json import JsonEncoder
from openc3.utilities.store import EphemeralStore, Store
from openc3.utilities.store_queued import EphemeralStoreQueued, StoreQueued
from openc3.utilities.time import from_nsec_from_epoch
from test.test_helper import *


# This must be here in order to work when running more than this individual file
class MyInterface(Interface):
    connect_raise = False
    read_interface_raise = False

    def __init__(self, hostname="default", port=12345):
        self.hostname = hostname
        self.port = port
        self._connected = False
        self.connect_count = 0
        self.disconnect_count = 0
        self.disconnect_delay = 0
        self.connect_calls = 0
        super().__init__()

    def connect(self):
        self.connect_count += 1
        time.sleep(0.001)
        super().connect()
        self.data = b"\x00"
        self._connected = True
        if MyInterface.connect_raise:
            raise RuntimeError("test-error")

    def connected(self):
        return self._connected

    def disconnect(self):
        time.sleep(0.001)
        self.disconnect_count += 1
        self.data = None  # Upon disconnect the read_interface should return None
        time.sleep(self.disconnect_delay)
        self._connected = False
        super().disconnect()

    def read_interface(self):
        time.sleep(0.001)
        if MyInterface.read_interface_raise:
            raise RuntimeError("test-error")
        time.sleep(0.01)
        return self.data, None

    def write_interface(self, data, extra=None):
        return data, extra

    def interface_cmd(self, cmd_name, *cmd_args):
        self.interface_cmd_name = cmd_name
        self.interface_cmd_args = cmd_args

    def protocol_cmd(self, cmd_name, *cmd_args, read_write="READ_WRITE", index=-1):
        self.protocol_cmd_name = cmd_name
        self.protocol_cmd_args = cmd_args
        self.protocol_read_write = read_write
        self.protocol_index = index


class TestInterfaceMicroservice(unittest.TestCase):
    CONNECTING_MSG = "Connect"
    CONN_SUCCESS_MSG = "Connection Success"

    def setUp(self):
        mock_redis(self)
        setup_system()

        target = "INST"
        model = TargetModel(folder_name=target, name=target, scope="DEFAULT")
        model.create()

        packet = System.telemetry.packet("INST", "HEALTH_STATUS")
        packet.received_time = datetime.now(UTC)
        packet.stored = False
        packet.check_limits()
        TelemetryDecomTopic.write_packet(packet, scope="DEFAULT")
        time.sleep(0.01)  # Allow the write to happen

        mock_system = Mock(System)
        self.patch_system = patch("openc3.system.system.System", return_value=mock_system)
        self.mock_system = self.patch_system.start()
        self.addCleanup(self.patch_system.stop)

        self.patch_get_class = patch(
            "openc3.models.interface_model.get_class_from_module",
            return_value=MyInterface,
        )
        self.patch_get_class.start()
        self.addCleanup(self.patch_get_class.stop)

        # allow(System).to receive(:setup_targets).and_return(None)
        # self.interface = double("Interface").as_null_object
        # allow(self.interface).to receive(:connected?).and_return(True)
        # allow(System).to receive(:targets).and_return({ "INST" : self.interface })

        model = InterfaceModel(
            name="INST_INT",
            scope="DEFAULT",
            target_names=["INST"],
            cmd_target_names=["INST"],
            tlm_target_names=["INST"],
            config_params=["test_interface.py"],
        )
        model.create()
        model = MicroserviceModel(
            folder_name="INST",
            name="DEFAULT__INTERFACE__INST_INT",
            scope="DEFAULT",
            target_names=["INST"],
        )
        model.create()

        # Initialize the CVT so the setting of the packet_count can work
        for _, packet in System.telemetry.packets("INST").items():
            json_hash = CvtModel.build_json_from_packet(packet)
            CvtModel.set(
                json_hash,
                packet.target_name,
                packet.packet_name,
                scope="DEFAULT",
            )

    def start_microservice(self, im):
        """Start im.run() in a thread and register cleanups that run even if a
        later assertion fails. Without this a failed assertion skips the inline
        shutdown and leaks a live microservice thread into every following test
        in the session, which has crashed the interpreter in CI."""
        thread = threading.Thread(target=im.run)
        thread.start()
        # Cleanups run LIFO: shutdown signals stop, then join waits.
        self.addCleanup(thread.join, 5)
        self.addCleanup(im.shutdown)
        return thread

    def wait_for_state(self, state, timeout=5):
        """Poll the interface status until it reaches state. A fixed sleep is not
        enough on a loaded CI runner where connecting can take much longer than
        it does locally."""
        end_time = time.time() + timeout
        while True:
            all_interfaces = InterfaceStatusModel.all(scope="DEFAULT")
            if all_interfaces["INST_INT"]["state"] == state or time.time() > end_time:
                return all_interfaces
            time.sleep(0.01)

    def wait_for_output(self, stdout, text, timeout=5):
        """Poll captured output until text appears, then assert on it so the
        failure message still shows everything that was captured."""
        end_time = time.time() + timeout
        while text not in stdout.getvalue() and time.time() < end_time:
            time.sleep(0.01)
        self.assertIn(text, stdout.getvalue())

    def test_creates_an_interface_updates_status_and_starts_cmd_thread(self):
        im = InterfaceMicroservice("DEFAULT__INTERFACE__INST_INT")
        # Registered before the assertions so a failure cannot leak the handler
        # and metrics threads into the rest of the session. shutdown() is
        # idempotent, so the explicit call below is still fine.
        self.addCleanup(im.shutdown)
        self.assertEqual(im.config["name"], "DEFAULT__INTERFACE__INST_INT")
        self.assertEqual(im.interface.name, "INST_INT")
        self.assertEqual(im.interface.state, "ATTEMPTING")
        self.assertEqual(im.interface.target_names, ["INST"])
        self.assertEqual(im.interface.cmd_target_names, ["INST"])
        self.assertEqual(im.interface.tlm_target_names, ["INST"])
        data = InterfaceStatusModel.all(scope="DEFAULT")
        self.assertEqual(data["INST_INT"]["name"], "INST_INT")
        self.assertEqual(data["INST_INT"]["state"], "ATTEMPTING")

        # The command handler thread is created and running. We check the handler
        # thread directly rather than the global thread count because the metrics
        # thread is a process-wide singleton, so the delta depends on test ordering
        # across the full suite.
        self.assertIsNotNone(im.handler_thread)
        self.assertTrue(im.handler_thread.thread.is_alive())

        im.shutdown()
        im.handler_thread.thread.join(5)  # Wait for the handler to exit (no fixed sleep race)
        self.assertFalse(im.handler_thread.thread.is_alive())

    # def test_preserves_existing_packet_counts(self):
    #     # Initialize the telemetry topic with a non-zero RECEIVED_COUNT
    #     for _, packet in System.telemetry.packets("INST").items():
    #         packet.received_time = datetime.now(UTC)
    #         packet.received_count = 10
    #         TelemetryTopic.write_packet(packet, scope="DEFAULT")
    #     im = InterfaceMicroservice("DEFAULT__INTERFACE__INST_INT")
    #     for _, packet in System.telemetry.packets("INST").items():
    #         print(packet.read("RECEIVED_COUNT"))
    #         self.assertEqual(packet.read("RECEIVED_COUNT"), 10)
    #     im.shutdown()
    #     time.sleep(0.1)  # Allow threads to exit

    def test_handles_exceptions_in_connect(self):
        MyInterface.connect_raise = True
        im = InterfaceMicroservice("DEFAULT__INTERFACE__INST_INT")
        all_interfaces = InterfaceStatusModel.all(scope="DEFAULT")
        self.assertEqual(all_interfaces["INST_INT"]["state"], "ATTEMPTING")
        im.interface.reconnect_delay = 0.1  # Override the reconnect delay to be quick

        for stdout in capture_io():
            self.start_microservice(im)
            self.wait_for_output(stdout, TestInterfaceMicroservice.CONNECTING_MSG)
            self.wait_for_output(stdout, "Connection INST_INT failed due to RuntimeError('test-error')")

            MyInterface.connect_raise = False
            all_interfaces = self.wait_for_state("CONNECTED")
            self.assertEqual(all_interfaces["INST_INT"]["state"], "CONNECTED")

            self.wait_for_output(stdout, TestInterfaceMicroservice.CONN_SUCCESS_MSG)

    def test_handles_exceptions_while_reading(self):
        MyInterface.read_interface_raise = True
        im = InterfaceMicroservice("DEFAULT__INTERFACE__INST_INT")
        all_interfaces = InterfaceStatusModel.all(scope="DEFAULT")
        self.assertEqual(all_interfaces["INST_INT"]["state"], ("ATTEMPTING"))
        im.interface.reconnect_delay = 0.1  # Override the reconnect delay to be quick
        for stdout in capture_io():
            self.start_microservice(im)
            self.wait_for_output(stdout, TestInterfaceMicroservice.CONNECTING_MSG)
            self.wait_for_output(stdout, TestInterfaceMicroservice.CONN_SUCCESS_MSG)
            self.wait_for_output(stdout, "Connection Lost: RuntimeError('test-error')")

            MyInterface.read_interface_raise = False
            all_interfaces = self.wait_for_state("CONNECTED")  # Allow to reconnect
            self.assertEqual(all_interfaces["INST_INT"]["state"], "CONNECTED")

    def test_drops_a_packet_that_cant_be_processed_without_disconnecting(self):
        im = InterfaceMicroservice("DEFAULT__INTERFACE__INST_INT")
        im.interface.reconnect_delay = 0.1
        original_identify = System.telemetry.identify_and_set_buffer
        calls = []

        def identify(*args, **kwargs):
            calls.append(1)
            if len(calls) <= 2:
                raise VariableBitSizeError("bad length")
            return original_identify(*args, **kwargs)

        written = []
        with (
            patch.object(System.telemetry, "identify_and_set_buffer", side_effect=identify),
            patch(
                "openc3.microservices.interface_microservice.TelemetryTopic.write_packet",
                side_effect=lambda packet, *args, **kwargs: written.append(packet),
            ),
        ):
            for stdout in capture_io():
                thread = self.start_microservice(im)
                self.wait_for_output(
                    stdout,
                    "INST_INT: Dropping packet of 1 bytes starting with: 00 due to VariableBitSizeError('bad length')",
                )
                end_time = time.time() + 5
                while len(written) < 2 and time.time() < end_time:
                    time.sleep(0.01)
                output = stdout.getvalue()  # Before the shutdown's own disconnect
                self.assertEqual(im.interface.disconnect_count, 0)
                im.shutdown()
                thread.join(5)
                self.assertFalse(thread.is_alive())
                # The traceback is only logged for the first error of each class
                self.assertEqual(output.count("VariableBitSizeError: bad length"), 1)
                self.assertNotIn("Connection Lost", output)
                # Packets after the bad ones are published and counted, compared
                # once the reader has stopped
                self.assertGreaterEqual(len(written), 2)
                self.assertEqual(len(written), len(calls) - 2)
                self.assertEqual(im.count, len(written))

    def test_drops_a_packet_the_interface_rejects_while_reading_without_disconnecting(self):
        im = InterfaceMicroservice("DEFAULT__INTERFACE__INST_INT")
        im.interface.reconnect_delay = 0.1
        original_read = im.interface.read
        reads = []

        def read():
            reads.append(1)
            # An MQTT topic or CmdResponseProtocol response sets the buffer while reading
            if len(reads) <= 2:
                raise VariableBitSizeError("bad length")
            return original_read()

        written = []
        with (
            patch.object(im.interface, "read", side_effect=read),
            patch(
                "openc3.microservices.interface_microservice.TelemetryTopic.write_packet",
                side_effect=lambda packet, *args, **kwargs: written.append(packet),
            ),
        ):
            for stdout in capture_io():
                thread = self.start_microservice(im)
                self.wait_for_output(stdout, "INST_INT: Dropping packet due to VariableBitSizeError('bad length')")
                end_time = time.time() + 5
                while len(written) < 1 and time.time() < end_time:
                    time.sleep(0.01)
                output = stdout.getvalue()  # Before the shutdown's own disconnect
                self.assertEqual(im.interface.disconnect_count, 0)
                im.shutdown()
                thread.join(5)
                self.assertEqual(output.count("VariableBitSizeError: bad length"), 1)
                self.assertNotIn("Connection Lost", output)
                self.assertGreaterEqual(len(written), 1)

    def test_logs_a_packet_error_traceback_again_after_reconnecting(self):
        im = InterfaceMicroservice("DEFAULT__INTERFACE__INST_INT")
        self.addCleanup(im.shutdown)
        error = self._raised(VariableBitSizeError("bad length"))
        for stdout in capture_io():
            im.handle_packet_error(None, error)
            im.handle_packet_error(None, error)
            self.assertEqual(stdout.getvalue().count("VariableBitSizeError: bad length"), 1)
            im.connect()
            im.handle_packet_error(None, error)
            self.assertEqual(stdout.getvalue().count("VariableBitSizeError: bad length"), 2)
            self.assertEqual(
                stdout.getvalue().count("INST_INT: Dropping packet due to VariableBitSizeError('bad length')"), 3
            )

    @staticmethod
    def _raised(error):
        try:
            raise error
        except Exception as e:
            return e

    def _logged_errors(self, im):
        errors = []
        im.logger.error = lambda msg, *args, **kwargs: errors.append(msg)
        im.disconnect = lambda *args, **kwargs: None
        return errors

    def test_does_not_log_a_backtrace_for_expected_connection_failures(self):
        im = InterfaceMicroservice("DEFAULT__INTERFACE__INST_INT")
        errors = self._logged_errors(im)
        for error in [ConnectionRefusedError(), TimeoutError(), OSError(errno.EHOSTUNREACH, "unreachable")]:
            errors.clear()
            im.handle_connection_failed("INST_INT", self._raised(error))
            self.assertEqual(len(errors), 1)
            self.assertIn("failed due to", errors[0])
        im.shutdown()

    def test_logs_an_unexpected_connection_failure_backtrace_only_once_per_message(self):
        im = InterfaceMicroservice("DEFAULT__INTERFACE__INST_INT")
        errors = self._logged_errors(im)
        im.handle_connection_failed("INST_INT", self._raised(ValueError("bad thing")))
        self.assertEqual(len(errors), 2)
        self.assertIn("Traceback", errors[1])
        errors.clear()
        im.handle_connection_failed("INST_INT", self._raised(ValueError("bad thing")))
        self.assertEqual(len(errors), 1)
        self.assertNotIn("Traceback", errors[0])
        im.shutdown()

    def test_does_not_log_a_backtrace_for_expected_lost_connections(self):
        im = InterfaceMicroservice("DEFAULT__INTERFACE__INST_INT")
        errors = self._logged_errors(im)
        for error in [ConnectionResetError(), ConnectionAbortedError(), OSError(errno.EBADF, "bad fd")]:
            im.handle_connection_lost(self._raised(error))
        self.assertEqual(errors, [])
        im.shutdown()

    # Matches the Ruby Errno lists which differ between the two phases
    def test_logs_a_backtrace_for_network_errors_not_expected_in_that_phase(self):
        im = InterfaceMicroservice("DEFAULT__INTERFACE__INST_INT")
        errors = self._logged_errors(im)
        for error in [BrokenPipeError(), ConnectionAbortedError()]:
            errors.clear()
            im.handle_connection_failed("INST_INT", self._raised(error))
            self.assertIn("Traceback", errors[-1])
        for error in [BrokenPipeError(), ConnectionRefusedError()]:
            errors.clear()
            im.handle_connection_lost(self._raised(error))
            self.assertIn("Traceback", errors[-1])
        im.shutdown()

    def test_logs_an_unexpected_lost_connection_backtrace_only_once_per_message(self):
        im = InterfaceMicroservice("DEFAULT__INTERFACE__INST_INT")
        errors = self._logged_errors(im)
        im.handle_connection_lost(self._raised(ValueError("bad thing")))
        self.assertEqual(len(errors), 1)
        self.assertIn("Traceback", errors[0])
        errors.clear()
        im.handle_connection_lost(self._raised(ValueError("bad thing")))
        self.assertEqual(errors, [])
        im.shutdown()

    def test_logs_a_backtrace_for_each_exception_type_raised_without_a_message(self):
        im = InterfaceMicroservice("DEFAULT__INTERFACE__INST_INT")
        errors = self._logged_errors(im)
        im.handle_connection_failed("INST_INT", self._raised(ValueError()))
        im.handle_connection_failed("INST_INT", self._raised(KeyError()))
        im.handle_connection_lost(self._raised(ValueError()))
        im.handle_connection_lost(self._raised(KeyError()))
        self.assertEqual(sum("Traceback" in msg for msg in errors), 4)
        im.shutdown()

    def test_logs_backtraces_again_only_after_a_user_requested_connect(self):
        im = InterfaceMicroservice("DEFAULT__INTERFACE__INST_INT")
        errors = self._logged_errors(im)

        def log_both():
            errors.clear()
            im.handle_connection_failed("INST_INT", self._raised(ValueError("bad thing")))
            im.handle_connection_lost(self._raised(ValueError("lost thing")))
            return sum("Traceback" in msg for msg in errors)

        self.assertEqual(log_both(), 2)
        self.assertEqual(log_both(), 0)  # Already seen

        # Connection Success does not clear them, otherwise an error on the first
        # read after every reconnect would log its backtrace every time
        im.connect()
        self.assertEqual(log_both(), 0)

        im.interface.state = "ATTEMPTING"
        im.attempting()  # A user requested connect clears them
        self.assertEqual(log_both(), 2)
        im.shutdown()

    def test_connect_handles_parameters(self):
        im = InterfaceMicroservice("DEFAULT__INTERFACE__INST_INT")
        all_interfaces = InterfaceStatusModel.all(scope="DEFAULT")
        self.assertEqual(all_interfaces["INST_INT"]["state"], "ATTEMPTING")
        im.interface.reconnect_delay = 0.1  # Override the reconnect delay to be quick
        self.assertEqual(im.interface.hostname, "default")
        self.assertEqual(im.interface.port, 12345)

        for stdout in capture_io():
            self.start_microservice(im)
            self.wait_for_output(stdout, TestInterfaceMicroservice.CONNECTING_MSG)
            self.wait_for_output(stdout, TestInterfaceMicroservice.CONN_SUCCESS_MSG)
            all_interfaces = self.wait_for_state("CONNECTED")
            self.assertEqual(all_interfaces["INST_INT"]["state"], "CONNECTED")
            self.assertEqual(im.interface.connect_count, 1)

        for stdout in capture_io():
            InterfaceTopic.connect_interface("INST_INT", "test-host", 54321, scope="DEFAULT")
            self.wait_for_output(stdout, "Connection Lost")
            self.wait_for_output(stdout, TestInterfaceMicroservice.CONNECTING_MSG)
            self.wait_for_output(stdout, TestInterfaceMicroservice.CONN_SUCCESS_MSG)
            all_interfaces = self.wait_for_state("CONNECTED")
            self.assertEqual(all_interfaces["INST_INT"]["state"], "CONNECTED")

            self.assertEqual(im.interface.port, 54321)

    def test_attempt_connection_keeps_the_original_interface_if_the_rebuild_fails(self):
        im = InterfaceMicroservice("DEFAULT__INTERFACE__INST_INT")
        self.addCleanup(im.shutdown)
        original = im.interface
        for stdout in capture_io():
            # MyInterface takes at most two parameters so this raises TypeError, not RuntimeError
            result = im.attempt_connection("host", 1, "extra")
            self.assertIn("Attempting connection", stdout.getvalue())
        self.assertIs(result, original)
        self.assertIs(im.interface, original)

    def test_attempt_connection_carries_over_the_stream_log_pair(self):
        im = InterfaceMicroservice("DEFAULT__INTERFACE__INST_INT")
        self.addCleanup(im.shutdown)
        stream_log_pair = Mock()
        im.interface.stream_log_pair = stream_log_pair
        im.attempt_connection("test-host", 54321)
        self.assertEqual(im.interface.port, 54321)
        self.assertIs(im.interface.stream_log_pair, stream_log_pair)
        model = InterfaceModel.get(name="INST_INT", scope="DEFAULT")
        self.assertEqual(model["config_params"][1:], ["test-host", 54321])

    def test_stop_cleans_up_even_if_the_interface_disconnect_raises(self):
        im = InterfaceMicroservice("DEFAULT__INTERFACE__INST_INT")
        stream_log_pair = Mock()
        stream_log_pair.shutdown.return_value = []
        im.interface.stream_log_pair = stream_log_pair
        self.assertIsNotNone(InterfaceStatusModel.get_model(name="INST_INT", scope="DEFAULT"))
        for stdout in capture_io():
            with patch.object(im.interface, "disconnect", side_effect=RuntimeError("test-error")):
                im.shutdown()
            self.assertIn("Disconnect failed during stop", stdout.getvalue())
        self.assertIsNone(InterfaceStatusModel.get_model(name="INST_INT", scope="DEFAULT"))
        stream_log_pair.shutdown.assert_called_once()

    def test_process_cmd_shutdown_directive_clears_the_topics(self):
        im = InterfaceMicroservice("DEFAULT__INTERFACE__INST_INT")
        self.addCleanup(im.shutdown)
        handler = InterfaceCmdHandlerThread(im.interface, im, db_shard=2, scope="DEFAULT")
        topic = "{DEFAULT__CMD}INTERFACE__INST_INT"
        msg_id = f"{int(time.time() * 1000)}-0"
        with patch.object(InterfaceTopic, "clear_topics") as clear_topics:
            result = handler.process_cmd(topic, msg_id, {b"shutdown": b"true"}, None)
        self.assertEqual(result, "SHUTDOWN")
        # Non-target topics (its own command topic, system events) are on the interface's db_shard
        clear_topics.assert_called_once_with(
            InterfaceTopic.topics(im.interface, scope="DEFAULT"), non_target_db_shard=2
        )

    def test_ignores_connect_interface_on_a_connected_interface(self):
        im = InterfaceMicroservice("DEFAULT__INTERFACE__INST_INT")
        im.interface.reconnect_delay = 0.1  # Override the reconnect delay to be quick

        for stdout in capture_io():
            self.start_microservice(im)
            all_interfaces = self.wait_for_state("CONNECTED")
            self.assertEqual(all_interfaces["INST_INT"]["state"], "CONNECTED")
            self.assertEqual(im.interface.connect_count, 1)

            InterfaceTopic.connect_interface("INST_INT", scope="DEFAULT")
            self.wait_for_output(stdout, "Connect ignored, already connected")
            time.sleep(0.1)
            # The existing connection is left alone
            self.assertNotIn("Connection Lost", stdout.getvalue())
            self.assertEqual(im.interface.disconnect_count, 0)
            self.assertEqual(im.interface.connect_count, 1)
            all_interfaces = InterfaceStatusModel.all(scope="DEFAULT")
            self.assertEqual(all_interfaces["INST_INT"]["state"], "CONNECTED")

    def test_connects_if_the_state_is_connected_but_the_interface_is_not(self):
        im = InterfaceMicroservice("DEFAULT__INTERFACE__INST_INT")
        self.addCleanup(im.shutdown)
        im.interface.state = "CONNECTED"
        im.interface._connected = False
        im.attempting()
        self.assertEqual(im.interface.state, "ATTEMPTING")

    def test_cleanly_disconnects_an_existing_connection_before_connecting(self):
        im = InterfaceMicroservice("DEFAULT__INTERFACE__INST_INT")
        self.addCleanup(im.shutdown)
        im.interface.state = "ATTEMPTING"
        im.interface._connected = True
        im.connect()
        # The old connection was closed rather than being abandoned
        self.assertEqual(im.interface.disconnect_count, 1)
        self.assertEqual(im.interface.state, "CONNECTED")

    def test_disconnects_even_if_the_interface_reports_it_is_not_connected(self):
        im = InterfaceMicroservice("DEFAULT__INTERFACE__INST_INT")
        self.addCleanup(im.shutdown)
        im.interface.state = "CONNECTED"
        im.interface._connected = False
        im.disconnect(False)
        self.assertEqual(im.interface.disconnect_count, 1)
        self.assertEqual(im.interface.state, "DISCONNECTED")

    # The no-op check in attempting() must not block the reconnect path in
    # disconnect() or a failed cleanup leaves the interface stuck in CONNECTED
    def test_still_reconnects_if_the_interface_disconnect_raises(self):
        im = InterfaceMicroservice("DEFAULT__INTERFACE__INST_INT")
        self.addCleanup(im.shutdown)
        im.interface.reconnect_delay = 0.01  # Override the reconnect delay to be quick
        im.interface.state = "CONNECTED"
        im.interface._connected = True

        for stdout in capture_io():
            with patch.object(im.interface, "disconnect", side_effect=RuntimeError("test-error")):
                im.disconnect()
            self.assertIn("Disconnect: INST_INT", stdout.getvalue())
            self.assertNotIn("Connect ignored, already connected", stdout.getvalue())
        self.assertEqual(im.interface.state, "ATTEMPTING")

    def test_still_reconnects_if_the_interface_disconnect_leaves_it_connected(self):
        im = InterfaceMicroservice("DEFAULT__INTERFACE__INST_INT")
        self.addCleanup(im.shutdown)
        im.interface.reconnect_delay = 0.01  # Override the reconnect delay to be quick
        im.interface.state = "CONNECTED"
        im.interface._connected = True

        for stdout in capture_io():
            # Disconnect does nothing so connected() still reports True afterwards
            with patch.object(im.interface, "disconnect") as mock_disconnect:
                im.disconnect()
                mock_disconnect.assert_called_once()
            self.assertNotIn("Connect ignored, already connected", stdout.getvalue())
        self.assertTrue(im.interface.connected())
        self.assertEqual(im.interface.state, "ATTEMPTING")

    # def test_handles_exceptions_in_monitor_thread(self):
    #     im = InterfaceMicroservice("DEFAULT__INTERFACE__INST_INT")
    #     all_interfaces = InterfaceStatusModel.all(scope="DEFAULT")
    #     self.assertEqual(all_interfaces["INST_INT"]["state"], "ATTEMPTING")
    #     im.interface.reconnect_delay = 0.1  # Override the reconnect delay to be quick

    #     # for stdout in capture_io():
    #     thread = threading.Thread(target=im.run)
    #     thread.start()
    #     time.sleep(0.1)
    #     # self.assertIn(["RuntimeError"], stdout.getvalue())

    #     time.sleep(1.1)  # Give it time but it shouldn't connect
    #     all_interfaces = InterfaceStatusModel.all(scope="DEFAULT")
    #     self.assertIn(all_interfaces["INST_INT"]["state"], ["DISCONNECTED", "ATTEMPTING"])
    #     im.shutdown()

    def test_handles_a_clean_disconnect(self):
        InterfaceMicroservice.DISCONNECT_WAIT_TIME = 0.01
        im = InterfaceMicroservice("DEFAULT__INTERFACE__INST_INT")
        all_interfaces = InterfaceStatusModel.all(scope="DEFAULT")
        self.assertEqual(all_interfaces["INST_INT"]["state"], "ATTEMPTING")
        im.interface.reconnect_delay = 0.1  # Override the reconnect delay to be quick

        for stdout in capture_io():
            self.start_microservice(im)
            all_interfaces = self.wait_for_state("CONNECTED")
            self.assertEqual(all_interfaces["INST_INT"]["state"], "CONNECTED")
            self.wait_for_output(stdout, TestInterfaceMicroservice.CONNECTING_MSG)
            self.wait_for_output(stdout, TestInterfaceMicroservice.CONN_SUCCESS_MSG)

            InterfaceTopic.disconnect_interface("INST_INT")
            all_interfaces = self.wait_for_state("DISCONNECTED")  # Allow disconnect
            self.assertEqual(all_interfaces["INST_INT"]["state"], "DISCONNECTED")
            self.wait_for_output(stdout, "Disconnect requested")
            self.wait_for_output(stdout, "Connection Lost")

            # Wait and verify still DISCONNECTED and not ATTEMPTING
            time.sleep(0.1)
            all_interfaces = InterfaceStatusModel.all(scope="DEFAULT")
            self.assertEqual(all_interfaces["INST_INT"]["state"], "DISCONNECTED")
            self.assertEqual(im.interface.disconnect_count, 1)

    # TODO: Not sure why this doesn't work ... the disconnect command never gets processed
    # def test_handles_a_interface_that_doesnt_allow_reads(self):
    #     im = InterfaceMicroservice("DEFAULT__INTERFACE__INST_INT")
    #     all_interfaces = InterfaceStatusModel.all(scope="DEFAULT")
    #     self.assertEqual(all_interfaces["INST_INT"]["state"], "ATTEMPTING")
    #     im.interface.read_allowed = False

    #     for stdout in capture_io():
    #         # Shouldn't cause error because read_interface shouldn't be called
    #         MyInterface.read_interface_raise = True
    #         thread = threading.Thread(target=im.run)
    #         thread.start()
    #         time.sleep(1.1)
    #         all_interfaces = InterfaceStatusModel.all(scope="DEFAULT")
    #         self.assertEqual(all_interfaces["INST_INT"]["state"], "CONNECTED")
    #         self.assertIn(TestInterfaceMicroservice.CONNECTING_MSG, stdout.getvalue())
    #         self.assertIn(TestInterfaceMicroservice.CONN_SUCCESS_MSG, stdout.getvalue())
    #         self.assertIn("Starting connection maintenance", stdout.getvalue())

    #         print("SEND disconnect_interface")
    #         InterfaceTopic.disconnect_interface("INST_INT")
    #         time.sleep(
    #             2.01
    #         )  # Allow disconnect and wait for self.interface_thread_sleeper.sleep(1)
    #         all_interfaces = InterfaceStatusModel.all(scope="DEFAULT")
    #         self.assertEqual(all_interfaces["INST_INT"]["state"], "DISCONNECTED")
    #         self.assertIn("Disconnect requested", stdout.getvalue())
    #         self.assertIn("Connection Lost", stdout.getvalue())

    #         # Wait and verify still DISCONNECTED and not ATTEMPTING
    #         time.sleep(0.5)
    #         all_interfaces = InterfaceStatusModel.all(scope="DEFAULT")
    #         self.assertEqual(all_interfaces["INST_INT"]["state"], "DISCONNECTED")
    #         self.assertEqual(im.interface.disconnect_count, 1)
    #         im.shutdown()

    def test_supports_inject_tlm(self):
        im = InterfaceMicroservice("DEFAULT__INTERFACE__INST_INT")
        all_interfaces = InterfaceStatusModel.all(scope="DEFAULT")
        self.assertEqual(all_interfaces["INST_INT"]["state"], "ATTEMPTING")

        self.start_microservice(im)
        all_interfaces = self.wait_for_state("CONNECTED")
        self.assertEqual(all_interfaces["INST_INT"]["state"], "CONNECTED")

        Topic.update_topic_offsets(["DEFAULT__TELEMETRY__{INST}__HEALTH_STATUS"])
        InterfaceTopic.inject_tlm(
            "INST_INT",
            "INST",
            "HEALTH_STATUS",
            {"TEMP1": 10},
            type="RAW",
            scope="DEFAULT",
        )
        time.sleep(0.1)
        for _, _, msg_hash, _ in Topic.read_topics(["DEFAULT__TELEMETRY__{INST}__HEALTH_STATUS"]):
            packet = System.telemetry.packet("INST", "HEALTH_STATUS")
            packet.stored = ConfigParser.handle_true_false(msg_hash[b"stored"].decode())
            packet.received_time = from_nsec_from_epoch(int(msg_hash[b"received_time"].decode()))
            packet.received_count = int(msg_hash[b"received_count"].decode())
            packet.buffer = msg_hash[b"buffer"]
            self.assertEqual(packet.read("TEMP1", "RAW"), 10)

    def test_supports_interface_cmd(self):
        im = InterfaceMicroservice("DEFAULT__INTERFACE__INST_INT")
        all_interfaces = InterfaceStatusModel.all(scope="DEFAULT")
        self.assertEqual(all_interfaces["INST_INT"]["state"], "ATTEMPTING")

        self.start_microservice(im)
        all_interfaces = self.wait_for_state("CONNECTED")
        self.assertEqual(all_interfaces["INST_INT"]["state"], "CONNECTED")

        InterfaceTopic.interface_cmd("INST_INT", "DO_THE_THING", "PARAM1", 2, scope="DEFAULT")
        time.sleep(0.1)
        self.assertEqual("DO_THE_THING", im.interface.interface_cmd_name)
        self.assertEqual(("PARAM1", 2), im.interface.interface_cmd_args)

    def test_supports_protocol_cmd(self):
        im = InterfaceMicroservice("DEFAULT__INTERFACE__INST_INT")
        all_interfaces = InterfaceStatusModel.all(scope="DEFAULT")
        self.assertEqual(all_interfaces["INST_INT"]["state"], "ATTEMPTING")

        self.start_microservice(im)
        all_interfaces = self.wait_for_state("CONNECTED")
        self.assertEqual(all_interfaces["INST_INT"]["state"], "CONNECTED")

        InterfaceTopic.protocol_cmd(
            "INST_INT",
            "DO_THE_OTHER_THING",
            "PARAM2",
            3,
            read_write="READ",
            index=3,
            scope="DEFAULT",
        )
        time.sleep(0.1)
        self.assertEqual("DO_THE_OTHER_THING", im.interface.protocol_cmd_name)
        self.assertEqual(("PARAM2", 3), im.interface.protocol_cmd_args)
        self.assertEqual("READ", im.interface.protocol_read_write)
        self.assertEqual(3, im.interface.protocol_index)

    def test_supports_update_interval_option_to_enable_queued_writes(self):
        # Update the model to use UPDATE_INTERVAL option
        model = InterfaceModel(
            name="INST_INT",
            scope="DEFAULT",
            target_names=["INST"],
            cmd_target_names=["INST"],
            tlm_target_names=["INST"],
            config_params=["test_interface.py"],
            options=[["UPDATE_INTERVAL", "0.2"]],
        )
        model.update()

        # Reset the store update intervals to 0 to verify they get set
        StoreQueued.instance().set_update_interval(0)
        EphemeralStoreQueued.instance().set_update_interval(0)

        im = InterfaceMicroservice("DEFAULT__INTERFACE__INST_INT")
        self.addCleanup(im.shutdown)
        self.assertEqual(im.queued, True)
        self.assertEqual(StoreQueued.instance().update_interval, 0.2)
        self.assertEqual(EphemeralStoreQueued.instance().update_interval, 0.2)

        im.shutdown()
        time.sleep(0.1)  # Allow threads to exit

    # Test for GitHub issue #2855:
    # Stale tlmcnt Redis keys cause interface disconnect loops.
    # When a plugin is upgraded and a packet is removed, the old TELEMETRYCNTS
    # Redis key remains. On the next sync the interface calls
    # System.telemetry.packet() for every key in the hash — including the stale
    # one — which raises RuntimeError, propagates through handle_packet() →
    # handle_connection_lost() → disconnect(), and triggers a reconnect loop.
    # Test for GitHub issue #2855:
    # Stale tlmcnt Redis keys cause interface disconnect loops.
    # When a plugin is upgraded and a packet is removed, the old TELEMETRYCNTS
    # Redis key remains. On the next sync the interface calls
    # System.telemetry.packet() for every key in the hash — including the stale
    # one — which raises RuntimeError, propagates through handle_packet() →
    # handle_connection_lost() → disconnect(), and triggers a reconnect loop.
    def test_stale_tlmcnt_redis_key_does_not_disconnect_interface(self):
        im = InterfaceMicroservice("DEFAULT__INTERFACE__INST_INT")
        im.interface.reconnect_delay = 0.1

        # Inject the stale key AFTER init so init_tlm_packet_counts succeeds.
        # This simulates a plugin upgrade mid-operation where a packet is removed
        # but its TELEMETRYCNTS Redis key is left behind.
        Store.hset("DEFAULT__TELEMETRYCNTS__{INST}", "OLD_PACKET", 5)

        # Reset sync state so the full pipeline sync fires on the first packet
        TargetModel.sync_packet_count_data = {}
        TargetModel.sync_packet_count_time = None
        TargetModel.stale_packet_keys_warned = set()

        for stdout in capture_io():
            thread = threading.Thread(target=im.run)
            thread.start()
            # Cleanups run LIFO: shutdown signals stop, then join waits.
            self.addCleanup(thread.join, 5)
            self.addCleanup(im.shutdown)
            time.sleep(0.2)  # Allow connect + at least one packet + sync cycle

            # The interface should remain CONNECTED after encountering the stale key
            # and must not have triggered a disconnect at any point.
            # With the bug, RuntimeError raised by System.telemetry.packet("INST", "OLD_PACKET")
            # propagates through handle_packet() → handle_connection_lost() → disconnect(),
            # causing the disconnect_count to increment and the interface to cycle.
            self.assertEqual(im.interface.disconnect_count, 0)
            all_interfaces = InterfaceStatusModel.all(scope="DEFAULT")
            self.assertEqual(all_interfaces["INST_INT"]["state"], "CONNECTED")
            self.assertNotIn("Connection Lost", stdout.getvalue())
            self.assertIn("Stale tlmcnt Redis key detected for unknown packet INST OLD_PACKET", stdout.getvalue())

    def test_process_cmd_with_all_fields_and_missing_optional_fields(self):
        """Test process_cmd succeeds with full msg_hash and with only required fields.
        Also verifies queue_username (the original author, shown as "Queued By")
        is carried through to the command extra."""
        im = InterfaceMicroservice("DEFAULT__INTERFACE__INST_INT")
        thread = threading.Thread(target=im.run)
        thread.start()
        # Cleanups run LIFO: shutdown signals stop, then join waits.
        self.addCleanup(thread.join, 5)
        self.addCleanup(im.shutdown)
        time.sleep(0.1)

        handler = im.handler_thread
        topic = "{DEFAULT__CMD}TARGET__INST"
        msg_id = f"{int(time.time() * 1000)}-0"

        # Full msg_hash with all fields present
        full_msg_hash = {
            b"target_name": b"INST",
            b"cmd_name": b"ABORT",
            b"cmd_params": json.dumps({}).encode(),
            b"range_check": b"TRUE",
            b"raw": b"FALSE",
            b"hazardous_check": b"TRUE",
            b"cmd_string": b"cmd('INST ABORT')",
            b"username": b"test_user",
            b"extra": json.dumps(
                {
                    "flow_uuid": "1234-5678",
                    "username": "untrusted",
                    "queue_username": "untrusted",
                    "approver": "untrusted",
                    "cmd_success": False,
                    "cmd_reason": "untrusted",
                    "data": b"\xff",
                },
                cls=JsonEncoder,
            ).encode(),
            b"queue_username": b"DEFAULT__MULTI__INST",
            b"validate": b"TRUE",
            b"manual": b"FALSE",
            b"log_message": b"TRUE",
        }
        with patch("openc3.microservices.interface_microservice.CommandDecomTopic.write_packet") as mock_write:
            result = handler.process_cmd(topic, msg_id, full_msg_hash, None)
        self.assertEqual(result, "SUCCESS")
        # queue_username must be copied into the command extra so Command History
        # can show "Queued By" for queued commands
        command = mock_write.call_args[0][0]
        self.assertEqual(command.extra["username"], "test_user")
        self.assertEqual(command.extra.get("queue_username"), "DEFAULT__MULTI__INST")
        # Caller metadata is kept under its own key, so caller values can't
        # replace the COSMOS audit fields
        self.assertNotIn("flow_uuid", command.extra)
        self.assertNotIn("approver", command.extra)
        self.assertNotIn("cmd_success", command.extra)
        self.assertNotIn("cmd_reason", command.extra)
        metadata = command.extra["metadata"]
        self.assertEqual(metadata["flow_uuid"], "1234-5678")
        self.assertEqual(metadata["username"], "untrusted")
        self.assertEqual(metadata["approver"], "untrusted")
        self.assertEqual(metadata["data"], b"\xff")

        # Minimal msg_hash — only required fields; optional fields use .get() defaults
        minimal_msg_hash = {
            b"target_name": b"INST",
            b"cmd_name": b"ABORT",
            b"cmd_params": json.dumps({}).encode(),
        }
        result = handler.process_cmd(topic, msg_id, minimal_msg_hash, None)
        self.assertEqual(result, "SUCCESS")

        # Missing target_name or cmd_name is acked with an error rather than raising
        cmd_params = json.dumps({}).encode()
        result = handler.process_cmd(topic, msg_id, {b"cmd_name": b"ABORT", b"cmd_params": cmd_params}, None)
        self.assertIsInstance(result, str)
        self.assertNotEqual(result, "SUCCESS")
        result = handler.process_cmd(topic, msg_id, {b"target_name": b"INST", b"cmd_params": cmd_params}, None)
        self.assertIsInstance(result, str)
        self.assertNotEqual(result, "SUCCESS")

        # Disabled target returns None (no ack)
        handler.interface.cmd_target_enabled["INST"] = False
        result = handler.process_cmd(topic, msg_id, full_msg_hash, None)
        self.assertIsNone(result)

    def test_process_cmd_decodes_ruby_encoded_special_floats_in_extra(self):
        """A command queued from Ruby (or released by the Ruby queue microservice) has
        its extra encoded by Ruby's Float#as_json, which writes non-finite floats as
        {"json_class": "Float", "raw": "NaN"|"Infinity"|"-Infinity"}. Those must arrive
        at a Python interface as floats, not as dicts."""
        im = InterfaceMicroservice("DEFAULT__INTERFACE__INST_INT")
        thread = threading.Thread(target=im.run)
        thread.start()
        self.addCleanup(thread.join, 5)
        self.addCleanup(im.shutdown)
        all_interfaces = self.wait_for_state("CONNECTED")
        self.assertEqual(all_interfaces["INST_INT"]["state"], "CONNECTED")

        handler = im.handler_thread
        # Byte for byte what Ruby's JSON.generate(extra.as_json, allow_nan: true) emits
        ruby_extra = (
            b'{"nan":{"json_class":"Float","raw":"NaN"},'
            b'"inf":{"json_class":"Float","raw":"Infinity"},'
            b'"ninf":{"json_class":"Float","raw":"-Infinity"},'
            b'"normal":1.5}'
        )
        msg_hash = {
            b"target_name": b"INST",
            b"cmd_name": b"ABORT",
            b"cmd_params": json.dumps({}).encode(),
            b"cmd_string": b"cmd('INST ABORT')",
            b"username": b"test_user",
            b"extra": ruby_extra,
        }
        with patch("openc3.microservices.interface_microservice.CommandDecomTopic.write_packet") as mock_write:
            result = handler.process_cmd("{DEFAULT__CMD}TARGET__INST", "1-0", msg_hash, None)
        self.assertEqual(result, "SUCCESS")

        command = mock_write.call_args[0][0]
        self.assertTrue(math.isnan(command.extra["metadata"]["nan"]))
        self.assertEqual(command.extra["metadata"]["inf"], float("inf"))
        self.assertEqual(command.extra["metadata"]["ninf"], float("-inf"))
        self.assertEqual(command.extra["metadata"]["normal"], 1.5)

    def test_process_cmd_keeps_caller_metadata_separate_from_accessor_extra(self):
        """Accessors write into packet.extra while build_cmd sets the command
        parameters. HttpAccessor puts HTTP_PATH / HTTP_METHOD / HTTP_HEADERS /
        HTTP_QUERIES there and HttpClientInterface builds the outgoing request from
        them, so caller metadata must not be able to set or change these."""
        im = InterfaceMicroservice("DEFAULT__INTERFACE__INST_INT")
        thread = threading.Thread(target=im.run)
        thread.start()
        self.addCleanup(thread.join, 5)
        self.addCleanup(im.shutdown)
        all_interfaces = self.wait_for_state("CONNECTED")
        self.assertEqual(all_interfaces["INST_INT"]["state"], "CONNECTED")

        handler = im.handler_thread
        original_build_cmd = System.commands.build_cmd
        caller_extra = {
            "HTTP_PATH": "/supplied",
            "HTTP_METHOD": "delete",
            "HTTP_HEADERS": {"authorization": "supplied"},
            "flow_uuid": "1234-5678",
        }

        def build_cmd_with_accessor_extra(*args, **kwargs):
            command = original_build_cmd(*args, **kwargs)
            command.extra = {"HTTP_PATH": "/defined", "HTTP_METHOD": "get"}
            return command

        msg_hash = {
            b"target_name": b"INST",
            b"cmd_name": b"ABORT",
            b"cmd_params": json.dumps({}).encode(),
            b"cmd_string": b"cmd('INST ABORT')",
            b"username": b"test_user",
            b"extra": json.dumps(caller_extra).encode(),
        }
        with (
            patch.object(System.commands, "build_cmd", side_effect=build_cmd_with_accessor_extra),
            patch("openc3.microservices.interface_microservice.CommandDecomTopic.write_packet") as mock_write,
        ):
            result = handler.process_cmd("{DEFAULT__CMD}TARGET__INST", "1-0", msg_hash, None)
        self.assertEqual(result, "SUCCESS")

        command = mock_write.call_args[0][0]
        self.assertEqual(command.extra["HTTP_PATH"], "/defined")
        self.assertEqual(command.extra["HTTP_METHOD"], "get")
        self.assertNotIn("HTTP_HEADERS", command.extra)
        self.assertNotIn("flow_uuid", command.extra)
        self.assertEqual(command.extra["metadata"], caller_extra)

    def test_process_cmd_rejects_malformed_connect_params(self):
        im = InterfaceMicroservice("DEFAULT__INTERFACE__INST_INT")
        self.addCleanup(im.shutdown)
        handler = im.handler_thread
        handler.tlm = Mock()
        handler.tlm.attempting.return_value = handler.interface
        topic = "{DEFAULT__CMD}INTERFACE__INST_INT"
        msg_id = f"{int(time.time() * 1000)}-0"
        result = handler.process_cmd(topic, msg_id, {b"connect": b"true", b"params": b"{not json"}, None)
        self.assertIn("Expecting", result)
        handler.tlm.attempting.assert_not_called()
        result = handler.process_cmd(topic, msg_id, {b"connect": b"true", b"params": b"\xff\xfe\xfa"}, None)
        self.assertIn("can't decode", result)
        handler.tlm.attempting.assert_not_called()
        result = handler.process_cmd(topic, msg_id, {b"connect": b"true", b"params": b'["host", 1]'}, None)
        self.assertEqual(result, "SUCCESS")
        handler.tlm.attempting.assert_called_once_with("host", 1)
        result = handler.process_cmd(topic, msg_id, {b"connect": b"true", b"params": b"null"}, None)
        self.assertEqual(result, "SUCCESS")
        handler.tlm.attempting.assert_called_with()

    def test_process_cmd_acks_success_for_write_stop_but_rejects_disconnect(self):
        im = InterfaceMicroservice("DEFAULT__INTERFACE__INST_INT")
        thread = threading.Thread(target=im.run)
        thread.start()
        self.addCleanup(thread.join, 5)
        self.addCleanup(im.shutdown)
        time.sleep(0.1)

        class ResultProtocol(Protocol):
            result = None

            def write_packet(self, packet):
                return ResultProtocol.result

        im.interface.write_protocols.append(ResultProtocol())
        handler = im.handler_thread
        topic = "{DEFAULT__CMD}TARGET__INST"
        msg_id = f"{int(time.time() * 1000)}-0"
        msg_hash = {b"target_name": b"INST", b"cmd_name": b"ABORT", b"cmd_params": json.dumps({}).encode()}

        with (
            patch("openc3.microservices.interface_microservice.CommandTopic.write_packet") as cmd_write,
            patch("openc3.microservices.interface_microservice.CommandDecomTopic.write_packet"),
        ):
            # STOP means the protocol handled the command, so it is acked and published
            ResultProtocol.result = "STOP"
            self.assertEqual(handler.process_cmd(topic, msg_id, msg_hash, None), "SUCCESS")
            self.assertEqual(cmd_write.call_count, 1)

            # DISCONNECT means nothing was written, so the command is rejected and not published
            ResultProtocol.result = "DISCONNECT"
            result = handler.process_cmd(topic, msg_id, msg_hash, None)
            self.assertIn("write_packet requested disconnect", result)
            self.assertEqual(cmd_write.call_count, 1)

    def test_process_cmd_supports_interface_directives(self):
        """Directive messages on the CMD}INTERFACE topic: interface_details and
        target_control (enable/disable and the error path)."""
        im = InterfaceMicroservice("DEFAULT__INTERFACE__INST_INT")
        self.addCleanup(im.shutdown)
        handler = im.handler_thread
        topic = "{DEFAULT__CMD}INTERFACE__INST_INT"
        msg_id = f"{int(time.time() * 1000)}-0"

        # interface_details returns the interface details as JSON
        result = handler.process_cmd(topic, msg_id, {b"interface_details": b"1"}, None)
        self.assertEqual(json.loads(result)["name"], "INST_INT")

        # target_control disable turns off both cmd and tlm for the target
        disable = json.dumps(
            {"target_name": "INST", "cmd_only": False, "tlm_only": False, "action": "disable"}
        ).encode()
        self.assertEqual(handler.process_cmd(topic, msg_id, {b"target_control": disable}, None), "SUCCESS")
        self.assertFalse(im.interface.cmd_target_enabled["INST"])
        self.assertFalse(im.interface.tlm_target_enabled["INST"])

        # target_control enable turns them back on
        enable = json.dumps({"target_name": "INST", "cmd_only": False, "tlm_only": False, "action": "enable"}).encode()
        self.assertEqual(handler.process_cmd(topic, msg_id, {b"target_control": enable}, None), "SUCCESS")
        self.assertTrue(im.interface.cmd_target_enabled["INST"])
        self.assertTrue(im.interface.tlm_target_enabled["INST"])

        # target_control with invalid JSON returns the error message (not SUCCESS)
        result = handler.process_cmd(topic, msg_id, {b"target_control": b"not json"}, None)
        self.assertNotEqual(result, "SUCCESS")

        # A raw write while not connected reports that
        result = handler.process_cmd(topic, msg_id, {b"raw": b"\x00\x01"}, None)
        self.assertEqual(result, "Interface not connected: INST_INT")

        # interface_cmd / protocol_cmd / inject_tlm error paths return the error
        self.assertNotEqual(handler.process_cmd(topic, msg_id, {b"interface_cmd": b"{}"}, None), "SUCCESS")
        self.assertNotEqual(handler.process_cmd(topic, msg_id, {b"protocol_cmd": b"{}"}, None), "SUCCESS")
        self.assertNotEqual(handler.process_cmd(topic, msg_id, {b"inject_tlm": b"not valid"}, None), "SUCCESS")

    def test_process_cmd_interface_details_error_does_not_kill_the_thread(self):
        """A custom interface whose details() raises must not take down the microservice.
        The error is returned as the ack so the caller sees it instead of timing out."""
        im = InterfaceMicroservice("DEFAULT__INTERFACE__INST_INT")
        self.addCleanup(im.shutdown)
        handler = im.handler_thread
        topic = "{DEFAULT__CMD}INTERFACE__INST_INT"
        msg_id = f"{int(time.time() * 1000)}-0"

        # A common mistake in a custom interface is shadowing the num_clients method
        # with an attribute, which makes as_json raise TypeError
        im.interface.num_clients = 0
        result = handler.process_cmd(topic, msg_id, {b"interface_details": b"1"}, None)
        self.assertIn("not callable", result)

        # A details() that returns something JSON cannot encode is also reported
        del im.interface.num_clients  # restore the class method
        im.interface.options["BAD"] = object()
        result = handler.process_cmd(topic, msg_id, {b"interface_details": b"1"}, None)
        self.assertIn("not JSON serializable", result)

        # The handler still works for other directives afterwards
        del im.interface.options["BAD"]
        result = handler.process_cmd(topic, msg_id, {b"interface_details": b"1"}, None)
        self.assertEqual(json.loads(result)["name"], "INST_INT")

    def test_process_cmd_connected_interface_directives(self):
        """Raw write and stream logging directives against a connected interface."""
        im = InterfaceMicroservice("DEFAULT__INTERFACE__INST_INT")
        thread = threading.Thread(target=im.run)
        thread.start()
        self.addCleanup(thread.join, 5)
        self.addCleanup(im.shutdown)
        time.sleep(0.1)

        handler = im.handler_thread
        topic = "{DEFAULT__CMD}INTERFACE__INST_INT"
        msg_id = f"{int(time.time() * 1000)}-0"

        # Raw write to a connected interface results in an UNKNOWN packet
        self.assertEqual(handler.process_cmd(topic, msg_id, {b"raw": b"\x00\x01\x02\x03"}, None), "SUCCESS")

        # Enable then disable stream logging
        self.assertEqual(handler.process_cmd(topic, msg_id, {b"log_stream": b"true"}, None), "SUCCESS")
        self.assertEqual(handler.process_cmd(topic, msg_id, {b"log_stream": b"false"}, None), "SUCCESS")

    def test_process_cmd_command_error_and_hazardous_branches(self):
        """Hazardous check, invalid command, and not-connected branches — none
        of which require the interface to be connected."""
        im = InterfaceMicroservice("DEFAULT__INTERFACE__INST_INT")
        self.addCleanup(im.shutdown)
        handler = im.handler_thread
        topic = "{DEFAULT__CMD}TARGET__INST"
        msg_id = f"{int(time.time() * 1000)}-0"

        # CLEAR is HAZARDOUS: with hazardous_check enabled it returns a HazardousError
        result = handler.process_cmd(
            topic,
            msg_id,
            {
                b"target_name": b"INST",
                b"cmd_name": b"CLEAR",
                b"cmd_params": json.dumps({}).encode(),
                b"hazardous_check": b"TRUE",
                b"cmd_string": b"cmd('INST CLEAR')",
            },
            None,
        )
        self.assertTrue(result.startswith("HazardousError"))

        # Neither cmd_params nor cmd_buffer present raises "Invalid command received"
        result = handler.process_cmd(topic, msg_id, {b"target_name": b"INST", b"cmd_name": b"ABORT"}, None)
        self.assertIn("Invalid command received", result)

        # A valid command while the interface is not connected reports that
        result = handler.process_cmd(
            topic,
            msg_id,
            {
                b"target_name": b"INST",
                b"cmd_name": b"ABORT",
                b"cmd_params": json.dumps({}).encode(),
                b"hazardous_check": b"FALSE",
            },
            None,
        )
        self.assertEqual(result, "Interface not connected: INST_INT")

    def test_process_cmd_acks_malformed_json(self):
        """Malformed JSON in a directive or cmd_params is acked with an error
        instead of killing the command handler thread."""
        im = InterfaceMicroservice("DEFAULT__INTERFACE__INST_INT")
        self.addCleanup(im.shutdown)
        handler = im.handler_thread
        msg_id = f"{int(time.time() * 1000)}-0"

        for directive in [b"interface_cmd", b"protocol_cmd"]:
            result = handler.process_cmd("{DEFAULT__CMD}INTERFACE__INST_INT", msg_id, {directive: b"{not json"}, None)
            self.assertIsInstance(result, str)
            self.assertNotEqual(result, "SUCCESS")

        result = handler.process_cmd(
            "{DEFAULT__CMD}TARGET__INST",
            msg_id,
            {b"target_name": b"INST", b"cmd_name": b"ABORT", b"cmd_params": b"{not json"},
            None,
        )
        self.assertIn("Invalid cmd_params", result)

    def test_process_cmd_acks_released_critical_cmd_for_disabled_target(self):
        """A released critical command was already acked as pending, so a target
        disabled in the meantime must produce an error ack, not silence."""
        im = InterfaceMicroservice("DEFAULT__INTERFACE__INST_INT")
        self.addCleanup(im.shutdown)
        handler = im.handler_thread
        msg_id = f"{int(time.time() * 1000)}-0"

        critical_model = Mock()
        critical_model.approver = "approver"
        critical_model.claim_release.return_value = True
        critical_model.cmd_hash = {
            b"target_name": b"INST",
            b"cmd_name": b"ABORT",
            b"cmd_params": json.dumps({}).encode(),
            b"cmd_string": b"cmd('INST ABORT')",
        }
        handler.interface.cmd_target_enabled["INST"] = False
        with patch("openc3.microservices.interface_microservice.CriticalCmdModel", create=True) as model_class:
            model_class.get_model.return_value = critical_model
            result = handler.process_cmd(
                "{DEFAULT__CMD}INTERFACE__INST_INT", msg_id, {b"release_critical": b"abc-123"}, None
            )
        self.assertEqual(result, "Target INST is disabled")
        critical_model.claim_release.assert_called_once()

    def test_process_cmd_claims_released_critical_cmd_before_sending(self):
        """CLEAR is hazardous, which a released critical command skips"""
        im = InterfaceMicroservice("DEFAULT__INTERFACE__INST_INT")
        self.addCleanup(im.shutdown)
        handler = im.handler_thread
        msg_id = f"{int(time.time() * 1000)}-0"
        handler.interface.connected = Mock(return_value=True)
        calls = []

        def write(command):
            calls.append("write")
            self.assertEqual(command.packet_name, "CLEAR")
            self.assertEqual(command.extra["approver"], "approver")

        handler.interface.write = Mock(side_effect=write)
        critical_model = Mock()
        critical_model.approver = "approver"
        critical_model.claim_release.side_effect = lambda: calls.append("claim") or True
        critical_model.cmd_hash = {
            b"target_name": b"INST",
            b"cmd_name": b"CLEAR",
            b"cmd_params": json.dumps({}).encode(),
            b"cmd_string": b"cmd('INST CLEAR')",
        }
        with (
            patch("openc3.microservices.interface_microservice.CriticalCmdModel", create=True) as model_class,
            patch(
                "openc3.microservices.interface_microservice.TargetModel.increment_command_count", return_value=1
            ) as increment,
        ):
            model_class.get_model.return_value = critical_model
            result = handler.process_cmd(
                "{DEFAULT__CMD}INTERFACE__INST_INT", msg_id, {b"release_critical": b"abc-123"}, None
            )
        self.assertEqual(result, "SUCCESS")
        self.assertEqual(calls, ["claim", "write"])
        # Counted once on release. It wasn't counted while held for approval.
        increment.assert_called_once_with("INST", "CLEAR", 1, scope="DEFAULT")

    def test_process_cmd_does_not_count_held_or_hazardous_cmds(self):
        """A command held for critical approval or returned for hazardous
        confirmation isn't sent so it isn't counted"""
        im = InterfaceMicroservice("DEFAULT__INTERFACE__INST_INT")
        self.addCleanup(im.shutdown)
        handler = im.handler_thread
        msg_id = f"{int(time.time() * 1000)}-0"
        handler.interface.connected = Mock(return_value=True)
        handler.interface.write = Mock()

        def clear(hazardous_check):
            return {
                b"target_name": b"INST",
                b"cmd_name": b"CLEAR",
                b"cmd_params": json.dumps({}).encode(),
                b"cmd_string": b"cmd('INST CLEAR')",
                b"hazardous_check": hazardous_check,
            }

        with (
            patch("openc3.microservices.interface_microservice.CriticalCmdModel", create=True) as model_class,
            patch("openc3.microservices.interface_microservice.TargetModel.increment_command_count") as increment,
        ):
            model_class.return_value.name = "abc-123"
            result = handler.process_cmd("{DEFAULT__CMD}TARGET__INST", msg_id, clear(b"TRUE"), None)
            self.assertTrue(result.startswith("HazardousError"))

            handler.critical_commanding = "NORMAL"
            result = handler.process_cmd("{DEFAULT__CMD}TARGET__INST", msg_id, clear(b"FALSE"), None)
            self.assertEqual(result, "CriticalCmdError\nabc-123")
        increment.assert_not_called()
        handler.interface.write.assert_not_called()

    def test_process_cmd_holds_manual_cmd_with_hazardous_modes(self):
        """Command Sender treats any command as hazardous when range checks are
        ignored or parameter conversions are disabled, so a manual command sent
        that way must also get critical approval. Scripts aren't held.
        ABORT isn't hazardous itself."""
        im = InterfaceMicroservice("DEFAULT__INTERFACE__INST_INT")
        self.addCleanup(im.shutdown)
        handler = im.handler_thread
        assert isinstance(handler, InterfaceCmdHandlerThread)
        handler.critical_commanding = "NORMAL"
        msg_id = f"{int(time.time() * 1000)}-0"
        write = Mock()
        handler.interface.connected = Mock(return_value=True)
        handler.interface.write = write

        def abort(manual, key, value):
            return {
                b"target_name": b"INST",
                b"cmd_name": b"ABORT",
                b"cmd_params": json.dumps({}).encode(),
                b"cmd_string": b"cmd('INST ABORT')",
                b"hazardous_check": b"FALSE" if manual == b"TRUE" else b"TRUE",
                b"manual": manual,
                key: value,
            }

        for key, value in [(b"range_check", b"FALSE"), (b"raw", b"TRUE")]:
            with (
                self.subTest(key=key),
                patch("openc3.microservices.interface_microservice.CriticalCmdModel", create=True) as model_class,
            ):
                model_class.return_value.name = "abc-123"
                result = handler.process_cmd("{DEFAULT__CMD}TARGET__INST", msg_id, abort(b"TRUE", key, value), None)
                self.assertEqual(result, "CriticalCmdError\nabc-123")
                self.assertEqual(model_class.call_args.kwargs["cmd_type"], "HAZARDOUS")
                write.assert_not_called()

                result = handler.process_cmd("{DEFAULT__CMD}TARGET__INST", msg_id, abort(b"FALSE", key, value), None)
                self.assertEqual(result, "SUCCESS")
                model_class.assert_called_once()
                write.assert_called_once()
                write.reset_mock()

    def test_process_cmd_does_not_send_unclaimed_critical_cmd(self):
        """A duplicate release message, or one whose approval was undone, can't claim
        the release so the command isn't sent again."""
        im = InterfaceMicroservice("DEFAULT__INTERFACE__INST_INT")
        self.addCleanup(im.shutdown)
        handler = im.handler_thread
        msg_id = f"{int(time.time() * 1000)}-0"
        handler.interface.write = Mock()

        handler.logger = Mock()
        critical_model = Mock()
        # A duplicate release message is expected so it's only a warning. An approved
        # command that won't be sent, e.g. its approval was undone, is an error.
        for released, status, reason, level in [
            (True, "APPROVED", "already released", "warn"),
            (False, "WAITING", "WAITING", "error"),
        ]:
            critical_model.claim_release.return_value = False
            critical_model.released = released
            critical_model.status = status
            with patch("openc3.microservices.interface_microservice.CriticalCmdModel", create=True) as model_class:
                model_class.get_model.return_value = critical_model
                result = handler.process_cmd(
                    "{DEFAULT__CMD}INTERFACE__INST_INT", msg_id, {b"release_critical": b"abc-123"}, None
                )
            self.assertEqual(result, f"Critical command 'abc-123' not released: {reason}")
            getattr(handler.logger, level).assert_called_with(
                f"INST_INT: Critical command 'abc-123' not released: {reason}", scope="DEFAULT"
            )
        handler.interface.write.assert_not_called()

    def test_process_cmd_does_not_send_critical_cmd_if_claim_fails(self):
        im = InterfaceMicroservice("DEFAULT__INTERFACE__INST_INT")
        self.addCleanup(im.shutdown)
        handler = im.handler_thread
        msg_id = f"{int(time.time() * 1000)}-0"
        handler.interface.write = Mock()

        handler.logger = Mock()
        critical_model = Mock()
        critical_model.claim_release.side_effect = RuntimeError("Timeout updating critical command 'abc-123'")
        with patch("openc3.microservices.interface_microservice.CriticalCmdModel", create=True) as model_class:
            model_class.get_model.return_value = critical_model
            result = handler.process_cmd(
                "{DEFAULT__CMD}INTERFACE__INST_INT", msg_id, {b"release_critical": b"abc-123"}, None
            )
        self.assertEqual(result, "Critical command 'abc-123' not released: Timeout updating critical command 'abc-123'")
        handler.logger.error.assert_called_with(
            "INST_INT: Critical command 'abc-123' not released: Timeout updating critical command 'abc-123'",
            scope="DEFAULT",
        )
        handler.interface.write.assert_not_called()

    def test_process_cmd_logs_only_the_message_for_command_parameter_errors(self):
        """Missing, mistyped, and out of range parameters are user errors so
        they're acked and logged without a traceback."""
        im = InterfaceMicroservice("DEFAULT__INTERFACE__INST_INT")
        self.addCleanup(im.shutdown)
        handler = im.handler_thread
        msg_id = f"{int(time.time() * 1000)}-0"
        cases = [
            ("COLLECT", {"DURATION": 1}, "Required command parameter 'INST COLLECT TYPE' not given"),
            ("ARYCMD", {"ARRAY": 10}, "Command parameter 'INST ARYCMD ARRAY': values must be a list but is int"),
            (
                "COLLECT",
                {"TYPE": "NORMAL", "DURATION": 100},
                "Command parameter 'INST COLLECT DURATION' = 100 not in valid range of 0.0 to 10.0",
            ),
        ]
        for cmd_name, cmd_params, error in cases:
            with self.subTest(error=error):
                handler.logger = Mock()
                msg_hash = {
                    b"target_name": b"INST",
                    b"cmd_name": cmd_name.encode(),
                    b"cmd_params": json.dumps(cmd_params).encode(),
                }
                result = handler.process_cmd("{DEFAULT__CMD}TARGET__INST", msg_id, msg_hash, None)
                self.assertEqual(result, error)
                handler.logger.error.assert_called_once_with(f"INST_INT: {error}")

    def test_process_cmd_validator_results(self):
        """Only an explicit False from pre_check/post_check rejects a command (None
        means unknown), and a raising validator reports its message, not a traceback."""
        im = InterfaceMicroservice("DEFAULT__INTERFACE__INST_INT")
        thread = threading.Thread(target=im.run)
        thread.start()
        self.addCleanup(thread.join, 5)
        self.addCleanup(im.shutdown)
        time.sleep(0.1)

        handler = im.handler_thread
        topic = "{DEFAULT__CMD}TARGET__INST"
        msg_id = f"{int(time.time() * 1000)}-0"
        msg_hash = {
            b"target_name": b"INST",
            b"cmd_name": b"ABORT",
            b"cmd_params": json.dumps({}).encode(),
            b"cmd_string": b"cmd('INST ABORT')",
        }

        validator = Mock()
        packet = System.commands.packet("INST", "ABORT")
        packet.validator = validator
        self.addCleanup(setattr, packet, "validator", None)

        validator.pre_check.return_value = (None, None)
        validator.post_check.return_value = (None, None)
        self.assertEqual(handler.process_cmd(topic, msg_id, msg_hash, None), "SUCCESS")

        validator.pre_check.return_value = (False, "not ready")
        result = handler.process_cmd(topic, msg_id, msg_hash, None)
        self.assertEqual(result, "pre_check returned false for cmd('INST ABORT') due to not ready")

        validator.pre_check.return_value = CommandValidatorResult(False, "namedtuple return")
        result = handler.process_cmd(topic, msg_id, msg_hash, None)
        self.assertEqual(result, "pre_check returned false for cmd('INST ABORT') due to namedtuple return")

        # Validators written before CommandValidatorResult was added return a list
        validator.pre_check.return_value = [False, "list return"]
        result = handler.process_cmd(topic, msg_id, msg_hash, None)
        self.assertEqual(result, "pre_check returned false for cmd('INST ABORT') due to list return")

        validator.pre_check.return_value = (True, None)
        validator.post_check.side_effect = RuntimeError("post boom")
        result = handler.process_cmd(topic, msg_id, msg_hash, None)
        self.assertEqual(result, "post_check returned false for cmd('INST ABORT') due to post boom")

    def test_process_cmd_decodes_ruby_nan_cmd_params(self):
        """cmd_params from a Ruby caller encode NaN as a json_class Float object;
        it must reach build_cmd as a float, not a dict."""
        im = InterfaceMicroservice("DEFAULT__INTERFACE__INST_INT")
        self.addCleanup(im.shutdown)
        handler = im.handler_thread
        topic = "{DEFAULT__CMD}TARGET__INST"
        msg_id = f"{int(time.time() * 1000)}-0"
        cmd_params = '{"DURATION": {"json_class": "Float", "raw": "NaN"}}'
        with patch("openc3.microservices.interface_microservice.System.commands.build_cmd") as build_cmd:
            build_cmd.side_effect = RuntimeError("stop after build_cmd")
            handler.process_cmd(
                topic,
                msg_id,
                {
                    b"target_name": b"INST",
                    b"cmd_name": b"COLLECT",
                    b"cmd_params": cmd_params.encode(),
                    b"range_check": b"FALSE",
                },
                None,
            )
        params = build_cmd.call_args[0][2]
        self.assertIsInstance(params["DURATION"], float)
        self.assertTrue(math.isnan(params["DURATION"]))

    def test_process_cmd_identifies_a_cmd_buffer(self):
        """A command sent as a raw cmd_buffer is identified and written to the
        connected interface."""
        im = InterfaceMicroservice("DEFAULT__INTERFACE__INST_INT")
        thread = threading.Thread(target=im.run)
        thread.start()
        self.addCleanup(thread.join, 5)
        self.addCleanup(im.shutdown)
        time.sleep(0.1)

        handler = im.handler_thread
        topic = "{DEFAULT__CMD}TARGET__INST"
        msg_id = f"{int(time.time() * 1000)}-0"

        abort = System.commands.build_cmd("INST", "ABORT")
        result = handler.process_cmd(
            topic,
            msg_id,
            {
                b"target_name": b"INST",
                b"cmd_name": b"ABORT",
                b"cmd_buffer": abort.buffer,
                b"cmd_string": b"cmd('INST ABORT')",
                b"username": b"test_user",
            },
            None,
        )
        self.assertEqual(result, "SUCCESS")

    def test_run_does_not_write_status_after_cancel_thread_set(self):
        """When stop() sets cancel_thread, disconnect() and run() must not
        write to the status model, avoiding re-creation after stop() deletes it."""
        im = InterfaceMicroservice("DEFAULT__INTERFACE__INST_INT")
        all_interfaces = InterfaceStatusModel.all(scope="DEFAULT")
        self.assertEqual(all_interfaces["INST_INT"]["state"], "ATTEMPTING")

        for _stdout in capture_io():
            thread = self.start_microservice(im)
            all_interfaces = self.wait_for_state("CONNECTED")
            self.assertEqual(all_interfaces["INST_INT"]["state"], "CONNECTED")

            # This test asserts on state after shutdown, so shut down inline as
            # well. shutdown() is idempotent and the cleanup join is harmless.
            im.shutdown()
            thread.join(timeout=5)

        # After shutdown the status model should be gone because:
        # 1. stop() destroyed it
        # 2. disconnect() skips status writes when cancel_thread is set
        # 3. run() skips its final status write when cancel_thread is set
        # Note: We check the direct (non-queued) store since queued writes
        # from handle_packet before stop() may still be in the queue.
        result = InterfaceStatusModel.get(name="INST_INT", scope="DEFAULT")
        self.assertIsNone(result)

    def test_handle_packet_does_not_write_status_after_cancel_thread_set(self):
        """A packet already buffered can be returned from read() after stop()
        sets cancel_thread and destroys the status model. handle_packet() must
        not re-create the status model in that window (orphaned model bug)."""
        im = InterfaceMicroservice("DEFAULT__INTERFACE__INST_INT")
        self.addCleanup(im.shutdown)
        im.interface.connect()
        packet = im.interface.read()
        self.assertIsNotNone(packet)

        # Simulate stop() having run: cancel_thread set, status model destroyed
        im.cancel_thread = True
        with patch.object(InterfaceStatusModel, "set") as mock_set:
            im.handle_packet(packet)
            mock_set.assert_not_called()

        im.shutdown()
        time.sleep(0.1)  # Allow threads to exit

    def setup_handle_packet(self):
        im = InterfaceMicroservice("DEFAULT__INTERFACE__INST_INT")
        self.addCleanup(im.shutdown)
        warnings = []
        im.logger = Mock()
        im.logger.warn.side_effect = lambda msg, *args, **kwargs: warnings.append(msg)
        written = []
        patcher = patch(
            "openc3.microservices.interface_microservice.TelemetryTopic.write_packet",
            side_effect=lambda packet, *args, **kwargs: written.append(packet),
        )
        patcher.start()
        self.addCleanup(patcher.stop)
        return im, warnings, written

    def health_status_buffer(self):
        packet = System.telemetry.packet("INST", "HEALTH_STATUS").clone()
        for item in packet.id_items:
            packet.write_item(item, item.id_value, "RAW")
        return packet.buffer

    def handle(self, im, buffer, target_name=None, packet_name=None, stored=False):
        packet = Packet(target_name, packet_name)
        packet.buffer = buffer
        packet.stored = stored
        im.handle_packet(packet)

    def test_process_packet_drops_a_packet_whose_variable_size_is_larger_than_the_packet(self):
        im, _warnings, written = self.setup_handle_packet()
        errors = []
        im.logger.error.side_effect = lambda msg, *args, **kwargs: errors.append(msg)
        varpkt = Packet("INST", "VARPKT")
        varpkt.append_item("LENGTH", 32, "UINT")
        item = varpkt.append_item("DATA", 0, "BLOCK")
        item.variable_bit_size = {
            "length_item_name": "LENGTH",
            "length_bits_per_count": 8,
            "length_value_bit_offset": 0,
        }
        varpkt.set_item(item)
        varpkt.append_item("TRAILER", 32, "UINT")
        System.telemetry.config.telemetry["INST"]["VARPKT"] = varpkt

        good_buffer = b"\x00\x00\x00\x02\x01\x02\xde\xad\xbe\xef"
        packet = Packet("INST", "VARPKT")
        packet.buffer = good_buffer
        self.assertTrue(im.process_packet(packet))
        self.assertEqual(len(written), 1)

        packet = Packet("INST", "VARPKT")
        packet.buffer = b"\x00\x01\x00\x00\x03\x04\x11\x11\x11\x11"
        self.assertFalse(im.process_packet(packet))
        self.assertEqual(len(written), 1)  # Not published
        self.assertIn(
            "INST_INT: Dropping packet of 10 bytes starting with: 00010000030411111111 due to VariableBitSizeError(",
            errors[0],
        )
        self.assertEqual(varpkt.buffer, good_buffer)
        self.assertEqual(varpkt.read("TRAILER"), 0xDEADBEEF)

    def test_handle_packet_drops_a_target_not_mapped_to_the_interface_and_warns_once(self):
        im, warnings, written = self.setup_handle_packet()
        with (
            patch.object(System.telemetry, "identify_and_set_buffer") as mock_identify,
            patch.object(System.telemetry, "identify_and_define_packet") as mock_define,
        ):
            for _ in range(2):
                self.handle(im, self.health_status_buffer(), "SYSTEM", "LIMITS_CHANGE")
            self.handle(im, self.health_status_buffer(), "SYSTEM", "LIMITS_CHANGE", stored=True)
            mock_identify.assert_not_called()
            mock_define.assert_not_called()
        self.assertEqual(
            [w for w in warnings if "unmapped target" in w],
            ["INST_INT: Dropping telemetry for unmapped target: SYSTEM LIMITS_CHANGE"],
        )
        self.assertEqual(written, [])

    def test_handle_packet_bounds_unmapped_warnings_by_evicting_the_oldest(self):
        im, warnings, _ = self.setup_handle_packet()
        with patch.object(InterfaceMicroservice, "UNMAPPED_TLM_WARNED_MAX", 2):
            for name in ["A", "B", "C", "A"]:
                self.handle(im, self.health_status_buffer(), "SYSTEM", name)
        # C evicted A so A warns again, and every new name warned
        self.assertEqual([w.split(" ")[-1] for w in warnings if "unmapped target" in w], ["A", "B", "C", "A"])
        self.assertEqual(len(im.unmapped_tlm_warned), 2)

    def test_handle_packet_falls_back_for_a_stored_packet_with_an_unknown_packet(self):
        im, warnings, written = self.setup_handle_packet()
        self.handle(im, self.health_status_buffer(), "INST", "NOPE", stored=True)
        self.assertIn("INST_INT: Received unknown identified telemetry: INST NOPE", warnings)
        self.assertEqual(len(written), 1)
        self.assertEqual(written[0].target_name, "INST")
        self.assertEqual(written[0].packet_name, "HEALTH_STATUS")
        self.assertTrue(written[0].stored)

    def test_handle_packet_publishes_an_unknown_stored_packet_without_updating_the_cvt(self):
        im, warnings, written = self.setup_handle_packet()
        with (
            patch.object(CvtModel, "set") as mock_set,
            patch.object(System.telemetry, "update", wraps=System.telemetry.update) as mock_update,
        ):
            self.handle(im, b"\xab\xcd", stored=True)
            mock_set.assert_not_called()
            mock_update.assert_not_called()
        self.assertEqual(len(written), 1)
        self.assertEqual(written[0].target_name, "UNKNOWN")
        self.assertEqual(written[0].packet_name, "UNKNOWN")
        self.assertTrue(written[0].stored)
        self.assertIn("INST_INT UNKNOWN packet length: 2 starting with: ABCD", warnings)

    def test_supports_optimize_throughput_option_for_backward_compatibility(self):
        # Update the model to use OPTIMIZE_THROUGHPUT option (legacy name)
        model = InterfaceModel(
            name="INST_INT",
            scope="DEFAULT",
            target_names=["INST"],
            cmd_target_names=["INST"],
            tlm_target_names=["INST"],
            config_params=["test_interface.py"],
            options=[["OPTIMIZE_THROUGHPUT", "0.3"]],
        )
        model.update()

        # Reset the store update intervals to 0 to verify they get set
        StoreQueued.instance().set_update_interval(0)
        EphemeralStoreQueued.instance().set_update_interval(0)

        im = InterfaceMicroservice("DEFAULT__INTERFACE__INST_INT")
        self.addCleanup(im.shutdown)
        self.assertEqual(im.queued, True)
        self.assertEqual(StoreQueued.instance().update_interval, 0.3)
        self.assertEqual(EphemeralStoreQueued.instance().update_interval, 0.3)

        im.shutdown()
        time.sleep(0.1)  # Allow threads to exit

    def test_queues_writes_by_default_with_default_update_interval(self):
        model = InterfaceModel(
            name="INST_INT",
            scope="DEFAULT",
            target_names=["INST"],
            cmd_target_names=["INST"],
            tlm_target_names=["INST"],
            config_params=["test_interface.py"],
            options=[],
        )
        model.update()

        # Set a different interval to verify the default gets applied
        StoreQueued.instance().set_update_interval(1)
        EphemeralStoreQueued.instance().set_update_interval(1)

        im = InterfaceMicroservice("DEFAULT__INTERFACE__INST_INT")
        self.addCleanup(im.shutdown)
        self.assertTrue(im.queued)
        self.assertEqual(StoreQueued.instance().update_interval, InterfaceMicroservice.DEFAULT_UPDATE_INTERVAL)
        self.assertEqual(EphemeralStoreQueued.instance().update_interval, InterfaceMicroservice.DEFAULT_UPDATE_INTERVAL)
        self.assertEqual(InterfaceMicroservice.DEFAULT_UPDATE_INTERVAL, 0.1)

        im.shutdown()
        time.sleep(0.1)  # Allow threads to exit

    def test_update_interval_zero_disables_queued_writes(self):
        model = InterfaceModel(
            name="INST_INT",
            scope="DEFAULT",
            target_names=["INST"],
            cmd_target_names=["INST"],
            tlm_target_names=["INST"],
            config_params=["test_interface.py"],
            options=[["UPDATE_INTERVAL", "0"]],
        )
        model.update()

        im = InterfaceMicroservice("DEFAULT__INTERFACE__INST_INT")
        self.addCleanup(im.shutdown)
        self.assertFalse(im.queued)

        im.shutdown()
        time.sleep(0.1)  # Allow threads to exit

    def test_applies_update_interval_to_every_db_shard(self):
        model = InterfaceModel(
            name="INST_INT",
            scope="DEFAULT",
            target_names=["INST"],
            cmd_target_names=["INST"],
            tlm_target_names=["INST"],
            config_params=["test_interface.py"],
            options=[["UPDATE_INTERVAL", "0.25"]],
        )
        model.update()
        existing_store = StoreQueued.instance(db_shard=2)
        existing_ephemeral = EphemeralStoreQueued.instance(db_shard=2)

        im = InterfaceMicroservice("DEFAULT__INTERFACE__INST_INT")
        self.addCleanup(im.shutdown)
        # Instances that already existed
        self.assertEqual(existing_store.update_interval, 0.25)
        self.assertEqual(existing_ephemeral.update_interval, 0.25)
        # Instances first used after startup, e.g. a target on another shard
        self.assertEqual(StoreQueued.instance(db_shard=1).update_interval, 0.25)
        self.assertEqual(EphemeralStoreQueued.instance(db_shard=1).update_interval, 0.25)

        im.shutdown()
        time.sleep(0.1)  # Allow threads to exit


class TestInterfaceCmdHandlerRoutedCommands(unittest.TestCase):
    def setUp(self):
        mock_redis(self)
        setup_system()
        self.interface = MyInterface()
        self.interface.name = "INST_INT"
        self.interface._connected = True
        self.interface.cmd_target_names = ["INST"]
        self.interface.cmd_target_enabled = {"INST": True, "UNKNOWN": True}
        self.written = []
        for target in [
            "openc3.microservices.interface_microservice.CommandTopic.write_packet",
            "openc3.microservices.interface_microservice.CommandDecomTopic.write_packet",
            "openc3.microservices.interface_microservice.InterfaceStatusModel.set",
        ]:
            p = patch(target)
            mock = p.start()
            self.addCleanup(p.stop)
            if "CommandTopic.write_packet" in target and "Decom" not in target:
                mock.side_effect = lambda packet, scope: self.written.append(packet)
        p = patch(
            "openc3.microservices.interface_microservice.TargetModel.increment_command_count",
            return_value=1,
        )
        p.start()
        self.addCleanup(p.stop)
        self.handler = InterfaceCmdHandlerThread(self.interface, None, logger=Mock(), scope="DEFAULT")

    def routed_msg(self, target_name, buffer):
        # The message RouterTopic.route_command writes for an unidentified buffer
        return {b"target_name": target_name.encode(), b"cmd_name": b"UNKNOWN", b"cmd_buffer": buffer}

    def test_identifies_a_routed_command_against_the_routed_target(self):
        buffer = bytes(System.commands.build_cmd("INST", "ABORT", {}).buffer)
        result = self.handler.process_cmd("{DEFAULT__CMD}TARGET__INST", "1-0", self.routed_msg("INST", buffer), None)
        self.assertEqual(result, "SUCCESS")
        self.assertEqual([self.written[0].target_name, self.written[0].packet_name], ["INST", "ABORT"])

    def test_sends_an_unidentified_routed_command_as_unknown(self):
        # Sent on behalf of the routed target, so UNKNOWN itself need not be enabled
        del self.interface.cmd_target_enabled["UNKNOWN"]
        with patch.object(System.commands, "identify", return_value=None):
            result = self.handler.process_cmd(
                "{DEFAULT__CMD}TARGET__INST", "1-0", self.routed_msg("INST", b"\xff" * 8), None
            )
        self.assertEqual(result, "SUCCESS")
        self.assertEqual([self.written[0].target_name, self.written[0].packet_name], ["UNKNOWN", "UNKNOWN"])
        self.assertEqual(bytes(self.written[0].buffer), b"\xff" * 8)

    def test_drops_an_unidentified_routed_command_for_a_disabled_target(self):
        self.interface.cmd_target_enabled["INST"] = False
        with patch.object(System.commands, "identify", return_value=None):
            result = self.handler.process_cmd(
                "{DEFAULT__CMD}TARGET__INST", "1-0", self.routed_msg("INST", b"\xff" * 8), None
            )
        self.assertIsNone(result)
        self.assertEqual(self.written, [])


GEAR = """
COMMAND INST GEAR_STOP BIG_ENDIAN "Stop"
  ONTOLOGY GEAR 1.0 STOP
  MAP_CMD ABORT
COMMAND INST GEAR_WIPE BIG_ENDIAN "Wipe"
  ONTOLOGY GEAR 1.0 WIPE
  MAP_CMD CLEAR
COMMAND INST GEAR_RUN BIG_ENDIAN "Run"
  APPEND_PARAMETER TIME 32 FLOAT 0.0 100.0 50.0 "Percent of the longest time"
  APPEND_PARAMETER MODE 8 UINT 0 1 0 "Mode"
    STATE SLOW 0
    STATE FAST 1
  ONTOLOGY GEAR 1.0 RUN
  MAP_CMD COLLECT
    MAP_PARAM MODE TYPE
    MAP_PARAM TIME DURATION
      POLY_WRITE_CONVERSION 0 0.1
"""


class TestInterfaceCmdHandlerOntologyCommands(unittest.TestCase):
    def setUp(self) -> None:
        mock_redis_db_shards(self)
        setup_system()
        with tempfile.NamedTemporaryFile(mode="w", suffix=".txt", delete=False) as file:
            file.write(GEAR)
        System.commands.config.process_file(file.name, "INST")
        os.unlink(file.name)
        self.interface = MyInterface()
        self.interface.name = "INST_INT"
        self.interface._connected = True
        self.interface.cmd_target_names = ["INST"]
        self.interface.cmd_target_enabled = {"INST": True}
        self.written: list[Packet] = []
        self.interface.write = Mock(side_effect=self.written.append)
        self.records: list[tuple[str, Packet]] = []
        self.counted: list[str] = []
        module = "openc3.microservices.interface_microservice"
        self.patch(
            f"{module}.CommandTopic.write_packet", lambda packet, scope: self.records.append(("COMMAND", packet))
        )
        self.patch(
            f"{module}.CommandDecomTopic.write_packet", lambda packet, scope: self.records.append(("DECOMCMD", packet))
        )
        self.patch(f"{module}.InterfaceStatusModel.set", None)
        self.patch(f"{module}.TargetModel.increment_command_count", self.count)
        self.logger = Mock()
        self.handler = InterfaceCmdHandlerThread(self.interface, None, logger=self.logger, scope="DEFAULT")

    def patch(self, name: str, side_effect) -> None:
        patcher = patch(name, side_effect=side_effect)
        patcher.start()
        self.addCleanup(patcher.stop)

    def count(self, _target_name: str, cmd_name: str, _count: int, scope: str) -> int:
        self.counted.append(cmd_name)
        return len(self.counted)

    def send(self, cmd_name: str, params: dict | None = None, **options: str) -> str:
        msg_hash = {
            b"target_name": b"INST",
            b"cmd_name": cmd_name.encode(),
            b"cmd_params": json.dumps(params or {}).encode(),
            b"cmd_string": f'cmd("INST {cmd_name}")'.encode(),
            b"username": b"operator",
            b"hazardous_check": b"true",
            b"log_message": b"true",
        }
        msg_hash.update({key.encode(): value.encode() for key, value in options.items()})
        return self.handler.process_cmd("{DEFAULT__CMD}TARGET__INST", "1-0", msg_hash, None) or ""

    @staticmethod
    def extra(command: Packet) -> dict:
        return command.extra or {}

    def test_sends_the_native_command_and_records_both(self) -> None:
        self.assertEqual(self.send("GEAR_RUN", {"TIME": 25}, extra=json.dumps({"note": 1})), "SUCCESS")
        self.assertEqual([command.packet_name for command in self.written], ["COLLECT"])
        self.assertEqual(self.written[0].read("DURATION"), 2.5)
        self.assertEqual(self.counted, ["COLLECT", "GEAR_RUN"])
        self.assertEqual(
            [(topic, command.packet_name) for topic, command in self.records],
            [("DECOMCMD", "COLLECT"), ("COMMAND", "COLLECT"), ("DECOMCMD", "GEAR_RUN")],
        )
        native, ontology = self.records[1][1], self.records[2][1]
        native_string = 'cmd("INST COLLECT with TYPE 0, DURATION 2.5")'
        self.logger.info.assert_called_once()
        self.assertEqual(self.logger.info.call_args.args[0], f'cmd("INST GEAR_RUN") sent as {native_string}')
        shared = {"username": "operator", "metadata": {"note": 1}, "interface_name": "INST_INT"}
        self.assertLessEqual(shared.items(), self.extra(native).items())
        self.assertEqual(self.extra(native)["cmd_string"], native_string)
        self.assertEqual(self.extra(native)["ontology_cmd"], "GEAR_RUN")
        self.assertEqual(ontology.extra, {**shared, "cmd_string": 'cmd("INST GEAR_RUN")', "native_cmd": "COLLECT"})
        self.assertEqual(ontology.read("TIME"), 25.0)
        self.assertEqual([native.received_count, ontology.received_count], [1, 2])
        self.assertEqual(ontology.received_time, native.received_time)

    def test_asks_for_confirmation_when_only_the_native_command_is_hazardous(self) -> None:
        result = self.send("GEAR_WIPE")
        native_string = 'cmd("INST CLEAR")'
        self.assertEqual(
            result.split("\n"),
            [
                "HazardousError",
                f"Clearing counters may lose valuable information. - Sent as {native_string}",
                f'cmd("INST GEAR_WIPE") sent as {native_string}',
            ],
        )
        result = self.send("GEAR_RUN", {"MODE": "FAST"})
        self.assertTrue(result.startswith('HazardousError\nSent as cmd("INST COLLECT with TYPE 1'), result)
        self.assertEqual([self.written, self.counted], [[], []])
        self.assertEqual(self.send("GEAR_WIPE", hazardous_check="false"), "SUCCESS")
        self.assertEqual(self.counted, ["CLEAR", "GEAR_WIPE"])

    def test_shows_approvers_both_commands_and_sends_the_native_one_after_approval(self) -> None:
        display = 'cmd("INST GEAR_WIPE") sent as cmd("INST CLEAR")'
        self.handler.critical_commanding = "NORMAL"
        with patch("openc3.microservices.interface_microservice.CriticalCmdModel", create=True) as model_class:
            model_class.return_value.name = "abc-123"
            result = self.send("GEAR_WIPE", hazardous_check="false")
            self.assertEqual(result, f"CriticalCmdError\nabc-123\n{display}")
            cmd_hash = model_class.call_args.kwargs["cmd_hash"]
            self.assertEqual(cmd_hash[b"cmd_name"], b"GEAR_WIPE")
            self.assertEqual(cmd_hash[b"cmd_string"], display.encode())
            self.assertEqual(cmd_hash[b"ontology_cmd_string"], b'cmd("INST GEAR_WIPE")')
            self.assertEqual(self.written, [])

            model_class.get_model.return_value = Mock(
                approver="approver", cmd_hash=cmd_hash, claim_release=Mock(return_value=True)
            )
            result = self.handler.process_cmd(
                "{DEFAULT__CMD}INTERFACE__INST_INT", "2-0", {b"release_critical": b"abc-123"}, None
            )
        self.assertEqual(result, "SUCCESS")
        self.assertEqual([command.packet_name for command in self.written], ["CLEAR"])
        for command, cmd_string in [
            (self.written[0], 'cmd("INST CLEAR")'),
            (self.records[-1][1], 'cmd("INST GEAR_WIPE")'),
        ]:
            self.assertEqual(self.extra(command)["approver"], "approver")
            self.assertEqual(self.extra(command)["cmd_string"], cmd_string)

    def test_holds_commands_for_approval_like_the_native_command(self) -> None:
        System.commands.packet("INST", "ABORT").restricted = True
        self.handler.critical_commanding = "NORMAL"
        with patch("openc3.microservices.interface_microservice.CriticalCmdModel", create=True) as model_class:
            model_class.return_value.name = "abc-123"
            result = self.send("GEAR_STOP")
        self.assertTrue(result.startswith("CriticalCmdError\nabc-123\n"), result)
        self.assertEqual(self.written, [])

    def test_rejects_a_value_which_is_out_of_range_for_either_command(self) -> None:
        result = self.send("GEAR_RUN", {"TIME": 101})
        self.assertEqual(result, "Command parameter 'INST GEAR_RUN TIME' = 101 not in valid range of 0.0 to 100.0")
        System.commands.packet("INST", "COLLECT").get_item("DURATION").maximum = 5.0
        result = self.send("GEAR_RUN", {"TIME": 90})
        self.assertEqual(result, "Command parameter 'INST COLLECT DURATION' = 9.0 not in valid range of 0.0 to 5.0")
        self.assertEqual(self.written, [])
        self.assertEqual(self.send("GEAR_RUN", {"TIME": 90}, range_check="false"), "SUCCESS")
        self.assertEqual(self.written[0].read("DURATION"), 9.0)

    def test_runs_the_native_commands_validator(self) -> None:
        validator = Mock()
        validator.pre_check.return_value = [False, "not ready"]
        System.commands.packet("INST", "ABORT").validator = validator
        result = self.send("GEAR_STOP", validate="true")
        self.assertEqual(
            result, 'pre_check returned false for cmd("INST GEAR_STOP") sent as cmd("INST ABORT") due to not ready'
        )
        self.assertEqual(self.written, [])

    def test_does_not_show_a_value_the_native_command_hides(self) -> None:
        collect = System.commands.packet("INST", "COLLECT")
        collect.get_item("DURATION").obfuscate = True
        collect.update_obfuscated_items_cache(collect.get_item("DURATION"))
        self.assertEqual(self.send("GEAR_RUN", {"TIME": 25}), "SUCCESS")
        self.assertEqual(
            self.extra(self.records[1][1])["cmd_string"], 'cmd("INST COLLECT with TYPE 0, DURATION *****")'
        )

    def test_records_the_ontology_command_on_the_targets_db_shard(self) -> None:
        patch.stopall()
        mock_redis_db_shards(self)
        set_target_db_shard("INST", 2)
        self.assertEqual(self.send("GEAR_STOP"), "SUCCESS")
        key = "DEFAULT__DECOMCMD__{INST}__GEAR_STOP"
        EphemeralStoreQueued.instance(db_shard=2).process_queue()
        self.assertEqual(EphemeralStore.instance(db_shard=2).xlen(key), 1)
        self.assertEqual(EphemeralStore.instance(db_shard=0).xlen(key), 0)
        self.assertEqual(int(Store.instance(db_shard=2).hget("DEFAULT__COMMANDCNTS__{INST}", "GEAR_STOP")), 1)
