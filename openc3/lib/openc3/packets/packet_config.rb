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

require 'openc3/config/config_parser'
require 'openc3/packets/packet'
require 'openc3/packets/ontology_command'
require 'openc3/packets/ontology_mapping'
require 'openc3/packets/parsers/packet_parser'
require 'openc3/packets/parsers/packet_item_parser'
require 'openc3/packets/parsers/limits_parser'
require 'openc3/packets/parsers/limits_response_parser'
require 'openc3/packets/parsers/state_parser'
require 'openc3/packets/parsers/format_string_parser'
require 'openc3/packets/parsers/processor_parser'
require 'openc3/packets/parsers/xtce_parser'
require 'openc3/packets/parsers/xtce_converter'
require 'openc3/utilities/python_proxy'
require 'openc3/utilities/logger'
require 'openc3/conversions'
require 'openc3/processors'
require 'openc3/accessors'
require 'base64'
require 'nokogiri'
require 'ostruct'
require 'fileutils'
require 'tempfile'

module OpenC3
  # Reads a command or telemetry configuration file and builds a hash of packets.
  class PacketConfig
    # Limits groups become items in the <TARGET> LIMITS_GROUP packet of the target
    # which defines them, named <GROUP> and <GROUP>_ENABLED
    LIMITS_GROUP_PACKET = 'LIMITS_GROUP'.freeze
    LIMITS_GROUP_ENABLED_SUFFIX = '_ENABLED'.freeze
    # BLUE when every member is BLUE, DISABLED when limits are disabled on every member
    LIMITS_GROUP_STATES = { 'GREEN' => 0, 'YELLOW' => 1, 'RED' => 2, 'BLUE' => 3, 'DISABLED' => 4 }.freeze
    # PARTIAL when limits are enabled on some members but not all
    LIMITS_GROUP_ENABLED_STATES = { 'FALSE' => 0, 'TRUE' => 1, 'PARTIAL' => 2 }.freeze
    # QuestDB column name limit (TargetModel::MAX_COLUMN_HEADER_LENGTH) minus room for _ENABLED
    MAX_LIMITS_GROUP_NAME_LENGTH = 127 - LIMITS_GROUP_ENABLED_SUFFIX.length
    # Characters QuestDBClient.sanitize_column_name replaces with '_'. Group names
    # can't contain them so every group has its own column (TEMP.A and TEMP_A would share one).
    LIMITS_GROUP_COLUMN_INVALID_CHARS = /[?\.,'"\\\/:\)\(\+=\-\*\%~;!@#\$\^&]/

    # Packet and item keywords allowed after MAP_TLM and MAP_CMD. ONTOLOGY and the mapping
    # keywords are only for the file OntologyGenerator writes, which checks the names they give.
    ONTOLOGY_MAPPING_KEYWORDS = {
      'MAP_TLM' => %w(MAP_TLM MAP_ITEM READ_CONVERSION POLY_READ_CONVERSION SEG_POLY_READ_CONVERSION),
      'MAP_CMD' => %w(MAP_PARAM SET_PARAM WRITE_CONVERSION POLY_WRITE_CONVERSION SEG_POLY_WRITE_CONVERSION),
    }.freeze

    # @return [String] The name of this configuration. To be used by higher
    #   level classes to store information about the current PacketConfig.
    attr_accessor :name

    # @return [Hash<String=>Packet>] Hash of all the telemetry packets
    #   keyed by the packet name.
    attr_reader :telemetry

    # @return [Hash<String=>Packet>] Hash of all the command packets
    #   keyed by the packet name.
    attr_reader :commands

    # @return [Hash<String=>Hash<String=>Array<Array(String, String, String)>>>]
    #   Limits groups keyed by the name of the target which defines them and then
    #   by the group name. Each member is a three element array consisting of the
    #   target_name, packet_name, and item_name. A nested group is the member
    #   <TARGET> LIMITS_GROUP <GROUP>.
    attr_reader :limits_groups

    # @return [Array<Symbol>] The defined limits sets for all items in the
    #   packet. This will always include :DEFAULT.
    attr_reader :limits_sets

    # @return [Array<String>] Array of strings listing all the warnings
    #   that were created while parsing the configuration file.
    attr_reader :warnings

    # @return [Hash<String=>Hash<String=>Array(Packet)>>] Hash of hashes keyed
    #   first by the target name and then by the item name. This results in an
    #   array of packets containing that target and item. This structure is
    #   used to perform lookups when the packet and item are known but the
    #   packet is not.
    attr_reader :latest_data

    # @return [Hash<String=>Hash<String=>Array(OntologyMapping)>>] The ontology packets
    #   filled in from each native packet, keyed by target name and then native packet name
    attr_reader :ontology_mappings

    # @return [Hash<String=>Hash<String=>OntologyCommand>>] The translation of each generated
    #   ontology command, keyed by target name and then ontology command name
    attr_reader :ontology_commands

    # @return [Hash<String>=>Hash<Array>=>Packet] Hash keyed by target name
    # that returns a hash keyed by an array of id values. The id values resolve to the packet
    # defined by that identification. Command version
    attr_reader :cmd_id_value_hash
    attr_reader :cmd_subpacket_id_value_hash
    attr_reader :cmd_id_signature
    attr_reader :cmd_subpacket_id_signature
    attr_reader :cmd_unique_id_mode
    attr_reader :cmd_subpacket_unique_id_mode

    # @return [Hash<String>=>Hash<Array>=>Packet] Hash keyed by target name
    # that returns a hash keyed by an array of id values. The id values resolve to the packet
    # defined by that identification. Telemetry version
    attr_reader :tlm_id_value_hash
    attr_reader :tlm_subpacket_id_value_hash
    attr_reader :tlm_id_signature
    attr_reader :tlm_subpacket_id_signature
    attr_reader :tlm_unique_id_mode
    attr_reader :tlm_subpacket_unique_id_mode

    # @return [String] Language of current target (ruby or python)
    attr_reader :language

    COMMAND = "Command"
    TELEMETRY = "Telemetry"
    # Note: DERIVED is not a valid converted type. Also TIME is currently only a converted type
    CONVERTED_DATA_TYPES = [:INT, :UINT, :FLOAT, :STRING, :BLOCK, :BOOL, :OBJECT, :ARRAY, :ANY, :TIME]

    # @param descriptions [Boolean] Whether to keep packet and item descriptions.
    #   Pass false in processes that never display them (e.g. decom and
    #   interface microservices) to reduce memory on large definitions.
    def initialize(descriptions: true)
      @descriptions = descriptions
      @name = nil
      @telemetry = {}
      @commands = {}
      @limits_groups = {}
      @limits_sets = [:DEFAULT]
      # Hash of Hashes. First index by target name and then item name.
      # Returns an array of packets with that target and item.
      @latest_data = {}
      @ontology_mappings = {}
      @ontology_commands = {}
      @warnings = []
      @cmd_id_value_hash = {}
      @cmd_subpacket_id_value_hash = {}
      @cmd_id_signature = {}
      @cmd_subpacket_id_signature = {}
      @cmd_unique_id_mode = {}
      @cmd_subpacket_unique_id_mode = {}
      @tlm_id_value_hash = {}
      @tlm_subpacket_id_value_hash = {}
      @tlm_id_signature = {}
      @tlm_subpacket_id_signature = {}
      @tlm_unique_id_mode = {}
      @tlm_subpacket_unique_id_mode = {}

      # Create unknown packets
      @commands['UNKNOWN'] = {}
      @commands['UNKNOWN']['UNKNOWN'] = Packet.new('UNKNOWN', 'UNKNOWN', :BIG_ENDIAN)
      @telemetry['UNKNOWN'] = {}
      @telemetry['UNKNOWN']['UNKNOWN'] = Packet.new('UNKNOWN', 'UNKNOWN', :BIG_ENDIAN)

      reset_processing_variables()
    end

    #########################################################################
    # The following methods process a command or telemetry packet config file
    #########################################################################

    # Processes a OpenC3 configuration file and uses the keywords to build up
    # knowledge of the commands, telemetry, and limits groups.
    #
    # @param filename [String] The name of the configuration file
    # @param process_target_name [String] The target name. Pass nil when parsing
    #   an xtce file to automatically determine the target name.
    def process_file(filename, process_target_name, language = 'ruby')
      # Handle .xtce files
      extension = File.extname(filename).to_s.downcase
      if extension == ".xtce" or extension == ".xml"
        target_name = XtceParser.process(@commands, @telemetry, @warnings, filename, process_target_name, @limits_sets)
        @limits_sets.uniq!
        # XtceParser adds packets straight into @commands / @telemetry without
        # going through finish_packet, so the ID lookup metadata finish_packet
        # builds has to be built here instead. Without it Telemetry#identify
        # and Commands#identify find no hash for the target and raise on nil.
        build_xtce_id_metadata(target_name)
        return
      end

      # Partial files are included into another file and thus aren't directly processed
      return if File.basename(filename)[0] == '_' # Partials start with underscore

      @language = language
      @converted_type = nil
      @converted_bit_size = nil
      @proc_text = ''
      @building_generic_conversion = false

      process_target_name = process_target_name.upcase
      parser = ConfigParser.new("https://docs.openc3.com/docs")
      parser.instance_variable_set(:@target_name, process_target_name)
      # Used for errors raised when finishing an item
      @current_parser = parser
      # run_erb is false: ERB is only rendered once, at plugin install time
      # (TargetModel#deploy), before files are written to the targets bucket. The
      # targets_modified overlay (e.g. dynamically created packets) is never ERB
      # rendered, so it is treated as data here rather than executed as code.
      parser.parse_file(filename, false, true, false) do |keyword, params|
        if @building_generic_conversion
          case keyword
          # Complete a generic conversion
          when 'GENERIC_READ_CONVERSION_END', 'GENERIC_WRITE_CONVERSION_END'
            parser.verify_num_parameters(0, 0, keyword)
            @current_item.read_conversion =
              GenericConversion.new(@proc_text,
                                    @converted_type,
                                    @converted_bit_size) if keyword.include? "READ"
            @current_item.write_conversion =
              GenericConversion.new(@proc_text,
                                    @converted_type,
                                    @converted_bit_size) if keyword.include? "WRITE"
            @building_generic_conversion = false
            parser.set_preserve_lines(false)
          # Add the current config.line to the conversion being built
          else
            @proc_text << parser.line << "\n"
          end # case keyword

        else # not building generic conversion

          case keyword

          # Start a new packet
          when 'COMMAND'
            finish_packet()
            @current_packet = PacketParser.parse_command(parser, process_target_name, @commands, @warnings)
            @current_cmd_or_tlm = COMMAND

          when 'TELEMETRY'
            finish_packet()
            # LIMITS_GROUP is generated from the target's limits groups (see build_limits_group_packet)
            if params[1].to_s.upcase == LIMITS_GROUP_PACKET
              raise parser.error("Telemetry packet name #{LIMITS_GROUP_PACKET} is reserved for the limits groups a target defines. Rename the packet.")
            end

            @current_packet = PacketParser.parse_telemetry(parser, process_target_name, @telemetry, @latest_data, @warnings)
            @current_cmd_or_tlm = TELEMETRY

          # Select an existing packet for editing
          when 'SELECT_COMMAND', 'SELECT_TELEMETRY'
            usage = "#{keyword} <TARGET NAME> <PACKET NAME>"
            finish_packet()
            parser.verify_num_parameters(2, 2, usage)
            target_name = process_target_name
            target_name = params[0].upcase if target_name == 'SYSTEM'
            packet_name = params[1].upcase

            @current_packet = nil
            if keyword.include?('COMMAND')
              @current_cmd_or_tlm = COMMAND
              if @commands[target_name]
                @current_packet = @commands[target_name][packet_name]
              end
            else
              @current_cmd_or_tlm = TELEMETRY
              if @telemetry[target_name]
                @current_packet = @telemetry[target_name][packet_name]
              end
            end
            raise parser.error("Packet not found", usage) unless @current_packet

          # Start the creation of a new limits group
          when 'LIMITS_GROUP'
            usage = "LIMITS_GROUP <GROUP NAME>"
            parser.verify_num_parameters(1, 1, usage)
            @current_limits_group = params[0].to_s.upcase
            # The group becomes items in <TARGET> LIMITS_GROUP so a name which can't
            # is skipped, along with its LIMITS_GROUP_ITEM and NESTED_LIMITS_GROUP lines
            if (error = self.class.limits_group_name_error(@current_limits_group))
              limits_group_warning(parser, "LIMITS_GROUP #{@current_limits_group} #{error}. Skipping the group.")
              @current_limits_group = nil
            else
              (@limits_groups[process_target_name] ||= {})[@current_limits_group] ||= []
            end

          # Add a telemetry item to the limits group
          when 'LIMITS_GROUP_ITEM'
            usage = "LIMITS_GROUP_ITEM <TARGET NAME> <PACKET NAME> <ITEM NAME>"
            parser.verify_num_parameters(3, 3, usage)
            if @current_limits_group
              item = [params[0].to_s.upcase, params[1].to_s.upcase, params[2].to_s.upcase]
              # Members in a LIMITS_GROUP packet are nested groups, added with NESTED_LIMITS_GROUP
              if item[1] == LIMITS_GROUP_PACKET
                limits_group_warning(parser, "LIMITS_GROUP #{@current_limits_group} member #{item.join(' ')}: use NESTED_LIMITS_GROUP #{item[0]} #{item[2]} to nest a limits group. Skipping the member.")
              else
                @limits_groups[process_target_name][@current_limits_group] << item
              end
            end

          # Add a nested limits group to the limits group
          when 'NESTED_LIMITS_GROUP'
            usage = "NESTED_LIMITS_GROUP <GROUP NAME> or NESTED_LIMITS_GROUP <TARGET NAME> <GROUP NAME>"
            parser.verify_num_parameters(1, 2, usage)
            if @current_limits_group
              # A nested group is stored as the item which carries its rollup. A
              # group name alone is a group of this target.
              if params.length == 1
                item = [process_target_name, LIMITS_GROUP_PACKET, params[0].to_s.upcase]
              else
                item = [params[0].to_s.upcase, LIMITS_GROUP_PACKET, params[1].to_s.upcase]
              end
              # The name must be one LIMITS_GROUP accepts (the child can be installed later)
              if (error = self.class.limits_group_name_error(item[2]))
                limits_group_warning(parser, "LIMITS_GROUP #{@current_limits_group} member NESTED_LIMITS_GROUP #{item[0]} #{item[2]}: LIMITS_GROUP #{item[2]} #{error}. Skipping the member.")
              else
                @limits_groups[process_target_name][@current_limits_group] << item
              end
            end

          #######################################################################
          # All the following keywords must have a current packet defined
          #######################################################################
          when 'SELECT_ITEM', 'SELECT_PARAMETER', 'DELETE_ITEM', 'DELETE_PARAMETER', 'ITEM',\
              'PARAMETER', 'ID_ITEM', 'ID_PARAMETER', 'ARRAY_ITEM', 'ARRAY_PARAMETER', 'APPEND_ITEM',\
              'APPEND_PARAMETER', 'APPEND_ID_ITEM', 'APPEND_ID_PARAMETER', 'APPEND_ARRAY_ITEM',\
              'APPEND_ARRAY_PARAMETER', 'ALLOW_SHORT', 'HAZARDOUS', 'PROCESSOR', 'META',\
              'DISABLE_MESSAGES', 'HIDDEN', 'DISABLED', 'VIRTUAL', 'CATCHALL', 'RESTRICTED', 'ACCESSOR', 'TEMPLATE', 'TEMPLATE_BASE64', 'TEMPLATE_FILE',\
              'RESPONSE', 'ERROR_RESPONSE', 'SCREEN', 'RELATED_ITEM', 'IGNORE_OVERLAP', 'VALIDATOR', 'SUBPACKET', 'SUBPACKETIZER',\
              'STRUCTURE', 'APPEND_STRUCTURE', 'ONTOLOGY', 'MAP_TLM', 'MAP_ITEM', 'MAP_CMD', 'MAP_PARAM', 'SET_PARAM'
            raise parser.error("No current packet for #{keyword}") unless @current_packet
            check_ontology_mapping_keyword(parser, keyword)

            process_current_packet(parser, keyword, params)

          #######################################################################
          # All the following keywords must have a current item defined
          #######################################################################
          when 'STATE', 'READ_CONVERSION', 'WRITE_CONVERSION', 'POLY_READ_CONVERSION',\
              'POLY_WRITE_CONVERSION', 'SEG_POLY_READ_CONVERSION', 'SEG_POLY_WRITE_CONVERSION',\
              'GENERIC_READ_CONVERSION_START', 'GENERIC_WRITE_CONVERSION_START', 'CONVERTED_DATA', 'REQUIRED',\
              'LIMITS', 'LIMITS_STATE', 'LIMITS_RESPONSE', 'UNITS', 'FORMAT_STRING', 'DESCRIPTION', \
              'MINIMUM_VALUE', 'MAXIMUM_VALUE', 'DEFAULT_VALUE', 'OVERFLOW', 'OVERLAP', 'KEY', 'VARIABLE_BIT_SIZE',\
              'OBFUSCATE'
            raise parser.error("No current item for #{keyword}") unless @current_item
            check_ontology_mapping_keyword(parser, keyword)

            process_current_item(parser, keyword, params)

          else
            # blank config.lines will have a nil keyword and should not raise an exception
            raise parser.error("Unknown keyword '#{keyword}'") if keyword
          end # case keyword

        end # if building_generic_conversion
      end

      # Complete the last defined packet
      finish_packet()
      @current_parser = nil
    end

    # Adds the <TARGET> LIMITS_GROUP packet for the limits groups the target defines.
    # Call once all of the target's configuration files are processed.
    #
    # @param target_name [String] The target name
    def build_limits_group_packet(target_name)
      target_name = target_name.to_s.upcase
      groups = @limits_groups[target_name]
      return if groups.nil? or groups.empty?

      (@telemetry[target_name] ||= {})[LIMITS_GROUP_PACKET] = self.class.generate_limits_group_packet(target_name, groups.keys)
    end

    # Group names become item names and QuestDB column names in <TARGET> LIMITS_GROUP.
    # They follow the naming rules of LIMITS_GROUP parameters (see
    # ConfigParser#verify_parameter_naming) plus the rules of the generated items.
    #
    # @param group_name [String] Upper case group name
    # @return [String, nil] Why the name can't be a limits group, nil if it can
    def self.limits_group_name_error(group_name)
      return "cannot end with an underscore ('_')" if group_name.end_with?('_')
      return "cannot contain a double underscore ('__')" if group_name.include?('__')
      return "cannot contain double brackets ('[[' or ']]')" if group_name.include?('[[') or group_name.include?(']]')
      return "cannot contain a space (' ')" if group_name.include?(' ')
      return "cannot contain a quote (' or \")" if group_name.include?('"') or group_name.include?("'")
      return "cannot contain a curly bracket ('{' or '}')" if group_name.include?('{') or group_name.include?('}')
      return "must be #{MAX_LIMITS_GROUP_NAME_LENGTH} characters or less" if group_name.length > MAX_LIMITS_GROUP_NAME_LENGTH
      if (char = group_name[LIMITS_GROUP_COLUMN_INVALID_CHARS])
        return "cannot contain '#{char}' since the time-series database replaces it with an underscore"
      end
      return "cannot end with #{LIMITS_GROUP_ENABLED_SUFFIX}" if group_name.end_with?(LIMITS_GROUP_ENABLED_SUFFIX)
      return "is a reserved item name" if Packet::RESERVED_ITEM_NAMES.include?(group_name)
      # Packet#packet_time reads an item named PACKET_TIME instead of the received time
      return "would replace the packet time of #{LIMITS_GROUP_PACKET}" if group_name == 'PACKET_TIME'

      nil
    end

    # Builds the <TARGET> LIMITS_GROUP packet with a <GROUP> and <GROUP>_ENABLED
    # item for each group, sorted by group name. The packet is virtual so it's never
    # used to identify received data (the limits group microservice publishes it)
    # but unlike a VIRTUAL packet it stays visible and enabled in the tools.
    #
    # @param target_name [String] Target which defines the groups
    # @param group_names [Array<String>] Limits group names
    # @return [Packet]
    def self.generate_limits_group_packet(target_name, group_names)
      packet = Packet.new(target_name, LIMITS_GROUP_PACKET, :BIG_ENDIAN, "Rolled-up limits state of each limits group defined by #{target_name}")
      packet.virtual = true
      packet.hidden = false
      packet.disabled = false
      packet.define_reserved_items()
      group_names.sort.each do |group|
        item = packet.append_item(group, 8, :UINT)
        item.states = LIMITS_GROUP_STATES.dup
        item.description = "Most severe limits state of the enabled members, or DISABLED when none are, of limits group #{group}"
        item = packet.append_item("#{group}#{LIMITS_GROUP_ENABLED_SUFFIX}", 8, :UINT)
        item.states = LIMITS_GROUP_ENABLED_STATES.dup
        item.description = "Whether limits are enabled on all (TRUE), none (FALSE) or some (PARTIAL) of the members of limits group #{group}"
      end
      packet
    end

    # Convert the PacketConfig back to OpenC3 configuration files for each target
    def to_config(output_dir)
      FileUtils.mkdir_p(output_dir)

      @telemetry.each do |target_name, packets|
        next if target_name == 'UNKNOWN'

        FileUtils.mkdir_p(File.join(output_dir, target_name, 'cmd_tlm'))
        filename = File.join(output_dir, target_name, 'cmd_tlm', target_name.downcase + '_tlm.txt')
        begin
          File.delete(filename)
        rescue
          # Doesn't exist
        end
        packets.each do |packet_name, packet|
          # The limits group packet is generated from the limits groups written below,
          # and ontology packets are generated from the target's IMPLEMENTS lines
          next if packet_name == LIMITS_GROUP_PACKET or packet.ontology_generated?

          File.open(filename, 'a') do |file|
            file.puts packet.to_config(:TELEMETRY)
            file.puts ""
          end
        end
      end

      @commands.each do |target_name, packets|
        next if target_name == 'UNKNOWN'

        FileUtils.mkdir_p(File.join(output_dir, target_name, 'cmd_tlm'))
        filename = File.join(output_dir, target_name, 'cmd_tlm', target_name.downcase + '_cmd.txt')
        begin
          File.delete(filename)
        rescue
          # Doesn't exist
        end
        packets.each do |_packet_name, packet|
          next if packet.ontology_generated?

          File.open(filename, 'a') do |file|
            file.puts packet.to_config(:COMMAND)
            file.puts ""
          end
        end
      end

      # Limits groups go into the target which defines them
      @limits_groups.each do |target_name, groups|
        next if groups.empty?

        FileUtils.mkdir_p(File.join(output_dir, target_name, 'cmd_tlm'))
        filename = File.join(output_dir, target_name, 'cmd_tlm', 'limits_groups.txt')
        File.open(filename, 'w') do |file|
          groups.each do |limits_group_name, limits_group_items|
            file.puts "LIMITS_GROUP #{limits_group_name.to_s.quote_if_necessary}"
            limits_group_items.each do |item_target_name, packet_name, item_name|
              if packet_name == LIMITS_GROUP_PACKET
                if item_target_name == target_name
                  file.puts "  NESTED_LIMITS_GROUP #{item_name.to_s.quote_if_necessary}"
                else
                  file.puts "  NESTED_LIMITS_GROUP #{item_target_name.to_s.quote_if_necessary} #{item_name.to_s.quote_if_necessary}"
                end
              else
                file.puts "  LIMITS_GROUP_ITEM #{item_target_name.to_s.quote_if_necessary} #{packet_name.to_s.quote_if_necessary} #{item_name.to_s.quote_if_necessary}"
              end
            end
            file.puts ""
          end
        end
      end
    end # def to_config

    def to_xtce(output_dir, time_association_name)
      XtceConverter.convert(@commands, @telemetry, output_dir, time_association_name)
    end

    # Add current packet into hash if it exists
    def finish_packet
      finish_item()
      if @current_packet
        unless @descriptions
          @current_packet.description = nil
          # Reserved items (PACKET_TIMESECONDS, etc.) get descriptions from
          # define_reserved_items and never pass through finish_item
          @current_packet.sorted_items.each { |item| item.description = nil }
        end
        @warnings += @current_packet.check_bit_offsets
        if !@current_packet.virtual && !@current_packet.disabled && !@current_packet.catchall && @current_packet.target_name != 'UNKNOWN' && @current_packet.id_items.empty?
          type = @current_cmd_or_tlm == COMMAND ? "Command" : "Telemetry"
          @warnings << "#{type} packet #{@current_packet.target_name} #{@current_packet.packet_name} has no ID_ITEMS and will match all buffers"
        end
        if @current_cmd_or_tlm == COMMAND
          PacketParser.check_item_data_types(@current_packet)
          @commands[@current_packet.target_name][@current_packet.packet_name] = @current_packet
          unless @current_packet.virtual
            if @current_packet.subpacket
              build_id_metadata(@current_packet, @cmd_subpacket_id_value_hash, @cmd_subpacket_id_signature, @cmd_subpacket_unique_id_mode)
            else
              build_id_metadata(@current_packet, @cmd_id_value_hash, @cmd_id_signature, @cmd_unique_id_mode)
            end
          end
        else
          @telemetry[@current_packet.target_name][@current_packet.packet_name] = @current_packet
          unless @current_packet.virtual
            if @current_packet.subpacket
              build_id_metadata(@current_packet, @tlm_subpacket_id_value_hash, @tlm_subpacket_id_signature, @tlm_subpacket_unique_id_mode)
            else
              build_id_metadata(@current_packet, @tlm_id_value_hash, @tlm_id_signature, @tlm_unique_id_mode)
            end
          end
          remove_latest_data(@current_packet) if @current_packet.ontology_generated?
        end
        @current_packet = nil
        @current_item = nil
        @current_ontology_mapping = nil
      end
    end

    def dynamic_add_packet(packet, cmd_or_tlm = :TELEMETRY, affect_ids: false)
      if cmd_or_tlm == :COMMAND
        @commands[packet.target_name][packet.packet_name] = packet

        if affect_ids and not packet.virtual
          if packet.subpacket
            build_id_metadata(packet, @cmd_subpacket_id_value_hash, @cmd_subpacket_id_signature, @cmd_subpacket_unique_id_mode)
          else
            build_id_metadata(packet, @cmd_id_value_hash, @cmd_id_signature, @cmd_unique_id_mode)
          end
        end
      else
        @telemetry[packet.target_name][packet.packet_name] = packet

        # Update latest_data lookup for telemetry
        packet.sorted_items.each do |item|
          target_latest_data = @latest_data[packet.target_name]
          target_latest_data[item.name] ||= []
          latest_data_packets = target_latest_data[item.name]
          latest_data_packets << packet unless latest_data_packets.include?(packet)
        end

        if affect_ids and not packet.virtual
          if packet.subpacket
            build_id_metadata(packet, @tlm_subpacket_id_value_hash, @tlm_subpacket_id_signature, @tlm_subpacket_unique_id_mode)
          else
            build_id_metadata(packet, @tlm_id_value_hash, @tlm_id_signature, @tlm_unique_id_mode)
          end
        end
      end
    end

    # This method provides way to quickly test packet configs
    #
    # require 'openc3/packets/packet_config'
    #
    # config = <<END
    #   ...
    # END
    #
    # pc = PacketConfig.from_config(config, "MYTARGET")
    # c = pc.commands['CMDADCS']['SET_POINTING_CMD']
    # c.restore_defaults()
    # c.write("MYITEM", 5)
    # puts c.buffer.formatted
    def self.from_config(config, process_target_name, language = 'ruby')
      pc = self.new
      tf = Tempfile.new("pc.txt")
      tf.write(config)
      tf.close
      begin
        pc.process_file(tf.path, process_target_name, language)
      ensure
        tf.unlink
      end
      return pc
    end

    protected

    # Build the ID lookup metadata for every packet an XTCE file just added to
    # the given target. Packets are walked in the order XtceParser left them in,
    # which is the order the rest of COSMOS sees them, so duplicate ID values
    # resolve the same way here as they do everywhere else.
    #
    # @param target_name [String] Target the XTCE file defined, or nil if the
    #   file defined no target
    def build_xtce_id_metadata(target_name)
      return unless target_name

      @commands[target_name]&.each_value do |packet|
        next if packet.virtual

        if packet.subpacket
          build_id_metadata(packet, @cmd_subpacket_id_value_hash, @cmd_subpacket_id_signature, @cmd_subpacket_unique_id_mode)
        else
          build_id_metadata(packet, @cmd_id_value_hash, @cmd_id_signature, @cmd_unique_id_mode)
        end
      end
      @telemetry[target_name]&.each_value do |packet|
        next if packet.virtual

        if packet.subpacket
          build_id_metadata(packet, @tlm_subpacket_id_value_hash, @tlm_subpacket_id_signature, @tlm_subpacket_unique_id_mode)
        else
          build_id_metadata(packet, @tlm_id_value_hash, @tlm_id_signature, @tlm_unique_id_mode)
        end
      end
    end

    def build_id_metadata(packet, id_value_hash, id_signature_hash, unique_id_mode_hash)
      target_id_value_hash = id_value_hash[packet.target_name]
      target_id_value_hash = {} unless target_id_value_hash
      id_value_hash[packet.target_name] = target_id_value_hash
      update_id_value_hash(packet, target_id_value_hash, id_signature_hash, unique_id_mode_hash)
    end

    def update_id_value_hash(packet, target_id_value_hash, id_signature_hash, unique_id_mode_hash)
      if packet.id_items.length > 0
        key = []
        id_signature = ""
        # Accessor class AND args are part of the signature so packets in the
        # same target with different accessors -- or the same accessor class
        # configured with different args -- trigger unique_id_mode. Different
        # accessors (or same accessor, different args) decode the buffer
        # differently, so the shared hash-lookup path is unsafe.
        packet.id_items.each do |item|
          key << item.id_value
          id_signature << "__#{item.key}__#{item.bit_offset}__#{item.bit_size}__#{item.data_type}__#{packet.accessor.class.to_s}__#{packet.accessor.args.inspect}"
          # STRUCTURE-derived id_items are decoded by the parent's structure
          # accessor (see Accessor#read_item), so include that accessor's class
          # and args in the signature too.
          if item.parent_item
            parent = packet.get_item(item.parent_item)
            structure = parent.structure
            if structure
              structure_accessor = structure.accessor
              id_signature << "__#{structure_accessor.class.to_s}__#{structure_accessor.args.inspect}"
            end
          end
        end
        target_id_value_hash[key] = packet
        target_id_signature = id_signature_hash[packet.target_name]
        if target_id_signature
          if id_signature != target_id_signature
            unique_id_mode_hash[packet.target_name] = true
          end
        else
          id_signature_hash[packet.target_name] = id_signature
        end
      else
        target_id_value_hash['CATCHALL'.freeze] = packet
      end
    end

    # LATEST never resolves to a generated ontology packet. Its items can share a name
    # with a native item but use a different range.
    def remove_latest_data(packet)
      target_latest_data = @latest_data[packet.target_name]
      packet.sorted_items.each do |item|
        packets = target_latest_data[item.name]
        next unless packets

        packets.delete_if { |latest_packet| latest_packet.equal?(packet) }
        target_latest_data.delete(item.name) if packets.empty?
      end
    end

    def check_ontology_mapping_keyword(parser, keyword)
      return unless @current_ontology_mapping

      map_keyword = OntologyCommand === @current_ontology_mapping ? 'MAP_CMD' : 'MAP_TLM'
      raise parser.error("#{keyword} can't be used after #{map_keyword}") unless ONTOLOGY_MAPPING_KEYWORDS[map_keyword].include?(keyword)
    end

    # Never used to identify data, but unlike a VIRTUAL packet it stays visible in the tools
    def make_ontology_packet_virtual
      @current_packet.virtual = true
      @current_packet.hidden = false
      @current_packet.disabled = false
    end

    # Start mapping the current ontology packet from a native packet
    def start_ontology_mapping(source_name)
      make_ontology_packet_virtual()
      values = @current_ontology_mapping&.values || OntologyMapping::Values.new
      @current_ontology_mapping = OntologyMapping.new(@current_packet, values)
      target_mappings = (@ontology_mappings[@current_packet.target_name] ||= {})
      (target_mappings[source_name] ||= []) << @current_ontology_mapping
    end

    # Start mapping the current ontology command to a native command
    def start_ontology_command(native_name)
      make_ontology_packet_virtual()
      # Included in the packet's JSON so the API can tell when the native command is disabled
      @current_packet.ontology['native_command'] = native_name
      @current_ontology_mapping = OntologyCommand.new(native_name)
      (@ontology_commands[@current_packet.target_name] ||= {})[@current_packet.packet_name] = @current_ontology_mapping
    end

    def reset_processing_variables
      @current_cmd_or_tlm = nil
      @current_packet = nil
      @current_item = nil
      @current_ontology_mapping = nil
      @current_limits_group = nil
      @current_state_limits_set = nil
    end

    def process_current_packet(parser, keyword, params)
      case keyword

      # Select or delete an item in the current packet
      when 'SELECT_PARAMETER', 'SELECT_ITEM', 'DELETE_PARAMETER', 'DELETE_ITEM'
        if (@current_cmd_or_tlm == COMMAND) && (keyword.split('_')[1] == 'ITEM')
          raise parser.error("#{keyword} only applies to telemetry packets")
        end
        if (@current_cmd_or_tlm == TELEMETRY) && (keyword.split('_')[1] == 'PARAMETER')
          raise parser.error("#{keyword} only applies to command packets")
        end

        usage = "#{keyword} <#{keyword.split('_')[1]} NAME>"
        finish_item()
        parser.verify_num_parameters(1, 1, usage)
        begin
          if keyword.include?("SELECT")
            @current_item = @current_packet.get_item(params[0])
          else # DELETE
            @current_packet.delete_item(params[0])
          end
        rescue # Rescue the default exception to provide a nicer error message
          raise parser.error("#{params[0]} not found in #{@current_cmd_or_tlm.downcase} packet #{@current_packet.target_name} #{@current_packet.packet_name}", usage)
        end

      # Start a new telemetry item in the current packet
      when 'ITEM', 'PARAMETER', 'ID_ITEM', 'ID_PARAMETER', 'ARRAY_ITEM', 'ARRAY_PARAMETER',\
          'APPEND_ITEM', 'APPEND_PARAMETER', 'APPEND_ID_ITEM', 'APPEND_ID_PARAMETER',\
          'APPEND_ARRAY_ITEM', 'APPEND_ARRAY_PARAMETER', 'STRUCTURE', 'APPEND_STRUCTURE'
        start_item(parser)

      # Allow this packet to be received with less data than the defined length.
      # Items that are beyond the buffer will return nil when read.
      when 'ALLOW_SHORT'
        @current_packet.short_buffer_allowed = true

      # Mark the current command as hazardous
      when 'HAZARDOUS'
        usage = "HAZARDOUS <HAZARDOUS DESCRIPTION (Optional)>"
        parser.verify_num_parameters(0, 1, usage)
        @current_packet.hazardous = true
        @current_packet.hazardous_description = params[0] if params[0]

      # Define a processor class that will be called once when a packet is received
      when 'PROCESSOR'
        ProcessorParser.parse(parser, @current_packet, @current_cmd_or_tlm, @language)

      when 'DISABLE_MESSAGES'
        usage = "#{keyword}"
        parser.verify_num_parameters(0, 0, usage)
        @current_packet.messages_disabled = true

      # Store user defined metadata for the packet or a packet item
      when 'META'
        usage = "META <META NAME> <META VALUES (optional)>"
        parser.verify_num_parameters(1, nil, usage)
        if params.length > 1
          meta_values = params[1..-1]
        else
          meta_values = []
        end
        meta_values.each_with_index do |value, index|
          if String === value
            meta_values[index] = value.to_utf8
          end
        end
        if @current_item
          # Item META
          @current_item.meta[params[0].to_s.upcase] = meta_values
        else
          # Packet META
          @current_packet.meta[params[0].to_s.upcase] = meta_values
        end

      when 'HIDDEN'
        usage = "#{keyword}"
        parser.verify_num_parameters(0, 0, usage)
        if @current_item
          @current_item.hidden = true
        else
          @current_packet.hidden = true
        end

      when 'DISABLED'
        usage = "#{keyword}"
        parser.verify_num_parameters(0, 0, usage)
        @current_packet.hidden = true
        @current_packet.disabled = true

      when 'VIRTUAL'
        usage = "#{keyword}"
        parser.verify_num_parameters(0, 0, usage)
        @current_packet.hidden = true
        @current_packet.disabled = true
        @current_packet.virtual = true

      when 'SUBPACKET'
        usage = "#{keyword}"
        parser.verify_num_parameters(0, 0, usage)
        @current_packet.subpacket = true

      when 'RESTRICTED'
        usage = "#{keyword}"
        parser.verify_num_parameters(0, 0, usage)
        @current_packet.restricted = true

      when 'CATCHALL'
        usage = "#{keyword}"
        parser.verify_num_parameters(0, 0, usage)
        @current_packet.catchall = true

      when 'ACCESSOR', 'VALIDATOR', 'SUBPACKETIZER'
        usage = "#{keyword} <Class name> <Optional parameters> ..."
        parser.verify_num_parameters(1, nil, usage)
        begin
          keyword_equals = "#{keyword.downcase}=".to_sym
          if @language == 'ruby'
            klass = OpenC3.require_class(params[0])
            if params.length > 1
              @current_packet.public_send(keyword_equals, klass.new(@current_packet, *params[1..-1]))
            else
              @current_packet.public_send(keyword_equals, klass.new(@current_packet))
            end
          else
            if params.length > 1
              @current_packet.public_send(keyword_equals, PythonProxy.new(keyword.capitalize, params[0], @current_packet, *params[1..-1]))
            else
              @current_packet.public_send(keyword_equals, PythonProxy.new(keyword.capitalize, params[0], @current_packet))
            end
          end
        rescue Exception => e
          raise parser.error(e.formatted)
        end

      when 'TEMPLATE'
        usage = "#{keyword} <Template string>"
        parser.verify_num_parameters(1, 1, usage)
        @current_packet.template = params[0].force_encoding('ascii-8bit')

      when 'TEMPLATE_BASE64'
        usage = "#{keyword} <Template string>"
        parser.verify_num_parameters(1, 1, usage)
        @current_packet.template = Base64.decode64(params[0])

      when 'TEMPLATE_FILE'
        usage = "#{keyword} <Template file path>"
        parser.verify_num_parameters(1, 1, usage)

        begin
          @current_packet.template = parser.read_file(params[0]).force_encoding('ascii-8bit')
        rescue Exception => e
          raise parser.error(e.formatted)
        end

      when 'RESPONSE'
        usage = "#{keyword} <Target Name> <Packet Name>"
        parser.verify_num_parameters(2, 2, usage)
        if @current_cmd_or_tlm == TELEMETRY
          raise parser.error("#{keyword} only applies to command packets")
        end
        @current_packet.response = [params[0].upcase, params[1].upcase]

      when 'ERROR_RESPONSE'
        usage = "#{keyword} <Target Name> <Packet Name>"
        parser.verify_num_parameters(2, 2, usage)
        if @current_cmd_or_tlm == TELEMETRY
          raise parser.error("#{keyword} only applies to command packets")
        end
        @current_packet.error_response = [params[0].upcase, params[1].upcase]

      when 'SCREEN'
        usage = "#{keyword} <Target Name> <Screen Name>"
        parser.verify_num_parameters(2, 2, usage)
        if @current_cmd_or_tlm == TELEMETRY
          raise parser.error("#{keyword} only applies to command packets")
        end
        @current_packet.screen = [params[0].upcase, params[1].upcase]

      when 'RELATED_ITEM'
        usage = "#{keyword} <Target Name> <Packet Name> <Item Name>"
        parser.verify_num_parameters(3, 3, usage)
        if @current_cmd_or_tlm == TELEMETRY
          raise parser.error("#{keyword} only applies to command packets")
        end
        @current_packet.related_items ||= []
        @current_packet.related_items << [params[0].upcase, params[1].upcase, params[2].upcase]

      when 'IGNORE_OVERLAP'
        usage = "#{keyword}"
        parser.verify_num_parameters(0, 0, usage)
        @current_packet.ignore_overlap = true

      when 'ONTOLOGY'
        usage = "ONTOLOGY <Name> <Version> <Ontology Packet Name> <Instance Name (optional)> <Label (optional)>"
        parser.verify_num_parameters(3, 5, usage)
        @current_packet.ontology = {
          'name' => params[0].upcase, 'version' => params[1], 'packet' => params[2].upcase,
          'instance' => params[3]&.upcase, 'label' => params[4],
        }

      when 'MAP_TLM'
        usage = "MAP_TLM <Native Packet Name>"
        parser.verify_num_parameters(1, 1, usage)
        raise parser.error("MAP_TLM requires ONTOLOGY", usage) unless @current_packet.ontology and @current_cmd_or_tlm == TELEMETRY

        finish_item()
        start_ontology_mapping(params[0].upcase)

      when 'MAP_ITEM'
        usage = "MAP_ITEM <Item Name> <Native Item Name (optional)>"
        parser.verify_num_parameters(1, 2, usage)
        raise parser.error("MAP_ITEM requires MAP_TLM", usage) unless OntologyMapping === @current_ontology_mapping

        finish_item()
        item = @current_packet.items[params[0].upcase]
        raise parser.error("#{params[0]} not found in telemetry packet #{@current_packet.target_name} #{@current_packet.packet_name}", usage) unless item

        @current_item = @current_ontology_mapping.add_item(item, params[1]&.upcase)

      when 'MAP_CMD'
        usage = "MAP_CMD <Native Command Name>"
        parser.verify_num_parameters(1, 1, usage)
        raise parser.error("MAP_CMD requires ONTOLOGY", usage) unless @current_packet.ontology and @current_cmd_or_tlm == COMMAND

        finish_item()
        start_ontology_command(params[0].upcase)

      when 'MAP_PARAM'
        usage = "MAP_PARAM <Parameter Name> <Native Parameter Name>"
        parser.verify_num_parameters(2, 2, usage)
        raise parser.error("MAP_PARAM requires MAP_CMD", usage) unless OntologyCommand === @current_ontology_mapping

        @current_item = @current_ontology_mapping.map_param(params[0].upcase, params[1].upcase)

      when 'SET_PARAM'
        usage = "SET_PARAM <Native Parameter Name> <Value>"
        parser.verify_num_parameters(2, 2, usage)
        raise parser.error("SET_PARAM requires MAP_CMD", usage) unless OntologyCommand === @current_ontology_mapping

        item = @commands.dig(@current_packet.target_name, @current_ontology_mapping.native_name)&.items&.[](params[0].upcase)
        raise parser.error("#{params[0]} not found in command packet #{@current_packet.target_name} #{@current_ontology_mapping.native_name}", usage) unless item

        @current_ontology_mapping.set_param(item.name, OntologyCommand.constant(item, params[1]))
        @current_item = nil
      end

    end

    def process_current_item(parser, keyword, params)
      case keyword

      # Add a state to the current telemety item
      when 'STATE'
        StateParser.parse(parser, @current_packet, @current_cmd_or_tlm, @current_item, @warnings)

      # Apply a conversion to the current item after it is read to or
      # written from the packet
      when 'READ_CONVERSION', 'WRITE_CONVERSION'
        usage = "#{keyword} <conversion class filename> <custom parameters> ..."
        parser.verify_num_parameters(1, nil, usage)
        begin
          if @language == 'ruby'
            klass = OpenC3.require_class(params[0])
            conversion = klass.new(*params[1..(params.length - 1)])
            @current_item.public_send("#{keyword.downcase}=".to_sym, conversion)
          else
            conversion = PythonProxy.new('Conversion', params[0], *params[1..(params.length - 1)])
            @current_item.public_send("#{keyword.downcase}=".to_sym, conversion)
          end
        end

      # Apply a polynomial conversion to the current item
      when 'POLY_READ_CONVERSION', 'POLY_WRITE_CONVERSION'
        usage = "#{keyword} <C0> <C1> <C2> ..."
        parser.verify_num_parameters(1, nil, usage)
        @current_item.read_conversion = PolynomialConversion.new(*params) if keyword.include? "READ"
        @current_item.write_conversion = PolynomialConversion.new(*params) if keyword.include? "WRITE"

      # Apply a segmented polynomial conversion to the current item
      # after it is read from the telemetry packet
      when 'SEG_POLY_READ_CONVERSION'
        usage = "SEG_POLY_READ_CONVERSION <Lower Bound> <C0> <C1> <C2> ..."
        parser.verify_num_parameters(2, nil, usage)
        if !(@current_item.read_conversion &&
             SegmentedPolynomialConversion === @current_item.read_conversion)
          @current_item.read_conversion = SegmentedPolynomialConversion.new
        end
        @current_item.read_conversion.add_segment(params[0].to_f, *params[1..-1])

      # Apply a segmented polynomial conversion to the current item
      # before it is written to the telemetry packet
      when 'SEG_POLY_WRITE_CONVERSION'
        usage = "SEG_POLY_WRITE_CONVERSION <Lower Bound> <C0> <C1> <C2> ..."
        parser.verify_num_parameters(2, nil, usage)
        if !(@current_item.write_conversion &&
             SegmentedPolynomialConversion === @current_item.write_conversion)
          @current_item.write_conversion = SegmentedPolynomialConversion.new
        end
        @current_item.write_conversion.add_segment(params[0].to_f, *params[1..-1])

      # Start the definition of a generic conversion.
      # All config.lines following this config.line are considered part
      # of the conversion until an end of conversion marker is found
      when 'GENERIC_READ_CONVERSION_START', 'GENERIC_WRITE_CONVERSION_START'
        # As of COSMOS 7 the converted type and bit size are deprecated
        # but we're still allowing them to be defined as parameters for backward compatibility
        parser.verify_num_parameters(0, 2, keyword)
        @proc_text = ''
        @building_generic_conversion = true
        parser.set_preserve_lines(true)
        @converted_type = nil
        @converted_bit_size = nil
        if params[0]
          @converted_type = params[0].upcase.intern
          raise parser.error("Invalid converted_type: #{@converted_type}.") unless CONVERTED_DATA_TYPES.include? @converted_type
        end
        @converted_bit_size = Integer(params[1]) if params[1]

      # Define the converted data type, bit size, and optional array size
      # for items with read conversions (especially DERIVED items)
      when 'CONVERTED_DATA'
        usage = "CONVERTED_DATA <Converted Bit Size> <Converted Type> <Converted Array Size (optional)>"
        parser.verify_num_parameters(2, 3, usage)
        raise parser.error("#{keyword} requires a current item") unless @current_item
        raise parser.error("#{keyword} requires a current item with a conversion") unless @current_item.read_conversion or @current_item.write_conversion
        converted_bit_size = Integer(params[0])
        converted_type = params[1].upcase.intern
        raise parser.error("Invalid converted_type: #{converted_type}.") unless CONVERTED_DATA_TYPES.include? converted_type
        if @current_item.read_conversion
          @current_item.read_conversion.converted_type = converted_type
          @current_item.read_conversion.converted_bit_size = converted_bit_size
          if params[2]
            @current_item.read_conversion.converted_array_size = Integer(params[2])
          end
        end
        if @current_item.write_conversion
          @current_item.write_conversion.converted_type = converted_type
          @current_item.write_conversion.converted_bit_size = converted_bit_size
          if params[2]
            @current_item.write_conversion.converted_array_size = Integer(params[2])
          end
        end

      # Define a set of limits for the current telemetry item
      when 'LIMITS'
        limits_set = LimitsParser.parse(parser, @current_packet, @current_cmd_or_tlm, @current_item, @warnings, @language)
        @limits_sets << limits_set
        @limits_sets.uniq!
        # LIMITS_STATE keywords that follow set the state colors in this limits set
        @current_state_limits_set = @current_item.states ? limits_set : nil

      # Set the color of a state in the limits set of the previous LIMITS keyword
      when 'LIMITS_STATE'
        LimitsParser.parse_state(parser, @current_cmd_or_tlm, @current_item, @current_state_limits_set)

      # Define a response class that will be called when the limits state of the
      # current item changes.
      when 'LIMITS_RESPONSE'
        LimitsResponseParser.parse(parser, @current_item, @current_cmd_or_tlm, @language)

      # Define a printf style formatting string for the current telemetry item
      when 'FORMAT_STRING'
        FormatStringParser.parse(parser, @current_item)

      # Define the units of the current telemetry item
      when 'UNITS'
        usage = "UNITS <FULL UNITS NAME> <ABBREVIATED UNITS NAME>"
        parser.verify_num_parameters(2, 2, usage)
        @current_item.units_full = params[0]
        @current_item.units = params[1]

      # Obfuscate the parameter in logs
      when 'OBFUSCATE'
        usage = "OBFUSCATE"
        parser.verify_num_parameters(0, 0, usage)
        @current_item.obfuscate = true
        @current_packet.update_obfuscated_items_cache(@current_item)

      # Update the description for the current telemetry item
      when 'DESCRIPTION'
        usage = "DESCRIPTION <DESCRIPTION>"
        parser.verify_num_parameters(1, 1, usage)
        @current_item.description = params[0]

      # Mark the current command parameter as required.
      # This means it must be given a value and not just use its default.
      when 'REQUIRED'
        usage = "REQUIRED"
        parser.verify_num_parameters(0, 0, usage)
        if @current_cmd_or_tlm == COMMAND
          @current_item.required = true
        else
          raise parser.error("#{keyword} only applies to command parameters")
        end

      # Update the minimum value for the current command parameter
      when 'MINIMUM_VALUE'
        if @current_cmd_or_tlm == TELEMETRY
          raise parser.error("#{keyword} only applies to command parameters")
        end

        usage = "MINIMUM_VALUE <MINIMUM VALUE>"
        parser.verify_num_parameters(1, 1, usage)
        min = ConfigParser.handle_defined_constants(
          params[0].convert_to_value, @current_item.data_type, @current_item.bit_size
        )
        @current_item.range = Range.new(min, @current_item.range.end)

      # Update the maximum value for the current command parameter
      when 'MAXIMUM_VALUE'
        if @current_cmd_or_tlm == TELEMETRY
          raise parser.error("#{keyword} only applies to command parameters")
        end

        usage = "MAXIMUM_VALUE <MAXIMUM VALUE>"
        parser.verify_num_parameters(1, 1, usage)
        max = ConfigParser.handle_defined_constants(
          params[0].convert_to_value, @current_item.data_type, @current_item.bit_size
        )
        @current_item.range = Range.new(@current_item.range.begin, max)

      # Update the default value for the current command parameter
      when 'DEFAULT_VALUE'
        usage = "DEFAULT_VALUE <DEFAULT VALUE>"
        parser.verify_num_parameters(1, 1, usage)
        if (@current_item.data_type == :STRING) ||
           (@current_item.data_type == :BLOCK)
          @current_item.default = params[0]
        else
          @current_item.default = ConfigParser.handle_defined_constants(
            params[0].convert_to_value, @current_item.data_type, @current_item.bit_size
          )
        end

      # Update the overflow type for the current command parameter
      when 'OVERFLOW'
        usage = "OVERFLOW <OVERFLOW VALUE - ERROR, ERROR_ALLOW_HEX, TRUNCATE, or SATURATE>"
        parser.verify_num_parameters(1, 1, usage)
        @current_item.overflow = params[0].to_s.upcase.intern

      when 'OVERLAP'
        parser.verify_num_parameters(0, 0, 'OVERLAP')
        @current_item.overlap = true

      when 'KEY'
        parser.verify_num_parameters(1, 1, 'KEY <key or path into data>')
        @current_item.key = params[0]

      when 'VARIABLE_BIT_SIZE'
        parser.verify_num_parameters(1, 3, 'VARIABLE_BIT_SIZE <length_item_name> <length_bits_per_count = 8> <length_value_bit_offset = 0>')

        variable_bit_size = {'length_bits_per_count' => 8, 'length_value_bit_offset' => 0}
        variable_bit_size['length_item_name'] = params[0].upcase
        variable_bit_size['length_bits_per_count'] = Integer(params[1]) if params[1]
        variable_bit_size['length_value_bit_offset'] = Integer(params[2]) if params[2]

        @current_item.variable_bit_size = variable_bit_size
      end
    end

    def start_item(parser)
      finish_item()
      @current_item = PacketItemParser.parse(parser, self, @current_packet, @current_cmd_or_tlm, @warnings)
    end

    # Finish updating packet item
    def finish_item
      if @current_ontology_mapping
        @current_item = nil
      elsif @current_item
        @current_item.description = nil unless @descriptions
        @current_packet.set_item(@current_item)
        if @current_cmd_or_tlm == TELEMETRY
          target_latest_data = @latest_data[@current_packet.target_name]
          target_latest_data[@current_item.name] ||= []
          latest_data_packets = target_latest_data[@current_item.name]
          latest_data_packets << @current_packet unless latest_data_packets.include?(@current_packet)
        end
        @current_item = nil
      end
      @current_state_limits_set = nil
    end

    # Skipping a limits group isn't fatal, but log it since parser warnings aren't shown on install
    def limits_group_warning(parser, message)
      message = "#{message} (#{parser.filename}:#{parser.line_number})"
      @warnings << message
      Logger.warn(message)
    end
  end
end
