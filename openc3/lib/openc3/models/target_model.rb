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
# See https://github.com/OpenC3/cosmos/pull/1953 and https://github.com/OpenC3/cosmos/pull/1963

# A portion of this file was funded by Blue Origin Enterprises, L.P.
# See https://github.com/OpenC3/cosmos/pull/1957

require 'openc3/top_level'
require 'openc3/models/model'
require 'openc3/models/cvt_model'
require 'openc3/models/microservice_model'
require 'openc3/models/microservice_group'
require 'openc3/models/ontology_model'
require 'openc3/models/shared_resource_model'
require 'openc3/topics/limits_event_topic'
require 'openc3/topics/config_topic'
require 'openc3/system'
require 'openc3/utilities/local_mode'
require 'openc3/utilities/bucket'
require 'openc3/utilities/target_file'
require 'openc3/utilities/zip'
require 'openc3/conversions'
require 'openc3/packets/packet_config'
require 'openc3/packets/ontology_generator'
require 'openc3/packets/parsers/implements_parser'
require 'fileutils'
require 'ostruct'
require 'set'
require 'tmpdir'

module OpenC3
  # Manages the target in Redis. It stores the target itself under the
  # <SCOPE>__openc3_targets key under the target name field. All the command packets
  # in the target are stored under the <SCOPE>__openc3cmd__<TARGET NAME> key and the
  # telemetry under the <SCOPE>__openc3tlm__<TARGET NAME> key. Any new limits sets
  # are merged into the <SCOPE>__limits_sets key as fields. Any new limits groups are
  # created under <SCOPE>__limits_groups with field <TARGET NAME>__<GROUP NAME>. These Redis key/fields are
  # all removed when the undeploy method is called.
  class TargetModel < Model
    PRIMARY_KEY = 'openc3_targets'
    VALID_TYPES = %i(CMD TLM)
    ERB_EXTENSIONS = %w(.txt .rb .py .json .yaml .yml)
    ITEM_MAP_CACHE_TIMEOUT = 10.0
    PACKET_CACHE_TIMEOUT = 10.0
    # QuestDB limits column names to 127 bytes of UTF-8 (cairo.max.file.name.length). Items get
    # __C (converted) and __F (formatted) columns when they have states, conversions, formats or
    # units. All names leave room for the 3 byte suffix so adding one never breaks an item.
    MAX_COLUMN_HEADER_LENGTH = 127
    COLUMN_SUFFIX_LENGTH = 3
    MAX_ITEM_NAME_BYTES = MAX_COLUMN_HEADER_LENGTH - COLUMN_SUFFIX_LENGTH
    @@item_map_cache = {}
    @@packet_cache = {}
    @@packet_cache_mutex = Mutex.new
    @@packet_cache_pruned_at = Time.at(0)
    @@sync_packet_count_data = {}
    @@sync_packet_count_time = nil
    @@sync_packet_count_delay_seconds = 1.0 # Sync packet counts every second
    # Decom microservices sharing a process (a MULTI or MULTIGROUP) share these counts
    @@sync_packet_count_mutex = Mutex.new
    # Targets decom'd in this process, whose counts each sync reads back
    @@sync_packet_count_target_names = Set.new
    # Only one sync at a time so an older read back can't overwrite a newer one
    @@sync_packet_count_in_progress = false
    @@stale_packet_keys_warned = Set.new # Track stale keys already warned about

    attr_accessor :folder_name
    attr_accessor :requires
    attr_accessor :ignored_parameters
    attr_accessor :ignored_items
    attr_accessor :limits_groups
    attr_accessor :stored_limits_mode
    attr_accessor :cmd_tlm_files
    attr_accessor :id
    attr_accessor :cmd_buffer_depth
    attr_accessor :cmd_log_cycle_time
    attr_accessor :cmd_log_cycle_size
    attr_accessor :cmd_log_retain_time
    attr_accessor :tlm_buffer_depth
    attr_accessor :tlm_log_cycle_time
    attr_accessor :tlm_log_cycle_size
    attr_accessor :tlm_log_retain_time
    attr_accessor :cmd_decom_retain_time
    attr_accessor :tlm_decom_retain_time
    attr_accessor :decom_flush_period
    attr_accessor :decom_update_interval
    attr_accessor :cleanup_poll_time
    attr_accessor :needs_dependencies
    attr_accessor :target_microservices
    attr_accessor :children
    attr_accessor :disable_erb
    attr_accessor :shard
    attr_accessor :db_shard
    attr_accessor :microservice_group
    attr_accessor :language
    attr_accessor :shared_resource
    # The ontologies the target implements, from OntologyGenerator
    attr_accessor :ontologies
    # Definitions by name and version of the ontologies in the plugin being installed
    attr_writer :plugin_ontologies

    # NOTE: The following three class methods are used by the ModelController
    # and are reimplemented to enable various Model class methods to work
    def self.get(name:, scope:)
      super("#{scope}__#{PRIMARY_KEY}", name: name)
    end

    def self.names(scope:)
      super("#{scope}__#{PRIMARY_KEY}")
    end

    def self.all(scope:)
      super("#{scope}__#{PRIMARY_KEY}")
    end

    # All targets with indication of modified targets
    def self.all_modified(scope:)
      targets = self.all(scope: scope)
      targets.each { |_target_name, target| target['modified'] = false }

      modified_targets = []
      if ENV['OPENC3_LOCAL_MODE']
        modified_targets += OpenC3::LocalMode.modified_targets(scope: scope)
      elsif !OpenC3::LocalMode.local_only_targets.empty?
        modified_targets += OpenC3::LocalMode.modified_targets(scope: scope).select { |name| OpenC3::LocalMode.local_only_target?(name) }
      end
      # Always list the bucket, even in local mode, since the local directory
      # only holds what COSMOS itself wrote there. Local only targets are
      # never read from the bucket.
      bucket_targets = Bucket.getClient().list_files(bucket: ENV['OPENC3_CONFIG_BUCKET'], path: "#{scope}/targets_modified/", only_directories: true)
      modified_targets += bucket_targets.reject { |name| OpenC3::LocalMode.local_only_target?(name) }
      modified_targets.each do |target_name|
        # A target could have been deleted without removing the modified files
        # Thus we have to check for the existence of the target_name key
        targets[target_name]['modified'] = true if targets[target_name]
      end
      # Sort (which turns hash to array) and return hash
      # This enables a consistent listing of the targets
      targets.sort.to_h
    end

    # Splits a plugin instance name ("openc3-cosmos-demo-7.2.0.gem__0") into
    # [base_name, version] (["openc3-cosmos-demo", "7.2.0"]), or nil when the
    # name doesn't carry a version segment. Drops the "__N" install-instance
    # suffix and the ".gem" extension first.
    def self.plugin_name_version(plugin_instance)
      return nil if plugin_instance.nil? || plugin_instance.empty?
      gem = plugin_instance.split('__')[0].sub(/\.gem\z/, '')
      parts = gem.split('-')
      return nil if parts.length < 2
      [parts[0..-2].join('-'), parts[-1]]
    end

    # "name version" of the plugin that installed this target (e.g.
    # "openc3-cosmos-demo 7.2.0"), derived from the plugin instance name
    # ("openc3-cosmos-demo-7.2.0.gem__0"), or nil if unavailable. Used to
    # annotate the Version History baseline with the file's origin.
    def self.plugin_version_label(target_name, scope:)
      model = get(name: target_name, scope: scope)
      name, version = plugin_name_version(model && model['plugin'])
      return nil unless name
      "#{name} #{version}"
    rescue
      nil
    end

    # Version-stripped plugin base name that owns this target, e.g.
    # "openc3-cosmos-demo" from instance "openc3-cosmos-demo-7.2.0.gem__0".
    # Used as the per-plugin Version History repo key: stable across upgrades
    # (only the version segment changes), so history survives version bumps.
    # Returns nil when the target has no owning plugin (e.g. a hand-created
    # target); callers fall back to a no-plugin bucket.
    def self.plugin_base_name(target_name, scope:)
      model = get(name: target_name, scope: scope)
      name, _version = plugin_name_version(model && model['plugin'])
      name
    rescue
      nil
    end

    # Uninstall-only: remove a plugin's entire Version History repo. Called
    # from the CLI uninstall path with the plugin instance name; upgrade reuses
    # the repo and must never call this. No-op in Core builds (or whenever
    # OPENC3_VERSION_HISTORY_DIR is unset) since VersionStore is absent or
    # disabled. Best-effort: a failure here must not abort the uninstall.
    def self.destroy_script_versions(plugin_instance_name, scope:)
      name, _version = plugin_name_version(plugin_instance_name)
      return unless name
      begin
        require 'openc3-enterprise/utilities/version_store'
      rescue LoadError
        return
      end
      ::VersionStore.destroy_repo(scope: scope, plugin: name)
    rescue => e
      Logger.warn("destroy_script_versions failed for #{scope}/#{plugin_instance_name}: #{e.message}")
    end

    # Given target's modified file list
    # Returns the modified files as names relative to the scope,
    # i.e. "INST/procedures/new.rb"
    def self.modified_files(target_name, scope:)
      modified = []

      if ENV['OPENC3_LOCAL_MODE'] or OpenC3::LocalMode.local_only_target?(target_name)
        # LocalMode reports target relative paths, i.e. "procedures/new.rb",
        # so add the target name to match the bucket listing below
        modified += OpenC3::LocalMode.modified_files(target_name, scope: scope).map do |file_path|
          "#{target_name}/#{file_path}"
        end
      end
      # Local only targets are never read from the bucket
      return modified.uniq.sort if OpenC3::LocalMode.local_only_target?(target_name)
      # Always list the bucket, even in local mode. The local directory only
      # holds what COSMOS itself wrote there, so a file placed directly in the
      # bucket is modified but has no local copy.
      resp = Bucket.getClient().list_objects(
        bucket: ENV['OPENC3_CONFIG_BUCKET'],
        # The trailing slash is important!
        prefix: "#{scope}/targets_modified/#{target_name}/",
      )
      resp.each do |item|
        # Results look like DEFAULT/targets_modified/INST/procedures/new.rb
        # so split on '/' and ignore the first two values
        modified << item.key.split('/')[2..-1].join('/')
      end
      # Sort to enable a consistent listing of the modified files
      modified.uniq.sort
    end

    # files: optional list of specific modified files to delete, each a name
    # relative to scope ("TARGET/sub/path", matching modified_files output).
    # When given, only those files are removed (used by plugin upgrade to drop
    # some modified files while keeping others); when nil, every modified file
    # for the target is removed (the original behavior).
    def self.delete_modified(target_name, scope:, files: nil)
      # Validate target_name to not allow directory traversal
      unless OpenC3::LocalMode.safe_key?(target_name) and !target_name.include?('/')
        raise ArgumentError, "Invalid target_name: #{target_name.inspect}"
      end
      if files && !files.empty?
        # Only delete names that are actually modified files of this target.
        # Anything else (another target, another scope via '..') is ignored.
        allowed = modified_files(target_name, scope: scope)
        files.each do |name|
          next unless String === name
          name = OpenC3::TargetFile.strip_modified(name)
          next unless allowed.include?(name)
          # TargetFile.destroy handles both local mode and the bucket.
          OpenC3::TargetFile.destroy(scope, name)
        end
        return
      end
      if ENV['OPENC3_LOCAL_MODE'] or OpenC3::LocalMode.local_only_target?(target_name)
        OpenC3::LocalMode.delete_modified(target_name, scope: scope)
      end
      # Local only targets are never written to the bucket
      return if OpenC3::LocalMode.local_only_target?(target_name)
      bucket = Bucket.getClient()
      # Delete the remote files as well
      resp = bucket.list_objects(
        bucket: ENV['OPENC3_CONFIG_BUCKET'],
        # The trailing slash is important!
        prefix: "#{scope}/targets_modified/#{target_name}/",
      )
      resp.each do |item|
        bucket.delete_object(bucket: ENV['OPENC3_CONFIG_BUCKET'], key: item.key)
      end
    end

    def self.download(target_name, scope:)
      # Validate target_name to not allow directory traversal
      if target_name.include?('..') || target_name.include?('/') || target_name.include?('\\')
        raise ArgumentError, "Invalid target_name: #{target_name.inspect}"
      end
      temp_dir = Dir.mktmpdir
      begin
        zip_filename = OpenC3.sanitize_path(File.join(temp_dir, "#{target_name}.zip"))
        Zip.continue_on_exists_proc = true
        zip = Zip::File.open(zip_filename, create: true)

        if ENV['OPENC3_LOCAL_MODE'] or OpenC3::LocalMode.local_only_target?(target_name)
          OpenC3::LocalMode.zip_target(target_name, zip, scope: scope)
        else
          bucket = Bucket.getClient()
          # The trailing slash is important!
          prefix = "#{scope}/targets_modified/#{target_name}/"
          resp = bucket.list_objects(
            bucket: ENV['OPENC3_CONFIG_BUCKET'],
            prefix: prefix,
          )
          resp.each do |item|
            # item.key looks like DEFAULT/targets_modified/INST/screens/blah.txt
            base_path = item.key.sub(prefix, '') # remove prefix
            local_path = File.join(temp_dir, base_path)
            # Ensure dir structure exists, get_object fails if not
            FileUtils.mkdir_p(File.dirname(local_path))
            bucket.get_object(bucket: ENV['OPENC3_CONFIG_BUCKET'], key: item.key, path: local_path)
            zip.add(base_path, local_path)
          end
        end
        zip.close

        result = OpenStruct.new
        result.filename = File.basename(zip_filename)
        result.contents = File.read(zip_filename, mode: 'rb')
      ensure
        FileUtils.remove_entry_secure(temp_dir, true)
      end

      return result
    end

    # Get a Store instance routed to the correct db_shard for a target
    def self.store_for_target(target_name, scope:)
      Store.instance(db_shard: Store.db_shard_for_target(target_name, scope: scope))
    end

    # @return [Hash] Packet hash or raises an exception
    def self.packet(target_name, packet_name, type: :TLM, scope:)
      raise "Unknown type #{type} for #{target_name} #{packet_name}" unless VALID_TYPES.include?(type)

      # Check cache first
      cache_key = "#{scope}__#{type}__#{target_name}__#{packet_name}"
      @@packet_cache_mutex.synchronize do
        cached = @@packet_cache[cache_key]
        if cached && (Time.now - cached[:time]) < PACKET_CACHE_TIMEOUT
          return cached[:packet]
        end
      end

      # Assume it exists and just try to get it to avoid an extra call to Store.exist?
      json = store_for_target(target_name, scope: scope).hget("#{scope}__openc3#{type.to_s.downcase}__#{target_name}", packet_name)
      raise "Packet definition '#{target_name} #{packet_name}' does not exist" if json.nil?

      packet = JSON.parse(json, allow_nan: true, create_additions: true)

      # Store in cache
      @@packet_cache_mutex.synchronize do
        now = Time.now
        # A lookup only replaces its own entry, so without this every packet ever
        # requested stays in memory (hundreds of MB per process on a large target)
        if (now - @@packet_cache_pruned_at) >= PACKET_CACHE_TIMEOUT
          @@packet_cache.delete_if { |_key, cached| (now - cached[:time]) >= PACKET_CACHE_TIMEOUT }
          @@packet_cache_pruned_at = now
        end
        @@packet_cache[cache_key] = { packet: packet, time: now }
      end

      packet
    end

    def self.clear_packet_cache
      @@packet_cache_mutex.synchronize do
        @@packet_cache.clear
      end
    end

    # @return [Array<Hash>] All packet hashes under the target_name
    def self.packets(target_name, type: :TLM, scope:)
      raise "Unknown type #{type} for #{target_name}" unless VALID_TYPES.include?(type)
      raise "Target '#{target_name}' does not exist for scope: #{scope} (TargetModel)" unless get(name: target_name, scope: scope)

      result = []
      packets = store_for_target(target_name, scope: scope).hgetall("#{scope}__openc3#{type.to_s.downcase}__#{target_name}")
      packets.sort.each do |_packet_name, packet_json|
        result << JSON.parse(packet_json, allow_nan: true, create_additions: true)
      end
      result
    end

    # Returns just the packet names without fetching and parsing every packet
    # definition, which is expensive for targets with thousands of packets.
    # @return [Array<String>] Sorted packet names under the target_name
    def self.packet_names(target_name, type: :TLM, scope:)
      raise "Unknown type #{type} for #{target_name}" unless VALID_TYPES.include?(type)
      raise "Target '#{target_name}' does not exist for scope: #{scope} (TargetModel)" unless get(name: target_name, scope: scope)

      store_for_target(target_name, scope: scope).hkeys("#{scope}__openc3#{type.to_s.downcase}__#{target_name}").sort
    end

    # Yields each packet hash under the target_name in name order. Unlike packets,
    # only one parsed packet is held at a time: parsing a large target's whole
    # definition at once takes hundreds of MB, which Ruby doesn't return to the OS.
    # @yieldparam packet [Hash] Packet hash
    def self.each_packet(target_name, type: :TLM, scope:, batch_size: 100)
      names = packet_names(target_name, type: type, scope: scope)
      store = store_for_target(target_name, scope: scope)
      key = "#{scope}__openc3#{type.to_s.downcase}__#{target_name}"
      names.each_slice(batch_size) do |batch|
        store.hmget(key, *batch).each do |packet_json|
          # Skip a packet removed since packet_names
          yield JSON.parse(packet_json, allow_nan: true, create_additions: true) if packet_json
        end
      end
    end

    # Returns the names of the hidden packets without parsing every packet definition.
    # The list is stored when the target is installed. Targets installed before the
    # list existed have it built once from the packet definitions and stored.
    # @return [Array<String>] Sorted hidden packet names under the target_name
    def self.hidden_packet_names(target_name, type: :TLM, scope:)
      raise "Unknown type #{type} for #{target_name}" unless VALID_TYPES.include?(type)

      store = store_for_target(target_name, scope: scope)
      # Stored as a JSON string rather than a set so an empty list is distinct from a missing one
      # e.g. DEFAULT__openc3tlm__INST__hidden
      key = "#{scope}__openc3#{type.to_s.downcase}__#{target_name}__hidden"
      names_json = store.get(key)
      return JSON.parse(names_json) if names_json

      names = packets(target_name, type: type, scope: scope).select { |packet| packet['hidden'] }.map { |packet| packet['packet_name'] }
      store.set(key, JSON.generate(names))
      names
    end

    # @return [Array<Hash>] All packet hashes under the target_name
    def self.all_packet_name_descriptions(target_name, type: :TLM, scope:)
      self.packets(target_name, type: type, scope: scope).map! { |hash| hash.slice("packet_name", "description") }
    end

    def self.set_packet(target_name, packet_name, packet, type: :TLM, scope:)
      raise "Unknown type #{type} for #{target_name} #{packet_name}" unless VALID_TYPES.include?(type)

      # Invalidate cache entry
      cache_key = "#{scope}__#{type}__#{target_name}__#{packet_name}"
      @@packet_cache_mutex.synchronize do
        @@packet_cache.delete(cache_key)
      end

      begin
        store_for_target(target_name, scope: scope).hset("#{scope}__openc3#{type.to_s.downcase}__#{target_name}", packet_name, JSON.generate(packet.as_json, allow_nan: true))
      rescue JSON::GeneratorError => e
        Logger.error("Invalid text present in #{target_name} #{packet_name} #{type.to_s.downcase} packet")
        raise e
      end
    end

    # @return [Hash] Item hash or raises an exception
    def self.packet_item(target_name, packet_name, item_name, type: :TLM, scope:)
      packet = packet(target_name, packet_name, type: type, scope: scope)
      item = packet['items'].find { |item| item['name'] == item_name.to_s }
      raise "Item '#{packet['target_name']} #{packet['packet_name']} #{item_name}' does not exist (TargetModel)" unless item
      item
    end

    # @return [Array<Hash>] Item hash array or raises an exception
    def self.packet_items(target_name, packet_name, items, type: :TLM, scope:)
      packet = packet(target_name, packet_name, type: type, scope: scope)
      found = packet['items'].find_all { |item| items.map(&:to_s).include?(item['name']) }
      if found.length != items.length # we didn't find them all
        found_items = found.collect { |item| item['name'] }
        not_found = []
        (items - found_items).each do |item|
          not_found << "'#{target_name} #{packet_name} #{item}'"
        end
        # 'does not exist' not grammatically correct but we use it in every other exception
        raise "Item(s) #{not_found.join(', ')} does not exist"
      end
      found
    end

    # @return [Array<String>] All the item names for every packet in a target which
    #   LATEST can resolve. Generated packets are left out like in
    #   build_item_to_packet_map.
    def self.all_item_names(target_name, type: :TLM, scope:)
      items = store_for_target(target_name, scope: scope).zrange("#{scope}__openc3tlm__#{target_name}__allitems", 0, -1)
      items = rebuild_target_allitems_list(target_name, type: type, scope: scope) if items.empty?
      items
    end

    def self.rebuild_target_allitems_list(target_name, type: :TLM, scope:)
      packets = packets(target_name, type: type, scope: scope)
      packets.each do |packet|
        next if type.to_s.upcase == 'TLM' and generated_packet?(packet)

        packet['items'].each do |item|
          TargetModel.add_to_target_allitems_list(target_name, item['name'], scope: scope)
        end
      end
      store_for_target(target_name, scope: scope).zrange("#{scope}__openc3tlm__#{target_name}__allitems", 0, -1) # return the new sorted set to let redis do the sorting
    end

    def self.add_to_target_allitems_list(target_name, item_name, scope:)
      score = 0 # https://redis.io/docs/latest/develop/data-types/sorted-sets/#lexicographical-scores
      store_for_target(target_name, scope: scope).zadd("#{scope}__openc3tlm__#{target_name}__allitems", score, item_name)
    end

    # @param ontology_name [String, nil] Only return this ontology
    # @param version [String, nil] Only return the ones which meet this version
    # @return [Array<Hash>] Each ontology a target implements
    def self.ontology_instances(ontology_name: nil, version: nil, scope:)
      all(scope: scope).sort.flat_map do |target_name, target|
        instances = (target['ontologies'] || []).select { |instance| implements?(instance, ontology_name, version) }
        instances.map { |instance| { 'target_name' => target_name }.merge(instance) }
      end
    end

    # @param instance [Hash] One of a target's ontologies
    # @param ontology_name [String, nil] Name it must have
    # @param version [String, nil] Version it must meet
    # @return [Boolean]
    def self.implements?(instance, ontology_name, version)
      return false if ontology_name and instance['ontology'] != ontology_name

      version.nil? or instance['versions'].any? { |met| OntologyModel.version_compatible?(met, version) }
    end

    # @return [Hash{String => Array<Array<String, String, String>>}] Limits groups keyed
    #   by TARGET__GROUP (see LimitsEventTopic.limits_group_key)
    def self.limits_groups(scope:)
      groups = Store.hgetall("#{scope}__limits_groups")
      if groups
        groups.map { |group, items| [group, JSON.parse(items, allow_nan: true, create_additions: true)] }.to_h
      else
        {}
      end
    end

    def self.get_item_to_packet_map(target_name, scope:)
      # Normalize before building the key so lowercase lookups share the entry
      # that update_store_item_map and undeploy refresh and invalidate
      target_name = target_name.upcase
      # The cache is keyed by item_map_key since the same target can exist in multiple scopes
      item_map_key = "#{scope}__#{target_name}__item_to_packet_map"
      cache_time, item_map = @@item_map_cache[item_map_key]
      return item_map if item_map and (Time.now - cache_time) < ITEM_MAP_CACHE_TIMEOUT
      store = store_for_target(target_name, scope: scope)
      json_data = store.get(item_map_key)
      if json_data
        item_map = JSON.parse(json_data, allow_nan: true, create_additions: true)
      else
        item_map = build_item_to_packet_map(target_name, scope: scope)
        store.set(item_map_key, JSON.generate(item_map, allow_nan: true))
      end
      @@item_map_cache[item_map_key] = [Time.now, item_map]
      return item_map
    end

    # LATEST never resolves to a packet COSMOS generates: LIMITS_GROUP and packets
    # mapped to an ontology. Their items can share a name with an item in a native
    # packet but mean something else, or use a different range.
    # @param packet [Hash] Telemetry packet hash
    def self.generated_packet?(packet)
      packet['packet_name'] == PacketConfig::LIMITS_GROUP_PACKET || (packet['virtual'] == true && packet.key?('ontology'))
    end

    def self.build_item_to_packet_map(target_name, scope:)
      item_map = {}
      packets = packets(target_name, scope: scope)
      packets.each do |packet|
        next if generated_packet?(packet)

        items = packet['items']
        items.each do |item|
          item_name = item['name']
          item_map[item_name] ||= []
          item_map[item_name] << packet['packet_name']
        end
      end
      return item_map
    end

    # Called by the PluginModel to allow this class to validate it's top-level keyword: "TARGET"
    def self.handle_config(parser, keyword, parameters, plugin: nil, needs_dependencies: false, scope:)
      case keyword
      when 'TARGET'
        usage = "#{keyword} <TARGET FOLDER NAME> <TARGET NAME>"
        parser.verify_num_parameters(2, 2, usage)
        parser.verify_parameter_naming(2) # Target name is the 2nd parameter
        if parameters[1].to_s.start_with?('$')
          raise ConfigParser::Error.new(parser, "Invalid TARGET name: #{parameters[1]}. Names starting with '$' are reserved for roles.", usage)
        end

        return self.new(name: parameters[1].to_s.upcase, folder_name: parameters[0].to_s.upcase, plugin: plugin,  needs_dependencies: needs_dependencies, scope: scope)
      else
        raise ConfigParser::Error.new(parser, "Unknown keyword and parameters for Target: #{keyword} #{parameters.join(" ")}")
      end
    end

    # Make sure to update target_model.py if you add additional parameters
    def initialize(
      name:,
      folder_name: nil,
      requires: [],
      ignored_parameters: [],
      ignored_items: [],
      limits_groups: [],
      stored_limits_mode: 'PROCESS',
      cmd_tlm_files: [],
      id: nil,
      updated_at: nil,
      plugin: nil,
      cmd_buffer_depth: 5,
      cmd_log_cycle_time: 600,
      cmd_log_cycle_size: 50_000_000,
      cmd_log_retain_time: nil,
      tlm_buffer_depth: 60,
      tlm_log_cycle_time: 600,
      tlm_log_cycle_size: 50_000_000,
      tlm_log_retain_time: nil,
      cmd_decom_retain_time: nil,
      tlm_decom_retain_time: nil,
      decom_flush_period: 5.0,
      decom_update_interval: nil,
      cleanup_poll_time: 3600,
      needs_dependencies: false,
      target_microservices: {},
      disable_erb: nil,
      shard: 0,
      db_shard: 0,
      microservice_group: nil,
      language: nil,
      shared_resource: nil,
      ontologies: [],
      scope:
    )
      super("#{scope}__#{PRIMARY_KEY}", name: name, plugin: plugin, updated_at: updated_at, scope: scope)
      @folder_name = folder_name
      @requires = requires
      @ignored_parameters = ignored_parameters
      @ignored_items = ignored_items
      @limits_groups = limits_groups
      @stored_limits_mode = stored_limits_mode.to_s.upcase
      @stored_limits_mode = 'PROCESS' unless %w(PROCESS LOG DISABLE).include?(@stored_limits_mode)
      @cmd_tlm_files = cmd_tlm_files
      @id = id
      @cmd_buffer_depth = cmd_buffer_depth
      @cmd_log_cycle_time = cmd_log_cycle_time
      @cmd_log_cycle_size = cmd_log_cycle_size
      @cmd_log_retain_time = cmd_log_retain_time
      @tlm_buffer_depth = tlm_buffer_depth
      @tlm_log_cycle_time = tlm_log_cycle_time
      @tlm_log_cycle_size = tlm_log_cycle_size
      @tlm_log_retain_time = tlm_log_retain_time
      @cmd_decom_retain_time = cmd_decom_retain_time
      @tlm_decom_retain_time = tlm_decom_retain_time
      @decom_flush_period = decom_flush_period
      @decom_update_interval = decom_update_interval
      @cleanup_poll_time = cleanup_poll_time
      @needs_dependencies = needs_dependencies
      @target_microservices = target_microservices
      @disable_erb = disable_erb
      @shard = shard.to_i # to_i to handle nil
      @db_shard = db_shard.to_i # to_i to handle nil
      @microservice_group = microservice_group
      @language = language
      @shared_resource = shared_resource
      @ontologies = ontologies
      @plugin_ontologies = {}
      @implements_parser = ImplementsParser.new
      @bucket = Bucket.getClient()
      @children = []
    end

    def as_json(*_a)
      {
        'name' => @name,
        'folder_name' => @folder_name,
        'requires' => @requires,
        'ignored_parameters' => @ignored_parameters,
        'ignored_items' => @ignored_items,
        'limits_groups' => @limits_groups,
        'stored_limits_mode' => @stored_limits_mode,
        'cmd_tlm_files' => @cmd_tlm_files,
        'id' => @id,
        'updated_at' => @updated_at,
        'plugin' => @plugin,
        'cmd_buffer_depth' => @cmd_buffer_depth,
        'cmd_log_cycle_time' => @cmd_log_cycle_time,
        'cmd_log_cycle_size' => @cmd_log_cycle_size,
        'cmd_log_retain_time' => @cmd_log_retain_time,
        'tlm_buffer_depth' => @tlm_buffer_depth,
        'tlm_log_cycle_time' => @tlm_log_cycle_time,
        'tlm_log_cycle_size' => @tlm_log_cycle_size,
        'tlm_log_retain_time' => @tlm_log_retain_time,
        'cmd_decom_retain_time' => @cmd_decom_retain_time,
        'tlm_decom_retain_time' => @tlm_decom_retain_time,
        'decom_flush_period' => @decom_flush_period,
        'decom_update_interval' => @decom_update_interval,
        'cleanup_poll_time' => @cleanup_poll_time,
        'needs_dependencies' => @needs_dependencies,
        'target_microservices' => @target_microservices.as_json(),
        'disable_erb' => @disable_erb,
        'shard' => @shard,
        'db_shard' => @db_shard,
        'microservice_group' => @microservice_group,
        'language' => @language,
        'shared_resource' => @shared_resource,
        'ontologies' => @ontologies,
      }
    end

    # Join the shared resource (if any) when first created. Targets are members
    # without a process: their microservices keep running in every scope but
    # commands are only accepted in the scope where the resource is active.
    def create(update: false, force: false, queued: false)
      added = false
      if @shared_resource and not update
        existed = SharedResourceModel.member?(@shared_resource, scope: @scope, type: 'TARGET', member_name: @name)
        SharedResourceModel.add_member(@shared_resource, scope: @scope, type: 'TARGET', member_name: @name)
        added = !existed
      end
      super(update: update, force: force, queued: queued)
    rescue
      # Don't leave a member behind for a target that wasn't created
      SharedResourceModel.remove_member(@shared_resource, scope: @scope, type: 'TARGET', member_name: @name) if added
      raise
    end

    # Handles Target specific configuration keywords
    def handle_config(parser, keyword, parameters)
      case keyword
      when 'CMD_BUFFER_DEPTH'
        parser.verify_num_parameters(1, 1, "#{keyword} <Number of commands to buffer to ensure logged in order>")
        @cmd_buffer_depth = parameters[0].to_i
      when 'CMD_LOG_CYCLE_TIME'
        parser.verify_num_parameters(1, 1, "#{keyword} <Maximum time between files in seconds>")
        @cmd_log_cycle_time = parameters[0].to_i
      when 'CMD_LOG_CYCLE_SIZE'
        parser.verify_num_parameters(1, 1, "#{keyword} <Maximum file size in bytes>")
        @cmd_log_cycle_size = parameters[0].to_i
      when 'CMD_LOG_RETAIN_TIME'
        parser.verify_num_parameters(1, 1, "#{keyword} <Retention time for raw cmd log files in seconds - nil = Forever>")
        @cmd_log_retain_time = ConfigParser.handle_nil(parameters[0])
        @cmd_log_retain_time = @cmd_log_retain_time.to_i if @cmd_log_retain_time
      when 'CMD_DECOM_LOG_CYCLE_TIME', 'CMD_DECOM_LOG_CYCLE_SIZE', 'CMD_DECOM_LOG_RETAIN_TIME'
        # DEPRECATED keywords - do nothing
      when 'TLM_BUFFER_DEPTH'
        parser.verify_num_parameters(1, 1, "#{keyword} <Number of telemetry packets to buffer to ensure logged in order>")
        @tlm_buffer_depth = parameters[0].to_i
      when 'TLM_LOG_CYCLE_TIME'
        parser.verify_num_parameters(1, 1, "#{keyword} <Maximum time between files in seconds>")
        @tlm_log_cycle_time = parameters[0].to_i
      when 'TLM_LOG_CYCLE_SIZE'
        parser.verify_num_parameters(1, 1, "#{keyword} <Maximum file size in bytes>")
        @tlm_log_cycle_size = parameters[0].to_i
      when 'TLM_LOG_RETAIN_TIME'
        parser.verify_num_parameters(1, 1, "#{keyword} <Retention time for raw tlm log files in seconds - nil = Forever>")
        @tlm_log_retain_time = ConfigParser.handle_nil(parameters[0])
        @tlm_log_retain_time = @tlm_log_retain_time.to_i if @tlm_log_retain_time
      when 'TLM_DECOM_LOG_CYCLE_TIME', 'TLM_DECOM_LOG_CYCLE_SIZE', 'TLM_DECOM_LOG_RETAIN_TIME'
        # DEPRECATED keywords - do nothing
      when 'CMD_DECOM_RETAIN_TIME'
        parser.verify_num_parameters(1, 1, "#{keyword} <Retention time with unit (e.g., 30d, 1y) - nil = Forever>")
        @cmd_decom_retain_time = ConfigParser.handle_nil(parameters[0])
        if @cmd_decom_retain_time and !@cmd_decom_retain_time.match?(/^\d+[hdwMy]$/)
          raise ConfigParser::Error.new(parser, "CMD_DECOM_RETAIN_TIME must be a number followed by h, d, w, M, or y (e.g., 24h, 7d, 1y)")
        end
      when 'TLM_DECOM_RETAIN_TIME'
        parser.verify_num_parameters(1, 1, "#{keyword} <Retention time with unit (e.g., 30d, 1y) - nil = Forever>")
        @tlm_decom_retain_time = ConfigParser.handle_nil(parameters[0])
        if @tlm_decom_retain_time and !@tlm_decom_retain_time.match?(/^\d+[hdwMy]$/)
          raise ConfigParser::Error.new(parser, "TLM_DECOM_RETAIN_TIME must be a number followed by h, d, w, M, or y (e.g., 24h, 7d, 1y)")
        end
      when 'DECOM_FLUSH_PERIOD'
        parser.verify_num_parameters(1, 1, "#{keyword} <Flush period in seconds>")
        @decom_flush_period = Float(parameters[0])
      when 'DECOM_UPDATE_INTERVAL'
        parser.verify_num_parameters(1, 1, "#{keyword} <Update interval in seconds - 0 = No queuing>")
        begin
          @decom_update_interval = Float(parameters[0])
        rescue ArgumentError, TypeError
          raise ConfigParser::Error.new(parser, "#{keyword} must be a number of seconds")
        end
        raise ConfigParser::Error.new(parser, "#{keyword} must be a finite number of seconds") unless @decom_update_interval.finite?
      when 'REDUCED_MINUTE_LOG_RETAIN_TIME', 'REDUCED_HOUR_LOG_RETAIN_TIME', 'REDUCED_DAY_LOG_RETAIN_TIME', 'REDUCED_LOG_RETAIN_TIME'
        # DEPRECATED
      when 'REDUCER_DISABLE', 'REDUCER_DISABLED', 'REDUCER_MAX_CPU_UTILIZATION', 'REDUCED_MAX_CPU_UTILIZATION'
        # DEPRECATED
      when 'LOG_RETAIN_TIME'
        parser.verify_num_parameters(1, 1, "#{keyword} <Retention time for all raw log files in seconds - nil = Forever>")
        log_retain_time = ConfigParser.handle_nil(parameters[0])
        if log_retain_time
          @cmd_log_retain_time = log_retain_time.to_i
          @tlm_log_retain_time = log_retain_time.to_i
        end
      when 'CLEANUP_POLL_TIME'
        parser.verify_num_parameters(1, 1, "#{keyword} <Cleanup polling period in seconds>")
        @cleanup_poll_time = parameters[0].to_i
      when 'TARGET_MICROSERVICE'
        parser.verify_num_parameters(1, 1, "#{keyword} <Type: DECOM COMMANDLOG PACKETLOG CLEANUP>")
        type = parameters[0].to_s.upcase
        unless %w(DECOM COMMANDLOG PACKETLOG CLEANUP).include?(type)
          raise "Unknown TARGET_MICROSERVICE #{type}"
        end
        @target_microservices[type] ||= []
        @target_microservices[type] << []
        @current_target_microservice = type
      when 'PACKET'
        if @current_target_microservice
          parser.verify_num_parameters(1, 1, "#{keyword} <Packet Name>")
          if @current_target_microservice == 'CLEANUP'
            raise ConfigParser::Error.new(parser, "PACKET cannot be used with target microservice #{@current_target_microservice}")
          end
          @target_microservices[@current_target_microservice][-1] << parameters[0].to_s.upcase
        else
          raise ConfigParser::Error.new(parser, "PACKET cannot be used without a TARGET_MICROSERVICE")
        end
      when 'DISABLE_ERB'
        # 0 to unlimited parameters
        @disable_erb ||= []
        if parameters
          @disable_erb.concat(parameters)
        end
      when 'SHARD'
        parser.verify_num_parameters(1, 1, "#{keyword} <Shard Number Starting from 0>")
        @shard = Integer(parameters[0])

      when 'DB_SHARD'
        parser.verify_num_parameters(1, 1, "#{keyword} <Shard Number Starting from 0>")
        @db_shard = Integer(parameters[0])

      when 'MICROSERVICE_GROUP'
        usage = "#{keyword} <Group Name>"
        parser.verify_num_parameters(1, 1, usage)
        parser.verify_parameter_naming(1, usage)
        @microservice_group = parameters[0].to_s.upcase

      when 'STORED_LIMITS_MODE'
        parser.verify_num_parameters(1, 1, "#{keyword} <PROCESS, LOG, or DISABLE>")
        mode = parameters[0].to_s.upcase
        unless %w(PROCESS LOG DISABLE).include?(mode)
          raise ConfigParser::Error.new(parser, "STORED_LIMITS_MODE must be one of PROCESS, LOG, or DISABLE")
        end
        @stored_limits_mode = mode

      when 'SHARED_RESOURCE'
        parser.verify_num_parameters(1, 1, "#{keyword} <Shared Resource Name>")
        begin
          @shared_resource = SharedResourceModel.validate_name(parameters[0])
        rescue => e
          raise parser.error(e.message)
        end

      when 'IMPLEMENTS', 'MAP_TLM', 'MAP_ITEM', 'READ_CONVERSION', 'POLY_READ_CONVERSION', 'SEG_POLY_READ_CONVERSION', 'MAP_CMD', 'MAP_PARAM', 'SET_PARAM', 'RANGE', 'WRITE_CONVERSION', 'POLY_WRITE_CONVERSION', 'SEG_POLY_WRITE_CONVERSION'
        @implements_parser.parse(parser, keyword, parameters)

      else
        raise ConfigParser::Error.new(parser, "Unknown keyword and parameters for Target: #{keyword} #{parameters.join(" ")}")
      end
      return nil
    end

    # upgrade_context (plugin upgrades only) drives two modes, both keyed by
    # the deployed file name "TARGET/sub/path" (matches modified_files output):
    #   { diff_collector: [] } — dry run (with validate_only): append the names
    #     of modified files whose live content differs from the rendered plugin
    #     content. Read-only; used to warn before an upgrade.
    #   { username:, plugin: "name version", version_files: [<name>...] } — for
    #     each listed file with a modified copy: record the modified copy in
    #     Version History, drop the shadow so the plugin content becomes current,
    #     then commit the incoming content as a plugin-upgrade version.
    # nil (the default and Core builds without VersionStore) = no-op.
    def deploy(gem_path, variables, validate_only: false, upgrade_context: nil)
      variables["target_name"] = @name
      start_path = "/targets/#{@folder_name}/"
      temp_dir = Dir.mktmpdir
      found = false
      diff_collector = upgrade_context && upgrade_context[:diff_collector]
      versioning = !validate_only && upgrade_context && upgrade_context[:version_files] && version_store_available?
      begin
        target_path = gem_path + start_path + "**/*"
        Dir.glob(target_path) do |filename|
          next if filename == '.' or filename == '..' or File.directory?(filename)

          path = filename.split(gem_path)[-1]
          target_folder_path = path.split(start_path)[-1]
          key = "#{@scope}/targets/#{@name}/#{target_folder_path}"

          # Load target files
          @filename = filename # For render
          data = File.read(filename, mode: "rb")
          erb_disabled = check_disable_erb(filename)
          begin
            unless erb_disabled
              OpenC3.set_working_dir(File.dirname(filename)) do
                if ERB_EXTENSIONS.include?(File.extname(filename).downcase) and File.basename(filename)[0] != '_'
                  data = ERB.new(data.force_encoding("UTF-8").comment_erb(), trim_mode: "-").result(binding.set_variables(variables))
                end
              end
            end
          rescue => e
            # ERB error parsing a screen or dashboard is just a logger error because life can go on
            # With cmd/tlm or scripts this is a serious error and we raise
            if (filename.include?('/screens/') or filename.include?('/dashboards/'))
              Logger.error("ERB error parsing #{key} due to #{e.message}")
            else
              raise "ERB error parsing #{key} due to #{e.message}"
            end
          end
          local_path = File.join(temp_dir, @name, target_folder_path)
          FileUtils.mkdir_p(File.dirname(local_path))
          File.open(local_path, 'wb') { |file| file.write(data) }
          found = true
          @bucket.put_object(bucket: ENV['OPENC3_CONFIG_BUCKET'], key: key, body: data) unless validate_only

          # Plugin upgrade: either collect this file into the diff (dry run) or
          # take it from the plugin while preserving the modified copy in
          # Version History. Both skip files with no modified copy.
          name = "#{@name}/#{target_folder_path}"
          if diff_collector
            collect_modified_diff(name, data, diff_collector)
          elsif versioning && upgrade_context[:version_files].include?(name)
            apply_upgrade_version(name, data, upgrade_context)
          end
        end
        raise "No target files found at #{target_path}" unless found

        target_folder = File.join(temp_dir, @name)
        # Build a System for just this target
        system = System.new([@name], temp_dir)
        # An XTCE export describes what the target sends. Installing it adds the ontology packets.
        deploy_ontologies(system, target_folder, validate_only: validate_only) unless variables["xtce_output"]
        check_column_header_lengths(system)
        check_limits_groups(system)
        @language = system.targets[@name].language
        MicroserviceGroup.validate_member(self) if @microservice_group
        check_command_default_sizes(system)
        if variables["xtce_output"]
          puts "Converting target #{@name} to .xtce files in #{variables["xtce_output"]}/#{@name}"
          if variables['time_association_name'].to_s.empty?
            puts "    No packet time item given, so no TimeAssociation will be written."
          else
            puts "    Using mnemonic '#{variables['time_association_name']}' as the packet time item."
          end
          system.packet_config.to_xtce(variables["xtce_output"], variables['time_association_name'])
        end
        unless validate_only
          build_target_archive(temp_dir, target_folder)
          system = update_store(system)
          if @microservice_group
            # Check again and save (with language) under the group lock so a
            # target of another plugin installed at the same time is checked
            # against this one, or this one against it
            MicroserviceGroup.with_lock(@microservice_group, scope: @scope) do
              MicroserviceGroup.validate_member(self)
              update(force: true)
            end
          end
          deploy_microservices(gem_path, variables, system)
          MicroserviceGroup.update(@microservice_group, scope: @scope) if @microservice_group
          ConfigTopic.write({ kind: 'created', type: 'target', name: @name, plugin: @plugin }, scope: @scope)
        end
      ensure
        FileUtils.remove_entry_secure(temp_dir, true)
      end
    end

    # Add the packets of the ontologies this target implements to its cmd_tlm folder and system
    def deploy_ontologies(system, target_folder, validate_only:)
      target = system.targets[@name]
      filename = File.join(target_folder, 'cmd_tlm', Target::ONTOLOGY_FILENAME)
      raise "cmd_tlm/#{Target::ONTOLOGY_FILENAME} is reserved for the packets generated by IMPLEMENTS. Rename the file." if File.exist?(filename)

      @ontologies = []
      implementations = target.implementations + @implements_parser.implementations
      return if implementations.empty?

      definitions = ontology_definitions(implementations.map(&:ontology_name).uniq, validate_only: validate_only)
      generator = OntologyGenerator.new(
        @name,
        system.packet_config.telemetry[@name] || {},
        commands: system.packet_config.commands[@name] || {},
        decom_groups: @target_microservices['DECOM'] || []
      )
      generator.generate(implementations, definitions)
      generator.notes.each { |note| puts note }
      @ontologies = generator.instances
      return if generator.config.empty?

      File.write(filename, generator.config)
      system.packet_config.process_file(filename, @name, target.language)
      target.cmd_tlm_files << filename
      return if validate_only

      key = "#{@scope}/targets/#{@name}/cmd_tlm/#{Target::ONTOLOGY_FILENAME}"
      @bucket.put_object(bucket: ENV['OPENC3_CONFIG_BUCKET'], key: key, body: generator.config)
    end

    def ontology_definitions(names, validate_only:)
      definitions = @plugin_ontologies.slice(*names)
      missing = names - definitions.keys
      return definitions if missing.empty?

      begin
        # One lookup because each waits for several seconds if there's no store
        definitions = OntologyModel.definitions(scope: @scope).slice(*missing).merge(definitions)
      rescue StandardError => e
        raise unless validate_only

        # openc3cli validate can run without COSMOS. Logger isn't shown there.
        puts "Warning: Can't check that target #{@name} implements #{missing.join(', ')} because the installed ontologies can't be read: #{e.message}"
        return definitions
      end
      missing -= definitions.keys
      raise "Target #{@name} implements #{missing.join(', ')} which isn't installed. Install the plugin which defines it first." unless missing.empty?

      definitions
    end

    # Version History is an Enterprise feature. The plugin deploy runs in the
    # cmd-tlm-api process, which (unlike script-runner-api) doesn't otherwise
    # require the store, so lazily load it on demand. Returns false in Core
    # builds where the Enterprise gem isn't present, and when the store is
    # disabled (OPENC3_VERSION_HISTORY_DIR unset): its commits no-op there, so
    # versioning would drop the modified copy without preserving it.
    def version_store_available?
      require 'openc3-enterprise/utilities/version_store' unless defined?(::VersionStore)
      defined?(::VersionStore) && ::VersionStore.enabled? ? true : false
    rescue LoadError
      false
    end

    # See deploy/upgrade_context. Reads the modified shadow directly (not
    # TargetFile.body, which would fall back to the just-overwritten pristine
    # copy), commits it, removes it, then commits the incoming plugin content.
    # Best-effort: a versioning failure must not abort the plugin upgrade.
    def apply_upgrade_version(name, new_data, ctx)
      # Local only targets have no modified copy in the bucket
      return if OpenC3::LocalMode.local_only_name?(name)
      modified_key = "#{@scope}/targets_modified/#{name}"
      resp = @bucket.get_object(bucket: ENV['OPENC3_CONFIG_BUCKET'], key: modified_key)
      return unless resp && resp.body
      old_body = resp.body.read
      # Nothing actually changed — the modification already matches the plugin.
      # Leave the (identical) shadow in place and create no version churn.
      return if old_body.b == new_data.b
      old_body = old_body.force_encoding('UTF-8') unless File.extname(name) == '.bin'
      # Preserve the pre-upgrade (user-modified) content as a version.
      # Idempotent: a no-op when it already matches the latest version.
      ::VersionStore.commit(scope: @scope, name: name, text: old_body)
      # Drop the modified shadow so the plugin file (already written to
      # targets/) becomes the live content.
      OpenC3::TargetFile.destroy(@scope, name)
      # Commit the incoming plugin content as a plugin-upgrade version,
      # attributed to the installing user.
      ::VersionStore.commit(scope: @scope, name: name, text: new_data,
        username: ctx[:username], source: 'plugin-upgrade', plugin: ctx[:plugin])
    rescue => e
      Logger.warn("Version History upgrade capture failed for #{@scope}/#{name}: #{e.message}")
    end

    # Dry-run companion to apply_upgrade_version: append name to collector when
    # a modified copy exists and differs (by bytes) from the rendered plugin
    # content. Read-only.
    def collect_modified_diff(name, new_data, collector)
      return if OpenC3::LocalMode.local_only_name?(name)
      resp = @bucket.get_object(bucket: ENV['OPENC3_CONFIG_BUCKET'], key: "#{@scope}/targets_modified/#{name}")
      return unless resp && resp.body
      collector << name if resp.body.read.b != new_data.b
    rescue => e
      Logger.warn("Modified diff check failed for #{@scope}/#{name}: #{e.message}")
    end

    def check_column_header_lengths(system)
      too_long = []
      [system.packet_config.telemetry, system.packet_config.commands].each do |packets_by_target|
        packets_by_target.each do |target_name, packets|
          packets.each do |packet_name, packet|
            packet.sorted_items.each do |item|
              if item.name.bytesize > MAX_ITEM_NAME_BYTES
                too_long << "#{target_name} #{packet_name} #{item.name} (#{item.name.bytesize})"
              end
            end
          end
        end
      end
      unless too_long.empty?
        raise "Item / parameter names must be #{MAX_ITEM_NAME_BYTES} bytes (UTF-8) or less (QuestDB column name limit of #{MAX_COLUMN_HEADER_LENGTH} bytes minus the #{COLUMN_SUFFIX_LENGTH} byte __C or __F value type suffix). The following are too long:\n  #{too_long.join("\n  ")}"
      end
    end

    # Nested limits groups can't form a loop. Since a loop is likely a typo the
    # member which closes it is skipped with a warning, like a member whose name
    # PacketConfig rejects. Group names are already checked by the parser
    # (PacketConfig.limits_group_name_error) which also keeps each group in its own column.
    def check_limits_groups(system)
      new_groups = system.limits.groups[@name] || {}
      return if new_groups.empty?

      # The groups of other targets plus this target's new groups which replace its old ones
      groups = {}
      Store.hgetall("#{@scope}__limits_groups").each do |key, json|
        next if LimitsEventTopic.split_limits_group_key(key)[0] == @name

        groups[key] = JSON.parse(json, allow_nan: true, create_additions: true)
      end
      new_groups.each { |group, items| groups[LimitsEventTopic.limits_group_key(@name, group)] = items }
      children = {}
      groups.each do |key, items|
        children[key] = items.select { |_target_name, packet_name, _item| packet_name == PacketConfig::LIMITS_GROUP_PACKET }
                             .map { |target_name, _packet_name, item_name| LimitsEventTopic.limits_group_key(target_name, item_name) }
      end

      # Each pass removes one member so this ends
      while (loop = find_limits_group_loop(children, new_groups.keys))
        names = loop.map { |key| key.sub('__', ' ') }.join(' -> ')
        # Skip the last member in the loop which belongs to this target. Install never
        # stores a loop between other targets' groups but ignore one if it's found.
        from, to = loop.each_cons(2).to_a.reverse.find { |key, _child| LimitsEventTopic.split_limits_group_key(key)[0] == @name }
        unless from
          from, to = loop.last(2)
          children[from].delete(to)
          Logger.warn("LIMITS_GROUP #{from.sub('__', ' ')} contains itself: #{names}. Nested limits groups can't form a loop.")
          next
        end
        children[from].delete(to)
        to_target, to_group = LimitsEventTopic.split_limits_group_key(to)
        new_groups[LimitsEventTopic.split_limits_group_key(from)[1]].delete([to_target, PacketConfig::LIMITS_GROUP_PACKET, to_group])
        Logger.warn("LIMITS_GROUP #{from.sub('__', ' ')} contains itself: #{names}. Skipping its member #{to_target} #{PacketConfig::LIMITS_GROUP_PACKET} #{to_group} since nested limits groups can't form a loop.")
      end
    end

    # Depth first search keeping the current path so a loop can be reported
    #
    # @return [Array<String>, nil] The group keys of a loop with the first repeated
    #   at the end, or nil if the groups don't loop
    def find_limits_group_loop(children, group_names)
      done = Set.new
      visit = lambda do |key, path|
        index = path.index(key)
        return path[index..] + [key] if index
        return nil if done.include?(key)

        (children[key] || []).each do |child|
          loop = visit.call(child, path + [key])
          return loop if loop
        end
        done << key
        nil
      end
      group_names.each do |group|
        loop = visit.call(LimitsEventTopic.limits_group_key(@name, group), [])
        return loop if loop
      end
      nil
    end

    # Check that command STRING and BLOCK defaults fit. This is only done at
    # install so targets installed before the check was added still load.
    def check_command_default_sizes(system)
      system.packet_config.commands.each do |_target_name, packets|
        packets.each do |_packet_name, packet|
          PacketParser.check_item_default_sizes(packet)
        end
      end
    end

    def undeploy
      if @shared_resource
        begin
          SharedResourceModel.remove_member(@shared_resource, scope: @scope, type: 'TARGET', member_name: @name)
        rescue => error
          Logger.error("Error removing target #{@name} from shared resource #{@shared_resource} in scope #{@scope} due to #{error}")
        end
      end
      prefix = "#{@scope}/targets/#{@name}/"
      objects = @bucket.list_objects(bucket: ENV['OPENC3_CONFIG_BUCKET'], prefix: prefix)
      keys = objects.map(&:key)
      if keys.length > 0
        # Batch delete in chunks of 1000 (S3 limit)
        keys.each_slice(1000) do |key_batch|
          @bucket.delete_objects(bucket: ENV['OPENC3_CONFIG_BUCKET'], keys: key_batch)
        end
      end

      self.class.get_model(name: @name, scope: @scope).limits_groups.each do |group|
        Store.hdel("#{@scope}__limits_groups", LimitsEventTopic.limits_group_key(@name, group))
      end
      self.class.packets(@name, type: :CMD, scope: @scope).each do |packet|
        Topic.del("#{@scope}__COMMAND__{#{@name}}__#{packet['packet_name']}", db_shard: @db_shard)
        Topic.del("#{@scope}__DECOMCMD__{#{@name}}__#{packet['packet_name']}", db_shard: @db_shard)
      end
      self.class.packets(@name, scope: @scope).each do |packet|
        Topic.del("#{@scope}__TELEMETRY__{#{@name}}__#{packet['packet_name']}", db_shard: @db_shard)
        Topic.del("#{@scope}__DECOM__{#{@name}}__#{packet['packet_name']}", db_shard: @db_shard)
        CvtModel.del(target_name: @name, packet_name: packet['packet_name'], scope: @scope)
      end
      LimitsEventTopic.delete(@name, scope: @scope)
      db_shard_store = Store.instance(db_shard: @db_shard)
      db_shard_store.del("#{@scope}__openc3tlm__#{@name}")
      db_shard_store.del("#{@scope}__openc3cmd__#{@name}")
      db_shard_store.del("#{@scope}__openc3tlm__#{@name}__hidden")
      db_shard_store.del("#{@scope}__openc3cmd__#{@name}__hidden")
      db_shard_store.del("#{@scope}__TELEMETRYCNTS__{#{@name}}")
      db_shard_store.del("#{@scope}__COMMANDCNTS__{#{@name}}")

      # Note: these match the names of the services in deploy_microservices
      %w(MULTI DECOM COMMANDLOG PACKETLOG CLEANUP TSDB).each do |type|
        target_microservices = @target_microservices[type]
        if target_microservices
          max_instances = target_microservices.length + 1
        else
          max_instances = 1
        end
        max_instances.times do |index|
          instance = nil
          instance = index unless index == 0
          model = MicroserviceModel.get_model(name: "#{@scope}__#{type}#{instance}__#{@name}", scope: @scope)
          model.destroy if model
        end
      end
      # Remove the group's parent microservices if this was their last child
      MicroserviceGroup.update(@microservice_group, scope: @scope) if @microservice_group
      # Delete item_map
      item_map_key = "#{@scope}__#{@name}__item_to_packet_map"
      db_shard_store.del(item_map_key)
      @@item_map_cache[item_map_key] = nil

      topic = { kind: 'deleted', type: 'target', name: @name }
      # The UNKNOWN target doesn't have an associated plugin
      topic[:plugin] = @plugin if @plugin
      ConfigTopic.write(topic, scope: @scope)
    rescue Exception => e
      Logger.error("Error undeploying target model #{@name} in scope #{@scope} due to #{e}")
    end

    ##################################################
    # The following methods are implementation details
    ##################################################

    # Called by the ERB template to render a partial
    def render(template_name, options = {})
      raise "Partial name '#{template_name}' must begin with an underscore." if File.basename(template_name)[0] != '_'

      b = binding
      b.local_variable_set(:target_name, @name)
      if options[:locals]
        options[:locals].each { |key, value| b.local_variable_set(key, value) }
      end

      # Assume the file is there. If not we raise a pretty obvious error
      if File.expand_path(template_name) == template_name # absolute path
        path = template_name
      else # relative to the current @filename
        path = File.join(File.dirname(@filename), template_name)
      end

      data = File.read(path, mode: "rb")
      erb_disabled = check_disable_erb(path)
      begin
        if erb_disabled
          return data
        else
          OpenC3.set_working_dir(File.dirname(path)) do
            return ERB.new(data.force_encoding("UTF-8").comment_erb(), trim_mode: "-").result(b)
          end
        end
      rescue => e
        raise "ERB error parsing: #{path}: #{e.formatted}"
      end
    end

    def build_target_archive(temp_dir, target_folder)
      target_files = []
      Find.find(target_folder) { |file| target_files << file }
      target_files.sort!
      @id = OpenC3.hash_files(target_files, nil, 'SHA256').hexdigest
      File.open(File.join(target_folder, 'target_id.txt'), 'wb') { |file| file.write(@id) }
      key = "#{@scope}/targets/#{@name}/target_id.txt"
      @bucket.put_object(bucket: ENV['OPENC3_CONFIG_BUCKET'], key: key, body: @id)

      # Create target archive zip file
      prefix = File.dirname(target_folder) + '/'
      output_file = File.join(temp_dir, @name + '_' + @id + '.zip')
      Zip.continue_on_exists_proc = true
      Zip::File.open(output_file, create: true) do |zipfile|
        target_files.each do |target_file|
          zip_file_path = target_file.delete_prefix(prefix)
          if File.directory?(target_file)
            zipfile.mkdir(zip_file_path)
          else
            zipfile.add(zip_file_path, target_file)
          end
        end
      end

      # Write Target Archive to bucket
      File.open(output_file, 'rb') do |file|
        bucket_key = key = "#{@scope}/target_archives/#{@name}/#{@name}_current.zip"
        @bucket.put_object(bucket: ENV['OPENC3_CONFIG_BUCKET'], key: bucket_key, body: file)
      end
      File.open(output_file, 'rb') do |file|
        bucket_key = key = "#{@scope}/target_archives/#{@name}/#{@name}_#{@id}.zip"
        @bucket.put_object(bucket: ENV['OPENC3_CONFIG_BUCKET'], key: bucket_key, body: file)
      end
    end

    def update_target_model(system)
      target = system.targets[@name]

      # Add in the information from the target and update
      @requires = target.requires
      @ignored_parameters = target.ignored_parameters
      @ignored_items = target.ignored_items
      @cmd_tlm_files = target.cmd_tlm_files
      @limits_groups = (system.limits.groups[@name] || {}).keys
      update()
    end

    def update_store_telemetry(packet_hash, clear_old: true)
      db_shard_store = Store.instance(db_shard: @db_shard)
      packet_hash.each do |target_name, packets|
        if clear_old
          db_shard_store.del("#{@scope}__openc3tlm__#{target_name}")
          db_shard_store.del("#{@scope}__openc3tlm__#{target_name}__allitems")
          db_shard_store.del("#{@scope}__TELEMETRYCNTS__{#{target_name}}")
        end
        packets.each do |packet_name, packet|
          Logger.debug "Configuring tlm packet: #{target_name} #{packet_name}"
          begin
            db_shard_store.hset("#{@scope}__openc3tlm__#{target_name}", packet_name, JSON.generate(packet.as_json, allow_nan: true))
          rescue JSON::GeneratorError => e
            Logger.error("Invalid text present in #{target_name} #{packet_name} tlm packet")
            raise e
          end
          json_hash = {}
          # LATEST never resolves to generated packets (see generated_packet?) so
          # their items don't belong in the LATEST item list
          add_to_allitems = (packet_name != PacketConfig::LIMITS_GROUP_PACKET and !packet.ontology_generated?)
          packet.sorted_items.each do |item|
            json_hash[item.name] = nil
            TargetModel.add_to_target_allitems_list(target_name, item.name, scope: @scope) if add_to_allitems
          end
          CvtModel.set(json_hash, target_name: packet.target_name, packet_name: packet.packet_name, scope: @scope)
        end
        update_store_hidden_packet_names(db_shard_store, target_name, packets, type: :TLM, clear_old: clear_old)
      end
    end

    def update_store_commands(packet_hash, clear_old: true)
      db_shard_store = Store.instance(db_shard: @db_shard)
      packet_hash.each do |target_name, packets|
        if clear_old
          db_shard_store.del("#{@scope}__openc3cmd__#{target_name}")
          db_shard_store.del("#{@scope}__COMMANDCNTS__{#{target_name}}")
        end
        packets.each do |packet_name, packet|
          Logger.debug "Configuring cmd packet: #{target_name} #{packet_name}"
          begin
            db_shard_store.hset("#{@scope}__openc3cmd__#{target_name}", packet_name, JSON.generate(packet.as_json, allow_nan: true))
          rescue JSON::GeneratorError => e
            Logger.error("Invalid text present in #{target_name} #{packet_name} cmd packet")
            raise e
          end
        end
        update_store_hidden_packet_names(db_shard_store, target_name, packets, type: :CMD, clear_old: clear_old)
      end
    end

    # Store the names of the hidden packets so listing packet names doesn't require
    # parsing every packet definition. When only some packets are updated
    # (clear_old false) merge them into the existing list.
    def update_store_hidden_packet_names(db_shard_store, target_name, packets, type:, clear_old:)
      # e.g. DEFAULT__openc3tlm__INST__hidden
      key = "#{@scope}__openc3#{type.to_s.downcase}__#{target_name}__hidden"
      names = []
      unless clear_old
        names_json = db_shard_store.get(key)
        # Without an existing list hidden_packet_names builds it from all the packets
        return unless names_json
        names = JSON.parse(names_json) - packets.keys
      end
      packets.each do |packet_name, packet|
        names << packet_name if packet.hidden
      end
      db_shard_store.set(key, JSON.generate(names.sort))
    end

    def update_store_limits_groups(system)
      (system.limits.groups[@name] || {}).each do |group, items|
        begin
          Store.hset("#{@scope}__limits_groups", LimitsEventTopic.limits_group_key(@name, group), JSON.generate(items, allow_nan: true))
        rescue JSON::GeneratorError => e
          Logger.error("Invalid text present in #{group} limits group")
          raise e
        end
      end
    end

    def update_store_limits_sets(system)
      sets = Store.hgetall("#{@scope}__limits_sets")
      sets ||= {}
      system.limits.sets.each do |set|
        sets[set.to_s] = "false" unless sets.key?(set.to_s)
      end
      Store.hmset("#{@scope}__limits_sets", *sets)
    end

    def update_store_item_map
      # Create item_map
      item_map_key = "#{@scope}__#{@name}__item_to_packet_map"
      item_map = self.class.build_item_to_packet_map(@name, scope: @scope)
      Store.instance(db_shard: @db_shard).set(item_map_key, JSON.generate(item_map, allow_nan: true))
      @@item_map_cache[item_map_key] = [Time.now, item_map]
    end

    def update_store(system, clear_old: true)
      update_target_model(system)
      update_store_telemetry(system.telemetry.all, clear_old: clear_old)
      update_store_commands(system.commands.all, clear_old: clear_old)
      update_store_limits_groups(system)
      update_store_limits_sets(system)
      update_store_item_map()
      return system
    end

    # NOTE: If you call dynamic_update multiple times you should specify a different
    # filename parameter or the last one will be overwritten
    def dynamic_update(packets, cmd_or_tlm = :TELEMETRY, filename = "dynamic_tlm.txt")
      # Build hash of targets/packets
      packet_hash = {}
      packets.each do |packet|
        target_name = packet.target_name.upcase
        packet_hash[target_name] ||= {}
        packet_name = packet.packet_name.upcase
        packet_hash[target_name][packet_name] = packet
      end

      # Update Redis
      if cmd_or_tlm == :TELEMETRY
        update_store_telemetry(packet_hash, clear_old: false)
        update_store_item_map()
      else
        update_store_commands(packet_hash, clear_old: false)
      end

      # Build dynamic file for cmd_tlm
      configs = {}
      packets.each do |packet|
        target_name = packet.target_name.upcase
        configs[target_name] ||= ""
        config = configs[target_name]
        config << packet.to_config(cmd_or_tlm)
        config << "\n"
      end
      configs.each do |target_name, config|
        bucket_key = "#{@scope}/targets_modified/#{target_name}/cmd_tlm/#{filename}"
        client = Bucket.getClient()
        client.put_object(
          # Use targets_modified to save modifications
          # This keeps the original target clean (read-only)
          bucket: ENV['OPENC3_CONFIG_BUCKET'],
          key: bucket_key,
          body: config
        )
      end

      # Inform microservices of new topics
      # Need to tell loggers to log, and decom to decom
      # We do this for no downtime
      raw_topics = []
      decom_topics = []
      packets.each do |packet|
        if cmd_or_tlm == :TELEMETRY
          raw_topics << "#{@scope}__TELEMETRY__{#{@name}}__#{packet.packet_name.upcase}"
          decom_topics << "#{@scope}__DECOM__{#{@name}}__#{packet.packet_name.upcase}"
        else
          raw_topics << "#{@scope}__COMMAND__{#{@name}}__#{packet.packet_name.upcase}"
          decom_topics << "#{@scope}__DECOMCMD__{#{@name}}__#{packet.packet_name.upcase}"
        end
      end
      if cmd_or_tlm == :TELEMETRY
        Topic.write_topic("MICROSERVICE__#{@scope}__PACKETLOG__#{@name}", {'command' => 'ADD_TOPICS', 'topics' => raw_topics.as_json.to_json}, db_shard: @db_shard)
        add_topics_to_microservice("#{@scope}__PACKETLOG__#{@name}", raw_topics)
        Topic.write_topic("MICROSERVICE__#{@scope}__DECOM__#{@name}", {'command' => 'ADD_TOPICS', 'topics' => raw_topics.as_json.to_json}, db_shard: @db_shard)
        add_topics_to_microservice("#{@scope}__DECOM__#{@name}", raw_topics)
      else
        Topic.write_topic("MICROSERVICE__#{@scope}__COMMANDLOG__#{@name}", {'command' => 'ADD_TOPICS', 'topics' => raw_topics.as_json.to_json}, db_shard: @db_shard)
        add_topics_to_microservice("#{@scope}__COMMANDLOG__#{@name}", raw_topics)
      end
      Topic.write_topic("MICROSERVICE__#{@scope}__TSDB__#{@name}", {'command' => 'ADD_TOPICS', 'topics' => decom_topics.as_json.to_json}, db_shard: @db_shard)
      add_topics_to_microservice("#{@scope}__TSDB__#{@name}", decom_topics)
    end

    def add_topics_to_microservice(microservice_name, topics)
      model = MicroserviceModel.get_model(name: microservice_name, scope: @scope)
      model.topics.concat(topics)
      model.topics.uniq!
      model.ignore_changes = true # Don't restart the microservice right now
      model.update
    end

    def deploy_commmandlog_microservice(gem_path, variables, topics, instance = nil, parent = nil)
      microservice_name = "#{@scope}__COMMANDLOG#{instance}__#{@name}"
      microservice = MicroserviceModel.new(
        name: microservice_name,
        folder_name: @folder_name,
        cmd: ["ruby", "log_microservice.rb", microservice_name],
        work_dir: '/openc3/lib/openc3/microservices',
        options: [
          ["RAW_OR_DECOM", "RAW"],
          ["CMD_OR_TLM", "CMD"],
          ["CYCLE_TIME", @cmd_log_cycle_time],
          ["CYCLE_SIZE", @cmd_log_cycle_size],
          ["BUFFER_DEPTH", @cmd_buffer_depth]
        ],
        topics: topics,
        plugin: @plugin,
        parent: parent,
        needs_dependencies: @needs_dependencies,
        shard: @shard,
        db_shard: @db_shard,
        scope: @scope
      )
      microservice.create
      microservice.deploy(gem_path, variables)
      @children << microservice_name if parent
      Logger.info "Configured microservice #{microservice_name}"
    end

    def deploy_packetlog_microservice(gem_path, variables, topics, instance = nil, parent = nil)
      microservice_name = "#{@scope}__PACKETLOG#{instance}__#{@name}"
      microservice = MicroserviceModel.new(
        name: microservice_name,
        folder_name: @folder_name,
        cmd: ["ruby", "log_microservice.rb", microservice_name],
        work_dir: '/openc3/lib/openc3/microservices',
        options: [
          ["RAW_OR_DECOM", "RAW"],
          ["CMD_OR_TLM", "TLM"],
          ["CYCLE_TIME", @tlm_log_cycle_time],
          ["CYCLE_SIZE", @tlm_log_cycle_size],
          ["BUFFER_DEPTH", @tlm_buffer_depth]
        ],
        topics: topics,
        plugin: @plugin,
        parent: parent,
        needs_dependencies: @needs_dependencies,
        shard: @shard,
        db_shard: @db_shard,
        scope: @scope
      )
      microservice.create
      microservice.deploy(gem_path, variables)
      @children << microservice_name if parent
      Logger.info "Configured microservice #{microservice_name}"
    end

    def deploy_decom_microservice(target, gem_path, variables, topics, instance = nil, parent = nil)
      microservice_name = "#{@scope}__DECOM#{instance}__#{@name}"
      # Assume Ruby initially
      filename = 'decom_microservice.rb'
      work_dir = '/openc3/lib/openc3/microservices'
      language_cmd = target.language
      microservice_parent = parent
      if target.language == 'python'
        filename = 'decom_microservice.py'
        work_dir.sub!('openc3/lib', 'openc3/python')
        # Python can't run in a Ruby MULTI so runs standalone or in the group's Python MULTI
        microservice_parent = @python_parent
        # Use venv Python to ensure editable packages are found
        language_cmd = ENV['OPENC3_PYTHON_BIN'] || '/openc3/python/.venv/bin/python'
      end
      options = []
      options << ["UPDATE_INTERVAL", @decom_update_interval] if @decom_update_interval
      microservice = MicroserviceModel.new(
        name: microservice_name,
        folder_name: @folder_name,
        cmd: [language_cmd, filename, microservice_name],
        work_dir: work_dir,
        options: options,
        topics: topics,
        target_names: [@name],
        plugin: @plugin,
        parent: microservice_parent,
        needs_dependencies: @needs_dependencies,
        shard: @shard,
        db_shard: @db_shard,
        scope: @scope
      )
      microservice.create
      microservice.deploy(gem_path, variables)
      @children << microservice_name if microservice_parent
      Logger.info "Configured microservice #{microservice_name}"
    end

    def deploy_tsdb_microservice(gem_path, variables, topics, instance = nil, parent = nil)
      microservice_name = "#{@scope}__TSDB#{instance}__#{@name}"
      options = []
      options << ["CMD_DECOM_RETAIN_TIME", @cmd_decom_retain_time] if @cmd_decom_retain_time
      options << ["TLM_DECOM_RETAIN_TIME", @tlm_decom_retain_time] if @tlm_decom_retain_time
      options << ["DECOM_FLUSH_PERIOD", @decom_flush_period] if @decom_flush_period
      microservice = MicroserviceModel.new(
        name: microservice_name,
        folder_name: @folder_name,
        cmd: [ENV['OPENC3_PYTHON_BIN'] || '/openc3/python/.venv/bin/python', "tsdb_microservice.py", microservice_name],
        work_dir: "/openc3/python/openc3/microservices",
        options: options,
        topics: topics,
        plugin: @plugin,
        parent: @python_parent, # Standalone unless in a microservice group
        needs_dependencies: @needs_dependencies,
        shard: @shard,
        db_shard: @db_shard,
        scope: @scope
      )
      microservice.create
      microservice.deploy(gem_path, variables)
      Logger.info "Configured microservice #{microservice_name}"
    end

    def deploy_cleanup_microservice(gem_path, variables, instance = nil, parent = nil)
      microservice_name = "#{@scope}__CLEANUP#{instance}__#{@name}"
      microservice = MicroserviceModel.new(
        name: microservice_name,
        cmd: ["ruby", "cleanup_microservice.rb", microservice_name],
        work_dir: '/openc3/lib/openc3/microservices',
        plugin: @plugin,
        parent: parent,
        shard: @shard,
        db_shard: @db_shard,
        scope: @scope
      )
      microservice.create
      microservice.deploy(gem_path, variables)
      @children << microservice_name if parent
      Logger.info "Configured microservice #{microservice_name}"
    end

    def deploy_multi_microservice(gem_path, variables, instance = nil)
      if @children.length > 0
        microservice_name = "#{@scope}__MULTI#{instance}__#{@name}"
        microservice = MicroserviceModel.new(
          name: microservice_name,
          cmd: ["ruby", "multi_microservice.rb", *@children],
          work_dir: '/openc3/lib/openc3/microservices',
          plugin: @plugin,
          needs_dependencies: @needs_dependencies,
          shard: @shard,
          db_shard: @db_shard,
          scope: @scope
        )
        microservice.create
        microservice.deploy(gem_path, variables)
        Logger.info "Configured microservice #{microservice_name}"
      end
    end

    def deploy_target_microservices(type, base_topic_list, topic_prefix)
      target_microservices = @target_microservices[type]
      if target_microservices
        # These are stand alone microservice(s) ... not part of MULTI
        if base_topic_list
          # Only create the microservice if there are topics
          # This prevents creation of DECOM with no TLM Packets (for example)
          deploy_count = 0
          all_topics = base_topic_list.dup

          # Figure out if there are individual packets assigned to this microservice
          target_microservices.sort! {|a, b| a.length <=> b.length}
          target_microservices.each_with_index do |packet_names, _index|
            topics = []
            packet_names.each do |packet_name|
              topics << "#{topic_prefix}__#{packet_name}"
            end
            topics = all_topics.dup if topics.length <= 0
            if topics.length > 0
              instance = nil
              instance = deploy_count unless deploy_count == 0
              yield topics, instance, nil
              deploy_count += 1
              topics.each do |topic|
                all_topics.delete(topic)
              end
            end
          end
          # If there are any topics (packets) left over that haven't been
          # explicitly handled above, spawn another microservice
          if all_topics.length > 0
            instance = nil
            instance = deploy_count unless deploy_count == 0
            yield all_topics, instance, nil
          end
        else
          # Do not spawn the microservice
          yield nil, nil, nil
        end
      else
        # Not a stand alone microservice ... part of MULTI
        yield base_topic_list, nil, @parent if not base_topic_list or base_topic_list.length > 0
      end
    end

    def deploy_microservices(gem_path, variables, system)
      command_topic_list = []
      decom_command_topic_list = []
      packet_topic_list = []
      decom_topic_list = []
      begin
        system.commands.packets(@name).each do |packet_name, _packet|
          command_topic_list << "#{@scope}__COMMAND__{#{@name}}__#{packet_name}"
          decom_command_topic_list << "#{@scope}__DECOMCMD__{#{@name}}__#{packet_name}"
        end
      rescue
        # No command packets for this target
      end
      begin
        system.telemetry.packets(@name).each do |packet_name, _packet|
          packet_topic_list << "#{@scope}__TELEMETRY__{#{@name}}__#{packet_name}"
          decom_topic_list  << "#{@scope}__DECOM__{#{@name}}__#{packet_name}"
        end
      rescue
        # No telemetry packets for this target
      end

      @parent = nil
      @python_parent = nil
      if @microservice_group
        # Run in the group's shared MULTI microservices instead of this target's own
        # (TARGET_MICROSERVICE isn't allowed in a group, see MicroserviceGroup.validate_member)
        @parent = MicroserviceGroup.microservice_name(MicroserviceGroup::RUBY_TYPE, @microservice_group, scope: @scope)
        @python_parent = MicroserviceGroup.microservice_name(MicroserviceGroup::PYTHON_TYPE, @microservice_group, scope: @scope)
      else
        %w(DECOM COMMANDLOG PACKETLOG CLEANUP).each do |type|
          unless @target_microservices[type]
            @parent = "#{@scope}__MULTI__#{@name}"
            break
          end
        end
      end

      unless command_topic_list.empty?
        # CommandLog Microservice
        deploy_target_microservices('COMMANDLOG', command_topic_list, "#{@scope}__COMMAND__{#{@name}}") do |topics, instance, parent|
          deploy_commmandlog_microservice(gem_path, variables, topics, instance, parent)
        end
      end

      unless packet_topic_list.empty?
        # PacketLog Microservice
        deploy_target_microservices('PACKETLOG', packet_topic_list, "#{@scope}__TELEMETRY__{#{@name}}") do |topics, instance, parent|
          deploy_packetlog_microservice(gem_path, variables, topics, instance, parent)
        end
      end

      # Decommutation Microservice - also handles build_cmd / inject_tlm /
      # get_tlm_buffer via the DECOMINTERFACE topic, so deploy whenever the
      # target has commands or telemetry, not just telemetry.
      if packet_topic_list.any?
        deploy_target_microservices('DECOM', packet_topic_list, "#{@scope}__TELEMETRY__{#{@name}}") do |topics, instance, parent|
          deploy_decom_microservice(system.targets[@name], gem_path, variables, topics, instance, parent)
        end
      elsif command_topic_list.any?
        # Cmd-only target: deploy DECOM with no tlm topics so build_cmd works.
        # DecomMicroservice subscribes to DECOMINTERFACE in its initializer.
        deploy_decom_microservice(system.targets[@name], gem_path, variables, [], nil, @parent)
      end

      # TSDB Microservice - subscribes to both decommutated telemetry and commands
      tsdb_topic_list = decom_topic_list + decom_command_topic_list
      if !tsdb_topic_list.empty? and ENV['OPENC3_TSDB_HOSTNAME'] and ENV['OPENC3_TSDB_QUERY_PORT'] and ENV['OPENC3_TSDB_INGEST_PORT'] and ENV['OPENC3_TSDB_USERNAME'] and ENV['OPENC3_TSDB_PASSWORD']
        deploy_target_microservices('TSDB', tsdb_topic_list, "#{@scope}__DECOM") do |topics, instance, parent|
          deploy_tsdb_microservice(gem_path, variables, topics, instance, parent)
        end
      end

      if @cmd_log_retain_time or @tlm_log_retain_time
        # Cleanup Microservice
        deploy_target_microservices('CLEANUP', nil, nil) do |_, instance, parent|
          deploy_cleanup_microservice(gem_path, variables, instance, parent)
        end
      end

      if @parent and !@microservice_group
        # Multi Microservice to parent other target microservices
        # (a microservice group's are created by MicroserviceGroup.update)
        deploy_multi_microservice(gem_path, variables)
      end
    end

    def self.increment_telemetry_count(target_name, packet_name, count, scope:)
      result = store_for_target(target_name, scope: scope).hincrby("#{scope}__TELEMETRYCNTS__{#{target_name}}", packet_name, count)
      if String === result
        return result.to_i
      else
        return result
      end
    end

    def self.get_all_telemetry_counts(target_name, scope:)
      result = {}
      get_all = store_for_target(target_name, scope: scope).hgetall("#{scope}__TELEMETRYCNTS__{#{target_name}}")
      if Hash === get_all
        get_all.each do |key, value|
          result[key] = value.to_i
        end
      else
        return result
      end
    end

    def self.get_telemetry_count(target_name, packet_name, scope:)
      value = store_for_target(target_name, scope: scope).hget("#{scope}__TELEMETRYCNTS__{#{target_name}}", packet_name)
      if String === value
        return value.to_i
      elsif value.nil?
        return 0 # Return 0 if the key doesn't exist
      else
        return value
      end
    end

    def self.get_telemetry_counts(target_packets, scope:)
      # Group by db_shard, preserving original index
      db_shard_groups = {} # db_shard => [{index:, target_name:, packet_name:}]
      target_packets.each_with_index do |(target_name, packet_name), idx|
        target_name = target_name.upcase
        packet_name = packet_name.upcase
        db_shard = Store.db_shard_for_target(target_name, scope: scope)
        db_shard_groups[db_shard] ||= []
        db_shard_groups[db_shard] << { index: idx, target_name: target_name, packet_name: packet_name }
      end

      counts = Array.new(target_packets.length, 0)
      db_shard_groups.each do |db_shard, entries|
        store = Store.instance(db_shard: db_shard)
        result = store.redis_pool.pipelined do
          entries.each do |entry|
            store.hget("#{scope}__TELEMETRYCNTS__{#{entry[:target_name]}}", entry[:packet_name])
          end
        end
        entries.each_with_index do |entry, i|
          counts[entry[:index]] = result[i] ? result[i].to_i : 0
        end
      end
      return counts
    end

    def self.sync_packet_count_delay_seconds=(value)
      @@sync_packet_count_delay_seconds = value
    end

    def self.init_tlm_packet_counts(tlm_target_names, scope:)
      @@sync_packet_count_time = Time.now
      @@stale_packet_keys_warned = Set.new

      # Get all the packet counts with the global counters
      tlm_target_names.each do |target_name|
        unknown_packet_names = []
        get_all_telemetry_counts(target_name, scope: scope).each do |packet_name, count|
          begin
            update_packet = System.telemetry.packet(target_name, packet_name)
            update_packet.received_count = count.to_i
          rescue RuntimeError
            unknown_packet_names << packet_name
          end
        end
        prune_stale_telemetry_counts(target_name, unknown_packet_names, scope: scope) unless unknown_packet_names.empty?
      end
      get_all_telemetry_counts('UNKNOWN', scope: scope).each do |packet_name, count|
        begin
          update_packet = System.telemetry.packet('UNKNOWN', packet_name)
          update_packet.received_count = count.to_i
        rescue RuntimeError
          key = "UNKNOWN #{packet_name}"
          unless @@stale_packet_keys_warned.include?(key)
            @@stale_packet_keys_warned.add(key)
            Logger.warn("Stale tlmcnt Redis key detected for unknown packet #{key} - ignoring")
          end
        end
      end
    end

    # A microservice still running the old packet definitions during a plugin
    # upgrade can write counts for removed packets after the upgrade cleared
    # the counts. Delete the counts for packets the target no longer defines.
    # Keep the count of a packet that is still defined but this System didn't
    # load (e.g. a dynamic packet) and warn about it instead.
    def self.prune_stale_telemetry_counts(target_name, unknown_packet_names, scope:)
      begin
        defined_packet_names = packet_names(target_name, type: :TLM, scope: scope)
      rescue RuntimeError
        # The target isn't installed so there's nothing to compare against
        defined_packet_names = unknown_packet_names
      end
      stale_packet_names = unknown_packet_names - defined_packet_names
      unless stale_packet_names.empty?
        store_for_target(target_name, scope: scope).hdel("#{scope}__TELEMETRYCNTS__{#{target_name}}", *stale_packet_names)
        Logger.info("Removed stale tlmcnt Redis keys for #{target_name} packets that are no longer defined: #{stale_packet_names.join(', ')}")
      end
      (unknown_packet_names & defined_packet_names).each do |packet_name|
        key = "#{target_name} #{packet_name}"
        unless @@stale_packet_keys_warned.include?(key)
          @@stale_packet_keys_warned.add(key)
          Logger.warn("Stale tlmcnt Redis key detected for unknown packet #{key} - ignoring")
        end
      end
    end

    def self.sync_tlm_packet_counts(packet, tlm_target_names, scope:)
      if @@sync_packet_count_delay_seconds <= 0
        # Perfect but slow method
        packet.received_count = increment_telemetry_count(packet.target_name, packet.packet_name, 1, scope: scope)
      else
        # Eventually consistent method
        # Only sync every period (default 1 second) to avoid hammering Redis
        # This is a trade off between speed and accuracy
        # The packet count is eventually consistent
        sync_data = nil
        sync_target_names = nil
        @@sync_packet_count_mutex.synchronize do
          @@sync_packet_count_target_names.merge(tlm_target_names)
          @@sync_packet_count_data[packet.target_name] ||= {}
          @@sync_packet_count_data[packet.target_name][packet.packet_name] ||= 0
          @@sync_packet_count_data[packet.target_name][packet.packet_name] += 1

          # Ensures counters change between syncs
          update_packet = System.telemetry.packet(packet.target_name, packet.packet_name)
          update_packet.received_count += 1
          packet.received_count = update_packet.received_count

          # Check if we need to sync the packet counts
          if !@@sync_packet_count_in_progress and (@@sync_packet_count_time.nil? or (Time.now - @@sync_packet_count_time) > @@sync_packet_count_delay_seconds)
            @@sync_packet_count_in_progress = true
            @@sync_packet_count_time = Time.now
            sync_data = @@sync_packet_count_data
            @@sync_packet_count_data = {}
            # Every target in the process, since the other decoms skip the sync
            # while this one runs it (and the timer it reset)
            sync_target_names = @@sync_packet_count_target_names.to_a + ['UNKNOWN']
          end
        end

        sync_and_read_back_packet_counts(sync_data, sync_target_names.uniq, scope: scope) if sync_data
      end
    end

    # Write a batch to Redis and set every packet's received_count from the
    # global counters. Only one thread runs this at a time (see
    # @@sync_packet_count_in_progress).
    def self.sync_and_read_back_packet_counts(sync_data, target_names, scope:)
      write_packet_counts(sync_data, scope: scope)

      # Get all the packet counts with the global counters
      counts = {}
      target_names.each do |target_name|
        counts[target_name] = get_all_telemetry_counts(target_name, scope: scope)
      end
      @@sync_packet_count_mutex.synchronize do
        counts.each do |target_name, packet_counts|
          packet_counts.each do |packet_name, count|
            begin
              update_packet = System.telemetry.packet(target_name, packet_name)
              # Add the increments threads in this process queued since the flush
              # (e.g. UNKNOWN is shared) so the count doesn't go backwards
              pending = @@sync_packet_count_data.dig(target_name, packet_name) || 0
              update_packet.received_count = count.to_i + pending
            rescue RuntimeError
              key = "#{target_name} #{packet_name}"
              unless @@stale_packet_keys_warned.include?(key)
                @@stale_packet_keys_warned.add(key)
                Logger.warn("Stale tlmcnt Redis key detected for unknown packet #{key} - ignoring")
              end
            end
          end
        end
      end
    ensure
      @@sync_packet_count_mutex.synchronize { @@sync_packet_count_in_progress = false }
    end
    private_class_method :sync_and_read_back_packet_counts

    # Write a batch detached from @@sync_packet_count_data to Redis. Entries are
    # removed as they're written so if a write fails only the unwritten counts
    # are put back for the next sync.
    def self.write_packet_counts(sync_data, scope:)
      sync_data.each do |target_name, packet_data|
        packet_data.keys.each do |packet_name|
          increment_telemetry_count(target_name, packet_name, packet_data[packet_name], scope: scope)
          packet_data.delete(packet_name)
        end
      end
    rescue StandardError
      @@sync_packet_count_mutex.synchronize do
        sync_data.each do |target_name, packet_data|
          packet_data.each do |packet_name, count|
            @@sync_packet_count_data[target_name] ||= {}
            @@sync_packet_count_data[target_name][packet_name] ||= 0
            @@sync_packet_count_data[target_name][packet_name] += count
          end
        end
      end
      raise
    end
    private_class_method :write_packet_counts

    def self.increment_command_count(target_name, packet_name, count, scope:)
      result = store_for_target(target_name, scope: scope).hincrby("#{scope}__COMMANDCNTS__{#{target_name}}", packet_name, count)
      if String === result
        return result.to_i
      else
        return result
      end
    end

    def self.get_all_command_counts(target_name, scope:)
      result = {}
      get_all = store_for_target(target_name, scope: scope).hgetall("#{scope}__COMMANDCNTS__{#{target_name}}")
      if Hash === get_all
        get_all.each do |key, value|
          result[key] = value.to_i
        end
      else
        return result
      end
    end

    def self.get_command_count(target_name, packet_name, scope:)
      value = store_for_target(target_name, scope: scope).hget("#{scope}__COMMANDCNTS__{#{target_name}}", packet_name)
      if String === value
        return value.to_i
      elsif value.nil?
        return 0 # Return 0 if the key doesn't exist
      else
        return value
      end
    end

    def self.get_command_counts(target_packets, scope:)
      # Group by db_shard, preserving original index
      db_shard_groups = {} # db_shard => [{index:, target_name:, packet_name:}]
      target_packets.each_with_index do |(target_name, packet_name), idx|
        target_name = target_name.upcase
        packet_name = packet_name.upcase
        db_shard = Store.db_shard_for_target(target_name, scope: scope)
        db_shard_groups[db_shard] ||= []
        db_shard_groups[db_shard] << { index: idx, target_name: target_name, packet_name: packet_name }
      end

      counts = Array.new(target_packets.length, 0)
      db_shard_groups.each do |db_shard, entries|
        store = Store.instance(db_shard: db_shard)
        result = store.redis_pool.pipelined do
          entries.each do |entry|
            store.hget("#{scope}__COMMANDCNTS__{#{entry[:target_name]}}", entry[:packet_name])
          end
        end
        entries.each_with_index do |entry, i|
          counts[entry[:index]] = result[i] ? result[i].to_i : 0
        end
      end
      return counts
    end
  end
end
