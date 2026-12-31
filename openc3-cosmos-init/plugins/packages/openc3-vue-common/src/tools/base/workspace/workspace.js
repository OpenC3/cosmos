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

import { computed, markRaw, shallowReactive, shallowRef, toValue } from 'vue'
import {
  insertPane,
  isSplit,
  movePane,
  paneIds,
  removePane,
  serializeLayout,
} from './layout'
import { createPaneHistory } from './paneHistory'
import { composeWorkspaceUrl, parseWorkspaceUrl, sameUrl } from './workspaceUrl'

const browserLocation = {
  get url() {
    const { pathname, search, hash } = globalThis.location
    return pathname + search + hash
  },
  push: (url) => globalThis.history.pushState(null, '', url),
  replace: (url) =>
    globalThis.history.replaceState(globalThis.history.state, '', url),
}

// The tools on the page: which are open, where each one is, and which one the
// user is working in. It keeps the browser's URL in step, so reloading, going
// back, and sharing a link all bring back the same tools. ToolWorkspace.vue
// draws it.
export function createWorkspace(browser = browserLocation) {
  let tools = []
  let tilingAllowed = true
  // The browser's URL as of the last change this made or responded to
  let currentUrl = null
  let nextKey = 1

  const layout = shallowRef(null)
  const activeId = shallowRef(null)
  // Includes closing panes, until their tool has unmounted
  const panes = shallowReactive([])

  const tiled = computed(() => isSplit(layout.value))
  const openPanes = computed(() => panes.filter((pane) => !pane.closing.value))
  const activePane = computed(() => getPane(activeId.value))
  // A tool built before panes existed that routes with the browser's URL
  // (see toolMount.js) keeps it for as long as it's open
  const primaryId = computed(
    () =>
      openPanes.value.find((pane) => pane.session.value.ownsLocation.value)
        ?.id ?? paneIds(layout.value)[0],
  )

  function getPane(id) {
    return openPanes.value.find((pane) => pane.id === id)
  }

  function findTool(url) {
    const path = url.split(/[?#]/)[0]
    return tools.find(
      ({ prefix }) => path === prefix || path.startsWith(`${prefix}/`),
    )
  }

  function newId() {
    return Math.max(0, ...panes.map((pane) => pane.id)) + 1
  }

  // One run of one tool in a pane. Opening another tool in the pane starts a
  // new session, so the old tool can't change the new one's URL or header
  // while it's unmounting.
  function createSession(pane, tool) {
    const isCurrent = () =>
      pane.session.value === session && !pane.closing.value
    const setUrl = (url, write) => {
      if (!isCurrent()) return
      pane.url.value = url
      write()
    }
    const history = createPaneHistory({
      getUrl: () => pane.url.value,
      push: (url) => setUrl(url, pushUrl),
      replace: (url) => setUrl(url, replaceUrl),
    })
    const header = shallowRef(null)
    const session = markRaw({
      key: nextKey++,
      tool,
      header: computed(() => toValue(header.value)),
      ownsLocation: shallowRef(false),
      // From a tool in an iframe, which can also show the login page
      setUrl: (url) => {
        if (findTool(url) === tool) setUrl(url, replaceUrl)
      },
      navigate: history.notify,
      // What the tool gets, as its toolPane single-spa prop. Plugins are built
      // separately from this, so keep it compatible.
      toolPane: markRaw({
        id: pane.id,
        history,
        // { title, menus, documentTitle }, or a ref of one
        setHeader: (value) => {
          header.value = value
        },
        clearHeader: (value) => {
          if (header.value === value) header.value = null
        },
        isActive: () => !tiled.value || activeId.value === pane.id,
        isTiled: () => tiled.value,
      }),
    })
    return session
  }

  function showInPane(id, url) {
    const tool = findTool(url)
    let pane = getPane(id)
    if (!pane) {
      pane = markRaw({
        id,
        key: nextKey++,
        url: shallowRef(url),
        session: shallowRef(null),
        closing: shallowRef(false),
      })
      pane.session.value = createSession(pane, tool)
      panes.push(pane)
      return
    }
    const from = pane.url.value
    if (sameUrl(url, from)) return
    pane.url.value = url
    if (pane.session.value.tool === tool) {
      pane.session.value.navigate(url, from)
    } else {
      pane.session.value = createSession(pane, tool)
    }
  }

  function setLayout(value) {
    layout.value = value
    const ids = paneIds(value)
    for (const pane of openPanes.value) {
      if (!ids.includes(pane.id)) pane.closing.value = true
    }
    if (!ids.includes(activeId.value)) activeId.value = ids[0] ?? null
  }

  function composeUrl() {
    const urls = Object.fromEntries(
      openPanes.value.map((pane) => [pane.id, pane.url.value]),
    )
    return composeWorkspaceUrl(layout.value, urls, primaryId.value)
  }

  function pushUrl() {
    const url = composeUrl()
    if (sameUrl(url, currentUrl)) return
    currentUrl = url
    browser.push(url)
  }

  function replaceUrl() {
    const url = composeUrl()
    if (sameUrl(url, currentUrl)) return
    currentUrl = url
    browser.replace(url)
  }

  // The pane to show a single tool's URL in: one that has the tool already,
  // so it isn't reloaded, else the active one
  function paneForUrl(url) {
    const tool = findTool(url)
    const candidates = [
      ...openPanes.value.filter((pane) => sameUrl(pane.url.value, url)),
      ...openPanes.value.filter((pane) => pane.session.value.tool === tool),
      activePane.value,
    ]
    return candidates.find(Boolean)?.id ?? newId()
  }

  function showUrl(url) {
    let {
      layout: next,
      urls,
      primaryId: id,
      primaryUrl,
    } = parseWorkspaceUrl(url)
    if (next && tilingAllowed) {
      for (const paneId of paneIds(next)) {
        if (!findTool(urls[paneId])) next = removePane(next, paneId)
      }
    } else if (findTool(primaryUrl)) {
      id = paneForUrl(primaryUrl)
      urls = { [id]: primaryUrl }
      next = { id }
    } else {
      next = null
    }
    for (const paneId of paneIds(next)) showInPane(paneId, urls[paneId])
    setLayout(next)
    // Correct a layout that couldn't be shown as is
    if (next) replaceUrl()
  }

  // Something other than this changed the browser's URL. `traversal` is true
  // for the Back and Forward buttons, which restore a whole layout, and false
  // for code that navigated to a single tool's URL.
  function browserUrlChanged({ traversal }) {
    const url = browser.url
    if (sameUrl(url, currentUrl)) return
    currentUrl = url
    if (traversal || !tiled.value || !findTool(url)) return showUrl(url)
    if (parseWorkspaceUrl(url).layout) return showUrl(url)
    const primary = getPane(primaryId.value)
    if (
      primary.session.value.ownsLocation.value &&
      primary.session.value.tool === findTool(url)
    ) {
      primary.url.value = url
    } else {
      showInPane(activeId.value, url)
    }
    replaceUrl()
  }

  return {
    layout,
    panes,
    activeId,
    activePane,
    tiled,
    primaryId,
    canTile: () => tilingAllowed,
    hasTool: (url) => !!findTool(url),

    // toolList is [{ name, title, prefix, load }], where prefix is the start
    // of the tool's URLs and load resolves to its single-spa lifecycles
    start(toolList, { allowTiling = true } = {}) {
      tools = toolList.map(markRaw)
      tilingAllowed = allowTiling
      currentUrl = browser.url
      showUrl(currentUrl)
    },
    browserUrlChanged,

    // Shows a URL in the active pane
    open(url) {
      const id = activeId.value ?? newId()
      showInPane(id, url)
      setLayout(layout.value ?? { id })
      pushUrl()
    },
    openBeside(url) {
      const id = newId()
      showInPane(id, url)
      setLayout(insertPane(layout.value, id, 'right'))
      activeId.value = id
      pushUrl()
    },
    activate(id) {
      if (getPane(id)) activeId.value = id
    },
    close(id) {
      setLayout(removePane(layout.value, id))
      pushUrl()
    },
    move(id, side, targetId) {
      setLayout(movePane(layout.value, id, side, targetId))
      replaceUrl()
    },
    // Call saveLayout when the resize is done
    resize(value) {
      layout.value = value
    },
    saveLayout: replaceUrl,
    // The closing pane's tool has unmounted
    discard(pane) {
      panes.splice(panes.indexOf(pane), 1)
    },
    describeLayout: () => layout.value && serializeLayout(layout.value),
  }
}

export const workspace = createWorkspace()
