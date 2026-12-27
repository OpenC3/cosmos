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
          # No commands for this target
          next
        end

        if (not subpackets and System.commands.cmd_unique_id_mode(target_name)) or (subpackets and System.commands.cmd_subpacket_unique_id_mode(target_name))
          # Iterate through the packets and see if any represent the buffer
          target_packets.each do |_packet_name, packet|
            if subpackets
              next unless packet.subpacket
            else
              next if packet.subpacket
            end
            if packet.identify?(packet_data) # Handles virtual
              identified_packet = packet
              break
            end
          end
        else
          # Do a hash lookup to quickly identify the packet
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

      # Lookup the command directly - avoid redundant upcase in packet()/packets()
      target_packets = @config.commands[target_upcase]
      raise "Command target '#{target_upcase}' does not exist (build_cmd)" unless target_packets
      pkt = target_packets[packet_upcase]
      raise "Command packet '#{target_upcase} #{packet_upcase}' does not exist (build_cmd)" unless pkt
      # Use deep_copy to avoid shared item modifications affecting the template
      # This is critical for variable_bit_size items where handle_write_variable_bit_size
      # modifies item.bit_offset and item.array_size during writes
      command = pkt.deep_copy

      # Restore the command's buffer to a zeroed string of defined length
      # This will undo any side effects from earlier commands that may have altered the size
      # of the buffer
      command.buffer = "\x00" * command.defined_length

      # Set time, parameters, and restore defaults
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

    # Translates a command COSMOS generated for an ontology into the target's own command
    #
    # @param command [Packet] Command returned by build_cmd
    # @param range_checking [Boolean] Whether to range check the target's own command too
    # @return [Packet] The target's own command, which is the same one if it isn't translated
    def native_cmd(command, range_checking = true)
      ontology_command = @config.ontology_commands.dig(command.target_name, command.packet_name)
      return command unless ontology_command

      native = packet(command.target_name, ontology_command.native_name)
      # Raw only applies to the ontology command, since the other one gets converted values
      build_cmd(command.target_name, ontology_command.native_name, ontology_command.translate(command, native), range_checking)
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

      # Check each item for hazardous states
      item_defs = command.items
      item_defs.each do |item_name, item_def|
        if item_def.hazardous
          state_name = command.read(item_name)
          # Nominally the command.read will return a valid state_name
          # If it doesn't, the if check will fail and we'll fall through to
          # the bottom where we return [false, nil] which means this
          # command is not hazardous.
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
      # Build a command without range checking, perform conversions, and don't
      # check required parameters since we're not actually using the command.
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

    def set_parameters(command, params, range_checking)
      # Identify length fields that are auto-managed by variable_bit_size arrays
      # These should not be written directly - the array write will auto-update them
      auto_length_fields = Set.new
      command.sorted_items.each do |item|
        if item.variable_bit_size
          auto_length_fields << item.variable_bit_size['length_item_name'].upcase
        end
      end

      params.each do |item_name, value|
        item_upcase = item_name.to_s.upcase

        # Skip auto-managed length fields - they will be set when the array is written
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
                  # Raw commands report missing value maps
                  raise RangeError, "Command parameter '#{command.target_name} #{command.packet_name} #{item_upcase}' = #{value.to_s.upcase} not one of #{item.states.values.join(', ')}"
                else
                  # Normal commands report missing state maps
                  raise RangeError, "Command parameter '#{command.target_name} #{command.packet_name} #{item_upcase}' = #{value.to_s.upcase} not one of #{item.states.keys.join(', ')}"
                end
              end
            end
          end

          range = item.range
          # Don't range check a string default value
          if range and !item.default.is_a?(String)
            # Perform Range Check on command parameter
            if not range.include?(range_check_value)
              range_check_value = "'#{range_check_value}'" if String === range_check_value
              raise RangeError, "Command parameter '#{command.target_name} #{command.packet_name} #{item_upcase}' = #{range_check_value} not in valid range of #{range.first} to #{range.last}"
            end
          end
        end

        # Update parameter in command - use write_item directly to avoid redundant get_item call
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
      # Script Runner could call this command with only some parameters
      # so make sure any required parameters were actually passed in.
      item_defs = command.items
      item_defs.each do |item_name, item_def|
        if item_def.required and not given_item_names.include? item_name
          raise ArgumentError, "Required command parameter '#{command.target_name} #{command.packet_name} #{item_name}' not given"
        end
      end
    end
  end # class Commands
end
