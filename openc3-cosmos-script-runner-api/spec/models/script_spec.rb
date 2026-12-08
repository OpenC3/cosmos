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
require "open3"
require 'openc3/utilities/script'

RSpec.describe Script, type: :model do
  before(:each) do
    mock_redis
  end

  describe "self.all" do
    it "gets all scripts" do
      allow(OpenC3::TargetFile).to receive(:all).and_return(["script1", "script2"])
      expect(Script.all("DEFAULT")).to eq(["script1", "script2"])
    end

    it "gets all scripts for a target" do
      allow(OpenC3::TargetFile).to receive(:all).and_return(["script1", "script2"])
      expect(Script.all("DEFAULT", "TARGET")).to eq(["script1", "script2"])
    end
  end

  describe "self.lock, self.unlock, self.locked?" do
    it "locks and unlocks scripts" do
      name = "script.rb"
      username = "user1"

      # Not locked initially
      expect(Script.locked?("DEFAULT", name)).to be false

      # Lock the script
      Script.lock("DEFAULT", name, username)
      expect(Script.locked?("DEFAULT", name)).to eq username

      # Unlock the script
      Script.unlock("DEFAULT", name)
      expect(Script.locked?("DEFAULT", name)).to be false
    end

    it "handles modified script names with asterisks" do
      name = "script.rb*"
      username = "user1"

      Script.lock("DEFAULT", name, username)
      expect(Script.locked?("DEFAULT", name)).to eq username
      expect(Script.locked?("DEFAULT", "script.rb")).to eq username

      Script.unlock("DEFAULT", name)
      expect(Script.locked?("DEFAULT", name)).to be false
    end

    it "lock takes the lock from another holder" do
      Script.lock("DEFAULT", "script.rb", "user1", lock_id: "tab1")
      Script.lock("DEFAULT", "script.rb", "user2", lock_id: "tab2")
      expect(Script.locked?("DEFAULT", "script.rb")).to eq "user2"
    end

    it "ignores locks stored as a bare username" do
      # Locks were once stored as just the username and taken on every open,
      # so most of those left behind are stale
      OpenC3::Store.hset("DEFAULT__script-locks", "script.rb", "user1")
      expect(Script.locked?("DEFAULT", "script.rb")).to be false
      expect(Script.try_lock("DEFAULT", "script.rb", "user2", lock_id: "tab2")).to be true
      expect(Script.locked?("DEFAULT", "script.rb")).to eq "user2"
    end
  end

  describe "self.try_lock" do
    it "takes an unlocked script" do
      expect(Script.try_lock("DEFAULT", "script.rb*", "user1", lock_id: "tab1")).to be true
      expect(Script.locked?("DEFAULT", "script.rb")).to eq "user1"
    end

    it "succeeds again for the tab holding the lock" do
      Script.try_lock("DEFAULT", "script.rb", "user1", lock_id: "tab1")
      expect(Script.try_lock("DEFAULT", "script.rb", "user1", lock_id: "tab1")).to be true
    end

    it "returns the holder when another user holds the lock" do
      Script.try_lock("DEFAULT", "script.rb", "user1", lock_id: "tab1")
      expect(Script.try_lock("DEFAULT", "script.rb", "user2", lock_id: "tab2")).to eq "user1"
      expect(Script.locked?("DEFAULT", "script.rb")).to eq "user1"
    end

    it "returns the holder when another tab of the same user holds the lock" do
      # COSMOS Core users all share one username
      Script.try_lock("DEFAULT", "script.rb", "anonymous", lock_id: "tab1")
      expect(Script.try_lock("DEFAULT", "script.rb", "anonymous", lock_id: "tab2")).to eq "anonymous"
    end

    it "retries when another lock change interrupts the transaction" do
      redis = OpenC3::Store.instance.redis_pool.with { |r| r }
      calls = 0
      allow(redis).to receive(:multi).and_wrap_original do |original, &block|
        calls += 1
        calls == 1 ? nil : original.call(&block)
      end
      expect(Script.try_lock("DEFAULT", "script.rb", "user1", lock_id: "tab1")).to be true
      expect(calls).to eq 2
      expect(Script.locked?("DEFAULT", "script.rb")).to eq "user1"
    end
  end

  describe "self.unlock" do
    it "releases the lock held by the tab" do
      Script.try_lock("DEFAULT", "script.rb", "user1", lock_id: "tab1")
      expect(Script.unlock("DEFAULT", "script.rb", username: "user1", lock_id: "tab1")).to be true
      expect(Script.locked?("DEFAULT", "script.rb")).to be false
    end

    it "does not release the lock another tab of the same user holds" do
      Script.try_lock("DEFAULT", "script.rb", "anonymous", lock_id: "tab1")
      expect(Script.unlock("DEFAULT", "script.rb", username: "anonymous", lock_id: "tab2")).to be false
      expect(Script.locked?("DEFAULT", "script.rb")).to eq "anonymous"
    end

    it "does not release the lock another user holds" do
      Script.try_lock("DEFAULT", "script.rb", "user1", lock_id: "tab1")
      expect(Script.unlock("DEFAULT", "script.rb", username: "user2")).to be false
      expect(Script.locked?("DEFAULT", "script.rb")).to eq "user1"
    end

    it "releases any lock the user holds without a lock_id" do
      # script_unlock has no lock_id
      Script.try_lock("DEFAULT", "script.rb", "user1", lock_id: "tab1")
      expect(Script.unlock("DEFAULT", "script.rb", username: "user1")).to be true
      expect(Script.locked?("DEFAULT", "script.rb")).to be false
    end

    it "returns false when the script is not locked" do
      expect(Script.unlock("DEFAULT", "script.rb", username: "user1", lock_id: "tab1")).to be false
      expect(Script.unlock("DEFAULT", "script.rb")).to be false
    end
  end

  describe "self.get_breakpoints" do
    it "returns breakpoints for a script" do
      name = "script.rb"
      breakpoints = [10, 20, 30]

      # Store breakpoints
      OpenC3::Store.hset("DEFAULT__script-breakpoints", name, breakpoints.to_json)

      # Retrieve breakpoints
      expect(Script.get_breakpoints("DEFAULT", name)).to eq breakpoints
    end

    it "returns empty array if no breakpoints exist" do
      name = "no_breakpoints.rb"
      expect(Script.get_breakpoints("DEFAULT", name)).to eq []
    end

    it "handles modified script names with asterisks" do
      name = "script.rb*"
      breakpoints = [10, 20, 30]

      # Store breakpoints
      OpenC3::Store.hset("DEFAULT__script-breakpoints", "script.rb", breakpoints.to_json)

      # Retrieve breakpoints
      expect(Script.get_breakpoints("DEFAULT", name)).to eq breakpoints
    end
  end

  describe "self.create" do
    it "creates a new script" do
      params = {
        scope: "DEFAULT",
        name: "new_script.rb",
        text: "puts 'Hello'",
        breakpoints: [5, 10]
      }

      allow(Script).to receive(:body).and_return(nil)
      expect(OpenC3::TargetFile).to receive(:create).with("DEFAULT", "new_script.rb", "puts 'Hello'")

      Script.create(params)

      # Verify breakpoints were stored
      stored_breakpoints = OpenC3::Store.hget("DEFAULT__script-breakpoints", "new_script.rb")
      expect(JSON.parse(stored_breakpoints)).to eq([5, 10])
    end

    it "updates an existing script if text changed" do
      params = {
        scope: "DEFAULT",
        name: "existing_script.rb",
        text: "puts 'Updated'",
        breakpoints: [15]
      }

      allow(Script).to receive(:body).and_return("puts 'Original'")
      expect(OpenC3::TargetFile).to receive(:create).with("DEFAULT", "existing_script.rb", "puts 'Updated'")

      Script.create(params)

      # Verify breakpoints were stored
      stored_breakpoints = OpenC3::Store.hget("DEFAULT__script-breakpoints", "existing_script.rb")
      expect(JSON.parse(stored_breakpoints)).to eq([15])
    end

    it "doesn't update if text hasn't changed" do
      params = {
        scope: "DEFAULT",
        name: "existing_script.rb",
        text: "puts 'Same'",
        breakpoints: [15]
      }

      allow(Script).to receive(:body).and_return("puts 'Same'")
      expect(OpenC3::TargetFile).not_to receive(:create)

      Script.create(params)

      # Verify breakpoints were still stored
      stored_breakpoints = OpenC3::Store.hget("DEFAULT__script-breakpoints", "existing_script.rb")
      expect(JSON.parse(stored_breakpoints)).to eq([15])
    end

    it "removes breakpoints key if breakpoints array is empty" do
      params = {
        scope: "DEFAULT",
        name: "script.rb",
        text: "puts 'Hello'",
        breakpoints: []
      }

      allow(Script).to receive(:body).and_return(nil)
      expect(OpenC3::TargetFile).to receive(:create).with("DEFAULT", "script.rb", "puts 'Hello'")

      # Pre-store breakpoints
      OpenC3::Store.hset("DEFAULT__script-breakpoints", "script.rb", [5, 10].to_json)

      Script.create(params)

      # Verify breakpoints were removed
      stored_breakpoints = OpenC3::Store.hget("DEFAULT__script-breakpoints", "script.rb")
      expect(stored_breakpoints).to be_nil
    end
  end

  describe "self.delete_temp" do
    it "deletes temporary scripts and their breakpoints" do
      allow(OpenC3::TargetFile).to receive(:delete_temp).and_return(["temp1.rb", "temp2.rb"])

      # Pre-store breakpoints
      OpenC3::Store.hset("DEFAULT__script-breakpoints", "temp/temp1.rb", [5, 10].to_json)
      OpenC3::Store.hset("DEFAULT__script-breakpoints", "temp/temp2.rb", [15, 20].to_json)

      Script.delete_temp("DEFAULT")

      # Verify breakpoints were removed
      expect(OpenC3::Store.hget("DEFAULT__script-breakpoints", "temp1.rb")).to be_nil
      expect(OpenC3::Store.hget("DEFAULT__script-breakpoints", "temp2.rb")).to be_nil
    end
  end

  describe "self.destroy" do
    it "deletes a script and its breakpoints" do
      name = "script_to_delete.rb"
      allow(OpenC3::TargetFile).to receive(:destroy)

      # Pre-store breakpoints
      OpenC3::Store.hset("DEFAULT__script-breakpoints", name, [5, 10].to_json)

      Script.destroy("DEFAULT", name)

      # Verify breakpoints were removed
      expect(OpenC3::Store.hget("DEFAULT__script-breakpoints", name)).to be_nil
    end

    it "releases the script's lock" do
      allow(OpenC3::TargetFile).to receive(:destroy)
      Script.try_lock("DEFAULT", "INST/procedures/locked.rb", "user1", lock_id: "tab-1")
      Script.try_lock("DEFAULT", "INST/procedures/other.rb", "user1", lock_id: "tab-1")

      Script.destroy("DEFAULT", "INST/procedures/locked.rb")

      expect(Script.locked?("DEFAULT", "INST/procedures/locked.rb")).to be false
      expect(Script.locked?("DEFAULT", "INST/procedures/other.rb")).to eql "user1"
    end
  end

  describe "self.run" do
    it "spawns a running script" do
      allow(Script).to receive(:body).with("DEFAULT", "script.rb").and_return("puts 'Hello'")
      expect(RunningScript).to receive(:spawn).with(
        "DEFAULT", "script.rb", nil, false, nil, "User Name", "username", nil, nil, nil
      ).and_return(12345)

      expect(Script.run("DEFAULT", "script.rb", nil, false, nil, "User Name", "username")).to be 12345
    end

    it "returns nil and does not spawn if the script does not exist" do
      allow(Script).to receive(:body).with("DEFAULT", "missing.rb").and_return(nil)
      expect(RunningScript).not_to receive(:spawn)

      expect(Script.run("DEFAULT", "missing.rb", nil, false, nil, "User Name", "username")).to be_nil
    end

    it "passes python_venv through to RunningScript.spawn" do
      allow(Script).to receive(:body).with("DEFAULT", "script.py").and_return("print('hello')")
      expect(RunningScript).to receive(:spawn).with(
        "DEFAULT", "script.py", nil, false, nil, "User Name", "username", nil, nil, "/gems/plugin_venvs/demo/.venv"
      )

      Script.run("DEFAULT", "script.py", nil, false, nil, "User Name", "username", nil, nil, "/gems/plugin_venvs/demo/.venv")
    end
  end

  describe "self.detect_language" do
    it "detects Ruby based on file extension" do
      expect(Script.detect_language("", "script.rb")).to eq "ruby"
    end

    it "detects Python based on file extension" do
      expect(Script.detect_language("", "script.py")).to eq "python"
    end

    it "detects Ruby based on require keyword" do
      expect(Script.detect_language("require 'openc3'")).to eq "ruby"
    end

    it "detects Ruby based on load keyword" do
      expect(Script.detect_language("load 'file.rb'")).to eq "ruby"
    end

    it "detects Ruby based on puts keyword" do
      expect(Script.detect_language("puts 'Hello'")).to eq "ruby"
    end

    it "detects Python based on import keyword" do
      expect(Script.detect_language("import openc3")).to eq "python"
    end

    it "detects Python based on from keyword" do
      expect(Script.detect_language("from openc3 import Script")).to eq "python"
    end

    it "detects Ruby based on end keyword" do
      expect(Script.detect_language("def method\n  puts 'Hello'\nend")).to eq "ruby"
    end

    it "detects Python based on colon syntax" do
      expect(Script.detect_language("def function():\n  print('Hello')")).to eq "python"
    end

    it "defaults to Ruby if no other indicators" do
      expect(Script.detect_language("# Just a comment")).to eq "ruby"
    end
  end

  describe "self.syntax" do
    it "fails if no text is provided" do
      result = Script.syntax("script.rb", nil)
      expect(result["title"]).to eq "Syntax Check Failed"
      expect(result["description"]).to eq "no text passed"
    end

    context "when checking Ruby syntax" do
      it "returns success for valid Ruby syntax" do
        allow_any_instance_of(IO).to receive(:readlines).and_return(["Syntax OK"])

        result = Script.syntax("script.rb", "puts 'Valid Ruby'")
        expect(result["title"]).to eq "Syntax Check Successful"
        expect(JSON.parse(result["description"])).to include("Syntax OK")
      end

      it "returns failure for invalid Ruby syntax" do
        allow_any_instance_of(IO).to receive(:readlines).and_return([":2: syntax error, unexpected end-of-input"])

        result = Script.syntax("script.rb", "puts 'Invalid Ruby")
        expect(result["title"]).to eq "Syntax Check Failed"
        expect(JSON.parse(result["description"])).to include("2: syntax error, unexpected end-of-input")
      end

      it "handles unexpected nil result" do
        allow_any_instance_of(IO).to receive(:readlines).and_return(nil)

        result = Script.syntax("script.rb", "puts 'Ruby with nil result'")
        expect(result["title"]).to eq "Syntax Check Exception"
        expect(result["description"]).to eq "Ruby syntax check unexpectedly returned nil"
      end
    end

    context "when checking Python syntax" do
      it "returns success for valid Python syntax" do
        allow(Open3).to receive(:capture2e).and_return(["", 0])

        result = Script.syntax("script.py", "print('Valid Python')")
        expect(result["title"]).to eq "Syntax Check Successful"
        expect(JSON.parse(result["description"])).to eq(["Syntax OK"])
      end

      it "returns failure for invalid Python syntax" do
        allow(Open3).to receive(:capture2e).and_return(["SyntaxError: invalid syntax", 1])

        result = Script.syntax("script.py", "print('Invalid Python'")
        expect(result["title"]).to eq "Syntax Check Failed"
        expect(JSON.parse(result["description"])).to include("SyntaxError: invalid syntax")
      end
    end
  end

  describe "self.instrumented" do
    it "scrubs inherited secrets from the run_instrument child env" do
      temp = double("tempfile", write: nil, close: nil, path: "/tmp/x.py")
      allow(Tempfile).to receive(:new).with(%w[instrument .py]).and_return(temp)
      env = {}
      io = double("io", stdout: nil, stderr: nil)
      allow(io).to receive(:stdout=)
      allow(io).to receive(:stderr=)
      process = double("process", cwd: nil, environment: env, io: io, exit_code: 0)
      allow(process).to receive(:cwd=)
      allow(process).to receive(:start)
      allow(process).to receive(:wait)
      allow(ChildProcess).to receive(:build).and_return(process)
      out = double("out", sync: nil, rewind: nil, read: "", close: nil, unlink: nil)
      allow(out).to receive(:sync=)
      allow(Tempfile).to receive(:new).with("child-stdout").and_return(out)
      allow(Tempfile).to receive(:new).with("child-stderr").and_return(out)

      Script.instrumented("script.py", "print(1)")

      OpenC3::ScriptEnv::SPAWN_SCRUBBED_VARS.each do |k|
        expect(env).to have_key(k)
        expect(env[k]).to be_nil
      end
    end

    context "for Ruby scripts" do
      it "returns instrumented Ruby code" do
        allow(RunningScript).to receive(:instrument_script).and_return("instrumented Ruby code")

        result = Script.instrumented("script.rb", "puts 'Hello'")
        expect(result["title"]).to eq "Instrumented Script"
        expect(JSON.parse(result["description"])).to eq(["instrumented Ruby code"])
      end
    end
  end

  describe "self.process_suite" do
    # Helper method to set up common mocks for process_suite tests
    def setup_process_suite_mocks(language:, stdout_content: '{"suite":"data"}', stderr_content: "", exit_code: 0)
      extension = (language == "ruby") ? ".rb" : ".py"

      # Create mock suite tempfile
      temp_path = File.join(Dir.tmpdir, "temp#{extension}")
      suite_tempfile = double("tempfile", write: nil, close: nil, path: temp_path, delete: nil)
      allow(Tempfile).to receive(:new).with(["suite", extension]).and_return(suite_tempfile)

      # Setup ChildProcess to avoid trying to spawn real processes
      process_env = {}
      stdin_double = double("stdin", puts: nil, close: nil)
      io_double = double("io", stdin: stdin_double)
      allow(io_double).to receive(:stdout=)
      allow(io_double).to receive(:stderr=)

      process_double = double("process")
      allow(process_double).to receive(:cwd=)
      allow(process_double).to receive(:environment).and_return(process_env)
      allow(process_double).to receive(:io).and_return(io_double)
      allow(process_double).to receive(:duplex=)
      allow(process_double).to receive(:start)
      allow(process_double).to receive(:poll_for_exit).with(10)
      allow(process_double).to receive(:exit_code).and_return(exit_code)

      allow(ChildProcess).to receive(:build).and_return(process_double)

      # Mock stdout/stderr tempfiles
      stdout_double = double("stdout")
      allow(stdout_double).to receive(:sync=)
      allow(stdout_double).to receive(:rewind)
      allow(stdout_double).to receive(:read).and_return(stdout_content)
      allow(stdout_double).to receive(:close)
      allow(stdout_double).to receive(:unlink)

      stderr_double = double("stderr")
      allow(stderr_double).to receive(:sync=)
      allow(stderr_double).to receive(:rewind)
      allow(stderr_double).to receive(:read).and_return(stderr_content)
      allow(stderr_double).to receive(:close)
      allow(stderr_double).to receive(:unlink)

      allow(Tempfile).to receive(:new).with("child-stdout").and_return(stdout_double)
      allow(Tempfile).to receive(:new).with("child-stderr").and_return(stderr_double)

      {process_env: process_env, stdin: stdin_double}
    end

    context "with successful execution" do
      it "processes Ruby suite files" do
        setup_process_suite_mocks(language: "ruby")

        stdout_result, stderr_result, success = Script.process_suite("suite.rb", "suite content", scope: "DEFAULT")

        expect(stdout_result).to eq '{"suite":"data"}'
        expect(stderr_result).to eq ""
        expect(success).to be true
      end

      it "processes Python suite files" do
        setup_process_suite_mocks(language: "python")

        stdout_result, stderr_result, success = Script.process_suite("suite.py", "suite content", scope: "DEFAULT")

        expect(stdout_result).to eq '{"suite":"data"}'
        expect(stderr_result).to eq ""
        expect(success).to be true
      end

      it "adds the owning plugin venv to Python suite analysis" do
        mocks = setup_process_suite_mocks(language: "python")
        allow(OpenC3::TargetModel).to receive(:get).with(name: "INST", scope: "DEFAULT").and_return(
          {"plugin" => "my-plugin__0"}
        )
        venv_dir = "/gems/plugin_venvs/DEFAULT__my-plugin__0/.venv"
        site_packages = "#{venv_dir}/lib/python3.12/site-packages"
        allow(File).to receive(:directory?).and_call_original
        allow(File).to receive(:directory?).with(venv_dir).and_return(true)
        allow(File).to receive(:exist?).and_call_original
        allow(File).to receive(:exist?).with(File.join(File.dirname(venv_dir), ".uv_managed")).and_return(true)
        allow(Dir).to receive(:glob).with("#{venv_dir}/lib/python*/site-packages").and_return([site_packages])

        Script.process_suite("INST/procedures/suite.py", "suite content", scope: "DEFAULT")

        expect(mocks[:process_env]['VIRTUAL_ENV']).to eq(venv_dir)
        expect(mocks[:process_env]['PATH']).to start_with("#{venv_dir}/bin:")
        expect(mocks[:process_env]['PYTHONUSERBASE']).to eq(venv_dir)
        expect(mocks[:process_env]['PYTHONPATH'].split(':')).to include(site_packages)
      end

      it "uses the selected plugin venv when analyzing a temp Python suite" do
        mocks = setup_process_suite_mocks(language: "python")
        venv_name = "DEFAULT__my-plugin__0"
        venv_dir = "/gems/plugin_venvs/#{venv_name}/.venv"
        site_packages = "#{venv_dir}/lib/python3.12/site-packages"
        allow(File).to receive(:directory?).and_call_original
        allow(File).to receive(:directory?).with(venv_dir).and_return(true)
        allow(File).to receive(:exist?).and_call_original
        allow(File).to receive(:exist?).with(File.join(File.dirname(venv_dir), ".uv_managed")).and_return(true)
        allow(Dir).to receive(:glob).with("#{venv_dir}/lib/python*/site-packages").and_return([site_packages])
        expect(OpenC3::TargetModel).not_to receive(:get)

        Script.process_suite(
          "__TEMP__/suite.py", "suite content", scope: "DEFAULT", python_venv: venv_name
        )

        expect(mocks[:process_env]['VIRTUAL_ENV']).to eq(venv_dir)
        expect(mocks[:process_env]['PYTHONPATH'].split(':')).to include(site_packages)
      end

      it "does not pass unused credentials to the analysis process" do
        mocks = setup_process_suite_mocks(language: "ruby")

        Script.process_suite("suite.rb", "suite content", scope: "DEFAULT")

        OpenC3::ScriptEnv::UNUSED_VARS.each do |key|
          expect(mocks[:process_env]).to have_key(key)
          expect(mocks[:process_env][key]).to be_nil
        end
      end
    end

    context "without offline access token" do
      it "delivers the service credentials over stdin, not env" do
        allow(OpenC3::OfflineAccessModel).to receive(:get_model).and_return(nil)
        mocks = setup_process_suite_mocks(language: "python")
        allow(ENV).to receive(:[]).and_call_original
        allow(ENV).to receive(:[]).with("OPENC3_SERVICE_PASSWORD").and_return("svc-pass")
        allow(ENV).to receive(:[]).with("OPENC3_API_USER").and_return("svc-user")
        allow(ENV).to receive(:fetch).and_call_original
        allow(ENV).to receive(:fetch).with("OPENC3_SERVICE_PASSWORD").and_return("svc-pass")
        allow(ENV).to receive(:fetch).with("OPENC3_API_USER", nil).and_return("svc-user")

        Script.process_suite("suite.py", "suite content", username: "u", scope: "DEFAULT")

        expect(mocks[:process_env]["OPENC3_API_PASSWORD"]).to be_nil
        expect(mocks[:stdin]).to have_received(:puts).with(satisfy { |line|
          JSON.parse(line)["auth"] == { "user" => "svc-user", "password" => "svc-pass" }
        })
      end

      it "delivers the Redis and bucket credentials over stdin, not env" do
        allow(OpenC3::OfflineAccessModel).to receive(:get_model).and_return(nil)
        mocks = setup_process_suite_mocks(language: "ruby")
        sr_secrets = { 'OPENC3_SR_REDIS_USERNAME' => 'sr_user', 'OPENC3_SR_REDIS_PASSWORD' => 'sr_pw',
                       'OPENC3_SR_BUCKET_USERNAME' => 'sr_bucket', 'OPENC3_SR_BUCKET_PASSWORD' => 'sr_bucket_pw' }
        saved = (sr_secrets.keys + ['OPENC3_SERVICE_PASSWORD']).to_h { |k| [k, ENV[k]] }
        begin
          sr_secrets.each { |k, v| ENV[k] = v }
          ENV['OPENC3_SERVICE_PASSWORD'] = 'svc-pass'

          Script.process_suite("suite.rb", "suite content", username: "u", scope: "DEFAULT")

          OpenC3::ScriptEnv::STDIN_SECRET_VARS.to_a.flatten.each do |k|
            expect(mocks[:process_env]).to have_key(k)
            expect(mocks[:process_env][k]).to be_nil
          end
          expect(mocks[:stdin]).to have_received(:puts).with(satisfy { |line|
            JSON.parse(line)["env"] == {
              'OPENC3_REDIS_USERNAME' => 'sr_user', 'OPENC3_REDIS_PASSWORD' => 'sr_pw',
              'OPENC3_BUCKET_USERNAME' => 'sr_bucket', 'OPENC3_BUCKET_PASSWORD' => 'sr_bucket_pw'
            }
          })
        ensure
          saved.each { |k, v| v.nil? ? ENV.delete(k) : ENV[k] = v }
        end
      end
    end

    context "with offline access token" do
      it "uses the token when provided" do
        # Mock offline access model
        model_double = double("model", offline_access_token: "valid_token", update: nil)
        allow(OpenC3::OfflineAccessModel).to receive(:get_model).and_return(model_double)

        # Mock authentication
        auth_double = double("auth")
        allow(auth_double).to receive(:get_token_from_refresh_token).and_return(true)
        allow(OpenC3::OpenC3KeycloakAuthentication).to receive(:new).and_return(auth_double)

        # Setup process suite mocks
        mocks = setup_process_suite_mocks(language: "ruby")

        stdout_result, stderr_result, success = Script.process_suite("suite.rb", "suite content", username: "user1", scope: "DEFAULT")

        env = mocks[:process_env]
        expect(env).to have_key("OPENC3_API_TOKEN")
        expect(env["OPENC3_API_TOKEN"]).to be_nil
        expect(env["OPENC3_API_PASSWORD"]).to be_nil
        %w[ANYCABLE_REDIS_URL OPENC3_SERVICE_PASSWORD OPENC3_TSDB_PASSWORD KC_DB_PASSWORD
           KEYCLOAK_ADMIN_PASSWORD].each do |k|
          expect(env).to have_key(k)
          expect(env[k]).to be_nil
        end
        expect(mocks[:stdin]).to have_received(:puts).with(satisfy { |line| JSON.parse(line)["auth"] == { "token" => "valid_token" } })
        expect(mocks[:stdin]).to have_received(:close)
        expect(stdout_result).to eq '{"suite":"data"}'
        expect(stderr_result).to eq ""
        expect(success).to be true
      end

      it "raises an error if offline token is invalid" do
        # Mock offline access model with invalid token
        model_double = double("model", offline_access_token: "invalid_token", update: nil)
        allow(model_double).to receive(:offline_access_token=)
        allow(OpenC3::OfflineAccessModel).to receive(:get_model).and_return(model_double)

        # Mock authentication failure
        auth_double = double("auth")
        allow(auth_double).to receive(:get_token_from_refresh_token).and_return(false)
        allow(OpenC3::OpenC3KeycloakAuthentication).to receive(:new).and_return(auth_double)

        expect do
          Script.process_suite("suite.rb", "suite content", username: "user1", scope: "DEFAULT")
        end.to raise_error("offline_access token invalid for script")
      end

      it "returns empty strings if service password isn't set for viewer users" do
        # No offline access model
        allow(OpenC3::OfflineAccessModel).to receive(:get_model).and_return(nil)

        # Remove service password
        original_env = ENV.to_hash
        ENV.delete("OPENC3_SERVICE_PASSWORD")

        stdout_result, stderr_result, success = Script.process_suite("suite.rb", "suite content", username: "viewer", scope: "DEFAULT")

        # Restore environment
        ENV.clear
        original_env.each { |k, v| ENV[k] = v }

        expect(stdout_result).to eq ""
        expect(stderr_result).to eq ""
        expect(success).to be false
      end
    end
  end
end
