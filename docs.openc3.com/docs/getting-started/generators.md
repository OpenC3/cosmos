---
sidebar_position: 7
title: Code Generators
description: Using openc3.sh to generate code
sidebar_custom_props:
  myEmoji: 🏭
---

The COSMOS Code Generators are built into the scripts `openc3.sh` and `openc3.bat` that are included in the COSMOS [project](https://github.com/OpenC3/cosmos-project) (more about [projects](architecture#projects)).

If you followed the [Installation Guide](installation.md) you should already be inside a cloned [cosmos-project](https://github.com/OpenC3/cosmos-project) which is in your PATH (necessary for openc3.bat / openc3.sh to be resolved). To see all the available code generators type the following:

```bash
% openc3.sh cli generate
Usage: cli generate GENERATOR [ARGS...] [--ruby | --python]
```

## Language Flag Handling

Different generators handle the `--ruby` / `--python` language flag differently:

| Generator | Language flag behavior |
| --- | --- |
| `plugin` | Optional. If `--ruby`/`--python` is supplied (or `OPENC3_LANGUAGE` is set in the environment), a `# LANGUAGE ruby` or `# LANGUAGE python` comment is written to `plugin.txt` so future `target`/`microservice` generators inside this plugin default to that language. |
| `target` | Optional. Language is resolved from: (1) the `--ruby`/`--python` flag, (2) the `OPENC3_LANGUAGE` environment variable, (3) the `# LANGUAGE` comment in `plugin.txt`. If none of these are present, the generator aborts. |
| `microservice` | Same resolution chain as `target`. |
| `widget` | Ignored. Widgets are JavaScript-only — passing a language flag prints a notice and is otherwise ignored. |
| `panel` | Ignored. Panels are JavaScript-only — passing a language flag prints a notice and is otherwise ignored. |
| `tool`, `tool_vue` | Ignored. Tools are JavaScript-only — the flag is accepted but ignored with a notice. |
| `conversion`, `processor`, `limits_response`, `custom_limits`, `command_validator` | Ignored. Language is inherited from the target's `target.txt` (`LANGUAGE` keyword). Passing the flag prints a notice and is otherwise ignored. |

The language flag must appear **after** the NAME positional argument. `cli generate plugin --python` (with no name) is rejected — use `cli generate plugin MyPlugin --python` instead.

:::note[Training Available]
If any of this gets confusing, contact us at [support@openc3.com](mailto:support@openc3.com). We have training classes available!
:::

## Plugin Generator

The plugin generator creates the scaffolding for a new COSMOS Plugin. It requires a plugin name and will create a new directory called `openc3-cosmos-<name>`. The `--ruby` / `--python` flag is optional; when supplied (or when `OPENC3_LANGUAGE` is set), a `# LANGUAGE` comment is added to `plugin.txt` so that subsequent `target` and `microservice` generators inside this plugin default to that language. For example:

```bash
% openc3.sh cli generate plugin
Usage: cli generate plugin <NAME> [--ruby | --python]

% openc3.sh cli generate plugin GSE --python
Plugin openc3-cosmos-gse successfully generated!
```

This creates the following files:

| Name                      | Description                                                                                                                                                                                                                                                                                                                                                                                                                                                                               |
| ------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| .gitignore                | Tells git to ignore any node_modules directory (for tool development)                                                                                                                                                                                                                                                                                                                                                                                                                     |
| justfile                  | [just](https://just.systems) recipes that run through `openc3.sh`: `just build X.X.X` builds the plugin. A Python plugin also gets `lock` and `verify` for [offline installs](../configuration/plugins#offline-installs-with-bundled-wheels), plus `sync`, `test`, `lint`, `format`, `typecheck` and `check`. Run `just` to list them. |
| LICENSE.md                | License for the plugin. COSMOS Plugins should be licensed using the OpenC3 Builder License (OpenC3), MIT or the Apache License.                                                                                                                                                                                                                                                                                                                                                           |
| openc3-cosmos-gse.gemspec | Gemspec file which should be edited to add user specific information like description, authors, emails, homepage, etc. The name of this file is used in compiling the plugin contents into the final corresponding gem file: e.g. openc3-cosmos-gse-1.0.0.gem. COSMOS plugins should always begin with the openc3-cosmos prefix to make them easily identifiable in the Rubygems repository. The file is formatted as documented at: https://guides.rubygems.org/specification-reference/ |
| plugin.txt                | COSMOS specific file for Plugin creation. Learn more [here](../configuration/plugins).                                                                                                                                                                                                                                                                                                                                                                                                    |
| Rakefile                  | Ruby Rakefile configured to support building the plugin by running "openc3.sh cli rake build VERSION=X.X.X" where X.X.X is the plugin version number                                                                                                                                                                                                                                                                                                                                      |
| README.md                 | Markdown file used to document the plugin                                                                                                                                                                                                                                                                                                                                                                                                                                                 |
| pyproject.toml            | Python dependencies (only for Python plugins). Add your plugin's dependencies under `dependencies`, then run `uv lock` and commit the `uv.lock` for reproducible installs. See note below.                                                                                                                                                                                                                                                                                                |
| lib/openc3_cosmos_gse/    | Python package for code shared across the plugin (only for Python plugins). It is named after the plugin, so it does not collide with a same-named module in another plugin's `lib/`.                                                                                                                                                                                                                                                                                                     |
| .github/workflows/        | GitHub Actions workflows: `unit-tests.yml` runs the plugin's tests, `playwright.yml` installs the plugin into COSMOS and checks it, and `release.yml` builds the gem and creates a release.                                                                                                                                                                                                                                                                                               |
| .python-version           | Pins the Python version uv uses while you develop the plugin (only for Python plugins). The generator writes the Python minor version of the COSMOS image, so it only creates this file when it runs inside COSMOS, such as with `openc3.sh cli generate`. After upgrading to a COSMOS release with a newer Python, update it with `uv python pin <version>`.                                                                                                                             |

:::note[Python Dependency Management]
Python plugins declare dependencies in `pyproject.toml`. `requirements.txt` is deprecated: COSMOS still installs it for existing plugins, but new plugins should not use it. See [plugin Python dependencies](../configuration/plugins.md#phase-2-deploy) to convert one. When a plugin is installed, COSMOS creates an isolated UV virtual environment for it, so each plugin's dependencies are fully isolated from other plugins.

If you use `pyproject.toml`, you can include a `uv.lock` file alongside it to enable reproducible installs via `uv sync --frozen`. This ensures the exact same package versions are installed every time.

**Managing dependencies during development:**

```bash
# Generate or regenerate the lockfile after editing pyproject.toml
uv lock

# Upgrade a single package to its latest compatible version
uv lock --upgrade-package urllib3

# Upgrade all packages to their latest compatible versions
uv lock --upgrade
```

Always commit `uv.lock` alongside `pyproject.toml` so that production installs are reproducible.
:::

While this structure is required, it is not very useful by itself. The plugin generator just creates the framework for other generators to use.

## Target Generator

The target generator creates the scaffolding for a new COSMOS Target. It must operate inside an existing COSMOS plugin and requires a target name. The language is resolved from (in order): the `--ruby`/`--python` flag, the `OPENC3_LANGUAGE` environment variable, or the `# LANGUAGE` comment in `plugin.txt` (written automatically by `generate plugin --ruby`/`--python`). If none of those are set, the generator aborts. For example:

```bash
openc3-cosmos-gse % openc3.sh cli generate target
Usage: cli generate target <NAME> [--ruby | --python]

openc3-cosmos-gse % openc3.sh cli generate target GSE --python
Target GSE successfully generated!

# Or, if the plugin was generated with --python (so plugin.txt has '# LANGUAGE python'):
openc3-cosmos-gse % openc3.sh cli generate target GSE
Target GSE successfully generated!
```

This creates the following files and directories:

| Name                                       | Description                                                                                                                                                                                                                                                                                                                                                                                                                    |
| ------------------------------------------ | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| targets/GSE                                | Contains the configuration for the GSE target. The target name is always defined in all caps. This is typically the default name of the target, but well-designed targets will allow themselves to be renamed at installation.                                                                                                                                                                                                 |
| targets/GSE/cmd_tlm                        | Contains the command and telemetry definition files for the GSE target. These files capture the format of the commands that can be sent to the target, and the telemetry packets that are expected to be received by COSMOS from the target. Note that the files in this folder are processed in alphabetical order by default. That can matter if you reference a packet in another file (it must already have been defined). |
| targets/GSE/cmd_tlm/cmd.txt                | Example [command](../configuration/command) configuration. Will need to be edited for the target specific commands.                                                                                                                                                                                                                                                                                                            |
| targets/GSE/cmd_tlm/tlm.txt                | Example [telemetry](../configuration/telemetry) configuration. Will need to be edited for the target specific telemetry.                                                                                                                                                                                                                                                                                                       |
| targets/GSE/lib                            | Contains any custom code required by the target. Good examples of custom code are library files, custom [interface](../configuration/interfaces) classes and [protocols](../configuration/protocols).                                                                                                                                                                                                                          |
| targets/GSE/lib/gse.\[rb/py\]              | Example library file which can be expanded as the target is developed. COSMOS recommends building up library methods to avoid code duplication and ease reuse.                                                                                                                                                                                                                                                                 |
| targets/GSE/procedures                     | This folder contains target specific procedures and helper methods which exercise functionality of the target. These procedures should be kept simple and only use the command and telemetry definitions associated with this target. See the [Scripting Guide](../guides/script-writing#script-organization) for more information.                                                                                            |
| targets/GSE/procedures/procedure.\[rb/py\] | Procedure with an example of sending a command and checking telemetry                                                                                                                                                                                                                                                                                                                                                          |
| targets/GSE/public                         | Put image files here for use in Telemetry Viewer Canvas Image widgets such as [CANVASIMAGE](../configuration/telemetry-screens.md#canvasimage) and [CANVASIMAGEVALUE](../configuration/telemetry-screens.md#canvasimagevalue)                                                                                                                                                                                                  |
| targets/GSE/screens                        | Contains telemetry [screens](../configuration/telemetry-screens.md) for the target                                                                                                                                                                                                                                                                                                                                             |
| targets/GSE/screens/status.txt             | Example [screen](../configuration/telemetry-screens.md) to display telemetry values                                                                                                                                                                                                                                                                                                                                            |
| targets/GSE/target.txt                     | [Target](../configuration/target) configuration such as ignoring command and telemetry items and how to process the cmd/tlm files                                                                                                                                                                                                                                                                                              |

A Python target in a plugin that has no `pyproject.toml` yet, such as a Ruby plugin, also gets the Python files the plugin generator creates: `pyproject.toml`, `lib/<package>/__init__.py`, and `.python-version`. The gemspec is updated to package `pyproject.toml` and `uv.lock`. The generator never creates a `requirements.txt`, which is deprecated. If the plugin already has one, the generator leaves it in place and prints a warning.

It also updates the plugin.txt file to add the new target:

```cosmos
VARIABLE gse_target_name GSE

TARGET GSE <%= gse_target_name %>
INTERFACE <%= gse_target_name %>_INT openc3/interfaces/tcpip_client_interface.py host.docker.internal 8080 8081 10.0 nil BURST
# INTERFACE <%= gse_target_name %>_INT tcpip_client_interface.rb host.docker.internal 8080 8081 10.0 nil BURST
  MAP_TARGET <%= gse_target_name %>
```

## Microservice Generator

The microservice generator creates the scaffolding for a new COSMOS Microservice. It must operate inside an existing COSMOS plugin and requires a target name. The language is resolved using the same chain as the `target` generator: `--ruby`/`--python` flag, `OPENC3_LANGUAGE` env var, or `# LANGUAGE` comment in `plugin.txt`. For example:

```bash
openc3-cosmos-gse % openc3.sh cli generate microservice
Usage: cli generate microservice <NAME> [--ruby | --python]

openc3-cosmos-gse % openc3.sh cli generate microservice background --python
Microservice BACKGROUND successfully generated!
```

This creates the following files and directories:

| Name                                   | Description                                                                                                                                                                                                                                                                                                                                                                    |
| -------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| microservices/BACKGROUND               | Contains the code and any necessary configuration for the BACKGROUND microservice. The name is always defined in all caps. This is typically the default name of the microservice, but well-designed microservices will allow themselves to be renamed at installation.                                                                                                        |
| microservices/BACKGROUND/background.py | Fully functional microservice which will run every minute and log a message. Edit to implement any custom logic that you want to run in the background. Potential uses are safety microservices which can check and autonomously respond to complex events and take action (NOTE: Simple actions might just require a [Limits Response](/docs/configuration/limits-response)). |

It also updates the plugin.txt file to add the new microservice:

```cosmos
MICROSERVICE BACKGROUND background-microservice
  CMD python background.py
```

## Conversion Generator

The conversion generator creates the scaffolding for a new COSMOS [Conversion](/docs/configuration/conversions). It must operate inside an existing COSMOS plugin and requires both a target name and conversion name. The language is inherited from the target's `target.txt` (`LANGUAGE` keyword) — a `--ruby`/`--python` flag here is ignored. For example:

```bash
openc3-cosmos-gse % openc3.sh cli generate conversion
Usage: cli generate conversion <TARGET> <NAME>

openc3-cosmos-gse % openc3.sh cli generate conversion GSE double
Conversion targets/GSE/lib/double_conversion.py successfully generated!
To use the conversion add the following to a telemetry item:
  READ_CONVERSION double_conversion.py
```

For more information about creating custom conversions and how to apply them, see the [Conversion](/docs/configuration/conversions) documentation.

## Processor Generator

The processor generator creates the scaffolding for a new COSMOS [Processor](/docs/configuration/processors). It must operate inside an existing COSMOS plugin and requires both a target name and processor name. The language is inherited from the target's `target.txt` (`LANGUAGE` keyword) — a `--ruby`/`--python` flag here is ignored. For example:

```bash
openc3-cosmos-gse % openc3.sh cli generate processor
Usage: cli generate processor <TARGET> <NAME>

openc3-cosmos-gse % openc3.sh cli generate processor GSE slope
Processor targets/GSE/lib/slope_processor.py successfully generated!
To use the processor add the following to a telemetry packet:
  PROCESSOR SLOPE slope_processor.py <PARAMS...>
```

For more information about creating custom processors and how to apply them, see the [Processor](/docs/configuration/processors) documentation.

## Limits Response Generator

The limits_response generator creates the scaffolding for a new COSMOS [Limits Response](/docs/configuration/limits-response). It must operate inside an existing COSMOS plugin and requires both a target name and limits response name. The language is inherited from the target's `target.txt` (`LANGUAGE` keyword) — a `--ruby`/`--python` flag here is ignored. For example:

```bash
openc3-cosmos-gse % openc3.sh cli generate limits_response
Usage: cli generate limits_response <TARGET> <NAME>

openc3-cosmos-gse % openc3.sh cli generate limits_response GSE safe
Limits response targets/GSE/lib/safe_limits_response.py successfully generated!
To use the limits response add the following to a telemetry item:
  LIMITS_RESPONSE safe_limits_response.py
```

For more information about creating limits responses and how to apply them, see the [Limits Response](/docs/configuration/limits-response) documentation.

## Custom Limits Generator

The custom_limits generator creates the scaffolding for new COSMOS custom limits, which decide the limits state of a telemetry item with Ruby or Python code instead of limits values. It must operate inside an existing COSMOS plugin and requires both a target name and custom limits name. The language is inherited from the target's `target.txt` (`LANGUAGE` keyword) — a `--ruby`/`--python` flag here is ignored. For example:

```bash
openc3-cosmos-gse % openc3.sh cli generate custom_limits
Usage: cli generate custom_limits <TARGET> <NAME>

openc3-cosmos-gse % openc3.sh cli generate custom_limits GSE temp_rise
Custom limits targets/GSE/lib/temp_rise_custom_limits.py successfully generated!
To use the custom limits add the following to a telemetry item:
  LIMITS <LIMITS SET> 1 ENABLED CUSTOM temp_rise_custom_limits.py <PARAMS...>
```

For more information about custom limits and how to apply them, see the [LIMITS](/docs/configuration/telemetry#limits) keyword documentation.

## Command Validator Generator

The command_validator generator creates the scaffolding for a new COSMOS Command Validator. It must operate inside an existing COSMOS plugin and requires both a target name and command validator name. The language is inherited from the target's `target.txt` (`LANGUAGE` keyword) — a `--ruby`/`--python` flag here is ignored. For example:

```bash
openc3-cosmos-gse % openc3.sh cli generate command_validator
Usage: cli generate command_validator <TARGET> <NAME>

openc3-cosmos-gse % openc3.sh cli generate command_validator GSE range
Command validator targets/GSE/lib/range_command_validator.py successfully generated!
To use the command validator add the following to a command:
  VALIDATOR range_command_validator.py
```

For more information about creating command validators and how to apply them, see the [Command Validator](/docs/configuration/command#validator) documentation.

## Widget Generator

The widget generator creates the scaffolding for a new COSMOS Widget for use in [Telemetry Viewer Screens](/docs/configuration/telemetry-screens). For more information see the [Custom Widget](/docs/guides/custom-widgets) guide. It must operate inside an existing COSMOS plugin and requires a widget name. Widgets are JavaScript-only, so a `--ruby`/`--python` flag is not required and will be ignored if supplied. For example:

```bash
openc3-cosmos-gse % openc3.sh cli generate widget
Usage: cli generate widget <SuperdataWidget>

openc3-cosmos-gse % openc3.sh cli generate widget HelloworldWidget
Widget HelloworldWidget successfully generated!
Please be sure HelloworldWidget does not overlap an existing widget: https://docs.openc3.com/docs/configuration/telemetry-screens
```

This creates the following files and directories:

| Name                     | Description                                                                                                                                                |
| ------------------------ | ---------------------------------------------------------------------------------------------------------------------------------------------------------- |
| src/HelloworldWidget.vue | Fully functional widget which displays a simple value. This can be expanded using existing COSMOS Vue.js code to create any data visualization imaginable. |

It also updates the plugin.txt file to add the new widget:

```cosmos
WIDGET Helloworld
```

## Panel Generator

The panel generator creates the scaffolding for a new panel type for Dashboards. For more information see the [Custom Panels](/docs/guides/custom-panels) guide. It must operate inside an existing COSMOS plugin and requires a CapitalCase panel name ending in `Panel`. The panel type is the name without `Panel`, uppercased. Panels are JavaScript-only, so a `--ruby`/`--python` flag is not required and will be ignored if supplied. For example:

```bash
openc3-cosmos-gse % openc3.sh cli generate panel
Usage: cli generate panel NAME
...

openc3-cosmos-gse % openc3.sh cli generate panel BatteryPanel
Panel BatteryPanel successfully generated!
Use it in a dashboard as PANEL BATTERY. Be sure BATTERY does not overlap a built-in panel type: https://docs.openc3.com/docs/guides/custom-panels
```

This creates the following files and directories:

| Name                        | Description                                                                                                                                         |
| --------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------- |
| src/BatteryPanel.js         | The panel type definition: label, icon, size, what the panel dialog edits and the panel's settings. Dashboards calls it with the panel SDK.         |
| src/BatteryPanel.vue        | Fully functional panel which displays one telemetry value with its limits status, using the Composition API and the panel SDK's `useTlmPanel`.      |
| src/panelSdk.js             | Holds the panel SDK for the plugin's panel components. Shared by every panel in the plugin and only created by the first one.                       |
| vite-BatteryPanel.config.js | Builds the panel into tools/panels/BATTERY/BATTERY.js.                                                                                              |
| package.json                | Build script and dependencies. When the plugin already has one, the panel's build is added to its `build` script instead.                           |
| Rakefile                    | Runs the pnpm build before building the gem. Not changed when the plugin already has a package.json.                                                |

It also updates the plugin.txt file to add the new panel:

```cosmos
PANEL BATTERY
```

## Tool Generator

The tool generator creates the scaffolding for a new COSMOS Tool. It must operate inside an existing COSMOS plugin and requires a tool name. Developing a custom tool requires intensive knowledge of a Javascript framework. The generator creates a Vue.js tool, which is the framework all the COSMOS tools are built in and the recommended framework for new tool development. Older Angular, React, and Svelte templates are archived in the [tool_templates](https://github.com/OpenC3/tool_templates) repo but are no longer maintained. For additional help on frontend development, see [Running a Frontend Application](../development/developing#running-a-frontend-application). Tools are JavaScript-only, so a `--ruby`/`--python` flag is not required and will be ignored if supplied.

```bash
openc3-cosmos-gse % openc3.sh cli generate tool
Usage: cli generate tool 'Tool Name'

openc3-cosmos-gse % openc3.sh cli generate tool DataVis
Tool datavis successfully generated!
Please be sure datavis does not conflict with any other tools
```

This creates the following files and directories:

| Name                          | Description                                                                                                                                                                                                             |
| ----------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| src/App.vue                   | Basic Vue template to render the application.                                                                                                                                                                           |
| src/main.js                   | Entry point for the new tool which loads Vue, Vuetify, and other libraries.                                                                                                                                             |
| src/router.js                 | Vue component router.                                                                                                                                                                                                   |
| src/tools/datavis             | Contains all the files necessary to serve a web-based tool named datavis. The name is always defined in all lowercase. Due to technical limitations, the toolname must be unique and cannot be renamed at installation. |
| src/tools/datavis/datavis.vue | Fully functional tool which displays a simple button. This can be expanded using existing COSMOS Vue.js code to create any tool imaginable.                                                                             |
| package.json                  | Build and dependency definition file. Used by pnpm to build the tool.                                                                                                                                                   |
| vue.config.js                 | Vue configuration file used to serve the application in development and build the application.                                                                                                                          |
| \<dotfiles\>                  | Various dotfiles which help configure formatters and tools for Javascript frontend development                                                                                                                          |

It also updates the plugin.txt file to add the new tool. The icon can be changed to any of the material design icons found [here](https://pictogrammers.com/library/mdi/).

```cosmos
TOOL datavis "DataVis"
  INLINE_URL main.js
  ICON mdi-file-cad-box
```
