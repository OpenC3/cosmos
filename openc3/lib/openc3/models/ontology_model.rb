# encoding: ascii-8bit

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

require 'openc3/models/model'
require 'openc3/packets/parsers/ontology_parser'

module OpenC3
  # An ontology installed by a plugin:
  #
  #   ONTOLOGY GAMEPAD
  #
  # stores the definition in ontologies/GAMEPAD/ontology.txt from the plugin gem.
  class OntologyModel < Model
    PRIMARY_KEY = 'openc3_ontologies'
    # The name prefixes packet names and is a path segment in the plugin
    NAME_REGEX = /\A[A-Z](?:_?[A-Z0-9])*\z/

    attr_accessor :version
    attr_accessor :description
    attr_accessor :commands
    attr_accessor :telemetry

    # NOTE: The following three class methods are used by the ModelController
    # and are reimplemented to enable various Model class methods to work
    def self.get(name:, scope: nil)
      super("#{scope}__#{PRIMARY_KEY}", name: name)
    end

    def self.names(scope: nil)
      super("#{scope}__#{PRIMARY_KEY}")
    end

    def self.all(scope: nil)
      super("#{scope}__#{PRIMARY_KEY}")
    end

    # Called by the PluginModel to validate its top-level keyword: "ONTOLOGY".
    # ** takes needs_dependencies, which ontologies don't use.
    def self.handle_config(parser, keyword, parameters, plugin: nil, scope:, **)
      case keyword
      when 'ONTOLOGY'
        parser.verify_num_parameters(1, 1, "ONTOLOGY <Name>")
        name = parameters[0].upcase
        unless name.match?(NAME_REGEX)
          raise ConfigParser::Error.new(parser, "Invalid ONTOLOGY name: #{parameters[0]}. Must start with a letter and only contain letters, numbers, and single underscores")
        end

        return self.new(name: name, plugin: plugin, scope: scope)
      else
        raise ConfigParser::Error.new(parser, "Unknown keyword and parameters for Ontology: #{keyword} #{parameters.join(" ")}")
      end
    end

    def initialize(name:, version: nil, description: nil, commands: {}, telemetry: {}, updated_at: nil, plugin: nil, scope:)
      super("#{scope}__#{PRIMARY_KEY}", name: name, plugin: plugin, updated_at: updated_at, scope: scope)
      @version = version
      @description = description
      @commands = commands
      @telemetry = telemetry
    end

    def create(update: false, force: false, queued: false)
      unless update or force
        existing = self.class.get(name: @name, scope: @scope)
        raise "ONTOLOGY #{@name} is already installed by plugin #{existing['plugin']}" if existing
      end
      super
    end

    def as_json(*)
      {
        'name' => @name,
        'version' => @version,
        'description' => @description,
        'commands' => @commands,
        'telemetry' => @telemetry,
        'updated_at' => @updated_at,
        'plugin' => @plugin,
      }
    end

    def handle_config(parser, keyword, parameters)
      raise ConfigParser::Error.new(parser, "Unknown keyword and parameters for Ontology: #{keyword} #{parameters.join(" ")}")
    end

    def deploy(gem_path, _variables, validate_only: false)
      definition = OntologyParser.parse_file(File.join(gem_path, 'ontologies', @name, 'ontology.txt'), @name)
      @version = definition['version']
      @description = definition['description']
      @commands = definition['commands']
      @telemetry = definition['telemetry']
      update() unless validate_only
    end
  end
end
