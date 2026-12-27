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

import assert from 'node:assert/strict'
import { test } from 'node:test'
import {
  WORLD,
  gridLines,
  landOffsets,
  toMap,
  trackPath,
  trackPositions,
  trackView,
} from '../src/earthPosition.js'

const near = (actual, expected, error = 0.01) =>
  assert.ok(Math.abs(actual - expected) < error, `${actual}, not ${expected}`)

test('puts positions on the world map with north up', () => {
  assert.deepEqual(toMap(WORLD, 40, -105), { x: -105, y: -40 })
  assert.deepEqual(toMap(WORLD, -90, 180), { x: -180, y: 90 })
})

test('fits the view to the track', () => {
  const view = trackView([
    [60, 10],
    [62, 14],
  ])
  assert.deepEqual([view.latitude, view.longitude], [61, 12])
  // A degree of longitude is about half as wide as one of latitude at 61 degrees
  near(view.scaleX / view.scaleY, Math.cos((61 * Math.PI) / 180))
  const corner = toMap(view, 62, 14)
  assert.ok(Math.abs(corner.x) < 180 && Math.abs(corner.y) < 90)
  assert.ok(Math.max(corner.x / 180, -corner.y / 90) > 0.75)
})

test('fits a track across the 180 degree line', () => {
  const view = trackView([
    [0, 179],
    [0, -179],
    [1, -178],
  ])
  near(view.longitude, -179.5)
  assert.ok(view.scaleY > 30)
  near(toMap(view, 0, 179).x, -1.5 * view.scaleX)
  assert.deepEqual(landOffsets(view, 1440), [-360, 0])
})

test('has a view for targets which are not moving, at a pole or everywhere', () => {
  const still = trackView([[39.7, -105]])
  assert.deepEqual([still.latitude, still.longitude], [39.7, -105])
  assert.ok(Number.isFinite(still.scaleX) && still.scaleX > 1)
  assert.ok(Number.isFinite(trackView([[90, 0]]).scaleX))
  assert.equal(trackView([]), WORLD)
  assert.equal(
    trackView([
      [-80, -170],
      [80, 0],
      [0, 170],
    ]),
    WORLD,
  )
})

test('breaks the track only where it goes around the map', () => {
  const across = [
    [0, 170],
    [0, 179],
    [0, -179],
  ]
  assert.equal(trackPath(WORLD, across), 'M170.0 0.0L179.0 0.0M-179.0 0.0')
  const zoomed = trackPath(trackView(across), across)
  assert.equal(zoomed.match(/M/g).length, 1)
  assert.equal(trackPath(WORLD, []), '')
})

test('thins the track but keeps the newest position', () => {
  const count = 2300
  const values = Array.from({ length: count }, (_, i) => i / 100 + 1)
  const positions = trackPositions([values, values, values], 500)
  assert.ok(positions.length <= 500 && positions.length > 400)
  assert.deepEqual(positions.at(-1), [values.at(-1), values.at(-1)])
})

test('leaves out gaps and positions without a fix', () => {
  assert.deepEqual(
    trackPositions([
      [1, 2, 3, 4],
      [0, 10, null, 0],
      [0, 20, 21, 22],
    ]),
    [
      [10, 20],
      [0, 22],
    ],
  )
  assert.deepEqual(trackPositions([]), [])
})

test('has round grid lines at every zoom', () => {
  assert.equal(gridLines(WORLD).step, 30)
  const lines = gridLines(WORLD)
  assert.ok(lines.vertical.includes(0) && lines.horizontal.some((y) => y === 0))
  for (const span of [0.0001, 0.01, 0.3, 4, 50]) {
    const view = trackView([
      [10, 10],
      [10 + span / 2, 10 + span],
    ])
    const { step, vertical } = gridLines(view)
    assert.match(step.toExponential(0), /^[1235]e/)
    assert.ok(vertical.length >= 4 && vertical.length <= 16, vertical.length)
  }
})
