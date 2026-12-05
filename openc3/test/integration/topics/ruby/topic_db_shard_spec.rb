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

# Topic routing against two real Valkey servers (db_shard 0 and 1). The unit
# test mocks can give each db_shard its own MockRedis but MockRedis doesn't
# block in XREAD, so the multi db_shard read timing is only tested here.

require_relative 'topics_harness'

RSpec.describe "Topic db_shard routing" do
  before(:all) do
    skip "Valkey servers not running (see README)" unless TopicsHarness.available?
    TopicsHarness.connect
  end

  before(:each) do
    TopicsHarness.reset
    TopicsHarness.add_target('INST', 1)
    TopicsHarness.add_target('SYSTEM', 0)
    TopicsHarness.add_interface('INST_INT', 1)
  end

  def routes_by_name
    skip "Topic doesn't route by name in this version" unless defined?(OpenC3::DbShardResolver)
  end

  it "writes telemetry to the target's db_shard" do
    OpenC3::TelemetryTopic.write_packet(TopicsHarness.packet('INST', 'HEALTH_STATUS'), scope: 'DEFAULT')
    OpenC3::TelemetryTopic.write_packet(TopicsHarness.packet('SYSTEM', 'META'), scope: 'DEFAULT')
    expect(TopicsHarness.store(1).xlen('DEFAULT__TELEMETRY__{INST}__HEALTH_STATUS')).to eql 1
    expect(TopicsHarness.store(0).exists?('DEFAULT__TELEMETRY__{INST}__HEALTH_STATUS')).to be false
    expect(TopicsHarness.store(0).xlen('DEFAULT__TELEMETRY__{SYSTEM}__META')).to eql 1
  end

  it "sends commands to targets on both db_shards and gets their acks" do
    # The interface is on db_shard 1 with a target on each db_shard
    thread, received = TopicsHarness.start_interface('INST_INT', %w(INST SYSTEM), 1)
    begin
      OpenC3::CommandTopic.send_command(TopicsHarness.command('INST', 'ABORT'), timeout: 5, scope: 'DEFAULT')
      OpenC3::CommandTopic.send_command(TopicsHarness.command('SYSTEM', 'STARTLOGGING'), timeout: 5, scope: 'DEFAULT')
      OpenC3::InterfaceTopic.connect_interface('INST_INT', scope: 'DEFAULT')
      messages = Array.new(3) { received.pop(timeout: 5) }
      expect(messages).to eql [
        ['{DEFAULT__CMD}TARGET__INST', 'ABORT'],
        ['{DEFAULT__CMD}TARGET__SYSTEM', 'STARTLOGGING'],
        ['{DEFAULT__CMD}INTERFACE__INST_INT', nil],
      ]
    ensure
      TopicsHarness.stop_thread(thread)
    end
    expect(TopicsHarness.store(1).xlen('{DEFAULT__CMD}TARGET__INST')).to eql 1
    expect(TopicsHarness.store(1).xlen('{DEFAULT__ACKCMD}TARGET__INST')).to eql 1
    expect(TopicsHarness.store(0).xlen('{DEFAULT__CMD}TARGET__SYSTEM')).to eql 1
    expect(TopicsHarness.store(0).xlen('{DEFAULT__ACKCMD}TARGET__SYSTEM')).to eql 1
    expect(TopicsHarness.store(1).xlen('{DEFAULT__CMD}INTERFACE__INST_INT')).to eql 1
    expect(TopicsHarness.store(0).exists?('{DEFAULT__CMD}INTERFACE__INST_INT')).to be false
  end

  it "reads topics from several db_shards in one call" do
    routes_by_name
    topics = ['DEFAULT__DECOM__{SYSTEM}__META', 'DEFAULT__DECOM__{INST}__HEALTH_STATUS']
    OpenC3::Topic.update_topic_offsets(topics)
    OpenC3::Topic.write_topic(topics[0], { 'a' => '0' })
    OpenC3::Topic.write_topic(topics[1], { 'a' => '1' })
    expect(TopicsHarness.store(1).xlen(topics[1])).to eql 1
    messages = []
    OpenC3::Topic.read_topics(topics, nil, 200) { |topic, _id, msg_hash, _| messages << [topic, msg_hash['a']] }
    expect(messages).to eql [[topics[0], '0'], [topics[1], '1']]
  end

  # Regression: each db_shard's starting offsets were taken only when it was
  # first read so a message written while blocked on another db_shard was skipped
  it "doesn't skip a message which arrives on one db_shard while blocked on another" do
    routes_by_name
    topics = ['DEFAULT__DECOM__{SYSTEM}__META', 'DEFAULT__DECOM__{INST}__HEALTH_STATUS']
    writer = Thread.new do
      sleep 0.2 # While the read blocks on db_shard 0
      OpenC3::Topic.write_topic(topics[1], { 'a' => '1' })
    end
    messages = []
    OpenC3::Topic.read_topics(topics, nil, 1000) { |topic, _id, msg_hash, _| messages << [topic, msg_hash['a']] }
    writer.join
    expect(messages).to eql [[topics[1], '1']]
  end
end
