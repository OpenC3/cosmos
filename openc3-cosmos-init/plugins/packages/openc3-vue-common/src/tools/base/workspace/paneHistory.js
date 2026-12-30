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

// A vue-router history for one tool. The browser has one URL but each tool on
// the page needs its own, so tools read and write theirs through the
// workspace, which combines them into the browser's URL.
export function createPaneHistory({ getUrl, push, replace }) {
  const listeners = new Set()
  return {
    base: '',
    state: {},
    get location() {
      return getUrl()
    },
    push,
    replace,
    go: (delta) => globalThis.history.go(delta),
    listen(callback) {
      listeners.add(callback)
      return () => listeners.delete(callback)
    },
    createHref: (location) => location,
    destroy: () => listeners.clear(),
    // The URL changed from outside the tool, e.g. the browser's Back button
    notify(to, from) {
      for (const callback of [...listeners]) {
        callback(to, from, { type: 'pop', direction: '', delta: 0 })
      }
    },
  }
}
