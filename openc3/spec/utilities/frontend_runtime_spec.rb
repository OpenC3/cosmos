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
require 'tmpdir'
require 'openc3/utilities/frontend_runtime'
require 'openc3/models/tool_model'

module OpenC3
  describe FrontendRuntime do
    let(:v1) do
      { 'vue' => '/js/runtime/vue3-vuetify3-v1/vue.js', '@openc3/vue-common/widgets' => '/js/runtime/vue3-vuetify3-v1/openc3-vue-common-0123456789abcdef0123/widgets.js' }
    end
    let(:v2) do
      { 'vue' => '/js/runtime/vue3-vuetify3-v2/vue.js', '@openc3/vue-common/widgets' => '/js/runtime/vue3-vuetify3-v2/openc3-vue-common-3210fedcba98765432ab/widgets.js' }
    end
    let(:base) do
      { 'name' => 'Base', 'folder_name' => 'base', 'runtimes' => { 'vue3-vuetify3-v1' => v1, 'vue3-vuetify3-v2' => v2 }, 'default_runtime' => 'vue3-vuetify3-v2' }
    end

    describe "read_manifest" do
      it "returns nil without a manifest" do
        Dir.mktmpdir { |dir| expect(FrontendRuntime.read_manifest(dir)).to be_nil }
      end

      it "returns the runtime from the manifest" do
        Dir.mktmpdir do |dir|
          File.write(File.join(dir, 'openc3-runtime.json'), '{ "runtime": "vue3-vuetify3-v1", "version": "8.0.0" }')
          expect(FrontendRuntime.read_manifest(dir)).to eql 'vue3-vuetify3-v1'
        end
      end

      it "rejects a badly named runtime" do
        Dir.mktmpdir do |dir|
          File.write(File.join(dir, 'openc3-runtime.json'), '{ "runtime": "../../js" }')
          expect { FrontendRuntime.read_manifest(dir) }.to raise_error(/invalid runtime/)
        end
      end
    end

    describe "read_importmap" do
      it "returns each runtime's scope and the one the top-level imports use" do
        Dir.mktmpdir do |dir|
          path = File.join(dir, 'importmap.json')
          importmap = {
            'imports' => { 'single-spa' => '/js/single-spa.js' }.merge(v2),
            'scopes' => { '/js/runtime/vue3-vuetify3-v1/' => v1, '/js/runtime/vue3-vuetify3-v2/' => v2, '/js/other/' => {} },
          }
          File.write(path, JSON.generate(importmap))
          runtimes, default = FrontendRuntime.read_importmap(path)
          expect(runtimes).to eql({ 'vue3-vuetify3-v1' => v1, 'vue3-vuetify3-v2' => v2 })
          expect(default).to eql 'vue3-vuetify3-v2'
        end
      end

      it "finds the default when every runtime shares vue" do
        Dir.mktmpdir do |dir|
          path = File.join(dir, 'importmap.json')
          vue = { 'vue' => '/js/runtime/vue3/vue.js' }
          old = vue.merge('vuetify' => '/js/runtime/vue3-vuetify3-v1/vuetify.js')
          new = vue.merge('vuetify' => '/js/runtime/vue3-vuetify4-v1/vuetify.js')
          File.write(path, JSON.generate({ 'imports' => new, 'scopes' => { '/js/runtime/vue3-vuetify3-v1/' => old, '/js/runtime/vue3-vuetify4-v1/' => new } }))
          expect(FrontendRuntime.read_importmap(path)[1]).to eql 'vue3-vuetify4-v1'
        end
      end
    end

    describe "read_supported" do
      def read(tools, manifest: nil)
        Dir.mktmpdir do |dir|
          File.write(File.join(dir, 'openc3-runtime.json'), JSON.generate({ 'runtime' => manifest })) if manifest
          return FrontendRuntime.read_supported(dir, 'Widget BIG', tools)
        end
      end

      it "returns a supported runtime" do
        expect(read({ 'Base' => base }, manifest: 'vue3-vuetify3-v1')).to eql 'vue3-vuetify3-v1'
      end

      it "returns any runtime when COSMOS doesn't record the ones it supports" do
        expect(read({}, manifest: 'vue3-vuetify9-v1')).to eql 'vue3-vuetify9-v1'
      end

      it "refuses a build with no manifest and says what to add" do
        expect { read({ 'Base' => base }) }.to raise_error(/Widget BIG doesn't name a frontend runtime.*runtimeManifestPlugin.*vue3-vuetify3-v1, vue3-vuetify3-v2/m)
      end

      it "still requires a manifest when COSMOS hasn't recorded its runtimes" do
        expect { read({}) }.to raise_error(/Widget BIG doesn't name a frontend runtime/)
      end

      it "refuses an unsupported runtime and lists the supported ones" do
        expect { read({ 'Base' => base }, manifest: 'vue3-vuetify2-v1') }.to raise_error(/Widget BIG was built against vue3-vuetify2-v1.*supports vue3-vuetify3-v1, vue3-vuetify3-v2/m)
      end
    end

    describe "installed_tools" do
      it "returns the installed tools" do
        allow(ToolModel).to receive(:all).and_return({ 'Base' => base })
        expect(FrontendRuntime.installed_tools(validate_only: false)).to eql({ 'Base' => base })
      end

      it "returns none when validating without a running COSMOS" do
        allow(ToolModel).to receive(:all).and_raise(Redis::CannotConnectError)
        expect(FrontendRuntime.installed_tools(validate_only: true)).to eql({})
      end

      it "raises when installing and COSMOS can't be reached" do
        allow(ToolModel).to receive(:all).and_raise(Redis::CannotConnectError)
        expect { FrontendRuntime.installed_tools(validate_only: false) }.to raise_error(Redis::CannotConnectError)
      end
    end

    describe "scopes" do
      it "scopes the folders of everything built against a runtime other than the default" do
        tools = {
          'Base' => base,
          'Old' => { 'folder_name' => 'old', 'runtime' => 'vue3-vuetify3-v1' },
          'New' => { 'folder_name' => 'new', 'runtime' => 'vue3-vuetify3-v2' },
          'Unbuilt' => { 'folder_name' => 'unbuilt' },
          'Link' => { 'url' => 'https://example.com', 'runtime' => 'vue3-vuetify3-v1' },
        }
        widgets = { 'BIG' => { 'name' => 'BIG', 'runtime' => 'vue3-vuetify3-v1' }, 'SMALL' => { 'name' => 'SMALL', 'runtime' => 'vue3-vuetify3-v2' } }
        panels = { 'MAP' => { 'name' => 'MAP', 'runtime' => 'vue3-vuetify3-v1' }, 'GONE' => { 'name' => 'GONE', 'runtime' => 'vue3-vuetify2-v1' } }
        expected = { '/tools/old/' => v1, '/tools/widgets/BigWidget/' => v1, '/tools/panels/MAP/' => v1 }
        expect(FrontendRuntime.scopes(tools: tools, widgets: widgets, panels: panels)).to eql expected
      end

      it "is empty when COSMOS doesn't record runtimes" do
        tools = { 'Old' => { 'folder_name' => 'old', 'runtime' => 'vue3-vuetify3-v1' } }
        expect(FrontendRuntime.scopes(tools: tools, widgets: {}, panels: {})).to eql({})
      end
    end
  end
end
