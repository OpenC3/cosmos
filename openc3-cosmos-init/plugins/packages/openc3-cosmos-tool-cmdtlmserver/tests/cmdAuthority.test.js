/* Copyright 2026 OpenC3, Inc. All Rights Reserved. See LICENSE.md. */

import assert from 'node:assert/strict'
import { test } from 'node:test'

import { runCmdAuthRequest } from '../src/tools/CmdTlmServer/cmdAuthority.js'

function deferred() {
  let resolve, reject
  const promise = new Promise((res, rej) => {
    resolve = res
    reject = rej
  })
  return { promise, resolve, reject }
}

test('stays pending until the request settles', async () => {
  const state = { pendingAction: null }
  const response = deferred()
  const result = runCmdAuthRequest(
    state,
    'release-all',
    () => response.promise,
    () => assert.fail('onError should not be called'),
  )
  assert.equal(state.pendingAction, 'release-all')
  response.resolve({ status: 200 })
  assert.equal(await result, true)
  assert.equal(state.pendingAction, null)
})

test('reports a rejected request instead of throwing', async () => {
  const state = { pendingAction: null }
  const error = new Error('HTTP 500')
  const errors = []
  const result = await runCmdAuthRequest(
    state,
    'take-all',
    () => Promise.reject(error),
    (e) => errors.push(e),
  )
  assert.equal(result, false)
  assert.deepEqual(errors, [error])
  assert.equal(state.pendingAction, null)
})

test('skips a request while another is pending', async () => {
  const state = { pendingAction: null }
  const first = deferred()
  let secondCalled = false
  const firstResult = runCmdAuthRequest(
    state,
    'take-all',
    () => first.promise,
    () => {},
  )
  const secondResult = await runCmdAuthRequest(
    state,
    'release-all',
    () => {
      secondCalled = true
      return Promise.resolve()
    },
    () => {},
  )
  assert.equal(secondResult, false)
  assert.equal(secondCalled, false)
  assert.equal(state.pendingAction, 'take-all')
  first.resolve()
  assert.equal(await firstResult, true)
  assert.equal(state.pendingAction, null)
})
