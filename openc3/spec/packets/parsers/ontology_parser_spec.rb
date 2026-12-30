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

require 'spec_helper'
require 'openc3/packets/parsers/ontology_parser'
require 'tempfile'

module OpenC3
  describe OntologyParser do
    PACKET = "TELEMETRY PAD STATE BIG_ENDIAN \"State\"\n"
    HEADER = "ONTOLOGY PAD 1.0 \"Pad\"\n#{PACKET}"
    COMMAND_HEADER = "ONTOLOGY PAD 1.0\nCOMMAND PAD MOVE BIG_ENDIAN\n"

    def parse(text, name = 'PAD')
      Tempfile.create('1.0.txt') do |tf|
        tf.write(text)
        tf.close
        OntologyParser.parse_file(tf.path, name)
      end
    end

    def items(definition, packet_name = 'STATE')
      definition['telemetry'][packet_name]['items'].to_h { |item| [item['name'], item] }
    end

    it "parses the version, description, packets, and items" do
      definition = parse(<<~DEFINITION)
        # Comments and blank lines are ignored

        ONTOLOGY pad 1.2.3 "Test pad"
        TELEMETRY PAD STATE LITTLE_ENDIAN "Current state"
          APPEND_ITEM X 32 FLOAT "Stick X"
            RANGE -1.0 1.0
            UNITS Percent %
            FORMAT_STRING "%0.2f"
            SEMANTIC "Right is positive"
          APPEND_ITEM BUTTON 8 UINT "Button"
            STATE RELEASED 0
            STATE PRESSED 1
          APPEND_ARRAY_ITEM CELLS 16 UINT 64 "Cells"
        TELEMETRY PAD INFO BIG_ENDIAN
          APPEND_ITEM SERIAL 0 STRING
      DEFINITION
      expect(definition['version']).to eql '1.2.3'
      expect(definition['description']).to eql 'Test pad'
      expect(definition['telemetry'].keys).to eql %w(STATE INFO)
      expect(definition['telemetry']['STATE']).to include('packet_name' => 'STATE', 'description' => 'Current state', 'endianness' => 'LITTLE_ENDIAN', 'optional' => false)
      stick = {
        'name' => 'X', 'description' => 'Stick X', 'data_type' => 'FLOAT', 'bit_size' => 32,
        'minimum' => -1.0, 'maximum' => 1.0, 'units' => '%', 'units_full' => 'Percent', 'format_string' => '%0.2f',
        'optional' => false, 'semantic' => 'Right is positive'
      }
      expect(items(definition)['X']).to eql stick
      expect(items(definition)['BUTTON']['states']).to eql({ 'RELEASED' => { 'value' => 0 }, 'PRESSED' => { 'value' => 1 } })
      expect(items(definition)['CELLS']).to include('bit_size' => 16, 'array_size' => 64)
      expect(items(definition, 'INFO').keys).to eql ['SERIAL']
    end

    it "applies OPTIONAL to a packet before its first item and to an item after it" do
      definition = parse(<<~DEFINITION)
        ONTOLOGY PAD 1.0
        TELEMETRY PAD STATE BIG_ENDIAN
          APPEND_ITEM X 8 UINT
          APPEND_ITEM Y 8 UINT
            OPTIONAL
        TELEMETRY PAD INFO BIG_ENDIAN
          OPTIONAL
          APPEND_ITEM SERIAL 8 UINT
      DEFINITION
      expect(definition['telemetry']['STATE']['optional']).to be false
      expect(items(definition)['X']['optional']).to be false
      expect(items(definition)['Y']['optional']).to be true
      expect(definition['telemetry']['INFO']['optional']).to be true
      expect(items(definition, 'INFO')['SERIAL']['optional']).to be false
    end

    it "parses commands and their parameters" do
      definition = parse(<<~DEFINITION)
        ONTOLOGY PAD 1.0
        COMMAND PAD STOP LITTLE_ENDIAN "Stop"
        COMMAND PAD MOVE BIG_ENDIAN "Move"
          OPTIONAL
          APPEND_PARAMETER SPEED 32 FLOAT -1 1 0 "Speed"
            UNITS Percent %
            SEMANTIC "Forward is positive"
            OPTIONAL
          APPEND_PARAMETER VOLTAGE 32 FLOAT nil nil nil
            REQUIRED
          APPEND_PARAMETER MODE 8 UINT 0 1 1
            STATE SLOW 0
            STATE FAST 1
          APPEND_PARAMETER LABEL 0 STRING "A"
        TELEMETRY PAD MOVE BIG_ENDIAN
          APPEND_ITEM X 8 UINT
      DEFINITION
      expect(definition['commands'].keys).to eql %w(STOP MOVE)
      expect(definition['telemetry'].keys).to eql %w(MOVE)
      stop = { 'packet_name' => 'STOP', 'description' => 'Stop', 'endianness' => 'LITTLE_ENDIAN', 'optional' => false, 'items' => [] }
      expect(definition['commands']['STOP']).to eql stop
      expect(definition['commands']['MOVE']['optional']).to be true
      parameters = definition['commands']['MOVE']['items'].to_h { |item| [item['name'], item] }
      speed = {
        'name' => 'SPEED', 'description' => 'Speed', 'data_type' => 'FLOAT', 'bit_size' => 32, 'minimum' => -1.0, 'maximum' => 1.0,
        'units' => '%', 'units_full' => 'Percent', 'default' => 0.0, 'required' => false, 'optional' => true, 'semantic' => 'Forward is positive'
      }
      expect(parameters['SPEED']).to eql speed
      expect(parameters['VOLTAGE']).to include('required' => true)
      expect(parameters['VOLTAGE'].keys).to_not include('minimum', 'maximum', 'default')
      expect(parameters['MODE']).to include('default' => 1, 'states' => { 'SLOW' => { 'value' => 0 }, 'FAST' => { 'value' => 1 } })
      expect(parameters['LABEL']).to include('default' => 'A')
    end

    {
      "an empty file" => ["# Nothing here\n", /must start with ONTOLOGY/],
      "a keyword before ONTOLOGY" => [PACKET, /ONTOLOGY must be the first keyword, not TELEMETRY/],
      "a name which doesn't match" => ["ONTOLOGY OTHER 1.0\n", /Expected ONTOLOGY PAD but found OTHER/],
      "a second ONTOLOGY" => ["ONTOLOGY PAD 1.0\nONTOLOGY PAD 1.1\n", /ONTOLOGY is already defined/],
      "a missing version" => ["ONTOLOGY PAD\n", /Not enough parameters/],
      "a version which isn't semantic" => ["ONTOLOGY PAD 1\n", /Invalid version 1/],
      "no packets" => ["ONTOLOGY PAD 1.0\n", /must define at least one COMMAND or TELEMETRY packet/],
      "a packet for another name" => ["ONTOLOGY PAD 1.0\nTELEMETRY INST STATE BIG_ENDIAN\n", /must use the ontology name PAD, not INST/],
      "a packet without items" => [HEADER, /STATE must define at least one item/],
      "an earlier packet without items" => ["#{HEADER}TELEMETRY PAD INFO BIG_ENDIAN\nAPPEND_ITEM X 8 UINT\n", /STATE must define at least one item/],
      "a duplicate packet" => ["#{HEADER}APPEND_ITEM X 8 UINT\n#{PACKET}", /STATE is already defined/],
      "a duplicate item" => ["#{HEADER}APPEND_ITEM X 8 UINT\nAPPEND_ITEM x 8 UINT\n", /STATE X is already defined/],
      "a duplicate state" => ["#{HEADER}APPEND_ITEM X 8 UINT\nSTATE ON 1\nSTATE ON 2\n", /STATE ON is already defined/],
      "a state color" => ["#{HEADER}APPEND_ITEM X 8 UINT\nSTATE ON 1 RED\n", /Too many parameters/],
      "a DERIVED item" => ["#{HEADER}APPEND_ITEM X 0 DERIVED\n", /can't be DERIVED/],
      "a RANGE on a string" => ["#{HEADER}APPEND_ITEM X 0 STRING\nRANGE 0 1\n", /RANGE only applies to INT, UINT, and FLOAT items/],
      "a reversed RANGE" => ["#{HEADER}APPEND_ITEM X 8 UINT\nRANGE 10 1\n", /Invalid RANGE 10 1/],
      "a RANGE which isn't numeric" => ["#{HEADER}APPEND_ITEM X 8 UINT\nRANGE LOW HIGH\n", /Invalid RANGE LOW HIGH/],
      "an item without a packet" => ["ONTOLOGY PAD 1.0\nAPPEND_ITEM X 8 UINT\n", /No current packet for APPEND_ITEM/],
      "a modifier without an item" => ["#{HEADER}SEMANTIC \"Up\"\n", /No current item for SEMANTIC/],
      "OPTIONAL without a packet" => ["ONTOLOGY PAD 1.0\nOPTIONAL\n", /No current packet or item for OPTIONAL/],
      "limits" => ["#{HEADER}APPEND_ITEM X 8 UINT\nLIMITS DEFAULT 1 ENABLED 1 2 3 4\n", /Unknown keyword 'LIMITS'/],
      "a command for another name" => ["ONTOLOGY PAD 1.0\nCOMMAND INST MOVE BIG_ENDIAN\n", /COMMAND must use the ontology name PAD, not INST/],
      "a duplicate command" => ["#{COMMAND_HEADER}COMMAND PAD MOVE BIG_ENDIAN\n", /COMMAND PAD MOVE is already defined/],
      "an item in a command" => ["#{COMMAND_HEADER}APPEND_ITEM X 8 UINT\n", /only valid with TELEMETRY/],
      "a parameter in telemetry" => ["#{HEADER}APPEND_PARAMETER X 8 UINT 0 1 0\n", /only valid with COMMAND/],
      "a parameter with only a minimum" => ["#{COMMAND_HEADER}APPEND_PARAMETER X 8 UINT 0 nil 0\n", /Invalid range 0 nil for X/],
      "a parameter with only a maximum" => ["#{COMMAND_HEADER}APPEND_PARAMETER X 8 UINT nil 5 0\n", /Invalid range nil 5 for X/],
      "a parameter with a reversed range" => ["#{COMMAND_HEADER}APPEND_PARAMETER X 8 UINT 5 0 1\n", /Invalid range 5 0 for X/],
      "a default outside the range" => ["#{COMMAND_HEADER}APPEND_PARAMETER X 8 UINT 0 5 9\n", /X default 9 must be from 0 to 5/],
      "a default of the wrong type" => ["#{COMMAND_HEADER}APPEND_PARAMETER X 8 UINT 0 5 HI\n", /X: default must be a Integer/],
      "no default without REQUIRED" => ["#{COMMAND_HEADER}APPEND_PARAMETER X 8 UINT 0 5 nil\n", /only allowed for REQUIRED/],
      "a parameter which is REQUIRED and OPTIONAL" => ["#{COMMAND_HEADER}APPEND_PARAMETER X 8 UINT 0 5 nil\nREQUIRED\nOPTIONAL\n", /MOVE X can't be both REQUIRED and OPTIONAL/],
      "REQUIRED on an item" => ["#{HEADER}APPEND_ITEM X 8 UINT\nREQUIRED\n", /REQUIRED only applies to command parameters/],
      "RANGE on a parameter" => ["#{COMMAND_HEADER}APPEND_PARAMETER X 8 UINT 0 5 0\nRANGE 0 1\n", /RANGE only applies to telemetry items/],
      "a hazardous state" => ["#{COMMAND_HEADER}APPEND_PARAMETER X 8 UINT 0 1 0\nSTATE ON 1 HAZARDOUS\n", /Too many parameters/],
      "a hazardous command" => ["#{COMMAND_HEADER}HAZARDOUS\n", /Unknown keyword 'HAZARDOUS'/],
      "ERB" => ["ONTOLOGY PAD 1.0\n<%= 'TELEMETRY PAD STATE BIG_ENDIAN' %>\n", /Unknown keyword '<%='/],
    }.each do |description, (text, message)|
      it "rejects #{description}" do
        expect { parse(text) }.to raise_error(ConfigParser::Error, message)
      end
    end

    it "keeps a default of false" do
      definition = parse("#{COMMAND_HEADER}APPEND_PARAMETER X 8 BOOL false\nAPPEND_PARAMETER Y 8 BOOL true\n")
      expect(definition['commands'].values[0]['items'].map { |item| item['default'] }).to eql [false, true]
    end

    it "keeps the next packet's items separate after a modifier" do
      expect { parse("#{HEADER}APPEND_ITEM X 8 UINT\nTELEMETRY PAD INFO BIG_ENDIAN\nRANGE 0 1\n") }.to raise_error(ConfigParser::Error, /No current item for RANGE/)
    end

    describe "standard ontologies" do
      ONTOLOGIES_PATH = File.expand_path('../../../../openc3-cosmos-init/plugins/packages/openc3-cosmos-ontologies', __dir__).freeze

      names = Dir[File.join(ONTOLOGIES_PATH, 'ontologies', '*')].map { |dir| File.basename(dir) }

      def newest(name)
        filename = Dir[File.join(ONTOLOGIES_PATH, 'ontologies', name, '*.txt')].max_by { |file| Gem::Version.new(File.basename(file, '.txt')) }
        OntologyParser.parse_file(filename, name)
      end

      Dir[File.join(ONTOLOGIES_PATH, 'ontologies', '*', '*.txt')].each do |filename|
        name = File.basename(File.dirname(filename))
        version = File.basename(filename, '.txt')
        it "defines #{name} #{version}" do
          definition = OntologyParser.parse_file(filename, name)
          expect(definition['version']).to eql version
          expect(definition['description']).to_not be_empty
          packets = definition['commands'].values + definition['telemetry'].values
          expect(packets.flat_map { |packet| [packet, *packet['items']] }).to all(include('description' => a_string_matching(/\S/)))
        end
      end

      # A robot which can't be told to stop must not count as a MOBILE_BASE
      it "requires STOP from every MOBILE_BASE" do
        definition = newest('MOBILE_BASE')
        expect(definition['commands']['STOP']).to include('optional' => false, 'items' => [])
        expect(definition['commands']['VELOCITY']['items']).to all(include('minimum' => -1.0, 'maximum' => 1.0, 'default' => 0.0))
      end

      it "are all listed in plugin.txt" do
        expect(names).to include('BATTERY', 'GAMEPAD')
        lines = File.readlines(File.join(ONTOLOGIES_PATH, 'plugin.txt'), chomp: true)
        expect(lines.grep(/^ONTOLOGY /)).to match_array(names.map { |name| "ONTOLOGY #{name}" })
        expect(lines.grep(/^PANEL /)).to match_array(names.map { |name| "PANEL #{name}" })
      end

      it "requires a level from every BATTERY" do
        definition = newest('BATTERY')
        required = definition['telemetry']['STATUS']['items'].reject { |item| item['optional'] }
        expect(required.map { |item| item['name'] }).to eql ['LEVEL']
        expect(required[0]).to include('minimum' => 0.0, 'maximum' => 100.0)
      end

      it "lets a SWITCH report that its state is unknown" do
        definition = newest('SWITCH')
        states = { 'OFF' => { 'value' => 0 }, 'ON' => { 'value' => 1 }, 'UNKNOWN' => { 'value' => 2 } }
        expect(items(definition, 'STATUS')['STATE']['states']).to eql states
      end

      # Adding to this list breaks existing targets so it needs a new major version
      it "only requires the GAMEPAD controls every controller has" do
        definition = newest('GAMEPAD')
        required = definition['telemetry']['STATE']['items'].reject { |item| item['optional'] }
        names = %w(
          LEFT_X LEFT_Y RIGHT_X RIGHT_Y LEFT_TRIGGER RIGHT_TRIGGER BUTTON_TOP BUTTON_LEFT BUTTON_BOTTOM BUTTON_RIGHT
          BUTTON_LEFT_SHOULDER BUTTON_RIGHT_SHOULDER BUTTON_LEFT_TRIGGER BUTTON_RIGHT_TRIGGER BUTTON_START BUTTON_SELECT
          DPAD_UP DPAD_DOWN DPAD_LEFT DPAD_RIGHT
        )
        expect(required.map { |item| item['name'] }).to match_array(names)
      end

      it "normalizes GAMEPAD sticks and triggers and gives buttons the same states" do
        definition = newest('GAMEPAD')
        items = items(definition)
        %w(LEFT_X LEFT_Y RIGHT_X RIGHT_Y).each { |name| expect(items[name]).to include('minimum' => -1.0, 'maximum' => 1.0) }
        %w(LEFT_TRIGGER RIGHT_TRIGGER).each { |name| expect(items[name]).to include('minimum' => 0.0, 'maximum' => 1.0) }
        buttons = items.values_at(*items.keys.grep(/\A(BUTTON|DPAD)_/))
        expect(buttons.length).to eql 27
        expect(buttons.map { |button| button['states'] }.uniq).to eql [{ 'RELEASED' => { 'value' => 0 }, 'PRESSED' => { 'value' => 1 } }]
      end
    end
  end
end
