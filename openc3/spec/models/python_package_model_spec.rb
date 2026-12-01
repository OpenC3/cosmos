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

require 'spec_helper'
require 'openc3/models/python_package_model'

module OpenC3
  describe PythonPackageModel do
    # ProcessManager#spawn is the only observable effect of .install and
    # .destroy, so the examples for both go through this: it stubs the manager,
    # captures the single spawn, and hands back what the model passed to it.
    #
    # @return [Array(Array<String>, Hash)] the argv and the keyword arguments
    def capture_spawn
      captured = nil
      pm = double("process_manager")
      allow(OpenC3::ProcessManager).to receive(:instance).and_return(pm)
      expect(pm).to receive(:spawn) do |cmd, _type, _detail, _expires, **kw|
        captured = [cmd, kw]
        double("process", name: "process_123")
      end
      yield
      captured
    end

    # .names and .trees both walk PLUGIN_VENVS_DIR the same way, so the walk is
    # stubbed here and each example is left with what it actually asserts.
    #
    # @param plugins [Hash{String => Array<String>, nil}, nil] plugin name to the
    #   packages in its venv; a nil value is a plugin directory with no .venv,
    #   and nil in place of the hash is no plugin venvs directory at all
    # @param partial [Array<String>] plugins whose .venv has no .uv_managed
    #   marker, which uvinstall writes only once the install finishes
    def stub_plugin_venvs(plugins, partial = [])
      if plugins.nil?
        allow(File).to receive(:directory?).with(PythonPackageModel::PLUGIN_VENVS_DIR).and_return(false)
        return
      end

      allow(File).to receive(:directory?).with(PythonPackageModel::PLUGIN_VENVS_DIR).and_return(true)
      allow(Dir).to receive(:glob).with("#{PythonPackageModel::PLUGIN_VENVS_DIR}/*/").and_return(
        plugins.keys.map { |name| "/gems/plugin_venvs/#{name}/" }
      )
      allow(File).to receive(:exist?).and_call_original
      plugins.each do |name, packages|
        venv = "/gems/plugin_venvs/#{name}/.venv"
        allow(File).to receive(:directory?).with(venv).and_return(!packages.nil?)
        allow(File).to receive(:exist?).with("/gems/plugin_venvs/#{name}/.uv_managed").and_return(!partial.include?(name))
        allow(PythonPackageModel).to receive(:packages_in_venv).with(venv).and_return(packages) if packages
      end
    end

    describe ".names" do
      before(:each) do
        allow(PythonPackageModel).to receive(:cached_packages).and_return([])
      end

      it "returns empty hash when no cache or plugin venvs exist" do
        stub_plugin_venvs(nil)
        allow(ENV).to receive(:[]).and_call_original
        allow(ENV).to receive(:[]).with('PYTHONUSERBASE').and_return(nil)

        result = PythonPackageModel.names(scope: "DEFAULT")
        expect(result).to eq({})
      end

      it "includes cached packages under 'cached' key when present" do
        allow(PythonPackageModel).to receive(:cached_packages).and_return(["numpy-2.4.6", "requests-2.34.2"])
        stub_plugin_venvs(nil)
        allow(PythonPackageModel).to receive(:shared_venv_packages).and_return([])

        result = PythonPackageModel.names(scope: "DEFAULT")
        expect(result["cached"]).to eq(["numpy-2.4.6", "requests-2.34.2"])
      end

      it "omits cached key when UV cache has no packages" do
        stub_plugin_venvs(nil)
        allow(PythonPackageModel).to receive(:shared_venv_packages).and_return([])

        result = PythonPackageModel.names(scope: "DEFAULT")
        expect(result).not_to have_key("cached")
      end

      it "places cached key before plugin keys" do
        allow(PythonPackageModel).to receive(:cached_packages).and_return(["numpy-2.0.0"])
        stub_plugin_venvs("DEFAULT__demo" => ["requests-2.31.0"])
        allow(PythonPackageModel).to receive(:shared_venv_packages).and_return([])

        result = PythonPackageModel.names(scope: "DEFAULT")
        expect(result.keys.first).to eq("cached")
      end

      it "collects packages from per-plugin venvs" do
        stub_plugin_venvs("DEFAULT__demo" => ["numpy-2.0.0", "requests-2.31.0"], "DEFAULT__other" => ["boto3-1.28.0"])

        allow(PythonPackageModel).to receive(:shared_venv_packages).and_return([])

        result = PythonPackageModel.names(scope: "DEFAULT")
        expect(result["DEFAULT__demo"]).to eq(["numpy-2.0.0", "requests-2.31.0"])
        expect(result["DEFAULT__other"]).to eq(["boto3-1.28.0"])
      end

      it "includes shared venv packages under 'shared' key when present" do
        stub_plugin_venvs(nil)
        allow(PythonPackageModel).to receive(:shared_venv_packages).and_return(["requests-2.31.0", "flask-3.0.0"])

        result = PythonPackageModel.names(scope: "DEFAULT")
        expect(result["shared"]).to eq(["flask-3.0.0", "requests-2.31.0"])
      end

      it "omits shared key when shared venv has no packages" do
        stub_plugin_venvs(nil)
        allow(PythonPackageModel).to receive(:shared_venv_packages).and_return([])

        result = PythonPackageModel.names(scope: "DEFAULT")
        expect(result).not_to have_key("shared")
      end

      # Venv directories are named "<scope>__<plugin>". Admin > Packages must
      # show and target only the venvs in the scope it is looking at.
      it "lists only the plugin venvs in the requested scope" do
        stub_plugin_venvs("DEFAULT__demo" => ["numpy-2.0.0"], "OTHER__secret" => ["boto3-1.28.0"])
        allow(PythonPackageModel).to receive(:shared_venv_packages).and_return([])

        expect(PythonPackageModel.names(scope: "DEFAULT").keys).to eq(["DEFAULT__demo"])
        expect(PythonPackageModel.names(scope: "OTHER").keys).to eq(["OTHER__secret"])
      end

      it "skips plugin dirs that lack a .venv subdirectory" do
        stub_plugin_venvs("DEFAULT__incomplete" => nil)
        allow(PythonPackageModel).to receive(:shared_venv_packages).and_return([])

        result = PythonPackageModel.names(scope: "DEFAULT")
        expect(result).not_to have_key("DEFAULT__incomplete")
      end

      # Scripts and microservices never use a venv uvinstall didn't finish, so
      # Admin must not offer it as an upload target
      it "skips a venv that uvinstall did not finish" do
        stub_plugin_venvs({ "DEFAULT__demo" => ["numpy-2.0.0"], "DEFAULT__partial" => ["numpy-2.0.0"] },
                          ["DEFAULT__partial"])
        allow(PythonPackageModel).to receive(:shared_venv_packages).and_return([])

        expect(PythonPackageModel.names(scope: "DEFAULT").keys).to eq(["DEFAULT__demo"])
      end

      # Scope "DEFAULT_" is valid, and its venvs ("DEFAULT___demo") also start
      # with scope "DEFAULT"'s "DEFAULT__" prefix
      it "keeps a scope ending in '_' and the scope without it apart" do
        stub_plugin_venvs("DEFAULT__demo" => ["numpy-2.0.0"], "DEFAULT___demo" => ["boto3-1.28.0"])
        allow(PythonPackageModel).to receive(:shared_venv_packages).and_return([])

        expect(PythonPackageModel.names(scope: "DEFAULT").keys).to eq(["DEFAULT__demo"])
        expect(PythonPackageModel.names(scope: "DEFAULT_").keys).to eq(["DEFAULT___demo"])
      end
    end

    describe ".system_venv_packages" do
      it "delegates to packages_in_venv with SYSTEM_VENV_DIR" do
        expect(PythonPackageModel).to receive(:packages_in_venv).with(PythonPackageModel::SYSTEM_VENV_DIR).and_return(["boto3-1.36.13"])
        result = PythonPackageModel.system_venv_packages
        expect(result).to eq(["boto3-1.36.13"])
      end
    end

    describe ".cached_packages" do
      it "returns empty array when UV cache directory does not exist" do
        allow(ENV).to receive(:fetch).with('UV_CACHE_DIR', PythonPackageModel::DEFAULT_UV_CACHE_DIR).and_return('/gems/uv')
        allow(File).to receive(:directory?).with('/gems/uv').and_return(false)

        result = PythonPackageModel.cached_packages
        expect(result).to eq([])
      end

      it "extracts package names and versions from cached wheel entries" do
        allow(ENV).to receive(:fetch).with('UV_CACHE_DIR', PythonPackageModel::DEFAULT_UV_CACHE_DIR).and_return('/gems/uv')
        allow(File).to receive(:directory?).with('/gems/uv').and_return(true)
        allow(File).to receive(:directory?).with('/gems/uv/uploads').and_return(false)
        allow(Dir).to receive(:glob).with("/gems/uv/wheels-v*/*/*/*").and_return([
          "/gems/uv/wheels-v6/pypi/numpy/2.4.6-cp312-cp312-musllinux_1_2_aarch64",
          "/gems/uv/wheels-v6/pypi/numpy/2.4.6-cp312-cp312-musllinux_1_2_aarch64.http",
          "/gems/uv/wheels-v6/pypi/requests/2.34.2-py3-none-any",
          "/gems/uv/wheels-v6/pypi/requests/2.34.2-py3-none-any.http",
          "/gems/uv/wheels-v6/pypi/boto3/1.43.17-py3-none-any",
        ])

        result = PythonPackageModel.cached_packages
        expect(result).to contain_exactly("numpy-2.4.6", "requests-2.34.2", "boto3-1.43.17")
      end

      it "normalizes underscores to hyphens and lowercases package directory names" do
        allow(ENV).to receive(:fetch).with('UV_CACHE_DIR', PythonPackageModel::DEFAULT_UV_CACHE_DIR).and_return('/gems/uv')
        allow(File).to receive(:directory?).with('/gems/uv').and_return(true)
        allow(File).to receive(:directory?).with('/gems/uv/uploads').and_return(false)
        allow(Dir).to receive(:glob).with("/gems/uv/wheels-v*/*/*/*").and_return([
          "/gems/uv/wheels-v6/pypi/typing_extensions/4.15.0-py3-none-any",
        ])

        result = PythonPackageModel.cached_packages
        expect(result).to eq(["typing-extensions-4.15.0"])
      end

      it "deduplicates multiple platform variants and lists multiple versions" do
        allow(ENV).to receive(:fetch).with('UV_CACHE_DIR', PythonPackageModel::DEFAULT_UV_CACHE_DIR).and_return('/gems/uv')
        allow(File).to receive(:directory?).with('/gems/uv').and_return(true)
        allow(File).to receive(:directory?).with('/gems/uv/uploads').and_return(false)
        allow(Dir).to receive(:glob).with("/gems/uv/wheels-v*/*/*/*").and_return([
          "/gems/uv/wheels-v6/pypi/numpy/2.4.6-cp312-cp312-musllinux_1_2_aarch64",
          "/gems/uv/wheels-v6/pypi/numpy/2.4.4-cp312-cp312-musllinux_1_2_aarch64",
        ])

        result = PythonPackageModel.cached_packages
        expect(result).to contain_exactly("numpy-2.4.6", "numpy-2.4.4")
      end

      it "skips metadata files with dots in the basename" do
        allow(ENV).to receive(:fetch).with('UV_CACHE_DIR', PythonPackageModel::DEFAULT_UV_CACHE_DIR).and_return('/gems/uv')
        allow(File).to receive(:directory?).with('/gems/uv').and_return(true)
        allow(File).to receive(:directory?).with('/gems/uv/uploads').and_return(false)
        allow(Dir).to receive(:glob).with("/gems/uv/wheels-v*/*/*/*").and_return([
          "/gems/uv/wheels-v6/pypi/boto3/1.43.17-py3-none-any",
          "/gems/uv/wheels-v6/pypi/boto3/1.43.17-py3-none-any.http",
          "/gems/uv/wheels-v6/pypi/boto3/1.43.17-py3-none-any.msgpack",
        ])

        result = PythonPackageModel.cached_packages
        expect(result).to eq(["boto3-1.43.17"])
      end

      # Only PyPI gets a named bucket. uv files every other index under a hash
      # of its URL, one level deeper: wheels-v<N>/index/<digest>/<package>/<entry>.
      # That covers a PYPI_URL mirror, a private index, and the find-links
      # install of a plugin's bundled wheels (offline_install).
      it "includes wheels cached from indexes other than PyPI" do
        Dir.mktmpdir do |cache|
          FileUtils.mkdir_p("#{cache}/wheels-v8/pypi/six/1.16.0-py2.py3-none-any")
          FileUtils.mkdir_p("#{cache}/wheels-v8/index/d14eac693f2c86cb/charset-normalizer/3.5.3-cp313-cp313-manylinux_2_28_x86_64")
          File.write("#{cache}/wheels-v8/index/d14eac693f2c86cb/charset-normalizer/3.5.3-cp313-cp313-manylinux_2_28_x86_64.http", "")
          FileUtils.mkdir_p("#{cache}/wheels-v8/index/d14eac693f2c86cb/idna/3.20-py3-none-any")
          allow(ENV).to receive(:fetch).and_call_original
          allow(ENV).to receive(:fetch).with('UV_CACHE_DIR', PythonPackageModel::DEFAULT_UV_CACHE_DIR).and_return(cache)

          expect(PythonPackageModel.cached_packages).to contain_exactly("six-1.16.0", "charset-normalizer-3.5.3", "idna-3.20")
        end
      end

      it "includes uploaded wheels from the uploads directory" do
        allow(ENV).to receive(:fetch).with('UV_CACHE_DIR', PythonPackageModel::DEFAULT_UV_CACHE_DIR).and_return('/gems/uv')
        allow(File).to receive(:directory?).with('/gems/uv').and_return(true)
        allow(Dir).to receive(:glob).with("/gems/uv/wheels-v*/*/*/*").and_return([])
        allow(File).to receive(:directory?).with('/gems/uv/uploads').and_return(true)
        allow(Dir).to receive(:glob).with("/gems/uv/uploads/*.whl").and_return([
          "/gems/uv/uploads/my_custom_lib-1.0.0-py3-none-any.whl",
        ])

        result = PythonPackageModel.cached_packages
        expect(result).to eq(["my-custom-lib-1.0.0"])
      end

      it "deduplicates uploaded wheels against UV cache entries" do
        allow(ENV).to receive(:fetch).with('UV_CACHE_DIR', PythonPackageModel::DEFAULT_UV_CACHE_DIR).and_return('/gems/uv')
        allow(File).to receive(:directory?).with('/gems/uv').and_return(true)
        allow(Dir).to receive(:glob).with("/gems/uv/wheels-v*/*/*/*").and_return([
          "/gems/uv/wheels-v6/pypi/numpy/2.4.6-cp312-cp312-musllinux_1_2_aarch64",
        ])
        allow(File).to receive(:directory?).with('/gems/uv/uploads').and_return(true)
        allow(Dir).to receive(:glob).with("/gems/uv/uploads/*.whl").and_return([
          "/gems/uv/uploads/numpy-2.4.6-cp312-cp312-musllinux_1_2_aarch64.whl",
        ])

        result = PythonPackageModel.cached_packages
        expect(result).to eq(["numpy-2.4.6"])
      end

      it "skips non-wheel files in uploads directory" do
        allow(ENV).to receive(:fetch).with('UV_CACHE_DIR', PythonPackageModel::DEFAULT_UV_CACHE_DIR).and_return('/gems/uv')
        allow(File).to receive(:directory?).with('/gems/uv').and_return(true)
        allow(Dir).to receive(:glob).with("/gems/uv/wheels-v*/*/*/*").and_return([])
        allow(File).to receive(:directory?).with('/gems/uv/uploads').and_return(true)
        allow(Dir).to receive(:glob).with("/gems/uv/uploads/*.whl").and_return([])

        result = PythonPackageModel.cached_packages
        expect(result).to eq([])
      end

      it "skips uploads directory when it does not exist" do
        allow(ENV).to receive(:fetch).with('UV_CACHE_DIR', PythonPackageModel::DEFAULT_UV_CACHE_DIR).and_return('/gems/uv')
        allow(File).to receive(:directory?).with('/gems/uv').and_return(true)
        allow(Dir).to receive(:glob).with("/gems/uv/wheels-v*/*/*/*").and_return([
          "/gems/uv/wheels-v6/pypi/requests/2.34.2-py3-none-any",
        ])
        allow(File).to receive(:directory?).with('/gems/uv/uploads').and_return(false)

        result = PythonPackageModel.cached_packages
        expect(result).to eq(["requests-2.34.2"])
      end
    end

    describe ".parse_wheel_filename" do
      it "parses a standard wheel filename" do
        result = PythonPackageModel.parse_wheel_filename("numpy-2.4.6-cp312-cp312-musllinux_1_2_aarch64.whl")
        expect(result).to eq(["numpy", "2.4.6"])
      end

      it "normalizes underscores to hyphens in package name" do
        result = PythonPackageModel.parse_wheel_filename("my_custom_lib-1.0.0-py3-none-any.whl")
        expect(result).to eq(["my-custom-lib", "1.0.0"])
      end

      it "handles browser-appended duplicate suffixes" do
        result = PythonPackageModel.parse_wheel_filename("numpy-2.4.6-cp312-cp312-musllinux_1_2_aarch64 (1).whl")
        expect(result).to eq(["numpy", "2.4.6"])
      end

      it "returns nil for non-wheel files" do
        expect(PythonPackageModel.parse_wheel_filename("requests-2.31.0.tar.gz")).to be_nil
      end

      it "returns nil for malformed wheel names with too few segments" do
        expect(PythonPackageModel.parse_wheel_filename("bad-name.whl")).to be_nil
      end

      it "returns nil when version does not start with a digit" do
        expect(PythonPackageModel.parse_wheel_filename("pkg-abc-py3-none-any.whl")).to be_nil
      end
    end

    describe ".packages_in_venv" do
      it "finds .dist-info directories and returns package names" do
        venv_dir = "/gems/plugin_venvs/demo/.venv"
        site_packages = "#{venv_dir}/lib/python3.12/site-packages"

        allow(Dir).to receive(:glob).with("#{venv_dir}/lib/*/site-packages").and_return([site_packages])
        allow(File).to receive(:directory?).with(site_packages).and_return(true)

        numpy_dist = Pathname.new("#{site_packages}/numpy-2.0.0.dist-info")
        requests_dist = Pathname.new("#{site_packages}/requests-2.31.0.dist-info")
        some_package = Pathname.new("#{site_packages}/numpy")

        allow(Pathname).to receive(:new).with(site_packages).and_return(double("pathname", children: [numpy_dist, requests_dist, some_package]))
        allow(numpy_dist).to receive(:directory?).and_return(true)
        allow(requests_dist).to receive(:directory?).and_return(true)
        allow(some_package).to receive(:directory?).and_return(true)

        result = PythonPackageModel.packages_in_venv(venv_dir)
        expect(result).to contain_exactly("numpy-2.0.0", "requests-2.31.0")
      end

      it "returns empty array for venv with no packages" do
        venv_dir = "/gems/plugin_venvs/empty/.venv"
        allow(Dir).to receive(:glob).with("#{venv_dir}/lib/*/site-packages").and_return([])

        result = PythonPackageModel.packages_in_venv(venv_dir)
        expect(result).to eq([])
      end
    end

    describe ".shared_venv_packages" do
      it "reads from PYTHONUSERBASE environment variable" do
        allow(ENV).to receive(:fetch).and_call_original
        allow(ENV).to receive(:fetch).with('PYTHONUSERBASE', nil).and_return('/gems/python_packages')

        site_packages = "/gems/python_packages/lib/python3.12/site-packages"
        allow(Dir).to receive(:glob).with("/gems/python_packages/lib/*").and_return(["/gems/python_packages/lib/python3.12"])
        allow(File).to receive(:directory?).with(site_packages).and_return(true)

        requests_dist = Pathname.new("#{site_packages}/requests-2.31.0.dist-info")
        allow(Pathname).to receive(:new).with(site_packages).and_return(double("pathname", children: [requests_dist]))
        allow(requests_dist).to receive(:directory?).and_return(true)

        result = PythonPackageModel.shared_venv_packages
        expect(result).to eq(["requests-2.31.0"])
      end

      it "returns empty array when PYTHONUSERBASE is nil" do
        allow(ENV).to receive(:fetch).and_call_original
        allow(ENV).to receive(:fetch).with('PYTHONUSERBASE', nil).and_return(nil)

        result = PythonPackageModel.shared_venv_packages
        expect(result).to eq([])
      end
    end

    describe ".put" do
      before(:each) do
        # DEFAULT__demo is a venv uvinstall finished
        allow(PythonVenv).to receive(:complete_venv).and_call_original
        allow(PythonVenv).to receive(:complete_venv).with("DEFAULT__demo").and_return("/gems/plugin_venvs/DEFAULT__demo/.venv")
        @temp_dir = Dir.mktmpdir
        allow(ENV).to receive(:fetch).and_call_original
        allow(ENV).to receive(:fetch).with('PYTHONUSERBASE').and_return(@temp_dir)
        allow(ENV).to receive(:fetch).with('UV_CACHE_DIR', PythonPackageModel::DEFAULT_UV_CACHE_DIR).and_return(@temp_dir)
      end

      after(:each) do
        FileUtils.remove_entry_secure(@temp_dir)
      end

      it "copies .whl files to the UV uploads directory" do
        whl_file = File.join(@temp_dir, "my_lib-1.0.0-py3-none-any.whl")
        File.write(whl_file, "fake wheel content")
        allow(PythonPackageModel).to receive(:install).and_return("process_name")

        PythonPackageModel.put(whl_file, scope: "DEFAULT")

        uploads_path = File.join(@temp_dir, PythonPackageModel::UPLOADS_DIR_NAME, "my_lib-1.0.0-py3-none-any.whl")
        expect(File.exist?(uploads_path)).to be true
      end

      it "does not copy non-whl files to the uploads directory" do
        tar_file = File.join(@temp_dir, "my_lib-1.0.0.tar.gz")
        File.write(tar_file, "fake tarball content")
        allow(PythonPackageModel).to receive(:install).and_return("process_name")

        PythonPackageModel.put(tar_file, scope: "DEFAULT")

        uploads_dir = File.join(@temp_dir, PythonPackageModel::UPLOADS_DIR_NAME)
        expect(File.directory?(uploads_dir)).to be false
      end

      it "raises when the package file does not exist" do
        allow(OpenC3::Logger).to receive(:error)
        expect { PythonPackageModel.put("/nonexistent/file.whl", scope: "DEFAULT") }.to raise_error(/does not exist/)
      end

      it "forwards plugin parameter to install" do
        whl_file = File.join(@temp_dir, "my_lib-1.0.0-py3-none-any.whl")
        File.write(whl_file, "fake wheel content")
        expect(PythonPackageModel).to receive(:install).with(anything, scope: "DEFAULT", plugin: "DEFAULT__demo").and_return("process_name")

        PythonPackageModel.put(whl_file, scope: "DEFAULT", plugin: "DEFAULT__demo")
      end

      # Checked before the copy, so a rejected upload isn't left behind in the
      # shared cache and listed under Cached
      it "rejects another scope's plugin venv before copying the upload" do
        upload_dir = Dir.mktmpdir
        whl_file = File.join(upload_dir, "my_lib-1.0.0-py3-none-any.whl")
        File.write(whl_file, "fake wheel content")
        expect(PythonPackageModel).not_to receive(:install)

        expect { PythonPackageModel.put(whl_file, scope: "DEFAULT", plugin: "OTHER__demo") }
          .to raise_error(/not a python venv in scope DEFAULT/)
        expect(Dir.children(@temp_dir)).to be_empty
      ensure
        FileUtils.remove_entry_secure(upload_dir, true)
      end
    end

    describe ".install" do
      before(:each) do
        # DEFAULT__demo is a venv uvinstall finished
        allow(PythonVenv).to receive(:complete_venv).and_call_original
        allow(PythonVenv).to receive(:complete_venv).with("DEFAULT__demo").and_return("/gems/plugin_venvs/DEFAULT__demo/.venv")
        @temp_dir = Dir.mktmpdir
        allow(ENV).to receive(:[]).and_call_original
        allow(ENV).to receive(:[]).with('PYTHONUSERBASE').and_return(@temp_dir)
        allow(ENV).to receive(:[]).with('OPENC3_PYPI_ALLOW_INSECURE').and_return(nil)
        allow(ENV).to receive(:[]).with('PIP_ENABLE_TRUSTED_HOST').and_return(nil)
        allow(ENV).to receive(:fetch).and_call_original
        allow(ENV).to receive(:fetch).with('PYPI_URL', nil).and_return(nil)
        allow(OpenC3::Logger).to receive(:info)
      end

      after(:each) do
        FileUtils.remove_entry_secure(@temp_dir)
      end

      # Every example installs the same throwaway package. Its contents are
      # never read - install only needs the path to exist.
      def install_spawn(**kwargs)
        pkg_file = File.join(@temp_dir, "my_lib-1.0.0.tar.gz")
        File.write(pkg_file, "fake")
        capture_spawn { PythonPackageModel.install(pkg_file, scope: "DEFAULT", **kwargs) }
      end

      # A plugin venv goes first on PYTHONPATH, so a package that pulls in
      # openc3 would shadow the system library. pipinstall purges what it's told.
      it "targets the plugin venv and has pipinstall purge reserved packages" do
        allow(PythonPackageModel).to receive(:get_setting).and_raise("no redis")

        _cmd, kw = install_spawn(plugin: "DEFAULT__demo")
        expect(kw[:env]).to eq({ 'PIPINSTALL_VENV' => '/gems/plugin_venvs/DEFAULT__demo/.venv',
                                 'PIPINSTALL_RESERVED_PACKAGES' => 'openc3' })
      end

      # The plugin name comes from the client, so a user in one scope must not
      # be able to install into another scope's venv, or outside PLUGIN_VENVS_DIR.
      ["OTHER__demo", "DEFAULT___demo", "../DEFAULT__demo", "DEFAULT__demo/../../x"].each do |plugin|
        it "rejects plugin venv #{plugin.inspect} for scope DEFAULT" do
          allow(PythonPackageModel).to receive(:get_setting).and_raise("no redis")
          pkg_file = File.join(@temp_dir, "my_lib-1.0.0.tar.gz")
          File.write(pkg_file, "fake")
          expect(OpenC3::ProcessManager).not_to receive(:instance)

          expect { PythonPackageModel.install(pkg_file, scope: "DEFAULT", plugin: plugin) }
            .to raise_error(/not a python venv in scope DEFAULT/)
        end
      end

      # A package installed there would have no effect: scripts and
      # microservices never use a venv uvinstall didn't finish
      it "rejects a plugin venv that uvinstall did not finish" do
        allow(PythonPackageModel).to receive(:get_setting).and_raise("no redis")
        allow(PythonVenv).to receive(:complete_venv).with("DEFAULT__partial").and_return(nil)
        pkg_file = File.join(@temp_dir, "my_lib-1.0.0.tar.gz")
        File.write(pkg_file, "fake")
        expect(OpenC3::ProcessManager).not_to receive(:instance)

        expect { PythonPackageModel.install(pkg_file, scope: "DEFAULT", plugin: "DEFAULT__partial") }
          .to raise_error(/was not finished by its install/)
      end

      it "passes empty env hash when plugin is nil" do
        allow(PythonPackageModel).to receive(:get_setting).and_raise("no redis")

        _cmd, kw = install_spawn
        expect(kw[:env]).to eq({})
      end

      it "resolves pypi_url from get_setting" do
        allow(PythonPackageModel).to receive(:get_setting).with('pypi_url', scope: "DEFAULT").and_return("https://custom.pypi.example.com")

        cmd, _kw = install_spawn
        expect(cmd).to include("--default-index")
        expect(cmd).to include("https://custom.pypi.example.com/simple")
      end

      it "drops a trailing slash from the pypi_url setting" do
        allow(PythonPackageModel).to receive(:get_setting).with('pypi_url', scope: "DEFAULT").and_return("https://custom.pypi.example.com/")

        cmd, _kw = install_spawn
        expect(cmd).to include("https://custom.pypi.example.com/simple")
      end

      it "falls back to ENV PYPI_URL when get_setting raises" do
        allow(ENV).to receive(:fetch).with('PYPI_URL', nil).and_return("https://env.pypi.example.com")
        allow(PythonPackageModel).to receive(:get_setting).and_raise("no redis")

        cmd, _kw = install_spawn
        expect(cmd).to include("https://env.pypi.example.com/simple")
      end

      it "falls back to pypi.org/simple when get_setting raises and ENV is nil" do
        allow(PythonPackageModel).to receive(:get_setting).and_raise("no redis")

        cmd, _kw = install_spawn
        expect(cmd).to include("https://pypi.org/simple")
      end

      it "falls back to ENV PYPI_URL when the setting is nil" do
        allow(ENV).to receive(:fetch).with('PYPI_URL', nil).and_return("https://env.pypi.example.com")
        allow(PythonPackageModel).to receive(:get_setting).with('pypi_url', scope: "DEFAULT").and_return(nil)

        cmd, _kw = install_spawn
        expect(cmd).to include("https://env.pypi.example.com/simple")
      end

      it "replaces a pypi_url setting containing shell metacharacters with the default" do
        allow(OpenC3::Logger).to receive(:error)
        # A user-writable setting must never put shell metacharacters on the pipinstall argv
        payload = "https://pypi.org ; id > /tmp/PWNED ; #"
        allow(PythonPackageModel).to receive(:get_setting).with('pypi_url', scope: "DEFAULT").and_return(payload)

        cmd, _kw = install_spawn
        expect(cmd).to include(PypiUrl::DEFAULT)
        expect(cmd.join(' ')).to_not include("PWNED")
        expect(OpenC3::Logger).to have_received(:error).with(/Invalid pypi_url/)
      end

      it "replaces a non-http pypi_url setting with the default" do
        allow(OpenC3::Logger).to receive(:error)
        allow(PythonPackageModel).to receive(:get_setting).with('pypi_url', scope: "DEFAULT").and_return("file:///etc")

        cmd, _kw = install_spawn
        expect(cmd).to include(PypiUrl::DEFAULT)
      end

      it "derives --allow-insecure-host from the pypi_url when PIP_ENABLE_TRUSTED_HOST is set" do
        allow(ENV).to receive(:[]).with('PIP_ENABLE_TRUSTED_HOST').and_return('1')
        allow(PythonPackageModel).to receive(:get_setting).with('pypi_url', scope: "DEFAULT").and_return("https://custom.pypi.example.com")

        cmd, _kw = install_spawn
        expect(cmd).to include("--allow-insecure-host")
        expect(cmd).to include("custom.pypi.example.com")
      end
    end

    describe ".destroy" do
      before(:each) do
        # DEFAULT__demo is a venv uvinstall finished
        allow(PythonVenv).to receive(:complete_venv).and_call_original
        allow(PythonVenv).to receive(:complete_venv).with("DEFAULT__demo").and_return("/gems/plugin_venvs/DEFAULT__demo/.venv")
        allow(OpenC3::Logger).to receive(:info)
      end

      def destroy_spawn(**kwargs)
        capture_spawn { PythonPackageModel.destroy("my-package-1.0.0", scope: "DEFAULT", **kwargs) }
      end

      it "sets PIPINSTALL_VENV when plugin is provided" do
        cmd, kw = destroy_spawn(plugin: "DEFAULT__demo")
        expect(kw[:env]).to eq({ 'PIPINSTALL_VENV' => '/gems/plugin_venvs/DEFAULT__demo/.venv' })
        expect(cmd).to include("my-package")
      end

      it "rejects another scope's plugin venv" do
        expect(OpenC3::ProcessManager).not_to receive(:instance)

        expect { PythonPackageModel.destroy("my-package-1.0.0", scope: "DEFAULT", plugin: "OTHER__demo") }
          .to raise_error(/not a python venv in scope DEFAULT/)
        expect { PythonPackageModel.destroy("my-package-1.0.0", scope: "DEFAULT", plugin: "DEFAULT___demo") }
          .to raise_error(/not a python venv in scope DEFAULT/)
      end

      it "passes empty env hash when plugin is nil" do
        _cmd, kw = destroy_spawn
        expect(kw[:env]).to eq({})
      end
    end

    describe ".trees" do
      it "calls uv pip list for each plugin venv and returns output keyed by plugin name" do
        stub_plugin_venvs("DEFAULT__demo" => [])

        uv_output = "Package    Version\n---------- -------\nnumpy      2.0.0\nrequests   2.31.0"
        status = double("status", success?: true)
        allow(Open3).to receive(:capture2).with('uv', 'pip', 'list', '--python', '/gems/plugin_venvs/DEFAULT__demo/.venv').and_return([uv_output, status])

        result = PythonPackageModel.trees(scope: "DEFAULT")
        expect(result["DEFAULT__demo"]).to eq(uv_output)
      end

      it "skips venvs where uv pip list fails" do
        stub_plugin_venvs("DEFAULT__broken" => [])

        status = double("status", success?: false)
        allow(Open3).to receive(:capture2).with('uv', 'pip', 'list', '--python', '/gems/plugin_venvs/DEFAULT__broken/.venv').and_return(["", status])

        result = PythonPackageModel.trees(scope: "DEFAULT")
        expect(result).to be_empty
      end

      it "lists only the plugin venvs in the requested scope" do
        stub_plugin_venvs("DEFAULT__demo" => [], "OTHER__secret" => [])
        uv_output = "Package    Version\n---------- -------\nnumpy      2.0.0"
        status = double("status", success?: true)
        allow(Open3).to receive(:capture2).and_return([uv_output, status])

        expect(PythonPackageModel.trees(scope: "DEFAULT").keys).to eq(["DEFAULT__demo"])
        expect(PythonPackageModel.trees(scope: "OTHER").keys).to eq(["OTHER__secret"])
      end

      it "returns empty hash when plugin venvs directory does not exist" do
        stub_plugin_venvs(nil)

        result = PythonPackageModel.trees(scope: "DEFAULT")
        expect(result).to eq({})
      end
    end
  end
end
