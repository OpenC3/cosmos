# encoding: ascii-8bit

# Copyright 2026 OpenC3, Inc.
# All Rights Reserved
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
# See LICENSE.md for more details.
#
# This file may also be used under the terms of a commercial license
# if purchased from OpenC3, Inc.

require "spec_helper"
require "openc3/utilities/questdb_client"
require "openc3/models/target_model"

module OpenC3
  describe QuestDBClient, no_ext: true do
    before(:each) do
      allow(ENV).to receive(:[]).and_call_original
      allow(ENV).to receive(:[]).with('OPENC3_TSDB_HOSTNAME').and_return('tsdb-SHARDNUM')
      DbShardResolver.clear_cache
    end

    after(:each) do
      DbShardResolver.clear_cache
    end

    describe "hostname_for_db_shard" do
      it "replaces SHARDNUM with the db_shard" do
        expect(QuestDBClient.hostname_for_db_shard(0)).to eql 'tsdb-0'
        expect(QuestDBClient.hostname_for_db_shard(2)).to eql 'tsdb-2'
      end

      it "uses the same host for every db_shard without SHARDNUM" do
        allow(ENV).to receive(:[]).with('OPENC3_TSDB_HOSTNAME').and_return('tsdb')
        expect(QuestDBClient.hostname_for_db_shard(0)).to eql 'tsdb'
        expect(QuestDBClient.hostname_for_db_shard(2)).to eql 'tsdb'
      end
    end

    describe "db_shard_for_target" do
      it "returns 0 for no target without a lookup" do
        expect(Store).not_to receive(:hget)
        expect(QuestDBClient.db_shard_for_target(nil)).to eql 0
      end

      it "returns the db_shard of the target in the given scope" do
        allow(Store).to receive(:hget) do |key, name|
          JSON.generate({ 'name' => name, 'db_shard' => key == 'OTHER__openc3_targets' ? '3' : 1 })
        end
        expect(QuestDBClient.db_shard_for_target('INST')).to eql 1
        expect(QuestDBClient.db_shard_for_target('INST', scope: 'OTHER')).to eql 3
      end

      it "returns 0 for a target which doesn't exist or can't be looked up" do
        allow(Store).to receive(:hget).with('DEFAULT__openc3_targets', 'MISSING').and_return(nil)
        allow(Store).to receive(:hget).with('DEFAULT__openc3_targets', 'BROKEN').and_raise("down")
        expect(QuestDBClient.db_shard_for_target('MISSING')).to eql 0
        expect(QuestDBClient.db_shard_for_target('BROKEN')).to eql 0
      end

      it "shares the Store cache which keeps the db_shard for a minute" do
        allow(Store).to receive(:hget).and_return(JSON.generate({ 'db_shard' => 1 }), JSON.generate({ 'db_shard' => 2 }))
        allow(Process).to receive(:clock_gettime).and_call_original
        allow(Process).to receive(:clock_gettime).with(Process::CLOCK_MONOTONIC).and_return(1000.0)
        expect(QuestDBClient.db_shard_for_target('INST')).to eql 1
        allow(Process).to receive(:clock_gettime).with(Process::CLOCK_MONOTONIC).and_return(1059.0)
        expect(QuestDBClient.db_shard_for_target('INST')).to eql 1
        expect(Store.db_shard_for_target('INST')).to eql 1
        expect(Store).to have_received(:hget).once
        allow(Process).to receive(:clock_gettime).with(Process::CLOCK_MONOTONIC).and_return(1061.0)
        expect(QuestDBClient.db_shard_for_target('INST')).to eql 2
        expect(Store).to have_received(:hget).twice
      end
    end
  end
end
