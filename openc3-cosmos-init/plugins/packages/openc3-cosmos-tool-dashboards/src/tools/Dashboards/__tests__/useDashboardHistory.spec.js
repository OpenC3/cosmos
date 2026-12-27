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
import { ref } from 'vue'
import { useDashboardHistory } from '../composables/useDashboardHistory'

let model
let history
const panels = () => model.value.panels.map(({ uid }) => uid)

function add(uid) {
  model.value.panels.push({ uid })
  history.commit()
}
function type(title) {
  model.value.title = title
  history.commit('title')
}

beforeEach(() => {
  vi.useFakeTimers()
  model = ref({ title: '', panels: [] })
  history = useDashboardHistory(model, {
    apply: (snapshot) => (model.value = snapshot),
  })
  history.markSaved()
  history.reset()
})
afterEach(() => {
  vi.useRealTimers()
})

describe('undo', () => {
  it('takes back one panel at a time, however quickly they were added', () => {
    add('a')
    add('b')
    history.undo()
    expect(panels()).toEqual(['a'])
    history.undo()
    expect(panels()).toEqual([])
    expect(history.canUndo.value).toBe(false)
    history.redo()
    history.redo()
    expect(panels()).toEqual(['a', 'b'])
  })

  it('takes back typing as one step until there is a pause', () => {
    for (const title of ['T', 'Te', 'Tem']) {
      type(title)
      vi.advanceTimersByTime(200)
    }
    vi.advanceTimersByTime(1000)
    type('Temp')
    history.undo()
    expect(model.value.title).toBe('Tem')
    history.undo()
    expect(model.value.title).toBe('')
  })

  it('keeps typing apart from other edits', () => {
    type('T')
    add('a')
    type('Te')
    history.undo()
    expect(model.value.title).toBe('T')
    expect(panels()).toEqual(['a'])
    history.undo()
    expect(panels()).toEqual([])
    expect(model.value.title).toBe('T')
  })

  it('starts a new step for an edit after undo', () => {
    type('T')
    history.undo()
    type('A')
    history.undo()
    expect(model.value.title).toBe('')
    expect(history.changed.value).toBe(false)
  })
})
