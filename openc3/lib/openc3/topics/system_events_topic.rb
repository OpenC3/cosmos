# encoding: ascii-8bit

# Copyright 2026 OpenC3, Inc.
# All Rights Reserved.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
# See LICENSE.md for more details.

# This file may also be used under the terms of a commercial license
# if purchased from OpenC3, Inc.

require 'openc3/topics/topic'

module OpenC3
  class SystemEventsTopic < Topic
    PRIMARY_KEY = "OPENC3__SYSTEM__EVENTS".freeze

    # Collect all unique target and interface db_shards. Interfaces read system
    # events on their own db_shard which may not have any targets on it.
    def self._active_db_shards
      # Iterate all scopes to find all target and interface db_shards
      keys = []
      ['*__openc3_targets', '*__openc3_interfaces'].each do |match|
        Store.scan_each(match: match, type: 'hash') { |key| keys << key }
      end
      DbShardResolver.active_db_shards(keys)
    end

    def self.update_topic_offsets()
      Topic.update_topic_offsets([PRIMARY_KEY])
    end

    def self.write(type, event)
      event['type'] = type
      msg = {event: JSON.generate(event, allow_nan: true)}
      # Write to all active db_shards so every interface microservice can read system events inline
      _active_db_shards.each do |db_shard|
        Topic.write_topic(PRIMARY_KEY, msg, '*', 1000, db_shard: db_shard)
      end
    end

    def self.read()
      Topic.read_topics([PRIMARY_KEY]) do |_topic, _msg_id, msg_hash, _redis|
        yield JSON.parse(msg_hash['event'])
      end
    end
  end
end
