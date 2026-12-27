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
from typing import TYPE_CHECKING, Any

from openc3.top_level import CriticalCmdError, HazardousError
from openc3.topics.topic import Topic
from openc3.utilities.json import JsonEncoder
from openc3.utilities.time import to_nsec_from_epoch


if TYPE_CHECKING:
    from openc3.packets.packet import Packet


class CommandTopic(Topic):
    COMMAND_ACK_TIMEOUT_S = 30

    @classmethod
    def write_packet(cls, packet: "Packet", scope: str) -> None:
        """Write a command packet's buffer to its COMMAND topic.

        The topic is written on the target's db_shard through EphemeralStoreQueued.

        Args:
            packet: The command packet.
            scope: Scope name.
        """
        topic = f"{scope}__COMMAND__{{{packet.target_name}}}__{packet.packet_name}"
        msg_hash = {
            "time": to_nsec_from_epoch(packet.packet_time),
            "received_time": to_nsec_from_epoch(packet.received_time),
            "target_name": packet.target_name,
            "packet_name": packet.packet_name,
            "received_count": packet.received_count,
            "stored": str(packet.stored).lower(),  # Match ruby behavior of "true"/"false"
            "buffer": bytes(packet.buffer_no_copy()),
        }
        if packet.extra:
            msg_hash["extra"] = json.dumps(packet.extra, cls=JsonEncoder)
        minid = Topic.log_stream_safety_minid(packet.target_name, "CMD", scope)
        Topic.write_topic(topic, msg_hash, minid=minid, queued=True)

    @classmethod
    def send_command(
        cls,
        command: dict[str, Any],
        timeout: float | None,
        scope: str,
        obfuscated_items: list[str] | None = None,
    ) -> dict[str, Any]:
        """Send a command to a target.

        Args:
            command: Command hash structure to be written to a topic
            timeout: Timeout in seconds. Set to 0 or negative for fire-and-forget mode (no ACK waiting).
                None uses COMMAND_ACK_TIMEOUT_S.
            scope: COSMOS scope
            obfuscated_items: List of obfuscated items

        Returns:
            The command hash.

        Raises:
            HazardousError: If the command is hazardous.
            CriticalCmdError: If the command is critical and needs approval.
            RuntimeError: If the command fails or isn't acked before the timeout.
        """
        if obfuscated_items is None:
            obfuscated_items = []
        if timeout is None:
            timeout = cls.COMMAND_ACK_TIMEOUT_S
        # Save the existing cmd_params Hash and JSON generate before writing to the topic
        cmd_params = command["cmd_params"]
        command["cmd_params"] = json.dumps(command["cmd_params"], cls=JsonEncoder)
        extra = command.get("extra")
        if extra is not None:
            command["extra"] = json.dumps(extra, cls=JsonEncoder)

        # Fire-and-forget mode: skip ACK waiting when timeout <= 0
        if timeout <= 0:
            Topic.write_topic(
                f"{{{scope}__CMD}}TARGET__{command['target_name']}",
                command,
                "*",
                100,
            )
            command["cmd_params"] = cmd_params  # Restore the original cmd_params dict
            if extra is not None:
                command["extra"] = extra
            return command

        ack_topic = f"{{{scope}__ACKCMD}}TARGET__{command['target_name']}"
        Topic.update_topic_offsets([ack_topic])
        cmd_id = Topic.write_topic(
            f"{{{scope}__CMD}}TARGET__{command['target_name']}",
            command,
            "*",
            100,
        )
        command["cmd_params"] = cmd_params  # Restore the original cmd_params dict
        if extra is not None:
            command["extra"] = extra
        start_time = time.time()
        while (time.time() - start_time) < timeout:
            for _, _, msg_hash, _ in Topic.read_topics([ack_topic]):
                if msg_hash[b"id"] == cmd_id:
                    result = msg_hash[b"result"].decode()
                    if result == "SUCCESS":
                        return command
                    # Check for HazardousError which is a special case
                    elif "HazardousError" in result:
                        cls.raise_hazardous_error(msg_hash, command)
                    elif "CriticalCmdError" in result:
                        cls.raise_critical_cmd_error(msg_hash, command)
                    else:
                        raise RuntimeError(result)
        raise RuntimeError(f"Timeout of {timeout}s waiting for cmd ack")

    ###########################################################################
    # PRIVATE implementation details
    ###########################################################################

    @classmethod
    def raise_hazardous_error(cls, msg_hash, command):
        _, description, formatted = msg_hash[b"result"].decode().split("\n")
        # Create and populate a new HazardousError and raise it up
        # The _cmd method in script/commands.rb rescues this and calls prompt_for_hazardous
        error = HazardousError()
        error.target_name = command["target_name"]
        error.cmd_name = command["cmd_name"]
        error.cmd_params = command["cmd_params"]
        error.hazardous_description = description
        error.formatted = formatted

        # No Logger.info because the error is already logged by the Logger.info "Ack Received ...
        raise error

    @classmethod
    def raise_critical_cmd_error(cls, msg_hash, command):
        _, uuid, *cmd_strings = msg_hash[b"result"].decode().split("\n")
        # An ontology command also gives the command it will be sent as
        if cmd_strings:
            command["cmd_string"] = cmd_strings[0]
        # Create and populate a new CriticalCmdError and raise it up
        # The _cmd method in script/commands.rb rescues this and calls prompt_for_critical_cmd
        error = CriticalCmdError()
        error.uuid = uuid
        error.command = command
        # No Logger.info because the error is already logged by the Logger.info "Ack Received ...
        raise error
