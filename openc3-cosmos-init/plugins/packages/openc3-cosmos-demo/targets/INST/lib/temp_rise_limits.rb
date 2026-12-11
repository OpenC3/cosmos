# encoding: ascii-8bit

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

require 'openc3/packets/custom_limits'

# Custom limits which go YELLOW or RED when the value rises by more than a
# given amount within a time window. For example:
#   LIMITS TVAC 1 ENABLED CUSTOM temp_rise_limits.rb 1.5 2.0 60
# goes YELLOW when the value is 1.5 above its lowest value in the last 60
# seconds and RED when it is 2.0 above it.
class TempRiseLimits < OpenC3::CustomLimits
  # @param yellow_rise [String] Rise which goes YELLOW
  # @param red_rise [String] Rise which goes RED
  # @param window_sec [String] Time window in seconds
  def initialize(yellow_rise, red_rise, window_sec)
    super()
    @yellow_rise = Float(yellow_rise)
    @red_rise = Float(red_rise)
    @window_sec = Float(window_sec)
    reset()
  end

  def call(value, packet, _item, _limits_set)
    # Keep stored (historical) packets separate from realtime packets
    history = packet.stored ? @stored_history : @history
    time = (packet.packet_time || Time.now).to_f
    # Start over if time went backwards (e.g. the target's clock was reset)
    history.clear if !history.empty? && time < history[-1][0]
    history << [time, value]
    history.shift while history[0][0] < time - @window_sec
    rise = value - history.map { |_time, sample| sample }.min
    return :RED if rise >= @red_rise
    return :YELLOW if rise >= @yellow_rise

    :GREEN
  end

  def reset
    @history = []
    @stored_history = []
  end
end
