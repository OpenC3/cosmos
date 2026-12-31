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

const source = {
  name: '@openc3/vue-common-vuetify3',
  version: '8.0.0',
  private: true,
  dependencies: { vuetify: '3.13.8' },
}

test('an older vue-common is published as a version of @openc3/vue-common', () => {
  assert.deepEqual(publishedPackage(source), {
    name: '@openc3/vue-common',
    version: '8.0.0-vuetify3',
    dependencies: { vuetify: '3.13.8' },
  })
})

test('a COSMOS prerelease keeps its own suffix', () => {
  const { version } = publishedPackage({ ...source, version: '8.0.1-beta0' })
  assert.equal(version, '8.0.1-beta0-vuetify3')
})

test('only a vue-common for an older Vuetify can be packed', () => {
  for (const name of ['@openc3/vue-common', '@openc3/js-common']) {
    assert.throws(() => publishedPackage({ ...source, name }), /vue-common-/)
  }
})
