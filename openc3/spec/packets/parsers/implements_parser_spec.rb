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
require 'spec_helper'
require 'openc3/config/config_parser'
require 'openc3/packets/parsers/implements_parser'
require 'tempfile'

module OpenC3
  describe ImplementsParser do
    def parse(text)
      implements_parser = ImplementsParser.new
      Tempfile.create('target.txt') do |file|
        file.write(text)
        file.close
        parser = ConfigParser.new
        parser.parse_file(file.path) { |keyword, params| implements_parser.parse(parser, keyword, params) if keyword }
      end
      implements_parser.implementations
    end

    it "parses mappings and their conversions" do
      implementations = parse(<<~TEXT)
        IMPLEMENTS pad 1.2
          MAP_TLM state native
            MAP_ITEM x left_x
              POLY_READ_CONVERSION -1.0 0.5
            MAP_ITEM up direction
              SEG_POLY_READ_CONVERSION 0 1
              SEG_POLY_READ_CONVERSION 1 0
          MAP_TLM STATE OTHER
        IMPLEMENTS BATTERY 1
      TEXT
      expect(implementations.map { |implementation| [implementation.ontology_name, implementation.version] }).to eql [['PAD', '1.2'], ['BATTERY', '1']]
      packet_maps = implementations[0].packet_maps
      expect(packet_maps.map { |map| [map.packet_name, map.source_name] }).to eql [['STATE', 'NATIVE'], ['STATE', 'OTHER']]
      expect(packet_maps[0].item_maps.map { |map| [map.item_name, map.source_name] }).to eql [['X', 'LEFT_X'], ['UP', 'DIRECTION']]
      expect(packet_maps[0].item_maps[0].conversions).to eql [['POLY_READ_CONVERSION', ['-1.0', '0.5']]]
      expect(packet_maps[0].item_maps[1].conversions.length).to eql 2
      expect(packet_maps[0].item_maps[1].location).to end_with(':5')
    end

    {
      "IMPLEMENTS PAD" => /Not enough parameters/,
      "IMPLEMENTS PAD latest" => /Invalid version latest/,
      "IMPLEMENTS PAD 1.2.3.4" => /Invalid version/,
      "IMPLEMENTS PAD 1\nIMPLEMENTS pad 2" => /PAD is already implemented/,
      "MAP_TLM STATE NATIVE" => /MAP_TLM must be under IMPLEMENTS/,
      "IMPLEMENTS PAD 1\nMAP_ITEM X Y" => /MAP_ITEM must be under MAP_TLM/,
      "IMPLEMENTS PAD 1\nMAP_TLM A B\nIMPLEMENTS B 1\nMAP_ITEM X Y" => /MAP_ITEM must be under MAP_TLM/,
      "IMPLEMENTS PAD 1\nMAP_TLM A B\nMAP_TLM A B" => /A is already mapped from B/,
      "IMPLEMENTS PAD 1\nMAP_TLM A B\nMAP_ITEM X Y\nMAP_ITEM X Z" => /X is already mapped/,
      "IMPLEMENTS PAD 1\nMAP_TLM A B\nPOLY_READ_CONVERSION 0 1" => /POLY_READ_CONVERSION must be under MAP_ITEM/,
      "IMPLEMENTS PAD 1\nMAP_TLM A B\nMAP_ITEM X Y\nMAP_TLM A C\nREAD_CONVERSION c.rb" => /READ_CONVERSION must be under MAP_ITEM/,
      "IMPLEMENTS PAD 1\nMAP_TLM A B\nMAP_ITEM X Y\nREAD_CONVERSION" => /Not enough parameters/,
    }.each do |text, error|
      it "rejects #{text.tr("\n", '/')}" do
        expect { parse(text) }.to raise_error(ConfigParser::Error, error)
      end
    end
  end
end
