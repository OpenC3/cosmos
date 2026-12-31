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

import { components, createVuetify } from 'vuetify'
import { AstroIconVuetifySets, CustomIconSet } from '@/icons'
import { onlyBrowserNavigation } from './backButton'
import cosmosDark from './cosmosThemeDark'
import cosmosDarkCobalt from './cosmosThemeDarkCobalt'
import cosmosDarkIndigo from './cosmosThemeDarkIndigo'
import cosmosDarkSlate from './cosmosThemeDarkSlate'
import cosmosDarkEmerald from './cosmosThemeDarkEmerald'
import {
  followTheme,
  mark,
  overlayRoot,
  OVERLAY_ROOT_ID,
  RUNTIME_CLASS,
} from './runtime'

// Vuetify's overlays render at the end of the page, outside the app that opens
// them, so they go into an element marked as this runtime's. Every overlay
// (menus, dialogs, tooltips, ...) is a VOverlay inside. A default for its attach
// prop would also move contained ones, which cover only the element they're in.
overlayRoot()
const { VOverlay } = components
const setupOverlay = VOverlay._setup
VOverlay._setup = (props, context) =>
  setupOverlay(
    new Proxy(props, {
      get: (target, key) => {
        const value = Reflect.get(target, key)
        return key === 'attach' && !value && !target.contained
          ? `#${OVERLAY_ROOT_ID}`
          : value
      },
    }),
    context,
  )

const vuetify = createVuetify({
  theme: {
    defaultTheme: 'cosmosDark',
    // Vuetify writes the theme to a <style> with this id, so runtimes on the
    // same page need different ones
    stylesheetId: `vuetify-theme-${RUNTIME_CLASS}`,
    scope: `.${RUNTIME_CLASS}`,
    themes: {
      cosmosDark,
      cosmosDarkCobalt,
      cosmosDarkIndigo,
      cosmosDarkSlate,
      cosmosDarkEmerald,
    },
  },
  defaults: {
    VCheckbox: { color: 'secondary' },
    VCheckboxBtn: { color: 'secondary' },
    VRadio: { color: 'secondary' },
    VRadioGroup: { color: 'secondary' },
    VSwitch: { color: 'secondary' },
  },
  icons: {
    defaultSet: 'mdi',
    sets: {
      ...AstroIconVuetifySets,
      ...CustomIconSet,
    },
  },
})

followTheme(vuetify.theme)

// Every app that uses Vuetify is this runtime's, so mark the element it mounts
// on. A tool needs no code for it.
const install = vuetify.install
vuetify.install = (app) => {
  install(app)
  const mount = app.mount
  app.mount = (container, ...args) => {
    const element =
      typeof container === 'string'
        ? document.querySelector(container)
        : container
    if (element) mark(element)
    onlyBrowserNavigation(app.config.globalProperties.$router)
    return mount(container, ...args)
  }
}

// Install this Vuetify for the children of one component, whose app belongs to
// another runtime (RuntimeBoundary.vue). A child gets its app context from its
// parent, and Vue looks up <v-btn> there, so without a context of its own the
// component would be drawn with the other runtime's Vuetify.
vuetify.installOn = (instance, provide) => {
  const { appContext } = instance
  onlyBrowserNavigation(appContext.config.globalProperties.$router)
  const context = {
    ...appContext,
    config: {
      ...appContext.config,
      globalProperties: Object.create(appContext.config.globalProperties),
    },
    mixins: [...appContext.mixins],
    components: { ...appContext.components },
    directives: { ...appContext.directives },
    // Vue caches a component's options by context, and they include the mixins
    optionsCache: new WeakMap(),
    propsCache: new WeakMap(),
    emitsCache: new WeakMap(),
  }
  const app = {
    _context: context,
    config: context.config,
    provide,
    component: (name, value) => (context.components[name] = value),
    directive: (name, value) => (context.directives[name] = value),
    mixin: (value) => context.mixins.push(value),
    onUnmount: () => {},
    unmount: () => {},
  }
  install(app)
  instance.appContext = context
}

export default vuetify
