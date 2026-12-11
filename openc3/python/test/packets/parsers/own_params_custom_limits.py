# Copyright 2026 OpenC3, Inc.
# All Rights Reserved.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
# See LICENSE.md for more details.

# This file may also be used under the terms of a commercial license
# if purchased from OpenC3, Inc.

from typing import Any

from openc3.packets.custom_limits import CustomLimits


class OwnParamsCustomLimits(CustomLimits):
    """Custom limits which keep their own filename and params attributes."""

    def __init__(self, *args: Any) -> None:
        """Save the parameters as floats.

        Args:
            *args: Parameters from the LIMITS keyword.
        """
        super().__init__()
        self.filename = "mine"
        self.params = [float(arg) for arg in args]

    def call(self, value: Any, packet: Any, item: Any, limits_set: str) -> str | None:
        """Always return GREEN.

        Args:
            value: Converted value of the item.
            packet: Packet the item belongs to.
            item: The item being checked.
            limits_set: The limits set being checked.

        Returns:
            GREEN
        """
        return "GREEN"
