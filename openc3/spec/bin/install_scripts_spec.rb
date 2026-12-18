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

require "spec_helper"
require "tmpdir"
require "open3"

# openc3/bin/uvinstall and openc3/bin/pipinstall decide where --no-sources goes,
# and that decision is not visible from Ruby: PypiUrl.build_args stops at
# --no-config. These examples run the real scripts with a stub `uv` on PATH that
# records the argv it was handed, so what is asserted is the command line the
# scripts actually build.
module OpenC3
  describe "python install scripts" do
    BIN_DIR = File.expand_path(File.join(__dir__, "..", "..", "bin"))

    # A mirror configured by an operator. PypiUrl.build_args adds --no-config
    # alongside the index whenever it is not the public default, so --no-config
    # is what the scripts read as "an operator designated an index".
    MIRROR_ARGS = ["--default-index", "https://mirror.example.com/simple", "--no-config"].freeze
    DEFAULT_ARGS = ["--default-index", "https://pypi.org/simple"].freeze

    around(:each) do |example|
      Dir.mktmpdir do |dir|
        @dir = dir
        @uv_log = File.join(dir, "uv.log")
        stub_uv
        example.run
      end
    end

    # Records one line per invocation so an example can assert on the specific
    # uv subcommand it cares about. Succeeds unless one of the '|'-separated
    # patterns in UV_STUB_FAIL_ON names the start of the argv, which lets an
    # example drive a failure path. `pip freeze` prints UV_STUB_FREEZE, and the
    # contents of each `-r` file are appended to @reqs_log.
    def stub_uv
      stub_bin = File.join(@dir, "stub_bin")
      FileUtils.mkdir_p(stub_bin)
      @reqs_log = File.join(@dir, "reqs.log")
      uv = File.join(stub_bin, "uv")
      File.write(uv, <<~SH)
        #!/bin/sh
        echo "$@" >> "#{@uv_log}"
        # Real uv writes its progress to stderr
        echo "uv progress: $1 $2" >&2
        if [ "$1 $2" = "pip freeze" ] && [ -n "$UV_STUB_FREEZE" ]; then
            printf '%s\\n' "$UV_STUB_FREEZE"
        fi
        PREV=""
        for ARG in "$@"; do
            if [ "$PREV" = "-r" ]; then
                cat "$ARG" >> "#{@reqs_log}"
            fi
            PREV="$ARG"
        done
        ARGS="$*"
        IFS='|'
        for PATTERN in ${UV_STUB_FAIL_ON:-}; do
            case "$ARGS" in
                "$PATTERN"*) exit 1 ;;
                *) ;; # this pattern doesn't match; try the next
            esac
        done
        exit 0
      SH
      FileUtils.chmod(0o755, uv)
      @path = "#{stub_bin}:#{ENV['PATH']}"
    end

    # @return [Array<String>] the recorded uv invocations whose first word is
    #   the given subcommand, e.g. "pip install" or "sync"
    def uv_calls(starting_with)
      return [] unless File.exist?(@uv_log)

      File.readlines(@uv_log, chomp: true).select { |line| line.start_with?(starting_with) }
    end

    # The negative assertions below would pass on an empty log, so every example
    # goes through this: it fails loudly when the script never reached uv.
    def only_uv_call(starting_with)
      calls = uv_calls(starting_with)
      expect(calls).to_not be_empty, "expected a `uv #{starting_with}` invocation, got: #{uv_calls('').inspect}"
      expect(calls.first).to include("--default-index")
      calls.first
    end

    def run_script(script, *args, env: {})
      system({ "PATH" => @path }.merge(env), File.join(BIN_DIR, script), *args,
             out: File::NULL, err: File::NULL)
    end

    # Runs a script through sh, so the check-out file mode doesn't matter (the
    # image copies bin/ with --chmod=777). Returns [stdout, stderr, status].
    def capture_script(script, *args, env: {})
      Open3.capture3({ "PATH" => @path }.merge(env), "sh", File.join(BIN_DIR, script), *args)
    end

    # ProcessManager shows stderr in its own section, so uv's progress there
    # made a clean run look like it had errors
    describe "output" do
      let(:venv_env) { { "PIPINSTALL_VENV" => File.join(@dir, "venv") } }

      it "sends pipinstall's uv progress to stdout, leaving stderr empty" do
        stdout, stderr, status = capture_script("pipinstall", *DEFAULT_ARGS, File.join(@dir, "pkg.whl"), env: venv_env)

        expect(status.success?).to be true
        expect(stderr).to eq("")
        expect(stdout).to include("uv progress: pip install")
      end

      it "sends pipuninstall's uv progress to stdout, leaving stderr empty" do
        stdout, stderr, status = capture_script("pipuninstall", "requests", env: venv_env)

        expect(status.success?).to be true
        expect(stderr).to eq("")
        expect(stdout).to include("uv progress: pip uninstall")
      end

      # With stderr merged, the exit code is what marks a failed uninstall
      it "exits non-zero when pipuninstall fails" do
        stdout, stderr, status = capture_script("pipuninstall", "requests",
                                                env: venv_env.merge("UV_STUB_FAIL_ON" => "pip uninstall"))

        expect(status.success?).to be false
        expect(stderr).to eq("")
        expect(stdout).to include("ERROR: uv pip uninstall failed")
      end
    end

    describe "pipinstall" do
      def run_pipinstall(*args)
        run_script("pipinstall", *args, env: { "PIPINSTALL_VENV" => File.join(@dir, "venv") })
      end

      # --no-config alone leaves a [tool.uv].sources pin in force, so the
      # operator's index would still be bypassed for the pinned package.
      it "adds --no-sources when an operator designated an index" do
        run_pipinstall(*MIRROR_ARGS, File.join(@dir, "pkg.tar.gz"))

        expect(only_uv_call("pip install")).to include("--no-sources")
      end

      # At the public default there is no operator policy to enforce, so a
      # plugin's own index configuration is left alone.
      it "omits --no-sources at the public default index" do
        run_pipinstall(*DEFAULT_ARGS, File.join(@dir, "pkg.tar.gz"))

        expect(only_uv_call("pip install")).to_not include("--no-sources")
      end

      # An Admin upload into a plugin venv runs pipinstall in the background,
      # so PythonPackageModel can't purge afterwards the way install_phase2
      # does. pipinstall removes the packages it is told are reserved.
      it "uninstalls PIPINSTALL_RESERVED_PACKAGES from the venv after a successful install" do
        venv = File.join(@dir, "venv")
        expect(run_script("pipinstall", *DEFAULT_ARGS, File.join(@dir, "pkg.whl"),
                          env: { "PIPINSTALL_VENV" => venv, "PIPINSTALL_RESERVED_PACKAGES" => "openc3" })).to be true

        expect(uv_calls("pip uninstall")).to eq(["pip uninstall --python #{venv} openc3"])
      end

      describe "when a reserved package can't be removed" do
        let(:venv_base) { File.join(@dir, "DEFAULT__demo") }
        let(:marker) { File.join(venv_base, ".uv_managed") }
        let(:shared) { File.join(@dir, "python_packages") }

        before(:each) do
          FileUtils.mkdir_p(venv_base)
          FileUtils.touch(marker)
        end

        def run_failed_purge(fail_on)
          capture_script("pipinstall", *MIRROR_ARGS, File.join(@dir, "pkg.whl"),
                         env: { "PIPINSTALL_VENV" => File.join(venv_base, ".venv"),
                                "PIPINSTALL_RESERVED_PACKAGES" => "openc3",
                                "PYTHONUSERBASE" => shared,
                                "UV_STUB_FREEZE" => "numpy==1.26.4\nopenc3==6.0.0\nrequests==2.32.3",
                                "UV_STUB_FAIL_ON" => fail_on })
        end

        # The plugin's dependencies were only in its venv, so they must reach
        # the shared folder before the venv is taken out of use
        it "installs the venv's other packages into the shared folder, then unmarks the venv" do
          stdout, _stderr, status = run_failed_purge("pip uninstall")

          expect(status.success?).to be false
          expect(stdout).to include("ERROR: could not remove openc3")
          expect(stdout).to_not include("Command succeeded")
          shared_install = uv_calls("pip install --python #{shared}")
          expect(shared_install.length).to eq(1)
          expect(shared_install.first).to include("--default-index https://mirror.example.com/simple", "--no-sources")
          expect(File.readlines(@reqs_log, chomp: true)).to eq(["numpy==1.26.4", "requests==2.32.3"])
          expect(File.exist?(marker)).to be false
        end

        # Without its dependencies the plugin would crash on import, which is
        # worse than running with openc3 in its venv
        it "keeps the venv in use when the shared install fails" do
          stdout, _stderr, status = run_failed_purge("pip uninstall|pip install --python #{shared}")

          expect(status.success?).to be false
          expect(stdout).to include("ERROR: could not install the plugin's packages into #{shared}")
          expect(File.exist?(marker)).to be true
        end
      end

      it "uninstalls nothing when PIPINSTALL_RESERVED_PACKAGES is unset" do
        expect(run_pipinstall(*DEFAULT_ARGS, File.join(@dir, "pkg.whl"))).to be true

        expect(uv_calls("pip install")).to_not be_empty
        expect(uv_calls("pip uninstall")).to be_empty
      end
    end

    describe "uvinstall" do
      def gem_path_with(filename, contents)
        gem_path = File.join(@dir, "gem")
        FileUtils.mkdir_p(gem_path)
        File.write(File.join(gem_path, filename), contents)
        gem_path
      end

      def run_uvinstall(gem_path, *args)
        run_script("uvinstall", "TEST__PLUGIN", gem_path, *args,
                   env: { "UVINSTALL_VENV_ROOT" => File.join(@dir, "venvs") })
      end

      it "adds --no-sources to a resolving install when an operator designated an index" do
        gem_path = gem_path_with("requirements.txt", "requests\n")
        run_uvinstall(gem_path, *MIRROR_ARGS)

        expect(only_uv_call("pip install")).to include("--no-sources")
      end

      # A reinstall changes .venv in place, so the marker from the last good
      # install must not survive a failed one
      it "removes the previous install's .uv_managed marker when a reinstall fails" do
        marker = File.join(@dir, "venvs", "TEST__PLUGIN", ".uv_managed")
        FileUtils.mkdir_p(File.dirname(marker))
        FileUtils.touch(marker)
        gem_path = gem_path_with("requirements.txt", "requests\n")

        expect(run_script("uvinstall", "TEST__PLUGIN", gem_path, *DEFAULT_ARGS,
                          env: { "UVINSTALL_VENV_ROOT" => File.join(@dir, "venvs"), "UV_STUB_FAIL_ON" => "pip install" })).to be false

        expect(File.exist?(marker)).to be false
      end

      it "omits --no-sources at the public default index" do
        gem_path = gem_path_with("requirements.txt", "requests\n")
        run_uvinstall(gem_path, *DEFAULT_ARGS)

        expect(only_uv_call("pip install")).to_not include("--no-sources")
      end

      # uv rejects the combination outright - "the argument '--frozen' cannot be
      # used with '--no-sources'" - and a frozen sync has no use for it anyway,
      # because it installs the URLs already recorded in uv.lock without
      # resolving. Passing it here would fail every locked plugin install.
      it "never passes --no-sources to a frozen sync" do
        gem_path = gem_path_with("pyproject.toml", "[project]\n")
        File.write(File.join(gem_path, "uv.lock"), "version = 1\n")
        run_uvinstall(gem_path, *MIRROR_ARGS)

        sync = only_uv_call("sync")
        expect(sync).to include("--no-config")
        expect(sync).to_not include("--no-sources")
      end

      # A plugin built with [tool.openc3] offline_install = true ships its wheels
      # in python_wheels/. PluginModel points uvinstall at them, and the install
      # must come from those files alone: the deployment has no index to reach.
      describe "with bundled wheels" do
        def offline_gem_path
          gem_path = gem_path_with("pyproject.toml", "[project]\n")
          File.write(File.join(gem_path, "uv.lock"), "version = 1\n")
          FileUtils.mkdir_p(File.join(gem_path, "python_wheels"))
          File.write(File.join(gem_path, "python_wheels", "six-1.17.0-py2.py3-none-any.whl"), "wheel")
          gem_path
        end

        def wheelhouse
          File.join(@dir, "uv_cache", "offline_wheels")
        end

        def run_offline_uvinstall(gem_path, fail_on: nil)
          env = { "UVINSTALL_VENV_ROOT" => File.join(@dir, "venvs"),
                  "UV_CACHE_DIR" => File.join(@dir, "uv_cache"),
                  "UVINSTALL_OFFLINE_WHEELS" => File.join(gem_path, "python_wheels") }
          env["UV_STUB_FAIL_ON"] = fail_on if fail_on
          run_script("uvinstall", "TEST__PLUGIN", gem_path, *MIRROR_ARGS, env: env)
        end

        it "installs from the bundled wheels against the hashes in uv.lock" do
          gem_path = offline_gem_path
          expect(run_offline_uvinstall(gem_path)).to be true

          export = uv_calls("export")
          expect(export.length).to eql 1
          expect(export[0]).to include("--frozen", "--no-dev", "--format requirements-txt")

          install = uv_calls("pip install")
          expect(install.length).to eql 1
          # uv caches find-links wheels under a digest of the directory, and the
          # gem is extracted to a new temp directory on every install. Staging
          # the wheels in one directory inside the UV cache keeps that digest
          # stable, so a reinstall reuses the cache instead of growing it.
          expect(install[0]).to include("--offline", "--no-index", "--require-hashes", "--find-links #{wheelhouse}")
          expect(File.read(File.join(wheelhouse, "six-1.17.0-py2.py3-none-any.whl"))).to eql "wheel"
          # The operator's index is irrelevant here and must not be consulted
          expect(install[0]).to_not include("--default-index")
          expect(uv_calls("sync")).to be_empty
          expect(File.exist?(File.join(@dir, "venvs", "TEST__PLUGIN", ".uv_managed"))).to be true
        end

        # Plugins that share a dependency stage the same wheel name, and one
        # install's uv may be reading it while another stages it. Rewriting the
        # file in place would expose a partial wheel; a rename never does.
        it "replaces a staged wheel by rename, never rewriting it in place" do
          gem_path = offline_gem_path
          staged = File.join(wheelhouse, "six-1.17.0-py2.py3-none-any.whl")
          FileUtils.mkdir_p(wheelhouse)
          File.write(staged, "old")
          inode = File.stat(staged).ino

          expect(run_offline_uvinstall(gem_path)).to be true

          expect(File.read(staged)).to eql "wheel"
          expect(File.stat(staged).ino).to_not eql inode
          expect(Dir.children(wheelhouse)).to eql ["six-1.17.0-py2.py3-none-any.whl"]
        end

        it "fails without retrying online when the bundle cannot satisfy the lock" do
          gem_path = offline_gem_path
          expect(run_offline_uvinstall(gem_path, fail_on: "pip install")).to be false

          expect(uv_calls("pip install").length).to eql 1
          expect(uv_calls("sync")).to be_empty
          expect(File.exist?(File.join(@dir, "venvs", "TEST__PLUGIN", ".uv_managed"))).to be false
        end
      end
    end
  end
end
