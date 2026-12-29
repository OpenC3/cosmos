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

import { computed, onScopeDispose, ref, watch } from 'vue'

const WAIT_MS = 5000

// A control which shows what the target reports, except while someone is changing it
// and until the target reports the change. Returns `value` for the control, `edit`
// for its input events, and `sent` for when the command went out. A command which
// did nothing shows as the control going back. A change is dropped when `instanceId`
// changes, as it was meant for the last target, or the last channel of the same one.
export function useDraft(reported, instanceId) {
  const draft = ref(null)
  const waiting = ref(false)
  // Changes sent and not reported yet
  let unreported = 0
  let timer = null

  function clear() {
    clearTimeout(timer)
    waiting.value = false
    draft.value = null
    unreported = 0
  }
  watch(reported, (value) => {
    if (unreported > 0) unreported -= 1
    // Not for the report of an earlier change, or the control would jump back to it
    if (waiting.value && (!unreported || value === draft.value)) clear()
  })
  watch(instanceId, clear)
  onScopeDispose(() => clearTimeout(timer))

  return {
    value: computed(() => draft.value ?? reported.value),
    changed: computed(() => draft.value !== null && !waiting.value),
    clear,
    edit(value) {
      clearTimeout(timer)
      waiting.value = false
      draft.value = value
    },
    sent() {
      // Nothing to go back to when it isn't reported
      if (reported.value === null) return
      waiting.value = true
      unreported += 1
      clearTimeout(timer)
      timer = setTimeout(clear, WAIT_MS)
    },
  }
}
