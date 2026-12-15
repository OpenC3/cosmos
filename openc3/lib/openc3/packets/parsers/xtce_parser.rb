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

require 'nokogiri'

module OpenC3
  class XtceParser
    # Like OpenStruct, without the methods OpenStruct defines on every instance, which
    # are slow to create and to garbage collect in a large file
    class XtceObject
      def initialize
        @values = {}
      end

      def [](name)
        @values[name.to_sym]
      end

      def []=(name, value)
        @values[name.to_sym] = value
      end

      def method_missing(name, *args)
        if name.end_with?('=')
          @values[name.to_s.chomp('=').to_sym] = args[0]
        else
          @values[name]
        end
      end

      def respond_to_missing?(_name, _include_private = false)
        true
      end
    end

    PacketElement = Struct.new(:element, :target_name, :cmd_or_tlm, :position, :state)

    # Definitions by name, in the order the file declares them. XTCE scopes names to a
    # SpaceSystem, so one name can have several definitions. A packet uses the last one
    # before it, as it did when packets were built while the file was read, or the
    # first one after it when none comes before.
    class Definitions
      def initialize
        @definitions = {}
      end

      def add(name, position, value)
        (@definitions[name] ||= []) << [position, value]
      end

      def find(name, position)
        definitions = @definitions[name]
        return nil unless definitions
        return definitions[0][1] if definitions.length == 1

        definitions.reverse_each { |defined_at, value| return value if defined_at <= position }
        definitions[0][1]
      end
    end

    # Packet#define re-sorts all the items whenever one is defined out of order, which
    # every item copied by a ContainerRefEntry is. Sort once in finish_packet instead.
    class UnsortedItems < Array
      def sort
        self
      end
    end

    attr_accessor :current_target_name

    # The target the file defined, still readable after parsing finishes.
    # current_target_name is cleared by reset_processing_variables.
    attr_reader :parsed_target_name

    # Processes a XTCE formatted OpenC3 configuration file
    #
    # @param commands [Hash<String=>Packet>] Hash of all the command packets
    #   keyed by the packet name.
    # @param telemetry [Hash<String=>Packet>] Hash of all the telemetry packets
    #   keyed by the packet name.
    # @param warnings [Array<String>] Array of strings listing all the warnings
    #   that were created while parsing the configuration
    # @param filename [String] The name of the configuration file
    # @param target_name [String] Override the target name found in the XTCE file
    # @return [String] The target name the packets were added under. The caller
    #   needs this to build the ID lookup metadata for those packets.
    def self.process(commands, telemetry, warnings, filename, target_name = nil)
      XtceParser.new(commands, telemetry, warnings, filename, target_name).parsed_target_name
    end

    def self.reverse_packet_order(target_name, cmd_or_tlm_hash)
      if cmd_or_tlm_hash[target_name]
        packets = []
        names_to_remove = []
        cmd_or_tlm_hash[target_name].each do |packet_name, packet|
          packets << packet
          names_to_remove << packet_name
        end
        cmd_or_tlm_hash[target_name].length.times do |i|
          cmd_or_tlm_hash[target_name].delete(names_to_remove[i])
        end
        packets.reverse_each do |packet|
          cmd_or_tlm_hash[target_name][packet.packet_name] = packet
        end
      end
    end

    private

    def initialize(commands, telemetry, warnings, filename, target_name = nil)
      reset_processing_variables()
      @commands = commands
      @telemetry = telemetry
      @warnings = warnings
      @current_packet = nil
      parse(filename, target_name)
    end

    def parse(filename, target_name)
      # Fortify complains about Path Manipulation here
      # We have previously validated the file is a .xtce file in packet_config
      # The file is opened read-only and then immediately parsed by Nokogiri
      doc = File.open(filename) { |f| Nokogiri::XML(f, nil, nil, Nokogiri::XML::ParseOptions::STRICT | Nokogiri::XML::ParseOptions::NOBLANKS | Nokogiri::XML::ParseOptions::HUGE) }
      # Determine the @current_target_name
      xtce_process_element(doc.root)
      @current_target_name = target_name if target_name
      doc.root.children.each do |child|
        xtce_recurse_element(child) do |element|
          xtce_process_element(element)
        end
      end
      finish_packet()

      # Build packets once every type and parameter has been read, since XTCE can
      # reference definitions that come later in the file
      @building_packets = true
      @packet_elements.each { |packet_element| build_packet(packet_element) }

      # Remove abstract
      if @commands[@current_target_name]
        @commands[@current_target_name].delete_if { |packet_name, packet| packet.abstract }
      end
      if @telemetry[@current_target_name]
        @telemetry[@current_target_name].delete_if { |packet_name, packet| packet.abstract }
      end

      # Reverse order of packets for the target so ids work correctly
      XtceParser.reverse_packet_order(@current_target_name, @commands)
      XtceParser.reverse_packet_order(@current_target_name, @telemetry)

      @parsed_target_name = @current_target_name
      reset_processing_variables()
    end

    # Add current packet into hash if it exists
    def finish_packet
      if @current_packet
        @current_packet.instance_variable_set(:@sorted_items, Array.new(@current_packet.sorted_items).sort)
        @warnings.concat(@current_packet.check_bit_offsets)
        set_packet_endianness()
        if @current_cmd_or_tlm == PacketConfig::COMMAND
          PacketParser.check_item_data_types(@current_packet)
          @commands[@current_packet.target_name][@current_packet.packet_name] = @current_packet
        else
          @telemetry[@current_packet.target_name][@current_packet.packet_name] = @current_packet
        end
        @current_packet = nil
      end
    end

    def set_packet_endianness
      item_endianness = @current_packet.sorted_items.collect do |item|
        # Ignore OpenC3 reserved items
        next if Packet::RESERVED_ITEM_NAMES.include?(item.name)

        # Strings and Blocks endianness don't matter so ignore them
        item.endianness if item.data_type != :STRING && item.data_type != :BLOCK
      end
      # Compact to get rid of nils from skipping Strings and Blocks
      # Uniq to get rid of duplicates which results in an array of 1 or 2 items
      item_endianness = item_endianness.compact.uniq
      if item_endianness.length == 1 # All items have the same endianness
        # default_endianness is read_only since it affects how items are added
        # thus we have to use instance_variable_set here to override it
        @current_packet.instance_variable_set(:@default_endianness, item_endianness[0])
      end
    end

    def reset_processing_variables
      @current_target_name = nil
      @current_cmd_or_tlm = nil
      @current_type = nil
      @current_meta_command = nil
      @current_parameter = nil
      @current_argument = nil
      @parameter_types = Definitions.new
      @argument_types = Definitions.new
      @parameters = Definitions.new
      @arguments = {}
      @containers = {}
      @packet_elements = []
      @packet_elements_by_name = {}
      @building_packets = false
      @position = 0
      @ignored_elements = {}
    end

    def build_packet(packet_element)
      return if !packet_element || packet_element.state == :built
      raise "Circular reference to #{packet_element.element.name}: #{packet_element.element['name']}" if packet_element.state == :building

      packet_element.state = :building
      saved = [@current_packet, @current_target_name, @current_cmd_or_tlm, @position]
      @current_packet = nil
      @current_target_name = packet_element.target_name
      @current_cmd_or_tlm = packet_element.cmd_or_tlm
      @position = packet_element.position
      xtce_recurse_element(packet_element.element) do |element|
        xtce_process_element(element)
      end
      finish_packet()
      @current_packet, @current_target_name, @current_cmd_or_tlm, @position = saved
      packet_element.state = :built
    end

    # Where a definition read now sits among the definitions and packets. While
    # packets are built this is the position of the packet being built.
    def definition_position
      @position += 1 unless @building_packets
      @position
    end

    # MetaCommand names are looked up by target, like @commands, because a
    # BaseMetaCommand refers to a MetaCommand in its own SpaceSystem
    def packet_element_key(element_name, name)
      if element_name == 'MetaCommand'
        [element_name, @current_target_name, name.to_s.upcase]
      else
        [element_name, name]
      end
    end

    def create_new_type(element)
      current_type = XtceObject.new
      element.attributes.each do |att_name, att|
        current_type[att.name] = att.value
      end
      if /Argument/.match?(element.name)
        @argument_types.add(element["name"], definition_position(), current_type)
      else
        @parameter_types.add(element["name"], definition_position(), current_type)
      end
      current_type
    end

    XTCE_IGNORED_ELEMENTS = ['text', 'Alias', 'Header']

    # Namespace COSMOS writes its own item names into when the XTCE name had to differ
    COSMOS_ALIAS_NAMESPACE = 'COSMOS'

    def xtce_process_element(element)
      if XTCE_IGNORED_ELEMENTS.include?(element.name)
        return false
      end

      if !@building_packets && (element.name == 'SequenceContainer' || element.name == 'MetaCommand')
        packet_element = PacketElement.new(element, @current_target_name, @current_cmd_or_tlm, definition_position(), nil)
        @packet_elements << packet_element
        @packet_elements_by_name[packet_element_key(element.name, element['name'])] ||= packet_element
        return false
      end

      case element.name
      when 'SpaceSystem'
        @current_target_name = element["name"].to_s.upcase

      when 'TelemetryMetaData'
        finish_packet()
        @current_cmd_or_tlm = PacketConfig::TELEMETRY

      when 'CommandMetaData'
        finish_packet()
        @current_cmd_or_tlm = PacketConfig::COMMAND

      when 'ParameterTypeSet', 'EnumerationList', 'ParameterSet', 'ContainerSet',
        'EntryList', 'DefaultCalibrator', 'DefaultAlarm', 'RestrictionCriteria',
        'ComparisonList', 'MetaCommandSet', 'ArgumentTypeSet', 'ArgumentList',
        'ArgumentAssignmentList', 'LocationInContainerInBits', 'ReferenceTime',
        'AncillaryDataSet', 'AncillaryData'
        # Do Nothing

      when 'ErrorDetectCorrect'
        # TODO: Setup an algorithm to calculate the CRC
        exponents = []
        xtce_recurse_element(element) do |crc_element|
          if crc_element.name == 'CRC'
            xtce_recurse_element(crc_element) do |poly_element|
              if poly_element['Polynomial']
                xtce_recurse_element(poly_element) do |term_element|
                  if term_element['Term']
                    exponents << term_element['exponent'].to_i
                  end
                  true
                end
              end
              true
            end
          end
          true
        end
        @current_type.xtce_encoding = 'IntegerDataEncoding'
        @current_type.signed = 'false'
        @current_type.encoding = 'unsigned'
        return false # Already recursed

      when 'EnumeratedParameterType', 'EnumeratedArgumentType',
        'IntegerParameterType', 'IntegerArgumentType',
        'FloatParameterType', 'FloatArgumentType',
        'StringParameterType', 'StringArgumentType',
        'BinaryParameterType', 'BinaryArgumentType',
        'BooleanParameterType', 'BooleanArgumentType',
        'AbsoluteTimeParameterType', 'AbsoluteTimeArgumentType',
        'RelativeTimeParameterType', 'RelativeTimeArgumentType'
        @current_type = create_new_type(element)
        @current_type.endianness = :BIG_ENDIAN

        case element.name
        when 'EnumeratedParameterType', 'EnumeratedArgumentType'
          @current_type.xtce_encoding = 'IntegerDataEncoding'
          @current_type.sizeInBits = 8 # This is undocumented but appears to be the design
        when 'IntegerParameterType', 'IntegerArgumentType'
          @current_type.xtce_encoding = 'IntegerDataEncoding'
          @current_type.sizeInBits = 32
        when 'FloatParameterType', 'FloatArgumentType'
          @current_type.xtce_encoding = 'FloatDataEncoding'
          @current_type.sizeInBits = 32
        when 'StringParameterType', 'StringArgumentType'
          @current_type.xtce_encoding = 'StringDataEncoding'
        when 'BinaryParameterType', 'BinaryArgumentType'
          @current_type.xtce_encoding = 'BinaryDataEncoding'
          @current_type.sizeInBits = 8 # This is undocumented but appears to be the design
        when 'BooleanParameterType', 'BooleanArgumentType'
          @current_type.xtce_encoding = 'StringDataEncoding'
          @current_type.sizeInBits = 8 # This is undocumented but appears to be the design
          @current_type.states ||= {}
          if element.attributes['zeroStringValue'] && element.attributes['oneStringValue']
            @current_type.states[element.attributes['zeroStringValue'].value] = 0
            @current_type.states[element.attributes['oneStringValue'].value] = 1
          else
            @current_type.states['FALSE'] = 0
            @current_type.states['TRUE'] = 1
          end
        # No defaults for the time types
        # when 'AbsoluteTimeParameterType', 'AbsoluteTimeArgumentType',
        # when'RelativeTimeParameterType', 'RelativeTimeArgumentType'
        end

      when 'ArrayParameterType', 'ArrayArgumentType'
        @current_type = create_new_type(element)

      when 'ByteOrderList'
        byte_list = []
        xtce_recurse_element(element) do |block_element|
          if block_element.name == 'Byte'
            if block_element['byteSignificance']
              byte_list << block_element['byteSignificance'].to_i
            end
          end
          true
        end
        if byte_list[0] == 0
          # Little endian will always start with 0 - Its ok if a single byte item is marked little endian
          @current_type.endianness = :LITTLE_ENDIAN
        end

        # Verify ordering of byte list is supported
        if byte_list[0] >= byte_list[-1]
          ordered_byte_list = byte_list.reverse
        else
          ordered_byte_list = byte_list.clone
        end
        if ordered_byte_list[0] != 0
          msg = "Invalid ByteOrderList detected: #{byte_list.join(", ")}"
          Logger.instance.warn msg
          @warnings << msg
        else
          previous_byte = nil
          ordered_byte_list.each do |byte|
            if previous_byte
              if byte - previous_byte != 1
                msg = "Invalid ByteOrderList detected: #{byte_list.join(", ")}"
                Logger.instance.warn msg
                @warnings << msg
                break
              end
            end
            previous_byte = byte
          end
        end

        return false # Already recursed

      when 'SizeInBits'
        xtce_recurse_element(element) do |block_element|
          if block_element.name == 'FixedValue'
            @current_type.sizeInBits = xtce_integer(block_element.text)
            false
          else
            true
          end
        end
        return false # Already recursed

      when 'UnitSet'
        xtce_recurse_element(element) do |block_element|
          if block_element.name == 'Unit'
            units = block_element.text.to_s
            description = block_element['description'].to_s
            description = units if description.empty?
            units = description if units.empty?

            @current_type.units ||= ''
            if @current_type.units.empty?
              @current_type.units << units
            else
              @current_type.units << ('/' + units)
            end
            @current_type.units << "^#{block_element['power']}" if block_element['power']

            @current_type.units_full ||= ''
            if @current_type.units_full.empty?
              @current_type.units_full << description
            else
              @current_type.units_full << ('/' + description)
            end
          end
          true
        end
        return false # Already recursed

      when 'PolynomialCalibrator'
        xtce_recurse_element(element) do |block_element|
          if block_element.name == 'Term'
            exponent = Float(block_element['exponent']).to_i
            @current_type.conversion ||= PolynomialConversion.new()
            @current_type.conversion.coeffs[exponent] = Float(block_element['coefficient'])
            @current_type.conversion.coeffs.each_with_index do |value, index|
              @current_type.conversion.coeffs[index] = 0.0 if value.nil?
            end
          end
          true
        end
        return false # Already recursed

      when 'StaticAlarmRanges'
        # Limits missing from the ranges are left undefined (nil)
        xtce_recurse_element(element) do |block_element|
          if block_element.name == 'WarningRange'
            @current_type.limits ||= [nil, nil, nil, nil]
            @current_type.limits[1] = Float(block_element['minInclusive']) if block_element['minInclusive']
            @current_type.limits[2] = Float(block_element['maxInclusive']) if block_element['maxInclusive']
          elsif block_element.name == 'CriticalRange'
            @current_type.limits ||= [nil, nil, nil, nil]
            @current_type.limits[0] = Float(block_element['minInclusive']) if block_element['minInclusive']
            @current_type.limits[3] = Float(block_element['maxInclusive']) if block_element['maxInclusive']
          end
          true
        end
        return false # Already recursed

      when "ValidRange"
        @current_type.minInclusive = element['minInclusive']
        @current_type.maxInclusive = element['maxInclusive']

      when 'Enumeration'
        @current_type.states ||= {}
        @current_type.states[element['label']] = xtce_integer(element['value'])

      when 'Encoding'
        if element.attributes['units']
          @current_type.units_full = element.attributes['units'].value
          # Could do a better job mapping units to abbreviations
          @current_type.units = element.attributes['units'].value[0]
        end
        # TODO: Not sure if this is correct
        # if @current_type.attributes['scale'] || @current_type.attributes['offset']
        #   @current_type.conversion ||= PolynomialConversion.new()
        #   if @current_type.attributes['offset']
        #     @current_type.conversion.coeffs[0] = @current_type.attributes['offset']
        #   end
        #   if @current_type.attributes['scale']
        #     @current_type.conversion.coeffs[1] = @current_type.attributes['scale']
        #   end
        # end

      when 'Epoch'
        # TODO: How to handle this ... it affects the conversion applied

      when 'IntegerDataEncoding', 'FloatDataEncoding', 'StringDataEncoding', 'BinaryDataEncoding'
        @current_type.xtce_encoding = element.name
        element.attributes.each do |att_name, att|
          @current_type[att.name] = att.value
        end
        @current_type.sizeInBits = 8 unless element.attributes['sizeInBits']
        # The XTCE schema default for IntegerDataEncoding/@encoding is 'unsigned'.
        # The encoding describes the raw bits, which is what the COSMOS data type
        # represents, so it decides INT vs UINT regardless of the type's signed attribute.
        # StringDataEncoding also has an encoding attribute (e.g. UTF-8) so only
        # apply this default to integers.
        if element.name == 'IntegerDataEncoding' && !element.attributes['encoding']
          @current_type.encoding = 'unsigned'
        end

        case element.attributes['byteOrder'].to_s
        when 'mostSignificantByteFirst'
          @current_type.endianness = :BIG_ENDIAN
        when 'leastSignificantByteFirst'
          @current_type.endianness = :LITTLE_ENDIAN
        end

        # Ensure if the encoding is a string we convert state values to strings
        if @current_type.xtce_encoding == 'StringDataEncoding' && @current_type.states
          @current_type.states.transform_values!(&:to_s)
        end

      when 'Parameter'
        @current_parameter = XtceObject.new
        element.attributes.each do |att_name, att|
          @current_parameter[att.name] = att.value
        end
        @parameters.add(element["name"], definition_position(), @current_parameter)

      when 'Argument'
        @current_argument = XtceObject.new
        element.attributes.each do |att_name, att|
          @current_argument[att.name] = att.value
        end
        @arguments[element["name"]] = @current_argument

      when 'AliasSet'
        # COSMOS records the original item name here whenever it had to write a different
        # one: a name containing characters XTCE forbids, or the CMD_ prefix that keeps a
        # command ID item from colliding with a telemetry parameter of the same name.
        # Restoring it means a name survives an export / import round trip. References
        # elsewhere in the document still use the XTCE name, which is what the parameter
        # and argument lookups are keyed by, so nothing else has to change.
        cosmos_alias = element.elements.find do |child|
          child.name == 'Alias' && child['nameSpace'] == COSMOS_ALIAS_NAMESPACE
        end
        if cosmos_alias and cosmos_alias['alias']
          case element.parent&.name
          when 'Parameter'
            @current_parameter&.cosmos_name = cosmos_alias['alias']
          when 'Argument'
            @current_argument&.cosmos_name = cosmos_alias['alias']
          else
            # Do Nothing - COSMOS also writes aliases on SequenceContainer, MetaCommand
            # and SpaceSystem to carry the original packet and target names. Those are
            # not restored: a packet is registered under its name as soon as it is
            # created, so renaming it here would leave the registration disagreeing.
          end
        end

      when 'ParameterProperties'
        element.attributes.each do |att_name, att|
          @current_parameter[att.name] = att.value
        end

      when "SequenceContainer"
        finish_packet()
        @current_packet = Packet.new(@current_target_name, element['name'], :BIG_ENDIAN, element['shortDescription'])
        @current_packet.instance_variable_set(:@sorted_items, UnsortedItems.new(@current_packet.sorted_items))
        @current_packet.abstract = ConfigParser.handle_true_false_nil(element['abstract'])
        @containers[element['name']] = @current_packet
        PacketParser.finish_create_telemetry(@current_packet, @telemetry, {}, @warnings)

        # Need to check for a BaseContainer now because if we hit it later it will be too late
        xtce_handle_base_container('BaseContainer', element)

      when 'LongDescription'
        if @current_packet && !@current_packet.description
          @current_packet.description = element.text
        end

      when 'ParameterRefEntry', 'ArgumentRefEntry', 'ArrayParameterRefEntry', 'ArrayArgumentRefEntry'
        process_ref_entry(element)
        return false # Already recursed

      when 'ContainerRefEntry'
        xtce_handle_base_container('ContainerRefEntry', element)

      when 'BaseContainer'
        # Handled in SequenceContainer/CommandContainer

      when 'BaseMetaCommand'
        # Handled in MetaCommand

      when 'Comparison'
        # Need to set ID value for item. The reference is the XTCE name, which is not the
        # item's name when an alias restored the original.
        parameter = @parameters.find(element['parameterRef'], @position)
        item = @current_packet.get_item(parameter ? cosmos_item_name(parameter) : element['parameterRef'])
        item.id_value = xtce_comparison_value(item, element)
        if @current_cmd_or_tlm == PacketConfig::COMMAND
          item.default = item.id_value
        end
        @current_packet.update_id_items(item)

      when 'MetaCommand'
        finish_packet()
        @current_packet = Packet.new(@current_target_name, element['name'], :BIG_ENDIAN, element['shortDescription'])
        @current_packet.instance_variable_set(:@sorted_items, UnsortedItems.new(@current_packet.sorted_items))
        @current_packet.abstract = ConfigParser.handle_true_false_nil(element['abstract'])
        PacketParser.finish_create_command(@current_packet, @commands, @warnings)

        # Need to check for a BaseContainer now because if we hit it later it will be too late
        xtce_handle_base_container('BaseMetaCommand', element)

      when 'CommandContainer'
        @containers[element['name']] = @current_packet

        # Need to check for a BaseContainer now because if we hit it later it will be too late
        xtce_handle_base_container('BaseContainer', element)

      when 'ArgumentAssignment'
        # Need to set ID value for item, by the item's name rather than the XTCE name
        argument = @arguments[element['argumentName']]
        item = @current_packet.get_item(argument ? cosmos_item_name(argument) : element['argumentName'])
        value = element['argumentValue']
        if item.states && item.states[value.to_s.upcase]
          item.id_value = item.states[value.to_s.upcase]
          item.default = item.id_value
        else
          item.id_value = xtce_integer(value)
          item.default = item.id_value
        end
        @current_packet.update_id_items(item)

      else
        puts "  Ignoring Unknown: <#{element.name}>" unless @ignored_elements[element.name]
        @ignored_elements[element.name] = true

      end # case element.name

      return true # Recurse further
    end

    # The raw ID value a Comparison sets. useCalibratedValue defaults to true, which makes
    # the value an enumeration label for an enumerated parameter. A value that isn't a
    # label is read as a raw integer, which is what older COSMOS exports wrote.
    def xtce_comparison_value(item, element)
      value = element['value'].to_s
      use_calibrated = element['useCalibratedValue'].to_s.downcase != 'false'
      if use_calibrated && item.states&.key?(value.upcase)
        return item.states[value.upcase]
      end

      begin
        xtce_integer(value)
      rescue ArgumentError
        if use_calibrated
          raise ArgumentError, "Comparison value '#{value}' for #{item.name} is not a state of #{item.name} or an integer"
        else
          raise ArgumentError, "Comparison value '#{value}' for #{item.name} is not an integer (useCalibratedValue is false)"
        end
      end
    end

    # XTCE integers are base 10 unless prefixed by 0x, 0o, or 0b. Ruby's Integer() would
    # read a leading zero as octal. Values already converted (e.g. a default sizeInBits)
    # pass through.
    def xtce_integer(value)
      return value if value.is_a?(Integer)

      if value.to_s.strip.match?(/\A[+-]?0[xob]/i)
        Integer(value)
      else
        Integer(value, 10)
      end
    end

    # The COSMOS name of a parameter / argument: its alias when the XTCE name had to
    # differ from it, otherwise the XTCE name itself
    def cosmos_item_name(object)
      object.cosmos_name || object.name
    end

    def process_ref_entry(element)
      reference_location, bit_offset = xtce_handle_location_in_container_in_bits(element)
      object, type, data_type, array_type = get_object_types(element)
      item_name = cosmos_item_name(object)
      bit_size = xtce_integer(type.sizeInBits)
      if array_type
        array_bit_size = process_array_type(element, bit_size)
      else
        array_bit_size = nil # in define_item, nil indicates the item is not an array
      end

      if bit_offset
        case reference_location
        when 'containerStart'
          item = @current_packet.define_item(item_name, bit_offset, bit_size, data_type, array_bit_size, type.endianness) # overflow = :ERROR, format_string = nil, read_conversion = nil, write_conversion = nil, id_value = nil)
        when 'containerEnd'
          item = @current_packet.define_item(item_name, -bit_offset, bit_size, data_type, array_bit_size, type.endianness) # overflow = :ERROR, format_string = nil, read_conversion = nil, write_conversion = nil, id_value = nil)
        when 'previousEntry', nil
          # Packet#length is bytes while the location is bits, so the offset is measured
          # from the end of what has been defined so far in bits
          item = @current_packet.define_item(item_name, (@current_packet.length * 8) + bit_offset, bit_size, data_type, array_bit_size, type.endianness) # overflow = :ERROR, format_string = nil, read_conversion = nil, write_conversion = nil, id_value = nil)
        when 'nextEntry'
          raise 'nextEntry is not supported'
        end
      else
        item = @current_packet.append_item(item_name, bit_size, data_type, array_bit_size, type.endianness) # overflow = :ERROR, format_string = nil, read_conversion = nil, write_conversion = nil, id_value = nil)
      end

      item.description = type.shortDescription if type.shortDescription
      item.states = type.states if type.states
      set_units(item, type)
      set_conversion(item, type, data_type)
      set_min_max_default(item, type, data_type)
      set_limits(item, type)
    end

    def get_object_types(element)
      array_type = nil
      if /Parameter/.match?(element.name)
        # Look up the parameter and parameter type
        parameter = @parameters.find(element['parameterRef'], @position)
        raise "parameterRef #{element['parameterRef']} not found (parameter lookup)" unless parameter

        parameter_type = @parameter_types.find(parameter.parameterTypeRef, @position)
        raise "parameterTypeRef #{parameter.parameterTypeRef} not found (parameter type lookup)" unless parameter_type

        if element.name == 'ArrayParameterRefEntry'
          array_type = parameter_type
          parameter_type = @parameter_types.find(array_type.arrayTypeRef, @position)
          raise "arrayTypeRef #{parameter.arrayTypeRef} not found (array parameter type)" unless parameter_type
        end
        refName = 'parameterRef'
        object = parameter
        type = parameter_type
      else
        # Look up the argument and argument type
        if element.name == 'ArrayArgumentRefEntry'
          # XTCE 1.2 requires argumentRef on ArrayArgumentRefEntry. Older XTCE
          # (1.0/1.1) and files exported by prior COSMOS versions used parameterRef
          # here (a defect in those schemas), so accept it as a fallback.
          refName = element['argumentRef'] ? 'argumentRef' : 'parameterRef'
          argument = @arguments[element[refName]]
          raise "#{refName} #{element[refName]} not found (array argument lookup)" unless argument

          argument_type = @argument_types.find(argument.argumentTypeRef, @position)
          raise "argumentTypeRef #{argument.argumentTypeRef} not found (array argument type lookup)" unless argument_type

          array_type = argument_type
          argument_type = @argument_types.find(array_type.arrayTypeRef, @position)
          raise "arrayTypeRef #{array_type.arrayTypeRef} not found (array argument element type)" unless argument_type
        else
          argument = @arguments[element['argumentRef']]
          raise "argumentRef #{element['argumentRef']} not found (argument lookup)" unless argument

          argument_type = @argument_types.find(argument.argumentTypeRef, @position)
          raise "argumentTypeRef #{argument.argumentTypeRef} not found (argument type lookup)" unless argument_type

          refName = 'argumentRef'
        end
        object = argument
        type = argument_type
      end

      data_type = get_data_type(type)
      raise "Referenced Parameter/Argument has no xtce_encoding: #{element[refName]}" unless data_type

      return [object, type, data_type, array_type]
    end

    def process_array_type(element, bit_size)
      array_num_items = 1
      # Need to determine dimensions
      xtce_recurse_element(element) do |block_element|
        if block_element.name == 'Dimension'
          starting_index = 0
          ending_index = 0
          block_element.children.each do |child_element|
            if child_element.name == 'StartingIndex'
              child_element.children.each do |child_element2|
                if child_element2.name == 'FixedValue'
                  starting_index = child_element2.text.to_i
                end
              end
            elsif child_element.name == 'EndingIndex'
              child_element.children.each do |child_element2|
                if child_element2.name == 'FixedValue'
                  ending_index = child_element2.text.to_i
                end
              end
              array_num_items *= ((ending_index - starting_index).abs + 1)
            end
            false # Don't recurse again
          end
          false # Don't recurse again
        else
          true # Keep recursing
        end
      end
      array_num_items * bit_size
    end

    def get_data_type(type)
      data_type = nil
      case type.xtce_encoding
      when 'IntegerDataEncoding'
        # The COSMOS data type describes the raw bits, which is what the XTCE
        # encoding describes. The signed attribute describes the engineering
        # value, so only fall back to it when there is no encoding, e.g. an
        # IntegerParameterType without an IntegerDataEncoding.
        if type.encoding
          data_type = (type.encoding == 'unsigned') ? :UINT : :INT
        elsif type.signed == 'false'
          data_type = :UINT
        else
          data_type = :INT
        end
      when 'FloatDataEncoding'
        data_type = :FLOAT
      when 'StringDataEncoding'
        data_type = :STRING
      when 'BinaryDataEncoding'
        data_type = :BLOCK
      end
      data_type
    end

    def set_units(item, type)
      if type.units && type.units_full
        item.units = type.units
        item.units_full = type.units_full
      end
    end

    def set_conversion(item, type, data_type)
      if type.conversion && type.conversion.class == PolynomialConversion
        if @current_cmd_or_tlm == PacketConfig::COMMAND
          item.write_conversion = type.conversion
        else
          item.read_conversion = type.conversion
        end
      end
    end

    def set_min_max_default(item, type, data_type)
      return unless @current_cmd_or_tlm == PacketConfig::COMMAND

      # Need to set min, max, and default
      if data_type == :INT || data_type == :UINT
        if data_type == :INT
          item.range = (-(2**(xtce_integer(type.sizeInBits) - 1)))..((2**(xtce_integer(type.sizeInBits) - 1)) - 1)
        else
          item.range = 0..((2**xtce_integer(type.sizeInBits)) - 1)
        end
        if type.minInclusive && type.maxInclusive
          item.range = xtce_integer(type.minInclusive)..xtce_integer(type.maxInclusive)
        end
        if item.array_size
          item.default = []
        else
          item.default = 0
          if item.states && item.states[type.initialValue.to_s.upcase]
            item.default = Integer(item.states[type.initialValue.to_s.upcase])
          else
            item.default = xtce_integer(type.initialValue) if type.initialValue
          end
        end
      elsif data_type == :FLOAT
        if xtce_integer(type.sizeInBits) == 32
          item.range = -3.402823e38..3.402823e38
        else
          item.range = -Float::MAX..Float::MAX
        end
        if type.minInclusive && type.maxInclusive
          item.range = Float(type.minInclusive)..Float(type.maxInclusive)
        end
        if item.array_size
          item.default = []
        else
          item.default = 0.0
          item.default = Float(type.initialValue) if type.initialValue
        end
      elsif data_type == :STRING || data_type == :BLOCK
        if item.array_size
          item.default = []
        else
          if type.initialValue
            if data_type == :BLOCK
              # Binary initialValue is xs:hexBinary (raw hex, optional 0x prefix)
              begin
                item.default = type.initialValue.hex_to_byte_string
              rescue ArgumentError, TypeError => e
                raise "#{item.name} initialValue '#{type.initialValue}' is not valid hexBinary (#{e.message})"
              end
            elsif type.initialValue.upcase.start_with?("0X")
              item.default = type.initialValue.hex_to_byte_string
            else
              # Strip the quotes COSMOS 7.2 and earlier wrote around string defaults.
              # Current exports write the value unquoted.
              if type.initialValue[0] == '"' && type.initialValue[-1] == '"'
                item.default = type.initialValue[1..-2]
              else
                item.default = type.initialValue
              end
            end
          else
            item.default = ''
          end
        end
      end
    end

    def set_item_range_and_default(item)
      return if item.range
      return if item.data_type == :STRING || item.data_type == :BLOCK

      if item.data_type == :INT
        item.range = (-(2**(item.bit_size - 1)))..((2**(item.bit_size - 1)) - 1)
        item.default = 0 if item.default.nil?
      elsif item.data_type == :UINT
        item.range = 0..((2**item.bit_size) - 1)
        item.default = 0 if item.default.nil?
      elsif item.data_type == :FLOAT
        if item.bit_size == 32
          item.range = -3.402823e38..3.402823e38
        else
          item.range = -Float::MAX..Float::MAX
        end
        item.default = 0.0 if item.default.nil?
      end
    end

    def set_limits(item, type)
      return unless @current_cmd_or_tlm == PacketConfig::TELEMETRY

      if type.limits
        item.limits.enabled = true
        values = {}
        values[:DEFAULT] = type.limits
        item.limits.values = values
      end
    end

    def xtce_format_attributes(element)
      string = ''
      element.attributes.each do |att_name, att|
        string << "#{att.name}:#{att.value} "
      end
      if string.length > 0
        string = '( ' + string + ')'
      end
      return string
    end

    def xtce_recurse_element(element, &block)
      return unless yield(element)

      element.children.each do |child_element|
        xtce_recurse_element(child_element, &block)
      end
    end

    def xtce_handle_base_container(base_name, element)
      if element.name == base_name
        # Need to add BaseContainer items to current_packet
        # Lookup the base packet
        if base_name == 'BaseMetaCommand'
          build_packet(@packet_elements_by_name[packet_element_key('MetaCommand', element['metaCommandRef'])])
          base_packet = @commands[@current_packet.target_name][element['metaCommandRef'].to_s.upcase]
        else
          build_packet(@packet_elements_by_name[packet_element_key('SequenceContainer', element['containerRef'])])
          base_packet = @containers[element['containerRef']]
        end
        if base_packet
          count = 0
          base_packet.sorted_items.each do |item|
            unless ['PACKET_TIMESECONDS', 'PACKET_TIMEFORMATTED', 'RECEIVED_TIMESECONDS', 'RECEIVED_TIMEFORMATTED', 'RECEIVED_COUNT'].include?(item.name)
              begin
                @current_packet.get_item(item.name)
              rescue
                # Item hasn't already been added so define it
                cloned_item = item.clone
                @current_packet.define(cloned_item)
                set_item_range_and_default(cloned_item) if @current_cmd_or_tlm == PacketConfig::COMMAND
                count += 1
              end
            end
          end
          return
        else
          if base_name == 'BaseMetaCommand'
            raise "Unknown #{base_name}: #{element['metaCommandRef']}"
          else
            raise "Unknown #{base_name}: #{element['containerRef']}"
          end
        end
      end
      element.children.each do |child_element|
        xtce_handle_base_container(base_name, child_element)
      end
    end

    def xtce_handle_location_in_container_in_bits(element)
      element.children.each do |child_element|
        if child_element.name == 'LocationInContainerInBits'
          child_element.children.each do |child_element2|
            if child_element2.name == 'FixedValue'
              return [child_element['referenceLocation'], xtce_integer(child_element2.text)]
            end
          end
        end
      end
      return [nil, nil]
    end
  end
end
