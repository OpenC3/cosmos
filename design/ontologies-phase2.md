# Ontologies phase 2: implementation plan

Status: agreed, for v8.0.0. Design: [ontologies.md](ontologies.md). Phase 1:
[ontologies-phase1.md](ontologies-phase1.md).

## Goal

Install a four-channel Keysight supply and a Govee light, open a dashboard, and control
them from the standard `POWER_SUPPLY` and `LIGHT` panels, without either plugin containing
any UI. Run
one power-cycle script on a supply channel or a light by choosing the target.

**Not in this phase:** code adapters, driving (`MOBILE_BASE` on a real robot, `VELOCITY`
controls, bindings), screens, and Enterprise permissions UI.

## Pull requests

Numbering continues from phase 1.

| PR | Contents | Depends on |
| --- | --- | --- |
| 7 | Command mappings | phase 1 |
| 8 | `AS` instances | 7 |
| 9 | Dashboards: instances, command panels, simulated devices | 8 |
| 10 | Real devices: SCPI supply, Govee, DualSense and DualShock 4 (their repos) | 8 |
| 11 | Script roles | 8 |
| 12 | Generated target dashboards | 9 |
| 13 | Shared HID code, and the Xbox controller plugin (new repo) | 7 |
| 14 | Several versions of an ontology, and extra items | 12 |

9, 10 and 11 can be built in parallel. 13 is built before 9.

Draft the PR 10 mappings while building PR 7, so real devices test the syntax early.

### PR 7: command mappings

```
IMPLEMENTS LIGHT 1
  MAP_CMD ON ON
  MAP_CMD OFF OFF
  MAP_CMD SET_BRIGHTNESS SET_BRIGHTNESS
    MAP_PARAM BRIGHTNESS BRIGHTNESS
  MAP_CMD SET_COLOR_TEMPERATURE SET_COLOR_TEMPERATURE
    MAP_PARAM COLOR_TEMPERATURE KELVIN

IMPLEMENTS SWITCH 1
  MAP_CMD ON SET_SEARCH_LIGHT
    SET_PARAM OPEN TRUE
  MAP_CMD OFF SET_SEARCH_LIGHT
    SET_PARAM OPEN FALSE
```

**Install (Ruby).** `OntologyGenerator` also writes the ontology's commands, as virtual
packets named `<ONTOLOGY>_<COMMAND>`, which is what the panels already send.

- Required commands and parameters must be mapped, and native names must exist. A
  native parameter that is `REQUIRED` must be mapped or set. Each ontology command maps
  to one native command.
- `SET_PARAM` values must be a valid state and in range. These are checks of the
  definitions, not a test build, because Ruby can't run a Python target's accessors.
- **Ranges.** The native range must cover the ontology's. With a polynomial or segmented
  conversion, both ends are converted first. A parameter with `nil` limits takes the
  native range, or a `RANGE <Min> <Max>` line under `MAP_PARAM`, which is required if
  there's a conversion. `RANGE` can only narrow, for a supply whose channels have
  different maximums but share one native command.
- **An optional parameter that isn't mapped** gets its default as both minimum and
  maximum, so the normal range check rejects anything else.
- **Flags** of the native command are copied, so tools show them before sending:
  `HAZARDOUS` (including from a `SET_PARAM` state), `RESTRICTED`, `DISABLE_MESSAGES`, and
  `OBFUSCATE`. Without the last one, a hidden value would show in the log, which the API
  writes from the ontology command. Mapping to a `DISABLED` command is an error.
- **A command can become disabled later**, and only the API checks for it, on the command
  the user names. The ontology command's definition therefore has the native command's name
  (`ontology.native_command`), and the API checks both.

**Runtime (both languages).** `InterfaceCmdHandlerThread` builds the ontology command,
which checks its ranges, then builds the native command from it. Everything after that
(hazardous, critical, validators, counting, writing) is today's code, working on the
native command.

- A new `OntologyCommand` class does the translation: ontology command in, native command
  name and parameters out. It sends nothing, so both languages can be tested with the
  same examples.
- `spec/packets/ontology_command_examples.json` has those examples, with the bytes to send.
- `cmd_no_range_check` skips the range checks of both. `cmd_raw` applies to the ontology
  command's own states. The native command is always built with its conversions.

Two details would otherwise send wrong values:

| Problem | Example | Plan |
| --- | --- | --- |
| Ontology parameters are 32-bit floats | 1.023 becomes 1.0230000019 and is rejected by a native maximum of 1.023. 5.1 V becomes 5.0999999 in a text command | Translate the values as given, not what was written to the ontology packet |
| Writing a float to an integer parameter truncates | 0.29 as a percent becomes 28 | Round when a mapped value goes into an integer. Python rounds halves to even and Ruby doesn't, so both use the same rule |

**Hazardous and critical commands.** The checks run on the native command, so a mapping
can't be used to avoid them. The prompt and the approval show both commands. A command held
for approval is translated again when it's released. A mapping doesn't depend on state, so
that gives the command which was approved. The approval is stored with both commands in its
`cmd_string`, so Enterprise shows them without changes.

**Records.** The native command is logged as today, with the ontology command's name in
`extra`. The ontology command goes to the decom stream and TSDB with the native command in
`extra`, but not to the raw log, because it was never sent to the device. This is the same
rule as for telemetry. Enterprise's Command History shows both rows. Reingesting raw logs
restores only the native one.

**Other callers.** `build_cmd` returns the native command's bytes. Queues, `CONNECT_CMD` and
`PERIODIC_CMD` send through the API, so they work without changes. Permission is checked for
the ontology command only, as designed.

`BOOL`, `ARRAY`, `OBJECT` and `ANY` parameters couldn't be written to a definition file
(`PacketItem#to_config`), which an ontology with one needs. This PR fixes that too.

**API.** `get_ontology_instances` adds `commands`: each one's `packet_name` and its
parameters with their ranges.

Tests, in both languages: translation, values that aren't exact in 32 bits, rounding,
ranges, each copied flag, hazardous and critical checks on the native command, releasing an
approved command, and every validation error. A target on a non-zero `db_shard` must assert
the shard used.

### PR 8: instances

```
<% (1..num_channels.to_i).each do |channel| %>
IMPLEMENTS POWER_SUPPLY 1 AS CH<%= channel %> "Channel <%= channel %>"
  MAP_TLM STATUS STATUS
    MAP_ITEM OUTPUT OUTPUT_<%= channel %>
    ...
  MAP_CMD SET_VOLTAGE VOLTAGE
    MAP_PARAM VOLTAGE VOLTAGE
    SET_PARAM CHANNEL <%= channel %>
<% end %>
```

- Packets are named `<ONTOLOGY>_<INSTANCE>_<PACKET>`. The `instance` and `label` fields
  already exist and are null today, so nothing has to migrate.
- Instance names follow the rules for ontology names: they start with a letter and only
  have letters, numbers and single underscores.
- One instance of each ontology may be unnamed. The same instance name twice, or a
  generated name which matches another packet, is an install error.
- `target.txt` is already an ERB template with the plugin's variables, so a plugin can
  loop over channels as above. Line numbers in errors are counted after the loop is
  expanded, so errors also name the instance: `target.txt:31 (POWER_SUPPLY CH2)`.
- One native packet now fills in several ontology packets. That already works, but each
  one adds decom, CVT and TSDB work.
- Until PR 9, dashboards list such a target once per instance and always use the first.

**Measured** with a simulated four-channel supply, a 20 item `STATUS` and a local Redis.
Ruby and Python cost about the same:

| Per `STATUS` packet | Ontology packets | Decom time (Ruby) | of which CPU | Redis calls | TSDB rows |
| --- | --- | --- | --- | --- | --- |
| No ontologies | 0 | 0.5 ms | 0.12 ms | 2 | 1 |
| One channel | 1 | 1.0 ms | 0.23 ms | 4 | 2 |
| Four channels | 4 | 2.3 ms | 0.52 ms | 10 | 5 |
| Four channels, also as `SWITCH` | 8 | 4.0 ms | 0.86 ms | 18 | 9 |

That is about 2% of one decom process at 10 packets a second, so nothing needs to be
optimized for supplies. Mapping many instances from a packet which arrives hundreds of
times a second would matter, and the docs say so.

Tests: naming, clashes, two instances from one packet, and the instance in every place
that has the field.

### PR 9: dashboards

- **Choosing an instance.** `$SUPPLY` can stand for `PS CH2`, written the same way
  everywhere: `ROLE SUPPLY POWER_SUPPLY 1 PS CH2`, `TARGET PS CH2`, `?SUPPLY=PS+CH2`, and
  the last choice in the browser. Pickers show the label.
  - Inside, a target and its instance are one text, `PS CH2`. Target names can't have
    spaces, so that's never ambiguous.
  - `PS` alone never stands for its only named instance: it could get another one, and a
    command would then go to a channel nobody chose. The message names the ones it has.
  - Only `TARGET` of panels for an ontology takes an instance. After a role (`$X CH2`) or
    in a Limits panel it's an error.
- **Values typed for one channel** are dropped when the panel changes to another. The
  panels compared only the target, so 15 V entered for channel 1 could have been sent to
  channel 2.
- **Type picker.** `SWITCH`, `LIGHT` and `POWER_SUPPLY` are no longer hidden.
  `MOBILE_BASE` stays hidden until phase 3.
- **Ranges.** `POWER_SUPPLY` shows why a value can't be sent, such as "Voltage must be 0 to
  8", and `LIGHT` has the whites of that light. An end which no lamp has, such as 0 or
  65535 K, still becomes 2000 or 6500. Custom panels get the same from `range` and
  `problem` of `useOntologyCommands`.
- `COMMAND $SUPPLY ON` works in COMMAND panels.
- **Fallback panel:** commands become buttons, with inputs for their parameters.
- **Labels.** A graph of two channels had two lines called `MEAS_VOLTAGE`. Items of one
  target with the same name now get the instance, or else the packet: `CH1 MEAS_VOLTAGE`.
- **Demo:** INST and INST2 simulate a two-channel supply, a light and a relay, and INST has
  a "Power and Switching" dashboard. Playwright checks that a button changes the reported
  state. The two channels have different maximums.

### PR 10: real devices

| Target | Implements | To solve | Hardware |
| --- | --- | --- | --- |
| SCPI supply | `POWER_SUPPLY` per channel | The channel parameter only exists on models with several channels. Each channel can have its own maximums | Keysight N6700B, 4 channels |
| Govee | `LIGHT`, `SWITCH` | Maps directly | Yes |
| DualSense | `GAMEPAD RUMBLE`, `LIGHT` for the light bar | Rumble scales 0-1 to 0-255. The light bar has no on or off, so those are set colors | Yes |
| DualShock 4 | Same as the DualSense | Same | No |

- **Any module.** Each of the N6700B's four slots takes its own module, but the supply
  plugin has the same fixed limits for every channel. It gets four settings instead:
  minimum and maximum voltage, and minimum and maximum current. Some modules also output
  negative values, so the minimums can't always be 0.
  - Each setting is one value for every channel, or a list with one per channel, such as
    `20,20,50,8`. A list works for any number of channels. A list of another length is an
    install error.
  - `target.txt` is a template, so each channel's `RANGE` comes from the settings:
    `RANGE <%= min_voltage[channel - 1] %> <%= max_voltage[channel - 1] %>`.
  - The supply's own `VOLTAGE` and `CURRENT` commands take every channel, so they accept the
    widest range of any of them. Only the `POWER_SUPPLY` commands check each channel's own
    limits. The supply itself rejects the rest.
  - Changing a module means changing the settings in Admin, not the plugin.
  - The test supply has four N6733B modules: 0.03 to 20.4 V and 0.01 to 2.55 A each. The
    maximums match the plugin's current limits. Try sending 0 to it, because the manual
    doesn't say whether it's rejected or becomes the module's minimum.
  - With four equal modules, different limits per channel need a test with settings lower
    than the module's, such as `20,5,5,5`.
  - The maximum of its `POWER` command (50 W before) is the highest voltage times the
    highest current.
- **Constant current.** `POWER_SUPPLY` gets an optional `MODE` item (`CV`, `CC` or `OTHER`),
  because the panel's own estimate can be wrong when a supply measures imprecisely. The
  N6700 series reports it with `STAT:OPER:COND?` (bit 0 is CV and bit 1 is CC). Other models
  use other registers, so the supply plugin only asks if a setting says so.
- Each supply channel also implements `SWITCH`, for scripts which only need on and off.
- **Switch panel.** Clicking the toggle sends the other state, as `ON` or `OFF` rather than
  `TOGGLE`, so trying again after a late report doesn't undo it. The toggle and the buttons
  are off until the new state is reported, for up to 5 seconds. One click is the default
  there, and holding is an option. `POWER_SUPPLY` still holds by default.
- **Light panel.** The first design was plain. Now a lamp glows in the reported color and
  brightness, the sliders show what they change, common colors take one click, and on and
  off wait for the reported state like in the Switch panel.
- **Scenes.** Govee models number their scenes differently, so a setting chooses the model.
  The status doesn't say which scene runs, and `LIGHT` has no scenes.
- `SWITCH`, `LIGHT` and `POWER_SUPPLY` are at 1.0, now that a Keysight N6700B and a Govee
  lamp work with their panels.
- Name single-channel supplies `CH1` too, so adding a channel doesn't rename packets and
  split their history.

### PR 11: script roles

```python
ontology_role("SWITCH", 1)                                                # $SWITCH
ontology_role("POWER_SUPPLY", 1, name="BUS", target="PS", instance="CH2")  # $BUS
cmd("$SWITCH OFF")
wait_check("$BUS STATUS MEAS_VOLTAGE < 0.5", 10)
```

- Names are resolved in `ServerProxy` and `ApiServerProxy`, which every script call goes
  through. Calls without a `$` name aren't touched. `utilities/ontology_roles` has the
  rules, and a list of what each API method takes. A test fails if a new method which
  takes a target isn't in it.
- The target comes from the call, then an environment variable such as `ROLE_BUS=PS CH2`,
  then the target the script already uses for the role, and otherwise the user is asked,
  even if only one target conforms. A named target which can't fill the role is an error.
- Script Runner tells the script whether a person started it, in
  `OPENC3_SCRIPT_INTERACTIVE`. Enterprise already says when a timeline or reaction does.
  Those scripts fail instead of waiting for an answer.
- It returns the target's entry from `get_ontology_instances`, so a script can check for
  optional commands and items.
- Output shows the real names and the role: `cmd("PS SWITCH_CH2_OFF")  # $SWITCH`, and
  `CHECK: PS POWER_SUPPLY_CH2_STATUS MEAS_VOLTAGE ($BUS) < 0.5 success`.
- Limits methods, the streaming API, screens, timelines, triggers and reactions raise an
  error when given a role. Limits belong to the target's own items, and the server uses the
  others when the script and its roles are gone.

### PR 12: generated target dashboards

Each target which implements an ontology gets a dashboard with one panel per instance and
a LIMITS panel. It's built in the browser from `get_ontology_instances`, so nothing is
stored and it's always current. It's only listed for targets without dashboards of their
own, but its link works for all of them.

- It's called `<Target>/_STANDARD`. The server doesn't list files which start with an
  underscore, so it can't hide a dashboard of a plugin, whatever that one is called.
- It can't be changed. **Edit a copy** saves a normal dashboard and opens it for editing.
- Hidden panel types (`MOBILE_BASE`) and ontologies whose version doesn't fit the installed
  panel are left out.
- So is a `SWITCH` whose state comes from the same item as another panel with ON and OFF,
  such as a channel of a power supply.

### PR 13: Xbox controller plugin

A new plugin, `openc3-cosmos-xbox`, which implements `GAMEPAD`. It also finishes phase 1's
goal of switching one dashboard between two real controllers, since there's no DualShock 4
to test with.

- **Bluetooth only.** Over Bluetooth it's an ordinary HID device. Over USB it uses
  Microsoft's own protocol. macOS presents that as a HID device too, but without a rumble
  or battery report.
- **Packets from a recording.** The report layout and product ID differ by model and
  firmware, so the packet definitions come from a recording of a real Series X|S controller
  with firmware 5.9.2709.0. Other models aren't supported until somebody records one.
- **Shared code goes into COSMOS** as `HidInterface`, `HidStream` and `HidProtocol`, so
  plugins don't carry copies. The driver (`hidapi`) doesn't: each plugin lists it in its own
  requirements. The DualSense plugin keeps only what's specific to Sony, and the Xbox plugin
  needs no code.
- **A silent controller isn't stale.** This controller only sends changes, so the
  interface's `REPEAT_REPORT` option returns its last report again every second.
- **Mapping.** The triggers only report a position, so `BUTTON_LEFT_TRIGGER` and
  `BUTTON_RIGHT_TRIGGER` need a segmented conversion. Share maps to `BUTTON_CAPTURE`.
  Series X|S controllers have no paddles, so those stay unmapped.
- **No `BATTERY`**, because the controller's reports have no battery level.
- **`RUMBLE`** sets the left and right motors. The ones in the triggers need the plugin's own
  `SET_RUMBLE` command.

### PR 14: several versions

What was built for version 1 keeps working when version 2 comes out. The design is in
`ontologies.md` under "Several versions". It has to ship with the rest, because it changes the
file names in plugins and what the API returns.

- **Files:** `ontologies/<Name>/<Version>.txt`, and the name has to match the `ONTOLOGY` line.
- **`get_ontology_instances`** has `versions`, from the oldest to the newest. `get_ontologies`
  is keyed by name and version, and `get_ontology` takes an optional version.
- **What makes two definitions the same:** type, array size, range, units, states and
  `SEMANTIC`. Descriptions, formats and bit sizes can differ.
- **Commands:** a target meets a version if commands written for it work. A parameter that
  version doesn't have can't be `REQUIRED`, and leaving one out has to mean the same in both.
- **Install notes** list the other versions a target meets, what's missing for the rest, and
  its extra items, so a misspelled name shows up.

## Decided

- **Everything here ships in v8.0.0.**
- **`MAP_PARAM <Ontology Parameter> <Native Parameter>`**, so all four `MAP_` keywords put
  the ontology's name first. The design had them the other way round.
- **Code adapters wait for phase 3**, where the Tumbller needs one. Until then `TOGGLE`
  only works on devices with their own toggle command. The `SWITCH` panel leaves the button
  out for the others.

Notes for adapters in phase 3:

- An adapter should return native commands instead of sending them, so the hazardous and
  critical checks still apply to all of them before the first is sent.
- One command can then become several, so the interface's command loop has to become a
  method first, in both languages.
- What an adapter returns can depend on state, so a command held for approval has to store
  its native commands. Otherwise a `TOGGLE` could do something other than what was approved.
- `TOGGLE` can use an adapter included in COSMOS, so ontologies don't have to copy code
  into every target.

## Checks for every PR

As in phase 1: YAML for new keywords, `scripting-api.md` for API methods, and release
notes. Also:

- **Enterprise:** its MCP server lists the API methods it exposes, so `ontology_role`
  may need adding. Test holding and releasing a command there, since critical commanding
  doesn't exist in Core.

## Risks

| Risk | Plan |
| --- | --- |
| PR 7 changes the code every command goes through, in two languages | Only add a step before the existing code. The current specs have to pass unchanged |
| A wrong mapping sends a wrong command to hardware | Install checks, both commands in the prompt and log, and PR 10 on real devices before 1.0 |
| Python and Ruby translate differently | One shared list of examples, run by both test suites |
| Many instances multiply decom and TSDB work | Measured in PR 8: about 0.5 ms and one row per instance for each native packet |
| `MOBILE_BASE` can be implemented before its safety rules exist | It stays at 0.1 and out of the type picker, and its documentation says why |

## Done when

1. The Keysight supply and a Govee light can be controlled from the standard panels.
2. Each supply channel can't be set outside its own limits with a `POWER_SUPPLY` command,
   from a panel, a script or Command Sender.
3. A hazardous native command still asks, and a critical one still needs approval, when
   sent through an ontology.
4. One script turns a supply channel and a light off and on again.
5. One dashboard switches between the DualSense and the Xbox controller.
6. Native commands behave exactly as before.
