# encoding: ascii-8bit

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
require 'openc3/topics/limits_event_topic'

module OpenC3
  describe LimitsEventTopic do
    before(:each) do
      mock_redis()
      setup_system()
    end

    describe "self.limits_group_items" do
      it "returns nil for an undefined group" do
        expect(LimitsEventTopic.limits_group_items("NOPE", scope: "DEFAULT")).to be_nil
      end

      it "expands nested groups of any target into their items" do
        Store.hset("DEFAULT__limits_groups", "SYS__SPACECRAFT", JSON.generate([["INST", "LIMITS_GROUP", "THERMAL"], ["INST", "HEALTH_STATUS", "VOLTS"], ["SYS", "LIMITS_GROUP", "UNDEFINED"]]))
        Store.hset("DEFAULT__limits_groups", "INST__THERMAL", JSON.generate([["INST", "HEALTH_STATUS", "TEMP1"], ["INST2", "HEALTH_STATUS", "TEMP2"], ["INST", "HEALTH_STATUS", "VOLTS"]]))
        # Same group name in another target isn't the child
        Store.hset("DEFAULT__limits_groups", "INST2__THERMAL", JSON.generate([["INST2", "HEALTH_STATUS", "TEMP4"]]))
        expected = { "INST" => { "HEALTH_STATUS" => ["TEMP1", "VOLTS"] }, "INST2" => { "HEALTH_STATUS" => ["TEMP2"] } }
        expect(LimitsEventTopic.limits_group_items("SYS__SPACECRAFT", scope: "DEFAULT")).to eql expected
      end

      it "stops at cycles" do
        Store.hset("DEFAULT__limits_groups", "INST__A", JSON.generate([["INST", "LIMITS_GROUP", "B"], ["INST", "HEALTH_STATUS", "TEMP1"]]))
        Store.hset("DEFAULT__limits_groups", "INST__B", JSON.generate([["INST", "LIMITS_GROUP", "A"], ["INST", "HEALTH_STATUS", "TEMP2"]]))
        expect(LimitsEventTopic.limits_group_items("INST__A", scope: "DEFAULT")).to eql({ "INST" => { "HEALTH_STATUS" => ["TEMP2", "TEMP1"] } })
      end

      it "skips nested groups without cascade" do
        Store.hset("DEFAULT__limits_groups", "SYS__SPACECRAFT", JSON.generate([["INST", "LIMITS_GROUP", "THERMAL"], ["INST", "HEALTH_STATUS", "VOLTS"]]))
        Store.hset("DEFAULT__limits_groups", "INST__THERMAL", JSON.generate([["INST", "HEALTH_STATUS", "TEMP1"]]))
        expect(LimitsEventTopic.limits_group_items("SYS__SPACECRAFT", cascade: false, scope: "DEFAULT")).to eql({ "INST" => { "HEALTH_STATUS" => ["VOLTS"] } })
        # A group of only nested groups has no items of its own
        Store.hset("DEFAULT__limits_groups", "SYS__ALL", JSON.generate([["SYS", "LIMITS_GROUP", "SPACECRAFT"]]))
        expect(LimitsEventTopic.limits_group_items("SYS__ALL", cascade: false, scope: "DEFAULT")).to eql({})
      end
    end

    describe "self.limits_group_keys" do
      it "returns the group and every defined group below it with cascade" do
        Store.hset("DEFAULT__limits_groups", "SYS__ALL", JSON.generate([["INST", "LIMITS_GROUP", "THERMAL"], ["SYS", "LIMITS_GROUP", "UNDEFINED"], ["INST", "HEALTH_STATUS", "TEMP1"]]))
        Store.hset("DEFAULT__limits_groups", "INST__THERMAL", JSON.generate([["INST", "LIMITS_GROUP", "INNER"]]))
        Store.hset("DEFAULT__limits_groups", "INST__INNER", JSON.generate([["INST", "HEALTH_STATUS", "TEMP2"]]))
        expect(LimitsEventTopic.limits_group_keys("SYS__ALL", scope: "DEFAULT").sort).to eql %w(INST__INNER INST__THERMAL SYS__ALL)
        expect(LimitsEventTopic.limits_group_keys("SYS__ALL", cascade: false, scope: "DEFAULT")).to eql %w(SYS__ALL)
        expect(LimitsEventTopic.limits_group_keys("NOPE", scope: "DEFAULT")).to eql []
        expect(LimitsEventTopic.limits_group_keys(nil, scope: "DEFAULT")).to eql []
      end
    end

    describe "self.find_limits_group" do
      before(:each) do
        Store.del("DEFAULT__limits_groups")
        Store.hset("DEFAULT__limits_groups", "INST__TEMPS", "[]")
        Store.hset("DEFAULT__limits_groups", "INST2__TEMPS", "[]")
        Store.hset("DEFAULT__limits_groups", "INST__POWER", "[]")
        Store.hset("DEFAULT__limits_groups", "LEGACY", "[]")
      end

      it "finds a group by target and name" do
        expect(LimitsEventTopic.find_limits_group("inst2", "temps", scope: "DEFAULT")).to eql "INST2__TEMPS"
        expect { LimitsEventTopic.find_limits_group("INST2", "POWER", scope: "DEFAULT") }.to raise_error(/LIMITS_GROUP INST2 POWER undefined/)
      end

      it "finds a group by a name only one target defines" do
        expect(LimitsEventTopic.find_limits_group(nil, "power", scope: "DEFAULT")).to eql "INST__POWER"
        expect(LimitsEventTopic.find_limits_group(nil, "LEGACY", scope: "DEFAULT")).to eql "LEGACY"
        expect(LimitsEventTopic.find_limits_group(nil, "INST2__TEMPS", scope: "DEFAULT")).to eql "INST2__TEMPS"
        expect { LimitsEventTopic.find_limits_group(nil, "NOPE", scope: "DEFAULT") }.to raise_error(/LIMITS_GROUP NOPE undefined/)
        expect { LimitsEventTopic.find_limits_group(nil, "TEMPS", scope: "DEFAULT") }.to raise_error(/LIMITS_GROUP TEMPS is defined by targets INST, INST2/)
      end

      it "splits keys" do
        expect(LimitsEventTopic.split_limits_group_key("INST__TEMPS")).to eql %w(INST TEMPS)
        expect(LimitsEventTopic.split_limits_group_key("LEGACY")).to eql [nil, "LEGACY"]
      end
    end

    describe "self.write, self.read" do
      it "writes and reads LIMITS_CHANGE events" do
        event = { type: :LIMITS_CHANGE, target_name: "TGT", packet_name: "PKT",
            item_name: "ITEM", old_limits_state: :GREEN, new_limits_state: :YELLOW_LOW,
            time_nsec: 123456789, message: "test change" }
        LimitsEventTopic.write(event, scope: "DEFAULT")
        events = LimitsEventTopic.read(scope: "DEFAULT")
        expect(events.length).to eql 1
        expect(events[0][0]).to match(/\d+-0/) # ID
        expect(events[0][1]['type']).to eql "LIMITS_CHANGE"

        out = LimitsEventTopic.out_of_limits(scope: "DEFAULT")
        expect(out.length).to eql 1
        expect(out[0][0]).to eql "TGT"
        expect(out[0][1]).to eql "PKT"
        expect(out[0][2]).to eql "ITEM"
        expect(out[0][3]).to eql "YELLOW_LOW"
      end

      it "skips current_limits update when LIMITS_CHANGE event has suppress_stored: true" do
        event = { type: :LIMITS_CHANGE, target_name: "TGT", packet_name: "PKT",
            item_name: "ITEM", old_limits_state: :GREEN, new_limits_state: :RED_HIGH,
            time_nsec: 123456789, message: "stored change", suppress_stored: true }
        LimitsEventTopic.write(event, scope: "DEFAULT")

        # Event is still written to the stream
        events = LimitsEventTopic.read(scope: "DEFAULT")
        expect(events.length).to eql 1
        expect(events[0][1]['type']).to eql "LIMITS_CHANGE"
        expect(events[0][1]['suppress_stored']).to eql true

        # But current_limits hash is NOT updated
        out = LimitsEventTopic.out_of_limits(scope: "DEFAULT")
        expect(out.length).to eql 0
      end

      it "updates current_limits when LIMITS_CHANGE event does not have suppress_stored flag" do
        event = { type: :LIMITS_CHANGE, target_name: "TGT", packet_name: "PKT",
            item_name: "ITEM", old_limits_state: :GREEN, new_limits_state: :RED_HIGH,
            time_nsec: 123456789, message: "realtime change" }
        LimitsEventTopic.write(event, scope: "DEFAULT")

        out = LimitsEventTopic.out_of_limits(scope: "DEFAULT")
        expect(out.length).to eql 1
        expect(out[0][3]).to eql "RED_HIGH"
      end

      it "writes and reads LIMITS_SETTINGS events" do
        event = { type: :LIMITS_SETTINGS, limits_set: :DEFAULT, target_name: "TGT1", packet_name: "PKT1",
            item_name: "ITEM1", red_low: -50.0, yellow_low: -40.0, yellow_high: 40.0, red_high: 50.0,
            persistence: 1 }
        LimitsEventTopic.write(event, scope: "DEFAULT")
        event = { type: :LIMITS_SETTINGS, limits_set: :DEFAULT, target_name: "TGT1", packet_name: "PKT1",
            item_name: "ITEM1", red_low: -50.0, yellow_low: -40.0, yellow_high: 40.0, red_high: 50.0,
            green_low: -10.0, green_high: 10.0,  persistence: 5 }
        LimitsEventTopic.write(event, scope: "DEFAULT")
        events = LimitsEventTopic.read("0-0", scope: "DEFAULT")
        expect(events.length).to eql 2

        expect(events[0][1]["type"]).to eql "LIMITS_SETTINGS"
        expect(events[0][1]["target_name"]).to eql "TGT1"
        expect(events[0][1]["packet_name"]).to eql "PKT1"
        expect(events[0][1]["item_name"]).to eql "ITEM1"
        expect(events[0][1]["red_low"]).to eql(-50.0)
        expect(events[0][1]["yellow_low"]).to eql(-40.0)
        expect(events[0][1]["yellow_high"]).to eql 40.0
        expect(events[0][1]["red_high"]).to eql 50.0
        expect(events[0][1]["green_low"]).to be nil
        expect(events[0][1]["green_high"]).to be nil
        expect(events[0][1]["persistence"]).to eql 1

        expect(events[1][1]["type"]).to eql "LIMITS_SETTINGS"
        expect(events[1][1]["target_name"]).to eql "TGT1"
        expect(events[1][1]["packet_name"]).to eql "PKT1"
        expect(events[1][1]["item_name"]).to eql "ITEM1"
        expect(events[1][1]["red_low"]).to eql(-50.0)
        expect(events[1][1]["yellow_low"]).to eql(-40.0)
        expect(events[1][1]["yellow_high"]).to eql 40.0
        expect(events[1][1]["red_high"]).to eql 50.0
        expect(events[1][1]["green_low"]).to be(-10.0)
        expect(events[1][1]["green_high"]).to be 10.0
        expect(events[1][1]["persistence"]).to eql 5
      end

      it "writes and reads LIMITS_EVENT_STATE" do
        event = { type: :LIMITS_ENABLE_STATE, target_name: "TGT1", packet_name: "PKT1",
            item_name: "ITEM1", enabled: true, time_nsec: Time.now.to_nsec_from_epoch, message: "TEST1" }
        LimitsEventTopic.write(event, scope: "DEFAULT")
        event = { type: :LIMITS_ENABLE_STATE, target_name: "TGT1", packet_name: "PKT1",
            item_name: "ITEM1", enabled: false, time_nsec: Time.now.to_nsec_from_epoch, message: "TEST2" }
        LimitsEventTopic.write(event, scope: "DEFAULT")

        events = LimitsEventTopic.read("0-0", scope: "DEFAULT")
        expect(events.length).to eql 2

        expect(events[0][1]["type"]).to eql "LIMITS_ENABLE_STATE"
        expect(events[0][1]["target_name"]).to eql "TGT1"
        expect(events[0][1]["packet_name"]).to eql "PKT1"
        expect(events[0][1]["item_name"]).to eql "ITEM1"
        expect(events[0][1]["enabled"]).to eql true
        expect(events[0][1]["message"]).to eql "TEST1"

        expect(events[1][1]["type"]).to eql "LIMITS_ENABLE_STATE"
        expect(events[1][1]["target_name"]).to eql "TGT1"
        expect(events[1][1]["packet_name"]).to eql "PKT1"
        expect(events[1][1]["item_name"]).to eql "ITEM1"
        expect(events[1][1]["enabled"]).to eql false
        expect(events[1][1]["message"]).to eql "TEST2"
      end

      it "writes and reads LIMITS_GROUP_ENABLE_STATE" do
        # Existing settings for an item must be preserved
        Store.hset("DEFAULT__current_limits_settings", "TGT1__PKT1__ITEM1", JSON.generate({ 'persistence_setting' => 3, 'enabled' => true }))
        Store.hset("DEFAULT__limits_groups", "GROUP", JSON.generate([%w(TGT1 PKT1 ITEM1), %w(TGT1 PKT1 ITEM2), %w(TGT2 PKT1 ITEM1)]))
        event = { type: :LIMITS_GROUP_ENABLE_STATE, group_name: "GROUP", enabled: false,
            time_nsec: Time.now.to_nsec_from_epoch, message: "TEST1" }
        LimitsEventTopic.write(event, scope: "DEFAULT")

        events = LimitsEventTopic.read("0-0", scope: "DEFAULT")
        expect(events.length).to eql 1
        expect(events[0][1]["type"]).to eql "LIMITS_GROUP_ENABLE_STATE"
        expect(events[0][1]["group_name"]).to eql "GROUP"
        expect(events[0][1]).not_to have_key("items")
        expect(events[0][1]["enabled"]).to eql false
        expect(events[0][1]["message"]).to eql "TEST1"

        settings = Store.hgetall("DEFAULT__current_limits_settings").transform_values { |v| JSON.parse(v) }
        expect(settings).to eql({ "TGT1__PKT1__ITEM1" => { 'persistence_setting' => 3, 'enabled' => false },
                                  "TGT1__PKT1__ITEM2" => { 'enabled' => false },
                                  "TGT2__PKT1__ITEM1" => { 'enabled' => false } })
      end

      it "clears the current limits state of items a LIMITS_ENABLE_STATE event disables" do
        # After a decom restart the item has no local state so disabling it can't publish a
        # LIMITS_CHANGE, while current_limits still holds the state from before the restart
        Store.hset("DEFAULT__current_limits", "TGT1__PKT1__ITEM1", "RED_LOW")
        Store.hset("DEFAULT__current_limits", "TGT1__PKT1__ITEM2", "RED_LOW")
        event = { type: :LIMITS_ENABLE_STATE, target_name: "TGT1", packet_name: "PKT1",
                  item_name: "ITEM1", enabled: true, time_nsec: 123456789, message: "test" }
        LimitsEventTopic.write(event, scope: "DEFAULT")
        expect(Store.hget("DEFAULT__current_limits", "TGT1__PKT1__ITEM1")).to eql "RED_LOW"
        event[:enabled] = false
        LimitsEventTopic.write(event, scope: "DEFAULT")
        expect(Store.hget("DEFAULT__current_limits", "TGT1__PKT1__ITEM1")).to eql ""
        expect(Store.hget("DEFAULT__current_limits", "TGT1__PKT1__ITEM2")).to eql "RED_LOW"
      end

      it "clears the current limits state of items a LIMITS_GROUP_ENABLE_STATE event disables" do
        Store.hset("DEFAULT__limits_groups", "GROUP", JSON.generate([%w(TGT1 PKT1 ITEM1), %w(TGT2 PKT1 ITEM1)]))
        Store.hset("DEFAULT__current_limits", "TGT1__PKT1__ITEM1", "RED_LOW")
        Store.hset("DEFAULT__current_limits", "TGT2__PKT1__ITEM1", "YELLOW_HIGH")
        Store.hset("DEFAULT__current_limits", "TGT1__PKT1__ITEM2", "RED_LOW")
        event = { type: :LIMITS_GROUP_ENABLE_STATE, group_name: "GROUP", enabled: true,
                  time_nsec: 123456789, message: "test" }
        LimitsEventTopic.write(event, scope: "DEFAULT")
        expect(Store.hget("DEFAULT__current_limits", "TGT1__PKT1__ITEM1")).to eql "RED_LOW"
        event[:enabled] = false
        LimitsEventTopic.write(event, scope: "DEFAULT")
        expect(Store.hget("DEFAULT__current_limits", "TGT1__PKT1__ITEM1")).to eql ""
        expect(Store.hget("DEFAULT__current_limits", "TGT2__PKT1__ITEM1")).to eql ""
        expect(Store.hget("DEFAULT__current_limits", "TGT1__PKT1__ITEM2")).to eql "RED_LOW"
      end

      it "writes and reads LIMITS_SET" do
        sets = LimitsEventTopic.sets(scope: "DEFAULT")
        expect(sets).to eql({})

        set = LimitsEventTopic.current_set(scope: "DEFAULT")
        expect(set).to eql "DEFAULT"

        event = { type: :LIMITS_SETTINGS, limits_set: "TVAC", target_name: "TGT1", packet_name: "PKT1",
            item_name: "ITEM1", red_low: -50.0, yellow_low: -40.0, yellow_high: 40.0, red_high: 50.0,
            persistence: 1 }
        LimitsEventTopic.write(event, scope: "DEFAULT")
        LimitsEventTopic.write({ type: :LIMITS_SET, set: "TVAC",
            time_nsec: Time.now.to_nsec_from_epoch, message: "Limits Set" }, scope: "DEFAULT")

        events = LimitsEventTopic.read(scope: "DEFAULT")
        expect(events.length).to eql 1
        expect(events[0][1]["type"]).to eql "LIMITS_SET"
        expect(events[0][1]["message"]).to eql "Limits Set"

        set = LimitsEventTopic.current_set(scope: "DEFAULT")
        expect(set).to eql "TVAC"

        sets = LimitsEventTopic.sets(scope: "DEFAULT")
        expect(sets).to eql({"TVAC" => "true"})
      end

      it "raises on LIMITS_SET when set does not exist" do
        expect {
          LimitsEventTopic.write({ type: :LIMITS_SET, set: "TVAC",
              time_nsec: Time.now.to_nsec_from_epoch, message: "Limits Set" }, scope: "DEFAULT")
        }.to raise_error(RuntimeError, "Limits set 'TVAC' does not exist")
      end

      it "raise on unknown types" do
        expect {
          LimitsEventTopic.write({ type: :BLAH }, scope: "DEFAULT")
        }.to raise_error(RuntimeError, "Invalid limits event type 'BLAH'")
      end
    end

    describe "self.delete" do
      it "removes individual items from the out_of_limits list" do
        # Create a LIMITS_SETTINGS event so the delete will clear that too
        event = { type: :LIMITS_SETTINGS, limits_set: :DEFAULT, target_name: "TGT1", packet_name: "PKT1",
            item_name: "ITEM1", red_low: -50.0, yellow_low: -40.0, yellow_high: 40.0, red_high: 50.0 }
        LimitsEventTopic.write(event, scope: "DEFAULT")
        event = { type: :LIMITS_CHANGE, target_name: "TGT1", packet_name: "PKT1",
            item_name: "ITEM1", old_limits_state: :GREEN, new_limits_state: :YELLOW_LOW,
            time_nsec: 123456789, message: "test change" }
        LimitsEventTopic.write(event, scope: "DEFAULT")
        settings = Store.hgetall("DEFAULT__current_limits_settings")
        expect(settings.keys).to eql ["TGT1__PKT1__ITEM1"]

        event[:packet_name] = "PKT2"
        LimitsEventTopic.write(event, scope: "DEFAULT")
        event[:item_name] = "ITEM2"
        LimitsEventTopic.write(event, scope: "DEFAULT")
        event[:target_name] = "TGT2"
        event[:packet_name] = "PKT1"
        event[:item_name] = "ITEM1"
        LimitsEventTopic.write(event, scope: "DEFAULT")
        event[:item_name] = "ITEM2"
        LimitsEventTopic.write(event, scope: "DEFAULT")
        out = LimitsEventTopic.out_of_limits(scope: "DEFAULT")
        expect(out.length).to eql 5
        LimitsEventTopic.delete("TGT1", "PKT1", scope: "DEFAULT")
        out = LimitsEventTopic.out_of_limits(scope: "DEFAULT")
        expect(out.length).to eql 4
        settings = Store.hgetall("DEFAULT__current_limits_settings")
        expect(settings).to eql({}) # deleted

        LimitsEventTopic.delete("TGT1", "PKT2", scope: "DEFAULT")
        out = LimitsEventTopic.out_of_limits(scope: "DEFAULT")
        expect(out.length).to eql 2
        LimitsEventTopic.delete("TGT2", "PKT1", scope: "DEFAULT")
        out = LimitsEventTopic.out_of_limits(scope: "DEFAULT")
        expect(out.length).to eql 0
      end

      it "removes all items from the out_of_limits list" do
        # Create a LIMITS_SETTINGS event so the delete will clear that too
        event = { type: :LIMITS_SETTINGS, limits_set: :DEFAULT, target_name: "TGT1", packet_name: "PKT1",
            item_name: "ITEM1", red_low: -50.0, yellow_low: -40.0, yellow_high: 40.0, red_high: 50.0 }
        LimitsEventTopic.write(event, scope: "DEFAULT")
        event = { type: :LIMITS_CHANGE, target_name: "TGT1", packet_name: "PKT1",
            item_name: "ITEM1", old_limits_state: :GREEN, new_limits_state: :YELLOW_LOW,
            time_nsec: 123456789, message: "test change" }
        LimitsEventTopic.write(event, scope: "DEFAULT")
        settings = Store.hgetall("DEFAULT__current_limits_settings")
        expect(settings.keys).to eql ["TGT1__PKT1__ITEM1"]

        event[:packet_name] = "PKT2"
        LimitsEventTopic.write(event, scope: "DEFAULT")
        event[:item_name] = "ITEM2"
        LimitsEventTopic.write(event, scope: "DEFAULT")
        event[:target_name] = "TGT2"
        event[:packet_name] = "PKT1"
        event[:item_name] = "ITEM1"
        LimitsEventTopic.write(event, scope: "DEFAULT")
        event[:item_name] = "ITEM2"
        LimitsEventTopic.write(event, scope: "DEFAULT")
        out = LimitsEventTopic.out_of_limits(scope: "DEFAULT")
        expect(out.length).to eql 5
        LimitsEventTopic.delete("TGT1", scope: "DEFAULT")
        out = LimitsEventTopic.out_of_limits(scope: "DEFAULT")
        expect(out.length).to eql 2
        settings = Store.hgetall("DEFAULT__current_limits_settings")
        expect(settings).to eql({}) # deleted

        LimitsEventTopic.delete("TGT2", scope: "DEFAULT")
        out = LimitsEventTopic.out_of_limits(scope: "DEFAULT")
        expect(out.length).to eql 0
      end
    end

    describe "events_trimmed?" do
      def limits_change_event(i)
        { type: :LIMITS_CHANGE, target_name: "TGT1", packet_name: "PKT1", item_name: "ITEM#{i}",
          old_limits_state: "GREEN", new_limits_state: "RED_HIGH", time_nsec: Time.now.to_nsec_from_epoch, message: "TEST" }
      end

      it "returns false when no events after the offset were trimmed" do
        LimitsEventTopic.write(limits_change_event(0), scope: "DEFAULT")
        offset = Topic.get_last_offset("DEFAULT__openc3_limits_events")
        LimitsEventTopic.write(limits_change_event(1), scope: "DEFAULT")
        expect(LimitsEventTopic.events_trimmed?(offset, scope: "DEFAULT")).to be false
      end

      it "returns true when events after the offset were trimmed" do
        LimitsEventTopic.write(limits_change_event(0), scope: "DEFAULT")
        offset = Topic.get_last_offset("DEFAULT__openc3_limits_events")
        # More LIMITS_CHANGE events than the ~1000 entries the limits event stream keeps
        1500.times { |i| LimitsEventTopic.write(limits_change_event(i), scope: "DEFAULT") }
        expect(LimitsEventTopic.events_trimmed?(offset, scope: "DEFAULT")).to be true
      end

      it "returns false when the stream was empty or there is no offset" do
        1500.times { |i| LimitsEventTopic.write(limits_change_event(i), scope: "DEFAULT") }
        expect(LimitsEventTopic.events_trimmed?("0-0", scope: "DEFAULT")).to be false
        expect(LimitsEventTopic.events_trimmed?(nil, scope: "DEFAULT")).to be false
      end
    end

    describe "resync_system" do
      it "reloads the limits set and item settings from the store" do
        Store.hset("DEFAULT__limits_sets", "DEFAULT", "true")
        System.limits_set = :TVAC
        Store.hset("DEFAULT__current_limits_settings", "INST__HEALTH_STATUS__TEMP1", JSON.generate({ 'enabled' => false }))
        LimitsEventTopic.resync_system(scope: "DEFAULT")
        expect(System.limits_set).to eql :DEFAULT
        expect(System.limits.enabled?("INST", "HEALTH_STATUS", "TEMP1")).to be false
      end

      it "ignores saved numeric settings for limits sets with custom limits" do
        limits = nil
        limits = System.telemetry.packet("INST", "HEALTH_STATUS").get_item("TEMP1").limits
        custom = CustomLimits.new
        limits.custom = { CUSTOM: custom }
        numeric = { 'red_low' => -50.0, 'yellow_low' => -40.0, 'yellow_high' => 40.0, 'red_high' => 50.0 }
        settings = JSON.generate({ 'CUSTOM' => numeric, 'TVAC' => numeric, 'persistence_setting' => 1, 'enabled' => true })
        Store.hset("DEFAULT__current_limits_settings", "INST__HEALTH_STATUS__TEMP1", settings)
        expect(Logger).to receive(:warn).with(/Ignoring saved CUSTOM limits settings for INST HEALTH_STATUS TEMP1 which has custom limits/)
        allow(Logger).to receive(:warn)
        LimitsEventTopic.resync_system(scope: "DEFAULT")
        expect(limits.custom[:CUSTOM]).to be custom
        expect(limits.values).not_to have_key(:CUSTOM)
        expect(limits.values[:TVAC]).to eql [-50.0, -40.0, 40.0, 50.0]
      ensure
        limits&.custom = nil
      end

      it "ignores saved lower case numeric settings for limits sets with custom limits but keeps the persistence" do
        limits = System.telemetry.packet("INST", "HEALTH_STATUS").get_item("TEMP1").limits
        values = limits.values.dup
        persistence = limits.persistence_setting
        custom = CustomLimits.new
        limits.custom = { TVAC: custom }
        numeric = { 'red_low' => -50.0, 'yellow_low' => -40.0, 'yellow_high' => 40.0, 'red_high' => 50.0 }
        settings = JSON.generate({ 'tvac' => numeric, 'persistence_setting' => 3, 'enabled' => true })
        Store.hset("DEFAULT__current_limits_settings", "INST__HEALTH_STATUS__TEMP1", settings)
        expect(Logger).to receive(:warn).with(/Ignoring saved tvac limits settings for INST HEALTH_STATUS TEMP1 which has custom limits/)
        allow(Logger).to receive(:warn)
        LimitsEventTopic.resync_system(scope: "DEFAULT")
        expect(limits.custom[:TVAC]).to be custom
        # Persistence belongs to the item so it still applies to the custom limits
        expect(limits.persistence_setting).to eql 3
      ensure
        limits&.custom = nil
        limits&.values = values
        limits&.persistence_setting = persistence if persistence
      end

      it "ignores saved numeric settings for items with change limits" do
        limits = nil
        limits = System.telemetry.packet("INST", "HEALTH_STATUS").get_item("TEMP1").limits
        limits.change_type = :SEQUENCE
        numeric = { 'red_low' => -50.0, 'yellow_low' => -40.0, 'yellow_high' => 40.0, 'red_high' => 50.0 }
        Store.hset("DEFAULT__current_limits_settings", "INST__HEALTH_STATUS__TEMP1",
          JSON.generate({ 'DEFAULT' => numeric, 'persistence_setting' => 1, 'enabled' => false }))
        Store.hset("DEFAULT__current_limits_settings", "INST__HEALTH_STATUS__TEMP3",
          JSON.generate({ 'DEFAULT' => numeric, 'persistence_setting' => 2, 'enabled' => true }))
        expect { LimitsEventTopic.resync_system(scope: "DEFAULT") }.to_not raise_error
        # Enabled state is still applied and other items still sync
        expect(System.limits.enabled?("INST", "HEALTH_STATUS", "TEMP1")).to be false
        expect(System.limits.get("INST", "HEALTH_STATUS", "TEMP3")[1..6]).to eql [2, true, -50.0, -40.0, 40.0, 50.0]
      ensure
        limits&.change_type = nil
      end

      it "clears a state color that was cleared with a LIMITS_STATE_COLOR event" do
        item = System.telemetry.packet("INST", "HEALTH_STATUS").get_item("GROUND1STATUS")
        expect(item.state_colors['CONNECTED']).to eql :GREEN
        event = { type: :LIMITS_STATE_COLOR, target_name: "INST", packet_name: "HEALTH_STATUS", item_name: "GROUND1STATUS",
                  state_name: "CONNECTED", color: nil, time_nsec: Time.now.to_nsec_from_epoch, message: "Clearing color" }
        LimitsEventTopic.write(event, scope: "DEFAULT")
        settings = JSON.parse(Store.hget("DEFAULT__current_limits_settings", "INST__HEALTH_STATUS__GROUND1STATUS"))
        expect(settings['state_colors']).to eql({ 'CONNECTED' => nil })
        LimitsEventTopic.resync_system(scope: "DEFAULT")
        expect(item.state_colors).to_not have_key('CONNECTED')
      end

      it "treats a state color saved as an empty string as cleared" do
        # Earlier versions saved a cleared color as "" which isn't a valid color
        item = System.telemetry.packet("INST", "HEALTH_STATUS").get_item("GROUND1STATUS")
        Store.hset("DEFAULT__current_limits_settings", "INST__HEALTH_STATUS__GROUND1STATUS",
          JSON.generate({ 'state_colors' => { 'CONNECTED' => '' } }))
        expect { LimitsEventTopic.resync_system(scope: "DEFAULT") }.to_not raise_error
        expect(item.state_colors).to_not have_key('CONNECTED')
      end
    end

    describe "write with publish: false" do
      it "updates the store without writing to the stream" do
        event = { type: :LIMITS_CHANGE, target_name: "TGT", packet_name: "PKT", item_name: "ITEM",
                  old_limits_state: :GREEN, new_limits_state: :RED_HIGH, time_nsec: 123456789, message: "test" }
        LimitsEventTopic.write(event, scope: "DEFAULT", publish: false)
        expect(Store.hget("DEFAULT__current_limits", "TGT__PKT__ITEM")).to eql "RED_HIGH"
        expect(LimitsEventTopic.read(0, scope: "DEFAULT")).to be_empty
      end
    end

    describe "_active_db_shards" do
      it "caches the db_shards until the cache times out or is cleared" do
        now = 1000.0
        allow(Process).to receive(:clock_gettime).and_call_original
        allow(Process).to receive(:clock_gettime).with(Process::CLOCK_MONOTONIC) { now }
        expect(Store).to receive(:hgetall).with("DEFAULT__openc3_targets").exactly(3).times.and_call_original

        expect(LimitsEventTopic._active_db_shards(scope: "DEFAULT")).to eql Set[0]
        set_target_db_shard("INST", 1) # Clears the cache
        expect(LimitsEventTopic._active_db_shards(scope: "DEFAULT")).to eql Set[0, 1]
        Store.hset("DEFAULT__openc3_targets", "INST2", JSON.generate({ 'name' => 'INST2', 'db_shard' => 2 }))
        now += LimitsEventTopic::ACTIVE_DB_SHARDS_CACHE_TIMEOUT - 1
        expect(LimitsEventTopic._active_db_shards(scope: "DEFAULT")).to eql Set[0, 1] # Cached
        now += 2
        expect(LimitsEventTopic._active_db_shards(scope: "DEFAULT")).to eql Set[0, 1, 2]
      end

      it "only uses the cache for LIMITS_CHANGE events" do
        written_db_shards = []
        allow(Topic).to receive(:write_topic) { |*_args, db_shard:| written_db_shards << db_shard }
        expect(LimitsEventTopic._active_db_shards(scope: "DEFAULT")).to eql Set[0] # Fills the cache
        # Another process installs a target on a new db_shard, which can't clear this process's cache
        Store.hset("DEFAULT__openc3_targets", "INST2", JSON.generate({ 'name' => 'INST2', 'db_shard' => 2 }))

        change = { type: :LIMITS_CHANGE, target_name: "INST", packet_name: "HEALTH_STATUS", item_name: "TEMP1",
                   old_limits_state: :GREEN, new_limits_state: :RED_HIGH, time_nsec: 123456789, message: "test" }
        LimitsEventTopic.write(change, scope: "DEFAULT")
        expect(written_db_shards).to eql [0] # Cached

        # Events that change decom limits must reach the decom on the new db_shard
        written_db_shards.clear
        enable = { type: :LIMITS_ENABLE_STATE, target_name: "INST", packet_name: "HEALTH_STATUS", item_name: "TEMP1",
                   enabled: false, time_nsec: 123456789, message: "test" }
        LimitsEventTopic.write(enable, scope: "DEFAULT")
        expect(written_db_shards).to contain_exactly(0, 2)

        # The lookup refreshed the cache for later LIMITS_CHANGE events
        written_db_shards.clear
        LimitsEventTopic.write(change, scope: "DEFAULT")
        expect(written_db_shards).to contain_exactly(0, 2)
      end
    end

    describe "sync_system" do
      def persist_disabled(*item_names)
        item_names.each do |item_name|
          Store.hset("DEFAULT__current_limits_settings", "INST__HEALTH_STATUS__#{item_name}", JSON.generate({ 'enabled' => false }))
        end
      end

      after(:each) do
        System.telemetry.limits_change_callback = nil
      end

      it "only calls the limits change callback for items with a limits state to clear" do
        calls = []
        System.telemetry.limits_change_callback = ->(_packet, item, old_state, _value, _log) { calls << [item.name, old_state] }
        persist_disabled("TEMP1", "TEMP2")
        System.telemetry.packet("INST", "HEALTH_STATUS").get_item("TEMP1").limits.state = :RED_LOW

        LimitsEventTopic.sync_system(scope: "DEFAULT")
        expect(calls).to eql [["TEMP1", :RED_LOW]]
        # Re-syncing items that are already disabled must not fire again
        LimitsEventTopic.sync_system(scope: "DEFAULT")
        expect(calls).to eql [["TEMP1", :RED_LOW]]
      end

      it "clears the current limits state of disabled items" do
        persist_disabled("TEMP1", "TEMP2")
        Store.hset("DEFAULT__current_limits", "INST__HEALTH_STATUS__TEMP1", "RED_LOW")
        Store.hset("DEFAULT__current_limits", "INST__HEALTH_STATUS__TEMP3", "RED_HIGH")
        LimitsEventTopic.sync_system(scope: "DEFAULT")
        expect(Store.hget("DEFAULT__current_limits", "INST__HEALTH_STATUS__TEMP1")).to eql ""
        expect(Store.hexists("DEFAULT__current_limits", "INST__HEALTH_STATUS__TEMP2")).to be false
        expect(Store.hget("DEFAULT__current_limits", "INST__HEALTH_STATUS__TEMP3")).to eql "RED_HIGH" # Not disabled
        expect(LimitsEventTopic.out_of_limits(scope: "DEFAULT")).to eql [["INST", "HEALTH_STATUS", "TEMP3", "RED_HIGH"]]
      end
    end

    describe "process_event" do
      it "applies the current limits set rather than an older LIMITS_SET event's set" do
        Store.hset("DEFAULT__limits_sets", "DEFAULT", "true")
        Store.hset("DEFAULT__limits_sets", "TVAC", "false")
        System.limits_set = :DEFAULT
        # A delayed reader processing an old switch to TVAC after the switch back to DEFAULT
        LimitsEventTopic.process_event({ 'type' => 'LIMITS_SET', 'set' => 'TVAC' }, scope: "DEFAULT")
        expect(System.limits_set).to eql :DEFAULT
      end

      it "resets custom limits based on each queued LIMITS_SET event's set" do
        resetter = Class.new(CustomLimits) do
          attr_reader :resets

          def initialize
            super()
            @resets = 0
          end

          def call(_value, _packet, _item, _limits_set)
            :GREEN
          end

          def reset
            @resets += 1
          end
        end
        default_limits = resetter.new
        tvac_limits = resetter.new
        temp1 = System.telemetry.packet("INST", "HEALTH_STATUS").get_item("TEMP1")
        temp1.limits.set_custom(:DEFAULT, default_limits, 'resetter.rb', [])
        temp1.limits.set_custom(:TVAC, tvac_limits, 'resetter.rb', [])
        # TVAC was current, then changed to DEFAULT and back to TVAC before decom read either event
        Store.hset("DEFAULT__limits_sets", "DEFAULT", "false")
        Store.hset("DEFAULT__limits_sets", "TVAC", "true")
        System.limits_set = :TVAC
        LimitsEventTopic.process_event({ 'type' => 'LIMITS_SET', 'set' => 'DEFAULT' }, scope: "DEFAULT")
        LimitsEventTopic.process_event({ 'type' => 'LIMITS_SET', 'set' => 'TVAC' }, scope: "DEFAULT")
        expect(System.limits_set).to eql :TVAC
        # TVAC wasn't current while DEFAULT was so it starts without its old history
        expect(tvac_limits.resets).to eql 1
        expect(default_limits.resets).to eql 1
      end

      it "clears the limits state of items without limits in the new limits set" do
        Store.hset("DEFAULT__limits_sets", "DEFAULT", "false")
        Store.hset("DEFAULT__limits_sets", "TVAC", "true")
        packet = System.telemetry.packet("INST", "HEALTH_STATUS")
        temp1 = packet.get_item("TEMP1")
        temp2 = packet.get_item("TEMP2")
        temp1.limits.values = { TVAC: [-80.0, -70.0, 60.0, 80.0] }
        temp1.limits.state = :RED_HIGH
        temp2.limits.state = :RED_HIGH # Falls back to DEFAULT
        calls = []
        packet.limits_change_callback = ->(_packet, item, old_state, _value, log_change) { calls << [item.name, old_state, log_change] }
        System.limits_set = :TVAC
        LimitsEventTopic.process_event({ 'type' => 'LIMITS_SET', 'set' => 'TVAC' }, scope: "DEFAULT")
        expect(calls).to be_empty
        expect(temp1.limits.state).to eql :RED_HIGH

        Store.hset("DEFAULT__limits_sets", "DEFAULT", "true")
        Store.hset("DEFAULT__limits_sets", "TVAC", "false")
        LimitsEventTopic.process_event({ 'type' => 'LIMITS_SET', 'set' => 'DEFAULT' }, scope: "DEFAULT")
        expect(System.limits_set).to eql :DEFAULT
        expect(calls).to eql [["TEMP1", :RED_HIGH, false]]
        expect(temp1.limits.state).to be_nil
        expect(temp2.limits.state).to eql :RED_HIGH
      ensure
        packet&.limits_change_callback = nil
      end
    end

    describe "limits group events" do
      it "sync_system_thread_body applies a LIMITS_GROUP_ENABLE_STATE event" do
        LimitsEventTopic.sync_system_thread_body(scope: "DEFAULT") # Set the stream offset
        Store.hset("DEFAULT__limits_groups", "FIRST", JSON.generate([%w(INST HEALTH_STATUS TEMP1)]))
        event = { type: :LIMITS_GROUP_ENABLE_STATE, group_name: "FIRST", enabled: false,
            time_nsec: Time.now.to_nsec_from_epoch, message: "TEST1" }
        LimitsEventTopic.write(event, scope: "DEFAULT")
        LimitsEventTopic.sync_system_thread_body(scope: "DEFAULT")
        expect(System.limits.enabled?("INST", "HEALTH_STATUS", "TEMP1")).to be false
      end

      it "only disables the group itself without cascade and otherwise clears the flags" do
        Store.hset("DEFAULT__limits_groups", "INST__THERMAL", JSON.generate([%w(INST HEALTH_STATUS TEMP1)]))
        Store.hset("DEFAULT__limits_groups", "INST__ALL", JSON.generate([%w(INST LIMITS_GROUP THERMAL)]))
        event = { type: :LIMITS_GROUP_ENABLE_STATE, target_name: "INST", group_name: "ALL", enabled: false, cascade: false,
                  time_nsec: Time.now.to_nsec_from_epoch, message: "TEST1" }
        LimitsEventTopic.write(event, scope: "DEFAULT")
        expect(LimitsEventTopic.limits_group_settings(scope: "DEFAULT")).to eql({ "INST__ALL" => { 'enabled' => false } })
        # ALL has no items of its own
        expect(Store.hgetall("DEFAULT__current_limits_settings")).to be_empty
        LimitsEventTopic.write(event.merge(enabled: true), scope: "DEFAULT")
        expect(LimitsEventTopic.limits_group_settings(scope: "DEFAULT")).to eql({})

        # With cascade every item below is disabled so the groups follow their
        # members, and enabling one of them later shows in the groups
        LimitsEventTopic.write(event, scope: "DEFAULT")
        LimitsEventTopic.write(event.merge(group_name: "THERMAL"), scope: "DEFAULT")
        expect(LimitsEventTopic.limits_group_settings(scope: "DEFAULT").keys.sort).to eql %w(INST__ALL INST__THERMAL)
        LimitsEventTopic.write(event.merge(cascade: true), scope: "DEFAULT")
        expect(LimitsEventTopic.limits_group_settings(scope: "DEFAULT")).to eql({})
        expect(JSON.parse(Store.hget("DEFAULT__current_limits_settings", "INST__HEALTH_STATUS__TEMP1"))['enabled']).to be false
      end

      it "removes a deleted target's group flags" do
        Store.hset("DEFAULT__limits_group_settings", "INST__ALL", JSON.generate({ 'enabled' => false }))
        Store.hset("DEFAULT__limits_group_settings", "INST2__ALL", JSON.generate({ 'enabled' => false }))
        LimitsEventTopic.delete("INST", "HEALTH_STATUS", scope: "DEFAULT")
        expect(Store.hkeys("DEFAULT__limits_group_settings").sort).to eql %w(INST2__ALL INST__ALL)
        LimitsEventTopic.delete("INST", scope: "DEFAULT")
        expect(Store.hkeys("DEFAULT__limits_group_settings")).to eql %w(INST2__ALL)
      end

      it "applies a LIMITS_GROUP_ENABLE_STATE event without cascade to the group's own items" do
        Store.hset("DEFAULT__limits_groups", "INST__THERMAL", JSON.generate([%w(INST HEALTH_STATUS TEMP1)]))
        Store.hset("DEFAULT__limits_groups", "INST__ALL", JSON.generate([%w(INST LIMITS_GROUP THERMAL), %w(INST HEALTH_STATUS TEMP3)]))
        event = { type: :LIMITS_GROUP_ENABLE_STATE, target_name: "INST", group_name: "ALL", enabled: false, cascade: false,
                  time_nsec: Time.now.to_nsec_from_epoch, message: "TEST1" }
        LimitsEventTopic.write(event, scope: "DEFAULT")
        settings = Store.hgetall("DEFAULT__current_limits_settings").transform_values { |v| JSON.parse(v) }
        expect(settings.keys).to eql ["INST__HEALTH_STATUS__TEMP3"]
        LimitsEventTopic.process_event(JSON.parse(JSON.generate(event)), scope: "DEFAULT")
        expect(System.limits.enabled?("INST", "HEALTH_STATUS", "TEMP1")).to be true
        expect(System.limits.enabled?("INST", "HEALTH_STATUS", "TEMP3")).to be false
      end

      it "sync_system_thread_body applies LIMITS_GROUP_ENABLE_STATE events with and without cascade" do
        LimitsEventTopic.sync_system_thread_body(scope: "DEFAULT") # Set the stream offset
        Store.hset("DEFAULT__limits_groups", "INST__THERMAL", JSON.generate([%w(INST HEALTH_STATUS TEMP1)]))
        Store.hset("DEFAULT__limits_groups", "INST__ALL", JSON.generate([%w(INST LIMITS_GROUP THERMAL), %w(INST HEALTH_STATUS TEMP3)]))
        event = { type: :LIMITS_GROUP_ENABLE_STATE, target_name: "INST", group_name: "ALL", enabled: false,
                  time_nsec: Time.now.to_nsec_from_epoch, message: "TEST1" }
        LimitsEventTopic.write(event, scope: "DEFAULT")
        LimitsEventTopic.sync_system_thread_body(scope: "DEFAULT")
        expect(System.limits.enabled?("INST", "HEALTH_STATUS", "TEMP1")).to be false
        expect(System.limits.enabled?("INST", "HEALTH_STATUS", "TEMP3")).to be false

        LimitsEventTopic.write(event.merge(enabled: true, cascade: false), scope: "DEFAULT")
        LimitsEventTopic.sync_system_thread_body(scope: "DEFAULT")
        expect(System.limits.enabled?("INST", "HEALTH_STATUS", "TEMP1")).to be false
        expect(System.limits.enabled?("INST", "HEALTH_STATUS", "TEMP3")).to be true
        settings = Store.hgetall("DEFAULT__current_limits_settings").transform_values { |v| JSON.parse(v)['enabled'] }
        expect(settings).to eql({ "INST__HEALTH_STATUS__TEMP1" => false, "INST__HEALTH_STATUS__TEMP3" => true })

        LimitsEventTopic.write(event.merge(enabled: true, cascade: true), scope: "DEFAULT")
        LimitsEventTopic.sync_system_thread_body(scope: "DEFAULT")
        expect(System.limits.enabled?("INST", "HEALTH_STATUS", "TEMP1")).to be true
      end

      it "process_event applies the group of the event's target" do
        Store.hset("DEFAULT__limits_groups", "INST__TEMPS", JSON.generate([%w(INST HEALTH_STATUS TEMP1)]))
        Store.hset("DEFAULT__limits_groups", "INST2__TEMPS", JSON.generate([%w(INST HEALTH_STATUS TEMP3)]))
        event = { 'type' => 'LIMITS_GROUP_ENABLE_STATE', 'target_name' => 'INST2', 'group_name' => "TEMPS", 'enabled' => false }
        LimitsEventTopic.process_event(event, scope: "DEFAULT")
        expect(System.limits.enabled?("INST", "HEALTH_STATUS", "TEMP1")).to be true
        expect(System.limits.enabled?("INST", "HEALTH_STATUS", "TEMP3")).to be false

        # Without a target the name is ambiguous so nothing changes
        event = { 'type' => 'LIMITS_GROUP_ENABLE_STATE', 'group_name' => "TEMPS", 'enabled' => false }
        LimitsEventTopic.process_event(event, scope: "DEFAULT")
        expect(System.limits.enabled?("INST", "HEALTH_STATUS", "TEMP1")).to be true
      end

      it "process_event applies the rest of a group when one item fails" do
        allow(System.limits).to receive(:disable).and_call_original
        allow(System.limits).to receive(:disable).with("INST", "HEALTH_STATUS", "TEMP1").and_raise("boom")
        Store.hset("DEFAULT__limits_groups", "FIRST", JSON.generate([%w(INST HEALTH_STATUS TEMP1), %w(INST HEALTH_STATUS TEMP3)]))
        event = { 'type' => 'LIMITS_GROUP_ENABLE_STATE', 'group_name' => "FIRST", 'enabled' => false }
        LimitsEventTopic.process_event(event, scope: "DEFAULT")
        expect(System.limits.enabled?("INST", "HEALTH_STATUS", "TEMP3")).to be false
      end
    end

    ['sync_system', 'sync_system_thread_body'].each do |method|
      describe "self.#{method}" do
        it "syncs our system after evemts" do
          event = { type: :LIMITS_SETTINGS, limits_set: "DEFAULT", target_name: "INST", packet_name: "HEALTH_STATUS",
              item_name: "TEMP1", red_low: -80.0, yellow_low: -70.0, yellow_high: 60.0, red_high: 80.0,
              green_low: -20.0, green_high: 20.0, enabled: true, persistence: 1 }
          LimitsEventTopic.write(event, scope: "DEFAULT")
          LimitsEventTopic.send(method, scope: "DEFAULT")

          event = { type: :LIMITS_ENABLE_STATE, target_name: "INST", packet_name: "HEALTH_STATUS",
              item_name: "TEMP1", enabled: false, time_nsec: Time.now.to_nsec_from_epoch, message: "TEST1" }
          LimitsEventTopic.write(event, scope: "DEFAULT")
          LimitsEventTopic.send(method, scope: "DEFAULT")
          sleep 0.01
          expect(System.limits.enabled?("INST", "HEALTH_STATUS", "TEMP1")).to be false

          event = { type: :LIMITS_ENABLE_STATE, target_name: "INST", packet_name: "HEALTH_STATUS",
              item_name: "TEMP1", enabled: true, time_nsec: Time.now.to_nsec_from_epoch, message: "TEST1" }
          LimitsEventTopic.write(event, scope: "DEFAULT")
          LimitsEventTopic.send(method, scope: "DEFAULT")
          sleep 0.01
          expect(System.limits.enabled?("INST", "HEALTH_STATUS", "TEMP1")).to be true

          limits = System.limits.get("INST", "HEALTH_STATUS", "TEMP1")
          expect(limits[0]).to eql :DEFAULT
          expect(limits[1]).to eql 1
          expect(limits[2]).to eql true
          expect(limits[3]).to eql(-80.0)
          expect(limits[4]).to eql(-70.0)
          expect(limits[5]).to eql 60.0
          expect(limits[6]).to eql 80.0
          expect(limits[7]).to eql(-20.0)
          expect(limits[8]).to eql 20.0

          event = { type: :LIMITS_SETTINGS, limits_set: "DEFAULT", target_name: "INST", packet_name: "HEALTH_STATUS",
              item_name: "TEMP1", red_low: -50.0, yellow_low: -40.0, yellow_high: 40.0, red_high: 50.0,
              persistence: 5 }
          LimitsEventTopic.write(event, scope: "DEFAULT")
          LimitsEventTopic.send(method, scope: "DEFAULT")
          sleep 0.01
          limits = System.limits.get("INST", "HEALTH_STATUS", "TEMP1")
          expect(limits[0]).to eql :DEFAULT
          expect(limits[1]).to eql 5
          expect(limits[2]).to eql true
          expect(limits[3]).to eql(-50.0)
          expect(limits[4]).to eql(-40.0)
          expect(limits[5]).to eql 40.0
          expect(limits[6]).to eql 50.0
          expect(limits[7]).to be nil
          expect(limits[8]).to be nil

          if method == 'sync_system_thread_body'
            event = { type: :LIMITS_SETTINGS, limits_set: "TVAC", target_name: "TGT1", packet_name: "PKT1",
                item_name: "ITEM1", red_low: -50.0, yellow_low: -40.0, yellow_high: 40.0, red_high: 50.0,
                persistence: 1 }
            LimitsEventTopic.write(event, scope: "DEFAULT")
            LimitsEventTopic.write({ type: :LIMITS_SET, set: "TVAC", message: "Limits Set" }, scope: "DEFAULT")
            LimitsEventTopic.send(method, scope: "DEFAULT")
            sleep 0.01
            expect(System.limits_set).to eql :TVAC
          end
        end

        it "syncs our system after LIMITS_GROUP_ENABLE_STATE events" do
          # Targets not in this System are ignored
          Store.hset("DEFAULT__limits_groups", "FIRST", JSON.generate([%w(INST HEALTH_STATUS TEMP1), %w(INST HEALTH_STATUS TEMP3), %w(NOTGT NOPKT NOITEM)]))
          event = { type: :LIMITS_GROUP_ENABLE_STATE, group_name: "FIRST", enabled: false,
              time_nsec: Time.now.to_nsec_from_epoch, message: "TEST1" }
          LimitsEventTopic.write(event, scope: "DEFAULT")
          LimitsEventTopic.send(method, scope: "DEFAULT")
          sleep 0.01
          expect(System.limits.enabled?("INST", "HEALTH_STATUS", "TEMP1")).to be false
          expect(System.limits.enabled?("INST", "HEALTH_STATUS", "TEMP2")).to be true
          expect(System.limits.enabled?("INST", "HEALTH_STATUS", "TEMP3")).to be false

          event = { type: :LIMITS_GROUP_ENABLE_STATE, group_name: "FIRST", enabled: true,
              time_nsec: Time.now.to_nsec_from_epoch, message: "TEST2" }
          LimitsEventTopic.write(event, scope: "DEFAULT")
          LimitsEventTopic.send(method, scope: "DEFAULT")
          sleep 0.01
          expect(System.limits.enabled?("INST", "HEALTH_STATUS", "TEMP1")).to be true
          expect(System.limits.enabled?("INST", "HEALTH_STATUS", "TEMP3")).to be true
        end
      end
    end
  end
end
