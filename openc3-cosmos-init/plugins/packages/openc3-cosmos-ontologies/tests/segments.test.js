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
import { segmentPaths } from '../src/segments.js'

const count = (path) => (path.match(/M/g) ?? []).length

test('lights the segments of each digit', () => {
  const segments = {
    0: 6,
    1: 2,
    2: 5,
    3: 5,
    4: 4,
    5: 5,
    6: 6,
    7: 3,
    8: 7,
    9: 6,
  }
  for (const [digit, lit] of Object.entries({ ...segments, '-': 1 })) {
    const paths = segmentPaths(digit)
    assert.equal(count(paths.lit), lit, digit)
    assert.equal(count(paths.unlit), 7 - lit, digit)
  }
})

test('puts a decimal point after its digit, without using up a place', () => {
  assert.equal(segmentPaths('1.5').width, segmentPaths('15').width)
  assert.equal(
    count(segmentPaths('1.5').lit),
    count(segmentPaths('15').lit) + 1,
  )
})

test('starts short numbers with empty digits', () => {
  const padded = segmentPaths('1.500', 5)
  assert.equal(padded.width, segmentPaths('12.000').width)
  assert.equal(count(padded.lit), count(segmentPaths('1.500').lit))
  assert.equal(segmentPaths('123.456', 5).width, segmentPaths('123456').width)
})

test('refuses what seven segments cannot show', () => {
  for (const text of ['1e+20', 'NaN', '—', '', '.5', '1..2', null, undefined]) {
    assert.equal(segmentPaths(text, 5), null, String(text))
  }
})
