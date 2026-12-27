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

require 'openc3/packets/structure_item'
require 'openc3/packets/packet_item_limits'
require 'openc3/conversions/conversion'
require 'openc3/utilities/python_proxy'
require 'openc3/io/json_rpc' # Includes needed as_json code

module OpenC3
  # Maintains knowledge of an item in a Packet
  class PacketItem < StructureItem
    # @return [String] Printf-style string used to format the item
    attr_reader :format_string

    # Conversion instance used when reading the PacketItem
    # @return [Conversion] Read conversion
    attr_reader :read_conversion

    # Conversion instance used when writing the PacketItem
    # @return [Conversion] Write conversion
    attr_reader :write_conversion

    # The id_value type depends on the data_type of the PacketItem
    # @return Value used to identify a packet
    attr_reader :id_value

    # States are used to convert from a numeric value to a String.
    # @return [Hash] Item states given as STATE_NAME => VALUE
    attr_reader :states

    # @return [String] Description of the item
    attr_reader :description

    # Returns the fully spelled out units of the item. For example,
    # if the item represents a voltage, this would return "Voltage".
    # @return [String] Units of the item
    attr_reader :units_full

    # Returns the abbreviated units of the item. For example,
    # if the item represents a voltage, this would return "V".
    # @return [String] Abbreviated units of the item
    attr_reader :units

    # The default value type depends on the data_type of the PacketItem
    # @return Default value for this item
    attr_accessor :default

    # The valid range of values for this item. Returns nil for items with
    # data_type of :STRING or :BLOCK items.
    # @return [Range] Valid range of values or nil
    attr_reader :range

    # @return [Boolean] Whether this item must be specified or can use its
    # default value. true if it must be specified.
    attr_accessor :required

    # States that are hazardous for this item as well as their descriptions
    # @return [Hash] Hazardous states given as STATE_NAME => DESCRIPTION. If no
    #   description was given the value will be nil.
    attr_reader :hazardous

    # @return [Hash] Whether or not messages should be printed for this state.
    #   Given as STATE_NAME => true / false.
    attr_reader :messages_disabled

    # Colors associated with states
    # @return [Hash] State colors given as STATE_NAME => COLOR
    attr_reader :state_colors

    # The allowable state colors
    STATE_COLORS = [:GREEN, :YELLOW, :RED, :BLUE]

    # Default values (case insensitive) meaning a REQUIRED parameter has no default
    NIL_DEFAULTS = ['NIL', 'NONE', 'NULL']

    # PacketItemLimits is created on first access since most items have no
    # limits and large definitions have hundreds of thousands of items.
    # @return [PacketItemLimits] All information regarding limits for this PacketItem
    def limits
      @limits ||= PacketItemLimits.new
    end

    # @return [Symbol, nil] The limits state without creating PacketItemLimits
    def limits_state
      @limits ? @limits.state : nil
    end

    # @return [Hash, nil] The limits values without creating PacketItemLimits
    def limits_values
      @limits ? @limits.values : nil
    end

    # @return [Symbol, nil] The change limits type without creating PacketItemLimits
    def limits_change_type
      @limits ? @limits.change_type : nil
    end

    # @return [Hash, nil] The custom limits by limits set without creating PacketItemLimits
    def limits_custom
      @limits ? @limits.custom : nil
    end

    # @return [Hash, nil] The state colors by limits set without creating PacketItemLimits
    def limits_state_colors
      @limits ? @limits.state_colors : nil
    end

    # @return [Boolean] Whether the parameter must be obfuscated from logs or not
    attr_accessor :obfuscate

    # (see StructureItem#initialize)
    # It also initializes the attributes of the PacketItem.
    def initialize(name, bit_offset, bit_size, data_type, endianness, array_size = nil, overflow = :ERROR)
      super(name, bit_offset, bit_size, data_type, endianness, array_size, overflow)
      @format_string = nil
      @read_conversion = nil
      @write_conversion = nil
      @id_value = nil
      @states = nil
      @description = nil
      @units_full = nil
      @units = nil
      @default = nil
      @range = nil
      @required = false
      @hazardous = nil
      @obfuscate = false
      @messages_disabled = nil
      @state_colors = nil
      @limits = nil
      @meta = nil
    end

    def format_string=(format_string)
      if format_string
        raise ArgumentError, "#{@name}: format_string must be a String but is a #{format_string.class}" unless String === format_string
        raise ArgumentError, "#{@name}: format_string invalid '#{format_string}'" unless /%.*(b|B|d|i|o|u|x|X|e|E|f|g|G|a|A|c|p|s|%)/.match?(format_string)

        @format_string = format_string.clone.freeze
      else
        @format_string = nil
      end
    end

    def read_conversion=(read_conversion)
      if read_conversion
        raise ArgumentError, "#{@name}: read_conversion must be a OpenC3::Conversion but is a #{read_conversion.class}" unless OpenC3::Conversion === read_conversion or OpenC3::PythonProxy === read_conversion

        @read_conversion = read_conversion.clone
      else
        @read_conversion = nil
      end
    end

    def write_conversion=(write_conversion)
      if write_conversion
        raise ArgumentError, "#{@name}: write_conversion must be a OpenC3::Conversion but is a #{write_conversion.class}" unless OpenC3::Conversion === write_conversion or OpenC3::PythonProxy === write_conversion

        @write_conversion = write_conversion.clone
      else
        @write_conversion = nil
      end
    end

    def id_value=(id_value)
      if id_value
        @id_value = convert(id_value, @data_type)
      else
        @id_value = nil
      end
    end

    # Assignment operator for states to make sure it is a Hash with uppercase keys
    def states=(states)
      if states
        raise ArgumentError, "#{@name}: states must be a Hash but is a #{states.class}" unless Hash === states

        # Make sure all states are in upper case
        upcase_states = {}
        states.each do |key, value|
          upcase_states[key.to_s.upcase] = value
        end

        @states = upcase_states
      else
        @states = nil
      end
    end

    def description=(description)
      if description
        raise ArgumentError, "#{@name}: description must be a String but is a #{description.class}" unless String === description

        @description = description.to_utf8.freeze
      else
        @description = nil
      end
    end

    def units_full=(units_full)
      if units_full
        raise ArgumentError, "#{@name}: units_full must be a String but is a #{units_full.class}" unless String === units_full

        @units_full = units_full.clone.freeze
      else
        @units_full = nil
      end
    end

    def units=(units)
      if units
        raise ArgumentError, "#{@name}: units must be a String but is a #{units.class}" unless String === units

        @units = units.clone.freeze
      else
        @units = nil
      end
    end

    def check_default_and_range_data_types
      if @default and !@write_conversion
        if @array_size
          raise ArgumentError, "#{@name}: default must be an Array but is a #{default.class}" unless Array === @default
        else
          case data_type
          when :INT, :UINT
            raise ArgumentError, "#{@name}: default must be a Integer but is a #{@default.class}" unless Integer === @default

            if @range
              raise ArgumentError, "#{@name}: minimum must be a Integer but is a #{@range.first.class}" unless Integer === @range.first
              raise ArgumentError, "#{@name}: maximum must be a Integer but is a #{@range.last.class}" unless Integer === @range.last
            end
          when :FLOAT
            raise ArgumentError, "#{@name}: default must be a Float but is a #{@default.class}" unless Float === @default or Integer === @default

            @default = @default.to_f
            if @range
              raise ArgumentError, "#{@name}: minimum must be a Float but is a #{@range.first.class}" unless Float === @range.first or Integer === @range.first
              raise ArgumentError, "#{@name}: maximum must be a Float but is a #{@range.last.class}" unless Float === @range.last or Integer === @range.last

              @range = ((@range.first.to_f)..(@range.last.to_f))
            end
          when :BLOCK, :STRING
            raise ArgumentError, "#{@name}: default must be a String but is a #{@default.class}" unless String === @default

            @default = @default.clone.freeze
          when :ARRAY
            raise ArgumentError, "#{@name}: default must be an Array but is a #{@default.class}" unless Array === @default
          when :OBJECT
            raise ArgumentError, "#{@name}: default must be an Hash but is a #{@default.class}" unless Hash === @default
          when :BOOL
            raise ArgumentError, "#{@name}: default must be true/false but is a #{@default.class}" unless TrueClass === @default or FalseClass === @default
          end
        end
      end
    end

    def range=(range)
      if range
        raise ArgumentError, "#{@name}: range must be a Range but is a #{range.class}" unless Range === range

        @range = range.clone.freeze
      else
        @range = nil
      end
    end

    def hazardous=(hazardous)
      if hazardous
        raise ArgumentError, "#{@name}: hazardous must be a Hash but is a #{hazardous.class}" unless Hash === hazardous

        @hazardous = hazardous.clone
      else
        @hazardous = nil
      end
    end

    def messages_disabled=(messages_disabled)
      if messages_disabled
        raise ArgumentError, "#{@name}: messages_disabled must be a Hash but is a #{messages_disabled.class}" unless Hash === messages_disabled

        @messages_disabled = messages_disabled.clone
      else
        @messages_disabled = nil
      end
    end

    def state_colors=(state_colors)
      if state_colors
        raise ArgumentError, "#{@name}: state_colors must be a Hash but is a #{state_colors.class}" unless Hash === state_colors

        @state_colors = state_colors.clone
      else
        @state_colors = nil
      end
    end

    def limits=(limits)
      if limits
        raise ArgumentError, "#{@name}: limits must be a PacketItemLimits but is a #{limits.class}" unless PacketItemLimits === limits

        @limits = limits.clone
      else
        @limits = nil
      end
    end

    def meta
      @meta ||= {}
    end

    def meta=(meta)
      if meta
        raise ArgumentError, "#{@name}: meta must be a Hash but is a #{meta.class}" unless Hash === meta

        @meta = meta.clone
      else
        @meta = nil
      end
    end

    # Make a light weight clone of this item
    def clone
      item = super()
      item.format_string = self.format_string.clone if self.format_string
      item.read_conversion = self.read_conversion.clone if self.read_conversion
      item.write_conversion = self.write_conversion.clone if self.write_conversion
      item.states = self.states.clone if self.states
      item.description = self.description.clone if self.description
      item.units_full = self.units_full.clone if self.units_full
      item.units = self.units.clone if self.units
      item.default = self.default.clone if self.default and String === self.default
      item.hazardous = self.hazardous.clone if self.hazardous
      item.messages_disabled = self.messages_disabled.clone if self.messages_disabled
      item.state_colors = self.state_colors.clone if self.state_colors
      item.limits = @limits.clone if @limits
      item.meta = self.meta.clone if @meta
      item.obfuscate = self.obfuscate.clone if @obfuscate
      item
    end
    alias dup clone

    def calculate_range
      first = range.first
      last = range.last
      if data_type == :FLOAT
        if bit_size == 32
          if range.first == -3.402823e38
            first = 'MIN'
          end
          if range.last == 3.402823e38
            last = 'MAX'
          end
        else
          if range.first == -Float::MAX
            first = 'MIN'
          end
          if range.last == Float::MAX
            last = 'MAX'
          end
        end
      end
      return [first, last]
    end

    def to_config(cmd_or_tlm, default_endianness)
      config = ''
      if cmd_or_tlm == :TELEMETRY
        if self.array_size
          config << "  ARRAY_ITEM #{self.name.to_s.quote_if_necessary} #{self.bit_offset} #{self.bit_size} #{self.data_type} #{self.array_size} \"#{self.description.to_s.gsub("\"", "'")}\""
        elsif self.id_value
          id_value = self.id_value
          if self.data_type == :BLOCK || self.data_type == :STRING
            unless self.id_value.is_printable?
              id_value = "0x" + self.id_value.simple_formatted
            else
              id_value = "\"#{self.id_value}\""
            end
          end
          config << "  ID_ITEM #{self.name.to_s.quote_if_necessary} #{self.bit_offset} #{self.bit_size} #{self.data_type} #{id_value} \"#{self.description.to_s.gsub("\"", "'")}\""
        else
          config << "  ITEM #{self.name.to_s.quote_if_necessary} #{self.bit_offset} #{self.bit_size} #{self.data_type} \"#{self.description.to_s.gsub("\"", "'")}\""
        end
      else # :COMMAND
        if self.array_size
          config << "  ARRAY_PARAMETER #{self.name.to_s.quote_if_necessary} #{self.bit_offset} #{self.bit_size} #{self.data_type} #{self.array_size} \"#{self.description.to_s.gsub("\"", "'")}\""
        else
          config << parameter_config()
        end
      end
      config << " #{self.endianness}" if self.endianness != default_endianness && self.data_type != :STRING && self.data_type != :BLOCK
      config << "\n"

      config << "    VARIABLE_BIT_SIZE '#{self.variable_bit_size['length_item_name']}' #{self.variable_bit_size['length_bits_per_count']} #{self.variable_bit_size['length_value_bit_offset']}\n" if self.variable_bit_size
      config << "    REQUIRED\n" if self.required
      config << "    FORMAT_STRING #{self.format_string.to_s.quote_if_necessary}\n" if self.format_string
      config << "    UNITS #{self.units_full.to_s.quote_if_necessary} #{self.units.to_s.quote_if_necessary}\n" if self.units
      config << "    OVERFLOW #{self.overflow}\n" if self.overflow != :ERROR
      config << "    OBFUSCATE\n" if self.obfuscate

      if @states
        @states.each do |state_name, state_value|
          config << "    STATE #{state_name.to_s.quote_if_necessary} #{state_value.to_s.quote_if_necessary}"
          # Only write the attributes STATE accepts for this packet type so the config parses back
          if cmd_or_tlm == :TELEMETRY
            if @state_colors and @state_colors[state_name]
              config << " #{@state_colors[state_name]}"
            end
          else
            if @hazardous and @hazardous[state_name]
              config << " HAZARDOUS"
              config << " #{@hazardous[state_name].to_s.quote_if_necessary}" unless @hazardous[state_name].to_s.empty?
            end
            if @messages_disabled and @messages_disabled[state_name]
              config << " DISABLE_MESSAGES"
            end
          end
          config << "\n"
        end
      end

      config << self.read_conversion.to_config(:READ) if self.read_conversion
      config << self.write_conversion.to_config(:WRITE) if self.write_conversion

      if limits_values
        @limits.values.each do |limits_set, limits_values|
          # Undefined red and yellow limits are written as NONE
          red_yellow = limits_values[0..3].map { |value| value.nil? ? 'NONE' : value }.join(' ')
          # Limits set names can contain spaces when quoted in the config
          config << "    LIMITS #{limits_set.to_s.quote_if_necessary} #{@limits.persistence_setting} #{@limits.enabled ? 'ENABLED' : 'DISABLED'} #{red_yellow}"
          if limits_values[4] && limits_values[5]
            config << " #{limits_values[4]} #{limits_values[5]}\n"
          else
            config << "\n"
          end
        end
      elsif limits_change_type
        config << "    LIMITS DEFAULT #{@limits.persistence_setting} #{@limits.enabled ? 'ENABLED' : 'DISABLED'} #{@limits.change_type} #{@limits.change_color}"
        config << " #{@limits.sequence_step}" if @limits.change_type == :SEQUENCE && @limits.sequence_step != 1
        config << "\n"
      elsif limits_state_colors
        # The DEFAULT colors were written on the STATE lines above
        @limits.state_colors.each do |limits_set, colors|
          config << "    LIMITS #{limits_set.to_s.quote_if_necessary} #{@limits.persistence_setting} #{@limits.enabled ? 'ENABLED' : 'DISABLED'}\n"
          colors.each do |state_name, color|
            config << "      LIMITS_STATE #{state_name.to_s.quote_if_necessary} #{color}\n"
          end
        end
      end
      if @limits && @limits.custom
        @limits.custom.each_key do |limits_set|
          config << "    LIMITS #{limits_set.to_s.quote_if_necessary} #{@limits.persistence_setting} #{@limits.enabled ? 'ENABLED' : 'DISABLED'} CUSTOM #{quote_custom_value(@limits.custom_filename(limits_set).to_s)}"
          @limits.custom_params(limits_set).each { |param| config << " #{quote_custom_value(param.to_s)}" }
          config << "\n"
        end
      end
      config << @limits.response.to_config if @limits && @limits.response

      if @meta
        @meta.each do |key, values|
          config << "    META #{key.to_s.quote_if_necessary} #{values.map { |a| a.to_s.quote_if_necessary }.join(" ")}\n"
        end
      end

      config
    end

    def as_json(*a)
      config = super(*a)
      config['description'] = self.description
      config['id_value'] = self.id_value.as_json(*a) if self.id_value
      if @default
        config['default'] = @default.as_json(*a)
      end
      if self.range
        config['minimum'] = self.range.first.as_json(*a)
        config['maximum'] = self.range.last.as_json(*a)
      end
      config['required'] = self.required
      config['format_string'] = self.format_string if self.format_string
      if self.units
        config['units'] = self.units
        config['units_full'] = self.units_full
      end
      if @states
        states = {}
        config['states'] = states
        @states.each do |state_name, state_value|
          state = {}
          states[state_name] = state
          state['value'] = state_value.as_json(*a)
          state['hazardous'] = @hazardous[state_name] if @hazardous and @hazardous[state_name]
          state['messages_disabled'] = @messages_disabled[state_name] if @messages_disabled and @messages_disabled[state_name]
          state['color'] = @state_colors[state_name].to_s if @state_colors and @state_colors[state_name]
        end
      end

      config['read_conversion'] = self.read_conversion.as_json(*a) if self.read_conversion
      config['write_conversion'] = self.write_conversion.as_json(*a) if self.write_conversion

      config['limits'] ||= {}
      if @limits && @limits.enabled
        config['limits']['enabled'] = true
      elsif limits_values || limits_change_type || limits_custom || limits_state_colors || (self.state_colors && self.state_colors.length > 0)
        # Only set to false if there are limits or state colors
        # to avoid items without limits acting like they can be enabled
        config['limits']['enabled'] = false
      end
      if limits_values || limits_change_type || limits_custom || limits_state_colors
        # Only set these if there are limits because persistence_setting has a default
        # and we don't want keys on the 'limits' hash if there aren't any limits
        config['limits']['persistence_setting'] = @limits.persistence_setting if @limits.persistence_setting
        config['limits']['response'] = @limits.response.to_s if @limits.response
        if limits_values
          @limits.values.each do |limits_set, limits_values|
            limits = {}
            limits['red_low'] =  limits_values[0]
            limits['yellow_low'] = limits_values[1]
            limits['yellow_high'] = limits_values[2]
            limits['red_high'] = limits_values[3]
            limits['green_low'] = limits_values[4] if limits_values[4]
            limits['green_high'] = limits_values[5] if limits_values[5]
            config['limits'][limits_set] = limits
          end
        elsif limits_state_colors
          # The DEFAULT colors are given by each state's color
          @limits.state_colors.each do |limits_set, colors|
            next if limits_set == :DEFAULT

            config['limits'][limits_set] = { 'state_colors' => colors.transform_values(&:to_s) }
          end
        elsif limits_change_type
          config['limits']['DEFAULT'] = { 'change_type' => @limits.change_type.to_s, 'change_color' => @limits.change_color.to_s }
          config['limits']['DEFAULT']['sequence_step'] = @limits.sequence_step if @limits.change_type == :SEQUENCE
        end
        if limits_custom
          limits_custom.each do |limits_set, custom|
            config['limits'][limits_set] = { 'custom' => PacketItemLimits.custom_name(custom), 'filename' => @limits.custom_filename(limits_set), 'params' => @limits.custom_params(limits_set) }
          end
        end
      end

      config['meta'] = @meta if @meta
      config['obfuscate'] = self.obfuscate
      config
    end

    protected

    def parameter_config
      if @id_value
        value = @id_value
        config = "  ID_PARAMETER "
      else
        value = @default
        config = "  PARAMETER "
      end
      config << "#{@name.to_s.quote_if_necessary} #{@bit_offset} #{@bit_size} #{@data_type} "

      if value.nil?
        # Only REQUIRED parameters have no default. Only numeric types have a range.
        config << "#{calculate_range().join(' ')} " if [:INT, :UINT, :FLOAT].include?(@data_type)
        val_string = 'nil'
      elsif @data_type == :BLOCK || @data_type == :STRING
        unless value.is_printable?
          val_string = "0x" + value.simple_formatted
        else
          val_string = "\"#{value}\""
        end
      elsif [:ARRAY, :OBJECT].include?(@data_type)
        val_string = "'#{JSON.generate(value, allow_nan: true)}'"
      else
        # BOOL and ANY have no range
        config << "#{calculate_range().join(' ')} " if range
        val_string = value.to_s
        val_string = val_string.quote_if_necessary if @data_type == :ANY
      end
      config << "#{val_string} \"#{@description.to_s.gsub("\"", "'")}\""
    end

    # Convert a value into the given data type
    def convert(value, data_type)
      case data_type
      when :INT, :UINT
        Integer(value)
      when :FLOAT
        Float(value)
      when :STRING, :BLOCK
        value.to_s.freeze
      when :BOOL
        ConfigParser.handle_true_false(value)
      else
        return value
      end
    rescue
      raise ArgumentError, "#{@name}: Invalid value: #{value} for data type: #{data_type}"
    end

    private

    # Quote a custom limits filename or parameter if the config parser would
    # otherwise split it (whitespace), drop it (empty), read it as a comment
    # (leading #), or strip its own quotes (leading quote). The parser doesn't
    # unescape, so a value containing double quotes is put in single quotes.
    def quote_custom_value(value)
      return value unless value.empty? || value.match?(/\s/) || value.start_with?('#', '"', "'")

      value.include?('"') ? "'#{value}'" : "\"#{value}\""
    end
  end
end
