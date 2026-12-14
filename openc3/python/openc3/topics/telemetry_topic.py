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
from typing import TYPE_CHECKING

from openc3.topics.topic import Topic
from openc3.utilities.time import to_nsec_from_epoch


if TYPE_CHECKING:
    from openc3.packets.packet import Packet


class TelemetryTopic(Topic):
    @classmethod
    def write_packet(cls, packet: "Packet", scope: str, queued: bool = False) -> None:
        """Write a telemetry packet's buffer to its TELEMETRY topic on the target's db_shard.

        Args:
            packet: The telemetry packet.
            scope: Scope name.
            queued: Write through EphemeralStoreQueued (batched writes) rather than immediately.
        """
        msg_hash = {
            "time": to_nsec_from_epoch(packet.packet_time),
            "received_time": to_nsec_from_epoch(packet.received_time),
            "stored": str(packet.stored).lower(),
            "target_name": packet.target_name,
            "packet_name": packet.packet_name,
            "received_count": packet.received_count,
            "buffer": bytes(packet.buffer_no_copy()),
        }
        if packet.extra:
            msg_hash["extra"] = json.dumps(packet.extra)
        minid = Topic.log_stream_safety_minid(packet.target_name, "TLM", scope)
        Topic.write_topic(
            f"{scope}__TELEMETRY__{{{packet.target_name}}}__{packet.packet_name}",
            msg_hash,
            minid=minid,
            queued=queued,
        )
