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

require 'openc3/conversions/polynomial_conversion'
require 'openc3/conversions/segmented_polynomial_conversion'
require 'openc3/packets/ontology_command'
require 'openc3/packets/parsers/implements_parser'

module OpenC3
  # The part of OntologyGenerator which handles commands. It only looks at definitions
  # instead of building commands, because Ruby can't run a Python target's accessors.
  module OntologyCommandGeneration
    RANGE_TYPES = %w(INT UINT FLOAT).freeze

    private

    # Checks which don't need the ontology's definition
    def check_native_command(command_map)
      native_name = command_map.native_name
      native = @commands[native_name]
      if native.nil?
        add_error(command_map, "Command #{@target_name} #{native_name} does not exist")
        return
      end
      # Only the API checks for this, and only on the command which was asked for
      add_error(command_map, "Command #{@target_name} #{native_name} is disabled") if native.disabled

      command_map.native_params.each { |param| check_native_param(param, native) }
      missing = native.sorted_items.select(&:required).map(&:name) - command_map.native_params.map(&:native_name)
      return if missing.empty?

      add_error(command_map, "MAP_CMD #{command_map.command_name} #{native_name} must use MAP_PARAM or SET_PARAM for required parameter(s) #{missing.join(', ')}")
    end

    def check_native_param(param, native)
      native_item = native.items[param.native_name]
      if native_item.nil?
        add_error(param, "Parameter #{@target_name} #{native.packet_name} #{param.native_name} does not exist")
      elsif ImplementsParser::SetParam === param
        problem = constant_problem(native_item, param.value)
        add_error(param, "#{param.native_name} can't be #{param.value} because #{problem}") if problem
      end
    end

    # @return [String, nil] Why Commands#build_cmd wouldn't accept the value
    def constant_problem(native_item, text)
      return "it's an #{native_item.array_size ? 'ARRAY' : native_item.data_type}" if native_item.array_size or [:ARRAY, :OBJECT].include?(native_item.data_type)

      value = OntologyCommand.constant(native_item, text)
      value = native_item.states.fetch(value.to_s.upcase, value) if native_item.states
      return "it only accepts #{accepted_values(native_item)}" unless accepts?(native_item, value)
      return nil if native_item.write_conversion

      case native_item.data_type
      when :INT, :UINT, :FLOAT
        "it's a number" unless Numeric === value
      when :BOOL
        "it's TRUE or FALSE" unless value == true or value == false
      else # Text and ANY accept any value
        nil
      end
    end

    # The same checks as Commands#set_parameters
    def accepts?(native_item, value)
      return false if native_item.states and !native_item.states.value?(value)

      range = checked_range(native_item)
      range.nil? or (Numeric === value and range.cover?(value))
    end

    def checked_range(native_item)
      native_item.range unless String === native_item.default
    end

    def accepted_values(native_item)
      return native_item.states.map { |name, value| "#{name} (#{value})" }.join(', ') if native_item.states

      "#{native_item.range.first} to #{native_item.range.last}"
    end

    # Define an ontology command which is sent as a native command
    #
    # @return [Hash<String=>Hash>] The minimum and maximum of each parameter the target supports
    def map_command(implementation, definition, packet, generated_name, command_map)
      if @commands[generated_name]
        add_error(command_map, "Command #{@target_name} #{generated_name} already exists. Remove its MAP_CMD lines to use it as is, or rename it.")
        return {}
      end
      native = @commands[command_map.native_name]
      return {} unless native

      ranges = check_param_maps(packet, command_map, native)
      # The definition can't be built from a mapping which has problems
      return {} unless @errors.empty?

      @config << build_command(packet, generated_name, command_map, native, ranges).to_config(:COMMAND)
      @config << ontology_line(implementation, definition, packet)
      @config << command_map_lines(command_map)
      supported_parameters(command_map, ranges)
    end

    # Use a native command which already matches the ontology
    #
    # @return (see #map_command)
    def match_command(implementation, definition, packet, generated_name)
      command_map, ranges = check_matching_command(implementation, packet, generated_name)
      return {} unless command_map

      @config << "SELECT_COMMAND #{@target_name.quote_if_necessary} #{generated_name}\n"
      @config << ontology_line(implementation, definition, packet)
      @config << "\n"
      supported_parameters(command_map, ranges)
    end

    # @return [Array(CommandMap, Hash), nil] Maps each parameter to itself, and their
    #   ranges (see #check_param_maps). nil if one is missing.
    def check_matching_command(implementation, packet, generated_name)
      native = @commands[generated_name]
      missing = item_names(packet) - native.items.keys
      unless missing.empty?
        # Even an optional one, because every target has to accept its default
        add_error(implementation, "Command #{@target_name} #{generated_name} must have the parameter(s) #{missing.join(', ')}")
        return nil
      end

      command_map = matching_map(implementation, packet, native)
      check_native_command(command_map)
      [command_map, check_matching_params(implementation, packet, command_map, native)]
    end

    def check_matching_params(implementation, packet, command_map, native)
      ranges = check_param_maps(packet, command_map, native)
      packet['items'].each do |item|
        problem = match_problem(item, native.items[item['name']])
        add_error(implementation, "#{@target_name} #{native.packet_name} #{item['name']} doesn't match the ontology because #{problem}") if problem
      end
      ranges
    end

    def matching_map(implementation, packet, native)
      param_maps = item_names(packet).map { |name| ImplementsParser::ParamMap.new(name, name, implementation.location, [], nil) }
      ImplementsParser::CommandMap.new(packet['packet_name'], native.packet_name, implementation.location, param_maps)
    end

    # Define the parameters of other versions which a native command also has
    def add_matching_params(implementation, packet, others, native)
      packet = add_matching_items(packet, others, native) do |item, _native_item|
        only_item = packet.merge('items' => [item])
        problems_in { check_matching_params(implementation, only_item, matching_map(implementation, only_item, native), native) }.empty?
      end
      # The native command decides whether they can be left out
      packet.merge('items' => packet['items'].map { |item| item['required'] && !native.items[item['name']].required ? item.merge('required' => false) : item })
    end

    # Senders use this parameter directly, so what they can send has to match too
    def match_problem(item, native_item)
      return "its states aren't #{state_list(item)}" if state_values(item) != native_item.states

      "it's REQUIRED" if native_item.required and !item['required']
    end

    def supported_parameters(command_map, ranges)
      command_map.param_maps.map(&:param_name).uniq.to_h do |name|
        minimum, maximum = ranges[name]
        [name, { 'minimum' => minimum, 'maximum' => maximum }]
      end
    end

    # @return [Hash<String=>Array>] The minimum and maximum of each ontology parameter which is a number
    def check_param_maps(packet, command_map, native)
      items = packet['items'].to_h { |item| [item['name'], item] }
      required = items.values.reject { |item| item['optional'] }.map { |item| item['name'] }
      missing = required - command_map.param_maps.map(&:param_name)
      unless missing.empty?
        add_error(command_map, "MAP_CMD #{command_map.command_name} #{command_map.native_name} must map required parameter(s) #{missing.join(', ')}")
      end

      items.transform_values do |item|
        # check_native_param reports names the native command doesn't have
        maps = command_map.param_maps.select { |param_map| param_map.param_name == item['name'] and native.items[param_map.native_name] }
        if maps.empty?
          # The normal range check then rejects anything but the default
          [item['default'], item['default']] if RANGE_TYPES.include?(item['data_type'])
        elsif maps.map { |param_map| type_error?(item, param_map, native.items[param_map.native_name]) }.none?
          param_range(item, maps, native)
        end
      end
    end

    # @return [Boolean] Whether there was an error
    def type_error?(item, param_map, native_item)
      problem = type_problem(item, param_map, native_item)
      return false unless problem

      add_error(param_map, "#{param_map.param_name} can't be written to #{param_map.native_name} because #{problem}")
      true
    end

    def type_problem(item, param_map, native_item)
      return "it's an array" if native_item.array_size
      # What a conversion class takes or returns isn't known until it runs
      return nil if native_item.write_conversion or conversion(param_map) == :custom

      type = item['data_type']
      native_type = native_item.data_type.to_s
      if OntologyGenerator::NUMERIC_TYPES.include?(type)
        return "it's a #{native_type}, not a number" unless OntologyGenerator::NUMERIC_TYPES.include?(native_type)
        return "it only accepts #{accepted_values(native_item)}" if native_item.states and !item['states'] and param_map.conversions.empty?
      elsif OntologyGenerator::TEXT_TYPES.include?(type)
        return "it's a #{native_type}, not text" unless OntologyGenerator::TEXT_TYPES.include?(native_type)
      elsif type != native_type
        return "it's a #{native_type}, not an #{type}"
      end
      nil
    end

    # @return [Conversion, Symbol, nil] :custom for a conversion class, because Ruby can't
    #   run one written in Python
    def conversion(param_map)
      result = nil
      param_map.conversions.each do |keyword, params|
        case keyword
        when 'WRITE_CONVERSION'
          result = :custom
        when 'POLY_WRITE_CONVERSION'
          result = PolynomialConversion.new(*params)
        else # SEG_POLY_WRITE_CONVERSION, which has a line for each segment
          result = SegmentedPolynomialConversion.new unless SegmentedPolynomialConversion === result
          result.add_segment(params[0].to_f, *params[1..-1])
        end
      end
      result
    end

    # @param maps [Array<ParamMap>] Every mapping of the parameter
    # @return [Array, nil] Minimum and maximum the target accepts for an ontology parameter
    def param_range(item, maps, native)
      if item['states']
        reject_range(item, maps, 'it has states')
        return check_states(item, maps, native)
      elsif !RANGE_TYPES.include?(item['data_type'])
        reject_range(item, maps, "it's a #{item['data_type']}")
        return nil
      elsif item['minimum']
        reject_range(item, maps, "every target must accept #{item['minimum']} to #{item['maximum']}")
        return check_ontology_range(item, maps, native)
      end

      ranges = maps.map { |param_map| available_range(item, param_map, native.items[param_map.native_name]) }
      return nil if ranges.include?(nil)

      minimum = ranges.map(&:first).max
      maximum = ranges.map(&:last).min
      minimum, maximum = [minimum.ceil, maximum.floor] unless item['data_type'] == 'FLOAT'
      default = item['default']
      if minimum > maximum
        add_error(maps[0], "No value of #{item['name']} works for all of #{maps.map(&:native_name).join(', ')}")
      elsif default and !default.between?(minimum, maximum)
        add_error(maps[0], "#{item['name']} can only be #{minimum} to #{maximum}, but every target must accept its default of #{default}")
      end
      [minimum, maximum]
    end

    def reject_range(item, maps, reason)
      maps.each do |param_map|
        add_error(param_map, "#{item['name']} can't have a RANGE because #{reason}") if param_map.range
      end
    end

    def check_states(item, maps, native)
      maps.each { |param_map| check_accepts(item, param_map, native.items[param_map.native_name], state_values(item).values) }
      [item['minimum'], item['maximum']] if item['minimum']
    end

    # Every target has to accept the whole range if the ontology gives one
    def check_ontology_range(item, maps, native)
      range = [item['minimum'], item['maximum']]
      maps.each { |param_map| check_accepts(item, param_map, native.items[param_map.native_name], range) }
      range
    end

    # The range of a parameter whose limits depend on the target
    def available_range(item, param_map, native_item)
      limits = %w(MIN MAX).map { |type| ConfigParser.calculate_range_value(type, item['data_type'].to_sym, item['bit_size']) }
      if param_map.range
        check_accepts(item, param_map, native_item, param_map.range)
        range = param_map.range
      elsif conversion(param_map)
        add_error(param_map, "#{item['name']} needs a RANGE because it has a conversion")
        return nil
      else
        range = checked_range(native_item)&.minmax || limits
      end
      [[range[0], limits[0]].max, [range[1], limits[1]].min]
    end

    # Check that a native parameter accepts what it's sent for these values of an ontology parameter
    def check_accepts(item, param_map, native_item, values)
      conversion = conversion(param_map)
      return if conversion == :custom

      sent = (values + segment_bounds(conversion, values)).map { |value| sent_value(value, param_map, native_item) }
      return if sent.all? { |value| accepts?(native_item, value) }

      from = item['states'] ? state_list(item) : values.join(' to ')
      converted = conversion ? ", which converts to #{sent.minmax.join(' to ')}" : ''
      add_error(param_map, "#{param_map.native_name} must accept #{item['name']} #{from}#{converted}, but it only accepts #{accepted_values(native_item)}")
    end

    def sent_value(value, param_map, native_item)
      conversion = conversion(param_map)
      value = conversion.call(value, nil, nil) if conversion
      OntologyCommand.coerce(value, native_item)
    end

    # A segmented conversion can have its lowest or highest value where a segment starts or ends
    def segment_bounds(conversion, values)
      return [] unless SegmentedPolynomialConversion === conversion

      minimum, maximum = values.minmax
      bounds = conversion.segments.map(&:lower_bound).select { |bound| bound > minimum and bound <= maximum }
      bounds.flat_map { |bound| [bound, bound.prev_float] }
    end

    def build_command(definition, generated_name, command_map, native, ranges)
      packet = build_packet(definition, generated_name, definition['items']) do |item, item_definition|
        minimum, maximum = ranges[item.name]
        item.range = minimum..maximum if minimum
        item.default = item_definition['default']
        item.required = item_definition['required']
      end
      copy_flags(packet, command_map, native)
      packet
    end

    # Lets the tools show what the native command is before it's sent
    def copy_flags(packet, command_map, native)
      packet.restricted = native.restricted
      packet.messages_disabled = native.messages_disabled
      copy_hazardous(packet, native.hazardous_description) if native.hazardous
      command_map.native_params.each do |param|
        native_item = native.items[param.native_name]
        if ImplementsParser::SetParam === param
          state_name = state_name(native_item, OntologyCommand.constant(native_item, param.value))
          copy_hazardous(packet, native_item.hazardous[state_name]) if native_item.hazardous&.key?(state_name)
          packet.messages_disabled = true if native_item.messages_disabled&.key?(state_name)
        else
          copy_item_flags(packet.items[param.param_name], param, native_item)
        end
      end
    end

    def copy_hazardous(packet, description)
      packet.hazardous = true
      packet.hazardous_description ||= description.tr('"', "'") if description
    end

    # @param item [PacketItem] Ontology parameter
    def copy_item_flags(item, param_map, native_item)
      # Otherwise the API would write a hidden value in the log
      item.obfuscate = true if native_item.obfuscate
      # What a conversion class returns isn't known here. The interface still asks before
      # it sends a hazardous state.
      return if !item.states or !native_item.states or conversion(param_map) == :custom

      native_states = item.states.transform_values { |value| state_name(native_item, sent_value(value, param_map, native_item)) }
      hazardous = native_states.select { |_name, native_state| native_item.hazardous&.key?(native_state) }
      hazardous.transform_values! { |native_state| native_item.hazardous[native_state].to_s.tr('"', "'") }
      # Another native parameter may already have added some
      item.hazardous = hazardous.merge(item.hazardous || {}) unless hazardous.empty?
      messages_disabled = native_states.select { |_name, native_state| native_item.messages_disabled&.key?(native_state) }
      item.messages_disabled = messages_disabled.transform_values { true }.merge(item.messages_disabled || {}) unless messages_disabled.empty?
    end

    def state_name(native_item, value)
      return nil unless native_item.states

      name = value.to_s.upcase
      native_item.states.key?(name) ? name : native_item.states.key(value)
    end

    def command_map_lines(command_map)
      lines = +"  MAP_CMD #{command_map.native_name.quote_if_necessary}\n"
      command_map.native_params.each do |param|
        native_name = param.native_name.quote_if_necessary
        if ImplementsParser::SetParam === param
          lines << "    SET_PARAM #{native_name} #{quote(param.value)}\n"
        else
          lines << "    MAP_PARAM #{param.param_name.quote_if_necessary} #{native_name}\n"
          lines << conversion_lines(param)
        end
      end
      lines << "\n"
    end

    # The parser removes one pair of quotes, so text which starts with one needs another
    def quote(value)
      return value unless value.empty? or value.match?(/\A[#"']|\s/)

      value.include?('"') ? "'#{value}'" : "\"#{value}\""
    end
  end
end
