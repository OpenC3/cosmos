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
require 'openc3/packets/ontology_mapping'
require 'openc3/packets/packet_config'
require 'tempfile'

module OpenC3
  describe OntologyMapping do
    def load(text)
      config = PacketConfig.new
      Tempfile.create('tlm.txt') do |file|
        file.write(text)
        file.close
        config.process_file(file.path, 'TGT')
      end
      config
    end

    before(:each) do
      text = <<~TEXT
        TELEMETRY TGT RAW BIG_ENDIAN "Raw"
          APPEND_ITEM LEFT_X 8 UINT "X"
          APPEND_ITEM TOP 8 UINT "Top"
            STATE OFF 0
            STATE ON 1
          APPEND_ITEM VOLTS 8 UINT "Volts"
            POLY_READ_CONVERSION 0 0.5
          APPEND_ITEM LABEL 64 STRING "Label"
          APPEND_ARRAY_ITEM LIST 8 UINT 24 "List"
        TELEMETRY TGT ALT BIG_ENDIAN "Alternate"
          APPEND_ITEM LEFT_X 8 UINT "X"
          APPEND_ITEM TOP 8 UINT "Top"
        TELEMETRY TGT PAD_STATE BIG_ENDIAN "Pad"
          APPEND_ITEM X 32 FLOAT "X"
          APPEND_ITEM BUTTON 8 UINT "Button"
            STATE RELEASED 0
            STATE PRESSED 1
          APPEND_ITEM VOLTAGE 8 UINT "Voltage"
          APPEND_ITEM NAME 64 STRING "Name"
          APPEND_ARRAY_ITEM AXES 32 FLOAT 96 "Axes"
          ONTOLOGY PAD 1.0 STATE
          MAP_TLM RAW
            MAP_ITEM X LEFT_X
              POLY_READ_CONVERSION -1.0 0.0078431373
            MAP_ITEM BUTTON TOP
            MAP_ITEM VOLTAGE VOLTS
            MAP_ITEM NAME LEFT_X
            MAP_ITEM AXES LIST
              POLY_READ_CONVERSION 0 0.5
          MAP_TLM ALT
            MAP_ITEM X LEFT_X
            MAP_ITEM BUTTON TOP
            MAP_ITEM VOLTAGE
            MAP_ITEM NAME
            MAP_ITEM AXES
      TEXT
      @config = load(text)
      @source = @config.telemetry['TGT']['RAW']
      @source.received_time = Time.at(1000)
      @source.write('LEFT_X', 255)
      @source.write('TOP', 'ON')
      @source.write('VOLTS', 25, :RAW)
      @source.write('LIST', [2, 4, 6])
      @mapping = @config.ontology_mappings['TGT']['RAW'][0]
    end

    it "reads converted values, or raw ones of items with states" do
      packet = @mapping.apply(@source)
      expect(packet.packet_name).to eql 'PAD_STATE'
      expect(packet.read('X')).to be_within(0.0001).of(1.0)
      expect(packet.read('BUTTON')).to eql 'PRESSED'
      # 12.5 volts rounds to fit the ontology's integer
      expect(packet.read('VOLTAGE')).to eql 13
      expect(packet.read('NAME')).to eql '255'
      expect(packet.read('AXES')).to eql [1.0, 2.0, 3.0]
      expect(packet.missing_items).to eql []
      expect(packet.received_time).to eql @source.received_time
    end

    it "accepts a state name or a boolean from a conversion" do
      item = @mapping.packet.get_item('BUTTON')
      map = @mapping.add_item(item, 'TOP')
      map.read_conversion = double('conversion', call: 'pressed')
      expect(@mapping.apply(@source).read('BUTTON')).to eql 'PRESSED'
      map.read_conversion = double('conversion', call: false)
      expect(@mapping.apply(@source).read('BUTTON')).to eql 'RELEASED'
    end

    it "gives items the native packet doesn't have nil instead of an old value" do
      @mapping.apply(@source)
      @source = @config.telemetry['TGT']['ALT']
      packet = @config.ontology_mappings['TGT']['ALT'][0].apply(@source)
      expect(packet.missing_items).to eql ['VOLTAGE', 'NAME', 'AXES']
      json = packet.decom
      expect(json['VOLTAGE']).to be_nil
      expect(json).to include('NAME' => nil, 'AXES' => nil, 'BUTTON__C' => 'RELEASED')
      expect(json).not_to include('VOLTAGE__C')
    end

    it "gives an item nil when a redefined native packet no longer has it" do
      @source.delete_item('VOLTS')
      expect(@mapping.apply(@source).missing_items).to eql ['VOLTAGE']
    end

    it "copies the limits state and clears it again" do
      @source.get_item('LEFT_X').limits.state = :RED_HIGH
      packet = @mapping.apply(@source)
      expect(packet.get_item('X').limits.state).to eql :RED_HIGH
      expect(packet.get_item('BUTTON').limits_state).to be_nil
      @source.get_item('LEFT_X').limits.state = nil
      @mapping.apply(@source)
      expect(packet.get_item('X').limits.state).to be_nil
    end

    it "copies whether the packet is stored" do
      @source.stored = true
      @source.extra = { 'A' => 1 }
      packet = @mapping.apply(@source)
      expect(packet.stored).to be true
      expect(packet.extra).to eql({ 'A' => 1 })
    end

    describe 'with items from different native packets' do
      before(:each) do
        text = <<~TEXT
          TELEMETRY TGT HEALTH BIG_ENDIAN "Health"
            APPEND_ITEM PERCENT 8 UINT "Charge"
          TELEMETRY TGT POWER BIG_ENDIAN "Power"
            APPEND_ITEM VOLTS 8 UINT "Volts"
          TELEMETRY TGT BATTERY_STATUS BIG_ENDIAN "Battery"
            APPEND_ITEM LEVEL 8 UINT "Level"
            APPEND_ITEM VOLTAGE 8 UINT "Voltage"
            ONTOLOGY BATTERY 1.0 STATUS
            MAP_TLM HEALTH
              MAP_ITEM LEVEL PERCENT
            MAP_TLM POWER
              MAP_ITEM VOLTAGE VOLTS
        TEXT
        @config = load(text)
        @time = Time.at(1000)
      end

      def apply(packet_name, item_name, value, stored: false)
        source = @config.telemetry['TGT'][packet_name]
        source.received_time = (@time += 1)
        source.stored = stored
        source.write(item_name, value)
        @config.ontology_mappings['TGT'][packet_name][0].apply(source)
      end

      def values(packet)
        packet.decom.slice('LEVEL', 'VOLTAGE')
      end

      it "keeps the last value of each item" do
        expect(values(apply('HEALTH', 'PERCENT', 80))).to eql({ 'LEVEL' => 80, 'VOLTAGE' => nil })
        packet = apply('POWER', 'VOLTS', 12)
        expect(values(packet)).to eql({ 'LEVEL' => 80, 'VOLTAGE' => 12 })
        expect(packet.received_time).to eql @time
        expect(values(apply('POWER', 'VOLTS', 11))).to eql({ 'LEVEL' => 80, 'VOLTAGE' => 11 })
        expect(values(apply('HEALTH', 'PERCENT', 79))).to eql({ 'LEVEL' => 79, 'VOLTAGE' => 11 })
      end

      it "keeps the limits state of each item" do
        limits = @config.telemetry['TGT']['HEALTH'].get_item('PERCENT').limits
        limits.state = :RED_LOW
        apply('HEALTH', 'PERCENT', 5)
        packet = apply('POWER', 'VOLTS', 12)
        expect(packet.get_item('LEVEL').limits.state).to eql :RED_LOW
        expect(packet.get_item('VOLTAGE').limits.state).to be_nil
        limits.state = nil
        apply('HEALTH', 'PERCENT', 50)
        expect(apply('POWER', 'VOLTS', 12).get_item('LEVEL').limits.state).to be_nil
      end

      it "never fills in a live packet from a stored one" do
        apply('HEALTH', 'PERCENT', 5, stored: true)
        expect(values(apply('POWER', 'VOLTS', 12))).to eql({ 'LEVEL' => nil, 'VOLTAGE' => 12 })
        apply('HEALTH', 'PERCENT', 80)
        expect(values(apply('POWER', 'VOLTS', 9, stored: true))).to eql({ 'LEVEL' => 5, 'VOLTAGE' => 9 })
        expect(values(apply('HEALTH', 'PERCENT', 79))).to eql({ 'LEVEL' => 79, 'VOLTAGE' => 12 })
      end

      it "keeps working for a native packet when another has a bad value" do
        apply('HEALTH', 'PERCENT', 80)
        mapping = @config.ontology_mappings['TGT']['HEALTH'][0]
        mapping.add_item(mapping.packet.get_item('LEVEL'), 'PERCENT').read_conversion = double('conversion', call: 'not a number')
        expect { apply('HEALTH', 'PERCENT', 70) }.to raise_error(ArgumentError)
        expect(values(apply('POWER', 'VOLTS', 12))).to eql({ 'LEVEL' => 80, 'VOLTAGE' => 12 })
      end
    end
  end
end
