# Copyright 2026 OpenC3, Inc.
# All Rights Reserved.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
# See LICENSE.md for more details.

# This file may also be used under the terms of a commercial license
# if purchased from OpenC3, Inc.

import json
import os
import queue
import sys
import threading
import time
import traceback
from datetime import datetime, timezone
from typing import TYPE_CHECKING, Any

from openc3.config.config_parser import ConfigParser
from openc3.microservices.decom_common import publish_ontology_packets
from openc3.microservices.interface_decom_common import (
    handle_build_cmd,
    handle_get_tlm_buffer,
    handle_inject_tlm_with_ack,
)
from openc3.microservices.interface_microservice import InterfaceMicroservice
from openc3.microservices.microservice import Microservice
from openc3.models.target_model import TargetModel
from openc3.packets.packet_item_limits import PacketItemLimits
from openc3.system.system import System
from openc3.top_level import kill_thread
from openc3.topics.limits_event_topic import LimitsEventTopic
from openc3.topics.telemetry_decom_topic import TelemetryDecomTopic
from openc3.topics.topic import Topic
from openc3.utilities.store_queued import EphemeralStoreQueued, StoreQueued
from openc3.utilities.thread_manager import ThreadManager
from openc3.utilities.time import from_nsec_from_epoch, to_nsec_from_epoch


if TYPE_CHECKING:
    from openc3.packets.packet import Packet
    from openc3.packets.packet_item import PacketItem


class LimitsResponseThread:
    def __init__(self, microservice_name, queue, logger, metric, scope):
        self.microservice_name = microservice_name
        self.queue = queue
        self.logger = logger
        self.metric = metric
        self.scope = scope
        self.count = 0
        self.error_count = 0
        self.metric.set(name="limits_response_total", value=self.count, type="counter")
        self.metric.set(name="limits_response_error_total", value=self.error_count, type="counter")

    def start(self):
        self.thread = threading.Thread(target=self.run, daemon=True)
        self.thread.start()
        ThreadManager.instance().register(self.thread, stop_object=self)
        return self.thread

    def stop(self):
        if self.thread:
            kill_thread(self, self.thread)
            self.thread = None

    def graceful_kill(self):
        self.queue.put([None, None, None])

    def run(self):
        try:
            while True:
                packet, item, old_limits_state = self.queue.get()
                if packet is None:
                    break

                try:
                    item.limits.response.call(packet, item, old_limits_state)
                except Exception:
                    self.error_count += 1
                    self.metric.set(
                        name="limits_response_error_total",
                        value=self.error_count,
                        type="counter",
                    )
                    self.logger.error(
                        f"{packet.target_name} {packet.packet_name} {item.name} Limits Response Exception!"
                    )
                    self.logger.error(f"Called with old_state = {old_limits_state}, new_state = {item.limits.state}")
                    self.logger.error(f"Limits Response error:\n{traceback.format_exc()}")

                self.count += 1
                self.metric.set(name="limits_response_total", value=self.count, type="counter")
        except Exception as error:
            self.logger.error(f"{self.microservice_name}: Limits Response thread died: {traceback.format_exc()}")
            raise error


class DecomMicroservice(Microservice):
    LIMITS_STATE_INDEX = {
        "RED_LOW": 0,
        "YELLOW_LOW": 1,
        "YELLOW_HIGH": 2,
        "RED_HIGH": 3,
        "GREEN_LOW": 4,
        "GREEN_HIGH": 5,
    }
    # Queue the decom stream and CVT writes and flush them every update interval (seconds)
    DEFAULT_UPDATE_INTERVAL = 0.1

    # Decom never uses descriptions so don't keep them in memory
    def load_descriptions(self):
        return False

    # Queue the decom stream and CVT writes like interfaces queue the raw stream writes.
    # The UPDATE_INTERVAL option (TargetModel DECOM_UPDATE_INTERVAL) sets how often the
    # queue is flushed in one pipelined batch. 0 (or less) writes directly to Redis.
    def setup_queued_writes(self):
        update_interval = DecomMicroservice.DEFAULT_UPDATE_INTERVAL
        for option in (self.config or {}).get("options") or []:
            if str(option[0]).upper() == "UPDATE_INTERVAL":
                update_interval = float(option[1])
        self.queued = update_interval > 0.0
        if self.queued:
            # Apply to every db_shard since writes are routed to the shard of each target.
            # Decoms in a microservice group share the process's queues, so the fastest wins.
            EphemeralStoreQueued.set_update_interval_all_shards(update_interval, fastest=True)
            StoreQueued.set_update_interval_all_shards(update_interval, fastest=True)

    def __init__(self, *args):
        super().__init__(*args)
        # Should only be one target, but there might be multiple decom microservices for a given target
        # First Decom microservice has no number in the name
        if "__DECOM__" in self.name:
            self.topics.append(f"{self.scope}__DECOMINTERFACE__{{{self.target_names[0]}}}")
        self.limits_event_topic = f"{self.scope}__openc3_limits_events"
        self.topics.append(self.limits_event_topic)
        Topic.update_topic_offsets(self.topics, db_shard=self.db_shard)
        self.setup_queued_writes()
        # Last limits event read, used to detect events trimmed before they were read.
        # Read from the stream rather than the thread's cached offsets. The run thread
        # starts reading at or after this point, so it can only cause an extra resync.
        self.limits_event_offset = Topic.get_last_offset(self.limits_event_topic, db_shard=self.db_shard)
        # Initialize before set_limits_change_callback - sync_system below can
        # fire the callback synchronously for any persisted-disabled items.
        self.limits_response_queue = queue.Queue()
        self.limits_response_thread = None
        self.resyncing_limits = False
        # Only for this microservice's targets. Other decom microservices in the same
        # process (a PYMULTIGROUP) share System and handle their own targets.
        target_names: list[str] = self.target_names or []
        for target_name in target_names:
            try:
                for packet in System.telemetry.packets(target_name).values():
                    packet.limits_change_callback = self.limits_change_callback
            except RuntimeError:
                pass  # Target has no telemetry
        # Likewise only apply limits events to this microservice's targets. Disabling
        # limits calls the target's limits change callback every time, so if every
        # decom in the process applied every event, each disable would be reported
        # (and its limits response run) once per decom. These are the live packet
        # dicts so dynamically added packets are included.
        self.limits_telemetry = {
            target_name: packets
            for target_name, packets in System.telemetry.all().items()
            if target_name in target_names
        }
        LimitsEventTopic.sync_system(scope=self.scope, telemetry=self.limits_telemetry)
        target_model = TargetModel.get_model(name=self.target_names[0], scope=self.scope)
        self.stored_limits_mode = target_model.stored_limits_mode if target_model else "PROCESS"
        self.error_count = 0
        self.metric.set(name="decom_total", value=self.count, type="counter")
        self.metric.set(name="decom_error_total", value=self.error_count, type="counter")

    def run(self):
        self.limits_response_thread = LimitsResponseThread(
            microservice_name=self.name,
            queue=self.limits_response_queue,
            logger=self.logger,
            metric=self.metric,
            scope=self.scope,
        )
        self.limits_response_thread.start()

        self.setup_microservice_topic()
        while True:
            if self.cancel_thread:
                break
            try:
                limits_events_checked = False
                for topic, msg_id, msg_hash, redis in Topic.read_topics(self.topics, db_shard=self.db_shard):
                    if self.cancel_thread:
                        break

                    if topic == self.microservice_topic:
                        self.microservice_cmd(topic, msg_id, msg_hash, redis)
                    elif topic == self.limits_event_topic:
                        # Any gap is before the first event in a read so only check once per read
                        if not limits_events_checked:
                            self.resync_if_limits_events_trimmed()
                            limits_events_checked = True
                        self.limits_event_offset = msg_id
                        event = json.loads(msg_hash[b"event"])
                        LimitsEventTopic.process_event(event, self.scope, telemetry=self.limits_telemetry)
                    elif "__DECOMINTERFACE__" in topic:
                        if msg_hash.get(b"inject_tlm"):
                            handle_inject_tlm_with_ack(msg_hash[b"inject_tlm"], msg_id, self.scope, self.logger)
                            continue
                        if msg_hash.get(b"build_cmd"):
                            handle_build_cmd(msg_hash[b"build_cmd"], msg_id, self.scope)
                            continue
                        if msg_hash.get(b"get_tlm_buffer"):
                            handle_get_tlm_buffer(msg_hash[b"get_tlm_buffer"], msg_id, self.scope)
                            continue
                    else:
                        self.decom_packet(topic, msg_id, msg_hash, redis)
                        self.metric.set(name="decom_total", value=self.count, type="counter")
                    self.count += 1
            except Exception as error:
                self.error_count += 1
                self.metric.set(name="decom_error_total", value=self.error_count, type="counter")
                self.error = error
                self.logger.error(f"Decom error:\n{traceback.format_exc()}")

        self.limits_response_thread.stop()
        self.limits_response_thread = None

    # Limits events are only read between batches of packets, so a decom microservice
    # working through a backlog can fall far enough behind that a flood of LIMITS_CHANGE
    # events trims control events (enable, settings, etc) before it reads them.
    # Recover by reloading all limits state from the store, which is always current.
    def resync_if_limits_events_trimmed(self):
        if LimitsEventTopic.events_trimmed(self.limits_event_offset, self.scope, db_shard=self.db_shard):
            self.logger.warn(f"{self.name}: Limits events were trimmed before they could be read, resyncing limits")
            # Don't publish the limits changes the resync makes. Otherwise a large
            # resync can trim the stream again and cause another resync.
            self.resyncing_limits = True
            try:
                LimitsEventTopic.resync_system(self.scope, telemetry=self.limits_telemetry)
            finally:
                self.resyncing_limits = False

    def decom_packet(self, topic, msg_id, msg_hash, _redis):
        # OpenC3.in_span("decom_packet") do
        self.update_topic_lag(
            topic,
            msg_id,
            metric_name="decom_topic_delta_seconds",
            help="Delta time between data written to stream and decom start",
        )

        start = time.time()

        #######################################
        # Build packet object from topic data
        #######################################
        target_name = msg_hash[b"target_name"].decode()
        packet_name = msg_hash[b"packet_name"].decode()
        packet = System.telemetry.packet(target_name, packet_name)
        packet.stored = ConfigParser.handle_true_false(msg_hash[b"stored"].decode())
        # Note: Packet time will be recalculated as part of decom so not setting
        packet.received_time = from_nsec_from_epoch(int(msg_hash[b"received_time"].decode()))
        packet.received_count = int(msg_hash[b"received_count"].decode())
        extra = msg_hash.get(b"extra")
        if extra is not None:
            packet.extra = json.loads(extra)
        packet.buffer = msg_hash[b"buffer"]

        ################################################################################
        # Break packet into subpackets (if necessary)
        # Subpackets are typically channelized data
        ################################################################################
        packet_and_subpackets = packet.subpacketize()

        for packet_or_subpacket in packet_and_subpackets:
            if packet_or_subpacket.subpacket:
                packet_or_subpacket = self.handle_subpacket(packet, packet_or_subpacket)

            #####################################################################################
            # Run Processors
            # This must be before the full decom so that processor derived values are available
            #####################################################################################
            try:
                packet_or_subpacket.process()  # Run processors
            except Exception as error:
                self.error_count += 1
                self.metric.set(name="decom_error_total", value=self.error_count, type="counter")
                self.error = error
                self.logger.error(f"Processor error:\n{traceback.format_exc()}")

            #############################################################################
            # Process all the limits and call the limits_change_callback (as necessary)
            # This must be before the full decom so that limits states are available
            #############################################################################
            disable_stored_limits = packet_or_subpacket.stored and self.stored_limits_mode == "DISABLE"
            if not disable_stored_limits:
                packet_or_subpacket.check_limits(System.limits_set())

            # This is what actually decommutates the packet and updates the CVT
            TelemetryDecomTopic.write_packet(
                packet_or_subpacket,
                include_limits_states=not disable_stored_limits,
                scope=self.scope,
                queued=self.queued,
            )
            publish_ontology_packets(
                packet_or_subpacket,
                scope=self.scope,
                target_names=self.target_names or [],
                logger=self.logger,
                name=self.name,
                include_limits_states=not disable_stored_limits,
                queued=self.queued,
                error_callback=self._ontology_error,
            )
        diff = time.time() - start  # seconds as a float
        self.metric.set(name="decom_duration_seconds", value=diff, type="gauge", unit="seconds")

    def _ontology_error(self, error: Exception) -> None:
        """Count an ontology packet which couldn't be mapped.

        Args:
            error: The exception raised.
        """
        self.error_count += 1
        self.metric.set(name="decom_error_total", value=self.error_count, type="counter")
        self.error = error

    def handle_subpacket(self, packet, subpacket):
        # Subpacket received time always = packet.received_time
        # Use packet_time appropriately if another timestamp is needed
        subpacket.received_time = packet.received_time
        subpacket.stored = packet.stored
        subpacket.extra = packet.extra

        if subpacket.stored:
            # Stored telemetry does not update the current value table
            identified_subpacket = System.telemetry.identify_and_define_packet(
                subpacket, self.target_names, subpackets=True
            )
        else:
            # Identify and update subpacket
            if subpacket.identified():
                try:
                    # Preidentifed subpacket - place it into the current value table
                    identified_subpacket = System.telemetry.update(
                        subpacket.target_name, subpacket.packet_name, subpacket.buffer
                    )
                except Exception:
                    # Subpacket identified but we don't know about it
                    # Clear packet_name and target_name and try to identify
                    self.logger.warn(
                        f"{self.name}: Received unknown identified subpacket: {subpacket.target_name} {subpacket.packet_name}"
                    )
                    subpacket.target_name = None
                    subpacket.packet_name = None
                    identified_subpacket = System.telemetry.identify_and_set_buffer(
                        subpacket.buffer, self.target_names, subpackets=True
                    )
            else:
                # Subpacket needs to be identified
                identified_subpacket = System.telemetry.identify_and_set_buffer(
                    subpacket.buffer, self.target_names, subpackets=True
                )

        if identified_subpacket:
            identified_subpacket.received_time = subpacket.received_time
            identified_subpacket.stored = subpacket.stored
            identified_subpacket.extra = subpacket.extra
            subpacket = identified_subpacket
        else:
            unknown_subpacket = System.telemetry.update("UNKNOWN", "UNKNOWN", subpacket.buffer)
            unknown_subpacket.received_time = subpacket.received_time
            unknown_subpacket.stored = subpacket.stored
            unknown_subpacket.extra = subpacket.extra
            subpacket = unknown_subpacket
            num_bytes_to_print = min(InterfaceMicroservice.UNKNOWN_BYTES_TO_PRINT, len(subpacket.buffer))
            data = subpacket.buffer_no_copy()[0:(num_bytes_to_print)]
            prefix = "".join([format(x, "02x") for x in data])
            self.logger.warn(
                f"{self.name} {subpacket.target_name} packet length: {len(subpacket.buffer)} starting with: {prefix}"
            )

        TargetModel.sync_tlm_packet_counts(subpacket, self.target_names, scope=self.scope)
        return subpacket

    def limits_change_callback(
        self, packet: "Packet", item: "PacketItem", old_limits_state: str | None, value: Any, log_change: bool
    ) -> None:
        """Log and publish a limits state change of an item in any packet.

        Args:
            packet: Packet which has had an item change limits state
            item: The item which has changed limits state (its new state is
                item.limits.state, which is None when the state was cleared)
            old_limits_state: The previous state of the item, e.g. "RED_HIGH", or
                None if it had none. See PacketItemLimits.state.
            value: The current value of the item, None when the state was cleared
            log_change: Whether to log this limits change event
        """
        if self.cancel_thread:
            return
        if packet.packet_time is not None:
            packet_time = packet.packet_time
        else:
            packet_time = datetime.now(timezone.utc)
        custom = item.limits.custom_for(System.limits_set())
        if item.limits.state is None and item.limits.enabled and custom is not None:
            # Custom limits returned no limits state (or failed)
            message = f"{packet.target_name} {packet.packet_name} {item.name} has no {PacketItemLimits.custom_name(custom)} limits state"
        elif item.limits.state is None and item.limits.enabled and (item.limits.values or item.limits.custom):
            # Items don't have to define DEFAULT so an enabled item can have no
            # limits in the current limits set, which clears its state
            message = f"{packet.target_name} {packet.packet_name} {item.name} has no {System.limits_set()} limits"
        elif item.limits.state is None and item.limits.enabled and item.states and value is None:
            # Changing the limits set cleared an item with STATE whose current state
            # has no color in the new limits set (or DEFAULT)
            message = f"{packet.target_name} {packet.packet_name} {item.name} has no {System.limits_set()} color for its state"
        elif value is not None:
            message = f"{packet.target_name} {packet.packet_name} {item.name} = {value} is {item.limits.state}"
            values = None
            if item.limits.values and custom is None:
                values = item.limits.values.get(System.limits_set()) or item.limits.values.get("DEFAULT")
            if custom is not None:
                message += f" ({PacketItemLimits.custom_name(custom)})"
            elif values:
                # Check if the state is RED_LOW, YELLOW_LOW, YELLOW_HIGH, RED_HIGH, GREEN_LOW, GREEN_HIGH
                if DecomMicroservice.LIMITS_STATE_INDEX.get(item.limits.state, None) is not None:
                    # Directly index into the values and return the value
                    message += f" ({values[DecomMicroservice.LIMITS_STATE_INDEX[item.limits.state]]})"
                elif item.limits.state == "GREEN":
                    # If we're green we display the green range (YELLOW_LOW - YELLOW_HIGH)
                    # falling back to red when yellow is undefined and infinity when both are
                    low = next((value for value in (values[1], values[0]) if value is not None), "-Infinity")
                    high = next((value for value in (values[2], values[3]) if value is not None), "Infinity")
                    message += f" ({low} to {high})"
                elif item.limits.state == "BLUE":
                    # If we're blue we display the blue range (GREEN_LOW - GREEN_HIGH)
                    message += f" ({values[4]} to {values[5]})"
            elif item.limits.change_type:
                message += f" ({item.limits.change_type})"
        else:
            message = f"{packet.target_name} {packet.packet_name} {item.name} is disabled"

        # Include the packet_time in the log json but not the log message
        # Can't use isoformat because it appends "+00:00" instead of "Z"
        time = {"packet_time": packet_time.strftime("%Y-%m-%dT%H:%M:%S.%fZ")}
        if log_change:
            match item.limits.state:
                case "BLUE" | "GREEN" | "GREEN_LOW" | "GREEN_HIGH":
                    # Only print INFO messages if we're changing ... not on initialization
                    if old_limits_state:
                        self.logger.info(message, other=time)
                case "YELLOW" | "YELLOW_LOW" | "YELLOW_HIGH":
                    self.logger.warn(message, other=time, type=self.logger.NOTIFICATION)
                case "RED" | "RED_LOW" | "RED_HIGH":
                    self.logger.error(message, other=time, type=self.logger.ALERT)

        # The openc3_limits_events topic can be listened to for all limits events, it is a continuous stream
        event = {
            "type": "LIMITS_CHANGE",
            "target_name": packet.target_name,
            "packet_name": packet.packet_name,
            "item_name": item.name,
            # No state (initial check or disabled) is "" to match Ruby's nil.to_s, not "None"
            "old_limits_state": old_limits_state or "",
            "new_limits_state": item.limits.state or "",
            "time_nsec": to_nsec_from_epoch(packet_time),
            "message": str(message),
        }
        suppress_stored = packet.stored and self.stored_limits_mode != "PROCESS"
        if suppress_stored:
            event["suppress_stored"] = True
        LimitsEventTopic.write(event, scope=self.scope, publish=not self.resyncing_limits)

        if item.limits.response is not None and not suppress_stored:
            copied_packet = packet.deep_copy()
            copied_item = packet.items[item.name]
            self.limits_response_queue.put([copied_packet, copied_item, old_limits_state])


if os.path.basename(__file__) == os.path.basename(sys.argv[0]):
    DecomMicroservice.class_run()
    ThreadManager.instance().shutdown()
    ThreadManager.instance().join()
