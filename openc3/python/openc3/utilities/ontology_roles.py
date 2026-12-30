# Copyright 2026 OpenC3, Inc.
# All Rights Reserved.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
# See LICENSE.md for more details.

# This file may also be used under the terms of a commercial license
# if purchased from OpenC3, Inc.

"""The roles a script declared with ontology_role().

A role is a virtual target name starting with $, such as $BUS in
"$BUS STATUS MEAS_VOLTAGE". It stands for a target which implements an ontology,
and for its ontology packets: "PS POWER_SUPPLY_CH2_STATUS MEAS_VOLTAGE". Only
clients know about roles, so ApiServerProxy uses this to give the server real names.

Dashboards do the same in openc3-js-common/src/utils/ontologyRoles.js.
"""

import os
import re
import sys
from collections.abc import Callable, Iterable
from dataclasses import dataclass
from typing import Any


PREFIX = "$"
# Names can't have __, which separates the parts of $BUS__STATUS__MEAS_VOLTAGE__RAW
NAME_REGEX = re.compile(r"[A-Z](?:_?[A-Z0-9])*")
# Script Runner sets this to say whether a person started the script
INTERACTIVE_VARIABLE = "OPENC3_SCRIPT_INTERACTIVE"

# API methods which take "TGT PKT ..." as one text, or TGT, PKT, ... as arguments
COMMAND_METHODS = (
    "cmd",
    "cmd_no_range_check",
    "cmd_no_hazardous_check",
    "cmd_no_checks",
    "cmd_raw",
    "cmd_raw_no_range_check",
    "cmd_raw_no_hazardous_check",
    "cmd_raw_no_checks",
    "build_cmd",
    "build_command",
    "enable_cmd",
    "disable_cmd",
    "get_cmd",
    "get_command",
    "get_param",
    "get_parameter",
    "get_cmd_buffer",
    "get_cmd_hazardous",
    "get_cmd_value",
    "get_cmd_time",
    "get_cmd_cnt",
)
TELEMETRY_METHODS = (
    "tlm",
    "tlm_raw",
    "tlm_formatted",
    "tlm_with_units",
    "set_tlm",
    "inject_tlm",
    "override_tlm",
    "normalize_tlm",
    "get_tlm_buffer",
    "get_tlm_packet",
    "get_tlm",
    "get_telemetry",
    "get_item",
    "get_tlm_cnt",
    "get_packet_derived_items",
)
# API methods which take [[TGT, PKT], ...]
COMMAND_LIST_METHODS = ("get_cmd_cnts",)
TELEMETRY_LIST_METHODS = ("subscribe_packets", "get_tlm_cnts")
# API methods which take ["TGT__PKT__ITEM__TYPE", ...]
ITEM_LIST_METHODS = ("get_tlm_values", "get_tlm_available")
# API methods which take a target without a packet, and which argument it is
TARGET_METHODS = {
    "get_target": 0,
    "target_implements": 0,
    "get_limits_groups": 0,
    "get_all_cmds": 0,
    "get_all_commands": 0,
    "get_all_cmd_names": 0,
    "get_all_command_names": 0,
    "get_all_tlm": 0,
    "get_all_telemetry": 0,
    "get_all_tlm_names": 0,
    "get_all_telemetry_names": 0,
    "get_all_tlm_item_names": 0,
    "map_target_to_interface": 0,
    "unmap_target_from_interface": 0,
    "interface_target_enable": 1,
    "interface_target_disable": 1,
    "map_target_to_router": 0,
    "unmap_target_from_router": 0,
    "router_target_enable": 1,
    "router_target_disable": 1,
}
# Alarms come from the target's own items. Limits on an ontology item would
# report the same fault twice.
LIMITS_METHODS = (
    "limits_enabled",
    "enable_limits",
    "disable_limits",
    "get_limits",
    "set_limits",
    "set_state_color",
    "enable_limits_group",
    "disable_limits_group",
    "get_overall_limits_state",
)
# A dict because this is looked up for every API call
NAMES_KIND = {
    method: kind
    for kind, methods in {
        "command": COMMAND_METHODS,
        "telemetry": TELEMETRY_METHODS,
        "command_list": COMMAND_LIST_METHODS,
        "telemetry_list": TELEMETRY_LIST_METHODS,
        "item_list": ITEM_LIST_METHODS,
        "target": TARGET_METHODS,
        "limits": LIMITS_METHODS,
    }.items()
    for method in methods
}
# The server uses the names in these requests after the script is done
REFUSED_ENDPOINTS = re.compile(r"/openc3-api/(?:screen|timeline|autonomic)(?:/|$)")


@dataclass
class Role:
    """A declared role. instance is the chosen entry of get_ontology_instances."""

    name: str
    ontology: str
    instance: dict[str, Any]
    scope: str


_roles: dict[str, Role] = {}
_subscriptions: dict[tuple[str, str, str], tuple[str, str]] = {}


def clear() -> None:
    """Forget all the roles."""
    _roles.clear()
    _subscriptions.clear()


def get_role(name: str) -> Role | None:
    """Return the role with a name, or None if it isn't declared.

    Args:
        name: Name without the $.

    Returns:
        The role, or None.
    """
    return _roles.get(name)


def set_role(name: str, ontology: str, instance: dict[str, Any], scope: str) -> None:
    """Declare a role, or give it another target.

    Args:
        name: Name without the $.
        ontology: Ontology name.
        instance: The chosen entry of get_ontology_instances.
        scope: COSMOS scope of the target.
    """
    _roles[name] = Role(name, ontology, instance, scope)


def is_role(target_name: Any) -> bool:
    """Return whether a name is a role's instead of a real target's.

    Args:
        target_name: Target name, or a text which starts with one.

    Returns:
        True for a role.
    """
    return isinstance(target_name, str) and target_name.lstrip().startswith(PREFIX)


def instance_id(instance: dict[str, Any]) -> str:
    """Return how an instance is written.

    Args:
        instance: An entry of get_ontology_instances.

    Returns:
        "PS CH2", or "PS" if it has no name.
    """
    return " ".join(name for name in (instance["target_name"], instance.get("instance")) if name)


def choices(instances: Iterable[dict[str, Any]]) -> dict[str, dict[str, Any]]:
    """Return instances by the text to choose them by.

    Args:
        instances: Entries of get_ontology_instances.

    Returns:
        The same entries keyed by a text such as "PS CH2 (Payload)".
    """
    result = {}
    for instance in instances:
        label = instance.get("label")
        result[instance_id(instance) + (f" ({label})" if label else "")] = instance
    return result


def find_instance(named: str, conforming: list[dict[str, Any]], needed: str) -> dict[str, Any]:
    """Return the instance with a name.

    "PS" alone doesn't stand for its only channel, because it could get another one.

    Args:
        named: "PS" or "PS CH2".
        conforming: The entries of get_ontology_instances which can fill the role.
        needed: The ontology with its version, if any.

    Returns:
        The entry of conforming.

    Raises:
        RuntimeError: If it isn't one of them.
    """
    for instance in conforming:
        if instance_id(instance) == named:
            return instance

    target_name = named.split()[0]
    others = [instance_id(each) for each in conforming if each["target_name"] == target_name]
    if not others:
        raise RuntimeError(f"{named} isn't installed or doesn't implement {needed}")
    last = others.pop()
    names = f"{', '.join(others)} and {last} do" if others else f"{last} does"
    raise RuntimeError(f"{named} doesn't implement {needed}, but {names}")


def can_ask() -> bool:
    """Return whether there's a person to choose a target.

    Returns:
        False for a script started by a timeline or reaction, or without a terminal.
    """
    interactive = os.environ.get(INTERACTIVE_VARIABLE)
    return interactive == "true" if interactive else sys.stdin.isatty()


def resolve(method_name: str, args: tuple[Any, ...], scope: str) -> tuple[Any, ...]:
    """Replace the roles in the arguments of an API method with real names.

    Args:
        method_name: Name of the API method.
        args: Its arguments.
        scope: COSMOS scope of the call.

    Returns:
        args itself if it has no roles.

    Raises:
        RuntimeError: If a role isn't declared, doesn't have the packet, or can't be
            used with the method.
    """
    match NAMES_KIND.get(method_name):
        case "command":
            return _resolve_packet_args(args, "commands", scope)
        case "telemetry":
            return _resolve_packet_args(args, "telemetry", scope)
        case "command_list":
            return _resolve_list(args, lambda packet: _resolve_packet_names(packet, "commands", scope))
        case "telemetry_list":

            def resolve_packet(packet: Any) -> Any:
                resolved = _resolve_packet_names(packet, "telemetry", scope)
                if method_name == "subscribe_packets":
                    _subscribe(packet, resolved, scope)
                return resolved

            return _resolve_list(args, resolve_packet)
        case "item_list":
            return _resolve_list(args, lambda item: _resolve_item(item, scope))
        case "target":
            return _resolve_target_arg(args, TARGET_METHODS[method_name], scope)
        case "limits":
            _refuse(
                args,
                lambda role: (
                    f"{method_name} doesn't work with {role}. "
                    "Limits belong to the target's own items, so use their names."
                ),
            )
    return args


def resolve_call(method_name: str, args: tuple[Any, ...], scope: str) -> tuple[tuple[Any, ...], str]:
    """Replace the roles in a call which is printed.

    Args:
        method_name: Name of the API method.
        args: Its arguments.
        scope: COSMOS scope of the call.

    Returns:
        The arguments with real names, and what to print after the call: "  # $BUS",
        or nothing if it has no role.
    """
    if not args or not is_role(args[0]):
        return args, ""
    return resolve(method_name, args, scope), f"  # {args[0].split()[0].upper()}"


def check_request(endpoint: Any, data: Any) -> None:
    """Raise an error if an HTTP request for something the server keeps contains a role.

    Args:
        endpoint: Path of the request.
        data: Body of the request.

    Raises:
        RuntimeError: If it contains a role.
    """
    if not REFUSED_ENDPOINTS.match(str(endpoint)):
        return
    names = [re.sub(r"^%24", PREFIX, part) for part in str(endpoint).split("/")]
    _refuse(
        [names, data],
        lambda role: (
            f"Screens, timelines, triggers and reactions can't use {role}, because only this script "
            "knows about it. Use the names of its target."
        ),
    )


def check_stream(names: Iterable[Any]) -> None:
    """Raise an error if the items or packets of a stream contain a role.

    Args:
        names: Such as DECOM__TLM__INST__ADCS__POSX__CONVERTED, or a list of it and a key.

    Raises:
        RuntimeError: If one contains a role.
    """
    texts = [name[0] if isinstance(name, list | tuple) and name else name for name in names]
    target_names = [parts[2] for parts in (str(text).split("__") for text in texts) if len(parts) > 2]
    _refuse(target_names, lambda role: f"The streaming API doesn't work with {role}. Use the names of its target.")


def describe(target_name: str, packet_name: str, *item_name: str) -> str:
    """Return names for output, with the role if there is one.

    Args:
        target_name: Target name, or a role.
        packet_name: Packet name.
        *item_name: Item name, if any.

    Returns:
        A text such as "PS POWER_SUPPLY_CH2_STATUS MEAS_VOLTAGE ($BUS)".
    """
    role = _roles.get(_role_name(target_name)) if is_role(target_name) else None
    if role:
        target_name, packet_name = _resolve_packet(target_name, packet_name, "telemetry", role.scope)
    text = " ".join((target_name, packet_name, *item_name)).upper()
    return f"{text} ({PREFIX}{role.name})" if role else text


def add_names(packets: Iterable[dict[str, Any]], scope: str) -> None:
    """Add role_name and role_packet_name to packets subscribed to by a role.

    Args:
        packets: Packets returned by get_packets.
        scope: COSMOS scope of the packets.
    """
    if not _subscriptions:
        return
    for packet in packets:
        names = _subscriptions.get((scope, packet.get("target_name", ""), packet.get("packet_name", "")))
        if names:
            packet["role_name"], packet["role_packet_name"] = names


def _refuse(value: Any, message: Callable[[str], str]) -> None:
    """Raise message(role) if there's a role anywhere in value."""
    match value:
        case str():
            role = re.match(r"\s*(\$[A-Za-z]\w*)", value)
            if role:
                raise RuntimeError(message(role[1]))
        case list() | tuple():
            for each in value:
                _refuse(each, message)
        case dict():
            for each in value.values():
                _refuse(each, message)


def _role_name(target_name: str) -> str:
    return target_name.strip().removeprefix(PREFIX).upper()


def _find_role(target_name: str, scope: str) -> Role:
    name = _role_name(target_name)
    role = _roles.get(name)
    if not role:
        raise RuntimeError(f"Unknown role {PREFIX}{name}. Declare it with ontology_role first.")
    if role.scope != scope:
        raise RuntimeError(f"{PREFIX}{name} is a role in scope {role.scope}, not {scope}")
    return role


def _resolve_packet(target_name: str, packet_name: Any, commands_or_telemetry: str, scope: str) -> tuple[str, Any]:
    """Return the real target and packet names.

    A role only has the packets of its ontology, because other targets don't have
    the target's own packets.
    """
    role = _find_role(target_name, scope)
    # Without a packet the server says what's missing
    if packet_name is None:
        return role.instance["target_name"], None

    packet = (role.instance.get(commands_or_telemetry) or {}).get(str(packet_name).upper())
    if not packet:
        kind = "command" if commands_or_telemetry == "commands" else "packet"
        raise RuntimeError(
            f"{PREFIX}{role.name} is {instance_id(role.instance)}, "
            f"which has no {role.ontology} {str(packet_name).upper()} {kind}"
        )
    return role.instance["target_name"], packet["packet_name"]


def _resolve_packet_args(args: tuple[Any, ...], commands_or_telemetry: str, scope: str) -> tuple[Any, ...]:
    if not args or not is_role(args[0]):
        return args
    if len(args) == 1:
        target_name, *names = args[0].split(None, 2)
        packet_name, *rest = names or (None,)
        resolved = _resolve_packet(target_name, packet_name, commands_or_telemetry, scope)
        return (" ".join(name for name in (*resolved, *rest) if name),)
    return (*_resolve_packet(args[0], args[1], commands_or_telemetry, scope), *args[2:])


def _resolve_packet_names(packet: Any, commands_or_telemetry: str, scope: str) -> Any:
    """Resolve [target, packet]."""
    if not isinstance(packet, list | tuple):
        return packet
    return list(_resolve_packet_args(tuple(packet), commands_or_telemetry, scope))


def _resolve_list(args: tuple[Any, ...], resolve_each: Callable[[Any], Any]) -> tuple[Any, ...]:
    if not args or not isinstance(args[0], list | tuple):
        return args
    return ([resolve_each(each) for each in args[0]], *args[1:])


def _resolve_item(item: Any, scope: str) -> Any:
    if not is_role(item):
        return item
    target_name, *names = item.strip().split("__", 2)
    packet_name, *rest = names or (None,)
    resolved = _resolve_packet(target_name, packet_name, "telemetry", scope)
    return "__".join(name for name in (*resolved, *rest) if name)


def _resolve_target_arg(args: tuple[Any, ...], index: int, scope: str) -> tuple[Any, ...]:
    names = args[index] if len(args) > index else None
    several = isinstance(names, list | tuple)
    if not any(is_role(name) for name in (names if several else [names])):
        return args

    def resolve_target(name: Any) -> Any:
        return _find_role(name, scope).instance["target_name"] if is_role(name) else name

    resolved = [resolve_target(name) for name in names] if several else resolve_target(names)
    return (*args[:index], resolved, *args[index + 1 :])


def _subscribe(packet: Any, resolved: Any, scope: str) -> None:
    if packet and is_role(packet[0]):
        target_name, packet_name = resolved
        _subscriptions[(scope, target_name, packet_name)] = (
            f"{PREFIX}{_role_name(packet[0])}",
            str(packet[1]).upper(),
        )
