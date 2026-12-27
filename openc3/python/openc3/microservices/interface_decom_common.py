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

import json
from datetime import UTC, datetime

from openc3.models.target_model import TargetModel
from openc3.system.system import System
from openc3.topics.telemetry_topic import TelemetryTopic
from openc3.topics.topic import Topic
from openc3.utilities.json import JsonDecoder, JsonEncoder
from openc3.utilities.logger import Logger
from openc3.utilities.time import from_nsec_from_epoch, to_nsec_from_epoch


def _variable_length_item_names(packet, item_names):
    """Names of the length items owned by the variable sized items in item_names"""
    length_item_names = set()
    for name in item_names:
        item = packet.items.get(str(name).upper())
        if item is not None and item.variable_bit_size:
            length_item_names.add(item.variable_bit_size["length_item_name"].upper())
    return length_item_names


def handle_inject_tlm(inject_tlm_json, scope):
    inject_tlm_hash = json.loads(inject_tlm_json, cls=JsonDecoder)
    target_name = inject_tlm_hash["target_name"]
    packet_name = inject_tlm_hash["packet_name"]
    item_hash = inject_tlm_hash["item_hash"]
    data_type = str(inject_tlm_hash["type"])
    packet = System.telemetry.packet(target_name, packet_name)
    if item_hash:
        length_item_names = _variable_length_item_names(packet, item_hash.keys())
        for name, value in item_hash.items():
            # Writing the variable sized item sets its length item, and writing the
            # length item first would make the item's current size disagree with the buffer
            if str(name).upper() in length_item_names:
                continue
            packet.write(str(name), value, data_type)
    stored = inject_tlm_hash.get("stored", False)
    packet.stored = str(stored).lower() == "true"
    received_time = inject_tlm_hash.get("received_time")
    packet.received_time = from_nsec_from_epoch(received_time) if received_time is not None else datetime.now(UTC)
    packet.received_count = TargetModel.increment_telemetry_count(
        packet.target_name, packet.packet_name, 1, scope=scope
    )
    TelemetryTopic.write_packet(packet, scope)


def handle_inject_tlm_with_ack(
    inject_tlm_json: str | bytes, msg_id: str, scope: str, logger: Logger | None = None
) -> None:
    """Inject a telemetry packet and ack the request on the target's ACKCMD topic.

    The ack topic routes to the target's db_shard where DecomInterfaceTopic.inject_tlm
    waits for it. Errors are returned in the ack rather than raised.

    Args:
        inject_tlm_json: JSON of the inject_tlm request.
        msg_id: Id of the request message, returned in the ack.
        scope: Scope name.
        logger: Logger for inject errors, None to not log them.
    """
    inject_tlm_hash = json.loads(inject_tlm_json, cls=JsonDecoder)
    target_name = inject_tlm_hash["target_name"]
    # The ack topic routes to the target's db_shard where DecomInterfaceTopic.inject_tlm waits for it
    ack_topic = f"{{{scope}__ACKCMD}}TARGET__{target_name}"
    try:
        handle_inject_tlm(inject_tlm_json, scope)
        msg_hash = {"id": msg_id, "result": "SUCCESS"}
    except Exception as error:
        if logger:
            logger.error(f"inject_tlm error due to {error}")
        msg_hash = {"id": msg_id, "result": str(error)}
    Topic.write_topic(ack_topic, msg_hash)


def handle_build_cmd(build_cmd_json: str | bytes, msg_id: str, scope: str) -> None:
    """Build a command and ack the request with it on the target's ACKCMD topic.

    The ack topic routes to the target's db_shard where DecomInterfaceTopic.build_cmd
    waits for it. Errors are returned in the ack rather than raised.

    Args:
        build_cmd_json: JSON of the build_cmd request.
        msg_id: Id of the request message, returned in the ack.
        scope: Scope name.
    """
    build_cmd_hash = json.loads(build_cmd_json, cls=JsonDecoder)
    target_name = build_cmd_hash["target_name"]
    cmd_name = build_cmd_hash["cmd_name"]
    cmd_params = build_cmd_hash["cmd_params"]
    range_check = build_cmd_hash["range_check"]
    raw = build_cmd_hash["raw"]
    ack_topic = f"{{{scope}__ACKCMD}}TARGET__{target_name}"
    try:
        command = System.commands.build_cmd(target_name, cmd_name, cmd_params, range_check, raw)
        command = System.commands.native_cmd(command, range_check)
        msg_hash = {
            "id": msg_id,
            "result": "SUCCESS",
            "time": to_nsec_from_epoch(command.packet_time),
            "received_time": to_nsec_from_epoch(command.received_time),
            "target_name": command.target_name,
            "packet_name": command.packet_name,
            "received_count": command.received_count,
            "buffer": json.dumps(command.buffer_no_copy(), cls=JsonEncoder),
        }
    # If there is an error due to parameter out of range, etc, we rescue it so we can
    # write the ACKCMD}TARGET topic and allow the TelemetryDecomTopic.build_cmd to return
    except Exception as error:
        # Return only the error message (not full traceback) to match Ruby behavior
        msg_hash = {"id": msg_id, "result": str(error)}
    Topic.write_topic(ack_topic, msg_hash)


def handle_get_tlm_buffer(get_tlm_buffer_json: str | bytes, msg_id: str, scope: str) -> None:
    """Ack the request with a packet's current buffer on the target's ACKCMD topic.

    The ack topic routes to the target's db_shard where DecomInterfaceTopic.get_tlm_buffer
    waits for it. Errors are returned in the ack rather than raised.

    Args:
        get_tlm_buffer_json: JSON of the get_tlm_buffer request.
        msg_id: Id of the request message, returned in the ack.
        scope: Scope name.
    """
    get_tlm_buffer_hash = json.loads(get_tlm_buffer_json, cls=JsonDecoder)
    target_name = get_tlm_buffer_hash["target_name"]
    packet_name = get_tlm_buffer_hash["packet_name"]
    ack_topic = f"{{{scope}__ACKCMD}}TARGET__{target_name}"
    try:
        packet = System.telemetry.packet(target_name, packet_name)
        msg_hash = {
            "id": msg_id,
            "result": "SUCCESS",
            "time": to_nsec_from_epoch(packet.packet_time),
            "received_time": to_nsec_from_epoch(packet.received_time),
            "target_name": packet.target_name,
            "packet_name": packet.packet_name,
            "received_count": packet.received_count,
            "stored": str(packet.stored).lower(),  # Match ruby behavior of "true"/"false"
            "buffer": json.dumps(packet.buffer_no_copy(), cls=JsonEncoder),
        }
        if packet.extra:
            msg_hash["extra"] = json.dumps(packet.extra)
    # If there is an error due to parameter out of range, etc, we rescue it so we can
    # write the ACKCMD}TARGET topic and allow the source to return
    except Exception as error:
        # Return only the error message (not full traceback) to match Ruby behavior
        msg_hash = {"id": msg_id, "result": str(error)}
    Topic.write_topic(ack_topic, msg_hash)
