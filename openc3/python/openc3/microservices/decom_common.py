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

from collections.abc import Callable
from typing import TYPE_CHECKING

from openc3.models.target_model import TargetModel
from openc3.system.system import System
from openc3.topics.telemetry_decom_topic import TelemetryDecomTopic
from openc3.utilities.logger import Logger


if TYPE_CHECKING:
    from openc3.packets.ontology_mapping import OntologyMapping
    from openc3.packets.packet import Packet


def publish_ontology_packets(
    source: "Packet",
    scope: str,
    target_names: list[str],
    logger: Logger,
    name: str,
    include_limits_states: bool,
    queued: bool,
    error_callback: Callable[[Exception], None] | None = None,
) -> int:
    """Publish the ontology packets a native packet is mapped to.

    Their limits aren't checked because their items show the limits state of the native items.

    Args:
        source: Native packet which was just published.
        scope: Scope name.
        target_names: Targets of the microservice.
        logger: Destination for errors.
        name: Name of the microservice, used in errors.
        include_limits_states: Whether to include the items' limits states.
        queued: Queue the writes to be flushed in a pipelined batch.
        error_callback: Called with the exception if an ontology packet can't be mapped.

    Returns:
        Number of ontology packets published.
    """
    published = 0
    for mapping in System.telemetry.ontology_mappings(source.target_name, source.packet_name):
        with mapping.values.lock:
            packet = _apply_mapping(mapping, source, logger, name, error_callback)
            if packet is None:
                continue
            TargetModel.sync_tlm_packet_counts(packet, target_names, scope=scope)
            try:
                TelemetryDecomTopic.write_packet(
                    packet, include_limits_states=include_limits_states, scope=scope, queued=queued
                )
            finally:
                packet.missing_items = None
            published += 1
    return published


def _apply_mapping(
    mapping: "OntologyMapping",
    source: "Packet",
    logger: Logger,
    name: str,
    error_callback: Callable[[Exception], None] | None,
) -> "Packet | None":
    """Fill in an ontology packet.

    Args:
        mapping: Mapping from the native packet.
        source: Native packet.
        logger: Destination for errors.
        name: Name of the microservice, used in errors.
        error_callback: Called with the exception if the packet can't be mapped.

    Returns:
        The ontology packet, or None if there was an error.
    """
    try:
        packet = mapping.apply(source)
    except Exception as error:
        if error_callback:
            error_callback(error)
        # A bad conversion fails on every packet, so only log when the error changes
        if str(error) != mapping.last_error:
            logger.error(
                f"{name}: Could not map {source.target_name} {source.packet_name} to {mapping.packet.packet_name}: {error}"
            )
        mapping.last_error = str(error)
        return None
    mapping.last_error = None
    return packet
