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

require 'json'
require 'openc3/utilities/store'

module OpenC3
  # Decides which db_shard (Redis, ephemeral Redis and TSDB instance) holds the
  # data for a target, interface, router, microservice or topic.
  #
  # Target data (packet definitions, CVT, packet counts and the target streams)
  # lives on the target's db_shard. Interface and router command topics live on
  # the interface's or router's db_shard and a microservice's MICROSERVICE__
  # topic on the microservice's db_shard. Everything else is on db_shard 0.
  #
  # Topic names already say what they belong to, so the db_shard of a topic is
  # worked out from its name:
  #   SCOPE__TELEMETRY__{INST}__HEALTH_STATUS -> target INST
  #   SCOPE__DECOMINTERFACE__{INST}           -> target INST
  #   {SCOPE__CMD}TARGET__INST                -> target INST (and ACKCMD)
  #   {SCOPE__CMD}INTERFACE__INST_INT         -> interface INST_INT (and ACKCMD)
  #   {SCOPE__CMD}ROUTER__ROUTER              -> router ROUTER (and ACKCMD)
  #   MICROSERVICE__SCOPE__DECOM__INST        -> microservice SCOPE__DECOM__INST
  #   anything else                           -> db_shard 0
  #
  # The models are stored as JSON with a 'db_shard' field on db_shard 0:
  # SCOPE__openc3_targets, SCOPE__openc3_interfaces, SCOPE__openc3_routers and
  # openc3_microservices. Target lookups are cached for CACHE_TIMEOUT because
  # every packet write needs one. Interface, router and microservice lookups
  # aren't cached so moving one to another db_shard is seen straight away. The
  # microservices which read those topics already know their own db_shard and
  # pass it as non_target_db_shard so their read loops never look one up.
  module DbShardResolver
    # How long a looked up target db_shard is used before it's read again
    CACHE_TIMEOUT = 60 # seconds
    # Parsed topic names are kept so the write path only parses each topic once.
    # Topic names come from the API too so the cache is emptied if it gets this big.
    ROUTE_CACHE_MAX_SIZE = 10_000
    # Smallest read timeout used per db_shard when a read is split across db_shards
    MIN_SPLIT_TIMEOUT_MS = 100

    # {SCOPE__CMD}TARGET__INST or {SCOPE__ACKCMD}INTERFACE__INST_INT
    CMD_TOPIC_REGEX = /\A\{([^{}]+?)__(?:ACK)?CMD\}(TARGET|INTERFACE|ROUTER)__(.+)\z/
    MICROSERVICE_TOPIC_PREFIX = 'MICROSERVICE__'.freeze

    @mutex = Mutex.new
    # "SCOPE__TARGET" => [db_shard, expires_at]
    @target_cache = {}
    # topic => [kind, scope, name].freeze or false if the topic isn't routed
    @route_cache = {}

    class << self
      # @param target_name [String|nil] Target name
      # @param scope [String] Scope name
      # @return [Integer] The target's db_shard. 0 for a nil or unknown target.
      #   The result is cached for CACHE_TIMEOUT. If the lookup fails, the last
      #   db_shard found (or 0), which isn't cached.
      def for_target(target_name, scope: 'DEFAULT')
        return 0 unless target_name

        cache_key = "#{scope}__#{target_name}"
        cached = @target_cache[cache_key]
        now = monotonic_now()
        return cached[0] if cached and now < cached[1]

        _target_lookup(cache_key, target_name, scope, now)
      end

      # Drops a target's cached db_shard so the next lookup reads it from the store,
      # e.g. after the target is reinstalled on another db_shard.
      def clear_target(target_name, scope: 'DEFAULT')
        @mutex.synchronize { @target_cache.delete("#{scope}__#{target_name}") }
      end

      # @return [Integer] The interface's db_shard or 0 if it's unknown
      def for_interface(interface_name, scope:)
        lookup(:interface, interface_name, scope: scope) || 0
      end

      # @return [Integer] The router's db_shard or 0 if it's unknown
      def for_router(router_name, scope:)
        lookup(:router, router_name, scope: scope) || 0
      end

      # @param microservice_name [String] Full microservice name, e.g. DEFAULT__DECOM__INST
      # @return [Integer] The microservice's db_shard or 0 if it's unknown
      def for_microservice(microservice_name)
        lookup(:microservice, microservice_name) || 0
      end

      # Reads a model's db_shard from the store without any caching.
      #
      # @param kind [Symbol] :target, :interface, :router or :microservice
      # @param name [String] Model name
      # @param scope [String|nil] Scope (unused for :microservice)
      # @return [Integer|nil] The db_shard or nil if the model doesn't exist
      def lookup(kind, name, scope: nil)
        # Store.hget is db_shard 0
        json = Store.hget(model_key(kind, scope), name)
        return nil unless json

        (JSON.parse(json, allow_nan: true, create_additions: true)['db_shard'] || 0).to_i
      end

      # Returns the db_shard 0 hash which stores a kind of model.
      #
      # @param kind [Symbol] :target, :interface, :router or :microservice
      # @param scope [String|nil] Scope name (unused for :microservice because
      #   microservice names already start with their scope, e.g. DEFAULT__DECOM__INST)
      # @return [String] The hash key, e.g. DEFAULT__openc3_targets
      # @raise [RuntimeError] If kind is unknown
      def model_key(kind, scope)
        case kind
        when :target then "#{scope}__openc3_targets"
        when :interface then "#{scope}__openc3_interfaces"
        when :router then "#{scope}__openc3_routers"
        when :microservice then 'openc3_microservices'
        else raise "Unknown kind: #{kind}"
        end
      end

      # Returns the db_shard which holds a topic. Topic uses this for every
      # call that isn't given an explicit db_shard. The checks run in this order:
      #
      # 1. Target topics (SCOPE__DECOM__{INST}__PKT, {SCOPE__CMD}TARGET__INST, ...)
      #    use the target's db_shard (cached, see for_target). This is the hot
      #    path for every packet write, command and telemetry read. It comes
      #    before non_target_db_shard because target data is always on the
      #    target's db_shard, whoever reads it: an interface on db_shard 1
      #    commanding a target on db_shard 2 reads its command topic from 2.
      #
      # 2. non_target_db_shard, when given, is used for every other topic.
      #    Interface and router microservices pass their own db_shard when they
      #    read their command topics, write acks and clear topics at shutdown
      #    (InterfaceTopic/RouterTopic.receive_commands, InterfaceMicroservice).
      #    Their INTERFACE__/ROUTER__ topic and OPENC3__SYSTEM__EVENTS are then
      #    read from their own db_shard without a Redis lookup on every pass of
      #    the read loop.
      #
      # 3. Interface, router and microservice topics ({SCOPE__CMD}INTERFACE__X,
      #    {SCOPE__ACKCMD}ROUTER__X, MICROSERVICE__SCOPE__DECOM__INST) read the
      #    model's db_shard from db_shard 0 without caching, so a model moved to
      #    another db_shard is seen straight away. This is for callers which
      #    don't own the topic, e.g. cmd_api writing to an interface or
      #    CommandTopic reading the interface's acks. Core always passes
      #    db_shard: for MICROSERVICE__ topics, so for those this is only a
      #    fallback. Unknown models are db_shard 0.
      #
      # 4. Everything else (OPENC3__SYSTEM__EVENTS without non_target_db_shard,
      #    SCOPE__openc3_limits_events, SCOPE__CONFIG, ...) is on db_shard 0.
      #
      # @param topic [String] Topic (stream) name
      # @param non_target_db_shard [Integer|nil] db_shard for every topic which
      #   doesn't belong to a target, e.g. the reader's own command topic and
      #   system events. nil routes them by name.
      # @return [Integer] The db_shard which holds the topic
      def for_topic(topic, non_target_db_shard: nil)
        route = route(topic)
        if route and route[0] == :target
          for_target(route[2], scope: route[1])
        elsif non_target_db_shard
          non_target_db_shard
        elsif route
          lookup(route[0], route[2], scope: route[1]) || 0
        else
          0
        end
      end

      # Parses a topic name into what it belongs to.
      #
      # @param topic [String] Topic (stream) name
      # @return [Array|nil] [kind, scope, name] (scope is nil for :microservice)
      #   or nil if the topic isn't tied to a target, interface, router or microservice
      def route(topic)
        cached = @route_cache[topic]
        return cached || nil unless cached.nil?

        route = _parse_route(topic)
        @mutex.synchronize do
          @route_cache.clear if @route_cache.length >= ROUTE_CACHE_MAX_SIZE
          @route_cache[topic] = route || false
        end
        route
      end

      # @return [String|nil] The target a topic belongs to or nil
      def target_name_for_topic(topic)
        route = route(topic)
        route && route[0] == :target ? route[2] : nil
      end

      # Groups topics, and their offsets, by db_shard keeping their order.
      #
      # @param topics [Array<String>] Topic names
      # @param offsets [Array<String>|nil] Offset for each topic
      # @param non_target_db_shard [Integer|nil] db_shard for topics which don't
      #   belong to a target, see for_topic. nil routes them by name.
      # @return [Hash] { db_shard => [topics, offsets or nil] }
      def group_topics(topics, offsets = nil, non_target_db_shard: nil)
        groups = {}
        topics.each_with_index do |topic, index|
          group = (groups[for_topic(topic, non_target_db_shard: non_target_db_shard)] ||= [[], offsets ? [] : nil])
          group[0] << topic
          group[1] << offsets[index] if offsets
        end
        groups
      end

      # Splits a read timeout between db_shards which are read one after another
      #
      # @param timeout_ms [Integer|nil] The timeout for the whole read. nil and
      #   values <= 0 are passed through unchanged.
      # @param db_shard_count [Integer] Number of db_shards being read
      # @return [Integer|nil] Timeout for each db_shard
      def split_timeout_ms(timeout_ms, db_shard_count)
        return timeout_ms if timeout_ms.nil? or timeout_ms <= 0 or db_shard_count <= 1

        [timeout_ms / db_shard_count, MIN_SPLIT_TIMEOUT_MS].max
      end

      # Collects the db_shards in use by the models stored in hashes on db_shard 0.
      #
      # @param keys [Array<String>] Hashes of model JSON, e.g. DEFAULT__openc3_targets
      # @param name_prefix [String|nil] Only count models whose name starts with this
      # @return [Set<Integer>] The db_shards, always including 0
      def active_db_shards(keys, name_prefix: nil)
        db_shards = Set.new([0])
        Array(keys).each do |key|
          # Store.hgetall is db_shard 0
          Store.hgetall(key).each do |name, json|
            next if name_prefix and !name.start_with?(name_prefix)

            db_shards << (JSON.parse(json, allow_nan: true, create_additions: true)['db_shard'] || 0).to_i
          end
        end
        db_shards
      end

      # Empties every cache. Used by tests.
      def clear_cache
        @mutex.synchronize do
          @target_cache = {}
          @route_cache = {}
        end
      end

      private

      def monotonic_now
        Process.clock_gettime(Process::CLOCK_MONOTONIC)
      end

      def _target_lookup(cache_key, target_name, scope, now)
        db_shard = lookup(:target, target_name, scope: scope) || 0
        @mutex.synchronize { @target_cache[cache_key] = [db_shard, now + CACHE_TIMEOUT] }
        db_shard
      rescue
        # Don't cache a failed lookup. Keep using the last db_shard found and
        # look it up again on the next call.
        cached = @target_cache[cache_key]
        cached ? cached[0] : 0
      end

      def _parse_route(topic)
        return nil unless topic.is_a?(String)

        if topic.start_with?('{')
          match = CMD_TOPIC_REGEX.match(topic)
          return nil unless match

          return [match[2].downcase.to_sym, match[1], match[3]].freeze
        end
        if topic.start_with?(MICROSERVICE_TOPIC_PREFIX)
          name = topic[MICROSERVICE_TOPIC_PREFIX.length..-1]
          return name.empty? ? nil : [:microservice, nil, name].freeze
        end
        _parse_target_route(topic)
      end

      # Parses SCOPE__TELEMETRY__{INST}__HEALTH_STATUS or SCOPE__DECOMINTERFACE__{INST}.
      # Plain string scanning (not a regex) keeps this linear for any topic name.
      # The scope is everything before the first __ and the target is the first
      # {hash tag}, which must be followed by __ or end the topic.
      def _parse_target_route(topic)
        scope, separator, rest = topic.partition('__')
        return nil if scope.empty? or separator.empty? or scope.include?('{') or scope.include?('}')

        open_index = rest.index('{')
        return nil unless open_index

        close_index = rest.index('}', open_index + 1)
        return nil if close_index.nil? or rest[0...open_index].include?('}')

        target = rest[(open_index + 1)...close_index]
        after = rest[(close_index + 1)..]
        return nil if target.empty? or target.include?('{')
        return nil unless after.empty? or after.start_with?('__')

        [:target, scope, target].freeze
      end
    end
  end
end
