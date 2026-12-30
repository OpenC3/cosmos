# Design: COSMOS Ontologies

Status: agreed design. Phase 1 is planned in
[ontologies-phase1.md](ontologies-phase1.md) and phase 2 in
[ontologies-phase2.md](ontologies-phase2.md).

## Summary

An ontology is a named, versioned contract for one kind of capability, such as
`GAMEPAD`, `BATTERY` or `POWER_SUPPLY`, written as standard commands and
telemetry. A target declares that it implements an ontology and maps its own
packets onto it. Its native definitions don't change.

What that buys:

- **A standard interface for free.** Most ontologies come with a prebuilt
  Dashboards panel. A plugin author writes a mapping, not a UI.
- **Portable dashboards, scripts and screens.** They refer to a role such as
  `$PAD` instead of a target name.
- **Reusable behaviors.** One TELEOP behavior connects any `GAMEPAD` to any
  `MOBILE_BASE`.

## Principles

1. **Small capabilities, not device types.** A robot dog is `MOBILE_BASE` +
   `BATTERY`, not `ROBOT_DOG`. A power supply is one `POWER_SUPPLY` per channel.
2. **Ontology packets are ordinary packets** on the implementing target, so
   existing tools work without knowing about ontologies.
3. **Reuse COSMOS syntax**: packet definitions, conversions, and
   `TARGET PACKET ITEM` names.
4. **Fail at install, not at runtime.**
5. **Design each ontology together with its panel.** If the panel needs
   something the ontology doesn't provide, the ontology is incomplete.

## Packaging

Ontologies live in an `ontologies/` folder inside a plugin:

```
ontologies/GAMEPAD/
  1.0.txt             the contract, one file per version
  2.0.txt
  dashboards/         dashboards written against the ontology
  procedures/         scripts written against the ontology
  screens/            later phase
```

Panels use the existing plugin panel build (`PANEL` in `plugin.txt`,
`tools/panels/<NAME>/<NAME>.js`).

Dashboards and screens are listed today only when they belong to an installed
target. Listing must also cover ontologies, under the ontology's name.

The standard ontologies and their panels ship as a plugin installed by default,
the way COSMOS installs its own tools. Device plugins can then
rely on them being present, and anyone can publish more. The COSMOS development
team approves changes to the standard ontologies.

## Defining an ontology

```
ONTOLOGY GAMEPAD 1.0 "Two-stick gamepad"

TELEMETRY GAMEPAD STATE BIG_ENDIAN "Current controller state"
  APPEND_ITEM LEFT_X 32 FLOAT "Left stick X"
    RANGE -1.0 1.0
    SEMANTIC "Right is positive"
  APPEND_ITEM BUTTON_BOTTOM 8 UINT "Bottom face button"
    STATE RELEASED 0
    STATE PRESSED 1
  APPEND_ITEM LEFT_TRIGGER 32 FLOAT "Left trigger"
    RANGE 0.0 1.0
    OPTIONAL
```

| Keyword | Meaning |
| --- | --- |
| `ONTOLOGY <Name> <Version> "<Description>"` | Starts a definition. The version matches the file name. A major version can break existing targets |
| `OPTIONAL` | A packet, command, item or parameter that implementations may leave out |
| `RANGE <Min> <Max>` | Fixed range every implementation must meet, e.g. -1 to 1 |
| `SEMANTIC "<Text>"` | Meaning, such as sign conventions |

Commands use `COMMAND` and `APPEND_PARAMETER`, whose minimum and maximum take the
place of `RANGE`. `REQUIRED` means the sender must give a value.

**Ranges that depend on the device.** A supply's maximum voltage can't be fixed
by the ontology. A parameter with `nil` limits takes the range of the native
parameter it maps to, and panels use that range for validation and scales.

**Optional parameters** are always accepted at their default value, so a script
that sends `VY 0` works on a robot that can't strafe.

### Several versions

Every version has a complete definition in its own file, and all of them are installed
together. Things built for version 1 keep working after version 2 is added:

- **A target has one set of packets**, whatever versions it meets. `IMPLEMENTS BATTERY 1`
  names the version it must meet, or the install fails. COSMOS then checks the target
  against every other installed version and records all that it meets.
- **A new version can require more, or leave something out**, and a target can still meet
  both. If it changes the units, range or states of an item, a target meets one or the other.
- **Extra items are allowed.** `MAP_ITEM`, `MAP_PARAM`, `MAP_TLM` and `MAP_CMD` take names the
  ontology doesn't have. If another version defines the name, that definition is used.
  Otherwise it's copied from the target's own item. One which can't be copied is left out with
  a note instead of failing the install, since the version which defines it may just not be
  installed.
- **Roles and panels ask for one version** and accept every target which meets it. Panels made
  from a definition use the newest version the target meets.

## Implementing an ontology

In `target.txt`, or under `TARGET` in `plugin.txt` to add an ontology to someone
else's target. Mappings nest under their `IMPLEMENTS` line.

```
IMPLEMENTS GAMEPAD 1
  MAP_TLM STATE STATE
    MAP_ITEM LEFT_X LEFT_X
      POLY_READ_CONVERSION -1.0 0.0078125
    MAP_ITEM LEFT_Y LEFT_Y
      POLY_READ_CONVERSION 1.0 -0.0078125
    MAP_ITEM BUTTON_BOTTOM BUTTON_CROSS
  MAP_TLM STATE BTSTATE
    ...
```

- `MAP_TLM <Ontology Packet> <Native Packet>` can repeat for the same ontology
  packet, to combine items from several native packets, or for alternatives. The
  DualSense sends `STATE` or `BTSTATE` depending on its mode.
- `MAP_ITEM` reads the native item's converted value, so existing scaling is kept.
  If the native item has states, it reads the raw value, because state names differ
  between devices (`ON` and `PRESSED`).
- A conversion under `MAP_ITEM` applies to that value. Conversions are the existing
  ones, which already work in Ruby and Python.
- A target whose native packets already match needs no mappings; they are only
  validated.

### Commands

```
IMPLEMENTS POWER_SUPPLY 1 AS CH2 "Channel 2"
  MAP_CMD ON OUTPUT
    SET_PARAM STATE ON
    SET_PARAM CHANNEL 2
  MAP_CMD SET_VOLTAGE VOLTAGE
    MAP_PARAM VOLTAGE VOLTAGE
    SET_PARAM CHANNEL 2
```

- `MAP_PARAM <Ontology Parameter> <Native Parameter>` passes a value through,
  with an optional conversion.
- `SET_PARAM <Native Parameter> <Value>` sends a constant.
- **Code adapters** (Ruby or Python, from phase 3) cover what a mapping can't: one command
  that becomes several, or that depends on current state. The Tumbller needs one
  because it only has `FORWARD`, `LEFT`, `STOP` and similar. An ontology can also
  ship a default adapter for a command, used when a target doesn't map it.

### Several instances on one target

`AS <Instance> ["<Label>"]` names an instance. It is required for multi-channel
supplies, where one native packet carries every channel, and for targets with
several switches.

| Declaration | Packet |
| --- | --- |
| `IMPLEMENTS GAMEPAD 1` | `GAMEPAD_STATE` |
| `IMPLEMENTS POWER_SUPPLY 1 AS CH2` | `POWER_SUPPLY_CH2_STATUS` |

- One instance may be unnamed. Suffixes are never added automatically, because
  renaming a packet splits its history.
- The ontology, instance and packet names are stored as metadata. Packet names
  are never parsed to find them.
- Capability flags (which optional parts exist) are per instance.

## How it runs

**Install.** Required parts must be mapped, names must exist, ranges and states
must be compatible, and generated packet names must not collide. The resolved
definition is copied into the target, so upgrading or removing an ontology
plugin doesn't change installed targets until they are reinstalled. Plugins are
only installed by Ruby, so Python reads the generated packets but never parses an
ontology.

**Telemetry.** Ontology packets are generated in `DecomCommon.decom_and_publish`
when a source packet is decommutated. They reach the CVT, the decom stream and
the TSDB, but not the raw logs. Reingest uses the same code, so it regenerates
them. By default it uses the target version that wrote each log, so logs from
before a mapping existed produce no ontology packets.

**`LATEST`** never resolves to an ontology packet, the same rule as
`LIMITS_GROUP`. Otherwise `DUALSENSE LATEST LEFT_X` could return -1 to 1 where
scripts expect 0 to 255.

**Commands.** The API authorizes and queues the ontology command like any other.
The interface microservice then translates it, and runs the hazardous and
critical checks on the native commands that result. Both are recorded and linked.

**Limits.** Ontology items don't raise alarms of their own, or every
fault would be reported twice. They show the limits state of the native item they
are mapped from, and native items keep their existing limits.

Ruby and Python need equal support, including sharding: generated packets belong
to the target's `db_shard`.

## Roles

A role is a virtual target name starting with `$`. It keeps the usual tuple in
every form COSMOS accepts:

```python
ontology_role("GAMEPAD")
tlm("$GAMEPAD STATE LEFT_X")
tlm("$GAMEPAD", "STATE", "LEFT_X")
get_tlm_values(["$GAMEPAD__STATE__LEFT_X__CONVERTED"])
```

`$GAMEPAD STATE LEFT_X` becomes `XBOX1 GAMEPAD_STATE LEFT_X`, or
`RX1 GAMEPAD_P1_STATE LEFT_X` for a named instance.

- **Ontology packets only.** `$BASE LEG_WAVE` is an error. Code that needs a
  native packet uses the real target name.
- **Resolved in the client**, because an assignment belongs to one dashboard
  view, script run or binding. The server only sees real names.
  - Scripts: `ServerProxy` (Ruby) and `ApiServerProxy` (Python)
  - Dashboards: `DashboardGrid`
  - Screens (later): `processWidget` and the button sandbox's `callApi`
- **Results contain real names.** `get_packets` results also carry the role and
  ontology packet name.
- A role alone, where no packet is expected, becomes the real target name.
- Real target names can no longer start with `$`.

## Dashboards

```
DASHBOARD "Teleop"
  ROLE PAD GAMEPAD 1 XBOX1

PANEL GAMEPAD 0 0 6 6
  TARGET $PAD
END

PANEL GRAPH 6 0 6 6 "Sticks"
  ITEM $PAD STATE LEFT_X
  ITEM $PAD STATE LEFT_Y
END
```

`ROLE <Name> <Ontology> <Version> [<Target>]` declares a role and optionally
saves its target. `[<Instance>]` can be added after the target once named
instances exist.

**Creating a role.** Each ontology panel gets a role of its own, written by the
panel dialog, so choosing a target changes only that panel. The dialog can also
use the role of other panels so they always match. A copy of a panel gets its
own role, and a role goes away with the last panel using it.

**Choosing a target.** While editing, a panel that uses a role has a menu next to
its title, which says how many other panels it changes. Nothing is in the
dashboard's header, since a dashboard can have many ontologies. While viewing,
the target is only shown, so nobody switches it by accident. The exception is a
role without a saved target ("Choose when viewing"), where the viewer uses the
same menu. The target comes from the first of these that names one:

1. The URL, e.g. `?PAD=XBOX1`
2. The target saved in the dashboard
3. The last choice in this browser
4. The only conforming target

If that target can't fill the role, the panel asks for one. This includes a target
named by the URL or the last choice. The dashboard never switches to another
target by itself, since a `STOP` button could end up controlling the
wrong robot.

**Saving.** While editing, the menu changes the saved target. A viewer's choice
updates the URL and is remembered in the browser. Dashboards shipped with an
ontology leave the target blank.

**Implementation notes**

- The model keeps `$PAD`. `DashboardGrid` resolves a copy only for the panel
  component and polling. Configure and Duplicate must use the original panel, or
  real names are saved to the file.
- Resolved copies are cached. `CommandPanel` reloads when its command object
  changes, so rebuilding copies would clear a half-filled form.
- Panels without roles pass through untouched.
- `item` options such as `THRESHOLDS` are resolved too, including in plugin
  panels.

**LIMITS panels.** `TARGET $ROBOT` lists only faults on items mapped into that
role. `TARGET DOG1` still lists everything on the target.

## Panels

- An ontology panel takes a `TARGET` (a role, or a real target with an optional
  instance) instead of `ITEM` lines.
- The panel's definition names its ontology, e.g. `GAMEPAD 1`. Several panels can
  support one ontology.
- **Fallback panel:** an ontology with no dedicated panel gets one built from its
  definition. Ranges become bars, states become indicators, commands become
  buttons.
- **Generated target dashboards:** one panel for each ontology instance a target
  implements, plus LIMITS.

Panel SDK additions:

| Addition | Why |
| --- | --- |
| `item('STATE', 'LEFT_X')`, `has('RUMBLE')` | Access by ontology name, and hiding optional features |
| `useOntologyCommands`, `CommandButton`, `CommandStatus` | Holding to send, hazardous confirmation and critical approval, shared with `CommandPanel` |
| Live values | Dashboards poll once a second by default, too slow for sticks |

Panel names are global and a clash skips the second panel. The custom panel guide
uses `BATTERY` as its example, so standard names need reserving early.

## Standard ontologies

`GAMEPAD`, `BATTERY`, `LIGHT`, `SWITCH` and `POWER_SUPPLY` are at version 1.0. The
others are 0.1 drafts to refine alongside each panel, and can change until they reach 1.0.

| Ontology | Existing plugins whose definitions fit |
| --- | --- |
| `GAMEPAD` | DualSense, DualShock 4 |
| `BATTERY` | DualSense, DualShock 4, rover, Shelly H&T, RASCUBE |
| `SWITCH` | Govee, SCPI supply, relay board, rover search light |
| `LIGHT` | Govee, DualSense light bar, rover search light |
| `POWER_SUPPLY` | SCPI supply |
| `MOBILE_BASE` | Rover, Tumbller |
| `TEMPERATURE_SENSOR` | Shelly H&T, RASCUBE |
| `HUMIDITY_SENSOR` | Shelly H&T |
| `IMU` | RASCUBE, DualSense, rover |
| `EARTH_POSITION` | RASCUBE, ASTROCAST |

Not drafted yet: a camera, which depends on how video panels work, and a multimeter,
whose units change with its measurement function.

### GAMEPAD

Sticks (-1 to 1), triggers, face buttons, shoulders, start, select and D-pad are
required. Each trigger has a position (0 to 1) and a button (`RELEASED` or
`PRESSED`). Face buttons are named by position, because Xbox and Switch print
the same letters in different places.

Every other button on Xbox, PlayStation and Switch controllers is optional: stick
presses, home, capture, touchpad, mute, chat, four rear paddles and two function
buttons.

`RUMBLE` is an optional command with `STRONG` and `WEAK` motors from 0 to 1. Targets can
map it from phase 2. First implementations: DualSense, DualShock 4.

### BATTERY

| Item | |
| --- | --- |
| `LEVEL` | Percent, required |
| `VOLTAGE`, `CURRENT` | Volts, amps, optional |
| `CHARGING` | State, optional |

A voltage alone doesn't make something a `BATTERY`. A device that reports only
voltage, like the RASCUBE, can implement it by mapping `LEVEL` from voltage with a
conversion for its battery's discharge curve.

### SWITCH

Any on/off control: a light, a relay, a mode.

| | |
| --- | --- |
| Commands | `ON`, `OFF`, `TOGGLE` |
| Telemetry | `STATUS STATE` (`OFF`, `ON`, `UNKNOWN`), optional |

`ON` and `OFF` are required, and `TOGGLE` is optional. Separate commands map without code to both styles of
device: Govee has `ON` and `OFF`, and the rover has one `SET_SEARCH_LIGHT` that takes
a value. They can also carry different hazardous flags.

`TOGGLE` maps to a native toggle if the device has one. Otherwise the ontology's
default adapter sends the opposite of the last reported state, and fails if that
state is unknown. The last report can be out of date, so scripts that
need a specific state should send `ON` or `OFF`.

`UNKNOWN` is for a device that reports but can't tell, such as a hub that lost contact with
its relay. `OFF` is 0 and `ON` is 1, as on most devices, so those map without a conversion.
Without any readback, the panel also shows the state as unknown, not as last commanded.

### LIGHT

| | |
| --- | --- |
| Commands | `ON`, `OFF`, optional `SET_BRIGHTNESS`, `SET_COLOR`, `SET_COLOR_TEMPERATURE` |
| Telemetry | `STATUS`, optional: `STATE`, optional `BRIGHTNESS`, `RED`, `GREEN`, `BLUE`, `COLOR_TEMPERATURE` |

Brightness is a percent and colors are 0 to 255. Color temperature has no fixed range,
because it depends on the light. A light can also implement `SWITCH`.

### POWER_SUPPLY

One instance per channel.

| | |
| --- | --- |
| Commands | `ON`, `OFF`, `SET_VOLTAGE`, `SET_CURRENT` |
| Telemetry | `STATUS`: `OUTPUT`, `SET_VOLTAGE`, `SET_CURRENT`, `MEAS_VOLTAGE`, `MEAS_CURRENT`, optional `MEAS_POWER` and `MODE` (CV, CC or OTHER) |

A channel can also implement `SWITCH`, so a power-cycle script written for
`SWITCH` works on it. The plugin declares both; ontologies don't inherit from each
other.

### MOBILE_BASE

`VELOCITY` (`VX`, optional `VY`, `WZ`), a required `STOP`, and arm/disarm.
Velocity is normalized to -1 to 1, because none of the current
robots accepts m/s. Maximum speed can be optional metadata. Forward, left and turning
left are positive, as in ROS. `ARM`, `DISARM` and `STATUS ARMED` are optional. First
implementations: rover (a mapping), Tumbller (an adapter).

### Sensors

All telemetry only, in a `STATUS` packet. One instance per sensor.

| Ontology | Required | Optional |
| --- | --- | --- |
| `TEMPERATURE_SENSOR` | `TEMPERATURE` (Celsius) | |
| `HUMIDITY_SENSOR` | `HUMIDITY` (percent) | |
| `IMU` | `GYRO_X/Y/Z` (deg/s), `ACCEL_X/Y/Z` (m/s^2, including gravity) | `MAG_X/Y/Z` (microteslas) |
| `EARTH_POSITION` | `LATITUDE`, `LONGITUDE` (degrees) | `ALTITUDE`, `SPEED`, `COURSE`, `VALID`, `SATELLITES` |

Temperature and humidity are separate so a device with only one can still conform.
`IMU` uses the sensor's own axes, because mounting differs between devices.

## Behaviors and bindings

A behavior is plugin logic with typed roles. A binding assigns targets to them
and runs it as a microservice.

```
BEHAVIOR TELEOP
  ROLE INPUT GAMEPAD 1
  ROLE OUTPUT MOBILE_BASE 1
  MICROSERVICE teleop.py
  OPTION MAX_SPEED 1.0
```

TELEOP also needs button-to-command options. Much of the existing rover and
Tumbller scripts is buttons triggering robot-specific commands such as
`LEG_WAVE`, which `MOBILE_BASE` doesn't cover.

Success test: one TELEOP replaces `dualsense_leg_control.py` and
`dualsense_control.py`.

Running behaviors on the bridge host is deferred. The host has no target
definitions by design, and running there skips command logging and critical-command
checks. Setting the interface and decom update intervals to 0 first removes up to
about 200 ms of batching.

## Safety for motion

- **Required `STOP`** that takes priority over queued commands.
- **Latest wins** for setpoint commands, so old velocities don't run late.
- **Watchdog**, with the implementation declaring where it is enforced: device,
  bridge host or COSMOS. One in COSMOS can't stop a robot whose link has dropped.
- **Command authority doesn't apply to bindings**, the same as for commands sent by
  scripts. Panel controls are manual commands, so it does apply to them. Someone
  taking over a robot stops the binding, so the `MOBILE_BASE` panel should show when
  one is active and offer to stop it.
- **One active binding per commanded target**, so two gamepads can't
  drive one robot at the same time.

## APIs

Ruby and Python: `get_ontologies`, `get_ontology`, `get_ontology_instances`,
`target_implements`, `ontology_role`, and binding management in the bindings
phase. Each needs `scripting-api.md` updates.

## Later integration

- **Enterprise permissions:** custom roles can already grant `cmd` on a specific
  target and packet, so "ontology commands but not raw commands" works today,
  one entry per packet.
- **Plugin Store:** browse by ontology, and suggest setups in Discover Hardware.
- **Conformance kits:** test scripts shipped with an ontology.
- **Fleet roles:** a role meaning every conforming target, e.g. all batteries in
  one table.

## Phases

| Phase | Deliverables |
| --- | --- |
| 1. Telemetry | `GAMEPAD` and `BATTERY` from the DualSense and DualShock 4, telemetry mappings, panels for all ten ontologies (those with required commands stay hidden until phase 2), the fallback panel, dashboard roles with the header picker, role-limited LIMITS |
| 2. Simple commands | `SWITCH`, `LIGHT` and `POWER_SUPPLY` on real targets, command mappings, `AS` instances, script roles, generated target dashboards |
| 3. Motion | Code adapters, driving controls in the `MOBILE_BASE` panel, safety rules, then bindings and TELEOP |
| 4. Screens and ecosystem | Roles in screens, ontology screens, store and discovery, conformance kits |

`SWITCH` and `POWER_SUPPLY` come before `MOBILE_BASE` because they don't need the
motion safety work. `TOGGLE` is a small first use of code adapters in phase 3.
