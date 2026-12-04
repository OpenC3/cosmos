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

"""Decide which db_shard holds the data for a target, interface, router, microservice or topic.

Target data (packet definitions, CVT, packet counts and the target streams)
lives on the target's db_shard. Interface and router command topics live on
the interface's or router's db_shard and a microservice's MICROSERVICE__ topic
on the microservice's db_shard. Everything else is on db_shard 0.

Topic names already say what they belong to, so the db_shard of a topic is
worked out from its name::

    SCOPE__TELEMETRY__{INST}__HEALTH_STATUS -> target INST
    SCOPE__DECOMINTERFACE__{INST}           -> target INST
    {SCOPE__CMD}TARGET__INST                -> target INST (and ACKCMD)
    {SCOPE__CMD}INTERFACE__INST_INT         -> interface INST_INT (and ACKCMD)
    {SCOPE__CMD}ROUTER__ROUTER              -> router ROUTER (and ACKCMD)
    MICROSERVICE__SCOPE__DECOM__INST        -> microservice SCOPE__DECOM__INST
    anything else                           -> db_shard 0

The models are stored as JSON with a 'db_shard' field on db_shard 0:
SCOPE__openc3_targets, SCOPE__openc3_interfaces, SCOPE__openc3_routers and
openc3_microservices. Target lookups are cached for CACHE_TIMEOUT because every
packet write needs one. Interface, router and microservice lookups aren't cached
so moving one to another db_shard is seen straight away. The microservices which
read those topics already know their own db_shard and pass it as
non_target_db_shard so their read loops never look one up.

This matches openc3/lib/openc3/utilities/db_shard_resolver.rb.
"""

import json
import re
import threading
import time
from collections.abc import Iterable, Sequence
from typing import Any

from openc3.utilities.store import Store


# A parsed topic: (kind, scope, name). scope is None for "microservice".
Route = tuple[str, str | None, str]
# db_shard -> (topics, offsets or None)
TopicGroups = dict[int, tuple[list[str], list[Any] | None]]


class DbShardResolver:
    """Maps targets, interfaces, routers, microservices and topic names to their db_shard."""

    # How long a looked up target db_shard is used before it's read again
    CACHE_TIMEOUT = 60  # seconds
    # Parsed topic names are kept so the write path only parses each topic once.
    # Topic names come from the API too so the cache is emptied if it gets this big.
    ROUTE_CACHE_MAX_SIZE = 10_000
    # Smallest read timeout used per db_shard when a read is split across db_shards
    MIN_SPLIT_TIMEOUT_MS = 100

    # {SCOPE__CMD}TARGET__INST or {SCOPE__ACKCMD}INTERFACE__INST_INT
    CMD_TOPIC_REGEX = re.compile(r"\{([^{}]+?)__(?:ACK)?CMD\}(TARGET|INTERFACE|ROUTER)__(.+)\Z", re.DOTALL)
    MICROSERVICE_TOPIC_PREFIX = "MICROSERVICE__"

    _lock = threading.Lock()
    # "SCOPE__TARGET" -> (db_shard, expires_at)
    _target_cache: dict[str, tuple[int, float]] = {}
    # topic -> Route, or False if the topic isn't routed
    _route_cache: dict[str, Route | bool] = {}

    @classmethod
    def for_target(cls, target_name: str | None, scope: str = "DEFAULT") -> int:
        """Look up a target's db_shard, cached for CACHE_TIMEOUT.

        Args:
            target_name: Target name.
            scope: Scope name.

        Returns:
            The target's db_shard. 0 for a missing or unknown target. If the lookup
            fails, the last db_shard found (or 0), which isn't cached.
        """
        if not target_name:
            return 0
        cache_key = f"{scope}__{target_name}"
        cached = cls._target_cache.get(cache_key)
        now = time.monotonic()
        if cached and now < cached[1]:
            return cached[0]
        try:
            db_shard = cls.lookup("target", target_name, scope=scope) or 0
        except Exception:
            # Don't cache a failed lookup. Keep using the last db_shard found and
            # look it up again on the next call.
            return cached[0] if cached else 0
        with cls._lock:
            cls._target_cache[cache_key] = (db_shard, now + cls.CACHE_TIMEOUT)
        return db_shard

    @classmethod
    def clear_target(cls, target_name: str, scope: str = "DEFAULT") -> None:
        """Drop a target's cached db_shard so the next lookup reads it from the store.

        Args:
            target_name: Target name, e.g. one reinstalled on another db_shard.
            scope: Scope name.
        """
        with cls._lock:
            cls._target_cache.pop(f"{scope}__{target_name}", None)

    @classmethod
    def for_interface(cls, interface_name: str, scope: str) -> int:
        """Look up an interface's db_shard. Not cached.

        Args:
            interface_name: Interface name.
            scope: Scope name.

        Returns:
            The interface's db_shard or 0 if it's unknown.
        """
        return cls.lookup("interface", interface_name, scope=scope) or 0

    @classmethod
    def for_router(cls, router_name: str, scope: str) -> int:
        """Look up a router's db_shard. Not cached.

        Args:
            router_name: Router name.
            scope: Scope name.

        Returns:
            The router's db_shard or 0 if it's unknown.
        """
        return cls.lookup("router", router_name, scope=scope) or 0

    @classmethod
    def for_microservice(cls, microservice_name: str) -> int:
        """Look up a microservice's db_shard. Not cached.

        Args:
            microservice_name: Full microservice name, e.g. DEFAULT__DECOM__INST.

        Returns:
            The microservice's db_shard or 0 if it's unknown.
        """
        return cls.lookup("microservice", microservice_name) or 0

    @classmethod
    def lookup(cls, kind: str, name: str, scope: str | None = None) -> int | None:
        """Read a model's db_shard from the store without any caching.

        Args:
            kind: "target", "interface", "router" or "microservice".
            name: Model name.
            scope: Scope name (unused for "microservice").

        Returns:
            The db_shard or None if the model doesn't exist.
        """
        # Store.hget is db_shard 0
        data = Store.hget(cls.model_key(kind, scope), name)
        if not data:
            return None
        return int(json.loads(data).get("db_shard", 0) or 0)

    @classmethod
    def model_key(cls, kind: str, scope: str | None) -> str:
        """Return the db_shard 0 hash which stores a kind of model.

        Args:
            kind: "target", "interface", "router" or "microservice".
            scope: Scope name (unused for "microservice" because microservice
                names already start with their scope, e.g. DEFAULT__DECOM__INST).

        Returns:
            The hash key, e.g. DEFAULT__openc3_targets.

        Raises:
            ValueError: If kind is unknown.
        """
        match kind:
            case "target":
                return f"{scope}__openc3_targets"
            case "interface":
                return f"{scope}__openc3_interfaces"
            case "router":
                return f"{scope}__openc3_routers"
            case "microservice":
                return "openc3_microservices"
            case _:
                raise ValueError(f"Unknown kind: {kind}")

    @classmethod
    def for_topic(cls, topic: str, non_target_db_shard: int | None = None) -> int:
        """Return the db_shard which holds a topic.

        Topic uses this for every call that isn't given an explicit db_shard.
        The checks run in this order:

        1. Target topics (SCOPE__DECOM__{INST}__PKT, {SCOPE__CMD}TARGET__INST, ...)
           use the target's db_shard (cached, see for_target). This is the hot
           path for every packet write, command and telemetry read. It comes
           before non_target_db_shard because target data is always on the
           target's db_shard, whoever reads it: an interface on db_shard 1
           commanding a target on db_shard 2 reads its command topic from 2.

        2. non_target_db_shard, when given, is used for every other topic.
           Interface and router microservices pass their own db_shard when they
           read their command topics, write acks and clear topics at shutdown
           (InterfaceTopic/RouterTopic.receive_commands, InterfaceMicroservice).
           Their INTERFACE__/ROUTER__ topic and OPENC3__SYSTEM__EVENTS are then
           read from their own db_shard without a Redis lookup on every pass of
           the read loop.

        3. Interface, router and microservice topics ({SCOPE__CMD}INTERFACE__X,
           {SCOPE__ACKCMD}ROUTER__X, MICROSERVICE__SCOPE__DECOM__INST) read the
           model's db_shard from db_shard 0 without caching, so a model moved to
           another db_shard is seen straight away. This is for callers which
           don't own the topic, e.g. cmd_api writing to an interface or
           CommandTopic reading the interface's acks. Core always passes
           db_shard for MICROSERVICE__ topics, so for those this is only a
           fallback. Unknown models are db_shard 0.

        4. Everything else (OPENC3__SYSTEM__EVENTS without non_target_db_shard,
           SCOPE__openc3_limits_events, SCOPE__CONFIG, ...) is on db_shard 0.

        Args:
            topic: Topic (stream) name.
            non_target_db_shard: db_shard for every topic which doesn't belong to a
                target, e.g. the reader's own command topic and system events. None
                routes them by name.

        Returns:
            The topic's db_shard.
        """
        route = cls.route(topic)
        if route is not None and route[0] == "target":
            return cls.for_target(route[2], scope=route[1] or "DEFAULT")
        if non_target_db_shard is not None:
            return non_target_db_shard
        if route is None:
            return 0
        kind, scope, name = route
        db_shard = cls.lookup(kind, name, scope=scope)
        return 0 if db_shard is None else db_shard

    @classmethod
    def route(cls, topic: Any) -> Route | None:
        """Parse a topic name into what it belongs to.

        Args:
            topic: Topic (stream) name. Anything but a str isn't routed.

        Returns:
            (kind, scope, name) with scope None for "microservice", or None if the
            topic isn't tied to a target, interface, router or microservice.
        """
        cached = cls._route_cache.get(topic)
        if cached is not None:
            # False marks a topic which isn't routed
            return cached if isinstance(cached, tuple) else None
        route = cls._parse_route(topic)
        with cls._lock:
            if len(cls._route_cache) >= cls.ROUTE_CACHE_MAX_SIZE:
                cls._route_cache = {}
            if isinstance(topic, str):
                cls._route_cache[topic] = route or False
        return route

    @classmethod
    def target_name_for_topic(cls, topic: str) -> str | None:
        """Return the target a topic belongs to.

        Args:
            topic: Topic (stream) name.

        Returns:
            The target name or None.
        """
        route = cls.route(topic)
        return route[2] if route and route[0] == "target" else None

    @classmethod
    def group_topics(
        cls, topics: Sequence[str], offsets: Sequence[Any] | None = None, non_target_db_shard: int | None = None
    ) -> TopicGroups:
        """Group topics, and their offsets, by db_shard keeping their order.

        Args:
            topics: Topic names.
            offsets: Offset for each topic.
            non_target_db_shard: db_shard for topics which don't belong to a target,
                see for_topic. None routes them by name.

        Returns:
            {db_shard: (topics, offsets or None)}.
        """
        groups: TopicGroups = {}
        for index, topic in enumerate(topics):
            db_shard = cls.for_topic(topic, non_target_db_shard=non_target_db_shard)
            group = groups.get(db_shard)
            if group is None:
                group = ([], [] if offsets else None)
                groups[db_shard] = group
            group_topics, group_offsets = group
            group_topics.append(topic)
            if offsets and group_offsets is not None:
                group_offsets.append(offsets[index])
        return groups

    @classmethod
    def split_timeout_ms(cls, timeout_ms: int | None, db_shard_count: int) -> int | None:
        """Split a read timeout between db_shards which are read one after another.

        Args:
            timeout_ms: The timeout for the whole read. None and values <= 0 are
                passed through unchanged.
            db_shard_count: Number of db_shards being read.

        Returns:
            The timeout for each db_shard.
        """
        if timeout_ms is None or timeout_ms <= 0 or db_shard_count <= 1:
            return timeout_ms
        return max(timeout_ms // db_shard_count, cls.MIN_SPLIT_TIMEOUT_MS)

    @classmethod
    def active_db_shards(cls, keys: Iterable[str], name_prefix: str | None = None) -> set[int]:
        """Collect the db_shards in use by the models stored in hashes on db_shard 0.

        Args:
            keys: Hashes of model JSON, e.g. DEFAULT__openc3_targets.
            name_prefix: Only count models whose name starts with this.

        Returns:
            The db_shards, always including 0.
        """
        db_shards = {0}
        for key in keys:
            # Store.hgetall is db_shard 0
            for name, data in Store.hgetall(key).items():
                if name_prefix:
                    if isinstance(name, bytes):
                        name = name.decode()
                    if not name.startswith(name_prefix):
                        continue
                db_shards.add(int(json.loads(data).get("db_shard", 0) or 0))
        return db_shards

    @classmethod
    def clear_cache(cls) -> None:
        """Empty every cache. Used by tests."""
        with cls._lock:
            cls._target_cache = {}
            cls._route_cache = {}

    @classmethod
    def _parse_route(cls, topic: Any) -> Route | None:
        """Parse a topic name without the cache.

        Args:
            topic: Topic (stream) name. Anything but a str isn't routed.

        Returns:
            (kind, scope, name) or None.
        """
        if not isinstance(topic, str):
            return None
        if topic.startswith("{"):
            match = cls.CMD_TOPIC_REGEX.match(topic)
            if not match:
                return None
            return (match.group(2).lower(), match.group(1), match.group(3))
        if topic.startswith(cls.MICROSERVICE_TOPIC_PREFIX):
            name = topic[len(cls.MICROSERVICE_TOPIC_PREFIX) :]
            return ("microservice", None, name) if name else None
        return cls._parse_target_route(topic)

    @staticmethod
    def _parse_target_route(topic: str) -> Route | None:
        """Parse SCOPE__TELEMETRY__{INST}__HEALTH_STATUS or SCOPE__DECOMINTERFACE__{INST}.

        Plain string scanning (not a regex) keeps this linear for any topic name.
        The scope is everything before the first __ and the target is the first
        {hash tag}, which must be followed by __ or end the topic.

        Args:
            topic: Topic (stream) name.

        Returns:
            ("target", scope, target) or None.
        """
        scope, separator, rest = topic.partition("__")
        if not scope or not separator or "{" in scope or "}" in scope:
            return None
        open_index = rest.find("{")
        if open_index < 0:
            return None
        close_index = rest.find("}", open_index + 1)
        if close_index < 0 or "}" in rest[:open_index]:
            return None
        target = rest[open_index + 1 : close_index]
        after = rest[close_index + 1 :]
        if not target or "{" in target:
            return None
        if after and not after.startswith("__"):
            return None
        return ("target", scope, target)
