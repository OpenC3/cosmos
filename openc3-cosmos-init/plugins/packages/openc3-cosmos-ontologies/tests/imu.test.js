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
import { STANDARD_GRAVITY, barScale, centeredBar, project } from '../src/imu.js'

test('points up for a level sensor', () => {
  assert.deepEqual(project([0, 0, STANDARD_GRAVITY], 34, 40), { x: 0, y: -34 })
  assert.deepEqual(project([0, 0, 0], 34, 40), { x: 0, y: 0 })
})

test('points along X and Y, and stops at the longest', () => {
  const { x, y } = project([STANDARD_GRAVITY, 0, 0], 34, 40)
  assert.ok(x < 0 && y > 0)
  assert.ok(project([0, STANDARD_GRAVITY, 0], 34, 40).x > 0)
  const far = project([20 * STANDARD_GRAVITY, 0, 0], 34, 40)
  assert.ok(Math.abs(Math.hypot(far.x, far.y) - 40) < 0.1)
})

test('has round scales which fit the values', () => {
  assert.equal(barScale(3, 10), 10)
  assert.equal(barScale(10.1, 10), 20)
  assert.equal(barScale(50, 10), 50)
  assert.equal(barScale(1802, 10), 2000)
  assert.equal(barScale(1000, 10), 1000)
})

test('fills bars from the middle', () => {
  assert.deepEqual(centeredBar(5, 10), { left: 50, width: 25 })
  assert.deepEqual(centeredBar(-5, 10), { left: 25, width: 25 })
  assert.deepEqual(centeredBar(-99, 10), { left: 0, width: 50 })
  assert.equal(centeredBar(null, 10), null)
})
