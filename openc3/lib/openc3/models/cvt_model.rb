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
require 'openc3/utilities/store_queued'
require 'openc3/utilities/questdb_client'
# require 'openc3/models/target_model' # Circular require

module OpenC3
  class CvtModel
    @@packet_cache = {}
    @@override_cache = {}

    VALUE_TYPES = [:RAW, :CONVERTED, :FORMATTED]
    def self.build_json_from_packet(packet, include_limits_states: true)
      packet.decom(include_limits_states: include_limits_states)
    end

    # Get a Store instance routed to the correct db_shard for a target
    def self.store_for_target(target_name, scope:)
      Store.instance(db_shard: Store.db_shard_for_target(target_name, scope: scope))
    end

    # Get a StoreQueued instance routed to the correct db_shard for a target
    def self.store_queued_for_target(target_name, scope:)
      StoreQueued.instance(db_shard: Store.db_shard_for_target(target_name, scope: scope))
    end

    # Delete the current value table for a target
    def self.del(target_name:, packet_name:, scope: $openc3_scope)
      key = "#{scope}__tlm__#{target_name}"
      tgt_pkt_key = key + "__#{packet_name}"
      @@packet_cache[tgt_pkt_key] = nil
      store_for_target(target_name, scope: scope).hdel(key, packet_name)
    end

    # Set the current value table for a target, packet
    def self.set(hash, target_name:, packet_name:, queued: false, scope: $openc3_scope)
      packet_json = JSON.generate(hash.as_json, allow_nan: true)
      key = "#{scope}__tlm__#{target_name}"
      tgt_pkt_key = key + "__#{packet_name}"
      @@packet_cache[tgt_pkt_key] = [Time.now, hash]
      if queued
        store_queued_for_target(target_name, scope: scope).hset(key, packet_name, packet_json)
      else
        store_for_target(target_name, scope: scope).hset(key, packet_name, packet_json)
      end
    end

    # Set the current value table with pre-serialized JSON (avoids double as_json call)
    # @param packet_json [String] Pre-serialized JSON string
    # @param hash [Hash] The JSON-safe hash (already had as_json called)
    def self.set_json(packet_json, hash, target_name:, packet_name:, queued: false, scope: $openc3_scope)
      key = "#{scope}__tlm__#{target_name}"
      tgt_pkt_key = key + "__#{packet_name}"
      @@packet_cache[tgt_pkt_key] = [Time.now, hash]
      if queued
        store_queued_for_target(target_name, scope: scope).hset(key, packet_name, packet_json)
      else
        store_for_target(target_name, scope: scope).hset(key, packet_name, packet_json)
      end
    end

    # Get the hash for packet in the CVT
    # Note: Does not apply overrides
    def self.get(target_name:, packet_name:, cache_timeout: nil, scope: $openc3_scope)
      key = "#{scope}__tlm__#{target_name}"
      tgt_pkt_key = key + "__#{packet_name}"
      now = Time.now
      if cache_timeout
        cache_time, hash = @@packet_cache[tgt_pkt_key]
        return hash if hash and (now - cache_time) < cache_timeout
      end
      packet = store_for_target(target_name, scope: scope).hget(key, packet_name)
      raise "Packet '#{target_name} #{packet_name}' has no current values in CVT" unless packet
      hash = JSON.parse(packet, allow_nan: true, create_additions: true)
      @@packet_cache[tgt_pkt_key] = [now, hash]
      hash
    end

    # Set an item in the current value table
    def self.set_item(target_name, packet_name, item_name, value, type:, queued: false, scope: $openc3_scope)
      hash = get(target_name: target_name, packet_name: packet_name, cache_timeout: nil, scope: scope)
      case type
      when :FORMATTED, :WITH_UNITS
        hash["#{item_name}__F"] = value.to_s # FORMATTED should always be a string
      when :CONVERTED
        hash["#{item_name}__C"] = value
      when :RAW
        hash[item_name] = value
      when :ALL
        hash["#{item_name}__F"] = value.to_s # FORMATTED should always be a string
        hash["#{item_name}__C"] = value
        hash[item_name] = value
      else
        raise "Unknown type '#{type}' for #{target_name} #{packet_name} #{item_name} (set_item)"
      end
      set(hash, target_name: target_name, packet_name: packet_name, queued: queued, scope: scope)
    end

    # Get an item from the current value table
    def self.get_item(target_name, packet_name, item_name, type:, cache_timeout: nil, scope: $openc3_scope)
      result, types = self._handle_item_override(target_name, packet_name, item_name, type: type, cache_timeout: cache_timeout, scope: scope)
      return result if result
      hash = get(target_name: target_name, packet_name: packet_name, cache_timeout: cache_timeout, scope: scope)
      hash.values_at(*types).each do |cvt_value|
        if cvt_value
          if type == :FORMATTED or type == :WITH_UNITS
            return cvt_value.to_s
          end
          return cvt_value
        end
      end
      # RECEIVED_COUNT is a special case where it is 0 if it doesn't exist
      # This allows scripts to check against the value to see if the packet was ever received
      if item_name == "RECEIVED_COUNT"
        return 0
      else
        return nil
      end
    end

    def self.tsdb_lookup(items, start_time:, end_time: nil, scope: $openc3_scope, flatten: true)
      QuestDBClient.tsdb_lookup(items, start_time: start_time, end_time: end_time, scope: scope, flatten: flatten)
    end

    # Return the [target_name, packet_name] telemetry packets which have a TSDB table
    def self.tsdb_packets_with_tables(packets, scope: $openc3_scope)
      QuestDBClient.tlm_packets_with_tables(packets, scope: scope)
    end

    # Return all item values and limit state from the CVT
    #
    # @param items [Array<String>] Items to return. Must be formatted as TGT__PKT__ITEM__TYPE
    # @param stale_time [Integer] Time in seconds from Time.now that value will be marked stale
    # @param packets [Hash{String => Hash{String => Hash}}] Packet hashes already read in this
    #   request, keyed by target name then packet name, which are used rather than read again
    # @return [Array] Array of values
    def self.get_tlm_values(items, stale_time: 30, cache_timeout: nil, start_time: nil, end_time: nil, scope: $openc3_scope, packets: nil)
      now = Time.now
      results = []
      lookups = []
      packet_lookup = {}
      overrides = {}

      # If a start_time is passed we're doing a QuestDB lookup and directly return the results
      # TODO: This currently does NOT support the override values
      if start_time
        return tsdb_lookup(items, start_time: start_time, end_time: end_time, scope: scope)
      end

      # First generate a lookup hash of all the items represented so we can query the CVT
      items.each { |item| _parse_item(now, lookups, overrides, item, cache_timeout: cache_timeout, scope: scope) }

      now = now.to_f
      lookups.each do |target_packet_key, target_name, packet_name, value_keys|
        if target_packet_key.nil?
          results << [nil, nil]
          next
        end
        unless packet_lookup[target_packet_key]
          hash = packets&.dig(target_name, packet_name)
          hash ||= get(target_name: target_name, packet_name: packet_name, cache_timeout: cache_timeout, scope: scope)
          packet_lookup[target_packet_key] = hash
        end
        hash = packet_lookup[target_packet_key]
        item_result = []
        if value_keys.is_a?(Hash) # Set in _parse_item to indicate override
          item_result[0] = value_keys['value']
        else
          value_keys.each do |key|
            item_result[0] = hash[key]
            break if item_result[0] # We want the first value
          end
          # If we were able to find a value, try to get the limits state
          if item_result[0]
            # LIMITS_GROUP packets are only published when a value changes so their
            # age says nothing about whether they are current. Never mark them stale.
            if packet_name != 'LIMITS_GROUP' and now - hash['RECEIVED_TIMESECONDS'] > stale_time
              item_result[1] = :STALE
            else
              # The last key is simply the name (RAW) so we can append __L
              # If there is no limits then it returns nil which is acceptable
              item_result[1] = hash["#{value_keys[-1]}__L"]
              item_result[1] = item_result[1].intern if item_result[1] # Convert to symbol
            end
          else
            # We didn't find a value but the packet hash contains the key so the item exists
            # Thus set the result to nil so it comes back like a normal item
            if hash.key?(value_keys[-1])
              item_result[1] = nil
            else
              item_result[0] = nil
              item_result[1] = nil
            end
          end
        end
        results << item_result
      end
      results
    end

    # Return all the overrides
    # Note: Does not use cache to benefit from hgetall
    def self.overrides(scope: $openc3_scope)
      overrides = []
      TargetModel.names(scope: scope).each do |target_name|
        all = store_for_target(target_name, scope: scope).hgetall("#{scope}__override__#{target_name}")
        next if all.nil? or all.empty?
        all.each do |packet_name, hash|
          items = JSON.parse(hash, allow_nan: true, create_additions: true)
          items.each do |key, value|
            item = {}
            item['target_name'] = target_name
            item['packet_name'] = packet_name
            item_name, value_type_key = key.split('__')
            item['item_name'] = item_name
            case value_type_key
            when 'F', 'U'
              item['value_type'] = 'FORMATTED'
            when 'C'
              item['value_type'] = 'CONVERTED'
            else
              item['value_type'] = 'RAW'
            end
            item['value'] = value
            overrides << item
          end
        end
      end
      overrides
    end

    # Override a current value table item such that it always returns the same value
    # for the given type
    def self.override(target_name, packet_name, item_name, value, type: :ALL, scope: $openc3_scope)
      hash = store_for_target(target_name, scope: scope).hget("#{scope}__override__#{target_name}", packet_name)
      hash = JSON.parse(hash, allow_nan: true, create_additions: true) if hash
      hash ||= {} # In case the above didn't create anything
      case type
      when :ALL
        hash[item_name] = value
        hash["#{item_name}__C"] = value
        hash["#{item_name}__F"] = value.to_s
      when :RAW
        hash[item_name] = value
      when :CONVERTED
        hash["#{item_name}__C"] = value
      when :FORMATTED, :WITH_UNITS
        hash["#{item_name}__F"] = value.to_s # Always a String
      else
        raise "Unknown type '#{type}' for #{target_name} #{packet_name} #{item_name} (override)"
      end

      tgt_pkt_key = "#{scope}__tlm__#{target_name}__#{packet_name}"
      @@override_cache[tgt_pkt_key] = [Time.now, hash]
      store_for_target(target_name, scope: scope).hset("#{scope}__override__#{target_name}", packet_name, JSON.generate(hash.as_json, allow_nan: true))
    end

    # Normalize a current value table item such that it returns the actual value
    def self.normalize(target_name, packet_name, item_name, type: :ALL, scope: $openc3_scope)
      hash = store_for_target(target_name, scope: scope).hget("#{scope}__override__#{target_name}", packet_name)
      hash = JSON.parse(hash, allow_nan: true, create_additions: true) if hash
      hash ||= {} # In case the above didn't create anything
      case type
      when :ALL
        hash.delete(item_name)
        hash.delete("#{item_name}__C")
        hash.delete("#{item_name}__F")
      when :RAW
        hash.delete(item_name)
      when :CONVERTED
        hash.delete("#{item_name}__C")
      when :FORMATTED, :WITH_UNITS
        hash.delete("#{item_name}__F")
      else
        raise "Unknown type '#{type}' for #{target_name} #{packet_name} #{item_name} (normalize)"
      end

      tgt_pkt_key = "#{scope}__tlm__#{target_name}__#{packet_name}"
      store = store_for_target(target_name, scope: scope)
      if hash.empty?
        @@override_cache.delete(tgt_pkt_key)
        store.hdel("#{scope}__override__#{target_name}", packet_name)
      else
        @@override_cache[tgt_pkt_key] = [Time.now, hash]
        store.hset("#{scope}__override__#{target_name}", packet_name, JSON.generate(hash.as_json, allow_nan: true))
      end
    end

    def self.determine_latest_packet_for_item(target_name, item_name, cache_timeout: nil, scope: $openc3_scope)
      determine_latest_packets_for_items(target_name, [item_name], cache_timeout: cache_timeout, scope: scope)[item_name]
    end

    # Resolve LATEST for many items of one target at once. An item name can be in
    # many packets, so this reads each candidate packet once rather than once per item.
    #
    # @param packets [Hash] Optional hash which is filled with the packet hashes read,
    #   keyed by packet name, so the caller can look up values without reading them again
    # @return [Hash{String => String}] Packet name of the latest packet keyed by item name
    def self.determine_latest_packets_for_items(target_name, item_names, cache_timeout: nil, scope: $openc3_scope, packets: {})
      item_map = TargetModel.get_item_to_packet_map(target_name, scope: scope)
      candidates = {}
      item_names.each do |item_name|
        next if candidates[item_name]

        packet_names = item_map[item_name]
        raise "Item '#{target_name} LATEST #{item_name}' does not exist for scope: #{scope}" unless packet_names

        candidates[item_name] = packet_names
      end
      get_packets(target_name, candidates.values.flatten.uniq, cache_timeout: cache_timeout, scope: scope, packets: packets)

      latest_packets = {}
      candidates.each do |item_name, packet_names|
        latest = -1
        latest_packet_name = nil
        packet_names.each do |packet_name|
          time = packets[packet_name]['PACKET_TIMESECONDS']
          if time && time > latest
            latest = time
            latest_packet_name = packet_name
          end
        end
        # Return the first packet name if no packets have been received
        latest_packets[item_name] = latest_packet_name || packet_names[0]
      end
      latest_packets
    end

    # Get the hashes for several packets of one target in the CVT with a single
    # read. Like get, raises if a packet has no current values.
    #
    # @param packets [Hash] Filled with the packet hashes keyed by packet name.
    #   Packets already in it aren't read again.
    # @return [Hash{String => Hash}] packets
    def self.get_packets(target_name, packet_names, cache_timeout: nil, scope: $openc3_scope, packets: {})
      key = "#{scope}__tlm__#{target_name}"
      now = Time.now
      to_read = []
      packet_names.each do |packet_name|
        next if packets[packet_name]

        if cache_timeout
          cache_time, hash = @@packet_cache["#{key}__#{packet_name}"]
          if hash and (now - cache_time) < cache_timeout
            packets[packet_name] = hash
            next
          end
        end
        to_read << packet_name
      end
      return packets if to_read.empty?

      jsons = store_for_target(target_name, scope: scope).hmget(key, *to_read)
      to_read.zip(jsons).each do |packet_name, json|
        raise "Packet '#{target_name} #{packet_name}' has no current values in CVT" unless json

        hash = JSON.parse(json, allow_nan: true, create_additions: true)
        @@packet_cache["#{key}__#{packet_name}"] = [now, hash]
        packets[packet_name] = hash
      end
      packets
    end

    # PRIVATE METHODS

    def self._handle_item_override(target_name, packet_name, item_name, type:, cache_timeout:, scope: $openc3_scope)
      override_key = item_name
      types = []
      case type
      when :FORMATTED, :WITH_UNITS
        types = ["#{item_name}__F", "#{item_name}__C", item_name]
        override_key = "#{item_name}__F"
      when :CONVERTED
        types = ["#{item_name}__C", item_name]
        override_key = "#{item_name}__C"
      when :RAW
        types = [item_name]
      else
        raise "Unknown type '#{type}' for #{target_name} #{packet_name} #{item_name} (get_item)"
      end

      tgt_pkt_key = "#{scope}__tlm__#{target_name}__#{packet_name}"
      overrides = _get_overrides(Time.now, tgt_pkt_key, {}, target_name, packet_name, cache_timeout: cache_timeout, scope: scope)
      result = overrides[override_key]
      return result, types if result
      return nil, types
    end

    def self._get_overrides(now, tgt_pkt_key, overrides, target_name, packet_name, cache_timeout:, scope:)
      if cache_timeout
        cache_time, hash = @@override_cache[tgt_pkt_key]
        if hash and (now - cache_time) < cache_timeout
          overrides[tgt_pkt_key] = hash
          return hash
        end
      end
      override_data = store_for_target(target_name, scope: scope).hget("#{scope}__override__#{target_name}", packet_name)
      if override_data
        hash = JSON.parse(override_data, allow_nan: true, create_additions: true)
        overrides[tgt_pkt_key] = hash
      else
        hash = {}
        overrides[tgt_pkt_key] = {}
      end
      @@override_cache[tgt_pkt_key] = [now, hash] # always update
      return hash
    end

    # parse item and update lookups with packet_name and target_name and keys
    # return an ordered array of hash with keys
    def self._parse_item(now, lookups, overrides, item, cache_timeout:, scope:)
      target_name, packet_name, item_name, value_type = item
      # They will all be nil when item is a nil value
      if item_name.nil?
        lookups << nil
        return
      end

      # We build lookup keys by including all the less formatted types to gracefully degrade lookups
      # This allows the user to specify FORMATTED and if there is no conversions it will simply return the RAW value
      case value_type.to_s
      when 'RAW'
        keys = [item_name]
      when 'CONVERTED'
        keys = ["#{item_name}__C", item_name]
      when 'FORMATTED', 'WITH_UNITS'
        keys = ["#{item_name}__F", "#{item_name}__C", item_name]
      else
        raise "Unknown value type '#{value_type}'"
      end

      # Check the overrides cache for this target / packet
      tgt_pkt_key = "#{scope}__tlm__#{target_name}__#{packet_name}"
      _get_overrides(now, tgt_pkt_key, overrides, target_name, packet_name, cache_timeout: cache_timeout, scope: scope) unless overrides[tgt_pkt_key]

      # Set the result as a Hash to distinguish it from the key array and from an overridden Array value
      value = overrides[tgt_pkt_key][keys[0]]
      keys = {'value' => value} if value

      lookups << [tgt_pkt_key, target_name, packet_name, keys]
    end
  end
end
