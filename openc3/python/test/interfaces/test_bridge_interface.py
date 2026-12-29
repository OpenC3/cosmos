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

import asyncio
import json
import sys
import unittest
from unittest.mock import AsyncMock, Mock, patch

from openc3.interfaces.bridge_interface import BridgeInterface
from test.test_helper import mock_redis


class TrackingBridgeInterface(BridgeInterface):
    def _stop_failed_startup(self):
        self.failed_thread = self._thread
        super()._stop_failed_startup()


class TestBridgeInterface(unittest.TestCase):
    def setUp(self):
        mock_redis(self)

    def test_failed_startup_stops_its_event_loop_thread(self):
        interface = TrackingBridgeInterface("BRIDGE")
        model = Mock(ticket="ticket")

        with (
            patch("openc3.interfaces.bridge_interface.BridgeModel.get_model", return_value=model),
            patch.object(interface, "_startup", AsyncMock(side_effect=RuntimeError("bind failed"))),
            self.assertRaisesRegex(RuntimeError, "bind failed"),
        ):
            interface.connect()

        self.assertFalse(interface.failed_thread.is_alive())
        self.assertIsNone(interface._loop)
        self.assertIsNone(interface._thread)
        self.assertFalse(interface._started)

    def test_resets_host_attempt_before_sending_connect_command(self):
        interface = BridgeInterface("BRIDGE")
        interface._started = True
        interface._loop = object()
        interface._host_attempt_seen = True
        observed = []

        def send_command(_command):
            observed.append(interface._host_attempt_seen)
            # Simulate desired=True status arriving immediately after the command.
            interface._host_attempt_seen = True

        def run_coroutine(coroutine, _loop):
            self.assertTrue(interface._host_attempt_seen)
            coroutine.close()
            future = Mock()
            future.result.return_value = None
            return future

        with (
            patch("openc3.interfaces.bridge_interface.BridgeModel.get_model", return_value=Mock(ticket="ticket")),
            patch.object(interface, "_send_command", side_effect=send_command),
            patch("openc3.interfaces.bridge_interface.asyncio.run_coroutine_threadsafe", side_effect=run_coroutine),
        ):
            interface.connect()

        self.assertEqual(observed, [False])
        self.assertTrue(interface._host_attempt_seen)

    def test_startup_configures_custom_relay(self):
        interface = BridgeInterface("BRIDGE")
        interface.name = "INTERFACE"
        interface._scope = "DEFAULT"

        class FakeKey:
            @classmethod
            def generate(cls):
                return cls()

            @classmethod
            def from_bytes(cls, _value):
                return cls()

            def to_bytes(self):
                return b"s" * 32

            def public(self):
                return self

        class FakeEndpointOptions:
            def __init__(self, **options):
                self.options = options

        endpoint = object()
        fake_iroh = Mock()
        fake_iroh.SecretKey = FakeKey
        fake_iroh.EndpointOptions = FakeEndpointOptions
        fake_iroh.Endpoint.bind = AsyncMock(return_value=endpoint)
        fake_iroh.RelayMode.custom_from_urls.return_value = "custom-relay"

        with (
            patch.dict(sys.modules, {"iroh": fake_iroh}),
            patch.dict("os.environ", {"OPENC3_BRIDGE_RELAY": "https://relay.example"}),
            patch("openc3.interfaces.bridge_interface.BridgeInterfaceModel"),
        ):
            asyncio.run(interface._startup())

        options = fake_iroh.Endpoint.bind.await_args.args[0].options
        self.assertEqual(options["relay_mode"], "custom-relay")
        fake_iroh.RelayMode.custom_from_urls.assert_called_once_with(["https://relay.example"])
        self.assertIs(interface._endpoint, endpoint)
        self.assertIsInstance(interface._ctrl_task, asyncio.Task)


class TestBridgeInterfaceDeviceOpen(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        mock_redis(self)
        self.interface = BridgeInterface("BRIDGE")
        self.interface.name = "INT"
        self.interface._loop = asyncio.get_running_loop()
        self.interface._host_status_event = asyncio.Event()

    def host_status(self, desired, state="DISCONNECTED", **extra):
        """Deliver a host status line through the control-channel reader."""
        line = json.dumps({"type": "status", "status": {"state": state, "desired": desired, **extra}})

        class Recv:
            def __init__(self):
                self.chunks = [line.encode() + b"\n", b""]

            async def read(self, _n):
                return self.chunks.pop(0)

        return self.interface._ctrl_read_status(Recv())

    async def test_returns_once_the_host_reports_the_device_open(self):
        self.interface.device_open_timeout = 5.0
        wait = asyncio.create_task(self.interface._await_device_open())
        await self.host_status(True)
        await asyncio.sleep(0)
        self.assertFalse(wait.done())
        await self.host_status(True, "CONNECTED")
        await asyncio.wait_for(wait, 1)

    async def test_raises_with_the_host_error_when_the_open_fails(self):
        self.interface.device_open_timeout = 5.0
        wait = asyncio.create_task(self.interface._await_device_open())
        await self.host_status(True)
        await self.host_status(False, error="ImportError: no module named hid")
        with self.assertRaisesRegex(RuntimeError, "host failed to open device: ImportError: no module named hid"):
            await asyncio.wait_for(wait, 1)
        # Not connected yet, so the control reader must not treat this as a drop
        self.assertFalse(self.interface._connected)

    async def test_raises_when_the_host_reports_an_error_before_it_parks(self):
        # The host reports the open failure before closing the device, so a slow
        # close (desired still True) must not leave connect() reporting CONNECTED
        self.interface.device_open_timeout = 5.0
        wait = asyncio.create_task(self.interface._await_device_open())
        await self.host_status(True)
        await self.host_status(True, error="OSError: no such port")
        with self.assertRaisesRegex(RuntimeError, "host failed to open device: OSError: no such port"):
            await asyncio.wait_for(wait, 1)

    async def test_stale_parked_status_is_not_a_failure_and_slow_opens_fall_back(self):
        self.interface.device_open_timeout = 0.05
        # Parked status from before the host accepted this attempt
        await self.host_status(False, error="old error")
        self.interface._host_attempt_seen = False
        await asyncio.wait_for(self.interface._await_device_open(), 1)

    async def test_zero_timeout_skips_the_wait(self):
        self.interface.set_option("DEVICE_OPEN_TIMEOUT", ["0"])
        self.assertEqual(self.interface.device_open_timeout, 0.0)
        self.interface._host_attempt_seen = True
        self.interface._host_status = {"state": "DISCONNECTED", "desired": False}
        await asyncio.wait_for(self.interface._await_device_open(), 1)

    def test_device_open_timeout_option(self):
        self.interface.set_option("device_open_timeout", ["4.5"])
        self.assertEqual(self.interface.device_open_timeout, 4.5)


if __name__ == "__main__":
    unittest.main()
