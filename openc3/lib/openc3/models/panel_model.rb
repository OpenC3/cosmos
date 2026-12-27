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
require 'openc3/utilities/bucket'
require 'openc3/utilities/bucket_utilities'
require 'openc3/utilities/default_plugins'
require 'openc3/utilities/frontend_runtime'
require 'openc3/models/tool_model'

module OpenC3
  # A custom Dashboards panel type installed by a plugin:
  #
  #   PANEL MAP
  #
  # deploys tools/panels/MAP/MAP.js (an ES module, plus its
  # optional .map) from the plugin gem to the tools bucket, where the
  # Dashboards tool loads it.
  class PanelModel < Model
    PRIMARY_KEY = 'openc3_panels'

    attr_accessor :name
    attr_accessor :filename
    attr_accessor :bucket_key
    # The frontend runtime the panel was built against (FrontendRuntime)
    attr_accessor :runtime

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

    # Called by the PluginModel to validate its top-level keyword: "PANEL".
    # ** takes needs_dependencies, which panels don't use.
    def self.handle_config(parser, keyword, parameters, plugin: nil, scope:, **)
      case keyword
      when 'PANEL'
        parser.verify_num_parameters(1, 1, "PANEL <Panel Type>")
        name = parameters[0].upcase
        # The name becomes a bucket key and a URL path segment
        # (tools/panels/<NAME>/<NAME>.js) so keep it to a plain identifier
        unless name.match?(/\A[A-Z0-9_-]+\z/)
          raise ConfigParser::Error.new(parser, "Invalid PANEL type: #{parameters[0]}. Must only contain letters, numbers, '_' and '-'")
        end
        return self.new(name: name, plugin: plugin, scope: scope)
      else
        raise ConfigParser::Error.new(parser, "Unknown keyword and parameters for Panel: #{keyword} #{parameters.join(" ")}")
      end
    end

    # ** takes url (ignored, it's derived from the name) because models are
    # rebuilt from their as_json, e.g. to find a plugin's models on upgrade
    # or uninstall
    def initialize(name:, updated_at: nil, plugin: nil, runtime: nil, scope:, **)
      super("#{scope}__#{PRIMARY_KEY}", name: name, plugin: plugin, updated_at: updated_at, scope: scope)
      @runtime = runtime
      @filename = "#{@name}.js"
      @bucket_key = "panels/#{@name}/#{@filename}"
    end

    def as_json(*)
      {
        'name' => @name,
        'updated_at' => @updated_at,
        'plugin' => @plugin,
        'url' => "/tools/#{@bucket_key}",
        'runtime' => @runtime,
      }
    end

    def handle_config(parser, keyword, parameters)
      raise ConfigParser::Error.new(parser, "Unknown keyword and parameters for Panel: #{keyword} #{parameters.join(" ")}")
    end

    # A panel which ships with COSMOS gives way to one from a user's plugin.
    # Raising would stop COSMOS from starting after an upgrade adds a panel with
    # a name the plugin already used.
    def create(update: false, force: false, queued: false)
      existing = self.class.get(name: @name, scope: @scope) unless update or force
      if existing
        message = "PANEL #{@name} is already installed by plugin #{existing['plugin']}"
        raise message unless @plugin and DefaultPlugins.default?(@plugin)

        @skipped = true
        Logger.warn("#{message}, so the one in #{@plugin} isn't used", scope: @scope)
        return
      end
      super
    end

    def deploy(gem_path, _variables, validate_only: false)
      filename = File.join(gem_path, 'tools', 'panels', @name, @filename)
      # Bundled JavaScript isn't run through ERB; it can legitimately contain '<%'
      data = File.read(filename, mode: "rb")
      @runtime = FrontendRuntime.read_manifest(File.dirname(filename))
      FrontendRuntime.verify_served(@runtime, "Panel #{@name}", ToolModel.all)
      return if validate_only or @skipped

      update if @runtime

      bucket = Bucket.getClient()
      cache_control = BucketUtilities.get_cache_control(@filename)
      bucket.put_object(bucket: ENV['OPENC3_TOOLS_BUCKET'], content_type: 'application/javascript', cache_control: cache_control, key: @bucket_key, body: data)
      if File.exist?(filename + '.map')
        bucket.put_object(bucket: ENV['OPENC3_TOOLS_BUCKET'], content_type: 'application/json', cache_control: cache_control, key: @bucket_key + '.map', body: File.read(filename + '.map', mode: "rb"))
      end
    end

    def undeploy
      bucket = Bucket.getClient()
      bucket.delete_object(bucket: ENV['OPENC3_TOOLS_BUCKET'], key: @bucket_key)
      bucket.delete_object(bucket: ENV['OPENC3_TOOLS_BUCKET'], key: @bucket_key + '.map')
    rescue Exception => e
      Logger.error("Error undeploying panel model #{@name} in scope #{@scope} due to #{e}")
    end
  end
end
