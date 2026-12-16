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
require 'openc3/packets/limits'
require 'tempfile'

module OpenC3
  describe Limits do
    before(:all) do
      setup_system()
    end

    before(:each) do
      tf = Tempfile.new('unittest')
      tf.puts '# This is a comment'
      tf.puts '#'
      tf.puts 'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "TGT1 PKT1 Description"'
      tf.puts '  APPEND_ID_ITEM item1 8 UINT 1 "Item1"'
      tf.puts '    LIMITS DEFAULT 1 ENABLED 1 2 4 5'
      tf.puts '    LIMITS TVAC 1 ENABLED 6 7 12 13 9 10'
      tf.puts '  APPEND_ITEM item2 8 UINT "Item2"'
      tf.puts '    LIMITS DEFAULT 1 ENABLED 1 2 4 5'
      tf.puts '    LIMITS TVAC 1 ENABLED 6 7 12 13 9 10'
      tf.puts '  APPEND_ITEM item3 8 UINT "Item3"'
      tf.puts '    LIMITS DEFAULT 1 ENABLED 1 2 4 5'
      tf.puts '    LIMITS TVAC 1 ENABLED 6 7 12 13 9 10'
      tf.puts '  APPEND_ITEM item4 8 UINT "Item4"'
      tf.puts '    LIMITS DEFAULT 1 ENABLED 1 2 4 5'
      tf.puts '    LIMITS TVAC 1 ENABLED 6 7 12 13 9 10'
      tf.puts '  APPEND_ITEM item5 8 UINT "Item5"'
      tf.puts '  APPEND_ITEM state1 8 UINT "State1"'
      tf.puts '    STATE CONNECTED 1 GREEN'
      tf.puts '    STATE UNAVAILABLE 0 YELLOW'
      tf.puts 'TELEMETRY tgt1 pkt2 LITTLE_ENDIAN "TGT1 PKT2 Description"'
      tf.puts '  APPEND_ID_ITEM item1 8 UINT 2 "Item1"'
      tf.puts '    LIMITS DEFAULT 1 ENABLED 1 2 4 5'
      tf.puts '  APPEND_ITEM item2 8 UINT "Item2"'
      tf.puts 'TELEMETRY tgt2 pkt1 LITTLE_ENDIAN "TGT2 PKT1 Description"'
      tf.puts '  APPEND_ID_ITEM item1 8 UINT 3 "Item1"'
      tf.puts '  APPEND_ITEM item2 8 UINT "Item2"'
      tf.puts 'LIMITS_GROUP GROUP1'
      tf.puts '  LIMITS_GROUP_ITEM TGT1 PKT1 ITEM1'
      tf.puts '  LIMITS_GROUP_ITEM TGT1 PKT1 ITEM2'
      tf.puts 'LIMITS_GROUP GROUP2'
      tf.puts '  LIMITS_GROUP_ITEM TGT1 PKT1 ITEM1'
      tf.puts '  LIMITS_GROUP_ITEM TGT1 PKT1 ITEM2'
      tf.close

      # Verify initially that everything is empty
      pc = PacketConfig.new
      pc.process_file(tf.path, "SYSTEM")
      @tlm = Telemetry.new(pc)
      @limits = Limits.new(pc)
      tf.unlink
    end

    describe "initialize" do
      it "has no warnings" do
        expect(Limits.new(PacketConfig.new).warnings).to be_empty
      end
    end

    describe "sets" do
      it "returns the defined limits set" do
        expect(@limits.sets).to eql [:DEFAULT, :TVAC]
      end
    end

    describe "groups" do
      it "returns the limits groups" do
        expect(@limits.groups).not_to be_empty
      end
    end

    describe "config=" do
      it "sets the underlying configuration" do
        tf = Tempfile.new('unittest')
        tf.puts ''
        tf.close
        pc = PacketConfig.new
        pc.process_file(tf.path, "SYSTEM")
        expect(@limits.sets).to eql [:DEFAULT, :TVAC]
        expect(@limits.groups).not_to be_empty
        @limits.config = pc
        expect(@limits.sets).to eql [:DEFAULT]
        expect(@limits.groups).to eql({})
        tf.unlink
      end
    end

    describe "enabled?" do
      it "complains about non-existent targets" do
        expect { @limits.enabled?("TGTX", "PKT1", "ITEM1") }.to raise_error(RuntimeError, "Telemetry target 'TGTX' does not exist (limits lookup)")
      end

      it "complains about non-existent packets" do
        expect { @limits.enabled?("TGT1", "PKTX", "ITEM1") }.to raise_error(RuntimeError, "Telemetry packet 'TGT1 PKTX' does not exist (limits lookup)")
      end

      it "complains about non-existent items" do
        expect { @limits.enabled?("TGT1", "PKT1", "ITEMX") }.to raise_error(RuntimeError, "Item 'TGT1 PKT1 ITEMX' does not exist (Packet)")
      end

      it "returns whether limits are enable for an item" do
        pkt = @tlm.packet("TGT1", "PKT1")
        expect(@limits.enabled?("TGT1", "PKT1", "ITEM5")).to be false
        pkt.enable_limits("ITEM5")
        expect(@limits.enabled?("TGT1", "PKT1", "ITEM5")).to be true
      end
    end

    describe "enable" do
      it "complains about non-existent targets" do
        expect { @limits.enable("TGTX", "PKT1", "ITEM1") }.to raise_error(RuntimeError, "Telemetry target 'TGTX' does not exist (limits lookup)")
      end

      it "complains about non-existent packets" do
        expect { @limits.enable("TGT1", "PKTX", "ITEM1") }.to raise_error(RuntimeError, "Telemetry packet 'TGT1 PKTX' does not exist (limits lookup)")
      end

      it "complains about non-existent items" do
        expect { @limits.enable("TGT1", "PKT1", "ITEMX") }.to raise_error(RuntimeError, "Item 'TGT1 PKT1 ITEMX' does not exist (Packet)")
      end

      it "enables limits for an item" do
        @tlm.packet("TGT1", "PKT1")
        expect(@limits.enabled?("TGT1", "PKT1", "ITEM5")).to be false
        @limits.enable("TGT1", "PKT1", "ITEM5")
        expect(@limits.enabled?("TGT1", "PKT1", "ITEM5")).to be true
      end
    end

    describe "disable" do
      it "complains about non-existent targets" do
        expect { @limits.disable("TGTX", "PKT1", "ITEM1") }.to raise_error(RuntimeError, "Telemetry target 'TGTX' does not exist (limits lookup)")
      end

      it "complains about non-existent packets" do
        expect { @limits.disable("TGT1", "PKTX", "ITEM1") }.to raise_error(RuntimeError, "Telemetry packet 'TGT1 PKTX' does not exist (limits lookup)")
      end

      it "complains about non-existent items" do
        expect { @limits.disable("TGT1", "PKT1", "ITEMX") }.to raise_error(RuntimeError, "Item 'TGT1 PKT1 ITEMX' does not exist (Packet)")
      end

      it "disables limits for an item" do
        @tlm.packet("TGT1", "PKT1")
        @limits.enable("TGT1", "PKT1", "ITEM1")
        expect(@limits.enabled?("TGT1", "PKT1", "ITEM1")).to be true
        @limits.disable("TGT1", "PKT1", "ITEM1")
        expect(@limits.enabled?("TGT1", "PKT1", "ITEM1")).to be false
      end
    end

    describe "get" do
      before(:each) do
        redis = mock_redis()
        allow(Redis).to receive(:new).and_return(redis)
      end

      it "gets the limits for an item with limits" do
        expect(@limits.get("TGT1", "PKT1", "ITEM1")).to eql [:DEFAULT, 1, true, 1.0, 2.0, 4.0, 5.0, nil, nil]
      end

      it "handles an item without limits" do
        expect(@limits.get("TGT1", "PKT1", "ITEM5")).to eql [nil, nil, nil, nil, nil, nil, nil, nil, nil]
      end

      it "supports a specified limits set" do
        expect(@limits.get("TGT1", "PKT1", "ITEM1", :TVAC)).to eql [:TVAC, 1, true, 6.0, 7.0, 12.0, 13.0, 9.0, 10.0]
      end

      it "handles an item without limits for the given limits set" do
        expect(@limits.get("TGT1", "PKT2", "ITEM1", :TVAC)).to eql [nil, nil, nil, nil, nil, nil, nil, nil, nil]
      end
    end

    describe "set" do
      before(:each) do
        redis = mock_redis()
        allow(Redis).to receive(:new).and_return(redis)
      end

      it "sets limits for an item" do
        expect(@limits.set("TGT1", "PKT1", "ITEM5", 1, 2, 3, 4, nil, nil, :DEFAULT)).to eql [:DEFAULT, 1, true, 1.0, 2.0, 3.0, 4.0, nil, nil]
      end

      it "complains about items with change limits" do
        @tlm.packet("TGT1", "PKT1").get_item("ITEM5").limits.change_type = :SEQUENCE
        expect { @limits.set("TGT1", "PKT1", "ITEM5", 1, 2, 3, 4, nil, nil, :DEFAULT) }.to raise_error(RuntimeError, "Cannot set numeric limits on TGT1 PKT1 ITEM5 which has SEQUENCE limits")
      end

      it "complains about a limits set with custom limits" do
        item = @tlm.packet("TGT1", "PKT1").get_item("ITEM5")
        item.limits.custom = { TVAC: CustomLimits.new }
        expect { @limits.set("TGT1", "PKT1", "ITEM5", 1, 2, 3, 4, nil, nil, :TVAC) }.to raise_error(RuntimeError, "Cannot set numeric limits on TGT1 PKT1 ITEM5 which has custom limits in TVAC")
        expect(@limits.set("TGT1", "PKT1", "ITEM5", 1, 2, 3, 4, nil, nil, :DEFAULT)).to eql [:DEFAULT, 1, true, 1.0, 2.0, 3.0, 4.0, nil, nil]
      ensure
        item&.limits&.custom = nil
      end

      it "sets a limits set on an item without DEFAULT limits" do
        expect(@limits.set("TGT1", "PKT1", "ITEM5", 1, 2, 3, 4)).to eql [:CUSTOM, 1, true, 1.0, 2.0, 3.0, 4.0, nil, nil]
        expect(@tlm.packet("TGT1", "PKT1").get_item("ITEM5").limits.values).to eql({ CUSTOM: [1.0, 2.0, 3.0, 4.0] })
        expect(@limits.set("TGT1", "PKT1", "ITEM5", 5, 6, 7, 8, nil, nil, :DEFAULT)).to eql [:DEFAULT, 1, true, 5.0, 6.0, 7.0, 8.0, nil, nil]
        expect(@tlm.packet("TGT1", "PKT1").limits_items).to include(@tlm.packet("TGT1", "PKT1").get_item("ITEM5"))
      end

      it "allows setting other limits sets" do
        expect(@limits.set("TGT1", "PKT1", "ITEM1", 1, 2, 3, 4, nil, nil, :TVAC)).to eql [:TVAC, 1, true, 1.0, 2.0, 3.0, 4.0, nil, nil]
      end

      it "keeps undefined (nil) red and yellow limits" do
        expect(@limits.set("TGT1", "PKT1", "ITEM1", nil, 2, 3, nil, nil, nil, :TVAC)).to eql [:TVAC, 1, true, nil, 2.0, 3.0, nil, nil, nil]
        expect(@limits.set("TGT1", "PKT1", "ITEM1", nil, nil, 3, 4, nil, nil, :TVAC)).to eql [:TVAC, 1, true, nil, nil, 3.0, 4.0, nil, nil]
      end

      it "handles green limits" do
        expect(@limits.set("TGT1", "PKT1", "ITEM1", 1, 2, 5, 6, 3, 4, nil)).to eql [:DEFAULT, 1, true, 1.0, 2.0, 5.0, 6.0, 3.0, 4.0]
      end
    end

    describe "set_state_color" do
      it "changes the color of a state" do
        item = @tlm.packet("TGT1", "PKT1").get_item("STATE1")
        expect(item.state_colors["CONNECTED"]).to eql(:GREEN)
        expect(@limits.set_state_color("TGT1", "PKT1", "STATE1", "CONNECTED", "RED")).to eql(:RED)
        expect(item.state_colors["CONNECTED"]).to eql(:RED)
        expect(item.limits.enabled).to be true
      end

      it "accepts lowercase state names and colors" do
        @limits.set_state_color("TGT1", "PKT1", "STATE1", "connected", "yellow")
        item = @tlm.packet("TGT1", "PKT1").get_item("STATE1")
        expect(item.state_colors["CONNECTED"]).to eql(:YELLOW)
      end

      it "complains about items without states" do
        expect { @limits.set_state_color("TGT1", "PKT1", "ITEM5", "CONNECTED", "RED") }.to raise_error(RuntimeError, /does not have any states/)
      end

      it "complains about non-existent states" do
        expect { @limits.set_state_color("TGT1", "PKT1", "STATE1", "BLAH", "RED") }.to raise_error(RuntimeError, "State 'BLAH' does not exist for item 'TGT1 PKT1 STATE1'")
      end

      it "complains about invalid colors" do
        expect { @limits.set_state_color("TGT1", "PKT1", "STATE1", "CONNECTED", "PURPLE") }.to raise_error(RuntimeError, "Invalid state color 'PURPLE'. Must be one of GREEN, YELLOW, RED, BLUE.")
      end

      it "clears the color of a state when passed nil" do
        item = @tlm.packet("TGT1", "PKT1").get_item("STATE1")
        @limits.set_state_color("TGT1", "PKT1", "STATE1", "CONNECTED", "RED")
        expect(item.state_colors["CONNECTED"]).to eql(:RED)
        expect(@limits.set_state_color("TGT1", "PKT1", "STATE1", "CONNECTED", nil)).to be_nil
        expect(item.state_colors).to_not have_key("CONNECTED")
        # state_colors remains a Hash so limits checking still works
        expect(item.state_colors).to be_a(Hash)
      end

      it "clears the color of a state accepting lowercase state names when passed nil" do
        item = @tlm.packet("TGT1", "PKT1").get_item("STATE1")
        @limits.set_state_color("TGT1", "PKT1", "STATE1", "CONNECTED", "RED")
        @limits.set_state_color("TGT1", "PKT1", "STATE1", "connected", nil)
        expect(item.state_colors).to_not have_key("CONNECTED")
      end

      it "complains about non-existent states when clearing" do
        expect { @limits.set_state_color("TGT1", "PKT1", "STATE1", "BLAH", nil) }.to raise_error(RuntimeError, "State 'BLAH' does not exist for item 'TGT1 PKT1 STATE1'")
      end
    end
  end
end
