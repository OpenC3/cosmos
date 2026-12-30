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
#
# A portion of this file was funded by Blue Origin Enterprises, L.P.
# See https://github.com/OpenC3/cosmos/pull/1953

require 'spec_helper'
require 'fileutils'
require 'openc3/models/target_model'
require 'openc3/packets/packet'
require 'openc3/models/microservice_model'
require 'openc3/utilities/aws_bucket'
require 'openc3/utilities/s3_autoload'

module OpenC3
  AwsS3Client = 'Aws::S3::Client'

  describe TargetModel, type: :model do
    @fsys_s3 = false
    before(:all) do |example|
      # These tests work if there's a local S3 or a S3 (versitygw) service available. To enable
      # access to S3 (versitygw) for testing, change the compose.yaml services stanza to:
      #
      # services:
      #   openc3-buckets:
      #     ports:
      #       - "127.0.0.1:9000:9000"
      begin
        sock = Socket.new(Socket::Constants::AF_INET, Socket::Constants::SOCK_STREAM, 0)
        sock.bind(Socket.pack_sockaddr_in(9000, '127.0.0.1')) #raise if listening
        sock.close
        @fsys_s3 = true
        Logger.info("No S3 listener - using local_s3 client")
      rescue Errno::EADDRINUSE;
        Logger.info("Found listener on port 9000; presumably versitygw")
      end

    rescue Seahorse::Client::NetworkingError, Aws::Errors::NoSuchEndpointError => e
      # We'll just skip them all if we get a networking error.
      example.skip e.message
    end

    before(:each) do
      mock_redis()
      #model = ScopeModel.new(name: "DEFAULT")
      #model.create
      local_s3() if @fsys_s3
      @bucket = Bucket.getClient.create("config")
    end

    after(:each) do
      Bucket.getClient.delete(@bucket) if @bucket
      local_s3_unset()
    end

    after(:all) do
      Bucket.getClient.delete(@bucket) if @bucket
      local_s3_unset()
    end

    describe "self.get" do
      it "returns the specified model" do
        model = TargetModel.new(folder_name: "TEST", name: "TEST2", scope: "DEFAULT")
        model.create
        model = TargetModel.new(folder_name: "SPEC", name: "SPEC", scope: "DEFAULT")
        model.create
        target = TargetModel.get(name: "TEST2", scope: "DEFAULT")
        expect(target["name"]).to eql "TEST2"
        expect(target["folder_name"]).to eql "TEST"
      end
    end

    describe "self.names" do
      it "returns all model names" do
        model = TargetModel.new(folder_name: "TEST", name: "TEST", scope: "DEFAULT")
        model.create
        model = TargetModel.new(folder_name: "SPEC", name: "SPEC", scope: "DEFAULT")
        model.create
        model = TargetModel.new(folder_name: "OTHER", name: "OTHER", scope: "OTHER")
        model.create
        names = TargetModel.names(scope: "DEFAULT")
        # contain_exactly doesn't care about ordering and neither do we
        expect(names).to contain_exactly("TEST", "SPEC")
        names = TargetModel.names(scope: "OTHER")
        expect(names).to contain_exactly("OTHER")
      end
    end

    describe "self.all" do
      it "returns all the parsed targets" do
        model = TargetModel.new(folder_name: "TEST", name: "TEST", scope: "DEFAULT")
        model.create
        model = TargetModel.new(folder_name: "SPEC", name: "SPEC", scope: "DEFAULT")
        model.create
        all_targs = TargetModel.all(scope: "DEFAULT")
        expect(all_targs).to_not be_nil
        expect(all_targs.keys).to contain_exactly("TEST", "SPEC")
      end
    end

    describe "render" do
      it "renders" do
        template = '_template.erb'
        model = TargetModel.new(folder_name: "INST", name: "INST", scope: "DEFAULT")
        model.create
        Dir.mktmpdir do |tmpdir|
          tf = File.open(File.join(tmpdir, template), 'w')
          tf.puts "CMD_LOG_CYCLE_TIME 1"
          tf.close
          rendered_result = model.render(File.expand_path(tf.path), {locals: {opt1: '1', opt2: '2', opt3: '3'}})
          expect(rendered_result.encode('ascii-8bit')).to eql("CMD_LOG_CYCLE_TIME 1\n") # because it's not rendering?
        end
      end
    end

    # self.all_modified & self.download aren't unit tested because it's basically just mocking the entire S3 API

    describe "self.all_modified" do
      it "returns all the modified targets" do
        model = TargetModel.new(folder_name: "INST", name: "INST", scope: "DEFAULT")
        model.create
        model = TargetModel.new(folder_name: "SPEC", name: "SPEC", scope: "DEFAULT")
        model.create
        all_targs = TargetModel.all_modified(scope: "DEFAULT")
        expect(all_targs.keys).to contain_exactly("INST", "SPEC")
      end
    end

    describe "self.modified_files" do
      it "returns all the modified files" do
        model = TargetModel.new(folder_name: "TEST", name: "TEST", scope: "DEFAULT")
        model.create
        model = TargetModel.new(folder_name: "SPEC", name: "SPEC", scope: "DEFAULT")
        model.create
        mods = TargetModel.modified_files('TEST', scope: "DEFAULT")
        expect(mods).to match_array([]) # return empty array when none modified
      end

      it "returns bucket files as scope relative names" do
        model = TargetModel.new(folder_name: "TEST", name: "TEST", scope: "DEFAULT")
        model.create
        Bucket.getClient().put_object(bucket: ENV['OPENC3_CONFIG_BUCKET'],
          key: "DEFAULT/targets_modified/TEST/procedures/new.rb", body: "puts 'hi'")
        mods = TargetModel.modified_files('TEST', scope: "DEFAULT")
        expect(mods).to match_array(["TEST/procedures/new.rb"])
      end

      it "combines local mode files with bucket only files" do
        model = TargetModel.new(folder_name: "TEST", name: "TEST", scope: "DEFAULT")
        model.create
        Bucket.getClient().put_object(bucket: ENV['OPENC3_CONFIG_BUCKET'],
          key: "DEFAULT/targets_modified/TEST/target.txt", body: "IGNORE_PARAMETER CCSDSVER")
        # LocalMode reports target relative paths and only knows about files
        # COSMOS wrote locally, not one placed directly in the bucket
        expect(LocalMode).to receive(:modified_files).with('TEST', scope: "DEFAULT")
          .and_return(["screens/blah.txt"])
        ENV['OPENC3_LOCAL_MODE'] = '1'
        begin
          mods = TargetModel.modified_files('TEST', scope: "DEFAULT")
        ensure
          ENV.delete('OPENC3_LOCAL_MODE')
        end
        expect(mods).to match_array(["TEST/screens/blah.txt", "TEST/target.txt"])
      end
    end

    describe "self.delete_modified" do
      it "returns all the deleted or modified whatnots" do
        model = TargetModel.new(folder_name: "TEST", name: "TEST", scope: "DEFAULT")
        model.create
        model = TargetModel.new(folder_name: "SPEC", name: "SPEC", scope: "DEFAULT")
        model.create
        dels = TargetModel.delete_modified('TEST', scope: "DEFAULT")
        expect(dels).to match_array([] )# return empty array when none modified
      end

      it "deletes only the given files via TargetFile when a files list is passed" do
        allow(TargetModel).to receive(:modified_files).with('TEST', scope: "DEFAULT")
          .and_return(["TEST/screens/a.txt", "TEST/lib/b.rb", "TEST/lib/c.rb"])
        expect(OpenC3::TargetFile).to receive(:destroy).with("DEFAULT", "TEST/screens/a.txt")
        expect(OpenC3::TargetFile).to receive(:destroy).with("DEFAULT", "TEST/lib/b.rb")
        TargetModel.delete_modified('TEST', scope: "DEFAULT", files: ["TEST/screens/a.txt", "TEST/lib/b.rb*"])
      end

      it "ignores files that are not modified files of the target" do
        allow(TargetModel).to receive(:modified_files).with('TEST', scope: "DEFAULT")
          .and_return(["TEST/screens/a.txt"])
        expect(OpenC3::TargetFile).to_not receive(:destroy)
        TargetModel.delete_modified('TEST', scope: "DEFAULT", files: [
          "TEST/../../OTHER/targets_modified/INST/procedures/x.rb",
          "../../OTHER/targets_modified/INST/procedures/x.rb",
          "OTHER_TARGET/screens/a.txt",
          { "not" => "a string" },
        ])
      end

      it "rejects an invalid target_name" do
        expect { TargetModel.delete_modified('../OTHER', scope: "DEFAULT") }.to raise_error(ArgumentError)
        expect { TargetModel.delete_modified('A/B', scope: "DEFAULT") }.to raise_error(ArgumentError)
      end

      it "falls back to deleting all modified files when the files list is empty" do
        # Empty list takes the original (delete-all) path, not the per-file path
        expect(OpenC3::TargetFile).to_not receive(:destroy)
        model = TargetModel.new(folder_name: "TEST", name: "TEST", scope: "DEFAULT")
        model.create
        TargetModel.delete_modified('TEST', scope: "DEFAULT", files: [])
      end
    end

    describe "self.plugin_version_label" do
      it "returns the plugin name and version derived from the plugin instance name" do
        model = TargetModel.new(folder_name: "TEST", name: "TEST", scope: "DEFAULT",
          plugin: "openc3-cosmos-demo-7.2.0.gem__0")
        model.create
        expect(TargetModel.plugin_version_label("TEST", scope: "DEFAULT")).to eql("openc3-cosmos-demo 7.2.0")
      end

      it "returns nil when the target does not exist" do
        expect(TargetModel.plugin_version_label("NOPE", scope: "DEFAULT")).to be_nil
      end

      it "returns nil when the target has no plugin" do
        model = TargetModel.new(folder_name: "TEST", name: "TEST", scope: "DEFAULT")
        model.create
        expect(TargetModel.plugin_version_label("TEST", scope: "DEFAULT")).to be_nil
      end

      it "returns nil when the plugin name has no version segment" do
        model = TargetModel.new(folder_name: "TEST", name: "TEST", scope: "DEFAULT",
          plugin: "singleword__0")
        model.create
        expect(TargetModel.plugin_version_label("TEST", scope: "DEFAULT")).to be_nil
      end
    end

    describe "self.plugin_name_version" do
      it "splits a plugin instance name into base name and version" do
        expect(TargetModel.plugin_name_version("openc3-cosmos-demo-7.2.0.gem__0")).to eql(["openc3-cosmos-demo", "7.2.0"])
      end

      it "drops the .gem extension when no instance suffix is present" do
        expect(TargetModel.plugin_name_version("openc3-cosmos-demo-7.2.0.gem")).to eql(["openc3-cosmos-demo", "7.2.0"])
      end

      it "returns nil for nil, empty, or version-less names" do
        expect(TargetModel.plugin_name_version(nil)).to be_nil
        expect(TargetModel.plugin_name_version("")).to be_nil
        expect(TargetModel.plugin_name_version("singleword__0")).to be_nil
      end
    end

    describe "self.plugin_base_name" do
      it "returns the version-stripped base name for the target's plugin" do
        model = TargetModel.new(folder_name: "TEST", name: "TEST", scope: "DEFAULT",
          plugin: "openc3-cosmos-demo-7.2.0.gem__0")
        model.create
        expect(TargetModel.plugin_base_name("TEST", scope: "DEFAULT")).to eql("openc3-cosmos-demo")
      end

      it "is stable across version upgrades (only the version segment changes)" do
        model = TargetModel.new(folder_name: "TEST", name: "TEST", scope: "DEFAULT",
          plugin: "openc3-cosmos-demo-7.3.0.gem__0")
        model.create
        expect(TargetModel.plugin_base_name("TEST", scope: "DEFAULT")).to eql("openc3-cosmos-demo")
      end

      it "returns nil when the target does not exist" do
        expect(TargetModel.plugin_base_name("NOPE", scope: "DEFAULT")).to be_nil
      end

      it "returns nil when the target has no plugin" do
        model = TargetModel.new(folder_name: "TEST", name: "TEST", scope: "DEFAULT")
        model.create
        expect(TargetModel.plugin_base_name("TEST", scope: "DEFAULT")).to be_nil
      end
    end

    describe "self.destroy_script_versions" do
      it "calls VersionStore.destroy_repo with the base name when the store is present" do
        store = Class.new do
          def self.calls; @calls ||= []; end
          def self.destroy_repo(scope:, plugin:); calls << [scope, plugin]; end
        end
        stub_const("VersionStore", store)
        # Skip the enterprise require; the constant is already defined.
        allow(TargetModel).to receive(:require).with("openc3-enterprise/utilities/version_store").and_return(true)
        TargetModel.destroy_script_versions("openc3-cosmos-demo-7.2.0.gem__0", scope: "DEFAULT")
        expect(store.calls).to eql([["DEFAULT", "openc3-cosmos-demo"]])
      end

      it "is a no-op for a version-less plugin name" do
        store = Class.new do
          def self.called; @called ||= false; end
          def self.destroy_repo(scope:, plugin:); @called = true; end
        end
        stub_const("VersionStore", store)
        TargetModel.destroy_script_versions("singleword__0", scope: "DEFAULT")
        expect(store.called).to be false
      end

      it "is a no-op when the enterprise store gem is absent" do
        hide_const("VersionStore") if defined?(VersionStore)
        allow(TargetModel).to receive(:require).with("openc3-enterprise/utilities/version_store").and_raise(LoadError)
        expect { TargetModel.destroy_script_versions("openc3-cosmos-demo-7.2.0.gem__0", scope: "DEFAULT") }.not_to raise_error
      end
    end

    describe "plugin upgrade Version History helpers" do
      let(:model) { TargetModel.new(folder_name: "TEST", name: "TEST", scope: "DEFAULT") }
      let(:bucket) { double("bucket") }
      before(:each) { model.instance_variable_set(:@bucket, bucket) }

      def shadow_response(body)
        double("resp", body: double("io", read: body))
      end

      describe "#collect_modified_diff" do
        it "appends the name when the modified copy differs from the plugin content" do
          allow(bucket).to receive(:get_object).and_return(shadow_response("user version"))
          collector = []
          model.send(:collect_modified_diff, "TEST/screen.txt", "plugin version", collector)
          expect(collector).to eql(["TEST/screen.txt"])
        end

        it "does not append when the modified copy matches the plugin content" do
          allow(bucket).to receive(:get_object).and_return(shadow_response("same"))
          collector = []
          model.send(:collect_modified_diff, "TEST/screen.txt", "same", collector)
          expect(collector).to be_empty
        end

        it "does not append when there is no modified copy" do
          allow(bucket).to receive(:get_object).and_return(nil)
          collector = []
          model.send(:collect_modified_diff, "TEST/screen.txt", "anything", collector)
          expect(collector).to be_empty
        end

        it "logs and swallows bucket errors" do
          allow(bucket).to receive(:get_object).and_raise("boom")
          expect(Logger).to receive(:warn).with(/Modified diff check failed/)
          collector = []
          expect { model.send(:collect_modified_diff, "TEST/screen.txt", "x", collector) }.to_not raise_error
          expect(collector).to be_empty
        end
      end

      describe "#version_store_available?" do
        it "is true when the store is present and enabled" do
          stub_const("VersionStore", double("VersionStore", enabled?: true))
          expect(model.send(:version_store_available?)).to be true
        end

        it "is false when the store is present but disabled" do
          stub_const("VersionStore", double("VersionStore", enabled?: false))
          expect(model.send(:version_store_available?)).to be false
        end

        it "is false when the enterprise store gem is absent" do
          hide_const("VersionStore") if defined?(VersionStore)
          allow(model).to receive(:require).with("openc3-enterprise/utilities/version_store").and_raise(LoadError)
          expect(model.send(:version_store_available?)).to be false
        end
      end

      describe "#apply_upgrade_version" do
        let(:store) { double("VersionStore") }
        before(:each) { stub_const("VersionStore", store) }

        it "versions the modified copy, drops the shadow, then versions the plugin content" do
          allow(bucket).to receive(:get_object).and_return(shadow_response("modified"))
          ctx = { username: "upgrader", plugin: "test-plugin 1.0.0", version_files: ["TEST/screen.txt"] }
          # Order: commit the pre-upgrade modified body, remove the shadow, then
          # commit the incoming plugin content attributed to the upgrade.
          expect(store).to receive(:commit).with(scope: "DEFAULT", name: "TEST/screen.txt", text: "modified").ordered
          expect(OpenC3::TargetFile).to receive(:destroy).with("DEFAULT", "TEST/screen.txt").ordered
          expect(store).to receive(:commit).with(scope: "DEFAULT", name: "TEST/screen.txt", text: "plugin",
            username: "upgrader", source: 'plugin-upgrade', plugin: "test-plugin 1.0.0").ordered
          model.send(:apply_upgrade_version, "TEST/screen.txt", "plugin", ctx)
        end

        it "does nothing when the modified copy already matches the plugin content" do
          allow(bucket).to receive(:get_object).and_return(shadow_response("identical"))
          expect(store).to_not receive(:commit)
          expect(OpenC3::TargetFile).to_not receive(:destroy)
          model.send(:apply_upgrade_version, "TEST/screen.txt", "identical", { username: "u", plugin: "p 1", version_files: [] })
        end

        it "does nothing when there is no modified copy" do
          allow(bucket).to receive(:get_object).and_return(nil)
          expect(store).to_not receive(:commit)
          model.send(:apply_upgrade_version, "TEST/screen.txt", "plugin", { username: "u", plugin: "p 1", version_files: [] })
        end

        it "logs and swallows errors so the upgrade is not aborted" do
          allow(bucket).to receive(:get_object).and_return(shadow_response("modified"))
          allow(store).to receive(:commit).and_raise("git boom")
          expect(Logger).to receive(:warn).with(/Version History upgrade capture failed/)
          expect {
            model.send(:apply_upgrade_version, "TEST/screen.txt", "plugin", { username: "u", plugin: "p 1", version_files: [] })
          }.to_not raise_error
        end
      end
    end

    describe "self.download" do
      it "can download" do
        model = TargetModel.new(folder_name: "TEST", name: "TEST", scope: "DEFAULT")
        model.create
        model = TargetModel.new(folder_name: "SPEC", name: "SPEC", scope: "DEFAULT")
        model.create
        t = TargetModel.download('TEST', scope: "DEFAULT")
        expect(t.filename).to eql('TEST.zip')
      end
    end

    describe "self.packets" do
      before(:each) do
        setup_system()
        model = TargetModel.new(folder_name: "INST", name: "INST", scope: "DEFAULT")
        model.create
        model.update_store(System.new(['INST'], File.join(SPEC_DIR, 'install', 'config', 'targets')))
        model = TargetModel.new(folder_name: "EMPTY", name: "EMPTY", scope: "DEFAULT")
        model.create
        model.update_store(System.new(['EMPTY'], File.join(SPEC_DIR, 'install', 'config', 'targets')))
      end

      it "can set packet" do
        pkts = TargetModel.packets("INST", type: :TLM, scope: "DEFAULT")
        TargetModel.new(folder_name: "INST", name: "INST", scope: "DEFAULT")
        expect { TargetModel.set_packet('INST', 'ADCS', pkts[0], type: :TLM, scope: "DEFAULT") }
        .not_to raise_error
        expect { TargetModel.set_packet('INST', 'ADCS', pkts[0], type: :NILTYPE, scope: "DEFAULT") }
        .to raise_error(RuntimeError, /Unknown type NILTYPE for INST ADCS/)
      end

      it "yields each packet in name order, fetching them in batches" do
        names = TargetModel.packet_names("INST", type: :TLM, scope: "DEFAULT")
        expect(names.length).to be > 2
        store = Store.instance(db_shard: 0)
        expect(store).to receive(:hmget).exactly((names.length / 2.0).ceil).times.and_call_original
        expect(store).not_to receive(:hgetall)
        yielded = []
        TargetModel.each_packet("INST", type: :TLM, scope: "DEFAULT", batch_size: 2) do |packet|
          yielded << packet['packet_name']
        end
        expect(yielded).to eql names
      end

      it "each_packet raises for an unknown type or target" do
        expect { TargetModel.each_packet("INST", type: :NILTYPE, scope: "DEFAULT") { } }
        .to raise_error(RuntimeError, /Unknown type NILTYPE for INST/)
        expect { TargetModel.each_packet("BLAH", type: :TLM, scope: "DEFAULT") { } }
        .to raise_error(RuntimeError, /Target 'BLAH' does not exist/)
      end

      it "calls limits_groups" do
         lgs = TargetModel.limits_groups(scope: 'DEFAULT')
         expect(lgs).to be_a(Hash)
      end

      it "gets item-to-packet map from cache" do
        orig_cache = TargetModel.class_variable_get(:@@item_map_cache).dup
        itpm = TargetModel.get_item_to_packet_map("INST", scope: "DEFAULT")
        expect(itpm).to be_a(Hash)
        expect(itpm["CCSDSVER"]).to be_a(Array)
        expect(itpm["CCSDSVER"]).to eql(%w(ADCS HEALTH_STATUS HIDDEN IMAGE MECH PARAMS))
        # Verify cached time was NOT updated
        cache = TargetModel.class_variable_get(:@@item_map_cache)
        expect(cache["DEFAULT__INST__item_to_packet_map"][0]).to eq(orig_cache["DEFAULT__INST__item_to_packet_map"][0])
      end

      it "shares the item-to-packet map cache entry for a lowercase target" do
        TargetModel.get_item_to_packet_map("inst", scope: "DEFAULT")
        cache = TargetModel.class_variable_get(:@@item_map_cache)
        expect(cache.keys).to include("DEFAULT__INST__item_to_packet_map")
        expect(cache.keys).not_to include("DEFAULT__inst__item_to_packet_map")
      end

      it "caches the item-to-packet map per scope" do
        TargetModel.get_item_to_packet_map("INST", scope: "DEFAULT")
        Store.set("OTHER__INST__item_to_packet_map", JSON.generate({ "OTHER_ITEM" => ["OTHER_PKT"] }))
        expect(TargetModel.get_item_to_packet_map("INST", scope: "OTHER")).to eql({ "OTHER_ITEM" => ["OTHER_PKT"] })
        expect(TargetModel.get_item_to_packet_map("INST", scope: "DEFAULT")["CCSDSVER"]).to be_a(Array)
      end

      it "gets item-to-packet map on an invalid cache" do
        orig_cache = TargetModel.class_variable_get(:@@item_map_cache).dup
        timeout = TargetModel::ITEM_MAP_CACHE_TIMEOUT
        OpenC3.disable_warnings do
          TargetModel::ITEM_MAP_CACHE_TIMEOUT = 0
        end
        itpm = TargetModel.get_item_to_packet_map("INST", scope: "DEFAULT")
        expect(itpm).to be_a(Hash)
        expect(itpm["CCSDSVER"]).to be_a(Array)
        expect(itpm["CCSDSVER"]).to eql(%w(ADCS HEALTH_STATUS HIDDEN IMAGE MECH PARAMS))
        # Verify cached time was updated
        cache = TargetModel.class_variable_get(:@@item_map_cache)
        expect(cache["DEFAULT__INST__item_to_packet_map"][0]).to be > orig_cache["DEFAULT__INST__item_to_packet_map"][0]
        OpenC3.disable_warnings do
          TargetModel::ITEM_MAP_CACHE_TIMEOUT = timeout
        end
      end

      it "raises for an unknown type" do
        expect { TargetModel.packets("INST", type: :OTHER, scope: "DEFAULT") }.to raise_error(/Unknown type OTHER/)
      end

      it "raises for a non-existent target" do
        expect { TargetModel.packets("BLAH", scope: "DEFAULT") }.to raise_error("Target 'BLAH' does not exist for scope: DEFAULT (TargetModel)")
      end

      it "returns all telemetry packets" do
        pkts = TargetModel.packets("INST", type: :TLM, scope: "DEFAULT")
        # Verify result is Array of packet Hashes
        expect(pkts).to be_a Array
        names = []
        pkts.each do |pkt|
          expect(pkt).to be_a Hash
          expect(pkt['target_name']).to eql "INST"
          names << pkt['packet_name']
        end
        expect(names).to include("ADCS", "HEALTH_STATUS", "PARAMS", "IMAGE", "MECH")
      end

      it "returns empty array for no telemetry packets" do
        pkts = TargetModel.packets("EMPTY", type: :TLM, scope: "DEFAULT")
        # Verify result is Array of packet Hashes
        expect(pkts).to be_a Array
        expect(pkts).to be_empty
      end

      it "returns packet hash if the command exists" do
        pkts = TargetModel.packets("INST", type: :CMD, scope: "DEFAULT")
        expect(pkts).to be_a Array
        names = []
        pkts.each do |pkt|
          expect(pkt).to be_a Hash
          expect(pkt['target_name']).to eql "INST"
          expect(pkt['items']).to be_a Array
          names << pkt['packet_name']
        end
        expect(names).to include("ABORT", "COLLECT", "CLEAR") # Spot check
      end

      it "returns empty array for no command packets" do
        pkts = TargetModel.packets("EMPTY", type: :CMD, scope: "DEFAULT")
        # Verify result is Array of packet Hashes
        expect(pkts).to be_a Array
        expect(pkts).to be_empty
      end
    end

    describe "self.packet_names" do
      before(:each) do
        setup_system()
        model = TargetModel.new(folder_name: "INST", name: "INST", scope: "DEFAULT")
        model.create
        model.update_store(System.new(['INST'], File.join(SPEC_DIR, 'install', 'config', 'targets')))
      end

      it "raises for an unknown type" do
        expect { TargetModel.packet_names("INST", type: :OTHER, scope: "DEFAULT") }.to raise_error(RuntimeError, "Unknown type OTHER for INST")
      end

      it "raises for a non-existent target" do
        expect { TargetModel.packet_names("NOPE", type: :TLM, scope: "DEFAULT") }.to raise_error(RuntimeError, /Target 'NOPE' does not exist/)
      end

      it "returns the sorted packet names matching the packets" do
        names = TargetModel.packet_names("INST", type: :TLM, scope: "DEFAULT")
        expect(names).to eql(names.sort)
        expect(names).to eql(TargetModel.packets("INST", type: :TLM, scope: "DEFAULT").map { |pkt| pkt['packet_name'] })
        expect(TargetModel.packet_names("INST", type: :CMD, scope: "DEFAULT")).to include("COLLECT", "ABORT")
      end
    end

    describe "self.all_packet_name_descriptions" do
      before(:each) do
        setup_system()
        model = TargetModel.new(folder_name: "INST", name: "INST", scope: "DEFAULT")
        model.create
        model.update_store(System.new(['INST'], File.join(SPEC_DIR, 'install', 'config', 'targets')))
        model = TargetModel.new(folder_name: "EMPTY", name: "EMPTY", scope: "DEFAULT")
        model.create
        model.update_store(System.new(['EMPTY'], File.join(SPEC_DIR, 'install', 'config', 'targets')))
      end

      it "returns only the packet_name and description" do
        pkts = TargetModel.all_packet_name_descriptions("INST", type: :TLM, scope: "DEFAULT")
        # Verify result is Array of packet Hashes
        expect(pkts).to be_a Array
        pkts.each do |pkt|
          expect(pkt).to be_a Hash
          expect(pkt.keys).to eql(%w(packet_name description))
        end
      end
    end

    describe "self.packet" do
      before(:each) do
        setup_system()
        model = TargetModel.new(folder_name: "INST", name: "INST", scope: "DEFAULT")
        model.create
        model.update_store(System.new(['INST'], File.join(SPEC_DIR, 'install', 'config', 'targets')))
      end

      it "raises for an unknown type" do
        expect { TargetModel.packet("INST", "HEALTH_STATUS", type: :OTHER, scope: "DEFAULT") }.to raise_error(/Unknown type OTHER/)
      end

      it "raises for a non-existent target" do
        expect { TargetModel.packet("BLAH", "HEALTH_STATUS", type: :TLM, scope: "DEFAULT") }.to raise_error("Packet definition 'BLAH HEALTH_STATUS' does not exist")
      end

      it "raises for a non-existent packet" do
        expect { TargetModel.packet("INST", "BLAH", type: :TLM, scope: "DEFAULT") }.to raise_error("Packet definition 'INST BLAH' does not exist")
      end

      it "returns packet hash if the telemetry exists" do
        pkt = TargetModel.packet("INST", "HEALTH_STATUS", type: :TLM, scope: "DEFAULT")
        expect(pkt['target_name']).to eql "INST"
        expect(pkt['packet_name']).to eql "HEALTH_STATUS"
      end

      it "returns packet hash if the command exists" do
        pkt = TargetModel.packet("INST", "ABORT", type: :CMD, scope: "DEFAULT")
        expect(pkt['target_name']).to eql "INST"
        expect(pkt['packet_name']).to eql "ABORT"
      end

      it "caches packet lookups" do
        # Clear cache before test
        TargetModel.clear_packet_cache
        store_instance = Store.instance(db_shard: 0)

        # First call should hit the Store instance
        expect(store_instance).to receive(:hget).with("DEFAULT__openc3tlm__INST", "HEALTH_STATUS").once.and_call_original
        pkt1 = TargetModel.packet("INST", "HEALTH_STATUS", type: :TLM, scope: "DEFAULT")

        # Second call should hit cache and NOT call Store instance for packet data
        expect(store_instance).not_to receive(:hget).with("DEFAULT__openc3tlm__INST", "HEALTH_STATUS")
        pkt2 = TargetModel.packet("INST", "HEALTH_STATUS", type: :TLM, scope: "DEFAULT")

        # Both packets should be equivalent
        expect(pkt1).to eql pkt2
      end

      it "expires cache after timeout" do
        # Clear cache before test
        TargetModel.clear_packet_cache
        store_instance = Store.instance(db_shard: 0)

        # First call populates cache
        expect(store_instance).to receive(:hget).with("DEFAULT__openc3tlm__INST", "HEALTH_STATUS").once.and_call_original
        TargetModel.packet("INST", "HEALTH_STATUS", type: :TLM, scope: "DEFAULT")

        # Set timeout to 0 to force expiration
        timeout = TargetModel::PACKET_CACHE_TIMEOUT
        OpenC3.disable_warnings do
          TargetModel::PACKET_CACHE_TIMEOUT = 0
        end

        # Next call should miss cache due to expiration and hit Store again
        expect(store_instance).to receive(:hget).with("DEFAULT__openc3tlm__INST", "HEALTH_STATUS").once.and_call_original
        TargetModel.packet("INST", "HEALTH_STATUS", type: :TLM, scope: "DEFAULT")

        # Restore timeout
        OpenC3.disable_warnings do
          TargetModel::PACKET_CACHE_TIMEOUT = timeout
        end
      end

      it "drops expired entries when it caches another packet" do
        TargetModel.clear_packet_cache
        TargetModel.packet("INST", "HEALTH_STATUS", type: :TLM, scope: "DEFAULT")
        timeout = TargetModel::PACKET_CACHE_TIMEOUT
        begin
          OpenC3.disable_warnings do
            TargetModel::PACKET_CACHE_TIMEOUT = 0
          end
          TargetModel.packet("INST", "ADCS", type: :TLM, scope: "DEFAULT")
          # HEALTH_STATUS expired and isn't requested again, so it must not stay in memory
          expect(TargetModel.class_variable_get(:@@packet_cache).keys).to eql ["DEFAULT__TLM__INST__ADCS"]
        ensure
          OpenC3.disable_warnings do
            TargetModel::PACKET_CACHE_TIMEOUT = timeout
          end
        end
      end

      it "invalidates cache on set_packet" do
        # Clear cache before test
        TargetModel.clear_packet_cache
        store_instance = Store.instance(db_shard: 0)

        # Populate cache
        expect(store_instance).to receive(:hget).with("DEFAULT__openc3tlm__INST", "HEALTH_STATUS").once.and_call_original
        pkt = TargetModel.packet("INST", "HEALTH_STATUS", type: :TLM, scope: "DEFAULT")

        # set_packet should invalidate the cache entry
        TargetModel.set_packet("INST", "HEALTH_STATUS", pkt, type: :TLM, scope: "DEFAULT")

        # Next get should miss cache and hit Store again
        expect(store_instance).to receive(:hget).with("DEFAULT__openc3tlm__INST", "HEALTH_STATUS").once.and_call_original
        TargetModel.packet("INST", "HEALTH_STATUS", type: :TLM, scope: "DEFAULT")
      end

      it "caches different packet types separately" do
        # Clear cache before test
        TargetModel.clear_packet_cache
        store_instance = Store.instance(db_shard: 0)

        # Get telemetry packet - should hit Store
        expect(store_instance).to receive(:hget).with("DEFAULT__openc3tlm__INST", "HEALTH_STATUS").once.and_call_original
        tlm_pkt = TargetModel.packet("INST", "HEALTH_STATUS", type: :TLM, scope: "DEFAULT")

        # Get command packet - should also hit Store (different cache key)
        expect(store_instance).to receive(:hget).with("DEFAULT__openc3cmd__INST", "ABORT").once.and_call_original
        cmd_pkt = TargetModel.packet("INST", "ABORT", type: :CMD, scope: "DEFAULT")

        # Verify they are different packets
        expect(tlm_pkt['packet_name']).to eql "HEALTH_STATUS"
        expect(cmd_pkt['packet_name']).to eql "ABORT"

        # Getting them again should NOT hit Store (cache hit)
        expect(Store).not_to receive(:hget)
        TargetModel.packet("INST", "HEALTH_STATUS", type: :TLM, scope: "DEFAULT")
        TargetModel.packet("INST", "ABORT", type: :CMD, scope: "DEFAULT")
      end
    end

    describe "self.packet_item" do
      before(:each) do
        setup_system()
        model = TargetModel.new(folder_name: "INST", name: "INST", scope: "DEFAULT")
        model.create
        model.update_store(System.new(['INST'], File.join(SPEC_DIR, 'install', 'config', 'targets')))
      end

      it "raises for an unknown type" do
        expect { TargetModel.packet_item("INST", "HEALTH_STATUS", "CCSDSVER", type: :OTHER, scope: "DEFAULT") }.to raise_error(/Unknown type OTHER/)
      end

      it "raises for a non-existent target" do
        expect { TargetModel.packet_item("BLAH", "HEALTH_STATUS", "CCSDSVER", scope: "DEFAULT") }.to raise_error("Packet definition 'BLAH HEALTH_STATUS' does not exist")
      end

      it "raises for a non-existent packet" do
        expect { TargetModel.packet_item("INST", "BLAH", "CCSDSVER", scope: "DEFAULT") }.to raise_error("Packet definition 'INST BLAH' does not exist")
      end

      it "raises for a non-existent item" do
        expect { TargetModel.packet_item("INST", "HEALTH_STATUS", "BLAH", scope: "DEFAULT") }.to raise_error("Item 'INST HEALTH_STATUS BLAH' does not exist (TargetModel)")
      end

      it "returns item hash if the telemetry item exists" do
        item = TargetModel.packet_item("INST", "HEALTH_STATUS", "CCSDSVER", scope: "DEFAULT")
        expect(item['name']).to eql "CCSDSVER"
        expect(item['bit_offset']).to eql 0
      end

      it "returns item hash if the command item exists" do
        item = TargetModel.packet_item("INST", "ABORT", "CCSDSVER", type: :CMD, scope: "DEFAULT")
        expect(item['name']).to eql "CCSDSVER"
        expect(item['bit_offset']).to eql 0
      end
    end

    describe "self.packet_items" do
      before(:each) do
        setup_system()
        model = TargetModel.new(folder_name: "INST", name: "INST", scope: "DEFAULT")
        model.create
        model.update_store(System.new(['INST'], File.join(SPEC_DIR, 'install', 'config', 'targets')))
      end

      it "raises for an unknown type" do
        expect { TargetModel.packet_items("INST", "HEALTH_STATUS", ["CCSDSVER"], type: :OTHER, scope: "DEFAULT") }.to raise_error(/Unknown type OTHER/)
      end

      it "raises for a non-existent target" do
        expect { TargetModel.packet_items("BLAH", "HEALTH_STATUS", ["CCSDSVER"], scope: "DEFAULT") }.to raise_error("Packet definition 'BLAH HEALTH_STATUS' does not exist")
      end

      it "raises for a non-existent packet" do
        expect { TargetModel.packet_items("INST", "BLAH", ["CCSDSVER"], scope: "DEFAULT") }.to raise_error("Packet definition 'INST BLAH' does not exist")
      end

      it "raises for non-existent items" do
        expect { TargetModel.packet_items("INST", "HEALTH_STATUS", ["BLAH"], scope: "DEFAULT") }
          .to raise_error("Item(s) 'INST HEALTH_STATUS BLAH' does not exist")
        expect { TargetModel.packet_items("INST", "HEALTH_STATUS", ["CCSDSVER", "BLAH"], scope: "DEFAULT") }
          .to raise_error("Item(s) 'INST HEALTH_STATUS BLAH' does not exist")
        expect { TargetModel.packet_items("INST", "HEALTH_STATUS", [:BLAH, :NOPE], scope: "DEFAULT") }
          .to raise_error("Item(s) 'INST HEALTH_STATUS BLAH', 'INST HEALTH_STATUS NOPE' does not exist")
      end

      it "returns item hash array if the telemetry items exists" do
        items = TargetModel.packet_items("INST", "HEALTH_STATUS", ["CCSDSVER", "CCSDSTYPE"], scope: "DEFAULT")
        expect(items.length).to eql 2
        expect(items[0]['name']).to eql "CCSDSVER"
        expect(items[0]['bit_offset']).to eql 0
        expect(items[1]['name']).to eql "CCSDSTYPE"

        # Verify it also works with symbols
        items = TargetModel.packet_items("INST", "HEALTH_STATUS", [:CCSDSVER, :CCSDSTYPE], scope: "DEFAULT")
        expect(items.length).to eql 2
        expect(items[0]['name']).to eql "CCSDSVER"
        expect(items[0]['bit_offset']).to eql 0
        expect(items[1]['name']).to eql "CCSDSTYPE"
      end

      it "returns item hash array if the command items exists" do
        items = TargetModel.packet_items("INST", "ABORT", ["CCSDSVER", "CCSDSTYPE"], type: :CMD, scope: "DEFAULT")
        expect(items.length).to eql 2
        expect(items[0]['name']).to eql "CCSDSVER"
        expect(items[0]['bit_offset']).to eql 0
        expect(items[1]['name']).to eql "CCSDSTYPE"
      end
    end

    describe "self.all_item_names" do
      before(:each) do
        setup_system()
        model = TargetModel.new(folder_name: "INST", name: "INST", scope: "DEFAULT")
        model.create
        model.update_store(System.new(['INST'], File.join(SPEC_DIR, 'install', 'config', 'targets')))
      end

      it "returns all item names" do
        items = TargetModel.all_item_names("INST", scope: "DEFAULT")
        expect(items.length).to eql 67
        expect(items.uniq.length).to eql 67
      end

      it "rebuilds the allitems list when missing" do
        Store.del("DEFAULT__openc3tlm__INST__allitems")
        redis_items = Store.zrange("DEFAULT__openc3tlm__INST__allitems", 0, -1)
        expect(redis_items.length).to eql 0
        model_items = TargetModel.all_item_names("INST", scope: "DEFAULT")
        expect(model_items.length).to eql 67
        redis_items = Store.zrange("DEFAULT__openc3tlm__INST__allitems", 0, -1)
        expect(redis_items.length).to eql 67
      end
    end

    describe "self.handle_config" do
      it "only recognizes TARGET" do
        parser = double("ConfigParser").as_null_object
        expect(parser).to receive(:verify_num_parameters)
        TargetModel.handle_config(parser, "TARGET", ["TEST", "TEST"], scope: "DEFAULT")
        expect { TargetModel.handle_config(parser, "TARGETS", ["TEST", "TEST"], scope: "DEFAULT") }.to raise_error(ConfigParser::Error)
      end

      it "reserves names starting with $ for roles" do
        tf = Tempfile.new('plugin.txt')
        tf.puts 'TARGET TEST $PAD'
        tf.close
        parser = ConfigParser.new
        expect do
          parser.parse_file(tf.path) { |keyword, params| TargetModel.handle_config(parser, keyword, params, scope: "DEFAULT") }
        end.to raise_error(ConfigParser::Error, /Invalid TARGET name: \$PAD. Names starting with '\$' are reserved for roles/)
        tf.unlink
      end
    end

    describe "initialize" do
      it "requires name and scope" do
        expect { TargetModel.new(folder_name: "TEST", name: "TEST") }.to raise_error(ArgumentError)
        expect { TargetModel.new(folder_name: "TEST", scope: "DEFAULT") }.to raise_error(ArgumentError)
        model = TargetModel.new(folder_name: "TEST", name: "TEST", scope: "DEFAULT")
        expect(model).to_not be_nil
      end
    end

    describe "create" do
      it "stores model based on scope and class name" do
        model = TargetModel.new(folder_name: "TEST", name: "TEST", scope: "DEFAULT")
        model.create
        keys = Store.scan(0)
        # This is an implementation detail but Redis keys are pretty critical so test it
        expect(keys[1]).to include("DEFAULT__openc3_targets").at_most(1).times
        # 21/07/2021 - G this needed to be changed to contain OPENC3__TOKEN
      end
    end

    describe "as_json" do
      it "encodes all the input parameters" do
        model = TargetModel.new(folder_name: "TEST", name: "TEST", scope: "DEFAULT")
        json = model.as_json()
        expect(json['name']).to eq "TEST"
        params = model.method(:initialize).parameters
        params.each do |_type, name|
          # Scope isn't included in as_json as it is part of the key used to get the model
          next if name == :scope

          expect(json.key?(name.to_s)).to be true
        end
      end
    end

    describe "handle_config" do
      it "parses tool specific keywords" do
        model = TargetModel.new(folder_name: "TEST", name: "TEST", scope: "DEFAULT")
        model.create
        parser = ConfigParser.new
        tf = Tempfile.new
        tf.puts "CMD_LOG_CYCLE_TIME 1"
        tf.puts "CMD_LOG_CYCLE_SIZE 2"
        tf.puts "CMD_BUFFER_DEPTH 9"
        tf.puts "CMD_LOG_RETAIN_TIME 10"
        tf.puts "TLM_BUFFER_DEPTH 13"
        tf.puts "TLM_LOG_RETAIN_TIME 14"
        tf.puts "CMD_DECOM_RETAIN_TIME 30d"
        tf.puts "TLM_DECOM_RETAIN_TIME 60d"
        tf.puts "LOG_RETAIN_TIME 19"
        tf.puts "CLEANUP_POLL_TIME 24"
        tf.puts "TARGET_MICROSERVICE DECOM"
        tf.puts "PACKET DECOM"
        tf.puts "DISABLE_ERB"
        tf.puts "SHARD 9"
        tf.puts "TARGET_MICROSERVICE CLEANUP"
        tf.puts "TLM_LOG_CYCLE_TIME 5"
        tf.puts "TLM_LOG_CYCLE_SIZE 6"
        tf.puts "STORED_LIMITS_MODE DISABLE"
        tf.puts "DECOM_UPDATE_INTERVAL 0.25"
        tf.close
        parser.parse_file(tf.path) do |keyword, params|
          model.handle_config(parser, keyword, params)
        end
        json = model.as_json()
        expect(json['cmd_log_cycle_time']).to eql 1
        expect(json['cmd_log_cycle_size']).to eql 2
        expect(json['tlm_log_cycle_time']).to eql 5
        expect(json['tlm_log_cycle_size']).to eql 6
        expect(json['cmd_decom_retain_time']).to eql '30d'
        expect(json['tlm_decom_retain_time']).to eql '60d'
        expect(json['shard']).to eql 9
        expect(json['stored_limits_mode']).to eql 'DISABLE'
        expect(json['decom_update_interval']).to eql 0.25
        tf.unlink
      end

      it "rejects CMD_DECOM_RETAIN_TIME with invalid format" do
        model = TargetModel.new(folder_name: "TEST", name: "TEST", scope: "DEFAULT")
        model.create
        parser = ConfigParser.new
        tf = Tempfile.new
        tf.puts "CMD_DECOM_RETAIN_TIME 30"
        tf.close
        expect do
          parser.parse_file(tf.path) do |keyword, params|
            model.handle_config(parser, keyword, params)
          end
        end.to raise_error(ConfigParser::Error, /CMD_DECOM_RETAIN_TIME must be a number followed by h, d, w, M, or y/)
        tf.unlink
      end

      it "rejects a DECOM_UPDATE_INTERVAL that is not a finite number" do
        ['abc', '1e9999'].each do |value|
          model = TargetModel.new(folder_name: "TEST", name: "TEST", scope: "DEFAULT")
          parser = ConfigParser.new
          tf = Tempfile.new
          tf.puts "DECOM_UPDATE_INTERVAL #{value}"
          tf.close
          expect do
            parser.parse_file(tf.path) do |keyword, params|
              model.handle_config(parser, keyword, params)
            end
          end.to raise_error(ConfigParser::Error, /DECOM_UPDATE_INTERVAL must be a .*number of seconds/)
          tf.unlink
        end
      end

      it "rejects TLM_DECOM_RETAIN_TIME with invalid format" do
        model = TargetModel.new(folder_name: "TEST", name: "TEST", scope: "DEFAULT")
        model.create
        parser = ConfigParser.new
        tf = Tempfile.new
        tf.puts "TLM_DECOM_RETAIN_TIME abc"
        tf.close
        expect do
          parser.parse_file(tf.path) do |keyword, params|
            model.handle_config(parser, keyword, params)
          end
        end.to raise_error(ConfigParser::Error, /TLM_DECOM_RETAIN_TIME must be a number followed by h, d, w, M, or y/)
        tf.unlink
      end

      it "parses STORED_LIMITS_MODE PROCESS" do
        model = TargetModel.new(folder_name: "TEST", name: "TEST", scope: "DEFAULT")
        model.create
        parser = ConfigParser.new
        tf = Tempfile.new
        tf.puts "STORED_LIMITS_MODE PROCESS"
        tf.close
        parser.parse_file(tf.path) do |keyword, params|
          model.handle_config(parser, keyword, params)
        end
        expect(model.stored_limits_mode).to eql 'PROCESS'
        expect(model.as_json()['stored_limits_mode']).to eql 'PROCESS'
        tf.unlink
      end

      it "parses STORED_LIMITS_MODE LOG" do
        model = TargetModel.new(folder_name: "TEST", name: "TEST", scope: "DEFAULT")
        model.create
        parser = ConfigParser.new
        tf = Tempfile.new
        tf.puts "STORED_LIMITS_MODE LOG"
        tf.close
        parser.parse_file(tf.path) do |keyword, params|
          model.handle_config(parser, keyword, params)
        end
        expect(model.stored_limits_mode).to eql 'LOG'
        expect(model.as_json()['stored_limits_mode']).to eql 'LOG'
        tf.unlink
      end

      it "parses STORED_LIMITS_MODE DISABLE" do
        model = TargetModel.new(folder_name: "TEST", name: "TEST", scope: "DEFAULT")
        model.create
        parser = ConfigParser.new
        tf = Tempfile.new
        tf.puts "STORED_LIMITS_MODE DISABLE"
        tf.close
        parser.parse_file(tf.path) do |keyword, params|
          model.handle_config(parser, keyword, params)
        end
        expect(model.stored_limits_mode).to eql 'DISABLE'
        expect(model.as_json()['stored_limits_mode']).to eql 'DISABLE'
        tf.unlink
      end

      it "parses STORED_LIMITS_MODE case-insensitively" do
        model = TargetModel.new(folder_name: "TEST", name: "TEST", scope: "DEFAULT")
        model.create
        parser = ConfigParser.new
        tf = Tempfile.new
        tf.puts "STORED_LIMITS_MODE log"
        tf.close
        parser.parse_file(tf.path) do |keyword, params|
          model.handle_config(parser, keyword, params)
        end
        expect(model.stored_limits_mode).to eql 'LOG'
        tf.unlink
      end

      it "rejects STORED_LIMITS_MODE with invalid value" do
        model = TargetModel.new(folder_name: "TEST", name: "TEST", scope: "DEFAULT")
        model.create
        parser = ConfigParser.new
        tf = Tempfile.new
        tf.puts "STORED_LIMITS_MODE INVALID"
        tf.close
        expect do
          parser.parse_file(tf.path) do |keyword, params|
            model.handle_config(parser, keyword, params)
          end
        end.to raise_error(ConfigParser::Error, /STORED_LIMITS_MODE must be one of PROCESS, LOG, or DISABLE/)
        tf.unlink
      end

      it "defaults STORED_LIMITS_MODE to PROCESS" do
        model = TargetModel.new(folder_name: "TEST", name: "TEST", scope: "DEFAULT")
        expect(model.stored_limits_mode).to eql 'PROCESS'
        expect(model.as_json()['stored_limits_mode']).to eql 'PROCESS'
      end

    end

   describe "deploy" do
      before(:each) do
        @scope = "DEFAULT"
        @target = "INST"
        @target_dir = File.join(SPEC_DIR, "install", "config")
      end

      it "passes DECOM_UPDATE_INTERVAL to the decom microservice as UPDATE_INTERVAL" do
        decom_kwargs = []
        umodel = double(MicroserviceModel, create: nil, deploy: nil)
        allow(MicroserviceModel).to receive(:new) do |**kwargs|
          decom_kwargs << kwargs if kwargs[:name].include?("__DECOM__")
          umodel
        end
        model = TargetModel.new(folder_name: @target, name: @target, scope: @scope, plugin: 'PLUGIN')
        model.deploy_decom_microservice(double(language: 'ruby'), @target_dir, {}, [])
        expect(decom_kwargs[-1][:options]).to eql []

        model = TargetModel.new(folder_name: @target, name: @target, scope: @scope, plugin: 'PLUGIN', decom_update_interval: 0.5)
        model.deploy_decom_microservice(double(language: 'ruby'), @target_dir, {}, [])
        expect(decom_kwargs[-1][:options]).to eql [["UPDATE_INTERVAL", 0.5]]
      end

      it "raises if the target can't be found" do
        @target_dir = Dir.pwd
        variables = { "test" => "example" }
        model = TargetModel.new(folder_name: @target, name: @target, scope: @scope, plugin: 'PLUGIN')
        model.create
        expect { model.deploy(@target_dir, variables) }.to raise_error(/No target files found/)
      end

      it "converts the target to .xtce and says which item is the packet time" do
        model = TargetModel.new(folder_name: @target, name: @target, scope: @scope, plugin: 'PLUGIN')
        model.create
        Dir.mktmpdir do |output_dir|
          expect { model.deploy(@target_dir, { "xtce_output" => output_dir, "time_association_name" => "PACKET_TIME" }) }
            .to output(/Using mnemonic 'PACKET_TIME' as the packet time item/).to_stdout
          expect(File.exist?(File.join(output_dir, @target, "cmd_tlm", "inst.xtce"))).to be true
        end
      end

      it "says no TimeAssociation is written when no packet time item is given" do
        model = TargetModel.new(folder_name: @target, name: @target, scope: @scope, plugin: 'PLUGIN')
        model.create
        Dir.mktmpdir do |output_dir|
          expect { model.deploy(@target_dir, { "xtce_output" => output_dir }) }
            .to output(/No packet time item given/).to_stdout
        end
      end

      it "puts the packets in Redis" do
        model = TargetModel.new(folder_name: @target, name: @target, scope: @scope, plugin: 'PLUGIN')
        model.create
        model.deploy(@target_dir, {})
        expect(Store.hkeys("DEFAULT__openc3tlm__INST")).to include("HEALTH_STATUS", "ADCS", "PARAMS", "IMAGE", "MECH")
        expect(Store.hkeys("DEFAULT__openc3cmd__INST")).to include("ABORT", "COLLECT", "CLEAR") # ... etc

        # Spot check a telemetry packet and a command
        telemetry = TargetModel.packet(@target, "HEALTH_STATUS", type: :TLM, scope: @scope)
        expect(telemetry['target_name']).to eql @target
        expect(telemetry['packet_name']).to eql "HEALTH_STATUS"
        expect(telemetry['items'].length).to be > 10
        command = TargetModel.packet(@target, "ABORT", type: :CMD, scope: @scope)
        expect(command['target_name']).to eql @target
        expect(command['packet_name']).to eql "ABORT"
        expect(command['items'].length).to be > 10
      end

      it "creates and deploys Target microservices" do
        variables = { "test" => "example" }
        umodel = double(MicroserviceModel)
        expect(umodel).to receive(:create).exactly(5).times
        expect(umodel).to receive(:deploy).with(@target_dir, variables).exactly(5).times
        # Verify the microservices that are started
        expect(MicroserviceModel).to receive(:new).with(hash_including(
                                                          name: "#{@scope}__COMMANDLOG__#{@target}",
                                                          plugin: 'PLUGIN',
                                                          scope: @scope
                                                        )).and_return(umodel)
        expect(MicroserviceModel).to receive(:new).with(hash_including(
                                                          name: "#{@scope}__PACKETLOG__#{@target}",
                                                          plugin: 'PLUGIN',
                                                          scope: @scope
                                                        )).and_return(umodel)
        expect(MicroserviceModel).to receive(:new).with(hash_including(
                                                          name: "#{@scope}__DECOM__#{@target}",
                                                          plugin: 'PLUGIN',
                                                          scope: @scope
                                                        )).and_return(umodel)
        expect(MicroserviceModel).to receive(:new).with(hash_including(
                                                          name: "#{@scope}__MULTI__#{@target}",
                                                          plugin: 'PLUGIN',
                                                          scope: @scope
                                                        )).and_return(umodel)
        expect(MicroserviceModel).to receive(:new).with(hash_including(
                                                          name: "#{@scope}__CLEANUP__#{@target}",
                                                          plugin: 'PLUGIN',
                                                          scope: @scope
                                                        )).and_return(umodel)

        model = TargetModel.new(folder_name: @target, name: @target, scope: @scope, plugin: 'PLUGIN', tlm_log_retain_time: 60)
        model.create
        capture_io do |stdout|
          model.deploy(@target_dir, variables)
          expect(stdout.string).to include("#{@scope}__COMMANDLOG__#{@target}")
          expect(stdout.string).to include("#{@scope}__PACKETLOG__#{@target}")
          expect(stdout.string).to include("#{@scope}__DECOM__#{@target}")
          expect(stdout.string).to include("#{@scope}__MULTI__#{@target}")
          expect(stdout.string).to include("#{@scope}__CLEANUP__#{@target}")
        end
      end

      it "deploys no microservices if no commands or telemetry" do
        @target = "EMPTY"
        model = TargetModel.new(folder_name: @target, name: @target, scope: @scope, plugin: 'PLUGIN')
        model.create
        capture_io do |stdout|
          model.deploy(@target_dir, {})
          expect(stdout.string).to_not include("#{@scope}__COMMANDLOG__#{@target}")
          expect(stdout.string).to_not include("#{@scope}__PACKETLOG__#{@target}")
          expect(stdout.string).to_not include("#{@scope}__DECOM__#{@target}")
        end
        expect(MicroserviceModel.names()).to be_empty
      end

      it "deploys COMMANDLOG and DECOM microservices if no telemetry" do
        @target = "EMPTY"
        FileUtils.mkdir_p("#{@target_dir}/targets/#{@target}/cmd_tlm")
        File.open("#{@target_dir}/targets/#{@target}/cmd_tlm/cmd.txt", 'w') do |file|
          file.puts 'COMMAND INST CMD LITTLE_ENDIAN "Command"'
          file.puts '  APPEND_ID_PARAMETER ID 8 UINT 1 1 1 "ID"'
        end
        model = TargetModel.new(folder_name: @target, name: @target, scope: @scope, plugin: 'PLUGIN')
        model.create
        capture_io do |stdout|
          model.deploy(@target_dir, {})
          expect(stdout.string).to include("#{@scope}__COMMANDLOG__#{@target}")
          expect(stdout.string).to_not include("#{@scope}__PACKETLOG__#{@target}")
          # DECOM deploys even without telemetry so build_cmd (routed via DECOMINTERFACE) still works
          expect(stdout.string).to include("#{@scope}__DECOM__#{@target}")
        end
        expect(MicroserviceModel.names()).to include(
          "#{@scope}__COMMANDLOG__#{@target}",
          "#{@scope}__DECOM__#{@target}")
        FileUtils.rm_rf("#{@target_dir}/targets/#{@target}/cmd_tlm")
      end

      it "deploys only telemetry microservices if no commands" do
        @target = "EMPTY"
        FileUtils.mkdir_p("#{@target_dir}/targets/#{@target}/cmd_tlm")
        File.open("#{@target_dir}/targets/#{@target}/cmd_tlm/tlm.txt", 'w') do |file|
          file.puts 'TELEMETRY INST TLM LITTLE_ENDIAN "Telemetry"'
          file.puts '  APPEND_ID_ITEM ID 8 UINT 1 "ID"'
        end
        model = TargetModel.new(folder_name: @target, name: @target, scope: @scope, plugin: 'PLUGIN')
        model.create
        capture_io do |stdout|
          model.deploy(@target_dir, {})
          expect(stdout.string).to_not include("#{@scope}__COMMANDLOG__#{@target}")
          expect(stdout.string).to include("#{@scope}__PACKETLOG__#{@target}")
          expect(stdout.string).to include("#{@scope}__DECOM__#{@target}")
        end
        expect(MicroserviceModel.names()).to include(
          "#{@scope}__PACKETLOG__#{@target}",
          "#{@scope}__DECOM__#{@target}")
        FileUtils.rm_rf("#{@target_dir}/targets/#{@target}/cmd_tlm")
      end

      it "deploys TSDB microservice with both telemetry and command topics" do
        # Set TSDB environment variables
        allow(ENV).to receive(:[]).and_call_original
        allow(ENV).to receive(:[]).with('OPENC3_TSDB_HOSTNAME').and_return('localhost')
        allow(ENV).to receive(:[]).with('OPENC3_TSDB_QUERY_PORT').and_return('8086')
        allow(ENV).to receive(:[]).with('OPENC3_TSDB_INGEST_PORT').and_return('8087')
        allow(ENV).to receive(:[]).with('OPENC3_TSDB_USERNAME').and_return('admin')
        allow(ENV).to receive(:[]).with('OPENC3_TSDB_PASSWORD').and_return('password')

        model = TargetModel.new(folder_name: @target, name: @target, scope: @scope, plugin: 'PLUGIN')
        model.create
        capture_io do |stdout|
          model.deploy(@target_dir, {})
          expect(stdout.string).to include("#{@scope}__TSDB__#{@target}")
        end

        # Verify TSDB microservice was created with both telemetry and command topics
        tsdb_model = MicroserviceModel.get_model(name: "#{@scope}__TSDB__#{@target}", scope: @scope)
        expect(tsdb_model).to_not be_nil

        # Check that TSDB topics include both DECOM (telemetry) and DECOMCMD (commands)
        decom_topics = tsdb_model.topics.select { |t| t.include?("__DECOM__") }
        decomcmd_topics = tsdb_model.topics.select { |t| t.include?("__DECOMCMD__") }

        expect(decom_topics).to_not be_empty
        expect(decomcmd_topics).to_not be_empty

        # Verify specific topic patterns
        expect(decom_topics.first).to match(/#{@scope}__DECOM__\{#{@target}\}__/)
        expect(decomcmd_topics.first).to match(/#{@scope}__DECOMCMD__\{#{@target}\}__/)
      end
    end

    describe "deploying ontologies" do
      before(:each) do
        @bucket = double('bucket').as_null_object
        allow(Bucket).to receive(:getClient).and_return(@bucket)
        @files = {}
        allow(@bucket).to receive(:put_object) { |key:, body:, **| @files[key] = body.respond_to?(:read) ? body.read : body }
        @gem_path = Dir.mktmpdir
        cmd_tlm = File.join(@gem_path, 'targets', 'TGT', 'cmd_tlm')
        FileUtils.mkdir_p(cmd_tlm)
        @tlm_path = File.join(cmd_tlm, 'tlm.txt')
        File.write(@tlm_path, "TELEMETRY TGT RAW BIG_ENDIAN\n  APPEND_ITEM X 8 UINT\n  APPEND_ITEM TOP 8 UINT\n")
        OntologyModel.new(name: 'PAD', versions: { '1.0' => pad_definition }, plugin: 'STANDARD', scope: 'DEFAULT').create
        TargetModel.clear_packet_cache
      end

      after(:each) do
        FileUtils.rm_rf(@gem_path)
        TargetModel.clear_packet_cache
      end

      # @param text [String] More of the definition
      def pad_definition(version = '1.0', text = '')
        Tempfile.create('1.0.txt') do |file|
          file.write("ONTOLOGY PAD #{version}\nTELEMETRY PAD STATE BIG_ENDIAN\n  APPEND_ITEM X 32 FLOAT\n  APPEND_ITEM LEVEL 32 FLOAT\n#{text}")
          file.close
          return OntologyParser.parse_file(file.path, 'PAD')
        end
      end

      def target_txt(text)
        File.write(File.join(@gem_path, 'targets', 'TGT', 'target.txt'), text)
      end

      def build_model(**options)
        model = TargetModel.new(folder_name: 'TGT', name: 'TGT', plugin: 'PLUGIN', scope: 'DEFAULT', **options)
        model.create
        allow(model).to receive(:deploy_microservices)
        model
      end

      IMPLEMENTS_PAD = "IMPLEMENTS PAD 1\n  MAP_TLM STATE RAW\n    MAP_ITEM X X\n    MAP_ITEM LEVEL TOP\n".freeze

      it "adds the ontology packets to the target" do
        target_txt(IMPLEMENTS_PAD)
        build_model.deploy(@gem_path, {})
        expect(@files["DEFAULT/targets/TGT/cmd_tlm/#{Target::ONTOLOGY_FILENAME}"]).to include('TELEMETRY TGT PAD_STATE')
        packet = TargetModel.packet('TGT', 'PAD_STATE', scope: 'DEFAULT')
        expect(packet['ontology']).to include('name' => 'PAD', 'version' => '1.0', 'packet' => 'STATE')
        expect(TargetModel.ontology_instances(scope: 'DEFAULT')).to eql [{
          'target_name' => 'TGT', 'ontology' => 'PAD', 'versions' => ['1.0'], 'instance' => nil, 'label' => nil,
          'commands' => {},
          'telemetry' => { 'STATE' => { 'packet_name' => 'PAD_STATE', 'items' => { 'X' => [['RAW', 'X']], 'LEVEL' => [['RAW', 'TOP']] } } },
        }]
      end

      it "gives the microservices the ontology packets in the target archive" do
        target_txt(IMPLEMENTS_PAD)
        build_model.deploy(@gem_path, {})
        names = []
        Zip::File.open_buffer(StringIO.new(@files['DEFAULT/target_archives/TGT/TGT_current.zip'])) { |zip| names = zip.map(&:name) }
        expect(names).to include("TGT/cmd_tlm/#{Target::ONTOLOGY_FILENAME}")
      end

      it "maps targets with Python conversions" do
        File.write(@tlm_path, "TELEMETRY TGT RAW BIG_ENDIAN\n  APPEND_ITEM X 8 UINT\n    READ_CONVERSION native.py\n  APPEND_ITEM TOP 8 UINT\n")
        target_txt("LANGUAGE python\n#{IMPLEMENTS_PAD}      READ_CONVERSION level.py 2\n")
        build_model.deploy(@gem_path, {})
        expect(@files["DEFAULT/targets/TGT/cmd_tlm/#{Target::ONTOLOGY_FILENAME}"]).to include("MAP_ITEM LEVEL TOP\n      READ_CONVERSION level.py 2")
        expect(TargetModel.packet('TGT', 'PAD_STATE', scope: 'DEFAULT')['items'].map { |item| item['name'] }).to include('X', 'LEVEL')
      end

      it "adds the ontology commands to the target" do
        definition = nil
        Tempfile.create('1.0.txt') do |file|
          file.write("ONTOLOGY LAMP 1.0\nCOMMAND LAMP DIM BIG_ENDIAN\n  APPEND_PARAMETER LEVEL 32 FLOAT 0.0 100.0 0.0\n")
          file.close
          definition = JSON.parse(JSON.generate(OntologyParser.parse_file(file.path, 'LAMP')), allow_nan: true)
        end
        OntologyModel.new(name: 'LAMP', versions: { '1.0' => definition }, plugin: 'STANDARD', scope: 'DEFAULT').create
        File.write(@tlm_path, "#{File.read(@tlm_path)}COMMAND TGT DIMMER BIG_ENDIAN\n  HAZARDOUS\n  APPEND_PARAMETER PERCENT 8 UINT 0 100 0\n")
        target_txt("IMPLEMENTS LAMP 1\n  MAP_CMD DIM DIMMER\n    MAP_PARAM LEVEL PERCENT\n")
        build_model.deploy(@gem_path, {})
        expect(@files["DEFAULT/targets/TGT/cmd_tlm/#{Target::ONTOLOGY_FILENAME}"]).to include("COMMAND TGT LAMP_DIM", "MAP_PARAM LEVEL PERCENT")
        packet = TargetModel.packet('TGT', 'LAMP_DIM', type: :CMD, scope: 'DEFAULT')
        expect(packet['ontology']).to include('name' => 'LAMP', 'packet' => 'DIM', 'native_command' => 'DIMMER')
        expect(packet['hazardous']).to be true
        expect(packet).not_to include('disabled', 'hidden')
        expect(TargetModel.ontology_instances(scope: 'DEFAULT')[0]['commands']).to eql(
          { 'DIM' => { 'packet_name' => 'LAMP_DIM', 'parameters' => { 'LEVEL' => { 'minimum' => 0.0, 'maximum' => 100.0 } } } }
        )
      end

      it "implements an ontology once for each channel" do
        target_txt(<<~TEXT)
          <% (1..num_channels.to_i).each do |channel| %>
          IMPLEMENTS PAD 1 AS CH<%= channel %> "Channel <%= channel %>"
            MAP_TLM STATE RAW
              MAP_ITEM X X
              MAP_ITEM LEVEL <%= %w(TOP X NOPE)[channel - 1] %>
          <% end %>
        TEXT
        model = build_model(db_shard: 1)
        model.deploy(@gem_path, { 'num_channels' => '2' })
        instances = TargetModel.ontology_instances(ontology_name: 'PAD', scope: 'DEFAULT')
        expect(instances.map { |instance| instance.values_at('target_name', 'instance', 'label') }).to eql [['TGT', 'CH1', 'Channel 1'], ['TGT', 'CH2', 'Channel 2']]
        expect(instances.map { |instance| instance['telemetry']['STATE']['packet_name'] }).to eql ['PAD_CH1_STATE', 'PAD_CH2_STATE']
        expect(instances.map { |instance| instance['telemetry']['STATE']['items']['LEVEL'] }).to eql [[['RAW', 'TOP']], [['RAW', 'X']]]
        packet = JSON.parse(Store.instance(db_shard: 1).hget('DEFAULT__openc3tlm__TGT', 'PAD_CH2_STATE'), allow_nan: true)
        expect(packet['ontology']).to eql({ 'name' => 'PAD', 'version' => '1.0', 'packet' => 'STATE', 'instance' => 'CH2', 'label' => 'Channel 2' })
        expect(Store.instance(db_shard: 0).hexists('DEFAULT__openc3tlm__TGT', 'PAD_CH2_STATE')).to be false
        expect { model.deploy(@gem_path, { 'num_channels' => '3' }) }.to raise_error(/target\.txt:\d+ \(PAD CH3\): Item TGT RAW NOPE does not exist/)
      end

      it "finds every version the target meets, and says what it has besides them" do
        OntologyModel.new(name: 'PAD', versions: { '1.0' => pad_definition, '2.0' => pad_definition('2.0', "  APPEND_ITEM TOP 8 UINT\n") }, scope: 'DEFAULT').update
        target_txt("#{IMPLEMENTS_PAD}    MAP_ITEM TOP TOP\n    MAP_ITEM MORE TOP\n")
        model = build_model
        expect { model.deploy(@gem_path, {}) }.to output(/Target TGT PAD also has STATE MORE, which PAD doesn't define\nTarget TGT PAD also meets 2\.0/).to_stdout
        [nil, '1', '2'].each { |version| expect(TargetModel.ontology_instances(ontology_name: 'PAD', version: version, scope: 'DEFAULT').length).to eql 1 }
        expect(TargetModel.packet('TGT', 'PAD_STATE', scope: 'DEFAULT')['items'].map { |item| item['name'] }).to include('X', 'LEVEL', 'TOP', 'MORE')
      end

      it "never resolves LATEST to the ontology packets" do
        target_txt(IMPLEMENTS_PAD)
        build_model.deploy(@gem_path, {})
        TargetModel.class_variable_set(:@@item_map_cache, {})
        map = TargetModel.get_item_to_packet_map('TGT', scope: 'DEFAULT')
        expect(map['X']).to eql ['RAW']
        expect(map).not_to include('LEVEL')
        expect(TargetModel.all_item_names('TGT', scope: 'DEFAULT')).to include('X', 'TOP')
        expect(TargetModel.all_item_names('TGT', scope: 'DEFAULT')).not_to include('LEVEL')
        expect(TargetModel.rebuild_target_allitems_list('TGT', scope: 'DEFAULT')).not_to include('LEVEL')
      end

      it "accepts mappings from plugin.txt" do
        model = build_model
        Tempfile.create('plugin.txt') do |file|
          file.write(IMPLEMENTS_PAD.gsub('X X', 'X NOPE'))
          file.close
          parser = ConfigParser.new
          parser.parse_file(file.path) { |keyword, params| model.handle_config(parser, keyword, params) if keyword }
        end
        expect { model.deploy(@gem_path, {}) }.to raise_error(/plugin\.txt:3: Item TGT RAW NOPE does not exist/)
        target_txt("IMPLEMENTS PAD 1\n")
        expect { model.deploy(@gem_path, {}) }.to raise_error(/PAD is already implemented by this target/)
      end

      it "only combines packets which one microservice decommutates" do
        File.write(@tlm_path, "#{File.read(@tlm_path)}\nTELEMETRY TGT SECOND BIG_ENDIAN\n  APPEND_ITEM TOP 8 UINT\n")
        target_txt(IMPLEMENTS_PAD.sub('    MAP_ITEM LEVEL', "  MAP_TLM STATE SECOND\n    MAP_ITEM LEVEL"))
        model = build_model(target_microservices: { 'DECOM' => [['RAW'], ['SECOND']] })
        expect { model.deploy(@gem_path, {}) }.to raise_error(/PAD_STATE combines items from RAW and SECOND/)
        model.target_microservices = { 'DECOM' => [['RAW', 'SECOND']] }
        model.deploy(@gem_path, {})
        expect(TargetModel.ontology_instances(scope: 'DEFAULT')[0]['telemetry']['STATE']['items']).to eql({ 'X' => [['RAW', 'X']], 'LEVEL' => [['SECOND', 'TOP']] })
      end

      it "leaves targets without IMPLEMENTS alone" do
        build_model.deploy(@gem_path, {})
        expect(@files.keys.grep(/#{Target::ONTOLOGY_FILENAME}/)).to be_empty
        expect(TargetModel.get(name: 'TGT', scope: 'DEFAULT')['ontologies']).to eql []
      end

      it "doesn't let a plugin ship the generated file" do
        target_txt(IMPLEMENTS_PAD)
        File.write(File.join(File.dirname(@tlm_path), Target::ONTOLOGY_FILENAME), "\n")
        expect { build_model.deploy(@gem_path, {}) }.to raise_error(/#{Target::ONTOLOGY_FILENAME} is reserved/)
      end

      it "leaves ontology packets out of an XTCE export" do
        target_txt(IMPLEMENTS_PAD)
        Dir.mktmpdir do |output_dir|
          expect { build_model.deploy(@gem_path, { 'xtce_output' => output_dir }) }.to output.to_stdout
          xtce = Dir[File.join(output_dir, '**', '*.xtce')]
          expect(xtce.length).to eql 1
          expect(File.read(xtce[0])).not_to include('PAD_STATE')
        end
      end

      it "needs the ontology to be installed" do
        target_txt(IMPLEMENTS_PAD.sub('PAD 1', 'OTHER 1'))
        model = build_model
        expect { model.deploy(@gem_path, {}) }.to raise_error(/Target TGT implements OTHER which isn't installed/)
        expect { model.deploy(@gem_path, {}, validate_only: true) }.to raise_error(/isn't installed/)
      end

      it "uses the ontologies of the plugin being installed" do
        target_txt(IMPLEMENTS_PAD.sub('PAD 1', 'NEW 1'))
        model = build_model
        model.plugin_ontologies = { 'NEW' => { '1.0' => pad_definition } }
        model.deploy(@gem_path, {}, validate_only: true)
        expect(model.ontologies[0]['ontology']).to eql 'NEW'
        expect(@files).to be_empty
      end

      it "warns in a dry run which can't read the installed ontologies" do
        target_txt(IMPLEMENTS_PAD)
        model = build_model
        allow(OntologyModel).to receive(:all).and_raise('no connection')
        expect { model.deploy(@gem_path, {}, validate_only: true) }.to output(/Warning: Can't check that target TGT implements PAD .*no connection/).to_stdout
        expect { model.deploy(@gem_path, {}) }.to raise_error('no connection')
        target_txt(IMPLEMENTS_PAD.sub('X X', 'X NOPE'))
        expect { expect { model.deploy(@gem_path, {}, validate_only: true) }.to raise_error(/NOPE does not exist/) }.to output(/Warning/).to_stdout
      end

      it "puts the ontology packets on the target's db_shard" do
        target_txt(IMPLEMENTS_PAD)
        build_model(db_shard: 1).deploy(@gem_path, {})
        expect(Store.instance(db_shard: 1).hexists('DEFAULT__openc3tlm__TGT', 'PAD_STATE')).to be true
        expect(Store.instance(db_shard: 0).hexists('DEFAULT__openc3tlm__TGT', 'PAD_STATE')).to be false
      end
    end

    describe "check_column_header_lengths" do
      def build_system(packet)
        packet_config = double("PacketConfig", telemetry: { "INST" => { "PKT" => packet } }, commands: {})
        double("System", packet_config: packet_config)
      end

      it "raises if an item name plus its value type suffix exceeds the QuestDB column name limit" do
        model = TargetModel.new(folder_name: "INST", name: "INST", scope: "DEFAULT", plugin: 'PLUGIN')
        packet = Packet.new("INST", "PKT")
        packet.define_item("A" * 125, 0, 8, :UINT) # 125 + "__C" = 128
        expect { model.check_column_header_lengths(build_system(packet)) }.to raise_error(/124 bytes \(UTF-8\) or less.*\(125\)/m)
      end

      it "does not raise for names within the limit" do
        model = TargetModel.new(folder_name: "INST", name: "INST", scope: "DEFAULT", plugin: 'PLUGIN')
        packet = Packet.new("INST", "PKT")
        packet.define_item("A" * 124, 0, 8, :UINT)
        expect { model.check_column_header_lengths(build_system(packet)) }.to_not raise_error
      end

      it "measures names in UTF-8 bytes" do
        model = TargetModel.new(folder_name: "INST", name: "INST", scope: "DEFAULT", plugin: 'PLUGIN')
        packet = Packet.new("INST", "PKT")
        packet.define_item("\u00C9" * 63, 0, 8, :UINT) # 63 characters, 126 bytes
        expect { model.check_column_header_lengths(build_system(packet)) }.to raise_error(/\(126\)/)
        packet = Packet.new("INST", "PKT")
        packet.define_item("\u00C9" * 62, 0, 8, :UINT) # 62 characters, 124 bytes
        expect { model.check_column_header_lengths(build_system(packet)) }.to_not raise_error
      end
    end

    describe "limits groups" do
      before(:each) do
        @target_dir = File.join(SPEC_DIR, "install", "config", "targets")
      end

      it "stores the groups and the LIMITS_GROUP packet of the target which defines them" do
        model = TargetModel.new(folder_name: "SYSTEM", name: "SYSTEM", scope: "DEFAULT", db_shard: 1)
        model.create
        model.update_store(System.new(["SYSTEM"], @target_dir))
        expect(TargetModel.get(name: "SYSTEM", scope: "DEFAULT")["limits_groups"]).to eql %w(FIRST SECOND)
        expect(Store.hkeys("DEFAULT__limits_groups").sort).to eql %w(SYSTEM__FIRST SYSTEM__SECOND)

        db_shard1 = Store.instance(db_shard: 1)
        packet = JSON.parse(db_shard1.hget("DEFAULT__openc3tlm__SYSTEM", "LIMITS_GROUP"))
        expect(packet["virtual"]).to be true
        expect(packet["hidden"]).to be_falsey
        items = packet["items"].map { |item| item["name"] }
        expect(items).to include("FIRST", "FIRST_ENABLED", "SECOND", "SECOND_ENABLED")
        # The CVT is seeded like any packet so it can be read before it's published
        expect(db_shard1.hexists("DEFAULT__tlm__SYSTEM", "LIMITS_GROUP")).to be true
        # LATEST never resolves to LIMITS_GROUP
        expect(TargetModel.get_item_to_packet_map("SYSTEM", scope: "DEFAULT")).to_not have_key("FIRST")
      end

      it "leaves the LIMITS_GROUP items out of the LATEST item list" do
        model = TargetModel.new(folder_name: "SYSTEM", name: "SYSTEM", scope: "DEFAULT", db_shard: 1)
        model.create
        model.update_store(System.new(["SYSTEM"], @target_dir))
        # LATEST can't resolve a limits group so listing one breaks get_tlm_available
        items = TargetModel.all_item_names("SYSTEM", scope: "DEFAULT")
        expect(items).to include("PACKET_TIMESECONDS")
        expect(items).to_not include("FIRST", "FIRST_ENABLED", "SECOND", "SECOND_ENABLED")

        # Rebuilding the list leaves them out too
        Store.instance(db_shard: 1).del("DEFAULT__openc3tlm__SYSTEM__allitems")
        items = TargetModel.all_item_names("SYSTEM", scope: "DEFAULT")
        expect(items).to include("PACKET_TIMESECONDS")
        expect(items).to_not include("FIRST", "FIRST_ENABLED", "SECOND", "SECOND_ENABLED")
      end

      it "fails for a target with a telemetry packet of its own named LIMITS_GROUP" do
        Dir.mktmpdir do |dir|
          FileUtils.cp_r(File.join(@target_dir, "SYSTEM"), dir)
          File.write(File.join(dir, "SYSTEM", "cmd_tlm", "own_tlm.txt"), "TELEMETRY SYSTEM LIMITS_GROUP BIG_ENDIAN \"Mine\"\n  APPEND_ITEM MINE 8 UINT\n")
          expect { System.new(["SYSTEM"], dir) }.to raise_error(/Telemetry packet name LIMITS_GROUP is reserved/)
        end
      end
    end

    describe "check_limits_groups" do
      def build_system(groups, name = "INST")
        double("System", limits: double("Limits", groups: { name => groups }))
      end

      def model(name = "INST")
        TargetModel.new(folder_name: name, name: name, scope: "DEFAULT", plugin: 'PLUGIN')
      end

      def install_groups(target_name, groups)
        TargetModel.new(folder_name: target_name, name: target_name, scope: "DEFAULT", plugin: 'OTHER', limits_groups: groups.keys).create
        groups.each { |group, items| Store.hset("DEFAULT__limits_groups", "#{target_name}__#{group}", JSON.generate(items)) }
      end

      it "allows the same group name in different targets" do
        install_groups("INST2", { "TEMPS" => [%w(INST2 HEALTH_STATUS TEMP1)] })
        expect(Logger).not_to receive(:warn)
        model.check_limits_groups(build_system({ "TEMPS" => [%w(INST HEALTH_STATUS TEMP1)] }))
      end

      it "skips the member of a group which contains itself" do
        groups = { "TEMPS" => [%w(INST HEALTH_STATUS TEMP1), %w(INST LIMITS_GROUP TEMPS)] }
        expect(Logger).to receive(:warn).with("LIMITS_GROUP INST TEMPS contains itself: INST TEMPS -> INST TEMPS. Skipping its member INST LIMITS_GROUP TEMPS since nested limits groups can't form a loop.")
        model.check_limits_groups(build_system(groups))
        expect(groups).to eql({ "TEMPS" => [%w(INST HEALTH_STATUS TEMP1)] })
      end

      it "skips the member of the target which closes a loop through groups of other targets" do
        install_groups("INST2", { "B" => [%w(INST2 LIMITS_GROUP C)], "C" => [%w(INST LIMITS_GROUP A)] })
        groups = { "A" => [%w(INST2 LIMITS_GROUP B), %w(INST HEALTH_STATUS TEMP1)] }
        expect(Logger).to receive(:warn).with("LIMITS_GROUP INST A contains itself: INST A -> INST2 B -> INST2 C -> INST A. Skipping its member INST2 LIMITS_GROUP B since nested limits groups can't form a loop.")
        model.check_limits_groups(build_system(groups))
        expect(groups).to eql({ "A" => [%w(INST HEALTH_STATUS TEMP1)] })
      end

      it "skips one member per loop" do
        # A -> B -> A and A -> C -> A each lose their last member of INST
        groups = { "A" => [%w(INST LIMITS_GROUP B), %w(INST LIMITS_GROUP C)], "B" => [%w(INST LIMITS_GROUP A)], "C" => [%w(INST LIMITS_GROUP A)] }
        warnings = []
        allow(Logger).to receive(:warn) { |message| warnings << message }
        model.check_limits_groups(build_system(groups))
        expect(warnings.length).to eql 2
        expect(groups).to eql({ "A" => [%w(INST LIMITS_GROUP B), %w(INST LIMITS_GROUP C)], "B" => [], "C" => [] })
      end

      it "only warns about a loop between groups of other targets" do
        # Install never stores one but leave the other targets' groups alone if it's there
        install_groups("INST2", { "B" => [%w(INST2 LIMITS_GROUP C)], "C" => [%w(INST2 LIMITS_GROUP B)] })
        groups = { "A" => [%w(INST2 LIMITS_GROUP B)] }
        expect(Logger).to receive(:warn).with(/LIMITS_GROUP INST2 C contains itself: INST2 B -> INST2 C -> INST2 B\. Nested limits groups can't form a loop\./)
        model.check_limits_groups(build_system(groups))
        expect(groups).to eql({ "A" => [%w(INST2 LIMITS_GROUP B)] })
      end

      it "replaces the target's own installed groups" do
        # The old definition loops but the new one doesn't
        install_groups("INST", { "A" => [%w(INST LIMITS_GROUP A)] })
        expect(Logger).not_to receive(:warn)
        model.check_limits_groups(build_system({ "A" => [%w(INST HEALTH_STATUS TEMP1)] }))
      end

      it "allows nesting, shared children and children which aren't installed yet" do
        install_groups("INST2", { "THERMAL" => [%w(INST2 HEALTH_STATUS TEMP1)] })
        groups = {
          "SPACECRAFT" => [%w(INST2 LIMITS_GROUP THERMAL), %w(INST LIMITS_GROUP POWER), %w(INST LIMITS_GROUP LATER)],
          "POWER" => [%w(INST2 LIMITS_GROUP THERMAL), %w(INST HEALTH_STATUS VOLTS)],
        }
        expect(Logger).not_to receive(:warn)
        model.check_limits_groups(build_system(groups))
      end
    end

    describe "check_command_default_sizes" do
      def build_system(packet)
        packet_config = double("PacketConfig", telemetry: {}, commands: { "INST" => { "PKT" => packet } })
        double("System", packet_config: packet_config)
      end

      it "raises if a command STRING default doesn't fit" do
        model = TargetModel.new(folder_name: "INST", name: "INST", scope: "DEFAULT", plugin: 'PLUGIN')
        packet = Packet.new("INST", "PKT")
        item = packet.append_item("ITEM", 32, :STRING)
        item.default = "TOO LONG"
        expect { model.check_command_default_sizes(build_system(packet)) }.to raise_error(ArgumentError, /INST PKT ITEM: default value of 8 bytes/)
        item.default = "FITS"
        expect { model.check_command_default_sizes(build_system(packet)) }.to_not raise_error
      end
    end

    describe "destroy" do
      before(:each) do
        @target_dir = File.join(SPEC_DIR, "install", "config")
      end

      it "works on created but not deployed instances" do
        model = TargetModel.new(name: "UNKNOWN", scope: "DEFAULT")
        model.create
        tgt = JSON.parse(Store.hget("DEFAULT__openc3_targets", "UNKNOWN"))
        expect(tgt['name']).to eql "UNKNOWN"
        model.destroy
        tgt = Store.hget("DEFAULT__openc3_targets", "UNKNOWN")
        expect(tgt).to be nil
      end

      it "destroys any deployed Target microservices" do
        orig_keys = get_all_redis_keys()
        # Add in the keys that remain when a target is destroyed
        orig_keys << "DEFAULT__CONFIG"
        orig_keys << "DEFAULT__openc3cmd__UNKNOWN"
        orig_keys << "DEFAULT__openc3tlm__UNKNOWN"
        orig_keys << "DEFAULT__openc3cmd__UNKNOWN__hidden"
        orig_keys << "DEFAULT__openc3tlm__UNKNOWN__hidden"
        orig_keys << "DEFAULT__openc3tlm__INST__allitems"
        orig_keys << "DEFAULT__openc3tlm__SYSTEM__allitems"
        orig_keys << "DEFAULT__limits_sets"
        orig_keys << "DEFAULT__tlm__UNKNOWN"
        orig_keys << "openc3_microservices"

        umodel = double(MicroserviceModel)
        # MULTI, DECOM, COMMANDLOG, PACKETLOG, CLEANUP, and TSDB for each of the two targets
        expect(umodel).to receive(:destroy).exactly(12).times
        expect(MicroserviceModel).to receive(:get_model).and_return(umodel).exactly(12).times
        inst_model = TargetModel.new(folder_name: "INST", name: "INST", scope: "DEFAULT", plugin: "INST_PLUGIN")
        inst_model.create
        inst_model.deploy(@target_dir, {})

        config = ConfigTopic.read(scope: 'DEFAULT')
        expect(config[0][1]['kind']).to eql 'created'
        expect(config[0][1]['type']).to eql 'target'
        expect(config[0][1]['name']).to eql 'INST'
        expect(config[0][1]['plugin']).to eql 'INST_PLUGIN'

        sys_model = TargetModel.new(folder_name: "SYSTEM", name: "SYSTEM", scope: "DEFAULT", plugin: "SYSTEM_PLUGIN")
        sys_model.create
        sys_model.deploy(@target_dir, {})

        config = ConfigTopic.read(scope: 'DEFAULT')
        expect(config[0][1]['kind']).to eql 'created'
        expect(config[0][1]['type']).to eql 'target'
        expect(config[0][1]['name']).to eql 'SYSTEM'
        expect(config[0][1]['plugin']).to eql 'SYSTEM_PLUGIN'

        keys = get_all_redis_keys()
        # Spot check some keys
        expect(keys).to include("DEFAULT__CONFIG")
        expect(keys).to include("DEFAULT__limits_sets")
        expect(keys).to include("DEFAULT__limits_groups")
        expect(keys).to include("DEFAULT__openc3_targets")
        expect(keys).to include("DEFAULT__openc3cmd__INST")
        expect(keys).to include("DEFAULT__openc3tlm__INST")
        targets = Store.hgetall("DEFAULT__openc3_targets")
        expect(targets.keys).to include("INST")

        inst_model.destroy
        config = ConfigTopic.read(scope: 'DEFAULT')
        expect(config[0][1]['kind']).to eql 'deleted'
        expect(config[0][1]['type']).to eql 'target'
        expect(config[0][1]['name']).to eql 'INST'
        expect(config[0][1]['plugin']).to eql 'INST_PLUGIN'

        sys_model.destroy
        config = ConfigTopic.read(scope: 'DEFAULT')
        expect(config[0][1]['kind']).to eql 'deleted'
        expect(config[0][1]['type']).to eql 'target'
        expect(config[0][1]['name']).to eql 'SYSTEM'
        expect(config[0][1]['plugin']).to eql 'SYSTEM_PLUGIN'

        targets = Store.hgetall("DEFAULT__openc3_targets")
        expect(targets.keys).to_not include("INST")
        keys = get_all_redis_keys()
        expect(orig_keys.sort).to eql keys.sort
      end
    end

    describe "dynamic_update" do
      before(:each) do
        @scope = "DEFAULT"
        @target = "INST"
        setup_system()
        @model = TargetModel.new(folder_name: @target, name: "INST", scope: @scope)
        @model.create
        @model.update_store(System.new([@target], File.join(SPEC_DIR, 'install', 'config', 'targets')))
        @s3 = instance_double("Aws::S3::Client")
        allow(Aws::S3::Client).to receive(:new).and_return(@s3)
        allow(@s3).to receive(:head_bucket)
        allow(@s3).to receive(:delete_bucket)
        @saved_cloud = ENV['OPENC3_CLOUD']
        @saved_no_checksum = ENV['OPENC3_NO_S3_CHECKSUM']
      end

      # The tests change these to exercise checksums; leaking them makes later
      # specs skip local_s3 and hit a real S3 endpoint
      after(:each) do
        ENV['OPENC3_CLOUD'] = @saved_cloud
        ENV['OPENC3_NO_S3_CHECKSUM'] = @saved_no_checksum
      end

      after(:each) do
        # Examples below set this to 'aws'; leaving it set makes later specs skip local_s3()
        ENV['OPENC3_CLOUD'] = 'local'
      end

      it "adds new commands" do
        packet = Packet.new("INST", "NEW_CMD")
        cmd_log_model = MicroserviceModel.new(folder_name: "INST", name: "DEFAULT__COMMANDLOG__INST", scope: @scope)
        cmd_log_model.create
        tsdb_model = MicroserviceModel.new(folder_name: "INST", name: "DEFAULT__TSDB__INST", scope: @scope)
        tsdb_model.create

        ENV['OPENC3_CLOUD'] = 'aws' # Checksum should be used
        pkts = Store.hgetall("#{@scope}__openc3cmd__#{@target}")
        expect(pkts.keys).to_not include("NEW_CMD")
        expect(pkts.keys).to include("ABORT")

        expect(@s3).to receive(:put_object).with(
          bucket: 'config',
          key: "#{@scope}/targets_modified/#{@target}/cmd_tlm/dynamic_tlm.txt",
          body: anything,
          cache_control: nil,
          content_type: nil,
          metadata: nil,
          checksum_algorithm: anything
        )

        @model.dynamic_update([packet], :COMMAND)

        # Make sure the Store gets updated with the new packet
        pkts = Store.hgetall("#{@scope}__openc3cmd__#{@target}")
        expect(pkts.keys).to include("NEW_CMD")
        expect(pkts.keys).to include("ABORT") # Other commands should still be there
        model = MicroserviceModel.get_model(name: "DEFAULT__COMMANDLOG__INST", scope: @scope)
        expect(model.topics).to include("DEFAULT__COMMAND__{INST}__NEW_CMD")
      end

      it "adds new telemetry" do
        packet = Packet.new("INST", "NEW_TLM")
        pkt_log_model = MicroserviceModel.new(folder_name: "INST", name: "DEFAULT__PACKETLOG__INST", scope: @scope)
        pkt_log_model.create
        decom_model = MicroserviceModel.new(folder_name: "INST", name: "DEFAULT__DECOM__INST", scope: @scope)
        decom_model.create
        tsdb_model = MicroserviceModel.new(folder_name: "INST", name: "DEFAULT__TSDB__INST", scope: @scope)
        tsdb_model.create

        ENV['OPENC3_CLOUD'] = 'aws' # Checksum should be used unless ...
        ENV['OPENC3_NO_S3_CHECKSUM'] = "1" # Explicitly disable checksum
        pkts = Store.hgetall("#{@scope}__openc3tlm__#{@target}")
        expect(pkts.keys).to_not include("NEW_TLM")
        expect(pkts.keys).to include("HEALTH_STATUS")

        expect(@s3).to receive(:put_object).with(
          bucket: 'config',
          key: "#{@scope}/targets_modified/#{@target}/cmd_tlm/dynamic_tlm.txt",
          body: anything,
          cache_control: nil,
          content_type: nil,
          metadata: nil
        )

        @model.dynamic_update([packet], :TELEMETRY)

        # Make sure the Store gets updated with the new packet
        pkts = Store.hgetall("#{@scope}__openc3tlm__#{@target}")
        expect(pkts.keys).to include("NEW_TLM")
        expect(pkts.keys).to include("HEALTH_STATUS") # Other telemetry should still be there
        model = MicroserviceModel.get_model(name: "DEFAULT__PACKETLOG__INST", scope: @scope)
        expect(model.topics).to include("DEFAULT__TELEMETRY__{INST}__NEW_TLM")
        model = MicroserviceModel.get_model(name: "DEFAULT__DECOM__INST", scope: @scope)
        expect(model.topics).to include("DEFAULT__TELEMETRY__{INST}__NEW_TLM")
      end
    end

    # Tests for GitHub issue #2855:
    # Stale tlmcnt Redis keys cause interface disconnect loops.
    # When a plugin is upgraded and packets are removed, old Redis TELEMETRYCNTS keys
    # remain. When the interface receives a packet and tries to sync counts, it calls
    # System.telemetry.packet() for every key in Redis — including the stale ones —
    # which raises RuntimeError and causes the interface to disconnect and reconnect.
    describe "stale tlmcnt Redis key handling" do
      before(:each) do
        setup_system()
        model = TargetModel.new(folder_name: "INST", name: "INST", scope: "DEFAULT")
        model.create
        model.update_store(System.new(['INST'], File.join(SPEC_DIR, 'install', 'config', 'targets')))
        # Reset class-level sync state between tests
        TargetModel.class_variable_set(:@@sync_packet_count_data, {})
        TargetModel.class_variable_set(:@@sync_packet_count_time, nil)
        TargetModel.class_variable_set(:@@sync_packet_count_target_names, Set.new)
        TargetModel.class_variable_set(:@@sync_packet_count_in_progress, false)
        TargetModel.class_variable_set(:@@stale_packet_keys_warned, Set.new)
      end

      describe "self.init_tlm_packet_counts" do
        it "skips stale Redis key and logs a warning" do
          # Simulate a stale Redis key left over from a removed packet definition.
          # INST currently defines HEALTH_STATUS, ADCS, PARAMS, IMAGE, MECH, HIDDEN —
          # OLD_PACKET was removed when the plugin was upgraded but its Redis key remains.
          Store.hset("DEFAULT__TELEMETRYCNTS__{INST}", "OLD_PACKET", 5)
          Store.hset("DEFAULT__TELEMETRYCNTS__{INST}", "HEALTH_STATUS", 10)

          # init_tlm_packet_counts must skip the stale key rather than raising RuntimeError.
          expect { TargetModel.init_tlm_packet_counts(["INST"], scope: "DEFAULT") }.not_to raise_error
        end

        # GitHub issue #2868: a microservice still running the old packet
        # definitions during an upgrade can recreate counts for removed packets
        it "removes the count of a packet the target no longer defines" do
          Store.hset("DEFAULT__TELEMETRYCNTS__{INST}", "OLD_PACKET", 5)
          Store.hset("DEFAULT__TELEMETRYCNTS__{INST}", "HEALTH_STATUS", 10)

          expect(Logger).to receive(:info).with("Removed stale tlmcnt Redis keys for INST packets that are no longer defined: OLD_PACKET")
          expect(Logger).not_to receive(:warn)
          TargetModel.init_tlm_packet_counts(["INST"], scope: "DEFAULT")

          expect(Store.hgetall("DEFAULT__TELEMETRYCNTS__{INST}")).to eql({ "HEALTH_STATUS" => "10" })
        end

        it "keeps the count of a packet that is defined but not loaded and warns" do
          # DYNAMIC_PACKET is in the target's packet definitions (e.g. added with
          # dynamic_update) but this System didn't load it
          Store.hset("DEFAULT__openc3tlm__INST", "DYNAMIC_PACKET", "{}")
          Store.hset("DEFAULT__TELEMETRYCNTS__{INST}", "DYNAMIC_PACKET", 5)

          expect(Logger).to receive(:warn).with(/Stale tlmcnt Redis key detected for unknown packet INST DYNAMIC_PACKET/)
          TargetModel.init_tlm_packet_counts(["INST"], scope: "DEFAULT")

          expect(Store.hget("DEFAULT__TELEMETRYCNTS__{INST}", "DYNAMIC_PACKET")).to eql("5")
        end

        it "keeps the counts and warns when the target isn't installed" do
          Store.hdel("DEFAULT__openc3_targets", "INST")
          Store.hset("DEFAULT__TELEMETRYCNTS__{INST}", "OLD_PACKET", 5)

          expect(Logger).to receive(:warn).with(/Stale tlmcnt Redis key detected for unknown packet INST OLD_PACKET/)
          TargetModel.init_tlm_packet_counts(["INST"], scope: "DEFAULT")

          expect(Store.hget("DEFAULT__TELEMETRYCNTS__{INST}", "OLD_PACKET")).to eql("5")
        end

        it "warns only once per unloaded packet per init (epoch reset)" do
          Store.hset("DEFAULT__openc3tlm__INST", "DYNAMIC_PACKET", "{}")
          Store.hset("DEFAULT__TELEMETRYCNTS__{INST}", "DYNAMIC_PACKET", 5)

          warn_count = 0
          allow(Logger).to receive(:warn) { |msg| warn_count += 1 if msg.include?("DYNAMIC_PACKET") }

          # First init — warns once
          TargetModel.init_tlm_packet_counts(["INST"], scope: "DEFAULT")
          expect(warn_count).to eq(1)

          # Second init resets the epoch and warns again
          TargetModel.init_tlm_packet_counts(["INST"], scope: "DEFAULT")
          expect(warn_count).to eq(2)
        end

        it "still updates counts for known packets" do
          Store.hset("DEFAULT__TELEMETRYCNTS__{INST}", "OLD_PACKET", 5)
          Store.hset("DEFAULT__TELEMETRYCNTS__{INST}", "HEALTH_STATUS", 10)

          allow(Logger).to receive(:warn)
          TargetModel.init_tlm_packet_counts(["INST"], scope: "DEFAULT")

          expect(System.telemetry.packet("INST", "HEALTH_STATUS").received_count).to eq(10)
        end
      end

      describe "self.sync_tlm_packet_counts" do
        it "skips stale Redis key and logs a warning" do
          Store.hset("DEFAULT__TELEMETRYCNTS__{INST}", "OLD_PACKET", 5)

          packet = System.telemetry.packet("INST", "HEALTH_STATUS")
          # sync_packet_count_time=nil forces the periodic Redis sync to run immediately
          TargetModel.class_variable_set(:@@sync_packet_count_time, nil)

          expect { TargetModel.sync_tlm_packet_counts(packet, ["INST"], scope: "DEFAULT") }.not_to raise_error
        end

        it "logs a warning for the stale key" do
          Store.hset("DEFAULT__TELEMETRYCNTS__{INST}", "OLD_PACKET", 5)

          packet = System.telemetry.packet("INST", "HEALTH_STATUS")
          TargetModel.class_variable_set(:@@sync_packet_count_time, nil)

          expect(Logger).to receive(:warn).with(/Stale tlmcnt Redis key detected for unknown packet INST OLD_PACKET/)
          TargetModel.sync_tlm_packet_counts(packet, ["INST"], scope: "DEFAULT")
        end

        it "warns only once per stale key within an epoch" do
          Store.hset("DEFAULT__TELEMETRYCNTS__{INST}", "OLD_PACKET", 5)

          packet = System.telemetry.packet("INST", "HEALTH_STATUS")

          warn_count = 0
          allow(Logger).to receive(:warn) { |msg| warn_count += 1 if msg.include?("OLD_PACKET") }

          # First sync — warns once
          TargetModel.class_variable_set(:@@sync_packet_count_time, nil)
          TargetModel.sync_tlm_packet_counts(packet, ["INST"], scope: "DEFAULT")
          expect(warn_count).to eq(1)

          # Second sync (forcing another Redis sync) must NOT repeat the warning
          TargetModel.class_variable_set(:@@sync_packet_count_time, nil)
          TargetModel.sync_tlm_packet_counts(packet, ["INST"], scope: "DEFAULT")
          expect(warn_count).to eq(1)
        end

        it "still updates counts for known packets" do
          packet = System.telemetry.packet("INST", "HEALTH_STATUS")
          TargetModel.class_variable_set(:@@sync_packet_count_time, nil)

          TargetModel.sync_tlm_packet_counts(packet, ["INST"], scope: "DEFAULT")

          expect(packet.received_count).to be > 0
        end

        it "keeps the counts it couldn't write when a Redis write fails" do
          health_status = System.telemetry.packet("INST", "HEALTH_STATUS")
          adcs = System.telemetry.packet("INST", "ADCS")
          TargetModel.class_variable_set(:@@sync_packet_count_data, { "INST" => { "HEALTH_STATUS" => 2 } })
          calls = 0
          allow(TargetModel).to receive(:increment_telemetry_count).and_wrap_original do |original, *args, **kwargs|
            calls += 1
            raise "Redis unavailable" if calls == 2
            original.call(*args, **kwargs)
          end
          TargetModel.class_variable_set(:@@sync_packet_count_time, nil)
          expect { TargetModel.sync_tlm_packet_counts(adcs, ["INST"], scope: "DEFAULT") }.to raise_error("Redis unavailable")
          # HEALTH_STATUS was written so it isn't replayed, ADCS is kept for the next sync
          expect(TargetModel.get_telemetry_count("INST", "HEALTH_STATUS", scope: "DEFAULT")).to eql 2
          expect(TargetModel.class_variable_get(:@@sync_packet_count_data)).to eql({ "INST" => { "ADCS" => 1 } })

          TargetModel.class_variable_set(:@@sync_packet_count_time, nil)
          TargetModel.sync_tlm_packet_counts(health_status, ["INST"], scope: "DEFAULT")
          expect(TargetModel.get_telemetry_count("INST", "HEALTH_STATUS", scope: "DEFAULT")).to eql 3
          expect(TargetModel.get_telemetry_count("INST", "ADCS", scope: "DEFAULT")).to eql 1
        end

        it "includes counts queued by other threads when reading back the global counters" do
          Store.hset("DEFAULT__TELEMETRYCNTS__{INST}", "HEALTH_STATUS", 10)
          packet = System.telemetry.packet("INST", "ADCS")
          allow(TargetModel).to receive(:get_all_telemetry_counts).and_wrap_original do |original, target_name, **kwargs|
            # Another decom in the process queues a packet after the flush
            TargetModel.class_variable_get(:@@sync_packet_count_data)["INST"] = { "HEALTH_STATUS" => 2 } if target_name == "INST"
            original.call(target_name, **kwargs)
          end
          TargetModel.class_variable_set(:@@sync_packet_count_time, nil)
          TargetModel.sync_tlm_packet_counts(packet, ["INST"], scope: "DEFAULT")
          expect(System.telemetry.packet("INST", "HEALTH_STATUS").received_count).to eql 12
        end

        it "reads back the counts of every target decom'd in the process, not just the syncing decom's" do
          # Another decom in the process (e.g. a MICROSERVICE_GROUP) handles SYSTEM,
          # which has 5000 packets from before a restart
          Store.hset("DEFAULT__TELEMETRYCNTS__{SYSTEM}", "META", 5000)
          TargetModel.class_variable_set(:@@sync_packet_count_time, Time.now)
          TargetModel.sync_tlm_packet_counts(System.telemetry.packet("SYSTEM", "META"), ["SYSTEM"], scope: "DEFAULT")
          expect(System.telemetry.packet("SYSTEM", "META").received_count).to eql 1
          # The INST decom wins the next sync
          TargetModel.class_variable_set(:@@sync_packet_count_time, nil)
          TargetModel.sync_tlm_packet_counts(System.telemetry.packet("INST", "ADCS"), ["INST"], scope: "DEFAULT")
          expect(System.telemetry.packet("SYSTEM", "META").received_count).to eql 5001
        end

        it "doesn't start a sync while another one is reading back the counts" do
          Store.hset("DEFAULT__TELEMETRYCNTS__{INST}", "HEALTH_STATUS", 10)
          health_status = System.telemetry.packet("INST", "HEALTH_STATUS")
          nested = false
          allow(TargetModel).to receive(:get_all_telemetry_counts).and_wrap_original do |original, target_name, **kwargs|
            counts = original.call(target_name, **kwargs)
            if target_name == "INST" and !nested
              nested = true
              # Another decom's packet arrives after this read, once the sync period
              # has passed again, before this sync applies what it read
              TargetModel.class_variable_set(:@@sync_packet_count_time, nil)
              TargetModel.sync_tlm_packet_counts(health_status, ["INST"], scope: "DEFAULT")
            end
            counts
          end
          TargetModel.class_variable_set(:@@sync_packet_count_time, nil)
          TargetModel.sync_tlm_packet_counts(System.telemetry.packet("INST", "ADCS"), ["INST"], scope: "DEFAULT")
          # 10 from Redis plus the one not written yet, not the 10 read before it
          expect(health_status.received_count).to eql 11
          TargetModel.class_variable_set(:@@sync_packet_count_time, nil)
          TargetModel.sync_tlm_packet_counts(System.telemetry.packet("INST", "ADCS"), ["INST"], scope: "DEFAULT")
          expect(TargetModel.get_telemetry_count("INST", "HEALTH_STATUS", scope: "DEFAULT")).to eql 11
          expect(health_status.received_count).to eql 11
        end
      end
    end

    describe "multiple db_shards" do
      # INST lives on db_shard 1 while SYSTEM stays on db_shard 0. Stale copies
      # planted on the wrong db_shard prove the reads come from the right one.
      before(:each) do
        setup_system()
        @inst_model, @system_model = setup_target_db_shards({ 'INST' => 1, 'SYSTEM' => 0 })
        @db_shard0 = Store.instance(db_shard: 0)
        @db_shard1 = Store.instance(db_shard: 1)
      end

      it "update_store writes target data to the target's db_shard" do
        inst_keys = %w(DEFAULT__openc3tlm__INST DEFAULT__openc3cmd__INST DEFAULT__openc3tlm__INST__hidden
          DEFAULT__openc3cmd__INST__hidden DEFAULT__openc3tlm__INST__allitems DEFAULT__INST__item_to_packet_map
          DEFAULT__tlm__INST)
        inst_keys.each do |key|
          expect(@db_shard1.exists?(key)).to be(true), "expected #{key} on db_shard 1"
          expect(@db_shard0.exists?(key)).to be(false), "expected no #{key} on db_shard 0"
        end
        expect(@db_shard1.hkeys("DEFAULT__openc3tlm__INST")).to include("HEALTH_STATUS", "HIDDEN")
        expect(JSON.parse(@db_shard1.get("DEFAULT__openc3tlm__INST__hidden"))).to eql ["HIDDEN"]

        system_keys = %w(DEFAULT__openc3tlm__SYSTEM DEFAULT__openc3cmd__SYSTEM DEFAULT__SYSTEM__item_to_packet_map DEFAULT__tlm__SYSTEM)
        system_keys.each do |key|
          expect(@db_shard0.exists?(key)).to be(true), "expected #{key} on db_shard 0"
          expect(@db_shard1.exists?(key)).to be(false), "expected no #{key} on db_shard 1"
        end
      end

      it "deploys target microservices on the target's db_shard" do
        @inst_model.deploy(File.join(SPEC_DIR, "install", "config"), {})
        expect(@db_shard1.hkeys("DEFAULT__openc3tlm__INST")).to include("HEALTH_STATUS")
        %w(COMMANDLOG PACKETLOG DECOM).each do |type|
          expect(MicroserviceModel.get(name: "DEFAULT__#{type}__INST", scope: "DEFAULT")['db_shard']).to eql 1
        end
      end

      it "reads packets from the target's db_shard" do
        stale = JSON.generate({ 'target_name' => 'INST', 'packet_name' => 'HEALTH_STATUS', 'description' => 'STALE', 'items' => [] })
        @db_shard0.hset("DEFAULT__openc3tlm__INST", "HEALTH_STATUS", stale)
        @db_shard0.hset("DEFAULT__openc3tlm__INST", "STALE", stale)
        @db_shard0.hset("DEFAULT__openc3cmd__INST", "STALE", stale)
        TargetModel.clear_packet_cache

        expect(TargetModel.packet("INST", "HEALTH_STATUS", scope: "DEFAULT")['description']).to eql "Health and status from the instrument"
        expect(TargetModel.packet_item("INST", "HEALTH_STATUS", "TEMP1", scope: "DEFAULT")['name']).to eql "TEMP1"
        expect(TargetModel.packet_names("INST", scope: "DEFAULT")).to eql %w(ADCS HEALTH_STATUS HIDDEN IMAGE MECH PARAMS)
        expect(TargetModel.packets("INST", scope: "DEFAULT").map { |packet| packet['packet_name'] }).to eql %w(ADCS HEALTH_STATUS HIDDEN IMAGE MECH PARAMS)
        expect(TargetModel.packet_names("INST", type: :CMD, scope: "DEFAULT")).to include("ABORT")
        expect(TargetModel.packet_names("INST", type: :CMD, scope: "DEFAULT")).to_not include("STALE")
        # SYSTEM is still read from db_shard 0
        expect(TargetModel.packet_names("SYSTEM", scope: "DEFAULT")).to eql %w(LIMITS_CHANGE LIMITS_GROUP META)
      end

      it "set_packet writes to the target's db_shard" do
        packet = TargetModel.packet("INST", "HEALTH_STATUS", scope: "DEFAULT")
        TargetModel.set_packet("INST", "NEW_PKT", packet, scope: "DEFAULT")
        expect(@db_shard1.hexists("DEFAULT__openc3tlm__INST", "NEW_PKT")).to be true
        expect(@db_shard0.exists?("DEFAULT__openc3tlm__INST")).to be false
      end

      it "reads and rebuilds the hidden packet names on the target's db_shard" do
        @db_shard0.set("DEFAULT__openc3tlm__INST__hidden", JSON.generate(["STALE"]))
        expect(TargetModel.hidden_packet_names("INST", scope: "DEFAULT")).to eql ["HIDDEN"]

        # Without a stored list it is built from the packets and stored on the target's db_shard
        @db_shard1.del("DEFAULT__openc3tlm__INST__hidden")
        expect(TargetModel.hidden_packet_names("INST", scope: "DEFAULT")).to eql ["HIDDEN"]
        expect(JSON.parse(@db_shard1.get("DEFAULT__openc3tlm__INST__hidden"))).to eql ["HIDDEN"]
        expect(JSON.parse(@db_shard0.get("DEFAULT__openc3tlm__INST__hidden"))).to eql ["STALE"]
      end

      it "reads and rebuilds the all items list on the target's db_shard" do
        @db_shard0.zadd("DEFAULT__openc3tlm__INST__allitems", 0, "STALE_ITEM")
        items = TargetModel.all_item_names("INST", scope: "DEFAULT")
        expect(items).to include("TEMP1")
        expect(items).to_not include("STALE_ITEM")

        # Without a stored list it is rebuilt from the packets on the target's db_shard
        @db_shard1.del("DEFAULT__openc3tlm__INST__allitems")
        items = TargetModel.all_item_names("INST", scope: "DEFAULT")
        expect(items).to include("TEMP1")
        expect(items).to_not include("STALE_ITEM")
        expect(@db_shard1.zrange("DEFAULT__openc3tlm__INST__allitems", 0, -1)).to include("TEMP1")
      end

      it "reads and rebuilds the item to packet map on the target's db_shard" do
        @db_shard0.set("DEFAULT__INST__item_to_packet_map", JSON.generate({ 'STALE_ITEM' => ['STALE'] }))
        TargetModel.class_variable_set(:@@item_map_cache, {})
        item_map = TargetModel.get_item_to_packet_map("INST", scope: "DEFAULT")
        expect(item_map['TEMP1']).to eql ["HEALTH_STATUS"]
        expect(item_map).to_not have_key("STALE_ITEM")

        # Without a stored map it is built and stored on the target's db_shard
        @db_shard1.del("DEFAULT__INST__item_to_packet_map")
        TargetModel.class_variable_set(:@@item_map_cache, {})
        item_map = TargetModel.get_item_to_packet_map("INST", scope: "DEFAULT")
        expect(item_map['TEMP1']).to eql ["HEALTH_STATUS"]
        expect(JSON.parse(@db_shard1.get("DEFAULT__INST__item_to_packet_map"))['TEMP1']).to eql ["HEALTH_STATUS"]
      end

      it "counts telemetry on each target's db_shard" do
        @db_shard0.hset("DEFAULT__TELEMETRYCNTS__{INST}", "HEALTH_STATUS", 100)
        @db_shard1.hset("DEFAULT__TELEMETRYCNTS__{SYSTEM}", "META", 100)
        expect(TargetModel.increment_telemetry_count("INST", "HEALTH_STATUS", 5, scope: "DEFAULT")).to eql 5
        expect(TargetModel.increment_telemetry_count("SYSTEM", "META", 3, scope: "DEFAULT")).to eql 3
        expect(@db_shard1.hget("DEFAULT__TELEMETRYCNTS__{INST}", "HEALTH_STATUS")).to eql "5"
        expect(TargetModel.get_telemetry_count("INST", "HEALTH_STATUS", scope: "DEFAULT")).to eql 5
        expect(TargetModel.get_all_telemetry_counts("INST", scope: "DEFAULT").transform_values(&:to_i)).to eql({ "HEALTH_STATUS" => 5 })
        expect(TargetModel.get_telemetry_counts([["INST", "HEALTH_STATUS"], ["SYSTEM", "META"]], scope: "DEFAULT")).to eql [5, 3]
      end

      it "counts commands on each target's db_shard" do
        @db_shard0.hset("DEFAULT__COMMANDCNTS__{INST}", "ABORT", 100)
        @db_shard1.hset("DEFAULT__COMMANDCNTS__{SYSTEM}", "STARTLOGGING", 100)
        expect(TargetModel.increment_command_count("INST", "ABORT", 5, scope: "DEFAULT")).to eql 5
        expect(TargetModel.increment_command_count("SYSTEM", "STARTLOGGING", 3, scope: "DEFAULT")).to eql 3
        expect(@db_shard1.hget("DEFAULT__COMMANDCNTS__{INST}", "ABORT")).to eql "5"
        expect(TargetModel.get_command_count("INST", "ABORT", scope: "DEFAULT")).to eql 5
        expect(TargetModel.get_all_command_counts("INST", scope: "DEFAULT").transform_values(&:to_i)).to eql({ "ABORT" => 5 })
        expect(TargetModel.get_command_counts([["INST", "ABORT"], ["SYSTEM", "STARTLOGGING"]], scope: "DEFAULT")).to eql [5, 3]
      end

      it "dynamic_update writes packets and microservice topics to the target's db_shard" do
        %w(PACKETLOG DECOM TSDB).each do |type|
          MicroserviceModel.new(folder_name: "INST", name: "DEFAULT__#{type}__INST", scope: "DEFAULT", db_shard: 1).create
        end
        s3 = instance_double("Aws::S3::Client")
        allow(Aws::S3::Client).to receive(:new).and_return(s3)
        allow(s3).to receive(:put_object)
        allow(s3).to receive(:head_bucket)
        allow(s3).to receive(:delete_bucket)

        @inst_model.dynamic_update([Packet.new("INST", "NEW_TLM")], :TELEMETRY)
        expect(@db_shard1.hexists("DEFAULT__openc3tlm__INST", "NEW_TLM")).to be true
        expect(@db_shard0.exists?("DEFAULT__openc3tlm__INST")).to be false
        ephemeral1 = EphemeralStore.instance(db_shard: 1)
        %w(PACKETLOG DECOM TSDB).each do |type|
          _, msg_hash = ephemeral1.get_newest_message("MICROSERVICE__DEFAULT__#{type}__INST")
          expect(msg_hash['command']).to eql 'ADD_TOPICS'
        end
      end

      it "destroy removes target data from the target's db_shard" do
        Topic.write_topic("DEFAULT__TELEMETRY__{INST}__HEALTH_STATUS", { 'data' => 1 }, db_shard: 1)
        Topic.write_topic("DEFAULT__COMMAND__{INST}__ABORT", { 'data' => 1 }, db_shard: 1)
        @db_shard1.hset("DEFAULT__TELEMETRYCNTS__{INST}", "HEALTH_STATUS", 1)
        @db_shard1.hset("DEFAULT__COMMANDCNTS__{INST}", "ABORT", 1)
        @inst_model.destroy
        %w(DEFAULT__openc3tlm__INST DEFAULT__openc3cmd__INST DEFAULT__openc3tlm__INST__hidden
          DEFAULT__openc3cmd__INST__hidden DEFAULT__TELEMETRYCNTS__{INST} DEFAULT__COMMANDCNTS__{INST}
          DEFAULT__INST__item_to_packet_map DEFAULT__TELEMETRY__{INST}__HEALTH_STATUS DEFAULT__COMMAND__{INST}__ABORT).each do |key|
          expect(@db_shard1.exists?(key)).to be(false), "expected #{key} removed from db_shard 1"
        end
        expect(@db_shard1.hexists("DEFAULT__tlm__INST", "HEALTH_STATUS")).to be false
        # SYSTEM on db_shard 0 is untouched
        expect(@db_shard0.exists?("DEFAULT__openc3tlm__SYSTEM")).to be true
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
        model = TargetModel.new(folder_name: "TEST", name: "TEST", scope: "DEFAULT")
        parse(model, "SHARED_RESOURCE chamber")
        expect(model.shared_resource).to eql "CHAMBER"
        expect(model.as_json['shared_resource']).to eql "CHAMBER"
        expect { parse(model, "SHARED_RESOURCE bad name") }.to raise_error(ConfigParser::Error)
      end

      it "joins the shared resource when created" do
        model = TargetModel.new(folder_name: "TEST", name: "TEST", shared_resource: "CHAMBER", scope: "DEFAULT")
        model.create
        record = SharedResourceModel.get("CHAMBER")
        expect(record['members']['DEFAULT']).to eql [{ 'type' => 'TARGET', 'name' => 'TEST' }]
        expect(SharedResourceModel).not_to receive(:add_member)
        model.update
      end

      it "leaves the shared resource if the create fails" do
        TargetModel.new(folder_name: "TEST", name: "TEST", scope: "DEFAULT").create
        model = TargetModel.new(folder_name: "TEST", name: "TEST", shared_resource: "CHAMBER", scope: "DEFAULT")
        expect { model.create }.to raise_error(/already exists/)
        expect(SharedResourceModel.get("CHAMBER")).to be_nil
      end
    end
  end
end
