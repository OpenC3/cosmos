# encoding: ascii-8bit

# Copyright 2022 Ball Aerospace & Technologies Corp.
# All Rights Reserved.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
# See LICENSE.md for more details.

# Modified by OpenC3, Inc.
# All changes Copyright 2026, OpenC3, Inc.
# All Rights Reserved
#
# This file may also be used under the terms of a commercial license
# if purchased from OpenC3, Inc.

require 'digest'
require 'active_support/core_ext/object/deep_dup'
require 'openc3/packets/structure'
require 'openc3/packets/packet_item'
require 'openc3/ext/packet' if RUBY_ENGINE == 'ruby' and !ENV['OPENC3_NO_EXT']
require 'base64'

module OpenC3
  # Adds features common to all OpenC3 packets of data to the Structure class.
  # This includes the additional attributes listed below. The primary behavior
  # Packet adds is the ability to apply formatting to PacketItem values as well
  # as managing PacketItem's limit states.
  class Packet < Structure
    RESERVED_ITEM_NAMES = Set['PACKET_TIMESECONDS'.freeze, 'PACKET_TIMEFORMATTED'.freeze, 'RECEIVED_TIMESECONDS'.freeze,
      'RECEIVED_TIMEFORMATTED'.freeze, 'RECEIVED_COUNT'.freeze, 'COSMOS_DATA_TAG'.freeze, 'COSMOS_EXTRA'.freeze].freeze
    ANY_STATE = 'ANY'

    # @return [String] Name of the target this packet is associated with
    attr_reader :target_name

    # @return [String] Name of the packet
    attr_reader :packet_name

    # @return [String] Description of the packet
    attr_reader :description

    # @return [Time] Time at which the packet was received
    attr_reader :received_time

    # @return [Integer] Number of times the packet has been received
    attr_reader :received_count

    # @return [Boolean] Flag indicating if the packet is hazardous (typically for commands)
    attr_accessor :hazardous

    # @return [String] Description of why the packet is hazardous
    attr_reader :hazardous_description

    # Contains the values given by the user for a command (distinguished from defaults)
    # These values should be used within command conversions if present because the order
    # that values are written into the actual packet can vary
    # @return [Hash<Item Name, Value>] Given values when constructing the packet
    attr_reader :given_values

    # @return [Boolean] Whether or not this is a 'raw' packet
    attr_accessor :raw

    # @return [Boolean] Whether or not this is a 'hidden' packet
    attr_accessor :hidden

    # @return [Boolean] Whether or not this is a 'disabled' packet
    attr_accessor :disabled

    # @return [Boolean] Whether or not messages should be printed for this packet
    attr_accessor :messages_disabled

    # @return [Boolean] Whether or not this is a 'abstract' packet
    attr_accessor :abstract

    # @return [Boolean] Whether or not this was a stored packet
    attr_accessor :stored

    # @return [Hash] Extra data to be logged/transferred with packet
    attr_accessor :extra

    # @return [Symbol] :CMD or :TLM
    attr_accessor :cmd_or_tlm

    # @return [String] Base data for building packet
    attr_reader :template

    # @return [Array<Target Name, Packet Name>] Related response packet
    attr_accessor :response

    # @return [Array<Target Name, Packet Name>] Related error response packet
    attr_accessor :error_response

    # @return [Array<Target Name, Screen Name>] Related telemetry screen
    attr_accessor :screen

    # @return [Array<Array<Target Name, Packet Name, Item Name>>] Related items
    attr_accessor :related_items

    # @return [Boolean] Whether to ignore overlapping items
    attr_accessor :ignore_overlap

    # @return [Validator] Instance of class used to validate commands
    attr_accessor :validator

    # @return [Boolean] If this packet should be used for identification
    attr_reader :virtual

    # @return [Boolean] If this packet is marked as restricted use
    attr_accessor :restricted

    # @return [Boolean] If this packet is marked as a subpacket
    attr_accessor :subpacket

    # @return [Subpacketizer] Subpacketizer class (optional)
    attr_accessor :subpacketizer

    # @return [Boolean] Catchall flag - Used to prevent warnings for catchall packets
    attr_accessor :catchall

    # @return [Hash, nil] Which ontology packet this is, if it's one
    attr_accessor :ontology

    # @return [Array<String>, nil] Names of the items decom gives a nil value
    attr_accessor :missing_items

    # Valid format types
    VALUE_TYPES = [:RAW, :CONVERTED, :FORMATTED]

    if RUBY_ENGINE != 'ruby' or ENV['OPENC3_NO_EXT']
      # Creates a new packet by initializing the attributes.
      #
      # @param target_name [String] Name of the target this packet is associated with
      # @param packet_name [String] Name of the packet
      # @param default_endianness [Symbol] One of {BinaryAccessor::ENDIANNESS}
      # @param description [String] Description of the packet
      # @param buffer [String] String buffer to hold the packet data
      # @param item_class [Class] Class used to instantiate items (Must be a
      #   subclass of PacketItem)
      def initialize(target_name = nil, packet_name = nil, default_endianness = :BIG_ENDIAN, description = nil, buffer = nil, item_class = PacketItem)
        super(default_endianness, buffer, item_class)
        # Explicitly call the defined setter methods
        self.target_name = target_name
        self.packet_name = packet_name
        self.description = description
        self.received_time = nil
        self.received_count = 0
        @id_items = nil
        @hazardous = false
        @hazardous_description = nil
        @given_values = nil
        @limits_items = nil
        @processors = nil
        @limits_change_callback = nil
        @read_conversion_cache = nil
        @raw = nil
        @messages_disabled = false
        @meta = nil
        @hidden = false
        @disabled = false
        @stored = false
        @extra = nil
        @cmd_or_tlm = nil
        @template = nil
        @packet_time = nil
        @ignore_overlap = false
        @virtual = false
        @restricted = false
        @validator = nil
        @subpacket = false
        @subpacketizer = nil
        @obfuscated_items = nil
        @catchall = false
      end

      # Sets the target name this packet is associated with. Unidentified packets
      # will have target name set to nil.
      #
      # @param target_name [String] Name of the target this packet is associated with
      def target_name=(target_name)
        if target_name
          if !(String === target_name)
            raise(ArgumentError, "target_name must be a String but is a #{target_name.class}")
          end
          @target_name = target_name.upcase.freeze
        else
          @target_name = nil
        end
      end

      # Sets the packet name. Unidentified packets will have packet name set to
      # nil.
      #
      # @param packet_name [String] Name of the packet
      def packet_name=(packet_name)
        if packet_name
          if !(String === packet_name)
            raise(ArgumentError, "packet_name must be a String but is a #{packet_name.class}")
          end
          @packet_name = packet_name.upcase.freeze
        else
          @packet_name = nil
        end
      end

      # Sets the description of the packet
      #
      # @param description [String] Description of the packet
      def description=(description)
        if description
          if !(String === description)
            raise(ArgumentError, "description must be a String but is a #{description.class}")
          end
          @description = description.to_utf8.freeze
        else
          @description = nil
        end
      end

      # Sets the received time of the packet
      #
      # @param received_time [Time] Time this packet was received
      def received_time=(received_time)
        if received_time
          if !(Time === received_time)
            raise(ArgumentError, "received_time must be a Time but is a #{received_time.class}")
          end
          @received_time = received_time
        else
          @received_time = nil
        end
        @read_conversion_cache.clear if @read_conversion_cache
      end

      # Sets the received count of the packet
      #
      # @param received_count [Integer] Number of times this packet has been
      #   received
      def received_count=(received_count)
        if !(Integer === received_count)
          raise(ArgumentError, "received_count must be an Integer but is a #{received_count.class}")
        end
        @received_count = received_count
        @read_conversion_cache.clear if @read_conversion_cache
      end

    end # if RUBY_ENGINE != 'ruby' or ENV['OPENC3_NO_EXT']

    # Tries to identify if a buffer represents the currently defined packet. It
    # does this by iterating over all the packet items that were created with
    # an ID value and checking whether that ID value is present at the correct
    # location in the buffer.
    #
    # Incorrectly sized buffers will still positively identify if there is
    # enough data to match the ID values. This is to allow incorrectly sized
    # packets to still be processed as well as possible given the incorrectly
    # sized data.
    #
    # @param buffer [String] Raw buffer of binary data
    # @return [Boolean] Whether or not the buffer of data is this packet
    def identify?(buffer)
      return false unless buffer
      return false if @virtual
      return true unless @id_items

      @id_items.each do |item|
        begin
          value = read_item(item, :RAW, buffer)
        rescue Exception
          value = nil
        end
        return false if item.id_value != value
      end

      true
    end

    # Reads the values from a buffer at the position of each id_item defined
    # in the packet.
    #
    # @param buffer [String] Raw buffer of binary data
    # @return [Array] Array of read id values in order
    def read_id_values(buffer)
      return [] unless buffer
      return [] unless @id_items

      values = []

      @id_items.each do |item|
        values << read_item(item, :RAW, buffer)
      rescue Exception
        values << nil
      end

      values
    end

    # Returns @received_time unless a packet item called PACKET_TIME exists that returns
    # a Ruby Time object that represents a different timestamp for the packet
    def packet_time
      item = @items['PACKET_TIME'.freeze]
      if item
        return read_item(item, :CONVERTED, @buffer)
      else
        if @packet_time
          return @packet_time
        else
          return @received_time
        end
      end
    end

    def packet_time=(time)
      @packet_time = time
    end

    # @return [Boolean] Whether COSMOS fills in this packet from the packets it's mapped from,
    #   or for a command, sends the one it's mapped to instead
    def ontology_generated?
      @virtual && !@ontology.nil?
    end

    def virtual=(v)
      @virtual = v
      if @virtual
        @hidden = true
        @disabled = true
      end
    end

    # Calculates a unique hashing sum that changes if the parts of the packet configuration change that could affect
    # the "shape" of the packet.  This value is cached and that packet should not be changed if this method is being used
    def config_name
      return @config_name if @config_name

      string = "#{@target_name} #{@packet_name}"
      @sorted_items.each do |item|
        string << " ITEM #{item.name} #{item.bit_offset} #{item.bit_size} #{item.data_type} #{item.array_size} #{item.endianness} #{item.overflow} #{item.states} #{item.read_conversion ? item.read_conversion.class : 'NO_CONVERSION'}"
      end

      # Use the hashing algorithm established by OpenC3::System
      digest = Digest::SHA256.new
      digest << string
      @config_name = digest.hexdigest
      @config_name
    end

    def clear_config_name
      @config_name = nil
    end

    # (see Structure#buffer=)
    def buffer=(buffer)
      synchronize() do
        begin
          internal_buffer_equals(buffer)
        rescue RuntimeError
          Logger.instance.error "#{@target_name} #{@packet_name} received with actual packet length of #{buffer.length} but defined length of #{@defined_length}"
        end
        @read_conversion_cache.clear if @read_conversion_cache
      end
    end

    # Sets the received time of the packet (without cloning)
    #
    # @param received_time [Time] Time this packet was received
    def set_received_time_fast(received_time)
      @received_time = received_time
      @received_time.freeze if @received_time
      if @read_conversion_cache
        synchronize() do
          @read_conversion_cache.clear
        end
      end
    end

    # Sets the hazardous description of the packet
    #
    # @param hazardous_description [String] Hazardous description of the packet
    def hazardous_description=(hazardous_description)
      if hazardous_description
        raise ArgumentError, "hazardous_description must be a String but is a #{hazardous_description.class}" unless String === hazardous_description

        @hazardous_description = hazardous_description.to_utf8.freeze
      else
        @hazardous_description = nil
      end
    end

    # Saves a hash of the values given by a user when constructing a command
    #
    # @param given_values [Hash<Item Name, Value>] Hash of given command parameters
    def given_values=(given_values)
      if given_values
        raise ArgumentError, "given_values must be a Hash but is a #{given_values.class}" unless Hash === given_values

        @given_values = given_values.clone
      else
        @given_values = nil
      end
    end

    # Sets the callback object called when a limits state changes
    #
    # @param limits_change_callback [#call] Object must respond to the call
    #   method and take the following arguments: packet (Packet), item (PacketItem),
    #   old_limits_state (Symbol), item_value (Object), log_change (Boolean). The
    #   current item state can be found by querying the item object:
    #   item.limits.state.
    def limits_change_callback=(limits_change_callback)
      if limits_change_callback
        raise ArgumentError, "limits_change_callback must respond to call" unless limits_change_callback.respond_to?(:call)

        @limits_change_callback = limits_change_callback
      else
        @limits_change_callback = nil
      end
    end

    # Sets the template data for the packet
    # Template data is used as the default buffer contents if provided
    #
    # @param hazardous_description [String] Hazardous description of the packet
    def template=(template)
      if template
        raise ArgumentError, "template must be a String but is a #{template.class}" unless String === template

        @template = template.freeze
      else
        @template = nil
      end
    end

    # Review bit offset to look for overlapping definitions. This will allow
    # gaps in the packet, but not allow the same bits to be used for multiple
    # variables.
    #
    # @return [Array<String>] Warning messages for big definition overlaps
    def check_bit_offsets
      if @ignore_overlap
        Logger.instance.debug("#{@target_name} #{@packet_name} has IGNORE_OVERLAP so bit overlaps ignored")
        return []
      end
      expected_next_offset = nil
      previous_item = nil
      warnings = []
      @sorted_items.each do |item|
        # Skip items with a parent_item since those are accessor-based items within a structure
        # (e.g., JSON, CBOR) that don't have meaningful bit positions - they share the parent's bit_offset
        next if item.parent_item
        if expected_next_offset and (item.bit_offset < expected_next_offset) and !item.overlap
          msg = "Bit definition overlap at bit offset #{item.bit_offset} for packet #{@target_name} #{@packet_name} items #{item.name} and #{previous_item.name}"
          Logger.instance.warn(msg)
          warnings << msg
        end
        expected_next_offset = Packet.next_bit_offset(item)
        previous_item = item
      end
      warnings
    end

    # Checks if the packet has any gaps or overlapped items
    #
    # @return [Boolean] true if the packet has no gaps or overlapped items
    def packed?
      expected_next_offset = nil
      @sorted_items.each do |item|
        if expected_next_offset and item.bit_offset != expected_next_offset
          return false
        end

        expected_next_offset = Packet.next_bit_offset(item)
      end
      true
    end

    # Returns the bit offset of the next item after the current item if items are packed
    #
    # @param item [PacketItem] The item to calculate the next offset for
    # @return [Integer] Bit Offset of Next Item if Packed
    def self.next_bit_offset(item)
      if item.array_size
        if item.array_size > 0
          next_offset = item.bit_offset + item.array_size
        else
          next_offset = item.array_size
        end
      else
        next_offset = nil
        if item.bit_offset > 0
          if item.little_endian_bit_field?
            # Bit offset always refers to the most significant bit of a bitfield
            bits_remaining_in_last_byte = 8 - (item.bit_offset % 8)
            if item.bit_size > bits_remaining_in_last_byte
              next_offset = item.bit_offset + bits_remaining_in_last_byte
            end
          end
        end
        unless next_offset
          if item.bit_size > 0
            next_offset = item.bit_offset + item.bit_size
          else
            next_offset = item.bit_size
          end
        end
      end
      next_offset
    end

    # Id items are used by the identify? method to determine if a raw buffer of
    # data represents this packet.
    # @return [Array<PacketItem>] Packet item identifiers
    def id_items
      @id_items ||= []
    end

    # @return [Array<PacketItem>] All items with defined limits
    def limits_items
      @limits_items ||= []
    end

    # @return [Hash] Hash of processors associated with this packet
    def processors
      @processors ||= {}
    end

    # Returns packet specific metadata
    # @return [Hash<Meta Name, Meta Values>]
    def meta
      @meta ||= {}
    end

    # Sets packet specific metadata
    def meta=(meta)
      @meta = meta
    end

    # Indicates if the packet has been identified
    # @return [TrueClass or FalseClass]
    def identified?
      !@target_name.nil? && !@packet_name.nil?
    end

    # Define an item in the packet. This creates a new instance of the
    # item_class as given in the constructor and adds it to the items hash. It
    # also resizes the buffer to accommodate the new item.
    #
    # @param name [String] Name of the item. Used by the items hash to retrieve
    #   the item.
    # @param bit_offset [Integer] Bit offset of the item in the raw buffer
    # @param bit_size [Integer] Bit size of the item in the raw buffer
    # @param data_type [Symbol] Type of data contained by the item. This is
    #   dependent on the item_class but by default see StructureItem.
    # @param array_size [Integer] Set to a non nil value if the item is to
    #   represented as an array.
    # @param endianness [Symbol] Endianness of this item. By default the
    #   endianness as set in the constructor is used.
    # @param overflow [Symbol] How to handle value overflows. This is
    #   dependent on the item_class but by default see StructureItem.
    # @param format_string [String] String to pass to Kernel#sprintf
    # @param read_conversion [Conversion] Conversion to apply when reading the
    #   item from the packet buffer
    # @param write_conversion [Conversion] Conversion to apply before writing
    #   the item to the packet buffer
    # @param id_value [Object] Set to something other than nil to indicate that
    #   this item should be used to identify a buffer as this packet. The
    #   id_value should make sense according to the data_type.
    # @return [PacketItem] The new packet item
    def define_item(name, bit_offset, bit_size, data_type, array_size = nil, endianness = @default_endianness, overflow = :ERROR, format_string = nil, read_conversion = nil, write_conversion = nil, id_value = nil)
      item = super(name, bit_offset, bit_size, data_type, array_size, endianness, overflow)
      packet_define_item(item, format_string, read_conversion, write_conversion, id_value)
    end

    # Add an item to the packet by adding it to the items hash. It also
    # resizes the buffer to accommodate the new item.
    #
    # @param item [PacketItem] Item to add to the packet
    # @return [PacketItem] The same packet item
    def define(item)
      item = super(item)
      update_id_items(item)
      update_limits_items_cache(item)
      update_obfuscated_items_cache(item)
      item
    end

    # Define an item at the end of the packet. This creates a new instance of the
    # item_class as given in the constructor and adds it to the items hash. It
    # also resizes the buffer to accommodate the new item.
    #
    # @param name (see #define_item)
    # @param bit_size (see #define_item)
    # @param data_type (see #define_item)
    # @param array_size (see #define_item)
    # @param endianness (see #define_item)
    # @param overflow (see #define_item)
    # @param format_string (see #define_item)
    # @param read_conversion (see #define_item)
    # @param write_conversion (see #define_item)
    # @param id_value (see #define_item)
    # @return (see #define_item)
    def append_item(name, bit_size, data_type, array_size = nil, endianness = @default_endianness, overflow = :ERROR, format_string = nil, read_conversion = nil, write_conversion = nil, id_value = nil)
      item = super(name, bit_size, data_type, array_size, endianness, overflow)
      packet_define_item(item, format_string, read_conversion, write_conversion, id_value)
    end

    # @param item [StructureItem] item to make a parent item for a structure
    # @param structure [Structure] structure to associate with the parent item
    def structurize_item(item, structure)
      item.structure = structure
      item.hidden = true
      structure.sorted_items.each do |sorted_item|
        next if RESERVED_ITEM_NAMES.include?(sorted_item.name)
        cloned_item = sorted_item.clone
        cloned_item.key = cloned_item.name
        cloned_item.name = "#{item.name}.#{cloned_item.name}"
        cloned_item.parent_item = item.name
        cloned_item.bit_offset = item.bit_offset
        # Each copy of the structure gets its own custom limits history
        cloned_item.limits.renew_custom if cloned_item.limits_custom
        if sorted_item.bit_size <= 0
          cloned_item.bit_size = item.bit_size
        end
        define(cloned_item)
      end
    end

    # (see Structure#get_item)
    def get_item(name)
      return super(name)
    rescue ArgumentError
      raise "Item '#{@target_name} #{@packet_name} #{name.upcase}' does not exist (Packet)"
    end

    # Read an item in the packet
    #
    # @param item [PacketItem] Instance of PacketItem or one of its subclasses
    # @param value_type [Symbol] How to convert the item before returning it.
    #   Must be one of {VALUE_TYPES}
    # @param buffer (see Structure#read_item)
    # @param given_raw Given raw value to optimize
    # @return The value
    #   :FORMATTED values are always returned as Strings
    #   :RAW values will match their data_type
    #   :CONVERTED values can be any type
    def read_item(item, value_type = :CONVERTED, buffer = @buffer, given_raw = nil)
      if given_raw
        # Must clone this since value is returned
        value = given_raw.clone
      else
        value = super(item, :RAW, buffer)
      end
      # An item beyond the end of a short buffer reads as nil (ALLOW_SHORT).
      # Conversions, states and format strings can't be applied to a nil value.
      return nil if value.nil? && @short_buffer_allowed && item.data_type != :DERIVED

      derived_raw = false
      if item.data_type == :DERIVED && value_type == :RAW
        value_type = :CONVERTED
        derived_raw = true
      end
      case value_type
      when :RAW
        # Done above
      when :CONVERTED, :FORMATTED, :WITH_UNITS
        if item.read_conversion
          using_cached_value = false

          check_cache = buffer.equal?(@buffer)
          if check_cache and @read_conversion_cache
            synchronize_allow_reads() do
              if @read_conversion_cache[item]
                value = @read_conversion_cache[item]

                # Make sure cached value is not modified by anyone by creating
                # a deep copy
                if String === value
                  value = value.clone
                elsif Array === value
                  value = Marshal.load(Marshal.dump(value))
                end

                using_cached_value = true
              end
            end
          end

          unless using_cached_value
            if item.array_size
              value.map! do |val, _index|
                item.read_conversion.call(val, self, buffer)
              end
            else
              value = item.read_conversion.call(value, self, buffer)
            end
            if check_cache
              synchronize_allow_reads() do
                @read_conversion_cache ||= {}
                @read_conversion_cache[item] = value

                # Make sure cached value is not modified by anyone by creating
                # a deep copy
                if String === value
                  value = value.clone
                elsif Array === value
                  value = Marshal.load(Marshal.dump(value))
                end
              end
            end
          end
        end

        # Derived raw values perform read_conversions but nothing else
        return value if derived_raw

        # Convert from value to state if possible
        if item.states
          if Array === value
            value = value.map do |val, _index|
              if item.states.key(val)
                item.states.key(val)
              elsif item.states.values.include?(ANY_STATE)
                item.states.key(ANY_STATE)
              else
                apply_format_string_and_units(item, val, value_type)
              end
            end
          else
            state_value = item.states.key(value)
            if state_value
              value = state_value
            elsif item.states.values.include?(ANY_STATE)
              value = item.states.key(ANY_STATE)
            else
              value = apply_format_string_and_units(item, value, value_type)
            end
          end
        else
          if Array === value
            value = value.map do |val, _index|
              apply_format_string_and_units(item, val, value_type)
            end
          else
            value = apply_format_string_and_units(item, value, value_type)
          end
        end
      else
        # Trim a potentially long string (like if they accidentally pass buffer as value_type)
        if value_type.to_s.length > 10
          value_type = value_type.to_s[0...10]
          # Ensure we're not trying to output binary
          value_type = value_type.simple_formatted unless value_type.is_printable?
          value_type += '...'
        end
        raise ArgumentError, "Unknown value type '#{value_type}', must be :RAW, :CONVERTED or :FORMATTED"
      end
      return value
    end

    # Read a list of items in the structure
    #
    # @param items [StructureItem] Array of PacketItem or one of its subclasses
    # @param value_type [Symbol] Value type to read for every item
    # @param buffer [String] The binary buffer to read the items from
    # @return Hash of read names and values
    def read_items(items, value_type = :RAW, buffer = @buffer, _raw_value = nil)
      buffer = allocate_buffer_if_needed() unless buffer
      if value_type == :RAW
        result = super(items, value_type, buffer)
        # Must handle DERIVED special
        items.each do |item|
          if item.data_type == :DERIVED
            result[item.name] = read_item(item, value_type, buffer)
          end
        end
      else
        result = {}
        items.each do |item|
          result[item.name] = read_item(item, value_type, buffer)
        end
      end
      return result
    end

    # Write an item in the packet
    #
    # @param item [PacketItem] Instance of PacketItem or one of its subclasses
    # @param value (see Structure#write_item)
    # @param value_type (see #read_item)
    # @param buffer (see Structure#write_item)
    def write_item(item, value, value_type = :CONVERTED, buffer = @buffer)
      case value_type
      when :RAW
        super(item, value, value_type, buffer)
      when :CONVERTED
        if item.states
          # Convert from state to value if possible
          state_value = item.states[value.to_s.upcase]
          value = state_value if state_value
        end
        if item.write_conversion
          value = item.write_conversion.call(value, self, buffer)
        else
          raise "Cannot write DERIVED item #{item.name} without a write conversion" if item.data_type == :DERIVED and @accessor.enforce_derived_write_conversion(item)
        end
        begin
          super(item, value, :RAW, buffer)
        rescue ArgumentError => e
          if item.states and String === value and e.message =~ /invalid value for/
            raise "Unknown state '#{value}' for #{item.name}, must be one of #{item.states.keys.join(', ')}"
          else
            raise e
          end
        end
      when :FORMATTED, :WITH_UNITS
        raise ArgumentError, "Invalid value type on write: #{value_type}"
      else
        # Trim potentially long string (like if they accidentally pass buffer as value_type)
        if value_type.to_s.length > 10
          value_type = value_type.to_s[0...10]
          # Ensure we're not trying to output binary
          value_type = value_type.simple_formatted unless value_type.is_printable?
          value_type += '...'
        end
        raise ArgumentError, "Unknown value type '#{value_type}', must be :RAW, :CONVERTED or :FORMATTED"
      end
      if @read_conversion_cache
        synchronize() do
          @read_conversion_cache.clear
        end
      end
    end

    # Write values to the buffer based on the item definitions
    #
    # @param items [StructureItem] Array of StructureItem or one of its subclasses
    # @param value [Object] Array of values based on the item definitions.
    # @param value_type [Symbol] Value type of each item to write
    # @param buffer [String] The binary buffer to write the values to
    def write_items(items, values, value_type = :RAW, buffer = @buffer)
      buffer = allocate_buffer_if_needed() unless buffer
      if value_type == :RAW
        return super(items, values, value_type, buffer)
      else
        items.each_with_index do |item, index|
          write_item(item, values[index], value_type, buffer)
        end
      end
      return buffer
    end

    # Read an item in the packet by name
    #
    # @param name [String] Name of the item to read
    # @param value_type (see #read_item)
    # @param buffer (see #read_item)
    # @return (see #read_item)
    def read(name, value_type = :CONVERTED, buffer = @buffer)
      return super(name, value_type, buffer)
    end

    # Write an item in the packet by name
    #
    # @param name [String] Name of the item to write
    # @param value (see #write_item)
    # @param value_type (see #write_item)
    # @param buffer (see #write_item)
    def write(name, value, value_type = :CONVERTED, buffer = @buffer)
      super(name, value, value_type, buffer)
    end

    # Read all items in the packet into an array of arrays
    #   [[item name, item value], ...]
    #
    # @param value_type (see #read_item)
    # @param buffer (see Structure#read_all)
    # @param top (See Structure#read_all)
    # @return (see Structure#read_all)
    def read_all(value_type = :CONVERTED, buffer = @buffer, top = true)
      return super(value_type, buffer, top)
    end

    # Read all items in the packet into an array of arrays
    #   [[item name, item value], [item limits state], ...]
    #
    # @param value_type (see #read_all)
    # @param buffer (see #read_all)
    # @return [Array<String, Object, Symbol|nil>] Returns an Array consisting
    #   of [item name, item value, item limits state] where the item limits
    #   state can be one of {OpenC3::Limits::LIMITS_STATES}
    def read_all_with_limits_states(value_type = :CONVERTED, buffer = @buffer)
      result = nil
      synchronize_allow_reads(true) do
        result = read_all(value_type, buffer, false).map! do |array|
          array << @items[array[0]].limits_state
        end
      end
      return result
    end

    # Create a string that shows the name and value of each item in the packet
    #
    # @param value_type (see #read_item)
    # @param indent (see Structure#formatted)
    # @param buffer (see Structure#formatted)
    # @param ignored (see Structure#ignored)
    # @return (see Structure#formatted)
    def formatted(value_type = :CONVERTED, indent = 0, buffer = @buffer, ignored = nil)
      return super(value_type, indent, buffer, ignored)
    end

    # Restore all items in the packet to their default value
    #
    # @param buffer [String] Raw buffer of binary data
    # @param skip_item_names [Array] Array of item names to skip
    # @param use_templase [Boolean] Apply template before setting defaults (or not)
    def restore_defaults(buffer = @buffer, skip_item_names = nil, use_template = true)
      buffer = allocate_buffer_if_needed() unless buffer
      upcase_skip_item_names = skip_item_names.map(&:upcase) if skip_item_names
      buffer.replace(@template) if @template and use_template
      @sorted_items.each do |item|
        next if RESERVED_ITEM_NAMES.include?(item.name)

        if item.structure
          unless skip_item_names and upcase_skip_item_names.include?(item.name)
            item.structure.restore_defaults(item.structure.buffer(false), skip_item_names, use_template)
            write_item(item, item.structure.buffer(false), :RAW, buffer)
          end
        elsif not item.default.nil? and not item.parent_item
          # Skip writing default for accessor-based items when template is used
          # The template already contains the correct default value
          # Only skip if key is explicitly set (different from item name) - this distinguishes
          # JsonAccessor (key="$.field") from TemplateAccessor (key=name="FIELD")
          next if item.key and item.key != item.name and @template and use_template
          next if skip_item_names and upcase_skip_item_names.include?(item.name)

          begin
            write_item(item, item.default, :CONVERTED, buffer)
          rescue ArgumentError => e
            # Name the item since the accessor error doesn't
            raise ArgumentError, "#{@target_name} #{@packet_name} #{item.name} default value: #{e.message}", e.backtrace
          end
        end
      end
    end

    # Define the reserved items on the current telemetry packet
    def define_reserved_items
      item = define_item('PACKET_TIMESECONDS', 0, 0, :DERIVED, nil, @default_endianness,
                         :ERROR, '%0.6f', PacketTimeSecondsConversion.new)
      item.description = 'OpenC3 Packet Time (UTC, Floating point, Unix epoch)'
      item = define_item('PACKET_TIMEFORMATTED', 0, 0, :DERIVED, nil, @default_endianness,
                         :ERROR, nil, PacketTimeFormattedConversion.new)
      item.description = 'OpenC3 Packet Time (Local time zone, Formatted string)'
      item = define_item('RECEIVED_TIMESECONDS', 0, 0, :DERIVED, nil, @default_endianness,
                         :ERROR, '%0.6f', ReceivedTimeSecondsConversion.new)
      item.description = 'OpenC3 Received Time (UTC, Floating point, Unix epoch)'
      item = define_item('RECEIVED_TIMEFORMATTED', 0, 0, :DERIVED, nil, @default_endianness,
                         :ERROR, nil, ReceivedTimeFormattedConversion.new)
      item.description = 'OpenC3 Received Time (Local time zone, Formatted string)'
      item = define_item('RECEIVED_COUNT', 0, 0, :DERIVED, nil, @default_endianness,
                         :ERROR, nil, ReceivedCountConversion.new)
      item.description = 'OpenC3 packet received count'
    end

    # Reset the packet to just derived items
    def clear_all_non_derived_items
      @defined_length = 0
      @defined_length_bits = 0
      @pos_bit_size = 0
      @neg_bit_size = 0
      @fixed_size = true
      @short_buffer_allowed = false
      @id_items = nil
      @limits_items = nil
      @obfuscated_items = []
      new_items = {}
      new_sorted_items = []
      @items.each do |name, item|
        if item.data_type == :DERIVED
          new_items[name] = item
        end
      end
      @sorted_items.each do |item|
        if item.data_type == :DERIVED
          new_sorted_items << item
        end
      end
      @items = new_items
      @sorted_items = new_sorted_items
      clear_config_name()
    end

    # Enable limits on an item by name
    #
    # @param name [String] Name of the item to enable limits
    def enable_limits(name)
      get_item(name).limits.enabled = true
    end

    # Disable limits on an item by name
    #
    # @param name [String] Name of the item to disable limits
    def disable_limits(name)
      item = get_item(name)
      item.limits.enabled = false
      # Forget the previous values so change limits restart cleanly when re-enabled
      item.limits.last_value = nil
      item.limits.last_stored_value = nil
      reset_custom_limits(item)
      # Only report an actual change. Disabling an item that is already disabled
      # (nil) must not fire the callback, because sync_system re-disables every
      # persisted-disabled item and each callback publishes a limits event.
      clear_limits_state(item)
    end

    # Clear the limits state of items which have no limits in the given limits
    # set. Items don't have to define every limits set (not even DEFAULT) so
    # changing the limits set can leave an item without limits. Its state is
    # cleared right away rather than on the next packet so it doesn't keep
    # reporting an out of limits state from the previous limits set. An item
    # with STATE is cleared when its current state has no color in the limits
    # set or DEFAULT.
    #
    # Also resets the custom limits of every limits set which isn't active for
    # the item, so custom limits which become active again start without
    # history from before the change.
    #
    # @param limits_set [Symbol] The new current limits set
    # @param changed_to [Symbol] The limits set the change being handled switched
    #   to. When several changes are queued, an older change can be handled after
    #   the current limits set has moved on. Its custom limits are reset based on
    #   the set it switched to, so a set that was left and became current again
    #   still loses its history. Defaults to limits_set.
    def clear_limits_states_without_set(limits_set, changed_to: limits_set)
      # The limits change callback treats changes while a stored packet is being
      # processed as historical (e.g. decom doesn't update the current limits) but
      # this clear comes from the limits set change, not the last packet
      stored = @stored
      return unless @limits_items

      limits_set = limits_set.to_s.upcase.intern
      changed_to = changed_to.to_s.upcase.intern
      @stored = false
      @limits_items.each do |item|
        if item.states
          next unless state_limits_cleared_by_set?(item, limits_set)
        else
          values = item.limits.values
          custom = item.limits.custom
          reset_custom_limits(item, except: item.limits.resolve_set(changed_to)) if custom
          next unless values || custom
          next if values && (values[limits_set] || values[:DEFAULT])
          next if custom && (custom[limits_set] || custom[:DEFAULT])
        end

        clear_limits_state(item)
      end
    ensure
      @stored = stored
    end

    # Add an item to the limits items cache if necessary.
    # You MUST call this after adding limits to an item
    # This is an optimization so we don't have to iterate through all the items when
    # checking for limits.
    def update_limits_items_cache(item)
      if item.limits_values || item.limits_change_type || item.limits_custom || item.state_colors || item.limits_state_colors
        @limits_items ||= []
        @limits_items_hash ||= {}
        unless @limits_items_hash[item]
          @limits_items << item
          @limits_items_hash[item] = true
        end
      end
    end

    # Add an item to the obfuscate items cache if necessary.
    # You MUST call this after adding obfuscation to an item
    # This is an optimization so we don't have to iterate through all the items when
    # checking for obfuscation.
    def update_obfuscated_items_cache(item)
      if item.obfuscate
        @obfuscated_items ||= []
        @obfuscated_items_hash ||= {}
        unless @obfuscated_items_hash[item]
          @obfuscated_items << item
          @obfuscated_items_hash[item] = true
        end
      end
    end

    # Return an array of arrays indicating all items in the packet that are out of limits
    #   [[target name, packet name, item name, item limits state], ...]
    #
    # @return [Array<Array<String, String, String, Symbol>>]
    def out_of_limits
      items = []
      return items unless @limits_items

      @limits_items.each do |item|
        if item.limits.enabled && item.limits.state &&
           PacketItemLimits::OUT_OF_LIMITS_STATES.include?(item.limits.state)
          items << [@target_name, @packet_name, item.name, item.limits.state]
        end
      end
      return items
    end

    # Check all the items in the packet against their defined limits. Update
    # their internal limits state and persistence and call the
    # limits_change_callback as necessary.
    #
    # @param limits_set [Symbol] Which limits set to check the item values
    #   against.
    # @param ignore_persistence [Boolean] Whether to ignore persistence when
    #   checking for out of limits
    def check_limits(limits_set = :DEFAULT, ignore_persistence = false)
      return unless @limits_items

      @limits_items.each do |item|
        # Verify limits monitoring is enabled for this item
        if item.limits.enabled
          value = read_item(item)

          # Skip limits checking if value is nil (item outside buffer bounds)
          next if value.nil?

          # Handle state monitoring and value monitoring differently
          if item.states
            handle_limits_states(item, value, limits_set, ignore_persistence)
          elsif item.limits.change_type
            handle_limits_change(item, value, ignore_persistence)
          elsif (custom = item.limits.custom_for(limits_set))
            handle_limits_custom(item, value, custom, item.limits.resolve_set(limits_set), ignore_persistence)
          elsif item.limits.values
            handle_limits_values(item, value, limits_set, ignore_persistence)
          else
            # Custom limits in other limits sets but none for this one
            clear_limits_state(item)
          end
        end
      end
    end

    # Reset temporary packet data
    # This includes packet received time, received count, and processor state
    def reset
      # The SYSTEM META packet is a special case that does not get reset
      return if @target_name == 'SYSTEM' && @packet_name == 'META'

      @received_time = nil
      @received_count = 0
      @stored = false
      @extra = nil
      if @read_conversion_cache
        synchronize() do
          @read_conversion_cache.clear
        end
      end
      return unless @processors

      @processors.each do |_processor_name, processor|
        processor.reset
      end
    end

    # Make a light weight clone of this packet. This only creates a new buffer
    # of data and clones the processors. The defined packet items are the same.
    #
    # @return [Packet] A copy of the current packet with a new underlying
    #   buffer of data and processors
    def clone
      packet = super()
      if packet.instance_variable_get("@processors".freeze)
        packet.instance_variable_set("@processors".freeze, packet.processors.clone)
        packet.processors.each do |processor_name, processor|
          packet.processors[processor_name] = processor.clone
        end
      end
      packet.instance_variable_set("@read_conversion_cache".freeze, nil)
      packet.extra = packet.extra.deep_dup if packet.extra
      packet
    end
    alias dup clone

    def update_id_items(item)
      if item.id_value
        @id_items ||= []
        # Add to Id Items
        unless @id_items.empty?
          last_item = @id_items[-1]
          @id_items << item
          # If the current item or last item have a negative offset then we have
          # to re-sort. We also re-sort if the current item is less than the last
          # item because we are inserting.
          if last_item.bit_offset <= 0 or item.bit_offset <= 0 or item.bit_offset < last_item.bit_offset
            @id_items = @id_items.sort
          end
        else
          @id_items << item
        end
      end
      item
    end

    def to_config(cmd_or_tlm)
      config = ''

      if cmd_or_tlm == :TELEMETRY
        config << "TELEMETRY #{@target_name.to_s.quote_if_necessary} #{@packet_name.to_s.quote_if_necessary} #{@default_endianness} \"#{@description}\"\n"
      else
        config << "COMMAND #{@target_name.to_s.quote_if_necessary} #{@packet_name.to_s.quote_if_necessary} #{@default_endianness} \"#{@description}\"\n"
      end
      if @subpacketizer
        config << "  SUBPACKETIZER #{@subpacketizer.class} #{@subpacketizer.args.map { |a| a.to_s.quote_if_necessary }.join(" ")}\n"
      end
      if @accessor.class.to_s != 'OpenC3::BinaryAccessor'
        config << "  ACCESSOR #{@accessor.class} #{@accessor.args.map { |a| a.to_s.quote_if_necessary }.join(" ")}\n"
      end
      if @validator
        config << "  VALIDATOR #{@validator.class} #{@validator.args.map { |a| a.to_s.quote_if_necessary }.join(" ")}\n"
      end
      if @template
        config << "  TEMPLATE_BASE64 #{Base64.strict_encode64(@template)}\n"
      end
      config << "  ALLOW_SHORT\n" if @short_buffer_allowed
      config << "  HAZARDOUS #{@hazardous_description.to_s.quote_if_necessary}\n" if @hazardous
      config << "  DISABLE_MESSAGES\n" if @messages_disabled
      config << "  CATCHALL" if @catchall
      if @virtual
        config << "  VIRTUAL\n"
      elsif @disabled
        config << "  DISABLED\n"
      elsif @hidden
        config << "  HIDDEN\n"
      end
      if @subpacket
        config << "  SUBPACKET\n"
      end
      if @restricted
        config << "  RESTRICTED\n"
      end

      if @processors
        @processors.each do |_processor_name, processor|
          config << processor.to_config
        end
      end

      if @meta
        @meta.each do |key, values|
          config << "  META #{key.to_s.quote_if_necessary} #{values.map { |a| a.to_s.quote_if_necessary }.join(" ")}\n"
        end
      end

      # Items with derived items last
      @sorted_items.each do |item|
        if item.data_type != :DERIVED
          config << item.to_config(cmd_or_tlm, @default_endianness)
        end
      end
      @sorted_items.each do |item|
        if item.data_type == :DERIVED
          unless RESERVED_ITEM_NAMES.include?(item.name)
            config << item.to_config(cmd_or_tlm, @default_endianness)
          end
        end
      end

      if @response
        config << "  RESPONSE #{@response[0].to_s.quote_if_necessary} #{@response[1].to_s.quote_if_necessary}\n"
      end
      if @error_response
        config << "  ERROR_RESPONSE #{@error_response[0].to_s.quote_if_necessary} #{@error_response[1].to_s.quote_if_necessary}\n"
      end
      if @screen
        config << "  SCREEN #{@screen[0].to_s.quote_if_necessary} #{@screen[1].to_s.quote_if_necessary}\n"
      end
      if @related_items
        @related_items.each do |target_name, packet_name, item_name|
          config << "  RELATED_ITEM #{target_name.to_s.quote_if_necessary} #{packet_name.to_s.quote_if_necessary} #{item_name.to_s.quote_if_necessary}\n"
        end
      end
      if @ignore_overlap
        config << "  IGNORE_OVERLAP\n"
      end
      config
    end

    def as_json(*a)
      config = {}
      config['target_name'] = @target_name.to_s
      config['packet_name'] = @packet_name.to_s
      config['endianness'] = @default_endianness.to_s
      config['description'] = @description
      config['short_buffer_allowed'] = true if @short_buffer_allowed
      config['hazardous'] = true if @hazardous
      config['hazardous_description'] = @hazardous_description.to_s if @hazardous_description
      config['messages_disabled'] = true if @messages_disabled
      config['catchall'] = true if @catchall
      config['disabled'] = true if @disabled
      config['hidden'] = true if @hidden
      config['virtual'] = true if @virtual
      config['subpacket'] = true if @subpacket
      config['subpacketizer'] = @subpacketizer.class.to_s if @subpacketizer
      config['restricted'] = true if @restricted
      config['accessor'] = @accessor.class.to_s
      config['accessor_args'] = @accessor.args
      config['validator'] = @validator.class.to_s if @validator
      config['template'] = Base64.strict_encode64(@template) if @template
      config['config_name'] = self.config_name
      config['obfuscated_items'] = @obfuscated_items&.map(&:name) || []

      if @processors
        processors = []
        @processors.each do |_processor_name, processor|
          processors << processor.as_json(*a)
        end
        config['processors'] = processors
      end

      config['meta'] = @meta if @meta

      items = []
      config['items'] = items
      # Items with derived items last
      @sorted_items.each do |item|
        if item.data_type != :DERIVED
          item_hash = item.as_json(*a)
          # For accessor-based items with a template, extract the default from the template
          # Only extract for items with explicit keys (different from item name) - this distinguishes
          # JsonAccessor (key="$.field") from TemplateAccessor (key=name="FIELD")
          if item.key and item.key != item.name and @template
            begin
              template_value = read_item_from_template(item)
              item_hash['default'] = template_value unless template_value.nil?
            rescue => e
              # If we can't read from template, keep the original default
              Logger.debug("Could not read template default for #{@target_name} #{@packet_name} #{item.name}: #{e.message}")
            end
          end
          items << item_hash
        end
      end
      @sorted_items.each do |item|
        if item.data_type == :DERIVED
          items << item.as_json(*a)
        end
      end
      if @response
        config['response'] = @response
      end
      if @error_response
        config['error_response'] = @error_response
      end
      if @screen
        config['screen'] = @screen
      end
      if @related_items
        config['related_items'] = @related_items
      end
      config['ignore_overlap'] = true if @ignore_overlap
      config['ontology'] = @ontology if @ontology

      config
    end

    def decom(include_limits_states: true)
      # Read all the RAW at once because this could be optimized by the accessor
      json_hash = read_items(@sorted_items)

      # Now read all other value types - no accessor required
      @sorted_items.each do |item|
        if item.hidden
          json_hash.delete(item.name)
        elsif @missing_items&.include?(item.name)
          json_hash[item.name] = nil
        else
          given_raw = json_hash[item.name]
          if item.states or (item.read_conversion and item.data_type != :DERIVED)
            json_hash["#{item.name}__C"] = read_item(item, :CONVERTED, @buffer, given_raw)
          end
          if item.format_string or item.units
            json_hash["#{item.name}__F"] = read_item(item, :FORMATTED, @buffer, given_raw)
          end
          if include_limits_states
            limits_state = item.limits_state
          end
          if limits_state
            json_hash["#{item.name}__L"] = limits_state
          end
        end
      end

      json_hash
    end

    # Performs packet specific processing on the packet.
    # Intended to only be run once for each packet received
    def process(buffer = @buffer)
      return unless @processors

      @processors.each do |_processor_name, processor|
        processor.call(self, buffer)
      end
    end

    def subpacketize
      if @subpacketizer
        return @subpacketizer.call(self)
      else
        return [self]
      end
    end

    def obfuscate()
      return unless @buffer
      return unless @obfuscated_items

      # Given values hold the plaintext the user sent, so drop them for obfuscated items
      if @given_values
        obfuscated_names = @obfuscated_items.map { |item| item.name.upcase }
        @given_values.delete_if { |key, _| obfuscated_names.include?(key.to_s.upcase) }
      end

      @obfuscated_items.each do |item|
        next if item.data_type == :DERIVED

        begin
          current_value = read(item.name, :RAW)

          case current_value
          when Hash
            obfuscated_value = {}
          when Array
            # For arrays, create a new array of zeros with the same size
            case item.data_type
            when :INT, :UINT
              obfuscated_value = Array.new(current_value.size, 0)
            when :FLOAT
              obfuscated_value = Array.new(current_value.size, 0.0)
            when :STRING, :BLOCK
              obfuscated_value = Array.new(current_value.size) { |i|
                "\x00" * current_value[i].length if current_value[i]
              }
            when :BOOL, :ARRAY, :OBJECT, :ANY
              obfuscated_value = []
            else
              obfuscated_value = Array.new(current_value.size, 0)
            end
          when String
            # For strings/blocks, create null bytes of the same length
            obfuscated_value = "\x00" * current_value.length
          else
            case item.data_type
            when :INT, :UINT
              obfuscated_value = 0
            when :FLOAT
              obfuscated_value = 0.0
            when :BOOL
              obfuscated_value = false
            else
              obfuscated_value = 0
            end
          end
          write(item.name, obfuscated_value, :RAW)
        rescue => e
          Logger.instance.error "#{item.name} obfuscation failed with error: #{e.message}"
          next
        end
      end
    end

    protected

    # Read item value from template, handling PythonProxy accessors
    # For PythonProxy, parse template directly since the proxy's class method returns a string
    def read_item_from_template(item)
      accessor_class = @accessor.class

      # For PythonProxy, accessor.class returns the class name as a string
      # We need to parse the template directly based on the accessor type
      if accessor_class.is_a?(String)
        case accessor_class
        when 'JsonAccessor'
          return read_json_template_item(item)
        when 'CborAccessor'
          return read_cbor_template_item(item)
        when 'XmlAccessor'
          return read_xml_template_item(item)
        else
          # Unknown accessor type - can't read from template
          return nil
        end
      else
        # Normal accessor - use the class method
        return accessor_class.read_item(item, @template)
      end
    end

    # Parse JSON template and extract item value using JSONPath key
    def read_json_template_item(item)
      require 'json'
      require 'jsonpath'
      json_data = JSON.parse(@template.to_s, allow_nan: true, create_additions: true)
      JsonPath.new(item.key).first(json_data)
    end

    # Parse CBOR template and extract item value using JSONPath key
    def read_cbor_template_item(item)
      require 'cbor'
      require 'jsonpath'
      cbor_data = CBOR.decode(@template.to_s)
      JsonPath.new(item.key).first(cbor_data)
    end

    # Parse XML template and extract item value using XPath key
    def read_xml_template_item(item)
      require 'nokogiri'
      doc = Nokogiri::XML(@template.to_s)
      node = doc.xpath(item.key).first
      return nil unless node
      node.text
    end

    # Determine the limits state of an item with STATE from the color of its
    # current state
    def handle_limits_states(item, value, limits_set, ignore_persistence)
      # Remember the state the limits state comes from so a limits set change
      # can check its color without reading the buffer, which may hold a stored
      # packet that wasn't limits checked
      item.limits.last_value = value
      update_limits_state(item, value, state_limits_color(item, value, limits_set), ignore_persistence)
    end

    # The color of a state in a limits set. A limits set gives the colors that
    # differ from the DEFAULT colors so a state it doesn't list uses its
    # DEFAULT color.
    def state_limits_color(item, value, limits_set)
      set_colors = item.limits.state_colors ? item.limits.state_colors[limits_set] : nil
      return set_colors[value] if set_colors && set_colors.key?(value)

      item.state_colors ? item.state_colors[value] : nil
    end

    # Whether changing to the limits set leaves an item with STATE without a
    # color for its current state, so its limits state (and any pending
    # persistence count) should be cleared. The current state is the last one
    # check_limits evaluated, not the buffer, because the buffer may hold a
    # stored packet that wasn't limits checked, and reading it runs conversions
    # that can raise.
    def state_limits_cleared_by_set?(item, limits_set)
      # Without colors in the limits set or DEFAULT no state has a color
      set_colors = item.limits.state_colors ? item.limits.state_colors[limits_set] : nil
      return true if (item.state_colors.nil? || item.state_colors.empty?) && (set_colors.nil? || set_colors.empty?)

      # Not checked since limits were enabled so there's no state to clear
      value = item.limits.last_value
      !value.nil? && state_limits_color(item, value, limits_set).nil?
    end

    def handle_limits_values(item, value, limits_set, ignore_persistence)
      # Retrieve limits settings for the specified limits_set
      limits = item.limits.values[limits_set]

      # Use the default limits set if limits aren't specified for the
      # particular limits set
      limits = item.limits.values[:DEFAULT] unless limits

      # Items don't have to define the DEFAULT limits set. Without limits for
      # this limits set the item has no limits state.
      unless limits
        clear_limits_state(item)
        return
      end

      # Extract limits from array
      red_low     = limits[0]
      yellow_low  = limits[1]
      yellow_high = limits[2]
      red_high    = limits[3]
      green_low   = limits[4]
      green_high  = limits[5]
      limits_state = nil

      # Any of the red and yellow limits can be nil. A missing yellow limit
      # goes straight from green to red like a yellow limit equal to the red
      # limit. A missing red limit never goes red. With neither, that side
      # never leaves green.
      yellow_low = red_low if yellow_low.nil?
      yellow_high = red_high if yellow_high.nil?

      # Determine the limits_state based on the limits values and the current
      # value of the item
      if yellow_low.nil? || value > yellow_low
        if yellow_high.nil? || value < yellow_high
          if green_low
            if value < green_high
              if value > green_low
                limits_state = :BLUE
              else
                limits_state = :GREEN_LOW
              end
            else
              limits_state = :GREEN_HIGH
            end
          else
            limits_state = :GREEN
          end
        elsif red_high.nil? || value < red_high
          limits_state = :YELLOW_HIGH
        else
          limits_state = :RED_HIGH
        end
      else # value <= yellow_low
        if red_low.nil? || value > red_low
          limits_state = :YELLOW_LOW
        else
          limits_state = :RED_LOW
        end
      end

      update_limits_state(item, value, limits_state, ignore_persistence)
    end

    # Determine the limits state of an item with custom limits by calling the
    # custom limits code. Errors and invalid states clear the limits state and
    # are logged at most once a minute per item so a broken class doesn't
    # flood the log.
    def handle_limits_custom(item, value, custom, limits_set, ignore_persistence)
      begin
        limits_state = custom.call(value, self, item, limits_set)
        # Accept 'RED' or :red as well as :RED
        limits_state = limits_state.to_s.upcase.intern if String === limits_state || Symbol === limits_state
        unless PacketItemLimits::CUSTOM_STATES.include?(limits_state)
          log_custom_limits_error(item, "#{PacketItemLimits.custom_name(custom)} returned invalid limits state #{limits_state.inspect}")
          limits_state = nil
        end
      rescue StandardError, ScriptError => e
        log_custom_limits_error(item, "#{PacketItemLimits.custom_name(custom)} failed: #{e.message}")
        limits_state = nil
      end

      if limits_state.nil?
        clear_limits_state(item)
      else
        update_limits_state(item, value, limits_state, ignore_persistence)
      end
    end

    CUSTOM_LIMITS_ERROR_LOG_PERIOD = 60

    def log_custom_limits_error(item, message)
      @custom_limits_error_times ||= {}
      now = Time.now
      last = @custom_limits_error_times[item.name]
      return if last && (now - last) < CUSTOM_LIMITS_ERROR_LOG_PERIOD

      @custom_limits_error_times[item.name] = now
      Logger.error("#{@target_name} #{@packet_name} #{item.name} custom limits #{message}")
    end

    # Call reset on the custom limits objects of an item
    # @param except [Symbol, nil] Limits set whose custom limits are left alone
    def reset_custom_limits(item, except: nil)
      return unless item.limits.custom

      item.limits.custom.each do |limits_set, custom|
        next if limits_set == except
        # Python custom limits only run in Python processes
        next if OpenC3::PythonProxy === custom

        custom.reset
      rescue StandardError, ScriptError => e
        Logger.error("#{@target_name} #{@packet_name} #{item.name} custom limits reset failed: #{e.message}")
      end
    end

    # Determine the limits state of an item with change limits (SEQUENCE,
    # CHANGE, or STATIC) by comparing the value to the previous value.
    # Stored packets are compared against the previous stored value so a
    # stored telemetry dump doesn't interleave with realtime values.
    def handle_limits_change(item, value, ignore_persistence)
      if @stored
        last_value = item.limits.last_stored_value
        item.limits.last_stored_value = value
      else
        last_value = item.limits.last_value
        item.limits.last_value = value
      end

      if last_value.nil?
        # The first value has nothing to compare against so it is GREEN
        ok = true
      else
        case item.limits.change_type
        when :SEQUENCE
          ok = (value.is_a?(Numeric) && last_value.is_a?(Numeric) && value == next_sequence_value(item, last_value))
        when :CHANGE
          ok = (value != last_value)
        else # :STATIC
          ok = (value == last_value)
        end
      end
      limits_state = ok ? :GREEN : item.limits.change_color

      update_limits_state(item, value, limits_state, ignore_persistence)
    end

    # @return [Numeric] The value expected after last_value in a SEQUENCE.
    #   Raw integer items roll over at the limit of their bit size.
    def next_sequence_value(item, last_value)
      next_value = last_value + item.limits.sequence_step
      if !item.read_conversion && item.bit_size > 0
        case item.data_type
        when :UINT
          return next_value % (2**item.bit_size)
        when :INT
          half = 2**(item.bit_size - 1)
          return ((next_value + half) % (2**item.bit_size)) - half
        else
          # FLOAT and DERIVED values don't roll over
          return next_value
        end
      end
      next_value
    end

    # Clear the limits state of an item and report the change. Clearing ignores
    # persistence and isn't logged since the item isn't out of limits.
    def clear_limits_state(item)
      # Reset a pending persistence count even without a state so a disabled
      # item restarts persistence when it is re-enabled
      item.limits.persistence_count = 0
      old_limits_state = item.limits.state
      # Restart persistence even if the state is already nil so an interrupted
      # run of out of limits values doesn't count toward persistence
      item.limits.persistence_count = 0
      return if old_limits_state.nil?

      item.limits.state = nil
      @limits_change_callback.call(self, item, old_limits_state, nil, false) if @limits_change_callback
    end

    # Update the item limits state, applying persistence, and call the
    # limits_change_callback if the state changes
    def update_limits_state(item, value, limits_state, ignore_persistence)
      if item.limits.state != limits_state # limits state has changed
        # Save old limits state for use in the callback
        old_limits_state = item.limits.state

        item.limits.persistence_count += 1

        # Check for item to achieve its persistence which means we
        # have to update the state and call the callback
        # Note when going back to green (or blue) persistence is ignored
        if (item.limits.persistence_count >= item.limits.persistence_setting) || ignore_persistence
          item.limits.state = limits_state

          # Additional actions for limits change. Changing to a state without
          # a color (nil) isn't logged.
          @limits_change_callback.call(self, item, old_limits_state, value, !limits_state.nil?) if @limits_change_callback

          # Clear persistence since we've entered a new state
          item.limits.persistence_count = 0
        end
      else # limits state has not changed so clear persistence
        item.limits.persistence_count = 0
      end
    end

    def apply_format_string_and_units(item, value, value_type)
      # Return nil as-is - can't format a value that doesn't exist
      return nil if value.nil?

      if value_type == :FORMATTED or value_type == :WITH_UNITS
        if item.format_string && value
          value = sprintf(item.format_string, value)
        else
          value = value.to_s
        end
        value << ' ' << item.units if item.units
      end
      value
    end

    def packet_define_item(item, format_string, read_conversion, write_conversion, id_value)
      item.format_string = format_string
      item.read_conversion = read_conversion
      item.write_conversion = write_conversion

      # Change id_value to the correct type
      if id_value
        item.id_value = id_value
        update_id_items(item)
      end
      item
    end
  end
end
