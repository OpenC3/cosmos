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

// Item limits in the shape get_item returns ({ red_low, yellow_low,
// yellow_high, red_high } plus green_low/green_high for operational limits),
// as the limits bar, gauge, graph and sparkline draw them. Any of the red and
// yellow limits can be null when it isn't defined (e.g. no red limits or only
// high limits), but at least one is defined.

function isSet(value) {
  return value !== null && value !== undefined
}

function hasLimits(l) {
  return (
    !!l &&
    [l.red_low, l.yellow_low, l.yellow_high, l.red_high].some((value) =>
      isSet(value),
    )
  )
}

// The limits a value is checked against. An undefined red limit is never
// crossed and an undefined yellow limit falls back to the red limit.
export function checkedLimits(l) {
  return {
    red_low: l.red_low ?? -Infinity,
    yellow_low: l.yellow_low ?? l.red_low ?? -Infinity,
    yellow_high: l.yellow_high ?? l.red_high ?? Infinity,
    red_high: l.red_high ?? Infinity,
  }
}

// The limits to draw, all numbers. An undefined yellow limit is drawn at the
// red limit (no yellow zone) and an undefined red limit at the yellow limit
// (no red zone). A side without any limits gets made up limits an equal
// distance past the other side's limits.
function drawnLimits(l) {
  const defined = [
    l.red_low,
    l.yellow_low,
    l.yellow_high,
    l.red_high,
    l.green_low,
    l.green_high,
  ].filter((value) => isSet(value))
  const lowest = Math.min(...defined)
  const highest = Math.max(...defined)
  const span = highest - lowest || Math.abs(highest) || 1
  const low = l.yellow_low ?? l.red_low ?? lowest - span
  const high = l.yellow_high ?? l.red_high ?? highest + span
  return {
    red_low: l.red_low ?? low,
    yellow_low: low,
    yellow_high: high,
    red_high: l.red_high ?? high,
  }
}

// Level of the zone past the outermost limit on one side
function edgeLevel(red, yellow) {
  if (isSet(red)) return 'critical'
  if (isSet(yellow)) return 'caution'
  return 'normal'
}

// The red limits plus 10% of their range on each side, like the COSMOS
// LimitsBar widget. Null without limits.
export function paddedScale(l) {
  if (!hasLimits(l)) return null
  const d = drawnLimits(l)
  const pad = Math.max((d.red_high - d.red_low) * 0.1, Number.EPSILON)
  return { min: d.red_low - pad, max: d.red_high + pad }
}

// Colored zones from min to max, in value units. Operational limits add the
// inner green_low..green_high range as a standby (blue) zone on top.
export function limitZones(l, min, max) {
  if (!hasLimits(l)) return []
  const d = drawnLimits(l)
  const zones = [
    [edgeLevel(l.red_low, l.yellow_low), min, d.red_low],
    ['caution', d.red_low, d.yellow_low],
    ['normal', d.yellow_low, d.yellow_high],
    ['caution', d.yellow_high, d.red_high],
    [edgeLevel(l.red_high, l.yellow_high), d.red_high, max],
  ]
  if (isSet(l.green_low) && isSet(l.green_high)) {
    zones.push(['standby', l.green_low, l.green_high])
  }
  return zones.map(([level, from, to]) => ({ level, from, to }))
}

// The defined yellow and red limits as threshold lines, highest first
export function limitLines(l) {
  if (!l) return []
  return [
    { key: 'rh', level: 'critical', name: 'RED HIGH', value: l.red_high },
    { key: 'yh', level: 'caution', name: 'YELLOW HIGH', value: l.yellow_high },
    { key: 'yl', level: 'caution', name: 'YELLOW LOW', value: l.yellow_low },
    { key: 'rl', level: 'critical', name: 'RED LOW', value: l.red_low },
  ].filter((line) => isSet(line.value))
}

// Status of a value checked against limits on the client, for values the
// server's limits state doesn't cover (past points, custom limits)
export function levelOf(value, l) {
  if (!l || typeof value !== 'number') return null
  const c = checkedLimits(l)
  if (value < c.red_low || value > c.red_high) return 'critical'
  if (value < c.yellow_low || value > c.yellow_high) return 'caution'
  return 'normal'
}
