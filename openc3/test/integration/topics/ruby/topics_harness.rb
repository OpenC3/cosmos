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

# Connects the openc3 Store and EphemeralStore for db_shard 0 and 1 to the two
# Valkey servers in docker-compose.test.yml. Only uses APIs which exist before
# and after Topic routed by name so the benchmark can run against any ref.

require 'json'
require 'socket'

OPENC3_TEST_LIB = ENV['OPENC3_TEST_LIB'] || File.expand_path('../../../../lib', __dir__)
$LOAD_PATH.unshift(OPENC3_TEST_LIB)

# The test servers have no users or passwords
ENV.delete('OPENC3_REDIS_USERNAME')
ENV.delete('OPENC3_REDIS_PASSWORD')
ENV['OPENC3_REDIS_HOSTNAME'] = '127.0.0.1'
ENV['OPENC3_REDIS_EPHEMERAL_HOSTNAME'] = '127.0.0.1'

require 'openc3'
require 'openc3/utilities/store'
require 'openc3/utilities/store_queued'
require 'openc3/topics/topic'
require 'openc3/topics/telemetry_topic'
require 'openc3/topics/command_topic'
require 'openc3/topics/interface_topic'
require 'openc3/packets/packet'

OpenC3::Logger.stdout = false
OpenC3::Logger.level = OpenC3::Logger::ERROR

module TopicsHarness
  SCOPE = 'DEFAULT'.freeze
  PORTS = [
    Integer(ENV.fetch('OPENC3_TOPICS_SHARD0_PORT', '6390')),
    Integer(ENV.fetch('OPENC3_TOPICS_SHARD1_PORT', '6391')),
  ].freeze

  def self.available?
    PORTS.all? do |port|
      TCPSocket.new('127.0.0.1', port).close
      true
    rescue SystemCallError
      false
    end
  end

  # Point each db_shard's stores at its server. The connection pools connect
  # lazily so this works as long as nothing has used them yet.
  def self.connect
    PORTS.each_with_index do |port, db_shard|
      [OpenC3::Store, OpenC3::EphemeralStore].each do |klass|
        klass.instance(db_shard: db_shard).instance_variable_set(:@redis_url, "redis://127.0.0.1:#{port}")
      end
    end
  end

  def self.reset
    PORTS.each_index { |db_shard| OpenC3::Store.instance(db_shard: db_shard).flushall }
    clear_caches
    # Store#read_topics keeps each thread's last read offsets in Thread.current.
    # This has to work against refs without a Store method to clear them.
    Thread.current[:topic_offsets] = nil # NOSONAR
  end

  def self.clear_caches
    if defined?(OpenC3::DbShardResolver)
      OpenC3::DbShardResolver.clear_cache
    else
      OpenC3::Store.class_variable_set(:@@db_shard_cache, {})
    end
    OpenC3::Topic.clear_stream_max_age_cache
  end

  def self.add_target(name, db_shard)
    OpenC3::Store.instance(db_shard: 0).hset("#{SCOPE}__openc3_targets", name,
                                             JSON.generate({ 'name' => name, 'db_shard' => db_shard, 'tlm_log_cycle_time' => 600, 'cmd_log_cycle_time' => 600 }))
  end

  def self.add_interface(name, db_shard)
    OpenC3::Store.instance(db_shard: 0).hset("#{SCOPE}__openc3_interfaces", name, JSON.generate({ 'name' => name, 'db_shard' => db_shard }))
  end

  def self.store(db_shard)
    OpenC3::EphemeralStore.instance(db_shard: db_shard)
  end

  Interface = Struct.new(:name, :cmd_target_names)

  # Runs InterfaceTopic.receive_commands in a thread acking every command. The
  # interface is stored on the db_shard its microservice runs on like InterfaceModel does.
  def self.start_interface(name, target_names, db_shard)
    add_interface(name, db_shard)
    received = Queue.new
    thread = Thread.new do
      OpenC3::InterfaceTopic.receive_commands(Interface.new(name, target_names), scope: SCOPE, db_shard: db_shard) do |topic, _msg_id, msg_hash, _redis|
        received << [topic, msg_hash['cmd_name']]
        'SUCCESS'
      end
    end
    # Let the thread take its starting offsets
    sleep 0.5
    [thread, received]
  end

  def self.stop_thread(thread)
    thread.kill
    thread.join
  end

  def self.command(target_name, cmd_name = 'NOOP')
    { 'target_name' => target_name, 'cmd_name' => cmd_name, 'cmd_params' => {}, 'username' => 'bench' }
  end

  def self.packet(target_name, packet_name)
    packet = OpenC3::Packet.new(target_name, packet_name)
    packet.buffer = "\x00" * 64
    packet.received_time = Time.now
    packet.packet_time = Time.now
    packet.received_count = 1
    packet
  end
end
