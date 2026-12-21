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
import fs from 'node:fs'
import { test } from 'node:test'
import {
  RUNTIME,
  RUNTIME_MANIFEST,
  runtimeManifestPlugin,
  runtimePlugin,
} from '../viteRuntimePlugin.mjs'

test('RUNTIME follows vue<major>-vuetify<major>-v<n>', () => {
  assert.match(RUNTIME, /^vue\d+-vuetify\d+-v\d+$/)
})

test('the manifest names the runtime and the js-common version', () => {
  const emitted = []
  runtimeManifestPlugin().generateBundle.call({
    emitFile: (file) => emitted.push(file),
  })
  assert.equal(emitted.length, 1)
  assert.equal(emitted[0].type, 'asset')
  assert.equal(emitted[0].fileName, RUNTIME_MANIFEST)
  const { version } = JSON.parse(fs.readFileSync('package.json', 'utf8'))
  assert.deepEqual(JSON.parse(emitted[0].source), { runtime: RUNTIME, version })
})

test('runtimePlugin defaults to RUNTIME and rejects badly named runtimes', () => {
  assert.equal(runtimePlugin().name, 'openc3-runtime')
  assert.throws(() => runtimePlugin({ runtime: 'vue3-vuetify3' }), /runtime/)
})
