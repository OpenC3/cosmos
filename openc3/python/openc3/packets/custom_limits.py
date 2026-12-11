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


class CustomLimits:
    """Decide the limits state of a telemetry item with user code.

    Custom limits are defined for a limits set with the LIMITS keyword by giving
    CUSTOM and a filename in place of the limits values::

        LIMITS TVAC 1 ENABLED CUSTOM temp_rise_limits.py 1.5 2.0 60

    The parameters after the filename are passed to __init__. Subclass this
    class and implement call. Do NOT use this class directly.

    Only the custom limits for the current limits set (or DEFAULT if the item
    doesn't define the current set) are called. When the current limits set
    changes, reset is called on the custom limits of every other limits set, so
    a class which keeps a history starts fresh when its set becomes current again.
    """

    def __init__(self, *args: Any) -> None:
        """Accept the parameters so subclasses can call super().__init__().

        The class defines no attributes so subclasses are free to use any names.

        Args:
            *args: Parameters given in the LIMITS keyword after the filename.
        """

    def call(self, value: Any, packet: Any, item: Any, limits_set: str) -> str | None:
        """Determine the limits state of an item.

        Called each time the packet is received while limits are enabled for the item.

        Args:
            value: Converted value of the item.
            packet: Packet the item belongs to. Use packet.stored to tell stored
                (historical) packets from realtime packets.
            item: The PacketItem being checked.
            limits_set: The limits set being checked.

        Returns:
            One of "RED", "RED_HIGH", "RED_LOW", "YELLOW", "YELLOW_HIGH",
            "YELLOW_LOW", "GREEN", "GREEN_HIGH", "GREEN_LOW", "BLUE", or None for
            no limits state.

        Raises:
            RuntimeError: Always, since subclasses must implement call.
        """
        raise RuntimeError("call method must be defined by subclass")

    def reset(self) -> None:
        """Clear any history the class keeps.

        Called when limits are disabled for the item and when the current limits
        set changes to one this class isn't used for.
        """
        return None

    def __str__(self) -> str:
        """Return the class name.

        Returns:
            The class name.
        """
        return self.__class__.__name__
