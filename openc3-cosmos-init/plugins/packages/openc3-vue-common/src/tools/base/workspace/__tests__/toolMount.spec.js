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

vi.mock('single-spa', () => ({ mountRootParcel: vi.fn() }))

const { mountTool } = await import('../toolMount')

// Enough of an iframe to load a page into
function createFrame() {
  return Object.assign(new EventTarget(), {
    dataset: {},
    remove: vi.fn(),
    load(url, { toolIsUp }) {
      this.contentWindow = Object.assign(new EventTarget(), {
        location: new URL(url, 'http://localhost'),
      })
      this.contentDocument = {
        querySelector: (selector) =>
          toolIsUp && selector === '[data-tool-pane]' ? {} : null,
      }
      this.dispatchEvent(new Event('load'))
    },
    route(url) {
      this.contentWindow.location = new URL(url, 'http://localhost')
      this.contentWindow.dispatchEvent(new Event('single-spa:routing-event'))
    },
  })
}

describe('a tool built before panes, beside another tool', () => {
  let frame
  let setUrl

  beforeEach(async () => {
    frame = createFrame()
    setUrl = vi.fn()
    vi.stubGlobal('document', { createElement: () => frame })
    const session = {
      key: 1,
      tool: {
        name: 'old',
        title: 'Old',
        load: () => Promise.resolve({ mount: () => Promise.resolve() }),
      },
      toolPane: {
        history: { location: '/tools/old' },
        isTiled: () => true,
        setHeader: vi.fn(),
      },
      setUrl,
    }
    await mountTool(session, { append: vi.fn() }, { onActivate: vi.fn() })
  })

  afterEach(() => {
    vi.unstubAllGlobals()
  })

  it('keeps a login callback out of the URL', () => {
    frame.load('/tools/old#state=abc&code=secret', { toolIsUp: false })
    expect(setUrl).not.toHaveBeenCalled()

    frame.route('/tools/old')
    expect(setUrl.mock.calls).toEqual([['/tools/old']])
  })

  it("follows the tool's URL", () => {
    frame.load('/tools/old/a?x=1#y', { toolIsUp: true })
    frame.route('/tools/old/b')
    expect(setUrl.mock.calls).toEqual([
      ['/tools/old/a?x=1#y'],
      ['/tools/old/b'],
    ])
  })
})
