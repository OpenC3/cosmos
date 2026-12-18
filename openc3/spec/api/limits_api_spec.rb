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
require 'openc3/api/limits_api'
require 'openc3/api/target_api'
require 'openc3/io/json_drb'
require 'openc3/script/extract'
require 'openc3/utilities/authorization'
require 'openc3/microservices/interface_microservice'
require 'openc3/microservices/decom_microservice'

module OpenC3
  describe Api do
    class ApiTest
      include Extract
      include Api
      include Authorization
    end

    before(:each) do
      @redis = mock_redis()
      setup_system()
      local_s3()

      %w(INST SYSTEM).each do |target|
        model = TargetModel.new(folder_name: target, name: target, scope: "DEFAULT")
        model.create
        model.update_store(System.new([target], File.join(SPEC_DIR, 'install', 'config', 'targets')))
      end

      @api = ApiTest.new
    end

    # Helper to setup DecomMicroservice for tests that need it
    def with_decom_microservice
      allow_any_instance_of(OpenC3::Interface).to receive(:connected?).and_return(true)
      allow_any_instance_of(OpenC3::Interface).to receive(:read_interface) { sleep(0.01) until @im_shutdown }

      model = MicroserviceModel.new(name: "DEFAULT__DECOM__INST_INT", scope: "DEFAULT", topics: ["DEFAULT__TELEMETRY__{INST}__HEALTH_STATUS"], target_names: ["INST"])
      model.create
      @dm = DecomMicroservice.new("DEFAULT__DECOM__INST_INT")
      @dm_thread = Thread.new { @dm.run }
      sleep 0.01 # Allow the threads to run
      yield
    ensure
      @dm.shutdown if @dm
      @dm_thread.join if @dm_thread
    end

    def add_change_limits(item_name)
      packet = TargetModel.packet("INST", "HEALTH_STATUS", scope: "DEFAULT")
      item = packet['items'].find { |packet_item| packet_item['name'] == item_name }
      item['limits'] = { 'enabled' => true, 'persistence_setting' => 1, 'DEFAULT' => { 'change_type' => 'SEQUENCE', 'change_color' => 'RED' } }
      TargetModel.set_packet("INST", "HEALTH_STATUS", packet, scope: "DEFAULT")
    end

    def add_custom_limits(item_name, limits_set)
      packet = TargetModel.packet("INST", "HEALTH_STATUS", scope: "DEFAULT")
      item = packet['items'].find { |packet_item| packet_item['name'] == item_name }
      item['limits'][limits_set] = { 'custom' => 'TempRiseLimits', 'filename' => 'temp_rise_limits.rb', 'params' => ['4.0'] }
      TargetModel.set_packet("INST", "HEALTH_STATUS", packet, scope: "DEFAULT")
    end

    describe "get_limits" do
      it "complains about non-existent targets" do
        expect { @api.get_limits("BLAH", "HEALTH_STATUS", "TEMP1") }.to raise_error(RuntimeError, "Packet definition 'BLAH HEALTH_STATUS' does not exist")
      end

      it "complains about non-existent packets" do
        expect { @api.get_limits("INST", "BLAH", "TEMP1") }.to raise_error(RuntimeError, "Packet definition 'INST BLAH' does not exist")
      end

      it "complains about non-existent items" do
        expect { @api.get_limits("INST", "HEALTH_STATUS", "BLAH") }.to raise_error(RuntimeError, "Item 'INST HEALTH_STATUS BLAH' does not exist (TargetModel)")
      end

      it "gets limits for an item" do
        expect(@api.get_limits("INST", "HEALTH_STATUS", "TEMP1")).to \
          eql({ 'DEFAULT' => [-80.0, -70.0, 60.0, 80.0, -20.0, 20.0], 'TVAC' => [-80.0, -30.0, 30.0, 80.0] })
      end

      it "skips change limits which have no numeric values" do
        add_change_limits("TEMP1")
        expect(@api.get_limits("INST", "HEALTH_STATUS", "TEMP1")).to eql({})
      end

      it "skips custom limits which have no numeric values" do
        add_custom_limits("TEMP1", 'TVAC')
        expect(@api.get_limits("INST", "HEALTH_STATUS", "TEMP1")).to eql({ 'DEFAULT' => [-80.0, -70.0, 60.0, 80.0, -20.0, 20.0] })
      end

      it "gets limits for a LATEST item" do
        with_decom_microservice do
          packet = System.telemetry.packet('INST', 'HEALTH_STATUS')
          packet.received_time = Time.now.sys
          TelemetryDecomTopic.write_packet(packet, scope: "DEFAULT")
          sleep 0.01 # Allow the write to happen

          expect(@api.get_limits("INST", "LATEST", "TEMP1")).to \
            eql({ 'DEFAULT' => [-80.0, -70.0, 60.0, 80.0, -20.0, 20.0], 'TVAC' => [-80.0, -30.0, 30.0, 80.0] })
        end
      end

      it "resolves a LATEST item in the requested scope" do
        model = TargetModel.new(folder_name: 'INST', name: 'INST', scope: "OTHER")
        model.create
        model.update_store(System.new(['INST'], File.join(SPEC_DIR, 'install', 'config', 'targets')))
        expect(CvtModel).to receive(:determine_latest_packet_for_item).with('INST', 'TEMP1', cache_timeout: nil, scope: 'OTHER').and_call_original
        expect(@api.get_limits("INST", "LATEST", "TEMP1", scope: "OTHER")).to \
          eql({ 'DEFAULT' => [-80.0, -70.0, 60.0, 80.0, -20.0, 20.0], 'TVAC' => [-80.0, -30.0, 30.0, 80.0] })
      end

      it "authorizes the resolved packet rather than LATEST" do
        allow(CvtModel).to receive(:determine_latest_packet_for_item).and_return('HEALTH_STATUS')
        expect(@api).to receive(:authorize).with(hash_including(target_name: 'INST', packet_name: 'HEALTH_STATUS'))
        @api.get_limits("inst", "latest", "temp1")
      end

      it "gets limits for a LATEST item using the scope argument" do
        # The API server doesn't set $openc3_scope so the scope argument must be used
        with_decom_microservice do
          packet = System.telemetry.packet('INST', 'HEALTH_STATUS')
          packet.received_time = Time.now.sys
          TelemetryDecomTopic.write_packet(packet, scope: "DEFAULT")
          sleep 0.01 # Allow the write to happen

          saved_scope = $openc3_scope
          $openc3_scope = nil
          begin
            expect(@api.get_limits("INST", "LATEST", "TEMP1", scope: "DEFAULT")).to \
              eql({ 'DEFAULT' => [-80.0, -70.0, 60.0, 80.0, -20.0, 20.0], 'TVAC' => [-80.0, -30.0, 30.0, 80.0] })
          ensure
            $openc3_scope = saved_scope
          end
        end
      end
    end

    describe "set_limits" do
      it "complains about non-existent targets" do
        expect { @api.set_limits("BLAH", "HEALTH_STATUS", "TEMP1", 0.0, 10.0, 20.0, 30.0) }.to raise_error(RuntimeError, "Packet definition 'BLAH HEALTH_STATUS' does not exist")
      end

      it "complains about non-existent packets" do
        expect { @api.set_limits("INST", "BLAH", "TEMP1", 0.0, 10.0, 20.0, 30.0) }.to raise_error(RuntimeError, "Packet definition 'INST BLAH' does not exist")
      end

      it "complains about non-existent items" do
        expect { @api.set_limits("INST", "HEALTH_STATUS", "BLAH", 0.0, 10.0, 20.0, 30.0) }.to raise_error(RuntimeError, "Item 'INST HEALTH_STATUS BLAH' does not exist while setting limits")
      end

      it "creates a CUSTOM limits set" do
        @api.set_limits("INST", "HEALTH_STATUS", "TEMP1", 0.0, 10.0, 20.0, 30.0)
        expect(@api.get_limits("INST", "HEALTH_STATUS", "TEMP1")['CUSTOM']).to eql([0.0, 10.0, 20.0, 30.0])
      end

      it "logs the limits with their names" do
        messages = []
        allow(Logger).to receive(:info) { |message, **| messages << message }
        @api.set_limits("INST", "HEALTH_STATUS", "TEMP1", 0.0, 10.0, 20.0, 30.0)
        @api.set_limits("INST", "HEALTH_STATUS", "TEMP1", 0.0, 1.0, 4.0, 5.0, 2.0, 3.0, 'DEFAULT', 10, false)
        expected = [
          "Setting 'INST HEALTH_STATUS TEMP1' limits to red_low: 0.0, yellow_low: 10.0, yellow_high: 20.0, red_high: 30.0 " \
          "in set CUSTOM with persistence  as enabled true",
          "Setting 'INST HEALTH_STATUS TEMP1' limits to red_low: 0.0, yellow_low: 1.0, yellow_high: 4.0, red_high: 5.0, " \
          "green_low: 2.0, green_high: 3.0 in set DEFAULT with persistence 10 as enabled false",
        ]
        expect(messages).to eql(expected)
      end

      it "complains about items with change limits" do
        add_change_limits("TEMP1")
        expect { @api.set_limits("INST", "HEALTH_STATUS", "TEMP1", 0.0, 10.0, 20.0, 30.0) }.to \
          raise_error(RuntimeError, "Cannot set_limits on item 'INST HEALTH_STATUS TEMP1' with SEQUENCE limits")
      end

      it "complains about a limits set with custom limits" do
        add_custom_limits("TEMP1", 'TVAC')
        expect { @api.set_limits("INST", "HEALTH_STATUS", "TEMP1", 0.0, 10.0, 20.0, 30.0, nil, nil, 'TVAC') }.to \
          raise_error(RuntimeError, "Cannot set_limits on item 'INST HEALTH_STATUS TEMP1' with custom limits in TVAC")
        # Other limits sets can still be set
        @api.set_limits("INST", "HEALTH_STATUS", "TEMP1", 0.0, 10.0, 20.0, 30.0, nil, nil, 'DEFAULT')
      end

      it "complains about a lower case limits set with custom limits" do
        add_custom_limits("TEMP1", 'TVAC')
        expect { @api.set_limits("INST", "HEALTH_STATUS", "TEMP1", 0.0, 10.0, 20.0, 30.0, nil, nil, 'tvac') }.to \
          raise_error(RuntimeError, "Cannot set_limits on item 'INST HEALTH_STATUS TEMP1' with custom limits in tvac")
      end

      it "complains about invalid limits" do
        expect { @api.set_limits("INST", "HEALTH_STATUS", "TEMP1", 2.0, 1.0, 4.0, 5.0)  }.to raise_error(RuntimeError, /Invalid limits specified/)
        expect { @api.set_limits("INST", "HEALTH_STATUS", "TEMP1", 0.0, 1.0, 2.0, 3.0, 4.0, 5.0)  }.to raise_error(RuntimeError, /Invalid limits specified/)
      end

      it "sets undefined (nil) red and yellow limits" do
        @api.set_limits("INST", "HEALTH_STATUS", "TEMP1", nil, 10.0, 20.0, nil)
        expect(@api.get_limits("INST", "HEALTH_STATUS", "TEMP1")['CUSTOM']).to eql([nil, 10.0, 20.0, nil])
        @api.set_limits("INST", "HEALTH_STATUS", "TEMP1", nil, nil, 20.0, 30.0, 0.0, 10.0)
        expect(@api.get_limits("INST", "HEALTH_STATUS", "TEMP1")['CUSTOM']).to eql([nil, nil, 20.0, 30.0, 0.0, 10.0])
        event = LimitsEventTopic.read("0-0", scope: "DEFAULT")[-1][1]
        expect(event['red_low']).to be_nil
        expect(event['yellow_low']).to be_nil
        expect(event['yellow_high']).to eql 20.0
        expect(event['message']).to include("limits to red_low: nil, yellow_low: nil, yellow_high: 20.0, red_high: 30.0, green_low: 0.0, green_high: 10.0")
      end

      it "complains if all the red and yellow limits are nil" do
        expect { @api.set_limits("INST", "HEALTH_STATUS", "TEMP1", nil, nil, nil, nil) }.to \
          raise_error(RuntimeError, /At least one red or yellow limit must be defined/)
      end

      it "complains about invalid limits with nil limits" do
        expect { @api.set_limits("INST", "HEALTH_STATUS", "TEMP1", nil, 30.0, 20.0, nil) }.to raise_error(RuntimeError, /Ensure yellow limits are within red limits/)
        expect { @api.set_limits("INST", "HEALTH_STATUS", "TEMP1", 30.0, nil, nil, 20.0) }.to raise_error(RuntimeError, /Ensure yellow limits are within red limits/)
        expect { @api.set_limits("INST", "HEALTH_STATUS", "TEMP1", nil, 10.0, 20.0, nil, 0.0, 15.0) }.to raise_error(RuntimeError, /Ensure green limits are within yellow limits/)
        expect { @api.set_limits("INST", "HEALTH_STATUS", "TEMP1", "10", 20.0, 30.0, 40.0) }.to raise_error(RuntimeError, /Limits must be numbers or nil/)
      end

      it "overrides existing limits" do
        item = @api.get_item("INST", "HEALTH_STATUS", "TEMP1")
        expect(item['limits']['persistence_setting']).to_not eql(10)
        expect(item['limits']['enabled']).to be true
        @api.set_limits("INST", "HEALTH_STATUS", "TEMP1", 0.0, 1.0, 4.0, 5.0, 2.0, 3.0, 'DEFAULT', 10, false)
        item = @api.get_item("INST", "HEALTH_STATUS", "TEMP1")
        expect(item['limits']['persistence_setting']).to eql(10)
        expect(item['limits']['enabled']).to be false
        expect(item['limits']['DEFAULT']).to eql({ 'red_low' => 0.0, 'yellow_low' => 1.0, 'yellow_high' => 4.0,
                                                   'red_high' => 5.0, 'green_low' => 2.0, 'green_high' => 3.0 })
        # Verify it also works with symbols for the set
        @api.set_limits("INST", "HEALTH_STATUS", "TEMP1", 1.0, 2.0, 5.0, 6.0, 3.0, 4.0, :DEFAULT, 10, false)
        item = @api.get_item("INST", "HEALTH_STATUS", "TEMP1")
        expect(item['limits']['persistence_setting']).to eql(10)
        expect(item['limits']['enabled']).to be false
        expect(item['limits']['DEFAULT']).to eql({ 'red_low' => 1.0, 'yellow_low' => 2.0, 'yellow_high' => 5.0,
                                                  'red_high' => 6.0, 'green_low' => 3.0, 'green_high' => 4.0 })
      end
    end

    describe "set_state_color" do
      it "complains about non-existent targets" do
        expect { @api.set_state_color("BLAH", "HEALTH_STATUS", "GROUND1STATUS", "CONNECTED", "RED") }.to raise_error(RuntimeError, "Packet definition 'BLAH HEALTH_STATUS' does not exist")
      end

      it "complains about non-existent packets" do
        expect { @api.set_state_color("INST", "BLAH", "GROUND1STATUS", "CONNECTED", "RED") }.to raise_error(RuntimeError, "Packet definition 'INST BLAH' does not exist")
      end

      it "complains about non-existent items" do
        expect { @api.set_state_color("INST", "HEALTH_STATUS", "BLAH", "CONNECTED", "RED") }.to raise_error(RuntimeError, "Item 'INST HEALTH_STATUS BLAH' does not exist while setting state color")
      end

      it "complains about non-existent states" do
        expect { @api.set_state_color("INST", "HEALTH_STATUS", "GROUND1STATUS", "BLAH", "RED") }.to raise_error(RuntimeError, "State 'BLAH' does not exist for item 'INST HEALTH_STATUS GROUND1STATUS'")
      end

      it "complains about invalid colors" do
        expect { @api.set_state_color("INST", "HEALTH_STATUS", "GROUND1STATUS", "CONNECTED", "PURPLE") }.to raise_error(RuntimeError, "Invalid state color 'PURPLE'. Must be one of GREEN, YELLOW, RED, BLUE.")
      end

      it "changes the color of a state" do
        item = @api.get_item("INST", "HEALTH_STATUS", "GROUND1STATUS")
        expect(item['states']['CONNECTED']['color']).to eql("GREEN")
        @api.set_state_color("INST", "HEALTH_STATUS", "GROUND1STATUS", "CONNECTED", "RED")
        item = @api.get_item("INST", "HEALTH_STATUS", "GROUND1STATUS")
        expect(item['states']['CONNECTED']['color']).to eql("RED")
        expect(item['limits']['enabled']).to be true
      end

      it "accepts lowercase state names and colors" do
        @api.set_state_color("INST", "HEALTH_STATUS", "GROUND1STATUS", "connected", "yellow")
        item = @api.get_item("INST", "HEALTH_STATUS", "GROUND1STATUS")
        expect(item['states']['CONNECTED']['color']).to eql("YELLOW")
      end

      it "writes a LIMITS_STATE_COLOR event" do
        @api.set_state_color("INST", "HEALTH_STATUS", "GROUND1STATUS", "UNAVAILABLE", "RED")
        event = @api.get_limits_events.last[1]
        expect(event['type']).to eql("LIMITS_STATE_COLOR")
        expect(event['target_name']).to eql("INST")
        expect(event['packet_name']).to eql("HEALTH_STATUS")
        expect(event['item_name']).to eql("GROUND1STATUS")
        expect(event['state_name']).to eql("UNAVAILABLE")
        expect(event['color']).to eql("RED")
      end

      it "updates the running decom microservice in realtime" do
        with_decom_microservice do
          @api.set_state_color("INST", "HEALTH_STATUS", "GROUND1STATUS", "CONNECTED", "RED")
          sleep 0.05 # Allow the event to be processed
          item = System.telemetry.packet('INST', 'HEALTH_STATUS').get_item('GROUND1STATUS')
          expect(item.state_colors['CONNECTED']).to eql(:RED)
        end
      end

      it "clears the color of a state when passed nil" do
        @api.set_state_color("INST", "HEALTH_STATUS", "GROUND1STATUS", "CONNECTED", "RED")
        item = @api.get_item("INST", "HEALTH_STATUS", "GROUND1STATUS")
        expect(item['states']['CONNECTED']['color']).to eql("RED")
        @api.set_state_color("INST", "HEALTH_STATUS", "GROUND1STATUS", "CONNECTED", nil)
        item = @api.get_item("INST", "HEALTH_STATUS", "GROUND1STATUS")
        expect(item['states']['CONNECTED']).to_not have_key('color')
      end

      it "does not validate the color when clearing" do
        expect { @api.set_state_color("INST", "HEALTH_STATUS", "GROUND1STATUS", "CONNECTED", nil) }.to_not raise_error
      end

      it "complains about non-existent states when clearing" do
        expect { @api.set_state_color("INST", "HEALTH_STATUS", "GROUND1STATUS", "BLAH", nil) }.to raise_error(RuntimeError, /State 'BLAH' does not exist/)
      end

      it "writes a LIMITS_STATE_COLOR event with nil color when clearing" do
        @api.set_state_color("INST", "HEALTH_STATUS", "GROUND1STATUS", "UNAVAILABLE", nil)
        event = @api.get_limits_events.last[1]
        expect(event['type']).to eql("LIMITS_STATE_COLOR")
        expect(event['state_name']).to eql("UNAVAILABLE")
        expect(event).to have_key('color') # Key present with an explicit nil, matching the Python test
        expect(event['color']).to be_nil
      end
    end

    describe "LATEST limits changes" do
      it "enables and disables limits in every packet which contains the item" do
        packet_names = TargetModel.get_item_to_packet_map('INST', scope: 'DEFAULT')['CCSDSSEQCNT']
        expect(packet_names.length).to be > 1
        @api.disable_limits("INST LATEST CCSDSSEQCNT")
        packet_names.each do |packet_name|
          expect(@api.limits_enabled?("INST", packet_name, "CCSDSSEQCNT")).to be false
        end
        @api.enable_limits("INST", "LATEST", "CCSDSSEQCNT")
        packet_names.each do |packet_name|
          expect(@api.limits_enabled?("INST", packet_name, "CCSDSSEQCNT")).to be true
        end
      end

      it "sets limits through LATEST" do
        @api.set_limits("INST", "LATEST", "TEMP1", 0.0, 10.0, 20.0, 30.0)
        expect(@api.get_limits("INST", "HEALTH_STATUS", "TEMP1")['CUSTOM']).to eql([0.0, 10.0, 20.0, 30.0])
      end

      it "sets limits in no packet if any packet fails" do
        allow(TargetModel).to receive(:get_item_to_packet_map).and_return({ 'TEMP1' => ['HEALTH_STATUS', 'MECH'] })
        expect { @api.set_limits("INST", "LATEST", "TEMP1", 0.0, 10.0, 20.0, 30.0) }.to \
          raise_error(RuntimeError, "Item 'INST MECH TEMP1' does not exist while setting limits")
        expect(@api.get_limits("INST", "HEALTH_STATUS", "TEMP1")['CUSTOM']).to be_nil
      end

      it "sets the state color in every packet which contains the item" do
        packet_names = TargetModel.get_item_to_packet_map('INST', scope: 'DEFAULT')['CCSDSTYPE']
        expect(packet_names.length).to be > 1
        @api.set_state_color("INST", "LATEST", "CCSDSTYPE", "TLM", "GREEN")
        packet_names.each do |packet_name|
          item = TargetModel.packet_item("INST", packet_name, "CCSDSTYPE", scope: "DEFAULT")
          expect(item['states']['TLM']['color']).to eql('GREEN')
        end
      end
    end

    describe "get_limits_groups" do
      it "returns an empty hash with no groups" do
        # Remove all limits_groups
        @redis.del("DEFAULT__limits_groups")
        expect(@api.get_limits_groups).to eql({})
      end

      it "returns all the limits groups" do
        expect(@api.get_limits_groups).to eql({ "FIRST" => [%w(INST HEALTH_STATUS TEMP1), %w(INST HEALTH_STATUS TEMP3)],
                                                "SECOND" => [%w(INST HEALTH_STATUS TEMP2), %w(INST HEALTH_STATUS TEMP4)] })
      end

      it "returns the limits groups of a target" do
        Store.hset("DEFAULT__limits_groups", "INST__THIRD", JSON.generate([%w(INST HEALTH_STATUS TEMP1)]))
        expect(@api.get_limits_groups("system").keys).to eql %w(FIRST SECOND)
        expect(@api.get_limits_groups("INST")).to eql({ "THIRD" => [%w(INST HEALTH_STATUS TEMP1)] })
        expect(@api.get_limits_groups("INST2")).to eql({})
        # An empty target name is a target with no groups, not an omitted one
        expect(@api.get_limits_groups("")).to eql({})
      end

      it "keys a group name several targets define by target" do
        Store.hset("DEFAULT__limits_groups", "INST__FIRST", JSON.generate([%w(INST HEALTH_STATUS TEMP2)]))
        expect(@api.get_limits_groups).to eql({ "SYSTEM__FIRST" => [%w(INST HEALTH_STATUS TEMP1), %w(INST HEALTH_STATUS TEMP3)],
                                                "INST__FIRST" => [%w(INST HEALTH_STATUS TEMP2)],
                                                "SECOND" => [%w(INST HEALTH_STATUS TEMP2), %w(INST HEALTH_STATUS TEMP4)] })
      end
    end

    describe "enable_limits_group" do
      it "complains about undefined limits groups" do
        expect { @api.enable_limits_group("MINE") }.to raise_error(RuntimeError, "LIMITS_GROUP MINE undefined. Ensure your telemetry definition contains the line: LIMITS_GROUP MINE")
      end

      it "enables limits for all items in the group" do
        @api.disable_limits("INST", "HEALTH_STATUS", "TEMP1")
        @api.disable_limits("INST", "HEALTH_STATUS", "TEMP3")
        expect(@api.limits_enabled?("INST", "HEALTH_STATUS", "TEMP1")).to be false
        expect(@api.limits_enabled?("INST", "HEALTH_STATUS", "TEMP3")).to be false
        @api.enable_limits_group("FIRST")
        expect(@api.limits_enabled?("INST", "HEALTH_STATUS", "TEMP1")).to be true
        expect(@api.limits_enabled?("INST", "HEALTH_STATUS", "TEMP3")).to be true
      end

      it "takes the target name and group name" do
        @api.disable_limits("INST", "HEALTH_STATUS", "TEMP1")
        @api.enable_limits_group("system", "first")
        expect(@api.limits_enabled?("INST", "HEALTH_STATUS", "TEMP1")).to be true
        expect { @api.enable_limits_group("INST", "FIRST") }.to raise_error(RuntimeError, "LIMITS_GROUP INST FIRST undefined. Ensure target INST contains the line: LIMITS_GROUP FIRST")
        # An empty target name is not an omitted one
        expect { @api.disable_limits_group("", "FIRST") }.to raise_error(RuntimeError, /LIMITS_GROUP  FIRST undefined/)
        expect(@api.limits_enabled?("INST", "HEALTH_STATUS", "TEMP1")).to be true
      end

      it "complains about the wrong number of arguments" do
        expect { @api.enable_limits_group() }.to raise_error(/Invalid number of arguments \(0\) passed to enable_limits_group\(\)/)
        expect { @api.enable_limits_group("A", "B", "C") }.to raise_error(/Invalid number of arguments \(3\) passed to enable_limits_group\(\)/)
      end

      it "requires the target name for a group name several targets define" do
        Store.hset("DEFAULT__limits_groups", "INST__FIRST", JSON.generate([%w(INST HEALTH_STATUS TEMP2)]))
        expect { @api.enable_limits_group("FIRST") }.to raise_error(RuntimeError, "LIMITS_GROUP FIRST is defined by targets INST, SYSTEM. Specify the target name and the group name, e.g. ('INST', 'FIRST').")
        @api.disable_limits("INST", "HEALTH_STATUS", "TEMP2")
        @api.disable_limits("INST", "HEALTH_STATUS", "TEMP1")
        @api.enable_limits_group("INST", "FIRST")
        expect(@api.limits_enabled?("INST", "HEALTH_STATUS", "TEMP2")).to be true
        expect(@api.limits_enabled?("INST", "HEALTH_STATUS", "TEMP1")).to be false
        # The key get_limits_groups returns also works
        @api.enable_limits_group("SYSTEM__FIRST")
        expect(@api.limits_enabled?("INST", "HEALTH_STATUS", "TEMP1")).to be true
      end

      it "enables a group stored before groups were owned by a target" do
        Store.hset("DEFAULT__limits_groups", "LEGACY", JSON.generate([%w(INST HEALTH_STATUS TEMP2)]))
        @api.disable_limits("INST", "HEALTH_STATUS", "TEMP2")
        @redis.del("DEFAULT__openc3_limits_events")
        @api.enable_limits_group("LEGACY")
        expect(@api.limits_enabled?("INST", "HEALTH_STATUS", "TEMP2")).to be true
        event = LimitsEventTopic.read("0-0", scope: "DEFAULT")[0][1]
        expect(event["group_name"]).to eql "LEGACY"
        expect(event).to_not have_key("target_name")
      end
    end

    describe "disable_limits_group" do
      it "complains about undefined limits groups" do
        expect { @api.disable_limits_group("MINE") }.to raise_error(RuntimeError, "LIMITS_GROUP MINE undefined. Ensure your telemetry definition contains the line: LIMITS_GROUP MINE")
      end

      it "disables limits for all items in the group" do
        @api.enable_limits("INST", "HEALTH_STATUS", "TEMP1")
        @api.enable_limits("INST", "HEALTH_STATUS", "TEMP3")
        expect(@api.limits_enabled?("INST", "HEALTH_STATUS", "TEMP1")).to be true
        expect(@api.limits_enabled?("INST", "HEALTH_STATUS", "TEMP3")).to be true
        @api.disable_limits_group("FIRST")
        expect(@api.limits_enabled?("INST", "HEALTH_STATUS", "TEMP1")).to be false
        expect(@api.limits_enabled?("INST", "HEALTH_STATUS", "TEMP3")).to be false
      end

      it "disables limits for every item below a nested group" do
        Store.hset("DEFAULT__limits_groups", "INST__SPACECRAFT", JSON.generate([["SYSTEM", "LIMITS_GROUP", "FIRST"], ["INST", "HEALTH_STATUS", "TEMP2"]]))
        @api.enable_limits_group("SPACECRAFT")
        %w(TEMP1 TEMP2 TEMP3).each { |item| expect(@api.limits_enabled?("INST", "HEALTH_STATUS", item)).to be true }
        @api.disable_limits_group("SPACECRAFT")
        %w(TEMP1 TEMP2 TEMP3).each { |item| expect(@api.limits_enabled?("INST", "HEALTH_STATUS", item)).to be false }
        expect(@api.limits_enabled?("INST", "HEALTH_STATUS", "TEMP4")).to be true
      end

      it "only changes the items directly in the group with cascade false" do
        Store.hset("DEFAULT__limits_groups", "INST__SPACECRAFT", JSON.generate([["SYSTEM", "LIMITS_GROUP", "FIRST"], ["INST", "HEALTH_STATUS", "TEMP2"]]))
        @redis.del("DEFAULT__openc3_limits_events")
        @api.disable_limits_group("INST", "SPACECRAFT", cascade: false)
        # FIRST contains TEMP1 and TEMP3
        expect(@api.limits_enabled?("INST", "HEALTH_STATUS", "TEMP1")).to be true
        expect(@api.limits_enabled?("INST", "HEALTH_STATUS", "TEMP2")).to be false
        expect(@api.limits_enabled?("INST", "HEALTH_STATUS", "TEMP3")).to be true
        settings = Store.hgetall("DEFAULT__current_limits_settings").transform_values { |v| JSON.parse(v) }
        expect(settings["INST__HEALTH_STATUS__TEMP2"]['enabled']).to be false
        expect(settings.dig("INST__HEALTH_STATUS__TEMP1", 'enabled')).to_not be false
        event = LimitsEventTopic.read("0-0", scope: "DEFAULT")[-1][1]
        expect(event["cascade"]).to be false
        expect(event["message"]).to eql "Disabling Limits Group: INST SPACECRAFT (not nested groups)"

        @api.disable_limits_group("INST", "SPACECRAFT")
        %w(TEMP1 TEMP2 TEMP3).each { |item| expect(@api.limits_enabled?("INST", "HEALTH_STATUS", item)).to be false }
        @api.enable_limits_group("INST", "SPACECRAFT", cascade: false)
        expect(@api.limits_enabled?("INST", "HEALTH_STATUS", "TEMP1")).to be false
        expect(@api.limits_enabled?("INST", "HEALTH_STATUS", "TEMP2")).to be true
        # Only an event which doesn't cascade says so
        @api.enable_limits_group("INST", "SPACECRAFT")
        expect(LimitsEventTopic.read("0-0", scope: "DEFAULT")[-1][1]).to_not have_key("cascade")
        expect(@api.limits_enabled?("INST", "HEALTH_STATUS", "TEMP1")).to be true
      end

      it "disables a group of only nested groups itself with cascade false" do
        Store.hset("DEFAULT__limits_groups", "INST__ALL", JSON.generate([["SYSTEM", "LIMITS_GROUP", "FIRST"]]))
        @api.disable_limits_group("INST", "ALL", cascade: false)
        # FIRST and its items are unchanged
        expect(@api.limits_enabled?("INST", "HEALTH_STATUS", "TEMP1")).to be true
        expect(LimitsEventTopic.limits_group_settings(scope: "DEFAULT")).to eql({ "INST__ALL" => { 'enabled' => false } })
        # Enabling clears the flag so the group follows its members again
        @api.enable_limits_group("INST", "ALL")
        expect(LimitsEventTopic.limits_group_settings(scope: "DEFAULT")).to eql({})
      end

      it "takes cascade with just the group name" do
        Store.hset("DEFAULT__limits_groups", "INST__SPACECRAFT", JSON.generate([["SYSTEM", "LIMITS_GROUP", "FIRST"], ["INST", "HEALTH_STATUS", "TEMP2"]]))
        @api.disable_limits_group("SPACECRAFT", cascade: false)
        expect(@api.limits_enabled?("INST", "HEALTH_STATUS", "TEMP1")).to be true
        expect(@api.limits_enabled?("INST", "HEALTH_STATUS", "TEMP2")).to be false
        @api.disable_limits_group("SPACECRAFT", cascade: true)
        expect(@api.limits_enabled?("INST", "HEALTH_STATUS", "TEMP1")).to be false
        @api.enable_limits_group("SPACECRAFT", cascade: false)
        expect(@api.limits_enabled?("INST", "HEALTH_STATUS", "TEMP1")).to be false
        expect(@api.limits_enabled?("INST", "HEALTH_STATUS", "TEMP2")).to be true
        @api.enable_limits_group("SPACECRAFT", cascade: true)
        expect(@api.limits_enabled?("INST", "HEALTH_STATUS", "TEMP1")).to be true
      end

      it "authorizes every target the group's members belong to" do
        # SYSTEM's group FIRST contains INST items so tlm_set on SYSTEM alone isn't enough
        allow(@api).to receive(:authorize) do |**kwargs|
          raise AuthError.new("denied #{kwargs[:target_name]}") if kwargs[:permission] == 'tlm_set' and kwargs[:target_name] == 'INST'
        end
        expect { @api.disable_limits_group("SYSTEM", "FIRST") }.to raise_error(AuthError, "denied INST")
        expect(@api.limits_enabled?("INST", "HEALTH_STATUS", "TEMP1")).to be true
      end

      it "accepts a lowercase group name" do
        @api.disable_limits_group("first")
        expect(@api.limits_enabled?("INST", "HEALTH_STATUS", "TEMP1")).to be false
      end

      it "writes a single limits event for the whole group" do
        # A large group must not flood the limits event stream (capped at ~1000 entries)
        # with one event per item or decom microservices can miss events
        @redis.del("DEFAULT__openc3_limits_events")
        @api.disable_limits_group("FIRST")
        events = LimitsEventTopic.read("0-0", scope: "DEFAULT")
        expect(events.length).to eql 1
        expect(events[0][1]["type"]).to eql "LIMITS_GROUP_ENABLE_STATE"
        expect(events[0][1]["target_name"]).to eql "SYSTEM"
        expect(events[0][1]["group_name"]).to eql "FIRST"
        expect(events[0][1]["enabled"]).to eql false
        expect(events[0][1]).not_to have_key("items")

        settings = Store.hgetall("DEFAULT__current_limits_settings")
        expect(JSON.parse(settings["INST__HEALTH_STATUS__TEMP1"])["enabled"]).to be false
        expect(JSON.parse(settings["INST__HEALTH_STATUS__TEMP3"])["enabled"]).to be false
      end
    end

    describe "get_limits_sets, get_limits_set, set_limits_set" do
      it "gets and set the active limits set" do
        expect(@api.get_limits_sets).to eql ['DEFAULT', 'TVAC']
        @api.set_limits_set("TVAC")
        expect(@api.get_limits_set).to eql "TVAC"
        @api.set_limits_set("DEFAULT")
        expect(@api.get_limits_set).to eql "DEFAULT"
        @api.set_limits_set("TVAC")
        expect(@api.get_limits_set).to eql "TVAC"
        @api.set_limits_set("DEFAULT")
        expect(@api.get_limits_set).to eql "DEFAULT"
      end
    end

    describe "delete_limits_set" do
      it "complains about deleting the DEFAULT limits set" do
        expect { @api.delete_limits_set("DEFAULT") }.to raise_error(RuntimeError, "Cannot delete the DEFAULT limits set")
      end

      it "complains about deleting the current limits set" do
        @api.set_limits_set("TVAC")
        expect { @api.delete_limits_set("TVAC") }.to raise_error(RuntimeError, /Cannot delete the current limits set 'TVAC'/)
      end

      it "complains about non-existent limits sets" do
        expect { @api.delete_limits_set("NOPE") }.to raise_error(RuntimeError, "Limits set 'NOPE' does not exist")
      end

      it "deletes a limits set from the list of sets" do
        expect(@api.get_limits_sets).to eql ['DEFAULT', 'TVAC']

        @api.delete_limits_set("TVAC")

        expect(@api.get_limits_sets).to eql ['DEFAULT']
      end

      it "removes the set from current_limits_settings but leaves the TargetModel definition" do
        @api.set_limits("INST", "HEALTH_STATUS", "TEMP1", 0.0, 10.0, 20.0, 30.0) # creates CUSTOM
        expect(@api.get_limits_sets).to include('CUSTOM')
        settings = Store.hget("DEFAULT__current_limits_settings", "INST__HEALTH_STATUS__TEMP1")
        expect(settings).to include('CUSTOM')

        @api.delete_limits_set("CUSTOM")

        expect(@api.get_limits_sets).to_not include('CUSTOM')
        # current_limits_settings is cleaned up
        settings = Store.hget("DEFAULT__current_limits_settings", "INST__HEALTH_STATUS__TEMP1")
        expect(settings).to_not include('CUSTOM')
        # The TargetModel packet definition is intentionally left alone
        # (cleaned up on the next plugin install)
        expect(@api.get_limits("INST", "HEALTH_STATUS", "TEMP1").keys).to include('CUSTOM')
      end
    end

    describe "get_limits_events" do
      it "returns empty array with no events" do
        events = @api.get_limits_events()
        expect(events).to eql([])
      end

      it "returns an offset and limits event hash" do
        # Load the events topic with two events ... only the last should be returned
        event = { type: :LIMITS_CHANGE, target_name: "BLAH", packet_name: "BLAH", item_name: "BLAH",
                  old_limits_state: :RED_LOW, new_limits_state: :RED_HIGH, time_nsec: 0, message: "nope" }
        LimitsEventTopic.write(event, scope: "DEFAULT")
        time = Time.now.to_nsec_from_epoch
        event = { type: :LIMITS_CHANGE, target_name: "TGT", packet_name: "PKT", item_name: "ITEM",
                  old_limits_state: :GREEN, new_limits_state: :YELLOW_LOW, time_nsec: time, message: "message" }
        LimitsEventTopic.write(event, scope: "DEFAULT")
        events = @api.get_limits_events()
        expect(events).to be_a Array
        offset = events[0][0]
        event = events[0][1]
        expect(offset).to match(/\d{13}-\d/)
        expect(event).to be_a Hash
        expect(event['type']).to eql "LIMITS_CHANGE"
        expect(event['target_name']).to eql "TGT"
        expect(event['packet_name']).to eql "PKT"
        expect(event['old_limits_state']).to eql "GREEN"
        expect(event['new_limits_state']).to eql "YELLOW_LOW"
        expect(event['time_nsec']).to eql time
        expect(event['message']).to eql "message"
      end

      it "returns multiple offsets/events with multiple calls" do
        event = { type: :LIMITS_CHANGE, target_name: "TGT", packet_name: "PKT", item_name: "ITEM",
                  old_limits_state: :GREEN, new_limits_state: :YELLOW_LOW, time_nsec: 0, message: "message" }
        LimitsEventTopic.write(event, scope: "DEFAULT")
        events = @api.get_limits_events()
        expect(events[0][0]).to match(/\d{13}-\d/)
        expect(events[0][1]['time_nsec']).to eql 0
        last_offset = events[-1][0]

        # Load additional events
        event[:old_limits_state] = :YELLOW_LOW
        event[:new_limits_state] = :RED_LOW
        event[:time_nsec] = 1
        LimitsEventTopic.write(event, scope: "DEFAULT")
        event[:old_limits_state] = :RED_LOW
        event[:new_limits_state] = :YELLOW_LOW
        event[:time_nsec] = 2
        LimitsEventTopic.write(event, scope: "DEFAULT")
        event[:old_limits_state] = :YELLOW_LOW
        event[:new_limits_state] = :GREEN
        event[:time_nsec] = 3
        LimitsEventTopic.write(event, scope: "DEFAULT")
        # Limit the count to 2
        events = @api.get_limits_events(last_offset, count: 2)
        expect(events.length).to eql 2
        expect(events[0][0]).to match(/\d{13}-\d/)
        expect(events[0][1]['time_nsec']).to eql 1
        expect(events[1][0]).to match(/\d{13}-\d/)
        expect(events[1][1]['time_nsec']).to eql 2
        last_offset = events[-1][0]

        events = @api.get_limits_events(last_offset)
        expect(events.length).to eql 1
        expect(events[0][0]).to match(/\d{13}-\d/)
        expect(events[0][1]['time_nsec']).to eql 3
        last_offset = events[-1][0]

        events = @api.get_limits_events(last_offset)
        expect(events).to eql([])
      end
    end

    describe "get_out_of_limits" do
      it "returns all out of limits items" do
        with_decom_microservice do
          capture_io do |stdout|
            @api.inject_tlm("INST", "HEALTH_STATUS", { TEMP1: 0, TEMP2: 0, TEMP3: 52, TEMP4: 81 }, type: :CONVERTED)
            sleep 0.05
            items = @api.get_out_of_limits
            expect(items[0][0]).to eql "INST"
            expect(items[0][1]).to eql "HEALTH_STATUS"
            expect(items[0][2]).to eql "TEMP3"
            expect(items[0][3]).to eql "YELLOW_HIGH"

            expect(items[1][0]).to eql "INST"
            expect(items[1][1]).to eql "HEALTH_STATUS"
            expect(items[1][2]).to eql "TEMP4"
            expect(items[1][3]).to eql "RED_HIGH"

            # These don't come out because we're initializing from nothing
            expect(stdout.string).to_not include("INST HEALTH_STATUS TEMP1")
            expect(stdout.string).to_not include("INST HEALTH_STATUS TEMP2")
            expect(stdout.string).to match(/INST HEALTH_STATUS TEMP3 = .* is YELLOW_HIGH/)
            expect(stdout.string).to match(/INST HEALTH_STATUS TEMP4 = .* is RED_HIGH/)

            @api.inject_tlm("INST", "HEALTH_STATUS", { TEMP1: 0, TEMP2: 0, TEMP3: 0, TEMP4: 70 }, type: :CONVERTED)
            sleep 0.05
            items = @api.get_out_of_limits
            expect(items[0][0]).to eql "INST"
            expect(items[0][1]).to eql "HEALTH_STATUS"
            expect(items[0][2]).to eql "TEMP4"
            expect(items[0][3]).to eql "YELLOW_HIGH"

            # Now we see a GREEN transition which is INFO because it was coming from YELLOW_HIGH
            expect(stdout.string).to match(/INST HEALTH_STATUS TEMP3 = .* is GREEN/)
            expect(stdout.string).to match(/INST HEALTH_STATUS TEMP4 = .* is YELLOW_HIGH/)
          end
        end
      end
    end

    describe "get_overall_limits_state" do
      it "returns the overall system limits state" do
        with_decom_microservice do
          @api.inject_tlm("INST", "HEALTH_STATUS",
                          { 'TEMP1' => 0, 'TEMP2' => 0, 'TEMP3' => 0, 'TEMP4' => 0, 'GROUND1STATUS' => 'CONNECTED', 'GROUND2STATUS' => 'CONNECTED' })
          sleep 0.05
          expect(@api.get_overall_limits_state).to eql "GREEN"
          # TEMP1 limits: -80.0 -70.0 60.0 80.0 -20.0 20.0
          # TEMP2 limits: -60.0 -55.0 30.0 35.0
          @api.inject_tlm("INST", "HEALTH_STATUS", { 'TEMP1' => 70, 'TEMP2' => 32, 'TEMP3' => 0, 'TEMP4' => 0 }) # Both YELLOW
          sleep 0.05
          expect(@api.get_overall_limits_state).to eql "YELLOW"
          @api.inject_tlm("INST", "HEALTH_STATUS", { 'TEMP1' => -75, 'TEMP2' => 40, 'TEMP3' => 0, 'TEMP4' => 0 })
          sleep 0.05
          expect(@api.get_overall_limits_state).to eql "RED"
          expect(@api.get_overall_limits_state([])).to eql "RED"

          # Ignoring all now yields GREEN
          expect(@api.get_overall_limits_state([["INST", "HEALTH_STATUS", nil]])).to eql "GREEN"
          # Ignoring just TEMP2 yields YELLOW due to TEMP1
          expect(@api.get_overall_limits_state([["INST", "HEALTH_STATUS", "TEMP2"]])).to eql "YELLOW"
        end
      end

      it "is never BLUE" do
        allow(@api).to receive(:get_out_of_limits).and_return([%w(INST HEALTH_STATUS TEMP1 BLUE)])
        expect(@api.get_overall_limits_state).to eql "GREEN"
      end

      it "matches ignored items by full name" do
        out_of_limits = [
          ["INST", "PKT", "TEMP10", "RED_HIGH"],
          ["INST", "PKT", "TEMP1", "YELLOW_HIGH"],
        ]
        allow(@api).to receive(:get_out_of_limits).and_return(out_of_limits)
        # Ignoring TEMP1 does not ignore TEMP10
        expect(@api.get_overall_limits_state([["INST", "PKT", "TEMP1"]])).to eql "RED"
        expect(@api.get_overall_limits_state([["INST", "PKT", "TEMP10"]])).to eql "YELLOW"
        # PK is a prefix of the packet name but not the packet name
        expect(@api.get_overall_limits_state([["INST", "PK", nil]])).to eql "RED"
        expect(@api.get_overall_limits_state([["INST", "PKT", nil]])).to eql "GREEN"
      end

      it "does not modify ignored_items" do
        ignored = [["INST", "HEALTH_STATUS", nil]]
        @api.get_overall_limits_state(ignored)
        expect(ignored).to eql [["INST", "HEALTH_STATUS", nil]]
      end

      it "raise on invalid ignored_items" do
        expect { @api.get_overall_limits_state(["BLAH"]) }.to raise_error(/Invalid ignored item: BLAH/)
        expect { @api.get_overall_limits_state([["INST", "HEALTH_STATUS"]]) }.to raise_error(/Invalid ignored item: \["INST", "HEALTH_STATUS"\]/)
      end
    end

    describe "limits_enabled?" do
      it "complains about non-existent targets" do
        expect { @api.limits_enabled?("BLAH", "HEALTH_STATUS", "TEMP1") }.to raise_error(RuntimeError, "Packet definition 'BLAH HEALTH_STATUS' does not exist")
      end

      it "complains about non-existent packets" do
        expect { @api.limits_enabled?("INST", "BLAH", "TEMP1") }.to raise_error(RuntimeError, "Packet definition 'INST BLAH' does not exist")
      end

      it "complains about non-existent items" do
        expect { @api.limits_enabled?("INST", "HEALTH_STATUS", "BLAH") }.to raise_error(RuntimeError, "Item 'INST HEALTH_STATUS BLAH' does not exist (TargetModel)")
      end

      it "returns whether limits are enable for an item" do
        expect(@api.limits_enabled?("INST", "HEALTH_STATUS", "TEMP1")).to be true
      end

      # Python scripts call limits_enabled because Python method names can't end in ?
      %w(limits_enabled? limits_enabled).each do |method_name|
        it "can be called as #{method_name} over JSON-RPC" do
          json_drb = JsonDRb.new(method_whitelist: Api::WHITELIST)
          json_drb.object = @api
          request = { 'jsonrpc' => '2.0', 'method' => method_name, 'params' => ["INST HEALTH_STATUS TEMP1"], 'keyword_params' => { 'scope' => 'DEFAULT' }, 'id' => 1 }
          response_data = json_drb.process_request(request_data: JSON.generate(request), request_headers: {}, start_time: Time.now).first
          response = JSON.parse(response_data)
          expect(response['error']).to be_nil
          expect(response['result']).to be true
        end
      end
    end

    describe "enable_limits" do
      it "complains about non-existent targets" do
        expect { @api.enable_limits("BLAH", "HEALTH_STATUS", "TEMP1") }.to raise_error(RuntimeError, "Packet definition 'BLAH HEALTH_STATUS' does not exist")
      end

      it "complains about non-existent packets" do
        expect { @api.enable_limits("INST", "BLAH", "TEMP1") }.to raise_error(RuntimeError, "Packet definition 'INST BLAH' does not exist")
      end

      it "complains about non-existent items" do
        expect { @api.enable_limits("INST", "HEALTH_STATUS", "BLAH") }.to raise_error(RuntimeError, "Item 'INST HEALTH_STATUS BLAH' does not exist (TargetModel)")
      end

      it "enables limits for an item" do
        expect(@api.limits_enabled?("INST", "HEALTH_STATUS", "TEMP1")).to be true
        @api.disable_limits("INST", "HEALTH_STATUS", "TEMP1")
        expect(@api.limits_enabled?("INST", "HEALTH_STATUS", "TEMP1")).to be false
        @api.enable_limits("INST", "HEALTH_STATUS", "TEMP1")
        expect(@api.limits_enabled?("INST", "HEALTH_STATUS", "TEMP1")).to be true
      end
    end

    describe "disable_limits" do
      it "complains about non-existent targets" do
        expect { @api.disable_limits("BLAH", "HEALTH_STATUS", "TEMP1") }.to raise_error(RuntimeError, "Packet definition 'BLAH HEALTH_STATUS' does not exist")
      end

      it "complains about non-existent packets" do
        expect { @api.disable_limits("INST", "BLAH", "TEMP1") }.to raise_error(RuntimeError, "Packet definition 'INST BLAH' does not exist")
      end

      it "complains about non-existent items" do
        expect { @api.disable_limits("INST", "HEALTH_STATUS", "BLAH") }.to raise_error(RuntimeError, "Item 'INST HEALTH_STATUS BLAH' does not exist (TargetModel)")
      end

      it "disables limits for an item" do
        expect(@api.limits_enabled?("INST", "HEALTH_STATUS", "TEMP1")).to be true
        item = @api.get_item("INST", "HEALTH_STATUS", "TEMP1")
        expect(item['limits']['enabled']).to be true
        @api.disable_limits("INST", "HEALTH_STATUS", "TEMP1")
        expect(@api.limits_enabled?("INST", "HEALTH_STATUS", "TEMP1")).to be false
        item = @api.get_item("INST", "HEALTH_STATUS", "TEMP1")
        expect(item['limits']['enabled']).to be false
        @api.enable_limits("INST", "HEALTH_STATUS", "TEMP1")
        item = @api.get_item("INST", "HEALTH_STATUS", "TEMP1")
        expect(item['limits']['enabled']).to be true
      end
    end
  end
end
