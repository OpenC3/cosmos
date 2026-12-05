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

# Benchmarks the Topic db_shard routing paths against two Valkey servers.
# Only public APIs which exist before and after Topic routed by name are
# timed, so run_against.sh can compare any two refs. See README.md.
#
# Usage (from openc3): bundle exec ruby test/integration/topics/ruby/benchmark_topic_routing.rb [label] [runs]

require_relative 'topics_harness'

module TopicRoutingBenchmark
  LABEL = ARGV[0] || 'current'
  RUNS = Integer(ARGV[1] || ENV.fetch('OPENC3_TOPICS_BENCH_RUNS', '3'))
  SCALE = Float(ENV.fetch('OPENC3_TOPICS_BENCH_SCALE', '1'))
  RESULTS_FILE = ENV.fetch('OPENC3_TOPICS_BENCH_RESULTS', File.expand_path('../bench_results.jsonl', __dir__))

  def self.count(iterations)
    [(iterations * SCALE).to_i, 1].max
  end

  def self.now
    Process.clock_gettime(Process::CLOCK_MONOTONIC)
  end

  def self.percentile(sorted_values, fraction)
    sorted_values[[(sorted_values.length * fraction).ceil - 1, 0].max]
  end

  # Cached target db_shard lookup done on every target write
  def self.target_lookup
    n = count(200_000)
    OpenC3::Store.db_shard_for_target('INST', scope: 'DEFAULT')
    start = now()
    n.times { OpenC3::Store.db_shard_for_target('INST', scope: 'DEFAULT') }
    { 'us_per_op' => (now() - start) * 1e6 / n }
  end

  # TelemetryTopic.write_packet to a target on db_shard 1 (interface write path)
  def self.tlm_write
    n = count(20_000)
    packet = TopicsHarness.packet('INST', 'HEALTH_STATUS')
    OpenC3::TelemetryTopic.write_packet(packet, scope: 'DEFAULT')
    start = now()
    n.times { OpenC3::TelemetryTopic.write_packet(packet, scope: 'DEFAULT') }
    elapsed = now() - start
    { 'writes_per_s' => n / elapsed, 'us_per_op' => elapsed * 1e6 / n }
  end

  # Queued TelemetryTopic.write_packet: the time to queue the write (the
  # StoreQueued thread sends it to Valkey in the background)
  def self.tlm_write_queued
    n = count(100_000)
    packet = TopicsHarness.packet('INST', 'HEALTH_STATUS')
    start = now()
    n.times { OpenC3::TelemetryTopic.write_packet(packet, queued: true, scope: 'DEFAULT') }
    elapsed = now() - start
    { 'writes_per_s' => n / elapsed, 'us_per_op' => elapsed * 1e6 / n }
  end

  # CommandTopic.send_command round trips through InterfaceTopic.receive_commands
  def self.cmd_round_trip(interface_db_shard, interface_targets, target_name, iterations)
    thread, = TopicsHarness.start_interface('INST_INT', interface_targets, interface_db_shard)
    latencies = []
    begin
      command = TopicsHarness.command(target_name)
      OpenC3::CommandTopic.send_command(command, timeout: 5, scope: 'DEFAULT') # Warm up
      start = now()
      iterations.times do
        sent = now()
        OpenC3::CommandTopic.send_command(command, timeout: 5, scope: 'DEFAULT')
        latencies << ((now() - sent) * 1000)
      end
      elapsed = now() - start
    ensure
      TopicsHarness.stop_thread(thread)
    end
    latencies.sort!
    { 'cmds_per_s' => iterations / elapsed, 'p50_ms' => percentile(latencies, 0.5), 'p95_ms' => percentile(latencies, 0.95) }
  end

  # Interface and its only target on db_shard 0: the single XREAD fast path
  def self.cmd_round_trip_one_shard
    cmd_round_trip(0, %w(SYSTEM), 'SYSTEM', count(2_000))
  end

  # Interface on db_shard 1 with a target on each db_shard, commanding the
  # db_shard 1 target. Each pass blocks on the other db_shard for its share of
  # the timeout, so this is dominated by the split timeout.
  def self.cmd_round_trip_two_shards
    cmd_round_trip(1, %w(INST SYSTEM), 'INST', count(40))
  end

  # Non blocking reads of 20 topics spread over both db_shards like get_packets
  # and streaming do. Before Topic routed by name the caller grouped the topics
  # itself so this times the read the way each version's callers do it.
  def self.multi_shard_poll
    topics = []
    10.times do |i|
      topics << "DEFAULT__DECOM__{INST}__PKT#{i}"
      topics << "DEFAULT__DECOM__{SYSTEM}__PKT#{i}"
    end
    topics.each do |topic|
      db_shard = topic.include?('{INST}') ? 1 : 0
      100.times { |i| TopicsHarness.store(db_shard).write_topic(topic, { 'i' => i.to_s }) }
    end
    routed = defined?(OpenC3::DbShardResolver)
    passes = count(300)
    messages = 0
    start = now()
    passes.times do
      offsets = Array.new(topics.length, '0-0')
      if routed
        OpenC3::Topic.read_topics(topics, offsets, nil, 10) { messages += 1 }
      else
        groups = {}
        topics.each_with_index do |topic, index|
          db_shard = OpenC3::Store.db_shard_for_target(OpenC3::Topic.target_name_from_topic(topic), scope: 'DEFAULT')
          group = (groups[db_shard] ||= [[], []])
          group[0] << topic
          group[1] << offsets[index]
        end
        groups.each do |db_shard, (group_topics, group_offsets)|
          OpenC3::Topic.read_topics(group_topics, group_offsets, nil, 10, db_shard: db_shard) { messages += 1 }
        end
      end
    end
    elapsed = now() - start
    raise "Read #{messages} messages, expected #{passes * 200}" unless messages == passes * 200

    { 'polls_per_s' => passes / elapsed, 'us_per_poll' => elapsed * 1e6 / passes }
  end

  SCENARIOS = %w(target_lookup tlm_write tlm_write_queued cmd_round_trip_one_shard cmd_round_trip_two_shards multi_shard_poll).freeze

  def self.run
    abort "Valkey servers not running (see README)" unless TopicsHarness.available?
    TopicsHarness.connect
    only = ENV['OPENC3_TOPICS_BENCH_ONLY']&.split(',')
    puts "Ruby #{RUBY_VERSION} #{LABEL}: #{$LOADED_FEATURES.grep(%r{openc3/topics/topic\.rb}).first}"
    puts "Topic routes by name: #{defined?(OpenC3::DbShardResolver) ? 'yes' : 'no'}"
    SCENARIOS.each do |scenario|
      next if only and !only.include?(scenario)

      RUNS.times do |run|
        TopicsHarness.reset
        TopicsHarness.add_target('INST', 1)
        TopicsHarness.add_target('SYSTEM', 0)
        TopicsHarness.add_interface('INST_INT', 1)
        GC.start
        metrics = public_send(scenario)
        result = { 'language' => 'ruby', 'label' => LABEL, 'scenario' => scenario, 'run' => run + 1 }.merge(metrics.transform_values { |v| v.round(3) })
        puts JSON.generate(result)
        File.open(RESULTS_FILE, 'a') { |file| file.puts(JSON.generate(result)) }
      end
    end
    OpenC3::EphemeralStoreQueued.instance(db_shard: 1).shutdown rescue nil
  end
end

TopicRoutingBenchmark.run if __FILE__ == $0
