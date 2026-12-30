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
import { stateName } from '../src/stateName.js'

test('is always text', () => {
  assert.equal(stateName({ value: 'ON' }), 'ON')
  assert.equal(stateName({ value: 7 }), '7')
  assert.equal(stateName({ value: null }), 'UNKNOWN')
  assert.equal(stateName(null), 'UNKNOWN')
})
