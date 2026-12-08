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

import { ref } from 'vue'
import { Api } from '@openc3/js-common/services'

// Script Runner takes a script's lock when the user edits or runs it, not when
// they open it, so anyone can read a script without locking out the people
// editing it. Each Script Runner (browser tab) has its own lock id. COSMOS
// Core users all share one username and anyone can have a script open in
// several tabs, so the server uses the lock id to tell which tab holds the
// lock, and only that tab can release it.
export function useScriptLock() {
  const lockId = crypto.randomUUID()
  // Who holds the lock on the open script, when it isn't this tab
  const lockedBy = ref(null)
  // The script this tab holds the lock on
  const heldLock = ref(null)
  // Whether the held lock was taken to run the script, so it's released when
  // the run completes. A lock taken by editing is kept until the script closes.
  let heldForRun = false
  // The lock request in flight, so edits don't send one per keystroke
  let pending = null
  // Bumped on every release, so a lock request that finishes afterwards knows
  // its script was closed while it waited
  let generation = 0

  function postUnlock(filename, keepalive = false) {
    const url = `/script-api/scripts/${filename}/unlock`
    if (keepalive) {
      // Api.post refreshes the token before sending, which the page may not
      // outlive. A keepalive fetch finishes even after the page unloads.
      const scope = encodeURIComponent(window.openc3Scope)
      fetch(`${url}?scope=${scope}`, {
        method: 'POST',
        keepalive: true,
        headers: {
          Authorization: localStorage.openc3Token,
          'Content-Type': 'application/json',
          manual: 'true',
        },
        body: JSON.stringify({ lock_id: lockId }),
      }).catch(() => {})
    } else {
      Api.post(url, { data: { lock_id: lockId } }).catch(console.error)
    }
  }

  // Releases the lock this tab holds or is taking, if any. Pass keepalive
  // when the page is unloading.
  function releaseLock({ keepalive = false } = {}) {
    generation++
    pending = null
    heldForRun = false
    const filename = heldLock.value
    heldLock.value = null
    if (filename) {
      postUnlock(filename, keepalive)
    }
  }

  // Releases the lock if it was taken to run the script
  function releaseRunLock() {
    if (heldForRun) {
      releaseLock()
    }
  }

  // Call when the open script changes, to release the lock held or being
  // taken on the script that was open before
  function lockFileChanged(filename) {
    if (
      (heldLock.value && heldLock.value !== filename) ||
      (pending && pending.filename !== filename)
    ) {
      releaseLock()
    }
  }

  // Takes the lock on filename, releasing any other lock this tab holds.
  // Resolves false only when someone else holds the lock, and sets lockedBy
  // to them. force takes the lock from them instead (Force Unlock). A
  // request that fails for any other reason resolves true: the lock is
  // advisory and shouldn't stop anyone saving or running when the API errors.
  function acquireLock(filename, { force = false, forRun = false } = {}) {
    if (heldLock.value && heldLock.value !== filename) {
      releaseLock()
    }
    if (!force && pending?.filename === filename) {
      return pending.promise
    }
    const requestGeneration = generation
    const promise = Api.post(`/script-api/scripts/${filename}/lock`, {
      data: { lock_id: lockId, force },
      headers: {
        Accept: 'application/json',
        'Content-Type': 'application/json',
        // A conflict is shown as the "is editing this script" toast
        'Ignore-Errors': '409',
      },
    })
      .then(() => true)
      .catch((error) => {
        if (error?.response?.status === 409) {
          return error.response.data?.locked_by || 'Another user'
        }
        console.error(error)
        return true
      })
      .then((result) => {
        if (pending?.promise === promise) {
          pending = null
        }
        if (requestGeneration !== generation) {
          // The script closed while we waited. Give back the lock unless the
          // script was reopened and is being locked again.
          if (
            result === true &&
            heldLock.value !== filename &&
            pending?.filename !== filename
          ) {
            postUnlock(filename)
          }
          return result === true
        }
        if (result === true) {
          if (heldLock.value !== filename) {
            heldForRun = forRun
          }
          heldLock.value = filename
          lockedBy.value = null
          return true
        }
        // Someone else holds it, maybe after a Force Unlock took it from us
        if (heldLock.value === filename) {
          heldLock.value = null
          heldForRun = false
        }
        lockedBy.value = result
        return false
      })
    pending = { filename, promise }
    return promise
  }

  return {
    lockId,
    lockedBy,
    heldLock,
    acquireLock,
    releaseLock,
    releaseRunLock,
    lockFileChanged,
  }
}
