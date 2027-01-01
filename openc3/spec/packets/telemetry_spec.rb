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
require 'openc3/packets/telemetry'
require 'tempfile'

module OpenC3
  describe Telemetry, no_ext: true do
    describe "initialize" do
      it "has no warnings" do
        expect(Telemetry.new(PacketConfig.new).warnings).to be_empty
      end
    end

    before(:all) do
      ConfigParser.message_callback = nil
      ConfigParser.progress_callback = nil
      setup_system()
    end

    before(:each) do
      tf = Tempfile.new('unittest')
      tf.puts '# This is a comment'
      tf.puts '#'
      tf.puts 'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "TGT1 PKT1 Description"'
      tf.puts '  APPEND_ID_ITEM item1 8 UINT 1 "Item1"'
      tf.puts '    LIMITS DEFAULT 1 ENABLED 1 2 4 5'
      tf.puts '  APPEND_ITEM item2 8 UINT "Item2"'
      tf.puts '    LIMITS DEFAULT 1 ENABLED 1 2 4 5'
      tf.puts '  APPEND_ITEM item3 8 UINT "Item3"'
      tf.puts '    POLY_READ_CONVERSION 0 2'
      tf.puts '  APPEND_ITEM item4 8 UINT "Item4"'
      tf.puts '    POLY_READ_CONVERSION 0 2'
      tf.puts 'TELEMETRY tgt1 pkt2 LITTLE_ENDIAN "TGT1 PKT2 Description"'
      tf.puts '  APPEND_ID_ITEM item1 8 UINT 2 "Item1"'
      tf.puts '  APPEND_ITEM item2 8 UINT "Item2"'
      tf.puts 'TELEMETRY tgt2 pkt1 LITTLE_ENDIAN "TGT2 PKT1 Description"'
      tf.puts '  APPEND_ID_ITEM item1 8 UINT 3 "Item1"'
      tf.puts '  APPEND_ITEM item2 8 UINT "Item2"'
      tf.close

      pc = PacketConfig.new
      pc.process_file(tf.path, "SYSTEM")
      @tlm = Telemetry.new(pc)
      tf.unlink
    end

    describe "target_names" do
      it "returns an empty array if no targets" do
        expect(Telemetry.new(PacketConfig.new).target_names).to eql []
      end

      it "returns all target names" do
        expect(@tlm.target_names).to eql ["TGT1", "TGT2"]
      end
    end

    describe "packets" do
      it "complains about non-existent targets" do
        expect { @tlm.packets("tgtX") }.to raise_error(RuntimeError, "Telemetry target 'TGTX' does not exist (packets lookup)")
      end

      it "returns all packets target TGT1" do
        pkts = @tlm.packets("TGT1")
        expect(pkts.length).to eql 2
        expect(pkts.keys).to include("PKT1")
        expect(pkts.keys).to include("PKT2")
      end

      it "returns all packets target TGT2" do
        pkts = @tlm.packets("TGT2")
        expect(pkts.length).to eql 1
        expect(pkts.keys).to include("PKT1")
      end
    end

    describe "packet" do
      it "complains about non-existent targets" do
        expect { @tlm.packet("tgtX", "pkt1") }.to raise_error(RuntimeError, "Telemetry target 'TGTX' does not exist (packets lookup)")
      end

      it "complains about non-existent packets" do
        expect { @tlm.packet("TGT1", "PKTX") }.to raise_error(RuntimeError, "Telemetry packet 'TGT1 PKTX' does not exist")
      end

      it "complains about the 'LATEST' packet" do
        expect { @tlm.packet("TGT1", "LATEST") }.to raise_error(RuntimeError, "Telemetry packet 'TGT1 LATEST' does not exist")
      end

      it "returns the specified packet" do
        pkt = @tlm.packet("TGT1", "PKT1")
        expect(pkt.target_name).to eql "TGT1"
        expect(pkt.packet_name).to eql "PKT1"
      end
    end

    describe "items" do
      it "complains about non-existent targets" do
        expect { @tlm.items("tgtX", "pkt1") }.to raise_error(RuntimeError, "Telemetry target 'TGTX' does not exist (packets lookup)")
      end

      it "complains about non-existent packets" do
        expect { @tlm.items("TGT1", "PKTX") }.to raise_error(RuntimeError, "Telemetry packet 'TGT1 PKTX' does not exist")
      end

      it "complains about the 'LATEST' packet" do
        expect { @tlm.items("TGT1", "LATEST") }.to raise_error(RuntimeError, "Telemetry packet 'TGT1 LATEST' does not exist")
      end

      it "returns all items from packet TGT1/PKT1" do
        items = @tlm.items("TGT1", "PKT1")
        expect(items.length).to eql 9
        expect(items[0].name).to eql "PACKET_TIMESECONDS"
        expect(items[1].name).to eql "PACKET_TIMEFORMATTED"
        expect(items[2].name).to eql "RECEIVED_TIMESECONDS"
        expect(items[3].name).to eql "RECEIVED_TIMEFORMATTED"
        expect(items[4].name).to eql "RECEIVED_COUNT"
        expect(items[5].name).to eql "ITEM1"
        expect(items[6].name).to eql "ITEM2"
        expect(items[7].name).to eql "ITEM3"
        expect(items[8].name).to eql "ITEM4"
      end
    end

    describe "item_names" do
      it "returns all the items for a given target and packet" do
        items = @tlm.item_names("TGT1", "PKT1")
        expect(items).to contain_exactly('PACKET_TIMEFORMATTED', 'PACKET_TIMESECONDS', 'RECEIVED_TIMEFORMATTED', 'RECEIVED_TIMESECONDS', 'RECEIVED_COUNT', 'ITEM1', 'ITEM2', 'ITEM3', 'ITEM4')

        items = @tlm.item_names("TGT1", "LATEST")
        expect(items).to contain_exactly('ITEM1', 'ITEM2', 'ITEM3', 'ITEM4')
      end
    end

    describe "packet_and_item" do
      it "complains about non-existent targets" do
        expect { @tlm.packet_and_item("tgtX", "pkt1", "item1") }.to raise_error(RuntimeError, "Telemetry target 'TGTX' does not exist (packets lookup)")
      end

      it "complains about non-existent packets" do
        expect { @tlm.packet_and_item("TGT1", "PKTX", "ITEM1") }.to raise_error(RuntimeError, "Telemetry packet 'TGT1 PKTX' does not exist")
      end

      it "complains about non-existent items" do
        expect { @tlm.packet_and_item("TGT1", "PKT1", "ITEMX") }.to raise_error(RuntimeError, "Item 'TGT1 PKT1 ITEMX' does not exist (Packet)")
      end

      it "returns the packet and item" do
        _, item = @tlm.packet_and_item("TGT1", "PKT1", "ITEM1")
        expect(item.name).to eql "ITEM1"
      end

      it "returns the LATEST packet and item if it exists" do
        pkt, item = @tlm.packet_and_item("TGT1", "LATEST", "ITEM1")
        expect(pkt.packet_name).to eql "PKT2"
        expect(item.name).to eql "ITEM1"
      end
    end

    describe "latest_packets" do
      it "complains about non-existent targets" do
        expect { @tlm.latest_packets("tgtX", "item1") }.to raise_error(RuntimeError, "Telemetry target 'TGTX' does not exist (latest_packets lookup)")
      end

      it "complains about non-existent items" do
        expect { @tlm.latest_packets("TGT1", "ITEMX") }.to raise_error(RuntimeError, "Telemetry item 'TGT1 LATEST ITEMX' does not exist")
      end

      it "returns the packets that contain the item" do
        pkts = @tlm.latest_packets("TGT1", "ITEM1")
        expect(pkts.length).to eql 2
        expect(pkts[0].packet_name).to eql "PKT1"
        expect(pkts[1].packet_name).to eql "PKT2"
      end
    end

    describe "newest_packet" do
      it "complains about non-existent targets" do
        expect { @tlm.newest_packet("tgtX", "item1") }.to raise_error(RuntimeError, "Telemetry target 'TGTX' does not exist (latest_packets lookup)")
      end

      it "complains about non-existent items" do
        expect { @tlm.newest_packet("TGT1", "ITEMX") }.to raise_error(RuntimeError, "Telemetry item 'TGT1 LATEST ITEMX' does not exist")
      end

      context "with two valid timestamps" do
        it "returns the latest packet (PKT1)" do
          time = Time.now
          @tlm.packet("TGT1", "PKT1").received_time = time + 1
          @tlm.packet("TGT1", "PKT2").received_time = time
          pkt = @tlm.newest_packet("TGT1", "ITEM1")
          expect(pkt.packet_name).to eql "PKT1"
          expect(pkt.received_time).to eql(time + 1)
        end

        it "returns the latest packet (PKT2)" do
          time = Time.now
          @tlm.packet("TGT1", "PKT1").received_time = time
          @tlm.packet("TGT1", "PKT2").received_time = time + 1
          pkt = @tlm.newest_packet("TGT1", "ITEM1")
          expect(pkt.packet_name).to eql "PKT2"
          expect(pkt.received_time).to eql(time + 1)
        end

        it "returns the last packet if timestamps are equal" do
          time = Time.now
          @tlm.packet("TGT1", "PKT1").received_time = time
          @tlm.packet("TGT1", "PKT2").received_time = time
          pkt = @tlm.newest_packet("TGT1", "ITEM1")
          expect(pkt.packet_name).to eql "PKT2"
          expect(pkt.received_time).to eql(time)
        end
      end

      context "with one or more nil timestamps" do
        it "returns the last packet if neither has a timestamp" do
          pkt = @tlm.newest_packet("TGT1", "ITEM1")
          expect(pkt.packet_name).to eql "PKT2"
          expect(pkt.received_time).to be_nil
        end

        it "returns the packet with a timestamp (PKT1)" do
          time = Time.now
          @tlm.packet("TGT1", "PKT1").received_time = time
          pkt = @tlm.newest_packet("TGT1", "ITEM1")
          expect(pkt.packet_name).to eql "PKT1"
          expect(pkt.received_time).to eql time
        end

        it "returns the packet with a timestamp (PKT2)" do
          time = Time.now
          @tlm.packet("TGT1", "PKT2").received_time = time
          pkt = @tlm.newest_packet("TGT1", "ITEM1")
          expect(pkt.packet_name).to eql "PKT2"
          expect(pkt.received_time).to eql time
        end
      end
    end

    describe "identify!" do
      it "returns nil with a nil buffer" do
        expect(@tlm.identify!(nil)).to be_nil
      end

      it "only checks the targets given" do
        buffer = "\x01\x02\x03\x04"
        @tlm.identify!(buffer, ["TGT1"])
        pkt = @tlm.packet("TGT1", "PKT1")
        pkt.enable_method_missing
        expect(pkt.item1).to eql 1
        expect(pkt.item2).to eql 2
        expect(pkt.item3).to eql 6.0
        expect(pkt.item4).to eql 8.0
      end

      it "works in unique id mode and not" do
        System.targets["TGT1"] = Target.new("TGT1", Dir.pwd)
        buffer = "\x01\x02\x03\x04"
        System.telemetry.config.tlm_unique_id_mode["TGT1"] = false
        pkt = @tlm.identify!(buffer, ["TGT1"])
        pkt.enable_method_missing
        expect(pkt.item1).to eql 1
        expect(pkt.item2).to eql 2
        expect(pkt.item3).to eql 6.0
        expect(pkt.item4).to eql 8.0
        buffer = "\x01\x02\x01\x02"
        System.telemetry.config.tlm_unique_id_mode["TGT1"] = true
        @tlm.identify!(buffer, ["TGT1"])
        pkt = @tlm.packet("TGT1", "PKT1")
        pkt.enable_method_missing
        expect(pkt.item1).to eql 1
        expect(pkt.item2).to eql 2
        expect(pkt.item3).to eql 2.0
        expect(pkt.item4).to eql 4.0
        System.telemetry.config.tlm_unique_id_mode["TGT1"] = false
      end

      it "returns nil with unknown targets given" do
        buffer = "\x01\x02\x03\x04"
        expect(@tlm.identify!(buffer, ["TGTX"])).to be_nil
      end

      context "with an unknown buffer" do
        it "logs an invalid sized buffer" do
          capture_io do |stdout|
            buffer = "\x01\x02\x03\x04\x05"
            @tlm.identify!(buffer)
            pkt = @tlm.packet("TGT1", "PKT1")
            pkt.enable_method_missing
            expect(pkt.item1).to eql 1
            expect(pkt.item2).to eql 2
            expect(pkt.item3).to eql 6.0
            expect(pkt.item4).to eql 8.0
            expect(stdout.string).to match(/TGT1 PKT1 received with actual packet length of 5 but defined length of 4/)
          end
        end

        it "identifies TGT1 PKT1" do
          buffer = "\x01\x02\x03\x04"
          @tlm.identify!(buffer)
          pkt = @tlm.packet("TGT1", "PKT1")
          pkt.enable_method_missing
          expect(pkt.item1).to eql 1
          expect(pkt.item2).to eql 2
          expect(pkt.item3).to eql 6.0
          expect(pkt.item4).to eql 8.0
        end

        it "identifies TGT1 PKT2" do
          buffer = "\x02\x02"
          @tlm.identify!(buffer)
          pkt = @tlm.packet("TGT1", "PKT2")
          pkt.enable_method_missing
          expect(pkt.item1).to eql 2
          expect(pkt.item2).to eql 2
        end

        it "identifies TGT2 PKT1" do
          buffer = "\x03\x02"
          @tlm.identify!(buffer)
          pkt = @tlm.packet("TGT2", "PKT1")
          pkt.enable_method_missing
          expect(pkt.item1).to eql 3
          expect(pkt.item2).to eql 2
        end
      end
    end

    describe "identify_and_define_packet" do
      it "identifies packets" do
        unknown = Packet.new(nil, nil)
        unknown.buffer = "\x01\x02\x03\x04"
        pkt = @tlm.identify_and_define_packet(unknown)
        expect(pkt.target_name).to eql "TGT1"
        expect(pkt.packet_name).to eql "PKT1"
        expect(pkt.read("item1")).to eql 1
        expect(pkt.read("item2")).to eql 2
        expect(pkt.read("item3")).to eql 6.0
        expect(pkt.read("item4")).to eql 8.0
      end

      it "returns nil for unidentified" do
        unknown = Packet.new(nil, nil)
        unknown.buffer = "\xFF\xFF\xFF\xFF"
        pkt = @tlm.identify_and_define_packet(unknown)
        expect(pkt).to be_nil
      end

      it "defines packets" do
        unknown = Packet.new("TGT1", "PKT1")
        unknown.buffer = "\x01\x02\x03\x04"
        pkt = @tlm.identify_and_define_packet(unknown)
        expect(pkt.read("item1")).to eql 1
        expect(pkt.read("item2")).to eql 2
        expect(pkt.read("item3")).to eql 6.0
        expect(pkt.read("item4")).to eql 8.0
        # It simply returns the packet if it is already identified and defined
        pkt2 = @tlm.identify_and_define_packet(pkt)
        expect(pkt2).to eql pkt
      end

      it "returns nil for undefined packets" do
        unknown = Packet.new("TGTX", "PKTX")
        unknown.buffer = "\x01\x02\x03\x04"
        pkt = @tlm.identify_and_define_packet(unknown)
        expect(pkt).to be_nil
      end
    end

    describe "update!" do
      it "complains about non-existent targets" do
        expect { @tlm.update!("TGTX", "PKT1", "\x00") }.to raise_error(RuntimeError, "Telemetry target 'TGTX' does not exist (packets lookup)")
      end

      it "complains about non-existent packets" do
        expect { @tlm.update!("TGT1", "PKTX", "\x00") }.to raise_error(RuntimeError, "Telemetry packet 'TGT1 PKTX' does not exist")
      end

      it "complains about the 'LATEST' packet" do
        expect { @tlm.update!("TGT1", "LATEST", "\x00") }.to raise_error(RuntimeError, "Telemetry packet 'TGT1 LATEST' does not exist")
      end

      it "complains with a nil buffer" do
        expect { @tlm.update!("TGT1", "PKT1", nil) }.to raise_error(ArgumentError, "Buffer class is NilClass but must be String")
      end

      it "logs an invalid sized buffer" do
        capture_io do |stdout|
          buffer = "\x01\x02\x03\x04\x05"
          @tlm.update!("TGT1", "PKT1", buffer)
          pkt = @tlm.packet("TGT1", "PKT1")
          pkt.enable_method_missing
          expect(pkt.item1).to eql 1
          expect(pkt.item2).to eql 2
          expect(pkt.item3).to eql 6.0
          expect(pkt.item4).to eql 8.0
          expect(stdout.string).to match(/TGT1 PKT1 received with actual packet length of 5 but defined length of 4/)
        end
      end

      it "updates a packet with the given data" do
        @tlm.update!("TGT1", "PKT1", "\x01\x02\x03\x04")
        pkt = @tlm.packet("TGT1", "PKT1")
        pkt.enable_method_missing
        expect(pkt.item1).to eql 1
        expect(pkt.item2).to eql 2
        expect(pkt.item3).to eql 6.0
        expect(pkt.item4).to eql 8.0
      end
    end

    describe "limits_change_callback" do
      it "assigns a callback to each packet" do
        callback = Object.new
        expect(callback).to receive(:call).twice
        @tlm.limits_change_callback = callback
        @tlm.update!("TGT1", "PKT1", "\x01\x02\x03\x04")
        @tlm.update!("TGT1", "PKT2", "\x05\x06")
        @tlm.update!("TGT2", "PKT1", "\x07\x08")
        @tlm.packet("TGT1", "PKT1").check_limits
        @tlm.packet("TGT1", "PKT2").check_limits
        @tlm.packet("TGT2", "PKT1").check_limits
      end
    end

    describe "value" do
      it "complains about non-existent targets" do
        expect { @tlm.value("TGTX", "PKT1", "ITEM1") }.to raise_error(RuntimeError, "Telemetry target 'TGTX' does not exist (packets lookup)")
      end

      it "complains about non-existent packets" do
        expect { @tlm.value("TGT1", "PKTX", "ITEM1") }.to raise_error(RuntimeError, "Telemetry packet 'TGT1 PKTX' does not exist")
      end

      it "complains about non-existent items" do
        expect { @tlm.value("TGT1", "PKT1", "ITEMX") }.to raise_error(RuntimeError, "Item 'TGT1 PKT1 ITEMX' does not exist (Packet)")
      end

      it "returns the value" do
        expect(@tlm.value("TGT1", "PKT1", "ITEM1")).to eql 0
      end

      it "returns the value using LATEST" do
        expect(@tlm.value("TGT1", "LATEST", "ITEM1")).to eql 0
      end
    end

    describe "set_value" do
      it "complains about non-existent targets" do
        expect { @tlm.set_value("TGTX", "PKT1", "ITEM1", 1) }.to raise_error(RuntimeError, "Telemetry target 'TGTX' does not exist (packets lookup)")
      end

      it "complains about non-existent packets" do
        expect { @tlm.set_value("TGT1", "PKTX", "ITEM1", 1) }.to raise_error(RuntimeError, "Telemetry packet 'TGT1 PKTX' does not exist")
      end

      it "complains about non-existent items" do
        expect { @tlm.set_value("TGT1", "PKT1", "ITEMX", 1) }.to raise_error(RuntimeError, "Item 'TGT1 PKT1 ITEMX' does not exist (Packet)")
      end

      it "sets the value" do
        @tlm.set_value("TGT1", "PKT1", "ITEM1", 1)
        expect(@tlm.value("TGT1", "PKT1", "ITEM1")).to eql 1
      end

      it "sets the value using LATEST" do
        @tlm.set_value("TGT1", "LATEST", "ITEM1", 1)
        expect(@tlm.value("TGT1", "PKT1", "ITEM1")).to eql 0
        expect(@tlm.value("TGT1", "PKT2", "ITEM1")).to eql 1
      end
    end

    describe "values_and_limits_states" do
      before(:each) do
        redis = mock_redis()
        allow(Redis).to receive(:new).and_return(redis)
      end

      it "complains about non-existent targets" do
        expect { @tlm.values_and_limits_states([["TGTX", "PKT1", "ITEM1"]]) }.to raise_error(RuntimeError, "Telemetry target 'TGTX' does not exist (packets lookup)")
      end

      it "complains about non-existent packets" do
        expect { @tlm.values_and_limits_states([["TGT1", "PKTX", "ITEM1"]]) }.to raise_error(RuntimeError, "Telemetry packet 'TGT1 PKTX' does not exist")
      end

      it "complains about non-existent items" do
        expect { @tlm.values_and_limits_states([["TGT1", "PKT1", "ITEMX"]]) }.to raise_error(RuntimeError, "Item 'TGT1 PKT1 ITEMX' does not exist (Packet)")
      end

      it "complains about non-existent value_types" do
        expect { @tlm.values_and_limits_states([["TGT1", "PKT1", "ITEM1"]], :MINE) }.to raise_error(ArgumentError, "Unknown value type 'MINE', must be :RAW, :CONVERTED or :FORMATTED")
      end

      it "complains if passed a single array" do
        expect { @tlm.values_and_limits_states(["TGT1", "PKT1", "ITEM1"]) }.to raise_error(ArgumentError, /item_array must be a nested array/)
      end

      it "complains about the wrong number of parameters" do
        expect { @tlm.values_and_limits_states([["TGT1", "PKT1", "ITEM1"]], :RAW, :RAW) }.to raise_error(ArgumentError, /wrong number of arguments/)
      end

      it "reads all the specified values" do
        @tlm.update!("TGT1", "PKT1", "\x01\x02\x03\x04")
        @tlm.update!("TGT1", "PKT2", "\x05\x06")
        @tlm.update!("TGT2", "PKT1", "\x07\x08")
        @tlm.packet("TGT1", "PKT1").check_limits
        @tlm.packet("TGT1", "PKT2").check_limits
        @tlm.packet("TGT2", "PKT1").check_limits
        items = []
        items << %w(TGT1 PKT1 ITEM1)
        items << %w(TGT1 PKT2 ITEM2)
        items << %w(TGT2 PKT1 ITEM1)
        vals = @tlm.values_and_limits_states(items)
        expect(vals[0][0]).to eql 1
        expect(vals[0][1]).to eql 6
        expect(vals[0][2]).to eql 7
        expect(vals[1][0]).to eql :RED_LOW
        expect(vals[1][1]).to be_nil
        expect(vals[1][2]).to be_nil
        expect(vals[2][0]).to eql [1.0, 2.0, 4.0, 5.0]
        expect(vals[2][1]).to be_nil
        expect(vals[2][2]).to be_nil
      end

      it "reads all the specified values with specified value_types" do
        @tlm.update!("TGT1", "PKT1", "\x01\x02\x03\x04")
        @tlm.update!("TGT1", "PKT2", "\x05\x06")
        @tlm.update!("TGT2", "PKT1", "\x07\x08")
        @tlm.packet("TGT1", "PKT1").check_limits
        @tlm.packet("TGT1", "PKT2").check_limits
        @tlm.packet("TGT2", "PKT1").check_limits
        items = []
        items << %w(TGT1 PKT1 ITEM1)
        items << %w(TGT1 PKT1 ITEM2)
        items << %w(TGT1 PKT1 ITEM3)
        items << %w(TGT1 PKT1 ITEM4)
        items << %w(TGT1 PKT2 ITEM2)
        items << %w(TGT2 PKT1 ITEM1)
        formats = [:CONVERTED, :RAW, :CONVERTED, :RAW, :CONVERTED, :CONVERTED]
        vals = @tlm.values_and_limits_states(items, formats)
        expect(vals[0][0]).to eql 1
        expect(vals[0][1]).to eql 2
        expect(vals[0][2]).to eql 6.0
        expect(vals[0][3]).to eql 4
        expect(vals[0][4]).to eql 6
        expect(vals[0][5]).to eql 7
        expect(vals[1][0]).to eql :RED_LOW
        expect(vals[1][1]).to eql :YELLOW_LOW
        expect(vals[1][2]).to be_nil
        expect(vals[1][3]).to be_nil
        expect(vals[1][4]).to be_nil
        expect(vals[1][5]).to be_nil
        expect(vals[2][0]).to eql [1.0, 2.0, 4.0, 5.0]
        expect(vals[2][1]).to eql [1.0, 2.0, 4.0, 5.0]
        expect(vals[2][2]).to be_nil
        expect(vals[2][3]).to be_nil
        expect(vals[2][4]).to be_nil
        expect(vals[2][5]).to be_nil
      end
    end

    describe "all" do
      it "returns all packets" do
        expect(@tlm.all.keys).to eql %w(UNKNOWN TGT1 TGT2)
      end
    end

    describe "reset" do
      it "resets all packets" do
        @tlm.packets("TGT1").each do |name, pkt|
          pkt.received_count = 1
        end
        @tlm.packets("TGT2").each do |name, pkt|
          pkt.received_count = 1
        end
        @tlm.reset()
        @tlm.packets("TGT1").each do |name, pkt|
          expect(pkt.received_count).to eql 0
        end
        @tlm.packets("TGT2").each do |name, pkt|
          expect(pkt.received_count).to eql 0
        end
      end
    end

    describe "all_item_strings" do
      it "returns hidden TGT,PKT,ITEMs in the system" do
        @tlm.packet("TGT1", "PKT1").hidden = true
        @tlm.packet("TGT1", "PKT2").disabled = true
        default = @tlm.all_item_strings() # Return only those not hidden or disabled
        strings = @tlm.all_item_strings(true) # Return everything, even hidden & disabled
        expect(default).to_not eq strings
        # Spot check the default
        expect(default).to include("TGT2 PKT1 ITEM1")
        expect(default).to include("TGT2 PKT1 ITEM2")
        expect(default).to_not include("TGT1 PKT1 ITEM1") # hidden
        expect(default).to_not include("TGT1 PKT2 ITEM1") # disabled

        items = {}
        # Built from the before(:each) section
        items['TGT1 PKT1'] = %w(ITEM1 ITEM2 ITEM3 ITEM4)
        items['TGT1 PKT2'] = %w(ITEM1 ITEM2)
        items['TGT2 PKT1'] = %w(ITEM1 ITEM2)
        # These are the items auto-added by define_reserved_items()
        # Note: TIMESTAMP and RX_TIMESTAMP are in RESERVED_ITEM_NAMES but
        # are not auto-added - they're just reserved to prevent user collision
        auto_added_items = %w(PACKET_TIMESECONDS PACKET_TIMEFORMATTED RECEIVED_TIMESECONDS RECEIVED_TIMEFORMATTED RECEIVED_COUNT)
        items.each do |tgt_pkt, items|
          auto_added_items.each do |item|
            expect(strings).to include("#{tgt_pkt} #{item}")
          end
          items.each do |item|
            expect(strings).to include("#{tgt_pkt} #{item}")
          end
        end
      end
    end

    describe "identify with subpackets" do
      before(:each) do
        tf = Tempfile.new('unittest')
        tf.puts 'TELEMETRY tgt3 pkt1 LITTLE_ENDIAN "Normal Telemetry"'
        tf.puts '  APPEND_ID_ITEM item1 8 UINT 1 "Item1"'
        tf.puts '  APPEND_ITEM item2 8 UINT "Item2"'
        tf.puts 'TELEMETRY tgt3 sub1 LITTLE_ENDIAN "Subpacket 1"'
        tf.puts '  SUBPACKET'
        tf.puts '  APPEND_ID_ITEM item1 8 UINT 10 "Item1"'
        tf.puts '  APPEND_ITEM item2 8 UINT "Item2"'
        tf.puts 'TELEMETRY tgt3 sub2 LITTLE_ENDIAN "Subpacket 2"'
        tf.puts '  SUBPACKET'
        tf.puts '  APPEND_ID_ITEM item1 8 UINT 20 "Item1"'
        tf.puts '  APPEND_ITEM item2 8 UINT "Item2"'
        tf.close

        pc = PacketConfig.new
        pc.process_file(tf.path, "TGT3")
        @tlm3 = Telemetry.new(pc)
        tf.unlink
      end

      it "identifies normal packet when subpackets: false" do
        buffer = "\x01\x02"
        pkt = @tlm3.identify(buffer, ["TGT3"], subpackets: false)
        expect(pkt).to_not be_nil
        expect(pkt.packet_name).to eql "PKT1"
      end

      it "does not identify subpacket when subpackets: false" do
        buffer = "\x0A\x02"
        pkt = @tlm3.identify(buffer, ["TGT3"], subpackets: false)
        expect(pkt).to be_nil
      end

      it "identifies subpacket when subpackets: true" do
        buffer = "\x0A\x02"
        pkt = @tlm3.identify(buffer, ["TGT3"], subpackets: true)
        expect(pkt).to_not be_nil
        expect(pkt.packet_name).to eql "SUB1"
      end

      it "does not identify normal packet when subpackets: true" do
        buffer = "\x01\x02"
        pkt = @tlm3.identify(buffer, ["TGT3"], subpackets: true)
        expect(pkt).to be_nil
      end

      it "identifies different subpackets" do
        buffer = "\x14\x03"
        pkt = @tlm3.identify(buffer, ["TGT3"], subpackets: true)
        expect(pkt).to_not be_nil
        expect(pkt.packet_name).to eql "SUB2"
      end

      it "identifies! sets buffer on subpacket" do
        buffer = "\x0A\x05"
        pkt = @tlm3.identify!(buffer, ["TGT3"], subpackets: true)
        expect(pkt).to_not be_nil
        expect(pkt.packet_name).to eql "SUB1"
        expect(pkt.buffer).to eql buffer
      end
    end

    describe "identify with catch-all packets" do
      def build_tlm(*definitions)
        tf = Tempfile.new('unittest')
        tf.puts definitions.join("\n")
        tf.close
        pc = PacketConfig.new
        # SYSTEM keeps the target names in the definitions
        pc.process_file(tf.path, "SYSTEM")
        tf.unlink
        Telemetry.new(pc)
      end

      let(:catchall) { "TELEMETRY tgt1 catch BIG_ENDIAN\n  CATCHALL\n  APPEND_ITEM value 8 UINT" }
      let(:pkt1) { "TELEMETRY tgt1 pkt1 BIG_ENDIAN\n  APPEND_ID_ITEM id 8 UINT 1" }
      let(:pkt2) { "TELEMETRY tgt1 pkt2 BIG_ENDIAN\n  APPEND_ID_ITEM id 8 UINT 2" }
      # Different ID size than pkt1 which triggers unique_id_mode
      let(:pkt3) { "TELEMETRY tgt1 pkt3 BIG_ENDIAN\n  APPEND_ID_ITEM id 16 UINT 768" }

      it "matches the catch-all last regardless of definition order" do
        [[catchall, pkt1, pkt2], [pkt1, catchall, pkt2], [pkt1, pkt2, catchall]].each do |definitions|
          tlm = build_tlm(*definitions)
          expect(tlm.tlm_unique_id_mode("TGT1")).to be_falsey
          expect(tlm.identify("\x01\x00", ["TGT1"]).packet_name).to eql "PKT1"
          expect(tlm.identify("\x02\x00", ["TGT1"]).packet_name).to eql "PKT2"
          expect(tlm.identify("\x09\x00", ["TGT1"]).packet_name).to eql "CATCH"
        end
      end

      it "matches the catch-all last in unique_id_mode" do
        [[catchall, pkt1, pkt3], [pkt1, catchall, pkt3], [pkt1, pkt3, catchall]].each do |definitions|
          tlm = build_tlm(*definitions)
          expect(tlm.tlm_unique_id_mode("TGT1")).to be true
          expect(tlm.identify("\x01\x00", ["TGT1"]).packet_name).to eql "PKT1"
          expect(tlm.identify("\x03\x00", ["TGT1"]).packet_name).to eql "PKT3"
          expect(tlm.identify("\x09\x00", ["TGT1"]).packet_name).to eql "CATCH"
        end
      end

      it "matches packets with IDs in later targets before the catch-all" do
        other = "TELEMETRY tgt2 other BIG_ENDIAN\n  APPEND_ID_ITEM id 8 UINT 5"
        [[catchall, pkt1, other], [catchall, pkt1, pkt3, other], [catchall, other]].each do |definitions|
          tlm = build_tlm(*definitions)
          expect(tlm.identify("\x05\x00", ["TGT1", "TGT2"]).packet_name).to eql "OTHER"
          expect(tlm.identify("\x09\x00", ["TGT1", "TGT2"]).packet_name).to eql "CATCH"
        end
      end

      it "matches catch-all subpackets last" do
        sub = "TELEMETRY tgt1 sub BIG_ENDIAN\n  SUBPACKET\n  APPEND_ID_ITEM id 8 UINT 1"
        subcatch = "TELEMETRY tgt1 subcatch BIG_ENDIAN\n  SUBPACKET\n  CATCHALL\n  APPEND_ITEM value 8 UINT"
        tlm = build_tlm(pkt1, subcatch, sub)
        expect(tlm.identify("\x01\x00", ["TGT1"], subpackets: true).packet_name).to eql "SUB"
        expect(tlm.identify("\x09\x00", ["TGT1"], subpackets: true).packet_name).to eql "SUBCATCH"
        expect(tlm.identify("\x09\x00", ["TGT1"])).to be_nil
      end

      it "never matches a virtual packet without IDs" do
        virtual = "TELEMETRY tgt1 virt BIG_ENDIAN\n  VIRTUAL\n  APPEND_ITEM value 8 UINT"
        [[virtual, pkt1], [virtual, pkt1, pkt3]].each do |definitions|
          expect(build_tlm(*definitions).identify("\x09\x00", ["TGT1"])).to be_nil
        end
      end
    end

    describe "tlm_unique_id_mode" do
      it "returns unique_id_mode for target" do
        expect(@tlm.tlm_unique_id_mode("TGT1")).to be_falsey
        expect(@tlm.tlm_unique_id_mode("TGT2")).to be_falsey
      end
    end

    describe "tlm_subpacket_unique_id_mode" do
      it "returns subpacket unique_id_mode for target" do
        expect(@tlm.tlm_subpacket_unique_id_mode("TGT1")).to be_falsey
        expect(@tlm.tlm_subpacket_unique_id_mode("TGT2")).to be_falsey
      end
    end
  end
end
