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

import { resolve } from 'node:path'
import { defineConfig } from 'vite'
import vue from '@vitejs/plugin-vue'
import { devServerPlugin } from '@openc3/js-common/viteDevServerPlugin'
import { entryCssPlugin } from '@openc3/js-common/viteEntryCssPlugin'
import {
  RUNTIME,
  runtimeManifestPlugin,
} from '@openc3/js-common/viteRuntimePlugin'

const DEFAULT_EXTENSIONS = ['.mjs', '.js', '.ts', '.jsx', '.tsx', '.json']

export default defineConfig((options) => {
  // Sourcemaps map V8 coverage from the Playwright tests back to original
  // sources but bloat the production build that gets baked into the
  // openc3-cosmos-init image, so they are opt-in: COVERAGE_BUILD=1 (CI
  // coverage build) or any non-production mode enables them.
  const coverageBuild =
    process.env.COVERAGE_BUILD === '1' || options.mode !== 'production'
  return {
    // Where the built tool is served, so bundled assets (the IBM Plex fonts)
    // are requested from /tools/dashboards/assets rather than /assets. Builds
    // only: the dev server (pnpm serve, for import map overrides) serves the
    // package folder, where the build lands in tools/dashboards already.
    base: options.command === 'build' ? '/tools/dashboards/' : '/',
    build: {
      sourcemap: coverageBuild,
      outDir: 'tools/dashboards',
      emptyOutDir: true,
      rolldownOptions: {
        input: 'src/main.js',
        output: {
          format: 'es',
          hashCharacters: 'hex',
          entryFileNames: '[name].js',
          chunkFileNames: '[name]-[hash:20].js',
          assetFileNames: 'assets/[name]-[hash][extname]',
        },
        external: [
          'single-spa',
          'vue',
          'pinia',
          'vue-router',
          'vuetify',
          // js-common and vue-common come from the runtime (tool-base's
          // js/runtime/); COSMOS's own tools also share their internal
          // tools/* exports. Only the vue-common stylesheet is bundled
          /^@openc3\/(js|vue)-common\/(?!styles$)/,
        ],
        preserveEntrySignatures: 'strict',
      },
    },
    server: {
      port: 2923,
    },
    plugins: [
      vue({
        template: {
          compilerOptions: {
            isCustomElement: (tag) => tag.startsWith('rux-'),
          },
        },
      }),
      // Load the CSS of the entry's static imports, which an ES build leaves
      // to index.html <link> tags that tools don't have
      entryCssPlugin(),
      runtimeManifestPlugin({ runtime: RUNTIME }),
      devServerPlugin(options),
    ],
    resolve: {
      alias: {
        '@': resolve(import.meta.dirname, './src'),
      },
      extensions: [...DEFAULT_EXTENSIONS, '.vue'], // not recommended but saves us from having to change every SFC import
      dedupe: ['single-spa', 'vue', 'vuetify', 'vue-router', 'pinia'],
    },
    define: {
      __BASE_URL__: JSON.stringify('/tools/dashboards'),
    },
    optimizeDeps: {
      entries: [], // https://github.com/vituum/vituum/issues/25#issuecomment-1690080284
    },
  }
})
