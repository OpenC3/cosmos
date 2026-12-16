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

require 'openc3/topics/topic'

module OpenC3
  # LimitsEventTopic keeps track of not only the <SCOPE>__openc3_limits_events topic
  # but also the ancillary key value stores. The LIMITS_CHANGE event updates the
  # <SCOPE>__current_limits key. The LIMITS_SET event updates the <SCOPE>__limits_sets.
  # The LIMITS_SETTINGS event updates the <SCOPE>__current_limits_settings.
  # While this isn't a clean separation of topics (streams) and models (key-value)
  # it helps maintain consistency as the topic and model are linked.
  class LimitsEventTopic < Topic
    LIMITS_GROUP_PACKET = 'LIMITS_GROUP'.freeze

    # Limits groups are stored in <SCOPE>__limits_groups under <TARGET>__<GROUP>.
    # Group names can't contain a double underscore so the key is unambiguous.
    #
    # @return [String] The store key of the group
    def self.limits_group_key(target_name, group_name)
      "#{target_name}__#{group_name}"
    end

    # @return [Array(String, String)] The target name and group name of a store key.
    #   Groups stored before they were owned by a target have no target name.
    def self.split_limits_group_key(key)
      target_name, group_name = key.split('__', 2)
      return [nil, key] unless group_name

      [target_name, group_name]
    end

    # Finds the store key of a limits group from the arguments passed to the
    # limits group APIs: either a target name and group name or just a group name.
    # A group name alone must only be defined by one target. It can also be the
    # TARGET__GROUP key returned by get_limits_groups for a name several targets share.
    #
    # @param target_name [String, nil] Target which defines the group
    # @param group_name [String] Group name
    # @return [String] The store key of the group
    def self.find_limits_group(target_name, group_name, scope:)
      group_name = group_name.to_s.upcase
      keys = Store.hkeys("#{scope}__limits_groups")
      if target_name
        target_name = target_name.to_s.upcase
        key = limits_group_key(target_name, group_name)
        return key if keys.include?(key)

        raise "LIMITS_GROUP #{target_name} #{group_name} undefined. Ensure target #{target_name} contains the line: LIMITS_GROUP #{group_name}"
      end

      # An exact match is a TARGET__GROUP key or a group stored before groups were owned by a target
      return group_name if keys.include?(group_name)

      matches = keys.select { |key| split_limits_group_key(key)[1] == group_name }
      case matches.length
      when 0
        raise "LIMITS_GROUP #{group_name} undefined. Ensure your telemetry definition contains the line: LIMITS_GROUP #{group_name}"
      when 1
        matches[0]
      else
        targets = matches.map { |key| split_limits_group_key(key)[0] }.sort
        raise "LIMITS_GROUP #{group_name} is defined by targets #{targets.join(', ')}. Specify the target name and the group name, e.g. ('#{targets[0]}', '#{group_name}')."
      end
    end

    # @return [String, nil] The store key of the group named by a limits group event.
    #   Events without a target name (written before groups were owned by a target)
    #   name a group defined by only one target.
    def self.limits_group_event_key(event, scope:)
      target_name = event[:target_name] || event['target_name']
      group_name = event[:group_name] || event['group_name']
      return limits_group_key(target_name, group_name) if target_name

      begin
        find_limits_group(nil, group_name, scope: scope)
      rescue RuntimeError
        nil
      end
    end

    # @return [Boolean] Whether a limits group event applies to the items of nested
    #   groups. Only events which say otherwise (cascade: false) don't.
    def self.limits_group_event_cascade?(event)
      cascade = event.key?(:cascade) ? event[:cascade] : event['cascade']
      cascade != false
    end

    # Returns the items in a limits group grouped by target and packet, or nil if the
    # group is undefined. Reads the store directly to avoid a circular reference to TargetModel.
    #
    # @param key [String] Store key of the group (see limits_group_key)
    # @param cascade [Boolean] Whether to include the items of nested groups
    # @return [Hash{String => Hash{String => Array<String>}}, nil]
    def self.limits_group_items(key, cascade: true, scope:)
      return nil unless key

      groups = Store.hgetall("#{scope}__limits_groups")
      return nil unless groups[key]

      items = {}
      _expand_limits_group(key, groups, items, Set.new, Set.new, cascade)
      items
    end

    # Returns the store keys of a group and, with cascade, of every defined group
    # nested below it. These are the groups whose own enabled flag a
    # LIMITS_GROUP_ENABLE_STATE event sets or clears (see limits_group_settings).
    #
    # @param key [String] Store key of the group (see limits_group_key)
    # @param cascade [Boolean] Whether to include the nested groups
    # @return [Array<String>] Group keys, empty if the group is undefined
    def self.limits_group_keys(key, cascade: true, scope:)
      return [] unless key

      groups = Store.hgetall("#{scope}__limits_groups")
      return [] unless groups[key]
      return [key] unless cascade

      visited = Set.new
      _expand_limits_group(key, groups, {}, visited, Set.new, true)
      visited.select { |group| groups[group] }
    end

    # A group can be disabled itself (by disable_limits_group with cascade false)
    # independent of its members. Groups without a setting are enabled.
    #
    # @return [Hash{String => Hash}] Settings keyed by group store key, e.g. { 'enabled' => false }
    def self.limits_group_settings(scope:)
      Store.hgetall("#{scope}__limits_group_settings").transform_values do |json|
        JSON.parse(json, allow_nan: true, create_additions: true)
      end
    end

    # Nested groups are members named <TARGET> LIMITS_GROUP <GROUP>. They have no limits
    # of their own so expand them into the items of the child group, unless cascade
    # is false in which case they're skipped. Children which aren't defined (yet) are
    # ignored and each group is only expanded once which also guards against cycles.
    #
    # @param seen [Set<Array(String, String, String)>] Items already added
    def self._expand_limits_group(key, groups, items, visited, seen, cascade = true)
      return if visited.include?(key)

      visited << key
      json = groups[key]
      return unless json

      JSON.parse(json, allow_nan: true, create_additions: true).each do |target_name, packet_name, item_name|
        if packet_name == LIMITS_GROUP_PACKET
          _expand_limits_group(limits_group_key(target_name, item_name), groups, items, visited, seen, cascade) if cascade
        # A Set rather than include? on the item list since groups can contain many thousands of items
        elsif seen.add?([target_name, packet_name, item_name])
          ((items[target_name] ||= {})[packet_name] ||= []) << item_name
        end
      end
    end

    # How long the set of active db_shards is cached. Every limits event is
    # written to every active db_shard, and looking them up reads and parses every
    # target, which is too slow to do per event when many items change state.
    # Only LIMITS_CHANGE events use the cache, so a target added on a new db_shard
    # gets them within this time. Decom microservices ignore LIMITS_CHANGE events,
    # and the events that change their limits always look up the current db_shards.
    ACTIVE_DB_SHARDS_CACHE_TIMEOUT = 10 # seconds
    @active_db_shards_cache = {}

    # Collect all unique target db_shards from TargetModel
    # @param use_cache [Boolean] Whether to return the cached db_shards if they haven't timed out.
    #   The db_shards are cached either way.
    def self._active_db_shards(scope:, use_cache: true)
      now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      cached = @active_db_shards_cache[scope]
      return cached[1] if use_cache and cached and now < cached[0]

      db_shards = DbShardResolver.active_db_shards(["#{scope}__openc3_targets"]).freeze
      @active_db_shards_cache[scope] = [now + ACTIVE_DB_SHARDS_CACHE_TIMEOUT, db_shards]
      db_shards
    end

    def self.clear_active_db_shards_cache
      @active_db_shards_cache = {}
    end

    # @param publish [Boolean] Whether to write the event to the limits events stream.
    #   When false only the store is updated, which a decom microservice uses while
    #   resyncing so the resync can't flood the stream it is recovering from.
    def self.write(event, scope:, publish: true)
      case event[:type]
      when :LIMITS_CHANGE
        # The current_limits hash keeps only the current limits state of items
        # It is used by the API to determine the overall limits state.
        # When the event originates from a stored packet in a non-PROCESS mode
        # (LOG or DISABLE), skip updating current_limits so that historical
        # data does not affect the real-time overall limits state or the
        # out_of_limits API response.
        unless event[:suppress_stored]
          field = "#{event[:target_name]}__#{event[:packet_name]}__#{event[:item_name]}"
          Store.hset("#{scope}__current_limits", field, event[:new_limits_state])
        end

      when :LIMITS_SETTINGS
        # Limits updated in limits_api.rb to avoid circular reference to TargetModel
        unless sets(scope: scope).has_key?(event[:limits_set])
          Store.hset("#{scope}__limits_sets", event[:limits_set], 'false')
        end

        field = "#{event[:target_name]}__#{event[:packet_name]}__#{event[:item_name]}"
        limits_settings = Store.hget("#{scope}__current_limits_settings", field)
        if limits_settings
          limits_settings = JSON.parse(limits_settings, allow_nan: true, create_additions: true)
        else
          limits_settings = {}
        end
        limits = {}
        limits['red_low'] = event[:red_low]
        limits['yellow_low'] = event[:yellow_low]
        limits['yellow_high'] = event[:yellow_high]
        limits['red_high'] = event[:red_high]
        limits['green_low'] = event[:green_low] if event[:green_low] && event[:green_high]
        limits['green_high'] = event[:green_high] if event[:green_low] && event[:green_high]
        limits_settings[event[:limits_set].to_s] = limits
        limits_settings['persistence_setting'] = event[:persistence] if event[:persistence]
        limits_settings['enabled'] = event[:enabled] if not event[:enabled].nil?
        Store.hset("#{scope}__current_limits_settings", field, JSON.generate(limits_settings, allow_nan: true))

      when :LIMITS_ENABLE_STATE
        field = "#{event[:target_name]}__#{event[:packet_name]}__#{event[:item_name]}"
        limits_settings = Store.hget("#{scope}__current_limits_settings", field)
        if limits_settings
          limits_settings = JSON.parse(limits_settings, allow_nan: true, create_additions: true)
        else
          limits_settings = {}
        end
        limits_settings['enabled'] = event[:enabled]
        Store.hset("#{scope}__current_limits_settings", field, JSON.generate(limits_settings, allow_nan: true))
        clear_disabled_current_limits([field], scope: scope) unless ConfigParser.handle_true_false_nil(event[:enabled])

      when :LIMITS_GROUP_ENABLE_STATE
        # Groups can contain many thousands of items so read and write the settings in bulk
        fields = []
        key = limits_group_event_key(event, scope: scope)
        cascade = limits_group_event_cascade?(event)
        # Only disabling with cascade false disables the group itself, so a group of
        # only nested groups can be disabled on its own. Otherwise the group, and with
        # cascade every group below it, follows its members again: with cascade they're
        # all changed too, and a later change to any member then shows in the group.
        group_keys = limits_group_keys(key, cascade: cascade, scope: scope)
        unless group_keys.empty?
          if !cascade and !event[:enabled]
            Store.hset("#{scope}__limits_group_settings", key, JSON.generate({ 'enabled' => false }, allow_nan: true))
          else
            Store.hdel("#{scope}__limits_group_settings", *group_keys)
          end
        end
        (limits_group_items(key, cascade: cascade, scope: scope) || {}).each do |target_name, packets|
          packets.each do |packet_name, item_names|
            item_names.each { |item_name| fields << "#{target_name}__#{packet_name}__#{item_name}" }
          end
        end
        unless fields.empty?
          all_settings = Store.hmget("#{scope}__current_limits_settings", *fields)
          updates = {}
          fields.each_with_index do |field, index|
            limits_settings = all_settings[index]
            if limits_settings
              limits_settings = JSON.parse(limits_settings, allow_nan: true, create_additions: true)
            else
              limits_settings = {}
            end
            limits_settings['enabled'] = event[:enabled]
            updates[field] = JSON.generate(limits_settings, allow_nan: true)
          end
          Store.hmset("#{scope}__current_limits_settings", *updates.flatten)
          clear_disabled_current_limits(fields, scope: scope) unless ConfigParser.handle_true_false_nil(event[:enabled])
        end

      when :LIMITS_STATE_COLOR
        # Persist the state color so it survives a decom microservice restart (applied by sync_system)
        field = "#{event[:target_name]}__#{event[:packet_name]}__#{event[:item_name]}"
        limits_settings = Store.hget("#{scope}__current_limits_settings", field)
        if limits_settings
          limits_settings = JSON.parse(limits_settings, allow_nan: true, create_additions: true)
        else
          limits_settings = {}
        end
        limits_settings['state_colors'] ||= {}
        # A cleared color is saved as nil (not "") so sync_system clears it
        limits_settings['state_colors'][event[:state_name].to_s] = event[:color]&.to_s
        Store.hset("#{scope}__current_limits_settings", field, JSON.generate(limits_settings, allow_nan: true))

      when :LIMITS_SET
        sets = sets(scope: scope)
        raise "Limits set '#{event[:set]}' does not exist" unless sets.key?(event[:set])

        # Set all existing sets to "false"
        sets = sets.transform_values! { |_key, _value| "false" }
        sets[event[:set]] = "true" # Enable the requested set
        Store.hmset("#{scope}__limits_sets", *sets)
      else
        raise "Invalid limits event type '#{event[:type]}'"
      end

      return unless publish

      # Write to all active db_shards so each decom microservice can read limits events inline.
      # Only LIMITS_CHANGE events are frequent enough to need the cache. The rest change
      # decom limits so they must reach a decom on a db_shard that was just added.
      msg_hash = { event: JSON.generate(event, allow_nan: true) }
      _active_db_shards(scope: scope, use_cache: event[:type] == :LIMITS_CHANGE).each do |db_shard|
        Topic.write_topic("#{scope}__openc3_limits_events", msg_hash, '*', 1000, db_shard: db_shard)
      end
    end

    # Remove the JSON encoding to return hashes directly
    def self.read(offset = nil, count: 100, scope:)
      final_result = []
      topic = "#{scope}__openc3_limits_events"
      if offset
        result = Topic.read_topics([topic], [offset], nil, count)
        if not result.empty?
          # result is a hash with the topic key followed by an array of results
          # This returns just the array of arrays [[offset, hash], [offset, hash], ...]
          final_result = result[topic]
        end
      else
        result = Topic.get_newest_message(topic)
        final_result = [result] if result
      end
      parsed_result = []
      final_result.each do |offset, hash|
        parsed_result << [offset, JSON.parse(hash['event'], allow_nan: true, create_additions: true)]
      end
      return parsed_result
    end

    def self.out_of_limits(scope:)
      out_of_limits = []
      limits = Store.hgetall("#{scope}__current_limits")
      limits.each do |item, limits_state|
        if %w(RED RED_HIGH RED_LOW YELLOW YELLOW_HIGH YELLOW_LOW).include?(limits_state)
          target_name, packet_name, item_name = item.split('__')
          out_of_limits << [target_name, packet_name, item_name, limits_state]
        end
      end
      out_of_limits
    end

    # Returns all the limits sets as keys with the value 'true' or 'false'
    # where only the active set is 'true'
    #
    # @return [Hash{String => String}] Set name followed by 'true' if enabled else 'false'
    def self.sets(scope:)
      Store.hgetall("#{scope}__limits_sets")
    end

    def self.current_set(scope:)
      sets(scope: scope).key('true') || "DEFAULT"
    end

    # Cleanups up the current_limits and current_limits_settings keys for
    # a target or target/packet combination
    def self.delete(target_name, packet_name = nil, scope:)
      limits = Store.hgetall("#{scope}__current_limits")
      limits.each do |item, _limits_state|
        if packet_name
          if item =~ /^#{target_name}__#{packet_name}__/
            Store.hdel("#{scope}__current_limits", item)
          end
        else
          if item =~ /^#{target_name}__/
            Store.hdel("#{scope}__current_limits", item)
          end
        end
      end

      limits_settings = Store.hgetall("#{scope}__current_limits_settings")
      limits_settings.each do |item, _limits_settings|
        if packet_name
          if item =~ /^#{target_name}__#{packet_name}__/
            Store.hdel("#{scope}__current_limits_settings", item)
          end
        else
          if item =~ /^#{target_name}__/
            Store.hdel("#{scope}__current_limits_settings", item)
          end
        end
      end

      # Removing the target removes its groups so a reinstalled target, or a new
      # group with the same name, doesn't start disabled
      unless packet_name
        groups = Store.hkeys("#{scope}__limits_group_settings").select { |group| group.start_with?("#{target_name}__") }
        Store.hdel("#{scope}__limits_group_settings", *groups) unless groups.empty?
      end
    end

    # Removes a limits set from the limits_sets hash and from the
    # current_limits_settings of every item. Note that the set is not removed
    # from the TargetModel packet definitions; that is cleaned up on the next
    # plugin install. Running microservices will continue to hold the set in
    # memory until they restart and resync from current_limits_settings.
    def self.delete_set(set_name, scope:)
      set_name = set_name.to_s
      limits_settings = Store.hgetall("#{scope}__current_limits_settings")
      # Collect all changed items and write them back in a single hmset to
      # avoid a Redis round trip per item (this hash can be large)
      updates = {}
      limits_settings.each do |item, settings|
        settings = JSON.parse(settings, allow_nan: true, create_additions: true)
        if settings.key?(set_name)
          settings.delete(set_name)
          updates[item] = JSON.generate(settings, allow_nan: true)
        end
      end
      Store.hmset("#{scope}__current_limits_settings", *updates.flatten) unless updates.empty?
      Store.hdel("#{scope}__limits_sets", set_name)
    end

    # Returns true if limits events written after previous_id were trimmed from the
    # stream before they were read. The stream keeps ~1000 entries so a flood of
    # LIMITS_CHANGE events can trim events a slow reader hasn't processed yet.
    # Stream IDs always increase, so if the oldest remaining entry is newer than the
    # last entry read, the entries in between are gone. This can also report a gap
    # when only previous_id itself was trimmed, which just causes an extra resync.
    def self.events_trimmed?(previous_id, scope:, db_shard: 0)
      # 0-0 means the stream was empty when the reader started
      return false if previous_id.nil? or previous_id == '0-0'
      oldest_id = Topic.get_oldest_message("#{scope}__openc3_limits_events", db_shard: db_shard)&.first
      return false unless oldest_id
      (oldest_id.split('-').map(&:to_i) <=> previous_id.split('-').map(&:to_i)) > 0
    end

    # Reload all limits state from the store, used to recover from missed limits events
    # @param telemetry [Hash] Packets by target to update, default all in System
    def self.resync_system(scope:, telemetry: nil)
      System.limits_set = current_set(scope: scope)
      sync_system(scope: scope, telemetry: telemetry)
    end

    # Update the local System based on overall state
    # @param telemetry [Hash] Packets by target to update, default all in System.
    #   Decom microservices sharing a process pass just their own targets because
    #   disabling limits calls the target's limits change callback every time.
    def self.sync_system(scope:, telemetry: nil)
      all_limits_settings = Store.hgetall("#{scope}__current_limits_settings")
      telemetry ||= System.telemetry.all
      disabled_fields = []
      all_limits_settings.each do |item, limits_settings|
        target_name, packet_name, item_name = item.split('__')
        target = telemetry[target_name]
        if target
          packet = target[packet_name]
          if packet
            limits_settings = JSON.parse(limits_settings, allow_nan: true, create_additions: true)
            enabled = limits_settings['enabled']
            persistence = limits_settings['persistence_setting']
            # Items with change limits (SEQUENCE, CHANGE, STATIC) don't have numeric limits. Saved
            # numeric settings can be left over from before the item definition changed.
            packet_item = packet.items[item_name]
            change_type = packet_item&.limits&.change_type
            limits_settings.each do |limits_set, settings|
              next unless Hash === settings
              if limits_set == 'state_colors'
                settings.each do |state_name, color|
                  # Earlier versions saved a cleared color as "" so treat it as cleared
                  color = nil if color.to_s.empty?
                  System.limits.set_state_color(target_name, packet_name, item_name, state_name, color)
                end
                next
              end
              if change_type
                Logger.warn("Ignoring saved #{limits_set} limits settings for #{target_name} #{packet_name} #{item_name} which has #{change_type} limits")
                next
              end
              if packet_item&.limits_custom&.key?(limits_set.to_s.upcase.intern)
                Logger.warn("Ignoring saved #{limits_set} limits settings for #{target_name} #{packet_name} #{item_name} which has custom limits")
                # Persistence belongs to the item rather than the limits set so it still applies
                packet_item.limits.persistence_setting = Integer(persistence) if persistence
                next
              end
              System.limits.set(target_name, packet_name, item_name, settings['red_low'], settings['yellow_low'], settings['yellow_high'], settings['red_high'], settings['green_low'], settings['green_high'], limits_set.to_s.intern, persistence, enabled)
            end
            if not enabled.nil?
              if enabled
                System.limits.enable(target_name, packet_name, item_name)
              else
                System.limits.disable(target_name, packet_name, item_name)
                disabled_fields << item
              end
            end
          end
        end
      end
      clear_disabled_current_limits(disabled_fields, scope: scope)
    end

    # Clear any limits state left in current_limits for disabled items in one pass.
    # Disabling an item only publishes a LIMITS_CHANGE (which clears its state) when
    # the decom microservice has a local state for it. After a decom restart the local
    # state is nil until the next packet, while current_limits can still hold the state
    # from before the restart. An item disabled while the decom wasn't running is the same.
    def self.clear_disabled_current_limits(fields, scope:)
      return if fields.empty?

      states = Store.hmget("#{scope}__current_limits", *fields)
      updates = []
      fields.each_with_index do |field, index|
        updates.push(field, '') if states[index] and !states[index].empty?
      end
      Store.hmset("#{scope}__current_limits", *updates) unless updates.empty?
    end

    # Process a single limits event hash and update the local System accordingly.
    # Called inline by DecomMicroservice when reading from the limits events topic.
    def self.process_event(event, scope:, telemetry: nil)
      telemetry ||= System.telemetry.all
      case event['type']
      when 'LIMITS_CHANGE'
        # Ignore
      when 'LIMITS_SETTINGS'
        target_name = event['target_name']
        packet_name = event['packet_name']
        item_name = event['item_name']
        target = telemetry[target_name]
        if target
          packet = target[packet_name]
          if packet
            enabled = ConfigParser.handle_true_false_nil(event['enabled'])
            persistence = event['persistence']
            System.limits.set(target_name, packet_name, item_name,
                event['red_low'], event['yellow_low'], event['yellow_high'], event['red_high'],
                event['green_low'], event['green_high'], event['limits_set'], persistence, enabled)
          end
        end

      when 'LIMITS_ENABLE_STATE'
        target_name = event['target_name']
        packet_name = event['packet_name']
        item_name = event['item_name']
        target = telemetry[target_name]
        if target
          packet = target[packet_name]
          if packet
            enabled = ConfigParser.handle_true_false_nil(event['enabled'])
            if enabled
              System.limits.enable(target_name, packet_name, item_name)
            else
              System.limits.disable(target_name, packet_name, item_name)
            end
          end
        end

      when 'LIMITS_GROUP_ENABLE_STATE'
        enabled = ConfigParser.handle_true_false_nil(event['enabled'])
        key = limits_group_event_key(event, scope: scope)
        (limits_group_items(key, cascade: limits_group_event_cascade?(event), scope: scope) || {}).each do |target_name, packets|
          target = telemetry[target_name]
          next unless target

          packets.each do |packet_name, item_names|
            packet = target[packet_name]
            next unless packet

            item_names.each do |item_name|
              next unless packet.items[item_name]

              # The stream offset has already advanced past this event so isolate
              # failures to a single item rather than skipping the rest of the group
              begin
                if enabled
                  System.limits.enable(target_name, packet_name, item_name)
                else
                  System.limits.disable(target_name, packet_name, item_name)
                end
              rescue => e
                Logger.error("Error #{enabled ? 'enabling' : 'disabling'} limits for #{target_name} #{packet_name} #{item_name}: #{e.formatted}")
              end
            end
          end
        end

      when 'LIMITS_STATE_COLOR'
        target_name = event['target_name']
        packet_name = event['packet_name']
        item_name = event['item_name']
        target = telemetry[target_name]
        if target
          packet = target[packet_name]
          if packet
            System.limits.set_state_color(target_name, packet_name, item_name, event['state_name'], event['color'])
          end
        end

      when 'LIMITS_SET'
        # Read the current set rather than the event's set. Decoms sharing a process
        # share System.limits_set, so a decom still catching up on old events must
        # not switch the others back to an obsolete set.
        System.limits_set = current_set(scope: scope)
        # Items don't have to define every limits set (not even DEFAULT) so clear
        # the state of items left without limits rather than wait for their next packet.
        # Custom limits history is reset based on this event's set. These packets
        # belong only to this decom, which handles the events in order, so a set
        # that was left and became current again before this decom caught up
        # still loses its history.
        changed_to = event['set'] || System.limits_set
        telemetry.each do |_target_name, packets|
          packets.each do |_packet_name, packet|
            packet.clear_limits_states_without_set(System.limits_set, changed_to: changed_to)
          end
        end
      end
    end

    # Update the local system based on limits events (standalone read loop).
    # Still available for non-decom consumers that need to sync limits.
    def self.sync_system_thread_body(scope:, block_ms: nil)
      telemetry = System.telemetry.all
      topics = ["#{scope}__openc3_limits_events"]
      Topic.read_topics(topics, nil, block_ms) do |_topic, _msg_id, event, _redis|
        event = JSON.parse(event['event'], allow_nan: true, create_additions: true)
        process_event(event, scope: scope, telemetry: telemetry)
      end
    end
  end
end
