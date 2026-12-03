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
require 'openc3/topics/topic'
require 'openc3/topics/router_topic'
require 'openc3/packets/packet'

module OpenC3
  # Every db_shard has its own MockRedis so these verify where data goes
  describe Topic, "db_shard routing" do
    TLM0 = 'DEFAULT__DECOM__{SYSTEM}__PKT'.freeze
    TLM1 = 'DEFAULT__DECOM__{INST}__PKT'.freeze
    TLM2 = 'DEFAULT__DECOM__{INST2}__PKT'.freeze

    before(:each) do
      mock_redis_db_shards()
      set_target_db_shard('INST', 1)
      set_target_db_shard('INST2', 2)
      clear_topic_offsets()
    end

    after(:each) do
      clear_topic_offsets()
    end

    # Store#read_topics keeps each thread's last read offsets in Thread.current
    # so they have to be cleared there between examples
    def clear_topic_offsets
      Thread.current[:topic_offsets] = nil # NOSONAR
    end

    def shard(db_shard)
      EphemeralStore.instance(db_shard: db_shard)
    end

    describe "write_topic" do
      it "writes to the db_shard the topic routes to" do
        Topic.write_topic(TLM1, { 'a' => 1 })
        Topic.write_topic(TLM0, { 'a' => 1 })
        expect(shard(1).xlen(TLM1)).to eql 1
        expect(shard(0).exists?(TLM1)).to be false
        expect(shard(0).xlen(TLM0)).to eql 1
      end

      it "writes to an explicit db_shard" do
        Topic.write_topic(TLM1, { 'a' => 1 }, db_shard: 2)
        expect(shard(2).xlen(TLM1)).to eql 1
        expect(shard(1).exists?(TLM1)).to be false
      end

      it "writes queued through the db_shard's EphemeralStoreQueued" do
        queued = double('queued')
        allow(EphemeralStoreQueued).to receive(:instance).and_call_original
        expect(EphemeralStoreQueued).to receive(:instance).with(db_shard: 1).and_return(queued)
        expect(queued).to receive(:write_topic).with(TLM1, { 'a' => 1 }, '5-0', nil, 'true', minid: '1-0')
        Topic.write_topic(TLM1, { 'a' => 1 }, '5-0', minid: '1-0', queued: true)
      end
    end

    describe "single topic methods" do
      it "route to the topic's db_shard" do
        id = shard(1).write_topic(TLM1, { 'received_count' => 7 })
        expect(Topic.get_newest_message(TLM1)[0]).to eql id
        expect(Topic.get_oldest_message(TLM1)[0]).to eql id
        expect(Topic.get_last_offset(TLM1)).to eql id
        expect(Topic.get_cnt(TLM1)).to eql 7
        # Routed through method_missing
        expect(Topic.xrevrange(TLM1, '+', '-', count: 1)[0][0]).to eql id
        # MockRedis has no XTRIM MINID
        expect(shard(1)).to receive(:trim_topic).with(TLM1, '9-0', false, limit: 0)
        Topic.trim_topic(TLM1, '9-0', false)
        Topic.del(TLM1)
        expect(shard(1).exists?(TLM1)).to be false
      end

      it "uses db_shard 0 for method_missing calls which aren't for a routed topic" do
        shard(0).write_topic('OPENC3__SYSTEM__EVENTS', { 'a' => 1 })
        expect(Topic.xlen('OPENC3__SYSTEM__EVENTS')).to eql 1
      end

      it "clears each topic on its own db_shard" do
        shard(1).write_topic(TLM1, { 'a' => 1 })
        shard(3).write_topic('OPENC3__SYSTEM__EVENTS', { 'a' => 1 })
        shard(0).write_topic('OPENC3__SYSTEM__EVENTS', { 'a' => 1 })
        Topic.clear_topics([TLM1, 'OPENC3__SYSTEM__EVENTS'], non_target_db_shard: 3)
        expect(shard(1).xlen(TLM1)).to eql 0
        expect(shard(3).xlen('OPENC3__SYSTEM__EVENTS')).to eql 0
        expect(shard(0).xlen('OPENC3__SYSTEM__EVENTS')).to eql 1
      end
    end

    describe "update_topic_offsets" do
      it "returns the offsets of topics on several db_shards in order" do
        id1 = shard(1).write_topic(TLM1, { 'a' => 1 })
        id2 = shard(2).write_topic(TLM2, { 'a' => 1 })
        expect(Topic.update_topic_offsets([TLM2, TLM0, TLM1])).to eql [id2, '0-0', id1]
      end
    end

    describe "read_topics" do
      it "reads topics on one db_shard with one read" do
        expect(shard(2)).not_to receive(:read_topics)
        expect(shard(0)).not_to receive(:read_topics)
        expect(shard(1)).to receive(:read_topics).with([TLM1], nil, 1000, nil).and_call_original
        Topic.read_topics([TLM1])
      end

      it "reads every topic from an explicit db_shard" do
        expect(shard(1)).not_to receive(:read_topics)
        expect(shard(2)).to receive(:read_topics).with([TLM1, TLM0], nil, 300, 5).and_return({})
        Topic.read_topics([TLM1, TLM0], nil, 300, 5, db_shard: 2)
      end

      it "reads each db_shard splitting the timeout and merges the results" do
        offsets = Topic.update_topic_offsets([TLM0, TLM1, TLM2])
        id0 = shard(0).write_topic(TLM0, { 'a' => 0 })
        id1 = shard(1).write_topic(TLM1, { 'a' => 1 })
        id2 = shard(2).write_topic(TLM2, { 'a' => 2 })
        [0, 1, 2].each { |db_shard| expect(shard(db_shard)).to receive(:read_topics).with(anything, anything, 333, nil).and_call_original }
        messages = []
        result = Topic.read_topics([TLM0, TLM1, TLM2], offsets) { |topic, msg_id, msg_hash, _| messages << [topic, msg_id, msg_hash['a']] }
        expect(messages).to eql [[TLM0, id0, '0'], [TLM1, id1, '1'], [TLM2, id2, '2']]
        expect(result.keys).to eql [TLM0, TLM1, TLM2]
      end

      it "reads non-target topics from non_target_db_shard" do
        id = shard(3).write_topic('OPENC3__SYSTEM__EVENTS', { 'a' => 1 })
        messages = []
        Topic.read_topics(['OPENC3__SYSTEM__EVENTS'], ['0-0'], nil, non_target_db_shard: 3) { |topic, msg_id, _, _| messages << [topic, msg_id] }
        expect(messages).to eql [['OPENC3__SYSTEM__EVENTS', id]]
      end

      # Regression: each db_shard's starting offsets were taken only when it was
      # first read so a message written while blocked on another db_shard was skipped
      it "takes every db_shard's offsets before waiting on any of them" do
        original = shard(0).method(:read_topics)
        message_id = nil
        allow(shard(0)).to receive(:read_topics) do |*args, &block|
          # Arrives on db_shard 1 while waiting on db_shard 0
          message_id = shard(1).write_topic(TLM1, { 'a' => 1 })
          original.call(*args, &block)
        end
        messages = []
        Topic.read_topics([TLM0, TLM1], nil, 200) { |topic, msg_id, _, _| messages << [topic, msg_id] }
        expect(messages).to eql [[TLM1, message_id]]
      end
    end

    describe "write_ack" do
      it "writes the ack to the db_shard of the command topic" do
        set_model_db_shard = ->(key, name, db_shard) { Store.instance(db_shard: 0).hset(key, name, JSON.generate({ 'db_shard' => db_shard })) }
        set_model_db_shard.call('DEFAULT__openc3_interfaces', 'INST_INT', 2)
        Topic.write_ack('{DEFAULT__CMD}TARGET__INST', 'SUCCESS', '1-0')
        Topic.write_ack('{DEFAULT__CMD}INTERFACE__INST_INT', 'SUCCESS', '1-0')
        # A microservice passes its own db_shard so its acks don't need a lookup
        Topic.write_ack('{DEFAULT__CMD}INTERFACE__OTHER_INT', 'SUCCESS', '1-0', non_target_db_shard: 3)
        Topic.write_ack('{DEFAULT__CMD}TARGET__INST2', 'SUCCESS', '1-0', non_target_db_shard: 3)
        expect(shard(1).xlen('{DEFAULT__ACKCMD}TARGET__INST')).to eql 1
        expect(shard(2).xlen('{DEFAULT__ACKCMD}INTERFACE__INST_INT')).to eql 1
        expect(shard(3).xlen('{DEFAULT__ACKCMD}INTERFACE__OTHER_INT')).to eql 1
        expect(shard(2).xlen('{DEFAULT__ACKCMD}TARGET__INST2')).to eql 1
      end
    end
  end

  describe RouterTopic, "multiple db_shards" do
    before(:each) do
      mock_redis_db_shards()
      set_target_db_shard('INST', 1)
      Store.instance(db_shard: 0).hset('DEFAULT__openc3_routers', 'ROUTE', JSON.generate({ 'db_shard' => 2 }))
    end

    it "receives telemetry from the target's db_shard and commands from the router's" do
      packet = Packet.new('INST', 'HEALTH_STATUS')
      telemetry = double('telemetry', packets: { 'HEALTH_STATUS' => packet })
      allow(System).to receive(:telemetry).and_return(telemetry)
      router = Struct.new(:name, :tlm_target_names).new("ROUTE", %w(INST))
      received = Queue.new
      thread = Thread.new do
        RouterTopic.receive_telemetry(router, scope: "DEFAULT", db_shard: 2) do |topic, _msg_id, msg_hash, _redis|
          received << [topic, msg_hash['a'] || msg_hash['connect']]
          'SUCCESS'
        end
      end
      begin
        sleep 0.1 # Allow the thread to start reading
        EphemeralStore.instance(db_shard: 1).write_topic('DEFAULT__TELEMETRY__{INST}__HEALTH_STATUS', { 'a' => 'tlm' })
        RouterTopic.connect_router('ROUTE', scope: 'DEFAULT')
        2.times { received.pop(timeout: 3) && nil }
        # The ack is written after the block returns so wait for it before killing the reader
        deadline = Time.now + 3
        sleep 0.01 while !EphemeralStore.instance(db_shard: 2).exists?('{DEFAULT__ACKCMD}ROUTER__ROUTE') and Time.now < deadline
      ensure
        thread.kill
        thread.join
      end
      expect(EphemeralStore.instance(db_shard: 2).xlen('{DEFAULT__CMD}ROUTER__ROUTE')).to eql 1
      expect(EphemeralStore.instance(db_shard: 0).exists?('{DEFAULT__CMD}ROUTER__ROUTE')).to be false
      # Only router commands are acked, on the router's db_shard
      expect(EphemeralStore.instance(db_shard: 2).xlen('{DEFAULT__ACKCMD}ROUTER__ROUTE')).to eql 1
      expect(EphemeralStore.instance(db_shard: 1).exists?('{DEFAULT__ACKTELEMETRY}')).to be false
    end
  end
end
