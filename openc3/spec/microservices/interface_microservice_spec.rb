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
require 'openc3/microservices/interface_microservice'
require 'openc3/topics/telemetry_decom_topic'

module OpenC3
  describe InterfaceMicroservice do
    before(:each) do
      # This must be here in order to work when running more than this individual file
      saved_verbose = $VERBOSE
      $VERBOSE = nil
      class TestInterface < Interface
        def initialize(hostname = "default", port = 12345)
          @hostname = hostname
          @port = port
          @connected = false
          super()
        end

        def read_allowed?
          raise 'test-error' if $read_allowed_raise
          super
        end

        def connection_string
          "#{@hostname}:#{@port}"
        end

        def connect
          sleep 0.001
          super
          @data = "\x00"
          @connected = true
          raise 'test-error' if $connect_raise
        end

        def connected?
          @connected
        end

        def disconnect
          sleep 0.001
          $disconnect_count += 1
          @data = nil # Upon disconnect the read_interface should return nil
          sleep $disconnect_delay
          @connected = false
          super
        end

        def read_interface
          sleep 0.001
          raise 'test-error' if $read_interface_raise
          sleep 0.1
          @data
        end

        def write_interface(data, extra = nil)
          sleep 0.001
          @data = data
        end
      end
      $VERBOSE = saved_verbose

      mock_redis()
      setup_system()

      %w(INST).each do |target|
        model = TargetModel.new(folder_name: target, name: target, scope: "DEFAULT")
        model.create
        model.update_store(System.new([target], File.join(SPEC_DIR, 'install', 'config', 'targets')))
      end

      packet = System.telemetry.packet('INST', 'HEALTH_STATUS')
      packet.received_time = Time.now.sys
      packet.stored = false
      packet.check_limits
      TelemetryDecomTopic.write_packet(packet, scope: "DEFAULT")
      sleep(0.01) # Allow the write to happen

      allow(System).to receive(:setup_targets).and_return(nil)
      @interface = double("Interface").as_null_object
      allow(@interface).to receive(:connected?).and_return(true)
      allow(System).to receive(:targets).and_return({ "INST" => @interface })

      model = InterfaceModel.new(name: "INST_INT", scope: "DEFAULT", target_names: ["INST"], cmd_target_names: ["INST"], tlm_target_names: ["INST"], config_params: ["TestInterface"], options: [["OPTIMIZE_THROUGHPUT", "0.1"]])
      model.create
      model = MicroserviceModel.new(folder_name: "INST", name: "DEFAULT__INTERFACE__INST_INT", scope: "DEFAULT", target_names: ["INST"])
      model.create

      # Initialize the CVT so the setting of the packet_count can work
      System.telemetry.packets("INST").each do |_packet_name, packet|
        json_hash = CvtModel.build_json_from_packet(packet)
        CvtModel.set(json_hash, target_name: packet.target_name, packet_name: packet.packet_name, scope: "DEFAULT")
      end

      class ApiTest
        include Extract
        include Api
        include Authorization
      end
      @api = ApiTest.new

      $connect_raise = false
      $read_allowed_raise = false
      $read_interface_raise = false
      $disconnect_delay = 0
      $disconnect_count = 0
      sleep 0.01
    end

    after(:each) do
      sleep 0.1
      kill_leftover_threads()
    end

    describe "initialize" do
      it "creates an interface, updates status, and starts cmd thread" do
        init_threads = Thread.list.count
        im = InterfaceMicroservice.new("DEFAULT__INTERFACE__INST_INT")
        config = im.instance_variable_get(:@config)
        expect(config['name']).to eql "DEFAULT__INTERFACE__INST_INT"
        interface = im.instance_variable_get(:@interface)
        expect(interface.name).to eql "INST_INT"
        expect(interface.state).to eql "ATTEMPTING"
        expect(interface.target_names).to eql ["INST"]
        expect(interface.cmd_target_names).to eql ["INST"]
        expect(interface.tlm_target_names).to eql ["INST"]
        expect(im.instance_variable_get(:@queued)).to eql true
        expect(StoreQueued.instance.update_interval).to eql 0.1

        all = InterfaceStatusModel.all(scope: "DEFAULT")
        expect(all["INST_INT"]["name"]).to eql "INST_INT"
        expect(all["INST_INT"]["state"]).to eql "ATTEMPTING"
        # Each interface microservice starts 3 threads: microservice_status_thread in microservice.rb
        # and the InterfaceCmdHandlerThread in interface_microservice.rb
        # and a metrics thread
        expect(Thread.list.count - init_threads).to eql 3

        im.shutdown
        sleep 0.1 # Allow threads to exit
        expect(Thread.list.count).to eql init_threads
      end

      it "supports UPDATE_INTERVAL option to enable queued writes" do
        # First update the model to use UPDATE_INTERVAL instead of OPTIMIZE_THROUGHPUT
        InterfaceModel.new(name: "INST_INT", scope: "DEFAULT", target_names: ["INST"], cmd_target_names: ["INST"], tlm_target_names: ["INST"], config_params: ["TestInterface"], options: [["UPDATE_INTERVAL", "0.2"]]).update
        StoreQueued.instance.set_update_interval(0)
        EphemeralStoreQueued.instance.set_update_interval(0)

        im = InterfaceMicroservice.new("DEFAULT__INTERFACE__INST_INT")
        expect(im.instance_variable_get(:@queued)).to eql true
        expect(StoreQueued.instance.update_interval).to eql 0.2
        expect(EphemeralStoreQueued.instance.update_interval).to eql 0.2

        im.shutdown
        sleep 0.1 # Allow threads to exit
      end

      it "queues writes by default with the default update interval" do
        InterfaceModel.new(name: "INST_INT", scope: "DEFAULT", target_names: ["INST"], cmd_target_names: ["INST"], tlm_target_names: ["INST"], config_params: ["TestInterface"], options: []).update
        # Set a different interval to verify the default gets applied
        StoreQueued.instance.set_update_interval(1)
        EphemeralStoreQueued.instance.set_update_interval(1)

        im = InterfaceMicroservice.new("DEFAULT__INTERFACE__INST_INT")
        expect(im.instance_variable_get(:@queued)).to eql true
        expect(InterfaceMicroservice::DEFAULT_UPDATE_INTERVAL).to eql 0.1
        expect(StoreQueued.instance.update_interval).to eql 0.1
        expect(EphemeralStoreQueued.instance.update_interval).to eql 0.1

        im.shutdown
        sleep 0.1 # Allow threads to exit
      end

      it "applies UPDATE_INTERVAL to every db_shard" do
        InterfaceModel.new(name: "INST_INT", scope: "DEFAULT", target_names: ["INST"], cmd_target_names: ["INST"], tlm_target_names: ["INST"], config_params: ["TestInterface"], options: [["UPDATE_INTERVAL", "0.25"]]).update
        existing_store = StoreQueued.instance(db_shard: 2)
        existing_ephemeral = EphemeralStoreQueued.instance(db_shard: 2)

        im = InterfaceMicroservice.new("DEFAULT__INTERFACE__INST_INT")
        # Instances that already existed
        expect(existing_store.update_interval).to eql 0.25
        expect(existing_ephemeral.update_interval).to eql 0.25
        # Instances first used after startup, e.g. a target on another shard
        expect(StoreQueued.instance(db_shard: 1).update_interval).to eql 0.25
        expect(EphemeralStoreQueued.instance(db_shard: 1).update_interval).to eql 0.25

        im.shutdown
        sleep 0.1 # Allow threads to exit
      end

      it "disables queued writes when UPDATE_INTERVAL is 0" do
        InterfaceModel.new(name: "INST_INT", scope: "DEFAULT", target_names: ["INST"], cmd_target_names: ["INST"], tlm_target_names: ["INST"], config_params: ["TestInterface"], options: [["UPDATE_INTERVAL", "0"]]).update

        im = InterfaceMicroservice.new("DEFAULT__INTERFACE__INST_INT")
        expect(im.instance_variable_get(:@queued)).to eql false

        im.shutdown
        sleep 0.1 # Allow threads to exit
      end

      it "preserves existing packet counts" do
        # Initialize the telemetry topic with a non-zero RECEIVED_COUNT
        System.telemetry.packets("INST").each do |_packet_name, packet|
          packet.received_time = Time.now
          packet.received_count = 10
          TelemetryTopic.write_packet(packet, scope: 'DEFAULT')
        end
        im = InterfaceMicroservice.new("DEFAULT__INTERFACE__INST_INT")
        System.telemetry.packets("INST").each do |_packet_name, packet|
          expect(packet.read("RECEIVED_COUNT")).to eql 10
        end
        im.shutdown
        sleep 0.1 # Allow threads to exit
      end
    end

    describe "connect directive" do
      it "acks malformed params with an error and keeps the handler running" do
        im = InterfaceMicroservice.new("DEFAULT__INTERFACE__INST_INT")
        interface = im.instance_variable_get(:@interface)
        tlm = double("tlm").as_null_object
        allow(tlm).to receive(:attempting).and_return(interface)
        handler = InterfaceCmdHandlerThread.new(interface, tlm, scope: "DEFAULT")
        results = []
        allow(InterfaceTopic).to receive(:receive_commands) do |*_args, **_kwargs, &block|
          msg_id = "#{(Time.now.to_f * 1000).to_i}-0"
          results << block.call("{DEFAULT__CMD}INTERFACE__INST_INT", msg_id, { 'connect' => 'true', 'params' => '{not json' }, nil)
          results << block.call("{DEFAULT__CMD}INTERFACE__INST_INT", msg_id, { 'connect' => 'true', 'params' => '["host", 1]' }, nil)
        end
        handler.run
        expect(results[0]).to be_a(String)
        expect(results[0]).not_to eql 'SUCCESS'
        expect(results[1]).to eql 'SUCCESS'
        expect(tlm).to have_received(:attempting).with("host", 1).once
        im.shutdown
        sleep 0.1 # Allow threads to exit
      end
    end

    describe "shutdown directive" do
      it "clears the interface's topics using its own db_shard for non-target topics" do
        im = InterfaceMicroservice.new("DEFAULT__INTERFACE__INST_INT")
        interface = im.instance_variable_get(:@interface)
        handler = InterfaceCmdHandlerThread.new(interface, double("tlm").as_null_object, db_shard: 2, scope: "DEFAULT")
        allow(InterfaceTopic).to receive(:receive_commands) do |*_args, **_kwargs, &block|
          block.call("{DEFAULT__CMD}INTERFACE__INST_INT", "#{(Time.now.to_f * 1000).to_i}-0", { 'shutdown' => 'true' }, nil)
        end
        # A spy since im's own handler thread also clears its topics when im shuts down
        allow(InterfaceTopic).to receive(:clear_topics)
        handler.run
        expect(InterfaceTopic).to have_received(:clear_topics).with(InterfaceTopic.topics(interface, scope: "DEFAULT"), non_target_db_shard: 2)
        im.shutdown
        sleep 0.1 # Allow threads to exit
      end
    end

    describe "interface_details directive" do
      # Drive the command handler block directly. receive_commands is stubbed so
      # the block runs once with a crafted message and its return value (which
      # becomes the ack payload) is captured.
      def handle_interface_details(interface)
        handler = InterfaceCmdHandlerThread.new(interface, double("tlm").as_null_object, scope: "DEFAULT")
        result = nil
        allow(InterfaceTopic).to receive(:receive_commands) do |*_args, **_kwargs, &block|
          result = block.call("{DEFAULT__CMD}INTERFACE__INST_INT",
                              "#{(Time.now.to_f * 1000).to_i}-0",
                              { 'interface_details' => 'true' }, nil)
        end
        handler.run
        result
      end

      it "returns the interface details as JSON" do
        im = InterfaceMicroservice.new("DEFAULT__INTERFACE__INST_INT")
        interface = im.instance_variable_get(:@interface)
        expect(JSON.parse(handle_interface_details(interface))['name']).to eql "INST_INT"
        im.shutdown
        sleep 0.1 # Allow threads to exit
      end

      it "returns the error message instead of raising if details raises" do
        # A custom interface with a broken details implementation must not take
        # down the microservice, so the error is returned as the ack instead.
        im = InterfaceMicroservice.new("DEFAULT__INTERFACE__INST_INT")
        interface = im.instance_variable_get(:@interface)
        allow(interface).to receive(:details).and_raise('boom')
        expect(handle_interface_details(interface)).to eql 'boom'
        im.shutdown
        sleep 0.1 # Allow threads to exit
      end
    end

    describe "command message handling" do
      # Drive the command handler block directly with one crafted message and
      # return the block's result, which becomes the ack (nil means no ack)
      def handle(msg_hash, topic: "{DEFAULT__CMD}TARGET__INST", critical_commanding: nil)
        handler = InterfaceCmdHandlerThread.new(@interface, double("tlm").as_null_object, scope: "DEFAULT")
        handler.instance_variable_set(:@critical_commanding, critical_commanding) if critical_commanding
        result = :not_run
        mutex = Mutex.new
        allow(InterfaceTopic).to receive(:receive_commands) do |*_args, **_kwargs, &block|
          # The microservice's own handler thread may also land here, so only run the message once
          mutex.synchronize do
            result = block.call(topic, "#{(Time.now.to_f * 1000).to_i}-0", msg_hash, nil) if result == :not_run
          end
        end
        handler.run
        result
      end

      before(:each) do
        @im = InterfaceMicroservice.new("DEFAULT__INTERFACE__INST_INT")
        @interface = @im.instance_variable_get(:@interface)
        allow(@interface).to receive(:connected?).and_return(true)
        allow(@interface).to receive(:write)
      end

      after(:each) do
        @im.shutdown
        sleep 0.1 # Allow threads to exit
      end

      it "acks malformed interface_cmd and protocol_cmd JSON with an error" do
        %w(interface_cmd protocol_cmd).each do |directive|
          result = handle({ directive => '{not json' }, topic: "{DEFAULT__CMD}INTERFACE__INST_INT")
          expect(result).to be_a(String)
          expect(result).to_not eql 'SUCCESS'
        end
      end

      it "acks malformed cmd_params JSON with an error" do
        result = handle({ 'target_name' => 'INST', 'cmd_name' => 'ABORT', 'cmd_params' => '{not json' })
        expect(result).to match(/Invalid cmd_params/)
      end

      it "does not ack a command for a disabled target" do
        @interface.cmd_target_enabled['INST'] = false
        expect(handle({ 'target_name' => 'INST', 'cmd_name' => 'ABORT', 'cmd_params' => '{}' })).to be_nil
      end

      it "acks a released critical command whose target is now disabled" do
        critical_model = double("CriticalCmdModel", approver: 'approver', claim_release: true,
          cmd_hash: { 'target_name' => 'INST', 'cmd_name' => 'ABORT', 'cmd_params' => '{}', 'cmd_string' => 'cmd("INST ABORT")' })
        stub_const("OpenC3::CriticalCmdModel", double(get_model: critical_model))
        @interface.cmd_target_enabled['INST'] = false
        result = handle({ 'release_critical' => 'abc-123' }, topic: "{DEFAULT__CMD}INTERFACE__INST_INT")
        expect(result).to eql "Target INST is disabled"
        expect(critical_model).to have_received(:claim_release)
      end

      it "claims a released critical command before sending it" do
        # CLEAR is hazardous, which a released critical command skips
        critical_model = double("CriticalCmdModel", approver: 'approver',
          cmd_hash: { 'target_name' => 'INST', 'cmd_name' => 'CLEAR', 'cmd_params' => '{}', 'cmd_string' => 'cmd("INST CLEAR")' })
        stub_const("OpenC3::CriticalCmdModel", double(get_model: critical_model))
        expect(critical_model).to receive(:claim_release).ordered.and_return(true)
        # Counted once on release. It wasn't counted while held for approval.
        expect(TargetModel).to receive(:increment_command_count).with('INST', 'CLEAR', 1, scope: 'DEFAULT').once.and_call_original
        expect(@interface).to receive(:write).ordered do |command|
          expect(command.packet_name).to eql 'CLEAR'
          expect(command.extra['approver']).to eql 'approver'
        end
        result = handle({ 'release_critical' => 'abc-123' }, topic: "{DEFAULT__CMD}INTERFACE__INST_INT")
        expect(result).to eql 'SUCCESS'
      end

      it "doesn't count a command held for critical approval" do
        critical_model = double("CriticalCmdModel", create: nil, name: 'abc-123')
        stub_const("OpenC3::CriticalCmdModel", double(new: critical_model))
        expect(TargetModel).to_not receive(:increment_command_count)
        expect(@interface).to_not receive(:write)
        msg_hash = { 'target_name' => 'INST', 'cmd_name' => 'CLEAR', 'cmd_params' => '{}', 'cmd_string' => 'cmd("INST CLEAR")', 'hazardous_check' => 'false' }
        result = handle(msg_hash, critical_commanding: 'NORMAL')
        expect(result).to eql "CriticalCmdError\nabc-123"
      end

      # Command Sender treats any command as hazardous when range checks are
      # ignored or parameter conversions are disabled, so a manual command sent
      # that way must also get critical approval. ABORT isn't hazardous itself.
      { 'range_check' => 'false', 'raw' => 'true' }.each do |key, value|
        it "holds a manual command sent with #{key} #{value} for critical approval" do
          critical_model = double("CriticalCmdModel", create: nil, name: 'abc-123')
          model_class = double(new: critical_model)
          stub_const("OpenC3::CriticalCmdModel", model_class)
          expect(@interface).to_not receive(:write)
          msg_hash = { 'target_name' => 'INST', 'cmd_name' => 'ABORT', 'cmd_params' => '{}', 'cmd_string' => 'cmd("INST ABORT")',
                       'hazardous_check' => 'false', 'manual' => 'true', key => value }
          result = handle(msg_hash, critical_commanding: 'NORMAL')
          expect(result).to eql "CriticalCmdError\nabc-123"
          expect(model_class).to have_received(:new).with(hash_including(type: 'HAZARDOUS'))
        end

        it "doesn't hold a script command sent with #{key} #{value} for critical approval" do
          stub_const("OpenC3::CriticalCmdModel", double("CriticalCmdModel"))
          expect(@interface).to receive(:write)
          msg_hash = { 'target_name' => 'INST', 'cmd_name' => 'ABORT', 'cmd_params' => '{}', 'cmd_string' => 'cmd("INST ABORT")',
                       'hazardous_check' => 'true', 'manual' => 'false', key => value }
          expect(handle(msg_hash, critical_commanding: 'NORMAL')).to eql 'SUCCESS'
        end
      end

      it "doesn't count a command returned for hazardous confirmation" do
        expect(TargetModel).to_not receive(:increment_command_count)
        expect(@interface).to_not receive(:write)
        result = handle({ 'target_name' => 'INST', 'cmd_name' => 'CLEAR', 'cmd_params' => '{}', 'cmd_string' => 'cmd("INST CLEAR")', 'hazardous_check' => 'true' })
        expect(result).to start_with("HazardousError")
      end

      it "doesn't send a released critical command it can't claim" do
        # A duplicate release message is expected so it's only a warning
        critical_model = double("CriticalCmdModel", claim_release: false, released: true, status: 'APPROVED')
        stub_const("OpenC3::CriticalCmdModel", double(get_model: critical_model))
        expect(@interface).to_not receive(:write)
        expect(Logger).to receive(:warn).with("INST_INT: Critical command 'abc-123' not released: already released", scope: 'DEFAULT')
        result = handle({ 'release_critical' => 'abc-123' }, topic: "{DEFAULT__CMD}INTERFACE__INST_INT")
        expect(result).to eql "Critical command 'abc-123' not released: already released"

        # An approved command that won't be sent, e.g. its approval was undone, is an error
        critical_model = double("CriticalCmdModel", claim_release: false, released: false, status: 'WAITING')
        stub_const("OpenC3::CriticalCmdModel", double(get_model: critical_model))
        expect(Logger).to receive(:error).with("INST_INT: Critical command 'abc-123' not released: WAITING", scope: 'DEFAULT')
        result = handle({ 'release_critical' => 'abc-123' }, topic: "{DEFAULT__CMD}INTERFACE__INST_INT")
        expect(result).to eql "Critical command 'abc-123' not released: WAITING"
      end

      it "doesn't send a released critical command if the claim fails" do
        critical_model = double("CriticalCmdModel")
        allow(critical_model).to receive(:claim_release).and_raise("Timeout updating critical command 'abc-123'")
        stub_const("OpenC3::CriticalCmdModel", double(get_model: critical_model))
        expect(@interface).to_not receive(:write)
        expect(Logger).to receive(:error).with("INST_INT: Critical command 'abc-123' not released: Timeout updating critical command 'abc-123'", scope: 'DEFAULT')
        result = handle({ 'release_critical' => 'abc-123' }, topic: "{DEFAULT__CMD}INTERFACE__INST_INT")
        expect(result).to eql "Critical command 'abc-123' not released: Timeout updating critical command 'abc-123'"
      end

      describe "with an ontology command" do
        before(:each) do
          Tempfile.create('generated_ontologies.txt') do |file|
            file.write(<<~TEXT)
              COMMAND INST GEAR_STOP BIG_ENDIAN "Stop"
                ONTOLOGY GEAR 1.0 STOP
                MAP_CMD ABORT
              COMMAND INST GEAR_WIPE BIG_ENDIAN "Wipe"
                ONTOLOGY GEAR 1.0 WIPE
                MAP_CMD CLEAR
              COMMAND INST GEAR_RUN BIG_ENDIAN "Run"
                APPEND_PARAMETER TIME 32 FLOAT 0.0 100.0 50.0 "Percent of the longest time"
                APPEND_PARAMETER MODE 8 UINT 0 1 0 "Mode"
                  STATE SLOW 0
                  STATE FAST 1
                ONTOLOGY GEAR 1.0 RUN
                MAP_CMD COLLECT
                  MAP_PARAM MODE TYPE
                  MAP_PARAM TIME DURATION
                    POLY_WRITE_CONVERSION 0 0.1
            TEXT
            file.close
            System.commands.config.process_file(file.path, 'INST')
          end
          @written = []
          allow(@interface).to receive(:write) { |command| @written << command }
          @records = []
          allow(CommandTopic).to receive(:write_packet) { |command, **_kwargs| @records << ["COMMAND", command] }
          allow(CommandDecomTopic).to receive(:write_packet) { |command, **_kwargs| @records << ["DECOMCMD", command] }
        end

        def ontology_msg(cmd_name, params = {}, **options)
          { 'target_name' => 'INST', 'cmd_name' => cmd_name, 'cmd_params' => JSON.generate(params), 'cmd_string' => %Q(cmd("INST #{cmd_name}")),
            'username' => 'operator', 'hazardous_check' => 'true', 'log_message' => 'true' }.merge(options.transform_keys(&:to_s))
        end

        it "sends the native command and records both" do
          messages = []
          allow(Logger).to receive(:info) { |message, **_kwargs| messages << message }
          expect(TargetModel).to receive(:increment_command_count).with('INST', 'COLLECT', 1, scope: 'DEFAULT').and_return(4)
          expect(TargetModel).to receive(:increment_command_count).with('INST', 'GEAR_RUN', 1, scope: 'DEFAULT').and_return(7)
          expect(handle(ontology_msg('GEAR_RUN', { 'TIME' => 25 }, extra: JSON.generate({ 'note' => 1 })))).to eql 'SUCCESS'

          expect(@written.map(&:packet_name)).to eql ['COLLECT']
          expect(@written[0].read('DURATION')).to eql 2.5
          expect(@records.map { |topic, command| [topic, command.packet_name] }).to eql [%w(DECOMCMD COLLECT), %w(COMMAND COLLECT), %w(DECOMCMD GEAR_RUN)]
          native, ontology = @records.values_at(1, 2).map(&:last)
          native_string = %Q(cmd("INST COLLECT with TYPE 0, DURATION 2.5"))
          expect(messages).to include(%Q(cmd("INST GEAR_RUN") sent as #{native_string}))
          expect(native.extra).to include('cmd_string' => native_string, 'ontology_cmd' => 'GEAR_RUN', 'username' => 'operator', 'metadata' => { 'note' => 1 }, 'interface_name' => 'INST_INT')
          expect(ontology.extra).to include('cmd_string' => 'cmd("INST GEAR_RUN")', 'native_cmd' => 'COLLECT', 'username' => 'operator', 'metadata' => { 'note' => 1 }, 'interface_name' => 'INST_INT')
          expect(ontology.read('TIME')).to eql 25.0
          expect([native.received_count, ontology.received_count]).to eql [4, 7]
          expect(ontology.received_time).to eql native.received_time
        end

        it "asks for confirmation when only the native command is hazardous" do
          expect(System.commands.packet('INST', 'GEAR_RUN').hazardous).to be_falsey
          counted = []
          allow(TargetModel).to receive(:increment_command_count) { |_target_name, cmd_name, *_args, **_kwargs| counted << cmd_name; 1 }
          result = handle(ontology_msg('GEAR_WIPE'))
          native_string = 'cmd("INST CLEAR")'
          expect(result.split("\n")).to eql(
            ['HazardousError', "Clearing counters may lose valuable information. - Sent as #{native_string}", %Q(cmd("INST GEAR_WIPE") sent as #{native_string})]
          )
          expect(handle(ontology_msg('GEAR_RUN', { 'MODE' => 'FAST' }))).to start_with("HazardousError\nSent as cmd(\"INST COLLECT with TYPE 1")
          expect([@written, counted]).to eql [[], []]
          expect(handle(ontology_msg('GEAR_WIPE', hazardous_check: 'false'))).to eql 'SUCCESS'
          expect(counted).to eql %w(CLEAR GEAR_WIPE)
        end

        it "shows approvers both commands and sends the native one after approval" do
          cmd_hash = nil
          model = double("CriticalCmdModel", create: nil, name: 'abc-123', approver: 'approver', claim_release: true)
          model_class = double(get_model: model)
          allow(model_class).to receive(:new) { |**kwargs| cmd_hash = kwargs[:cmd_hash]; model }
          stub_const("OpenC3::CriticalCmdModel", model_class)
          display = 'cmd("INST GEAR_WIPE") sent as cmd("INST CLEAR")'
          result = handle(ontology_msg('GEAR_WIPE', hazardous_check: 'false'), critical_commanding: 'NORMAL')
          expect(result).to eql "CriticalCmdError\nabc-123\n#{display}"
          expect(cmd_hash).to include('cmd_name' => 'GEAR_WIPE', 'cmd_string' => display, 'ontology_cmd_string' => 'cmd("INST GEAR_WIPE")')
          expect(@written).to be_empty

          allow(model).to receive(:cmd_hash).and_return(cmd_hash)
          expect(handle({ 'release_critical' => 'abc-123' }, topic: "{DEFAULT__CMD}INTERFACE__INST_INT")).to eql 'SUCCESS'
          expect(@written.map(&:packet_name)).to eql ['CLEAR']
          expect(@written[0].extra).to include('approver' => 'approver', 'cmd_string' => 'cmd("INST CLEAR")')
          expect(@records[-1][1].extra).to include('approver' => 'approver', 'cmd_string' => 'cmd("INST GEAR_WIPE")')
        end

        it "holds commands for approval like the native command" do
          stub_const("OpenC3::CriticalCmdModel", double(new: double(create: nil, name: 'abc-123')))
          System.commands.packet('INST', 'ABORT').restricted = true
          expect(handle(ontology_msg('GEAR_STOP'), critical_commanding: 'NORMAL')).to start_with("CriticalCmdError\nabc-123\n")
          expect(@written).to be_empty
        end

        it "rejects a value which is out of range for either command" do
          expect(handle(ontology_msg('GEAR_RUN', { 'TIME' => 101 }))).to eql "Command parameter 'INST GEAR_RUN TIME' = 101 not in valid range of 0.0 to 100.0"
          System.commands.packet('INST', 'COLLECT').get_item('DURATION').range = 0.0..5.0
          expect(handle(ontology_msg('GEAR_RUN', { 'TIME' => 90 }))).to eql "Command parameter 'INST COLLECT DURATION' = 9.0 not in valid range of 0.0 to 5.0"
          expect(@written).to be_empty
          expect(handle(ontology_msg('GEAR_RUN', { 'TIME' => 90 }, range_check: 'false'))).to eql 'SUCCESS'
          expect(@written[0].read('DURATION')).to eql 9.0
        end

        it "runs the native command's validator" do
          validator = double("Validator", pre_check: [false, 'not ready'], post_check: [true, nil])
          System.commands.packet('INST', 'ABORT').validator = validator
          result = handle(ontology_msg('GEAR_STOP', validate: 'true'))
          expect(result).to eql 'pre_check returned false for cmd("INST GEAR_STOP") sent as cmd("INST ABORT") due to not ready'
          expect(@written).to be_empty
        end

        it "doesn't show a value the native command hides" do
          System.commands.packet('INST', 'COLLECT').get_item('DURATION').obfuscate = true
          System.commands.packet('INST', 'COLLECT').update_obfuscated_items_cache(System.commands.packet('INST', 'COLLECT').get_item('DURATION'))
          expect(handle(ontology_msg('GEAR_RUN', { 'TIME' => 25 }))).to eql 'SUCCESS'
          expect(@records[1][1].extra['cmd_string']).to eql 'cmd("INST COLLECT with TYPE 0, DURATION *****")'
        end

        it "records the ontology command on the target's db_shard" do
          allow(CommandDecomTopic).to receive(:write_packet).and_call_original
          set_target_db_shard('INST', 2)
          expect(handle(ontology_msg('GEAR_STOP'))).to eql 'SUCCESS'
          key = 'DEFAULT__DECOMCMD__{INST}__GEAR_STOP'
          expect(EphemeralStore.instance(db_shard: 2).xlen(key)).to eql 1
          expect(EphemeralStore.instance(db_shard: 0).exists?(key)).to be false
          expect(Store.instance(db_shard: 2).hget('DEFAULT__COMMANDCNTS__{INST}', 'GEAR_STOP').to_i).to eql 1
        end
      end

      it "logs only the message for command parameter errors" do
        messages = []
        allow(Logger).to receive(:error) { |message, **_kwargs| messages << message }
        [
          [{ 'cmd_name' => 'COLLECT', 'cmd_params' => JSON.generate({ 'DURATION' => 1 }) },
           "Required command parameter 'INST COLLECT TYPE' not given"],
          [{ 'cmd_name' => 'ARYCMD', 'cmd_params' => JSON.generate({ 'ARRAY' => 10 }) },
           "Command parameter 'INST ARYCMD ARRAY': values must be an Array type class is Integer"],
          [{ 'cmd_name' => 'COLLECT', 'cmd_params' => JSON.generate({ 'TYPE' => 'NORMAL', 'DURATION' => 100 }) },
           "Command parameter 'INST COLLECT DURATION' = 100 not in valid range of 0.0 to 10.0"],
        ].each do |msg_hash, error|
          messages.clear
          expect(handle(msg_hash.merge('target_name' => 'INST'))).to eql error
          expect(messages).to eql ["INST_INT: #{error}"]
        end
      end

      it "range checks a command that omits range_check" do
        result = handle({ 'target_name' => 'INST', 'cmd_name' => 'COLLECT', 'cmd_params' => JSON.generate({ 'TYPE' => 'NORMAL', 'DURATION' => 100 }) })
        expect(result).to match(/DURATION/)
      end

      it "hazardous checks a command that omits hazardous_check" do
        result = handle({ 'target_name' => 'INST', 'cmd_name' => 'CLEAR', 'cmd_params' => '{}', 'cmd_string' => 'cmd("INST CLEAR")' })
        expect(result).to start_with("HazardousError")
      end

      it "validates and logs a command that omits validate and log_message" do
        validator = double("validator")
        allow_any_instance_of(Packet).to receive(:validator).and_return(validator)
        expect(validator).to receive(:pre_check).and_return([true, nil])
        expect(validator).to receive(:post_check).and_return([true, nil])
        expect(Logger).to receive(:info).with('cmd("INST ABORT")', anything).at_least(:once)
        allow(Logger).to receive(:info)
        result = handle({ 'target_name' => 'INST', 'cmd_name' => 'ABORT', 'cmd_params' => '{}', 'cmd_string' => 'cmd("INST ABORT")' })
        expect(result).to eql 'SUCCESS'
      end

      it "does not log a command with log_message false" do
        expect(Logger).to_not receive(:info).with('cmd("INST ABORT")', anything)
        allow(Logger).to receive(:info)
        result = handle({ 'target_name' => 'INST', 'cmd_name' => 'ABORT', 'cmd_params' => '{}', 'cmd_string' => 'cmd("INST ABORT")', 'log_message' => 'false' })
        expect(result).to eql 'SUCCESS'
      end
    end

    describe "handle_packet" do
      it "does not write the status model after cancel_thread is set" do
        # A packet already buffered can be returned from read() after stop()
        # sets @cancel_thread and destroys the status model. handle_packet must
        # not re-create the status model in that window (orphaned model bug).
        im = InterfaceMicroservice.new("DEFAULT__INTERFACE__INST_INT")
        interface = im.instance_variable_get(:@interface)
        interface.connect
        packet = interface.read
        expect(packet).to_not be_nil

        # Simulate stop() having run: @cancel_thread set, status model destroyed
        im.instance_variable_set(:@cancel_thread, true)
        expect(InterfaceStatusModel).to_not receive(:set)
        im.send(:handle_packet, packet)

        im.shutdown
        sleep 0.1 # Allow threads to exit
      end

      context "identification" do
        def health_status_buffer
          packet = System.telemetry.packet('INST', 'HEALTH_STATUS').clone
          packet.id_items.each { |item| packet.write_item(item, item.id_value, :RAW) }
          packet.buffer
        end

        def handle(im, buffer, target_name: nil, packet_name: nil, stored: false)
          packet = Packet.new(target_name, packet_name)
          packet.buffer = buffer
          packet.stored = stored
          im.send(:handle_packet, packet)
        end

        before(:each) do
          @im = InterfaceMicroservice.new("DEFAULT__INTERFACE__INST_INT")
          @warnings = []
          allow(@im.instance_variable_get(:@logger)).to receive(:warn) { |msg| @warnings << msg }
          @written = []
          allow(TelemetryTopic).to receive(:write_packet) { |packet, **_| @written << packet }
        end

        after(:each) do
          @im.shutdown
          sleep 0.1 # Allow threads to exit
        end

        it "drops a packet pre-identified with a target not mapped to the interface and warns once" do
          expect(System.telemetry).to_not receive(:identify!)
          expect(System.telemetry).to_not receive(:identify_and_define_packet)
          2.times { handle(@im, health_status_buffer, target_name: 'SYSTEM', packet_name: 'LIMITS_CHANGE') }
          handle(@im, health_status_buffer, target_name: 'SYSTEM', packet_name: 'LIMITS_CHANGE', stored: true)
          expect(@warnings.grep(/unmapped target/)).to eql ["INST_INT: Dropping telemetry for unmapped target: SYSTEM LIMITS_CHANGE"]
          expect(@written).to be_empty
        end

        it "bounds the unmapped warnings it remembers by evicting the oldest" do
          stub_const("OpenC3::InterfaceMicroservice::UNMAPPED_TLM_WARNED_MAX", 2)
          %w(A B C A).each { |name| handle(@im, health_status_buffer, target_name: 'SYSTEM', packet_name: name) }
          # C evicted A so A warns again, and every new name warned
          expect(@warnings.grep(/unmapped target/).map { |w| w.split(' ').last }).to eql %w(A B C A)
          expect(@im.instance_variable_get(:@unmapped_tlm_warned).length).to eql 2
        end

        it "falls back to identifying a stored packet pre-identified with an unknown packet" do
          handle(@im, health_status_buffer, target_name: 'INST', packet_name: 'NOPE', stored: true)
          expect(@warnings).to include("INST_INT: Received unknown identified telemetry: INST NOPE")
          expect(@written.length).to eql 1
          expect(@written[0].target_name).to eql 'INST'
          expect(@written[0].packet_name).to eql 'HEALTH_STATUS'
          expect(@written[0].stored).to be true
        end

        it "drops a packet whose variable size is larger than the packet and keeps the previous values" do
          varpkt = Packet.new('INST', 'VARPKT')
          varpkt.append_item("LENGTH", 32, :UINT)
          item = varpkt.append_item("DATA", 0, :BLOCK)
          item.variable_bit_size = { 'length_item_name' => 'LENGTH', 'length_bits_per_count' => 8, 'length_value_bit_offset' => 0 }
          varpkt.set_item(item)
          varpkt.append_item("TRAILER", 32, :UINT)
          System.telemetry.config.telemetry['INST']['VARPKT'] = varpkt
          errors = []
          allow(@im.instance_variable_get(:@logger)).to receive(:error) { |msg| errors << msg }

          good_buffer = [2].pack("N") + "\x01\x02" + [0xDEADBEEF].pack("N")
          packet = Packet.new('INST', 'VARPKT')
          packet.buffer = good_buffer
          expect(@im.send(:process_packet, packet)).to be true
          expect(@written.length).to eql 1

          packet = Packet.new('INST', 'VARPKT')
          packet.buffer = [65536].pack("N") + "\x03\x04" + [0x11111111].pack("N")
          expect(@im.send(:process_packet, packet)).to be false
          expect(@written.length).to eql 1 # Not published
          expect(errors[0]).to match(/INST_INT: Dropping packet of 10 bytes starting with: 00010000030411111111 due to VariableBitSizeError : Variable bit size 524288/)
          expect(varpkt.buffer).to eql good_buffer
          expect(varpkt.read("TRAILER")).to eql 0xDEADBEEF
        end

        it "publishes an unidentified stored packet as UNKNOWN without updating the CVT" do
          expect(CvtModel).to_not receive(:set)
          expect(System.telemetry).to_not receive(:update!)
          handle(@im, "\xAB\xCD", stored: true)
          expect(@written.length).to eql 1
          expect(@written[0].target_name).to eql 'UNKNOWN'
          expect(@written[0].packet_name).to eql 'UNKNOWN'
          expect(@written[0].stored).to be true
          expect(@warnings).to include("INST_INT UNKNOWN packet length: 2 starting with: ABCD")
        end
      end
    end

    describe "run" do
      it "handles exceptions in connect" do
        $connect_raise = true
        im = InterfaceMicroservice.new("DEFAULT__INTERFACE__INST_INT")
        all = InterfaceStatusModel.all(scope: "DEFAULT")
        expect(all["INST_INT"]["state"]).to eql "ATTEMPTING"
        interface = im.instance_variable_get(:@interface)
        interface.reconnect_delay = 0.01 # Override the reconnect delay to be quick

        capture_io do |stdout|
          Thread.new { im.run }
          sleep 0.01
          expect(stdout.string).to include("Connect default:12345")
          expect(stdout.string).to_not include("Connection Success")
          expect(stdout.string).to include("Connection default:12345 failed due to RuntimeError : test-error")
          all = InterfaceStatusModel.all(scope: "DEFAULT")
          expect(all["INST_INT"]["state"]).to eql "ATTEMPTING"

          $connect_raise = false
          sleep 0.1 # Allow it to reconnect successfully
          all = InterfaceStatusModel.all(scope: "DEFAULT")
          expect(all["INST_INT"]["state"]).to eql "CONNECTED"
          im.shutdown
        end
      end

      it "handles exceptions while reading" do
        $read_interface_raise = true
        im = InterfaceMicroservice.new("DEFAULT__INTERFACE__INST_INT")
        all = InterfaceStatusModel.all(scope: "DEFAULT")
        expect(all["INST_INT"]["state"]).to eql("ATTEMPTING")
        interface = im.instance_variable_get(:@interface)
        interface.reconnect_delay = 0.01 # Override the reconnect delay to be quick
        capture_io do |stdout|
          Thread.new { im.run }
          sleep 0.01
          expect(stdout.string).to include("Connect default:12345")
          expect(stdout.string).to include("Connection Success")
          expect(stdout.string).to include("Connection Lost: RuntimeError : test-error")

          $read_interface_raise = false
          sleep 0.01 # Allow to reconnect
          all = InterfaceStatusModel.all(scope: "DEFAULT")
          expect(all["INST_INT"]["state"]).to eql "CONNECTED"
          im.shutdown
        end
      end

      # Fails the first two calls to receiver's method with a VariableBitSizeError,
      # then calls through. Returns a lambda giving the number of calls so far.
      def reject_first_two(receiver, method)
        calls = 0
        allow(receiver).to receive(method).and_wrap_original do |original, *args, **kwargs|
          calls += 1
          raise VariableBitSizeError, "bad length" if calls <= 2

          original.call(*args, **kwargs)
        end
        -> { calls }
      end

      # Runs microservice in a thread until count packets are published. Returns the thread
      # and a lambda giving the number of packets published so far.
      def run_until_written(microservice, count)
        written = 0
        allow(TelemetryTopic).to receive(:write_packet) { written += 1 }
        thread = Thread.new { microservice.run }
        end_time = Time.now + 5
        sleep 0.01 while written < count && Time.now < end_time
        [thread, -> { written }]
      end

      it "drops a packet that can't be processed without disconnecting" do
        im = InterfaceMicroservice.new("DEFAULT__INTERFACE__INST_INT")
        im.instance_variable_get(:@interface).reconnect_delay = 0.01
        calls = reject_first_two(System.telemetry, :identify!)

        capture_io do |stdout|
          # Packets after the bad ones are published
          thread, written = run_until_written(im, 2)
          expect(stdout.string).to include("INST_INT: Dropping packet of 1 bytes starting with: 00 due to VariableBitSizeError : bad length")
          # The backtrace is only logged for the first error of each class
          expect(stdout.string.scan("INST_INT: VariableBitSizeError : bad length").length).to eql 1
          expect(stdout.string).to_not include("Connection Lost")
          expect($disconnect_count).to eql 0
          expect(InterfaceStatusModel.all(scope: "DEFAULT")["INST_INT"]["state"]).to eql "CONNECTED"
          im.shutdown
          thread.join(5)
          expect(thread.alive?).to be false
          # Compare the counters once the reader has stopped
          expect(written.call).to be >= 2
          expect(written.call).to eql(calls.call - 2)
          expect(im.instance_variable_get(:@count)).to eql(calls.call - 2)
        end
      end

      it "drops a packet the interface rejects while reading without disconnecting" do
        im = InterfaceMicroservice.new("DEFAULT__INTERFACE__INST_INT")
        interface = im.instance_variable_get(:@interface)
        interface.reconnect_delay = 0.01
        # An MQTT topic or CmdResponseProtocol response sets the buffer while reading
        reject_first_two(interface, :read)

        capture_io do |stdout|
          thread, written = run_until_written(im, 1)
          expect(stdout.string).to include("INST_INT: Dropping packet due to VariableBitSizeError : bad length")
          expect(stdout.string.scan("INST_INT: VariableBitSizeError : bad length").length).to eql 1
          expect(stdout.string).to_not include("Connection Lost")
          expect($disconnect_count).to eql 0
          expect(written.call).to be >= 1
          im.shutdown
          thread.join(5)
        end
      end

      it "logs a packet error backtrace again after reconnecting" do
        im = InterfaceMicroservice.new("DEFAULT__INTERFACE__INST_INT")
        error = begin
          raise VariableBitSizeError, "bad length"
        rescue VariableBitSizeError => e
          e
        end
        capture_io do |stdout|
          2.times { im.handle_packet_error(nil, error) }
          expect(stdout.string.scan("INST_INT: VariableBitSizeError : bad length").length).to eql 1
          im.connect
          im.handle_packet_error(nil, error)
          expect(stdout.string.scan("INST_INT: VariableBitSizeError : bad length").length).to eql 2
          expect(stdout.string.scan("INST_INT: Dropping packet due to VariableBitSizeError : bad length").length).to eql 3
          im.shutdown
        end
      end

      describe "connection error logging" do
        def raised(error)
          raise error
        rescue Exception => e
          e
        end

        it "does not log a backtrace for expected connection failures" do
          im = InterfaceMicroservice.new("DEFAULT__INTERFACE__INST_INT")
          allow(im).to receive(:disconnect)
          errors = []
          allow(im.instance_variable_get(:@logger)).to receive(:error) { |msg, **| errors << msg }
          im.handle_connection_failed("default:12345", raised(Errno::ECONNREFUSED.new))
          expect(errors.length).to eql 1
          expect(errors[0]).to include("failed due to")
          im.shutdown
        end

        it "logs an unexpected connection failure backtrace only once per message" do
          im = InterfaceMicroservice.new("DEFAULT__INTERFACE__INST_INT")
          allow(im).to receive(:disconnect)
          errors = []
          allow(im.instance_variable_get(:@logger)).to receive(:error) { |msg, **| errors << msg }
          im.handle_connection_failed("default:12345", raised(ArgumentError.new("bad thing")))
          expect(errors.length).to eql 2
          expect(errors[1]).to include("interface_microservice_spec.rb")
          errors.clear
          im.handle_connection_failed("default:12345", raised(ArgumentError.new("bad thing")))
          expect(errors.length).to eql 1
          expect(errors[0]).to_not include("interface_microservice_spec.rb")
          im.shutdown
        end

        it "does not log a backtrace for expected lost connections" do
          im = InterfaceMicroservice.new("DEFAULT__INTERFACE__INST_INT")
          allow(im).to receive(:disconnect)
          errors = []
          allow(im.instance_variable_get(:@logger)).to receive(:error) { |msg, **| errors << msg }
          im.handle_connection_lost(raised(Errno::ECONNRESET.new))
          expect(errors).to be_empty
          im.shutdown
        end

        it "logs an unexpected lost connection backtrace only once per message" do
          im = InterfaceMicroservice.new("DEFAULT__INTERFACE__INST_INT")
          allow(im).to receive(:disconnect)
          errors = []
          allow(im.instance_variable_get(:@logger)).to receive(:error) { |msg, **| errors << msg }
          im.handle_connection_lost(raised(ArgumentError.new("bad thing")))
          expect(errors.length).to eql 1
          expect(errors[0]).to include("interface_microservice_spec.rb")
          errors.clear
          im.handle_connection_lost(raised(ArgumentError.new("bad thing")))
          expect(errors).to be_empty
          im.shutdown
        end

        it "logs a backtrace for each exception class with the same message" do
          im = InterfaceMicroservice.new("DEFAULT__INTERFACE__INST_INT")
          allow(im).to receive(:disconnect)
          errors = []
          allow(im.instance_variable_get(:@logger)).to receive(:error) { |msg, **| errors << msg }
          im.handle_connection_failed("default:12345", raised(ArgumentError.new("bad thing")))
          im.handle_connection_failed("default:12345", raised(TypeError.new("bad thing")))
          im.handle_connection_lost(raised(ArgumentError.new("bad thing")))
          im.handle_connection_lost(raised(TypeError.new("bad thing")))
          expect(errors.count { |msg| msg.include?("interface_microservice_spec.rb") }).to eql 4
          im.shutdown
        end

        it "logs backtraces again only after a user requested connect" do
          im = InterfaceMicroservice.new("DEFAULT__INTERFACE__INST_INT")
          allow(im).to receive(:disconnect)
          errors = []
          allow(im.instance_variable_get(:@logger)).to receive(:error) { |msg, **| errors << msg }
          log_both = lambda do
            errors.clear
            im.handle_connection_failed("default:12345", raised(ArgumentError.new("bad thing")))
            im.handle_connection_lost(raised(ArgumentError.new("lost thing")))
            errors.count { |msg| msg.include?("interface_microservice_spec.rb") }
          end
          expect(log_both.call).to eql 2
          expect(log_both.call).to eql 0 # Already seen

          # Connection Success does not clear them, otherwise an error on the first
          # read after every reconnect would log its backtrace every time
          im.connect
          expect(log_both.call).to eql 0

          im.instance_variable_get(:@interface).state = 'ATTEMPTING'
          im.attempting # A user requested connect clears them
          expect(log_both.call).to eql 2
          im.shutdown
        end
      end

      it "sends a command to the interface" do
        im = InterfaceMicroservice.new("DEFAULT__INTERFACE__INST_INT")
        all = InterfaceStatusModel.all(scope: "DEFAULT")
        expect(all["INST_INT"]["state"]).to eql("ATTEMPTING")

        # Capture the command in the main thread so the expectations reliably
        # fail the example rather than raising inside the interface thread
        # (RSpec's ExpectationNotMetError is not a StandardError and would be
        # swallowed when the interface thread dies).
        captured = nil
        allow(CommandDecomTopic).to receive(:write_packet) do |command, _scope|
          captured = command
        end
        Thread.new { im.run }
        sleep 0.01
        all = InterfaceStatusModel.all(scope: "DEFAULT")
        expect(all["INST_INT"]["state"]).to eql "CONNECTED"

        # queue_username is the original author (shown as "Queued By"), passed
        # by the queue microservice when a command is released from a queue
        @api.cmd("INST", "ABORT", queue_username: "DEFAULT__MULTI__INST",
          extra: {
            'flow_uuid' => '1234-5678', 'username' => 'untrusted',
            'queue_username' => 'untrusted', 'approver' => 'untrusted',
            'cmd_success' => false, 'cmd_reason' => 'untrusted'
          })
        sleep 0.01
        im.shutdown

        expect(captured).to_not be_nil
        expect(captured.target_name).to eql("INST")
        expect(captured.packet_name).to eql("ABORT")
        # Caller metadata is kept under its own key, so caller values can't
        # replace the COSMOS audit fields
        expect(captured.extra['metadata']).to eql({
          'flow_uuid' => '1234-5678', 'username' => 'untrusted',
          'queue_username' => 'untrusted', 'approver' => 'untrusted',
          'cmd_success' => false, 'cmd_reason' => 'untrusted'
        })
        expect(captured.extra['username']).to_not eql('untrusted')
        expect(captured.extra['queue_username']).to eql("DEFAULT__MULTI__INST")
        expect(captured.extra).not_to have_key('flow_uuid')
        expect(captured.extra).not_to have_key('approver')
        expect(captured.extra).not_to have_key('cmd_success')
        expect(captured.extra).not_to have_key('cmd_reason')
      end

      it "keeps caller metadata separate from accessor populated extra" do
        im = InterfaceMicroservice.new("DEFAULT__INTERFACE__INST_INT")

        # Accessors write into packet.extra while build_cmd sets the command
        # parameters. HttpAccessor puts HTTP_PATH / HTTP_METHOD / HTTP_HEADERS /
        # HTTP_QUERIES there and HttpClientInterface builds the outgoing request
        # from them, so caller metadata must not be able to set or change these.
        allow(System.commands).to receive(:build_cmd).and_wrap_original do |original, *args|
          command = original.call(*args)
          command.extra = { 'HTTP_PATH' => '/defined', 'HTTP_METHOD' => 'get' }
          command
        end

        captured = nil
        allow(CommandDecomTopic).to receive(:write_packet) do |command, _scope|
          captured = command
        end
        Thread.new { im.run }
        sleep 0.01

        caller_extra = {
          'HTTP_PATH' => '/supplied', 'HTTP_METHOD' => 'delete',
          'HTTP_HEADERS' => { 'authorization' => 'supplied' }, 'flow_uuid' => '1234-5678'
        }
        @api.cmd("INST", "ABORT", extra: caller_extra)
        sleep 0.01
        im.shutdown

        expect(captured).to_not be_nil
        expect(captured.extra['HTTP_PATH']).to eql('/defined')
        expect(captured.extra['HTTP_METHOD']).to eql('get')
        expect(captured.extra).not_to have_key('HTTP_HEADERS')
        expect(captured.extra).not_to have_key('flow_uuid')
        expect(captured.extra['metadata']).to eql(caller_extra)
      end

      it "acks SUCCESS for a write protocol STOP but rejects a DISCONNECT" do
        im = InterfaceMicroservice.new("DEFAULT__INTERFACE__INST_INT")
        interface = im.instance_variable_get(:@interface)
        published = []
        allow(CommandTopic).to receive(:write_packet) { |command, **| published << command.packet_name }
        allow(CommandDecomTopic).to receive(:write_packet)
        Thread.new { im.run }
        sleep 0.01

        protocol = Protocol.new
        interface.write_protocols << protocol
        # STOP means the protocol handled the command, so it is acked and published
        allow(protocol).to receive(:write_packet).and_return(:STOP)
        @api.cmd("INST", "ABORT")
        expect(published).to eql ["ABORT"]

        # DISCONNECT means nothing was written, so the command is rejected and not published
        allow(protocol).to receive(:write_packet).and_return(:DISCONNECT)
        expect { @api.cmd("INST", "ABORT") }.to raise_error(/write_packet requested disconnect/)
        expect(published).to eql ["ABORT"]
        im.shutdown
      end

      it "identifies a routed command against the routed target" do
        im = InterfaceMicroservice.new("DEFAULT__INTERFACE__INST_INT")
        captured = nil
        allow(CommandTopic).to receive(:write_packet) do |command, _scope|
          captured = command
        end
        Thread.new { im.run }
        sleep 0.01

        # A router that did not identify the buffer forwards it unidentified
        packet = Packet.new(nil, nil)
        packet.buffer = System.commands.build_cmd("INST", "ABORT").buffer
        RouterTopic.route_command(packet, ['INST'], scope: 'DEFAULT')
        sleep 0.05
        im.shutdown

        expect(captured).to_not be_nil
        expect([captured.target_name, captured.packet_name]).to eql(["INST", "ABORT"])
      end

      it "sends an unidentified routed command as UNKNOWN" do
        im = InterfaceMicroservice.new("DEFAULT__INTERFACE__INST_INT")
        captured = nil
        allow(CommandTopic).to receive(:write_packet) do |command, _scope|
          captured = command
        end
        # INST has a catch-all command, so force identification to fail
        allow(System.commands).to receive(:identify).and_return(nil)
        # Sent on behalf of the routed target, so UNKNOWN itself need not be enabled
        im.instance_variable_get(:@interface).cmd_target_enabled.delete('UNKNOWN')
        Thread.new { im.run }
        sleep 0.01

        # An unidentified buffer as a router would forward it
        packet = Packet.new(nil, nil)
        packet.buffer = "\xFF\xFF\xFF\xFF\xFF\xFF\xFF\xFF"
        RouterTopic.route_command(packet, ['INST'], scope: 'DEFAULT')
        sleep 0.05
        im.shutdown

        expect(captured).to_not be_nil
        expect([captured.target_name, captured.packet_name]).to eql(["UNKNOWN", "UNKNOWN"])
        expect(captured.packet_name).to eql("UNKNOWN")
        expect(captured.buffer(false)).to eql("\xFF\xFF\xFF\xFF\xFF\xFF\xFF\xFF")
      end

      it "drops an unidentified routed command for a disabled target" do
        im = InterfaceMicroservice.new("DEFAULT__INTERFACE__INST_INT")
        im.instance_variable_get(:@interface).cmd_target_enabled['INST'] = false
        expect(CommandTopic).to_not receive(:write_packet)
        allow(System.commands).to receive(:identify).and_return(nil)
        Thread.new { im.run }
        sleep 0.01

        packet = Packet.new(nil, nil)
        packet.buffer = "\xFF\xFF\xFF\xFF\xFF\xFF\xFF\xFF"
        RouterTopic.route_command(packet, ['INST'], scope: 'DEFAULT')
        sleep 0.05
        im.shutdown
      end

      it "handles obfuscated params" do
        im = InterfaceMicroservice.new("DEFAULT__INTERFACE__INST_INT")
        all = InterfaceStatusModel.all(scope: "DEFAULT")
        expect(all["INST_INT"]["state"]).to eql("ATTEMPTING")

        expect(CommandDecomTopic).to receive(:write_packet) do |command, scope|
          expect(command.target_name).to eql("INST")
          expect(command.packet_name).to eql("SET_PASSWORD")
          expect(command.extra['cmd_string']).to eql("cmd(\"INST SET_PASSWORD with USERNAME 'username', PASSWORD *****\")")
          expect(scope).to eql({:scope => "DEFAULT"})
        end
        Thread.new { im.run }
        sleep 0.01
        all = InterfaceStatusModel.all(scope: "DEFAULT")
        expect(all["INST_INT"]["state"]).to eql "CONNECTED"

        @api.cmd("INST SET_PASSWORD with USERNAME username, PASSWORD password")
        sleep 0.01
        im.shutdown
      end
    end

    describe "connect" do
      it "handles parameters" do
        im = InterfaceMicroservice.new("DEFAULT__INTERFACE__INST_INT")
        all = InterfaceStatusModel.all(scope: "DEFAULT")
        expect(all["INST_INT"]["state"]).to eql "ATTEMPTING"
        sleep 0.01
        interface = im.instance_variable_get(:@interface)
        interface.reconnect_delay = 0.01 # Override the reconnect delay to be quick
        expect(interface.instance_variable_get(:@hostname)).to eql 'default'
        expect(interface.instance_variable_get(:@port)).to eql 12345

        capture_io do |stdout|
          Thread.new { im.run }
          sleep 0.01
          expect(stdout.string).to include("Connect default:12345")
          expect(stdout.string).to include("Connection Success")
          all = InterfaceStatusModel.all(scope: "DEFAULT")
          expect(all["INST_INT"]["state"]).to eql "CONNECTED"
        end

        # Expect the interface double to have interface= called on it to set the new interface
        expect(@interface).to receive(:interface=)
        capture_io do |stdout|
          InterfaceTopic.connect_interface("INST_INT", 'test-host', 54321, scope: 'DEFAULT')
          sleep 0.2
          expect(stdout.string).to include("Connection Lost")
          expect(stdout.string).to include("Connect test-host:54321")
          expect(stdout.string).to include("Connection Success")
          all = InterfaceStatusModel.all(scope: "DEFAULT")
          expect(all["INST_INT"]["state"]).to eql "CONNECTED"
        end

        interface = im.instance_variable_get(:@interface)
        expect(interface.instance_variable_get(:@hostname)).to eql 'test-host'
        expect(interface.instance_variable_get(:@port)).to eql 54321
        im.shutdown
      end
    end

    describe "already connected" do
      it "ignores connect_interface on a CONNECTED interface" do
        im = InterfaceMicroservice.new("DEFAULT__INTERFACE__INST_INT")
        sleep 0.01
        interface = im.instance_variable_get(:@interface)
        interface.reconnect_delay = 0.01 # Override the reconnect delay to be quick

        capture_io do |stdout|
          Thread.new { im.run }
          sleep 0.01 # Allow to start
          all = InterfaceStatusModel.all(scope: "DEFAULT")
          expect(all["INST_INT"]["state"]).to eql "CONNECTED"

          @api.connect_interface("INST_INT")
          sleep 0.2 # Allow the connect request to be processed
          expect(stdout.string).to include("Connect ignored, already connected")
          # The existing connection is left alone
          expect(stdout.string).not_to include("Connection Lost")
          expect($disconnect_count).to eql 0
          all = InterfaceStatusModel.all(scope: "DEFAULT")
          expect(all["INST_INT"]["state"]).to eql "CONNECTED"

          im.shutdown
        end
      end

      it "connects if the state is CONNECTED but the interface is not" do
        im = InterfaceMicroservice.new("DEFAULT__INTERFACE__INST_INT")
        interface = im.instance_variable_get(:@interface)
        interface.state = 'CONNECTED'
        interface.instance_variable_set(:@connected, false)
        im.attempting()
        expect(interface.state).to eql 'ATTEMPTING'
        im.shutdown
      end

      it "cleanly disconnects an existing connection before connecting" do
        im = InterfaceMicroservice.new("DEFAULT__INTERFACE__INST_INT")
        interface = im.instance_variable_get(:@interface)
        interface.state = 'ATTEMPTING'
        interface.instance_variable_set(:@connected, true)
        im.connect()
        # The old connection was closed rather than being abandoned
        expect($disconnect_count).to eql 1
        expect(interface.state).to eql 'CONNECTED'
        im.shutdown
      end

      it "disconnects even if the interface reports it is not connected" do
        im = InterfaceMicroservice.new("DEFAULT__INTERFACE__INST_INT")
        interface = im.instance_variable_get(:@interface)
        interface.state = 'CONNECTED'
        interface.instance_variable_set(:@connected, false)
        im.disconnect(false)
        expect($disconnect_count).to eql 1
        expect(interface.state).to eql 'DISCONNECTED'
        im.shutdown
      end

      # The no-op check in attempting() must not block the reconnect path in
      # disconnect() or a failed cleanup leaves the interface stuck in CONNECTED
      it "still reconnects if the interface disconnect raises" do
        im = InterfaceMicroservice.new("DEFAULT__INTERFACE__INST_INT")
        interface = im.instance_variable_get(:@interface)
        interface.reconnect_delay = 0.01 # Override the reconnect delay to be quick
        interface.state = 'CONNECTED'
        interface.instance_variable_set(:@connected, true)
        allow(interface).to receive(:disconnect).and_raise('test-error')

        capture_io do |stdout|
          im.disconnect()
          expect(stdout.string).to include("Disconnect: INST_INT")
          expect(stdout.string).not_to include("Connect ignored, already connected")
        end
        expect(interface.state).to eql 'ATTEMPTING'

        allow(interface).to receive(:disconnect).and_call_original # Allow a clean shutdown
        im.shutdown
      end

      it "cleans up on shutdown even if the interface disconnect raises" do
        im = InterfaceMicroservice.new("DEFAULT__INTERFACE__INST_INT")
        interface = im.instance_variable_get(:@interface)
        stream_log_pair = double("StreamLogPair", shutdown: [], cleanup: nil)
        interface.stream_log_pair = stream_log_pair
        expect(InterfaceStatusModel.get_model(name: "INST_INT", scope: "DEFAULT")).not_to be_nil
        allow(interface).to receive(:disconnect).and_raise('test-error')

        capture_io do |stdout|
          im.shutdown
          expect(stdout.string).to include("Disconnect failed during stop")
        end
        expect(InterfaceStatusModel.get_model(name: "INST_INT", scope: "DEFAULT")).to be_nil
        expect(stream_log_pair).to have_received(:shutdown)
        interface.stream_log_pair = nil # Don't leak the double past this example
      end

      it "still reconnects if the interface disconnect leaves it connected" do
        im = InterfaceMicroservice.new("DEFAULT__INTERFACE__INST_INT")
        interface = im.instance_variable_get(:@interface)
        interface.reconnect_delay = 0.01 # Override the reconnect delay to be quick
        interface.state = 'CONNECTED'
        interface.instance_variable_set(:@connected, true)
        # Disconnect does nothing so connected? still reports true afterwards
        allow(interface).to receive(:disconnect)

        capture_io do |stdout|
          im.disconnect()
          expect(stdout.string).not_to include("Connect ignored, already connected")
        end
        expect(interface).to have_received(:disconnect)
        expect(interface.connected?).to be true
        expect(interface.state).to eql 'ATTEMPTING'

        allow(interface).to receive(:disconnect).and_call_original # Allow a clean shutdown
        im.shutdown
      end
    end

    it "handles exceptions in monitor thread" do
      $read_allowed_raise = true
      im = InterfaceMicroservice.new("DEFAULT__INTERFACE__INST_INT")
      all = InterfaceStatusModel.all(scope: "DEFAULT")
      expect(all["INST_INT"]["state"]).to eql "ATTEMPTING"
      interface = im.instance_variable_get(:@interface)
      interface.reconnect_delay = 0.01 # Override the reconnect delay to be quick

      # Mock this because it calls exit which breaks SimpleCov
      allow(OpenC3).to receive(:handle_fatal_exception) do |exception, _message|
        expect(exception.message).to eql "test-error"
      end

      capture_io do |stdout|
        Thread.new { im.run }

        sleep 0.1 # Allow to start and immediately crash
        expect(stdout.string).to include("RuntimeError")

        sleep 0.2 # Give it time but it shouldn't connect
        all = InterfaceStatusModel.all(scope: "DEFAULT")
        expect(all["INST_INT"]["state"]).to match(/DISCONNECTED|ATTEMPTING/)
        im.shutdown
      end
    end

    it "handles a clean disconnect" do
      im = InterfaceMicroservice.new("DEFAULT__INTERFACE__INST_INT")
      all = InterfaceStatusModel.all(scope: "DEFAULT")
      expect(all["INST_INT"]["state"]).to eql "ATTEMPTING"
      interface = im.instance_variable_get(:@interface)
      interface.reconnect_delay = 0.01 # Override the reconnect delay to be quick

      capture_io do |stdout|
        Thread.new { im.run }
        sleep 0.01 # Allow to start
        all = InterfaceStatusModel.all(scope: "DEFAULT")
        expect(all["INST_INT"]["state"]).to eql "CONNECTED"
        expect(stdout.string).to include("Connect default:12345")
        expect(stdout.string).to include("Connection Success")

        @api.disconnect_interface("INST_INT")
        sleep 0.1 # Allow disconnect
        all = InterfaceStatusModel.all(scope: "DEFAULT")
        expect(all["INST_INT"]["state"]).to eql "DISCONNECTED"
        expect(stdout.string).to include("Disconnect requested")
        expect(stdout.string).to include("Connection Lost")

        # Wait and verify still DISCONNECTED and not ATTEMPTING
        sleep 0.2
        all = InterfaceStatusModel.all(scope: "DEFAULT")
        expect(all["INST_INT"]["state"]).to eql "DISCONNECTED"
        expect($disconnect_count).to eql 1

        im.shutdown
      end
    end

    it "handles long disconnect delays" do
      im = InterfaceMicroservice.new("DEFAULT__INTERFACE__INST_INT")
      all = InterfaceStatusModel.all(scope: "DEFAULT")
      expect(all["INST_INT"]["state"]).to eql "ATTEMPTING"
      interface = im.instance_variable_get(:@interface)
      interface.reconnect_delay = 0.01 # Override the reconnect delay to be quick

      capture_io do |stdout|
        Thread.new { im.run }
        sleep 0.01 # Allow to start
        all = InterfaceStatusModel.all(scope: "DEFAULT")
        expect(all["INST_INT"]["state"]).to eql "CONNECTED"
        expect(stdout.string).to include("Connect default:12345")
        expect(stdout.string).to include("Connection Success")

        $disconnect_delay = 0.01
        @api.disconnect_interface("INST_INT")
        sleep 0.1 # Allow disconnect
        all = InterfaceStatusModel.all(scope: "DEFAULT")
        expect(all["INST_INT"]["state"]).to eql "DISCONNECTED"
        expect(stdout.string).to include("Disconnect requested")
        expect(stdout.string).to include("Connection Lost")

        # Wait and verify still DISCONNECTED and not ATTEMPTING
        sleep 0.2
        all = InterfaceStatusModel.all(scope: "DEFAULT")
        expect(all["INST_INT"]["state"]).to eql "DISCONNECTED"
        expect($disconnect_count).to eql 1

        im.shutdown
      end
    end

    it "handles a interface that doesn't allow reads" do
      im = InterfaceMicroservice.new("DEFAULT__INTERFACE__INST_INT")
      all = InterfaceStatusModel.all(scope: "DEFAULT")
      expect(all["INST_INT"]["state"]).to eql "ATTEMPTING"
      interface = im.instance_variable_get(:@interface)
      interface.instance_variable_set(:@read_allowed, false)

      capture_io do |stdout|
        # Shouldn't cause error because read_interface shouldn't be called
        $read_interface_raise = true
        Thread.new { im.run }
        sleep 0.01 # Allow to start
        all = InterfaceStatusModel.all(scope: "DEFAULT")
        expect(all["INST_INT"]["state"]).to eql "CONNECTED"
        expect(stdout.string).to include("Connect default:12345")
        expect(stdout.string).to include("Connection Success")
        expect(stdout.string).to include("Starting connection maintenance")

        @api.disconnect_interface("INST_INT")
        sleep 1.1 # Allow disconnect and wait for @interface_thread_sleeper.sleep(1)
        all = InterfaceStatusModel.all(scope: "DEFAULT")
        expect(all["INST_INT"]["state"]).to eql "DISCONNECTED"
        expect(stdout.string).to match(/Disconnect requested/m)
        expect(stdout.string).to match(/Connection Lost/m)

        # Wait and verify still DISCONNECTED and not ATTEMPTING
        sleep 0.2
        all = InterfaceStatusModel.all(scope: "DEFAULT")
        expect(all["INST_INT"]["state"]).to eql "DISCONNECTED"
        expect($disconnect_count).to eql 1

        im.shutdown
      end
    end

    it "supports inject_tlm" do
      im = InterfaceMicroservice.new("DEFAULT__INTERFACE__INST_INT")
      all = InterfaceStatusModel.all(scope: "DEFAULT")
      expect(all["INST_INT"]["state"]).to eql "ATTEMPTING"

      Thread.new { im.run }
      sleep 0.01 # Allow to start
      all = InterfaceStatusModel.all(scope: "DEFAULT")
      expect(all["INST_INT"]["state"]).to eql "CONNECTED"

      Topic.update_topic_offsets(["DEFAULT__TELEMETRY__{INST}__HEALTH_STATUS"])
      @api.inject_tlm("INST", "HEALTH_STATUS", { TEMP1: 10 }, type: :RAW)
      sleep 0.1
      packets = Topic.read_topics(["DEFAULT__TELEMETRY__{INST}__HEALTH_STATUS"])
      expect(packets.length).to eql 1
      msg_hash = packets["DEFAULT__TELEMETRY__{INST}__HEALTH_STATUS"][0][1]
      packet = System.telemetry.packet("INST", "HEALTH_STATUS")
      packet.stored = ConfigParser.handle_true_false(msg_hash["stored"])
      packet.received_time = Time.from_nsec_from_epoch(msg_hash["received_time"].to_i)
      packet.received_count = msg_hash["received_count"].to_i
      packet.buffer = msg_hash["buffer"]
      expect(packet.read("TEMP1", :RAW)).to eql 10
      im.shutdown
    end

    it "supports interface_cmd" do
      im = InterfaceMicroservice.new("DEFAULT__INTERFACE__INST_INT")
      all = InterfaceStatusModel.all(scope: "DEFAULT")
      expect(all["INST_INT"]["state"]).to eql "ATTEMPTING"
      interface = im.instance_variable_get(:@interface)
      expect(interface).to receive(:interface_cmd).with("DO_THE_THING", "PARAM1", 2)

      Thread.new { im.run }
      sleep 0.01 # Allow to start
      all = InterfaceStatusModel.all(scope: "DEFAULT")
      expect(all["INST_INT"]["state"]).to eql "CONNECTED"

      @api.interface_cmd("INST_INT", "DO_THE_THING", "PARAM1", 2, scope: "DEFAULT")
      im.shutdown
    end

    it "supports protocol_cmd" do
      im = InterfaceMicroservice.new("DEFAULT__INTERFACE__INST_INT")
      all = InterfaceStatusModel.all(scope: "DEFAULT")
      expect(all["INST_INT"]["state"]).to eql "ATTEMPTING"
      interface = im.instance_variable_get(:@interface)
      expect(interface).to receive(:protocol_cmd).with("DO_THE_OTHER_THING", "PARAM1", 2, {:index => -1, :read_write => "READ_WRITE"})

      Thread.new { im.run }
      sleep 0.01 # Allow to start
      all = InterfaceStatusModel.all(scope: "DEFAULT")
      expect(all["INST_INT"]["state"]).to eql "CONNECTED"

      @api.interface_protocol_cmd("INST_INT", "DO_THE_OTHER_THING", "PARAM1", 2, scope: "DEFAULT")
      im.shutdown
    end
  end
end
