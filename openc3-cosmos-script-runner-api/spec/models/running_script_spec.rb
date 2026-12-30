# encoding: ascii-8bit

# Copyright 2026 OpenC3, Inc.
# All Rights Reserved.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
# See LICENSE.md for more details.

require "rails_helper"
require "tempfile"
require "openc3/script_engines/script_engine"

RSpec.describe RunningScript, type: :model do
  let(:script_status) {
    OpenC3::ScriptStatusModel.new(
      name: "12345",
      state: "running",
      shard: 0,
      filename: "test_script.rb",
      current_filename: "test_script.rb",
      line_no: 0,
      start_line_no: 1,
      username: "test_user",
      user_full_name: "Test User",
      start_time: Time.now.utc.iso8601,
      disconnect: false,
      scope: "DEFAULT"
    )
  }

  before(:each) do
    mock_redis
    RunningScript.clear_breakpoints
    RunningScript.file_cache = {}
    RunningScript.instrumented_cache = {}

    # Allow puts to prevent output during tests
    allow($stdout).to receive(:puts)
    allow($stderr).to receive(:puts)
    allow_any_instance_of(IO).to receive(:puts)
    allow_any_instance_of(StringIO).to receive(:puts)
  end

  describe "running_script_anycable_publish" do
    let(:channel) { "running-script-channel:777" }
    let(:entries) { [] }

    before(:each) do
      RUNNING_SCRIPT_REPLAY_LINES.clear
      # EphemeralStoreQueued forwards write_topic through method_missing, which
      # a verified partial double rejects, so stand in a plain double
      store = double("EphemeralStoreQueued", expire: nil)
      allow(store).to receive(:write_topic) { |_topic, msg_hash, *_args| entries << msg_hash }
      allow(OpenC3::EphemeralStoreQueued).to receive(:instance).and_return(store)
    end

    def counts
      entries.map { |entry| [entry['lines_before'], entry['lines_after']] }
    end

    it "records the output line count before and after each replay entry" do
      running_script_anycable_publish(channel, { type: :output, line: "one\ntwo\n", color: 'BLACK' })
      running_script_anycable_publish(channel, { type: :line, filename: 'a.rb', line_no: 2, state: :running })
      running_script_anycable_publish(channel, { type: :output, line: "three", color: 'BLACK' })
      # A reader that sees lines_before above the last lines_after it read knows
      # exactly how many output lines were trimmed before it could read them
      expect(counts).to eq([[0, 2], [2, 2], [2, 3]])
      expect(JSON.parse(entries[0]['data'])['line']).to eq("one\ntwo\n")
    end

    it "counts lines the way Script Messages shows them, skipping blank lines" do
      running_script_anycable_publish(channel, { type: :output, line: "a\n\nb\n\n", color: 'BLACK' })
      running_script_anycable_publish(channel, { type: 'output', line: nil, color: 'BLACK' })
      running_script_anycable_publish(channel, { type: :output, line: { 'key' => 'value' }, color: 'BLACK' })
      expect(counts).to eq([[0, 2], [2, 2], [2, 3]])
    end

    it "keeps a separate count for each script's stream" do
      running_script_anycable_publish(channel, { type: :output, line: "one", color: 'BLACK' })
      running_script_anycable_publish("running-script-channel:778", { type: :output, line: "other", color: 'BLACK' })
      running_script_anycable_publish(channel, { type: :output, line: "two", color: 'BLACK' })
      expect(counts).to eq([[0, 1], [0, 1], [1, 2]])
    end
  end

  describe "self.spawn" do
    before do
      # Only mock the process spawning parts to avoid actual process creation
      process_double = double("process")
      allow(process_double).to receive(:io).and_return(double("io", inherit!: nil, stdin: double("stdin", puts: nil, close: nil)))
      allow(process_double).to receive(:cwd=)
      allow(process_double).to receive(:environment).and_return({})
      allow(process_double).to receive(:detach=)
      allow(process_double).to receive(:duplex=)
      allow(process_double).to receive(:start)
      allow(ChildProcess).to receive(:build).and_return(process_double)
    end

    it "spawns a ruby script process" do
      expect(ChildProcess).to receive(:build).with("ruby", anything, "1", "DEFAULT")

      result = RunningScript.spawn("DEFAULT", "script.rb")
      expect(result).to eq(1)
    end

    it "spawns a python script process" do
      expect(ChildProcess).to receive(:build).with("/openc3/python/.venv/bin/python", anything, "1", "DEFAULT")

      result = RunningScript.spawn("DEFAULT", "script.py")
      expect(result).to eq(1)
    end

    it "creates a script status model with appropriate parameters" do
      allow(OpenC3::ScriptStatusModel).to receive(:new).and_call_original

      expect(OpenC3::ScriptStatusModel).to receive(:new).with(
        hash_including(
          name: "1",
          state: "spawning",
          shard: 0,
          filename: "script.rb",
          current_filename: "script.rb",
          line_no: 0,
          start_line_no: 1,
          username: "Anonymous",
          user_full_name: "Anonymous",
          disconnect: false,
          scope: "DEFAULT"
        )
      )

      RunningScript.spawn("DEFAULT", "script.rb")
    end

    it "uses custom username and user_full_name when provided" do
      allow(OpenC3::ScriptStatusModel).to receive(:new).and_call_original

      expect(OpenC3::ScriptStatusModel).to receive(:new).with(
        hash_including(
          username: "testuser",
          user_full_name: "Test User"
        )
      )

      RunningScript.spawn("DEFAULT", "script.rb", nil, false, nil, "Test User", "testuser")
    end

    it "handles offline access token when username is provided" do
      # We need to mock the offline access model and auth parts
      model_double = double("model", offline_access_token: "valid_token", update: nil)
      auth_double = double("auth")
      allow(auth_double).to receive(:get_token_from_refresh_token).and_return(true)
      allow(OpenC3::OpenC3KeycloakAuthentication).to receive(:new).and_return(auth_double)
      allow(OpenC3::OfflineAccessModel).to receive(:get_model).with(name: "testuser", scope: "DEFAULT").and_return(model_double)

      process_env_double = {}
      process_double = double("process")
      allow(process_double).to receive(:io).and_return(double("io", inherit!: nil, stdin: double("stdin", puts: nil, close: nil)))
      allow(process_double).to receive(:cwd=)
      allow(process_double).to receive(:environment).and_return(process_env_double)
      allow(process_double).to receive(:detach=)
      allow(process_double).to receive(:duplex=)
      allow(process_double).to receive(:start)
      allow(ChildProcess).to receive(:build).and_return(process_double)

      RunningScript.spawn("DEFAULT", "script.rb", nil, false, nil, "Test User", "testuser")

      expect(process_env_double["OPENC3_API_TOKEN"]).to be_nil
    end

    it "raises an error and cleans up script status if offline token is invalid" do
      # Mock just the authentication parts
      model_double = double("model", offline_access_token: "invalid_token", update: nil)
      allow(model_double).to receive(:offline_access_token=)
      auth_double = double("auth")
      allow(auth_double).to receive(:get_token_from_refresh_token).and_return(false)
      allow(OpenC3::OpenC3KeycloakAuthentication).to receive(:new).and_return(auth_double)
      allow(OpenC3::OfflineAccessModel).to receive(:get_model).with(name: "testuser", scope: "DEFAULT").and_return(model_double)

      expect {
        RunningScript.spawn("DEFAULT", "script.rb", nil, false, nil, "Test User", "testuser")
      }.to raise_error("offline_access token invalid for script")

      # Verify the orphaned script status was cleaned up
      expect(OpenC3::ScriptStatusModel.count(scope: "DEFAULT", type: "running")).to eq(0)
    end

    it "raises an error and cleans up script status if no authentication is available" do
      # Ensure OPENC3_SERVICE_PASSWORD is not set so the fallback auth fails
      allow(ENV).to receive(:[]).and_call_original
      allow(ENV).to receive(:[]).with('OPENC3_SERVICE_PASSWORD').and_return(nil)

      expect {
        RunningScript.spawn("DEFAULT", "script.rb")
      }.to raise_error("No authentication available for script")

      # Verify the orphaned script status was cleaned up
      expect(OpenC3::ScriptStatusModel.count(scope: "DEFAULT", type: "running")).to eq(0)
    end

    [
      ["has never stored an offline access token", nil],
      ["has an offline access model without a token", :empty_model],
    ].each do |description, model_kind|
      it "explains how to get an offline access token if the user #{description}" do
        # Enterprise doesn't give script runner a service password, so the user's
        # offline access token is the only way a script can authenticate
        allow(ENV).to receive(:[]).and_call_original
        allow(ENV).to receive(:[]).with('OPENC3_SERVICE_PASSWORD').and_return(nil)
        model = model_kind == :empty_model ? double("model", offline_access_token: nil) : nil
        allow(OpenC3::OfflineAccessModel).to receive(:get_model).with(name: "testuser", scope: "DEFAULT").and_return(model)

        expect {
          RunningScript.spawn("DEFAULT", "script.rb", nil, false, nil, "Test User", "testuser")
        }.to raise_error(RuntimeError, /No offline access token for user 'testuser'.*'offline_access' realm role/)

        expect(OpenC3::ScriptStatusModel.count(scope: "DEFAULT", type: "running")).to eq(0)
      end
    end

    it "propagates the error cleanly if failure occurs before script status is created" do
      # Simulate mkdir_p failing before the ScriptStatusModel is created
      allow(FileUtils).to receive(:mkdir_p).and_raise(Errno::EACCES.new("Permission denied"))

      expect {
        RunningScript.spawn("DEFAULT", "script.rb")
      }.to raise_error(Errno::EACCES)

      # No script status should exist since it was never created
      expect(OpenC3::ScriptStatusModel.count(scope: "DEFAULT", type: "running")).to eq(0)
    end

    it "cleans up script status if process.start raises an error" do
      failing_process = double("process")
      allow(failing_process).to receive(:io).and_return(double("io", inherit!: nil, stdin: double("stdin", puts: nil, close: nil)))
      allow(failing_process).to receive(:cwd=)
      allow(failing_process).to receive(:environment).and_return({})
      allow(failing_process).to receive(:detach=)
      allow(failing_process).to receive(:duplex=)
      allow(failing_process).to receive(:start).and_raise(RuntimeError.new("Failed to start process"))
      allow(ChildProcess).to receive(:build).and_return(failing_process)

      expect {
        RunningScript.spawn("DEFAULT", "script.rb")
      }.to raise_error("Failed to start process")

      # Verify the orphaned script status was cleaned up
      expect(OpenC3::ScriptStatusModel.count(scope: "DEFAULT", type: "running")).to eq(0)
    end

    context "signing key and stdin secret delivery" do
      let(:env) { {} }
      let(:written) { [] }
      let(:closed) { [false] }
      let(:process_double) do
        stdin = double("stdin")
        allow(stdin).to receive(:puts) { |data| written << data }
        allow(stdin).to receive(:close) { closed[0] = true }
        pd = double("process")
        allow(pd).to receive(:io).and_return(double("io", inherit!: nil, stdin: stdin))
        allow(pd).to receive(:cwd=)
        allow(pd).to receive(:environment).and_return(env)
        allow(pd).to receive(:detach=)
        allow(pd).to receive(:duplex=)
        allow(pd).to receive(:start)
        pd
      end

      before { allow(ChildProcess).to receive(:build).and_return(process_double) }

      it "stores the signing key in the scope's hash and keeps it off the environment" do
        id = RunningScript.spawn("DEFAULT", "script.rb")
        key = OpenC3::Store.hget("script-signing-keys__DEFAULT", id.to_s)
        expect(key).to match(/\A\h{64}\z/)
        expect(env.values).not_to include(key)
        expect(JSON.parse(written.first)["signing_key"]).to eq(key)
      end

      it "stores the signing key only after the running status exists" do
        status_exists = nil
        # Store forwards hset via method_missing
        without_partial_double_verification do
          allow(OpenC3::Store).to receive(:hset).and_wrap_original do |original, hash_key, field, value|
            if hash_key == "script-signing-keys__DEFAULT"
              status_exists = !OpenC3::ScriptStatusModel.get(name: field, scope: "DEFAULT").nil?
            end
            original.call(hash_key, field, value)
          end
        end
        RunningScript.spawn("DEFAULT", "script.rb")
        expect(status_exists).to be true
      end

      it "removes signing keys of scripts that are no longer running" do
        first = RunningScript.spawn("DEFAULT", "script.rb")
        OpenC3::Store.hset("script-signing-keys__DEFAULT", "999", "d" * 64) # no status (ended)
        OpenC3::Store.hset("script-signing-keys__OTHER", "998", "e" * 64) # other scope untouched
        second = RunningScript.spawn("DEFAULT", "script.rb")
        keys = OpenC3::Store.hkeys("script-signing-keys__DEFAULT")
        expect(keys).to contain_exactly(first.to_s, second.to_s)
        expect(OpenC3::Store.hget("script-signing-keys__OTHER", "998")).to eq("e" * 64)

        status = OpenC3::ScriptStatusModel.get_model(name: first.to_s, scope: "DEFAULT")
        status.state = "completed"
        status.update
        third = RunningScript.spawn("DEFAULT", "script.rb")
        keys = OpenC3::Store.hkeys("script-signing-keys__DEFAULT")
        expect(keys).to contain_exactly(second.to_s, third.to_s)
      end

      it "still spawns if removing old signing keys fails" do
        without_partial_double_verification do
          allow(OpenC3::Store).to receive(:hkeys).and_raise(Redis::CannotConnectError)
        end
        expect(OpenC3::Logger).to receive(:error).with(/Failed to prune script signing keys/)
        id = RunningScript.spawn("DEFAULT", "script.rb")
        expect(OpenC3::Store.hget("script-signing-keys__DEFAULT", id.to_s)).to match(/\A\h{64}\z/)
      end

      it "enables duplex stdin and writes one JSON line then closes stdin (Core)" do
        allow(ENV).to receive(:[]).and_call_original
        allow(ENV).to receive(:[]).with('OPENC3_SERVICE_PASSWORD').and_return("svcpw")
        allow(ENV).to receive(:fetch).and_call_original
        allow(ENV).to receive(:fetch).with('OPENC3_SERVICE_PASSWORD').and_return("svcpw")
        allow(ENV).to receive(:fetch).with('OPENC3_API_USER', nil).and_return("svcuser")
        expect(process_double).to receive(:duplex=).with(true)
        RunningScript.spawn("DEFAULT", "script.rb")
        expect(env["OPENC3_API_TOKEN"]).to be_nil
        expect(env["OPENC3_API_PASSWORD"]).to be_nil
        expect(written.length).to eq(1)
        expect(closed[0]).to be true
        msg = JSON.parse(written.first)
        expect(msg["auth"]).to eq({ "user" => "svcuser", "password" => "svcpw" })
      end

      it "sends the offline token as auth (Enterprise)" do
        model_double = double("model", offline_access_token: "valid_token", update: nil)
        auth_double = double("auth", get_token_from_refresh_token: true)
        allow(OpenC3::OpenC3KeycloakAuthentication).to receive(:new).and_return(auth_double)
        allow(OpenC3::OfflineAccessModel).to receive(:get_model).with(name: "testuser", scope: "DEFAULT").and_return(model_double)
        RunningScript.spawn("DEFAULT", "script.rb", nil, false, nil, "Test User", "testuser")
        expect(env["OPENC3_API_TOKEN"]).to be_nil
        expect(JSON.parse(written.first)["auth"]).to eq({ "token" => "valid_token" })
      end

      it "scrubs inherited secrets from the child environment but keeps needed ones" do
        scrub = OpenC3::ScriptEnv::SPAWN_SCRUBBED_VARS
        sr_secrets = { 'OPENC3_SR_REDIS_USERNAME' => 'sr_user', 'OPENC3_SR_REDIS_PASSWORD' => 'sr_pw',
                       'OPENC3_SR_BUCKET_USERNAME' => 'sr_bucket', 'OPENC3_SR_BUCKET_PASSWORD' => 'sr_bucket_pw' }
        saved = (scrub + ['OPENC3_API_USER']).to_h { |k| [k, ENV[k]] }
        begin
          scrub.each { |k| ENV[k] = "secret-#{k}" }
          sr_secrets.each { |k, v| ENV[k] = v }
          ENV['OPENC3_API_USER'] = 'apiuser'
          RunningScript.spawn("DEFAULT", "script.rb")
          scrub.each do |k|
            expect(env).to have_key(k) # explicitly nil'd so the child does not inherit it
            expect(env[k]).to be_nil, "#{k} leaked"
          end
          expect(env['OPENC3_API_USER']).to eq('apiuser')
          # The Redis and bucket credentials go over stdin (not /proc/<pid>/environ)
          expected = { 'OPENC3_REDIS_USERNAME' => 'sr_user', 'OPENC3_REDIS_PASSWORD' => 'sr_pw',
                       'OPENC3_BUCKET_USERNAME' => 'sr_bucket', 'OPENC3_BUCKET_PASSWORD' => 'sr_bucket_pw' }
          expect(JSON.parse(written.first)["env"]).to eq(expected)
        ensure
          saved.each { |k, v| v.nil? ? ENV.delete(k) : ENV[k] = v }
        end
      end

      it "stops the child and deletes the key if the stdin write fails" do
        allow(process_double.io.stdin).to receive(:puts).and_raise(Errno::EPIPE)
        expect(process_double).to receive(:stop)
        expect { RunningScript.spawn("DEFAULT", "script.rb") }.to raise_error(Errno::EPIPE)
        expect(OpenC3::Store.hkeys("script-signing-keys__DEFAULT")).to be_empty
      end

      it "deletes the signing key when spawn fails after it is stored" do
        allow(process_double).to receive(:start).and_raise(RuntimeError.new("boom"))
        expect { RunningScript.spawn("DEFAULT", "script.rb") }.to raise_error("boom")
        expect(OpenC3::Store.hkeys("script-signing-keys__DEFAULT")).to be_empty
      end

      it "does not pass unused credentials to the script process" do
        RunningScript.spawn("DEFAULT", "script.rb")

        OpenC3::ScriptEnv::UNUSED_VARS.each do |key|
          expect(env).to have_key(key)
          expect(env[key]).to be_nil
        end
      end
    end

    context "per-plugin Python venv detection" do
      before do
        process_env = {}
        @process_double = double("process")
        allow(@process_double).to receive(:io).and_return(double("io", inherit!: nil, stdin: double("stdin", puts: nil, close: nil)))
        allow(@process_double).to receive(:cwd=)
        allow(@process_double).to receive(:environment).and_return(process_env)
        allow(@process_double).to receive(:detach=)
        allow(@process_double).to receive(:duplex=)
        allow(@process_double).to receive(:start)
        allow(ChildProcess).to receive(:build).and_return(@process_double)
      end

      it "sets per-plugin venv env vars when plugin venv directory exists" do
        target_info = {'plugin' => 'my-demo-plugin__0'}
        allow(OpenC3::TargetModel).to receive(:get).with(name: "INST", scope: "DEFAULT").and_return(target_info)

        sanitized_name = "DEFAULT__my-demo-plugin__0"
        venv_dir = "/gems/plugin_venvs/#{sanitized_name}/.venv"
        allow(File).to receive(:directory?).and_call_original
        allow(File).to receive(:directory?).with(venv_dir).and_return(true)
        allow(File).to receive(:exist?).and_call_original
        allow(File).to receive(:exist?).with(File.join(File.dirname(venv_dir), ".uv_managed")).and_return(true)

        RunningScript.spawn("DEFAULT", "INST/script.py")

        env = @process_double.environment
        expect(env['VIRTUAL_ENV']).to eq(venv_dir)
        expect(env['PATH']).to start_with("#{venv_dir}/bin:")
        expect(env['PYTHONUSERBASE']).to eq(venv_dir)
      end

      it "falls back to system venv when no plugin venv exists" do
        target_info = {'plugin' => 'my-plugin__0'}
        allow(OpenC3::TargetModel).to receive(:get).with(name: "INST", scope: "DEFAULT").and_return(target_info)

        venv_dir = "/gems/plugin_venvs/DEFAULT__my-plugin__0/.venv"
        allow(File).to receive(:directory?).and_call_original
        allow(File).to receive(:directory?).with(venv_dir).and_return(false)

        RunningScript.spawn("DEFAULT", "INST/script.py")

        env = @process_double.environment
        expect(env['VIRTUAL_ENV']).to eq('/openc3/python/.venv')
        expect(env['PYTHONUSERBASE']).to eq(ENV.fetch('PYTHONUSERBASE', OpenC3::PythonVenv::DEFAULT_PYTHONUSERBASE))
      end

      it "gracefully falls back to system venv when TargetModel.get raises an error" do
        allow(OpenC3::TargetModel).to receive(:get).and_raise(StandardError.new("Redis error"))

        RunningScript.spawn("DEFAULT", "INST/script.py")

        env = @process_double.environment
        expect(env['VIRTUAL_ENV']).to eq('/openc3/python/.venv')
        expect(env['PYTHONUSERBASE']).to eq(ENV.fetch('PYTHONUSERBASE', OpenC3::PythonVenv::DEFAULT_PYTHONUSERBASE))
      end

      it "preserves PYTHONPATH from parent environment" do
        allow(OpenC3::TargetModel).to receive(:get).and_return(nil)
        allow(ENV).to receive(:fetch).and_call_original
        allow(ENV).to receive(:fetch).with('PYTHONPATH', nil).and_return('/custom/python/path')

        RunningScript.spawn("DEFAULT", "INST/script.py")

        env = @process_double.environment
        expect(env['PYTHONPATH']).to eq('/custom/python/path')
      end

      it "uses python_venv directly for venv resolution on temp scripts" do
        plugin_name = "DEFAULT__my-demo-plugin__0"
        venv_dir = "/gems/plugin_venvs/#{plugin_name}/.venv"
        allow(File).to receive(:directory?).and_call_original
        allow(File).to receive(:directory?).with(venv_dir).and_return(true)
        allow(File).to receive(:exist?).and_call_original
        allow(File).to receive(:exist?).with(File.join(File.dirname(venv_dir), ".uv_managed")).and_return(true)

        RunningScript.spawn("DEFAULT", "__TEMP__/temp_script.py", nil, false, nil, nil, nil, nil, nil, plugin_name)

        env = @process_double.environment
        expect(env['VIRTUAL_ENV']).to eq(venv_dir)
        expect(env['PATH']).to start_with("#{venv_dir}/bin:")
        expect(env['PYTHONUSERBASE']).to eq(venv_dir)
      end

      it "ignores a temp script python_venv from another scope" do
        allow(OpenC3::TargetModel).to receive(:get).with(name: "__TEMP__", scope: "DEFAULT").and_return(nil)

        RunningScript.spawn("DEFAULT", "__TEMP__/temp_script.py", nil, false, nil, nil, nil, nil, nil, "OTHER__my-demo-plugin__0")

        env = @process_double.environment
        expect(env['VIRTUAL_ENV']).to eq('/openc3/python/.venv')
      end

      it "falls back to system venv for temp scripts without python_venv" do
        allow(OpenC3::TargetModel).to receive(:get).with(name: "__TEMP__", scope: "DEFAULT").and_return(nil)

        RunningScript.spawn("DEFAULT", "__TEMP__/temp_script.py")

        env = @process_double.environment
        expect(env['VIRTUAL_ENV']).to eq('/openc3/python/.venv')
        expect(env['PYTHONUSERBASE']).to eq(ENV.fetch('PYTHONUSERBASE', OpenC3::PythonVenv::DEFAULT_PYTHONUSERBASE))
      end
    end

    context "user environment variables" do
      before do
        # Fully stubbed process double that captures its environment
        @process_env = {}
        process_double = double("process")
        allow(process_double).to receive(:io).and_return(double("io", inherit!: nil, stdin: double("stdin", puts: nil, close: nil)))
        allow(process_double).to receive(:cwd=)
        allow(process_double).to receive(:environment).and_return(@process_env)
        allow(process_double).to receive(:detach=)
        allow(process_double).to receive(:duplex=)
        allow(process_double).to receive(:start)
        allow(ChildProcess).to receive(:build).and_return(process_double)
        allow(OpenC3::Logger).to receive(:warn)
      end

      def create_global(key, value)
        OpenC3::EnvironmentModel.new(name: "#{key}_#{value}", key: key, value: value, scope: "DEFAULT").create
      end

      it "applies global and script entries, with script entries winning" do
        create_global("MYVAR", "global")
        create_global("OTHER", "global")
        id = RunningScript.spawn("DEFAULT", "script.rb", nil, false, [{ "key" => "MYVAR", "value" => "script" }])

        expect(@process_env["MYVAR"]).to eql("script")
        expect(@process_env["OTHER"]).to eql("global")
        status = OpenC3::ScriptStatusModel.get(name: id.to_s, scope: "DEFAULT")
        expect(status["environment"]).to eql({ "MYVAR" => "script", "OTHER" => "global" })
      end

      it "says whether there's a user, whatever the entries say" do
        create_global("OPENC3_SCRIPT_INTERACTIVE", "true")
        RunningScript.spawn("DEFAULT", "script.rb", interactive: false)
        expect(@process_env["OPENC3_SCRIPT_INTERACTIVE"]).to eql("false")
        RunningScript.spawn("DEFAULT", "script.rb")
        expect(@process_env["OPENC3_SCRIPT_INTERACTIVE"]).to eql("true")
      end

      it "ignores reserved global entries stored before they were rejected" do
        create_global("OPENC3_API_HOSTNAME", "other.example.com")
        create_global("OPENC3_API_PORT", "1")
        create_global("OPENC3_KEYCLOAK_URL", "http://other.example.com")
        create_global("https_proxy", "http://other.example.com:8080")
        create_global("LD_PRELOAD", "/tmp/other.so")
        create_global("MYVAR", "foo")
        id = RunningScript.spawn("DEFAULT", "script.rb")

        %w[OPENC3_API_HOSTNAME OPENC3_API_PORT OPENC3_KEYCLOAK_URL https_proxy LD_PRELOAD].each do |key|
          expect(@process_env).not_to have_key(key)
        end
        expect(@process_env["MYVAR"]).to eql("foo")
        status = OpenC3::ScriptStatusModel.get(name: id.to_s, scope: "DEFAULT")
        expect(status["environment"]).to eql({ "MYVAR" => "foo" })
        expect(OpenC3::Logger).to have_received(:warn).with(/OPENC3_API_HOSTNAME/, scope: "DEFAULT")
      end

      it "ignores reserved script entries" do
        RunningScript.spawn("DEFAULT", "script.rb", nil, false, [
          { "key" => "OPENC3_API_SCHEMA", "value" => "https" },
          { "key" => "RUBYOPT", "value" => "-r/tmp/other" },
        ])
        expect(@process_env).not_to have_key("OPENC3_API_SCHEMA")
        # RUBYOPT is always cleared for the child, never set to the user's value
        expect(@process_env["RUBYOPT"]).to be_nil
      end
    end
  end

  describe "#run with suite_runner" do
    before do
      # Avoid hitting the bucket when RunningScript#initialize fetches the body
      allow(::Script).to receive(:body).and_return("puts 'test'")
    end

    it "uses the default method and options when the suite_runner omits them" do
      script_status.suite_runner = { "suite" => "MySuite", "group" => "MyGroup" }
      running_script = RunningScript.new(script_status)
      # run_text instruments and executes the generated call; mock it so we
      # can assert the dispatch string without actually running anything.
      expect(running_script).to receive(:run_text).with(
        "OpenC3::SuiteRunner.start(MySuite, MyGroup)", initial_filename: "SCRIPTRUNNER"
      )

      running_script.run

      # DEFAULT_OPTIONS (['continueAfterError']) were applied
      expect(OpenC3::SuiteRunner.settings["Continue After Error"]).to be true
    end

    it "uses the provided method and options when given" do
      script_status.suite_runner = {
        "suite" => "MySuite", "group" => "MyGroup", "method" => "teardown", "options" => ["manual"]
      }
      running_script = RunningScript.new(script_status)
      expect(running_script).to receive(:run_text).with(
        "OpenC3::SuiteRunner.teardown(MySuite, MyGroup)", initial_filename: "SCRIPTRUNNER"
      )

      running_script.run

      expect(OpenC3::SuiteRunner.settings["Manual"]).to be true
      expect(OpenC3::SuiteRunner.settings["Continue After Error"]).to be false
    end
  end

  describe "self.instrument_script" do
    it "adds instrumentation code to Ruby scripts" do
      simple_script = "puts 'Hello'"
      result = RunningScript.instrument_script(simple_script, "test.rb")

      # Verify that the instrumentation adds pre and post line hooks
      expect(result).to include("RunningScript.instance.script_binding = binding()")
      expect(result).to include("RunningScript.instance.pre_line_instrumentation")
      expect(result).to include("RunningScript.instance.post_line_instrumentation")
      expect(result).to include("rescue Exception => eval_error")
    end

    it "caches the script text when cache is true" do
      simple_script = "puts 'Hello'"

      RunningScript.instrument_script(simple_script, "test.rb", true, cache: true)

      expect(RunningScript.file_cache["test.rb"]).to eq(simple_script)
    end

    it "doesn't cache the script text when cache is false" do
      simple_script = "puts 'Hello'"

      RunningScript.instrument_script(simple_script, "test.rb", true, cache: false)

      expect(RunningScript.file_cache["test.rb"]).to be_nil
    end

    it "adds line_offset to instrumentation for partial scripts" do
      simple_script = "puts 'Line 10'"
      result = RunningScript.instrument_script(simple_script, "test.rb", true, line_offset: 9)

      # Check that the line number in the instrumentation is offset
      expect(result).to include("RunningScript.instance.pre_line_instrumentation('test.rb', 10)")
    end

    it "marks the script as private when mark_private is true" do
      simple_script = "puts 'Hello'"
      result = RunningScript.instrument_script(simple_script, "test.rb", true)

      # Check that the private keyword is added
      expect(result).to start_with("private;")
    end

    it "doesn't mark the script as private when mark_private is false" do
      simple_script = "puts 'Hello'"
      result = RunningScript.instrument_script(simple_script, "test.rb", false)

      # Check that the private keyword is not added
      expect(result).not_to start_with("private;")
    end
  end

  describe "script status methods" do
    before do
      # Allow script status to be created but not actually stored
      allow(script_status).to receive(:create)
      allow(script_status).to receive(:update)

      # Mock script retrieval
      allow(::Script).to receive(:body).and_return("puts 'Test Script'")
      allow(::Script).to receive(:get_breakpoints).and_return([])

      # Prevent actual message logging
      @message_log_double = double("message_log", write: nil, stop: "log_file_path")
      allow(OpenC3::MessageLog).to receive(:new).and_return(@message_log_double)
      # message_log caches in a class variable, which would hand a later example
      # an earlier example's (expired) double
      RunningScript.class_variable_set(:@@message_log, nil)

      # Prevent actual IO redirection
      allow_any_instance_of(RunningScript).to receive(:redirect_io)

      # Prevent actual script running and anycable publishing
      allow_any_instance_of(RunningScript).to receive(:running_script_anycable_publish)
    end

    describe "initialization and state management" do
      it "correctly manages step/go/pause internal flags" do
        # Set up RunningScript instance
        running_script = RunningScript.new(script_status)

        # Test step mode
        running_script.step
        expect(running_script.instance_variable_get(:@step)).to be true
        expect(running_script.instance_variable_get(:@go)).to be true
        expect(running_script.instance_variable_get(:@pause)).to be true

        # Test go mode
        running_script.go
        expect(running_script.instance_variable_get(:@step)).to be false
        expect(running_script.instance_variable_get(:@go)).to be true
        expect(running_script.instance_variable_get(:@pause)).to be false

        # Test pause mode
        running_script.pause
        expect(running_script.instance_variable_get(:@go)).to be false
        expect(running_script.instance_variable_get(:@pause)).to be true

        # Test continue with step mode on
        running_script.instance_variable_set(:@step, true)
        running_script.continue
        expect(running_script.instance_variable_get(:@go)).to be true
        expect(running_script.instance_variable_get(:@pause)).to be true
      end

      it "handles stopping a script" do
        # Set up RunningScript instance
        running_script = RunningScript.new(script_status)

        # Setup the class variable directly
        thread_double = double("thread")
        allow(OpenC3).to receive(:kill_thread)

        RunningScript.class_variable_set(:@@run_thread, thread_double)

        # Test stopping the script
        running_script.stop

        expect(running_script.instance_variable_get(:@stop)).to be true
        expect(script_status.state).to eq("stopped")
        expect(script_status.end_time).not_to be_nil

        # Reset the class variable after the test
        RunningScript.class_variable_set(:@@run_thread, nil)
      end
    end

    describe "goto" do
      let(:script_api) { Object.new.extend(OpenC3::Script) }

      after do
        RunningScript.class_variable_set(:@@run_thread, nil)
      end

      it "hands off to the run thread when called from another thread" do
        # The debug prompt evals goto on the redis subscriber thread. Running the
        # script there deadlocks at the next pause because that thread is the one
        # that processes go/step/stop, so goto must defer to the run thread.
        running_script = RunningScript.new(script_status)
        script_status.state = "breakpoint"
        RunningScript.class_variable_set(:@@run_thread, Thread.new {})
        expect(script_api).not_to receive(:start)

        script_api.send(:goto, 9)
        expect(running_script.execute_while_paused_info).to eq({ filename: "test_script.rb", line_no: 9, end_line_no: nil, bind_variables: true })

        script_api.send(:goto, "other.rb", 3)
        expect(running_script.execute_while_paused_info).to eq({ filename: "other.rb", line_no: 3, end_line_no: nil, bind_variables: true })
      end

      it "keeps the script binding when the queued goto targets another file" do
        running_script = RunningScript.new(script_status)
        script_status.state = "breakpoint"
        RunningScript.class_variable_set(:@@run_thread, Thread.new {})
        script_api.send(:goto, "other.rb", 3)

        expect(running_script).to receive(:start).with("other.rb", line_no: 3, bind_variables: true, complete: true)
        running_script.check_execute_while_paused
      end

      it "binds the editor's goto only when it targets the current file" do
        running_script = RunningScript.new(script_status)
        script_status.state = "breakpoint"
        running_script.execute_while_paused("other.rb", 3)

        expect(running_script).to receive(:start).with("other.rb", line_no: 3, bind_variables: false, complete: true)
        running_script.check_execute_while_paused
      end

      it "lands paused on the goto line instead of running it" do
        running_script = RunningScript.new(script_status)
        script_status.state = "paused"
        running_script.execute_while_paused("test_script.rb", 7)

        # The goto line must pause before it executes so the user can inspect it
        expect(running_script).to receive(:start).with("test_script.rb", line_no: 7, bind_variables: true, complete: true) do
          expect(running_script.pause?).to be true
        end
        running_script.check_execute_while_paused
      end

      it "jumps without pausing when goto is requested while running" do
        running_script = RunningScript.new(script_status)
        script_status.state = "running"
        running_script.execute_while_paused("test_script.rb", 7)

        expect(running_script).to receive(:start).with("test_script.rb", line_no: 7, bind_variables: true, complete: true) do
          expect(running_script.pause?).to be false
        end
        running_script.check_execute_while_paused(pause: false)
      end

      it "rejects execute selection while running" do
        running_script = RunningScript.new(script_status)
        script_status.state = "running"
        running_script.execute_while_paused("test_script.rb", 7, 9)
        expect(running_script.execute_while_paused_info).to be_nil
      end

      it "rejects goto while waiting on a prompt" do
        running_script = RunningScript.new(script_status)
        script_status.state = "waiting"
        running_script.execute_while_paused("test_script.rb", 7)
        expect(running_script.execute_while_paused_info).to be_nil
      end

      describe "validate_partial_script" do
        let(:collect_rb) {
          "load_utility 'INST/procedures/utilities/clear.rb'\n" \
          "\n" \
          "def collect(type, duration)\n" \
          "  collects = tlm('INST HEALTH_STATUS COLLECTS')\n" \
          "  cmd(\"INST COLLECT with TYPE \#{type}\")\n" \
          "end\n" \
          "puts 'done'\n"
        }

        it "raises a clear error when goto starts inside a method" do
          partial = collect_rb.lines[3..].join
          expect {
            RunningScript.validate_partial_script(collect_rb, partial, "collect.rb", 4, nil)
          }.to raise_error(RunningScript::InvalidStartLineError, /Cannot start at line 4 of collect.rb.*inside a method or block/)
        end

        it "raises a clear error when a selection is not complete code" do
          partial = collect_rb.lines[2..3].join
          expect {
            RunningScript.validate_partial_script(collect_rb, partial, "collect.rb", 3, 4)
          }.to raise_error(RunningScript::InvalidStartLineError, /Cannot run lines 3-4 of collect.rb/)
        end

        it "allows starting outside any method or block" do
          partial = collect_rb.lines[6..].join
          expect { RunningScript.validate_partial_script(collect_rb, partial, "collect.rb", 7, nil) }.not_to raise_error
        end

        it "leaves syntax errors in the whole file to the normal error" do
          broken = collect_rb + "end\n"
          partial = broken.lines[3..].join
          expect { RunningScript.validate_partial_script(broken, partial, "collect.rb", 4, nil) }.not_to raise_error
        end

        describe "through start" do
          let(:script_api) { Object.new.extend(OpenC3::Script) }

          before do
            RunningScript.new(script_status)
            allow(::Script).to receive(:body).and_return(collect_rb)
          end

          it "explains a goto inside a method rather than an Execute Selection" do
            expect {
              script_api.send(:start, "collect.rb", line_no: 4, bind_variables: true, complete: true)
            }.to raise_error(RunningScript::InvalidStartLineError, /Cannot start at line 4 of collect.rb/)
          end

          it "explains a partial Execute Selection" do
            expect {
              script_api.send(:start, "collect.rb", line_no: 3, end_line_no: 4)
            }.to raise_error(RunningScript::InvalidStartLineError, /Cannot run lines 3-4 of collect.rb/)
          end

          it "raises InvalidStartLineError for a line past the end of the file" do
            expect {
              script_api.send(:start, "collect.rb", line_no: 999, bind_variables: true, complete: true)
            }.to raise_error(RunningScript::InvalidStartLineError, /Invalid start line number: 999/)
          end

          it "raises InvalidStartLineError for line 0 rather than running the whole file" do
            expect(RunningScript).not_to receive(:instrument_script)
            expect {
              script_api.send(:start, "collect.rb", line_no: 0, bind_variables: true, complete: true)
            }.to raise_error(RunningScript::InvalidStartLineError, /Invalid start line number: 0/)
          end
        end
      end

      it "keeps a goto queued while start runs the previous one" do
        # The debug thread can queue a goto while the run thread is still in start
        # for the previous one. It must stay queued rather than be cleared afterward.
        running_script = RunningScript.new(script_status)
        script_status.state = "paused"
        running_script.execute_while_paused("test_script.rb", 5)
        expect(running_script).to receive(:start).once.with("test_script.rb", line_no: 5, bind_variables: anything, complete: true) do
          running_script.execute_while_paused("test_script.rb", 9)
        end

        running_script.check_execute_while_paused
        expect(running_script.execute_while_paused_info[:line_no]).to eq(9)
      end

      it "stays paused on the current line when a goto line is past the end of the file" do
        running_script = RunningScript.new(script_status)
        script_status.state = "paused"
        allow(::Script).to receive(:body).and_return("puts 1\nputs 2\n")
        running_script.execute_while_paused("test_script.rb", 999)
        expect(running_script).to receive(:scriptrunner_puts).with(/Invalid start line number: 999/, "RED")

        expect { running_script.check_execute_while_paused }.not_to raise_error
        expect(running_script.pause?).to be false
      end

      it "rejects goto while Execute Selection is running" do
        running_script = RunningScript.new(script_status)
        script_status.state = "paused"
        running_script.execute_while_paused("test_script.rb", 7, 9)
        expect(running_script).to receive(:start).with("test_script.rb", line_no: 7, end_line_no: 9, bind_variables: true) do
          # Like the real start, which clears the request it was called for
          running_script.execute_while_paused_info = nil
          # Lines in the selection set the state to running
          script_status.state = "running"
          running_script.execute_while_paused("test_script.rb", 3)
          expect(running_script.execute_while_paused_info).to be_nil
        end
        running_script.check_execute_while_paused
      end

      it "rejects goto while running with instrumentation disabled" do
        running_script = RunningScript.new(script_status)
        script_status.state = "running"
        running_script.use_instrumentation = false
        running_script.execute_while_paused("test_script.rb", 7)
        expect(running_script.execute_while_paused_info).to be_nil
      end

      it "drops a goto queued while running when the script stops on a prompt" do
        running_script = RunningScript.new(script_status)
        script_status.state = "running"
        running_script.execute_while_paused("test_script.rb", 7)
        expect(running_script).not_to receive(:start)
        expect(running_script).to receive(:scriptrunner_puts).with(/Goto to line 7 canceled/, "RED") do
          running_script.go
        end

        running_script.wait_for_go_or_stop(prompt: { "id" => "1", "method" => "ask", "args" => [], "kwargs" => {} })
        expect(running_script.execute_while_paused_info).to be_nil
      end

      it "stays paused on the current line when a goto target is invalid" do
        running_script = RunningScript.new(script_status)
        script_status.state = "paused"
        running_script.execute_while_paused("collect.rb", 4)
        expect(running_script).to receive(:start).and_raise(RunningScript::InvalidStartLineError, "Cannot start at line 4")
        expect(running_script).to receive(:scriptrunner_puts).with("Cannot start at line 4", "RED")

        expect { running_script.check_execute_while_paused }.not_to raise_error
        # The pause set for the goto must not leak into the next line
        expect(running_script.pause?).to be false
        expect(running_script.execute_while_paused_info).to be_nil
      end

      it "runs the script directly when called from the run thread" do
        RunningScript.new(script_status)
        RunningScript.class_variable_set(:@@run_thread, Thread.current)
        expect(script_api).to receive(:start).with("test_script.rb", line_no: 9, bind_variables: true, complete: true)
        script_api.send(:goto, 9)

        expect(script_api).to receive(:start).with("other.rb", line_no: 3, bind_variables: true, complete: true)
        script_api.send(:goto, "other.rb", 3)
      end

      # A goto in a file called by start() finishes that file and returns to its
      # caller rather than stopping the whole script
      describe "in a file called by start" do
        # Minimal script engine: PRINT records a line, START and GOTO call the
        # script API, RAISE raises
        let(:engine_class) {
          Class.new(OpenC3::ScriptEngine) do
            include OpenC3::Script

            def lines
              @lines ||= []
            end

            def run_line(line, _lines, _filename, line_no)
              keyword, arg = line.strip.split(" ", 2)
              case keyword
              when "PRINT"
                lines << arg
              when "START"
                start(arg)
              when "GOTO"
                # GOTO <line> or GOTO <file> <line>
                args = arg.split(" ")
                (args.length == 1) ? goto(args[0].to_i) : goto(args[0], args[1].to_i)
              when "RAISE"
                raise arg
              else
                raise ArgumentError, "Unknown keyword #{keyword}"
              end
              line_no + 1
            end
          end
        }
        let(:files) {
          {
            "parent.txt" => "PRINT P1\nSTART child.txt\nPRINT P3\n",
            "child.txt" => "PRINT C1\nGOTO 4\nPRINT C3\nPRINT C4\n",
            "marked_parent.txt" => "PRINT P1\nSTART marked_child.txt*\nPRINT P3\n",
            "marked_child.txt" => "PRINT C1\nGOTO marked_child.txt 4\nPRINT C3\nPRINT C4\n",
            "error_parent.txt" => "PRINT P1\nSTART error_child.txt\nPRINT P3\n",
            "error_child.txt" => "RAISE boom\n"
          }
        }

        before do
          @running_script = RunningScript.new(script_status)
          # Skip the pause, line delay, and store updates of full instrumentation
          @running_script.use_instrumentation = false
          @engine = engine_class.new(@running_script)
          @running_script.script_engine = @engine
          RunningScript.class_variable_set(:@@run_thread, Thread.current)
          # Like the real body, ignore the '*' modified marker
          allow(::Script).to receive(:body) { |_scope, name| files[name.chomp("*")] }
          allow(OpenC3::ScriptStatusModel).to receive(:all).and_return([])
          allow(@engine).to receive(:running_script_anycable_publish)
        end

        it "returns to the caller after the started file finishes" do
          @engine.send(:start, "parent.txt")
          expect(@engine.lines).to eq(%w[P1 C1 C4 P3])
          expect(@running_script.start_stack).to eq([])
          expect(script_status.state).not_to eq("completed")
        end

        it "matches a file started with the modified marker" do
          # start("x*") runs the modified x, so goto("x", 4) must still return to the caller
          @engine.send(:start, "marked_parent.txt")
          expect(@engine.lines).to eq(%w[P1 C1 C4 P3])
          expect(@running_script.start_stack).to eq([])
        end

        it "pops the start stack when the started file raises" do
          expect { @engine.send(:start, "error_parent.txt") }.to raise_error(RuntimeError, "boom")
          expect(@running_script.start_stack).to eq([])
        end

        it "completes the script for a goto in the top level script" do
          # The top level script is not run by start(), so the goto ends the script
          expect { @engine.run_text(files["child.txt"], filename: "child.txt") }.to raise_error(OpenC3::StopScript) { |error|
            expect(error).not_to be_a(RunningScript::GotoReturnError)
          }
          expect(@engine.lines).to eq(%w[C1 C4])
          expect(script_status.state).to eq("completed")
        end
      end
    end

    describe "scriptrunner_puts" do
      around(:each) do |example|
        saved_stdout = $stdout
        example.run
      ensure
        $stdout = saved_stdout
      end

      it "publishes and logs once while a script is capturing stdout" do
        running_script = RunningScript.new(script_status)
        output_io = running_script.instance_variable_get(:@output_io)
        # Like run_thread_body: $stdout feeds output_io for handle_output_io
        capture = OpenC3::IoMultiplexer.new
        capture.add_stream(output_io)
        $stdout = capture
        running_script.instance_variable_set(:@capturing_output, true)

        expect(STDOUT).to receive(:puts).with(/\(SCRIPTRUNNER\): Cannot start at line 4/)
        expect(running_script).to receive(:running_script_anycable_publish).once
        # Flushed so the log on disk is current while the script is paused
        expect(@message_log_double).to receive(:write).with(/\(SCRIPTRUNNER\): Cannot start at line 4\n/, true).once
        running_script.scriptrunner_puts("Cannot start at line 4", "RED")

        # Nothing left for handle_output_io to publish again
        expect(output_io.string).to eql ""
      end

      it "does not write the message log when not capturing stdout" do
        running_script = RunningScript.new(script_status)
        allow(STDOUT).to receive(:puts)
        expect(@message_log_double).not_to receive(:write)
        running_script.scriptrunner_puts("Cannot execute selection")
      end
    end

    describe "handle_output_io" do
      it "writes script output to the message log and flushes it" do
        running_script = RunningScript.new(script_status)
        output_io = running_script.instance_variable_get(:@output_io)
        output_io.write("hello\nworld\n")
        allow(running_script).to receive(:running_script_anycable_publish)
        # Without the flush the output sits in the file buffer until the script
        # completes, so a paused script's log on disk is missing its output
        expect(@message_log_double).to receive(:write).with(/\(test\.rb:3\): hello\n.*\(test\.rb:3\): world\n/m, true).once
        running_script.handle_output_io("test.rb", 3)
        expect(output_io.string).to eql ""
      end
    end

    describe "breakpoint management" do
      it "sets a breakpoint" do
        RunningScript.set_breakpoint("test.rb", 10)

        breakpoints = RunningScript.breakpoints
        expect(breakpoints["test.rb"][10]).to be true
      end

      it "clears a specific breakpoint" do
        RunningScript.set_breakpoint("test.rb", 10)
        RunningScript.set_breakpoint("test.rb", 20)

        RunningScript.clear_breakpoint("test.rb", 10)

        breakpoints = RunningScript.breakpoints
        expect(breakpoints["test.rb"][10]).to be_nil
        expect(breakpoints["test.rb"][20]).to be true
      end

      it "clears all breakpoints for a file" do
        RunningScript.set_breakpoint("test.rb", 10)
        RunningScript.set_breakpoint("test.rb", 20)
        RunningScript.set_breakpoint("other.rb", 30)

        RunningScript.clear_breakpoints("test.rb")

        breakpoints = RunningScript.breakpoints
        expect(breakpoints["test.rb"]).to be_nil
        expect(breakpoints["other.rb"][30]).to be true
      end

      it "clears all breakpoints when no filename is given" do
        RunningScript.set_breakpoint("test.rb", 10)
        RunningScript.set_breakpoint("other.rb", 20)

        RunningScript.clear_breakpoints

        expect(RunningScript.breakpoints).to eq({})
      end
    end

    describe "parse_options" do
      it "sets manual mode when given 'manual' option" do
        running_script = RunningScript.new(script_status)
        running_script.parse_options(["manual"])

        expect(OpenC3::SuiteRunner.settings["Manual"]).to be true
      end

      it "sets pauseOnError when given 'pauseOnError' option" do
        running_script = RunningScript.new(script_status)
        running_script.parse_options(["pauseOnError"])

        expect(RunningScript.pause_on_error).to be true
        expect(OpenC3::SuiteRunner.settings["Pause on Error"]).to be true
      end

      it "sets continueAfterError when given 'continueAfterError' option" do
        running_script = RunningScript.new(script_status)
        running_script.parse_options(["continueAfterError"])

        expect(running_script.continue_after_error).to be true
        expect(OpenC3::SuiteRunner.settings["Continue After Error"]).to be true
      end

      it "sets abortAfterError when given 'abortAfterError' option" do
        running_script = RunningScript.new(script_status)
        running_script.parse_options(["abortAfterError"])

        expect(OpenC3::Test.abort_on_exception).to be true
        expect(OpenC3::SuiteRunner.settings["Abort After Error"]).to be true
      end

      it "configures multiple options correctly" do
        running_script = RunningScript.new(script_status)
        running_script.parse_options(["manual", "pauseOnError", "loop", "breakLoopOnError"])

        expect(RunningScript.pause_on_error).to be true
        expect(OpenC3::SuiteRunner.settings["Loop"]).to be true
        expect(OpenC3::SuiteRunner.settings["Break Loop On Error"]).to be true
      end
    end

    describe "instrumentation methods and utility methods" do
      before do
        # Prevent actual script running
        allow_any_instance_of(RunningScript).to receive(:handle_potential_tab_change)
        allow_any_instance_of(RunningScript).to receive(:handle_pause)
        allow_any_instance_of(RunningScript).to receive(:handle_line_delay)
        allow_any_instance_of(RunningScript).to receive(:handle_output_io)
        allow_any_instance_of(RunningScript).to receive(:running_script_anycable_publish)
        allow_any_instance_of(RunningScript).to receive(:update_running_script_store)
      end

      describe "pre_line_instrumentation" do
        it "updates script status with current filename and line number" do
          running_script = RunningScript.new(script_status)

          running_script.use_instrumentation = true

          expect(OpenC3::Logger).to receive(:detail_string=).with("new_file.rb:42")
          expect(running_script).to receive(:update_running_script_store).with("running")
          expect(running_script).to receive(:running_script_anycable_publish).with(
            "running-script-channel:12345",
            {
              type: :line,
              filename: "new_file.rb",
              line_no: 42,
              state: script_status.state
            }
          )

          running_script.pre_line_instrumentation("new_file.rb", 42)

          expect(script_status.current_filename).to eq("new_file.rb")
          expect(script_status.line_no).to eq(42)
        end

        it "raises StopScript if stop flag is set" do
          running_script = RunningScript.new(script_status)
          running_script.use_instrumentation = true

          running_script.instance_variable_set(:@stop, true)

          # Call pre_line_instrumentation and expect it to raise StopScript
          expect {
            running_script.pre_line_instrumentation("new_file.rb", 42)
          }.to raise_error(OpenC3::StopScript)
        end

        it "performs a goto requested while running before the next line" do
          running_script = RunningScript.new(script_status)
          running_script.use_instrumentation = true
          script_status.state = "running"
          running_script.execute_while_paused("test_script.rb", 7)

          expect(running_script).to receive(:start).with("test_script.rb", line_no: 7, bind_variables: true, complete: true) do
            expect(running_script.pause?).to be false
          end
          running_script.pre_line_instrumentation("test_script.rb", 3)
        end

        it "doesn't update anything when use_instrumentation is false" do
          running_script = RunningScript.new(script_status)
          running_script.use_instrumentation = false

          expect(running_script).not_to receive(:update_running_script_store)
          expect(running_script).not_to receive(:running_script_anycable_publish)

          running_script.pre_line_instrumentation("new_file.rb", 42)
        end
      end

      describe "post_line_instrumentation" do
        it "calls handle_output_io when instrumentation is enabled" do
          running_script = RunningScript.new(script_status)
          running_script.use_instrumentation = true

          expect(running_script).to receive(:handle_output_io).with("new_file.rb", 42)

          running_script.post_line_instrumentation("new_file.rb", 42)
        end

        it "doesn't call handle_output_io when instrumentation is disabled" do
          running_script = RunningScript.new(script_status)
          running_script.use_instrumentation = false

          expect(running_script).not_to receive(:handle_output_io)

          running_script.post_line_instrumentation("new_file.rb", 42)
        end

        it "adjusts line number with line_offset" do
          running_script = RunningScript.new(script_status)
          running_script.use_instrumentation = true

          running_script.instance_variable_set(:@line_offset, 10)

          expect(running_script).to receive(:handle_output_io).with("new_file.rb", 52) # 42 + 10

          running_script.post_line_instrumentation("new_file.rb", 42)
        end
      end

      describe "exception_instrumentation" do
        it "re-raises StopScript and SkipScript exceptions" do
          running_script = RunningScript.new(script_status)
          running_script.use_instrumentation = true

          stop_script_error = OpenC3::StopScript.new
          skip_script_error = OpenC3::SkipScript.new

          expect {
            running_script.exception_instrumentation(stop_script_error, "test.rb", 10)
          }.to raise_error(OpenC3::StopScript)

          expect {
            running_script.exception_instrumentation(skip_script_error, "test.rb", 10)
          }.to raise_error(OpenC3::SkipScript)
        end

        it "calls handle_exception for non-StopScript/SkipScript exceptions" do
          running_script = RunningScript.new(script_status)
          running_script.use_instrumentation = true

          standard_error = StandardError.new("Test error")

          expect(running_script).to receive(:handle_exception).with(standard_error, false, "test.rb", 10)

          running_script.exception_instrumentation(standard_error, "test.rb", 10)
        end

        it "adjusts line number with line_offset" do
          running_script = RunningScript.new(script_status)
          running_script.use_instrumentation = true

          running_script.instance_variable_set(:@line_offset, 10)

          standard_error = StandardError.new("Test error")

          # Expect handle_exception to be called with adjusted line number
          expect(running_script).to receive(:handle_exception).with(standard_error, false, "test.rb", 20) # 10 + 10

          running_script.exception_instrumentation(standard_error, "test.rb", 10)
        end

        it "doesn't handle exceptions when use_instrumentation is false" do
          running_script = RunningScript.new(script_status)
          running_script.use_instrumentation = false

          standard_error = StandardError.new("Test error")

          expect(running_script).not_to receive(:handle_exception)

          expect {
            running_script.exception_instrumentation(standard_error, "test.rb", 10)
          }.to raise_error(StandardError)
        end
      end

      describe "unique_filename" do
        it "returns the script filename when it exists" do
          running_script = RunningScript.new(script_status)

          expect(running_script.send(:unique_filename)).to eq("test_script.rb")
        end

        it "returns 'Untitled' with ID when filename is empty" do
          script_status.filename = ""
          running_script = RunningScript.new(script_status)

          expect(running_script.send(:unique_filename)).to eq("Untitled12345")
        end
      end

      describe "stop_message_log" do
        it "stops the message log with metadata" do
          running_script = RunningScript.new(script_status)

          RunningScript.class_variable_set(:@@message_log, @message_log_double)

          expected_metadata = {
            "id" => "12345",
            "user" => "test_user",
            "scriptname" => "test_script.rb"
          }

          expect(@message_log_double).to receive(:stop).with(true, metadata: expected_metadata).and_return("log_file_path")

          running_script.send(:stop_message_log)

          expect(script_status.log).to eq("log_file_path")
          expect(RunningScript.class_variable_get(:@@message_log)).to be_nil
        end

        it "does nothing if message_log is nil" do
          running_script = RunningScript.new(script_status)
          RunningScript.class_variable_set(:@@message_log, nil)
          running_script.send(:stop_message_log)

          expect(script_status.log).to be_nil
          expect(RunningScript.class_variable_get(:@@message_log)).to be_nil
        end
      end

      describe "debug" do
        it "evaluates debug text in script_binding when available" do
          running_script = RunningScript.new(script_status)

          script_binding = binding
          test_var = "test value"  # This will be accessible in the binding

          running_script.script_binding = script_binding
          expect(running_script).to receive(:handle_output_io).twice
          expect(script_binding.eval("test_var")).to eq("test value")
          running_script.debug("test_var")
        end

        [
          ["GOTO 32", "goto 32"],
          ["goto 32", "goto 32"],
          ["  Goto   32  ", "goto   32"],
          ["GOTO(32)", "goto(32)"],
          ["GOTO 'other.rb', 12", "goto 'other.rb', 12"],
          ["goto(\"other.rb\", 12)", "goto(\"other.rb\", 12)"],
        ].each do |text, normalized|
          it "evaluates '#{text}' as the goto script API" do
            running_script = RunningScript.new(script_status)
            running_script.script_binding = nil
            expect(Object).to receive(:class_eval).with(normalized, "debug", 1)

            running_script.debug(text)
          end
        end

        it "queues the goto through the goto script API" do
          running_script = RunningScript.new(script_status)
          script_status.state = "paused"
          running_script.script_binding = nil
          RunningScript.class_variable_set(:@@run_thread, Thread.new {})

          running_script.debug("GOTO 'other.rb', 12")
          expect(running_script.execute_while_paused_info).to eq({ filename: "other.rb", line_no: 12, end_line_no: nil, bind_variables: true })
        ensure
          RunningScript.class_variable_set(:@@run_thread, nil)
        end

        it "does not treat other text starting with goto as a goto" do
          running_script = RunningScript.new(script_status)
          running_script.script_binding = nil
          expect(Object).to receive(:class_eval).with("goto_line = 5", "debug", 1)

          running_script.debug("goto_line = 5")
          expect(running_script.execute_while_paused_info).to be_nil
        end

        it "evaluates in Object context when script_binding is not available" do
          running_script = RunningScript.new(script_status)

          running_script.script_binding = nil
          expect(running_script).to receive(:handle_output_io).twice
          expect(Object).to receive(:class_eval).with("1 + 1", "debug", 1)

          running_script.debug("1 + 1")
        end
      end
    end
  end
end
