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

require 'openc3/api/target_api'
require 'openc3/models/cvt_model'
require 'openc3/packets/packet_item'
require 'openc3/packets/packet_item_limits'
require 'openc3/utilities/limits_rollup'

module OpenC3
  module Api
    WHITELIST ||= []
    WHITELIST.concat([
                       'get_out_of_limits',
                       'get_overall_limits_state',
                       'limits_enabled?',
                       'limits_enabled', # Python scripts call this alias since Python method names can't end in ?
                       'enable_limits',
                       'disable_limits',
                       'get_limits',
                       'set_limits',
                       'set_state_color',
                       'get_limits_groups',
                       'enable_limits_group',
                       'disable_limits_group',
                       'get_limits_sets',
                       'set_limits_set',
                       'get_limits_set',
                       'delete_limits_set',
                       'get_limits_events',
                     ])

    # Return an array of arrays indicating all items in the packet that are out of limits
    #   [[target name, packet name, item name, item limits state], ...]
    #
    # @return [Array<Array<String, String, String, String>>]
    def get_out_of_limits(manual: false, scope: $openc3_scope, token: $openc3_token)
      authorize(permission: 'tlm', manual: manual, scope: scope, token: token)
      LimitsEventTopic.out_of_limits(scope: scope)
    end

    # Get the overall limits state which is the worse case of all limits items.
    # For example if any limits are YELLOW_LOW or YELLOW_HIGH then the overall limits state is YELLOW.
    # If a single limit item then turns RED_HIGH the overall limits state is RED.
    #
    # @param ignored_items [Array<Array<String, String, String|nil>>] Array of [TGT, PKT, ITEM] strings
    #   to ignore when determining overall state. Note, ITEM can be nil to indicate to ignore entire packet.
    # @return [String] The overall limits state for the system, one of 'GREEN', 'YELLOW', 'RED'
    def get_overall_limits_state(ignored_items = nil, manual: false, scope: $openc3_scope, token: $openc3_token)
      # We only need to check out of limits items so call get_out_of_limits() which authorizes
      out_of_limits = get_out_of_limits(scope: scope, token: token)

      # Build easily matchable ignore list without modifying the caller's list
      if ignored_items
        ignored_items = ignored_items.map do |item|
          raise "Invalid ignored item: #{item}. Must be [TGT, PKT, ITEM] where ITEM can be nil." if item.length != 3

          item.join('__')
        end
      else
        ignored_items = []
      end

      states = []
      out_of_limits.each do |target_name, packet_name, item_name, limits_state|
        # Ignore this item if we match one of the ignored items. A key ending in __
        # has no item so it matches every item in the packet, otherwise the item must
        # match exactly so ignoring TEMP1 does not also ignore TEMP10.
        full_name = "#{target_name}__#{packet_name}__#{item_name}"
        next if ignored_items.detect { |item| item.end_with?('__') ? full_name.start_with?(item) : full_name == item }

        states << limits_state
      end
      overall = LimitsRollup.worst(states)
      # The overall state has never been BLUE
      return (overall.nil? or overall == 'BLUE') ? 'GREEN' : overall
    end

    # Whether the limits are enabled for the given item
    #
    # Accepts two different calling styles:
    #   limits_enabled?("TGT PKT ITEM")
    #   limits_enabled?('TGT','PKT','ITEM')
    #
    # Favor the first syntax where possible as it is more succinct.
    #
    # @param args [String|Array<String>] See the description for calling style
    # @return [Boolean] Whether limits are enable for the item
    def limits_enabled?(*args, manual: false, scope: $openc3_scope, token: $openc3_token)
      target_name, packet_name, item_name = _tlm_process_args(args, 'limits_enabled?', scope: scope)
      authorize(permission: 'tlm', target_name: target_name, packet_name: packet_name, manual: manual, scope: scope, token: token)
      return TargetModel.packet_item(target_name, packet_name, item_name, scope: scope)['limits']['enabled'] ? true : false
    end
    alias limits_enabled limits_enabled?

    # Enable limits checking for a telemetry item
    #
    # Accepts two different calling styles:
    #   enable_limits("TGT PKT ITEM")
    #   enable_limits('TGT','PKT','ITEM')
    #
    # Favor the first syntax where possible as it is more succinct.
    #
    # @param args [String|Array<String>] See the description for calling style.
    #   A packet name of LATEST applies to every packet which contains the item.
    def enable_limits(*args, manual: false, scope: $openc3_scope, token: $openc3_token)
      target_name, packet_names, item_name = _tlm_process_args_all_packets(args, 'enable_limits', scope: scope)
      packet_names.each do |packet_name|
        authorize(permission: 'tlm_set', target_name: target_name, packet_name: packet_name, manual: manual, scope: scope, token: token)
      end
      packet_names.each do |packet_name|
        _set_limits_enabled(target_name, packet_name, item_name, true, scope: scope)
      end
    end

    # Disable limit checking for a telemetry item
    #
    # Accepts two different calling styles:
    #   disable_limits("TGT PKT ITEM")
    #   disable_limits('TGT','PKT','ITEM')
    #
    # Favor the first syntax where possible as it is more succinct.
    #
    # @param args [String|Array<String>] See the description for calling style.
    #   A packet name of LATEST applies to every packet which contains the item.
    def disable_limits(*args, manual: false, scope: $openc3_scope, token: $openc3_token)
      target_name, packet_names, item_name = _tlm_process_args_all_packets(args, 'disable_limits', scope: scope)
      packet_names.each do |packet_name|
        authorize(permission: 'tlm_set', target_name: target_name, packet_name: packet_name, manual: manual, scope: scope, token: token)
      end
      packet_names.each do |packet_name|
        _set_limits_enabled(target_name, packet_name, item_name, false, scope: scope)
      end
    end

    # Get a Hash of all the limits sets defined for an item. Hash keys are the limit
    # set name in uppercase (DEFAULT is optional) and the value is an array
    # of limit values: red low, yellow low, yellow high, red high, <green low, green high>.
    # Green low and green high are optional. A red or yellow limit is nil if it isn't defined.
    #
    # For example: {'DEFAULT' => [-80, -70, 60, 80, -20, 20],
    #               'TVAC' => [-25, -10, 50, 55] }
    #
    # @return [Hash{String => Array<Number, Number, Number, Number, Number, Number>}]
    def get_limits(target_name, packet_name, item_name, cache_timeout: nil, manual: false, scope: $openc3_scope, token: $openc3_token)
      target_name = target_name.upcase
      packet_name = packet_name.upcase
      item_name = item_name.upcase
      # Resolve LATEST before authorizing so the real packet is authorized
      if packet_name == 'LATEST'
        packet_name = CvtModel.determine_latest_packet_for_item(target_name, item_name, cache_timeout: cache_timeout, scope: scope)
      end
      authorize(permission: 'tlm', target_name: target_name, packet_name: packet_name, manual: manual, scope: scope, token: token)
      limits = {}
      item = TargetModel.packet_item(target_name, packet_name, item_name, scope: scope)
      item['limits'].each do |key, vals|
        # Skip non-numeric limits such as SEQUENCE, CHANGE, or STATIC change limits
        next unless vals.is_a?(Hash) && vals.key?('red_low')

        limits[key] = [vals['red_low'], vals['yellow_low'], vals['yellow_high'], vals['red_high']]
        limits[key].concat([vals['green_low'], vals['green_high']]) if vals['green_low']
      end
      return limits
    end

    # Change the limits settings for a given item. By default, a new limits set called 'CUSTOM'
    # is created to avoid overriding existing limits. A packet name of LATEST
    # applies to every packet which contains the item. Each changed packet logs a message naming
    # every limit (red_low: 0.0, yellow_low: 1.0, ...) and writes the same text as the message
    # of a LIMITS_SETTINGS event.
    def set_limits(target_name, packet_name, item_name, red_low, yellow_low, yellow_high, red_high,
                   green_low = nil, green_high = nil, limits_set = 'CUSTOM', persistence = nil, enabled = true,
                   manual: false, scope: $openc3_scope, token: $openc3_token)
      target_name = target_name.upcase
      packet_name = packet_name.upcase
      item_name = item_name.upcase
      packet_names = (packet_name == 'LATEST') ? _tlm_packet_names(target_name, packet_name, item_name, scope: scope) : [packet_name]
      packet_names.each do |name|
        authorize(permission: 'tlm_set', target_name: target_name, packet_name: name, manual: manual, scope: scope, token: token)
      end
      begin
        PacketItemLimits.check_values(red_low, yellow_low, yellow_high, red_high, green_low, green_high)
      rescue ArgumentError => e
        raise e.message
      end
      # Validate every packet before changing any so an error doesn't leave a partial update.
      # TargetModel.packet returns a cached hash so it must not be modified until validated.
      items = packet_names.map do |name|
        packet = TargetModel.packet(target_name, name, scope: scope)
        item = packet['items'].find { |packet_item| packet_item['name'] == item_name }
        raise "Item '#{target_name} #{name} #{item_name}' does not exist while setting limits" unless item
        raise "Cannot set_limits on item without any limits" unless item['limits']

        default = item['limits']['DEFAULT']
        if default.is_a?(Hash) && default['change_type']
          raise "Cannot set_limits on item '#{target_name} #{name} #{item_name}' with #{default['change_type']} limits"
        end
        existing = item['limits'][limits_set.to_s.upcase]
        if existing.is_a?(Hash) && existing['custom']
          raise "Cannot set_limits on item '#{target_name} #{name} #{item_name}' with custom limits in #{limits_set}"
        end

        [name, packet, item]
      end
      items.each do |name, packet, item|
        item['limits']['persistence_setting'] = persistence if persistence
        item['limits']['enabled'] = enabled ? true : false
        limits = {}
        limits['red_low'] = red_low
        limits['yellow_low'] = yellow_low
        limits['yellow_high'] = yellow_high
        limits['red_high'] = red_high
        limits['green_low'] = green_low if green_low && green_high
        limits['green_high'] = green_high if green_low && green_high
        item['limits'][limits_set] = limits

        message = "Setting '#{target_name} #{name} #{item_name}' limits to red_low: #{red_low.inspect}, " \
                  "yellow_low: #{yellow_low.inspect}, yellow_high: #{yellow_high.inspect}, red_high: #{red_high.inspect}"
        message << ", green_low: #{green_low}, green_high: #{green_high}" if green_low && green_high
        message << " in set #{limits_set} with persistence #{persistence} as enabled #{enabled}"
        Logger.info(message, scope: scope)

        TargetModel.set_packet(target_name, name, packet, scope: scope)

        event = { type: :LIMITS_SETTINGS, target_name: target_name, packet_name: name,
                  item_name: item_name, red_low: red_low, yellow_low: yellow_low, yellow_high: yellow_high, red_high: red_high,
                  green_low: green_low, green_high: green_high, limits_set: limits_set, persistence: persistence, enabled: enabled,
                  time_nsec: Time.now.to_nsec_from_epoch, message: message }
        LimitsEventTopic.write(event, scope: scope)
      end
    end

    # Change the color associated with a telemetry item state in realtime.
    # Items with states use the state color (GREEN, YELLOW, RED, BLUE) to determine
    # their limits state rather than numeric red/yellow/green limits. This sets
    # the DEFAULT color, which also applies in limits sets that don't give the
    # state a color with LIMITS_STATE.
    #
    # @param target_name [String] Target name
    # @param packet_name [String] Packet name
    # @param item_name [String] Item name
    # @param state_name [String] Name of the state to change (e.g. 'CONNECTED')
    # @param color [String, nil] New color for the state. Must be GREEN, YELLOW,
    #   RED, or BLUE. Pass nil to clear (remove) the state color. Setting a color also
    #   enables limits for the item, but clearing the color (nil) does not change
    #   whether limits are enabled.
    # A packet name of LATEST applies to every packet which contains the item.
    def set_state_color(target_name, packet_name, item_name, state_name, color,
                        manual: false, scope: $openc3_scope, token: $openc3_token)
      target_name = target_name.upcase
      packet_name = packet_name.upcase
      item_name = item_name.upcase
      packet_names = (packet_name == 'LATEST') ? _tlm_packet_names(target_name, packet_name, item_name, scope: scope) : [packet_name]
      packet_names.each do |name|
        authorize(permission: 'tlm_set', target_name: target_name, packet_name: name, manual: manual, scope: scope, token: token)
      end
      state_name = state_name.to_s.upcase
      unless color.nil?
        color = color.to_s.upcase
        unless PacketItem::STATE_COLORS.include?(color.intern)
          raise "Invalid state color '#{color}'. Must be one of #{PacketItem::STATE_COLORS.join(', ')}."
        end
      end
      # Validate every packet before changing any so an error doesn't leave a partial update.
      # TargetModel.packet returns a cached hash so it must not be modified until validated.
      items = packet_names.map do |name|
        packet = TargetModel.packet(target_name, name, scope: scope)
        item = packet['items'].find { |packet_item| packet_item['name'] == item_name }
        raise "Item '#{target_name} #{name} #{item_name}' does not exist while setting state color" unless item
        unless item['states'] && item['states'][state_name]
          raise "State '#{state_name}' does not exist for item '#{target_name} #{name} #{item_name}'"
        end
        [name, packet, item]
      end
      items.each do |name, packet, item|
        if color.nil?
          # Clear the state color
          item['states'][state_name].delete('color')
        else
          item['states'][state_name]['color'] = color
          # Defining a state color implies limits are enabled for the item
          item['limits'] ||= {}
          item['limits']['enabled'] = true
        end

        if color.nil?
          message = "Clearing '#{target_name} #{name} #{item_name}' state #{state_name} color"
        else
          message = "Setting '#{target_name} #{name} #{item_name}' state #{state_name} color to #{color}"
        end
        Logger.info(message, scope: scope)

        TargetModel.set_packet(target_name, name, packet, scope: scope)

        event = { type: :LIMITS_STATE_COLOR, target_name: target_name, packet_name: name,
                  item_name: item_name, state_name: state_name, color: color,
                  time_nsec: Time.now.to_nsec_from_epoch, message: message }
        LimitsEventTopic.write(event, scope: scope)
      end
    end

    # Returns limits groups and their members. A nested group is the member
    # <TARGET> LIMITS_GROUP <GROUP>.
    #
    # With no target name the groups of every target are keyed by group name. A
    # group name defined by more than one target is keyed TARGET__GROUP instead
    # since the name alone doesn't identify the group.
    #
    # @since 5.0.0 Returns hash with values
    # @param target_name [String, nil] Only return the groups defined by this target
    # @return [Hash{String => Array<Array<String, String, String>>]
    def get_limits_groups(target_name = nil, manual: false, scope: $openc3_scope, token: $openc3_token)
      target_name = target_name.to_s.upcase if target_name
      authorize(permission: 'tlm', target_name: target_name, manual: manual, scope: scope, token: token)
      groups = TargetModel.limits_groups(scope: scope).map do |key, items|
        group_target_name, group_name = LimitsEventTopic.split_limits_group_key(key)
        [key, group_target_name, group_name, items]
      end
      if target_name
        groups.select { |_key, group_target_name, _group_name, _items| group_target_name == target_name }
              .to_h { |_key, _group_target_name, group_name, items| [group_name, items] }
      else
        counts = groups.map { |group| group[2] }.tally
        groups.to_h { |key, _group_target_name, group_name, items| [counts[group_name] > 1 ? key : group_name, items] }
      end
    end

    # Enables limits for all the items in the group
    #
    # Usage:
    #   enable_limits_group(group_name)
    #   enable_limits_group(target_name, group_name)
    #
    # A group name alone must only be defined by one target
    #
    # @param cascade [Boolean] Whether to also enable the nested groups and their items.
    #   When false only the group itself and the items directly in it are enabled.
    def enable_limits_group(*args, cascade: true, manual: false, scope: $openc3_scope, token: $openc3_token)
      _limits_group(args, 'enable_limits_group', action: :enable, cascade: cascade, manual: manual, scope: scope, token: token)
    end

    # Disables limits for all the items in the group
    #
    # Usage:
    #   disable_limits_group(group_name)
    #   disable_limits_group(target_name, group_name)
    #
    # A group name alone must only be defined by one target
    #
    # @param cascade [Boolean] Whether to also disable the nested groups and their items.
    #   When false only the group itself and the items directly in it are disabled.
    def disable_limits_group(*args, cascade: true, manual: false, scope: $openc3_scope, token: $openc3_token)
      _limits_group(args, 'disable_limits_group', action: :disable, cascade: cascade, manual: manual, scope: scope, token: token)
    end

    # Returns all defined limits sets
    #
    # @return [Array<String>] All defined limits sets
    def get_limits_sets(manual: false, scope: $openc3_scope, token: $openc3_token)
      authorize(permission: 'tlm', manual: manual, scope: scope, token: token)
      LimitsEventTopic.sets(scope: scope).keys
    end

    # Changes the active limits set that applies to all telemetry
    #
    # @param limits_set [String] The name of the limits set
    def set_limits_set(limits_set, manual: false, scope: $openc3_scope, token: $openc3_token)
      authorize(permission: 'tlm_set', manual: manual, scope: scope, token: token)
      message = "Setting Limits Set: #{limits_set}"
      Logger.info(message, scope: scope)
      LimitsEventTopic.write({ type: :LIMITS_SET, set: limits_set.to_s,
        time_nsec: Time.now.to_nsec_from_epoch, message: message }, scope: scope)
    end

    # Deletes a limits set. The DEFAULT limits set and the currently active
    # limits set cannot be deleted. Use set_limits_set to change the active set
    # before deleting it. Note that the limits set is not removed from the
    # TargetModel packet definitions; that is cleaned up on the next plugin
    # install.
    #
    # @param limits_set [String] The name of the limits set to delete
    def delete_limits_set(limits_set, manual: false, scope: $openc3_scope, token: $openc3_token)
      authorize(permission: 'tlm_set', manual: manual, scope: scope, token: token)
      limits_set = limits_set.to_s
      raise "Cannot delete the DEFAULT limits set" if limits_set == 'DEFAULT'
      if limits_set == LimitsEventTopic.current_set(scope: scope)
        raise "Cannot delete the current limits set '#{limits_set}'. Use set_limits_set to change the current set first."
      end
      unless LimitsEventTopic.sets(scope: scope).key?(limits_set)
        raise "Limits set '#{limits_set}' does not exist"
      end

      # Remove the limits set from Redis (limits_sets and current_limits_settings)
      LimitsEventTopic.delete_set(limits_set, scope: scope)

      message = "Deleting Limits Set: #{limits_set}"
      Logger.info(message, scope: scope)
    end

    # Returns the active limits set that applies to all telemetry
    #
    # @return [String] The current limits set
    def get_limits_set(manual: false, scope: $openc3_scope, token: $openc3_token)
      authorize(permission: 'tlm', manual: manual, scope: scope, token: token)
      LimitsEventTopic.current_set(scope: scope)
    end

    # Returns limits events starting at the provided offset. Passing nil for an
    # offset will return the last received limits event and associated offset.
    #
    # @param offset [Integer] Offset to start reading limits events. Nil to return
    #   the last received limits event (if any).
    # @param count [Integer] The total number of events returned. Default is 100.
    # @return [Hash, Integer] Event hash followed by the offset. The offset can
    #   be used in subsequent calls to return events from where the last call left off.
    def get_limits_events(offset = nil, count: 100, manual: false, scope: $openc3_scope, token: $openc3_token)
      authorize(permission: 'tlm', manual: manual, scope: scope, token: token)
      LimitsEventTopic.read(offset, count: count, scope: scope)
    end

    ###########################################################################
    # PRIVATE implementation details
    ###########################################################################

    # Enables or disables a limits group
    def _limits_group(args, method_name, action:, cascade:, manual:, scope:, token:)
      case args.length
      when 1
        target_name = nil
        group_name = args[0]
      when 2
        target_name, group_name = args
      else
        # Invalid number of arguments
        raise "ERROR: Invalid number of arguments (#{args.length}) passed to #{method_name}()"
      end
      authorize(permission: 'tlm_set', target_name: target_name&.to_s&.upcase, manual: manual, scope: scope, token: token)
      key = LimitsEventTopic.find_limits_group(target_name, group_name, scope: scope)
      target_name, group_name = LimitsEventTopic.split_limits_group_key(key)
      # Items grouped by target and packet so each packet is read and written once
      cascade = cascade ? true : false
      items = LimitsEventTopic.limits_group_items(key, cascade: cascade, scope: scope)
      # Members can be items of other targets, directly or through nested groups,
      # so check every target before changing any of them
      items.each_key do |item_target_name|
        authorize(permission: 'tlm_set', target_name: item_target_name, manual: manual, scope: scope, token: token)
      end

      enabled = (action == :enable)
      message = "#{enabled ? 'Enabling' : 'Disabling'} Limits Group: #{[target_name, group_name].compact.join(' ')}"
      message += " (not nested groups)" unless cascade
      Logger.info(message, scope: scope)

      items.each do |item_target_name, packets|
        packets.each do |packet_name, item_names|
          packet = TargetModel.packet(item_target_name, packet_name, scope: scope)
          item_names_hash = item_names.to_h { |name| [name, true] }
          packet['items'].each do |item|
            item['limits']['enabled'] = enabled if item_names_hash[item['name']]
          end
          TargetModel.set_packet(item_target_name, packet_name, packet, scope: scope)
        end
      end

      # Write a single event for the entire group. Writing one event per item
      # floods the limits event stream, which is trimmed to ~1000 entries, so
      # decom microservices could miss events and leave limits enabled.
      # The event only names the group (readers look up the items) so it stays
      # small no matter how many items the group contains.
      event = { type: :LIMITS_GROUP_ENABLE_STATE, group_name: group_name,
                enabled: enabled, time_nsec: Time.now.to_nsec_from_epoch, message: message }
      # Groups stored before they were owned by a target have no target name
      event[:target_name] = target_name if target_name
      # Readers expand nested groups unless the event says not to
      event[:cascade] = false unless cascade
      LimitsEventTopic.write(event, scope: scope)
    end

    def _set_limits_enabled(target_name, packet_name, item_name, enabled, scope:)
      packet = TargetModel.packet(target_name, packet_name, scope: scope)
      item = packet['items'].find { |packet_item| packet_item['name'] == item_name }
      action = enabled ? 'enabling' : 'disabling'
      raise "Item '#{target_name} #{packet_name} #{item_name}' does not exist while #{action} limits" unless item

      item['limits']['enabled'] = enabled
      TargetModel.set_packet(target_name, packet_name, packet, scope: scope)

      if enabled
        message = "Enabling Limits For '#{target_name} #{packet_name} #{item_name}'"
      else
        message = "Disabling Limits for '#{target_name} #{packet_name} #{item_name}'"
      end
      Logger.info(message, scope: scope)

      event = { type: :LIMITS_ENABLE_STATE, target_name: target_name, packet_name: packet_name,
                item_name: item_name, enabled: enabled, time_nsec: Time.now.to_nsec_from_epoch, message: message }
      LimitsEventTopic.write(event, scope: scope)
    end
  end
end
