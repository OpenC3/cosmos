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

from openc3.models.cvt_model import CvtModel
from openc3.topics.topic import Topic
from openc3.utilities.json import JsonEncoder
from openc3.utilities.time import to_nsec_from_epoch


if TYPE_CHECKING:
    from openc3.packets.packet import Packet


class TelemetryDecomTopic(Topic):
    @classmethod
    def write_packet(
        cls,
        packet: "Packet",
        id: str | None = None,
        include_limits_states: bool = True,
        scope: str | None = None,
        queued: bool = False,
    ) -> None:
        """Write a packet's decommutated values to its DECOM topic and, unless stored, the CVT.

        Args:
            packet: The telemetry packet.
            id: Message id (e.g. the raw packet's id), None to generate one.
            include_limits_states: Whether to include the items' limits states.
            scope: Scope name.
            queued: Queue the stream and CVT writes to be flushed in a pipelined batch
                (EphemeralStoreQueued / StoreQueued) rather than writing them directly.
        """
        # OpenC3.in_span("write_packet") do
        # Need to build a JSON hash of the decommutated data
        # Support "downward typing"
        # everything base name is RAW (including DERIVED)
        # Request for FORMATTED, etc will look down until it finds something
        # If nothing - item does not exist - nil
        # __ as separators ITEM1, ITEM1__C, ITEM1__F

        json_hash = CvtModel.build_json_from_packet(packet, include_limits_states=include_limits_states)
        # Serialize JSON once and reuse for both topic write and CVT set
        json_data = json.dumps(json_hash, cls=JsonEncoder)
        # Write to stream
        msg_hash = {
            "time": to_nsec_from_epoch(packet.packet_time),
            "received_time": to_nsec_from_epoch(packet.received_time),
            "stored": str(packet.stored).lower(),  # Match ruby behavior of "true"/"false"
            "target_name": packet.target_name,
            "packet_name": packet.packet_name,
            "received_count": packet.received_count,
            "json_data": json_data,
        }
        if packet.extra:
            msg_hash["extra"] = json.dumps(packet.extra, cls=JsonEncoder)
        topic = f"{scope}__DECOM__{{{packet.target_name}}}__{packet.packet_name}"
        minid = Topic.stream_safety_minid(id)
        Topic.write_topic(topic, msg_hash, id, minid=minid, queued=queued)

        if not packet.stored:
            # Also update the current value table with the latest decommutated data
            # Pass pre-serialized JSON to avoid serializing twice
            CvtModel.set_json(
                json_data,
                json_hash,
                packet.target_name,
                packet.packet_name,
                queued=queued,
                scope=scope,
            )
