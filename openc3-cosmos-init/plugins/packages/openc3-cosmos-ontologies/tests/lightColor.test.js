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
  COLORS,
  START_COLOR,
  fromHex,
  kelvinToRgb,
  reportedColor,
  toHex,
  whiteColors,
  whiteRange,
} from '../src/lightColor.js'

test('converts colors both ways', () => {
  assert.equal(toHex([16, 160, 255]), '#10a0ff')
  assert.equal(toHex([-1, 300, 7.6]), '#00ff08')
  assert.deepEqual(fromHex('#10A0ff'), { RED: 16, GREEN: 160, BLUE: 255 })
})

test('starts the chooser with a color whose hue can be changed', () => {
  const { RED, GREEN, BLUE } = fromHex(START_COLOR)
  assert.notEqual(Math.max(RED, GREEN, BLUE), Math.min(RED, GREEN, BLUE))
})

test('goes from orange to blue with the color temperature', () => {
  const [, , candle] = kelvinToRgb(1900)
  assert.equal(candle, 0)
  const [red, green, blue] = kelvinToRgb(2700)
  assert.ok(red > green && green > blue && blue > 0)
  for (const value of kelvinToRgb(6600)) assert.ok(value >= 250)
  const sky = kelvinToRgb(12000)
  assert.ok(sky[0] < sky[2] && sky[2] === 255)
  for (const value of kelvinToRgb(0)) assert.ok(value >= 0 && value <= 255)
})

test('shows the color temperature unless the light shows a color', () => {
  assert.equal(reportedColor([255, 0, 0], null), '#ff0000')
  assert.notEqual(reportedColor([255, 0, 0], 2700), '#ff0000')
  assert.equal(reportedColor([255, null, 0], null), null)
})

test('offers the whites the light has', () => {
  const usual = { min: 2000, max: 6500 }
  const govee = { min: 2000, max: 9000 }
  assert.deepEqual(whiteRange(govee), govee)
  assert.deepEqual(whiteRange(null), usual)
  assert.deepEqual(whiteRange({ min: 0, max: 65535 }), usual)
  assert.deepEqual(whiteRange({ min: 2700, max: 65535 }), {
    min: 2700,
    max: 6500,
  })
  // Unusual, but it's what the light has
  const cold = { min: 7000, max: 65535 }
  assert.deepEqual(whiteRange(cold), cold)
})

test('shows the whites from one end of the slider to the other', () => {
  const colors = whiteColors({ min: 2200, max: 6500 })
  assert.equal(colors.length, 6)
  assert.equal(colors[0], toHex(kelvinToRgb(2200)))
  assert.equal(colors[5], toHex(kelvinToRgb(6500)))
  assert.equal(new Set(colors).size, 6)
})

// As the reported color is compared with them
test('offers colors in the form lights report', () => {
  for (const { hex } of COLORS) {
    const { RED, GREEN, BLUE } = fromHex(hex)
    assert.equal(toHex([RED, GREEN, BLUE]), hex)
  }
})
