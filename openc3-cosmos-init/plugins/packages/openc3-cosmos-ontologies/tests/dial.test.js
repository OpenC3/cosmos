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
  afterKey,
  angleOf,
  arcTo,
  dragged,
  hasDial,
  stopAt,
} from '../src/dial.js'

const VOLTS = { min: 0, max: 20 }

test('has no knob without a real range', () => {
  assert.equal(hasDial(VOLTS), true)
  assert.equal(hasDial({ min: -5, max: 5 }), true)
  for (const range of [
    null,
    { min: 3, max: 3 },
    { min: -3.4e38, max: 3.4e38 },
    { min: -Infinity, max: Infinity },
  ]) {
    assert.equal(hasDial(range), false)
  }
})

test('stops at round numbers which suit the range', () => {
  assert.equal(stopAt(VOLTS, 12.34), '12.3')
  assert.equal(stopAt({ min: 0, max: 8 }, 6.504), '6.50')
  assert.equal(stopAt({ min: 0, max: 60000 }, 1234), '1200')
  assert.equal(stopAt({ min: -5, max: 5 }, -0.004), '0.0')
})

test('never leaves the range, and reaches both ends', () => {
  const range = { min: 0.03, max: 20.44 }
  assert.equal(stopAt(range, -4), '0.03')
  assert.equal(stopAt(range, 0.04), '0.03')
  assert.equal(stopAt(range, 20.42), '20.4')
  assert.equal(stopAt(range, 99), '20.44')
  assert.equal(stopAt({ min: 0, max: 20.38 }, 20.37), '20.38')
})

test('turns with the pointer', () => {
  assert.equal(dragged(VOLTS, 12, 24), '14.0')
  assert.equal(dragged(VOLTS, 12, -24), '10.0')
  assert.equal(dragged(VOLTS, 12, 0), '12.0')
  assert.equal(dragged(VOLTS, 12, 5000), '20')
})

test('turns with the keyboard', () => {
  assert.equal(afterKey(VOLTS, 12, 'ArrowUp'), '12.1')
  assert.equal(afterKey(VOLTS, 12, 'ArrowLeft'), '11.9')
  assert.equal(afterKey(VOLTS, 12, 'PageDown'), '11.0')
  assert.equal(afterKey(VOLTS, 12, 'Home'), '0')
  assert.equal(afterKey(VOLTS, 12, 'End'), '20')
  assert.equal(afterKey(VOLTS, 12, 'Tab'), null)
})

test('points at the value', () => {
  assert.equal(angleOf(VOLTS, 0), -135)
  assert.equal(angleOf(VOLTS, 10), 0)
  assert.equal(angleOf(VOLTS, 20), 135)
  // Such as one typed outside the range
  assert.equal(angleOf(VOLTS, 99), 135)
  assert.match(arcTo(-90, 10), /0 0 1/)
  assert.match(arcTo(135, 10), /0 1 1/)
})
