---
sidebar_position: 5
title: Command Line Interface
description: Using openc3.sh
sidebar_custom_props:
  myEmoji: ⌨️
---

The COSMOS Command Line Interface is a command on `openc3.sh` and `openc3.bat` which are included in the COSMOS [project](https://github.com/OpenC3/cosmos-project) (more about [projects](architecture#projects)).

If you followed the [Installation Guide](installation.md) you should already be inside a cloned [cosmos-project](https://github.com/OpenC3/cosmos-project) which is in your PATH (necessary for openc3.bat / openc3.sh to be resolved). To see all the available type the following:

```bash
% openc3.sh cli
Usage:
  cli help                          # Displays this information
  cli rake                          # Runs rake in the local directory
  cli irb                           # Runs irb in the local directory
  cli script                        # Interact with scripts. Run with --help for more info.
  cli validate /PATH/FILENAME.gem SCOPE variables.json  # Validate a COSMOS plugin gem file
    OPTIONS: --plugin-hash plugin_hash.json validates a plugin hash of an uploaded gem (used by Admin)
  cli load /PATH/FILENAME.gem SCOPE plugin_hash.json    # Loads a COSMOS plugin gem file
    OPTIONS: --variables lets you pass a path to a JSON file containing your plugin\'s variables
  cli list <SCOPE>                  # Lists installed plugins, SCOPE is DEFAULT if not given
  cli unload PLUGIN_NAME [SCOPE]    # Unload an installed COSMOS plugin
  cli generate TYPE OPTIONS         # Generate various COSMOS entities
    OPTIONS: --ruby or --python is required to specify the language in the generated code unless OPENC3_LANGUAGE is set
  cli bridge CONFIG_FILENAME        # Run COSMOS host bridge
  cli bridgegem gem_name variable1=value1 variable2=value2 # Runs bridge using gem bridge.txt
  cli bridgesetup CONFIG_FILENAME   # Create a default config file
  cli pkginstall PKGFILENAME SCOPE  # Install loaded package (Ruby gem or python package)
  cli pkguninstall PKGFILENAME SCOPE  # Uninstall loaded package (Ruby gem or python package)
  cli xtce_converter                # Convert to and from the XTCE format. Run with --help for more info.
  cli cstol_converter               # Converts CSTOL files (.prc) to COSMOS. Run with --help for more info.
  cli setpassword                   # Set the initial password from OPENC3_API_PASSWORD env var
  cli migratetouv PLUGIN_NAME SCOPE # Migrate plugin to per-plugin UV virtual environment
  cli lock [PLUGIN_DIR]             # Lock a Python plugin's dependencies (uv lock), optionally then build
  cli bundlewheels [PLUGIN_DIR]     # Bundle Python wheels for [tool.openc3] offline_install
  cli verifywheels PLUGIN.gem       # Report whether a plugin's bundled Python wheels install offline
```

:::note[seccomp profile]
You can safely ignore `WARNING: daemon is not using the default seccomp profile`
:::

### COSMOS Autocompletion in ZSH

Create a directory in your home for the autocomplete file if you do not have one already. For example, create `~/.zsh/completions/` by running `mkdir -p ~/.zsh/completions`.

Then, copy `_openc3` from a cloned [cosmos-project](https://github.com/OpenC3/cosmos-project) repository and add the following to your `~/.zshrc` file:

```shell
fpath=(~/.zsh/completions $fpath)
autoload -Uz compinit
compinit
```

Then, either run `exec zsh` in your current shell or open a new shell in your terminal application.

:::note[issues getting argument completion]
If you are having issues getting "argument completion" working for `openc3.sh` try clearing the ZSH autocomplete cache running `rm ~/.zcompdump*` and then reinitialize the completion system with `compinit`.
:::

## Rake

<span class="badge badge--secondary since-heading">Since 5.0.0</span>

You can execute rake tasks using `openc3.sh cli rake`. The most typical usage is to generate a plugin and then build it. For example:

```bash
% openc3.sh cli rake build
```

A generated plugin keeps its version in `PLUGIN_VERSION` at the top of its `Rakefile`, and `rake build` builds the gem at that version. `rake build VERSION=1.0.0` builds a different version once without changing any file.

### Setting the Plugin Version

<span class="badge badge--secondary since-heading">Since _Coming Soon_</span>

Change the version with `rake version` rather than by editing the `Rakefile`:

```bash
% openc3.sh cli rake version VERSION=1.2.0
```

In a Python plugin, `rake version` runs `uv version`, which writes the version into `pyproject.toml` and `uv.lock`, then copies it into `PLUGIN_VERSION`, so the three always match. A Python plugin can also bump the version with `BUMP` set to `major`, `minor`, `patch`, `stable`, `alpha`, `beta` or `rc`, comma separated to combine them:

```bash
% openc3.sh cli rake version BUMP=beta        # 0.0.1b0 -> 0.0.1b1
% openc3.sh cli rake version BUMP=patch,beta  # 0.0.1b1 -> 0.0.2b1
% openc3.sh cli rake version BUMP=stable      # 0.0.2b1 -> 0.0.2
```

A version is `X.Y.Z`, optionally followed by a [PEP 440](https://peps.python.org/pep-0440/) prerelease: `1.2.0a1`, `1.2.0b1` or `1.2.0rc1`, with no leading zeros. Ruby plugins use this spelling too, because RubyGems stores a semver `1.2.0-beta.1` as `1.2.0.pre.beta.1`, which sorts after `1.2.0b2`, so a plugin mixing the two would order its prereleases wrong. In a Python plugin uv also accepts `VERSION=1.2.0-beta.1` and writes it as `1.2.0b1`. `post` and `dev` versions are rejected, because RubyGems sorts them before the release. A Ruby plugin has no `pyproject.toml`, so it takes only `VERSION`.

Commit the change before you release. The plugin's Release workflow builds `PLUGIN_VERSION` when its version is left empty, and stops if the version you give doesn't match it.

Plugins generated before this change have no `PLUGIN_VERSION` and still need `rake build VERSION=X.Y.Z`. To give one a `PLUGIN_VERSION`, see the next section.

### Moving an Existing Plugin to PLUGIN_VERSION

<span class="badge badge--secondary since-heading">Since _Coming Soon_</span>

A plugin generated before `PLUGIN_VERSION` keeps working without changes. To move it over, take the new files from a plugin generated with the same name, in an empty directory outside the plugin:

```bash
% mkdir /tmp/fresh && cd /tmp/fresh
% openc3.sh cli generate plugin demo --python   # or --ruby, same name as your plugin
```

Then, in your plugin:

1. **Rakefile.** Replace it with the new `Rakefile`. If you added your own tasks, copy them across; the new file has no plugin-specific content, so it fits any plugin.
2. **Gemspec.** Replace the `s.version = ...` line with the new gemspec's, which reads `PLUGIN_VERSION` from the `Rakefile`.
3. **justfile** (if your plugin has one). Copy the new `build` and `version` recipes.
4. **Release workflow** (if your plugin has one). In `.github/workflows/release.yml`, set the `version` input to `required: false`, so it can be left empty to release `PLUGIN_VERSION`.
5. **Set the version.** Run `rake version` with the next version you will release:

   ```bash
   % openc3.sh cli rake version VERSION=1.3.0
   ```

   In a Python plugin this also writes the version into `pyproject.toml` and `uv.lock`, replacing the old placeholder `0.0.0`.

6. Commit the changes, then build with `rake build` and no `VERSION`.

If the plugin has released a semver prerelease such as `1.2.0-beta.3`, don't follow it with a PEP 440 alpha or beta of the same version. RubyGems sorts `1.2.0b4` and `1.2.0a1` before `1.2.0-beta.3`, so users and the App Store would see the older prerelease as newest. Go to `1.2.0rc1`, `1.2.0` or a later version such as `1.2.1b0` instead. All of those sort after it.

## IRB

<span class="badge badge--secondary since-heading">Since 5.5.0</span>

IRB stands for Interactive Ruby and is a way to start a Ruby interpreter that you can play around with. When using it from the CLI, it includes the COSMOS Ruby path so you can `require 'cosmos'` and try out various methods. For example:

```bash
% openc3.sh cli irb
irb(main):001:0> require 'cosmos'
=> true
irb(main):002:0> Cosmos::Api::WHITELIST
=>
["get_interface",
 "get_interface_names",
 ...
]
```

## Script

<span class="badge badge--secondary since-heading">Since 5.19.0</span>

The script methods allow you to list the available scripts, spawn a script, and run a script while monitoring its output. Note that you must set the OPENC3_API_PASSWORD in COSMOS Core and both the OPENC3_API_USER and OPENC3_API_PASSWORD in COSMOS Enterprise.

:::note[Offline Access Token (since 6.3.0)]
You must visit the frontend Script Runner page as the OPENC3_API_USER or run "openc3.sh cli script init" in order to obtain an offline access token before the other script cli methods will work.
:::

### Init (Enterprise Only)

<span class="badge badge--secondary since-heading">Since 6.3.0</span>

Obtain an offline access token without visiting the frontend GUI. This is required when running in a headless CI/CD environment before accessing any of the other commands.

### List

<span class="badge badge--secondary since-heading">Since 5.19.0</span>

List all the available scripts which includes all the files in every target directory. You can filter this list using bash to only include procedures, Ruby files, Python files, etc.

```bash
% export OPENC3_API_USER=operator
% export OPENC3_API_PASSWORD=operator
% openc3.sh cli script list
EXAMPLE/cmd_tlm/example_cmds.txt
EXAMPLE/cmd_tlm/example_tlm.txt
...
```

### Spawn

<span class="badge badge--secondary since-heading">Since 5.19.0</span>

The ID of the spawned script is returned. You can connect to it in Script Runner by visiting `http://localhost:2900/tools/scriptrunner/1` where the final value is the ID. For available options see `Run`.

```bash
% openc3.sh cli script spawn INST/procedures/checks.rb
4
```

### Run

<span class="badge badge--secondary since-heading">Since 5.19.0</span>

Run spawns the script and then captures the output and prints it to the shell. Note that this will not work with user input prompts so the script must be written to prevent user input. You can also pass variables to the script as shown in the CLI help.

```bash
% openc3.sh cli script run INST/procedures/stash.rb
Filename INST/procedures/stash.rb scope DEFAULT
2025/03/22 19:50:40.429 (SCRIPTRUNNER): Script config/DEFAULT/targets/INST/procedures/stash.rb spawned in 0.796683293 seconds <ruby 3.2.6>
2025/03/22 19:50:40.453 (SCRIPTRUNNER): Starting script: stash.rb, line_delay = 0.1
At [INST/procedures/stash.rb:3] state [running]
At [INST/procedures/stash.rb:4] state [running]
2025/03/22 19:50:40.732 (stash.rb:4): key1: val1
At [INST/procedures/stash.rb:5] state [running]
At [INST/procedures/stash.rb:6] state [running]
2025/03/22 19:50:40.936 (stash.rb:6): key2: val2
At [INST/procedures/stash.rb:7] state [running]
2025/03/22 19:50:41.039 (stash.rb:7): CHECK: 'val1' == 'val1' is TRUE
At [INST/procedures/stash.rb:8] state [running]
2025/03/22 19:50:41.146 (stash.rb:8): CHECK: 'val2' == 'val2' is TRUE
At [INST/procedures/stash.rb:9] state [running]
2025/03/22 19:50:41.256 (stash.rb:9): CHECK: '["key1", "key2"]' == '["key1", "key2"]' is TRUE
At [INST/procedures/stash.rb:10] state [running]
At [INST/procedures/stash.rb:11] state [running]
At [INST/procedures/stash.rb:12] state [running]
2025/03/22 19:50:41.556 (stash.rb:12): CHECK: '{"key1"=>1, "key2"=>2}' == '{"key1"=>1, "key2"=>2}' is TRUE
At [INST/procedures/stash.rb:13] state [running]
At [INST/procedures/stash.rb:14] state [running]
2025/03/22 19:50:41.763 (stash.rb:14): CHECK: true == true is TRUE
At [INST/procedures/stash.rb:15] state [running]
At [INST/procedures/stash.rb:16] state [running]
At [INST/procedures/stash.rb:17] state [running]
At [INST/procedures/stash.rb:18] state [running]
2025/03/22 19:50:42.176 (stash.rb:18): CHECK: '[1, 2, [3, 4]]' == '[1, 2, [3, 4]]' is TRUE
At [INST/procedures/stash.rb:19] state [running]
At [INST/procedures/stash.rb:21] state [running]
At [INST/procedures/stash.rb:22] state [running]
At [INST/procedures/stash.rb:23] state [running]
2025/03/22 19:50:42.587 (stash.rb:23): CHECK: '{"one"=>1, "two"=>2, "string"=>"string"}' == '{"one"=>1, "two"=>2, "string"=>"string"}' is TRUE
At [INST/procedures/stash.rb:24] state [running]
2025/03/22 19:50:42.697 (SCRIPTRUNNER): Script completed: stash.rb
At [INST/procedures/stash.rb:0] state [stopped]
script complete
%
```

You can also run Test Runner suites by passing the `--suite SUITE`, `--group GROUP`, and `--script SCRIPT` options as shown below. Pass the `--method` option to run `--method setup` or `--method teardown`. The default is `--method start`. In addition you can pass an `--options` argument to control the flags set in the Test Runner GUI (the default is `continueAfterError`) and a `--format` option to output results as `text` (default) or `ctrf` for CI/CD integration. See the CLI help for more information.

**Text Format (default):**

```bash
% openc3.sh cli script run INST2/procedures/my_script_suite.py --suite MySuite --group ExampleGroup --script script_2
Filename INST2/procedures/my_script_suite.py scope DEFAULT
...
2026-04-02T19:45:44.131468Z (SCRIPTRUNNER): Script completed: my_script_suite.py
At [INST2/procedures/my_script_suite.py:0] state [completed]
--- Script Report ---

Settings:
Manual = False
Pause on Error = False
Continue After Error = True
Abort After Error = False
Loop = False
Break Loop On Error = False

Results:
2026-04-02T19:45:41.228209Z: Executing MySuite:ExampleGroup:script_2
2026-04-02T19:45:44.041472Z: ExampleGroup:script_2:PASS
  This test verifies requirement 2

2026-04-02T19:45:44.044982Z: Completed MySuite:ExampleGroup:script_2

--- Test Summary ---

Run Time: 2.8167383670806885
Total Tests: 1
Pass: 1
Skip: 0
Fail: 0

script complete
```

**CTRF Format (for CI/CD):**

You can output test results in [CTRF (Common Test Report Format)](https://ctrf.io/) JSON format for integration with CI/CD pipelines:

```bash
% openc3.sh cli script run INST2/procedures/my_script_suite.py --suite MySuite --group ExampleGroup --script script_2 --format ctrf
{
  "results": {
    "tool": {
      "name": "COSMOS Script Runner",
      "version": "7.0.0"
    },
    "summary": {
      "tests": 1,
      "passed": 1,
      "failed": 0,
      "pending": 0,
      "skipped": 0,
      "other": 0,
      "start": 1712087141228.209,
      "stop": 1712087144044.982
    },
    "tests": [
      {
        "name": "ExampleGroup:script_2",
        "status": "passed",
        "duration": 2816.763
      }
    ],
    "extra": {
      "manual": "False",
      "pauseOnError": "False",
      "continueAfterError": "True",
      "abortAfterError": "False",
      "loop": "False",
      "breakLoopOnError": "False"
    }
  }
}
```

### Running

<span class="badge badge--secondary since-heading">Since 6.5.0</span>

List all the running scripts. Add the --verbose option to print the raw output.

```bash
% openc3.sh cli script running
ID    User                 Filename                       Start Time             State
5     The Operator         INST/procedures/collect.rb     2025-06-06T22:40:48Z   paused
4     The Operator         INST/procedures/checks.rb      2025-06-06T22:40:21Z   error
```

### Status

<span class="badge badge--secondary since-heading">Since 6.5.0</span>

List status for a specific script based on the script ID. Add the --verbose option to print the raw output.

```bash
% openc3.sh cli script status 5
ID    User                 Filename                       Start Time             State
5     The Operator         INST/procedures/collect.rb     2025-06-06T22:40:48Z   paused
```

### Stop

<span class="badge badge--secondary since-heading">Since 6.5.0</span>

Stop a script based on the script ID.

```bash
% openc3.sh cli script stop 5
```

## Validate

<span class="badge badge--secondary since-heading">Since 5.0.0</span>

Validate is used to validate built COSMOS plugins. It walks through the installation process without actually installing the plugin.

```bash
% openc3.sh cli validate openc3-cosmos-cfdp-1.0.0.gem
Installing openc3-cosmos-cfdp-1.0.0.gem
Successfully validated openc3-cosmos-cfdp-1.0.0.gem
```

You can optionally pass it the scope to install the plugin in (for Enterprise) and the path to a JSON file containing your plugin variables. If using COSMOS Core, use `DEFAULT` for the scope. If you pass a variables file, any variables not defined in the file will take the default value (as defined in your `plugin.txt` file).

## Load

<span class="badge badge--secondary since-heading">Since 5.0.0</span>

Load can load a plugin into COSMOS without using the GUI. This is useful for scripts or CI/CD pipelines.

```bash
% openc3.sh cli load openc3-cosmos-cfdp-1.0.0.gem
Loading new plugin: openc3-cosmos-cfdp-1.0.0.gem
{"name"=>"openc3-cosmos-cfdp-1.0.0.gem", "variables"=>{"cfdp_microservice_name"=>"CFDP", "cfdp_route_prefix"=>"/cfdp", "cfdp_port"=>"2905", "cfdp_cmd_target_name"=>"CFDP2", "cfdp_cmd_packet_name"=>"CFDP_PDU", "cfdp_cmd_item_name"=>"PDU", "cfdp_tlm_target_name"=>"CFDP2", "cfdp_tlm_packet_name"=>"CFDP_PDU", "cfdp_tlm_item_name"=>"PDU", "source_entity_id"=>"1", "destination_entity_id"=>"2", "root_path"=>"/DEFAULT/targets_modified/CFDP/tmp", "bucket"=>"config", "plugin_test_mode"=>"false"}, "plugin_txt_lines"=>["VARIABLE cfdp_microservice_name CFDP", "VARIABLE cfdp_route_prefix /cfdp", "VARIABLE cfdp_port 2905", "", "VARIABLE cfdp_cmd_target_name CFDP2", "VARIABLE cfdp_cmd_packet_name CFDP_PDU", "VARIABLE cfdp_cmd_item_name PDU", "", "VARIABLE cfdp_tlm_target_name CFDP2", "VARIABLE cfdp_tlm_packet_name CFDP_PDU", "VARIABLE cfdp_tlm_item_name PDU", "", "VARIABLE source_entity_id 1", "VARIABLE destination_entity_id 2", "VARIABLE root_path /DEFAULT/targets_modified/CFDP/tmp", "VARIABLE bucket config", "", "# Set to true to enable a test configuration", "VARIABLE plugin_test_mode \"false\"", "", "MICROSERVICE CFDP <%= cfdp_microservice_name %>", "  WORK_DIR .", "  ROUTE_PREFIX <%= cfdp_route_prefix %>", "  ENV OPENC3_ROUTE_PREFIX <%= cfdp_route_prefix %>", "  ENV SECRET_KEY_BASE 324973597349867207430793759437697498769349867349674", "  PORT <%= cfdp_port %>", "  CMD rails s -b 0.0.0.0 -p <%= cfdp_port %> -e production", "  # MIB Options Follow -", "  # You will need to modify these for your mission", "  OPTION source_entity_id <%= source_entity_id %>", "  OPTION tlm_info <%= cfdp_tlm_target_name %> <%= cfdp_tlm_packet_name %> <%= cfdp_tlm_item_name %>", "  OPTION destination_entity_id <%= destination_entity_id %>", "  OPTION cmd_info <%= cfdp_cmd_target_name %> <%= cfdp_cmd_packet_name %> <%= cfdp_cmd_item_name %>", "  OPTION root_path <%= root_path %>", "  <% if bucket.to_s.strip != '' %>", "    OPTION bucket <%= bucket %>", "  <% end %>", "", "<% include_test = (plugin_test_mode.to_s.strip.downcase == \"true\") %>", "<% if include_test %>", "  TARGET CFDPTEST CFDP", "  TARGET CFDPTEST CFDP2", "", "  MICROSERVICE CFDP CFDP2", "    WORK_DIR .", "    ROUTE_PREFIX /cfdp2", "    ENV OPENC3_ROUTE_PREFIX /cfdp2", "    ENV SECRET_KEY_BASE 324973597349867207430793759437697498769349867349674", "    PORT 2906", "    CMD rails s -b 0.0.0.0 -p 2906 -e production", "    OPTION source_entity_id <%= destination_entity_id %>", "    OPTION tlm_info CFDP CFDP_PDU PDU", "    OPTION destination_entity_id <%= source_entity_id %>", "    OPTION cmd_info CFDP CFDP_PDU PDU", "    OPTION root_path <%= root_path %>", "    <% if bucket.to_s.strip != '' %>", "      OPTION bucket <%= bucket %>", "    <% end %>", "", "  <% test_host = ENV['KUBERNETES_SERVICE_HOST'] ? (scope.to_s.downcase + \"-interface-cfdp2-int-service\") : \"openc3-operator\" %>", "  INTERFACE CFDP_INT tcpip_client_interface.rb <%= test_host %> 2907 2907 10.0 nil LENGTH 0 32 4 1 BIG_ENDIAN 0 nil nil true", "    MAP_TARGET CFDP", "", "  INTERFACE CFDP2_INT tcpip_server_interface.rb 2907 2907 10.0 nil LENGTH 0 32 4 1 BIG_ENDIAN 0 nil nil true", "    PORT 2907", "    MAP_TARGET CFDP2", "<% end %>"], "needs_dependencies"=>false, "updated_at"=>nil}
Updating local plugin files: /plugins/DEFAULT/openc3-cosmos-cfdp
```

You can optionally pass it the scope to install the plugin in (for Enterprise) and the path to a JSON file containing the entire `plugin_hash` for your plugin. This lets you manually set things like the installed name, `updated_at` timestamp, and other properties. Use this carefully.

There is also a `--variables` option, which allows you to pass the path to a JSON file containing your plugin variables. This is the same as the optional variables file mentioned above for `cli validate`.

### Upgrading an Installed Plugin

When you run `cli load` without a plugin hash file, COSMOS decides whether the gem upgrades an installed plugin by comparing names. It takes the gem file name, drops `.gem`, and drops everything after the **last hyphen**, which it treats as the version. It does the same to each installed plugin name, after removing the `__<timestamp>` suffix that `cli list` shows.

- **Names match and the file name is different:** COSMOS upgrades that plugin and keeps its existing plugin variables.
- **Names match and the file name is identical:** COSMOS prints `No version change detected` and changes nothing.
- **No name matches:** COSMOS installs the gem as a new plugin. If the new plugin defines a microservice the installed one already has, the install fails with an error such as `openc3_microservices:DEFAULT__USER__CFDP already exists at create`.

**Don't rename the gem file.** Load it under the name `gem build` gives it, `<gem name>-<version>.gem`. COSMOS also uses the file name to decide which old versions of the gem to remove on install, and which gem to remove on unload (see [Microservices](/docs/development/microservices)). A renamed file can stop upgrades from matching and leave old gems behind in `/gems/gems`.

If your pipeline needs to tag each build with an identifier such as a commit hash, put it in the version when you build, separated by a period:

```bash
% openc3.sh cli rake build VERSION=1.0.1.abcdefg
```

This produces `openc3-cosmos-cfdp-1.0.1.abcdefg.gem`. RubyGems treats a version that contains letters as a prerelease, which COSMOS installs normally.

| Gem file                               | Compared as                | Upgrades an installed `openc3-cosmos-cfdp-1.0.0.gem`?                                                                 |
| -------------------------------------- | -------------------------- | --------------------------------------------------------------------------------------------------------------------- |
| `openc3-cosmos-cfdp-1.0.1.gem`         | `openc3-cosmos-cfdp`       | Yes                                                                                                                   |
| `openc3-cosmos-cfdp-1.0.1.abcdefg.gem` | `openc3-cosmos-cfdp`       | Yes                                                                                                                   |
| `openc3-cosmos-cfdp-1.0.1-abcdefg.gem` | `openc3-cosmos-cfdp-1.0.1` | No. It installs as a new plugin, old gems aren't cleaned up, and the gem can't be removed when the plugin is unloaded |
| `openc3-cosmos-cfdp-1.0.1_abcdefg.gem` | `openc3-cosmos-cfdp`       | Yes, but the gem can't be removed when the plugin is unloaded                                                         |

If a plugin is already installed under a name that won't match, upgrade it once from the [Admin Plugins tab](/docs/tools/admin#plugins). That keeps its variables and installs it under the new file name, so later `cli load` upgrades match on their own. Running `cli unload` and then `cli load` also works, but the plugin variables go back to their defaults.

## List

<span class="badge badge--secondary since-heading">Since 5.16.0</span>

List displays all the installed plugins.

```bash
% openc3.sh cli list
openc3-cosmos-cfdp-1.0.0.gem__20250325160956
openc3-cosmos-demo-6.2.2.pre.beta0.20250325143120.gem__20250325160201
openc3-cosmos-enterprise-tool-admin-6.2.2.pre.beta0.20250325155648.gem__20250325160159
openc3-cosmos-tool-autonomic-6.2.2.pre.beta0.20250325155658.gem__20250325160225
openc3-cosmos-tool-bucketexplorer-6.2.2.pre.beta0.20250325143107.gem__20250325160227
openc3-cosmos-tool-calendar-6.2.2.pre.beta0.20250325155654.gem__20250325160224
openc3-cosmos-tool-cmdhistory-6.2.2.pre.beta0.20250325155651.gem__20250325160212
openc3-cosmos-tool-cmdsender-6.2.2.pre.beta0.20250325143111.gem__20250325160211
openc3-cosmos-tool-cmdtlmserver-6.2.2.pre.beta0.20250325143114.gem__20250325160208
openc3-cosmos-tool-dataextractor-6.2.2.pre.beta0.20250325143104.gem__20250325160219
openc3-cosmos-tool-dataviewer-6.2.2.pre.beta0.20250325143108.gem__20250325160220
openc3-cosmos-tool-docs-6.2.2.pre.beta0.20250325155535.gem__20250325160228
openc3-cosmos-tool-grafana-6.2.2.pre.beta0.20250325155658.gem__20250325160233
openc3-cosmos-tool-handbooks-6.2.2.pre.beta0.20250325143113.gem__20250325160222
openc3-cosmos-tool-iframe-6.2.2.pre.beta0.20250325143110.gem__20250325160158
openc3-cosmos-tool-limitsmonitor-6.2.2.pre.beta0.20250325155448.gem__20250325160209
openc3-cosmos-tool-packetviewer-6.2.2.pre.beta0.20250325143104.gem__20250325160215
openc3-cosmos-tool-scriptrunner-6.2.2.pre.beta0.20250325143111.gem__20250325160214
openc3-cosmos-tool-tablemanager-6.2.2.pre.beta0.20250325143116.gem__20250325160223
openc3-cosmos-tool-tlmgrapher-6.2.2.pre.beta0.20250325143105.gem__20250325160218
openc3-cosmos-tool-tlmviewer-6.2.2.pre.beta0.20250325143108.gem__20250325160216
openc3-enterprise-tool-base-6.2.2.pre.beta0.20250325155704.gem__20250325160153
```

## Unload

Unload removes an installed plugin from COSMOS without using the GUI. This is the counterpart to `cli load`.

```bash
% openc3.sh cli unload openc3-cosmos-cfdp-1.0.0.gem__20250325160956
```

You can find the full plugin name (including the timestamp suffix) by running `cli list`. You can optionally pass the scope to unload from (defaults to `DEFAULT`).

```bash
% openc3.sh cli unload openc3-cosmos-cfdp-1.0.0.gem__20250325160956 SCOPE_NAME
```

## Generate

<span class="badge badge--secondary since-heading">Since 5.0.0</span>

Generate is used to scaffold new COSMOS plugins, targets, conversions, and more! See the [Generators](/docs/getting-started/generators) page for more information.

## Bridge

<span class="badge badge--secondary since-heading">Since 5.0.0</span>

A COSMOS Bridge is a small application that is run on the local computer to connect to hardware not available to Docker containers. A good example is connecting to a serial port on a non-linux system. See the
[Bridge Guide](/docs/guides/bridges) for more information. Note that the `bridgegem` subcommand was added in 5.5.0.

## Pkginstall and pkguninstall

<span class="badge badge--secondary since-heading">Since 5.12.0</span>

Allows you to install or remove Ruby gems or Python wheels into COSMOS. These are dependencies that are not packaged with the COSMOS plugin itself.

A Python wheel always installs into the shared `/gems/python_packages` folder, which is on the `PYTHONPATH` of scripts and plugin microservices. There is no option to choose a plugin venv. To install into one plugin's venv, upload the wheel on the [Admin Packages tab](/docs/tools/admin#packages) and select the venv there.

```bash
% openc3.sh cli pkginstall rspec-3.13.0.gem
```

## XTCE Converter

<span class="badge badge--secondary since-heading">Since 5.0.0</span>

Converts from the XTCE format to the COSMOS format and also exports XTCE files given a COSMOS plugin.

```bash
% openc3.sh cli xtce_converter
Usage: xtce_converter [options] --import input_xtce_filename --output output_dir
       xtce_converter [options] --plugin /PATH/FILENAME.gem --output output_dir --variables variables.txt

    -h, --help                       Show this message
    -i, --import VALUE               Import the specified .xtce file
    -o, --output DIRECTORY           Create files in the directory
    -p, --plugin PLUGIN              Export .xtce file(s) from the plugin
    -v, --variables                  Optional variables file to pass to the plugin
```

## Set Password

<span class="badge badge--secondary since-heading">Since 7.0.1</span>

Sets the initial COSMOS password from the `OPENC3_API_PASSWORD` environment variable. This allows you to skip the password creation screen in the web interface, which is useful for automated or scripted deployments.

The password must be at least 8 characters. This command will fail if a password has already been set — use the web interface to change an existing password.

```bash
% openc3.sh cli setpassword
Password set successfully.
```

:::note[OPENC3_API_PASSWORD]
The `OPENC3_API_PASSWORD` environment variable must be set (typically in your `.env` file). The password is read from this variable, not from a command line argument, to avoid exposing it in shell history.
:::

## Initsettings

<span class="badge badge--secondary since-heading">Since 7.3.1</span>

Seeds the [Admin Settings](/docs/tools/admin#settings) from `OPENC3_SETTING_<NAME>` environment variables. This lets you configure the default time zone, time format, theme, package URLs and the other server-side settings at deploy time, instead of clicking through the Admin Console after each fresh install.

The init container runs this automatically on every start, so normally you only add the variables and start COSMOS. Add them to the `openc3-cosmos-init` service in `compose.override.yaml`:

```yaml
services:
  openc3-cosmos-init:
    environment:
      - OPENC3_SETTING_TIME_ZONE=UTC
      - OPENC3_SETTING_TIME_FORMAT=24hr
      - OPENC3_SETTING_THEME=cosmosDarkSlate
      - OPENC3_SETTING_PYPI_URL=https://pypi.org
```

The variable name is `OPENC3_SETTING_` plus the setting name in upper case, so `OPENC3_SETTING_TIME_ZONE` sets `time_zone`. These variables are not listed in `compose.yaml` - adding them to an override is what makes them reach the container, so no `compose.yaml` edit is needed to add a setting. See [Docker Compose](../configuration/compose.md) for how the two compose files merge, and [Environment Variables](../configuration/environment.md) for where a given value belongs.

Run `openc3.sh cli initsettings --help` to list every setting that can be seeded, its allowed values, and the shape of each JSON setting. The list comes from the running version, so it can't drift from what your COSMOS actually accepts.

:::note[Not every control on the Settings tab is a server-side setting]
Only settings stored server-side (in Redis) can be seeded, and `--help` lists exactly those. Some controls on the Admin Settings tab write to the browser's local storage instead, so they are per-browser and cannot be set from the environment:

- **Code Editor Settings** - Vim mode and the default scripting language are browser-local. The Script File Locking and Script Lifecycle switches on that same card are server-side (`script_runner_locking`, `script_runner_lifecycle`) and can be seeded.
- **Suppressed Warnings** and **Default Configs** - entirely browser-local.
:::

### Admin Console edits are kept

initsettings records each value it writes, so a later init can tell a setting nobody touched from one an operator changed:

- A setting that does not exist yet is written
- A setting still holding the value last seeded is updated, so changing a variable's value and restarting works
- A setting changed in the Admin Console is left alone on every later init
- Commenting out a variable does not revert the setting

To replace an Admin Console edit with the environment value, set `OPENC3_SETTINGS_OVERWRITE=true` to make the environment authoritative.

:::note[Upgrading from a version before this command existed]
Settings written by an earlier release carry no record of having been seeded, so they all count as operator-edited and are left alone no matter what the environment says. On such an upgrade, run one init with `OPENC3_SETTINGS_OVERWRITE=true` to adopt the environment values, then turn it back off.
:::

### Typos are reported, not fatal

An unrecognized setting name, an invalid value, or malformed JSON is reported in the init logs and that one setting is skipped - init still finishes and COSMOS uses the default. Nothing reads a misspelled key, so `OPENC3_SETTING_TIME_ZONES=UTC` would otherwise leave you believing you configured a setting you did not.

```bash
% openc3.sh cli initsettings
ERROR: 'time_zones' is not a known COSMOS setting. Did you mean 'time_zone'?
```

`OPENC3_SETTINGS_STRICT=true` turns the same problem into a failed init instead. It is off by default because the init container restarts on failure, so a typo in a cosmetic setting would crash loop COSMOS with the cause buried in restarting container logs. Turn it on for a deployment that would rather not come up than come up misconfigured.

### Controlling how the settings are applied

Three variables on the init container control the behavior above rather than setting a value. Unlike the settings themselves, none of them is seeded - all three are re-read on every init.

| Variable | Default | Effect when true |
| --- | --- | --- |
| `OPENC3_SETTINGS_OVERWRITE` | off | Rewrite every `OPENC3_SETTING_*` value on every init, discarding Admin Console edits |
| `OPENC3_SETTINGS_ALLOW_UNKNOWN` | off | Accept a setting name this COSMOS version doesn't recognize, for one added by a newer tool |
| `OPENC3_SETTINGS_STRICT` | off | Exit non-zero when a setting is rejected, failing init, rather than skipping that setting |

```yaml
services:
  openc3-cosmos-init:
    environment:
      - OPENC3_SETTING_TIME_ZONE=UTC
      # Make this file authoritative: revert Admin Console edits on every init
      - OPENC3_SETTINGS_OVERWRITE=true
```

All three accept `true`/`false`, and `1`/`0` also work. They read their value rather than being enabled by presence, so `OPENC3_SETTINGS_OVERWRITE=false` means off, as it reads - unlike the `OPENC3_NO_*` install flags, where any non-empty value including `0` means on.

### Checking before you start COSMOS

`--dry-run` validates every name and value, writes nothing, and exits non-zero if anything would be skipped. It works before Redis is up, so it can gate a CI job:

```bash
% openc3.sh cli initsettings --dry-run
[dry run] Set default setting 'time_zone' to: "UTC"
[dry run] ERROR: Invalid value "Pacific" for setting 'time_zone'. Must be one of: "local", "UTC"
```

### Exporting what is already configured

`--export` prints every stored setting as a line you can paste into `compose.override.yaml`, already quoted so the JSON settings survive YAML. Configure a setting in the Admin Console, export it, and commit the result - this is far easier than hand-writing a JSON blob like `classification_banner` or `system_health`.

```bash
% openc3.sh cli initsettings --export
# Paste under the openc3-cosmos-init service's "environment:" key in
# compose.override.yaml, keeping this indentation.
      - OPENC3_SETTING_NEWS_FEED=true
      - OPENC3_SETTING_TIME_FORMAT=ampm
      - OPENC3_SETTING_THEME=cosmosDarkSlate
      - "OPENC3_SETTING_SOURCE_URL=https://github.com/OpenC3/cosmos"
```

It reads the stored values, so COSMOS has to be running for it.

:::note[Local Mode]
In [Local Mode](/docs/guides/local-mode) a `plugins/<SCOPE>/settings/<name>.json` file wins over the environment variable for that setting. The files are applied after the variables are, and the Admin Console writes every edit back into them.
:::

## Migrate to UV

Migrates an installed plugin from the shared Python virtual environment to a per-plugin UV virtual environment. This creates an isolated Python environment for the plugin with its own dependencies, preventing version conflicts between plugins.

Plugins installed on COSMOS 7.3+ automatically get per-plugin virtual environments. This command is needed for plugins that were installed on an earlier version and are still using the shared Python environment. It also retries the uv install for a plugin whose uv install failed, which left the plugin on the shared Python environment. Running it on a plugin that is already migrated is a safe no-op.

The `PLUGIN_NAME` argument is the full installed plugin name (including the timestamp suffix), not a `.gem` file path. Use `cli list` to find the installed plugin name. The `SCOPE` argument is optional and defaults to `DEFAULT`.

```bash
% openc3.sh cli list
openc3-cosmos-demo-7.2.0.gem__20260101120000
openc3-cosmos-my-plugin-1.0.0.gem__20260501150000
% openc3.sh cli migratetouv openc3-cosmos-my-plugin-1.0.0.gem__20260501150000
Successfully migrated plugin 'openc3-cosmos-my-plugin-1.0.0.gem__20260501150000' to per-plugin UV venv
```

If the plugin has no Python dependencies (`pyproject.toml` or `requirements.txt`), the command reports success without creating a venv. If the plugin is already migrated, the command is a no-op.

This command performs the same operation as the **Migrate to UV** button in the [Admin Plugins tab](/docs/tools/admin#plugins).

## Lock

<span class="badge badge--secondary since-heading">Since _Coming Soon_</span>

Locks a Python plugin's dependencies: it runs `uv lock` in the plugin directory, which writes `uv.lock` from `pyproject.toml`. It runs in the COSMOS image, so you don't need uv installed. `PLUGIN_DIR` defaults to the current directory. uv resolves against the index in the plugin's `[tool.uv]` settings, or else the `PYPI_URL` the COSMOS image was built with.

Versions already in `uv.lock` are kept unless `pyproject.toml` no longer allows them. `--upgrade-package NAME` (repeatable) upgrades one package to the newest version `pyproject.toml` allows, and `--upgrade` upgrades every package. `--build VERSION` then builds the plugin gem, the same as `openc3.sh cli rake build VERSION=VERSION`:

```bash
% openc3.sh cli lock --upgrade-package numpy --build 1.2.0
uv lock --upgrade-package numpy
Resolved 3 packages in 412ms
Updated numpy v2.4.5 -> v2.4.6
openc3cli bundlewheels
Bundled 2 wheel(s) into python_wheels/ for this machine
  Successfully built RubyGem
```

See [Offline installs with bundled wheels](/docs/configuration/plugins#offline-installs-with-bundled-wheels) for updating a plugin's dependencies and converting an existing plugin.

## Bundle Wheels

<span class="badge badge--secondary since-heading">Since _Coming Soon_</span>

Bundles a Python plugin's locked dependencies into `python_wheels/` so the plugin gem installs on a COSMOS that can't reach a package index. It runs only when the plugin's `pyproject.toml` sets `offline_install = true` in `[tool.openc3]`. Otherwise it bundles nothing, and warns if a `python_wheels/` directory is left over, because the gem would still package those wheels. `PLUGIN_DIR` defaults to the current directory.

The Rakefile generated with the plugin runs this before `gem build`, so you normally run it through `rake build`:

```bash
% openc3.sh cli rake build VERSION=1.0.0
openc3cli bundlewheels
Bundled 7 wheel(s) into python_wheels/ for this machine
  Successfully built RubyGem
```

A plugin generated before this command existed needs its Rakefile and gemspec updated first. See [Converting an existing plugin](/docs/configuration/plugins#converting-an-existing-plugin).

See [Offline installs with bundled wheels](/docs/configuration/plugins#offline-installs-with-bundled-wheels) for the settings and what is checked at build and install time.

## Verify Wheels

<span class="badge badge--secondary since-heading">Since _Coming Soon_</span>

Reports whether a plugin gem built with `offline_install` can install its Python dependencies from its bundled wheels alone, without network access. It checks every wheel in `python_wheels/` against the sha256 recorded in the gem's `uv.lock`, then installs offline for each target and lists which bundled wheel serves each locked package. It exits with status 1 if any check fails, so it can gate a release pipeline.

The targets are the plugin's `python_platforms` and `python_version`, or the machine running the command when the plugin sets neither. Running it through `openc3.sh cli` therefore checks the gem against the COSMOS image. To check a gem against a specific deployment instead, pass `--python-platform` (repeatable) and `--python-version`:

```bash
% openc3.sh cli verifywheels openc3-cosmos-my-plugin-1.0.0.gem --python-platform aarch64-manylinux_2_28 --python-version 3.13
Plugin: openc3-cosmos-my-plugin-1.0.0.gem

Bundled wheels (2), checked against the sha256 in uv.lock:
  numpy-2.4.6-cp313-cp313-manylinux_2_27_x86_64.manylinux_2_28_x86_64.whl  OK
  six-1.17.0-py2.py3-none-any.whl                                          OK

aarch64-manylinux_2_28 / Python 3.13  FAIL
  error: No solution found when resolving dependencies
    cause: Because numpy==2.4.6 has no wheels with a matching platform tag (e.g., `manylinux_2_28_aarch64`) and you require numpy==2.4.6, we can conclude that your requirements are unsatisfiable.

FAIL
```

A target that passes lists each package with its version, wheel, and hash check. A wheel whose bytes differ from `uv.lock` is reported as `HASH MISMATCH`, and a wheel the lock doesn't record as `NOT IN uv.lock`.

## CSTOL Converter

<span class="badge badge--secondary since-heading">Since 5.0.0</span>

Converts from the Colorado System Test and Operations Language (CSTOL) to a COSMOS Script Runner Ruby script. It currently does not support conversion to Python. Simply run it in the same directory as CSTOL files (\*.prc) and it will convert them all.

```bash
% openc3.sh cli cstol_converter
```
