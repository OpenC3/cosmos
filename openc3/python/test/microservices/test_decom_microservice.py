# Copyright 2026 OpenC3, Inc.
# All Rights Reserved.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
# See LICENSE.md for more details.

# This file may also be used under the terms of a commercial license
# if purchased from OpenC3, Inc.

import contextlib
import json
import re
import threading
import time
import unittest
from datetime import datetime, timezone
from unittest.mock import Mock, patch

from openc3.api.tlm_api import tlm
from openc3.microservices.decom_microservice import DecomMicroservice
from openc3.microservices.interface_decom_common import handle_inject_tlm_with_ack
from openc3.models.microservice_model import MicroserviceModel
from openc3.models.target_model import TargetModel
from openc3.packets.custom_limits import CustomLimits
from openc3.packets.limits_response import LimitsResponse
from openc3.processors.processor import Processor
from openc3.system.system import System
from openc3.topics.decom_interface_topic import DecomInterfaceTopic
from openc3.topics.limits_event_topic import LimitsEventTopic
from openc3.topics.telemetry_topic import TelemetryTopic
from openc3.topics.topic import Topic
from openc3.utilities.store import Store
from openc3.utilities.store_queued import EphemeralStoreQueued, StoreQueued
from openc3.utilities.time import to_nsec_from_epoch
from test.microservices.test_decom_common import load_pad
from test.test_helper import (
    capture_io,
    mock_redis,
    setup_system,
    shard_redis,
    wait_for,
    wait_for_first_topic_read,
)


class TestDecomMicroservice(unittest.TestCase):
    @patch("openc3.system.system.System.limits_set")
    @patch("openc3.microservices.microservice.System")
    def setUp(self, usystem, limits_set):
        redis = mock_redis(self)
        setup_system()

        limits_set.return_value = "DEFAULT"

        orig_xread = redis.xread

        # Override xread to ignore the block and count keywords
        def xread_side_effect(*args, **kwargs):
            if "block" in kwargs:
                kwargs.pop("block")
            result = None
            with contextlib.suppress(Exception):
                result = orig_xread(*args, **kwargs)

            # # Create a slight delay to simulate the blocking call
            if result and len(result) == 0:
                time.sleep(0.01)
            return result

        redis.xread = Mock()
        redis.xread.side_effect = xread_side_effect

        model = TargetModel(name="INST", scope="DEFAULT")
        model.create()
        model = TargetModel(name="SYSTEM", scope="DEFAULT")
        model.create()
        model = MicroserviceModel(
            "DEFAULT__DECOM__INST_INT",
            scope="DEFAULT",
            topics=[
                "DEFAULT__TELEMETRY__{INST}__HEALTH_STATUS",
            ],
            target_names=["INST"],
        )
        model.create()
        self.dm = DecomMicroservice("DEFAULT__DECOM__INST_INT")
        self.dm_thread = threading.Thread(target=self.dm.run)
        self.dm_thread.start()
        wait_for_first_topic_read(redis, self.dm_thread)  # Allow the thread to start reading

    def tearDown(self):
        self.dm.shutdown()
        self.dm_thread.join()

    def test_run_decommutates_a_packet_from_raw_to_engineering_values(self):
        packet = System.telemetry.packet("INST", "HEALTH_STATUS")
        packet.extra = {}
        packet.extra["STATUS"] = "OK"
        packet.received_time = datetime.now(timezone.utc)
        for stdout in capture_io():
            TelemetryTopic.write_packet(packet, scope="DEFAULT")
            # Limits messages are logged before the CVT is written, so wait for
            # the CVT (the last step of decom) rather than a log message
            wait_for(lambda: tlm("INST HEALTH_STATUS TEMP1") is not None)
            self.assertIn(
                "INST HEALTH_STATUS TEMP1 = -100.0 is RED_LOW (-80.0)",
                stdout.getvalue(),
            )
            self.assertIn(
                "INST HEALTH_STATUS TEMP2 = -100.0 is RED_LOW (-60.0)",
                stdout.getvalue(),
            )
            self.assertIn(
                "INST HEALTH_STATUS TEMP3 = -100.0 is RED_LOW (-25.0)",
                stdout.getvalue(),
            )
            self.assertIn(
                "INST HEALTH_STATUS TEMP4 = -100.0 is RED_LOW (-80.0)",
                stdout.getvalue(),
            )
            self.assertIn(
                "INST HEALTH_STATUS GROUND1STATUS = UNAVAILABLE is YELLOW",
                stdout.getvalue(),
            )
            self.assertIn(
                "INST HEALTH_STATUS GROUND2STATUS = UNAVAILABLE is YELLOW",
                stdout.getvalue(),
            )
        self.assertEqual(tlm("INST HEALTH_STATUS TEMP1"), -100.0)
        self.assertEqual(tlm("INST HEALTH_STATUS TEMP2"), -100.0)
        self.assertEqual(tlm("INST HEALTH_STATUS TEMP3"), -100.0)
        self.assertEqual(tlm("INST HEALTH_STATUS TEMP4"), -100.0)

        events = LimitsEventTopic.read(0, scope="DEFAULT")
        self.assertEqual(len(events), 6)
        # Check the first one completely
        self.assertEqual(events[0][1].get("type"), "LIMITS_CHANGE")
        self.assertEqual(events[0][1].get("target_name"), "INST")
        self.assertEqual(events[0][1].get("packet_name"), "HEALTH_STATUS")
        self.assertEqual(events[0][1].get("item_name"), "TEMP1")
        self.assertEqual(events[0][1].get("old_limits_state"), "")
        self.assertEqual(events[0][1].get("new_limits_state"), "RED_LOW")
        self.assertEqual(
            events[0][1].get("message"),
            "INST HEALTH_STATUS TEMP1 = -100.0 is RED_LOW (-80.0)",
        )
        self.assertEqual(
            events[1][1].get("message"),
            "INST HEALTH_STATUS TEMP2 = -100.0 is RED_LOW (-60.0)",
        )
        self.assertEqual(
            events[2][1].get("message"),
            "INST HEALTH_STATUS TEMP3 = -100.0 is RED_LOW (-25.0)",
        )
        self.assertEqual(
            events[3][1].get("message"),
            "INST HEALTH_STATUS TEMP4 = -100.0 is RED_LOW (-80.0)",
        )
        self.assertEqual(
            events[4][1].get("message"),
            "INST HEALTH_STATUS GROUND1STATUS = UNAVAILABLE is YELLOW",
        )
        self.assertEqual(
            events[5][1].get("message"),
            "INST HEALTH_STATUS GROUND2STATUS = UNAVAILABLE is YELLOW",
        )

        packet.disable_limits("TEMP3")
        packet.write("TEMP1", 0.0)
        packet.write("TEMP2", 0.0)
        packet.write("TEMP3", 0.0)
        for stdout in capture_io():
            TelemetryTopic.write_packet(packet, scope="DEFAULT")
            # Wait for async processing to complete with retries for CI reliability
            for _ in range(10):
                time.sleep(0.01)
                if "TEMP2" in stdout.getvalue():
                    break
            assert re.search(
                r"INST HEALTH_STATUS TEMP1 = .* is BLUE \(-20.0 to 20.0\)",
                stdout.getvalue(),
            )
            assert re.search(
                r"INST HEALTH_STATUS TEMP2 = .* is GREEN \(-55.0 to 30.0\)",
                stdout.getvalue(),
            )

        # Start reading from the last event's ID
        events = LimitsEventTopic.read(events[-1][0], scope="DEFAULT")
        self.assertEqual(len(events), 3)
        self.assertEqual(events[0][1]["type"], "LIMITS_CHANGE")
        self.assertEqual(events[0][1]["target_name"], "INST")
        self.assertEqual(events[0][1]["packet_name"], "HEALTH_STATUS")
        self.assertEqual(events[0][1]["item_name"], "TEMP3")
        self.assertEqual(events[0][1]["old_limits_state"], "RED_LOW")
        self.assertEqual(events[0][1]["new_limits_state"], "")
        self.assertEqual(events[0][1]["message"], "INST HEALTH_STATUS TEMP3 is disabled")
        assert re.search(
            r"INST HEALTH_STATUS TEMP1 = .* is BLUE \(-20.0 to 20.0\)",
            events[1][1]["message"],
        )
        assert re.search(
            r"INST HEALTH_STATUS TEMP2 = .* is GREEN \(-55.0 to 30.0\)",
            events[2][1]["message"],
        )

    def test_limits_change_with_zero_value_is_not_disabled(self):
        """A telemetry value of 0 must report a limits change, not 'is disabled'."""
        packet = System.telemetry.packet("INST", "HEALTH_STATUS")
        packet.received_time = datetime.now(timezone.utc)
        item = packet.get_item("TEMP1")
        item.limits.state = "BLUE"

        # Call the callback directly with value=0
        for stdout in capture_io():
            self.dm.limits_change_callback(packet, item, "RED_LOW", 0, True)
            output = stdout.getvalue()
            # Value of 0 must NOT be treated as disabled
            self.assertNotIn("is disabled", output)
            # Should report the actual value and limits state
            self.assertIn("INST HEALTH_STATUS TEMP1 = 0 is BLUE", output)

    def test_limits_change_includes_the_change_type(self):
        packet = System.telemetry.packet("INST", "HEALTH_STATUS")
        packet.received_time = datetime.now(timezone.utc)
        item = packet.get_item("COLLECTS")
        item.limits.change_type = "SEQUENCE"
        item.limits.state = "RED"
        try:
            for stdout in capture_io():
                self.dm.limits_change_callback(packet, item, "GREEN", 5, True)
                self.assertIn("INST HEALTH_STATUS COLLECTS = 5 is RED (SEQUENCE)", stdout.getvalue())
            for stdout in capture_io():
                self.dm.limits_change_callback(packet, item, "GREEN", False, True)
                self.assertIn("INST HEALTH_STATUS COLLECTS = False is RED (SEQUENCE)", stdout.getvalue())
        finally:
            item.limits.change_type = None
            item.limits.state = None

    def test_limits_change_includes_the_custom_limits_class_name(self):
        class TempRiseLimits(CustomLimits):
            pass

        packet = System.telemetry.packet("INST", "HEALTH_STATUS")
        packet.received_time = datetime.now(timezone.utc)
        item = packet.get_item("TEMP1")
        original = item.limits.values
        item.limits.custom = {"DEFAULT": TempRiseLimits()}
        item.limits.values = {"TVAC": [-80.0, -30.0, 30.0, 80.0]}
        item.limits.state = "RED"
        try:
            for stdout in capture_io():
                self.dm.limits_change_callback(packet, item, "GREEN", 5, True)
                self.assertIn("INST HEALTH_STATUS TEMP1 = 5 is RED (TempRiseLimits)", stdout.getvalue())
            item.limits.state = None
            self.dm.limits_change_callback(packet, item, "RED", None, False)
            events = LimitsEventTopic.read(0, scope="DEFAULT")
            self.assertEqual(events[-1][1]["message"], "INST HEALTH_STATUS TEMP1 has no TempRiseLimits limits state")
        finally:
            item.limits.custom = None
            item.limits.values = original
            item.limits.state = None

    @patch("openc3.microservices.decom_microservice.System.limits_set")
    def test_falls_back_to_default_limits_set_when_selected_set_is_not_defined(self, mock_limits_set):
        """When the system limits set (e.g. TVAC) is not defined for an item,
        the limits_change_callback should fall back to using DEFAULT limits."""
        mock_limits_set.return_value = "TVAC"

        packet = System.telemetry.packet("INST", "HEALTH_STATUS")
        packet.received_time = datetime.now(timezone.utc)

        # TEMP4 only has DEFAULT limits (no TVAC), TEMP1 has both DEFAULT and TVAC
        temp4 = packet.get_item("TEMP4")
        temp1 = packet.get_item("TEMP1")

        # TEMP4 has no TVAC limits, should fall back to DEFAULT limits (-80.0 -70.0 60.0 80.0)
        temp4.limits.state = "RED_LOW"
        for stdout in capture_io():
            self.dm.limits_change_callback(packet, temp4, None, -100.0, True)
            # Should not raise a KeyError, and should use DEFAULT limits values
            self.assertIn(
                "INST HEALTH_STATUS TEMP4 = -100.0 is RED_LOW (-80.0)",
                stdout.getvalue(),
            )

        # TEMP1 has TVAC limits (-80.0 -30.0 30.0 80.0), should use TVAC
        temp1.limits.state = "RED_LOW"
        for stdout in capture_io():
            self.dm.limits_change_callback(packet, temp1, None, -100.0, True)
            self.assertIn(
                "INST HEALTH_STATUS TEMP1 = -100.0 is RED_LOW (-80.0)",
                stdout.getvalue(),
            )

    def test_reports_an_item_without_limits_in_the_current_limits_set(self):
        packet = System.telemetry.packet("INST", "HEALTH_STATUS")
        packet.received_time = datetime.now(timezone.utc)
        temp4 = packet.get_item("TEMP4")
        original = temp4.limits.values
        try:
            temp4.limits.values = {"TVAC": [-80.0, -70.0, 60.0, 80.0]}
            temp4.limits.enabled = True
            temp4.limits.state = None
            events = LimitsEventTopic.read(scope="DEFAULT")
            offset = events[-1][0] if events else "0-0"
            self.dm.limits_change_callback(packet, temp4, "RED_LOW", None, False)
            events = LimitsEventTopic.read(offset, scope="DEFAULT")
            self.assertEqual(events[-1][1]["old_limits_state"], "RED_LOW")
            self.assertEqual(events[-1][1]["new_limits_state"], "")
            self.assertEqual(events[-1][1]["message"], "INST HEALTH_STATUS TEMP4 has no DEFAULT limits")
        finally:
            temp4.limits.values = original

    def test_reports_an_item_with_state_without_a_color_in_the_current_limits_set(self):
        packet = System.telemetry.packet("INST", "HEALTH_STATUS")
        packet.received_time = datetime.now(timezone.utc)
        item = packet.get_item("GROUND1STATUS")
        item.limits.enabled = True
        item.limits.state = None
        events = LimitsEventTopic.read(scope="DEFAULT")
        offset = events[-1][0] if events else "0-0"
        self.dm.limits_change_callback(packet, item, "BLUE", None, False)
        events = LimitsEventTopic.read(offset, scope="DEFAULT")
        self.assertEqual(events[-1][1]["old_limits_state"], "BLUE")
        self.assertEqual(events[-1][1]["new_limits_state"], "")
        self.assertEqual(
            events[-1][1]["message"], "INST HEALTH_STATUS GROUND1STATUS has no DEFAULT color for its state"
        )

    def test_shows_the_green_range_of_undefined_none_limits(self):
        packet = System.telemetry.packet("INST", "HEALTH_STATUS")
        packet.received_time = datetime.now(timezone.utc)
        temp4 = packet.get_item("TEMP4")
        original = temp4.limits.values
        try:
            for values, limits_range in [
                ([None, -70.0, 60.0, None], "(-70.0 to 60.0)"),
                ([-80.0, None, None, 80.0], "(-80.0 to 80.0)"),
                ([None, None, 60.0, 80.0], "(-Infinity to 60.0)"),
                ([-80.0, -70.0, None, None], "(-70.0 to Infinity)"),
            ]:
                temp4.limits.values = {"DEFAULT": values}
                temp4.limits.state = "GREEN"
                for stdout in capture_io():
                    self.dm.limits_change_callback(packet, temp4, "RED_LOW", 0.0, True)
                    self.assertIn(f"INST HEALTH_STATUS TEMP4 = 0.0 is GREEN {limits_range}", stdout.getvalue())
        finally:
            temp4.limits.values = original
            temp4.limits.state = None

    @patch("openc3.microservices.decom_microservice.System.limits_set")
    def test_falls_back_to_default_limits_set_for_green_and_blue_states(self, mock_limits_set):
        """When the system limits set is not defined for an item and the state
        is GREEN or BLUE, the callback should display correct range from DEFAULT limits."""
        mock_limits_set.return_value = "TVAC"

        packet = System.telemetry.packet("INST", "HEALTH_STATUS")
        packet.received_time = datetime.now(timezone.utc)

        # TEMP4 only has DEFAULT limits: -80.0 -70.0 60.0 80.0 (no green/blue range)
        temp4 = packet.get_item("TEMP4")

        # Test GREEN state - should display YELLOW_LOW to YELLOW_HIGH range
        temp4.limits.state = "GREEN"
        for stdout in capture_io():
            self.dm.limits_change_callback(packet, temp4, "RED_LOW", 0.0, True)
            self.assertIn(
                "INST HEALTH_STATUS TEMP4 = 0.0 is GREEN (-70.0 to 60.0)",
                stdout.getvalue(),
            )

    def test_resyncs_limits_when_limits_events_are_trimmed_before_they_are_read(self):
        def limits_change(i):
            return {
                "type": "LIMITS_CHANGE",
                "target_name": "TGT1",
                "packet_name": "PKT1",
                "item_name": f"ITEM{i}",
                "old_limits_state": "GREEN",
                "new_limits_state": "RED_HIGH",
                "message": "TEST",
            }

        # Decom only detects gaps after it has read a limits event so give it one first
        LimitsEventTopic.write(limits_change(0), scope="DEFAULT")
        wait_for(lambda: self.dm.limits_event_offset != "0-0")
        self.assertNotEqual(self.dm.limits_event_offset, "0-0")

        entered = threading.Event()
        released = threading.Event()

        def busy_decom_packet(*_args):
            entered.set()
            released.wait(5)

        with patch.object(self.dm, "decom_packet", side_effect=busy_decom_packet):
            packet = System.telemetry.packet("INST", "HEALTH_STATUS")
            packet.received_time = datetime.now(timezone.utc)
            TelemetryTopic.write_packet(packet, scope="DEFAULT")
            self.assertTrue(entered.wait(5))

            # While decom is busy, disable the group and then flood the stream with
            # enough LIMITS_CHANGE events to trim the group event before it is read
            Store.hset("DEFAULT__limits_groups", "FIRST", json.dumps([["INST", "HEALTH_STATUS", "TEMP1"]]))
            event = {"type": "LIMITS_GROUP_ENABLE_STATE", "group_name": "FIRST", "enabled": False, "message": "TEST"}
            LimitsEventTopic.write(event, scope="DEFAULT")
            for i in range(1500):
                LimitsEventTopic.write(limits_change(i), scope="DEFAULT")
            types = [event["type"] for _, event in LimitsEventTopic.read(0, scope="DEFAULT")]
            self.assertNotIn("LIMITS_GROUP_ENABLE_STATE", types)

            for stdout in capture_io():
                released.set()
                wait_for(lambda: not System.limits.enabled("INST", "HEALTH_STATUS", "TEMP1"))
                self.assertIn(
                    "Limits events were trimmed before they could be read, resyncing limits", stdout.getvalue()
                )
        self.assertFalse(System.limits.enabled("INST", "HEALTH_STATUS", "TEMP1"))

    def test_does_not_publish_the_limits_changes_made_while_resyncing(self):
        Store.hset("DEFAULT__current_limits_settings", "INST__HEALTH_STATUS__TEMP1", json.dumps({"enabled": False}))
        Store.hset("DEFAULT__current_limits", "INST__HEALTH_STATUS__TEMP1", "GREEN")
        System.telemetry.packet("INST", "HEALTH_STATUS").get_item("TEMP1").limits.state = "GREEN"
        writes = []
        original_write = LimitsEventTopic.write

        def record_write(event, scope, publish=True):
            writes.append((event.get("item_name"), publish))
            return original_write(event, scope, publish=publish)

        with (
            patch.object(LimitsEventTopic, "events_trimmed", return_value=True),
            patch.object(LimitsEventTopic, "write", side_effect=record_write),
        ):
            for stdout in capture_io():
                self.dm.resync_if_limits_events_trimmed()
                self.assertIn("resyncing limits", stdout.getvalue())
        self.assertIn(("TEMP1", False), writes)
        # The store is still updated so the overall limits state is correct
        self.assertEqual(Store.hget("DEFAULT__current_limits", "INST__HEALTH_STATUS__TEMP1"), b"")
        item_names = [event.get("item_name") for _, event in LimitsEventTopic.read(0, scope="DEFAULT")]
        self.assertNotIn("TEMP1", item_names)
        self.assertFalse(self.dm.resyncing_limits)

    def test_queues_the_decom_writes_every_tenth_of_a_second_by_default(self):
        self.assertTrue(self.dm.queued)
        self.assertEqual(EphemeralStoreQueued.all_shards_update_interval, 0.1)
        self.assertEqual(StoreQueued.all_shards_update_interval, 0.1)

    def test_uses_the_fastest_update_interval_of_the_decoms_in_one_process(self):
        # Like the decoms of a microservice group, which share the process's queues
        self.dm.config = {"options": [["UPDATE_INTERVAL", 0.01]]}
        self.dm.setup_queued_writes()
        self.dm.config = {"options": [["UPDATE_INTERVAL", 5.0]]}
        self.dm.setup_queued_writes()
        self.assertEqual(EphemeralStoreQueued.all_shards_update_interval, 0.01)
        self.assertEqual(StoreQueued.all_shards_update_interval, 0.01)

    def test_uses_the_update_interval_option_and_disables_queuing_with_zero(self):
        self.dm.config = {"options": [["UPDATE_INTERVAL", 0.5]]}
        with (
            patch.object(EphemeralStoreQueued, "set_update_interval_all_shards") as ephemeral_set,
            patch.object(StoreQueued, "set_update_interval_all_shards") as store_set,
        ):
            self.dm.setup_queued_writes()
        ephemeral_set.assert_called_once_with(0.5, fastest=True)
        store_set.assert_called_once_with(0.5, fastest=True)
        self.assertTrue(self.dm.queued)

        self.dm.config = {"options": [["UPDATE_INTERVAL", "0"]]}
        self.dm.setup_queued_writes()
        self.assertFalse(self.dm.queued)

    def test_passes_queued_to_write_packet(self):
        packet = System.telemetry.packet("INST", "HEALTH_STATUS")
        packet.received_time = datetime.now(timezone.utc)
        msg_hash = {
            b"target_name": b"INST",
            b"packet_name": b"HEALTH_STATUS",
            b"stored": b"false",
            b"received_time": str(to_nsec_from_epoch(packet.received_time)).encode(),
            b"received_count": b"1",
            b"buffer": bytes(packet.buffer),
        }
        with patch("openc3.microservices.decom_microservice.TelemetryDecomTopic.write_packet") as write_packet:
            self.dm.decom_packet("DEFAULT__TELEMETRY__{INST}__HEALTH_STATUS", "1-0", msg_hash, None)
        self.assertTrue(write_packet.call_args.kwargs["queued"])

    def test_handles_exceptions_in_the_thread(self):
        with patch.object(self.dm, "microservice_cmd") as mock_microservice_cmd:
            mock_microservice_cmd.side_effect = Exception("Bad command")
            for stdout in capture_io():
                Topic.write_topic(
                    "MICROSERVICE__DEFAULT__DECOM__INST_INT",
                    {"connect": "true"},
                    "*",
                    100,
                )
                time.sleep(0.01)
                self.assertIn("Exception: Bad command", stdout.getvalue())
            # This is an implementation detail but we want to ensure the error was logged
            self.assertEqual(self.dm.metric.data["decom_error_total"]["value"], 1)

    def test_publishes_ontology_packets_after_the_native_packet(self):
        load_pad()
        packet = System.telemetry.packet("INST", "HEALTH_STATUS")
        packet.received_time = datetime.now(timezone.utc)
        TelemetryTopic.write_packet(packet, scope="DEFAULT")
        wait_for(lambda: Store.hget("DEFAULT__tlm__INST", "PAD_STATE"))
        pad = json.loads(Store.hget("DEFAULT__tlm__INST", "PAD_STATE"))
        self.assertAlmostEqual(pad["X"], tlm("INST HEALTH_STATUS TEMP1"), places=3)
        self.assertEqual(self.dm.error_count, 0)

    def test_counts_ontology_packets_which_cant_be_mapped(self):
        load_pad()
        mapping = System.telemetry.ontology_mappings("INST", "HEALTH_STATUS")[0]
        with patch.object(mapping, "apply", side_effect=RuntimeError("bad conversion")):
            packet = System.telemetry.packet("INST", "HEALTH_STATUS")
            packet.received_time = datetime.now(timezone.utc)
            TelemetryTopic.write_packet(packet, scope="DEFAULT")
            wait_for(lambda: self.dm.error_count == 1)
        self.assertEqual(str(self.dm.error), "bad conversion")
        self.assertEqual(self.dm.metric.data["decom_error_total"]["value"], 1)
        # The native packet is still published
        self.assertEqual(tlm("INST HEALTH_STATUS TEMP1"), -100.0)

    def test_handles_exceptions_in_user_processors(self):
        packet = System.telemetry.packet("INST", "HEALTH_STATUS")
        processor = Processor()
        processor.call = lambda packet, buffer: exec("raise RuntimeError('Bad processor')")
        packet.processors["TEMP1"] = processor
        packet.received_time = datetime.now(timezone.utc)
        for stdout in capture_io():
            TelemetryTopic.write_packet(packet, scope="DEFAULT")
            # The processor error is logged before the CVT is written, so wait
            # for the CVT (the last step of decom) rather than the log message
            wait_for(lambda: tlm("INST HEALTH_STATUS TEMP1") is not None)
            self.assertIn("Bad processor", stdout.getvalue())
        # This is an implementation detail but we want to ensure the error was logged
        self.assertEqual(self.dm.metric.data["decom_error_total"]["value"], 1)
        # CVT is still set
        self.assertEqual(tlm("INST HEALTH_STATUS TEMP1"), -100.0)
        self.assertEqual(tlm("INST HEALTH_STATUS TEMP2"), -100.0)

    def test_handles_limits_responses_in_another_thread(self):
        class DelayedLimitsResponse(LimitsResponse):
            def call(self, packet, item, old_limits_state):
                time.sleep(0.1)

        packet = System.telemetry.packet("INST", "HEALTH_STATUS")
        temp1 = packet.get_item("TEMP1")
        temp1.limits.response = DelayedLimitsResponse()
        packet.received_time = datetime.now(timezone.utc)
        TelemetryTopic.write_packet(packet, scope="DEFAULT")
        time.sleep(0.02)

        # Verify that even though the limits response sleeps for 0.1s, the decom thread is not blocked
        self.assertLess(self.dm.metric.data["decom_duration_seconds"]["value"], 0.02)

    def test_constructor_handles_disabled_limits_during_sync_system(self):
        # Regression: limits_response_queue must be initialized before the
        # limits_change_callback is registered. LimitsEventTopic.sync_system
        # (called from __init__) calls System.limits.disable on items persisted
        # as disabled, which fires the callback - which writes to the queue.
        self.dm.shutdown()
        self.dm_thread.join()

        class NoOpLimitsResponse(LimitsResponse):
            def call(self, packet, item, old_limits_state):
                # Simple stub to test the callback
                pass

        packet = System.telemetry.packet("INST", "HEALTH_STATUS")
        temp1 = packet.get_item("TEMP1")
        temp1.limits.response = NoOpLimitsResponse()
        # Disabling only fires the callback when the item has a limits state to clear
        temp1.limits.state = "RED_LOW"

        Store.hset(
            "DEFAULT__current_limits_settings",
            "INST__HEALTH_STATUS__TEMP1",
            json.dumps(
                {
                    "enabled": False,
                    "persistence_setting": 1,
                    "DEFAULT": {
                        "red_low": -80.0,
                        "yellow_low": -70.0,
                        "yellow_high": 60.0,
                        "red_high": 80.0,
                    },
                }
            ),
        )

        # Before the fix this raised AttributeError: 'DecomMicroservice'
        # object has no attribute 'limits_response_queue'.
        self.dm = DecomMicroservice("DEFAULT__DECOM__INST_INT")
        self.assertEqual(self.dm.limits_response_queue.qsize(), 1)
        # Restart the run thread so tearDown can shut it down cleanly.
        self.dm_thread = threading.Thread(target=self.dm.run)
        self.dm_thread.start()
        time.sleep(0.01)

    def test_handles_exceptions_in_limits_responses(self):
        class BadLimitsResponse(LimitsResponse):
            def call(self, packet, item, old_limits_state):
                raise RuntimeError("Bad response")

        packet = System.telemetry.packet("INST", "HEALTH_STATUS")
        temp1 = packet.get_item("TEMP1")
        temp1.limits.response = BadLimitsResponse()
        packet.received_time = datetime.now(timezone.utc)
        for stdout in capture_io():
            TelemetryTopic.write_packet(packet, scope="DEFAULT")
            # Wait for async processing to complete with retries for CI reliability
            for _ in range(500):
                time.sleep(0.01)
                if "Bad response" in stdout.getvalue():
                    break
            self.assertIn("INST HEALTH_STATUS TEMP1 Limits Response Exception!", stdout.getvalue())
            self.assertIn("Bad response", stdout.getvalue())

        self.assertEqual(
            self.dm.limits_response_thread.metric.data["limits_response_error_total"]["value"],
            1,
        )

    def test_defaults_stored_limits_mode_to_process(self):
        self.assertEqual(self.dm.stored_limits_mode, "PROCESS")


class TestDecomMicroserviceStoredLimitsMode(unittest.TestCase):
    """Tests for the STORED_LIMITS_MODE target setting."""

    def _start_decom_with_mode(self, mode):
        redis = mock_redis(self)
        setup_system()

        orig_xread = redis.xread

        def xread_side_effect(*args, **kwargs):
            if "block" in kwargs:
                kwargs.pop("block")
            result = None
            with contextlib.suppress(Exception):
                result = orig_xread(*args, **kwargs)
            if result and len(result) == 0:
                time.sleep(0.01)
            return result

        redis.xread = Mock()
        redis.xread.side_effect = xread_side_effect

        # Create the target model. Python TargetModel doesn't override as_json, so
        # stored_limits_mode isn't persisted by create(). We manually update the
        # Redis hash to include it, mirroring what Ruby's as_json would store.
        model = TargetModel(name="INST", stored_limits_mode=mode, scope="DEFAULT")
        model.create()
        existing = json.loads(Store.hget("DEFAULT__openc3_targets", "INST"))
        existing["stored_limits_mode"] = mode
        Store.hset("DEFAULT__openc3_targets", "INST", json.dumps(existing))

        model = TargetModel(name="SYSTEM", scope="DEFAULT")
        model.create()
        model = MicroserviceModel(
            "DEFAULT__DECOM__INST_INT",
            scope="DEFAULT",
            topics=["DEFAULT__TELEMETRY__{INST}__HEALTH_STATUS"],
            target_names=["INST"],
        )
        model.create()

        with patch("openc3.microservices.microservice.System"):
            self.dm = DecomMicroservice("DEFAULT__DECOM__INST_INT")
        self.dm_thread = threading.Thread(target=self.dm.run)
        self.dm_thread.start()
        wait_for_first_topic_read(redis, self.dm_thread)

    def tearDown(self):
        if hasattr(self, "dm"):
            self.dm.shutdown()
            self.dm_thread.join()

    def test_loads_stored_limits_mode_from_target_model(self):
        self._start_decom_with_mode("DISABLE")
        self.assertEqual(self.dm.stored_limits_mode, "DISABLE")

    @patch("openc3.system.system.System.limits_set")
    def test_log_mode_logs_but_skips_reactions_for_stored_packets(self, limits_set):
        limits_set.return_value = "DEFAULT"
        self._start_decom_with_mode("LOG")

        class TrackingLimitsResponse(LimitsResponse):
            called = False

            def call(self, packet, item, old_limits_state):
                TrackingLimitsResponse.called = True

        TrackingLimitsResponse.called = False
        packet = System.telemetry.packet("INST", "HEALTH_STATUS")
        temp1 = packet.get_item("TEMP1")
        temp1.limits.response = TrackingLimitsResponse()
        packet.received_time = datetime.now(timezone.utc)
        packet.stored = True

        for stdout in capture_io():
            TelemetryTopic.write_packet(packet, scope="DEFAULT")
            for _ in range(500):
                time.sleep(0.01)
                if "RED_LOW" in stdout.getvalue():
                    break
            # Limits changes are still logged
            self.assertIn("INST HEALTH_STATUS TEMP1", stdout.getvalue())
            self.assertIn("RED_LOW", stdout.getvalue())

        # Limits response should NOT be called
        self.assertFalse(TrackingLimitsResponse.called)

        # Events are published but current_limits is NOT updated
        out = LimitsEventTopic.out_of_limits(scope="DEFAULT")
        self.assertEqual(len(out), 0)

    @patch("openc3.system.system.System.limits_set")
    def test_disable_mode_skips_limits_for_stored_packets(self, limits_set):
        limits_set.return_value = "DEFAULT"
        self._start_decom_with_mode("DISABLE")

        packet = System.telemetry.packet("INST", "HEALTH_STATUS")
        packet.received_time = datetime.now(timezone.utc)
        packet.stored = True

        for stdout in capture_io():
            TelemetryTopic.write_packet(packet, scope="DEFAULT")
            time.sleep(0.1)
            # No limits change messages should be logged
            self.assertNotIn("RED_LOW", stdout.getvalue())
            self.assertNotIn("YELLOW", stdout.getvalue())

        # No limits events
        events = LimitsEventTopic.read(0, scope="DEFAULT")
        self.assertEqual(len(events), 0)

        # current_limits not updated
        out = LimitsEventTopic.out_of_limits(scope="DEFAULT")
        self.assertEqual(len(out), 0)


# INST is installed on db_shard 1 and so is its decom microservice. Raw
# telemetry, decom requests and their results all stay on db_shard 1.
class TestDecomMicroserviceSharingAProcess(unittest.TestCase):
    """Decom microservices in one PYMULTIGROUP process share System"""

    def setUp(self):
        mock_redis(self)
        setup_system()
        self.decoms = {}
        for target_name in ("INST", "SYSTEM"):
            TargetModel(name=target_name, scope="DEFAULT").create()
            MicroserviceModel(
                f"DEFAULT__DECOM__{target_name}",
                scope="DEFAULT",
                topics=[f"DEFAULT__TELEMETRY__{{{target_name}}}__HEALTH_STATUS"],
                target_names=[target_name],
            ).create()

    def start(self):
        for target_name in ("INST", "SYSTEM"):
            with patch("openc3.microservices.microservice.System"):
                self.decoms[target_name] = DecomMicroservice(f"DEFAULT__DECOM__{target_name}")

    def tearDown(self):
        for decom in self.decoms.values():
            decom.shutdown()

    def test_gets_limits_changes_for_its_own_target_only(self):
        self.start()
        for target_name, decom in self.decoms.items():
            for packet in System.telemetry.packets(target_name).values():
                self.assertIs(packet.limits_change_callback.__self__, decom)

    def test_applies_limits_events_to_its_own_targets_only(self):
        self.start()
        self.assertEqual(list(self.decoms["INST"].limits_telemetry.keys()), ["INST"])
        self.assertEqual(list(self.decoms["SYSTEM"].limits_telemetry.keys()), ["SYSTEM"])

    def test_reports_a_persisted_limits_disable_once_not_once_per_decom(self):
        # Each decom syncing every target would disable the item, and run its
        # target's limits change callback, once per decom. Give it a state so
        # the disable is reported (disabling an item with no state isn't).
        System.telemetry.packet("INST", "HEALTH_STATUS").get_item("TEMP1").limits.state = "GREEN"
        Store.hset("DEFAULT__current_limits_settings", "INST__HEALTH_STATUS__TEMP1", json.dumps({"enabled": False}))
        self.start()
        disabled = [
            event
            for _, event in LimitsEventTopic.read(0, scope="DEFAULT")
            if event["type"] == "LIMITS_CHANGE" and event["target_name"] == "INST" and event["item_name"] == "TEMP1"
        ]
        self.assertEqual(len(disabled), 1)
        self.assertFalse(System.telemetry.packet("INST", "HEALTH_STATUS").get_item("TEMP1").limits.enabled)


class TestDecomMicroserviceMultipleDbShards(unittest.TestCase):
    @patch("openc3.system.system.System.limits_set")
    @patch("openc3.microservices.microservice.System")
    def setUp(self, _system, limits_set):
        mock_redis(self)
        setup_system(db_shards={"INST": 1})
        limits_set.return_value = "DEFAULT"
        self.shard0 = shard_redis(0)
        self.shard1 = shard_redis(1)

        # Don't block on reads so shutdown doesn't wait out the read timeout
        orig_xread = self.shard1.xread

        def xread_side_effect(*args, **kwargs):
            kwargs.pop("block", None)
            result = orig_xread(*args, **kwargs)
            if not result:
                time.sleep(0.01)
            return result

        self.shard1.xread = Mock(side_effect=xread_side_effect)

        MicroserviceModel(
            "DEFAULT__DECOM__INST",
            scope="DEFAULT",
            topics=["DEFAULT__TELEMETRY__{INST}__HEALTH_STATUS"],
            target_names=["INST"],
            db_shard=1,
        ).create()
        self.dm = DecomMicroservice("DEFAULT__DECOM__INST")
        self.dm_thread = threading.Thread(target=self.dm.run)
        self.dm_thread.start()
        wait_for_first_topic_read(self.shard1, self.dm_thread)

    def tearDown(self):
        self.dm.shutdown()
        self.dm_thread.join()

    def test_decommutates_telemetry_on_the_target_db_shard(self):
        packet = System.telemetry.packet("INST", "HEALTH_STATUS")
        packet.received_time = datetime.now(timezone.utc)
        TelemetryTopic.write_packet(packet, scope="DEFAULT")
        wait_for(lambda: self.shard1.exists("DEFAULT__DECOM__{INST}__HEALTH_STATUS"))
        self.assertEqual(self.shard1.xlen("DEFAULT__DECOM__{INST}__HEALTH_STATUS"), 1)
        self.assertFalse(self.shard0.exists("DEFAULT__DECOM__{INST}__HEALTH_STATUS"))
        self.assertEqual(tlm("INST HEALTH_STATUS TEMP1"), -100.0)

    def test_reads_microservice_commands_from_its_db_shard(self):
        # TargetModel.dynamic_update adds topics through the microservice topic on its db_shard
        Topic.write_topic(
            "MICROSERVICE__DEFAULT__DECOM__INST",
            {"command": "ADD_TOPICS", "topics": json.dumps(["DEFAULT__TELEMETRY__{INST}__ADCS"])},
            db_shard=1,
        )
        wait_for(lambda: "DEFAULT__TELEMETRY__{INST}__ADCS" in self.dm.topics)
        self.assertIn("DEFAULT__TELEMETRY__{INST}__ADCS", self.dm.topics)

        # Handled commands are trimmed from the microservice topic on its db_shard
        msg_id = Topic.write_topic("MICROSERVICE__DEFAULT__DECOM__INST", {"command": "OTHER"}, db_shard=1)
        original_trim = Topic.trim_topic
        # Approximate trimming may leave a short stream untouched, so trim exactly
        with patch.object(
            Topic,
            "trim_topic",
            side_effect=lambda topic, minid, approximate=True, limit=0, db_shard=0: original_trim(
                topic, minid, False, limit, db_shard=db_shard
            ),
        ):
            self.dm.microservice_cmd("MICROSERVICE__DEFAULT__DECOM__INST", msg_id.decode(), {}, None)
        self.assertEqual(self.shard1.xlen("MICROSERVICE__DEFAULT__DECOM__INST"), 1)

    def test_builds_commands_on_the_target_db_shard(self):
        command = DecomInterfaceTopic.build_cmd("INST", "ABORT", {}, True, False, timeout=2, scope="DEFAULT")
        self.assertEqual(command["packet_name"], "ABORT")
        self.assertEqual(self.shard1.xlen("{DEFAULT__ACKCMD}TARGET__INST"), 1)
        self.assertFalse(self.shard0.exists("{DEFAULT__ACKCMD}TARGET__INST"))

    def test_gets_the_tlm_buffer_on_the_target_db_shard(self):
        msg_hash = DecomInterfaceTopic.get_tlm_buffer("INST", "HEALTH_STATUS", timeout=2, scope="DEFAULT")
        self.assertEqual(msg_hash["packet_name"], "HEALTH_STATUS")
        self.assertEqual(self.shard1.xlen("{DEFAULT__ACKCMD}TARGET__INST"), 1)
        self.assertFalse(self.shard0.exists("{DEFAULT__ACKCMD}TARGET__INST"))

    def test_acks_injected_telemetry_on_the_target_db_shard(self):
        # DecomInterfaceTopic.inject_tlm waits for the ack on the target db_shard
        handle_inject_tlm_with_ack(
            json.dumps({"target_name": "INST", "packet_name": "HEALTH_STATUS", "item_hash": None, "type": "RAW"}),
            "1-0",
            "DEFAULT",
        )
        self.assertEqual(self.shard1.xlen("{DEFAULT__ACKCMD}TARGET__INST"), 1)
        self.assertFalse(self.shard0.exists("{DEFAULT__ACKCMD}TARGET__INST"))
        # The injected packet itself goes to the target db_shard
        self.assertEqual(self.shard1.xlen("DEFAULT__TELEMETRY__{INST}__HEALTH_STATUS"), 1)
