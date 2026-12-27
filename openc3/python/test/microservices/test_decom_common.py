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
import threading
import time
import unittest
from datetime import UTC, datetime, timedelta
from typing import Any
from unittest.mock import Mock, patch

from openc3.microservices.decom_common import publish_ontology_packets
from openc3.models.cvt_model import CvtModel
from openc3.models.target_model import TargetModel
from openc3.packets.ontology_mapping import OntologyMapping
from openc3.system.system import System
from openc3.topics.telemetry_decom_topic import TelemetryDecomTopic
from test.test_helper import mock_redis, setup_system, shard_redis


PAD = """
TELEMETRY INST PAD_STATE BIG_ENDIAN "Pad"
  APPEND_ITEM X 32 FLOAT "X"
    UNITS Volts V
  APPEND_ITEM OTHER 32 FLOAT "Other"
  ONTOLOGY PAD 1.0 STATE
  MAP_TLM HEALTH_STATUS
    MAP_ITEM X TEMP1
"""


def load_pad(text: str = PAD) -> None:
    with tempfile.TemporaryDirectory() as folder:
        filename = os.path.join(folder, "ontology.txt")
        with open(filename, "w") as file:
            file.write(text)
        System.telemetry.config.process_file(filename, "INST")


class TestPublishOntologyPackets(unittest.TestCase):
    def setUp(self):
        self.redis = mock_redis(self)
        setup_system()
        load_pad()
        self.logger = Mock()
        self.errors: list[str] = []
        self.source = System.telemetry.packet("INST", "HEALTH_STATUS")
        self.source.received_time = datetime.now(UTC)
        self.source.stored = False
        self.source.write("TEMP1", 0, "RAW")

    def publish(self, **kwargs: Any) -> int:
        options: dict[str, Any] = {"include_limits_states": True, "queued": False, **kwargs}
        return publish_ontology_packets(
            self.source,
            scope="DEFAULT",
            target_names=["INST"],
            logger=self.logger,
            name="TEST",
            error_callback=lambda error: self.errors.append(str(error)),
            **options,
        )

    def test_publishes_them_with_their_own_values(self):
        self.assertEqual(self.publish(), 1)
        pad = CvtModel.get("INST", "PAD_STATE", scope="DEFAULT")
        self.assertAlmostEqual(pad["X"], self.source.read("TEMP1"), places=3)
        self.assertTrue(pad["X__F"].endswith(" V"))
        self.assertIsNone(pad["OTHER"])
        _, message = self.redis.xrange("DEFAULT__DECOM__{INST}__PAD_STATE")[-1]
        self.assertEqual(json.loads(message[b"json_data"])["X"], pad["X"])
        # Reading the packet later gives its real values
        packet = System.telemetry.packet("INST", "PAD_STATE")
        self.assertIsNone(packet.missing_items)

    def test_combines_items_from_different_native_packets(self):
        mapping = System.telemetry.ontology_mappings("INST", "HEALTH_STATUS")[0]
        other = OntologyMapping(mapping.packet, mapping.values)
        other.add_item(mapping.packet.get_item("OTHER"), "POSX")
        System.telemetry.config.ontology_mappings["INST"]["ADCS"] = [other]
        self.publish()
        health = self.source
        self.source = System.telemetry.packet("INST", "ADCS")
        self.source.received_time = health.received_time + timedelta(seconds=1)
        self.source.stored = False
        self.source.write("POSX", 1.5)
        self.assertEqual(self.publish(), 1)
        pad = CvtModel.get("INST", "PAD_STATE", scope="DEFAULT")
        self.assertAlmostEqual(pad["X"], health.read("TEMP1"), places=3)
        self.assertAlmostEqual(pad["OTHER"], 1.5, places=3)
        self.assertAlmostEqual(pad["RECEIVED_TIMESECONDS"], self.source.received_time.timestamp(), places=3)

    def test_fills_in_several_instances_from_the_same_native_packet(self):
        load_pad(PAD.replace("PAD_STATE", "PAD_CH2_STATE").replace("STATE\n", "STATE CH2\n").replace("TEMP1", "TEMP2"))
        second = System.telemetry.ontology_mappings("INST", "HEALTH_STATUS")[1]
        self.source.write("TEMP2", 60_000, "RAW")
        self.assertEqual(self.publish(), 2)
        for packet_name, item_name in (("PAD_STATE", "TEMP1"), ("PAD_CH2_STATE", "TEMP2")):
            pad = CvtModel.get("INST", packet_name, scope="DEFAULT")
            self.assertAlmostEqual(pad["X"], self.source.read(item_name), places=3)
            _, message = self.redis.xrange(f"DEFAULT__DECOM__{{INST}}__{packet_name}")[-1]
            self.assertEqual(json.loads(message[b"json_data"])["X"], pad["X"])
        # One which can't be mapped doesn't stop the others
        conversion = Mock()
        conversion.call.return_value = "bad"
        second.add_item(second.packet.get_item("X"), "TEMP2").read_conversion = conversion
        self.assertEqual(self.publish(), 1)
        self.assertEqual(len(self.errors), 1)

    def test_publishes_nothing_for_a_packet_which_isnt_mapped(self):
        self.source = System.telemetry.packet("INST", "ADCS")
        self.assertEqual(self.publish(), 0)

    def test_shows_the_limits_state_of_the_native_item(self):
        self.source.get_item("TEMP1").limits.state = "RED_LOW"
        self.publish()
        self.assertEqual(CvtModel.get("INST", "PAD_STATE", scope="DEFAULT")["X__L"], "RED_LOW")
        self.publish(include_limits_states=False)
        self.assertNotIn("X__L", CvtModel.get("INST", "PAD_STATE", scope="DEFAULT"))

    def test_doesnt_put_stored_packets_in_the_cvt(self):
        self.source.stored = True
        self.publish()
        _, message = self.redis.xrange("DEFAULT__DECOM__{INST}__PAD_STATE")[-1]
        self.assertEqual(message[b"stored"], b"true")
        self.assertIsNone(self.redis.hget("DEFAULT__tlm__INST", "PAD_STATE"))

    def test_counts_them_like_native_packets(self):
        with patch.object(TargetModel, "sync_tlm_packet_counts") as sync:
            self.publish()
        self.assertEqual(sync.call_args.args[0].packet_name, "PAD_STATE")
        self.assertEqual(sync.call_args.args[1], ["INST"])

    def test_logs_once_when_a_mapping_cant_be_applied(self):
        mapping = System.telemetry.ontology_mappings("INST", "HEALTH_STATUS")[0]
        conversion = Mock()
        conversion.call.side_effect = RuntimeError("bad conversion")
        mapping.add_item(mapping.packet.get_item("X"), "TEMP1").read_conversion = conversion
        for _ in range(3):
            self.assertEqual(self.publish(), 0)
        self.assertEqual(self.errors, ["bad conversion"] * 3)
        self.logger.error.assert_called_once_with("TEST: Could not map INST HEALTH_STATUS to PAD_STATE: bad conversion")
        # Works again, then the same error is news
        conversion.call.side_effect = [1.0, RuntimeError("bad conversion")]
        self.assertEqual(self.publish(), 1)
        self.publish()
        self.assertEqual(self.logger.error.call_count, 2)

    def test_doesnt_mix_the_values_of_native_packets_in_different_threads(self):
        mapping = System.telemetry.ontology_mappings("INST", "HEALTH_STATUS")[0]
        other = OntologyMapping(mapping.packet, mapping.values)
        other.add_item(mapping.packet.get_item("X"), "POSX")
        System.telemetry.config.ontology_mappings["INST"]["ADCS"] = [other]
        sources = {"HEALTH_STATUS": "TEMP1", "ADCS": "POSX"}
        expected = {name: System.telemetry.packet("INST", name).read(item) for name, item in sources.items()}
        self.assertNotEqual(*expected.values())
        written = []

        def publish(name):
            for _ in range(20):
                publish_ontology_packets(
                    System.telemetry.packet("INST", name),
                    scope="DEFAULT",
                    target_names=["INST"],
                    logger=self.logger,
                    name=name,
                    include_limits_states=True,
                    queued=False,
                )

        def write_packet(packet, **_kwargs):
            written.append((threading.current_thread().name, packet.read("X")))

        with (
            patch.object(
                TargetModel, "sync_tlm_packet_counts", side_effect=lambda *_args, **_kwargs: time.sleep(0.001)
            ),
            patch.object(TelemetryDecomTopic, "write_packet", side_effect=write_packet),
        ):
            threads = [threading.Thread(target=publish, args=(name,), name=name) for name in sources]
            for thread in threads:
                thread.start()
            for thread in threads:
                thread.join()
        self.assertEqual(len(written), 40)
        for name, value in written:
            self.assertAlmostEqual(value, expected[name], places=3)


class TestPublishOntologyPacketsMultipleDbShards(unittest.TestCase):
    def test_writes_them_to_the_target_db_shard(self):
        mock_redis(self)
        setup_system(db_shards={"INST": 1})
        load_pad()
        source = System.telemetry.packet("INST", "HEALTH_STATUS")
        source.received_time = datetime.now(UTC)
        source.stored = False
        publish_ontology_packets(
            source,
            scope="DEFAULT",
            target_names=["INST"],
            logger=Mock(),
            name="TEST",
            include_limits_states=True,
            queued=False,
        )
        self.assertTrue(shard_redis(1).exists("DEFAULT__DECOM__{INST}__PAD_STATE"))
        self.assertFalse(shard_redis(0).exists("DEFAULT__DECOM__{INST}__PAD_STATE"))
        self.assertIsNotNone(shard_redis(1).hget("DEFAULT__tlm__INST", "PAD_STATE"))
        self.assertIsNone(shard_redis(0).hget("DEFAULT__tlm__INST", "PAD_STATE"))
