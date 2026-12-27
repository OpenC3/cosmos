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

import threading
import time
from typing import Any

from openc3.streams.stream import Stream


# Not a dependency of COSMOS. Imported here instead of on first use, because on macOS hidapi
# crashes Python on exit if it is first imported on another thread.
try:
    import hid  # ty: ignore[import-not-found]
except ImportError:
    hid = None


class HidStream(Stream):
    """Reads and writes the reports of a HID device, such as a game controller or a keypad.

    Every read returns exactly one input report. If the device uses report IDs, the first byte is the ID.

    Requires the hidapi Python package, which a plugin has to list in its requirements.txt or pyproject.toml.
    """

    # More than any device sends. hidapi returns the actual size of the report.
    MAX_REPORT_SIZE = 4096
    # Seconds that a read waits at a time, which is also how long disconnect may have to wait
    POLL_INTERVAL = 0.25

    def __init__(
        self,
        vendor_id: int,
        product_id: int,
        serial_number: str | None = None,
        read_timeout: float | None = None,
        repeat_report_id: int | None = None,
        repeat_interval: float = 1.0,
    ) -> None:
        """Creates a stream. The device is opened by connect.

        Args:
            vendor_id: USB vendor ID of the device.
            product_id: USB product ID of the device.
            serial_number: Serial number of the device. None uses the first one found.
            read_timeout: Seconds to wait before aborting a read. None waits for as long as it takes.
            repeat_report_id: Input report to return again if the device doesn't send it, for devices which only
                send changes. 0 if the device doesn't use report IDs. None doesn't repeat anything.
            repeat_interval: Seconds without the report before it is returned again.
        """
        super().__init__()
        self.vendor_id = vendor_id
        self.product_id = product_id
        self.serial_number = serial_number
        self.read_timeout = read_timeout
        self.repeat_report_id = repeat_report_id
        self.repeat_interval = repeat_interval
        self.handle = None
        self._last_report = b""
        self._last_time = 0.0
        # hidapi doesn't support closing a device while it's in use. Reads have their
        # own lock because the read thread of a silent device is in a read nearly all
        # the time, and writes shouldn't wait for it.
        self._read_lock = threading.Lock()
        self._write_lock = threading.Lock()

    def connect(self) -> None:
        """Opens the device.

        Raises:
            RuntimeError: The device wasn't found, can't be opened, or hidapi isn't installed.
        """
        if hid is None:
            raise RuntimeError("The hidapi Python package is not installed")
        name = f"HID device {self.vendor_id:04X}:{self.product_id:04X} {self.serial_number or ''}".rstrip()
        device = self.find_device(hid.enumerate(self.vendor_id, self.product_id))
        if device is None:
            raise RuntimeError(f"{name} not found")
        handle = hid.device()
        try:
            handle.open_path(device["path"])
        except OSError as error:
            raise RuntimeError(f"{name} can't be opened. Another program may be using it.") from error
        self._last_time = time.monotonic()
        if self.repeat_report_id is not None:
            self._last_report = self._current_report(handle, self.repeat_report_id)
            # So it is returned by the first read
            self._last_time -= self.repeat_interval
        self.handle = handle

    def find_device(self, devices: list[dict[str, Any]]) -> dict[str, Any] | None:
        """Chooses the device to open. Subclasses can override this to recognize a device in other ways.

        Args:
            devices: Devices with the vendor and product ID, as returned by hid.enumerate.

        Returns:
            The device, or None if it isn't there.
        """
        for device in devices:
            if not self.serial_number or device["serial_number"] == self.serial_number:
                return device
        return None

    def connected(self) -> bool:
        """Tells whether the device is open.

        Returns:
            Whether the device is open.
        """
        return self.handle is not None

    def disconnect(self) -> None:
        """Closes the device. Streams can't be reconnected and must be recreated."""
        handle, self.handle = self.handle, None
        if handle is not None:
            with self._read_lock, self._write_lock:
                handle.close()

    def read(self) -> bytes:
        """Waits for the next input report.

        Returns:
            The report, or an empty string once disconnected.

        Raises:
            TimeoutError: The device sent nothing for the read timeout.
            OSError: The device is gone.
        """
        start = time.monotonic()
        while self.connected():
            if self._last_report and time.monotonic() - self._last_time >= self.repeat_interval:
                self._last_time = time.monotonic()
                return self._last_report
            data = self._read(self.POLL_INTERVAL)
            if data:
                return data
            if self.read_timeout is not None and time.monotonic() - start >= self.read_timeout:
                raise TimeoutError("Read Timeout")
        return b""

    def read_nonblock(self) -> bytes:
        """Reads without waiting.

        Returns:
            The next input report, or an empty string if there is none.
        """
        return self._read(0)

    def write(self, data: bytes) -> None:
        """Sends one output report.

        Args:
            data: The report. It starts with the report ID, which is 0 if the device doesn't use them.

        Raises:
            RuntimeError: The device isn't open or didn't accept the report.
        """
        with self._write_lock:
            handle = self._open_handle()
            # Windows pads the data to the device's longest report, so a successful write can return more than len(data)
            if handle.write(data) < 0:
                raise RuntimeError(f"HID write failed: {handle.error()}")

    def get_feature_report(self, report_id: int, size: int = MAX_REPORT_SIZE) -> bytes:
        """Requests a feature report from the device.

        Args:
            report_id: ID of the report, or 0 if the device doesn't use them.
            size: Largest size of the report, including the ID.

        Returns:
            The report, which starts with its ID.

        Raises:
            RuntimeError: The device isn't open.
            OSError: The device didn't return the report.
        """
        with self._write_lock:
            return bytes(self._open_handle().get_feature_report(report_id, size))

    def _open_handle(self) -> Any:
        handle = self.handle
        if handle is None:
            raise RuntimeError("HID device is not connected")
        return handle

    # Returns an empty string if nothing arrived in time or if disconnected
    def _read(self, seconds: float) -> bytes:
        with self._read_lock:
            handle = self.handle
            if handle is None:
                return b""
            # hidapi waits forever if the timeout is 0
            data = bytes(handle.read(self.MAX_REPORT_SIZE, max(1, int(seconds * 1000))))
        if data and self.repeat_report_id is not None and self.repeat_report_id in (0, data[0]):
            self._last_report = data
            self._last_time = time.monotonic()
        return data

    # Shows the state of a device which is silent from the start. Not every device supports this.
    def _current_report(self, handle: Any, report_id: int) -> bytes:
        try:
            report = bytes(handle.get_input_report(report_id, self.MAX_REPORT_SIZE))
        except OSError:
            return b""
        # Only here, the report starts with a 0 if the device doesn't use report IDs
        return report[1:] if report_id == 0 else report
