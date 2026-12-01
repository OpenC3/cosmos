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

require 'fileutils'
require 'open3'
require 'set'
require 'openc3/utilities/process_manager'
require 'openc3/utilities/pypi_url'
require 'openc3/utilities/python_venv'
require 'openc3/api/api'
require 'pathname'
require 'json'

module OpenC3
  # This class acts like a Model but doesn't inherit from Model because it doesn't
  # actual interact with the Store (Redis). Instead we implement names, get, put
  # and destroy to allow interaction with python package files from the PluginModel and
  # the PackagesController.
  class PythonPackageModel
    extend Api

    DIST_INFO =  '.dist-info'
    PLUGIN_VENVS_DIR = PythonVenv::PLUGIN_VENVS_DIR # Per-plugin isolated venvs created by uvinstall
    SYSTEM_VENV_DIR = '/openc3/python/.venv'       # Core openc3 Python library venv (read-only)
    DEFAULT_UV_CACHE_DIR = '/gems/uv'              # UV wheel cache, seeded from the Docker image at init
    UPLOADS_DIR_NAME = 'uploads'                   # Subdirectory under UV cache for uploaded .whl files
    # UV cache wheel buckets keyed by a digest of their source, one level deeper than pypi/
    HASHED_UV_BUCKETS = %w(index url path).freeze

    # Normalize a package name to lowercase with hyphens (PEP 503 canonical form)
    def self.normalize_pkg_name(name)
      name.tr('_', '-').downcase
    end

    # Parse a PEP 427 wheel filename into [normalized_name, version].
    # Handles browser-appended duplicate suffixes like "(1)" on the stem.
    # Returns nil for non-wheel files or malformed names.
    # Example: "numpy-2.4.6-cp312-cp312-musllinux_1_2_aarch64.whl" => ["numpy", "2.4.6"]
    def self.parse_wheel_filename(filename)
      # Strip browser duplicate suffixes like " (1)" before the .whl extension
      # Two steps to avoid any space quantifier in the regex:
      # 1. Remove "(N).whl" at end, replacing with just ".whl"
      # 2. Clean up leftover spaces before .whl with rstrip
      clean = filename.sub(/\(\d+\)\.whl\z/i, '.whl')
      clean = "#{clean.chomp('.whl').rstrip}.whl" if clean.end_with?('.whl')
      return nil unless clean.end_with?('.whl')

      # PEP 427: {name}-{version}(-{build})?-{python}-{abi}-{platform}.whl
      # We need at least name-version-python-abi-platform (5 segments)
      stem = clean.chomp('.whl')
      parts = stem.split('-')
      return nil if parts.length < 5

      # The version is always the second segment; everything before it is the name
      # (some packages have hyphens in their name that become underscores in the wheel)
      # PEP 427 guarantees: last 3 segments are python-abi-platform,
      # optional build tag before those, then version, then name (may have multiple segments)
      # Simplest reliable approach: version is always at index 1
      name = normalize_pkg_name(parts[0])
      version = parts[1]

      # Sanity check: version should start with a digit
      return nil unless version.match?(/\A\d/)

      [name, version]
    end

    # @param scope [String] only plugin venvs in this scope are listed
    def self.names(scope:)
      result = {}

      # Collect all packages available in the UV download cache
      # This includes system packages (seeded from the Docker image) plus
      # any additional packages downloaded during plugin installs
      cached = cached_packages
      result['cached'] = cached.sort unless cached.empty?

      # Collect packages from per-plugin venvs
      each_scope_venv(scope) do |plugin_name, venv_dir|
        # Always include plugin venvs even if empty so they remain visible
        # in the Admin UI and selectable as install targets
        packages = packages_in_venv(venv_dir)
        result[plugin_name] = packages.sort
      end

      # Also collect packages from the shared venv for backwards compatibility
      shared_packages = shared_venv_packages
      result['shared'] = shared_packages.sort unless shared_packages.empty?

      return result
    end

    # List packages in a specific venv by scanning dist-info directories.
    # Returns normalized names (lowercase, hyphens) for consistent display.
    def self.packages_in_venv(venv_dir)
      packages = []
      # Look for site-packages in the venv's lib directory
      Dir.glob("#{venv_dir}/lib/*/site-packages").each do |site_packages|
        next unless File.directory?(site_packages)
        Pathname.new(site_packages).children.each do |child|
          if child.directory? && File.extname(child) == DIST_INFO
            raw_name = File.basename(child, DIST_INFO)
            # Normalize: split name from version, normalize name, rejoin
            match = raw_name.match(/\A(.+?)-(\d.*)/)
            if match
              packages << "#{normalize_pkg_name(match[1])}-#{match[2]}"
            else
              packages << normalize_pkg_name(raw_name)
            end
          end
        end
      end
      packages
    end

    # List packages in the system venv (/openc3/python/.venv)
    def self.system_venv_packages
      packages_in_venv(SYSTEM_VENV_DIR)
    end

    # List unique packages in the UV download cache.
    # UV cache structure for PyPI: wheels-v<N>/pypi/<package-name>/<version-pytag-abitag-platform>
    # e.g. wheels-v6/pypi/numpy/2.4.6-cp312-cp312-musllinux_1_2_aarch64
    # Every other index (a PYPI_URL mirror, a private index, or the find-links
    # directory of a plugin's bundled wheels) is filed one level deeper under a
    # hash of its URL: wheels-v<N>/index/<digest>/<package-name>/<version-entry>
    # Also scans the uploads/ subdirectory for user-uploaded .whl files.
    def self.cached_packages
      cache_dir = ENV.fetch('UV_CACHE_DIR', DEFAULT_UV_CACHE_DIR)
      return [] unless File.directory?(cache_dir)

      packages = Set.new
      add_version_entry = lambda do |entry|
        basename = File.basename(entry)
        # Skip UV metadata sidecar files (.http, .msgpack)
        next if basename.end_with?('.http', '.msgpack')

        # Version entries start with a digit
        match = basename.match(/\A(\d[^-]*)/)
        next unless match

        # Parent directory name is the package name
        pkg_name = File.basename(File.dirname(entry)).tr('_', '-').downcase
        packages.add("#{pkg_name}-#{match[1]}")
      end
      # Glob 4 levels deep: wheels-v<N>/<bucket>/<package-name or digest>/<version-entry or package-name>
      Dir.glob("#{cache_dir}/wheels-v*/*/*/*").each do |entry|
        bucket = File.basename(File.dirname(File.dirname(entry)))
        if HASHED_UV_BUCKETS.include?(bucket)
          # entry is <bucket>/<digest>/<package-name>; its children are the versions
          next unless File.directory?(entry)

          Dir.children(entry).each { |child| add_version_entry.call(File.join(entry, child)) }
        else
          add_version_entry.call(entry)
        end
      end

      # Scan uploaded wheels stored at <cache_dir>/uploads/*.whl
      uploads_dir = File.join(cache_dir, UPLOADS_DIR_NAME)
      if File.directory?(uploads_dir)
        Dir.glob("#{uploads_dir}/*.whl").each do |whl_path|
          parsed = parse_wheel_filename(File.basename(whl_path))
          next unless parsed

          packages.add("#{parsed[0]}-#{parsed[1]}")
        end
      end

      packages.to_a
    end

    # List packages in the shared venv (backwards compatibility)
    def self.shared_venv_packages
      packages = []
      pythonuserbase = ENV.fetch('PYTHONUSERBASE', nil)
      return packages unless pythonuserbase

      paths = Dir.glob("#{pythonuserbase}/lib/*")
      paths.each do |path|
        site_packages = File.join(path, 'site-packages')
        next unless File.directory?(site_packages)
        Pathname.new(site_packages).children.each do |child|
          if child.directory? && File.extname(child) == DIST_INFO
            packages << File.basename(child, DIST_INFO)
          end
        end
      end
      packages
    end

    def self.get(name)
      path = "#{ENV.fetch('PYTHONUSERBASE', nil)}/cache"
      FileUtils.mkdir_p(path) unless Dir.exist?(path)
      result = Pathname.new(path).children.select { |c| c.file? and File.basename(c, File.extname(c)) == name }
      if result.length > 0
        return result[0] if File.exist?(result[0])
      end
      raise "Package '#{name}' not found"
    end

    def self.put(package_file_path, package_install: true, scope:, plugin: nil)
      # Reject a bad venv name before the upload is copied into the shared cache
      plugin_venv_dir(plugin, scope: scope) if plugin
      if File.file?(package_file_path)
        package_filename = File.basename(package_file_path)
        FileUtils.mkdir_p("#{ENV.fetch('PYTHONUSERBASE')}/cache") unless Dir.exist?("#{ENV.fetch('PYTHONUSERBASE')}/cache")
        cache_path = "#{ENV.fetch('PYTHONUSERBASE')}/cache/#{File.basename(package_file_path)}"
        FileUtils.cp(package_file_path, cache_path)

        # Copy uploaded .whl files to the UV uploads directory so they appear
        # in the "Cached" section of the Admin Packages UI
        if package_filename.end_with?('.whl')
          uploads_dir = File.join(ENV.fetch('UV_CACHE_DIR', DEFAULT_UV_CACHE_DIR), UPLOADS_DIR_NAME)
          FileUtils.mkdir_p(uploads_dir)
          FileUtils.cp(package_file_path, File.join(uploads_dir, package_filename))
        end

        if package_install
          return self.install(cache_path, scope: scope, plugin: plugin)
        end
      else
        message = "Package file #{package_file_path} does not exist!"
        Logger.error message
        raise message
      end
      return nil
    end

    # Install a Python package via pipinstall. When +plugin+ is provided, the
    # package is installed into that plugin's per-plugin venv instead of the
    # shared PYTHONUSERBASE. This is used by the Admin Packages tab when a user
    # selects a specific plugin venv as the install target.
    def self.install(name_or_path, scope:, plugin: nil)
      if File.exist?(name_or_path)
        package_file_path = name_or_path
      else
        package_file_path = get(name_or_path)
      end
      package_filename = File.basename(package_file_path)
      begin
        pypi_url = PypiUrl.index_url(get_setting('pypi_url', scope: scope))
      rescue => e
        Logger.error("Failed to retrieve pypi_url: #{e.formatted}")
      ensure
        if pypi_url.nil?
          # If Redis isn't running try the ENV, then simply pypi.org/simple
          pypi_url = PypiUrl.index_url(ENV.fetch('PYPI_URL', nil))
          pypi_url ||= PypiUrl::DEFAULT
        end
      end
      pypi_url = PypiUrl.validate(pypi_url)
      Logger.info "Installing python package: #{name_or_path}"
      pip_args = PypiUrl.build_args(pypi_url) + [package_file_path]
      spawn_env = {}
      if plugin
        spawn_env['PIPINSTALL_VENV'] = plugin_venv_dir(plugin, scope: scope)
        # The install runs in the background, so pipinstall does the purge that
        # PluginModel.install_phase2 does with PythonVenv.purge_reserved_packages
        spawn_env['PIPINSTALL_RESERVED_PACKAGES'] = PythonVenv::RESERVED_PACKAGES.join(' ')
      end
      result = OpenC3::ProcessManager.instance.spawn(["/openc3/bin/pipinstall"] + pip_args, "package_install", package_filename, Time.now + 3600.0, scope: scope, env: spawn_env)
      return result.name
    end

    # Uninstall a Python package. When +plugin+ is provided, the package is
    # removed from that plugin's per-plugin venv; otherwise from the shared venv.
    def self.destroy(name, scope:, plugin: nil)
      package_name, version = self.extract_name_and_version(name)
      Logger.info "Uninstalling package: #{name}"
      pip_args = [package_name]
      spawn_env = {}
      spawn_env['PIPINSTALL_VENV'] = plugin_venv_dir(plugin, scope: scope) if plugin
      result = OpenC3::ProcessManager.instance.spawn(["/openc3/bin/pipuninstall"] + pip_args, "package_uninstall", name, Time.now + 3600.0, scope: scope, env: spawn_env)
      return result.name
    end

    # Returns a hash of plugin_name => "uv pip list" text output for each plugin
    # venv in +scope+.
    def self.trees(scope:)
      result = {}

      each_scope_venv(scope) do |plugin_name, venv_dir|
        stdout, status = Open3.capture2('uv', 'pip', 'list', '--python', venv_dir)
        if status.success? && stdout.lines.length > 2
          result[plugin_name] = stdout.rstrip
        end
      end

      result
    end

    # Yield the directory name and .venv path of each plugin venv in +scope+.
    # Venv directories are named "<scope>__<plugin>" by
    # PluginModel.plugin_venv_name, so the prefix keeps each scope's venvs to
    # itself, the same way ScriptsController#plugin_python_venvs does.
    def self.each_scope_venv(scope)
      return unless File.directory?(PLUGIN_VENVS_DIR)

      prefix = "#{scope}__".tr('^a-zA-Z0-9_-', '_')
      Dir.glob("#{PLUGIN_VENVS_DIR}/*/").each do |plugin_dir|
        plugin_name = File.basename(plugin_dir)
        next unless plugin_name.start_with?(prefix)

        venv_dir = File.join(plugin_dir, '.venv')
        next unless File.directory?(venv_dir)

        yield plugin_name, venv_dir
      end
    end
    private_class_method :each_scope_venv

    # The .venv path for a plugin venv named by the client. The name must be one
    # PluginModel.plugin_venv_name could have built for this scope, which keeps
    # it inside PLUGIN_VENVS_DIR and out of other scopes' venvs.
    def self.plugin_venv_dir(plugin, scope:)
      plugin = plugin.to_s
      prefix = "#{scope}__".tr('^a-zA-Z0-9_-', '_')
      unless plugin == plugin.tr('^a-zA-Z0-9_-', '_') && plugin.start_with?(prefix) && plugin.length > prefix.length
        raise "Plugin '#{plugin}' is not a python venv in scope #{scope}"
      end

      "#{PLUGIN_VENVS_DIR}/#{plugin}/.venv"
    end
    private_class_method :plugin_venv_dir

    def self.extract_name_and_version(name)
      split_name = name.split('-')
      if split_name.length > 1
        package_name = split_name[0..-2].join('-')
        version = File.basename(split_name[-1], DIST_INFO)
      else
        package_name = name
        version = "Unknown"
      end

      return package_name, version
    end
  end
end
