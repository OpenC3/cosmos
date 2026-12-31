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

import { createPinia, defineStore } from 'pinia'

const NOTIFY_HISTORY_MAX_LENGTH = 100

export const useStore = defineStore('app', {
  state: () => ({
    notifyHistory: [],
    namedWidgets: {},
    playback: {
      playbackMode: null,
      playbackDateTime: null,
      playbackStep: 1,
      playbackLoading: 0, // Counter for number of graphs loading playback data
    },
  }),
  getters: {
    namedWidget: (state) => (widgetName) => {
      return state.namedWidgets[widgetName]
    },
  },
  actions: {
    notifyAddHistory(notification) {
      if (this.notifyHistory.length >= NOTIFY_HISTORY_MAX_LENGTH) {
        this.notifyHistory.length = NOTIFY_HISTORY_MAX_LENGTH - 1
      }
      this.notifyHistory.unshift(notification)
    },
    notifyClearHistory() {
      this.notifyHistory = []
    },
    setNamedWidget(namedWidget) {
      Object.assign(this.namedWidgets, namedWidget)
    },
    clearNamedWidget(widgetName) {
      delete this.namedWidgets[widgetName]
    },
    updatePlayback(playback) {
      Object.assign(this.playback, playback)
    },
  },
})

// Each tool on the page needs its own. With one store, two Telemetry Viewers
// would replace each other's named widgets and playback time.
export function createStore() {
  const store = createPinia()

  // Add a global $store property like Vuex
  store.use(({ store }) => {
    // Mimic Vuex's commit/dispatch on each store
    store.commit = (mutation, payload) => {
      if (typeof store[mutation] === 'function') {
        store[mutation](payload)
      }
    }
    store.dispatch = (action, payload) => {
      if (typeof store[action] === 'function') {
        return store[action](payload)
      }
    }
  })

  // Wrap the original install to also set up $store global property
  const originalInstall = store.install.bind(store)
  store.install = (app) => {
    // Call Pinia's original install
    originalInstall(app)
    // Create the store instance and make it available as $store
    const piniaStore = useStore(store)
    app.config.globalProperties.$store = {
      state: new Proxy(
        {},
        {
          get(_, module) {
            return piniaStore.$state
          },
        },
      ),
      getters: new Proxy(
        {},
        {
          get(_, key) {
            if (key.includes('/')) {
              const [, getter] = key.split('/')
              return piniaStore[getter]
            }
            return piniaStore[key]
          },
        },
      ),
      commit(type, payload) {
        if (type.includes('/')) {
          const [, mutation] = type.split('/')
          piniaStore[mutation]?.(payload)
        } else {
          piniaStore[type]?.(payload)
        }
      },
      dispatch(type, payload) {
        if (type.includes('/')) {
          const [, action] = type.split('/')
          return piniaStore[action]?.(payload)
        } else {
          return piniaStore[type]?.(payload)
        }
      },
    }
  }

  return store
}

export default createStore()
