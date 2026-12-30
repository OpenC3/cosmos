import '@openc3/vue-common/styles'
import App from './App.vue'
import createRouter from './router'
import { createToolLifecycles } from '@openc3/vue-common/plugins'

export const { bootstrap, mount, unmount } = createToolLifecycles({
  component: App,
  createRouter,
})
