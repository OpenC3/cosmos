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
import { isCurrentLimited } from '../src/currentLimit.js'

const limited = (changes) =>
  isCurrentLimited({
    on: true,
    setVoltage: 12,
    setCurrent: 1,
    voltage: 8,
    current: 1,
    ...changes,
  })

test('is limited when the current is at its limit and the voltage below its setting', () => {
  assert.equal(limited(), true)
  assert.equal(limited({ current: 0.99 }), true)
  assert.equal(limited({ current: 1.01 }), true)
  assert.equal(limited({ setVoltage: -12, voltage: -8 }), true)
})

test('is not limited while it holds the voltage', () => {
  assert.equal(limited({ voltage: 12 }), false)
  assert.equal(limited({ voltage: 11.9 }), false)
  // Such as a voltage still rising, or a drop in the cable
  assert.equal(limited({ current: 0.5 }), false)
})

test('believes what the supply reports over the numbers', () => {
  assert.equal(limited({ mode: 'CC', voltage: 12, current: 0.5 }), true)
  assert.equal(limited({ mode: 'CV' }), false)
  assert.equal(limited({ mode: 'OTHER' }), false)
  // Not received yet
  assert.equal(limited({ mode: null }), false)
  assert.equal(limited({ mode: 'CC', on: false }), false)
})

test('is not limited when it is off or something is not known', () => {
  assert.equal(limited({ on: false }), false)
  for (const name of ['setVoltage', 'setCurrent', 'voltage', 'current']) {
    assert.equal(limited({ [name]: null }), false, name)
  }
})
