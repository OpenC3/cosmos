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

require 'open3'
require 'openc3/models/target_model'
require 'openc3/utilities/target_file'

module OpenC3
  module PythonVenv
    PLUGIN_VENVS_DIR = '/gems/plugin_venvs'

    # uvinstall writes this into a plugin's venv root, next to .venv, once the
    # install succeeds. A .venv without it is partial (see complete_venv).
    UV_MARKER = '.uv_managed'

    # Shared user site-packages directory used by plugins that predate the
    # per-plugin UV venvs. Every caller that falls back off a plugin venv points
    # PYTHONUSERBASE here, so keep it in one place rather than repeating the
    # literal in script.rb, running_script.rb, microservice_operator.rb and
    # microservice_model.rb.
    DEFAULT_PYTHONUSERBASE = '/gems/python_packages'

    # Packages a plugin venv must never supply itself. The scripts and
    # microservices that use a plugin venv still run the base venv's Python
    # binary, and CPython searches every PYTHONPATH entry ahead of the running
    # venv's own site-packages. A plugin that declares openc3 as a dependency
    # would therefore shadow the system library with its own copy, silently
    # swapping the API client the script talks to COSMOS with. Reordering
    # PYTHONPATH cannot fix this - the whole variable outranks the base venv -
    # so the copy is removed at install time instead.
    RESERVED_PACKAGES = ['openc3'].freeze

    # Resolve a script's plugin venv and expose its packages to a child process.
    # Returns the venv path when configured, or nil when the system environment
    # should be used.
    def self.configure_for_script(environment, name:, scope:, python_venv: nil)
      venv_dir = resolve_script_venv(name: name, scope: scope, python_venv: python_venv)
      return nil unless venv_dir

      configure_environment(environment, venv_dir)
      venv_dir
    end

    def self.configure_environment(environment, venv_dir)
      environment['VIRTUAL_ENV'] = venv_dir
      environment['PATH'] = "#{venv_dir}/bin:#{ENV.fetch('PATH', '')}"
      environment['PYTHONUSERBASE'] = venv_dir

      site_packages = Dir.glob("#{venv_dir}/lib/python*/site-packages").first
      # Prefer a PYTHONPATH the caller already seeded on `environment` over the
      # ambient one. Script.process_suite sets it to ENV['PYTHONPATH'] || '.'
      # before calling here, and reading ENV directly would drop that value.
      existing_pythonpath = environment['PYTHONPATH'] || ENV.fetch('PYTHONPATH', '')
      if site_packages
        environment['PYTHONPATH'] = existing_pythonpath.empty? ? site_packages : "#{site_packages}:#{existing_pythonpath}"
      else
        environment['PYTHONPATH'] = existing_pythonpath.empty? ? nil : existing_pythonpath
      end

      environment
    end

    # Remove any RESERVED_PACKAGES a plugin installed into its own venv.
    # Returns the names that were removed so callers can report them.
    def self.purge_reserved_packages(venv_dir)
      return [] if venv_dir.nil? || venv_dir.empty?

      purged = []
      RESERVED_PACKAGES.each do |package|
        next unless package_installed?(venv_dir, package)

        Logger.warn("Plugin venv #{venv_dir} declares '#{package}', which would shadow the " \
                    "system library. Removing it; the plugin will use the system #{package}.")
        _output, status = Open3.capture2e('uv', 'pip', 'uninstall', '--python', venv_dir, package)
        if status.success?
          purged << package
        else
          Logger.error("Failed to remove '#{package}' from plugin venv #{venv_dir}")
        end
      end
      purged
    rescue => e
      Logger.error("Could not purge reserved packages from #{venv_dir}: #{e.message}")
      []
    end

    def self.package_installed?(venv_dir, package)
      _output, status = Open3.capture2e('uv', 'pip', 'show', '--python', venv_dir, package)
      status.success?
    end
    private_class_method :package_installed?

    # The folder name of a plugin's venv root under PLUGIN_VENVS_DIR,
    # "<scope>__<plugin>", with every character outside [a-zA-Z0-9_-] replaced
    # by '_'. The result has no path separators or glob metacharacters.
    def self.venv_name(scope:, plugin_name:)
      sanitize_name("#{scope}__#{plugin_name}")
    end

    # The prefix every venv name in +scope+ starts with. Matching on it keeps
    # each scope's venvs private to that scope.
    def self.scope_prefix(scope)
      sanitize_name("#{scope}__")
    end

    # True when +name+ is a venv name venv_name could have built for +scope+.
    # Use it to check a client-supplied name before turning it into a path.
    def self.scope_venv_name?(name, scope)
      prefix = scope_prefix(scope)
      name == sanitize_name(name) && name.start_with?(prefix) && name.length > prefix.length
    end

    # A plugin's venv root: holds .venv, UV_MARKER, and uvinstall's
    # pyproject.toml and uv.lock
    def self.venv_root(venv_name)
      File.join(PLUGIN_VENVS_DIR, venv_name)
    end

    def self.venv_dir(venv_name)
      File.join(venv_root(venv_name), '.venv')
    end

    def self.marker_path(venv_name)
      File.join(venv_root(venv_name), UV_MARKER)
    end

    def self.plugin_venv_path(scope:, plugin_name:)
      complete_venv(venv_name(scope: scope, plugin_name: plugin_name))
    end

    # The .venv under PLUGIN_VENVS_DIR/<venv_name>, or nil unless uvinstall
    # finished it. uvinstall creates .venv before it installs anything and
    # writes UV_MARKER only on success, so a venv without the marker is
    # partial. Putting it first on PYTHONPATH would shadow the shared packages
    # with whatever versions the failed install got in.
    def self.complete_venv(venv_name)
      candidate = venv_dir(venv_name)
      return nil unless File.directory?(candidate)
      return nil unless File.exist?(marker_path(venv_name))

      candidate
    end

    def self.sanitize_name(name)
      name.tr('^a-zA-Z0-9_-', '_')
    end
    private_class_method :sanitize_name

    def self.resolve_script_venv(name:, scope:, python_venv: nil)
      target_name = name.split('/')[0].to_s.upcase
      if target_name == TargetFile::TEMP_FOLDER && python_venv
        # File.basename strips directory components; the sanitize then
        # whitelists the name down to the character set venv_name builds it
        # from. That leaves no path separators and no glob metacharacters, so
        # the value cannot escape PLUGIN_VENVS_DIR or widen the Dir.glob in
        # configure_environment.
        safe_name = sanitize_name(File.basename(python_venv.to_s))
        # The venv name is client-supplied, so it must also be confined to the
        # caller's scope; without this check a user in one scope could name
        # another scope's venv and run against its packages.
        return nil unless scope_venv_name?(safe_name, scope)

        return complete_venv(safe_name)
      else
        target_info = TargetModel.get(name: target_name, scope: scope)
        if target_info && target_info['plugin']
          return plugin_venv_path(scope: scope, plugin_name: target_info['plugin'])
        end
      end
      nil
    rescue => e
      Logger.debug("Could not resolve plugin venv for script '#{name}': #{e.message}")
      nil
    end
    private_class_method :resolve_script_venv
  end
end
