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
require 'openc3/models/scope_model'
require 'openc3/utilities/s3_autoload'

module OpenC3
  describe ScopeModel do
    before(:each) do
      mock_redis()
    end

    describe "self.get" do
      it "returns the specified scope" do
        default_time = Time.now.to_nsec_from_epoch
        model = ScopeModel.new(name: "DEFAULT")
        model.create
        sleep 0.1
        other_time = Time.now.to_nsec_from_epoch
        model = ScopeModel.new(name: "OTHER")
        model.create
        target = ScopeModel.get(name: "DEFAULT")
        expect(target["name"]).to eql "DEFAULT"
        expect(target["updated_at"]).to be_within(10_000_000).of(default_time)
        target = ScopeModel.get(name: "OTHER")
        expect(target["name"]).to eql "OTHER"
        expect(target["updated_at"]).to be_within(10_000_000).of(other_time)
      end
    end

    describe "self.names" do
      it "returns all scope names" do
        model = ScopeModel.new(name: "DEFAULT")
        model.create
        model = ScopeModel.new(name: "OTHER")
        model.create
        names = ScopeModel.names()
        # contain_exactly doesn't care about ordering and neither do we
        expect(names).to contain_exactly("DEFAULT", "OTHER")
      end
    end

    describe "self.all" do
      it "returns all the parsed scopes" do
        model = ScopeModel.new(name: "DEFAULT")
        model.create
        model = ScopeModel.new(name: "OTHER")
        model.create
        all = ScopeModel.all()
        expect(all.keys).to contain_exactly("DEFAULT", "OTHER")
      end
    end

    describe "self.get_model" do
      it "returns nil if the model is not found" do
        model = ScopeModel.get_model(name: "NOPE")
        expect(model).to be nil
      end

      it "returns the model" do
        ScopeModel.new(name: "DEFAULT",
                       text_log_cycle_time: 1,
                       text_log_cycle_size: 2,
                       text_log_retain_time: 3,
                       tool_log_retain_time: 4,
                       cleanup_poll_time: 5,
                       command_authority: true,
                       critical_commanding: "NORMAL",
                       critical_cmd_approvers: 2,
                       updated_at: 6,
                      ).create()
        model = ScopeModel.get_model(name: "DEFAULT")
        expect(model.text_log_cycle_time).to eql 1
        expect(model.text_log_cycle_size).to eql 2
        expect(model.text_log_retain_time).to eql 3
        expect(model.tool_log_retain_time).to eql 4
        expect(model.cleanup_poll_time).to eql 5
        expect(model.command_authority).to eql true
        expect(model.critical_commanding).to eql "NORMAL"
        expect(model.critical_cmd_approvers).to eql 2
        # model.updated_at is going to be time now
      end
    end

    describe "initialize" do
      it "defaults critical_cmd_approvers to 1" do
        expect(ScopeModel.new(name: "DEFAULT").critical_cmd_approvers).to eql 1
        expect(ScopeModel.new(name: "DEFAULT", critical_cmd_approvers: nil).critical_cmd_approvers).to eql 1
      end

      it "converts critical_cmd_approvers to an integer" do
        expect(ScopeModel.new(name: "DEFAULT", critical_cmd_approvers: "3").critical_cmd_approvers).to eql 3
      end

      it "raises on non-integer critical_cmd_approvers" do
        [1.9, 2.0, "2oops", "1.9", "", " ", "-1", true].each do |value|
          expect { ScopeModel.new(name: "DEFAULT", critical_cmd_approvers: value) }.to raise_error(/Invalid value for critical_cmd_approvers/)
        end
      end

      it "raises on critical_cmd_approvers less than 1" do
        expect { ScopeModel.new(name: "DEFAULT", critical_cmd_approvers: 0) }.to raise_error(/Invalid value for critical_cmd_approvers: 0 \(must be 1 to 10\)/)
      end

      it "raises on non-integer critical_cmd_approvers" do
        ['', 'abc', '2.5'].each do |value|
          expect { ScopeModel.new(name: "DEFAULT", critical_cmd_approvers: value) }.to raise_error(RuntimeError, /Invalid value for critical_cmd_approvers: #{Regexp.escape(value)} \(must be 1 to 10\)/)
        end
        # Base 10, not octal
        expect(ScopeModel.new(name: "DEFAULT", critical_cmd_approvers: "010").critical_cmd_approvers).to eql 10
      end

      it "allows up to 10 critical_cmd_approvers" do
        expect(ScopeModel.new(name: "DEFAULT", critical_cmd_approvers: 10).critical_cmd_approvers).to eql 10
        expect { ScopeModel.new(name: "DEFAULT", critical_cmd_approvers: 11) }.to raise_error(/Invalid value for critical_cmd_approvers: 11 \(must be 1 to 10\)/)
      end
    end

    describe "create" do
      it "raises on invalid characters in the scope name" do
        model = ScopeModel.new(name: "INVALID:SCOPE")
        expect { model.create() }.to raise_error(/Invalid scope name: INVALID:SCOPE/)
      end

      it "raises on double underscores in the scope name" do
        model = ScopeModel.new(name: "BAD__SCOPE")
        expect { model.create() }.to raise_error(/Invalid scope name: BAD__SCOPE \(double underscore not allowed\)/)
      end

      it "raises on a trailing double underscore in the scope name" do
        model = ScopeModel.new(name: "SCOPE__")
        expect { model.create() }.to raise_error(/double underscore not allowed/)
      end

      it "allows a single underscore in the scope name" do
        model = ScopeModel.new(name: "GOOD_SCOPE")
        expect { model.create() }.to_not raise_error
        expect(ScopeModel.names()).to include("GOOD_SCOPE")
      end

      it "raises unless the scope name starts with a letter" do
        %w(1SAT _SAT -SAT).each do |name|
          expect { ScopeModel.new(name: name).create() }.to raise_error(/Invalid scope name: #{name} \(must start with a letter\)/)
        end
        expect(ScopeModel.names()).to_not include("1SAT")
      end

      it "raises on a newline in the scope name" do
        expect { ScopeModel.new(name: "GOOD\nBAD").create() }.to raise_error(/Invalid scope name/)
      end

      it "still updates a scope created before scope names had to start with a letter" do
        Store.hset('openc3_scopes', '1SAT', JSON.generate({ 'name' => '1SAT' }))
        model = ScopeModel.get_model(name: "1SAT")
        model.text_log_cycle_time = 100
        expect { model.update() }.to_not raise_error
        expect(ScopeModel.get_model(name: "1SAT").text_log_cycle_time).to eql 100
      end
    end

    describe "enabled" do
      it "defaults to enabled, including scopes stored before the setting existed" do
        expect(ScopeModel.new(name: "OTHER").enabled).to be true
        Store.hset('openc3_scopes', 'OLD', JSON.generate({ 'name' => 'OLD' }))
        expect(ScopeModel.get_model(name: "OLD").enabled).to be true
        expect(ScopeModel.enabled?("OLD")).to be true
      end

      it "accepts string values" do
        expect(ScopeModel.new(name: "OTHER", enabled: "false").enabled).to be false
        expect(ScopeModel.new(name: "OTHER", enabled: "true").enabled).to be true
      end

      it "lists the disabled scopes" do
        ScopeModel.new(name: "DEFAULT").create
        ScopeModel.new(name: "ON").create
        ScopeModel.new(name: "OFF", enabled: false).create
        expect(ScopeModel.disabled_scopes).to eql ["OFF"]
        expect(ScopeModel.enabled?("ON")).to be true
        expect(ScopeModel.enabled?("OFF")).to be false
        expect(ScopeModel.enabled?("MISSING")).to be true
        expect(ScopeModel.get_model(name: "OFF").as_json['enabled']).to be false
      end

      it "doesn't allow the DEFAULT scope to be disabled" do
        model = ScopeModel.new(name: "DEFAULT")
        model.create
        model.enabled = false
        expect { model.update }.to raise_error("DEFAULT scope cannot be disabled")
        expect(ScopeModel.enabled?("DEFAULT")).to be true
      end
    end

    describe "update" do
      it "updates command_authority and works in core" do
        model = ScopeModel.new(name: "DEFAULT", command_authority: true, critical_commanding: "ALL", updated_at: 12345)
        model.create()
        json = model.as_json()
        expect(json['command_authority']).to eql true
        expect(json['critical_commanding']).to eql "ALL"
        model.command_authority = false
        model.critical_commanding = "OFF"
        model.update()
        json = model.as_json()
        expect(json['command_authority']).to eql false
        expect(json['critical_commanding']).to eql "OFF"
      end
    end

    describe "as_json" do
      it "encodes all the input parameters" do
        model = ScopeModel.new(name: "DEFAULT", updated_at: 12345)
        json = model.as_json()
        expect(json['name']).to eql "DEFAULT"
        expect(json['updated_at']).to eql 12345
        expect(json['critical_cmd_approvers']).to eql 1
        expect(json['enabled']).to be true
      end
    end

    describe "deploy" do
      it "deploys the microservices" do
        dir = File.join(SPEC_DIR, "install")
        model = ScopeModel.new(name: "DEFAULT", updated_at: 12345)
        model.create
        model.deploy(dir, {})
        # Ensure scope_model creates the UNKNOWN target and streams
        target = TargetModel.get(name: "UNKNOWN", scope: "DEFAULT")
        expect(target["name"]).to eql "UNKNOWN"
        # and the limits group microservice which publishes each target's LIMITS_GROUP under SCOPEMULTI
        limits_group = MicroserviceModel.get_model(name: "DEFAULT__LIMITSGROUP__DEFAULT", scope: "DEFAULT")
        expect(limits_group.cmd).to eql ["ruby", "limits_group_microservice.rb", "DEFAULT__LIMITSGROUP__DEFAULT"]
        expect(limits_group.parent).to eql "DEFAULT__SCOPEMULTI__DEFAULT"
        multi = MicroserviceModel.get_model(name: "DEFAULT__SCOPEMULTI__DEFAULT", scope: "DEFAULT")
        expect(multi.cmd).to include("DEFAULT__LIMITSGROUP__DEFAULT")
        # Every scope gets a DEFAULT bridge_microservice (the Iroh hub)
        bridge = MicroserviceModel.get_model(name: "DEFAULT__BRIDGE__DEFAULT", scope: "DEFAULT")
        expect(bridge).to_not be_nil
        expect(bridge.cmd[1]).to eql "bridge_microservice.py"
        expect(bridge.options).to include(["BRIDGE_NAME", "DEFAULT"])
        # Core has no TSDB Partitions Microservice
        expect(MicroserviceModel.get_model(name: "DEFAULT__TSDBPARTITIONS__DEFAULT", scope: "DEFAULT")).to be_nil
      end

      it "deploys the TSDB Partitions Microservice for the DEFAULT scope of Enterprise only" do
        stub_const("OpenC3::ScopeModel::ENTERPRISE", true)
        dir = File.join(SPEC_DIR, "install")
        %w(DEFAULT OTHER).each do |name|
          model = ScopeModel.new(name: name, updated_at: 12345)
          model.create
          model.deploy(dir, {})
        end
        microservice = MicroserviceModel.get_model(name: "DEFAULT__TSDBPARTITIONS__DEFAULT", scope: "DEFAULT")
        expect(microservice.cmd).to eql ["ruby", "tsdb_partitions_microservice.rb", "DEFAULT__TSDBPARTITIONS__DEFAULT"]
        expect(microservice.work_dir).to eql "/openc3-enterprise/lib/openc3-enterprise/microservices"
        expect(microservice.parent).to be_nil
        expect(MicroserviceModel.get_model(name: "OTHER__TSDBPARTITIONS__OTHER", scope: "OTHER")).to be_nil
      end
    end

    describe "seed_database" do
      before(:each) do
        # apply_defaults reports what it did on stdout; keep the spec output clean
        allow($stdout).to receive(:puts)
      end

      def deploy_default_scope
        model = ScopeModel.new(name: "DEFAULT", updated_at: 12345)
        model.create
        model.deploy(File.join(SPEC_DIR, "install"), {})
      end

      it "defaults the settings it owns" do
        deploy_default_scope()
        expect(SettingModel.get(name: "news_feed")['data']).to be true
        expect(SettingModel.get(name: "source_url")['data']).to eql "https://github.com/OpenC3/cosmos"
        expect(SettingModel.get(name: "rubygems_url")['data']).to eql RubygemsUrl::DEFAULT
      end

      it "doesn't clobber settings seeded from the environment" do
        # `openc3cli initsettings` runs before the first plugin load creates the
        # scope, so seed_database must not discard what it wrote
        SettingModel.apply_defaults(env: { 'OPENC3_SETTING_NEWS_FEED' => 'false',
                                          'OPENC3_SETTING_SOURCE_URL' => 'https://git.example.com/cosmos' })
        deploy_default_scope()
        expect(SettingModel.get(name: "news_feed")['data']).to be false
        expect(SettingModel.get(name: "source_url")['data']).to eql "https://git.example.com/cosmos"
      end

      it "leaves the seeded value in charge on later inits" do
        # Without the guard the provenance record would disagree with Redis and
        # every later init would report an Admin Console edit that never happened
        SettingModel.apply_defaults(env: { 'OPENC3_SETTING_NEWS_FEED' => 'false' })
        deploy_default_scope()
        expect(SettingModel.apply_defaults(env: { 'OPENC3_SETTING_NEWS_FEED' => 'true' })).to eql ['news_feed']
        expect(SettingModel.get(name: "news_feed")['data']).to be true
      end

      it "doesn't revert an Admin Console edit on a second deploy" do
        deploy_default_scope()
        SettingModel.set({ name: "news_feed", data: false }, scope: "DEFAULT")
        ScopeModel.new(name: "OTHER").deploy(File.join(SPEC_DIR, "install"), {})
        expect(SettingModel.get(name: "news_feed")['data']).to be false
      end
    end

    describe "destroy" do
      it "destroys the scope and all microservices" do
        s3 = instance_double("Aws::S3::Client")
        allow(Aws::S3::Client).to receive(:new).and_return(s3)
        options = OpenStruct.new
        options.key = "blah"
        objs = double("Object", :contents => [options], is_truncated: false)

        scope = "TEST"
        allow(s3).to receive(:list_objects_v2).and_return(objs)
        allow(s3).to receive(:delete_object).with(bucket: 'config', key: "blah")

        dir = File.join(SPEC_DIR, "install")
        model = ScopeModel.new(name: scope, updated_at: 12345)
        model.create
        model.deploy(dir, {})

        topics = EphemeralStore.scan_each(match: "#{scope}*", type: 'hash', count: 100).to_a.uniq.sort
        expect(topics).to eql(['TEST__openc3_targets'])
        topics = EphemeralStore.scan_each(match: "#{scope}*", type: 'stream', count: 100).to_a.uniq.sort
        expect(topics).to eql([])
        model.destroy
        topics = EphemeralStore.scan_each(match: "#{scope}*", type: 'hash', count: 100).to_a.uniq.sort
        expect(topics).to eql([])
        topics = EphemeralStore.scan_each(match: "#{scope}*", type: 'stream', count: 100).to_a.uniq.sort
        expect(topics).to eql([])
      end
    end

    describe "multiple db_shards" do
      it "deletes the UNKNOWN target topics from its db_shard" do
        s3 = instance_double("Aws::S3::Client")
        allow(Aws::S3::Client).to receive(:new).and_return(s3)
        objs = double("Object", :contents => [], is_truncated: false)
        allow(s3).to receive(:list_objects_v2).and_return(objs)

        model = ScopeModel.new(name: "TEST", updated_at: 12345)
        model.create
        model.deploy(File.join(SPEC_DIR, "install"), {})
        # Move the UNKNOWN target to db_shard 1
        TargetModel.new(name: "UNKNOWN", scope: "TEST", db_shard: 1).update
        ephemeral1 = EphemeralStore.instance(db_shard: 1)
        ephemeral1.write_topic("TEST__COMMAND__{UNKNOWN}__UNKNOWN", { 'data' => 1 })
        ephemeral1.write_topic("TEST__TELEMETRY__{UNKNOWN}__UNKNOWN", { 'data' => 1 })
        model.destroy
        expect(ephemeral1.exists?("TEST__COMMAND__{UNKNOWN}__UNKNOWN")).to be false
        expect(ephemeral1.exists?("TEST__TELEMETRY__{UNKNOWN}__UNKNOWN")).to be false
      end
    end
  end
end
