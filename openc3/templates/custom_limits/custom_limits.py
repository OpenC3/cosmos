from openc3.packets.custom_limits import CustomLimits


# Custom limits decide the limits state of a telemetry item with code.
# Use them in a telemetry item definition in place of the limits values:
#   LIMITS <LIMITS SET> <PERSISTENCE> <ENABLED/DISABLED> CUSTOM <%= custom_limits_class.class_name_to_filename.sub('.rb', '.py') %> <PARAMS...>
# Only the custom limits for the current limits set (or DEFAULT if the item
# doesn't define the current set) are called.
class <%= custom_limits_class %>(CustomLimits):
    # yellow is an example parameter from the LIMITS keyword. All parameters
    # are passed as strings so convert them as needed.
    def __init__(self, yellow="50.0"):
        super().__init__()
        self.yellow = float(yellow)
        # Keep any history in instance variables. Use packet.stored in call to
        # keep separate history for stored (historical) and realtime packets.

    # Return the limits state for the item value. Called each time the packet
    # is received while limits are enabled for the item.
    #
    # value is the converted value of the item. packet is the Packet the item
    # belongs to; other items can be read with packet.read("ITEM_NAME"). item is
    # the PacketItem being checked and limits_set is the limits set being checked.
    # Return one of "RED", "RED_HIGH", "RED_LOW", "YELLOW", "YELLOW_HIGH",
    # "YELLOW_LOW", "GREEN", "GREEN_HIGH", "GREEN_LOW", "BLUE", or None for no
    # limits state.
    def call(self, value, packet, item, limits_set):
        if value >= self.yellow:
            return "YELLOW"
        return "GREEN"

    # Called when limits are disabled for the item. Clear any history here.
    def reset(self):
        pass
