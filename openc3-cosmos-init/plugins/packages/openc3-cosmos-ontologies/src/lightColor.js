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

// Where the color chooser starts for a light which doesn't report a color. On white
// or gray the chooser's hue slider does nothing.
export const START_COLOR = '#ff0000'

// Offered with one click
export const COLORS = [
  { name: 'Red', hex: '#ff0000' },
  { name: 'Orange', hex: '#ff6000' },
  { name: 'Yellow', hex: '#ffc800' },
  { name: 'Green', hex: '#00ff00' },
  { name: 'Cyan', hex: '#00ffff' },
  { name: 'Blue', hex: '#0000ff' },
  { name: 'Purple', hex: '#8000ff' },
  { name: 'Pink', hex: '#ff0080' },
]

const HEX = /^#([0-9a-f]{2})([0-9a-f]{2})([0-9a-f]{2})$/i
const byte = (value) => Math.round(Math.min(255, Math.max(0, value)))

export function toHex(rgb) {
  return `#${rgb.map((value) => byte(value).toString(16).padStart(2, '0')).join('')}`
}

export function fromHex(hex) {
  const [, ...parts] = HEX.exec(hex)
  const [RED, GREEN, BLUE] = parts.map((part) => Number.parseInt(part, 16))
  return { RED, GREEN, BLUE }
}

// About how white with a color temperature looks, as [red, green, blue]. Tanner
// Helland's fit to black body colors, good from 1000 to 40000 K.
export function kelvinToRgb(kelvin) {
  const t = Math.min(40000, Math.max(1000, kelvin)) / 100
  const red = t <= 66 ? 255 : 329.7 * (t - 60) ** -0.1332
  const green =
    t <= 66 ? 99.47 * Math.log(t) - 161.1 : 288.1 * (t - 60) ** -0.0755
  let blue = 255
  if (t <= 19) blue = 0
  else if (t < 66) blue = 138.5 * Math.log(t - 10) - 305
  return [red, green, blue].map(byte)
}

// The color a light reports as #rrggbb, or null if it doesn't. `color` is
// [red, green, blue] and any of them can be null.
export function reportedColor(color, colorTemperature) {
  if (colorTemperature) return toHex(kelvinToRgb(colorTemperature))
  return color.includes(null) ? null : toHex(color)
}

// The ends of the slider for white, in K. `range` is what the light accepts, or null.
// An end which no lamp has, like the 0 to 65535 of a parameter without real limits,
// would leave the useful part in a corner of the slider.
export function whiteRange(range) {
  const min = range?.min >= 1000 ? range.min : 2000
  const max = range?.max <= 20000 ? range.max : 6500
  return min < max ? { min, max } : { min: range.min, max: range.max }
}

// What the whites from one end of the slider to the other look like
export function whiteColors({ min, max }, count = 6) {
  return Array.from({ length: count }, (_, index) =>
    toHex(kelvinToRgb(min + ((max - min) * index) / (count - 1))),
  )
}
