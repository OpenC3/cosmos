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
    CONVERSION_KEYWORDS = %w(READ_CONVERSION POLY_READ_CONVERSION SEG_POLY_READ_CONVERSION).freeze
    KEYWORDS = (%w(IMPLEMENTS MAP_TLM MAP_ITEM) + CONVERSION_KEYWORDS).freeze
    VERSION_REGEX = /\A\d+(\.\d+){0,2}\z/

    # location is where the line is, for errors found after parsing
    Implementation = Struct.new(:ontology_name, :version, :location, :packet_maps)
    PacketMap = Struct.new(:packet_name, :source_name, :location, :item_maps)
    # conversions is an array of [keyword, parameters]
    ItemMap = Struct.new(:item_name, :source_name, :location, :conversions)

    # @return [Array<Implementation>]
    attr_reader :implementations

    def initialize
      @implementations = []
      @packet_map = nil
      @item_map = nil
    end

    # @param parser [ConfigParser] Configuration parser
    # @param keyword [String] One of KEYWORDS
    # @param params [Array<String>] The keyword's parameters
    def parse(parser, keyword, params)
      case keyword
      when 'IMPLEMENTS'
        parse_implements(parser, params)
      when 'MAP_TLM'
        parse_map_tlm(parser, params)
      when 'MAP_ITEM'
        parse_map_item(parser, params)
      else # CONVERSION_KEYWORDS
        raise parser.error("#{keyword} must be under MAP_ITEM") unless @item_map

        parser.verify_num_parameters(1, nil, "#{keyword} <Conversion Parameters>")
        @item_map.conversions << [keyword, params.dup]
      end
    end

    private

    def parse_implements(parser, params)
      usage = 'IMPLEMENTS <Ontology Name> <Version>'
      parser.verify_num_parameters(2, 2, usage)
      name = params[0].upcase
      raise parser.error("Invalid version #{params[1]}. Must be a version such as 1 or 1.2", usage) unless params[1].match?(VERSION_REGEX)
      raise parser.error("#{name} is already implemented by this target", usage) if @implementations.any? { |implementation| implementation.ontology_name == name }

      @implementations << Implementation.new(name, params[1], location(parser), [])
      @packet_map = nil
      @item_map = nil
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

      @packet_map = PacketMap.new(packet_name, source_name, location(parser), [])
      packet_maps << @packet_map
      @item_map = nil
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

    # plugin.txt is parsed from a temporary file, so only target.txt has a useful name
    def location(parser)
      filename = File.basename(parser.filename.to_s)
      filename = 'plugin.txt' if filename.start_with?('plugin.txt')
      "#{filename}:#{parser.line_number}"
    end
  end
end
