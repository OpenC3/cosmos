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
import { parseJson } from '../src/services/json.js'

test('keeps all digits of large integers', () => {
  assert.deepEqual(parseJson('[18446744073709551615, 5, 0.5, "A", null]'), [
    18446744073709551615n,
    5,
    0.5,
    'A',
    null,
  ])
})
