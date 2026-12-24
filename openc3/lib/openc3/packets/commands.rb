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
#
# A portion of this file was funded by Blue Origin Enterprises, L.P.
# See https://github.com/OpenC3/cosmos/pull/1963

require 'openc3/packets/packet_config'
require 'openc3/utilities/cmd_log'

module OpenC3
  # Commands uses PacketConfig to parse the command and telemetry
  # configuration files. It contains all the knowledge of which command packets
  # exist in the system and how to access them. This class is the API layer
  # which other classes use to access commands.
  #
  # This should not be confused with the Api module which implements the JSON
  # API that is used by tools when accessing the Server. The Api module always
  # provides Ruby primitives where the PacketConfig class can return actual
  # Packet or PacketItem objects. While there are some overlapping methods between
  # the two, these are separate interfaces into the system.
  class Commands
    include OpenC3::CmdLog
    attr_accessor :config

    LATEST_PACKET_NAME = 'LATEST'.freeze

    # @param config [PacketConfig] Packet configuration to use to access the
    #  commands
    def initialize(config)
      @config = config
    end

    # (see PacketConfig#warnings)
    def warnings
      return @config.warnings
    end

    # @return [Array<String>] The command target names (excluding UNKNOWN)
    def target_names
      result = @config.commands.keys.sort
      result.delete('UNKNOWN'.freeze)
      return result
    end

    # @param target_name [String] The target name
    # @return [Hash<packet_name=>Packet>] Hash of the command packets for the given
    #   target name keyed by the packet name
    def packets(target_name)
      target_packets = @config.commands[target_name.to_s.upcase]
      raise "Command target '#{target_name.to_s.upcase}' does not exist (packets lookup)" unless target_packets

      target_packets
    end

    # @param target_name [String] The target name
    # @param packet_name [String] The packet name. Must be a defined packet name
    #   and not 'LATEST'.
    # @return [Packet] The command packet for the given target and packet name
    def packet(target_name, packet_name)
      target_packets = packets(target_name)
      packet = target_packets[packet_name.to_s.upcase]
      raise "Command packet '#{target_name.to_s.upcase} #{packet_name.to_s.upcase}' does not exist (packet lookup)" unless packet

      packet
    end

    # @param target_name (see #packet)
    # @param packet_name (see #packet)
    # @return [Array<PacketItem>] The command parameters for the given target and packet name
    def params(target_name, packet_name)
      return packet(target_name, packet_name).sorted_items
    end

    # Identifies an unknown buffer of data as a defined command and sets the
    # commands's data to the given buffer. Identifying a command uses the fields
    # marked as ID_PARAMETER to identify if the buffer passed represents the
    # command defined. Incorrectly sized buffers are still processed but an
    # error is logged.
    #
    # Note: Subsequent requests for the command (using packet) will return
    # an uninitialized copy of the command. Thus you must use the return value
    # of this method.
    #
    # Note: this method does not increment received_count and it should be
    # incremented externally if needed.
    #
    # @param (see #identify_tlm!)
    # @return (see #identify_tlm!)
    def identify(packet_data, target_names = nil, subpackets: false)
      identified_packet = nil

      target_names = target_names() unless target_names

      target_names.each do |target_name|
        target_name = target_name.to_s.upcase
        target_packets = nil
        begin
          target_packets = packets(target_name)
        rescue RuntimeError
          next
        end

        if (not subpackets and System.commands.cmd_unique_id_mode(target_name)) or (subpackets and System.commands.cmd_subpacket_unique_id_mode(target_name))
          target_packets.each do |_packet_name, packet|
            if subpackets
              next unless packet.subpacket
            else
              next if packet.subpacket
            end
            # Returns false for virtual packets
            if packet.identify?(packet_data)
              identified_packet = packet
              break
            end
          end
        else
          packet = nil
          target_packets.each do |_packet_name, target_packet|
            next if target_packet.virtual
            if subpackets
              next unless target_packet.subpacket
            else
              next if target_packet.subpacket
            end
            packet = target_packet
            break
          end
          if packet
            key = packet.read_id_values(packet_data)
            if subpackets
              hash = @config.cmd_subpacket_id_value_hash[target_name]
            else
              hash = @config.cmd_id_value_hash[target_name]
            end
            identified_packet = hash[key]
            identified_packet = hash['CATCHALL'.freeze] unless identified_packet
          end
        end

        if identified_packet
          identified_packet = identified_packet.clone
          identified_packet.received_time = nil
          identified_packet.stored = false
          identified_packet.extra = nil
          identified_packet.buffer = packet_data
          break
        end
      end

      return identified_packet
    end

    # Returns a copy of the specified command packet with the parameters
    # initialized to the given params values.
    #
    # Note: this method does not increment received_count and it should be
    # incremented externally if needed.
    #
    # @param target_name (see #packet)
    # @param packet_name (see #packet)
    # @param params [Hash<param_name=>param_value>] Parameter items to override
    #   in the given command.
    # @param range_checking [Boolean] Whether to perform range checking on the
    #   passed in parameters.
    # @param raw [Boolean] Indicates whether or not to run conversions on command parameters
    # @param check_required_params [Boolean] Indicates whether or not to check
    #   that the required command parameters are present
    def build_cmd(target_name, packet_name, params = {}, range_checking = true, raw = false, check_required_params = true)
      target_upcase = target_name.to_s.upcase
      packet_upcase = packet_name.to_s.upcase

      # Inlines packet() to avoid its redundant upcase calls
      target_packets = @config.commands[target_upcase]
      raise "Command target '#{target_upcase}' does not exist (build_cmd)" unless target_packets
      pkt = target_packets[packet_upcase]
      raise "Command packet '#{target_upcase} #{packet_upcase}' does not exist (build_cmd)" unless pkt
      # Writing a variable_bit_size item modifies the packet's items, which clone
      # would share with the template
      command = pkt.deep_copy
      # Identified commands are clones, so writing them can leave the template's offsets shifted
      command.sorted_items.each { |item| item.bit_offset = item.original_bit_offset unless item.parent_item }

      buffer = buffer_with_length_defaults(command)
      command.buffer = buffer || ("\x00" * command.defined_length)
      write_given_lengths(command, params) unless buffer

      command.received_time = Time.now.sys
      command.stored = false
      command.extra = nil
      command.given_values = params
      # Check required parameters before writing defaults. A required
      # parameter's default is never used, so it shouldn't be able to
      # cause an error that hides the missing parameter.
      check_required_params(command, params.keys.map { |name| name.to_s.upcase }) if check_required_params
      command.restore_defaults(command.buffer(false), params.keys)
      command.raw = raw

      set_parameters(command, params, range_checking)

      return command
    end

    # Formatted version of a command
    def format(packet, ignored_parameters = [])
      if packet.raw
        items = packet.read_all(:RAW)
        raw = true
      else
        items = packet.read_all(:FORMATTED)
        raw = false
      end
      items.delete_if { |item_name, _item_value| ignored_parameters.include?(item_name) }
      return build_cmd_output_string(packet.target_name, packet.packet_name, items, raw, packet)
    end

    def build_cmd_output_string(target_name, cmd_name, cmd_params, raw = false, packet)
      method_name = raw ? "cmd_raw" : "cmd"
      target_name = 'UNKNOWN' unless target_name
      cmd_name = 'UNKNOWN' unless cmd_name
      packet_hash = packet ? packet.as_json : {}

      _build_cmd_output_string(method_name, target_name, cmd_name, cmd_params, packet_hash)
    end

    # Returns whether the given command is hazardous. Commands are hazardous
    # if they are marked hazardous overall or if any of their hardardous states
    # are set. Thus any given parameter values are first applied to the command
    # and then checked for hazardous states.
    #
    # @param command [Packet] The command to check for hazardous
    def cmd_pkt_hazardous?(command)
      return [true, command.hazardous_description] if command.hazardous

      item_defs = command.items
      item_defs.each do |item_name, item_def|
        if item_def.hazardous
          state_name = command.read(item_name)
          return [true, item_def.hazardous[state_name]] if item_def.hazardous[state_name]
        end
      end

      return [false, nil]
    end

    # Returns whether the given command is hazardous. Commands are hazardous
    # if they are marked hazardous overall or if any of their hardardous states
    # are set. Thus any given parameter values are first applied to the command
    # and then checked for hazardous states.
    #
    # @param target_name (see #packet)
    # @param packet_name (see #packet)
    # @param params (see #build_cmd)
    def cmd_hazardous?(target_name, packet_name, params = {})
      # The command is never sent, so skip the range and required checks
      cmd_pkt_hazardous?(build_cmd(target_name, packet_name, params, false, false, false))
    end

    def all
      @config.commands
    end

    def dynamic_add_packet(packet, affect_ids: false)
      @config.dynamic_add_packet(packet, :COMMAND, affect_ids: affect_ids)
    end

    def cmd_unique_id_mode(target_name)
      return @config.cmd_unique_id_mode[target_name.upcase]
    end

    def cmd_subpacket_unique_id_mode(target_name)
      return @config.cmd_subpacket_unique_id_mode[target_name.upcase]
    end

    protected

    # Setting the buffer and writing a variable sized item both read the item's
    # current size from its length field, so a length of 0 can misplace data.
    #
    # @param command [Packet] Deep copy of the command to build
    # @return [String|nil] Zeroed buffer with the length field defaults written, or
    #   nil unless they all describe the defined size of their item. Mixing correct
    #   lengths with zeros would misplace the items after a zero one.
    def buffer_with_length_defaults(command)
      return nil unless zeroed_lengths_sized?(command)

      sized_items = variable_sized_items(command)
      length_items = sized_items.map { |item| command.items[item.variable_bit_size['length_item_name'].upcase] }
      return nil unless length_items.zip(sized_items).all? do |length_item, item|
        plain_length?(length_item) and not length_item.write_conversion and
        length_item.default.is_a?(Integer) and length_item.default == defined_length(item)
      end

      buffer = "\x00" * command.defined_length
      begin
        length_items.each { |length_item| command.write_item(length_item, length_item.default, :CONVERTED, buffer) }
      rescue ArgumentError
        # The default doesn't fit its field, which only matters if it ends up used
        return nil
      end
      return buffer
    end

    # Writes the length fields which won't get their default because they are given,
    # so that they describe the defined size of their item.
    #
    # @param command [Packet] Deep copy of the command to build, with a zeroed buffer
    # @param params [Hash<param_name=>param_value>] The given parameters
    def write_given_lengths(command, params)
      # Setting the buffer of a packet without a fixed size already moved its items
      # to fit lengths of 0
      return unless command.fixed_size and zeroed_lengths_sized?(command)

      given_names = params.keys.map { |name| name.to_s.upcase }
      variable_sized_items(command).each do |item|
        length_name = item.variable_bit_size['length_item_name'].upcase
        length = defined_length(item)
        length_item = command.items[length_name]
        next unless length and given_names.include?(length_name) and plain_length?(length_item)

        begin
          # RAW because a write conversion can depend on defaults not restored yet
          command.write_item(length_item, length, :RAW)
        rescue ArgumentError
          # The defined size is larger than the field can hold, but the value may not be
          next
        end
      end
    end

    # @param command [Packet] The command to check
    # @return [Boolean] Whether item sizes come from lengths in the zeroed buffer,
    #   rather than from a template or a text based accessor
    def zeroed_lengths_sized?(command)
      return (command.template.nil? and command.accessor.is_a?(BinaryAccessor))
    end

    # @param command [Packet] The command to search
    # @return [Array<PacketItem>] Items sized by a length field
    def variable_sized_items(command)
      return command.sorted_items.select { |item| item.variable_bit_size and not item.parent_item }
    end

    # @param length_item [PacketItem|nil] Length field of a variable sized item
    # @return [Boolean] Whether a number written to it before the command has its
    #   other defaults reads back unchanged
    def plain_length?(length_item)
      return false if length_item.nil? or length_item.states or length_item.read_conversion

      return !(length_item.variable_bit_size or length_item.parent_item)
    end

    # @param item [PacketItem] Item with a variable_bit_size
    # @return [Integer|nil] Value of the length field for the item's defined size, or
    #   nil if no length describes it
    def defined_length(item)
      if [:INT, :UINT].include?(item.data_type) and not item.original_array_size
        # QUIC length encoding, see BinaryAccessor#handle_write_variable_bit_size
        return [6, 14, 30, 62].index(item.original_bit_size)
      end

      length_bits = (item.original_array_size || item.original_bit_size) - item.variable_bit_size['length_value_bit_offset']
      length, remainder = length_bits.divmod(item.variable_bit_size['length_bits_per_count'])
      return length if length >= 0 and remainder == 0
    end

    def set_parameters(command, params, range_checking)
      auto_length_fields = Set.new
      command.sorted_items.each do |item|
        if item.variable_bit_size
          auto_length_fields << item.variable_bit_size['length_item_name'].upcase
        end
      end

      params.each do |item_name, value|
        item_upcase = item_name.to_s.upcase

        # Writing the variable sized item sets its length field
        next if auto_length_fields.include?(item_upcase)

        item = command.get_item(item_upcase)
        range_check_value = value

        if range_checking
          if item.states
            if item.states[value.to_s.upcase]
              range_check_value = item.states[value.to_s.upcase]
            else
              unless item.states.values.include?(value)
                if command.raw
                  raise RangeError, "Command parameter '#{command.target_name} #{command.packet_name} #{item_upcase}' = #{value.to_s.upcase} not one of #{item.states.values.join(', ')}"
                else
                  raise RangeError, "Command parameter '#{command.target_name} #{command.packet_name} #{item_upcase}' = #{value.to_s.upcase} not one of #{item.states.keys.join(', ')}"
                end
              end
            end
          end

          range = item.range
          if range and !item.default.is_a?(String)
            if not range.include?(range_check_value)
              range_check_value = "'#{range_check_value}'" if String === range_check_value
              raise RangeError, "Command parameter '#{command.target_name} #{command.packet_name} #{item_upcase}' = #{range_check_value} not in valid range of #{range.first} to #{range.last}"
            end
          end
        end

        # write_item avoids the redundant get_item call in write
        begin
          if command.raw
            command.write_item(item, value, :RAW)
          else
            command.write_item(item, value, :CONVERTED)
          end
        rescue ArgumentError => e
          # Name the parameter since the accessor error doesn't
          raise ArgumentError, "Command parameter '#{command.target_name} #{command.packet_name} #{item_upcase}': #{e.message}", e.backtrace
        end
      end
    end

    def check_required_params(command, given_item_names)
      # Script Runner can send a command with only some of its parameters
      item_defs = command.items
      item_defs.each do |item_name, item_def|
        if item_def.required and not given_item_names.include? item_name
          raise ArgumentError, "Required command parameter '#{command.target_name} #{command.packet_name} #{item_name}' not given"
        end
      end
    end
  end # class Commands
end
