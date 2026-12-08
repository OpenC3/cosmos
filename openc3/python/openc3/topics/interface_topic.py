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
import time
from collections.abc import Callable
from typing import TYPE_CHECKING, Any

from openc3.environment import OPENC3_SCOPE
from openc3.topics.topic import Topic
from openc3.utilities.db_shard_resolver import DbShardResolver
from openc3.utilities.json import JsonDecoder


if TYPE_CHECKING:
    from openc3.api.api_types import ValueType


class InterfaceTopic(Topic):
    COMMAND_ACK_TIMEOUT_S = 30
    while_receive_commands = False

    @classmethod
    def _db_shard_for_interface(cls, interface_name: str, scope: str) -> int:
        """Look up db_shard from InterfaceModel stored on db_shard 0.

        Topic routes the interface topics itself; this is kept for code which needs the number.

        Args:
            interface_name: Interface name.
            scope: Scope name.

        Returns:
            The interface's db_shard or 0 if it's unknown.
        """
        return DbShardResolver.for_interface(interface_name, scope)

    # Generate a list of topics for this interface. This includes the interface itself
    # and all the targets which are assigned to this interface.
    @classmethod
    def topics(cls, interface, scope=OPENC3_SCOPE):
        topics = []
        topics.append(f"{{{scope}__CMD}}INTERFACE__{interface.name}")
        for target_name in interface.cmd_target_names:
            topics.append(f"{{{scope}__CMD}}TARGET__{target_name}")
        topics.append("OPENC3__SYSTEM__EVENTS")  # Add System Events
        return topics

    @classmethod
    def receive_commands(
        cls,
        method: Callable[[str, str, dict[Any, Any], Any], Any],
        interface: Any,
        scope: str = OPENC3_SCOPE,
        db_shard: int = 0,
    ) -> None:
        """Read the interface's command topics until while_receive_commands is cleared.

        Each message is passed to method and an ack is written when it returns a result.

        Args:
            method: Called with (topic, msg_id, msg_hash, redis) for each message.
            interface: The interface.
            scope: Scope name.
            db_shard: The interface's db_shard. The interface command topic and
                system events are read from it, target command topics from their
                target's db_shard.
        """
        db_shard = int(db_shard or 0)
        topics = cls.topics(interface, scope=scope)
        InterfaceTopic.while_receive_commands = True
        while InterfaceTopic.while_receive_commands:
            for topic, msg_id, msg_hash, redis in Topic.read_topics(topics, non_target_db_shard=db_shard):
                result = method(topic, msg_id, msg_hash, redis)
                if result is not None:
                    Topic.write_ack(topic, result, msg_id, non_target_db_shard=db_shard)

    @classmethod
    def write_raw(cls, interface_name: str, data: bytes, scope: str, timeout: float | None = None) -> None:
        """Write raw data to an interface and wait for the interface to ack it.

        Args:
            interface_name: Interface name.
            data: Raw bytes to write.
            scope: Scope name.
            timeout: Seconds to wait for the ack, None for COMMAND_ACK_TIMEOUT_S.

        Raises:
            RuntimeError: If the write fails or isn't acked before the timeout.
        """
        interface_name = interface_name.upper()

        if timeout is None:
            timeout = cls.COMMAND_ACK_TIMEOUT_S
        ack_topic = f"{{{scope}__ACKCMD}}INTERFACE__{interface_name}"
        Topic.update_topic_offsets([ack_topic])

        cmd_id = Topic.write_topic(f"{{{scope}__CMD}}INTERFACE__{interface_name}", {"raw": data}, "*", 100)
        start_time = time.time()
        while (time.time() - start_time) < timeout:
            for _, _, msg_hash, _ in Topic.read_topics([ack_topic]):
                if msg_hash[b"id"] == cmd_id:
                    result = msg_hash[b"result"].decode()
                    if result == "SUCCESS":
                        return
                    else:
                        raise RuntimeError(result)
        raise RuntimeError(f"Timeout of {timeout}s waiting for cmd ack")

    @classmethod
    def connect_interface(cls, interface_name: str, *interface_params: Any, scope: str = OPENC3_SCOPE) -> None:
        """Tell an interface to connect.

        Args:
            interface_name: Interface name.
            *interface_params: Parameters to connect with, none to use the configured ones.
            scope: Scope name.
        """
        if interface_params and len(interface_params) != 0:
            Topic.write_topic(
                f"{{{scope}__CMD}}INTERFACE__{interface_name}",
                {"connect": "true", "params": json.dumps(interface_params)},
                "*",
                100,
            )
        else:
            Topic.write_topic(f"{{{scope}__CMD}}INTERFACE__{interface_name}", {"connect": "true"}, "*", 100)

    @classmethod
    def disconnect_interface(cls, interface_name: str, scope: str = OPENC3_SCOPE) -> None:
        """Tell an interface to disconnect.

        Args:
            interface_name: Interface name.
            scope: Scope name.
        """
        Topic.write_topic(f"{{{scope}__CMD}}INTERFACE__{interface_name}", {"disconnect": "true"}, "*", 100)

    @classmethod
    def start_raw_logging(cls, interface_name: str, scope: str = OPENC3_SCOPE) -> None:
        """Tell an interface to start logging its raw data streams.

        Args:
            interface_name: Interface name.
            scope: Scope name.
        """
        Topic.write_topic(f"{{{scope}__CMD}}INTERFACE__{interface_name}", {"log_stream": "true"}, "*", 100)

    @classmethod
    def stop_raw_logging(cls, interface_name: str, scope: str = OPENC3_SCOPE) -> None:
        """Tell an interface to stop logging its raw data streams.

        Args:
            interface_name: Interface name.
            scope: Scope name.
        """
        Topic.write_topic(f"{{{scope}__CMD}}INTERFACE__{interface_name}", {"log_stream": "false"}, "*", 100)

    @classmethod
    def shutdown(cls, interface: Any, scope: str = OPENC3_SCOPE) -> None:
        """Stop receive_commands and tell the interface's microservice to shut down.

        Args:
            interface: The interface.
            scope: Scope name.
        """
        InterfaceTopic.while_receive_commands = False
        Topic.write_topic(f"{{{scope}__CMD}}INTERFACE__{interface.name}", {"shutdown": "true"}, "*", 100)

    @classmethod
    def interface_cmd(cls, interface_name: str, cmd_name: str, *cmd_params: Any, scope: str = OPENC3_SCOPE) -> None:
        """Send a command to an interface's interface_cmd method.

        Args:
            interface_name: Interface name.
            cmd_name: Name of the interface command.
            *cmd_params: Parameters for the interface command.
            scope: Scope name.
        """
        data = {"cmd_name": cmd_name, "cmd_params": cmd_params}
        Topic.write_topic(f"{{{scope}__CMD}}INTERFACE__{interface_name}", {"interface_cmd": json.dumps(data)}, "*", 100)

    @classmethod
    def protocol_cmd(
        cls,
        interface_name: str,
        cmd_name: str,
        *cmd_params: Any,
        read_write: str = "READ_WRITE",
        index: int = -1,
        scope: str = OPENC3_SCOPE,
    ) -> None:
        """Send a command to the protocol_cmd method of an interface's protocols.

        Args:
            interface_name: Interface name.
            cmd_name: Name of the protocol command.
            *cmd_params: Parameters for the protocol command.
            read_write: Protocols to send to: READ, WRITE or READ_WRITE.
            index: Index of the protocol in the stack, -1 for every protocol.
            scope: Scope name.
        """
        data = {"cmd_name": cmd_name, "cmd_params": cmd_params, "read_write": str(read_write).upper(), "index": index}
        Topic.write_topic(f"{{{scope}__CMD}}INTERFACE__{interface_name}", {"protocol_cmd": json.dumps(data)}, "*", 100)

    @classmethod
    def inject_tlm(
        cls,
        interface_name: str,
        target_name: str,
        packet_name: str,
        item_hash: dict[str, Any] | None = None,
        type: "ValueType" = "CONVERTED",
        stored: bool = False,
        timeout: float | None = None,
        scope: str = OPENC3_SCOPE,
        received_time: int | None = None,
    ) -> None:
        """Inject a telemetry packet through an interface and wait for the interface to ack it.

        Args:
            interface_name: Interface name.
            target_name: Target name.
            packet_name: Packet name.
            item_hash: Item names mapped to the values to change.
            type: Value type of the item_hash values.
            stored: Whether to flag the packet as stored (historical) telemetry.
            timeout: Seconds to wait for the ack, None for COMMAND_ACK_TIMEOUT_S.
            scope: Scope name.
            received_time: Received time in nanoseconds since the Unix epoch, None for now.

        Raises:
            RuntimeError: If the inject fails or isn't acked before the timeout.
        """
        interface_name = interface_name.upper()

        if timeout is None:
            timeout = cls.COMMAND_ACK_TIMEOUT_S
        ack_topic = f"{{{scope}__ACKCMD}}INTERFACE__{interface_name}"
        Topic.update_topic_offsets([ack_topic])

        data = {}
        data["target_name"] = target_name.upper()
        data["packet_name"] = packet_name.upper()
        data["item_hash"] = item_hash
        data["type"] = type
        data["stored"] = stored
        if received_time is not None:
            data["received_time"] = received_time
        cmd_id = Topic.write_topic(
            f"{{{scope}__CMD}}INTERFACE__{interface_name}", {"inject_tlm": json.dumps(data)}, "*", 100
        )
        start_time = time.time()
        while (time.time() - start_time) < timeout:
            for _, _, msg_hash, _ in Topic.read_topics([ack_topic]):
                if msg_hash[b"id"] == cmd_id:
                    result = msg_hash[b"result"].decode()
                    if result == "SUCCESS":
                        return
                    else:
                        raise RuntimeError(result)
        raise RuntimeError(f"Timeout of {timeout}s waiting for cmd ack")

    @classmethod
    def interface_target_enable(
        cls,
        interface_name: str,
        target_name: str,
        cmd_only: bool = False,
        tlm_only: bool = False,
        scope: str = OPENC3_SCOPE,
    ) -> None:
        """Enable a target on an interface.

        Args:
            interface_name: Interface name.
            target_name: Target name.
            cmd_only: Only enable commands.
            tlm_only: Only enable telemetry.
            scope: Scope name.
        """
        data = {"target_name": target_name.upper(), "cmd_only": cmd_only, "tlm_only": tlm_only, "action": "enable"}
        Topic.write_topic(
            f"{{{scope}__CMD}}INTERFACE__{interface_name}", {"target_control": json.dumps(data)}, "*", 100
        )

    @classmethod
    def interface_target_disable(
        cls,
        interface_name: str,
        target_name: str,
        cmd_only: bool = False,
        tlm_only: bool = False,
        scope: str = OPENC3_SCOPE,
    ) -> None:
        """Disable a target on an interface.

        Args:
            interface_name: Interface name.
            target_name: Target name.
            cmd_only: Only disable commands.
            tlm_only: Only disable telemetry.
            scope: Scope name.
        """
        data = {"target_name": target_name.upper(), "cmd_only": cmd_only, "tlm_only": tlm_only, "action": "disable"}
        Topic.write_topic(
            f"{{{scope}__CMD}}INTERFACE__{interface_name}", {"target_control": json.dumps(data)}, "*", 100
        )

    @classmethod
    def interface_details(
        cls, interface_name: str, scope: str = OPENC3_SCOPE, timeout: float | None = None
    ) -> dict[str, Any]:
        """Ask an interface for its details and wait for the answer.

        Args:
            interface_name: Interface name.
            scope: Scope name.
            timeout: Seconds to wait for the ack, None for COMMAND_ACK_TIMEOUT_S.

        Returns:
            The interface's details.

        Raises:
            RuntimeError: If the interface fails to return details or doesn't
                answer before the timeout.
        """
        interface_name = interface_name.upper()

        if timeout is None:
            timeout = cls.COMMAND_ACK_TIMEOUT_S
        ack_topic = f"{{{scope}__ACKCMD}}INTERFACE__{interface_name}"
        Topic.update_topic_offsets([ack_topic])

        cmd_id = Topic.write_topic(
            f"{{{scope}__CMD}}INTERFACE__{interface_name}", {"interface_details": "true"}, "*", 100
        )
        start_time = time.time()
        while (time.time() - start_time) < timeout:
            for _, _, msg_hash, _ in Topic.read_topics([ack_topic]):
                if msg_hash[b"id"] == cmd_id:
                    result = msg_hash[b"result"].decode()
                    try:
                        return json.loads(result, cls=JsonDecoder)
                    except json.JSONDecodeError:
                        # The microservice returns a plain error message rather than JSON if details raises
                        raise RuntimeError(f"interface_details failed: {result}") from None
        raise RuntimeError(f"Timeout of {timeout}s waiting for cmd ack")
