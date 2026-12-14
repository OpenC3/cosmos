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

"""Benchmarks the Topic db_shard routing paths against two Valkey servers.

Only public APIs which exist before and after Topic routed by name are timed,
so run_against.sh can compare any two refs. See README.md. Matches
ruby/benchmark_topic_routing.rb.

Usage (from openc3/python):
    uv run python ../test/integration/topics/python/benchmark_topic_routing.py [label] [runs]
"""

import gc
import json
import math
import os
import sys
import time


sys.path.insert(0, os.path.dirname(__file__))
import topics_harness as harness  # noqa: E402
from topics_harness import Store, TelemetryTopic, Topic  # noqa: E402


LABEL = sys.argv[1] if len(sys.argv) > 1 else "current"
RUNS = int(sys.argv[2] if len(sys.argv) > 2 else os.environ.get("OPENC3_TOPICS_BENCH_RUNS", "3"))
SCALE = float(os.environ.get("OPENC3_TOPICS_BENCH_SCALE", "1"))
RESULTS_FILE = os.environ.get(
    "OPENC3_TOPICS_BENCH_RESULTS", os.path.join(os.path.dirname(__file__), "..", "bench_results.jsonl")
)


def count(n):
    return max(int(n * SCALE), 1)


def percentile(values, fraction):
    return values[max(math.ceil(len(values) * fraction) - 1, 0)]


def target_lookup():
    """Cached target db_shard lookup done on every target write"""
    n = count(200_000)
    Store.db_shard_for_target("INST", scope="DEFAULT")
    start = time.perf_counter()
    for _ in range(n):
        Store.db_shard_for_target("INST", scope="DEFAULT")
    return {"us_per_op": (time.perf_counter() - start) * 1e6 / n}


def tlm_write():
    """TelemetryTopic.write_packet to a target on db_shard 1 (interface write path)"""
    n = count(20_000)
    packet = harness.packet("INST", "HEALTH_STATUS")
    TelemetryTopic.write_packet(packet, scope="DEFAULT")
    start = time.perf_counter()
    for _ in range(n):
        TelemetryTopic.write_packet(packet, scope="DEFAULT")
    elapsed = time.perf_counter() - start
    return {"writes_per_s": n / elapsed, "us_per_op": elapsed * 1e6 / n}


def tlm_write_queued():
    """Queued TelemetryTopic.write_packet: the time to queue the write (the
    StoreQueued thread sends it to Valkey in the background)"""
    n = count(100_000)
    packet = harness.packet("INST", "HEALTH_STATUS")
    start = time.perf_counter()
    for _ in range(n):
        TelemetryTopic.write_packet(packet, queued=True, scope="DEFAULT")
    elapsed = time.perf_counter() - start
    return {"writes_per_s": n / elapsed, "us_per_op": elapsed * 1e6 / n}


def cmd_round_trip(interface_db_shard, interface_targets, target_name, n):
    """CommandTopic.send_command round trips through InterfaceTopic.receive_commands"""
    thread, _ = harness.start_interface("INST_INT", interface_targets, interface_db_shard)
    latencies = []
    try:
        harness.send_command(target_name)  # Warm up
        start = time.perf_counter()
        for _ in range(n):
            sent = time.perf_counter()
            harness.send_command(target_name)
            latencies.append((time.perf_counter() - sent) * 1000)
        elapsed = time.perf_counter() - start
    finally:
        harness.stop_interface(thread)
    latencies.sort()
    return {"cmds_per_s": n / elapsed, "p50_ms": percentile(latencies, 0.5), "p95_ms": percentile(latencies, 0.95)}


def cmd_round_trip_one_shard():
    """Interface and its only target on db_shard 0: the single XREAD fast path"""
    return cmd_round_trip(0, ["SYSTEM"], "SYSTEM", count(2_000))


def cmd_round_trip_two_shards():
    """Interface on db_shard 1 with a target on each db_shard, commanding the
    db_shard 1 target. Each pass blocks on the other db_shard for its share of
    the timeout, so this is dominated by the split timeout."""
    return cmd_round_trip(1, ["INST", "SYSTEM"], "INST", count(40))


def multi_shard_poll():
    """Non blocking reads of 20 topics spread over both db_shards like get_packets
    does. Before Topic routed by name the caller grouped the topics itself so
    this times the read the way each version's callers do it."""
    topics = []
    for i in range(10):
        topics.append(f"DEFAULT__DECOM__{{INST}}__PKT{i}")
        topics.append(f"DEFAULT__DECOM__{{SYSTEM}}__PKT{i}")
    for topic in topics:
        db_shard = 1 if "{INST}" in topic else 0
        for i in range(100):
            harness.store(db_shard).write_topic(topic, {"i": str(i)})
    passes = count(300)
    messages = 0
    start = time.perf_counter()
    for _ in range(passes):
        offsets = ["0-0"] * len(topics)
        if harness.ROUTES_BY_NAME:
            for _ in Topic.read_topics(topics, offsets, None, 10):
                messages += 1
        else:
            groups = {}
            for index, topic in enumerate(topics):
                db_shard = Store.db_shard_for_target(Topic.target_name_from_topic(topic), scope="DEFAULT")
                group = groups.setdefault(db_shard, ([], []))
                group[0].append(topic)
                group[1].append(offsets[index])
            for db_shard, (group_topics, group_offsets) in groups.items():
                for _ in Topic.read_topics(group_topics, group_offsets, None, 10, db_shard=db_shard):
                    messages += 1
    elapsed = time.perf_counter() - start
    if messages != passes * 200:
        raise RuntimeError(f"Read {messages} messages, expected {passes * 200}")
    return {"polls_per_s": passes / elapsed, "us_per_poll": elapsed * 1e6 / passes}


SCENARIOS = [
    target_lookup,
    tlm_write,
    tlm_write_queued,
    cmd_round_trip_one_shard,
    cmd_round_trip_two_shards,
    multi_shard_poll,
]


def main():
    if not harness.available():
        sys.exit("Valkey servers not running (see README)")
    harness.connect()
    only = os.environ.get("OPENC3_TOPICS_BENCH_ONLY")
    only = only.split(",") if only else None
    print(f"Python {sys.version.split()[0]} {LABEL}: {sys.modules[Topic.__module__].__file__}")
    print(f"Topic routes by name: {'yes' if harness.ROUTES_BY_NAME else 'no'}")
    for scenario in SCENARIOS:
        if only and scenario.__name__ not in only:
            continue
        for run in range(RUNS):
            harness.reset()
            harness.add_target("INST", 1)
            harness.add_target("SYSTEM", 0)
            harness.add_interface("INST_INT", 1)
            gc.collect()
            metrics = scenario()
            result = {"language": "python", "label": LABEL, "scenario": scenario.__name__, "run": run + 1}
            result.update({key: round(value, 3) for key, value in metrics.items()})
            print(json.dumps(result), flush=True)
            with open(RESULTS_FILE, "a") as file:
                file.write(json.dumps(result) + "\n")
    # Stop the StoreQueued threads so the process exits
    sys.stdout.flush()
    os._exit(0)


if __name__ == "__main__":
    main()
