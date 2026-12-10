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

module OpenC3
  # Custom limits decide the limits state of a telemetry item with user code.
  # They are defined for a limits set with the LIMITS keyword by giving
  # CUSTOM and a filename in place of the limits values:
  #
  #   LIMITS TVAC 1 ENABLED CUSTOM temp_rise_limits.rb 1.5 2.0 60
  #
  # The parameters after the filename are passed to initialize. Subclass this
  # class and implement call. Do NOT use this class directly.
  #
  # Only the custom limits for the current limits set (or DEFAULT if the item
  # doesn't define the current set) are called. A class which keeps a history
  # of values gets no values while its limits set isn't the current set.
  class CustomLimits
    # @return [String, nil] Filename given in the LIMITS keyword. Set by the parser.
    attr_accessor :filename
    # @return [Array<String>] Parameters given in the LIMITS keyword after the
    #   filename. Set by the parser.
    attr_accessor :params

    # Subclasses which take parameters should call super() to initialize
    # filename and params
    def initialize(*_args)
      @filename = nil
      @params = []
    end

    # Determine the limits state of an item. Called each time the packet is
    # received while limits are enabled for the item.
    #
    # @param value [Object] Converted value of the item
    # @param packet [Packet] Packet the item belongs to. Use packet.stored to
    #   tell stored (historical) packets from realtime packets.
    # @param item [PacketItem] The item being checked
    # @param limits_set [Symbol] The limits set being checked
    # @return [Symbol, nil] One of :RED, :RED_HIGH, :RED_LOW, :YELLOW,
    #   :YELLOW_HIGH, :YELLOW_LOW, :GREEN, :GREEN_HIGH, :GREEN_LOW, :BLUE, or
    #   nil for no limits state
    def call(value, packet, item, limits_set)
      raise "call method must be defined by subclass"
    end

    # Called when limits are disabled for the item. Override to clear any
    # history the class keeps.
    def reset
      nil
    end

    # @return [String] The class name without the module
    def to_s
      self.class.to_s.split('::')[-1]
    end
  end
end
