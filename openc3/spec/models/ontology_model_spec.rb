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
require 'openc3/models/ontology_model'

module OpenC3
  describe OntologyModel, type: :model do
    before(:each) do
      mock_redis()
    end

    describe "handle_config" do
      it "only recognizes ONTOLOGY and upcases the name" do
        parser = ConfigParser.new("https://openc3.com")
        allow(parser).to receive(:verify_num_parameters)
        model = OntologyModel.handle_config(parser, "ONTOLOGY", ["mobile_base2"], plugin: 'plugin', scope: "DEFAULT")
        expect(model.name).to eql 'MOBILE_BASE2'
        expect(model.plugin).to eql 'plugin'
        expect { OntologyModel.handle_config(parser, "PANEL", ["PAD"], scope: "DEFAULT") }.to raise_error(ConfigParser::Error)
        expect { model.handle_config(parser, "OPTIONAL", []) }.to raise_error(ConfigParser::Error)
      end

      it "rejects names which can't prefix a packet name or be a folder" do
        parser = ConfigParser.new("https://openc3.com")
        allow(parser).to receive(:verify_num_parameters)
        ['../PAD', 'A/B', 'MY PAD', '$PAD', '2PAD', 'PAD_', 'MY__PAD', "PAD\n", ''].each do |name|
          expect { OntologyModel.handle_config(parser, "ONTOLOGY", [name], scope: "DEFAULT") }.to raise_error(ConfigParser::Error, /Invalid ONTOLOGY name/)
        end
      end
    end

    describe "create" do
      it "names the plugin which already installed the ontology" do
        OntologyModel.new(name: 'PAD', plugin: 'first', scope: 'DEFAULT').create
        expect { OntologyModel.new(name: 'PAD', plugin: 'second', scope: 'DEFAULT').create }.to raise_error("ONTOLOGY PAD is already installed by plugin first")
        OntologyModel.new(name: 'PAD', plugin: 'second', scope: 'OTHER').create
        expect(OntologyModel.get(name: 'PAD', scope: 'DEFAULT')['plugin']).to eql 'first'
        expect(OntologyModel.get(name: 'PAD', scope: 'OTHER')['plugin']).to eql 'second'
      end
    end

    describe "version_compatible?" do
      it "needs the same major version and at least the requested version" do
        [['1.2', '1'], ['1.2', '1.2'], ['1.2', '1.1.9'], ['1.0', '1.0.0'], ['1.10', '1.9'], ['0.2.1', '0.2'], ['0.0', '0']].each do |version, requested|
          expect(OntologyModel.version_compatible?(version, requested)).to be(true), "#{version} #{requested}"
        end
        [['1.2', '1.3'], ['1.2', '2'], ['2.0', '1'], ['1.2.0', '1.2.1'], ['0.3', '0.2'], ['0.1', '0']].each do |version, requested|
          expect(OntologyModel.version_compatible?(version, requested)).to be(false), "#{version} #{requested}"
        end
      end
    end

    describe "deploy" do
      before(:each) do
        @gem_path = Dir.mktmpdir
        FileUtils.mkdir_p(File.join(@gem_path, 'ontologies', 'PAD'))
        define('1.0')
      end

      def define(version, filename = "#{version}.txt")
        text = "ONTOLOGY PAD #{version} \"Pad\"\nTELEMETRY PAD STATE BIG_ENDIAN\n  APPEND_ITEM X 8 UINT\nCOMMAND PAD STOP BIG_ENDIAN\n"
        File.write(File.join(@gem_path, 'ontologies', 'PAD', filename), text)
      end

      after(:each) do
        FileUtils.rm_rf(@gem_path)
      end

      it "stores the definition" do
        model = OntologyModel.new(name: 'PAD', plugin: 'plugin', scope: 'DEFAULT')
        model.create
        model.deploy(@gem_path, {})
        expect(OntologyModel.names(scope: 'DEFAULT')).to eql ['PAD']
        json = OntologyModel.get(name: 'PAD', scope: 'DEFAULT')
        expect(json).to include('name' => 'PAD', 'plugin' => 'plugin')
        definition = json['versions']['1.0']
        expect(definition).to include('version' => '1.0', 'description' => 'Pad')
        expect(definition['telemetry']['STATE']['items'][0]['name']).to eql 'X'
        expect(definition['commands'].keys).to eql ['STOP']
      end

      it "stores every version from the oldest to the newest" do
        %w(1.10 2.0 0.1 1.9).each { |version| define(version) }
        File.write(File.join(@gem_path, 'ontologies', 'PAD', 'README.md'), 'Not a definition')
        model = OntologyModel.new(name: 'PAD', scope: 'DEFAULT')
        model.create
        model.deploy(@gem_path, {})
        versions = OntologyModel.definitions(scope: 'DEFAULT')['PAD']
        expect(versions.keys).to eql %w(0.1 1.0 1.9 1.10 2.0)
        expect(versions.map { |version, definition| definition['version'] == version }).to all(be(true))
        expect([nil, '1', '1.9', '0.1', '3'].map { |version| OntologyModel.newest(versions, version)&.fetch('version') }).to eql ['2.0', '1.10', '1.10', '0.1', nil]
      end

      it "names each file after its version" do
        model = OntologyModel.new(name: 'PAD', scope: 'DEFAULT')
        define('1.1', 'ontology.txt')
        expect { model.deploy(@gem_path, {}) }.to raise_error("ontologies/PAD/ontology.txt defines version 1.1, so it must be named 1.1.txt")
        FileUtils.rm(File.join(@gem_path, 'ontologies', 'PAD', 'ontology.txt'))
        define('1.0.0')
        expect { model.deploy(@gem_path, {}) }.to raise_error(/ONTOLOGY PAD 1\.0\S* and 1\.0\S* are the same version/)
        FileUtils.rm(Dir[File.join(@gem_path, 'ontologies', 'PAD', '*.txt')])
        expect { model.deploy(@gem_path, {}) }.to raise_error("ontologies/PAD must have a file for each version of the ontology, such as 1.0.txt")
      end

      it "only parses the definition when validating" do
        OntologyModel.new(name: 'PAD', scope: 'DEFAULT').deploy(@gem_path, {}, validate_only: true)
        expect(OntologyModel.names(scope: 'DEFAULT')).to be_empty
        File.write(File.join(@gem_path, 'ontologies', 'PAD', '1.0.txt'), "ONTOLOGY PAD 1.0\n")
        expect { OntologyModel.new(name: 'PAD', scope: 'DEFAULT').deploy(@gem_path, {}, validate_only: true) }.to raise_error(ConfigParser::Error)
      end

      it "installs its dashboards apart from the targets' files" do
        folder = File.join(@gem_path, 'ontologies', 'PAD', 'dashboards')
        FileUtils.mkdir_p(folder)
        File.write(File.join(folder, 'Overview.txt'), "DASHBOARD \"<%= not_erb %>\"\n")
        File.write(File.join(folder, 'notes.md'), "Not a dashboard")
        bucket = instance_double("OpenC3::AwsBucket")
        allow(Bucket).to receive(:getClient).and_return(bucket)
        model = OntologyModel.new(name: 'PAD', scope: 'DEFAULT')
        model.create
        model.deploy(@gem_path, {}, validate_only: true)
        expect(bucket).to receive(:put_object).once.with(bucket: ENV['OPENC3_CONFIG_BUCKET'], key: 'DEFAULT/targets/ONTOLOGY__PAD/dashboards/overview.txt', body: "DASHBOARD \"<%= not_erb %>\"\n")
        model.deploy(@gem_path, {})
        expect(OntologyModel.target_file_folders(scope: 'DEFAULT')).to eql ['ONTOLOGY__PAD']
      end

      # Plugin upgrade and uninstall rebuild models from their stored JSON
      it "is found by plugin and destroyed with its dashboards" do
        bucket = instance_double("OpenC3::AwsBucket")
        allow(Bucket).to receive(:getClient).and_return(bucket)
        model = OntologyModel.new(name: 'PAD', plugin: 'plugin', scope: 'DEFAULT')
        model.create
        model.deploy(@gem_path, {})
        models = OntologyModel.find_all_by_plugin(plugin: 'plugin', scope: 'DEFAULT')
        expect(models.keys).to eql ['PAD']
        expect(models['PAD'].as_json).to eql OntologyModel.get(name: 'PAD', scope: 'DEFAULT')
        key = 'DEFAULT/targets/ONTOLOGY__PAD/dashboards/overview.txt'
        expect(bucket).to receive(:list_objects).with(bucket: ENV['OPENC3_CONFIG_BUCKET'], prefix: 'DEFAULT/targets/ONTOLOGY__PAD/').and_return([double(key: key)])
        expect(bucket).to receive(:delete_objects).with(bucket: ENV['OPENC3_CONFIG_BUCKET'], keys: [key])
        models['PAD'].destroy
        expect(OntologyModel.names(scope: 'DEFAULT')).to be_empty
      end

      it "is destroyed even if its dashboards can't be" do
        allow(Bucket).to receive(:getClient).and_raise(Aws::S3::Errors::ServiceError.new(nil, "unavailable"))
        model = OntologyModel.new(name: 'PAD', scope: 'DEFAULT')
        model.create
        capture_io do |stdout|
          model.destroy
          expect(stdout.string).to include("Error undeploying ontology model PAD in scope DEFAULT due to unavailable")
        end
        expect(OntologyModel.names(scope: 'DEFAULT')).to be_empty
      end
    end
  end
end
