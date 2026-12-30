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

    it "parses the name and label of each instance" do
      implementations = parse(<<~TEXT)
        IMPLEMENTS SUPPLY 1
          MAP_TLM STATUS NATIVE
        IMPLEMENTS SUPPLY 1 AS ch1 "Channel 1"
          MAP_TLM STATUS NATIVE
            MAP_ITEM X Y
        IMPLEMENTS SUPPLY 1 as MAIN_BUS2
        IMPLEMENTS SUPPLY 1 AS A 'The "A" bus'
        IMPLEMENTS SUPPLY 1 AS B ""
        IMPLEMENTS SWITCH 1 AS CH1
      TEXT
      expect(implementations.map { |implementation| [implementation.ontology_name, implementation.instance, implementation.label] }).to eql [
        ['SUPPLY', nil, nil], ['SUPPLY', 'CH1', 'Channel 1'], ['SUPPLY', 'MAIN_BUS2', nil], ['SUPPLY', 'A', "The 'A' bus"], ['SUPPLY', 'B', nil], ['SWITCH', 'CH1', nil]
      ]
      expect(implementations.first(2).map { |implementation| implementation.target_packet_name('STATUS') }).to eql ['SUPPLY_STATUS', 'SUPPLY_CH1_STATUS']
      # Line numbers don't tell them apart when ERB repeats the lines
      expect(implementations[0].packet_maps[0].location).to end_with(':2')
      expect(implementations[1].location).to end_with(':3 (SUPPLY CH1)')
      expect(implementations[1].packet_maps[0].item_maps[0].location).to end_with(':5 (SUPPLY CH1)')
    end

    it "parses commands, their parameters and values" do
      implementations = parse(<<~TEXT)
        IMPLEMENTS LIGHT 1
          MAP_CMD on power
            SET_PARAM state ON
            SET_PARAM NAME ''
          MAP_CMD SET_BRIGHTNESS LEVEL
            MAP_PARAM brightness level
              POLY_WRITE_CONVERSION 0 2.55
              RANGE 0 50.5
            MAP_PARAM BRIGHTNESS COPY
              RANGE -16 1e3
              SEG_POLY_WRITE_CONVERSION 0 1
              SEG_POLY_WRITE_CONVERSION 1 0
          MAP_TLM STATE NATIVE
            MAP_ITEM X Y
      TEXT
      on, set_brightness = implementations[0].command_maps
      expect([on.command_name, on.native_name, on.location[/:\d+$/]]).to eql ['ON', 'POWER', ':2']
      expect(on.set_params.map { |param| [param.native_name, param.value] }).to eql [['STATE', 'ON'], ['NAME', '']]
      expect(on.param_maps).to be_empty
      expect(set_brightness.param_maps.map { |param| [param.param_name, param.native_name, param.range] }).to eql(
        [['BRIGHTNESS', 'LEVEL', [0, 50.5]], ['BRIGHTNESS', 'COPY', [-16, 1000.0]]]
      )
      expect(set_brightness.param_maps[0].conversions).to eql [['POLY_WRITE_CONVERSION', ['0', '2.55']]]
      expect(set_brightness.param_maps[1].conversions.length).to eql 2
      expect(implementations[0].packet_maps[0].item_maps.length).to eql 1
    end

    {
      "MAP_CMD ON POWER" => /MAP_CMD must be under IMPLEMENTS/,
      "IMPLEMENTS LIGHT 1\nMAP_CMD ON" => /Not enough parameters/,
      "IMPLEMENTS LIGHT 1\nMAP_CMD ON A\nMAP_CMD ON B" => /ON is already mapped/,
      "IMPLEMENTS LIGHT 1\nMAP_PARAM X Y" => /MAP_PARAM must be under MAP_CMD/,
      "IMPLEMENTS LIGHT 1\nMAP_TLM A B\nMAP_PARAM X Y" => /MAP_PARAM must be under MAP_CMD/,
      "IMPLEMENTS LIGHT 1\nMAP_CMD ON A\nMAP_ITEM X Y" => /MAP_ITEM must be under MAP_TLM/,
      "IMPLEMENTS LIGHT 1\nMAP_CMD ON A\nMAP_PARAM X Y\nSET_PARAM Y 1" => /Y already has a value/,
      "IMPLEMENTS LIGHT 1\nMAP_CMD ON A\nSET_PARAM Y 1\nMAP_PARAM X Y" => /Y already has a value/,
      "IMPLEMENTS LIGHT 1\nMAP_CMD ON A\nSET_PARAM Y" => /Not enough parameters/,
      "IMPLEMENTS LIGHT 1\nMAP_CMD ON A\nSET_PARAM Y 1\nRANGE 0 1" => /RANGE must be under MAP_PARAM/,
      "IMPLEMENTS LIGHT 1\nMAP_CMD ON A\nMAP_PARAM X Y\nRANGE 0 1\nRANGE 0 1" => /X already has a RANGE/,
      "IMPLEMENTS LIGHT 1\nMAP_CMD ON A\nMAP_PARAM X Y\nRANGE 1 1" => /Invalid RANGE 1 1/,
      "IMPLEMENTS LIGHT 1\nMAP_CMD ON A\nMAP_PARAM X Y\nRANGE MIN MAX" => /Invalid RANGE MIN MAX/,
      "IMPLEMENTS LIGHT 1\nMAP_CMD ON A\nMAP_PARAM X Y\nREAD_CONVERSION c.rb" => /READ_CONVERSION must be under MAP_ITEM/,
      "IMPLEMENTS LIGHT 1\nMAP_CMD ON A\nSET_PARAM X 1\nPOLY_WRITE_CONVERSION 0 1" => /POLY_WRITE_CONVERSION must be under MAP_PARAM/,
      "IMPLEMENTS LIGHT 1\nMAP_TLM A B\nMAP_ITEM X Y\nWRITE_CONVERSION c.rb" => /WRITE_CONVERSION must be under MAP_PARAM/,
      "IMPLEMENTS PAD" => /Not enough parameters/,
      "IMPLEMENTS PAD latest" => /Invalid version latest/,
      "IMPLEMENTS PAD 1.2.3.4" => /Invalid version/,
      "IMPLEMENTS PAD 1\nIMPLEMENTS pad 1" => /PAD is already implemented by this target. Use AS <Instance Name>/,
      "IMPLEMENTS PAD 1\nIMPLEMENTS PAD 2" => /PAD already has an IMPLEMENTS line. One line covers every version the target meets/,
      "IMPLEMENTS PAD 1 AS CH1\nIMPLEMENTS PAD 2 AS CH1" => /PAD CH1 already has an IMPLEMENTS line/,
      "IMPLEMENTS PAD 1 CH1" => /Unexpected CH1. Use AS <Instance Name>/,
      "IMPLEMENTS PAD 1 AS" => /AS must be followed by the name of the instance/,
      "IMPLEMENTS PAD 1 AS 1" => /Invalid instance name 1. Must start with a letter/,
      "IMPLEMENTS PAD 1 AS 'Channel 1'" => /Invalid instance name Channel 1/,
      "IMPLEMENTS PAD 1 AS A__B" => /Invalid instance name A__B/,
      "IMPLEMENTS PAD 1 AS A_" => /Invalid instance name A_/,
      "IMPLEMENTS PAD 1 AS CH1 Channel 1" => /Too many parameters/,
      "IMPLEMENTS PAD 1 AS CH1\nIMPLEMENTS PAD 1 AS ch1 Other" => /PAD already has an instance named CH1/,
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
