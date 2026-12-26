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
import { prependBasePath } from '../src/utils/routeUtils.js'

// js-common is built once into the runtime and shared by every tool, so it
// can't rely on a tool's compile-time __BASE_URL__ define (none is defined
// here); the tool passes its base path instead
test('prepends the given base path to a route and its children', () => {
  const route = {
    path: '/',
    children: [{ path: 'item' }, { path: '/packet' }],
  }
  prependBasePath(route, '/tools/cmdtlmserver')
  assert.equal(route.path, '/tools/cmdtlmserver/')
  assert.equal(route.children[0].path, '/tools/cmdtlmserver/item')
  assert.equal(route.children[1].path, '/tools/cmdtlmserver/packet')
})

test('leaves the NotFound route alone', () => {
  const route = { path: '/:pathMatch(.*)*', name: 'NotFound' }
  prependBasePath(route, '/tools/cmdtlmserver')
  assert.equal(route.path, '/:pathMatch(.*)*')
})

test('needs a base path', () => {
  assert.throws(() => prependBasePath({ path: '/' }), /base path/)
})
