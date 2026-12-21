---
title: Script Runner
description: Run Python or Ruby scripts to send commands and check telemetry
sidebar_custom_props:
  myEmoji: 🏃‍➡️
---

## Introduction

Script Runner is both an editor of COSMOS scripts as well as executes scripts. Script files are stored within a COSMOS target and Script Runner provides the ability to open, save, download and delete these files. When a suite of scripts is opened, Script Runner provides additional options to run individual scripts, groups of scripts, or entire suites.

![Script Runner](/img/script_runner/script_runner.png)

## Script Runner Menus

### File Menu Items

{/* Image sized to match up with bullets */}

<img
  src={require("@site/static/img/script_runner/file_menu.png").default}
  alt="File Menu"
  style={{ float: "left", "margin-right": 50 + "px", height: 250 + "px" }}
/>

- Clears the editor and filename
- Creates a new test suite in Ruby or Python
- Opens a dialog to select a file to open
- Opens a recently used file
- Saves the currently opened file to disk
- Rename the current file
- Downloads the current file to the browser
- Deletes the current file (Permanently!)
  <br />
  <br />

#### File Open

The File Open Dialog displays a tree view of the installed targets. You can manually open the folders and browse for the file you want. You can also use the search box at the top and start typing part of the filename to filter the results.

![File Open](/img/script_runner/file_open.png)

#### File Save As

When saving a file for the first time, or using File Save As, the File Save As Dialog appears. It works similar to the File Open Dialog displaying the tree view of the installed targets. You must select a folder by clicking the folder name and then filling out the Filename field with a filename before clicking Ok. You will be prompted before over-writing an existing file.

### Edit Menu Items

- Find text in the script
- Find and replace text in the script
- Explains how to set the line delay
- Sets the message buffer size

The Script Messages pane keeps the newest 1,000 lines of output by default. Use Edit > Message Buffer Size to keep from 100 to 50,000 lines. The setting is saved in your browser. Lines older than the buffer drop out of the pane, but a script's full output is always in its message log. Download the log from the Execution Status popup.

When you connect to a script that is already running, Script Runner shows only the script's recent output, not its full history, whatever the buffer size.

### Script Menu Items

{/* Image sized to match up with bullets */}

<img
  src={require("@site/static/img/script_runner/script_menu.png").default}
  alt="Script Menu"
  style={{ float: "left", "margin-right": 50 + "px", height: 330 + "px" }}
/>

- Display started and finished scripts
- Show environment variables
- Show defined metadata
- Show overridden telemetry values
- Perform a syntax check
- Perform a script mnemonic check
- View the instrumented script
- Shows the script call stack
- Display the [debug](script-runner.md#debugging-scripts) prompt
- Disconnect from real interfaces
- Delete all script breakpoints
- View the script [Version History](script-runner.md#version-history-enterprise) (Enterprise)

The Execution Status popup lists the currently running scripts. This allows other users to connect to running scripts and follow along with the currently executing script. It also lists previously executed scripts so you can download the script log.

![Running Scripts](/img/script_runner/running_scripts.png)

## Running Scripts

Running a regular script is simply a matter of opening it and clicking the Start button. By default when you open a script the Filename is updated and the editor loads the script.

![checks.rb](/img/script_runner/checks_rb.png)

Once you click Start the script is spawned in the Server and the Script State becomes Connecting.

![connecting](/img/script_runner/connecting.png)

At that point the currently executing line is marked with green. If an error is encountered the line turns red and and the Pause button changes to Retry to allow the line to be re-tried.

![error](/img/script_runner/script_error.png)

This allows checks that depend on telemetry changing to potentially be retried as telemetry is being updated live in the background. You can also click Go to continue pass the error or Stop to end the script execution.

### Right Click Script

Right clicking a script brings up several options:

![right-click](/img/script_runner/right_click.png)

'Execute selection' causes the selected piece of code to be copied to a fresh Script Runner tab and executed independently of the current script. This is useful to run a selected section of code but be careful of references to other variables that are not selected. COSMOS will not be able to reference undefined variables!

'Run from here' causes everything from the current location of the cursor to be copied to a fresh Script Runner tab and executed independently of the current script. This is useful to avoid executing earlier pieces of code but be careful of references to other variables that are not selected. COSMOS will not be able to reference undefined variables!

'Goto Line' replaces 'Run from here' once a script has started. Execution moves to the line under the cursor without running it, and the script stays paused there. Click Step to run that line or Go to continue from it. The Goto button in the Debug bar does the same thing. While a script is running or waiting on a prompt, the right-click menu is unavailable. Pause the script first.

'Clear all breakpoints' allows you to quickly clear breakpoints set by clicking on the editor line number.

## Script Lifecycle

<span class="badge badge--secondary since-heading">Since 7.3.0</span>

The Script Lifecycle feature tracks scripts through three states: **In Development**, **In Review**, and **Approved**. It is disabled by default and can be enabled in the Admin Console under Settings → Script Lifecycle Settings.

When enabled, a colored chip next to the Script State field shows the current lifecycle state of the open script (blue for In Development, orange for In Review, green for Approved). Clicking the chip, or selecting Script → Script Lifecycle, opens the lifecycle dialog. New scripts always begin **In Development**.

The dialog displays the current state, lets you move the script to another state with an optional comment (up to 1000 characters), and shows the complete audit history of every transition: who made the change, when it happened, the states involved, and the comment. Timestamps are displayed in the time zone configured in the Admin Console Settings.

![script-lifecycle](/img/script_runner/script_lifecycle.png)

### Lifecycle Transitions

| From           | To (and back) | Required Permission |
| -------------- | ------------- | ------------------- |
| In Development | In Review     | script_edit         |
| In Review      | Approved      | script_approver     |
| In Development | Approved      | script_approver     |

Users with the script_edit permission (e.g. Operators) can move scripts between In Development and In Review. Only users with the script_approver permission can approve a script or move an approved script back to In Review or In Development. Role-based restrictions require COSMOS Enterprise. Ensure that a new role that has the `script_approver` permission is created, and assigned to your users of choice.

### Approved Scripts

Once a script is Approved it cannot be modified or deleted. The editor becomes read-only and the Save and Delete menu items are disabled. This is also enforced by the server, so the script cannot be changed through the API. To edit an approved script, a user with the script_approver permission must first move it back to In Review or In Development.

In addition, users with only the runner role (or the script_run permission) can only run Approved scripts. This ensures operators in a production environment only execute scripts that have completed the review process. Users who can edit scripts can run scripts in any lifecycle state.

## Version History (Enterprise)

<span class="badge badge--secondary since-heading">Since 7.3.0</span>

Script Runner keeps a history of every saved version of a script. Each save creates a new version recording who saved it and when. Deleting a script is also recorded, so a deleted script's history is preserved. Temporary (unsaved) scripts are not tracked.

Open a saved script and select Script → Version History to open the full-screen Version History dialog. The menu item is disabled for new, unsaved scripts and while a script is running.

<img
  src={require("@site/static/img/script_runner/version-history-file-menu.png").default}
  alt="Version History Menu"
  style={{ display: "block", margin: "0 auto", height: 400 + "px" }}
/>

The left pane lists versions newest first, so the highest numbered version is the latest. Each entry shows the timestamp and the user who saved it. Scripts installed by a plugin start with an initial version recording the plugin that installed them. Versions created when a plugin upgrade overwrote a modified script show the plugin name and a **Plugin upgrade** chip. Hover over an entry to see its full details.

When the dialog opens, it diffs the latest version against the previous one. If there is only one version, that version is shown instead.

- **Click a version** to view it read-only. Click it again to close the view.
- **Click the diff icon** to compare a version with the version before it. In diff mode, use the **Left** and **Right** dropdowns to compare any two versions side by side.
- **Click Restore** on an older version to make it the current script contents. Restore saves the older contents as a new version, so no history is lost. Restoring requires the script_edit permission. With [Script Lifecycle](#script-lifecycle) enabled, a restore moves the script to In Review, so it must be approved again; restoring an approved script requires the script_approver permission.

The latest version always shows the current editor contents, including unsaved edits. This makes it easy to review your changes against the last saved version before saving.

![version-history](/img/script_runner/version-history.png)

### Storage and Plugins

Version History is stored in a git repository on the server, one per installed plugin, at the location given by the `OPENC3_VERSION_HISTORY_DIR` environment variable. The feature is only available when this variable is set (it is set by default in COSMOS Enterprise). All versions are kept; there is no automatic pruning. History is preserved across plugin upgrades and removed when the plugin is uninstalled.

To move a plugin's history between COSMOS installations, use Export History and Import History from the plugin's menu in the [Admin Console](admin.md) Plugins tab. Importing preserves the current contents of the plugin's scripts as the latest version.

## Script Environment Variables

Environment variables are used for storing information about the runtime environment of a running script. If your script depends on environment variables, you can access the "Script Environment Variables" dialog by clicking on the "(x)" icon next to the "Start" button.

![environment-variables](/img/script_runner/environment_variables.png)

Click the "+" icon to add a new environment variable, and set its name and value in the text fields. These can then be read in your scripts.

Names must contain only letters, digits and underscores, and can't start with a digit. Names that COSMOS configures for the script process are reserved and rejected. These include anything starting with `OPENC3_`, `LD_`, `RUBY`, `GEM_`, `BUNDLE`, `PYTHON`, `AWS_` or `SSL_`, plus `PATH`, `HOME` and the proxy variables (`HTTP_PROXY`, `HTTPS_PROXY`, `ALL_PROXY`, `NO_PROXY`). The one exception is `OPENC3_FULL_BACKTRACE`, which Script Runner sets when you check "Enable Stack Traces". Global environment variables that were saved with a reserved name before this check existed are skipped when scripts start, and a warning is logged.

<Tabs groupId="script-language">
<TabItem value="python" label="Python">

```python
import os
print(os.environ['MYVAR']) # prints "foo"
```

</TabItem>
<TabItem value="ruby" label="Ruby">

```ruby
puts ENV['MYVAR'] # prints "foo"
```

</TabItem>
</Tabs>

## Python Virtual Environments

When plugins are installed with Python dependencies, COSMOS creates an isolated virtual environment (venv) for each plugin using [UV](https://docs.astral.sh/uv/). Scripts automatically run inside their plugin's venv based on the target folder they belong to.

### Automatic Venv Resolution

Scripts saved under a target folder (e.g. `INST2/procedures/my_script.py`) automatically use that target's plugin venv. No manual activation is needed. Every Python script runs with the COSMOS Python, `/openc3/python/.venv/bin/python`. COSMOS puts the plugin venv's `site-packages` at the front of `PYTHONPATH` on the spawned process, so that `import` statements resolve against the plugin's installed packages first. It also points `VIRTUAL_ENV`, `PATH`, and `PYTHONUSERBASE` at the venv.

A saved script whose target's plugin has no venv runs against the system environment. `VIRTUAL_ENV` is the system venv, `PYTHONUSERBASE` is the shared `/gems/python_packages` folder, and `PYTHONPATH` is the value set in the COSMOS image, which lists the system venv and the shared folder.

### Temp Scripts and the Python Venv Selector

Temporary (unsaved) scripts are not associated with any target, so they cannot automatically resolve a plugin venv. By default they run under the system Python environment, which has access to the core `openc3` library but not plugin-specific packages. To run a temp script with a specific plugin's Python dependencies, use the **Python Venv** dropdown in the Script Runner toolbar.

The dropdown appears next to the Start button for a new script or a Python script in the `__TEMP__` folder, and only while the script is not running. It lists `system` plus the plugin venvs in the current scope that installed successfully. Each entry is a venv, not a target, and is named after its venv folder, `<SCOPE>__<plugin name>`. Select the plugin venv whose dependencies you want, and the script runs with that venv's packages.

When you open a saved script, the selection is cleared because the venv is determined from the file path.

For information on managing per-plugin Python packages, see the [Admin Packages documentation](/docs/tools/admin#packages).

## Running Script Suites

If a script is structured as a Suite it automatically causes Script Runner to parse the file to populate the Suite, Group, and Script drop down menus.

![Suite Script](/img/script_runner/script_suite.png)

To generate a new Suite use the File -> New Suite and then choose either Ruby or Python to create a Suite in that language.

### Group

{/* prettier-ignore */}
<div>
The Group class contains the methods used to run the test or operations. Any methods starting with 'script_', 'op_', or 'test_' which are implemented inside a Group class are automatically included as scripts to run. For example, in the above image, you'll notice the 'script_power_on' is in the Script drop down menu. Here's another simple example:
</div>

<Tabs groupId="script-language">
<TabItem value="python" label="Python">

```python
from openc3.script.suite import Suite, Group
class ExampleGroup(Group):
    def setup(self):
        print("setup")
    def script_1(self):
        print("script 1")
    def test_1(self):
        print("test 1")
    def op_1(self):
        print("op 1")
    def teardown(self):
        print("teardown")
```

</TabItem>
<TabItem value="ruby" label="Ruby">

```ruby
require 'openc3/script/suite.rb'
class ExampleGroup < OpenC3::Group
  def setup
    puts "setup"
  end
  def script_1
    puts "script 1"
  end
  def test_1
    puts "test 1"
  end
  def op_1
    puts "op 1"
  end
  def teardown
    puts "teardown"
  end
end
```

</TabItem>
</Tabs>

The setup and teardown methods are special methods which enable the Setup and Teardown buttons next to the Group drop down menu. Clicking these buttons runs the associated method.

### Suite

Groups are added to Suites by creating a class inheriting from Suite and then calling the add_group method. For example:

<Tabs groupId="script-language">
<TabItem value="python" label="Python">

```python
from openc3.script.suite import Suite, Group
class MySuite(Suite):
    def __init__(self):
        self.add_group(ExampleGroup)
    def setup(self):
        print("Suite setup")
    def teardown(self):
        print("Suite teardown")
```

</TabItem>
<TabItem value="ruby" label="Ruby">

```ruby
class MySuite < OpenC3::Suite
  def initialize
    add_group('ExampleGroup')
  end
  def setup
    puts "Suite setup"
  end
  def teardown
    puts "Suite teardown"
  end
end
```

</TabItem>
</Tabs>

Again there are setup and teardown methods which enable the Setup and Teardown buttons next to the Suite drop down menu.

Multiple Suites and Groups can be created in the same file and will be parsed and added to the drop down menus. Clicking Start at the Suite level will run ALL Groups and ALL Scripts within each Group. Similarly, clicking Start at the Group level will run all Scripts in the Group. Clicking Start next to the Script will run just the single Script.

### Script Suite Options

Opening a Script Suite creates six checkboxes which provide options to the running script.

![Suite Checkboxes](/img/script_runner/suite_checkboxes.png)

#### Pause on Error

Pauses the script if an error is encountered. This is the default and identical to how normal scripts are executed. Unchecking this box allows the script to continue past errors without user intervention. Similar to the User clicking Go upon encountering an error.

:::info[This depends on script instrumentation.]
Please refer to [COSMOS Scripting Instrumentation Pitfalls](/docs/guides/script-writing#cosmos-scripting-insrumentation-pitfalls-and-differences-from-regular-ruby-scripting).
:::

#### Continue after Error

Continue the script if an error is encountered. This is the default and identical to how normal scripts are executed. Unchecking this box means that the script will end after the first encountered error and execution will continue with any other scripts in the Suite/Group.

#### Abort after Error

Abort the entire execution upon encountering an error. If the first Script in a Suite's Group encounters an error the entire Suite will stop execution. Note, if Continue after Error is set, the current script is allowed to continue and complete.

#### Manual

In Ruby, sets the global variable called `$manual` to true. In Python, sets `RunningScript.manual` to True. Setting this box only allows the script author to determine if the operator wants to execute manual steps or not. It is up the script author to use the variable in their scripts.

#### Loop

Loop whatever the user started continuously. If the user clicks Start next to the Group then the entire Group will be looped. This is useful to catch and debug those tricky timing errors that only sometimes happen.

#### Break Loop on Error

Break the loop if an Error occurs. Only available if the Loop option is set.

## Debugging Scripts

Click the bug icon in the toolbar to show the Debug bar between the script and the Log Messages. The Debug bar also opens automatically when you click Step.

![Debug](/img/script_runner/debug.png)

The Step button allows you to step line by line through the script. Clicking Go continues regular execution.

The Goto button moves execution to the line number next to it without running that line. Click a line in the editor to fill in its number, or type one. Goto is available while the script is paused, stopped at a breakpoint, or in error. The script stays paused on the new line so you can inspect it before clicking Step or Go. You can also right-click a line and choose Goto Line. A Goto to a line inside a method or block (def, if, while...) that starts above it is rejected when the rest of the script can't run on its own, for example when it would leave a `return` or `end` without its method. Script Runner prints an error and the script stays where it was.

Before a script starts, Goto marks the line with a dashed outline and moves the cursor there. Clicking Start then runs the script from that line instead of the top. Typing `GOTO 12` in the debug prompt does the same thing. Editing the script clears the mark so Start never runs from a line that has moved. If the rest of the script can't run on its own from that line, Start reports the same error instead of running.

In the debug prompt you can type local variables to cause them to be output in the Log Messages. You can also set local variables by typing `var = 10`. Type `GOTO 32` (parentheses and capitalization are optional) to move execution to line 32, or `GOTO "INST/procedures/other.rb", 12` to move to a line in another file. If the script is paused, it stays paused on the new line. If the script is running, it jumps to the new line and keeps running. A goto is rejected while Execute Selection is running, and a goto still waiting when the script stops on a prompt is canceled. Before Start, `GOTO` only takes a line number in the current file.

On a running script, only the user who started it can use the debug prompt and Execute Selection, and they need permission to edit scripts. Other users can still pause, step, go, retry, stop, and answer prompts.
