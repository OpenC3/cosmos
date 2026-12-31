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

// Vuetify closes its open overlay instead of leaving the page when the browser
// goes back, which it detects through the router's history listener. That also
// hears the popstate events single-spa sends when any app on the page changes
// the URL, so with a menu open, a tool updating its URL would look like a Back.
// Vuetify would block it and the router would undo it by really going back,
// away from COSMOS. So Vuetify only gets to hear the browser's own events.

let fromSingleSpa = false

// single-spa calls the popstate listeners in the order they were added, so this
// has to run before a router's history is created
globalThis.window?.addEventListener('popstate', (event) => {
  fromSingleSpa = Boolean(event.singleSpa)
})

const filtered = new WeakSet()

export function onlyBrowserNavigation(router) {
  if (!router?.options?.history || filtered.has(router)) return
  filtered.add(router)
  const { history } = router.options
  // The router itself keeps using the history it was created with
  router.options.history = Object.create(history, {
    listen: {
      value: (callback) =>
        history.listen((...args) => {
          if (!fromSingleSpa) callback(...args)
        }),
    },
  })
}
