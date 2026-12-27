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
import { glideTime } from '../src/glide.js'
import { setSdk } from '../src/panelSdk.js'

test('a movement ends before the next update, and never takes long', () => {
  setSdk({ option: (panel, name) => panel[name] })
  assert.equal(glideTime({ POLLING_PERIOD: 0.02 }), '0.016s')
  assert.equal(glideTime({ POLLING_PERIOD: 0.1 }), '0.080s')
  assert.equal(glideTime({ POLLING_PERIOD: 5 }), '0.080s')
})
