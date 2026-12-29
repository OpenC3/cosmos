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

import { onScopeDispose, ref, watch } from 'vue'

const WAIT_MS = 5000

// Whether a switch is still changing: `changing` is true from when `sent` is called
// with a command until the target reports the new state. If it never does, the wait
// ends, so that a command which did nothing can be sent again. `state` is null when
// the target doesn't report it, and `sending` is from useOntologyCommands.
export function useChange(state, sending, instanceId) {
  const changing = ref(false)
  let start = null
  let command = null
  let timer = null

  function end() {
    clearTimeout(timer)
    changing.value = false
  }
  const isDone = () =>
    command === 'TOGGLE'
      ? state.value !== 'UNKNOWN' && state.value !== start.state
      : state.value === command

  // The new state can be reported before the command's answer arrives
  watch(sending, (now) => {
    if (now) start = { state: state.value, instanceId: instanceId.value }
  })
  watch(state, () => {
    if (changing.value && isDone()) end()
  })
  watch(instanceId, end)
  onScopeDispose(() => clearTimeout(timer))

  return {
    changing,
    sent(name) {
      if (state.value === null || start.instanceId !== instanceId.value) return
      command = name
      clearTimeout(timer)
      changing.value = !isDone()
      if (changing.value) timer = setTimeout(end, WAIT_MS)
    },
  }
}
