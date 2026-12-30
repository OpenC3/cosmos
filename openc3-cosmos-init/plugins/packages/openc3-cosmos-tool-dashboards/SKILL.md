---
name: cosmos-dashboards
description: Write OpenC3 COSMOS Dashboards definition files (TARGET/dashboards/*.txt), the panel grid shown by the Dashboards tool. Use when asked to create, lay out or edit a COSMOS dashboard, or to add one to a plugin.
---

# Building COSMOS dashboards

A dashboard is a plain text file that lays out **panels** on a 12 column grid
(or 24, for big monitors).
Each panel shows telemetry items (from any targets), out of limits items, a
command or script button, or a Telemetry Viewer screen. The Dashboards tool
opens, edits and saves these files; you can also write them by hand.

## Where the file goes

`<TARGET>/dashboards/<name>.txt`, stored with a target the way screens are.
The target only decides where the file lives; panels can show items from any
target.

- **In a plugin:** `targets/<TARGET>/dashboards/<name>.txt`. It installs with
  the plugin. ERB works, e.g. `<%= target_name %>` for the target's installed
  name.
- **On a running system:** open Dashboards, choose **New**, then **Code**, and
  paste the text. Or POST it to `/openc3-api/dashboard` with `target`,
  `dashboard` (the name) and `text`. This needs the `system_set` permission.
- File names are lowercase. The tool opens them at
  `/tools/dashboards/<TARGET>/<NAME>`, e.g. `INST/overview.txt` opens at
  `/tools/dashboards/INST/OVERVIEW`. Files starting with `_` aren't listed.

## File format

```
DASHBOARD "Power Overview"
  COLUMNS 12
  SETTING ICON mdi-battery-outline
  SETTING COLOR "#938bdb"

PANEL <TYPE> <Column> <Row> <Width> <Height> ["Title"]
  <panel keywords>
END
```

| Keyword | Where | Usage |
| --- | --- | --- |
| `DASHBOARD` | first | `DASHBOARD "<Title>"` |
| `COLUMNS` | before the first `PANEL` | `COLUMNS <12\|24>`, the grid's width (default 12) |
| `ROLE` | before the first `PANEL` | `ROLE <Name> <Ontology> <Version> [<Target> [<Instance>]]`, see [Roles](#roles) |
| `SETTING` (dashboard) | before the first `PANEL` | `ICON <mdi-icon>`, `COLOR "<#rrggbb>"`, `POLLING_PERIOD <seconds>` (default 1) |
| `PANEL` | | `PANEL <Type> <Column> <Row> <Width> <Height> ["Title"]` |
| `ITEM` | in a panel | `ITEM <Target> <Packet> <Item> [RAW\|CONVERTED\|FORMATTED\|WITH_UNITS]` |
| `ITEM_SETTING` | after an `ITEM` | `ITEM_SETTING <Name> <Values...>`, applies to the `ITEM` above it |
| `TARGET` | LIMITS panels, panels for an ontology | `TARGET <Target>`, or for an ontology `TARGET <Target> [<Instance>]` |
| `COMMAND` | COMMAND panels | `COMMAND <Target> <Command>` |
| `PARAMETER` | COMMAND panels | `PARAMETER <Parameter> <Value>` |
| `SCRIPT` | COMMAND panels | `SCRIPT <TARGET/procedures/file.rb>` |
| `SCREEN` | SCREEN panels | `SCREEN <Target> <Screen>` |
| `SETTING` (panel) | in a panel | `SETTING <Name> <Values...>` |
| `END` | | closes the panel |

**Rules:**
- Names (targets, packets, items, settings) are case-insensitive and are
  written in uppercase.
- `#` starts a comment, so always quote colors: `"#4dacff"`. Writing them
  without the `#` (`4dacff`) also works.
- Quote titles, and any value with spaces: `"South Point"`.
- Leave off the value type. Panels read converted values and apply the
  item's format string and units themselves. Use `RAW` only to show raw
  values.
- Settings left at their defaults don't need to be written.
- Comments are dropped when a dashboard is saved from the tool.

## Roles

A role makes a dashboard work with any target that implements an ontology (a
standard set of telemetry, e.g. `GAMEPAD`). Declare it, then use `$<Name>` as
the target:

```
DASHBOARD "Gamepad"
  ROLE PAD GAMEPAD 1

PANEL STAT 0 0 3 4
  ITEM $PAD STATE LEFT_X
END
```

- Use the ontology's packet and item names after a role (`STATE LEFT_X`), not
  the target's own. Get them from `get_ontology`, or the plugin's
  `ontologies/<NAME>/<VERSION>.txt`. A target can have extra items the
  ontology doesn't define: other targets don't, so don't use them with a role.
- `<Version>` is the oldest one with what the dashboard uses. `1` accepts any
  target which meets a 1.x; before 1.0 the minor version must match. A target
  can meet several versions: `versions` in `get_ontology_instances`.
- Without `<Target>`, the user chooses one when viewing. Give one only when the
  dashboard is for that target.
- A target can implement an ontology several times, e.g. once per channel of a
  power supply. Then add the instance after the target: `ROLE BUS POWER_SUPPLY
  1 PS CH2`. `get_ontology_instances` has it as `instance`. The target alone
  doesn't work, even if it only has one.
- Roles work in `ITEM`, in `TARGET` of LIMITS panels (which then list only the
  items mapped to the ontology) and in settings that name an item, such as
  `THRESHOLDS`. `SCREEN $PAD <Screen>` shows the chosen target's own screen
  with that name, so each target needs one. COMMAND panels use the ontology's
  command and parameter names, such as `COMMAND $LAMP SET_BRIGHTNESS`.
- Use a role only when the dashboard should work with other targets. For one
  known target, use its name.

## The grid

- **Columns:** 12, or 24 with `COLUMNS 24` (for big monitors and ultra
  wide screens; leave it off otherwise). On 12 columns, `Column` is 0 to 11,
  `Width` is 1 to 12, and `Column + Width` must be 12 or less; on 24, the
  same up to 24. A column is about the same width either way on the screen
  it's meant for, so minimum sizes are the same number of columns.
- **Rows:** 40px each, with 16px gaps, so a panel `h` rows tall is
  `56h - 16` pixels. `Row` starts at 0, and `Height` is up to 18.
- **Minimum sizes:** 2 rows tall for every panel. 2 columns wide, except
  STAT and STATE go down to 1, and GRAPH needs 3×3. Smaller panels are grown
  to the minimum.
- **Panel header:** about 36px of every panel.
- **No overlaps:** panels must not overlap; a file is shown as written. Build
  rows left to right, then start the next row at the bottom of the tallest
  panel above.
- **Smaller screens:** only this desktop layout is written. Tablets give
  panels a third of the grid wide or narrower (4 of 12, 8 of 24) half the
  width, and the rest full width.
  Phones stack every panel full width, reading left column first.

## Panel types

All values are as of the dashboard's polling, about once a second. Panels
show limits colors and status symbols on their own.

Graphs and sparklines show the time range picked at the top right of the
dashboard: the last 2 minutes by default, 5, 15 or 30 minutes, or a custom
range from 30 seconds to 24 hours. The range is remembered in the browser,
not saved in the dashboard file.

### STAT: one value, big
One `ITEM`. The number, units, an optional limits bar, and a sparkline.

| Setting | Default | |
| --- | --- | --- |
| `PACKET_TIME` | `TRUE` | Show the packet time |
| `GRAPH` | `TRUE` | Show the sparkline |
| `LIMITS_LINES` | `TRUE` | Limits lines on the sparkline |
| `LIMITS_BAR` | `TRUE` | Limits bar under the value |

- `ITEM_SETTING COLOR "<#rrggbb>"` colors the sparkline.
- **Sizes:** 3 wide is typical, down to 1×2 for a tile of numbers. At
  height 3 or less the number shows in its limits color over an area graph
  along the bottom; height 4 or more puts the sparkline under the number and
  adds the limits bar.

### GAUGE: one value on a dial
One `ITEM`. The value and units inside an arc with red, yellow and green
limits zones, and a marker at the current value.

| Setting | Default | |
| --- | --- | --- |
| `PACKET_TIME` | `TRUE` | Show the packet time |
| `LIMITS` | `ITEM` | `ITEM` uses the item's limits (current limits set); `CUSTOM` uses the four settings below |
| `RED_LOW` `YELLOW_LOW` `YELLOW_HIGH` `RED_HIGH` | none | Custom limits, all four required with `LIMITS CUSTOM`, in increasing order |
| `MIN` / `MAX` | limits ± 10% | Scale ends. Needed for items with no limits |

- With `LIMITS CUSTOM` the panel's status (and border) comes from the custom
  limits, not the item's limits state.
- **Sizes:** 3×4 is typical.

```
PANEL GAUGE 0 0 3 4 "Battery"
  ITEM INST HEALTH_STATUS TEMP2
  SETTING LIMITS CUSTOM
  SETTING RED_LOW -60
  SETTING YELLOW_LOW -40
  SETTING YELLOW_HIGH 40
  SETTING RED_HIGH 60
END
```

### STATE: a state value
One `ITEM`, usually one with states (CONNECTED, ON, NORMAL…). It shows the
state with its status symbol and the packet time.

| Setting | Default | |
| --- | --- | --- |
| `PACKET_TIME` | `TRUE` | Show the packet time |

- **Sizes:** 3×2 is typical; 1×2 is the smallest.

### GRAPH: time series
Up to 6 `ITEM`s, which can mix targets. It backfills the dashboard's time
range when opened, then streams.

| Setting | Default | |
| --- | --- | --- |
| `THRESHOLDS` | first item with limits | `<Target> <Packet> <Item>`: whose limits are drawn as bands |

- `ITEM_SETTING COLOR "<#rrggbb>"` sets a line color.
- **Sizes:** 8×7 is typical, and 4×4 is the smallest that is still useful.

### VALUES: table of items
Any number of `ITEM`s. Each row shows a status symbol, the name, a limits bar
(for items with limits), the value and units.

| Setting | Default | |
| --- | --- | --- |
| `LIMITS_BARS` | `TRUE` | Show the limits bars |

- **Sizes:** rows are 36px. Height `ceil((36 × items + 68) / 56)` fits every
  row: 4 items → 4, 7 items → 6, 10 items → 8. Taller lists scroll.

### BATTERY, IMU and other ontologies: one target
Panels for targets that implement an ontology, with one `TARGET` (a target,
a target and an instance such as `PS CH2`, or a role) and no items. Other
installed ontologies have a panel named after them that lists their items and
has a button for each command.

| Panel | Shows | Default size | Smallest |
| --- | --- | --- | --- |
| `BATTERY` | Charge, voltage, current, charging | 3×3 | 1×2 |
| `EARTH_POSITION` | Map with the position and track. `SETTING VIEW TRACK` zooms to the track (default `WORLD`) | 6×8 | 2×2, map from 2×4 |
| `GAMEPAD` | Sticks, triggers, buttons, 10 times a second | 5×7 | 2×4 |
| `HUMIDITY_SENSOR`, `TEMPERATURE_SENSOR` | Value and trend. `SETTING GRAPH FALSE` leaves out the trend | 3×4 | 1×2 |
| `IMU` | Rotation, acceleration, magnetic field, 10 times a second | 5×7 | 2×5 |
| `LIGHT` | On, off, brightness, color | 4×6 | 2×5 |
| `POWER_SUPPLY` | Output, measurements, voltage and current settings of one channel | 5×6 | 2×5 |
| `SWITCH` | State, on, off, toggle | 3×4 | 2×3 |

There is a `MOBILE_BASE` panel too, but don't use it yet: it can't drive.

- Prefer these over separate STAT and VALUES panels when the target implements
  the ontology. `get_ontology_instances` lists what each target implements.
- **Sizes:** panels made from a definition are 4×4 by default.

```
PANEL GAMEPAD 0 0 6 8
  TARGET $PAD
END
```

### LIMITS: what is out of limits
`TARGET` lines pick the targets; leave them out for all targets. Each row
shows the item, why it's out of limits, its value, and how long it's been
out. No settings.

- **Sizes:** 4×6 is typical.

### COMMAND: send a command or run a script
Either a command (`COMMAND` plus optional `PARAMETER` defaults) or a script
(`SCRIPT`). Parameters show as a form pre-filled from the `PARAMETER` lines.
Hazardous commands are marked, and critical commands go through the normal
approval.

| Setting | Default | |
| --- | --- | --- |
| `CONFIRM` | `HOLD` | `HOLD`: hold the button 0.8 s (2 s when hazardous). `CLICK`: one click, plus a confirmation when hazardous |
| `DETAILS` | none | Text shown above the button; `\n` for line breaks |
| `HIDE` | none | `<Parameter>...`: parameters left out of the form. They still send their `PARAMETER` value or the command default |
| `OPEN_SCRIPT` | `FALSE` | Scripts only: open Script Runner when it starts |

- **Sizes:** 4×6 for a command with parameters, 4×4 for a script or a command
  with none. Wider panels fit more parameters per line: 1 up to width 3, 2 up
  to 6, 3 up to 9, 4 up to 12 (fewer when the fields would get too narrow).
- A hidden required parameter needs a `PARAMETER` value, or the button stays
  disabled.
- **Height 2 or 3:** just the button and its status, for a one-tap action
  (a slim button at height 2). The parameter form and `DETAILS` are hidden;
  details become the button's tooltip. The command sends its `PARAMETER`
  values, so give every required parameter one: the button stays disabled
  while a required parameter has no value.

### SCREEN: a Telemetry Viewer screen
`SCREEN <Target> <Screen>`. The screen runs as it does in Telemetry Viewer.
No settings. The panel dialog also creates screens (blank, or a LABELVALUE
per item of a packet) and edits the screen's definition with Telemetry
Viewer's screen editor; saving the panel writes the screen file, which
changes the screen everywhere it's shown.

- **Sizes:** size it to the screen, e.g. 6×8 or 4×12.

### Plugin panel types
Plugin panels, such as **MAP** (2D map) and **ORBIT** (3D globe), work only
when their plugin is installed. If it isn't, the dashboard still opens and
keeps those panels unchanged. Both take position items and up to 6 fixed
locations:

```
PANEL MAP 0 0 8 8 "Ground track"
  ITEM INST ADCS POSX
  ITEM INST ADCS POSY
  ITEM INST ADCS POSZ
  SETTING COORDINATES ECEF        # or LATLON: items in lat, lon pairs
  SETTING LOCATION_1 Wallops
  SETTING LOCATION_1_LAT 37.94
  SETTING LOCATION_1_LON -75.46
END

PANEL ORBIT 8 0 4 8
  ITEM INST ADCS POSX             # ECEF X, Y, Z per spacecraft
  ITEM INST ADCS POSY
  ITEM INST ADCS POSZ
  SETTING FRAME ECEF              # or ECI
  SETTING TRAIL 90                # minutes
END
```

See each plugin's README for its full list of settings.

## Example

```
DASHBOARD "INST Overview"
  SETTING ICON mdi-satellite-variant

PANEL STAT 0 0 3 4 "Temperature 1"
  ITEM INST HEALTH_STATUS TEMP1
END

PANEL STAT 3 0 3 4 "Temperature 4"
  ITEM INST2 HEALTH_STATUS TEMP4
END

PANEL STATE 6 0 3 2 "Ground station 1"
  ITEM INST HEALTH_STATUS GROUND1STATUS
END

PANEL STATE 6 2 3 2 "Ground station 2"
  ITEM INST HEALTH_STATUS GROUND2STATUS
END

PANEL LIMITS 9 0 3 4 "Limits"
  TARGET INST
  TARGET INST2
END

PANEL GRAPH 0 4 8 7 "Temperatures"
  ITEM INST HEALTH_STATUS TEMP1
  ITEM INST HEALTH_STATUS TEMP2
  ITEM INST2 HEALTH_STATUS TEMP1
    ITEM_SETTING COLOR "#938bdb"
  SETTING THRESHOLDS INST HEALTH_STATUS TEMP1
END

PANEL VALUES 8 4 4 7 "Health"
  ITEM INST HEALTH_STATUS TEMP1
  ITEM INST HEALTH_STATUS TEMP2
  ITEM INST HEALTH_STATUS TEMP3
  ITEM INST HEALTH_STATUS COLLECT_TYPE
  ITEM INST HEALTH_STATUS DURATION
END

PANEL COMMAND 0 11 4 6 "Collect"
  COMMAND INST COLLECT
  PARAMETER TYPE NORMAL
  PARAMETER DURATION 1
  SETTING CONFIRM HOLD
END

PANEL COMMAND 4 11 4 6 "Collect procedure"
  SCRIPT INST/procedures/collect.rb
  SETTING DETAILS "Runs a NORMAL then a SPECIAL collect."
  SETTING CONFIRM CLICK
END

PANEL SCREEN 8 11 4 6
  SCREEN INST HS
END
```

The COSMOS demo plugin has more examples in
`openc3-cosmos-demo/targets/INST/dashboards/`.

## Checklist

1. **Use real names.** Take target, packet, item, command and parameter names
   from the target's `cmd_tlm/*.txt` files, or from the API (`get_target`,
   `get_tlm_packet`, `get_cmd`). Names aren't checked against the system
   when the file is parsed; a wrong name only shows as missing data.
2. **Pick the panel for the job:**
   - STAT for a headline number
   - GAUGE for a number where its place in a range matters
   - STATE for a status with states
   - GRAPH for trends
   - VALUES for a group of related values
   - LIMITS for an overview of what's out of limits
   - COMMAND for frequent actions
3. **Lay out without overlaps.** Every row's widths add up to 12 or less.
   Put the most important panels at the top left: phones show panels in that
   order.
4. **Keep it parseable:**
   - quote titles and colors
   - one `END` per `PANEL`
   - `ITEM_SETTING` right after its `ITEM`
   - only the keywords each type allows (the table above)
   - item limits: STAT, GAUGE and STATE take 1 item, GRAPH up to 6
5. **Check it.** Open the dashboard: a banner lists any problems with line
   numbers, and **Code** shows the file with the problems marked. Problems
   include unknown keywords or settings, out-of-range values, and panels
   missing items or using a role that isn't declared.

## Where the format is defined

In `openc3-cosmos-init/plugins/packages/openc3-cosmos-tool-dashboards/src/tools/Dashboards/`:

- `dashboardParser.js`: the keywords, and the parser and serializer
- `panels/registry.js`: each panel type's keywords, item limits, settings and
  defaults
- `panels/options.js`: setting value types (boolean, select, number, text,
  color, item)
- `layout.js`: the grid constants and the tablet and phone layouts

Settings declared in `registry.js` are what the parser accepts. If this file
and the code disagree, the code is right.
