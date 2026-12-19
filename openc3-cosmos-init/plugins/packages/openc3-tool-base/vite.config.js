import { resolve } from 'node:path'
import { defineConfig } from 'vite'
import vue from '@vitejs/plugin-vue'
import { devServerPlugin } from '@openc3/js-common/viteDevServerPlugin'
import { entryCssPlugin } from '@openc3/js-common/viteEntryCssPlugin'
import { runtimePlugin } from '@openc3/js-common/viteRuntimePlugin'

const DEFAULT_EXTENSIONS = ['.mjs', '.js', '.ts', '.jsx', '.tsx', '.json']

export default defineConfig((options) => {
  // Sourcemaps map V8 coverage from the Playwright tests back to original
  // sources but bloat the production build that gets baked into the
  // openc3-cosmos-init image, so they are opt-in: COVERAGE_BUILD=1 (CI
  // coverage build) or any non-production mode enables them.
  const coverageBuild =
    process.env.COVERAGE_BUILD === '1' || options.mode !== 'production'
  return {
    build: {
      sourcemap: coverageBuild,
      outDir: 'tools/base',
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
      port: 2904,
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
      // Add js-common and vue-common to the runtime in public/js/runtime/ and
      // the import map, so every tool and widget shares one copy of them. A
      // breaking change to anything in a runtime needs a new runtime name
      // (see viteRuntimePlugin.mjs)
      runtimePlugin({ runtime: 'vue3-vuetify3-v1' }),
      devServerPlugin(options),
    ],
    resolve: {
      alias: {
        '@': resolve(import.meta.dirname, './src'),
      },
      extensions: [...DEFAULT_EXTENSIONS, '.vue'], // not recommended but saves us from having to change every SFC import
      dedupe: ['single-spa', 'vue', 'vuetify', 'vue-router', 'pinia'],
    },
    optimizeDeps: {
      entries: [], // https://github.com/vituum/vituum/issues/25#issuecomment-1690080284
    },
  }
})
