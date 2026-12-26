# encoding: utf-8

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
  # Fills in an ontology packet from one of the target's native packets
  class OntologyMapping
    # Fills in one item of the ontology packet from a native item
    class Item
      # @return [PacketItem] Item in the ontology packet
      attr_reader :item
      # @return [String, nil] Name of the native item, nil if the native packet has no value for the item
      attr_reader :source_name
      # @return [Conversion, nil] Applied to the native value
      attr_accessor :read_conversion

      # @param item [PacketItem] Item in the ontology packet
      # @param source_name [String, nil] Name of the native item
      def initialize(item, source_name)
        @item = item
        @source_name = source_name
      end

      # @param source [Packet] Native packet
      # @param source_item [PacketItem] Native item
      # @return [Object, nil] Value to write to the ontology item, nil if there is none
      def read(source, source_item)
        # State names differ between devices (ON and PRESSED), so states are mapped by value
        value = source.read_item(source_item, source_item.states ? :RAW : :CONVERTED)
        return nil if value.nil?

        if @read_conversion
          buffer = source.buffer(false)
          if source_item.array_size
            value = value.map { |element| @read_conversion.call(element, source, buffer) }
          else
            value = @read_conversion.call(value, source, buffer)
          end
        end
        Array === value ? value.map { |element| coerce(element) } : coerce(value)
      end

      private

      # Conversions return floats for whole numbers, and can return a state name
      def coerce(value)
        value = @item.states.fetch(value.upcase, value) if @item.states and String === value
        case @item.data_type
        when :INT, :UINT
          case value
          when true then 1
          when false then 0
          when Float then value.round
          else value
          end
        when :STRING, :BLOCK
          value&.to_s
        else
          value
        end
      end
    end

    # The last values of an ontology packet, which can come from several native packets
    class Values
      # @return [Mutex] Held from apply until the packet is written, because decoms of
      #   different native packets can be threads in one process
      attr_reader :mutex

      def initialize
        @mutex = Mutex.new
        # Stored packets can be from any time so they never fill in a live one
        @live = {}
        @stored = {}
      end

      # @param stored [Boolean] Whether to get the values of stored packets
      # @return [Hash<String=>Array(Object, Symbol), nil>] Value and limits state by item name
      def get(stored)
        stored ? @stored : @live
      end

      # @param stored [Boolean] Whether they're the values of a stored packet
      # @param values [Hash] (see #get)
      def set(stored, values)
        stored ? @stored = values : @live = values
      end
    end

    # @return [Packet] The ontology packet
    attr_reader :packet
    # @return [String, nil] Message of the last error if the last packet couldn't be mapped
    attr_accessor :last_error
    # @return [Values] Shared by the mappings of a packet
    attr_reader :values

    # @param packet [Packet] The ontology packet
    # @param values [Values] The values of the packet's other mappings
    def initialize(packet, values = Values.new)
      @packet = packet
      @values = values
      @items = {}
    end

    # Items which aren't added keep the value another native packet gave them
    #
    # @param item [PacketItem] Item in the ontology packet
    # @param source_name [String, nil] Name of the native item. nil leaves the item
    #   without a value when the native packet arrives.
    # @return [Item]
    def add_item(item, source_name)
      @items[item.name] = Item.new(item, source_name)
    end

    # Fill in the ontology packet. Items without a value are listed in its missing_items.
    #
    # @param source [Packet] Native packet
    # @return [Packet] The ontology packet
    def apply(source)
      latest = @values.get(source.stored).merge(read_items(source))
      items = []
      item_values = []
      missing_items = []
      @packet.sorted_items.each do |item|
        next if item.data_type == :DERIVED

        value, limits_state = latest[item.name]
        if value.nil?
          missing_items << item.name
          next
        end
        items << item
        item_values << value
        item.limits.state = limits_state if limits_state or item.limits_state
      end
      @packet.write_items(items, item_values, :RAW)
      # Only kept once written, so a bad value can't break the packet for other native packets
      @values.set(source.stored, latest)
      @packet.missing_items = missing_items
      @packet.packet_time = source.packet_time
      @packet.received_time = source.received_time
      @packet.stored = source.stored
      @packet.extra = source.extra
      @packet
    end

    private

    # @return (see Values#get)
    def read_items(source)
      @items.transform_values do |map|
        # Looked up by name because the native packet can be redefined while running
        source_item = source.items[map.source_name] if map.source_name
        value = map.read(source, source_item) if source_item
        [value, source_item.limits_state] unless value.nil?
      end
    end
  end
end
