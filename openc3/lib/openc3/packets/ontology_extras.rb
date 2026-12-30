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

require 'openc3/packets/parsers/implements_parser'

module OpenC3
  # The part of OntologyGenerator which defines what a target has besides the version of
  # the ontology it implements: things another version defines, and items of its own. They
  # never stop an install, so a plugin can map what only a newer version has. One which
  # can't be defined is left out, with a note.
  module OntologyExtras
    # Why COSMOS can't make a definition from one of the target's own items
    class CopyError < StandardError; end

    INTEGER_SIZES = [8, 16, 32, 64].freeze
    TRUE_FALSE_STATES = { 'FALSE' => { 'value' => 0 }, 'TRUE' => { 'value' => 1 } }.freeze

    private

    # Define the mapped items which the packet doesn't have
    #
    # @param packet [Hash, nil] The packet in the version the target implements
    # @param others [Array<Hash>] The packet in the other versions, the newest first
    # @return [Array(Hash, Array<PacketMap>)] The packet and its maps, without what's left out
    def add_mapped_items(implementation, packet, others, packet_maps)
      name = packet_maps[0].packet_name
      packet ||= added_packet(name, others, @packets[packet_maps[0].source_name])
      names = packet_maps.flat_map(&:item_maps).map(&:item_name).uniq - item_names(packet)
      added = names.to_h { |item_name| [item_name, mapped_item(implementation, name, item_name, others, packet_maps)] }.compact
      kept = packet_maps.filter_map do |packet_map|
        item_maps = packet_map.item_maps.reject { |item_map| names.include?(item_map.item_name) and !added.key?(item_map.item_name) }
        next if item_maps.empty? and !packet_map.item_maps.empty?

        packet_map.dup.tap { |copy| copy.item_maps = item_maps }
      end
      [with_items(packet, added.values), kept]
    end

    # @return [Hash, nil] Definition of the item, or nil if it's left out
    def mapped_item(implementation, packet_name, name, others, packet_maps)
      mapped = packet_maps.flat_map do |packet_map|
        source_items = @packets[packet_map.source_name]&.items || {}
        packet_map.item_maps.select { |item_map| item_map.item_name == name }.map { |item_map| [item_map, source_items[item_map.source_name]] }
      end
      return nil if mapped.any? { |_item_map, source_item| source_item.nil? } # check_source reports it

      known = defined_items(others, name).find do |item|
        mapped.all? { |item_map, source_item| !item_map.conversions.empty? or mapping_problem(item, source_item).nil? }
      end
      return known if known

      item_map, source_item = mapped[0]
      item = copy_telemetry_item(name, source_item, item_map.conversions)
      add_extra(packet_name, name)
      item
    rescue CopyError => e
      leave_out(implementation, packet_name, name, "#{item_map.location}: #{item_map.source_name} can't be copied because #{e.message}")
    end

    # Define the mapped parameters which the command doesn't have, and the optional ones of
    # other versions, which only accept their default like any which aren't mapped
    #
    # @param packet (see #add_mapped_items)
    # @param others (see #add_mapped_items)
    # @return [Array(Hash, CommandMap)] The command and its map, without what's left out
    def add_mapped_params(implementation, packet, others, command_map)
      native = @commands[command_map.native_name]
      name = command_map.command_name
      implemented = !packet.nil?
      packet ||= added_packet(name, others, native)
      names = command_map.param_maps.map(&:param_name).uniq - item_names(packet)
      added = names.to_h do |param_name|
        param_maps = command_map.param_maps.select { |param_map| param_map.param_name == param_name }
        [param_name, native && mapped_param(implementation, packet, param_name, others, command_map, param_maps, native, implemented)]
      end.compact
      kept = command_map.dup
      kept.native_params = command_map.native_params.reject do |param|
        ImplementsParser::ParamMap === param and names.include?(param.param_name) and !added.key?(param.param_name)
      end
      packet = with_items(packet, added.values)
      unmapped = others.flat_map { |other| other['items'] }.select { |item| item['optional'] and !item_names(packet).include?(item['name']) }
      [with_items(packet, unmapped.uniq { |item| item['name'] }), kept]
    end

    # @param implemented [Boolean] Whether the version the target implements has the command
    # @return (see #mapped_item)
    def mapped_param(implementation, packet, name, others, command_map, param_maps, native, implemented)
      command_name = command_map.command_name
      return nil unless param_maps.all? { |param_map| native.items[param_map.native_name] } # check_native_param reports it

      # Commands written for the version the target implements don't send it
      required = param_maps.find { |param_map| implemented and native.items[param_map.native_name].required }
      if required
        add_error(required, "#{command_name} #{name} can't be mapped to #{required.native_name}, which is REQUIRED, because " \
                            "#{implementation.ontology_name} #{implementation.version} doesn't have it. Use SET_PARAM to give it a value.")
        return nil
      end

      param_map = param_maps[0]
      native_item = native.items[param_map.native_name]
      problems = []
      check = lambda do |item|
        map = command_map.dup.tap { |copy| copy.native_params = param_maps }
        problems = problems_in { check_param_maps(packet.merge('items' => [item]), map, native) }
        problems.empty?
      end
      known = defined_items(others, name).filter_map { |item| implemented ? with_default(item, param_map, native_item) : item }.find(&check)
      return known if known

      item = copy_parameter(name, native_item, param_map, required: !implemented && native_item.required)
      return leave_out(implementation, command_name, name, problems[0]) unless check.call(item)

      add_extra(command_name, name)
      item
    rescue CopyError => e
      leave_out(implementation, command_name, name, "#{param_map.location}: #{param_map.native_name} can't be copied because #{e.message}")
    end

    # Define the items of other versions which a native packet also has
    #
    # @param others (see #add_mapped_items)
    # @yield [Hash, PacketItem] Definition of an item and the target's own item. Whether they match.
    def add_matching_items(packet, others, native)
      items = others.flat_map { |other| other['items'] }.select do |item|
        native_item = native.items[item['name']]
        native_item and !item_names(packet).include?(item['name']) and yield(item, native_item)
      end
      with_items(packet, items.uniq { |item| item['name'] })
    end

    # A packet which the implemented version doesn't have, with no items yet
    #
    # @param native [Packet, nil] The target's own packet it's mapped from
    def added_packet(name, others, native)
      return others[0].merge('items' => []) unless others.empty?

      { 'packet_name' => name, 'description' => native&.description.to_s, 'endianness' => (native&.default_endianness || :BIG_ENDIAN).to_s, 'items' => [] }
    end

    def item_names(packet)
      packet['items'].map { |item| item['name'] }
    end

    def with_items(packet, items)
      packet.merge('items' => packet['items'] + items.map { |item| item.merge('optional' => true) })
    end

    def defined_items(packets, name)
      packets.flat_map { |packet| packet['items'] }.select { |item| item['name'] == name }
    end

    # @return [Array<String>] Problems the block finds, which aren't added to the target's errors
    def problems_in
      errors = @errors
      @errors = []
      yield
      @errors
    ensure
      @errors = errors
    end

    def copy_telemetry_item(name, source_item, conversions)
      item = copy_item(name, source_item)
      if conversions.empty?
        type = source_type(source_item)
        bit_size = source_item.states || source_item.read_conversion.nil? ? source_item.bit_size : source_item.read_conversion.converted_bit_size
      else
        raise CopyError, "COSMOS can't tell what its conversion returns" if conversions.any? { |keyword, _params| keyword == 'READ_CONVERSION' }

        item = without_value_format(item)
        type = 'FLOAT'
      end
      if type == 'BOOL' # Mapped as 0 and 1
        type = 'UINT'
        item['states'] ||= TRUE_FALSE_STATES
      end
      item.merge(copied_size(type, bit_size, source_item))
    end

    def copy_parameter(name, native_item, param_map, required:)
      raise CopyError, "it's an array" if native_item.array_size

      item = copy_item(name, native_item).merge('required' => required)
      if param_map.conversions.empty?
        item.merge!('minimum' => native_item.range&.first, 'maximum' => native_item.range&.last) if native_item.states
        type = native_item.data_type.to_s
        bit_size = native_item.bit_size
      else
        item = without_value_format(item)
        type = 'FLOAT'
      end
      unless required
        item['default'] = default_before_conversion(param_map, native_item)
        raise CopyError, "its default isn't a number" if OntologyCommandGeneration::RANGE_TYPES.include?(type) and !(Numeric === item['default'])
      end
      item.merge(copied_size(type, bit_size, native_item))
    end

    def copy_item(name, native_item)
      {
        'name' => name, 'description' => native_item.description.to_s,
        'units' => native_item.units, 'units_full' => native_item.units_full, 'format_string' => native_item.format_string,
        'states' => native_item.states&.transform_values { |value| { 'value' => { true => 1, false => 0 }.fetch(value, value) } },
      }.compact
    end

    # The item's own don't fit the other side of a conversion
    def without_value_format(item)
      item.except('units', 'units_full', 'format_string', 'states')
    end

    # @param type [String] Type of the value
    # @param bit_size [Integer, nil] Its size if it's known
    # @return [Hash] The type and a size which can follow any other item in a packet
    def copied_size(type, bit_size, native_item)
      bit_size = nil unless bit_size&.positive?
      case type
      when 'INT', 'UINT'
        bit_size = INTEGER_SIZES.find { |size| size >= (bit_size || 64) } || (bit_size.fdiv(8).ceil * 8)
      when 'FLOAT'
        bit_size ||= 64
      when 'STRING', 'BLOCK'
        raise CopyError, 'its size varies' if bit_size.nil? or native_item.variable_bit_size
      else
        raise CopyError, "COSMOS can't tell what type its value is" if type.empty? or type == 'DERIVED'

        raise CopyError, "ontology packets can't have a #{type}"
      end
      size = { 'data_type' => type, 'bit_size' => bit_size }
      return size unless native_item.array_size
      raise CopyError, 'its size varies' if !native_item.array_size.positive? or native_item.variable_bit_size

      size.merge('array_size' => native_item.array_size / native_item.bit_size * bit_size)
    end

    # Change a REQUIRED parameter so commands which don't send it still work
    #
    # @return [Hash, nil] nil if it can't have a default
    def with_default(item, param_map, native_item)
      return item unless item['required']

      item.merge('required' => false, 'default' => default_before_conversion(param_map, native_item))
    rescue CopyError
      nil
    end

    # @return [Object] The value which sends the native parameter's own default
    def default_before_conversion(param_map, native_item)
      return native_item.default if param_map.conversions.empty?

      keyword, coefficients = param_map.conversions[0]
      offset, slope = coefficients.map(&:to_f) if keyword == 'POLY_WRITE_CONVERSION' and coefficients.length <= 2
      raise CopyError, "COSMOS can't tell its default from the conversion" if slope.nil? or slope.zero? or !(Numeric === native_item.default)

      (native_item.default - offset) / slope
    end

    # Remember something which no version of the ontology has
    def add_extra(*names)
      @extras << names.join(' ')
    end

    # @return [nil]
    def leave_out(implementation, packet_name, name, reason)
      add_note(implementation, "leaves out #{packet_name} #{name}. #{reason}")
      nil
    end
  end
end
