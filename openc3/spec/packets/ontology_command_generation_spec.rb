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
require 'openc3'
require 'openc3/packets/commands'
require 'openc3/packets/ontology_generator'
require 'openc3/packets/parsers/implements_parser'
require 'openc3/packets/parsers/ontology_parser'
require 'tempfile'

module OpenC3
  describe OntologyCommandGeneration do
    lamp = <<~TEXT
      ONTOLOGY LAMP 1.0 "Lamp"
      COMMAND LAMP ON BIG_ENDIAN "Turn on"
      COMMAND LAMP DIM BIG_ENDIAN "Set the brightness"
        OPTIONAL
        APPEND_PARAMETER LEVEL 32 FLOAT 0.0 100.0 nil "Level"
          REQUIRED
        APPEND_PARAMETER FADE 8 UINT 0 10 0 "Fade time"
          OPTIONAL
      COMMAND LAMP TINT BIG_ENDIAN "Set the color temperature"
        OPTIONAL
        APPEND_PARAMETER KELVIN 32 FLOAT nil nil nil "Color temperature"
          REQUIRED
      COMMAND LAMP MODE BIG_ENDIAN "Set the mode"
        OPTIONAL
        APPEND_PARAMETER MODE 8 UINT 0 1 0 "Mode"
          STATE STEADY 0
          STATE BLINK 1
    TEXT
    native = <<~TEXT
      COMMAND TGT POWER BIG_ENDIAN "Power"
        APPEND_PARAMETER STATE 8 UINT 0 1 0
          STATE OFF 0
          STATE ON 1
        APPEND_PARAMETER ZONE 8 UINT 1 4 1
        APPEND_PARAMETER LABEL 64 STRING ""
        APPEND_ARRAY_PARAMETER LIST 8 UINT 32
      COMMAND TGT LEVEL BIG_ENDIAN "Level"
        APPEND_PARAMETER PERCENT 8 UINT 0 100 0
        APPEND_PARAMETER HALF 8 UINT 0 50 0
        APPEND_PARAMETER TEXT 64 STRING ""
        APPEND_PARAMETER STATE 8 UINT 0 100 0
          STATE LOW 0
          STATE HIGH 100
        APPEND_ARRAY_PARAMETER LIST 8 UINT 32
      COMMAND TGT WHITE BIG_ENDIAN "White"
        APPEND_PARAMETER KELVIN 16 UINT 2000 9000 4000
        APPEND_PARAMETER MIRED 16 UINT 100 500 250
      COMMAND TGT EFFECT BIG_ENDIAN "Effect"
        APPEND_PARAMETER EFFECT 8 UINT 0 5 0
          STATE NONE 0
          STATE PULSE 1
          STATE RAINBOW 5
        APPEND_PARAMETER OTHER 8 UINT 0 5 0
          STATE NONE 0
          STATE RAINBOW 5
      COMMAND TGT NEEDY BIG_ENDIAN "Needs a value"
        APPEND_PARAMETER KEY 8 UINT 0 255 nil
          REQUIRED
      COMMAND TGT SWITCH BIG_ENDIAN "Switch"
        ACCESSOR JsonAccessor
        TEMPLATE '{"flag": false}'
        APPEND_PARAMETER flag 8 BOOL FALSE
      COMMAND TGT BROKEN BIG_ENDIAN "Disabled"
        DISABLED
    TEXT
    good = <<~TEXT
      IMPLEMENTS LAMP 1
        MAP_CMD ON POWER
          SET_PARAM STATE ON
        MAP_CMD DIM LEVEL
          MAP_PARAM LEVEL PERCENT
        MAP_CMD TINT WHITE
          MAP_PARAM KELVIN KELVIN
        MAP_CMD MODE EFFECT
          MAP_PARAM MODE EFFECT
    TEXT

    def with_file(text)
      Tempfile.create('target.txt') do |file|
        file.write(text)
        file.close
        yield file.path
      end
    end

    def load_config(text)
      config = PacketConfig.new
      with_file(text) { |path| config.process_file(path, 'TGT') }
      config
    end

    define_method(:generate) do |implements, native_text: native, ontology: lamp, name: 'LAMP', definitions: nil|
      implements_parser = ImplementsParser.new
      with_file(implements) do |path|
        parser = ConfigParser.new
        parser.parse_file(path) { |keyword, params| implements_parser.parse(parser, keyword, params) if keyword }
      end
      versions = [*ontology].to_h do |text|
        definition = with_file(text) { |path| OntologyParser.parse_file(path, name) }
        [definition['version'], definition]
      end
      generator = OntologyGenerator.new('TGT', {}, commands: load_config(native_text).commands['TGT'])
      # Definitions are read back from Redis
      generator.generate(implements_parser.implementations, definitions || { name => JSON.parse(JSON.generate(versions), allow_nan: true) })
      generator
    end

    define_method(:commands) do |implements, native_text: native, **options|
      load_config(native_text + generate(implements, native_text: native_text, **options).config).commands['TGT']
    end

    it "writes the definitions which both languages are tested with" do
      examples = JSON.parse(File.read(File.join(__dir__, 'ontology_command_examples.json')))
      implements, native_text, ontology, generated = examples.values_at('implements', 'native', 'ontology', 'generated').map { |lines| "#{lines.join("\n")}\n" }
      generator = generate(implements, native_text: native_text, ontology: ontology, name: 'RIG')
      expect(generator.config).to eql "#{OntologyGenerator::HEADER}\n#{generated}"
    end

    it "lists the commands and the parameters the target supports" do
      expect(generate(good).instances).to eql [{
        'ontology' => 'LAMP', 'versions' => ['1.0'], 'instance' => nil, 'label' => nil,
        'commands' => {
          'ON' => { 'packet_name' => 'LAMP_ON', 'parameters' => {} },
          'DIM' => { 'packet_name' => 'LAMP_DIM', 'parameters' => { 'LEVEL' => { 'minimum' => 0.0, 'maximum' => 100.0 } } },
          'TINT' => { 'packet_name' => 'LAMP_TINT', 'parameters' => { 'KELVIN' => { 'minimum' => 2000, 'maximum' => 9000 } } },
          'MODE' => { 'packet_name' => 'LAMP_MODE', 'parameters' => { 'MODE' => { 'minimum' => 0, 'maximum' => 1 } } },
        },
        'telemetry' => {},
      }]
    end

    it "leaves out optional commands which aren't mapped" do
      generator = generate("IMPLEMENTS LAMP 1\n  MAP_CMD ON POWER\n")
      expect(generator.instances[0]['commands'].keys).to eql ['ON']
      expect(generator.config).not_to include('LAMP_DIM')
    end

    it "keeps the generated commands visible but never identifies data with them" do
      config = load_config(native + generate(good).config)
      command = config.commands['TGT']['LAMP_ON']
      expect(command.ontology_generated?).to be true
      expect(command.hidden).to be false
      expect(command.disabled).to be false
      expect(command.ontology).to eql(
        { 'name' => 'LAMP', 'version' => '1.0', 'packet' => 'ON', 'instance' => nil, 'label' => nil, 'native_command' => 'POWER' }
      )
      Dir.mktmpdir do |dir|
        config.to_config(dir)
        text = File.read(File.join(dir, 'TGT', 'cmd_tlm', 'tgt_cmd.txt'))
        expect(text).to include('COMMAND TGT POWER')
        expect(text).not_to include('LAMP_')
      end
    end

    it "doesn't change values with quotes or spaces" do
      { "''" => '', '"two w"' => 'two w', "'#1'" => '#1', %q('a "b"') => 'a "b"' }.each do |text, value|
        generator = generate(good.sub('SET_PARAM STATE ON', "SET_PARAM LABEL #{text}"))
        config = load_config(native + generator.config)
        commands = Commands.new(config)
        expect(commands.native_cmd(commands.build_cmd('TGT', 'LAMP_ON')).given_values).to eql({ 'LABEL' => value })
      end
    end

    describe "ranges" do
      def range(command)
        command.sorted_items[-1].range
      end

      it "uses the target's when the ontology has none" do
        expect(range(commands(good)['LAMP_TINT'])).to eql(2000..9000)
      end

      it "uses the numbers the ontology's type can have when the target has none" do
        native_text = native.sub('KELVIN 16 UINT 2000 9000 4000', 'KELVIN 64 FLOAT MIN MAX 0.0')
        expect(range(commands(good, native_text: native_text)['LAMP_TINT'])).to eql(-3.402823e38..3.402823e38)
        ontology = lamp_with('KELVIN 32 FLOAT', 'KELVIN 8 UINT')
        native_text = native.sub('KELVIN 16 UINT 2000 9000 4000', 'KELVIN 32 FLOAT 0.5 1000.5 1.0')
        expect(range(commands(good, native_text: native_text, ontology: ontology)['LAMP_TINT'])).to eql(1..255)
      end

      define_method(:lamp_with) { |old, new| lamp.sub(old, new) }

      it "can be narrowed with RANGE" do
        implements = good.sub('MAP_PARAM KELVIN KELVIN', "MAP_PARAM KELVIN KELVIN\n      RANGE 2700 6500.5")
        expect(range(commands(implements)['LAMP_TINT'])).to eql(2700..6500.5)
        expect { generate(implements.sub('6500.5', '9001')) }.to raise_error(/KELVIN must accept KELVIN 2700 to 9001, but it only accepts 2000 to 9000/)
      end

      it "needs RANGE when there is a conversion" do
        implements = good.sub('KELVIN KELVIN', "KELVIN MIRED\n      POLY_WRITE_CONVERSION 600 -0.05")
        expect { generate(implements) }.to raise_error(/:7: KELVIN needs a RANGE because it has a conversion/)
        expect(range(commands("#{implements.sub('-0.05', "-0.05\n      RANGE 2000 9000")}")['LAMP_TINT'])).to eql(2000..9000)
        expect { generate(implements.sub('-0.05', "-0.05\n      RANGE 1000 9000")) }.to raise_error(
          /MIRED must accept KELVIN 1000 to 9000, which converts to 150 to 550, but it only accepts 100 to 500/
        )
      end

      it "is what every mapping of the parameter accepts" do
        implements = good.sub('KELVIN KELVIN', "KELVIN KELVIN\n    MAP_PARAM KELVIN OTHER")
        native_text = native.sub('MIRED 16 UINT 100 500 250', 'OTHER 16 UINT 3000 10000 3000')
        expect(range(commands(implements, native_text: native_text)['LAMP_TINT'])).to eql(3000..9000)
        expect { generate(implements, native_text: native_text.sub('3000 10000', '9500 10000')) }.to raise_error(/No value of KELVIN works for all of KELVIN, OTHER/)
      end

      it "only accepts the default of a parameter which isn't mapped" do
        expect(range(commands(good)['LAMP_DIM'])).to eql(0..0)
      end

      it "must include the ontology's default" do
        expect { generate(good, ontology: lamp_with('KELVIN 32 FLOAT nil nil nil', 'KELVIN 32 FLOAT nil nil 1000.0')) }.to raise_error(
          /KELVIN can only be 2000 to 9000, but every target must accept its default of 1000\.0/
        )
      end

      it "checks both ends of a conversion" do
        implements = good.sub('LEVEL PERCENT', "LEVEL HALF\n      POLY_WRITE_CONVERSION 0 0.5")
        expect { generate(implements) }.not_to raise_error
        expect { generate(implements.sub('0 0.5', '10 0.5')) }.to raise_error(/which converts to 10 to 60, but it only accepts 0 to 50/)
        expect { generate(implements.sub('0 0.5', '-10 0.5')) }.to raise_error(/which converts to -10 to 40/)
      end

      it "checks the ends of each segment" do
        implements = good.sub('LEVEL PERCENT', "LEVEL HALF\n      SEG_POLY_WRITE_CONVERSION 0 0 1\n      SEG_POLY_WRITE_CONVERSION 50 0 0.5")
        expect { generate(implements) }.not_to raise_error
        expect { generate(implements.sub('CONVERSION 50 0', 'CONVERSION 60 0')) }.to raise_error(/which converts to 0 to 60/)
      end

      it "can't check a conversion class" do
        expect { generate(good.sub('LEVEL PERCENT', "LEVEL HALF\n      WRITE_CONVERSION my_conversion.py")) }.not_to raise_error
        expect { generate(good.sub('LEVEL PERCENT', "LEVEL TEXT\n      WRITE_CONVERSION my_conversion.py")) }.not_to raise_error
      end
    end

    describe "flags" do
      it "copies the ones of the native command" do
        native_text = native.sub("\"Power\"\n", "\"Power\"\n  HAZARDOUS \"Bright 'light'\"\n  RESTRICTED\n  DISABLE_MESSAGES\n")
        command = commands(good, native_text: native_text)['LAMP_ON']
        expect(command.hazardous).to be true
        expect(command.hazardous_description).to eql "Bright 'light'"
        expect(command.restricted).to be true
        expect(command.messages_disabled).to be true
        others = commands(good, native_text: native_text)['LAMP_DIM']
        expect([others.hazardous, others.restricted, others.messages_disabled]).to all(be_falsey)
      end

      it "copies the ones of a state it always sends" do
        native_text = native.sub('STATE ON 1', 'STATE ON 1 HAZARDOUS "Bright"')
        expect(commands(good, native_text: native_text)['LAMP_ON'].hazardous_description).to eql 'Bright'
        expect(commands(good.sub('STATE ON', 'STATE 1'), native_text: native_text)['LAMP_ON'].hazardous).to be true
        expect(commands(good.sub('STATE ON', 'STATE OFF'), native_text: native_text)['LAMP_ON'].hazardous).to be_falsey
        native_text = native.sub('STATE ON 1', 'STATE ON 1 DISABLE_MESSAGES')
        expect(commands(good, native_text: native_text)['LAMP_ON'].messages_disabled).to be true
      end

      it "copies the ones of the states a parameter maps to" do
        native_text = native.sub('STATE PULSE 1', 'STATE PULSE 1 HAZARDOUS "Flashes"')
        command = commands(good, native_text: native_text)['LAMP_MODE']
        expect(command.hazardous).to be_falsey
        expect(command.get_item('MODE').hazardous).to eql({ 'BLINK' => 'Flashes' })
        implements = good.sub('MAP_PARAM MODE EFFECT', "MAP_PARAM MODE EFFECT\n      POLY_WRITE_CONVERSION 1 4")
        expect(commands(implements, native_text: native_text)['LAMP_MODE'].get_item('MODE').hazardous).to eql({ 'STEADY' => 'Flashes' })
        native_text = native.sub('STATE PULSE 1', 'STATE PULSE 1 DISABLE_MESSAGES')
        expect(commands(good, native_text: native_text)['LAMP_MODE'].get_item('MODE').messages_disabled).to eql({ 'BLINK' => true })
      end

      it "hides a value the native command hides" do
        native_text = native.sub("PERCENT 8 UINT 0 100 0\n", "PERCENT 8 UINT 0 100 0\n    OBFUSCATE\n")
        expect(commands(good, native_text: native_text)['LAMP_DIM'].as_json['obfuscated_items']).to eql ['LEVEL']
      end
    end

    describe "a native command which already matches" do
      matching = <<~TEXT
        COMMAND TGT LAMP_ON BIG_ENDIAN "On"
          APPEND_ID_PARAMETER ID 8 UINT 1 1 1
        COMMAND TGT LAMP_DIM BIG_ENDIAN "Dim"
          APPEND_ID_PARAMETER ID 8 UINT 2 2 2
          APPEND_PARAMETER LEVEL 32 FLOAT 0.0 200.0 nil
            REQUIRED
          APPEND_PARAMETER FADE 8 UINT 0 10 0
        COMMAND TGT LAMP_MODE BIG_ENDIAN "Mode"
          APPEND_ID_PARAMETER ID 8 UINT 3 3 3
          APPEND_PARAMETER MODE 8 UINT 0 1 0
            STATE STEADY 0
            STATE BLINK 1
      TEXT

      it "is used as it is" do
        generator = generate("IMPLEMENTS LAMP 1\n", native_text: matching)
        expect(generator.instances[0]['commands'].keys).to eql %w(ON DIM MODE)
        expect(generator.instances[0]['commands']['DIM']).to eql(
          { 'packet_name' => 'LAMP_DIM', 'parameters' => { 'LEVEL' => { 'minimum' => 0.0, 'maximum' => 100.0 }, 'FADE' => { 'minimum' => 0, 'maximum' => 10 } } }
        )
        config = load_config(matching + generator.config)
        command = config.commands['TGT']['LAMP_ON']
        expect(command.ontology['name']).to eql 'LAMP'
        expect(command.ontology).not_to include('native_command')
        expect(command.ontology_generated?).to be false
        expect(config.ontology_commands).to be_empty
      end

      {
        "without a parameter" => [['FADE 8 UINT 0 10 0', 'OTHER 8 UINT 0 10 0'], /LAMP_DIM must have the parameter\(s\) FADE/],
        "with a smaller range" => [['0.0 200.0', '0.0 99.0'], /LEVEL must accept LEVEL 0\.0 to 100\.0, but it only accepts 0\.0 to 99\.0/],
        "with other state names" => [['STATE BLINK 1', 'STATE FLASH 1'], /LAMP_MODE MODE doesn't match the ontology because its states aren't STEADY \(0\), BLINK \(1\)/],
        "which needs a parameter the ontology doesn't" => [["FADE 8 UINT 0 10 0\n", "FADE 8 UINT 0 10 0\n    REQUIRED\n"], /FADE doesn't match the ontology because it's REQUIRED/],
        "which needs another parameter" => [["FADE 8 UINT 0 10 0\n", "FADE 8 UINT 0 10 0\n  APPEND_PARAMETER KEY 8 UINT 0 1 0\n    REQUIRED\n"], /for required parameter\(s\) KEY/],
      }.each do |name, ((old_text, new_text), error)|
        it "is rejected #{name}" do
          expect { generate("IMPLEMENTS LAMP 1\n", native_text: matching.sub(old_text, new_text)) }.to raise_error(error)
        end
      end

      it "can't be mapped too" do
        expect { generate("IMPLEMENTS LAMP 1\n  MAP_CMD ON LAMP_DIM\n    SET_PARAM LEVEL 1\n", native_text: matching) }.to raise_error(/:2: Command TGT LAMP_ON already exists/)
      end
    end

    it "copies a parameter which is true or false" do
      ontology = "ONTOLOGY LAMP 1.0\nCOMMAND LAMP SET BIG_ENDIAN\n  APPEND_PARAMETER ON 8 BOOL FALSE\n    OPTIONAL\n"
      implements = "IMPLEMENTS LAMP 1\n  MAP_CMD SET SWITCH\n    MAP_PARAM ON FLAG\n"
      commands = commands(implements, ontology: ontology)
      expect(commands['LAMP_SET'].get_item('ON').default).to be false
    end

    it "checks the native names of an ontology it has no definition of" do
      generator = generate(good, definitions: {})
      expect(generator.config).to be_empty
      expect { generate(good.sub('ON POWER', 'ON NOPE'), definitions: {}) }.to raise_error(/:2: Command TGT NOPE does not exist/)
    end

    {
      "a required command which isn't mapped" => [["  MAP_CMD ON POWER\n    SET_PARAM STATE ON\n", ''], /:1: LAMP requires command ON\. Map it with MAP_CMD ON <Native Command Name>/],
      "a wrong name for a required command" => [['MAP_CMD ON', 'MAP_CMD NOPE'], /LAMP requires command ON/],
      "an unknown native command" => [['ON POWER', 'ON NOPE'], /:2: Command TGT NOPE does not exist/],
      "a disabled native command" => [["ON POWER\n    SET_PARAM STATE ON", 'ON BROKEN'], /:2: Command TGT BROKEN is disabled/],
      "a wrong name for a required parameter" => [['LEVEL PERCENT', 'NOPE PERCENT'], /:4: MAP_CMD DIM LEVEL must map required parameter\(s\) LEVEL/],
      "an unknown native parameter" => [['LEVEL PERCENT', 'LEVEL NOPE'], /:5: Parameter TGT LEVEL NOPE does not exist/],
      "an unknown native parameter to set" => [['SET_PARAM STATE', 'SET_PARAM NOPE'], /:3: Parameter TGT POWER NOPE does not exist/],
      "a missing required parameter" => [['MAP_PARAM LEVEL PERCENT', ''], /:4: MAP_CMD DIM LEVEL must map required parameter\(s\) LEVEL/],
      "a native parameter which needs a value" => [["ON POWER\n    SET_PARAM STATE ON", 'ON NEEDY'], /:2: MAP_CMD ON NEEDY must use MAP_PARAM or SET_PARAM for required parameter\(s\) KEY/],
      "a target with a smaller range" => [['LEVEL PERCENT', 'LEVEL HALF'], /:5: HALF must accept LEVEL 0\.0 to 100\.0, but it only accepts 0 to 50/],
      "a RANGE when the ontology has one" => [['LEVEL PERCENT', "LEVEL PERCENT\n      RANGE 0 50"], /LEVEL can't have a RANGE because every target must accept 0\.0 to 100\.0/],
      "a RANGE for states" => [['MODE EFFECT', "MODE EFFECT\n      RANGE 0 1"].map { |text| "MAP_PARAM #{text}" }, /MODE can't have a RANGE because it has states/],
      "a number for text" => [['LEVEL PERCENT', 'LEVEL TEXT'], /LEVEL can't be written to TEXT because it's a STRING, not a number/],
      "a number for states" => [['LEVEL PERCENT', 'LEVEL STATE'], /LEVEL can't be written to STATE because it only accepts LOW \(0\), HIGH \(100\)/],
      "a number for an array" => [['LEVEL PERCENT', 'LEVEL LIST'], /LEVEL can't be written to LIST because it's an array/],
      "a state the native parameter doesn't have" => [['MODE EFFECT', "MODE EFFECT\n    MAP_PARAM MODE OTHER"].map { |text| "MAP_PARAM #{text}" }, /OTHER must accept MODE STEADY \(0\), BLINK \(1\), but it only accepts NONE \(0\), RAINBOW \(5\)/],
      "a constant which isn't a state" => [['STATE ON', 'STATE DIM'], /:3: STATE can't be DIM because it only accepts OFF \(0\), ON \(1\)/],
      "a constant out of range" => [['STATE ON', 'ZONE 5'], /ZONE can't be 5 because it only accepts 1 to 4/],
      "text for a number" => [['STATE ON', 'ZONE two'], /ZONE can't be two because it only accepts 1 to 4/],
      "a constant which isn't true or false" => [["ON POWER\n    SET_PARAM STATE ON", "ON SWITCH\n    SET_PARAM FLAG 7"], /FLAG can't be 7 because it's TRUE or FALSE/],
      "a constant for an array" => [['STATE ON', 'LIST 7'], /LIST can't be 7 because it's an ARRAY/],
    }.each do |name, ((old_text, new_text), error)|
      it "rejects #{name}" do
        expect { generate(good.sub(old_text, new_text)) }.to raise_error(error)
      end
    end

    it "lists every problem at once" do
      expect { generate(good.sub('STATE ON', 'STATE NOPE1').sub('LEVEL PERCENT', 'LEVEL NOPE2')) }.to raise_error(/NOPE1.*NOPE2/m)
    end
  end
end
