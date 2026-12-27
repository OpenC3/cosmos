/* Copyright 2026 OpenC3, Inc. All Rights Reserved. See LICENSE.md. */

import assert from 'node:assert/strict'
import { test } from 'node:test'
import sprintfJs from 'sprintf-js'
import { formatValueBase } from '../src/widgets/FormatValueBase.js'

// In a browser, importing sprintf-js defines it
globalThis.sprintf = sprintfJs.sprintf

test('formats zero like any other number', () => {
  assert.equal(formatValueBase(0, '%0.2f'), '0.00')
  assert.equal(formatValueBase(0n, '%3d'), '  0')
  assert.equal(formatValueBase(1, '%0.2f'), '1.00')
  assert.equal(formatValueBase(0, null), '0')
})

test('leaves values with nothing to format alone', () => {
  assert.equal(formatValueBase('', '%0.2f'), '')
  assert.equal(formatValueBase(null, '%0.2f'), 'null')
})
