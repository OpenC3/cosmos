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
require 'openc3/packets/parsers/xtce_parser'
require 'fileutils'

DYNAMIC_STRING_LEN = 2048
# Characters the XTCE NameType does not allow: the '/', '.', '[' and ']' path syntax,
# ':' (reserved for alias namespaces) and space, which XTCE 1.2 already forbids, plus
# tab, which XTCE 1.3 adds.
INVALID_CHARS = "[]./: \t"
REPLACEMENT_CHAR = '_'
ALIAS_NAMESPACE = 'COSMOS'

# IntegerRangeType declares minInclusive / maxInclusive as xs:long, so an integer range
# outside these bounds (a full 64 bit UINT, for example) cannot be expressed as a
# ValidRange. FloatRangeType uses xs:double and needs no such clamp.
XS_LONG_MIN = -9223372036854775808
XS_LONG_MAX = 9223372036854775807
COSMOS_NATIVE_DERIVED_ITEMS = ['PACKET_TIMESECONDS', 'PACKET_TIMEFORMATTED', 'RECEIVED_TIMESECONDS', 'RECEIVED_TIMEFORMATTED', 'RECEIVED_COUNT']
# Data types only accessors like JSON and CBOR read. They have no binary encoding, so
# XTCE can't describe them and the export leaves them out.
XTCE_NON_BINARY_DATA_TYPES = [:BOOL, :OBJECT, :ARRAY, :ANY]

module OpenC3
  class XtceConverter
    attr_accessor :current_target_name

    XTCE_1_2_NAMESPACE = 'http://www.omg.org/spec/XTCE/20180204'
    XTCE_1_3_NAMESPACE = 'http://www.omg.org/spec/XTCE/20250214'
    # The namespace COSMOS exports. Files declaring an older namespace still import.
    XTCE_NAMESPACE = XTCE_1_3_NAMESPACE
    SCHEMA_LOCATION = "#{XTCE_NAMESPACE} https://www.omg.org/spec/XTCE/20250214/SpaceSystem.xsd"
    # The OMG schemas are vendored here and validation reads them from disk, so it works
    # air gapped. The omg.org URL the files declare in schemaLocation is never fetched.
    SCHEMA_DIR = File.join(PATH, 'data', 'xtce_schemas')
    # The XTCE versions COSMOS can validate, keyed by the namespace a file declares
    XTCE_VERSIONS = {
      XTCE_1_2_NAMESPACE => { version: '1.2', schema_file: File.join(SCHEMA_DIR, 'SpaceSystem_20180204.xsd') },
      XTCE_1_3_NAMESPACE => { version: '1.3', schema_file: File.join(SCHEMA_DIR, 'SpaceSystem_20250214.xsd') },
    }.freeze
    # The schema of the version COSMOS exports
    SCHEMA_FILE = XTCE_VERSIONS[XTCE_NAMESPACE][:schema_file]

    # The XTCE namespace an existing .xtce file declares on its root element
    #
    # @param filename [String] Path to a .xtce file
    # @return [String, nil] The declared namespace, or nil if the file has none
    def self.xtce_namespace(filename)
      Nokogiri::XML(File.read(filename)).root&.namespace&.href
    end

    # The XTCE version a namespace stands for
    #
    # @param namespace [String, nil] An XTCE namespace, as returned by xtce_namespace
    # @return [String, nil] The version (e.g. '1.3'), or nil if COSMOS has no schema for it
    def self.xtce_version(namespace)
      XTCE_VERSIONS.dig(namespace, :version)
    end

    # Validate an .xtce file against the vendored OMG schema for the XTCE version it
    # declares: 1.2 files against the 1.2 schema and 1.3 files against the 1.3 schema.
    #
    # Files declaring any other namespace are measured against the schema COSMOS exports
    # and so report errors. XTCE 1.0 / 1.1 files import fine regardless, so check
    # xtce_version first.
    #
    # @param filename [String] Path to a .xtce file
    # @return [Array<String>] Validation error messages, empty when the file is valid
    def self.schema_errors(filename)
      doc = Nokogiri::XML(File.read(filename))
      schema_file = XTCE_VERSIONS.dig(doc.root&.namespace&.href, :schema_file) || SCHEMA_FILE
      @schemas ||= {}
      # File.open, not File.read: the schema imports xml.xsd relative to itself, which
      # Nokogiri can only resolve from the IO's path
      @schemas[schema_file] ||= File.open(schema_file) { |f| Nokogiri::XML::Schema(f) }
      # Nokogiri recovers from malformed XML, so a truncated file can still give a tree
      # the schema accepts. Report what the parser had to recover from as well.
      parse_errors = doc.errors.select { |error| error.error? || error.fatal? }.map(&:message)
      parse_errors + @schemas[schema_file].validate(doc).map(&:message)
    end

    # The .xtce files written by exports in this process, in the order they were
    # written. The CLI clears it before an export, so it can combine and validate only
    # the files that export wrote.
    #
    # @return [Array<String>] Paths of the written files
    def self.written_files
      @written_files ||= []
    end

    # The name XTCE allows for a COSMOS name
    #
    # @param name [String] A COSMOS packet or item name
    # @return [String] The name with each character XTCE forbids replaced by an underscore
    def self.xtce_name(name)
      name.tr(INVALID_CHARS, REPLACEMENT_CHAR)
    end

    # Hands out XTCE names that stay distinct. A COSMOS name XTCE already allows keeps
    # it. A name that had to change, or that is taken, gets a numbered suffix.
    class NameAllocator
      # @param cosmos_names [Array<String>] The COSMOS names to allocate for. Those XTCE
      #   already allows are reserved for themselves.
      def initialize(cosmos_names)
        @reserved = cosmos_names.select { |name| XtceConverter.xtce_name(name) == name }.to_set
        @used = Set.new
      end

      # @param cosmos_name [String, nil] The COSMOS name the XTCE name is for
      # @param base [String] The name to use if it is free
      # @return [String] An XTCE name no earlier call returned
      def allocate(cosmos_name, base = XtceConverter.xtce_name(cosmos_name))
        name = base
        index = 1
        while @used.include?(name) || (name != cosmos_name && @reserved.include?(name))
          index += 1
          name = "#{base}_#{index}"
        end
        @used << name
        name
      end

      # @param name [String] An XTCE name
      # @return [Boolean] Whether an earlier call returned it
      def used?(name)
        @used.include?(name)
      end
    end

    # Output a previously parsed definition file into the XTCE format
    #
    # @param commands [Hash<String=>Packet>] Hash of all the command packets
    #   keyed by the packet name.
    # @param telemetry [Hash<String=>Packet>] Hash of all the telemetry packets
    #   keyed by the packet name.
    #   that were created while parsing the configuration
    # @param output_dir [String] The name of the output directory to generate
    #   the XTCE files. A file is generated for each target.
    def self.convert(commands, telemetry, output_dir, time_association_name)
      XtceConverter.new(commands, telemetry, output_dir, time_association_name)
    end

    # printf conversions an XTCE NumberFormat can describe, by whether the value is a
    # float. Integers take a base and floats a notation.
    NUMBER_FORMAT_BASES = { 'd' => 'Decimal', 'i' => 'Decimal', 'u' => 'Decimal', 'x' => 'Hexadecimal', 'o' => 'Octal' }.freeze
    NUMBER_FORMAT_NOTATIONS = { 'f' => 'normal', 'e' => 'scientific' }.freeze
    FORMAT_STRING_REGEX = /\A([^%]*)%(0)?(\d+)?(?:\.(\d+))?([a-zA-Z])([^%]*)\z/

    # The XTCE NumberFormat attributes for a COSMOS format string
    #
    # @param format_string [String] printf style format string, e.g. '%0.2f V'
    # @param float [Boolean] Whether the XTCE type is a float (true) or integer (false)
    # @return [Hash<String=>String>, nil] NumberFormat attributes, or nil if NumberFormat
    #   can't describe the format string
    def self.format_string_to_number_format(format_string, float)
      match = FORMAT_STRING_REGEX.match(format_string.to_s)
      return nil unless match

      prefix, zero, width, precision, conversion, suffix = match.captures
      attrs = {}
      if float
        notation = NUMBER_FORMAT_NOTATIONS[conversion]
        return nil unless notation

        attrs['notation'] = notation if notation != 'normal'
        # printf shows six fraction digits when no precision is given
        fraction_digits = precision || '6'
        attrs['minimumFractionDigits'] = fraction_digits
        attrs['maximumFractionDigits'] = fraction_digits
        if zero && width
          # A scientific width also counts the exponent, which has no NumberFormat
          # attribute
          return nil if notation != 'normal'

          # The decimal point takes a position only when there are fraction digits
          integer_digits = width.to_i - (fraction_digits.to_i > 0 ? fraction_digits.to_i + 1 : 0)
          attrs['minimumIntegerDigits'] = integer_digits.to_s if integer_digits > 1
        end
      else
        base = NUMBER_FORMAT_BASES[conversion]
        return nil unless base && precision.nil?
        # Space padding has no NumberFormat attribute
        return nil if width && !zero

        attrs['numberBase'] = base if base != 'Decimal'
        attrs['minimumIntegerDigits'] = width if width
      end
      return nil if width && !zero

      unless prefix.empty?
        attrs['positivePrefix'] = prefix
        attrs['negativePrefix'] = "#{prefix}-"
      end
      unless suffix.empty?
        attrs['positiveSuffix'] = suffix
        attrs['negativeSuffix'] = suffix
      end
      attrs
    end

    # The COSMOS format string for an XTCE NumberFormat
    #
    # @param number_format [#[]] NumberFormat attributes by name (an XML element or a Hash)
    # @param float [Boolean] Whether the XTCE type is a float (true) or integer (false)
    # @return [String, nil] printf style format string, or nil if there isn't one
    def self.number_format_to_format_string(number_format, float)
      prefix = number_format['positivePrefix'] || ''
      suffix = number_format['positiveSuffix'] || ''
      # A format string has one prefix and suffix, for both signs
      return nil unless (number_format['negativePrefix'] || '-') == "#{prefix}-"
      return nil unless (number_format['negativeSuffix'] || '') == suffix
      return nil if prefix.include?('%') || suffix.include?('%')
      # A line break would split the FORMAT_STRING line of a definition file
      return nil if prefix.match?(/[\r\n]/) || suffix.match?(/[\r\n]/)
      # xs:boolean is true or 1
      return nil if ['true', '1'].include?(number_format['showThousandsGrouping'].to_s.strip)
      return nil if number_format['maximumIntegerDigits']

      integer_digits = (number_format['minimumIntegerDigits'] || 1).to_i
      if float
        return nil unless (number_format['numberBase'] || 'Decimal') == 'Decimal'

        conversion = NUMBER_FORMAT_NOTATIONS.key(number_format['notation'] || 'normal')
        return nil unless conversion

        # A printf precision shows exactly that many fraction digits, so it can only stand
        # for a NumberFormat whose minimum (default 0) and maximum (default no limit) match
        precision = number_format['maximumFractionDigits']
        return nil if precision.nil? || precision.to_i != number_format['minimumFractionDigits'].to_i

        spec = '%'
        if integer_digits > 1
          spec << "0#{integer_digits + (precision.to_i > 0 ? precision.to_i + 1 : 0)}"
        end
        spec << ".#{precision}" if precision
        spec << conversion
      else
        conversion = NUMBER_FORMAT_BASES.key(number_format['numberBase'] || 'Decimal')
        return nil unless conversion

        spec = (integer_digits > 1) ? "%0#{integer_digits}#{conversion}" : "%#{conversion}"
      end
      "#{prefix}#{spec}#{suffix}"
    end

    # Combine the targets' .xtce files into one file with a SpaceSystem per target
    #
    # @param output_dir [String] The directory the targets' files were written to
    # @param root_target_name [String, nil] The target whose SpaceSystem is the root
    # @param files [Array<String>, nil] The files to combine. Defaults to every .xtce
    #   file under output_dir, which includes files left by earlier exports.
    # @return [String, nil] The combined file, if one was written
    def self.combine_output_xtce(output_dir, root_target_name = nil, files = nil)
      combined_file_directory = File.join(output_dir, 'TARGETS_COMBINED', 'cmd_tlm')
      begin
        FileUtils.rm_rf(combined_file_directory)
      rescue
        # doesn't exist
      end
      xml_files = files || Dir.glob(File.join(output_dir, "**", "*.xtce"))
      if xml_files.empty?
          puts "No *.xtce files found to combine."
      elsif xml_files.length == 1
          puts "Only one *.xtce file found. No need to unify."
      else
        puts "Multiple targets found. Creating Unified XTCE representation."
        FileUtils.mkdir_p(combined_file_directory)
        file_basename = "combined"
        xml_files.each do |file_path|
          file_basename += "_#{File.basename(file_path, ".*")}"
        end
        full_file_name = File.join(combined_file_directory, file_basename.downcase + '.xtce')
        begin
          File.delete(full_file_name)
        rescue
          # Doesn't exist
        end
        xml_files.each do |file_path|
          file_basename += File.basename(file_path, ".*")
        end
        root_builder = Nokogiri::XML::Builder.new(:encoding => 'UTF-8') do |xml|
          xml['xtce'].SpaceSystem("xmlns:xtce" => XTCE_NAMESPACE,
                                  "xmlns:xsi" => "http://www.w3.org/2001/XMLSchema-instance",
                                  "name" => root_target_name ? root_target_name : "root",
                                  "xsi:schemaLocation" => SCHEMA_LOCATION)
        end
        new_doc = root_builder.doc
        new_root = new_doc.root
        xml_files.each do |file_path|
          source_doc = Nokogiri::XML(File.open(file_path))
          target_root = source_doc.root
          target_root.attributes.each do |name, attr|
            unless name == "name"
              attr.remove
            end
          end
          if root_target_name == target_root["name"]
            nodes_to_add_reversed = target_root.children.to_a.reverse
            nodes_to_add_reversed.each do |child_node|
              new_root.prepend_child(child_node)
            end
          else
            new_root.add_child(target_root)
          end
        end
        File.open(full_file_name, 'w') do |file|
          file.puts new_doc.to_xml
        end
        full_file_name
      end
    end

    private

    def initialize(commands, telemetry, output_dir, time_association_name)
      FileUtils.mkdir_p(output_dir)

      # Build target list
      targets = []
      telemetry.each { |target_name, packets| targets << target_name }
      commands.each { |target_name, packets| targets << target_name }
      targets.uniq!

      @packet_time_string = time_association_name

      targets.each do |target_name|
        next if target_name == 'UNKNOWN'

        # Reverse order of packets for the target so things are expected (reverse) order for xtce
        XtceParser.reverse_packet_order(target_name, commands)
        XtceParser.reverse_packet_order(target_name, telemetry)

        # Types are written per item, but a variable sized item's maximum size depends on
        # its length item, which is in the same packet
        @item_packets = {}.compare_by_identity
        [telemetry[target_name], commands[target_name]].compact.each do |packets|
          packets.each_value do |packet|
            packet.sorted_items.each { |item| @item_packets[item] = packet }
          end
        end
        @command_items = {}.compare_by_identity
        commands[target_name]&.each_value do |packet|
          packet.sorted_items.each { |item| @command_items[item] = true }
        end
        assign_names(telemetry[target_name], commands[target_name])

        FileUtils.mkdir_p(File.join(output_dir, target_name, 'cmd_tlm'))
        filename = File.join(output_dir, target_name, 'cmd_tlm', target_name.downcase + '.xtce')
        begin
          File.delete(filename)
        rescue
          # Doesn't exist
        end

        # Create the xtce file for this target
        builder = Nokogiri::XML::Builder.new(:encoding => 'UTF-8') do |xml|
          xml['xtce'].SpaceSystem("xmlns:xtce" => XTCE_NAMESPACE,
                                  "xmlns:xsi" => "http://www.w3.org/2001/XMLSchema-instance",
                                  "name" => target_name,
                                  "xsi:schemaLocation" => SCHEMA_LOCATION) do
            create_telemetry(xml, telemetry, target_name)
            create_commands(xml, commands, target_name)
            create_algorithms(xml, telemetry, target_name)
          end # SpaceSystem
        end # builder
        File.open(filename, 'w') do |file|
          file.puts builder.to_xml
        end
        XtceConverter.written_files << filename
      end
    end

    # Gives every item the XTCE name it is written with. Characters XTCE forbids are
    # replaced, and distinct items that would get the same name get numbered names, so
    # no two definitions share one. A name that differs from the item's gets a COSMOS
    # alias, which the importer restores.
    #
    # Telemetry items with the same name share a Parameter only when they are written
    # the same way. A variable sized DATA sized by LEN_A in one packet and by LEN_B in
    # another needs two. Telemetry parameters and command ID parameters share the
    # SpaceSystem's parameter names. Arguments are named within their command, and
    # each gets its own type, named for the command.
    def assign_names(telemetry_packets, command_packets)
      telemetry_packets ||= {}
      command_packets ||= {}
      (telemetry_packets.values + command_packets.values).each do |packet|
        packet.id_items&.each do |item|
          next unless XTCE_NON_BINARY_DATA_TYPES.include?(item.data_type)

          raise "#{packet.target_name} #{packet.packet_name}: XTCE can't identify the packet by #{item.data_type} item #{item.name}, which has no binary encoding"
        end
      end
      @container_names, @container_base_names = allocate_packet_names(telemetry_packets)
      @command_names, @command_base_names = allocate_packet_names(command_packets)
      tlm_items = telemetry_packets.values.flat_map(&:sorted_items).reject { |item| XTCE_NON_BINARY_DATA_TYPES.include?(item.data_type) }
      id_items = command_packets.values.flat_map(&:id_items).reject do |item|
        item.data_type == :DERIVED || XTCE_NON_BINARY_DATA_TYPES.include?(item.data_type)
      end
      parameter_names = NameAllocator.new((tlm_items + id_items).map(&:name))

      @param_names = {}.compare_by_identity
      @parameters = {}
      @signatures = {}.compare_by_identity
      definitions = {}
      tlm_items.each do |item|
        choices = (definitions[item.name] ||= [])
        match = choices.find { |choice| same_definition?(choice, item) }
        if match
          @param_names[item] = @param_names[match]
        else
          name = parameter_names.allocate(item.name)
          @param_names[item] = name
          @parameters[name] = item
          choices << item
        end
      end

      # Commands whose ID items have the same name and encoding share one Parameter.
      # Each other encoding gets its own, so each command's ID is read as it is
      # defined. A name a telemetry Parameter already has gets a CMD_ prefix.
      @cmd_id_names = {}.compare_by_identity
      @cmd_id_items = {}
      @cmd_id_groups = {}
      shared = {}
      id_items.each do |item|
        key = [item.name, cmd_id_encoding(item)]
        name = shared[key]
        unless name
          base = XtceConverter.xtce_name(item.name)
          base = "CMD_#{base}" if @parameters.key?(base)
          name = parameter_names.allocate(item.name, base)
          shared[key] = name
          @cmd_id_items[name] = item
          @cmd_id_groups[name] = []
        end
        @cmd_id_names[item] = name
        @cmd_id_groups[name] << item
      end

      @arg_names = {}.compare_by_identity
      @arg_type_names = {}.compare_by_identity
      type_names = NameAllocator.new([])
      command_packets.each do |packet_name, packet|
        command_name = @command_names[packet_name]
        arguments = get_sorted_non_id_items(packet.sorted_items)
        argument_names = NameAllocator.new(arguments.map(&:name))
        arguments.each do |item|
          @arg_names[item] = argument_names.allocate(item.name)
          @arg_type_names[item] = type_names.allocate(nil, "#{command_name}_#{@arg_names[item]}")
        end
      end
    end

    # What decides how a command ID item is read and written, so items that differ in
    # any of it can't share a Parameter
    def cmd_id_encoding(item)
      [item.data_type, item.bit_size, item.array_size, item.endianness, item.states,
       item.write_conversion&.to_config(:WRITE), item.read_conversion&.to_config(:READ)]
    end

    # XTCE names for packets, and for the abstract bases of those with ID items, unique
    # among the SequenceContainers or MetaCommands they are written with
    def allocate_packet_names(packets)
      allocator = NameAllocator.new(packets.keys)
      names = packets.keys.to_h { |packet_name| [packet_name, allocator.allocate(packet_name)] }
      bases = {}
      packets.each do |packet_name, packet|
        bases[packet_name] = allocator.allocate(nil, "#{names[packet_name]}_Base") if packet.id_items&.any?
      end
      [names, bases]
    end

    # Whether two telemetry items with the same name can share one Parameter: their
    # types are written the same way, and the time each packet has is the same
    def same_definition?(item, other)
      return item.data_type == other.data_type if item.data_type == :DERIVED || other.data_type == :DERIVED
      return false unless (@signatures[item] ||= type_signature(item)) == (@signatures[other] ||= type_signature(other))
      return false unless same_length?(item, other)

      time = packet_time_item(item)
      other_time = packet_time_item(other)
      return time.nil? && other_time.nil? unless time && other_time

      same_definition?(time, other_time)
    end

    # The time item of a telemetry item's packet, which its TimeAssociation names. The
    # time item is the source of the association, so it doesn't get one: pointing it at
    # itself says a parameter is its own timestamp.
    def packet_time_item(item)
      return nil if item.name == @packet_time_string || @command_items[item]

      time_item = @item_packets[item]&.items&.[](@packet_time_string)
      # An item with no binary encoding has no Parameter to name. A DERIVED item's
      # Parameter is a TODO comment, which names it once it is filled in.
      return nil if time_item.nil? || XTCE_NON_BINARY_DATA_TYPES.include?(time_item.data_type)

      time_item
    end

    # Whether two items with the same signature get their sizes from the same Parameter.
    # A length item after the item has no Parameter name yet, so the signatures can name
    # lengths that end up with different Parameters.
    def same_length?(item, other)
      length = length_item(item)
      other_length = length_item(other)
      return true if length.nil? && other_length.nil?

      !length.nil? && !other_length.nil? && length.name == other_length.name && same_definition?(length, other_length)
    end

    # The item a variable sized item's size comes from, in its packet
    def length_item(item)
      return nil unless item.variable_bit_size

      @item_packets[item]&.items&.[](item.variable_bit_size['length_item_name'])
    end

    # The XML of an item's parameter type, under a placeholder name
    def type_signature(item)
      Nokogiri::XML::Builder.new do |xml|
        xml['xtce'].ParameterTypeSet("xmlns:xtce" => XTCE_NAMESPACE) do
          to_xtce_type(item, 'Parameter', xml, 'DEFINITION')
        end
      end.to_xml
    end

    def create_algorithms(xml, telemetry, target_name)
      return unless telemetry[target_name]
      derived = {}
      telemetry[target_name].each do |packet_name, packet|
        packet.sorted_items.each do |item|
          next if item.data_type != :DERIVED
          next if COSMOS_NATIVE_DERIVED_ITEMS.include?(item.name)
          next if item.name == @packet_time_string
          derived[packet_name] = item
        end
      end
      return unless derived.length > 0
      algorithm_xml = Nokogiri::XML::Builder.new do |alg_xml|
        alg_xml.AlgorithmSet do
          derived.each do |packet_name, item|
            rc = item.read_conversion
            # PythonProxy overrides .class to return a String, so handle both cases
            conv_name = if rc
              rc_class = rc.class
              rc_class.is_a?(String) ? rc_class : rc_class.name
            else
              "NoConversion"
            end
            alg_xml.CustomAlgorithm("name" => "#{packet_name.tr(INVALID_CHARS, REPLACEMENT_CHAR)}_" \
                                    "#{item.name.tr(INVALID_CHARS, REPLACEMENT_CHAR)}_#{conv_name}") do
              alg_xml.ExternalAlgorithmSet do
                alg_xml.ExternalAlgorithm("implementationName" => "TODO", "algorithmLocation" => "TODO")
              end
              alg_xml.InputSet do
                alg_xml.InputParameterInstanceRef( :parameterRef => "TODO", :instance => "0", :useCalibratedValue => "TODO")
              end
              alg_xml.OutputSet do
                alg_xml.OutputParameterRef( :parameterRef => "#{item.name.tr(INVALID_CHARS, REPLACEMENT_CHAR)}")
              end
              alg_xml.TriggerSet( :name => "triggerSet") do
                alg_xml.OnParameterUpdateTrigger( :parameterRef => "TODO")
              end
            end
          end
        end
      end
      xml['xtce'].comment xml_comment_text("TODO \n#{algorithm_xml.to_xml(save_with: Nokogiri::XML::Node::SaveOptions::NO_DECLARATION | Nokogiri::XML::Node::SaveOptions::FORMAT)}\n")
    end

    def create_telemetry(xml, telemetry, target_name)
      # Gather and make unique all the packet items
      return unless telemetry[target_name]

      unique_items = @parameters

      xml['xtce'].TelemetryMetaData do
        # The schema requires at least one child in each set, so emit neither when the
        # target's packets hold nothing but DERIVED items. DERIVED items produce a TODO
        # comment at most, never a ParameterType, so they don't count here.
        if unique_items.any? { |_item_name, item| item.data_type != :DERIVED }
          xml['xtce'].ParameterTypeSet do
            unique_items.each do |name, item|
              to_xtce_type(item, 'Parameter', xml, name)
            end
          end

          xml['xtce'].ParameterSet do
            unique_items.each do |name, item|
              to_xtce_item(item, 'Parameter', xml, name: name, time_item: packet_time_item(item))
            end
          end
        end

        if telemetry[target_name]
          xml['xtce'].ContainerSet do
            telemetry[target_name].each do |packet_name, packet|
              container_name = @container_names[packet_name]
              attrs = { :name => container_name }
              attrs['shortDescription'] = packet.description if packet.description
              has_id_items = (packet.id_items && packet.id_items.length > 0)

              # RestrictionCriteria only exists on a BaseContainer, so a packet with ID
              # items needs something to inherit from: an abstract container holding the
              # entries, which the concrete container then restricts. Pointing the
              # BaseContainer at its own container instead would make it inherit from
              # itself, which is a cycle for any consumer that resolves inheritance.
              if has_id_items
                xml['xtce'].SequenceContainer(:name => @container_base_names[packet_name], :abstract => "true") do
                  process_entry_list(xml, packet, :TELEMETRY)
                end
              end

              xml['xtce'].SequenceContainer(attrs) do
                # Adds an alias if the name had to change
                if container_name != packet_name
                  xml['xtce'].AliasSet do
                    xml['xtce'].Alias(:nameSpace => ALIAS_NAMESPACE, :alias => packet_name)
                  end
                end
                if packet.short_buffer_allowed
                  xml['xtce'].AncillaryDataSet do
                    xml['xtce'].AncillaryData("true", :name => "ALLOW_SHORT")
                  end
                end
                if has_id_items
                  # The entries come from the base container. EntryList is required.
                  xml['xtce'].EntryList
                  xml['xtce'].BaseContainer(:containerRef => @container_base_names[packet_name]) do
                    xml['xtce'].RestrictionCriteria do
                      xml['xtce'].ComparisonList do
                        packet.id_items.each do |item|
                          xml['xtce'].Comparison(comparison_attributes(@param_names[item], item))
                        end
                      end
                    end
                  end
                else
                  process_entry_list(xml, packet, :TELEMETRY)
                end
              end # SequenceContainer
            end # telemetry.each
          end # ContainerSet
        end # if telemetry[target_name]
      end # TelemetryMetaData
    end

    def create_commands(xml, commands, target_name)
      return unless commands[target_name]

      xml['xtce'].CommandMetaData do
        unique_id_items = @cmd_id_items
        # Commands sharing an ID item share its Parameter, so its ValidRange has to hold
        # every command's ID value
        @valid_range_overrides = {}.compare_by_identity
        unique_id_items.each do |name, item|
          ranges = @cmd_id_groups[name].filter_map(&:range)
          next if ranges.length <= 1

          @valid_range_overrides[item] = ranges.map(&:first).min..ranges.map(&:last).max
        end
        # Create Parameters for any ID item so it can be used in a comparison.
        if unique_id_items.size > 0
          xml['xtce'].ParameterTypeSet do
            unique_id_items.each do |name, item|
              to_xtce_type(item, 'Parameter', xml, name)
            end
          end
          xml['xtce'].ParameterSet do
            unique_id_items.each do |name, item|
              to_xtce_item(item, 'Parameter', xml, name: name)
            end
          end
        end
        # An item is an ID only in its own command, so it is the command's ID items
        # that become Parameters rather than arguments
        arguments = commands[target_name].values.flat_map do |packet|
          packet.items.values.select { |arg| @arg_names.key?(arg) }
        end
        # The schema requires at least one type in an ArgumentTypeSet
        unless arguments.empty?
          xml['xtce'].ArgumentTypeSet do
            arguments.each do |arg|
              to_xtce_type(arg, 'Argument', xml, @arg_type_names[arg])
            end
          end
        end
        xml['xtce'].MetaCommandSet do
          commands[target_name].each do |packet_name, packet|
            command_name = @command_names[packet_name]
            attrs = { :name => command_name }
            attrs['shortDescription'] = packet.description if packet.description
            argument_list_sorted_items = get_sorted_non_id_items(packet.sorted_items)
            has_id_items = (packet.id_items && packet.id_items.length > 0)

            # Like telemetry above, the ID comparisons live in a RestrictionCriteria,
            # which only exists on a BaseContainer, so emit an abstract MetaCommand
            # holding the arguments and entries for the concrete one to inherit and
            # restrict. Referencing its own CommandContainer would be a cycle.
            if has_id_items
              xml['xtce'].MetaCommand(:name => @command_base_names[packet_name], :abstract => "true") do
                if argument_list_sorted_items.size > 0
                  xml['xtce'].ArgumentList do
                    argument_list_sorted_items.each do |item|
                      to_xtce_item(item, 'Argument', xml, name: @arg_names[item], type_name: @arg_type_names[item])
                    end
                  end # ArgumentList
                end
                xml['xtce'].CommandContainer(:name => "#{command_name}_CommandsBase") do
                  process_entry_list(xml, packet, :COMMAND)
                end # Command Container
              end # MetaCommand
            end

            xml['xtce'].MetaCommand(attrs) do
              if command_name != packet_name
                xml['xtce'].AliasSet do
                  xml['xtce'].Alias(:nameSpace => ALIAS_NAMESPACE, :alias => packet_name)
                end # AliasSet
              end # If packet contains invalid chars
              if has_id_items
                xml['xtce'].BaseMetaCommand(:metaCommandRef => @command_base_names[packet_name])
              elsif argument_list_sorted_items.size > 0
                xml['xtce'].ArgumentList do
                  argument_list_sorted_items.each do |item|
                    to_xtce_item(item, 'Argument', xml, name: @arg_names[item], type_name: @arg_type_names[item])
                  end
                end # ArgumentList
              end # If Arguments List is greater than 0
              xml['xtce'].CommandContainer(:name => "#{command_name}_Commands") do
                if has_id_items
                  # The entries come from the base container. EntryList is required.
                  xml['xtce'].EntryList
                  # A CommandContainer allows only one BaseContainer, so emit all ID
                  # comparisons in a single RestrictionCriteria/ComparisonList.
                  xml['xtce'].BaseContainer(:containerRef => "#{command_name}_CommandsBase") do
                    xml['xtce'].RestrictionCriteria do
                      xml['xtce'].ComparisonList do
                        packet.id_items.each do |item|
                          xml['xtce'].Comparison(comparison_attributes(@cmd_id_names[item], item))
                        end
                      end
                    end # Restriction Criteria
                  end # Base Container
                else
                  process_entry_list(xml, packet, :COMMAND)
                end # If id items
              end # Command Container
              significance = significance_attributes(packet)
              xml['xtce'].DefaultSignificance(significance) if significance
            end # MetaCommand
          end # each command packet
        end # MetaCommandSet
      end # CommandMetaData
    end

    # The value is the raw ID value. useCalibratedValue defaults to true, which makes the
    # value a state name for an enumerated parameter and a calibrated value for one with
    # a calibrator, so items with states or a conversion turn it off.
    def comparison_attributes(parameter_ref, item)
      attributes = { :parameterRef => parameter_ref, :value => item.id_value }
      attributes[:useCalibratedValue] = "false" if item.states || item.read_conversion || item.write_conversion
      attributes
    end

    def get_numerical_item_initial_value(item)
      initial_value = nil
      if item.states && item.default && !item.array_size
        # Invert hash so we can get the initial value. If not found remove the initial value.
        inverted_enum_states = item.states.invert
        if inverted_enum_states.include?(item.default)
          initial_value = inverted_enum_states[item.default]
        end
      elsif item.default && !item.array_size
        initial_value = item.default
      end
      if initial_value == "1970-01-01T00:00:00Z"
      initial_value = 0
      end
      initial_value
    end

    # Ending index of an array item's single dimension. XTCE indices are inclusive, so
    # an array of N elements ends at N - 1. A non-positive bit size means a variable
    # length array whose element count isn't known at export time, reported as a single
    # element.
    def array_ending_index(item)
      return 0 if item.bit_size <= 0 || item.array_size <= 0

      (item.array_size / item.bit_size) - 1
    end

    # Initial value for a String or Binary type. Pass :BLOCK / 'Binary' for binary
    # items and :STRING / 'String' for string items.
    def get_string_or_block_initial_value(item, string_or_binary)
      initial_value = nil
      if item.default && !item.array_size
        if string_or_binary == :BLOCK || string_or_binary == 'Binary'
          # Binary initialValue is xs:hexBinary: raw hex digits, no 0x prefix
          initial_value = item.default.simple_formatted
        elsif !item.default.is_printable? || item.default.upcase.start_with?('0X')
          # XML can't carry the non printable bytes of a string default, so COSMOS
          # writes them as a 0x prefixed hex escape. A printable default that starts
          # with 0x has to be escaped the same way, otherwise the importer reads it
          # back as binary and "0xABCD" round trips as the bytes \xAB\xCD.
          initial_value = '0x' + item.default.simple_formatted
        else
          # String initialValue is the value itself. Quoting it (inspect) would make
          # the quotes part of the default for anything but our own importer.
          initial_value = item.default
        end
      end
      initial_value
    end

    def get_sorted_non_id_items(items)
      sorted_items = []
      items.each do |item|
        next if item.data_type == :DERIVED || XTCE_NON_BINARY_DATA_TYPES.include?(item.data_type)
        next if item.id_value
        sorted_items.push(item)
      end
      sorted_items
    end

    # This method is almost the same for commands and telemetry except for the
    # XML element name: [Array]ArgumentRefEntry vs [Array]ParameterRefEntry,
    # and XML reference: argumentRef vs parameterRef.
    # Thus we build the name and use send to dynamically dispatch.
    def process_entry_list(xml, packet, _cmd_vs_tlm)
      xml['xtce'].EntryList do
        packed = packet.packed?
        # The entry before this one, while COSMOS moves this one by a variable size
        previous = nil
        packet.sorted_items.each do |item|
          next if item.data_type == :DERIVED
          if XTCE_NON_BINARY_DATA_TYPES.include?(item.data_type)
            xml.comment xml_comment_text(" COSMOS #{item.data_type} item #{item.name} has no binary encoding and is not exported ")
            next
          end
          temp_type, reference = entry_reference(item)
          # A whole fixed command array can use the dimensions on its argument type.
          fixed_command_array = temp_type == 'Argument' && item.array_size&.positive? &&
                                item.bit_size.positive? && !item.variable_bit_size
          if item.array_size && !fixed_command_array
            # XTCE 1.2 defines dedicated argumentRef/parameterRef attributes for
            # Array{Argument,Parameter}RefEntry, so derive the reference from the type.
            reference_symbol = "#{temp_type.downcase}Ref".to_sym
            xml['xtce'].public_send(:"Array#{temp_type}RefEntry", reference_symbol => reference) do
              set_location(xml, item, previous) if !packed
              to_xtce_dimension_list(item, temp_type, xml)
            end
          else
            if packed
              xml['xtce'].public_send(:"#{temp_type}RefEntry", :"#{temp_type.downcase}Ref" => reference)
            else
              xml['xtce'].public_send(:"#{temp_type}RefEntry", :"#{temp_type.downcase}Ref" => reference) do
                set_location(xml, item, previous)
              end
            end
          end
          previous = item if previous || moved_by_size?(item)
        end
      end
    end

    # What declares an item, a Parameter or an Argument, and the name it is declared
    # with. A command's ID items are Parameters in CommandMetaData, so they can be
    # compared.
    def entry_reference(item)
      if @command_items.key?(item)
        return ['Parameter', @cmd_id_names[item]] if item.id_value

        ['Argument', @arg_names[item] || XtceConverter.xtce_name(item.name)]
      else
        ['Parameter', @param_names[item] || XtceConverter.xtce_name(item.name)]
      end
    end

    # Whether COSMOS moves the entries after an item by the item's size
    def moved_by_size?(item)
      item.variable_bit_size && item.original_bit_offset >= 0 && !item.parent_item
    end

    # Where an entry is. After a variable sized entry COSMOS moves an entry by that
    # entry's size, so it is placed from the end of the entry before it, which XTCE
    # moves the same way.
    def set_location(xml, item, previous)
      if previous && item.original_bit_offset >= 0
        previous_size = previous.original_array_size || previous.original_bit_size
        xml['xtce'].LocationInContainerInBits(:referenceLocation => 'previousEntry') do
          xml['xtce'].FixedValue(item.original_bit_offset - (previous.original_bit_offset + previous_size))
        end
      else
        set_fixed_value(xml, item)
      end
    end

    def set_fixed_value(xml, item)
      if item.bit_offset >= 0
        xml['xtce'].LocationInContainerInBits(:referenceLocation => 'containerStart') do
          xml['xtce'].FixedValue(item.bit_offset)
        end
      else
        xml['xtce'].LocationInContainerInBits(:referenceLocation => 'containerEnd') do
          xml['xtce'].FixedValue(-item.bit_offset)
        end
      end
    end

    # Writes an item's type, named name + '_Type' (and name + '_ArrayType' for an
    # array). For a parameter, name is also the parameter's name.
    def to_xtce_type(item, param_or_arg, xml, name)
      if unix_time?(item, param_or_arg)
        to_xtce_time(item, param_or_arg, xml, name)
        return
      end

      case item.data_type
      when :INT, :UINT
        to_xtce_int(item, param_or_arg, xml, name)
      when :FLOAT
        to_xtce_float(item, param_or_arg, xml, name)
      when :STRING
        to_xtce_string(item, param_or_arg, xml, 'String', name)
      when :BLOCK
        to_xtce_string(item, param_or_arg, xml, 'Binary', name)
      when :DERIVED
        if !COSMOS_NATIVE_DERIVED_ITEMS.include?(item.name)
          to_xtce_derived(item, param_or_arg, xml)
        end
      end

      # Handle arrays
      if item.array_size
        # The above will have created the type for the array entries.   Now we create the type for the actual array.

        attrs = { :name => "#{name}_ArrayType" }
        attrs[:shortDescription] = item.description if item.description
        attrs[:arrayTypeRef] = "#{name}_Type"
        xml['xtce'].public_send('Array' + param_or_arg + 'Type', attrs) do
          to_xtce_dimension_list(item, param_or_arg, xml)
        end # Array<param_or_arg>Type
      end
    end

    # COSMOS HAZARDOUS commands are XTCE critical. RESTRICTED commands, which need
    # approval when critical commanding is on, are vital.
    def significance_attributes(packet)
      if packet.hazardous
        attrs = { :consequenceLevel => 'critical' }
        description = packet.hazardous_description.to_s
        attrs[:reasonForWarning] = description unless description.empty?
        attrs
      elsif packet.restricted
        { :consequenceLevel => 'vital' }
      end
    end

    # Persistence and the enabled flag are on the item, for every limits set
    def alarm_attributes(item)
      attrs = {}
      persistence = item.limits.persistence_setting
      attrs[:minViolations] = persistence if persistence && persistence != 1
      attrs[:disabled] = 'true' unless item.limits.enabled
      attrs
    end

    # XTCE alarm levels for the COSMOS state colors
    STATE_COLOR_ALARM_LEVELS = { :GREEN => 'normal', :YELLOW => 'warning', :RED => 'critical' }.freeze
    private_constant :STATE_COLOR_ALARM_LEVELS

    # The DEFAULT limits set as static alarm ranges. COSMOS's operational (green)
    # range and other limits sets have no XTCE form, so cosmos_lines carries them.
    def to_xtce_limits(item, xml)
      limits_values = item.limits_values&.[](:DEFAULT)
      return unless limits_values

      xml['xtce'].DefaultAlarm(alarm_attributes(item)) do
        xml['xtce'].StaticAlarmRanges do
          # Undefined (nil) limits are left out to create one sided ranges
          warning = { :minInclusive => limits_values[1], :maxInclusive => limits_values[2] }.compact
          critical = { :minInclusive => limits_values[0], :maxInclusive => limits_values[3] }.compact
          xml['xtce'].WarningRange(warning) unless warning.empty?
          xml['xtce'].CriticalRange(critical) unless critical.empty?
        end
      end
    end

    # State colors as an enumeration alarm. A state for any other value has no
    # enumeration for an alarm to name, so it is COSMOS AncillaryData.
    def to_xtce_state_alarms(item, xml)
      return unless item.state_colors

      colors = item.state_colors.reject { |state_name, _color| item.states[state_name] == Packet::ANY_STATE }
      return if colors.empty?

      xml['xtce'].DefaultAlarm(alarm_attributes(item)) do
        xml['xtce'].EnumerationAlarmList do
          colors.each do |state_name, color|
            xml['xtce'].EnumerationAlarm(:alarmLevel => STATE_COLOR_ALARM_LEVELS[color], :enumerationLabel => state_name)
          end
        end
      end
    end

    # Quotes a COSMOS configuration parameter if it needs it. A value holding both
    # quote characters is double quoted with its double quotes and backslashes escaped
    # by a backslash, so it stays one parameter. The importer undoes the escapes when
    # the quoted text holds an escaped quote.
    def config_quote(value)
      value = value.to_s
      return value if !value.empty? && !value.match?(/[\s"'#]/)
      return "\"#{value}\"" unless value.include?('"')
      return "'#{value}'" unless value.include?("'")

      escaped = value.gsub('\\') { '\\\\' }.gsub('"') { '\\"' }
      "\"#{escaped}\""
    end

    # The calibrator XTCE can hold for an item: a polynomial, or for a parameter a
    # segmented polynomial, which becomes context calibrators that compare the
    # parameter's own raw value
    #
    # Only Integer and Float types write a calibrator, so an enumerated item has none.
    # A command's ID items are Parameters, but they are arguments on import, which have
    # no context calibrators, so a segmented polynomial is telemetry only.
    def native_calibrator(item, param_or_arg)
      return nil if item.states || ![:INT, :UINT, :FLOAT].include?(item.data_type)

      conversion = item.read_conversion || item.write_conversion
      return conversion if conversion.class == PolynomialConversion
      # XTCE uses the first context that matches, so it can't say which of two segments
      # with the same lower bound COSMOS uses, and those stay COSMOS AncillaryData
      if conversion.class == SegmentedPolynomialConversion && param_or_arg == 'Parameter' &&
         item.read_conversion.equal?(conversion) && !@command_items.key?(item) &&
         conversion.segments.map(&:lower_bound).uniq.length == conversion.segments.length
        return conversion
      end

      nil
    end

    # Whether the item's type writes its DEFAULT limits as a DefaultAlarm. Only
    # Integer and Float parameter types do.
    def writes_default_alarm?(item, param_or_arg)
      param_or_arg == 'Parameter' && !item.states && [:INT, :UINT, :FLOAT].include?(item.data_type) &&
        !unix_time?(item, param_or_arg)
    end

    # Whether the item's XTCE type is a float, which is what decides its NumberFormat
    def xtce_float_type?(item, param_or_arg)
      item.data_type == :FLOAT || !native_calibrator(item, param_or_arg).nil?
    end

    # Whether the item's format string can be written as an XTCE NumberFormat that
    # reads back as the same format string
    def exact_number_format?(item, param_or_arg)
      return false unless item.format_string
      # Only Integer and Float types have a ToString
      return false if item.states || unix_time?(item, param_or_arg) || ![:INT, :UINT, :FLOAT].include?(item.data_type)

      float = xtce_float_type?(item, param_or_arg)
      attrs = XtceConverter.format_string_to_number_format(item.format_string, float)
      attrs && XtceConverter.number_format_to_format_string(attrs, float) == item.format_string
    end

    def to_xtce_number_format(item, param_or_arg, xml)
      return unless item.format_string
      return if item.states || ![:INT, :UINT, :FLOAT].include?(item.data_type)

      attrs = XtceConverter.format_string_to_number_format(item.format_string, xtce_float_type?(item, param_or_arg))
      return unless attrs

      xml['xtce'].ToString do
        xml['xtce'].NumberFormat(attrs)
      end
    end

    # COSMOS keywords for the item settings XTCE has no element for, written as
    # AncillaryData for the COSMOS importer to apply
    def cosmos_lines(item, param_or_arg)
      lines = []
      if param_or_arg == 'Parameter' && item.limits_values
        persistence = item.limits.persistence_setting || 1
        enabled = item.limits.enabled ? 'ENABLED' : 'DISABLED'
        item.limits_values.each do |limits_set, values|
          # The DEFAULT set is an XTCE alarm unless it has an operational (green) range,
          # or the item's type has no alarm
          next if limits_set == :DEFAULT && values.length <= 4 && writes_default_alarm?(item, param_or_arg)

          # NONE keeps an undefined limit's place
          lines << "LIMITS #{limits_set} #{persistence} #{enabled} #{values.map { |value| value.nil? ? 'NONE' : value }.join(' ')}"
        end
      end
      if item.format_string && !exact_number_format?(item, param_or_arg)
        lines << "FORMAT_STRING #{config_quote(item.format_string)}"
      end
      [[item.read_conversion, 'READ'], [item.write_conversion, 'WRITE']].each do |conversion, read_or_write|
        next unless conversion.class == SegmentedPolynomialConversion
        next if native_calibrator(item, param_or_arg).equal?(conversion)

        lines.concat(conversion.to_config(read_or_write).lines.map(&:strip))
      end
      if item.states
        item.states.each do |state_name, state_value|
          if state_value == Packet::ANY_STATE
            # XTCE has no enumeration for any other value
            line = "STATE #{config_quote(state_name)} #{state_value}"
            if param_or_arg == 'Parameter'
              color = item.state_colors&.[](state_name)
              line << " #{color}" if color
            elsif item.hazardous&.key?(state_name)
              description = item.hazardous[state_name].to_s
              line << " HAZARDOUS"
              line << " #{config_quote(description)}" unless description.empty?
            elsif item.messages_disabled&.[](state_name)
              line << " DISABLE_MESSAGES"
            end
            lines << line
          elsif item.hazardous&.key?(state_name)
            description = item.hazardous[state_name].to_s
            line = "STATE #{config_quote(state_name)} #{config_quote(state_value)} HAZARDOUS"
            line << " #{config_quote(description)}" unless description.empty?
            lines << line
          elsif item.messages_disabled&.[](state_name)
            lines << "STATE #{config_quote(state_name)} #{config_quote(state_value)} DISABLE_MESSAGES"
          end
        end
      end
      lines
    end

    # AncillaryDataSet comes before everything else a type holds
    def to_xtce_ancillary_data(item, param_or_arg, xml)
      lines = cosmos_lines(item, param_or_arg)
      return if lines.empty?

      xml['xtce'].AncillaryDataSet do
        lines.each do |line|
          xml['xtce'].AncillaryData(line, :name => XtceParser::COSMOS_ANCILLARY_DATA_NAME)
        end
      end
    end

    # A UNIX time conversion of the item's own raw seconds is an XTCE absolute time
    def unix_time?(item, param_or_arg)
      return false unless param_or_arg == 'Parameter'

      conversion = item.read_conversion
      return false unless conversion.class == UnixTimeConversion

      params = conversion.params
      params[0].to_s.upcase == item.name && params[1].nil? && params.length == 2 &&
        [:INT, :UINT, :FLOAT].include?(item.data_type) && !item.array_size
    end

    def xtce_number(value)
      (value == value.to_i) ? value.to_i : value
    end

    # The size of a variable sized item from its length item: a DynamicValue whose
    # LinearAdjustment turns the length into a count of unit_bits sized units
    def to_xtce_dynamic_value(item, param_or_arg, xml, unit_bits, intercept_adjust = 0)
      variable = item.variable_bit_size
      slope = xtce_number(variable['length_bits_per_count'].to_f / unit_bits)
      intercept = xtce_number((variable['length_value_bit_offset'].to_f / unit_bits) + intercept_adjust)
      length_item = @item_packets[item]&.items&.[](variable['length_item_name'])
      # The length item's own declaration decides the reference: a command's ID item is
      # a Parameter even when the item it sizes is an argument
      reference_type, length_name = length_item ? entry_reference(length_item) : [param_or_arg, XtceConverter.xtce_name(variable['length_item_name'])]
      xml['xtce'].DynamicValue do
        if reference_type == 'Argument'
          xml['xtce'].ArgumentInstanceRef(:argumentRef => length_name)
        else
          xml['xtce'].ParameterInstanceRef(:parameterRef => length_name)
        end
        xml['xtce'].LinearAdjustment(:slope => slope, :intercept => intercept) unless slope == 1 && intercept == 0
      end
    end

    # The most bits a variable sized string can have, over every value its length item
    # holds, or nil when no bound fits maxSizeInBits, an xs:long. The bits per count
    # can be negative, so the most bits can come from the smallest length.
    def variable_string_max_bits(item)
      variable = item.variable_bit_size
      length_item = @item_packets[item]&.items&.[](variable['length_item_name'])
      if length_item && [:INT, :UINT].include?(length_item.data_type) && !length_item.read_conversion && length_item.bit_size > 0
        if length_item.data_type == :UINT
          counts = [0, (2**length_item.bit_size) - 1]
        else
          counts = [-(2**(length_item.bit_size - 1)), (2**(length_item.bit_size - 1)) - 1]
        end
        bits = counts.map { |count| (count * variable['length_bits_per_count']) + variable['length_value_bit_offset'] }.max
        return bits if bits > 0 && bits <= XS_LONG_MAX
      end
      nil
    end

    # XML comments can't hold two hyphens in a row, which an item name can
    def xml_comment_text(text)
      text.gsub(/-(?=-)/, '- ')
    end

    # An array's single dimension. A variable sized array's ending index comes from its
    # length item: the element count - 1.
    def to_xtce_dimension_list(item, param_or_arg, xml)
      xml['xtce'].DimensionList do
        xml['xtce'].Dimension do
          xml['xtce'].StartingIndex do
            xml['xtce'].FixedValue(0)
          end
          xml['xtce'].EndingIndex do
            if item.variable_bit_size
              to_xtce_dynamic_value(item, param_or_arg, xml, item.bit_size, -1)
            else
              # OpenC3 only supports one-dimensional arrays, which is the single
              # Dimension above. The indices give that dimension's length.
              xml['xtce'].FixedValue(array_ending_index(item))
            end
          end
        end
      end
    end

    def to_xtce_int(item, param_or_arg, xml, name)
      attrs = { :name => "#{name}_Type" }
      attrs[:initialValue] = item.default if item.default and !item.array_size
      attrs[:shortDescription] = item.description if item.description
      if attrs[:initialValue] == "1970-01-01T00:00:00Z"
        attrs[:initialValue] = "0"
      end
      if item.states and item.default and item.states.key(item.default)
        attrs[:initialValue] = item.states.key(item.default) and !item.array_size
      end
      if item.data_type == :INT
        signed = 'true'
        encoding = 'twosComplement'
      else
        signed = 'false'
        encoding = 'unsigned'
      end
      encoding_attrs = { :sizeInBits => item.bit_size, :encoding => encoding }
      if item.states
        # Invert hash so we can get the initial value. If not found remove the initial value.
        inverted_enum_states = item.states.invert
        if inverted_enum_states.include?(item.default)
          attrs[:initialValue] = inverted_enum_states[item.default]
        else
          attrs.delete(:initialValue)
        end
        encoding_attrs[:byteOrder] = "leastSignificantByteFirst" if item.endianness == :LITTLE_ENDIAN and item.bit_size > 8
        xml['xtce'].public_send('Enumerated' + param_or_arg + 'Type', attrs) do
          to_xtce_ancillary_data(item, param_or_arg, xml)
          to_xtce_units(item, xml)
          xml['xtce'].IntegerDataEncoding(encoding_attrs)
          xml['xtce'].EnumerationList do
            item.states.each do |state_name, state_value|
              # Skip the special OpenC3 'ANY' enumerated state
              next if state_value == 'ANY'

              xml['xtce'].Enumeration(:value => state_value, :label => state_name)
            end
          end
          to_xtce_state_alarms(item, xml) if param_or_arg == 'Parameter'
        end
      else
        if native_calibrator(item, param_or_arg)
          type_string = 'Float' + param_or_arg + 'Type'
        else
          type_string = 'Integer' + param_or_arg + 'Type'
          attrs[:signed] = signed
          # An integer initialValue is an xs:long (for arguments too since XTCE 1.3), so
          # a 64-bit unsigned default above XS_LONG_MAX cannot be written
          initial_value = attrs[:initialValue]
          if initial_value.is_a?(Integer) and (initial_value < XS_LONG_MIN or initial_value > XS_LONG_MAX)
            attrs.delete(:initialValue)
          end
        end
        encoding_attrs[:byteOrder] = "leastSignificantByteFirst" if item.endianness == :LITTLE_ENDIAN and item.bit_size >= 8
        xml['xtce'].public_send(type_string, attrs) do
          to_xtce_ancillary_data(item, param_or_arg, xml)
          to_xtce_units(item, xml)
          xml['xtce'].IntegerDataEncoding(encoding_attrs) do
            to_xtce_conversion(item, param_or_arg, xml, name)
          end
          # ToString and ValidRange come from IntegerDataType (or FloatDataType) and
          # DefaultAlarm from the parameter type, which extends it, so this order holds.
          to_xtce_number_format(item, param_or_arg, xml)
          to_xtce_valid_range(item, param_or_arg, xml)
          to_xtce_limits(item, xml) if param_or_arg == 'Parameter'
        end # Type
      end # if item.states
    end

    def to_xtce_float(item, param_or_arg, xml, name)
      attrs = { :name => "#{name}_Type", :sizeInBits => item.bit_size }
      attrs[:initialValue] = item.default if item.default and !item.array_size
      attrs[:shortDescription] = item.description if item.description
      encoding_attrs = { :sizeInBits => item.bit_size, :encoding => 'IEEE754_1985' }
      encoding_attrs[:byteOrder] = "leastSignificantByteFirst" if item.endianness == :LITTLE_ENDIAN and item.bit_size >= 8
      xml['xtce'].public_send('Float' + param_or_arg + 'Type', attrs) do
        to_xtce_ancillary_data(item, param_or_arg, xml)
        to_xtce_units(item, xml)
        xml['xtce'].FloatDataEncoding(encoding_attrs) do
          to_xtce_conversion(item, param_or_arg, xml, name)
        end
        # ToString and ValidRange come from FloatDataType and DefaultAlarm from
        # FloatParameterType, which extends it, so this order holds.
        to_xtce_number_format(item, param_or_arg, xml)
        to_xtce_valid_range(item, param_or_arg, xml)
        to_xtce_limits(item, xml) if param_or_arg == 'Parameter'
      end
    end

    # An item holding UNIX seconds, converted to a time, is an XTCE absolute time
    def to_xtce_time(item, param_or_arg, xml, name)
      attrs = { :name => "#{name}_Type" }
      attrs[:shortDescription] = item.description if item.description
      encoding_attrs = { :sizeInBits => item.bit_size }
      encoding_attrs[:byteOrder] = "leastSignificantByteFirst" if item.endianness == :LITTLE_ENDIAN and item.bit_size >= 8
      xml['xtce'].public_send('AbsoluteTime' + param_or_arg + 'Type', attrs) do
        to_xtce_ancillary_data(item, param_or_arg, xml)
        xml['xtce'].Encoding(:units => 'seconds') do
          if item.data_type == :FLOAT
            xml['xtce'].FloatDataEncoding(encoding_attrs.merge(:encoding => 'IEEE754_1985'))
          else
            xml['xtce'].IntegerDataEncoding(encoding_attrs.merge(:encoding => (item.data_type == :INT) ? 'twosComplement' : 'unsigned'))
          end
        end
        xml['xtce'].ReferenceTime do
          xml['xtce'].Epoch('UNIX')
        end
      end
    end

    # Emit the item minimum / maximum as an XTCE ValidRange. Arguments wrap it in a
    # ValidRangeSet; parameters use a bare ValidRange.
    def to_xtce_valid_range(item, param_or_arg, xml)
      range = @valid_range_overrides&.[](item) || item.range
      return unless range

      minimum = range.first
      maximum = range.last
      if item.data_type == :INT or item.data_type == :UINT
        # IntegerRangeType is xs:long, so a wider range (a full 64 bit UINT, for
        # example) can't be expressed and is dropped rather than emitted invalid.
        return if minimum < XS_LONG_MIN or maximum > XS_LONG_MAX
      else
        # FloatRangeType is xs:double, which covers any finite float. Infinity and NaN
        # have no valid xs:double lexical form here, so skip them.
        return unless minimum.finite? and maximum.finite?
      end

      if param_or_arg == "Parameter"
        xml['xtce'].ValidRange(:minInclusive => minimum, :maxInclusive => maximum)
      else
        xml['xtce'].ValidRangeSet do
          xml['xtce'].ValidRange(:minInclusive => minimum, :maxInclusive => maximum)
        end
      end
    end

    def to_xtce_string(item, param_or_arg, xml, string_or_binary, name)
      attrs = { :name => "#{name}_Type" }
      attrs[:characterWidth] = 8 if string_or_binary == 'String'
      initial_value = get_string_or_block_initial_value(item, string_or_binary)
      attrs[:initialValue] = initial_value if initial_value
      attrs[:shortDescription] = item.description if item.description
      # An array's elements are fixed size: the array itself is what varies
      variable = item.variable_bit_size && !item.array_size
      xml['xtce'].public_send(string_or_binary + param_or_arg + 'Type', attrs) do
        to_xtce_ancillary_data(item, param_or_arg, xml)
        # Strings and Blocks don't get a byteOrder
        to_xtce_units(item, xml)
        if string_or_binary == 'String'
          xml['xtce'].StringDataEncoding(:encoding => 'UTF-8') do
            if variable
              # The length item gives the size and the string ends at its first zero byte
              max_bits = variable_string_max_bits(item)
              # With no bound XTCE can hold, the largest it can is still a valid bound for
              # any string a packet can hold, but not for every value of the length item
              xml.comment xml_comment_text(" COSMOS STRING item #{item.name} can be longer than the largest maxSizeInBits XTCE allows ") unless max_bits
              xml['xtce'].Variable(:maxSizeInBits => max_bits || XS_LONG_MAX) do
                to_xtce_dynamic_value(item, param_or_arg, xml, 1)
                xml['xtce'].TerminationChar("00")
              end
            else
              xml['xtce'].SizeInBits do
                xml['xtce'].Fixed do
                  if item.bit_size != 0
                    xml['xtce'].FixedValue(item.bit_size.to_s)
                  else
                    xml['xtce'].FixedValue(DYNAMIC_STRING_LEN)
                  end # if statement
                end # </Fixed>
                xml['xtce'].TerminationChar("00")
              end # </SizeInBits>
            end
          end # </StringDataEncoding>
        else
          xml['xtce'].BinaryDataEncoding do
            xml['xtce'].SizeInBits do
              if variable
                to_xtce_dynamic_value(item, param_or_arg, xml, 1)
              else
                xml['xtce'].FixedValue(item.bit_size.to_s)
              end
            end
          end
        end
      end
    end

    def to_xtce_derived(item, param_or_arg, xml)
      type_name = "#{item.name.tr(INVALID_CHARS, REPLACEMENT_CHAR)}_Type"
      if item.name == @packet_time_string
        text = "TODO: \n" \
               "\t<xtce:AbsoluteTime#{param_or_arg}Type name=\"#{type_name}\">\n" \
               "\t\t<TODO/>\n" \
               "\t</xtce:AbsoluteTime#{param_or_arg}Type>\n"
      else
        description_string = item.description ? "shortDescription=\"#{item.description}\"" : ""
        text = "TODO: \n" \
               "\t<xtce:TODO#{param_or_arg}Type name=\"#{type_name}\" #{description_string} />\n"
      end
      xml << "\n<!--#{xml_comment_text(text)}-->\n"
    end

    # Writes an item's Parameter or Argument, named name and referencing the type
    # named type_name + '_Type' (or '_ArrayType'). A parameter's type has its name.
    def to_xtce_item(item, param_or_arg, xml, name:, type_name: name, time_item: nil)
      if item.array_size
        type_suffix = "_ArrayType"
      else
        type_suffix = "_Type"
      end
      attrs = { :name => name, "#{param_or_arg.downcase}TypeRef" => type_name + type_suffix }
      needs_alias = name != item.name
      if param_or_arg.downcase == "argument"
        initial_value = case item.data_type
        when :INT, :UINT, :FLOAT
          get_numerical_item_initial_value(item)
        when :STRING, :BLOCK
          get_string_or_block_initial_value(item, item.data_type)
        when :DERIVED
          nil
        end
        attrs[:initialValue] = initial_value unless initial_value.nil?
      end
      if item.data_type == :DERIVED
        if COSMOS_NATIVE_DERIVED_ITEMS.include?(item.name)
          return
        end
        parameter_comment = " TODO: \n" \
                 "\t<xtce:#{param_or_arg} name=\"#{item.name.tr(INVALID_CHARS, REPLACEMENT_CHAR)}\" #{param_or_arg.downcase}TypeRef=\"#{item.name.tr(INVALID_CHARS, REPLACEMENT_CHAR)}_Type\">\n" \
                 "\t\t<xtce:ParameterProperties dataSource=\"derived\"/>\n"

        if needs_alias
          parameter_comment += "\t\t<xtce:AliasSet>\n" \
                 "\t\t\t<xtce:Alias nameSpace=\"COSMOS\" alias=\"#{item.name.tr(INVALID_CHARS, REPLACEMENT_CHAR)}\"/>\n" \
                 "\t\t</xtce:AliasSet>\n"
        end
        parameter_comment += "\t</xtce:#{param_or_arg}>\n"
        xml << "\n<!--#{xml_comment_text(parameter_comment)}-->\n"
      else
        xml['xtce'].public_send(param_or_arg, attrs) do
          if needs_alias
            xml['xtce'].AliasSet do
              xml['xtce'].Alias(:nameSpace => ALIAS_NAMESPACE, :alias => item.name)
            end
          end
          if time_item
            xml['xtce'].ParameterProperties do
              xml['xtce'].TimeAssociation(:parameterRef => @param_names[time_item])
            end
          end
        end
      end
    end

    def to_xtce_units(item, xml)
      if item.units
        xml['xtce'].UnitSet do
          xml['xtce'].Unit(item.units, :description => item.units_full)
        end
      else
        xml['xtce'].UnitSet
      end
    end

    def to_xtce_conversion(item, param_or_arg, xml, parameter_ref)
      conversion = native_calibrator(item, param_or_arg)
      if conversion.class == PolynomialConversion
        xml['xtce'].DefaultCalibrator do
          to_xtce_polynomial(conversion.coeffs, xml)
        end
      elsif conversion.class == SegmentedPolynomialConversion
        # COSMOS uses the segment with the highest lower bound at or below the raw value
        # and the lowest segment below them all. XTCE uses the first context that
        # matches, so the contexts go from the highest bound down, and the default
        # calibrator is the lowest segment.
        segments = conversion.segments.sort_by { |segment| -segment.lower_bound }
        xml['xtce'].DefaultCalibrator do
          to_xtce_polynomial(segments[-1].coeffs, xml)
        end
        xml['xtce'].ContextCalibratorList do
          segments.each do |segment|
            xml['xtce'].ContextCalibrator do
              xml['xtce'].ContextMatch do
                xml['xtce'].Comparison(:parameterRef => parameter_ref, :useCalibratedValue => 'false',
                                       :comparisonOperator => '>=', :value => segment.lower_bound)
              end
              xml['xtce'].Calibrator do
                to_xtce_polynomial(segment.coeffs, xml)
              end
            end
          end
        end
      end
    end

    def to_xtce_polynomial(coeffs, xml)
      xml['xtce'].PolynomialCalibrator do
        coeffs.each_with_index do |coeff, index|
          xml['xtce'].Term(:coefficient => Float(coeff), :exponent => index)
        end
      end
    end
  end
end
