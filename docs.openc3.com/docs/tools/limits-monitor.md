---
title: Limits Monitor
description: View out of limit items and log messages
sidebar_custom_props:
  myEmoji: 🚥
---

## Introduction

The Limits Monitor application provides situational awareness for all telemetry items with limits. All limits items which violate their yellow or red limits are shown and continue to be shown until explicitly dismissed. Individual items and entire packets can be manually ignored to filter out known issues. In addition, all limits events are logged in a table which can be searched.

![Limits Monitor showing temperature and status items](/img/limits_monitor/limits_monitor.png)

## Limits Monitor Menus

### File Menu Items

{/* Image sized to match up with bullets */}

<img src={require('@site/static/img/limits_monitor/file_menu.png').default}
alt="File Menu"
style={{"float": 'left', "margin-right": 50 + 'px', "height": 150 + 'px'}} />

- Show the list of ignored items
- Change the overall COSMOS limits set
- Opens a saved configuration
- Save the current configuration (ignored items)
- Reset the configuration (defaults settings)

#### Show Ignored

This dialog displays all the items which the user has manually ignored by clicking the ignore icons next to out of limits items. Note that entire Packets which have been ignored are listed as TARGET PACKET without an item (as shown by INST MECH). Ignored items are removed by clicking the Trash icon. This means that the next time this item goes out of limits it will be displayed.

![Ignored](/img/limits_monitor/ignored.png)

#### Change Limits Set

Limits sets are defined with the [LIMITS](../configuration/telemetry#limits) keyword on telemetry items. Items can define a DEFAULT limits set and other named limits sets. COSMOS only has a single limits set active at one time. An item without limits in the active set uses its DEFAULT limits, and an item without DEFAULT limits has no limits (it isn't colored) until one of its limits sets is active. This dialog allows the user to change the active limits set and apply new limit values across all of COSMOS.

![Change Limits Set](/img/limits_monitor/change_limits_set.png)

#### Open Configuration

The Open Configuration dialog displays a list of all saved configurations. You select a configuration and then click Ok to load it. You can delete existing configurations by clicking the Trash icon next to a configuration name.

#### Save Configuration

The Save Configuration dialog also displays a list of all saved configurations. You click the Configuration Name text field, enter the name of your new configuration, and click Ok to save. You can delete existing configurations by clicking the Trash icon next to a configuration name.

## Limits Items

The main interface of Limits Monitor is the top where items are displayed when they violate a yellow or red limit.

![Limits](/img/limits_monitor/limits_monitor.png)

Items with limits values are displayed using a red yellow green limits bar displaying where the current value lies within the defined limits (as shown by the various TEMP items). Items with yellow or red [states](../configuration/telemetry.md#state) are simply displayed with their state color (as shown by GROUND1STATUS). The COSMOS Demo contains both INST HEALTH_STATUS TEMP2 and INST2 HEALTH_STATUS TEMP2 which are identically named items within different target packets. Limits Monitor only displays the item name to save space, however if you mouse over the value box the full target and packet name is displayed.

Clicking the first nested 'X' icon ignores the entire packet where the item resides. Any additional items in that packet which go out of limits are also ignored by Limits Monitor. Clicking the second (middle) 'X' ignores ONLY that specific item. If any packets or items are ignored the Overall Limits State is updated to indicate "(Some items ignored)" to indicate the Limits State is potentially being affected by ignored items.

Clicking the last icon (eye with strike-through) temporarily hides the specified item. This is different from ignoring an item because if this item goes out of limits it will be again be displayed. Hiding an item is useful if the item has gone back to green and you want to continue to track it but want to clean up the current list of items. For example, we might hide the GROUND1STATUS items in the above example as they have transitioned back to green.

## Limits Log

The Log section lists all limits events. Events can be filtered by using the Search box as shown.

![Log](/img/limits_monitor/log.png)

With [`STORED_LIMITS_MODE LOG`](../configuration/target#stored-limits-mode), state changes from stored packets can appear here while the live out-of-limits list excludes them.

Enabling or disabling limits also adds an event to the log, for example `Disabling Limits Group: INST TEMPS` from [`disable_limits_group`](/docs/guides/scripting-api#disable_limits_group) or `Disabling Limits for 'INST HEALTH_STATUS TEMP1'` from [`disable_limits`](/docs/guides/scripting-api#disable_limits). Search the log for `Limits Group` to see when groups were enabled or disabled. Only the group named in the call is logged. When a group contains nested groups, the call changes them too but doesn't log separate events for them. Set cascade to false to leave nested groups unchanged. The log only holds recent events, about the last 1000, so older changes may no longer appear.

## Checking Disabled Limits

Limits Monitor only lists items which go out of limits, and items with limits disabled never do, so it doesn't show which limits are disabled. To check a [limits group](../configuration/telemetry#limits_group), look at the LIMITS_GROUP packet of the target which defines the group, for example in [Packet Viewer](packet-viewer.md). For a group named THERMAL defined by the INST target:

- `INST LIMITS_GROUP THERMAL_ENABLED` is FALSE when limits are disabled on every item in the group, TRUE when they're enabled on every item, and PARTIAL when only some are.
- `INST LIMITS_GROUP THERMAL` is DISABLED when limits are disabled on every item in the group. Otherwise it's the most severe limits state of the items with limits enabled.

There's one exception: if you disable a group with `disable_limits_group` and set cascade to false, the group reports FALSE and DISABLED, even though its nested groups still have limits enabled.

These items show the saved limits settings. The decom microservices apply the same change separately, so they can still check limits for a moment after the value changes.

Scripts can check these items with `tlm` and `wait_check` as shown in [Limits](/docs/guides/scripting-api#limits), and check a single item with [`limits_enabled`](/docs/guides/scripting-api#limits_enabled-limits_enabled).

Limits stay disabled until they're enabled again, including across COSMOS restarts. Uninstalling a target removes the saved state of that target's own items, so when the target is installed again their limits are enabled or disabled as their [LIMITS](../configuration/telemetry#limits) definitions specify. Items of other targets in its groups keep their saved state. Deleting all data with `openc3.sh cleanup` removes the saved state of every item. Disable the groups again after the target is installed.
