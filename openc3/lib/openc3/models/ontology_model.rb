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
require 'openc3/utilities/bucket'

module OpenC3
  # An ontology installed by a plugin:
  #
  #   ONTOLOGY GAMEPAD
  #
  # stores the definition of each version in ontologies/GAMEPAD from the plugin gem, such as
  # 1.0.txt, and installs the dashboards in ontologies/GAMEPAD/dashboards.
  class OntologyModel < Model
    PRIMARY_KEY = 'openc3_ontologies'
    # The name prefixes packet names and is a path segment in the plugin
    NAME_REGEX = /\A[A-Z](?:_?[A-Z0-9])*\z/
    # Target names can't contain a double underscore, so an ontology's files never
    # mix with those of a target which has the same name
    TARGET_FILE_PREFIX = 'ONTOLOGY__'

    # Definitions by version, from the oldest to the newest (see OntologyParser.parse_file)
    attr_accessor :versions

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

    # The folders of the installed ontologies' files, which are stored next to those of targets
    #
    # @return [Array<String>]
    def self.target_file_folders(scope:)
      names(scope: scope).map { |name| "#{TARGET_FILE_PREFIX}#{name}" }
    end

    # @return [Hash<String=>Hash<String=>Hash>] Definitions of the installed ontologies by
    #   name and version, from the oldest version to the newest
    def self.definitions(scope:)
      all(scope: scope).transform_values { |ontology| ontology['versions'] }
    end

    # @param versions [Hash<String=>Hash>] Definitions by version, from the oldest to the newest
    # @param requested_version [String, nil] Version it has to work with. nil allows any version.
    # @return [Hash, nil] The newest definition which does
    def self.newest(versions, requested_version = nil)
      versions.values.reverse.find do |definition|
        requested_version.nil? or version_compatible?(definition['version'], requested_version)
      end
    end

    # Whether something written for one version of an ontology works with another.
    # Minor versions only add to an ontology, except before 1.0 when any version
    # can change it.
    #
    # @param version [String] Version of the definition, e.g. 1.2
    # @param requested_version [String] Version it has to work with, e.g. 1 or 1.2
    def self.version_compatible?(version, requested_version)
      segments = version.split('.').map(&:to_i)
      requested_segments = requested_version.split('.').map(&:to_i)
      return false unless segments[0] == requested_segments[0]
      return false if segments[0] == 0 and segments[1].to_i != requested_segments[1].to_i

      Gem::Version.new(version) >= Gem::Version.new(requested_version)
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

    def initialize(name:, versions: {}, updated_at: nil, plugin: nil, scope:)
      super("#{scope}__#{PRIMARY_KEY}", name: name, plugin: plugin, updated_at: updated_at, scope: scope)
      @versions = versions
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
        'versions' => @versions,
        'updated_at' => @updated_at,
        'plugin' => @plugin,
      }
    end

    def handle_config(parser, keyword, parameters)
      raise ConfigParser::Error.new(parser, "Unknown keyword and parameters for Ontology: #{keyword} #{parameters.join(" ")}")
    end

    def deploy(gem_path, _variables, validate_only: false)
      @versions = parse_versions(File.join(gem_path, 'ontologies', @name))
      return if validate_only

      update()
      deploy_dashboards(gem_path)
    end

    def undeploy
      bucket = Bucket.getClient()
      keys = bucket.list_objects(bucket: ENV['OPENC3_CONFIG_BUCKET'], prefix: target_files_key).map(&:key)
      # S3 deletes up to 1000 objects at a time
      keys.each_slice(1000) { |batch| bucket.delete_objects(bucket: ENV['OPENC3_CONFIG_BUCKET'], keys: batch) }
    rescue StandardError => e
      Logger.error("Error undeploying ontology model #{@name} in scope #{@scope} due to #{e}")
    end

    private

    def parse_versions(folder)
      definitions = Dir.glob('*.txt', base: folder).map do |filename|
        definition = OntologyParser.parse_file(File.join(folder, filename), @name)
        expected = "#{definition['version']}.txt"
        raise "ontologies/#{@name}/#{filename} defines version #{definition['version']}, so it must be named #{expected}" unless filename == expected

        definition
      end
      raise "ontologies/#{@name} must have a file for each version of the ontology, such as 1.0.txt" if definitions.empty?

      definitions.sort_by! { |definition| Gem::Version.new(definition['version']) }
      definitions.map { |definition| definition['version'] }.each_cons(2) do |version, next_version|
        raise "ONTOLOGY #{@name} #{version} and #{next_version} are the same version" if Gem::Version.new(version) == Gem::Version.new(next_version)
      end
      definitions.to_h { |definition| [definition['version'], definition] }
    end

    def target_files_key
      "#{@scope}/targets/#{TARGET_FILE_PREFIX}#{@name}/"
    end

    def deploy_dashboards(gem_path)
      folder = File.join(gem_path, 'ontologies', @name, 'dashboards')
      Dir.glob('*.txt', base: folder).each do |filename|
        # The Dashboards tool only looks for lowercase names
        key = "#{target_files_key}dashboards/#{filename.downcase}"
        Bucket.getClient().put_object(bucket: ENV['OPENC3_CONFIG_BUCKET'], key: key, body: File.read(File.join(folder, filename), mode: 'rb'))
      end
    end
  end
end
