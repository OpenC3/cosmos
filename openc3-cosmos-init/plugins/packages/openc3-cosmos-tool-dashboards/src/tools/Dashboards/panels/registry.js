/*
# Copyright 2026 OpenC3, Inc.
# All Rights Reserved.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
# See LICENSE.md for more details.
#
# This file may also be used under the terms of a commercial license
# if purchased from OpenC3, Inc.
*/

// Every panel type is one entry here. The parser, serializer and panel dialog
// all read from this table.
//
//   category                    groups types in the panel type picker
//   label / description / icon  shown in the panel type picker
//   component                   renders the panel body inside PanelFrame,
//                               receives the `panel` prop
//   content                     panel dialog editor for what the panel shows
//                               (items, targets, a command, a screen);
//                               emits `update`
//   defaults                    width and height for a new panel
//   virtual                     true to stop rendering the panel while it's
//                               far off screen (big dashboards). Only for
//                               types that keep no state of their own; the
//                               grid polls their ITEMs for status meanwhile.
//   minSize                     optional { w, h } smallest size, when the
//                               type needs other than the usual 2 x 2
//   keywords                    keywords allowed inside PANEL ... END
//   maxItems                    limit on ITEM lines (null = unlimited)
//   maxTargets                  limit on TARGET lines (default: unlimited)
//   ontology                    { ontology, version } for a panel which shows
//                               any target implementing it. The panel has a
//                               TARGET, and gets that target's ontology items
//                               as its items (panelRoles.js). Plugins write
//                               'GAMEPAD 1'. The version is null for the ones
//                               made from a definition, which show every version.
//   itemOptions                 ITEM_SETTINGs each item understands, same
//                               format as options (e.g. a graph line COLOR)
//   options                     SETTINGs the panel understands, see options.js.
//                               Declaring one here is enough for it to parse,
//                               validate, save and show in the panel dialog;
//                               the panel reads it with option(panel, NAME).
//   title / subtitle            optional (panel) => string for the panel
//                               header; defaults describe the panel's items
//   subtitleLink                optional (panel) => URL the subtitle links
//                               to (opens in a new tab), or null
//   validate                    optional (panel) => message when the panel is
//                               incomplete; panels with ITEM need one item
//   hidden                      left out of the panel type picker
//   titleOnlyWhenNarrow         the header leaves out the target / packet
//                               line when the panel is 2 columns wide or
//                               less (of 12), so the title gets the room
//   fillDialog                  the panel dialog takes most of the window and
//                               its content editor fills the space left
//                               (e.g. the screen editor)
//   beforeSave                  optional async (panel) => void, run when the
//                               panel dialog saves; throw to keep it open
//                               with the error shown
//
// To add a panel type: write the panel component, reuse or write a content
// editor, and add an entry below. Plugins add types the same way through
// registerPanelType (see panelPlugins.js).

import GraphPanel from './GraphPanel.vue'
import ValuesPanel from './ValuesPanel.vue'
import LimitsPanel from './LimitsPanel.vue'
import StatPanel from './StatPanel.vue'
import GaugePanel from './GaugePanel.vue'
import StatePanel from './StatePanel.vue'
import CommandPanel from './CommandPanel.vue'
import ScreenPanel from './ScreenPanel.vue'
import AggregatePanel from './AggregatePanel.vue'
import TextPanel from './TextPanel.vue'
import UnknownPanel from './UnknownPanel.vue'
import ItemsConfig from './config/ItemsConfig.vue'
import LimitsConfig from './config/LimitsConfig.vue'
import OntologyConfig from './config/OntologyConfig.vue'
import CommandConfig from './config/CommandConfig.vue'
import ScreenConfig from './config/ScreenConfig.vue'
import TextConfig from './config/TextConfig.vue'
import { instanceId } from '@openc3/js-common/utils'
import { MAX_PERIOD, MIN_PERIOD } from '../composables/tlmPoller'
import { option, optionProblem } from './options'
import { saveScreen } from './screens'
import { DEFAULT_STATISTICS, STATISTICS } from './aggregate'

// Shared by panel types whose items are drawn as lines
const COLOR_OPTION = {
  name: 'COLOR',
  type: 'color',
  label: 'Color',
  default: null,
}

// Shared by the single value panels (STAT, GAUGE, STATE)
const PACKET_TIME_OPTION = {
  name: 'PACKET_TIME',
  type: 'boolean',
  label: 'Show packet time',
  default: true,
}

// Shared by the types which send commands
export const CONFIRM_OPTION = {
  name: 'CONFIRM',
  type: 'select',
  label: 'Confirmation',
  default: 'HOLD',
  items: [
    { title: 'Hold to send', value: 'HOLD' },
    { title: 'Click to send', value: 'CLICK' },
  ],
  help: 'Hold takes 0.8 s, or 2 s when hazardous. Click asks for confirmation when hazardous.',
}

const PERIOD_OPTION = {
  type: 'number',
  unit: 'seconds',
  default: 0.1,
  min: MIN_PERIOD,
  max: MAX_PERIOD,
  step: 0.02,
}

// For types which show something that moves. Without it, a panel is polled with
// the rest of the dashboard.
export const POLLING_PERIOD_OPTION = {
  ...PERIOD_OPTION,
  name: 'POLLING_PERIOD',
  label: 'Update every',
  help: "Below 0.1, the target's own update intervals have to be shorter too",
}

// A gauge's own limits, used with SETTING LIMITS CUSTOM
const GAUGE_LIMITS = [
  ['RED_LOW', 'Red low'],
  ['YELLOW_LOW', 'Yellow low'],
  ['YELLOW_HIGH', 'Yellow high'],
  ['RED_HIGH', 'Red high'],
]

// Custom limits need all four, in order; MIN must be below MAX
function gaugeProblem(panel) {
  if (option(panel, 'LIMITS') === 'CUSTOM') {
    const values = GAUGE_LIMITS.map(([name]) => option(panel, name))
    if (values.includes(null)) {
      return 'Set the red and yellow limits'
    }
    if (values.some((value, index) => index && value < values[index - 1])) {
      return 'Limits must go red low ≤ yellow low ≤ yellow high ≤ red high'
    }
  }
  const min = option(panel, 'MIN')
  const max = option(panel, 'MAX')
  if (min !== null && max !== null && min >= max) {
    return 'Scale minimum must be below the maximum'
  }
  return null
}

// Stands in for a panel whose type isn't installed (its plugin is missing)
export const UNKNOWN_TYPE = '__UNKNOWN__'

export const PANEL_TYPES = {
  STAT: {
    category: 'Telemetry',
    label: 'Stat',
    description: 'One value, big, with limits and a sparkline',
    icon: 'mdi-numeric',
    titleOnlyWhenNarrow: true,
    component: StatPanel,
    content: ItemsConfig,
    virtual: true,
    defaults: { w: 3, h: 3 },
    minSize: { w: 1, h: 2 },
    keywords: ['ITEM', 'ITEM_SETTING', 'SETTING'],
    maxItems: 1,
    itemOptions: [
      {
        ...COLOR_OPTION,
        help: 'Automatic follows the theme, or pick a desired color',
        // StatPanel's lineColor
        automatic: () => 'rgb(var(--v-theme-secondary))',
      },
    ],
    options: [
      PACKET_TIME_OPTION,
      {
        name: 'GRAPH',
        type: 'boolean',
        label: 'Show graph',
        default: true,
      },
      {
        name: 'LIMITS_LINES',
        type: 'boolean',
        label: 'Show limits on the graph',
        default: true,
        when: (get) => get('GRAPH'),
      },
      {
        name: 'LIMITS_BAR',
        type: 'boolean',
        label: 'Show limits bar',
        default: true,
      },
    ],
  },
  GAUGE: {
    category: 'Telemetry',
    label: 'Gauge',
    description: 'One value on a dial with limits zones',
    icon: 'mdi-gauge',
    titleOnlyWhenNarrow: true,
    component: GaugePanel,
    content: ItemsConfig,
    validate: gaugeProblem,
    defaults: { w: 3, h: 4 },
    // One column shows a vertical meter instead of the dial
    minSize: { w: 1, h: 2 },
    keywords: ['ITEM', 'SETTING'],
    maxItems: 1,
    options: [
      PACKET_TIME_OPTION,
      {
        name: 'LIMITS',
        type: 'select',
        label: 'Limits',
        default: 'ITEM',
        items: [
          { title: 'Item limits', value: 'ITEM' },
          { title: 'Custom', value: 'CUSTOM' },
        ],
        help: "Item limits follow the current limits set; custom limits are this gauge's own",
      },
      ...GAUGE_LIMITS.map(([name, label], index) => ({
        name,
        type: 'number',
        label,
        default: null,
        span: 3,
        newRow: index === 0,
        when: (get) => get('LIMITS') === 'CUSTOM',
      })),
      {
        name: 'MIN',
        type: 'number',
        label: 'Scale minimum',
        default: null,
        newRow: true,
        help: 'Defaults to red low minus 10% of the limits range',
      },
      {
        name: 'MAX',
        type: 'number',
        label: 'Scale maximum',
        default: null,
        help: 'Defaults to red high plus 10% of the limits range',
      },
    ],
  },
  STATE: {
    category: 'Telemetry',
    label: 'State',
    description: 'Current state of an item, with its packet time',
    icon: 'mdi-toggle-switch-outline',
    titleOnlyWhenNarrow: true,
    component: StatePanel,
    content: ItemsConfig,
    virtual: true,
    defaults: { w: 3, h: 3 },
    minSize: { w: 1, h: 2 },
    keywords: ['ITEM', 'SETTING'],
    maxItems: 1,
    options: [PACKET_TIME_OPTION],
  },
  GRAPH: {
    category: 'Telemetry',
    label: 'Graph',
    description: 'Time series with limits thresholds',
    icon: 'mdi-chart-line',
    component: GraphPanel,
    content: ItemsConfig,
    virtual: true,
    defaults: { w: 8, h: 7 },
    // Smaller and the axes and legend crowd out the plot
    minSize: { w: 3, h: 3 },
    keywords: ['ITEM', 'ITEM_SETTING', 'SETTING'],
    maxItems: 6,
    itemOptions: [
      { ...COLOR_OPTION, help: 'Defaults to the next series color' },
    ],
    options: [
      {
        name: 'THRESHOLDS',
        type: 'item',
        label: 'Limits bands from',
        default: null,
        help: 'Defaults to the first item with limits',
      },
      {
        ...PERIOD_OPTION,
        name: 'REDRAW_PERIOD',
        label: 'Redraw every',
        max: 1,
      },
    ],
  },
  AGGREGATE: {
    category: 'Telemetry',
    label: 'Aggregate',
    description:
      'Min, max, average and other statistics over the time range picked in the header',
    icon: 'mdi-sigma',
    component: AggregatePanel,
    content: ItemsConfig,
    virtual: true,
    defaults: { w: 4, h: 4 },
    // A row of statistics and the range under the header
    minSize: { w: 2, h: 3 },
    keywords: ['ITEM', 'SETTING'],
    maxItems: 8,
    options: [
      {
        name: 'STATS',
        type: 'list',
        label: 'Statistics',
        default: DEFAULT_STATISTICS,
        items: STATISTICS.map(({ value, title }) => ({ title, value })),
        span: 12,
      },
      {
        name: 'LIMITS_BAR',
        type: 'boolean',
        label: 'Show limits bar',
        default: true,
        help: 'With one item that has limits: the current value, and the min to max bracket when shown',
      },
      {
        name: 'PERCENTILE',
        type: 'number',
        label: 'Percentile',
        default: 95,
        min: 0,
        max: 100,
        when: (get) => get('STATS').includes('PERCENTILE'),
      },
    ],
  },
  VALUES: {
    category: 'Telemetry',
    label: 'Values',
    description: 'Table of items with status, limits bar and units',
    icon: 'mdi-table',
    component: ValuesPanel,
    content: ItemsConfig,
    virtual: true,
    defaults: { w: 4, h: 7 },
    keywords: ['ITEM', 'SETTING'],
    maxItems: null,
    options: [
      {
        name: 'LIMITS_BARS',
        type: 'boolean',
        label: 'Show limits bars',
        default: true,
      },
    ],
  },
  LIMITS: {
    category: 'Limits',
    label: 'Limits',
    description: 'Items currently out of limits, by target',
    icon: 'mdi-alert-outline',
    component: LimitsPanel,
    content: LimitsConfig,
    subtitle: (panel) =>
      panel.targets
        .map((target) =>
          // Only the items of these ontologies (panelRoles.js)
          [target, panel.roleTargets?.[target]?.parts.join(' + ')]
            .filter(Boolean)
            .join(' '),
        )
        .join(', ') || 'All targets',
    defaults: { w: 4, h: 6 },
    keywords: ['TARGET', 'SETTING'],
    maxItems: 0,
    options: [],
  },
  COMMAND: {
    category: 'Commanding',
    label: 'Command',
    description: 'Send a command with preset parameters, or run a script',
    icon: 'mdi-send-outline',
    component: CommandPanel,
    content: CommandConfig,
    title: (panel) =>
      panel.command?.commandName ||
      panel.script
        ?.split('/')
        .pop()
        .replace(/\.\w+$/, ''),
    subtitle: (panel) =>
      panel.script ||
      (panel.command &&
        `${panel.command.targetName} ${panel.command.commandName}`),
    // The script, opened in Script Runner
    subtitleLink: (panel) =>
      panel.script
        ? `/tools/scriptrunner?file=${encodeURIComponent(panel.script)}`
        : null,
    validate: (panel) =>
      panel.command || panel.script ? null : 'Pick a command or script',
    defaults: { w: 4, h: 6 },
    keywords: ['COMMAND', 'SCRIPT', 'PARAMETER', 'SETTING'],
    maxItems: 0,
    options: [
      {
        name: 'DETAILS',
        type: 'text',
        label: 'Details',
        default: '',
        multiline: true,
        help: 'Shown in the panel above the button, e.g. what this does and when to use it',
      },
      CONFIRM_OPTION,
      // Set from the eye buttons in CommandConfig, not the options form
      {
        name: 'HIDE',
        type: 'list',
        label: 'Hidden parameters',
        default: [],
        when: () => false,
      },
      {
        name: 'OPEN_SCRIPT',
        type: 'boolean',
        label: 'Open Script Runner',
        help: 'Opens the running script in a new tab when it starts',
        default: false,
        when: (get, panel) => !!panel.script,
      },
    ],
  },
  SCREEN: {
    category: 'Telemetry',
    label: 'Screen',
    description: 'A Telemetry Viewer screen',
    icon: 'mdi-monitor-dashboard',
    component: ScreenPanel,
    content: ScreenConfig,
    title: (panel) => panel.screen?.screenName,
    subtitle: (panel) => panel.screen?.targetName,
    validate: (panel) => (panel.screen ? null : 'Pick a screen'),
    fillDialog: true,
    // Definition edits from ScreenConfig go to the screen file
    beforeSave: async (panel) => {
      if (typeof panel.screenText === 'string') {
        await saveScreen(panel.screen, panel.screenText)
      }
    },
    virtual: true,
    defaults: { w: 6, h: 8 },
    keywords: ['SCREEN', 'SETTING'],
    maxItems: 0,
    options: [],
  },
  TEXT: {
    category: 'Other',
    label: 'Text',
    description: 'Notes, procedures and links written in markdown',
    icon: 'mdi-text-box-outline',
    component: TextPanel,
    content: TextConfig,
    validate: (panel) => (option(panel, 'TEXT') ? null : 'Write some text'),
    virtual: true,
    defaults: { w: 4, h: 4 },
    keywords: ['SETTING'],
    maxItems: 0,
    options: [
      // Edited in TextConfig, not the options form
      {
        name: 'TEXT',
        type: 'text',
        label: 'Markdown',
        default: '',
        multiline: true,
        when: () => false,
      },
    ],
  },
}

PANEL_TYPES[UNKNOWN_TYPE] = {
  label: 'Not installed',
  description: 'A panel type no installed plugin provides',
  icon: 'mdi-puzzle-remove-outline',
  component: UnknownPanel,
  content: null,
  hidden: true,
  defaults: { w: 4, h: 4 },
  keywords: [],
  maxItems: 0,
  options: [],
  subtitle: (panel) => `${panel.originalType} plugin not installed`,
}

// Built-in panel dialog editors a plugin can name as its `content`
export const CONTENT_EDITORS = {
  items: ItemsConfig,
  targets: LimitsConfig,
  command: CommandConfig,
  screen: ScreenConfig,
}

// Shared by the types which show an ontology
const ONTOLOGY_PANEL = {
  category: 'Ontologies',
  title: (panel) => PANEL_TYPES[panel.type].label,
  subtitle: (panel) =>
    panel.instance ? instanceId(panel.instance) : panel.targets.join(' '),
  keywords: ['TARGET', 'SETTING'],
  maxItems: 0,
  maxTargets: 1,
}
const ONTOLOGY_VERSION = /^([A-Z](?:_?[A-Z0-9])*) (\d+(?:\.\d+){0,2})$/

function parseOntologyVersion(text) {
  const match = ONTOLOGY_VERSION.exec(text)
  return match && { ontology: match[1], version: match[2] }
}

// The panel's own title, else its type's, else its single item's name, else
// the type's label
export function panelTitle(panel) {
  if (panel.title) return panel.title
  const type = PANEL_TYPES[panel.type]
  const own = type.title?.(panel)
  if (own) return own
  if (panel.items.length === 1) return panel.items[0].itemName
  return type.label
}

// The type a new panel starts as: the first one in the panel type picker,
// which lists types in this table's order
export function defaultPanelType() {
  return Object.keys(PANEL_TYPES).find((type) => !PANEL_TYPES[type].hidden)
}

// Add a panel type, e.g. from a plugin. Returns an error message, or null.
export function registerPanelType(type, definition) {
  const name = String(type || '').toUpperCase()
  if (!/^[A-Z][A-Z0-9_]*$/.test(name)) return `Invalid panel type '${type}'`
  if (PANEL_TYPES[name]) return `Panel type ${name} already exists`
  if (!definition?.component) return `Panel type ${name} has no component`
  const ontology =
    typeof definition.ontology === 'string'
      ? parseOntologyVersion(definition.ontology)
      : definition.ontology
  if (definition.ontology && !ontology) {
    return `Panel type ${name} has an invalid ontology '${definition.ontology}'. Use a name and version, such as GAMEPAD 1`
  }
  const content =
    typeof definition.content === 'string'
      ? CONTENT_EDITORS[definition.content]
      : definition.content
  PANEL_TYPES[name] = {
    category: 'Plugins',
    icon: 'mdi-puzzle-outline',
    description: '',
    defaults: { w: 4, h: 4 },
    keywords: ['ITEM', 'ITEM_SETTING', 'SETTING'],
    maxItems: null,
    options: [],
    itemOptions: [],
    ...(ontology && ONTOLOGY_PANEL),
    ...definition,
    ontology: ontology ?? null,
    label: definition.label || name,
    content: content ?? (ontology ? OntologyConfig : CONTENT_EDITORS.items),
  }
  return null
}

// Problem that keeps a panel from working, or null. Panels that show items
// need at least one, and options have limits; types can add their own check with
// `validate`.
export function panelProblem(panel) {
  const type = PANEL_TYPES[panel.type]
  if (type.keywords.includes('ITEM') && !panel.items.length) {
    return 'Add at least one item'
  }
  if (type.ontology && !panel.targets.length) return 'Choose a target'
  return type.validate?.(panel) ?? optionProblem(panel)
}
