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

"""Host side of a bridged COSMOS interface, launched by openc3-cosmos-app.

This runs on the host computer (outside Docker) so it can reach hardware such
as serial ports. It builds the real interface, opens the device, and tunnels
**raw bytes** over Iroh to the COSMOS bridge_microservice hub, which pairs it
with the matching COSMOS ``bridge_interface`` by the ``stream/<name>`` ALPN:

    host interface  <--stream/NAME-->  bridge_microservice  <--stream/NAME-->  bridge_interface (COSMOS)

By default only raw data transfer happens here; target definitions and any
regular ``PROTOCOL``s stay on the Docker side of COSMOS (applied by the
bridge_interface). Protocols declared with ``BRIDGE_PROTOCOL`` are the exception:
they are handed down in the host config and run **here**, next to the device, so
protocol processing that must live near the hardware (framing, timing-sensitive
handshakes, CRC, ...) happens before bytes ever cross the Iroh tunnel. There is
no Redis access on the host.

The host uses the normal COSMOS ``Logger`` API, but configured so it only writes
its JSON records to **stdout** (no Redis). openc3-cosmos-app captures that stdout and
forwards it up to the bridge_microservice, which re-emits it into COSMOS, so log
messages appear in the main system as well.

Configuration is passed by openc3-cosmos-app via environment variables:

* ``OPENC3_BRIDGE_TICKET``  — the bridge_microservice's Iroh ticket to dial.
* ``OPENC3_BRIDGE_CHANNEL`` — the stream/interface name (the ``stream/<name>`` ALPN).
* ``OPENC3_HOST_INTERFACE`` — JSON ``{"config_params": [...], "options": [...]}``.
* ``OPENC3_MICROSERVICE_NAME`` — name used for logging.
* ``OPENC3_STOP_ON_STDIN_EOF`` — when set, stdin is a pipe whose write end only
  openc3-cosmos-app holds. EOF means openc3-cosmos-app asked us to stop (it closes the pipe on
  a graceful stop — the only graceful signal it has on Windows) or that it has
  exited, even if it was force-killed or crashed. Either way we shut down, so a
  host interface never outlives the app and keeps holding its device.
"""

import asyncio
import contextlib
import inspect
import json
import os
import signal
import sys
import threading
import traceback
from typing import Any

from openc3.packets.packet import Packet
from openc3.top_level import get_class_from_module
from openc3.utilities.logger import Logger
from openc3.utilities.string import filename_to_class_name, filename_to_module


def add_lib_dirs_to_path():
    """Put the synced plugin ``lib`` directories on ``sys.path``.

    openc3-cosmos-app mirrors the scope's plugin files to the host and passes the
    ``lib`` directories in ``PYTHONPATH`` so host interfaces can import custom
    interface/protocol code (e.g. a plugin's ``lib/my_interface.py``). We fold
    those directories into ``sys.path`` explicitly rather than relying on the
    interpreter picking up the inherited ``PYTHONPATH`` — that inheritance is
    not dependable when the process is launched by the GUI app, so
    ``importlib.import_module`` in :func:`build_interface` would otherwise raise
    ``ModuleNotFoundError``.
    """
    pythonpath = os.environ.get("PYTHONPATH", "")
    for entry in pythonpath.split(os.pathsep):
        if entry and entry not in sys.path:
            sys.path.insert(0, entry)


# Host interfaces dial the hub on host/<name> (distinct from the COSMOS
# bridge_interface's stream/<name>) so the hub can enforce host-side identity.
HOST_ALPN_PREFIX = "host/"

# Control channel: the host dials hostctrl/<name> to push its live InterfaceStatus
# up to COSMOS (so it shows in CmdTlmServer) and to receive connect/disconnect
# commands. Carries newline-delimited JSON, not raw device bytes.
HOSTCTRL_ALPN_PREFIX = "hostctrl/"

# How often the host pushes its status up the control channel.
STATUS_INTERVAL = 1.0

# One-byte stream primer written by the bridge_microservice (server); we strip it.
PRIME_BYTES = 1

# Size of each raw read when pumping bytes.
PUMP_CHUNK_BYTES = 65536

# Delay between reconnect attempts.
RECONNECT_DELAY = 5.0

# Data-channel readiness handshake (MUST match bridge_interface.py). After the
# data legs pair, the host sends READY (up, paired, ready) and waits for the
# COSMOS bridge_interface to reply GO before it connects the device — so we never
# touch hardware until COSMOS is connected. The bytes are consumed before raw
# device data flows, so they never mix with it.
BRIDGE_READY = b"\x01"
BRIDGE_GO = b"\x02"

# Max wait for COSMOS's GO after we send READY before giving up and parking.
HANDSHAKE_TIMEOUT = 30.0

# Device/plugin connect and disconnect methods are arbitrary synchronous code;
# bound how long the async control loop waits for either operation.
DEVICE_OPERATION_TIMEOUT = 30.0

# See the module docstring. MUST match openc3-cosmos-app's child_guard.rs.
STOP_ON_STDIN_EOF_ENV = "OPENC3_STOP_ON_STDIN_EOF"

# After a stdin-EOF stop request, exit regardless if the clean shutdown hasn't
# finished by then. Device reads run in executor threads that can block
# indefinitely, and with openc3-cosmos-app gone nothing else would ever kill us.
STOP_GRACE = 10.0


class _PipeSafeStream:
    """Wraps stdout/stderr so writing after openc3-cosmos-app (the reader) has gone away
    doesn't raise BrokenPipeError out of Logger calls mid-shutdown; output is
    silently dropped instead."""

    def __init__(self, stream):
        self._stream = stream
        self._broken = False

    def write(self, data):
        if not self._broken:
            try:
                return self._stream.write(data)
            except (OSError, ValueError):
                self._broken = True
        return len(data)

    def flush(self):
        if not self._broken:
            try:
                self._stream.flush()
            except (OSError, ValueError):
                self._broken = True

    def __getattr__(self, name):
        return getattr(self._stream, name)


def _iroh_error_detail(error):
    """Human-readable detail for an exception. iroh's IrohError keeps its message
    behind a .message() method (its str()/repr() is just the class name), so call
    it when present; otherwise fall back to str()."""
    message = getattr(error, "message", None)
    if callable(message):
        try:
            detail = message()
            if detail:
                return f"{type(error).__name__}: {detail}"
        except Exception:
            # Error-detail extraction is best effort; use str(error) below.
            pass
    return f"{type(error).__name__}: {error}"


class HostInterfaceMicroservice:
    def __init__(self) -> None:
        """Read the host microservice's configuration from the environment."""
        self.name = os.environ.get("OPENC3_MICROSERVICE_NAME", "host_interface")
        self.ticket = os.environ.get("OPENC3_BRIDGE_TICKET")
        self.channel = os.environ.get("OPENC3_BRIDGE_CHANNEL")
        # openc3-cosmos-app mints this identity and hands it over (never persisted). The
        # hub authorizes its public key, so only microservices openc3-cosmos-app spawned
        # may use the data path.
        self.secret_key = os.environ.get("OPENC3_BRIDGE_PRIVATE_KEY")
        config = json.loads(os.environ.get("OPENC3_HOST_INTERFACE") or "{}")
        self.config_params = config.get("config_params") or []
        self.options = config.get("options") or []
        # BRIDGE_PROTOCOLs to run on the host next to the device. Each entry is
        # [READ|WRITE|READ_WRITE, protocol filename/classname, params...].
        self.protocols = config.get("protocols") or []
        self.shutdown = False
        # Desired connection state, driven by COSMOS connect/disconnect commands
        # over the control channel. Starts disconnected: COSMOS is authoritative
        # and issues "connect" when its bridge_interface connects (including on
        # startup). `_connect_event`/`_disconnect_event` wake the data loop.
        self._desired_connected = False
        self._connect_event = None
        self._disconnect_event = None
        # Set to push a status line to COSMOS immediately on a state change
        # (rather than waiting up to STATUS_INTERVAL), so a park propagates fast.
        self._status_ping = None
        # The currently-connected interface, read (thread-safely enough for a
        # snapshot) by the status publisher.
        self._interface = None
        # Why the last session ended on its own (device open/IO error), reported
        # in the status so COSMOS can surface the real cause. Cleared when COSMOS
        # starts a new attempt.
        self._last_error = None
        # Counts the connect requests COSMOS has made. A session that ends only
        # parks the host if no newer request arrived while it was cleaning up.
        self._connect_requests = 0
        # Use the real COSMOS Logger, but only to stdout (openc3-cosmos-app forwards it
        # up to COSMOS). Never write to a (nonexistent) host Redis.
        Logger.no_store = True
        Logger.microservice_name = self.name

    def build_interface(self):
        """Instantiate the real interface, apply its (already secret-resolved)
        connection options, and add any BRIDGE_PROTOCOLs so they run on the host
        next to the device. Target definitions and regular PROTOCOLs are not
        applied here; those stay on the COSMOS bridge_interface."""
        # Ensure the synced plugin lib dirs are importable before we resolve the
        # interface (and protocol) classes from their modules.
        add_lib_dirs_to_path()
        klass = get_class_from_module(
            filename_to_module(self.config_params[0]),
            filename_to_class_name(self.config_params[0]),
        )
        if len(self.config_params) > 1:
            interface = klass(*self.config_params[1:])
        else:
            interface = klass()
        for option in self.options:
            interface.set_option(option[0], option[1:])
        # Add BRIDGE_PROTOCOLs exactly as InterfaceModel#build does for regular
        # PROTOCOLs: [READ|WRITE|READ_WRITE, filename/classname, params...].
        for protocol in self.protocols:
            protocol_class = get_class_from_module(
                filename_to_module(protocol[1]),
                filename_to_class_name(protocol[1]),
            )
            interface.add_protocol(protocol_class, protocol[2:], protocol[0].upper())
        return interface

    def run(self):
        if os.environ.get(STOP_ON_STDIN_EOF_ENV):
            sys.stdout = _PipeSafeStream(sys.stdout)
            sys.stderr = _PipeSafeStream(sys.stderr)
        if not self.ticket or not self.channel:
            Logger.error(f"{self.name}: OPENC3_BRIDGE_TICKET and OPENC3_BRIDGE_CHANNEL are required; exiting")
            return
        try:
            import iroh  # noqa: F401
        except ImportError as error:
            Logger.error(f"{self.name}: iroh package not installed ({error}); exiting")
            return
        try:
            asyncio.run(self._serve())
        except KeyboardInterrupt:
            # SIGINT delivered before our async handler was installed (or on a
            # loop that can't install one) — still a clean shutdown, not a crash.
            Logger.info(f"{self.name}: shutting down (interrupt)")
        except Exception:
            Logger.error(f"{self.name}: host interface crashed:\n{traceback.format_exc()}")

    async def _serve(self):
        import iroh

        loop = asyncio.get_running_loop()
        self._connect_event = asyncio.Event()
        self._disconnect_event = asyncio.Event()
        self._disconnect_event.set()  # start disconnected; COSMOS drives connect
        self._status_ping = asyncio.Event()

        # Shut down cleanly on SIGINT/SIGTERM. openc3-cosmos-app soft-stops us with
        # SIGINT when it closes; without this the default handler raises
        # KeyboardInterrupt and dumps a traceback. Instead: flip `shutdown`, wake
        # any parked loop, and set `stop` so the run loop below cancels the tasks
        # and lets their finally blocks disconnect the device / close connections.
        stop = asyncio.Event()

        def _request_stop():
            self.shutdown = True
            self._connect_event.set()
            self._disconnect_event.set()
            stop.set()

        for sig in (signal.SIGINT, signal.SIGTERM):
            # add_signal_handler is unsupported on some loops (e.g. Windows
            # Proactor); there the stdin lifeline below is the graceful route.
            with contextlib.suppress(NotImplementedError, ValueError, RuntimeError):
                loop.add_signal_handler(sig, _request_stop)

        # openc3-cosmos-app's lifeline: stop when it closes our stdin or goes away.
        if os.environ.get(STOP_ON_STDIN_EOF_ENV) and sys.stdin is not None:

            def _stdin_closed():
                Logger.info(f"{self.name}: openc3-cosmos-app closed the lifeline; shutting down")
                with contextlib.suppress(RuntimeError):  # loop already closed
                    loop.call_soon_threadsafe(_request_stop)

            threading.Thread(
                target=self._watch_stdin,
                args=(sys.stdin.buffer, _stdin_closed),
                name="openc3-cosmos-app-lifeline",
                daemon=True,
            ).start()

        # Bind with the openc3-cosmos-app-provided identity so the hub can verify us.
        # No relay by default (co-located); set OPENC3_BRIDGE_RELAY to the same
        # relay the hub uses to reach it remotely.
        relay = os.environ.get("OPENC3_BRIDGE_RELAY")
        if relay:
            opts = {"preset": iroh.preset_n0(), "relay_mode": iroh.RelayMode.custom_from_urls([relay])}
        else:
            opts = {"preset": iroh.preset_n0_disable_relay()}
        if self.secret_key:
            opts["secret_key"] = bytes.fromhex(self.secret_key)
        endpoint = await iroh.Endpoint.bind(iroh.EndpointOptions(**opts))
        addr = iroh.EndpointTicket.from_string(self.ticket).endpoint_addr()

        # Run the persistent control channel and the (gated) data channel until a
        # shutdown signal arrives (or a task exits on its own), then cancel both
        # and await them so their finally blocks run before we close the endpoint.
        control = asyncio.create_task(self._control_loop(endpoint, addr))
        data = asyncio.create_task(self._data_loop(endpoint, addr))
        stopper = asyncio.create_task(stop.wait())
        try:
            await asyncio.wait({control, data, stopper}, return_when=asyncio.FIRST_COMPLETED)
        finally:
            self.shutdown = True
            for task in (control, data, stopper):
                task.cancel()
            await asyncio.gather(control, data, stopper, return_exceptions=True)
            with contextlib.suppress(Exception):
                result = endpoint.close()
                if inspect.isawaitable(result):
                    _ = await result
        Logger.info(f"{self.name}: shut down")

    def _watch_stdin(self, stdin, on_eof):
        """Block until `stdin` reaches EOF, then arm the exit backstop and call
        `on_eof` (which requests a clean shutdown). Runs on a daemon thread."""
        with contextlib.suppress(Exception):
            while stdin.read(4096):
                pass  # openc3-cosmos-app never writes; just wait for EOF
        backstop = threading.Timer(STOP_GRACE, os._exit, args=(0,))
        backstop.daemon = True
        backstop.start()
        on_eof()

    def _new_connect_request(self) -> None:
        """Start a new connect request: count it and clear the last one's error."""
        self._last_error = None
        self._connect_requests += 1

    def _set_desired(self, connected: bool) -> None:
        """Set the state the host drives toward and report it to COSMOS.

        Accepting a new attempt (connected=True) clears the last error, so COSMOS
        only sees errors from the current attempt, and counts the request.

        Args:
            connected: True when COSMOS wants the device connected.
        """
        if connected == self._desired_connected:
            return
        self._desired_connected = connected
        if connected:
            self._new_connect_request()
            self._connect_event.set()
            self._disconnect_event.clear()
        else:
            self._disconnect_event.set()
            self._connect_event.clear()
        # Report the new desired state to COSMOS right away. This is what lets a
        # park (e.g. the device failed to open, as with a missing USB HID device)
        # reach the bridge_interface even though the device never connected.
        if self._status_ping is not None:
            self._status_ping.set()

    # ------------------------------------------------------------------ control
    async def _control_loop(self, endpoint, addr):
        """Persistent control channel: push status up, receive commands down.

        Independent of the data connection so COSMOS can (re)connect the host
        device at any time. Reconnects on drop."""
        alpn = f"{HOSTCTRL_ALPN_PREFIX}{self.channel}".encode()
        while not self.shutdown:
            connection = None
            tasks = set()
            try:
                connection = await endpoint.connect(addr, alpn)
                bi = await connection.accept_bi()  # hub opens+primes
                send = bi.send()
                recv = bi.recv()
                await recv.read(PRIME_BYTES)
                tasks = {
                    asyncio.create_task(self._read_commands(recv)),
                    asyncio.create_task(self._send_status(send)),
                }
                done, _ = await asyncio.wait(tasks, return_when=asyncio.FIRST_COMPLETED)
                # The channel dropping (e.g. the connection closed at shutdown)
                # ends a task with an error, which only matters while running
                for task in done:
                    if not task.cancelled() and task.exception() is not None and not self.shutdown:
                        Logger.warn(f"{self.name}: control channel error: {_iroh_error_detail(task.exception())}")
            except Exception as error:
                if not self.shutdown:
                    Logger.warn(f"{self.name}: control channel error: {_iroh_error_detail(error)}")
            finally:
                # Collect both tasks so neither leaves an unretrieved exception
                for task in tasks:
                    task.cancel()
                if tasks:
                    await asyncio.gather(*tasks, return_exceptions=True)
                if connection is not None:
                    with contextlib.suppress(Exception):
                        result = connection.close()
                        if inspect.isawaitable(result):
                            _ = await result
            if not self.shutdown:
                await asyncio.sleep(RECONNECT_DELAY)

    async def _read_commands(self, recv: Any) -> None:
        """Read newline-delimited JSON commands (connect/disconnect) from COSMOS.

        Each read is coalesced to its NET final desired state: on reconnect after
        the app has been closed a while, COSMOS's cycling can leave a backlog of
        stale connect/disconnect commands buffered on the (parked) control channel
        that all flush at once. Acting on each would thrash the device and spam the
        log, so we apply only the last command in the batch, and only when it
        actually changes our desired state. One exception: a batch that ends with
        a connect after a disconnect, while we already want to be connected, counts
        as a new connect request without interrupting the current session, so a
        session that is still closing doesn't park that retry.

        Args:
            recv: The control channel's Iroh recv stream.
        """
        buffer = b""
        while not self.shutdown:
            data = await recv.read(PUMP_CHUNK_BYTES)
            if not data:  # control stream closed
                break
            buffer += bytes(data)
            desired = None
            restart = False  # a connect that follows a disconnect in this batch
            while b"\n" in buffer:
                line, buffer = buffer.split(b"\n", 1)
                line = line.strip()
                if not line:
                    continue
                try:
                    msg = json.loads(line)
                except ValueError:
                    continue
                cmd = msg.get("cmd")
                if cmd == "connect":
                    restart = restart or desired is False
                    desired = True
                elif cmd == "disconnect":
                    desired = False
            if desired is not None and desired != self._desired_connected:
                Logger.info(f"{self.name}: COSMOS requested {'connect' if desired else 'disconnect'}")
                self._set_desired(desired)
            elif desired and restart:
                # Already desired=True, but COSMOS disconnected and asked again
                # (e.g. retrying a failed open while the device is still closing).
                # Count it as a new request without interrupting the session.
                self._new_connect_request()
                if self._status_ping is not None:
                    self._status_ping.set()  # report the cleared error promptly

    async def _send_status(self, send):
        """Push the interface's live status up to COSMOS: immediately on a state
        change (via `_status_ping`) and at least every STATUS_INTERVAL as a
        heartbeat."""
        while not self.shutdown:
            self._status_ping.clear()
            line = (json.dumps({"type": "status", "status": self._status_snapshot()}) + "\n").encode()
            await send.write_all(line)
            with contextlib.suppress(asyncio.TimeoutError):
                await asyncio.wait_for(self._status_ping.wait(), timeout=STATUS_INTERVAL)

    def _status_snapshot(self) -> dict[str, Any]:
        """Return a JSON-able snapshot of the host interface's status.

        `desired` is the state the host is driving toward (True once it accepts
        COSMOS's connect, False once it parks). COSMOS uses the True->False
        transition to detect a host self-disconnect even when the device never
        opened. While no device is connected, `error` holds why the current
        attempt's session ended, until COSMOS starts the next attempt.

        Returns:
            The status, with `name`, `state` and `desired`, plus `error` when set.
        """
        interface = self._interface
        if interface is not None:
            try:
                status = interface.as_json()
            except Exception:
                status = {}
            status["name"] = self.name
            # Reflect the desired/connection state the host is actually in.
            status["state"] = "CONNECTED" if interface.connected() else "DISCONNECTED"
            status["desired"] = self._desired_connected
            with contextlib.suppress(Exception):
                status["connection_string"] = interface.connection_string()
            return status
        status = {"name": self.name, "state": "DISCONNECTED", "desired": self._desired_connected}
        if self._last_error:
            status["error"] = self._last_error
        return status

    # --------------------------------------------------------------------- data
    async def _data_loop(self, endpoint: Any, addr: Any) -> None:
        """Bridge the device to COSMOS while COSMOS wants us connected.

        Ordering matters: we pair the data tunnel and complete the READY/GO
        handshake with the COSMOS bridge_interface BEFORE connecting the device,
        so the device is only ever opened once COSMOS is connected (req 2). We do
        NOT auto-reconnect: whatever ends a session (a requested disconnect, the
        tunnel dropping, or a device error) parks us until COSMOS issues a fresh
        connect. COSMOS is authoritative — it detects the bridge_interface
        disconnect and re-commands us if it wants us back (req 5).

        Args:
            endpoint: This host's Iroh endpoint.
            addr: The COSMOS bridge's Iroh endpoint address.
        """
        alpn = f"{HOST_ALPN_PREFIX}{self.channel}".encode()
        while not self.shutdown:
            await self._connect_event.wait()  # wait until COSMOS requests connect
            if self.shutdown:
                break
            session_request = self._connect_requests
            interface = None
            connection = None
            tasks = set()
            try:
                # 1. Pair the data tunnel first — no hardware touched yet.
                connection = await endpoint.connect(addr, alpn)
                # bridge_microservice (server) opens+primes the bi-stream; accept
                # it and strip the primer.
                bi = await connection.accept_bi()
                send = bi.send()
                recv = bi.recv()
                await recv.read(PRIME_BYTES)
                # 2. Tell COSMOS we are up, paired, and ready (req 1).
                await send.write_all(BRIDGE_READY)
                # 3. Wait for COSMOS to confirm it is connected before we open the
                #    device. COSMOS is authoritative on connection order (req 2).
                go = await asyncio.wait_for(self._read_exact(recv, len(BRIDGE_GO)), timeout=HANDSHAKE_TIMEOUT)
                if go != BRIDGE_GO:
                    raise RuntimeError(f"unexpected bridge handshake {go!r}")
                Logger.info(f"{self.name}: bridged to COSMOS on {alpn.decode()}")

                # 4. Now connect the device and start pumping raw bytes.
                interface = self.build_interface()
                await self._run_device_operation(interface.connect, "connect")
                self._interface = interface
                Logger.info(f"{self.name}: connected {interface.connection_string()}")
                self._status_ping.set()  # report CONNECTED promptly

                loop = asyncio.get_event_loop()
                pumps = {
                    asyncio.create_task(self._device_to_bridge(loop, interface, send)),
                    asyncio.create_task(self._bridge_to_device(loop, interface, recv)),
                }
                # Also break out promptly if COSMOS requests a disconnect.
                disconnect_event = self._disconnect_event
                if disconnect_event is None:  # created by run() before this loop
                    raise RuntimeError("disconnect event not created")
                tasks = pumps | {asyncio.create_task(disconnect_event.wait())}
                done, _ = await asyncio.wait(tasks, return_when=asyncio.FIRST_COMPLETED)
                for task in done & pumps:
                    if not task.cancelled() and task.exception() is not None and not self.shutdown:
                        self._record_error(task.exception(), session_request)
            except Exception as error:
                if not self.shutdown:
                    self._record_error(error, session_request)
            finally:
                # Collect the tasks so none leaves an unretrieved exception
                for task in tasks:
                    task.cancel()
                if tasks:
                    await asyncio.gather(*tasks, return_exceptions=True)
                self._interface = None
                if interface is not None:
                    try:
                        await self._run_device_operation(interface.disconnect, "disconnect")
                    except Exception as error:
                        Logger.warn(f"{self.name}: device disconnect failed: {_iroh_error_detail(error)}")
                if connection is not None:
                    with contextlib.suppress(Exception):
                        result = connection.close()
                        if inspect.isawaitable(result):
                            _ = await result
            # Never auto-reconnect (req 5). Park (clear the connect event) until
            # COSMOS issues a fresh connect over the control channel. This holds
            # whether the session ended from a requested disconnect, a dropped
            # tunnel, or a device error — COSMOS drives every (re)connection.
            # COSMOS hears of a failure before the device finishes closing, so it
            # may already have asked again. Leave that newer request in place; the
            # loop starts it next.
            if self._connect_requests == session_request:
                self._set_desired(False)

    def _record_error(self, error: BaseException | None, session_request: int) -> None:
        """Log why a session ended and report it to COSMOS right away.

        The status goes out before the device is closed, so COSMOS sees a failed
        open even when closing the device takes longer than it waits. A session
        that COSMOS has already replaced with a newer connect request is only
        logged, so its failure isn't reported as the newer request's result.

        Args:
            error: The exception that ended the session.
            session_request: The connect request the session was started for.
        """
        detail = _iroh_error_detail(error)
        Logger.error(f"{self.name}: bridge error: {detail}")
        if session_request != self._connect_requests:
            return
        self._last_error = detail
        if self._status_ping is not None:
            self._status_ping.set()

    async def _run_device_operation(self, operation, name):
        """Run blocking device/plugin lifecycle code away from the event loop."""
        loop = asyncio.get_running_loop()
        try:
            return await asyncio.wait_for(
                loop.run_in_executor(None, operation),
                timeout=DEVICE_OPERATION_TIMEOUT,
            )
        except asyncio.TimeoutError as error:
            raise TimeoutError(
                f"{self.name}: device {name} timed out after {DEVICE_OPERATION_TIMEOUT:g} seconds"
            ) from error

    async def _read_exact(self, recv, n):
        """Read exactly n bytes from an Iroh recv stream (for the fixed-size
        handshake). read(k) returns at most k bytes, so this never over-reads
        into the raw device data that follows."""
        buf = b""
        while len(buf) < n:
            chunk = await recv.read(n - len(buf))
            if not chunk:
                raise RuntimeError(f"{self.name}: bridge stream closed during handshake")
            buf += bytes(chunk)
        return buf

    async def _device_to_bridge(self, loop, interface, send):
        """Read from the device and forward to COSMOS. With BRIDGE_PROTOCOLs the
        interface's protocol-aware read() runs here (so read protocols process
        the bytes next to the device) and the resulting packet buffer is tunneled;
        otherwise raw bytes pass through unchanged."""
        while not self.shutdown:
            if self.protocols:
                packet = await loop.run_in_executor(None, interface.read)
                if packet is None:  # interface/protocol requested disconnect
                    break
                data = packet.buffer
            else:
                data, _extra = await loop.run_in_executor(None, interface.read_interface)
                if data is None:  # interface requested disconnect
                    break
            await send.write_all(bytes(data))
        with contextlib.suppress(Exception):
            await send.finish()

    async def _bridge_to_device(self, loop, interface, recv):
        """Read bytes from COSMOS and write them to the device. With
        BRIDGE_PROTOCOLs the bytes are wrapped in a packet and sent through the
        interface's protocol-aware write() so write protocols run here; otherwise
        they are written raw."""
        while not self.shutdown:
            data = await recv.read(PUMP_CHUNK_BYTES)
            if not data:  # stream closed
                break
            if self.protocols:
                packet = Packet(None, None, "BIG_ENDIAN", None, bytes(data))
                await loop.run_in_executor(None, interface.write, packet)
            else:
                await loop.run_in_executor(None, interface.write_interface, bytes(data))


if __name__ == "__main__":
    HostInterfaceMicroservice().run()
