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

require 'openc3/models/model'
require 'openc3/topics/config_topic'
# require 'openc3/models/scope_model' # Circular require
require 'openc3/utilities/bucket'
require 'openc3/utilities/bucket_utilities'
require 'openc3/utilities/frontend_runtime'
require 'rack'

module OpenC3
  class ToolModel < Model
    PRIMARY_KEY = 'openc3_tools'

    # Tools are global to the entire COSMOS installation and are always stored
    # in the DEFAULT scope. The frontend navigation always requests the tool
    # list from DEFAULT, so a tool installed into any other scope would be
    # inaccessible. Every scope parameter in this class is therefore ignored
    # and replaced with TOOL_SCOPE.
    TOOL_SCOPE = 'DEFAULT'

    attr_accessor :folder_name
    attr_accessor :icon
    attr_accessor :url
    attr_accessor :inline_url
    attr_accessor :window
    attr_accessor :category
    attr_accessor :shown
    attr_accessor :position
    attr_accessor :needs_dependencies
    attr_accessor :disable_erb
    attr_accessor :import_map_items
    # The frontend runtime the tool was built against (FrontendRuntime)
    attr_accessor :runtime
    # tool-base only: the runtimes it serves ({ name => imports }) and the default
    attr_accessor :runtimes
    attr_accessor :default_runtime

    # NOTE: The following three class methods are used by the ModelController
    # and are reimplemented to enable various Model class methods to work
    # NOTE: scope is deprecated since 7.3.0 as tools always live in the DEFAULT scope, see TOOL_SCOPE
    def self.get(name:, scope: nil)
      super("#{TOOL_SCOPE}__#{PRIMARY_KEY}", name: name)
    end

    # NOTE: scope is deprecated since 7.3.0 as tools always live in the DEFAULT scope, see TOOL_SCOPE
    def self.names(scope: nil)
      array = []
      all().each do |name, _tool|
        array << name
      end
      array
    end

    # NOTE: scope is deprecated since 7.3.0 as tools always live in the DEFAULT scope, see TOOL_SCOPE
    def self.all(scope: nil)
      ordered_array = []
      tools = unordered_all()
      tools.each do |_name, tool|
        ordered_array << tool
      end
      ordered_array.sort! { |a, b| a['position'] <=> b['position'] }
      ordered_hash = {}
      ordered_array.each do |tool|
        ordered_hash[tool['name']] = tool
      end
      ordered_hash
    end

    # Tools only exist in the DEFAULT scope. Kept for backwards compatibility
    # with the ToolsController importmap endpoint.
    def self.all_scopes
      unordered_all()
    end

    # Called by the PluginModel to allow this class to validate it's top-level keyword: "TOOL"
    def self.handle_config(parser, keyword, parameters, plugin: nil, needs_dependencies: false, scope:)
      case keyword
      when 'TOOL'
        parser.verify_num_parameters(2, 2, "TOOL <Folder Name> <Name>")
        # NOTE: scope is intentionally ignored, see TOOL_SCOPE
        return self.new(folder_name: parameters[0], name: parameters[1], plugin: plugin, needs_dependencies: needs_dependencies, scope: TOOL_SCOPE)
      else
        raise ConfigParser::Error.new(parser, "Unknown keyword and parameters for Tool: #{keyword} #{parameters.join(" ")}")
      end
      return nil
    end

    # The ToolsTab.vue calls the ToolsController which uses this method to reorder the tools
    # Position is index in the list starting with 0 = first
    # NOTE: scope is deprecated since 7.3.0 as tools always live in the DEFAULT scope, see TOOL_SCOPE
    def self.set_position(name:, position:, scope: nil)
      tool_scope = TOOL_SCOPE
      moving = from_json(get(name: name, scope: tool_scope), scope: tool_scope)
      old_pos = moving.position
      new_pos = position
      direction = :down
      if (old_pos == new_pos)
        return # we're not doing anything
      elsif (new_pos > old_pos)
        direction = :up
      end

      # Go through all the tools and reorder
      all(scope: tool_scope).each do |_tool_name, tool|
        tool_model = from_json(tool, scope: tool_scope)
        # Update the requested model to the new position
        if tool_model.name == name
          tool_model.position = position
        elsif direction == :down
          if tool_model.position >= new_pos && tool_model.position < old_pos
            tool_model.position += 1
          end
        else # up
          if tool_model.position > old_pos && tool_model.position <= new_pos
            tool_model.position -= 1
          end
        end
        tool_model.update
      end
    end

    def initialize(
      name:,
      folder_name: nil,
      icon: 'astro:warning',
      url: nil,
      inline_url: nil,
      window: 'INLINE',
      category: nil,
      shown: true,
      position: nil,
      updated_at: nil,
      plugin: nil,
      needs_dependencies: false,
      disable_erb: nil,
      import_map_items: nil,
      runtime: nil,
      runtimes: nil,
      default_runtime: nil,
      scope: nil  # NOTE: deprecated since 7.3.0 as tools are always created in the DEFAULT scope, see TOOL_SCOPE
    )
      # Tools are always created in the DEFAULT scope regardless of the scope
      # the plugin is being installed into, see TOOL_SCOPE
      super("#{TOOL_SCOPE}__#{PRIMARY_KEY}", name: name, plugin: plugin, updated_at: updated_at, scope: TOOL_SCOPE)
      @folder_name = folder_name
      @icon = icon
      @url = url
      @inline_url = inline_url
      @window = window.to_s.upcase
      @category = category
      @shown = shown
      @position = position

      if @shown and @window == 'INLINE'
        @inline_url = 'main.js' unless @inline_url
        @url = "/tools/#{folder_name}" unless @url
      end
      @needs_dependencies = needs_dependencies
      @disable_erb = disable_erb
      @import_map_items = import_map_items
      @runtime = runtime
      @runtimes = runtimes
      @default_runtime = default_runtime
    end

    def create(update: false, force: false, queued: false)
      tools = self.class.all()

      # Make sure a tool with this folder_name doesn't already exist
      # NOTE: Tools are global (TOOL_SCOPE) so this check is across all scopes
      unless update
        if @folder_name
          tools.each do |_tool_name, tool|
            if tool['folder_name'] == @folder_name
              raise "Tool with folder_name #{@folder_name} already exists at create. Tools are global to the entire COSMOS installation and can only be installed once."
            end
          end
        end
      end

      # Autoset tool position
      unless @position
        _, tool = tools.max_by { |_tool_name, tool| tool['position'] }
        if tool
          @position = tool['position'] + 1
        else
          @position = 0
        end
      end

      if @url and !@url.start_with?('/') and @url !~ URI::RFC2396_PARSER.make_regexp
        raise "URL must be a full URL (http://domain.com/path) or a relative path (/path)"
      end

      super(update: update, force: force, queued: queued)
    end

    def as_json(*a)
      {
        'name' => @name,
        'folder_name' => @folder_name,
        'icon' => @icon,
        'url' => @url,
        'inline_url' => @inline_url,
        'window' => @window,
        'category' => @category,
        'shown' => @shown,
        'position' => @position,
        'updated_at' => @updated_at,
        'plugin' => @plugin,
        'needs_dependencies' => @needs_dependencies,
        'disable_erb' => @disable_erb,
        'import_map_items' => @import_map_items,
        'runtime' => @runtime,
        'runtimes' => @runtimes,
        'default_runtime' => @default_runtime,
      }
    end

    # Record the frontend runtime the tool was built against, and for
    # tool-base the runtimes it serves (see FrontendRuntime)
    def deploy_runtime(tool_path, validate_only)
      importmap = File.join(tool_path, 'js', 'importmap.json')
      if File.exist?(importmap)
        runtimes, default_runtime = FrontendRuntime.read_importmap(importmap)
        unless runtimes.empty?
          @runtimes = runtimes
          @default_runtime = default_runtime
        end
      elsif @window == 'INLINE' && File.exist?(File.join(tool_path, @inline_url || 'main.js'))
        # Only a tool that COSMOS loads as a module shares its libraries. One
        # with its own page, or a link, needs no runtime.
        @runtime = FrontendRuntime.read_supported(tool_path, "Tool #{@name}", FrontendRuntime.installed_tools(validate_only: validate_only))
      end
      update if !validate_only and (@runtime or @runtimes)
    end

    def handle_config(parser, keyword, parameters)
      case keyword
      when 'URL'
        parser.verify_num_parameters(1, 1, "URL <URL>")
        @url = parameters[0]
      when 'INLINE_URL'
        parser.verify_num_parameters(1, 1, "INLINE_URL <URL>")
        @inline_url = ConfigParser.handle_nil(parameters[0])
      when 'ICON'
        parser.verify_num_parameters(1, 1, "ICON <ICON Name>")
        @icon = parameters[0]
      when 'WINDOW'
        parser.verify_num_parameters(1, 1, "WINDOW <INLINE | IFRAME | SAME | NEW>")
        @window = parameters[0].to_s.upcase
        raise ConfigParser::Error.new(parser, "Invalid WINDOW setting: #{@window}") unless ['INLINE', 'IFRAME', 'SAME', 'NEW'].include?(@window)
      when 'CATEGORY'
        parser.verify_num_parameters(1, 1, "CATEGORY <Category Name>")
        @category = parameters[0].to_s
      when 'SHOWN'
        parser.verify_num_parameters(1, 1, "SHOWN <true/false>")
        @shown = ConfigParser.handle_true_false(parameters[0])
      when 'POSITION'
        parser.verify_num_parameters(1, 1, "POSITION <value>")
        @position = parameters[0].to_f
      when 'DISABLE_ERB'
        # 0 to unlimited parameters
        @disable_erb ||= []
        if parameters
          @disable_erb.concat(parameters)
        end
      when 'IMPORT_MAP_ITEM'
        parser.verify_num_parameters(2, 2, "IMPORT_MAP_ITEM <key> <value>")
        @import_map_items ||= []
        @import_map_items << [parameters[0], parameters[1]]
      else
        raise ConfigParser::Error.new(parser, "Unknown keyword and parameters for Tool: #{keyword} #{parameters.join(" ")}")
      end
      return nil
    end

    def deploy(gem_path, variables, validate_only: false)
      return unless @folder_name

      variables["tool_name"] = @name
      start_path = "/tools/#{@folder_name}/"
      deploy_runtime(gem_path + start_path, validate_only)
      # Sort files so dependencies are uploaded before dependents:
      # fonts first, then CSS, then index.html last (it triggers all other loads)
      filenames = Dir.glob(gem_path + start_path + "**/*")
      filenames.reject! { |f| f == '.' or f == '..' or File.directory?(f) }
      filenames.sort_by! do |filename|
        if filename.include?('/fonts/')
          [0, filename]
        elsif filename.include?('/css/')
          [1, filename]
        elsif File.basename(filename) == 'index.html'
          [3, filename]
        else
          [2, filename]
        end
      end
      filenames.each do |filename|
        key = filename.split(gem_path + '/tools/')[-1]
        extension = filename.split('.')[-1]
        content_type = Rack::Mime.mime_type(".#{extension}")

        # Load tool files
        data = File.read(filename, mode: "rb")
        # Built JS bundles are never ERB templates and can contain ERB-like
        # text (e.g. DOMPurify's /<%[\w\W]*|^[\w\W]*%>/g regex)
        erb_disabled = File.extname(filename) == '.js' || check_disable_erb(filename)
        unless erb_disabled
          data = ERB.new(data.comment_erb(), trim_mode: "-").result(binding.set_variables(variables)) if data.is_printable?
        end
        unless validate_only
          client = Bucket.getClient()
          cache_control = BucketUtilities.get_cache_control(filename)
          client.put_object(bucket: ENV['OPENC3_TOOLS_BUCKET'], content_type: content_type, cache_control: cache_control, key: key, body: data)
          ConfigTopic.write({ kind: 'created', type: 'tool', name: @folder_name, plugin: @plugin }, scope: @scope)
        end
      end
    end

    def undeploy
      if @folder_name and @folder_name.to_s.length > 0
        bucket = Bucket.getClient
        prefix = "#{@folder_name}/"
        objects = bucket.list_objects(bucket: ENV['OPENC3_TOOLS_BUCKET'], prefix: prefix)
        keys = objects.map(&:key)
        if keys.length > 0
          # Batch delete in chunks of 1000 (S3 limit)
          keys.each_slice(1000) do |key_batch|
            bucket.delete_objects(bucket: ENV['OPENC3_TOOLS_BUCKET'], keys: key_batch)
          end
          ConfigTopic.write({ kind: 'deleted', type: 'tool', name: @folder_name, plugin: @plugin }, scope: @scope)
        end
      end
    rescue Exception => e
      Logger.error("Error undeploying tool model #{@name} in scope #{@scope} due to #{e}")
    end

    ##################################################
    # The following methods are implementation details
    ##################################################

    # Returns the list of tools or the default OpenC3 tool set if no tools have been created
    # NOTE: scope is deprecated since 7.3.0 as tools always live in the DEFAULT scope, see TOOL_SCOPE
    def self.unordered_all(scope: nil)
      tools = Store.hgetall("#{TOOL_SCOPE}__#{PRIMARY_KEY}")
      tools.each do |key, value|
        tools[key] = JSON.parse(value, allow_nan: true, create_additions: true)
      end
      return tools
    end
  end
end
