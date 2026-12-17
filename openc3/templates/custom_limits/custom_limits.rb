# encoding: ascii-8bit
require 'openc3/packets/custom_limits'

module OpenC3
  # Custom limits decide the limits state of a telemetry item with code.
  # Use them in a telemetry item definition in place of the limits values:
  #   LIMITS <LIMITS SET> <PERSISTENCE> <ENABLED/DISABLED> CUSTOM <%= basename %> <PARAMS...>
  # Only the custom limits for the current limits set (or DEFAULT if the item
  # doesn't define the current set) are called.
  class <%= custom_limits_class %> < CustomLimits
    # @param yellow [String] Example parameter from the LIMITS keyword. All
    #   parameters are passed as Strings so convert them as needed.
    def initialize(yellow = '50.0')
      super()
      @yellow = Float(yellow)
      # Keep any history in instance variables. Use packet.stored in call to
      # keep separate history for stored (historical) and realtime packets.
    end

    # Return the limits state for the item value. Called each time the packet
    # is received while limits are enabled for the item.
    #
    # @param value [Object] Converted value of the item
    # @param packet [Packet] Packet the item belongs to. Other items can be
    #   read with packet.read('ITEM_NAME').
    # @param item [PacketItem] The item being checked
    # @param limits_set [Symbol] The limits set being checked
    # @return [Symbol, nil] One of :RED, :RED_HIGH, :RED_LOW, :YELLOW,
    #   :YELLOW_HIGH, :YELLOW_LOW, :GREEN, :GREEN_HIGH, :GREEN_LOW, :BLUE, or
    #   nil for no limits state
    def call(value, packet, item, limits_set)
      return :YELLOW if value >= @yellow

      :GREEN
    end

    # Called when limits are disabled and when the limits set changes away
    # from this one. Clear any history here.
    def reset
    end
  end
end
