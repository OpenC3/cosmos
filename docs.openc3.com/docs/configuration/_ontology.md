---
sidebar_position: 11
title: Ontologies
description: Ontology definition file format and keywords
sidebar_custom_props:
  myEmoji: 🧬
---

{/* Be sure to edit _ontology.md because ontology.md is a generated file */}

An ontology is a standard set of commands and telemetry for one kind of capability, such as a gamepad or a battery. It fixes the names, units, ranges and states, so that anything written for the ontology works with every target which implements it.

COSMOS installs the following ontologies:

| Ontology           | Commands                                                  | Telemetry                                               |
| ------------------ | --------------------------------------------------------- | ------------------------------------------------------- |
| BATTERY            |                                                           | Charge level, voltage, current, and charging status     |
| EARTH_POSITION     |                                                           | Latitude, longitude, altitude, speed, and course        |
| GAMEPAD            | RUMBLE                                                    | Sticks, triggers, buttons, and directional pad          |
| HUMIDITY_SENSOR    |                                                           | Relative humidity                                       |
| IMU                |                                                           | Angular velocity, acceleration, and magnetic field      |
| LIGHT              | ON, OFF, SET_BRIGHTNESS, SET_COLOR, SET_COLOR_TEMPERATURE | On/off state, brightness, color, and color temperature  |
| MOBILE_BASE        | VELOCITY, STOP, ARM, DISARM                               | Armed state                                             |
| POWER_SUPPLY       | ON, OFF, SET_VOLTAGE, SET_CURRENT                         | Output state, settings, and measurements of one channel |
| SWITCH             | ON, OFF, TOGGLE                                           | On/off state                                            |
| TEMPERATURE_SENSOR |                                                           | Temperature                                             |

Ontologies with a version below 1.0 are drafts and can change in any release.

Use [get_ontologies](/docs/guides/scripting-api#get_ontologies) to list the installed ontologies, and [get_ontology](/docs/guides/scripting-api#get_ontology) to see everything one defines.

## Defining an Ontology

A plugin defines an ontology with the [ONTOLOGY](/docs/configuration/plugins#ontology) keyword in its plugin.txt file:

```cosmos
ONTOLOGY BATTERY
```

The definition is in `ontologies/BATTERY/ontology.txt`. Include the ontologies folder in the `s.files` line of the plugin's gemspec.

```cosmos
ONTOLOGY BATTERY 1.0 "Battery"

TELEMETRY BATTERY STATUS BIG_ENDIAN "Battery status"
  APPEND_ITEM LEVEL 32 FLOAT "Charge remaining"
    RANGE 0.0 100.0
    UNITS Percent %
  APPEND_ITEM CURRENT 32 FLOAT "Current"
    UNITS Amps A
    SEMANTIC "Positive while charging"
    OPTIONAL
```

Commands are defined the same way:

```cosmos
COMMAND LIGHT SET_BRIGHTNESS BIG_ENDIAN "Set the brightness"
  OPTIONAL
  APPEND_PARAMETER BRIGHTNESS 32 FLOAT 0.0 100.0 nil "Brightness"
    UNITS Percent %
    REQUIRED
```

Only one plugin in a scope can define an ontology with a given name. If your plugin can be installed more than once, put its ontologies in a separate plugin.

ERB is not run on ontology.txt, because an ontology must be the same on every system.

# Ontology Keywords

COSMOS_META
