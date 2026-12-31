/*
# Copyright 2026 OpenC3, Inc.
# All Rights Reserved.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
# See LICENSE.md for more details.

# This file may also be used under the terms of a commercial license
# if purchased from OpenC3, Inc.
*/

import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'

// Each get_limits_set() call waits until the test resolves it
const pending = []
let callbacks = null

vi.mock('@openc3/js-common/services', () => ({
  OpenC3Api: class {
    get_limits_set() {
      return new Promise((resolve) => pending.push(resolve))
    }
  },
  Cable: class {
    createSubscription(_channel, _scope, subscriptionCallbacks) {
      callbacks = subscriptionCallbacks
      return Promise.resolve({ unsubscribe() {} })
    }
    disconnect() {}
  },
}))

function limitsSetMessage(set) {
  return { event: JSON.stringify({ type: 'LIMITS_SET', set }) }
}

describe('useCurrentLimitsSet', () => {
  let release = null

  beforeEach(() => {
    globalThis.window = { openc3Scope: 'DEFAULT' }
    pending.length = 0
  })

  afterEach(() => {
    release?.()
  })

  it('applies the limits set from the refresh', async () => {
    const { useCurrentLimitsSet } = await import('../useCurrentLimitsSet.js')
    const limits = useCurrentLimitsSet()
    release = limits.release
    pending.forEach((resolve) => resolve('TVAC'))
    await vi.waitFor(() => expect(limits.currentLimitsSet.value).toBe('TVAC'))
  })

  it("doesn't let a refresh sent before a LIMITS_SET event overwrite it", async () => {
    const { useCurrentLimitsSet } = await import('../useCurrentLimitsSet.js')
    const limits = useCurrentLimitsSet()
    release = limits.release
    // The server read the set before it changed to SAFE but answers after the event
    callbacks.received([limitsSetMessage('SAFE')])
    pending.forEach((resolve) => resolve('DEFAULT'))
    await Promise.resolve()
    await Promise.resolve()
    expect(limits.currentLimitsSet.value).toBe('SAFE')

    // A refresh sent after the event (e.g. on reconnect) still applies
    callbacks.connected()
    pending.at(-1)('TVAC')
    await vi.waitFor(() => expect(limits.currentLimitsSet.value).toBe('TVAC'))
  })

  it('logs a failed refresh and keeps the last known set', async () => {
    const error = new Error('request failed')
    const consoleError = vi.spyOn(console, 'error').mockImplementation(() => {})
    const { useCurrentLimitsSet } = await import('../useCurrentLimitsSet.js')
    const limits = useCurrentLimitsSet()
    release = limits.release
    callbacks.received([limitsSetMessage('SAFE')])
    pending.forEach((resolve) => resolve(Promise.reject(error)))
    await vi.waitFor(() => expect(consoleError).toHaveBeenCalledWith(error))
    expect(limits.currentLimitsSet.value).toBe('SAFE')
    consoleError.mockRestore()
  })
})
