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

"""Connects the openc3 Store and EphemeralStore for db_shard 0 and 1 to the two
Valkey servers in docker-compose.test.yml. Only uses APIs which exist before and
after Topic routed by name so the benchmark can run against any ref.

Matches ruby/topics_harness.rb.
"""

import json
import os
import queue
import socket
import sys
import threading
import time
from datetime import datetime, timezone
from types import SimpleNamespace


sys.path.insert(
    0,
    os.environ.get("OPENC3_TEST_PYTHON") or os.path.join(os.path.dirname(__file__), "..", "..", "..", "..", "python"),
)

# The test servers have no users or passwords. openc3.environment reads these on import.
os.environ.pop("OPENC3_REDIS_USERNAME", None)
os.environ.pop("OPENC3_REDIS_PASSWORD", None)
os.environ["OPENC3_REDIS_HOSTNAME"] = "127.0.0.1"
os.environ["OPENC3_REDIS_EPHEMERAL_HOSTNAME"] = "127.0.0.1"

from openc3.packets.packet import Packet  # noqa: E402
from openc3.topics.command_topic import CommandTopic  # noqa: E402
from openc3.topics.interface_topic import InterfaceTopic  # noqa: E402
from openc3.topics.telemetry_topic import TelemetryTopic  # noqa: E402, F401
from openc3.topics.topic import Topic  # noqa: E402
from openc3.utilities.logger import Logger  # noqa: E402
from openc3.utilities.store import EphemeralStore, Store  # noqa: E402


try:
    from openc3.utilities.db_shard_resolver import DbShardResolver  # noqa: E402

    ROUTES_BY_NAME = True
except ImportError:
    DbShardResolver = None
    ROUTES_BY_NAME = False

Logger.level = Logger.ERROR

SCOPE = "DEFAULT"
PORTS = [
    int(os.environ.get("OPENC3_TOPICS_SHARD0_PORT", "6390")),
    int(os.environ.get("OPENC3_TOPICS_SHARD1_PORT", "6391")),
]


def available():
    for port in PORTS:
        try:
            socket.create_connection(("127.0.0.1", port), timeout=1).close()
        except OSError:
            return False
    return True


def connect():
    """Point each db_shard's stores at its server. The connection pools connect
    lazily so this works as long as nothing has used them yet."""
    for db_shard, port in enumerate(PORTS):
        for klass in (Store, EphemeralStore):
            klass.instance(db_shard=db_shard).redis_port = port


def reset():
    for db_shard in range(len(PORTS)):
        Store.instance(db_shard=db_shard).flushall()
        for klass in (Store, EphemeralStore):
            klass.instance(db_shard=db_shard).topic_offsets = {}
    clear_caches()


def clear_caches():
    if ROUTES_BY_NAME:
        DbShardResolver.clear_cache()
    else:
        Store._db_shard_cache = {}
    Topic.clear_stream_max_age_cache()


def add_target(name, db_shard):
    Store.instance(db_shard=0).hset(
        f"{SCOPE}__openc3_targets",
        name,
        json.dumps({"name": name, "db_shard": db_shard, "tlm_log_cycle_time": 600, "cmd_log_cycle_time": 600}),
    )


def add_interface(name, db_shard):
    Store.instance(db_shard=0).hset(
        f"{SCOPE}__openc3_interfaces", name, json.dumps({"name": name, "db_shard": db_shard})
    )


def store(db_shard):
    return EphemeralStore.instance(db_shard=db_shard)


def start_interface(name, target_names, db_shard):
    """Run InterfaceTopic.receive_commands in a thread acking every command. The
    interface is stored on the db_shard its microservice runs on like InterfaceModel does."""
    add_interface(name, db_shard)
    received = queue.Queue()

    def method(topic, _msg_id, msg_hash, _redis):
        cmd_name = msg_hash.get(b"cmd_name")
        received.put((topic, cmd_name.decode() if cmd_name else None))
        return "SUCCESS"

    interface = SimpleNamespace(name=name, cmd_target_names=target_names)
    thread = threading.Thread(target=InterfaceTopic.receive_commands, args=(method, interface, SCOPE, db_shard))
    thread.daemon = True
    thread.start()
    # Let the thread take its starting offsets
    time.sleep(0.5)
    return thread, received


def stop_interface(thread):
    InterfaceTopic.while_receive_commands = False
    thread.join(timeout=5)


def command(target_name, cmd_name="NOOP"):
    return {"target_name": target_name, "cmd_name": cmd_name, "cmd_params": {}, "username": "bench"}


def send_command(target_name, cmd_name="NOOP"):
    return CommandTopic.send_command(command(target_name, cmd_name), 5, SCOPE)


def packet(target_name, packet_name):
    pkt = Packet(target_name, packet_name)
    pkt.buffer = b"\x00" * 64
    pkt.received_time = datetime.now(timezone.utc)
    pkt.packet_time = datetime.now(timezone.utc)
    pkt.received_count = 1
    return pkt
