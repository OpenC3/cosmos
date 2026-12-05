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

// The items the Limits Monitor's value widgets poll. Widgets add items as
// table rows mount, and each add looks up the item to poll (a LATEST item
// resolves to a real packet) with an async get_tlm_available. Rows mount
// again as items go in and out of limits or the table pages, and the limits
// bar shows one item in two subwidgets, so an item is looked up and polled
// once however many times it is added. Widgets don't say when they go away,
// so the table calls retain with the rows it still lists. Values are keyed by
// item name rather than by position in an array.
export class PolledItems {
  constructor(api) {
    this.api = api
    // valueId => the get_tlm_available request of the add that registered it
    this.added = new Map()
    // valueId => the item get_tlm_available said to poll for it
    this.resolved = new Map()
  }

  // Returns the get_tlm_available promise so callers can wait for it
  add(valueId) {
    if (this.added.has(valueId)) {
      return this.added.get(valueId)
    }
    // A lookup only counts while its add is still the registered one, so an
    // answer that arrives after retain dropped the item (or after the item
    // was dropped and added again) changes nothing
    const request = this.api.get_tlm_available([valueId]).then(
      ([available]) => {
        // Skip items that don't exist rather than polling null
        if (this.added.get(valueId) === request && available) {
          this.resolved.set(valueId, available)
        }
      },
      () => {
        // Let the next add, when the row mounts again, retry the lookup
        if (this.added.get(valueId) === request) {
          this.added.delete(valueId)
        }
      },
    )
    this.added.set(valueId, request)
    return request
  }

  // Stops polling items whose row isn't in keys, a Set of TGT__PKT__ITEM.
  // Returns the valueIds it dropped.
  retain(keys) {
    const dropped = []
    for (const valueId of this.added.keys()) {
      // valueId is the row key plus __TYPE
      if (!keys.has(valueId.slice(0, valueId.lastIndexOf('__')))) {
        dropped.push(valueId)
      }
    }
    for (const valueId of dropped) {
      this.added.delete(valueId)
      this.resolved.delete(valueId)
    }
    return dropped
  }

  // Resolves to { valueId: values } for the items polled. The response is
  // matched to the items this request asked for, not to whatever is
  // registered by the time it arrives, and leaves out items retain dropped
  // meanwhile.
  poll() {
    const valueIds = [...this.resolved.keys()]
    if (valueIds.length === 0) {
      return Promise.resolve({})
    }
    const items = valueIds.map((valueId) => this.resolved.get(valueId))
    return this.api.get_tlm_values(items).then((values) => {
      const result = {}
      valueIds.forEach((valueId, index) => {
        if (this.resolved.has(valueId)) {
          result[valueId] = values[index]
        }
      })
      return result
    })
  }
}
