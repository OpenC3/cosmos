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

import { nextTick, onMounted, onUnmounted, reactive, watch } from 'vue'
import { useToolPane } from '@openc3/vue-common/composables'
import { toolScroller } from '@openc3/vue-common/util'

// Where the visible page is, in pixels from each side of the window. That's
// between the COSMOS app bar (with any classification banner above it) and
// the footer, or the tool's pane when there's more than one tool on the page.
//   top, bottom, left, right: for position: fixed. Left and right are null
//     when Vuetify's layout variables have them.
//   stickyTop, stickyBottom: for position: sticky. A pane scrolls on its own,
//     so its edges are 0.
// Measured, since the tool base styles the app bar taller than Vuetify's
// --v-layout-top says. Updated as the window, bars, or pane change size.
// root is a ref of an element in the tool.
export function useChromeInsets(root) {
  const insets = reactive({
    top: 0,
    bottom: 0,
    left: null,
    right: null,
    stickyTop: 0,
    stickyBottom: 0,
  })
  const pane = useToolPane()
  const bar = () =>
    document.getElementById('openc3-app-toolbar') ||
    document.querySelector('.v-app-bar')
  const footer = () => document.getElementById('footer')

  function measure() {
    const appBar = bar()?.getBoundingClientRect()
    const footerBar = footer()?.getBoundingClientRect()
    const area = toolScroller(root.value)?.getBoundingClientRect()
    const fromTop = area?.top ?? appBar?.bottom ?? 0
    const fromBottom =
      window.innerHeight -
      (area?.bottom ?? footerBar?.top ?? window.innerHeight)
    insets.top = Math.max(0, Math.round(fromTop))
    insets.bottom = Math.max(0, Math.round(fromBottom))
    insets.left = area ? Math.round(area.left) : null
    insets.right = area ? Math.round(window.innerWidth - area.right) : null
    // Not by area, which isn't known until the tool is on the page
    insets.stickyTop = pane.isTiled() ? 0 : insets.top
    insets.stickyBottom = pane.isTiled() ? 0 : insets.bottom
  }

  // The bars are on the page before the tool mounts, so this is right from
  // the first render
  measure()
  let observer = null
  onMounted(() => {
    measure()
    // COSMOS sends this when a pane moves or changes size too
    window.addEventListener('resize', measure)
    observer = new ResizeObserver(measure)
    for (const el of [bar(), footer()]) if (el) observer.observe(el)
  })
  watch(
    () => pane.isTiled(),
    () => nextTick(measure),
  )
  onUnmounted(() => {
    window.removeEventListener('resize', measure)
    observer?.disconnect()
  })
  return insets
}
