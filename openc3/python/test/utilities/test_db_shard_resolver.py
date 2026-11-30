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

# Matches spec/utilities/db_shard_resolver_spec.rb

import json
import time
import unittest
from unittest.mock import patch

from openc3.models.interface_model import InterfaceModel
from openc3.models.microservice_model import MicroserviceModel
from openc3.models.target_model import TargetModel
from openc3.utilities.db_shard_resolver import DbShardResolver
from openc3.utilities.store import Store
from test.test_helper import mock_redis_db_shards, set_target_db_shard


def set_model_db_shard(key, name, db_shard):
    Store.instance(db_shard=0).hset(key, name, json.dumps({"name": name, "db_shard": db_shard}))


def monotonic(seconds):
    return patch("openc3.utilities.db_shard_resolver.time.monotonic", return_value=seconds)


class TestDbShardResolverRoute(unittest.TestCase):
    def setUp(self):
        mock_redis_db_shards(self)

    def test_routes_target_streams_by_their_target_hash_tag(self):
        self.assertEqual(
            DbShardResolver.route("DEFAULT__TELEMETRY__{INST}__HEALTH_STATUS"), ("target", "DEFAULT", "INST")
        )
        self.assertEqual(DbShardResolver.route("DEFAULT__DECOM__{MY_TARGET}__PKT"), ("target", "DEFAULT", "MY_TARGET"))
        self.assertEqual(DbShardResolver.route("OTHER__DECOMCMD__{INST}__ABORT"), ("target", "OTHER", "INST"))
        # The hash tag can end the topic
        self.assertEqual(DbShardResolver.route("DEFAULT__DECOMINTERFACE__{INST}"), ("target", "DEFAULT", "INST"))

    def test_routes_command_and_ack_topics_to_their_target_interface_or_router(self):
        self.assertEqual(DbShardResolver.route("{DEFAULT__CMD}TARGET__INST"), ("target", "DEFAULT", "INST"))
        self.assertEqual(DbShardResolver.route("{DEFAULT__ACKCMD}TARGET__INST"), ("target", "DEFAULT", "INST"))
        self.assertEqual(
            DbShardResolver.route("{DEFAULT__CMD}INTERFACE__INST_INT"), ("interface", "DEFAULT", "INST_INT")
        )
        self.assertEqual(
            DbShardResolver.route("{OTHER__ACKCMD}INTERFACE__INST_INT"), ("interface", "OTHER", "INST_INT")
        )
        self.assertEqual(DbShardResolver.route("{DEFAULT__CMD}ROUTER__ROUTE"), ("router", "DEFAULT", "ROUTE"))
        self.assertEqual(DbShardResolver.route("{DEFAULT__ACKCMD}ROUTER__ROUTE"), ("router", "DEFAULT", "ROUTE"))

    def test_routes_microservice_topics_to_the_microservice(self):
        self.assertEqual(
            DbShardResolver.route("MICROSERVICE__DEFAULT__DECOM__INST"), ("microservice", None, "DEFAULT__DECOM__INST")
        )

    def test_doesnt_route_other_topics(self):
        for topic in (
            "OPENC3__SYSTEM__EVENTS",
            "DEFAULT__openc3_limits_events",
            "DEFAULT__openc3_autonomic",
            "{DEFAULT__CMD}SOMETHING__X",
            "MICROSERVICE__",
            "{INST}",
            None,
            b"DEFAULT__DECOM__{INST}__PKT",
        ):
            self.assertIsNone(DbShardResolver.route(topic), topic)

    def test_doesnt_route_malformed_target_topics(self):
        for topic in (
            "DEFAULT__DECOM__{}__PKT",
            "DEFAULT__DECOM__{INST}PKT",
            "DEFAULT__DECOM__{INST",
            "DEFAULT__DECOM__{IN{ST}__PKT",
            "DEFAULT__X}__{INST}__PKT",
            "DEF{AULT__DECOM__{INST}__PKT",
            "__DECOM__{INST}__PKT",
            "DEFAULT{INST}",
        ):
            self.assertIsNone(DbShardResolver.route(topic), topic)

    def test_parses_long_topic_names_in_linear_time(self):
        # The old regex had two lazy runs of the same characters, which
        # backtracked quadratically: this 300k character name took minutes.
        topic = "A__" * 100_000
        start = time.monotonic()
        self.assertIsNone(DbShardResolver._parse_route(topic))
        self.assertEqual(DbShardResolver._parse_route(topic + "{INST}"), ("target", "A", "INST"))
        self.assertLess(time.monotonic() - start, 1)

    def test_only_parses_each_topic_once(self):
        with patch.object(DbShardResolver, "_parse_route", wraps=DbShardResolver._parse_route) as parse:
            for _ in range(2):
                self.assertEqual(
                    DbShardResolver.route("DEFAULT__TELEMETRY__{INST}__HEALTH_STATUS"), ("target", "DEFAULT", "INST")
                )
                self.assertIsNone(DbShardResolver.route("OPENC3__SYSTEM__EVENTS"))
            self.assertEqual(parse.call_count, 2)

    def test_empties_the_parsed_topic_cache_when_its_full(self):
        with patch.object(DbShardResolver, "ROUTE_CACHE_MAX_SIZE", 3):
            for i in range(4):
                DbShardResolver.route(f"DEFAULT__DECOM__{{T{i}}}__PKT")
        self.assertEqual(len(DbShardResolver._route_cache), 1)


class TestDbShardResolverLookups(unittest.TestCase):
    def setUp(self):
        mock_redis_db_shards(self)

    def test_for_target_returns_0_for_none_and_unknown_targets(self):
        self.assertEqual(DbShardResolver.for_target(None), 0)
        self.assertEqual(DbShardResolver.for_target("NOPE"), 0)

    def test_for_target_reads_the_targets_db_shard_in_its_scope_from_db_shard_0(self):
        set_target_db_shard("INST", 1)
        set_target_db_shard("INST", 3, scope="OTHER")
        # A target hash on another db_shard is ignored
        Store.instance(db_shard=1).hset("DEFAULT__openc3_targets", "INST", json.dumps({"db_shard": 5}))
        self.assertEqual(DbShardResolver.for_target("INST", scope="DEFAULT"), 1)
        self.assertEqual(DbShardResolver.for_target("INST", scope="OTHER"), 3)

    def test_for_target_caches_lookups_including_misses_for_cache_timeout(self):
        with monotonic(1000.0):
            self.assertEqual(DbShardResolver.for_target("INST"), 0)
            set_target_db_shard("INST", 2)
            DbShardResolver.clear_cache()
            self.assertEqual(DbShardResolver.for_target("INST"), 2)
        set_model_db_shard("DEFAULT__openc3_targets", "INST", 1)
        with monotonic(1000.0 + DbShardResolver.CACHE_TIMEOUT - 1):
            self.assertEqual(DbShardResolver.for_target("INST"), 2)
        with monotonic(1000.0 + DbShardResolver.CACHE_TIMEOUT + 1):
            self.assertEqual(DbShardResolver.for_target("INST"), 1)

    def test_for_target_doesnt_cache_a_failed_lookup_but_keeps_the_last_db_shard(self):
        set_target_db_shard("INST", 2)
        with monotonic(1000.0):
            self.assertEqual(DbShardResolver.for_target("INST"), 2)
        with monotonic(1000.0 + DbShardResolver.CACHE_TIMEOUT + 1):
            with patch.object(DbShardResolver, "lookup", side_effect=RuntimeError("Redis down")):
                self.assertEqual(DbShardResolver.for_target("INST"), 2)
                self.assertEqual(DbShardResolver.for_target("INST2"), 0)
            # The next call looks it up again
            set_target_db_shard("INST2", 1)
            self.assertEqual(DbShardResolver.for_target("INST2"), 1)

    def test_clear_target_drops_one_target(self):
        set_target_db_shard("INST", 1)
        set_target_db_shard("INST2", 1)
        self.assertEqual(DbShardResolver.for_target("INST"), 1)
        self.assertEqual(DbShardResolver.for_target("INST2"), 1)
        set_model_db_shard("DEFAULT__openc3_targets", "INST", 2)
        set_model_db_shard("DEFAULT__openc3_targets", "INST2", 2)
        DbShardResolver.clear_target("INST")
        self.assertEqual(DbShardResolver.for_target("INST"), 2)
        self.assertEqual(DbShardResolver.for_target("INST2"), 1)

    def test_model_lookups_return_the_models_db_shard_or_0(self):
        set_model_db_shard("DEFAULT__openc3_interfaces", "INST_INT", 1)
        set_model_db_shard("DEFAULT__openc3_routers", "ROUTE", 2)
        set_model_db_shard("openc3_microservices", "DEFAULT__DECOM__INST", 3)
        self.assertEqual(DbShardResolver.for_interface("INST_INT", "DEFAULT"), 1)
        self.assertEqual(DbShardResolver.for_router("ROUTE", "DEFAULT"), 2)
        self.assertEqual(DbShardResolver.for_microservice("DEFAULT__DECOM__INST"), 3)
        self.assertEqual(DbShardResolver.for_interface("INST_INT", "OTHER"), 0)
        self.assertEqual(DbShardResolver.for_router("NOPE", "DEFAULT"), 0)
        self.assertEqual(DbShardResolver.for_microservice("NOPE"), 0)

    def test_model_lookups_read_the_model_every_time_so_a_moved_model_is_seen_straight_away(self):
        self.assertEqual(DbShardResolver.for_interface("INST_INT", "DEFAULT"), 0)
        set_model_db_shard("DEFAULT__openc3_interfaces", "INST_INT", 1)
        self.assertEqual(DbShardResolver.for_interface("INST_INT", "DEFAULT"), 1)
        set_model_db_shard("DEFAULT__openc3_interfaces", "INST_INT", 2)
        self.assertEqual(DbShardResolver.for_interface("INST_INT", "DEFAULT"), 2)

    def test_lookup_reads_without_caching_and_returns_none_for_unknown_models(self):
        set_model_db_shard("DEFAULT__openc3_routers", "ROUTE", 2)
        self.assertEqual(DbShardResolver.lookup("router", "ROUTE", scope="DEFAULT"), 2)
        set_model_db_shard("DEFAULT__openc3_routers", "ROUTE", 3)
        self.assertEqual(DbShardResolver.lookup("router", "ROUTE", scope="DEFAULT"), 3)
        self.assertIsNone(DbShardResolver.lookup("router", "NOPE", scope="DEFAULT"))

    def test_lookup_treats_a_model_without_a_db_shard_as_db_shard_0(self):
        Store.instance(db_shard=0).hset("DEFAULT__openc3_interfaces", "OLD", json.dumps({"name": "OLD"}))
        self.assertEqual(DbShardResolver.lookup("interface", "OLD", scope="DEFAULT"), 0)

    def test_model_key_matches_the_hashes_the_models_are_stored_in(self):
        self.assertEqual(DbShardResolver.model_key("target", "DEFAULT"), f"DEFAULT__{TargetModel.PRIMARY_KEY}")
        self.assertEqual(
            DbShardResolver.model_key("interface", "DEFAULT"), f"DEFAULT__{InterfaceModel.INTERFACES_PRIMARY_KEY}"
        )
        self.assertEqual(
            DbShardResolver.model_key("router", "DEFAULT"), f"DEFAULT__{InterfaceModel.ROUTERS_PRIMARY_KEY}"
        )
        # Microservice names start with their scope so the hash isn't scoped
        self.assertEqual(DbShardResolver.model_key("microservice", "DEFAULT"), MicroserviceModel.PRIMARY_KEY)

    def test_model_key_raises_for_an_unknown_kind(self):
        with self.assertRaisesRegex(ValueError, "Unknown kind: widget"):
            DbShardResolver.model_key("widget", "DEFAULT")


class TestDbShardResolverForTopic(unittest.TestCase):
    def setUp(self):
        mock_redis_db_shards(self)
        set_target_db_shard("INST", 1)
        set_model_db_shard("DEFAULT__openc3_interfaces", "INST_INT", 2)
        set_model_db_shard("DEFAULT__openc3_routers", "ROUTE", 3)
        set_model_db_shard("openc3_microservices", "DEFAULT__DECOM__INST", 1)

    def test_returns_the_db_shard_of_what_the_topic_belongs_to(self):
        self.assertEqual(DbShardResolver.for_topic("DEFAULT__DECOM__{INST}__HEALTH_STATUS"), 1)
        self.assertEqual(DbShardResolver.for_topic("{DEFAULT__CMD}TARGET__INST"), 1)
        self.assertEqual(DbShardResolver.for_topic("{DEFAULT__ACKCMD}INTERFACE__INST_INT"), 2)
        self.assertEqual(DbShardResolver.for_topic("{DEFAULT__CMD}ROUTER__ROUTE"), 3)
        self.assertEqual(DbShardResolver.for_topic("MICROSERVICE__DEFAULT__DECOM__INST"), 1)

    def test_returns_db_shard_0_for_topics_which_arent_routed_or_whose_model_is_unknown(self):
        self.assertEqual(DbShardResolver.for_topic("OPENC3__SYSTEM__EVENTS"), 0)
        self.assertEqual(DbShardResolver.for_topic("DEFAULT__openc3_limits_events"), 0)
        self.assertEqual(DbShardResolver.for_topic("{DEFAULT__CMD}INTERFACE__NOPE"), 0)
        self.assertEqual(DbShardResolver.for_topic("{DEFAULT__CMD}ROUTER__NOPE"), 0)
        self.assertEqual(DbShardResolver.for_topic("MICROSERVICE__NOPE"), 0)
        self.assertEqual(DbShardResolver.for_topic("DEFAULT__DECOM__{NOPE}__PKT"), 0)

    def test_returns_non_target_db_shard_for_every_topic_which_doesnt_belong_to_a_target_without_a_lookup(self):
        DbShardResolver.for_target("INST")  # Cache the target so only model lookups would remain
        with patch.object(DbShardResolver, "lookup") as lookup:
            self.assertEqual(DbShardResolver.for_topic("{DEFAULT__CMD}INTERFACE__INST_INT", non_target_db_shard=4), 4)
            self.assertEqual(DbShardResolver.for_topic("{DEFAULT__ACKCMD}ROUTER__ROUTE", non_target_db_shard=4), 4)
            self.assertEqual(DbShardResolver.for_topic("OPENC3__SYSTEM__EVENTS", non_target_db_shard=4), 4)
            self.assertEqual(DbShardResolver.for_topic("{DEFAULT__CMD}TARGET__INST", non_target_db_shard=4), 1)
            self.assertEqual(
                DbShardResolver.for_topic("DEFAULT__DECOM__{INST}__HEALTH_STATUS", non_target_db_shard=4), 1
            )
        lookup.assert_not_called()


class TestDbShardResolverGroupsAndShards(unittest.TestCase):
    def setUp(self):
        mock_redis_db_shards(self)

    def test_group_topics_groups_topics_and_offsets_by_db_shard_keeping_their_order(self):
        set_target_db_shard("INST", 1)
        set_target_db_shard("INST2", 2)
        topics = [
            "DEFAULT__DECOM__{INST}__A",
            "OPENC3__SYSTEM__EVENTS",
            "DEFAULT__DECOM__{INST2}__B",
            "DEFAULT__DECOM__{INST}__C",
        ]
        self.assertEqual(
            DbShardResolver.group_topics(topics),
            {
                1: (["DEFAULT__DECOM__{INST}__A", "DEFAULT__DECOM__{INST}__C"], None),
                0: (["OPENC3__SYSTEM__EVENTS"], None),
                2: (["DEFAULT__DECOM__{INST2}__B"], None),
            },
        )
        self.assertEqual(
            DbShardResolver.group_topics(topics, ["1-0", "2-0", "3-0", "4-0"], non_target_db_shard=5),
            {
                1: (["DEFAULT__DECOM__{INST}__A", "DEFAULT__DECOM__{INST}__C"], ["1-0", "4-0"]),
                5: (["OPENC3__SYSTEM__EVENTS"], ["2-0"]),
                2: (["DEFAULT__DECOM__{INST2}__B"], ["3-0"]),
            },
        )
        self.assertEqual(DbShardResolver.group_topics([]), {})

    def test_split_timeout_ms_splits_the_timeout_between_db_shards_with_a_minimum(self):
        self.assertEqual(DbShardResolver.split_timeout_ms(1000, 1), 1000)
        self.assertEqual(DbShardResolver.split_timeout_ms(1000, 2), 500)
        self.assertEqual(DbShardResolver.split_timeout_ms(1000, 20), DbShardResolver.MIN_SPLIT_TIMEOUT_MS)
        self.assertEqual(DbShardResolver.split_timeout_ms(500, 3), 166)

    def test_split_timeout_ms_passes_through_non_blocking_and_block_forever_timeouts(self):
        self.assertIsNone(DbShardResolver.split_timeout_ms(None, 3))
        self.assertEqual(DbShardResolver.split_timeout_ms(0, 3), 0)

    def test_active_db_shards_collects_the_db_shards_in_the_hashes_always_including_0(self):
        self.assertEqual(DbShardResolver.active_db_shards(["DEFAULT__openc3_targets"]), {0})
        set_target_db_shard("INST", 1)
        set_target_db_shard("INST2", 2, scope="OTHER")
        set_model_db_shard("DEFAULT__openc3_interfaces", "INST_INT", 3)
        self.assertEqual(DbShardResolver.active_db_shards(["DEFAULT__openc3_targets"]), {0, 1})
        self.assertEqual(
            DbShardResolver.active_db_shards(
                ["DEFAULT__openc3_targets", "OTHER__openc3_targets", "DEFAULT__openc3_interfaces"]
            ),
            {0, 1, 2, 3},
        )

    def test_active_db_shards_filters_by_name_prefix(self):
        set_model_db_shard("openc3_microservices", "DEFAULT__DECOM__INST", 1)
        set_model_db_shard("openc3_microservices", "OTHER__DECOM__INST", 2)
        self.assertEqual(DbShardResolver.active_db_shards(["openc3_microservices"], name_prefix="DEFAULT__"), {0, 1})
        self.assertEqual(DbShardResolver.active_db_shards(["openc3_microservices"]), {0, 1, 2})
