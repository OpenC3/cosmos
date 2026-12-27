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
// did nothing shows as the control going back. Choosing another target drops a change,
// which was meant for the last one.
export function useDraft(reported, target) {
  const draft = ref(null)
  const waiting = ref(false)
  let timer = null

  function clear() {
    clearTimeout(timer)
    waiting.value = false
    draft.value = null
  }
  watch(reported, () => {
    if (waiting.value) clear()
  })
  watch(target, clear)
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
      clearTimeout(timer)
      timer = setTimeout(clear, WAIT_MS)
    },
  }
}
