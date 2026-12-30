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

// A random hex id, such as this tab's lock id. crypto.randomUUID only exists
// in secure contexts (HTTPS or localhost), and COSMOS is often reached over
// plain HTTP by hostname, so fall back to getRandomValues, which works
// anywhere.
export function randomId() {
  if (typeof crypto.randomUUID === 'function') {
    return crypto.randomUUID()
  }
  const bytes = crypto.getRandomValues(new Uint8Array(16))
  return Array.from(bytes, (byte) => byte.toString(16).padStart(2, '0')).join(
    '',
  )
}

// Script Runner takes a script's lock when the user edits or runs it, not when
// they open it, so anyone can read a script without locking out the people
// editing it. Each Script Runner (browser tab) has its own lock id. COSMOS
// Core users all share one username and anyone can have a script open in
// several tabs, so the server uses the lock id to tell which tab holds the
// lock, and only that tab can release it.
export function useScriptLock() {
  const lockId = randomId()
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
  // Saved contents (and their breakpoints) that differ from what this tab had
  // open when it took the lock, until takeSavedContents returns them
  let savedContents = null
  // Unlock requests in flight. Leaving the page cancels them, which would
  // leave the script locked, so releaseLock sends them again with keepalive.
  const unlocking = new Set()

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
      const request = { filename }
      unlocking.add(request)
      Api.post(url, { data: { lock_id: lockId } })
        .catch(console.error)
        .finally(() => unlocking.delete(request))
    }
  }

  // Releases the lock this tab holds or is taking, if any. Pass keepalive
  // when the page is unloading.
  function releaseLock({ keepalive = false } = {}) {
    generation++
    pending = null
    heldForRun = false
    savedContents = null
    const filename = heldLock.value
    heldLock.value = null
    const filenames = new Set(filename ? [filename] : [])
    if (keepalive) {
      unlocking.forEach((request) => filenames.add(request.filename))
    }
    filenames.forEach((name) => postUnlock(name, keepalive))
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

  // Asks the server for the lock on filename. Resolves { holder } naming
  // who holds it when someone else does, otherwise { saved } with the saved
  // contents and breakpoints when the contents differ from those sent, or
  // null. A request
  // that fails for any other reason counts as taking the lock: the lock is
  // advisory and shouldn't stop anyone saving or running when the API errors.
  function requestLock(filename, data) {
    return Api.post(`/script-api/scripts/${filename}/lock`, {
      data: { lock_id: lockId, ...data },
      headers: {
        Accept: 'application/json',
        'Content-Type': 'application/json',
        // A conflict is shown as the "is editing this script" toast
        'Ignore-Errors': '409',
      },
    })
      .then((response) => {
        const contents = response?.data?.contents
        if (typeof contents !== 'string') {
          return { saved: null }
        }
        const breakpoints = response.data.breakpoints
        return {
          saved: {
            contents,
            breakpoints: Array.isArray(breakpoints) ? breakpoints : [],
          },
        }
      })
      .catch((error) => {
        if (error?.response?.status === 409) {
          return { holder: error.response.data?.locked_by || 'Another user' }
        }
        console.error(error)
        return { saved: null }
      })
  }

  // Takes the lock on filename, releasing any other lock this tab holds.
  // Resolves false only when someone else holds the lock, and sets lockedBy
  // to them. force takes the lock from them instead (Force Unlock). Pass the
  // contents this tab has open to find out if someone saved the script since
  // it opened them: takeSavedContents then returns the saved contents.
  function acquireLock(
    filename,
    { force = false, forRun = false, contents = undefined } = {},
  ) {
    if (heldLock.value && heldLock.value !== filename) {
      releaseLock()
    }
    if (!force && pending?.filename === filename) {
      return pending.promise
    }
    const requestGeneration = generation
    const data = { force }
    if (typeof contents === 'string') {
      data.contents = contents
    }
    const promise = requestLock(filename, data).then(({ holder, saved }) => {
      if (pending?.promise === promise) {
        pending = null
      }
      if (requestGeneration !== generation) {
        // The script closed while we waited. Give back the lock unless the
        // script was reopened and is being locked again.
        if (
          !holder &&
          heldLock.value !== filename &&
          pending?.filename !== filename
        ) {
          postUnlock(filename)
        }
        return !holder
      }
      if (!holder) {
        if (heldLock.value !== filename) {
          heldForRun = forRun
        }
        heldLock.value = filename
        lockedBy.value = null
        savedContents = saved === null ? null : { filename, ...saved }
        return true
      }
      // Someone else holds it, maybe after a Force Unlock took it from us
      if (heldLock.value === filename) {
        heldLock.value = null
        heldForRun = false
      }
      lockedBy.value = holder
      return false
    })
    pending = { filename, promise }
    return promise
  }

  // Returns { contents, breakpoints } saved for filename that the last
  // acquireLock found differ from the contents this tab has open, or null.
  // Returns them once.
  function takeSavedContents(filename) {
    const saved = savedContents
    savedContents = null
    if (saved?.filename !== filename) {
      return null
    }
    return { contents: saved.contents, breakpoints: saved.breakpoints }
  }

  // Takes the lock on filename for Save As without touching the lock state of
  // the script that's open, so a destination someone else is editing leaves
  // the open script as it was. Resolves true, or the name of whoever holds the
  // lock. Once the open script changes to filename, acquireLock takes the
  // same lock again and this tab holds it. Otherwise give it back with
  // releaseTryLock.
  function tryLock(filename) {
    return requestLock(filename, {}).then(({ holder }) => holder || true)
  }

  // Gives back a lock tryLock took, unless this tab has since taken it with
  // acquireLock. The server only releases it if this tab holds it, so this
  // is safe to call even if tryLock didn't get it.
  function releaseTryLock(filename) {
    if (heldLock.value !== filename && pending?.filename !== filename) {
      postUnlock(filename)
    }
  }

  // Applies a lock change the server pushed (a 'lock' or 'unlock' message on
  // AllScriptsChannel) to filename, the open script. A change to any other
  // script is ignored. Shows who holds the lock now, or that no one does.
  // Returns true when this tab holds the lock and should check with the
  // server that it still does: a pushed change can arrive late or out of
  // order with this tab's own lock requests, so it isn't trusted to take a
  // lock away by itself.
  function lockChanged(event, filename) {
    if (event?.type !== 'lock' && event?.type !== 'unlock') {
      return false
    }
    if (event.filename !== filename) {
      return false
    }
    // Our own lock, or a lock request in flight whose answer will settle it
    if (event.type === 'lock' && event.lock_id === lockId) {
      return false
    }
    if (pending?.filename === filename) {
      return false
    }
    if (heldLock.value === filename) {
      return true
    }
    if (event.type === 'lock') {
      lockedBy.value = event.locked_by || 'Another user'
    } else if (event.type === 'unlock') {
      lockedBy.value = null
    }
    return false
  }

  return {
    lockId,
    lockChanged,
    lockedBy,
    heldLock,
    acquireLock,
    takeSavedContents,
    tryLock,
    releaseTryLock,
    releaseLock,
    releaseRunLock,
    lockFileChanged,
  }
}
