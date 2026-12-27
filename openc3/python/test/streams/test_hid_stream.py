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
import unittest
from unittest.mock import Mock, patch

from openc3.streams import hid_stream
from openc3.streams.hid_stream import HidStream


ONE = {"serial_number": "111", "path": b"one"}
TWO = {"serial_number": "222", "path": b"two"}
STATE = b"\x01\x10"
PRESSED = b"\x01\x11"
BATTERY = b"\x04\x87"


class FakeDevice:
    """Behaves like an opened hid.device: reads wait, and a timeout of 0 waits forever"""

    def __init__(self, reports=(), current=None):
        self.reports: list[bytes | Exception] = list(reports)
        self.current = current
        self.requested = []
        self.path = None
        self.reading = threading.Event()
        self.closed = False
        self.closed_while_reading = False
        self.using = threading.Event()
        self.use_time = 0.0
        self.closed_while_using = False
        self.written = []
        self.write_result = None

    def open_path(self, path):
        self.path = path

    def read(self, _max_length, timeout_ms=0):
        if timeout_ms <= 0:
            raise AssertionError("This would wait forever")
        if self.reports:
            report = self.reports.pop(0)
            if isinstance(report, Exception):
                raise report
            return list(report)
        self.reading.set()
        time.sleep(timeout_ms / 1000)
        self.reading.clear()
        return []

    def get_input_report(self, report_id, _max_length):
        self.requested.append(report_id)
        if self.current is None:
            raise OSError("read error")
        return list(self.current)

    def use(self):
        self.using.set()
        time.sleep(self.use_time)
        self.using.clear()

    def get_feature_report(self, report_id, max_length):
        self.use()
        return [report_id, *range(1, max_length)]

    def write(self, data):
        self.use()
        self.written.append(data)
        return len(data) if self.write_result is None else self.write_result

    def error(self):
        return "the reason"

    def close(self):
        self.closed = True
        self.closed_while_reading = self.reading.is_set()
        self.closed_while_using = self.using.is_set()


class TestHidStream(unittest.TestCase):
    def setUp(self):
        self.hid = Mock()
        self.hid.enumerate.return_value = [ONE, TWO]
        for patcher in (patch.object(hid_stream, "hid", self.hid), patch.object(HidStream, "POLL_INTERVAL", 0.02)):
            patcher.start()
            self.addCleanup(patcher.stop)

    def connect(self, device, *args, **kwargs):
        self.hid.device.return_value = device
        kwargs.setdefault("read_timeout", 2)  # Fails instead of waiting forever
        stream = HidStream(0x045E, 0x0B13, *args, **kwargs)
        self.addCleanup(stream.disconnect)
        stream.connect()
        return stream

    def test_opens_the_first_device_without_a_serial_number(self):
        device = FakeDevice()
        self.assertTrue(self.connect(device).connected())
        self.hid.enumerate.assert_called_once_with(0x045E, 0x0B13)
        self.assertEqual(device.path, b"one")

    def test_opens_the_device_with_the_serial_number(self):
        device = FakeDevice()
        self.connect(device, "222")
        self.assertEqual(device.path, b"two")

    def test_does_not_open_another_device(self):
        device = FakeDevice()
        with self.assertRaisesRegex(RuntimeError, "^HID device 045E:0B13 333 not found$"):
            self.connect(device, "333")

    def test_subclasses_can_recognize_a_device_in_other_ways(self):
        class LastStream(HidStream):
            def find_device(self, devices):
                return devices[-1]

        self.hid.device.return_value = device = FakeDevice()
        stream = LastStream(1, 2)
        stream.connect()
        stream.disconnect()
        self.assertEqual(device.path, b"two")

    def test_says_that_a_device_can_not_be_opened(self):
        device = FakeDevice()
        device.open_path = Mock(side_effect=OSError("open failed"))
        with self.assertRaisesRegex(RuntimeError, "^HID device 045E:0B13 can't be opened"):
            self.connect(device)

    def test_says_that_hidapi_is_missing(self):
        stream = HidStream(1, 2)
        with (
            patch.object(hid_stream, "hid", None),
            self.assertRaisesRegex(RuntimeError, "hidapi Python package is not installed"),
        ):
            stream.connect()

    def test_reads_one_report_at_a_time(self):
        stream = self.connect(FakeDevice([STATE, PRESSED, BATTERY]))
        self.assertEqual([stream.read() for _ in range(3)], [STATE, PRESSED, BATTERY])

    def test_waits_for_a_report(self):
        device = FakeDevice()
        stream = self.connect(device)
        threading.Timer(0.1, device.reports.append, [PRESSED]).start()
        self.assertEqual(stream.read(), PRESSED)

    def test_times_out(self):
        stream = self.connect(FakeDevice(), read_timeout=0.05)
        with self.assertRaises(TimeoutError):
            stream.read()

    def test_passes_on_that_the_device_is_gone(self):
        stream = self.connect(FakeDevice([OSError("read error")]))
        with self.assertRaises(OSError):
            stream.read()

    def test_reads_without_waiting(self):
        stream = self.connect(FakeDevice([STATE]))
        self.assertEqual(stream.read_nonblock(), STATE)
        self.assertEqual(stream.read_nonblock(), b"")
        stream.disconnect()
        self.assertEqual(stream.read_nonblock(), b"")

    def test_does_not_close_the_device_during_a_read(self):
        device = FakeDevice()
        stream = self.connect(device)
        result = []
        reader = threading.Thread(target=lambda: result.append(stream.read()), daemon=True)
        reader.start()
        self.assertTrue(device.reading.wait(1))
        stream.disconnect()
        reader.join(1)
        self.assertEqual(result, [b""])
        self.assertTrue(device.closed)
        self.assertFalse(device.closed_while_reading)
        self.assertFalse(stream.connected())

    def test_does_not_repeat_reports_by_default(self):
        device = FakeDevice([STATE], current=STATE)
        stream = self.connect(device, read_timeout=0.05)
        self.assertEqual(stream.read(), STATE)
        with self.assertRaises(TimeoutError):
            stream.read()
        self.assertEqual(device.requested, [])

    def test_starts_with_the_current_report(self):
        device = FakeDevice([PRESSED], current=STATE)
        stream = self.connect(device, repeat_report_id=1, repeat_interval=5)
        self.assertEqual([stream.read(), stream.read()], [STATE, PRESSED])
        self.assertEqual(device.requested, [1])

    def test_starts_with_the_first_report_if_the_device_does_not_return_the_current_one(self):
        stream = self.connect(FakeDevice([PRESSED]), repeat_report_id=1, repeat_interval=5)
        self.assertEqual(stream.read(), PRESSED)

    def test_repeats_the_last_report_of_a_silent_device(self):
        stream = self.connect(FakeDevice([PRESSED]), repeat_report_id=1, repeat_interval=0.1)
        self.assertEqual(stream.read(), PRESSED)
        for _ in range(2):
            start = time.monotonic()
            self.assertEqual(stream.read(), PRESSED)
            self.assertGreater(time.monotonic() - start, 0.07)

    def test_repeats_the_report_while_the_device_sends_others(self):
        device = FakeDevice([STATE])
        stream = self.connect(device, repeat_report_id=1, repeat_interval=0.1)
        self.assertEqual(stream.read(), STATE)
        reports = []
        end = time.monotonic() + 5
        while STATE not in reports and time.monotonic() < end:
            device.reports.append(BATTERY)
            reports.append(stream.read())
            time.sleep(0.01)
        self.assertIn(BATTERY, reports)
        self.assertEqual(reports[-1], STATE)

    def test_repeats_the_reports_of_a_device_without_report_ids(self):
        # The device answers the request with a 0 in front, but doesn't send one
        stream = self.connect(FakeDevice(current=b"\x00\x07\x08"), repeat_report_id=0, repeat_interval=0.05)
        self.assertEqual(stream.read(), b"\x07\x08")
        stream.handle.reports.append(b"\x05\x06")
        self.assertEqual([stream.read(), stream.read()], [b"\x05\x06", b"\x05\x06"])

    def test_writes_until_disconnected(self):
        device = FakeDevice()
        stream = self.connect(device)
        stream.write(b"\x03\x01")
        stream.disconnect()
        with self.assertRaisesRegex(RuntimeError, "not connected"):
            stream.write(b"\x03\x02")
        self.assertEqual(device.written, [b"\x03\x01"])

    def test_accepts_that_windows_writes_more_than_the_data(self):
        device = FakeDevice()
        device.write_result = 64
        self.connect(device).write(b"\x03\x01")
        self.assertEqual(device.written, [b"\x03\x01"])

    def test_reports_a_failed_write(self):
        device = FakeDevice()
        device.write_result = -1
        stream = self.connect(device)
        with self.assertRaisesRegex(RuntimeError, "^HID write failed: the reason$"):
            stream.write(b"\x03\x01")

    def test_does_not_close_the_device_while_it_is_in_use(self):
        for use in (lambda stream: stream.write(b"\x03\x01"), lambda stream: stream.get_feature_report(9, 4)):
            device = FakeDevice()
            device.use_time = 0.1
            stream = self.connect(device)
            user = threading.Thread(target=use, args=[stream], daemon=True)
            user.start()
            self.assertTrue(device.using.wait(1))
            stream.disconnect()
            user.join(1)
            self.assertTrue(device.closed)
            self.assertFalse(device.closed_while_using)

    def test_does_not_wait_for_a_read_to_write(self):
        device = FakeDevice()
        stream = self.connect(device)
        with patch.object(HidStream, "POLL_INTERVAL", 0.5):
            reader = threading.Thread(target=stream.read, daemon=True)
            reader.start()
            self.assertTrue(device.reading.wait(1))
            stream.write(b"\x03\x01")
            self.assertTrue(device.reading.is_set())
            stream.disconnect()
            reader.join(1)

    def test_gets_a_feature_report(self):
        stream = self.connect(FakeDevice())
        self.assertEqual(stream.get_feature_report(9, 4), b"\x09\x01\x02\x03")
        stream.disconnect()
        with self.assertRaisesRegex(RuntimeError, "not connected"):
            stream.get_feature_report(9, 4)
