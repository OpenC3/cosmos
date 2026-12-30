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

import {
  computed,
  createApp,
  h,
  inject,
  onBeforeUnmount,
  toValue,
  watchEffect,
} from 'vue'
import ToolHeader from '@/components/ToolHeader.vue'
import vuetify from '@/plugins/vuetify'
import { TOOL_PANE } from './useToolPane'

/**
 * Set the tool's title and menus. COSMOS shows them in the app bar, or above
 * the tool when there's more than one on the page.
 *
 * Call it in setup() or created(). Each option can be a value, a ref, or a
 * getter such as () => this.menus.
 *
 * @param {object} header
 * @param {string} header.title
 * @param {Array} [header.menus] [{ label, items }], see TopBarMenu.vue
 * @param {string} [header.documentTitle] Browser tab title, if not the title
 */
export function useToolHeader({ title, menus, documentTitle }) {
  const header = computed(() => ({
    title: toValue(title) ?? '',
    menus: toValue(menus) ?? [],
    documentTitle: toValue(documentTitle),
  }))
  const pane = inject(TOOL_PANE, null)
  if (pane) {
    pane.setHeader(header)
    onBeforeUnmount(() => pane.clearHeader(header))
  } else {
    showInAppBar(header)
  }
}

// The base tool is from before panes, or is Enterprise's, and doesn't draw the
// header for us
function showInAppBar(header) {
  const appBar = document.getElementById('openc3-menu')
  if (!appBar) return
  watchEffect(() => {
    document.title = header.value.documentTitle || header.value.title
  })
  const app = createApp({
    render: () =>
      h(ToolHeader, { title: header.value.title, menus: header.value.menus }),
  })
  app.config.idPrefix = 'header'
  app.use(vuetify)
  const el = document.createElement('div')
  appBar.append(el)
  app.mount(el)
  onBeforeUnmount(() => {
    app.unmount()
    el.remove()
  })
}
