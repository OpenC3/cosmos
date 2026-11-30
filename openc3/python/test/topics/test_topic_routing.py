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

# Every db_shard has its own FakeValkey so these verify where data goes.
# Matches spec/topics/topic_db_shard_spec.rb

import json
import queue
import threading
import time
import unittest
from types import SimpleNamespace
from unittest.mock import patch

from openc3.topics.router_topic import RouterTopic
from openc3.topics.topic import Topic
from openc3.utilities.store import EphemeralStore, Store
from test.test_helper import mock_redis, mock_redis_db_shards, set_target_db_shard, setup_system


TLM0 = "DEFAULT__DECOM__{SYSTEM}__PKT"
TLM1 = "DEFAULT__DECOM__{INST}__PKT"
TLM2 = "DEFAULT__DECOM__{INST2}__PKT"


def shard(db_shard):
    return EphemeralStore.instance(db_shard=db_shard)


def text(value):
    return value.decode() if isinstance(value, bytes) else value


class TestTopicDbShardRouting(unittest.TestCase):
    def setUp(self):
        mock_redis_db_shards(self)
        set_target_db_shard("INST", 1)
        set_target_db_shard("INST2", 2)

    def test_write_topic_writes_to_the_db_shard_the_topic_routes_to(self):
        Topic.write_topic(TLM1, {"a": 1})
        Topic.write_topic(TLM0, {"a": 1})
        self.assertEqual(shard(1).xlen(TLM1), 1)
        self.assertEqual(shard(0).exists(TLM1), 0)
        self.assertEqual(shard(0).xlen(TLM0), 1)

    def test_write_topic_writes_to_an_explicit_db_shard(self):
        Topic.write_topic(TLM1, {"a": 1}, db_shard=2)
        self.assertEqual(shard(2).xlen(TLM1), 1)
        self.assertEqual(shard(1).exists(TLM1), 0)

    def test_write_topic_writes_queued_through_the_db_shards_ephemeral_store_queued(self):
        with patch("openc3.topics.topic.EphemeralStoreQueued.instance") as instance:
            Topic.write_topic(TLM1, {"a": 1}, "5-0", minid="1-0", queued=True)
        instance.assert_called_once_with(db_shard=1)
        instance.return_value.write_topic.assert_called_once_with(TLM1, {"a": 1}, "5-0", None, True, minid="1-0")

    def test_single_topic_methods_route_to_the_topics_db_shard(self):
        msg_id = shard(1).write_topic(TLM1, {"received_count": 7}).decode()
        # Some of these return the id as bytes and some as str
        self.assertEqual(text(Topic.get_newest_message(TLM1)[0]), msg_id)
        self.assertEqual(text(Topic.get_oldest_message(TLM1)[0]), msg_id)
        self.assertEqual(text(Topic.get_last_offset(TLM1)), msg_id)
        self.assertEqual(Topic.get_cnt(TLM1), 7)
        # Routed through the TopicMeta delegation
        self.assertEqual(text(Topic.xrevrange(TLM1, count=1)[0][0]), msg_id)
        with patch.object(shard(1), "trim_topic") as trim:
            Topic.trim_topic(TLM1, "9-0", False)
        trim.assert_called_once_with(TLM1, "9-0", False, limit=0)

    def test_delegation_uses_db_shard_0_for_calls_which_arent_for_a_routed_topic(self):
        shard(0).write_topic("OPENC3__SYSTEM__EVENTS", {"a": 1})
        self.assertEqual(Topic.xlen("OPENC3__SYSTEM__EVENTS"), 1)

    def test_clear_topics_clears_each_topic_on_its_own_db_shard(self):
        shard(1).write_topic(TLM1, {"a": 1})
        shard(3).write_topic("OPENC3__SYSTEM__EVENTS", {"a": 1})
        shard(0).write_topic("OPENC3__SYSTEM__EVENTS", {"a": 1})
        Topic.clear_topics([TLM1, "OPENC3__SYSTEM__EVENTS"], non_target_db_shard=3)
        self.assertEqual(shard(1).xlen(TLM1), 0)
        self.assertEqual(shard(3).xlen("OPENC3__SYSTEM__EVENTS"), 0)
        self.assertEqual(shard(0).xlen("OPENC3__SYSTEM__EVENTS"), 1)

    def test_update_topic_offsets_returns_the_offsets_of_topics_on_several_db_shards_in_order(self):
        id1 = shard(1).write_topic(TLM1, {"a": 1}).decode()
        id2 = shard(2).write_topic(TLM2, {"a": 1}).decode()
        self.assertEqual(Topic.update_topic_offsets([TLM2, TLM0, TLM1]), [id2, "0-0", id1])

    def test_read_topics_reads_topics_on_one_db_shard_with_one_read(self):
        with (
            patch.object(shard(0), "read_topics") as read0,
            patch.object(shard(2), "read_topics") as read2,
            patch.object(shard(1), "read_topics", return_value=iter([])) as read1,
        ):
            list(Topic.read_topics([TLM1]))
        read1.assert_called_once_with([TLM1], None, 1000, None)
        read0.assert_not_called()
        read2.assert_not_called()

    def test_read_topics_reads_every_topic_from_an_explicit_db_shard(self):
        with (
            patch.object(shard(1), "read_topics") as read1,
            patch.object(shard(2), "read_topics", return_value=iter([])) as read2,
        ):
            list(Topic.read_topics([TLM1, TLM0], None, 300, 5, db_shard=2))
        read2.assert_called_once_with([TLM1, TLM0], None, 300, 5)
        read1.assert_not_called()

    def test_read_topics_reads_each_db_shard_splitting_the_timeout(self):
        offsets = Topic.update_topic_offsets([TLM0, TLM1, TLM2])
        id0 = shard(0).write_topic(TLM0, {"a": 0}).decode()
        id1 = shard(1).write_topic(TLM1, {"a": 1}).decode()
        id2 = shard(2).write_topic(TLM2, {"a": 2}).decode()
        timeouts = []
        for db_shard in (0, 1, 2):
            original = shard(db_shard).read_topics

            def read_topics(topics, offsets, timeout_ms, count, original=original):
                timeouts.append(timeout_ms)
                return original(topics, offsets, timeout_ms, count)

            patcher = patch.object(shard(db_shard), "read_topics", side_effect=read_topics)
            patcher.start()
            self.addCleanup(patcher.stop)
        messages = [
            (topic, msg_id, msg_hash[b"a"])
            for topic, msg_id, msg_hash, _ in Topic.read_topics([TLM0, TLM1, TLM2], offsets)
        ]
        self.assertEqual(messages, [(TLM0, id0, b"0"), (TLM1, id1, b"1"), (TLM2, id2, b"2")])
        self.assertEqual(timeouts, [333, 333, 333])

    def test_read_topics_reads_non_target_topics_from_non_target_db_shard(self):
        msg_id = shard(3).write_topic("OPENC3__SYSTEM__EVENTS", {"a": 1}).decode()
        messages = [
            (topic, mid)
            for topic, mid, _, _ in Topic.read_topics(["OPENC3__SYSTEM__EVENTS"], ["0-0"], None, non_target_db_shard=3)
        ]
        self.assertEqual(messages, [("OPENC3__SYSTEM__EVENTS", msg_id)])

    def test_read_topics_takes_every_db_shards_offsets_before_waiting_on_any_of_them(self):
        # Regression: each db_shard's starting offsets were taken only when it was
        # first read so a message written while blocked on another db_shard was skipped
        original = shard(0).read_topics
        written = {}

        def read_topics(*args):
            # Arrives on db_shard 1 while waiting on db_shard 0
            written["id"] = shard(1).write_topic(TLM1, {"a": 1}).decode()
            return original(*args)

        with patch.object(shard(0), "read_topics", side_effect=read_topics):
            messages = [(topic, msg_id) for topic, msg_id, _, _ in Topic.read_topics([TLM0, TLM1], None, 200)]
        self.assertEqual(messages, [(TLM1, written["id"])])

    def test_write_ack_writes_the_ack_to_the_db_shard_of_the_command_topic(self):
        Store.instance(db_shard=0).hset("DEFAULT__openc3_interfaces", "INST_INT", json.dumps({"db_shard": 2}))
        Topic.write_ack("{DEFAULT__CMD}TARGET__INST", "SUCCESS", "1-0")
        Topic.write_ack("{DEFAULT__CMD}INTERFACE__INST_INT", "SUCCESS", "1-0")
        # A microservice passes its own db_shard so its acks don't need a lookup
        Topic.write_ack("{DEFAULT__CMD}INTERFACE__OTHER_INT", "SUCCESS", "1-0", non_target_db_shard=3)
        Topic.write_ack("{DEFAULT__CMD}TARGET__INST2", "SUCCESS", "1-0", non_target_db_shard=3)
        self.assertEqual(shard(1).xlen("{DEFAULT__ACKCMD}TARGET__INST"), 1)
        self.assertEqual(shard(2).xlen("{DEFAULT__ACKCMD}INTERFACE__INST_INT"), 1)
        self.assertEqual(shard(3).xlen("{DEFAULT__ACKCMD}INTERFACE__OTHER_INT"), 1)
        self.assertEqual(shard(2).xlen("{DEFAULT__ACKCMD}TARGET__INST2"), 1)


class TestRouterTopicMultipleDbShards(unittest.TestCase):
    def setUp(self):
        mock_redis(self)
        # INST is installed on db_shard 1 while SYSTEM stays on db_shard 0
        setup_system(db_shards={"INST": 1})
        Store.instance(db_shard=0).hset("DEFAULT__openc3_routers", "ROUTE", json.dumps({"db_shard": 2}))

    def test_receives_telemetry_from_the_targets_db_shard_and_commands_from_the_routers(self):
        router = SimpleNamespace(name="ROUTE", tlm_target_names=["INST"])
        received = queue.Queue()
        stop = threading.Event()

        def receive():
            generator = RouterTopic.receive_telemetry(router, scope="DEFAULT", db_shard=2)
            result = None
            while not stop.is_set():
                topic, _, msg_hash, _ = generator.send(result)
                received.put(topic)
                result = "SUCCESS"

        thread = threading.Thread(target=receive, daemon=True)
        thread.start()
        time.sleep(0.1)  # Allow the thread to start reading
        shard(1).write_topic("DEFAULT__TELEMETRY__{INST}__HEALTH_STATUS", {"a": "tlm"})
        RouterTopic.connect_router("ROUTE", scope="DEFAULT")
        topics = {received.get(timeout=3), received.get(timeout=3)}
        # The generator only acks when it's resumed with the result so keep the
        # reader running until the ack is written
        deadline = time.time() + 3
        while shard(2).exists("{DEFAULT__ACKCMD}ROUTER__ROUTE") == 0 and time.time() < deadline:
            time.sleep(0.01)
        stop.set()
        self.assertEqual(topics, {"DEFAULT__TELEMETRY__{INST}__HEALTH_STATUS", "{DEFAULT__CMD}ROUTER__ROUTE"})
        self.assertEqual(shard(2).xlen("{DEFAULT__CMD}ROUTER__ROUTE"), 1)
        self.assertEqual(shard(0).exists("{DEFAULT__CMD}ROUTER__ROUTE"), 0)
        # Only router commands are acked, on the router's db_shard
        self.assertEqual(shard(2).xlen("{DEFAULT__ACKCMD}ROUTER__ROUTE"), 1)
