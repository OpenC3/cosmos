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

vi.mock('@openc3/js-common/services', () => ({ Api: { post: vi.fn() } }))

import { Api } from '@openc3/js-common/services'
import { randomId, useScriptLock } from '../useScriptLock'

const SCRIPT = 'INST/procedures/collect.rb'
const OTHER = 'INST/procedures/other.rb'

// A promise the test resolves or rejects by hand, like a slow API call
function deferred() {
  let resolve, reject
  const promise = new Promise((res, rej) => {
    resolve = res
    reject = rej
  })
  return { promise, resolve, reject }
}

function conflict(lockedBy) {
  return { response: { status: 409, data: { locked_by: lockedBy } } }
}

function lockCalls() {
  return Api.post.mock.calls.filter(([url]) => url.endsWith('/lock'))
}

function unlockCalls() {
  return Api.post.mock.calls.filter(([url]) => url.endsWith('/unlock'))
}

describe('useScriptLock', () => {
  let lock

  beforeEach(() => {
    Api.post.mockReset()
    Api.post.mockResolvedValue({ status: 200 })
    lock = useScriptLock()
  })

  afterEach(() => {
    vi.unstubAllGlobals()
  })

  it('takes the lock with its lock id', async () => {
    expect(await lock.acquireLock(SCRIPT)).toBe(true)
    expect(lock.heldLock.value).toBe(SCRIPT)
    expect(lock.lockedBy.value).toBe(null)
    expect(Api.post).toHaveBeenCalledWith(
      `/script-api/scripts/${SCRIPT}/lock`,
      expect.objectContaining({
        data: { lock_id: lock.lockId, force: false },
      }),
    )
  })

  it('gives each tab its own lock id', () => {
    expect(useScriptLock().lockId).not.toBe(lock.lockId)
  })

  it('makes a lock id without a secure context', () => {
    // crypto.randomUUID is missing over plain HTTP to a hostname
    const realCrypto = globalThis.crypto
    vi.stubGlobal('crypto', {
      getRandomValues: (bytes) => realCrypto.getRandomValues(bytes),
    })
    const id = randomId()
    // The script runner API's LOCK_ID_REGEX
    expect(id).toMatch(/^[A-Za-z0-9-]{1,64}$/)
    expect(randomId()).not.toBe(id)
    expect(() => useScriptLock()).not.toThrow()
  })

  it('reports who holds the lock when someone else has it', async () => {
    Api.post.mockRejectedValueOnce(conflict('operator'))
    expect(await lock.acquireLock(SCRIPT)).toBe(false)
    expect(lock.lockedBy.value).toBe('operator')
    expect(lock.heldLock.value).toBe(null)
  })

  it('forgets a lock that was forced away from it', async () => {
    await lock.acquireLock(SCRIPT)
    Api.post.mockRejectedValueOnce(conflict('operator'))
    expect(await lock.acquireLock(SCRIPT)).toBe(false)
    expect(lock.heldLock.value).toBe(null)
    // Nothing to release: the lock is someone else's now
    lock.releaseLock()
    expect(unlockCalls()).toHaveLength(0)
  })

  it('does not block saving or running when the lock request fails', async () => {
    const error = vi.spyOn(console, 'error').mockImplementation(() => {})
    Api.post.mockRejectedValueOnce({ response: { status: 500 } })
    expect(await lock.acquireLock(SCRIPT)).toBe(true)
    expect(lock.lockedBy.value).toBe(null)
    error.mockRestore()
  })

  it('sends one request for edits made while the lock is being taken', async () => {
    const request = deferred()
    Api.post.mockReturnValueOnce(request.promise)
    const first = lock.acquireLock(SCRIPT)
    const second = lock.acquireLock(SCRIPT)
    request.resolve({ status: 200 })
    expect(await first).toBe(true)
    expect(await second).toBe(true)
    expect(lockCalls()).toHaveLength(1)
  })

  it('forces the lock from its holder', async () => {
    expect(await lock.acquireLock(SCRIPT, { force: true })).toBe(true)
    expect(Api.post).toHaveBeenCalledWith(
      `/script-api/scripts/${SCRIPT}/lock`,
      expect.objectContaining({ data: { lock_id: lock.lockId, force: true } }),
    )
    expect(lock.heldLock.value).toBe(SCRIPT)
  })

  it('clears the holder once it has the lock', async () => {
    lock.lockedBy.value = 'operator'
    await lock.acquireLock(SCRIPT, { force: true })
    expect(lock.lockedBy.value).toBe(null)
  })

  it('releases its lock with its lock id', async () => {
    await lock.acquireLock(SCRIPT)
    lock.releaseLock()
    expect(lock.heldLock.value).toBe(null)
    expect(Api.post).toHaveBeenLastCalledWith(
      `/script-api/scripts/${SCRIPT}/unlock`,
      { data: { lock_id: lock.lockId } },
    )
  })

  it('does not release a lock it never took', () => {
    // Only opening a script must not lead to an unlock, which used to release
    // the lock another tab of the same user held
    lock.releaseLock()
    lock.lockFileChanged(OTHER)
    expect(Api.post).not.toHaveBeenCalled()
  })

  it('releases the lock on the old script when taking another', async () => {
    await lock.acquireLock(SCRIPT)
    await lock.acquireLock(OTHER)
    expect(unlockCalls().map(([url]) => url)).toEqual([
      `/script-api/scripts/${SCRIPT}/unlock`,
    ])
    expect(lock.heldLock.value).toBe(OTHER)
  })

  it('releases the lock when the open script changes', async () => {
    await lock.acquireLock(SCRIPT)
    lock.lockFileChanged(SCRIPT)
    expect(unlockCalls()).toHaveLength(0)
    lock.lockFileChanged(OTHER)
    expect(unlockCalls()).toHaveLength(1)
    expect(lock.heldLock.value).toBe(null)
  })

  it('gives back a lock granted after its script closed', async () => {
    const request = deferred()
    Api.post.mockReturnValueOnce(request.promise)
    const result = lock.acquireLock(SCRIPT)
    lock.lockFileChanged(OTHER)
    request.resolve({ status: 200 })
    await result
    expect(lock.heldLock.value).toBe(null)
    expect(unlockCalls().map(([url]) => url)).toEqual([
      `/script-api/scripts/${SCRIPT}/unlock`,
    ])
  })

  it('keeps a lock granted after its script was closed and reopened', async () => {
    const first = deferred()
    const second = deferred()
    Api.post.mockReturnValueOnce(first.promise)
    Api.post.mockReturnValueOnce(second.promise)
    const firstResult = lock.acquireLock(SCRIPT)
    lock.releaseLock()
    const secondResult = lock.acquireLock(SCRIPT)
    first.resolve({ status: 200 })
    await firstResult
    // Releasing here would drop the lock the second request is taking
    expect(unlockCalls()).toHaveLength(0)
    second.resolve({ status: 200 })
    expect(await secondResult).toBe(true)
    expect(lock.heldLock.value).toBe(SCRIPT)
  })

  it('does not report a conflict for a script that has closed', async () => {
    const request = deferred()
    Api.post.mockReturnValueOnce(request.promise)
    const result = lock.acquireLock(SCRIPT)
    lock.lockFileChanged(OTHER)
    request.reject(conflict('operator'))
    expect(await result).toBe(false)
    expect(lock.lockedBy.value).toBe(null)
  })

  it('releases a lock taken to run the script when the run completes', async () => {
    await lock.acquireLock(SCRIPT, { forRun: true })
    // saveFile checks the lock again before the run starts
    await lock.acquireLock(SCRIPT, { forRun: true })
    lock.releaseRunLock()
    expect(lock.heldLock.value).toBe(null)
    expect(unlockCalls()).toHaveLength(1)
  })

  it('keeps the lock after a run when it was taken by editing', async () => {
    await lock.acquireLock(SCRIPT)
    await lock.acquireLock(SCRIPT, { forRun: true })
    lock.releaseRunLock()
    expect(lock.heldLock.value).toBe(SCRIPT)
    expect(unlockCalls()).toHaveLength(0)
  })

  it('sends the contents it has open when taking the lock', async () => {
    await lock.acquireLock(SCRIPT, { contents: 'puts 1' })
    expect(Api.post).toHaveBeenCalledWith(
      `/script-api/scripts/${SCRIPT}/lock`,
      expect.objectContaining({
        data: { lock_id: lock.lockId, force: false, contents: 'puts 1' },
      }),
    )
  })

  it('returns contents someone saved after the script was opened', async () => {
    Api.post.mockResolvedValueOnce({
      status: 200,
      data: { contents: 'v2', breakpoints: [3] },
    })
    expect(await lock.acquireLock(SCRIPT, { contents: 'v1' })).toBe(true)
    expect(lock.takeSavedContents(SCRIPT)).toEqual({
      contents: 'v2',
      breakpoints: [3],
    })
    // Only once, so the user isn't asked again
    expect(lock.takeSavedContents(SCRIPT)).toBe(null)
  })

  it('returns no saved contents when they match the open script', async () => {
    Api.post.mockResolvedValueOnce({ status: 200, data: '' })
    await lock.acquireLock(SCRIPT, { contents: 'v1' })
    expect(lock.takeSavedContents(SCRIPT)).toBe(null)
  })

  it('forgets saved contents when the script closes', async () => {
    Api.post.mockResolvedValueOnce({ status: 200, data: { contents: 'v2' } })
    await lock.acquireLock(SCRIPT, { contents: 'v1' })
    lock.releaseLock()
    expect(lock.takeSavedContents(SCRIPT)).toBe(null)
  })

  it('takes a Save As destination lock without changing the open script', async () => {
    await lock.acquireLock(SCRIPT)
    expect(await lock.tryLock(OTHER)).toBe(true)
    expect(Api.post).toHaveBeenLastCalledWith(
      `/script-api/scripts/${OTHER}/lock`,
      expect.objectContaining({ data: { lock_id: lock.lockId } }),
    )
    // Still holds the open script until it changes to the destination
    expect(lock.heldLock.value).toBe(SCRIPT)
    expect(unlockCalls()).toHaveLength(0)
  })

  it('reports who holds a Save As destination and keeps the open script', async () => {
    await lock.acquireLock(SCRIPT)
    Api.post.mockRejectedValueOnce(conflict('operator'))
    expect(await lock.tryLock(OTHER)).toBe('operator')
    // A conflict on the destination doesn't make the open script read-only
    expect(lock.lockedBy.value).toBe(null)
    expect(lock.heldLock.value).toBe(SCRIPT)
    expect(unlockCalls()).toHaveLength(0)
  })

  it('gives back a Save As destination lock it did not keep', async () => {
    await lock.tryLock(OTHER)
    lock.releaseTryLock(OTHER)
    expect(unlockCalls()).toEqual([
      [
        `/script-api/scripts/${OTHER}/unlock`,
        { data: { lock_id: lock.lockId } },
      ],
    ])
  })

  it('keeps a Save As destination lock once the script is saved there', async () => {
    await lock.tryLock(OTHER)
    await lock.acquireLock(OTHER)
    lock.releaseTryLock(OTHER)
    expect(lock.heldLock.value).toBe(OTHER)
    expect(unlockCalls()).toHaveLength(0)
  })

  describe('lock changes pushed by the server', () => {
    const locked = (lockId, lockedBy = 'operator') => ({
      type: 'lock',
      filename: SCRIPT,
      scope: 'DEFAULT',
      locked_by: lockedBy,
      lock_id: lockId,
    })
    const unlocked = { type: 'unlock', filename: SCRIPT, scope: 'DEFAULT' }

    it('shows who took the lock on the open script', () => {
      expect(lock.lockChanged(locked('tab-2'), SCRIPT)).toBe(false)
      expect(lock.lockedBy.value).toBe('operator')
    })

    it('shows when the lock on the open script is released', () => {
      lock.lockedBy.value = 'operator'
      expect(lock.lockChanged(unlocked, SCRIPT)).toBe(false)
      expect(lock.lockedBy.value).toBe(null)
    })

    it('ignores changes to other scripts', async () => {
      expect(lock.lockChanged(locked('tab-2'), OTHER)).toBe(false)
      expect(lock.lockedBy.value).toBe(null)
      // even when it holds a lock on the script it has open
      await lock.acquireLock(OTHER)
      expect(lock.lockChanged(locked('tab-2'), OTHER)).toBe(false)
      expect(lock.lockChanged(unlocked, OTHER)).toBe(false)
      expect(lock.heldLock.value).toBe(OTHER)
    })

    it('ignores script start and complete messages', async () => {
      const start = { type: 'start', filename: SCRIPT, active_scripts: 1 }
      expect(lock.lockChanged(start, SCRIPT)).toBe(false)
      expect(lock.lockedBy.value).toBe(null)
      // Starting the script it holds the lock on doesn't make it check
      await lock.acquireLock(SCRIPT)
      expect(lock.lockChanged(start, SCRIPT)).toBe(false)
      const complete = { ...start, type: 'complete', active_scripts: 0 }
      expect(lock.lockChanged(complete, SCRIPT)).toBe(false)
    })

    it('ignores its own lock', async () => {
      await lock.acquireLock(SCRIPT)
      expect(lock.lockChanged(locked(lock.lockId), SCRIPT)).toBe(false)
      expect(lock.heldLock.value).toBe(SCRIPT)
      expect(lock.lockedBy.value).toBe(null)
    })

    it('asks to check a lock it holds when someone else takes it', async () => {
      // Force Unlock in another tab. The tab doesn't give up the lock on the
      // event alone, since it could be older than the tab's own lock.
      await lock.acquireLock(SCRIPT)
      expect(lock.lockChanged(locked('tab-2'), SCRIPT)).toBe(true)
      expect(lock.heldLock.value).toBe(SCRIPT)
      expect(lock.lockChanged(unlocked, SCRIPT)).toBe(true)
    })

    it('leaves a lock request in flight to settle it', () => {
      Api.post.mockReturnValueOnce(deferred().promise)
      lock.acquireLock(SCRIPT)
      expect(lock.lockChanged(locked('tab-2'), SCRIPT)).toBe(false)
      expect(lock.lockedBy.value).toBe(null)
    })
  })

  it('releases with a keepalive request when the page unloads', async () => {
    const fetch = vi.fn().mockResolvedValue({})
    vi.stubGlobal('fetch', fetch)
    vi.stubGlobal('window', { openc3Scope: 'DEFAULT' })
    vi.stubGlobal('localStorage', { openc3Token: 'token' })
    await lock.acquireLock(SCRIPT)
    lock.releaseLock({ keepalive: true })
    expect(unlockCalls()).toHaveLength(0)
    expect(fetch).toHaveBeenCalledWith(
      `/script-api/scripts/${SCRIPT}/unlock?scope=DEFAULT`,
      expect.objectContaining({
        method: 'POST',
        keepalive: true,
        body: JSON.stringify({ lock_id: lock.lockId }),
      }),
    )
    expect(fetch.mock.calls[0][1].headers.Authorization).toBe('token')
  })

  describe('when the page unloads during an unlock', () => {
    let fetch

    beforeEach(() => {
      fetch = vi.fn().mockResolvedValue({})
      vi.stubGlobal('fetch', fetch)
      vi.stubGlobal('window', { openc3Scope: 'DEFAULT' })
      vi.stubGlobal('localStorage', { openc3Token: 'token' })
    })

    function keepaliveUnlocks() {
      return fetch.mock.calls.map(([url]) => url)
    }

    it('sends the unlock again with keepalive', async () => {
      await lock.acquireLock(SCRIPT, { forRun: true })
      Api.post.mockReturnValueOnce(deferred().promise)
      lock.releaseRunLock()
      lock.releaseLock({ keepalive: true })
      expect(keepaliveUnlocks()).toEqual([
        `/script-api/scripts/${SCRIPT}/unlock?scope=DEFAULT`,
      ])
    })

    it('also releases the lock it holds on another script', async () => {
      await lock.acquireLock(SCRIPT)
      Api.post.mockReturnValueOnce(deferred().promise)
      await lock.acquireLock(OTHER)
      lock.releaseLock({ keepalive: true })
      expect(keepaliveUnlocks().sort()).toEqual(
        [
          `/script-api/scripts/${SCRIPT}/unlock?scope=DEFAULT`,
          `/script-api/scripts/${OTHER}/unlock?scope=DEFAULT`,
        ].sort(),
      )
    })

    it('sends one unlock for a script locked again during its unlock', async () => {
      await lock.acquireLock(SCRIPT)
      Api.post.mockReturnValueOnce(deferred().promise)
      lock.releaseLock()
      await lock.acquireLock(SCRIPT)
      lock.releaseLock({ keepalive: true })
      expect(keepaliveUnlocks()).toHaveLength(1)
    })

    it('does not send an unlock again once it finished', async () => {
      await lock.acquireLock(SCRIPT)
      const unlock = deferred()
      Api.post.mockReturnValueOnce(unlock.promise)
      lock.releaseLock()
      unlock.resolve({ status: 200 })
      await vi.waitFor(() => {
        fetch.mockClear()
        lock.releaseLock({ keepalive: true })
        expect(fetch).not.toHaveBeenCalled()
      })
    })
  })
})
