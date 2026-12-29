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
import { useChange } from '../src/useChange.js'

// In a scope, since there's no component to unmount
function change(context, initial) {
  context.mock.timers.enable({ apis: ['setTimeout'] })
  const state = ref(initial)
  const sending = ref(false)
  const instanceId = ref('PS CH1')
  const scope = effectScope()
  context.after(() => scope.stop())
  const { changing, sent } = scope.run(() =>
    useChange(state, sending, instanceId),
  )
  // `during` is what happens before the command's answer
  async function send(name, during = () => {}) {
    sending.value = true
    await nextTick()
    during()
    await nextTick()
    sending.value = false
    sent(name)
  }
  async function report(value) {
    state.value = value
    await nextTick()
  }
  const { timers } = context.mock
  return { state, instanceId, changing, send, report, timers }
}

test('is changing until the new state is reported', async (context) => {
  const { changing, send, report } = change(context, 'OFF')
  assert.equal(changing.value, false)
  await send('ON')
  assert.equal(changing.value, true)
  await report('UNKNOWN')
  assert.equal(changing.value, true)
  await report('ON')
  assert.equal(changing.value, false)
  // Something else turned it off
  await report('OFF')
  assert.equal(changing.value, false)
})

test("isn't changing when it already has the state", async (context) => {
  const { state, changing, send } = change(context, 'ON')
  await send('ON')
  assert.equal(changing.value, false)
  await send('OFF', () => (state.value = 'OFF'))
  assert.equal(changing.value, false)
  await send('TOGGLE', () => (state.value = 'ON'))
  assert.equal(changing.value, false)
})

test('waits for the other state after a toggle', async (context) => {
  const { changing, send, report } = change(context, 'ON')
  await send('TOGGLE')
  await report('UNKNOWN')
  assert.equal(changing.value, true)
  await report('OFF')
  assert.equal(changing.value, false)
  await report('UNKNOWN')
  await send('TOGGLE')
  assert.equal(changing.value, true)
  await report('OFF')
  assert.equal(changing.value, false)
})

test('can be tried again when nothing happens', async (context) => {
  const { changing, send, timers } = change(context, 'OFF')
  await send('ON')
  timers.tick(4999)
  assert.equal(changing.value, true)
  timers.tick(1)
  assert.equal(changing.value, false)
})

test("doesn't wait for a state which isn't reported", async (context) => {
  const { changing, send } = change(context, null)
  await send('ON')
  assert.equal(changing.value, false)
})

test('is only about the target it was sent to', async (context) => {
  const { instanceId, changing, send } = change(context, 'OFF')
  await send('ON')
  instanceId.value = 'PS CH2'
  await nextTick()
  assert.equal(changing.value, false)
  await send('ON', () => (instanceId.value = 'PS CH3'))
  assert.equal(changing.value, false)
})
