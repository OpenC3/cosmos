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
require 'openc3/packets/ontology_command'
require 'openc3/packets/packet_config'
require 'tempfile'

module OpenC3
  describe OntologyCommand do
    examples = JSON.parse(File.read(File.join(__dir__, 'ontology_command_examples.json')))

    before(:all) do
      config = PacketConfig.new
      %w(native generated).each do |key|
        Tempfile.create('cmd.txt') do |file|
          file.write(examples[key].join("\n"))
          file.close
          config.process_file(file.path, 'TGT')
        end
      end
      @commands = Commands.new(config)
    end

    def send_example(example)
      range_check = example.fetch('range_check', true)
      command = @commands.build_cmd('TGT', example['command'], example['params'], range_check, example.fetch('raw', false))
      @commands.native_cmd(command, range_check)
    end

    examples['examples'].each do |example|
      it example['name'] do
        if example['error']
          expect { send_example(example) }.to raise_error(example['error'])
        else
          native = send_example(example)
          expect(native.packet_name).to eql example['native_command']
          expect(native.given_values).to eql example['native_params'] if example['native_params']
          expect(native.buffer.unpack1('H*')).to eql example['buffer'] if example['buffer']
          expect(native.buffer).to eql example['text'] if example['text']
          expect(native.raw).to be_falsey
        end
      end
    end

    it "returns other commands as they are" do
      command = @commands.build_cmd('TGT', 'POWER')
      expect(@commands.native_cmd(command)).to equal(command)
    end

    it "never identifies a buffer as an ontology command" do
      allow(System).to receive(:commands).and_return(@commands)
      command = @commands.native_cmd(@commands.build_cmd('TGT', 'RIG_ON'))
      expect(@commands.identify(command.buffer, ['TGT']).packet_name).to eql 'POWER'
    end

    describe "coerce" do
      def item(data_type, write_conversion = nil)
        item = PacketItem.new('ITEM', 0, 32, data_type, :BIG_ENDIAN)
        item.write_conversion = write_conversion
        item
      end

      it "converts to the type of the native parameter" do
        expect(OntologyCommand.coerce(true, item(:UINT))).to be 1
        expect(OntologyCommand.coerce(false, item(:INT))).to be 0
        expect(OntologyCommand.coerce(2.5, item(:FLOAT))).to be 2.5
        expect(OntologyCommand.coerce(2, item(:STRING))).to eql '2'
        expect(OntologyCommand.coerce(2.5, item(:UINT, PolynomialConversion.new(0, 2)))).to be 2.5
      end

      it "rejects a number an integer can't be" do
        expect { OntologyCommand.coerce(Float::NAN, item(:UINT)) }.to raise_error(RangeError)
        expect { OntologyCommand.coerce(Float::INFINITY, item(:UINT)) }.to raise_error(RangeError)
      end
    end

    describe "constant" do
      it "converts text to the type of the native parameter" do
        {
          [:UINT, 8] => { '5' => 5, '0x10' => 16, 'MAX' => 255, 'ON' => 'ON' },
          [:FLOAT, 32] => { '1.5' => 1.5, 'MIN' => -3.402823e38 },
          [:STRING, 32] => { '5' => '5', '0x4142' => 'AB' },
          [:BOOL, 8] => { 'true' => true, 'FALSE' => false },
        }.each do |(data_type, bit_size), values|
          item = PacketItem.new('ITEM', 0, bit_size, data_type, :BIG_ENDIAN)
          values.each { |text, value| expect(OntologyCommand.constant(item, text)).to eql value }
        end
      end
    end
  end
end
