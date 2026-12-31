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

// Limits arrays are [redLow, yellowLow, yellowHigh, redHigh] with optional
// [greenLow, greenHigh] appended, as get_limits returns them. Any of the red
// and yellow limits can be null when that limit isn't defined (e.g. no red
// limits or only high limits), but at least one is defined.

export const LIMITS_COLORS = {
  red: 'rgb(255, 45, 45)',
  yellow: 'rgb(255, 220, 0)',
  green: 'rgb(0, 200, 0)',
}

function isDefined(value) {
  return value !== null && value !== undefined
}

// Fill in undefined red and yellow limits so a limits bar can draw them.
// A missing yellow limit becomes the red limit (no yellow zone) and a missing
// red limit becomes the yellow limit (no red zone). When a side has no limits
// at all, a limit is made up an equal distance beyond the other side's limits
// so that side of the bar is green. lowEdge and highEdge give the color of the
// zone past the outermost limit: red, yellow, or green.
export function fillLimitsForBar(limits) {
  const [redLow, yellowLow, yellowHigh, redHigh, ...green] = limits
  const defined = limits.filter(isDefined)
  const lowest = Math.min(...defined)
  const highest = Math.max(...defined)
  const span = highest - lowest || Math.abs(highest) || 1
  const low = yellowLow ?? redLow ?? lowest - span
  const high = yellowHigh ?? redHigh ?? highest + span
  return {
    limits: [redLow ?? low, low, high, redHigh ?? high, ...green],
    lowEdge: edgeColor(redLow, yellowLow),
    highEdge: edgeColor(redHigh, yellowHigh),
  }
}

function edgeColor(red, yellow) {
  if (isDefined(red)) return 'red'
  if (isDefined(yellow)) return 'yellow'
  return 'green'
}

// Short description of the limits like RL/-80 YL/-70 YH/60 RH/80, leaving
// out the undefined limits
export function limitsDescription(limits) {
  const names = ['RL', 'YL', 'YH', 'RH', 'GL', 'GH']
  return limits
    .map((value, index) =>
      isDefined(value) ? `${names[index]}/${value}` : null,
    )
    .filter(isDefined)
    .join(' ')
}

// Description of custom limits like CUSTOM TempRiseLimits 4.0 5.5 60 from
// the limits set entry get_item returns ({ custom, filename, params })
export function customLimitsDescription(limit) {
  return ['CUSTOM', limit.custom, ...(limit.params ?? [])].join(' ')
}

// Names of the limits sets which use custom limits code, from the limits
// hash get_item returns
export function customLimitsSets(limits) {
  if (!limits) return []
  return Object.keys(limits).filter(
    (key) =>
      limits[key] !== null &&
      typeof limits[key] === 'object' &&
      limits[key].custom !== undefined,
  )
}

// Numeric limits by limits set, from the limits hash get_item returns, in the
// same form get_limits returns: [red_low, yellow_low, yellow_high, red_high]
// with green_low and green_high appended if defined
export function numericLimitsSettings(limits) {
  const settings = {}
  if (!limits) return settings
  for (const [key, vals] of Object.entries(limits)) {
    // Skip settings like enabled, change limits, and custom limits
    if (vals === null || typeof vals !== 'object' || !('red_low' in vals)) {
      continue
    }
    settings[key] = [
      vals.red_low,
      vals.yellow_low,
      vals.yellow_high,
      vals.red_high,
    ]
    if (vals.green_low !== undefined && vals.green_low !== null) {
      settings[key].push(vals.green_low, vals.green_high)
    }
  }
  return settings
}
