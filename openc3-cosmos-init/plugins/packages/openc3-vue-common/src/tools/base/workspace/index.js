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

import { start as startSingleSpa } from 'single-spa'
import AppBarToolHeader from './AppBarToolHeader.vue'
import ToolWorkspace from './ToolWorkspace.vue'
import { workspace } from './workspace'

/**
 * Show the tools for the current URL in the ToolWorkspace.
 *
 * @param {object} tools The response from /openc3-api/tools/all
 * @param {object} [options]
 * @param {boolean} [options.allowTiling=true] Whether there's room for more
 *   than one tool
 */
export function startWorkspace(tools, { allowTiling = true } = {}) {
  // Makes history.pushState and replaceState send routing events
  startSingleSpa({ urlRerouteOnly: true })
  globalThis.addEventListener('single-spa:before-routing-event', ({ detail }) =>
    workspace.browserUrlChanged({
      // single-spa marks the events it sends for pushState and replaceState
      traversal: !detail.originalEvent?.singleSpa,
    }),
  )
  workspace.start(
    Object.values(tools)
      .filter(
        (tool) =>
          tool.inline_url && tool.folder_name && tool.folder_name !== 'base',
      )
      .map((tool) => {
        const name = `@openc3/tool-${tool.folder_name}`
        return {
          name,
          title: tool.name,
          prefix: `/tools/${tool.folder_name}`,
          // Loaded through es-module-shims, which resolves the name with the
          // import map from /openc3-api/map.json
          load: () => window.importShim(name),
        }
      }),
    { allowTiling },
  )
}

export { AppBarToolHeader, ToolWorkspace, workspace }
