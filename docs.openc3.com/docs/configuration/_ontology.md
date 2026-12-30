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

## Implementing an Ontology

A target implements an ontology by mapping its own commands and telemetry to it with [IMPLEMENTS](/docs/configuration/target#implements) in target.txt:

```cosmos
IMPLEMENTS GAMEPAD 1
  MAP_TLM STATE JOYSTICK
    MAP_ITEM LEFT_X AXIS_0
      POLY_READ_CONVERSION -1.0 0.0078431373
    MAP_ITEM BUTTON_BOTTOM BUTTON_CROSS
    MAP_ITEM DPAD_UP DIRECTION
      SEG_POLY_READ_CONVERSION 0 1
      SEG_POLY_READ_CONVERSION 2 0
      SEG_POLY_READ_CONVERSION 7 1
      SEG_POLY_READ_CONVERSION 8 0
```

This example leaves out the rest of the items GAMEPAD requires. It turns a 0 to 255 axis into the -1.0 to 1.0 range of the ontology, and a direction from 0 (up) clockwise to 7 (up left) into a button.

To map a target from someone else's plugin, put the same lines under its [TARGET](/docs/configuration/plugins#target) keyword in plugin.txt instead.

COSMOS checks the mappings when you install the plugin, and lists everything which is missing or doesn't fit. It then adds a telemetry packet to the target for each mapped packet, in this case `GAMEPAD_STATE`. Use it like any other telemetry packet:

```python
tlm("CONTROLLER GAMEPAD_STATE LEFT_X")
```

- **Values**: An item gets the converted value of the target's item, or its raw value if it has states. For example, `ON` with a raw value of 1 becomes `PRESSED` with a raw value of 1.
- **Optional items**: The packet only has the items you mapped.
- **Limits**: Items show the limits state of the item they're mapped from. Set limits on the target's own item.
- **LATEST**: `LATEST` finds the target's own packets, never ontology packets.
- **Logs**: Decommutated data includes ontology packets. Raw logs only contain the packets the target sent.

### Using Several Packets

If the items are in different packets of the target, add a `MAP_TLM` for each packet:

```cosmos
IMPLEMENTS IMU 0.1
  MAP_TLM STATUS GYRO
    MAP_ITEM GYRO_X X
    MAP_ITEM GYRO_Y Y
    MAP_ITEM GYRO_Z Z
  MAP_TLM STATUS ACCEL
    MAP_ITEM ACCEL_X X
    MAP_ITEM ACCEL_Y Y
    MAP_ITEM ACCEL_Z Z
```

Together they must map everything the ontology requires. The ontology packet is updated whenever any of them arrives, with that packet's time, and the items from the others keep their last value. After COSMOS starts, an item has no value (None / nil) until its packet arrives.

If the target decommutates its packets in more than one [TARGET_MICROSERVICE](/docs/configuration/plugins#target_microservice), list the packets you combine under the same one.

If the target sends the same information in different packets, such as one for USB and one for Bluetooth, map the same items from each of them. COSMOS treats packets which map any of the same items as alternatives, because the target may only send one of them:

- Each must map every required item, except those a packet which isn't an alternative provides.
- An optional item which only the other one maps has no value, so a button can't stay pressed after the target switches packets.

### Mapping Commands

Map each command of the ontology to one of the target's own commands with `MAP_CMD`:

```cosmos
IMPLEMENTS LIGHT 1
  MAP_CMD ON SET_POWER
    SET_PARAM VALUE ON
  MAP_CMD OFF SET_POWER
    SET_PARAM VALUE OFF
  MAP_CMD SET_BRIGHTNESS SET_LEVEL
    MAP_PARAM BRIGHTNESS LEVEL
      POLY_WRITE_CONVERSION 0 2.55
  MAP_CMD SET_COLOR_TEMPERATURE SET_WHITE
    MAP_PARAM COLOR_TEMPERATURE KELVIN
```

COSMOS adds a command to the target for each one, in this case `LIGHT_ON`, `LIGHT_OFF`, `LIGHT_SET_BRIGHTNESS`, and `LIGHT_SET_COLOR_TEMPERATURE`. Send them like any other command:

```python
cmd("LAMP LIGHT_SET_BRIGHTNESS with BRIGHTNESS 40")
```

COSMOS checks the command against the ontology, and then builds and sends the target's own command, in this case `SET_LEVEL with LEVEL 102`:

- **Parameters**: Each parameter of the target's command gets the value of an ontology parameter (`MAP_PARAM`), a fixed value (`SET_PARAM`), or its default.
- **Values**: States are sent by value, so `PRESSED` with a value of 1 becomes `ON` with a value of 1. Integer parameters get the nearest whole number.
- **Conversions**: Conversions below `MAP_PARAM` apply to the ontology's value. The write conversion of the target's own parameter then applies to the result.
- **Ranges**: The target must accept every value the ontology allows. If the ontology leaves the range to the target, such as the voltage of a power supply, the parameter gets the range of the target's own parameter. Use `RANGE` to make it smaller. It's required if there is a conversion:

  ```cosmos
  MAP_CMD SET_COLOR_TEMPERATURE SET_MIRED
    MAP_PARAM COLOR_TEMPERATURE MIRED
      WRITE_CONVERSION kelvin_to_mired_conversion.py
      RANGE 2000 6500
  ```

- **Optional commands and parameters**: The target only has the commands you mapped. An optional parameter you didn't map only accepts its default.
- **Hazardous, restricted and disabled commands**: The settings of the target's own command apply, including those of its states. Hazardous command prompts and critical command approvals show the command which will be sent. A disabled command can't be sent through an ontology either.
- **Raw**: [cmd_raw](/docs/guides/scripting-api#cmd_raw) only skips the conversions of the ontology command. The target's own command always gets converted values.
- **Logs**: Decommutated data and command counts include both commands. Raw logs only contain the command which was sent to the target.

### Several Instances

A target can implement an ontology more than once, such as a power supply with several channels or a board with several switches. Name each instance with `AS`, and optionally give it a label for users:

```cosmos
IMPLEMENTS POWER_SUPPLY 1 AS CH1 "Channel 1"
  MAP_TLM STATUS MEASUREMENTS
    MAP_ITEM OUTPUT OUTPUT_1
    MAP_ITEM MEAS_VOLTAGE VOLTAGE_1
  MAP_CMD SET_VOLTAGE VOLTAGE
    MAP_PARAM VOLTAGE VOLTAGE
    SET_PARAM CHANNEL 1

IMPLEMENTS POWER_SUPPLY 1 AS CH2 "Channel 2"
  MAP_TLM STATUS MEASUREMENTS
    MAP_ITEM OUTPUT OUTPUT_2
    MAP_ITEM MEAS_VOLTAGE VOLTAGE_2
  MAP_CMD SET_VOLTAGE VOLTAGE
    MAP_PARAM VOLTAGE VOLTAGE
    SET_PARAM CHANNEL 2
```

This example leaves out the rest of what POWER_SUPPLY requires. The name of the instance goes between the names of the ontology and its command or packet:

```python
cmd("SUPPLY POWER_SUPPLY_CH2_SET_VOLTAGE with VOLTAGE 5")
wait_check("SUPPLY POWER_SUPPLY_CH2_STATUS MEAS_VOLTAGE > 4.9", 5)
```

In [Dashboards](/docs/tools/dashboards#choosing-targets), users choose `SUPPLY CH1` or `SUPPLY CH2` and see the labels.

- **Names**: An instance name must start with a letter and only contain letters, numbers, and single underscores. One instance of each ontology can be without a name.
- **Changing names**: A new instance name gives its packets new names, so their history starts over. If a similar device can have more channels, name the instance of a device with one channel too.
- **Load**: Each instance adds a packet to decommutate and store whenever the target sends the packet it's mapped from. Only map the instances you use from a packet which arrives often.

target.txt and plugin.txt are [ERB](/docs/configuration/format#erb) templates, so a loop can map every channel. This one uses a `num_channels` [variable](/docs/configuration/plugins#variable) of the plugin:

```cosmos
<% (1..num_channels.to_i).each do |channel| %>
IMPLEMENTS POWER_SUPPLY 1 AS CH<%= channel %> "Channel <%= channel %>"
  MAP_TLM STATUS MEASUREMENTS
    MAP_ITEM OUTPUT OUTPUT_<%= channel %>
    MAP_ITEM MEAS_VOLTAGE VOLTAGE_<%= channel %>
  MAP_CMD SET_VOLTAGE VOLTAGE
    MAP_PARAM VOLTAGE VOLTAGE
    SET_PARAM CHANNEL <%= channel %>
<% end %>
```

If a mapping in a loop has a problem, the error names the instance, such as `(POWER_SUPPLY CH2)`. Its line number is counted after ERB repeated the lines.

### Matching Packets and Versions

If a target's own packet or command already has the name COSMOS would give it, such as `GAMEPAD_STATE` or `POWER_SUPPLY_CH1_STATUS`, and the ontology's items or parameters, and states, it only needs the `IMPLEMENTS` line. For a command, this includes the optional parameters.

A target keeps the version of the ontology it was installed with. Install its plugin again to use a newer one.

### Using Ontologies in Scripts

Scripts can use the generated commands and packets by name, like any others. To write a script which works with every target that implements an ontology, use [ontology_role](/docs/guides/scripting-api#ontology_role):

```python
ontology_role("POWER_SUPPLY", 1, name="BUS")
cmd("$BUS SET_VOLTAGE with VOLTAGE 5")
wait_check("$BUS STATUS MEAS_VOLTAGE > 4.9", 5)
```

Use [get_ontology_instances](/docs/guides/scripting-api#get_ontology_instances) to find the targets which implement an ontology.

## Defining an Ontology

A plugin defines an ontology with the [ONTOLOGY](/docs/configuration/plugins#ontology) keyword in its plugin.txt file:

```cosmos
ONTOLOGY THERMOSTAT
```

The definition is in `ontologies/THERMOSTAT/ontology.txt`. Include the ontologies folder in the `s.files` line of the plugin's gemspec.

```cosmos
ONTOLOGY THERMOSTAT 1.0 "Thermostat"

TELEMETRY THERMOSTAT STATUS BIG_ENDIAN "Thermostat status"
  APPEND_ITEM TEMPERATURE 32 FLOAT "Measured temperature"
    UNITS Celsius C
  APPEND_ITEM DEMAND 32 FLOAT "Heating or cooling demand"
    RANGE -100.0 100.0
    UNITS Percent %
    SEMANTIC "Positive while heating"
    OPTIONAL
```

Commands are defined the same way:

```cosmos
COMMAND THERMOSTAT SET_TEMPERATURE BIG_ENDIAN "Set the temperature to hold"
  OPTIONAL
  APPEND_PARAMETER TEMPERATURE 32 FLOAT 5.0 35.0 nil "Temperature"
    UNITS Celsius C
    REQUIRED
```

Only one plugin in a scope can define an ontology with a given name. If your plugin can be installed more than once, put its ontologies in a separate plugin.

ERB is not run on ontology.txt, because an ontology must be the same on every system.

### Panels

Dashboards has a [panel](/docs/tools/dashboards#panels-for-ontologies) for every installed ontology. The standard ones have their own, and the rest get one made from the definition: a bar for each item with a range, a lamp for each item with two states where one is 0, the value for the rest, and a button for each command with inputs for its parameters. Descriptions, units, ranges and states in the ontology therefore make a better panel.

To design your own, add a [custom panel](/docs/guides/custom-panels#panels-for-an-ontology) with the ontology's name to the plugin.

### Including Dashboards

Put [dashboards](/docs/tools/dashboards) which work with every target that implements the ontology in its `dashboards` folder, such as `ontologies/THERMOSTAT/dashboards/overview.txt`. The Dashboards tool lists them under **Ontologies**.

Use a [role](/docs/tools/dashboards#roles) without a target, so that users can choose one:

```text
DASHBOARD "Thermostat"
  ROLE THERMOSTAT THERMOSTAT 1

PANEL STAT 0 0 3 4
  ITEM $THERMOSTAT STATUS TEMPERATURE
END
```

ERB is not run on these files either.

# Ontology Keywords

COSMOS_META
