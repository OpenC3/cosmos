# encoding: ascii-8bit

# Copyright 2026 OpenC3, Inc.
# All Rights Reserved.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
# See LICENSE.md for more details.

# This file may also be used under the terms of a commercial license
# if purchased from OpenC3, Inc.

require 'spec_helper'
require 'openc3/microservices/decom_microservice'
require 'openc3/packets/limits_response'
require 'openc3/models/metric_model'
require 'openc3/topics/telemetry_topic'
require 'openc3/topics/limits_event_topic'
require 'openc3/script/extract'

module OpenC3
  describe DecomMicroservice do
    class ApiTest
      include Extract
      include Api
      include Authorization
    end

    before(:each) do
      redis = mock_redis()
      setup_system()
      allow(redis).to receive(:xread).and_wrap_original do |m, *args|
        # Only use the first two arguments as the last argument is keyword block:
        result = m.call(*args[0..1])
        # Create a slight delay to simulate the blocking call
        sleep 0.001 if result and result.length == 0
        result
      end

      model = TargetModel.new(folder_name: 'INST', name: 'INST', scope: "DEFAULT")
      model.create
      model.update_store(System.new(['INST'], File.join(SPEC_DIR, 'install', 'config', 'targets')))
      model = MicroserviceModel.new(name: "DEFAULT__DECOM__INST_INT", scope: "DEFAULT", topics: ["DEFAULT__TELEMETRY__{INST}__HEALTH_STATUS"], target_names: ["INST"])
      model.create
      @dm = DecomMicroservice.new("DEFAULT__DECOM__INST_INT")
      @api = ApiTest.new
      @dm_thread = Thread.new { @dm.run }
      sleep 0.001 # Allow the thread to start
    end

    after(:each) do
      @dm.shutdown()
      @dm_thread.join()
    end

    describe "run" do
      it "decommutates a packet from raw to engineering values" do
        packet = System.telemetry.packet('INST', 'HEALTH_STATUS')
        packet.extra ||= {}
        packet.extra['STATUS'] = 'OK'
        packet.received_time = Time.now.sys
        capture_io do |stdout|
          TelemetryTopic.write_packet(packet, scope: 'DEFAULT')
          # Limits messages are logged before the CVT is written, so wait for
          # the CVT (the last step of decom) rather than sleeping
          wait_for { @api.tlm("INST HEALTH_STATUS TEMP1") }
          expect(stdout.string).to include("INST HEALTH_STATUS TEMP1 = -100.0 is RED_LOW (-80.0)")
          expect(stdout.string).to include("INST HEALTH_STATUS TEMP2 = -100.0 is RED_LOW (-60.0)")
          expect(stdout.string).to include("INST HEALTH_STATUS TEMP3 = -100.0 is RED_LOW (-25.0)")
          expect(stdout.string).to include("INST HEALTH_STATUS TEMP4 = -100.0 is RED_LOW (-80.0)")
          expect(stdout.string).to include("INST HEALTH_STATUS GROUND1STATUS = UNAVAILABLE is YELLOW")
          expect(stdout.string).to include("INST HEALTH_STATUS GROUND2STATUS = UNAVAILABLE is YELLOW")
        end
        expect(@api.tlm("INST HEALTH_STATUS TEMP1")).to eql(-100.0)
        expect(@api.tlm("INST HEALTH_STATUS TEMP2")).to eql(-100.0)
        expect(@api.tlm("INST HEALTH_STATUS TEMP3")).to eql(-100.0)
        expect(@api.tlm("INST HEALTH_STATUS TEMP4")).to eql(-100.0)

        events = LimitsEventTopic.read(0, scope: "DEFAULT")
        expect(events.length).to eql(6)
        # Check the first one completely
        expect(events[0][1]['type']).to eql("LIMITS_CHANGE")
        expect(events[0][1]['target_name']).to eql("INST")
        expect(events[0][1]['packet_name']).to eql("HEALTH_STATUS")
        expect(events[0][1]['item_name']).to eql("TEMP1")
        expect(events[0][1]['old_limits_state']).to eql("")
        expect(events[0][1]['new_limits_state']).to eql("RED_LOW")
        expect(events[0][1]['time_nsec']).to be > 0
        expect(events[0][1]['message']).to eql("INST HEALTH_STATUS TEMP1 = -100.0 is RED_LOW (-80.0)")
        expect(events[1][1]['message']).to eql("INST HEALTH_STATUS TEMP2 = -100.0 is RED_LOW (-60.0)")
        expect(events[2][1]['message']).to eql("INST HEALTH_STATUS TEMP3 = -100.0 is RED_LOW (-25.0)")
        expect(events[3][1]['message']).to eql("INST HEALTH_STATUS TEMP4 = -100.0 is RED_LOW (-80.0)")
        expect(events[4][1]['message']).to eql("INST HEALTH_STATUS GROUND1STATUS = UNAVAILABLE is YELLOW")
        expect(events[5][1]['message']).to eql("INST HEALTH_STATUS GROUND2STATUS = UNAVAILABLE is YELLOW")

        packet.disable_limits("TEMP3")
        packet.write("TEMP1", 0.0)
        packet.write("TEMP2", 0.0)
        packet.write("TEMP3", 0.0)
        capture_io do |stdout|
          TelemetryTopic.write_packet(packet, scope: 'DEFAULT')
          sleep 0.01
          expect(stdout.string).to match(/INST HEALTH_STATUS TEMP1 = .* is BLUE \(-20.0 to 20.0\)/)
          expect(stdout.string).to match(/INST HEALTH_STATUS TEMP2 = .* is GREEN \(-55.0 to 30.0\)/)
        end

        # Start reading from the last event's ID
        events = LimitsEventTopic.read(events[-1][0], scope: "DEFAULT")
        expect(events.length).to eql(3)
        expect(events[0][1]['type']).to eql("LIMITS_CHANGE")
        expect(events[0][1]['target_name']).to eql("INST")
        expect(events[0][1]['packet_name']).to eql("HEALTH_STATUS")
        expect(events[0][1]['item_name']).to eql("TEMP3")
        expect(events[0][1]['old_limits_state']).to eql("RED_LOW")
        expect(events[0][1]['new_limits_state']).to eql("")
        expect(events[0][1]['time_nsec']).to be > 0
        expect(events[0][1]['message']).to eql("INST HEALTH_STATUS TEMP3 is disabled")
        expect(events[1][1]['message']).to match(/INST HEALTH_STATUS TEMP1 = .* is BLUE \(-20.0 to 20.0\)/)
        expect(events[2][1]['message']).to match(/INST HEALTH_STATUS TEMP2 = .* is GREEN \(-55.0 to 30.0\)/)
      end

      it "falls back to DEFAULT limits set when selected set is not defined for an item" do
        packet = System.telemetry.packet('INST', 'HEALTH_STATUS')
        packet.received_time = Time.now.sys
        # TEMP4 only has DEFAULT limits (no TVAC), TEMP1 has both DEFAULT and TVAC
        temp4 = packet.get_item("TEMP4")
        temp1 = packet.get_item("TEMP1")

        # Set the system limits set to TVAC
        System.limits_set = :TVAC

        # TEMP4 has no TVAC limits, so it should fall back to DEFAULT limits (-80.0 -70.0 60.0 80.0)
        temp4.limits.state = :RED_LOW
        capture_io do |stdout|
          @dm.limits_change_callback(packet, temp4, nil, -100.0, true)
          # Should not raise a KeyError, and should use DEFAULT limits values
          expect(stdout.string).to include("INST HEALTH_STATUS TEMP4 = -100.0 is RED_LOW (-80.0)")
        end

        # TEMP1 has TVAC limits, so it should use TVAC limits (-80.0 -30.0 30.0 80.0)
        temp1.limits.state = :RED_LOW
        capture_io do |stdout|
          @dm.limits_change_callback(packet, temp1, nil, -100.0, true)
          expect(stdout.string).to include("INST HEALTH_STATUS TEMP1 = -100.0 is RED_LOW (-80.0)")
        end

        # Restore the default limits set
        System.limits_set = :DEFAULT
      end

      it "reports an item without limits in the current limits set" do
        packet = System.telemetry.packet('INST', 'HEALTH_STATUS')
        packet.received_time = Time.now.sys
        temp4 = packet.get_item("TEMP4")
        original = temp4.limits.values
        temp4.limits.values = { TVAC: [-80.0, -70.0, 60.0, 80.0] }
        temp4.limits.enabled = true
        temp4.limits.state = nil
        System.limits_set = :DEFAULT
        events = LimitsEventTopic.read(nil, scope: "DEFAULT")
        @dm.limits_change_callback(packet, temp4, :RED_LOW, nil, false)
        events = LimitsEventTopic.read(events[-1] ? events[-1][0] : '0-0', scope: "DEFAULT")
        expect(events[-1][1]['old_limits_state']).to eql("RED_LOW")
        expect(events[-1][1]['new_limits_state']).to eql("")
        expect(events[-1][1]['message']).to eql("INST HEALTH_STATUS TEMP4 has no DEFAULT limits")
      ensure
        temp4&.limits&.values = original
      end

      it "reports an item with STATE without a color in the current limits set" do
        packet = System.telemetry.packet('INST', 'HEALTH_STATUS')
        packet.received_time = Time.now.sys
        item = packet.get_item("GROUND1STATUS")
        item.limits.enabled = true
        item.limits.state = nil
        System.limits_set = :DEFAULT
        events = LimitsEventTopic.read(nil, scope: "DEFAULT")
        @dm.limits_change_callback(packet, item, :BLUE, nil, false)
        events = LimitsEventTopic.read(events[-1] ? events[-1][0] : '0-0', scope: "DEFAULT")
        expect(events[-1][1]['old_limits_state']).to eql("BLUE")
        expect(events[-1][1]['new_limits_state']).to eql("")
        expect(events[-1][1]['message']).to eql("INST HEALTH_STATUS GROUND1STATUS has no DEFAULT color for its state")
      end

      it "shows the GREEN range of undefined (nil) limits" do
        packet = System.telemetry.packet('INST', 'HEALTH_STATUS')
        packet.received_time = Time.now.sys
        temp4 = packet.get_item("TEMP4")
        original = temp4.limits.values
        {
          [nil, -70.0, 60.0, nil] => "(-70.0 to 60.0)",
          [-80.0, nil, nil, 80.0] => "(-80.0 to 80.0)",
          [nil, nil, 60.0, 80.0] => "(-Infinity to 60.0)",
          [-80.0, -70.0, nil, nil] => "(-70.0 to Infinity)",
        }.each do |values, range|
          temp4.limits.values = { DEFAULT: values }
          temp4.limits.state = :GREEN
          capture_io do |stdout|
            @dm.limits_change_callback(packet, temp4, :RED_LOW, 0.0, true)
            expect(stdout.string).to include("INST HEALTH_STATUS TEMP4 = 0.0 is GREEN #{range}")
          end
        end
      ensure
        temp4&.limits&.values = original
        temp4&.limits&.state = nil
      end

      it "includes the change type for change limits" do
        item = nil
        packet = System.telemetry.packet('INST', 'HEALTH_STATUS')
        packet.received_time = Time.now.sys
        item = packet.get_item("COLLECTS")
        item.limits.change_type = :SEQUENCE
        item.limits.state = :RED
        capture_io do |stdout|
          @dm.limits_change_callback(packet, item, :GREEN, 5, true)
          expect(stdout.string).to include("INST HEALTH_STATUS COLLECTS = 5 is RED (SEQUENCE)")
        end
        capture_io do |stdout|
          @dm.limits_change_callback(packet, item, :GREEN, false, true)
          expect(stdout.string).to include("INST HEALTH_STATUS COLLECTS = false is RED (SEQUENCE)")
        end
      ensure
        item&.limits&.change_type = nil
        item&.limits&.state = nil
      end

      it "includes the class name for custom limits" do
        item = nil
        packet = System.telemetry.packet('INST', 'HEALTH_STATUS')
        packet.received_time = Time.now.sys
        item = packet.get_item("TEMP1")
        stub_const("OpenC3::TempRiseLimits", Class.new(CustomLimits))
        item.limits.custom = { DEFAULT: TempRiseLimits.new }
        original = item.limits.values
        item.limits.values = { TVAC: [-80.0, -30.0, 30.0, 80.0] }
        item.limits.state = :RED
        capture_io do |stdout|
          @dm.limits_change_callback(packet, item, :GREEN, 5, true)
          expect(stdout.string).to include("INST HEALTH_STATUS TEMP1 = 5 is RED (TempRiseLimits)")
        end
        item.limits.state = nil
        capture_io do |_stdout|
          @dm.limits_change_callback(packet, item, :RED, nil, false)
          expect(LimitsEventTopic.read(0, scope: 'DEFAULT')[-1][1]['message']).to eql "INST HEALTH_STATUS TEMP1 has no TempRiseLimits limits state"
        end
      ensure
        item&.limits&.custom = nil
        item&.limits&.values = original if item
        item&.limits&.state = nil
      end

      it "falls back to DEFAULT limits set for GREEN and BLUE states" do
        packet = System.telemetry.packet('INST', 'HEALTH_STATUS')
        packet.received_time = Time.now.sys
        temp4 = packet.get_item("TEMP4")

        System.limits_set = :TVAC

        # TEMP4 only has DEFAULT limits: -80.0 -70.0 60.0 80.0 (no green/blue range)
        # Test GREEN state - should display YELLOW_LOW to YELLOW_HIGH range
        temp4.limits.state = :GREEN
        capture_io do |stdout|
          @dm.limits_change_callback(packet, temp4, :RED_LOW, 0.0, true)
          expect(stdout.string).to include("INST HEALTH_STATUS TEMP4 = 0.0 is GREEN (-70.0 to 60.0)")
        end

        # Restore the default limits set
        System.limits_set = :DEFAULT
      end

      it "resyncs limits when limits events are trimmed before they are read" do
        limits_change = lambda do |i|
          { type: :LIMITS_CHANGE, target_name: "TGT1", packet_name: "PKT1", item_name: "ITEM#{i}",
            old_limits_state: "GREEN", new_limits_state: "RED_HIGH", time_nsec: Time.now.to_nsec_from_epoch, message: "TEST" }
        end
        # Decom only detects gaps after it has read a limits event so give it one first
        LimitsEventTopic.write(limits_change.call(0), scope: "DEFAULT")
        50.times do
          break if @dm.instance_variable_get(:@limits_event_offset) != '0-0'
          sleep 0.01
        end
        expect(@dm.instance_variable_get(:@limits_event_offset)).not_to eql '0-0'

        entered = Queue.new
        released = false
        allow(@dm).to receive(:decom_packet) do
          entered << true
          sleep 0.001 until released
        end
        packet = System.telemetry.packet('INST', 'HEALTH_STATUS')
        packet.received_time = Time.now.sys
        # Retry until the run thread has started reading and picks up the packet
        busy = nil
        50.times do
          TelemetryTopic.write_packet(packet, scope: 'DEFAULT')
          busy = entered.pop(timeout: 0.1)
          break if busy
        end
        expect(busy).to be true

        # While decom is busy, disable the group and then flood the stream with
        # enough LIMITS_CHANGE events to trim the group event before it is read
        Store.hset("DEFAULT__limits_groups", "FIRST", JSON.generate([%w(INST HEALTH_STATUS TEMP1)]))
        LimitsEventTopic.write({ type: :LIMITS_GROUP_ENABLE_STATE, group_name: "FIRST", enabled: false,
            time_nsec: Time.now.to_nsec_from_epoch, message: "TEST" }, scope: "DEFAULT")
        1500.times { |i| LimitsEventTopic.write(limits_change.call(i), scope: "DEFAULT") }
        expect(LimitsEventTopic.read(0, scope: "DEFAULT").map { |_, event| event['type'] }).not_to include("LIMITS_GROUP_ENABLE_STATE")

        capture_io do |stdout|
          released = true
          50.times do
            break unless System.limits.enabled?("INST", "HEALTH_STATUS", "TEMP1")
            sleep 0.01
          end
          expect(stdout.string).to include("Limits events were trimmed before they could be read, resyncing limits")
        end
        expect(System.limits.enabled?("INST", "HEALTH_STATUS", "TEMP1")).to be false
      end

      it "does not publish the limits changes made while resyncing" do
        Store.hset("DEFAULT__current_limits_settings", "INST__HEALTH_STATUS__TEMP1", JSON.generate({ 'enabled' => false }))
        Store.hset("DEFAULT__current_limits", "INST__HEALTH_STATUS__TEMP1", "GREEN")
        System.telemetry.packet('INST', 'HEALTH_STATUS').get_item('TEMP1').limits.state = :GREEN
        allow(LimitsEventTopic).to receive(:events_trimmed?).and_return(true)
        expect(LimitsEventTopic).to receive(:write).with(hash_including(type: :LIMITS_CHANGE, item_name: "TEMP1"), scope: 'DEFAULT', publish: false).and_call_original

        capture_io do |stdout|
          @dm.resync_if_limits_events_trimmed
          expect(stdout.string).to include("resyncing limits")
        end
        # The store is still updated so the overall limits state is correct
        expect(Store.hget("DEFAULT__current_limits", "INST__HEALTH_STATUS__TEMP1")).to eql ""
        expect(LimitsEventTopic.read(0, scope: "DEFAULT").map { |_, event| event['item_name'] }).not_to include("TEMP1")
        expect(@dm.instance_variable_get(:@resyncing_limits)).to be false
      end

      it "queues the decom writes every 0.1s by default" do
        expect(@dm.instance_variable_get(:@queued)).to be true
        expect(EphemeralStoreQueued.instance(db_shard: 0).instance_variable_get(:@update_interval)).to eql 0.1
        expect(StoreQueued.instance(db_shard: 0).instance_variable_get(:@update_interval)).to eql 0.1
      end

      it "uses the UPDATE_INTERVAL option and disables queuing with 0" do
        @dm.instance_variable_set(:@config, { 'options' => [['UPDATE_INTERVAL', 0.5]] })
        expect(EphemeralStoreQueued).to receive(:set_update_interval_all_shards).with(0.5, fastest: true)
        expect(StoreQueued).to receive(:set_update_interval_all_shards).with(0.5, fastest: true)
        @dm.setup_queued_writes
        expect(@dm.instance_variable_get(:@queued)).to be true

        @dm.instance_variable_set(:@config, { 'options' => [['UPDATE_INTERVAL', '0']] })
        @dm.setup_queued_writes
        expect(@dm.instance_variable_get(:@queued)).to be false
      end

      it "uses the fastest UPDATE_INTERVAL of the decoms in one process" do
        # Like the decoms of a microservice group, which share the process's queues
        @dm.instance_variable_set(:@config, { 'options' => [['UPDATE_INTERVAL', 0.01]] })
        @dm.setup_queued_writes
        @dm.instance_variable_set(:@config, { 'options' => [['UPDATE_INTERVAL', 5.0]] })
        @dm.setup_queued_writes
        expect(EphemeralStoreQueued.instance(db_shard: 0).update_interval).to eql 0.01
        expect(StoreQueued.instance(db_shard: 0).update_interval).to eql 0.01
      end

      it "handles exceptions in the thread" do
        expect(@dm).to receive(:microservice_cmd).and_raise("Bad command")
        capture_io do |stdout|
          Topic.write_topic("MICROSERVICE__DEFAULT__DECOM__INST_INT", { 'connect' => 'true' }, '*', 100)
          sleep 0.01
          expect(stdout.string).to include("Decom error: RuntimeError : Bad command")
        end
        # This is an implementation detail but we want to ensure the error was logged
        expect(@dm.instance_variable_get("@metric").data['decom_error_total']['value']).to eql(1)
      end

      it "handles exceptions in user processors" do
        packet = System.telemetry.packet('INST', 'HEALTH_STATUS')
        processor = double(Processor).as_null_object
        expect(processor).to receive(:call).and_raise("Bad processor")
        packet.processors['TEMP1'] = processor
        packet.received_time = Time.now.sys
        capture_io do |stdout|
          TelemetryTopic.write_packet(packet, scope: 'DEFAULT')
          # The processor error is logged before the CVT is written, so wait
          # for the CVT (the last step of decom) rather than sleeping
          wait_for { @api.tlm("INST HEALTH_STATUS TEMP1") }
          expect(stdout.string).to include("Bad processor")
        end
        # This is an implementation detail but we want to ensure the error was logged
        expect(@dm.instance_variable_get("@metric").data['decom_error_total']['value']).to eql(1)
        # CVT is still set
        expect(@api.tlm("INST HEALTH_STATUS TEMP1")).to eql(-100.0)
        expect(@api.tlm("INST HEALTH_STATUS TEMP2")).to eql(-100.0)
      end

      it "handles limits responses in another thread" do
        class DelayedLimitsResponse < LimitsResponse
          def call(packet, item, old_limits_state)
            sleep 0.1
          end
        end

        packet = System.telemetry.packet('INST', 'HEALTH_STATUS')
        temp1 = packet.get_item("TEMP1")
        temp1.limits.response = DelayedLimitsResponse.new
        packet.received_time = Time.now.sys
        TelemetryTopic.write_packet(packet, scope: 'DEFAULT')
        sleep 0.01
        # Verify that even though the limits response sleeps for 0.1s, the decom thread is not blocked
        expect(@dm.instance_variable_get("@metric").data['decom_duration_seconds']['value']).to be < 0.01
      end

      it "initializes limits_response_queue before sync_system can fire the callback" do
        # Regression: @limits_response_queue must be initialized before the
        # limits_change_callback is registered. LimitsEventTopic.sync_system
        # (called from initialize) calls System.limits.disable on items
        # persisted as disabled, which fires the callback - which writes to
        # @limits_response_queue. Without the fix the callback hits a nil
        # queue and raises NoMethodError on `<<`.
        @dm.shutdown
        @dm_thread.join

        klass = Class.new(LimitsResponse) do
          def call(_packet, _item, _old_limits_state)
            # Simple stub to test the callback
          end
        end
        temp1 = System.telemetry.packet('INST', 'HEALTH_STATUS').get_item('TEMP1')
        temp1.limits.response = klass.new
        # Disabling only fires the callback when the item has a limits state to clear
        temp1.limits.state = :RED_LOW

        Store.hset(
          "DEFAULT__current_limits_settings",
          "INST__HEALTH_STATUS__TEMP1",
          JSON.generate({
            'enabled' => false,
            'persistence_setting' => 1,
            'DEFAULT' => {
              'red_low' => -80.0,
              'yellow_low' => -70.0,
              'yellow_high' => 60.0,
              'red_high' => 80.0,
            },
          })
        )

        expect { @dm = DecomMicroservice.new("DEFAULT__DECOM__INST_INT") }.not_to raise_error
        queue = @dm.instance_variable_get("@limits_response_queue")
        expect(queue).not_to be_nil
        expect(queue.size).to eql(1)
        @dm_thread = Thread.new { @dm.run }
        sleep 0.001
      end

      it "handles exceptions in limits responses" do
        class BadLimitsResponse < LimitsResponse
          def call(packet, item, old_limits_state)
            raise "Bad response"
          end
        end

        packet = System.telemetry.packet('INST', 'HEALTH_STATUS')
        temp1 = packet.get_item("TEMP1")
        temp1.limits.response = BadLimitsResponse.new
        packet.received_time = Time.now.sys
        capture_io do |stdout|
          TelemetryTopic.write_packet(packet, scope: 'DEFAULT')
          sleep 0.01
          expect(stdout.string).to include("INST HEALTH_STATUS TEMP1 Limits Response Exception!")
          expect(stdout.string).to include("Bad response")
        end
        lrt = @dm.instance_variable_get("@limits_response_thread")
        expect(lrt.instance_variable_get("@metric").data['limits_response_error_total']['value']).to eql(1)
      end

      it "defaults stored_limits_mode to PROCESS" do
        expect(@dm.instance_variable_get("@stored_limits_mode")).to eql('PROCESS')
      end
    end

    describe "stored_limits_mode" do
      before(:each) do
        # Shut down the default microservice from the outer before(:each)
        @dm.shutdown()
        @dm_thread.join()
      end

      after(:each) do
        @dm.shutdown()
        @dm_thread.join()
      end

      def start_decom_with_mode(mode)
        # Update the target model with the desired stored_limits_mode
        target = TargetModel.get_model(name: 'INST', scope: 'DEFAULT')
        target.stored_limits_mode = mode
        target.create(update: true)
        @dm = DecomMicroservice.new("DEFAULT__DECOM__INST_INT")
        @dm_thread = Thread.new { @dm.run }
        sleep 0.001
      end

      it "loads stored_limits_mode from TargetModel" do
        start_decom_with_mode('DISABLE')
        expect(@dm.instance_variable_get("@stored_limits_mode")).to eql('DISABLE')
      end

      it "in LOG mode, logs limits changes for stored packets but skips reactions" do
        start_decom_with_mode('LOG')

        class TrackingLimitsResponse < LimitsResponse
          @@called = false
          def self.called?; @@called; end
          def self.reset!; @@called = false; end
          def call(_packet, _item, _old_limits_state)
            @@called = true
          end
        end

        TrackingLimitsResponse.reset!
        packet = System.telemetry.packet('INST', 'HEALTH_STATUS')
        temp1 = packet.get_item("TEMP1")
        temp1.limits.response = TrackingLimitsResponse.new
        packet.received_time = Time.now.sys
        packet.stored = true

        capture_io do |stdout|
          TelemetryTopic.write_packet(packet, scope: 'DEFAULT')
          sleep 0.01
          # Limits changes are still logged
          expect(stdout.string).to include("INST HEALTH_STATUS TEMP1")
          expect(stdout.string).to include("RED_LOW")
        end

        # Limits response should NOT be called
        expect(TrackingLimitsResponse.called?).to be false

        # Events should be published to the stream with stored flag
        events = LimitsEventTopic.read(0, scope: "DEFAULT")
        stored_events = events.select { |_id, e| e['suppress_stored'] == true }
        expect(stored_events.length).to be > 0

        # current_limits should NOT be updated (stored flag prevents it)
        out = LimitsEventTopic.out_of_limits(scope: "DEFAULT")
        expect(out.length).to eql 0
      end

      it "in DISABLE mode, skips limits checking entirely for stored packets" do
        start_decom_with_mode('DISABLE')

        packet = System.telemetry.packet('INST', 'HEALTH_STATUS')
        packet.received_time = Time.now.sys
        packet.stored = true

        capture_io do |stdout|
          TelemetryTopic.write_packet(packet, scope: 'DEFAULT')
          sleep 0.01
          # No limits change messages should be logged for stored packets
          expect(stdout.string).not_to include("RED_LOW")
          expect(stdout.string).not_to include("YELLOW")
        end

        # No limits events should be generated
        events = LimitsEventTopic.read(0, scope: "DEFAULT")
        expect(events.length).to eql 0

        # current_limits should NOT be updated
        out = LimitsEventTopic.out_of_limits(scope: "DEFAULT")
        expect(out.length).to eql 0
      end
    end
  end

  describe DecomMicroservice, "multiple db_shards" do
    # INST lives on db_shard 1 so its decom microservice reads its topics from
    # db_shard 1 and everything it writes back must land there too
    before(:each) do
      mock_redis()
      setup_system()
      setup_target_db_shards({ 'INST' => 1, 'SYSTEM' => 0 })
      model = MicroserviceModel.new(name: "DEFAULT__DECOM__INST", scope: "DEFAULT", topics: ["DEFAULT__TELEMETRY__{INST}__HEALTH_STATUS"], target_names: ["INST"], db_shard: 1)
      model.create
      @dm = DecomMicroservice.new("DEFAULT__DECOM__INST")
      @dm_thread = Thread.new { @dm.run }
      sleep 0.01 # Allow the thread to start
    end

    after(:each) do
      @dm.shutdown()
      @dm_thread.join()
    end

    it "decommutates telemetry on the target's db_shard" do
      packet = System.telemetry.packet('INST', 'HEALTH_STATUS')
      packet.write('TEMP1', 10.0)
      packet.received_time = Time.now.sys
      capture_io do |_stdout|
        TelemetryTopic.write_packet(packet, scope: 'DEFAULT')
        sleep 0.1
      end
      _, msg_hash = EphemeralStore.instance(db_shard: 1).get_newest_message("DEFAULT__DECOM__{INST}__HEALTH_STATUS")
      expect(JSON.parse(msg_hash['json_data'])['TEMP1__C']).to be_within(0.1).of(10.0)
      cvt = JSON.parse(Store.instance(db_shard: 1).hget("DEFAULT__tlm__INST", "HEALTH_STATUS"))
      expect(cvt['TEMP1__C']).to be_within(0.1).of(10.0)
    end

    it "acks inject_tlm on the target's db_shard" do
      capture_io do |_stdout|
        expect { DecomInterfaceTopic.inject_tlm("INST", "HEALTH_STATUS", { 'TEMP1' => 10.0 }, timeout: 1, scope: 'DEFAULT') }.to_not raise_error
      end
      _, msg_hash = EphemeralStore.instance(db_shard: 1).get_newest_message("DEFAULT__TELEMETRY__{INST}__HEALTH_STATUS")
      expect(msg_hash['packet_name']).to eql 'HEALTH_STATUS'
    end

    it "acks build_cmd on the target's db_shard" do
      result = DecomInterfaceTopic.build_cmd("INST", "ABORT", {}, true, false, timeout: 1, scope: 'DEFAULT')
      expect(result['result']).to eql 'SUCCESS'
      expect(result['packet_name']).to eql 'ABORT'
    end

    it "acks get_tlm_buffer on the target's db_shard" do
      System.telemetry.packet('INST', 'HEALTH_STATUS').received_time = Time.now.sys
      result = DecomInterfaceTopic.get_tlm_buffer("INST", "HEALTH_STATUS", timeout: 1, scope: 'DEFAULT')
      expect(result['result']).to eql 'SUCCESS'
      expect(result['packet_name']).to eql 'HEALTH_STATUS'
    end
  end

  describe DecomMicroservice, "sharing a process" do
    # Decom microservices in one MULTI or MULTIGROUP process share System
    before(:each) do
      mock_redis()
      setup_system()
      %w(INST SYSTEM).each do |target_name|
        TargetModel.new(folder_name: target_name, name: target_name, scope: "DEFAULT").create
        MicroserviceModel.new(name: "DEFAULT__DECOM__#{target_name}", scope: "DEFAULT", target_names: [target_name],
                              topics: ["DEFAULT__TELEMETRY__{#{target_name}}__HEALTH_STATUS"]).create
      end
    end

    after(:each) do
      @inst&.shutdown
      @system&.shutdown
    end

    def start
      @inst = DecomMicroservice.new("DEFAULT__DECOM__INST")
      @system = DecomMicroservice.new("DEFAULT__DECOM__SYSTEM")
    end

    it "gets limits changes for its own target only" do
      start()
      System.telemetry.packets('INST').each do |_name, packet|
        expect(packet.instance_variable_get(:@limits_change_callback).receiver).to be @inst
      end
      System.telemetry.packets('SYSTEM').each do |_name, packet|
        expect(packet.instance_variable_get(:@limits_change_callback).receiver).to be @system
      end
    end

    it "applies limits events to its own targets only" do
      start()
      expect(@inst.instance_variable_get(:@limits_telemetry).keys).to eql ['INST']
      expect(@system.instance_variable_get(:@limits_telemetry).keys).to eql ['SYSTEM']
    end

    it "reports a persisted limits disable once, not once per decom" do
      # Each decom syncing every target would disable the item, and run its
      # target's limits change callback, once per decom. Give it a state so
      # the disable is reported (disabling an item with no state isn't).
      System.telemetry.packet('INST', 'HEALTH_STATUS').get_item('TEMP1').limits.state = :GREEN
      Store.hset("DEFAULT__current_limits_settings", "INST__HEALTH_STATUS__TEMP1", JSON.generate({ 'enabled' => false }))
      capture_io { start() }
      disabled = LimitsEventTopic.read(0, scope: "DEFAULT").select do |_id, event|
        event['type'] == 'LIMITS_CHANGE' and event['target_name'] == 'INST' and event['item_name'] == 'TEMP1'
      end
      expect(disabled.length).to eql 1
      expect(System.telemetry.packet('INST', 'HEALTH_STATUS').get_item('TEMP1').limits.enabled).to be false
    end
  end
end
