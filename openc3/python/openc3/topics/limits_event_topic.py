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
import re
import time
from typing import TYPE_CHECKING, Any

from openc3.system.system import System
from openc3.topics.topic import Topic
from openc3.utilities.db_shard_resolver import DbShardResolver
from openc3.utilities.json import JsonDecoder, JsonEncoder
from openc3.utilities.logger import Logger
from openc3.utilities.store import Store


if TYPE_CHECKING:
    from openc3.packets.packet import Packet


# LimitsEventTopic keeps track of not only the <SCOPE>__openc3_limits_events topic
# but also the ancillary key value stores. The LIMITS_CHANGE event updates the
# <SCOPE>__current_limits key. The LIMITS_SET event updates the <SCOPE>__limits_sets.
# The LIMITS_SETTINGS event updates the <SCOPE>__current_limits_settings.
# While this isn't a clean separation of topics (streams) and models (key-value)
# it helps maintain consistency as the topic and model are linked.
class LimitsEventTopic(Topic):
    LIMITS_GROUP_PACKET = "LIMITS_GROUP"

    # Limits groups are stored in <SCOPE>__limits_groups under <TARGET>__<GROUP>.
    # Group names can't contain a double underscore so the key is unambiguous.
    @classmethod
    def limits_group_key(cls, target_name, group_name):
        return f"{target_name}__{group_name}"

    # Returns the target name and group name of a store key. Groups stored before
    # they were owned by a target have no target name.
    @classmethod
    def split_limits_group_key(cls, key):
        parts = key.split("__", 1)
        if len(parts) == 1:
            return None, key
        return parts[0], parts[1]

    @classmethod
    def _limits_groups(cls, scope):
        groups = Store.hgetall(f"{scope}__limits_groups") or {}
        return {(k.decode() if isinstance(k, bytes) else k): v for k, v in groups.items()}

    # Finds the store key of a limits group from the arguments passed to the
    # limits group APIs: either a target name and group name or just a group name.
    # A group name alone must only be defined by one target. It can also be the
    # TARGET__GROUP key returned by get_limits_groups for a name several targets share.
    @classmethod
    def find_limits_group(cls, target_name, group_name, scope):
        group_name = str(group_name).upper()
        keys = list(cls._limits_groups(scope).keys())
        # Like Ruby an empty target name is a target name, not an omitted one
        if target_name is not None:
            target_name = str(target_name).upper()
            key = cls.limits_group_key(target_name, group_name)
            if key in keys:
                return key
            raise RuntimeError(
                f"LIMITS_GROUP {target_name} {group_name} undefined. Ensure target {target_name} contains the line: LIMITS_GROUP {group_name}"
            )

        # An exact match is a TARGET__GROUP key or a group stored before groups were owned by a target
        if group_name in keys:
            return group_name

        matches = [key for key in keys if cls.split_limits_group_key(key)[1] == group_name]
        if len(matches) == 0:
            raise RuntimeError(
                f"LIMITS_GROUP {group_name} undefined. Ensure your telemetry definition contains the line: LIMITS_GROUP {group_name}"
            )
        if len(matches) == 1:
            return matches[0]
        targets = sorted(cls.split_limits_group_key(key)[0] for key in matches)
        raise RuntimeError(
            f"LIMITS_GROUP {group_name} is defined by targets {', '.join(targets)}. "
            f"Specify the target name and the group name, e.g. ('{targets[0]}', '{group_name}')."
        )

    # Returns the store key of the group named by a limits group event. Events without
    # a target name (written before groups were owned by a target) name a group defined
    # by only one target.
    @classmethod
    def limits_group_event_key(cls, event, scope):
        target_name = event.get("target_name")
        group_name = event.get("group_name")
        if target_name:
            return cls.limits_group_key(target_name, group_name)
        try:
            return cls.find_limits_group(None, group_name, scope)
        except RuntimeError:
            return None

    # Whether a limits group event applies to the items of nested groups.
    # Only events which say otherwise (cascade: False) don't.
    @classmethod
    def limits_group_event_cascade(cls, event):
        return event.get("cascade") is not False

    # Returns the items in a limits group grouped by target and packet, or None if the
    # group is undefined. Reads the store directly to avoid a circular reference to TargetModel.
    # key is the store key of the group (see limits_group_key). cascade is whether
    # to include the items of nested groups.
    @classmethod
    def limits_group_items(cls, key, scope, cascade=True):
        if key is None:
            return None
        groups = cls._limits_groups(scope)
        if key not in groups:
            return None
        items = {}
        cls._expand_limits_group(key, groups, items, set(), set(), cascade)
        return items

    # Returns the store keys of a group and, with cascade, of every defined group
    # nested below it. These are the groups whose own enabled flag a
    # LIMITS_GROUP_ENABLE_STATE event sets or clears (see limits_group_settings).
    # Empty if the group is undefined.
    @classmethod
    def limits_group_keys(cls, key, scope, cascade=True):
        if key is None:
            return []
        groups = cls._limits_groups(scope)
        if key not in groups:
            return []
        if not cascade:
            return [key]
        visited = set()
        cls._expand_limits_group(key, groups, {}, visited, set(), True)
        return [group for group in visited if group in groups]

    # A group can be disabled itself (by disable_limits_group with cascade False)
    # independent of its members. Groups without a setting are enabled. Returns
    # the settings keyed by group store key, e.g. {"enabled": False}.
    @classmethod
    def limits_group_settings(cls, scope):
        settings = Store.hgetall(f"{scope}__limits_group_settings") or {}
        return {(key.decode() if isinstance(key, bytes) else key): json.loads(value) for key, value in settings.items()}

    # Nested groups are members named <TARGET> LIMITS_GROUP <GROUP>. They have no limits
    # of their own so expand them into the items of the child group, unless cascade
    # is False in which case they're skipped. Children which aren't defined (yet) are
    # ignored and each group is only expanded once which also guards against cycles.
    # seen holds the items already added.
    @classmethod
    def _expand_limits_group(cls, key, groups, items, visited, seen, cascade=True):
        if key in visited:
            return
        visited.add(key)
        group = groups.get(key)
        if group is None:
            return
        for target_name, packet_name, item_name in json.loads(group):
            if packet_name == cls.LIMITS_GROUP_PACKET:
                if cascade:
                    cls._expand_limits_group(
                        cls.limits_group_key(target_name, item_name), groups, items, visited, seen, cascade
                    )
            # A set rather than a scan of the item list since groups can contain many thousands of items
            elif (target_name, packet_name, item_name) not in seen:
                seen.add((target_name, packet_name, item_name))
                items.setdefault(target_name, {}).setdefault(packet_name, []).append(item_name)

    # How long the set of active db_shards is cached. Every limits event is
    # written to every active db_shard, and looking them up reads and parses every
    # target, which is too slow to do per event when many items change state.
    # Only LIMITS_CHANGE events use the cache, so a target added on a new db_shard
    # gets them within this time. Decom microservices ignore LIMITS_CHANGE events,
    # and the events that change their limits always look up the current db_shards.
    ACTIVE_DB_SHARDS_CACHE_TIMEOUT = 10  # seconds
    _active_db_shards_cache = {}

    @classmethod
    def _active_db_shards(cls, scope: str, use_cache: bool = True) -> frozenset[int]:
        """Collect all unique target db_shards from TargetModel.

        Args:
            scope: Scope name.
            use_cache: Whether to return the cached db_shards if they haven't timed out.
                The db_shards are cached either way.

        Returns:
            The db_shards, always including 0.
        """
        now = time.monotonic()
        cached = cls._active_db_shards_cache.get(scope)
        if use_cache and cached and now < cached[0]:
            return cached[1]

        db_shards = frozenset(DbShardResolver.active_db_shards([f"{scope}__openc3_targets"]))
        cls._active_db_shards_cache[scope] = (now + cls.ACTIVE_DB_SHARDS_CACHE_TIMEOUT, db_shards)
        return db_shards

    @classmethod
    def clear_active_db_shards_cache(cls):
        cls._active_db_shards_cache = {}

    # publish: Whether to write the event to the limits events stream. When False
    #   only the store is updated, which a decom microservice uses while resyncing
    #   so the resync can't flood the stream it is recovering from.
    @classmethod
    def write(cls, event, scope, publish=True):
        match event["type"]:
            case "LIMITS_CHANGE":
                # The current_limits hash keeps only the current limits state of items
                # It is used by the API to determine the overall limits state.
                # When the event originates from a stored packet in a non-PROCESS mode
                # (LOG or DISABLE), skip updating current_limits so that historical
                # data does not affect the real-time overall limits state or the
                # out_of_limits API response.
                if not event.get("suppress_stored"):
                    field = f"{event['target_name']}__{event['packet_name']}__{event['item_name']}"
                    Store.hset(f"{scope}__current_limits", field, event["new_limits_state"])

            case "LIMITS_SETTINGS":
                # Limits updated in limits_api.rb to avoid circular reference to TargetModel
                if cls.sets(scope=scope).get(event["limits_set"], None) is None:
                    Store.hset(f"{scope}__limits_sets", event["limits_set"], "false")

                field = f"{event['target_name']}__{event['packet_name']}__{event['item_name']}"
                limits_settings = Store.hget(f"{scope}__current_limits_settings", field)
                if limits_settings:
                    limits_settings = json.loads(limits_settings)
                else:
                    limits_settings = {}
                limits = {}
                limits["red_low"] = event["red_low"]
                limits["yellow_low"] = event["yellow_low"]
                limits["yellow_high"] = event["yellow_high"]
                limits["red_high"] = event["red_high"]
                if event.get("green_low") is not None and event.get("green_high") is not None:
                    limits["green_low"] = event["green_low"]
                    limits["green_high"] = event["green_high"]
                limits_settings[event["limits_set"]] = limits
                if event.get("persistence"):
                    limits_settings["persistence_setting"] = event["persistence"]
                if event.get("enabled", None) is not None:
                    limits_settings["enabled"] = event["enabled"]
                Store.hset(
                    f"{scope}__current_limits_settings",
                    field,
                    json.dumps(limits_settings),
                )

            case "LIMITS_ENABLE_STATE":
                field = f"{event['target_name']}__{event['packet_name']}__{event['item_name']}"
                limits_settings = Store.hget(f"{scope}__current_limits_settings", field)
                if limits_settings:
                    limits_settings = json.loads(limits_settings)
                else:
                    limits_settings = {}
                limits_settings["enabled"] = event["enabled"]
                Store.hset(
                    f"{scope}__current_limits_settings",
                    field,
                    json.dumps(limits_settings),
                )
                if not event.get("enabled", False):
                    cls.clear_disabled_current_limits([field], scope)

            case "LIMITS_GROUP_ENABLE_STATE":
                # Groups can contain many thousands of items so read and write the settings in bulk
                fields = []
                key = cls.limits_group_event_key(event, scope)
                cascade = cls.limits_group_event_cascade(event)
                # Only disabling with cascade false disables the group itself, so a group of
                # only nested groups can be disabled on its own. Otherwise the group, and with
                # cascade every group below it, follows its members again: with cascade they're
                # all changed too, and a later change to any member then shows in the group.
                group_keys = cls.limits_group_keys(key, scope, cascade)
                if group_keys:
                    if not cascade and not event["enabled"]:
                        Store.hset(f"{scope}__limits_group_settings", key, json.dumps({"enabled": False}))
                    else:
                        Store.hdel(f"{scope}__limits_group_settings", *group_keys)
                for target_name, packets in (cls.limits_group_items(key, scope, cascade) or {}).items():
                    for packet_name, item_names in packets.items():
                        for item_name in item_names:
                            fields.append(f"{target_name}__{packet_name}__{item_name}")
                if fields:
                    all_settings = Store.hmget(f"{scope}__current_limits_settings", fields)
                    updates = {}
                    for field, limits_settings in zip(fields, all_settings, strict=True):
                        limits_settings = json.loads(limits_settings) if limits_settings else {}
                        limits_settings["enabled"] = event["enabled"]
                        updates[field] = json.dumps(limits_settings)
                    Store.hset(f"{scope}__current_limits_settings", mapping=updates)
                    if not event.get("enabled", False):
                        cls.clear_disabled_current_limits(fields, scope)

            case "LIMITS_STATE_COLOR":
                # Persist the state color so it survives a decom microservice restart (applied by sync_system)
                field = f"{event['target_name']}__{event['packet_name']}__{event['item_name']}"
                limits_settings = Store.hget(f"{scope}__current_limits_settings", field)
                if limits_settings:
                    limits_settings = json.loads(limits_settings)
                else:
                    limits_settings = {}
                if limits_settings.get("state_colors") is None:
                    limits_settings["state_colors"] = {}
                limits_settings["state_colors"][event["state_name"]] = event["color"]
                Store.hset(
                    f"{scope}__current_limits_settings",
                    field,
                    json.dumps(limits_settings),
                )

            case "LIMITS_SET":
                sets = cls.sets(scope=scope)
                if sets.get(event["set"]) is None:
                    raise RuntimeError(f"Limits set '{event['set']}' does not exist")

                # Set all existing sets to "false"
                sets = dict.fromkeys(sets, "false")
                sets[event["set"]] = "true"  # Enable the requested set
                Store.hset(f"{scope}__limits_sets", mapping=sets)
            case _:
                raise RuntimeError(f"Invalid limits event type '{event['type']}'")

        if not publish:
            return

        # Write to all active db_shards so each decom microservice can read limits events inline.
        # Only LIMITS_CHANGE events are frequent enough to need the cache. The rest change
        # decom limits so they must reach a decom on a db_shard that was just added.
        msg_hash = {"event": json.dumps(event, cls=JsonEncoder)}
        for db_shard in cls._active_db_shards(scope, use_cache=event["type"] == "LIMITS_CHANGE"):
            Topic.write_topic(f"{scope}__openc3_limits_events", msg_hash, "*", 1000, db_shard=db_shard)

    # Remove the JSON encoding to return hashes directly
    @classmethod
    def read(cls, offset=None, count=100, scope=None):
        final_result = []
        topic = f"{scope}__openc3_limits_events"
        if offset is not None:
            for _topic, msg_id, msg_hash, _redis in Topic.read_topics([topic], [offset], None, count):
                # result = Topic.read_topics([topic], [offset], None, count)
                # if len(result) != 0:
                # result is a hash with the topic key followed by an array of results
                # This returns just the array of arrays [[offset, hash], [offset, hash], ...]
                final_result.append([msg_id, msg_hash])
        else:
            result = Topic.get_newest_message(topic)
            # get_newest_message returns (None, None) when the stream is empty
            if result and result[0] is not None:
                final_result = [result]
        parsed_result = []
        for offset, hash in final_result:
            parsed_result.append([offset, json.loads(hash[b"event"], cls=JsonDecoder)])
        return parsed_result

    @classmethod
    def out_of_limits(cls, scope):
        out_of_limits = []
        limits = Store.hgetall(f"{scope}__current_limits")
        # decode the binary string keys to strings
        limits = {k.decode(): v.decode() for (k, v) in limits.items()}
        for item, limits_state in limits.items():
            if limits_state in [
                "RED",
                "RED_HIGH",
                "RED_LOW",
                "YELLOW",
                "YELLOW_HIGH",
                "YELLOW_LOW",
            ]:
                target_name, packet_name, item_name = item.split("__")
                out_of_limits.append([target_name, packet_name, item_name, limits_state])
        return out_of_limits

    # Returns all the limits sets as keys with the value 'true' or 'false'
    # where only the active set is 'true'
    #
    # @return [Hash{String => String}] Set name followed by 'true' if enabled else 'false'
    @classmethod
    def sets(cls, scope):
        sets = Store.hgetall(f"{scope}__limits_sets")
        # decode the binary string keys to strings
        return {k.decode(): v.decode() for (k, v) in sets.items()}

    @classmethod
    def current_set(cls, scope):
        sets = LimitsEventTopic.sets(scope=scope)
        # Lookup the key with a true value because there should only ever be one
        try:
            return list(sets.keys())[list(sets.values()).index("true")]
        except ValueError:
            return "DEFAULT"

    # Cleanups up the current_limits and current_limits_settings keys for
    # a target or target/packet combination
    @classmethod
    def delete(cls, target_name, packet_name=None, scope=None):
        limits = Store.hgetall(f"{scope}__current_limits")
        # decode the binary string keys to strings
        limits = {k.decode(): v for (k, v) in limits.items()}
        for item, _ in limits.items():
            if packet_name:
                if re.match(rf"^{target_name}__{packet_name}__", item):
                    Store.hdel(f"{scope}__current_limits", item)
            else:
                if re.match(rf"^{target_name}__", item):
                    Store.hdel(f"{scope}__current_limits", item)

        limits_settings = Store.hgetall(f"{scope}__current_limits_settings")
        # decode the binary string keys to strings
        limits_settings = {k.decode(): v for (k, v) in limits_settings.items()}
        for item, _ in limits_settings.items():
            if packet_name:
                if re.match(rf"^{target_name}__{packet_name}__", item):
                    Store.hdel(f"{scope}__current_limits_settings", item)
            else:
                if re.match(rf"^{target_name}__", item):
                    Store.hdel(f"{scope}__current_limits_settings", item)

        # Removing the target removes its groups so a reinstalled target, or a new
        # group with the same name, doesn't start disabled
        if not packet_name:
            groups = [
                group.decode() if isinstance(group, bytes) else group
                for group in (Store.hkeys(f"{scope}__limits_group_settings") or [])
            ]
            groups = [group for group in groups if group.startswith(f"{target_name}__")]
            if groups:
                Store.hdel(f"{scope}__limits_group_settings", *groups)

    # Removes a limits set from the limits_sets hash and from the
    # current_limits_settings of every item. Note that the set is not removed
    # from the TargetModel packet definitions; that is cleaned up on the next
    # plugin install. Running microservices will continue to hold the set in
    # memory until they restart and resync from current_limits_settings.
    @classmethod
    def delete_set(cls, set_name, scope):
        set_name = str(set_name)
        limits_settings = Store.hgetall(f"{scope}__current_limits_settings")
        # decode the binary string keys to strings
        limits_settings = {k.decode(): v for (k, v) in limits_settings.items()}
        # Collect all changed items and write them back in a single hset to
        # avoid a Redis round trip per item (this hash can be large)
        updates = {}
        for item, settings in limits_settings.items():
            settings = json.loads(settings)
            if set_name in settings:
                del settings[set_name]
                updates[item] = json.dumps(settings)
        if updates:
            Store.hset(f"{scope}__current_limits_settings", mapping=updates)
        Store.hdel(f"{scope}__limits_sets", set_name)

    # Returns True if limits events written after previous_id were trimmed from the
    # stream before they were read. The stream keeps ~1000 entries so a flood of
    # LIMITS_CHANGE events can trim events a slow reader hasn't processed yet.
    # Stream IDs always increase, so if the oldest remaining entry is newer than the
    # last entry read, the entries in between are gone. This can also report a gap
    # when only previous_id itself was trimmed, which just causes an extra resync.
    @classmethod
    def events_trimmed(cls, previous_id, scope, db_shard=0):
        # 0-0 means the stream was empty when the reader started
        if previous_id is None or previous_id == "0-0":
            return False
        oldest = Topic.get_oldest_message(f"{scope}__openc3_limits_events", db_shard=db_shard)
        if not oldest:
            return False
        oldest_id = oldest[0].decode() if isinstance(oldest[0], bytes) else oldest[0]
        return [int(x) for x in oldest_id.split("-")] > [int(x) for x in previous_id.split("-")]

    # Reload all limits state from the store, used to recover from missed limits events.
    # telemetry is the packets by target to update, default all in System
    @classmethod
    def resync_system(cls, scope, telemetry=None):
        System.set_limits_set(cls.current_set(scope), scope)
        cls.sync_system(scope, telemetry=telemetry)

    @classmethod
    def sync_system(cls, scope: str, telemetry: dict[str, dict[str, Any]] | None = None) -> None:
        """Update the local System limits from the saved limits settings.

        Restores the saved enabled, persistence, numeric limits, and state colors.
        Saved numeric limits are skipped for items with change limits and for
        limits sets where the item has custom limits, since they can be left over
        from before the item definition changed.

        Args:
            scope: The scope.
            telemetry: The packets by target name and packet name to update.
                Defaults to all of System. Decom microservices sharing a process
                pass just their own targets because disabling limits calls the
                target's limits change callback every time.
        """
        all_limits_settings = Store.hgetall(f"{scope}__current_limits_settings")
        # decode the binary string keys to strings
        all_limits_settings = {k.decode(): v for (k, v) in all_limits_settings.items()}
        if telemetry is None:
            telemetry = System.telemetry.all()
        disabled_fields = []
        for item, limits_settings in all_limits_settings.items():
            target_name, packet_name, item_name = item.split("__")
            target = telemetry.get(target_name, None)
            if target is not None:
                packet = target.get(packet_name, None)
                if packet is not None:
                    limits_settings = json.loads(limits_settings)
                    enabled = limits_settings.get("enabled", None)
                    persistence = limits_settings.get("persistence_setting", 1)
                    # Items with change limits (SEQUENCE, CHANGE, STATIC) don't have numeric limits. Saved
                    # numeric settings can be left over from before the item definition changed.
                    packet_item = packet.items.get(item_name)
                    change_type = packet_item.limits.change_type if packet_item is not None else None
                    for limits_set, settings in limits_settings.items():
                        if not isinstance(settings, dict):
                            continue
                        if limits_set == "state_colors":
                            for state_name, color in settings.items():
                                # Earlier versions of the Ruby API saved a cleared color as "" so treat it as cleared
                                System.limits.set_state_color(
                                    target_name, packet_name, item_name, state_name, color or None
                                )
                            continue
                        if change_type:
                            Logger.warn(
                                f"Ignoring saved {limits_set} limits settings for {target_name} {packet_name} {item_name} which has {change_type} limits"
                            )
                            continue
                        if (
                            packet_item is not None
                            and packet_item.limits_custom
                            and limits_set.upper() in packet_item.limits_custom
                        ):
                            Logger.warn(
                                f"Ignoring saved {limits_set} limits settings for {target_name} {packet_name} {item_name} which has custom limits"
                            )
                            # Persistence belongs to the item rather than the limits set so it still applies
                            saved_persistence = limits_settings.get("persistence_setting")
                            if saved_persistence is not None:
                                packet_item.limits.persistence_setting = int(saved_persistence)
                            continue
                        System.limits.set(
                            target_name,
                            packet_name,
                            item_name,
                            settings["red_low"],
                            settings["yellow_low"],
                            settings["yellow_high"],
                            settings["red_high"],
                            settings.get("green_low", None),
                            settings.get("green_high", None),
                            str(limits_set),
                            persistence,
                            enabled,
                        )
                    if enabled is not None:
                        if enabled:
                            System.limits.enable(target_name, packet_name, item_name)
                        else:
                            System.limits.disable(target_name, packet_name, item_name)
                            disabled_fields.append(item)
        cls.clear_disabled_current_limits(disabled_fields, scope)

    # Clear any limits state left in current_limits for disabled items in one pass.
    # Disabling an item only publishes a LIMITS_CHANGE (which clears its state) when
    # the decom microservice has a local state for it. After a decom restart the local
    # state is nil until the next packet, while current_limits can still hold the state
    # from before the restart. An item disabled while the decom wasn't running is the same.
    @classmethod
    def clear_disabled_current_limits(cls, fields, scope):
        if not fields:
            return
        states = Store.hmget(f"{scope}__current_limits", fields)
        updates = {field: "" for field, state in zip(fields, states, strict=True) if state}
        if updates:
            Store.hset(f"{scope}__current_limits", mapping=updates)

    @classmethod
    def process_event(
        cls, event: dict[str, Any], scope: str, telemetry: "dict[str, dict[str, Packet]] | None" = None
    ) -> None:
        """Process a single limits event and update the local System accordingly.

        Called inline by DecomMicroservice when reading from the limits events topic.

        Args:
            event: The decoded limits event, e.g. {"type": "LIMITS_SET", "set": "TVAC"}
            scope: COSMOS scope
            telemetry: Packets by target and packet name to update. Defaults to
                every telemetry packet in System.
        """
        if telemetry is None:
            telemetry = System.telemetry.all()
        match event["type"]:
            case "LIMITS_CHANGE":
                pass  # Ignore
            case "LIMITS_SETTINGS":
                target_name = event["target_name"]
                packet_name = event["packet_name"]
                item_name = event["item_name"]
                target = telemetry.get(target_name)
                if target:
                    packet = target.get(packet_name)
                    if packet:
                        enabled = event.get("enabled")
                        persistence = event.get("persistence", 1)
                        System.limits.set(
                            target_name,
                            packet_name,
                            item_name,
                            event["red_low"],
                            event["yellow_low"],
                            event["yellow_high"],
                            event["red_high"],
                            event.get("green_low"),
                            event.get("green_high"),
                            event["limits_set"],
                            persistence,
                            enabled,
                        )

            case "LIMITS_ENABLE_STATE":
                target_name = event["target_name"]
                packet_name = event["packet_name"]
                item_name = event["item_name"]
                target = telemetry.get(target_name)
                if target:
                    packet = target.get(packet_name)
                    if packet:
                        enabled = event.get("enabled", False)
                        if enabled:
                            System.limits.enable(target_name, packet_name, item_name)
                        else:
                            System.limits.disable(target_name, packet_name, item_name)

            case "LIMITS_GROUP_ENABLE_STATE":
                enabled = event.get("enabled", False)
                for target_name, packets in (
                    cls.limits_group_items(
                        cls.limits_group_event_key(event, scope), scope, cls.limits_group_event_cascade(event)
                    )
                    or {}
                ).items():
                    target = telemetry.get(target_name)
                    if not target:
                        continue
                    for packet_name, item_names in packets.items():
                        packet = target.get(packet_name)
                        if not packet:
                            continue
                        for item_name in item_names:
                            if item_name not in packet.items:
                                continue
                            # The stream offset has already advanced past this event so isolate
                            # failures to a single item rather than skipping the rest of the group
                            try:
                                if enabled:
                                    System.limits.enable(target_name, packet_name, item_name)
                                else:
                                    System.limits.disable(target_name, packet_name, item_name)
                            except Exception as error:
                                action = "enabling" if enabled else "disabling"
                                Logger.error(
                                    f"Error {action} limits for {target_name} {packet_name} {item_name}: {repr(error)}"
                                )

            case "LIMITS_STATE_COLOR":
                target_name = event["target_name"]
                packet_name = event["packet_name"]
                item_name = event["item_name"]
                target = telemetry.get(target_name)
                if target:
                    packet = target.get(packet_name)
                    if packet:
                        System.limits.set_state_color(
                            target_name, packet_name, item_name, event["state_name"], event["color"]
                        )

            case "LIMITS_SET":
                # Read the current set rather than the event's set. Decoms sharing a process
                # share System.limits_set, so a decom still catching up on old events must
                # not switch the others back to an obsolete set.
                System.set_limits_set(cls.current_set(scope), scope)
                # Items don't have to define every limits set (not even DEFAULT) so clear
                # the state of items left without limits rather than wait for their next packet.
                # Custom limits history is reset based on this event's set. These packets
                # belong only to this decom, which handles the events in order, so a set
                # that was left and became current again before this decom caught up
                # still loses its history.
                limits_set = System.limits_set(scope)
                changed_to = event.get("set") or limits_set
                for packets in telemetry.values():
                    for packet in packets.values():
                        packet.clear_limits_states_without_set(limits_set, changed_to=changed_to)

    # Update the local system based on limits events (standalone read loop).
    # Still available for non-decom consumers that need to sync limits.
    @classmethod
    def sync_system_thread_body(cls, scope):
        telemetry = System.telemetry.all()
        topics = [f"{scope}__openc3_limits_events"]
        for _, _, event, _ in Topic.read_topics(topics, timeout_ms=None):
            event = json.loads(event[b"event"], cls=JsonDecoder)
            cls.process_event(event, scope, telemetry=telemetry)
