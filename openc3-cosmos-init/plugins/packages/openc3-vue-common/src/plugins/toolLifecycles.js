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

import { createApp, h } from 'vue'
import { createWebHistory } from 'vue-router'
import singleSpaVue from 'single-spa-vue'
import { TOOL_PANE } from '@/composables/useToolPane'
import Dialog from './dialog'
import Notify from './notify'
import { createStore } from './store'
import vuetify from './vuetify'

/**
 * Create the single-spa lifecycles that a tool's main.js exports:
 *
 *   export const { bootstrap, mount, unmount } = createToolLifecycles({
 *     component: App,
 *     createRouter: (history) => createRouter({ history, routes }),
 *   })
 *
 * @param {object} tool
 * @param {object} tool.component The tool's root component
 * @param {function} tool.createRouter Returns a new vue-router that uses the
 *   history it's given. There can be several tools on the page, and the same
 *   tool more than once, so the router can't be shared or use the browser's
 *   URL directly.
 * @param {function} [tool.setup] Called with the Vue app before it mounts
 */
export function createToolLifecycles({ component, createRouter, setup }) {
  const lifecycles = singleSpaVue({
    createApp,
    appOptions: ({ toolPane, domElement }) =>
      Promise.resolve({
        render: () => h(component),
        // No pane when the base tool is from before panes, or is Enterprise's
        el: toolPane ? domElement : '#openc3-tool',
      }),
    handleInstance: (app, { toolPane }) => {
      if (toolPane) {
        app.provide(TOOL_PANE, toolPane)
        // Vue numbers useId() per app from the same start, so without this
        // two tools' fields and labels would have the same ids
        app.config.idPrefix = `tool${toolPane.id}`
      }
      app.use(createRouter(toolPane?.history ?? createWebHistory()))
      app.use(createStore())
      app.use(vuetify)
      app.use(Dialog)
      app.use(Notify)
      setup?.(app)
    },
  })
  // How the base tool knows this tool can share the page (see toolMount.js)
  lifecycles.mount.supportsPanes = true
  return lifecycles
}
