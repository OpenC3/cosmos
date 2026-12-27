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

// The map is 360 x 180 whatever it shows. The whole world is one unit per degree.
export const MAP_WIDTH = 360
export const MAP_HEIGHT = 180
export const WORLD = { latitude: 0, longitude: 0, scaleX: 1, scaleY: 1 }

// About 200 m, so a target which isn't moving still has a map around it
const SMALLEST_SPAN = 0.002
// Room around the track
const MARGIN = 1.3
const GRID_STEPS = [30, 15, 10, 5, 2, 1]

// The shortest way around the globe from one longitude to another
function longitudeFrom(center, longitude) {
  return ((((longitude - center + 180) % 360) + 360) % 360) - 180
}

// Where a position is on the map, for a view from trackView or WORLD
export function toMap(view, latitude, longitude) {
  return {
    x: longitudeFrom(view.longitude, longitude) * view.scaleX,
    y: (view.latitude - latitude) * view.scaleY,
  }
}

// The view which fits the positions ([latitude, longitude]), with a degree of
// longitude narrower than one of latitude like on the ground
export function trackView(positions) {
  if (!positions.length) return WORLD
  const [, firstLongitude] = positions[0]
  const latitudes = positions.map(([latitude]) => latitude)
  const longitudes = positions.map(([, longitude]) =>
    longitudeFrom(firstLongitude, longitude),
  )
  const range = (values) => {
    // Not Math.min(...values): there can be more than it takes
    let [min, max] = [Infinity, -Infinity]
    for (const value of values) {
      if (value < min) min = value
      if (value > max) max = value
    }
    return { middle: (min + max) / 2, span: max - min }
  }
  const north = range(latitudes)
  const east = range(longitudes)
  // Never quite 0, at the poles
  const narrower = Math.max(0.01, Math.cos((north.middle * Math.PI) / 180))
  const scaleY = Math.min(
    MAP_HEIGHT / Math.max(SMALLEST_SPAN, north.span * MARGIN),
    MAP_WIDTH / Math.max(SMALLEST_SPAN, east.span * MARGIN * narrower),
  )
  if (scaleY <= 1) return WORLD
  return {
    latitude: north.middle,
    longitude: longitudeFrom(0, firstLongitude + east.middle),
    scaleX: scaleY * narrower,
    scaleY,
  }
}

// The track as an SVG path, broken where it goes around the back of the map
export function trackPath(view, positions) {
  let path = ''
  let last = null
  for (const [latitude, longitude] of positions) {
    const { x, y } = toMap(view, latitude, longitude)
    const around = last === null || Math.abs(x - last) > 180 * view.scaleX
    path += `${around ? 'M' : 'L'}${x.toFixed(1)} ${y.toFixed(1)}`
    last = x
  }
  return path
}

// Where to draw the world, in degrees of longitude from where it is: next to itself
// too when the map reaches across the 180 degree line
export function landOffsets(view, width) {
  if (view === WORLD) return [0]
  const reach = width / 2 / view.scaleX
  return [-360, 0, 360].filter(
    (offset) => Math.abs(view.longitude - offset) - 180 < reach,
  )
}

// The lines of latitude and longitude on a map of the size, about 6 across the
// usual one, and the degrees between them
export function gridLines(view, width = MAP_WIDTH, height = MAP_HEIGHT) {
  const across = MAP_WIDTH / view.scaleX
  let step = GRID_STEPS.find((each) => across / each >= 5)
  if (!step) {
    const power = 10 ** Math.floor(Math.log10(across / 5))
    step = [5, 2, 1].map((each) => each * power).find((s) => across / s >= 5)
  }
  const lines = (center, scale, size) => {
    const reach = size / 2 / scale
    const result = []
    const first = Math.ceil((center - reach) / step)
    for (let i = first; i * step <= center + reach; i++) {
      result.push((i * step - center) * scale)
    }
    return result
  }
  return {
    step,
    vertical: lines(view.longitude, view.scaleX, width),
    horizontal: lines(view.latitude, view.scaleY, height).map((y) => -y),
  }
}

// Times and values from useTlmSeries as [latitude, longitude], thinned to at most
// `most` and the newest. A receiver without a fix often reports exactly 0, 0.
export function trackPositions(
  [, latitudes = [], longitudes = []],
  most = 500,
) {
  const step = Math.max(1, Math.ceil(latitudes.length / most))
  const positions = []
  for (let i = (latitudes.length - 1) % step; i < latitudes.length; i += step) {
    const [latitude, longitude] = [latitudes[i], longitudes[i]]
    if (typeof latitude !== 'number' || typeof longitude !== 'number') continue
    if (latitude || longitude) positions.push([latitude, longitude])
  }
  return positions
}
