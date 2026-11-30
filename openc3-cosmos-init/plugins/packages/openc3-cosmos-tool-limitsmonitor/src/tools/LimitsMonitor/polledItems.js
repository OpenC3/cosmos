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

// The items the Limits Monitor's value widgets poll. Widgets add and delete
// items as table rows mount and unmount, and each add looks up the item to
// poll (a LATEST item resolves to a real packet) with an async
// get_tlm_available. Everything is keyed by item name rather than by position
// in an array, so a delete that arrives before its add resolves, or one made
// while a poll is in flight, can't move values onto another row.
export class PolledItems {
  constructor(api) {
    this.api = api
    // valueId => number of widgets showing it
    this.counts = new Map()
    // valueId => the item get_tlm_available said to poll for it
    this.resolved = new Map()
  }

  // Returns the get_tlm_available promise so callers can wait for it
  add(valueId) {
    const count = this.counts.get(valueId) || 0
    this.counts.set(valueId, count + 1)
    if (count > 0) {
      return Promise.resolve()
    }
    return this.api.get_tlm_available([valueId]).then(([available]) => {
      // Skip the answer if every widget for the item was deleted meanwhile,
      // and skip items that don't exist rather than polling null
      if (this.counts.has(valueId) && available) {
        this.resolved.set(valueId, available)
      }
    })
  }

  delete(valueId) {
    const count = this.counts.get(valueId)
    if (!count) {
      return
    }
    if (count > 1) {
      this.counts.set(valueId, count - 1)
    } else {
      this.counts.delete(valueId)
      this.resolved.delete(valueId)
    }
  }

  // Resolves to { valueId: values } for the items polled. The response is
  // matched to the items this request asked for, not to whatever is
  // registered by the time it arrives.
  poll() {
    const valueIds = [...this.resolved.keys()]
    if (valueIds.length === 0) {
      return Promise.resolve({})
    }
    const items = valueIds.map((valueId) => this.resolved.get(valueId))
    return this.api.get_tlm_values(items).then((values) => {
      const result = {}
      valueIds.forEach((valueId, index) => {
        result[valueId] = values[index]
      })
      return result
    })
  }
}
