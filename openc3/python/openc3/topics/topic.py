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

import math
import os
import re
import time
from collections.abc import Callable, Generator, Sequence
from typing import Any

from openc3.utilities.db_shard_resolver import DbShardResolver
from openc3.utilities.store import EphemeralStore
from openc3.utilities.store_queued import EphemeralStoreQueued


class TopicMeta(type):
    def __getattr__(cls, func: str) -> Callable[..., Any]:
        """Delegate unknown class attributes to EphemeralStore.

        Calls whose first argument is a routed topic name go to that topic's
        db_shard, everything else goes to db_shard 0.

        Args:
            func: Name of the EphemeralStore method.

        Returns:
            A function which calls the method on the right EphemeralStore.
        """

        def method(*args: Any, **kwargs: Any) -> Any:
            db_shard = DbShardResolver.for_topic(args[0]) if args and isinstance(args[0], str) else 0
            return getattr(EphemeralStore.instance(db_shard=db_shard), func)(*args, **kwargs)

        return method


class Topic(metaclass=TopicMeta):
    # Routing: every method that takes a topic name also takes db_shard. When it's
    # None (the default) the topic is read from or written to the db_shard its name
    # routes to (see DbShardResolver): a target topic like
    # DEFAULT__TELEMETRY__{INST}__HEALTH_STATUS goes to the target's db_shard, an
    # interface or router command topic to the interface's or router's db_shard
    # and everything else to db_shard 0. Passing db_shard uses that db_shard,
    # e.g. for topics written to every db_shard like OPENC3__SYSTEM__EVENTS.
    # Methods taking several topics also take non_target_db_shard which a
    # microservice passes as its own db_shard: target topics still go to their
    # target's db_shard and every other topic (its own command topic, system
    # events) to non_target_db_shard.
    #
    # Stream trimming contract for the high rate target streams
    # (TELEMETRY__, COMMAND__, DECOM__, DECOMCMD__):
    #
    # The streams are primarily trimmed by their consumers once the data is safely
    # persisted elsewhere:
    #   * TELEMETRY__ / COMMAND__ are trimmed by the log microservice (LogWriter) once a
    #     log file has been moved to the bucket plus LogWriter::CLEANUP_DELAY.
    #   * DECOM__ / DECOMCMD__ are trimmed by the TSDB microservice which keeps
    #     TsdbMicroservice.TRIM_KEEP_MS of data.
    #
    # Other readers that save an offset between reads (e.g. get_packets) must read again
    # within TRIM_KEEP_MS or entries after their offset can be trimmed before they read
    # them. trimmed_past tells such a reader that the stream was trimmed past its offset.
    #
    # If a trimmer is absent (logging disabled, no TSDB) or falls far behind, the streams
    # would grow without bound. As a safety net every write to these streams also passes
    # an approximate XADD MINID so no entry older than the safety max age is retained.
    # The max age is OPENC3_STREAM_MAX_AGE_SECONDS (default 600s, 0 or empty disables) and is
    # never less than STREAM_MAX_AGE_MIN_SECONDS. For TELEMETRY__ / COMMAND__ the max age is
    # never less than two log cycles plus the cleanup delay, because historical streaming reads
    # data not yet in the bucket from the stream.
    #
    # When the minid is calculated from now (auto generated ids) it uses this host's clock while
    # Redis generates the ids from its own clock. A writer clock ahead of Redis by more than the
    # max age would trim the entire stream (including the entry being added) so hosts must be
    # time synchronized (NTP).
    STREAM_MAX_AGE_DEFAULT_SECONDS = 600
    # Twice TsdbMicroservice.TRIM_KEEP_MS. Also protects against small clock offsets.
    STREAM_MAX_AGE_MIN_SECONDS = 120
    # LogWriter.CLEANUP_DELAY is defined from this
    LOG_CLEANUP_DELAY_SECONDS = 60
    # TargetModel default log cycle time
    DEFAULT_LOG_CYCLE_TIME_SECONDS = 600
    # How long to wait before retrying a failed log cycle time lookup
    LOG_CYCLE_LOOKUP_RETRY_SECONDS = 60
    # These are calculated on the write path of every packet so they are cached per process.
    # The environment doesn't change while a microservice runs and the log cycle time only
    # changes when the plugin (and therefore the microservices) are reinstalled.
    _stream_max_age_ms = None
    _log_stream_max_age_ms = {}
    _log_cycle_lookup_retry_at = {}

    @classmethod
    def db_shard_for_topic(cls, topic: str) -> int:
        """Return the db_shard which holds a topic.

        Args:
            topic: Topic name.

        Returns:
            The topic's db_shard, see DbShardResolver.for_topic.
        """
        return DbShardResolver.for_topic(topic)

    @classmethod
    def store_for_topic(cls, topic: str, db_shard: int | None = None) -> Any:
        """Return the EphemeralStore for db_shard, or for the topic's db_shard if None.

        Args:
            topic: Topic name.
            db_shard: Explicit db_shard or None to route by the topic name.

        Returns:
            The EphemeralStore instance.
        """
        if db_shard is None:
            db_shard = DbShardResolver.for_topic(topic)
        return EphemeralStore.instance(db_shard=db_shard)

    @classmethod
    def clear_topics(
        cls, topics: Sequence[str], maxlen: int = 0, db_shard: int | None = None, non_target_db_shard: int | None = None
    ) -> None:
        """Trim topics, each on its own db_shard.

        Args:
            topics: Topic names.
            maxlen: Length to trim to.
            db_shard: Explicit db_shard or None to route each topic by its name.
            non_target_db_shard: db_shard for topics which don't belong to a target, e.g. the
                reader's own command topic. None routes them by name.
        """
        for topic in topics:
            shard = (
                db_shard
                if db_shard is not None
                else DbShardResolver.for_topic(topic, non_target_db_shard=non_target_db_shard)
            )
            EphemeralStore.instance(db_shard=shard).xtrim(topic, maxlen, approximate=False)

    @classmethod
    def topics(cls, key: str, scope: str, db_shard: int = 0) -> list[Any]:
        """List the streams of one kind in a scope on a db_shard.

        Args:
            key: Stream kind, e.g. TELEMETRY.
            scope: Scope name.
            db_shard: db_shard to list (a pattern can't be routed by name).

        Returns:
            The sorted stream names.
        """
        return sorted(
            set(
                EphemeralStore.instance(db_shard=db_shard).scan_iter(
                    match=f"{scope}__{key}__*", type="stream", count=100
                )
            )
        )

    @classmethod
    def get_cnt(cls, topic: str, db_shard: int | None = None) -> int:
        """Return the received_count of the newest message in a topic.

        Args:
            topic: Topic name.
            db_shard: Explicit db_shard or None to route by the topic name.

        Returns:
            The received count or 0 if the topic is empty.
        """
        _, packet = cls.store_for_topic(topic, db_shard).get_newest_message(topic)
        if packet:
            return int(packet[b"received_count"])
        else:
            return 0

    @classmethod
    def write_topic(
        cls,
        topic: str,
        msg_hash: dict[Any, Any],
        id: str | None = "*",
        maxlen: int | None = None,
        approximate: bool = True,
        db_shard: int | None = None,
        minid: str | None = None,
        queued: bool = False,
    ) -> Any:
        """Add a message to a topic.

        Args:
            topic: Topic name.
            msg_hash: Message fields.
            id: Message id, "*" (or None) to generate one.
            maxlen: Trim the topic to about this length.
            approximate: Whether maxlen / minid trimming is approximate.
            db_shard: Explicit db_shard or None to route by the topic name.
            minid: Trim messages older than this id.
            queued: Write through EphemeralStoreQueued (batched writes) rather than immediately.

        Returns:
            The message id, or None for a queued write.
        """
        if db_shard is None:
            db_shard = DbShardResolver.for_topic(topic)
        if queued:
            return EphemeralStoreQueued.instance(db_shard=db_shard).write_topic(
                topic, msg_hash, id, maxlen, approximate, minid=minid
            )
        return EphemeralStore.instance(db_shard=db_shard).write_topic(
            topic, msg_hash, id, maxlen, approximate, minid=minid
        )

    @classmethod
    def stream_max_age_seconds(cls) -> float:
        """Configured safety max age in seconds (<= 0 means disabled)"""
        value = os.environ.get("OPENC3_STREAM_MAX_AGE_SECONDS")
        if value is None:
            return cls.STREAM_MAX_AGE_DEFAULT_SECONDS
        if not value.strip():
            return 0.0
        # Strictly parse and reject nan / inf, which would raise when converted to
        # milliseconds on every write. A typo keeps the safety cap at the default
        # rather than disabling it.
        try:
            seconds = float(value)
        except ValueError:
            seconds = math.nan
        if math.isfinite(seconds):
            return seconds
        from openc3.utilities.logger import Logger

        Logger.warn(
            f"OPENC3_STREAM_MAX_AGE_SECONDS of '{value}' is invalid, using {cls.STREAM_MAX_AGE_DEFAULT_SECONDS}"
        )
        return cls.STREAM_MAX_AGE_DEFAULT_SECONDS

    @classmethod
    def stream_max_age_ms(cls) -> int:
        """Cached safety max age in milliseconds (0 means disabled)"""
        if cls._stream_max_age_ms is None:
            seconds = cls.stream_max_age_seconds()
            if seconds <= 0:
                cls._stream_max_age_ms = 0
            elif seconds < cls.STREAM_MAX_AGE_MIN_SECONDS:
                from openc3.utilities.logger import Logger

                Logger.warn(
                    f"OPENC3_STREAM_MAX_AGE_SECONDS of {seconds} is below the minimum, "
                    f"using {cls.STREAM_MAX_AGE_MIN_SECONDS}"
                )
                cls._stream_max_age_ms = cls.STREAM_MAX_AGE_MIN_SECONDS * 1000
            else:
                cls._stream_max_age_ms = int(seconds * 1000)
        return cls._stream_max_age_ms

    @classmethod
    def stream_safety_minid(cls, id="*", max_age_ms=None):
        """Calculates the MINID to pass to XADD to cap the age of entries in a target stream.

        The cap is anchored to the id being written (or now for auto generated ids) so an
        explicitly id'd entry (e.g. decom reusing the raw packet id) is never trimmed by its own add.
        max_age_ms defaults to the configured stream_max_age_ms.
        Returns None if the safety cap is disabled.
        """
        if max_age_ms is None:
            max_age_ms = cls.stream_max_age_ms()
        if max_age_ms <= 0:
            return None
        if not id or id == "*":
            base_ms = int(time.time() * 1000)
        else:
            entry_id = id.decode() if isinstance(id, bytes) else str(id)
            base_ms = int(entry_id.partition("-")[0])
        minid_ms = base_ms - max_age_ms
        if minid_ms <= 0:
            return None
        return str(minid_ms)

    @classmethod
    def log_stream_safety_minid(cls, target_name, cmd_or_tlm, scope):
        """Calculates the MINID for a TELEMETRY__ / COMMAND__ stream write which also never
        trims younger than log_stream_min_age_seconds. The resulting max age is cached per stream.
        """
        key = (scope, target_name, cmd_or_tlm)
        max_age_ms = cls._log_stream_max_age_ms.get(key)
        if max_age_ms is None:
            max_age_ms = cls.log_stream_max_age_ms(target_name, cmd_or_tlm, scope)
            if max_age_ms is None:
                return None  # Log cycle time unknown so don't cap yet
            cls._log_stream_max_age_ms[key] = max_age_ms
        return cls.stream_safety_minid(max_age_ms=max_age_ms)

    @classmethod
    def log_stream_max_age_ms(cls, target_name, cmd_or_tlm, scope):
        """Max age in milliseconds for a TELEMETRY__ / COMMAND__ stream (0 means disabled)
        or None if the log cycle time couldn't be determined. Guessing the log cycle time
        could trim data historical streaming still needs, so the stream isn't capped until a
        lookup (retried every LOG_CYCLE_LOOKUP_RETRY_SECONDS) succeeds.
        """
        max_age_ms = cls.stream_max_age_ms()
        if max_age_ms <= 0:
            return max_age_ms
        key = (scope, target_name, cmd_or_tlm)
        now = time.monotonic()
        retry_at = cls._log_cycle_lookup_retry_at.get(key)
        if retry_at is not None and now < retry_at:
            return None
        try:
            min_age_ms = cls.log_stream_min_age_seconds(target_name, cmd_or_tlm, scope) * 1000
        except Exception as error:
            from openc3.utilities.logger import Logger

            Logger.warn(
                f"Unable to determine log cycle time for {target_name} {cmd_or_tlm}, stream age not capped: {error}"
            )
            cls._log_cycle_lookup_retry_at[key] = now + cls.LOG_CYCLE_LOOKUP_RETRY_SECONDS
            return None
        cls._log_cycle_lookup_retry_at.pop(key, None)
        return max(max_age_ms, min_age_ms)

    @classmethod
    def log_stream_min_age_seconds(cls, target_name, cmd_or_tlm, scope):
        """Minimum age to retain in a TELEMETRY__ / COMMAND__ stream so the log microservice
        and historical streaming always have the data not yet moved to the bucket.
        Raises if the TargetModel lookup fails.
        """
        from openc3.models.target_model import TargetModel

        cycle_time = cls.DEFAULT_LOG_CYCLE_TIME_SECONDS
        model = TargetModel.get(name=target_name, scope=scope)
        if model:
            field = "cmd_log_cycle_time" if cmd_or_tlm == "CMD" else "tlm_log_cycle_time"
            value = int(model.get(field) or 0)
            if value > 0:
                cycle_time = value
        return 2 * (cycle_time + cls.LOG_CLEANUP_DELAY_SECONDS)

    @classmethod
    def clear_stream_max_age_cache(cls):
        cls._stream_max_age_ms = None
        cls._log_stream_max_age_ms = {}
        cls._log_cycle_lookup_retry_at = {}

    @classmethod
    def read_topics(
        cls,
        topics: Sequence[str],
        offsets: Sequence[Any] | None = None,
        timeout_ms: int | None = 1000,
        count: int | None = None,
        db_shard: int | None = None,
        non_target_db_shard: int | None = None,
    ) -> Generator[tuple[str, str, dict[Any, Any], Any], None, Any]:
        """Read new messages from topics which may be spread across db_shards.

        Topics on one db_shard are read with one XREAD. Otherwise each db_shard is
        read in turn, splitting timeout_ms between them (but at least
        DbShardResolver.MIN_SPLIT_TIMEOUT_MS each).

        Args:
            topics: Topic names.
            offsets: Offset to read after for each topic, or None to continue
                from the offsets of the last read.
            timeout_ms: How long to block waiting for messages, None to not block.
            count: Maximum messages per topic.
            db_shard: Read every topic from this db_shard rather than routing them.
            non_target_db_shard: db_shard for topics which don't belong to a target, e.g. the
                reader's own command topic. None routes them by name.

        Yields:
            (topic, msg_id, msg_hash, redis) for each message.

        Returns:
            The XREAD result (the generator's return value).
        """
        if db_shard is not None:
            return (
                yield from EphemeralStore.instance(db_shard=db_shard).read_topics(topics, offsets, timeout_ms, count)
            )

        groups = DbShardResolver.group_topics(topics, offsets, non_target_db_shard=non_target_db_shard)
        if len(groups) <= 1:
            # Fast path: everything is on one db_shard so read with one XREAD
            shard = next(iter(groups), non_target_db_shard or 0)
            return (yield from EphemeralStore.instance(db_shard=shard).read_topics(topics, offsets, timeout_ms, count))

        # Take every db_shard's starting offsets before blocking on any of them, like
        # a single XREAD does. Otherwise a db_shard's offsets would be taken only when
        # it's first read and messages written while waiting on the others would be skipped.
        if not offsets:
            for group_db_shard, (group_topics, _) in groups.items():
                group_offsets = EphemeralStore.instance(db_shard=group_db_shard).update_topic_offsets(group_topics)
                groups[group_db_shard] = (group_topics, group_offsets)
        timeout_per_db_shard = DbShardResolver.split_timeout_ms(timeout_ms, len(groups))
        results = []
        for group_db_shard, (group_topics, group_offsets) in groups.items():
            result = yield from EphemeralStore.instance(db_shard=group_db_shard).read_topics(
                group_topics, group_offsets, timeout_per_db_shard, count
            )
            if result:
                results.extend(result.items() if isinstance(result, dict) else result)
        return results

    @classmethod
    def get_newest_message(cls, topic: str, db_shard: int | None = None) -> Any:
        """Return the newest message in a topic.

        Args:
            topic: Topic name.
            db_shard: Explicit db_shard or None to route by the topic name.

        Returns:
            (msg_id, msg_hash) or (None, None).
        """
        return cls.store_for_topic(topic, db_shard).get_newest_message(topic)

    @classmethod
    def get_oldest_message(cls, topic: str, db_shard: int | None = None) -> Any:
        """Return the oldest message in a topic.

        Args:
            topic: Topic name.
            db_shard: Explicit db_shard or None to route by the topic name.

        Returns:
            (msg_id, msg_hash) or None if the topic is empty.
        """
        return cls.store_for_topic(topic, db_shard).get_oldest_message(topic)

    @classmethod
    def trimmed_past(cls, topic: str, offset: str, db_shard: int | None = None) -> bool:
        """Return whether entries after offset may have been trimmed from topic.

        Trimming drops the oldest entries first, so this is true when the oldest
        entry left is newer than offset. That doesn't prove anything was lost:
        the trim might only have dropped offset itself and entries before it.
        An empty topic was trimmed past any offset, so a reader that checks after
        reading entries still gets True if a later trim removed every entry.

        Args:
            topic: Topic name.
            offset: Stream ID the reader last read, e.g. "1700000000000-0".
            db_shard: Explicit db_shard or None to route by the topic name.

        Returns:
            True if the oldest entry is newer than offset or the topic is empty.
            False when offset is "0-0".
        """
        offset_id = cls.parse_stream_id(offset)
        if offset_id is None or offset_id == (0, 0):
            return False
        oldest = cls.get_oldest_message(topic, db_shard)
        if not oldest:
            return True
        oldest_id = cls.parse_stream_id(oldest[0])
        if oldest_id is None:
            return False
        return oldest_id > offset_id

    @staticmethod
    def parse_stream_id(stream_id: str | bytes | None) -> tuple[int, int] | None:
        """Split a stream ID into numbers that compare in stream order.

        Args:
            stream_id: Stream ID such as "1700000000000-0", or just the milliseconds.

        Returns:
            (milliseconds, sequence), or None if stream_id isn't a stream ID.
        """
        if isinstance(stream_id, bytes):
            stream_id = stream_id.decode()
        match = re.fullmatch(r"(\d+)(?:-(\d+))?", str(stream_id))
        if not match:
            return None
        return (int(match[1]), int(match[2] or 0))

    @classmethod
    def get_last_offset(cls, topic: str, db_shard: int | None = None) -> Any:
        """Return the id of the newest message in a topic.

        Args:
            topic: Topic name.
            db_shard: Explicit db_shard or None to route by the topic name.

        Returns:
            The id, or "0-0" if the topic is empty.
        """
        return cls.store_for_topic(topic, db_shard).get_last_offset(topic)

    @classmethod
    def update_topic_offsets(
        cls, topics: Sequence[str], db_shard: int | None = None, non_target_db_shard: int | None = None
    ) -> list[Any]:
        """Start (or continue) reading topics from their current offsets.

        Args:
            topics: Topic names.
            db_shard: Explicit db_shard or None to route each topic by its name.
            non_target_db_shard: db_shard for topics which don't belong to a target, e.g. the
                reader's own command topic. None routes them by name.

        Returns:
            The offset of each topic, in the order given.
        """
        if db_shard is not None:
            return EphemeralStore.instance(db_shard=db_shard).update_topic_offsets(topics)

        groups = DbShardResolver.group_topics(topics, non_target_db_shard=non_target_db_shard)
        if len(groups) <= 1:
            shard = next(iter(groups), non_target_db_shard or 0)
            return EphemeralStore.instance(db_shard=shard).update_topic_offsets(topics)

        offsets_by_topic = {}
        for group_db_shard, (group_topics, _) in groups.items():
            group_offsets = EphemeralStore.instance(db_shard=group_db_shard).update_topic_offsets(group_topics)
            offsets_by_topic.update(zip(group_topics, group_offsets, strict=True))
        return [offsets_by_topic[topic] for topic in topics]

    @classmethod
    def trim_topic(
        cls, topic: str, minid: str, approximate: bool = True, limit: int = 0, db_shard: int | None = None
    ) -> Any:
        """Trim messages older than minid from a topic.

        Args:
            topic: Topic name.
            minid: Oldest id to keep.
            approximate: Whether the trim is approximate.
            limit: Maximum entries to trim.
            db_shard: Explicit db_shard or None to route by the topic name.

        Returns:
            The number of messages trimmed.
        """
        return cls.store_for_topic(topic, db_shard).trim_topic(topic, minid, approximate, limit=limit)

    @classmethod
    def target_name_from_topic(cls, topic):
        """Extract the target name from the {TARGET} hash tag in a topic like
        DEFAULT__TELEMETRY__{INST}__HEALTH_STATUS. Returns None if there is none."""
        # [^{}] (not [^}]) keeps this linear: target names never contain braces
        match = re.search(r"__\{([^{}]+)\}__", topic)
        return match.group(1) if match else None

    @classmethod
    def group_topics_by_db_shard(cls, topics: Sequence[str], target_pattern: str, scope: str) -> dict[int, list[str]]:
        """Group topics by db_shard. Topics matching target_pattern are db_sharded; others go to db_shard 0.

        read_topics groups topics itself so this is only needed to know the groups.

        Args:
            topics: Topic names.
            target_pattern: Substring identifying target topics (e.g. 'CMD}TARGET__', '__TELEMETRY__').
            scope: Scope name for the db_shard lookup.

        Returns:
            {db_shard: [topic, ...]}.
        """
        groups: dict[int, list[str]] = {}
        for topic in topics:
            if target_pattern in topic:
                target_name = DbShardResolver.target_name_for_topic(topic)
                if target_name is None and "TARGET__" in target_pattern and "TARGET__" in topic:
                    target_name = topic.split("TARGET__")[1]
                db_shard = DbShardResolver.for_target(target_name, scope=scope)
            else:
                db_shard = 0
            groups.setdefault(db_shard, []).append(topic)
        return groups

    @staticmethod
    def all_same_db_shard(db_shard_groups: dict[int, Any]) -> bool:
        """Check if all db_shard groups resolve to a single db_shard (fast path).

        Args:
            db_shard_groups: Groups from group_topics_by_db_shard.

        Returns:
            True if there's at most one group.
        """
        return len(db_shard_groups) <= 1

    @classmethod
    def write_ack(
        cls, topic: str, result: Any, msg_id: str, db_shard: int | None = None, non_target_db_shard: int | None = None
    ) -> None:
        """Build the ACK topic from a command/router topic and write the ack.

        The ack topic routes like the command topic so it's written to the db_shard
        the command was read from when given the same non_target_db_shard.

        Args:
            topic: The command topic the message was read from.
            result: The ack result.
            msg_id: Id of the message being acked.
            db_shard: Explicit db_shard or None to route the ack topic by its name.
            non_target_db_shard: db_shard for the ack if it doesn't belong to a target.
                None routes it by name.
        """
        ack_topic = topic.split("__")
        ack_topic[1] = "ACK" + ack_topic[1]
        ack_topic = "__".join(ack_topic)
        if db_shard is None:
            db_shard = DbShardResolver.for_topic(ack_topic, non_target_db_shard=non_target_db_shard)
        Topic.write_topic(ack_topic, {"result": result, "id": msg_id}, "*", 100, db_shard=db_shard)
