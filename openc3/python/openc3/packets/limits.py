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

from openc3.packets.packet_item import PacketItem


class Limits:
    """Limits uses PacketConfig to parse the command and telemetry
    configuration files. It provides the API layer which other classes use to
    access information about and manipulate limits. This includes getting,
    setting and checking individual limit items as well as manipulating limits groups.
    """

    LATEST_PACKET_NAME = "LATEST"

    # @param config [PacketConfig] Packet configuration to use to access the
    #  limits
    def __init__(self, config, system):
        self.config = config
        self.system = system

    # (see PacketConfig#warnings)
    def warnings(self):
        return self.config.warnings

    # (see PacketConfig#limits_sets)
    def sets(self):
        return self.config.limits_sets

    # @return [Hash(String, Array)] The defined limits groups
    def groups(self):
        return self.config.limits_groups

    # Checks whether the limits are enabled for the specified item
    #
    # @param target_name [String] The target name
    # @param packet_name [String] The packet name. Must be a defined packet name and not 'LATEST'.
    # @param item_name [String] The item name
    def enabled(self, target_name, packet_name, item_name):
        return self._get_packet(target_name, packet_name).get_item(item_name).limits.enabled

    # Enables limit checking for the specified item
    #
    # @param (see #enabled?)
    def enable(self, target_name, packet_name, item_name):
        self._get_packet(target_name, packet_name).enable_limits(item_name)

    # Disables limit checking for the specified item
    #
    # @param (see #enabled?)
    def disable(self, target_name, packet_name, item_name):
        self._get_packet(target_name, packet_name).disable_limits(item_name)

    # Get the limits for a telemetry item
    #
    # @param target_name [String] Target Name
    # @param packet_name [String] Packet Name
    # @param item_name [String] Item Name
    # @param limits_set [String or Symbol or nil] Desired Limits set.  nil = current limits set
    # @return [Array<limits_set, persistence, enabled, red_low, yellow_low, red_high, yellow_high, green_low (optional), green_high (optional)] Limits information
    def get(self, target_name, packet_name, item_name, limits_set=None):
        limits = self._get_packet(target_name, packet_name).get_item(item_name).limits
        if limits.values:
            if limits_set:
                limits_set = str(limits_set).upper()
            else:
                limits_set = self.system.limits_set()
            limits_for_set = limits.values.get(limits_set)
            if limits_for_set is not None:
                gl = None
                gh = None
                if len(limits_for_set) > 4:
                    gl = limits_for_set[4]
                    gh = limits_for_set[5]
                return [
                    limits_set,
                    limits.persistence_setting,
                    limits.enabled,
                    limits_for_set[0],
                    limits_for_set[1],
                    limits_for_set[2],
                    limits_for_set[3],
                    gl,
                    gh,
                ]
            else:
                return [None, None, None, None, None, None, None, None, None]
        else:
            return [None, None, None, None, None, None, None, None, None]

    def set(
        self,
        target_name: str,
        packet_name: str,
        item_name: str,
        red_low: float | None,
        yellow_low: float | None,
        yellow_high: float | None,
        red_high: float | None,
        green_low: float | None = None,
        green_high: float | None = None,
        limits_set: str | None = "CUSTOM",
        persistence: int | None = None,
        enabled: bool | None = True,
    ) -> list[Any]:
        """Set the numeric limits for a telemetry item.

        Args:
            target_name: Target name.
            packet_name: Packet name.
            item_name: Item name.
            red_low: Red low limit, or None if not defined.
            yellow_low: Yellow low limit, or None if not defined.
            yellow_high: Yellow high limit, or None if not defined.
            red_high: Red high limit, or None if not defined.
            green_low: Green low limit. Only used if green_high is also given.
            green_high: Green high limit. Only used if green_low is also given.
            limits_set: Limits set to change. None means the current limits set.
            persistence: Number of samples the value must be out of limits before
                the state changes. None leaves it unchanged.
            enabled: Whether limits monitoring is enabled. None leaves it unchanged.

        Returns:
            [limits_set, persistence, enabled, red_low, yellow_low, yellow_high,
            red_high, green_low, green_high]

        Raises:
            RuntimeError: If the item has change limits (SEQUENCE, CHANGE, STATIC)
                or custom limits in the limits set.
        """
        packet = self._get_packet(target_name, packet_name)
        item = packet.get_item(item_name)
        limits = item.limits
        if limits.change_type:
            raise RuntimeError(
                f"Cannot set numeric limits on {target_name} {packet_name} {item_name} which has {limits.change_type} limits"
            )
        if limits_set:
            limits_set = str(limits_set).upper()
        else:
            limits_set = self.system.limits_set()
        if limits.custom and limits_set in limits.custom:
            raise RuntimeError(
                f"Cannot set numeric limits on {target_name} {packet_name} {item_name} which has custom limits in {limits_set}"
            )
        # Items don't have to define the DEFAULT limits set
        if limits.values is None:
            limits.values = {}
        limits_for_set = limits.values.get(limits_set)
        if limits_for_set is None:
            limits.values[limits_set] = []
            limits_for_set = limits.values[limits_set]
        while len(limits_for_set) < 6:
            limits_for_set.append(None)
        # Any of the red and yellow limits can be None if that limit isn't defined
        limits_for_set[0] = None if red_low is None else float(red_low)
        limits_for_set[1] = None if yellow_low is None else float(yellow_low)
        limits_for_set[2] = None if yellow_high is None else float(yellow_high)
        limits_for_set[3] = None if red_high is None else float(red_high)
        if green_low is not None and green_high is not None:
            limits_for_set[4] = float(green_low)
            limits_for_set[5] = float(green_high)
        else:
            limits_for_set[4] = None
            limits_for_set[5] = None
        if enabled is not None:
            limits.enabled = enabled
        if persistence is not None:
            limits.persistence_setting = int(persistence)
        packet.update_limits_items_cache(item)
        if limits_set not in self.config.limits_sets:
            self.config.limits_sets.append(limits_set)
        return [
            limits_set,
            limits.persistence_setting,
            limits.enabled,
            limits_for_set[0],
            limits_for_set[1],
            limits_for_set[2],
            limits_for_set[3],
            limits_for_set[4],
            limits_for_set[5],
        ]

    # Set the color for a telemetry item state
    #
    # @param target_name [str] Target Name
    # @param packet_name [str] Packet Name
    # @param item_name [str] Item Name
    # @param state_name [str] State Name (e.g. 'CONNECTED')
    # @param color [str, None] New color: GREEN, YELLOW, RED, or BLUE.
    #   Pass None to clear (remove) the state color.
    # @return [str, None] The color that was set, or None if the color was cleared
    def set_state_color(self, target_name, packet_name, item_name, state_name, color):
        packet = self._get_packet(target_name, packet_name)
        item = packet.get_item(item_name)
        if item.states is None:
            raise RuntimeError(f"Item '{target_name} {packet_name} {item_name}' does not have any states")
        state_name = str(state_name).upper()
        if state_name not in item.states:
            raise RuntimeError(
                f"State '{state_name}' does not exist for item '{target_name} {packet_name} {item_name}'"
            )
        if color is None:
            # Clear the state color while keeping state_colors as a dict so limits
            # checking (which indexes state_colors by value) continues to work.
            if item.state_colors is not None:
                item.state_colors.pop(state_name, None)
            packet.update_limits_items_cache(item)
            return None
        color = str(color).upper()
        if color not in PacketItem.VALID_STATE_COLORS:
            raise RuntimeError(
                f"Invalid state color '{color}'. Must be one of {', '.join(PacketItem.VALID_STATE_COLORS)}."
            )
        if item.state_colors is None:
            item.state_colors = {}
        item.state_colors[state_name] = color
        item.limits.enabled = True
        packet.update_limits_items_cache(item)
        return color

    def _get_packet(self, target_name, packet_name):
        if packet_name.upper() == Limits.LATEST_PACKET_NAME:
            raise RuntimeError("LATEST packet not valid")

        packets = self.config.telemetry.get(target_name.upper())
        if packets is None:
            raise RuntimeError(f"Telemetry target '{target_name.upper()}' does not exist (limits lookup)")

        packet = packets.get(packet_name.upper())
        if packet is None:
            raise RuntimeError(
                f"Telemetry packet '{target_name.upper()} {packet_name.upper()}' does not exist (limits lookup)"
            )

        return packet
