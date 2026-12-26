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
# require 'openc3/models/scope_model' # Circular require
require 'openc3/utilities/bucket'
require 'openc3/utilities/bucket_utilities'
require 'openc3/utilities/frontend_runtime'
require 'openc3/models/tool_model'

module OpenC3
  class WidgetModel < Model
    PRIMARY_KEY = 'openc3_widgets'

    attr_accessor :name
    attr_accessor :full_name
    attr_accessor :filename
    attr_accessor :bucket_key
    attr_accessor :needs_dependencies
    attr_accessor :disable_erb
    # The frontend runtime the widget was built against (FrontendRuntime)
    attr_accessor :runtime

    # NOTE: The following three class methods are used by the ModelController
    # and are reimplemented to enable various Model class methods to work
    def self.get(name:, scope: nil)
      super("#{scope}__#{PRIMARY_KEY}", name: name)
    end

    def self.names(scope: nil)
      array = []
      all(scope: scope).each do |name, _widget|
        array << name
      end
      array
    end

    def self.all(scope: nil)
      tools = Store.hgetall("#{scope}__#{PRIMARY_KEY}")
      tools.each do |key, value|
        tools[key] = JSON.parse(value, allow_nan: true, create_additions: true)
      end
      return tools
    end

    def self.all_scopes
      result = {}
      scopes = OpenC3::ScopeModel.all
      scopes.each do |key, _scope|
        widgets = all(scope: key)
        result.merge!(widgets)
      end
      result
    end

    # Called by the PluginModel to allow this class to validate it's top-level keyword: "WIDGET"
    def self.handle_config(parser, keyword, parameters, plugin: nil, needs_dependencies: false, scope:)
      case keyword
      when 'WIDGET'
        parser.verify_num_parameters(1, 3, "WIDGET <Name> <Label> <Select Items (true/false)>")
        # Label is optional and if it doesn't exist nil is fine
        # Select Items is optional and if it doesn't exist nil is fine
        items = ConfigParser.handle_true_false_nil(parameters[2])
        return self.new(name: parameters[0], plugin: plugin, label: parameters[1], items: items, needs_dependencies: needs_dependencies, scope: scope)
      else
        raise ConfigParser::Error.new(parser, "Unknown keyword and parameters for Widget: #{keyword} #{parameters.join(" ")}")
      end
      return nil
    end

    def initialize(
      name:,
      updated_at: nil,
      plugin: nil,
      label: nil,
      items: false,
      needs_dependencies: false,
      disable_erb: nil,
      runtime: nil,
      scope:
    )
      super("#{scope}__#{PRIMARY_KEY}", name: name, plugin: plugin, updated_at: updated_at, scope: scope)
      @full_name = @name.capitalize + 'Widget'
      @filename = @full_name + '.js'
      @bucket_key = 'widgets/' + @full_name + '/' + @filename
      @label = label
      # Ensure items is a boolean because it could be nil
      @items = items ? true : false
      @needs_dependencies = needs_dependencies
      @disable_erb = disable_erb
      @runtime = runtime
    end

    def as_json(*a)
      {
        'name' => @name,
        'updated_at' => @updated_at,
        'plugin' => @plugin,
        'label' => @label,
        'items' => @items,
        'needs_dependencies' => @needs_dependencies,
        'disable_erb' => @disable_erb,
        'runtime' => @runtime,
      }
    end

    def handle_config(parser, keyword, parameters)
      case keyword
      when 'DISABLE_ERB'
        # 0 to unlimited parameters
        @disable_erb ||= []
        if parameters
          @disable_erb.concat(parameters)
        end
      else
        raise ConfigParser::Error.new(parser, "Unknown keyword and parameters for Widget: #{keyword} #{parameters.join(" ")}")
      end
    end

    def deploy(gem_path, variables, validate_only: false)
      filename = gem_path + "/tools/widgets/" + @full_name + '/' + @filename
      @runtime = FrontendRuntime.read_manifest(File.dirname(filename))
      FrontendRuntime.verify_served(@runtime, "Widget #{@name}", ToolModel.all)
      update if @runtime and !validate_only

      # Load widget file
      data = File.read(filename, mode: "rb")
      # Built JS bundles are never ERB templates and can contain ERB-like
      # text (e.g. DOMPurify's /<%[\w\W]*|^[\w\W]*%>/g regex)
      erb_disabled = File.extname(filename) == '.js' || check_disable_erb(filename)
      unless erb_disabled
        OpenC3.set_working_dir(File.dirname(filename)) do
          data = ERB.new(data.comment_erb(), trim_mode: "-").result(binding.set_variables(variables)) if data.is_printable?
        end
      end
      unless validate_only
        cache_control = BucketUtilities.get_cache_control(@filename)
        # TODO: support widgets that aren't just a single js file (and its associated map file)
        bucket = Bucket.getClient()
        bucket.put_object(bucket: ENV['OPENC3_TOOLS_BUCKET'], content_type: 'application/javascript', cache_control: cache_control, key: @bucket_key, body: data)
        data = File.read(filename + '.map', mode: "rb")
        bucket.put_object(bucket: ENV['OPENC3_TOOLS_BUCKET'], content_type: 'application/json', cache_control: cache_control, key: @bucket_key + '.map', body: data)
      end
    end

    def undeploy
      bucket = Bucket.getClient()
      bucket.delete_object(bucket: ENV['OPENC3_TOOLS_BUCKET'], key: @bucket_key)
      bucket.delete_object(bucket: ENV['OPENC3_TOOLS_BUCKET'], key: @bucket_key + '.map')
    rescue Exception => e
      Logger.error("Error undeploying widget model #{@name} in scope #{@scope} due to #{e}")
    end
  end
end
