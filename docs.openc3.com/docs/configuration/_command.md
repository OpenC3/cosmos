---
sidebar_position: 4
title: Commands
description: Command definition file format and keywords
sidebar_custom_props:
  myEmoji: 📡
---

{/* Be sure to edit _command.md because command.md is a generated file */}

## Command Concepts

The COSMOS front end provides multiple ways to send commands. They can come from a script (e.g. in [Script Runner](../tools/script-runner)), a tool like [Command Sender](../tools/cmd-sender), or just generally through an API call. These requests will go to the CmdTlmApi Server to start the flow through the rest of the COSMOS architecture and out to the target as follows:

![Command Processing Diagram](/img/cmd-processing.svg)

## Command Flow

Every command passes a series of checks before it reaches the target. Some checks treat manual and scripted commands differently:

- **Manual** commands are sent by a person from a tool, such as [Command Sender](../tools/cmd-sender) or a button on a [Telemetry Viewer](../tools/tlm-viewer) screen.
- **Scripted** commands are sent by a running script, for example a `cmd()` call in [Script Runner](../tools/script-runner).

Each tab below adds one layer to the flow, starting with the checks every COSMOS install runs. The Roles, Command Authority, and Critical Commanding layers are only in COSMOS Enterprise.

<Tabs groupId="command-flow">
<TabItem value="basic" label="Basic flow">

Every command, in Core or Enterprise: the sender must be logged in, the command can't be DISABLED, and its values must be in range.

<CommandFlow layer={0} />

</TabItem>
<TabItem value="hazardous" label="+ Hazardous">

[HAZARDOUS](#hazardous) commands, and commands sent with a HAZARDOUS [STATE](#state) value, ask the sender to confirm before they're sent. Command Sender also asks when range checks are ignored or parameter conversions are disabled. [RESTRICTED](#restricted) commands don't prompt.

<CommandFlow layer={1} />

</TabItem>
<TabItem value="roles" label="+ Roles">

Enterprise checks the user's roles and permissions before anything else.

<CommandFlow layer={2} />

</TabItem>
<TabItem value="authority" label="+ Command Authority">

With [Command Authority](#command-authority-enterprise) enabled for the scope, only the user holding a target's authority can send it manual commands or start scripts that live under it.

<CommandFlow layer={3} />

</TabItem>
<TabItem value="critical" label="+ Critical Commanding">

With [Critical Commanding](#critical-commanding-enterprise) on, some commands wait until other users approve them. Which ones depends on the mode and on whether the command is manual.

<CommandFlow layer={4} />

</TabItem>
</Tabs>

## Command Definition Files

Command definition files define the command packets that can be sent to COSMOS targets. One large file can be used to define the command packets, or multiple files can be used at the user's discretion. Command definition files are placed in the target's cmd_tlm directory and are processed alphabetically. Therefore if you have some command files that depend on others, e.g. they override or extend existing commands, they must be named last. The easiest way to do this is to add an extension to an existing file name. For example, if you already have cmd.txt you can create cmd_override.txt for commands that depends on the definitions in cmd.txt. Also note that due to the way the [ASCII Table](http://www.asciitable.com/) is structured, files beginning with capital letters are processed before lower case letters.

When defining command parameters you can choose from the following data types: INT, UINT, FLOAT, STRING, BLOCK. These correspond to integers, unsigned integers, floating point numbers, strings and binary blocks of data. The only difference between a STRING and BLOCK is when COSMOS reads the binary command log it stops reading a STRING type when it encounters a null byte (0). This shows up in the text log produced by Data Extractor. Note that this does NOT affect the data COSMOS writes as it's still legal to pass null bytes (0) in STRING parameters. Additional data types of BOOL, ARRAY, OBJECT, and ANY are also available if you are using an Accessor that supports them. These are Booleans (true/false), arrays of unknown data type, objects with unknown contents, and a completely unknown data type with ANY.

### Naming Convention

Command Packets and Parameters can be named however you want with very few exceptions. The following is not allowed in Command or Parameter names: `__` (double underscore), `[[` or `]]` (double brackets), whitespace, and ending a name with underscore. Parameter names are also limited to a maximum of 124 bytes of UTF-8 (124 characters for ASCII names) because they are used as column names when command data is stored in the time series database (QuestDB), which limits column names to 127 bytes including the 3 character value type suffix (`__C` or `__F`) that COSMOS appends. Note that all target, packet, parameter, and state names are automatically converted to uppercase (COSMOS is not case sensitive), so mixed case cannot be used to visually separate words. Use underscores or dashes instead, e.g. `LOW_POWER_MODE` rather than `LowPowerMode` which becomes the harder to read `LOWPOWERMODE`. While not much else is _explicitly_ restricted we've found the following guidelines to be helpful. Note that renaming or changing the type of an existing parameter affects the historical data already stored for it, see [Packet Structure Changes](/docs/guides/packet-structure-changes).

- Use underscores

  Command names like `FIRE_THRUSTER` or `SET_MODE` are easy to read and understand. Most parameter names can be a single word like `TYPE`, `DURATION`, or `MODE` because they are unique within each Command.

- Be descriptive but succinct

  A command name like `BUS_FLIGHT_SOFTWARE_ADCS_FIRE_THRUSTER_2` is a valid command name but makes all the drop downs extra long and is a lot to type. A better choice might be `FIRE_THRUSTER with POD 2`. Parameters are a great way to break up complex commands.

- Avoid brackets in commands and parameters

  Array items use brackets to allow indexing into an individual item. Thus if you use brackets in parameter names it gets confusing as to whether this is a COSMOS [ARRAY_PARAMETER](command#array_parameter) or simply a name with brackets. We support brackets for legacy reasons but avoid them when possible. For example from the Demo: `INST ARYCMD with ARRAY [1, 2, 3, 4]`.

<div style={{ clear: "both" }}></div>

## Command Authority (Enterprise)

Command Authority can be enabled in the Admin Console under the Scopes tab and is enabled scope wide. Once Command Authority is enabled, individual users can take and release Command Authority which enables exclusive command and script access to that target for that user. Without taking Command Authority, users can not send a command or start a script under that target. Note, commands or scripts scheduled with Calendar or Autonomic are not affected by Command Authority.

Command Authority is only checked when a script starts, against the target the script lives under. The commands a running script sends are not checked against Command Authority, so a script under one target can command other targets, including targets whose authority another user holds. Role permissions still apply to those commands. See [Scripts and Command Authority](/docs/guides/roles-permissions#scripts-and-command-authority) for how to limit which targets users can command from scripts.

![Command Authority](/img/cmd_tlm_server/cmd_authority.png)
![Command Authority in CmdTlm Server](/img/cmd_tlm_server/targets.png)

## Critical Commanding (Enterprise)

Critical Commanding can be enabled in the Admin Console under the Scopes tab and is enabled scope wide. Critical commanding requires a different user to approve critical commands. When Critical Commanding mode is set to NORMAL, HAZARDOUS and RESTRICTED commands need approval, as do manual commands sent with range checks ignored or parameter conversions disabled (for example from Command Sender). Scripts that send with range checks ignored or conversions disabled, such as `cmd_no_range_check` or `cmd_raw`, don't need approval unless the command is HAZARDOUS or RESTRICTED. When Critical Commanding mode is set to ALL, all manual commands will require approval. OFF is the default, and disables Critical Commanding.

When Critical Commanding is enabled, the Critical Cmd Approvers setting on the Scopes tab sets how many different users must approve each critical command before it is sent, from 1 to 10. The default is 1. The user who sent the command can't approve it, and each approver must be a different user. The approval dialog shows the number of approvals so far (for example 1/2) and stays open until enough users have approved or anyone rejects the command. Command History lists all approvers as a comma separated list. The setting applies to every critical command in the scope, and changing it doesn't affect commands that are already waiting for approval.

Here is an example of sending a HAZARDOUS command in Command Sender when Critical Command Mode is set to NORMAL.

![Critical Command](/img/cmd_tlm_server/critical_cmd_sender.png)

# Command Keywords

COSMOS_META

## Example File

**Example File: TARGET/cmd_tlm/cmd.txt**

```cosmos
COMMAND TARGET COLLECT_DATA BIG_ENDIAN "Commands my target to collect data"
  PARAMETER CCSDSVER 0 3 UINT 0 0 0 "CCSDS PRIMARY HEADER VERSION NUMBER"
  PARAMETER CCSDSTYPE 3 1 UINT 1 1 1 "CCSDS PRIMARY HEADER PACKET TYPE"
  PARAMETER CCSDSSHF 4 1 UINT 0 0 0 "CCSDS PRIMARY HEADER SECONDARY HEADER FLAG"
  ID_PARAMETER CCSDSAPID 5 11 UINT 0 2047 100 "CCSDS PRIMARY HEADER APPLICATION ID"
  PARAMETER CCSDSSEQFLAGS 16 2 UINT 3 3 3 "CCSDS PRIMARY HEADER SEQUENCE FLAGS"
  PARAMETER CCSDSSEQCNT 18 14 UINT 0 16383 0 "CCSDS PRIMARY HEADER SEQUENCE COUNT"
  PARAMETER CCSDSLENGTH 32 16 UINT 4 4 4 "CCSDS PRIMARY HEADER PACKET LENGTH"
  PARAMETER ANGLE 48 32 FLOAT -180.0 180.0 0.0 "ANGLE OF INSTRUMENT IN DEGREES"
    POLY_WRITE_CONVERSION 0 0.01745 0 0
  PARAMETER MODE 80 8 UINT 0 1 0 "DATA COLLECTION MODE"
    STATE NORMAL 0
    STATE DIAG 1
COMMAND TARGET NOOP BIG_ENDIAN "Do Nothing"
  PARAMETER CCSDSVER 0 3 UINT 0 0 0 "CCSDS PRIMARY HEADER VERSION NUMBER"
  PARAMETER CCSDSTYPE 3 1 UINT 1 1 1 "CCSDS PRIMARY HEADER PACKET TYPE"
  PARAMETER CCSDSSHF 4 1 UINT 0 0 0 "CCSDS PRIMARY HEADER SECONDARY HEADER FLAG"
  ID_PARAMETER CCSDSAPID 5 11 UINT 0 2047 101 "CCSDS PRIMARY HEADER APPLICATION ID"
  PARAMETER CCSDSSEQFLAGS 16 2 UINT 3 3 3 "CCSDS PRIMARY HEADER SEQUENCE FLAGS"
  PARAMETER CCSDSSEQCNT 18 14 UINT 0 16383 0 "CCSDS PRIMARY HEADER SEQUENCE COUNT"
  PARAMETER CCSDSLENGTH 32 16 UINT 0 0 0 "CCSDS PRIMARY HEADER PACKET LENGTH"
  PARAMETER DUMMY 48 8 UINT 0 0 0 "DUMMY PARAMETER BECAUSE CCSDS REQUIRES 1 BYTE OF DATA"
COMMAND TARGET SETTINGS BIG_ENDIAN "Set the Settings"
  PARAMETER CCSDSVER 0 3 UINT 0 0 0 "CCSDS PRIMARY HEADER VERSION NUMBER"
  PARAMETER CCSDSTYPE 3 1 UINT 1 1 1 "CCSDS PRIMARY HEADER PACKET TYPE"
  PARAMETER CCSDSSHF 4 1 UINT 0 0 0 "CCSDS PRIMARY HEADER SECONDARY HEADER FLAG"
  ID_PARAMETER CCSDSAPID 5 11 UINT 0 2047 102 "CCSDS PRIMARY HEADER APPLICATION ID"
  PARAMETER CCSDSSEQFLAGS 16 2 UINT 3 3 3 "CCSDS PRIMARY HEADER SEQUENCE FLAGS"
  PARAMETER CCSDSSEQCNT 18 14 UINT 0 16383 0 "CCSDS PRIMARY HEADER SEQUENCE COUNT"
  PARAMETER CCSDSLENGTH 32 16 UINT 0 0 0 "CCSDS PRIMARY HEADER PACKET LENGTH"
  <% 5.times do |x| %>
  APPEND_PARAMETER SETTING<%= x %> 16 UINT 0 5 0 "Setting <%= x %>"
  <% end %>
```
