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
require "openc3/utilities/python_venv"

module OpenC3
  describe PythonVenv do
    describe ".configure_for_script" do
      it "returns nil without changing the environment when no venv is configured" do
        environment = {"EXISTING" => "value"}
        allow(TargetModel).to receive(:get).with(name: "INST", scope: "DEFAULT").and_return(nil)

        expect(PythonVenv.configure_for_script(environment, name: "INST/procedures/test.py", scope: "DEFAULT")).to be_nil
        expect(environment).to eq({"EXISTING" => "value"})
      end

      it "configures and returns the resolved venv" do
        environment = {}
        target_info = {"plugin" => "demo-plugin"}
        allow(TargetModel).to receive(:get).with(name: "INST", scope: "DEFAULT").and_return(target_info)
        allow(File).to receive(:directory?).with("/gems/plugin_venvs/DEFAULT__demo-plugin/.venv").and_return(true)
        allow(File).to receive(:exist?).and_call_original
        allow(File).to receive(:exist?).with("/gems/plugin_venvs/DEFAULT__demo-plugin/.uv_managed").and_return(true)
        expect(PythonVenv).to receive(:configure_environment).with(
          environment,
          "/gems/plugin_venvs/DEFAULT__demo-plugin/.venv"
        ).and_return(environment)

        result = PythonVenv.configure_for_script(environment, name: "inst/procedures/test.py", scope: "DEFAULT")

        expect(result).to eq("/gems/plugin_venvs/DEFAULT__demo-plugin/.venv")
      end

      it "returns nil when target metadata has no plugin" do
        allow(TargetModel).to receive(:get).with(name: "INST", scope: "DEFAULT").and_return({})

        result = PythonVenv.configure_for_script({}, name: "INST/test.py", scope: "DEFAULT")

        expect(result).to be_nil
      end

      it "uses the supplied venv for a temporary script" do
        environment = {}
        expect(TargetModel).not_to receive(:get)
        allow(File).to receive(:directory?).with("/gems/plugin_venvs/DEFAULT__demo/.venv").and_return(true)
        allow(File).to receive(:exist?).and_call_original
        allow(File).to receive(:exist?).with("/gems/plugin_venvs/DEFAULT__demo/.uv_managed").and_return(true)
        allow(PythonVenv).to receive(:configure_environment).and_return(environment)

        result = PythonVenv.configure_for_script(
          environment,
          name: "__TEMP__/test.py",
          scope: "DEFAULT",
          python_venv: "DEFAULT__demo"
        )

        expect(result).to eq("/gems/plugin_venvs/DEFAULT__demo/.venv")
      end

      it "strips directory components from a temporary script venv" do
        environment = {}
        allow(File).to receive(:directory?).with("/gems/plugin_venvs/DEFAULT__demo/.venv").and_return(true)
        allow(File).to receive(:exist?).and_call_original
        allow(File).to receive(:exist?).with("/gems/plugin_venvs/DEFAULT__demo/.uv_managed").and_return(true)
        allow(PythonVenv).to receive(:configure_environment).and_return(environment)

        result = PythonVenv.configure_for_script(
          environment,
          name: "__TEMP__/test.py",
          scope: "DEFAULT",
          python_venv: "../../DEFAULT__demo"
        )

        expect(result).to eq("/gems/plugin_venvs/DEFAULT__demo/.venv")
      end

      it "returns nil when a temporary script venv does not exist" do
        allow(File).to receive(:directory?).with("/gems/plugin_venvs/DEFAULT__missing/.venv").and_return(false)

        result = PythonVenv.configure_for_script(
          {},
          name: "__TEMP__/test.py",
          scope: "DEFAULT",
          python_venv: "DEFAULT__missing"
        )

        expect(result).to be_nil
      end

      it "ignores a temporary script venv that has no .uv_managed marker" do
        Dir.mktmpdir do |venvs_dir|
          stub_const("OpenC3::PythonVenv::PLUGIN_VENVS_DIR", venvs_dir)
          FileUtils.mkdir_p(File.join(venvs_dir, "DEFAULT__partial", ".venv"))

          result = PythonVenv.configure_for_script(
            {},
            name: "__TEMP__/test.py",
            scope: "DEFAULT",
            python_venv: "DEFAULT__partial"
          )

          expect(result).to be_nil
        end
      end

      it "strips glob metacharacters from a temporary script venv" do
        # "DEFAULT__*" clears File.basename and the scope prefix check, so the
        # tr() is what keeps it from reaching Dir.glob in configure_environment.
        allow(File).to receive(:directory?).with("/gems/plugin_venvs/DEFAULT___/.venv").and_return(false)

        result = PythonVenv.configure_for_script(
          {},
          name: "__TEMP__/test.py",
          scope: "DEFAULT",
          python_venv: "DEFAULT__*"
        )

        expect(result).to be_nil
      end

      it "rejects a temporary script venv belonging to another scope" do
        expect(File).not_to receive(:directory?)

        result = PythonVenv.configure_for_script(
          {},
          name: "__TEMP__/test.py",
          scope: "DEFAULT",
          python_venv: "OTHER__demo"
        )

        expect(result).to be_nil
      end

      it "rejects a temporary script venv whose name only prefixes the scope" do
        result = PythonVenv.configure_for_script(
          {},
          name: "__TEMP__/test.py",
          scope: "DEFAULT",
          python_venv: "DEFAULTISH__demo"
        )

        expect(result).to be_nil
      end

      # Scope "DEFAULT_" is valid, and its venvs start with "DEFAULT__" too
      it "rejects a temporary script venv belonging to a scope that ends in '_'" do
        expect(File).not_to receive(:directory?)

        result = PythonVenv.configure_for_script(
          {},
          name: "__TEMP__/test.py",
          scope: "DEFAULT",
          python_venv: "DEFAULT___demo"
        )

        expect(result).to be_nil
      end

      it "checks target metadata when a temporary script has no supplied venv" do
        allow(TargetModel).to receive(:get).with(name: "__TEMP__", scope: "DEFAULT").and_return(nil)

        result = PythonVenv.configure_for_script({}, name: "__TEMP__/test.py", scope: "DEFAULT")

        expect(result).to be_nil
      end

      it "logs resolution errors and falls back to the system environment" do
        allow(TargetModel).to receive(:get).and_raise("metadata unavailable")
        expect(Logger).to receive(:debug).with(
          "Could not resolve plugin venv for script 'INST/test.py': metadata unavailable"
        )

        result = PythonVenv.configure_for_script({}, name: "INST/test.py", scope: "DEFAULT")

        expect(result).to be_nil
      end
    end

    describe ".configure_environment" do
      before(:each) do
        allow(ENV).to receive(:fetch).and_call_original
        allow(ENV).to receive(:fetch).with("PATH", "").and_return("/usr/bin")
      end

      it "sets the venv variables and site-packages path" do
        environment = {}
        allow(ENV).to receive(:fetch).with("PYTHONPATH", "").and_return("")
        allow(Dir).to receive(:glob).with("/venv/lib/python*/site-packages").and_return(
          ["/venv/lib/python3.12/site-packages"]
        )

        result = PythonVenv.configure_environment(environment, "/venv")

        expect(result).to equal(environment)
        expect(environment).to eq(
          "VIRTUAL_ENV" => "/venv",
          "PATH" => "/venv/bin:/usr/bin",
          "PYTHONUSERBASE" => "/venv",
          "PYTHONPATH" => "/venv/lib/python3.12/site-packages"
        )
      end

      it "prepends site-packages to an existing Python path" do
        environment = {}
        allow(ENV).to receive(:fetch).with("PYTHONPATH", "").and_return("/shared/python")
        allow(Dir).to receive(:glob).with("/venv/lib/python*/site-packages").and_return(
          ["/venv/lib/python3.12/site-packages"]
        )

        PythonVenv.configure_environment(environment, "/venv")

        expect(environment["PYTHONPATH"]).to eq("/venv/lib/python3.12/site-packages:/shared/python")
      end

      it "clears Python path when site-packages and an existing path are absent" do
        environment = {}
        allow(ENV).to receive(:fetch).with("PYTHONPATH", "").and_return("")
        allow(Dir).to receive(:glob).with("/venv/lib/python*/site-packages").and_return([])

        PythonVenv.configure_environment(environment, "/venv")

        expect(environment["PYTHONPATH"]).to be_nil
      end

      it "prefers a Python path seeded on the environment over the ambient one" do
        environment = {"PYTHONPATH" => "/seeded"}
        allow(ENV).to receive(:fetch).with("PYTHONPATH", "").and_return("/ambient")
        allow(Dir).to receive(:glob).with("/venv/lib/python*/site-packages").and_return(
          ["/venv/lib/python3.12/site-packages"]
        )

        PythonVenv.configure_environment(environment, "/venv")

        expect(environment["PYTHONPATH"]).to eq("/venv/lib/python3.12/site-packages:/seeded")
      end

      it "keeps a seeded Python path when site-packages is absent" do
        environment = {"PYTHONPATH" => "."}
        allow(ENV).to receive(:fetch).with("PYTHONPATH", "").and_return("")
        allow(Dir).to receive(:glob).with("/venv/lib/python*/site-packages").and_return([])

        PythonVenv.configure_environment(environment, "/venv")

        expect(environment["PYTHONPATH"]).to eq(".")
      end

      it "preserves an existing Python path when site-packages is absent" do
        environment = {}
        allow(ENV).to receive(:fetch).with("PYTHONPATH", "").and_return("/shared/python")
        allow(Dir).to receive(:glob).with("/venv/lib/python*/site-packages").and_return([])

        PythonVenv.configure_environment(environment, "/venv")

        expect(environment["PYTHONPATH"]).to eq("/shared/python")
      end
    end

    describe ".purge_reserved_packages" do
      let(:venv) { "/gems/plugin_venvs/DEFAULT__demo/.venv" }
      let(:ok) { instance_double(Process::Status, success?: true) }
      let(:fail_status) { instance_double(Process::Status, success?: false) }

      it "removes openc3 when a plugin installed its own copy" do
        expect(Open3).to receive(:capture2e).with('uv', 'pip', 'show', '--python', venv, 'openc3')
          .and_return(["openc3 9.9.9", ok])
        expect(Open3).to receive(:capture2e).with('uv', 'pip', 'uninstall', '--python', venv, 'openc3')
          .and_return(["", ok])
        expect(Logger).to receive(:warn).with(/would shadow the system library/)

        expect(PythonVenv.purge_reserved_packages(venv)).to be true
      end

      it "does nothing when the plugin venv has no reserved package" do
        expect(Open3).to receive(:capture2e).with('uv', 'pip', 'show', '--python', venv, 'openc3')
          .and_return(["", fail_status])
        expect(Open3).not_to receive(:capture2e).with('uv', 'pip', 'uninstall', any_args)

        expect(PythonVenv.purge_reserved_packages(venv)).to be true
      end

      it "reports the venv as not clean when the uninstall fails" do
        allow(Open3).to receive(:capture2e).with('uv', 'pip', 'show', '--python', venv, 'openc3')
          .and_return(["openc3 9.9.9", ok])
        allow(Open3).to receive(:capture2e).with('uv', 'pip', 'uninstall', '--python', venv, 'openc3')
          .and_return(["boom", fail_status])
        allow(Logger).to receive(:warn)
        expect(Logger).to receive(:error).with(/Failed to remove 'openc3'/)

        expect(PythonVenv.purge_reserved_packages(venv)).to be false
      end

      it "has nothing to purge for a nil or blank venv" do
        expect(Open3).not_to receive(:capture2e)

        expect(PythonVenv.purge_reserved_packages(nil)).to be true
        expect(PythonVenv.purge_reserved_packages("")).to be true
      end

      it "logs and reports the venv as not clean when uv is unavailable" do
        allow(Open3).to receive(:capture2e).and_raise(Errno::ENOENT.new('uv'))
        expect(Logger).to receive(:error).with(/Could not purge reserved packages/)

        expect(PythonVenv.purge_reserved_packages(venv)).to be false
      end
    end

    describe ".purge_plugin_venv" do
      around(:each) do |example|
        Dir.mktmpdir do |venvs_dir|
          @venvs_dir = venvs_dir
          example.run
        end
      end

      before(:each) do
        stub_const("OpenC3::PythonVenv::PLUGIN_VENVS_DIR", @venvs_dir)
        FileUtils.mkdir_p(File.join(@venvs_dir, "DEFAULT__demo", ".venv"))
        FileUtils.touch(File.join(@venvs_dir, "DEFAULT__demo", ".uv_managed"))
      end

      it "keeps a clean venv in use" do
        expect(PythonVenv).to receive(:purge_reserved_packages).with(File.join(@venvs_dir, "DEFAULT__demo", ".venv")).and_return(true)

        expect(PythonVenv.purge_plugin_venv("DEFAULT__demo")).to eq(File.join(@venvs_dir, "DEFAULT__demo", ".venv"))
        expect(PythonVenv.plugin_venv_path(scope: "DEFAULT", plugin_name: "demo")).to eq(File.join(@venvs_dir, "DEFAULT__demo", ".venv"))
      end

      # A plugin-supplied openc3 that stays would shadow the system library, so
      # the venv must stop being used
      it "takes the venv out of use when a reserved package stays" do
        allow(PythonVenv).to receive(:purge_reserved_packages).and_return(false)
        expect(Logger).to receive(:error).with(/still has a reserved package/)

        expect(PythonVenv.purge_plugin_venv("DEFAULT__demo")).to be_nil
        expect(PythonVenv.plugin_venv_path(scope: "DEFAULT", plugin_name: "demo")).to be_nil
      end
    end

    describe ".venv_name" do
      it "joins scope and plugin and sanitizes the result" do
        expect(PythonVenv.venv_name(scope: "DEFAULT", plugin_name: "my-plugin-1.0.gem__0")).to eq("DEFAULT__my-plugin-1_0_gem__0")
        expect(PythonVenv.venv_name(scope: "DEFAULT", plugin_name: "../x/*")).to eq("DEFAULT_____x__")
      end
    end

    describe ".scope_venv_name?" do
      it "accepts a name venv_name could build for the scope" do
        expect(PythonVenv.scope_venv_name?("DEFAULT__demo", "DEFAULT")).to be true
      end

      it "rejects another scope's venv, the bare prefix, and unsanitized names" do
        expect(PythonVenv.scope_venv_name?("OTHER__demo", "DEFAULT")).to be false
        expect(PythonVenv.scope_venv_name?("DEFAULT__", "DEFAULT")).to be false
        expect(PythonVenv.scope_venv_name?("DEFAULT__../OTHER__demo", "DEFAULT")).to be false
        expect(PythonVenv.scope_venv_name?("DEFAULT__*", "DEFAULT")).to be false
      end

      # ScopeModel allows one trailing '_', so scope "DEFAULT_" names its venvs
      # "DEFAULT___<plugin>", which also starts with "DEFAULT__"
      it "keeps a scope ending in '_' and the scope without it apart" do
        expect(PythonVenv.scope_venv_name?("DEFAULT___demo", "DEFAULT")).to be false
        expect(PythonVenv.scope_venv_name?("DEFAULT___demo", "DEFAULT_")).to be true
        expect(PythonVenv.scope_venv_name?("DEFAULT__demo", "DEFAULT_")).to be false
      end
    end

    describe "venv paths" do
      it "puts .venv and the marker under the venv root" do
        expect(PythonVenv.venv_root("DEFAULT__demo")).to eq("/gems/plugin_venvs/DEFAULT__demo")
        expect(PythonVenv.venv_dir("DEFAULT__demo")).to eq("/gems/plugin_venvs/DEFAULT__demo/.venv")
        expect(PythonVenv.marker_path("DEFAULT__demo")).to eq("/gems/plugin_venvs/DEFAULT__demo/.uv_managed")
      end
    end

    describe ".plugin_venv_path" do
      it "sanitizes the scope and plugin name" do
        expected_path = "/gems/plugin_venvs/MY_SCOPE__demo_plugin_1_0/.venv"
        allow(File).to receive(:directory?).with(expected_path).and_return(true)
        allow(File).to receive(:exist?).and_call_original
        allow(File).to receive(:exist?).with(File.join(File.dirname(expected_path), ".uv_managed")).and_return(true)

        result = PythonVenv.plugin_venv_path(scope: "MY SCOPE", plugin_name: "demo/plugin@1.0")

        expect(result).to eq(expected_path)
      end

      it "returns nil when the plugin venv does not exist" do
        allow(File).to receive(:directory?).with("/gems/plugin_venvs/DEFAULT__missing/.venv").and_return(false)

        result = PythonVenv.plugin_venv_path(scope: "DEFAULT", plugin_name: "missing")

        expect(result).to be_nil
      end

      # uvinstall creates .venv before it installs anything and writes
      # .uv_managed only when the install succeeds. A failed install's partial
      # venv must not go first on PYTHONPATH and shadow the shared packages.
      it "returns nil for a venv that a failed install left without its .uv_managed marker" do
        Dir.mktmpdir do |venvs_dir|
          stub_const("OpenC3::PythonVenv::PLUGIN_VENVS_DIR", venvs_dir)
          FileUtils.mkdir_p(File.join(venvs_dir, "DEFAULT__partial", ".venv"))

          expect(PythonVenv.plugin_venv_path(scope: "DEFAULT", plugin_name: "partial")).to be_nil

          FileUtils.touch(File.join(venvs_dir, "DEFAULT__partial", ".uv_managed"))
          expect(PythonVenv.plugin_venv_path(scope: "DEFAULT", plugin_name: "partial"))
            .to eq(File.join(venvs_dir, "DEFAULT__partial", ".venv"))
        end
      end
    end
  end
end
