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
require 'openc3/utilities/db_shard_resolver'
require 'openc3/models/target_model'
require 'openc3/models/interface_model'
require 'openc3/models/microservice_model'

module OpenC3
  describe DbShardResolver do
    before(:each) do
      mock_redis_db_shards()
    end

    def set_model_db_shard(key, name, db_shard)
      Store.instance(db_shard: 0).hset(key, name, JSON.generate({ 'name' => name, 'db_shard' => db_shard }))
    end

    def monotonic(seconds)
      allow(Process).to receive(:clock_gettime).and_call_original
      allow(Process).to receive(:clock_gettime).with(Process::CLOCK_MONOTONIC).and_return(seconds)
    end

    describe "route" do
      it "routes target streams by their {TARGET} hash tag" do
        expect(DbShardResolver.route('DEFAULT__TELEMETRY__{INST}__HEALTH_STATUS')).to eql [:target, 'DEFAULT', 'INST']
        expect(DbShardResolver.route('DEFAULT__DECOM__{MY_TARGET}__PKT')).to eql [:target, 'DEFAULT', 'MY_TARGET']
        expect(DbShardResolver.route('OTHER__DECOMCMD__{INST}__ABORT')).to eql [:target, 'OTHER', 'INST']
        # The hash tag can end the topic
        expect(DbShardResolver.route('DEFAULT__DECOMINTERFACE__{INST}')).to eql [:target, 'DEFAULT', 'INST']
      end

      it "routes command and ack topics to their target, interface or router" do
        expect(DbShardResolver.route('{DEFAULT__CMD}TARGET__INST')).to eql [:target, 'DEFAULT', 'INST']
        expect(DbShardResolver.route('{DEFAULT__ACKCMD}TARGET__INST')).to eql [:target, 'DEFAULT', 'INST']
        expect(DbShardResolver.route('{DEFAULT__CMD}INTERFACE__INST_INT')).to eql [:interface, 'DEFAULT', 'INST_INT']
        expect(DbShardResolver.route('{OTHER__ACKCMD}INTERFACE__INST_INT')).to eql [:interface, 'OTHER', 'INST_INT']
        expect(DbShardResolver.route('{DEFAULT__CMD}ROUTER__ROUTE')).to eql [:router, 'DEFAULT', 'ROUTE']
        expect(DbShardResolver.route('{DEFAULT__ACKCMD}ROUTER__ROUTE')).to eql [:router, 'DEFAULT', 'ROUTE']
      end

      it "routes microservice topics to the microservice" do
        expect(DbShardResolver.route('MICROSERVICE__DEFAULT__DECOM__INST')).to eql [:microservice, nil, 'DEFAULT__DECOM__INST']
      end

      it "doesn't route other topics" do
        expect(DbShardResolver.route('OPENC3__SYSTEM__EVENTS')).to be_nil
        expect(DbShardResolver.route('DEFAULT__openc3_limits_events')).to be_nil
        expect(DbShardResolver.route('DEFAULT__openc3_autonomic')).to be_nil
        expect(DbShardResolver.route('{DEFAULT__CMD}SOMETHING__X')).to be_nil
        expect(DbShardResolver.route('MICROSERVICE__')).to be_nil
        expect(DbShardResolver.route('{INST}')).to be_nil
        expect(DbShardResolver.route(nil)).to be_nil
        expect(DbShardResolver.route(:symbol)).to be_nil
      end

      it "doesn't route malformed target topics" do
        expect(DbShardResolver.route('DEFAULT__DECOM__{}__PKT')).to be_nil
        expect(DbShardResolver.route('DEFAULT__DECOM__{INST}PKT')).to be_nil
        expect(DbShardResolver.route('DEFAULT__DECOM__{INST')).to be_nil
        expect(DbShardResolver.route('DEFAULT__DECOM__{IN{ST}__PKT')).to be_nil
        expect(DbShardResolver.route('DEFAULT__X}__{INST}__PKT')).to be_nil
        expect(DbShardResolver.route('DEF{AULT__DECOM__{INST}__PKT')).to be_nil
        expect(DbShardResolver.route('__DECOM__{INST}__PKT')).to be_nil
        expect(DbShardResolver.route('DEFAULT{INST}')).to be_nil
      end

      it "parses long topic names in linear time" do
        # The old regex had two lazy runs of the same characters. Ruby 3.2+
        # caches regex backtracking so it stayed linear here, but Python's re
        # took minutes on this. The parsing matches Python so test it here too.
        topic = 'A__' * 100_000
        start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        expect(DbShardResolver.send(:_parse_route, topic)).to be_nil
        expect(DbShardResolver.send(:_parse_route, "#{topic}{INST}")).to eql [:target, 'A', 'INST']
        expect(Process.clock_gettime(Process::CLOCK_MONOTONIC) - start).to be < 1
      end

      it "only parses each topic once" do
        allow(DbShardResolver).to receive(:_parse_route).and_call_original
        topic = 'DEFAULT__TELEMETRY__{INST}__HEALTH_STATUS'
        2.times { expect(DbShardResolver.route(topic)).to eql [:target, 'DEFAULT', 'INST'] }
        2.times { expect(DbShardResolver.route('OPENC3__SYSTEM__EVENTS')).to be_nil }
        expect(DbShardResolver).to have_received(:_parse_route).twice
      end

      it "empties the parsed topic cache when it's full" do
        stub_const("OpenC3::DbShardResolver::ROUTE_CACHE_MAX_SIZE", 3)
        4.times { |i| DbShardResolver.route("DEFAULT__DECOM__{T#{i}}__PKT") }
        expect(DbShardResolver.instance_variable_get(:@route_cache).length).to eql 1
      end
    end

    describe "for_target" do
      it "returns 0 for nil and unknown targets" do
        expect(DbShardResolver.for_target(nil)).to eql 0
        expect(DbShardResolver.for_target('NOPE')).to eql 0
      end

      it "reads the target's db_shard in its scope from db_shard 0" do
        set_target_db_shard('INST', 1)
        set_target_db_shard('INST', 3, scope: 'OTHER')
        # A target hash on another db_shard is ignored
        Store.instance(db_shard: 1).hset('DEFAULT__openc3_targets', 'INST', JSON.generate({ 'db_shard' => 5 }))
        expect(DbShardResolver.for_target('INST', scope: 'DEFAULT')).to eql 1
        expect(DbShardResolver.for_target('INST', scope: 'OTHER')).to eql 3
      end

      it "caches lookups, including misses, for CACHE_TIMEOUT" do
        monotonic(1000.0)
        expect(DbShardResolver.for_target('INST')).to eql 0
        set_target_db_shard('INST', 2)
        DbShardResolver.clear_cache
        expect(DbShardResolver.for_target('INST')).to eql 2
        set_model_db_shard('DEFAULT__openc3_targets', 'INST', 1)
        monotonic(1000.0 + DbShardResolver::CACHE_TIMEOUT - 1)
        expect(DbShardResolver.for_target('INST')).to eql 2
        monotonic(1000.0 + DbShardResolver::CACHE_TIMEOUT + 1)
        expect(DbShardResolver.for_target('INST')).to eql 1
      end

      it "doesn't cache a failed lookup but keeps using the last db_shard it found" do
        monotonic(1000.0)
        set_target_db_shard('INST', 2)
        expect(DbShardResolver.for_target('INST')).to eql 2
        monotonic(1000.0 + DbShardResolver::CACHE_TIMEOUT + 1)
        allow(DbShardResolver).to receive(:lookup).and_raise(RuntimeError, 'Redis down')
        expect(DbShardResolver.for_target('INST')).to eql 2
        expect(DbShardResolver.for_target('INST2')).to eql 0
        # The next call looks it up again
        allow(DbShardResolver).to receive(:lookup).and_call_original
        set_target_db_shard('INST2', 1)
        expect(DbShardResolver.for_target('INST2')).to eql 1
      end

      it "drops one target with clear_target" do
        set_target_db_shard('INST', 1)
        set_target_db_shard('INST2', 1)
        expect(DbShardResolver.for_target('INST')).to eql 1
        expect(DbShardResolver.for_target('INST2')).to eql 1
        set_model_db_shard('DEFAULT__openc3_targets', 'INST', 2)
        set_model_db_shard('DEFAULT__openc3_targets', 'INST2', 2)
        DbShardResolver.clear_target('INST')
        expect(DbShardResolver.for_target('INST')).to eql 2
        expect(DbShardResolver.for_target('INST2')).to eql 1
      end
    end

    describe "for_interface, for_router and for_microservice" do
      it "read the model's db_shard and return 0 if it's unknown" do
        set_model_db_shard('DEFAULT__openc3_interfaces', 'INST_INT', 1)
        set_model_db_shard('DEFAULT__openc3_routers', 'ROUTE', 2)
        set_model_db_shard('openc3_microservices', 'DEFAULT__DECOM__INST', 3)
        expect(DbShardResolver.for_interface('INST_INT', scope: 'DEFAULT')).to eql 1
        expect(DbShardResolver.for_router('ROUTE', scope: 'DEFAULT')).to eql 2
        expect(DbShardResolver.for_microservice('DEFAULT__DECOM__INST')).to eql 3
        expect(DbShardResolver.for_interface('INST_INT', scope: 'OTHER')).to eql 0
        expect(DbShardResolver.for_router('NOPE', scope: 'DEFAULT')).to eql 0
        expect(DbShardResolver.for_microservice('NOPE')).to eql 0
      end

      it "read the model every time so a moved model is seen straight away" do
        expect(DbShardResolver.for_interface('INST_INT', scope: 'DEFAULT')).to eql 0
        set_model_db_shard('DEFAULT__openc3_interfaces', 'INST_INT', 1)
        expect(DbShardResolver.for_interface('INST_INT', scope: 'DEFAULT')).to eql 1
        set_model_db_shard('DEFAULT__openc3_interfaces', 'INST_INT', 2)
        expect(DbShardResolver.for_interface('INST_INT', scope: 'DEFAULT')).to eql 2
      end
    end

    describe "lookup" do
      it "reads without caching and returns nil for unknown models" do
        set_model_db_shard('DEFAULT__openc3_routers', 'ROUTE', 2)
        expect(DbShardResolver.lookup(:router, 'ROUTE', scope: 'DEFAULT')).to eql 2
        set_model_db_shard('DEFAULT__openc3_routers', 'ROUTE', 3)
        expect(DbShardResolver.lookup(:router, 'ROUTE', scope: 'DEFAULT')).to eql 3
        expect(DbShardResolver.lookup(:router, 'NOPE', scope: 'DEFAULT')).to be_nil
      end

      it "treats a model without a db_shard as db_shard 0" do
        Store.instance(db_shard: 0).hset('DEFAULT__openc3_interfaces', 'OLD', JSON.generate({ 'name' => 'OLD' }))
        expect(DbShardResolver.lookup(:interface, 'OLD', scope: 'DEFAULT')).to eql 0
      end
    end

    describe "model_key" do
      it "matches the hashes the models are stored in" do
        expect(DbShardResolver.model_key(:target, 'DEFAULT')).to eql "DEFAULT__#{TargetModel::PRIMARY_KEY}"
        expect(DbShardResolver.model_key(:interface, 'DEFAULT')).to eql "DEFAULT__#{InterfaceModel::INTERFACES_PRIMARY_KEY}"
        expect(DbShardResolver.model_key(:router, 'DEFAULT')).to eql "DEFAULT__#{InterfaceModel::ROUTERS_PRIMARY_KEY}"
        # Microservice names start with their scope so the hash isn't scoped
        expect(DbShardResolver.model_key(:microservice, 'DEFAULT')).to eql MicroserviceModel::PRIMARY_KEY
      end

      it "raises for an unknown kind" do
        expect { DbShardResolver.model_key(:widget, 'DEFAULT') }.to raise_error(RuntimeError, "Unknown kind: widget")
      end
    end

    describe "for_topic" do
      before(:each) do
        set_target_db_shard('INST', 1)
        set_model_db_shard('DEFAULT__openc3_interfaces', 'INST_INT', 2)
        set_model_db_shard('DEFAULT__openc3_routers', 'ROUTE', 3)
        set_model_db_shard('openc3_microservices', 'DEFAULT__DECOM__INST', 1)
      end

      it "returns the db_shard of what the topic belongs to" do
        expect(DbShardResolver.for_topic('DEFAULT__DECOM__{INST}__HEALTH_STATUS')).to eql 1
        expect(DbShardResolver.for_topic('{DEFAULT__CMD}TARGET__INST')).to eql 1
        expect(DbShardResolver.for_topic('{DEFAULT__ACKCMD}INTERFACE__INST_INT')).to eql 2
        expect(DbShardResolver.for_topic('{DEFAULT__CMD}ROUTER__ROUTE')).to eql 3
        expect(DbShardResolver.for_topic('MICROSERVICE__DEFAULT__DECOM__INST')).to eql 1
      end

      it "returns db_shard 0 for topics which aren't routed or whose model is unknown" do
        expect(DbShardResolver.for_topic('OPENC3__SYSTEM__EVENTS')).to eql 0
        expect(DbShardResolver.for_topic('DEFAULT__openc3_limits_events')).to eql 0
        expect(DbShardResolver.for_topic('{DEFAULT__CMD}INTERFACE__NOPE')).to eql 0
        expect(DbShardResolver.for_topic('{DEFAULT__CMD}ROUTER__NOPE')).to eql 0
        expect(DbShardResolver.for_topic('MICROSERVICE__NOPE')).to eql 0
        expect(DbShardResolver.for_topic('DEFAULT__DECOM__{NOPE}__PKT')).to eql 0
      end

      it "returns non_target_db_shard for every topic which doesn't belong to a target without a lookup" do
        DbShardResolver.for_target('INST') # Cache the target so only model lookups would remain
        expect(DbShardResolver).not_to receive(:lookup)
        expect(DbShardResolver.for_topic('{DEFAULT__CMD}INTERFACE__INST_INT', non_target_db_shard: 4)).to eql 4
        expect(DbShardResolver.for_topic('{DEFAULT__ACKCMD}ROUTER__ROUTE', non_target_db_shard: 4)).to eql 4
        expect(DbShardResolver.for_topic('OPENC3__SYSTEM__EVENTS', non_target_db_shard: 4)).to eql 4
        expect(DbShardResolver.for_topic('{DEFAULT__CMD}TARGET__INST', non_target_db_shard: 4)).to eql 1
        expect(DbShardResolver.for_topic('DEFAULT__DECOM__{INST}__HEALTH_STATUS', non_target_db_shard: 4)).to eql 1
      end
    end

    describe "group_topics" do
      it "groups topics and their offsets by db_shard keeping their order" do
        set_target_db_shard('INST', 1)
        set_target_db_shard('INST2', 2)
        topics = ['DEFAULT__DECOM__{INST}__A', 'OPENC3__SYSTEM__EVENTS', 'DEFAULT__DECOM__{INST2}__B', 'DEFAULT__DECOM__{INST}__C']
        expected = {
          1 => [['DEFAULT__DECOM__{INST}__A', 'DEFAULT__DECOM__{INST}__C'], nil],
          0 => [['OPENC3__SYSTEM__EVENTS'], nil],
          2 => [['DEFAULT__DECOM__{INST2}__B'], nil],
        }
        expect(DbShardResolver.group_topics(topics)).to eql expected
        expected = {
          1 => [['DEFAULT__DECOM__{INST}__A', 'DEFAULT__DECOM__{INST}__C'], %w(1-0 4-0)],
          5 => [['OPENC3__SYSTEM__EVENTS'], %w(2-0)],
          2 => [['DEFAULT__DECOM__{INST2}__B'], %w(3-0)],
        }
        expect(DbShardResolver.group_topics(topics, %w(1-0 2-0 3-0 4-0), non_target_db_shard: 5)).to eql expected
        expect(DbShardResolver.group_topics([])).to eql({})
      end
    end

    describe "split_timeout_ms" do
      it "splits the timeout between db_shards with a minimum" do
        expect(DbShardResolver.split_timeout_ms(1000, 1)).to eql 1000
        expect(DbShardResolver.split_timeout_ms(1000, 2)).to eql 500
        expect(DbShardResolver.split_timeout_ms(1000, 20)).to eql DbShardResolver::MIN_SPLIT_TIMEOUT_MS
        expect(DbShardResolver.split_timeout_ms(500, 3)).to eql 166
      end

      it "passes through non blocking and block forever timeouts" do
        expect(DbShardResolver.split_timeout_ms(nil, 3)).to be_nil
        expect(DbShardResolver.split_timeout_ms(0, 3)).to eql 0
      end
    end

    describe "active_db_shards" do
      it "collects the db_shards of the models in the hashes, always including 0" do
        expect(DbShardResolver.active_db_shards(['DEFAULT__openc3_targets'])).to eql Set.new([0])
        set_target_db_shard('INST', 1)
        set_target_db_shard('INST2', 2, scope: 'OTHER')
        set_model_db_shard('DEFAULT__openc3_interfaces', 'INST_INT', 3)
        expect(DbShardResolver.active_db_shards(['DEFAULT__openc3_targets'])).to eql Set.new([0, 1])
        expect(DbShardResolver.active_db_shards(%w(DEFAULT__openc3_targets OTHER__openc3_targets DEFAULT__openc3_interfaces))).to eql Set.new([0, 1, 2, 3])
      end

      it "filters by name prefix" do
        set_model_db_shard('openc3_microservices', 'DEFAULT__DECOM__INST', 1)
        set_model_db_shard('openc3_microservices', 'OTHER__DECOM__INST', 2)
        expect(DbShardResolver.active_db_shards(['openc3_microservices'], name_prefix: 'DEFAULT__')).to eql Set.new([0, 1])
        expect(DbShardResolver.active_db_shards(['openc3_microservices'])).to eql Set.new([0, 1, 2])
      end
    end
  end
end
