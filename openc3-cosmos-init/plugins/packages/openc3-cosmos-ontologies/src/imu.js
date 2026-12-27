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

export const STANDARD_GRAVITY = 9.80665

// Where the sensor's axes point on the screen, seen from above and in front. They're
// right-handed, like the ontology.
const COS_30 = Math.sqrt(3) / 2
export const AXES = [
  { name: 'X', x: -COS_30, y: 0.5 },
  { name: 'Y', x: COS_30, y: 0.5 },
  { name: 'Z', x: 0, y: -1 },
]

// An acceleration on the screen, `length` long at 1 g along an axis and never
// longer than `longest`
export function project(acceleration, length, longest) {
  let x = 0
  let y = 0
  acceleration.forEach((value, index) => {
    x += (value / STANDARD_GRAVITY) * AXES[index].x * length
    y += (value / STANDARD_GRAVITY) * AXES[index].y * length
  })
  const shrink = Math.min(1, longest / Math.hypot(x, y || Number.EPSILON))
  const round = (value) => Math.round(value * shrink * 10) / 10 + 0
  return { x: round(x), y: round(y) }
}

// The end of a bar's scale: the first of 1, 2, 5, 10, 20... which fits `largest`
export function barScale(largest, smallest) {
  if (largest <= smallest) return smallest
  const power = 10 ** Math.floor(Math.log10(largest))
  return [1, 2, 5, 10].map((step) => step * power).find((s) => s >= largest)
}

// The filled part in percent of a bar from -scale to scale with zero in the middle
export function centeredBar(value, scale) {
  if (value === null) return null
  const width = Math.min(1, Math.abs(value) / scale) * 50
  return { left: value < 0 ? 50 - width : 50, width }
}
