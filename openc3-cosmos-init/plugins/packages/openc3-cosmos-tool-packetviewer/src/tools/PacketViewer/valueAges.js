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

import { isEqual } from 'lodash'

// Counts the updates since each item's value last changed. The table only
// mounts the rows in view, so the widgets can't track this for themselves.
// Keep instances out of reactive data: every item is updated on every poll.
export class ValueAges {
  ages = new Map()

  update(name, value) {
    const entry = this.ages.get(name)
    if (!entry) {
      this.ages.set(name, { value, age: 0 })
      return 0
    }
    entry.age = isEqual(entry.value, value) ? entry.age + 1 : 0
    entry.value = value
    return entry.age
  }

  // An item that is no longer polled could change unseen, so it starts over
  // if it comes back
  retain(names) {
    const kept = new Set(names)
    for (const name of this.ages.keys()) {
      if (!kept.has(name)) {
        this.ages.delete(name)
      }
    }
  }

  clear() {
    this.ages.clear()
  }
}
