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

import { defineComponent, h, markRaw } from 'vue'
import RuntimeBoundary from './RuntimeBoundary.vue'

// Load a plugin's widget or panel module. Its imports resolve through the
// import map to the runtime it was built against.
export function importPlugin(url) {
  return window.importShim(new URL(url, window.location.origin).href)
}

// component, which came from the plugin module at url, wrapped so it runs in
// the runtime it was built against. Returned as is when that's this runtime.
export async function inPluginRuntime(url, component) {
  // Through the import map, so that an override (local development) counts
  const parent = window.importShim.resolve(
    new URL(url, window.location.origin).href,
  )
  // Resolved as the plugin would, so this is the plugin's vue-common
  const theirs = await window.importShim('@openc3/vue-common/plugins', parent)
  const boundary = theirs.RuntimeBoundary
  if (!boundary || boundary === RuntimeBoundary) return markRaw(component)
  return markRaw(
    defineComponent({
      name: 'PluginRuntime',
      inheritAttrs: false,
      setup(_, { attrs, slots, expose }) {
        // Callers use the component through a ref (DataViewer's receive())
        let instance = null
        expose(
          new Proxy(
            {},
            {
              get: (_target, key) => instance?.[key],
              has: (_target, key) => Boolean(instance && key in instance),
            },
          ),
        )
        const setInstance = (value) => (instance = value)
        return () =>
          h(boundary, null, {
            default: () => h(component, { ...attrs, ref: setInstance }, slots),
          })
      },
    }),
  )
}

// The component a plugin widget exports, in its own runtime
export async function loadPluginComponent(url) {
  const module = await importPlugin(url)
  return inPluginRuntime(url, module.default)
}
