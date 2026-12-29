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
require "tempfile"

RSpec.describe PluginsController, type: :controller do
  before(:each) do
    allow(OpenC3::Logger).to receive(:info)
    allow(OpenC3::Logger).to receive(:error)
  end

  describe "GET index" do
    it "returns list of installed plugins" do
      allow(OpenC3::PluginModel).to receive(:names).and_return(["PLUGIN1", "PLUGIN2"])

      get :index, params: {scope: "DEFAULT"}
      expect(response).to have_http_status(:ok)
      json = JSON.parse(response.body)
      expect(json).to eq(["PLUGIN1", "PLUGIN2"])
    end

    context "with exclude_default" do
      before(:each) do
        allow(OpenC3::PluginModel).to receive(:names).and_return(
          ["openc3-cosmos-tool-admin-1.0.0.gem__20260101000000",
           "openc3-cosmos-demo-1.0.0.gem__20260101000000",
           "openc3-cosmos-tool-newtool-1.0.0.gem__20260101000000"]
        )
      end

      it "omits the default plugins when true" do
        get :index, params: {scope: "DEFAULT", exclude_default: "true"}
        expect(response).to have_http_status(:ok)
        expect(JSON.parse(response.body)).to eq(
          ["openc3-cosmos-demo-1.0.0.gem__20260101000000",
           "openc3-cosmos-tool-newtool-1.0.0.gem__20260101000000"]
        )
      end

      it "returns all plugins when false" do
        get :index, params: {scope: "DEFAULT", exclude_default: "false"}
        expect(response).to have_http_status(:ok)
        expect(JSON.parse(response.body).length).to eq(3)
      end

      it "rejects any other value" do
        get :index, params: {scope: "DEFAULT", exclude_default: "yes"}
        expect(response).to have_http_status(:bad_request)
        expect(JSON.parse(response.body)["message"]).to eq("Invalid exclude_default: yes")
      end
    end

    it "returns nothing without authorization" do
      get :index
      expect(response).to have_http_status(:unauthorized)
    end

    it "handles errors during index" do
      allow(OpenC3::PluginModel).to receive(:names).and_raise(StandardError.new("Database error"))

      get :index, params: {scope: "DEFAULT"}
      expect(response).to have_http_status(:internal_server_error)
      json = JSON.parse(response.body)
      expect(json["status"]).to eq("error")
      expect(json["message"]).to eq("Database error")
    end
  end

  describe "GET show" do
    it "returns a specific plugin" do
      plugin_data = {"name" => "TEST_PLUGIN", "version" => "1.0.0"}
      allow(OpenC3::PluginModel).to receive(:get).and_return(plugin_data)

      get :show, params: {id: "TEST_PLUGIN", scope: "DEFAULT"}
      expect(response).to have_http_status(:ok)
      json = JSON.parse(response.body)
      expect(json).to eq(plugin_data)
    end

    it "returns all plugins when id is 'all'" do
      plugins_data = {
        "PLUGIN1" => {"name" => "PLUGIN1"},
        "PLUGIN2" => {"name" => "PLUGIN2"}
      }
      allow(OpenC3::PluginModel).to receive(:all).and_return(plugins_data)
      allow(OpenC3::PluginStoreModel).to receive(:all).and_return([].to_json)

      get :show, params: {id: "all", scope: "DEFAULT"}
      expect(response).to have_http_status(:ok)
      json = JSON.parse(response.body)
      expect(json).to eq(plugins_data)
    end

    it "flags default plugins when id is 'all'" do
      plugins_data = {
        "openc3-cosmos-tool-admin-1.0.0.gem__20260101000000" => {"name" => "openc3-cosmos-tool-admin-1.0.0.gem__20260101000000"},
        "openc3-tool-base-1.0.0.gem__20260101000000" => {"name" => "openc3-tool-base-1.0.0.gem__20260101000000"},
        "openc3-cosmos-demo-1.0.0.gem__20260101000000" => {"name" => "openc3-cosmos-demo-1.0.0.gem__20260101000000"},
        "openc3-cosmos-tool-newtool-1.0.0.gem__20260101000000" => {"name" => "openc3-cosmos-tool-newtool-1.0.0.gem__20260101000000"},
      }
      allow(OpenC3::PluginModel).to receive(:all).and_return(plugins_data)
      allow(OpenC3::PluginStoreModel).to receive(:all).and_return([].to_json)

      get :show, params: {id: "all", scope: "DEFAULT"}
      expect(response).to have_http_status(:ok)
      json = JSON.parse(response.body)
      expect(json.transform_values { |plugin| plugin["default"] }).to eq(
        "openc3-cosmos-tool-admin-1.0.0.gem__20260101000000" => true,
        "openc3-tool-base-1.0.0.gem__20260101000000" => true,
        "openc3-cosmos-demo-1.0.0.gem__20260101000000" => false,
        "openc3-cosmos-tool-newtool-1.0.0.gem__20260101000000" => false,
      )
    end

    # The edit dialog loads the plugin from here and sends its Store link back
    context "with a plugin installed from the Store" do
      let(:plugin) { { "name" => "TEST_PLUGIN", "store_plugin_id" => 65, "store_version_id" => 90 } }

      before(:each) do
        allow(OpenC3::PluginModel).to receive(:get).and_return(plugin)
        allow(OpenC3::PluginModel).to receive(:all).and_return({ "TEST_PLUGIN" => plugin })
      end

      it "returns the Store link with the details of the installed version" do
        store = [{ "id" => 65, "current_version_id" => 91, "versions" => [{ "id" => 90, "version" => "1.0.0" }, { "id" => 91, "version" => "2.0.0" }] }]
        allow(OpenC3::PluginStoreModel).to receive(:all).and_return(store.to_json)

        get :show, params: { id: "TEST_PLUGIN", scope: "DEFAULT" }
        expect(response).to have_http_status(:ok)
        expect(JSON.parse(response.body)).to include("store_plugin_id" => 65, "store_version_id" => 90, "version" => "1.0.0")
      end

      it "returns the plugin when the Store couldn't be reached" do
        allow(OpenC3::PluginStoreModel).to receive(:all).and_return({ "title" => "Plugin Store Error", "error" => true }.to_json)

        get :show, params: { id: "TEST_PLUGIN", scope: "DEFAULT" }
        expect(response).to have_http_status(:ok)
        expect(JSON.parse(response.body)).to eq("name" => "TEST_PLUGIN", "store_plugin_id" => 65, "store_version_id" => 90)
      end

      it "returns plugins that are no longer in the Store" do
        allow(OpenC3::PluginStoreModel).to receive(:all).and_return([].to_json)

        get :show, params: { id: "TEST_PLUGIN", scope: "DEFAULT" }
        expect(response).to have_http_status(:ok)
        expect(JSON.parse(response.body)).to eq("name" => "TEST_PLUGIN", "store_plugin_id" => 65, "store_version_id" => 90)

        get :show, params: { id: "all", scope: "DEFAULT" }
        expect(response).to have_http_status(:ok)
        expect(JSON.parse(response.body)["TEST_PLUGIN"]).to include("store_plugin_id" => 65, "store_version_id" => 90)
      end

      it "returns plugins when the Store data isn't JSON" do
        allow(OpenC3::PluginStoreModel).to receive(:all).and_return("<html>Sign in</html>")

        get :show, params: { id: "TEST_PLUGIN", scope: "DEFAULT" }
        expect(response).to have_http_status(:ok)
        expect(JSON.parse(response.body)).to eq("name" => "TEST_PLUGIN", "store_plugin_id" => 65, "store_version_id" => 90)

        get :show, params: { id: "all", scope: "DEFAULT" }
        expect(response).to have_http_status(:ok)
        expect(JSON.parse(response.body)["TEST_PLUGIN"]).to include("store_plugin_id" => 65, "store_version_id" => 90)
      end
    end

    it "returns nothing without authorization" do
      get :show, params: {id: "TEST_PLUGIN"}
      expect(response).to have_http_status(:unauthorized)
    end

    it "handles errors during show" do
      allow(OpenC3::PluginModel).to receive(:get).and_raise(StandardError.new("Plugin not found"))

      get :show, params: {id: "TEST_PLUGIN", scope: "DEFAULT"}
      expect(response).to have_http_status(:internal_server_error)
      json = JSON.parse(response.body)
      expect(json["status"]).to eq("error")
      expect(json["message"]).to eq("Plugin not found")
    end
  end

  describe "POST modified_diff" do
    it "returns the list of modified files that differ from the plugin" do
      allow(OpenC3::PluginModel).to receive(:modified_diff)
        .with({"name" => "x"}, scope: "DEFAULT").and_return(["INST/screen.txt"])

      post :modified_diff, params: {scope: "DEFAULT", plugin_hash: '{"name":"x"}'}
      expect(response).to have_http_status(:ok)
      json = JSON.parse(response.body)
      expect(json["files"]).to eq(["INST/screen.txt"])
    end

    it "returns internal_server_error when the diff fails" do
      allow(OpenC3::PluginModel).to receive(:modified_diff).and_raise("boom")

      post :modified_diff, params: {scope: "DEFAULT", plugin_hash: '{"name":"x"}'}
      expect(response).to have_http_status(:internal_server_error)
      json = JSON.parse(response.body)
      expect(json["message"]).to eq("boom")
    end

    it "returns bad_request on invalid plugin_hash JSON" do
      post :modified_diff, params: {scope: "DEFAULT", plugin_hash: "not json"}
      expect(response).to have_http_status(:bad_request)
      json = JSON.parse(response.body)
      expect(json["status"]).to eq("error")
    end

    it "returns nothing without authorization" do
      post :modified_diff, params: {plugin_hash: "{}"}
      expect(response).to have_http_status(:unauthorized)
    end
  end

  describe "POST preview" do
    it "returns the rendered plugin.txt" do
      plugin_hash = {"variables" => {"folder" => {"value" => "INST"}}, "plugin_txt_lines" => ["VARIABLE folder X", "TARGET <%= folder %> <%= folder %>"]}
      expect(OpenC3::PluginModel).to receive(:preview).with(plugin_hash, scope: "DEFAULT").and_return({"plugin_txt" => "TARGET INST INST"})
      post :preview, params: {scope: "DEFAULT", plugin_hash: JSON.generate(plugin_hash)}
      expect(response).to have_http_status(:ok)
      expect(JSON.parse(response.body)).to eq({"plugin_txt" => "TARGET INST INST"})
    end

    it "returns ERB errors" do
      allow(OpenC3::PluginModel).to receive(:preview).and_return({"error" => "ERB error at line 1: bad"})
      post :preview, params: {scope: "DEFAULT", plugin_hash: JSON.generate({"variables" => {}, "plugin_txt_lines" => []})}
      expect(response).to have_http_status(:ok)
      expect(JSON.parse(response.body)["error"]).to match(/ERB error at line 1/)
    end

    it "returns bad_request on invalid plugin_hash JSON" do
      post :preview, params: {scope: "DEFAULT", plugin_hash: "not json"}
      expect(response).to have_http_status(:bad_request)
    end

    it "returns nothing without authorization" do
      post :preview, params: {plugin_hash: "{}"}
      expect(response).to have_http_status(:unauthorized)
    end
  end

  describe "POST validate" do
    it "returns the validation result" do
      allow(OpenC3::PluginModel).to receive(:validate)
        .with({"name" => "x"}, scope: "DEFAULT").and_return({"valid" => false, "error" => "plugin.txt:2: bad"})
      post :validate, params: {scope: "DEFAULT", plugin_hash: '{"name":"x"}'}
      expect(response).to have_http_status(:ok)
      expect(JSON.parse(response.body)).to eq({"valid" => false, "error" => "plugin.txt:2: bad"})
    end

    it "returns internal_server_error when validation can't run" do
      allow(OpenC3::PluginModel).to receive(:validate).and_raise("boom")
      post :validate, params: {scope: "DEFAULT", plugin_hash: '{"name":"x"}'}
      expect(response).to have_http_status(:internal_server_error)
      expect(JSON.parse(response.body)["message"]).to eq("boom")
    end

    it "returns bad_request on invalid plugin_hash JSON" do
      post :validate, params: {scope: "DEFAULT", plugin_hash: "not json"}
      expect(response).to have_http_status(:bad_request)
    end

    it "returns nothing without authorization" do
      post :validate, params: {plugin_hash: "{}"}
      expect(response).to have_http_status(:unauthorized)
    end
  end

  describe "POST upload_file" do
    before(:each) do
      @file = Tempfile.new(["icd", ".csv"])
      @file.write("a,b")
      @file.rewind
      @upload = fixture_file_upload(@file.path, "text/csv")
      allow(@upload).to receive(:original_filename).and_return("icd.csv")
    end

    it "stores the file and returns the variable value" do
      expect(OpenC3::PluginModel).to receive(:store_upload) do |path, filename, scope:|
        expect(File.read(path)).to eql "a,b"
        expect(filename).to end_with ".csv"
        expect(scope).to eql "DEFAULT"
        "0f1e2d3c-aaaa-bbbb-cccc-000000000001/icd.csv"
      end
      post :upload_file, params: {scope: "DEFAULT", file: @upload}
      expect(response).to have_http_status(:ok)
      expect(JSON.parse(response.body)).to eq({"value" => "0f1e2d3c-aaaa-bbbb-cccc-000000000001/icd.csv"})
    end

    it "rejects a missing or too large file" do
      post :upload_file, params: {scope: "DEFAULT"}
      expect(response).to have_http_status(:bad_request)
      stub_const("PluginsController::MAX_UPLOAD_BYTES", 2)
      expect(OpenC3::PluginModel).to_not receive(:store_upload)
      post :upload_file, params: {scope: "DEFAULT", file: @upload}
      expect(response).to have_http_status(:payload_too_large)
    end

    it "requires authorization" do
      post :upload_file, params: {file: @upload}
      expect(response).to have_http_status(:unauthorized)
    end
  end

  describe "POST create from an installed gem" do
    it "parses the plugin.txt of a gem in COSMOS" do
      allow(OpenC3::GemModel).to receive(:names).and_return(["openc3-cosmos-dualsense-1.0.0.gem"])
      expect(OpenC3::PluginModel).to receive(:install_phase1).with("openc3-cosmos-dualsense-1.0.0.gem", scope: "DEFAULT").and_return({ "name" => "openc3-cosmos-dualsense-1.0.0.gem" })
      post :create, params: { scope: "DEFAULT", gem: "../openc3-cosmos-dualsense-1.0.0.gem" }
      expect(response).to have_http_status(:ok)
      expect(JSON.parse(response.body)["name"]).to eq "openc3-cosmos-dualsense-1.0.0.gem"
    end

    it "sends plugin.txt text outside Latin-1 as UTF-8 strings" do
      allow(OpenC3::GemModel).to receive(:names).and_return(["openc3-cosmos-dualsense-1.0.0.gem"])
      # plugin.txt is read as binary, here with an em dash and an emoji
      text = "Power \xE2\x80\x94 supply \xF0\x9F\x8E\xAE".b
      allow(OpenC3::PluginModel).to receive(:install_phase1).and_return({ "plugin_text" => text, "variables" => { "port" => { "markdown" => text } } })
      post :create, params: { scope: "DEFAULT", gem: "openc3-cosmos-dualsense-1.0.0.gem" }
      result = JSON.parse(response.body)
      expect(result["plugin_text"]).to eq "Power \u2014 supply \u{1F3AE}"
      expect(result["variables"]["port"]["markdown"]).to eq "Power \u2014 supply \u{1F3AE}"
    end

    it "rejects gems not in COSMOS" do
      allow(OpenC3::GemModel).to receive(:names).and_return([])
      post :create, params: { scope: "DEFAULT", gem: "missing-1.0.0.gem" }
      expect(response).to have_http_status(:not_found)
      expect(JSON.parse(response.body)["message"]).to eq "Plugin gem 'missing-1.0.0.gem' is not in COSMOS"
    end
  end

  describe "POST create" do
    before(:each) do
      @file = Tempfile.new(["test-plugin", ".gem"])
      @file.write("gem content")
      @file.rewind

      @upload_file = fixture_file_upload(@file.path, "application/octet-stream")
      allow(@upload_file).to receive(:original_filename).and_return("test-plugin.gem")

      allow(Dir).to receive(:mktmpdir).and_return("/tmp/test")
      allow(FileUtils).to receive(:cp)
      allow(FileUtils).to receive(:remove_entry_secure)
    end

    it "creates a new plugin successfully" do
      install_result = {
        "name" => "TEST_PLUGIN",
        "variables" => {},
        "plugin_txt_lines" => []
      }
      allow(OpenC3::PluginModel).to receive(:install_phase1).and_return(install_result)

      post :create, params: {plugin: @upload_file, scope: "DEFAULT"}
      expect(response).to have_http_status(:ok)
      json = JSON.parse(response.body)
      expect(json).to eq(install_result)
    end

    it "handles plugin creation with existing variables" do
      existing_model = {
        "variables" => {"VAR1" => "value1"},
        "plugin_txt_lines" => ["line1", "line2"]
      }
      allow(OpenC3::PluginModel).to receive(:get).and_return(existing_model)

      install_result = {
        "name" => "TEST_PLUGIN",
        "variables" => {"VAR1" => "value1"},
        "plugin_txt_lines" => ["line1", "line2"]
      }

      expect(OpenC3::PluginModel).to receive(:install_phase1).with(
        "/tmp/test/test-plugin.gem",
        existing_variables: {"VAR1" => "value1"},
        existing_plugin_txt_lines: ["line1", "line2"],
        store_plugin_id: nil,
        store_version_id: nil,
        scope: "DEFAULT"
      ).and_return(install_result)

      put :update, params: {id: "TEST_PLUGIN", plugin: @upload_file, scope: "DEFAULT"}
      expect(response).to have_http_status(:ok)
      json = JSON.parse(response.body)
      expect(json).to eq(install_result)
    end

    it "returns error when no file is provided" do
      post :create, params: {scope: "DEFAULT"}
      expect(response).to have_http_status(:internal_server_error)
      json = JSON.parse(response.body)
      expect(json["status"]).to eq("error")
      expect(json["message"]).to eq("No file received")
    end

    it "handles errors during plugin installation" do
      allow(OpenC3::PluginModel).to receive(:install_phase1).and_raise(StandardError.new("Installation failed"))

      post :create, params: {plugin: @upload_file, scope: "DEFAULT"}
      expect(response).to have_http_status(:internal_server_error)
      json = JSON.parse(response.body)
      expect(json["status"]).to eq("error")
      expect(json["message"]).to eq("Installation failed")
    end

    it "returns bad request when gem file is empty" do
      allow(OpenC3::PluginModel).to receive(:install_phase1).and_raise(OpenC3::EmptyGemFileError.new("Gem file is empty: test-plugin.gem"))

      post :create, params: { plugin: @upload_file, scope: "DEFAULT" }
      expect(response).to have_http_status(:bad_request)
      json = JSON.parse(response.body)
      expect(json["status"]).to eq("error")
      expect(json["message"]).to eq("Gem file is empty: test-plugin.gem")
    end

    it "raises EmptyGemFileError when gem file is empty" do
      Tempfile.create(["empty-plugin", ".gem"]) do |tf|
        expect {
          OpenC3::PluginModel.install_phase1(tf.path, scope: "DEFAULT")
        }.to raise_error(OpenC3::EmptyGemFileError, /Gem file is empty/)
      end
    end

    it "cleans up temporary directory on success" do
      allow(OpenC3::PluginModel).to receive(:install_phase1).and_return({})
      expect(FileUtils).to receive(:remove_entry_secure).with("/tmp/test", true)

      post :create, params: {plugin: @upload_file, scope: "DEFAULT"}
    end

    it "cleans up temporary directory on error" do
      allow(OpenC3::PluginModel).to receive(:install_phase1).and_raise(StandardError.new("Installation failed"))
      expect(FileUtils).to receive(:remove_entry_secure).with("/tmp/test", true)

      post :create, params: {plugin: @upload_file, scope: "DEFAULT"}
    end

    it "returns nothing without authorization" do
      post :create, params: {plugin: @upload_file}
      expect(response).to have_http_status(:unauthorized)
    end
  end

  describe "PUT update" do
    before(:each) do
      @file = Tempfile.new(["test-plugin", ".gem"])
      @file.write("gem content")
      @file.rewind

      @upload_file = fixture_file_upload(@file.path, "application/octet-stream")
      allow(@upload_file).to receive(:original_filename).and_return("test-plugin.gem")

      allow(Dir).to receive(:mktmpdir).and_return("/tmp/test")
      allow(FileUtils).to receive(:cp)
      allow(FileUtils).to receive(:remove_entry_secure)
    end

    it "updates an existing plugin" do
      existing_plugin = {
        "name" => "TEST_PLUGIN",
        "variables" => {"VAR1" => "existing_value"},
        "plugin_txt_lines" => ["existing_line"]
      }
      allow(OpenC3::PluginModel).to receive(:get).and_return(existing_plugin)

      install_result = {
        "name" => "TEST_PLUGIN",
        "variables" => {"VAR1" => "existing_value"},
        "plugin_txt_lines" => ["existing_line"]
      }

      expect(OpenC3::PluginModel).to receive(:install_phase1).with(
        "/tmp/test/test-plugin.gem",
        existing_variables: {"VAR1" => "existing_value"},
        existing_plugin_txt_lines: ["existing_line"],
        store_plugin_id: nil,
        store_version_id: nil,
        scope: "DEFAULT"
      ).and_return(install_result)

      put :update, params: {id: "TEST_PLUGIN", plugin: @upload_file, scope: "DEFAULT"}
      expect(response).to have_http_status(:ok)
      json = JSON.parse(response.body)
      expect(json).to eq(install_result)
    end

    it "returns nothing without authorization" do
      put :update, params: {id: "TEST_PLUGIN", plugin: @upload_file}
      expect(response).to have_http_status(:unauthorized)
    end
  end

  describe "POST install" do
    before(:each) do
      allow(Dir).to receive(:mktmpdir).and_return("/tmp/test")
      allow(Dir::Tmpname).to receive(:create).and_return("plugin-instance-123.json")
      allow(File).to receive(:open).and_yield(double("file", write: true))
    end

    it "installs a plugin with hash parameters" do
      plugin_hash = '{"variables": {"VAR1": "value1"}}'
      process_result = double("ProcessInfo", name: "process_123")

      allow(OpenC3::ProcessManager.instance).to receive(:spawn).and_return(process_result)

      post :install, params: {
        id: "TEST_PLUGIN__1.0.0__plugin",
        plugin_hash: plugin_hash,
        scope: "DEFAULT"
      }

      expect(response).to have_http_status(:ok)
      expect(response.body).to eq("process_123")
    end

    it "extracts gem name from plugin id correctly" do
      plugin_hash = '{"variables": {}}'
      process_result = double("ProcessInfo", name: "process_123")

      expect(OpenC3::ProcessManager.instance).to receive(:spawn).with(
        ["ruby", "/openc3/bin/openc3cli", "load", "TEST_PLUGIN", "DEFAULT", anything, "force"],
        "plugin_install",
        "TEST_PLUGIN__1.0.0__plugin",
        anything,
        hash_including(temp_dir: "/tmp/test", scope: "DEFAULT")
      ).and_return(process_result)

      post :install, params: {
        id: "TEST_PLUGIN__1.0.0__plugin",
        plugin_hash: plugin_hash,
        scope: "DEFAULT"
      }
    end

    it "handles errors during installation" do
      plugin_hash = '{"variables": {}}'
      allow(OpenC3::ProcessManager.instance).to receive(:spawn).and_raise(StandardError.new("Spawn failed"))

      post :install, params: {
        id: "TEST_PLUGIN__1.0.0__plugin",
        plugin_hash: plugin_hash,
        scope: "DEFAULT"
      }

      expect(response).to have_http_status(:internal_server_error)
      json = JSON.parse(response.body)
      expect(json["status"]).to eq("error")
      expect(json["message"]).to eq("Spawn failed")
    end

    it "returns nothing without authorization" do
      post :install, params: {id: "TEST_PLUGIN", plugin_hash: "{}"}
      expect(response).to have_http_status(:unauthorized)
    end
  end

  describe "DELETE destroy" do
    it "uninstalls a plugin successfully" do
      process_result = double("ProcessInfo", name: "process_123")

      expect(OpenC3::ProcessManager.instance).to receive(:spawn).with(
        ["ruby", "/openc3/bin/openc3cli", "unload", "TEST_PLUGIN", "DEFAULT"],
        "plugin_uninstall",
        "TEST_PLUGIN",
        anything,
        hash_including(scope: "DEFAULT")
      ).and_return(process_result)

      delete :destroy, params: {id: "TEST_PLUGIN", scope: "DEFAULT"}
      expect(response).to have_http_status(:ok)
      expect(response.body).to eq("process_123")
    end

    it "handles errors during uninstallation" do
      allow(OpenC3::ProcessManager.instance).to receive(:spawn).and_raise(StandardError.new("Uninstall failed"))

      delete :destroy, params: {id: "TEST_PLUGIN", scope: "DEFAULT"}
      expect(response).to have_http_status(:internal_server_error)
      json = JSON.parse(response.body)
      expect(json["status"]).to eq("error")
      expect(json["message"]).to eq("Uninstall failed")
    end

    it "returns nothing without authorization" do
      delete :destroy, params: {id: "TEST_PLUGIN"}
      expect(response).to have_http_status(:unauthorized)
    end
  end

  describe "POST migrate_to_uv" do
    it "spawns a migratetouv process and returns its name" do
      process = double("process", name: "process_1")
      expect(OpenC3::ProcessManager.instance).to receive(:spawn).with(
        ["ruby", "/openc3/bin/openc3cli", "migratetouv", "TEST_PLUGIN", "DEFAULT"],
        "plugin_migrate_to_uv", "TEST_PLUGIN", anything, scope: "DEFAULT"
      ).and_return(process)

      post :migrate_to_uv, params: {id: "TEST_PLUGIN", scope: "DEFAULT"}
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("process_1")
    end

    it "returns error when spawn raises" do
      expect(OpenC3::ProcessManager.instance).to receive(:spawn).and_raise(RuntimeError.new("Spawn failed"))

      post :migrate_to_uv, params: {id: "TEST_PLUGIN", scope: "DEFAULT"}
      expect(response).to have_http_status(:internal_server_error)
      json = JSON.parse(response.body)
      expect(json["status"]).to eq("error")
    end

    it "returns nothing without authorization" do
      post :migrate_to_uv, params: {id: "TEST_PLUGIN"}
      expect(response).to have_http_status(:unauthorized)
    end
  end
end
