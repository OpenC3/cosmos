---
title: Scripting API Guide
description: Scripting API methods, deprecations and migrations
sidebar_custom_props:
  myEmoji: 📝
---

This document provides the information necessary to write test procedures using the COSMOS scripting API. Scripting in COSMOS is designed to be simple and intuitive. The code completion ability for command and telemetry mnemonics makes Script Runner the ideal place to write your procedures, however any text editor will do. If there is functionality that you don't see here or perhaps an easier syntax for doing something, please submit a ticket.

## Concepts

### Programming Languages

COSMOS scripting is implemented using either Ruby or Python. Ruby and Python are very similar scripting languages and in many cases the COSMOS APIs are identical between the two. This guide is written to support both with additional language specific information found in the [Script Writing Guide](../guides/script-writing.md).

### Using Script Runner

Script Runner is a graphical application that provides the ideal environment for running and implementing your test procedures. The Script Runner tool is broken into 4 main sections. At the top of the tool is a menu bar that allows you to do such things as open and save files, perform a syntax check, and execute your script.

Next is a tool bar that displays the currently executing script and three buttons, "Start/Go", "Pause/Retry", and "Stop". The Start/Go button is used to start the script and continue past errors or waits. The Pause/Retry button will pause the executing script. If an error is encountered the Pause button changes to Retry to re-execute the errored line. Finally, the Stop button will stop the executing script at any time.

Third is the display of the actual script. While the script is not running, you may edit and compose scripts in this area. A handy code completion feature is provided that will list out the available commands or telemetry points as you are writing your script. Simply begin writing a cmd( or tlm( line to bring up code completion. This feature greatly reduces typos in command and telemetry mnemonics.

Finally, the bottom of the display is the log messages. All commands that are sent, errors that occur, and user print statements appear in this area.

### Telemetry Types

There are four different ways that telemetry values can be retrieved in COSMOS. The following chart explains their differences.

| Telemetry Type | Description                                                                                                                                                                                                                                                                                                                                                |
| -------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Raw            | Raw telemetry is exactly as it is in the telemetry packet before any conversions. All telemetry items will have a raw value except for Derived telemetry points which have no real location in a packet. Requesting raw telemetry on a derived item will return nil.                                                                                       |
| Converted      | Converted telemetry is raw telemetry that has gone through a conversion factor such as a state conversion or a polynomial conversion. If a telemetry item does not have a conversion defined, then converted telemetry will be the same as raw telemetry. This is the most common type of telemety used in scripts.                                        |
| Formatted      | Formatted telemetry is converted telemetry that has gone through a printf style conversion into a string with units appended. Formatted telemetry will always have a string representation. If no format string or units are defined for a telemetry point, then formatted telemetry will be the same as converted telemetry except represented as string. |

## Script Runner API

The following methods are designed to be used in Script Runner procedures. Many can also be used in custom built COSMOS tools. Please see the COSMOS Tool API section for methods that are more efficient to use in custom tools.

:::note[Including APIs]
When writing a script for a microservice, interface, or something run within COSMOS you should include the openc3/api library.
When writing a script that connects to COSMOS from outside of the COSMOS cluster you should include the openc3/script library.
For more information see [API vs Script](./script-writing.md#api-vs-script)
:::

Each method below is tagged with where it is available: **openc3.api** (blue; `from openc3.api import *` / `require 'openc3/api/api'`) and **openc3.script** (green; `from openc3.script import *` / `require 'openc3/script'`). A method is only tagged where it is available. A tag followed by (Ruby only) or (Python only) means only that language provides it. Methods tagged Script Runner only (yellow) exist only inside Script Runner scripts.

### Migration from COSMOS v6 to v7

See the [Migrating From COSMOS 6 to COSMOS 7](../getting-started/upgrading#migrating-from-cosmos-6-to-cosmos-7) guide for other changes including password hashing, JSON API session tokens, and configuration changes.

The following API methods changed in COSMOS v7. The WITH_UNITS APIs are deprecated and still return the formatted result; the remaining APIs were removed.

| Method                   | API        | Status                                                                   |
| ------------------------ | ---------- | ------------------------------------------------------------------------ |
| tlm_with_units           | tlm_api    | Deprecated, use [tlm_formatted](#tlm-tlm_raw-tlm_formatted)              |
| check_with_units         | api_shared | Deprecated, use [check_formatted](#check-check_raw-check_formatted)      |
| tlm_variable             | tlm_api    | Removed, use [tlm](#tlm-tlm_raw-tlm_formatted) and pass type             |
| check_tolerance_raw      | api_shared | Removed, use [check_tolerance](#check_tolerance) and pass type           |
| wait_raw                 | api_shared | Removed, use [wait](#wait) and pass type                                 |
| wait_check_raw           | api_shared | Removed, use [wait_check](#wait_check) and pass type                     |
| wait_tolerance_raw       | api_shared | Removed, use [wait_tolerance](#wait_tolerance) and pass type             |
| wait_check_tolerance_raw | api_shared | Removed, use [wait_check_tolerance](#wait_check_tolerance) and pass type |
| metadata_all             | metadata   | Deprecated, see the [Metadata Guide](metadata.md)                        |
| metadata_get             | metadata   | Deprecated, see the [Metadata Guide](metadata.md)                        |
| metadata_set             | metadata   | Deprecated, see the [Metadata Guide](metadata.md)                        |
| metadata_update          | metadata   | Deprecated, see the [Metadata Guide](metadata.md)                        |
| metadata_input           | metadata   | Deprecated, see the [Metadata Guide](metadata.md)                        |

The following API methods now use `COSMOS__CANCEL` instead of `Cancel` as the answer recorded when the Cancel button is pushed in Script Runner: `ask`, `ask_string`, `message_box`, `vertical_message_box`, `combo_box`, `check_box`, `prompt`, `prompt_for_hazardous`, `prompt_for_critical_cmd`, `metadata_input`, `open_file_dialog`, `open_files_dialog`, `open_bucket_dialog`. The script is paused at the prompt line and nothing is returned to it, so no changes are required. `COSMOS__CANCEL` only appears in the script output and the Script Runner internals.

### Migration from COSMOS v5 to v6

See the [Migrating From COSMOS 5 to COSMOS 6](../getting-started/upgrading#migrating-from-cosmos-5-to-cosmos-6) guide for other changes including migrating to Vue 3 and Vuetify 3.

The following API methods have been removed from COSMOS v6. Most of the deprecated API methods still remain for backwards compatibility.

| Method              | API        | Status                                                       |
| ------------------- | ---------- | ------------------------------------------------------------ |
| get_all_target_info | target_api | Removed, use [get_target_interfaces](#get_target_interfaces) |
| play_wav_file       | api_shared | Removed                                                      |
| status_bar          | api_shared | Removed                                                      |

### Migration from COSMOS v4 to v5

The following API methods are removed (will not be ported to COSMOS 5):

| Method                                | Tool                         | Status                                                                      |
| ------------------------------------- | ---------------------------- | --------------------------------------------------------------------------- |
| clear                                 | Telemetry Viewer             | Removed, use [clear_screen](#clear_screen)                                  |
| clear_all                             | Telemetry Viewer             | Removed, use [clear_all_screens](#clear_all_screens)                        |
| close_local_screens                   | Telemetry Viewer             | Removed, use [clear_screen](#clear_screen)                                  |
| clear_disconnected_targets            | Script Runner                | Removed                                                                     |
| cmd_tlm_clear_counters                | Command and Telemetry Server | Removed                                                                     |
| cmd_tlm_reload                        | Command and Telemetry Server | Removed                                                                     |
| display                               | Telemetry Viewer             | Removed, use [display_screen](#display_screen)                              |
| get_all_packet_logger_info            | Command and Telemetry Server | Removed                                                                     |
| get_all_target_info                   | Command and Telemetry Server | Removed, use [get_target_interfaces](#get_target_interfaces)                |
| get_background_tasks                  | Command and Telemetry Server | Removed                                                                     |
| get_all_cmd_info                      | Command and Telemetry Server | Removed, use [get_all_cmds](#get_all_cmds)                                  |
| get_all_tlm_info                      | Command and Telemetry Server | Removed, use [get_all_tlm](#get_all_tlm)                                    |
| get_cmd_list                          | Command and Telemetry Server | Removed, use [get_all_cmds](#get_all_cmds)                                  |
| get_cmd_log_filename                  | Command and Telemetry Server | Removed                                                                     |
| get_cmd_param_list                    | Command and Telemetry Server | Removed, use [get_cmd](#get_cmd)                                            |
| get_cmd_tlm_disconnect                | Script Runner                | Removed                                                                     |
| get_disconnected_targets              | Script Runner                | Removed                                                                     |
| get_interface_info                    | Command and Telemetry Server | Removed, use [get_interface](#get_interface)                                |
| get_interface_targets                 | Command and Telemetry Server | Removed                                                                     |
| get_output_logs_filenames             | Command and Telemetry Server | Removed                                                                     |
| get_packet                            | Command and Telemetry Server | Removed, use [get_packets](#get_packets)                                    |
| get_packet_data                       | Command and Telemetry Server | Removed, use [get_packets](#get_packets)                                    |
| get_packet_logger_info                | Command and Telemetry Server | Removed                                                                     |
| get_packet_loggers                    | Command and Telemetry Server | Removed                                                                     |
| get_replay_mode                       | Replay                       | Removed                                                                     |
| get_router_info                       | Command and Telemetry Server | Removed, use [get_router](#get_router)                                      |
| get_scriptrunner_message_log_filename | Command and Telemetry Server | Removed                                                                     |
| get_server_message                    | Command and Telemetry Server | Removed                                                                     |
| get_server_message_log_filename       | Command and Telemetry Server | Removed                                                                     |
| get_server_status                     | Command and Telemetry Server | Removed                                                                     |
| get_stale                             | Command and Telemetry Server | Removed                                                                     |
| get_target_ignored_items              | Command and Telemetry Server | Removed, use [get_target](#get_target)                                      |
| get_target_ignored_parameters         | Command and Telemetry Server | Removed, use [get_target](#get_target)                                      |
| get_target_info                       | Command and Telemetry Server | Removed, use [get_target](#get_target)                                      |
| get_target_list                       | Command and Telemetry Server | Removed, use [get_target_names](#get_target_names)                          |
| get_tlm_details                       | Command and Telemetry Server | Removed                                                                     |
| get_tlm_item_list                     | Command and Telemetry Server | Removed                                                                     |
| get_tlm_list                          | Command and Telemetry Server | Removed                                                                     |
| get_tlm_log_filename                  | Command and Telemetry Server | Removed                                                                     |
| interface_state                       | Command and Telemetry Server | Removed, use [get_interface](#get_interface)                                |
| override_tlm_raw                      | Command and Telemetry Server | Removed, use [override_tlm](#override_tlm)                                  |
| open_directory_dialog                 | Script Runner                | Removed                                                                     |
| play_wav_file                         | Script Runner                | Removed                                                                     |
| replay_move_end                       | Replay                       | Removed                                                                     |
| replay_move_index                     | Replay                       | Removed                                                                     |
| replay_move_start                     | Replay                       | Removed                                                                     |
| replay_play                           | Replay                       | Removed                                                                     |
| replay_reverse_play                   | Replay                       | Removed                                                                     |
| replay_select_file                    | Replay                       | Removed                                                                     |
| replay_set_playback_delay             | Replay                       | Removed                                                                     |
| replay_status                         | Replay                       | Removed                                                                     |
| replay_step_back                      | Replay                       | Removed                                                                     |
| replay_step_forward                   | Replay                       | Removed                                                                     |
| replay_stop                           | Replay                       | Removed                                                                     |
| require_utility                       | Script Runner                | Deprecated, use [load_utility](#load_utility)                               |
| router_state                          | Command and Telemetry Server | Removed, use [get_router](#get_router)                                      |
| save_file_dialog                      | Script Runner                | Removed, use [put_target_file](#put_target_file)                            |
| save_setting                          | Command and Telemetry Server | Deprecated, use [set_setting](#set_setting)                                 |
| set_cmd_tlm_disconnect                | Script Runner                | Removed, use [disconnect_script](#disconnect_script)                        |
| set_disconnected_targets              | Script Runner                | Removed                                                                     |
| set_replay_mode                       | Replay                       | Removed                                                                     |
| set_stdout_max_lines                  | Script Runner                | Removed                                                                     |
| set_tlm_raw                           | Script Runner                | Removed, use [set_tlm](#set_tlm)                                            |
| show_backtrace                        | Script Runner                | Removed, backtrace always shown                                             |
| status_bar                            | Script Runner                | Removed                                                                     |
| shutdown_cmd_tlm                      | Command and Telemetry Server | Removed                                                                     |
| start_cmd_log                         | Command and Telemetry Server | Removed                                                                     |
| start_logging                         | Command and Telemetry Server | Removed                                                                     |
| start_new_scriptrunner_message_log    | Command and Telemetry Server | Removed                                                                     |
| start_new_server_message_log          | Command and Telemetry Server | Removed                                                                     |
| start_tlm_log                         | Command and Telemetry Server | Removed                                                                     |
| stop_background_task                  | Command and Telemetry Server | Removed                                                                     |
| stop_cmd_log                          | Command and Telemetry Server | Removed                                                                     |
| stop_logging                          | Command and Telemetry Server | Removed                                                                     |
| stop_tlm_log                          | Command and Telemetry Server | Removed                                                                     |
| subscribe_limits_events               | Command and Telemetry Server | Removed                                                                     |
| subscribe_packet_data                 | Command and Telemetry Server | Removed, use [subscribe_packets](#subscribe_packets)                        |
| subscribe_server_messages             | Command and Telemetry Server | Removed                                                                     |
| tlm_variable                          | Script Runner                | Deprecated, use [tlm](#tlm-tlm_raw-tlm_formatted) and pass type             |
| unsubscribe_limits_events             | Command and Telemetry Server | Removed                                                                     |
| unsubscribe_packet_data               | Command and Telemetry Server | Removed                                                                     |
| unsubscribe_server_messages           | Command and Telemetry Server | Removed                                                                     |
| wait_raw                              | Script Runner                | Deprecated, use [wait](#wait) and pass type                                 |
| wait_check_raw                        | Script Runner                | Deprecated, use [wait_check](#wait_check) and pass type                     |
| wait_tolerance_raw                    | Script Runner                | Deprecated, use [wait_tolerance](#wait_tolerance) and pass type             |
| wait_check_tolerance_raw              | Script Runner                | Deprecated, use [wait_check_tolerance](#wait_check_tolerance) and pass type |

## Retrieving User Input

These methods allow the user to enter values that are needed by the script.

### ask

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Prompts the user for input with a question. User input is automatically converted from a string to the appropriate data type. For example if the user enters "1", the number 1 as an integer will be returned. If the user clicks Cancel, the script is paused but remains at the prompt line. Pressing Go re-displays the prompt.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
ask("<question>", <Blank or Default>, <Password>)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
ask("<question>", <Blank or Default>, <Password>)
```

</TabItem>
</Tabs>

| Parameter        | Description                                                                                                                             |
| ---------------- | --------------------------------------------------------------------------------------------------------------------------------------- |
| question         | Question to prompt the user with.                                                                                                       |
| Blank or Default | Whether or not to allow empty responses (optional - defaults to false). If a non-boolean value is passed it is used as a default value. |
| Password         | Whether to treat the entry as a password which is displayed with dots and not logged. Default is false.                                 |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
value = ask("Enter an integer")
value = ask("Enter a value or nothing", True)
value = ask("Enter a value", 10)
password = ask("Enter your password", False, True)
```

</TabItem>
<TabItem value="ruby" label="Ruby Example">

```ruby
value = ask("Enter an integer")
value = ask("Enter a value or nothing", true)
value = ask("Enter a value", 10)
password = ask("Enter your password", false, true)
```

</TabItem>
</Tabs>

### ask_string

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Prompts the user for input with a question. User input is always returned as a string. For example if the user enters "1", the string "1" will be returned. If the user clicks Cancel, the script is paused but remains at the prompt line. Pressing Go re-displays the prompt.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
ask_string("<question>", <Blank or Default>, <Password>)
```

</TabItem>
<TabItem value="ruby" label="Ruby Syntax">

```ruby
ask_string("<question>", <Blank or Default>, <Password>)
```

</TabItem>
</Tabs>

| Parameter        | Description                                                                                                                             |
| ---------------- | --------------------------------------------------------------------------------------------------------------------------------------- |
| question         | Question to prompt the user with.                                                                                                       |
| Blank or Default | Whether or not to allow empty responses (optional - defaults to false). If a non-boolean value is passed it is used as a default value. |
| Password         | Whether to treat the entry as a password which is displayed with dots and not logged. Default is false.                                 |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
string = ask_string("Enter a String")
string = ask_string("Enter a value or nothing", True)
string = ask_string("Enter a value", "test")
password = ask_string("Enter your password", False, True)
```

</TabItem>
<TabItem value="ruby" label="Ruby Example">

```ruby
string = ask_string("Enter a String")
string = ask_string("Enter a value or nothing", true)
string = ask_string("Enter a value", "test")
password = ask_string("Enter your password", false, true)
```

</TabItem>
</Tabs>

### message_box

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

### vertical_message_box

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

### combo_box

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

### check_box

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 7.0.0</span></span>

The message_box, vertical_message_box, combo_box and check_box methods create a message box with buttons / selections / checkboxes that the user can click. The text of the button / selection / checkbox is returned. If the user clicks Cancel, the script is paused but remains at the prompt line. Pressing Go re-displays the prompt.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
message_box("<Message>", "<button text 1>", ...)
vertical_message_box("<Message>", "<button text 1>", ...)
combo_box("<Message>", "<selection text 1>", ...)
check_box("<Message>", "<checkbox text 1>", ...)
```

</TabItem>
<TabItem value="ruby" label="Ruby Syntax">

```ruby
message_box("<Message>", "<button text 1>", ...)
vertical_message_box("<Message>", "<button text 1>", ...)
combo_box("<Message>", "<selection text 1>", ...)
check_box("<Message>", "<checkbox text 1>", ...)
```

</TabItem>
</Tabs>

| Parameter                      | Description                                             |
| ------------------------------ | ------------------------------------------------------- |
| Message                        | Message to prompt the user with.                        |
| Button/Selection/Checkbox Text | Text for a button or selection                          |
| informative                    | Named parameter to add additional info to the dialog    |
| details                        | Named parameter to add additional details to the dialog |
| multiple                       | Named parameter to make the combo_box multi-select      |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
value = message_box("Select the sensor number", 'One', 'Two', informative="Smaller informative font")
value = vertical_message_box("Select the sensor number", 'One', 'Two', details="Regular details")
value = combo_box("Select the sensor number", 'One', 'Two')
match value:
    case 'One':
        print('Sensor One')
    case 'Two':
        print('Sensor Two')
values = combo_box("Select sensors to enable", 'One', 'Two', 'Three', multiple=True)
for value in values:
    print(f"Enabling {value}")
values = check_box("Select sensors to enable", 'One', 'Two', 'Three')
for value in values:
    print(f"Enabling {value}")
```

</TabItem>
<TabItem value="ruby" label="Ruby Example">

```ruby
value = message_box("Select the sensor number", 'One', 'Two', informative: "Smaller informative font")
value = vertical_message_box("Select the sensor number", 'One', 'Two', details: "Regular details")
value = combo_box("Select the sensor number", 'One', 'Two')
case value
when 'One'
  puts 'Sensor One'
when 'Two'
  puts 'Sensor Two'
end
values = combo_box("Select sensors to enable", 'One', 'Two', 'Three', multiple: true)
values.each do |value|
  puts "Enabling #{value}"
end
values = check_box("Select sensors to enable", 'One', 'Two', 'Three')
values.each do |value|
  puts "Enabling #{value}"
end
```

</TabItem>
</Tabs>

### open_file_dialog

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

### open_files_dialog

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

The open_file_dialog and open_files_dialog methods create a file dialog box so the user can select a single or multiple files. The selected file(s) is returned. If the user clicks Cancel, the script is paused but remains at the prompt line. Pressing Go re-displays the prompt.

Note: COSMOS 5 has deprecated the save_file_dialog and open_directory_dialog methods. save_file_dialog can be replaced by put_target_file if you want to write a file back to the target. open_directory_dialog doesn't make sense in new architecture so you must request individual files.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
open_file_dialog("<Title>", "<Message>", filter="<filter>")
open_files_dialog("<Title>", "<Message>", filter="<filter>")
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
open_file_dialog("<Title>", "<Message>", filter: "<filter>")
open_files_dialog("<Title>", "<Message>", filter: "<filter>")
```

</TabItem>
</Tabs>

| Parameter | Description                                                                                                                                                                                                                        |
| --------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Title     | The title to put on the dialog. Required.                                                                                                                                                                                          |
| Message   | The message to display in the dialog box. Optional parameter.                                                                                                                                                                      |
| filter    | Named parameter to filter allowed file types. Optional parameter, specified as comma delimited file types, e.g. ".txt,.doc". See https://developer.mozilla.org/en-US/docs/Web/HTML/Element/input/file#accept for more information. |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
file = open_file_dialog("Open a single file", "Choose something interesting", filter=".txt")
print(file)
print(file.read())
file.close()

files = open_files_dialog("Open multiple files") # message is optional
print(files) # Array of File objects (even if you select only one)
for file in files:
    print(file)
    print(file.read())
    file.close()
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
file = open_file_dialog("Open a single file", "Choose something interesting", filter: ".txt")
puts file # Ruby File object
puts file.read
file.delete

files = open_files_dialog("Open multiple files") # message is optional
puts files # Array of File objects (even if you select only one)
files.each do |file|
  puts file
  puts file.read
  file.delete
end
```

</TabItem>
</Tabs>

### open_bucket_dialog

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 7.0.0</span></span>

The open_bucket_dialog method creates a dialog box that allows the user to browse S3 bucket files and select one. It presents the available buckets (similar to Bucket Explorer) and allows navigating directories within the selected bucket. The selected file is downloaded and returned as a file object, similar to open_file_dialog. If the user clicks Cancel, the script is paused but remains at the prompt line. Pressing Go re-displays the prompt.

The returned file object also provides `filename`, `bucket`, and `bucket_path` (methods in Python) for the selected file's name, the bucket it came from (e.g. `OPENC3_CONFIG_BUCKET`), and its full path within that bucket (e.g. `DEFAULT/targets/INST/procedures/test.rb`). These are only available when running in Script Runner.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
open_bucket_dialog("<Title>", "<Message>", default_path=<default_path>, filter=<filter>)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
open_bucket_dialog("<Title>", "<Message>", default_path: <default_path>, filter: <filter>)
```

</TabItem>
</Tabs>

| Parameter                                                            | Description                                                                                                                                                                                                                                                                                                                           |
| -------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Title                                                                | The title to put on the dialog. Required.                                                                                                                                                                                                                                                                                             |
| Message                                                              | The message to display in the dialog box. Optional parameter.                                                                                                                                                                                                                                                                         |
| default_path <span class="badge badge--secondary">Since 7.1.1</span> | Path to preselect inside the dialog in the form `bucket/path/to/file.ext` (or `bucket/path/to/folder/` for a folder with a trailing slash `/`). The user can still navigate elsewhere. Path traversal segments (`..`) are rejected. Per-scope bucket permissions are still enforced server-side. Optional parameter, defaults to nil. |
| filter <span class="badge badge--secondary">Since 7.1.1</span>       | Comma-separated list of file suffixes used to restrict the listing (e.g. `".txt"` or `".txt,.json"`). Folders are always shown so the user can navigate. Optional parameter, defaults to nil.                                                                                                                                         |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
file = open_bucket_dialog("Select a File", "Choose a file from a bucket")
print(file.filename()) # The name of the selected file, note filename is a method
print(file.bucket()) # The bucket the file came from, e.g. OPENC3_CONFIG_BUCKET
print(file.bucket_path()) # The full path within the bucket
print(file.read())
file.close()

# Preselect the procedures folder and restrict to Python files
file = open_bucket_dialog(
    "Select a Procedure",
    "Choose a procedure",
    # trailing slash indicates folder, otherwise assumes a file
    default_path="config/DEFAULT/targets/INST2/procedures/",
    filter=".py",
)
print(file.filename())
file.close()
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
file = open_bucket_dialog("Select a File", "Choose a file from a bucket")
puts file.filename # The name of the selected file
puts file.bucket # The bucket the file came from, e.g. OPENC3_CONFIG_BUCKET
puts file.bucket_path # The full path within the bucket
puts file.read
file.delete

# Preselect the procedures folder and restrict to Ruby files
file = open_bucket_dialog(
  "Select a Procedure",
  "Choose a procedure",
  # trailing slash indicates folder, otherwise assumes a file
  default_path: "config/DEFAULT/targets/INST/procedures/",
  filter: ".rb"
)
puts file.filename
file.delete
```

</TabItem>
</Tabs>

## File Manipulation

These methods provide capability to interact with files in the target directory.

### get_target_file

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Return a file handle to a file in the target directory. Returns `None` (Python) or `nil` (Ruby) if the file is not found.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
get_target_file("<File Path>", original=False)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
get_target_file("<File Path>", original: false)
```

</TabItem>
</Tabs>

| Parameter | Description                                                                                                                                                                                                                           |
| --------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| File Path | The path to the file in the target directory. Should assume to start with a TARGET name, e.g. INST/procedures/proc.rb                                                                                                                 |
| original  | Whether to get the original file from the plug-in, or any modifications to the file. Default is false which means to grab the modified file. If the modified file does not exist the API will automatically try to pull the original. |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
from openc3.utilities.string import formatted

file = get_target_file("INST/data/attitude.bin")
print(formatted(file.read())) # format a binary file
file.close() # delete file
file = get_target_file("INST/procedures/checks.rb", original=True)
print(file.read())
file.close() # delete file
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
file = get_target_file("INST/data/attitude.bin")
puts file.read().formatted # format a binary file
file.unlink # delete file
file = get_target_file("INST/procedures/checks.rb", original: true)
puts file.read()
file.unlink # delete file
```

</TabItem>
</Tabs>

### put_target_file

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Writes a file to the target directory

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
put_target_file("<File Path>", "IO or String")
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
put_target_file("<File Path>", "IO or String")
```

</TabItem>
</Tabs>

| Parameter    | Description                                                                                                                                                                                                                                                                      |
| ------------ | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| File Path    | The path to the file in the target directory. Should assume to start with a TARGET name, e.g. INST/procedures/proc.rb. The file can previously exist or not. Note: The original file from the plug-in will not be modified, however existing modified files will be overwritten. |
| IO or String | The data can be an IO object or String                                                                                                                                                                                                                                           |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
from io import BytesIO

put_target_file("INST/test1.txt", "this is a string test")
file = tempfile.NamedTemporaryFile(mode="w+t")
file.write("this is a Io test")
file.seek(0)
put_target_file("INST/test2.txt", file)
put_target_file("INST/test3.bin", b"\x00\x01\x02\x03\xFF\xEE\xDD\xCC") # binary

buf = BytesIO()
buf.write(b'\xDE\xAD\xBE\xEF')
buf.seek(0)
put_target_file("INST/test4.bin", buf)
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
put_target_file("INST/test1.txt", "this is a string test")
file = Tempfile.new('test')
file.write("this is a Io test")
file.rewind
put_target_file("INST/test2.txt", file)
put_target_file("INST/test3.bin", "\x00\x01\x02\x03\xFF\xEE\xDD\xCC") # binary

buf = StringIO.new
buf.write([0xDEADBEEF].pack('N'))
buf.seek(0)
put_target_file("INST/test4.bin", buf)
```

</TabItem>
</Tabs>

### delete_target_file

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Delete a file in the target directory

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
delete_target_file("<File Path>")
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
delete_target_file("<File Path>")
```

</TabItem>
</Tabs>

| Parameter | Description                                                                                                                                                                                                                                   |
| --------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| File Path | The path to the file in the target directory. Should assume to start with a TARGET name, e.g. INST/procedures/proc.rb. Note: Only files created with put_target_file can be deleted. Original files from the plugin installation will remain. |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
put_target_file("INST/delete_me.txt", "to be deleted")
delete_target_file("INST/delete_me.txt")
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
put_target_file("INST/delete_me.txt", "to be deleted")
delete_target_file("INST/delete_me.txt")
```

</TabItem>
</Tabs>

### download_file

<span class="since-heading"><span class="badge badge--warning">Script Runner only</span> <span class="badge badge--secondary">Since 5.8.0</span></span>

Prompts the user to download a file from the OpenC3 system to their local machine.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
download_file("<File Path>")
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
download_file("<File Path>")
```

</TabItem>
</Tabs>

| Parameter | Description                                                 |
| --------- | ----------------------------------------------------------- |
| File Path | File Path to the file to download within the OpenC3 system. |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
download_file("targets/INST/procedures/my_data.csv")
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
download_file("targets/INST/procedures/my_data.csv")
```

</TabItem>
</Tabs>

## Providing information to the user

These methods notify the user that something has occurred.

### prompt

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Displays a message to the user and waits for them to press an ok button. If the user clicks Cancel instead, the script is paused but remains at the prompt line. Pressing Go re-displays the prompt.

To show the user a large block of text, such as a CSV or JSON file, save it to a bucket and pass its path as `bucket_file`. Script Runner widens the dialog and displays the file in a scrollable monospace area that keeps newlines and leading whitespace.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
prompt("<Message>", bucket_file=<bucket_file>)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
prompt("<Message>", bucket_file: <bucket_file>)
```

</TabItem>
</Tabs>

| Parameter | Description |
| --------- | ----------- |
| Message | Message to prompt the user with. |
| bucket_file <span class="badge badge--secondary">Since 7.7.0</span> | Path of a text file to display, in the form `bucket/path/to/file.ext` (e.g. `config/DEFAULT/targets_modified/INST/data/dump.csv`). The file is read by the user's browser, so per-scope bucket permissions apply. Optional parameter, defaults to nil. |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
prompt("Press OK to continue")

# Write a file to the bucket and show it to the user
put_target_file("INST/data/dump.csv", csv_text)
prompt("Review the dump", bucket_file="config/DEFAULT/targets_modified/INST/data/dump.csv")
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
prompt("Press OK to continue")

# Write a file to the bucket and show it to the user
put_target_file("INST/data/dump.csv", csv_text)
prompt("Review the dump", bucket_file: "config/DEFAULT/targets_modified/INST/data/dump.csv")
```

</TabItem>
</Tabs>

## Commands

These methods provide capability to send commands to a target and receive information about commands in the system.

### cmd

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Sends a specified command.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
cmd("<Target Name> <Command Name> with <Param #1 Name> <Param #1 Value>, <Param #2 Name> <Param #2 Value>, ...")
cmd("<Target Name>", "<Command Name>", {"Param #1 Name": <Param #1 Value>, "Param #2 Name": <Param #2 Value>, ...})
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
cmd("<Target Name> <Command Name> with <Param #1 Name> <Param #1 Value>, <Param #2 Name> <Param #2 Value>, ...")
cmd("<Target Name>", "<Command Name>", "Param #1 Name" => <Param #1 Value>, "Param #2 Name" => <Param #2 Value>, ...)
```

</TabItem>
</Tabs>

| Parameter      | Description                                                                                                                                                                         |
| -------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Target Name    | Name of the target this command is associated with.                                                                                                                                 |
| Command Name   | Name of this command. Also referred to as its mnemonic.                                                                                                                             |
| Param #x Name  | Name of a command parameter. If there are no parameters then the 'with' keyword should not be given.                                                                                |
| Param #x Value | Value of the command parameter. Values are automatically converted to the appropriate type.                                                                                         |
| timeout        | Optional named parameter to change the default timeout value of 5 seconds                                                                                                           |
| log_message    | Optional named parameter to prevent logging of the command                                                                                                                          |
| validate       | Optional named parameter to enable/disable validation (default is True)                                                                                                             |
| queue          | Optional named parameter to send the command to a queue. If not given, `OPENC3_DEFAULT_QUEUE` is used when set. Pass `False` to never queue. See [Command Queues](#command-queues). |
| extra          | Optional metadata Hash/dict carried with the command packet to the interface                                                                                                        |

The interface receives `extra` as `packet.extra['metadata']`. It is kept under its own key so it
can't change the values COSMOS adds to `packet.extra`, such as `cmd_string`, `username` and
`approver`, or the `HTTP_*` values an accessor sets from the command definition.

`extra` is written to the command log, the command topics and the queue exactly as given.
It is not obfuscated, so don't put secrets in it.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
cmd("INST COLLECT with DURATION 10, TYPE NORMAL")
cmd("INST", "COLLECT", { "DURATION": 10, "TYPE": "NORMAL" })
cmd("INST ABORT", timeout=10, log_message=False, validate=False)
cmd("INST ABORT", extra={ "request_id": "1234-5678" })
cmd("INST ABORT", queue="TEST")  # Add to the TEST queue
cmd("INST ABORT", queue=False)  # Bypass OPENC3_DEFAULT_QUEUE
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
cmd("INST COLLECT with DURATION 10, TYPE NORMAL")
# In Ruby the brackets around parameters are optional
cmd("INST", "COLLECT", "DURATION" => 10, "TYPE" => "NORMAL")
cmd("INST", "COLLECT", { "DURATION" => 10, "TYPE" => "NORMAL" })
cmd("INST ABORT", timeout: 10, log_message: false, validate: false)
cmd("INST ABORT", extra: { "request_id" => "1234-5678" })
cmd("INST ABORT", queue: "TEST") # Add to the TEST queue
cmd("INST ABORT", queue: false) # Bypass OPENC3_DEFAULT_QUEUE
```

</TabItem>
</Tabs>

### cmd_no_range_check

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Sends a specified command without performing range checking on its parameters. This should only be used when it is necessary to intentionally send a bad command parameter to test a target.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
cmd_no_range_check("<Target Name> <Command Name> with <Param #1 Name> <Param #1 Value>, <Param #2 Name> <Param #2 Value>, ...")
cmd_no_range_check("<Target Name>", "<Command Name>", {"Param #1 Name": <Param #1 Value>, "Param #2 Name": <Param #2 Value>, ...})
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
cmd_no_range_check("<Target Name> <Command Name> with <Param #1 Name> <Param #1 Value>, <Param #2 Name> <Param #2 Value>, ...")
cmd_no_range_check("<Target Name>", "<Command Name>", "Param #1 Name" => <Param #1 Value>, "Param #2 Name" => <Param #2 Value>, ...)
```

</TabItem>
</Tabs>

| Parameter      | Description                                                                                          |
| -------------- | ---------------------------------------------------------------------------------------------------- |
| Target Name    | Name of the target this command is associated with.                                                  |
| Command Name   | Name of this command. Also referred to as its mnemonic.                                              |
| Param #x Name  | Name of a command parameter. If there are no parameters then the 'with' keyword should not be given. |
| Param #x Value | Value of the command parameter. Values are automatically converted to the appropriate type.          |
| timeout        | Optional named parameter to change the default timeout value of 5 seconds                            |
| log_message    | Optional named parameter to prevent logging of the command                                           |
| queue          | Optional named parameter to send the command to a queue. See [Command Queues](#command-queues).      |
| extra          | Optional metadata Hash/dict carried to the interface. See [cmd](#cmd).                               |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
cmd_no_range_check("INST COLLECT with DURATION 11, TYPE NORMAL")
cmd_no_range_check("INST", "COLLECT", {"DURATION": 11, "TYPE": "NORMAL"})
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
cmd_no_range_check("INST COLLECT with DURATION 11, TYPE NORMAL")
cmd_no_range_check("INST", "COLLECT", "DURATION" => 11, "TYPE" => "NORMAL")
```

</TabItem>
</Tabs>

### cmd_no_hazardous_check

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Sends a specified command without performing the notification if it is a hazardous command. This should only be used when it is necessary to fully automate testing involving hazardous commands.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
cmd_no_hazardous_check("<Target Name> <Command Name> with <Param #1 Name> <Param #1 Value>, <Param #2 Name> <Param #2 Value>, ...")
cmd_no_hazardous_check("<Target Name>", "<Command Name>", {"Param #1 Name": <Param #1 Value>, "Param #2 Name": <Param #2 Value>, ...})
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
cmd_no_hazardous_check("<Target Name> <Command Name> with <Param #1 Name> <Param #1 Value>, <Param #2 Name> <Param #2 Value>, ...")
cmd_no_hazardous_check("<Target Name>", "<Command Name>", "Param #1 Name" => <Param #1 Value>, "Param #2 Name" => <Param #2 Value>, ...)
```

</TabItem>
</Tabs>

| Parameter      | Description                                                                                          |
| -------------- | ---------------------------------------------------------------------------------------------------- |
| Target Name    | Name of the target this command is associated with.                                                  |
| Command Name   | Name of this command. Also referred to as its mnemonic.                                              |
| Param #x Name  | Name of a command parameter. If there are no parameters then the 'with' keyword should not be given. |
| Param #x Value | Value of the command parameter. Values are automatically converted to the appropriate type.          |
| timeout        | Optional named parameter to change the default timeout value of 5 seconds                            |
| log_message    | Optional named parameter to prevent logging of the command                                           |
| queue          | Optional named parameter to send the command to a queue. See [Command Queues](#command-queues).      |
| extra          | Optional metadata Hash/dict carried to the interface. See [cmd](#cmd).                               |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
cmd_no_hazardous_check("INST CLEAR")
cmd_no_hazardous_check("INST", "CLEAR")
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
cmd_no_hazardous_check("INST CLEAR")
cmd_no_hazardous_check("INST", "CLEAR")
```

</TabItem>
</Tabs>

### cmd_no_checks

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Sends a specified command without performing the parameter range checks or notification if it is a hazardous command. This should only be used when it is necessary to fully automate testing involving hazardous commands that intentionally have invalid parameters.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
cmd_no_checks("<Target Name> <Command Name> with <Param #1 Name> <Param #1 Value>, <Param #2 Name> <Param #2 Value>, ...")
cmd_no_checks("<Target Name>", "<Command Name>", {"Param #1 Name": <Param #1 Value>, "Param #2 Name": <Param #2 Value>, ...})
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
cmd_no_checks("<Target Name> <Command Name> with <Param #1 Name> <Param #1 Value>, <Param #2 Name> <Param #2 Value>, ...")
cmd_no_checks("<Target Name>", "<Command Name>", "Param #1 Name" => <Param #1 Value>, "Param #2 Name" => <Param #2 Value>, ...)
```

</TabItem>
</Tabs>

| Parameter      | Description                                                                                          |
| -------------- | ---------------------------------------------------------------------------------------------------- |
| Target Name    | Name of the target this command is associated with.                                                  |
| Command Name   | Name of this command. Also referred to as its mnemonic.                                              |
| Param #x Name  | Name of a command parameter. If there are no parameters then the 'with' keyword should not be given. |
| Param #x Value | Value of the command parameter. Values are automatically converted to the appropriate type.          |
| timeout        | Optional named parameter to change the default timeout value of 5 seconds                            |
| log_message    | Optional named parameter to prevent logging of the command                                           |
| queue          | Optional named parameter to send the command to a queue. See [Command Queues](#command-queues).      |
| extra          | Optional metadata Hash/dict carried to the interface. See [cmd](#cmd).                               |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
cmd_no_checks("INST COLLECT with DURATION 11, TYPE SPECIAL")
cmd_no_checks("INST", "COLLECT", {"DURATION": 11, "TYPE": "SPECIAL"})
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
cmd_no_checks("INST COLLECT with DURATION 11, TYPE SPECIAL")
cmd_no_checks("INST", "COLLECT", "DURATION" => 11, "TYPE" => "SPECIAL")
```

</TabItem>
</Tabs>

### cmd_raw

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Sends a specified command without running conversions.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
cmd_raw("<Target Name> <Command Name> with <Param #1 Name> <Param #1 Value>, <Param #2 Name> <Param #2 Value>, ...")
cmd_raw("<Target Name>", "<Command Name>", {"<Param #1 Name>": <Param #1 Value>, "<Param #2 Name>": <Param #2 Value>, ...})
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
cmd_raw("<Target Name> <Command Name> with <Param #1 Name> <Param #1 Value>, <Param #2 Name> <Param #2 Value>, ...")
cmd_raw("<Target Name>", "<Command Name>", "<Param #1 Name>" => <Param #1 Value>, "<Param #2 Name>" => <Param #2 Value>, ...)
```

</TabItem>
</Tabs>

| Parameter      | Description                                                                                          |
| -------------- | ---------------------------------------------------------------------------------------------------- |
| Target Name    | Name of the target this command is associated with.                                                  |
| Command Name   | Name of this command. Also referred to as its mnemonic.                                              |
| Param #x Name  | Name of a command parameter. If there are no parameters then the 'with' keyword should not be given. |
| Param #x Value | Value of the command parameter. Values are automatically converted to the appropriate type.          |
| timeout        | Optional named parameter to change the default timeout value of 5 seconds                            |
| log_message    | Optional named parameter to prevent logging of the command                                           |
| queue          | Optional named parameter to send the command to a queue. See [Command Queues](#command-queues).      |
| extra          | Optional metadata Hash/dict carried to the interface. See [cmd](#cmd).                               |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
cmd_raw("INST COLLECT with DURATION 10, TYPE 0")
cmd_raw("INST", "COLLECT", {"DURATION": 10, "TYPE": 0})
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
cmd_raw("INST COLLECT with DURATION 10, TYPE 0")
cmd_raw("INST", "COLLECT", "DURATION" => 10, "TYPE" => 0)
```

</TabItem>
</Tabs>

### cmd_raw_no_range_check

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Sends a specified command without running conversions or performing range checking on its parameters. This should only be used when it is necessary to intentionally send a bad command parameter to test a target.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
cmd_raw_no_range_check("<Target Name> <Command Name> with <Param #1 Name> <Param #1 Value>, <Param #2 Name> <Param #2 Value>, ...")
cmd_raw_no_range_check("<Target Name>", "<Command Name>", {"<Param #1 Name>": <Param #1 Value>, "<Param #2 Name>": <Param #2 Value>, ...})
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
cmd_raw_no_range_check("<Target Name> <Command Name> with <Param #1 Name> <Param #1 Value>, <Param #2 Name> <Param #2 Value>, ...")
cmd_raw_no_range_check("<Target Name>", "<Command Name>", "<Param #1 Name>" => <Param #1 Value>, "<Param #2 Name>" => <Param #2 Value>, ...)
```

</TabItem>
</Tabs>

| Parameter      | Description                                                                                          |
| -------------- | ---------------------------------------------------------------------------------------------------- |
| Target Name    | Name of the target this command is associated with.                                                  |
| Command Name   | Name of this command. Also referred to as its mnemonic.                                              |
| Param #x Name  | Name of a command parameter. If there are no parameters then the 'with' keyword should not be given. |
| Param #x Value | Value of the command parameter. Values are automatically converted to the appropriate type.          |
| timeout        | Optional named parameter to change the default timeout value of 5 seconds                            |
| log_message    | Optional named parameter to prevent logging of the command                                           |
| queue          | Optional named parameter to send the command to a queue. See [Command Queues](#command-queues).      |
| extra          | Optional metadata Hash/dict carried to the interface. See [cmd](#cmd).                               |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
cmd_raw_no_range_check("INST COLLECT with DURATION 11, TYPE 0")
cmd_raw_no_range_check("INST", "COLLECT", {"DURATION": 11, "TYPE": 0})
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
cmd_raw_no_range_check("INST COLLECT with DURATION 11, TYPE 0")
cmd_raw_no_range_check("INST", "COLLECT", "DURATION" => 11, "TYPE" => 0)
```

</TabItem>
</Tabs>

### cmd_raw_no_hazardous_check

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Sends a specified command without running conversions or performing the notification if it is a hazardous command. This should only be used when it is necessary to fully automate testing involving hazardous commands.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
cmd_raw_no_hazardous_check("<Target Name> <Command Name> with <Param #1 Name> <Param #1 Value>, <Param #2 Name> <Param #2 Value>, ...")
cmd_raw_no_hazardous_check("<Target Name>", "<Command Name>", {"<Param #1 Name>": <Param #1 Value>, "<Param #2 Name>": <Param #2 Value>, ...})
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
cmd_raw_no_hazardous_check("<Target Name> <Command Name> with <Param #1 Name> <Param #1 Value>, <Param #2 Name> <Param #2 Value>, ...")
cmd_raw_no_hazardous_check("<Target Name>", "<Command Name>", "<Param #1 Name>" => <Param #1 Value>, "<Param #2 Name>" => <Param #2 Value>, ...)
```

</TabItem>
</Tabs>

| Parameter      | Description                                                                                          |
| -------------- | ---------------------------------------------------------------------------------------------------- |
| Target Name    | Name of the target this command is associated with.                                                  |
| Command Name   | Name of this command. Also referred to as its mnemonic.                                              |
| Param #x Name  | Name of a command parameter. If there are no parameters then the 'with' keyword should not be given. |
| Param #x Value | Value of the command parameter. Values are automatically converted to the appropriate type.          |
| timeout        | Optional named parameter to change the default timeout value of 5 seconds                            |
| log_message    | Optional named parameter to prevent logging of the command                                           |
| queue          | Optional named parameter to send the command to a queue. See [Command Queues](#command-queues).      |
| extra          | Optional metadata Hash/dict carried to the interface. See [cmd](#cmd).                               |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
cmd_raw_no_hazardous_check("INST CLEAR")
cmd_raw_no_hazardous_check("INST", "CLEAR")
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
cmd_raw_no_hazardous_check("INST CLEAR")
cmd_raw_no_hazardous_check("INST", "CLEAR")
```

</TabItem>
</Tabs>

### cmd_raw_no_checks

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Sends a specified command without running conversions or performing the parameter range checks or notification if it is a hazardous command. This should only be used when it is necessary to fully automate testing involving hazardous commands that intentionally have invalid parameters.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
cmd_raw_no_checks("<Target Name> <Command Name> with <Param #1 Name> <Param #1 Value>, <Param #2 Name> <Param #2 Value>, ...")
cmd_raw_no_checks("<Target Name>", "<Command Name>", {"<Param #1 Name>": <Param #1 Value>, "<Param #2 Name>": <Param #2 Value>, ...})
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
cmd_raw_no_checks("<Target Name> <Command Name> with <Param #1 Name> <Param #1 Value>, <Param #2 Name> <Param #2 Value>, ...")
cmd_raw_no_checks("<Target Name>", "<Command Name>", "<Param #1 Name>" => <Param #1 Value>, "<Param #2 Name>" => <Param #2 Value>, ...)
```

</TabItem>
</Tabs>

| Parameter      | Description                                                                                          |
| -------------- | ---------------------------------------------------------------------------------------------------- |
| Target Name    | Name of the target this command is associated with.                                                  |
| Command Name   | Name of this command. Also referred to as its mnemonic.                                              |
| Param #x Name  | Name of a command parameter. If there are no parameters then the 'with' keyword should not be given. |
| Param #x Value | Value of the command parameter. Values are automatically converted to the appropriate type.          |
| timeout        | Optional named parameter to change the default timeout value of 5 seconds                            |
| log_message    | Optional named parameter to prevent logging of the command                                           |
| queue          | Optional named parameter to send the command to a queue. See [Command Queues](#command-queues).      |
| extra          | Optional metadata Hash/dict carried to the interface. See [cmd](#cmd).                               |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
cmd_raw_no_checks("INST COLLECT with DURATION 11, TYPE 1")
cmd_raw_no_checks("INST", "COLLECT", {"DURATION": 11, "TYPE": 1})
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
cmd_raw_no_checks("INST COLLECT with DURATION 11, TYPE 1")
cmd_raw_no_checks("INST", "COLLECT", "DURATION" => 11, "TYPE" => 1)
```

</TabItem>
</Tabs>

### build_cmd

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.8.0</span></span>

Builds a command binary string so you can see the raw bytes for a given command. Previously `build_command`. Use the [get_cmd](#get_cmd) to get information about a command like endianness, description, items, etc. For a command mapped from an [ontology](/docs/configuration/ontology#mapping-commands), this builds the target's own command, because that is what gets sent.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
build_cmd(<ARGS>, range_check=True, raw=False, timeout=5)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
build_cmd(<ARGS>, range_check: true, raw: false, timeout: 5)
```

</TabItem>
</Tabs>

| Parameter   | Description                                                                             |
| ----------- | --------------------------------------------------------------------------------------- |
| ARGS        | Command parameters (see cmd)                                                            |
| range_check | Whether to perform range checking on the command. Default is true.                      |
| raw         | Whether to write the command arguments as RAW or CONVERTED value. Default is CONVERTED. |
| timeout     | Seconds to wait for the decom microservice to build the command. Default is 5.          |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
x = build_cmd("INST COLLECT with DURATION 10, TYPE NORMAL")
print(x)  # => {'id': '1697298167748-0', 'result': 'SUCCESS', 'time': '1697298167749155717', 'received_time': '1697298167749155717', 'target_name': 'INST', 'packet_name': 'COLLECT', 'received_count': '2', 'buffer': bytearray(b'\x13\xe7\xc0\x00\x00\x0c\x00\x01\x00\x00A \x00\x00\xab\x00\x00\x00\x00')}
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
x = build_cmd("INST COLLECT with DURATION 10, TYPE NORMAL")
puts x  # => {"id"=>"1696437370872-0", "result"=>"SUCCESS", "time"=>"1696437370872305961", "received_time"=>"1696437370872305961", "target_name"=>"INST", "packet_name"=>"COLLECT", "received_count"=>"3", "buffer"=>"\x13\xE7\xC0\x00\x00\f\x00\x01\x00\x00A \x00\x00\xAB\x00\x00\x00\x00"}
```

</TabItem>
</Tabs>

### enable_cmd

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.15.1</span></span>

Enables a disabled command. Sending a disabled command raises `DisabledError` with a message like 'INST ABORT is Disabled'.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
buffer = enable_cmd("<Target Name> <Command Name>")
buffer = enable_cmd("<Target Name>", "<Command Name>")
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
buffer = enable_cmd("<Target Name> <Command Name>")
buffer = enable_cmd("<Target Name>", "<Command Name>")
```

</TabItem>
</Tabs>

| Parameter   | Description                   |
| ----------- | ----------------------------- |
| Target Name | Name of the target.           |
| Packet Name | Name of the command (packet). |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
enable_cmd("INST ABORT")
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
enable_cmd("INST ABORT")
```

</TabItem>
</Tabs>

### disable_cmd

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.15.1</span></span>

Disables a command. Sending a disabled command raises `DisabledError` with a message like 'INST ABORT is Disabled'.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
buffer = disable_cmd("<Target Name> <Command Name>")
buffer = disable_cmd("<Target Name>", "<Command Name>")
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
buffer = disable_cmd("<Target Name> <Command Name>")
buffer = disable_cmd("<Target Name>", "<Command Name>")
```

</TabItem>
</Tabs>

| Parameter   | Description                   |
| ----------- | ----------------------------- |
| Target Name | Name of the target.           |
| Packet Name | Name of the command (packet). |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
disable_cmd("INST ABORT")
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
disable_cmd("INST ABORT")
```

</TabItem>
</Tabs>

### send_raw

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Sends raw data on an interface.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
send_raw(<Interface Name>, <Data>)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
send_raw(<Interface Name>, <Data>)
```

</TabItem>
</Tabs>

| Parameter      | Description                                    |
| -------------- | ---------------------------------------------- |
| Interface Name | Name of the interface to send the raw data on. |
| Data           | Raw ruby string of data to send.               |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
send_raw("INST_INT", data)
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
send_raw("INST_INT", data)
```

</TabItem>
</Tabs>

### get_all_cmds

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.13.0</span></span>

Returns an array of the commands that are available for a particular target. The returned array is an array of hashes / list of dicts which fully describe the command packet. Previously `get_all_commands`.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
get_all_cmds("<Target Name>")
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
get_all_cmds("<Target Name>")
```

</TabItem>
</Tabs>

| Parameter   | Description         |
| ----------- | ------------------- |
| Target Name | Name of the target. |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
cmd_list = get_all_cmds("INST")
print(cmd_list)  # =>
# [{'target_name': 'INST',
#   'packet_name': 'ABORT',
#   'endianness': 'BIG_ENDIAN',
#   'description': 'Aborts a collect on the INST instrument',
#   'items': [{'name': 'CCSDSVER', 'bit_offset': 0, 'bit_size': 3, ... }]
# ...
# }]
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
cmd_list = get_all_cmds("INST")
puts cmd_list  # =>
# [{"target_name"=>"INST",
#   "packet_name"=>"ABORT",
#   "endianness"=>"BIG_ENDIAN",
#   "description"=>"Aborts a collect on the instrument",
#   "items"=> [{"name"=>"CCSDSVER", "bit_offset"=>0, "bit_size"=>3, ... }]
# ...
# }]
```

</TabItem>
</Tabs>

### get_all_cmd_names

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.13.0</span></span>

Returns an array of the command names for a particular target. Previously `get_all_command_names`.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
get_all_cmd_names("<Target Name>")
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
get_all_cmd_names("<Target Name>")
```

</TabItem>
</Tabs>

| Parameter   | Description        |
| ----------- | ------------------ |
| Target Name | Name of the target |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
cmd_list = get_all_cmd_names("INST")
print(cmd_list)  # => ['ABORT', 'ARYCMD', 'ASCIICMD', ...]
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
cmd_list = get_all_cmd_names("INST")
puts cmd_list  # => ['ABORT', 'ARYCMD', 'ASCIICMD', ...]
```

</TabItem>
</Tabs>

### get_cmd

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.13.0</span></span>

Returns a command hash which fully describes the command packet. Previously `get_command`. To get the binary buffer of an as-built command use [build_cmd](#build_cmd).

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
get_cmd("<Target Name> <Packet Name>")
get_cmd("<Target Name>", "<Packet Name>")
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
get_cmd("<Target Name> <Packet Name>")
get_cmd("<Target Name>", "<Packet Name>")
```

</TabItem>
</Tabs>

| Parameter   | Description         |
| ----------- | ------------------- |
| Target Name | Name of the target. |
| Packet Name | Name of the packet. |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
abort_cmd = get_cmd("INST ABORT")
print(abort_cmd)  # =>
# [{'target_name': 'INST',
#   'packet_name': 'ABORT',
#   'endianness': 'BIG_ENDIAN',
#   'description': 'Aborts a collect on the INST instrument',
#   'items': [{'name': 'CCSDSVER', 'bit_offset': 0, 'bit_size': 3, ... }]
# ...
# }]
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
abort_cmd = get_cmd("INST ABORT")
puts abort_cmd  # =>
# [{"target_name"=>"INST",
#   "packet_name"=>"ABORT",
#   "endianness"=>"BIG_ENDIAN",
#   "description"=>"Aborts a collect on the instrument",
#   "items"=> [{"name"=>"CCSDSVER", "bit_offset"=>0, "bit_size"=>3, ... }]
# ...
# }]
```

</TabItem>
</Tabs>

### get_param

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.13.0</span></span>

Returns a hash of the given command parameter. Previously `get_parameter`.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
get_param("<Target Name> <Command Name> <Parameter Name>")
get_param("<Target Name>", "<Command Name>", "<Parameter Name>")
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
get_param("<Target Name> <Command Name> <Parameter Name>")
get_param("<Target Name>", "<Command Name>", "<Parameter Name>")
```

</TabItem>
</Tabs>

| Parameter      | Description            |
| -------------- | ---------------------- |
| Target Name    | Name of the target.    |
| Command Name   | Name of the command.   |
| Parameter Name | Name of the parameter. |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
param = get_param("INST COLLECT TYPE")
print(param)  # =>
# {'name': 'TYPE', 'bit_offset': 64, 'bit_size': 16, 'data_type': 'UINT',
#  'description': 'Collect type which can be normal or special', 'default': 0,
#  'minimum': 0, 'maximum': 65535, 'endianness': 'BIG_ENDIAN', 'required': True, 'overflow': 'ERROR',
#  'states': {'NORMAL': {'value': 0}, 'SPECIAL': {'value': 1, 'hazardous': ''}}, 'limits': {}}
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
param = get_param("INST COLLECT TYPE")
puts param  # =>
# {"name"=>"TYPE", "bit_offset"=>64, "bit_size"=>16, "data_type"=>"UINT",
#  "description"=>"Collect type which can be normal or special", "default"=>0,
#  "minimum"=>0, "maximum"=>65535, "endianness"=>"BIG_ENDIAN", "required"=>true, "overflow"=>"ERROR",
#  "states"=>{"NORMAL"=>{"value"=>0}, "SPECIAL"=>{"value"=>1, "hazardous"=>""}}, "limits"=>{}}
```

</TabItem>
</Tabs>

### get_cmd_buffer

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Returns a packet hash (similar to get_cmd) along with the raw packet buffer as a Ruby string.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
buffer = get_cmd_buffer("<Target Name> <Packet Name>")['buffer']
buffer = get_cmd_buffer("<Target Name>", "<Packet Name>")['buffer']
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
buffer = get_cmd_buffer("<Target Name> <Packet Name>")['buffer']
buffer = get_cmd_buffer("<Target Name>", "<Packet Name>")['buffer']
```

</TabItem>
</Tabs>

| Parameter   | Description         |
| ----------- | ------------------- |
| Target Name | Name of the target. |
| Packet Name | Name of the packet. |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
packet = get_cmd_buffer("INST COLLECT")
print(packet)  # =>
# {'time': '1697298923745982470', 'received_time': '1697298923745982470',
#  'target_name': 'INST', 'packet_name': 'COLLECT', 'received_count': '21', 'stored': 'false',
#  'buffer': bytearray(b'\x13\xe7\xc0\x00\x00\x0c\x00\x01\x00\x00@\xe0\x00\x00\xab\x00\x00\x00\x00')}
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
packet = get_cmd_buffer("INST COLLECT")
puts packet  # =>
# {"time"=>"1697298846752053420", "received_time"=>"1697298846752053420",
#  "target_name"=>"INST", "packet_name"=>"COLLECT", "received_count"=>"20", "stored"=>"false",
#  "buffer"=>"\x13\xE7\xC0\x00\x00\f\x00\x01\x00\x00@\xE0\x00\x00\xAB\x00\x00\x00\x00"}
```

</TabItem>
</Tabs>

### get_cmd_hazardous

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Returns true/false indicating whether a particular command is flagged as hazardous.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
get_cmd_hazardous("<Target Name>", "<Command Name>", <Command Params - optional>)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
get_cmd_hazardous("<Target Name>", "<Command Name>", <Command Params - optional>)
```

</TabItem>
</Tabs>

| Parameter      | Description                                                                                                                   |
| -------------- | ----------------------------------------------------------------------------------------------------------------------------- |
| Target Name    | Name of the target.                                                                                                           |
| Command Name   | Name of the command.                                                                                                          |
| Command Params | Hash of the parameters given to the command (optional). Note that some commands are only hazardous based on parameter states. |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
hazardous = get_cmd_hazardous("INST", "COLLECT", {'TYPE': 'SPECIAL'})
print(hazardous) # => True
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
hazardous = get_cmd_hazardous("INST", "COLLECT", {'TYPE' => 'SPECIAL'})
puts hazardous  # => true
```

</TabItem>
</Tabs>

### get_cmd_value

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Returns reads a value from the most recently sent command packet. The pseudo-parameters 'PACKET_TIMESECONDS', 'PACKET_TIMEFORMATTED', 'RECEIVED_COUNT', 'RECEIVED_TIMEFORMATTED', and 'RECEIVED_TIMESECONDS' are also supported.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
get_cmd_value("<Target Name>", "<Command Name>", "<Parameter Name>", <Value Type - optional>)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
get_cmd_value("<Target Name>", "<Command Name>", "<Parameter Name>", <Value Type - optional>)
```

</TabItem>
</Tabs>

| Parameter      | Description                                                                             |
| -------------- | --------------------------------------------------------------------------------------- |
| Target Name    | Name of the target.                                                                     |
| Command Name   | Name of the command.                                                                    |
| Parameter Name | Name of the command parameter.                                                          |
| Value Type     | Value Type to read. RAW, CONVERTED or FORMATTED. NOTE: Symbol in Ruby and str in Python |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
value = get_cmd_value("INST", "COLLECT", "TEMP", "RAW")
print(value)  # => 0.0
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
value = get_cmd_value("INST", "COLLECT", "TEMP", :RAW)
puts value  # => 0.0
```

</TabItem>
</Tabs>

### get_cmd_time

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Returns the time of the most recent command sent.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
get_cmd_time("<Target Name - optional>", "<Command Name - optional>")
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
get_cmd_time("<Target Name - optional>", "<Command Name - optional>")
```

</TabItem>
</Tabs>

| Parameter    | Description                                                                                               |
| ------------ | --------------------------------------------------------------------------------------------------------- |
| Target Name  | Name of the target. If not given, then the most recent command time to any target will be returned        |
| Command Name | Name of the command. If not given, then the most recent command time to the given target will be returned |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
target_name, command_name, time = get_cmd_time() # Name of the most recent command sent to any target and time
target_name, command_name, time = get_cmd_time("INST") # Name of the most recent command sent to the INST target and time
target_name, command_name, time = get_cmd_time("INST", "COLLECT") # Name of the most recent INST COLLECT command and time
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
target_name, command_name, time = get_cmd_time() # Name of the most recent command sent to any target and time
target_name, command_name, time = get_cmd_time("INST") # Name of the most recent command sent to the INST target and time
target_name, command_name, time = get_cmd_time("INST", "COLLECT") # Name of the most recent INST COLLECT command and time
```

</TabItem>
</Tabs>

### get_cmd_cnt

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Returns the number of times a specified command has been sent.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
get_cmd_cnt("<Target Name> <Command Name>")
get_cmd_cnt("<Target Name>", "<Command Name>")
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
get_cmd_cnt("<Target Name> <Command Name>")
get_cmd_cnt("<Target Name>", "<Command Name>")
```

</TabItem>
</Tabs>

| Parameter    | Description          |
| ------------ | -------------------- |
| Target Name  | Name of the target.  |
| Command Name | Name of the command. |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
cmd_cnt = get_cmd_cnt("INST COLLECT") # Number of times the INST COLLECT command has been sent
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
cmd_cnt = get_cmd_cnt("INST COLLECT") # Number of times the INST COLLECT command has been sent
```

</TabItem>
</Tabs>

### get_cmd_cnts

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Returns the number of times the specified commands have been sent.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
get_cmd_cnts([["<Target Name>", "<Command Name>"], ["<Target Name>", "<Command Name>"], ...])
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
get_cmd_cnts([["<Target Name>", "<Command Name>"], ["<Target Name>", "<Command Name>"], ...])
```

</TabItem>
</Tabs>

| Parameter    | Description          |
| ------------ | -------------------- |
| Target Name  | Name of the target.  |
| Command Name | Name of the command. |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
cmd_cnt = get_cmd_cnts([['INST', 'COLLECT'], ['INST', 'ABORT']]) # Number of times the INST COLLECT and INST ABORT commands have been sent
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
cmd_cnt = get_cmd_cnts([['INST', 'COLLECT'], ['INST', 'ABORT']]) # Number of times the INST COLLECT and INST ABORT commands have been sent
```

</TabItem>
</Tabs>

### critical_cmd_status

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.20.0</span></span>

Returns the status of a critical command. One of APPROVED, REJECTED, or WAITING.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
critical_cmd_status(uuid)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
critical_cmd_status(uuid)
```

</TabItem>
</Tabs>

| Parameter | Description                                                 |
| --------- | ----------------------------------------------------------- |
| uuid      | UUID for the critical command (displayed in the COSMOS GUI) |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
status = critical_cmd_status("2fa14183-3148-4399-9a74-a130257118f9") # => WAITING
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
status = critical_cmd_status("2fa14183-3148-4399-9a74-a130257118f9") # => WAITING
```

</TabItem>
</Tabs>

### critical_cmd_info

<span class="badge badge--secondary since-heading">Since 7.6.0</span>

Returns the status of the critical command along with the users who have approved it and the number of approvals required. The number of approvals required is set by the scope's Critical Cmd Approvers setting when the command is created. Each approval must come from a different user, and the user who sent the command can't approve it.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
critical_cmd_info(uuid)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
critical_cmd_info(uuid)
```

</TabItem>
</Tabs>

| Parameter | Description                                                 |
| --------- | ----------------------------------------------------------- |
| uuid      | UUID for the critical command (displayed in the COSMOS GUI) |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
info = critical_cmd_info("2fa14183-3148-4399-9a74-a130257118f9")
# => {'status': 'WAITING', 'approvers': ['operator'], 'approvers_required': 2}
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
info = critical_cmd_info("2fa14183-3148-4399-9a74-a130257118f9")
# => {"status"=>"WAITING", "approvers"=>["operator"], "approvers_required"=>2}
```

</TabItem>
</Tabs>

### critical_cmd_approve

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.20.0</span></span>

Approve the critical command as the current user. If the scope requires more than one approver, the command remains `WAITING` until enough different users have approved it. Use [critical_cmd_info](#critical_cmd_info) to see the current approvals.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
critical_cmd_approve(uuid)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
critical_cmd_approve(uuid)
```

</TabItem>
</Tabs>

| Parameter | Description                                                 |
| --------- | ----------------------------------------------------------- |
| uuid      | UUID for the critical command (displayed in the COSMOS GUI) |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
critical_cmd_approve("2fa14183-3148-4399-9a74-a130257118f9")
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
critical_cmd_approve("2fa14183-3148-4399-9a74-a130257118f9")
```

</TabItem>
</Tabs>

### critical_cmd_reject

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.20.0</span></span>

Reject the critical command as the current user.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
critical_cmd_reject(uuid)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
critical_cmd_reject(uuid)
```

</TabItem>
</Tabs>

| Parameter | Description                                                 |
| --------- | ----------------------------------------------------------- |
| uuid      | UUID for the critical command (displayed in the COSMOS GUI) |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
critical_cmd_reject("2fa14183-3148-4399-9a74-a130257118f9")
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
critical_cmd_reject("2fa14183-3148-4399-9a74-a130257118f9")
```

</TabItem>
</Tabs>

### critical_cmd_can_approve

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.20.0</span></span>

Returns whether or not the current user can approve the critical command.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
critical_cmd_can_approve(uuid)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
critical_cmd_can_approve(uuid)
```

</TabItem>
</Tabs>

| Parameter | Description                                                 |
| --------- | ----------------------------------------------------------- |
| uuid      | UUID for the critical command (displayed in the COSMOS GUI) |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
status = critical_cmd_can_approve("2fa14183-3148-4399-9a74-a130257118f9") # => True / False
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
status = critical_cmd_can_approve("2fa14183-3148-4399-9a74-a130257118f9") # => true / false
```

</TabItem>
</Tabs>

## Command Authority

These methods manage [Command Authority](../configuration/command.md#command-authority-enterprise), a COSMOS Enterprise feature. When Command Authority is enabled for a scope, a user must take command authority of a target before sending commands or starting scripts for that target. See [Roles and Permissions](roles-permissions.md#command-authority) for the permissions involved. Each method raises an error if Command Authority is not enabled for the scope. The methods are available in Ruby since 5.18.0 and in Python since 6.4.0.

### cmd_authority_info

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.18.0</span></span>

Returns the command authority of every target which has it taken, as a hash / dict keyed by target name. Requires the `system` permission.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
cmd_authority_info()
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
cmd_authority_info()
```

</TabItem>
</Tabs>

| Parameter | Description                                                                         |
| --------- | ----------------------------------------------------------------------------------- |
| scope     | Scope to get command authority for. Default is the OPENC3_SCOPE, usually "DEFAULT". |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
info = cmd_authority_info()
print(info) # =>
# {'INST': {'name': 'INST', 'username': 'operator', 'updated_at': 1737129305507111708, 'scope': 'DEFAULT'}}
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
info = cmd_authority_info()
puts info # =>
# {"INST"=>{"name"=>"INST", "username"=>"operator", "updated_at"=>1737129305507111708, "scope"=>"DEFAULT"}}
```

</TabItem>
</Tabs>

### cmd_authority_take

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.18.0</span></span>

Takes command authority of a target. Raises an error if another user already has command authority of the target. Requires the `cmd` permission.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
cmd_authority_take("<Target Name>", username=None)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
cmd_authority_take("<Target Name>", username: nil)
```

</TabItem>
</Tabs>

| Parameter   | Description                                                           |
| ----------- | --------------------------------------------------------------------- |
| Target Name | Name of the target                                                    |
| username    | User to give command authority to. Default is the authenticated user. |
| scope       | Scope of the target. Default is the OPENC3_SCOPE, usually "DEFAULT".  |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
cmd_authority_take("INST")
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
cmd_authority_take("INST")
```

</TabItem>
</Tabs>

### cmd_authority_release

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.18.0</span></span>

Releases command authority of a target. Releasing command authority held by a different user also requires the `admin` permission. Does nothing if no user has command authority of the target. Requires the `cmd` permission.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
cmd_authority_release("<Target Name>", username=None)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
cmd_authority_release("<Target Name>", username: nil)
```

</TabItem>
</Tabs>

| Parameter   | Description                                                          |
| ----------- | -------------------------------------------------------------------- |
| Target Name | Name of the target                                                   |
| username    | User releasing command authority. Default is the authenticated user. |
| scope       | Scope of the target. Default is the OPENC3_SCOPE, usually "DEFAULT". |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
cmd_authority_release("INST")
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
cmd_authority_release("INST")
```

</TabItem>
</Tabs>

### cmd_authority_take_all

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.18.0</span></span>

Takes command authority of every target in the scope. Targets which another user already has command authority of are skipped. Requires the `cmd` permission.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
cmd_authority_take_all(username=None)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
cmd_authority_take_all(username: nil)
```

</TabItem>
</Tabs>

| Parameter | Description                                                           |
| --------- | --------------------------------------------------------------------- |
| username  | User to give command authority to. Default is the authenticated user. |
| scope     | Scope of the targets. Default is the OPENC3_SCOPE, usually "DEFAULT". |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
cmd_authority_take_all()
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
cmd_authority_take_all()
```

</TabItem>
</Tabs>

### cmd_authority_release_all

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.18.0</span></span>

Releases command authority of every target in the scope. Releasing command authority held by a different user also requires the `admin` permission. Requires the `cmd` permission.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
cmd_authority_release_all(username=None)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
cmd_authority_release_all(username: nil)
```

</TabItem>
</Tabs>

| Parameter | Description                                                           |
| --------- | --------------------------------------------------------------------- |
| username  | User releasing command authority. Default is the authenticated user.  |
| scope     | Scope of the targets. Default is the OPENC3_SCOPE, usually "DEFAULT". |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
cmd_authority_release_all()
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
cmd_authority_release_all()
```

</TabItem>
</Tabs>

## Command Queues

Command queues can be used to store commands prior to "releasing" them for execution. Commands are sent to queues via the `queue` keyword argument to the various `cmd` API calls. Queues can be in three different states: `HOLD`, `RELEASE`, and `DISABLE`. `HOLD` builds up a FIFO of commands as they are generated. `RELEASE` sends the commands to the interface for execution. `DISABLE` rejects all commands that are sent via the `cmd` API calls. Sending a command while a queue is in the `DISABLE` state will raise an exception and stop the script.

By setting the environment variable `OPENC3_DEFAULT_QUEUE` you can create a "default" queue that all commands go to unless the script says otherwise. Set it on both the `openc3-cosmos-cmd-tlm-api` and `openc3-cosmos-init` services in `compose.override.yaml` (`compose.override.example.yaml` has a commented-out example for each). The init container creates the queue in `RELEASE` mode so normal commanding still works. This adds delay to the command chain because every command flows through the queue instead of going directly to the interface.

The `queue` keyword argument accepts three kinds of values. Note that not passing `queue` and passing `False` / `false` behave differently when `OPENC3_DEFAULT_QUEUE` is set:

| `queue` value              | `OPENC3_DEFAULT_QUEUE` not set | `OPENC3_DEFAULT_QUEUE` set               |
| -------------------------- | ------------------------------ | ---------------------------------------- |
| Not given (`None` / `nil`) | Sent directly to the interface | Sent to the `OPENC3_DEFAULT_QUEUE` queue |
| Queue name, e.g. `"TEST"`  | Sent to the named queue        | Sent to the named queue                  |
| `False` / `false`          | Sent directly to the interface | Sent directly to the interface           |

The queue name is case sensitive and the queue must already exist (see [queue_create](#queue_create)), otherwise the `cmd` call raises an error. When a command is queued, `cmd` returns as soon as the command is added to the queue. It does not wait for the command to be released or sent.

Here is an example of sending a command to a queue:

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
# Send the command to the TEST queue
cmd("INST ABORT", queue="TEST")
# Send to OPENC3_DEFAULT_QUEUE if it is set, otherwise send directly
cmd("INST ABORT")
# Do NOT queue the command, even if OPENC3_DEFAULT_QUEUE is set
cmd("INST ABORT", queue=False)
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
# Send the command to the TEST queue
cmd("INST ABORT", queue: "TEST")
# Send to OPENC3_DEFAULT_QUEUE if it is set, otherwise send directly
cmd("INST ABORT")
# Do NOT queue the command, even if OPENC3_DEFAULT_QUEUE is set
cmd("INST ABORT", queue: false)
```

</TabItem>
</Tabs>

### queue_create

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 6.8.0</span></span>

Create a command queue. Queues are initially created in HOLD state.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
queue_create('<Queue Name>')
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
queue_create('<Queue Name>')
```

</TabItem>
</Tabs>

| Parameter  | Description                      |
| ---------- | -------------------------------- |
| Queue Name | Case sensitive name of the queue |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
queue_create('TEST')
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
queue_create('TEST')
```

</TabItem>
</Tabs>

### queue_get

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 6.8.0</span></span>

Get information about a command queue including what state it is in.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
queue_get('<Queue Name>')
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
queue_get('<Queue Name>')
```

</TabItem>
</Tabs>

| Parameter  | Description                      |
| ---------- | -------------------------------- |
| Queue Name | Case sensitive name of the queue |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
queue = queue_get('TEST')
print(queue) # =>
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
queue = queue_get('TEST')
puts queue # =>
```

</TabItem>
</Tabs>

### queue_all

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 6.8.0</span></span>

Get information about all command queues.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
all = queue_all()
print(all) # =>
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
all = queue_all()
puts all # =>
```

</TabItem>
</Tabs>

### queue_list

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 6.8.0</span></span>

List all the commands in the queue including the username, the creation time, and the command itself.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
queue_list('<Queue Name>')
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
queue_list('<Queue Name>')
```

</TabItem>
</Tabs>

| Parameter  | Description                      |
| ---------- | -------------------------------- |
| Queue Name | Case sensitive name of the queue |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
cmds = queue_list('TEST')
print(cmds) # =>
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
cmds = queue_list('TEST')
puts cmds # =>
```

</TabItem>
</Tabs>

### queue_hold

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 6.8.0</span></span>

Puts the specified queue into HOLD mode which means that commands are queued up and not released to the interface.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
queue_hold('<Queue Name>')
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
queue_hold('<Queue Name>')
```

</TabItem>
</Tabs>

| Parameter  | Description                      |
| ---------- | -------------------------------- |
| Queue Name | Case sensitive name of the queue |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
queue_hold('TEST')
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
queue_hold('TEST')
```

</TabItem>
</Tabs>

### queue_release

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 6.8.0</span></span>

Puts the specified queue into RELEASE mode which means that commands in the queue are released to the interface. Any new commands added to the queue are immediately released to the interface.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
queue_release('<Queue Name>')
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
queue_release('<Queue Name>')
```

</TabItem>
</Tabs>

| Parameter  | Description                      |
| ---------- | -------------------------------- |
| Queue Name | Case sensitive name of the queue |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
queue_release('TEST')
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
queue_release('TEST')
```

</TabItem>
</Tabs>

### queue_disable

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 6.8.0</span></span>

Puts the specified queue into DISABLE mode which means that commands are rejected and not added to the queue. Commands added to a queue in DISABLE mode via script will raise an exception and stop.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
queue_disable('<Queue Name>')
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
queue_disable('<Queue Name>')
```

</TabItem>
</Tabs>

| Parameter  | Description                      |
| ---------- | -------------------------------- |
| Queue Name | Case sensitive name of the queue |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
queue_disable('TEST')
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
queue_disable('TEST')
```

</TabItem>
</Tabs>

### queue_exec

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 6.8.0</span></span>

Removes a command from the queue and executes it.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
queue_exec('<Queue Name>', '<Optional Index>')
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
queue_exec('<Queue Name>', '<Optional Index>')
```

</TabItem>
</Tabs>

| Parameter  | Description                                                                                                     |
| ---------- | --------------------------------------------------------------------------------------------------------------- |
| Queue Name | Case sensitive name of the queue                                                                                |
| Index      | Remove and execute at the specified index. If the index is not given the first command is removed and executed. |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
queue_exec('TEST') # Removes and executes the first command in the queue
queue_exec('TEST', index=5) # Removes and executes the command at index 5
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
queue_exec('TEST') # Removes and executes the first command in the queue
queue_exec('TEST', index: 5) # Removes and executes the command at index 5
```

</TabItem>
</Tabs>

### queue_remove

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 6.9.1</span></span>

Removes a command from the queue.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
queue_remove('<Queue Name>', '<Optional Index>')
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
queue_remove('<Queue Name>', '<Optional Index>')
```

</TabItem>
</Tabs>

| Parameter  | Description                                                                            |
| ---------- | -------------------------------------------------------------------------------------- |
| Queue Name | Case sensitive name of the queue                                                       |
| Index      | Remove at the specified index. If the index is not given the first command is removed. |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
queue_remove('TEST') # Removes the first command in the queue
queue_remove('TEST', index=5) # Removes the command at index 5
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
queue_remove('TEST') # Removes the first command in the queue
queue_remove('TEST', index: 5) # Removes the command at index 5
```

</TabItem>
</Tabs>

### queue_delete

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 6.8.0</span></span>

Deletes the specified queue and any commands that it holds.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
queue_delete('<Queue Name>')
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
queue_delete('<Queue Name>')
```

</TabItem>
</Tabs>

| Parameter  | Description                      |
| ---------- | -------------------------------- |
| Queue Name | Case sensitive name of the queue |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
queue_delete('TEST')
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
queue_delete('TEST')
```

</TabItem>
</Tabs>

## Handling Telemetry

These methods allow the user to interact with telemetry items.

### check, check_raw, check_formatted

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Performs a verification of a telemetry item using its specified telemetry type. If the verification fails then the script will be paused with an error. If no comparison is given to check then the telemetry item is simply printed to the script output. Note: In most cases using wait_check is a better choice than using check.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
check("<Target Name> <Packet Name> <Item Name> <Comparison - optional>")
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
check("<Target Name> <Packet Name> <Item Name> <Comparison - optional>")
```

</TabItem>
</Tabs>

| Parameter   | Description                                                                                                                                        |
| ----------- | -------------------------------------------------------------------------------------------------------------------------------------------------- |
| Target Name | Name of the target of the telemetry item.                                                                                                          |
| Packet Name | Name of the telemetry packet of the telemetry item.                                                                                                |
| Item Name   | Name of the telemetry item.                                                                                                                        |
| Comparison  | A comparison to perform against the telemetry item. If a comparison is not given then the telemetry item will just be printed into the script log. |

:::note[Supported Comparisons]
A comparison is a single operator followed by a literal value. The supported operators are
`==`, `!=`, `>`, `>=`, `<`, `<=` and `in`. `in` requires a list operand, e.g. `in [1, 2, 3]`,
whose elements follow the same rules as any other value, e.g. `in ['ON', 'OFF']`.
Python also accepts a tuple or set, e.g. `in (1, 2)`.
Compound expressions, e.g. `TIMEUS & 0x0001 == 0x0000`, are not supported - use
[check_expression](#check_expression) instead.
:::

:::note[String Comparisons]
String values which are not state names must be quoted (e.g., `== 'NORMAL'`). State names are matched ignoring case for CONVERTED and FORMATTED values, so `== 'On'` and `in ['on', 'off']` match the ON and OFF states. A state name which is a single word of letters, digits and underscores that does not start with a digit may be unquoted, including inside a list (e.g., `== ON` or `in [On, Off]`). Any other state name must be quoted (e.g., `== 'NOT CONNECTED'`). An unquoted word which is not a state name of the item is rejected, e.g. `== OFFLINE` fails with `Unknown state name OFFLINE. Did you mean 'OFFLINE' as a string?`. Note that `true`, `false` and `nil` (Ruby), `True`, `False` and `None` (Python), and `INF`, `INFINITY` and `NAN` in any case (both languages) are literals rather than state names, so quote a state with one of these names. Strings which are not state names are compared exactly. Quoted values follow the string literal rules of the script language, so escape sequences are processed in Ruby double-quoted strings and in all Python strings. The Ruby control and meta escapes `\c`, `\C-` and `\M-` are rejected rather than silently changed, as is string interpolation (Ruby `"#{...}"`, Python f-strings) because the comparison is not evaluated as code. Interpolate in the script itself instead: Ruby `check("INST HEALTH_STATUS TYPE == '#{expected}'")` or Python `check(f"INST HEALTH_STATUS TYPE == '{expected}'")`.
:::

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
check("INST HEALTH_STATUS COLLECTS > 1")
check("INST HEALTH_STATUS TYPE == 'NORMAL'")  # Strings must be quoted
check_raw("INST HEALTH_STATUS COLLECTS > 1")
check_formatted("INST HEALTH_STATUS COLLECTS > 1")
# Python passes type as string
check("INST HEALTH_STATUS COLLECTS > 1", type='RAW')
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
check("INST HEALTH_STATUS COLLECTS > 1")
check("INST HEALTH_STATUS TYPE == 'NORMAL'")  # Strings must be quoted
check_raw("INST HEALTH_STATUS COLLECTS > 1")
check_formatted("INST HEALTH_STATUS COLLECTS > 1")
# Ruby passes type as symbol
check("INST HEALTH_STATUS COLLECTS > 1", type: :RAW)
```

</TabItem>
</Tabs>

### check_tolerance

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Checks a converted telemetry item against an expected value with a tolerance. If the verification fails then the script will be paused with an error. Note: In most cases using wait_check_tolerance is a better choice than using check_tolerance.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
check_tolerance("<Target Name> <Packet Name> <Item Name>", <Expected Value>, <Tolerance>)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
check_tolerance("<Target Name> <Packet Name> <Item Name>", <Expected Value>, <Tolerance>)
```

</TabItem>
</Tabs>

| Parameter      | Description                                             |
| -------------- | ------------------------------------------------------- |
| Target Name    | Name of the target of the telemetry item.               |
| Packet Name    | Name of the telemetry packet of the telemetry item.     |
| Item Name      | Name of the telemetry item.                             |
| Expected Value | Expected value of the telemetry item.                   |
| Tolerance      | ± Tolerance on the expected value.                      |
| type           | CONVERTED (default) or RAW (Ruby symbol, Python string) |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
check_tolerance("INST HEALTH_STATUS COLLECTS", 10.0, 5.0)
check_tolerance("INST HEALTH_STATUS TEMP1", 50000, 20000, type='RAW')
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
check_tolerance("INST HEALTH_STATUS COLLECTS", 10.0, 5.0)
check_tolerance("INST HEALTH_STATUS TEMP1", 50000, 20000, type: :RAW)
```

</TabItem>
</Tabs>

### check_expression

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Evaluates an expression. If the expression evaluates to false the script will be paused with an error. This method can be used to perform more complicated comparisons than using check as shown in the example. Note: In most cases using [wait_check_expression](#wait_check_expression) is a better choice than using check_expression.

Remember that everything inside the check_expression string will be evaluated directly and thus must be valid syntax. A common mistake is to check a variable like so (Ruby variable interpolation):

`check_expression("#{answer} == 'yes'") # where answer contains 'yes'`

This evaluates to `yes == 'yes'` which is not valid syntax because the variable yes is not defined (usually). The correct way to write this expression is as follows:

`check_expression("'#{answer}' == 'yes'") # where answer contains 'yes'`

Now this evaluates to `'yes' == 'yes'` which is true so the check passes.

:::note[String Comparisons]
The expression is evaluated as Ruby or Python code, so string and state values must be quoted (e.g., `== 'CONNECTED'`) and are compared exactly. Unlike [check](#check-check_raw-check_formatted), state names are not matched ignoring case and can not be unquoted. An unquoted value is evaluated as a constant and fails with `Uninitialized constant CONNECTED. Did you mean 'CONNECTED' as a string?`.
:::

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
check_expression(exp_to_eval, globals=None, locals=None)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
check_expression(exp_to_eval, context = nil)
```

</TabItem>
</Tabs>

| Parameter             | Description                                                                                                                   |
| --------------------- | ----------------------------------------------------------------------------------------------------------------------------- |
| exp_to_eval           | An expression to evaluate.                                                                                                    |
| context (ruby only)   | The context to call eval with. Defaults to nil. Context in Ruby is typically binding() and is usually not needed.             |
| globals (python only) | The globals to call eval with. Defaults to None. Note that to use COSMOS APIs like tlm() you must pass globals().             |
| locals (python only)  | The locals to call eval with. Defaults to None. Note that if you're using local variables in a method you must pass locals(). |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
def check(value):
    # Here we using both tlm() and a local 'value' so we need to pass globals() and locals()
    check_expression("tlm('INST HEALTH_STATUS COLLECTS') > value", 5, 0.25, globals(), locals())
check(5)
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
check_expression("tlm('INST HEALTH_STATUS COLLECTS') > 5 and tlm('INST HEALTH_STATUS TEMP1') > 25.0")
```

</TabItem>
</Tabs>

### check_exception

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Executes a method and expects an exception to be raised. If the method does not raise an exception, a CheckError is raised. If the method name is not a scripting method, the check fails with a CheckError instead of counting as the expected exception. In Python, the check also fails with a CheckError if the parameters don't match the method's signature.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
check_exception("<Method Name>", "<Method Params - optional>")
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
check_exception("<Method Name>", "<Method Params - optional>")
```

</TabItem>
</Tabs>

| Parameter     | Description                                              |
| ------------- | -------------------------------------------------------- |
| Method Name   | The COSMOS scripting method to execute, e.g. 'cmd', etc. |
| Method Params | Parameters for the method                                |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
check_exception("cmd", "INST", "COLLECT", {"TYPE": "NORMAL"})
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
check_exception("cmd", "INST", "COLLECT", "TYPE" => "NORMAL")
```

</TabItem>
</Tabs>

### tlm, tlm_raw, tlm_formatted

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Reads the specified form of a telemetry item.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
tlm("<Target Name> <Packet Name> <Item Name>")
tlm("<Target Name>", "<Packet Name>", "<Item Name>")
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
tlm("<Target Name> <Packet Name> <Item Name>")
tlm("<Target Name>", "<Packet Name>", "<Item Name>")
```

</TabItem>
</Tabs>

| Parameter   | Description                                                                                              |
| ----------- | -------------------------------------------------------------------------------------------------------- |
| Target Name | Name of the target of the telemetry item.                                                                |
| Packet Name | Name of the telemetry packet of the telemetry item.                                                      |
| Item Name   | Name of the telemetry item.                                                                              |
| type        | Named parameter specifying the type. RAW, CONVERTED (default) or FORMATTED (Ruby symbol, Python string). |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
value = tlm("INST HEALTH_STATUS COLLECTS")
value = tlm("INST", "HEALTH_STATUS", "COLLECTS")
value = tlm_raw("INST HEALTH_STATUS COLLECTS")
value = tlm_formatted("INST HEALTH_STATUS COLLECTS")
# Equivalent to tlm_raw
raw_value = tlm("INST HEALTH_STATUS COLLECTS", type='RAW')
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
value = tlm("INST HEALTH_STATUS COLLECTS")
value = tlm("INST", "HEALTH_STATUS", "COLLECTS")
value = tlm_raw("INST HEALTH_STATUS COLLECTS")
value = tlm_formatted("INST HEALTH_STATUS COLLECTS")
# Equivalent to tlm_raw
raw_value = tlm("INST HEALTH_STATUS COLLECTS", type: :RAW)
```

</TabItem>
</Tabs>

### get_tlm_buffer

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Returns a packet hash (similar to get_tlm) along with the raw packet buffer.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
buffer = get_tlm_buffer("<Target Name> <Packet Name>")['buffer']
buffer = get_tlm_buffer("<Target Name>", "<Packet Name>")['buffer']
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
buffer = get_tlm_buffer("<Target Name> <Packet Name>")['buffer']
buffer = get_tlm_buffer("<Target Name>", "<Packet Name>")['buffer']
```

</TabItem>
</Tabs>

| Parameter   | Description         |
| ----------- | ------------------- |
| Target Name | Name of the target. |
| Packet Name | Name of the packet. |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
packet = get_tlm_buffer("INST HEALTH_STATUS")
packet['buffer']
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
packet = get_tlm_buffer("INST HEALTH_STATUS")
packet['buffer']
```

</TabItem>
</Tabs>

### get_tlm_packet

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Returns the names, values, and limits states of all telemetry items in a specified packet. The value is returned as an array of arrays with each entry containing [item_name, item_value, limits_state].

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
get_tlm_packet("<Target Name> <Packet Name>", <type>)
get_tlm_packet("<Target Name>", "<Packet Name>", <type>)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
get_tlm_packet("<Target Name> <Packet Name>", <type>)
get_tlm_packet("<Target Name>", "<Packet Name>", <type>)
```

</TabItem>
</Tabs>

| Parameter   | Description                                                                                              |
| ----------- | -------------------------------------------------------------------------------------------------------- |
| Target Name | Name of the target.                                                                                      |
| Packet Name | Name of the packet.                                                                                      |
| type        | Named parameter specifying the type. RAW, CONVERTED (default) or FORMATTED (Ruby symbol, Python string). |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
names_values_and_limits_states = get_tlm_packet("INST HEALTH_STATUS", type='FORMATTED')
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
names_values_and_limits_states = get_tlm_packet("INST HEALTH_STATUS", type: :FORMATTED)
```

</TabItem>
</Tabs>

### get_tlm_available

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 6.7.0</span></span>

Returns the _actual_ items available based on the specified set of telemetry items. For example, if you request `INST__HEALTH_STATUS__CCSDSVER__FORMATTED` the method will return `INST__HEALTH_STATUS__CCSDSVER__RAW` for that item because it does not have formatting or conversions so only the RAW value is available. This _must_ be called before calling `get_tlm_values` when passing a `start_time` / `end_time` as it ensures a correct request of historical data.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
actual = get_tlm_available(<Items>)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
actual = get_tlm_available(<Items>)
```

</TabItem>
</Tabs>

| Parameter | Description                                                 |
| --------- | ----------------------------------------------------------- |
| Items     | Array of strings of the form ['TGT__PKT__ITEM__TYPE', ... ] |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
values = get_tlm_available(["INST__HEALTH_STATUS__CCSDSVER__FORMATTED", "INST__HEALTH_STATUS__TEMP1__FORMATTED"])
print(values) # ["INST__HEALTH_STATUS__CCSDSVER__RAW", "INST__HEALTH_STATUS__TEMP1__FORMATTED"]
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
actual = get_tlm_available(["INST__HEALTH_STATUS__CCSDSVER__FORMATTED", "INST__HEALTH_STATUS__TEMP1__FORMATTED"])
puts values # ["INST__HEALTH_STATUS__CCSDSVER__RAW", "INST__HEALTH_STATUS__TEMP1__FORMATTED"]
```

</TabItem>
</Tabs>

### get_tlm_values

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Returns the values and current limits state for a specified set of telemetry items. Items can be in any telemetry packet in the system. They can all be retrieved using the same value type or a specific value type can be specified for each item.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
values = get_tlm_values(<Items>, stale_time=30, cache_timeout=0.1, start_time=None, end_time=None)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
values = get_tlm_values(<Items>, stale_time: 30, cache_timeout: 0.1, start_time: nil, end_time: nil)
```

</TabItem>
</Tabs>

| Parameter     | Description                                                                                                                                                                                                                       |
| ------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| items         | Array of strings of the form ['TGT__PKT__ITEM__TYPE', ... ]. A `None` (Python) or `nil` (Ruby) entry, as returned by [get_tlm_available](#get_tlm_available) for an item that doesn't exist, returns `[None, None]` in its place. |
| stale_time    | Time in seconds from now that data will be marked stale. Default is 30.                                                                                                                                                           |
| cache_timeout | Time in seconds to cache the current value table lookup. Default is 0.1.                                                                                                                                                          |
| start_time    | Optional ISO 8601 time string, such as `"2026-12-03T00:00:00Z"`. If given, values are read from the time series database instead of the current value table.                                                                      |
| end_time      | Optional ISO 8601 time string. If not given, the last row recorded before `start_time` is returned. If given, rows from `start_time` up to, but not including, `end_time` are returned. See below for how rows are chosen.        |

The result has one `[value, limits_state]` pair for each requested item, in the same order as `items`. The limits state is the item's limits state, such as `GREEN` or `RED_LOW`, or `None` (`nil` in Ruby) if the item has no limits. If the packet was last received more than `stale_time` seconds ago, the limits state is `STALE`, even for an item without limits. An item in a packet that hasn't been received yet returns `[None, None]` (`[nil, nil]` in Ruby). A target or packet that doesn't exist raises an error. An item that doesn't exist in a packet returns `[None, None]` in a current value lookup, but raises an error with `start_time`. Check item names with [get_tlm_available](#get_tlm_available) if you aren't sure of them.

With `start_time`, pass the items through [get_tlm_available](#get_tlm_available) first. It replaces each value type with one the time series database has, and adds `__LIMITS` to items that have limits. A value type the item doesn't have, such as `CONVERTED` for an item without a conversion, raises a time series database error such as `Invalid column`. The time series database returns a limits state only for items that end in `__LIMITS`. Without `end_time`, the result has the same shape as a current value lookup. With `end_time`, the result is a list of rows, each a list of `[value, limits_state]` pairs; if the range holds only one row, that row is returned on its own. If the time series database has no data for the query, the result is empty: `{}` in Python and Ruby.

In a range lookup, the packet of the first item sets the rows: there is one row each time that packet was received in the range. Every other item shows its latest value at or before that row's time, which can be from before `start_time`. Changes to other packets between those times don't add rows.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
values = get_tlm_values(["INST__HEALTH_STATUS__TEMP1__CONVERTED", "INST__HEALTH_STATUS__TEMP2__RAW"])
print(values) # [[-100.0, 'RED_LOW'], [0, None]] (TEMP1 is -100.0 and RED_LOW, TEMP2 is 0 with no limits state)

# Last value recorded before a time, read from the time series database
items = get_tlm_available(["INST__HEALTH_STATUS__TEMP1__CONVERTED"]) # ['INST__HEALTH_STATUS__TEMP1__CONVERTED__LIMITS']
values = get_tlm_values(items, start_time="2026-12-03T00:00:00Z")
if values:
    print(values) # [[-100.0, 'RED_LOW']]
else:
    print("No data recorded before that time")
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
values = get_tlm_values(["INST__HEALTH_STATUS__TEMP1__CONVERTED", "INST__HEALTH_STATUS__TEMP2__RAW"])
puts values.inspect # [[-100.0, :RED_LOW], [0, nil]] (TEMP1 is -100.0 and RED_LOW, TEMP2 is 0 with no limits state)

# Last value recorded before a time, read from the time series database
items = get_tlm_available(["INST__HEALTH_STATUS__TEMP1__CONVERTED"]) # ["INST__HEALTH_STATUS__TEMP1__CONVERTED__LIMITS"]
values = get_tlm_values(items, start_time: "2026-12-03T00:00:00Z")
if values.empty?
  puts "No data recorded before that time"
else
  puts values.inspect # [[-100.0, "RED_LOW"]]
end
```

</TabItem>
</Tabs>

### get_all_tlm

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.13.0</span></span>

Returns an array of all target packet hashes. Previously `get_all_telemetry`.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
get_all_tlm("<Target Name>")
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
get_all_tlm("<Target Name>")
```

</TabItem>
</Tabs>

| Parameter   | Description         |
| ----------- | ------------------- |
| Target Name | Name of the target. |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
packets = get_all_tlm("INST")
print(packets)
#[{"target_name"=>"INST",
#  "packet_name"=>"ADCS",
#  "endianness"=>"BIG_ENDIAN",
#  "description"=>"Position and attitude data",
#  "items"=>
#   [{"name"=>"CCSDSVER",
#     "bit_offset"=>0,
#     "bit_size"=>3,
#     ...
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
packets = get_all_tlm("INST")
puts packets
#[{"target_name"=>"INST",
#  "packet_name"=>"ADCS",
#  "endianness"=>"BIG_ENDIAN",
#  "description"=>"Position and attitude data",
#  "items"=>
#   [{"name"=>"CCSDSVER",
#     "bit_offset"=>0,
#     "bit_size"=>3,
#     ...
```

</TabItem>
</Tabs>

### get_all_tlm_names

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.13.0</span></span>

Returns an array of all target packet names. Previously `get_all_telemetry_names`.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
get_all_tlm_names("<Target Name>")
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
get_all_tlm_names("<Target Name>")
```

</TabItem>
</Tabs>

| Parameter   | Description        |
| ----------- | ------------------ |
| Target Name | Name of the target |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
get_all_tlm_names("INST")  # => ["ADCS", "HEALTH_STATUS", ...]
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
get_all_tlm_names("INST")  # => ["ADCS", "HEALTH_STATUS", ...]
```

</TabItem>
</Tabs>

### get_all_tlm_item_names

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 6.3.0</span></span>

Returns all the item names for every packet in a target

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
get_all_tlm_item_names("<Target Name>")
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
get_all_tlm_item_names("<Target Name>")
```

</TabItem>
</Tabs>

| Parameter   | Description        |
| ----------- | ------------------ |
| Target Name | Name of the target |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
get_all_tlm_item_names("INST")  # => ["ARY", "ARY2", "ASCIICMD", "ATTPROGRESS", ...]
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
get_all_tlm_item_names("INST")  # => ["ARY", "ARY2", "ASCIICMD", "ATTPROGRESS", ...]
```

</TabItem>
</Tabs>

### get_tlm

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.13.0</span></span>

Returns a packet definition hash (for data, use [tlm](#tlm-tlm_raw-tlm_formatted), [get_tlm_values](#get_tlm_values), or [get_tlm_buffer](#get_tlm_buffer)). Previously `get_telemetry`.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
get_tlm("<Target Name> <Packet Name>")
get_tlm("<Target Name>", "<Packet Name>")
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
get_tlm("<Target Name> <Packet Name>")
get_tlm("<Target Name>", "<Packet Name>")
```

</TabItem>
</Tabs>

| Parameter   | Description         |
| ----------- | ------------------- |
| Target Name | Name of the target. |
| Packet Name | Name of the packet. |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
packet = get_tlm("INST HEALTH_STATUS")
print(packet)
#{"target_name"=>"INST",
# "packet_name"=>"HEALTH_STATUS",
# "endianness"=>"BIG_ENDIAN",
# "description"=>"Health and status from the instrument",
# "processors"=>
#  [{"name"=>"TEMP1STAT",
#    "class"=>"OpenC3::StatisticsProcessor",
#    "params"=>["TEMP1", 100, "CONVERTED"]},
#   {"name"=>"TEMP1WATER",
#    "class"=>"OpenC3::WatermarkProcessor",
#    "params"=>["TEMP1", "CONVERTED"]}],
# "items"=>
#  [{"name"=>"CCSDSVER",
#    "bit_offset"=>0,
#    "bit_size"=>3,
#    ...
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
packet = get_tlm("INST HEALTH_STATUS")
puts packet
#{"target_name"=>"INST",
# "packet_name"=>"HEALTH_STATUS",
# "endianness"=>"BIG_ENDIAN",
# "description"=>"Health and status from the instrument",
# "processors"=>
#  [{"name"=>"TEMP1STAT",
#    "class"=>"OpenC3::StatisticsProcessor",
#    "params"=>["TEMP1", 100, "CONVERTED"]},
#   {"name"=>"TEMP1WATER",
#    "class"=>"OpenC3::WatermarkProcessor",
#    "params"=>["TEMP1", "CONVERTED"]}],
# "items"=>
#  [{"name"=>"CCSDSVER",
#    "bit_offset"=>0,
#    "bit_size"=>3,
#    ...
```

</TabItem>
</Tabs>

### get_item

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Returns an item hash.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
get_item("<Target Name> <Packet Name> <Item Name>")
get_item("<Target Name>", "<Packet Name>", "<Item Name>")
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
get_item("<Target Name> <Packet Name> <Item Name>")
get_item("<Target Name>", "<Packet Name>", "<Item Name>")
```

</TabItem>
</Tabs>

| Parameter   | Description         |
| ----------- | ------------------- |
| Target Name | Name of the target. |
| Packet Name | Name of the packet. |
| Item Name   | Name of the item.   |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
item = get_item("INST HEALTH_STATUS CCSDSVER")
print(item)
#{"name"=>"CCSDSVER",
# "bit_offset"=>0,
# "bit_size"=>3,
# "data_type"=>"UINT",
# "description"=>"CCSDS packet version number (See CCSDS 133.0-B-1)",
# "endianness"=>"BIG_ENDIAN",
# "required"=>false,
# "overflow"=>"ERROR"}
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
item = get_item("INST HEALTH_STATUS CCSDSVER")
puts item
#{"name"=>"CCSDSVER",
# "bit_offset"=>0,
# "bit_size"=>3,
# "data_type"=>"UINT",
# "description"=>"CCSDS packet version number (See CCSDS 133.0-B-1)",
# "endianness"=>"BIG_ENDIAN",
# "required"=>false,
# "overflow"=>"ERROR"}
```

</TabItem>
</Tabs>

### get_tlm_cnt

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Returns the number of times a specified telemetry packet has been received.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
get_tlm_cnt("<Target Name> <Packet Name>")
get_tlm_cnt("<Target Name>", "<Packet Name>")
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
get_tlm_cnt("<Target Name> <Packet Name>")
get_tlm_cnt("<Target Name>", "<Packet Name>")
```

</TabItem>
</Tabs>

| Parameter   | Description                   |
| ----------- | ----------------------------- |
| Target Name | Name of the target.           |
| Packet Name | Name of the telemetry packet. |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
tlm_cnt = get_tlm_cnt("INST HEALTH_STATUS") # Number of times the INST HEALTH_STATUS telemetry packet has been received.
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
tlm_cnt = get_tlm_cnt("INST HEALTH_STATUS") # Number of times the INST HEALTH_STATUS telemetry packet has been received.
```

</TabItem>
</Tabs>

### set_tlm

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Sets a telemetry item value in the Command and Telemetry Server. This value will be overwritten if a new packet is received from an interface. For that reason this method is most useful if interfaces are disconnected or for testing via the Script Runner disconnect mode. Manually setting telemetry values allows for the execution of many logical paths in scripts.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
set_tlm("<Target> <Packet> <Item> = <Value>", <type>)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
set_tlm("<Target> <Packet> <Item> = <Value>", <type>)
```

</TabItem>
</Tabs>

| Parameter | Description                                                                   |
| --------- | ----------------------------------------------------------------------------- |
| Target    | Target name                                                                   |
| Packet    | Packet name                                                                   |
| Item      | Item name                                                                     |
| Value     | Value to set                                                                  |
| type      | Value type RAW, CONVERTED (default) or FORMATTED (Ruby symbol, Python string) |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
set_tlm("INST HEALTH_STATUS COLLECTS = 5") # type is CONVERTED by default
check("INST HEALTH_STATUS COLLECTS == 5")
set_tlm("INST HEALTH_STATUS COLLECTS = 10", type='RAW')
check("INST HEALTH_STATUS COLLECTS == 10", type='RAW')
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
set_tlm("INST HEALTH_STATUS COLLECTS = 5") # type is :CONVERTED by default
check("INST HEALTH_STATUS COLLECTS == 5")
set_tlm("INST HEALTH_STATUS COLLECTS = 10", type: :RAW)
check("INST HEALTH_STATUS COLLECTS == 10", type: :RAW)
```

</TabItem>
</Tabs>

### inject_tlm

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Injects a packet into the system as if it was received from an interface. A target's LIMITS_GROUP packet is computed by COSMOS and can't be injected.

When the item hash includes an item with a `VARIABLE_BIT_SIZE`, its length item is set automatically from the item's value. A value for that length item in the hash is ignored.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
inject_tlm("<target_name>", "<packet_name>", <item_hash>, type=<type>, stored=<stored>)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
inject_tlm("<target_name>", "<packet_name>", <item_hash>, type: <type>, stored: <stored>)
```

</TabItem>
</Tabs>

| Parameter                                                      | Description                                                                                                                                                        |
| -------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| Target                                                         | Target name                                                                                                                                                        |
| Packet                                                         | Packet name                                                                                                                                                        |
| Item Hash                                                      | Hash of item name/value for each item. If an item is not specified in the hash, the current value table value will be used. Optional parameter, defaults to nil.   |
| type                                                           | Type of values in the item hash, RAW, CONVERTED (default) or FORMATTED (Ruby symbol, Python string)                                                                |
| stored <span class="badge badge--secondary">Since 7.1.0</span> | Whether the packet should be marked as stored (default false). Stored packets are written to the telemetry stream but do not update the current value table (CVT). |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
inject_tlm("INST", "PARAMS", {'VALUE1': 5.0, 'VALUE2': 7.0})
inject_tlm("INST", "PARAMS", {'VALUE1': 5.0, 'VALUE2': 7.0}, stored=True)
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
inject_tlm("INST", "PARAMS", {'VALUE1' => 5.0, 'VALUE2' => 7.0})
inject_tlm("INST", "PARAMS", {'VALUE1' => 5.0, 'VALUE2' => 7.0}, stored: true)
```

</TabItem>
</Tabs>

### override_tlm

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Sets the converted value for a telmetry point in the Command and Telemetry Server. This value will be maintained even if a new packet is received on the interface unless the override is canceled with the normalize_tlm method.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
override_tlm("<Target> <Packet> <Item> = <Value>", <type>)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
override_tlm("<Target> <Packet> <Item> = <Value>", <type>)
```

</TabItem>
</Tabs>

| Parameter | Description                                                                               |
| --------- | ----------------------------------------------------------------------------------------- |
| Target    | Target name                                                                               |
| Packet    | Packet name                                                                               |
| Item      | Item name                                                                                 |
| Value     | Value to set                                                                              |
| type      | Type to override, ALL (default), RAW, CONVERTED or FORMATTED (Ruby symbol, Python string) |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
override_tlm("INST HEALTH_STATUS TEMP1 = 5") # All requests for TEMP1 return 5
override_tlm("INST HEALTH_STATUS TEMP2 = 0", type='RAW') # Only RAW tlm set to 0
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
override_tlm("INST HEALTH_STATUS TEMP1 = 5") # All requests for TEMP1 return 5
override_tlm("INST HEALTH_STATUS TEMP2 = 0", type: :RAW) # Only RAW tlm set to 0
```

</TabItem>
</Tabs>

### normalize_tlm

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Clears the override of a telmetry point in the Command and Telemetry Server.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
normalize_tlm("<Target> <Packet> <Item>", <type>)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
normalize_tlm("<Target> <Packet> <Item>", <type>)
```

</TabItem>
</Tabs>

| Parameter | Description                                                                                |
| --------- | ------------------------------------------------------------------------------------------ |
| Target    | Target name                                                                                |
| Packet    | Packet name                                                                                |
| Item      | Item name                                                                                  |
| type      | Type to normalize, ALL (default), RAW, CONVERTED or FORMATTED (Ruby symbol, Python string) |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
normalize_tlm("INST HEALTH_STATUS TEMP1") # clear all overrides
normalize_tlm("INST HEALTH_STATUS TEMP1", type='RAW') # clear only the RAW override
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
normalize_tlm("INST HEALTH_STATUS TEMP1") # clear all overrides
normalize_tlm("INST HEALTH_STATUS TEMP1", type: :RAW) # clear only the RAW override
```

</TabItem>
</Tabs>

### get_overrides

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.4.2</span></span>

Returns an array of the the currently overridden values set by override_tlm. NOTE: This returns all the value types that are overridden which by default is all 4 values types when using override_tlm.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
get_overrides()
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
get_overrides()
```

</TabItem>
</Tabs>

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
override_tlm("INST HEALTH_STATUS TEMP1 = 5")
print(get_overrides()) # =>
# [ {'target_name': 'INST', 'packet_name': 'HEALTH_STATUS', 'item_name': 'TEMP1', 'value_type': 'RAW', 'value': 5},
#   {'target_name': 'INST', 'packet_name': 'HEALTH_STATUS', 'item_name': 'TEMP1', 'value_type': 'CONVERTED', 'value': 5},
#   {'target_name': 'INST', 'packet_name': 'HEALTH_STATUS', 'item_name': 'TEMP1', 'value_type': 'FORMATTED', 'value': '5'} ]
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
override_tlm("INST HEALTH_STATUS TEMP1 = 5")
puts get_overrides() # =>
# [ {"target_name"=>"INST", "packet_name"=>"HEALTH_STATUS", "item_name"=>"TEMP1", "value_type"=>"RAW", "value"=>5}
#   {"target_name"=>"INST", "packet_name"=>"HEALTH_STATUS", "item_name"=>"TEMP1", "value_type"=>"CONVERTED", "value"=>5}
#   {"target_name"=>"INST", "packet_name"=>"HEALTH_STATUS", "item_name"=>"TEMP1", "value_type"=>"FORMATTED", "value"=>"5"} ]
```

</TabItem>
</Tabs>

## Packet Data Subscriptions

APIs for subscribing to specific packets of data. This provides an interface to ensure that each telemetry packet is received and handled rather than relying on polling where some data may be missed.

### subscribe_packets

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Gets the current Redis stream offsets (IDs) for the given packets. These offsets are used to collect packet data from this point in time by passing them to `get_packets`.

This method is called `subscribe_packets` for historical reasons; no actual subscription is created, thus there is no need to unsubscribe.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
subscribe_packets(packets)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
subscribe_packets(packets)
```

</TabItem>
</Tabs>

| Parameter | Description                                                                         |
| --------- | ----------------------------------------------------------------------------------- |
| packets   | Nested array of target name/packet name pairs that the user wishes to subscribe to. |

Returns a unique id string which should be passed to [get_packets](#get_packets) to retrieve the subscribed data. Treat the id as opaque: pass it to `get_packets` unchanged rather than building or editing it.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
id = subscribe_packets([['INST', 'HEALTH_STATUS'], ['INST', 'ADCS']])
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
id = subscribe_packets([['INST', 'HEALTH_STATUS'], ['INST', 'ADCS']])
```

</TabItem>
</Tabs>

### get_packets

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Streams packet data from a previous subscription. Returns an updated id and an array of packet hashes/dictionaries. The updated id should be passed to the next call to `get_packets` to continue streaming. Packets which were subscribed to with a [role](#ontology_role) also have a `role_name` and a `role_packet_name`.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
id, packets = get_packets(id, block=None, count=1000)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
id, packets = get_packets(id, block: nil, count: 1000)
```

</TabItem>
</Tabs>

| Parameter | Description                                                                                             |
| --------- | ------------------------------------------------------------------------------------------------------- |
| id        | Unique id returned by subscribe_packets or the previous call to get_packets                             |
| block     | Number of seconds to block while waiting for packets from ANY stream, default nil / None (do not block) |
| count     | Maximum number of packets to return from EACH packet stream                                             |

:::note[Packet Ordering]
Packets returned by `get_packets` are ordered within each subscribed packet stream (target/packet pair) but are NOT interleaved by time across streams. Packets from one stream are appended to the returned array, then packets from the next stream, and so on. If you require strict chronological order across packets from different streams, sort the returned array by the `time` (or `received_time`) field. Note that sorting only orders the current batch — packets across separate `get_packets` calls may still arrive out of order relative to each other, so subscribers needing global ordering must buffer and merge across calls.

```python
id, packets = get_packets(id)
packets.sort(key=lambda p: int(p['time']))
```

```ruby
id, packets = get_packets(id)
packets.sort_by! { |p| p['time'].to_i }
```

:::

:::warning[Call get_packets at least once a minute]
COSMOS only keeps recent packets for `get_packets`. The TSDB microservice removes packets older than 60 seconds once a minute, so packets are kept for 60 to 120 seconds. Without TSDB, packets older than about `OPENC3_STREAM_MAX_AGE_SECONDS` (default 600, and values below 120 are raised to 120) are removed when the next packet is written to the same stream, so an idle stream can keep older packets. Packets removed before your next call are never returned.

Each call also returns at most `count` packets (default 1000) from each stream. If a packet arrives faster than `count` packets per call, unread packets pile up until they're removed. At 20 packets per second, for example, 1,200 arrive each minute, so call more often or pass a larger `count`. When that happens COSMOS usually logs a warning in the Log Messages such as `get_packets may have missed 12 INST HEALTH_STATUS packets that were removed from the stream before they were read`.

The warning is logged by the `get_packets` call that reads the first packet after the missing ones, so it waits for the next packet to arrive. It isn't logged when the packet's received count was reset. If the stream was empty when you subscribed, or the id came from an earlier COSMOS version, it also isn't logged until `get_packets` has returned a packet from that stream. A target with more than one interface can also raise the warning when no packets were missed, so it says the packets may have been missed.
:::

Returns a two element array containing the updated id and an array of packet hashes/dictionaries. Each packet hash/dictionary contains the following keys:

**Metadata keys:**

| Key            | Type    | Description                                                          |
| -------------- | ------- | -------------------------------------------------------------------- |
| target_name    | String  | Target name, e.g. "INST"                                             |
| packet_name    | String  | Packet name, e.g. "HEALTH_STATUS"                                    |
| time           | Integer | Packet time as nanoseconds since the Unix epoch                      |
| received_time  | Integer | Time the packet was received as nanoseconds since the Unix epoch     |
| received_count | Integer | Running count of packets received                                    |
| stored         | String  | "true" or "false" indicating if the packet was stored (not realtime) |

**Telemetry item keys:**

Each telemetry item in the packet is included with up to four keys using the item name with different suffixes:

| Key            | Description                                                                      |
| -------------- | -------------------------------------------------------------------------------- |
| ITEM_NAME      | Raw value of the telemetry item                                                  |
| ITEM_NAME\_\_C | Converted value (present if the item has states or a read conversion)            |
| ITEM_NAME\_\_F | Formatted value (present if the item has a format string or units)               |
| ITEM_NAME\_\_L | Limits state, e.g. "GREEN", "YELLOW", "RED" (present if the item has limits set) |

For example, if the HEALTH_STATUS packet has a TEMP1 item with a conversion and limits, the packet hash/dictionary would contain `TEMP1` (raw), `TEMP1__C` (converted), `TEMP1__F` (formatted), and `TEMP1__L` (limits state).

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
id = subscribe_packets([['INST', 'HEALTH_STATUS'], ['INST', 'ADCS']])
wait(0.1)
id, packets = get_packets(id)
for packet in packets:
    print(f"{packet['PACKET_TIMESECONDS']}: {packet['target_name']} {packet['packet_name']}")

# Reuse ID from last call, allow for 1s wait, only get 1 packet
id, packets = get_packets(id, block=1000, count=1)
for packet in packets:
    print(f"{packet['PACKET_TIMESECONDS']}: {packet['target_name']} {packet['packet_name']}")
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
id = subscribe_packets([['INST', 'HEALTH_STATUS'], ['INST', 'ADCS']])
wait 0.1
id, packets = get_packets(id)
packets.each do |packet|
  puts "#{packet['PACKET_TIMESECONDS']}: #{packet['target_name']} #{packet['packet_name']}"
end
# Reuse ID from last call, allow for 1s wait, only get 1 packet
id, packets = get_packets(id, block: 1000, count: 1)
packets.each do |packet|
  puts "#{packet['PACKET_TIMESECONDS']}: #{packet['target_name']} #{packet['packet_name']}"
end
```

</TabItem>
</Tabs>

### get_tlm_cnt

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Get the receive count for a telemetry packet

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
get_tlm_cnt("<Target> <Packet>")
get_tlm_cnt("<Target>", "<Packet>")
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
get_tlm_cnt("<Target> <Packet>")
get_tlm_cnt("<Target>", "<Packet>")
```

</TabItem>
</Tabs>

| Parameter | Description |
| --------- | ----------- |
| Target    | Target name |
| Packet    | Packet name |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
get_tlm_cnt("INST HEALTH_STATUS")  # => 10
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
get_tlm_cnt("INST HEALTH_STATUS")  # => 10
```

</TabItem>
</Tabs>

### get_tlm_cnts

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Get the receive counts for an array of telemetry packets

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
get_tlm_cnts([["<Target>", "<Packet>"], ["<Target>", "<Packet>"]])
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
get_tlm_cnts([["<Target>", "<Packet>"], ["<Target>", "<Packet>"]])
```

</TabItem>
</Tabs>

| Parameter | Description |
| --------- | ----------- |
| Target    | Target name |
| Packet    | Packet name |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
get_tlm_cnts([["INST", "ADCS"], ["INST", "HEALTH_STATUS"]])  # => [100, 10]
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
get_tlm_cnts([["INST", "ADCS"], ["INST", "HEALTH_STATUS"]])  # => [100, 10]
```

</TabItem>
</Tabs>

### get_packet_derived_items

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Get the list of derived telemetry items for a packet

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
get_packet_derived_items("<Target> <Packet>")
get_packet_derived_items("<Target>", "<Packet>")
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
get_packet_derived_items("<Target> <Packet>")
get_packet_derived_items("<Target>", "<Packet>")
```

</TabItem>
</Tabs>

| Parameter | Description |
| --------- | ----------- |
| Target    | Target name |
| Packet    | Packet name |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
get_packet_derived_items("INST HEALTH_STATUS")  # => ['PACKET_TIMESECONDS', 'PACKET_TIMEFORMATTED', ...]
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
get_packet_derived_items("INST HEALTH_STATUS")  # => ['PACKET_TIMESECONDS', 'PACKET_TIMEFORMATTED', ...]
```

</TabItem>
</Tabs>

## Delays

These methods allow the user to pause the script to wait for telemetry to change or for an amount of time to pass.

### wait

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Pauses the script for a configurable amount of time (minimum 10ms) or until a converted telemetry item meets given criteria. It supports three different syntaxes as shown. If no parameters are given then an infinite wait occurs until the user presses Go. Note that on a timeout, wait does not stop the script, usually wait_check is a better choice.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
elapsed = wait() # => Returns the actual time waited as float
elapsed = wait(<Time>) # => Returns the actual time waited as float
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
elapsed = wait() # => Returns the actual time waited as float
elapsed = wait(<Time>) # => Returns the actual time waited as float
```

</TabItem>
</Tabs>

| Parameter | Description                   |
| --------- | ----------------------------- |
| Time      | Time in Seconds to delay for. |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
# Returns True or False based on the whether the expression is True or False
success = wait(
  "<Target Name> <Packet Name> <Item Name> <Comparison>",
  <Timeout>,
  <Polling Rate (optional)>,
  type="CONVERTED",
  quiet=False
) # => True / False
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
# Returns true or false based on the whether the expression is true or false
success = wait(
  "<Target Name> <Packet Name> <Item Name> <Comparison>",
  <Timeout>,
  <Polling Rate (optional)>,
  type: :CONVERTED,
  quiet: false
) # => true / false
```

</TabItem>
</Tabs>

| Parameter    | Description                                                                                                    |
| ------------ | -------------------------------------------------------------------------------------------------------------- |
| Target Name  | Name of the target of the telemetry item.                                                                      |
| Packet Name  | Name of the telemetry packet of the telemetry item.                                                            |
| Item Name    | Name of the telemetry item.                                                                                    |
| Comparison   | A comparison to perform against the telemetry item.                                                            |
| Timeout      | Timeout in seconds. Script will proceed if the wait statement times out waiting for the comparison to be true. |
| Polling Rate | How often the comparison is evaluated in seconds. Defaults to 0.25 if not specified.                           |
| type         | Named parameter specifying the type. RAW, CONVERTED (default) or FORMATTED (Ruby symbol, Python string).       |
| quiet        | Named parameter indicating whether to log the result. Defaults to false which means log the wait.              |

:::note[Supported Comparisons]
A comparison is a single operator followed by a literal value. The supported operators are
`==`, `!=`, `>`, `>=`, `<`, `<=` and `in`. `in` requires a list operand, e.g. `in [1, 2, 3]`,
whose elements follow the same rules as any other value, e.g. `in ['ON', 'OFF']`.
Python also accepts a tuple or set, e.g. `in (1, 2)`.
Compound expressions, e.g. `TIMEUS & 0x0001 == 0x0000`, are not supported - use
[wait_expression](#wait_expression) instead.
:::

:::note[String Comparisons]
String values which are not state names must be quoted (e.g., `== 'NORMAL'`). State names are matched ignoring case for CONVERTED and FORMATTED values, so `== 'On'` and `in ['on', 'off']` match the ON and OFF states. A state name which is a single word of letters, digits and underscores that does not start with a digit may be unquoted, including inside a list (e.g., `== ON` or `in [On, Off]`). Any other state name must be quoted (e.g., `== 'NOT CONNECTED'`). An unquoted word which is not a state name of the item is rejected, e.g. `== OFFLINE` fails with `Unknown state name OFFLINE. Did you mean 'OFFLINE' as a string?`. Note that `true`, `false` and `nil` (Ruby), `True`, `False` and `None` (Python), and `INF`, `INFINITY` and `NAN` in any case (both languages) are literals rather than state names, so quote a state with one of these names. Strings which are not state names are compared exactly. Quoted values follow the string literal rules of the script language, so escape sequences are processed in Ruby double-quoted strings and in all Python strings. The Ruby control and meta escapes `\c`, `\C-` and `\M-` are rejected rather than silently changed, as is string interpolation (Ruby `"#{...}"`, Python f-strings) because the comparison is not evaluated as code. Interpolate in the script itself instead: Ruby `wait("INST HEALTH_STATUS TYPE == '#{expected}'", 10)` or Python `wait(f"INST HEALTH_STATUS TYPE == '{expected}'", 10)`.
:::

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
elapsed = wait()
elapsed = wait(5)
success = wait("INST HEALTH_STATUS COLLECTS == 3", 10)
success = wait("INST HEALTH_STATUS TYPE == 'NORMAL'", 10)  # Strings must be quoted
success = wait("INST HEALTH_STATUS COLLECTS == 3", 10, type='RAW', quiet=True)
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
elapsed = wait
elapsed = wait 5
success = wait("INST HEALTH_STATUS COLLECTS == 3", 10)
success = wait("INST HEALTH_STATUS TYPE == 'NORMAL'", 10)  # Strings must be quoted
success = wait("INST HEALTH_STATUS COLLECTS == 3", 10, type: :RAW, quiet: true)
```

</TabItem>
</Tabs>

### wait_tolerance

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Pauses the script for a configurable amount of time or until a converted telemetry item meets equals an expected value within a tolerance. Note that on a timeout, wait_tolerance does not stop the script, usually wait_check_tolerance is a better choice.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
# Returns True or False based on the whether the expression is true or false
success = wait_tolerance(
  "<Target Name> <Packet Name> <Item Name>",  # Can also be given as individual parameters
  <Expected Value>,
  <Tolerance>,
  <Timeout>,
  <Polling Rate (optional)>,
  type="CONVERTED",
  quiet=False
) # => True / False
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
# Returns true or false based on the whether the expression is true or false
success = wait_tolerance(
  "<Target Name> <Packet Name> <Item Name>", # Can also be given as individual parameters
  <Expected Value>,
  <Tolerance>,
  <Timeout>,
  <Polling Rate (optional)>,
  type: :CONVERTED,
  quiet: false
) # => true / false
```

</TabItem>
</Tabs>

| Parameter      | Description                                                                                                    |
| -------------- | -------------------------------------------------------------------------------------------------------------- |
| Target Name    | Name of the target of the telemetry item.                                                                      |
| Packet Name    | Name of the telemetry packet of the telemetry item.                                                            |
| Item Name      | Name of the telemetry item.                                                                                    |
| Expected Value | Expected value of the telemetry item.                                                                          |
| Tolerance      | ± Tolerance on the expected value.                                                                             |
| Timeout        | Timeout in seconds. Script will proceed if the wait statement times out waiting for the comparison to be true. |
| Polling Rate   | How often the comparison is evaluated in seconds. Defaults to 0.25 if not specified.                           |
| type           | Named parameter specifying the type. RAW, CONVERTED (default) or FORMATTED (Ruby symbol, Python string).       |
| quiet          | Named parameter indicating whether to log the result. Defaults to false which means log the wait.              |

Ruby Examples:

```ruby
success = wait_tolerance("INST HEALTH_STATUS COLLECTS", 10.0, 5.0, 10)
success = wait_tolerance("INST HEALTH_STATUS COLLECTS", 10.0, 5.0, 10, type: :RAW, quiet: true)
```

Python Examples:

```python
success = wait_tolerance("INST HEALTH_STATUS COLLECTS", 10.0, 5.0, 10)
success = wait_tolerance("INST HEALTH_STATUS COLLECTS", 10.0, 5.0, 10, type='RAW', quiet=True)
```

### wait_expression

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Pauses the script until an expression is evaluated to be true or a timeout occurs. If a timeout occurs the script will continue. This method can be used to perform more complicated comparisons than using wait as shown in the example. Note that on a timeout, wait_expression does not stop the script, usually [wait_check_expression](#wait_check_expression) is a better choice.

:::note[String Comparisons]
The expression is evaluated as Ruby or Python code, so string and state values must be quoted (e.g., `== 'CONNECTED'`) and are compared exactly. Unlike [wait](#wait), state names are not matched ignoring case and can not be unquoted. An unquoted value is evaluated as a constant and fails with `Uninitialized constant CONNECTED. Did you mean 'CONNECTED' as a string?`.
:::

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
# Return True or False based on the expression evaluation
wait_expression(
    exp_to_eval,
    timeout,
    polling_rate=DEFAULT_TLM_POLLING_RATE,
    globals=None,
    locals=None,
    quiet=False,
) # => True / False
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
# Return true or false based the expression evaluation
wait_expression(
  exp_to_eval,
  timeout,
  polling_rate = DEFAULT_TLM_POLLING_RATE,
  context = nil,
  quiet: false
) # => true / false
```

</TabItem>
</Tabs>

| Parameter             | Description                                                                                                                   |
| --------------------- | ----------------------------------------------------------------------------------------------------------------------------- |
| expression            | An expression to evaluate.                                                                                                    |
| timeout               | Timeout in seconds. Script will proceed if the wait statement times out waiting for the comparison to be true.                |
| polling_rate          | How often the comparison is evaluated in seconds. Defaults to 0.25 if not specified.                                          |
| context (ruby only)   | The context to call eval with. Defaults to nil. Context in Ruby is typically binding() and is usually not needed.             |
| globals (python only) | The globals to call eval with. Defaults to None. Note that to use COSMOS APIs like tlm() you must pass globals().             |
| locals (python only)  | The locals to call eval with. Defaults to None. Note that if you're using local variables in a method you must pass locals(). |
| quiet                 | Whether to log the result. Defaults to false which means log the wait.                                                        |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
def check(value):
    # Here we using both tlm() and a local 'value' so we need to pass globals() and locals()
    return wait_expression("tlm('INST HEALTH_STATUS COLLECTS') > value", 5, 0.25, globals(), locals(), quiet=True)
success = check(5)
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
success = wait_expression("tlm('INST HEALTH_STATUS COLLECTS') > 5 and tlm('INST HEALTH_STATUS TEMP1') > 25.0", 10, 0.25, nil, quiet: true)
```

</TabItem>
</Tabs>

### wait_packet

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Pauses the script until a certain number of packets have been received. If a timeout occurs the script will continue. Note that on a timeout, wait_packet does not stop the script, usually wait_check_packet is a better choice.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
# Returns True or False based on the whether the packet was received
success = wait_packet(
  "<Target>",
  "<Packet>",
  <Num Packets>,
  <Timeout>,
  <Polling Rate (optional)>,
  quiet=False
) # => True / False
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
# Returns true or false based on the whether the packet was received
success = wait_packet(
  "<Target>",
  "<Packet>",
  <Num Packets>,
  <Timeout>,
  <Polling Rate (optional)>,
  quiet: false
) # => true / false
```

</TabItem>
</Tabs>

| Parameter    | Description                                                                                       |
| ------------ | ------------------------------------------------------------------------------------------------- |
| Target       | The target name                                                                                   |
| Packet       | The packet name                                                                                   |
| Num Packets  | The number of packets to receive                                                                  |
| Timeout      | Timeout in seconds.                                                                               |
| Polling Rate | How often the comparison is evaluated in seconds. Defaults to 0.25 if not specified.              |
| quiet        | Named parameter indicating whether to log the result. Defaults to false which means log the wait. |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
success = wait_packet('INST', 'HEALTH_STATUS', 5, 10) # Wait for 5 INST HEALTH_STATUS packets over 10s
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
success = wait_packet('INST', 'HEALTH_STATUS', 5, 10) # Wait for 5 INST HEALTH_STATUS packets over 10s
```

</TabItem>
</Tabs>

### wait_check

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Combines the wait and check keywords into one. This pauses the script until the converted value of a telemetry item meets given criteria or times out. On a timeout the script stops.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
# Returns the amount of time elapsed waiting for the expression
elapsed = wait_check(
  "<Target Name> <Packet Name> <Item Name> <Comparison>",
  <Timeout>,
  <Polling Rate (optional)>,
  type="CONVERTED"
) # => float
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
# Returns the amount of time elapsed waiting for the expression
elapsed = wait_check(
  "<Target Name> <Packet Name> <Item Name> <Comparison>",
  <Timeout>,
  <Polling Rate (optional)>,
  type: :CONVERTED
) # => float
```

</TabItem>
</Tabs>

| Parameter    | Description                                                                                                 |
| ------------ | ----------------------------------------------------------------------------------------------------------- |
| Target Name  | Name of the target of the telemetry item.                                                                   |
| Packet Name  | Name of the telemetry packet of the telemetry item.                                                         |
| Item Name    | Name of the telemetry item.                                                                                 |
| Comparison   | A comparison to perform against the telemetry item.                                                         |
| Timeout      | Timeout in seconds. Script will stop if the wait statement times out waiting for the comparison to be true. |
| Polling Rate | How often the comparison is evaluated in seconds. Defaults to 0.25 if not specified.                        |
| type         | Named parameter specifying the type. RAW, CONVERTED (default) or FORMATTED (Ruby symbol, Python string).    |

:::note[Supported Comparisons]
A comparison is a single operator followed by a literal value. The supported operators are
`==`, `!=`, `>`, `>=`, `<`, `<=` and `in`. `in` requires a list operand, e.g. `in [1, 2, 3]`,
whose elements follow the same rules as any other value, e.g. `in ['ON', 'OFF']`.
Python also accepts a tuple or set, e.g. `in (1, 2)`.
Compound expressions, e.g. `TIMEUS & 0x0001 == 0x0000`, are not supported - use
[wait_check_expression](#wait_check_expression) instead.
:::

:::note[String Comparisons]
String values which are not state names must be quoted (e.g., `== 'NORMAL'`). State names are matched ignoring case for CONVERTED and FORMATTED values, so `== 'On'` and `in ['on', 'off']` match the ON and OFF states. A state name which is a single word of letters, digits and underscores that does not start with a digit may be unquoted, including inside a list (e.g., `== ON` or `in [On, Off]`). Any other state name must be quoted (e.g., `== 'NOT CONNECTED'`). An unquoted word which is not a state name of the item is rejected, e.g. `== OFFLINE` fails with `Unknown state name OFFLINE. Did you mean 'OFFLINE' as a string?`. Note that `true`, `false` and `nil` (Ruby), `True`, `False` and `None` (Python), and `INF`, `INFINITY` and `NAN` in any case (both languages) are literals rather than state names, so quote a state with one of these names. Strings which are not state names are compared exactly. Quoted values follow the string literal rules of the script language, so escape sequences are processed in Ruby double-quoted strings and in all Python strings. The Ruby control and meta escapes `\c`, `\C-` and `\M-` are rejected rather than silently changed, as is string interpolation (Ruby `"#{...}"`, Python f-strings) because the comparison is not evaluated as code. Interpolate in the script itself instead: Ruby `wait_check("INST HEALTH_STATUS TYPE == '#{expected}'", 10)` or Python `wait_check(f"INST HEALTH_STATUS TYPE == '{expected}'", 10)`.
:::

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
elapsed = wait_check("INST HEALTH_STATUS COLLECTS > 5", 10)
elapsed = wait_check("INST HEALTH_STATUS TYPE == 'NORMAL'", 10)  # Strings must be quoted
elapsed = wait_check("INST HEALTH_STATUS COLLECTS > 5", 10, type='RAW')
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
elapsed = wait_check("INST HEALTH_STATUS COLLECTS > 5", 10)
elapsed = wait_check("INST HEALTH_STATUS TYPE == 'NORMAL'", 10)  # Strings must be quoted
elapsed = wait_check("INST HEALTH_STATUS COLLECTS > 5", 10, type: :RAW)
```

</TabItem>
</Tabs>

### wait_check_tolerance

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Pauses the script for a configurable amount of time or until a converted telemetry item equals an expected value within a tolerance. On a timeout the script stops.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
# Returns the amount of time elapsed waiting for the expression
elapsed = wait_check_tolerance(
  "<Target Name> <Packet Name> <Item Name>",
  <Expected Value>,
  <Tolerance>,
  <Timeout>,
  <Polling Rate (optional)>,
  type="CONVERTED"
) # => float
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
# Returns the amount of time elapsed waiting for the expression
elapsed = wait_check_tolerance(
  "<Target Name> <Packet Name> <Item Name>",
  <Expected Value>,
  <Tolerance>,
  <Timeout>,
  <Polling Rate (optional)>,
  type: :CONVERTED
) # => float
```

</TabItem>
</Tabs>

| Parameter      | Description                                                                                                 |
| -------------- | ----------------------------------------------------------------------------------------------------------- |
| Target Name    | Name of the target of the telemetry item.                                                                   |
| Packet Name    | Name of the telemetry packet of the telemetry item.                                                         |
| Item Name      | Name of the telemetry item.                                                                                 |
| Expected Value | Expected value of the telemetry item.                                                                       |
| Tolerance      | ± Tolerance on the expected value.                                                                          |
| Timeout        | Timeout in seconds. Script will stop if the wait statement times out waiting for the comparison to be true. |
| Polling Rate   | How often the comparison is evaluated in seconds. Defaults to 0.25 if not specified.                        |
| type           | Named parameter specifying the type. RAW, CONVERTED (default) or FORMATTED (Ruby symbol, Python string).    |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
elapsed = wait_check_tolerance("INST HEALTH_STATUS COLLECTS", 10.0, 5.0, 10)
elapsed = wait_check_tolerance("INST HEALTH_STATUS COLLECTS", 10.0, 5.0, 10, type='RAW')
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
elapsed = wait_check_tolerance("INST HEALTH_STATUS COLLECTS", 10.0, 5.0, 10)
elapsed = wait_check_tolerance("INST HEALTH_STATUS COLLECTS", 10.0, 5.0, 10, type: :RAW)
```

</TabItem>
</Tabs>

### wait_check_expression

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Pauses the script until an expression is evaluated to be true or a timeout occurs. If a timeout occurs the script will stop. This method can be used to perform more complicated comparisons than using wait as shown in the example. Also see the syntax notes for [check_expression](#check_expression).

:::note[String Comparisons]
The expression is evaluated as Ruby or Python code, so string and state values must be quoted (e.g., `== 'CONNECTED'`) and are compared exactly. Unlike [wait_check](#wait_check), state names are not matched ignoring case and can not be unquoted. An unquoted value is evaluated as a constant and fails with `Uninitialized constant CONNECTED. Did you mean 'CONNECTED' as a string?`.
:::

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
# Return time spent waiting for the expression to evaluate to True
wait_check_expression(
    exp_to_eval,
    timeout,
    polling_rate=DEFAULT_TLM_POLLING_RATE,
    globals=None,
    locals=None
) # => float
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
# Return time spent waiting for the expression to evaluate to true
wait_check_expression(
  exp_to_eval,
  timeout,
  polling_rate = DEFAULT_TLM_POLLING_RATE,
  context = nil
) # => float
```

</TabItem>
</Tabs>

| Parameter             | Description                                                                                                                   |
| --------------------- | ----------------------------------------------------------------------------------------------------------------------------- |
| expression            | An expression to evaluate.                                                                                                    |
| timeout               | Timeout in seconds. Script will proceed if the wait statement times out waiting for the comparison to be true.                |
| polling_rate          | How often the comparison is evaluated in seconds. Defaults to 0.25 if not specified.                                          |
| context (ruby only)   | The context to call eval with. Defaults to nil. Context in Ruby is typically binding() and is usually not needed.             |
| globals (python only) | The globals to call eval with. Defaults to None. Note that to use COSMOS APIs like tlm() you must pass globals().             |
| locals (python only)  | The locals to call eval with. Defaults to None. Note that if you're using local variables in a method you must pass locals(). |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
# Note that for Python we need to pass globals() to be able to use COSMOS API methods like tlm()
elapsed = wait_check_expression("tlm('INST HEALTH_STATUS COLLECTS') > 5 and tlm('INST HEALTH_STATUS TEMP1') > 25.0", 10, 0.25, globals())
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
elapsed = wait_check_expression("tlm('INST HEALTH_STATUS COLLECTS') > 5 and tlm('INST HEALTH_STATUS TEMP1') > 25.0", 10)
```

</TabItem>
</Tabs>

### wait_check_packet

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Pauses the script until a certain number of packets have been received. If a timeout occurs the script will stop.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
# Returns the amount of time elapsed waiting for the packets
elapsed = wait_check_packet(
  "<Target>",
  "<Packet>",
  <Num Packets>,
  <Timeout>,
  <Polling Rate (optional)>,
  quiet=False
) # => float
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
# Returns the amount of time elapsed waiting for the packets
elapsed = wait_check_packet(
  "<Target>",
  "<Packet>",
  <Num Packets>,
  <Timeout>,
  <Polling Rate (optional)>,
  quiet=false
) # => float
```

</TabItem>
</Tabs>

| Parameter    | Description                                                                                               |
| ------------ | --------------------------------------------------------------------------------------------------------- |
| Target       | The target name                                                                                           |
| Packet       | The packet name                                                                                           |
| Num Packets  | The number of packets to receive                                                                          |
| Timeout      | Timeout in seconds. Script will stop if the wait statement times out waiting specified number of packets. |
| Polling Rate | How often the comparison is evaluated in seconds. Defaults to 0.25 if not specified.                      |
| quiet        | Named parameter indicating whether to log the result. Defaults to false which means log the wait.         |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
elapsed = wait_check_packet('INST', 'HEALTH_STATUS', 5, 10) # Wait for 5 INST HEALTH_STATUS packets over 10s
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
elapsed = wait_check_packet('INST', 'HEALTH_STATUS', 5, 10) # Wait for 5 INST HEALTH_STATUS packets over 10s
```

</TabItem>
</Tabs>

## Limits

Use these methods to select a limits set, enable or disable checks, and inspect limits settings and events. See [Telemetry Limits](telemetry-limits.md) for an example that uses sets and groups together.

Each limits group is also published as telemetry in the LIMITS_GROUP packet of the target which defines the group. For a group named THERMAL defined by the INST target, `INST LIMITS_GROUP THERMAL` is the most severe limits state (GREEN, YELLOW or RED) of the group's members with limits enabled. It's BLUE only when every member which counts is BLUE, and DISABLED when limits are disabled on every member. `INST LIMITS_GROUP THERMAL_ENABLED` is TRUE when limits are enabled on every member, FALSE when they're disabled on every member, and PARTIAL otherwise, for example when a nested group is disabled. Read them with `tlm` and wait on them with `wait_check` like any other item. The LIMITS_GROUP packet is computed by COSMOS, so `set_tlm`, `inject_tlm` and `override_tlm` reject it. A packet name of LATEST never resolves to the LIMITS_GROUP packet, so always name the packet to read a group, as in `INST LIMITS_GROUP THERMAL`.

Limits group names only need to be unique within the target which defines them, so two targets can each define a THERMAL group. The limits group methods take the target name and the group name. They also accept just the group name, as they always have, as long as only one target defines a group with that name.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
print(tlm("INST LIMITS_GROUP THERMAL"))  # BLUE, GREEN, YELLOW, RED or DISABLED
wait_check("INST LIMITS_GROUP THERMAL != 'RED'", 30)
check("INST LIMITS_GROUP THERMAL_ENABLED == 'TRUE'")
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
puts tlm("INST LIMITS_GROUP THERMAL") # BLUE, GREEN, YELLOW, RED or DISABLED
wait_check("INST LIMITS_GROUP THERMAL != 'RED'", 30)
check("INST LIMITS_GROUP THERMAL_ENABLED == 'TRUE'")
```

</TabItem>
</Tabs>

### limits_enabled?, limits_enabled

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

The limits_enabled? method returns true/false depending on whether limits are enabled for a telemetry item.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
limits_enabled("<Target Name> <Packet Name> <Item Name>")
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
limits_enabled?("<Target Name> <Packet Name> <Item Name>")
```

</TabItem>
</Tabs>

| Parameter   | Description                                         |
| ----------- | --------------------------------------------------- |
| Target Name | Name of the target of the telemetry item.           |
| Packet Name | Name of the telemetry packet of the telemetry item. |
| Item Name   | Name of the telemetry item.                         |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
enabled = limits_enabled("INST HEALTH_STATUS TEMP1") # => True or False
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
enabled = limits_enabled?("INST HEALTH_STATUS TEMP1") # => true or false
```

</TabItem>
</Tabs>

### enable_limits

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Enables limits monitoring for the specified telemetry item.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
enable_limits("<Target Name> <Packet Name> <Item Name>")
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
enable_limits("<Target Name> <Packet Name> <Item Name>")
```

</TabItem>
</Tabs>

| Parameter   | Description                                         |
| ----------- | --------------------------------------------------- |
| Target Name | Name of the target of the telemetry item.           |
| Packet Name | Name of the telemetry packet of the telemetry item. |
| Item Name   | Name of the telemetry item.                         |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
enable_limits("INST HEALTH_STATUS TEMP1")
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
enable_limits("INST HEALTH_STATUS TEMP1")
```

</TabItem>
</Tabs>

### disable_limits

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Disables limits monitoring for the specified telemetry item.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
disable_limits("<Target Name> <Packet Name> <Item Name>")
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
disable_limits("<Target Name> <Packet Name> <Item Name>")
```

</TabItem>
</Tabs>

| Parameter   | Description                                         |
| ----------- | --------------------------------------------------- |
| Target Name | Name of the target of the telemetry item.           |
| Packet Name | Name of the telemetry packet of the telemetry item. |
| Item Name   | Name of the telemetry item.                         |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
disable_limits("INST HEALTH_STATUS TEMP1")
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
disable_limits("INST HEALTH_STATUS TEMP1")
```

</TabItem>
</Tabs>

### enable_limits_group

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Enables limits monitoring on a set of telemetry items specified in a limits group. If the group contains nested groups, limits are enabled on every group and item below it. With cascade false only the group itself and the items directly in it are enabled, and its nested groups keep their own state.

The target name and cascade parameters are available since 7.6.0. Without a target name the group name must only be defined by one target.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
enable_limits_group("<Target Name>", "<Limits Group Name>", cascade=<True or False>)
enable_limits_group("<Limits Group Name>")
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
enable_limits_group("<Target Name>", "<Limits Group Name>", cascade: <true or false>)
enable_limits_group("<Limits Group Name>")
```

</TabItem>
</Tabs>

| Parameter         | Description                                                                                                                                                                  |
| ----------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Target Name       | Name of the target which defines the limits group. Optional if only one target defines it.                                                                                   |
| Limits Group Name | Name of the limits group.                                                                                                                                                    |
| cascade           | Whether to also enable the nested groups (NESTED_LIMITS_GROUP) and their items. When false only the group itself and the items directly in it are enabled. Defaults to true. |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
enable_limits_group("INST", "SAFE_MODE")
enable_limits_group("SAFE_MODE")
# Only SYSTEM PAYLOAD itself and its own items, not its nested groups
enable_limits_group("SYSTEM", "PAYLOAD", cascade=False)
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
enable_limits_group("INST", "SAFE_MODE")
enable_limits_group("SAFE_MODE")
# Only SYSTEM PAYLOAD itself and its own items, not its nested groups
enable_limits_group("SYSTEM", "PAYLOAD", cascade: false)
```

</TabItem>
</Tabs>

### disable_limits_group

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Disables limits monitoring on a set of telemetry items specified in a limits group. If the group contains nested groups, limits are disabled on every group and item below it. With cascade false only the group itself and the items directly in it are disabled, so the group is DISABLED and its parents ignore it while its nested groups keep checking limits.

The target name and cascade parameters are available since 7.6.0. Without a target name the group name must only be defined by one target.

To check a group's saved state, read its `_ENABLED` item in the LIMITS_GROUP packet (see [Limits](#limits)). It's FALSE once limits are disabled on every item in the group, or right away for a group disabled with `cascade=False` (`cascade: false` in Ruby), even if its nested groups still have limits enabled. COSMOS updates this packet shortly after the call, so wait for the value with `wait_check` rather than reading it right away. The decom microservices apply the change separately, so they can still check limits for a moment after the value is FALSE. The call is also logged in the Limits Monitor [Limits Log](../tools/limits-monitor.md#limits-log).

Disabled limits stay disabled, including across COSMOS restarts, until they're enabled again. Uninstalling a target removes the saved state of that target's own items, but items of other targets in its groups keep their saved state. Deleting all data with `openc3.sh cleanup` removes the saved state of every item. Disable the group again after the target is installed.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
disable_limits_group("<Target Name>", "<Limits Group Name>", cascade=<True or False>)
disable_limits_group("<Limits Group Name>")
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
disable_limits_group("<Target Name>", "<Limits Group Name>", cascade: <true or false>)
disable_limits_group("<Limits Group Name>")
```

</TabItem>
</Tabs>

| Parameter         | Description                                                                                                                                                                    |
| ----------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| Target Name       | Name of the target which defines the limits group. Optional if only one target defines it.                                                                                     |
| Limits Group Name | Name of the limits group.                                                                                                                                                      |
| cascade           | Whether to also disable the nested groups (NESTED_LIMITS_GROUP) and their items. When false only the group itself and the items directly in it are disabled. Defaults to true. |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
disable_limits_group("INST", "SAFE_MODE")
disable_limits_group("SAFE_MODE")
# Only SYSTEM PAYLOAD itself and its own items, not its nested groups
disable_limits_group("SYSTEM", "PAYLOAD", cascade=False)
# Confirm every item in INST SAFE_MODE has limits disabled
wait_check("INST LIMITS_GROUP SAFE_MODE_ENABLED == 'FALSE'", 5)
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
disable_limits_group("INST", "SAFE_MODE")
disable_limits_group("SAFE_MODE")
# Only SYSTEM PAYLOAD itself and its own items, not its nested groups
disable_limits_group("SYSTEM", "PAYLOAD", cascade: false)
# Confirm every item in INST SAFE_MODE has limits disabled
wait_check("INST LIMITS_GROUP SAFE_MODE_ENABLED == 'FALSE'", 5)
```

</TabItem>
</Tabs>

### get_limits_groups

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Returns the limits groups in the system keyed by group name with their members as `[target, packet, item]` lists. A nested group appears as the LIMITS_GROUP member of the target which defines it, so a group containing the INST group THERMAL lists `["INST", "LIMITS_GROUP", "THERMAL"]`.

Pass a target name (available since 7.6.0) to only return the groups that target defines. Without a target name, a group name which more than one target defines is keyed `TARGET__GROUP` (like `INST__THERMAL`) for each target since the name alone doesn't identify the group.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
get_limits_groups("<Target Name (optional)>")
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
get_limits_groups("<Target Name (optional)>")
```

</TabItem>
</Tabs>

| Parameter   | Description                                                                |
| ----------- | -------------------------------------------------------------------------- |
| Target Name | Name of the target whose limits groups to return. Defaults to all targets. |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
limits_groups = get_limits_groups()
# INST and INST2 both define TEMPS, GROUND and PAYLOAD, and SYSTEM defines PAYLOAD, so each key includes the target
print(limits_groups)  # =>
# {'INST__TEMPS': [['INST', 'HEALTH_STATUS', 'TEMP1'], ['INST', 'HEALTH_STATUS', 'TEMP2'], ['INST', 'HEALTH_STATUS', 'TEMP3'], ['INST', 'HEALTH_STATUS', 'TEMP4']],
#  'INST__GROUND': [['INST', 'HEALTH_STATUS', 'GROUND1STATUS'], ['INST', 'HEALTH_STATUS', 'GROUND2STATUS']],
#  'INST__PAYLOAD': [['INST', 'LIMITS_GROUP', 'TEMPS'], ['INST', 'LIMITS_GROUP', 'GROUND']],
#  'INST2__TEMPS': [['INST2', 'HEALTH_STATUS', 'TEMP1'], ['INST2', 'HEALTH_STATUS', 'TEMP2'], ['INST2', 'HEALTH_STATUS', 'TEMP3'], ['INST2', 'HEALTH_STATUS', 'TEMP4']],
#  'INST2__GROUND': [['INST2', 'HEALTH_STATUS', 'GROUND1STATUS'], ['INST2', 'HEALTH_STATUS', 'GROUND2STATUS']],
#  'INST2__PAYLOAD': [['INST2', 'LIMITS_GROUP', 'TEMPS'], ['INST2', 'LIMITS_GROUP', 'GROUND']],
#  'SYSTEM__PAYLOAD': [['INST', 'LIMITS_GROUP', 'TEMPS'], ['INST', 'LIMITS_GROUP', 'GROUND'], ['INST2', 'LIMITS_GROUP', 'TEMPS'], ['INST2', 'LIMITS_GROUP', 'GROUND'], ['INST', 'HEALTH_STATUS', 'ZERO']]}

inst_groups = get_limits_groups("INST")
print(inst_groups)  # =>
# {'TEMPS': [['INST', 'HEALTH_STATUS', 'TEMP1'], ['INST', 'HEALTH_STATUS', 'TEMP2'], ['INST', 'HEALTH_STATUS', 'TEMP3'], ['INST', 'HEALTH_STATUS', 'TEMP4']],
#  'GROUND': [['INST', 'HEALTH_STATUS', 'GROUND1STATUS'], ['INST', 'HEALTH_STATUS', 'GROUND2STATUS']],
#  'PAYLOAD': [['INST', 'LIMITS_GROUP', 'TEMPS'], ['INST', 'LIMITS_GROUP', 'GROUND']]}
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
limits_groups = get_limits_groups()
# INST and INST2 both define TEMPS, GROUND and PAYLOAD, and SYSTEM defines PAYLOAD, so each key includes the target
puts limits_groups  # =>
# {"INST__TEMPS"=>[["INST", "HEALTH_STATUS", "TEMP1"], ["INST", "HEALTH_STATUS", "TEMP2"], ["INST", "HEALTH_STATUS", "TEMP3"], ["INST", "HEALTH_STATUS", "TEMP4"]],
#  "INST__GROUND"=>[["INST", "HEALTH_STATUS", "GROUND1STATUS"], ["INST", "HEALTH_STATUS", "GROUND2STATUS"]],
#  "INST__PAYLOAD"=>[["INST", "LIMITS_GROUP", "TEMPS"], ["INST", "LIMITS_GROUP", "GROUND"]],
#  "INST2__TEMPS"=>[["INST2", "HEALTH_STATUS", "TEMP1"], ["INST2", "HEALTH_STATUS", "TEMP2"], ["INST2", "HEALTH_STATUS", "TEMP3"], ["INST2", "HEALTH_STATUS", "TEMP4"]],
#  "INST2__GROUND"=>[["INST2", "HEALTH_STATUS", "GROUND1STATUS"], ["INST2", "HEALTH_STATUS", "GROUND2STATUS"]],
#  "INST2__PAYLOAD"=>[["INST2", "LIMITS_GROUP", "TEMPS"], ["INST2", "LIMITS_GROUP", "GROUND"]],
#  "SYSTEM__PAYLOAD"=>[["INST", "LIMITS_GROUP", "TEMPS"], ["INST", "LIMITS_GROUP", "GROUND"], ["INST2", "LIMITS_GROUP", "TEMPS"], ["INST2", "LIMITS_GROUP", "GROUND"], ["INST", "HEALTH_STATUS", "ZERO"]]}

inst_groups = get_limits_groups("INST")
puts inst_groups  # =>
# {"TEMPS"=>[["INST", "HEALTH_STATUS", "TEMP1"], ["INST", "HEALTH_STATUS", "TEMP2"], ["INST", "HEALTH_STATUS", "TEMP3"], ["INST", "HEALTH_STATUS", "TEMP4"]],
#  "GROUND"=>[["INST", "HEALTH_STATUS", "GROUND1STATUS"], ["INST", "HEALTH_STATUS", "GROUND2STATUS"]],
#  "PAYLOAD"=>[["INST", "LIMITS_GROUP", "TEMPS"], ["INST", "LIMITS_GROUP", "GROUND"]]}
```

</TabItem>
</Tabs>

### set_limits_set

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Selects the active limits set for the scope. The initial set is `DEFAULT`. Each numeric item uses its thresholds from the active set if it defines them, then falls back to its `DEFAULT` thresholds. If neither definition exists, the item has no numeric limits state.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
set_limits_set("<Limits Set Name>")
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
set_limits_set("<Limits Set Name>")
```

</TabItem>
</Tabs>

| Parameter       | Description             |
| --------------- | ----------------------- |
| Limits Set Name | Name of the limits set. |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
set_limits_set("DEFAULT")
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
set_limits_set("DEFAULT")
```

</TabItem>
</Tabs>

### delete_limits_set

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 7.2.1</span></span>

Deletes a limits set and removes it from all telemetry items. The DEFAULT limits set and the currently active limits set cannot be deleted. Use [set_limits_set](#set_limits_set) to change the active set before deleting it. Use [get_limits_sets](#get_limits_sets) to get the available limit set names.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
delete_limits_set("<Limits Set Name>")
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
delete_limits_set("<Limits Set Name>")
```

</TabItem>
</Tabs>

| Parameter       | Description                       |
| --------------- | --------------------------------- |
| Limits Set Name | Name of the limits set to delete. |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
delete_limits_set("TVAC")
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
delete_limits_set("TVAC")
```

</TabItem>
</Tabs>

### get_limits_set

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Returns the name of the current limits set. The default limits set is DEFAULT.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
limits_set = get_limits_set()
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
limits_set = get_limits_set()
```

</TabItem>
</Tabs>

### get_limits_sets

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Returns the list of limits sets in the system.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
limits_sets = get_limits_sets()
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
limits_sets = get_limits_sets()
```

</TabItem>
</Tabs>

### get_limits

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Returns hash / dict of all the limits settings for a telemetry point. Each limits set is an array / list of red low, yellow low, yellow high, red high, and the optional green low and green high limits. A red or yellow limit that isn't defined is `None` (Python) or `nil` (Ruby). Only the limits sets the item defines are returned, which might not include DEFAULT. Items with SEQUENCE, CHANGE, or STATIC change limits have no numeric limits values so an empty hash / dict is returned. Limits sets which use custom limits code are left out. Use [get_item](#get_item) to see change and custom limits settings.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
get_limits(<Target Name>, <Packet Name>, <Item Name>)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
get_limits(<Target Name>, <Packet Name>, <Item Name>)
```

</TabItem>
</Tabs>

| Parameter   | Description                                        |
| ----------- | -------------------------------------------------- |
| Target Name | Name of the target of the telemetry item           |
| Packet Name | Name of the telemetry packet of the telemetry item |
| Item Name   | Name of the telemetry item                         |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
result = get_limits('INST', 'HEALTH_STATUS', 'TEMP1')
print(result) # => {'DEFAULT'=>[-80.0, -70.0, 60.0, 80.0, -20.0, 20.0], 'TVAC'=>[-80.0, -30.0, 30.0, 80.0]}
print(result.keys()) # => dict_keys(['DEFAULT', 'TVAC'])
print(result['DEFAULT']) # => [-80.0, -70.0, 60.0, 80.0, -20.0, 20.0]
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
result = get_limits('INST', 'HEALTH_STATUS', 'TEMP1')
puts result # => {"DEFAULT"=>[-80.0, -70.0, 60.0, 80.0, -20.0, 20.0], "TVAC"=>[-80.0, -30.0, 30.0, 80.0]}
puts result.keys # => ['DEFAULT', 'TVAC']
puts result['DEFAULT'] # => [-80.0, -70.0, 60.0, 80.0, -20.0, 20.0]
```

</TabItem>
</Tabs>

### set_limits

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Updates the numeric thresholds for an item that already has limits configured. Pass `None` (Python) or `nil` (Ruby) to leave a red or yellow threshold undefined. Supply at least one red or yellow threshold. To use the new thresholds, activate the updated set with [`set_limits_set`](#set_limits_set) if it is not already active. For repeatable operating modes, define the sets in the plugin. Items with SEQUENCE, CHANGE, or STATIC change limits raise an error. A limits set that uses custom limits code also raises an error, but the item's other limits sets can still be updated. The CUSTOM limits set that set_limits uses by default is only a set name and is unrelated to the LIMITS CUSTOM keyword. If an item's CUSTOM set uses custom limits code, pass a different Limits Set.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
set_limits(<Target Name>, <Packet Name>, <Item Name>, <Red Low>, <Yellow Low>, <Yellow High>, <Red High>, <Green Low (optional)>, <Green High (optional)>, <Limits Set (optional)>, <Persistence (optional)>, <Enabled (optional)>)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
set_limits(<Target Name>, <Packet Name>, <Item Name>, <Red Low>, <Yellow Low>, <Yellow High>, <Red High>, <Green Low (optional)>, <Green High (optional)>, <Limits Set (optional)>, <Persistence (optional)>, <Enabled (optional)>)
```

</TabItem>
</Tabs>

| Parameter   | Description                                                                                                                                                                         |
| ----------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Target Name | Name of the target of the telemetry item.                                                                                                                                           |
| Packet Name | Name of the telemetry packet of the telemetry item.                                                                                                                                 |
| Item Name   | Name of the telemetry item.                                                                                                                                                         |
| Red Low     | Values at or below this threshold are red. Use None / nil to omit it.                                                                                                                |
| Yellow Low  | Values at or below this threshold are yellow unless they reach Red Low. Use None / nil to omit it.                                                                                  |
| Yellow High | Values at or above this threshold are yellow unless they reach Red High. Use None / nil to omit it.                                                                                 |
| Red High    | Values at or above this threshold are red. Use None / nil to omit it.                                                                                                                |
| Green Low   | Optional. If given, any value greater than Green Low and less than Green_High will make the item blue indicating a good operational value.                                          |
| Green High  | Optional. If given, any value greater than Green Low and less than Green_High will make the item blue indicating a good operational value.                                          |
| Limits Set  | Optional. Set the limits for a specific limits set. If not given then it defaults to setting limits for the CUSTOM limits set.                                                      |
| Persistence | Optional. Number of consecutive samples that must evaluate to a different state before the reported state updates. Defaults to no change and applies to all sets for this item.       |
| Enabled     | Optional. Whether or not limits are enabled for this item. Defaults to true. Note: This affects all limits settings across limits sets.                                             |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
set_limits('INST', 'HEALTH_STATUS', 'TEMP1', -10.0, 0.0, 50.0, 60.0, 30.0, 40.0, 'TVAC', 1, True)
# Yellow limits only so TEMP1 never goes red
set_limits('INST', 'HEALTH_STATUS', 'TEMP1', None, 0.0, 50.0, None)
# High limits only so any value below 50 is green
set_limits('INST', 'HEALTH_STATUS', 'TEMP1', None, None, 50.0, 60.0)
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
set_limits('INST', 'HEALTH_STATUS', 'TEMP1', -10.0, 0.0, 50.0, 60.0, 30.0, 40.0, 'TVAC', 1, true)
# Yellow limits only so TEMP1 never goes red
set_limits('INST', 'HEALTH_STATUS', 'TEMP1', nil, 0.0, 50.0, nil)
# High limits only so any value below 50 is green
set_limits('INST', 'HEALTH_STATUS', 'TEMP1', nil, nil, 50.0, 60.0)
```

</TabItem>
</Tabs>

### set_state_color

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 7.2.1</span></span>

The set_state_color method changes the color associated with a telemetry item's state in realtime. Items with states (e.g. CONNECTED, UNAVAILABLE) use a state color (GREEN, YELLOW, RED, or BLUE) to determine their limits state rather than numeric red/yellow/green limits. This sets the state's DEFAULT color, which also applies in limits sets that don't give the state a color with LIMITS_STATE. Pass `None` (Python) or `nil` (Ruby) as the color to clear (remove) the state color. Setting a color also enables limits for the item, but clearing the color (passing `None`/`nil`) does not change whether limits are enabled. Note: In most cases it would be better to update your config files rather than changing state colors in realtime.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
set_state_color(<Target Name>, <Packet Name>, <Item Name>, <State Name>, <Color>)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
set_state_color(<Target Name>, <Packet Name>, <Item Name>, <State Name>, <Color>)
```

</TabItem>
</Tabs>

| Parameter   | Description                                                                                            |
| ----------- | ------------------------------------------------------------------------------------------------------ |
| Target Name | Name of the target of the telemetry item.                                                              |
| Packet Name | Name of the telemetry packet of the telemetry item.                                                    |
| Item Name   | Name of the telemetry item.                                                                            |
| State Name  | Name of the state to change, e.g. 'CONNECTED'.                                                         |
| Color       | New color for the state. Must be one of GREEN, YELLOW, RED, or BLUE. Pass None/nil to clear the state color. |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
set_state_color('INST', 'HEALTH_STATUS', 'GROUND1STATUS', 'CONNECTED', 'RED')
set_state_color('INST', 'HEALTH_STATUS', 'GROUND1STATUS', 'CONNECTED', None)  # Clear the state color
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
set_state_color('INST', 'HEALTH_STATUS', 'GROUND1STATUS', 'CONNECTED', 'RED')
set_state_color('INST', 'HEALTH_STATUS', 'GROUND1STATUS', 'CONNECTED', nil)  # Clear the state color
```

</TabItem>
</Tabs>

### get_out_of_limits

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Returns an array with the target_name, packet_name, item_name, and limits_state of all items that are out of their limits ranges.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
out_of_limits_items = get_out_of_limits()
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
out_of_limits_items = get_out_of_limits()
```

</TabItem>
</Tabs>

### get_overall_limits_state

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Returns the overall limits state for the COSMOS system. Returns 'GREEN', 'YELLOW', or 'RED'.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
get_overall_limits_state(<Ignored Items> (optional))
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
get_overall_limits_state(<Ignored Items> (optional))
```

</TabItem>
</Tabs>

| Parameter     | Description                                                                                                                                                                                                                                    |
| ------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Ignored Items | Array of arrays with items to ignore when determining the overall limits state. [['TARGET_NAME', 'PACKET_NAME', 'ITEM_NAME'], ...]. Names must match exactly. ITEM_NAME can be None (Python) or nil (Ruby) to ignore every item in the packet. |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
overall_limits_state = get_overall_limits_state()
overall_limits_state = get_overall_limits_state([['INST', 'HEALTH_STATUS', 'TEMP1']])
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
overall_limits_state = get_overall_limits_state()
overall_limits_state = get_overall_limits_state([['INST', 'HEALTH_STATUS', 'TEMP1']])
```

</TabItem>
</Tabs>

### get_limits_events

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Returns limits events based on an offset returned from the last time it was called.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
get_limits_event(<Offset>, count)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
get_limits_event(<Offset>, count)
```

</TabItem>
</Tabs>

| Parameter | Description                                                                                   |
| --------- | --------------------------------------------------------------------------------------------- |
| Offset    | Offset returned by the previous call to get_limits_event. Default is nil for the initial call |
| count     | Named parameter specifying the maximum number of limits events to return. Default is 100      |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
events = get_limits_event()
print(events)
#[["1613077715557-0",
#  {"type"=>"LIMITS_CHANGE",
#   "target_name"=>"TGT",
#   "packet_name"=>"PKT",
#   "item_name"=>"ITEM",
#   "old_limits_state"=>"YELLOW_LOW",
#   "new_limits_state"=>"RED_LOW",
#   "time_nsec"=>"1",
#   "message"=>"message"}],
# ["1613077715557-1",
#  {"type"=>"LIMITS_CHANGE",
#   "target_name"=>"TGT",
#   "packet_name"=>"PKT",
#   "item_name"=>"ITEM",
#   "old_limits_state"=>"RED_LOW",
#   "new_limits_state"=>"YELLOW_LOW",
#   "time_nsec"=>"2",
#   "message"=>"message"}]]
# The last offset is the first item ([0]) in the last event ([-1])
events = get_limits_event(events[-1][0])
print(events)
#[["1613077715657-0",
#  {"type"=>"LIMITS_CHANGE",
#   ...
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
events = get_limits_event()
puts events
#[["1613077715557-0",
#  {"type"=>"LIMITS_CHANGE",
#   "target_name"=>"TGT",
#   "packet_name"=>"PKT",
#   "item_name"=>"ITEM",
#   "old_limits_state"=>"YELLOW_LOW",
#   "new_limits_state"=>"RED_LOW",
#   "time_nsec"=>"1",
#   "message"=>"message"}],
# ["1613077715557-1",
#  {"type"=>"LIMITS_CHANGE",
#   "target_name"=>"TGT",
#   "packet_name"=>"PKT",
#   "item_name"=>"ITEM",
#   "old_limits_state"=>"RED_LOW",
#   "new_limits_state"=>"YELLOW_LOW",
#   "time_nsec"=>"2",
#   "message"=>"message"}]]
# The last offset is the first item ([0]) in the last event ([-1])
events = get_limits_event(events[-1][0])
puts events
#[["1613077715657-0",
#  {"type"=>"LIMITS_CHANGE",
#   ...
```

</TabItem>
</Tabs>

## Plugins / Packages

APIs for getting knowledge about plugins and packages.

### plugin_list

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.6.0</span></span>

Returns all the installed plugins.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
plugin_list(default = False)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
plugin_list(default: false)
```

</TabItem>
</Tabs>

| Parameter | Description                                                                  |
| --------- | ---------------------------------------------------------------------------- |
| default   | Whether to include the default COSMOS plugins (all the regular applications) |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
plugins = plugin_list() # => ['openc3-cosmos-demo-6.0.3.pre.beta0.20250116214358.gem__20250116214539']
plugins = plugin_list(default=True) # =>
# ['openc3-cosmos-demo-6.0.3.pre.beta0.20250116214358.gem__20250116214539',
#  'openc3-cosmos-tool-admin-6.0.3.pre.beta0.20250115200004.gem__20250116211504',
#  'openc3-cosmos-tool-bucketexplorer-6.0.3.pre.beta0.20250115200008.gem__20250116211525',
#  'openc3-cosmos-tool-cmdsender-6.0.3.pre.beta0.20250115200012.gem__20250116211515',
#  'openc3-cosmos-tool-cmdtlmserver-6.0.3.pre.beta0.20250115200015.gem__20250116211512',
#  'openc3-cosmos-tool-dataextractor-6.0.3.pre.beta0.20250115200005.gem__20250116211521',
#  'openc3-cosmos-tool-dataviewer-6.0.3.pre.beta0.20250115200009.gem__20250116211522',
#  'openc3-cosmos-tool-docs-6.0.3.pre.beta0.20250117042104.gem__20250117042154',
#  'openc3-cosmos-tool-handbooks-6.0.3.pre.beta0.20250115200014.gem__20250116211523',
#  'openc3-cosmos-tool-iframe-6.0.3.pre.beta0.20250115200011.gem__20250116211503',
#  'openc3-cosmos-tool-limitsmonitor-6.0.3.pre.beta0.20250115200017.gem__20250116211514',
#  'openc3-cosmos-tool-packetviewer-6.0.3.pre.beta0.20250115200004.gem__20250116211518',
#  'openc3-cosmos-tool-scriptrunner-6.0.3.pre.beta0.20250115200012.gem__20250116211517',
#  'openc3-cosmos-tool-tablemanager-6.0.3.pre.beta0.20250115200018.gem__20250116211524',
#  'openc3-cosmos-tool-tlmgrapher-6.0.3.pre.beta0.20250115200005.gem__20250116211520',
#  'openc3-cosmos-tool-tlmviewer-6.0.3.pre.beta0.20250115200008.gem__20250116211519',
#  'openc3-tool-base-6.0.3.pre.beta0.20250115195959.gem__20250116211459']
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
plugins = plugin_list() # => ['openc3-cosmos-demo-6.0.3.pre.beta0.20250116214358.gem__20250116214539']
plugins = plugin_list(default: true) # =>
# ['openc3-cosmos-demo-6.0.3.pre.beta0.20250116214358.gem__20250116214539',
#  'openc3-cosmos-tool-admin-6.0.3.pre.beta0.20250115200004.gem__20250116211504',
#  'openc3-cosmos-tool-bucketexplorer-6.0.3.pre.beta0.20250115200008.gem__20250116211525',
#  'openc3-cosmos-tool-cmdsender-6.0.3.pre.beta0.20250115200012.gem__20250116211515',
#  'openc3-cosmos-tool-cmdtlmserver-6.0.3.pre.beta0.20250115200015.gem__20250116211512',
#  'openc3-cosmos-tool-dataextractor-6.0.3.pre.beta0.20250115200005.gem__20250116211521',
#  'openc3-cosmos-tool-dataviewer-6.0.3.pre.beta0.20250115200009.gem__20250116211522',
#  'openc3-cosmos-tool-docs-6.0.3.pre.beta0.20250117042104.gem__20250117042154',
#  'openc3-cosmos-tool-handbooks-6.0.3.pre.beta0.20250115200014.gem__20250116211523',
#  'openc3-cosmos-tool-iframe-6.0.3.pre.beta0.20250115200011.gem__20250116211503',
#  'openc3-cosmos-tool-limitsmonitor-6.0.3.pre.beta0.20250115200017.gem__20250116211514',
#  'openc3-cosmos-tool-packetviewer-6.0.3.pre.beta0.20250115200004.gem__20250116211518',
#  'openc3-cosmos-tool-scriptrunner-6.0.3.pre.beta0.20250115200012.gem__20250116211517',
#  'openc3-cosmos-tool-tablemanager-6.0.3.pre.beta0.20250115200018.gem__20250116211524',
#  'openc3-cosmos-tool-tlmgrapher-6.0.3.pre.beta0.20250115200005.gem__20250116211520',
#  'openc3-cosmos-tool-tlmviewer-6.0.3.pre.beta0.20250115200008.gem__20250116211519',
#  'openc3-tool-base-6.0.3.pre.beta0.20250115195959.gem__20250116211459']
```

</TabItem>
</Tabs>

### plugin_get

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.6.0</span></span>

Returns information about an installed plugin.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
plugin_get(<Plugin Name>)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
plugin_get(<Plugin Name>)
```

</TabItem>
</Tabs>

| Parameter   | Description                                                  |
| ----------- | ------------------------------------------------------------ |
| Plugin Name | Full name of the plugin (typically taken from plugin_list()) |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
plugin_get('openc3-cosmos-demo-6.0.3.pre.beta0.20250116214358.gem__20250116214539') # =>
# { "name"=>"openc3-cosmos-demo-6.0.3.pre.beta0.20250116214358.gem__20250116214539",
#   "variables"=>{"inst_target_name"=>"INST", ...},
#   "plugin_txt_lines"=>["# Note: This plugin includes 4 targets ..."],
#   "needs_dependencies"=>true,
#   "updated_at"=>1737063941094624764 }
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
plugin_get('openc3-cosmos-demo-6.0.3.pre.beta0.20250116214358.gem__20250116214539') # =>
# { "name"=>"openc3-cosmos-demo-6.0.3.pre.beta0.20250116214358.gem__20250116214539",
#   "variables"=>{"inst_target_name"=>"INST", ...},
#   "plugin_txt_lines"=>["# Note: This plugin includes 4 targets ..."],
#   "needs_dependencies"=>true,
#   "updated_at"=>1737063941094624764 }
```

</TabItem>
</Tabs>

### package_list

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.12.0</span></span>

List all the packages installed in COSMOS. Returns a hash (Ruby) or dict (Python) with two keys:

- `ruby`: a list of the installed gem file names.
- `python`: a hash or dict of package lists, keyed by where the packages are:
  - `cached`: wheels in the UV download cache, including uploaded wheels. Omitted when the cache is empty.
  - one key for each plugin venv, named after its folder under `/gems/plugin_venvs`, `<SCOPE>__<plugin name>` (see [how the folder is named](/docs/configuration/plugins#phase-2-deploy)).
  - `shared`: packages in the shared `/gems/python_packages` folder. Omitted when it is empty.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
package_list() # => {'ruby': ['openc3-cosmos-demo-6.0.3.pre.beta0.20250116214358.gem', ..., 'openc3-tool-base-6.0.3.pre.beta0.20250115195959.gem'],
               #    'python': {'cached': ['numpy-2.1.1', ..., 'requests-2.32.3'],
               #               'DEFAULT__openc3-cosmos-demo-6_0_3_pre_beta0_20250116214358_gem__20250116214539': ['numpy-2.1.1'],
               #               'shared': ['setuptools-65.5.0']}}
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
package_list() # => {"ruby"=>["openc3-cosmos-demo-6.0.3.pre.beta0.20250116214358.gem", ..., "openc3-tool-base-6.0.3.pre.beta0.20250115195959.gem"],
               #    "python"=>{"cached"=>["numpy-2.1.1", ..., "requests-2.32.3"],
               #               "DEFAULT__openc3-cosmos-demo-6_0_3_pre_beta0_20250116214358_gem__20250116214539"=>["numpy-2.1.1"],
               #               "shared"=>["setuptools-65.5.0"]}}
```

</TabItem>
</Tabs>

## Targets

APIs for getting knowledge about targets.

### get_target_names

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.9.1</span></span>

Returns a list of the targets in the system in an array. Previously `get_target_list`.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
targets = get_target_names() # => ['INST', 'INST2', 'EXAMPLE', 'TEMPLATED']
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
targets = get_target_names() # => ['INST', 'INST2', 'EXAMPLE', 'TEMPLATED']
```

</TabItem>
</Tabs>

### get_target

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Returns a target hash containing all the information about the target.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
get_target("<Target Name>")
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
get_target("<Target Name>")
```

</TabItem>
</Tabs>

| Parameter   | Description         |
| ----------- | ------------------- |
| Target Name | Name of the target. |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
target = get_target("INST")
print(target)
# {"name"=>"INST",
#  "folder_name"=>"INST",
#  "requires"=>[],
#  "ignored_parameters"=>
#   ["CCSDSVER",
#    "CCSDSTYPE",
#    "CCSDSSHF",
#    "CCSDSAPID",
#    "CCSDSSEQFLAGS",
#    "CCSDSSEQCNT",
#    "CCSDSLENGTH",
#    "PKTID"],
#  "ignored_items"=>
#   ["CCSDSVER",
#    "CCSDSTYPE",
#    "CCSDSSHF",
#    "CCSDSAPID",
#    "CCSDSSEQFLAGS",
#    "CCSDSSEQCNT",
#    "CCSDSLENGTH",
#    "RECEIVED_COUNT",
#    "RECEIVED_TIMESECONDS",
#    "RECEIVED_TIMEFORMATTED"],
#  "limits_groups"=>[],
#  "cmd_tlm_files"=>
#   [".../targets/INST/cmd_tlm/inst_cmds.txt",
#    ".../targets/INST/cmd_tlm/inst_tlm.txt"],
#  "cmd_unique_id_mode"=>false,
#  "tlm_unique_id_mode"=>false,
#  "id"=>nil,
#  "updated_at"=>1613077058266815900,
#  "plugin"=>nil}
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
target = get_target("INST")
puts target
# {"name"=>"INST",
#  "folder_name"=>"INST",
#  "requires"=>[],
#  "ignored_parameters"=>
#   ["CCSDSVER",
#    "CCSDSTYPE",
#    "CCSDSSHF",
#    "CCSDSAPID",
#    "CCSDSSEQFLAGS",
#    "CCSDSSEQCNT",
#    "CCSDSLENGTH",
#    "PKTID"],
#  "ignored_items"=>
#   ["CCSDSVER",
#    "CCSDSTYPE",
#    "CCSDSSHF",
#    "CCSDSAPID",
#    "CCSDSSEQFLAGS",
#    "CCSDSSEQCNT",
#    "CCSDSLENGTH",
#    "RECEIVED_COUNT",
#    "RECEIVED_TIMESECONDS",
#    "RECEIVED_TIMEFORMATTED"],
#  "limits_groups"=>[],
#  "cmd_tlm_files"=>
#   [".../targets/INST/cmd_tlm/inst_cmds.txt",
#    ".../targets/INST/cmd_tlm/inst_tlm.txt"],
#  "cmd_unique_id_mode"=>false,
#  "tlm_unique_id_mode"=>false,
#  "id"=>nil,
#  "updated_at"=>1613077058266815900,
#  "plugin"=>nil}
```

</TabItem>
</Tabs>

### get_target_interfaces

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Returns the interfaces for all targets. The return value is an array of arrays where each subarray contains the target name, and a String of all the interface names.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
target_ints = get_target_interfaces()
for target_name, interfaces in target_ints:
    print(f"Target: {target_name}, Interfaces: {interfaces}")
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
target_ints = get_target_interfaces()
target_ints.each do |target_name, interfaces|
  puts "Target: #{target_name}, Interfaces: #{interfaces}"
end
```

</TabItem>
</Tabs>

## Ontologies

An [ontology](/docs/configuration/ontology) is a standard set of commands and telemetry which targets can implement. These methods return the definitions of the installed ontologies and the targets which implement them, and let a script work with any of those targets.

### get_ontologies

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since _Coming Soon_</span></span>

Returns the definitions of all installed ontologies as a hash / dict keyed by name and then by version, from the oldest version to the newest. See [get_ontology](#get_ontology) for the contents of a definition.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
for name, versions in get_ontologies().items():
    for version, ontology in versions.items():
        print(f"{name} {version}: {ontology['description']}")
# BATTERY 1.0: Battery
# GAMEPAD 1.0: Two-stick gamepad
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
get_ontologies().each do |name, versions|
  versions.each do |version, ontology|
    puts "#{name} #{version}: #{ontology['description']}"
  end
end
# BATTERY 1.0: Battery
# GAMEPAD 1.0: Two-stick gamepad
```

</TabItem>
</Tabs>

### get_ontology

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since _Coming Soon_</span></span>

Returns the newest definition of an ontology, or None / nil if it isn't installed. It has the `name`, `version`, `description` and `plugin`. Its commands and telemetry packets are under `commands` and `telemetry`, keyed by name.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
get_ontology("<Ontology Name>", "<Version (optional)>")
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
get_ontology("<Ontology Name>", "<Version (optional)>")
```

</TabItem>
</Tabs>

| Parameter     | Description                                                                                                        |
| ------------- | ------------------------------------------------------------------------------------------------------------------ |
| Ontology Name | Name of the ontology                                                                                               |
| Version       | Version the definition must be compatible with, e.g. 1 or 1.2. Optional, defaults to the newest installed version. |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
ontology = get_ontology("BATTERY")
for item in ontology["telemetry"]["STATUS"]["items"]:
    print(f"{item['name']} optional: {item['optional']}")
# LEVEL optional: False
# VOLTAGE optional: True
# CURRENT optional: True
# CHARGING optional: True
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
ontology = get_ontology("BATTERY")
ontology['telemetry']['STATUS']['items'].each do |item|
  puts "#{item['name']} optional: #{item['optional']}"
end
# LEVEL optional: false
# VOLTAGE optional: true
# CURRENT optional: true
# CHARGING optional: true
```

</TabItem>
</Tabs>

### get_ontology_instances

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since _Coming Soon_</span></span>

Returns the ontologies targets [implement](/docs/configuration/ontology#implementing-an-ontology) as an array / list of hashes / dicts, in target name order. Each has the `target_name`, `ontology`, `versions`, `instance`, `label`, `commands` and `telemetry`. `versions` has every installed version the target [meets](/docs/configuration/ontology#several-versions), from the oldest to the newest. A target which implements an ontology [more than once](/docs/configuration/ontology#several-instances), such as a power supply with several channels, has one for each `instance`. `instance` and `label` are None / nil if the target doesn't give them. `commands` is keyed by the ontology's command names, and gives the `packet_name` to send and its `parameters`, with the `minimum` and `maximum` this target accepts, or None / nil for a parameter without a range. It leaves out commands and parameters the target doesn't support. `telemetry` is keyed by the ontology's packet names, and gives the `packet_name` in the target and its `items`. Each item has the packet and item names of the telemetry it's mapped from.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
get_ontology_instances("<Ontology Name (optional)>", "<Version (optional)>")
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
get_ontology_instances("<Ontology Name (optional)>", "<Version (optional)>")
```

</TabItem>
</Tabs>

| Parameter     | Description                                                                                     |
| ------------- | ----------------------------------------------------------------------------------------------- |
| Ontology Name | Only return this ontology. Optional, defaults to all ontologies.                                |
| Version       | Only return the ones which meet this version, e.g. 1 or 1.2. Optional, defaults to any version. |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
for instance in get_ontology_instances("GAMEPAD", "1"):
    state = instance["telemetry"]["STATE"]
    print(f"{instance['target_name']} {state['packet_name']} {state['items']['LEFT_X']}")
# CONTROLLER GAMEPAD_STATE [['JOYSTICK', 'AXIS_0']]

for instance in get_ontology_instances("POWER_SUPPLY"):
    command = instance["commands"]["SET_VOLTAGE"]
    print(f"{instance['label']}: {instance['target_name']} {command['packet_name']} {command['parameters']['VOLTAGE']}")
# Channel 1: SUPPLY POWER_SUPPLY_CH1_SET_VOLTAGE {'minimum': 0.0, 'maximum': 20.0}
# Channel 2: SUPPLY POWER_SUPPLY_CH2_SET_VOLTAGE {'minimum': 0.0, 'maximum': 8.0}
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
get_ontology_instances("GAMEPAD", "1").each do |instance|
  state = instance['telemetry']['STATE']
  puts "#{instance['target_name']} #{state['packet_name']} #{state['items']['LEFT_X']}"
end
# CONTROLLER GAMEPAD_STATE [["JOYSTICK", "AXIS_0"]]

get_ontology_instances("POWER_SUPPLY").each do |instance|
  command = instance['commands']['SET_VOLTAGE']
  puts "#{instance['label']}: #{instance['target_name']} #{command['packet_name']} #{command['parameters']['VOLTAGE']}"
end
# Channel 1: SUPPLY POWER_SUPPLY_CH1_SET_VOLTAGE {"minimum" => 0.0, "maximum" => 20.0}
# Channel 2: SUPPLY POWER_SUPPLY_CH2_SET_VOLTAGE {"minimum" => 0.0, "maximum" => 8.0}
```

</TabItem>
</Tabs>

### target_implements

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since _Coming Soon_</span></span>

Returns whether a target [implements](/docs/configuration/ontology#implementing-an-ontology) an ontology. Raises an error if the target doesn't exist.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
target_implements("<Target Name>", "<Ontology Name>", "<Version (optional)>")
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
target_implements("<Target Name>", "<Ontology Name>", "<Version (optional)>")
```

</TabItem>
</Tabs>

| Parameter     | Description                                                                     |
| ------------- | ------------------------------------------------------------------------------- |
| Target Name   | Name of the target                                                              |
| Ontology Name | Name of the ontology                                                            |
| Version       | Version the target must meet, e.g. 1 or 1.2. Optional, defaults to any version. |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
if target_implements("CONTROLLER", "GAMEPAD", "1"):
    print(tlm("CONTROLLER GAMEPAD_STATE LEFT_X"))
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
if target_implements("CONTROLLER", "GAMEPAD", "1")
  puts tlm("CONTROLLER GAMEPAD_STATE LEFT_X")
end
```

</TabItem>
</Tabs>

### ontology_role

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since _Coming Soon_</span></span>

Declares a role: a name which stands for a target that [implements](/docs/configuration/ontology#implementing-an-ontology) an ontology. After `ontology_role("SWITCH")`, the script can use `$SWITCH` like a target which has the packets of the `SWITCH` ontology, so it works with every switch.

The first of these which names a target decides which one it is:

1. The `target` given in the call.
2. The environment variable `ROLE_` followed by the role's name, such as `ROLE_BUS` with the value `PS CH2`. Set it in the [Script Environment Variables](/docs/tools/script-runner#script-environment-variables) or in the environment of a timeline activity or reaction.
3. The target the script already uses for this role, so procedures can declare the roles they need without the user being asked again.
4. The user, who is asked to choose one, even if only one target implements the ontology. A script started by a timeline or reaction has no user, so it stops with an error instead.

A target which is named but doesn't implement the ontology is an error. The script never uses another one instead.

Roles belong to the running script. The procedures it calls with `start` or `load_utility` share them, and they're gone when it ends. Other scripts, and the next run of the same script, declare their own.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
ontology_role("<Ontology Name>", "<Version (optional)>", name="<Role Name>", target="<Target Name>", instance="<Instance>")
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
ontology_role("<Ontology Name>", "<Version (optional)>", name: "<Role Name>", target: "<Target Name>", instance: "<Instance>")
```

</TabItem>
</Tabs>

| Parameter     | Description                                                                                                                                                          |
| ------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Ontology Name | Name of the ontology                                                                                                                                                 |
| Version       | Version the target must meet, e.g. 1 or 1.2. Optional, defaults to any version.                                                                                      |
| name          | Name of the role, without the `$`. Optional, defaults to the name of the ontology. Name the roles if a script uses the same ontology twice.                          |
| target        | Name of the target to use. Optional.                                                                                                                                 |
| instance      | Which one to use of a target that implements the ontology [several times](/docs/configuration/ontology#several-instances), such as a power supply's `CH2`. Optional. |

Returns what the target implements, its entry from [get_ontology_instances](#get_ontology_instances). Use it to find out whether the target supports an optional command or item.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
ontology_role("SWITCH", 1) # Asks which switch to use
supply = ontology_role("POWER_SUPPLY", 1, name="BUS", target="PS", instance="CH2")

cmd("$SWITCH OFF")
wait_check("$BUS STATUS MEAS_VOLTAGE < 0.5", 10)
cmd("$SWITCH ON")
# cmd("RELAY SWITCH_ON")  # $SWITCH

if "MODE" in supply["telemetry"]["STATUS"]["items"]:
    print(tlm("$BUS", "STATUS", "MODE"))
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
ontology_role("SWITCH", 1) # Asks which switch to use
supply = ontology_role("POWER_SUPPLY", 1, name: "BUS", target: "PS", instance: "CH2")

cmd("$SWITCH OFF")
wait_check("$BUS STATUS MEAS_VOLTAGE < 0.5", 10)
cmd("$SWITCH ON")
# cmd("RELAY SWITCH_ON") # $SWITCH

if supply['telemetry']['STATUS']['items'].key?('MODE')
  puts tlm("$BUS", "STATUS", "MODE")
end
```

</TabItem>
</Tabs>

Roles work in every form a method accepts, such as `get_tlm_values(["$BUS__STATUS__MEAS_VOLTAGE__CONVERTED"])`. Methods which take a target without a packet, such as `get_target("$BUS")`, use the target itself. Only the ontology's own packets can be used, because another target wouldn't have the rest.

The script gets real names back from the server, and prints both. Packets from [get_packets](#get_packets) which were subscribed to with a role also have a `role_name`, such as `$BUS`, and a `role_packet_name`, such as `STATUS`.

These raise an error if they're given a role. Use the names of the target instead:

- Limits methods, because limits belong to the target's own items.
- Timelines, triggers, reactions and screens, because only the script knows about its roles.
- The streaming API.

## Interfaces

These methods allow the user to manipulate COSMOS interfaces.

### get_interface

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Returns an interface status including the as built interface and its current status (cmd/tlm counters, etc).

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
get_interface("<Interface Name>")
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
get_interface("<Interface Name>")
```

</TabItem>
</Tabs>

| Parameter      | Description            |
| -------------- | ---------------------- |
| Interface Name | Name of the interface. |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
interface = get_interface("INST_INT")
print(interface)
# {"name"=>"INST_INT",
#  "config_params"=>["interface.rb"],
#  "target_names"=>["INST"],
#  "connect_on_startup"=>true,
#  "auto_reconnect"=>true,
#  "reconnect_delay"=>5.0,
#  "disable_disconnect"=>false,
#  "options"=>[],
#  "protocols"=>[],
#  "log"=>true,
#  "log_raw"=>false,
#  "plugin"=>nil,
#  "updated_at"=>1613076213535979900,
#  "state"=>"CONNECTED",
#  "clients"=>0,
#  "txsize"=>0,
#  "rxsize"=>0,
#  "txbytes"=>0,
#  "rxbytes"=>0,
#  "txcnt"=>0,
#  "rxcnt"=>0}
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
interface = get_interface("INST_INT")
puts interface
# {"name"=>"INST_INT",
#  "config_params"=>["interface.rb"],
#  "target_names"=>["INST"],
#  "connect_on_startup"=>true,
#  "auto_reconnect"=>true,
#  "reconnect_delay"=>5.0,
#  "disable_disconnect"=>false,
#  "options"=>[],
#  "protocols"=>[],
#  "log"=>true,
#  "log_raw"=>false,
#  "plugin"=>nil,
#  "updated_at"=>1613076213535979900,
#  "state"=>"CONNECTED",
#  "clients"=>0,
#  "txsize"=>0,
#  "rxsize"=>0,
#  "txbytes"=>0,
#  "rxbytes"=>0,
#  "txcnt"=>0,
#  "rxcnt"=>0}
```

</TabItem>
</Tabs>

### get_interface_names

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Returns a list of the interfaces in the system in an array.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
interface_names = get_interface_names() # => ['INST_INT', 'INST2_INT', 'EXAMPLE_INT', 'TEMPLATED_INT']
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
interface_names = get_interface_names() # => ['INST_INT', 'INST2_INT', 'EXAMPLE_INT', 'TEMPLATED_INT']
```

</TabItem>
</Tabs>

### connect_interface

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Connects to targets associated with a COSMOS interface.

If the interface is already connected and no interface parameters are given, this
method is a no-op and the existing connection is left untouched. To force a
reconnect, call [disconnect_interface](#disconnect_interface) first, or pass
interface parameters which always rebuild the interface.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
connect_interface("<Interface Name>", <Interface Parameters (optional)>)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
connect_interface("<Interface Name>", <Interface Parameters (optional)>)
```

</TabItem>
</Tabs>

| Parameter            | Description                                                                                                                                                 |
| -------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Interface Name       | Name of the interface.                                                                                                                                      |
| Interface Parameters | Parameters used to initialize the interface. If none are given then the interface will use the parameters that were given in the server configuration file. |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
connect_interface("INT1")
connect_interface("INT1", hostname, port)
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
connect_interface("INT1")
connect_interface("INT1", hostname, port)
```

</TabItem>
</Tabs>

### disconnect_interface

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Disconnects from targets associated with a COSMOS interface. If the interface has
already been disconnected this is a no-op. Otherwise the interface is asked to
disconnect regardless of whether it reports being connected, so any resources it
is still holding are released.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
disconnect_interface("<Interface Name>")
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
disconnect_interface("<Interface Name>")
```

</TabItem>
</Tabs>

| Parameter      | Description            |
| -------------- | ---------------------- |
| Interface Name | Name of the interface. |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
disconnect_interface("INT1")
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
disconnect_interface("INT1")
```

</TabItem>
</Tabs>

### start_raw_logging_interface

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Starts logging of raw data on one or all interfaces. This is for debugging purposes only.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
start_raw_logging_interface("<Interface Name (optional)>")
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
start_raw_logging_interface("<Interface Name (optional)>")
```

</TabItem>
</Tabs>

| Parameter      | Description                                                                                                                                                        |
| -------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| Interface Name | Name of the Interface to command to start raw data logging. Defaults to 'ALL' which causes all interfaces that support raw data logging to start logging raw data. |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
start_raw_logging_interface("int1")
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
start_raw_logging_interface("int1")
```

</TabItem>
</Tabs>

### stop_raw_logging_interface

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Stops logging of raw data on one or all interfaces. This is for debugging purposes only.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
stop_raw_logging_interface("<Interface Name (optional)>")
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
stop_raw_logging_interface("<Interface Name (optional)>")
```

</TabItem>
</Tabs>

| Parameter      | Description                                                                                                                                                      |
| -------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Interface Name | Name of the Interface to command to stop raw data logging. Defaults to 'ALL' which causes all interfaces that support raw data logging to stop logging raw data. |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
stop_raw_logging_interface("int1")
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
stop_raw_logging_interface("int1")
```

</TabItem>
</Tabs>

### get_all_interface_info

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Returns information about all interfaces. The return value is an array of arrays where each subarray contains the interface name, connection state, number of connected clients, transmit queue size, receive queue size, bytes transmitted, bytes received, command count, and telemetry count.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
interface_info = get_all_interface_info()
for interface in interface_info():
    # [interface_name, connection_state, num_clients, tx_q_size, rx_q_size, tx_bytes, rx_bytes, cmd_count, tlm_count]
    print(f"Interface: {interface[0]}, Connection state: {interface[1]}, Num connected clients: {interface[2]}")
    print(f"Transmit queue size: {interface[3]}, Receive queue size: {interface[4]}, Bytes transmitted: {interface[5]}, Bytes received: {interface[6]}")
    print(f"Cmd count: {interface[7]}, Tlm count: {interface[8]}")
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
interface_info = get_all_interface_info()
interface_info.each do |interface_name, connection_state, num_clients, tx_q_size, rx_q_size, tx_bytes, rx_bytes, cmd_count, tlm_count|
  puts "Interface: #{interface_name}, Connection state: #{connection_state}, Num connected clients: #{num_clients}"
  puts "Transmit queue size: #{tx_q_size}, Receive queue size: #{rx_q_size}, Bytes transmitted: #{tx_bytes}, Bytes received: #{rx_bytes}"
  puts "Cmd count: #{cmd_count}, Tlm count: #{tlm_count}"
end
```

</TabItem>
</Tabs>

### map_target_to_interface

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.9</span></span>

Map a target to an interface allowing target commands and telemetry to be processed by that interface. Note this will cause the interface to respawn.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
map_target_to_interface("<Target Name>", "<Interface Name>", cmd_only=False, tlm_only=False, unmap_old=True)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
map_target_to_interface("<Target Name>", "<Interface Name>", cmd_only: false, tlm_only: false, unmap_old: true)
```

</TabItem>
</Tabs>

| Parameter      | Description                                                                            |
| -------------- | -------------------------------------------------------------------------------------- |
| Target Name    | Name of the target                                                                     |
| Interface Name | Name of the interface                                                                  |
| cmd_only       | Named parameter whether to map target commands only to the interface (default: false)  |
| tlm_only       | Named parameter whether to map target telemetry only to the interface (default: false) |
| unmap_old      | Named parameter whether remove the target from all existing interfaces (default: true) |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
map_target_to_interface("INST", "INST_INT", unmap_old=False)
map_target_to_interface("INST", "INST_INT", cmd_only=True)
map_target_to_interface("INST", "INST_INT", tlm_only=True)
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
map_target_to_interface("INST", "INST_INT", unmap_old: false)
map_target_to_interface("INST", "INST_INT", cmd_only: true)
map_target_to_interface("INST", "INST_INT", tlm_only: true)
```

</TabItem>
</Tabs>

### unmap_target_from_interface

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 6.9.0</span></span>

Unmap a target from an interface. This removes all knowledge of the target and will cause the interface to respawn.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
unmap_target_from_interface("<Target Name>", "<Interface Name>", cmd_only=False, tlm_only=False)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
unmap_target_from_interface("<Target Name>", "<Interface Name>", cmd_only: false, tlm_only: false)
```

</TabItem>
</Tabs>

| Parameter      | Description                                                                              |
| -------------- | ---------------------------------------------------------------------------------------- |
| Target Name    | Name of the target                                                                       |
| Interface Name | Name of the interface                                                                    |
| cmd_only       | Named parameter whether to unmap target commands only to the interface (default: false)  |
| tlm_only       | Named parameter whether to unmap target telemetry only to the interface (default: false) |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
unmap_target_from_interface("INST", "INST_INT")
unmap_target_from_interface("INST", "INST_INT", cmd_only=True)
unmap_target_from_interface("INST", "INST_INT", tlm_only=True)
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
unmap_target_from_interface("INST", "INST_INT")
unmap_target_from_interface("INST", "INST_INT", cmd_only: true)
unmap_target_from_interface("INST", "INST_INT", tlm_only: true)
```

</TabItem>
</Tabs>

### interface_cmd

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.3.0</span></span>

Send a command directly to an interface. This has no effect in the standard COSMOS interfaces but can be implemented by a custom interface to change behavior.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
interface_cmd("<Interface Name>", "<Command Name>", "<Command Parameters>")
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
interface_cmd("<Interface Name>", "<Command Name>", "<Command Parameters>")
```

</TabItem>
</Tabs>

| Parameter          | Description                             |
| ------------------ | --------------------------------------- |
| Interface Name     | Name of the interface                   |
| Command Name       | Name of the command to send             |
| Command Parameters | Any parameters to send with the command |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
interface_cmd("INST", "DISABLE_CRC")
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
interface_cmd("INST", "DISABLE_CRC")
```

</TabItem>
</Tabs>

### interface_protocol_cmd

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.3.0</span></span>

Send a command directly to an interface protocol. This has no effect in the standard COSMOS protocols but can be implemented by a custom protocol to change behavior.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
interface_protocol_cmd("<Interface Name>", "<Command Name>", "<Command Parameters>")
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
interface_protocol_cmd("<Interface Name>", "<Command Name>", "<Command Parameters>")
```

</TabItem>
</Tabs>

| Parameter          | Description                                                                                                                                                |
| ------------------ | ---------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Interface Name     | Name of the interface                                                                                                                                      |
| Command Name       | Name of the command to send                                                                                                                                |
| Command Parameters | Any parameters to send with the command                                                                                                                    |
| read_write         | Whether command gets send to read or write protocols. Must be one of READ, WRITE, or READ_WRITE (Ruby symbols, Python strings). The default is READ_WRITE. |
| index              | Which protocol in the stack the command should apply to. The default is -1 which applies the command to all.                                               |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
interface_protocol_cmd("INST", "DISABLE_CRC", read_write='READ_WRITE', index=-1)
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
interface_protocol_cmd("INST", "DISABLE_CRC", read_write: :READ_WRITE, index: -1)
```

</TabItem>
</Tabs>

### interface_target_enable

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 6.9.0</span></span>

Enable commanding and telemetry processing for a given target in an interface.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
interface_target_enable("<Interface Name>", "<Target Name>", cmd_only=False, tlm_only=False)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
interface_target_enable("<Interface Name>", "<Target Name>", cmd_only: false, tlm_only: false)
```

</TabItem>
</Tabs>

| Parameter      | Description                                                                               |
| -------------- | ----------------------------------------------------------------------------------------- |
| Interface Name | Name of the interface                                                                     |
| Target Name    | Name of the target                                                                        |
| cmd_only       | Named parameter whether to enable target commands only to the interface (default: false)  |
| tlm_only       | Named parameter whether to enable target telemetry only to the interface (default: false) |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
interface_target_enable("INST_INT", "INST")
interface_target_enable("INST_INT", "INST", cmd_only=True)
interface_target_enable("INST_INT", "INST", tlm_only=True)
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
interface_target_enable("INST_INT", "INST")
interface_target_enable("INST_INT", "INST", cmd_only: true)
interface_target_enable("INST_INT", "INST", tlm_only: true)
```

</TabItem>
</Tabs>

### interface_target_disable

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 6.9.0</span></span>

Disable commanding and telemetry processing for a given target in an interface.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
interface_target_disable("<Interface Name>", "<Target Name>", cmd_only=False, tlm_only=False)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
interface_target_disable("<Interface Name>", "<Target Name>", cmd_only: false, tlm_only: false)
```

</TabItem>
</Tabs>

| Parameter      | Description                                                                                |
| -------------- | ------------------------------------------------------------------------------------------ |
| Interface Name | Name of the interface                                                                      |
| Target Name    | Name of the target                                                                         |
| cmd_only       | Named parameter whether to disable target commands only to the interface (default: false)  |
| tlm_only       | Named parameter whether to disable target telemetry only to the interface (default: false) |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
interface_target_disable("INST_INT", "INST")
interface_target_disable("INST_INT", "INST", cmd_only=True)
interface_target_disable("INST_INT", "INST", tlm_only=True)
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
interface_target_disable("INST_INT", "INST")
interface_target_disable("INST_INT", "INST", cmd_only: true)
interface_target_disable("INST_INT", "INST", tlm_only: true)
```

</TabItem>
</Tabs>

### interface_details

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 6.9.0</span></span>

Get details on the interface and its protocols. Unlike [get_interface](#get_interface), which returns the stored interface model, `interface_details` queries the running interface microservice and returns its live runtime state, including the most recent raw data read and written and the state of every read and write protocol.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
interface_details("<Interface Name>")
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
interface_details("<Interface Name>")
```

</TabItem>
</Tabs>

| Parameter      | Description           |
| -------------- | --------------------- |
| Interface Name | Name of the interface |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
details = interface_details("INST_INT")
print(details["state"])
# CONNECTED
print(details["cmd_target_enabled"])
# {'INST': True}
print(details["hostname"], details["write_port"], details["read_port"])
# host.docker.internal 8080 8081
print([protocol["name"] for protocol in details["read_protocols"]])
# ['BurstProtocol']
print(details["read_protocols"][0]["discard_leading_bytes"])
# 0

# Raw data arrives as a json_class dict when it is not printable text
raw = details["read_raw_data"]
if isinstance(raw, dict):
    raw = bytes(raw["raw"])
print(raw)
# b'\x00\x01\x02\x03'
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
details = interface_details("INST_INT")
puts details['state']
# CONNECTED
puts details['cmd_target_enabled']
# {"INST"=>true}
puts "#{details['hostname']} #{details['write_port']} #{details['read_port']}"
# host.docker.internal 8080 8081
puts details['read_protocols'].map { |protocol| protocol['name'] }
# BurstProtocol
puts details['read_protocols'][0]['discard_leading_bytes']
# 0
puts details['read_raw_data'].formatted
# 00000000: 00 01 02 03
```

</TabItem>
</Tabs>

**Return Value**

Returns a hash / dict of the interface state. The following keys are always present for every interface type.

<Tabs groupId="common">
<TabItem value="Status">
| Key     | Type    | Description                                                       |
| ------- | ------- | ----------------------------------------------------------------- |
| name    | String  | Interface name, e.g. "INST_INT"                                   |
| state   | String  | "CONNECTED", "ATTEMPTING", or "DISCONNECTED"                      |
| clients | Integer | Number of connected clients (server interfaces only, otherwise 0) |
| txsize  | Integer | Number of packets currently queued to be written                  |
| rxsize  | Integer | Number of packets currently queued to be read                     |
| txbytes | Integer | Running total of bytes written to the interface                   |
| rxbytes | Integer | Running total of bytes read from the interface                    |
| txcnt   | Integer | Running total of packets written to the interface                 |
| rxcnt   | Integer | Running total of packets read from the interface                  |
</TabItem>
<TabItem value="Configuration">
| Key                | Type    | Description                                                                     |
| ------------------ | ------- | ------------------------------------------------------------------------------- |
| cmd_target_names   | Array   | Names of the targets mapped to this interface for commanding                    |
| tlm_target_names   | Array   | Names of the targets mapped to this interface for telemetry                     |
| cmd_target_enabled | Hash    | Target name to boolean, see [interface_target_enable](#interface_target_enable) |
| tlm_target_enabled | Hash    | Target name to boolean, see [interface_target_enable](#interface_target_enable) |
| connect_on_startup | Boolean | Whether the interface connects when the microservice starts                     |
| auto_reconnect     | Boolean | Whether the interface reconnects after a disconnect                             |
| reconnect_delay    | Float   | Seconds to wait between reconnect attempts                                      |
| disable_disconnect | Boolean | Whether the Disconnect button is disabled in CmdTlmServer                       |
| read_allowed       | Boolean | Whether reading telemetry is allowed                                            |
| write_allowed      | Boolean | Whether writing commands is allowed                                             |
| write_raw_allowed  | Boolean | Whether writing raw data is allowed                                             |
| options            | Hash    | Uppercased option name to option values, as set by the OPTION keyword           |
| stream_log         | Boolean | Whether stream (raw) logging is currently enabled                               |
</TabItem>
<TabItem value="Raw data">
| Key                   | Type          | Description                                                         |
| --------------------- | ------------- | ------------------------------------------------------------------- |
| read_raw_data         | String        | Most recent data read from the interface                            |
| read_raw_data_time    | String or nil | Timestamp of the most recent read, nil if nothing has been read     |
| written_raw_data      | String        | Most recent data written to the interface                           |
| written_raw_data_time | String or nil | Timestamp of the most recent write, nil if nothing has been written |
</TabItem>
<TabItem value="Protocol">
| Key             | Type  | Description                                                              |
| --------------- | ----- | ------------------------------------------------------------------------ |
| read_protocols  | Array | One hash / dict per read protocol, in the order data flows through them  |
| write_protocols | Array | One hash / dict per write protocol, in the order data flows through them |

Every entry in `read_protocols` and `write_protocols` contains the protocol class name plus the data flowing into and out of that protocol. Entries in `read_protocols` use the `read_` prefixed keys, entries in `write_protocols` use the `write_` prefixed keys.

| Key                    | Type          | Description                               |
| ---------------------- | ------------- | ----------------------------------------- |
| name                   | String        | Protocol class name, e.g. "BurstProtocol" |
| read_data_input        | String        | Data passed into the read protocol        |
| read_data_input_time   | String or nil | Timestamp the read input was captured     |
| read_data_output       | String        | Data returned by the read protocol        |
| read_data_output_time  | String or nil | Timestamp the read output was captured    |
| write_data_input       | String        | Data passed into the write protocol       |
| write_data_input_time  | String or nil | Timestamp the write input was captured    |
| write_data_output      | String        | Data returned by the write protocol       |
| write_data_output_time | String or nil | Timestamp the write output was captured   |

Each protocol also adds keys for its own configuration. Protocols inherit their parent protocol's keys, so for example a `LengthProtocol` entry contains the `BurstProtocol` keys as well.

| Protocol              | Inherits   | Additional read keys                                                                                                                                                                           | Additional write keys                                                                                                                                                                          |
| --------------------- | ---------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| BurstProtocol         | —          | discard_leading_bytes, sync_pattern, fill_fields                                                                                                                                               | discard_leading_bytes, sync_pattern, fill_fields                                                                                                                                               |
| CrcProtocol           | —          | strip_crc, bad_strategy, endianness, bit_offset, bit_size                                                                                                                                      | write_item_name, endianness, bit_offset, bit_size                                                                                                                                              |
| CmdResponseProtocol   | —          | response_packet, response_timeout, response_polling_period, raise_exceptions                                                                                                                   | response_packet, response_timeout, response_polling_period, raise_exceptions                                                                                                                   |
| IgnorePacketProtocol  | —          | target_name, packet_name                                                                                                                                                                       | target_name, packet_name                                                                                                                                                                       |
| FixedProtocol         | Burst      | min_id_size, telemetry, unknown_raise                                                                                                                                                          | min_id_size, telemetry, unknown_raise                                                                                                                                                          |
| LengthProtocol        | Burst      | length_bit_offset, length_bit_size, length_value_offset, length_bytes_per_count, length_endianness, length_bytes_needed, max_length                                                            | length_bit_offset, length_bit_size, length_value_offset, length_bytes_per_count, length_endianness, length_bytes_needed, max_length                                                            |
| PreidentifiedProtocol | Burst      | max_length, reduction_state                                                                                                                                                                    | max_length                                                                                                                                                                                     |
| TerminatedProtocol    | Burst      | read_termination_characters, strip_read_termination                                                                                                                                            | write_termination_characters                                                                                                                                                                   |
| SlipProtocol          | Terminated | start_char, end_char, esc_char, esc_end_char, esc_esc_char, read_strip_characters, read_enable_escaping                                                                                        | start_char, end_char, esc_char, esc_end_char, esc_esc_char, write_enable_escaping                                                                                                              |
| TemplateProtocol      | Terminated | response_template, response_packet, response_target_name, response_lines, response_timeout, response_polling_period, ignore_lines, initial_read_delay, connect_complete_time, raise_exceptions | response_template, response_packet, response_target_name, response_lines, response_timeout, response_polling_period, ignore_lines, initial_read_delay, connect_complete_time, raise_exceptions |

</TabItem>
</Tabs>

Each interface type adds its own keys on top of the common keys above. The values mirror the interface's configuration parameters documented in the [Interfaces](/docs/configuration/interfaces.md) guide.

<Tabs groupId="interfaces">
<TabItem value="TcpipClientInterface">
| Key           | Type    | Description                                    |
| ------------- | ------- | ---------------------------------------------- |
| hostname      | String  | Host the interface connects to                 |
| write_port    | Integer | Port used to write commands                    |
| read_port     | Integer | Port used to read telemetry                    |
| write_timeout | Float   | Seconds to wait for a write                    |
| read_timeout  | Float   | Seconds to wait for a read, nil for no timeout |
</TabItem>
<TabItem value="TcpipServerInterface">
| Key            | Type    | Description                                    |
| -------------- | ------- | ---------------------------------------------- |
| write_port     | Integer | Port clients connect to for commands           |
| read_port      | Integer | Port clients connect to for telemetry          |
| write_timeout  | Float   | Seconds to wait for a write                    |
| read_timeout   | Float   | Seconds to wait for a read, nil for no timeout |
| listen_address | String  | Address the server binds to                    |
</TabItem>
<TabItem value="UdpInterface">
| Key               | Type    | Description                                    |
| ----------------- | ------- | ---------------------------------------------- |
| hostname          | String  | Host to write to                               |
| write_dest_port   | Integer | Destination port for writes                    |
| read_port         | Integer | Port to read from                              |
| write_src_port    | Integer | Source port for writes                         |
| interface_address | String  | Multicast interface address                    |
| ttl               | Integer | Time to live for multicast writes              |
| write_timeout     | Float   | Seconds to wait for a write                    |
| read_timeout      | Float   | Seconds to wait for a read, nil for no timeout |
| bind_address      | String  | Address to bind the read socket to             |
</TabItem>
<TabItem value="SerialInterface">
| Key             | Type    | Description                                    |
| --------------- | ------- | ---------------------------------------------- |
| write_port_name | String  | Serial port used to write, nil if write only   |
| read_port_name  | String  | Serial port used to read, nil if read only     |
| baud_rate       | Integer | Baud rate                                      |
| parity          | String  | "NONE", "EVEN", or "ODD"                       |
| stop_bits       | Integer | Number of stop bits                            |
| data_bits       | Integer | Number of data bits                            |
| flow_control    | String  | "NONE" or "RTSCTS"                             |
| write_timeout   | Float   | Seconds to wait for a write                    |
| read_timeout    | Float   | Seconds to wait for a read, nil for no timeout |
</TabItem>
<TabItem value="FileInterface">
| Key                       | Type    | Description                                             |
| ------------------------- | ------- | ------------------------------------------------------- |
| command_write_folder      | String  | Folder commands are written to                          |
| telemetry_read_folder     | String  | Folder telemetry files are read from                    |
| telemetry_archive_folder  | String  | Folder read files are moved to, "DELETE" to delete them |
| file_read_size            | Integer | Bytes read from the file at a time                      |
| stored                    | Boolean | Whether packets are marked as stored                    |
| filename                  | String  | File currently being read, empty if none                |
| extension                 | String  | Extension of files to read                              |
| label                     | String  | Label prefix applied to written command files           |
| queue_length              | Integer | Number of files queued to be read                       |
| polling                   | Boolean | Whether the folder is polled instead of watched         |
| recursive                 | Boolean | Whether the read folder is searched recursively         |
| throttle                  | Integer | Bytes per second read throttle, nil for unthrottled     |
| discard_file_header_bytes | Integer | Bytes discarded from the front of each file             |
</TabItem>
<TabItem value="MqttInterface">
| Key                   | Type    | Description                                                   |
| --------------------- | ------- | ------------------------------------------------------------- |
| hostname              | String  | MQTT broker host                                              |
| port                  | Integer | MQTT broker port                                              |
| ssl                   | Boolean | Whether TLS is used                                           |
| ack_timeout           | Float   | Seconds to wait for a broker acknowledgement                  |
| username              | String  | Username, nil if unauthenticated                              |
| password              | String  | "Set" if a password is configured, otherwise absent           |
| cert                  | String  | "Set" if a client certificate is configured, otherwise absent |
| key                   | String  | "Set" if a client key is configured, otherwise absent         |
| ca_file               | String  | "Set" if a CA file is configured, otherwise absent            |
| read_packets_by_topic | Hash    | MQTT topic to the target and packet name it maps to           |
</TabItem>
<TabItem value="MqttStreamInterface">
Same as MqttInterface except `read_packets_by_topic` is replaced by:

| Key         | Type   | Description                     |
| ----------- | ------ | ------------------------------- |
| write_topic | String | Topic commands are published to |
| read_topic  | String | Topic telemetry is read from    |

</TabItem>
<TabItem value="HttpClientInterface">
| Key                         | Type    | Description                                            |
| --------------------------- | ------- | ------------------------------------------------------ |
| url                         | String  | Base URL requests are sent to                          |
| write_timeout               | Float   | Seconds to wait for a write                            |
| read_timeout                | Float   | Seconds to wait for a read, nil for no timeout         |
| connect_timeout             | Float   | Seconds to wait for the connection                     |
| include_request_in_response | Boolean | Whether the request is included in the response packet |
| response_queue_length       | Integer | Number of responses queued to be read                  |
</TabItem>
<TabItem value="HttpServerInterface">
| Key                  | Type    | Description                          |
| -------------------- | ------- | ------------------------------------ |
| listen_address       | String  | Address the server binds to          |
| port                 | Integer | Port the server listens on           |
| request_queue_length | Integer | Number of requests queued to be read |
</TabItem>
</Tabs>

:::note[Timestamp Formats]
All timestamp strings are ISO 8601 in UTC with microsecond precision, e.g. `2026-08-26T16:15:30.123456Z`. The format is the same whether the interface is implemented in Ruby or Python.
:::

:::note[Binary Data]
The raw data and protocol data values hold the actual bytes that crossed the interface. Data which is not printable text is encoded on the wire as `{"json_class": "String", "raw": [<byte values>]}`. Ruby scripts receive this decoded back into a binary String. Python scripts receive the dict as-is, so convert it with `bytes(value["raw"])` before using it.
:::

:::note[Disconnect Mode]
`interface_details` is not on the read-only allowlist used by [disconnect_script](#disconnect_script), so it returns `None` (Python) or `nil` (Ruby) when running in disconnect mode.
:::

## Routers

These methods allow the user to manipulate COSMOS routers.

### connect_router

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Connects a COSMOS router.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
connect_router("<Router Name>", <Router Parameters (optional)>)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
connect_router("<Router Name>", <Router Parameters (optional)>)
```

</TabItem>
</Tabs>

| Parameter         | Description                                                                                                                                           |
| ----------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------- |
| Router Name       | Name of the router.                                                                                                                                   |
| Router Parameters | Parameters used to initialize the router. If none are given then the router will use the parameters that were given in the server configuration file. |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
connect_router("INST_ROUTER")
connect_router("INST_ROUTER", 7779, 7779, nil, 10.0, 'PREIDENTIFIED')
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
connect_router("INST_ROUTER")
connect_router("INST_ROUTER", 7779, 7779, nil, 10.0, 'PREIDENTIFIED')
```

</TabItem>
</Tabs>

### disconnect_router

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Disconnects a COSMOS router.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
disconnect_router("<Router Name>")
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
disconnect_router("<Router Name>")
```

</TabItem>
</Tabs>

| Parameter   | Description         |
| ----------- | ------------------- |
| Router Name | Name of the router. |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
disconnect_router("INT1_ROUTER")
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
disconnect_router("INT1_ROUTER")
```

</TabItem>
</Tabs>

### get_router_names

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Returns a list of the routers in the system in an array.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
router_names = get_router_names() # => ['ROUTER_INT']
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
router_names = get_router_names() # => ['ROUTER_INT']
```

</TabItem>
</Tabs>

### get_router

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Returns a router status including the as built router and its current status (cmd/tlm counters, etc).

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
get_router("<Router Name>")
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
get_router("<Router Name>")
```

</TabItem>
</Tabs>

| Parameter   | Description         |
| ----------- | ------------------- |
| Router Name | Name of the router. |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
router = get_router("ROUTER_INT")
print(router)
#{"name"=>"ROUTER_INT",
# "config_params"=>["router.rb"],
# "target_names"=>["INST"],
# "connect_on_startup"=>true,
# "auto_reconnect"=>true,
# "reconnect_delay"=>5.0,
# "disable_disconnect"=>false,
# "options"=>[],
# "protocols"=>[],
# "log"=>true,
# "log_raw"=>false,
# "plugin"=>nil,
# "updated_at"=>1613076213535979900,
# "state"=>"CONNECTED",
# "clients"=>0,
# "txsize"=>0,
# "rxsize"=>0,
# "txbytes"=>0,
# "rxbytes"=>0,
# "txcnt"=>0,
# "rxcnt"=>0}
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
router = get_router("ROUTER_INT")
puts router
#{"name"=>"ROUTER_INT",
# "config_params"=>["router.rb"],
# "target_names"=>["INST"],
# "connect_on_startup"=>true,
# "auto_reconnect"=>true,
# "reconnect_delay"=>5.0,
# "disable_disconnect"=>false,
# "options"=>[],
# "protocols"=>[],
# "log"=>true,
# "log_raw"=>false,
# "plugin"=>nil,
# "updated_at"=>1613076213535979900,
# "state"=>"CONNECTED",
# "clients"=>0,
# "txsize"=>0,
# "rxsize"=>0,
# "txbytes"=>0,
# "rxbytes"=>0,
# "txcnt"=>0,
# "rxcnt"=>0}
```

</TabItem>
</Tabs>

### get_all_router_info

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Returns information about all routers. The return value is an array of arrays where each subarray contains the router name, connection state, number of connected clients, transmit queue size, receive queue size, bytes transmitted, bytes received, packets received, and packets sent.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
router_info = get_all_router_info()
# router_name, connection_state, num_clients, tx_q_size, rx_q_size, tx_bytes, rx_bytes, pkts_rcvd, pkts_sent
for router in router_info:
    print(f"Router: {router[0]}, Connection state: {router[1]}, Num connected clients: {router[2]}")
    print(f"Transmit queue size: {router[3]}, Receive queue size: {router[4]}, Bytes transmitted: {router[5]}, Bytes received: {router[6]}")
    print(f"Packets received: {router[7]}, Packets sent: {router[8]}")
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
router_info = get_all_router_info()
router_info.each do |router_name, connection_state, num_clients, tx_q_size, rx_q_size, tx_bytes, rx_bytes, pkts_rcvd, pkts_sent|
  puts "Router: #{router_name}, Connection state: #{connection_state}, Num connected clients: #{num_clients}"
  puts "Transmit queue size: #{tx_q_size}, Receive queue size: #{rx_q_size}, Bytes transmitted: #{tx_bytes}, Bytes received: #{rx_bytes}"
  puts "Packets received: #{pkts_rcvd}, Packets sent: #{pkts_sent}"
end
```

</TabItem>
</Tabs>

### map_target_to_router

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 6.9.0</span></span>

Map a target to an router allowing target commands and telemetry to be processed by that router. Note: this will cause the router to respawn.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
map_target_to_router("<Target Name>", "<Router Name>", cmd_only=False, tlm_only=False, unmap_old=True)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
map_target_to_router("<Target Name>", "<Router Name>", cmd_only: false, tlm_only: false, unmap_old: true)
```

</TabItem>
</Tabs>

| Parameter   | Description                                                                         |
| ----------- | ----------------------------------------------------------------------------------- |
| Target Name | Name of the target                                                                  |
| Router Name | Name of the router                                                                  |
| cmd_only    | Named parameter whether to map target commands only to the router (default: false)  |
| tlm_only    | Named parameter whether to map target telemetry only to the router (default: false) |
| unmap_old   | Named parameter whether remove the target from all existing routers (default: true) |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
map_target_to_router("INST", "INST_ROUTER", unmap_old=False)
map_target_to_router("INST", "INST_ROUTER", cmd_only=True)
map_target_to_router("INST", "INST_ROUTER", tlm_only=True)
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
map_target_to_router("INST", "INST_ROUTER", unmap_old: false)
map_target_to_router("INST", "INST_ROUTER", cmd_only: true)
map_target_to_router("INST", "INST_ROUTER", tlm_only: true)
```

</TabItem>
</Tabs>

### unmap_target_from_router

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 6.9.0</span></span>

Unmap a target from an router. This removes all knowledge of the target and will cause the router to respawn.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
unmap_target_from_router("<Target Name>", "<Router Name>", cmd_only=False, tlm_only=False)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
unmap_target_from_router("<Target Name>", "<Router Name>", cmd_only: false, tlm_only: false)
```

</TabItem>
</Tabs>

| Parameter   | Description                                                                           |
| ----------- | ------------------------------------------------------------------------------------- |
| Target Name | Name of the target                                                                    |
| Router Name | Name of the router                                                                    |
| cmd_only    | Named parameter whether to unmap target commands only to the router (default: false)  |
| tlm_only    | Named parameter whether to unmap target telemetry only to the router (default: false) |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
unmap_target_from_router("INST", "INST_ROUTER")
unmap_target_from_router("INST", "INST_ROUTER", cmd_only=True)
unmap_target_from_router("INST", "INST_ROUTER", tlm_only=True)
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
unmap_target_from_router("INST", "INST_ROUTER")
unmap_target_from_router("INST", "INST_ROUTER", cmd_only: true)
unmap_target_from_router("INST", "INST_ROUTER", tlm_only: true)
```

</TabItem>
</Tabs>

### start_raw_logging_router

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Starts logging of raw data on one or all routers. This is for debugging purposes only.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
start_raw_logging_router("<Router Name (optional)>")
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
start_raw_logging_router("<Router Name (optional)>")
```

</TabItem>
</Tabs>

| Parameter   | Description                                                                                                                                                  |
| ----------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| Router Name | Name of the Router to command to start raw data logging. Defaults to 'ALL' which causes all routers that support raw data logging to start logging raw data. |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
start_raw_logging_router("router1")
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
start_raw_logging_router("router1")
```

</TabItem>
</Tabs>

### stop_raw_logging_router

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Stops logging of raw data on one or all routers. This is for debugging purposes only.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
stop_raw_logging_router("<Router Name (optional)>")
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
stop_raw_logging_router("<Router Name (optional)>")
```

</TabItem>
</Tabs>

| Parameter   | Description                                                                                                                                                |
| ----------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Router Name | Name of the Router to command to stop raw data logging. Defaults to 'ALL' which causes all routers that support raw data logging to stop logging raw data. |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
stop_raw_logging_router("router1")
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
stop_raw_logging_router("router1")
```

</TabItem>
</Tabs>

### router_cmd

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.3.0</span></span>

Send a command directly to a router. This has no effect in the standard COSMOS routers but can be implemented by a custom router to change behavior.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
router_cmd("<Router Name>", "<Command Name>", "<Command Parameters>")
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
router_cmd("<Router Name>", "<Command Name>", "<Command Parameters>")
```

</TabItem>
</Tabs>

| Parameter          | Description                             |
| ------------------ | --------------------------------------- |
| Router Name        | Name of the router                      |
| Command Name       | Name of the command to send             |
| Command Parameters | Any parameters to send with the command |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
router_cmd("INST", "DISABLE_CRC")
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
router_cmd("INST", "DISABLE_CRC")
```

</TabItem>
</Tabs>

### router_protocol_cmd

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.3.0</span></span>

Send a command directly to an router protocol. This has no effect in the standard COSMOS protocols but can be implemented by a custom protocol to change behavior.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
router_protocol_cmd("<Router Name>", "<Command Name>", "<Command Parameters>", read_write, index)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
router_protocol_cmd("<Router Name>", "<Command Name>", "<Command Parameters>", read_write, index)
```

</TabItem>
</Tabs>

| Parameter          | Description                                                                                                                                                |
| ------------------ | ---------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Router Name        | Name of the router                                                                                                                                         |
| Command Name       | Name of the command to send                                                                                                                                |
| Command Parameters | Any parameters to send with the command                                                                                                                    |
| read_write         | Whether command gets send to read or write protocols. Must be one of READ, WRITE, or READ_WRITE (Ruby symbols, Python strings). The default is READ_WRITE. |
| index              | Which protocol in the stack the command should apply to. The default is -1 which applies the command to all.                                               |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
router_protocol_cmd("INST", "DISABLE_CRC", read_write='READ_WRITE', index=-1)
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
router_protocol_cmd("INST", "DISABLE_CRC", read_write: :READ_WRITE, index: -1)
```

</TabItem>
</Tabs>

### router_target_enable

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 6.9.0</span></span>

Enable commanding and telemetry processing for a given target in a router.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
router_target_enable("<Router Name>", "<Target Name>", cmd_only=False, tlm_only=False)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
router_target_enable("<Router Name>", "<Target Name>", cmd_only: false, tlm_only: false)
```

</TabItem>
</Tabs>

| Parameter   | Description                                                                            |
| ----------- | -------------------------------------------------------------------------------------- |
| Router Name | Name of the router                                                                     |
| Target Name | Name of the target                                                                     |
| cmd_only    | Named parameter whether to enable target commands only to the router (default: false)  |
| tlm_only    | Named parameter whether to enable target telemetry only to the router (default: false) |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
router_target_enable("INST_ROUTER", "INST")
router_target_enable("INST_ROUTER", "INST", cmd_only=True)
router_target_enable("INST_ROUTER", "INST", tlm_only=True)
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
router_target_enable("INST_ROUTER", "INST")
router_target_enable("INST_ROUTER", "INST", cmd_only: true)
router_target_enable("INST_ROUTER", "INST", tlm_only: true)
```

</TabItem>
</Tabs>

### router_target_disable

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 6.9.0</span></span>

Disable commanding and telemetry processing for a given target in a router.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
router_target_disable("<Router Name>", "<Target Name>", cmd_only=False, tlm_only=False)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
router_target_disable("<Router Name>", "<Target Name>", cmd_only: false, tlm_only: false)
```

</TabItem>
</Tabs>

| Parameter   | Description                                                                             |
| ----------- | --------------------------------------------------------------------------------------- |
| Router Name | Name of the router                                                                      |
| Target Name | Name of the target                                                                      |
| cmd_only    | Named parameter whether to disable target commands only to the router (default: false)  |
| tlm_only    | Named parameter whether to disable target telemetry only to the router (default: false) |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
router_target_disable("INST_ROUTER", "INST")
router_target_disable("INST_ROUTER", "INST", cmd_only=True)
router_target_disable("INST_ROUTER", "INST", tlm_only=True)
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
router_target_disable("INST_ROUTER", "INST")
router_target_disable("INST_ROUTER", "INST", cmd_only: true)
router_target_disable("INST_ROUTER", "INST", tlm_only: true)
```

</TabItem>
</Tabs>

### router_details

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 6.9.0</span></span>

Get details on the router and its protocols.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
router_details("<Router Name>")
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
router_details("<Router Name>")
```

</TabItem>
</Tabs>

| Parameter   | Description        |
| ----------- | ------------------ |
| Router Name | Name of the router |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
router_details("INST_ROUTER")
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
router_details("INST_ROUTER")
```

</TabItem>
</Tabs>

## Shared Resources

These methods manage shared resources: interfaces, routers, microservices, and targets defined in several scopes with the same [SHARED_RESOURCE](../configuration/plugins.md#shared-resources) name, which may only be active in one scope at a time.

A shared resource record is a hash with the following keys:

| Key          | Description                                                                                                             |
| ------------ | ----------------------------------------------------------------------------------------------------------------------- |
| name         | Name of the shared resource                                                                                             |
| owner        | Scope the shared resource is active in, or nil / None if it isn't active in any scope                                  |
| state        | ACTIVE, or RELEASING while the owner's microservices are being stopped before switching to another scope                |
| to           | Scope the shared resource is switching to while RELEASING, or nil / None if it is being released                        |
| waiting      | Microservices (name and operator shard) that must stop before a RELEASING switch completes                              |
| members      | Hash of scope to the members (type and name) in that scope                                                              |
| requested_at | When the RELEASING switch was requested                                                                                 |
| updated_at   | When the record was last updated                                                                                        |

### get_shared_resources

<span class="badge badge--secondary since-heading">Since 7.6.0</span>

Returns an array of the shared resources which have members in the current scope. Members in scopes you don't have system permission in are left out, but `owner` still shows which scope the resource is active in.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
get_shared_resources()
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
get_shared_resources()
```

</TabItem>
</Tabs>

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
resources = get_shared_resources()
for resource in resources:
    print(f"{resource['name']} is active in {resource['owner']}")
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
resources = get_shared_resources()
resources.each do |resource|
  puts "#{resource['name']} is active in #{resource['owner']}"
end
```

</TabItem>
</Tabs>

### get_shared_resource

<span class="badge badge--secondary since-heading">Since 7.6.0</span>

Returns the shared resource record or nil / None if it doesn't exist or has no members in the current scope. Members in scopes you don't have system permission in are left out.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
get_shared_resource("<Shared Resource Name>")
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
get_shared_resource("<Shared Resource Name>")
```

</TabItem>
</Tabs>

| Parameter            | Description                 |
| -------------------- | --------------------------- |
| Shared Resource Name | Name of the shared resource |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
resource = get_shared_resource("THERMAL_VAC_CHAMBER")
print(resource['owner'])  # 'DEFAULT'
print(resource['state'])  # 'ACTIVE'
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
resource = get_shared_resource("THERMAL_VAC_CHAMBER")
puts resource['owner'] # 'DEFAULT'
puts resource['state'] # 'ACTIVE'
```

</TabItem>
</Tabs>

### switch_shared_resource

<span class="badge badge--secondary since-heading">Since 7.6.0</span>

Makes a shared resource active in a scope. The microservices of the resource's interfaces, routers, and microservices in the currently active scope are stopped first, then the ones in the new scope are started. Until the switch completes the resource is not active in either scope and the record's state is RELEASING. Requires admin permission in both the new scope and the currently active scope.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
switch_shared_resource("<Shared Resource Name>", "<To Scope (optional)>", force=False)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
switch_shared_resource("<Shared Resource Name>", "<To Scope (optional)>", force: false)
```

</TabItem>
</Tabs>

| Parameter            | Description                                                                                                                                                                    |
| -------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| Shared Resource Name | Name of the shared resource                                                                                                                                                    |
| To Scope             | Scope to make the resource active in. Defaults to the current scope.                                                                                                           |
| force                | Complete the switch immediately without waiting for the currently active scope's microservices to stop. Only use this if the operator running them is down. Defaults to false. |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
# Make the chamber active in the current scope
switch_shared_resource("THERMAL_VAC_CHAMBER")
# Wait for the switch to complete
wait_expression("get_shared_resource('THERMAL_VAC_CHAMBER')['state'] == 'ACTIVE'", 60)
# Make the chamber active in the TEST scope
switch_shared_resource("THERMAL_VAC_CHAMBER", "TEST")
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
# Make the chamber active in the current scope
switch_shared_resource("THERMAL_VAC_CHAMBER")
# Wait for the switch to complete
wait_expression("get_shared_resource('THERMAL_VAC_CHAMBER')['state'] == 'ACTIVE'", 60)
# Make the chamber active in the TEST scope
switch_shared_resource("THERMAL_VAC_CHAMBER", "TEST")
```

</TabItem>
</Tabs>

### release_shared_resource

<span class="badge badge--secondary since-heading">Since 7.6.0</span>

Releases a shared resource so it is not active in any scope. Its microservices in the currently active scope are stopped. The resource stays inactive (even if a plugin is reinstalled) until it is switched to a scope with switch_shared_resource. Requires admin permission in the current scope and the currently active scope.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
release_shared_resource("<Shared Resource Name>", force=False)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
release_shared_resource("<Shared Resource Name>", force: false)
```

</TabItem>
</Tabs>

| Parameter            | Description                                                                                                    |
| -------------------- | -------------------------------------------------------------------------------------------------------------- |
| Shared Resource Name | Name of the shared resource                                                                                    |
| force                | Release immediately without waiting for the currently active scope's microservices to stop. Defaults to false. |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
release_shared_resource("THERMAL_VAC_CHAMBER")
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
release_shared_resource("THERMAL_VAC_CHAMBER")
```

</TabItem>
</Tabs>

## Tables

These methods allow the user to script Table Manager.

### table_create_binary

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 6.1.0</span></span>

Creates a table binary based on a table definition file. You can achieve the same result in the Table Manager GUI with File->New File. Returns the path to the binary file created.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
table_create_binary(<Table Definition File>, scope=OPENC3_SCOPE)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
table_create_binary(<Table Definition File>, scope: $openc3_scope)
```

</TabItem>
</Tabs>

| Parameter             | Description                                                                     |
| --------------------- | ------------------------------------------------------------------------------- |
| Table Definition File | Path to the table definition file, e.g. INST/tables/config/ConfigTables_def.txt |
| scope                 | Scope to use, defaults to current scope                                         |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
# Full example of using table_create_binary and then editing the binary
from openc3.tools.table_manager.table_config import TableConfig
# Returns a dict: {'filename': 'INST/tables/bin/ConfigTables.bin'}
table = table_create_binary("INST2/tables/config/ConfigTables_def.txt")
file = get_target_file(table['filename'])
table_binary = file.read()

# Get the definition file so we can process the binary
def_file = get_target_file("INST2/tables/config/MCConfigurationTable_def.txt")
# Access the internal TableConfig to process the definition
config = TableConfig.process_file(def_file.name)
# Grab the table by the definition name, e.g. TABLE "MC_Configuration"
table = config.table('MC_CONFIGURATION')
# Now you can read or write individual items in the table
table.write("MEMORY_SCRUBBING", "DISABLE")
# Finally write the table.buffer (the binary) back to storage
put_target_file("INST2/tables/bin/MCConfigurationTable_NoScrub.bin", table.buffer)
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
# Full example of using table_create_binary and then editing the binary
require 'openc3/tools/table_manager/table_config'
# This returns a hash: {"filename"=>"INST/tables/bin/MCConfigurationTable.bin"}
table = table_create_binary("INST/tables/config/MCConfigurationTable_def.txt")
file = get_target_file(table['filename'])
table_binary = file.read()

# Get the definition file so we can process the binary
def_file = get_target_file("INST/tables/config/MCConfigurationTable_def.txt")
# Access the internal TableConfig to process the definition
config = OpenC3::TableConfig.process_file(def_file.path())
# Grab the table by the definition name, e.g. TABLE "MC_Configuration"
table = config.table('MC_CONFIGURATION')
# Now you can read or write individual items in the table
table.write("MEMORY_SCRUBBING", "DISABLE")
# Finally write the table.buffer (the binary) back to storage
put_target_file("INST/tables/bin/MCConfigurationTable_NoScrub.bin", table.buffer)
```

</TabItem>
</Tabs>

### table_create_report

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 6.1.0</span></span>

Creates a CSV report of the values in a table binary. You can achieve the same result in the Table Manager GUI with the Download Report button. Returns the report filename and the report contents.

The report is written into the target's storage next to the binary, replacing the binary's extension with `.csv`. For example a report of `INST/tables/bin/ConfigTables.bin` is written to `INST/tables/bin/ConfigTables.csv` and can be read back with [get_target_file](#get_target_file). In the Bucket Explorer it appears under `DEFAULT/targets_modified/INST/tables/bin/ConfigTables.csv`. Pass `save` as false to get the contents in the return value without writing a file.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
table_create_report(<Table Binary Filename>, <Table Definition File>, table_name=None, save=True, scope=OPENC3_SCOPE)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
table_create_report(<Table Binary Filename>, <Table Definition File>, table_name: nil, save: true, scope: $openc3_scope)
```

</TabItem>
</Tabs>

| Parameter             | Description                                                                                                                                                                                                                                                                                                      |
| --------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Table Binary File     | Path to the table binary file, e.g. INST/tables/bin/ConfigTables.bin                                                                                                                                                                                                                                             |
| Table Definition File | Path to the table definition file, e.g. INST/tables/config/ConfigTables_def.txt                                                                                                                                                                                                                                  |
| table_name            | Name of the table to create the report. This only applies if the Table Binary and Table Definition consist of multiple tables. By default the report consists of all tables and is named after the binary file. If the table name is given, the report is just the specified table and is named after the table. |
| save                  | Whether to write the report into the target's storage. Defaults to true. Pass false to only return the contents.                                                                                                                                                                                                 |
| scope                 | Scope to use, defaults to current scope                                                                                                                                                                                                                                                                          |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
table = table_create_report("INST/tables/bin/ConfigTables.bin", "INST/tables/config/ConfigTables_def.txt")
# Read the report back out of the target
file = get_target_file(table['filename'])
print(file.read())
file.close() # delete file

table = table_create_report("INST/tables/bin/ConfigTables.bin", "INST/tables/config/ConfigTables_def.txt", table_name="MC_CONFIGURATION", save=False)
print(table['filename']) #=> INST/tables/bin/McConfiguration.csv
print(table['contents']) #=> MC_CONFIGURATION\nLabel, Value\n...
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
table = table_create_report("INST/tables/bin/ConfigTables.bin", "INST/tables/config/ConfigTables_def.txt")

# Read the report back out of the target
file = get_target_file(table['filename'])
puts file.read()
file.unlink # delete file

table = table_create_report("INST/tables/bin/ConfigTables.bin", "INST/tables/config/ConfigTables_def.txt", table_name: "MC_CONFIGURATION", save: false)
puts table['filename'] #=> INST/tables/bin/McConfiguration.csv
puts table['contents'] #=> MC_CONFIGURATION\nLabel, Value\n...
```

</TabItem>
</Tabs>

## Stashing Data

These methods allow the user to store data into COSMOS and retrieve it. The storage is implemented as a key / value storage (Ruby hash or Python dict). This can be used in scripts to store information that applies across multiple scripts or multiple runs of a single script. As a best practice, use stashes to store transient data, since duplicate keys will be overwritten by the most recent write.

### stash_set

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.2.0</span></span>

Sets a stash item.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
stash_set("<Stash Key>", <Stash Value>)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
stash_set("<Stash Key>", <Stash Value>)
```

</TabItem>
</Tabs>

| Parameter   | Description                  |
| ----------- | ---------------------------- |
| Stash Key   | Name of the stash key to set |
| Stash Value | Value to set                 |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
stash_set('run_count', 5)
stash_set('setpoint', 23.4)
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
stash_set('run_count', 5)
stash_set('setpoint', 23.4)
```

</TabItem>
</Tabs>

### stash_get

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.2.0</span></span>

Returns the specified stash item.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
stash_get("<Stash Key>")
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
stash_get("<Stash Key>")
```

</TabItem>
</Tabs>

| Parameter | Description                     |
| --------- | ------------------------------- |
| Stash Key | Name of the stash key to return |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
stash_get('run_count')  # => 5
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
stash_get('run_count')  # => 5
```

</TabItem>
</Tabs>

### stash_all

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.2.0</span></span>

Returns all the stash items as a Ruby hash or Python dict.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
stash_all()  # => ['run_count': 5, 'setpoint': 23.4]
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
stash_all()  # => ['run_count' => 5, 'setpoint' => 23.4]
```

</TabItem>
</Tabs>

### stash_keys

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.2.0</span></span>

Returns all the stash keys.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
stash_keys()  # => ['run_count', 'setpoint']
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
stash_keys()  # => ['run_count', 'setpoint']
```

</TabItem>
</Tabs>

### stash_delete

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.2.0</span></span>

Deletes a stash item. Note this actions is permanent!

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
stash_delete("<Stash Key>")
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
stash_delete("<Stash Key>")
```

</TabItem>
</Tabs>

| Parameter | Description                     |
| --------- | ------------------------------- |
| Stash Key | Name of the stash key to delete |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
stash_delete("run_count")
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
stash_delete("run_count")
```

</TabItem>
</Tabs>

## Telemetry Screens

These methods allow the user to open, close or create unique telemetry screens from within a test procedure. A screen in a subdirectory of the target's screens directory includes the subdirectory in its name, e.g. `display_screen("INST", "SUBSYSTEMS/THERMAL")` opens `INST/screens/subsystems/thermal.txt`.

### display_screen

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.6.0</span></span>

Opens a telemetry screen at the specified position.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
display_screen("<Target Name>", "<Screen Name>", <X Position (optional)>, <Y Position (optional)>)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
display_screen("<Target Name>", "<Screen Name>", <X Position (optional)>, <Y Position (optional)>)
```

</TabItem>
</Tabs>

| Parameter   | Description                                               |
| ----------- | --------------------------------------------------------- |
| Target Name | Telemetry screen target name                              |
| Screen Name | Screen name within the specified target                   |
| X Position  | X coordinate for the upper left hand corner of the screen |
| Y Position  | Y coordinate for the upper left hand corner of the screen |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
display_screen("INST", "ADCS", 100, 200)
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
display_screen("INST", "ADCS", 100, 200)
```

</TabItem>
</Tabs>

### clear_screen

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.6.0</span></span>

Closes an open telemetry screen.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
clear_screen("<Target Name>", "<Screen Name>")
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
clear_screen("<Target Name>", "<Screen Name>")
```

</TabItem>
</Tabs>

| Parameter   | Description                                                                 |
| ----------- | --------------------------------------------------------------------------- |
| Target Name | Telemetry screen target name. Note for local screens the target is 'LOCAL'. |
| Screen Name | Screen name within the specified target                                     |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
clear_screen("INST", "ADCS")
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
clear_screen("INST", "ADCS")
```

</TabItem>
</Tabs>

### clear_all_screens

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.6.0</span></span>

Closes all open screens.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
clear_all_screens()
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
clear_all_screens()
```

</TabItem>
</Tabs>

### delete_screen

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.6.0</span></span>

Deletes an existing Telemetry Viewer screen.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
delete_screen("<Target Name>", "<Screen Name>")
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
delete_screen("<Target Name>", "<Screen Name>")
```

</TabItem>
</Tabs>

| Parameter   | Description                             |
| ----------- | --------------------------------------- |
| Target Name | Telemetry screen target name            |
| Screen Name | Screen name within the specified target |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
delete_screen("INST", "ADCS")
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
delete_screen("INST", "ADCS")
```

</TabItem>
</Tabs>

### get_screen_list

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.6.0</span></span>

Returns a hash of available telemetry screens keyed by target name, where each value is a list of screen names for that target. A screen in a subdirectory of the target's screens directory includes the subdirectory in its name, e.g. `POWER/BATTERY` for `TARGET/screens/power/battery.txt`.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
get_screen_list() # => {'INST': ['ADCS', 'COMMANDING', ..., 'SUBSYSTEMS/THERMAL'], 'INST2': [...]}
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
get_screen_list() # => {"INST" => ["ADCS", "COMMANDING", ..., "SUBSYSTEMS/THERMAL"], "INST2" => [...]}
```

</TabItem>
</Tabs>

### get_screen_definition

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.6.0</span></span>

Returns the text file contents of a telemetry screen definition.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
get_screen_definition("<Target Name>", "<Screen Name>")
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
get_screen_definition("<Target Name>", "<Screen Name>")
```

</TabItem>
</Tabs>

| Parameter   | Description                             |
| ----------- | --------------------------------------- |
| Target Name | Telemetry screen target name            |
| Screen Name | Screen name within the specified target |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
screen_definition = get_screen_definition("INST", "HS")
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
screen_definition = get_screen_definition("INST", "HS")
```

</TabItem>
</Tabs>

### create_screen

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.6.0</span></span>

Allows you to create a screen directly from a script. This screen is saved to Telemetry Viewer for future use in that application.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
create_screen("<Target Name>", "<Screen Name>" "<Definition>")
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
create_screen("<Target Name>", "<Screen Name>" "<Definition>")
```

</TabItem>
</Tabs>

| Parameter   | Description                              |
| ----------- | ---------------------------------------- |
| Target Name | Telemetry screen target name             |
| Screen Name | Screen name within the specified target  |
| Definition  | The entire screen definition as a String |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
screen_def = """
  SCREEN AUTO AUTO 0.1
  VERTICAL
    TITLE "New Screen"
    VERTICALBOX
      LABELVALUE INST HEALTH_STATUS TEMP1
    END
  END
"""
# Here we pass in the screen definition as a string
create_screen("INST", "LOCAL", screen_def)
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
screen_def = '
  SCREEN AUTO AUTO 0.1
  VERTICAL
    TITLE "New Screen"
    VERTICALBOX
      LABELVALUE INST HEALTH_STATUS TEMP1
    END
  END
'
# Here we pass in the screen definition as a string
create_screen("INST", "LOCAL", screen_def)
```

</TabItem>
</Tabs>

### local_screen

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.6.0</span></span>

Allows you to create a local screen directly from a script which is not permanently saved to the Telemetry Viewer screen list. This is useful for one off screens that help users interact with scripts.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
local_screen("<Screen Name>", "<Definition>", <X Position (optional)>, <Y Position (optional)>)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
local_screen("<Screen Name>", "<Definition>", <X Position (optional)>, <Y Position (optional)>)
```

</TabItem>
</Tabs>

| Parameter   | Description                                               |
| ----------- | --------------------------------------------------------- |
| Screen Name | Screen name within the specified target                   |
| Definition  | The entire screen definition as a String                  |
| X Position  | X coordinate for the upper left hand corner of the screen |
| Y Position  | Y coordinate for the upper left hand corner of the screen |

NOTE: It is possible to specify a X, Y location off the visible display. If you do so and try to re-create the screen it will not display (because it is already displayed). Try issuing a `clear_all_screens()` first to clear any screens off the visible display space.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
screen_def = """
  SCREEN AUTO AUTO 0.1
  VERTICAL
    TITLE "Local Screen"
    VERTICALBOX
      LABELVALUE INST HEALTH_STATUS TEMP1
    END
  END
"""
# Here we pass in the screen definition as a string
local_screen("TESTING", screen_def, 600, 75)
wait(5)
# The local screen 'target' is 'LOCAL'
clear_screen("LOCAL", "TESTING")
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
screen_def = '
  SCREEN AUTO AUTO 0.1
  VERTICAL
    TITLE "Local Screen"
    VERTICALBOX
      LABELVALUE INST HEALTH_STATUS TEMP1
    END
  END
'
# Here we pass in the screen definition as a string
local_screen("TESTING", screen_def, 600, 75)
wait 5
# The local screen 'target' is 'LOCAL'
clear_screen("LOCAL", "TESTING")
```

</TabItem>
</Tabs>

## Script Runner Scripts

These methods allow the user to control Script Runner scripts.

### start

<span class="since-heading"><span class="badge badge--primary">openc3.api (Ruby only)</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Starts execution of another high level test procedure. Script Runner will load the file and immediately start executing it (with line-by-line highlighting in Script Runner) before jumping back to the calling procedure. Parameters are not directly given to high level test procedures, though they can use environment variables. If parameters are necessary, consider using a subroutine.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
start("<Procedure Filename>")
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
start("<Procedure Filename>")
```

</TabItem>
</Tabs>

| Parameter          | Description                                                                                                                                                     |
| ------------------ | --------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Procedure Filename | Name of the test procedure file. These are target-relative paths, e.g. `TARGET/procedures/proc.rb`. The file is retrieved from the COSMOS configuration bucket. |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
start("INST/procedures/test1.py")
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
start("INST/procedures/test1.rb")
```

</TabItem>
</Tabs>

### goto

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 6.4.0</span></span>

Jumps to a specific line in either the current file or another file. Script context and local variables are retained if jumping in the same file. This method should not be used to create loops or in any other case where normal Python/Ruby functionality could perform the same function. Use of goto increases stack depth and excess use can lead to stack level too deep errors.

When typed at the Script Runner debug prompt, the parentheses and capitalization are optional (`GOTO 32` or `goto "INST/procedures/other.rb", 12`). If the script is paused, execution moves to the line without running it and the script stays paused there. If the script is running, it jumps to the line and keeps running.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
goto(line_number)
goto(filename, line_number)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
goto(line_number)
goto(filename, line_number)
```

</TabItem>
</Tabs>

| Parameter                         | Description                                                                                                                                           |
| --------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------- |
| Line Number or Procedure Filename | If this is the only argument given then it is the line number to goto in the same script. If two arguments are given, then it is the filename to goto |
| Line Number                       | If the second argument, it is the line number in the filename given by the first argument to goto                                                     |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
goto(23)
goto("TARGET/procedures/other_script.rb", 5)
goto("TARGET/procedures/other_script.py", 12)
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
goto(23)
goto("TARGET/procedures/other_script.rb", 5)
goto("TARGET/procedures/other_script.py", 12)
```

</TabItem>
</Tabs>

### load_utility

<span class="since-heading"><span class="badge badge--primary">openc3.api (Ruby only)</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Reads in a script file that contains useful subroutines for use in your test procedure. The file is instrumented, but instrumentation is disabled while load_utility is loading it so lines are not highlighted during the initial load. Afterwards, any functions defined in the loaded file will be highlighted when called. If you want to import subroutines but do not want their lines to be highlighted at all in Script Runner, use the standard Ruby `load` or `require` statement or Python `import` statement instead.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
load_utility("TARGET/lib/<Utility Filename>")
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
load_utility("TARGET/lib/<Utility Filename>")
```

</TabItem>
</Tabs>

| Parameter        | Description                                                                                                                                                                                                           |
| ---------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Utility Filename | Name of the script file containing subroutines. Include the full target name and path such as `TARGET/lib/utility.rb`. The file extension (`.rb` or `.py`) is optional and will be appended automatically if omitted. |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
load_utility("INST/lib/mode_changes.py")
load_utility("INST/lib/mode_changes") # .py extension is added automatically
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
load_utility("INST/lib/mode_changes.rb")
load_utility("INST/lib/mode_changes") # .rb extension is added automatically
```

</TabItem>
</Tabs>

### script_list

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Returns all the available files in COSMOS as an array / list. This includes configuration files at every directory level to ensure the user has access to every file. You can filter the list client side to just the 'lib' and or 'procedures' directories if you wish. Note: script names do NOT include '\*' to indicate modified.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
scripts = script_list()
print(len(scripts))
print(list(script for script in scripts if '/lib/' in script or '/procedures/' in script)) # =>
# [EXAMPLE/lib/example_interface.rb, INST/lib/example_limits_response.rb, ...]
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
scripts = script_list()
puts scripts.length # => 139
puts scripts.select {|script| script.include?('/lib/') || script.include?('/procedures/')} # =>
# [EXAMPLE/lib/example_interface.rb, INST/lib/example_limits_response.rb, ...]
```

</TabItem>
</Tabs>

### script_create

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Creates a new script with the given contents.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
script_create("<Script Name>", "<Script Contents>")
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
script_create("<Script Name>", "<Script Contents>")
```

</TabItem>
</Tabs>

| Parameter       | Description                                           |
| --------------- | ----------------------------------------------------- |
| Script Name     | Full path name of the script starting with the target |
| Script Contents | Script contents as text                               |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
contents = 'print("Hello from Python")'
script_create("INST2/procedures/new_script.py", contents)
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
contents = 'puts "Hello from Ruby"'
script_create("INST/procedures/new_script.rb", contents)
```

</TabItem>
</Tabs>

### script_body

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Returns the script contents.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
script_body("<Script Name>")
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
script_body("<Script Name>")
```

</TabItem>
</Tabs>

| Parameter   | Description                                           |
| ----------- | ----------------------------------------------------- |
| Script Name | Full path name of the script starting with the target |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
script = script_body("INST2/procedures/checks.py")
print(script) # => # import os\n\n# Display the environment variables ...
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
script = script_body("INST/procedures/checks.rb")
puts script # => # Display all environment variables\nputs ENV.inspect ...
```

</TabItem>
</Tabs>

### script_delete

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Deletes a script from COSMOS. Note, you can only _really_ delete TEMP scripts and modified scripts. Scripts that are part of an installed COSMOS plugin remain as they were installed.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
script_delete("<Script Name>")
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
script_delete("<Script Name>")
```

</TabItem>
</Tabs>

| Parameter   | Description                                           |
| ----------- | ----------------------------------------------------- |
| Script Name | Full path name of the script starting with the target |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
script_delete("INST/procedures/checks.rb")
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
script_delete("INST/procedures/checks.rb")
```

</TabItem>
</Tabs>

### script_run

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Kicks off running a script in Script Runner. The script will run in the background, while the caller continues to run, and can be opened in Script Runner by selecting "Execution Status" from the "Script" menu at the top, and then connecting to it from the "Running Scripts" tab.

Note: In Enterprise, initialize_offline_access must have been called at least once for the user who calls this method.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
script_run("<Script Name>", disconnect=False, environment=None, suite_runner=None)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
script_run("<Script Name>", disconnect: false, environment: nil, suite_runner: nil)
```

</TabItem>
</Tabs>

| Parameter    | Description                                                                                                                                          |
| ------------ | ---------------------------------------------------------------------------------------------------------------------------------------------------- |
| Script Name  | Full path name of the script starting with the target. If this is the path to a test suite file, the `suite_runner` parameter must also be provided. |
| disconnect   | Boolean indicating whether to run the script in Disconnect                                                                                           |
| environment  | Hash / dict of key / value items to set as script environment variables. Note: Do not use `PATH` as it is reserved.                                  |
| suite_runner | Hash / dict of suite runner configuration values. Valid keys are described [below](#script_run-suite_runner-parameter).                              |

#### script_run suite_runner parameter

| Key     | Value                                                                                                                                                                                                                         |
| ------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| method  | Valid values are "start", "setup", and "teardown". Defaults to "start" if not provided. If `script` is provided, this value is ignored and `start` is always used.                                                            |
| suite   | Required; the name of the suite to run. Must be a valid suite within the given file.                                                                                                                                          |
| group   | The name of the group to run. Must be a valid group within the given suite. If `script` is provided, this is required.                                                                                                        |
| script  | The name of the specific script to run. Must be a valid method name within the given group.                                                                                                                                   |
| options | Array of strings of suite runner options to enable. Valid options are: "manual", "pauseOnError", "continueAfterError", "abortAfterError", "loop", and "breakLoopOnError". Defaults to ["continueAfterError"] if not provided. |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
id = script_run("INST2/procedures/checks.py", environment={ 'USER': 'JASON'})
print(id)
id = script_run("INST2/procedures/my_script_suite.py", suite_runner={ 'suite': 'MySuite', 'group': 'ExampleGroup', 'script': 'script_2', 'method': 'start' })
print(id)
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
id = script_run("INST/procedures/checks.rb", environment: { USER: 'JASON'})
puts id
id = script_run("INST/procedures/my_script_suite.rb", suite_runner: { suite: 'MySuite', group: 'ExampleGroup', script: 'script_2' })
puts id
```

</TabItem>
</Tabs>

### script_lock

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Locks a script for editing. Subsequent users that open this script will get a warning that the script is currently locked.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
script_lock("<Script Name>")
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
script_lock("<Script Name>")
```

</TabItem>
</Tabs>

| Parameter   | Description                                           |
| ----------- | ----------------------------------------------------- |
| Script Name | Full path name of the script starting with the target |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
script_lock("INST/procedures/checks.rb")
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
script_lock("INST/procedures/checks.rb")
```

</TabItem>
</Tabs>

### script_unlock

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Unlocks a script for editing. If the script was not previously locked this does nothing.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
script_unlock("<Script Name>")
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
script_unlock("<Script Name>")
```

</TabItem>
</Tabs>

| Parameter   | Description                                           |
| ----------- | ----------------------------------------------------- |
| Script Name | Full path name of the script starting with the target |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
script_unlock("INST/procedures/checks.rb")
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
script_unlock("INST/procedures/checks.rb")
```

</TabItem>
</Tabs>

### script_syntax_check

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Performs a Ruby or Python syntax check on the given script.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
script_syntax_check("<Script Name>")
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
script_syntax_check("<Script Name>")
```

</TabItem>
</Tabs>

| Parameter   | Description                                           |
| ----------- | ----------------------------------------------------- |
| Script Name | Full path name of the script starting with the target |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
result = script_syntax_check("INST2/procedures/checks.py")
print(result) # => {'title': 'Syntax Check Successful', 'description': '["Syntax OK"]', 'success': True}
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
result = script_syntax_check("INST/procedures/checks.rb")
puts result # => {"title"=>"Syntax Check Successful", "description"=>"[\"Syntax OK\\n\"]", "success"=>true}
```

</TabItem>
</Tabs>

### script_instrumented

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Returns the instrumented script which allows COSMOS Script Runner to monitor the execution and provide line by line visualization. This is primarily a low level debugging method used by COSMOS developers.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
script_instrumented("<Script Name>")
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
script_instrumented("<Script Name>")
```

</TabItem>
</Tabs>

| Parameter   | Description                                           |
| ----------- | ----------------------------------------------------- |
| Script Name | Full path name of the script starting with the target |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
script = script_instrumented("INST2/procedures/checks.py")
print(script) # => while True:\ntry:\nRunningScript.instance.pre_line_instrumentation ...
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
script = script_instrumented("INST/procedures/checks.rb")
puts script # => private; __return_val = nil; begin; RunningScript.instance.script_binding = binding(); ...
```

</TabItem>
</Tabs>

### script_delete_all_breakpoints

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Delete _all_ breakpoints associated with _all_ scripts.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
script_delete_all_breakpoints()
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
script_delete_all_breakpoints()
```

</TabItem>
</Tabs>

### step_mode

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Places ScriptRunner into step mode where Go must be hit to proceed to the next line.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
step_mode()
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
step_mode()
```

</TabItem>
</Tabs>

### run_mode

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Places ScriptRunner into run mode where the next line is run automatically.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
run_mode()
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
run_mode()
```

</TabItem>
</Tabs>

### disconnect_script

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Puts scripting into disconnect mode. In disconnect mode, commands are not sent to targets, checks are all successful, and waits expire instantly. Requests for telemetry (tlm()) typically return 0. Disconnect mode is useful for dry-running scripts without having connected targets.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
disconnect_script()
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
disconnect_script()
```

</TabItem>
</Tabs>

### running_script_list

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

List the currently running scripts. Note, this will also include the script which is calling this method. Thus the list will never be empty but will always contain at least 1 item. Returns an array of hashes / list of dicts (see [script_get](#script_get) for hash / dict contents).

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
running_script_list(limit = <limit>, offset = <offset>)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
running_script_list(limit: <limit>, offset: <offset>)
```

</TabItem>
</Tabs>

| Parameter | Description                            |
| --------- | -------------------------------------- |
| limit     | Max number to return (default 10)      |
| offset    | Offset into list to return (default 0) |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
running_script_list(limit = 20, offset = 10) # =>  [{'name': '372', 'state': 'spawning', 'shard': 0, 'filename': '__TEMP__/2025_05_02_22_38_53_386_temp.py', 'current_filename': '__TEMP__/2025_05_02_22_38_53_386_temp.py', 'line_no': 0, 'start_line_no': 1, 'end_line_no': None, 'username': 'anonymous', 'user_full_name': 'Anonymous', 'start_time': '2025-05-03T14:34:11Z', 'end_time': None, 'disconnect': False, 'environment': '{}', 'suite_runner': None, 'errors': None, 'pid': None, 'log': None, 'report': None, 'updated_at': 1746282851410918174, 'scope': 'DEFAULT'}]
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
running_script_list(limit: 20, offset: 10) # => [{"name"=>"293", "state"=>"waiting", "shard"=>0, "filename"=>"INST/procedures/collect.rb", "current_filename"=>"INST/procedures/collect.rb", "line_no"=>4, "start_line_no"=>1, "end_line_no"=>nil, "username"=>"anonymous", "user_full_name"=>"Anonymous", "start_time"=>"2025-05-03T04:26:50Z", "end_time"=>nil, "disconnect"=>false, "environment"=>"{}", "suite_runner"=>nil, "errors"=>nil, "pid"=>414, "log"=>nil, "report"=>nil, "updated_at"=>1746246411160414638, "scope"=>"DEFAULT"}]
```

</TabItem>
</Tabs>

### script_get

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Get information on the script with the specified ID. The information returned is the script name (id), state (spawning, init, running, paused, waiting, error, breakpoint, crashed, stopped, completed, completed_errors, killed), shard, filename, current_filename, line_no, start_line_no, end_line_no, username, user_full_name, start_time, end_time, disconnect state, environment variables, suite_runner configuration, errors, pid, log file, report file, update time, and scope.

Possible script states:

- spawning - Not running yet
- init - Initializing
- running - Running
- paused - Paused
- waiting - Waiting (either for a wait or a prompt)
- error - Paused with an error
- breakpoint - Paused with a breakpoing
- crashed - Complete after crashing with an exception
- stopped - Prematurely stopped
- completed - Completed successfully
- completed_errors - Completed but errors occurred while running
- killed - Forcefully killed

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
script_get("<Script Id>")
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
script_get("<Script Id>")
```

</TabItem>
</Tabs>

| Parameter | Description                                     |
| --------- | ----------------------------------------------- |
| Script Id | Script ID returned by [script_run](#script_run) |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
script_get(15) # => {'name': '372', 'state': 'spawning', 'shard': 0, 'filename': '__TEMP__/2025_05_02_22_38_53_386_temp.py', 'current_filename': '__TEMP__/2025_05_02_22_38_53_386_temp.py', 'line_no': 0, 'start_line_no': 1, 'end_line_no': None, 'username': 'anonymous', 'user_full_name': 'Anonymous', 'start_time': '2025-05-03T14:34:11Z', 'end_time': None, 'disconnect': False, 'environment': '{}', 'suite_runner': None, 'errors': None, 'pid': None, 'log': None, 'report': None, 'updated_at': 1746282851410918174, 'scope': 'DEFAULT'}
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
script_get(15) # => {"name"=>"293", "state"=>"waiting", "shard"=>0, "filename"=>"INST/procedures/collect.rb", "current_filename"=>"INST/procedures/collect.rb", "line_no"=>4, "start_line_no"=>1, "end_line_no"=>nil, "username"=>"anonymous", "user_full_name"=>"Anonymous", "start_time"=>"2025-05-03T04:26:50Z", "end_time"=>nil, "disconnect"=>false, "environment"=>"{}", "suite_runner"=>nil, "errors"=>nil, "pid"=>414, "log"=>nil, "report"=>nil, "updated_at"=>1746246411160414638, "scope"=>"DEFAULT"}
```

</TabItem>
</Tabs>

### running_script_stop

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Stop the running script with the specified ID. This is equivalent to clicking the Stop button in the Script Runner GUI.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
running_script_stop("<Script Id>")
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
running_script_stop("<Script Id>")
```

</TabItem>
</Tabs>

| Parameter | Description                                     |
| --------- | ----------------------------------------------- |
| Script Id | Script ID returned by [script_run](#script_run) |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
running_script_stop(15)
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
running_script_stop(15)
```

</TabItem>
</Tabs>

### running_script_pause

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Pause the running script with the specified ID. This is equivalent to clicking the Pause button in the Script Runner GUI.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
running_script_pause("<Script Id>")
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
running_script_pause("<Script Id>")
```

</TabItem>
</Tabs>

| Parameter | Description                                     |
| --------- | ----------------------------------------------- |
| Script Id | Script ID returned by [script_run](#script_run) |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
running_script_pause(15)
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
running_script_pause(15)
```

</TabItem>
</Tabs>

### running_script_retry

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Retry the current line of the running script with the specified ID. This is equivalent to clicking the Retry button in the Script Runner GUI.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
running_script_retry("<Script Id>")
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
running_script_retry("<Script Id>")
```

</TabItem>
</Tabs>

| Parameter | Description                                     |
| --------- | ----------------------------------------------- |
| Script Id | Script ID returned by [script_run](#script_run) |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
running_script_retry(15)
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
running_script_retry(15)
```

</TabItem>
</Tabs>

### running_script_go

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Unpause the running script with the specified ID. This is equivalent to clicking the Go button in the Script Runner GUI.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
running_script_go("<Script Id>")
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
running_script_go("<Script Id>")
```

</TabItem>
</Tabs>

| Parameter | Description                                     |
| --------- | ----------------------------------------------- |
| Script Id | Script ID returned by [script_run](#script_run) |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
running_script_go(15)
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
running_script_go(15)
```

</TabItem>
</Tabs>

### running_script_execute_while_paused

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 6.4.0</span></span>

Perform a goto or execute selection on a running script. Execute selection requires the script to be paused, stopped at a breakpoint, or in error. A goto on a paused script moves execution to the line without running it and stays paused. A goto on a running script jumps to the line and keeps running. Only the user who started the script can call this, and they need permission to edit scripts in its target.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
running_script_execute_while_paused("<Script Id>", "<Script File Path>", <Start Line Number>, <End Line Number>)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
running_script_execute_while_paused("<Script Id>", "<Script File Path>", <Start Line Number>, <End Line Number>)
```

</TabItem>
</Tabs>

| Parameter         | Description                                                                   |
| ----------------- | ----------------------------------------------------------------------------- |
| Script Id         | Script ID returned by [script_run](#script_run)                               |
| Script File Path  | Path to to the script to run ie. "INST/procedures/collect.rb"                 |
| Start Line Number | Line Number to Start At                                                       |
| End Line Number   | Optional - Line Number to End At. If given then execute selection, else goto. |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
# Execute Selection
running_script_execute_while_paused("23", "INST/procedures/myprocedure.rb", 2, 4)
# Goto
running_script_execute_while_paused("33", "INST2/procedures/collect.py", 7)
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
# Execute Selection
running_script_execute_while_paused("23", "INST/procedures/myprocedure.rb", 2, 4)
# Goto
running_script_execute_while_paused("33", "INST2/procedures/collect.py", 7)
```

</TabItem>
</Tabs>

### running_script_step

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Step the running script with the specified ID. This is equivalent to clicking the Step button in the Script Runner GUI's Debug window.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
running_script_step("<Script Id>")
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
running_script_step("<Script Id>")
```

</TabItem>
</Tabs>

| Parameter | Description                                     |
| --------- | ----------------------------------------------- |
| Script Id | Script ID returned by [script_run](#script_run) |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
running_script_step(15)
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
running_script_step(15)
```

</TabItem>
</Tabs>

### running_script_delete

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Force quit the running script with the specified ID. This is equivalent to clicking the Delete button under the Running Scripts in the Script Runner GUI's Script -> Execution Status pane. Note, the 'stop' signal is first sent to the specified script and then the script is forcibly removed. Normally you should use the [running_script_stop](#running_script_stop) method.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
running_script_delete("<Script Id>")
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
running_script_delete("<Script Id>")
```

</TabItem>
</Tabs>

| Parameter | Description                                     |
| --------- | ----------------------------------------------- |
| Script Id | Script ID returned by [script_run](#script_run) |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
running_script_delete(15)
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
running_script_delete(15)
```

</TabItem>
</Tabs>

### completed_script_list

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

List the completed scripts. Returns an array of hashes / list of dicts containing the id, username, script name, script log, and start time.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
completed_script_list(limit = <limit>, offset = <offset>)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
completed_script_list(limit: <limit>, offset: <offset>)
```

</TabItem>
</Tabs>

| Parameter | Description                            |
| --------- | -------------------------------------- |
| limit     | Max number to return (default 10)      |
| offset    | Offset into list to return (default 0) |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
completed_script_list(limit = 10, offset = 0) # => [{'id': 16, 'user': 'Anonymous', 'name': 'INST2/procedures/new_script.py', 'log': 'DEFAULT/tool_logs/sr/20250116/2025_01_16_17_46_22_sr_new_script.txt', 'start': '2025-01-16 17:46:22 +0000'}, ...]
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
completed_script_list(limit: 10, offset: 0) # => [{"id"=>"15", "user"=>"Anonymous", "name"=>"__TEMP__/2025_01_15_17_07_51_568_temp.rb", "log"=>"DEFAULT/tool_logs/sr/20250116/2025_01_16_00_28_43_sr_2025_01_15_17_07_51_568_temp.txt", "start"=>"2025-01-16 00:28:43 +0000"}, ...]
```

</TabItem>
</Tabs>

## Script Runner Settings

These methods allow the user to control various Script Runner settings.

### set_line_delay

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

This method sets the line delay in script runner.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
set_line_delay(<Delay>)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
set_line_delay(<Delay>)
```

</TabItem>
</Tabs>

| Parameter | Description                                                                                                   |
| --------- | ------------------------------------------------------------------------------------------------------------- |
| Delay     | The amount of time script runner will wait between lines when executing a script, in seconds. Should be ≥ 0.0 |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
set_line_delay(0.0)
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
set_line_delay(0.0)
```

</TabItem>
</Tabs>

### get_line_delay

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

The method gets the line delay that script runner is currently using.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
curr_line_delay = get_line_delay()
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
curr_line_delay = get_line_delay()
```

</TabItem>
</Tabs>

### set_max_output

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.1.0</span></span>

This method sets the maximum number of characters to display in Script Runner output before truncating. Default is 50,000 characters.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
set_max_output(<Characters>)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
set_max_output(<Characters>)
```

</TabItem>
</Tabs>

| Parameter  | Description                                      |
| ---------- | ------------------------------------------------ |
| Characters | Number of characters to output before truncating |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
set_max_output(100)
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
set_max_output(100)
```

</TabItem>
</Tabs>

### get_max_output

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.1.0</span></span>

The method gets the maximum number of characters to display in Script Runner output before truncating. Default is 50,000 characters.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
print(get_max_output()) # => 50000
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
puts get_max_output() # => 50000
```

</TabItem>
</Tabs>

### disable_instrumentation

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Disables instrumentation for a block of code (line highlighting and exception catching). This is especially useful for speeding up loops that are very slow if lines are instrumented.
Consider breaking code like this into a separate file and using either require/load to read the file for the same effect while still allowing errors to be caught by your script.

:::warning[Use with Caution]
Disabling instrumentation will cause any error that occurs while disabled to cause your script to completely stop.
:::

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
with disable_instrumentation():
    for x in range(1000):
        # Don't want this to have to highlight 1000 times
        pass
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
disable_instrumentation do
  1000.times do
    # Don't want this to have to highlight 1000 times
  end
end
```

</TabItem>
</Tabs>

## Script Runner Suites

Creating Script Runner suites utilizes APIs to add groups to the defined suites. For more information please see [running script suites](../tools/script-runner.md#running-script-suites).

### add_group

<span class="since-heading"><span class="badge badge--warning">Script Runner only</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Adds all of a group's methods to the suite, including setup, teardown, and all the methods starting with 'script\_' or 'test\_'.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
add_group(<Group Class>)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
add_group(<Group Class>)
```

</TabItem>
</Tabs>

| Parameter   | Description |
| ----------- | ----------- |
| Group Class | Name of the previously defined class which inherits from the OpenC3 Group class. The Ruby API passes a String with the name of the group. The Python API passes the Group class directly. |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
from openc3.script import *
from openc3.script.suite import Group, Suite

class ExampleGroup(Group):
    def script_1(self):
        # Insert test code here ...
        pass
class WrapperGroup(Group):
    def setup(self):
        # Insert test code here ...
        pass
    def my_method(self):
        # Insert test code here ...
        pass
    def teardown(self):
        # Insert test code here ...
        pass
class MySuite(Suite):
    def __init__(self):
        super().__init__()
        self.add_group(ExampleGroup)
        self.add_group_setup(WrapperGroup)
        self.add_script(WrapperGroup, 'my_method')
        self.add_group_teardown(WrapperGroup)
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
load 'openc3/script/suite.rb'

class ExampleGroup < OpenC3::Group
  def script_1
    # Insert test code here ...
  end
end
class WrapperGroup < OpenC3::Group
  def setup
    # Insert test code here ...
  end
  def my_method
    # Insert test code here ...
  end
  def teardown
    # Insert test code here ...
  end
end

class MySuite < OpenC3::Suite
  def initialize
    super()
    add_group('ExampleGroup')
    add_group_setup('WrapperGroup')
    add_script('WrapperGroup', 'my_method')
    add_group_teardown('WrapperGroup')
  end
end
```

</TabItem>
</Tabs>

### add_group_setup

<span class="since-heading"><span class="badge badge--warning">Script Runner only</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Adds just the setup method defined in the group class to the suite.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
add_group_setup(<Group Class>)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
add_group_setup(<Group Class>)
```

</TabItem>
</Tabs>

| Parameter   | Description |
| ----------- | ----------- |
| Group Class | Name of the previously defined class which inherits from the OpenC3 Group class. The Ruby API passes a String with the name of the group. The Python API passes the Group class directly. |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
class MySuite(Suite):
    def __init__(self):
        super().__init__()
        self.add_group_setup(WrapperGroup)
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
class MySuite < OpenC3::Suite
  def initialize
    super()
    add_group_setup('WrapperGroup')
  end
end
```

</TabItem>
</Tabs>

### add_group_teardown

<span class="since-heading"><span class="badge badge--warning">Script Runner only</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Adds just the teardown method defined in the group class to the suite.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
add_group_teardown(<Group Class>)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
add_group_teardown(<Group Class>)
```

</TabItem>
</Tabs>

| Parameter   | Description |
| ----------- | ----------- |
| Group Class | Name of the previously defined class which inherits from the OpenC3 Group class. The Ruby API passes a String with the name of the group. The Python API passes the Group class directly. |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
class MySuite(Suite):
    def __init__(self):
        super().__init__()
        self.add_group_teardown(WrapperGroup)
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
class MySuite < OpenC3::Suite
  def initialize
    super()
    add_group_teardown('WrapperGroup')
  end
end
```

</TabItem>
</Tabs>

### add_script

<span class="since-heading"><span class="badge badge--warning">Script Runner only</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Adds an individual method to the suite. NOTE: add_script can add any method including those not named with 'script\_' or 'test\_'.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
add_script(<Group Class>, <Method>)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
add_script(<Group Class>, <Method>)
```

</TabItem>
</Tabs>

| Parameter   | Description |
| ----------- | ----------- |
| Group Class | Name of the previously defined class which inherits from the OpenC3 Group class. The Ruby API passes a String with the name of the group. The Python API passes the Group class directly. |
| Method | Name of the method in the OpenC3 Group class. The Ruby API passes a String with the name of the method. The Python API passes the Group class directly. |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
class MySuite(Suite):
    def __init__(self):
        super().__init__()
        self.add_script(WrapperGroup, 'my_method')
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
class MySuite < OpenC3::Suite
  def initialize
    super()
    add_script('WrapperGroup', 'my_method')
  end
end
```

</TabItem>
</Tabs>

## Timelines

The Timelines API allows you to manipulate Calendar timelines. Calendar is a COSMOS Enterprise tool.

### list_timelines

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.12.0</span></span>

Returns all the timelines in an array of hashes / list of dicts.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
timelihes = list_timelines() # =>
# [{'name': 'Mine', 'color': '#e67643', 'execute': True, 'shard': 0, 'scope': 'DEFAULT', 'updated_at': 1737124024123643504}]
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
timelines = list_timelines() # =>
# [{"name"=>"Mine", "color"=>"#e67643", "execute"=>true, "shard"=>0, "scope"=>"DEFAULT", "updated_at"=>1737124024123643504}]
```

</TabItem>
</Tabs>

### create_timeline

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.12.0</span></span>

Create a new timeline in Calendar which can hold activities.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
create_timeline(name, color=None)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
create_timeline(name, color: nil)
```

</TabItem>
</Tabs>

| Parameter | Description                                                                                   |
| --------- | --------------------------------------------------------------------------------------------- |
| name      | Name of the timeline                                                                          |
| color     | Color of the timeline. Must be given as a hex value, e.g. #FF0000. Default is a random color. |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
tl = create_timeline("Other", color="#FF0000") # =>
# {'name': 'Other', 'color': '#FF0000', 'execute': True, 'shard': 0, 'scope': 'DEFAULT', 'updated_at': 1737126348971941923}
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
tl = create_timeline("Mine") # =>
# {"name"=>"Mine", "color"=>"#e67643", "execute"=>true, "shard"=>0, "scope"=>"DEFAULT", "updated_at"=>1737124024123643504}
```

</TabItem>
</Tabs>

### get_timeline

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.12.0</span></span>

Get information about an existing timeline.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
get_timeline(name)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
get_timeline(name)
```

</TabItem>
</Tabs>

| Parameter | Description          |
| --------- | -------------------- |
| name      | Name of the timeline |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
tl = get_timeline("Other") # =>
# {'name': 'Other', 'color': '#FF0000', 'execute': True, 'shard': 0, 'scope': 'DEFAULT', 'updated_at': 1737126348971941923}
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
tl = get_timeline("Mine") # =>
# {"name"=>"Mine", "color"=>"#e67643", "execute"=>true, "shard"=>0, "scope"=>"DEFAULT", "updated_at"=>1737124024123643504}
```

</TabItem>
</Tabs>

### set_timeline_color

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.12.0</span></span>

Set the displayed color for an existing timeline.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
set_timeline_color(name, color)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
set_timeline_color(name, color)
```

</TabItem>
</Tabs>

| Parameter | Description                                                        |
| --------- | ------------------------------------------------------------------ |
| name      | Name of the timeline                                               |
| color     | Color of the timeline. Must be given as a hex value, e.g. #FF0000. |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
set_timeline_color("Mine", "#4287f5")
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
set_timeline_color("Mine", "#4287f5")
```

</TabItem>
</Tabs>

### delete_timeline

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.12.0</span></span>

Delete an existing timeline. Timelines with activities can only be deleted by passing force = true.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
delete_timeline(name, force=False)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
delete_timeline(name, force: false)
```

</TabItem>
</Tabs>

| Parameter | Description                                                            |
| --------- | ---------------------------------------------------------------------- |
| name      | Name of the timeline                                                   |
| force     | Whether to delete the timeline if it has activities. Default is false. |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
delete_timeline("Other", force=True)
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
delete_timeline("Mine", force: true)
```

</TabItem>
</Tabs>

### create_timeline_activity

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.12.0</span></span>

Create an activity on an existing timeline. Activities can be one of COMMAND, SCRIPT, or RESERVE. Activities have a start and stop time and commands and scripts take data on the command or script to execute.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
create_timeline_activity(name, kind, start, stop, data={})
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
create_timeline_activity(name, kind:, start:, stop:, data: {})
```

</TabItem>
</Tabs>

| Parameter | Description                                                                                                                                               |
| --------- | --------------------------------------------------------------------------------------------------------------------------------------------------------- |
| name      | Name of the timeline                                                                                                                                      |
| kind      | Type of the activity. One of COMMAND, SCRIPT, or RESERVE.                                                                                                 |
| start     | Start time of the activity. Time / datetime instance.                                                                                                     |
| stop      | Stop time of the activity. Time / datetime instance.                                                                                                      |
| data      | Hash / dict of data for COMMAND or SCRIPT type. Default is empty hash / dict. Valid keys are described [below](#create_timeline_activity-data-parameter). |
| scope     | Scope of the activity. Default is the OPENC3_SCOPE, usually "DEFAULT". Must be the containing scope of the timeline specified by the `name` parameter.    |

#### create_timeline_activity data parameter

| Key         | Value                                                                                                                                                                  |
| ----------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| username    | Username to display as the creator of the activity. Default is "operator".                                                                                             |
| customTitle | Custom title to display for the activity. Default is empty string which results in no custom title being shown.                                                        |
| notes       | Notes to display for the activity. Default is empty string, which results in no notes being shown.                                                                     |
| command     | Command to execute for COMMAND type activities.                                                                                                                        |
| script      | Script to execute for SCRIPT type activities. Should be given as the path to the script file to run, starting with the target name, e.g. "INST/procedures/collect.rb". |
| environment | Array of environment variable key/value pairs to set for SCRIPT type activities, e.g. `[{key: "USER", value: "JASON"}]`                                                |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
now = datetime.now(UTC)
start = now + timedelta(hours=1)
stop = start + timedelta(hours=1)
act = create_timeline_activity("PythonTL", kind="RESERVE", start=start, stop=stop) # =>
# {'name': 'PythonTL', 'updated_at': 1737129305507111708, 'start': 1737132902, 'stop': 1737136502,
#  'kind': 'reserve', 'data': {'username': 'operator'},
#  'scope': 'DEFAULT', 'fulfillment': False, 'uuid': '46328378-ed78-4719-ad70-e84951a196fd',
#  'events': [{'time': 1737129305, 'event': 'created'}], 'recurring': {}}
act = create_timeline_activity("PythonTL", kind="COMMAND", start=start, stop=stop,
    data={'command': "INST COLLECT with TYPE NORMAL, DURATION 5, TEMP 10"}) # =>
# {'name': 'PythonTL', 'updated_at': 1737129508886643928, 'start': 1737133108, 'stop': 1737136708,
#  'kind': 'command', 'data': {'command': 'INST COLLECT with TYPE NORMAL, DURATION 5, TEMP 10', 'username': 'operator'},
#  'scope': 'DEFAULT', 'fulfillment': False, 'uuid': 'cddbf034-ccdd-4c36-91c2-2653a39b06a5',
#  'events': [{'time': 1737129508, 'event': 'created'}], 'recurring': {}}
start = now + timedelta(hours=2)
stop = start + timedelta(hours=1)
act = create_timeline_activity("PythonTL", kind="SCRIPT", start=start, stop=stop,
  data={'environment': [{'key': "USER", 'value': "JASON"}], 'script': "INST2/procedures/checks.py"}) # =>
# {'name': 'PythonTL', 'updated_at': 1737129509288571345, 'start': 1737136708, 'stop': 1737140308,
#  'kind': 'script', 'data': {'environment': [{'key': 'USER', 'value': 'JASON'}], 'script': 'INST2/procedures/checks.py', 'username': 'operator'},
#  'scope': 'DEFAULT', 'fulfillment': False, 'uuid': '4f8d791b-b138-4383-b5ec-85c28b2bea20',
#  'events': [{'time': 1737129509, 'event': 'created'}], 'recurring': {}}
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
now = Time.now()
start = now + 3600
stop = start + 3600
act = create_timeline_activity("RubyTL", kind: "RESERVE", start: start, stop: stop) # =>
# { "name"=>"RubyTL", "updated_at"=>1737128705034982375, "start"=>1737132303, "stop"=>1737135903,
#   "kind"=>"reserve", "data"=>{"username"=>"operator"},
#   "scope"=>"DEFAULT", "fulfillment"=>false, "uuid"=>"5f373846-eb6c-43cd-97bd-cca19a8ffb04",
#   "events"=>[{"time"=>1737128705, "event"=>"created"}], "recurring"=>{}}
act = create_timeline_activity("RubyTL", kind: "COMMAND", start: start, stop: stop,
    data: {command: "INST COLLECT with TYPE NORMAL, DURATION 5, TEMP 10"}) # =>
# { "name"=>"RubyTL", "updated_at"=>1737128761316084471, "start"=>1737132303, "stop"=>1737135903,
#   "kind"=>"command", "data"=>{"command"=>"INST COLLECT with TYPE NORMAL, DURATION 5, TEMP 10", "username"=>"operator"},
#   "scope"=>"DEFAULT", "fulfillment"=>false, "uuid"=>"cdb661b4-a65b-44e7-95e2-5e1dba80c782",
#   "events"=>[{"time"=>1737128761, "event"=>"created"}], "recurring"=>{}}
act = create_timeline_activity("RubyTL", kind: "SCRIPT", start: start, stop: stop,
  data: {environment: [{key: "USER", value: "JASON"}], script: "INST/procedures/checks.rb"}) # =>
# { "name"=>"RubyTL", "updated_at"=>1737128791047885970, "start"=>1737135903, "stop"=>1737139503,
#   "kind"=>"script", "data"=>{"environment"=>[{"key"=>"USER", "value"=>"JASON"}], "script"=>"INST/procedures/checks.rb", "username"=>"operator"},
#   "scope"=>"DEFAULT", "fulfillment"=>false, "uuid"=>"70426e3d-6313-4897-b159-6e5cd94ace1d",
#   "events"=>[{"time"=>1737128791, "event"=>"created"}], "recurring"=>{}}
```

</TabItem>
</Tabs>

### update_timeline_activity

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span></span>

Update an existing timeline activity. The activity is identified by its timeline name and current start time (id). All fields (kind, start, stop, data) are replaced with the provided values.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
update_timeline_activity(name, id, kind, start, stop, uuid, data={})
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
update_timeline_activity(name, id:, kind:, start:, stop:, uuid:, data: {})
```

</TabItem>
</Tabs>

| Parameter | Description                                                                                                                                     |
| --------- | ----------------------------------------------------------------------------------------------------------------------------------------------- |
| name      | Name of the timeline                                                                                                                            |
| id        | The current start time / score of the activity to update (integer, Unix seconds).                                                               |
| kind      | Type of the activity. One of COMMAND, SCRIPT, or RESERVE.                                                                                       |
| start     | New start time of the activity. Time / datetime instance.                                                                                       |
| stop      | New stop time of the activity. Time / datetime instance.                                                                                        |
| uuid      | UUID of the activity.                                                                                                                           |
| data      | Hash / dict of data for the activity. Default is empty hash / dict. Valid keys are described [above](#create_timeline_activity-data-parameter). |
| scope     | Scope of the activity. Must be the containing scope of the timeline specified by the `name` parameter.                                          |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
# First create an activity
now = datetime.now(UTC)
start = now + timedelta(hours=1)
stop = start + timedelta(hours=1)
act = create_timeline_activity("PythonTL", kind="COMMAND", start=start, stop=stop,
    data={'command': "INST COLLECT with TYPE NORMAL, DURATION 5"})

# Update the activity with a new custom title, notes, and extended stop time
new_stop = stop + timedelta(minutes=30)
updated = update_timeline_activity("PythonTL",
    id=act['start'],
    kind="COMMAND", start=start, stop=new_stop,
    uuid=act['uuid'],
    data={'command': "INST COLLECT with TYPE NORMAL, DURATION 10",
          'customTitle': "Extended Collection",
          'notes': "Duration extended per ops request"})
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
# First create an activity
now = Time.now()
start = now + 3600
stop = start + 3600
act = create_timeline_activity("RubyTL", kind: "COMMAND", start: start, stop: stop,
  data: {command: "INST COLLECT with TYPE NORMAL, DURATION 5"})

# Update the activity with a new custom title, notes, and extended stop time
new_stop = stop + 1800
updated = update_timeline_activity("RubyTL",
  id: act['start'],
  kind: "COMMAND", start: start, stop: new_stop,
  uuid: act['uuid'],
  data: {command: "INST COLLECT with TYPE NORMAL, DURATION 10",
         customTitle: "Extended Collection",
         notes: "Duration extended per ops request"})
```

</TabItem>
</Tabs>

### get_timeline_activity

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.12.0</span></span>

Get an existing timeline activity.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
get_timeline_activity(name, start, uuid)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
get_timeline_activity(name, start, uuid)
```

</TabItem>
</Tabs>

| Parameter | Description                                           |
| --------- | ----------------------------------------------------- |
| name      | Name of the timeline                                  |
| start     | Start time of the activity. Time / datetime instance. |
| uuid      | UUID of the activity                                  |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
act = get_timeline_activity("PythonTL", 1737133108, "cddbf034-ccdd-4c36-91c2-2653a39b06a5") # =>
# {'name': 'PythonTL', 'updated_at': 1737129508886643928, 'start': 1737133108, 'stop': 1737136708,
#  'kind': 'command', 'data': {'command': 'INST COLLECT with TYPE NORMAL, DURATION 5, TEMP 10', 'username': 'operator'},
#  'scope': 'DEFAULT', 'fulfillment': False, 'uuid': 'cddbf034-ccdd-4c36-91c2-2653a39b06a5',
#  'events': [{'time': 1737129508, 'event': 'created'}], 'recurring': {}}
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
act = get_timeline_activity("RubyTL", 1737132303, "cdb661b4-a65b-44e7-95e2-5e1dba80c782") # =>
# { "name"=>"RubyTL", "updated_at"=>1737128761316084471, "start"=>1737132303, "stop"=>1737135903,
#   "kind"=>"command", "data"=>{"command"=>"INST COLLECT with TYPE NORMAL, DURATION 5, TEMP 10", "username"=>"operator"},
#   "scope"=>"DEFAULT", "fulfillment"=>false, "uuid"=>"cdb661b4-a65b-44e7-95e2-5e1dba80c782",
#   "events"=>[{"time"=>1737128761, "event"=>"created"}], "recurring"=>{}}
```

</TabItem>
</Tabs>

### get_timeline_activities

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.12.0</span></span>

Get a range of timeline activities between start and stop time. If called without a start / stop time it defaults to 1 week before "now" up to 1 week from "now" (2 weeks total).

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
get_timeline_activities(name, start=None, stop=None, limit=None)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
get_timeline_activities(name, start: nil, stop: nil, limit: nil)
```

</TabItem>
</Tabs>

| Parameter | Description                                                                         |
| --------- | ----------------------------------------------------------------------------------- |
| name      | Name of the timeline                                                                |
| start     | Start time of the activities. Time / datetime instance. Defaults to 7 days ago.     |
| stop      | Stop time of the activities. Time / datetime instance. Defaults to 7 days from now. |
| limit     | Maximum number of activities to return. Default is 1 per minute of the time range.  |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
now = datetime.now(UTC)
acts = get_timeline_activities("PythonTL", start=now - timedelta(hours=2), stop=now, limit=1000) # =>
# [{ "name"=>"PythonTL", ... }, { "name"=>"PythonTL", ... }]
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
acts = get_timeline_activities("RubyTL", start: Time.now() - 3600, stop: Time.now(), limit: 1000) # =>
# [{ "name"=>"RubyTL", ... }, { "name"=>"RubyTL", ... }]
```

</TabItem>
</Tabs>

### delete_timeline_activity

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.12.0</span></span>

Delete an existing timeline activity.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
delete_timeline_activity(name, start, uuid, recurring=False)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
delete_timeline_activity(name, start, uuid, recurring: false)
```

</TabItem>
</Tabs>

| Parameter | Description                                                                                                                                                              |
| --------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| name      | Name of the timeline                                                                                                                                                     |
| start     | Start time of the activity. Time / datetime instance.                                                                                                                    |
| uuid      | UUID of the activity, or the recurring group UUID (the activity's `recurring` `uuid`) when `recurring` is true                                                           |
| recurring | Whether to also delete every activity in the same recurring group. `start` must be the start of an occurrence that still exists. Default is false. (Since 7.6.0) |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
delete_timeline_activity("PythonTL", 1737133108, "cddbf034-ccdd-4c36-91c2-2653a39b06a5")
# Delete every activity in a recurring group using an existing occurrence and the group UUID
activity = next(act for act in get_timeline_activities("PythonTL") if act["recurring"].get("uuid"))
delete_timeline_activity("PythonTL", activity["start"], activity["recurring"]["uuid"], recurring=True)
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
delete_timeline_activity("RubyTL", 1737132303, "cdb661b4-a65b-44e7-95e2-5e1dba80c782")
# Delete every activity in a recurring group using an existing occurrence and the group UUID
activity = get_timeline_activities("RubyTL").find { |act| act['recurring']['uuid'] }
delete_timeline_activity("RubyTL", activity['start'], activity['recurring']['uuid'], recurring: true)
```

</TabItem>
</Tabs>

## Settings

COSMOS has several settings typically accessed through the Admin Settings tab. These APIs allow programmatic access to those same settings.

### list_settings

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Return all the current COSMOS setting name. These are the names that should be used in the other APIs.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
print(list_settings()) # => ['pypi_url', 'rubygems_url', 'source_url', 'version']
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
puts list_settings() # => ["pypi_url", "rubygems_url", "source_url", "version"]
```

</TabItem>
</Tabs>

### get_all_settings

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Return all the current COSMOS settings along with their values.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
settings = get_all_settings() # =>
# { 'version': {'name': 'version', 'data': '5.11.4-beta0', 'updated_at': 1698074299509456507},
#   'pypi_url': {'name': 'pypi_url', 'data': 'https://pypi.org', 'updated_at': 1698026776574347007},
#   'rubygems_url': {'name': 'rubygems_url', 'data': 'https://rubygems.org', 'updated_at': 1698026776574105465},
#   'source_url': {'name': 'source_url', 'data': 'https://github.com/OpenC3/cosmos', 'updated_at': 1698026776573904132} }
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
settings = get_all_settings() # =>
# { "version"=>{"name"=>"version", "data"=>"5.11.4-beta0", "updated_at"=>1698074299509456507},
#   "pypi_url"=>{"name"=>"pypi_url", "data"=>"https://pypi.org", "updated_at"=>1698026776574347007},
#   "rubygems_url"=>{"name"=>"rubygems_url", "data"=>"https://rubygems.org", "updated_at"=>1698026776574105465},
#   "source_url"=>{"name"=>"source_url", "data"=>"https://github.com/OpenC3/cosmos", "updated_at"=>1698026776573904132} }
```

</TabItem>
</Tabs>

### get_setting, get_settings

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Return the data from the given COSMOS setting. Returns nil (Ruby) or None (Python) if the setting does not exist.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
get_setting(<Setting Name>)
get_settings(<Setting Name1>, <Setting Name2>, ...)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
get_setting(<Setting Name>)
get_settings(<Setting Name1>, <Setting Name2>, ...)
```

</TabItem>
</Tabs>

| Parameter    | Description                   |
| ------------ | ----------------------------- |
| Setting Name | Name of the setting to return |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
setting = get_setting('version') # => '5.11.4-beta0'
setting = get_setting('version', 'rubygems_url') # => ['5.11.4-beta0', 'https://rubygems.org']
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
setting = get_setting('version') # => "5.11.4-beta0"
setting = get_settings('version', 'rubygems_url') # => ["5.11.4-beta0", "https://rubygems.org"]
```

</TabItem>
</Tabs>

### set_setting

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Sets the given setting value.

:::note[Admin Password Required]
This API is only accessible externally (not within Script Runner) and requires the admin password.
:::

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
set_setting(<Setting Name>, <Setting Value>)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
set_setting(<Setting Name>, <Setting Value>)
```

</TabItem>
</Tabs>

| Parameter     | Description                   |
| ------------- | ----------------------------- |
| Setting Name  | Name of the setting to change |
| Setting Value | Setting value to set          |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
set_setting('pypi_url', 'https://mypypiserver')
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
set_setting('rubygems_url', 'https://mygemserver')
```

</TabItem>
</Tabs>

## Configuration

Many COSMOS tools have the ability to load and save a configuration. These APIs allow you to programmatically load and save the configuration.

### config_tool_names

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.12.0</span></span>

List all the configuration tool names which are used as the first parameter in the other APIs.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
names = config_tool_names() # => ['telemetry_grapher', 'data_viewer']
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
names = config_tool_names() # => ["telemetry_grapher", "data_viewer"]
```

</TabItem>
</Tabs>

### list_configs

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

List all the saved configuration names under the given tool name.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
list_configs(<Tool Name>)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
list_configs(<Tool Name>)
```

</TabItem>
</Tabs>

| Parameter | Description                                           |
| --------- | ----------------------------------------------------- |
| Tool Name | Name of the tool to retrieve configuration names from |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
configs = list_configs('telemetry_grapher') # => ['adcs', 'temps']
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
configs = list_configs('telemetry_grapher') # => ['adcs', 'temps']
```

</TabItem>
</Tabs>

### load_config

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Load a particular tool configuration.

:::note[Tool Configuration]
Tool configurations are not fully documented and subject to change between releases. Only modify values returned by load_config and do not change any keys.
:::

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
load_config(<Tool Name>, <Configuration Name>)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
load_config(<Tool Name>, <Configuration Name>)
```

</TabItem>
</Tabs>

| Parameter          | Description               |
| ------------------ | ------------------------- |
| Tool Name          | Name of the tool          |
| Configuration Name | Name of the configuration |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
config = load_config('telemetry_grapher', 'adcs') # =>
# [ {
#   "items": [
#     {
#       "targetName": "INST",
#       "packetName": "ADCS",
#       "itemName": "CCSDSVER",
# ...
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
config = load_config('telemetry_grapher', 'adcs') # =>
# [ {
#   "items": [
#     {
#       "targetName": "INST",
#       "packetName": "ADCS",
#       "itemName": "CCSDSVER",
# ...
```

</TabItem>
</Tabs>

### save_config

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Save a particular tool configuration.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
save_config(<Tool Name>, <Configuration Name>, local_mode)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
save_config(<Tool Name>, <Configuration Name>, local_mode)
```

</TabItem>
</Tabs>

| Parameter          | Description                                     |
| ------------------ | ----------------------------------------------- |
| Tool Name          | Name of the tool                                |
| Configuration Name | Name of the configuration                       |
| local_mode         | Whether to save the configuration in local mode |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
save_config('telemetry_grapher', 'adcs', config)
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
save_config('telemetry_grapher', 'adcs', config)
```

</TabItem>
</Tabs>

### delete_config

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.0.0</span></span>

Delete a particular tool configuration.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
delete_config(<Tool Name>, <Configuration Name>, local_mode)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
delete_config(<Tool Name>, <Configuration Name>, local_mode)
```

</TabItem>
</Tabs>

| Parameter          | Description                                       |
| ------------------ | ------------------------------------------------- |
| Tool Name          | Name of the tool                                  |
| Configuration Name | Name of the configuration                         |
| local_mode         | Whether to delete the configuration in local mode |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
delete_config('telemetry_grapher', 'adcs')
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
delete_config('telemetry_grapher', 'adcs')
```

</TabItem>
</Tabs>

## Offline Access

An offline access token is required to execute scripts in COSMOS Enterprise. These methods support client side creation, testing, and setting of the offline_access_token.

### initialize_offline_access

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 6.3.0</span></span>

Creates and sets the offline access token for the user. Note: calling this method is required before executing any api methods that require an offline access token like script_run (Enterprise Only). This method must be called OUTSIDE of ScriptRunner as it is needed in order to start a script in the first place.

In Enterprise, the `OPENC3_API_USER` and `OPENC3_API_PASSWORD` environment variables must be set for the `initialize_offline_access` to generate a token. This API user must also be a valid user with the respective permissions setup in Keycloak. These two variables are not in the `.env` by default, and should not be as they contain sensitive information.

Depending on your deployment environment, there are several ways Secrets can be managed. In a Kubernetes deployment, [Secretes](https://kubernetes.io/docs/concepts/configuration/secret/) can be configured, or dynamically managed by a separate secrets management tool like [HashiCorp Vault](https://github.com/hashicorp/vault) or [AWS Secrets Manager](https://aws.amazon.com/secrets-manager/).

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
initialize_offline_access(scope=OPENC3_SCOPE)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
initialize_offline_access(scope: $openc3_scope)
```

</TabItem>
</Tabs>

| Parameter | Description                                                              |
| --------- | ------------------------------------------------------------------------ |
| scope     | Scope to set the offline access token in. Defaults to the current scope. |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
# First setup environment variables. See examples/external_script.py
initialize_offline_access()
script_run("INST2/procedures/collect.py")
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
# First setup environment variables. See examples/external_script.rb
initialize_offline_access()
script_run("INST/procedures/collect.rb")
```

</TabItem>
</Tabs>

### offline_access_needed

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.2.0</span></span>

Returns true if the user needs to generate an offline access token. Note this will only be true if the user is at least authorized to view scripts, otherwise it will always be false if script_view permission is not available for the user.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
result = offline_access_needed() # => False
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
result = offline_access_needed() # => true
```

</TabItem>
</Tabs>

### set_offline_access

<span class="since-heading"><span class="badge badge--primary">openc3.api</span> <span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 5.2.0</span></span>

Sets the offline access token in the backend. Note: You probably don't need to call this method directly, as it will be called by initialize_offline_access().

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
set_offline_access(offline_access_token)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
set_offline_access(offline_access_token)
```

</TabItem>
</Tabs>

| Parameter            | Description                                                                    |
| -------------------- | ------------------------------------------------------------------------------ |
| offline_access_token | Keycloak generated refresh token that contains the offline_access openid scope |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
set_offline_access(offline_access_token)
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
set_offline_access(offline_access_token)
```

</TabItem>
</Tabs>

## Autonomic

Autonomic provides automated reactions to telemetry conditions through triggers and reactions. These methods allow you to manage autonomic groups, triggers, and reactions programmatically.

### autonomic_group_list

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 6.4.2</span></span>

Returns a list of all autonomic groups.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
autonomic_group_list(scope=None)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
autonomic_group_list(scope: $openc3_scope)
```

</TabItem>
</Tabs>

| Parameter | Description                    |
| --------- | ------------------------------ |
| scope     | Scope to operate in (optional) |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
groups = autonomic_group_list()
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
groups = autonomic_group_list()
```

</TabItem>
</Tabs>

### autonomic_group_create

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 6.4.2</span></span>

Creates a new autonomic group.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
autonomic_group_create(name, scope=None)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
autonomic_group_create(name, scope: $openc3_scope)
```

</TabItem>
</Tabs>

| Parameter | Description                    |
| --------- | ------------------------------ |
| name      | Name of the group to create    |
| scope     | Scope to operate in (optional) |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
group = autonomic_group_create("SAFETY")
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
group = autonomic_group_create("SAFETY")
```

</TabItem>
</Tabs>

### autonomic_group_show

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 6.4.2</span></span>

Shows details about a specific autonomic group.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
autonomic_group_show(name, scope=None)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
autonomic_group_show(name, scope: $openc3_scope)
```

</TabItem>
</Tabs>

| Parameter | Description                    |
| --------- | ------------------------------ |
| name      | Name of the group              |
| scope     | Scope to operate in (optional) |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
group_info = autonomic_group_show("SAFETY")
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
group_info = autonomic_group_show("SAFETY")
```

</TabItem>
</Tabs>

### autonomic_group_destroy

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 6.4.2</span></span>

Destroys an autonomic group.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
autonomic_group_destroy(name, scope=None)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
autonomic_group_destroy(name, scope: $openc3_scope)
```

</TabItem>
</Tabs>

| Parameter | Description                    |
| --------- | ------------------------------ |
| name      | Name of the group to destroy   |
| scope     | Scope to operate in (optional) |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
autonomic_group_destroy("SAFETY")
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
autonomic_group_destroy("SAFETY")
```

</TabItem>
</Tabs>

### autonomic_trigger_list

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 6.4.2</span></span>

Returns a list of triggers in a specific group.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
autonomic_trigger_list(group='DEFAULT', scope=None)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
autonomic_trigger_list(group: 'DEFAULT', scope: $openc3_scope)
```

</TabItem>
</Tabs>

| Parameter | Description                                      |
| --------- | ------------------------------------------------ |
| group     | Group to list triggers from (default: 'DEFAULT') |
| scope     | Scope to operate in (optional)                   |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
triggers = autonomic_trigger_list(group="SAFETY")
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
triggers = autonomic_trigger_list(group: "SAFETY")
```

</TabItem>
</Tabs>

### autonomic_trigger_create

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 6.4.2</span></span>

Creates a new trigger with the specified condition.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
autonomic_trigger_create(left, operator, right, group='DEFAULT', scope=None)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
autonomic_trigger_create(left:, operator:, right:, group: 'DEFAULT', scope: $openc3_scope)
```

</TabItem>
</Tabs>

| Parameter | Description                                                 |
| --------- | ----------------------------------------------------------- |
| left      | Left side of the trigger condition                          |
| operator  | Comparison operator (e.g. &gt;, &lt;, ==, !=, &gt;=, &lt;=) |
| right     | Right side of the trigger condition                         |
| group     | Group to create the trigger in (default: 'DEFAULT')         |
| scope     | Scope to operate in (optional)                              |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
left = {
    "type": "item",
    "target": "INST",
    "packet": "HEALTH_STATUS",
    "item": "TEMP1",
    "valueType": "CONVERTED",
}
operator = ">"
right = {
    "type": "float",
    "float": 0,
}
trigger = autonomic_trigger_create(left=left, operator=operator, right=right, group="SAFETY")
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
# Create a test trigger
left = {
  type: "item",
  target: "INST",
  packet: "HEALTH_STATUS",
  item: "TEMP1",
  valueType: "CONVERTED",
}
operator = ">"
right = {
  type: "float",
  float: 0,
}
trigger = autonomic_trigger_create(left: left, operator: operator, right: right, group: "SAFETY")
```

</TabItem>
</Tabs>

### autonomic_trigger_show

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 6.4.2</span></span>

Shows details about a specific trigger.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
autonomic_trigger_show(name, group='DEFAULT', scope=None)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
autonomic_trigger_show(name, group: 'DEFAULT', scope: $openc3_scope)
```

</TabItem>
</Tabs>

| Parameter | Description                                       |
| --------- | ------------------------------------------------- |
| name      | Name of the trigger                               |
| group     | Group the trigger belongs to (default: 'DEFAULT') |
| scope     | Scope to operate in (optional)                    |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
trigger_info = autonomic_trigger_show("TRIG1", group="SAFETY")
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
trigger_info = autonomic_trigger_show("TRIG1", group: "SAFETY")
```

</TabItem>
</Tabs>

### autonomic_trigger_enable

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 6.4.2</span></span>

Enables a trigger.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
autonomic_trigger_enable(name, group='DEFAULT', scope=None)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
autonomic_trigger_enable(name, group: 'DEFAULT', scope: $openc3_scope)
```

</TabItem>
</Tabs>

| Parameter | Description                                       |
| --------- | ------------------------------------------------- |
| name      | Name of the trigger to enable                     |
| group     | Group the trigger belongs to (default: 'DEFAULT') |
| scope     | Scope to operate in (optional)                    |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
autonomic_trigger_enable("TRIG1", group="SAFETY")
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
autonomic_trigger_enable("TRIG1", group: "SAFETY")
```

</TabItem>
</Tabs>

### autonomic_trigger_disable

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 6.4.2</span></span>

Disables a trigger.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
autonomic_trigger_disable(name, group='DEFAULT', scope=None)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
autonomic_trigger_disable(name, group: 'DEFAULT', scope: $openc3_scope)
```

</TabItem>
</Tabs>

| Parameter | Description                                       |
| --------- | ------------------------------------------------- |
| name      | Name of the trigger to disable                    |
| group     | Group the trigger belongs to (default: 'DEFAULT') |
| scope     | Scope to operate in (optional)                    |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
autonomic_trigger_disable("TRIG1", group="SAFETY")
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
autonomic_trigger_disable("TRIG1", group: "SAFETY")
```

</TabItem>
</Tabs>

### autonomic_trigger_update

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 6.4.2</span></span>

Updates an existing trigger with new parameters.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
autonomic_trigger_update(name, group='DEFAULT', left=left, operator=operator, right=right, scope=None)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
autonomic_trigger_update(name, group: 'DEFAULT', left: left, operator: operator, right: right, scope: $openc3_scope)
```

</TabItem>
</Tabs>

| Parameter | Description                                        |
| --------- | -------------------------------------------------- |
| name      | Name of the trigger to update                      |
| group     | Group the trigger belongs to (default: 'DEFAULT')  |
| left      | New left side of the trigger condition (optional)  |
| operator  | New comparison operator (optional)                 |
| right     | New right side of the trigger condition (optional) |
| scope     | Scope to operate in (optional)                     |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
right = {
    "type": "float",
    "float": 100,
}
updated_trigger = autonomic_trigger_update(
    "TRIG1",
    group="SAFETY",
    right=right
)
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
right = {
  type: "float",
  float: 100,
}
updated_trigger = autonomic_trigger_update(
  "TRIG1",
  group: "SAFETY",
  right: right
)
```

</TabItem>
</Tabs>

### autonomic_trigger_destroy

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 6.4.2</span></span>

Destroys a trigger.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
autonomic_trigger_destroy(name, group='DEFAULT', scope=None)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
autonomic_trigger_destroy(name, group: 'DEFAULT', scope: $openc3_scope)
```

</TabItem>
</Tabs>

| Parameter | Description                                       |
| --------- | ------------------------------------------------- |
| name      | Name of the trigger to destroy                    |
| group     | Group the trigger belongs to (default: 'DEFAULT') |
| scope     | Scope to operate in (optional)                    |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
autonomic_trigger_destroy("TRIG1", group="SAFETY")
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
autonomic_trigger_destroy("TRIG1", group: "SAFETY")
```

</TabItem>
</Tabs>

### autonomic_reaction_list

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 6.4.2</span></span>

Returns a list of all reactions.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
autonomic_reaction_list(scope=None)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
autonomic_reaction_list(scope: $openc3_scope)
```

</TabItem>
</Tabs>

| Parameter | Description                    |
| --------- | ------------------------------ |
| scope     | Scope to operate in (optional) |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
reactions = autonomic_reaction_list()
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
reactions = autonomic_reaction_list()
```

</TabItem>
</Tabs>

### autonomic_reaction_create

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 6.4.2</span></span>

Creates a new reaction that executes actions when triggers are activated.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
autonomic_reaction_create(triggers, actions, trigger_level='EDGE', snooze=0, scope=None)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
autonomic_reaction_create(triggers:, actions:, trigger_level: 'EDGE', snooze: 0, scope: $openc3_scope)
```

</TabItem>
</Tabs>

| Parameter     | Description                                             |
| ------------- | ------------------------------------------------------- |
| triggers      | List of trigger names that activate this reaction       |
| actions       | List of actions to perform when triggered               |
| trigger_level | Trigger level: 'EDGE' or 'LEVEL' (default: 'EDGE')      |
| snooze        | Snooze time in seconds between activations (default: 0) |
| scope         | Scope to operate in (optional)                          |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
triggers = [{
    'name': 'TRIG1',
    'group': 'SAFETY',
}]
actions = [{
    'type': 'command',
    'value': 'INST ABORT'
}]
reaction = autonomic_reaction_create(
  triggers=triggers,
  actions=actions,
  trigger_level='EDGE',
  snooze=300
)
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
triggers = [{
  'name' => 'TRIG1',
  'group' => 'SAFETY',
}]
actions = [{
  'type' => 'command',
  'value' => 'INST ABORT'
}]
reaction = autonomic_reaction_create(
  triggers: triggers,
  actions: actions,
  trigger_level: 'EDGE',
  snooze: 300
)
```

</TabItem>
</Tabs>

### autonomic_reaction_show

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 6.4.2</span></span>

Shows details about a specific reaction.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
autonomic_reaction_show(name, scope=None)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
autonomic_reaction_show(name, scope: $openc3_scope)
```

</TabItem>
</Tabs>

| Parameter | Description                    |
| --------- | ------------------------------ |
| name      | Name of the reaction           |
| scope     | Scope to operate in (optional) |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
reaction_info = autonomic_reaction_show("REACT1")
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
reaction_info = autonomic_reaction_show("REACT1")
```

</TabItem>
</Tabs>

### autonomic_reaction_enable

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 6.4.2</span></span>

Enables a reaction.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
autonomic_reaction_enable(name, scope=None)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
autonomic_reaction_enable(name, scope: $openc3_scope)
```

</TabItem>
</Tabs>

| Parameter | Description                    |
| --------- | ------------------------------ |
| name      | Name of the reaction to enable |
| scope     | Scope to operate in (optional) |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
autonomic_reaction_enable("REACT1")
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
autonomic_reaction_enable("REACT1")
```

</TabItem>
</Tabs>

### autonomic_reaction_disable

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 6.4.2</span></span>

Disables a reaction.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
autonomic_reaction_disable(name, scope=None)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
autonomic_reaction_disable(name, scope: $openc3_scope)
```

</TabItem>
</Tabs>

| Parameter | Description                     |
| --------- | ------------------------------- |
| name      | Name of the reaction to disable |
| scope     | Scope to operate in (optional)  |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
autonomic_reaction_disable("REACT1")
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
autonomic_reaction_disable("REACT1")
```

</TabItem>
</Tabs>

### autonomic_reaction_execute

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 6.4.2</span></span>

Manually executes a reaction's actions.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
autonomic_reaction_execute(name, scope=None)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
autonomic_reaction_execute(name, scope: $openc3_scope)
```

</TabItem>
</Tabs>

| Parameter | Description                     |
| --------- | ------------------------------- |
| name      | Name of the reaction to execute |
| scope     | Scope to operate in (optional)  |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
autonomic_reaction_execute("REACT1")
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
autonomic_reaction_execute("REACT1")
```

</TabItem>
</Tabs>

### autonomic_reaction_update

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 6.4.2</span></span>

Updates an existing reaction with new parameters.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
autonomic_reaction_update(name, triggers=None, actions=None, trigger_level=None, snooze=None, scope=None)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
autonomic_reaction_update(name, triggers: nil, actions: nil, trigger_level: nil, snooze: nil, scope: $openc3_scope)
```

</TabItem>
</Tabs>

| Parameter     | Description                           |
| ------------- | ------------------------------------- |
| name          | Name of the reaction to update        |
| triggers      | New list of trigger names (optional)  |
| actions       | New list of actions (optional)        |
| trigger_level | New trigger level (optional)          |
| snooze        | New snooze time in seconds (optional) |
| scope         | Scope to operate in (optional)        |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
updated_reaction = autonomic_reaction_update(
  "REACT1",
  snooze=600
)
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
updated_reaction = autonomic_reaction_update(
  "REACT1",
  snooze: 600
)
```

</TabItem>
</Tabs>

### autonomic_reaction_destroy

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 6.4.2</span></span>

Destroys a reaction.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
autonomic_reaction_destroy(name, scope=None)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
autonomic_reaction_destroy(name, scope: $openc3_scope)
```

</TabItem>
</Tabs>

| Parameter | Description                     |
| --------- | ------------------------------- |
| name      | Name of the reaction to destroy |
| scope     | Scope to operate in (optional)  |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
autonomic_reaction_destroy("REACT1")
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
autonomic_reaction_destroy("REACT1")
```

</TabItem>
</Tabs>

## Utilities

Various utilities that can be used in scripts.

### open_tab

<span class="since-heading"><span class="badge badge--success">openc3.script</span> <span class="badge badge--secondary">Since 7.0.0</span></span>

Opens a new tab in the browser.

<Tabs groupId="script-language">
<TabItem value="python" label="Python Syntax">

```python
open_tab(url)
```

</TabItem>

<TabItem value="ruby" label="Ruby Syntax">

```ruby
open_tab(url)
```

</TabItem>
</Tabs>

| Parameter | Description              |
| --------- | ------------------------ |
| url       | URL to open in a new tab |

<Tabs groupId="script-language">
<TabItem value="python" label="Python Example">

```python
open_tab("https://github.com/OpenC3/cosmos")
```

</TabItem>

<TabItem value="ruby" label="Ruby Example">

```ruby
open_tab("https://github.com/OpenC3/cosmos")
```

</TabItem>
</Tabs>
