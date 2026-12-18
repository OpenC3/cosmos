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

require 'openc3/packets/limits_response'
require 'openc3/packets/custom_limits'
require 'openc3/utilities/python_proxy'

module OpenC3
  # Maintains knowledge of limits for a PacketItem
  class PacketItemLimits
    # Array of all limit states
    # :STALE is never set on an item. It is only returned by
    # CvtModel.get_tlm_values for items whose packet hasn't been received recently.
    LIMITS_STATES = [:RED, :RED_HIGH, :RED_LOW, :YELLOW, :YELLOW_HIGH, :YELLOW_LOW, :GREEN, :GREEN_HIGH, :GREEN_LOW, :BLUE, :STALE, nil]
    # Array of all limit states which should be considered in error
    OUT_OF_LIMITS_STATES = [:RED, :RED_HIGH, :RED_LOW, :YELLOW, :YELLOW_HIGH, :YELLOW_LOW]
    # Array of change limits types. SEQUENCE means the value must increment by
    # the sequence step (default 1) each sample, CHANGE means the value must change each sample, and
    # STATIC means the value must not change.
    CHANGE_TYPES = [:SEQUENCE, :CHANGE, :STATIC]
    # Array of limits states a change limit can go to when violated
    CHANGE_COLORS = [:RED, :YELLOW]
    # Limits states which custom limits can return
    CUSTOM_STATES = LIMITS_STATES - [:STALE]
    # Words which leave a red or yellow limit undefined in a LIMITS definition
    NIL_LIMITS_VALUES = ['NIL', 'NULL', 'NONE']

    # @param custom [CustomLimits, PythonProxy] Custom limits object
    # @return [String] Name of the custom limits class
    def self.custom_name(custom)
      if OpenC3::PythonProxy === custom
        custom.filename.filename_to_class_name
      else
        custom.to_s
      end
    end

    # Verify a set of limits values. Any of the red and yellow limits can be
    # nil to leave that limit undefined (e.g. no red limits or only high
    # limits) but at least one must be defined. The defined limits must be in
    # order. The green limits are only checked if both are given.
    #
    # @param red_low [Numeric, nil] Red low limit
    # @param yellow_low [Numeric, nil] Yellow low limit
    # @param yellow_high [Numeric, nil] Yellow high limit
    # @param red_high [Numeric, nil] Red high limit
    # @param green_low [Numeric, nil] Green low limit
    # @param green_high [Numeric, nil] Green high limit
    # @raise [ArgumentError] If the limits are invalid
    def self.check_values(red_low, yellow_low, yellow_high, red_high, green_low = nil, green_high = nil)
      [red_low, yellow_low, yellow_high, red_high, green_low, green_high].each do |value|
        unless value.nil? || value.is_a?(Numeric)
          raise ArgumentError, "Invalid limits specified. Limits must be numbers or nil but got #{value.inspect}."
        end
      end
      if [red_low, yellow_low, yellow_high, red_high].compact.empty?
        raise ArgumentError, "Invalid limits specified. At least one red or yellow limit must be defined."
      end

      # A missing yellow limit means the item goes straight from green to red
      low = yellow_low.nil? ? red_low : yellow_low
      high = yellow_high.nil? ? red_high : yellow_high
      if (red_low && yellow_low && red_low > yellow_low) || (low && high && low >= high) || (yellow_high && red_high && yellow_high > red_high)
        raise ArgumentError, "Invalid limits specified. Ensure yellow limits are within red limits."
      end
      if green_low && green_high && ((low && low > green_low) || (green_low >= green_high) || (high && green_high > high))
        raise ArgumentError, "Invalid limits specified. Ensure green limits are within yellow limits."
      end
    end

    # Hash of arrays - Hash key is uppercase symbol designating limits set.
    # nil indicates the item does not have limits. The :DEFAULT limits set is
    # optional. An item without limits for the current limits set falls back
    # to :DEFAULT and has no limits state if :DEFAULT isn't defined either.
    # For defined limits, each array in the hash contains [:RED_LOW,
    # :YELLOW_LOW, :YELLOW_HIGH, :RED_HIGH, :GREEN_LOW (optional),
    # GREEN_HIGH (optional)]. Any of the red and yellow limits can be nil if
    # that limit isn't defined.
    # @return [Hash{Symbol=>Array}] Hash of all the limits defined for this
    #   item keyed by limits set
    attr_reader :values

    # Hash of custom limits keyed by uppercase symbol limits set. nil if the
    # item has no custom limits. A limits set has either values or custom
    # limits, never both.
    # @return [Hash{Symbol=>CustomLimits|PythonProxy}, nil] Custom limits by limits set
    attr_reader :custom

    # Whether limits checking is enabled for an item with defined limit values
    # or state colors. When enabled the state transitions from nil to the
    # various other states as the item value changes.
    #
    # @return [Boolean] Whether limits are enabled on this item
    attr_accessor :enabled

    # Current limits state of the item. One of nil, :BLUE, :GREEN,
    # :GREEN_HIGH, :GREEN_LOW, :YELLOW, :YELLOW_HIGH, :YELLOW_LOW,
    # :RED, :RED_HIGH, :RED_LOW. Items initialize to nil and change states
    # as the item value changes. If the limits are disabled the state changes
    # to nil. :STALE is never set here. It is only returned by
    # CvtModel.get_tlm_values for items whose packet hasn't been received recently.
    # @return [Symbol, nil] Current limits state of the item
    attr_reader :state

    # @return [LimitsResponse] Response method to be called on limits changes
    attr_reader :response

    # @return [Integer] Number of out of limits samples at which the limits
    #   state will change
    attr_reader :persistence_setting

    # Current persistent count. The count will be reset to zero if the limits
    # state hasn't changed (i.e. remained :GREEN).
    # @return [Integer] Current running persistence count
    attr_reader :persistence_count

    # Change limits type. One of nil, :SEQUENCE, :CHANGE, :STATIC. Items with a
    # change type are checked against their previous value rather than
    # numeric limits values.
    # @return [Symbol, nil] Change limits type
    attr_reader :change_type

    # @return [Symbol, nil] Limits state (:RED or :YELLOW) when a change limit is violated
    attr_reader :change_color

    # @return [Integer] Amount a SEQUENCE value must change by each sample.
    #   Negative values count down.
    attr_reader :sequence_step

    # State colors for each limits set of an item with STATE, given as
    # { LIMITS_SET => { STATE_NAME => COLOR } }. A set only holds the states
    # whose color differs from the item's state_colors (the DEFAULT colors),
    # so a state it doesn't list falls back to its DEFAULT color. The :DEFAULT
    # set is always empty because its colors are the item's state_colors.
    # nil if the item has no LIMITS keyword.
    # @return [Hash{Symbol=>Hash{String=>Symbol}}, nil] State colors by limits set
    attr_reader :state_colors

    # @return [Object, nil] Previous value used to evaluate change limits, or
    #   the last state checked for an item with STATE
    attr_accessor :last_value

    # @return [Object, nil] Previous stored (non-realtime) value used to evaluate
    #   change limits. Kept separate so interleaved stored and realtime packets
    #   are each compared against their own stream.
    attr_accessor :last_stored_value

    # Create a PacketItemLimits
    def initialize
      @values = nil
      @custom = nil
      # Filename and params from the LIMITS keyword of each custom limits set.
      # Kept here rather than on the custom limits object so the user's class
      # owns all of its own attributes.
      @custom_definitions = nil
      @enabled = false
      @state = nil
      @response = nil
      @persistence_setting = 1
      @persistence_count = 0
      @change_type = nil
      @change_color = nil
      @sequence_step = 1
      @state_colors = nil
      @last_value = nil
      @last_stored_value = nil
    end

    def values=(values)
      if values
        raise ArgumentError, "values must be a Hash but is a #{values.class}" unless Hash === values

        @values = values.clone
      else
        @values = nil
      end
    end

    def custom=(custom)
      if custom
        unless Hash === custom and custom.values.all? { |value| OpenC3::CustomLimits === value or OpenC3::PythonProxy === value }
          raise ArgumentError, "custom must be a Hash of OpenC3::CustomLimits but is #{custom.inspect}"
        end

        @custom = custom.clone
        @custom_definitions = @custom_definitions&.slice(*@custom.keys)
      else
        @custom = nil
        @custom_definitions = nil
      end
    end

    # Set the custom limits of a limits set along with the filename and
    # parameters given in its LIMITS keyword
    #
    # @param limits_set [Symbol] Limits set
    # @param custom [CustomLimits, PythonProxy] Custom limits object
    # @param filename [String] Filename from the LIMITS keyword
    # @param params [Array<String>] Parameters after the filename
    def set_custom(limits_set, custom, filename, params)
      custom_hash = @custom ? @custom.reject { |set, _| set == limits_set } : {}
      custom_hash[limits_set] = custom
      self.custom = custom_hash
      @custom_definitions ||= {}
      @custom_definitions[limits_set] = { filename: filename, params: params }
    end

    # Replace each custom limits object with a new one created from its LIMITS
    # definition so it starts without any history. Used when a structure item
    # is copied for APPEND_STRUCTURE since every copy needs its own history.
    # PythonProxy objects and custom limits without a definition are kept.
    def renew_custom
      return unless @custom

      @custom = @custom.to_h do |limits_set, custom|
        if OpenC3::CustomLimits === custom && @custom_definitions&.key?(limits_set)
          [limits_set, custom.class.new(*custom_params(limits_set))]
        else
          [limits_set, custom]
        end
      end
    end

    # @param limits_set [Symbol] Limits set
    # @return [String, nil] Filename from the LIMITS keyword of the custom limits
    def custom_filename(limits_set)
      @custom_definitions&.dig(limits_set, :filename)
    end

    # @param limits_set [Symbol] Limits set
    # @return [Array<String>] Parameters from the LIMITS keyword of the custom limits
    def custom_params(limits_set)
      @custom_definitions&.dig(limits_set, :params) || []
    end

    # @param limits_set [Symbol] The current limits set
    # @return [Symbol] The limits set to check: limits_set if the item defines
    #   values or custom limits for it, otherwise :DEFAULT
    def resolve_set(limits_set)
      return limits_set if (@values && @values.key?(limits_set)) || (@custom && @custom.key?(limits_set))

      :DEFAULT
    end

    # @param limits_set [Symbol] The current limits set
    # @return [CustomLimits, PythonProxy, nil] The custom limits to check for
    #   the limits set (falling back to DEFAULT) or nil if it has none
    def custom_for(limits_set)
      return nil unless @custom

      @custom[resolve_set(limits_set)]
    end

    def state=(state)
      raise ArgumentError, "state must be one of #{LIMITS_STATES} but is #{state}" unless LIMITS_STATES.include?(state)

      @state = state
    end

    def response=(response)
      if response
        raise ArgumentError, "response must be a OpenC3::LimitsResponse but is a #{response.class}" unless OpenC3::LimitsResponse === response or OpenC3::PythonProxy === response

        @response = response.clone
      else
        @response = nil
      end
    end

    def persistence_setting=(persistence_setting)
      if 0.class == Integer
        # Ruby version >= 2.4.0
        raise ArgumentError, "persistence_setting must be an Integer but is a #{persistence_setting.class}" unless Integer === persistence_setting
      else
        # Ruby version < 2.4.0
        raise ArgumentError, "persistence_setting must be a Fixnum but is a #{persistence_setting.class}" unless Fixnum === persistence_setting
      end
      @persistence_setting = persistence_setting
    end

    def persistence_count=(persistence_count)
      if 0.class == Integer
        # Ruby version >= 2.4.0
        raise ArgumentError, "persistence_count must be an Integer but is a #{persistence_count.class}" unless Integer === persistence_count
      else
        # Ruby version < 2.4.0
        raise ArgumentError, "persistence_count must be a Fixnum but is a #{persistence_count.class}" unless Fixnum === persistence_count
      end
      @persistence_count = persistence_count
    end

    def change_type=(change_type)
      raise ArgumentError, "change_type must be one of #{CHANGE_TYPES} but is #{change_type}" unless change_type.nil? || CHANGE_TYPES.include?(change_type)

      @change_type = change_type
    end

    def change_color=(change_color)
      raise ArgumentError, "change_color must be one of #{CHANGE_COLORS} but is #{change_color}" unless change_color.nil? || CHANGE_COLORS.include?(change_color)

      @change_color = change_color
    end

    def sequence_step=(sequence_step)
      raise ArgumentError, "sequence_step must be a non-zero Integer but is #{sequence_step}" unless Integer === sequence_step && sequence_step != 0

      @sequence_step = sequence_step
    end

    def state_colors=(state_colors)
      if state_colors
        raise ArgumentError, "state_colors must be a Hash but is a #{state_colors.class}" unless Hash === state_colors

        @state_colors = state_colors.transform_values(&:clone)
      else
        @state_colors = nil
      end
    end

    # Make a light weight clone of this limits
    def clone
      limits = super()
      limits.values = self.values.clone if self.values
      limits.state_colors = self.state_colors if self.state_colors
      # Keep the same custom limits objects so their history follows the item
      limits.custom = self.custom.clone if self.custom
      limits.response = self.response.clone if self.response
      limits
    end
    alias dup clone

    def as_json(*a)
      hash = {}
      hash['values'] = self.values
      hash['enabled'] = self.enabled
      hash['state'] = self.state
      if self.response
        hash['response'] = self.response.to_s
      else
        hash['response'] = nil
      end
      hash['persistence_setting'] = self.persistence_setting
      hash['persistence_count'] = self.persistence_count
      if self.custom
        hash['custom'] = {}
        self.custom.each do |limits_set, custom|
          hash['custom'][limits_set.to_s] = { 'custom' => PacketItemLimits.custom_name(custom), 'filename' => custom_filename(limits_set), 'params' => custom_params(limits_set) }
        end
      end
      if self.change_type
        hash['change_type'] = self.change_type.to_s
        hash['change_color'] = self.change_color.to_s
        hash['sequence_step'] = self.sequence_step if self.change_type == :SEQUENCE
      end
      if self.state_colors
        hash['state_colors'] = self.state_colors.to_h { |limits_set, colors| [limits_set.to_s, colors.transform_values(&:to_s)] }
      end
      hash
    end

    def self.from_json(hash)
      limits = PacketItemLimits.new
      limits.values = hash['values'].transform_keys(&:to_sym) if hash['values']
      limits.enabled = hash['enabled']
      limits.state = hash['state'] ? hash['state'].to_sym : nil
      # Can't recreate a LimitsResponse or custom limits class
      # limits.response = hash['response']
      limits.persistence_setting = hash['persistence_setting'] if hash['persistence_setting']
      limits.persistence_count = hash['persistence_count'] if hash['persistence_count']
      limits.change_type = hash['change_type'].to_sym if hash['change_type']
      limits.change_color = hash['change_color'].to_sym if hash['change_color']
      limits.sequence_step = hash['sequence_step'] if hash['sequence_step']
      if hash['state_colors']
        limits.state_colors = hash['state_colors'].to_h { |limits_set, colors| [limits_set.to_sym, colors.transform_values(&:to_sym)] }
      end
      limits
    end
  end
end
