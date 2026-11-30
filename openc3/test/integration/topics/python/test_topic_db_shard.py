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

"""Topic routing against two real Valkey servers (db_shard 0 and 1). The unit
test mocks can give each db_shard its own FakeValkey but it doesn't block in
XREAD, so the multi db_shard read timing is only tested here.

Matches ruby/topic_db_shard_spec.rb.
"""

import threading
import time

import pytest
import topics_harness as harness
from topics_harness import InterfaceTopic, TelemetryTopic, Topic


pytestmark = pytest.mark.skipif(not harness.available(), reason="Valkey servers not running (see README)")
routes_by_name = pytest.mark.skipif(not harness.ROUTES_BY_NAME, reason="Topic doesn't route by name in this version")


@pytest.fixture(autouse=True, scope="module")
def connect():
    harness.connect()


@pytest.fixture(autouse=True)
def setup():
    harness.reset()
    harness.add_target("INST", 1)
    harness.add_target("SYSTEM", 0)
    harness.add_interface("INST_INT", 1)


def test_writes_telemetry_to_the_target_db_shard():
    TelemetryTopic.write_packet(harness.packet("INST", "HEALTH_STATUS"), scope="DEFAULT")
    TelemetryTopic.write_packet(harness.packet("SYSTEM", "META"), scope="DEFAULT")
    assert harness.store(1).xlen("DEFAULT__TELEMETRY__{INST}__HEALTH_STATUS") == 1
    assert harness.store(0).exists("DEFAULT__TELEMETRY__{INST}__HEALTH_STATUS") == 0
    assert harness.store(0).xlen("DEFAULT__TELEMETRY__{SYSTEM}__META") == 1


def test_sends_commands_to_targets_on_both_db_shards_and_gets_their_acks():
    # The interface is on db_shard 1 with a target on each db_shard
    thread, received = harness.start_interface("INST_INT", ["INST", "SYSTEM"], 1)
    try:
        harness.send_command("INST", "ABORT")
        harness.send_command("SYSTEM", "STARTLOGGING")
        InterfaceTopic.connect_interface("INST_INT", scope="DEFAULT")
        messages = [received.get(timeout=5) for _ in range(3)]
    finally:
        harness.stop_interface(thread)
    assert messages == [
        ("{DEFAULT__CMD}TARGET__INST", "ABORT"),
        ("{DEFAULT__CMD}TARGET__SYSTEM", "STARTLOGGING"),
        ("{DEFAULT__CMD}INTERFACE__INST_INT", None),
    ]
    assert harness.store(1).xlen("{DEFAULT__CMD}TARGET__INST") == 1
    assert harness.store(1).xlen("{DEFAULT__ACKCMD}TARGET__INST") == 1
    assert harness.store(0).xlen("{DEFAULT__CMD}TARGET__SYSTEM") == 1
    assert harness.store(0).xlen("{DEFAULT__ACKCMD}TARGET__SYSTEM") == 1
    assert harness.store(1).xlen("{DEFAULT__CMD}INTERFACE__INST_INT") == 1
    assert harness.store(0).exists("{DEFAULT__CMD}INTERFACE__INST_INT") == 0


@routes_by_name
def test_reads_topics_from_several_db_shards_in_one_call():
    topics = ["DEFAULT__DECOM__{SYSTEM}__META", "DEFAULT__DECOM__{INST}__HEALTH_STATUS"]
    Topic.update_topic_offsets(topics)
    Topic.write_topic(topics[0], {"a": "0"})
    Topic.write_topic(topics[1], {"a": "1"})
    assert harness.store(1).xlen(topics[1]) == 1
    messages = [(topic, msg_hash[b"a"]) for topic, _, msg_hash, _ in Topic.read_topics(topics, None, 200)]
    assert messages == [(topics[0], b"0"), (topics[1], b"1")]


@routes_by_name
def test_doesnt_skip_a_message_which_arrives_on_one_db_shard_while_blocked_on_another():
    # Regression: each db_shard's starting offsets were taken only when it was
    # first read so a message written while blocked on another db_shard was skipped
    topics = ["DEFAULT__DECOM__{SYSTEM}__META", "DEFAULT__DECOM__{INST}__HEALTH_STATUS"]

    def write():
        time.sleep(0.2)  # While the read blocks on db_shard 0
        Topic.write_topic(topics[1], {"a": "1"})

    writer = threading.Thread(target=write)
    writer.start()
    messages = [(topic, msg_hash[b"a"]) for topic, _, msg_hash, _ in Topic.read_topics(topics, None, 1000)]
    writer.join()
    assert messages == [(topics[1], b"1")]
