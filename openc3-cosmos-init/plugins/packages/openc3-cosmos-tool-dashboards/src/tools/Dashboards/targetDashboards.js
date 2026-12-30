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

import { instanceId, ontologyVersionCompatible } from '@openc3/js-common/utils'
import { emptyDashboard, newPanel } from './dashboardParser'
import { GRID_COLUMNS } from './layout'
import { PANEL_TYPES } from './panels/registry'

// Each target which implements an ontology has a dashboard of standard panels.
// It's made here from what the target implements, so it's never out of date.

// No saved dashboard can have this name: the server doesn't list files which
// start with an underscore
const NAME = '_STANDARD'

export function isTargetDashboard(key) {
  return !!key?.endsWith(`/${NAME}`)
}

// The dashboards to choose from. A generated one stands in for a target without any
// of its own, and has to be opened by its link otherwise.
export function listedDashboards(saved, generated) {
  const folders = new Set(saved.map(folder))
  return [...saved, ...generated.filter((key) => !folders.has(folder(key)))]
}

function folder(key) {
  return key.split('/')[0]
}

// { 'PS/_STANDARD': model } for the entries of get_ontology_instances
export function targetDashboards(instances) {
  const panels = {}
  const shown = instances.filter(hasPanel)
  for (const instance of shown) {
    if (isRepeatedSwitch(instance, shown)) continue
    const { type, w, h } = sizedPanel(instance.ontology)
    const panel = newPanel(type, 0, 0, w, h)
    panel.targets = [instanceId(instance)]
    panels[instance.target_name] ??= []
    panels[instance.target_name].push(panel)
  }
  return Object.fromEntries(
    Object.keys(panels)
      .sort((a, b) => a.localeCompare(b))
      .map((target) => [
        `${target}/${NAME}`,
        {
          ...emptyDashboard(`${target} Standard Panels`),
          panels: arrange(panels[target], limitsPanel(target)),
        },
      ]),
  )
}

// Hidden types aren't ready to be used, so nobody should come across them here
function hasPanel({ ontology, version }) {
  const type = PANEL_TYPES[ontology]
  return (
    type?.ontology?.ontology === ontology &&
    !type.hidden &&
    ontologyVersionCompatible(version, type.ontology.version)
  )
}

// Whether another panel turns the same thing on and off, such as a channel of a
// power supply which is also a SWITCH. Only what they report can tell: INST's
// light and switch have the same name, but aren't the same thing.
function isRepeatedSwitch(instance, shown) {
  if (instance.ontology !== 'SWITCH') return false
  const states = new Set(sources(instance))
  return shown.some(
    (other) =>
      other.ontology !== 'SWITCH' &&
      other.target_name === instance.target_name &&
      other.commands.ON &&
      other.commands.OFF &&
      sources(other).some((source) => states.has(source)),
  )
}

// The target's own items behind an instance, as 'PACKET ITEM'
function sources({ telemetry }) {
  return Object.values(telemetry).flatMap(({ items }) =>
    Object.values(items).flatMap((mapped) =>
      mapped.map((source) => source.join(' ')),
    ),
  )
}

function sizedPanel(type) {
  return { type, ...PANEL_TYPES[type].defaults }
}

function limitsPanel(target) {
  const { type, w, h } = sizedPanel('LIMITS')
  const panel = newPanel(type, 0, 0, w, h)
  panel.targets = [target]
  return panel
}

// Shorter than usual, as it's as wide as the dashboard
const LIMITS_ROW_HEIGHT = 4

// Fills full rows of panels of about the same height, so there are no holes. The
// limits go last, in what's left of the last row or in a row of their own.
function arrange(panels, limits) {
  const tallestFirst = [...panels].sort((a, b) => b.h - a.h)
  const rows = []
  for (const panel of tallestFirst) {
    if (!rows.length || spare(rows.at(-1)) < panel.w) rows.push([])
    rows.at(-1).push(panel)
  }
  if (spare(rows.at(-1)) < limits.w) {
    rows.push([{ ...limits, h: LIMITS_ROW_HEIGHT }])
  } else rows.at(-1).push(limits)
  let y = 0
  for (const row of rows) {
    widen(row)
    const h = Math.max(...row.map((panel) => panel.h))
    let x = 0
    for (const panel of row) {
      Object.assign(panel, { x, y, h })
      x += panel.w
    }
    y += h
  }
  return rows.flat()
}

function spare(row) {
  return GRID_COLUMNS - row.reduce((width, panel) => width + panel.w, 0)
}

// Shares the spare columns out from the left
function widen(row) {
  const columns = spare(row)
  row.forEach((panel, i) => {
    const extra = i < columns % row.length ? 1 : 0
    panel.w += Math.floor(columns / row.length) + extra
  })
}
