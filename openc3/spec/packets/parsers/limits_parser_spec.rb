# encoding: ascii-8bit

# Copyright 2022 Ball Aerospace & Technologies Corp.
# All Rights Reserved.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
# See LICENSE.md for more details.

# Modified by OpenC3, Inc.
# All changes Copyright 2026, OpenC3, Inc.
# All Rights Reserved
#
# This file may also be used under the terms of a commercial license
# if purchased from OpenC3, Inc.

require 'spec_helper'
require 'openc3'
require 'openc3/packets/packet_config'
require 'openc3/packets/parsers/limits_parser'
require 'tempfile'

class MyCustomLimits < OpenC3::CustomLimits
  attr_reader :args

  def initialize(*args)
    super()
    @args = args
  end

  def call(_value, _packet, _item, _limits_set)
    :GREEN
  end
end

# Custom limits which keep their own filename and params attributes
class OwnParamsCustomLimits < OpenC3::CustomLimits
  attr_reader :filename, :params

  def initialize(*args)
    super()
    @filename = 'mine'
    @params = args.map(&:to_f)
  end

  def call(_value, _packet, _item, _limits_set)
    :GREEN
  end
end

module OpenC3
  describe LimitsParser do
    describe "parse" do
      before(:all) do
        setup_system()
      end

      before(:each) do
        @pc = PacketConfig.new
      end

      it "complains if a current item is not defined" do
        tf = Tempfile.new('unittest')
        tf.puts 'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"'
        tf.puts '  LIMITS mylimits 1 ENABLED 0 10 20 30 12 18'
        tf.close
        expect { @pc.process_file(tf.path, "TGT1") }.to raise_error(ConfigParser::Error, /No current item for LIMITS/)
        tf.unlink
      end

      it "complains if there are not enough parameters" do
        tf = Tempfile.new('unittest')
        tf.puts 'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"'
        tf.puts '  ITEM myitem 0 8 UINT "Test Item"'
        tf.puts '    LIMITS DEFAULT 1 ENABLED 0 10 20 30 12'
        tf.close
        expect { @pc.process_file(tf.path, "TGT1") }.to raise_error(ConfigParser::Error, /Must give both a green low and green high/)
        tf.unlink

        tf = Tempfile.new('unittest')
        tf.puts 'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"'
        tf.puts '  ITEM myitem 0 8 UINT "Test Item"'
        tf.puts '    LIMITS DEFAULT 1 ENABLED 0 10 20'
        tf.close
        expect { @pc.process_file(tf.path, "TGT1") }.to raise_error(ConfigParser::Error, /Not enough parameters for LIMITS/)
        tf.unlink
      end

      it "complains if there are too many parameters" do
        tf = Tempfile.new('unittest')
        tf.puts 'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"'
        tf.puts '  ITEM myitem 0 8 UINT "Test Item"'
        tf.puts '    LIMITS DEFAULT 1 ENABLED 0 10 20 30 12 18 20'
        tf.close
        expect { @pc.process_file(tf.path, "TGT1") }.to raise_error(ConfigParser::Error, /Too many parameters for LIMITS/)
        tf.unlink
      end

      it "complains if applied to a command PARAMETER" do
        tf = Tempfile.new('unittest')
        tf.puts 'COMMAND tgt1 pkt1 LITTLE_ENDIAN "Packet"'
        tf.puts '  APPEND_PARAMETER item1 16 UINT 0 0 0 "Item"'
        tf.puts '    LIMITS DEFAULT 3 ENABLED 1 2 6 7 3 5'
        tf.close
        expect { @pc.process_file(tf.path, "TGT1") }.to raise_error(ConfigParser::Error, /LIMITS only applies to telemetry items/)
        tf.unlink
      end

      it "distinguishes adjacent UINT64 alarm thresholds" do
        red = 2**64 - 2
        Tempfile.create('unittest') do |file|
          file.puts 'TELEMETRY tgt1 pkt1 BIG_ENDIAN "Packet"'
          file.puts '  APPEND_ITEM count 64 UINT "Counter"'
          file.puts "    LIMITS SAFE 1 ENABLED NONE NONE #{red - 1} #{red}"
          file.flush
          @pc.process_file(file.path, "TGT1")
        end

        packet = @pc.telemetry["TGT1"]["PKT1"]
        { red - 2 => :GREEN, red - 1 => :YELLOW_HIGH, red => :RED_HIGH, red + 1 => :RED_HIGH }.each do |value, state|
          packet.buffer = [value].pack('Q>')
          packet.check_limits(:SAFE)
          expect(packet.read("COUNT")).to eq(value)
          expect(packet.get_item("COUNT").limits.state).to eq(state)
        end
      end

      it "creates limits without a DEFAULT limits set" do
        tf = Tempfile.new('unittest')
        tf.puts 'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"'
        tf.puts '  APPEND_ITEM item1 16 UINT "Item"'
        tf.puts '    LIMITS TVAC 3 ENABLED 1 2 6 7 3 5'
        tf.close
        @pc.process_file(tf.path, "TGT1")
        pkt = @pc.telemetry["TGT1"]["PKT1"]
        item = pkt.items["ITEM1"]
        expect(item.limits.values).to eql({ TVAC: [1.0, 2.0, 6.0, 7.0, 3.0, 5.0] })
        expect(item.limits.enabled).to be true
        expect(item.limits.persistence_setting).to eql 3
        expect(pkt.limits_items).to include(item)
        expect(@pc.limits_sets).to include(:TVAC)
        expect(item.as_json['limits']).to include(TVAC: { 'red_low' => 1.0, 'yellow_low' => 2.0, 'yellow_high' => 6.0, 'red_high' => 7.0, 'green_low' => 3.0, 'green_high' => 5.0 })
        expect(item.as_json['limits']).not_to have_key(:DEFAULT)
        tf.unlink
      end

      it "complains if STATES are defined" do
        tf = Tempfile.new('unittest')
        tf.puts 'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"'
        tf.puts '  APPEND_ITEM item1 16 UINT "Item"'
        tf.puts '    STATE ONE 1'
        tf.puts '    LIMITS TVAC 3 ENABLED 1 2 6 7 3 5'
        tf.close
        expect { @pc.process_file(tf.path, "TGT1") }.to raise_error(ConfigParser::Error, /Items with STATE can't define LIMITS values/)
        tf.unlink
      end

      it "sets a warning if a new limits set persistence isn't consistent with DEFAULT" do
        tf = Tempfile.new('unittest')
        tf.puts 'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"'
        tf.puts '  APPEND_ID_ITEM id 8 UINT 1 "ID"'
        tf.puts '  APPEND_ITEM item1 16 UINT "Item"'
        tf.puts '    LIMITS DEFAULT 3 ENABLED 1 2 6 7 3 5'
        tf.puts '    LIMITS TVAC 1 ENABLED 1 2 6 7 3 5'
        tf.close
        @pc.process_file(tf.path, "TGT1")
        expect(@pc.warnings[-1]).to match(/persistence setting conflict with DEFAULT/)
        tf.unlink
      end

      it "sets a warning if a new limits set enable isn't consistent with DEFAULT" do
        tf = Tempfile.new('unittest')
        tf.puts 'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"'
        tf.puts '  APPEND_ID_ITEM id 8 UINT 1 "ID"'
        tf.puts '  APPEND_ITEM item1 16 UINT "Item"'
        tf.puts '    LIMITS DEFAULT 3 ENABLED 1 2 6 7 3 5'
        tf.puts '    LIMITS TVAC 3 DISABLED 1 2 6 7 3 5'
        tf.close
        @pc.process_file(tf.path, "TGT1")
        expect(@pc.warnings[-1]).to match(/enable setting conflict with DEFAULT/)
        tf.unlink
      end

      it "records 2 warnings if a new limits set persistence and enable isn't consistent with DEFAULT" do
        tf = Tempfile.new('unittest')
        tf.puts 'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"'
        tf.puts '  APPEND_ID_ITEM id 8 UINT 1 "ID"'
        tf.puts '  APPEND_ITEM item1 16 UINT "Item"'
        tf.puts '    LIMITS DEFAULT 3 ENABLED 1 2 6 7 3 5'
        tf.puts '    LIMITS TVAC 1 DISABLED 1 2 6 7 3 5'
        tf.close
        @pc.process_file(tf.path, "TGT1")
        expect(@pc.warnings.length).to eql 2
        tf.unlink
      end

      it "complains if the second parameter isn't a number" do
        tf = Tempfile.new('unittest')
        tf.puts 'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"'
        tf.puts '  APPEND_ITEM item1 16 UINT "Item"'
        tf.puts '    LIMITS DEFAULT TRUE ENABLED 1 2 6 7 3 5'
        tf.close
        expect { @pc.process_file(tf.path, "TGT1") }.to raise_error(ConfigParser::Error, /Persistence must be an integer/)
        tf.unlink
      end

      it "complains if the third parameter isn't ENABLED or DISABLED" do
        tf = Tempfile.new('unittest')
        tf.puts 'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"'
        tf.puts '  APPEND_ITEM item1 16 UINT "Item"'
        tf.puts '    LIMITS DEFAULT 3 TRUE 1 2 6 7 3 5'
        tf.close
        expect { @pc.process_file(tf.path, "TGT1") }.to raise_error(ConfigParser::Error, /Initial LIMITS state must be ENABLED or DISABLED/)
        tf.unlink
      end

      it "complains if the fourth through ninth parameter aren't numbers'" do
        msgs = ['', '', '', '', 'red low', 'yellow low', 'yellow high', 'red high', 'green low', 'green high']
        (4..9).each do |index|
          tf = Tempfile.new('unittest')
          tf.puts 'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"'
          tf.puts '  APPEND_ITEM item1 16 UINT "Item"'
          limits = %w(LIMITS DEFAULT 3 ENABLED 1 2 6 7 3 5)
          limits[index] = 'X'
          tf.puts limits.join(' ')
          tf.close
          expect { @pc.process_file(tf.path, "TGT1") }.to raise_error(ConfigParser::Error, /Invalid #{msgs[index]} limit value/)
          tf.unlink
        end
      end

      it "complains if the 4 limits are out of order" do
        tf = Tempfile.new('unittest')
        tf.puts 'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"'
        tf.puts '  APPEND_ITEM item1 16 UINT "Item"'
        tf.puts '    LIMITS DEFAULT 3 ENABLED 2 1 3 4'
        tf.close
        expect { @pc.process_file(tf.path, "TGT1") }.to raise_error(ConfigParser::Error, /Invalid limits specified. Ensure yellow limits are within red limits./)
        tf.unlink

        tf = Tempfile.new('unittest')
        tf.puts 'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"'
        tf.puts '  APPEND_ITEM item1 16 UINT "Item"'
        tf.puts '    LIMITS DEFAULT 3 ENABLED 1 5 3 7'
        tf.close
        expect { @pc.process_file(tf.path, "TGT1") }.to raise_error(ConfigParser::Error, /Invalid limits specified. Ensure yellow limits are within red limits./)
        tf.unlink

        tf = Tempfile.new('unittest')
        tf.puts 'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"'
        tf.puts '  APPEND_ITEM item1 16 UINT "Item"'
        tf.puts '    LIMITS DEFAULT 3 ENABLED 1 2 5 4'
        tf.close
        expect { @pc.process_file(tf.path, "TGT1") }.to raise_error(ConfigParser::Error, /Invalid limits specified. Ensure yellow limits are within red limits./)
        tf.unlink

        tf = Tempfile.new('unittest')
        tf.puts 'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"'
        tf.puts '  APPEND_ITEM item1 16 UINT "Item"'
        tf.puts '    LIMITS DEFAULT 3 ENABLED 1 2 3 0'
        tf.close
        expect { @pc.process_file(tf.path, "TGT1") }.to raise_error(ConfigParser::Error, /Invalid limits specified. Ensure yellow limits are within red limits./)
        tf.unlink
      end

      it "complains if the 6 limits are out of order" do
        tf = Tempfile.new('unittest')
        tf.puts 'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"'
        tf.puts '  APPEND_ITEM item1 16 UINT "Item"'
        tf.puts '    LIMITS DEFAULT 3 ENABLED 1 2 6 7 0 5'
        tf.close
        expect { @pc.process_file(tf.path, "TGT1") }.to raise_error(ConfigParser::Error, /Invalid limits specified. Ensure green limits are within yellow limits./)
        tf.unlink

        tf = Tempfile.new('unittest')
        tf.puts 'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"'
        tf.puts '  APPEND_ITEM item1 16 UINT "Item"'
        tf.puts '    LIMITS DEFAULT 3 ENABLED 1 3 6 7 2 5'
        tf.close
        expect { @pc.process_file(tf.path, "TGT1") }.to raise_error(ConfigParser::Error, /Invalid limits specified. Ensure green limits are within yellow limits./)
        tf.unlink

        tf = Tempfile.new('unittest')
        tf.puts 'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"'
        tf.puts '  APPEND_ITEM item1 16 UINT "Item"'
        tf.puts '    LIMITS DEFAULT 3 ENABLED 1 2 6 8 3 7'
        tf.close
        expect { @pc.process_file(tf.path, "TGT1") }.to raise_error(ConfigParser::Error, /Invalid limits specified. Ensure green limits are within yellow limits./)
        tf.unlink

        tf = Tempfile.new('unittest')
        tf.puts 'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"'
        tf.puts '  APPEND_ITEM item1 16 UINT "Item"'
        tf.puts '    LIMITS DEFAULT 3 ENABLED 1 2 6 8 3 9'
        tf.close
        expect { @pc.process_file(tf.path, "TGT1") }.to raise_error(ConfigParser::Error, /Invalid limits specified. Ensure green limits are within yellow limits./)
        tf.unlink

        tf = Tempfile.new('unittest')
        tf.puts 'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"'
        tf.puts '  APPEND_ITEM item1 16 UINT "Item"'
        tf.puts '    LIMITS DEFAULT 3 ENABLED 1 2 6 8 4 3'
        tf.close
        expect { @pc.process_file(tf.path, "TGT1") }.to raise_error(ConfigParser::Error, /Invalid limits specified. Ensure green limits are within yellow limits./)
        tf.unlink
      end

      it "takes 4 limits values" do
        tf = Tempfile.new('unittest')
        tf.puts 'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"'
        tf.puts '  APPEND_ITEM item1 16 UINT "Item"'
        tf.puts '    LIMITS DEFAULT 1 ENABLED 1 2 6 7'
        tf.close
        @pc.process_file(tf.path, "TGT1")
        item = @pc.telemetry["TGT1"]["PKT1"].items["ITEM1"]
        expect(item.limits.values[:DEFAULT]).not_to be_nil
        @pc.telemetry["TGT1"]["PKT1"].buffer = "\x04\x00"
        @pc.telemetry["TGT1"]["PKT1"].enable_limits("ITEM1")
        @pc.telemetry["TGT1"]["PKT1"].check_limits
        expect(item.limits.state).to eql :GREEN
        expect(@pc.telemetry["TGT1"]["PKT1"].limits_items).to eql [item]
        tf.unlink
      end

      it "takes 6 limits values" do
        tf = Tempfile.new('unittest')
        tf.puts 'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"'
        tf.puts '  APPEND_ITEM item1 16 UINT "Item"'
        tf.puts '    LIMITS DEFAULT 1 ENABLED 1 2 6 7 3 5'
        tf.close
        @pc.process_file(tf.path, "TGT1")
        item = @pc.telemetry["TGT1"]["PKT1"].items["ITEM1"]
        expect(item.limits.values[:DEFAULT]).not_to be_nil
        @pc.telemetry["TGT1"]["PKT1"].buffer = "\x04\x00"
        @pc.telemetry["TGT1"]["PKT1"].enable_limits("ITEM1")
        @pc.telemetry["TGT1"]["PKT1"].check_limits
        expect(item.limits.state).to eql :BLUE
        expect(@pc.telemetry["TGT1"]["PKT1"].limits_items).to eql [item]
        tf.unlink
      end

      it "create multiple limits sets" do
        tf = Tempfile.new('unittest')
        tf.puts 'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"'
        tf.puts '  APPEND_ITEM item1 16 UINT "Item"'
        tf.puts '    LIMITS DEFAULT 1 ENABLED 1 2 6 7'
        tf.puts '    LIMITS TVAC 1 ENABLED 1 2 6 7'
        tf.close
        @pc.process_file(tf.path, "TGT1")
        item = @pc.telemetry["TGT1"]["PKT1"].items["ITEM1"]
        expect(item.limits.values.length).to eql 2
        expect(item.limits.values[:DEFAULT]).to_not be_nil
        expect(item.limits.values[:TVAC]).to_not be_nil
        tf.unlink
      end

      it "creates limits sets defined before DEFAULT" do
        tf = Tempfile.new('unittest')
        tf.puts 'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"'
        tf.puts '  APPEND_ITEM item1 16 UINT "Item"'
        tf.puts '    LIMITS TVAC 1 ENABLED 1 2 6 7'
        tf.puts '    LIMITS DEFAULT 1 ENABLED 0 3 5 8'
        tf.puts '  APPEND_ITEM item2 16 UINT "Item"'
        tf.puts '    LIMITS DEFAULT 1 ENABLED 1 2 6 7'
        tf.close
        @pc.process_file(tf.path, "TGT1")
        item = @pc.telemetry["TGT1"]["PKT1"].items["ITEM1"]
        expect(item.limits.values).to eql({ TVAC: [1.0, 2.0, 6.0, 7.0], DEFAULT: [0.0, 3.0, 5.0, 8.0] })
        expect(@pc.warnings.grep(/limits/)).to be_empty
        tf.unlink
      end

      it "creates multiple limits sets without DEFAULT" do
        tf = Tempfile.new('unittest')
        tf.puts 'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"'
        tf.puts '  APPEND_ITEM item1 16 UINT "Item"'
        tf.puts '    LIMITS TVAC 1 ENABLED 1 2 6 7'
        tf.puts '    LIMITS SAFE 1 ENABLED 1 2 6 7'
        tf.puts '  APPEND_ITEM item2 16 UINT "Item"'
        tf.close
        @pc.process_file(tf.path, "TGT1")
        item = @pc.telemetry["TGT1"]["PKT1"].items["ITEM1"]
        expect(item.limits.values).to eql({ TVAC: [1.0, 2.0, 6.0, 7.0], SAFE: [1.0, 2.0, 6.0, 7.0] })
        expect(@pc.warnings.grep(/limits/)).to be_empty
        tf.unlink
      end

      it "sets a warning if limits sets without DEFAULT aren't consistent" do
        tf = Tempfile.new('unittest')
        tf.puts 'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"'
        tf.puts '  APPEND_ITEM item1 16 UINT "Item"'
        tf.puts '    LIMITS TVAC 1 ENABLED 1 2 6 7'
        tf.puts '    LIMITS SAFE 2 ENABLED 1 2 6 7'
        tf.close
        @pc.process_file(tf.path, "TGT1")
        expect(@pc.warnings.grep(/limits/)).to eql ["TELEMETRY Item TGT1 PKT1 ITEM1 SAFE limits persistence setting conflict with TVAC"]
        tf.unlink
      end

      it "sets a warning if DEFAULT defined after another limits set isn't consistent" do
        tf = Tempfile.new('unittest')
        tf.puts 'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"'
        tf.puts '  APPEND_ITEM item1 16 UINT "Item"'
        tf.puts '    LIMITS TVAC 3 ENABLED 1 2 6 7'
        tf.puts '    LIMITS DEFAULT 1 ENABLED 1 2 6 7'
        tf.close
        @pc.process_file(tf.path, "TGT1")
        expect(@pc.warnings.grep(/limits/)).to eql ["TELEMETRY Item TGT1 PKT1 ITEM1 DEFAULT limits persistence setting conflict with TVAC"]
        expect(@pc.telemetry["TGT1"]["PKT1"].items["ITEM1"].limits.persistence_setting).to eql 1
        tf.unlink
      end

      it "names the previous limits set in the warning" do
        tf = Tempfile.new('unittest')
        tf.puts 'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"'
        tf.puts '  APPEND_ITEM item1 16 UINT "Item"'
        tf.puts '    LIMITS DEFAULT 1 ENABLED 1 2 6 7'
        tf.puts '    LIMITS TVAC 2 ENABLED 1 2 6 7'
        # SAFE matches DEFAULT but the persistence is now TVAC's
        tf.puts '    LIMITS SAFE 1 ENABLED 1 2 6 7'
        tf.close
        @pc.process_file(tf.path, "TGT1")
        expect(@pc.warnings.grep(/limits/)).to eql [
          "TELEMETRY Item TGT1 PKT1 ITEM1 TVAC limits persistence setting conflict with DEFAULT",
          "TELEMETRY Item TGT1 PKT1 ITEM1 SAFE limits persistence setting conflict with TVAC",
        ]
        tf.unlink
      end

      it "names a redefined limits set as the previous set" do
        tf = Tempfile.new('unittest')
        tf.puts 'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"'
        tf.puts '  APPEND_ITEM item1 16 UINT "Item"'
        tf.puts '    LIMITS DEFAULT 1 ENABLED 1 2 6 7'
        tf.puts '    LIMITS TVAC 1 ENABLED 1 2 6 7'
        tf.puts '    LIMITS DEFAULT 2 ENABLED 1 2 6 7'
        # SAFE matches TVAC but the persistence is now the redefined DEFAULT's
        tf.puts '    LIMITS SAFE 1 ENABLED 1 2 6 7'
        tf.close
        @pc.process_file(tf.path, "TGT1")
        expect(@pc.warnings.grep(/limits/)).to eql [
          "TELEMETRY Item TGT1 PKT1 ITEM1 DEFAULT limits persistence setting conflict with TVAC",
          "TELEMETRY Item TGT1 PKT1 ITEM1 SAFE limits persistence setting conflict with DEFAULT",
        ]
        tf.unlink
      end

      context "with undefined limits" do
        def parse_limits(*limits)
          tf = Tempfile.new('unittest')
          tf.puts 'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"'
          tf.puts '  APPEND_ITEM item1 16 INT "Item"'
          limits.each { |line| tf.puts "    LIMITS #{line}" }
          tf.close
          @pc.process_file(tf.path, "TGT1")
          @pc.telemetry["TGT1"]["PKT1"].items["ITEM1"]
        ensure
          tf.unlink
        end

        it "accepts nil, null, and none in any case for the red and yellow limits" do
          %w(nil NIL null Null none NONE None).each do |word|
            @pc = PacketConfig.new
            item = parse_limits("DEFAULT 1 ENABLED #{word} 10 90 #{word}")
            expect(item.limits.values[:DEFAULT]).to eql [nil, 10.0, 90.0, nil]
          end
        end

        it "allows only high or only low limits" do
          item = parse_limits("DEFAULT 1 ENABLED NONE NONE 90 100", "LOW 1 ENABLED 0 10 NONE NONE")
          expect(item.limits.values[:DEFAULT]).to eql [nil, nil, 90.0, 100.0]
          expect(item.limits.values[:LOW]).to eql [0.0, 10.0, nil, nil]
        end

        it "preserves large negative and green limits" do
          high = 2**53 + 1
          item = parse_limits("DEFAULT 1 ENABLED #{-high - 2} #{-high} NONE NONE 1.5 #{high}")
          expect(item.limits.values[:DEFAULT]).to eql [-high - 2, -high, nil, nil, 1.5, high]
        end

        it "allows green limits with undefined red limits" do
          item = parse_limits("DEFAULT 1 ENABLED NONE 10 90 NONE 40 60")
          expect(item.limits.values[:DEFAULT]).to eql [nil, 10.0, 90.0, nil, 40.0, 60.0]

          @pc = PacketConfig.new
          item = parse_limits("DEFAULT 1 ENABLED NONE NONE 90 NONE 40 60")
          expect(item.limits.values[:DEFAULT]).to eql [nil, nil, 90.0, nil, 40.0, 60.0]
        end

        it "checks the limits state" do
          item = parse_limits("DEFAULT 1 ENABLED NONE 10 90 NONE")
          packet = @pc.telemetry["TGT1"]["PKT1"]
          packet.enable_limits("ITEM1")
          { -1000 => :YELLOW_LOW, 50 => :GREEN, 1000 => :YELLOW_HIGH }.each do |value, state|
            packet.write("ITEM1", value)
            packet.check_limits(:DEFAULT, true)
            expect(item.limits.state).to eql state
          end
        end

        it "complains if all the red and yellow limits are undefined" do
          expect { parse_limits("DEFAULT 1 ENABLED NONE NONE NONE NONE") }.to raise_error(ConfigParser::Error, /At least one red or yellow limit must be defined/)
          @pc = PacketConfig.new
          expect { parse_limits("DEFAULT 1 ENABLED NONE NONE NONE NONE 1 2") }.to raise_error(ConfigParser::Error, /At least one red or yellow limit must be defined/)
        end

        it "complains if the defined limits are out of order" do
          ["NONE 5 3 NONE", "5 NONE NONE 3", "5 NONE NONE 5", "NONE NONE 5 4", "2 1 NONE NONE", "NONE 5 NONE 3", "5 NONE 3 NONE"].each do |values|
            @pc = PacketConfig.new
            expect { parse_limits("DEFAULT 1 ENABLED #{values}") }.to raise_error(ConfigParser::Error, /Ensure yellow limits are within red limits/), values
          end
        end

        it "complains if the green limits are outside the defined limits" do
          ["NONE 10 90 NONE 5 60", "NONE 10 90 NONE 40 95", "0 NONE NONE 100 -1 50", "NONE NONE 90 NONE 40 95"].each do |values|
            @pc = PacketConfig.new
            expect { parse_limits("DEFAULT 1 ENABLED #{values}") }.to raise_error(ConfigParser::Error, /Ensure green limits are within yellow limits/), values
          end
        end

        it "round trips undefined limits through to_config" do
          item = parse_limits("DEFAULT 1 ENABLED NONE 10 90 NONE", "HIGH 1 ENABLED NONE NONE 90 100 40 60")
          config = item.to_config(:TELEMETRY, :BIG_ENDIAN)
          expect(config).to include("LIMITS DEFAULT 1 ENABLED NONE 10.0 90.0 NONE\n")
          expect(config).to include("LIMITS HIGH 1 ENABLED NONE NONE 90.0 100.0 40.0 60.0\n")
          expect(item.as_json['limits'][:DEFAULT]).to eql({ 'red_low' => nil, 'yellow_low' => 10.0, 'yellow_high' => 90.0, 'red_high' => nil })

          @pc = PacketConfig.new
          reparsed = parse_limits(*config.lines.grep(/LIMITS/).map { |line| line.strip.delete_prefix('LIMITS ') })
          expect(reparsed.limits.values).to eql item.limits.values
        end
      end

      context "with change limits" do
        def parse_limits(item_def, *limits_lines)
          tf = nil
          tf = Tempfile.new('unittest')
          tf.puts 'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"'
          tf.puts "  #{item_def}"
          limits_lines.each { |line| tf.puts "    #{line}" }
          tf.close
          @pc.process_file(tf.path, "TGT1")
          @pc.telemetry["TGT1"]["PKT1"].items["ITEM1"]
        ensure
          tf&.unlink
        end

        it "creates SEQUENCE, CHANGE, and STATIC limits" do
          %w(SEQUENCE CHANGE STATIC).each do |type|
            @pc = PacketConfig.new
            item = parse_limits('APPEND_ITEM item1 16 UINT "Item"', "LIMITS DEFAULT 2 DISABLED #{type.downcase} yellow")
            expect(item.limits.change_type).to eql type.to_sym
            expect(item.limits.change_color).to eql :YELLOW
            expect(item.limits.values).to be_nil
            expect(item.limits.enabled).to be false
            expect(item.limits.persistence_setting).to eql 2
            expect(@pc.telemetry["TGT1"]["PKT1"].limits_items).to include(item)
          end
        end

        it "keeps persistence above 1 without warning" do
          %w(SEQUENCE CHANGE STATIC).each do |type|
            @pc = PacketConfig.new
            item = parse_limits('APPEND_ITEM item1 16 UINT "Item"', "LIMITS DEFAULT 3 ENABLED #{type} RED")
            expect(item.limits.persistence_setting).to eql 3
            expect(@pc.warnings).to_not include(/persistence/)
          end
        end

        it "allows CHANGE and STATIC on STRING items" do
          item = parse_limits('APPEND_ITEM item1 64 STRING "Item"', 'LIMITS DEFAULT 1 ENABLED STATIC RED')
          expect(item.limits.change_type).to eql :STATIC
        end

        it "complains about SEQUENCE on non-numeric or array items" do
          expect { parse_limits('APPEND_ITEM item1 64 STRING "Item"', 'LIMITS DEFAULT 1 ENABLED SEQUENCE RED') }.to \
            raise_error(ConfigParser::Error, /SEQUENCE limits can only be applied to INT, UINT, FLOAT, or DERIVED items/)
          expect { parse_limits('APPEND_ARRAY_ITEM item1 8 UINT 64 "Item"', 'LIMITS DEFAULT 1 ENABLED SEQUENCE RED') }.to \
            raise_error(ConfigParser::Error, /SEQUENCE limits can't be applied to array items/)
        end

        it "complains about invalid colors" do
          expect { parse_limits('APPEND_ITEM item1 16 UINT "Item"', 'LIMITS DEFAULT 1 ENABLED SEQUENCE GREEN') }.to \
            raise_error(ConfigParser::Error, /SEQUENCE limits color must be RED or YELLOW/)
        end

        it "complains about the wrong number of parameters" do
          expect { parse_limits('APPEND_ITEM item1 16 UINT "Item"', 'LIMITS DEFAULT 1 ENABLED SEQUENCE') }.to \
            raise_error(ConfigParser::Error, /Not enough parameters for LIMITS/)
          expect { parse_limits('APPEND_ITEM item1 16 UINT "Item"', 'LIMITS DEFAULT 1 ENABLED SEQUENCE RED 5 6') }.to \
            raise_error(ConfigParser::Error, /Too many parameters for LIMITS/)
        end

        it "defaults the SEQUENCE step to 1" do
          item = parse_limits('APPEND_ITEM item1 16 UINT "Item"', 'LIMITS DEFAULT 1 ENABLED SEQUENCE RED')
          expect(item.limits.sequence_step).to eql 1
          expect(item.to_config(:TELEMETRY, :BIG_ENDIAN)).to include("LIMITS DEFAULT 1 ENABLED SEQUENCE RED\n")
          expect(item.as_json['limits']['DEFAULT']).to eql({ 'change_type' => 'SEQUENCE', 'change_color' => 'RED', 'sequence_step' => 1 })
        end

        it "creates SEQUENCE limits with a step" do
          item = parse_limits('APPEND_ITEM item1 16 INT "Item"', 'LIMITS DEFAULT 1 ENABLED SEQUENCE RED -2')
          expect(item.limits.sequence_step).to eql(-2)
          expect(item.to_config(:TELEMETRY, :BIG_ENDIAN)).to include("LIMITS DEFAULT 1 ENABLED SEQUENCE RED -2\n")
          expect(item.as_json['limits']['DEFAULT']['sequence_step']).to eql(-2)
          expect(PacketItemLimits.from_json(item.limits.as_json).sequence_step).to eql(-2)
        end

        it "complains about invalid SEQUENCE steps" do
          expect { parse_limits('APPEND_ITEM item1 16 UINT "Item"', 'LIMITS DEFAULT 1 ENABLED SEQUENCE RED 1.5') }.to \
            raise_error(ConfigParser::Error, /SEQUENCE step must be an integer/)
          expect { parse_limits('APPEND_ITEM item1 16 UINT "Item"', 'LIMITS DEFAULT 1 ENABLED SEQUENCE RED 0') }.to \
            raise_error(ConfigParser::Error, /SEQUENCE step can't be zero/)
          expect { parse_limits('APPEND_ITEM item1 16 UINT "Item"', 'LIMITS DEFAULT 1 ENABLED SEQUENCE RED 0x10') }.to \
            raise_error(ConfigParser::Error, /SEQUENCE step must be an integer/)
        end

        it "parses a zero-prefixed SEQUENCE step as decimal" do
          item = parse_limits('APPEND_ITEM item1 16 UINT "Item"', 'LIMITS DEFAULT 1 ENABLED SEQUENCE RED 010')
          expect(item.limits.sequence_step).to eql 10
        end

        it "complains about a step on CHANGE and STATIC" do
          %w(CHANGE STATIC).each do |type|
            expect { parse_limits('APPEND_ITEM item1 16 UINT "Item"', "LIMITS DEFAULT 1 ENABLED #{type} RED 2") }.to \
              raise_error(ConfigParser::Error, /Only SEQUENCE limits take a step parameter/)
          end
        end

        it "complains if not in the DEFAULT limits set" do
          expect { parse_limits('APPEND_ITEM item1 16 UINT "Item"', 'LIMITS TVAC 1 ENABLED SEQUENCE RED') }.to \
            raise_error(ConfigParser::Error, /SEQUENCE limits can only be defined in the DEFAULT limits set/)
        end

        it "complains if combined with numeric limits" do
          expect { parse_limits('APPEND_ITEM item1 16 UINT "Item"', 'LIMITS DEFAULT 1 ENABLED 1 2 6 7', 'LIMITS DEFAULT 1 ENABLED CHANGE RED') }.to \
            raise_error(ConfigParser::Error, /already has LIMITS defined/)
          expect { parse_limits('APPEND_ITEM item1 16 UINT "Item"', 'LIMITS DEFAULT 1 ENABLED CHANGE RED', 'LIMITS TVAC 1 ENABLED 1 2 6 7') }.to \
            raise_error(ConfigParser::Error, /already has CHANGE limits and can't also define numeric LIMITS/)
        end

        it "complains if combined with STATE" do
          expect { parse_limits('APPEND_ITEM item1 16 UINT "Item"', 'LIMITS DEFAULT 1 ENABLED CHANGE RED', 'STATE ON 1') }.to \
            raise_error(ConfigParser::Error, /Items with LIMITS can't define STATE/)
        end

        it "round trips through to_config and as_json" do
          item = parse_limits('APPEND_ITEM item1 16 UINT "Item"', 'LIMITS DEFAULT 3 ENABLED CHANGE RED')
          expect(item.to_config(:TELEMETRY, :BIG_ENDIAN)).to include("LIMITS DEFAULT 3 ENABLED CHANGE RED\n")
          json = item.as_json
          expect(json['limits']['enabled']).to be true
          expect(json['limits']['persistence_setting']).to eql 3
          expect(json['limits']['DEFAULT']).to eql({ 'change_type' => 'CHANGE', 'change_color' => 'RED' })
        end
      end

      context "with STATE" do
        GNC_MODE = [
          'APPEND_ITEM GNC_MODE 8 UINT "GNC System Internal Mode"',
          '  STATE STANDBY 1 BLUE',
          '  STATE IDLE 2 GREEN',
          '  STATE ATTITUDE_HOLD 3 YELLOW',
          '  STATE MVT_BURN 4 RED',
          '  STATE RCS_OPS 5 RED',
          '  STATE RESERVED ANY',
        ]

        def parse_item(*lines, cmd_or_tlm: 'TELEMETRY')
          tf = Tempfile.new('unittest')
          tf.puts "#{cmd_or_tlm} tgt1 pkt1 LITTLE_ENDIAN \"Packet\""
          lines.each { |line| tf.puts "  #{line}" }
          tf.close
          @pc.process_file(tf.path, "TGT1")
          packets = cmd_or_tlm == 'TELEMETRY' ? @pc.telemetry : @pc.commands
          packets["TGT1"]["PKT1"].items.values.last
        ensure
          tf&.unlink
        end

        it "defines state colors in limits sets" do
          item = parse_item(*GNC_MODE,
                            '  LIMITS STATION_KEEPING 1 ENABLED',
                            '    LIMITS_STATE STANDBY RED',
                            '    LIMITS_STATE idle RED',
                            '  LIMITS THRUSTER_MANEUVER 1 ENABLED',
                            '    LIMITS_STATE STANDBY YELLOW',
                            '    LIMITS_STATE IDLE YELLOW',
                            '    LIMITS_STATE MVT_BURN GREEN',
                            '    LIMITS_STATE RCS_OPS yellow')
          expect(item.state_colors).to eql({ "STANDBY" => :BLUE, "IDLE" => :GREEN, "ATTITUDE_HOLD" => :YELLOW, "MVT_BURN" => :RED, "RCS_OPS" => :RED })
          expected = {
            STATION_KEEPING: { "STANDBY" => :RED, "IDLE" => :RED },
            THRUSTER_MANEUVER: { "STANDBY" => :YELLOW, "IDLE" => :YELLOW, "MVT_BURN" => :GREEN, "RCS_OPS" => :YELLOW },
          }
          expect(item.limits.state_colors).to eql expected
          expect(item.limits.enabled).to be true
          expect(item.limits.persistence_setting).to eql 1
          expect(@pc.limits_sets).to include(:STATION_KEEPING, :THRUSTER_MANEUVER)
          expect(@pc.warnings.grep(/conflict/)).to be_empty
          expect(@pc.telemetry["TGT1"]["PKT1"].limits_items).to include(item)
        end

        it "overrides the STATE colors with LIMITS_STATE in the DEFAULT set" do
          item = parse_item(*GNC_MODE,
                            '  LIMITS DEFAULT 1 DISABLED',
                            '    LIMITS_STATE IDLE YELLOW',
                            '    LIMITS_STATE RESERVED RED')
          expect(item.state_colors["IDLE"]).to eql :YELLOW
          expect(item.state_colors["RESERVED"]).to eql :RED
          expect(item.limits.state_colors).to eql({ DEFAULT: {} })
          expect(item.limits.enabled).to be false
        end

        it "keeps limits disabled when a STATE color follows LIMITS DISABLED" do
          item = parse_item('APPEND_ITEM ITEM1 8 UINT "Item"',
                            '  STATE ON 1',
                            '  LIMITS DEFAULT 1 DISABLED',
                            '  STATE OFF 0 RED')
          expect(item.state_colors).to eql({ "OFF" => :RED })
          expect(item.limits.enabled).to be false
        end

        it "checks items whose only state colors are in a limits set" do
          item = parse_item('APPEND_ITEM ITEM1 8 UINT "Item"',
                            '  STATE ON 1',
                            '  STATE OFF 0',
                            '  LIMITS TVAC 1 ENABLED',
                            '    LIMITS_STATE ON RED')
          expect(item.state_colors).to be_nil
          expect(item.limits.enabled).to be true
          expect(@pc.telemetry["TGT1"]["PKT1"].limits_items).to include(item)
        end

        it "warns if the limits sets have different persistence or enabled settings" do
          parse_item(*GNC_MODE, '  LIMITS STATION_KEEPING 1 ENABLED', '  LIMITS THRUSTER_MANEUVER 3 DISABLED')
          expect(@pc.warnings).to include(
            "TELEMETRY Item TGT1 PKT1 GNC_MODE THRUSTER_MANEUVER limits enable setting conflict with STATION_KEEPING",
            "TELEMETRY Item TGT1 PKT1 GNC_MODE THRUSTER_MANEUVER limits persistence setting conflict with STATION_KEEPING"
          )
        end

        it "names the most recently defined limits set in setting conflict warnings" do
          parse_item(*GNC_MODE, '  LIMITS TVAC 3 ENABLED', '  LIMITS SAFE 1 ENABLED', '  LIMITS SURVIVAL 1 ENABLED',
                     '  LIMITS TVAC 3 ENABLED', '  LIMITS SAFE 1 ENABLED')
          expect(@pc.warnings.grep(/conflict/)).to eql [
            "TELEMETRY Item TGT1 PKT1 GNC_MODE TVAC limits persistence setting conflict with DEFAULT",
            "TELEMETRY Item TGT1 PKT1 GNC_MODE SAFE limits persistence setting conflict with TVAC",
            "TELEMETRY Item TGT1 PKT1 GNC_MODE TVAC limits persistence setting conflict with SURVIVAL",
            # TVAC was redefined after SURVIVAL so it's the previous set
            "TELEMETRY Item TGT1 PKT1 GNC_MODE SAFE limits persistence setting conflict with TVAC",
          ]
        end

        # Colors on the STATE keywords make the DEFAULT set, with persistence 1 and limits enabled
        it "warns if a limits set doesn't match the DEFAULT set from the STATE colors" do
          parse_item(*GNC_MODE, '  LIMITS TVAC 3 ENABLED')
          expect(@pc.warnings.grep(/conflict/)).to eql ["TELEMETRY Item TGT1 PKT1 GNC_MODE TVAC limits persistence setting conflict with DEFAULT"]
          @pc = PacketConfig.new
          parse_item(*GNC_MODE, '  LIMITS TVAC 1 DISABLED')
          expect(@pc.warnings.grep(/conflict/)).to eql ["TELEMETRY Item TGT1 PKT1 GNC_MODE TVAC limits enable setting conflict with DEFAULT"]
        end

        it "doesn't warn about a DEFAULT set when the STATE keywords have no colors" do
          parse_item('APPEND_ITEM ITEM1 8 UINT "Item"', '  STATE ON 1', '  STATE OFF 0', '  LIMITS TVAC 3 ENABLED', '    LIMITS_STATE ON RED')
          expect(@pc.warnings.grep(/conflict/)).to be_empty
        end

        it "complains about limits values" do
          expect { parse_item(*GNC_MODE, '  LIMITS DEFAULT 1 ENABLED 1 2 3 4') }.to \
            raise_error(ConfigParser::Error, /Items with STATE can't define LIMITS values/)
        end

        it "complains about bad parameters" do
          expect { parse_item(*GNC_MODE, '  LIMITS DEFAULT 1') }.to raise_error(ConfigParser::Error, /Not enough parameters for LIMITS/)
          expect { parse_item(*GNC_MODE, '  LIMITS DEFAULT X ENABLED') }.to raise_error(ConfigParser::Error, /Persistence must be an integer/)
          expect { parse_item(*GNC_MODE, '  LIMITS DEFAULT 1 MAYBE') }.to raise_error(ConfigParser::Error, /Initial LIMITS state must be ENABLED or DISABLED/)
        end

        it "complains about LIMITS without values on an item without STATE" do
          expect { parse_item('APPEND_ITEM ITEM1 8 UINT "Item"', '  LIMITS DEFAULT 1 ENABLED') }.to \
            raise_error(ConfigParser::Error, /LIMITS without limits values is only allowed on items with STATE/)
        end

        it "complains about LIMITS_STATE without a LIMITS before it" do
          expect { parse_item(*GNC_MODE, '  LIMITS_STATE IDLE RED') }.to \
            raise_error(ConfigParser::Error, /LIMITS_STATE must follow a LIMITS keyword on an item with STATE/)
          # The LIMITS on the previous item doesn't apply
          expect { parse_item(*GNC_MODE, '  LIMITS TVAC 1 ENABLED', 'APPEND_ITEM ITEM2 8 UINT "Item"', '  STATE ON 1', '  LIMITS_STATE ON RED') }.to \
            raise_error(ConfigParser::Error, /LIMITS_STATE must follow a LIMITS keyword on an item with STATE/)
          expect { parse_item('APPEND_ITEM ITEM1 8 UINT "Item"', '  LIMITS DEFAULT 1 ENABLED 1 2 3 4', '  LIMITS_STATE ON RED') }.to \
            raise_error(ConfigParser::Error, /LIMITS_STATE must follow a LIMITS keyword on an item with STATE/)
        end

        it "complains about bad LIMITS_STATE parameters" do
          expect { parse_item(*GNC_MODE, '  LIMITS TVAC 1 ENABLED', '    LIMITS_STATE IDLE') }.to \
            raise_error(ConfigParser::Error, /Not enough parameters for LIMITS_STATE/)
          expect { parse_item(*GNC_MODE, '  LIMITS TVAC 1 ENABLED', '    LIMITS_STATE NOPE RED') }.to \
            raise_error(ConfigParser::Error, /State 'NOPE' does not exist for item GNC_MODE/)
          expect { parse_item(*GNC_MODE, '  LIMITS TVAC 1 ENABLED', '    LIMITS_STATE IDLE PURPLE') }.to \
            raise_error(ConfigParser::Error, /Invalid state color 'PURPLE'. Must be one of GREEN, YELLOW, RED, BLUE/)
          expect { parse_item('APPEND_PARAMETER ITEM1 8 UINT 0 2 0 "Item"', '  STATE ON 1', '  LIMITS_STATE ON RED', cmd_or_tlm: 'COMMAND') }.to \
            raise_error(ConfigParser::Error, /LIMITS_STATE only applies to telemetry items/)
        end

        it "round trips through to_config and as_json" do
          item = parse_item(*GNC_MODE,
                            '  LIMITS DEFAULT 2 ENABLED',
                            '  LIMITS STATION_KEEPING 2 ENABLED',
                            '    LIMITS_STATE STANDBY RED',
                            '    LIMITS_STATE "IDLE" RED')
          config = item.to_config(:TELEMETRY, :LITTLE_ENDIAN)
          expect(config).to include("    STATE STANDBY 1 BLUE\n")
          expect(config).to include("    LIMITS DEFAULT 2 ENABLED\n    LIMITS STATION_KEEPING 2 ENABLED\n      LIMITS_STATE STANDBY RED\n      LIMITS_STATE IDLE RED\n")

          json = item.as_json
          expect(json['states']['STANDBY']['color']).to eql 'BLUE'
          expected = {
            'enabled' => true,
            'persistence_setting' => 2,
            STATION_KEEPING: { 'state_colors' => { 'STANDBY' => 'RED', 'IDLE' => 'RED' } },
          }
          expect(json['limits']).to eql expected

          @pc = PacketConfig.new
          reparsed = parse_item(*config.lines.map(&:strip))
          expect(reparsed.state_colors).to eql item.state_colors
          expect(reparsed.limits.state_colors).to eql item.limits.state_colors
          expect(reparsed.limits.persistence_setting).to eql 2
        end
      end

      context "with custom limits" do
        def parse_limits(*limits_lines, language: 'ruby', cmd_or_tlm: 'TELEMETRY')
          tf = nil
          tf = Tempfile.new('unittest')
          tf.puts "#{cmd_or_tlm} tgt1 pkt1 LITTLE_ENDIAN \"Packet\""
          if cmd_or_tlm == 'COMMAND'
            tf.puts '  APPEND_PARAMETER item1 16 UINT 0 0 0 "Item"'
          else
            tf.puts '  APPEND_ITEM item1 16 UINT "Item"'
          end
          limits_lines.each { |line| tf.puts "    #{line}" }
          tf.close
          @pc.process_file(tf.path, "TGT1", language)
          @pc.telemetry["TGT1"]["PKT1"].items["ITEM1"]
        ensure
          tf&.unlink
        end

        it "creates custom limits for the limits set" do
          item = parse_limits('LIMITS TVAC 2 DISABLED CUSTOM my_custom_limits.rb 1 2')
          custom = item.limits.custom[:TVAC]
          expect(custom).to be_a MyCustomLimits
          expect(custom.args).to eql ['1', '2']
          expect(item.limits.custom_filename(:TVAC)).to eql 'my_custom_limits.rb'
          expect(item.limits.custom_params(:TVAC)).to eql ['1', '2']
          expect(item.limits.values).to be_nil
          expect(item.limits.persistence_setting).to eql 2
          expect(item.limits.enabled).to be false
          expect(@pc.telemetry["TGT1"]["PKT1"].limits_items).to include(item)
          expect(@pc.limits_sets).to include(:TVAC)
        end

        it "creates custom limits without parameters" do
          item = parse_limits('LIMITS DEFAULT 1 ENABLED CUSTOM MY_CUSTOM_LIMITS.RB')
          expect(item.limits.custom_params(:DEFAULT)).to eql []
          expect(item.limits.enabled).to be true
        end

        it "creates a PythonProxy for python targets" do
          item = parse_limits('LIMITS DEFAULT 1 ENABLED CUSTOM my_custom_limits.py 5', language: 'python')
          custom = item.limits.custom[:DEFAULT]
          expect(custom).to be_a PythonProxy
          expect(item.limits.custom_filename(:DEFAULT)).to eql 'my_custom_limits.py'
          expect(item.limits.custom_params(:DEFAULT)).to eql ['5']
        end

        it "leaves the custom limits class's own filename and params alone" do
          item = parse_limits('LIMITS TVAC 1 ENABLED CUSTOM own_params_custom_limits.rb 1 2')
          custom = item.limits.custom[:TVAC]
          expect(custom.filename).to eql 'mine'
          expect(custom.params).to eql [1.0, 2.0]
          expect(item.limits.custom_filename(:TVAC)).to eql 'own_params_custom_limits.rb'
          expect(item.limits.custom_params(:TVAC)).to eql ['1', '2']
          expect(item.to_config(:TELEMETRY, :BIG_ENDIAN)).to include("LIMITS TVAC 1 ENABLED CUSTOM own_params_custom_limits.rb 1 2\n")
        end

        it "keeps numeric and custom limits in different limits sets" do
          item = parse_limits('LIMITS DEFAULT 1 ENABLED 1 2 6 7', 'LIMITS TVAC 1 ENABLED CUSTOM my_custom_limits.rb')
          expect(item.limits.values).to eql({ DEFAULT: [1.0, 2.0, 6.0, 7.0] })
          expect(item.limits.custom.keys).to eql [:TVAC]
          expect(@pc.warnings.grep(/limits/)).to be_empty
        end

        it "replaces numeric limits in the same limits set with a warning" do
          item = parse_limits('LIMITS DEFAULT 1 ENABLED 1 2 6 7', 'LIMITS DEFAULT 1 ENABLED CUSTOM my_custom_limits.rb')
          expect(item.limits.values).to be_nil
          expect(item.limits.custom.keys).to eql [:DEFAULT]
          expect(@pc.warnings).to include(/DEFAULT custom limits replace numeric limits/)
        end

        it "ignores numeric limits after custom limits in the same limits set with a warning" do
          item = parse_limits('LIMITS TVAC 1 ENABLED CUSTOM my_custom_limits.rb', 'LIMITS TVAC 1 ENABLED 1 2 6 7', 'LIMITS DEFAULT 1 ENABLED 1 2 6 7')
          expect(item.limits.values).to eql({ DEFAULT: [1.0, 2.0, 6.0, 7.0] })
          expect(item.limits.custom.keys).to eql [:TVAC]
          expect(@pc.warnings).to include(/TVAC numeric limits ignored because custom limits are defined/)
        end

        it "warns if the enabled or persistence settings conflict with another limits set" do
          parse_limits('LIMITS DEFAULT 1 ENABLED 1 2 6 7', 'LIMITS TVAC 3 DISABLED CUSTOM my_custom_limits.rb')
          expect(@pc.warnings).to include(/TVAC limits enable setting conflict with DEFAULT/)
          expect(@pc.warnings).to include(/TVAC limits persistence setting conflict with DEFAULT/)
        end

        it "complains if combined with change limits" do
          expect { parse_limits('LIMITS DEFAULT 1 ENABLED CHANGE RED', 'LIMITS TVAC 1 ENABLED CUSTOM my_custom_limits.rb') }.to \
            raise_error(ConfigParser::Error, /already has CHANGE limits and can't also define custom LIMITS/)
          @pc = PacketConfig.new
          expect { parse_limits('LIMITS TVAC 1 ENABLED CUSTOM my_custom_limits.rb', 'LIMITS DEFAULT 1 ENABLED CHANGE RED') }.to \
            raise_error(ConfigParser::Error, /already has LIMITS defined/)
        end

        it "complains if applied to a command" do
          expect { parse_limits('LIMITS DEFAULT 1 ENABLED CUSTOM my_custom_limits.rb', cmd_or_tlm: 'COMMAND') }.to \
            raise_error(ConfigParser::Error, /LIMITS only applies to telemetry items/)
        end

        it "writes custom limits in to_config and as_json" do
          item = parse_limits('LIMITS DEFAULT 2 ENABLED 1 2 6 7', 'LIMITS TVAC 2 ENABLED CUSTOM my_custom_limits.rb 1 "a b"')
          config = item.to_config(:TELEMETRY, :BIG_ENDIAN)
          expect(config).to include("LIMITS DEFAULT 2 ENABLED 1.0 2.0 6.0 7.0\n")
          expect(config).to include("LIMITS TVAC 2 ENABLED CUSTOM my_custom_limits.rb 1 \"a b\"\n")
          json = item.as_json
          expect(json['limits']['enabled']).to be true
          expect(json['limits']['persistence_setting']).to eql 2
          expect(json['limits'][:TVAC]).to eql({ 'custom' => 'MyCustomLimits', 'filename' => 'my_custom_limits.rb', 'params' => ['1', 'a b'] })
          expect(json['limits'][:DEFAULT]).to eql({ 'red_low' => 1.0, 'yellow_low' => 2.0, 'yellow_high' => 6.0, 'red_high' => 7.0 })

          @pc = PacketConfig.new
          reparsed = parse_limits(*config.lines.grep(/LIMITS/).map(&:strip))
          expect(reparsed.limits.values).to eql item.limits.values
          expect(reparsed.limits.custom_filename(:TVAC)).to eql 'my_custom_limits.rb'
          expect(reparsed.limits.custom_params(:TVAC)).to eql ['1', 'a b']
          expect(reparsed.limits.persistence_setting).to eql 2
          expect(reparsed.limits.enabled).to be true
        end

        it "writes custom-only limits in as_json" do
          item = parse_limits('LIMITS DEFAULT 3 DISABLED CUSTOM my_custom_limits.rb')
          json = item.as_json
          expect(json['limits']['enabled']).to be false
          expect(json['limits']['persistence_setting']).to eql 3
          expect(json['limits'][:DEFAULT]['custom']).to eql 'MyCustomLimits'
          expect(item.to_config(:TELEMETRY, :BIG_ENDIAN)).to include("LIMITS DEFAULT 3 DISABLED CUSTOM my_custom_limits.rb\n")
        end

        it "accepts a lower case custom keyword" do
          item = parse_limits('LIMITS TVAC 1 ENABLED custom my_custom_limits.rb')
          expect(item.limits.custom[:TVAC]).to be_a MyCustomLimits
        end

        it "complains if CUSTOM has no filename" do
          expect { parse_limits('LIMITS TVAC 1 ENABLED CUSTOM') }.to \
            raise_error(ConfigParser::Error, /Not enough parameters for LIMITS/)
        end

        it "doesn't treat a filename without CUSTOM as custom limits" do
          expect { parse_limits('LIMITS TVAC 1 ENABLED my_custom_limits.rb') }.to \
            raise_error(ConfigParser::Error, /Not enough parameters for LIMITS/)
        end

        it "writes parameters which start with # or are empty so they parse again" do
          item = parse_limits('LIMITS TVAC 1 ENABLED CUSTOM my_custom_limits.rb "#" "" 5')
          expect(item.limits.custom[:TVAC].args).to eql ['#', '', '5']
          config = item.to_config(:TELEMETRY, :BIG_ENDIAN)
          expect(config).to include("LIMITS TVAC 1 ENABLED CUSTOM my_custom_limits.rb \"#\" \"\" 5\n")
          @pc = PacketConfig.new
          reparsed = parse_limits(*config.lines.grep(/LIMITS/).map(&:strip))
          expect(reparsed.limits.custom[:TVAC].args).to eql ['#', '', '5']
        end

        it "writes parameters with tabs or quotes so they parse again" do
          item = parse_limits("LIMITS TVAC 1 ENABLED CUSTOM my_custom_limits.rb \"a\tb\" '\"sensor\"' \"'x' y\" it's")
          args = ["a\tb", '"sensor"', "'x' y", "it's"]
          expect(item.limits.custom[:TVAC].args).to eql args
          config = item.to_config(:TELEMETRY, :BIG_ENDIAN)
          expect(config).to include("CUSTOM my_custom_limits.rb \"a\tb\" '\"sensor\"' \"'x' y\" it's\n")
          @pc = PacketConfig.new
          reparsed = parse_limits(*config.lines.grep(/LIMITS/).map(&:strip))
          expect(reparsed.limits.custom[:TVAC].args).to eql args
        end

        it "writes a filename with spaces so it parses again" do
          item = parse_limits('LIMITS TVAC 1 ENABLED CUSTOM "limits helpers/my_custom_limits.rb" 5')
          expect(item.limits.custom_filename(:TVAC)).to eql 'limits helpers/my_custom_limits.rb'
          config = item.to_config(:TELEMETRY, :BIG_ENDIAN)
          expect(config).to include("CUSTOM \"limits helpers/my_custom_limits.rb\" 5\n")
          @pc = PacketConfig.new
          reparsed = parse_limits(*config.lines.grep(/LIMITS/).map(&:strip))
          expect(reparsed.limits.custom_filename(:TVAC)).to eql 'limits helpers/my_custom_limits.rb'
          expect(reparsed.limits.custom_params(:TVAC)).to eql ['5']
        end

        it "writes a limits set name with spaces so it parses again" do
          item = parse_limits('LIMITS "THERMAL VAC" 1 ENABLED CUSTOM my_custom_limits.rb 5')
          config = item.to_config(:TELEMETRY, :BIG_ENDIAN)
          expect(config).to include("LIMITS \"THERMAL VAC\" 1 ENABLED CUSTOM my_custom_limits.rb 5\n")
          @pc = PacketConfig.new
          reparsed = parse_limits(*config.lines.grep(/LIMITS/).map(&:strip))
          expect(reparsed.limits.custom.keys).to eql [:"THERMAL VAC"]
        end

        it "complains if the class can't be loaded" do
          expect { parse_limits('LIMITS DEFAULT 1 ENABLED CUSTOM does_not_exist_limits.rb') }.to \
            raise_error(ConfigParser::Error, /does_not_exist_limits/)
        end
      end
    end
  end
end
