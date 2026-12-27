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
import json
import time
import unittest
from unittest.mock import MagicMock, patch

from openc3.system.system import System
from openc3.top_level import CriticalCmdError
from openc3.topics.command_topic import CommandTopic
from openc3.utilities.json import JsonDecoder
from test.test_helper import ack_next_message, mock_redis, setup_system, shard_redis


class TestCommandTopic(unittest.TestCase):
    def setUp(self):
        mock_redis(self)
        self.captured = {}

        def fake_write_topic(topic, msg_hash, *_args, minid=None, **_kwargs):
            self.captured["topic"] = topic
            self.captured["msg_hash"] = msg_hash
            self.captured["minid"] = minid

        self.store_instance = MagicMock()
        self.store_instance.write_topic.side_effect = fake_write_topic

        instance_patch = patch(
            "openc3.topics.topic.EphemeralStoreQueued.instance",
            return_value=self.store_instance,
        )
        instance_patch.start()
        self.addCleanup(instance_patch.stop)

        shard_patch = patch(
            "openc3.utilities.db_shard_resolver.DbShardResolver.for_target",
            return_value=0,
        )
        shard_patch.start()
        self.addCleanup(shard_patch.stop)

    def _make_packet(self, extra=None):
        packet = MagicMock()
        packet.target_name = "TARGET"
        packet.packet_name = "COMMAND"
        packet.packet_time = datetime.datetime.now()
        packet.received_time = datetime.datetime.now()
        packet.received_count = 1
        packet.stored = False
        packet.buffer_no_copy.return_value = b"\x01\x02\x03\x04"
        packet.extra = extra
        return packet

    def test_writes_to_correct_topic(self):
        CommandTopic.write_packet(self._make_packet(), scope="DEFAULT")
        self.assertEqual(self.captured["topic"], "DEFAULT__COMMAND__{TARGET}__COMMAND")
        msg_hash = self.captured["msg_hash"]
        self.assertEqual(msg_hash["target_name"], "TARGET")
        self.assertEqual(msg_hash["packet_name"], "COMMAND")
        self.assertEqual(msg_hash["received_count"], 1)
        self.assertEqual(msg_hash["buffer"], b"\x01\x02\x03\x04")
        # Safety cap is at least two default log cycles plus the cleanup delay
        self.assertLessEqual(int(self.captured["minid"]), int(time.time() * 1000) - 1320000)

    def test_writes_stored_as_lowercase_like_ruby(self):
        for stored, expected in [(True, "true"), (False, "false")]:
            packet = self._make_packet()
            packet.stored = stored
            CommandTopic.write_packet(packet, scope="DEFAULT")
            self.assertEqual(self.captured["msg_hash"]["stored"], expected)

    def test_includes_extra_when_set(self):
        extra = {"foo": "bar", "count": 42}
        CommandTopic.write_packet(self._make_packet(extra=extra), scope="DEFAULT")
        self.assertIn("extra", self.captured["msg_hash"])
        self.assertEqual(json.loads(self.captured["msg_hash"]["extra"]), extra)

    def test_encodes_binary_extra(self):
        extra = {"data": b"\xff"}
        CommandTopic.write_packet(self._make_packet(extra=extra), scope="DEFAULT")
        self.assertEqual(json.loads(self.captured["msg_hash"]["extra"], cls=JsonDecoder), extra)

    def test_omits_extra_when_none(self):
        CommandTopic.write_packet(self._make_packet(extra=None), scope="DEFAULT")
        self.assertNotIn("extra", self.captured["msg_hash"])

    def test_omits_extra_when_empty_dict(self):
        # Falsy extra (empty dict) should not produce an extra field
        CommandTopic.write_packet(self._make_packet(extra={}), scope="DEFAULT")
        self.assertNotIn("extra", self.captured["msg_hash"])


class TestCriticalCmdError(unittest.TestCase):
    def test_shows_the_command_an_ontology_command_will_be_sent_as(self) -> None:
        display = 'cmd("INST LAMP_ON") sent as cmd("INST POWER")'
        for result, cmd_string in [
            ("CriticalCmdError\nabc-123", 'cmd("INST LAMP_ON")'),
            (f"CriticalCmdError\nabc-123\n{display}", display),
        ]:
            command = {
                "target_name": "INST",
                "cmd_name": "LAMP_ON",
                "cmd_params": "{}",
                "cmd_string": 'cmd("INST LAMP_ON")',
            }
            msg_hash = {b"result": result.encode()}
            with self.assertRaises(CriticalCmdError) as raised:
                CommandTopic.raise_critical_cmd_error(msg_hash, command)
            self.assertEqual(raised.exception.uuid, "abc-123")
            self.assertEqual(raised.exception.command["cmd_string"], cmd_string)


# INST is installed on db_shard 1 while SYSTEM stays on db_shard 0
class TestCommandTopicMultipleDbShards(unittest.TestCase):
    def setUp(self):
        mock_redis(self)
        setup_system(db_shards={"INST": 1})
        self.shard0 = shard_redis(0)
        self.shard1 = shard_redis(1)

    def command(self, target_name="INST"):
        return {"target_name": target_name, "cmd_name": "ABORT", "cmd_params": {}}

    def test_write_packet_writes_to_the_target_db_shard(self):
        packet = System.commands.packet("INST", "ABORT")
        packet.received_time = datetime.datetime.now(datetime.UTC)
        CommandTopic.write_packet(packet, scope="DEFAULT")
        self.assertEqual(self.shard1.xlen("DEFAULT__COMMAND__{INST}__ABORT"), 1)
        self.assertFalse(self.shard0.exists("DEFAULT__COMMAND__{INST}__ABORT"))

    def test_send_command_without_ack_writes_to_the_target_db_shard(self):
        CommandTopic.send_command(self.command(), timeout=0, scope="DEFAULT")
        self.assertEqual(self.shard1.xlen("{DEFAULT__CMD}TARGET__INST"), 1)
        self.assertFalse(self.shard0.exists("{DEFAULT__CMD}TARGET__INST"))

    def test_send_command_reads_the_ack_from_the_target_db_shard(self):
        responder = ack_next_message(self.shard1, "{DEFAULT__CMD}TARGET__INST", "{DEFAULT__ACKCMD}TARGET__INST")
        command = CommandTopic.send_command(self.command(), timeout=2, scope="DEFAULT")
        responder.join()
        self.assertEqual(command["cmd_name"], "ABORT")
        self.assertFalse(self.shard0.exists("{DEFAULT__CMD}TARGET__INST"))
