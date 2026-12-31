<!--
# Copyright 2026 OpenC3, Inc.
# All Rights Reserved.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
# See LICENSE.md for more details.
# This file may also be used under the terms of a commercial license
# if purchased from OpenC3, Inc.
-->

<script>
import { getCachedSetting } from '@/util'

export const DEFAULT_THEME = 'cosmosDarkCobalt'

// Vuetify theme name -> class added to <html> for the SCSS overrides.
// The Vuetify defaultTheme stays cosmosDark (Astro) because each tool's own
// Vuetify instance relies on it and these <html> classes to restyle.
const THEME_CLASSES = {
  cosmosDark: null,
  cosmosDarkCobalt: 'theme-dark-cobalt',
  cosmosDarkIndigo: 'theme-dark-indigo',
  cosmosDarkSlate: 'theme-dark-slate',
  cosmosDarkEmerald: 'theme-dark-emerald',
}

function applyTheme(name) {
  const classList = document.documentElement.classList
  for (const themeClass of Object.values(THEME_CLASSES)) {
    if (themeClass) classList.remove(themeClass)
  }
  // Every runtime's Vuetify follows this attribute (followTheme)
  document.documentElement.dataset.openc3Theme = name
  if (THEME_CLASSES[name]) classList.add(THEME_CLASSES[name])
}

export default {
  created: function () {
    // Apply the default before the setting loads so it renders without a flash
    applyTheme(DEFAULT_THEME)
    getCachedSetting('theme')
      .then((response) => {
        if (!response || response === DEFAULT_THEME) return
        // Anything unrecognized, cosmosDarkAstro included, is Astro
        const known = Object.hasOwn(THEME_CLASSES, response)
        applyTheme(known ? response : 'cosmosDark')
      })
      .catch((error) => {
        // Do nothing - default theme remains active
      })
  },
}
</script>
