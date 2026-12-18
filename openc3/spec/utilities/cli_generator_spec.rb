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

require "spec_helper"
require "openc3/utilities/cli_generator"
require "fileutils"
require "tmpdir"

module OpenC3
  describe CliGenerator do
    before(:each) do
      @temp_dir = Dir.mktmpdir
      @original_dir = Dir.pwd
      Dir.chdir(@temp_dir)
      ENV.delete('OPENC3_LANGUAGE')
    end

    after(:each) do
      Dir.chdir(@original_dir)
      FileUtils.remove_entry(@temp_dir) if @temp_dir && File.exist?(@temp_dir)
      ENV.delete('OPENC3_LANGUAGE')
    end

    # Tests exercise the full entry point so extract_language!/check_args run.
    # generate() returns the value of the underlying generate_* method.
    def run_gen(args)
      CliGenerator.generate(args)
    end

    # --- Shared examples ---------------------------------------------------

    # Common boilerplate exercised by nearly every generator. Pass the
    # generator name; help-exit-status defaults to 0 (the user explicitly
    # asked for --help) but is 1 for target-derived generators which exit 1
    # whenever required args are missing.
    shared_examples 'standard help/arg behavior' do |generator, help_status: 0|
      it "shows help with --help flag" do
        expect { run_gen([generator, '--help']) }
          .to raise_error(SystemExit) { |error| expect(error.status).to eq(help_status) }
      end

      it "requires a #{generator} name" do
        expect { run_gen([generator]) }
          .to raise_error(SystemExit)
      end
    end

    # Generators that accept (but ignore + warn about) --ruby/--python.
    # `flag` is the flag to pass; `args` is the full arg array.
    shared_examples 'ignores language flag with warning' do |args, regex|
      it "ignores a language flag and warns when one is supplied" do
        expect { run_gen(args) }.to output(regex).to_stdout
      end
    end

    # --- Tests --------------------------------------------------------------

    describe "generate plugin" do
      it "generates a Ruby plugin with --ruby flag" do
        result = run_gen(['plugin', 'test-plugin', '--ruby'])
        expect(result).to eql('openc3-cosmos-test-plugin')
        expect(File.exist?('plugin.txt')).to be true
        expect(File.exist?('openc3-cosmos-test-plugin.gemspec')).to be true
        expect(File.exist?('Rakefile')).to be true
        expect(File.exist?('README.md')).to be true
      end

      it "writes a '# LANGUAGE ruby' comment to plugin.txt when --ruby is given" do
        run_gen(['plugin', 'test-plugin', '--ruby'])
        expect(File.read('plugin.txt')).to start_with("# LANGUAGE ruby\n")
      end

      it "writes a '# LANGUAGE python' comment to plugin.txt when --python is given" do
        run_gen(['plugin', 'test-plugin', '--python'])
        expect(File.read('plugin.txt')).to start_with("# LANGUAGE python\n")
      end

      it "generates a plugin without a language flag" do
        result = run_gen(['plugin', 'test-plugin'])
        expect(result).to eql('openc3-cosmos-test-plugin')
        expect(File.exist?('plugin.txt')).to be true
      end

      it "does NOT write a # LANGUAGE comment when no language is specified" do
        run_gen(['plugin', 'test-plugin'])
        expect(File.read('plugin.txt')).not_to match(/^\s*#\s*LANGUAGE\b/)
      end

      it "uses OPENC3_LANGUAGE environment variable" do
        ENV['OPENC3_LANGUAGE'] = 'python'
        result = run_gen(['plugin', 'test-plugin'])
        expect(result).to eql('openc3-cosmos-test-plugin')
        # Env var resolves @@language, which causes the # LANGUAGE comment to be written.
        expect(File.read('plugin.txt')).to start_with("# LANGUAGE python\n")
      end

      it "prevents duplicate plugin generation" do
        run_gen(['plugin', 'test-plugin', '--ruby'])
        Dir.chdir(@temp_dir)
        expect { run_gen(['plugin', 'test-plugin', '--ruby']) }
          .to raise_error(SystemExit)
      end

      it "aborts when language flag appears before the name" do
        # `cli generate plugin --python` — no NAME positional arg
        expect { run_gen(['plugin', '--python']) }
          .to raise_error(SystemExit)
      end

      it "aborts when both --ruby and --python are supplied" do
        expect { run_gen(['plugin', 'test-plugin', '--ruby', '--python']) }
          .to raise_error(SystemExit)
      end

      # The template README used to hardcode a Python version, which went stale
      # and differs between the Debian and UBI images. The generator now asks
      # the interpreter COSMOS runs (OPENC3_PYTHON_BIN) instead.
      context "with .python-version" do
        before(:each) do
          @original_python_bin = ENV['OPENC3_PYTHON_BIN']
          @fake_python = File.join(@temp_dir, 'fake_python')
          File.write(@fake_python, "#!/bin/sh\necho 3.13\n")
          File.chmod(0o755, @fake_python)
        end

        after(:each) do
          ENV['OPENC3_PYTHON_BIN'] = @original_python_bin
        end

        it "pins the COSMOS python version for a python plugin" do
          ENV['OPENC3_PYTHON_BIN'] = @fake_python
          run_gen(['plugin', 'test-plugin', '--python'])
          expect(File.read('.python-version')).to eql "3.13\n"
        end

        it "does not write one for a ruby plugin" do
          ENV['OPENC3_PYTHON_BIN'] = @fake_python
          run_gen(['plugin', 'test-plugin', '--ruby'])
          expect(File.exist?('.python-version')).to be false
        end

        # Outside a COSMOS image there is no COSMOS Python to match.
        it "does not write one when OPENC3_PYTHON_BIN is unset" do
          ENV.delete('OPENC3_PYTHON_BIN')
          run_gen(['plugin', 'test-plugin', '--python'])
          expect(File.exist?('.python-version')).to be false
        end

        it "does not write one when the interpreter prints something unexpected" do
          File.write(@fake_python, "#!/bin/sh\necho oops\n")
          ENV['OPENC3_PYTHON_BIN'] = @fake_python
          run_gen(['plugin', 'test-plugin', '--python'])
          expect(File.exist?('.python-version')).to be false
        end
      end

      # PluginModel.install_phase2 takes the python dependency path (and builds a
      # per-plugin venv) for any plugin whose gem contains a pyproject.toml, so a
      # plugin with no python code must not ship one.
      it "generates a pyproject.toml only for a python plugin" do
        run_gen(['plugin', 'test-plugin', '--python'])
        expect(File.exist?('pyproject.toml')).to be true
      end

      it "does NOT generate a pyproject.toml for a ruby plugin" do
        run_gen(['plugin', 'test-plugin', '--ruby'])
        expect(File.exist?('pyproject.toml')).to be false
      end

      it "does NOT generate a pyproject.toml when no language is specified" do
        run_gen(['plugin', 'test-plugin'])
        expect(File.exist?('pyproject.toml')).to be false
      end

      # A file has to be in the gemspec's file list to reach COSMOS at all, so
      # the python dependency files are only useful if the gemspec ships them.
      it "ships the python dependency files in a python plugin's gemspec" do
        run_gen(['plugin', 'test-plugin', '--python'])
        gemspec = File.read('openc3-cosmos-test-plugin.gemspec')
        expect(gemspec).to include('Dir.glob("{pyproject.toml,uv.lock}")')
      end

      # [tool.openc3] offline_install bundles wheels into python_wheels/ at
      # build time, and they only reach an air-gapped COSMOS inside the gem.
      it "ships bundled wheels in a python plugin's gem" do
        run_gen(['plugin', 'test-plugin', '--python'])
        FileUtils.mkdir_p('python_wheels')
        FileUtils.touch('python_wheels/six-1.16.0-py2.py3-none-any.whl')
        FileUtils.touch('python_wheels/SHA256SUMS')
        spec = Gem::Specification.load(File.expand_path('openc3-cosmos-test-plugin.gemspec'))
        expect(spec.files).to include('python_wheels/six-1.16.0-py2.py3-none-any.whl', 'python_wheels/SHA256SUMS')
      end

      it "keeps python bytecode out of a python plugin's gem" do
        run_gen(['plugin', 'test-plugin', '--python'])
        FileUtils.mkdir_p('lib/openc3_cosmos_test_plugin/__pycache__')
        FileUtils.touch('lib/openc3_cosmos_test_plugin/__pycache__/__init__.cpython-312.pyc')
        spec = Gem::Specification.load('openc3-cosmos-test-plugin.gemspec')
        expect(spec.files).to include('lib/openc3_cosmos_test_plugin/__init__.py')
        expect(spec.files.grep(/__pycache__/)).to be_empty
      end

      it "does NOT reference the python dependency files in a ruby plugin's gemspec" do
        run_gen(['plugin', 'test-plugin', '--ruby'])
        gemspec = File.read('openc3-cosmos-test-plugin.gemspec')
        expect(gemspec).to_not include('pyproject.toml')
        expect(gemspec).to_not include('uv.lock')
      end

      # The generated file is the starting point for `uv lock`, so it has to be
      # valid on its own: package = false stands in for a [build-system], since
      # a plugin declares dependencies and is never built.
      it "generates a pyproject.toml that names the plugin and declares itself unbuildable" do
        run_gen(['plugin', 'test-plugin', '--python'])
        pyproject = File.read('pyproject.toml')
        expect(pyproject).to include('name = "openc3-cosmos-test-plugin"')
        expect(pyproject).to include('package = false')
        # COSMOS installs with --no-dev, so a plain `uv sync` matches it
        expect(pyproject).to include('default-groups = []')
        expect(pyproject).to_not include('<%')
      end

      # ty resolves the plugin's own modules through extra-paths and exits non
      # zero if that path is missing, so lib/ has to exist from the start.
      it "generates lib/ for a python plugin so ty's extra-paths resolves" do
        run_gen(['plugin', 'test-plugin', '--python'])
        expect(Dir.exist?('lib')).to be true
        expect(File.read('pyproject.toml')).to include('extra-paths = ["lib"]')
      end

      # Every installed plugin's lib/ is on sys.path, so a module directly in
      # lib/ collides with a same-named module in another plugin. The package
      # is named after the plugin so its modules cannot.
      it "generates a package named after the plugin under lib/ for a python plugin" do
        run_gen(['plugin', 'test-plugin', '--python'])
        expect(File.exist?('lib/openc3_cosmos_test_plugin/__init__.py')).to be true
        expect(Dir.exist?('lib/PACKAGE')).to be false
        expect(Dir.children('lib')).to eql(['openc3_cosmos_test_plugin'])
        expect(File.read('README.md')).to include('from openc3_cosmos_test_plugin.helpers import Helper')
      end

      it "gives the package a valid python module name when the plugin name has other characters" do
        run_gen(['plugin', 'my.test-plugin', '--python'])
        expect(Dir.children('lib')).to eql(['openc3_cosmos_my_test_plugin'])
      end

      # Tests import the plugin's own modules the same way ty does, so pytest
      # needs lib/ on its path too.
      it "puts lib/ on pytest's path for a python plugin" do
        run_gen(['plugin', 'test-plugin', '--python'])
        expect(File.read('pyproject.toml')).to include('pythonpath = ["lib"]')
      end

      it "documents uv and ignores its local files only for a python plugin" do
        run_gen(['plugin', 'test-plugin', '--python'])
        expect(File.read('README.md')).to include('## Python dependencies with uv')
        expect(File.read('.gitignore')).to include('.venv/')
        expect(File.read('README.md')).to_not include('<%')
        expect(File.read('.gitignore')).to_not include('<%')
      end

      it "does NOT document uv or ignore its local files for a ruby plugin" do
        run_gen(['plugin', 'test-plugin', '--ruby'])
        expect(File.read('README.md')).to_not include('uv')
        expect(File.read('.gitignore')).to_not include('.venv/')
      end

      it "generates a justfile with uv and wheel recipes for a python plugin" do
        run_gen(['plugin', 'test-plugin', '--python'])
        expect(File.exist?('justfile.erb')).to be false
        justfile = File.read('justfile')
        expect(justfile).to include("build VERSION=\"\":\n    {{ openc3_sh }} cli rake build {{ if VERSION == \"\" { \"\" } else { \"VERSION=\" + VERSION } }}")
        expect(justfile).to include("version VERSION_OR_BUMP:\n    {{ openc3_sh }} cli rake version {{ if VERSION_OR_BUMP =~ '^[0-9]' { \"VERSION=\" } else { \"BUMP=\" } }}{{ VERSION_OR_BUMP }}")
        expect(justfile).to include("lock *ARGS:\n    {{ openc3_sh }} cli lock {{ ARGS }}")
        expect(justfile).to include("verify GEM:\n    {{ openc3_sh }} cli verifywheels {{ GEM }}")
        expect(justfile).to include('just verify openc3-cosmos-test-plugin-1.0.0.gem')
        expect(justfile).to include('uv run --group dev pytest')
        expect(justfile).to include('rm -rf python_wheels')
        expect(justfile).to_not include('<%')
      end

      it "generates a justfile without uv recipes for a ruby plugin" do
        run_gen(['plugin', 'test-plugin', '--ruby'])
        justfile = File.read('justfile')
        expect(justfile).to include('{{ openc3_sh }} cli rake build {{ if VERSION == "" { "" } else { "VERSION=" + VERSION } }}')
        # A ruby plugin has no pyproject.toml for uv to bump, so only VERSION works
        expect(justfile).to include("version VERSION:\n    {{ openc3_sh }} cli rake version VERSION={{ VERSION }}")
        expect(justfile).to_not include('uv')
        expect(justfile).to_not include('python_wheels')
        expect(justfile).to_not include('<%')
      end

      it "does NOT generate lib/ for a ruby plugin" do
        run_gen(['plugin', 'test-plugin', '--ruby'])
        expect(Dir.exist?('lib')).to be false
      end

      # ty exits non zero on a warning, so a rule left at "warn" fails the check
      # exactly as an error does. These three fire on idiomatic plugin code
      # (openc3.script's __all__-less star re-exports, Script Runner's start
      # override), so they have to be off for a generated plugin to check clean.
      it "turns off the ty rules that idiomatic COSMOS plugin code trips" do
        run_gen(['plugin', 'test-plugin', '--python'])
        pyproject = File.read('pyproject.toml')
        expect(pyproject).to include('unresolved-reference = "ignore"')
        expect(pyproject).to include('missing-module-member = "ignore"')
        # ty renamed unresolved-import and warns on the old name, which fails the check
        expect(pyproject).to_not include('unresolved-import')
        expect(pyproject).to include('unknown-argument = "ignore"')
        expect(pyproject).to_not match(/^unresolved-reference = "warn"/)
      end

      # from openc3.script import * is the documented way to reach the COSMOS
      # API, and ruff reports it as F403 with an F405 per name used.
      it "ignores the ruff rules that star importing the COSMOS API trips" do
        run_gen(['plugin', 'test-plugin', '--python'])
        pyproject = File.read('pyproject.toml')
        expect(pyproject).to include('"F403"')
        expect(pyproject).to include('"F405"')
      end

      include_examples 'standard help/arg behavior', 'plugin'
    end

    # The generated Rakefile holds the plugin version in PLUGIN_VERSION, and
    # `rake version` changes it. These run the generated Rakefile for real, with
    # fakes for uv and openc3cli first on PATH so no network or COSMOS is needed.
    describe "generated plugin versioning" do
      def fake_bin
        bin = File.join(@temp_dir, 'fakebin')
        FileUtils.mkdir_p(bin)
        bin
      end

      # A fake uv that logs each call and, for --dry-run, reports uv_version as
      # the version the bump would produce
      def fake_uv(uv_version: '0.0.1b1', status: 0)
        File.write(File.join(fake_bin, 'uv'), <<~SH)
          #!/bin/sh
          echo "$@" >> "#{@temp_dir}/uv.log"
          case " $* " in
            *" --dry-run "*) echo "#{uv_version}" ;;
            *) ;; # The real bump's summary isn't read
          esac
          exit #{status}
        SH
        File.chmod(0o755, File.join(fake_bin, 'uv'))
      end

      def uv_calls
        log = File.join(@temp_dir, 'uv.log')
        File.exist?(log) ? File.readlines(log, chomp: true) : []
      end

      def rake(*args, path: "#{fake_bin}#{File::PATH_SEPARATOR}#{ENV['PATH']}")
        Open3.capture2e({ 'PATH' => path }, RbConfig.ruby, Gem.bin_path('rake', 'rake'), *args)
      end

      def plugin_version
        File.read('Rakefile')[/^PLUGIN_VERSION = (.*)$/, 1]
      end

      it "bumps a python plugin's version with uv and copies it into the Rakefile" do
        run_gen(['plugin', 'test-plugin', '--python'])
        fake_uv(uv_version: '0.0.1b1')
        output, status = rake('version', 'BUMP=beta')
        expect(status.success?).to be(true), output
        expect(uv_calls).to eql(['version --bump beta --dry-run --short --no-sync', 'version --bump beta --no-sync'])
        expect(plugin_version).to eql("'0.0.1b1'")
      end

      # uv normalizes to PEP 440, so the Rakefile gets uv's spelling, not the input's
      it "sets a python plugin's version through uv" do
        run_gen(['plugin', 'test-plugin', '--python'])
        fake_uv(uv_version: '1.2.0rc1')
        output, status = rake('version', 'VERSION=1.2.0-rc.1')
        expect(status.success?).to be(true), output
        expect(uv_calls).to eql(['version 1.2.0-rc.1 --dry-run --short --no-sync', 'version 1.2.0-rc.1 --no-sync'])
        expect(plugin_version).to eql("'1.2.0rc1'")
      end

      # A ruby plugin has no pyproject.toml, so there is nothing for uv to update
      it "sets a ruby plugin's version without uv" do
        run_gen(['plugin', 'test-plugin', '--ruby'])
        fake_uv
        output, status = rake('version', 'VERSION=1.2.0')
        expect(status.success?).to be(true), output
        expect(uv_calls).to eql([])
        expect(plugin_version).to eql("'1.2.0'")
      end

      it "rejects BUMP in a plugin without a pyproject.toml" do
        run_gen(['plugin', 'test-plugin', '--ruby'])
        output, status = rake('version', 'BUMP=patch')
        expect(status.success?).to be false
        expect(output).to include('BUMP needs a pyproject.toml')
        expect(plugin_version).to eql("'0.0.1b0'")
      end

      it "needs exactly one of VERSION and BUMP" do
        run_gen(['plugin', 'test-plugin', '--python'])
        fake_uv
        [[], ['VERSION=1.0.0', 'BUMP=patch']].each do |args|
          output, status = rake('version', *args)
          expect(status.success?).to be false
          expect(output).to include('Give VERSION=X.Y.Z or BUMP=')
        end
        expect(uv_calls).to eql([])
        expect(plugin_version).to eql("'0.0.1b0'")
      end

      # RubyGems sorts 1.0.0.post1 before 1.0.0 and 1.0.0.dev0 after 1.0.0b0, so
      # the gem would not order the way uv does. The check runs on uv's dry run,
      # before anything is written.
      ['1.0.0.post1', '1.0.0.dev0'].each do |bad|
        it "rejects a bump to #{bad} before changing anything" do
          run_gen(['plugin', 'test-plugin', '--python'])
          fake_uv(uv_version: bad)
          output, status = rake('version', 'BUMP=post')
          expect(status.success?).to be false
          expect(output).to include("#{bad} can't be a plugin version")
          expect(uv_calls).to eql(['version --bump post --dry-run --short --no-sync'])
          expect(plugin_version).to eql("'0.0.1b0'")
        end
      end

      # The release workflow only ships X.Y.Z with an optional a/b/rc or
      # -prerelease suffix, so rake version accepts nothing it would refuse
      # Leading zeros are refused as semver refuses them
      ['one.two', '1.2', '1.2.0.beta1', '1.2.0+build', '01.2.0', '1.02.0', '1.2.00', '1.2.0b01'].each do |bad|
        it "rejects #{bad}, which the release workflow would refuse" do
          run_gen(['plugin', 'test-plugin', '--ruby'])
          output, status = rake('version', "VERSION=#{bad}")
          expect(status.success?).to be false
          expect(output).to include("#{bad} can't be a plugin version")
          expect(plugin_version).to eql("'0.0.1b0'")
        end
      end

      # RubyGems stores 1.2.0-alpha.1 as 1.2.0.pre.alpha.1, which sorts after
      # 1.2.0b1, so a plugin mixing the spellings would order its prereleases
      # wrong. uv only writes PEP 440, so a ruby plugin is held to it too.
      ['1.2.0-beta.1', '1.2.0-rc.1', '1.2.0-alpha'].each do |semver|
        it "rejects the semver prerelease #{semver} in a ruby plugin" do
          run_gen(['plugin', 'test-plugin', '--ruby'])
          output, status = rake('version', "VERSION=#{semver}")
          expect(status.success?).to be false
          expect(output).to include("#{semver} can't be a plugin version")
          expect(output).to include('PEP 440')
          expect(plugin_version).to eql("'0.0.1b0'")
        end
      end

      ['0.0.0', '10.20.30', '1.2.0a1', '1.2.0b0', '1.2.0rc10'].each do |good|
        it "accepts #{good}" do
          run_gen(['plugin', 'test-plugin', '--ruby'])
          output, status = rake('version', "VERSION=#{good}")
          expect(status.success?).to be(true), output
          expect(plugin_version).to eql("'#{good}'")
        end
      end

      it "finds PLUGIN_VERSION however it is spaced" do
        run_gen(['plugin', 'test-plugin', '--ruby'])
        File.write('Rakefile', File.read('Rakefile').sub(/^PLUGIN_VERSION = .*$/, 'PLUGIN_VERSION="0.0.1b0"'))
        output, status = rake('version', 'VERSION=1.0.0')
        expect(status.success?).to be(true), output
        expect(plugin_version).to eql("'1.0.0'")
      end

      # uv would otherwise update pyproject.toml and uv.lock with nowhere to
      # copy the version, leaving the three out of step
      it "changes nothing when the Rakefile has no PLUGIN_VERSION" do
        run_gen(['plugin', 'test-plugin', '--python'])
        fake_uv
        File.write('Rakefile', File.read('Rakefile').sub(/^PLUGIN_VERSION = .*$/, ''))
        output, status = rake('version', 'BUMP=beta')
        expect(status.success?).to be false
        expect(output).to include('No PLUGIN_VERSION line in the Rakefile')
        expect(uv_calls).to eql([])
      end

      it "says how to get uv when it isn't installed" do
        run_gen(['plugin', 'test-plugin', '--python'])
        output, status = rake('version', 'BUMP=beta', path: fake_bin)
        expect(status.success?).to be false
        expect(output).to include('rake version needs uv')
        expect(plugin_version).to eql("'0.0.1b0'")
      end

      # Loaded in a subprocess: Gem::Specification.load caches by path, and the
      # environment is the input under test
      def gemspec_version(env = {})
        output, status = Open3.capture2e(env, RbConfig.ruby, '-e', 'print Gem::Specification.load(ARGV[0]).version',
                                         'openc3-cosmos-test-plugin.gemspec')
        expect(status.success?).to be(true), output
        output
      end

      it "versions the gem from the Rakefile's PLUGIN_VERSION, or VERSION when set" do
        run_gen(['plugin', 'test-plugin', '--python'])
        expect(gemspec_version('VERSION' => nil)).to eql('0.0.1b0')
        expect(gemspec_version('VERSION' => '2.0.0')).to eql('2.0.0')
        File.write('Rakefile', File.read('Rakefile').sub(/^PLUGIN_VERSION = .*$/, "PLUGIN_VERSION = '1.3.0rc2'"))
        expect(gemspec_version('VERSION' => nil)).to eql('1.3.0rc2')
      end

      # The Rakefile names the gem it validates, so a name that doesn't match the
      # one gem build writes fails validation. openc3cli here is the real one.
      it "builds the gem at PLUGIN_VERSION, or VERSION when set, and validates it" do
        run_gen(['plugin', 'test-plugin', '--ruby'])
        [[[], '0.0.1b0'], [['VERSION=1.0.0-beta.1'], '1.0.0.pre.beta.1']].each do |args, gem_version|
          output, status = rake('build', *args)
          expect(status.success?).to be(true), output
          expect(output).to include("Successfully validated openc3-cosmos-test-plugin-#{gem_version}.gem")
        end
      end

      it "starts pyproject.toml at the same version as the Rakefile" do
        run_gen(['plugin', 'test-plugin', '--python'])
        expect(File.read('pyproject.toml')).to match(/^version = "0\.0\.1b0"$/)
      end
    end

    describe "generate target" do
      before(:each) do
        run_gen(['plugin', 'test-plugin', '--ruby'])
      end

      it "generates a target with --ruby flag" do
        result = run_gen(['target', 'EXAMPLE', '--ruby'])
        expect(result).to eql('EXAMPLE')
        expect(File.exist?('targets/EXAMPLE')).to be true
        expect(File.exist?('targets/EXAMPLE/cmd_tlm/cmd.txt')).to be true
        expect(File.exist?('targets/EXAMPLE/cmd_tlm/tlm.txt')).to be true
        expect(File.exist?('targets/EXAMPLE/lib/example.rb')).to be true
      end

      it "inherits language from plugin.txt when no flag is given" do
        # Plugin was generated with --ruby, so plugin.txt has '# LANGUAGE ruby'
        result = run_gen(['target', 'EXAMPLE'])
        expect(result).to eql('EXAMPLE')
        expect(File.exist?('targets/EXAMPLE/lib/example.rb')).to be true
      end

      it "uses OPENC3_LANGUAGE env var when no flag is given and no plugin.txt comment" do
        Dir.chdir(@temp_dir)
        FileUtils.rm_rf('openc3-cosmos-test-plugin')
        run_gen(['plugin', 'test-plugin']) # no flag, no env var → no LANGUAGE comment
        ENV['OPENC3_LANGUAGE'] = 'python'
        result = run_gen(['target', 'EXAMPLE'])
        expect(result).to eql('EXAMPLE')
        expect(File.exist?('targets/EXAMPLE/lib/example.py')).to be true
      end

      it "aborts when language can't be resolved from any source" do
        Dir.chdir(@temp_dir)
        FileUtils.rm_rf('openc3-cosmos-test-plugin')
        run_gen(['plugin', 'test-plugin'])
        expect { run_gen(['target', 'EXAMPLE']) }
          .to raise_error(SystemExit)
      end

      it "explicit --python overrides plugin.txt ruby default" do
        result = run_gen(['target', 'EXAMPLE', '--python'])
        expect(result).to eql('EXAMPLE')
        expect(File.exist?('targets/EXAMPLE/lib/example.py')).to be true
      end

      it "writes LANGUAGE python to target.txt when --python is used" do
        run_gen(['target', 'EXAMPLE', '--python'])
        expect(File.read('targets/EXAMPLE/target.txt')).to include('LANGUAGE python')
      end

      it "ships pyproject.toml and uv.lock in the gemspec of a python target" do
        run_gen(['target', 'EXAMPLE', '--python'])
        # Absolute path: Gem::Specification.load caches by path, and other
        # examples load a gemspec with the same relative name
        gemspec_file = File.expand_path('openc3-cosmos-test-plugin.gemspec')
        File.write('pyproject.toml', '')
        File.write('uv.lock', '')
        FileUtils.mkdir_p('python_wheels')
        FileUtils.touch('python_wheels/SHA256SUMS')
        spec = Gem::Specification.load(gemspec_file)
        expect(spec.files).to include('pyproject.toml', 'uv.lock', 'python_wheels/SHA256SUMS')
        expect(spec.files).to_not include('requirements.txt')
        # The rewritten block keeps the 2-space indent of the gemspec body
        lines = File.read(gemspec_file).lines
        start = lines.index { |line| line.include?('python_dep_files = if') }
        expect(lines[start..(start + 5)]).to all(start_with('  '))
        expect(lines[start + 1]).to start_with("    ['pyproject.toml']")
      end

      it "falls back to requirements.txt in the gemspec of a legacy plugin without pyproject.toml" do
        File.write('requirements.txt', "numpy\n")
        run_gen(['target', 'EXAMPLE', '--python'])
        spec = Gem::Specification.load(File.expand_path('openc3-cosmos-test-plugin.gemspec'))
        expect(spec.files).to include('requirements.txt')
      end

      # requirements.txt is deprecated, so a python target added to a plugin
      # with no python dependency file gets the same pyproject.toml (and the
      # lib/ package its ty extra-paths needs) as `generate plugin --python`
      it "creates pyproject.toml, not requirements.txt, for a python target in a ruby plugin" do
        run_gen(['target', 'EXAMPLE', '--python'])
        expect(File.exist?('requirements.txt')).to be false
        pyproject = File.read('pyproject.toml')
        expect(pyproject).to include('name = "openc3-cosmos-test-plugin"')
        expect(pyproject).to include('package = false')
        expect(pyproject).to_not include('<%')
        expect(File.exist?('lib/openc3_cosmos_test_plugin/__init__.py')).to be true
        spec = Gem::Specification.load(File.expand_path('openc3-cosmos-test-plugin.gemspec'))
        expect(spec.files).to include('pyproject.toml')
        expect(spec.files).to_not include('requirements.txt')
      end

      it "leaves the pyproject.toml of a python plugin alone" do
        Dir.chdir(@temp_dir)
        FileUtils.rm_rf('openc3-cosmos-test-plugin')
        run_gen(['plugin', 'test-plugin', '--python'])
        File.write('pyproject.toml', "[project]\nname = \"mine\"\n")
        run_gen(['target', 'EXAMPLE'])
        expect(File.read('pyproject.toml')).to eql("[project]\nname = \"mine\"\n")
        expect(File.exist?('requirements.txt')).to be false
      end

      it "keeps an existing requirements.txt and warns that it is deprecated" do
        File.write('requirements.txt', "numpy\n")
        expect { run_gen(['target', 'EXAMPLE', '--python']) }
          .to output(/requirements\.txt is deprecated/).to_stdout
        expect(File.read('requirements.txt')).to eql("numpy\n")
        expect(File.exist?('pyproject.toml')).to be false
      end

      it "rewrites the gemspec only once for several python targets" do
        run_gen(['target', 'EXAMPLE', '--python'])
        run_gen(['target', 'OTHER', '--python'])
        gemspec_file = File.expand_path('openc3-cosmos-test-plugin.gemspec')
        gemspec = File.read(gemspec_file)
        expect(gemspec.scan('python_dep_files = if').length).to eql(1)
        expect(gemspec.scan(/^ *s\.files = Dir\.glob/).length).to eql(1)
        spec = Gem::Specification.load(gemspec_file)
        expect(spec.files).to include('pyproject.toml')
      end

      it "upgrades a legacy python_dep_file gemspec to ship uv.lock" do
        gemspec_file = File.expand_path('openc3-cosmos-test-plugin.gemspec')
        legacy_block = <<~RUBY
          # Prefer pyproject.toml over requirements.txt
            python_dep_file = if File.exist?('pyproject.toml')
              'pyproject.toml'
            else
              'requirements.txt'
            end
        RUBY
        # Two nested copies, as two python targets wrote them before this fix
        gemspec = File.read(gemspec_file).sub(/^ *s\.files = Dir\.glob.*\n/) do
          "  #{legacy_block}#{legacy_block}" \
            "  s.files = Dir.glob(\"{targets,lib,public,tools,microservices}/**/*\") + %w(Rakefile README.md LICENSE.md plugin.txt) + [python_dep_file]\n"
        end
        File.write(gemspec_file, gemspec)
        File.write('pyproject.toml', "[project]\nname = \"test\"\n")
        File.write('uv.lock', "version = 1\n")

        run_gen(['target', 'EXAMPLE', '--python'])
        gemspec = File.read(gemspec_file)
        expect(gemspec).not_to include('python_dep_file =')
        expect(gemspec).not_to include('[python_dep_file]')
        expect(gemspec.scan('python_dep_files = if').length).to eql(1)
        spec = Gem::Specification.load(gemspec_file)
        expect(spec.files).to include('pyproject.toml', 'uv.lock')
      end

      it "keeps a hand-edited legacy python_dep_file gemspec" do
        gemspec_file = File.expand_path('openc3-cosmos-test-plugin.gemspec')
        gemspec = File.read(gemspec_file).sub(/^ *s\.files = Dir\.glob.*\n/) do
          "  python_dep_file = 'pyproject.toml'\n" \
            "  s.files = Dir.glob(\"{targets,lib}/**/*\") + %w(plugin.txt) + [python_dep_file]\n"
        end
        File.write(gemspec_file, gemspec)

        run_gen(['target', 'EXAMPLE', '--python'])
        expect(File.read(gemspec_file)).to eql(gemspec)
      end

      it "keeps the python plugin template gemspec as generated" do
        Dir.chdir(@temp_dir)
        FileUtils.rm_rf('openc3-cosmos-test-plugin')
        run_gen(['plugin', 'test-plugin', '--python'])
        gemspec_file = File.expand_path('openc3-cosmos-test-plugin.gemspec')
        before = File.read(gemspec_file)
        run_gen(['target', 'EXAMPLE', '--python'])
        expect(File.read(gemspec_file)).to eql(before)
        spec = Gem::Specification.load(gemspec_file)
        expect(spec.files).to include('pyproject.toml')
      end

      it "prevents duplicate target generation" do
        run_gen(['target', 'EXAMPLE', '--ruby'])
        expect { run_gen(['target', 'EXAMPLE', '--ruby']) }
          .to raise_error(SystemExit)
      end

      it "aborts when language flag appears before the name" do
        expect { run_gen(['target', '--ruby']) }
          .to raise_error(SystemExit)
      end

      include_examples 'standard help/arg behavior', 'target'
    end

    describe "generate microservice" do
      before(:each) do
        run_gen(['plugin', 'test-plugin', '--ruby'])
      end

      it "generates a Ruby microservice with explicit --ruby" do
        result = run_gen(['microservice', 'BACKGROUND', '--ruby'])
        expect(result).to eql('BACKGROUND')
        expect(File.exist?('microservices/BACKGROUND/background.rb')).to be true

        plugin_txt = File.read('plugin.txt')
        expect(plugin_txt).to include('MICROSERVICE BACKGROUND background-microservice')
        expect(plugin_txt).to include('CMD ruby background.rb')
      end

      it "inherits language from plugin.txt when no flag is given" do
        result = run_gen(['microservice', 'BACKGROUND'])
        expect(result).to eql('BACKGROUND')
        expect(File.exist?('microservices/BACKGROUND/background.rb')).to be true
      end

      it "generates a Python microservice with plugin lib path setup" do
        Dir.chdir(@temp_dir)
        FileUtils.rm_rf('openc3-cosmos-test-plugin')
        run_gen(['plugin', 'test-plugin', '--python'])
        result = run_gen(['microservice', 'BACKGROUND', '--python'])
        expect(result).to eql('BACKGROUND')
        microservice_path = 'microservices/BACKGROUND/background.py'
        expect(File.exist?(microservice_path)).to be true

        # Verifies the fix for issue #3322: generated Python microservices must
        # prepend plugin `lib/` directories to sys.path before any user imports.
        contents = File.read(microservice_path)
        expect(contents).to include('from openc3.top_level import add_to_search_path')
        expect(contents).to include('glob.glob("/gems/gems/**/lib")')
        expect(contents).to include('add_to_search_path(path, True)')
        path_setup_index = contents.index('add_to_search_path(path, True)')
        microservice_import_index = contents.index('from openc3.microservices.microservice import Microservice')
        expect(path_setup_index).to be < microservice_import_index

        plugin_txt = File.read('plugin.txt')
        expect(plugin_txt).to include('CMD python background.py')
      end

      it "aborts when language can't be resolved from any source" do
        Dir.chdir(@temp_dir)
        FileUtils.rm_rf('openc3-cosmos-test-plugin')
        run_gen(['plugin', 'test-plugin'])
        expect { run_gen(['microservice', 'BACKGROUND']) }
          .to raise_error(SystemExit)
      end

      it "prevents duplicate microservice generation" do
        run_gen(['microservice', 'BACKGROUND', '--ruby'])
        expect { run_gen(['microservice', 'BACKGROUND', '--ruby']) }
          .to raise_error(SystemExit)
      end

      it "rejects regeneration when plugin.txt already lists the microservice" do
        # Simulate user deleting microservices/NAME but leaving the plugin.txt
        # entry behind. Without this guard the generator would append a second
        # MICROSERVICE entry, which causes plugin install to fail with
        # "openc3_microservices:...already exists at create".
        run_gen(['microservice', 'BACKGROUND', '--ruby'])
        FileUtils.rm_rf('microservices/BACKGROUND')
        expect { run_gen(['microservice', 'BACKGROUND', '--ruby']) }
          .to raise_error(SystemExit)
        plugin_txt = File.read('plugin.txt')
        expect(plugin_txt.scan(/^MICROSERVICE\s+BACKGROUND\b/).size).to eq(1)
      end

      include_examples 'standard help/arg behavior', 'microservice'
    end

    describe "generate widget" do
      before(:each) do
        run_gen(['plugin', 'widget-test', '--ruby'])
      end

      it "generates a widget without a language flag" do
        result = run_gen(['widget', 'TestWidget'])
        expect(result).to eql('TestWidget')
        expect(File.exist?('src/TestWidget.vue')).to be true
        expect(File.exist?('package.json')).to be true
        expect(File.exist?('vite.config.js')).to be true

        plugin_txt = File.read('plugin.txt')
        expect(plugin_txt).to include('WIDGET Test')
      end

      include_examples 'ignores language flag with warning',
                       ['widget', 'TestWidget', '--python'],
                       %r{--ruby/--python is ignored for the widget generator}

      it "rejects widget names without Widget suffix" do
        expect { run_gen(['widget', 'BadName']) }
          .to raise_error(SystemExit)
      end

      it "rejects widget names that don't start with uppercase" do
        expect { run_gen(['widget', 'badWidget']) }
          .to raise_error(SystemExit)
      end

      # The plugin Rakefile already builds a frontend when package.json exists,
      # and holds PLUGIN_VERSION, which the widget template's Rakefile lacks
      it "keeps the plugin's Rakefile" do
        rakefile = File.read('Rakefile')
        run_gen(['widget', 'TestWidget'])
        expect(File.read('Rakefile')).to eql(rakefile)
      end

      it "prevents duplicate widget generation" do
        run_gen(['widget', 'TestWidget'])
        expect { run_gen(['widget', 'TestWidget']) }
          .to raise_error(SystemExit)
      end

      include_examples 'standard help/arg behavior', 'widget'
    end

    describe "generate panel" do
      before(:each) do
        run_gen(['plugin', 'panel-test', '--ruby'])
      end

      it "generates a panel without a language flag" do
        result = run_gen(['panel', 'BatteryPanel'])
        expect(result).to eql('BatteryPanel')
        expect(File.exist?('src/BatteryPanel.js')).to be true
        expect(File.exist?('src/BatteryPanel.vue')).to be true
        expect(File.exist?('src/panelSdk.js')).to be true
        expect(File.exist?('vite-BatteryPanel.config.js')).to be true
        expect(File.read('vite-BatteryPanel.config.js')).to include("outDir: 'tools/panels/BATTERY'")
        package = JSON.parse(File.read('package.json'))
        expect(package['scripts']['build']).to eql('vite build -c vite-BatteryPanel.config.js')

        plugin_txt = File.read('plugin.txt')
        expect(plugin_txt).to include('PANEL BATTERY')
      end

      # Same as for a widget: the plugin Rakefile builds the frontend and holds
      # PLUGIN_VERSION
      it "keeps the plugin's Rakefile" do
        rakefile = File.read('Rakefile')
        run_gen(['panel', 'BatteryPanel'])
        expect(File.read('Rakefile')).to eql(rakefile)
      end

      it "adds a second panel to the existing build" do
        run_gen(['panel', 'BatteryPanel'])
        sdk = File.read('src/panelSdk.js')
        run_gen(['panel', 'SolarPanel'])
        expect(File.read('src/panelSdk.js')).to eql(sdk)
        package = JSON.parse(File.read('package.json'))
        expect(package['scripts']['build']).to eql('vite build -c vite-BatteryPanel.config.js && vite build -c vite-SolarPanel.config.js')
        expect(package['devDependencies']).to include('vite', 'vue', '@vitejs/plugin-vue')

        plugin_txt = File.read('plugin.txt')
        expect(plugin_txt).to include('PANEL BATTERY')
        expect(plugin_txt).to include('PANEL SOLAR')
      end

      include_examples 'ignores language flag with warning',
                       ['panel', 'BatteryPanel', '--python'],
                       %r{--ruby/--python is ignored for the panel generator}

      it "rejects panel names without Panel suffix" do
        expect { run_gen(['panel', 'Battery']) }
          .to raise_error(SystemExit)
      end

      it "rejects panel names that don't start with uppercase" do
        expect { run_gen(['panel', 'batteryPanel']) }
          .to raise_error(SystemExit)
      end

      it "prevents duplicate panel generation" do
        run_gen(['panel', 'BatteryPanel'])
        expect { run_gen(['panel', 'BatteryPanel']) }
          .to raise_error(SystemExit)
      end

      it "rejects regeneration when plugin.txt already lists the panel" do
        run_gen(['panel', 'BatteryPanel'])
        FileUtils.rm_f(['src/BatteryPanel.js', 'src/BatteryPanel.vue', 'vite-BatteryPanel.config.js'])
        expect { run_gen(['panel', 'BatteryPanel']) }
          .to raise_error(SystemExit)
        expect(File.read('plugin.txt').scan(/^PANEL\s+BATTERY\b/).size).to eq(1)
      end

      include_examples 'standard help/arg behavior', 'panel'
    end

    describe "generate tool" do
      before(:each) do
        run_gen(['plugin', 'tool-test', '--ruby'])
      end

      it "generates a Vue.js tool without a language flag" do
        result = run_gen(['tool_vue', 'Test Tool'])
        expect(result).to eql('testtool')
        expect(File.exist?('package.json')).to be true
        expect(File.exist?('vite.config.js')).to be true
        expect(File.exist?('src/App.vue')).to be true
        expect(File.exist?('src/tools/testtool/testtool.vue')).to be true

        plugin_txt = File.read('plugin.txt')
        expect(plugin_txt).to include('TOOL testtool "Test Tool"')
        expect(plugin_txt).to include('INLINE_URL main.js')
      end

      include_examples 'ignores language flag with warning',
                       ['tool_vue', 'Test Tool', '--ruby'],
                       %r{--ruby/--python is ignored for the tool_vue generator}

      it "handles tool names with spaces and special characters" do
        result = run_gen(['tool_vue', 'My-Cool Tool'])
        expect(result).to eql('mycooltool')
        expect(File.exist?('src/tools/mycooltool/mycooltool.vue')).to be true
      end

      it "defaults to Vue.js when no type specified" do
        result = run_gen(['tool', 'Generic Tool'])
        expect(result).to eql('generictool')
        expect(File.exist?('vite.config.js')).to be true
        expect(File.exist?('src/App.vue')).to be true
      end

      %w(tool_angular tool_react tool_svelte).each do |removed|
        it "rejects the removed #{removed} generator" do
          expect { run_gen([removed, 'Test Tool']) }
            .to raise_error(SystemExit).and output(/Unknown generator '#{removed}'/).to_stderr
        end
      end

      include_examples 'standard help/arg behavior', 'tool_vue'
    end

    # --- Target-derived generators (conversion / processor / limits_response /
    # custom_limits / command_validator) all share the same ruby/python/help/required-args shape.
    # Per-generator extras are captured in :ruby_class and :ruby_class_methods
    # below; we only run those assertions when the test row provides them.
    [
      {
        generator:          'conversion',
        suffix:             'CONVERSION',
        file_basename:      'test_conversion',
        ruby_class:         'TestConversion',
        ruby_class_methods: ['def call'],
      },
      {
        generator:          'processor',
        suffix:             'PROCESSOR',
        file_basename:      'test_processor',
      },
      {
        generator:          'limits_response',
        suffix:             'LIMITS_RESPONSE',
        file_basename:      'test_limits_response',
        ruby_class:         'TestLimitsResponse',
        ruby_class_methods: ['def call'],
      },
      {
        generator: 'custom_limits',
        suffix: 'CUSTOM_LIMITS',
        file_basename: 'test_custom_limits',
        ruby_class: 'TestCustomLimits < CustomLimits',
        ruby_class_methods: ['def call(value, packet, item, limits_set)', 'def reset'],
      },
      {
        generator:          'command_validator',
        suffix:             'COMMAND_VALIDATOR',
        file_basename:      'test_command_validator',
        ruby_class:         'TestCommandValidator',
        ruby_class_methods: ['def pre_check(command)', 'def post_check(command)'],
      },
    ].each do |row|
      describe "generate #{row[:generator]}" do
        let(:gen) { row[:generator] }
        let(:suffix) { row[:suffix] }
        let(:base) { row[:file_basename] }

        before(:each) do
          run_gen(['plugin', "#{gen.tr('_', '-')}-test", '--ruby'])
          run_gen(['target', 'EXAMPLE', '--ruby'])
        end

        it "generates a Ruby #{row[:generator].tr('_', ' ')} (language read from target.txt)" do
          result = run_gen([gen, 'EXAMPLE', 'test'])
          expect(result).to eql("TEST_#{suffix}")
          rb_path = "targets/EXAMPLE/lib/#{base}.rb"
          expect(File.exist?(rb_path)).to be true

          if row[:ruby_class]
            content = File.read(rb_path)
            expect(content).to include("class #{row[:ruby_class]}")
            row[:ruby_class_methods].each { |m| expect(content).to include(m) }
          end
        end

        it "generates a Python #{row[:generator].tr('_', ' ')} when target is Python" do
          run_gen(['target', 'PYTARGET', '--python'])
          result = run_gen([gen, 'PYTARGET', 'test'])
          expect(result).to eql("TEST_#{suffix}")
          expect(File.exist?("targets/PYTARGET/lib/#{base}.py")).to be true
        end

        include_examples 'standard help/arg behavior', row[:generator], help_status: 1
      end
    end

    # Extra conversion-specific tests that don't apply to all target-derived
    # generators (target.txt corruption, missing target, language flag warning).
    describe "generate conversion edge cases" do
      before(:each) do
        run_gen(['plugin', 'conversion-test', '--ruby'])
        run_gen(['target', 'EXAMPLE', '--ruby'])
      end

      include_examples 'ignores language flag with warning',
                       ['conversion', 'EXAMPLE', 'test', '--python'],
                       %r{--ruby/--python is ignored for the conversion generator}

      it "ignored flag does not affect output language (still Ruby from target.txt)" do
        expect { run_gen(['conversion', 'EXAMPLE', 'test', '--python']) }.to output.to_stdout
        expect(File.exist?('targets/EXAMPLE/lib/test_conversion.rb')).to be true
        expect(File.exist?('targets/EXAMPLE/lib/test_conversion.py')).to be false
      end

      it "produces only the .py file when target is Python" do
        run_gen(['target', 'PYTARGET', '--python'])
        run_gen(['conversion', 'PYTARGET', 'test'])
        expect(File.exist?('targets/PYTARGET/lib/test_conversion.py')).to be true
        expect(File.exist?('targets/PYTARGET/lib/test_conversion.rb')).to be false
      end

      it "aborts when target.txt has no LANGUAGE keyword" do
        File.write('targets/EXAMPLE/target.txt', "# no language here\n")
        expect { run_gen(['conversion', 'EXAMPLE', 'test']) }
          .to raise_error(SystemExit)
      end

      it "aborts when target does not exist" do
        expect { run_gen(['conversion', 'NOPE', 'test']) }
          .to raise_error(SystemExit)
      end
    end

    describe "argument parsing edge cases" do
      it "handles empty arguments" do
        expect { run_gen([]) }
          .to raise_error(SystemExit)
      end

      it "rejects invalid command types" do
        expect { run_gen(['invalid_command']) }
          .to raise_error(SystemExit)
      end

      it "aborts on extra positional args after the name" do
        expect { run_gen(['plugin', 'test-plugin', 'extra']) }
          .to raise_error(SystemExit)
      end
    end
  end
end
