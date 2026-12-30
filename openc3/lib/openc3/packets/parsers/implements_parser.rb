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
  # Parses the IMPLEMENTS lines, and the mappings under them, which a target has in
  # target.txt or under TARGET in plugin.txt. This only checks syntax.
  # OntologyGenerator checks the names against the ontology and the target's packets.
  class ImplementsParser
    VERSION_REGEX = /\A\d+(\.\d+){0,2}\z/
    INSTANCE_REGEX = /\A[A-Z](?:_?[A-Z0-9])*\z/

    # instance and label are nil unless the line has AS.
    # location is where the line is, for errors found after parsing.
    Implementation = Struct.new(:ontology_name, :version, :instance, :label, :location, :packet_maps, :command_maps) do
      # @param ontology_packet_name [String] Name of a command or telemetry packet in the ontology
      # @return [String] Its name in the target
      def target_packet_name(ontology_packet_name)
        [ontology_name, instance, ontology_packet_name].compact.join('_')
      end

      # @param others [Array<Implementation>] The target's other implementations
      # @return [String, nil] Why the target can't have this one too
      def duplicate_problem(others)
        same = others.find { |other| other.ontology_name == ontology_name and other.instance == instance }
        return nil unless same

        if same.version != version
          "#{[ontology_name, instance].compact.join(' ')} already has an IMPLEMENTS line. One line covers every version the target meets."
        elsif instance
          "#{ontology_name} already has an instance named #{instance}"
        else
          "#{ontology_name} is already implemented by this target. Use AS <Instance Name> to implement it more than once."
        end
      end
    end
    PacketMap = Struct.new(:packet_name, :source_name, :location, :item_maps)
    # conversions is an array of [keyword, parameters]
    ItemMap = Struct.new(:item_name, :source_name, :location, :conversions)
    # native_params has a ParamMap or SetParam for each native parameter, in the order they're written
    CommandMap = Struct.new(:command_name, :native_name, :location, :native_params) do
      def param_maps
        native_params.grep(ParamMap)
      end

      def set_params
        native_params.grep(SetParam)
      end
    end
    # range is nil or [minimum, maximum]
    ParamMap = Struct.new(:param_name, :native_name, :location, :conversions, :range)
    # value is the text from the file, because its type depends on the native parameter
    SetParam = Struct.new(:native_name, :value, :location)

    # @return [Array<Implementation>]
    attr_reader :implementations

    def initialize
      @implementations = []
      finish_map()
    end

    # @param parser [ConfigParser] Configuration parser
    # @param keyword [String] One of the keywords Target accepts for ontologies
    # @param params [Array<String>] The keyword's parameters
    def parse(parser, keyword, params)
      case keyword
      when 'IMPLEMENTS'
        parse_implements(parser, params)
      when 'MAP_TLM'
        parse_map_tlm(parser, params)
      when 'MAP_ITEM'
        parse_map_item(parser, params)
      when 'MAP_CMD'
        parse_map_cmd(parser, params)
      when 'MAP_PARAM'
        parse_map_param(parser, params)
      when 'SET_PARAM'
        parse_set_param(parser, params)
      when 'RANGE'
        parse_range(parser, params)
      when 'READ_CONVERSION', 'POLY_READ_CONVERSION', 'SEG_POLY_READ_CONVERSION'
        parse_conversion(parser, keyword, params, @item_map, 'MAP_ITEM')
      else # A write conversion
        parse_conversion(parser, keyword, params, @param_map, 'MAP_PARAM')
      end
    end

    private

    def finish_map
      @packet_map = nil
      @item_map = nil
      @command_map = nil
      @param_map = nil
    end

    def parse_conversion(parser, keyword, params, map, map_keyword)
      raise parser.error("#{keyword} must be under #{map_keyword}") unless map

      parser.verify_num_parameters(1, nil, "#{keyword} <Conversion Parameters>")
      map.conversions << [keyword, params.dup]
    end

    def parse_implements(parser, params)
      usage = 'IMPLEMENTS <Ontology Name> <Version> [AS <Instance Name> <Label (optional)>]'
      parser.verify_num_parameters(2, 5, usage)
      raise parser.error("Invalid version #{params[1]}. Must be a version such as 1 or 1.2", usage) unless params[1].match?(VERSION_REGEX)

      instance, label = parse_instance(parser, params[2..], usage)
      implementation = Implementation.new(params[0].upcase, params[1], instance, label, nil, [], [])
      problem = implementation.duplicate_problem(@implementations)
      raise parser.error(problem, usage) if problem

      @implementations << implementation
      implementation.location = location(parser)
      finish_map()
    end

    # @return [Array(String, String)] Name and label, each nil if there is none
    def parse_instance(parser, params, usage)
      as, name, label = params
      return nil unless as
      raise parser.error("Unexpected #{as}. Use AS <Instance Name> to name an instance.", usage) unless as.upcase == 'AS'
      raise parser.error('AS must be followed by the name of the instance', usage) unless name
      unless name.upcase.match?(INSTANCE_REGEX)
        raise parser.error("Invalid instance name #{name}. Must start with a letter and only contain letters, numbers, and single underscores", usage)
      end

      # Like descriptions, because it's written to a definition file in double quotes
      label = label.to_s.tr('"', "'")
      [name.upcase, label.empty? ? nil : label]
    end

    def parse_map_tlm(parser, params)
      usage = 'MAP_TLM <Ontology Packet Name> <Native Packet Name>'
      parser.verify_num_parameters(2, 2, usage)
      raise parser.error('MAP_TLM must be under IMPLEMENTS', usage) if @implementations.empty?

      packet_name, source_name = params.map(&:upcase)
      packet_maps = @implementations[-1].packet_maps
      if packet_maps.any? { |map| map.packet_name == packet_name and map.source_name == source_name }
        raise parser.error("#{packet_name} is already mapped from #{source_name}", usage)
      end

      finish_map()
      @packet_map = PacketMap.new(packet_name, source_name, location(parser), [])
      packet_maps << @packet_map
    end

    def parse_map_item(parser, params)
      usage = 'MAP_ITEM <Ontology Item Name> <Native Item Name>'
      parser.verify_num_parameters(2, 2, usage)
      raise parser.error('MAP_ITEM must be under MAP_TLM', usage) unless @packet_map

      item_name, source_name = params.map(&:upcase)
      raise parser.error("#{item_name} is already mapped", usage) if @packet_map.item_maps.any? { |map| map.item_name == item_name }

      @item_map = ItemMap.new(item_name, source_name, location(parser), [])
      @packet_map.item_maps << @item_map
    end

    def parse_map_cmd(parser, params)
      usage = 'MAP_CMD <Ontology Command Name> <Native Command Name>'
      parser.verify_num_parameters(2, 2, usage)
      raise parser.error('MAP_CMD must be under IMPLEMENTS', usage) if @implementations.empty?

      command_name, native_name = params.map(&:upcase)
      command_maps = @implementations[-1].command_maps
      raise parser.error("#{command_name} is already mapped", usage) if command_maps.any? { |map| map.command_name == command_name }

      finish_map()
      @command_map = CommandMap.new(command_name, native_name, location(parser), [])
      command_maps << @command_map
    end

    def parse_map_param(parser, params)
      usage = 'MAP_PARAM <Ontology Parameter Name> <Native Parameter Name>'
      parser.verify_num_parameters(2, 2, usage)
      param_name, native_name = params.map(&:upcase)
      check_native_param(parser, 'MAP_PARAM', native_name, usage)

      @param_map = ParamMap.new(param_name, native_name, location(parser), [], nil)
      @command_map.native_params << @param_map
    end

    def parse_set_param(parser, params)
      usage = 'SET_PARAM <Native Parameter Name> <Value>'
      parser.verify_num_parameters(2, 2, usage)
      native_name = params[0].upcase
      check_native_param(parser, 'SET_PARAM', native_name, usage)

      @command_map.native_params << SetParam.new(native_name, params[1], location(parser))
      @param_map = nil
    end

    def check_native_param(parser, keyword, native_name, usage)
      raise parser.error("#{keyword} must be under MAP_CMD", usage) unless @command_map
      return unless @command_map.native_params.any? { |param| param.native_name == native_name }

      raise parser.error("#{native_name} already has a value", usage)
    end

    def parse_range(parser, params)
      usage = 'RANGE <Minimum Value> <Maximum Value>'
      parser.verify_num_parameters(2, 2, usage)
      raise parser.error('RANGE must be under MAP_PARAM', usage) unless @param_map
      raise parser.error("#{@param_map.param_name} already has a RANGE", usage) if @param_map.range

      range = params.map(&:convert_to_value)
      unless range.all? { |value| value.is_a?(Integer) or (value.is_a?(Float) and value.finite?) } and range[0] < range[1]
        raise parser.error("Invalid RANGE #{params.join(' ')}. The minimum must be a number less than the maximum.", usage)
      end

      @param_map.range = range
    end

    # plugin.txt is parsed from a temporary file, so only target.txt has a useful name.
    # Lines are counted after ERB runs, so in a loop only the instance tells which one it is.
    def location(parser)
      filename = File.basename(parser.filename.to_s)
      filename = 'plugin.txt' if filename.start_with?('plugin.txt')
      implementation = @implementations[-1]
      instance = " (#{implementation.ontology_name} #{implementation.instance})" if implementation.instance
      "#{filename}:#{parser.line_number}#{instance}"
    end
  end
end
