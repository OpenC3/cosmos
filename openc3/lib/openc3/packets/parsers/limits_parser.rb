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

module OpenC3
  class LimitsParser
    # @param parser [ConfigParser] Configuration parser
    # @param packet [Packet] The current packet
    # @param cmd_or_tlm [String] Whether this is a command or telemetry packet
    # @param item [PacketItem] The packet item to create limits on
    # @param warnings [Array<String>] Array of string warnings which will be
    #   appended with any warnings found when parsing the limits
    # @param language [String] Language of the target ('ruby' or 'python')
    # @return [Symbol] The limits set
    def self.parse(parser, packet, cmd_or_tlm, item, warnings, language = 'ruby')
      parser = LimitsParser.new(parser, language)
      if item.states
        parser.verify_state_parameters(cmd_or_tlm)
        parser.create_state_limits(packet, item, warnings)
      else
        parser.verify_parameters(cmd_or_tlm)
        parser.create_limits(packet, item, warnings)
      end
    end

    # Parse a LIMITS_STATE keyword which sets the color of a state in the
    # limits set of the LIMITS keyword before it
    #
    # @param parser [ConfigParser] Configuration parser
    # @param cmd_or_tlm [String] Whether this is a command or telemetry packet
    # @param item [PacketItem] The packet item with STATE
    # @param limits_set [Symbol, nil] Limits set of the LIMITS keyword before
    #   this one on the item. nil if there isn't one.
    def self.parse_state(parser, cmd_or_tlm, item, limits_set)
      usage = "LIMITS_STATE <STATE NAME> <COLOR: #{PacketItem::STATE_COLORS.join('/')}>"
      raise parser.error("LIMITS_STATE only applies to telemetry items", usage) if cmd_or_tlm == PacketConfig::COMMAND

      parser.verify_num_parameters(2, 2, usage)
      unless limits_set
        raise parser.error("LIMITS_STATE must follow a LIMITS keyword on an item with STATE", usage)
      end

      state_name = parser.parameters[0].upcase
      unless item.states.key?(state_name)
        raise parser.error("State '#{state_name}' does not exist for item #{item.name}", usage)
      end

      color = parser.parameters[1].upcase.to_sym
      unless PacketItem::STATE_COLORS.include?(color)
        raise parser.error("Invalid state color '#{color}'. Must be one of #{PacketItem::STATE_COLORS.join(', ')}.", usage)
      end

      if limits_set == :DEFAULT
        # The DEFAULT colors are the item's state colors so this overrides the STATE color
        item.state_colors ||= {}
        item.state_colors[state_name] = color
      else
        item.limits.state_colors[limits_set][state_name] = color
      end
    end

    def initialize(parser, language = 'ruby')
      @parser = parser
      @language = language
    end

    # @param cmd_or_tlm [String] Whether this is a command or telemetry packet
    def verify_parameters(cmd_or_tlm)
      if cmd_or_tlm == PacketConfig::COMMAND
        raise @parser.error("LIMITS only applies to telemetry items")
      end

      if custom_limits?
        @usage = "LIMITS <LIMITS SET> <PERSISTENCE> <ENABLED/DISABLED> CUSTOM <CUSTOM LIMITS FILENAME> <CUSTOM LIMITS SPECIFIC OPTIONS>"
        @parser.verify_num_parameters(5, nil, @usage)
      elsif change_limits?
        @usage = "LIMITS <LIMITS SET> <PERSISTENCE> <ENABLED/DISABLED> <SEQUENCE/CHANGE/STATIC> <RED/YELLOW> <SEQUENCE STEP (Optional)>"
        @parser.verify_num_parameters(5, 6, @usage)
      else
        if @parser.parameters.length == 3
          raise @parser.error("LIMITS without limits values is only allowed on items with STATE. Define the STATE keywords before LIMITS.")
        end

        @usage = "LIMITS <LIMITS SET> <PERSISTENCE> <ENABLED/DISABLED> <RED LOW LIMIT or NONE> <YELLOW LOW LIMIT or NONE> <YELLOW HIGH LIMIT or NONE> <RED HIGH LIMIT or NONE> <GREEN LOW LIMIT (Optional)> <GREEN HIGH LIMIT (Optional)>"
        @parser.verify_num_parameters(7, 9, @usage)
      end
    end

    # @param cmd_or_tlm [String] Whether this is a command or telemetry packet
    def verify_state_parameters(cmd_or_tlm)
      if cmd_or_tlm == PacketConfig::COMMAND
        raise @parser.error("LIMITS only applies to telemetry items")
      end

      @usage = "LIMITS <LIMITS SET> <PERSISTENCE> <ENABLED/DISABLED>"
      if @parser.parameters.length > 3
        raise @parser.error("Items with STATE can't define LIMITS values. Give the state colors for the limits set with LIMITS_STATE.", @usage)
      end

      @parser.verify_num_parameters(3, 3, @usage)
    end

    # Create a limits set on an item with STATE. Its state colors are given
    # by the LIMITS_STATE keywords that follow.
    #
    # @param packet [Packet] The packet the item should be added to
    # @return [Symbol] The limits set
    def create_state_limits(packet, item, warnings)
      # Parse everything before changing the item so an error doesn't leave it partially updated
      limits_set = get_limits_set()
      enabled = get_enabled()
      persistence = get_persistence()

      ensure_state_consistency(packet, item, warnings, limits_set)
      item.limits.state_colors ||= {}
      # Delete first so a redefined set moves to the end, keeping the sets in
      # the order they were last defined (see ensure_state_consistency)
      colors = item.limits.state_colors.delete(limits_set) || {}
      item.limits.state_colors[limits_set] = colors
      item.limits.enabled = enabled
      item.limits.persistence_setting = persistence
      item.limits.persistence_count = 0

      packet.update_limits_items_cache(item)
      limits_set
    end

    # @param packet [Packet] The packet the item should be added to
    def create_limits(packet, item, warnings)
      return create_custom_limits(packet, item, warnings) if custom_limits?
      return create_change_limits(packet, item) if change_limits?

      if item.limits.change_type
        raise @parser.error("Item #{item.name} already has #{item.limits.change_type} limits and can't also define numeric LIMITS", @usage)
      end

      # Parse everything before changing the item so an error doesn't leave it partially updated
      limits_set = get_limits_set()
      values = get_values()
      enabled = get_enabled()
      persistence = get_persistence()

      # Custom limits win over numeric limits in the same limits set
      if item.limits.custom && item.limits.custom[limits_set]
        warnings << "TELEMETRY Item #{packet.target_name} #{packet.packet_name} #{item.name} #{limits_set} numeric limits ignored because custom limits are defined"
        Logger.instance.warn warnings[-1]
        return limits_set
      end

      first_set = item.limits.values.nil? && item.limits.custom.nil?
      initialize_limits_values(item)
      ensure_consistency_with_previous_set(packet, item, warnings) unless first_set

      # Delete first so a redefined set moves to the end, keeping the sets in
      # the order they were last defined (see ensure_consistency_with_previous_set)
      item.limits.values.delete(limits_set)
      item.limits.values[limits_set] = values
      item.limits.enabled = enabled
      item.limits.persistence_setting = persistence
      item.limits.persistence_count = 0

      packet.update_limits_items_cache(item)
      limits_set
    end

    private

    # @return [Boolean] Whether the LIMITS keyword defines custom limits
    #   (CUSTOM followed by a Ruby or Python filename) rather than limits values
    def custom_limits?
      type = @parser.parameters[3]
      type && type.upcase == 'CUSTOM' ? true : false
    end

    def create_custom_limits(packet, item, warnings)
      if item.limits.change_type
        raise @parser.error("Item #{item.name} already has #{item.limits.change_type} limits and can't also define custom LIMITS", @usage)
      end

      # Parse everything before changing the item so an error doesn't leave it partially updated
      limits_set = get_limits_set()
      enabled = get_enabled()
      persistence = get_persistence()
      custom = load_custom_limits()

      first_set = item.limits.values.nil? && item.limits.custom.nil?
      ensure_consistency_with_previous_set(packet, item, warnings) unless first_set

      # Custom limits win over numeric limits in the same limits set
      if item.limits.values && item.limits.values[limits_set]
        warnings << "TELEMETRY Item #{packet.target_name} #{packet.packet_name} #{item.name} #{limits_set} custom limits replace numeric limits"
        Logger.instance.warn warnings[-1]
        values = item.limits.values.reject { |set, _| set == limits_set }
        item.limits.values = values.empty? ? nil : values
      end

      item.limits.set_custom(limits_set, custom, @parser.parameters[4], @parser.parameters[5..-1])
      item.limits.enabled = enabled
      item.limits.persistence_setting = persistence
      item.limits.persistence_count = 0

      packet.update_limits_items_cache(item)
      limits_set
    end

    # @return [CustomLimits, PythonProxy] The custom limits object
    def load_custom_limits
      filename = @parser.parameters[4]
      params = @parser.parameters[5..-1]
      if @language == 'ruby'
        begin
          custom = OpenC3.require_class(filename).new(*params)
        rescue StandardError, ScriptError => e
          raise @parser.error("Unable to load custom limits #{filename}: #{e.message}", @usage)
        end
        unless OpenC3::CustomLimits === custom
          raise @parser.error("Custom limits #{filename} must be a OpenC3::CustomLimits but is a #{custom.class}", @usage)
        end
      else
        custom = PythonProxy.new('CustomLimits', filename, *params)
      end
      custom
    end

    # @return [Boolean] Whether the LIMITS keyword defines change limits
    #   (SEQUENCE, CHANGE, or STATIC) rather than numeric limits
    def change_limits?
      type = @parser.parameters[3]
      type && PacketItemLimits::CHANGE_TYPES.include?(type.upcase.to_sym)
    end

    def create_change_limits(packet, item)
      limits_set = get_limits_set()
      if limits_set != :DEFAULT
        raise @parser.error("#{@parser.parameters[3].upcase} limits can only be defined in the DEFAULT limits set", @usage)
      end
      if item.limits.values || item.limits.change_type || item.limits.custom
        raise @parser.error("Item #{item.name} already has LIMITS defined", @usage)
      end

      change_type = @parser.parameters[3].upcase.to_sym
      if change_type == :SEQUENCE && item.array_size
        raise @parser.error("SEQUENCE limits can't be applied to array items", @usage)
      end
      if change_type == :SEQUENCE && ![:INT, :UINT, :FLOAT, :DERIVED].include?(item.data_type)
        raise @parser.error("SEQUENCE limits can only be applied to INT, UINT, FLOAT, or DERIVED items", @usage)
      end

      change_color = @parser.parameters[4].upcase.to_sym
      unless PacketItemLimits::CHANGE_COLORS.include?(change_color)
        raise @parser.error("#{change_type} limits color must be RED or YELLOW", @usage)
      end

      sequence_step = get_sequence_step(change_type)

      item.limits.change_type = change_type
      item.limits.change_color = change_color
      item.limits.sequence_step = sequence_step
      item.limits.enabled = get_enabled()
      item.limits.persistence_setting = get_persistence()

      packet.update_limits_items_cache(item)
      limits_set
    end

    def get_sequence_step(change_type)
      step = @parser.parameters[5]
      return 1 unless step
      raise @parser.error("Only SEQUENCE limits take a step parameter", @usage) unless change_type == :SEQUENCE

      begin
        step = Integer(step, 10)
      rescue ArgumentError, TypeError
        raise @parser.error("SEQUENCE step must be an integer", @usage)
      end
      raise @parser.error("SEQUENCE step can't be zero", @usage) if step == 0

      step
    end

    def initialize_limits_values(item)
      # An item doesn't have to define the DEFAULT limits set. An item without
      # limits for the current limits set (or DEFAULT) has no limits state.
      item.limits.values = {} unless item.limits.values
    end

    # Every LIMITS line sets the item's single enabled and persistence setting,
    # so the current settings came from the most recently defined limits set.
    # Warn if this limits set would change them.
    def ensure_consistency_with_previous_set(packet, item, warnings)
      limits_set = get_limits_set()
      previous_set = ((item.limits.values&.keys || []) + (item.limits.custom&.keys || []) - [limits_set]).last
      return unless previous_set

      msg = "TELEMETRY Item #{packet.target_name} #{packet.packet_name} #{item.name} #{limits_set} limits _TYPE_ setting conflict with #{previous_set}"
      # XOR our setting with the items current setting
      # If it returns true then we have a mismatch and log the error
      if get_enabled() ^ item.limits.enabled
        warnings << msg.sub('_TYPE_', 'enable')
        Logger.instance.warn warnings[-1]
      end
      if item.limits.persistence_setting != get_persistence()
        warnings << msg.sub('_TYPE_', 'persistence')
        Logger.instance.warn warnings[-1]
      end
    end

    # Every LIMITS line sets the item's single enabled and persistence setting,
    # so the current settings came from the most recently defined limits set.
    # Warn if this limits set on an item with STATE would change them.
    def ensure_state_consistency(packet, item, warnings, limits_set)
      sets = item.limits.state_colors ? item.limits.state_colors.keys : []
      # Colors on the STATE keywords make the DEFAULT set, with persistence 1 and limits enabled
      sets.unshift(:DEFAULT) if item.state_colors && !item.state_colors.empty? && !sets.include?(:DEFAULT)
      previous_set = (sets - [limits_set]).last
      return unless previous_set

      msg = "TELEMETRY Item #{packet.target_name} #{packet.packet_name} #{item.name} #{limits_set} limits _TYPE_ setting conflict with #{previous_set}"
      if get_enabled() ^ item.limits.enabled
        warnings << msg.sub('_TYPE_', 'enable')
        Logger.instance.warn warnings[-1]
      end
      if item.limits.persistence_setting != get_persistence()
        warnings << msg.sub('_TYPE_', 'persistence')
        Logger.instance.warn warnings[-1]
      end
    end

    def get_limits_set
      @parser.parameters[0].upcase.to_sym
    end

    def get_persistence
      Integer(@parser.parameters[1])
    rescue
      raise @parser.error("Persistence must be an integer.", @usage)
    end

    def get_enabled
      enabled = @parser.parameters[2].upcase
      if enabled != 'ENABLED' and enabled != 'DISABLED'
        raise @parser.error("Initial LIMITS state must be ENABLED or DISABLED.", @usage)
      end

      enabled == 'ENABLED' ? true : false
    end

    def get_values
      values = get_red_yellow_values()
      values += get_green_values(values)
      values
    end

    def get_red_yellow_values
      params = @parser.parameters
      red_low = get_red_yellow_value(params[3], "red low")
      yellow_low = get_red_yellow_value(params[4], "yellow low")
      yellow_high = get_red_yellow_value(params[5], "yellow high")
      red_high = get_red_yellow_value(params[6], "red high")
      check_values(red_low, yellow_low, yellow_high, red_high)
      [red_low, yellow_low, yellow_high, red_high]
    end

    # Adjacent integers beyond 2**53 can round to the same Float.
    def parse_limit(value)
      integer = Integer(value, 10, exception: false)
      return integer if integer && integer.abs > 2**53

      Float(value)
    end

    # Red and yellow limits can be NIL, NULL, or NONE to leave the limit undefined
    def get_red_yellow_value(value, name)
      return nil if PacketItemLimits::NIL_LIMITS_VALUES.include?(value.to_s.upcase)

      parse_limit(value)
    rescue ArgumentError, TypeError
      raise @parser.error("Invalid #{name} limit value. Limits can be integers, floats, or NONE.", @usage)
    end

    def check_values(*values)
      PacketItemLimits.check_values(*values)
    rescue ArgumentError => e
      raise @parser.error(e.message, @usage)
    end

    # @param red_yellow [Array] The red low, yellow low, yellow high, and red high limits
    def get_green_values(red_yellow)
      params = @parser.parameters
      # Since our initial parameter check verifies between 7 and 9 we do a
      # special check for 8 parameters which is an error
      if params.length == 8
        raise @parser.error("Must give both a green low and green high value.", @usage)
      end
      return [] unless params.length == 9

      err = nil
      green_low = parse_limit(params[7]) rescue err = "green low"
      green_high = parse_limit(params[8]) rescue err = "green high"
      raise @parser.error("Invalid #{err} limit value. Limits can be integers or floats.", @usage) if err

      check_values(*red_yellow, green_low, green_high)
      [green_low, green_high]
    end
  end
end
