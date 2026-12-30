# encoding: utf-8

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

require 'rubygems'
require 'rubygems/package'
require 'openc3'
require 'openc3/utilities/bucket'
require 'openc3/utilities/python_venv'
require 'openc3/utilities/python_wheel_bundle'
require 'openc3/utilities/store'
require 'openc3/config/config_parser'
require 'openc3/models/model'
require 'openc3/models/scope_model'
require 'openc3/models/gem_model'
require 'openc3/models/target_model'
require 'openc3/models/interface_model'
require 'openc3/models/router_model'
require 'openc3/models/script_engine_model'
require 'openc3/models/tool_model'
require 'openc3/models/widget_model'
require 'openc3/models/panel_model'
require 'openc3/models/ontology_model'
require 'openc3/models/microservice_model'
require 'openc3/models/microservice_group'
require 'openc3/api/api'
require 'openc3/utilities/pypi_url'
require 'tmpdir'
require 'tempfile'
require 'fileutils'
require 'open3'
require 'securerandom'

module OpenC3
  class EmptyGemFileError < StandardError; end

  # Represents a OpenC3 plugin that can consist of targets, interfaces, routers
  # microservices and tools. The PluginModel installs all these pieces as well
  # as destroys them all when the plugin is removed.
  class PluginModel < Model
    extend Api

    PRIMARY_KEY = 'openc3_plugins'
    # Reserved VARIABLE names. See local_mode.rb: update_local_plugin()
    RESERVED_VARIABLE_NAMES = ['target_name', 'microservice_name', 'scope']
    # Variable defined by VARIABLE_BRIDGE holding the selected bridge
    BRIDGE_VARIABLE_NAME = 'bridge_name'
    # ${name} in a VARIABLE_DISCOVERY parameter is replaced by the value of variable name
    DISCOVERY_REFERENCE = /\$\{(\w+)\}/
    # Input types of VARIABLE_TYPE in the plugin dialog
    VARIABLE_TYPES = ['TEXT', 'BOOLEAN', 'INTEGER', 'NUMBER', 'PASSWORD', 'JSON', 'SECRET', 'TARGET_NAME']
    # Type of a variable defined by VARIABLE_FILE, whose value is an uploaded file
    FILE_VARIABLE_TYPE = 'FILE'
    # Bucket folder (under the scope) of the files uploaded for VARIABLE_FILE
    UPLOADS_PATH = 'plugin_uploads'
    # The value of a VARIABLE_FILE variable: the upload's id and file name
    UPLOAD_VALUE = %r{\A(\h{8}-\h{4}-\h{4}-\h{4}-\h{12})/([^/\\]+)\z}
    # A file extension a VARIABLE_FILE accepts, e.g. .csv or .tar.gz
    FILE_EXTENSION = /\A\.\w[\w.-]*\z/
    # Keywords that run a script in the plugin before or after it is installed
    INSTALL_SCRIPT_KEYWORDS = ['PRE_INSTALL_SCRIPT', 'POST_INSTALL_SCRIPT']
    # Seconds an install script can run before the install fails
    INSTALL_SCRIPT_TIMEOUT_S = 600
    # Seconds the plugin dialog's validation can run before it's reported as
    # not finishing (it can run PRE_INSTALL_SCRIPTs)
    VALIDATE_TIMEOUT_S = 120
    # Seconds to wait for a preview of plugin.txt (under the frontend's 60s request timeout)
    PREVIEW_TIMEOUT_S = 30
    PLUGIN_TXT = 'plugin.txt'
    # Seconds modified_diff waits for its child process. Kept under the
    # frontend's 60s request timeout so the user sees this error, not a
    # generic timeout.
    MODIFIED_DIFF_TIMEOUT = 50
    # Most bytes of the modifieddiff child's output read back into an error
    MODIFIED_DIFF_OUTPUT_LIMIT = 2048

    attr_accessor :variables
    attr_accessor :plugin_txt_lines
    attr_accessor :plugin_text
    attr_accessor :minimum_cosmos_version
    attr_accessor :needs_dependencies
    # The plugin's requirements.txt as installed, which bridges send to the host
    # (openc3-cosmos-app) to provision bridged interfaces
    attr_accessor :python_requirements
    # The plugin's pyproject.toml as installed, sent to the host like
    # python_requirements
    attr_accessor :python_pyproject
    attr_accessor :store_plugin_id
    attr_accessor :store_version_id
    attr_accessor :title
    attr_accessor :description
    attr_accessor :licenses
    attr_accessor :homepage
    attr_accessor :repository
    attr_accessor :keywords
    attr_accessor :img_path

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

    # Called by the PluginsController to parse the plugin variables
    # Doesn't actually create the plugin during the phase
    def self.install_phase1(gem_file_path, existing_variables: nil, existing_plugin_txt_lines: nil, store_plugin_id: nil, store_version_id: nil, process_existing: false, scope:, validate_only: false)
      gem_name = File.basename(gem_file_path).split("__")[0]

      temp_dir = Dir.mktmpdir
      tf = nil
      begin
        if File.exist?(gem_file_path)
          if File.zero?(gem_file_path)
            raise EmptyGemFileError, "Gem file is empty: #{gem_file_path}"
          end

          # Load gem to internal gem server
          OpenC3::GemModel.put(gem_file_path, gem_install: false, scope: scope) unless validate_only
        else
          gem_file_path = OpenC3::GemModel.get(gem_name)
        end

        # Extract gem and process plugin.txt to determine what VARIABLEs need to be filled in
        pkg = Gem::Package.new(gem_file_path)

        minimum_cosmos_version = pkg.spec.metadata['openc3_cosmos_minimum_version']

        if existing_plugin_txt_lines and process_existing
          # This is only used in openc3cli load when everything is known
          plugin_txt_lines = existing_plugin_txt_lines
          file_data = existing_plugin_txt_lines.join("\n")
          tf = Tempfile.new(PLUGIN_TXT)
          tf.write(file_data)
          tf.close
          plugin_txt_path = tf.path
        else
          # Otherwise we always process the new and return both
          pkg.extract_files(temp_dir)
          plugin_txt_path = File.join(temp_dir, PLUGIN_TXT)
          plugin_text = File.read(plugin_txt_path)
          plugin_txt_lines = []
          plugin_text.each_line do |line|
            plugin_txt_lines << line.chomp
          end
        end

        parser = OpenC3::ConfigParser.new("https://openc3.com")

        # Phase 1 Gather Variables
        variables = {}
        current_variable_name = nil
        plugin_text_blocks = []
        plugin_text_lines = nil # Non-nil while inside PLUGIN_TEXT_START / PLUGIN_TEXT_END
        variable_text_lines = nil # Non-nil while inside VARIABLE_TEXT_START / VARIABLE_TEXT_END
        # Yield non-keyword lines so blank lines and markdown headers (# lines) are captured in PLUGIN_TEXT
        parser.parse_file(plugin_txt_path,
                          true,
                          true,
                          false) do |keyword, params|
          if plugin_text_lines
            if keyword == 'PLUGIN_TEXT_END'
              parser.set_preserve_lines(false)
              plugin_text_blocks << plugin_text_lines
              plugin_text_lines = nil
            else
              plugin_text_lines << parser.line
            end
            next
          end
          if variable_text_lines
            if keyword == 'VARIABLE_TEXT_END'
              parser.set_preserve_lines(false)
              # Shown below the PLUGIN_TEXT when the VARIABLE_STATE is selected
              option = variables[current_variable_name]['options'][-1]
              option['markdown'] = [option['markdown'], unindent_lines(variable_text_lines)].compact.join("\n\n")
              variable_text_lines = nil
            else
              variable_text_lines << parser.line
            end
            next
          end

          case keyword
          when 'PLUGIN_TEXT_START'
            parser.verify_num_parameters(0, 0, keyword)
            # Preserve the raw lines (no stripping, quote or continuation processing) until PLUGIN_TEXT_END
            parser.set_preserve_lines(true)
            plugin_text_lines = []
          when 'PLUGIN_TEXT_END'
            raise "PLUGIN_TEXT_END must follow a PLUGIN_TEXT_START"
          when 'VARIABLE_TEXT_START'
            parser.verify_num_parameters(0, 0, keyword)
            unless current_variable_name and variables[current_variable_name]['options']
              raise "VARIABLE_TEXT_START must follow a VARIABLE_STATE definition"
            end
            parser.set_preserve_lines(true)
            variable_text_lines = []
          when 'VARIABLE_TEXT_END'
            raise "VARIABLE_TEXT_END must follow a VARIABLE_TEXT_START"
          when 'VARIABLE', 'VARIABLE_BRIDGE'
            if keyword == 'VARIABLE'
              usage = "#{keyword} <Variable Name> <Default Value>"
              parser.verify_num_parameters(2, nil, usage)
              variable_name = params[0]
              if RESERVED_VARIABLE_NAMES.include?(variable_name)
                raise "VARIABLE name '#{variable_name}' is reserved"
              end
              value = params[1..-1].join(" ")
            else
              usage = "#{keyword} <Default Bridge Name (optional)>"
              parser.verify_num_parameters(0, 1, usage)
              variable_name = BRIDGE_VARIABLE_NAME
              value = (params[0] || 'DEFAULT').upcase
            end
            if variables[variable_name] and (keyword == 'VARIABLE_BRIDGE' or variables[variable_name]['bridge'])
              raise "VARIABLE '#{BRIDGE_VARIABLE_NAME}' is defined by VARIABLE_BRIDGE and cannot be redefined"
            end
            variables[variable_name] = { 'value' => value }
            # Selected from the available bridges in the plugin dialog
            variables[variable_name]['bridge'] = true if keyword == 'VARIABLE_BRIDGE'
            current_variable_name = variable_name
            if existing_variables && existing_variables.key?(variable_name)
              existing = existing_variables[variable_name]
              # Handle both old format (string) and new format (hash)
              if existing.is_a?(Hash)
                variables[variable_name]['value'] = existing['value']
              else
                variables[variable_name]['value'] = existing
              end
            end
          when 'VARIABLE_FILE'
            usage = "#{keyword} <Variable Name> <Destination Path> <File Extensions (optional)> ..."
            parser.verify_num_parameters(2, nil, usage)
            variable_name = params[0]
            if RESERVED_VARIABLE_NAMES.include?(variable_name) or variable_name == BRIDGE_VARIABLE_NAME
              raise "VARIABLE name '#{variable_name}' is reserved"
            end
            file_path = params[1]
            unless safe_relative_path?(file_path)
              raise "VARIABLE_FILE destination '#{file_path}' must be a path inside the plugin"
            end
            # The value is the uploaded file (blank until one is uploaded),
            # which phase 2 copies to file_path in the plugin
            variables[variable_name] = { 'value' => '', 'type' => FILE_VARIABLE_TYPE, 'file_path' => file_path }
            # The file extensions the upload must have, if any (with a leading
            # dot and lowercase, so .CSV, CSV and csv are all .csv)
            extensions = params[2..].map do |extension|
              extension = extension.strip.downcase
              extension = ".#{extension}" unless extension.start_with?('.')
              raise "VARIABLE_FILE extension '#{extension}' is not a valid file extension" unless extension.match?(FILE_EXTENSION)
              extension
            end.uniq
            variables[variable_name]['extensions'] = extensions unless extensions.empty?
            current_variable_name = variable_name
            if existing_variables && existing_variables.key?(variable_name)
              existing = existing_variables[variable_name]
              existing = existing['value'] if existing.is_a?(Hash)
              variables[variable_name]['value'] = existing.to_s if existing.to_s.match?(UPLOAD_VALUE)
            end
          when 'VARIABLE_DESCRIPTION'
            usage = "#{keyword} <Description>"
            parser.verify_num_parameters(1, 1, usage)
            unless current_variable_name
              raise "VARIABLE_DESCRIPTION must follow a VARIABLE definition"
            end
            variables[current_variable_name]['description'] = params[0]
          when 'VARIABLE_LABEL'
            usage = "#{keyword} <Label>"
            parser.verify_num_parameters(1, 1, usage)
            unless current_variable_name
              raise "VARIABLE_LABEL must follow a VARIABLE definition"
            end
            # Shown in the plugin dialog instead of the variable name
            variables[current_variable_name]['label'] = params[0]
          when 'VARIABLE_TYPE'
            usage = "#{keyword} <#{VARIABLE_TYPES.join(' | ')}>"
            parser.verify_num_parameters(1, 1, usage)
            unless current_variable_name
              raise "VARIABLE_TYPE must follow a VARIABLE definition"
            end
            type = params[0].upcase
            if variables[current_variable_name]['type'] == FILE_VARIABLE_TYPE
              raise "VARIABLE_TYPE cannot be used with a VARIABLE_FILE"
            end
            unless VARIABLE_TYPES.include?(type)
              raise "VARIABLE_TYPE must be one of #{VARIABLE_TYPES.join(', ')} but got '#{params[0]}'"
            end
            variables[current_variable_name]['type'] = type
          when 'VARIABLE_GROUP'
            usage = "#{keyword} <Group Name>"
            parser.verify_num_parameters(1, 1, usage)
            unless current_variable_name
              raise "VARIABLE_GROUP must follow a VARIABLE definition"
            end
            # Shown in a titled section of the plugin dialog
            variables[current_variable_name]['group'] = params[0]
          when 'VARIABLE_REQUIRED'
            parser.verify_num_parameters(0, 0, keyword)
            unless current_variable_name
              raise "VARIABLE_REQUIRED must follow a VARIABLE definition"
            end
            # The plugin dialog won't install while it is shown and blank
            variables[current_variable_name]['required'] = true
          when 'VARIABLE_PATTERN'
            usage = "#{keyword} <Regular Expression> <Error Message (optional)>"
            parser.verify_num_parameters(1, 2, usage)
            unless current_variable_name
              raise "VARIABLE_PATTERN must follow a VARIABLE definition"
            end
            begin
              Regexp.new(params[0])
            rescue RegexpError => e
              raise "VARIABLE_PATTERN '#{params[0]}' is not a valid regular expression: #{e.message}"
            end
            # Matched against the whole value of a non-blank variable in the plugin dialog
            variables[current_variable_name]['pattern'] = params[0]
            variables[current_variable_name]['pattern_message'] = params[1] if params[1]
          when 'VARIABLE_HIDDEN'
            parser.verify_num_parameters(0, 0, keyword)
            unless current_variable_name
              raise "VARIABLE_HIDDEN must follow a VARIABLE definition"
            end
            # Never shown in the plugin dialog. Its value comes from VARIABLE_STATE_SET or
            # VARIABLE_DISCOVERY_SET for use in ERB and VARIABLE_DISCOVERY parameters.
            variables[current_variable_name]['hidden'] = true
          when 'VARIABLE_ADVANCED'
            parser.verify_num_parameters(0, 0, keyword)
            unless current_variable_name
              raise "VARIABLE_ADVANCED must follow a VARIABLE definition"
            end
            # Shown in a collapsed section of the plugin dialog
            variables[current_variable_name]['advanced'] = true
          when 'VARIABLE_MULTIPLE'
            parser.verify_num_parameters(0, 0, keyword)
            unless current_variable_name
              raise "VARIABLE_MULTIPLE must follow a VARIABLE definition"
            end
            # Any number of its VARIABLE_STATEs can be selected, and ERB gets
            # their values as an Array. Checked once the variable is complete.
            variables[current_variable_name]['multiple'] = true
          when 'VARIABLE_STATE'
            usage = "#{keyword} <Display Text> <Value>"
            parser.verify_num_parameters(1, 2, usage)
            unless current_variable_name
              raise "VARIABLE_STATE must follow a VARIABLE definition"
            end
            variables[current_variable_name]['options'] ||= []
            option = { 'value' => params[1] || params[0], 'text' => params[0] }
            variables[current_variable_name]['options'] << option
          when 'VARIABLE_DISCOVERY'
            usage = "#{keyword} <Discovery Class Filename or Module> <Discovery Parameters (optional)> ..."
            parser.verify_num_parameters(1, nil, usage)
            unless current_variable_name
              raise "VARIABLE_DISCOVERY must follow a VARIABLE definition"
            end
            # Either a filename (openc3/discovery/hid_discovery.py) or a module (openc3.discovery.hid_discovery)
            unless params[0].end_with?('.py') or params[0] =~ /\A[A-Za-z_]\w*(\.[A-Za-z_]\w*)*\z/
              raise "VARIABLE_DISCOVERY requires a Python discovery class filename (.py) or module name but got '#{params[0]}'"
            end
            # A variable can have multiple discoveries whose results are combined.
            # Each is the discovery class followed by the parameters passed to it.
            variables[current_variable_name]['discovery'] ||= []
            variables[current_variable_name]['discovery'] << { 'discovery' => params }
          when 'VARIABLE_DISCOVERY_SET'
            usage = "#{keyword} <Variable Name> <Value>"
            parser.verify_num_parameters(2, nil, usage)
            discoveries = variables[current_variable_name]['discovery'] if current_variable_name
            unless discoveries
              raise "#{keyword} must follow a VARIABLE_DISCOVERY definition"
            end
            # Applied when the user selects a value found by this discovery
            discoveries[-1]['set'] ||= {}
            discoveries[-1]['set'][params[0]] = params[1..-1].join(" ")
          when 'VARIABLE_STATE_SHOW'
            usage = "#{keyword} <Variable Name> <Variable Name (optional)> ..."
            parser.verify_num_parameters(1, nil, usage)
            options = variables[current_variable_name]['options'] if current_variable_name
            unless options
              raise "#{keyword} must follow a VARIABLE_STATE definition"
            end
            options[-1]['show'] ||= []
            # Duplicates are removed once parsing is done, as removing them per line is quadratic
            options[-1]['show'].concat(params)
          when 'VARIABLE_STATE_DESCRIPTION', 'VARIABLE_STATE_ICON'
            usage = keyword == 'VARIABLE_STATE_ICON' ? "#{keyword} <Icon Name>" : "#{keyword} <Description>"
            parser.verify_num_parameters(1, 1, usage)
            options = variables[current_variable_name]['options'] if current_variable_name
            unless options
              raise "#{keyword} must follow a VARIABLE_STATE definition"
            end
            if keyword == 'VARIABLE_STATE_ICON'
              # Material Design Icons like mdi-cloud, or another icon set's prefix:name
              unless params[0] =~ /\A[\w:-]+\z/
                raise "VARIABLE_STATE_ICON '#{params[0]}' is not a valid icon name like mdi-cloud"
              end
              options[-1]['icon'] = params[0]
            else
              # Shown below the state's text in the plugin dialog dropdown
              options[-1]['description'] = params[0]
            end
          when 'VARIABLE_STATE_REQUIRED'
            usage = "#{keyword} <Variable Name> <Variable Name (optional)> ..."
            parser.verify_num_parameters(1, nil, usage)
            options = variables[current_variable_name]['options'] if current_variable_name
            unless options
              raise "#{keyword} must follow a VARIABLE_STATE definition"
            end
            # Required in the plugin dialog while the state is selected
            options[-1]['required'] ||= []
            options[-1]['required'].concat(params)
          when 'VARIABLE_STATE_SET'
            usage = "#{keyword} <Variable Name> <Value>"
            parser.verify_num_parameters(2, nil, usage)
            options = variables[current_variable_name]['options'] if current_variable_name
            unless options
              raise "#{keyword} must follow a VARIABLE_STATE definition"
            end
            options[-1]['set'] ||= {}
            options[-1]['set'][params[0]] = params[1..-1].join(" ")
          end
        end

        raise "PLUGIN_TEXT_START without a matching PLUGIN_TEXT_END" if plugin_text_lines
        raise "VARIABLE_TEXT_START without a matching VARIABLE_TEXT_END" if variable_text_lines
        plugin_markdown = plugin_text_blocks.empty? ? nil : plugin_text_blocks.map { |lines| unindent_lines(lines) }.join("\n\n")

        # Variables can be defined after the VARIABLE_STATE_SHOW / SET and VARIABLE_DISCOVERY_SET
        # that reference them so validate the references once all variables are known
        variables.each do |variable_name, variable|
          references = []
          Array(variable['options']).each do |option|
            option['show']&.uniq!
            option['required']&.uniq!
            (Array(option['show']) + Array(option['required']) + Array(option['set']&.keys)).each do |target_name|
              references << [target_name, "state '#{option['text']}'"]
            end
          end
          Array(variable['discovery']).each do |discovery|
            source = "discovery '#{discovery['discovery'].join(' ')}'"
            Array(discovery['set']&.keys).each do |target_name|
              references << [target_name, source]
            end
            # Discovery parameters can use the value of another variable as ${name}
            discovery['discovery'][1..].each do |param|
              param.scan(DISCOVERY_REFERENCE).flatten.each do |target_name|
                references << [target_name, source]
              end
            end
          end
          references.each do |target_name, source|
            if target_name == variable_name
              raise "VARIABLE '#{variable_name}' #{source} cannot reference itself"
            end
            unless variables.key?(target_name)
              raise "VARIABLE '#{variable_name}' #{source} references undefined VARIABLE '#{target_name}'"
            end
            if variables[target_name]['multiple'] and source.start_with?('discovery') and discovery_reference?(variable, target_name)
              raise "VARIABLE '#{variable_name}' #{source} cannot use VARIABLE_MULTIPLE variable '#{target_name}' as a parameter"
            end
          end
        end

        variables.each do |variable_name, variable|
          existing = (existing_variables and existing_variables.key?(variable_name))
          unless variable['multiple']
            # No longer VARIABLE_MULTIPLE since the existing install
            variable['value'] = variable['value'].join(',') if variable['value'].is_a?(Array)
            next
          end
          # The plugin.txt default must be states, but an existing install's
          # values that an upgrade removed from the states are dropped
          validate_multiple(variable_name, variable, check_default: !existing)
          variable['value'] = multiple_values(variable['value']) & variable['options'].map { |option| option['value'] }
        end

        # Apply the VARIABLE_STATE_SET values of each initially selected state (in file order so
        # a set can select the state of a later variable). Values from an existing install win,
        # except for hidden variables which always follow the state (they can't be edited).
        # The state values are a Set since many states can set the same VARIABLE_MULTIPLE.
        state_values = Hash.new { |hash, name| hash[name] = variables[name]['options'].to_set { |option| option['value'] } }
        variables.each do |_variable_name, variable|
          selected_options(variable).each do |selected|
            Hash(selected['set']).each do |target_name, value|
              next if existing_variables and existing_variables.key?(target_name) and not variables[target_name]['hidden']
              target = variables[target_name]
              target['value'] = target['multiple'] ? multiple_values(value).select { |state| state_values[target_name].include?(state) } : value
            end
          end
        end

        # A new install's TARGET_NAME variables default to a target name that
        # isn't taken, so installing a plugin again doesn't collide with the
        # targets of the first install. Existing installs keep their names.
        taken = nil
        variables.each do |variable_name, variable|
          next unless variable['type'] == 'TARGET_NAME'
          next if existing_variables and existing_variables.key?(variable_name)
          taken ||= Set.new(TargetModel.names(scope: scope))
          variable['value'] = available_target_name(variable['value'], taken)
          taken << variable['value'].upcase
        end

        store_plugin_id = Integer(store_plugin_id) if store_plugin_id
        store_version_id = Integer(store_version_id) if store_version_id
        model = PluginModel.new(name: gem_name, variables: variables, plugin_txt_lines: plugin_txt_lines, plugin_text: plugin_markdown, store_plugin_id: store_plugin_id, store_version_id: store_version_id, minimum_cosmos_version: minimum_cosmos_version, scope: scope)
        result = model.as_json()
        result['existing_plugin_txt_lines'] = existing_plugin_txt_lines if existing_plugin_txt_lines and not process_existing and existing_plugin_txt_lines != result['plugin_txt_lines']
        return result
      ensure
        FileUtils.remove_entry_secure(temp_dir, true)
        tf.unlink if tf
      end
    end

    # Extract simple key-value pairs for ERB substitution
    # Variables can be either new format (hash with 'value' key) or old format (string)
    def self.erb_variables(plugin_hash, scope:)
      erb_variables = {}
      (plugin_hash['variables'] || {}).each do |name, var|
        erb_variables[name] = var.is_a?(Hash) ? var['value'] : var
        # A VARIABLE_MULTIPLE is the Array of the selected state values
        erb_variables[name] = multiple_values(var['value']) if var.is_a?(Hash) and var['multiple']
        # A VARIABLE_FILE is the path its file is copied to in the plugin, or
        # blank without a file
        if var.is_a?(Hash) and var['type'] == FILE_VARIABLE_TYPE
          erb_variables[name] = var['value'].to_s.match?(UPLOAD_VALUE) ? var['file_path'] : ''
        end
      end
      erb_variables['scope'] = scope
      erb_variables
    end

    # Renders ERB in a plugin's Python dependency file (requirements.txt or
    # pyproject.toml) in place using the plugin variables. The ERB filename is
    # set so templates can locate files next to it with File.dirname(__FILE__).
    def self.render_python_dependency_erb(path, erb_variables)
      data = File.read(path).force_encoding("UTF-8")
      return unless data.include?('<%')
      erb = ERB.new(data.comment_erb(), trim_mode: "-")
      erb.filename = path
      File.write(path, erb.result(binding.set_variables(erb_variables)))
    end

    # Called by the PluginsController to create the plugin
    # Because this uses ERB it must be run in a separate process from the API to
    # prevent corruption and single require problems in the current process.
    # This also applies to validate_only and diff_only: both still render ERB
    # and load the plugin's classes. Use modified_diff from the API.
    # diff_only: dry run that renders the plugin's target files and returns the
    # list of modified files ("TARGET/path") whose live content differs from
    # what this plugin would deploy — used to warn before an upgrade which user
    # modifications it would supersede. Implies validate_only (no side effects).
    def self.install_phase2(plugin_hash, scope:, gem_file_path: nil, validate_only: false, diff_only: false)
      # diff_only implies a dry run; derive a local flag instead of mutating
      # the validate_only parameter.
      dry_run = validate_only || diff_only
      # Register plugin to aid in uninstall if install fails
      plugin_hash.delete("existing_plugin_txt_lines")
      # Version History upgrade hints (threaded from the admin install through
      # update_plugin). Extracted before the splat below because PluginModel
      # has no such attributes. version_history_files lists modified files the
      # user chose to take from the plugin; username attributes the upgrade.
      upgrade_username = plugin_hash.delete("username")
      upgrade_version_files = plugin_hash.delete("version_history_files")
      plugin_model = PluginModel.new(**(plugin_hash.transform_keys(&:to_sym)), scope: scope)
      plugin_model.create unless dry_run

      temp_dir = Dir.mktmpdir
      begin
        tf = nil

        # Get the gem from local gem server if it hasn't been passed
        if gem_file_path.nil?
          gem_name = plugin_hash['name'].split("__")[0]
          gem_file_path = OpenC3::GemModel.get(gem_name)
        else
          gem_name = File.basename(gem_file_path)
        end

        # Attempt to remove all older versions of this same plugin before install to prevent version conflicts
        # Especially on downgrades
        # Leave the same version if it already exists
        # Skipped for dry_run/diff_only: a dry run must not mutate gems.
        OpenC3::GemModel.destroy_all_other_versions(File.basename(gem_file_path)) unless dry_run

        # Actually install the gem now (slow)
        OpenC3::GemModel.install(gem_file_path, scope: scope) unless dry_run

        # Extract gem contents
        gem_path = File.join(temp_dir, "gem")
        FileUtils.mkdir_p(gem_path)
        pkg = Gem::Package.new(gem_file_path)
        pkg.extract_files(gem_path)
        # Screens are found without regard to case so any case works, but
        # lowercase screen filenames and subdirectories are recommended
        Dir[File.join(gem_path, '**/screens/**/*.txt')].each do |filename|
          screen_name = filename.delete_prefix(gem_path).split('/screens/', 2)[1]
          if screen_name != screen_name.downcase
            Logger.warn("Screen #{screen_name} is not lowercase. Lowercase screen filenames and subdirectories are recommended.", scope: scope)
          end
        end

        # Files uploaded for VARIABLE_FILE go where the plugin expects them
        # before anything reads the plugin's files
        copy_uploads(plugin_hash, gem_path, scope: scope)

        plugin_model.minimum_cosmos_version = pkg.spec.metadata['openc3_cosmos_minimum_version']

        # Process OpenC3 Store metadata
        plugin_model.title = pkg.spec.metadata['openc3_store_title'] || pkg.spec.summary.strip
        plugin_model.description = pkg.spec.metadata['openc3_store_description'] || pkg.spec.description.strip
        plugin_model.licenses = pkg.spec.licenses
        plugin_model.homepage = pkg.spec.homepage
        plugin_model.repository = pkg.spec.metadata['source_code_uri'] # this key because it's in the official gemspec examples
        plugin_model.keywords = pkg.spec.metadata['openc3_store_keywords']&.split(/, ?/)
        # Resolve the plugin's store image path. The gemspec generated by
        # `cli generate plugin` sets `openc3_store_image` to `public/store_img.png`
        # but does not create that file, so we must verify existence regardless
        # of whether the path came from metadata or the default — otherwise the
        # frontend hits a 500 when fetching the missing file.
        img_path = pkg.spec.metadata['openc3_store_image'] || 'public/store_img.png'
        img_path = nil unless File.exist?(File.join(gem_path, img_path))
        package_name = "#{pkg.spec.name}-#{pkg.spec.version}"
        # Build the upgrade context once the gem version is known; TargetModel
        # deploys use it either to collect a modified-file diff (diff_only) or
        # to version modified files taken from the plugin.
        upgrade_context = nil
        if diff_only
          upgrade_context = { diff_collector: [] }
        elsif upgrade_version_files && !upgrade_version_files.empty?
          upgrade_context = { username: upgrade_username,
                              plugin: "#{pkg.spec.name} #{pkg.spec.version}",
                              version_files: upgrade_version_files }
        end
        plugin_model.img_path = File.join('gems', package_name, img_path) if img_path # convert this filesystem path to volumes mount path
        plugin_model.update() unless dry_run

        needs_dependencies = pkg.spec.runtime_dependencies.length > 0
        needs_dependencies = true if Dir.exist?(File.join(gem_path, 'lib'))

        # Handle python dependencies (pyproject.toml or requirements.txt)
        pyproject_path = File.join(gem_path, 'pyproject.toml')
        requirements_path = File.join(gem_path, 'requirements.txt')
        # Dependency files may use ERB so plugin variables can select dependencies
        [pyproject_path, requirements_path].each do |path|
          render_python_dependency_erb(path, self.erb_variables(plugin_hash, scope: scope)) if File.exist?(path)
        end

        # Stored as rendered (installs of one gem can render them differently)
        # for bridges to provision the host
        if File.exist?(requirements_path) || File.exist?(pyproject_path)
          plugin_model.python_requirements = File.read(requirements_path) if File.exist?(requirements_path)
          plugin_model.python_pyproject = File.read(pyproject_path) if File.exist?(pyproject_path)
          plugin_model.update unless dry_run
        end

        if File.exist?(pyproject_path) || File.exist?(requirements_path)
          # Checked even on a dry run so `cli validate` catches a gem that
          # asks for an offline install but was built without its wheels.
          offline_wheels = PythonWheelBundle.offline_wheels_dir(gem_path)
          pypi_url = resolve_pypi_url(scope: scope)
          # Skipped for any dry run: diff_only runs during an HTTP request, so
          # a slow or unreachable PyPI would time it out, and it must not mutate
          # the plugin venv.
          unless dry_run
            pypi_args = build_pypi_args(pypi_url)

            # Install Python dependencies into an isolated per-plugin venv. Each
            # plugin gets its own venv at /gems/plugin_venvs/<name>/.venv so that
            # plugins with conflicting Python dependency versions don't interfere.
            # If OPENC3_USE_UV is 'false' or the install fails, fall back to the
            # shared pipinstall, which installs into PYTHONUSERBASE (the legacy
            # shared environment). There is no check for uv on PATH: every image
            # ships it, and pipinstall runs uv as well.
            uv_enabled = ENV['OPENC3_USE_UV'] != 'false'
            if offline_wheels && !uv_enabled
              # Bundled wheels are only installed by uvinstall. pipinstall would
              # ignore them and resolve against an index the deployment lacks.
              Logger.error "Plugin #{plugin_model.name} sets [tool.openc3] offline_install, which needs uv to install its bundled wheels, but OPENC3_USE_UV is 'false'. Plugin Python microservices may not function correctly."
            elsif uv_enabled
              plugin_venv_name = PythonVenv.venv_name(scope: scope, plugin_name: plugin_model.name)
              Logger.info "Installing python packages into per-plugin venv '#{plugin_venv_name}' with pypi_url=#{pypi_url}"
              uv_args = [plugin_venv_name, gem_path] + pypi_args
              output, status = Open3.capture2e(*uvinstall_command(offline_wheels), *uv_args)
              puts output
              # A plugin that declares openc3 itself would shadow the system
              # library once its site-packages goes on PYTHONPATH, so drop it
              # here rather than let the wrong client reach a running script.
              # If it can't be dropped, the venv is not used and the install
              # falls back like a failed uvinstall.
              if status.success? && PythonVenv.purge_plugin_venv(plugin_venv_name)
                Logger.info "Installed python packages into per-plugin venv '#{plugin_venv_name}'"
              elsif offline_wheels
                # The shared pipinstall resolves against an index, which an
                # offline_install deployment does not have, so it would only
                # stall on timeouts. uvinstall's output above names the
                # missing or incompatible package.
                Logger.error "Plugin #{plugin_model.name} could not install its Python dependencies from its bundled wheels. Plugin Python microservices may not function correctly."
              else
                Logger.warn "UV per-plugin install failed, falling back to shared pipinstall"
                uv_enabled = false
              end
            end

            unless uv_enabled || offline_wheels
              pip_args = pypi_args.dup
              if File.exist?(pyproject_path)
                Logger.info "Installing python packages from pyproject.toml with pypi_url=#{pypi_url}"
                pip_args << gem_path
              else
                Logger.info "Installing python packages from requirements.txt with pypi_url=#{pypi_url}"
                pip_args += ["-r", requirements_path]
              end
              # Capture output and check exit code so failures surface as a warning
              # rather than silently succeeding. pipinstall is non-fatal: the plugin
              # continues to install even if Python packages fail so that non-Python
              # functionality still works.
              output, status = Open3.capture2e("/openc3/bin/pipinstall", *pip_args)
              puts output
              unless status.success?
                Logger.warn "Python package installation failed. Plugin Python microservices may not function correctly."
              end
            end
          end
          needs_dependencies = true
        end

        # If needs_dependencies hasn't already been set we need to scan the plugin.txt
        # to see if they've explicitly set the NEEDS_DEPENDENCIES keyword
        unless needs_dependencies
          if plugin_hash['plugin_txt_lines'].join("\n").include?('NEEDS_DEPENDENCIES')
            needs_dependencies = true
          end
        end
        if needs_dependencies
          plugin_model.needs_dependencies = true
          plugin_model.update unless dry_run
          # needs_dependencies also covers lib/ and gem dependencies, which
          # need no venv. Mark those plugins so Admin doesn't offer Migrate to UV.
          unless dry_run || File.exist?(pyproject_path) || File.exist?(requirements_path)
            write_uv_marker(scope: scope, plugin_name: plugin_model.name)
          end
        end

        # Run the PRE_INSTALL_SCRIPTs now that the plugin's files and Python
        # packages are in place, before anything is installed from them (they
        # can generate files, e.g. target definitions). Validation runs them
        # too, with OPENC3_PLUGIN_DRY_RUN set, since what they generate may be
        # needed. The upgrade diff (diff_only) doesn't: it runs in an HTTP
        # request, which must not run plugin code or wait on a slow script, so
        # generated files aren't in the diff. POST_INSTALL_SCRIPTs run after
        # everything is installed, and not in dry runs.
        erb_variables = self.erb_variables(plugin_hash, scope: scope)
        gem_lib_dirs = -> { Dir.glob("#{gem_path}/**/lib").select { |dir| File.directory?(dir) } }
        script_load_dirs = gem_lib_dirs.call - $LOAD_PATH
        $LOAD_PATH.concat(script_load_dirs)
        begin
          scripts = Tempfile.create(PLUGIN_TXT) do |scripts_tf|
            scripts_tf.write(plugin_hash['plugin_txt_lines'].join("\n"))
            scripts_tf.close
            install_scripts(scripts_tf.path, erb_variables)
          end
        ensure
          script_load_dirs.each { |load_dir| $LOAD_PATH.delete(load_dir) }
        end
        script_options = { gem_path: gem_path, plugin_name: plugin_model.name, erb_variables: erb_variables, dry_run: dry_run, scope: scope }
        unless diff_only
          scripts['PRE_INSTALL_SCRIPT'].each do |script, args|
            run_install_script('PRE_INSTALL_SCRIPT', script, args, load_dirs: gem_lib_dirs.call, **script_options)
          end
        end

        # Temporarily add all lib folders from the gem to the end of the load path
        load_dirs = []
        begin
          Dir.glob("#{gem_path}/**/*").each do |load_dir|
            if File.directory?(load_dir) and File.basename(load_dir) == 'lib'
              load_dirs << load_dir
              $LOAD_PATH << load_dir
            end
          end

          # Process plugin.txt file
          file_data = plugin_hash['plugin_txt_lines'].join("\n")
          tf = Tempfile.new(PLUGIN_TXT)
          tf.write(file_data)
          tf.close
          plugin_txt_path = tf.path
          if File.exist?(plugin_txt_path)
            # Before everything else so targets in the same plugin can implement them
            ontologies = install_ontologies(plugin_txt_path, gem_path: gem_path, plugin_name: plugin_model.name, erb_variables: erb_variables, dry_run: dry_run, scope: scope)

            parser = OpenC3::ConfigParser.new("https://openc3.com")

            current_model = nil
            text_end = nil # The END keyword while inside a PLUGIN_TEXT or VARIABLE_TEXT block
            parser.parse_file(plugin_txt_path, false, true, true, erb_variables) do |keyword, params|
              # PLUGIN_TEXT and VARIABLE_TEXT were captured in phase 1 so skip them
              if text_end
                if keyword == text_end
                  parser.set_preserve_lines(false)
                  text_end = nil
                end
                next
              end
              case keyword
              when 'PLUGIN_TEXT_START', 'VARIABLE_TEXT_START'
                parser.set_preserve_lines(true)
                text_end = keyword.sub('_START', '_END')
              when 'VARIABLE', 'VARIABLE_DESCRIPTION', 'VARIABLE_LABEL', 'VARIABLE_TYPE', 'VARIABLE_GROUP', 'VARIABLE_REQUIRED', 'VARIABLE_PATTERN', 'VARIABLE_HIDDEN', 'VARIABLE_ADVANCED', 'VARIABLE_MULTIPLE', 'VARIABLE_STATE', 'VARIABLE_STATE_SHOW', 'VARIABLE_STATE_SET', 'VARIABLE_STATE_REQUIRED', 'VARIABLE_STATE_DESCRIPTION', 'VARIABLE_STATE_ICON', 'VARIABLE_DISCOVERY', 'VARIABLE_DISCOVERY_SET', 'VARIABLE_BRIDGE', 'VARIABLE_FILE', 'NEEDS_DEPENDENCIES'
                # Ignore during phase 2
              when 'PRE_INSTALL_SCRIPT', 'POST_INSTALL_SCRIPT'
                # Run before and after the install
              when 'TARGET', 'INTERFACE', 'ROUTER', 'MICROSERVICE', 'TOOL', 'WIDGET', 'PANEL', 'SCRIPT_ENGINE', 'ONTOLOGY'
                begin
                  # Ontologies were deployed by install_ontologies
                  if current_model and !current_model.is_a?(OpenC3::OntologyModel)
                    current_model.create unless dry_run
                    if current_model.is_a?(OpenC3::TargetModel)
                      current_model.plugin_ontologies = ontologies
                      current_model.deploy(gem_path, erb_variables, validate_only: dry_run, upgrade_context: upgrade_context)
                    else
                      current_model.deploy(gem_path, erb_variables, validate_only: dry_run)
                    end
                  end
                # If something goes wrong in create, or more likely in deploy,
                # we want to clear the current_model and try to instantiate the next
                # Otherwise we're stuck constantly iterating on the last model
                ensure
                  current_model = nil
                  current_model = OpenC3.const_get((keyword.split('_').collect(&:capitalize).join + 'Model').intern).handle_config(parser,
                    keyword, params, plugin: plugin_model.name, needs_dependencies: needs_dependencies, scope: scope)
                end
              else
                if current_model
                  current_model.handle_config(parser, keyword, params)
                else
                  raise "Invalid keyword '#{keyword}' in plugin.txt"
                end
              end
            end
            if current_model and !current_model.is_a?(OpenC3::OntologyModel)
              current_model.create unless dry_run
              if current_model.is_a?(OpenC3::TargetModel)
                current_model.plugin_ontologies = ontologies
                current_model.deploy(gem_path, erb_variables, validate_only: dry_run, upgrade_context: upgrade_context)
              else
                current_model.deploy(gem_path, erb_variables, validate_only: dry_run)
              end
              current_model = nil
            end
          end
          unless dry_run
            scripts['POST_INSTALL_SCRIPT'].each do |script, args|
              run_install_script('POST_INSTALL_SCRIPT', script, args, load_dirs: load_dirs, **script_options)
            end
          end
        ensure
          load_dirs.each do |load_dir|
            $LOAD_PATH.delete(load_dir)
          end
        end
      rescue StandardError, ScriptError => e
        # Install failed - need to cleanup
        plugin_model.destroy unless dry_run
        raise e
      ensure
        FileUtils.remove_entry_secure(temp_dir, true)
        tf.unlink if tf
      end
      return upgrade_context[:diff_collector].uniq if diff_only
      return plugin_model.as_json()
    end

    # Dry run: which modified files would this plugin's install supersede?
    # Returns a list of "TARGET/path" names whose live (modified) content
    # differs from the rendered plugin content. Read-only; no side effects.
    # Errors propagate so callers can tell a failed check from an empty diff.
    #
    # Like an install, this runs install_phase2 in a separate process
    # (`openc3cli modifieddiff`) to prevent corruption and single require
    # problems in the API process: install_phase2 renders ERB, adds the gem's
    # lib folders to $LOAD_PATH and loads the plugin's classes. The child runs
    # in its own process group so it can be cleaned up as a whole, and the
    # result is read back from a file.
    def self.modified_diff(plugin_hash, scope:, timeout: MODIFIED_DIFF_TIMEOUT)
      temp_dir = Dir.mktmpdir
      begin
        plugin_hash_path = File.join(temp_dir, 'plugin_hash.json')
        result_path = File.join(temp_dir, 'result.json')
        output_path = File.join(temp_dir, 'output.txt')
        # The child's temp files (extracted gem, rendered files) go under
        # temp_dir too. A child killed on timeout can't run its own cleanup,
        # so removing temp_dir below is what cleans them up.
        child_tmp_dir = File.join(temp_dir, 'tmp')
        FileUtils.mkdir_p(child_tmp_dir)
        File.write(plugin_hash_path, JSON.generate(plugin_hash, allow_nan: true))
        cmd = modified_diff_command(scope, plugin_hash_path, result_path)
        pid = Process.spawn({ 'TMPDIR' => child_tmp_dir }, *cmd, in: File::NULL, [:out, :err] => [output_path, 'w'], pgroup: true)
        status = wait_for_child(pid, timeout)
        raise "Timed out after #{timeout} seconds checking modified files against the plugin" unless status

        result = nil
        if File.exist?(result_path)
          result = JSON.parse(File.read(result_path), allow_nan: true) rescue nil
        end
        if status.success? and result.is_a?(Hash) and result['files'].is_a?(Array)
          return result['files'].map(&:to_s)
        end

        message = result['error'] if result.is_a?(Hash) and result['error']
        unless message
          output = output_tail(output_path).strip
          message = "Modified file check failed (exit status #{status.exitstatus.inspect})"
          message += ": #{output.lines.last(5).join.strip}" unless output.empty?
        end
        raise message.to_s
      ensure
        FileUtils.remove_entry_secure(temp_dir, true)
      end
    end

    # Command run by modified_diff. A separate method so specs can substitute
    # a stand-in for openc3cli, which only exists inside the containers.
    def self.modified_diff_command(scope, plugin_hash_path, result_path)
      ['ruby', '/openc3/bin/openc3cli', 'modifieddiff', scope, plugin_hash_path, result_path]
    end

    # Returns at most the last max_bytes of the file at path, or '' if it
    # doesn't exist, so a huge child log isn't read into the API process.
    def self.output_tail(path, max_bytes = MODIFIED_DIFF_OUTPUT_LIMIT)
      return '' unless File.exist?(path)

      File.open(path, 'rb') do |file|
        file.seek([file.size - max_bytes, 0].max)
        # The seek can land inside a multibyte character
        return file.read.to_s.force_encoding(Encoding::UTF_8).scrub('')
      end
    end
    private_class_method :output_tail

    # Waits up to timeout seconds for pid. Returns its Process::Status, or nil
    # if it didn't finish in time. Either way it then kills pid's whole process
    # group, so nothing the plugin started outlives the check. (A process group
    # id isn't reused while the group has members, so this is safe after pid
    # has exited.)
    def self.wait_for_child(pid, timeout)
      status = nil
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout
      while Process.clock_gettime(Process::CLOCK_MONOTONIC) < deadline
        _, status = Process.wait2(pid, Process::WNOHANG)
        break if status

        sleep(0.1)
      end
      begin
        Process.kill('KILL', -pid)
      rescue Errno::ESRCH, Errno::EPERM
        # Group already empty
      end
      Process.wait(pid) rescue nil unless status
      return status
    end
    private_class_method :wait_for_child

    # Validate a plugin as the plugin dialog would install it (its variables
    # and possibly edited plugin.txt lines) with a dry run install of its gem.
    # Runs in a separate process like an install, since the dry run loads the
    # plugin's code and renders its ERB. Returns { 'valid' => true } or
    # { 'valid' => false, 'error' => message }.
    def self.validate(plugin_hash, scope:)
      plugin_hash = plugin_hash.slice('name', 'variables', 'plugin_txt_lines')
      result, output = run_plugin_cli(['validate', '--plugin-hash'], plugin_hash, 'valid', VALIDATE_TIMEOUT_S, scope: scope)
      return { 'valid' => false, 'error' => "Validation did not finish within #{VALIDATE_TIMEOUT_S} seconds" } if result == :timeout
      result || { 'valid' => false, 'error' => "Validation failed: #{output.lines.last(5).join.strip}" }
    end

    # Run openc3cli with a plugin hash for work that loads the plugin's code or
    # renders its ERB, which must not run in the API process. The child gets
    # its own process group so a timeout also stops anything it started.
    # Returns [result, output]: result is the last JSON object it printed whose
    # first key is result_key (after anything the plugin's code printed), nil
    # if there's none, or :timeout.
    def self.run_plugin_cli(args, plugin_hash, result_key, timeout_s, scope:)
      output = +''
      Tempfile.create(['plugin_hash', '.json']) do |file|
        file.write(JSON.generate(plugin_hash, allow_nan: true))
        file.close
        command = ['ruby', '/openc3/bin/openc3cli', *args, file.path, scope]
        Open3.popen2e(*command, pgroup: true) do |stdin, out, wait_thread|
          stdin.close
          reader = Thread.new do
            output << out.read.to_s
          rescue IOError
          end
          unless wait_thread.join(timeout_s)
            Process.kill('KILL', -wait_thread.pid) rescue nil
            wait_thread.join
            reader.join(1)
            return [:timeout, output]
          end
          reader.join
        end
      end
      prefix = "{\"#{result_key}\""
      result = output.lines.reverse.lazy.filter_map do |line|
        JSON.parse(line) if line.start_with?(prefix)
      rescue JSON::ParserError
        nil
      end.first
      [result, output]
    end

    # The message of an error from validating a plugin, with where it is in
    # the plugin for a configuration error
    def self.validation_error(error)
      message = error.message.to_s
      return message unless error.is_a?(ConfigParser::Error) and error.filename
      filename = error.filename.to_s
      # plugin.txt is processed from a temporary file, and the plugin's other
      # files from where its gem was extracted
      if File.basename(filename).start_with?(PLUGIN_TXT)
        filename = PLUGIN_TXT
      elsif (match = filename.match(%r{/gem/(.+)\z}))
        filename = match[1]
      end
      location = error.line_number ? "#{filename}:#{error.line_number}" : filename
      details = ["#{location}: #{message}"]
      details << "  #{error.line.strip}" if error.line and not error.line.strip.empty?
      details << "Usage: #{error.usage}" if error.usage and not error.usage.empty?
      details.join("\n")
    end

    # The plugin.txt lines that install the plugin with ERB rendered using the
    # plugin_hash variables, without the variable definitions and text blocks.
    # The ERB is arbitrary Ruby, so it's rendered in a separate process
    # (render_preview through openc3cli) like validate and install.
    # Returns { 'plugin_txt' => text } or { 'error' => message }.
    def self.preview(plugin_hash, scope:)
      plugin_hash = plugin_hash.slice('variables', 'plugin_txt_lines')
      result, output = run_plugin_cli(['validate', '--preview'], plugin_hash, 'preview', PREVIEW_TIMEOUT_S, scope: scope)
      return { 'error' => "Preview did not finish within #{PREVIEW_TIMEOUT_S} seconds" } if result == :timeout
      return result['preview'] if result
      { 'error' => "Preview failed: #{output.lines.last(5).join.strip}" }
    end

    # Render the preview in this process. Only for openc3cli: see preview.
    def self.render_preview(plugin_hash, scope:)
      erb_variables = self.erb_variables(plugin_hash, scope: scope)
      text = Array(plugin_hash['plugin_txt_lines']).join("\n")
      begin
        output = ERB.new(text.comment_erb(), trim_mode: "-").result(binding.set_variables(erb_variables))
      rescue Exception => e # SyntaxError and NameError are common ERB mistakes
        line = e.backtrace_locations&.find { |location| location.path == '(erb)' }&.lineno
        line ||= e.message[/\(erb\):(\d+)/, 1]
        return { 'error' => "ERB error#{" at line #{line}" if line}: #{e.message.lines.first&.strip}" }
      end
      lines = []
      text_end = nil
      output.each_line(chomp: true) do |line|
        keyword = line.strip.split(/\s+/, 2)[0]
        if text_end
          text_end = nil if keyword == text_end
          next
        end
        if keyword.nil?
          lines << '' unless lines.empty? or lines[-1].empty?
        elsif keyword == 'PLUGIN_TEXT_START' or keyword == 'VARIABLE_TEXT_START'
          text_end = keyword.sub('_START', '_END')
        elsif not keyword.start_with?('VARIABLE', '#')
          lines << line
        end
      end
      lines.pop while lines[-1] == ''
      { 'plugin_txt' => lines.join("\n") }
    end

    # Discovery classes can be given as a filename or module name, so compare
    # them as module names, e.g. openc3.discovery.serial_discovery
    def self.discovery_class_key(name)
      name.to_s.delete_suffix('.py').tr('/', '.')
    end

    # Version of the discovery_matchers format, shared with the OpenC3 Store
    DISCOVERY_MATCHERS_FORMAT = 1
    # Each discovery can give a matcher for each state, so the work is capped
    # (as the OpenC3 Store does when a plugin is uploaded). The largest plugins
    # give a few hundred matchers.
    MAX_DISCOVERY_MATCHERS = 1000
    # States examined for matchers, including ones that give duplicates, blank
    # parameters or don't show the discovery's variable
    MAX_DISCOVERY_CANDIDATES = 10 * MAX_DISCOVERY_MATCHERS
    # Bytes of discovery parameters after filling in ${name} values, which can
    # be far larger than the plugin.txt
    MAX_DISCOVERY_PARAMS_BYTES = 1024 * 1024

    # A plugin.txt gives more discovery matchers than are kept
    class TooManyDiscoveryMatchers < StandardError; end

    # The hardware a plugin can be installed for, from the VARIABLE_DISCOVERY of
    # its variables (as parsed by install_phase1). Hardware discovery on the
    # host scans for devices once and checks them against the matchers of every
    # plugin in the OpenC3 Store, which computes them when a plugin is uploaded.
    #
    # Each matcher is a discovery class and its parameters (which must find the
    # device), the variable the found value goes into, other variables to set
    # when installing for it, and an optional title. Discovery parameters that
    # use other variables (${name}) give one matcher for each state that sets
    # them, e.g. one per integration of the Home Assistant plugin. A discovery
    # without parameters finds any device of its kind, so it isn't a matcher.
    #
    # Raises TooManyDiscoveryMatchers if there are more than
    # MAX_DISCOVERY_MATCHERS, MAX_DISCOVERY_CANDIDATES to check or
    # MAX_DISCOVERY_PARAMS_BYTES of parameters.
    def self.discovery_matchers(variables)
      matchers = []
      seen = Set.new
      candidates = 0
      params_bytes = 0
      setters = discovery_state_setters(variables)
      titles = Hash.new { |hash, name| hash[name] = state_texts(variables[name]) }
      variables.each do |variable_name, variable|
        Array(variable['discovery']).each do |entry|
          discovery_class = discovery_class_key(entry['discovery'][0])
          params = entry['discovery'][1..]
          discovery_set = entry['set'] || {}
          references = params.flat_map { |param| param.scan(DISCOVERY_REFERENCE).flatten }.uniq

          # Fill in the parameters for each state that sets the variables they use
          found = references.flat_map { |name| setters.fetch(name, []) }
          candidates += [found.length, 1].max
          raise TooManyDiscoveryMatchers, "more than #{MAX_DISCOVERY_CANDIDATES} candidate matchers" if candidates > MAX_DISCOVERY_CANDIDATES
          states = discovery_states(variables, found, variable_name, references)
          if states.empty?
            # Nothing sets them, so they keep their default values
            states = [[nil, nil, references.to_h { |name| [name, variables[name]['value']] }]]
          end
          states.each do |control_name, option, values|
            # Checked before filling them in, which could use a lot of memory
            params_bytes += params.sum { |param| expanded_bytesize(param, values) }
            raise TooManyDiscoveryMatchers, "more than #{MAX_DISCOVERY_PARAMS_BYTES} bytes of parameters" if params_bytes > MAX_DISCOVERY_PARAMS_BYTES
            expanded = params.map { |param| param.gsub(DISCOVERY_REFERENCE) { values[$1].to_s } }.join(' ').split
            next if expanded.empty?
            set = {}
            set[control_name] = option['value'] if control_name
            set.merge!(discovery_set)
            matcher = { 'class' => discovery_class, 'params' => expanded, 'variable' => variable_name, 'set' => set }
            title = option ? option['text'] : discovery_set_title(titles, discovery_set)
            matcher['title'] = title if title
            next unless seen.add?(matcher)
            matchers << matcher
            raise TooManyDiscoveryMatchers, "more than #{MAX_DISCOVERY_MATCHERS} matchers" if matchers.length > MAX_DISCOVERY_MATCHERS
          end
        end
      end
      { 'format' => DISCOVERY_MATCHERS_FORMAT, 'matchers' => matchers }
    end

    # The states that set each variable, in file order, so each discovery only
    # looks at the states that set the variables it uses. Each is
    # [order, variable name, state, the variables the state shows, the variables
    # any state of its variable shows].
    def self.discovery_state_setters(variables)
      setters = Hash.new { |hash, name| hash[name] = [] }
      order = 0
      variables.each do |control_name, control|
        options = Array(control['options'])
        shown_by_states = options.each_with_object(Set.new) { |option, shown| shown.merge(Array(option['show'])) }
        options.each do |option|
          setter = [order += 1, control_name, option, Set.new(Array(option['show'])), shown_by_states]
          Hash(option['set']).each_key { |name| setters[name] << setter }
        end
      end
      setters
    end

    # The found states (see discovery_state_setters) that show variable_name,
    # as [variable name, state, reference values]. References a state doesn't
    # set keep their default values.
    def self.discovery_states(variables, found, variable_name, references)
      # A state that sets several references is found once for each
      found.uniq!(&:first) if references.length > 1
      found.sort_by!(&:first)
      found.filter_map do |_order, control_name, option, shows, shown_by_states|
        # States that use VARIABLE_STATE_SHOW only show the variable if they list it
        next if shown_by_states.include?(variable_name) and !shows.include?(variable_name)
        set = option['set']
        values = references.to_h { |name| [name, set.fetch(name) { variables[name]['value'] }] }
        [control_name, option, values]
      end
    end

    # The bytesize of a discovery parameter with its ${name} references filled in
    def self.expanded_bytesize(param, values)
      param.bytesize + param.scan(DISCOVERY_REFERENCE).sum { |(name)| values[name].to_s.bytesize - name.bytesize - 3 }
    end

    # The text of the first state of a variable with each value
    def self.state_texts(variable)
      Array(variable && variable['options']).reverse_each.to_h { |option| [option['value'], option['text']] }
    end

    # The text of a state selected by a VARIABLE_DISCOVERY_SET, e.g. the model of
    # controller a USB product ID identifies
    def self.discovery_set_title(titles, discovery_set)
      discovery_set.each do |name, value|
        text = titles[name][value]
        return text if text
      end
      nil
    end

    # The value an installed plugin selected for a VARIABLE_DISCOVERY variable
    # "claims" that device (e.g. a serial port or controller serial number) so
    # discovery stops offering it to other plugins. Claims are per bridge, as
    # each bridge is a different host, and per discovery class (not its
    # parameters) so e.g. a HID serial number claimed through one product ID is
    # claimed for every HID discovery. Uninstalling the plugin releases its claims.
    #
    # @param exclude_plugin [String] Plugin being upgraded or edited, which must
    #   still be offered the devices it already holds
    # @return [Hash] Claimed value => name of the plugin holding it
    def self.discovery_claims(bridge_name, discovery_class, exclude_plugin: nil, scope:)
      bridge_name = bridge_name.to_s.upcase
      key = discovery_class_key(discovery_class)
      claims = {}
      all(scope: scope).each do |plugin_name, plugin|
        next if plugin_name == exclude_plugin
        variables = (plugin['variables'] || {}).values.select { |variable| variable.is_a?(Hash) }
        bridge = variables.find { |variable| variable['bridge'] }
        next unless (bridge ? bridge['value'] : 'DEFAULT').to_s.upcase == bridge_name
        variables.each do |variable|
          next unless variable['discovery'].is_a?(Array)
          next unless variable['discovery'].any? { |entry| discovery_class_key(Array(entry['discovery'])[0]) == key }
          claims[variable['value'].to_s] ||= plugin_name
        end
      end
      claims
    end

    # Remove the common leading whitespace so PLUGIN_TEXT can be indented in plugin.txt
    # without turning the markdown into code blocks
    def self.unindent_lines(lines)
      indent = lines.reject { |line| line.strip.empty? }.map { |line| line[/\A[ \t]*/].length }.min || 0
      lines.map { |line| line[indent..] || '' }.join("\n").strip
    end

    def initialize(
      name:,
      variables: {},
      plugin_txt_lines: [],
      plugin_text: nil,
      minimum_cosmos_version: nil,
      needs_dependencies: false,
      python_requirements: nil,
      python_pyproject: nil,
      store_plugin_id: nil,
      store_version_id: nil,
      title: nil,
      description: nil,
      keywords: nil,
      licenses: nil,
      homepage: nil,
      repository: nil,
      img_path: nil,
      updated_at: nil,
      scope:
    )
      super("#{scope}__#{PRIMARY_KEY}", name: name, updated_at: updated_at, scope: scope)
      @variables = variables
      @plugin_txt_lines = plugin_txt_lines
      @plugin_text = plugin_text
      @minimum_cosmos_version = minimum_cosmos_version
      @needs_dependencies = ConfigParser.handle_true_false(needs_dependencies)
      @python_requirements = python_requirements
      @python_pyproject = python_pyproject
      @store_plugin_id = store_plugin_id
      @store_version_id = store_version_id
      @title = title
      @description = description
      @keywords = keywords
      @licenses = licenses
      @homepage = homepage
      @repository = repository
      @img_path = img_path
    end

    def create(update: false, force: false, queued: false)
      if not update and not @name.index("__")
        existing_names = Set.new(self.class.names(scope: @scope))
        counter = 0
        counter += 1 while existing_names.include?("#{@name}__#{counter}")
        @name = "#{@name}__#{counter}"
      end
      super(update: update, force: force, queued: queued)
    end

    def as_json(*_a)
      {
        'name' => @name,
        'variables' => @variables,
        'plugin_txt_lines' => @plugin_txt_lines,
        'plugin_text' => @plugin_text,
        'minimum_cosmos_version' => @minimum_cosmos_version,
        'needs_dependencies' => @needs_dependencies,
        'python_requirements' => @python_requirements,
        'python_pyproject' => @python_pyproject,
        'store_plugin_id' => @store_plugin_id,
        'store_version_id' => @store_version_id,
        'title' => @title,
        'description' => @description,
        'keywords' => @keywords,
        'licenses' => @licenses,
        'homepage' => @homepage,
        'repository' => @repository,
        'img_path' => @img_path,
        'updated_at' => @updated_at
      }
    end

    # Undeploy all models associated with this plugin
    def undeploy
      errors = []
      microservice_count = 0
      microservices = MicroserviceModel.find_all_by_plugin(plugin: @name, scope: @scope)
      # A microservice group's Python parent takes the plugin of its Python decom
      # children for their venv, but it also runs the members of other plugins.
      # Update it once this plugin's members are gone instead of removing it.
      group_parents, microservices = microservices.partition { |name, _model| MicroserviceGroup.parent?(name) }
      microservices.each do |_name, model_instance|
        begin
          model_instance.destroy
        rescue Exception => e
          errors << e
        end
        microservice_count += 1
      end
      # Wait for the operator to wake up and remove the microservice processes
      sleep 15 if microservice_count > 0 # Cycle time 5s times 2 plus 5s wait for soft stop and then hard stop
      # Remove all the other models now that the processes have stopped
      # Save TargetModel for last as it has the most to cleanup
      [InterfaceModel, RouterModel, ToolModel, WidgetModel, PanelModel, OntologyModel, TargetModel, ScriptEngineModel].each do |model|
        model.find_all_by_plugin(plugin: @name, scope: @scope).each do |_name, model_instance|
          begin
            model_instance.destroy
          rescue Exception => e
            errors << e
          end
        end
      end
      # TargetModel#undeploy already did this unless it failed first
      group_parents.each do |name, _model|
        begin
          MicroserviceGroup.update(name.split('__')[2], scope: @scope)
        rescue => e
          errors << e
        end
      end
      # Cleanup Redis stuff that might have been left by microservices
      microservices.each do |_name, model_instance|
        begin
          model_instance.cleanup
        rescue Exception => e
          errors << e
        end
      end
      # Remove the per-plugin UV virtual environment directory that was created
      # during install_phase2. This cleans up the .venv, pyproject.toml, uv.lock,
      # and .uv_managed marker so disk space is reclaimed on plugin uninstall.
      begin
        plugin_venv_path = PythonVenv.venv_root(PythonVenv.venv_name(scope: @scope, plugin_name: @name))
        if File.directory?(plugin_venv_path)
          Logger.info("Removing per-plugin Python venv: #{plugin_venv_path}")
          FileUtils.rm_rf(plugin_venv_path)
        end
      rescue Exception => e
        errors << e
      end
      # Raise all the errors at once
      if errors.length > 0
        message = ''
        errors.each do |error|
          message += "\n#{error.formatted}\n"
        end
        raise message
      end
    rescue Exception => e
      Logger.error("Error undeploying plugin model #{@name} in scope #{@scope} due to: #{e.formatted}")
    ensure
      # Double check everything is gone
      found = []
      [MicroserviceModel, InterfaceModel, RouterModel, ToolModel, WidgetModel, PanelModel, OntologyModel, TargetModel, ScriptEngineModel].each do |model|
        model.find_all_by_plugin(plugin: @name, scope: @scope).each do |_name, model_instance|
          found << model_instance
        end
      end
      if found.length > 0
        # If undeploy failed we need to not move forward with anything else
        Logger.error("Error undeploying plugin model #{@name} in scope #{@scope} due to: Plugin submodels still exist after undeploy = #{found.length}")
        raise "Plugin #{@name} submodels still exist after undeploy = #{found.length}"
      end
    end

    # Reinstall
    def restore
      plugin_hash = self.as_json()
      OpenC3::PluginModel.install_phase2(plugin_hash, scope: @scope)
      @destroyed = false
    end

    # Get list of plugin gem names across all scopes to prevent uninstall of gems from GemModel
    def self.gem_names
      result = []
      scopes = ScopeModel.names
      scopes.each do |scope|
        plugin_names = self.names(scope: scope)
        plugin_names.each do |plugin_name|
          gem_name = plugin_name.split("__")[0]
          result << gem_name unless result.include?(gem_name)
        end
      end
      return result.sort
    end

    # Resolve the PyPI URL from settings, environment, or default.
    # Used by both install_phase2 and migrate_to_uv! to avoid duplication.
    def self.resolve_pypi_url(scope:)
      pypi_url = nil
      begin
        pypi_url = PypiUrl.index_url(get_setting('pypi_url', scope: scope))
      rescue => e
        Logger.error("Failed to retrieve pypi_url: #{e.formatted}")
      ensure
        if pypi_url.nil?
          pypi_url = PypiUrl.index_url(ENV.fetch('PYPI_URL', nil))
          pypi_url ||= PypiUrl::DEFAULT
        end
      end
      PypiUrl.validate(pypi_url)
    end

    # Build the argv array of pypi index arguments. Kept as a delegate so
    # callers that already reference PluginModel keep working; the logic lives
    # in PypiUrl because PythonPackageModel needs it too and must not have to
    # require this file.
    def self.build_pypi_args(pypi_url)
      PypiUrl.build_args(pypi_url)
    end

    # The uvinstall argv prefix, with the environment that points it at a
    # plugin's bundled wheels when there are any
    def self.uvinstall_command(offline_wheels)
      return ["/openc3/bin/uvinstall"] unless offline_wheels

      [{ 'UVINSTALL_OFFLINE_WHEELS' => offline_wheels }, "/openc3/bin/uvinstall"]
    end

    # Check if this plugin needs migration to a per-plugin UV virtual environment.
    # Returns true if the plugin has Python dependencies but no .uv_managed marker exists.
    def needs_uv_migration?
      return false unless @needs_dependencies

      !File.exist?(self.class.uv_marker_path(scope: @scope, plugin_name: @name))
    end

    # Path of the marker uvinstall writes once a plugin venv is complete.
    # PythonVenv.plugin_venv_path only uses a venv that has it.
    def self.uv_marker_path(scope:, plugin_name:)
      PythonVenv.marker_path(PythonVenv.venv_name(scope: scope, plugin_name: plugin_name))
    end

    # Mark a plugin with no Python dependency files as migrated. It has no venv
    # to build, so without the marker needs_uv_migration? would stay true and
    # Admin would offer Migrate to UV forever. No .venv is created, so
    # PythonVenv.plugin_venv_path still returns nil and the plugin keeps the
    # shared fallback.
    def self.write_uv_marker(scope:, plugin_name:)
      marker_path = uv_marker_path(scope: scope, plugin_name: plugin_name)
      FileUtils.mkdir_p(File.dirname(marker_path))
      FileUtils.touch(marker_path)
    end

    # Migrate this plugin from the shared Python venv to a per-plugin UV virtual environment.
    # Non-fatal: logs a warning on failure, plugin continues using the shared venv.
    # Returns true on success, false on failure.
    def migrate_to_uv!(scope:)
      if File.exist?(self.class.uv_marker_path(scope: scope, plugin_name: @name))
        Logger.info("Plugin '#{@name}' is already migrated to a per-plugin UV venv")
        return true
      end

      gem_name = @name.split("__")[0]
      gem_file_path = OpenC3::GemModel.get(gem_name)

      temp_dir = Dir.mktmpdir
      begin
        # Extract gem contents (same pattern as install_phase2)
        gem_path = File.join(temp_dir, "gem")
        FileUtils.mkdir_p(gem_path)
        pkg = Gem::Package.new(gem_file_path)
        pkg.extract_files(gem_path)

        # Check for Python dependency files
        pyproject_path = File.join(gem_path, 'pyproject.toml')
        requirements_path = File.join(gem_path, 'requirements.txt')

        unless File.exist?(pyproject_path) || File.exist?(requirements_path)
          Logger.info("Plugin #{@name} has no Python dependencies to migrate")
          self.class.write_uv_marker(scope: scope, plugin_name: @name)
          return true
        end

        # Use the dependency files as rendered at install, since they may use ERB
        File.write(pyproject_path, @python_pyproject) if File.exist?(pyproject_path) && @python_pyproject
        File.write(requirements_path, @python_requirements) if File.exist?(requirements_path) && @python_requirements

        # After rendering: offline_install is read from pyproject.toml
        offline_wheels = PythonWheelBundle.offline_wheels_dir(gem_path)
        pypi_url = self.class.resolve_pypi_url(scope: scope)
        pypi_args = self.class.build_pypi_args(pypi_url)

        # Run uvinstall for this plugin
        plugin_venv_name = PythonVenv.venv_name(scope: scope, plugin_name: @name)
        Logger.info("Migrating plugin '#{@name}' to per-plugin UV venv '#{plugin_venv_name}'")
        uv_args = [plugin_venv_name, gem_path] + pypi_args
        output, status = Open3.capture2e(*self.class.uvinstall_command(offline_wheels), *uv_args)
        puts output
        # Same reason as install_phase2: a plugin-supplied openc3 would shadow
        # the system library once this venv goes on PYTHONPATH. If it can't be
        # removed, the venv is not used, so the migration did not succeed.
        if status.success? && PythonVenv.purge_plugin_venv(plugin_venv_name)
          Logger.info("Successfully migrated plugin '#{@name}' to per-plugin UV venv")
          return true
        else
          Logger.warn("UV migration failed for plugin '#{@name}'. Plugin will continue using shared venv.")
          return false
        end
      rescue => e
        Logger.warn("UV migration failed for plugin '#{@name}': #{e.message}. Plugin will continue using shared venv.")
        return false
      ensure
        FileUtils.remove_entry_secure(temp_dir, true)
      end
    end

    # Remove the backing gem for an unloaded plugin so it disappears from
    # GemModel.names (and the admin Packages tab). Skips the removal if any
    # other PluginModel (any scope, any counter) still references the gem,
    # via the existing PluginModel.gem_names check inside GemModel.destroy.
    def self.cleanup_gem(plugin_name, scope:)
      gem_filename = plugin_name.split("__")[0]
      OpenC3::GemModel.destroy(gem_filename, log_and_raise_needed_errors: false)
    rescue => e
      Logger.warn("Could not remove gem #{gem_filename}: #{e.message}", scope: scope)
    end

    # name if no target in taken uses it, otherwise the first of name_2,
    # name_3, ... that is free. A numbered name counts on from its number.
    def self.available_target_name(name, taken)
      name = name.to_s.strip.upcase
      return name if name.empty? or !taken.include?(name)
      base, number = name.match(/\A(.+?)(?:_(\d+))?\z/).captures
      number = number ? number.to_i + 1 : 2
      number += 1 while taken.include?("#{base}_#{number}")
      "#{base}_#{number}"
    end

    # Whether path is relative and stays inside the folder it is relative to
    def self.safe_relative_path?(path)
      path = path.to_s
      return false if path.empty? or path.start_with?('/', '\\') or path.match?(/\A[A-Za-z]:/)
      parts = path.split(%r{[/\\]})
      !parts.include?('..') and !parts.reject { |part| part.empty? or part == '.' }.empty?
    end

    # The values of a VARIABLE_MULTIPLE variable as an Array. The value is an
    # Array once parsed, but the plugin.txt default, VARIABLE_STATE_SET,
    # VARIABLE_DISCOVERY_SET and the values of an install from before the
    # variable was VARIABLE_MULTIPLE give them as a comma separated String.
    def self.multiple_values(value)
      values = value.is_a?(Array) ? value.map(&:to_s) : value.to_s.split(',')
      values.map(&:strip).reject(&:empty?).uniq
    end

    # The selected VARIABLE_STATEs of a variable: the one matching its value,
    # or each one a VARIABLE_MULTIPLE has selected
    def self.selected_options(variable)
      options = Array(variable['options'])
      if variable['multiple']
        values = multiple_values(variable['value'])
        options.select { |option| values.include?(option['value']) }
      else
        selected = options.find { |option| option['value'] == variable['value'] }
        selected ? [selected] : []
      end
    end

    # Whether a variable's VARIABLE_DISCOVERY parameters use ${target_name}
    def self.discovery_reference?(variable, target_name)
      Array(variable['discovery']).any? do |discovery|
        discovery['discovery'][1..].any? { |param| param.scan(DISCOVERY_REFERENCE).flatten.include?(target_name) }
      end
    end

    # A VARIABLE_MULTIPLE selects any of its VARIABLE_STATEs, so it can't take
    # other kinds of values, and two of its states setting the same variable
    # would conflict when both are selected
    def self.validate_multiple(variable_name, variable, check_default: true)
      prefix = "VARIABLE_MULTIPLE '#{variable_name}'"
      raise "#{prefix} requires VARIABLE_STATEs to select from" if Array(variable['options']).empty?
      raise "#{prefix} cannot be a VARIABLE_FILE" if variable['type'] == FILE_VARIABLE_TYPE
      raise "#{prefix} cannot be a VARIABLE_BRIDGE" if variable['bridge']
      raise "#{prefix} cannot use VARIABLE_TYPE" if variable['type']
      raise "#{prefix} cannot use VARIABLE_PATTERN" if variable['pattern']
      raise "#{prefix} cannot use VARIABLE_DISCOVERY" if variable['discovery']
      state_values = variable['options'].map { |option| option['value'] }
      multiple_values(variable['value']).each do |value|
        if check_default and !state_values.include?(value)
          raise "#{prefix} default '#{value}' is not one of its VARIABLE_STATE values: #{state_values.join(', ')}"
        end
      end
      setters = {}
      variable['options'].each do |option|
        Hash(option['set']).each_key do |target_name|
          if setters[target_name]
            raise "#{prefix} states '#{setters[target_name]}' and '#{option['text']}' both set VARIABLE '#{target_name}' with VARIABLE_STATE_SET, which conflict when both are selected"
          end
          setters[target_name] = option['text']
        end
      end
    end

    # The bucket key of an uploaded VARIABLE_FILE value, or nil if it isn't one
    def self.upload_key(value, scope:)
      match = value.to_s.match(UPLOAD_VALUE)
      return nil unless match
      "#{scope}/#{UPLOADS_PATH}/#{match[1]}/#{match[2]}"
    end

    # Whether an uploaded VARIABLE_FILE value's file name has one of the
    # extensions (any extension if there are none)
    def self.upload_extension_allowed?(value, extensions)
      return true if extensions.nil? or extensions.empty?
      filename = value.to_s.match(UPLOAD_VALUE)&.[](2).to_s.downcase
      extensions.any? { |extension| filename.end_with?(extension) and filename.length > extension.length }
    end

    # Store a file uploaded for a VARIABLE_FILE in the config bucket. Returns
    # the variable value that refers to it.
    def self.store_upload(file_path, filename, scope:)
      filename = File.basename(filename.to_s.tr('\\', '/'))
      if filename.empty? or filename == '.' or filename == '..'
        raise "Invalid upload filename '#{filename}'"
      end
      value = "#{SecureRandom.uuid}/#{filename}"
      File.open(file_path, 'rb') do |file|
        Bucket.getClient().put_object(bucket: ENV['OPENC3_CONFIG_BUCKET'], key: upload_key(value, scope: scope), body: file)
      end
      value
    end

    # Copy the files uploaded for the VARIABLE_FILE variables into the
    # extracted plugin at their destinations
    def self.copy_uploads(plugin_hash, gem_path, scope:)
      (plugin_hash['variables'] || {}).each do |name, variable|
        next unless variable.is_a?(Hash) and variable['type'] == FILE_VARIABLE_TYPE
        key = upload_key(variable['value'], scope: scope)
        next unless key
        unless upload_extension_allowed?(variable['value'], variable['extensions'])
          raise "The file uploaded for VARIABLE_FILE #{name} must be a #{variable['extensions'].join(', ')} file. Upload it again."
        end
        unless safe_relative_path?(variable['file_path'])
          raise "VARIABLE_FILE #{name} destination '#{variable['file_path']}' must be a path inside the plugin"
        end
        destination = File.join(gem_path, variable['file_path'])
        FileUtils.mkdir_p(File.dirname(destination))
        Bucket.getClient().get_object(bucket: ENV['OPENC3_CONFIG_BUCKET'], key: key, path: destination)
        unless File.exist?(destination)
          raise "The file uploaded for VARIABLE_FILE #{name} is missing. Upload it again."
        end
        Logger.info("Copied the file uploaded for #{name} to #{variable['file_path']}", scope: scope)
      end
    end

    # Delete the files uploaded for an uninstalled plugin's VARIABLE_FILE
    # variables, unless another installed plugin uses them
    def self.cleanup_uploads(variables, scope:)
      keys = Array(variables&.values).filter_map do |variable|
        upload_key(variable['value'], scope: scope) if variable.is_a?(Hash) and variable['type'] == FILE_VARIABLE_TYPE
      end
      return if keys.empty?
      in_use = all(scope: scope).values.flat_map do |plugin|
        Array(plugin['variables']&.values).filter_map do |variable|
          upload_key(variable['value'], scope: scope) if variable.is_a?(Hash) and variable['type'] == FILE_VARIABLE_TYPE
        end
      end
      (keys - in_use).each do |key|
        Bucket.getClient().delete_object(bucket: ENV['OPENC3_CONFIG_BUCKET'], key: key)
      end
    rescue => e
      Logger.warn("Could not remove uploaded plugin files: #{e.message}", scope: scope)
    end

    # Yields each keyword line of a plugin.txt, skipping the contents of
    # PLUGIN_TEXT and VARIABLE_TEXT blocks
    def self.each_plugin_txt_keyword(plugin_txt_path, erb_variables)
      parser = OpenC3::ConfigParser.new("https://openc3.com")
      text_end = nil
      parser.parse_file(plugin_txt_path, false, true, true, erb_variables) do |keyword, params|
        if text_end
          if keyword == text_end
            parser.set_preserve_lines(false)
            text_end = nil
          end
          next
        end
        if keyword == 'PLUGIN_TEXT_START' or keyword == 'VARIABLE_TEXT_START'
          parser.set_preserve_lines(true)
          text_end = keyword.sub('_START', '_END')
        else
          yield(parser, keyword, params)
        end
      end
    end

    # The PRE_INSTALL_SCRIPT and POST_INSTALL_SCRIPT lines of a plugin.txt, in
    # order, as { 'PRE_INSTALL_SCRIPT' => [[path, args]], ... }
    def self.install_scripts(plugin_txt_path, erb_variables)
      scripts = INSTALL_SCRIPT_KEYWORDS.to_h { |keyword| [keyword, []] }
      each_plugin_txt_keyword(plugin_txt_path, erb_variables) do |parser, keyword, params|
        next unless INSTALL_SCRIPT_KEYWORDS.include?(keyword)

        parser.verify_num_parameters(1, nil, "#{keyword} <Script Path> <Arguments (optional)>")
        unless safe_relative_path?(params[0])
          raise "#{keyword} '#{params[0]}' must be a path inside the plugin"
        end
        unless ['.rb', '.py'].include?(File.extname(params[0]).downcase)
          raise "#{keyword} '#{params[0]}' must be a Ruby (.rb) or Python (.py) script"
        end

        scripts[keyword] << [params[0], params[1..]]
      end
      scripts
    end

    # Create and deploy each ONTOLOGY in a plugin.txt
    #
    # @return [Hash<String=>Hash<String=>Hash>] The definitions by name and version. A dry
    #   run doesn't store them.
    def self.install_ontologies(plugin_txt_path, gem_path:, plugin_name:, erb_variables:, dry_run:, scope:)
      ontologies = {}
      each_plugin_txt_keyword(plugin_txt_path, erb_variables) do |parser, keyword, params|
        next unless keyword == 'ONTOLOGY'

        ontology = OntologyModel.handle_config(parser, keyword, params, plugin: plugin_name, scope: scope)
        ontology.create unless dry_run
        ontology.deploy(gem_path, erb_variables, validate_only: dry_run)
        ontologies[ontology.name] = ontology.versions
      end
      ontologies
    end

    # Run a PRE_INSTALL_SCRIPT or POST_INSTALL_SCRIPT from the extracted plugin
    # in gem_path. Its output goes to the install log, and a failure (non-zero
    # exit or running too long) fails the install.
    def self.run_install_script(keyword, script, args, gem_path:, load_dirs:, plugin_name:, erb_variables:, dry_run:, scope:)
      path = File.join(gem_path, script)
      raise "#{keyword} '#{script}' was not found in the plugin" unless File.file?(path)
      environment = {
        'OPENC3_SCOPE' => scope,
        'OPENC3_PLUGIN_NAME' => plugin_name,
        'OPENC3_PLUGIN_PATH' => gem_path,
        'OPENC3_PLUGIN_VARIABLES' => JSON.generate(erb_variables),
        'OPENC3_PLUGIN_DRY_RUN' => dry_run ? 'true' : 'false',
      }
      if File.extname(path).downcase == '.py'
        command = [ENV.fetch('OPENC3_PYTHON_BIN', '/openc3/python/.venv/bin/python'), path, *args]
        environment['PYTHONPATH'] = (load_dirs + [ENV.fetch('PYTHONPATH', nil)]).compact.reject(&:empty?).join(':')
        venv_dir = PythonVenv.plugin_venv_path(scope: scope, plugin_name: plugin_name)
        PythonVenv.configure_environment(environment, venv_dir) if venv_dir
      else
        command = ['ruby', path, *args]
        environment['RUBYLIB'] = (load_dirs + [ENV.fetch('RUBYLIB', nil)]).compact.reject(&:empty?).join(':')
      end
      Logger.info("Running #{keyword} #{([script] + args).join(' ')}", scope: scope)
      status = nil
      Open3.popen2e(environment, *command, chdir: gem_path) do |stdin, output, wait_thread|
        stdin.close
        reader = Thread.new do
          output.each_line { |line| Logger.info("#{keyword} #{script}: #{line.chomp}", scope: scope) }
        rescue IOError
        end
        unless wait_thread.join(INSTALL_SCRIPT_TIMEOUT_S)
          Process.kill('KILL', wait_thread.pid) rescue nil
          wait_thread.join
          reader.join(1)
          raise "#{keyword} '#{script}' did not finish within #{INSTALL_SCRIPT_TIMEOUT_S} seconds"
        end
        reader.join
        status = wait_thread.value
      end
      raise "#{keyword} '#{script}' failed with exit status #{status.exitstatus}" unless status.success?
    end
  end
end
