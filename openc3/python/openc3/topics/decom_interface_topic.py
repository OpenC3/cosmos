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

from openc3.config.config_parser import ConfigParser
from openc3.environment import OPENC3_SCOPE
from openc3.topics.topic import Topic
from openc3.utilities.json import JsonDecoder, JsonEncoder


if TYPE_CHECKING:
    from openc3.api.api_types import ValueType


class DecomInterfaceTopic(Topic):
    @classmethod
    def build_cmd(
        cls,
        target_name: str,
        cmd_name: str,
        cmd_params: dict[str, Any],
        range_check: bool,
        raw: bool,
        timeout: float = 5,
        scope: str = OPENC3_SCOPE,
    ) -> dict[str, Any]:
        """Ask the target's decom microservice to build a command and wait for it.

        Args:
            target_name: Target name.
            cmd_name: Command name.
            cmd_params: Parameter names mapped to values.
            range_check: Whether to range check the parameters.
            raw: Whether the parameter values are raw.
            timeout: Seconds to wait for the ack.
            scope: Scope name.

        Returns:
            The built command's fields with the buffer under "buffer".

        Raises:
            RuntimeError: If the build fails or isn't acked before the timeout.
        """
        data = {}
        data["target_name"] = target_name.upper()
        data["cmd_name"] = cmd_name.upper()
        data["cmd_params"] = cmd_params
        data["range_check"] = range_check
        data["raw"] = raw
        # DecomMicroservice is listening to the DECOMINTERFACE topic and is responsible
        # for actually building the command. This was deliberate to allow this to work
        # with or without an interface.
        ack_topic = f"{{{scope}__ACKCMD}}TARGET__{target_name}"
        Topic.update_topic_offsets([ack_topic])
        decom_id = Topic.write_topic(
            f"{scope}__DECOMINTERFACE__{{{target_name}}}",
            {"build_cmd": json.dumps(data, cls=JsonEncoder)},
            "*",
            100,
        )
        start_time = time.time()
        while (time.time() - start_time) < timeout:
            for _topic, _msg_id, msg_hash, _redis in Topic.read_topics([ack_topic]):
                if msg_hash[b"id"] == decom_id:
                    if msg_hash[b"result"] == b"SUCCESS":
                        msg_hash = {k.decode(): v.decode() for (k, v) in msg_hash.items()}
                        msg_hash["buffer"] = json.loads(msg_hash["buffer"], cls=JsonDecoder)
                        return msg_hash
                    else:
                        raise RuntimeError(msg_hash[b"result"].decode())
        raise RuntimeError(f"Timeout of {timeout}s waiting for cmd ack. Does target '{target_name}' exist?")

    @classmethod
    def inject_tlm(
        cls,
        target_name: str,
        packet_name: str,
        item_hash: dict[str, Any] | None = None,
        type: "ValueType" = "CONVERTED",
        stored: bool = False,
        timeout: float = 5,
        scope: str = OPENC3_SCOPE,
        received_time: int | None = None,
    ) -> None:
        """Ask the target's decom microservice to inject a telemetry packet and wait for it.

        Args:
            target_name: Target name.
            packet_name: Packet name.
            item_hash: Item names mapped to the values to change.
            type: Value type of the item_hash values.
            stored: Whether to flag the packet as stored (historical) telemetry.
            timeout: Seconds to wait for the ack.
            scope: Scope name.
            received_time: Received time in nanoseconds since the Unix epoch, None for now.

        Raises:
            RuntimeError: If the inject fails or isn't acked before the timeout.
        """
        data = {}
        data["target_name"] = target_name.upper()
        data["packet_name"] = packet_name.upper()
        data["item_hash"] = item_hash
        data["type"] = type

        data["stored"] = stored
        if received_time is not None:
            data["received_time"] = received_time
        ack_topic = f"{{{scope}__ACKCMD}}TARGET__{target_name}"
        Topic.update_topic_offsets([ack_topic])
        decom_id = Topic.write_topic(
            f"{scope}__DECOMINTERFACE__{{{target_name}}}",
            {"inject_tlm": json.dumps(data)},
            "*",
            100,
        )
        start_time = time.time()
        while (time.time() - start_time) < timeout:
            for _topic, _msg_id, msg_hash, _redis in Topic.read_topics([ack_topic]):
                if msg_hash[b"id"] == decom_id:
                    if msg_hash[b"result"] == b"SUCCESS":
                        return
                    else:
                        raise RuntimeError(msg_hash[b"result"].decode())
        raise RuntimeError(f"Timeout of {timeout}s waiting for cmd ack. Does target '{target_name}' exist?")

    @classmethod
    def get_tlm_buffer(
        cls, target_name: str, packet_name: str, timeout: float = 5, scope: str = OPENC3_SCOPE
    ) -> dict[str, Any]:
        """Ask the target's decom microservice for a packet's most recent buffer.

        The decom microservice has the most recent packets including subpackets.

        Args:
            target_name: Target name.
            packet_name: Packet name.
            timeout: Seconds to wait for the ack.
            scope: Scope name.

        Returns:
            The packet's fields with the buffer under "buffer".

        Raises:
            RuntimeError: If the request fails or isn't acked before the timeout.
        """
        data = {}
        data["target_name"] = target_name.upper()
        data["packet_name"] = packet_name.upper()
        # DecomMicroservice is listening to the DECOMINTERFACE topic and has
        # the most recent decommed packets including subpackets
        ack_topic = f"{{{scope}__ACKCMD}}TARGET__{target_name}"
        Topic.update_topic_offsets([ack_topic])
        decom_id = Topic.write_topic(
            f"{scope}__DECOMINTERFACE__{{{target_name}}}",
            {"get_tlm_buffer": json.dumps(data, cls=JsonEncoder)},
            "*",
            100,
        )
        start_time = time.time()
        while (time.time() - start_time) < timeout:
            for _topic, _msg_id, msg_hash, _redis in Topic.read_topics([ack_topic]):
                if msg_hash[b"id"] == decom_id:
                    if msg_hash[b"result"] == b"SUCCESS":
                        msg_hash = {k.decode(): v.decode() for (k, v) in msg_hash.items()}
                        msg_hash["buffer"] = json.loads(msg_hash["buffer"], cls=JsonDecoder)
                        msg_hash["stored"] = ConfigParser.handle_true_false(msg_hash["stored"])
                        extra = msg_hash.get("extra")
                        if extra is not None:
                            msg_hash["extra"] = json.loads(extra)
                        return msg_hash
                    else:
                        raise RuntimeError(msg_hash[b"result"].decode())
        raise RuntimeError(f"Timeout of {timeout}s waiting for ack. Does target '{target_name}' exist?")
