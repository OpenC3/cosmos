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

import contextlib
import errno
import json
import os
import sys
import threading
import time
import traceback
import uuid
from datetime import UTC, datetime
from typing import Any

from openc3.config.config_parser import ConfigParser
from openc3.environment import OPENC3_SCOPE
from openc3.interfaces.interface import Interface, WriteRejectError
from openc3.microservices.interface_decom_common import handle_inject_tlm
from openc3.microservices.microservice import Microservice
from openc3.models.cvt_model import CvtModel
from openc3.models.interface_model import InterfaceModel
from openc3.models.interface_status_model import InterfaceStatusModel
from openc3.models.router_model import RouterModel
from openc3.models.router_status_model import RouterStatusModel
from openc3.models.scope_model import ScopeModel
from openc3.models.target_model import TargetModel
from openc3.packets.packet import Packet
from openc3.packets.structure import VariableBitSizeError
from openc3.system.system import System
from openc3.top_level import kill_thread
from openc3.topics.command_decom_topic import CommandDecomTopic
from openc3.topics.command_topic import CommandTopic
from openc3.topics.interface_topic import InterfaceTopic
from openc3.topics.router_topic import RouterTopic
from openc3.topics.telemetry_topic import TelemetryTopic
from openc3.utilities.json import JsonDecoder, JsonEncoder
from openc3.utilities.logger import Logger
from openc3.utilities.sleeper import Sleeper
from openc3.utilities.store_queued import EphemeralStoreQueued, StoreQueued
from openc3.utilities.thread_manager import ThreadManager
from openc3.utilities.time import from_nsec_from_epoch
from openc3.utilities.topic_lag_monitor import TopicLagMonitor


with contextlib.suppress(ModuleNotFoundError):
    # Should never actually be used in COSMOS Core
    from openc3enterprise.models.critical_cmd_model import CriticalCmdModel  # ty: ignore[unresolved-import]


class InterfaceCmdHandlerThread:
    # What an ontology command's record shares with the one of the native command it was sent as.
    # The rest belongs to one of them, such as the keys an accessor adds.
    SHARED_EXTRA_KEYS = (
        "metadata",
        "username",
        "interface_name",
        "queue_username",
        "approver",
        "cmd_success",
        "cmd_reason",
    )

    def __init__(
        self,
        interface: Interface,
        tlm,
        logger: Logger | None = None,
        metric=None,
        db_shard=0,
        scope: str = OPENC3_SCOPE,
        lag_monitor: TopicLagMonitor | None = None,
    ):
        self.interface = interface
        self.tlm = tlm
        self.scope = scope
        self.db_shard = int(db_shard or 0)
        scope_model = ScopeModel.get_model(name=scope)
        if scope_model is not None:
            self.critical_commanding = scope_model.critical_commanding
        else:
            self.critical_commanding = "OFF"
        self.logger: Logger = logger or Logger()
        self.metric = metric
        self.lag_monitor = lag_monitor or TopicLagMonitor(
            name=f"{scope}__INTERFACE__{interface.name}",
            logger=self.logger,
            metric=self.metric,
        )
        self.count = 0
        self.directive_count = 0
        if self.metric is not None:
            self.metric.set(
                name="interface_directive_total",
                value=self.directive_count,
                type="counter",
            )
            self.metric.set(name="interface_cmd_total", value=self.count, type="counter")

    def start(self):
        self.thread = threading.Thread(target=self.run_thread_body, daemon=True)
        self.thread.start()
        ThreadManager.instance().register(self.thread, stop_object=self)
        return self.thread

    def stop(self):
        kill_thread(self, self.thread)

    def graceful_kill(self):
        InterfaceTopic.shutdown(self.interface, scope=self.scope)
        time.sleep(0.001)  # Allow other threads to run

    # Log why the thread died before letting the exception take down the microservice.
    # ThreadManager treats a dead handler thread as fatal so the exception is re-raised.
    def run_thread_body(self):
        try:
            self.run()
        except Exception:
            self.logger.error(f"{self.interface.name}: Command handler thread died: {traceback.format_exc()}")
            raise

    def run(self):
        # receive_commands does a while True and does not return
        InterfaceTopic.receive_commands(self.process_cmd, self.interface, self.scope, db_shard=self.db_shard)

    def process_cmd(self, topic: str, msg_id: str, msg_hash: Any, _redis: Any) -> str | None:
        """Handle a message from one of the interface's command topics.

        Handles system events, directives to the interface itself (connect,
        shutdown, raw writes, etc.) and commands to its targets. A shutdown
        clears the interface's topics, each on its own db_shard.

        Args:
            topic: Topic the message was read from.
            msg_id: Id of the message.
            msg_hash: The message fields (bytes keys and values).
            _redis: Redis connection the message was read with (unused).

        Returns:
            The ack result (SUCCESS, SHUTDOWN, details JSON or an error message),
            or None to not ack.
        """
        # OpenC3.with_context(msg_hash) do
        release_critical = False
        critical_model = None

        self.lag_monitor.record(
            topic,
            msg_id,
            metric_name="interface_topic_delta_seconds",
            help="Delta time between data written to stream and interface cmd start",
        )

        if topic == "OPENC3__SYSTEM__EVENTS":
            msg = json.loads(msg_hash.get(b"event", b"{}").decode())
            if msg["type"] == "scope" and msg["name"] == self.scope:
                self.critical_commanding = msg["critical_commanding"]
            return "SUCCESS"

        # Check for a raw write to the interface
        if "CMD}INTERFACE" in topic:
            self.directive_count += 1
            if self.metric is not None:
                self.metric.set(
                    name="interface_directive_total",
                    value=self.directive_count,
                    type="counter",
                )
            if msg_hash.get(b"shutdown"):
                self.logger.info(f"{self.interface.name}: Shutdown requested")
                InterfaceTopic.clear_topics(
                    InterfaceTopic.topics(self.interface, scope=self.scope), non_target_db_shard=self.db_shard
                )
                return "SHUTDOWN"
            if msg_hash.get(b"connect"):
                self.logger.info(f"{self.interface.name}: Connect requested")
                params = []
                if msg_hash.get(b"params"):
                    try:
                        params = json.loads(msg_hash[b"params"])
                    except (json.JSONDecodeError, UnicodeDecodeError) as e:
                        # Reject malformed params rather than killing the handler thread
                        self.logger.error(f"{self.interface.name}: Invalid connect params: {e}")
                        return str(e)
                # JSON null means no params, matching Ruby where *nil splats to nothing
                self.interface = self.tlm.attempting(*(params or []))
                return "SUCCESS"
            if msg_hash.get(b"disconnect"):
                self.logger.info(f"{self.interface.name}: Disconnect requested")
                try:
                    self.tlm.disconnect(False)
                except Exception as e:
                    self.logger.error(f"{self.interface.name}: disconnect: {traceback.format_exc()}")
                    return str(e)
                return "SUCCESS"
            if msg_hash.get(b"raw"):
                if self.interface.connected():
                    try:
                        self.logger.info(f"{self.interface.name}: Write raw")
                        # A raw interface write results in an UNKNOWN packet
                        command = System.commands.packet("UNKNOWN", "UNKNOWN")
                        command.received_count = TargetModel.increment_command_count(
                            command.target_name,
                            command.packet_name,
                            1,
                            scope=self.scope,
                        )
                        command = command.clone()
                        command.buffer = msg_hash[b"raw"]
                        command.received_time = datetime.now(UTC)
                        CommandTopic.write_packet(command, scope=self.scope)
                        self.logger.info(
                            f"write_raw sent {len(msg_hash[b'raw'])} bytes to {self.interface.name}",
                            scope=self.scope,
                        )
                        self.interface.write_raw(msg_hash[b"raw"])
                    except Exception as e:
                        self.logger.error(f"{self.interface.name}: write_raw: {traceback.format_exc()}")
                        # Return only the error message (not full traceback) to match Ruby behavior
                        return str(e)
                    return "SUCCESS"
                else:
                    return f"Interface not connected: {self.interface.name}"
            if msg_hash.get(b"log_stream"):
                if msg_hash[b"log_stream"].decode() == "true":
                    self.logger.info(f"{self.interface.name}: Enable stream logging")
                    self.interface.start_raw_logging()
                else:
                    self.logger.info(f"{self.interface.name}: Disable stream logging")
                    self.interface.stop_raw_logging()
                return "SUCCESS"
            if msg_hash.get(b"interface_cmd"):
                try:
                    params = json.loads(msg_hash[b"interface_cmd"])
                    str_params = " ".join([str(i) for i in params["cmd_params"]])
                    self.logger.info(f"{self.interface.name}: interface_cmd: {params['cmd_name']} {str_params}")
                    self.interface.interface_cmd(params["cmd_name"], *params["cmd_params"])
                    InterfaceStatusModel.set(self.interface.as_json(), queued=True, scope=self.scope)
                except Exception as e:
                    self.logger.error(f"{self.interface.name}: interface_cmd: {traceback.format_exc()}")
                    # Return only the error message (not full traceback) to match Ruby behavior
                    return str(e)
                return "SUCCESS"
            if msg_hash.get(b"protocol_cmd"):
                try:
                    params = json.loads(msg_hash[b"protocol_cmd"])
                    str_params = " ".join([str(i) for i in params["cmd_params"]])
                    self.logger.info(
                        f"{self.interface.name}: protocol_cmd: {params['cmd_name']} {str_params} read_write: {params['read_write']} index: {params['index']}"
                    )
                    self.interface.protocol_cmd(
                        params["cmd_name"],
                        *params["cmd_params"],
                        read_write=params["read_write"],
                        index=params["index"],
                    )
                    InterfaceStatusModel.set(self.interface.as_json(), queued=True, scope=self.scope)
                except Exception as e:
                    self.logger.error(f"{self.interface.name}: protocol_cmd:{traceback.format_exc()}")
                    # Return only the error message (not full traceback) to match Ruby behavior
                    return str(e)
                return "SUCCESS"
            if msg_hash.get(b"inject_tlm"):
                try:
                    handle_inject_tlm(msg_hash[b"inject_tlm"], self.scope)
                except Exception as e:
                    self.logger.error(f"{self.interface.name}: inject_tlm:{traceback.format_exc()}")
                    return str(e)
                return "SUCCESS"
            if msg_hash.get(b"release_critical"):
                # Note: intentional fall through below this point
                name = msg_hash[b"release_critical"].decode()
                critical_model = CriticalCmdModel.get_model(name=name, scope=self.scope)
                if critical_model is not None:
                    # Claim the release so the command is sent at most once. Refuses a
                    # duplicate release message and one whose approval was undone.
                    # Nothing reads the ack for a release so log why it was refused.
                    try:
                        claimed = critical_model.claim_release()
                    except Exception as e:
                        message = f"Critical command '{name}' not released: {e}"
                        self.logger.error(f"{self.interface.name}: {message}", scope=self.scope)
                        return message
                    if not claimed:
                        if critical_model.released:
                            # A duplicate release message, the command was already sent
                            message = f"Critical command '{name}' not released: already released"
                            self.logger.warn(f"{self.interface.name}: {message}", scope=self.scope)
                        else:
                            # An approved command that won't be sent, e.g. its approval was undone
                            message = f"Critical command '{name}' not released: {critical_model.status}"
                            self.logger.error(f"{self.interface.name}: {message}", scope=self.scope)
                        return message
                    msg_hash = critical_model.cmd_hash
                    release_critical = True
                else:
                    return f"Critical command {name} not found"
            if msg_hash.get(b"target_control"):
                try:
                    params = json.loads(msg_hash[b"target_control"])
                    target_name = params["target_name"]
                    cmd_only = params["cmd_only"]
                    tlm_only = params["tlm_only"]
                    action = params["action"]
                    if action == "disable":
                        if not tlm_only:
                            self.interface.cmd_target_enabled[target_name] = False
                        if not cmd_only:
                            self.interface.tlm_target_enabled[target_name] = False
                        self.logger.info(
                            f"{self.interface.name}: target_disable: {target_name} cmd_only:{cmd_only} tlm_only:{tlm_only}"
                        )
                    else:  # enable
                        if not tlm_only:
                            self.interface.cmd_target_enabled[target_name] = True
                        if not cmd_only:
                            self.interface.tlm_target_enabled[target_name] = True
                        self.logger.info(
                            f"{self.interface.name}: target_enable: {target_name} cmd_only:{cmd_only} tlm_only:{tlm_only}"
                        )
                except Exception as e:
                    self.logger.error(
                        f"{self.interface.name}: target_control: {''.join(traceback.format_exception(e))}"
                    )
                    return str(e)
                return "SUCCESS"
            if msg_hash.get(b"interface_details"):
                try:
                    return json.dumps(self.interface.details(), cls=JsonEncoder)
                except Exception as e:
                    self.logger.error(
                        f"{self.interface.name}: interface_details: {''.join(traceback.format_exception(e))}"
                    )
                    return str(e)

        target_name = msg_hash.get(b"target_name")
        target_name = target_name.decode() if target_name is not None else None
        if target_name and not self.interface.cmd_target_enabled.get(target_name, False):
            # A released critical command was already acked as pending so it must get a result
            if release_critical:
                return f"Target {target_name} is disabled"
            return None  # Return and don't ack given target_name if disabled
        cmd_name = msg_hash.get(b"cmd_name")
        cmd_name = cmd_name.decode() if cmd_name is not None else None
        manual = ConfigParser.handle_true_false(msg_hash.get(b"manual", b"FALSE").decode())
        cmd_params = None
        range_check = True
        raw = False
        cmd_buffer = None
        hazardous_check = None
        if msg_hash.get(b"cmd_params") is not None:
            try:
                cmd_params = json.loads(msg_hash.get(b"cmd_params"), cls=JsonDecoder)
            except ValueError as e:
                self.logger.error(f"{self.interface.name}: Invalid cmd_params: {e}")
                return f"Invalid cmd_params: {e}"
            range_check = ConfigParser.handle_true_false(msg_hash.get(b"range_check", b"TRUE").decode())
            raw = ConfigParser.handle_true_false(msg_hash.get(b"raw", b"FALSE").decode())
            hazardous_check = ConfigParser.handle_true_false(msg_hash.get(b"hazardous_check", b"TRUE").decode())
        elif msg_hash.get(b"cmd_buffer") is not None:
            cmd_buffer = msg_hash.get(b"cmd_buffer")

        ontology_command = None
        try:
            try:
                if cmd_params is not None:
                    command = System.commands.build_cmd(target_name, cmd_name, cmd_params, range_check, raw)
                    native_command = System.commands.native_cmd(command, range_check)
                    if native_command is not command:
                        # Everything below applies to the native command, so an ontology can't be
                        # used to avoid its checks
                        ontology_command = command
                        command = native_command
                elif cmd_buffer is not None:
                    if target_name:
                        command = System.commands.identify(cmd_buffer, [target_name])
                    else:
                        command = System.commands.identify(cmd_buffer, self.interface.cmd_target_names)
                    if not command:
                        command = System.commands.packet("UNKNOWN", "UNKNOWN").clone()
                        command.buffer = cmd_buffer
                else:
                    raise RuntimeError(f"Invalid command received:\n{msg_hash}")

                # An unidentified buffer is sent as UNKNOWN on behalf of the target it was sent to
                enabled_target_name = command.target_name
                if enabled_target_name == "UNKNOWN" and target_name:
                    enabled_target_name = target_name
                if not self.interface.cmd_target_enabled.get(enabled_target_name, False):
                    if release_critical:
                        return f"Target {command.target_name} is disabled"
                    return None  # Don't ack disabled targets
            except ValueError as e:
                # A command parameter that is out of range, can't be written, or
                # is required but not given is a user error, not a bug,
                # so only log the message and not the full stack trace
                self.logger.error(f"{self.interface.name}: {str(e)}")
                return str(e)
            except Exception as e:
                self.logger.error(f"{self.interface.name}: {msg_hash}")
                self.logger.error(f"{self.interface.name}: {traceback.format_exc()}")
                # Return only the error message (not full traceback) to match Ruby behavior
                # This provides a clean error message to the GUI while still logging the full trace
                return str(e)

            command.extra = command.extra or {}
            if msg_hash.get(b"extra"):
                # Caller metadata lives under its own key so it can't collide with keys
                # COSMOS sets (cmd_string, username, approver, ...) or that the packet's
                # accessor sets during build_cmd (e.g. HttpAccessor's HTTP_PATH,
                # HTTP_METHOD, HTTP_HEADERS, HTTP_QUERIES which HttpClientInterface
                # uses to build the outgoing request)
                command.extra["metadata"] = json.loads(msg_hash[b"extra"], cls=JsonDecoder)
            cmd_string = msg_hash.get(b"cmd_string", b"").decode()
            command.extra["cmd_string"] = cmd_string
            ontology_cmd_string = ""
            native_cmd_string = ""
            if ontology_command is not None:
                # A command held for approval was stored with both in its cmd_string
                ontology_cmd_string = msg_hash.get(b"ontology_cmd_string", cmd_string.encode()).decode()
                native_cmd_string = System.commands.build_cmd_output_string(
                    command.target_name, command.packet_name, command.given_values, False, command
                )
                cmd_string = f"{ontology_cmd_string} sent as {native_cmd_string}"
                command.extra["cmd_string"] = native_cmd_string
                command.extra["ontology_cmd"] = ontology_command.packet_name
            command.extra["username"] = msg_hash.get(b"username", b"").decode()
            command.extra["interface_name"] = self.interface.name
            # Record the original queuing user (author) shown as "Queued By" in Command History
            if msg_hash.get(b"queue_username"):
                command.extra["queue_username"] = msg_hash.get(b"queue_username", b"").decode()
            # Add approver info if this was a critical command that was approved
            if critical_model is not None:
                command.extra["approver"] = critical_model.approver
            hazardous, hazardous_description = System.commands.cmd_pkt_hazardous(command)
            if ontology_command is not None:
                sent_as = f"Sent as {native_cmd_string}"
                hazardous_description = f"{hazardous_description} - {sent_as}" if hazardous_description else sent_as

            # Return back the error, description, and the formatted command
            # This allows the error handler to simply re-send the command
            if hazardous_check and hazardous and not release_critical:
                return f"HazardousError\n{hazardous_description}\n{cmd_string}"

            if self.critical_commanding is not None and self.critical_commanding != "OFF" and not release_critical:
                restricted = command.restricted
                # Command Sender treats any command as hazardous when range checks are
                # ignored or parameter conversions are disabled, so require approval
                # for those manual commands too. Scripts that send this way aren't held.
                mode_hazardous = manual and (not range_check or raw)
                if hazardous or mode_hazardous or restricted or (self.critical_commanding == "ALL" and manual):
                    cmd_type = "NORMAL"
                    if hazardous or mode_hazardous:
                        cmd_type = "HAZARDOUS"
                    elif restricted:
                        cmd_type = "RESTRICTED"
                    if ontology_command is not None:
                        # Approvers have to see the command which will be sent
                        msg_hash = {
                            **msg_hash,
                            b"cmd_string": cmd_string.encode(),
                            b"ontology_cmd_string": ontology_cmd_string.encode(),
                        }
                    model = CriticalCmdModel(
                        name=str(uuid.uuid1()),
                        cmd_type=cmd_type,
                        interface_name=self.interface.name,
                        username=msg_hash.get(b"username", b"").decode(),
                        cmd_hash=msg_hash,
                        scope=self.scope,
                    )
                    model.create()
                    self.logger.info(
                        f"Critical Cmd Pending: {cmd_string}",
                        user=msg_hash.get(b"username", b"").decode(),
                        scope=self.scope,
                    )
                    if ontology_command is not None:
                        return f"CriticalCmdError\n{model.name}\n{cmd_string}"
                    return f"CriticalCmdError\n{model.name}"

            # Count the command only once it's going to the interface. A command
            # returned for hazardous confirmation or held for critical approval
            # isn't counted until it's resent or released.
            orig_command = System.commands.packet(command.target_name, command.packet_name)
            orig_command.received_count = TargetModel.increment_command_count(
                command.target_name, command.packet_name, 1, scope=self.scope
            )
            command.received_count = orig_command.received_count
            command.received_time = datetime.now(UTC)

            validate = ConfigParser.handle_true_false(msg_hash.get(b"validate", b"TRUE").decode())
            try:
                if self.interface.connected():
                    result = True
                    reason = None
                    if command.validator and validate:
                        try:
                            result, reason = command.validator.pre_check(command)
                        except Exception as e:
                            result = False
                            reason = str(e)
                        # Explicitly check for False to allow None to represent unknown
                        if result is False:
                            message = f"pre_check returned false for {cmd_string} due to {reason}"
                            raise WriteRejectError(message)

                    self.count += 1
                    if self.metric is not None:
                        self.metric.set(name="interface_cmd_total", value=self.count, type="counter")

                    log_message = ConfigParser.handle_true_false(msg_hash.get(b"log_message", b"TRUE").decode())
                    if log_message:
                        self.logger.info(
                            cmd_string,
                            user=msg_hash.get(b"username", b"").decode(),
                            scope=self.scope,
                        )

                    self.interface.write(command)

                    command.obfuscate()

                    if command.validator and validate:
                        try:
                            result, reason = command.validator.post_check(command)
                        except Exception as e:
                            result = False
                            reason = str(e)
                        command.extra["cmd_success"] = result
                        if reason:
                            command.extra["cmd_reason"] = reason

                    CommandDecomTopic.write_packet(command, scope=self.scope)
                    CommandTopic.write_packet(command, scope=self.scope)
                    if ontology_command is not None:
                        self._record_ontology_command(ontology_command, command, ontology_cmd_string)
                    InterfaceStatusModel.set(self.interface.as_json(), queued=True, scope=self.scope)

                    # Explicitly check for False to allow None to represent unknown
                    if result is False:
                        message = f"post_check returned false for {cmd_string} due to {reason}"
                        raise WriteRejectError(message)

                    return "SUCCESS"
                else:
                    return f"Interface not connected: {self.interface.name}"
            except WriteRejectError as e:
                # Return only the error message (not full traceback) to match Ruby behavior
                return str(e)
        except Exception as e:
            self.logger.error(f"{self.interface.name}: {traceback.format_exc()}")
            # Return only the error message (not full traceback) to match Ruby behavior
            return str(e)

    def _record_ontology_command(self, ontology_command: Packet, command: Packet, cmd_string: str) -> None:
        """Write an ontology command to the decom topic only, because it wasn't itself sent to the target.

        Args:
            ontology_command: The ontology command.
            command: The native command it was sent as.
            cmd_string: The ontology command as the user sent it.
        """
        ontology_command.received_count = TargetModel.increment_command_count(
            ontology_command.target_name, ontology_command.packet_name, 1, scope=self.scope
        )
        ontology_command.received_time = command.received_time
        shared = {key: value for key, value in (command.extra or {}).items() if key in self.SHARED_EXTRA_KEYS}
        ontology_command.extra = {**shared, "cmd_string": cmd_string, "native_cmd": command.packet_name}
        ontology_command.obfuscate()
        CommandDecomTopic.write_packet(ontology_command, scope=self.scope)


class RouterTlmHandlerThread:
    def __init__(
        self,
        router: Interface,
        tlm,
        logger: Logger | type[Logger] | None = None,
        metric=None,
        db_shard=0,
        scope: str = OPENC3_SCOPE,
        lag_monitor: TopicLagMonitor | None = None,
    ):
        self.router = router
        self.tlm = tlm
        self.scope = scope
        self.db_shard = int(db_shard or 0)
        self.logger: Logger | type[Logger] = logger or Logger
        self.metric = metric
        self.lag_monitor = lag_monitor or TopicLagMonitor(
            name=f"{scope}__ROUTER__{router.name}",
            logger=self.logger,
            metric=self.metric,
        )
        self.count = 0
        self.directive_count = 0
        if self.metric is not None:
            self.metric.set(
                name="router_directive_total",
                value=self.directive_count,
                type="counter",
            )
        if self.metric is not None:
            self.metric.set(name="router_tlm_total", value=self.count, type="counter")

    def start(self):
        self.thread = threading.Thread(target=self.run_thread_body, daemon=True)
        self.thread.start()
        ThreadManager.instance().register(self.thread, stop_object=self)
        return self.thread

    def stop(self):
        kill_thread(self, self.thread)

    def graceful_kill(self):
        RouterTopic.shutdown(self.router, scope=self.scope)
        time.sleep(0.001)  # Allow other threads to run

    # Log why the thread died before letting the exception take down the microservice.
    # ThreadManager treats a dead handler thread as fatal so the exception is re-raised.
    def run_thread_body(self):
        try:
            self.run()
        except Exception:
            self.logger.error(f"{self.router.name}: Telemetry handler thread died: {traceback.format_exc()}")
            raise

    def run(self) -> None:
        """Handle the router's directives and route its targets' telemetry until shutdown.

        A shutdown clears only the router's own command topic. Its targets'
        TELEMETRY topics are still being read by the log and decom microservices.
        """
        generator = RouterTopic.receive_telemetry(self.router, scope=self.scope, db_shard=self.db_shard)
        topic, msg_id, msg_hash, _redis = next(generator)
        result = None

        while True:
            self.lag_monitor.record(
                topic,
                msg_id,
                metric_name="router_topic_delta_seconds",
                help="Delta time between data written to stream and router tlm start",
            )

            result = None  # Reset result for this iteration

            # Check for commands to the router itself
            if "CMD}ROUTER" in topic:
                self.directive_count += 1
                if self.metric is not None:
                    self.metric.set(
                        name="router_directive_total",
                        value=self.directive_count,
                        type="counter",
                    )

                if msg_hash.get(b"shutdown"):
                    self.logger.info(f"{self.router.name}: Shutdown requested")
                    # Only clear the router's own command topic. Its targets' TELEMETRY
                    # topics are still being read by the log and decom microservices.
                    RouterTopic.clear_topics([topic], db_shard=self.db_shard)
                    result = "SHUTDOWN"
                elif msg_hash.get(b"connect"):
                    self.logger.info(f"{self.router.name}: Connect requested")
                    try:
                        params = json.loads(msg_hash[b"params"]) if msg_hash.get(b"params") else []
                    except (json.JSONDecodeError, UnicodeDecodeError) as e:
                        # Reject malformed params rather than killing the handler thread
                        self.logger.error(f"{self.router.name}: Invalid connect params: {e}")
                        result = str(e)
                    else:
                        # JSON null means no params, matching Ruby where *nil splats to nothing
                        self.router = self.tlm.attempting(*(params or []))
                        result = "SUCCESS"
                elif msg_hash.get(b"disconnect"):
                    self.logger.info(f"{self.router.name}: Disconnect requested")
                    try:
                        self.tlm.disconnect(False)
                        result = "SUCCESS"
                    except Exception as e:
                        self.logger.error(f"{self.router.name}: disconnect: {traceback.format_exc()}")
                        result = str(e)
                elif msg_hash.get(b"log_stream"):
                    if msg_hash[b"log_stream"].decode() == "true":
                        self.logger.info(f"{self.router.name}: Enable stream logging")
                        self.router.start_raw_logging()
                    else:
                        self.logger.info(f"{self.router.name}: Disable stream logging")
                        self.router.stop_raw_logging()
                    result = "SUCCESS"
                elif msg_hash.get(b"router_cmd"):
                    params = json.loads(msg_hash[b"router_cmd"])
                    try:
                        str_params = " ".join([str(i) for i in params["cmd_params"]])
                        self.logger.info(f"{self.router.name}: router_cmd: {params['cmd_name']} {str_params}")
                        self.router.interface_cmd(params["cmd_name"], *params["cmd_params"])
                        result = "SUCCESS"
                    except Exception as error:
                        self.logger.error(f"{self.router.name}: router_cmd: {traceback.format_exc()}")
                        result = str(error)
                elif msg_hash.get(b"protocol_cmd"):
                    params = json.loads(msg_hash[b"protocol_cmd"])
                    try:
                        str_params = " ".join([str(i) for i in params["cmd_params"]])
                        self.logger.info(
                            f"{self.router.name}: protocol_cmd: {params['cmd_name']} {str_params} read_write: {params['read_write']} index: {params['index']}"
                        )
                        self.router.protocol_cmd(
                            params["cmd_name"],
                            *params["cmd_params"],
                            read_write=params["read_write"],
                            index=params["index"],
                        )
                        result = "SUCCESS"
                    except Exception as error:
                        self.logger.error(f"{self.router.name}: protocol_cmd: {traceback.format_exc()}")
                        result = str(error)
                elif msg_hash.get(b"target_control"):
                    try:
                        params = json.loads(msg_hash[b"target_control"])
                        target_name = params["target_name"]
                        cmd_only = params["cmd_only"]
                        tlm_only = params["tlm_only"]
                        action = params["action"]
                        if action == "disable":
                            if not tlm_only:
                                self.router.cmd_target_enabled[target_name] = False
                            if not cmd_only:
                                self.router.tlm_target_enabled[target_name] = False
                            self.logger.info(
                                f"{self.router.name}: target_disable: {target_name} cmd_only:{cmd_only} tlm_only:{tlm_only}"
                            )
                        else:  # enable
                            if not tlm_only:
                                self.router.cmd_target_enabled[target_name] = True
                            if not cmd_only:
                                self.router.tlm_target_enabled[target_name] = True
                            self.logger.info(
                                f"{self.router.name}: target_enable: {target_name} cmd_only:{cmd_only} tlm_only:{tlm_only}"
                            )
                        result = "SUCCESS"
                    except Exception as e:
                        self.logger.error(
                            f"{self.router.name}: target_control: {''.join(traceback.format_exception(e))}"
                        )
                        result = str(e)
                elif msg_hash.get(b"router_details"):
                    try:
                        result = json.dumps(self.router.details(), cls=JsonEncoder)
                    except Exception as e:
                        self.logger.error(
                            f"{self.router.name}: router_details: {''.join(traceback.format_exception(e))}"
                        )
                        result = str(e)
                else:
                    result = "SUCCESS"

            else:  # Not a router command, process telemetry
                if self.router.connected():
                    self.count += 1
                    if self.metric is not None:
                        self.metric.set(name="router_tlm_total", value=self.count, type="counter")

                    target_name = msg_hash[b"target_name"].decode()
                    packet_name = msg_hash[b"packet_name"].decode()

                    if self.router.tlm_target_enabled.get(target_name, False):
                        packet = System.telemetry.packet(target_name, packet_name)
                        packet.stored = ConfigParser.handle_true_false(msg_hash.get(b"stored", b"FALSE").decode())
                        packet.received_time = from_nsec_from_epoch(int(msg_hash.get(b"time", b"0")))
                        packet.received_count = int(msg_hash.get(b"received_count", b"0"))

                        try:
                            # Setting the buffer raises if the packet definition rejects it
                            packet.buffer = msg_hash.get(b"buffer", b"")
                            self.router.write(packet)
                            RouterStatusModel.set(self.router.as_json(), queued=True, scope=self.scope)
                            result = "SUCCESS"
                        except Exception:
                            self.logger.error(f"{self.router.name}: {traceback.format_exc()}")
                            result = traceback.format_exc()
                    else:
                        result = None

            # Exit loop if shutdown was requested (matches the Ruby behavior of
            # returning immediately rather than reading another message)
            if result == "SHUTDOWN":
                break

            # Send result back to generator and get next message
            topic, msg_id, msg_hash, _redis = generator.send(result)


class InterfaceMicroservice(Microservice):
    UNKNOWN_BYTES_TO_PRINT = 16
    DISCONNECT_WAIT_TIME = 1
    DEFAULT_UPDATE_INTERVAL = 0.1  # seconds
    # Most distinct unmapped target / packet names to remember warning about
    UNMAPPED_TLM_WARNED_MAX = 1000

    # Interfaces never use descriptions so don't keep them in memory
    def load_descriptions(self):
        return False

    def __init__(self, name):
        self.mutex = threading.Lock()
        # Set to the built interface / router below before anything else uses it
        self.interface: Interface = None  # ty: ignore[invalid-assignment]
        self.interface_or_router = None
        self.interface_thread_sleeper = Sleeper()
        self.cancel_thread = False
        self.connection_failed_messages = []
        self.connection_lost_messages = []
        self.packet_error_classes: list[type[Exception]] = []
        self.handler_thread = None

        super().__init__(name)
        self.interface_or_router = self.__class__.__name__.split("Microservice")[0].upper()
        if self.interface_or_router == "INTERFACE":
            self.metric.set(name="interface_tlm_total", value=self.count, type="counter")
        else:
            self.metric.set(name="router_cmd_total", value=self.count, type="counter")

        self.scope = name.split("__")[0]
        interface_name = name.split("__")[2]
        self.interface: Interface
        if self.interface_or_router == "INTERFACE":
            self.interface = InterfaceModel.get_model(name=interface_name, scope=self.scope).build()
        else:
            self.interface = RouterModel.get_model(name=interface_name, scope=self.scope).build()
        self.interface.name = interface_name
        # Map the interface to the interface's targets
        for target_name in self.interface.target_names:
            target = System.targets[target_name]
            target.interface = self.interface
        TargetModel.init_tlm_packet_counts(self.interface.tlm_target_names, scope=self.scope)
        if self.interface.connect_on_startup:
            self.interface.state = "ATTEMPTING"
        else:
            self.interface.state = "DISCONNECTED"
        if self.interface_or_router == "INTERFACE":
            InterfaceStatusModel.set(self.interface.as_json(), scope=self.scope)
        else:
            RouterStatusModel.set(self.interface.as_json(), scope=self.scope)

        # Insertion ordered so the oldest key can be evicted (see handle_packet)
        self.unmapped_tlm_warned: dict[str, bool] = {}
        # Queue Redis writes by default and flush them every update_interval seconds
        update_interval = InterfaceMicroservice.DEFAULT_UPDATE_INTERVAL
        for option_name, option_values in self.interface.options.items():
            # OPTIMIZE_THROUGHPUT was changed to UPDATE_INTERVAL to better represent the setting
            if option_name.upper() == "UPDATE_INTERVAL" or option_name.upper() == "OPTIMIZE_THROUGHPUT":
                update_interval = float(option_values[0])
            if option_name.upper() == "SYNC_PACKET_COUNT_DELAY_SECONDS":
                TargetModel.sync_packet_count_delay_seconds = float(option_values[0])
        # An UPDATE_INTERVAL of 0 (or less) disables queuing and writes directly to Redis
        self.queued = update_interval > 0.0
        if self.queued:
            # Apply to every db_shard since writes are routed to the shard of each target
            EphemeralStoreQueued.set_update_interval_all_shards(update_interval)
            StoreQueued.set_update_interval_all_shards(update_interval)

        if self.interface_or_router == "INTERFACE":
            self.handler_thread = InterfaceCmdHandlerThread(
                self.interface,
                self,
                logger=self.logger,
                metric=self.metric,
                db_shard=self.db_shard,
                scope=self.scope,
                lag_monitor=self.topic_lag_monitor,
            )
        else:
            self.handler_thread = RouterTlmHandlerThread(
                self.interface,
                self,
                logger=self.logger,
                metric=self.metric,
                db_shard=self.db_shard,
                scope=self.scope,
                lag_monitor=self.topic_lag_monitor,
            )
        self.handler_thread.start()

    # Called to connect the interface/router. It takes optional parameters to
    # rebuilt the interface/router. Once we set the state to 'ATTEMPTING' the
    # run method handles the actual connection.
    def attempting(self, *params):
        # Connecting an interface/router which is already CONNECTED is a no-op.
        # Without this the existing (working) connection would be torn down and
        # rebuilt which can take up to the read_timeout to detect. Callers who want
        # to force a reconnect should disconnect first or pass new parameters.
        if len(params) == 0 and self.interface.state == "CONNECTED" and self.interface.connected():
            self.logger.info(f"{self.interface.name}: Connect ignored, already connected")
            return self.interface

        # A user requested (re)connect starts fresh so backtraces are logged again
        self.clear_connection_messages()
        return self.attempt_connection(*params)

    # Forget which errors have already had their backtrace logged
    def clear_connection_messages(self):
        self.connection_failed_messages.clear()
        self.connection_lost_messages.clear()

    # Sets the state to 'ATTEMPTING', first rebuilding the interface/router if
    # parameters are given, so the run method performs the actual connection.
    # Unlike attempting() this always transitions. The reconnect path in
    # disconnect() requires that, since interface.disconnect() may have raised or
    # left connected() True, which would make attempting() ignore the request and
    # leave the interface stuck in 'CONNECTED' with no way back to a connection.
    def attempt_connection(self, *params):
        try:
            if len(params) != 0:
                self.interface.disconnect()
                # Build New Interface, this can fail if passed bad parameters
                new_interface = self.interface.__class__(*params)
                self.interface.copy_to(new_interface)

                # Replace interface for targets
                for target_name in self.interface.target_names:
                    target = System.targets[target_name]
                    target.interface = new_interface
                self.interface = new_interface

                # Update the model
                if self.interface_or_router == "INTERFACE":
                    interface_model = InterfaceModel.get(name=self.interface.name, scope=self.scope)
                    # config_params[0] is the filename so set the rest
                    interface_model["config_params"][1:] = list(params)
                    InterfaceModel.set(interface_model, scope=self.scope)
                else:
                    router_model = RouterModel.get(name=self.interface.name, scope=self.scope)
                    # config_params[0] is the filename so set the rest
                    router_model["config_params"][1:] = list(params)
                    RouterModel.set(router_model, scope=self.scope)

            self.interface.state = "ATTEMPTING"
            if self.interface_or_router == "INTERFACE":
                InterfaceStatusModel.set(self.interface.as_json(), queued=True, scope=self.scope)
            else:
                RouterStatusModel.set(self.interface.as_json(), queued=True, scope=self.scope)
            return self.interface  # Return the interface/router since we may have recreated it
        # Catch Exception so any rebuild failure (bad parameters, import errors) keeps the original interface
        except Exception:
            self.logger.error(
                f"Attempting connection #{self.interface.connection_string()} failed due to {traceback.format_exc()}"
            )
            # if SignalException === error:
            #   self.logger.info(f"{self.interface.name}: Closing from signal")
            #   self.cancel_thread = True
            return self.interface  # Return the original interface/router in match of error:

    def run(self):
        try:
            if self.interface.read_allowed:
                self.logger.info(f"{self.interface.name}: Starting packet reading")
            else:
                self.logger.info(f"{self.interface.name}: Starting connection maintenance")
            while True:
                if self.cancel_thread:
                    break

                match self.interface.state:
                    case "DISCONNECTED":
                        # Just wait to see if we should connect later
                        self.interface_thread_sleeper.sleep(InterfaceMicroservice.DISCONNECT_WAIT_TIME)
                    case "ATTEMPTING":
                        try:
                            with self.mutex:
                                # We need to make sure connect is not called after stop() has been called
                                if not self.cancel_thread:
                                    self.connect()
                        except Exception as error:
                            self.handle_connection_failed(self.interface.connection_string(), error)
                            if self.cancel_thread:
                                break
                    case "CONNECTED":
                        if self.interface.read_allowed:
                            try:
                                packet = self.interface.read()
                                if packet is not None:
                                    # A packet that can't be processed is dropped. Only a failed read
                                    # means the connection was lost.
                                    if self.process_packet(packet):
                                        self.count += 1
                                        if self.interface_or_router == "INTERFACE":
                                            self.metric.set(
                                                name="interface_tlm_total",
                                                value=self.count,
                                                type="counter",
                                            )
                                        else:
                                            self.metric.set(
                                                name="router_cmd_total",
                                                value=self.count,
                                                type="counter",
                                            )
                                    self.set_read_queue_bytes_metric()
                                else:
                                    self.logger.info(
                                        f"{self.interface.name}: Internal disconnect requested (returned None)"
                                    )
                                    self.handle_connection_lost()
                                    if self.cancel_thread:
                                        break
                            except VariableBitSizeError as error:
                                # The interface set the buffer of a packet whose definition rejects
                                # it (MQTT topics and CmdResponseProtocol responses do this while
                                # reading). Drop the packet and keep the connection.
                                self.handle_packet_error(None, error)
                            except Exception as error:
                                self.handle_connection_lost(error)
                                if self.cancel_thread:
                                    break
                        else:
                            self.interface_thread_sleeper.sleep(1)
                            if not self.interface.connected():
                                self.handle_connection_lost()
        except Exception as error:
            if not isinstance(error, SystemExit):  # or signal exception
                self.logger.error(f"{self.interface.name}: Packet reading thread died: {traceback.format_exc()}")
                # handle_fatal_exception(error)
            # Try to do clean disconnect because we're going down
            self.disconnect(False)
        if not self.cancel_thread:
            if self.interface_or_router == "INTERFACE":
                InterfaceStatusModel.set(self.interface.as_json(), queued=True, scope=self.scope)
            else:
                RouterStatusModel.set(self.interface.as_json(), queued=True, scope=self.scope)
        self.logger.info(f"{self.interface.name}: Stopped packet reading")

    # Report the bytes buffered on the read queue. Called after each packet and
    # after a disconnect (which discards the queue) so the gauge doesn't stay
    # stuck at its last value while no packets are flowing.
    def set_read_queue_bytes_metric(self):
        if self.interface_or_router == "INTERFACE":
            self.metric.set(
                name="interface_read_queue_bytes",
                value=self.interface.read_queue_bytes(),
                type="gauge",
                unit="bytes",
                help="Bytes buffered on the interface read queue waiting to be processed",
            )
        else:
            self.metric.set(
                name="router_read_queue_bytes",
                value=self.interface.read_queue_bytes(),
                type="gauge",
                unit="bytes",
                help="Bytes buffered on the router read queue waiting to be processed",
            )

    def process_packet(self, packet: Packet) -> bool:
        """Handle a packet read from the interface, dropping it if it can't be processed.

        Args:
            packet: The packet read from the interface.

        Returns:
            Whether the packet was handled.
        """
        try:
            self.handle_packet(packet)
            return True
        except Exception as error:
            self.handle_packet_error(packet, error)
            return False

    def handle_packet_error(self, packet: Packet | None, error: Exception) -> None:
        """Log a packet that couldn't be processed.

        The traceback is logged the first time each error class is seen on a
        connection so a stream of bad packets doesn't flood the log with them.

        Args:
            packet: The packet that couldn't be processed, or None if the
                interface raised the error while reading it.
            error: The error raised while processing it.
        """
        self.error = error
        if packet is not None:
            buffer = packet.buffer_no_copy()
            prefix = "".join([format(x, "02X") for x in buffer[: InterfaceMicroservice.UNKNOWN_BYTES_TO_PRINT]])
            self.logger.error(
                f"{self.interface.name}: Dropping packet of {len(buffer)} bytes starting with: {prefix} due to {repr(error)}"
            )
        else:
            self.logger.error(f"{self.interface.name}: Dropping packet due to {repr(error)}")
        if type(error) not in self.packet_error_classes:
            self.logger.error(f"{self.interface.name}: {''.join(traceback.format_exception(error))}")
            self.packet_error_classes.append(type(error))

    def handle_packet(self, packet):
        # Skip status update if stop() has been called to avoid re-creating the status model
        if not self.cancel_thread:
            InterfaceStatusModel.set(self.interface.as_json(), queued=True, scope=self.scope)
        if packet.received_time is None:
            packet.received_time = datetime.now(UTC)

        if packet.identified():
            if packet.target_name not in self.interface.tlm_target_names:
                # Trust the identity but drop it because the target isn't mapped to this interface
                key = f"{packet.target_name} {packet.packet_name}"
                if key not in self.unmapped_tlm_warned:
                    # The names come from the wire so bound how many are remembered.
                    # Evict the oldest rather than stop adding so every new name still warns.
                    if len(self.unmapped_tlm_warned) >= self.UNMAPPED_TLM_WARNED_MAX:
                        del self.unmapped_tlm_warned[next(iter(self.unmapped_tlm_warned))]
                    self.unmapped_tlm_warned[key] = True
                    self.logger.warn(f"{self.interface.name}: Dropping telemetry for unmapped target: {key}")
                return
            if not self._known_tlm_packet(packet):
                # Packet identified but we don't know about it
                # Clear packet_name and target_name and try to identify
                self.logger.warn(
                    f"{self.interface.name}: Received unknown identified telemetry: {packet.target_name} {packet.packet_name}"
                )
                packet.target_name = None
                packet.packet_name = None

        if packet.stored:
            # Stored telemetry does not update the current value table
            identified_packet = System.telemetry.identify_and_define_packet(packet, self.interface.tlm_target_names)
        else:
            # Identify and update packet
            if packet.identified():
                # Preidentifed packet - place it into the current value table
                identified_packet = System.telemetry.update(packet.target_name, packet.packet_name, packet.buffer)
            else:
                # Packet needs to be identified
                identified_packet = System.telemetry.identify_and_set_buffer(
                    packet.buffer, self.interface.tlm_target_names
                )

        if identified_packet:
            identified_packet.received_time = packet.received_time
            identified_packet.stored = packet.stored
            identified_packet.extra = packet.extra
            packet = identified_packet
        else:
            if packet.stored:
                # Stored telemetry does not update the current value table
                unknown_packet = System.telemetry.packet("UNKNOWN", "UNKNOWN").clone()
                unknown_packet.buffer = packet.buffer
            else:
                unknown_packet = System.telemetry.update("UNKNOWN", "UNKNOWN", packet.buffer)
            unknown_packet.received_time = packet.received_time
            unknown_packet.stored = packet.stored
            unknown_packet.extra = packet.extra
            packet = unknown_packet
            if not packet.stored:
                json_hash = CvtModel.build_json_from_packet(packet)
                CvtModel.set(
                    json_hash,
                    packet.target_name,
                    packet.packet_name,
                    queued=self.queued,
                    scope=self.scope,
                )
            num_bytes_to_print = min(InterfaceMicroservice.UNKNOWN_BYTES_TO_PRINT, len(packet.buffer))
            data = packet.buffer_no_copy()[0:(num_bytes_to_print)]
            prefix = "".join([format(x, "02X") for x in data])
            self.logger.warn(
                f"{self.interface.name} {packet.target_name} packet length: {len(packet.buffer)} starting with: {prefix}"
            )

        # Write to stream
        if self.interface.tlm_target_enabled.get(packet.target_name, False):
            TargetModel.sync_tlm_packet_counts(packet, self.interface.tlm_target_names, scope=self.scope)
            TelemetryTopic.write_packet(packet, queued=self.queued, scope=self.scope)

    # Whether a pre-identified packet names a defined packet
    def _known_tlm_packet(self, packet):
        try:
            System.telemetry.packet(packet.target_name, packet.packet_name)
            return True
        except Exception:
            return False

    # Equivalent of the Ruby Errno lists. Use the specific ConnectionError subclasses
    # rather than ConnectionError itself, which also covers BrokenPipeError (EPIPE)
    CONNECTION_FAILED_ERRORS = (ConnectionRefusedError, ConnectionResetError, TimeoutError)
    CONNECTION_FAILED_ERRNOS = (errno.ENOTSOCK, errno.EHOSTUNREACH)
    CONNECTION_LOST_ERRORS = (ConnectionAbortedError, ConnectionResetError, TimeoutError)
    CONNECTION_LOST_ERRNOS = (errno.EBADF, errno.ENOTSOCK)

    @staticmethod
    def _expected_network_error(error, error_classes, errnos):
        if isinstance(error, error_classes):
            return True
        return isinstance(error, OSError) and error.errno in errnos

    def handle_connection_failed(self, connection, connect_error):
        self.error = connect_error
        self.logger.error(f"{self.interface.name}: Connection {connection} failed due to {repr(connect_error)}")
        expected = self._expected_network_error(
            connect_error, self.CONNECTION_FAILED_ERRORS, self.CONNECTION_FAILED_ERRNOS
        ) or (
            isinstance(connect_error, RuntimeError)
            and ("canceled" in str(connect_error) or "timeout" in str(connect_error))
        )
        if expected:
            pass  # Do not write an exception file for these extremely common cases
        # Only log the backtrace the first time we see each distinct error. Key on the
        # type too since exceptions raised without arguments all have an empty str()
        elif (type(connect_error), str(connect_error)) not in self.connection_failed_messages:
            self.logger.error(f"{self.interface.name}: {''.join(traceback.format_exception(connect_error))}")
            self.connection_failed_messages.append((type(connect_error), str(connect_error)))
        self.disconnect()  # Ensure we do a clean disconnect

    def handle_connection_lost(self, error=None, reconnect=True):
        if error:
            self.error = error
            self.logger.info(f"{self.interface.name}: Connection Lost: {repr(error)}")
            if self._expected_network_error(error, self.CONNECTION_LOST_ERRORS, self.CONNECTION_LOST_ERRNOS):
                pass  # Do not write an exception file for these extremely common cases
            # Only log the backtrace the first time we see each distinct error
            elif (type(error), str(error)) not in self.connection_lost_messages:
                self.logger.error(f"{self.interface.name}: {''.join(traceback.format_exception(error))}")
                self.connection_lost_messages.append((type(error), str(error)))
        else:
            self.logger.info(f"{self.interface.name}: Connection Lost")
        self.disconnect(reconnect)  # Ensure we do a clean disconnect

    def connect(self):
        self.logger.info(f"{self.interface.name}: Connect {self.interface.connection_string()}")

        # Interface connect implementations typically overwrite their stream / socket
        # so cleanly close any existing connection rather than leaking it
        if self.interface.connected():
            try:
                self.interface.disconnect()
            except Exception:
                self.logger.error(f"Disconnect: {self.interface.name}: {traceback.format_exc()}")

        try:
            self.interface.connect()
            self.interface.post_connect()
        except Exception as error:
            with contextlib.suppress(Exception):
                # We want to report any connect errors, not disconnect in this case
                self.interface.disconnect()  # Ensure disconnect is called at least once on a partial connect
            raise error from error

        self.interface.state = "CONNECTED"
        # Log the traceback of the first packet error of each class again on this connection
        self.packet_error_classes = []
        if self.interface_or_router == "INTERFACE":
            InterfaceStatusModel.set(self.interface.as_json(), queued=True, scope=self.scope)
        else:
            RouterStatusModel.set(self.interface.as_json(), queued=True, scope=self.scope)
        self.logger.info(f"{self.interface.name}: Connection Success")

    def disconnect(self, allow_reconnect=True):
        reconnect = False

        # Two threads reach here for a single connection loss: the cmd handler
        # thread servicing a disconnect directive, and the run thread coming back
        # out of read (or out of the connection maintenance sleep). The redundant
        # check below and the state change that records the disconnect must be in
        # the same critical section, otherwise the second thread reads the state
        # before the first has updated it and disconnects the interface twice.
        with self.mutex:
            # A disconnect has already been performed so there is nothing left to do
            if self.interface.state == "DISCONNECTED" and self.interface.connected() is False:
                return

            # Call disconnect without consulting connected() so any resources the
            # interface is still holding are cleaned up. It takes an unknown amount
            # of time which is the other reason for the mutex.
            try:
                self.interface.disconnect()
            except Exception:
                self.logger.error(f"Disconnect: {self.interface.name}: {traceback.format_exc()}")
            if self.metric:
                self.set_read_queue_bytes_metric()

            # If the interface is set to auto_reconnect then delay so the thread
            # can come back around and allow the interface a chance to reconnect.
            # Skip reconnect if stop() has been called to avoid re-creating the status model
            reconnect = (
                allow_reconnect
                and self.interface.auto_reconnect
                and self.interface.state != "DISCONNECTED"
                and not self.cancel_thread
            )
            if reconnect:
                self.attempt_connection()
            else:
                self.interface.state = "DISCONNECTED"
                if not self.cancel_thread:
                    if self.interface_or_router == "INTERFACE":
                        InterfaceStatusModel.set(self.interface.as_json(), queued=True, scope=self.scope)
                    else:
                        RouterStatusModel.set(self.interface.as_json(), queued=True, scope=self.scope)

        # Sleep outside the mutex so stop() and connect() are not blocked for the
        # whole reconnect delay
        if reconnect and not self.cancel_thread:
            self.interface_thread_sleeper.sleep(self.interface.reconnect_delay)

    # Disconnect from the interface and stop the thread
    def stop(self):
        name = self.name
        if self.interface:
            name = self.interface.name
        self.logger.info(f"{name}: stop requested")
        with self.mutex:
            # Need to make sure that @cancel_thread is set and the interface disconnected within
            # mutex to ensure that connect() is not called when we want to stop()
            self.cancel_thread = True
            if self.handler_thread:
                self.handler_thread.stop()
            if self.interface_thread_sleeper:
                self.interface_thread_sleeper.cancel()
            if self.interface:
                try:
                    self.interface.disconnect()
                except Exception:
                    # Still clean up the status and stream logs if disconnect fails
                    self.logger.error(f"{self.interface.name}: Disconnect failed during stop: {traceback.format_exc()}")
                if self.interface_or_router == "INTERFACE":
                    valid_interface = InterfaceStatusModel.get_model(name=self.interface.name, scope=self.scope)
                else:
                    valid_interface = RouterStatusModel.get_model(name=self.interface.name, scope=self.scope)
                if valid_interface:
                    valid_interface.destroy()

    def shutdown(self, state="STOPPED"):
        if self.shutdown_complete:
            return  # Nothing more to do
        name = self.name
        if self.interface:
            name = self.interface.name
        self.logger.info(f"{name}: shutdown requested")
        self.stop()
        if self.interface is not None and self.interface.stream_log_pair is not None:
            # In python shutdown does the join and cleanup
            self.interface.stream_log_pair.shutdown()
        super().shutdown(state)

    def graceful_kill(self):
        pass  # Just to avoid warning


if os.path.basename(__file__) == os.path.basename(sys.argv[0]):
    InterfaceMicroservice.class_run()
    ThreadManager.instance().shutdown()
    ThreadManager.instance().join()
