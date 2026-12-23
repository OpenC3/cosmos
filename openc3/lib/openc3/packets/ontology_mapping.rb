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
      # @return [String] Name of the native item
      attr_reader :source_name
      # @return [Conversion, nil] Applied to the native value
      attr_accessor :read_conversion

      # @param item [PacketItem] Item in the ontology packet
      # @param source_name [String] Name of the native item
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

    # @return [Packet] The ontology packet
    attr_reader :packet
    # @return [String, nil] Message of the last error if the last packet couldn't be mapped
    attr_accessor :last_error
    # @return [Mutex] Held from apply until the packet is written. Shared by the mappings
    #   of a packet, because decoms of different native packets can be threads in one process.
    attr_reader :mutex

    # @param packet [Packet] The ontology packet
    # @param mutex [Mutex] The mutex of the packet's other mappings
    def initialize(packet, mutex = Mutex.new)
      @packet = packet
      @mutex = mutex
      @items = {}
    end

    # @param item [PacketItem] Item in the ontology packet
    # @param source_name [String] Name of the native item
    # @return [Item]
    def add_item(item, source_name)
      @items[item.name] = Item.new(item, source_name)
    end

    # Fill in the ontology packet. Items the native packet has no value for are
    # listed in its missing_items.
    #
    # @param source [Packet] Native packet
    # @return [Packet] The ontology packet
    def apply(source)
      items = []
      values = []
      missing_items = []
      @packet.sorted_items.each do |item|
        next if item.data_type == :DERIVED

        map = @items[item.name]
        # Looked up by name because the native packet can be redefined while running
        source_item = source.items[map.source_name] if map
        value = map.read(source, source_item) if source_item
        if value.nil?
          missing_items << item.name
          next
        end
        items << item
        values << value
        limits_state = source_item.limits_state
        item.limits.state = limits_state if limits_state or item.limits_state
      end
      @packet.write_items(items, values, :RAW)
      @packet.missing_items = missing_items
      @packet.packet_time = source.packet_time
      @packet.received_time = source.received_time
      @packet.stored = source.stored
      @packet.extra = source.extra
      @packet
    end
  end
end
