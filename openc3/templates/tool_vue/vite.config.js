import { resolve } from 'node:path'
import { defineConfig } from 'vite'
import vue from '@vitejs/plugin-vue'
import { devServerPlugin } from '@openc3/js-common/viteDevServerPlugin'
import { entryCssPlugin } from '@openc3/js-common/viteEntryCssPlugin'
import { runtimeManifestPlugin } from '@openc3/js-common/viteRuntimePlugin'

const DEFAULT_EXTENSIONS = ['.mjs', '.js', '.ts', '.jsx', '.tsx', '.json']

export default defineConfig((options) => {
  return {
    build: {
      outDir: 'tools/<%= tool_name %>',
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
          // The plugin API of js-common and vue-common, from the COSMOS
          // runtime the plugin is built against (the rest is bundled)
          /^@openc3\/(js-common\/(services|utils)|vue-common\/(components|composables|icons|plugins|util|widgets))$/,
        ],
        preserveEntrySignatures: 'strict',
      },
    },
    server: {
      port: 2999,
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
      // Record the COSMOS runtime the tool is built against
      runtimeManifestPlugin({ runtime: 'vue3-vuetify4-v1' }),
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
      __BASE_URL__: JSON.stringify('/tools/<%= tool_name %>'),
    },
    optimizeDeps: {
      entries: [], // https://github.com/vituum/vituum/issues/25#issuecomment-1690080284
    },
  }
})
