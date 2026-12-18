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
require 'openc3/config/config_parser'
require 'openc3/conversions'
require 'openc3/packets/parsers/format_string_parser'
require 'openc3/packets/parsers/limits_parser'
require 'openc3/packets/parsers/state_parser'

module OpenC3
  class XtceParser
    # AncillaryData name COSMOS writes its own configuration keywords under, for item
    # settings XTCE has no element for. Only these keywords are read back. They are
    # all declarative: a keyword that loads a class (READ_CONVERSION, LIMITS_RESPONSE)
    # is refused, so importing a file can't run code.
    COSMOS_ANCILLARY_DATA_NAME = 'COSMOS'
    COSMOS_ANCILLARY_KEYWORDS = ['LIMITS', 'FORMAT_STRING', 'SEG_POLY_READ_CONVERSION', 'SEG_POLY_WRITE_CONVERSION', 'STATE'].freeze

    # Like OpenStruct, without the methods OpenStruct defines on every instance, which
    # are slow to create and to garbage collect in a large file
    class XtceObject
      def initialize(values = {})
        @values = values.transform_keys(&:to_sym)
      end

      def to_h
        @values.dup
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
    # @param limits_sets [Array<Symbol>] Limits sets the file defines are added here
    # @return [String] The target name the packets were added under. The caller
    #   needs this to build the ID lookup metadata for those packets.
    def self.process(commands, telemetry, warnings, filename, target_name = nil, limits_sets = nil)
      XtceParser.new(commands, telemetry, warnings, filename, target_name, limits_sets).parsed_target_name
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

    def initialize(commands, telemetry, warnings, filename, target_name = nil, limits_sets = nil)
      reset_processing_variables()
      @commands = commands
      @telemetry = telemetry
      @warnings = warnings
      @limits_sets = limits_sets || []
      @warned = {}
      @current_packet = nil
      parse(filename, target_name)
    end

    def parse(filename, target_name)
      # Fortify complains about Path Manipulation here
      # We have previously validated the file is a .xtce file in packet_config
      # The file is opened read-only and then immediately parsed by Nokogiri
      doc = File.open(filename) { |f| Nokogiri::XML(f, nil, nil, Nokogiri::XML::ParseOptions::STRICT | Nokogiri::XML::ParseOptions::NOBLANKS | Nokogiri::XML::ParseOptions::HUGE) }
      count_type_names(doc.root)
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

      add_limits_sets()

      # Reverse order of packets for the target so ids work correctly
      XtceParser.reverse_packet_order(@current_target_name, @commands)
      XtceParser.reverse_packet_order(@current_target_name, @telemetry)

      @parsed_target_name = @current_target_name
      reset_processing_variables()
    end

    # How many types in the whole file have each name. Types are read in order, so a
    # count of those read so far would miss a type of the same name later in the file.
    def count_type_names(root)
      @type_name_counts = Hash.new(0)
      root.traverse do |node|
        next unless node.element? && ['ParameterTypeSet', 'ArgumentTypeSet'].include?(node.parent&.name)

        @type_name_counts[[argument_element?(node), node['name']]] += 1
      end
    end

    # Add current packet into hash if it exists
    def finish_packet
      if @current_packet
        @current_packet.instance_variable_set(:@sorted_items, Array.new(@current_packet.sorted_items).sort)
        @warnings.concat(@current_packet.check_bit_offsets)
        set_packet_endianness()
        @open_ended_names[@current_packet] = @open_ended_item.name if @open_ended_item
        if @current_cmd_or_tlm == PacketConfig::COMMAND
          PacketParser.check_item_data_types(@current_packet)
          @commands[@current_packet.target_name][@current_packet.packet_name] = @current_packet
        else
          @telemetry[@current_packet.target_name][@current_packet.packet_name] = @current_packet
        end
        @current_packet = nil
      end
      @open_ended_item = nil
      @previous_entry_end = nil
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
      @open_ended_item = nil
      @previous_entry_end = nil
      @parameter_types = Definitions.new
      @argument_types = Definitions.new
      @parameters = Definitions.new
      @arguments = {}
      @containers = {}
      @packet_elements = []
      @packet_elements_by_name = {}
      @type_name_counts = Hash.new(0)
      @building_packets = false
      @position = 0
      @ignored_elements = {}
      # Whether each item came from a parameter, an argument or a FixedValueEntry, so a
      # size reference can be checked against the kind of item it names
      @item_kinds = {}.compare_by_identity
      # The terminated string each packet ends with, which a packet that extends it
      # can't add entries after
      @open_ended_names = {}.compare_by_identity
    end

    def build_packet(packet_element)
      return if !packet_element || packet_element.state == :built
      raise "Circular reference to #{packet_element.element.name}: #{packet_element.element['name']}" if packet_element.state == :building

      packet_element.state = :building
      saved = [@current_packet, @current_target_name, @current_cmd_or_tlm, @position, @open_ended_item, @previous_entry_end]
      @current_packet = nil
      @open_ended_item = nil
      @previous_entry_end = nil
      @current_target_name = packet_element.target_name
      @current_cmd_or_tlm = packet_element.cmd_or_tlm
      @position = packet_element.position
      xtce_recurse_element(packet_element.element) do |element|
        xtce_process_element(element)
      end
      finish_packet()
      @current_packet, @current_target_name, @current_cmd_or_tlm, @position, @open_ended_item, @previous_entry_end = saved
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

    # 'Agument' matches the XTCE 1.2 schema's RelativeTimeAgumentType misspelling
    def argument_element?(element)
      /Ar?gument/.match?(element.name)
    end

    def create_new_type(element, defaults = {})
      current_type = XtceObject.new(defaults)
      types = argument_element?(element) ? @argument_types : @parameter_types
      if element['baseType']
        # A type with a baseType starts as a copy of its base and overrides from there
        base = types.find(element['baseType'], @position)
        unless base
          # A qualified reference (/ROOT/BASE_Type) names a type in a particular
          # SpaceSystem. Definitions are kept by name alone, so the reference can only be
          # resolved when exactly one type has that name.
          base_name = element['baseType'].to_s.split('/')[-1]
          if @type_name_counts[[argument_element?(element), base_name]] > 1
            xtce_unsupported(element, "the qualified baseType #{element['baseType']}, since more than one type is named #{base_name}")
          end
          base = types.find(base_name, @position)
        end
        raise "#{element.name} #{element['name']}: baseType #{element['baseType']} not found. COSMOS needs a base type defined before the types that extend it." unless base

        Marshal.load(Marshal.dump(base.to_h)).each do |key, value|
          current_type[key] = value
        end
      end
      element.attributes.each do |att_name, att|
        current_type[att.name] = att.value
      end
      types.add(element["name"], definition_position(), current_type)
      current_type
    end

    # The encoding and size XTCE gives each kind of type when it doesn't give its own
    def xtce_type_defaults(element)
      defaults = { endianness: :BIG_ENDIAN }
      case element.name
      when /^Enumerated/
        defaults[:xtce_encoding] = 'IntegerDataEncoding'
        defaults[:sizeInBits] = 8 # This is undocumented but appears to be the design
      when /^Integer/
        defaults[:xtce_encoding] = 'IntegerDataEncoding'
        defaults[:sizeInBits] = 32
      when /^Float/
        defaults[:xtce_encoding] = 'FloatDataEncoding'
        defaults[:sizeInBits] = 32
      when /^String/
        defaults[:xtce_encoding] = 'StringDataEncoding'
      when /^Binary/
        defaults[:xtce_encoding] = 'BinaryDataEncoding'
        defaults[:sizeInBits] = 8 # This is undocumented but appears to be the design
      when /^Boolean/
        defaults[:xtce_encoding] = 'StringDataEncoding'
        defaults[:sizeInBits] = 8 # This is undocumented but appears to be the design
      when /^AbsoluteTime/
        defaults[:time_kind] = :absolute
      when /^RelativeTime/
        defaults[:time_kind] = :relative
      end
      defaults
    end

    # Elements skipped along with everything inside them. DefaultRateInStream,
    # RateInStreamSet and BinaryEncoding only appear on a container. Their children
    # (SizeInBits, ErrorDetectCorrect) share names with data encoding elements whose
    # handlers would otherwise rewrite the last parameter type defined.
    XTCE_IGNORED_ELEMENTS = ['text', 'Alias', 'Header', 'DefaultRateInStream', 'RateInStreamSet', 'BinaryEncoding']
    private_constant :XTCE_IGNORED_ELEMENTS

    # Elements COSMOS has nothing to put in. None of them changes where an item is or
    # how its raw value is read, so they are skipped, with everything inside them,
    # and reported once each. Skipping the whole element also keeps the Comparison,
    # calibrator and alarm handlers from acting on what's inside.
    XTCE_SKIPPED_ELEMENTS = {
      'ContextAlarmList' => 'alarms that depend on other parameters',
      'ContextSignificanceList' => 'command significance that depends on other parameters',
      'TransmissionConstraintList' => 'command transmission constraints',
      'Interlock' => 'command interlocks',
      'VerifierSet' => 'command verifiers',
      'ParameterToSetList' => 'parameters set by a command',
      'ParametersToSuspendAlarmsOnSet' => 'alarms suspended by a command',
      'CommandContainerSet' => 'command containers outside a MetaCommand',
      'BlockMetaCommand' => 'command blocks',
      'AlgorithmSet' => 'algorithms',
      'StreamSet' => 'streams',
      'ServiceSet' => 'services',
      'MessageSet' => 'messages',
      'FromBinaryTransformAlgorithm' => 'binary transform algorithms',
      'ToBinaryTransformAlgorithm' => 'binary transform algorithms',
      'ValidityCondition' => 'parameter validity conditions',
      'SizeRangeInCharacters' => 'string length ranges',
    }.freeze
    private_constant :XTCE_SKIPPED_ELEMENTS

    # Elements that change where items are or how their values are read, in ways
    # COSMOS can't represent. Importing without them would decode values wrong with no
    # error, so the import fails instead.
    XTCE_UNSUPPORTED_ELEMENTS = {
      'IncludeCondition' => 'entries that are only present when a condition is true',
      'RepeatEntry' => 'repeating this kind of entry',
      'IndirectParameterRefEntry' => 'entries located through another parameter',
      'ParameterSegmentRefEntry' => 'parameter segments',
      'ContainerSegmentRefEntry' => 'container segments',
      'StreamSegmentEntry' => 'stream segments',
      'DiscreteLookupList' => 'sizes, locations or counts from a lookup list',
      'MathOperationCalibrator' => 'math operation calibrators',
      'LeadingSize' => 'strings that start with their own length',
      'BooleanExpression' => 'identifying a container with a boolean expression',
      'NextContainer' => 'identifying a container by the container before it',
    }.freeze
    private_constant :XTCE_UNSUPPORTED_ELEMENTS

    # Namespace COSMOS writes its own item names into when the XTCE name had to differ
    COSMOS_ALIAS_NAMESPACE = 'COSMOS'

    # Abbreviations for the time units of an XTCE time Encoding. XTCE 1.2 spelled
    # picoseconds picoSeconds, so the lookup ignores case.
    TIME_UNIT_ABBREVIATIONS = {
      'seconds' => 's',
      'milliseconds' => 'ms',
      'microseconds' => 'us',
      'nanoseconds' => 'ns',
      'picoseconds' => 'ps',
      'minutes' => 'min',
      'hours' => 'h',
      'days' => 'd',
      'months' => 'mo',
      'years' => 'yr',
    }.freeze
    private_constant :TIME_UNIT_ABBREVIATIONS

    # XTCE has six alarm levels and COSMOS two colors past GREEN
    ALARM_LEVEL_COLORS = {
      'normal' => :GREEN,
      'watch' => :YELLOW,
      'warning' => :YELLOW,
      'distress' => :RED,
      'critical' => :RED,
      'severe' => :RED,
    }.freeze
    private_constant :ALARM_LEVEL_COLORS

    # Epochs that make an absolute time a UNIX time
    UNIX_EPOCHS = ['UNIX', '1970-01-01', '1970-01-01T00:00:00', '1970-01-01T00:00:00Z'].freeze
    private_constant :UNIX_EPOCHS

    def xtce_process_element(element)
      if XTCE_IGNORED_ELEMENTS.include?(element.name)
        # A container's BinaryEncoding can hold its checksum, which COSMOS doesn't check
        if element.name == 'BinaryEncoding'
          checksum = element.elements.find { |child| child.name == 'ErrorDetectCorrect' }
          xtce_skip(checksum, 'checking checksums, CRCs and parity') if checksum
        end
        return false
      end

      if XTCE_SKIPPED_ELEMENTS.key?(element.name)
        xtce_skip(element, XTCE_SKIPPED_ELEMENTS[element.name])
        return false
      end
      if XTCE_UNSUPPORTED_ELEMENTS.key?(element.name)
        xtce_unsupported(element, XTCE_UNSUPPORTED_ELEMENTS[element.name])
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
        'EntryList', 'RestrictionCriteria', 'ComparisonList', 'MetaCommandSet',
        'ArgumentTypeSet', 'ArgumentList', 'ArgumentAssignmentList',
        'LocationInContainerInBits', 'ReferenceTime', 'AncillaryDataSet', 'ValidRangeSet',
        'ToString'
        # Do Nothing

      when 'EnumeratedParameterType', 'EnumeratedArgumentType',
        'IntegerParameterType', 'IntegerArgumentType',
        'FloatParameterType', 'FloatArgumentType',
        'StringParameterType', 'StringArgumentType',
        'BinaryParameterType', 'BinaryArgumentType',
        'BooleanParameterType', 'BooleanArgumentType',
        'AbsoluteTimeParameterType', 'AbsoluteTimeArgumentType',
        'RelativeTimeParameterType', 'RelativeTimeArgumentType',
        'RelativeTimeAgumentType' # The XTCE 1.2 schema's misspelling, fixed in 1.3
        @current_type = create_new_type(element, xtce_type_defaults(element))

        if element.name.start_with?('Boolean')
          @current_type.states ||= {}
          if element.attributes['zeroStringValue'] && element.attributes['oneStringValue']
            @current_type.states[element.attributes['zeroStringValue'].value] = 0
            @current_type.states[element.attributes['oneStringValue'].value] = 1
          else
            @current_type.states['FALSE'] = 0
            @current_type.states['TRUE'] = 1
          end
        end

      when 'ArrayParameterType', 'ArrayArgumentType'
        @current_type = create_new_type(element, { array_type: true })
        dimension_list = element.elements.find { |child| child.name == 'DimensionList' }
        if dimension_list
          @current_type.array_count, @current_type.array_dynamic = xtce_dimensions(dimension_list)
        end
        return false # Already processed the dimensions

      when 'AggregateParameterType', 'AggregateArgumentType'
        @current_type = create_new_type(element, { aggregate: true })
        return false # Members are only reported if a container uses the type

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
        @current_type.endianness = xtce_endianness(element, byte_list.join(','))
        return false # Already recursed

      when 'SizeInBits'
        xtce_size_in_bits(element)
        return false # Already recursed

      when 'Variable'
        xtce_variable_string(element)
        return false # Already recursed

      when 'UnitSet'
        xtce_recurse_element(element) do |block_element|
          if block_element.name == 'Unit'
            units = xtce_text(block_element.text.to_s)
            description = xtce_text(block_element['description'].to_s)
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

      when 'DefaultCalibrator'
        calibrator = xtce_calibrator_element(element)
        @current_type.conversion = xtce_calibrator(calibrator) if calibrator
        return false # Already recursed

      when 'PolynomialCalibrator', 'SplineCalibrator'
        # Older XTCE files can hold a calibrator without a DefaultCalibrator
        @current_type.conversion = xtce_calibrator(element)
        return false # Already recursed

      when 'ContextCalibratorList'
        @current_type.context_calibrators = xtce_context_calibrators(element)
        return false # Already recursed

      when 'DefaultAlarm'
        xtce_default_alarm(element)
        return false # Already recursed

      when 'StaticAlarmRanges'
        # Older XTCE files can hold alarm ranges without a DefaultAlarm
        xtce_static_alarm_ranges(element)
        return false # Already recursed

      when "ValidRange"
        @current_type.minInclusive = element['minInclusive']
        @current_type.maxInclusive = element['maxInclusive']
        @current_type.minExclusive = element['minExclusive']
        @current_type.maxExclusive = element['maxExclusive']
        # A ValidRangeSet allows the union of its ranges, which a COSMOS range can't hold
        @current_type.valid_range_count = (element.parent&.name == 'ValidRangeSet') ? element.parent.elements.count { |child| child.name == 'ValidRange' } : 1

      when 'Enumeration'
        @current_type.states ||= {}
        @current_type.states[xtce_text(element['label'])] = xtce_integer(element['value'])
        if element['maxValue'] && xtce_integer(element['maxValue']) != xtce_integer(element['value'])
          message = "#{xtce_context(element)}: COSMOS states have a single value, so state #{element['label']} " \
                    "is only #{element['value']} and not the values up to its maxValue #{element['maxValue']}"
          xtce_warn_once("enumeration_range", message)
        end

      when 'NumberFormat'
        @current_type.format_string = xtce_number_format(element)

      when 'Encoding'
        # The schema default for units is seconds
        units = element['units'] || 'seconds'
        @current_type.units_full = units
        @current_type.units = TIME_UNIT_ABBREVIATIONS.fetch(units.downcase, units)
        @current_type.time_scale = Float(element['scale']) if element['scale']
        @current_type.time_offset = Float(element['offset']) if element['offset']

      when 'Epoch'
        @current_type.epoch = element.text.to_s.strip

      when 'OffsetFrom'
        @current_type.offset_from = element['parameterRef']

      when 'IntegerDataEncoding', 'FloatDataEncoding', 'StringDataEncoding', 'BinaryDataEncoding'
        xtce_data_encoding(element)

      when 'ErrorDetectCorrect'
        # The item holds a checksum, CRC or parity of the container. COSMOS reads the
        # value but doesn't check it. Binary data holding one is read as an unsigned
        # integer, which is how a checksum is compared.
        if @current_type.xtce_encoding == 'BinaryDataEncoding'
          @current_type.xtce_encoding = 'IntegerDataEncoding'
          @current_type.encoding = 'unsigned'
        end
        xtce_skip(element, 'checking checksums, CRCs and parity')
        return false # Already recursed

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

      when 'AncillaryData'
        xtce_ancillary_data(element)

      when 'ParameterProperties'
        element.attributes.each do |att_name, att|
          @current_parameter[att.name] = att.value
        end

      when "SequenceContainer"
        finish_packet()
        @current_packet = Packet.new(@current_target_name, element['name'], :BIG_ENDIAN, xtce_text(element['shortDescription']))
        @current_packet.instance_variable_set(:@sorted_items, UnsortedItems.new(@current_packet.sorted_items))
        @current_packet.abstract = xtce_boolean(element['abstract'], false)
        @containers[element['name']] = @current_packet
        PacketParser.finish_create_telemetry(@current_packet, @telemetry, {}, @warnings)

        # Need to check for a BaseContainer now because if we hit it later it will be too late
        xtce_handle_base_container('BaseContainer', element)

      when 'LongDescription'
        if @current_packet && !@current_packet.description
          @current_packet.description = xtce_text(element.text)
        end

      when 'ParameterRefEntry', 'ArgumentRefEntry', 'ArrayParameterRefEntry', 'ArrayArgumentRefEntry'
        process_ref_entry(element)
        return false # Already recursed

      when 'FixedValueEntry'
        process_fixed_value_entry(element)
        return false # Already recursed

      when 'ContainerRefEntry'
        xtce_handle_base_container('ContainerRefEntry', element)

      when 'BaseContainer'
        # Handled in SequenceContainer/CommandContainer

      when 'BaseMetaCommand'
        # Handled in MetaCommand

      when 'Comparison'
        # Only a container's RestrictionCriteria sets ID values. Every other element
        # holding a Comparison (context calibrators, alarms, significance, conditions)
        # either handles it itself or is skipped, but older XTCE files can put one
        # somewhere this parser doesn't know, and there it means nothing to COSMOS.
        return false unless element.ancestors.any? { |ancestor| ancestor.name == 'RestrictionCriteria' }

        operator = element['comparisonOperator'] || '=='
        unless operator == '=='
          xtce_unsupported(element, "identifying a container with a #{operator} comparison")
        end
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
        @current_packet = Packet.new(@current_target_name, element['name'], :BIG_ENDIAN, xtce_text(element['shortDescription']))
        @current_packet.instance_variable_set(:@sorted_items, UnsortedItems.new(@current_packet.sorted_items))
        @current_packet.abstract = xtce_boolean(element['abstract'], false)
        PacketParser.finish_create_command(@current_packet, @commands, @warnings)

        # Need to check for a BaseContainer now because if we hit it later it will be too late
        xtce_handle_base_container('BaseMetaCommand', element)

      when 'DefaultSignificance'
        xtce_significance(element)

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

    # Where an element is, by the nearest enclosing element with a name, for messages
    def xtce_context(element)
      named = ([element] + element.ancestors.to_a).find { |node| node.is_a?(Nokogiri::XML::Element) && node['name'] }
      named ? "#{named.name} #{named['name']}" : element.name
    end

    # Fails the import for something COSMOS would otherwise read wrong
    def xtce_unsupported(element, description)
      raise "#{xtce_context(element)}: COSMOS does not support #{description} (XTCE #{element.name})"
    end

    def xtce_warn(message)
      Logger.instance.warn(message)
      @warnings << message
    end

    # Warns about a kind of problem once per file rather than once per element
    def xtce_warn_once(key, message)
      return if @warned[key]

      @warned[key] = true
      xtce_warn(message)
    end

    def xtce_skip(element, description)
      xtce_warn_once("skip_#{element.name}", "COSMOS ignores XTCE #{element.name} (#{description}), first found in #{xtce_context(element)}")
    end

    def xtce_skip_attribute(element, attribute, description)
      xtce_warn_once("skip_#{element.name}_#{attribute}", "COSMOS ignores XTCE #{element.name} #{attribute} (#{description}), first found in #{xtce_context(element)}")
    end

    # The raw ID value a Comparison sets. useCalibratedValue defaults to true, which makes
    # the value an enumeration label for an enumerated parameter. A value that isn't a
    # label is read as a raw integer, which is what older COSMOS exports wrote.
    def xtce_comparison_value(item, element)
      value = element['value'].to_s
      use_calibrated = xtce_boolean(element['useCalibratedValue'], true)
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

    # An xs:boolean attribute, which can be true, false, 1 or 0. default is used when
    # the attribute is absent.
    def xtce_boolean(value, default)
      case value.to_s.strip.downcase
      when 'true', '1'
        true
      when 'false', '0'
        false
      else
        default
      end
    end

    # Text from the XTCE file that COSMOS writes into a definition file, such as a
    # description, on one line. A line break would end the keyword it's written in and
    # start another one.
    def xtce_text(value)
      value&.to_s&.gsub(/[\r\n]+/, ' ')
    end

    # The calibrator in a DefaultCalibrator or a context's Calibrator. Like any named
    # element, a calibrator can start with an AncillaryDataSet, which isn't one.
    def xtce_calibrator_element(element)
      element&.elements&.find { |child| child.name != 'AncillaryDataSet' }
    end

    # The COSMOS name of a parameter / argument: its alias when the XTCE name had to
    # differ from it, otherwise the XTCE name itself
    def cosmos_item_name(object)
      object.cosmos_name || object.name
    end

    def xtce_data_encoding(element)
      @current_type.xtce_encoding = element.name
      element.attributes.each_value do |att|
        @current_type[att.name] = att.value
      end
      case element.name
      when 'IntegerDataEncoding'
        @current_type.sizeInBits = 8 unless element['sizeInBits']
        # The XTCE schema default for IntegerDataEncoding/@encoding is 'unsigned'.
        # The encoding describes the raw bits, which is what the COSMOS data type
        # represents, so it decides INT vs UINT regardless of the type's signed attribute.
        @current_type.encoding = 'unsigned' unless element['encoding']
        # XTCE 1.0 spelled it twosCompliment, which files written for it still use
        @current_type.encoding = 'twosComplement' if @current_type.encoding == 'twosCompliment'
        unless ['unsigned', 'twosComplement'].include?(@current_type.encoding)
          xtce_unsupported(element, "#{@current_type.encoding} integers")
        end
      when 'FloatDataEncoding'
        @current_type.sizeInBits = 32 unless element['sizeInBits']
        encoding = element['encoding'] || 'IEEE754_1985'
        unless ['IEEE754_1985', 'IEEE754'].include?(encoding)
          xtce_unsupported(element, "#{encoding} floats")
        end
        unless [32, 64].include?(xtce_integer(@current_type.sizeInBits))
          xtce_unsupported(element, "#{@current_type.sizeInBits} bit floats")
        end
      when 'StringDataEncoding'
        # The encoding attribute is the character set here (default UTF-8). COSMOS
        # strings are bytes ending at the first zero byte, which only works for
        # character sets with single byte characters or UTF-8.
        encoding = element['encoding'].to_s
        if encoding.start_with?('UTF-16', 'UTF-32')
          xtce_unsupported(element, "#{encoding} strings")
        end
      else
        # BinaryDataEncoding's size comes from its SizeInBits element
      end
      if element['bitOrder'] == 'leastSignificantBitFirst'
        xtce_unsupported(element, 'least significant bit first bit order')
      end
      if element['byteOrder']
        @current_type.endianness = xtce_endianness(element, element['byteOrder'])
      end

      # Ensure if the encoding is a string we convert state values to strings
      if @current_type.xtce_encoding == 'StringDataEncoding' && @current_type.states
        @current_type.states.transform_values!(&:to_s)
      end
    end

    # COSMOS items are big or little endian. XTCE also allows any byte order, written as
    # the significance of each byte in the order it is sent ("0,1,2,3" is little endian).
    def xtce_endianness(element, byte_order)
      case byte_order
      when 'mostSignificantByteFirst'
        return :BIG_ENDIAN
      when 'leastSignificantByteFirst'
        return :LITTLE_ENDIAN
      else
        # A ByteOrderList, given as the significance of each byte, is handled below
      end

      begin
        significance = byte_order.to_s.split(',').map { |byte| xtce_integer(byte.strip) }
      rescue ArgumentError
        return xtce_unsupported(element, "the byte order #{byte_order}")
      end
      ascending = (0...significance.length).to_a
      # A single byte is the same either way. ByteOrderList has always reported it as
      # little endian, which only matters for the packet's default endianness.
      return :LITTLE_ENDIAN if significance == ascending
      return :BIG_ENDIAN if significance == ascending.reverse

      xtce_unsupported(element, "the byte order #{byte_order}")
    end

    # SizeInBits of a string (Fixed/FixedValue then an optional TerminationChar) or
    # binary data (FixedValue or DynamicValue)
    def xtce_size_in_bits(element)
      xtce_recurse_element(element) do |block_element|
        case block_element.name
        when 'FixedValue'
          # Replaces any size the type got from its baseType
          @current_type.sizeInBits = xtce_integer(block_element.text)
          @current_type.dynamic_size = nil
          @current_type.open_ended = nil
          false
        when 'DynamicValue'
          @current_type.dynamic_size = xtce_dynamic_value(block_element)
          @current_type.sizeInBits = 0
          @current_type.open_ended = nil
          false
        when 'TerminationChar'
          xtce_check_termination_char(block_element)
          false
        when 'LeadingSize', 'DiscreteLookupList'
          xtce_unsupported(block_element, XTCE_UNSUPPORTED_ELEMENTS[block_element.name])
        else
          true
        end
      end
    end

    # A Variable string has a maximum size, maybe a size from another item, and ends at
    # a termination character or after a leading size
    def xtce_variable_string(element)
      dynamic = nil
      element.elements.each do |child|
        case child.name
        when 'DynamicValue'
          dynamic = xtce_dynamic_value(child)
        when 'TerminationChar'
          xtce_check_termination_char(child)
        when 'DiscreteLookupList', 'LeadingSize'
          xtce_unsupported(child, XTCE_UNSUPPORTED_ELEMENTS[child.name])
        else
          # Nothing else changes the size
        end
      end
      @current_type.sizeInBits = 0
      if dynamic
        @current_type.dynamic_size = dynamic
        @current_type.open_ended = nil
      else
        @current_type.dynamic_size = nil
        # Ends at its termination character. COSMOS can read that only to the end of
        # the packet, which xtce_define_item checks.
        @current_type.open_ended = true
      end
    end

    # COSMOS strings end at the first zero byte, so that's the one termination
    # character it can read
    def xtce_check_termination_char(element)
      unless element.text.to_s.strip.match?(/\A(0x)?0+\z/i)
        xtce_unsupported(element, "strings ending in a termination character other than 00 (#{element.text.strip})")
      end
    end

    # A size or count from another item: DynamicValue holds the reference and an
    # optional LinearAdjustment, value * slope + intercept
    def xtce_dynamic_value(element)
      reference = element.elements.find { |child| ['ParameterInstanceRef', 'ArgumentInstanceRef'].include?(child.name) }
      xtce_unsupported(element, 'a dynamic value without a reference') unless reference
      if reference['instance'] && xtce_integer(reference['instance']) != 0
        xtce_unsupported(element, 'dynamic values from another instance of a parameter')
      end
      adjustment = element.elements.find { |child| child.name == 'LinearAdjustment' }
      {
        kind: (reference.name == 'ArgumentInstanceRef') ? :argument : :parameter,
        ref: reference['parameterRef'] || reference['argumentRef'],
        use_calibrated: xtce_boolean(reference['useCalibratedValue'], true),
        slope: adjustment ? Float(adjustment['slope'] || 1) : 1.0,
        intercept: adjustment ? Float(adjustment['intercept'] || 0) : 0.0,
        extra: 0,
        context: xtce_context(element),
      }
    end

    # Converts a dynamic size to a COSMOS VARIABLE_BIT_SIZE, whose bit size is the
    # length item's value * bits per count + a bit offset. unit_bits is the size of
    # what is being counted: 1 for a size in bits, the element size for an array.
    def xtce_variable_bit_size(dynamic, unit_bits)
      bits_per_count = dynamic[:slope] * unit_bits
      bit_offset = (dynamic[:intercept] + dynamic[:extra]) * unit_bits
      # A slope written as a decimal, like 29 / 56, doesn't always come back to a whole
      # number exactly, so allow for rounding in the last few digits
      unless xtce_whole?(bits_per_count) && xtce_whole?(bit_offset)
        raise "#{dynamic[:context]}: COSMOS needs a whole number of bits per count and bit offset, not #{bits_per_count} and #{bit_offset}"
      end

      object = (dynamic[:kind] == :argument) ? @arguments[dynamic[:ref]] : @parameters.find(dynamic[:ref], @position)
      name = object ? cosmos_item_name(object) : dynamic[:ref]
      begin
        length_item = @current_packet.get_item(name)
      rescue
        raise "#{dynamic[:context]}: the size comes from #{dynamic[:ref]}, which COSMOS needs in the same packet"
      end
      # An argument can have the name of a parameter. A reference to one must not find
      # the other: an argument's size can come from a telemetry parameter in XTCE,
      # never in COSMOS.
      kind = @item_kinds[length_item]
      if kind && kind != dynamic[:kind]
        raise "#{dynamic[:context]}: the size comes from #{dynamic[:kind]} #{dynamic[:ref]}, which COSMOS needs in the same packet, " \
              "but #{length_item.name} in this packet is #{(kind == :fixed) ? 'a FixedValueEntry' : "an #{kind}"}"
      end
      # COSMOS reads the length item's converted value, which states turn into a name
      if length_item.states
        raise "#{dynamic[:context]}: COSMOS can't size an item by #{length_item.name}, whose states turn its value into a name"
      end
      if !dynamic[:use_calibrated] && (length_item.read_conversion || length_item.write_conversion)
        raise "#{dynamic[:context]}: COSMOS sizes items by the converted value of #{length_item.name}, not the raw value"
      end

      {
        'length_item_name' => length_item.name,
        'length_bits_per_count' => bits_per_count.round,
        'length_value_bit_offset' => bit_offset.round,
      }
    end

    # Whether a size computed from a decimal slope is a whole number, allowing for
    # rounding in the last few digits. Past 2**53 a float can't hold a fraction, so it
    # can't show that the size was a whole number.
    def xtce_whole?(value)
      return false unless value.abs < 2**53

      (value - value.round).abs <= (16 * Float::EPSILON * [1.0, value.abs].max)
    end

    # An array's element count from its DimensionList. COSMOS arrays have one
    # dimension, so more than one is read as one long array.
    def xtce_dimensions(dimension_list)
      dimensions = dimension_list.elements.select { |child| child.name == 'Dimension' }
      count = 1
      dynamic = nil
      dimensions.each do |dimension|
        starting_index = 0
        dimension.elements.each do |index|
          value = index.elements.first
          case index.name
          when 'StartingIndex'
            unless value&.name == 'FixedValue'
              xtce_unsupported(index, 'array indexes that start anywhere but a fixed value')
            end
            starting_index = xtce_integer(value.text)
          when 'EndingIndex'
            case value&.name
            when 'FixedValue'
              count *= ((xtce_integer(value.text) - starting_index).abs + 1)
            when 'DynamicValue'
              if dimensions.length > 1
                xtce_unsupported(index, 'multi-dimensional arrays with a dynamic size')
              end
              dynamic = xtce_dynamic_value(value)
              # The count is the ending index + 1 - the starting index
              dynamic[:extra] = 1 - starting_index
            else
              xtce_unsupported(value || index, XTCE_UNSUPPORTED_ELEMENTS['DiscreteLookupList'])
            end
          else
            # Only the starting and ending indexes give the size
          end
        end
      end
      if dimensions.length > 1
        xtce_warn_once("multi_dimension", "#{xtce_context(dimension_list)}: COSMOS arrays have one dimension, so multi-dimensional arrays are read as one array of all the elements")
      end
      [dynamic ? nil : count, dynamic]
    end

    def xtce_calibrator(element)
      case element.name
      when 'PolynomialCalibrator'
        coeffs = []
        element.elements.each do |term|
          next unless term.name == 'Term'

          coeffs[Float(term['exponent']).to_i] = Float(term['coefficient'])
        end
        PolynomialConversion.new(*coeffs.map { |coeff| coeff || 0.0 })
      when 'SplineCalibrator'
        xtce_spline_calibrator(element)
      else
        xtce_unsupported(element, XTCE_UNSUPPORTED_ELEMENTS[element.name] || 'this calibrator')
      end
    end

    # A spline of order 0 (steps) or 1 (straight lines between points) is a COSMOS
    # segmented polynomial with a segment starting at each point. COSMOS extends the
    # first and last segments past the points whether or not extrapolate is set.
    def xtce_spline_calibrator(element)
      order = xtce_integer(element['order'] || 1)
      unless [0, 1].include?(order)
        xtce_unsupported(element, "order #{order} spline calibrators")
      end
      points = element.elements.select { |child| child.name == 'SplinePoint' }.map do |point|
        if point['order'] && xtce_integer(point['order']) != order
          xtce_unsupported(element, 'spline points of different orders')
        end
        [Float(point['raw']), Float(point['calibrated'])]
      end
      points.sort_by!(&:first)
      if points.map(&:first).uniq.length != points.length
        xtce_unsupported(element, 'spline calibrators with two points at the same raw value')
      end

      conversion = SegmentedPolynomialConversion.new
      if order == 0
        points.each { |raw, calibrated| conversion.add_segment(raw, calibrated) }
      else
        points.each_cons(2) do |(raw0, calibrated0), (raw1, calibrated1)|
          slope = (calibrated1 - calibrated0) / (raw1 - raw0)
          conversion.add_segment(raw0, calibrated0 - (slope * raw0), slope)
        end
      end
      conversion
    end

    # A context calibrator COSMOS can represent is a segmented polynomial: each context
    # compares the item's own raw value against a lower bound. The parameter isn't known
    # yet, so the contexts are checked when a container uses the type.
    def xtce_context_calibrators(element)
      element.elements.select { |child| child.name == 'ContextCalibrator' }.map do |context|
        match = context.elements.find { |child| child.name == 'ContextMatch' }
        calibrator = xtce_calibrator_element(context.elements.find { |child| child.name == 'Calibrator' })
        comparison = match&.elements&.first
        unless comparison&.name == 'Comparison'
          xtce_unsupported(context, 'context calibrators matched by anything but a single Comparison')
        end
        conversion = calibrator ? xtce_calibrator(calibrator) : nil
        unless conversion.is_a?(PolynomialConversion)
          xtce_unsupported(context, 'context calibrators that are not polynomials')
        end
        begin
          value = Float(comparison['value'])
        rescue ArgumentError, TypeError
          xtce_unsupported(context, 'context calibrators compared with something other than a number')
        end
        {
          ref: comparison['parameterRef'],
          operator: comparison['comparisonOperator'] || '==',
          use_calibrated: xtce_boolean(comparison['useCalibratedValue'], true),
          value: value,
          conversion: conversion,
          context: xtce_context(context),
        }
      end
    end

    def xtce_context_conversion(object, type, default)
      contexts = type.context_calibrators
      return default if contexts.empty?

      context = contexts[0][:context]
      if @current_cmd_or_tlm == PacketConfig::COMMAND
        raise "#{context}: COSMOS does not support context calibrators on arguments"
      end

      contexts.each do |calibrator|
        unless calibrator[:ref] == object.name && !calibrator[:use_calibrated] && calibrator[:operator] == '>='
          raise "#{context}: COSMOS only supports context calibrators that compare #{object.name}'s own raw value (useCalibratedValue=\"false\") with >="
        end
      end
      # XTCE uses the first context that matches and COSMOS the segment with the
      # highest lower bound at or below the value. They agree when the contexts go from
      # the highest bound to the lowest.
      unless contexts.each_cons(2).all? { |higher, lower| higher[:value] > lower[:value] }
        raise "#{context}: COSMOS needs context calibrators ordered from the highest value to the lowest"
      end
      unless default.nil? || default.is_a?(PolynomialConversion)
        raise "#{context}: COSMOS needs a polynomial DefaultCalibrator with context calibrators"
      end

      conversion = SegmentedPolynomialConversion.new
      contexts.each { |calibrator| conversion.add_segment(calibrator[:value], *calibrator[:conversion].coeffs) }
      # Below the lowest bound XTCE uses the default calibrator (or none) and COSMOS
      # the lowest segment, so the default becomes a segment below everything else
      default_coeffs = default ? default.coeffs : [0.0, 1.0]
      if default_coeffs != contexts[-1][:conversion].coeffs
        conversion.add_segment(-Float::MAX, *default_coeffs)
      end
      conversion
    end

    # A time Encoding's scale and offset apply after any calibrator
    def xtce_scaled_conversion(conversion, scale, offset)
      scale_coeffs = lambda do |coeffs|
        coeffs.each_with_index.map { |coeff, index| (index == 0) ? ((coeff * scale) + offset) : (coeff * scale) }
      end
      case conversion
      when nil
        PolynomialConversion.new(offset, scale)
      when PolynomialConversion
        PolynomialConversion.new(*scale_coeffs.call(conversion.coeffs))
      else
        scaled = SegmentedPolynomialConversion.new
        conversion.segments.each { |segment| scaled.add_segment(segment.lower_bound, *scale_coeffs.call(segment.coeffs)) }
        scaled
      end
    end

    def xtce_default_alarm(element)
      @current_type.alarm_persistence = xtce_integer(element['minViolations']) if element['minViolations']
      @current_type.alarm_disabled = xtce_boolean(element['disabled'], false)
      if element['minConformance'] && xtce_integer(element['minConformance']) != 1
        xtce_skip_attribute(element, 'minConformance', 'samples back in limits before an alarm clears')
      end
      element.elements.each do |child|
        case child.name
        when 'StaticAlarmRanges'
          xtce_static_alarm_ranges(child)
        when 'EnumerationAlarmList'
          xtce_enumeration_alarms(child, element)
        when 'AlarmConditions', 'CustomAlarm', 'ChangeAlarmRanges', 'AlarmMultiRanges',
          'StringAlarmList', 'BinaryAlarm', 'BooleanAlarm', 'AlarmList'
          xtce_skip(child, 'this kind of alarm')
        else
          # LongDescription, AliasSet and AncillaryDataSet from NameDescriptionType
        end
      end
    end

    # COSMOS limits are a yellow and a red range. XTCE has watch, warning, distress,
    # critical and severe ranges: warning is yellow and critical red, and the others
    # stand in for them when they are missing.
    def xtce_static_alarm_ranges(element)
      if element['rangeForm'] == 'inside'
        xtce_skip_attribute(element, 'rangeForm="inside"', 'alarms when the value is inside a range')
        return
      end
      ranges = {}
      exclusive = {}
      element.elements.each do |range|
        minimum = range['minInclusive'] || range['minExclusive']
        maximum = range['maxInclusive'] || range['maxExclusive']
        ranges[range.name] = [minimum ? Float(minimum) : nil, maximum ? Float(maximum) : nil]
        # An inclusive bound is in the alarm range, as a COSMOS limit is. An exclusive
        # one isn't, so set_limits moves it past the value it excludes.
        exclusive[range.name] = [!range['minInclusive'] && !!range['minExclusive'], !range['maxInclusive'] && !!range['maxExclusive']]
      end
      yellow_name = ['WarningRange', 'WatchRange'].find { |name| ranges.key?(name) }
      red_name = ['CriticalRange', 'DistressRange', 'SevereRange'].find { |name| ranges.key?(name) }
      (ranges.keys - [yellow_name, red_name]).each do |name|
        xtce_warn_once("alarm_#{name}", "#{xtce_context(element)}: COSMOS limits are yellow (WarningRange) and red (CriticalRange), so the #{name} is ignored")
      end
      [yellow_name, red_name].compact.each do |name|
        next if ['WarningRange', 'CriticalRange'].include?(name)

        xtce_warn_once("alarm_#{name}", "#{xtce_context(element)}: COSMOS limits are yellow (WarningRange) and red (CriticalRange), so the #{name} is used as #{(name == yellow_name) ? 'yellow' : 'red'}")
      end
      yellow = ranges[yellow_name]
      red = ranges[red_name]
      return unless yellow || red

      @current_type.limits = [red&.first, yellow&.first, yellow&.last, red&.last]
      yellow_exclusive = exclusive[yellow_name] || [false, false]
      red_exclusive = exclusive[red_name] || [false, false]
      @current_type.limits_exclusive = [red_exclusive[0], yellow_exclusive[0], yellow_exclusive[1], red_exclusive[1]]
    end

    def xtce_enumeration_alarms(element, default_alarm)
      # COSMOS has no way to write state colors that are turned off into a definition
      # file, so a converted file would check them. Leave them out instead.
      if xtce_boolean(default_alarm['disabled'], false)
        xtce_warn("#{xtce_context(element)}: COSMOS can't keep state colors disabled in a definition file, so the disabled EnumerationAlarmList is ignored")
        # Including any colors the type got from its baseType
        @current_type.state_colors = nil
        @current_type.default_state_color = nil
        return
      end
      # COSMOS changes a state's color on the first sample in that state
      if default_alarm['minViolations'] && xtce_integer(default_alarm['minViolations']) != 1
        xtce_skip_attribute(default_alarm, 'minViolations', 'samples in an alarm state before an enumeration alarm is raised')
        @current_type.alarm_persistence = nil
      end
      @current_type.state_colors = {}
      element.elements.each do |alarm|
        next unless alarm.name == 'EnumerationAlarm'

        # Labels become state names, which COSMOS keeps in upper case
        @current_type.state_colors[alarm['enumerationLabel'].to_s.upcase] = xtce_alarm_color(alarm, alarm['alarmLevel'])
      end
      # Only an explicit default colors the states the list leaves out
      default_level = default_alarm['defaultAlarmLevel']
      @current_type.default_state_color = xtce_alarm_color(element, default_level) if default_level
    end

    def xtce_alarm_color(element, level)
      color = ALARM_LEVEL_COLORS[level]
      raise "#{xtce_context(element)}: unknown alarm level #{level}" unless color

      unless ['normal', 'warning', 'critical'].include?(level)
        xtce_warn_once("alarm_level_#{level}", "#{xtce_context(element)}: COSMOS state colors are GREEN, YELLOW and RED, so alarm level #{level} is #{color}")
      end
      color
    end

    # COSMOS has two kinds of critical command: HAZARDOUS, which always asks the user to
    # confirm, and RESTRICTED, which needs approval when critical commanding is on
    def xtce_significance(element)
      return unless @current_packet && element.parent&.name == 'MetaCommand'

      level = element['consequenceLevel'] || 'normal'
      unless ['critical', 'forbidden', 'vital', 'normal'].include?(level)
        xtce_warn_once("significance_#{level}", "#{xtce_context(element)}: COSMOS has no consequence level #{level}, so it is ignored")
        return
      end

      # A command's own significance replaces what it inherited from its BaseMetaCommand
      @current_packet.hazardous = ['critical', 'forbidden'].include?(level)
      @current_packet.hazardous_description = @current_packet.hazardous ? xtce_text(element['reasonForWarning']) : nil
      @current_packet.restricted = (level == 'vital')
    end

    # NumberFormat as a COSMOS printf style format string
    def xtce_number_format(element)
      float = (@current_type.xtce_encoding == 'FloatDataEncoding') || @current_type.conversion ||
              @current_type.context_calibrators || @current_type.time_kind
      format = XtceConverter.number_format_to_format_string(element, float ? true : false)
      unless format
        xtce_warn_once("number_format", "#{xtce_context(element)}: COSMOS can't write this NumberFormat as a format string, so it is ignored")
      end
      format
    end

    def xtce_ancillary_data(element)
      owner = element.parent&.parent
      return unless owner

      case element['name']
      when 'ALLOW_SHORT'
        if owner.name == 'SequenceContainer' && @current_packet && element.text.to_s.strip.casecmp?('true')
          @current_packet.short_buffer_allowed = true
        end
      when COSMOS_ANCILLARY_DATA_NAME
        if owner.name.end_with?('ParameterType', 'ArgumentType') && @current_type
          @current_type.cosmos_lines ||= []
          @current_type.cosmos_lines << element.text.to_s.strip
        end
      else
        # Other AncillaryData belongs to other tools
      end
    end

    # Applies the COSMOS keywords an export put in AncillaryData. They are parsed by the
    # same parsers as a COSMOS definition file, so they follow the same rules.
    def apply_cosmos_lines(item, lines)
      return unless lines

      lines.each do |line|
        tokens = line.scan(ConfigParser::PARSING_REGEX)
        next if tokens.empty?

        parser = ConfigParser.new("https://docs.openc3.com/docs")
        parser.keyword = tokens[0].upcase
        # An export escapes a quote character and backslash with a backslash only in a
        # value that holds both quote characters, so undo them only when the quoted
        # text holds an escaped copy of its own quote character
        parser.parameters = tokens[1..].map do |token|
          value = token.remove_quotes
          value = value.gsub(/\\(.)/m, '\1') if value != token && value.include?("\\#{token[0]}")
          value
        end
        parser.line = line
        parser.line_number = 0
        parser.filename = "#{item.name} AncillaryData"
        params = parser.parameters
        unless COSMOS_ANCILLARY_KEYWORDS.include?(parser.keyword)
          raise "#{item.name}: COSMOS AncillaryData keyword #{parser.keyword} is not supported. Supported: #{COSMOS_ANCILLARY_KEYWORDS.join(', ')}"
        end

        case parser.keyword
        when 'LIMITS'
          # The limits set is registered once the packets that are kept are known
          LimitsParser.parse(parser, @current_packet, @current_cmd_or_tlm, item, @warnings)
          @current_packet.update_limits_items_cache(item)
        when 'FORMAT_STRING'
          FormatStringParser.parse(parser, item)
        when 'SEG_POLY_READ_CONVERSION', 'SEG_POLY_WRITE_CONVERSION'
          parser.verify_num_parameters(2, nil, "#{parser.keyword} <Lower Bound> <C0> <C1> <C2> ...")
          accessor = parser.keyword.include?('READ') ? :read_conversion : :write_conversion
          unless item.public_send(accessor).is_a?(SegmentedPolynomialConversion)
            item.public_send("#{accessor}=", SegmentedPolynomialConversion.new)
          end
          item.public_send(accessor).add_segment(params[0].to_f, *params[1..])
        when 'STATE'
          # The state is already defined by the enumeration, so it's replaced rather than
          # reported as a duplicate. This line adds what XTCE couldn't hold.
          item.states&.delete(params[0].to_s.upcase)
          StateParser.parse(parser, @current_packet, @current_cmd_or_tlm, item, @warnings)
        else
          # COSMOS_ANCILLARY_KEYWORDS was checked above, so every keyword is handled
        end
      end
    end

    def xtce_format_attributes(element)
      string = ''
      element.attributes.each_value do |att|
        string << "#{att.name}:#{att.value} "
      end
      if string.length > 0
        string = '( ' + string + ')'
      end
      return string
    end

    def xtce_recurse_element(element, &)
      return unless yield(element)

      element.children.each do |child_element|
        xtce_recurse_element(child_element, &)
      end
    end

    # Entries handle their own children rather than recursing into them, so the
    # children that would change the layout are checked here
    def xtce_check_entry_children(element)
      element.elements.each do |child|
        if child.name == 'IncludeCondition'
          xtce_unsupported(child, XTCE_UNSUPPORTED_ELEMENTS[child.name])
        end
      end
    end

    def process_ref_entry(element)
      xtce_check_entry_children(element)
      reference_location, bit_offset = xtce_handle_location_in_container_in_bits(element)
      object, type, data_type, array_type = get_object_types(element)
      item_name = cosmos_item_name(object)
      bit_size = xtce_integer(type.sizeInBits)
      array_bit_size = nil # in define_item, nil indicates the item is not an array
      array_dynamic = nil
      if array_type
        array_bit_size, array_dynamic = process_array_type(element, array_type, bit_size)
      end
      repeat = element.elements.find { |child| child.name == 'RepeatEntry' }
      if repeat
        xtce_unsupported(repeat, 'repeating an array') if array_type
        array_bit_size, array_dynamic = xtce_repeat(repeat, bit_size)
      end
      if array_bit_size && (type.dynamic_size || type.open_ended)
        xtce_unsupported(element, 'arrays of variable sized values')
      end

      item = xtce_define_item(element, item_name, reference_location, bit_offset, bit_size, data_type, array_bit_size, type.endianness)
      @item_kinds[item] = /Parameter/.match?(element.name) ? :parameter : :argument
      if array_dynamic
        item.variable_bit_size = xtce_variable_bit_size(array_dynamic, bit_size)
        xtce_set_variable_item(element, item)
      elsif type.dynamic_size
        item.variable_bit_size = xtce_variable_bit_size(type.dynamic_size, 1)
        xtce_set_variable_item(element, item)
      elsif type.open_ended
        @open_ended_item = item
      end

      item.description = xtce_text(type.shortDescription) if type.shortDescription
      item.states = type.states if type.states
      set_conversion(item, object, type)
      set_min_max_default(item, object, type, data_type)
      set_limits(item, type)
      item.format_string = type.format_string if type.format_string
      apply_cosmos_lines(item, type.cosmos_lines)
      # After the COSMOS lines, since a STATE line can't be applied to an item with units.
      # A time's units are those of the number the packet holds, which an item converted
      # to a time no longer shows.
      set_units(item, type) unless item.read_conversion.is_a?(UnixTimeConversion)
    end

    def xtce_define_item(element, item_name, reference_location, bit_offset, bit_size, data_type, array_bit_size, endianness)
      if @open_ended_item && reference_location != 'containerEnd'
        raise "#{xtce_context(element)}: #{@open_ended_item.name} has no size, only a termination character, which COSMOS can only read at the end of a packet"
      end

      if bit_offset
        case reference_location
        when 'containerStart'
          xtce_check_not_after_variable(element, bit_offset)
          item = @current_packet.define_item(item_name, bit_offset, bit_size, data_type, array_bit_size, endianness)
        when 'containerEnd'
          item = @current_packet.define_item(item_name, -bit_offset, bit_size, data_type, array_bit_size, endianness)
        when 'previousEntry', nil
          # Measured from the bit where the previous entry ends, rather than
          # Packet#length, which is rounded up to bytes
          item = @current_packet.define_item(item_name, xtce_previous_entry_end + bit_offset, bit_size, data_type, array_bit_size, endianness)
        when 'nextEntry'
          raise 'nextEntry is not supported'
        else
          raise "#{xtce_context(element)}: unknown referenceLocation #{reference_location}"
        end
      elsif @previous_entry_end && @previous_entry_end != @current_packet.defined_length_bits
        # Entries placed out of order, so the previous entry isn't the last one in the packet
        item = @current_packet.define_item(item_name, @previous_entry_end, bit_size, data_type, array_bit_size, endianness)
      else
        item = @current_packet.append_item(item_name, bit_size, data_type, array_bit_size, endianness)
      end
      @previous_entry_end = xtce_entry_end(item.bit_offset, item.array_size || item.bit_size)
      item
    end

    # COSMOS moves every entry after a variable sized entry by its size, so it can't hold
    # an entry at a fixed location after one. One measured from the entry before it
    # moves with the variable sized entry, as XTCE says.
    def xtce_check_not_after_variable(element, bit_offset)
      variable = @current_packet.sorted_items.find do |other|
        other.variable_bit_size && other.data_type != :DERIVED && !other.parent_item &&
          other.original_bit_offset >= 0 && other.original_bit_offset <= bit_offset
      end
      return unless variable

      xtce_unsupported(element, "an entry at a fixed location after #{variable.name}, a variable sized entry, which COSMOS would move by its size")
    end

    # Registers the limits sets of the telemetry the file defines. An abstract container
    # is removed, so a set only it uses isn't registered, but a packet based on it has
    # its items.
    def add_limits_sets
      target_names = @packet_elements.select { |packet_element| packet_element.cmd_or_tlm == PacketConfig::TELEMETRY }.map(&:target_name).uniq
      target_names.each do |target_name|
        @telemetry[target_name]&.each_value do |packet|
          packet.sorted_items.each do |item|
            @limits_sets.concat(item.limits.values.keys) if item.limits.values
          end
        end
      end
      @limits_sets.uniq!
    end

    # COSMOS moves the entries after a variable sized entry by how much bigger than its
    # defined size it is, so the next entry is placed from where its defined size ends.
    # The packet's defined length can be past that, since COSMOS saves room for the
    # bit offset of the size.
    def xtce_set_variable_item(element, item)
      @current_packet.set_item(item)
      xtce_check_nothing_after_variable(element, item)
      return if item.original_bit_offset.negative?

      @previous_entry_end = item.original_bit_offset + (item.original_array_size || item.original_bit_size)
    end

    # COSMOS moves every item after a variable sized one by its size. An entry listed
    # earlier but placed after it has a location that doesn't depend on that size, like
    # one from containerStart, so COSMOS would read it from the wrong place.
    def xtce_check_nothing_after_variable(element, item)
      moved = @current_packet.sorted_items.find do |other|
        !other.equal?(item) && other.data_type != :DERIVED && !other.parent_item &&
          other.original_bit_offset >= 0 && other.original_bit_offset >= item.original_bit_offset
      end
      return unless moved

      xtce_unsupported(element, "a variable sized entry placed before #{moved.name}, an entry listed earlier, which COSMOS would move by its size")
    end

    # The bit where the previous entry ends. Without one, or when its end isn't known
    # until the packet is read, the end of what has been defined so far, as append_item uses.
    def xtce_previous_entry_end
      @previous_entry_end || @current_packet.defined_length_bits
    end

    # Where an entry ends, or nil when that depends on the packet, as it does for an
    # entry placed from the end of the packet or one with a variable size
    def xtce_entry_end(bit_offset, bit_size)
      return nil if bit_offset.negative? || bit_size <= 0

      bit_offset + bit_size
    end

    # A RepeatEntry makes the entry an array of Count values, one after the other
    def xtce_repeat(repeat, bit_size)
      count = repeat.elements.find { |child| child.name == 'Count' }&.elements&.first
      offset = repeat.elements.find { |child| child.name == 'Offset' }&.elements&.first
      if offset && !(offset.name == 'FixedValue' && xtce_integer(offset.text) == 0)
        xtce_unsupported(repeat, 'repeated entries with space between them')
      end
      case count&.name
      when 'FixedValue'
        [xtce_integer(count.text) * bit_size, nil]
      when 'DynamicValue'
        [0, xtce_dynamic_value(count)]
      else
        xtce_unsupported(count || repeat, XTCE_UNSUPPORTED_ELEMENTS['DiscreteLookupList'])
      end
    end

    # A FixedValueEntry is a value in the command that isn't an argument, such as a
    # sync pattern. COSMOS defines it as an argument whose only allowed value is that
    # value, which is also its default. COSMOS checks ranges of integers of up to 64
    # bits, so a longer value is split into several of them.
    def process_fixed_value_entry(element)
      xtce_check_entry_children(element)
      repeat = element.elements.find { |child| child.name == 'RepeatEntry' }
      xtce_unsupported(repeat, 'repeating a FixedValueEntry') if repeat
      reference_location, bit_offset = xtce_handle_location_in_container_in_bits(element)
      bit_size = xtce_integer(element['sizeInBits'])
      hex = element['binaryValue'].to_s.strip.sub(/\A0x/i, '')
      begin
        value = Integer(hex, 16)
      rescue ArgumentError
        raise "#{xtce_context(element)}: FixedValueEntry binaryValue #{element['binaryValue']} is not hex"
      end
      if hex.length * 4 < bit_size
        raise "#{xtce_context(element)}: FixedValueEntry of #{bit_size} bits needs a binaryValue of at least #{(bit_size + 7) / 8} bytes"
      end

      # XTCE drops the most significant bits a value has beyond its size
      value &= (1 << bit_size) - 1
      name = (element['name'] || 'FIXED_VALUE').upcase.tr(INVALID_CHARS, REPLACEMENT_CHAR)
      reserved = xtce_entry_names(element)
      sizes = Array.new((bit_size - 1) / 64, 64)
      sizes.unshift(bit_size - sizes.sum)
      first_item = nil
      defined_bits = 0
      sizes.each do |size|
        unique_name = name
        count = 1
        while @current_packet.items[unique_name] || reserved.include?(unique_name)
          unique_name = "#{name}_#{count}"
          count += 1
        end
        if first_item
          item = @current_packet.define_item(unique_name, first_item.bit_offset + defined_bits, size, :UINT, nil, :BIG_ENDIAN)
        else
          item = xtce_define_item(element, unique_name, reference_location, bit_offset, size, :UINT, nil, :BIG_ENDIAN)
          first_item = item
        end
        defined_bits += size
        part = (value >> (bit_size - defined_bits)) & ((1 << size) - 1)
        @item_kinds[item] = :fixed
        item.range = part..part
        item.default = part
        item.description = xtce_text(element['shortDescription']) if element['shortDescription']
      end
      @previous_entry_end = xtce_entry_end(first_item.bit_offset, bit_size)
    end

    # The COSMOS names of the items an entry list defines from parameters and
    # arguments, which a FixedValueEntry without a name of its own must not take
    def xtce_entry_names(element)
      element.parent.elements.filter_map do |entry|
        if entry.name.include?('Argument')
          ref = entry['argumentRef'] || entry['parameterRef']
          object = @arguments[ref]
        elsif entry.name.include?('Parameter')
          ref = entry['parameterRef']
          object = @parameters.find(ref, @position)
        end
        next unless ref

        (object ? cosmos_item_name(object) : ref).upcase
      end
    end

    def get_object_types(element)
      array_type = nil
      if /Parameter/.match?(element.name)
        # Look up the parameter and parameter type
        parameter = @parameters.find(element['parameterRef'], @position)
        raise "parameterRef #{element['parameterRef']} not found (parameter lookup)" unless parameter

        parameter_type = @parameter_types.find(parameter.parameterTypeRef, @position)
        raise "parameterTypeRef #{parameter.parameterTypeRef} not found (parameter type lookup)" unless parameter_type

        if element.name == 'ArrayParameterRefEntry' || parameter_type.array_type
          array_type = parameter_type
          parameter_type = @parameter_types.find(array_type.arrayTypeRef, @position)
          raise "arrayTypeRef #{array_type.arrayTypeRef} not found (array parameter type)" unless parameter_type
        end
        ref_name = 'parameterRef'
        object = parameter
        type = parameter_type
      else
        # Look up the argument and argument type
        if element.name == 'ArrayArgumentRefEntry'
          # XTCE 1.2 requires argumentRef on ArrayArgumentRefEntry. Older XTCE
          # (1.0/1.1) and files exported by prior COSMOS versions used parameterRef
          # here (a defect in those schemas), so accept it as a fallback.
          ref_name = element['argumentRef'] ? 'argumentRef' : 'parameterRef'
        else
          ref_name = 'argumentRef'
        end
        argument = @arguments[element[ref_name]]
        raise "#{ref_name} #{element[ref_name]} not found (argument lookup)" unless argument

        argument_type = @argument_types.find(argument.argumentTypeRef, @position)
        raise "argumentTypeRef #{argument.argumentTypeRef} not found (argument type lookup)" unless argument_type

        if element.name == 'ArrayArgumentRefEntry' || argument_type.array_type
          array_type = argument_type
          argument_type = @argument_types.find(array_type.arrayTypeRef, @position)
          raise "arrayTypeRef #{array_type.arrayTypeRef} not found (array argument element type)" unless argument_type
        end
        object = argument
        type = argument_type
      end

      if type.aggregate
        raise "#{element[ref_name]}: COSMOS does not support aggregate types (#{type.name})"
      end
      if type.array_type
        raise "#{element[ref_name]}: COSMOS does not support arrays of arrays (#{type.name})"
      end

      data_type = get_data_type(type)
      raise "Referenced Parameter/Argument has no xtce_encoding: #{element[ref_name]}" unless data_type

      return [object, type, data_type, array_type]
    end

    # The array size in bits, from the entry's DimensionList or else the array type's
    def process_array_type(element, array_type, bit_size)
      dimension_list = element.elements.find { |child| child.name == 'DimensionList' }
      if dimension_list
        count, dynamic = xtce_dimensions(dimension_list)
      else
        count = array_type.array_count
        dynamic = array_type.array_dynamic
      end
      return [0, dynamic] if dynamic
      raise "#{xtce_context(element)}: array #{array_type.name} has no dimensions" unless count

      [count * bit_size, nil]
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

    def set_conversion(item, object, type)
      conversion = type.conversion
      conversion = xtce_context_conversion(object, type, conversion) if type.context_calibrators
      scale = type.time_scale || 1.0
      offset = type.time_offset || 0.0
      # The schema defaults, scale 1 and offset 0, change nothing
      if [scale, offset] != [1.0, 0.0]
        if @current_cmd_or_tlm == PacketConfig::COMMAND
          conversion = xtce_command_time_conversion(item, conversion, scale, offset)
        else
          conversion = xtce_scaled_conversion(conversion, scale, offset)
        end
      end
      if type.time_kind == :absolute
        # COSMOS reads a time as seconds since the UNIX epoch. Anything else is imported
        # as the number the packet holds.
        unix = UNIX_EPOCHS.include?(type.epoch)
        if unix && !conversion && @current_cmd_or_tlm == PacketConfig::TELEMETRY && type.units_full == 'seconds'
          conversion = UnixTimeConversion.new(item.name)
        else
          reference = type.epoch ? "the #{type.epoch} epoch" : "parameter #{type.offset_from}"
          xtce_warn("#{item.name}: COSMOS reads absolute time #{type.name} as a number of #{type.units_full || 'seconds'} " \
                    "since #{reference}, not as a time. COSMOS times are UNIX seconds with no scale or offset.")
        end
      end
      return unless conversion

      if @current_cmd_or_tlm == PacketConfig::COMMAND
        item.write_conversion = conversion
      else
        item.read_conversion = conversion
      end
    end

    # The scale and offset give the time from the raw value, time = raw * scale + offset.
    # Writing a command goes the other way, raw = (time - offset) / scale.
    def xtce_command_time_conversion(item, conversion, scale, offset)
      if conversion
        raise "#{item.name}: COSMOS does not support a calibrator with a time scale or offset on an argument"
      end
      raise "#{item.name}: COSMOS can't write an argument with a time scale of 0" if scale == 0.0

      PolynomialConversion.new(-offset / scale, 1.0 / scale)
    end

    def set_min_max_default(item, object, type, data_type)
      return unless @current_cmd_or_tlm == PacketConfig::COMMAND

      if type.valid_range_count && type.valid_range_count > 1
        raise "#{item.name}: COSMOS checks an argument against one range, not the #{type.valid_range_count} ranges of #{type.name}'s ValidRangeSet"
      end

      # An Argument's initialValue overrides its type's
      initial_value = object.initialValue || type.initialValue
      # Need to set min, max, and default
      if data_type == :INT || data_type == :UINT
        if data_type == :INT
          minimum = -(2**(xtce_integer(type.sizeInBits) - 1))
          maximum = (2**(xtce_integer(type.sizeInBits) - 1)) - 1
        else
          minimum = 0
          maximum = (2**xtce_integer(type.sizeInBits)) - 1
        end
        encoding_range = minimum..maximum
        # A calibrated argument's range and default are calibrated values, which can be
        # fractional, as a COSMOS range and default can be
        calibrated = !item.write_conversion.nil?
        minimum = xtce_range_value(type.minInclusive, calibrated) if type.minInclusive
        minimum = xtce_range_value(type.minExclusive, calibrated, 1) if !type.minInclusive && type.minExclusive
        maximum = xtce_range_value(type.maxInclusive, calibrated) if type.maxInclusive
        maximum = xtce_range_value(type.maxExclusive, calibrated, -1) if !type.maxInclusive && type.maxExclusive
        item.range = minimum..maximum
        if item.array_size
          item.default = []
        else
          item.default = 0
          if item.states && item.states[initial_value.to_s.upcase]
            item.default = Integer(item.states[initial_value.to_s.upcase])
          else
            item.default = xtce_range_value(initial_value, calibrated) if initial_value
          end
          xtce_time_argument_range(item, type, encoding_range, initial_value)
        end
      elsif data_type == :FLOAT
        if xtce_integer(type.sizeInBits) == 32
          minimum = -3.402823e38
          maximum = 3.402823e38
        else
          minimum = -Float::MAX
          maximum = Float::MAX
        end
        # COSMOS ranges are inclusive, so an exclusive bound becomes the float next to it
        # at the argument's precision
        if type.minInclusive
          minimum = Float(type.minInclusive)
        elsif type.minExclusive
          minimum = xtce_next_float(Float(type.minExclusive), xtce_integer(type.sizeInBits), 1)
        end
        if type.maxInclusive
          maximum = Float(type.maxInclusive)
        elsif type.maxExclusive
          maximum = xtce_next_float(Float(type.maxExclusive), xtce_integer(type.sizeInBits), -1)
        end
        item.range = minimum..maximum
        if item.array_size
          item.default = []
        else
          # Without an initialValue, the time raw 0 stands for, as for an integer time
          item.default = Float(type.time_offset || 0.0)
          item.default = Float(initial_value) if initial_value
        end
      elsif data_type == :STRING || data_type == :BLOCK
        if item.array_size
          item.default = []
        else
          if initial_value
            if data_type == :BLOCK
              # Binary initialValue is xs:hexBinary (raw hex, optional 0x prefix)
              begin
                item.default = initial_value.hex_to_byte_string
              rescue ArgumentError, TypeError => e
                raise "#{item.name} initialValue '#{initial_value}' is not valid hexBinary (#{e.message})"
              end
            elsif initial_value.upcase.start_with?("0X")
              item.default = initial_value.hex_to_byte_string
            else
              # Strip the quotes COSMOS 7.2 and earlier wrote around string defaults.
              # Current exports write the value unquoted.
              if initial_value[0] == '"' && initial_value[-1] == '"'
                item.default = initial_value[1..-2]
              else
                item.default = initial_value
              end
            end
          else
            item.default = ''
          end
        end
      end
    end

    # An integer argument's bound or default. An exclusive bound (direction 1 for a
    # minimum, -1 for a maximum) becomes the value next to it. A calibrated value can be
    # fractional, so it is an Integer only when it is a whole number, and an exclusive
    # bound becomes the float next to it however it is written.
    def xtce_range_value(text, calibrated, direction = 0)
      if calibrated && direction != 0
        value = Float(text)
        return (direction > 0) ? value.next_float : value.prev_float
      end

      begin
        value = xtce_integer(text)
      rescue ArgumentError
        raise unless calibrated

        return Float(text)
      end
      value + direction
    end

    # A command is built from a time given in time units, which the scale and offset
    # turn into the raw value. So the range the encoding allows and the default of raw 0
    # become times. A ValidRange the type gives is already in time units.
    def xtce_time_argument_range(item, type, encoding_range, initial_value)
      scale = type.time_scale || 1.0
      offset = type.time_offset || 0.0
      return if [scale, offset] == [1.0, 0.0]

      times = [encoding_range.first, encoding_range.last].map { |raw| (raw * scale) + offset }.sort
      minimum = (type.minInclusive || type.minExclusive) ? item.range.first : times[0]
      maximum = (type.maxInclusive || type.maxExclusive) ? item.range.last : times[1]
      item.range = minimum..maximum
      item.default = offset unless initial_value
    end

    # The float after value (direction 1) or before it (direction -1) that a float of
    # bit_size bits can hold
    def xtce_next_float(value, bit_size, direction)
      return ((direction > 0) ? value.next_float : value.prev_float) unless bit_size == 32

      single = [value].pack('g').unpack1('g')
      # Rounding to 32 bits can already have stepped past value
      return single if (direction > 0) ? single > value : single < value

      bits = [single].pack('g').unpack1('N')
      negative = bits[31] == 1
      magnitude = bits & 0x7FFFFFFF
      if magnitude == 0
        bits = (direction > 0) ? 1 : 0x80000001
      elsif negative == (direction > 0)
        bits -= 1
      else
        bits += 1
      end
      [bits].pack('N').unpack1('g')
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
        values = {}
        values[:DEFAULT] = xtce_limits(item, type)
        item.limits.values = values
      end
      if item.states && (type.state_colors || type.default_state_color)
        colors = {}
        item.states.each_key do |state|
          color = type.state_colors&.[](state) || type.default_state_color
          colors[state] = color if color
        end
        item.state_colors = colors unless colors.empty?
      end
      return unless item.limits_values || item.state_colors

      item.limits.enabled = !type.alarm_disabled
      item.limits.persistence_setting = type.alarm_persistence if type.alarm_persistence
      # The packet only checks the limits of items in its cache. define added this
      # item to the cache before it had any limits, so it wasn't added.
      @current_packet.update_limits_items_cache(item)
    end

    # A COSMOS limit is in the alarm range. An exclusive XTCE bound isn't, so it moves
    # to the next value the item can have past it.
    def xtce_limits(item, type)
      exclusive = type.limits_exclusive || []
      integer = [:INT, :UINT].include?(item.data_type) && !item.read_conversion
      type.limits.each_with_index.map do |limit, index|
        next limit unless limit && exclusive[index]

        # The low limits (0 and 1) move down and the high ones up
        if index < 2
          integer ? (limit.ceil - 1).to_f : xtce_next_float(limit, 64, -1)
        else
          integer ? (limit.floor + 1).to_f : xtce_next_float(limit, 64, 1)
        end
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
          if base_name == 'BaseMetaCommand'
            # A command inherits its base's significance unless it has its own
            @current_packet.hazardous = base_packet.hazardous
            @current_packet.hazardous_description = base_packet.hazardous_description
            @current_packet.restricted = base_packet.restricted
          end
          count = 0
          base_packet.sorted_items.each do |item|
            unless ['PACKET_TIMESECONDS', 'PACKET_TIMEFORMATTED', 'RECEIVED_TIMESECONDS', 'RECEIVED_TIMEFORMATTED', 'RECEIVED_COUNT'].include?(item.name)
              begin
                @current_packet.get_item(item.name)
              rescue
                # Item hasn't already been added so define it
                if @open_ended_item
                  raise "#{xtce_context(element)}: #{@open_ended_item.name} has no size, only a termination character, which COSMOS can only read at the end of a packet"
                end

                cloned_item = item.clone
                @current_packet.define(cloned_item)
                @item_kinds[cloned_item] = @item_kinds[item] if @item_kinds[item]
                set_item_range_and_default(cloned_item) if @current_cmd_or_tlm == PacketConfig::COMMAND
                count += 1
              end
            end
          end
          @previous_entry_end = nil
          # The base ends with a terminated string, so nothing can come after it here either
          open_ended_name = @open_ended_names[base_packet]
          @open_ended_item = @current_packet.items[open_ended_name] if open_ended_name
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
            case child_element2.name
            when 'FixedValue'
              return [child_element['referenceLocation'], xtce_integer(child_element2.text)]
            when 'DynamicValue', 'DiscreteLookupList'
              xtce_unsupported(child_element, 'item locations that come from another item')
            else
              # Whitespace and comments between the elements
            end
          end
        end
      end
      return [nil, nil]
    end
  end
end
