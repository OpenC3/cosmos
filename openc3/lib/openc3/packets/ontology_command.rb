# encoding: utf-8

# Copyright 2026 OpenC3, Inc.
# All Rights Reserved.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
# See LICENSE.md for more details.
#
# This file may also be used under the terms of a commercial license
# if purchased from OpenC3, Inc.

require 'openc3/config/config_parser'

module OpenC3
  # Translates an ontology command into the target's own command. PacketConfig creates
  # these from the file OntologyGenerator writes. spec/packets/ontology_command_examples.json
  # has examples which the Python version must translate the same way.
  class OntologyCommand
    # A native parameter which gets the value of an ontology parameter
    class Parameter
      # @return [String] Name of the ontology parameter
      attr_reader :name
      # @return [Conversion, nil] Applied to the ontology parameter's value
      attr_accessor :write_conversion

      # @param name [String] Name of the ontology parameter
      def initialize(name)
        @name = name
      end
    end

    # @return [String] Name of the native command
    attr_reader :native_name

    # @param native_name [String] Name of the native command
    def initialize(native_name)
      @native_name = native_name
      @params = {}
    end

    # @param name [String] Name of the ontology parameter
    # @param native_param_name [String] Name of the native parameter which gets its value
    # @return [Parameter]
    def map_param(name, native_param_name)
      @params[native_param_name] = Parameter.new(name)
    end

    # @param native_param_name [String] Name of the native parameter
    # @param value [Object] Value it always gets (see OntologyCommand.constant)
    def set_param(native_param_name, value)
      @params[native_param_name] = value
    end

    # @param item [PacketItem] Native parameter
    # @param text [String] Its value in a configuration file
    # @return [Object] The value, or the text if it isn't one the parameter's type can have
    def self.constant(item, text)
      case item.data_type
      when :STRING, :BLOCK
        text.start_with?('0x', '0X') ? text.hex_to_byte_string : text
      when :BOOL
        ConfigParser.handle_true_false(text)
      else
        ConfigParser.handle_defined_constants(text.convert_to_value, item.data_type, item.bit_size)
      end
    end

    # @param value [Object] Value for a native parameter
    # @param item [PacketItem] The native parameter
    # @return [Object] The value in the parameter's type
    def self.coerce(value, item)
      # A write conversion can take any type, and needs the fraction of a number
      return value if item.write_conversion

      case item.data_type
      when :INT, :UINT
        case value
        when true then 1
        when false then 0
        when Float then value.round # Writing a Float truncates it
        else value
        end
      when :STRING, :BLOCK
        value.to_s
      else
        value
      end
    end

    # @param command [Packet] Ontology command from Commands#build_cmd
    # @param native [Packet] Definition of the native command
    # @return [Hash<String=>Object>] Parameters for the native command
    # @raise [RangeError] If a parameter the target doesn't support has another value than its default
    def translate(command, native)
      given_values = (command.given_values || {}).transform_keys { |name| name.to_s.upcase }
      check_unsupported(command, given_values)

      params = {}
      @params.each do |native_param_name, source|
        value = source
        if Parameter === source
          value = read(source, command, given_values)
          next if value.nil?
        end
        params[native_param_name] = self.class.coerce(value, native.get_item(native_param_name))
      end
      params
    end

    private

    # Reads the value as it was given, because the packet rounds floats to 32 bits
    def read(parameter, command, given_values)
      item = command.get_item(parameter.name)
      value = state_value(item, given_values.fetch(parameter.name) { item.default })
      return value if value.nil? or parameter.write_conversion.nil?

      parameter.write_conversion.call(value, command, command.buffer(false))
    end

    # State names differ between devices (ON and PRESSED), so states are mapped by value
    def state_value(item, value)
      return value unless item.states and String === value

      item.states.fetch(value.upcase, value)
    end

    def check_unsupported(command, given_values)
      supported = @params.values.grep(Parameter).map(&:name)
      command.sorted_items.each do |item|
        next if item.data_type == :DERIVED or supported.include?(item.name) or !given_values.key?(item.name)
        next if state_value(item, given_values[item.name]) == state_value(item, item.default)

        raise RangeError, "Command parameter '#{command.target_name} #{command.packet_name} #{item.name}' isn't supported by this target, " \
                          "so it can only be #{item.default}"
      end
    end
  end
end
