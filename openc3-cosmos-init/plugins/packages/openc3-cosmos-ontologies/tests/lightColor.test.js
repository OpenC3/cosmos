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
  START_COLOR,
  fromHex,
  kelvinToRgb,
  reportedColor,
  toHex,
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
