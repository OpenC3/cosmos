import { defineConfig } from 'vite'
import VitePluginStyleInject from 'vite-plugin-style-inject'
import vue from '@vitejs/plugin-vue'
import {
  RUNTIME,
  runtimeManifestPlugin,
} from '@openc3/js-common/viteRuntimePlugin'

const DEFAULT_EXTENSIONS = ['.mjs', '.js', '.ts', '.jsx', '.tsx', '.json']

// The build config for one of the demo's widgets: src/<name>.vue builds to
// tools/widgets/<name>/<name>.js. Each vite-<name>.config.js calls this.
export function widgetConfig(name, runtime = RUNTIME) {
  return defineConfig({
    build: {
      outDir: `tools/widgets/${name}`,
      emptyOutDir: true,
      sourcemap: true,
      lib: {
        entry: `./src/${name}.vue`,
        // An ES module, loaded with importShim() so its vue and vuetify imports
        // resolve through the import map to the copies COSMOS shares
        fileName: () => `${name}.js`,
        formats: ['es'],
      },
      rolldownOptions: {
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
        // Only the one .js file is installed (WidgetModel), so keep any
        // dynamic imports in it rather than in separate chunks
        output: { codeSplitting: false },
      },
    },
    // runtimeManifestPlugin records the COSMOS runtime this is built against
    plugins: [
      vue(),
      VitePluginStyleInject(),
      runtimeManifestPlugin({ runtime }),
    ],
    resolve: {
      extensions: [...DEFAULT_EXTENSIONS, '.vue'], // not recommended but saves us from having to change every SFC import
    },
  })
}
