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

import { defineConfig } from 'vite'
import VitePluginStyleInject from 'vite-plugin-style-inject'
import vue from '@vitejs/plugin-vue'
import { runtimeManifestPlugin } from '@openc3/js-common/viteRuntimePlugin'

const DEFAULT_EXTENSIONS = ['.mjs', '.js', '.ts', '.jsx', '.tsx', '.json']

// The build config for one of the panels: src/<name>.js builds to
// tools/panels/<type>/<type>.js, which PANEL <type> in plugin.txt installs.
// Each vite-<name>.config.js calls this.
export function panelConfig(name, type) {
  return defineConfig({
    build: {
      outDir: `tools/panels/${type}`,
      emptyOutDir: true,
      sourcemap: true,
      lib: {
        entry: `./src/${name}.js`,
        fileName: () => `${type}.js`,
        formats: ['es'],
      },
      rolldownOptions: {
        // Provided by COSMOS, so the panel uses the same copies as Dashboards
        external: [
          'single-spa',
          'vue',
          'pinia',
          'vue-router',
          'vuetify',
          // The plugin API of js-common and vue-common, from the COSMOS
          // runtime the plugin is built against (the rest is bundled)
          /^@openc3\/(js-common\/(services|utils)|vue-common\/(components|composables|icons|plugins|util|widgets))$/,
        ],
        // Only the one .js file is installed (PanelModel), so keep any
        // dynamic imports in it rather than in separate chunks
        output: { codeSplitting: false },
      },
    },
    // Styles go in the module, since only the one .js file is installed.
    // runtimeManifestPlugin records the COSMOS runtime this is built against
    plugins: [vue(), VitePluginStyleInject(), runtimeManifestPlugin()],
    resolve: {
      extensions: [...DEFAULT_EXTENSIONS, '.vue'],
    },
  })
}
