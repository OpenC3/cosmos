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
from typing import TYPE_CHECKING, Any

from openc3.environment import OPENC3_SCOPE
from openc3.topics.topic import Topic
from openc3.utilities.json import JsonEncoder
from openc3.utilities.time import to_nsec_from_epoch


if TYPE_CHECKING:
    from openc3.packets.packet import Packet


class CommandDecomTopic(Topic):
    @classmethod
    def topics(cls, scope):
        Topic.topics("DECOMCMD", scope)

    @classmethod
    def write_packet(cls, packet: "Packet", scope: str) -> None:
        """Write a command packet's decommutated values to its DECOMCMD topic.

        The topic is written on the target's db_shard through EphemeralStoreQueued.

        Args:
            packet: The command packet.
            scope: Scope name.
        """
        topic = f"{scope}__DECOMCMD__{{{packet.target_name}}}__{packet.packet_name}"
        msg_hash = {
            "time": to_nsec_from_epoch(packet.packet_time),
            "received_time": to_nsec_from_epoch(packet.received_time),
            "target_name": packet.target_name,
            "packet_name": packet.packet_name,
            "stored": str(packet.stored).lower(),  # Match ruby behavior of "true"/"false"
            "received_count": packet.received_count,
        }
        # Read all RAW values at once - optimized by accessor
        json_hash = packet.read_items(packet.sorted_items)
        # Items with a write conversion have already been transformed by the time the
        # value lands in the buffer, so reading the buffer back does not recover what
        # the user actually commanded. Use the given values (as passed to build_cmd)
        # for those items. State items are the exception: the user can give either the
        # state name or the state value, so they always read from the buffer to log the
        # normalized state name. Raw commands bypass the write conversions entirely so
        # their given values are raw and must not be logged as converted.
        given_values = None if packet.raw else packet.given_values
        if given_values:
            given_values = {str(key).upper(): value for key, value in given_values.items()}
        # Read additional value types using given_raw to avoid re-reading from buffer
        for item in packet.sorted_items:
            given_raw = json_hash[item.name]
            if item.write_conversion or item.states:
                if item.write_conversion and not item.states and given_values and item.name in given_values:
                    json_hash[item.name + "__C"] = given_values[item.name]
                else:
                    json_hash[item.name + "__C"] = packet.read_item(item, "CONVERTED", packet.buffer, given_raw)
            if item.format_string:
                json_hash[item.name + "__F"] = packet.read_item(item, "FORMATTED", packet.buffer, given_raw)
        msg_hash["json_data"] = json.dumps(json_hash, cls=JsonEncoder)
        if packet.extra:
            msg_hash["extra"] = json.dumps(packet.extra, cls=JsonEncoder)
        Topic.write_topic(topic, msg_hash, minid=Topic.stream_safety_minid(), queued=True)

    @classmethod
    def get_cmd_item(
        cls,
        target_name: str,
        packet_name: str,
        param_name: Any,
        type: str = "FORMATTED",
        scope: str = OPENC3_SCOPE,
    ) -> Any:
        """Return a parameter's value from the most recently sent command.

        Args:
            target_name: Target name.
            packet_name: Command name.
            param_name: Parameter name, or RECEIVED_COUNT for the command's count.
            type: Value type to return: RAW, CONVERTED, FORMATTED or WITH_UNITS.
                Falls back to a lower type (FORMATTED to CONVERTED to RAW) if the
                parameter doesn't have it.
            scope: Scope name.

        Returns:
            The value, or None if the command hasn't been sent.

        Raises:
            KeyError: If the parameter isn't in the command.
        """
        msg_id, msg_hash = Topic.get_newest_message(f"{scope}__DECOMCMD__{{{target_name}}}__{packet_name}")
        if msg_id:
            if param_name == "RECEIVED_COUNT":
                return int(msg_hash[b"received_count"])
            else:
                cmd_item = json.loads(msg_hash[b"json_data"])
                value = cmd_item.get(f"{param_name}__F")
                if value is not None and (type == "WITH_UNITS" or type == "FORMATTED"):
                    return value

                value = cmd_item.get(f"{param_name}__C")
                if value is not None and (type == "WITH_UNITS" or type == "FORMATTED" or type == "CONVERTED"):
                    return value

                return cmd_item[param_name]
        return None
