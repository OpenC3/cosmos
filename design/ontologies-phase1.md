# Ontologies phase 1: implementation plan

Status: draft for review. Design: [ontologies.md](ontologies.md).

## Goal

Install the DualSense plugin, open a dashboard, and see a live `GAMEPAD` panel and
a `BATTERY` panel without the plugin containing any UI. Switch the dashboard to a
DualShock 4 with the header picker.

**Not in this phase:** commands (including `RUMBLE`), `AS` instances, script roles,
screens, bindings, and generated target dashboards.

`AS` is deferred, but metadata and APIs carry an `instance` field (null for now) so
adding it later doesn't change them.

## Pull requests

| PR | Contents | Depends on |
| --- | --- | --- |
| 1 | Ontology definitions and the standard plugin | |
| 2 | Telemetry mappings | 1 |
| 3 | DualSense and DualShock 4 mappings (`openc3-cosmos-dualsense`) | 2 |
| 4 | Dashboard roles | 2 |
| 5 | Panels and the panel SDK | 4 |
| 6 | Panels for the other eight ontologies | 5 |

Draft the PR 3 mappings while building PR 2, so real devices test the syntax early.

### PR 1: definitions

- **Plugin keyword:** `ONTOLOGY <Name>` in `plugin.txt`, reading
  `ontologies/<Name>/ontology.txt` (a file per version since PR 14). Ontologies deploy before any target in the same
  plugin, whatever the line order.
- **`OntologyModel`** (Ruby), stored per scope on db_shard 0.
- **Parser:** `OntologyParser`, which reuses the packet, item and state parsers and
  adds `RANGE`, `SEMANTIC` and `OPTIONAL`. It only accepts keywords that describe
  meaning, so limits, conversions and state colors are errors. ERB isn't run.
  It also parses `COMMAND`, so command ontologies can be reviewed early. Targets
  can't map commands until phase 2.
- **Standard plugin:** new package `openc3-cosmos-ontologies` with `GAMEPAD` and
  `BATTERY` at 1.0 and eight drafts at 0.1, loaded by `init.sh` before local mode plugins and the demo. It has no
  `OPENC3_NO_*` flag, because device plugins need to rely on it.
- **API:** `get_ontologies`, `get_ontology`.
- **Names:** one plugin per scope can define a given ontology. A second one fails to
  install with an error naming the first.
- **Uninstall:** removes the definition. Targets keep their own copy.

Tests: valid and invalid definitions, the standard ontologies, deploy order, dry
run, name clash, uninstall.

### PR 2: telemetry mappings

- **Install (Ruby):** `TargetModel#deploy` reads `IMPLEMENTS`, `MAP_TLM` and
  `MAP_ITEM`, validates them, and writes a generated file into the target's
  `cmd_tlm` folder. This happens right after `System.new`, because the checks need
  the parsed native packets, and before the archive is built, so the packets land in
  the archive, Redis and topic lists the normal way. The file must also load when
  `target.txt` lists its `TELEMETRY` files explicitly.
- **Several source packets.** Packets which map none of the same items are combined:
  together they must map every required item, and each item keeps its last value until
  its own packet arrives again. Packets which map some of the same items are
  alternatives, because the device may only send one of them. Each needs every
  required item its non-alternatives don't provide, and an optional item only the
  other one has is null, so a button can't stay pressed.
  - The generator works this out and writes `MAP_ITEM <Item>` without a source for
    an item which becomes null.
  - Last values are in memory, so combined packets must be in the same
    `TARGET_MICROSERVICE DECOM`. Stored packets have their own last values.
- **Parsing (both languages):** `Target` must accept the new `target.txt` keywords,
  since it raises on unknown ones. `PacketConfig` needs the keywords that link a
  generated packet and item to their source. Generated packets are virtual, so they
  are never used to identify data, but stay visible like `LIMITS_GROUP`.
- **Runtime (both languages):** after publishing a source packet, build and publish
  its ontology packets. Copy times, `stored` and `extra` from the source, and count
  them as subpackets are counted.
  - Ruby: `DecomCommon.decom_and_publish`, shared with reingest.
  - Python: `decom_microservice.py` has its own copy of that logic, so the new code
    is in `decom_common.py`.
  - Reingest must also enable deduplication on the ontology packets' tables, which
    aren't in the raw logs it reads.
- **Limits:** don't call `check_limits` on ontology packets. Copy each source item's
  limits state, which `Packet#decom` already writes out.
- **`LATEST`:** skip ontology packets everywhere `LIMITS_GROUP` is skipped, in both
  languages.
- **API:** `get_ontology_instances` and `target_implements`, including which
  optional parts exist and each item's native source.

Tests, in both languages where the code exists in both: which source value is read,
conversions, two source
packets for one ontology packet, limits state without a second event, stored
packets, `LATEST`, and every validation error. Writes for a target on a non-zero
`db_shard` must assert the shard used.

### PR 3: DualSense and DualShock 4

- `GAMEPAD` from `STATE` and `BTSTATE`; `BATTERY` from `STATE` only.
- `BATTERY LEVEL`: the DualSense item already converts to percent, so it maps
  directly. The DualShock 4 reports 0-10, or up to 11 when plugged in, so it needs
  scaling and clamping to 100.
- `BATTERY CHARGING` from the DualSense's six `POWER_STATE` values, which needs a
  small conversion.
- Set the plugin's minimum COSMOS version. Older versions reject `IMPLEMENTS` as an
  unknown keyword.

### PR 4: dashboard roles

- `ROLE` lines in `dashboardParser.js`, kept on save.
- The `$ROLE` resolver in `@openc3/js-common`, so screens can use it later.
- `DashboardGrid` resolves copies for panel components and for polling panels that
  are scrolled off screen. Edit events keep passing the original panel.
- Header picker, `?PAD=` in the URL, saved target, and the missing-target prompt.
- LIMITS panels with a role list only native items mapped into it.
- Ontology dashboards listed under their ontology.

Tests: roles survive load and save, Duplicate and Configure keep `$PAD`, target
selection order, and dashboards without roles are unchanged.

Decided while building it:

- An ontology's dashboards are stored in `targets/ONTOLOGY__<NAME>/dashboards`.
  Target names can't contain `__`, so they never mix with a target's.
- `$` target names are rejected at install.
- `COMMAND $BASE STOP` is accepted, but shows that the command isn't there until
  `get_ontology_instances` returns command mappings (design phase 2).

### PR 5: panels

- **SDK:** access by ontology name, `has()` for optional parts, and live values
  faster than the one second poll.
- **Panel dialog:** a Target dropdown with conforming targets, existing roles and
  "Choose when viewing".
- **Fallback panel** first, since it exercises the SDK on every ontology.
- **`GAMEPAD` and `BATTERY` panels**, shipped in `openc3-cosmos-ontologies`.
- Add `BATTERY` and `GAMEPAD` to a simulated demo target so Playwright and users
  without a controller can try them.
- Change the `BATTERY` example in the custom panel guide, which would now clash.

Decided while building it:

- A panel definition has `ontology: 'GAMEPAD 1'`. The resolver gives the shown copy
  the target's ontology items as its `items`, so polling, limits and off-screen status
  work as they do for other panels.
- A panel type can declare a `POLLING_PERIOD` option. Its panels are then updated apart
  from the dashboard, every 0.1 s unless changed. `GAMEPAD` and `IMU` use it. Their
  values come over a web socket (`TlmValuesChannel`): the server checks the current
  values that often and sends the ones that changed. `StreamingChannel` would send
  every packet, without limits states, staleness or overrides.
- Every installed ontology without a panel by its name gets a generated one, with the
  same type name. It also stands in for a panel which fails to load.
  Ontologies with required commands are left out of the type picker until design phase
  2.
- `BATTERY` takes its colors from the target's own limits only. It has no thresholds
  of its own.
- A user's panel wins over a standard one with the same name. Otherwise a plugin with
  a `BATTERY` panel, the example in the 7.x guide, would stop COSMOS from starting.
- INST and INST2 both implement `BATTERY` and `GAMEPAD`, in Ruby and Python, so one
  dashboard can switch between them.

### PR 6: panels for the other ontologies

- `EARTH_POSITION`, `HUMIDITY_SENSOR`, `IMU` and `TEMPERATURE_SENSOR` need only
  telemetry. INST and INST2 implement them.
- `LIGHT`, `MOBILE_BASE`, `POWER_SUPPLY` and `SWITCH` have their controls, tested
  against a stand-in backend. They stay out of the type picker until design phase 2.

Decided while building it:

- An ontology command is sent as `<target> <ONTOLOGY>_<COMMAND>` with the ontology's
  parameters, so phase 2 has to accept that.
- Ontology panels share `CommandPanel`'s sending code. `CONFIRM` is `HOLD` by default,
  except for `LIGHT`, which sends right away. `STOP` never waits for anything.
- `MOBILE_BASE` has no controls for `VELOCITY`. Driving from a browser needs the
  safety rules of design phase 3.
- A setting that was typed but not sent is dropped when another target is chosen.
- The map has only coastlines and makes no requests, so it works offline.

## Checks for every PR

- YAML in `openc3/data/config` for new keywords, and `scripting-api.md` for new API
  methods.
- Release notes. Reserved names (`$` targets, the `BATTERY` and `GAMEPAD` panel
  types) can affect existing plugins.
- **Enterprise:** its `init.sh` has its own list of plugins to load, so it needs
  `openc3-cosmos-ontologies` too, before the demo plugin, which implements two of them. Its MCP server lists the API methods it exposes, so
  each new method has to be added there.

## Risks

| Risk | Plan |
| --- | --- |
| Each mapped packet adds decom, CVT and TSDB work, and controllers report quickly | Measure with a real DualSense in PR 2 before merging |
| Stick movement looks laggy, since interface and decom writes batch every 100 ms by default | Measured in PR 5: 156 ms (median) and 261 ms (95%) until a poll has the movement, without the API request and drawing. 92 ms and 144 ms with 20 ms batches, which can be set per target |
| A generated name matches a native packet | Rejected at install |
| `cli validate` can't look up an ontology | Report it as a warning, not a failure |

## Done when

1. Both controllers drive the same `GAMEPAD` and `BATTERY` panels.
2. One dashboard switches between them without being edited.
3. A plugin with a new ontology and no panel gets a usable fallback panel.
4. The DualSense's native packets, limits and `LATEST` results are unchanged.
