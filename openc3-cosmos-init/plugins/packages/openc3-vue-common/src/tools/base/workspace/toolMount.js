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

import { mountRootParcel } from 'single-spa'

const phases = ['bootstrap', 'mount', 'unmount']

async function loadLifecycles({ tool, key }) {
  const lifecycles = await tool.load()
  return {
    ...Object.fromEntries(
      phases
        .filter((phase) => lifecycles[phase])
        .map((phase) => [phase, lifecycles[phase]]),
    ),
    // single-spa-vue keeps its running apps by name
    name: `${tool.name}-${key}`,
  }
}

async function mountParcel(lifecycles, props) {
  const parcel = mountRootParcel(lifecycles, props)
  await parcel.mountPromise
  return () => parcel.unmount()
}

// Starts a session's tool in element. Resolves to a function that stops it.
export async function mountTool(session, element, { onActivate }) {
  const { toolPane } = session
  const lifecycles = await loadLifecycles(session)
  if (lifecycles.mount.supportsPanes) {
    const host = document.createElement('div')
    // single-spa-vue finds its element by id
    host.id = `openc3-tool-host-${session.key}`
    host.style.height = '100%'
    element.append(host)
    const unmount = await mountParcel(lifecycles, {
      domElement: host,
      toolPane,
    })
    return async () => {
      await unmount()
      host.remove()
    }
  }

  // The tool was built before panes: it mounts in #openc3-tool, teleports its
  // menus to #openc3-menu, and routes with the browser's URL. That works
  // while it's alone, otherwise it needs a page of its own.
  if (!toolPane.isTiled()) {
    session.ownsLocation.value = true
    // It gets the URL from the browser, which already has the new one
    session.navigate = () => {}
    return mountParcel(lifecycles, { domElement: element })
  }
  return mountFrame(session, element, onActivate)
}

function mountFrame(session, element, onActivate) {
  const frame = document.createElement('iframe')
  frame.dataset.openc3ToolFrame = ''
  frame.title = session.tool.title
  frame.className = 'openc3-tool-frame'
  frame.src = session.toolPane.history.location
  const urlChanged = () => {
    const { pathname, search, hash } = frame.contentWindow.location
    session.setUrl(pathname + search + hash)
  }
  frame.addEventListener('load', () => {
    // Null while it's on another site, such as a login page
    if (!frame.contentDocument) return
    // Until its tool is up, the URL can have Keycloak's login callback in it
    if (frame.contentDocument.querySelector('[data-tool-pane]')) urlChanged()
    const { contentWindow } = frame
    contentWindow.addEventListener('single-spa:routing-event', urlChanged)
    contentWindow.addEventListener('pointerdown', onActivate, true)
  })
  session.navigate = (url) => frame.contentWindow.location.replace(url)
  // The menus are inside the iframe
  session.toolPane.setHeader({ title: session.tool.title, menus: [] })
  element.append(frame)
  return () => frame.remove()
}
