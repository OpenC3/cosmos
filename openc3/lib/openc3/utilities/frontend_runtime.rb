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

require 'json'

module OpenC3
  # A frontend runtime is the set of shared libraries tool-base serves to
  # tools, widgets and panels through the import map: vue, vuetify,
  # vue-router, pinia and the plugin API of @openc3/js-common and
  # @openc3/vue-common, in js/runtime/<runtime>/ (see viteRuntimePlugin.mjs
  # in @openc3/js-common). Runtimes are named vue<major>-vuetify<major>-v<n>.
  #
  # - tool-base's js/importmap.json maps the default runtime at the top level
  #   and scopes each runtime's folder to its own packages. ToolModel records
  #   the runtimes it serves when tool-base is installed.
  # - A tool, widget or panel build writes openc3-runtime.json (MANIFEST)
  #   naming the runtime it was built against, and its model records it when
  #   the plugin is installed. One that names no runtime, or one COSMOS
  #   doesn't support, isn't installed.
  # - /openc3-api/map.json scopes the folder of everything built against a
  #   runtime other than the default to that runtime's packages (scopes).
  module FrontendRuntime
    MANIFEST = 'openc3-runtime.json'
    NAME = /\Avue\d+-vuetify\d+-v\d+\z/
    RUNTIME_FOLDER = %r{\A/js/runtime/([^/]+)/\z}

    # The runtime a tool, widget or panel was built against, from the manifest
    # in its build folder, or nil if it has none
    def self.read_manifest(dir)
      path = File.join(dir, MANIFEST)
      return nil unless File.exist?(path)

      runtime = JSON.parse(File.read(path))['runtime']
      raise "#{MANIFEST} has an invalid runtime: #{runtime.inspect}" unless runtime.is_a?(String) && runtime.match?(NAME)

      runtime
    end

    # The runtimes a tool-base build serves, from its js/importmap.json:
    # { runtime name => its imports } and the default runtime's name, the
    # one the top-level imports point at
    def self.read_importmap(path)
      importmap = JSON.parse(File.read(path))
      runtimes = {}
      (importmap['scopes'] || {}).each do |scope, imports|
        match = RUNTIME_FOLDER.match(scope)
        runtimes[match[1]] = imports if match
      end
      # Runtimes can share packages (vue), so the default is the one whose
      # every package is the top-level one
      imports = importmap['imports'] || {}
      default = runtimes.keys.find { |name| runtimes[name].all? { |package, url| imports[package] == url } }
      return runtimes, default
    end

    # The tool (tool-base) that recorded the runtimes COSMOS serves, from
    # installed_tools, or nil
    def self.served(tools)
      tools.each_value.find { |tool| tool['runtimes'] }
    end

    # ToolModel.all. Validating a plugin has to work without a running COSMOS,
    # so then this is empty and any runtime is accepted. An install raises.
    def self.installed_tools(validate_only:)
      ToolModel.all
    rescue Redis::BaseConnectionError
      raise unless validate_only

      {}
    end

    # The runtime a tool, widget or panel was built against. Raises if its
    # build doesn't name one, or if COSMOS records the runtimes it supports and
    # this isn't one of them. description names what is being installed, e.g.
    # "Tool DEMO".
    def self.read_supported(dir, description, tools)
      runtime = read_manifest(dir)
      supported = served(tools)&.dig('runtimes')&.keys
      return runtime if runtime && (supported.nil? || supported.include?(runtime))

      list = "This COSMOS supports #{supported.join(', ')}." if supported
      problem =
        if runtime
          "#{description} was built against #{runtime}, a frontend runtime that this COSMOS doesn't support."
        else
          "#{description} doesn't name a frontend runtime."
        end
      raise [
        problem,
        "Add runtimeManifestPlugin({ runtime: '<name>' }) from @openc3/js-common/viteRuntimePlugin to its vite config and rebuild it.",
        list,
        'See https://docs.openc3.com/docs/guides/frontend-architecture',
      ].compact.join(' ')
    end

    # Import map scopes that resolve the shared packages of everything built
    # against a runtime other than the default to that runtime's copies.
    # tools, widgets and panels are the as_json hashes of their models.
    def self.scopes(tools:, widgets:, panels:)
      base = served(tools)
      return {} unless base

      result = {}
      add = lambda do |runtime, folder|
        return if runtime.nil? || runtime == base['default_runtime']

        imports = base['runtimes'][runtime]
        # A runtime COSMOS stopped serving falls back to the default
        result["/tools/#{folder}/"] = imports if imports
      end
      tools.each_value { |tool| add.call(tool['runtime'], tool['folder_name']) if tool['folder_name'] }
      # WidgetModel installs WIDGET BIG as widgets/BigWidget/BigWidget.js
      widgets.each_value { |widget| add.call(widget['runtime'], "widgets/#{widget['name'].capitalize}Widget") }
      panels.each_value { |panel| add.call(panel['runtime'], "panels/#{panel['name']}") }
      result
    end
  end
end
