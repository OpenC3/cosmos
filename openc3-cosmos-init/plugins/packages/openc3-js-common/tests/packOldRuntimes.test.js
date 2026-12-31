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
import { publishedPackage } from '../../../pack_old_runtimes.mjs'

const runtime = 'vue3-vuetify3-v1'
const source = {
  name: '@openc3/vue-common-vuetify3',
  version: '8.0.0',
  private: true,
  dependencies: { vuetify: '3.13.8' },
}

test('an older vue-common is published as a version of @openc3/vue-common', () => {
  assert.deepEqual(publishedPackage(source, runtime), {
    name: '@openc3/vue-common',
    version: '8.0.0-vuetify3-v1',
    dependencies: { vuetify: '3.13.8' },
  })
})

test('a COSMOS prerelease keeps its own suffix', () => {
  const { version } = publishedPackage(
    { ...source, version: '8.0.1-beta0' },
    runtime,
  )
  assert.equal(version, '8.0.1-beta0-vuetify3-v1')
})

test('two runtimes with the same Vuetify get different versions', () => {
  const name = '@openc3/vue-common-vuetify4'
  const version = (r) => publishedPackage({ ...source, name }, r).version
  assert.equal(version('vue3-vuetify4-v1'), '8.0.0-vuetify4-v1')
  assert.equal(version('vue3-vuetify4-v2'), '8.0.0-vuetify4-v2')
})

test('only a vue-common for an older runtime can be packed', () => {
  for (const name of ['@openc3/vue-common', '@openc3/js-common']) {
    assert.throws(
      () => publishedPackage({ ...source, name }, runtime),
      /vue-common-/,
    )
  }
})
