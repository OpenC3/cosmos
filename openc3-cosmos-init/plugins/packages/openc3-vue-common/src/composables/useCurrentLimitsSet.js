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

// @ts-check
import { getCurrentScope, onScopeDispose, ref } from 'vue'
import { Cable, OpenC3Api } from '@openc3/js-common/services'

// Shared by every user on the page so a screen full of limits bars opens one
// subscription to the limits events rather than one per widget
const currentLimitsSet = ref('DEFAULT')
let users = 0
/** @type {Cable | null} */
let cable = null
let subscription = null
/** @type {OpenC3Api | null} */
let api = null
// Counts LIMITS_SET events so a refresh which was requested before one
// arrived doesn't overwrite it with the set from before the change
let setEvents = 0

function refresh() {
  const requestedAt = setEvents
  api
    ?.get_limits_set()
    .then((limitsSet) => {
      if (users > 0 && requestedAt === setEvents) {
        currentLimitsSet.value = limitsSet
      }
    })
    .catch(console.error)
}

function handleMessages(messages) {
  for (const message of messages) {
    // The stream is mostly LIMITS_CHANGE events so only parse the few that
    // can be a LIMITS_SET (LIMITS_SETTINGS also matches)
    if (!message.event.includes('LIMITS_SET')) {
      continue
    }
    const event = JSON.parse(message.event)
    if (event.type === 'LIMITS_SET') {
      setEvents += 1
      currentLimitsSet.value = event.set
    }
  }
}

function start() {
  api = new OpenC3Api()
  cable = new Cable()
  cable
    .createSubscription('LimitsEventsChannel', window.openc3Scope, {
      // Also runs on a reconnect, which catches a change made while disconnected
      connected: refresh,
      received: handleMessages,
    })
    .then((created) => {
      if (users > 0) {
        subscription = created
      } else {
        // Everyone released it before the subscribe finished
        created.unsubscribe()
      }
    })
    .catch(console.error)
  refresh()
}

function stop() {
  subscription?.unsubscribe()
  subscription = null
  cable?.disconnect()
  cable = null
  api = null
}

/**
 * The current limits set, kept up to date from the limits events stream.
 * Call release() when done, e.g. in unmounted. It is called automatically
 * when used in setup().
 *
 * @returns {{ currentLimitsSet: import('vue').Ref<string>, release: () => void }}
 */
export function useCurrentLimitsSet() {
  users += 1
  if (users === 1) {
    start()
  }
  let released = false
  const release = () => {
    if (released) {
      return
    }
    released = true
    users -= 1
    if (users === 0) {
      stop()
    }
  }
  if (getCurrentScope()) {
    onScopeDispose(release)
  }
  return { currentLimitsSet, release }
}
