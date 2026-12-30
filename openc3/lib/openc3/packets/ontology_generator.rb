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

require 'openc3/models/ontology_model'
require 'openc3/packets/packet'
require 'openc3/packets/packet_config'
require 'openc3/packets/ontology_command_generation'
require 'openc3/packets/ontology_conformance'
require 'openc3/packets/ontology_extras'

module OpenC3
  # Checks a target's IMPLEMENTS lines against the ontologies and the target's own
  # packets, and writes the ontology packets as definitions PacketConfig can load.
  # Everything is checked at install so a mapping can't fail once data arrives.
  class OntologyGenerator
    include OntologyCommandGeneration
    include OntologyConformance
    include OntologyExtras

    HEADER = <<~TEXT
      # Generated from the IMPLEMENTS lines in target.txt and plugin.txt when the target was installed.
      # Change those lines and install the plugin again instead of editing this file.
    TEXT
    NUMERIC_TYPES = %w(INT UINT FLOAT BOOL).freeze
    TEXT_TYPES = %w(STRING BLOCK).freeze

    # @return [String] Definitions of the ontology packets, empty if there are none
    attr_reader :config
    # @return [Array<Hash>] The ontologies the target implements
    attr_reader :instances
    # @return [Array<String>] What to tell whoever installs the target: the other versions
    #   it meets, and what it has besides the ontology
    attr_reader :notes

    # @param target_name [String] Name of the target
    # @param packets [Hash<String=>Packet>] The target's native telemetry packets
    # @param commands [Hash<String=>Packet>] The target's native commands
    # @param decom_groups [Array<Array<String>>] The packet names of each TARGET_MICROSERVICE DECOM
    def initialize(target_name, packets, commands: {}, decom_groups: [])
      @target_name = target_name
      @packets = packets
      @commands = commands
      @decom_groups = decom_groups
      @config = ''
      @instances = []
      @notes = []
      @errors = []
      @claimed_names = {}
      @extras = []
    end

    # @param implementations [Array<ImplementsParser::Implementation>]
    # @param definitions [Hash<String=>Hash<String=>Hash>] Ontology definitions by name and
    #   version. An implementation without any only has its native names checked.
    # @raise [RuntimeError] Lists every problem found
    def generate(implementations, definitions)
      implementations.each_with_index do |implementation, index|
        # Mappings can be in both target.txt and plugin.txt
        problem = implementation.duplicate_problem(implementations.first(index))
        if problem
          add_error(implementation, problem)
          next
        end
        implementation.packet_maps.each { |packet_map| check_source(packet_map) }
        implementation.command_maps.each { |command_map| check_native_command(command_map) }
        versions = definitions[implementation.ontology_name]
        implement(implementation, versions) if versions
      end
      unless @errors.empty?
        raise "Target #{@target_name} doesn't match the ontologies it implements:\n  #{@errors.join("\n  ")}"
      end

      @config = "#{HEADER}\n#{@config}" unless @config.empty?
    end

    private

    def add_error(line, message)
      @errors << "#{line.location}: #{message}"
    end

    def add_note(implementation, text)
      name = [@target_name, implementation.ontology_name, implementation.instance].compact.join(' ')
      @notes << "Target #{name} #{text}"
    end

    def check_source(packet_map)
      source = @packets[packet_map.source_name]
      if source.nil? or packet_map.source_name == PacketConfig::LIMITS_GROUP_PACKET
        add_error(packet_map, "Telemetry packet #{@target_name} #{packet_map.source_name} does not exist")
        return
      end

      packet_map.item_maps.each do |item_map|
        unless source.items[item_map.source_name]
          add_error(item_map, "Item #{@target_name} #{packet_map.source_name} #{item_map.source_name} does not exist")
        end
      end
    end

    def implement(implementation, versions)
      name = implementation.ontology_name
      definition = OntologyModel.newest(versions, implementation.version)
      unless definition
        add_error(implementation, "IMPLEMENTS #{name} #{implementation.version} isn't compatible with the installed version#{'s' if versions.length > 1} #{versions.keys.join(', ')}")
        return
      end

      others = versions.values.reverse - [definition]
      provided = { 'commands' => {}, 'telemetry' => {} }
      @extras = []
      commands = implement_commands(implementation, definition, others, provided['commands'])
      telemetry = implement_telemetry(implementation, definition, others, provided['telemetry'])
      # The items of an extra packet are extra too
      extras = @extras.uniq.reject { |extra| extra.include?(' ') and @extras.include?(extra.split[0]) }
      add_note(implementation, "also has #{extras.join(', ')}, which #{name} doesn't define") unless extras.empty?
      @instances << {
        'ontology' => name, 'versions' => versions_met(implementation, versions, definition, provided),
        'instance' => implementation.instance, 'label' => implementation.label,
        'commands' => commands, 'telemetry' => telemetry,
      }
    end

    # @param others [Array<Hash>] Definitions of the ontology's other versions, the newest first
    # @param provided [Hash<String=>Hash>] Gets the definition of each packet the target has
    # @return [Hash<String=>Hash>] The packet_name and items of each telemetry packet the target has
    def implement_telemetry(implementation, definition, others, provided)
      name = implementation.ontology_name
      telemetry = {}
      packet_names(definition, others, 'telemetry', implementation.packet_maps.map(&:packet_name)).each do |packet_name|
        native_name = implementation.target_packet_name(packet_name)
        packet = definition['telemetry'][packet_name]
        other_packets = others.filter_map { |other| other['telemetry'][packet_name] }
        packet_maps = implementation.packet_maps.select { |packet_map| packet_map.packet_name == packet_name }
        mapped_packet, packet_maps = add_mapped_items(implementation, packet, other_packets, packet_maps) unless packet_maps.empty?
        if !packet_maps.empty?
          add_extra(packet_name) unless packet or !other_packets.empty?
          items = map_packet(implementation, definition, mapped_packet, native_name, packet_maps)
          packet = mapped_packet
        elsif @packets[native_name]
          packet ||= other_packets.find { |other| problems_in { check_native_packet(implementation, other, native_name) }.empty? }
          next unless packet

          packet = add_matching_items(packet, other_packets, @packets[native_name]) { |item, native_item| native_problem(item, native_item).nil? }
          items = match_packet(implementation, definition, packet, native_name)
        elsif packet.nil? or packet['optional']
          next
        else
          add_error(implementation, "#{name} requires telemetry packet #{packet_name}. Map it with MAP_TLM #{packet_name} <Native Packet Name>")
          next
        end
        claim_name('Telemetry packet', native_name, implementation)
        telemetry[packet_name] = { 'packet_name' => native_name, 'items' => items }
        provided[packet_name] = { 'items' => packet['items'].select { |item| items.key?(item['name']) } }
      end
      telemetry
    end

    # @param others (see #implement_telemetry)
    # @param provided (see #implement_telemetry)
    # @return [Hash<String=>Hash>] The packet_name and parameters of each command the target has
    def implement_commands(implementation, definition, others, provided)
      name = implementation.ontology_name
      commands = {}
      packet_names(definition, others, 'commands', implementation.command_maps.map(&:command_name)).each do |command_name|
        generated_name = implementation.target_packet_name(command_name)
        packet = definition['commands'][command_name]
        other_packets = others.filter_map { |other| other['commands'][command_name] }
        command_map = implementation.command_maps.find { |map| map.command_name == command_name }
        if command_map
          add_extra(command_name) unless packet or !other_packets.empty?
          packet, command_map = add_mapped_params(implementation, packet, other_packets, command_map)
          parameters = map_command(implementation, definition, packet, generated_name, command_map)
        elsif @commands[generated_name]
          packet ||= other_packets.find { |other| problems_in { check_matching_command(implementation, other, generated_name) }.empty? }
          next unless packet

          packet = add_matching_params(implementation, packet, other_packets, @commands[generated_name])
          parameters = match_command(implementation, definition, packet, generated_name)
        elsif packet.nil? or packet['optional']
          next
        else
          add_error(implementation, "#{name} requires command #{command_name}. Map it with MAP_CMD #{command_name} <Native Command Name>")
          next
        end
        claim_name('Command', generated_name, implementation)
        commands[command_name] = { 'packet_name' => generated_name, 'parameters' => parameters }
        provided[command_name] = { 'items' => packet['items'], 'supported' => parameters.keys }
      end
      commands
    end

    def packet_names(definition, others, kind, mapped_names)
      definition[kind].keys | mapped_names | others.flat_map { |other| other[kind].keys }
    end

    # Names are joined with underscores, which they can also contain, so different
    # ontologies and instances can end up with the same one
    def claim_name(type, name, implementation)
      other = (@claimed_names[[type, name]] ||= implementation)
      return if other.equal?(implementation)

      add_error(implementation, "#{type} #{@target_name} #{name} is already used for IMPLEMENTS #{other.ontology_name} at #{other.location}. " \
                                "Give one of them another instance name with AS.")
    end

    # Define an ontology packet which is filled in from one or more native packets
    #
    # @return [Hash<String=>Array<Array(String, String)>>] The native packet and item
    #   names each item is read from
    def map_packet(implementation, definition, packet, native_name, packet_maps)
      if @packets[native_name]
        add_error(packet_maps[0], "Telemetry packet #{@target_name} #{native_name} already exists. Remove its MAP_TLM lines to use it as is, or rename it.")
        return {}
      end

      items = packet['items'].to_h { |item| [item['name'], item] }
      sources = {}
      packet_maps.each do |packet_map|
        check_item_maps(packet_map, items)
        packet_map.item_maps.each { |item_map| (sources[item_map.item_name] ||= []) << [packet_map.source_name, item_map.source_name] }
      end
      check_required_items(packet_maps, items)
      check_decom_groups(packet_maps, native_name)

      @config << build_telemetry(packet, native_name, items.values.select { |item| sources.key?(item['name']) }).to_config(:TELEMETRY)
      @config << ontology_line(implementation, definition, packet)
      packet_maps.each do |packet_map|
        @config << "  MAP_TLM #{packet_map.source_name.quote_if_necessary}\n"
        packet_map.item_maps.each do |item_map|
          @config << "    MAP_ITEM #{item_map.item_name.quote_if_necessary} #{item_map.source_name.quote_if_necessary}\n"
          @config << conversion_lines(item_map)
        end
        unavailable_items(packet_map, packet_maps).each { |item_name| @config << "    MAP_ITEM #{item_name.quote_if_necessary}\n" }
      end
      @config << "\n"
      sources
    end

    # Native packets which map some of the same items are alternatives, such as one for
    # USB and one for Bluetooth, so the device may only send one of them. Otherwise
    # they're combined: each fills in its own items and the others keep their last value.
    def alternatives?(packet_map, other)
      packet_map.item_maps.map(&:item_name).intersect?(other.item_maps.map(&:item_name))
    end

    # @return [Array<String>] The items which have no value once this native packet
    #   arrives, because only its alternatives have them
    def unavailable_items(packet_map, packet_maps)
      alternatives, combined = (packet_maps - [packet_map]).partition { |other| alternatives?(packet_map, other) }
      alternatives, combined = [alternatives, combined].map { |maps| maps.flat_map(&:item_maps).map(&:item_name).uniq }
      alternatives - combined - packet_map.item_maps.map(&:item_name)
    end

    def check_required_items(packet_maps, items)
      required = items.values.reject { |item| item['optional'] }.map { |item| item['name'] }
      missing = required - packet_maps.flat_map(&:item_maps).map(&:item_name)
      unless missing.empty?
        source_names = packet_maps.map(&:source_name).join(' or ')
        add_error(packet_maps[0], "MAP_TLM #{packet_maps[0].packet_name} #{source_names} must map required item(s) #{missing.join(', ')}")
      end

      packet_maps.each do |packet_map|
        unavailable = required & unavailable_items(packet_map, packet_maps)
        next if unavailable.empty?

        source_names = packet_maps.select { |other| !other.equal?(packet_map) and alternatives?(packet_map, other) }.map(&:source_name).join(' and ')
        add_error(packet_map, "MAP_TLM #{packet_map.packet_name} #{packet_map.source_name} must map required item(s) #{unavailable.join(', ')}, " \
                              "because it maps some of the same items as #{source_names} and the target may only send one of them")
      end
    end

    # The last values are kept in memory, so a process only has those of the packets it decommutates
    def check_decom_groups(packet_maps, native_name)
      packet_maps.combination(2) do |packet_map, other|
        next if alternatives?(packet_map, other)
        next if decom_group(packet_map) == decom_group(other)

        add_error(other, "#{native_name} combines items from #{packet_map.source_name} and #{other.source_name}, " \
                         "so list both of them under the same TARGET_MICROSERVICE DECOM")
      end
    end

    def decom_group(packet_map)
      @decom_groups.find_index { |packet_names| packet_names.include?(packet_map.source_name) }
    end

    def check_item_maps(packet_map, items)
      if packet_map.item_maps.empty?
        add_error(packet_map, "MAP_TLM #{packet_map.packet_name} #{packet_map.source_name} doesn't map any items")
      end

      source = @packets[packet_map.source_name]
      packet_map.item_maps.each do |item_map|
        item = items[item_map.item_name]
        # What a conversion returns isn't known until it runs
        next unless item and item_map.conversions.empty?

        source_item = source&.items&.[](item_map.source_name)
        problem = mapping_problem(item, source_item) if source_item
        add_error(item_map, "#{item_map.item_name} can't be read from #{item_map.source_name} without a conversion because #{problem}") if problem
      end
    end

    # Use a native packet which already matches the ontology
    #
    # @return (see #map_packet)
    def match_packet(implementation, definition, packet, native_name)
      sources = check_native_packet(implementation, packet, native_name)
      @config << "SELECT_TELEMETRY #{@target_name.quote_if_necessary} #{native_name}\n"
      @config << ontology_line(implementation, definition, packet)
      @config << "\n"
      sources
    end

    # @return (see #map_packet)
    def check_native_packet(implementation, packet, native_name)
      native_packet = @packets[native_name]
      sources = {}
      packet['items'].each do |item|
        native_item = native_packet.items[item['name']]
        if native_item.nil?
          add_error(implementation, "#{@target_name} #{native_name} must have the required item #{item['name']}") unless item['optional']
          next
        end
        sources[item['name']] = [[native_name, item['name']]]
        problem = native_problem(item, native_item)
        add_error(implementation, "#{@target_name} #{native_name} #{item['name']} doesn't match the ontology because #{problem}") if problem
      end
      sources
    end

    # Why the target's own item can't be the ontology's. Readers see its state names, so
    # they have to match too.
    def native_problem(item, native_item)
      mapping_problem(item, native_item) || ("its states aren't #{state_list(item)}" if state_values(item) != native_item.states)
    end

    def ontology_line(implementation, definition, packet)
      line = "  ONTOLOGY #{implementation.ontology_name} #{definition['version']} #{packet['packet_name'].quote_if_necessary}"
      line << " #{implementation.instance}" if implementation.instance
      line << " \"#{implementation.label}\"" if implementation.label
      "#{line}\n"
    end

    # @param map [ItemMap, ParamMap]
    def conversion_lines(map)
      map.conversions.map { |keyword, params| "      #{keyword} #{params.map { |param| param.to_s.quote_if_necessary }.join(' ')}\n" }.join
    end

    # @return [String, nil] Why a native item's value can't be used as is
    def mapping_problem(item, source_item)
      if source_item.array_size and !item['array_size']
        return "it's an array"
      elsif item['array_size'] and !source_item.array_size
        return "it isn't an array"
      end

      type = source_type(source_item)
      return "its value is a #{type}, not a number" if NUMERIC_TYPES.include?(item['data_type']) and TEXT_TYPES.include?(type)

      item_states = state_values(item)
      source_states = source_item.states
      return nil unless item_states and source_states

      state, value = source_states.find { |_name, state_value| state_value != 'ANY' and !item_states.value?(state_value) }
      return "its state #{state} (#{value}) isn't one of #{state_list(item)}" if state

      state, value = source_states.find { |state_name, state_value| item_states.key?(state_name) and item_states[state_name] != state_value }
      return "its state #{state} is #{value}, not #{item_states[state]}" if state

      nil
    end

    # The type of the value a mapping reads. Items with states are read as raw values.
    def source_type(source_item)
      if source_item.states or source_item.read_conversion.nil?
        source_item.data_type.to_s
      else
        source_item.read_conversion.converted_type.to_s
      end
    end

    def state_values(item)
      item['states']&.transform_values { |state| state['value'] }
    end

    def state_list(item)
      return 'defined' unless item['states']

      item['states'].map { |state_name, state| "#{state_name} (#{state['value']})" }.join(', ')
    end

    def build_telemetry(definition, native_name, items)
      build_packet(definition, native_name, items) do |item, item_definition|
        # Kept with the packet so a target doesn't change until it's installed again
        item.meta['RANGE'] = [item_definition['minimum'], item_definition['maximum']] if item_definition['minimum']
      end
    end

    # @yield [PacketItem, Hash] Each item and its definition
    def build_packet(definition, native_name, items)
      packet = Packet.new(@target_name, native_name, definition['endianness'].to_sym, definition['description'].tr('"', "'"))
      items.each do |item_definition|
        item = packet.append_item(item_definition['name'], item_definition['bit_size'], item_definition['data_type'].to_sym, item_definition['array_size'])
        item.description = item_definition['description']
        item.format_string = item_definition['format_string']
        item.units_full = item_definition['units_full']
        item.units = item_definition['units']
        item.states = state_values(item_definition)
        yield item, item_definition
        item.meta['SEMANTIC'] = [item_definition['semantic'].tr('"', "'")] if item_definition['semantic']
      end
      packet
    end
  end
end
