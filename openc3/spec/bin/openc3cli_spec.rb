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
require "open3"
require "rubygems/package"
require "tmpdir"

# Runs the real openc3/bin/openc3cli in a child process, so what is asserted is
# the exit status `openc3.sh cli` hands back to a shell or CI step.
module OpenC3
  describe "openc3cli" do
    OPENC3_DIR = File.expand_path(File.join(__dir__, "..", ".."))

    around(:each) do |example|
      Dir.mktmpdir do |dir|
        @dir = dir
        example.run
      end
    end

    def openc3cli(*args)
      Open3.capture2e(RbConfig.ruby, "-I", File.join(OPENC3_DIR, "lib"),
                      File.join(OPENC3_DIR, "bin", "openc3cli"), *args, chdir: @dir)
    end

    describe "rake" do
      before(:each) do
        File.write(File.join(@dir, "Rakefile"), <<~RUBY)
          task(:pass) { puts "rake ran \#{ENV['VERSION']}" }
          task(:fail) { abort "rake failed" }
        RUBY
      end

      it "passes arguments to rake and exits 0 when it succeeds" do
        output, status = openc3cli("rake", "pass", "VERSION=1.0.0")

        expect(output).to include("rake ran 1.0.0")
        expect(status.exitstatus).to eql 0
      end

      # A failed `rake build` must fail `openc3.sh cli rake build`, or a CI
      # job that builds a plugin passes with no gem
      it "exits non-zero when rake fails" do
        output, status = openc3cli("rake", "fail")

        expect(output).to include("rake failed")
        expect(status.success?).to be false
      end

      it "exits non-zero without a Rakefile" do
        File.delete(File.join(@dir, "Rakefile"))
        output, status = openc3cli("rake", "build")

        expect(output).to include("No Rakefile found!")
        expect(status.success?).to be false
      end
    end

    describe "validate" do
      # A plugin.txt that requires a missing file raises a LoadError, which
      # isn't a StandardError. The install needs Redis, so the install raises
      # it here instead.
      it "prints the error and exits non-zero when the plugin raises a LoadError" do
        stub = <<~RUBY
          require 'openc3/models/plugin_model'
          OpenC3::PluginModel.define_singleton_method(:install_phase1) do |*_args, **_kwargs|
            raise LoadError, 'cannot load such file -- missing_helper'
          end
          load #{File.join(OPENC3_DIR, 'bin', 'openc3cli').inspect}
        RUBY
        output, status = Open3.capture2e(RbConfig.ruby, "-I", File.join(OPENC3_DIR, "lib"),
                                         "-e", stub, "validate", "plugin.gem", chdir: @dir)

        expect(output).to include("cannot load such file -- missing_helper")
        expect(output).not_to include("TypeError")
        expect(status.exitstatus).to eql 1
      end
    end

    describe "xtce_converter" do
      it "prints the error and exits non-zero when the plugin raises a LoadError" do
        stub = <<~RUBY
          require 'openc3/models/plugin_model'
          OpenC3::PluginModel.define_singleton_method(:install_phase1) do |*_args, **_kwargs|
            raise LoadError, 'cannot load such file -- missing_helper'
          end
          load #{File.join(OPENC3_DIR, 'bin', 'openc3cli').inspect}
        RUBY
        output, status = Open3.capture2e(RbConfig.ruby, "-I", File.join(OPENC3_DIR, "lib"),
                                         "-e", stub, "xtce_converter", "--plugin", "plugin.gem", "--output", "out", chdir: @dir)

        expect(output).to include("cannot load such file -- missing_helper")
        expect(output).not_to include("TypeError")
        expect(status.exitstatus).to eql 1
      end
    end

    describe "load" do
      # Upgrading destroys the old plugin before installing the new one, so a
      # LoadError from the new one must still restore the old one.
      it "restores the old plugin and exits non-zero when the upgrade raises a LoadError" do
        stub = <<~RUBY
          require 'resolv'
          require 'openc3/models/plugin_model'
          require 'openc3/models/scope_model'
          Resolv.define_singleton_method(:getaddress) { |*_args| '127.0.0.1' }
          OpenC3::ScopeModel.define_singleton_method(:names) { |*_args, **_kwargs| ['DEFAULT'] }
          OpenC3::PluginModel.define_singleton_method(:names) { |*_args, **_kwargs| ['plugin-0.9.0.gem__20260101000000'] }
          old_plugin = Object.new
          old_plugin.define_singleton_method(:variables) { {} }
          old_plugin.define_singleton_method(:plugin_txt_lines) { [] }
          old_plugin.define_singleton_method(:destroy) { @destroyed = true }
          old_plugin.define_singleton_method(:destroyed?) { @destroyed }
          old_plugin.define_singleton_method(:restore) { puts 'Restored old plugin' }
          OpenC3::PluginModel.define_singleton_method(:get_model) { |*_args, **_kwargs| old_plugin }
          OpenC3::PluginModel.define_singleton_method(:install_phase1) do |*_args, **_kwargs|
            raise LoadError, 'cannot load such file -- missing_helper'
          end
          load #{File.join(OPENC3_DIR, 'bin', 'openc3cli').inspect}
        RUBY
        env = { "OPENC3_API_HOSTNAME" => "openc3-cosmos-cmd-tlm-api" }
        output, status = Open3.capture2e(env, RbConfig.ruby, "-I", File.join(OPENC3_DIR, "lib"),
                                         "-e", stub, "load", "plugin-1.0.0.gem", chdir: @dir)

        expect(output).to include("Restored old plugin")
        expect(output).to include("Error installing plugin")
        expect(output).to include("cannot load such file -- missing_helper")
        expect(status.exitstatus).to eql 1
      end

      context "with a plugin installed from the Store" do
        INSTALLED_PLUGIN = {
          "name" => "plugin-1.0.0.gem__0",
          "variables" => { "port" => { "value" => "8080" } },
          "plugin_txt_lines" => ["VARIABLE port 8080"],
          "store_plugin_id" => 65,
          "store_version_id" => 90,
        }.freeze

        def build_gem(version)
          File.write(File.join(@dir, "plugin.txt"), "VARIABLE port 8080\n")
          spec = Gem::Specification.new do |s|
            s.name = "plugin"
            s.version = version
            s.summary = "Test plugin"
            s.authors = ["OpenC3"]
            s.files = ["plugin.txt"]
          end
          Dir.chdir(@dir) { Gem::DefaultUserInteraction.use_ui(Gem::SilentUI.new) { Gem::Package.build(spec, true) } }
        end

        # Loads the gem as the Admin page does. Installing needs Redis and a gem
        # server, so phase 2 prints the plugin it was given instead.
        def load_over_installed(gem, plugin_hash, failing_gem: nil)
          File.write(File.join(@dir, "installed.json"), JSON.generate(INSTALLED_PLUGIN))
          File.write(File.join(@dir, "plugin_hash.json"), JSON.generate(INSTALLED_PLUGIN.merge(plugin_hash)))
          stub = <<~RUBY
            require 'resolv'
            require 'openc3/models/plugin_model'
            require 'openc3/models/scope_model'
            Resolv.define_singleton_method(:getaddress) { |*_args| '127.0.0.1' }
            OpenC3::ScopeModel.define_singleton_method(:names) { |*_args, **_kwargs| ['DEFAULT'] }
            OpenC3::GemModel.define_singleton_method(:put) { |*_args, **_kwargs| nil }
            installed = JSON.parse(File.read('installed.json'))
            model = OpenC3::PluginModel.new(**installed.transform_keys(&:to_sym), scope: 'DEFAULT')
            model.define_singleton_method(:destroy) { @destroyed = true }
            OpenC3::PluginModel.define_singleton_method(:get) { |*_args, **_kwargs| installed }
            OpenC3::PluginModel.define_singleton_method(:get_model) { |*_args, **_kwargs| model }
            OpenC3::PluginModel.define_singleton_method(:install_phase2) do |plugin_hash, **_kwargs|
              raise 'install failed' if plugin_hash['name'] == #{failing_gem.inspect}
              puts "INSTALLED \#{JSON.generate(plugin_hash)}"
              plugin_hash
            end
            load #{File.join(OPENC3_DIR, 'bin', 'openc3cli').inspect}
          RUBY
          env = { "OPENC3_API_HOSTNAME" => "openc3-cosmos-cmd-tlm-api", "OPENC3_LOCAL_MODE" => nil }
          output, status = Open3.capture2e(env, RbConfig.ruby, "-I", File.join(OPENC3_DIR, "lib"),
                                           "-e", stub, "load", gem, "DEFAULT", "plugin_hash.json", "force", chdir: @dir)
          installed = output[/^INSTALLED (.*)$/, 1]
          raise "Nothing was installed:\n#{output}" unless installed

          return JSON.parse(installed), status
        end

        it "keeps the Store link when its variables are edited" do
          build_gem("1.0.0")
          plugin, status = load_over_installed("plugin-1.0.0.gem", { "variables" => { "port" => { "value" => "9090" } } })

          expect(status.exitstatus).to eql 0
          expect(plugin["variables"]["port"]["value"]).to eql "9090"
          expect(plugin).to include("store_plugin_id" => 65, "store_version_id" => 90)
        end

        it "records the new Store version when upgraded from the Store" do
          build_gem("2.0.0")
          plugin, status = load_over_installed("plugin-2.0.0.gem", { "store_version_id" => 91 })

          expect(status.exitstatus).to eql 0
          expect(plugin).to include("name" => "plugin-2.0.0.gem", "store_plugin_id" => 65, "store_version_id" => 91)
        end

        it "clears the Store link when upgraded from a gem file" do
          build_gem("2.0.0")
          plugin, status = load_over_installed("plugin-2.0.0.gem", { "store_plugin_id" => nil, "store_version_id" => nil })

          expect(status.exitstatus).to eql 0
          expect(plugin).to include("name" => "plugin-2.0.0.gem", "store_plugin_id" => nil, "store_version_id" => nil)
        end

        it "restores the original Store link when the upgrade fails" do
          build_gem("2.0.0")
          plugin, status = load_over_installed("plugin-2.0.0.gem", { "store_version_id" => 91 }, failing_gem: "plugin-2.0.0.gem")

          expect(status.exitstatus).to eql 1
          expect(plugin).to include("name" => "plugin-1.0.0.gem__0", "store_plugin_id" => 65, "store_version_id" => 90)
        end
      end
    end
  end
end
