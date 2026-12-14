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
from collections.abc import Generator
from typing import TYPE_CHECKING, Any

from openc3.environment import OPENC3_SCOPE
from openc3.system.system import System
from openc3.topics.topic import Topic
from openc3.utilities.db_shard_resolver import DbShardResolver
from openc3.utilities.json import JsonDecoder


if TYPE_CHECKING:
    from openc3.packets.packet import Packet


class RouterTopic(Topic):
    COMMAND_ACK_TIMEOUT_S = 30

    @classmethod
    def _db_shard_for_router(cls, router_name: str, scope: str) -> int:
        """Look up db_shard from RouterModel stored on db_shard 0.

        Topic routes the router topics itself; this is kept for code which needs the number.

        Args:
            router_name: Router name.
            scope: Scope name.

        Returns:
            The router's db_shard or 0 if it's unknown.
        """
        return DbShardResolver.for_router(router_name, scope)

    # Generate a list of topics for this router. This includes the router itself
    # and all the targets which are assigned to this router.
    @classmethod
    def topics(cls, router, scope=OPENC3_SCOPE):
        topics = []
        topics.append(f"{{{scope}__CMD}}ROUTER__{router.name}")
        for target_name in router.tlm_target_names:
            for _, packet in System.telemetry.packets(target_name).items():
                topics.append(f"{scope}__TELEMETRY__{{{packet.target_name}}}__{packet.packet_name}")
        return topics

    @classmethod
    def receive_telemetry(
        cls, router: Any, scope: str = OPENC3_SCOPE, db_shard: int = 0
    ) -> Generator[tuple[str, str, dict[Any, Any], Any], Any, None]:
        """Read the router's command topic and its targets' telemetry forever.

        Sending a result (with send) for a router command writes an ack.

        Args:
            router: The router.
            scope: Scope name.
            db_shard: The router's db_shard. The router command topic is read from
                it, telemetry topics from their target's db_shard.

        Yields:
            (topic, msg_id, msg_hash, redis) for each message.
        """
        db_shard = int(db_shard or 0)
        topics = cls.topics(router, scope=scope)
        while True:
            for topic, msg_id, msg_hash, redis in Topic.read_topics(topics, non_target_db_shard=db_shard):
                result = yield topic, msg_id, msg_hash, redis
                if result is not None and "CMD}ROUTER" in topic:
                    Topic.write_ack(topic, result, msg_id, non_target_db_shard=db_shard)

    @classmethod
    def route_command(cls, packet: "Packet", target_names: list[str], scope: str = OPENC3_SCOPE) -> None:
        """Send a command received by a router to its target's interface.

        Args:
            packet: The command, identified or not.
            target_names: The router's command targets. An unidentified command is
                sent to the target if there's only one.
            scope: Scope name.

        Raises:
            RuntimeError: If the command isn't identified and there isn't exactly one target.
        """
        # Write to the target's db_shard where its interface reads commands
        if packet.identified():
            topic = f"{{{scope}__CMD}}TARGET__{packet.target_name}"
            Topic.write_topic(
                topic,
                {
                    "target_name": packet.target_name,
                    "cmd_name": packet.packet_name,
                    "cmd_buffer": bytes(packet.buffer_no_copy()),
                },
                "*",
                100,
            )
        elif len(target_names) == 1:
            topic = f"{{{scope}__CMD}}TARGET__{target_names[0]}"
            # Name the routed target so the interface identifies against it (and sends it as UNKNOWN if that fails)
            Topic.write_topic(
                topic,
                {
                    "target_name": target_names[0],
                    "cmd_name": "UNKNOWN",
                    "cmd_buffer": bytes(packet.buffer_no_copy()),
                },
                "*",
                100,
            )
        else:
            target_name = "UNKNOWN"
            if packet.target_name is not None:
                target_name = packet.target_name
            packet_name = "UNKNOWN"
            if packet.packet_name is not None:
                packet_name = packet.packet_name
            raise RuntimeError(f"No route for command: {target_name} {packet_name}")

    @classmethod
    def connect_router(cls, router_name: str, *router_params: Any, scope: str = OPENC3_SCOPE) -> None:
        """Tell a router to connect.

        Args:
            router_name: Router name.
            *router_params: Parameters to connect with, none to use the configured ones.
            scope: Scope name.
        """
        if router_params and len(router_params) != 0:
            Topic.write_topic(
                f"{{{scope}__CMD}}ROUTER__{router_name}",
                {"connect": "true", "params": json.dumps(router_params)},
                "*",
                100,
            )
        else:
            Topic.write_topic(f"{{{scope}__CMD}}ROUTER__{router_name}", {"connect": "true"}, "*", 100)

    @classmethod
    def disconnect_router(cls, router_name: str, scope: str = OPENC3_SCOPE) -> None:
        """Tell a router to disconnect.

        Args:
            router_name: Router name.
            scope: Scope name.
        """
        Topic.write_topic(f"{{{scope}__CMD}}ROUTER__{router_name}", {"disconnect": "True"}, "*", 100)

    @classmethod
    def start_raw_logging(cls, router_name: str, scope: str = OPENC3_SCOPE) -> None:
        """Tell a router to start logging its raw data streams.

        Args:
            router_name: Router name.
            scope: Scope name.
        """
        Topic.write_topic(f"{{{scope}__CMD}}ROUTER__{router_name}", {"log_stream": "True"}, "*", 100)

    @classmethod
    def stop_raw_logging(cls, router_name: str, scope: str = OPENC3_SCOPE) -> None:
        """Tell a router to stop logging its raw data streams.

        Args:
            router_name: Router name.
            scope: Scope name.
        """
        Topic.write_topic(f"{{{scope}__CMD}}ROUTER__{router_name}", {"log_stream": "False"}, "*", 100)

    @classmethod
    def shutdown(cls, router: Any, scope: str = OPENC3_SCOPE) -> None:
        """Tell the router's microservice to shut down.

        Args:
            router: The router.
            scope: Scope name.
        """
        Topic.write_topic(f"{{{scope}__CMD}}ROUTER__{router.name}", {"shutdown": "True"}, "*", 100)

    @classmethod
    def router_cmd(cls, router_name: str, cmd_name: str, *cmd_params: Any, scope: str = OPENC3_SCOPE) -> None:
        """Send a command to a router's interface_cmd method.

        Args:
            router_name: Router name.
            cmd_name: Name of the router command.
            *cmd_params: Parameters for the router command.
            scope: Scope name.
        """
        data = {"cmd_name": cmd_name, "cmd_params": cmd_params}
        Topic.write_topic(f"{{{scope}__CMD}}ROUTER__{router_name}", {"router_cmd": json.dumps(data)}, "*", 100)

    @classmethod
    def protocol_cmd(
        cls,
        router_name: str,
        cmd_name: str,
        *cmd_params: Any,
        read_write: str = "READ_WRITE",
        index: int = -1,
        scope: str = OPENC3_SCOPE,
    ) -> None:
        """Send a command to the protocol_cmd method of a router's protocols.

        Args:
            router_name: Router name.
            cmd_name: Name of the protocol command.
            *cmd_params: Parameters for the protocol command.
            read_write: Protocols to send to: READ, WRITE or READ_WRITE.
            index: Index of the protocol in the stack, -1 for every protocol.
            scope: Scope name.
        """
        data = {"cmd_name": cmd_name, "cmd_params": cmd_params, "read_write": str(read_write).upper(), "index": index}
        Topic.write_topic(f"{{{scope}__CMD}}ROUTER__{router_name}", {"protocol_cmd": json.dumps(data)}, "*", 100)

    @classmethod
    def router_target_enable(
        cls,
        router_name: str,
        target_name: str,
        cmd_only: bool = False,
        tlm_only: bool = False,
        scope: str = OPENC3_SCOPE,
    ) -> None:
        """Enable a target on a router.

        Args:
            router_name: Router name.
            target_name: Target name.
            cmd_only: Only enable commands.
            tlm_only: Only enable telemetry.
            scope: Scope name.
        """
        data = {"target_name": target_name.upper(), "cmd_only": cmd_only, "tlm_only": tlm_only, "action": "enable"}
        Topic.write_topic(f"{{{scope}__CMD}}ROUTER__{router_name}", {"target_control": json.dumps(data)}, "*", 100)

    @classmethod
    def router_target_disable(
        cls,
        router_name: str,
        target_name: str,
        cmd_only: bool = False,
        tlm_only: bool = False,
        scope: str = OPENC3_SCOPE,
    ) -> None:
        """Disable a target on a router.

        Args:
            router_name: Router name.
            target_name: Target name.
            cmd_only: Only disable commands.
            tlm_only: Only disable telemetry.
            scope: Scope name.
        """
        data = {"target_name": target_name.upper(), "cmd_only": cmd_only, "tlm_only": tlm_only, "action": "disable"}
        Topic.write_topic(f"{{{scope}__CMD}}ROUTER__{router_name}", {"target_control": json.dumps(data)}, "*", 100)

    @classmethod
    def router_details(
        cls, router_name: str, scope: str = OPENC3_SCOPE, timeout: float | None = None
    ) -> dict[str, Any]:
        """Ask a router for its details and wait for the answer.

        Args:
            router_name: Router name.
            scope: Scope name.
            timeout: Seconds to wait for the ack, None for COMMAND_ACK_TIMEOUT_S.

        Returns:
            The router's details.

        Raises:
            RuntimeError: If the router fails to return details or doesn't
                answer before the timeout.
        """
        router_name = router_name.upper()

        if timeout is None:
            timeout = cls.COMMAND_ACK_TIMEOUT_S
        ack_topic = f"{{{scope}__ACKCMD}}ROUTER__{router_name}"
        Topic.update_topic_offsets([ack_topic])

        cmd_id = Topic.write_topic(f"{{{scope}__CMD}}ROUTER__{router_name}", {"router_details": "true"}, "*", 100)
        start_time = time.time()
        while (time.time() - start_time) < timeout:
            for _, _, msg_hash, _ in Topic.read_topics([ack_topic]):
                if msg_hash[b"id"] == cmd_id:
                    result = msg_hash[b"result"].decode()
                    try:
                        return json.loads(result, cls=JsonDecoder)
                    except json.JSONDecodeError:
                        # The microservice returns a plain error message rather than JSON if details raises
                        raise RuntimeError(f"router_details failed: {result}") from None
        raise RuntimeError(f"Timeout of {timeout}s waiting for cmd ack")
