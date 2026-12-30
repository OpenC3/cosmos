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
  describe OntologyGenerator, "with several versions" do
    first = <<~TEXT
      ONTOLOGY PACK 1.0 "Battery pack"
      COMMAND PACK ON BIG_ENDIAN "Turn on"
      COMMAND PACK CHARGE BIG_ENDIAN "Charge"
        OPTIONAL
        APPEND_PARAMETER AMPS 32 FLOAT 0.0 10.0 1.0 "Current"
          UNITS Amps A
      TELEMETRY PACK STATUS BIG_ENDIAN "Status"
        APPEND_ITEM LEVEL 32 FLOAT "Charge"
          RANGE 0.0 100.0
        APPEND_ITEM VOLTAGE 32 FLOAT "Voltage"
          UNITS Volts V
          OPTIONAL
    TEXT
    # Only adds to the first one, but everything it adds is required
    second = <<~TEXT
      #{first.sub('1.0 "Battery pack"', '2.0 "Battery pack"').chomp}
        APPEND_ITEM TEMPERATURE 32 FLOAT "Cell temperature"
          UNITS Celsius C
      TELEMETRY PACK HEALTH BIG_ENDIAN "Health"
        APPEND_ITEM CYCLES 32 UINT "Charge cycles"
      COMMAND PACK RESET BIG_ENDIAN "Reset"
    TEXT
    native = <<~TEXT
      TELEMETRY TGT RAW BIG_ENDIAN "Raw"
        APPEND_ITEM PERCENT 8 UINT "Percent"
        APPEND_ITEM TEMP 32 FLOAT "Temperature"
          UNITS Fahrenheit F
        APPEND_ITEM COUNT 16 UINT "Count"
        APPEND_ITEM MODE 3 UINT "The 'mode'"
          STATE IDLE 0
          STATE FAULT 5
        APPEND_ITEM SIGNED 5 INT "Signed"
        APPEND_ITEM MILLIVOLTS 16 UINT "Voltage"
          UNITS Millivolts mV
          FORMAT_STRING "%0.1f"
          POLY_READ_CONVERSION 0 1000
        APPEND_ITEM NAME 32 STRING "Name"
        APPEND_ARRAY_ITEM CELLS 12 UINT 48 "Cells"
        APPEND_ITEM TEXT 0 STRING "Anything"
      COMMAND TGT POWER BIG_ENDIAN "Power"
        APPEND_PARAMETER STATE 8 UINT 0 1 1 "State"
          STATE OFF 0
          STATE ON 1
        APPEND_PARAMETER DELAY 16 UINT 0 5000 200 "Delay"
          UNITS Milliseconds ms
        APPEND_PARAMETER SPEED 8 UINT 1 9 3 "Speed"
        APPEND_PARAMETER LABEL 32 STRING "ABCD" "Label"
        APPEND_ARRAY_PARAMETER LIST 8 UINT 32 "List"
      COMMAND TGT SET_AMPS BIG_ENDIAN "Current"
        APPEND_PARAMETER AMPS 32 FLOAT 0.0 20.0 0.0
        APPEND_PARAMETER KEY 8 UINT 0 255 nil
          REQUIRED
      COMMAND TGT CLEAR BIG_ENDIAN "Clear"
    TEXT
    base = <<~TEXT
      IMPLEMENTS PACK 1
        MAP_CMD ON POWER
        MAP_TLM STATUS RAW
          MAP_ITEM LEVEL PERCENT
    TEXT
    everything = <<~TEXT
      #{base.chomp}
          MAP_ITEM TEMPERATURE TEMP
        MAP_TLM HEALTH RAW
          MAP_ITEM CYCLES COUNT
        MAP_CMD RESET CLEAR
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

    # @param ontologies [Array<String>] Definitions from the oldest version to the newest
    define_method(:generate) do |implements, *ontologies, native_text: native|
      implements_parser = ImplementsParser.new
      with_file(implements) do |path|
        parser = ConfigParser.new
        parser.parse_file(path) { |keyword, params| implements_parser.parse(parser, keyword, params) if keyword }
      end
      definitions = ontologies.map { |text| with_file(text) { |path| OntologyParser.parse_file(path, 'PACK') } }
      versions = JSON.parse(JSON.generate(definitions.to_h { |definition| [definition['version'], definition] }), allow_nan: true)
      config = load_config(native_text)
      generator = OntologyGenerator.new('TGT', config.telemetry['TGT'], commands: config.commands['TGT'])
      generator.generate(implements_parser.implementations, { 'PACK' => versions })
      generator
    end

    # The generated definitions loaded together with the target's own
    define_method(:generated_config) do |generator, native_text: native|
      load_config(native_text + generator.config)
    end

    def versions(generator)
      generator.instances.map { |instance| instance['versions'] }.flatten
    end

    def item(generator, name, packet: 'PACK_STATUS', kind: :telemetry)
      generated_config(generator).public_send(kind)['TGT'][packet].get_item(name)
    end

    describe "the versions a target meets" do
      it "are both if the newer one only adds to the older one" do
        generator = generate(everything.sub('PACK 1', 'PACK 2'), first, second)
        expect(versions(generator)).to eql ['1.0', '2.0']
        expect(generator.notes).to eql ['Target TGT PACK also meets 1.0']
      end

      it "don't depend on the one it's written for" do
        generator = generate(everything, first, second)
        expect(versions(generator)).to eql ['1.0', '2.0']
        expect(generator.notes).to eql ['Target TGT PACK also meets 2.0']
        # As 2.0 defines it, not the target
        expect(item(generator, 'TEMPERATURE').units).to eql 'C'
        expect(generator.instances[0]['telemetry'].keys).to eql %w(STATUS HEALTH)
        expect(generator.instances[0]['commands'].keys).to eql %w(ON RESET)
      end

      {
        "an item" => ["    MAP_ITEM TEMPERATURE TEMP\n", 'STATUS TEMPERATURE is missing'],
        "a packet" => ["  MAP_TLM HEALTH RAW\n    MAP_ITEM CYCLES COUNT\n", 'the packet HEALTH is missing'],
        "a command" => ["  MAP_CMD RESET CLEAR\n", 'the command RESET is missing'],
      }.each do |name, (text, problem)|
        it "leave out one which needs #{name} the target doesn't have" do
          generator = generate(everything.sub(text, ''), first, second)
          expect(versions(generator)).to eql ['1.0']
          expect(generator.notes).to eql ["Target TGT PACK doesn't meet 2.0: #{problem}"]
        end
      end

      it "are found for each instance" do
        generator = generate(everything.sub('PACK 1', 'PACK 1 AS A') + base.sub('PACK 1', 'PACK 1 AS B'), first, second)
        expect(generator.instances.map { |instance| instance['versions'] }).to eql [['1.0', '2.0'], ['1.0']]
        expect(generator.notes).to eql ['Target TGT PACK A also meets 2.0', "Target TGT PACK B doesn't meet 2.0: the command RESET is missing, STATUS TEMPERATURE is missing, the packet HEALTH is missing"]
      end

      it "include one with something the newer one dropped" do
        dropped = first.sub('1.0 "Battery pack"', '2.0 "Battery pack"').sub("  APPEND_ITEM LEVEL 32 FLOAT \"Charge\"\n    RANGE 0.0 100.0\n", '').sub("    OPTIONAL\n", '')
        implements = base.sub('PACK 1', 'PACK 2').sub('LEVEL PERCENT', "VOLTAGE MILLIVOLTS\n    MAP_ITEM LEVEL PERCENT")
        generator = generate(implements, first, dropped)
        expect(versions(generator)).to eql ['1.0', '2.0']
        expect(item(generator, 'LEVEL').meta['RANGE']).to eql ['0.0', '100.0']
        generator = generate(implements.sub("    MAP_ITEM LEVEL PERCENT\n", ''), first, dropped)
        expect(versions(generator)).to eql ['2.0']
        expect(generator.notes).to eql ["Target TGT PACK doesn't meet 1.0: STATUS LEVEL is missing"]
      end

      {
        "a range" => ['RANGE 0.0 100.0', 'RANGE 0.0 1.0', 'STATUS LEVEL'],
        "units" => ['UNITS Volts V', 'UNITS Millivolts mV', 'STATUS VOLTAGE'],
        "a type" => ['VOLTAGE 32 FLOAT', 'VOLTAGE 32 UINT', 'STATUS VOLTAGE'],
        "a meaning" => ['UNITS Volts V', "UNITS Volts V\n    SEMANTIC \"Of one cell\"", 'STATUS VOLTAGE'],
        "a parameter's range" => ['0.0 10.0 1.0', '0.0 20.0 1.0', 'CHARGE AMPS'],
        "a default" => ['0.0 10.0 1.0', '0.0 10.0 0.0', 'CHARGE AMPS'],
      }.each do |name, (old_text, new_text, changed)|
        it "leave out one with another definition of #{name}" do
          implements = "#{base}    MAP_ITEM VOLTAGE MILLIVOLTS\n  MAP_CMD CHARGE SET_AMPS\n    MAP_PARAM AMPS AMPS\n    SET_PARAM KEY 1\n"
          changed_text = first.sub('PACK 1.0', 'PACK 2.0').sub(old_text, new_text)
          generator = generate(implements, first, changed_text)
          expect(versions(generator)).to eql ['1.0']
          expect(generator.notes).to eql ["Target TGT PACK doesn't meet 2.0: #{changed} is defined differently"]
          expect(versions(generate(implements.sub('PACK 1', 'PACK 2'), first, changed_text))).to eql ['2.0']
        end
      end

      it "ignore what's only shown to users" do
        reworded = first.sub('PACK 1.0', 'PACK 2.0').sub('"Charge"', '"Charge left"').sub('"Turn on"', '"On"').sub('32 FLOAT "Charge left"', '64 FLOAT "Charge left"')
        expect(versions(generate(base, first, reworded))).to eql ['1.0', '2.0']
      end

      it "are checked against the newest version which is compatible" do
        generator = generate(base, first, first.sub('PACK 1.0', 'PACK 1.9'), first.sub('PACK 1.0', 'PACK 1.10'), second)
        expect(versions(generator)).to eql ['1.0', '1.9', '1.10']
        expect(generated_config(generator).telemetry['TGT']['PACK_STATUS'].ontology['version']).to eql '1.10'
        expect { generate(base.sub('PACK 1', 'PACK 3'), first, second) }.to raise_error(/IMPLEMENTS PACK 3 isn't compatible with the installed versions 1\.0, 2\.0/)
      end

      it "don't let the target miss anything from the one it's written for" do
        expect { generate(everything.sub('PACK 1', 'PACK 2').sub("    MAP_ITEM TEMPERATURE TEMP\n", ''), first, second) }.to raise_error(/must map required item\(s\) TEMPERATURE/)
        expect { generate(everything.sub('PACK 1', 'PACK 2').sub("  MAP_CMD RESET CLEAR\n", ''), first, second) }.to raise_error(/PACK requires command RESET/)
      end

      it "include the ones the target's own packets match" do
        native_text = <<~TEXT
          TELEMETRY TGT PACK_STATUS BIG_ENDIAN "Native"
            APPEND_ITEM LEVEL 32 FLOAT "Charge"
            APPEND_ITEM TEMPERATURE 32 FLOAT "Temperature"
            APPEND_ITEM OTHER 8 UINT "Other"
          TELEMETRY TGT PACK_HEALTH BIG_ENDIAN "Native"
            APPEND_ITEM CYCLES 8 UINT "Cycles"
          COMMAND TGT PACK_ON BIG_ENDIAN "On"
            APPEND_ID_PARAMETER ID 8 UINT 1 1 1
          COMMAND TGT PACK_RESET BIG_ENDIAN "Reset"
            APPEND_ID_PARAMETER ID 8 UINT 2 2 2
        TEXT
        generator = generate("IMPLEMENTS PACK 1\n", first, second, native_text: native_text)
        expect(versions(generator)).to eql ['1.0', '2.0']
        expect(generator.instances[0]['telemetry']['STATUS']['items'].keys).to eql %w(LEVEL TEMPERATURE)
        expect(generated_config(generator, native_text: native_text).telemetry['TGT']['PACK_HEALTH'].ontology['packet']).to eql 'HEALTH'

        # What only 2.0 has doesn't need to match it
        [['TEMPERATURE 32 FLOAT', 'TEMPERATURE 32 STRING'], ['CYCLES 8 UINT', 'COUNT 8 UINT'], ['PACK_RESET', 'PACK_CLEAR']].each do |old_text, new_text|
          generator = generate("IMPLEMENTS PACK 1\n", first, second, native_text: native_text.sub(old_text, new_text))
          expect(versions(generator)).to eql ['1.0']
        end
      end
    end

    describe "extra items" do
      it "don't stop an install without the version which defines them" do
        generator = generate(everything, first)
        expect(versions(generator)).to eql ['1.0']
        expect(generator.notes).to eql ["Target TGT PACK also has RESET, STATUS TEMPERATURE, HEALTH, which PACK doesn't define"]
        expect(generator.instances[0]['telemetry']['HEALTH']).to eql({ 'packet_name' => 'PACK_HEALTH', 'items' => { 'CYCLES' => [['RAW', 'COUNT']] } })
        expect(item(generator, 'TEMPERATURE').units).to eql 'F'
      end

      it "are copied from the target's own items" do
        implements = "#{base}    MAP_ITEM MODE MODE\n    MAP_ITEM SIGNED SIGNED\n    MAP_ITEM MV MILLIVOLTS\n    MAP_ITEM VOLTS MILLIVOLTS\n      POLY_READ_CONVERSION 0 0.001\n    MAP_ITEM NAME NAME\n    MAP_ITEM CELLS CELLS\n"
        generator = generate(implements, first)
        config = generated_config(generator)
        packet = config.telemetry['TGT']['PACK_STATUS']
        copied = %w(MODE SIGNED MV VOLTS NAME CELLS).map { |name| packet.get_item(name) }
        expect(copied.map { |copy| [copy.data_type, copy.bit_size, copy.array_size] }).to eql(
          [[:UINT, 8, nil], [:INT, 8, nil], [:FLOAT, 64, nil], [:FLOAT, 64, nil], [:STRING, 32, nil], [:UINT, 16, 64]]
        )
        expect(copied.map(&:units)).to eql [nil, nil, 'mV', nil, nil, nil]
        expect(copied[0].states).to eql({ 'IDLE' => 0, 'FAULT' => 5 })

        source = config.telemetry['TGT']['RAW']
        { 'PERCENT' => 50, 'MODE' => 'FAULT', 'SIGNED' => -7, 'NAME' => 'CELL', 'CELLS' => [1, 4095, 3, 4] }.each { |name, value| source.write(name, value) }
        source.write('MILLIVOLTS', 12, :RAW)
        config.ontology_mappings['TGT']['RAW'][0].apply(source)
        expect(%w(LEVEL MODE SIGNED MV VOLTS NAME CELLS).map { |name| packet.read(name) }).to eql [50.0, 'FAULT', -7, 12000.0, 12.0, 'CELL', [1, 4095, 3, 4]]
        expect(packet.read('MV', :FORMATTED)).to eq '12000.0 mV'
      end

      it "can be true or false" do
        native_text = <<~TEXT
          TELEMETRY TGT JSON BIG_ENDIAN "Json"
            ACCESSOR JsonAccessor
            APPEND_ITEM percent 32 FLOAT
              KEY $.percent
            APPEND_ITEM ready 8 BOOL
              KEY $.ready
          COMMAND TGT POWER BIG_ENDIAN "Power"
        TEXT
        generator = generate(base.sub('RAW', 'JSON') + "    MAP_ITEM READY READY\n", first, native_text: native_text)
        config = generated_config(generator, native_text: native_text)
        source = config.telemetry['TGT']['JSON']
        source.buffer = '{"percent": 5, "ready": true}'
        packet = config.ontology_mappings['TGT']['JSON'][0].apply(source)
        expect(packet.read('READY')).to eql 'TRUE'
        expect(packet.read('READY', :RAW)).to eql 1
      end

      {
        "varies in size" => ['TEXT', "TEXT can't be copied because its size varies"],
        "has a conversion class" => ["COUNT\n      READ_CONVERSION my_conversion.py", "COUNT can't be copied because COSMOS can't tell what its conversion returns"],
      }.each do |name, (source, reason)|
        it "leave out one which #{name}" do
          generator = generate("#{base}    MAP_ITEM OTHER #{source}\n", first)
          expect(generator.config).not_to include('OTHER')
          expect(generator.instances[0]['telemetry']['STATUS']['items'].keys).to eql ['LEVEL']
          expect(generator.notes).to match [/\ATarget TGT PACK leaves out STATUS OTHER\. .*target\.txt\S*:5: #{Regexp.escape(reason)}\z/]
        end
      end

      it "leave out a packet with nothing else" do
        generator = generate("#{base}  MAP_TLM OTHER RAW\n    MAP_ITEM TEXT TEXT\n", first)
        expect(generator.instances[0]['telemetry'].keys).to eql ['STATUS']
        expect(generator.notes.length).to eql 1
      end

      it "still need an item the target has" do
        expect { generate("#{base}    MAP_ITEM OTHER NOPE\n", first) }.to raise_error(/:5: Item TGT RAW NOPE does not exist/)
        expect { generate("#{base}  MAP_TLM OTHER NOPE\n    MAP_ITEM X X\n", first) }.to raise_error(/:5: Telemetry packet TGT NOPE does not exist/)
        expect { generate("#{base}  MAP_CMD OTHER NOPE\n", first) }.to raise_error(/:5: Command TGT NOPE does not exist/)
        expect { generate(base.sub('ON POWER', "ON POWER\n    MAP_PARAM OTHER NOPE"), first) }.to raise_error(/:3: Parameter TGT POWER NOPE does not exist/)
      end

      # A target written for 1.0 may use the name for something else
      it "are the target's own if they don't fit the other version" do
        generator = generate(everything.sub('TEMPERATURE TEMP', 'TEMPERATURE NAME'), first, second)
        expect(versions(generator)).to eql ['1.0']
        expect(item(generator, 'TEMPERATURE').data_type).to eql :STRING
        expect(generator.notes).to include("Target TGT PACK doesn't meet 2.0: STATUS TEMPERATURE is defined differently")
      end
    end

    describe "extra parameters" do
      # What the target gets
      def sent(generator, command, params = {})
        commands = Commands.new(generated_config(generator))
        commands.native_cmd(commands.build_cmd('TGT', command, params))
      end

      def with_param(implements, text)
        implements.sub('MAP_CMD ON POWER', "MAP_CMD ON POWER\n    #{text}")
      end

      it "keep the target's default when they aren't sent" do
        generator = generate(with_param(base, "MAP_PARAM DELAY DELAY\n    MAP_PARAM LABEL LABEL\n    MAP_PARAM STATE STATE"), first)
        expect(versions(generator)).to eql ['1.0']
        expect(generator.notes).to eql ["Target TGT PACK also has ON DELAY, ON LABEL, ON STATE, which PACK doesn't define"]
        expect(generator.instances[0]['commands']['ON']['parameters']).to eql(
          { 'DELAY' => { 'minimum' => 0, 'maximum' => 5000 }, 'LABEL' => { 'minimum' => nil, 'maximum' => nil }, 'STATE' => { 'minimum' => 0, 'maximum' => 1 } }
        )
        expect(%w(DELAY LABEL STATE).map { |name| sent(generator, 'PACK_ON').read(name) }).to eql [200, 'ABCD', 'ON']
        command = sent(generator, 'PACK_ON', { 'DELAY' => 10, 'STATE' => 'OFF' })
        expect(%w(DELAY LABEL STATE).map { |name| command.read(name) }).to eql [10, 'ABCD', 'OFF']
        expect { sent(generator, 'PACK_ON', { 'DELAY' => 5001 }) }.to raise_error(/not in valid range of 0 to 5000/)
      end

      it "convert the target's default" do
        generator = generate(with_param(base, "MAP_PARAM DELAY DELAY\n      POLY_WRITE_CONVERSION 0 1000\n      RANGE 0 5"), first)
        parameter = item(generator, 'DELAY', packet: 'PACK_ON', kind: :commands)
        expect([parameter.default, parameter.range, parameter.units]).to eql [0.2, 0.0..5.0, nil]
        expect(sent(generator, 'PACK_ON').read('DELAY')).to eql 200
        expect(sent(generator, 'PACK_ON', { 'DELAY' => 1.5 }).read('DELAY')).to eql 1500
      end

      {
        "a conversion without a RANGE" => ["DELAY\n      POLY_WRITE_CONVERSION 0 1000", /needs a RANGE because it has a conversion/],
        "a conversion class" => ["DELAY\n      WRITE_CONVERSION my_conversion.py\n      RANGE 0 5", /DELAY can't be copied because COSMOS can't tell its default from the conversion/],
        "an array" => ['LIST', /LIST can't be copied because it's an array/],
      }.each do |name, (text, reason)|
        it "leave out one with #{name}" do
          generator = generate(with_param(base, "MAP_PARAM OTHER #{text}"), first)
          expect(generator.instances[0]['commands']['ON']['parameters']).to eql({})
          expect(generator.notes).to match [/\ATarget TGT PACK leaves out ON OTHER\. .*:3: .*#{reason}/]
          expect(sent(generator, 'PACK_ON').read('DELAY')).to eql 200
        end
      end

      it "can't be REQUIRED, because commands for the version it's written for would fail" do
        implements = "#{base}  MAP_CMD CHARGE SET_AMPS\n    MAP_PARAM AMPS AMPS\n    MAP_PARAM KEY KEY\n"
        expect { generate(implements, first) }.to raise_error(/:7: CHARGE KEY can't be mapped to KEY, which is REQUIRED, because PACK 1 doesn't have it\. Use SET_PARAM to give it a value\./)
        # A command it doesn't have can need anything
        generator = generate(implements.sub('MAP_CMD CHARGE', 'MAP_CMD OTHER'), first)
        expect(item(generator, 'KEY', packet: 'PACK_OTHER', kind: :commands).required).to be true
        expect(sent(generator, 'PACK_OTHER', { 'AMPS' => 2, 'KEY' => 7 }).read('KEY')).to eql 7
        expect { sent(generator, 'PACK_OTHER') }.to raise_error(/KEY' not given/)
      end

      describe "of another version" do
        let(:with_delay) { first.sub('PACK 1.0', 'PACK 2.0').sub('"Turn on"', "\"Turn on\"\n  APPEND_PARAMETER SECONDS 32 FLOAT 0.0 5.0 0.0 \"Delay\"") }
        let(:delay) { "MAP_PARAM SECONDS DELAY\n      POLY_WRITE_CONVERSION 0 1000" }

        it "use its definition" do
          generator = generate(with_param(base, delay), first, with_delay)
          expect(versions(generator)).to eql ['1.0', '2.0']
          expect(sent(generator, 'PACK_ON').read('DELAY')).to eql 0
          expect(versions(generate(base, first, with_delay))).to eql ['1.0']
        end

        it "can be left out even if they're REQUIRED there" do
          required = with_delay.sub('0.0 5.0 0.0 "Delay"', "0.0 5.0 nil \"Delay\"\n    REQUIRED")
          generator = generate(with_param(base, delay), first, required)
          expect(versions(generator)).to eql ['1.0', '2.0']
          expect(sent(generator, 'PACK_ON').read('DELAY')).to eql 200
          expect(sent(generator, 'PACK_ON', { 'SECONDS' => 1 }).read('DELAY')).to eql 1000

          generator = generate(with_param(base.sub('PACK 1', 'PACK 2'), delay), first, required)
          expect(versions(generator)).to eql ['2.0']
          expect(generator.notes).to eql ["Target TGT PACK doesn't meet 1.0: ON SECONDS is REQUIRED"]
        end

        it "only accept their default if they're optional and aren't mapped" do
          optional = with_delay.sub('"Delay"', "\"Delay\"\n    OPTIONAL")
          generator = generate(base, first, optional)
          expect(versions(generator)).to eql ['1.0', '2.0']
          expect(generator.instances[0]['commands']['ON']['parameters']).to eql({})
          expect(sent(generator, 'PACK_ON', { 'SECONDS' => 0 }).read('DELAY')).to eql 200
          expect { sent(generator, 'PACK_ON', { 'SECONDS' => 1 }) }.to raise_error(/not in valid range of 0\.0 to 0\.0/)
        end

        it "are the ones a matching command has" do
          native_text = <<~TEXT
            TELEMETRY TGT RAW BIG_ENDIAN
              APPEND_ITEM PERCENT 8 UINT
            COMMAND TGT PACK_ON BIG_ENDIAN "On"
              APPEND_PARAMETER SECONDS 32 FLOAT 0.0 5.0 0.0
          TEXT
          implements = base.sub("  MAP_CMD ON POWER\n", '')
          generator = generate(implements, first, with_delay, native_text: native_text)
          expect(versions(generator)).to eql ['1.0', '2.0']
          expect(generator.instances[0]['commands']['ON']['parameters'].keys).to eql ['SECONDS']
          expect(versions(generate(implements, first, with_delay, native_text: native_text.sub('0.0 5.0', '0.0 4.0')))).to eql ['1.0']
        end
      end
    end
  end
end
