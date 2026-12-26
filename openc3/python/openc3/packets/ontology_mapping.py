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

import math
import threading
from typing import TYPE_CHECKING, Any


if TYPE_CHECKING:
    from openc3.conversions.conversion import Conversion
    from openc3.packets.packet import Packet
    from openc3.packets.packet_item import PacketItem


class OntologyItemMapping:
    """Fills in one item of an ontology packet from a native item."""

    def __init__(self, item: "PacketItem", source_name: str | None) -> None:
        """Create a mapping.

        Args:
            item: Item in the ontology packet.
            source_name: Name of the native item, or None if the native packet has no
                value for the item.
        """
        self.item = item
        self.source_name = source_name
        # Applied to the native value
        self.read_conversion: Conversion | None = None

    def read(self, source: "Packet", source_item: "PacketItem") -> Any:
        """Read the value for the ontology item.

        Args:
            source: Native packet.
            source_item: Native item.

        Returns:
            The value to write to the ontology item, or None if there is none.
        """
        # State names differ between devices (ON and PRESSED), so states are mapped by value
        value = source.read_item(source_item, "RAW" if source_item.states else "CONVERTED")
        if value is None:
            return None

        if self.read_conversion:
            buffer = source.buffer_no_copy()
            if source_item.array_size is not None:
                value = [self.read_conversion.call(element, source, buffer) for element in value]
            else:
                value = self.read_conversion.call(value, source, buffer)
        if isinstance(value, list):
            return [self._coerce(element) for element in value]
        return self._coerce(value)

    def _coerce(self, value: Any) -> Any:
        """Convert a value to the type of the ontology item.

        Conversions return floats for whole numbers, and can return a state name.

        Args:
            value: Value to convert.

        Returns:
            The value to write.
        """
        if self.item.states and isinstance(value, str):
            value = self.item.states.get(value.upper(), value)
        if self.item.data_type in ("INT", "UINT"):
            if isinstance(value, bool):
                return int(value)
            if isinstance(value, float):
                # Rounds halves away from zero like Ruby. round() rounds them to even.
                return int(math.copysign(math.floor(abs(value) + 0.5), value))
        elif self.item.data_type in ("STRING", "BLOCK") and not isinstance(value, (str, bytes, bytearray)):
            return str(value)
        return value


class OntologyValues:
    """The last values of an ontology packet, which can come from several native packets."""

    def __init__(self) -> None:
        """Start without any values."""
        # Held from apply until the packet is written, because decoms of different native
        # packets can be threads in one process
        self.lock = threading.Lock()
        # Value and limits state by item name. Stored packets can be from any time so they
        # never fill in a live one.
        self._live: dict[str, tuple[Any, str | None] | None] = {}
        self._stored: dict[str, tuple[Any, str | None] | None] = {}

    def get(self, stored: bool) -> dict[str, tuple[Any, str | None] | None]:
        """Get the last values.

        Args:
            stored: Whether to get the values of stored packets.

        Returns:
            Value and limits state by item name.
        """
        return self._stored if stored else self._live

    def set(self, stored: bool, values: dict[str, tuple[Any, str | None] | None]) -> None:
        """Replace the last values.

        Args:
            stored: Whether they're the values of a stored packet.
            values: Value and limits state by item name.
        """
        if stored:
            self._stored = values
        else:
            self._live = values


class OntologyMapping:
    """Fills in an ontology packet from one of the target's native packets."""

    def __init__(self, packet: "Packet", values: OntologyValues | None = None) -> None:
        """Create a mapping without any items.

        Args:
            packet: The ontology packet.
            values: The values of the packet's other mappings.
        """
        self.packet = packet
        # Shared by the mappings of a packet
        self.values = values or OntologyValues()
        # Message of the last error if the last packet couldn't be mapped
        self.last_error: str | None = None
        self._items: dict[str, OntologyItemMapping] = {}

    def add_item(self, item: "PacketItem", source_name: str | None) -> OntologyItemMapping:
        """Map an item. Items which aren't added keep the value another native packet gave them.

        Args:
            item: Item in the ontology packet.
            source_name: Name of the native item. None leaves the item without a value
                when the native packet arrives.

        Returns:
            The item's mapping.
        """
        mapping = OntologyItemMapping(item, source_name)
        self._items[item.name] = mapping
        return mapping

    def apply(self, source: "Packet") -> "Packet":
        """Fill in the ontology packet. Items without a value are listed in its missing_items.

        Args:
            source: Native packet.

        Returns:
            The ontology packet.
        """
        latest = {**self.values.get(source.stored), **self._read_items(source)}
        items = []
        values = []
        missing_items = []
        for item in self.packet.sorted_items:
            if item.data_type == "DERIVED":
                continue

            latest_value = latest.get(item.name)
            if latest_value is None:
                missing_items.append(item.name)
                continue
            value, limits_state = latest_value
            items.append(item)
            values.append(value)
            if limits_state or item.limits_state:
                item.limits.state = limits_state
        self.packet.write_items(items, values, "RAW")
        # Only kept once written, so a bad value can't break the packet for other native packets
        self.values.set(source.stored, latest)
        self.packet.missing_items = missing_items
        self.packet.packet_time = source.packet_time
        self.packet.received_time = source.received_time
        self.packet.stored = source.stored
        self.packet.extra = source.extra
        return self.packet

    def _read_items(self, source: "Packet") -> dict[str, tuple[Any, str | None] | None]:
        """Read the values the native packet fills in.

        Args:
            source: Native packet.

        Returns:
            Value and limits state by item name, None for an item without a value.
        """
        values: dict[str, tuple[Any, str | None] | None] = {}
        for name, mapping in self._items.items():
            # Looked up by name because the native packet can be redefined while running
            source_item = source.items.get(mapping.source_name) if mapping.source_name else None
            value = mapping.read(source, source_item) if source_item else None
            values[name] = None if source_item is None or value is None else (value, source_item.limits_state)
        return values
