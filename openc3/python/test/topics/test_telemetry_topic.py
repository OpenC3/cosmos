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

import datetime
import unittest
from unittest.mock import MagicMock, patch

from openc3.packets.packet import Packet
from openc3.system.system import System
from openc3.topics.telemetry_topic import TelemetryTopic
from test.test_helper import mock_redis, setup_system, shard_redis


class TestTelemetryTopic(unittest.TestCase):
    def setUp(self):
        mock_redis(self)
        shard_patch = patch("openc3.utilities.db_shard_resolver.DbShardResolver.for_target", return_value=3)
        shard_patch.start()
        self.addCleanup(shard_patch.stop)

        self.packet = Packet("TARGET", "PACKET")
        self.packet.received_time = datetime.datetime.now(datetime.timezone.utc)
        self.packet.packet_time = datetime.datetime.now(datetime.timezone.utc)
        self.packet.received_count = 1

    @patch("openc3.topics.telemetry_topic.Topic.write_topic")
    def test_writes_stored_as_lowercase_like_ruby(self, write_topic):
        self.packet.stored = True
        TelemetryTopic.write_packet(self.packet, scope="DEFAULT")
        topic, msg_hash = write_topic.call_args.args
        self.assertEqual(topic, "DEFAULT__TELEMETRY__{TARGET}__PACKET")
        self.assertEqual(msg_hash["stored"], "true")
        self.packet.stored = False
        TelemetryTopic.write_packet(self.packet, scope="DEFAULT")
        self.assertEqual(write_topic.call_args.args[1]["stored"], "false")

    @patch("openc3.topics.topic.EphemeralStoreQueued.instance")
    def test_writes_to_queued_store_for_target_shard(self, instance):
        instance.return_value = MagicMock()
        TelemetryTopic.write_packet(self.packet, queued=True, scope="DEFAULT")
        instance.assert_called_once_with(db_shard=3)
        topic, msg_hash = instance.return_value.write_topic.call_args.args[0:2]
        self.assertEqual(topic, "DEFAULT__TELEMETRY__{TARGET}__PACKET")
        self.assertEqual(msg_hash["target_name"], "TARGET")

    @patch("openc3.topics.topic.EphemeralStore.instance")
    @patch("openc3.topics.topic.EphemeralStoreQueued.instance")
    def test_writes_directly_to_target_shard_when_not_queued(self, queued_instance, instance):
        TelemetryTopic.write_packet(self.packet, scope="DEFAULT")
        queued_instance.assert_not_called()
        instance.assert_called_once_with(db_shard=3)
        self.assertEqual(instance.return_value.write_topic.call_args.args[0], "DEFAULT__TELEMETRY__{TARGET}__PACKET")


# INST is installed on db_shard 1 while SYSTEM stays on db_shard 0
class TestTelemetryTopicMultipleDbShards(unittest.TestCase):
    def setUp(self):
        mock_redis(self)
        setup_system(db_shards={"INST": 1})

    def test_writes_to_the_target_db_shard(self):
        packet = System.telemetry.packet("INST", "HEALTH_STATUS")
        packet.received_time = datetime.datetime.now(datetime.timezone.utc)
        TelemetryTopic.write_packet(packet, scope="DEFAULT")
        TelemetryTopic.write_packet(packet, queued=True, scope="DEFAULT")
        system_packet = System.telemetry.packet("SYSTEM", "LIMITS_CHANGE")
        system_packet.received_time = datetime.datetime.now(datetime.timezone.utc)
        TelemetryTopic.write_packet(system_packet, scope="DEFAULT")

        self.assertEqual(shard_redis(1).xlen("DEFAULT__TELEMETRY__{INST}__HEALTH_STATUS"), 2)
        self.assertFalse(shard_redis(0).exists("DEFAULT__TELEMETRY__{INST}__HEALTH_STATUS"))
        self.assertEqual(shard_redis(0).xlen("DEFAULT__TELEMETRY__{SYSTEM}__LIMITS_CHANGE"), 1)
        self.assertFalse(shard_redis(1).exists("DEFAULT__TELEMETRY__{SYSTEM}__LIMITS_CHANGE"))
