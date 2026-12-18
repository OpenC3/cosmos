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

require 'openc3/utilities/store'
require 'openc3/utilities/db_shard_resolver'
require 'openc3/utilities/store_queued'
require 'openc3/utilities/logger'

module OpenC3
  class Topic
    # Stream trimming contract for the high rate target streams
    # (TELEMETRY__, COMMAND__, DECOM__, DECOMCMD__):
    #
    # The streams are primarily trimmed by their consumers once the data is safely
    # persisted elsewhere:
    #   * TELEMETRY__ / COMMAND__ are trimmed by the log microservice (LogWriter) once a
    #     log file has been moved to the bucket plus LogWriter::CLEANUP_DELAY.
    #   * DECOM__ / DECOMCMD__ are trimmed by the TSDB microservice which keeps
    #     TsdbMicroservice::TRIM_KEEP_MS of data.
    #
    # Other readers that save an offset between reads (e.g. get_packets) must read again
    # within TRIM_KEEP_MS or entries after their offset can be trimmed before they read
    # them. trimmed_past? tells such a reader that the stream was trimmed past its offset.
    #
    # If a trimmer is absent (logging disabled, no TSDB) or falls far behind, the streams
    # would grow without bound. As a safety net every write to these streams also passes
    # an approximate XADD MINID so no entry older than the safety max age is retained.
    # The max age is OPENC3_STREAM_MAX_AGE_SECONDS (default 600s, 0 or empty disables) and is
    # never less than STREAM_MAX_AGE_MIN_SECONDS. For TELEMETRY__ / COMMAND__ the max age is
    # never less than two log cycles plus the cleanup delay, because historical streaming reads
    # data not yet in the bucket from the stream.
    #
    # When the minid is calculated from now (auto generated ids) it uses this host's clock while
    # Redis generates the ids from its own clock. A writer clock ahead of Redis by more than the
    # max age would trim the entire stream (including the entry being added) so hosts must be
    # time synchronized (NTP).
    STREAM_MAX_AGE_DEFAULT_SECONDS = 600
    # Twice TsdbMicroservice::TRIM_KEEP_MS. Also protects against small clock offsets.
    STREAM_MAX_AGE_MIN_SECONDS = 120
    # LogWriter::CLEANUP_DELAY is defined from this
    LOG_CLEANUP_DELAY_SECONDS = 60
    # TargetModel default log cycle time
    DEFAULT_LOG_CYCLE_TIME_SECONDS = 600
    # How long to wait before retrying a failed log cycle time lookup
    LOG_CYCLE_LOOKUP_RETRY_SECONDS = 60
    # These are calculated on the write path of every packet so they are cached per process.
    # The environment doesn't change while a microservice runs and the log cycle time only
    # changes when the plugin (and therefore the microservices) are reinstalled.
    @@stream_max_age_ms = nil
    @@log_stream_max_age_ms = {}
    @@log_cycle_lookup_retry_at = {}

    # Routing: every method that takes a topic name also takes db_shard:. When it's
    # nil (the default) the topic is read from or written to the db_shard its name
    # routes to (see DbShardResolver): a target topic like
    # DEFAULT__TELEMETRY__{INST}__HEALTH_STATUS goes to the target's db_shard, an
    # interface or router command topic to the interface's or router's db_shard
    # and everything else to db_shard 0. Passing db_shard: uses that db_shard,
    # e.g. for topics written to every db_shard like OPENC3__SYSTEM__EVENTS.
    # Methods taking several topics also take non_target_db_shard: which a
    # microservice passes as its own db_shard: target topics still go to their
    # target's db_shard and every other topic (its own command topic, system
    # events) to non_target_db_shard.

    # Delegate all unknown class methods to EphemeralStore. Calls whose first
    # argument is a routed topic name go to that topic's db_shard, everything
    # else goes to db_shard 0.
    def self.method_missing(message, *args, **kwargs, &)
      db_shard = args[0].is_a?(String) ? DbShardResolver.for_topic(args[0]) : 0
      if db_shard == 0
        EphemeralStore.public_send(message, *args, **kwargs, &)
      else
        EphemeralStore.instance(db_shard: db_shard).public_send(message, *args, **kwargs, &)
      end
    end

    def self.respond_to_missing?(message, include_private = false)
      EphemeralStore.respond_to?(message, include_private) || super
    end

    # @param topic [String] Topic name
    # @return [Integer] The db_shard which holds the topic, see DbShardResolver.for_topic
    def self.db_shard_for_topic(topic)
      DbShardResolver.for_topic(topic)
    end

    # @return [EphemeralStore] The ephemeral store for db_shard or for the topic's db_shard if nil
    def self.store_for_topic(topic, db_shard: nil)
      EphemeralStore.instance(db_shard: db_shard || DbShardResolver.for_topic(topic))
    end

    def self.clear_topics(topics, maxlen = 0, db_shard: nil, non_target_db_shard: nil)
      topics.each do |topic|
        EphemeralStore.instance(db_shard: db_shard || DbShardResolver.for_topic(topic, non_target_db_shard: non_target_db_shard)).xtrim(topic, maxlen)
      end
    end

    def self.get_cnt(topic, db_shard: nil)
      _, packet = store_for_topic(topic, db_shard: db_shard).get_newest_message(topic)
      packet ? packet["received_count"].to_i : 0
    end

    # @param queued [Boolean] Write through EphemeralStoreQueued (batched writes)
    #   rather than immediately. A queued write doesn't return the message id.
    def self.write_topic(topic, msg_hash, id = '*', maxlen = nil, approximate = 'true', minid: nil, db_shard: nil, queued: false)
      db_shard ||= DbShardResolver.for_topic(topic)
      if queued
        EphemeralStoreQueued.instance(db_shard: db_shard).write_topic(topic, msg_hash, id, maxlen, approximate, minid: minid)
      else
        EphemeralStore.instance(db_shard: db_shard).write_topic(topic, msg_hash, id, maxlen, approximate, minid: minid)
      end
    end

    # @return [Float] Configured safety max age in seconds (<= 0 means disabled)
    def self.stream_max_age_seconds
      value = ENV.fetch('OPENC3_STREAM_MAX_AGE_SECONDS', nil)
      return STREAM_MAX_AGE_DEFAULT_SECONDS if value.nil?
      return 0.0 if value.strip.empty?
      # Strictly parse and reject nan / inf, which would raise when converted to
      # milliseconds on every write. A typo keeps the safety cap at the default
      # rather than disabling it.
      seconds = Float(value, exception: false)
      return seconds if seconds&.finite?
      Logger.warn("OPENC3_STREAM_MAX_AGE_SECONDS of '#{value}' is invalid, using #{STREAM_MAX_AGE_DEFAULT_SECONDS}")
      return STREAM_MAX_AGE_DEFAULT_SECONDS
    end

    # @return [Integer] Cached safety max age in milliseconds (0 means disabled)
    def self.stream_max_age_ms
      @@stream_max_age_ms ||= begin
        seconds = stream_max_age_seconds
        if seconds <= 0
          0
        elsif seconds < STREAM_MAX_AGE_MIN_SECONDS
          Logger.warn("OPENC3_STREAM_MAX_AGE_SECONDS of #{seconds} is below the minimum, using #{STREAM_MAX_AGE_MIN_SECONDS}")
          STREAM_MAX_AGE_MIN_SECONDS * 1000
        else
          (seconds * 1000).to_i
        end
      end
    end

    # Calculates the MINID to pass to XADD to cap the age of entries in a target stream.
    # The cap is anchored to the id being written (or now for auto generated ids) so an
    # explicitly id'd entry (e.g. decom reusing the raw packet id) is never trimmed by its own add.
    #
    # @param id [String] The id being written ('*' or nil for auto generation)
    # @param max_age_ms [Integer] Max age to retain (<= 0 means disabled)
    # @return [String|nil] The minid or nil if the safety cap is disabled
    def self.stream_safety_minid(id = '*', max_age_ms: stream_max_age_ms)
      return nil if max_age_ms <= 0
      if id.nil? or id == '*'
        base_ms = Process.clock_gettime(Process::CLOCK_REALTIME, :millisecond)
      else
        base_ms = id.to_s.to_i # Stops at the '-' sequence separator
      end
      minid_ms = base_ms - max_age_ms
      return nil if minid_ms <= 0
      return minid_ms.to_s
    end

    # Calculates the MINID for a TELEMETRY__ / COMMAND__ stream write which also never
    # trims younger than log_stream_min_age_seconds. The resulting max age is cached per stream.
    #
    # @param target_name [String] Target name
    # @param cmd_or_tlm [Symbol] :CMD or :TLM
    # @return [String|nil] The minid or nil if the safety cap is disabled
    def self.log_stream_safety_minid(target_name, cmd_or_tlm, scope:)
      target_cache = ((@@log_stream_max_age_ms[scope] ||= {})[target_name] ||= {})
      max_age_ms = target_cache[cmd_or_tlm]
      unless max_age_ms
        max_age_ms = log_stream_max_age_ms(target_name, cmd_or_tlm, scope: scope)
        return nil unless max_age_ms # Log cycle time unknown so don't cap yet
        target_cache[cmd_or_tlm] = max_age_ms
      end
      return stream_safety_minid(max_age_ms: max_age_ms)
    end

    # @param target_name [String] Target name
    # @param cmd_or_tlm [Symbol] :CMD or :TLM
    # @return [Integer|nil] Max age in milliseconds for a TELEMETRY__ / COMMAND__ stream (0 means
    #   disabled) or nil if the log cycle time couldn't be determined. Guessing the log cycle time
    #   could trim data historical streaming still needs, so the stream isn't capped until a
    #   lookup (retried every LOG_CYCLE_LOOKUP_RETRY_SECONDS) succeeds.
    def self.log_stream_max_age_ms(target_name, cmd_or_tlm, scope:)
      max_age_ms = stream_max_age_ms
      return max_age_ms if max_age_ms <= 0
      key = [scope, target_name, cmd_or_tlm]
      now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      retry_at = @@log_cycle_lookup_retry_at[key]
      return nil if retry_at and now < retry_at
      begin
        min_age_ms = log_stream_min_age_seconds(target_name, cmd_or_tlm, scope: scope) * 1000
      rescue => e
        Logger.warn("Unable to determine log cycle time for #{target_name} #{cmd_or_tlm}, stream age not capped: #{e.message}")
        @@log_cycle_lookup_retry_at[key] = now + LOG_CYCLE_LOOKUP_RETRY_SECONDS
        return nil
      end
      @@log_cycle_lookup_retry_at.delete(key)
      return [max_age_ms, min_age_ms].max
    end

    # Minimum age to retain in a TELEMETRY__ / COMMAND__ stream so the log microservice
    # and historical streaming always have the data not yet moved to the bucket.
    #
    # @param target_name [String] Target name
    # @param cmd_or_tlm [Symbol] :CMD or :TLM
    # @return [Integer] Minimum age in seconds
    # @raise If the TargetModel lookup fails
    def self.log_stream_min_age_seconds(target_name, cmd_or_tlm, scope:)
      require 'openc3/models/target_model'
      cycle_time = DEFAULT_LOG_CYCLE_TIME_SECONDS
      model = TargetModel.get(name: target_name, scope: scope)
      if model
        value = model[cmd_or_tlm == :CMD ? 'cmd_log_cycle_time' : 'tlm_log_cycle_time'].to_i
        cycle_time = value if value > 0
      end
      return 2 * (cycle_time + LOG_CLEANUP_DELAY_SECONDS)
    end

    def self.clear_stream_max_age_cache
      @@stream_max_age_ms = nil
      @@log_stream_max_age_ms = {}
      @@log_cycle_lookup_retry_at = {}
    end

    # Reads new messages from topics which may be spread across db_shards.
    #
    # Topics on one db_shard are read with one XREAD. Otherwise each db_shard is
    # read in turn, splitting timeout_ms between them (but at least
    # DbShardResolver::MIN_SPLIT_TIMEOUT_MS each).
    #
    # @param topics [Array<String>] Topic names
    # @param offsets [Array<String>|nil] Offset to read after for each topic, or nil
    #   to continue from the offsets of the last read
    # @param timeout_ms [Integer|nil] How long to block waiting for messages, nil to not block
    # @param count [Integer|nil] Maximum messages per topic
    # @param db_shard [Integer|nil] Read every topic from this db_shard rather than routing them
    # @param non_target_db_shard [Integer|nil] db_shard for topics which don't belong to a
    #   target, e.g. the reader's own command topic. nil routes them by name.
    # @yield [topic, msg_id, msg_hash, redis] Each message
    # @return [Hash] { topic => [[msg_id, msg_hash], ...] }
    def self.read_topics(topics, offsets = nil, timeout_ms = 1000, count = nil, db_shard: nil, non_target_db_shard: nil, &block)
      if db_shard
        return EphemeralStore.instance(db_shard: db_shard).read_topics(topics, offsets, timeout_ms, count, &block)
      end

      groups = DbShardResolver.group_topics(topics, offsets, non_target_db_shard: non_target_db_shard)
      if groups.length <= 1
        # Fast path: everything is on one db_shard so read with one XREAD
        db_shard = groups.keys.first || non_target_db_shard || 0
        return EphemeralStore.instance(db_shard: db_shard).read_topics(topics, offsets, timeout_ms, count, &block)
      end

      # Take every db_shard's starting offsets before blocking on any of them, like
      # a single XREAD does. Otherwise a db_shard's offsets would be taken only when
      # it's first read and messages written while waiting on the others would be skipped.
      unless offsets
        groups.each do |group_db_shard, group|
          group[1] = EphemeralStore.instance(db_shard: group_db_shard).update_topic_offsets(group[0])
        end
      end
      timeout_per_db_shard = DbShardResolver.split_timeout_ms(timeout_ms, groups.length)
      result = {}
      groups.each do |group_db_shard, (group_topics, group_offsets)|
        group_result = EphemeralStore.instance(db_shard: group_db_shard).read_topics(group_topics, group_offsets, timeout_per_db_shard, count, &block)
        result.merge!(group_result) if group_result
      end
      result
    end

    def self.get_newest_message(topic, db_shard: nil)
      store_for_topic(topic, db_shard: db_shard).get_newest_message(topic)
    end

    def self.get_oldest_message(topic, db_shard: nil)
      store_for_topic(topic, db_shard: db_shard).get_oldest_message(topic)
    end

    # Whether entries after offset may have been trimmed from topic. Trimming
    # drops the oldest entries first, so this is true when the oldest entry left
    # is newer than offset. That doesn't prove anything was lost: the trim might
    # only have dropped offset itself and entries before it. An empty topic was
    # trimmed past any offset, so a reader that checks after reading entries
    # still gets true if a later trim removed every entry.
    #
    # @param topic [String] Topic name
    # @param offset [String] Stream ID the reader last read, e.g. '1700000000000-0'
    # @return [Boolean] false when offset is '0-0'
    def self.trimmed_past?(topic, offset, db_shard: nil)
      offset_id = parse_stream_id(offset)
      return false if offset_id.nil? || offset_id == [0, 0]

      oldest_id, = get_oldest_message(topic, db_shard: db_shard)
      return true if oldest_id.nil?

      oldest_id = parse_stream_id(oldest_id)
      return false if oldest_id.nil?

      return (oldest_id <=> offset_id) > 0
    end

    # @return [Array<Integer>, nil] [milliseconds, sequence] or nil if not a stream ID
    def self.parse_stream_id(stream_id)
      match = /\A(\d+)(?:-(\d+))?\z/.match(stream_id.to_s)
      return nil unless match

      return [match[1].to_i, match[2].to_i]
    end

    def self.get_last_offset(topic, db_shard: nil)
      store_for_topic(topic, db_shard: db_shard).get_last_offset(topic)
    end

    # @return [Array<String>] The offset of each topic, in the order given
    def self.update_topic_offsets(topics, db_shard: nil, non_target_db_shard: nil)
      if db_shard
        return EphemeralStore.instance(db_shard: db_shard).update_topic_offsets(topics)
      end

      groups = DbShardResolver.group_topics(topics, non_target_db_shard: non_target_db_shard)
      if groups.length <= 1
        db_shard = groups.keys.first || non_target_db_shard || 0
        return EphemeralStore.instance(db_shard: db_shard).update_topic_offsets(topics)
      end

      offsets_by_topic = {}
      groups.each do |group_db_shard, (group_topics, _)|
        group_offsets = EphemeralStore.instance(db_shard: group_db_shard).update_topic_offsets(group_topics)
        group_topics.each_with_index { |topic, index| offsets_by_topic[topic] = group_offsets[index] }
      end
      topics.map { |topic| offsets_by_topic[topic] }
    end

    def self.trim_topic(topic, minid, approximate = true, limit: 0, db_shard: nil)
      store_for_topic(topic, db_shard: db_shard).trim_topic(topic, minid, approximate, limit: limit)
    end

    def self.del(topic, db_shard: nil)
      store_for_topic(topic, db_shard: db_shard).del(topic)
    end

    # Extract the target name from the {TARGET} hash tag in a topic like
    # DEFAULT__TELEMETRY__{INST}__HEALTH_STATUS. Returns nil if there is none.
    def self.target_name_from_topic(topic)
      # [^{}] (not [^}]) keeps this linear: target names never contain braces
      match = topic.match(/__\{([^{}]+)\}__/)
      match ? match[1] : nil
    end

    # Group topics by db_shard. Each topic's target name is extracted and looked up.
    # Topics matching target_pattern are db_sharded; others go to db_shard 0.
    # read_topics groups topics itself so this is only needed to know the groups.
    # @param topics [Array<String>] List of topic strings
    # @param target_pattern [String] Substring to identify target-specific topics (e.g. 'CMD}TARGET__', '__TELEMETRY__')
    # @param scope [String] Scope name for db_shard lookup
    # @return [Hash] { db_shard => [topic, ...] }
    def self.group_topics_by_db_shard(topics, target_pattern:, scope:)
      groups = {}
      topics.each do |topic|
        if topic.include?(target_pattern)
          target_name = DbShardResolver.target_name_for_topic(topic)
          # Handle CMD}TARGET__ pattern where target is after TARGET__
          target_name = topic.split('TARGET__')[1] if target_pattern.include?('TARGET__') && target_name.nil?
          db_shard = DbShardResolver.for_target(target_name, scope: scope)
        else
          db_shard = 0
        end
        groups[db_shard] ||= []
        groups[db_shard] << topic
      end
      groups
    end

    # Check if all db_shard groups resolve to a single db_shard (fast path).
    def self.all_same_db_shard?(db_shard_groups)
      db_shard_groups.length <= 1
    end

    # Build the ACK topic from a command/router topic and write the ack. The ack
    # topic routes like the command topic so it's written to the db_shard the
    # command was read from when given the same non_target_db_shard.
    def self.write_ack(topic, result, msg_id, db_shard: nil, non_target_db_shard: nil)
      ack_topic = topic.split("__")
      ack_topic[1] = 'ACK' + ack_topic[1]
      ack_topic = ack_topic.join("__")
      db_shard ||= DbShardResolver.for_topic(ack_topic, non_target_db_shard: non_target_db_shard)
      Topic.write_topic(ack_topic, { 'result' => result, 'id' => msg_id }, '*', 100, db_shard: db_shard)
    end
  end
end
