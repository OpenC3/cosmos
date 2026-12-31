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
require 'openc3/models/scope_model'
require 'openc3/models/widget_model'
require 'openc3/utilities/s3_autoload'

module OpenC3
  describe WidgetModel, type: :model do

    before(:all) do
      widget_path = File.join(SPEC_DIR, 'install', 'tools', 'widgets', 'DefaultWidget')
      FileUtils.mkdir_p(widget_path) unless File.exist?(widget_path)
      widget_file = File.join(widget_path, 'DefaultWidget.js')
      FileUtils.touch(widget_file)
      FileUtils.touch(widget_file+'.map')
      File.write(File.join(widget_path, 'openc3-runtime.json'), '{ "runtime": "vue3-vuetify3-v1" }')
    end

    before(:each) do
      mock_redis()
      model = ScopeModel.new(name: "DEFAULT")
      model.create
    end

    describe "new" do
      it "creates a widget model instance" do
        model = WidgetModel.new(name: 'widget1', scope: 'scope')
        expect(model).to_not be_nil
        expect(model.name).to eq('widget1')
      end
    end

    describe "all_scopes" do
      it "exist" do
       model = WidgetModel.new(name: 'widget1', scope: 'scope')
       model.create
       expect(WidgetModel.all_scopes).to_not be_nil
      end
    end

    describe "self.get" do
      it "returns the specified scope" do
        default_time = Time.now.to_nsec_from_epoch
        model = WidgetModel.new(name: "DEFAULT", scope: 'scope')
        model.create
        sleep 0.1
        other_time = Time.now.to_nsec_from_epoch
        model = WidgetModel.new(name: "OTHER", scope: 'scope')
        model.create
        sleep 0.1
        target = WidgetModel.get(name: "DEFAULT", scope: 'scope')
        expect(target["name"]).to eql "DEFAULT"
        expect(target["updated_at"]).to be_within(10_000_000).of(default_time)
        target = WidgetModel.get(name: "OTHER", scope: 'scope')
        expect(target["name"]).to eql "OTHER"
        expect(target["updated_at"]).to be_within(10_000_000).of(other_time)
      end
    end

    describe "handle_config" do
      parser = OpenC3::ConfigParser.new("https://openc3.com")

      it "only recognizes WIDGET" do
        #parser = double("ConfigParser").as_null_object
        expect(parser).to receive(:verify_num_parameters)
        WidgetModel.handle_config(parser, "WIDGET", ["TEST_INT"], scope: "DEFAULT")
        expect { WidgetModel.handle_config(parser, "DISABLE_ERB", ["TEST_INT"], scope: "DEFAULT") }.to raise_error(ConfigParser::Error)
      end

      it "self.handle_config" do
        # blows up
        # params = ['name', 'label']
        # model = WidgetModel.handle_config(parser, 'WIDGET', params, scope: 'scope')
        # expect(model).to be_a WidgetModel
        expect{
          WidgetModel.handle_config(parser, 'NOT_A_KEYWORD', ['some', 'params'], scope: 'scope')
        }.to raise_error(OpenC3::ConfigParser::Error)
      end

      it "handle_config" do
        model = WidgetModel.new(name: "DEFAULT", scope: 'scope')
        expect(model).to be_a WidgetModel
        model.handle_config(parser, 'DISABLE_ERB', ['aParm'])
        expect{
          model.handle_config(parser, 'NOT_A_KEYWORD', ['other', 'params'])
        }.to raise_error(OpenC3::ConfigParser::Error)
      end
    end

    describe "self.names" do
      it "returns all widget names" do
        model = WidgetModel.new(name: "TEST", scope: 'DEFAULT')
        model.create
        model = WidgetModel.new(name: "OTHER", scope: 'DEFAULT')
        model.create
        names = WidgetModel.names(scope: 'DEFAULT')
        # contain_exactly doesn't care about ordering and neither do we
        expect(names).to contain_exactly("TEST", "OTHER")
      end
    end

    describe "self.all" do
      it "returns all the parsed widgets" do
        model = WidgetModel.new(name: "DEFAULT", scope: 'scope')
        model.create
        model = WidgetModel.new(name: "OTHER", scope: 'scope')
        model.create
        all = WidgetModel.all(scope: 'scope')
        expect(all.keys).to contain_exactly("DEFAULT", "OTHER")
      end
    end

    describe "as_json" do
      it "encodes all the input parameters" do
        model = WidgetModel.new(name: "DEFAULT", scope: 'scope', updated_at: 12345)
        json = model.as_json()
        expect(json['name']).to eql "DEFAULT"
        expect(json['updated_at']).to eql 12345
      end
    end

    describe "deploy" do
      it "the Widget's microservice and undeploy it" do
        s3 = instance_double("Aws::S3::Client")
        allow(Aws::S3::Client).to receive(:new).and_return(s3)
        expect(s3).to receive(:put_object).twice

        dir = File.join(SPEC_DIR, "install")
        model = WidgetModel.new(name: "DEFAULT", scope: 'scope', updated_at: 12345)
        model.create
        model.deploy(dir, {})
        model.undeploy
      end

      it "does not run ERB on the widget's .js file" do
        s3 = instance_double("Aws::S3::Client")
        allow(Aws::S3::Client).to receive(:new).and_return(s3)
        bodies = {}
        allow(s3).to receive(:put_object) { |**args| bodies[args[:key]] = args[:body] }

        # Bundled JS such as DOMPurify contains ERB-like text in a regex
        js = 'var r=/<%[\w\W]*|^[\w\W]*%>/g;'
        Dir.mktmpdir do |dir|
          widget_dir = File.join(dir, 'tools', 'widgets', 'DefaultWidget')
          FileUtils.mkdir_p(widget_dir)
          File.write(File.join(widget_dir, 'DefaultWidget.js'), js)
          File.write(File.join(widget_dir, 'DefaultWidget.js.map'), '{}')
          File.write(File.join(widget_dir, 'openc3-runtime.json'), '{ "runtime": "vue3-vuetify3-v1" }')

          model = WidgetModel.new(name: "DEFAULT", scope: 'DEFAULT')
          model.create
          model.deploy(dir, {})
        end

        expect(bodies['widgets/DefaultWidget/DefaultWidget.js']).to eql js
      end

      it "records the frontend runtime from the build's manifest" do
        s3 = instance_double("Aws::S3::Client")
        allow(Aws::S3::Client).to receive(:new).and_return(s3)
        allow(s3).to receive(:put_object)

        Dir.mktmpdir do |dir|
          widget_dir = File.join(dir, 'tools', 'widgets', 'BigWidget')
          FileUtils.mkdir_p(widget_dir)
          File.write(File.join(widget_dir, 'BigWidget.js'), 'export default {}')
          File.write(File.join(widget_dir, 'BigWidget.js.map'), '{}')
          File.write(File.join(widget_dir, 'openc3-runtime.json'), '{ "runtime": "vue3-vuetify3-v1" }')
          model = WidgetModel.new(name: "BIG", scope: 'DEFAULT')
          model.create
          model.deploy(dir, {})
        end
        expect(WidgetModel.get(name: 'BIG', scope: 'DEFAULT')['runtime']).to eql 'vue3-vuetify3-v1'
      end

      it "validates without a running COSMOS" do
        allow(ToolModel).to receive(:all).and_raise(Redis::CannotConnectError)
        Dir.mktmpdir do |dir|
          widget_dir = File.join(dir, 'tools', 'widgets', 'BigWidget')
          FileUtils.mkdir_p(widget_dir)
          File.write(File.join(widget_dir, 'BigWidget.js'), 'export default {}')
          File.write(File.join(widget_dir, 'openc3-runtime.json'), '{ "runtime": "vue3-vuetify3-v1" }')
          model = WidgetModel.new(name: "BIG", scope: 'DEFAULT')
          expect { model.deploy(dir, {}, validate_only: true) }.not_to raise_error
        end
      end

      it "refuses a build that doesn't name its frontend runtime" do
        Dir.mktmpdir do |dir|
          widget_dir = File.join(dir, 'tools', 'widgets', 'BigWidget')
          FileUtils.mkdir_p(widget_dir)
          File.write(File.join(widget_dir, 'BigWidget.js'), 'export default {}')
          model = WidgetModel.new(name: "BIG", scope: 'DEFAULT')
          expect { model.deploy(dir, {}, validate_only: true) }.to raise_error(/Widget BIG doesn't name a frontend runtime/)
        end
      end
    end
  end
end
