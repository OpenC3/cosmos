# Copyright 2026 OpenC3, Inc.
# All Rights Reserved.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
# See LICENSE.md for more details.

# This file may also be used under the terms of a commercial license
# if purchased from OpenC3, Inc.
#
# A portion of this file was funded by Blue Origin Enterprises, L.P.
# See https://github.com/OpenC3/cosmos/pull/1963

# A portion of this file was funded by Blue Origin Enterprises, L.P.
# See https://github.com/OpenC3/cosmos/pull/1957

import contextlib
import json
import warnings
from collections.abc import Sequence
from typing import Any, TypeGuard

from openc3.api import WHITELIST
from openc3.api.api_types import OverrideValueType, ValueType
from openc3.environment import OPENC3_SCOPE
from openc3.models.cvt_model import CvtModel
from openc3.models.interface_model import InterfaceModel
from openc3.models.target_model import TargetModel
from openc3.packets.packet import Packet
from openc3.topics.decom_interface_topic import DecomInterfaceTopic
from openc3.topics.interface_topic import InterfaceTopic
from openc3.topics.topic import Topic
from openc3.utilities.authorization import authorize
from openc3.utilities.extract import (
    extract_fields_from_set_tlm_text,
    extract_fields_from_tlm_text,
)
from openc3.utilities.logger import Logger
from openc3.utilities.questdb_client import TlmItem
from openc3.utilities.store import Store  # noqa: F401 - kept for star imports


WHITELIST.extend(
    [
        "tlm",
        "tlm_raw",
        "tlm_formatted",
        "tlm_with_units",  # DEPRECATED
        "set_tlm",
        "inject_tlm",
        "override_tlm",
        "get_overrides",
        "normalize_tlm",
        "get_tlm_buffer",
        "get_tlm_packet",
        "get_tlm_available",
        "get_tlm_values",
        "get_all_tlm",
        "get_all_telemetry",  # DEPRECATED
        "get_all_tlm_names",
        "get_all_telemetry_names",  # DEPRECATED
        "get_all_tlm_item_names",
        "get_tlm",
        "get_telemetry",  # DEPRECATED
        "get_item",
        "subscribe_packets",
        "get_packets",
        "get_tlm_cnt",
        "get_tlm_cnts",
        "get_packet_derived_items",
    ]
)


def tlm(*args: str, type: ValueType = "CONVERTED", cache_timeout: float = 0.1, scope: str = OPENC3_SCOPE) -> Any:
    """Request a telemetry item from a packet.

    Accepts two calling styles. Favor the first as it is more succinct::

        tlm("TGT PKT ITEM")
        tlm("TGT", "PKT", "ITEM")

    A packet name of LATEST reads the item from the packet with the latest
    packet time which contains it.

    Args:
        *args (str|List[str]): A single "TGT PKT ITEM" string, or the target, packet and item names.
        type (str): Value type to return: RAW, CONVERTED (default) or FORMATTED.
        cache_timeout (float): Seconds a cached current value table read stays valid.
        scope (str): COSMOS scope.

    Returns:
        The telemetry value in the requested type.
    """
    target_name, packet_name, item_name = _tlm_process_args(args, "tlm", cache_timeout=cache_timeout, scope=scope)
    authorize(permission="tlm", target_name=target_name, packet_name=packet_name, scope=scope)
    return CvtModel.get_item(target_name, packet_name, item_name, type, cache_timeout, scope)


def tlm_raw(*args: str, cache_timeout: float = 0.1, scope: str = OPENC3_SCOPE) -> Any:
    """Request the RAW value of a telemetry item. See `tlm` for the calling styles.

    Args:
        *args (str|List[str]): A single "TGT PKT ITEM" string, or the target, packet and item names.
        cache_timeout (float): Seconds a cached current value table read stays valid.
        scope (str): COSMOS scope.

    Returns:
        The RAW telemetry value.
    """
    return tlm(*args, type="RAW", cache_timeout=cache_timeout, scope=scope)


def tlm_formatted(*args: str, cache_timeout: float = 0.1, scope: str = OPENC3_SCOPE) -> Any:
    """Request the FORMATTED value of a telemetry item. See `tlm` for the calling styles.

    Args:
        *args (str|List[str]): A single "TGT PKT ITEM" string, or the target, packet and item names.
        cache_timeout (float): Seconds a cached current value table read stays valid.
        scope (str): COSMOS scope.

    Returns:
        The FORMATTED telemetry value.
    """
    return tlm(*args, type="FORMATTED", cache_timeout=cache_timeout, scope=scope)


def tlm_with_units(*args: str, cache_timeout: float = 0.1, scope: str = OPENC3_SCOPE) -> Any:
    """Request the FORMATTED value of a telemetry item.

    .. deprecated:: 7.0.0
       WITH_UNITS was removed, use tlm_formatted instead.

    Args:
        *args (str|List[str]): A single "TGT PKT ITEM" string, or the target, packet and item names.
        cache_timeout (float): Seconds a cached current value table read stays valid.
        scope (str): COSMOS scope.

    Returns:
        The FORMATTED telemetry value.
    """
    warnings.warn("tlm_with_units is deprecated, use tlm_formatted", FutureWarning, stacklevel=2)
    return tlm(*args, type="FORMATTED", cache_timeout=cache_timeout, scope=scope)


def set_tlm(
    *args: str, type: OverrideValueType = "CONVERTED", cache_timeout: float = 0.1, scope: str = OPENC3_SCOPE
) -> None:
    """Set a telemetry item in the current value table.

    If COSMOS is receiving telemetry for the packet, the next packet can
    overwrite this value at any time. This is best used for testing or for
    items which are not received regularly through the target interface.

    Accepts two calling styles. Favor the first as it is more succinct::

        set_tlm("TGT PKT ITEM = 1.0")
        set_tlm("TGT", "PKT", "ITEM", 10.0)

    Args:
        *args (str|List[str]): A single "TGT PKT ITEM = value" string, or the target, packet
            and item names followed by the value.
        type (str): Value type to set: RAW, CONVERTED (default), FORMATTED, or ALL
            to set every value type.
        cache_timeout (float): Seconds a cached current value table read stays valid.
        scope (str): COSMOS scope.
    """
    target_name, packet_name, item_name, value = _set_tlm_process_args(
        args, "set_tlm", cache_timeout=cache_timeout, scope=scope
    )
    authorize(
        permission="tlm_set",
        target_name=target_name,
        packet_name=packet_name,
        scope=scope,
    )
    CvtModel.set_item(target_name, packet_name, item_name, value, type, scope=scope)


def inject_tlm(
    target_name: str,
    packet_name: str,
    item_hash: dict[str, Any] | None = None,
    type: ValueType = "CONVERTED",
    stored: bool = False,
    scope: str = OPENC3_SCOPE,
    *,
    received_time: int | None = None,
) -> None:
    """Inject a packet into the system as if it was received from an interface.

    Items not in item_hash keep their current value from the current value table.

    Args:
        target_name (str): Target name of the packet.
        packet_name (str): Packet name. LATEST is not supported.
        item_hash (dict): Item names mapped to the values to change.
        type (str): Value type of the item_hash values: RAW, CONVERTED (default) or FORMATTED.
        stored (bool): Whether to flag the packet as stored (historical) telemetry.
        scope (str): COSMOS scope.
        received_time (int|None): Received time in nanoseconds since the Unix epoch. Defaults to now.

    Raises:
        RuntimeError: If the type is unknown or a CONVERTED value is not a valid state.
    """
    _tlm_reject_latest(str(packet_name).upper(), "inject_tlm")
    _tlm_reject_read_only(str(target_name).upper(), str(packet_name).upper(), "inject_tlm")
    authorize(
        permission="tlm_set",
        target_name=target_name,
        packet_name=packet_name,
        scope=scope,
    )
    target_name = target_name.upper()
    packet_name = packet_name.upper()
    if type not in CvtModel.VALUE_TYPES:
        raise RuntimeError(f"Unknown type '{type}' for {target_name} {packet_name} (inject_tlm)")

    if item_hash:
        item_hash = {k.upper(): v for k, v in item_hash.items()}
        # Check that the items exist ... exceptions are raised if not
        items = TargetModel.packet_items(target_name, packet_name, item_hash.keys(), scope=scope)
        if type == "CONVERTED":
            # If the type is converted, check that the item states are valid
            for item_name, item_value in item_hash.items():
                item = next((i for i in items if i["name"] == item_name.upper()), None)
                if item and item.get("states") and item_value not in item["states"]:
                    raise RuntimeError(
                        f"Unknown state '{item_value}' for {item['name']}, must be one of {', '.join(item['states'].keys())}"
                    )
    else:
        # Check that the packet exists ... exceptions are raised if not
        TargetModel.packet(target_name, packet_name, scope=scope)

    # See if this target has a tlm interface
    interface_name = None
    for _, interface in InterfaceModel.all(scope).items():
        if target_name in interface["tlm_target_names"]:
            interface_name = interface["name"]
            break

    # Use an interface microservice if it exists, other use the decom microservice
    if interface_name:
        InterfaceTopic.inject_tlm(
            interface_name,
            target_name,
            packet_name,
            item_hash,
            type=type,
            stored=stored,
            scope=scope,
            received_time=received_time,
        )
    else:
        DecomInterfaceTopic.inject_tlm(
            target_name,
            packet_name,
            item_hash,
            type=type,
            stored=stored,
            scope=scope,
            received_time=received_time,
        )


def override_tlm(*args: str, type: OverrideValueType = "ALL", scope: str = OPENC3_SCOPE) -> None:
    """Override an item in the current value table so it always returns the same value.

    The override persists when new packets are received from the target.
    Call `normalize_tlm` to remove it.

    Accepts two calling styles. Favor the first as it is more succinct::

        override_tlm("TGT PKT ITEM = 1.0")
        override_tlm("TGT", "PKT", "ITEM", 10.0)

    A packet name of LATEST overrides the item in every packet which contains it.

    Args:
        *args (str|List[str]): A single "TGT PKT ITEM = value" string, or the target, packet
            and item names followed by the value.
        type (str): Value type to override: ALL (default), RAW, CONVERTED or FORMATTED.
        scope (str): COSMOS scope.
    """
    target_name, packet_names, item_name, value = _set_tlm_process_args_all_packets(args, "override_tlm", scope=scope)
    for packet_name in packet_names:
        authorize(permission="tlm_set", target_name=target_name, packet_name=packet_name, scope=scope)
    for packet_name in packet_names:
        CvtModel.override(target_name, packet_name, item_name, value, type=type, scope=scope)


def get_overrides(scope: str = OPENC3_SCOPE) -> list[dict[str, Any]]:
    """Return the current value table overrides set by `override_tlm`.

    Args:
        scope (str): COSMOS scope.

    Returns:
        One dict per override with target_name, packet_name, item_name,
        value_type and value keys.
    """
    authorize(permission="tlm", scope=scope)
    return CvtModel.overrides(scope=scope)


def normalize_tlm(*args: str, type: OverrideValueType = "ALL", scope: str = OPENC3_SCOPE) -> None:
    """Remove an override set by `override_tlm` to restore normal telemetry processing.

    Accepts two calling styles. Favor the first as it is more succinct::

        normalize_tlm("TGT PKT ITEM")
        normalize_tlm("TGT", "PKT", "ITEM")

    A packet name of LATEST normalizes the item in every packet which contains it.

    Args:
        *args (str|List[str]): A single "TGT PKT ITEM" string, or the target, packet and item names.
        type (str): Value type to normalize: ALL (default), RAW, CONVERTED or FORMATTED.
        scope (str): COSMOS scope.
    """
    target_name, packet_names, item_name = _tlm_process_args_all_packets(args, "normalize_tlm", scope=scope)
    for packet_name in packet_names:
        authorize(permission="tlm_set", target_name=target_name, packet_name=packet_name, scope=scope)
    for packet_name in packet_names:
        CvtModel.normalize(target_name, packet_name, item_name, type=type, scope=scope)


def get_tlm_buffer(*args: str, scope: str = OPENC3_SCOPE, timeout: float = 5) -> dict[str, Any] | None:
    """Return the most recent raw buffer for a telemetry packet.

    Accepts two calling styles::

        get_tlm_buffer("TGT PKT")
        get_tlm_buffer("TGT", "PKT")

    Args:
        *args (str|List[str]): A single "TGT PKT" string, or the target and packet names.
        scope (str): COSMOS scope.
        timeout (int|float): Seconds to wait for a subpacket buffer from the decom microservice.

    Returns:
        The packet message with the raw bytes under the "buffer" key, or None
        if the packet has not been received.
    """
    target_name, packet_name = _extract_target_packet_names("get_tlm_buffer", *args)
    authorize(permission="tlm", target_name=target_name, packet_name=packet_name, scope=scope)
    model = TargetModel.packet(target_name, packet_name, scope=scope)
    if model.get("subpacket"):
        # DecomInterfaceTopic.get_tlm_buffer already decodes the keys
        return DecomInterfaceTopic.get_tlm_buffer(target_name, packet_name, timeout=timeout, scope=scope)
    else:
        topic = f"{scope}__TELEMETRY__{{{target_name}}}__{packet_name}"
        msg_id, msg_hash = Topic.get_newest_message(topic)
        if msg_id:
            # Decode the keys for user convenience
            return {k.decode(): v for (k, v) in msg_hash.items()}
    return None


def get_tlm_packet(
    *args: str, stale_time: int = 30, type: ValueType = "CONVERTED", scope: str = OPENC3_SCOPE
) -> list[list[Any]]:
    """Return all the values, along with their limits state, for a packet.

    Accepts two calling styles::

        get_tlm_packet("TGT PKT")
        get_tlm_packet("TGT", "PKT")

    Args:
        *args (str|List[str]): A single "TGT PKT" string, or the target and packet names.
        stale_time (int): Seconds since the packet was received before it is marked stale.
        type (str): Value type to return: RAW, CONVERTED (default) or FORMATTED.
        scope (str): COSMOS scope.

    Returns:
        One [item name, value, limits state] list per item, where the limits
        state is a string such as "GREEN", "RED_LOW" or "STALE", or None.

    Raises:
        TypeError: If the type is unknown.
    """
    target_name, packet_name = _extract_target_packet_names("get_tlm_packet", *args)
    authorize(permission="tlm", target_name=target_name, packet_name=packet_name, scope=scope)
    packet = TargetModel.packet(target_name, packet_name, scope=scope)
    t = _validate_tlm_type(type)
    if t is None:
        raise TypeError(f"Unknown type '{type}' for {target_name} {packet_name} (get_tlm_packet)")
    cvt_items = []
    for item in packet["items"]:
        if not item.get("hidden", False):
            cvt_items.append(item)
    cvt_items = [TlmItem(target_name, packet_name, item["name"].upper(), type) for item in cvt_items]
    # This returns an array of arrays containing the value and the limits state:
    # [[0, None], [0, 'RED_LOW'], ... ]
    current_values = CvtModel.get_tlm_values(cvt_items, stale_time=stale_time, scope=scope)
    return [[cvt_items[index].item_name, item[0], item[1]] for index, item in enumerate(current_values)]


def get_tlm_available(items: list[str], manual: bool = False, scope: str = OPENC3_SCOPE) -> list[str | None]:
    """Return the value type actually available for each requested telemetry item.

    For example an item without a format string or units requested as
    FORMATTED is available as CONVERTED or RAW. The result can be passed
    directly to `get_tlm_values`.

    Args:
        items: Items formatted as TGT__PKT__ITEM__TYPE.
        manual: Whether this is a manual request. Unused in Python.
        scope: COSMOS scope.

    Returns:
        One TGT__PKT__ITEM__TYPE string per item with the available type,
        suffixed with __LIMITS if the item has limits, or None if the item
        does not exist.

    Raises:
        ValueError: If an item is not formatted as TGT__PKT__ITEM__TYPE.
    """
    parsed = []
    for item in items:
        try:
            target_name, packet_name, item_name, value_type = str(item).upper().split("__")
        except ValueError:
            raise ValueError("items must be formatted as TGT__PKT__ITEM__TYPE") from None
        parsed.append((target_name, packet_name, item_name, value_type))
    # We can have a large cache_timeout of 1 because all we're trying to do is lookup a packet
    latest_packets = _tlm_latest_packets(parsed, 1, scope)
    # LATEST items share their candidate packets, so authorize and index each packet once
    authorized = set()
    packet_items_by_name = {}
    results = []
    for target_name, orig_packet_name, item_name, value_type in parsed:
        packet_name = orig_packet_name
        if orig_packet_name == "LATEST":
            # A LATEST item can come from any packet containing it. Report the best value
            # type and limits of any of them since the CVT falls back to the available
            # type and historical lookups check the type available in each packet.
            packet_name = latest_packets[target_name][item_name]
            packet_names = _tlm_packet_names(target_name, orig_packet_name, item_name, scope)
        else:
            packet_names = [packet_name]

        # Authorize every packet whose definition is read below, not just the latest one
        for name in dict.fromkeys([*packet_names, packet_name]):
            if (target_name, name) in authorized:
                continue
            authorize(
                permission="tlm",
                target_name=target_name,
                packet_name=name,
                scope=scope,
            )
            authorized.add((target_name, name))

        try:
            item_configs = [
                _tlm_packet_item(packet_items_by_name, target_name, name, item_name, scope) for name in packet_names
            ]
            available_type = max(
                (_tlm_available_value_type(item_config, item_name, value_type) for item_config in item_configs),
                key=VALUE_TYPE_ORDER.index,
            )
            result_item = "__".join([target_name, orig_packet_name, item_name, available_type])

            # Tack on __LIMITS to notify that we have an available limits value
            if any(_tlm_limits_values(item_config) for item_config in item_configs):
                result_item += "__LIMITS"

            results.append(result_item)
        except Exception:
            results.append(None)

    return results


def get_tlm_values(
    items: list[str | None],
    stale_time: int = 30,
    cache_timeout: float = 0.1,
    start_time: str | None = None,
    end_time: str | None = None,
    scope: str = OPENC3_SCOPE,
) -> Any:
    """Return the values, along with their limits state, of items from any packets.

    Items must be fully qualified with their target and packet names. A packet
    name of LATEST reads the item from the packet with the latest packet time
    which contains it.

    Args:
        items (List[str]): Items formatted as TGT__PKT__ITEM__TYPE, optionally suffixed with
            __LIMITS. None entries (from `get_tlm_available`) return [None, None].
        stale_time (int): Seconds since the packet was received before an item is marked stale.
        cache_timeout (float): Seconds a cached current value table read stays valid.
        start_time (str|None): Read historical values from the time series database at
            this ISO 8601 time instead of the current values.
        end_time (str|None): With start_time, read every value up to this ISO 8601 time.
        scope (str): COSMOS scope.

    Returns:
        Without start_time, one [value, limits state] list per item, where the
        limits state is a string such as "GREEN", "RED_LOW" or "STALE", or None.
        With start_time, the historical rows from the time series database.

    Raises:
        TypeError: If items is not a non-empty list of strings.
        ValueError: If an item is not formatted as TGT__PKT__ITEM__TYPE.
        RuntimeError: If a packet or item doesn't exist, or with start_time if the time
            series database query fails.
    """
    if not isinstance(items, list) or len(items) == 0:
        raise TypeError("items must be array of strings: ['TGT__PKT__ITEM__TYPE', ...]")
    parsed: list[list[str] | None] = []
    for item in items:
        # get_tlm_available returns None for items which don't exist and its result is
        # passed directly here, so None is a placeholder which returns a None value
        if item is None:
            parsed.append(None)
            continue
        if not isinstance(item, str):
            raise TypeError("items must be array of strings: ['TGT__PKT__ITEM__TYPE', ...]")
        # get_tlm_available tacks on __LIMITS to indicate a limits value is available
        # so accept both TGT__PKT__ITEM__TYPE and TGT__PKT__ITEM__TYPE__LIMITS
        parts = item.upper().split("__")
        if len(parts) < 4 or len(parts) > 5:
            raise ValueError("items must be formatted as TGT__PKT__ITEM__TYPE")
        parsed.append(parts)
    # The packet dicts read to resolve LATEST, so the CVT lookup doesn't read them again
    cvt_packets: dict[str, dict[str, dict[str, Any]]] = {}
    # Historical lookups resolve LATEST per candidate packet below
    latest_packets = (
        {}
        if start_time is not None
        else _tlm_latest_packets([parts for parts in parsed if parts], cache_timeout, scope, cvt_packets)
    )
    packet_items_by_name = {}
    packets = set()
    cvt_items = []
    # Index of each historical LATEST item in cvt_items => every packet containing the item
    latest_candidates = {}
    for parts in parsed:
        if parts is None:
            cvt_items.append(TlmItem(None, None, None, None, None))
            continue
        target_name, packet_name, item_name, value_type = parts[0:4]
        limits = parts[4] if len(parts) == 5 else None
        if packet_name == "LATEST":
            if start_time is not None:
                # The packet received most recently now isn't necessarily the one received most
                # recently at start_time so keep every candidate packet for _tlm_latest_history
                # Each packet must be queried for the value type and limits it has or the query fails
                candidates = []
                for candidate in _tlm_packet_names(target_name, packet_name, item_name, scope):
                    packets.add((target_name, candidate))
                    candidate_item = _tlm_packet_item(packet_items_by_name, target_name, candidate, item_name, scope)
                    candidate_limits = limits if limits and _tlm_limits_values(candidate_item) else None
                    candidate_type = _tlm_available_value_type(candidate_item, item_name, value_type)
                    candidates.append(TlmItem(target_name, candidate, item_name, candidate_type, candidate_limits))
                latest_candidates[len(cvt_items)] = candidates
                cvt_items.append(TlmItem(target_name, packet_name, item_name, value_type, limits))
                continue
            packet_name = latest_packets[target_name][item_name]
        # NOTE: limits is required by the historical (start_time) QuestDB lookup
        cvt_items.append(TlmItem(target_name, packet_name, item_name, value_type, limits))
        packets.add((target_name, packet_name))
    for target, packet in packets:
        authorize(
            permission="tlm",
            target_name=target,
            packet_name=packet,
            scope=scope,
        )
    if latest_candidates and start_time is not None:
        return _tlm_latest_history(cvt_items, latest_candidates, start_time, end_time, cache_timeout, scope)
    return CvtModel.get_tlm_values(
        cvt_items, stale_time, cache_timeout, start_time, end_time, scope, packets=cvt_packets
    )


def get_all_tlm(target_name: str, scope: str = OPENC3_SCOPE) -> list[dict[str, Any]]:
    """Return the definitions of all the telemetry packets in a target.

    Args:
        target_name (str): Name of the target.
        scope (str): COSMOS scope.

    Returns:
        One packet definition dict per telemetry packet.
    """
    target_name = target_name.upper()
    authorize(permission="tlm", target_name=target_name, scope=scope)
    return TargetModel.packets(target_name, type="TLM", scope=scope)


def get_all_telemetry(target_name: str, scope: str = OPENC3_SCOPE) -> list[dict[str, Any]]:
    """Returns a list of all the telemetry packet dicts.

    .. deprecated:: 5.13.0
       Use get_all_tlm instead.
    """
    warnings.warn("get_all_telemetry is deprecated, use get_all_tlm", FutureWarning, stacklevel=2)
    return get_all_tlm(target_name, scope)


def get_all_tlm_names(target_name: str, hidden: bool = False, scope: str = OPENC3_SCOPE) -> list[str]:
    """Return the names of all the telemetry packets in a target.

    Args:
        target_name (str): Name of the target.
        hidden (bool): Whether to include packets marked HIDDEN.
        scope (str): COSMOS scope.

    Returns:
        The packet names, or an empty list if the target does not exist or
        the user is not authorized.
    """
    target_name = target_name.upper()
    # Only the names are needed so avoid parsing every packet definition
    try:
        authorize(permission="tlm", target_name=target_name, scope=scope)
        names = TargetModel.packet_names(target_name, type="TLM", scope=scope)
        if not hidden:
            hidden_names = set(TargetModel.hidden_packet_names(target_name, type="TLM", scope=scope))
            names = [name for name in names if name not in hidden_names]
    except Exception:
        names = []
    return names


def get_all_tlm_item_names(target_name: str, hidden: bool = False, scope: str = OPENC3_SCOPE) -> list[str]:
    """Return the names of all the telemetry items in every packet of a target.

    Args:
        target_name (str): Name of the target.
        hidden (bool): Unused in Python.
        scope (str): COSMOS scope.

    Returns:
        The unique item names, or an empty list if the target does not exist.
    """
    authorize(permission="tlm", target_name=target_name, scope=scope)
    try:
        items = TargetModel.all_item_names(target_name, scope=scope)
    except Exception:
        items = []
    return items


def get_all_telemetry_names(target_name: str, hidden: bool = False, scope: str = OPENC3_SCOPE) -> list[str]:
    """Returns a list of all the telemetry packet names.

    .. deprecated:: 5.13.0
       Use get_all_tlm_names instead.
    """
    warnings.warn("get_all_telemetry_names is deprecated, use get_all_tlm_names", FutureWarning, stacklevel=2)
    return get_all_tlm_names(target_name, hidden, scope)


def get_tlm(*args: str, scope: str = OPENC3_SCOPE) -> dict[str, Any]:
    """Return the definition of a telemetry packet.

    Accepts two calling styles::

        get_tlm("TGT PKT")
        get_tlm("TGT", "PKT")

    Args:
        *args: A single "TGT PKT" string, or the target and packet names.
        scope (str): COSMOS scope.

    Returns:
        The packet definition, including its items.
    """
    target_name, packet_name = _extract_target_packet_names("get_tlm", *args)
    authorize(permission="tlm", target_name=target_name, packet_name=packet_name, scope=scope)
    return TargetModel.packet(target_name, packet_name, scope=scope)


def get_telemetry(*args: str, scope: str = OPENC3_SCOPE) -> dict[str, Any]:
    """Returns a telemetry packet definition dict.

    .. deprecated:: 5.13.0
       Use get_tlm instead.
    """
    warnings.warn("get_telemetry is deprecated, use get_tlm", FutureWarning, stacklevel=2)
    return get_tlm(*args, scope=scope)


def get_item(*args: str, scope: str = OPENC3_SCOPE, cache_timeout: float = 0.1) -> dict[str, Any]:
    """Return the definition of a telemetry item.

    Accepts two calling styles::

        get_item("TGT PKT ITEM")
        get_item("TGT", "PKT", "ITEM")

    A packet name of LATEST returns the item from the packet with the latest
    packet time which contains it.

    Args:
        *args: A single "TGT PKT ITEM" string, or the target, packet and item names.
        scope (str): COSMOS scope.
        cache_timeout (float): Seconds a cached LATEST packet lookup stays valid.

    Returns:
        The item definition.
    """
    target_name, packet_name, item_name = _extract_target_packet_item_names("get_item", *args)
    if packet_name == "LATEST":
        packet_name = CvtModel.determine_latest_packet_for_item(
            target_name, item_name, cache_timeout=cache_timeout, scope=scope
        )
    authorize(permission="tlm", target_name=target_name, packet_name=packet_name, scope=scope)
    return TargetModel.packet_item(target_name, packet_name, item_name, scope=scope)


# 2x double underscore since __ is reserved
SUBSCRIPTION_DELIMITER = "____"
# Separates a stream's last read ID from the received count of that packet in
# the subscription ID, e.g. "1700000000000-0@42"
RECEIVED_COUNT_DELIMITER = "@"


def subscribe_packets(packets: list[list[str]], scope: str = OPENC3_SCOPE) -> str:
    """Subscribe to telemetry packets. Pass the returned ID to `get_packets`.

    Args:
        packets (List[List[str]]): [target name, packet name] pairs. LATEST is not supported.
        scope (str): COSMOS scope.

    Returns:
        Subscription ID to pass to `get_packets`.

    Raises:
        RuntimeError: If packets is not a nested list.
    """
    if not isinstance(packets, list) or not isinstance(packets[0], list):
        raise RuntimeError("packets must be nested array: [['TGT','PKT'],...]")

    result = {}
    for target_name, packet_name in packets:
        target_name = target_name.upper()
        packet_name = packet_name.upper()
        _tlm_reject_latest(packet_name, "subscribe_packets")
        authorize(
            permission="tlm",
            target_name=target_name,
            packet_name=packet_name,
            scope=scope,
        )
        topic = f"{scope}__DECOM__{{{target_name}}}__{packet_name}"
        id_, msg_hash = Topic.get_newest_message(topic)
        received_count = None
        if msg_hash:
            received_count = msg_hash.get(b"received_count", msg_hash.get("received_count"))
        if isinstance(id_, bytes):
            id_ = id_.decode()
        if isinstance(received_count, bytes):
            received_count = received_count.decode()
        result[topic] = _packets_offset(id_ if id_ else "0-0", received_count)

    mylist = []
    for k, v in result.items():
        mylist += [k, v]
    return SUBSCRIPTION_DELIMITER.join(mylist)


def get_packets(id: str, count: int = 1000, scope: str = OPENC3_SCOPE) -> tuple[str, list[dict[str, Any]]]:
    """Return the packets received since the last call, using an ID from `subscribe_packets`.

    Packets are ordered within each subscribed packet stream (target/packet pair)
    but are NOT interleaved by time across streams. If chronological order across
    streams is required, sort the returned list by the 'time' field. Sorting only
    orders the current batch - packets across separate get_packets calls may still
    arrive out of order, so subscribers needing global ordering must buffer and merge
    across calls.

    Args:
        id (str): ID returned from `subscribe_packets` or the last call to get_packets.
        count (int): Maximum number of packets to return from EACH packet stream.
        scope (str): COSMOS scope.

    Returns:
        The ID to pass to the next call, and the decommutated packets found.
    """
    authorize(permission="tlm", scope=scope)
    # Split the list of topic, ID values and turn them into dicts for easy
    # updates. IDs from before received counts were saved have no count, and
    # an empty or non-numeric count is treated the same way.
    items = id.split(SUBSCRIPTION_DELIMITER)
    offsets: dict[str, str] = {}
    received_counts: dict[str, str | None] = {}
    for topic, value in zip(items[::2], items[1::2], strict=False):
        offset, _, received_count = value.partition(RECEIVED_COUNT_DELIMITER)
        offsets[topic] = offset
        received_counts[topic] = received_count if _is_received_count(received_count) else None
    packets = []
    # The first entry read from each topic, checked for missed packets after the
    # read. The read holds a pool connection until it finishes and the pool isn't
    # reentrant, so checking during the read would take a second connection.
    first_entries: dict[str, tuple[str, str | None, dict[str, str]]] = {}
    # Topic reads each topic from its target's db_shard. Always don't block.
    for topic, topic_id, msg_hash, _ in Topic.read_topics(list(offsets.keys()), list(offsets.values()), None, count):
        # decode the binary string keys and values to strings
        msg_hash = {k.decode(): v.decode() for (k, v) in msg_hash.items()}
        if topic not in first_entries:
            first_entries[topic] = (offsets[topic], received_counts[topic], dict(msg_hash))
        offsets[topic] = topic_id.decode() if isinstance(topic_id, bytes) else topic_id  # save the new ID
        received_counts[topic] = msg_hash.get("received_count")
        json_hash = json.loads(msg_hash["json_data"])
        msg_hash.pop("json_data")
        packets.append(msg_hash | json_hash)
    for topic, (offset, saved_count, msg_hash) in first_entries.items():
        _packets_check_missed(topic, offset, saved_count, msg_hash, scope)
    mylist = []
    for topic, offset in offsets.items():
        mylist += [topic, _packets_offset(offset, received_counts[topic])]
    return (SUBSCRIPTION_DELIMITER.join(mylist), packets)


def _packets_offset(offset: str, received_count: str | None) -> str:
    """Build the value saved for a stream in a subscription ID.

    Args:
        offset: The stream ID last read.
        received_count: The received count of that packet, or None if unknown.

    Returns:
        The offset, followed by the received count when it's known.
    """
    if not received_count:
        return offset
    return f"{offset}{RECEIVED_COUNT_DELIMITER}{received_count}"


def _is_received_count(value: str | None) -> TypeGuard[str]:
    """Check whether a value read from a subscription ID or stream entry is a received count.

    Args:
        value: The value to check.

    Returns:
        True when value is a non-empty string of ASCII digits.
    """
    return bool(value) and value.isascii() and value.isdigit()


def _packets_check_missed(
    topic: str, offset: str, saved_count: str | None, msg_hash: dict[str, str], scope: str
) -> None:
    """Log a warning when packets may have been trimmed from a DECOM stream before get_packets read them.

    The decom streams only keep recent packets, so a caller that waits too long
    between calls misses some. received_count goes up by one per packet, so a
    jump flags missed packets. Several interfaces for one target can also make
    it jump, so only warn when the stream was trimmed past the saved offset.
    That trim might only have removed the saved packet itself, so the warning
    says the packets may have been missed. The check is only a diagnostic, so a
    failure is logged and never stops get_packets returning packets.

    Args:
        topic: The DECOM topic read.
        offset: The stream ID the last call read up to.
        saved_count: The received count of that packet, or None if unknown.
        msg_hash: The first entry read after offset.
        scope: COSMOS scope.
    """
    received_count = msg_hash.get("received_count")
    if saved_count is None or not _is_received_count(received_count):
        return
    missed = int(received_count) - int(saved_count) - 1
    if missed <= 0:
        return
    try:
        trimmed = Topic.trimmed_past(topic, offset)
    except Exception as error:
        Logger.warn(f"get_packets could not check {topic} for missed packets: {error}", scope=scope)
        return
    if not trimmed:
        return
    Logger.warn(
        f"get_packets may have missed {missed} {msg_hash.get('target_name')} {msg_hash.get('packet_name')} packets that were removed from the stream before they were read. Call get_packets more often to get every packet.",
        scope=scope,
    )


def get_tlm_cnt(*args: str, scope: str = OPENC3_SCOPE) -> int:
    """Return the receive count for a telemetry packet.

    Accepts two calling styles::

        get_tlm_cnt("TGT PKT")
        get_tlm_cnt("TGT", "PKT")

    Args:
        *args: A single "TGT PKT" string, or the target and packet names.
        scope (str): COSMOS scope.

    Returns:
        Number of times the packet has been received.
    """
    target_name, packet_name = _extract_target_packet_names("get_tlm_cnt", *args)
    authorize(
        permission="system",
        target_name=target_name,
        packet_name=packet_name,
        scope=scope,
    )
    TargetModel.packet(target_name, packet_name, scope=scope)
    return TargetModel.get_telemetry_count(target_name, packet_name, scope=scope)


def get_tlm_cnts(target_packets: list[list[str]], scope: str = OPENC3_SCOPE) -> list[int]:
    """Return the receive counts for several telemetry packets.

    Args:
        target_packets (List[List[str]]): [target name, packet name] pairs.
        scope (str): COSMOS scope.

    Returns:
        The receive count of each packet, in the same order.
    """
    authorize(permission="system", scope=scope)
    return TargetModel.get_telemetry_counts(target_packets, scope=scope)


def get_packet_derived_items(*args: str, scope: str = OPENC3_SCOPE) -> list[str]:
    """Return the names of the DERIVED items in a telemetry packet.

    Accepts two calling styles::

        get_packet_derived_items("TGT PKT")
        get_packet_derived_items("TGT", "PKT")

    Args:
        *args: A single "TGT PKT" string, or the target and packet names.
        scope (str): COSMOS scope.

    Returns:
        The DERIVED item names.
    """
    target_name, packet_name = _extract_target_packet_names("get_packet_derived_items", *args)
    authorize(permission="tlm", target_name=target_name, packet_name=packet_name, scope=scope)
    packet = TargetModel.packet(target_name, packet_name, scope=scope)
    return [item["name"] for item in packet["items"] if item["data_type"] == "DERIVED"]


def _extract_target_packet_names(method_name: str, *args: str):
    target_name = None
    packet_name = None
    match len(args):
        case 1:
            with contextlib.suppress(ValueError):
                # We get ValueError if passing not enough parameters
                # The check below for None handles this case
                target_name, packet_name = args[0].upper().split()
        case 2:
            target_name = args[0].upper()
            packet_name = args[1].upper()
        case _:
            # Invalid number of arguments
            raise RuntimeError(f"ERROR: Invalid number of arguments ({len(args)}) passed to {method_name}()")
    if target_name is None or packet_name is None:
        raise RuntimeError(
            f'ERROR: Both target name and packet name required. Usage: {method_name}("TGT PKT") or {method_name}("TGT", "PKT")'
        )
    _tlm_reject_latest(packet_name, method_name)
    return target_name, packet_name


# LATEST picks a packet per item so it can't identify a whole packet
def _tlm_reject_latest(packet_name: str, method_name: str):
    if packet_name == "LATEST":
        raise RuntimeError(f"ERROR: LATEST is not supported by {method_name}(), specify a packet name")


def _tlm_reject_read_only(target_name: str, packet_name: str, method_name: str) -> None:
    """Reject writes to <TARGET> LIMITS_GROUP, which the limits group microservice computes.

    Args:
        target_name: Upper case target name.
        packet_name: Upper case packet name.
        method_name: Name of the API method, for the error message.

    Raises:
        RuntimeError: If the packet is LIMITS_GROUP.
    """
    if packet_name == "LIMITS_GROUP":
        raise RuntimeError(f"ERROR: {target_name} {packet_name} is read-only and is not supported by {method_name}()")


def _extract_target_packet_item_names(method_name: str, *args: str):
    target_name = None
    packet_name = None
    item_name = None
    match len(args):
        case 1:
            with contextlib.suppress(ValueError):
                # Thrown when not enough items given
                target_name, packet_name, item_name = args[0].upper().split()
        case 3:
            target_name = args[0].upper()
            packet_name = args[1].upper()
            item_name = args[2].upper()
        case _:
            # Invalid number of arguments
            raise RuntimeError(f"ERROR: Invalid number of arguments ({len(args)}) passed to {method_name}()")
    if target_name is None or packet_name is None or item_name is None:
        raise RuntimeError(
            f'ERROR: Target name, packet name and item name required. Usage: {method_name}("TGT PKT ITEM") or {method_name}("TGT", "PKT", "ITEM")'
        )
    return target_name, packet_name, item_name


def _validate_tlm_type(tlm_type: str):
    match tlm_type:
        case "RAW":
            return ""
        case "CONVERTED":
            return "C"
        case "FORMATTED" | "WITH_UNITS":
            return "F"
    return None


def _tlm_process_args(args: tuple[str, ...], method_name: str, cache_timeout: float = 0.1, scope: str = OPENC3_SCOPE):
    target_name, packet_name, item_name = _tlm_extract_args(args, method_name)
    packet_name = _tlm_resolve_packet_name(target_name, packet_name, item_name, cache_timeout, scope)
    return target_name, packet_name, item_name


def _set_tlm_process_args(
    args: tuple[Any, ...], method_name: str, cache_timeout: float = 0.1, scope: str = OPENC3_SCOPE
):
    target_name, packet_name, item_name, value = _set_tlm_extract_args(args, method_name)
    _tlm_reject_read_only(target_name, packet_name, method_name)
    packet_name = _tlm_resolve_packet_name(target_name, packet_name, item_name, cache_timeout, scope)
    return target_name, packet_name, item_name, value


# Like _tlm_process_args but returns a list of packet names where LATEST
# expands to every packet containing the item. Used by APIs which change
# an item so the change applies wherever the item appears.
def _tlm_process_args_all_packets(args: tuple[str, ...], method_name: str, scope: str = OPENC3_SCOPE):
    target_name, packet_name, item_name = _tlm_extract_args(args, method_name)
    return target_name, _tlm_packet_names(target_name, packet_name, item_name, scope), item_name


def _set_tlm_process_args_all_packets(args: tuple[Any, ...], method_name: str, scope: str = OPENC3_SCOPE):
    target_name, packet_name, item_name, value = _set_tlm_extract_args(args, method_name)
    _tlm_reject_read_only(target_name, packet_name, method_name)
    return target_name, _tlm_packet_names(target_name, packet_name, item_name, scope), item_name, value


def _tlm_extract_args(args: tuple[str, ...], method_name: str):
    match len(args):
        case 1:
            target_name, packet_name, item_name = extract_fields_from_tlm_text(args[0])
        case 3:
            target_name = args[0]
            packet_name = args[1]
            item_name = args[2]
        case _:
            # Invalid number of arguments
            raise RuntimeError(f"ERROR: Invalid number of arguments ({len(args)}) passed to {method_name}()")
    return target_name.upper(), packet_name.upper(), item_name.upper()


def _set_tlm_extract_args(args: tuple[Any, ...], method_name: str):
    match len(args):
        case 1:
            target_name, packet_name, item_name, value = extract_fields_from_set_tlm_text(args[0])
        case 4:
            target_name = args[0]
            packet_name = args[1]
            item_name = args[2]
            value = args[3]
        case _:
            # Invalid number of arguments
            raise RuntimeError(f"ERROR: Invalid number of arguments ({len(args)}) passed to {method_name}()")
    return target_name.upper(), packet_name.upper(), item_name.upper(), value


# Resolve LATEST to the packet with the latest packet time containing the item
def _tlm_resolve_packet_name(
    target_name: str, packet_name: str, item_name: str, cache_timeout: float = 0.1, scope: str = OPENC3_SCOPE
):
    if packet_name == "LATEST":
        return CvtModel.determine_latest_packet_for_item(target_name, item_name, cache_timeout, scope)
    # Determine if this item exists, it will raise appropriate errors if not
    TargetModel.packet_item(target_name, packet_name, item_name, scope=scope)
    return packet_name


VALUE_TYPE_ORDER = ["RAW", "CONVERTED", "FORMATTED"]


def _tlm_limits_values(item_config: dict[str, Any]) -> bool:
    """Return whether an item defines limits values or change limits.

    Items don't have to define the DEFAULT limits set so any limits set with
    values (or SEQUENCE, CHANGE, STATIC change limits) counts.

    Args:
        item_config: The item definition from the packet JSON

    Returns:
        Whether the item defines limits values in any limits set or change limits
    """
    limits = item_config.get("limits") or {}
    return any(
        isinstance(values, dict) and ("red_low" in values or "change_type" in values or "custom" in values)
        for values in limits.values()
    )


# Returns the value type available for an item given the requested value type
def _tlm_available_value_type(item_config: dict[str, Any], item_name: str, value_type: str):
    # Must request the raw value when dealing with the reserved items
    if item_name in Packet.RESERVED_ITEM_NAMES:
        return "RAW"
    # Arrays must be accessed as RAW since there's no conversion
    if item_config.get("array_size") is not None:
        return "RAW"
    # This logic must match the logic in Packet.decom
    converted = item_config.get("states") or (
        item_config.get("read_conversion") and item_config.get("data_type") != "DERIVED"
    )
    if value_type == "FORMATTED" or value_type == "WITH_UNITS":
        if item_config.get("format_string") or item_config.get("units"):
            return "FORMATTED"
        return "CONVERTED" if converted else "RAW"
    if value_type == "CONVERTED":
        return "CONVERTED" if converted else "RAW"
    return "RAW"  # RAW or unknown


# Historical lookup where some items are LATEST. latest_candidates maps the index
# of each LATEST item in cvt_items to the item to look up in every packet which contains it.
def _tlm_latest_history(
    cvt_items: list[TlmItem],
    latest_candidates: dict[int, list[TlmItem]],
    start_time: str,
    end_time: str | None,
    cache_timeout: float,
    scope: str,
):
    regular = [index for index in range(len(cvt_items)) if index not in latest_candidates]

    # The QuestDB lookup ASOF JOINs every packet to the rows of the first, so
    # a range needs a regular item first to drive the rows. Without one keep
    # the realtime behavior of using the packet received most recently now.
    if end_time is not None and all(cvt_items[index].item_name is None for index in regular):
        latest_packets = _tlm_latest_packets(
            [(cvt_item.target_name, cvt_item.packet_name, cvt_item.item_name) for cvt_item in cvt_items],
            cache_timeout,
            scope,
        )
        resolved = []
        for index, cvt_item in enumerate(cvt_items):
            # A LATEST item always has its target and item names
            if cvt_item.packet_name == "LATEST" and cvt_item.target_name and cvt_item.item_name:
                packet_name = latest_packets[cvt_item.target_name][cvt_item.item_name]
                # Use the candidate so the query asks for the value type and limits that packet has
                cvt_item = next(
                    (candidate for candidate in latest_candidates[index] if candidate.packet_name == packet_name),
                    cvt_item._replace(packet_name=packet_name),
                )
            resolved.append(cvt_item)
        return CvtModel.tsdb_lookup(resolved, start_time=start_time, end_time=end_time, scope=scope)

    # A packet without a table fails the query so skip those candidates
    packets = list(
        dict.fromkeys(
            (candidate.target_name, candidate.packet_name)
            for candidates in latest_candidates.values()
            for candidate in candidates
        )
    )
    existing = CvtModel.tsdb_packets_with_tables(packets, scope=scope)
    latest_candidates = {
        index: [candidate for candidate in candidates if (candidate.target_name, candidate.packet_name) in existing]
        for index, candidates in latest_candidates.items()
    }

    if end_time is not None:
        query = []
        query_index = {}

        def _add_query_item(query_item: TlmItem):
            if query_item not in query_index:
                query_index[query_item] = len(query)
                query.append(query_item)
            return query_index[query_item]

        # Regular items go in the query first so the first packet drives the rows
        positions: dict[int, int | list[tuple[int, int]]] = {}
        for index in regular:
            positions[index] = _add_query_item(cvt_items[index])
        for index, candidates in latest_candidates.items():
            positions[index] = [
                (
                    _add_query_item(candidate),
                    _add_query_item(
                        TlmItem(candidate.target_name, candidate.packet_name, "PACKET_TIMESECONDS", "RAW", None)
                    ),
                )
                for candidate in candidates
            ]
        rows = CvtModel.tsdb_lookup(query, start_time=start_time, end_time=end_time, scope=scope, flatten=False)
        if not isinstance(rows, list) or len(rows) == 0:
            return rows
        collapsed = []
        for row in rows:
            values = []
            for index in range(len(cvt_items)):
                position = positions[index]
                if isinstance(position, int):
                    values.append(row[position])
                else:
                    # Take the candidate with the newest packet time at this row
                    newest = _tlm_newest(
                        [(row[time_index][0], row[value_index]) for value_index, time_index in position]
                    )
                    values.append(newest or [None, None])
            collapsed.append(values)
        # Match tsdb_lookup which returns a flat array for a single row
        return collapsed[0] if len(collapsed) == 1 else collapsed

    # A point in time returns the last row of the first packet before start_time
    # with the other packets ASOF JOINed at that row. A candidate packet received
    # after that row would be missed so query each candidate packet on its own.
    found = False
    row = [[None, None] for _ in cvt_items]
    if not all(cvt_items[index].item_name is None for index in regular):
        result = CvtModel.tsdb_lookup(
            [cvt_items[index] for index in regular], start_time=start_time, scope=scope, flatten=False
        )
        if isinstance(result, list) and len(result) > 0:
            found = True
            for result_index, index in enumerate(regular):
                row[index] = result[0][result_index]
    # Group the LATEST items by candidate packet so each packet is queried once
    by_packet = {}
    for index, candidates in latest_candidates.items():
        for candidate in candidates:
            by_packet.setdefault((candidate.target_name, candidate.packet_name), {})[index] = candidate
    found_values = {}
    for (target_name, packet_name), packet_items in by_packet.items():
        query = list(dict.fromkeys(packet_items.values()))
        query.append(TlmItem(target_name, packet_name, "PACKET_TIMESECONDS", "RAW", None))
        result = CvtModel.tsdb_lookup(query, start_time=start_time, scope=scope, flatten=False)
        if not isinstance(result, list) or len(result) == 0:
            continue
        values = result[0]
        for index, query_item in packet_items.items():
            found_values.setdefault(index, []).append((values[-1][0], values[query.index(query_item)]))
    for index, candidates in found_values.items():
        value = _tlm_newest(candidates)
        if value is None:
            continue
        found = True
        row[index] = value
    return row if found else {}


# Return the value with the newest time from (time, value) pairs, or None
def _tlm_newest(candidates: list[tuple[Any, Any]]):
    candidates = [candidate for candidate in candidates if candidate[0] is not None]
    if not candidates:
        return None
    return max(candidates, key=lambda candidate: candidate[0])[1]


def _tlm_latest_packets(
    parsed: Sequence[Sequence[str | None]],
    cache_timeout: float | None,
    scope: str,
    packets: dict[str, dict[str, dict[str, Any]]] | None = None,
) -> dict[str, dict[str, str]]:
    """Resolve the packet of every LATEST item, reading each target's candidate packets once.

    Args:
        parsed: (target_name, packet_name, item_name, ...) per item.
        cache_timeout: Seconds a cached current value table read stays valid.
        scope: COSMOS scope.
        packets: Filled with the packet dicts read, keyed by target then packet name.

    Returns:
        The latest packet name keyed by target name then item name.

    Raises:
        RuntimeError: If an item doesn't exist or a packet has no current values.
    """
    if packets is None:
        packets = {}
    latest_items: dict[str, list[str]] = {}
    for target_name, packet_name, item_name, *_ in parsed:
        if packet_name == "LATEST" and target_name is not None and item_name is not None:
            latest_items.setdefault(target_name, []).append(item_name)
    return {
        target_name: CvtModel.determine_latest_packets_for_items(
            target_name, item_names, cache_timeout, scope, packets.setdefault(target_name, {})
        )
        for target_name, item_names in latest_items.items()
    }


def _tlm_packet_item(
    packet_items_by_name: dict[tuple[str, str], dict[str, dict[str, Any]]],
    target_name: str,
    packet_name: str,
    item_name: str,
    scope: str,
) -> dict[str, Any]:
    """Return an item definition like TargetModel.packet_item, indexing each packet once.

    LATEST looks up many items in the same packets, so each packet's items are
    indexed by name in packet_items_by_name for the rest of the request.

    Args:
        packet_items_by_name: Index of the packets read so far in this request.
        target_name: Target name.
        packet_name: Packet name.
        item_name: Item name.
        scope: COSMOS scope.

    Returns:
        The item definition.

    Raises:
        RuntimeError: If the packet or item doesn't exist.
    """
    key = (target_name, packet_name)
    items = packet_items_by_name.get(key)
    if items is None:
        packet = TargetModel.packet(target_name, packet_name, scope=scope)
        items = {item["name"]: item for item in packet["items"]}
        packet_items_by_name[key] = items
    item = items.get(str(item_name))
    if item is None:
        raise RuntimeError(f"Item '{target_name} {packet_name} {item_name}' does not exist (TargetModel)")
    return item


# Expand LATEST to every packet containing the item
def _tlm_packet_names(target_name: str, packet_name: str, item_name: str, scope: str = OPENC3_SCOPE):
    if packet_name == "LATEST":
        packet_names = TargetModel.get_item_to_packet_map(target_name, scope=scope).get(item_name)
        if packet_names is None:
            raise RuntimeError(f"Item '{target_name} LATEST {item_name}' does not exist for scope: {scope}")
        return packet_names
    # Determine if this item exists, it will raise appropriate errors if not
    TargetModel.packet_item(target_name, packet_name, item_name, scope=scope)
    return [packet_name]
