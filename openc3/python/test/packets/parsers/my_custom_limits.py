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


class MyCustomLimits(CustomLimits):
    """Custom limits used by the limits parser tests."""

    def __init__(self, *args: Any) -> None:
        """Save the parameters.

        Args:
            *args: Parameters from the LIMITS keyword.
        """
        super().__init__()
        self.args = list(args)

    def call(self, value: Any, packet: Any, item: Any, limits_set: str) -> str | None:
        """Always return GREEN.

        Args:
            value: Item value.
            packet: The packet.
            item: The item.
            limits_set: The limits set.

        Returns:
            "GREEN".
        """
        return "GREEN"
