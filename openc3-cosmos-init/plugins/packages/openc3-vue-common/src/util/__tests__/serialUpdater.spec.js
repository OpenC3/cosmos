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

import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { SerialUpdater } from '../serialUpdater'

// A promise the test resolves or rejects by hand, like a slow API call
function deferred() {
  let resolve, reject
  const promise = new Promise((res, rej) => {
    resolve = res
    reject = rej
  })
  return { promise, resolve, reject }
}

// Lets the updater's promise callbacks run
async function settle(ms = 0) {
  await vi.advanceTimersByTimeAsync(ms)
}

describe('SerialUpdater', () => {
  let calls
  let update
  beforeEach(() => {
    vi.useFakeTimers()
    calls = []
    update = vi.fn((isStale) => {
      const call = { ...deferred(), isStale }
      calls.push(call)
      return call.promise
    })
  })
  afterEach(() => {
    vi.useRealTimers()
  })

  it('never starts an update while one is running', async () => {
    const updater = new SerialUpdater(update)
    // Polled every second while the server takes much longer to answer
    const timer = setInterval(() => void updater.run(), 1000)
    void updater.run()
    await settle(10000)
    expect(update).toHaveBeenCalledTimes(1)
    calls[0].resolve()
    await settle(1000)
    expect(update).toHaveBeenCalledTimes(2)
    clearInterval(timer)
  })

  it('drops calls made while running unless queue is set', async () => {
    const updater = new SerialUpdater(update)
    void updater.run()
    void updater.run()
    calls[0].resolve()
    await settle()
    expect(update).toHaveBeenCalledTimes(1)

    const queued = new SerialUpdater(update, { queue: true })
    void queued.run()
    void queued.run()
    void queued.run()
    calls[1].resolve()
    await settle()
    // The calls made meanwhile run once, after the running update
    expect(update).toHaveBeenCalledTimes(3)
    calls[2].resolve()
    await settle()
    expect(update).toHaveBeenCalledTimes(3)
  })

  it('skips a queued update once canRun says not to', async () => {
    // Like a screen frozen while a poll is running with another queued
    let frozen = false
    const updater = new SerialUpdater(update, {
      queue: true,
      canRun: () => !frozen,
    })
    void updater.run()
    void updater.run()
    frozen = true
    calls[0].resolve()
    await settle()
    expect(update).toHaveBeenCalledTimes(1)
    expect(updater.busy).toBe(false)
    // Nothing starts until canRun allows it again
    void updater.run()
    expect(update).toHaveBeenCalledTimes(1)
    frozen = false
    void updater.run()
    expect(update).toHaveBeenCalledTimes(2)
  })

  it('backs off after failures and recovers after a success', async () => {
    const onError = vi.fn()
    const updater = new SerialUpdater(update, {
      onError,
      backoff: { min: 1000, max: 4000 },
    })
    const timer = setInterval(() => void updater.run(), 100)
    void updater.run()
    calls[0].reject(new Error('timeout'))
    await settle(50)
    expect(onError).toHaveBeenCalledWith(new Error('timeout'))
    // Nothing for a second after the first failure
    await settle(900)
    expect(update).toHaveBeenCalledTimes(1)
    await settle(100)
    expect(update).toHaveBeenCalledTimes(2)
    // Then two seconds
    calls[1].reject(new Error('timeout'))
    await settle(1900)
    expect(update).toHaveBeenCalledTimes(2)
    await settle(200)
    expect(update).toHaveBeenCalledTimes(3)
    // A success resets it
    calls[2].resolve()
    await settle(100)
    expect(update).toHaveBeenCalledTimes(4)
    clearInterval(timer)
  })

  it('caps the backoff at max', async () => {
    const updater = new SerialUpdater(update, {
      backoff: { min: 1000, max: 2000 },
    })
    for (let i = 0; i < 5; i++) {
      void updater.run()
      calls[i].reject(new Error('timeout'))
      // Each failure must be backed off before the next run
      // eslint-disable-next-line no-await-in-loop
      await settle(2000)
    }
    void updater.run()
    expect(update).toHaveBeenCalledTimes(6)
  })

  it('starts right away after reset and marks the old update stale', async () => {
    const onError = vi.fn()
    const updater = new SerialUpdater(update, {
      onError,
      backoff: { min: 1000, max: 1000 },
    })
    void updater.run()
    expect(calls[0].isStale()).toBe(false)
    // The user picks another packet while the first request is still running
    updater.reset()
    expect(calls[0].isStale()).toBe(true)
    void updater.run()
    expect(update).toHaveBeenCalledTimes(2)
    expect(calls[1].isStale()).toBe(false)
    // The old request failing late doesn't back off or report the error
    calls[0].reject(new Error('old'))
    await settle()
    expect(onError).not.toHaveBeenCalled()
    expect(updater.busy).toBe(true)
    calls[1].resolve()
    await settle()
    expect(updater.busy).toBe(false)
    void updater.run()
    expect(update).toHaveBeenCalledTimes(3)
  })

  it('handles an update which throws', async () => {
    const onError = vi.fn()
    const updater = new SerialUpdater(
      () => {
        throw new Error('boom')
      },
      { onError },
    )
    await updater.run()
    expect(onError).toHaveBeenCalledWith(new Error('boom'))
    expect(updater.busy).toBe(false)
  })
})
