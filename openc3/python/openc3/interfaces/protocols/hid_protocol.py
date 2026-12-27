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
from openc3.interfaces.protocols.protocol import Protocol


class HidProtocol(Protocol):
    """Keeps the reports of a HID device apart on their way through a bridge.

    A bridge passes on a stream of bytes, in which the ends of the reports are lost. Used as a BRIDGE_PROTOCOL
    of a HidInterface, this protocol runs next to the device, where every read returns exactly one report. It
    only passes on input reports with a known size, so that COSMOS can tell where the next one starts, and splits
    the bytes from COSMOS back into output reports.
    """

    interface: Any

    def __init__(
        self,
        input_reports: str | dict[int, int] | None = None,
        output_reports: str | dict[int, int] | None = None,
        allow_empty_data: str | bool | None = None,
    ) -> None:
        """Creates a protocol for a device.

        Args:
            input_reports: Size of each input report by its ID, such as '0x01:17,0x04:2' or {1: 17, 4: 2}. Other
                reports are dropped. Use the ID 0 if the device doesn't use report IDs. None passes on everything.
            output_reports: Size of each output report by its ID, both including the ID. Data which starts with
                another ID is sent unchanged.
            allow_empty_data: See Protocol.
        """
        super().__init__(allow_empty_data)
        self.input_reports = self._parse_reports(input_reports)
        self.output_reports = self._parse_reports(output_reports)

    def reset(self) -> None:
        """Forgets the part of an output report which has arrived so far."""
        super().reset()
        self.write_buffer = b""

    def read_data(self, data: bytes, extra: Any = None) -> tuple[bytes | str, Any]:
        """Drops input reports which don't have a known size.

        Args:
            data: One input report, or an empty string.
            extra: Passed on unchanged.

        Returns:
            The report or 'STOP', and extra.
        """
        if len(data) > 0 and self.input_reports:
            size = self.input_reports.get(0, self.input_reports.get(data[0]))
            if len(data) != size:
                return ("STOP", extra)
        return super().read_data(data, extra)

    def write_data(self, data: bytes, extra: Any = None) -> tuple[bytes | str, Any]:
        """Splits the data into output reports and sends each of them.

        Args:
            data: Bytes from COSMOS, which can be several reports or a part of one.
            extra: Passed on unchanged.

        Returns:
            'STOP' and extra, because the reports have already been sent.
        """
        data = self.write_buffer + bytes(data)
        self.write_buffer = b""
        while data:
            size = self.output_reports.get(data[0], len(data))
            if len(data) < size:
                self.write_buffer = data
                break
            self.write_report(data[:size])
            data = data[size:]
        return ("STOP", extra)

    def write_report(self, report: bytes) -> None:
        """Sends one output report. Subclasses can override this to change the report or to do something else.

        Args:
            report: The report, which starts with its ID.
        """
        self.interface.write_interface(report)

    @staticmethod
    def _parse_reports(reports: str | dict[int, int] | None) -> dict[int, int]:
        reports = ConfigParser.handle_none(reports)
        if reports is None:
            return {}
        if isinstance(reports, dict):
            sizes = reports
        else:
            try:
                sizes = {
                    int(report_id, 0): int(size, 0)
                    for report_id, size in (report.split(":") for report in reports.split(","))
                }
            except ValueError as error:
                raise ValueError(f"HID reports must be given as ID:SIZE,ID:SIZE but were '{reports}'") from error
        # write_data would never get to the end of the data
        if any(size < 1 for size in sizes.values()):
            raise ValueError(f"HID reports must have a size of at least 1 but were '{reports}'")
        return sizes
