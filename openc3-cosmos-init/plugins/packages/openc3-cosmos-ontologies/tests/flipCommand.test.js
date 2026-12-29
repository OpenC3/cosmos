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
import { flipCommand } from '../src/flipCommand.js'

const all = () => true
const onAndOff = (name) => name !== 'TOGGLE'

test('sends the command for the other state', () => {
  assert.equal(flipCommand('ON', all), 'OFF')
  assert.equal(flipCommand('OFF', all), 'ON')
  assert.equal(flipCommand('ON', onAndOff), 'OFF')
})

test('toggles only when the state is unknown', () => {
  assert.equal(flipCommand('UNKNOWN', all), 'TOGGLE')
  assert.equal(flipCommand('UNKNOWN', onAndOff), null)
})
