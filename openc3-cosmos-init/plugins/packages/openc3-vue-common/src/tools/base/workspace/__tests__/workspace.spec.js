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

import { beforeEach, describe, expect, it, vi } from 'vitest'
import { createWorkspace } from '../workspace'

const TOOLS = ['a', 'b', 'c'].map((name) => ({
  prefix: `/tools/${name}`,
  title: name.toUpperCase(),
}))

// The browser's URL and session history
function createBrowser(url) {
  const entries = [url]
  let index = 0
  return {
    get url() {
      return entries[index]
    },
    push(next) {
      entries.splice(++index, Infinity, next)
    },
    replace(next) {
      entries[index] = next
    },
    back: () => index--,
    get length() {
      return entries.length
    },
  }
}

describe('workspace', () => {
  let browser
  let workspace

  function start(url, options) {
    browser = createBrowser(url)
    workspace = createWorkspace(browser)
    workspace.start(TOOLS, options)
  }
  const open = () => workspace.panes.filter((pane) => !pane.closing.value)
  const shown = () =>
    open().map((pane) => [
      pane.id,
      pane.session.value.tool.title,
      pane.url.value,
    ])
  const pane = (id) => open().find((entry) => entry.id === id)
  const toolPane = (id) => pane(id).session.value.toolPane
  function goBack() {
    browser.back()
    workspace.browserUrlChanged({ traversal: true })
  }
  // What a tool or plugin does with single-spa's navigateToUrl
  function navigate(url) {
    browser.push(url)
    workspace.browserUrlChanged({ traversal: false })
  }

  beforeEach(() => start('/tools/a/x?y=1'))

  it("shows a single tool's URL without changing it", () => {
    expect(shown()).toEqual([[1, 'A', '/tools/a/x?y=1']])
    expect(workspace.tiled.value).toBe(false)
    expect(browser.url).toBe('/tools/a/x?y=1')
    expect(browser.length).toBe(1)
  })

  it('shows nothing for a URL with no tool', () => {
    for (const url of ['/login', '/tools/nope', '/tools/apple']) {
      start(url)
      expect(shown()).toEqual([])
      expect(browser.url).toBe(url)
    }
  })

  it('opens another tool beside the first without restarting it', () => {
    const { session } = pane(1)
    const before = session.value
    workspace.openBeside('/tools/b')
    expect(workspace.describeLayout()).toBe('r(1:50,2:50)')
    expect(workspace.activeId.value).toBe(2)
    expect(session.value).toBe(before)
    expect(browser.url).toBe('/tools/a/x?y=1&panes=r(1:50,2:50)&pane2=/tools/b')
  })

  it('can show the same tool twice', () => {
    workspace.openBeside('/tools/a/z')
    expect(shown()).toEqual([
      [1, 'A', '/tools/a/x?y=1'],
      [2, 'A', '/tools/a/z'],
    ])
  })

  it('restores the layout from the URL', () => {
    start('/tools/a?panes=c(1:30,2:70)&pane2=/tools/b/q')
    expect(shown()).toEqual([
      [1, 'A', '/tools/a'],
      [2, 'B', '/tools/b/q'],
    ])
    expect(workspace.describeLayout()).toBe('c(1:30,2:70)')
    expect(browser.length).toBe(1)
  })

  it("leaves out tools that aren't installed", () => {
    start('/tools/a?panes=r(1:50,2:50)&pane2=/tools/nope')
    expect(shown()).toEqual([[1, 'A', '/tools/a']])
    expect(browser.url).toBe('/tools/a')
    start('/tools/nope?panes=r(1:50,2:50)&pane2=/tools/b')
    expect(shown()).toEqual([[2, 'B', '/tools/b']])
    expect(browser.url).toBe('/tools/b')
  })

  it('shows only the primary tool when tiling is not allowed', () => {
    start('/tools/a?panes=r(1:50,2:50)&pane2=/tools/b', { allowTiling: false })
    expect(shown().map(([, title]) => title)).toEqual(['A'])
    expect(browser.url).toBe('/tools/a')
  })

  it("gives each tool's router its own URL", () => {
    workspace.openBeside('/tools/b')
    expect(toolPane(2).history.location).toBe('/tools/b')
    toolPane(2).history.push('/tools/b/item')
    toolPane(1).history.replace('/tools/a/y')
    expect(browser.url).toBe(
      '/tools/a/y?panes=r(1:50,2:50)&pane2=/tools/b/item',
    )
    expect(toolPane(1).history.location).toBe('/tools/a/y')
  })

  it('goes back within a tool, then to before it was opened', () => {
    workspace.openBeside('/tools/b')
    toolPane(2).history.push('/tools/b/item')
    const listener = vi.fn()
    toolPane(2).history.listen(listener)
    const first = pane(1).session.value
    goBack()
    expect(listener).toHaveBeenCalledWith(
      '/tools/b',
      '/tools/b/item',
      expect.anything(),
    )
    goBack()
    expect(shown()).toEqual([[1, 'A', '/tools/a/x?y=1']])
    expect(pane(1).session.value).toBe(first)
    expect(workspace.tiled.value).toBe(false)
  })

  it('opens nav links in the active pane', () => {
    workspace.openBeside('/tools/b')
    workspace.activate(1)
    workspace.open('/tools/c')
    expect(shown()).toEqual([
      [1, 'C', '/tools/c'],
      [2, 'B', '/tools/b'],
    ])
  })

  it('keeps the layout when a tool navigates to a plain URL', () => {
    workspace.openBeside('/tools/b')
    navigate('/tools/c/1')
    expect(shown()).toEqual([
      [1, 'A', '/tools/a/x?y=1'],
      [2, 'C', '/tools/c/1'],
    ])
    expect(browser.url).toBe(
      '/tools/a/x?y=1&panes=r(1:50,2:50)&pane2=/tools/c/1',
    )
  })

  it('sends a new URL for the open tool to its router', () => {
    const listener = vi.fn()
    toolPane(1).history.listen(listener)
    navigate('/tools/a/other')
    expect(listener).toHaveBeenCalledTimes(1)
    expect(toolPane(1).history.location).toBe('/tools/a/other')
  })

  it('ignores a tool that navigates after it was replaced or closed', () => {
    const { history } = toolPane(1)
    workspace.open('/tools/b')
    history.replace('/tools/a/late')
    expect(browser.url).toBe('/tools/b')
    workspace.openBeside('/tools/c')
    const closed = toolPane(2).history
    workspace.close(2)
    closed.push('/tools/c/late')
    expect(browser.url).toBe('/tools/b')
  })

  it('keeps the other pane running when one closes', () => {
    workspace.openBeside('/tools/b')
    const second = pane(2).session.value
    workspace.activate(1)
    workspace.close(1)
    expect(browser.url).toBe('/tools/b')
    expect(pane(2).session.value).toBe(second)
    expect(workspace.activeId.value).toBe(2)
    // Closing panes stay listed until their tool has unmounted
    expect(workspace.panes).toHaveLength(2)
    workspace.discard(workspace.panes[0])
    expect(workspace.panes).toHaveLength(1)
  })

  it('moves panes without restarting them or adding history', () => {
    workspace.openBeside('/tools/b')
    const sessions = [1, 2].map((id) => pane(id).session.value)
    const { length } = browser
    workspace.move(1, 'right', 2)
    expect(workspace.describeLayout()).toBe('r(2:50,1:50)')
    expect(browser.url).toBe('/tools/b?panes=r(2:50,1:50)&pane1=/tools/a/x?y=1')
    expect([1, 2].map((id) => pane(id).session.value)).toEqual(sessions)
    expect(browser.length).toBe(length)
  })

  it("leaves the browser's path to a tool that routes with it", () => {
    pane(1).session.value.ownsLocation.value = true
    workspace.openBeside('/tools/b')
    workspace.move(1, 'right', 2)
    expect(browser.url).toMatch(/^\/tools\/a\/x\?/)
    navigate('/tools/a/new')
    expect(browser.url).toBe('/tools/a/new?panes=r(2:50,1:50)&pane2=/tools/b')
  })

  it('shows the header a tool sets until the tool changes', () => {
    const header = { title: 'Mine', menus: [] }
    const old = toolPane(1)
    old.setHeader(header)
    expect(pane(1).session.value.header.value).toBe(header)
    workspace.open('/tools/b')
    expect(pane(1).session.value.header.value).toBeNull()
    old.setHeader(header)
    expect(pane(1).session.value.header.value).toBeNull()
  })

  it('tells tools whether they are the one in use', () => {
    expect(toolPane(1).isActive()).toBe(true)
    workspace.openBeside('/tools/b')
    expect(toolPane(1).isActive()).toBe(false)
    expect(toolPane(2).isActive()).toBe(true)
  })
})
