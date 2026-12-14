# Copyright 2026 OpenC3, Inc.
# All Rights Reserved.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
# See LICENSE.md for more details.

# This file may also be used under the terms of a commercial license
# if purchased from OpenC3, Inc.

import json
import time
from typing import Any

from openc3.environment import OPENC3_SCOPE
from openc3.models.model import Model
from openc3.models.target_model import TargetModel
from openc3.utilities.json import JsonDecoder, JsonEncoder
from openc3.utilities.questdb_client import QuestDBClient, TlmItem
from openc3.utilities.store import Store
from openc3.utilities.store_queued import StoreQueued


class CvtModel(Model):
    packet_cache = {}
    override_cache = {}

    VALUE_TYPES = {"RAW", "CONVERTED", "FORMATTED"}

    @classmethod
    def build_json_from_packet(cls, packet, include_limits_states=True):
        return packet.decom(include_limits_states=include_limits_states)

    @classmethod
    def _store_for_target(cls, target_name, scope):
        """Get a Store instance routed to the correct db_shard for a target."""
        return Store.instance(db_shard=Store.db_shard_for_target(target_name, scope=scope))

    @classmethod
    def _store_queued_for_target(cls, target_name, scope):
        """Get a StoreQueued instance routed to the correct db_shard for a target."""
        return StoreQueued.instance(db_shard=Store.db_shard_for_target(target_name, scope=scope))

    @classmethod
    def delete(cls, target_name: str, packet_name: str, scope: str = OPENC3_SCOPE):
        """Delete the current value table for a target"""
        key = f"{scope}__tlm__{target_name}"
        tgt_pkt_key = key + f"__{packet_name}"
        CvtModel.packet_cache[tgt_pkt_key] = None
        cls._store_for_target(target_name, scope).hdel(key, packet_name)

    @classmethod
    def set(
        cls,
        hash: dict,
        target_name: str,
        packet_name: str,
        queued: bool = False,
        scope: str = OPENC3_SCOPE,
    ):
        """Set the current value table for a target, packet"""
        packet_json = json.dumps(hash, cls=JsonEncoder)
        key = f"{scope}__tlm__{target_name}"
        tgt_pkt_key = key + f"__{packet_name}"
        CvtModel.packet_cache[tgt_pkt_key] = [time.time(), hash]
        if queued:
            cls._store_queued_for_target(target_name, scope).hset(key, packet_name, packet_json)
        else:
            cls._store_for_target(target_name, scope).hset(key, packet_name, packet_json)

    @classmethod
    def set_json(
        cls,
        packet_json: str,
        hash: dict,
        target_name: str,
        packet_name: str,
        queued: bool = False,
        scope: str = OPENC3_SCOPE,
    ):
        """Set the current value table with pre-serialized JSON (avoids double serialization)

        Args:
            packet_json: Pre-serialized JSON string
            hash: The original dict (for caching)
        """
        key = f"{scope}__tlm__{target_name}"
        tgt_pkt_key = key + f"__{packet_name}"
        CvtModel.packet_cache[tgt_pkt_key] = [time.time(), hash]
        if queued:
            cls._store_queued_for_target(target_name, scope).hset(key, packet_name, packet_json)
        else:
            cls._store_for_target(target_name, scope).hset(key, packet_name, packet_json)

    # Get the dict for packet in the CVT
    # Note: Does not apply overrides
    @classmethod
    def get(
        cls,
        target_name: str,
        packet_name: str,
        cache_timeout: float = 0.1,
        scope: str = OPENC3_SCOPE,
    ):
        key = f"{scope}__tlm__{target_name}"
        tgt_pkt_key = key + f"__{packet_name}"
        now = time.time()
        if tgt_pkt_key in CvtModel.packet_cache:
            cache_time, pkt_hash = CvtModel.packet_cache[tgt_pkt_key]
            if (now - cache_time) < cache_timeout:
                return pkt_hash
        packet = cls._store_for_target(target_name, scope).hget(key, packet_name)
        if packet is None:
            raise RuntimeError(f"Packet '{target_name} {packet_name}' has no current values in CVT")
        pkt_hash = json.loads(packet, cls=JsonDecoder)
        CvtModel.packet_cache[tgt_pkt_key] = [now, pkt_hash]
        return pkt_hash

    # Set an item in the current value table
    @classmethod
    def set_item(
        cls,
        target_name: str,
        packet_name: str,
        item_name: str,
        value: Any,
        type: str,
        queued: bool = False,
        scope: str = OPENC3_SCOPE,
    ):
        pkt_hash = cls.get(target_name, packet_name, cache_timeout=0.0, scope=scope)
        match type:
            case "FORMATTED" | "WITH_UNITS":
                pkt_hash[f"{item_name}__F"] = "" if value is None else str(value)  # FORMATTED should always be a string
            case "CONVERTED":
                pkt_hash[f"{item_name}__C"] = value
            case "RAW":
                pkt_hash[item_name] = value
            case "ALL":
                pkt_hash[f"{item_name}__F"] = "" if value is None else str(value)  # FORMATTED should always be a string
                pkt_hash[f"{item_name}__C"] = value
                pkt_hash[item_name] = value
            case _:
                raise RuntimeError(f"Unknown type '{type}' for {target_name} {packet_name} {item_name} (set_item)")
        cls.set(
            pkt_hash,
            target_name=target_name,
            packet_name=packet_name,
            queued=queued,
            scope=scope,
        )

    # Get an item from the current value table
    @classmethod
    def get_item(
        cls,
        target_name,
        packet_name,
        item_name,
        type,
        cache_timeout=0.1,
        scope=OPENC3_SCOPE,
    ):
        result, types = cls._handle_item_override(
            target_name,
            packet_name,
            item_name,
            type=type,
            cache_timeout=cache_timeout,
            scope=scope,
        )
        if result is not None:
            return result
        pkt_hash = cls.get(target_name, packet_name, scope=scope)
        for cvt_value in [pkt_hash[x] for x in types if x in pkt_hash]:
            if cvt_value is not None:
                if type == "FORMATTED" or type == "WITH_UNITS":
                    return str(cvt_value)
                return cvt_value
        # RECEIVED_COUNT is a special case where it is 0 if it doesn't exist
        # This allows scripts to check against the value to see if the packet was ever received
        if item_name == "RECEIVED_COUNT":
            return 0
        else:
            return None

    @classmethod
    def tsdb_lookup(
        cls,
        items: list,
        start_time: str,
        end_time: str | None = None,
        scope: str = OPENC3_SCOPE,
        flatten: bool = True,
    ):
        """Query historical telemetry data from TSDB"""
        return QuestDBClient.tsdb_lookup(items, start_time=start_time, end_time=end_time, scope=scope, flatten=flatten)

    @classmethod
    def tsdb_packets_with_tables(cls, packets: list, scope: str = OPENC3_SCOPE):
        """Return the (target_name, packet_name) telemetry packets which have a TSDB table"""
        return QuestDBClient.tlm_packets_with_tables(packets, scope=scope)

    @classmethod
    def get_tlm_values(
        cls,
        items: list,
        stale_time: int = 30,
        cache_timeout: float = 0.1,
        start_time: str | None = None,
        end_time: str | None = None,
        scope: str = OPENC3_SCOPE,
        packets: dict[str, dict[str, dict[str, Any]]] | None = None,
    ) -> list[list[object | str | None]]:
        """Return the value and limits state of each item from the CVT.

        Args:
            items: TlmItem per item with concrete packet names, or all None for a placeholder.
            stale_time: Seconds since the packet was received before an item is marked stale.
            cache_timeout: Seconds a cached current value table read stays valid.
            start_time: Read historical values from the time series database at this time instead.
            end_time: With start_time, read every value up to this time.
            scope: COSMOS scope.
            packets: Packet dicts already read in this request, keyed by target name then
                packet name, which are used rather than read again.

        Returns:
            One [value, limits state] list per item, or the historical rows with start_time.
        """
        now = time.time()
        results: list[list[object | str | None]] = []
        lookups = []
        packet_lookup = {}
        overrides = {}

        # If a start_time is passed we're doing a QuestDB lookup and directly return the results
        # TODO: This currently does NOT support the override values
        if start_time is not None:
            return cls.tsdb_lookup(items, start_time=start_time, end_time=end_time, scope=scope)

        # First generate a lookup dict of all the items represented so we can query the CVT
        for item in items:
            cls._parse_item(now, lookups, overrides, item, cache_timeout=cache_timeout, scope=scope)

        for lookup in lookups:
            # Set in _parse_item for an item which doesn't exist
            if lookup is None:
                results.append([None, None])
                continue
            target_packet_key, target_name, packet_name, value_keys = lookup
            if target_packet_key not in packet_lookup:
                prefetched = (packets or {}).get(target_name, {}).get(packet_name)
                if prefetched is not None:
                    packet_lookup[target_packet_key] = prefetched
                else:
                    packet_lookup[target_packet_key] = cls.get(
                        target_name,
                        packet_name,
                        cache_timeout,
                        scope,
                    )
            pkt_hash = packet_lookup[target_packet_key]
            item_result = []
            if isinstance(value_keys, dict):  # Set in _parse_item to indicate override
                item_result.insert(0, value_keys["value"])
            else:
                for key in value_keys:
                    if key in pkt_hash:
                        item_result.insert(0, pkt_hash[key])
                        break  # We want the first value
                # If we were able to find a value, try to get the limits state
                if len(item_result) > 0 and item_result[0] is not None:
                    # LIMITS_GROUP packets are only published when a value changes so their
                    # age says nothing about whether they are current. Never mark them stale.
                    if packet_name != "LIMITS_GROUP" and now - pkt_hash["RECEIVED_TIMESECONDS"] > stale_time:
                        item_result.insert(1, "STALE")
                    else:
                        # The last key is simply the name (RAW) so we can append __L
                        # If there is no limits then it returns None which is acceptable
                        item_result.insert(1, pkt_hash.get(f"{value_keys[-1]}__L"))
                else:
                    if value_keys[-1] not in pkt_hash:
                        raise RuntimeError(
                            f"Item '{target_name} {packet_name} {value_keys[-1]}' does not exist (get_tlm_values)"
                        )
                    else:
                        item_result.insert(1, None)
            results.append(item_result)
        return results

    @classmethod
    def overrides(cls, scope=OPENC3_SCOPE):
        """Return all the overrides"""
        overrides = []
        for target_name in TargetModel.names(scope):
            all_overrides = cls._store_for_target(target_name, scope).hgetall(f"{scope}__override__{target_name}")
            if len(all_overrides) == 0:
                continue
            # decode the binary string keys to strings
            all_overrides = {k.decode(): v for (k, v) in all_overrides.items()}
            for packet_name, pkt_hash in all_overrides.items():
                items = json.loads(pkt_hash, cls=JsonDecoder)
                for key, value in items.items():
                    item = {}
                    item["target_name"] = target_name
                    item["packet_name"] = packet_name
                    if "__" in key:
                        item_name, value_type_key = key.split("__")
                    else:  # RAW item which doesn't have an underscore
                        item_name = key
                        value_type_key = "R"
                    item["item_name"] = item_name
                    match value_type_key:
                        case "F" | "U":
                            item["value_type"] = "FORMATTED"
                        case "C":
                            item["value_type"] = "CONVERTED"
                        case "R":
                            item["value_type"] = "RAW"
                    item["value"] = value
                    overrides.append(item)
        return overrides

    @classmethod
    def override(cls, target_name, packet_name, item_name, value, type="ALL", scope=OPENC3_SCOPE):
        """Override a current value table item such that it always returns the same value for the given type"""
        store = cls._store_for_target(target_name, scope)
        pkt_hash = store.hget(f"{scope}__override__{target_name}", packet_name)
        if pkt_hash is not None:
            pkt_hash = json.loads(pkt_hash)
        else:
            pkt_hash = {}
        match type:
            case "ALL":
                pkt_hash[item_name] = value
                pkt_hash[f"{item_name}__C"] = value
                pkt_hash[f"{item_name}__F"] = "" if value is None else str(value)
            case "RAW":
                pkt_hash[item_name] = value
            case "CONVERTED":
                pkt_hash[f"{item_name}__C"] = value
            case "FORMATTED" | "WITH_UNITS":
                pkt_hash[f"{item_name}__F"] = "" if value is None else str(value)  # Always a String
            case _:
                raise RuntimeError(f"Unknown type '{type}' for {target_name} {packet_name} {item_name} (override)")
        tgt_pkt_key = f"{scope}__tlm__{target_name}__{packet_name}"
        CvtModel.override_cache[tgt_pkt_key] = [time.time(), pkt_hash]
        store.hset(f"{scope}__override__{target_name}", packet_name, json.dumps(pkt_hash))

    # Normalize a current value table item such that it returns the actual value
    @classmethod
    def normalize(cls, target_name, packet_name, item_name, type="ALL", scope=OPENC3_SCOPE):
        store = cls._store_for_target(target_name, scope)
        pkt_hash = store.hget(f"{scope}__override__{target_name}", packet_name)
        if pkt_hash is not None:
            pkt_hash = json.loads(pkt_hash)
        else:
            pkt_hash = {}
        match type:
            case "ALL":
                pkt_hash.pop(item_name, None)
                pkt_hash.pop(f"{item_name}__C", None)
                pkt_hash.pop(f"{item_name}__F", None)
            case "RAW":
                if item_name in pkt_hash:
                    pkt_hash.pop(item_name)
            case "CONVERTED":
                if f"{item_name}__C" in pkt_hash:
                    pkt_hash.pop(f"{item_name}__C")
            case "FORMATTED" | "WITH_UNITS":
                if f"{item_name}__F" in pkt_hash:
                    pkt_hash.pop(f"{item_name}__F")
            case _:
                raise RuntimeError(f"Unknown type '{type}' for {target_name} {packet_name} {item_name} (normalize)")
        tgt_pkt_key = f"{scope}__tlm__{target_name}__{packet_name}"
        if len(pkt_hash) == 0:
            if tgt_pkt_key in CvtModel.override_cache:
                CvtModel.override_cache.pop(tgt_pkt_key)
            store.hdel(f"{scope}__override__{target_name}", packet_name)
        else:
            CvtModel.override_cache[tgt_pkt_key] = [time.time(), pkt_hash]
            store.hset(f"{scope}__override__{target_name}", packet_name, json.dumps(pkt_hash))

    @classmethod
    def determine_latest_packet_for_item(
        cls,
        target_name: str,
        item_name: str,
        cache_timeout: float | None = 0.1,
        scope: str = OPENC3_SCOPE,
    ) -> str:
        """Return the name of the packet received most recently which contains the item.

        Args:
            target_name: Target name.
            item_name: Item name.
            cache_timeout: Seconds a cached current value table read stays valid.
            scope: COSMOS scope.

        Returns:
            The packet name, or the first packet containing the item if none were received.

        Raises:
            RuntimeError: If the item doesn't exist or a packet has no current values.
        """
        return cls.determine_latest_packets_for_items(target_name, [item_name], cache_timeout, scope)[item_name]

    @classmethod
    def determine_latest_packets_for_items(
        cls,
        target_name: str,
        item_names: list[str],
        cache_timeout: float | None = 0.1,
        scope: str = OPENC3_SCOPE,
        packets: dict[str, dict[str, Any]] | None = None,
    ) -> dict[str, str]:
        """Resolve LATEST for many items of one target at once.

        An item name can be in many packets, so this reads each candidate packet
        once rather than once per item.

        Args:
            target_name: Target name.
            item_names: Item names to resolve.
            cache_timeout: Seconds a cached current value table read stays valid.
            scope: COSMOS scope.
            packets: Filled with the packet dicts read, keyed by packet name, so the
                caller can look up values without reading them again.

        Returns:
            The name of the packet received most recently keyed by item name. An item
            whose packets were never received gets the first packet containing it.

        Raises:
            RuntimeError: If an item doesn't exist or a packet has no current values.
        """
        if packets is None:
            packets = {}
        item_map = TargetModel.get_item_to_packet_map(target_name, scope=scope)
        candidates: dict[str, list[str]] = {}
        for item_name in item_names:
            if item_name in candidates:
                continue
            packet_names = item_map.get(item_name)
            if packet_names is None:
                raise RuntimeError(f"Item '{target_name} LATEST {item_name}' does not exist for scope: {scope}")
            candidates[item_name] = packet_names
        all_packet_names = list(dict.fromkeys(name for names in candidates.values() for name in names))
        cls.get_packets(target_name, all_packet_names, cache_timeout, scope, packets)

        latest_packets = {}
        for item_name, packet_names in candidates.items():
            latest = -1
            latest_packet_name = None
            for packet_name in packet_names:
                packet_time = packets[packet_name].get("PACKET_TIMESECONDS")
                if packet_time is not None and packet_time > latest:
                    latest = packet_time
                    latest_packet_name = packet_name
            # Return the first packet name if no packets have been received
            latest_packets[item_name] = latest_packet_name or packet_names[0]
        return latest_packets

    @classmethod
    def get_packets(
        cls,
        target_name: str,
        packet_names: list[str],
        cache_timeout: float | None = 0.1,
        scope: str = OPENC3_SCOPE,
        packets: dict[str, dict[str, Any]] | None = None,
    ) -> dict[str, dict[str, Any]]:
        """Return the dicts of several packets of one target in the CVT with a single read.

        Args:
            target_name: Target name.
            packet_names: Packet names to read.
            cache_timeout: Seconds a cached current value table read stays valid.
            scope: COSMOS scope.
            packets: Filled with the packet dicts keyed by packet name. Packets
                already in it aren't read again.

        Returns:
            packets

        Raises:
            RuntimeError: If a packet has no current values, like `get`.
        """
        if packets is None:
            packets = {}
        key = f"{scope}__tlm__{target_name}"
        now = time.time()
        to_read = []
        for packet_name in packet_names:
            if packet_name in packets:
                continue
            if cache_timeout:
                cached = CvtModel.packet_cache.get(f"{key}__{packet_name}")
                if cached is not None and (now - cached[0]) < cache_timeout:
                    packets[packet_name] = cached[1]
                    continue
            to_read.append(packet_name)
        if not to_read:
            return packets

        jsons = cls._store_for_target(target_name, scope).hmget(key, to_read)
        for packet_name, packet_json in zip(to_read, jsons, strict=True):
            if packet_json is None:
                raise RuntimeError(f"Packet '{target_name} {packet_name}' has no current values in CVT")
            pkt_hash = json.loads(packet_json, cls=JsonDecoder)
            CvtModel.packet_cache[f"{key}__{packet_name}"] = [now, pkt_hash]
            packets[packet_name] = pkt_hash
        return packets

    @classmethod
    def _handle_item_override(
        cls,
        target_name,
        packet_name,
        item_name,
        type,
        cache_timeout,
        scope=OPENC3_SCOPE,
    ):
        override_key = item_name
        types = []
        match type:
            case "FORMATTED" | "WITH_UNITS":
                types = [f"{item_name}__F", f"{item_name}__C", item_name]
                override_key = f"{item_name}__F"
            case "CONVERTED":
                types = [f"{item_name}__C", item_name]
                override_key = f"{item_name}__C"
            case "RAW":
                types = [item_name]
            case _:
                raise RuntimeError(f"Unknown type '{type}' for {target_name} {packet_name} {item_name} (get_item)")

        tgt_pkt_key = f"{scope}__tlm__{target_name}__{packet_name}"
        overrides = cls._get_overrides(
            time.time(),
            tgt_pkt_key,
            {},
            target_name,
            packet_name,
            cache_timeout=cache_timeout,
            scope=scope,
        )
        result = overrides.get(override_key)
        if result is not None:
            return result, types
        return None, types

    @classmethod
    def _get_overrides(cls, now, tgt_pkt_key, overrides, target_name, packet_name, cache_timeout, scope):
        if tgt_pkt_key in CvtModel.override_cache:
            cache_time, pkt_hash = CvtModel.override_cache[tgt_pkt_key]
            if (now - cache_time) < cache_timeout:
                overrides[tgt_pkt_key] = pkt_hash
                return pkt_hash
        override_data = cls._store_for_target(target_name, scope).hget(f"{scope}__override__{target_name}", packet_name)
        if override_data is not None:
            pkt_hash = json.loads(override_data)
            overrides[tgt_pkt_key] = pkt_hash
        else:
            pkt_hash = {}
            overrides[tgt_pkt_key] = {}
        CvtModel.override_cache[tgt_pkt_key] = [now, pkt_hash]  # always update
        return pkt_hash

    # parse item and update lookups with packet_name and target_name and keys
    # return an ordered array of dict with keys
    @classmethod
    def _parse_item(cls, now, lookups, overrides, item, cache_timeout, scope):
        # Items can be a TlmItem or a list of [target_name, packet_name, item_name, value_type]
        # with an optional trailing limits element which is only used by the QuestDB lookup
        target_name, packet_name, item_name, value_type, _limits = TlmItem(*item)
        # They are all None when the item doesn't exist (see get_tlm_available)
        if item_name is None:
            lookups.append(None)
            return

        # We build lookup keys by including all the less formatted types to gracefully degrade lookups
        # This allows the user to specify FORMATTED and if there is no conversions it will simply return the RAW value
        match str(value_type):
            case "RAW":
                keys = [item_name]
            case "CONVERTED":
                keys = [f"{item_name}__C", item_name]
            case "FORMATTED" | "WITH_UNITS":
                keys = [f"{item_name}__F", f"{item_name}__C", item_name]
            case _:
                raise ValueError(f"Unknown value type '{value_type}'")

        # Check the overrides cache for this target / packet
        tgt_pkt_key = f"{scope}__tlm__{target_name}__{packet_name}"
        if tgt_pkt_key not in overrides:
            cls._get_overrides(
                now,
                tgt_pkt_key,
                overrides,
                target_name,
                packet_name,
                cache_timeout=cache_timeout,
                scope=scope,
            )

        # Set the result as a Hash to distinguish it from the key array and from an overridden Array value
        if tgt_pkt_key in overrides and keys[0] in overrides[tgt_pkt_key]:
            keys = {"value": overrides[tgt_pkt_key][keys[0]]}

        lookups.append([tgt_pkt_key, target_name, packet_name, keys])
