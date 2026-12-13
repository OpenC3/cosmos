# Copyright 2026 OpenC3, Inc.
# All Rights Reserved.

import asyncio
import io
import threading
import unittest
from unittest.mock import AsyncMock, Mock, patch

from openc3.microservices.host_interface_microservice import BRIDGE_GO, HostInterfaceMicroservice, _PipeSafeStream


class TestHostInterfaceMicroservice(unittest.IsolatedAsyncioTestCase):
    async def test_device_operation_times_out_without_blocking_event_loop(self):
        service = HostInterfaceMicroservice.__new__(HostInterfaceMicroservice)
        service.name = "HOST"
        release = threading.Event()
        timer_fired = False

        async def mark_timer():
            nonlocal timer_fired
            await asyncio.sleep(0)
            timer_fired = True

        timer = asyncio.create_task(mark_timer())
        try:
            with (
                patch("openc3.microservices.host_interface_microservice.DEVICE_OPERATION_TIMEOUT", 0.01),
                self.assertRaisesRegex(TimeoutError, "device connect timed out"),
            ):
                await service._run_device_operation(release.wait, "connect")
        finally:
            release.set()
        await timer
        self.assertTrue(timer_fired)

    async def test_status_reports_the_failure_until_the_next_attempt(self):
        service = HostInterfaceMicroservice.__new__(HostInterfaceMicroservice)
        service.name = "HOST"
        service._interface = None
        service._desired_connected = False
        service._last_error = None
        service._connect_requests = 0
        service._connect_event = asyncio.Event()
        service._disconnect_event = asyncio.Event()
        service._status_ping = asyncio.Event()

        service._set_desired(True)
        self.assertNotIn("error", service._status_snapshot())
        service._last_error = "RuntimeError: no device"
        service._set_desired(False)
        status = service._status_snapshot()
        self.assertEqual(status["state"], "DISCONNECTED")
        self.assertFalse(status["desired"])
        self.assertEqual(status["error"], "RuntimeError: no device")
        # COSMOS's next attempt clears the stale error
        service._set_desired(True)
        self.assertNotIn("error", service._status_snapshot())

    def _failing_session(self):
        """A host whose device fails to open and then closes slowly.

        Returns:
            The service, the endpoint for `_data_loop`, the mock interface, and
            the events set when the close starts and that let it finish.
        """
        service = HostInterfaceMicroservice.__new__(HostInterfaceMicroservice)
        service.name = "HOST"
        service.channel = "HOST"
        service.shutdown = False
        service._interface = None
        service._desired_connected = True
        service._last_error = None
        service._connect_requests = 1
        service._connect_event = asyncio.Event()
        service._connect_event.set()
        service._disconnect_event = asyncio.Event()
        service._status_ping = asyncio.Event()

        close_started = threading.Event()
        release_close = threading.Event()

        def slow_disconnect():
            close_started.set()
            release_close.wait(5)

        interface = Mock()
        interface.connect.side_effect = OSError("no such port")
        interface.disconnect.side_effect = slow_disconnect
        service.build_interface = Mock(return_value=interface)
        service._read_exact = AsyncMock(return_value=BRIDGE_GO)

        bi = Mock()
        bi.send.return_value = Mock(write_all=AsyncMock())
        bi.recv.return_value = Mock(read=AsyncMock(return_value=b"\x00"))
        connection = Mock(accept_bi=AsyncMock(return_value=bi), close=Mock(return_value=None))
        endpoint = Mock(connect=AsyncMock(return_value=connection))
        return service, endpoint, interface, close_started, release_close

    @staticmethod
    async def _wait_for(condition):
        for _ in range(200):
            if condition():
                return True
            await asyncio.sleep(0.01)
        return False

    @staticmethod
    async def _stop(loop_task, *blocked):
        """Cancel the data loop, then release the device calls it left blocked.

        The loop is stopped first: on Python 3.11 a cancel that arrives as a
        device call finishes can be lost, and the loop would then wait forever
        for the next connect request.
        """
        loop_task.cancel()
        await asyncio.gather(loop_task, return_exceptions=True)
        for event in blocked:
            event.set()

    async def test_reports_a_failed_open_before_a_slow_device_close_finishes(self):
        service, endpoint, _interface, close_started, release_close = self._failing_session()
        loop_task = asyncio.create_task(service._data_loop(endpoint, "addr"))
        try:
            self.assertTrue(await self._wait_for(close_started.is_set))
            # The device is still closing, yet COSMOS has already been sent the
            # failure while the host is still desired=True
            self.assertTrue(service._status_ping.is_set())
            status = service._status_snapshot()
            self.assertTrue(status["desired"])
            self.assertEqual(status["state"], "DISCONNECTED")
            self.assertEqual(status["error"], "OSError: no such port")
        finally:
            await self._stop(loop_task, release_close)

    async def test_a_connect_requested_during_a_slow_close_still_starts(self):
        service, endpoint, _interface, close_started, release_close = self._failing_session()
        loop_task = asyncio.create_task(service._data_loop(endpoint, "addr"))
        try:
            self.assertTrue(await self._wait_for(close_started.is_set))
            # COSMOS saw the failure, disconnected and asked again, all before the
            # old device finished closing
            service._set_desired(False)
            service._set_desired(True)
            close_started.clear()
            release_close.set()
            # The old session's cleanup must not park the new request: the loop
            # starts it, opening the device a second time
            self.assertTrue(await self._wait_for(lambda: service.build_interface.call_count >= 2))
        finally:
            await self._stop(loop_task, release_close)

    async def test_a_disconnect_and_connect_in_one_read_is_a_new_request(self):
        service, _endpoint, _interface, _close_started, _release_close = self._failing_session()
        service._last_error = "OSError: no such port"
        chunks = [b'{"cmd": "disconnect"}\n{"cmd": "connect"}\n', b""]

        class Recv:
            async def read(self, _size):
                return chunks.pop(0)

        await service._read_commands(Recv())
        # Still desired=True and not interrupted, but counted as a new request
        # with the old error cleared
        self.assertTrue(service._desired_connected)
        self.assertFalse(service._disconnect_event.is_set())
        self.assertEqual(service._connect_requests, 2)
        self.assertNotIn("error", service._status_snapshot())

    async def test_an_old_sessions_failure_is_not_reported_for_a_newer_request(self):
        service, endpoint, interface, _close_started, release_close = self._failing_session()
        release_close.set()
        open_started = threading.Event()
        release_open = threading.Event()
        hold_newer_open = threading.Event()
        opens = []

        def slow_failing_open():
            opens.append(1)
            if len(opens) > 1:
                hold_newer_open.wait(5)  # the newer session's open is still going
                return
            open_started.set()
            release_open.wait(5)
            raise OSError("no such port")

        interface.connect.side_effect = slow_failing_open
        loop_task = asyncio.create_task(service._data_loop(endpoint, "addr"))
        try:
            self.assertTrue(await self._wait_for(open_started.is_set))
            # COSMOS gave up waiting, disconnected and asked again while the old
            # open was still running
            service._set_desired(False)
            service._set_desired(True)
            service._status_ping.clear()
            release_open.set()
            self.assertTrue(await self._wait_for(lambda: service.build_interface.call_count >= 2))
            # The old failure was only logged: the newer request's status doesn't
            # carry it
            self.assertNotIn("error", service._status_snapshot())
        finally:
            await self._stop(loop_task, release_open, hold_newer_open)

    def _control_service(self):
        service = HostInterfaceMicroservice.__new__(HostInterfaceMicroservice)
        service.name = "HOST"
        service.channel = "HOST"
        service.shutdown = False
        service._interface = None
        service._desired_connected = False
        service._connect_requests = 0
        service._status_ping = asyncio.Event()
        return service

    @staticmethod
    def _endpoint(read):
        class Recv:
            reads = 0

            async def read(self, size):
                self.reads += 1
                if self.reads == 1:
                    return b"\0"  # the hub's prime
                return await read()

        class Send:
            async def write_all(self, data):
                pass

        class Bi:
            def send(self):
                return Send()

            def recv(self):
                return Recv()

        class Connection:
            async def accept_bi(self):
                return Bi()

            def close(self):
                pass

        class Endpoint:
            async def connect(self, addr, alpn):
                return Connection()

        return Endpoint()

    async def test_control_channel_dropped_at_shutdown_is_not_an_error(self):
        service = self._control_service()

        async def read():
            # Shutting down closes the connection under the pending read
            service.shutdown = True
            raise RuntimeError("ConnectionLost(LocallyClosed)")

        with patch("openc3.microservices.host_interface_microservice.Logger") as logger:
            await asyncio.wait_for(service._control_loop(self._endpoint(read), "addr"), 2)
        logger.warn.assert_not_called()
        self.assertEqual(asyncio.all_tasks(), {asyncio.current_task()})

    async def test_cancelled_control_channel_leaves_no_tasks_running(self):
        service = self._control_service()
        reading = asyncio.Event()

        async def read():
            reading.set()
            await asyncio.Event().wait()

        control = asyncio.create_task(service._control_loop(self._endpoint(read), "addr"))
        await asyncio.wait_for(reading.wait(), 2)
        control.cancel()
        with self.assertRaises(asyncio.CancelledError):
            await control
        # The reader and status writer are stopped with it, rather than left to
        # fail unobserved when the connection closes
        self.assertEqual(asyncio.all_tasks(), {asyncio.current_task()})


class TestStdinLifeline(unittest.TestCase):
    def test_eof_requests_stop_and_arms_exit_backstop(self):
        service = HostInterfaceMicroservice.__new__(HostInterfaceMicroservice)
        service.name = "HOST"
        stopped = threading.Event()
        exited = threading.Event()
        with (
            patch("openc3.microservices.host_interface_microservice.STOP_GRACE", 0.01),
            patch(
                "openc3.microservices.host_interface_microservice.os._exit",
                side_effect=lambda code: exited.set(),
            ),
        ):
            # Data before EOF is ignored; EOF triggers the stop.
            service._watch_stdin(io.BytesIO(b"ignored"), stopped.set)
            self.assertTrue(stopped.is_set())
            self.assertTrue(exited.wait(2), "backstop should force an exit after STOP_GRACE")

    def test_pipe_safe_stream_swallows_broken_pipe(self):
        class Broken:
            def write(self, data):
                raise BrokenPipeError()

            def flush(self):
                raise BrokenPipeError()

        stream = _PipeSafeStream(Broken())
        self.assertEqual(stream.write("x"), 1)
        stream.flush()
        self.assertEqual(stream.write("more"), 4)

    def test_pipe_safe_stream_passes_through(self):
        target = io.StringIO()
        stream = _PipeSafeStream(target)
        stream.write("hello")
        stream.flush()
        self.assertEqual(target.getvalue(), "hello")


if __name__ == "__main__":
    unittest.main()
