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

// The math of a knob which goes from range.min to range.max

// How far to drag for the whole range, in pixels
const TRAVEL = 240
// It turns from 7:30 to 4:30, in degrees from the top
const START = -135
export const FULL_TURN = 135

// Whether a knob makes sense. Not for the billions a parameter without real limits
// can take.
export function hasDial(range) {
  const span = range ? range.max - range.min : 0
  return span > 0 && span <= 1e6
}

// 0.1 for 0 to 20, and 0.01 for 0 to 8
function decimalsOf({ min, max }) {
  return -Math.floor(Math.log10((max - min) / 100))
}

// The number closest to `value` the knob can stop at, as text for an input
export function stopAt(range, value) {
  const { min, max } = range
  // The ends are often between two stops
  if (value <= min) return String(min)
  if (value >= max) return String(max)
  const decimals = decimalsOf(range)
  const step = 10 ** -decimals
  const stop = Math.round(value / step) * step
  if (stop <= min) return String(min)
  if (stop >= max) return String(max)
  return stop.toFixed(Math.max(0, decimals))
}

export function dragged(range, start, pixels) {
  return stopAt(range, start + (pixels / TRAVEL) * (range.max - range.min))
}

// What a key does to a slider, or null for any other key
export function afterKey(range, value, key) {
  const step = 10 ** -decimalsOf(range)
  const steps = {
    ArrowUp: 1,
    ArrowRight: 1,
    ArrowDown: -1,
    ArrowLeft: -1,
    PageUp: 10,
    PageDown: -10,
    Home: -Infinity,
    End: Infinity,
  }[key]
  return steps ? stopAt(range, value + steps * step) : null
}

export function angleOf({ min, max }, value) {
  const part = Math.min(1, Math.max(0, (value - min) / (max - min)))
  return START + part * (FULL_TURN - START)
}

// SVG arc around 0,0 from the knob's start to `angle`
export function arcTo(angle, radius) {
  const at = (degrees) => {
    const radians = (degrees * Math.PI) / 180
    return [Math.sin(radians), -Math.cos(radians)]
      .map((part) => (part * radius).toFixed(2))
      .join(' ')
  }
  const large = angle - START > 180 ? 1 : 0
  return `M${at(START)}A${radius} ${radius} 0 ${large} 1 ${at(angle)}`
}
