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

// Marks the parts of the page that belong to this runtime. COSMOS limits each
// runtime's Vuetify CSS to elements whose nearest marker is its own (see
// scopeRuntimeCss.mjs in @openc3/js-common), so plugins built against different
// Vuetify majors can be on the same page.

/* global __OPENC3_RUNTIME__ */
export const RUNTIME = __OPENC3_RUNTIME__
export const RUNTIME_CLASS = `o3rt-${RUNTIME}`
export const RUNTIME_CLASSES = ['o3rt', RUNTIME_CLASS]
export const OVERLAY_ROOT_ID = `openc3-overlays-${RUNTIME}`

export function mark(element) {
  element.classList.add(...RUNTIME_CLASSES)
}

// Use the theme the shell picked (ThemeSwitcher), now and whenever it changes.
// Each runtime has its own Vuetify, and the shell only has its own.
export function followTheme(theme) {
  const root = document.documentElement
  const apply = () => {
    const name = root.dataset.openc3Theme
    if (name && name in theme.themes.value) theme.change(name)
  }
  apply()
  new MutationObserver(apply).observe(root, {
    attributeFilter: ['data-openc3-theme'],
  })
}

// The element this runtime's overlays render in
export function overlayRoot() {
  let root = document.getElementById(OVERLAY_ROOT_ID)
  if (!root) {
    root = document.createElement('div')
    root.id = OVERLAY_ROOT_ID
    mark(root)
    // Outside any app, so take the text color from the theme's color-scheme
    root.style.color = 'CanvasText'
    document.body.appendChild(root)
  }
  return root
}
