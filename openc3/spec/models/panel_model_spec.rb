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
require 'openc3/config/config_parser'
require 'openc3/models/panel_model'

module OpenC3
  describe PanelModel, type: :model do
    before(:each) do
      mock_redis()
    end

    describe "handle_config" do
      it "only recognizes PANEL and upcases the type" do
        parser = OpenC3::ConfigParser.new("https://openc3.com")
        allow(parser).to receive(:verify_num_parameters)
        model = PanelModel.handle_config(parser, "PANEL", ["map"], plugin: 'plugin', scope: "DEFAULT")
        expect(model.name).to eql 'MAP'
        expect(model.bucket_key).to eql 'panels/MAP/MAP.js'
        expect { PanelModel.handle_config(parser, "WIDGET", ["MAP"], scope: "DEFAULT") }.to raise_error(ConfigParser::Error)
      end

      it "rejects types that would escape tools/panels/" do
        parser = OpenC3::ConfigParser.new("https://openc3.com")
        allow(parser).to receive(:verify_num_parameters)
        ['../MAP', 'A/B', 'MAP.js', 'MY MAP', ''].each do |name|
          expect { PanelModel.handle_config(parser, "PANEL", [name], scope: "DEFAULT") }.to raise_error(ConfigParser::Error, /Invalid PANEL type/)
        end
      end
    end

    describe "names / as_json" do
      it "lists installed panels with their url" do
        PanelModel.new(name: 'MAP', plugin: 'plugin', scope: 'DEFAULT').create
        PanelModel.new(name: 'GAUGE', plugin: 'plugin', scope: 'DEFAULT').create
        expect(PanelModel.names(scope: 'DEFAULT')).to eql ['GAUGE', 'MAP']
        expect(PanelModel.get(name: 'MAP', scope: 'DEFAULT')['url']).to eql '/tools/panels/MAP/MAP.js'
      end

      # Plugin upgrade and uninstall rebuild models from their stored JSON
      it "finds a plugin's panels from their stored JSON" do
        PanelModel.new(name: 'MAP', plugin: 'plugin', scope: 'DEFAULT').create
        models = PanelModel.find_all_by_plugin(plugin: 'plugin', scope: 'DEFAULT')
        expect(models.keys).to eql ['MAP']
        expect(models['MAP'].bucket_key).to eql 'panels/MAP/MAP.js'
      end
    end

    describe "create" do
      let(:default_plugin) { 'openc3-cosmos-ontologies-8.0.0.gem__20260101000000' }

      it "names the plugin which already has the panel" do
        PanelModel.new(name: 'BATTERY', plugin: default_plugin, scope: 'DEFAULT').create
        model = PanelModel.new(name: 'BATTERY', plugin: 'mine-1.0.0.gem__1', scope: 'DEFAULT')
        expect { model.create }.to raise_error("PANEL BATTERY is already installed by plugin #{default_plugin}")
      end

      it "keeps a user's panel over one which ships with COSMOS" do
        PanelModel.new(name: 'BATTERY', plugin: 'mine-1.0.0.gem__1', scope: 'DEFAULT').create
        model = PanelModel.new(name: 'BATTERY', plugin: default_plugin, scope: 'DEFAULT')
        expect(Logger).to receive(:warn).with(/PANEL BATTERY is already installed by plugin mine-1.0.0.gem__1/, scope: 'DEFAULT')
        model.create

        Dir.mktmpdir do |gem_path|
          dir = File.join(gem_path, 'tools', 'panels', 'BATTERY')
          FileUtils.mkdir_p(dir)
          File.write(File.join(dir, 'BATTERY.js'), 'export default {}')
          File.write(File.join(dir, 'openc3-runtime.json'), '{ "runtime": "vue3-vuetify3-v1" }')
          expect(Bucket).not_to receive(:getClient)
          model.deploy(gem_path, {})
        end
        expect(PanelModel.get(name: 'BATTERY', scope: 'DEFAULT')['plugin']).to eql 'mine-1.0.0.gem__1'
        expect(PanelModel.find_all_by_plugin(plugin: default_plugin, scope: 'DEFAULT')).to be_empty
      end
    end

    describe "deploy / undeploy" do
      before(:each) do
        @gem_path = Dir.mktmpdir
        dir = File.join(@gem_path, 'tools', 'panels', 'MAP')
        FileUtils.mkdir_p(dir)
        File.write(File.join(dir, 'MAP.js'), 'System.register([], function () { /* <% not erb %> */ })')
        File.write(File.join(dir, 'MAP.js.map'), '{}')
      end

      after(:each) do
        FileUtils.rm_rf(@gem_path)
      end

      it "uploads the bundle and its map without running ERB" do
        bucket = double('bucket')
        allow(Bucket).to receive(:getClient).and_return(bucket)
        expect(bucket).to receive(:put_object).with(hash_including(key: 'panels/MAP/MAP.js', body: /<% not erb %>/))
        expect(bucket).to receive(:put_object).with(hash_including(key: 'panels/MAP/MAP.js.map'))
        PanelModel.new(name: 'MAP', scope: 'DEFAULT').deploy(@gem_path, {})
      end

      it "only reads the bundle when validating" do
        expect(Bucket).not_to receive(:getClient)
        PanelModel.new(name: 'MAP', scope: 'DEFAULT').deploy(@gem_path, {}, validate_only: true)
      end

      it "records the frontend runtime from the build's manifest" do
        File.write(File.join(@gem_path, 'tools', 'panels', 'MAP', 'openc3-runtime.json'), '{ "runtime": "vue3-vuetify3-v1" }')
        bucket = double('bucket')
        allow(Bucket).to receive(:getClient).and_return(bucket)
        allow(bucket).to receive(:put_object)
        model = PanelModel.new(name: 'MAP', scope: 'DEFAULT')
        model.create
        model.deploy(@gem_path, {})
        expect(PanelModel.get(name: 'MAP', scope: 'DEFAULT')['runtime']).to eql 'vue3-vuetify3-v1'
      end

      it "refuses a frontend runtime COSMOS doesn't serve" do
        File.write(File.join(@gem_path, 'tools', 'panels', 'MAP', 'openc3-runtime.json'), '{ "runtime": "vue3-vuetify4-v1" }')
        allow(ToolModel).to receive(:all).and_return({ 'Base' => { 'runtimes' => { 'vue3-vuetify3-v1' => {} } } })
        expect { PanelModel.new(name: 'MAP', scope: 'DEFAULT').deploy(@gem_path, {}, validate_only: true) }.to raise_error(/Panel MAP was built against the vue3-vuetify4-v1 frontend runtime/)
      end

      it "removes the bundle on undeploy" do
        bucket = double('bucket')
        allow(Bucket).to receive(:getClient).and_return(bucket)
        expect(bucket).to receive(:delete_object).with(hash_including(key: 'panels/MAP/MAP.js'))
        expect(bucket).to receive(:delete_object).with(hash_including(key: 'panels/MAP/MAP.js.map'))
        PanelModel.new(name: 'MAP', scope: 'DEFAULT').undeploy
      end
    end
  end
end
