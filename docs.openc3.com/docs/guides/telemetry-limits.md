---
title: Telemetry Limits
description: Configure thresholds, switch limits sets, and monitor alarms
sidebar_custom_props:
  myEmoji: 🚦
---

COSMOS checks telemetry limits as packets arrive. Use limits to flag a temperature outside its expected range, switch thresholds during a test, or monitor a subsystem through a combined limits state.

Follow along with the COSMOS Demo plugin from the [Installation Guide](../getting-started/installation.md). The examples use the default `INST` and `INST2` targets and the built-in simulators.

| What you want to do | What to use |
| --- | --- |
| Flag a measurement outside an expected range | Add [`LIMITS`](../configuration/telemetry#limits) to the item. |
| Detect a skipped counter value, a stalled timestamp, or an unexpected change | Use [change limits](#check-how-a-value-changes-between-packets). |
| Wait for more samples before reporting a state change | Increase [persistence](#filter-brief-excursions-with-persistence). |
| Use different thresholds during a thermal vacuum test | Define a named [limits set](#switch-thresholds-with-a-limits-set) and activate it for the scope. |
| Color a state value such as `UNAVAILABLE` differently during a test | Add [`LIMITS_STATE`](#change-state-colors-with-a-limits-set) colors to a named limits set. |
| Flag a condition that thresholds can't express, such as a fast temperature rise | Write [custom limits](#decide-the-state-with-custom-code) in Ruby or Python. |
| Monitor the combined limits state of a subsystem | Define a [limits group](#monitor-a-subsystem-with-a-limits-group). |
| Enable or disable limits checks for a subsystem | Define a [limits group](#pause-checks-with-a-limits-group) and enable or disable it from a script. |
| See which items went yellow or red and when | Open the [Limits Monitor](../tools/limits-monitor.md). |
| Run code when an item changes limits state | Attach a [limits response](../configuration/limits-response.md#apply-conversion) to the item. |

## Define limits on an item

`INST HEALTH_STATUS TEMP1` has two numeric limits definitions in the Demo's [`targets/INST/cmd_tlm/inst_tlm.txt`](https://github.com/OpenC3/cosmos/blob/main/openc3-cosmos-init/plugins/packages/openc3-cosmos-demo/targets/INST/cmd_tlm/inst_tlm.txt). The [`LIMITS` keyword reference](../configuration/telemetry#limits) lists the parameters and supported threshold combinations.

```cosmos
APPEND_ITEM TEMP1 16 UINT "Temperature #1"
  POLY_READ_CONVERSION -100.0 0.00305
  POLY_WRITE_CONVERSION 32768.885246 327.86885
  UNITS CELSIUS C
  FORMAT_STRING "%0.3f"
  LIMITS DEFAULT 1 ENABLED -80.0 -70.0 60.0 80.0 -20.0 20.0
  LIMITS TVAC 1 ENABLED -80.0 -30.0 30.0 80.0
  LIMITS_RESPONSE example_limits_response.rb
```

Each line names the set, gives the persistence in samples, and sets whether checks start enabled. Then it lists **red low, yellow low, yellow high, red high**, followed by the optional **green low and green high** pair.

<div style={{ textAlign: "center" }}>

![TEMP1 in DEFAULT, from cold to hot. Boundaries at −80, −70, −20, 20, 60, and 80 °C divide red low, yellow low, green low, blue, green high, yellow high, and red high. Each boundary belongs to the range farther from the blue band.](/img/telemetry-limits/temperature-bands.svg)

</div>

With `DEFAULT` active, `TEMP1` is blue strictly between −20 and 20 °C, `GREEN_HIGH` at 20 °C, `YELLOW_HIGH` at 60 °C, and `RED_HIGH` at 80 °C. **Persistence** controls how many consecutive samples must differ from the reported state before it changes. The Demo uses `1`, so a single sample can change the state. Persistence and the initial enabled setting are shared across an item's sets.

The same packet includes `HIGH_ONLY`, which reads `TEMP3` and uses `NONE` for both low thresholds. Its first alarm is yellow at 50 °C on the high side.

```cosmos
LIMITS DEFAULT 1 ENABLED NONE NONE 50.0 70.0
```

`GROUND1STATUS` uses [`STATE`](../configuration/telemetry#state) colors to show `CONNECTED` as green and `UNAVAILABLE` as yellow. See [Change state colors with a limits set](#change-state-colors-with-a-limits-set) for how state colors work with limits sets.

## Filter brief excursions with persistence

The Demo's `INST HEALTH_STATUS TEMP4` uses persistence `1`, so the first sample at 65 °C changes its state from `GREEN` to `YELLOW_HIGH`. To try persistence `3`, change both `LIMITS` lines under `TEMP4` in a local copy of the Demo's `targets/INST/cmd_tlm/inst_tlm.txt` and install the updated plugin. All of an item's sets share one persistence. If the lines disagree, COSMOS logs a warning and uses the last line's value. The threshold values stay the same. The `TVAC` line uses [custom limits](#decide-the-state-with-custom-code). To change persistence from a script, see [`set_limits`](scripting-api.md#set_limits).

```cosmos
LIMITS DEFAULT 3 ENABLED -80.0 -70.0 60.0 80.0
LIMITS TVAC 3 ENABLED CUSTOM temp_rise_limits.rb 1.5 2.0 60
```

Start with `TEMP4` reporting `GREEN`. This sequence shows how persistence affects a brief excursion, a sustained excursion, and recovery.

| Injected reading | Reported with persistence `1` | Reported with persistence `3` |
| --- | --- | --- |
| 65 °C | `YELLOW_HIGH` | `GREEN` |
| 66 °C | `YELLOW_HIGH` | `GREEN` |
| 25 °C | `GREEN` | `GREEN`. The count resets. |
| 65 °C | `YELLOW_HIGH` | `GREEN` |
| 66 °C | `YELLOW_HIGH` | `GREEN` |
| 67 °C | `YELLOW_HIGH` | `YELLOW_HIGH` on the third high sample. |
| 28 °C | `GREEN` | `YELLOW_HIGH` |
| 29 °C | `GREEN` | `YELLOW_HIGH` |
| 30 °C | `GREEN` | `GREEN` on the third recovery sample. |

Persistence counts consecutive samples that differ from the **reported** state. For example, while `TEMP4` reports `GREEN`, readings of 65, 81, and 67 °C all count toward a persistence of `3`. The third sample reports `YELLOW_HIGH` because 67 °C is in the yellow range.

Persistence works the same way for [state colors](#change-state-colors-with-a-limits-set) and [custom limits](#decide-the-state-with-custom-code).

## Check how a value changes between packets
<span class="badge badge--secondary since-heading">Since 7.6.0</span>

Change limits compare a sample with the immediately preceding sample of the same item. The Demo's `INST HEALTH_STATUS` packet defines all three checks. The [`LIMITS` reference](../configuration/telemetry#limits) covers the syntax, custom sequence steps, and rollover rules.

```cosmos
SELECT_ITEM CCSDSSEQCNT
  LIMITS DEFAULT 1 ENABLED SEQUENCE RED
SELECT_ITEM TIMESEC
  LIMITS DEFAULT 1 ENABLED CHANGE YELLOW
SELECT_ITEM CCSDSVER
  LIMITS DEFAULT 1 ENABLED STATIC RED
```

| Check and Demo item | Example readings | Reported states |
| --- | --- | --- |
| `SEQUENCE` on `CCSDSSEQCNT` expects the counter to advance by one. | `16383 → 0 → 2 → 3` | Green → Green → Red → Green |
| `CHANGE` on `TIMESEC` expects the timestamp in seconds to change. | `100 → 101 → 101 → 102` | Green → Green → Yellow → Green |
| `STATIC` on `CCSDSVER` expects the version to stay the same. | `0 → 0 → 1 → 1` | Green → Green → Red → Green |

`CCSDSSEQCNT` is a raw 14-bit unsigned counter, so the step from 16383 to 0 passes. The step from 0 to 2 fails, and the next comparison uses 2 as the previous value. `STATIC` also compares adjacent samples, so the second `1` passes even though the version started at `0`.

Persistence applies to these checks too. To try it with the Demo counter, use this `LIMITS` line under `CCSDSSEQCNT` in a local copy of the plugin.

```cosmos
LIMITS DEFAULT 2 ENABLED SEQUENCE RED
```

Starting green, `100 → 102 → 103` stays green because the correct step from 102 to 103 resets the count. With `100 → 102 → 104`, the second skipped count reports red at 104.

Declare change limits under `DEFAULT`. COSMOS applies them even when another limits set is active. An item with a change check can't also have numeric thresholds, custom limits, or [`STATE`](../configuration/telemetry#state) colors.

## Switch thresholds with a limits set

One set is active per scope. To switch between `DEFAULT` and `TVAC`, use [File → Change Limits Set](../tools/limits-monitor.md#change-limits-set) in Limits Monitor or [`set_limits_set("TVAC")`](scripting-api.md#set_limits_set) in Script Runner. Each item uses its thresholds or [custom limits](#decide-the-state-with-custom-code) from the active set when available and falls back to its own `DEFAULT` definition. Items with `STATE` fall back [one state at a time](#change-state-colors-with-a-limits-set).

| Demo item and reading | `DEFAULT` active | `TVAC` active |
| --- | --- | --- |
| `TEMP1` at 45 °C | Green high | Yellow high |
| `HIGH_ONLY` at 55 °C | Yellow high | Yellow high (uses `DEFAULT`) |
| `TVAC_HIGH_ONLY` at 35 °C | No limits state | Yellow high |
| `TEMP4` at 15 °C, 2 °C above its lowest reading in the last 60 seconds | Green | Red (custom limits) |
| `GROUND1STATUS` reads `CONNECTED` | Green | Blue (`LIMITS_STATE`) |

The Demo's `TVAC_HIGH_ONLY` reads `TEMP3` and defines just one set, with a yellow high threshold of 30 °C and a red high threshold of 40 °C. In COSMOS 7.6.0 and earlier, put `DEFAULT` first and supply numeric values in all four red and yellow positions.

## Change state colors with a limits set
<span class="badge badge--secondary since-heading">Since _Coming Soon_</span>

An item with [`STATE`](../configuration/telemetry#state) values has no thresholds. Each state's color is the limits state COSMOS reports while the item reads that state: `GREEN`, `YELLOW`, `RED`, or `BLUE`. A state without a color has no limits state. The colors on the `STATE` lines are the item's `DEFAULT` colors.

To use other colors in a named set, add a `LIMITS` line with only the set, persistence, and initial enabled setting after the `STATE` lines. Follow it with a [`LIMITS_STATE`](../configuration/telemetry#limits_state) line for each state whose color changes. During `TVAC`, the Demo shows a connected ground station as blue and an unavailable one as red.

```cosmos
APPEND_ITEM GROUND1STATUS 8 UINT "Ground station #1 status"
  STATE CONNECTED 1 GREEN
  STATE UNAVAILABLE 0 YELLOW
  LIMITS TVAC 1 ENABLED
    LIMITS_STATE CONNECTED BLUE
    LIMITS_STATE UNAVAILABLE RED
```

| `GROUND1STATUS` reads | `DEFAULT` active | `TVAC` active |
| --- | --- | --- |
| `CONNECTED` | Green | Blue |
| `UNAVAILABLE` | Yellow | Red |

A set lists only the states whose color differs from `DEFAULT`. Any state the set leaves out keeps its `DEFAULT` color. `GROUND2STATUS` defines the same colors with an explicit `LIMITS DEFAULT` line. Its `LIMITS_STATE` lines replace any colors on the `STATE` lines.

```cosmos
APPEND_ITEM GROUND2STATUS 8 UINT "Ground station #2 status"
  STATE CONNECTED 1
  STATE UNAVAILABLE 0
  LIMITS DEFAULT 1 ENABLED
    LIMITS_STATE CONNECTED GREEN
    LIMITS_STATE UNAVAILABLE YELLOW
  LIMITS TVAC 1 ENABLED
    LIMITS_STATE CONNECTED BLUE
    LIMITS_STATE UNAVAILABLE RED
```

## Decide the state with custom code
<span class="badge badge--secondary since-heading">Since _Coming Soon_</span>

When thresholds can't express the rule, such as how fast a temperature rises, decide the limits state with a Ruby or Python class. In place of the threshold values, give `LIMITS` the keyword `CUSTOM`, the class's filename, and its parameters. The Demo's `TEMP4` keeps numeric `DEFAULT` limits and uses `TempRiseLimits` in `TVAC`. It goes yellow after a 1.5 °C rise and red after a 2.0 °C rise within 60 seconds.

```cosmos
APPEND_ITEM TEMP4 16 UINT "Temperature #4"
  POLY_READ_CONVERSION -100.0 0.00305
  POLY_WRITE_CONVERSION 32768.885246 327.86885
  UNITS CELSIUS C
  FORMAT_STRING "%0.3f"
  LIMITS DEFAULT 1 ENABLED -80.0 -70.0 60.0 80.0
  LIMITS TVAC 1 ENABLED CUSTOM temp_rise_limits.rb 1.5 2.0 60
```

The class subclasses `CustomLimits` and lives in the target's `lib` folder. COSMOS passes the parameters after the filename to its constructor as strings. Each time the packet arrives with limits enabled, COSMOS calls `call(value, packet, item, limits_set)` with the item's converted value. It returns `RED`, `RED_LOW`, `RED_HIGH`, `YELLOW`, `YELLOW_LOW`, `YELLOW_HIGH`, `GREEN`, `GREEN_LOW`, `GREEN_HIGH`, `BLUE`, or `nil` / `None` for no limits state. `TempRiseLimits` keeps the last 60 seconds of samples and compares each value to the lowest one.

<Tabs groupId="script-language">
<TabItem value="ruby" label="Ruby (INST)">

```ruby
require 'openc3/packets/custom_limits'

class TempRiseLimits < OpenC3::CustomLimits
  def initialize(yellow_rise, red_rise, window_sec)
    super()
    @yellow_rise = Float(yellow_rise)
    @red_rise = Float(red_rise)
    @window_sec = Float(window_sec)
    reset()
  end

  def call(value, packet, _item, _limits_set)
    # Keep stored (historical) packets separate from realtime packets
    history = packet.stored ? @stored_history : @history
    time = (packet.packet_time || Time.now).to_f
    # Start over if time went backwards (e.g. the target's clock was reset)
    history.clear if !history.empty? && time < history[-1][0]
    history << [time, value]
    history.shift while history[0][0] < time - @window_sec
    rise = value - history.map { |_time, sample| sample }.min
    return :RED if rise >= @red_rise
    return :YELLOW if rise >= @yellow_rise

    :GREEN
  end

  def reset
    @history = []
    @stored_history = []
  end
end
```

</TabItem>
<TabItem value="python" label="Python (INST2)">

```python
from datetime import datetime, timezone

from openc3.packets.custom_limits import CustomLimits


class TempRiseLimits(CustomLimits):
    def __init__(self, yellow_rise, red_rise, window_sec):
        super().__init__()
        self.yellow_rise = float(yellow_rise)
        self.red_rise = float(red_rise)
        self.window_sec = float(window_sec)
        self.reset()

    def call(self, value, packet, item, limits_set):
        # Keep stored (historical) packets separate from realtime packets
        history = self.stored_history if packet.stored else self.history
        time = (packet.packet_time or datetime.now(timezone.utc)).timestamp()
        # Start over if time went backwards (e.g. the target's clock was reset)
        if history and time < history[-1][0]:
            history.clear()
        history.append((time, value))
        while history[0][0] < time - self.window_sec:
            history.pop(0)
        rise = value - min(sample for _, sample in history)
        if rise >= self.red_rise:
            return "RED"
        if rise >= self.yellow_rise:
            return "YELLOW"
        return "GREEN"

    def reset(self):
        self.history = []
        self.stored_history = []
```

</TabItem>
</Tabs>

To see it work, activate `TVAC` and watch `TEMP4` in [Packet Viewer](../tools/packet-viewer.md). The simulator raises `TEMP4` about 0.043 °C per second, so it goes yellow about 35 seconds into each rise and red about 46 seconds in.

- **Custom limits belong to one set.** An item can use numeric limits in one set and custom limits in another. Custom limits can't be combined with change limits.
- **Persistence and the initial enabled setting** work as they do for numeric limits.
- **`reset()`** runs when limits are disabled for the item and when the active set changes to one the class isn't used for. Clear any history there so the class starts fresh when its set is active again. History is also lost when the decom microservice restarts.
- **Scripts and screens see no values.** [`get_limits`](scripting-api.md#get_limits) leaves custom sets out, and [`set_limits`](scripting-api.md#set_limits) can't change them. `LIMITSBAR` and `LIMITSCOLUMN` widgets draw an empty bar while a custom set is active.

To start a new class, run `openc3.sh cli generate custom_limits <TARGET> <NAME>` inside your plugin. The class uses the target's language. See the [Custom Limits Generator](../getting-started/generators.md#custom-limits-generator).

## Monitor a subsystem with a limits group

<span class="badge badge--secondary since-heading">Since 7.6.0</span>

COSMOS publishes each [limits group's combined state](../configuration/telemetry#limits_group) as telemetry in the defining target's `LIMITS_GROUP` packet. Use this rollup to see a subsystem's most severe reported limits state at a glance and then inspect individual readings when it goes yellow or red.

In the Demo, `INST` combines the temperature sensors in `TEMPS` and the ground station status items in `GROUND` into the `PAYLOAD` group.

```cosmos
LIMITS_GROUP PAYLOAD
  NESTED_LIMITS_GROUP TEMPS
  NESTED_LIMITS_GROUP GROUND
```

In [Telemetry Viewer](../tools/tlm-viewer.md), open the Demo's `INST LIMITS` screen and find the **Limits Groups** panel. You can also open `INST LIMITS_GROUP` in [Packet Viewer](../tools/packet-viewer.md) or read the same telemetry in Script Runner.

```python
print(tlm("INST LIMITS_GROUP PAYLOAD"))
print(tlm("INST LIMITS_GROUP PAYLOAD_ENABLED"))
```

| Item | What it tells you |
| --- | --- |
| `PAYLOAD` | The most severe reported state among members with limits enabled. If `TEMPS` is `RED` and `GROUND` is `YELLOW`, the payload reports `RED`. When all checks are disabled, it reports `DISABLED`. |
| `PAYLOAD_ENABLED` | Whether all (`TRUE`), some (`PARTIAL`), or none (`FALSE`) of the checks are enabled. If you pause `TEMPS` while `GROUND` remains enabled, this item reports `PARTIAL` and `PAYLOAD` reflects the ground checks. |

## Pause checks with a limits group
<span class="badge badge--secondary since-heading">Since 7.6.0</span>

The Demo groups all four `INST` temperature sensors so you can pause their checks with one call. The [`limits_groups.txt`](https://github.com/OpenC3/cosmos/blob/main/openc3-cosmos-init/plugins/packages/openc3-cosmos-demo/targets/INST/cmd_tlm/limits_groups.txt) file defines the [`TEMPS` group](../configuration/telemetry#limits_group).

```cosmos
LIMITS_GROUP TEMPS
  LIMITS_GROUP_ITEM <%= target_name %> HEALTH_STATUS TEMP1
  LIMITS_GROUP_ITEM <%= target_name %> HEALTH_STATUS TEMP2
  LIMITS_GROUP_ITEM <%= target_name %> HEALTH_STATUS TEMP3
  LIMITS_GROUP_ITEM <%= target_name %> HEALTH_STATUS TEMP4
```

In [Packet Viewer](../tools/packet-viewer.md), select `INST LIMITS_GROUP` to see the group's enabled setting and combined limits state. Run this example in Script Runner to pause the group and re-enable it after COSMOS reports `DISABLED`.

```ruby
begin
  disable_limits_group('INST', 'TEMPS')
  wait_check("INST LIMITS_GROUP TEMPS_ENABLED == 'FALSE'", 10)
  wait_check("INST LIMITS_GROUP TEMPS == 'DISABLED'", 10)
ensure
  enable_limits_group('INST', 'TEMPS')
end
wait_check("INST LIMITS_GROUP TEMPS_ENABLED == 'TRUE'", 10)
```

The full Demo procedures also exercise nested groups. [Ruby for `INST`](https://github.com/OpenC3/cosmos/blob/main/openc3-cosmos-init/plugins/packages/openc3-cosmos-demo/targets/INST/procedures/limits_groups.rb), [Python for `INST2`](https://github.com/OpenC3/cosmos/blob/main/openc3-cosmos-init/plugins/packages/openc3-cosmos-demo/targets/INST2/procedures/limits_groups.py)

## Respond to a limits change

The diagram follows a numeric item in a live packet. An enabled item uses the active set or its `DEFAULT` thresholds. Once COSMOS reports a state change, it publishes a limits event and runs any configured response. See [Limits Response](../configuration/limits-response.md) for how to create a handler and attach it to a telemetry item.

<div style={{ textAlign: "center" }}>

![Live numeric limits flow. Check whether the item is enabled, look for thresholds in the active set and then DEFAULT, compare the converted sample, and apply persistence. When the reported state changes, publish an event and run the configured response.](/img/telemetry-limits/numeric-limits-flow.svg)

</div>

The Demo's response on `INST HEALTH_STATUS TEMP1` sends `COLLECT` to the simulator when the item enters `RED_HIGH` and `ABORT` when it enters `RED_LOW`. A sustained red state does not run the response again for every red sample.

## Choose how to handle stored packets

When you ingest recorded telemetry with the **stored** flag, its limits can be evaluated against the set active **at ingest time**. A temperature that was expected during the original test may go yellow or red under today's thresholds. See [Stored Limits Mode](../configuration/target#stored-limits-mode) for how to configure this behavior per target.

When change limits run, live packets are compared to the previous live sample and stored packets are compared to the previous stored sample. Custom limits classes receive the packet, so they can check `packet.stored` to keep a separate history for stored packets, as `TempRiseLimits` does.

Set `STORED_LIMITS_MODE` under the target's entry in `plugin.txt` to choose how COSMOS handles its stored packets.

| Mode | What happens when stored packets arrive |
| --- | --- |
| `PROCESS` (default) | COSMOS evaluates limits, logs changes, updates the current limits state, and runs configured responses. |
| `LOG` | COSMOS evaluates limits and logs changes. Stored events are visible in the Limits Log and are excluded from the live out-of-limits list and current limits state. Responses are suppressed. |
| `DISABLE` | COSMOS skips limits checks for stored packets. Use this for a backfill that should produce no limits events. |

The Demo's [`plugin.txt`](https://github.com/OpenC3/cosmos/blob/main/openc3-cosmos-init/plugins/packages/openc3-cosmos-demo/plugin.txt) already sets `STORED_LIMITS_MODE DISABLE` for `INST2`. This excerpt uses the default target name.

```cosmos
TARGET INST2 INST2
  STORED_LIMITS_MODE DISABLE
```

To see the effect when installing the Demo, set **Mark INST2 telemetry as stored** to **Yes**. The simulator's `INST2` packets go into history without generating limits events. With the default **No** setting, `INST2` packets are live and go through normal limits processing.

See [Historical Data Ingest](historical-data.md) for how to mark packets from a recorded file as stored.
