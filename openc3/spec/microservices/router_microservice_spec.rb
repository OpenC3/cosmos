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
require 'openc3/api/interface_api'
require 'openc3/script/extract'
require 'openc3/interfaces/interface'
require 'openc3/utilities/authorization'
require 'openc3/microservices/router_microservice'

module OpenC3
  describe RouterMicroservice do
    class ApiTest
      include Extract
      include Api
      include Authorization
    end

    class TestRouter < Interface
      def initialize
        super
        @connected = false
      end

      def read_allowed?
        raise 'test-error' if $read_allowed_raise

        super
      end

      def connect
        super
        @data = "\x00"
        @connected = true
        raise 'test-error' if $connect_raise
      end

      def connected?
        @connected
      end

      def disconnect
        $disconnect_count += 1
        @data = nil # Upon disconnect the read_interface should return nil
        sleep $disconnect_delay
        @connected = false
        super
      end

      def read_interface
        raise 'test-error' if $read_interface_raise

        sleep 0.1
        @data
      end
    end

    before(:each) do
      mock_redis()
      setup_system()

      allow(System).to receive(:setup_targets).and_return(nil)
      interface = double("Interface").as_null_object
      allow(interface).to receive(:connected?).and_return(true)
      allow(System).to receive(:targets).and_return({ "INST" => interface })
      model = RouterModel.new(name: "TEST_INT", scope: "DEFAULT", target_names: ["INST"], cmd_target_names: ["INST"], tlm_target_names: ["INST"], config_params: ["TestRouter"])
      model.create
      model = MicroserviceModel.new(folder_name: "TEST", name: "DEFAULT__ROUTER__TEST_INT", scope: "DEFAULT", target_names: ["INST"])
      model.create

      @api = ApiTest.new

      $connect_raise = false
      $read_allowed_raise = false
      $read_interface_raise = false
      $disconnect_delay = 0
      $disconnect_count = 0
    end

    describe "initialize" do
      it "creates an interface, updates status, and starts cmd thread" do
        init_threads = Thread.list.count
        uservice = RouterMicroservice.new("DEFAULT__ROUTER__TEST_INT")
        config = uservice.instance_variable_get(:@config)
        expect(config['name']).to eql "DEFAULT__ROUTER__TEST_INT"
        interface = uservice.instance_variable_get(:@interface)
        expect(interface.name).to eql "TEST_INT"
        expect(interface.state).to eql "ATTEMPTING"
        expect(interface.target_names).to eql ["INST"]
        expect(interface.cmd_target_names).to eql ["INST"]
        expect(interface.tlm_target_names).to eql ["INST"]
        all = RouterStatusModel.all(scope: "DEFAULT")
        expect(all["TEST_INT"]["name"]).to eql "TEST_INT"
        expect(all["TEST_INT"]["state"]).to eql "ATTEMPTING"

        uservice.shutdown
        sleep 2 # Allow threads to exit
        expect(Thread.list.count).to eql init_threads
      end
    end

    # describe "run" do
    #   xit "connects and disconnects" do
    #     capture_io do |stdout|
    #       uservice = RouterMicroservice.new("DEFAULT__ROUTER__TEST_INT")
    #       all = RouterStatusModel.all(scope: "DEFAULT")
    #       expect(all["TEST_INT"]["state"]).to eql "ATTEMPTING"
    #       interface = uservice.instance_variable_get(:@interface)
    #       interface.reconnect_delay = 0.1 # Override the reconnect delay to be quick

    #       Thread.new { uservice.run }
    #       sleep 0.1
    #       expect(stdout.string).to include("Connecting ...")
    #       expect(stdout.string).to include("Connection Success")
    #       all = RouterStatusModel.all(scope: "DEFAULT")
    #       expect(all["TEST_INT"]["state"]).to eql "CONNECTED"

    #       @api.disconnect_router("TEST_INT")
    #       sleep 0.3 # Allow disconnect
    #       all = RouterStatusModel.all(scope: "DEFAULT")
    #       expect(all["TEST_INT"]["state"]).to eql "DISCONNECTED"
    #       expect(stdout.string).to include("Disconnect requested")
    #       expect(stdout.string).to include("Clean disconnect")
    #       expect(stdout.string).to include("Connection Lost")

    #       uservice.shutdown
    #     end
    #     sleep 2 # Allow threads to exit
    #   end
    # end

    it "acks malformed connect params with an error and keeps the handler running" do
      rm = RouterMicroservice.new("DEFAULT__ROUTER__TEST_INT")
      router = rm.instance_variable_get(:@interface)
      tlm = double("tlm").as_null_object
      allow(tlm).to receive(:attempting).and_return(router)
      handler = RouterTlmHandlerThread.new(router, tlm, scope: "DEFAULT")
      results = []
      allow(RouterTopic).to receive(:receive_telemetry) do |*_args, **_kwargs, &block|
        msg_id = "#{(Time.now.to_f * 1000).to_i}-0"
        results << block.call("{DEFAULT__CMD}ROUTER__TEST_INT", msg_id, { 'connect' => 'true', 'params' => '{not json' }, nil)
        results << block.call("{DEFAULT__CMD}ROUTER__TEST_INT", msg_id, { 'connect' => 'true', 'params' => '["host", 1]' }, nil)
        results << block.call("{DEFAULT__CMD}ROUTER__TEST_INT", msg_id, { 'connect' => 'true', 'params' => 'null' }, nil)
      end
      handler.run
      expect(results[0]).to be_a(String)
      expect(results[0]).not_to eql 'SUCCESS'
      expect(results[1]).to eql 'SUCCESS'
      expect(tlm).to have_received(:attempting).with("host", 1).once
      # JSON null connects with no params
      expect(results[2]).to eql 'SUCCESS'
      expect(tlm).to have_received(:attempting).with(no_args).once
      rm.shutdown
      sleep 0.1 # Allow threads to exit
    end

    it "acks a telemetry packet its definition rejects with an error and keeps forwarding" do
      rm = RouterMicroservice.new("DEFAULT__ROUTER__TEST_INT")
      router = rm.instance_variable_get(:@interface)
      allow(router).to receive(:connected?).and_return(true)
      router.tlm_target_enabled["INST"] = true
      bad_packet = double("bad_packet").as_null_object
      allow(bad_packet).to receive(:buffer=).and_raise(VariableBitSizeError, "bad length")
      good_packet = double("good_packet").as_null_object
      allow(System.telemetry).to receive(:packet).with("INST", "HEALTH_STATUS").and_return(bad_packet, good_packet)
      written = []
      allow(router).to receive(:write) { |packet| written << packet }
      handler = RouterTlmHandlerThread.new(router, double("tlm").as_null_object, db_shard: 1, scope: "DEFAULT")
      results = []
      allow(RouterTopic).to receive(:receive_telemetry) do |*_args, **kwargs, &block|
        # rm's own handler thread (db_shard 0) also reads the stubbed topic
        next unless kwargs[:db_shard] == 1

        msg_id = "#{(Time.now.to_f * 1000).to_i}-0"
        msg_hash = { 'target_name' => 'INST', 'packet_name' => 'HEALTH_STATUS', 'stored' => 'false', 'time' => '0', 'received_count' => '1', 'buffer' => "\x00" }
        2.times { results << block.call("DEFAULT__TELEMETRY__{INST}__HEALTH_STATUS", msg_id, msg_hash, nil) }
      end
      capture_io do |stdout|
        handler.run
        expect(stdout.string).to include("TEST_INT: VariableBitSizeError : bad length")
      end
      expect(results[0]).to eql "bad length"
      expect(results[1]).to eql 'SUCCESS'
      expect(written).to eql [good_packet]
      rm.shutdown
      sleep 0.1 # Allow threads to exit
    end

    it "clears only its own command topic on its db_shard when shut down" do
      rm = RouterMicroservice.new("DEFAULT__ROUTER__TEST_INT")
      router = rm.instance_variable_get(:@interface)
      handler = RouterTlmHandlerThread.new(router, double("tlm").as_null_object, db_shard: 2, scope: "DEFAULT")
      allow(RouterTopic).to receive(:receive_telemetry) do |*_args, **_kwargs, &block|
        block.call("{DEFAULT__CMD}ROUTER__TEST_INT", "#{(Time.now.to_f * 1000).to_i}-0", { 'shutdown' => 'true' }, nil)
      end
      # rm's own handler thread (db_shard 0) also reads the stubbed topic
      allow(RouterTopic).to receive(:clear_topics)
      handler.run
      # Its targets' TELEMETRY topics, which RouterTopic.topics also returns, are
      # still being read by other microservices so they must not be trimmed
      expect(RouterTopic).to have_received(:clear_topics).with(["{DEFAULT__CMD}ROUTER__TEST_INT"], db_shard: 2)
      rm.shutdown
      sleep 0.1 # Allow threads to exit
    end

    it "supports router_cmd" do
      init_threads = Thread.list.count
      uservice = RouterMicroservice.new("DEFAULT__ROUTER__TEST_INT")
      all = RouterStatusModel.all(scope: "DEFAULT")
      expect(all["TEST_INT"]["state"]).to eql "ATTEMPTING"
      interface = uservice.instance_variable_get(:@interface)
      expect(interface).to receive(:interface_cmd).with("DO_THE_THING", "PARAM1", 2)

      Thread.new { uservice.run }
      sleep 0.5 # Allow to start
      all = RouterStatusModel.all(scope: "DEFAULT")
      expect(all["TEST_INT"]["state"]).to eql "CONNECTED"

      @api.router_cmd("TEST_INT", "DO_THE_THING", "PARAM1", 2, scope: "DEFAULT")
      uservice.shutdown
      sleep 0.5
      expect(Thread.list.count).to eql init_threads
    end

    it "supports protocol_cmd" do
      init_threads = Thread.list.count
      uservice = RouterMicroservice.new("DEFAULT__ROUTER__TEST_INT")
      all = RouterStatusModel.all(scope: "DEFAULT")
      expect(all["TEST_INT"]["state"]).to eql "ATTEMPTING"
      interface = uservice.instance_variable_get(:@interface)
      expect(interface).to receive(:protocol_cmd).with("DO_THE_OTHER_THING", "PARAM1", 2, {:index => -1, :read_write => "READ_WRITE"})

      Thread.new { uservice.run }
      sleep 0.5 # Allow to start
      all = RouterStatusModel.all(scope: "DEFAULT")
      expect(all["TEST_INT"]["state"]).to eql "CONNECTED"

      @api.router_protocol_cmd("TEST_INT", "DO_THE_OTHER_THING", "PARAM1", 2, scope: "DEFAULT")
      uservice.shutdown
      sleep 0.5
      expect(Thread.list.count).to eql init_threads
    end

    it "has a working handle_packet" do
      init_threads = Thread.list.count
      uservice = RouterMicroservice.new("DEFAULT__ROUTER__TEST_INT")
      Thread.new { uservice.run }
      sleep 0.5
      packet = Packet.new(nil, nil, :BIG_ENDIAN)
      uservice.handle_packet(packet)
      uservice.shutdown
      sleep 0.5
      expect(Thread.list.count).to eql init_threads
    end
  end
end
