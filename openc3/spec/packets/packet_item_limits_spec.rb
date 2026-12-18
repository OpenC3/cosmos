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
require 'openc3/packets/packet_item_limits'

module OpenC3
  describe PacketItemLimits do
    before(:each) do
      @l = PacketItemLimits.new
    end

    describe "values=" do
      it "sets the values Hash" do
        @l.values = { :DEFAULT => [0, 1, 2, 3, 4, 5] }
        expect(@l.values[:DEFAULT]).to eql [0, 1, 2, 3, 4, 5]
      end

      it "allows nil values" do
        @l.values = nil
        expect(@l.values).to be_nil
      end

      it "complains about non Hash values" do
        expect { @l.values = [] }.to raise_error(ArgumentError, "values must be a Hash but is a Array")
      end

      it "allows Hash values without a :DEFAULT key" do
        @l.values = { TVAC: [1, 2, 3, 4] }
        expect(@l.values).to eql({ TVAC: [1, 2, 3, 4] })
      end
    end

    describe "state=" do
      it "sets the state to a Symbol" do
        PacketItemLimits::LIMITS_STATES.each do |state|
          @l.state = state
          expect(@l.state).to eql state
        end
      end

      it "sets the state to nil" do
        @l.state = nil
        expect(@l.state).to be_nil
      end

      it "complains about bad Symbol states" do
        expect { @l.state = :ORANGE }.to raise_error(ArgumentError, "state must be one of #{PacketItemLimits::LIMITS_STATES} but is ORANGE")
        expect { @l.state = "RED" }.to raise_error(ArgumentError, "state must be one of #{PacketItemLimits::LIMITS_STATES} but is RED")
        expect { @l.state = 5 }.to raise_error(ArgumentError, "state must be one of #{PacketItemLimits::LIMITS_STATES} but is 5")
      end
    end

    describe "response=" do
      it "accepts LimitsResponse instances" do
        r = LimitsResponse.new()
        @l.response = r
        expect(LimitsResponse === @l.response).to be true
      end

      it "sets the response to nil" do
        @l.response = nil
        expect(@l.response).to be_nil
      end

      it "complains about non LimitsResponse responses" do
        expect { @l.response = "HI" }.to raise_error(ArgumentError, "response must be a OpenC3::LimitsResponse but is a String")
      end
    end

    describe "persistence_setting=" do
      it "accepts persistence_setting as a Fixnum" do
        persistence_setting = 1
        @l.persistence_setting = persistence_setting
        expect(@l.persistence_setting).to eql persistence_setting
      end

      it "complains about persistence_setting = nil" do
        if 0.class == Integer
          # Ruby version >= 2.4.0
          expect { @l.persistence_setting = nil }.to raise_error(ArgumentError, "persistence_setting must be an Integer but is a NilClass")
        else
          # Ruby version < 2.4.0
          expect { @l.persistence_setting = nil }.to raise_error(ArgumentError, "persistence_setting must be a Fixnum but is a NilClass")
        end
      end

      if 0.class == Integer
        # Ruby version >= 2.4.0
        it "complains about persistence_setting that aren't Integer" do
          expect { @l.persistence_setting = 5.5 }.to raise_error(ArgumentError, "persistence_setting must be an Integer but is a Float")
        end
      else
        # Ruby version < 2.4.0
        it "complains about persistence_setting that aren't Fixnum" do
          expect { @l.persistence_setting = 5.5 }.to raise_error(ArgumentError, "persistence_setting must be a Fixnum but is a Float")
        end
      end
    end

    describe "persistence_count=" do
      it "accepts persistence_count as a String" do
        persistence_count = 1
        @l.persistence_count = persistence_count
        expect(@l.persistence_count).to eql persistence_count
      end

      it "complains about persistence_count = nil" do
        if 0.class == Integer
          # Ruby version >= 2.4.0
          expect { @l.persistence_count = nil }.to raise_error(ArgumentError, "persistence_count must be an Integer but is a NilClass")
        else
          # Ruby version < 2.4.0
          expect { @l.persistence_count = nil }.to raise_error(ArgumentError, "persistence_count must be a Fixnum but is a NilClass")
        end
      end

      if 0.class == Integer
        it "complains about persistence_count that aren't Integer" do
          expect { @l.persistence_count = 5.5 }.to raise_error(ArgumentError, "persistence_count must be an Integer but is a Float")
        end
      else
        # Ruby version < 2.4.0
        it "complains about persistence_count that aren't Fixnum" do
          expect { @l.persistence_count = 5.5 }.to raise_error(ArgumentError, "persistence_count must be a Fixnum but is a Float")
        end
      end
    end

    describe "change_type=" do
      it "sets the change_type" do
        PacketItemLimits::CHANGE_TYPES.each do |change_type|
          @l.change_type = change_type
          expect(@l.change_type).to eql change_type
        end
        @l.change_type = nil
        expect(@l.change_type).to be_nil
      end

      it "complains about bad change_type" do
        expect { @l.change_type = :DELTA }.to raise_error(ArgumentError, /change_type must be one of .* but is DELTA/)
      end
    end

    describe "change_color=" do
      it "sets the change_color" do
        PacketItemLimits::CHANGE_COLORS.each do |change_color|
          @l.change_color = change_color
          expect(@l.change_color).to eql change_color
        end
        @l.change_color = nil
        expect(@l.change_color).to be_nil
      end

      it "complains about bad change_color" do
        expect { @l.change_color = :GREEN }.to raise_error(ArgumentError, /change_color must be one of .* but is GREEN/)
      end
    end

    describe "sequence_step=" do
      it "sets the sequence_step" do
        expect(@l.sequence_step).to eql 1
        @l.sequence_step = -2
        expect(@l.sequence_step).to eql(-2)
      end

      it "complains about bad sequence_step" do
        [0, 1.5, "1", nil].each do |sequence_step|
          expect { @l.sequence_step = sequence_step }.to raise_error(ArgumentError, /sequence_step must be a non-zero Integer/)
        end
      end
    end

    describe "custom" do
      before(:each) do
        stub_const("OpenC3::MyLimits", Class.new(CustomLimits))
        @custom = MyLimits.new
      end

      it "sets custom limits with their LIMITS definition" do
        @l.set_custom(:TVAC, @custom, 'my_limits.rb', ['1'])
        expect(@l.custom[:TVAC]).to be @custom
        expect(@l.custom_filename(:TVAC)).to eql 'my_limits.rb'
        expect(@l.custom_params(:TVAC)).to eql ['1']
        expect(@l.custom_filename(:OTHER)).to be_nil
        expect(@l.custom_params(:OTHER)).to eql []
      end

      it "replaces the custom limits of a limits set" do
        other = MyLimits.new
        @l.set_custom(:TVAC, @custom, 'my_limits.rb', ['1'])
        @l.set_custom(:DEFAULT, @custom, 'my_limits.rb', [])
        @l.set_custom(:TVAC, other, 'other_limits.rb', ['2'])
        expect(@l.custom).to eql({ DEFAULT: @custom, TVAC: other })
        expect(@l.custom_filename(:TVAC)).to eql 'other_limits.rb'
        expect(@l.custom_params(:TVAC)).to eql ['2']
      end

      it "drops the definitions of limits sets removed from custom" do
        @l.set_custom(:TVAC, @custom, 'my_limits.rb', ['1'])
        @l.set_custom(:DEFAULT, @custom, 'default_limits.rb', [])
        @l.custom = { TVAC: @custom }
        expect(@l.custom_filename(:TVAC)).to eql 'my_limits.rb'
        expect(@l.custom_filename(:DEFAULT)).to be_nil
        @l.custom = nil
        expect(@l.custom_filename(:TVAC)).to be_nil
        expect(@l.custom_params(:TVAC)).to eql []
      end

      it "complains about non CustomLimits in set_custom" do
        expect { @l.set_custom(:TVAC, 5, 'my_limits.rb', []) }.to raise_error(ArgumentError, /custom must be a Hash of OpenC3::CustomLimits/)
        expect(@l.custom).to be_nil
      end

      it "sets the custom Hash" do
        @l.custom = { TVAC: @custom }
        expect(@l.custom[:TVAC]).to be @custom
      end

      it "allows nil custom" do
        @l.custom = nil
        expect(@l.custom).to be_nil
      end

      it "complains about non CustomLimits values" do
        expect { @l.custom = { DEFAULT: 5 } }.to raise_error(ArgumentError, /custom must be a Hash of OpenC3::CustomLimits/)
        expect { @l.custom = [] }.to raise_error(ArgumentError, /custom must be a Hash of OpenC3::CustomLimits/)
      end

      it "accepts a PythonProxy" do
        proxy = PythonProxy.new('CustomLimits', 'my_limits.py')
        @l.custom = { DEFAULT: proxy }
        expect(@l.custom[:DEFAULT]).to be proxy
      end

      it "resolves the limits set with a DEFAULT fallback" do
        @l.custom = { TVAC: @custom }
        expect(@l.resolve_set(:TVAC)).to eql :TVAC
        expect(@l.resolve_set(:OTHER)).to eql :DEFAULT
        @l.custom = nil
        @l.values = { TVAC: [1, 2, 3, 4] }
        expect(@l.resolve_set(:TVAC)).to eql :TVAC
        expect(@l.resolve_set(:OTHER)).to eql :DEFAULT
      end

      it "returns the custom limits for a limits set" do
        default = MyLimits.new
        @l.custom = { TVAC: @custom }
        expect(@l.custom_for(:TVAC)).to be @custom
        expect(@l.custom_for(:OTHER)).to be_nil
        @l.custom = { TVAC: @custom, DEFAULT: default }
        expect(@l.custom_for(:OTHER)).to be default
        # A set with numeric values has no custom limits even if DEFAULT does
        @l.values = { NUMERIC: [1, 2, 3, 4] }
        expect(@l.custom_for(:NUMERIC)).to be_nil
      end

      it "names the custom limits class" do
        expect(PacketItemLimits.custom_name(@custom)).to eql 'MyLimits'
        expect(PacketItemLimits.custom_name(PythonProxy.new('CustomLimits', 'temp_rise_limits.py'))).to eql 'TempRiseLimits'
      end

      it "defines the states custom limits can return" do
        expect(PacketItemLimits::CUSTOM_STATES).to include(:RED, :RED_LOW, :YELLOW_HIGH, :GREEN, :BLUE, nil)
        expect(PacketItemLimits::CUSTOM_STATES).not_to include(:STALE)
      end

      it "keeps the same custom objects in a clone" do
        @l.set_custom(:TVAC, @custom, 'my_limits.rb', ['1'])
        l2 = @l.clone
        expect(l2.custom[:TVAC]).to be @custom
        expect(l2.custom_filename(:TVAC)).to eql 'my_limits.rb'
        expect(l2.custom_params(:TVAC)).to eql ['1']
        l2.set_custom(:OTHER, MyLimits.new, 'other_limits.rb', [])
        expect(@l.custom.keys).to eql [:TVAC]
        expect(@l.custom_filename(:OTHER)).to be_nil
      end

      it "includes the custom limits in as_json" do
        @l.set_custom(:TVAC, @custom, 'my_limits.rb', ['1'])
        expect(@l.as_json['custom']).to eql({ 'TVAC' => { 'custom' => 'MyLimits', 'filename' => 'my_limits.rb', 'params' => ['1'] } })
        expect(PacketItemLimits.new.as_json).not_to have_key('custom')
      end

      it "ignores the custom limits in from_json" do
        @l.custom = { TVAC: @custom }
        expect(PacketItemLimits.from_json(@l.as_json).custom).to be_nil
      end
    end

    describe "clone" do
      it "duplicates the entire Limits" do
        l2 = @l.clone
        expect(@l.values).to eql l2.values
        expect(@l.response).to eql l2.response
        expect(@l.state).to eql l2.state
        expect(@l.persistence_count).to eql l2.persistence_count
        expect(@l.persistence_setting).to eql l2.persistence_setting
      end

      it "duplicates the state colors of each limits set" do
        @l.state_colors = { DEFAULT: {}, TVAC: { "ON" => :RED } }
        l2 = @l.clone
        expect(l2.state_colors).to eql @l.state_colors
        l2.state_colors[:TVAC]["OFF"] = :GREEN
        expect(@l.state_colors[:TVAC]).to eql({ "ON" => :RED })
      end
    end

    describe "state_colors=" do
      it "complains about state_colors that aren't Hashes" do
        expect { @l.state_colors = [] }.to raise_error(ArgumentError, "state_colors must be a Hash but is a Array")
      end

      it "sets the state_colors to nil" do
        @l.state_colors = { DEFAULT: {} }
        @l.state_colors = nil
        expect(@l.state_colors).to be_nil
      end
    end

    describe "as_json" do
      it "creates a Hash" do
        @l.enabled = true
        @l.values = { :DEFAULT => [0, 1, 2, 3, 4, 5] }
        @l.state = :RED_LOW
        r = LimitsResponse.new()
        @l.response = r
        @l.persistence_setting = 1
        @l.persistence_count = 2

        hash = @l.as_json()
        expect(hash.keys.length).to eql 6
        expect(hash.keys).to include('values', 'enabled', 'state', 'response', 'persistence_setting', 'persistence_count')
        expect(hash["enabled"]).to be true
        expect(hash["values"]).to include(:DEFAULT => [0, 1, 2, 3, 4, 5])
        expect(hash["state"]).to eql :RED_LOW
        expect(hash["response"]).to match("LimitsResponse")
        expect(hash["persistence_setting"]).to eql 1
        expect(hash["persistence_count"]).to eql 2
      end

      it "creates a Hash without a response" do
        @l.enabled = false
        @l.values = { :DEFAULT => [0, 1, 2, 3, 4, 5] }
        @l.state = :RED_LOW
        @l.persistence_setting = 1
        @l.persistence_count = 2

        hash = @l.as_json()
        expect(hash["enabled"]).to be false
        expect(hash["values"]).to include(:DEFAULT => [0, 1, 2, 3, 4, 5])
        expect(hash["state"]).to eql :RED_LOW
        expect(hash["response"]).to be_nil
        expect(hash["persistence_setting"]).to eql 1
        expect(hash["persistence_count"]).to eql 2
      end

      it "includes sequence change limits" do
        @l.change_type = :SEQUENCE
        @l.change_color = :RED
        @l.sequence_step = 2
        hash = @l.as_json()
        expect(hash["change_type"]).to eql "SEQUENCE"
        expect(hash["change_color"]).to eql "RED"
        expect(hash["sequence_step"]).to eql 2
      end

      it "includes non-sequence change limits without a step" do
        @l.change_type = :STATIC
        @l.change_color = :YELLOW
        hash = @l.as_json()
        expect(hash["change_type"]).to eql "STATIC"
        expect(hash["change_color"]).to eql "YELLOW"
        expect(hash.keys).not_to include("sequence_step")
      end
    end

    describe "self.from_json" do
      it "converts empty object from JSON" do
        pil = PacketItemLimits.from_json(@l.as_json())
        expect(pil.enabled).to eql @l.enabled
        expect(pil.values).to eql @l.values
        expect(pil.state).to eql @l.state
        # We don't reconsitute the LimitsResponse
        expect(pil.persistence_setting).to eql @l.persistence_setting
        expect(pil.persistence_count).to eql @l.persistence_count
      end

      it "converts populated object from JSON" do
        @l.enabled = true
        @l.values = { :DEFAULT => [0, 1, 4, 5, 2, 3], :TVAC => [0, 1, 4, 5, 2, 3] }
        @l.state = :RED_LOW
        r = LimitsResponse.new()
        @l.response = r
        @l.persistence_setting = 10
        @l.persistence_count = 20
        pil = PacketItemLimits.from_json(@l.as_json())
        expect(pil.enabled).to eql @l.enabled
        expect(pil.values).to eql @l.values
        expect(pil.state).to eql @l.state
        # We don't reconsitute the LimitsResponse
        expect(pil.persistence_setting).to eql @l.persistence_setting
        expect(pil.persistence_count).to eql @l.persistence_count
      end

      it "converts state colors from JSON" do
        @l.state_colors = { DEFAULT: {}, TVAC: { "ON" => :RED, "OFF" => :BLUE } }
        json = @l.as_json()
        expect(json['state_colors']).to eql({ 'DEFAULT' => {}, 'TVAC' => { 'ON' => 'RED', 'OFF' => 'BLUE' } })
        pil = PacketItemLimits.from_json(JSON.parse(JSON.generate(json)))
        expect(pil.state_colors).to eql @l.state_colors
      end
    end
  end
end
