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

from datetime import datetime, timezone

from openc3.packets.custom_limits import CustomLimits


# Custom limits which go YELLOW or RED when the value rises by more than a
# given amount within a time window. For example:
#   LIMITS TVAC 1 ENABLED CUSTOM temp_rise_limits.py 1.5 2.0 60
# goes YELLOW when the value is 1.5 above its lowest value in the last 60
# seconds and RED when it is 2.0 above it.
class TempRiseLimits(CustomLimits):
    def __init__(self, yellow_rise, red_rise, window_sec):
        super().__init__()
        self.yellow_rise = float(yellow_rise)
        self.red_rise = float(red_rise)
        self.window_sec = float(window_sec)
        self.reset()

    def call(self, value, packet, item, limits_set):
        # Keep stored (historical) packets separate from realtime packets
        history = self.stored_history if packet.stored else self.history
        time = (packet.packet_time or datetime.now(timezone.utc)).timestamp()
        # Start over if time went backwards (e.g. the target's clock was reset)
        if history and time < history[-1][0]:
            history.clear()
        history.append((time, value))
        while history[0][0] < time - self.window_sec:
            history.pop(0)
        rise = value - min(sample for _, sample in history)
        if rise >= self.red_rise:
            return "RED"
        if rise >= self.yellow_rise:
            return "YELLOW"
        return "GREEN"

    def reset(self):
        self.history = []
        self.stored_history = []
