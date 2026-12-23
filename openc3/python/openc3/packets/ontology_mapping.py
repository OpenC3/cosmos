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

    def __init__(self, item: "PacketItem", source_name: str) -> None:
        """Create a mapping.

        Args:
            item: Item in the ontology packet.
            source_name: Name of the native item.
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


class OntologyMapping:
    """Fills in an ontology packet from one of the target's native packets."""

    def __init__(self, packet: "Packet", lock: "threading.Lock | None" = None) -> None:
        """Create a mapping without any items.

        Args:
            packet: The ontology packet.
            lock: The lock of the packet's other mappings.
        """
        self.packet = packet
        # Held from apply until the packet is written. Shared by the mappings of a packet,
        # because decoms of different native packets can be threads in one process.
        self.lock = lock or threading.Lock()
        # Message of the last error if the last packet couldn't be mapped
        self.last_error: str | None = None
        self._items: dict[str, OntologyItemMapping] = {}

    def add_item(self, item: "PacketItem", source_name: str) -> OntologyItemMapping:
        """Map an item.

        Args:
            item: Item in the ontology packet.
            source_name: Name of the native item.

        Returns:
            The item's mapping.
        """
        mapping = OntologyItemMapping(item, source_name)
        self._items[item.name] = mapping
        return mapping

    def apply(self, source: "Packet") -> "Packet":
        """Fill in the ontology packet.

        Items the native packet has no value for are listed in its missing_items.

        Args:
            source: Native packet.

        Returns:
            The ontology packet.
        """
        items = []
        values = []
        missing_items = []
        for item in self.packet.sorted_items:
            if item.data_type == "DERIVED":
                continue

            value = None
            source_item = None
            mapping = self._items.get(item.name)
            if mapping:
                # Looked up by name because the native packet can be redefined while running
                source_item = source.items.get(mapping.source_name)
                if source_item:
                    value = mapping.read(source, source_item)
            if source_item is None or value is None:
                missing_items.append(item.name)
                continue
            items.append(item)
            values.append(value)
            limits_state = source_item.limits_state
            if limits_state or item.limits_state:
                item.limits.state = limits_state
        self.packet.write_items(items, values, "RAW")
        self.packet.missing_items = missing_items
        self.packet.packet_time = source.packet_time
        self.packet.received_time = source.received_time
        self.packet.stored = source.stored
        self.packet.extra = source.extra
        return self.packet
