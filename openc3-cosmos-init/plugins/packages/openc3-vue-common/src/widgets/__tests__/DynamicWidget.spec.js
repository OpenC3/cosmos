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
import { createRenderer, h } from 'vue'

// Just the real error class: the rest of js-common needs a browser to load
vi.mock(
  '@openc3/js-common/services',
  () => import('../../../../openc3-js-common/src/services/configParser.js'),
)

import DynamicWidget from '../DynamicWidget.vue'

// These tests run in Node, so render to plain objects instead of the DOM
const { createApp } = createRenderer({
  createElement: (tag) => ({ tag, children: [] }),
  createText: (text) => ({ text }),
  createComment: (text) => ({ text }),
  setText: () => {},
  setElementText: () => {},
  patchProp: () => {},
  insert: (child, parent) => {
    child.parent = parent
    parent.children.push(child)
  },
  remove: (child) => {
    const siblings = child.parent.children
    siblings.splice(siblings.indexOf(child), 1)
  },
  parentNode: (node) => node.parent,
  nextSibling: () => null,
})

const LINE = 'NONEXISTENTWIDGET INST HEALTH_STATUS'

// Mount the widget the way the layout widgets do, inside a parent which
// captures errors like Openc3Screen
function mountWidget() {
  const errors = []
  const app = createApp({
    errorCaptured(err) {
      errors.push(err)
      return false
    },
    render: () =>
      h(DynamicWidget, {
        name: 'NonexistentwidgetWidget',
        parameters: ['INST', 'HEALTH_STATUS'],
        settings: [['__SCREEN_ID__', 1]],
        line: LINE,
        'line-number': 5,
      }),
  })
  app.mount({ children: [] })
  return errors
}

describe('DynamicWidget', () => {
  beforeEach(() => {
    vi.stubGlobal('window', { location: { origin: 'http://localhost:2900' } })
    // Nothing is rendered until the import finishes, which Vue warns about
    vi.spyOn(console, 'warn').mockImplementation(() => {})
  })

  afterEach(() => {
    vi.unstubAllGlobals()
    vi.restoreAllMocks()
  })

  it('reports a failed import against the screen definition line', async () => {
    vi.stubGlobal('System', {
      import: vi.fn().mockRejectedValue(new Error('404 Not Found')),
    })
    const errors = mountWidget()
    await vi.waitFor(() => expect(errors).toHaveLength(1))
    expect(errors[0]).toMatchObject({
      message: 'Unknown widget: NonexistentwidgetWidget: Error: 404 Not Found',
      keyword: 'NonexistentwidgetWidget',
      parameters: ['INST', 'HEALTH_STATUS'],
      line: LINE,
      lineNumber: 5,
    })
  })

  it('passes its props on to the imported widget', async () => {
    let received = null
    const widget = {
      props: ['parameters', 'settings', 'line', 'lineNumber'],
      render() {
        received = { ...this.$props }
        return h('div')
      },
    }
    vi.stubGlobal('System', { import: vi.fn().mockResolvedValue(widget) })
    const errors = mountWidget()
    await vi.waitFor(() => expect(received).not.toBeNull())
    expect(received).toEqual({
      parameters: ['INST', 'HEALTH_STATUS'],
      settings: [['__SCREEN_ID__', 1]],
      line: LINE,
      lineNumber: 5,
    })
    expect(System.import).toHaveBeenCalledWith(
      'http://localhost:2900/tools/widgets/NonexistentwidgetWidget/NonexistentwidgetWidget.umd.min.js',
    )
    expect(errors).toEqual([])
  })
})
