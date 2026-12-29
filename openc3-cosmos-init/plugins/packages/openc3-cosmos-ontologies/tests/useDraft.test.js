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
import { effectScope, nextTick, ref } from 'vue'
import { useDraft } from '../src/useDraft.js'

// In a scope, since there's no component to unmount
function draft(context, value) {
  context.mock.timers.enable({ apis: ['setTimeout'] })
  const reported = ref(value)
  const instanceId = ref('PS CH1')
  const scope = effectScope()
  context.after(() => scope.stop())
  return {
    reported,
    instanceId,
    timers: context.mock.timers,
    ...scope.run(() => useDraft(reported, instanceId)),
  }
}

test('keeps a change while the reported value moves', async (context) => {
  const { reported, value, changed, edit } = draft(context, 5)
  assert.equal(value.value, 5)
  edit(7)
  reported.value = 5.1
  await nextTick()
  assert.equal(value.value, 7)
  assert.equal(changed.value, true)
})

test('shows what is reported once the change was sent', async (context) => {
  const { reported, value, changed, edit, sent } = draft(context, 5)
  edit(7)
  sent()
  assert.equal(value.value, 7)
  assert.equal(changed.value, false)
  reported.value = 6.99
  await nextTick()
  assert.equal(value.value, 6.99)
})

test('ignores the report of an earlier change', async (context) => {
  const { reported, value, edit, sent } = draft(context, 5)
  edit(7)
  sent()
  edit(9)
  sent()
  reported.value = 6.99
  await nextTick()
  assert.equal(value.value, 9)
  reported.value = 8.99
  await nextTick()
  assert.equal(value.value, 8.99)
})

test('an earlier report during an edit is not waited for', async (context) => {
  const { reported, value, edit, sent } = draft(context, 5)
  edit(7)
  sent()
  edit(9)
  reported.value = 6.99
  await nextTick()
  sent()
  assert.equal(value.value, 9)
  reported.value = 8.99
  await nextTick()
  assert.equal(value.value, 8.99)
})

test('one report for two changes is enough', async (context) => {
  const { reported, value, edit, sent } = draft(context, 5)
  edit(7)
  sent()
  edit(9)
  sent()
  reported.value = 9
  await nextTick()
  reported.value = 3
  await nextTick()
  assert.equal(value.value, 3)
})

test('goes back when nothing happens', (context) => {
  const { value, edit, sent, timers } = draft(context, 5)
  edit(7)
  sent()
  timers.tick(4999)
  assert.equal(value.value, 7)
  timers.tick(1)
  assert.equal(value.value, 5)
})

test('keeps an edit made while waiting', (context) => {
  const { value, edit, sent, timers } = draft(context, 5)
  edit(7)
  sent()
  edit(8)
  timers.tick(5000)
  assert.equal(value.value, 8)
})

test('drops a change meant for another channel', async (context) => {
  const { instanceId, value, changed, edit } = draft(context, 5)
  edit(7)
  instanceId.value = 'PS CH2'
  await nextTick()
  assert.equal(value.value, 5)
  assert.equal(changed.value, false)
})
