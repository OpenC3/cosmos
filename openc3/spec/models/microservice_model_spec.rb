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
require 'openc3/models/microservice_model'
require 'ostruct'

module OpenC3
  describe MicroserviceModel do
    before(:each) do
      mock_redis()
      local_s3()
    end

    after(:each) do
      local_s3_unset()
    end

    describe "self.get" do
      it "returns the specified model with or without scope" do
        model = MicroserviceModel.new(folder_name: "TEST", name: "DEFAULT__TYPE__TEST", scope: "DEFAULT")
        model.create
        model = MicroserviceModel.new(folder_name: "SPEC", name: "DEFAULT__TYPE__SPEC", scope: "DEFAULT")
        model.create
        target = MicroserviceModel.get(name: "DEFAULT__TYPE__TEST", scope: "DEFAULT")
        expect(target["name"]).to eql "DEFAULT__TYPE__TEST"
        expect(target["folder_name"]).to eql "TEST"
        target = MicroserviceModel.get(name: "DEFAULT__TYPE__SPEC") # No scope
        expect(target["name"]).to eql "DEFAULT__TYPE__SPEC"
        expect(target["folder_name"]).to eql "SPEC"
      end
    end

    describe "self.names" do
      it "returns all model names" do
        model = MicroserviceModel.new(folder_name: "TEST", name: "DEFAULT__TYPE__TEST", scope: "DEFAULT")
        model.create
        model = MicroserviceModel.new(folder_name: "SPEC", name: "DEFAULT__TYPE__SPEC", scope: "DEFAULT")
        model.create
        model = MicroserviceModel.new(folder_name: "OTHER", name: "OTHER__TYPE__TEST", scope: "OTHER")
        model.create
        names = MicroserviceModel.names()
        # contain_exactly doesn't care about ordering and neither do we
        expect(names).to contain_exactly("DEFAULT__TYPE__TEST", "DEFAULT__TYPE__SPEC", "OTHER__TYPE__TEST")
      end

      it "returns scoped model names" do
        model = MicroserviceModel.new(folder_name: "TEST", name: "DEFAULT__TYPE__TEST", scope: "DEFAULT")
        model.create
        model = MicroserviceModel.new(folder_name: "SPEC", name: "DEFAULT__TYPE__SPEC", scope: "DEFAULT")
        model.create
        model = MicroserviceModel.new(folder_name: "OTHER", name: "OTHER__TYPE__TEST", scope: "OTHER")
        model.create
        names = MicroserviceModel.names(scope: "DEFAULT")
        # contain_exactly doesn't care about ordering and neither do we
        expect(names).to contain_exactly("DEFAULT__TYPE__TEST", "DEFAULT__TYPE__SPEC")
        names = MicroserviceModel.names(scope: "OTHER")
        expect(names).to contain_exactly("OTHER__TYPE__TEST")
      end
    end

    describe "self.all" do
      it "returns all the parsed models" do
        model = MicroserviceModel.new(folder_name: "TEST", name: "DEFAULT__TYPE__TEST", scope: "DEFAULT")
        model.create
        model = MicroserviceModel.new(folder_name: "SPEC", name: "DEFAULT__TYPE__SPEC", scope: "DEFAULT")
        model.create
        model = MicroserviceModel.new(folder_name: "OTHER", name: "OTHER__TYPE__TEST", scope: "OTHER")
        model.create
        all = MicroserviceModel.all()
        # contain_exactly doesn't care about ordering and neither do we
        expect(all.keys).to contain_exactly("DEFAULT__TYPE__TEST", "DEFAULT__TYPE__SPEC", "OTHER__TYPE__TEST")
      end

      it "returns scoped parsed models" do
        model = MicroserviceModel.new(folder_name: "TEST", name: "DEFAULT__TYPE__TEST", scope: "DEFAULT")
        model.create
        model = MicroserviceModel.new(folder_name: "SPEC", name: "DEFAULT__TYPE__SPEC", scope: "DEFAULT")
        model.create
        model = MicroserviceModel.new(folder_name: "OTHER", name: "OTHER__TYPE__TEST", scope: "OTHER")
        model.create
        all = MicroserviceModel.all(scope: "DEFAULT")
        # contain_exactly doesn't care about ordering and neither do we
        expect(all.keys).to contain_exactly("DEFAULT__TYPE__TEST", "DEFAULT__TYPE__SPEC")
        all = MicroserviceModel.all(scope: "OTHER")
        expect(all.keys).to contain_exactly("OTHER__TYPE__TEST")
      end
    end

    describe "self.handle_config" do
      it "only recognizes MICROSERVICE" do
        parser = double("ConfigParser").as_null_object
        expect(parser).to receive(:verify_num_parameters)
        expect { MicroserviceModel.handle_config(parser, "OTHER", ["folder", "micro-name"], scope: "DEFAULT") }.to raise_error(ConfigParser::Error, /Unknown keyword and parameters for Microservice/)
        # This is a bad name because it has double underscores which are reserved as a delimiter
        expect { MicroserviceModel.handle_config(parser, "MICROSERVICE", ["folder", "bad__name"], scope: "DEFAULT") }.to raise_error("name 'DEFAULT__USER__BAD__NAME' must be formatted as SCOPE__TYPE__NAME")
        model = MicroserviceModel.handle_config(parser, "MICROSERVICE", ["folder", "micro-name"], scope: "DEFAULT")
        expect(model.name).to eql "DEFAULT__USER__MICRO-NAME"
      end
    end

    describe "self.validate_route_prefix" do
      it "normalizes valid prefixes" do
        expect(MicroserviceModel.validate_route_prefix("/myapi")).to eql "/myapi"
        expect(MicroserviceModel.validate_route_prefix("myapi")).to eql "/myapi"
        expect(MicroserviceModel.validate_route_prefix("/myapi/")).to eql "/myapi"
        expect(MicroserviceModel.validate_route_prefix("/My_Api-2/v1")).to eql "/My_Api-2/v1"
        # Only the first segment is reserved
        expect(MicroserviceModel.validate_route_prefix("/myapi/files")).to eql "/myapi/files"
        expect(MicroserviceModel.validate_route_prefix("/filesystem")).to eql "/filesystem"
      end

      it "rejects prefixes that aren't plain path segments" do
        ["", "/", "//", "/a//b", "/my.api", "/sandbox.html", "/.well-known", "/a b",
         "/my`api", "/%2e%2e", "/a?b", "/a#b", "/../openc3-api", "/my\napi"].each do |prefix|
          expect { MicroserviceModel.validate_route_prefix(prefix) }.to raise_error(RuntimeError, /Invalid ROUTE_PREFIX/), "accepted #{prefix.inspect}"
        end
      end

      it "rejects reserved prefixes regardless of case" do
        %w(/openc3-api /openc3-api/cable /script-api /tools /tools/base /files /files/myapi
           /login /js /css /fonts /icons /img /assets /auth /metrics /grafana /mcp /OPENC3-API Files).each do |prefix|
          expect { MicroserviceModel.validate_route_prefix(prefix) }.to raise_error(RuntimeError, /is reserved by COSMOS/), "accepted #{prefix.inspect}"
        end
      end
    end

    describe "create" do
      it "rejects an invalid prefix" do
        model = MicroserviceModel.new(name: "DEFAULT__USER__FILES_API", prefix: "files/myapi", ports: [[7791, 'TCP']], scope: "DEFAULT")
        expect { model.create }.to raise_error(RuntimeError, /is reserved by COSMOS/)
        expect(MicroserviceModel.get(name: "DEFAULT__USER__FILES_API")).to be_nil
      end

      it "stores the normalized prefix" do
        model = MicroserviceModel.new(name: "DEFAULT__USER__MYAPI", prefix: "myapi/", ports: [[7791, 'TCP']], scope: "DEFAULT")
        model.create
        expect(MicroserviceModel.get(name: "DEFAULT__USER__MYAPI")['prefix']).to eql "/myapi"
      end

      it "allows an update that keeps a stored prefix from before validation" do
        model = MicroserviceModel.new(name: "DEFAULT__USER__LEGACY", prefix: "/my.api", ports: [[7791, 'TCP']], scope: "DEFAULT")
        Store.hset(MicroserviceModel::PRIMARY_KEY, model.name, JSON.generate(model.as_json, allow_nan: true))

        model = MicroserviceModel.get_model(name: "DEFAULT__USER__LEGACY", scope: "DEFAULT")
        model.enabled = false
        model.update
        stored = MicroserviceModel.get(name: "DEFAULT__USER__LEGACY")
        expect(stored['enabled']).to be false
        expect(stored['prefix']).to eql "/my.api"
      end

      it "validates a prefix changed by an update" do
        model = MicroserviceModel.new(name: "DEFAULT__USER__MYAPI", prefix: "/myapi", ports: [[7791, 'TCP']], scope: "DEFAULT")
        model.create
        model.prefix = "/my.api"
        expect { model.update }.to raise_error(RuntimeError, /Invalid ROUTE_PREFIX/)
        expect(MicroserviceModel.get(name: "DEFAULT__USER__MYAPI")['prefix']).to eql "/myapi"
      end
    end

    describe "RESERVED_ROUTE_PREFIXES" do
      # Microservice routes are priority 3, below most built in traefik routers. A
      # built in PathPrefix(`/x`) would also match /xother, so every PathPrefix must
      # be followed by a '/' and start with a reserved segment, or it would take
      # requests meant for an accepted ROUTE_PREFIX such as /openc3-api-custom.
      it "covers every built in traefik PathPrefix rule, anchored to a segment" do
        files = Dir[File.expand_path(File.join(File.dirname(__FILE__), "../../../openc3-traefik/traefik*.yaml"))]
        expect(files.length).to eql 3
        files.each do |file|
          rules = File.readlines(file).grep(/\A\s*rule:/)
          prefixes = rules.join.scan(/PathPrefix\(`([^`]*)`\)/).flatten
          expect(prefixes).not_to be_empty
          prefixes.each do |prefix|
            match = prefix.match(%r{\A/([^/]+)/})
            expect(match).not_to be_nil, "#{File.basename(file)}: PathPrefix(`#{prefix}`) also matches #{prefix}other"
            expect(MicroserviceModel::RESERVED_ROUTE_PREFIXES).to include(match[1].downcase), "#{File.basename(file)}: '/#{match[1]}' is not reserved"
            expect { MicroserviceModel.validate_route_prefix("/#{match[1]}-custom") }.not_to raise_error
          end
        end
      end
    end

    describe "initialize" do
      it "requires name to be formatted SCOPE__TYPE__NAME" do
        expect { MicroserviceModel.new(name: "SCOPE", folder_name: "FOLDER", scope: "DEFAULT") }.to raise_error("name 'SCOPE' must be formatted as SCOPE__TYPE__NAME")
        expect { MicroserviceModel.new(name: "SCOPE__TYPE", folder_name: "FOLDER", scope: "DEFAULT") }.to raise_error("name 'SCOPE__TYPE' must be formatted as SCOPE__TYPE__NAME")
        expect { MicroserviceModel.new(name: "SCOPE__TYPE__NAME", folder_name: "FOLDER", scope: "DEFAULT") }.to raise_error("name 'SCOPE__TYPE__NAME' scope 'SCOPE' doesn't match scope parameter 'DEFAULT'")
        model = MicroserviceModel.new(folder_name: "TEST", name: "DEFAULT__TYPE__NAME", scope: "DEFAULT")
        expect(model.name).to eql "DEFAULT__TYPE__NAME"
      end
    end

    describe "as_json" do
      it "encodes all the input parameters" do
        model = MicroserviceModel.new(folder_name: "TEST", name: "DEFAULT__TYPE__NAME", scope: "DEFAULT")
        json = model.as_json()
        expect(json['name']).to eq "DEFAULT__TYPE__NAME"
        params = model.method(:initialize).parameters
        params.each do |type, name|
          # Scope isn't included in as_json as it is part of the key used to get the model
          next if name == :scope

          expect(json.key?(name.to_s)).to be true
        end
      end
    end

    describe "handle_config" do
      it "parses microservice specific keywords" do
        model = MicroserviceModel.new(folder_name: "TEST", name: "DEFAULT__TYPE__NAME", scope: "DEFAULT")

        parser = ConfigParser.new
        tf = Tempfile.new
        tf.puts "ENV KEY1 'VALUE 1'"
        tf.puts "ENV KEY2 'VALUE 2'"
        tf.puts "WORK_DIR #{Dir.pwd}"
        tf.puts "PORT 8888"
        tf.puts "PORT 9999 UDP"
        tf.puts "TOPIC TOPIC1"
        tf.puts "TOPIC TOPIC2"
        tf.puts "TARGET_NAME TARGET1"
        tf.puts "TARGET_NAME TARGET2"
        tf.puts "CMD ruby run.rb --switch"
        tf.puts "OPTION NAME1 VALUE1"
        tf.puts "OPTION NAME2 VALUE2"
        tf.close
        parser.parse_file(tf.path) do |keyword, params|
          model.handle_config(parser, keyword, params)
        end
        json = model.as_json()
        expect(json['env']).to include("KEY1" => "VALUE 1", "KEY2" => "VALUE 2")
        expect(json['work_dir']).to eql Dir.pwd
        expect(json['ports']).to eql [[8888, 'TCP'], [9999, 'UDP']]
        expect(json['topics']).to include("TOPIC1", "TOPIC2")
        expect(json['target_names']).to include("TARGET1", "TARGET2")
        expect(json['cmd']).to eql ["ruby", "run.rb", "--switch"]
        expect(json['options']).to include(["NAME1", "VALUE1"], ["NAME2", "VALUE2"])
        tf.unlink
      end

      it "replaces python executable in CMD with OPENC3_PYTHON_BIN" do
        ['python', 'python3', 'python3.11', 'python3.11.2'].each do |exe|
          model = MicroserviceModel.new(folder_name: "TEST", name: "DEFAULT__TYPE__NAME", scope: "DEFAULT")
          parser = ConfigParser.new
          tf = Tempfile.new
          tf.puts "CMD #{exe} start.py"
          tf.close
          parser.parse_file(tf.path) do |keyword, params|
            model.handle_config(parser, keyword, params)
          end
          expected_bin = ENV['OPENC3_PYTHON_BIN'] || '/openc3/python/.venv/bin/python'
          expect(model.as_json()['cmd']).to(eql([expected_bin, "start.py"]), "failed for exe: #{exe}")
          tf.unlink
        end
      end

      it "replaces python executable in CMD when given as a quoted single string" do
        model = MicroserviceModel.new(folder_name: "TEST", name: "DEFAULT__TYPE__NAME", scope: "DEFAULT")
        parser = ConfigParser.new
        tf = Tempfile.new
        tf.puts "CMD 'python start.py'"
        tf.close
        parser.parse_file(tf.path) do |keyword, params|
          model.handle_config(parser, keyword, params)
        end
        expected_bin = ENV['OPENC3_PYTHON_BIN'] || '/openc3/python/.venv/bin/python'
        expect(model.as_json()['cmd']).to eql [expected_bin, "start.py"]
        tf.unlink
      end

      it "validates ROUTE_PREFIX" do
        model = MicroserviceModel.new(folder_name: "TEST", name: "DEFAULT__TYPE__NAME", scope: "DEFAULT")
        parser = ConfigParser.new
        tf = Tempfile.new
        tf.puts "ROUTE_PREFIX myapi"
        tf.close
        parser.parse_file(tf.path) do |keyword, params|
          model.handle_config(parser, keyword, params)
        end
        expect(model.prefix).to eql "/myapi"
        tf.unlink

        tf = Tempfile.new
        tf.puts "ROUTE_PREFIX /openc3-api"
        tf.close
        expect {
          parser.parse_file(tf.path) do |keyword, params|
            model.handle_config(parser, keyword, params)
          end
        }.to raise_error(ConfigParser::Error, /is reserved by COSMOS/)
        tf.unlink
      end

      it "parses SECRET" do
        model = MicroserviceModel.new(folder_name: "TEST", name: "DEFAULT__TYPE__NAME", scope: "DEFAULT")
        parser = ConfigParser.new
        tf = Tempfile.new
        tf.puts 'SECRET ENV USERNAME ENV_USERNAME'
        tf.puts 'SECRET FILE KEY "/tmp/DATA/cert"'
        tf.close
        parser.parse_file(tf.path) do |keyword, params|
          model.handle_config(parser, keyword, params)
        end
        expect(model.as_json()['secrets']).to include(['ENV', 'USERNAME', 'ENV_USERNAME'],
                                                     ['FILE', 'KEY', '/tmp/DATA/cert'])
        tf.unlink
      end
    end

    describe "deploy" do
      it "does nothing if folder_name is undefined" do
        model = MicroserviceModel.new(name: "DEFAULT__TYPE__NAME", scope: "DEFAULT")
        model.create
        expect(Aws::S3::Client).not_to receive(:new)
        model.deploy(Dir.pwd, {})
      end

      it "creates and deploys a MicroserviceModel" do
        s3 = instance_double("Aws::S3::Client")
        allow(Aws::S3::Client).to receive(:new).and_return(s3)

        ENV['OPENC3_CLOUD'] = 'local' # Checksum should not be used
        scope = "DEFAULT"
        folder = "EXAMPLE"
        name = "#{scope}__USER__#{folder}"
        dir = File.join(SPEC_DIR, "install")
        expect(s3).to receive(:put_object).with(
          bucket: 'config',
          key: "#{scope}/microservices/#{name}/example_target.rb",
          body: anything,
          cache_control: nil,
          content_type: nil,
          metadata: nil
        )

        model = MicroserviceModel.new(folder_name: folder, name: name, scope: scope, plugin: 'PLUGIN')
        model.create
        model.deploy(dir, {})

        config = ConfigTopic.read(scope: 'DEFAULT')
        expect(config[0][1]['kind']).to eql 'created'
        expect(config[0][1]['type']).to eql 'microservice'
        expect(config[0][1]['name']).to eql name
        expect(config[0][1]['plugin']).to eql 'PLUGIN'
      end
    end

    describe "cleanup" do
      it "clears both metric rows on the configured shard after the model is deleted" do
        name = 'DEFAULT__USER__EXAMPLE'
        model = MicroserviceModel.new(folder_name: 'EXAMPLE', name: name, scope: 'DEFAULT', plugin: 'PLUGIN', db_shard: 2)
        # Uninstall removes the configuration before invoking cleanup.
        expect(Store.hget('openc3_microservices', name)).to be_nil
        shard_store = double('ShardStore')
        expect(EphemeralStore).to receive(:instance).with(db_shard: 2).twice.and_return(shard_store)
        expect(shard_store).to receive(:hdel).with("DEFAULT#{MetricModel::PRIMARY_KEY}", name)
        expect(shard_store).to receive(:hdel).with("DEFAULT#{MetricModel::PROCESS_PRIMARY_KEY}", name)

        model.cleanup
      end
    end

    describe "undeploy" do
      it "calls destroy on a deployed MicroserviceModel" do
        s3 = instance_double("Aws::S3::Client")
        allow(Aws::S3::Client).to receive(:new).and_return(s3)
        options = OpenStruct.new
        options.key = "blah"
        objs = double("Object", :contents => [options], is_truncated: false)

        scope = "DEFAULT"
        folder = "EXAMPLE"
        name = "#{scope}__USER__#{folder}"
        expect(s3).to receive(:list_objects_v2).with({bucket: 'config', max_keys: 1000, prefix: "#{scope}/microservices/#{name}/", continuation_token: nil}).and_return(objs)
        expect(s3).to receive(:delete_objects).with(bucket: 'config', delete: { objects: [{ key: "blah" }] })

        model = MicroserviceModel.new(folder_name: folder, name: name, scope: scope, plugin: 'PLUGIN')
        model.undeploy

        config = ConfigTopic.read(scope: 'DEFAULT')
        expect(config[0][1]['kind']).to eql 'deleted'
        expect(config[0][1]['type']).to eql 'microservice'
        expect(config[0][1]['name']).to eql name
        expect(config[0][1]['plugin']).to eql 'PLUGIN'
      end
    end

    describe "runtime_python_env" do
      it "sets per-plugin venv env vars when plugin venv directory exists" do
        model = MicroserviceModel.new(
          folder_name: "TEST", name: "DEFAULT__TYPE__NAME",
          scope: "DEFAULT", plugin: "my-plugin__0", needs_dependencies: true
        )
        venv_dir = "/gems/plugin_venvs/DEFAULT__my-plugin__0/.venv"
        allow(File).to receive(:directory?).with(venv_dir).and_return(true)
        allow(File).to receive(:exist?).and_call_original
        allow(File).to receive(:exist?).with(File.join(File.dirname(venv_dir), ".uv_managed")).and_return(true)
        allow(Dir).to receive(:glob).with("#{venv_dir}/lib/python*/site-packages").and_return(["#{venv_dir}/lib/python3.12/site-packages"])

        env = model.runtime_python_env
        expect(env['VIRTUAL_ENV']).to eq(venv_dir)
        expect(env['PYTHONUSERBASE']).to eq(venv_dir)
        expect(env['PYTHONPATH']).to eq("#{venv_dir}/lib/python3.12/site-packages")
      end

      it "falls back to shared python_packages when no plugin venv exists" do
        model = MicroserviceModel.new(
          folder_name: "TEST", name: "DEFAULT__TYPE__NAME",
          scope: "DEFAULT", plugin: "my-plugin__0", needs_dependencies: true
        )
        venv_dir = "/gems/plugin_venvs/DEFAULT__my-plugin__0/.venv"
        allow(File).to receive(:directory?).with(venv_dir).and_return(false)

        env = model.runtime_python_env
        expect(env['VIRTUAL_ENV']).to be_nil
        expect(env['PYTHONUSERBASE']).to eq('/gems/python_packages')
      end

      it "falls back to shared python_packages when uvinstall left a partial venv" do
        model = MicroserviceModel.new(
          folder_name: "TEST", name: "DEFAULT__TYPE__NAME",
          scope: "DEFAULT", plugin: "my-plugin__0", needs_dependencies: true
        )
        # .venv without .uv_managed: uvinstall started but never finished
        venv_dir = "/gems/plugin_venvs/DEFAULT__my-plugin__0/.venv"
        allow(File).to receive(:directory?).with(venv_dir).and_return(true)
        allow(File).to receive(:exist?).and_call_original
        allow(File).to receive(:exist?).with(File.join(File.dirname(venv_dir), ".uv_managed")).and_return(false)

        env = model.runtime_python_env
        expect(env['VIRTUAL_ENV']).to be_nil
        expect(env['PYTHONUSERBASE']).to eq('/gems/python_packages')
      end

      it "does not set venv vars when needs_dependencies is false" do
        model = MicroserviceModel.new(
          folder_name: "TEST", name: "DEFAULT__TYPE__NAME",
          scope: "DEFAULT", plugin: "my-plugin__0", needs_dependencies: false
        )

        env = model.runtime_python_env
        expect(env['VIRTUAL_ENV']).to be_nil
        expect(env['PYTHONUSERBASE']).to be_nil
      end
    end

    describe "shared resource" do
      before(:each) do
        allow(Logger).to receive(:info)
      end

      def parse(model, *lines)
        parser = ConfigParser.new
        tf = nil
        tf = Tempfile.new
        lines.each { |line| tf.puts line }
        tf.close
        parser.parse_file(tf.path) do |keyword, params|
          model.handle_config(parser, keyword, params)
        end
      ensure
        tf&.unlink
      end

      it "parses SHARED_RESOURCE" do
        model = MicroserviceModel.new(name: "DEFAULT__USER__CTRL", scope: "DEFAULT")
        parse(model, "SHARED_RESOURCE chamber")
        expect(model.shared_resource).to eql "CHAMBER"
        expect(model.as_json['shared_resource']).to eql "CHAMBER"
        expect { parse(model, "SHARED_RESOURCE") }.to raise_error(ConfigParser::Error)
        expect { parse(model, "SHARED_RESOURCE BAD__NAME") }.to raise_error(ConfigParser::Error, /Invalid shared resource name/)
      end

      it "joins the shared resource when created and leaves when destroyed" do
        model = MicroserviceModel.new(name: "DEFAULT__USER__CTRL", shared_resource: "CHAMBER", shard: 2, scope: "DEFAULT")
        model.create
        record = SharedResourceModel.get("CHAMBER")
        expect(record['owner']).to eql "DEFAULT"
        expect(record['members']['DEFAULT']).to eql [{ 'type' => 'MICROSERVICE', 'name' => 'DEFAULT__USER__CTRL', 'shard' => 2 }]
        # Updates (start / stop) don't touch the shared resource
        expect(SharedResourceModel).not_to receive(:add_member)
        model.enabled = false
        model.update
        MicroserviceModel.get_model(name: "DEFAULT__USER__CTRL", scope: "DEFAULT").destroy
        expect(SharedResourceModel.get("CHAMBER")).to be_nil
      end

      it "leaves the shared resource if the create fails" do
        MicroserviceModel.new(name: "DEFAULT__USER__CTRL", scope: "DEFAULT").create
        model = MicroserviceModel.new(name: "DEFAULT__USER__CTRL", shared_resource: "CHAMBER", scope: "DEFAULT")
        expect { model.create }.to raise_error(/already exists/)
        expect(SharedResourceModel.get("CHAMBER")).to be_nil

        # Membership from before the failed create is kept
        SharedResourceModel.add_member("CHAMBER", scope: "DEFAULT", type: "MICROSERVICE", member_name: "DEFAULT__USER__CTRL")
        expect { model.create }.to raise_error(/already exists/)
        expect(SharedResourceModel.member?("CHAMBER", scope: "DEFAULT", type: "MICROSERVICE", member_name: "DEFAULT__USER__CTRL")).to be true
      end

      it "uses the interface and router member types" do
        MicroserviceModel.new(name: "DEFAULT__INTERFACE__INT", shared_resource: "CHAMBER", scope: "DEFAULT").create
        MicroserviceModel.new(name: "DEFAULT__ROUTER__ROUTE", shared_resource: "CHAMBER", scope: "DEFAULT").create
        types = SharedResourceModel.get("CHAMBER")['members']['DEFAULT'].map { |member| member['type'] }
        expect(types).to eql %w(INTERFACE ROUTER)
      end

      it "doesn't use the shared resource without the keyword" do
        expect(SharedResourceModel).not_to receive(:add_member)
        expect(SharedResourceModel).not_to receive(:remove_member)
        model = MicroserviceModel.new(name: "DEFAULT__USER__CTRL", scope: "DEFAULT")
        model.create
        model.destroy
      end
    end
  end
end
