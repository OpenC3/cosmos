import { defineConfig } from 'vite'
import VitePluginStyleInject from 'vite-plugin-style-inject'
import vue from '@vitejs/plugin-vue'

const DEFAULT_EXTENSIONS = ['.mjs', '.js', '.ts', '.jsx', '.tsx', '.json']

export default defineConfig({
  build: {
    outDir: 'tools/widgets/DataviewerquaternionWidget',
    emptyOutDir: true,
    sourcemap: true,
    lib: {
      entry: './src/DataviewerquaternionWidget.vue',
      // An ES module, loaded with importShim() so its vue and vuetify imports
      // resolve through the import map to the copies COSMOS shares
      fileName: () => 'DataviewerquaternionWidget.js',
      formats: ['es'],
    },
    rollupOptions: {
      external: ['single-spa', 'vue', 'pinia', 'vue-router', 'vuetify'],
      // Only the one .js file is installed (WidgetModel), so keep any
      // dynamic imports in it rather than in separate chunks
      output: { inlineDynamicImports: true },
    },
  },
  plugins: [vue(), VitePluginStyleInject()],
  resolve: {
    extensions: [...DEFAULT_EXTENSIONS, '.vue'], // not recommended but saves us from having to change every SFC import
  },
})
