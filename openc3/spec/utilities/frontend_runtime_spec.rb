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
    end

    describe "verify_served" do
      it "accepts a served runtime, no runtime, or a COSMOS that doesn't record runtimes" do
        expect { FrontendRuntime.verify_served('vue3-vuetify3-v1', 'Tool DEMO', { 'Base' => base }) }.not_to raise_error
        expect { FrontendRuntime.verify_served(nil, 'Tool DEMO', { 'Base' => base }) }.not_to raise_error
        expect { FrontendRuntime.verify_served('vue3-vuetify9-v1', 'Tool DEMO', {}) }.not_to raise_error
      end

      it "rejects a runtime COSMOS doesn't serve" do
        expect { FrontendRuntime.verify_served('vue3-vuetify4-v1', 'Widget BIG', { 'Base' => base }) }.to raise_error(/Widget BIG was built against the vue3-vuetify4-v1 frontend runtime.*vue3-vuetify3-v1, vue3-vuetify3-v2/)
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
