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

from typing import Any

from openc3.config.config_parser import ConfigParser
from openc3.interfaces.stream_interface import StreamInterface
from openc3.streams.hid_stream import HidStream


class HidInterface(StreamInterface):
    """Connects to a HID device, such as a game controller or a keypad, over USB or Bluetooth.

    Requires the hidapi Python package, which a plugin has to list in its requirements.txt or pyproject.toml.
    """

    # Subclasses can set this to a subclass of HidStream
    stream_class: type[HidStream] = HidStream

    def __init__(
        self,
        vendor_id: str | int,
        product_id: str | int,
        serial_number: str | None = None,
        read_timeout: str | float | None = None,
        protocol_type: str | None = None,
        *protocol_args: Any,
    ) -> None:
        """Creates a HID interface which uses the specified stream protocol.

        Args:
            vendor_id: USB vendor ID of the device, such as 0x045E.
            product_id: USB product ID of the device, such as 0x0B13.
            serial_number: Serial number of the device. None uses the first one found.
            read_timeout: Seconds to wait before aborting a read. None waits for as long as it takes.
            protocol_type: Combined with 'Protocol' to resolve to a COSMOS protocol class.
            protocol_args: Arguments to pass to the protocol constructor.
        """
        super().__init__(protocol_type, list(protocol_args))
        self.vendor_id = int(str(vendor_id), 0)
        self.product_id = int(str(product_id), 0)
        self.serial_number = ConfigParser.handle_none(serial_number)
        read_timeout = ConfigParser.handle_none(read_timeout)
        self.read_timeout = None if read_timeout is None else float(read_timeout)
        self.repeat_report_id = None
        self.repeat_interval = 1.0

    def connection_string(self) -> str:
        """Describes the connection for people.

        Returns:
            The IDs and the serial number of the device.
        """
        return f"HID {self.vendor_id:04X}:{self.product_id:04X} {self.serial_number or ''}".rstrip()

    def connect(self) -> None:
        """Opens the device.

        Raises:
            RuntimeError: The device wasn't found, can't be opened, or hidapi isn't installed.
        """
        # Cleanly close any existing stream rather than leaving it open
        if self.stream:
            self.stream.disconnect()
        self.stream = self.stream_class(
            self.vendor_id,
            self.product_id,
            self.serial_number,
            self.read_timeout,
            self.repeat_report_id,
            self.repeat_interval,
        )
        super().connect()

    def set_option(self, option_name: str, option_values: list[Any]) -> None:
        """Sets an option of the interface.

        Supported options:
            REPEAT_REPORT: Report ID, and optionally the seconds without this report before it is returned
                again (default 1.0). The report is also requested when connecting.

        Args:
            option_name: Name of the option.
            option_values: Values of the option.
        """
        super().set_option(option_name, option_values)
        if option_name.upper() == "REPEAT_REPORT":
            self.repeat_report_id = int(str(option_values[0]), 0)
            if len(option_values) > 1:
                self.repeat_interval = float(option_values[1])

    def details(self) -> dict[str, Any]:
        """Describes the interface for its details dialog.

        Returns:
            The settings and state of the interface.
        """
        result = super().details()
        result["vendor_id"] = self.vendor_id
        result["product_id"] = self.product_id
        result["serial_number"] = self.serial_number
        result["read_timeout"] = self.read_timeout
        result["repeat_report_id"] = self.repeat_report_id
        result["repeat_interval"] = self.repeat_interval
        return result
