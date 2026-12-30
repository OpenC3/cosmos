---
title: Dashboards
description: Build at-a-glance operations dashboards from telemetry, limits, commands and screens
sidebar_custom_props:
  myEmoji: 📊
---

## Introduction

Dashboards puts the telemetry, limits and commands you care about on one page. A dashboard is a grid of panels: big single values with sparklines, gauges, states, graphs, tables of values, the items out of limits, command buttons and even existing Telemetry Viewer screens. The whole dashboard rolls up into one health banner, so you can see at a glance whether everything is nominal.

![Dashboards](/img/dashboards/dashboards.png)

Each dashboard is a plain text file saved in a target, so dashboards can be shipped in plugins, versioned and edited by hand, the same way as telemetry screens.

## Selecting a Dashboard

Click **Dashboards** in the header (or press **Ctrl+O**, **⌘O** on a Mac) to open the dashboard selector.

![Dashboard Selector](/img/dashboards/dashboard_selector.png)

- **Starred** lists the dashboards you've starred. Star a dashboard with the star next to its name in the header or in the list. Stars are saved in your browser only.
- **Folders** has one folder per target. Each dashboard is saved in a target, as `TARGET/dashboards/NAME.txt`.
- A target without dashboards which implements an [ontology](../configuration/ontology.md) has a [generated dashboard](#generated-dashboards).
- **Ontologies** has one folder per [ontology](../configuration/ontology.md) that comes with dashboards. They work with any target which implements the ontology: see [Choosing Targets](#choosing-targets). It's left out when there are none.
- **Search** covers every folder by name and title; pick a folder to narrow the results.
- Each row shows the dashboard's icon, title, file and number of panels. The dashboard you have open is tagged **Open**. Use the copy icon to duplicate a dashboard into another target or name.
- **New** creates an empty dashboard.

The selector works from the keyboard: **↑** **↓** move through the folders, **→** or **Enter** opens a folder, then **↑** **↓** move through its dashboards and **Enter** opens one. **←** goes back to the folders.

Dashboards remembers the last dashboard you opened and opens it the next time. The URL names the open dashboard (`/tools/dashboards/TARGET/NAME`), so you can bookmark or share a link to it.

### File Menu

- **New Dashboard** creates an empty dashboard in a target you choose
- **Version History** shows earlier saved versions of the dashboard and restores one (Enterprise)
- **Delete Dashboard** deletes the open dashboard

### Help Menu

- **Keyboard Shortcuts** lists every shortcut in Dashboards
- **Migrating from Telemetry Viewer** explains how to bring screens over and which panels replace which widgets

## Viewing a Dashboard

- **Health banner**: the worst status of any panel. **Nominal** when everything is within limits, **Caution** or **Critical** with the number of panels affected and a button that scrolls to the worst one, or **Stale** when telemetry stops arriving. Each panel's border also takes its status color.
- **Item details**: click a value to see it larger with its raw value, packet time, description and limits.
- **Full screen**: press **V** with the mouse over a panel (or focus in it), or click the full screen button in its header, to show just that panel over the whole dashboard. **V** or **Esc** goes back.
- **Off screen problems**: when a panel out of limits is scrolled out of view, a colored bar at the top or bottom of the grid points to it; click it to scroll there.

### Changing the Time Range

Graphs and sparklines show the last few minutes of history, backfilled when the dashboard opens and then updated live. Pick how much from the time range menu in the header: one of the quick ranges or a custom range from 30 seconds up to 24 hours. Your choice is remembered in this browser and applies to every dashboard.

![Time Selector](/img/dashboards/time_selector.png)

Hover over any graph or sparkline to see the values at that time. The time is shared, so every graph and sparkline on the dashboard marks the same moment.

Graphs and sparklines draw the lowest and highest value of each thousandth of the time range, which is 0.3 seconds for 5 minutes. That keeps them fast and still shows every spike. For telemetry received more often than that, hovering shows one of those two values. Aggregate panels calculate their statistics from every value.

### Choosing Targets

Some panels work with any target that implements an [ontology](../configuration/ontology.md), such as any gamepad. The target's name is next to the panel's title.

A target can implement an ontology several times, such as a power supply with several channels. You then choose one of them, such as `PS CH2`, and the menu shows its label below it.

To change a panel's target, click **Edit** and choose another one in the menu next to its title. Each panel has its own target, unless the dashboard makes several follow the same one, such as a gamepad and a graph of its sticks. The menu then says how many other panels it changes.

A dashboard can also leave the choice to each person who views it. The panel then asks for a target, and you can change it in the same menu without editing the dashboard. Your choice is added to the URL, such as `?PAD=XBOX1`, so you can share a link to the dashboard with that target.

When a dashboard opens, the target comes from the first of these that names one:

1. The URL
2. The target saved in the dashboard
3. The target you last chose for this dashboard in this browser
4. The only target that implements the ontology

If that target isn't installed or doesn't implement the ontology, the panel says so and stays empty. It never switches to a different target by itself, because a command could then go to the wrong one. The health banner counts panels without a target as not shown.

### Playback

Click **Playback** to look at the dashboard as it was at an earlier time, using the same playback controls as [Telemetry Viewer](tlm-viewer.md). Pick a date and time, then play, pause, step or skip. Every panel shows the telemetry as of the playback time, graphs show the time range leading up to it, and commands are disabled. Click **Playback** again to go back to live telemetry.

## Building a Dashboard

Click **Edit** to change the open dashboard. While editing, telemetry keeps updating but panels don't send commands or run scripts.

- **Add panel** opens the panel dialog
- Drag a panel's header to move it and its bottom right corner to resize it. Panels never overlap: others move out of the way.
- Use the buttons in a panel's header to **Configure**, **Duplicate** or **Delete** it, or press **E** with the mouse over a panel to configure it
- With a panel focused, the **arrow keys** move it and **Shift+arrows** resize it
- **Undo** and **Redo** (**Ctrl+Z**, **Ctrl+Shift+Z**) step through your changes
- Click the dashboard's icon to pick its icon and color, and edit its title next to it
- Choose the target of a panel for an [ontology](#choosing-targets) in the menu next to its title. **Choose when viewing** leaves the choice to each person who views the dashboard.
- A copy of a panel for an ontology has its own target
- **Save** writes the dashboard; **Cancel** goes back to the saved version

### The Panel Dialog

![Add Panel Dialog](/img/dashboards/add_panel_dialog.png)

Pick the panel **Type** and an optional **Title**, then fill in what the panel shows: telemetry items for most panels, targets for Limits, a command or script for Command, a screen for Screen. Items can come from any target. The **Options** below change with the panel type, and **Size** sets the panel's width (quick buttons for ¼ to full width) and height in rows. The **Code** tab shows the panel as text.

### 12 and 24 Column Grids

Dashboards are laid out on a grid of 12 columns, which fits most screens. Choose 24 columns when you create a dashboard for big monitors and ultra wide screens, where 12 columns makes panels too wide. Rows have a fixed height.

You lay a dashboard out once, for the desktop. On narrower screens it rearranges itself and nothing extra is saved:

- **Tablet** (1000 pixels wide or less): panels a third of the grid wide or narrower take half the width, the rest go full width
- **Phone** (600 pixels wide or less): every panel takes the full width, side by side panels reading left column first

Single value panels adapt to their size too. For example, a Stat panel only two columns wide shortens its value (`12.35k`, `1.23M`) and drops its target and packet from the header, and a short Stat panel draws its graph behind the value.

## Panels

| Panel     | Shows                                                                                                                          | Options                                                                                          |
| --------- | ------------------------------------------------------------------------------------------------------------------------------ | ------------------------------------------------------------------------------------------------ |
| Stat      | One value, big, with a limits bar and a sparkline over the time range                                                          | Show packet time, graph, limits on the graph and limits bar; line color                          |
| Gauge     | One value on a dial with its limits as colored zones                                                                           | Show packet time; item limits or custom red / yellow limits; scale minimum and maximum           |
| State     | The current state of an item, such as `CONNECTED`, with its status color                                                       | Show packet time                                                                                 |
| Graph     | Up to 6 items over the time range, with limits drawn as bands and dashed lines                                                 | Which item's limits to draw; how often to redraw; line colors                                    |
| Values    | A table of items with their status, limits bars and units                                                                      | Show limits bars                                                                                 |
| Aggregate | Statistics of each item over the time range: min, max, average, median, percentile, std dev, range, first, last, sum and count | Which statistics; percentile; limits bar                                                         |
| Limits    | The items currently out of limits for the chosen targets, worst first, and how long they've been out                           |                                                                                                  |
| Screen    | An existing [Telemetry Viewer screen](../configuration/telemetry-screens.md); edit the screen right in the panel dialog        |                                                                                                  |
| Command   | A command with preset parameters, or a button that runs a script. Critical commands go through the usual approval.             | Hold or click to send; parameters to hide; details text; open Script Runner when a script starts |
| Text      | Notes, procedures, links and tables written in markdown, with a preview in the panel dialog                                    |                                                                                                  |

## The Dashboard File

Click **Code** to see the dashboard as text. You can edit it there, and problems are reported with their line numbers. The same text is what's saved to `TARGET/dashboards/NAME.txt`, so dashboards can also be written by hand and shipped in a plugin's targets like screens are.

```text
DASHBOARD "INST Overview"
  COLUMNS 24
  SETTING ICON mdi-satellite-variant
  SETTING COLOR "#00c7cb"
  SETTING POLLING_PERIOD 1

PANEL STAT 0 0 3 4 "Temperature 1"
  ITEM INST HEALTH_STATUS TEMP1
    ITEM_SETTING COLOR "#f6a25b"
  SETTING PACKET_TIME FALSE
END

PANEL GRAPH 3 0 9 7 "Temperatures"
  ITEM INST HEALTH_STATUS TEMP1
  ITEM INST HEALTH_STATUS TEMP2
  SETTING THRESHOLDS INST HEALTH_STATUS TEMP1
END

PANEL LIMITS 0 7 4 6 "Limits"
  TARGET INST
  TARGET INST2
END

PANEL COMMAND 4 7 4 6 "Collect"
  COMMAND INST COLLECT
  PARAMETER TYPE NORMAL
  PARAMETER DURATION 1
  SETTING CONFIRM HOLD
END

PANEL SCREEN 8 7 4 13
  SCREEN INST HS
END
```

| Keyword        | Usage                                                                                                                                                           |
| -------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `DASHBOARD`    | `DASHBOARD <Title>`: first line of the file                                                                                                                     |
| `COLUMNS`      | `COLUMNS <12 or 24>`: the grid, before the first panel. 12 when left out.                                                                                       |
| `ROLE`         | `ROLE <Name> <Ontology> <Version> [Target] [Instance]`: a [role](#roles), before the first panel                                                                 |
| `SETTING`      | `SETTING <Name> [Values...]`: after `DASHBOARD`, a dashboard setting (`ICON`, `COLOR`, `POLLING_PERIOD` in seconds); inside a panel, one of the panel's options |
| `PANEL`        | `PANEL <Type> <Column> <Row> <Width> <Height> [Title]`: starts a panel. Column and row start at 0; width is in columns and height in rows.                      |
| `ITEM`         | `ITEM <Target> <Packet> <Item> [Value Type]`: a telemetry item                                                                                                  |
| `ITEM_SETTING` | `ITEM_SETTING <Name> [Values...]`: an option for the `ITEM` above it, such as `COLOR`                                                                           |
| `TARGET`       | `TARGET <Target> [Instance]`: a target for a Limits panel, or the one shown by a [panel for an ontology](#panels-for-ontologies), which can also take an instance |
| `COMMAND`      | `COMMAND <Target> <Command>`: the command a Command panel sends                                                                                                 |
| `PARAMETER`    | `PARAMETER <Parameter> <Value>`: a preset command parameter                                                                                                     |
| `SCRIPT`       | `SCRIPT <Script>`: the script a Command panel runs, e.g. `INST/procedures/collect.rb`                                                                           |
| `SCREEN`       | `SCREEN <Target> <Screen>`: the screen a Screen panel shows                                                                                                     |
| `END`          | Ends a panel                                                                                                                                                    |

Settings are only written when they differ from their defaults.

### Update Rate

Dashboards get new values once a second. To change that, add a `POLLING_PERIOD` setting after `DASHBOARD`, in seconds from 0.02 to 3600:

```text
DASHBOARD "Fast"
  SETTING POLLING_PERIOD 0.5
```

`GAMEPAD` and `IMU` panels have their own rate, because they show things that move. They update every 0.1 seconds unless you change **Update every** in the panel dialog, whatever the dashboard's setting is.

Graph panels are streamed and don't use either setting. They redraw every 0.1 seconds. To save processor time in the browser, set **Redraw every** in the panel dialog to a longer time, up to 1 second. Sparklines and Aggregate panels update once a second.

Every open copy of a dashboard asks COSMOS for its values as often as the dashboard's setting says, so be careful with short periods there. Panels with their own rate don't ask: COSMOS checks for new values that often, and sends the ones that changed over a web socket. If that connection is lost, those panels update with the rest of the dashboard until it's back.

#### Faster than 0.1 Seconds

COSMOS itself only refreshes the current values of a target every 0.1 seconds, however often its packets arrive. For a panel that updates more often than that, shorten both intervals in the target's `plugin.txt` as well: the interface's [UPDATE_INTERVAL](../configuration/interfaces.md#update_interval) and the target's [DECOM_UPDATE_INTERVAL](../configuration/plugins.md#decom_update_interval). This takes more processor time.

```cosmos
TARGET ROVER ROVER
  DECOM_UPDATE_INTERVAL 0.02
INTERFACE ROVER_INT tcpip_client_interface.rb host.docker.internal 8080 8080 10.0 10.0
  MAP_TARGET ROVER
  OPTION UPDATE_INTERVAL 0.02
```

### Roles

A role is a name like `$PAD` that stands for whichever target is [chosen](#choosing-targets), out of the ones that implement an [ontology](../configuration/ontology.md). Panels which use the same role always show the same target. The panel dialog makes a role for each panel for an ontology. To use one in other panels, or to add one yourself, open the **Code** dialog. Add a `ROLE` line, then use the role's name with a `$` anywhere a panel takes a target:

```text
DASHBOARD "Gamepad"
  ROLE PAD GAMEPAD 1 XBOX1

PANEL GRAPH 0 0 8 7 "Left stick"
  ITEM $PAD STATE LEFT_X
  ITEM $PAD STATE LEFT_Y
END

PANEL LIMITS 8 0 4 7 "Limits"
  TARGET $PAD
END
```

- **Name**: starts with a letter, and only has letters, numbers and single underscores.
- **Version**: the oldest version of the ontology that has what the dashboard uses. `1` accepts targets which meet 1.0, 1.1 and later, but not ones which only meet 2.0: a target can [meet both](../configuration/ontology.md#several-versions). Before 1.0, the minor version must match: `0.1` doesn't accept 0.2.
- **Target**: the target to use unless another one is chosen. Leave it out to [choose when viewing](#choosing-targets), which is best for dashboards that you share.
- **Instance**: which one to use of a target that implements the ontology several times, such as `CH2` in `ROLE BUS POWER_SUPPLY 1 PS CH2`. In the URL, it's `?BUS=PS+CH2`.

Packets and items use the ontology's names, such as `STATE LEFT_X`. The target's own packets can't be used with a role, because another target wouldn't have them. A Limits panel with a role only lists the target's items which are mapped to the ontology, and with an instance, only the ones of that instance.

A Screen panel with a role, such as `SCREEN $PAD OVERVIEW`, shows the chosen target's own screen with that name. Roles can't be used inside a screen yet.

A Command panel with a role also uses the ontology's names, such as `COMMAND $LAMP SET_BRIGHTNESS`. If the chosen target doesn't [map that command](/docs/configuration/ontology#mapping-commands), the panel says that it isn't there.

:::tip[Start from Telemetry Viewer]
In [Telemetry Viewer](tlm-viewer.md), **File > Convert to Dashboard** saves the open screens as a new dashboard, one Screen panel per screen, ready to rearrange and add to.
:::

## Panels for Ontologies

COSMOS has standard panels for targets which implement one of the standard [ontologies](../configuration/ontology.md):

| Panel                | Shows                                                                                   |
| -------------------- | --------------------------------------------------------------------------------------- |
| `BATTERY`            | Charge remaining, and the voltage, current and charging state if there are any          |
| `EARTH_POSITION`     | Position on a map, with the track over the dashboard's time range                       |
| `GAMEPAD`            | Sticks, triggers and buttons of a gamepad                                               |
| `HUMIDITY_SENSOR`    | Relative humidity and its trend                                                         |
| `IMU`                | Rotation, acceleration and magnetic field in each axis                                  |
| `TEMPERATURE_SENSOR` | Temperature and its trend                                                               |
| `LIGHT`              | On, off, brightness and color                                                           |
| `MOBILE_BASE`        | Stop, arm and disarm. It has no driving controls.                                       |
| `POWER_SUPPLY`       | Output, measurements, and the voltage and current settings                              |
| `SWITCH`             | On, off and toggle, with the reported state                                             |

They are under **Ontologies** in the panel type picker, together with a panel for every other installed ontology, made from its definition and named after it. If several versions are installed, it uses the newest one the target meets. `MOBILE_BASE` isn't listed yet.

`POWER_SUPPLY` and `LIGHT` only accept what the target says it can do: a voltage above the channel's maximum can't be sent, and the slider for white covers the color temperatures of that light. Panels made from a definition check their inputs the same way.

`POWER_SUPPLY` shows `CC` (constant current) when the current limit holds the voltage below its setting. It uses the `MODE` the target reports, or else works it out from the settings and measurements.

Click the toggle in a `SWITCH` panel for the other state. It sends `ON` or `OFF`, or `TOGGLE` while the state is unknown, if the target has it. The toggle and the buttons are then off until the target reports its new state, for up to 5 seconds. A command that's marked hazardous asks for confirmation first.

The lamp in a `LIGHT` panel glows in the color and brightness the target reports. Click a color to send it, or the rainbow for any other color, which is sent when you release the mouse.

These panels take a target instead of items. In the panel dialog, **Target** is one of:

- A target that implements the ontology, or one instance of it, such as `PS CH2`.
- **Choose when viewing**: each person who views the dashboard [chooses](#choosing-targets) the target in the panel.
- **Same as other panels**: a [role](#roles) the dashboard already has. Choosing a target in one of the panels changes all of them.

The dialog gives each panel a role of its own, and adds it to the dashboard. In the dashboard file the target is one `TARGET` line:

```
PANEL GAMEPAD 0 0 6 8
  TARGET $PAD
END

PANEL BATTERY 6 0 3 3
  TARGET ROVER1
END
```

The colors of these panels come from the limits of the target's own items, so set limits there to get a warning, for example when a battery's charge is low.

The panels have a few options, which are `SETTING` lines in the dashboard file:

| Panel                                   | Setting          | Values                                                                                                 |
| --------------------------------------- | ---------------- | ------------------------------------------------------------------------------------------------------ |
| `EARTH_POSITION`                        | `VIEW`           | `WORLD` (default) shows the whole world, and `TRACK` zooms to the track                                |
| `GAMEPAD`, `IMU`                        | `POLLING_PERIOD` | [Seconds between updates](#update-rate), 0.1 by default                                                    |
| `HUMIDITY_SENSOR`, `TEMPERATURE_SENSOR` | `GRAPH`          | `TRUE` (default) or `FALSE` to leave out the trend                                                     |
| `MOBILE_BASE`, `POWER_SUPPLY`, `SWITCH` | `CONFIRM`        | `HOLD` sends when a button is held, and `CLICK` with one click. `HOLD` is the default, except for `SWITCH`. Stop always takes one click. |

The map is built in, so it also works without an internet connection. It only has coastlines, so at the scale of a city it shows the track on a grid.

The demo plugin's INST and INST2 targets implement all of those without commands. Open the **INST Gamepad and Battery** and **INST Position and Sensors** dashboards to try them without any hardware.

### Generated Dashboards

Every target which implements an ontology has a dashboard called **Standard Panels**, such as **PS Standard Panels**, without anybody writing one. It has a panel for each ontology the target implements, one for each instance if there are several, and the target's items which are out of limits. Ontologies without a panel in the panel type picker are left out, and so is a `SWITCH` which another panel already turns on and off, such as the output of a power supply.

It's made when you open it, so it always matches the installed version of the plugin. That also means it can't be changed. **Edit a copy** saves a normal dashboard with the same panels, which you can change and which doesn't follow the plugin anymore. To ship one with your plugin, copy the file it saves to the target's `dashboards` folder.

It's only listed while the target has no dashboards of its own, whether from the plugin or saved by a user. Its link always works: `/tools/dashboards/PS/_STANDARD`.

## Custom Panels

Plugins can add their own panel types, such as the map and 3D orbit panels below. They appear under **Plugins** in the panel type picker and work like the built-in panels: they get the panel dialog, settings, polling, limits status, playback and the health banner.

![Custom Panels](/img/dashboards/custom_panel_dashboard.png)

A plugin declares each panel type in its `plugin.txt` and ships it as one JavaScript file, built with Vue.js:

```cosmos
PANEL THERMAL
```

The [Panel Generator](/docs/getting-started/generators#panel-generator) creates the scaffolding (`cli generate panel ThermalPanel`), and the [Custom Panels](../guides/custom-panels.md) guide covers the panel definition, settings and the panel SDK. If a dashboard uses a panel type whose plugin isn't installed, the panel says so and is kept as written, so the dashboard can be saved without losing it.
