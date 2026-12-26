# encoding: ascii-8bit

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

require 'openc3/config/config_parser'
require 'openc3/packets/packet_config'
require 'openc3/packets/parsers/packet_parser'
require 'openc3/packets/parsers/packet_item_parser'
require 'openc3/packets/parsers/state_parser'
require 'openc3/packets/parsers/format_string_parser'

module OpenC3
  # Parses an ontology.txt file: the commands and telemetry a target provides to
  # implement an ontology. It uses the command and telemetry definition syntax,
  # limited to the keywords which describe an item's meaning rather than its layout.
  class OntologyParser
    URL = 'https://docs.openc3.com/docs/configuration/ontology'
    VERSION_REGEX = /\A\d+\.\d+(\.\d+)?\z/
    # The rest of PacketItem#as_json is the binary layout and limits, which
    # belong to the implementing target
    ITEM_KEYS = %w(name description data_type bit_size array_size minimum maximum units units_full format_string states).freeze
    PARAMETER_KEYS = (ITEM_KEYS + %w(default required)).freeze
    NUMERIC_TYPES = [:INT, :UINT, :FLOAT].freeze

    # @param filename [String] Path to the ontology.txt file
    # @param name [String] Name the file must define
    # @return [Hash] The version, description, and command and telemetry packets keyed by name
    def self.parse_file(filename, name)
      self.new(name).parse_file(filename)
    end

    def initialize(name)
      @name = name
      @started = false
      @version = nil
      @description = nil
      @commands = {}
      @telemetry = {}
      @packet = nil
      @cmd_or_tlm = nil
      @item = nil
      @optional = {}.compare_by_identity
      @semantics = {}.compare_by_identity
    end

    def parse_file(filename)
      parser = ConfigParser.new(URL)
      # ERB isn't run because an ontology must mean the same thing on every install
      parser.parse_file(filename, false, true, false) do |keyword, params|
        # A blank line at the end of the file has a nil keyword
        process_keyword(parser, keyword, params) if keyword
      end
      raise parser.error("#{filename} must start with ONTOLOGY") unless @started
      raise parser.error("ONTOLOGY #{@name} must define at least one COMMAND or TELEMETRY packet") unless @packet

      finish_packet(parser)
      {
        'version' => @version,
        'description' => @description,
        'commands' => @commands.transform_values { |packet| packet_hash(packet, PARAMETER_KEYS) },
        'telemetry' => @telemetry.transform_values { |packet| packet_hash(packet, ITEM_KEYS) },
      }
    end

    private

    def process_keyword(parser, keyword, params)
      raise parser.error("ONTOLOGY must be the first keyword, not #{keyword}") unless @started or keyword == 'ONTOLOGY'

      case keyword
      when 'ONTOLOGY'
        parse_ontology(parser, params)
      when 'COMMAND', 'TELEMETRY'
        parse_packet(parser, keyword, params)
      when 'APPEND_ITEM', 'APPEND_ARRAY_ITEM', 'APPEND_PARAMETER'
        raise parser.error("No current packet for #{keyword}") unless @packet

        parse_item(parser, params)
      when 'OPTIONAL'
        parser.verify_num_parameters(0, 0, 'OPTIONAL')
        raise parser.error('No current packet or item for OPTIONAL') unless @packet

        @optional[@item || @packet] = true
      when 'STATE', 'UNITS', 'FORMAT_STRING', 'RANGE', 'REQUIRED', 'SEMANTIC'
        raise parser.error("No current item for #{keyword}") unless @item

        parse_item_modifier(parser, keyword, params)
      else
        raise parser.error("Unknown keyword '#{keyword}'")
      end
    end

    def parse_ontology(parser, params)
      usage = 'ONTOLOGY <Name> <Version> <Description (Optional)>'
      raise parser.error("ONTOLOGY is already defined", usage) if @started

      @started = true
      parser.verify_num_parameters(2, 3, usage)
      raise parser.error("Expected ONTOLOGY #{@name} but found #{params[0]}", usage) unless params[0].upcase == @name
      raise parser.error("Invalid version #{params[1]}. Must be <Major>.<Minor> or <Major>.<Minor>.<Patch>", usage) unless params[1].match?(VERSION_REGEX)

      @version = params[1]
      @description = params[2].to_s
    end

    def parse_packet(parser, keyword, params)
      packet_parser = PacketParser.new(parser)
      packet_parser.verify_parameters
      raise parser.error("#{keyword} must use the ontology name #{@name}, not #{params[0]}") unless params[0].upcase == @name

      finish_packet(parser)
      @packet = packet_parser.create_packet(@name)
      @cmd_or_tlm = keyword == 'COMMAND' ? PacketConfig::COMMAND : PacketConfig::TELEMETRY
      packets = keyword == 'COMMAND' ? @commands : @telemetry
      raise parser.error("#{keyword} #{@name} #{@packet.packet_name} is already defined") if packets[@packet.packet_name]

      packets[@packet.packet_name] = @packet
      @item = nil
    end

    def parse_item(parser, params)
      # PacketItemParser only warns when an item is redefined
      if @packet.items[params[0].to_s.upcase]
        raise parser.error("#{@packet.packet_name} #{params[0].upcase} is already defined")
      end

      numeric_parameter = (@cmd_or_tlm == PacketConfig::COMMAND and NUMERIC_TYPES.include?(params[2].to_s.upcase.to_sym))
      # PacketItemParser can't build a range with only one end
      raise parameter_range_error(parser, params) if numeric_parameter and params.length > 4 and params[3..4].one?('nil')

      @item = PacketItemParser.parse(parser, nil, @packet, @cmd_or_tlm, [])
      if @item.data_type == :DERIVED
        raise parser.error("#{@item.name} can't be DERIVED. Use the type of its value.")
      end

      check_parameter_range(parser, params) if numeric_parameter and @item.range
    end

    # Targets have to meet the range, so unlike a native parameter it has to make sense
    def check_parameter_range(parser, params)
      range = @item.range
      unless range.first.is_a?(Numeric) and range.last.is_a?(Numeric) and range.first < range.last
        raise parameter_range_error(parser, params)
      end
      if @item.default.is_a?(Numeric) and !range.cover?(@item.default)
        raise parser.error("#{@item.name} default #{params[5]} must be from #{params[3]} to #{params[4]}")
      end
    end

    def parameter_range_error(parser, params)
      parser.error("Invalid range #{params[3]} #{params[4]} for #{params[0].upcase}. Use a minimum less than the maximum, or nil for both.")
    end

    def parse_item_modifier(parser, keyword, params)
      case keyword
      when 'STATE'
        # Colors and HAZARDOUS belong to the target's own items
        parser.verify_num_parameters(2, 2, 'STATE <State Name> <State Value>')
        raise parser.error("STATE #{params[0].upcase} is already defined") if @item.states&.key?(params[0].upcase)

        StateParser.parse(parser, @packet, @cmd_or_tlm, @item, [])
      when 'UNITS'
        parser.verify_num_parameters(2, 2, 'UNITS <Full Units Name> <Abbreviated Units Name>')
        @item.units_full = params[0]
        @item.units = params[1]
      when 'FORMAT_STRING'
        FormatStringParser.parse(parser, @item)
      when 'RANGE'
        @item.range = parse_range(parser, params)
      when 'REQUIRED'
        parser.verify_num_parameters(0, 0, 'REQUIRED')
        raise parser.error('REQUIRED only applies to command parameters') unless @cmd_or_tlm == PacketConfig::COMMAND

        @item.required = true
      else # SEMANTIC
        parser.verify_num_parameters(1, 1, 'SEMANTIC <Text>')
        @semantics[@item] = params[0]
      end
    end

    def parse_range(parser, params)
      usage = 'RANGE <Minimum Value> <Maximum Value>'
      parser.verify_num_parameters(2, 2, usage)
      raise parser.error('RANGE only applies to telemetry items. Use the minimum and maximum of the parameter.', usage) if @cmd_or_tlm == PacketConfig::COMMAND
      unless NUMERIC_TYPES.include?(@item.data_type)
        raise parser.error("RANGE only applies to INT, UINT, and FLOAT items, not #{@item.data_type}", usage)
      end

      minimum, maximum = params.map { |param| ConfigParser.handle_defined_constants(param.convert_to_value, @item.data_type, @item.bit_size) }
      unless minimum.is_a?(Numeric) and maximum.is_a?(Numeric) and minimum < maximum
        raise parser.error("Invalid RANGE #{params.join(' ')}. The minimum must be a number less than the maximum.", usage)
      end

      minimum..maximum
    end

    def finish_packet(parser)
      return unless @packet

      if @cmd_or_tlm == PacketConfig::COMMAND
        # Targets which leave out an optional parameter accept its default, so it needs one
        item = @packet.sorted_items.find { |parameter| parameter.required and @optional.key?(parameter) }
        raise parser.error("#{@packet.packet_name} #{item.name} can't be both REQUIRED and OPTIONAL") if item

        begin
          PacketParser.check_item_data_types(@packet)
        rescue ArgumentError => e
          raise parser.error(e.message)
        end
      elsif @packet.sorted_items.empty?
        raise parser.error("TELEMETRY #{@name} #{@packet.packet_name} must define at least one item")
      end
    end

    def packet_hash(packet, item_keys)
      {
        'packet_name' => packet.packet_name,
        'description' => packet.description,
        'endianness' => packet.default_endianness.to_s,
        'optional' => @optional.key?(packet),
        'items' => packet.sorted_items.map { |item| item_hash(item, item_keys) },
      }
    end

    def item_hash(item, item_keys)
      hash = item.as_json.slice(*item_keys)
      # PacketItem#as_json leaves out a default of false
      hash['default'] = false if item.default == false
      hash['optional'] = @optional.key?(item)
      hash['semantic'] = @semantics[item] if @semantics[item]
      hash
    end
  end
end
