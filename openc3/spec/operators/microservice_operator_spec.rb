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
require 'openc3/operators/microservice_operator'
require 'openc3/models/scope_model'
require 'openc3/utilities/aws_bucket'

# Override at_exit to do nothing for testing
saved_verbose = $VERBOSE; $VERBOSE = nil
def at_exit(*args, &block)
end
$VERBOSE = saved_verbose

module OpenC3
  describe MicroserviceOperator do
    before(:each) do
      dbl = double("AwsS3Client").as_null_object
      allow(Aws::S3::Client).to receive(:new).and_return(dbl)
    end

    describe "initialize" do
      it "should call OperatorProcess.setup" do
        expect(OperatorProcess).to receive(:setup)
        MicroserviceOperator.new
      end

      it "should cycle every ENV['OPERATOR_CYCLE_TIME'] seconds" do
        ENV['OPERATOR_CYCLE_TIME'] = '60'
        op = MicroserviceOperator.new
        expect(op.cycle_time).to eq 60.0
      end
    end

    describe "convert_microservice_to_process_definition" do
      before(:each) do
        mock_redis()
        @operator = MicroserviceOperator.new
      end

      it "sets per-plugin venv env vars when plugin venv directory exists" do
        config = {
          "env" => {},
          "needs_dependencies" => true,
          "plugin" => "my-plugin__0"
        }
        sanitized_name = "DEFAULT__my-plugin__0"
        venv_dir = "/gems/plugin_venvs/#{sanitized_name}/.venv"
        allow(File).to receive(:directory?).with(venv_dir).and_return(true)
        allow(File).to receive(:exist?).and_call_original
        allow(File).to receive(:exist?).with(File.join(File.dirname(venv_dir), ".uv_managed")).and_return(true)

        _cmd, _work_dir, env, _scope, _container = @operator.convert_microservice_to_process_definition("DEFAULT__TYPE__NAME", config)

        expect(env['VIRTUAL_ENV']).to eq(venv_dir)
        expect(env['PATH']).to start_with("#{venv_dir}/bin:")
        expect(env['PYTHONUSERBASE']).to eq(venv_dir)
        expect(env['GEM_HOME']).to eq('/gems')
      end

      it "falls back to shared python_packages when no plugin venv exists" do
        config = {
          "env" => {},
          "needs_dependencies" => true,
          "plugin" => "my-plugin__0"
        }
        venv_dir = "/gems/plugin_venvs/DEFAULT__my-plugin__0/.venv"
        allow(File).to receive(:directory?).with(venv_dir).and_return(false)

        _cmd, _work_dir, env, _scope, _container = @operator.convert_microservice_to_process_definition("DEFAULT__TYPE__NAME", config)

        expect(env['VIRTUAL_ENV']).to be_nil
        expect(env['PYTHONUSERBASE']).to eq('/gems/python_packages')
        expect(env['GEM_HOME']).to eq('/gems')
      end

      it "falls back to shared python_packages when uvinstall left a partial venv" do
        config = {
          "env" => {},
          "needs_dependencies" => true,
          "plugin" => "my-plugin__0"
        }
        # uvinstall creates .venv before installing and writes .uv_managed only
        # on success, so this venv is from a failed install
        venv_dir = "/gems/plugin_venvs/DEFAULT__my-plugin__0/.venv"
        allow(File).to receive(:directory?).with(venv_dir).and_return(true)
        allow(File).to receive(:exist?).and_call_original
        allow(File).to receive(:exist?).with(File.join(File.dirname(venv_dir), ".uv_managed")).and_return(false)

        _cmd, _work_dir, env, _scope, _container = @operator.convert_microservice_to_process_definition("DEFAULT__TYPE__NAME", config)

        expect(env['VIRTUAL_ENV']).to be_nil
        expect(env['PYTHONUSERBASE']).to eq('/gems/python_packages')
        expect(env['PYTHONPATH']).to eq(ENV.fetch('PYTHONPATH', nil))
      end

      it "sets GEM_HOME, PYTHONUSERBASE, and PYTHONPATH to nil when needs_dependencies is false" do
        config = {
          "env" => {},
          "needs_dependencies" => false,
          "plugin" => "my-plugin__0"
        }

        _cmd, _work_dir, env, _scope, _container = @operator.convert_microservice_to_process_definition("DEFAULT__TYPE__NAME", config)

        expect(env['GEM_HOME']).to be_nil
        expect(env['PYTHONUSERBASE']).to be_nil
        expect(env['PYTHONPATH']).to be_nil
      end

      it "sanitizes plugin name for venv directory lookup" do
        config = {
          "env" => {},
          "needs_dependencies" => true,
          "plugin" => "my.plugin@1.0"
        }
        # tr('^a-zA-Z0-9_-', '_') converts dots and @ to underscores
        sanitized_name = "DEFAULT__my_plugin_1_0"
        venv_dir = "/gems/plugin_venvs/#{sanitized_name}/.venv"
        allow(File).to receive(:directory?).with(venv_dir).and_return(true)
        allow(File).to receive(:exist?).and_call_original
        allow(File).to receive(:exist?).with(File.join(File.dirname(venv_dir), ".uv_managed")).and_return(true)

        _cmd, _work_dir, env, _scope, _container = @operator.convert_microservice_to_process_definition("DEFAULT__TYPE__NAME", config)

        expect(env['VIRTUAL_ENV']).to eq(venv_dir)
        expect(env['PYTHONUSERBASE']).to eq(venv_dir)
      end

      it "falls back to shared when plugin name is nil" do
        config = {
          "env" => {},
          "needs_dependencies" => true,
          "plugin" => nil
        }

        _cmd, _work_dir, env, _scope, _container = @operator.convert_microservice_to_process_definition("DEFAULT__TYPE__NAME", config)

        expect(env['VIRTUAL_ENV']).to be_nil
        expect(env['PYTHONUSERBASE']).to eq('/gems/python_packages')
      end

      it "preserves PYTHONPATH from parent environment" do
        config = {
          "env" => {},
          "needs_dependencies" => true,
          "plugin" => "test-plugin"
        }
        allow(File).to receive(:directory?).and_return(false)
        allow(ENV).to receive(:fetch).and_call_original
        allow(ENV).to receive(:fetch).with('PYTHONPATH', nil).and_return('/some/python/path')

        _cmd, _work_dir, env, _scope, _container = @operator.convert_microservice_to_process_definition("DEFAULT__TYPE__NAME", config)

        expect(env['PYTHONPATH']).to eq('/some/python/path')
      end

      describe "FILE secrets" do
        before(:each) do
          allow(@operator.instance_variable_get(:@secrets)).to receive(:get).and_return('secret value')
        end

        def convert(path)
          config = { "env" => {}, "secrets" => [['FILE', 'KEY', path, nil]] }
          @operator.convert_microservice_to_process_definition("DEFAULT__TYPE__NAME", config)
        end

        it "writes the secret value to a path under the secret file dir" do
          path = "/tmp/openc3_operator_spec_#{Process.pid}/cert"
          begin
            convert(path)
            expect(File.read(path)).to eql 'secret value'
          ensure
            FileUtils.rm_rf(File.dirname(path))
          end
        end

        it "does not write a secret outside the secret file dir" do
          expect(Logger).to receive(:error).with(/invalid file path/)
          expect(File).to_not receive(:open)
          convert('/etc/openc3_operator_spec_should_not_exist')
        end

        it "does not follow a symlink pointing outside the secret file dir" do
          link = "/tmp/openc3_operator_spec_link_#{Process.pid}"
          target = "/tmp/openc3_operator_spec_target_#{Process.pid}"
          FileUtils.rm_f([link, target])
          File.symlink(target, link)
          begin
            expect(Logger).to receive(:error).with(/is a symlink which is not allowed/)
            convert(link)
            expect(File.exist?(target)).to be false
          ensure
            FileUtils.rm_f([link, target])
          end
        end

        it "does not write through a symlinked directory pointing outside the secret file dir" do
          dir = "/tmp/openc3_operator_spec_outside_#{Process.pid}"
          link = "/tmp/openc3_operator_spec_dirlink_#{Process.pid}"
          FileUtils.rm_rf(dir)
          FileUtils.rm_f(link)
          FileUtils.mkdir_p(dir)
          # A symlink whose target is outside the secret file dir. /tmp is used as
          # the target's parent so the spec doesn't need write access elsewhere,
          # with OPENC3_SECRET_FILE_DIR narrowed to make it 'outside'.
          saved = ENV['OPENC3_SECRET_FILE_DIR']
          ENV['OPENC3_SECRET_FILE_DIR'] = "/tmp/openc3_operator_spec_base_#{Process.pid}"
          FileUtils.mkdir_p(ENV['OPENC3_SECRET_FILE_DIR'])
          File.symlink(dir, "#{ENV['OPENC3_SECRET_FILE_DIR']}/sub")
          begin
            expect(Logger).to receive(:error).with(/contains a symlinked directory/)
            convert("#{ENV['OPENC3_SECRET_FILE_DIR']}/sub/cert")
            expect(File.exist?("#{dir}/cert")).to be false
          ensure
            FileUtils.rm_rf([dir, ENV['OPENC3_SECRET_FILE_DIR']])
            ENV['OPENC3_SECRET_FILE_DIR'] = saved
          end
        end

        it "does not create directories outside the secret file dir through a symlink" do
          dir = "/tmp/openc3_operator_spec_outside_#{Process.pid}"
          FileUtils.rm_rf(dir)
          FileUtils.mkdir_p(dir)
          saved = ENV['OPENC3_SECRET_FILE_DIR']
          ENV['OPENC3_SECRET_FILE_DIR'] = "/tmp/openc3_operator_spec_base_#{Process.pid}"
          FileUtils.mkdir_p(ENV['OPENC3_SECRET_FILE_DIR'])
          File.symlink(dir, "#{ENV['OPENC3_SECRET_FILE_DIR']}/sub")
          begin
            expect(Logger).to receive(:error).with(/contains a symlinked directory/)
            # The 'deep' directory does not exist yet so mkdir_p would create it
            # under the symlink target if the containment check ran afterwards
            convert("#{ENV['OPENC3_SECRET_FILE_DIR']}/sub/deep/cert")
            expect(File.exist?("#{dir}/deep")).to be false
          ensure
            FileUtils.rm_rf([dir, ENV['OPENC3_SECRET_FILE_DIR']])
            ENV['OPENC3_SECRET_FILE_DIR'] = saved
          end
        end
      end
    end

    describe "start_new" do
      before(:each) do
        @saved_max = ENV.fetch('OPENC3_OPERATOR_MAX_START_PER_CYCLE', nil)
      end

      after(:each) do
        if @saved_max.nil?
          ENV.delete('OPENC3_OPERATOR_MAX_START_PER_CYCLE')
        else
          ENV['OPENC3_OPERATOR_MAX_START_PER_CYCLE'] = @saved_max
        end
      end

      def build_processes(started)
        processes = {}
        5.times do |i|
          name = "DEFAULT__TYPE__NAME#{i}"
          process = double(name)
          allow(process).to receive(:start) { started << name }
          processes[name] = process
        end
        processes
      end

      it "starts at most OPENC3_OPERATOR_MAX_START_PER_CYCLE processes per cycle" do
        ENV['OPENC3_OPERATOR_MAX_START_PER_CYCLE'] = '2'
        op = MicroserviceOperator.new
        started = []
        op.instance_variable_set(:@new_processes, build_processes(started))

        # First cycle starts only the first 2; the rest stay queued for later cycles
        capture_io { op.start_new }
        expect(started).to eq(%w(DEFAULT__TYPE__NAME0 DEFAULT__TYPE__NAME1))
        expect(op.instance_variable_get(:@new_processes).keys).to eq(%w(DEFAULT__TYPE__NAME2 DEFAULT__TYPE__NAME3 DEFAULT__TYPE__NAME4))

        # Subsequent cycles drain the queue 2 at a time until empty
        capture_io { op.start_new }
        expect(started).to eq(%w(DEFAULT__TYPE__NAME0 DEFAULT__TYPE__NAME1 DEFAULT__TYPE__NAME2 DEFAULT__TYPE__NAME3))
        capture_io { op.start_new }
        expect(started.length).to eq(5)
        expect(op.instance_variable_get(:@new_processes)).to be_empty
      end

      it "starts every process in one cycle when the limit is 0 (unlimited)" do
        ENV['OPENC3_OPERATOR_MAX_START_PER_CYCLE'] = '0'
        op = MicroserviceOperator.new
        started = []
        op.instance_variable_set(:@new_processes, build_processes(started))

        capture_io { op.start_new }
        expect(started.length).to eq(5)
        expect(op.instance_variable_get(:@new_processes)).to be_empty
      end
    end

    describe "respawn_dead" do
      it "skips processes still queued by the per-cycle start limit" do
        op = MicroserviceOperator.new
        queued = double("queued_process")
        # A queued (not yet started) process must not be treated as dead and respawned
        expect(queued).to_not receive(:alive?)
        expect(queued).to_not receive(:start)
        op.instance_variable_set(:@processes, { "DEFAULT__TYPE__QUEUED" => queued })
        op.instance_variable_set(:@new_processes, { "DEFAULT__TYPE__QUEUED" => queued })
        capture_io { op.respawn_dead }
      end
    end

    describe "respawn_changed" do
      before(:each) do
        @saved_max = ENV.fetch('OPENC3_OPERATOR_MAX_START_PER_CYCLE', nil)
      end

      after(:each) do
        if @saved_max.nil?
          ENV.delete('OPENC3_OPERATOR_MAX_START_PER_CYCLE')
        else
          ENV['OPENC3_OPERATOR_MAX_START_PER_CYCLE'] = @saved_max
        end
      end

      def build_changed(started)
        processes = {}
        5.times do |i|
          name = "DEFAULT__TYPE__NAME#{i}"
          # as_null_object so the shutdown_processes calls (soft_stop, hard_stop,
          # output_increment, extract_output) are harmless no-ops
          process = double(name).as_null_object
          allow(process).to receive(:alive?).and_return(false)
          allow(process).to receive(:start) { started << name }
          processes[name] = process
        end
        processes
      end

      it "cycles at most OPENC3_OPERATOR_MAX_START_PER_CYCLE changed processes per cycle" do
        ENV['OPENC3_OPERATOR_MAX_START_PER_CYCLE'] = '2'
        op = MicroserviceOperator.new
        started = []
        op.instance_variable_set(:@changed_processes, build_changed(started))

        # First cycle restarts only the first 2; the rest keep running, queued for later
        capture_io { op.respawn_changed }
        expect(started).to eq(%w(DEFAULT__TYPE__NAME0 DEFAULT__TYPE__NAME1))
        expect(op.instance_variable_get(:@changed_processes).keys).to eq(%w(DEFAULT__TYPE__NAME2 DEFAULT__TYPE__NAME3 DEFAULT__TYPE__NAME4))

        # Subsequent cycles drain the queue 2 at a time until empty
        capture_io { op.respawn_changed }
        expect(started.length).to eq(4)
        capture_io { op.respawn_changed }
        expect(started.length).to eq(5)
        expect(op.instance_variable_get(:@changed_processes)).to be_empty
      end

      it "cycles all changed processes in one cycle when the limit is 0 (unlimited)" do
        ENV['OPENC3_OPERATOR_MAX_START_PER_CYCLE'] = '0'
        op = MicroserviceOperator.new
        started = []
        op.instance_variable_set(:@changed_processes, build_changed(started))

        capture_io { op.respawn_changed }
        expect(started.length).to eq(5)
        expect(op.instance_variable_get(:@changed_processes)).to be_empty
      end
    end

    describe "update" do
      # SPEC_DIR: C:/.../openc3/openc3/spec
      before(:all) do
        File.open(File.join(SPEC_DIR, 'while.rb'), 'w') do |file|
          file.puts "while true\n  sleep 1\nend"
        end
      end

      after(:all) do
        # SPEC_DIR: C:/.../openc3/openc3/spec
        FileUtils.rm_f File.join(SPEC_DIR, 'while.rb')
      end

      before(:each) do
        @redis = mock_redis()
        allow(Process).to receive(:kill) do |type, pid|
          # Override SIGINT to just kill the process
          Process.kill("KILL", pid) if type == "SIGINT"
        end
        ENV['OPERATOR_CYCLE_TIME'] = '0.1'
        # Capture and ignore the output from the Operator starting
        capture_io do |stdout|
          @thread = Thread.new { MicroserviceOperator.run }
          sleep 0.1 # Allow the operator to spin up
        end
      end

      after(:each) do
        MicroserviceOperator.instance.stop
        @thread.join
      end

      # DISABLED due to LanuchError due to linux vs windows
      #    ChildProcess::LaunchError:
      #    The directory name is invalid. (267)
      # xit "should query redis for new microservices and create processes" do
      #   capture_io do |stdout|
      #     expect(MicroserviceOperator.processes).to be_empty()
      #     config = { 'filename' => './while.rb', 'scope' => 'DEFAULT', 'cmd' => %w(ruby while.rb), 'work_dir' => SPEC_DIR, 'env' => [] }
      #     @redis.hset('openc3_microservices', 'DEFAULT__INTERFACE__START_INT', JSON.generate(config, allow_nan: true))
      #     sleep 1
      #     expect(MicroserviceOperator.processes.keys).to include('DEFAULT__INTERFACE__START_INT')
      #     expect(MicroserviceOperator.processes['DEFAULT__INTERFACE__START_INT']).to be_a OperatorProcess
      #     expect(stdout.string).to match(/Starting.*ruby.*while.rb/)
      #   end
      # end

      # DISABLED due to LanuchError due to linux vs windows
      #    ChildProcess::LaunchError:
      #    The directory name is invalid. (267)
      # xit "should restart changed microservices" do
      #   capture_io do |stdout|
      #     config = { 'filename' => './while.rb', 'scope' => 'DEFAULT', 'cmd' => %w(ruby while.rb), 'work_dir' => SPEC_DIR, 'env' => [] }
      #     @redis.hset('openc3_microservices', 'DEFAULT__INTERFACE__RESTART_INT', JSON.generate(config, allow_nan: true))
      #     sleep 1
      #     expect(MicroserviceOperator.processes.keys).to include('DEFAULT__INTERFACE__RESTART_INT')
      #     expect(MicroserviceOperator.processes['DEFAULT__INTERFACE__RESTART_INT']).to be_a OperatorProcess

      #     # Slightly change the configuration by adding something
      #     config = { 'filename' => './while.rb', 'scope' => 'DEFAULT', 'cmd' => %w(ruby while.rb), 'work_dir' => SPEC_DIR, 'env' => [], 'target_list' => 'TEST' }
      #     @redis.hset('openc3_microservices', 'DEFAULT__INTERFACE__RESTART_INT', JSON.generate(config, allow_nan: true))
      #     sleep 3 # Due to 2s wait in shutdown
      #     expect(MicroserviceOperator.processes.keys).to include('DEFAULT__INTERFACE__RESTART_INT')
      #     expect(MicroserviceOperator.processes['DEFAULT__INTERFACE__RESTART_INT']).to be_a OperatorProcess
      #     # We should see starting more than once
      #     expect(stdout.string.scan(/Starting.*ruby.*while.rb/).size).to be > 1
      #     # We should see Soft and Hard stopping
      #     expect(stdout.string.scan(/Soft shutting down.*ruby.*while.rb/).size).to eq 1
      #     expect(stdout.string.scan(/Hard shutting down.*ruby.*while.rb/).size).to eq 1
      #   end
      # end

      # DISABLED due to LanuchError due to linux vs windows
      #    ChildProcess::LaunchError:
      #    The directory name is invalid. (267)
      # xit "should remove deleted microservices" do
      #   capture_io do |stdout|
      #     config = { 'filename' => './while.rb', 'scope' => 'DEFAULT', 'cmd' => %w(ruby while.rb), 'work_dir' => SPEC_DIR, 'env' => [] }
      #     @redis.hset('openc3_microservices', 'DEFAULT__INTERFACE__DELETE_INT', JSON.generate(config, allow_nan: true))
      #     sleep 1
      #     expect(MicroserviceOperator.processes.keys).to include('DEFAULT__INTERFACE__DELETE_INT')
      #     expect(MicroserviceOperator.processes['DEFAULT__INTERFACE__DELETE_INT']).to be_a OperatorProcess

      #     @redis.hdel('openc3_microservices', 'DEFAULT__INTERFACE__DELETE_INT')
      #     sleep 1
      #     expect(MicroserviceOperator.processes).to be_empty()
      #     expect(stdout.string).to match(/shutting down.*ruby.*while.rb/)
      #   end
      # end
    end

    describe "shared resources" do
      before(:each) do
        mock_redis()
        allow(Logger).to receive(:info)
        allow(Logger).to receive(:warn)
        SharedResourceModel.clear_cache
        @operator = MicroserviceOperator.new
      end

      def create_member(scope, name: 'INT', shard: 0)
        model = MicroserviceModel.new(name: "#{scope}__INTERFACE__#{name}", cmd: %w(ruby interface_microservice.rb), shared_resource: 'CHAMBER', shard: shard, scope: scope)
        model.create
        model
      end

      def processes
        @operator.instance_variable_get(:@processes)
      end

      def removed_processes
        @operator.instance_variable_get(:@removed_processes)
      end

      # Simulate remove_old shutting down the removed processes
      def shutdown_removed
        @operator.instance_variable_set(:@removed_processes, {})
      end

      it "only spawns members in the active scope" do
        create_member('DEFAULT')
        create_member('OTHER')
        @operator.update
        expect(processes.keys).to eql ['DEFAULT__INTERFACE__INT']
      end

      it "doesn't spawn members of a missing shared resource" do
        Store.hset('openc3_microservices', 'DEFAULT__INTERFACE__INT', JSON.generate({ 'cmd' => %w(ruby x.rb), 'shared_resource' => 'MISSING' }))
        @operator.update
        expect(processes).to be_empty
      end

      it "doesn't spawn a STOPPED member in the active scope" do
        model = create_member('DEFAULT')
        model.enabled = false
        model.update
        @operator.update
        expect(processes).to be_empty
      end

      it "stops the old scope before starting the new scope" do
        create_member('DEFAULT')
        create_member('OTHER')
        @operator.update
        expect(processes.keys).to eql ['DEFAULT__INTERFACE__INT']

        SharedResourceModel.switch('CHAMBER', to_scope: 'OTHER')
        @operator.update
        # Old scope removed but new scope not started yet
        expect(processes).to be_empty
        expect(removed_processes.keys).to eql ['DEFAULT__INTERFACE__INT']
        expect(SharedResourceModel.get('CHAMBER')['state']).to eql 'RELEASING'

        # Not acknowledged until remove_old has shut the process down
        @operator.update
        expect(SharedResourceModel.get('CHAMBER')['state']).to eql 'RELEASING'
        expect(processes).to be_empty

        shutdown_removed()
        @operator.update
        record = SharedResourceModel.get('CHAMBER')
        expect(record['state']).to eql 'ACTIVE'
        expect(record['owner']).to eql 'OTHER'
        expect(processes.keys).to eql ['OTHER__INTERFACE__INT']
      end

      it "acknowledges members that were never running" do
        model = create_member('DEFAULT')
        model.enabled = false
        model.update
        create_member('OTHER')
        @operator.update
        SharedResourceModel.switch('CHAMBER', to_scope: 'OTHER')
        @operator.update
        expect(SharedResourceModel.get('CHAMBER')['owner']).to eql 'OTHER'
        expect(processes.keys).to eql ['OTHER__INTERFACE__INT']
      end

      it "only acknowledges members on its own shard" do
        create_member('DEFAULT', shard: 1)
        create_member('OTHER')
        SharedResourceModel.switch('CHAMBER', to_scope: 'OTHER')
        # Shard 0 operator doesn't run DEFAULT__INTERFACE__INT so can't confirm it stopped
        @operator.update
        @operator.update
        expect(SharedResourceModel.get('CHAMBER')['state']).to eql 'RELEASING'
        expect(processes).to be_empty

        shard1 = MicroserviceOperator.new
        shard1.instance_variable_set(:@shard, 1)
        shard1.update
        expect(SharedResourceModel.get('CHAMBER')['owner']).to eql 'OTHER'
        @operator.update
        expect(processes.keys).to eql ['OTHER__INTERFACE__INT']
      end

      it "waits for a member removed during the handoff" do
        default = create_member('DEFAULT')
        create_member('OTHER')
        @operator.update
        SharedResourceModel.switch('CHAMBER', to_scope: 'OTHER')
        default.destroy
        expect(SharedResourceModel.get('CHAMBER')['state']).to eql 'RELEASING'
        @operator.update
        expect(removed_processes.keys).to eql ['DEFAULT__INTERFACE__INT']
        expect(SharedResourceModel.get('CHAMBER')['state']).to eql 'RELEASING'
        shutdown_removed()
        @operator.update
        expect(SharedResourceModel.get('CHAMBER')['owner']).to eql 'OTHER'
        expect(processes.keys).to eql ['OTHER__INTERFACE__INT']
      end
    end

    describe "disabled scopes" do
      before(:each) do
        mock_redis()
        allow(Logger).to receive(:info)
        SharedResourceModel.clear_cache
        ScopeModel.new(name: 'DEFAULT').create
        ScopeModel.new(name: 'OTHER').create
        @operator = MicroserviceOperator.new
      end

      def create_microservice(name, scope, parent: nil, enabled: true, ignore_changes: nil)
        model = MicroserviceModel.new(name: "#{scope}__#{name}", cmd: %w(ruby x.rb), parent: parent, enabled: enabled, ignore_changes: ignore_changes, scope: scope)
        model.create
        model
      end

      def set_scope_enabled(scope, enabled)
        model = ScopeModel.get_model(name: scope)
        model.enabled = enabled
        model.update
      end

      def processes
        @operator.instance_variable_get(:@processes)
      end

      def removed_processes
        @operator.instance_variable_get(:@removed_processes)
      end

      it "doesn't spawn microservices in a disabled scope" do
        set_scope_enabled('OTHER', false)
        create_microservice('USER__MICRO', 'DEFAULT')
        create_microservice('USER__MICRO', 'OTHER')
        @operator.update
        expect(processes.keys).to eql ['DEFAULT__USER__MICRO']
      end

      it "stops microservices when the scope is disabled and restarts them when enabled" do
        create_microservice('USER__MICRO', 'OTHER')
        create_microservice('USER__STOPPED', 'OTHER', enabled: false)
        @operator.update
        expect(processes.keys).to eql ['OTHER__USER__MICRO']

        set_scope_enabled('OTHER', false)
        @operator.update
        expect(processes).to be_empty
        expect(removed_processes.keys).to eql ['OTHER__USER__MICRO']
        @operator.instance_variable_set(:@removed_processes, {})

        set_scope_enabled('OTHER', true)
        @operator.update
        # A microservice stopped by the user stays stopped
        expect(processes.keys).to eql ['OTHER__USER__MICRO']
        expect(@operator.instance_variable_get(:@new_processes).keys).to eql ['OTHER__USER__MICRO']
      end

      it "doesn't spawn a disabled parent when its child changes" do
        create_microservice('SCOPEMULTI__OTHER', 'OTHER')
        child = create_microservice('USER__CHILD', 'OTHER', parent: 'OTHER__SCOPEMULTI__OTHER')
        @operator.update
        expect(processes.keys).to eql ['OTHER__SCOPEMULTI__OTHER']

        set_scope_enabled('OTHER', false)
        @operator.update
        expect(processes).to be_empty
        # Never started (start_new didn't run) so must not be left queued to start
        expect(@operator.instance_variable_get(:@new_processes)).to be_empty
        @operator.instance_variable_set(:@removed_processes, {})

        # e.g. a plugin reinstalled in the disabled scope
        child.options = [['NEW', 'OPTION']]
        child.update
        create_microservice('USER__CHILD2', 'OTHER', parent: 'OTHER__SCOPEMULTI__OTHER')
        @operator.update
        expect(processes).to be_empty
        expect(@operator.instance_variable_get(:@changed_processes)).to be_empty
        expect(@operator.instance_variable_get(:@new_processes)).to be_empty
      end

      it "doesn't spawn a disabled microservice whose config changed" do
        model = create_microservice('USER__MICRO', 'OTHER', enabled: false)
        @operator.update
        expect(processes).to be_empty
        model.options = [['NEW', 'OPTION']]
        model.update
        @operator.update
        expect(processes).to be_empty
      end

      it "stops and restarts a microservice that ignores changes with its scope" do
        # e.g. a TSDB microservice after a dynamic packet added its topics
        model = create_microservice('TSDB__INST', 'OTHER', ignore_changes: true)
        @operator.update
        expect(processes.keys).to eql ['OTHER__TSDB__INST']
        @operator.instance_variable_set(:@new_processes, {})

        # Ordinary changes are still ignored
        model.options = [['NEW', 'OPTION']]
        model.update
        @operator.update
        expect(@operator.instance_variable_get(:@changed_processes)).to be_empty

        set_scope_enabled('OTHER', false)
        @operator.update
        expect(processes).to be_empty
        expect(removed_processes.keys).to eql ['OTHER__TSDB__INST']
        @operator.instance_variable_set(:@removed_processes, {})

        set_scope_enabled('OTHER', true)
        @operator.update
        expect(@operator.instance_variable_get(:@new_processes).keys).to eql ['OTHER__TSDB__INST']
      end

      it "keeps the last effective config when the disabled scope lookup fails" do
        set_scope_enabled('OTHER', false)
        create_microservice('USER__MICRO', 'OTHER')
        @operator.update
        expect(processes).to be_empty

        # Re-enabled while Redis is failing
        set_scope_enabled('OTHER', true)
        allow(ScopeModel).to receive(:disabled_scopes).and_raise(RuntimeError, "Redis down")
        expect { @operator.update }.to raise_error(RuntimeError, "Redis down")
        allow(ScopeModel).to receive(:disabled_scopes).and_call_original

        @operator.update
        expect(processes.keys).to eql ['OTHER__USER__MICRO']
        expect(@operator.instance_variable_get(:@new_processes).keys).to eql ['OTHER__USER__MICRO']
        expect(removed_processes).to be_empty
      end

      it "doesn't remove a microservice it never started" do
        set_scope_enabled('OTHER', false)
        create_microservice('USER__MICRO', 'OTHER')
        @operator.update
        # Lookup fails before the scope's microservices are marked disabled
        allow(ScopeModel).to receive(:disabled_scopes).and_raise(RuntimeError, "Redis down")
        expect { @operator.update }.to raise_error(RuntimeError, "Redis down")
        allow(ScopeModel).to receive(:disabled_scopes).and_call_original

        @operator.update
        expect(removed_processes).to be_empty
        expect { @operator.remove_old }.not_to raise_error
      end

      it "starts a re-enabled parent once when its child changes in the same cycle" do
        create_microservice('SCOPEMULTI__OTHER', 'OTHER')
        child = create_microservice('USER__CHILD', 'OTHER', parent: 'OTHER__SCOPEMULTI__OTHER')
        @operator.update
        set_scope_enabled('OTHER', false)
        @operator.update
        @operator.instance_variable_set(:@removed_processes, {})

        set_scope_enabled('OTHER', true)
        child.options = [['NEW', 'OPTION']]
        child.update
        @operator.update
        expect(@operator.instance_variable_get(:@new_processes).keys).to eql ['OTHER__SCOPEMULTI__OTHER']
        # Queued in both it would be started twice, orphaning the first process
        expect(@operator.instance_variable_get(:@changed_processes)).to be_empty
      end
    end

    describe "redis error resilience" do
      before(:each) do
        @redis = mock_redis()
        ENV['OPERATOR_CYCLE_TIME'] = '0.05'
      end

      after(:each) do
        MicroserviceOperator.instance&.stop
        # run() parks in a second loop waiting for @shutdown_complete, which is
        # only set by shutdown() via at_exit (stubbed to a no-op in this spec).
        # Force-kill the thread so teardown doesn't block on that park loop.
        @thread&.kill
        @thread&.join
      rescue Redis::BaseError
        # Before the fix the loop dies on the Redis error and join re-raises it
        # here; swallow so the example's own assertion is the reported failure.
      end

      # A transient network blip (the same kind that makes targets reconnect)
      # makes one hgetall raise. The operator must absorb it and keep cycling
      # instead of letting the exception unwind run() and exit the process,
      # which in the container manifests as a full operator restart.
      it "survives a transient Redis error during update and keeps cycling" do
        raised = false
        allow(@redis).to receive(:hgetall).and_wrap_original do |original, key, *args|
          if key.to_s.include?('openc3_microservices') && !raised
            raised = true
            raise Redis::CannotConnectError.new("Error connecting to Redis on localhost:6379")
          end
          original.call(key, *args)
        end

        capture_io do
          @thread = Thread.new { MicroserviceOperator.run }
          sleep 0.5 # Several cycles; the error fires on the first update
        end

        # The error must actually have been triggered...
        expect(raised).to be true
        # ...and the operator loop must have survived it and still be running.
        expect(@thread.alive?).to be true
      end
    end
  end
end
