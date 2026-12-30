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

require "rails_helper"
require "openc3/utilities/aws_bucket"
require 'openc3/utilities/script'
require 'time'

# In-memory stand-in for the Enterprise git-backed VersionStore. The script
# lifecycle is Enterprise-only (tracked as git commits/tags); this lets the
# Core controller specs exercise the full lifecycle path without a git store.
class FakeVersionStore
  class << self
    def reset!
      @store = {}
    end

    def enabled?
      true
    end

    def lifecycle(scope:, name:)
      @store ||= {}
      @store["#{scope}/#{name}"] || { 'state' => 'development', 'history' => [] }
    end

    def set_lifecycle(scope:, name:, from:, to:, username:, comment:)
      data = lifecycle(scope: scope, name: name)
      history = data['history'] + [{
        'from' => from, 'to' => to, 'user' => username,
        'time' => Time.now.utc.iso8601, 'comment' => comment,
      }]
      @store["#{scope}/#{name}"] = { 'state' => to, 'history' => history }
    end

    # Content-versioning methods the create/destroy actions call; no-ops here
    # since these controller specs only exercise the lifecycle behavior.
    def commit(**_kwargs)
      nil
    end

    def delete(**_kwargs)
      nil
    end

    def seed_initial_if_empty(**_kwargs)
      false
    end
  end
end

RSpec.describe ScriptsController, type: :controller do
  # Install the fake version store so lifecycle transitions work in specs.
  def enable_lifecycle_store
    stub_const("VersionStore", FakeVersionStore)
    FakeVersionStore.reset!
  end

  before(:each) do
    ENV.delete("OPENC3_LOCAL_MODE")
    mock_redis
  end

  describe "ping" do
    it "returns OK" do
      get :ping
      expect(response.body).to eq("OK")
      expect(response).to have_http_status(:ok)
    end
  end

  describe "index" do
    it "returns all scripts" do
      scripts = [
        {"name" => "script1.rb", "modified_time" => Time.now.to_s},
        {"name" => "script2.rb", "modified_time" => Time.now.to_s}
      ]
      expect(Script).to receive(:all).with("DEFAULT", nil).and_return(scripts)

      get :index, params: {scope: "DEFAULT"}

      expect(response).to have_http_status(:ok)
      json = JSON.parse(response.body)
      expect(json.length).to eq(2)
      expect(json[0]["name"]).to eq("script1.rb")
    end

    it "returns scripts filtered by target" do
      scripts = [
        {"name" => "INST/script1.rb", "modified_time" => Time.now.to_s}
      ]
      expect(Script).to receive(:all).with("DEFAULT", "INST").and_return(scripts)

      get :index, params: {scope: "DEFAULT", target: "INST"}

      expect(response).to have_http_status(:ok)
      json = JSON.parse(response.body)
      expect(json.length).to eq(1)
      expect(json[0]["name"]).to eq("INST/script1.rb")
    end

    it "handles authorization failure" do
      get :index

      expect(response).to have_http_status(:unauthorized)
    end
  end

  describe "delete_temp" do
    it "deletes temporary scripts" do
      deleted_files = ["temp/script1.rb", "temp/script2.rb"]
      expect(Script).to receive(:delete_temp).with("DEFAULT").and_return(deleted_files)

      post :delete_temp, params: {scope: "DEFAULT"}

      expect(response).to have_http_status(:ok)
      expect(JSON.parse(response.body).length).to eq(2)
    end

    it "handles authorization failure" do
      post :delete_temp

      expect(response).to have_http_status(:unauthorized)
    end
  end

  describe "create" do
    it "creates a script when none exist" do
      s3 = instance_double("Aws::S3::Client")
      # nil means no script exists
      allow(s3).to receive(:get_object).and_return(nil)
      # Expect to call put_object to store the new script
      expect(s3).to receive(:put_object)
      expect(s3).to receive(:wait_until)
      allow(Aws::S3::Client).to receive(:new).and_return(s3)

      post :create, params: {scope: "DEFAULT", name: "script.rb", text: "text"}
      expect(response).to have_http_status(:ok)
    end

    it "saves when text changes" do
      s3 = instance_double("Aws::S3::Client")
      # Simulate returning a file with 'new text'
      file = double("file")
      allow(file).to receive_message_chain(:body, read: "new text")
      expect(s3).to receive(:get_object).and_return(file)
      # Expect to call put_object to store the changed script
      expect(s3).to receive(:put_object)
      expect(s3).to receive(:wait_until)
      allow(Aws::S3::Client).to receive(:new).and_return(s3)

      post :create, params: {scope: "DEFAULT", name: "script.rb", text: "text"}
      expect(response).to have_http_status(:ok)
    end

    it "does not save when text is the same" do
      s3 = instance_double("Aws::S3::Client")
      # Simulate returning a file with identical 'text'
      file = double("file")
      allow(file).to receive_message_chain(:body, read: "text")
      expect(s3).to receive(:get_object).and_return(file)
      expect(s3).to_not receive(:put_object)
      allow(Aws::S3::Client).to receive(:new).and_return(s3)

      post :create, params: {scope: "DEFAULT", name: "script.rb", text: "text"}
      expect(response).to have_http_status(:ok)
    end

    it "does not pass params which aren't permitted" do
      expect(Script).to receive(:create) do |params|
        # Check that we don't pass extra params
        expect(params.keys).to eql(%w[text breakpoints scope name])
      end
      post :create, params: {scope: "DEFAULT", name: "script.rb", text: "text", breakpoints: [1], other: "nope"}
      expect(response).to have_http_status(:ok)
    end

    it "passes the selected plugin venv when analyzing a temporary Python suite" do
      name = "__TEMP__/suite.py"
      text = "class TestSuite(Suite):\n  pass\n"
      python_venv = "DEFAULT__demo__0"
      suites_data = '{"suites":[]}'
      allow(Script).to receive(:create)
      expect(Script).to receive(:process_suite).with(
        name, text, username: "anonymous", scope: "DEFAULT", python_venv: python_venv
      ).and_return([suites_data, "", true])

      post :create, params: {
        scope: "DEFAULT", name: name, text: text, pythonVenv: python_venv
      }

      expect(response).to have_http_status(:ok)
      expect(JSON.parse(response.body)["suites"]).to eq(suites_data)
    end

    context "with the script lifecycle feature enabled" do
      before(:each) do
        OpenC3::SettingModel.set({name: 'script_runner_lifecycle', data: true}, scope: 'DEFAULT')
        enable_lifecycle_store
      end

      # Approved scripts cannot be saved (overwritten)
      it "rejects saving an approved script" do
        Script.set_lifecycle("DEFAULT", "script.rb", "review", "anonymous", "")
        Script.set_lifecycle("DEFAULT", "script.rb", "approved", "anonymous", "")
        expect(Script).not_to receive(:create)

        post :create, params: {scope: "DEFAULT", name: "script.rb", text: "text"}

        expect(response).to have_http_status(:forbidden)
        json = JSON.parse(response.body)
        expect(json["message"]).to match(/approved/)
      end

      it "saves a script that is not approved" do
        s3 = instance_double("Aws::S3::Client")
        allow(s3).to receive(:get_object).and_return(nil)
        expect(s3).to receive(:put_object)
        expect(s3).to receive(:wait_until)
        allow(Aws::S3::Client).to receive(:new).and_return(s3)
        Script.set_lifecycle("DEFAULT", "script.rb", "review", "anonymous", "")

        post :create, params: {scope: "DEFAULT", name: "script.rb", text: "text"}

        expect(response).to have_http_status(:ok)
      end
    end

    it "does not check the lifecycle when the feature is disabled" do
      expect(Script).not_to receive(:lifecycle)
      expect(Script).to receive(:create)

      post :create, params: {scope: "DEFAULT", name: "script.rb", text: "text"}

      expect(response).to have_http_status(:ok)
    end
  end

  describe "SUITE_REGEX" do
    it "matches OpenC3 and bare suite classes but not legacy Cosmos:: suites" do
      expect("class MySuite < OpenC3::TestSuite").to match(ScriptsController::SUITE_REGEX)
      expect("class MySuite < Suite").to match(ScriptsController::SUITE_REGEX)
      expect("class MySuite < Cosmos::TestSuite").not_to match(ScriptsController::SUITE_REGEX)
    end
  end

  describe "plugin_python_venvs" do
    it "returns list of plugin venvs with .uv_managed and .venv" do
      allow(File).to receive(:directory?).with('/gems/plugin_venvs').and_return(true)
      allow(Dir).to receive(:glob).with('/gems/plugin_venvs/DEFAULT__*/').and_return(
        ['/gems/plugin_venvs/DEFAULT__demo/', '/gems/plugin_venvs/DEFAULT__other/']
      )
      # demo has both .uv_managed and .venv
      allow(File).to receive(:exist?).with('/gems/plugin_venvs/DEFAULT__demo/.uv_managed').and_return(true)
      allow(File).to receive(:directory?).with('/gems/plugin_venvs/DEFAULT__demo/.venv').and_return(true)
      # other has both .uv_managed and .venv
      allow(File).to receive(:exist?).with('/gems/plugin_venvs/DEFAULT__other/.uv_managed').and_return(true)
      allow(File).to receive(:directory?).with('/gems/plugin_venvs/DEFAULT__other/.venv').and_return(true)

      get :plugin_python_venvs, params: {scope: "DEFAULT"}

      expect(response).to have_http_status(:ok)
      json = JSON.parse(response.body)
      expect(json.length).to eq(2)
      expect(json[0]["name"]).to eq("DEFAULT__demo")
      expect(json[0]["venv"]).to eq("/gems/plugin_venvs/DEFAULT__demo/.venv")
      expect(json[1]["name"]).to eq("DEFAULT__other")
      expect(json[1]["venv"]).to eq("/gems/plugin_venvs/DEFAULT__other/.venv")
    end

    it "only globs venvs belonging to the requested scope" do
      allow(File).to receive(:directory?).with('/gems/plugin_venvs').and_return(true)
      # A venv owned by another scope is never even a glob candidate
      expect(Dir).to receive(:glob).with('/gems/plugin_venvs/OTHER__*/').and_return([])

      get :plugin_python_venvs, params: {scope: "OTHER"}

      expect(response).to have_http_status(:ok)
      expect(JSON.parse(response.body)).to eq([])
    end

    # Scope "DEFAULT_" is valid, and its venvs ("DEFAULT___demo") match the
    # "DEFAULT__*" glob too
    it "leaves out the venvs of a scope that ends in '_'" do
      allow(File).to receive(:directory?).with('/gems/plugin_venvs').and_return(true)
      allow(Dir).to receive(:glob).with('/gems/plugin_venvs/DEFAULT__*/').and_return(
        ['/gems/plugin_venvs/DEFAULT__demo/', '/gems/plugin_venvs/DEFAULT___demo/']
      )
      %w(DEFAULT__demo DEFAULT___demo).each do |name|
        allow(File).to receive(:exist?).with("/gems/plugin_venvs/#{name}/.uv_managed").and_return(true)
        allow(File).to receive(:directory?).with("/gems/plugin_venvs/#{name}/.venv").and_return(true)
      end

      get :plugin_python_venvs, params: { scope: "DEFAULT" }

      expect(response).to have_http_status(:ok)
      expect(JSON.parse(response.body).map { |venv| venv["name"] }).to eq(["DEFAULT__demo"])
    end

    it "returns empty array when plugin_venvs directory does not exist" do
      allow(File).to receive(:directory?).with('/gems/plugin_venvs').and_return(false)

      get :plugin_python_venvs, params: {scope: "DEFAULT"}

      expect(response).to have_http_status(:ok)
      json = JSON.parse(response.body)
      expect(json).to eq([])
    end

    it "skips plugin directories missing .uv_managed marker" do
      allow(File).to receive(:directory?).with('/gems/plugin_venvs').and_return(true)
      allow(Dir).to receive(:glob).with('/gems/plugin_venvs/DEFAULT__*/').and_return(
        ['/gems/plugin_venvs/DEFAULT__no_marker/']
      )
      # A partial venv: uvinstall created .venv but never finished
      allow(File).to receive(:directory?).with('/gems/plugin_venvs/DEFAULT__no_marker/.venv').and_return(true)
      allow(File).to receive(:exist?).with('/gems/plugin_venvs/DEFAULT__no_marker/.uv_managed').and_return(false)

      get :plugin_python_venvs, params: {scope: "DEFAULT"}

      expect(response).to have_http_status(:ok)
      json = JSON.parse(response.body)
      expect(json).to eq([])
    end

    it "skips plugin directories missing .venv subdirectory" do
      allow(File).to receive(:directory?).with('/gems/plugin_venvs').and_return(true)
      allow(Dir).to receive(:glob).with('/gems/plugin_venvs/DEFAULT__*/').and_return(
        ['/gems/plugin_venvs/DEFAULT__no_venv/']
      )
      allow(File).to receive(:exist?).with('/gems/plugin_venvs/DEFAULT__no_venv/.uv_managed').and_return(true)
      allow(File).to receive(:directory?).with('/gems/plugin_venvs/DEFAULT__no_venv/.venv').and_return(false)

      get :plugin_python_venvs, params: {scope: "DEFAULT"}

      expect(response).to have_http_status(:ok)
      json = JSON.parse(response.body)
      expect(json).to eq([])
    end

    it "returns 401 when unauthorized" do
      get :plugin_python_venvs

      expect(response).to have_http_status(:unauthorized)
    end
  end

  describe "run" do
    it "returns an ok response" do
      expect(Script).to receive(:run).with("DEFAULT", "INST/procedures/test.rb", nil, false, nil, "Anonymous", "anonymous", 1, nil, nil, interactive: true).and_return(1)
      post :run, params: {scope: "DEFAULT", name: "INST/procedures/test.rb"}
      expect(response).to have_http_status(:ok)
    end

    it "tells scripts started by a timeline or reaction that there's no user" do
      expect(Script).to receive(:run).with(any_args, interactive: false).twice.and_return(1)
      post :run, params: { scope: "DEFAULT", name: "INST/procedures/test.rb", timeline: "TL", id: 1 }, as: :json
      expect(response).to have_http_status(:ok)
      post :run, params: { scope: "DEFAULT", name: "INST/procedures/test.rb", reaction: "REACT1", id: 1 }, as: :json
      expect(response).to have_http_status(:ok)
    end

    it "returns a not found response with the script name when the script does not exist" do
      expect(Script).to receive(:run).with("DEFAULT", "INST/procedures/test.rb", nil, false, nil, "Anonymous", "anonymous", 1, nil, nil, interactive: true).and_return(nil)
      post :run, params: {scope: "DEFAULT", name: "INST/procedures/test.rb"}
      expect(response).to have_http_status(:not_found)
      expect(response.body).to include("INST/procedures/test.rb")
    end

    context "with the script lifecycle feature enabled" do
      before(:each) do
        OpenC3::SettingModel.set({name: 'script_runner_lifecycle', data: true}, scope: 'DEFAULT')
        enable_lifecycle_store
        allow(OpenC3::Logger).to receive(:info)
      end

      it "runs an approved script without checking script_edit" do
        Script.set_lifecycle("DEFAULT", "INST/procedures/test.rb", "review", "anonymous", "")
        Script.set_lifecycle("DEFAULT", "INST/procedures/test.rb", "approved", "anonymous", "")
        expect(Script).to receive(:run).and_return(1)

        post :run, params: {scope: "DEFAULT", name: "INST/procedures/test.rb"}

        expect(response).to have_http_status(:ok)
      end

      it "runs an unapproved script when the user has script_edit" do
        expect(Script).to receive(:run).and_return(1)

        post :run, params: {scope: "DEFAULT", name: "INST/procedures/test.rb"}

        expect(response).to have_http_status(:ok)
      end
    end

    it "does not check the lifecycle when the feature is disabled" do
      expect(Script).not_to receive(:lifecycle)
      expect(Script).to receive(:run).and_return(1)

      post :run, params: {scope: "DEFAULT", name: "INST/procedures/test.rb"}
      expect(response).to have_http_status(:ok)
    end

    it "passes the environment through to Script.run" do
      environment = [{"key" => "MYVAR", "value" => "foo"}]
      expect(Script).to receive(:run) do |*args|
        expect(args[4].map { |env| env.to_unsafe_h }).to eql(environment)
        1
      end
      post :run, params: {scope: "DEFAULT", name: "INST/procedures/test.rb", environment: environment}, as: :json
      expect(response).to have_http_status(:ok)
    end

    it "rejects environment names reserved by COSMOS" do
      expect(Script).not_to receive(:run)
      post :run, params: {scope: "DEFAULT", name: "INST/procedures/test.rb",
                          environment: [{"key" => "MYVAR", "value" => "foo"}, {"key" => "OPENC3_API_HOSTNAME", "value" => "other"}]}, as: :json
      expect(response).to have_http_status(:bad_request)
      expect(response.body).to include("'OPENC3_API_HOSTNAME' is reserved")
    end

    it "rejects an environment that isn't an array" do
      expect(Script).not_to receive(:run)
      post :run, params: {scope: "DEFAULT", name: "INST/procedures/test.rb", environment: {"OPENC3_API_HOSTNAME" => "other"}}, as: :json
      expect(response).to have_http_status(:bad_request)
    end

    it "rejects a blank environment that isn't an array" do
      expect(Script).not_to receive(:run)
      [false, " "].each do |environment|
        post :run, params: {scope: "DEFAULT", name: "INST/procedures/test.rb", environment: environment}, as: :json
        expect(response).to have_http_status(:bad_request)
      end
    end

    it "treats an empty environment array as no environment" do
      expect(Script).to receive(:run).with("DEFAULT", "INST/procedures/test.rb", nil, false, nil, "Anonymous", "anonymous", 1, nil, nil, interactive: true).and_return(1)
      post :run, params: {scope: "DEFAULT", name: "INST/procedures/test.rb", environment: []}, as: :json
      expect(response).to have_http_status(:ok)
    end

    it "passes a valid suiteRunner through to Script.run" do
      suite_runner = {"suite" => "MySuite", "group" => "MyGroup", "script" => "test_foo", "method" => "start"}
      expect(Script).to receive(:run).with("DEFAULT", "INST/procedures/test.rb", suite_runner, false, nil, "Anonymous", "anonymous", 1, nil, nil, interactive: true).and_return(1)
      post :run, params: {scope: "DEFAULT", name: "INST/procedures/test.rb", suiteRunner: suite_runner}
      expect(response).to have_http_status(:ok)
    end

    it "rejects a suiteRunner suite that isn't an identifier" do
      expect(Script).not_to receive(:run)
      post :run, params: {scope: "DEFAULT", name: "INST/procedures/test.rb",
                          suiteRunner: {"suite" => "MySuite) rescue nil; File.write('/tmp/x', 'y'); x=(1", "method" => "start"}}
      expect(response).to have_http_status(:bad_request)
      expect(response.body).to include("Invalid Suite name")
    end

    it "rejects a suiteRunner group that isn't an identifier" do
      expect(Script).not_to receive(:run)
      post :run, params: {scope: "DEFAULT", name: "INST/procedures/test.rb",
                          suiteRunner: {"suite" => "MySuite", "group" => "MyGroup) ; system('id') ; x=(1"}}
      expect(response).to have_http_status(:bad_request)
      expect(response.body).to include("Invalid Group name")
    end

    it "rejects a suiteRunner script that isn't an identifier" do
      expect(Script).not_to receive(:run)
      post :run, params: {scope: "DEFAULT", name: "INST/procedures/test.rb",
                          suiteRunner: {"suite" => "MySuite", "group" => "MyGroup", "script" => "test'); system('id'); ('"}}
      expect(response).to have_http_status(:bad_request)
      expect(response.body).to include("Invalid Script name")
    end

    it "rejects a suiteRunner method that isn't a SuiteRunner entry point" do
      expect(Script).not_to receive(:run)
      post :run, params: {scope: "DEFAULT", name: "INST/procedures/test.rb",
                          suiteRunner: {"suite" => "MySuite", "method" => "instance_eval"}}
      expect(response).to have_http_status(:bad_request)
      expect(response.body).to include("Invalid method")
    end

    it "passes pythonVenv parameter through to Script.run" do
      expect(Script).to receive(:run).with("DEFAULT", "INST/procedures/test.py", nil, false, nil, "Anonymous", "anonymous", 1, nil, "/gems/plugin_venvs/demo/.venv", interactive: true).and_return(1)
      post :run, params: {scope: "DEFAULT", name: "INST/procedures/test.py", pythonVenv: "/gems/plugin_venvs/demo/.venv"}
      expect(response).to have_http_status(:ok)
    end
  end

  describe "body" do
    it "returns script content when the script exists" do
      script_content = "puts 'Hello World'"
      breakpoints = [1, 5]

      expect(Script).to receive(:body).with("DEFAULT", "INST/procedures/test.rb").and_return(script_content)
      expect(Script).to receive(:locked?).with("DEFAULT", "INST/procedures/test.rb").and_return(false)
      # Opening a script must not lock it, only editing or running does
      expect(Script).not_to receive(:lock)
      expect(Script).not_to receive(:try_lock)
      expect(Script).to receive(:get_breakpoints).with("DEFAULT", "INST/procedures/test.rb").and_return(breakpoints)

      get :body, params: {scope: "DEFAULT", name: "INST/procedures/test.rb"}

      expect(response).to have_http_status(:ok)
      json = JSON.parse(response.body)
      expect(json["contents"]).to eq(script_content)
      expect(json["breakpoints"]).to eq(breakpoints)
      expect(json["locked"]).to eq(false)
    end

    it "reports the lock holder" do
      script_content = "puts 'Hello World'"
      breakpoints = [1, 5]

      expect(Script).to receive(:body).with("DEFAULT", "INST/procedures/test.rb").and_return(script_content)
      expect(Script).to receive(:locked?).with("DEFAULT", "INST/procedures/test.rb").and_return("editor_user")
      expect(Script).not_to receive(:lock)
      expect(Script).to receive(:get_breakpoints).with("DEFAULT", "INST/procedures/test.rb").and_return(breakpoints)

      get :body, params: {scope: "DEFAULT", name: "INST/procedures/test.rb"}

      expect(response).to have_http_status(:ok)
      json = JSON.parse(response.body)
      expect(json["contents"]).to eq(script_content)
      expect(json["locked"]).to eq("editor_user")
    end

    it "processes suite files correctly" do
      script_content = "class TestSuite < OpenC3::Suite\n  def test_method\n    puts 'test'\n  end\nend"
      breakpoints = []
      suites_data = "{\"suites\":[]}"

      expect(Script).to receive(:body).with("DEFAULT", "INST/procedures/test.rb").and_return(script_content)
      expect(Script).to receive(:locked?).with("DEFAULT", "INST/procedures/test.rb").and_return(false)
      expect(Script).to receive(:get_breakpoints).with("DEFAULT", "INST/procedures/test.rb").and_return(breakpoints)
      expect(Script).to receive(:process_suite).with("INST/procedures/test.rb", script_content, username: "anonymous", scope: "DEFAULT", python_venv: nil).and_return([suites_data, nil, true])

      get :body, params: {scope: "DEFAULT", name: "INST/procedures/test.rb"}

      expect(response).to have_http_status(:ok)
      json = JSON.parse(response.body)
      expect(json["contents"]).to eq(script_content)
      expect(json["suites"]).to eq(suites_data)
      expect(json["success"]).to eq(true)
    end

    it "processes Python suite files correctly" do
      script_content = "class TestSuite(Suite):\n  def test_method(self):\n    print('test')\n"
      breakpoints = []
      suites_data = "{\"suites\":[]}"

      expect(Script).to receive(:body).with("DEFAULT", "INST/procedures/test.py").and_return(script_content)
      expect(Script).to receive(:locked?).with("DEFAULT", "INST/procedures/test.py").and_return(false)
      expect(Script).to receive(:get_breakpoints).with("DEFAULT", "INST/procedures/test.py").and_return(breakpoints)
      expect(Script).to receive(:process_suite).with("INST/procedures/test.py", script_content, username: "anonymous", scope: "DEFAULT", python_venv: "DEFAULT__demo__0").and_return([suites_data, nil, true])

      get :body, params: {scope: "DEFAULT", name: "INST/procedures/test.py", pythonVenv: "DEFAULT__demo__0"}

      expect(response).to have_http_status(:ok)
      json = JSON.parse(response.body)
      expect(json["contents"]).to eq(script_content)
      expect(json["suites"]).to eq(suites_data)
      expect(json["success"]).to eq(true)
    end

    it "does not run suite analysis on files Suite Runner can't run" do
      # A screen or dashboard holding suite-looking text: suite analysis
      # requires the file, so anything but .rb / .py must never reach it, or a
      # non-script overlay writer becomes code execution
      # (GHSA-h8vr-r8jw-w3f3).
      script_content = "File.write('/tmp/pwned', 'x')\nclass EvilSuite < OpenC3::Suite\nend\n"
      ["INST/screens/evil.txt", "INST/dashboards/evil.txt", "INST/procedures/evil.RB.txt"].each do |name|
        expect(Script).to receive(:body).with("DEFAULT", name).and_return(script_content)
        expect(Script).to receive(:locked?).with("DEFAULT", name).and_return(false)
        expect(Script).to receive(:get_breakpoints).with("DEFAULT", name).and_return([])
        expect(Script).to_not receive(:process_suite)

        get :body, params: {scope: "DEFAULT", name: name}

        expect(response).to have_http_status(:ok)
        json = JSON.parse(response.body)
        expect(json["contents"]).to eq(script_content)
        expect(json).to_not have_key("suites")
      end
    end

    it "does not run suite analysis for a script_view user lacking script_run" do
      script_content = "class TestSuite < OpenC3::Suite\n  def test_method\n    puts 'test'\n  end\nend"
      breakpoints = []

      # Grant script_view (the endpoint tier) but deny script_run so suite analysis,
      # which executes the file, never runs for a read-only viewer.
      allow(controller).to receive(:authorize) do |args|
        raise OpenC3::ForbiddenError.new("script_run required") if args[:permission] == 'script_run'
        'authorized_user'
      end
      expect(Script).to receive(:body).with("DEFAULT", "INST/procedures/test.rb").and_return(script_content)
      expect(Script).to receive(:locked?).with("DEFAULT", "INST/procedures/test.rb").and_return(false)
      expect(Script).to receive(:get_breakpoints).with("DEFAULT", "INST/procedures/test.rb").and_return(breakpoints)
      expect(Script).to_not receive(:process_suite)

      get :body, params: {scope: "DEFAULT", name: "INST/procedures/test.rb"}

      expect(response).to have_http_status(:ok)
      json = JSON.parse(response.body)
      expect(json["contents"]).to eq(script_content)
      expect(json).to_not have_key("suites")
    end

    it "does not lock the script for a script_view user lacking script_edit" do
      script_content = "puts 'Hello World'"

      # A read-only viewer can open a script but must not take the edit lock,
      # or other users would see the script as locked by someone who can't edit it.
      allow(controller).to receive(:authorize) do |args|
        raise OpenC3::ForbiddenError.new("script_edit required") if args[:permission] == 'script_edit'

        'authorized_user'
      end
      expect(Script).to receive(:body).with("DEFAULT", "INST/procedures/test.rb").and_return(script_content)
      expect(Script).to receive(:locked?).with("DEFAULT", "INST/procedures/test.rb").and_return(false)
      expect(Script).not_to receive(:lock)
      expect(Script).to receive(:get_breakpoints).with("DEFAULT", "INST/procedures/test.rb").and_return([])

      get :body, params: { scope: "DEFAULT", name: "INST/procedures/test.rb" }

      expect(response).to have_http_status(:ok)
      json = JSON.parse(response.body)
      expect(json["contents"]).to eq(script_content)
      expect(json["locked"]).to eq(false)
    end

    it "reports the lock holder to a script_view user lacking script_edit" do
      allow(controller).to receive(:authorize) do |args|
        raise OpenC3::ForbiddenError.new("script_edit required") if args[:permission] == 'script_edit'

        'authorized_user'
      end
      expect(Script).to receive(:body).with("DEFAULT", "INST/procedures/test.rb").and_return("puts 'Hello World'")
      expect(Script).to receive(:locked?).with("DEFAULT", "INST/procedures/test.rb").and_return("editor_user")
      expect(Script).not_to receive(:lock)
      expect(Script).to receive(:get_breakpoints).with("DEFAULT", "INST/procedures/test.rb").and_return([])

      get :body, params: { scope: "DEFAULT", name: "INST/procedures/test.rb" }

      expect(response).to have_http_status(:ok)
      expect(JSON.parse(response.body)["locked"]).to eq("editor_user")
    end

    it "returns not found when script does not exist" do
      expect(Script).to receive(:body).with("DEFAULT", "INST/procedures/nonexistent.rb").and_return(nil)
      get :body, params: {scope: "DEFAULT", name: "INST/procedures/nonexistent.rb"}

      expect(response).to have_http_status(:not_found)
    end

    it "handles authorization failure" do
      get :body, params: {name: "INST/procedures/test.rb"}

      expect(response).to have_http_status(:unauthorized)
    end
  end

  describe "lock" do
    let(:name) { "INST/procedures/test.rb" }

    it "takes the lock from any holder without a lock_id" do
      # script_lock and other API clients
      expect(Script).to receive(:lock).with("DEFAULT", name, "anonymous", lock_id: nil)
      expect(Script).not_to receive(:try_lock)

      post :lock, params: { scope: "DEFAULT", name: name }

      expect(response).to have_http_status(:ok)
    end

    it "takes the lock for a Script Runner tab when no one else holds it" do
      expect(Script).to receive(:try_lock).with("DEFAULT", name, "anonymous", lock_id: "tab-1").and_return(true)
      expect(Script).not_to receive(:lock)

      post :lock, params: { scope: "DEFAULT", name: name, lock_id: "tab-1" }

      expect(response).to have_http_status(:ok)
    end

    it "returns a conflict naming the holder when someone else holds the lock" do
      expect(Script).to receive(:try_lock).with("DEFAULT", name, "anonymous", lock_id: "tab-1").and_return("editor_user")
      expect(Script).not_to receive(:lock)

      post :lock, params: { scope: "DEFAULT", name: name, lock_id: "tab-1" }

      expect(response).to have_http_status(:conflict)
      expect(JSON.parse(response.body)["locked_by"]).to eq("editor_user")
    end

    it "takes the lock from the holder when forced" do
      expect(Script).to receive(:lock).with("DEFAULT", name, "anonymous", lock_id: "tab-1")
      expect(Script).not_to receive(:try_lock)

      post :lock, params: { scope: "DEFAULT", name: name, lock_id: "tab-1", force: true }

      expect(response).to have_http_status(:ok)
    end

    it "does not take a lock someone else holds" do
      Script.lock("DEFAULT", name, "editor_user", lock_id: "tab-2")

      post :lock, params: { scope: "DEFAULT", name: name, lock_id: "tab-1" }

      expect(response).to have_http_status(:conflict)
      expect(Script.locked?("DEFAULT", name)).to eq("editor_user")
    end

    it "tells the scope's Script Runners who took the lock" do
      allow(Script).to receive(:try_lock).and_return(true)
      expect(ActionCable.server).to receive(:broadcast).with(
        "script-api:all-scripts-channel",
        { type: 'lock', filename: name, scope: "DEFAULT", locked_by: "anonymous", lock_id: "tab-1" }
      )

      post :lock, params: { scope: "DEFAULT", name: name, lock_id: "tab-1" }

      expect(response).to have_http_status(:ok)
    end

    it "tells the scope's Script Runners when a lock is forced" do
      allow(Script).to receive(:lock)
      expect(ActionCable.server).to receive(:broadcast).with(
        "script-api:all-scripts-channel",
        { type: 'lock', filename: name, scope: "DEFAULT", locked_by: "anonymous", lock_id: "tab-1" }
      )

      post :lock, params: { scope: "DEFAULT", name: name, lock_id: "tab-1", force: true }

      expect(response).to have_http_status(:ok)
    end

    it "still grants the lock when telling the Script Runners fails" do
      allow(Script).to receive(:try_lock).and_return(true)
      allow(ActionCable.server).to receive(:broadcast).and_raise(StandardError, "cable down")
      expect(OpenC3::Logger).to receive(:error).with(/cable down/, scope: "DEFAULT")

      post :lock, params: { scope: "DEFAULT", name: name, lock_id: "tab-1" }

      expect(response).to have_http_status(:ok)
    end

    it "tells no one when someone else holds the lock" do
      allow(Script).to receive(:try_lock).and_return("editor_user")
      expect(ActionCable.server).not_to receive(:broadcast)

      post :lock, params: { scope: "DEFAULT", name: name, lock_id: "tab-1" }

      expect(response).to have_http_status(:conflict)
    end

    it "returns the saved contents and breakpoints when they differ from the contents the tab has open" do
      # Someone saved the script, with a breakpoint, after this tab opened it
      allow(Script).to receive(:try_lock).and_return(true)
      expect(Script).to receive(:body).with("DEFAULT", name).and_return("puts 'saved'\n")
      expect(Script).to receive(:get_breakpoints).with("DEFAULT", name).and_return([1])

      post :lock, params: { scope: "DEFAULT", name: name, lock_id: "tab-1", contents: "puts 'opened'\n" }

      expect(response).to have_http_status(:ok)
      json = JSON.parse(response.body)
      expect(json["contents"]).to eq("puts 'saved'\n")
      expect(json["breakpoints"]).to eq([1])
    end

    it "returns no contents when the tab has the saved contents open" do
      allow(Script).to receive(:try_lock).and_return(true)
      # Script bodies come back from the bucket as binary
      expect(Script).to receive(:body).with("DEFAULT", name).and_return("puts 'é'\n".b)

      post :lock, params: { scope: "DEFAULT", name: name, lock_id: "tab-1", contents: "puts 'é'\n" }

      expect(response).to have_http_status(:ok)
      expect(response.body.strip).to be_empty
    end

    it "returns no contents for a script that hasn't been saved" do
      allow(Script).to receive(:try_lock).and_return(true)
      expect(Script).to receive(:body).with("DEFAULT", name).and_return(nil)

      post :lock, params: { scope: "DEFAULT", name: name, lock_id: "tab-1", contents: "puts 'new'\n" }

      expect(response).to have_http_status(:ok)
      expect(response.body.strip).to be_empty
    end

    it "does not read the script when no contents are sent" do
      allow(Script).to receive(:try_lock).and_return(true)
      expect(Script).not_to receive(:body)

      post :lock, params: { scope: "DEFAULT", name: name, lock_id: "tab-1" }

      expect(response).to have_http_status(:ok)
    end

    it "does not read the script when the lock is held by someone else" do
      allow(Script).to receive(:try_lock).and_return("editor_user")
      expect(Script).not_to receive(:body)

      post :lock, params: { scope: "DEFAULT", name: name, lock_id: "tab-1", contents: "puts 'opened'\n" }

      expect(response).to have_http_status(:conflict)
    end

    it "rejects an invalid lock_id" do
      expect(Script).not_to receive(:lock)
      expect(Script).not_to receive(:try_lock)

      post :lock, params: { scope: "DEFAULT", name: name, lock_id: "not a lock id!" }

      expect(response).to have_http_status(:bad_request)
    end

    it "handles authorization failure" do
      post :lock, params: { name: name }

      expect(response).to have_http_status(:unauthorized)
    end
  end

  describe "unlock" do
    let(:name) { "INST/procedures/test.rb" }

    it "releases the lock held by the user" do
      Script.lock("DEFAULT", name, "anonymous")

      post :unlock, params: { scope: "DEFAULT", name: name }

      expect(response).to have_http_status(:ok)
      expect(Script.locked?("DEFAULT", name)).to be false
    end

    it "tells the scope's Script Runners the lock was released" do
      Script.lock("DEFAULT", name, "anonymous", lock_id: "tab-1")
      expect(ActionCable.server).to receive(:broadcast).with(
        "script-api:all-scripts-channel",
        { type: 'unlock', filename: name, scope: "DEFAULT", locked_by: nil, lock_id: nil }
      )

      post :unlock, params: { scope: "DEFAULT", name: name, lock_id: "tab-1" }

      expect(response).to have_http_status(:ok)
    end

    it "tells no one when it doesn't release the lock" do
      Script.lock("DEFAULT", name, "anonymous", lock_id: "tab-2")
      expect(ActionCable.server).not_to receive(:broadcast)

      post :unlock, params: { scope: "DEFAULT", name: name, lock_id: "tab-1" }

      expect(response).to have_http_status(:ok)
    end

    it "releases the lock held by the Script Runner tab" do
      Script.lock("DEFAULT", name, "anonymous", lock_id: "tab-1")

      post :unlock, params: { scope: "DEFAULT", name: name, lock_id: "tab-1" }

      expect(response).to have_http_status(:ok)
      expect(Script.locked?("DEFAULT", name)).to be false
    end

    it "does not release a lock held by another tab of the same user" do
      # COSMOS Core users all share one username, so closing a script in one
      # browser must not release the lock someone is editing under in another
      Script.lock("DEFAULT", name, "anonymous", lock_id: "tab-2")

      post :unlock, params: { scope: "DEFAULT", name: name, lock_id: "tab-1" }

      expect(response).to have_http_status(:ok)
      expect(Script.locked?("DEFAULT", name)).to eq("anonymous")
    end

    it "does not unlock a script locked by another user" do
      Script.lock("DEFAULT", name, "another_user")

      post :unlock, params: { scope: "DEFAULT", name: name }

      expect(response).to have_http_status(:ok)
      expect(Script.locked?("DEFAULT", name)).to eq("another_user")
    end

    it "rejects an invalid lock_id" do
      expect(Script).not_to receive(:unlock)

      post :unlock, params: { scope: "DEFAULT", name: name, lock_id: "x" * 65 }

      expect(response).to have_http_status(:bad_request)
    end

    it "handles authorization failure" do
      post :unlock, params: { name: name }

      expect(response).to have_http_status(:unauthorized)
    end
  end

  describe "set_lifecycle" do
    before(:each) do
      allow(OpenC3::Logger).to receive(:info)
      OpenC3::SettingModel.set({name: 'script_runner_lifecycle', data: true}, scope: 'DEFAULT')
      enable_lifecycle_store
    end

    it "moves a script from development to review and records the history" do
      post :set_lifecycle, params: {scope: "DEFAULT", name: "INST/procedures/test.rb", state: "review", comment: "ready"}

      expect(response).to have_http_status(:ok)
      json = JSON.parse(response.body)
      expect(json["state"]).to eq("review")
      expect(json["history"].length).to eq(1)
      expect(json["history"][0]["from"]).to eq("development")
      expect(json["history"][0]["to"]).to eq("review")
      expect(json["history"][0]["user"]).to eq("anonymous")
      expect(json["history"][0]["comment"]).to eq("ready")
      expect(json["history"][0]["time"]).to_not be_nil

      # Verify the state was persisted
      get :lifecycle, params: {scope: "DEFAULT", name: "INST/procedures/test.rb"}
      json = JSON.parse(response.body)
      expect(json["state"]).to eq("review")
      expect(json["history"].length).to eq(1)
    end

    it "moves a script through review to approved" do
      post :set_lifecycle, params: {scope: "DEFAULT", name: "INST/procedures/test.rb", state: "review", comment: "ready"}
      expect(response).to have_http_status(:ok)
      post :set_lifecycle, params: {scope: "DEFAULT", name: "INST/procedures/test.rb", state: "approved", comment: "looks good"}
      expect(response).to have_http_status(:ok)

      json = JSON.parse(response.body)
      expect(json["state"]).to eq("approved")
      expect(json["history"].length).to eq(2)
      expect(json["history"][1]["from"]).to eq("review")
      expect(json["history"][1]["to"]).to eq("approved")
    end

    it "rejects an invalid state" do
      post :set_lifecycle, params: {scope: "DEFAULT", name: "INST/procedures/test.rb", state: "bogus", comment: ""}

      expect(response).to have_http_status(:bad_request)
      json = JSON.parse(response.body)
      expect(json["message"]).to match(/Invalid lifecycle state: bogus/)

      # Verify nothing was stored
      get :lifecycle, params: {scope: "DEFAULT", name: "INST/procedures/test.rb"}
      expect(JSON.parse(response.body)["state"]).to eq("development")
    end

    it "rejects a comment over the maximum length" do
      post :set_lifecycle, params: {scope: "DEFAULT", name: "INST/procedures/test.rb", state: "review", comment: "a" * 1001}

      expect(response).to have_http_status(:bad_request)
      json = JSON.parse(response.body)
      expect(json["message"]).to match(/1000 characters or less/)
    end

    it "rejects an invalid transition" do
      # Scripts start in development so moving to development is invalid
      post :set_lifecycle, params: {scope: "DEFAULT", name: "INST/procedures/test.rb", state: "development", comment: ""}

      expect(response).to have_http_status(:bad_request)
      json = JSON.parse(response.body)
      expect(json["message"]).to match(/Cannot move script from development to development/)
    end

    it "moves an approved script back to development" do
      post :set_lifecycle, params: {scope: "DEFAULT", name: "INST/procedures/test.rb", state: "review", comment: ""}
      post :set_lifecycle, params: {scope: "DEFAULT", name: "INST/procedures/test.rb", state: "approved", comment: ""}
      post :set_lifecycle, params: {scope: "DEFAULT", name: "INST/procedures/test.rb", state: "development", comment: "needs rework"}

      expect(response).to have_http_status(:ok)
      json = JSON.parse(response.body)
      expect(json["state"]).to eq("development")
      expect(json["history"].length).to eq(3)
      expect(json["history"][2]["from"]).to eq("approved")
      expect(json["history"][2]["to"]).to eq("development")
    end

    it "handles exceptions" do
      expect(Script).to receive(:lifecycle).with("DEFAULT", "INST/procedures/test.rb").and_raise("Lifecycle failed")
      allow_any_instance_of(ScriptsController).to receive(:log_error)

      post :set_lifecycle, params: {scope: "DEFAULT", name: "INST/procedures/test.rb", state: "review", comment: ""}

      expect(response).to have_http_status(500)
      json = JSON.parse(response.body)
      expect(json["status"]).to eq("error")
      expect(json["message"]).to eq("Lifecycle failed")
    end

    it "denies moving to approved without the script_approver permission" do
      # Get the script into review first (script_edit is enough for that).
      Script.set_lifecycle("DEFAULT", "INST/procedures/test.rb", "review", "anonymous", "")

      # Grant every permission except script_approver.
      allow(controller).to receive(:authorize) do |args|
        raise OpenC3::ForbiddenError.new("script_approver required") if args[:permission] == 'script_approver'
        'authorized_user'
      end

      post :set_lifecycle, params: {scope: "DEFAULT", name: "INST/procedures/test.rb", state: "approved", comment: "looks good"}

      expect(response).to have_http_status(:forbidden)
      # The transition was rejected: state stays in review.
      expect(FakeVersionStore.lifecycle(scope: "DEFAULT", name: "INST/procedures/test.rb")["state"]).to eq("review")
    end

    it "denies moving an approved script back without the script_approver permission" do
      Script.set_lifecycle("DEFAULT", "INST/procedures/test.rb", "review", "anonymous", "")
      Script.set_lifecycle("DEFAULT", "INST/procedures/test.rb", "approved", "anonymous", "")

      allow(controller).to receive(:authorize) do |args|
        raise OpenC3::ForbiddenError.new("script_approver required") if args[:permission] == 'script_approver'
        'authorized_user'
      end

      post :set_lifecycle, params: {scope: "DEFAULT", name: "INST/procedures/test.rb", state: "review", comment: "rework"}

      expect(response).to have_http_status(:forbidden)
      expect(FakeVersionStore.lifecycle(scope: "DEFAULT", name: "INST/procedures/test.rb")["state"]).to eq("approved")
    end

    it "renders an error when the store returns nil" do
      # The Enterprise store swallows backend failures and returns nil; the
      # controller must not render `json: nil` (crashes the dialog).
      expect(Script).to receive(:set_lifecycle).and_return(nil)

      post :set_lifecycle, params: {scope: "DEFAULT", name: "INST/procedures/test.rb", state: "review", comment: ""}

      expect(response).to have_http_status(500)
      json = JSON.parse(response.body)
      expect(json["status"]).to eq("error")
      expect(json["message"]).to match(/Failed to change lifecycle/)
    end

    it "returns an error when the lifecycle feature is disabled" do
      # A request that reaches here with the feature off is a manual API call
      # (the UI hides lifecycle), so it is rejected rather than writing commits.
      OpenC3::SettingModel.set({name: 'script_runner_lifecycle', data: false}, scope: 'DEFAULT')

      post :set_lifecycle, params: {scope: "DEFAULT", name: "INST/procedures/test.rb", state: "review", comment: ""}

      expect(response).to have_http_status(:bad_request)
      expect(JSON.parse(response.body)["message"]).to match(/not enabled/)
    end

    it "returns an error from GET lifecycle when the feature is disabled" do
      OpenC3::SettingModel.set({name: 'script_runner_lifecycle', data: false}, scope: 'DEFAULT')

      get :lifecycle, params: {scope: "DEFAULT", name: "INST/procedures/test.rb"}

      expect(response).to have_http_status(:bad_request)
      expect(JSON.parse(response.body)["message"]).to match(/not enabled/)
    end

    it "handles authorization failure" do
      post :set_lifecycle, params: {name: "INST/procedures/test.rb", state: "review"}

      expect(response).to have_http_status(:unauthorized)
    end
  end

  describe "destroy" do
    it "destroys a script" do
      expect(Script).to receive(:destroy).with("DEFAULT", "INST/procedures/test.rb")
      allow(OpenC3::Logger).to receive(:info)

      delete :destroy, params: {scope: "DEFAULT", name: "INST/procedures/test.rb"}

      expect(response).to have_http_status(:ok)
    end

    it "tells the scope's Script Runners the deleted script's lock is gone" do
      allow(Script).to receive(:destroy)
      allow(OpenC3::Logger).to receive(:info)
      expect(ActionCable.server).to receive(:broadcast).with(
        "script-api:all-scripts-channel",
        { type: 'unlock', filename: "INST/procedures/test.rb", scope: "DEFAULT", locked_by: nil, lock_id: nil }
      )

      delete :destroy, params: { scope: "DEFAULT", name: "INST/procedures/test.rb" }

      expect(response).to have_http_status(:ok)
    end

    it "handles exceptions" do
      expect(Script).to receive(:destroy).with("DEFAULT", "INST/procedures/test.rb").and_raise("Destruction failed")
      allow_any_instance_of(ScriptsController).to receive(:log_error)

      delete :destroy, params: {scope: "DEFAULT", name: "INST/procedures/test.rb"}

      expect(response).to have_http_status(500)
      json = JSON.parse(response.body)
      expect(json["status"]).to eq("error")
      expect(json["message"]).to eq("Destruction failed")
    end

    it "handles authorization failure" do
      delete :destroy, params: {name: "INST/procedures/test.rb"}

      expect(response).to have_http_status(:unauthorized)
    end

    it "rejects destroying an approved script when the lifecycle feature is enabled" do
      OpenC3::SettingModel.set({name: 'script_runner_lifecycle', data: true}, scope: 'DEFAULT')
      enable_lifecycle_store
      Script.set_lifecycle("DEFAULT", "INST/procedures/test.rb", "review", "anonymous", "")
      Script.set_lifecycle("DEFAULT", "INST/procedures/test.rb", "approved", "anonymous", "")
      expect(Script).not_to receive(:destroy)

      delete :destroy, params: {scope: "DEFAULT", name: "INST/procedures/test.rb"}

      expect(response).to have_http_status(:forbidden)
      json = JSON.parse(response.body)
      expect(json["message"]).to match(/approved/)
    end
  end

  describe "delete_all_breakpoints" do
    it "deletes all breakpoints" do
      # Need to mock OpenC3::Store directly
      mock_redis
      expect_any_instance_of(OpenC3::Store).to receive(:method_missing).with(:del, "DEFAULT__script-breakpoints")

      post :delete_all_breakpoints, params: {scope: "DEFAULT"}

      expect(response).to have_http_status(:ok)
    end

    it "handles authorization failure" do
      post :delete_all_breakpoints

      expect(response).to have_http_status(:unauthorized)
    end
  end

  describe "syntax" do
    it "checks Ruby syntax successfully" do
      valid_script = "puts 'Hello World'"

      expect(Script).to receive(:syntax).with("script.rb", valid_script).and_return({
        "title" => "Syntax Check Successful",
        "description" => ["Syntax OK"]
      })

      post :syntax, params: {name: "script.rb", scope: "DEFAULT"}, body: valid_script

      expect(response).to have_http_status(:ok)
      json = JSON.parse(response.body)
      expect(json["title"]).to eq("Syntax Check Successful")
    end

    it "reports Ruby syntax errors" do
      invalid_script = "puts 'Hello World"

      expect(Script).to receive(:syntax).with("script.rb", invalid_script).and_return({
        "title" => "Syntax Check Failed",
        "description" => ["2: syntax error, unexpected end-of-input"]
      })

      post :syntax, params: {name: "script.rb", scope: "DEFAULT"}, body: invalid_script

      expect(response).to have_http_status(:ok)
      json = JSON.parse(response.body)
      expect(json["title"]).to eq("Syntax Check Failed")
    end

    it "handles authorization failure" do
      post :syntax, params: {name: "INST/procedures/script.rb"}

      expect(response).to have_http_status(:unauthorized)
    end
  end

  describe "instrumented" do
    it "returns instrumented script" do
      script = "puts 'Hello World'"
      instrumented_result = {
        "title" => "Instrumented Script",
        "description" => "[\"instrumented code here\"]"
      }

      expect(Script).to receive(:instrumented).with("script.rb", script).and_return(instrumented_result)

      post :instrumented, params: {name: "script.rb", scope: "DEFAULT"}, body: script

      expect(response).to have_http_status(:ok)
      json = JSON.parse(response.body)
      expect(json["title"]).to eq("Instrumented Script")
    end

    it "handles authorization failure" do
      post :instrumented, params: {name: "script.rb"}

      expect(response).to have_http_status(:unauthorized)
    end
  end

  # Script.all lists every target file with no path matchers, so the Script Runner
  # editor can address targets_modified/<TARGET>/cmd_tlm/..., which PacketConfig
  # evaluates as code (GENERIC_*_CONVERSION eval) in the decom microservices.
  # Writing that overlay must require admin, not just script_edit.
  describe "cmd_tlm overlay gate" do
    context "when the caller is non-admin (script_edit but not admin)" do
      before do
        allow(controller).to receive(:authorization).with('script_edit').and_return(true)
        allow(controller).to receive(:authorization).with('admin').and_return(false)
      end

      it "blocks create into the cmd_tlm overlay" do
        expect(Script).not_to receive(:create)

        post :create, params: {scope: "DEFAULT", name: "INST/cmd_tlm/poc.txt", text: "TELEMETRY INST POC BIG_ENDIAN"}
      end

      it "blocks destroy of the cmd_tlm overlay" do
        expect(Script).not_to receive(:destroy)

        delete :destroy, params: {scope: "DEFAULT", name: "INST/cmd_tlm/tlm.txt"}
      end

      it "blocks create into the tables/config overlay" do
        expect(Script).not_to receive(:create)

        post :create, params: {scope: "DEFAULT", name: "INST/tables/config/table_def.txt", text: "TABLE x BIG_ENDIAN KEY_VALUE"}
      end

      it "blocks non-canonical names that normalize into the cmd_tlm overlay" do
        expect(Script).not_to receive(:create)

        post :create, params: {scope: "DEFAULT", name: "INST//cmd_tlm/poc.txt", text: "text"}
      end

      it "still allows procedures, screens, and temp writes" do
        expect(Script).to receive(:create)
        allow(OpenC3::Logger).to receive(:info)

        post :create, params: {scope: "DEFAULT", name: "INST/procedures/ok.rb", text: "text"}
        expect(response).to have_http_status(:ok)
      end
    end

    context "when the caller is admin" do
      before do
        allow(controller).to receive(:authorization).with('script_edit').and_return(true)
        allow(controller).to receive(:authorization).with('admin').and_return(true)
      end

      it "allows create into the cmd_tlm overlay" do
        expect(Script).to receive(:create)
        allow(OpenC3::Logger).to receive(:info)

        post :create, params: {scope: "DEFAULT", name: "INST/cmd_tlm/tlm.txt", text: "TELEMETRY INST POC BIG_ENDIAN"}
        expect(response).to have_http_status(:ok)
      end

      it "allows create into the tables/config overlay" do
        expect(Script).to receive(:create)
        allow(OpenC3::Logger).to receive(:info)

        post :create, params: {scope: "DEFAULT", name: "INST/tables/config/table_def.txt", text: "TABLE x BIG_ENDIAN KEY_VALUE"}
        expect(response).to have_http_status(:ok)
      end

      it "allows destroy of the cmd_tlm overlay" do
        expect(Script).to receive(:destroy).with("DEFAULT", "INST/cmd_tlm/tlm.txt")
        allow(OpenC3::Logger).to receive(:info)

        delete :destroy, params: {scope: "DEFAULT", name: "INST/cmd_tlm/tlm.txt"}
        expect(response).to have_http_status(:ok)
      end
    end
  end
end
