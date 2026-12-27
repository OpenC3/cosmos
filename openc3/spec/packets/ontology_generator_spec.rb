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
require 'openc3/packets/ontology_generator'
require 'openc3/packets/parsers/implements_parser'
require 'openc3/packets/parsers/ontology_parser'
require 'tempfile'

module OpenC3
  describe OntologyGenerator do
    PAD = <<~TEXT.freeze
      ONTOLOGY PAD 1.2 "Test pad"
      TELEMETRY PAD STATE BIG_ENDIAN "Pad state"
        APPEND_ITEM X 32 FLOAT "Stick"
          RANGE -1.0 1.0
          SEMANTIC "Right is positive"
        APPEND_ITEM BUTTON 8 UINT "Button"
          STATE RELEASED 0
          STATE PRESSED 1
        APPEND_ITEM NAME 64 STRING "Name"
          OPTIONAL
        APPEND_ARRAY_ITEM AXES 8 UINT 32 "Axes"
          OPTIONAL
      TELEMETRY PAD EXTRA BIG_ENDIAN "Extra"
        OPTIONAL
        APPEND_ITEM LEVEL 8 UINT "Level"
    TEXT

    NATIVE = <<~TEXT.freeze
      TELEMETRY TGT RAW BIG_ENDIAN "Raw"
        APPEND_ITEM LEFT_X 8 UINT "X"
        APPEND_ITEM TOP 1 UINT "Top"
          STATE OFF 0
          STATE ON 1
        APPEND_ITEM MODE 7 UINT "Mode"
          STATE IDLE 0
          STATE FAULT 5
        APPEND_ITEM SWAPPED 8 UINT "Swapped"
          STATE PRESSED 0
          STATE RELEASED 1
        APPEND_ITEM FALLBACK 8 UINT "Fallback"
          STATE OFF 0
          STATE OTHER ANY
        APPEND_ITEM LABEL 64 STRING "Label"
        APPEND_ARRAY_ITEM LIST 8 UINT 32 "List"
      TELEMETRY TGT ALT BIG_ENDIAN "Alternate"
        APPEND_ITEM LEFT_X 8 UINT "X"
        APPEND_ITEM TOP 8 UINT "Top"
      TELEMETRY TGT INFO BIG_ENDIAN "Info"
        APPEND_ITEM LABEL 64 STRING "Label"
    TEXT

    GOOD = <<~TEXT.freeze
      IMPLEMENTS PAD 1
        MAP_TLM STATE RAW
          MAP_ITEM X LEFT_X
            POLY_READ_CONVERSION -1.0 0.0078431373
          MAP_ITEM BUTTON TOP
    TEXT

    def with_file(text)
      Tempfile.create('target.txt') do |file|
        file.write(text)
        file.close
        yield file.path
      end
    end

    def native_config(text = NATIVE)
      config = PacketConfig.new
      with_file(text) { |path| config.process_file(path, 'TGT') }
      config
    end

    def definition(text = PAD)
      parsed = with_file(text) { |path| OntologyParser.parse_file(path, 'PAD') }
      # Definitions are read back from Redis
      JSON.parse(JSON.generate(parsed), allow_nan: true)
    end

    def generate(implements, native: NATIVE, ontology: PAD, definitions: nil, **options)
      implements_parser = ImplementsParser.new
      with_file(implements) do |path|
        parser = ConfigParser.new
        parser.parse_file(path) { |keyword, params| implements_parser.parse(parser, keyword, params) if keyword }
      end
      generator = OntologyGenerator.new('TGT', native_config(native).telemetry['TGT'], **options)
      generator.generate(implements_parser.implementations, definitions || { 'PAD' => definition(ontology) })
      generator
    end

    it "defines only the mapped items, which PacketConfig loads back" do
      generator = generate(GOOD)
      config = native_config(NATIVE + generator.config)
      packet = config.telemetry['TGT']['PAD_STATE']
      expect(packet.sorted_items.map(&:name)).to include('X', 'BUTTON')
      expect(packet.items.keys).not_to include('NAME', 'AXES')
      expect(packet.ontology).to eql({ 'name' => 'PAD', 'version' => '1.2', 'packet' => 'STATE', 'instance' => nil, 'label' => nil })
      expect(packet.ontology_generated?).to be true
      expect(packet.hidden).to be false
      expect(packet.get_item('X').meta).to eql({ 'RANGE' => ['-1.0', '1.0'], 'SEMANTIC' => ['Right is positive'] })
      expect(packet.get_item('BUTTON').states).to eql({ 'RELEASED' => 0, 'PRESSED' => 1 })
      expect(config.telemetry['TGT']).not_to include('PAD_EXTRA')
      expect(config.ontology_mappings['TGT'].keys).to eql ['RAW']
    end

    it "lists what the target implements" do
      implements = "#{GOOD}  MAP_TLM STATE ALT\n    MAP_ITEM X LEFT_X\n    MAP_ITEM BUTTON TOP\n  MAP_TLM EXTRA RAW\n    MAP_ITEM LEVEL LEFT_X\n"
      expect(generate(implements).instances).to eql [{
        'ontology' => 'PAD', 'version' => '1.2', 'instance' => nil, 'label' => nil,
        'commands' => {},
        'telemetry' => {
          'STATE' => { 'packet_name' => 'PAD_STATE', 'items' => { 'X' => [['RAW', 'LEFT_X'], ['ALT', 'LEFT_X']], 'BUTTON' => [['RAW', 'TOP'], ['ALT', 'TOP']] } },
          'EXTRA' => { 'packet_name' => 'PAD_EXTRA', 'items' => { 'LEVEL' => [['RAW', 'LEFT_X']] } },
        }
      }]
    end

    it "keeps parameters with spaces and quotes text safely" do
      ontology = PAD.sub('"Right is positive"', "'Say \"right\"'")
      generator = generate(GOOD.sub('POLY_READ_CONVERSION -1.0 0.0078431373', 'READ_CONVERSION my_conversion.rb "two words"'), ontology: ontology)
      expect(generator.config).to include('READ_CONVERSION my_conversion.rb "two words"')
      expect(generator.config).to include(%q(META SEMANTIC "Say 'right'"))
    end

    it "uses a native packet which already matches" do
      native = <<~TEXT
        TELEMETRY TGT PAD_STATE BIG_ENDIAN "Native"
          APPEND_ITEM X 32 FLOAT "Stick"
          APPEND_ITEM BUTTON 8 UINT "Button"
            STATE RELEASED 0
            STATE PRESSED 1
          APPEND_ITEM OTHER 8 UINT "Other"
      TEXT
      generator = generate("IMPLEMENTS PAD 1\n", native: native)
      expect(generator.instances[0]['telemetry']).to eql(
        { 'STATE' => { 'packet_name' => 'PAD_STATE', 'items' => { 'X' => [['PAD_STATE', 'X']], 'BUTTON' => [['PAD_STATE', 'BUTTON']] } } }
      )
      config = native_config(native + generator.config)
      packet = config.telemetry['TGT']['PAD_STATE']
      expect(packet.ontology['name']).to eql 'PAD'
      expect(packet.ontology_generated?).to be false
      expect(config.ontology_mappings).to be_empty
      expect(config.latest_data['TGT']['X']).to eql [packet]

      expect { generate("IMPLEMENTS PAD 1\n", native: native.sub('BUTTON 8 UINT', 'KEY 8 UINT')) }.to raise_error(/PAD_STATE must have the required item BUTTON/)
      expect { generate("IMPLEMENTS PAD 1\n", native: native.sub('PRESSED 1', 'ON 1')) }.to raise_error(/BUTTON doesn't match the ontology because its states aren't RELEASED \(0\), PRESSED \(1\)/)
      expect { generate(GOOD.sub('RAW', 'PAD_STATE').gsub('LEFT_X', 'X').sub('TOP', 'BUTTON'), native: native) }.to raise_error(/PAD_STATE already exists/)
    end

    it "accepts states which can't be checked" do
      expect { generate(GOOD.sub('BUTTON TOP', 'BUTTON FALLBACK')) }.not_to raise_error
    end

    it "accepts any value when there is a conversion" do
      expect { generate("#{GOOD.sub('BUTTON TOP', 'BUTTON MODE')}      SEG_POLY_READ_CONVERSION 0 0\n      SEG_POLY_READ_CONVERSION 1 1\n") }.not_to raise_error
    end

    it "only checks the native names of an ontology it has no definition of" do
      generator = generate(GOOD, definitions: {})
      expect(generator.config).to be_empty
      expect(generator.instances).to be_empty
      expect { generate(GOOD.sub('LEFT_X', 'NOPE'), definitions: {}) }.to raise_error(/TGT RAW NOPE does not exist/)
    end

    {
      "an incompatible version" => [['PAD 1', 'PAD 2'], /:1: IMPLEMENTS PAD 2 isn't compatible with the installed version 1\.2/],
      "a newer version" => [['PAD 1', 'PAD 1.3'], /isn't compatible/],
      "an unknown ontology packet" => [['MAP_TLM STATE', 'MAP_TLM NOPE'], /PAD has no telemetry packet NOPE/],
      "an unknown native packet" => [['STATE RAW', 'STATE NOPE'], /:2: Telemetry packet TGT NOPE does not exist/],
      "the limits group packet" => [['STATE RAW', 'STATE LIMITS_GROUP'], /TGT LIMITS_GROUP does not exist/],
      "an unknown ontology item" => [['BUTTON TOP', "BUTTON TOP\n    MAP_ITEM NOPE TOP"], /STATE has no item NOPE/],
      "an unknown native item" => [['X LEFT_X', 'X NOPE'], /:3: Item TGT RAW NOPE does not exist/],
      "a missing required item" => [['MAP_ITEM BUTTON TOP', ''], /MAP_TLM STATE RAW must map required item\(s\) BUTTON/],
      "text for a number" => [['BUTTON TOP', 'BUTTON LABEL'], /BUTTON can't be read from LABEL without a conversion because its value is a STRING, not a number/],
      "an array for a single value" => [['BUTTON TOP', 'BUTTON LIST'], /because it's an array/],
      "a single value for an array" => [['BUTTON TOP', "BUTTON TOP\n    MAP_ITEM AXES TOP"], /because it isn't an array/],
      "a state the ontology doesn't have" => [['BUTTON TOP', 'BUTTON MODE'], /because its state FAULT \(5\) isn't one of RELEASED \(0\), PRESSED \(1\)/],
      "a state with another value" => [['BUTTON TOP', 'BUTTON SWAPPED'], /because its state PRESSED is 0, not 1/],
    }.each do |name, ((old_text, new_text), error)|
      it "rejects #{name}" do
        expect { generate(GOOD.sub(old_text, new_text)) }.to raise_error(error)
      end
    end

    it "rejects a required packet which isn't mapped" do
      expect { generate("IMPLEMENTS PAD 1\n") }.to raise_error(/PAD requires telemetry packet STATE\. Map it with MAP_TLM STATE <Native Packet Name>/)
    end

    it "rejects an alternate packet without the required items" do
      expect { generate("#{GOOD}  MAP_TLM STATE ALT\n    MAP_ITEM X LEFT_X\n") }.to raise_error(
        /:6: MAP_TLM STATE ALT must map required item\(s\) BUTTON, because it maps some of the same items as RAW and the target may only send one of them/
      )
    end

    describe "with several native packets" do
      COMBINED = <<~TEXT.freeze
        IMPLEMENTS PAD 1
          MAP_TLM STATE RAW
            MAP_ITEM X LEFT_X
          MAP_TLM STATE ALT
            MAP_ITEM BUTTON TOP
      TEXT

      def mapped_items(generator)
        config = native_config(NATIVE + generator.config)
        config.ontology_mappings['TGT'].transform_values { |mappings| mappings[0].instance_variable_get(:@items).transform_values(&:source_name) }
      end

      it "combines required items from different packets" do
        generator = generate(COMBINED)
        expect(mapped_items(generator)).to eql({ 'RAW' => { 'X' => 'LEFT_X' }, 'ALT' => { 'BUTTON' => 'TOP' } })
        expect(generator.instances[0]['telemetry']['STATE']['items']).to eql({ 'X' => [['RAW', 'LEFT_X']], 'BUTTON' => [['ALT', 'TOP']] })
      end

      it "gives an item no value when only an alternative packet has it" do
        generator = generate("#{GOOD}    MAP_ITEM NAME LABEL\n  MAP_TLM STATE ALT\n    MAP_ITEM X LEFT_X\n    MAP_ITEM BUTTON TOP\n")
        expect(mapped_items(generator)['ALT']).to eql({ 'X' => 'LEFT_X', 'BUTTON' => 'TOP', 'NAME' => nil })
      end

      it "combines another packet with alternative ones" do
        generator = generate("#{GOOD}  MAP_TLM STATE ALT\n    MAP_ITEM X LEFT_X\n    MAP_ITEM BUTTON TOP\n  MAP_TLM STATE INFO\n    MAP_ITEM NAME LABEL\n")
        expect(mapped_items(generator)).to eql(
          { 'RAW' => { 'X' => 'LEFT_X', 'BUTTON' => 'TOP' }, 'ALT' => { 'X' => 'LEFT_X', 'BUTTON' => 'TOP' }, 'INFO' => { 'NAME' => 'LABEL' } }
        )
      end

      it "rejects required items which no packet maps" do
        expect { generate(COMBINED.sub('MAP_ITEM BUTTON TOP', 'MAP_ITEM NAME TOP')) }.to raise_error(/:2: MAP_TLM STATE RAW or ALT must map required item\(s\) BUTTON$/)
      end

      it "rejects a packet without any items" do
        expect { generate("#{GOOD}  MAP_TLM STATE ALT\n") }.to raise_error(/:6: MAP_TLM STATE ALT doesn't map any items/)
      end

      it "only combines packets which one microservice decommutates" do
        error = /:4: PAD_STATE combines items from RAW and ALT, so list both of them under the same TARGET_MICROSERVICE DECOM/
        expect { generate(COMBINED, decom_groups: [['RAW'], ['ALT']]) }.to raise_error(error)
        expect { generate(COMBINED, decom_groups: [['ALT']]) }.to raise_error(error)
        expect { generate(COMBINED, decom_groups: [['RAW', 'ALT'], ['INFO']]) }.not_to raise_error
        expect { generate(COMBINED, decom_groups: [['INFO'], []]) }.not_to raise_error
        alternatives = "#{GOOD}  MAP_TLM STATE ALT\n    MAP_ITEM X LEFT_X\n    MAP_ITEM BUTTON TOP\n"
        expect { generate(alternatives, decom_groups: [['RAW'], ['ALT']]) }.not_to raise_error
      end
    end

    it "rejects required commands but not optional ones" do
      expect { generate(GOOD, ontology: "#{PAD}COMMAND PAD STOP BIG_ENDIAN\n") }.to raise_error(/:1: PAD requires command STOP\. Map it with MAP_CMD STOP <Native Command Name>/)
      expect { generate(GOOD, ontology: "#{PAD}COMMAND PAD STOP BIG_ENDIAN\n  OPTIONAL\n") }.not_to raise_error
    end

    it "lists every problem at once" do
      expect { generate(GOOD.sub('LEFT_X', 'NOPE1').sub('TOP', 'NOPE2')) }.to raise_error(/NOPE1.*NOPE2/m)
    end
  end
end
