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

// Keeps a list of out-of-limits items in step with the LimitsEventsChannel.
// The limits event stream keeps only ~1000 events, so a bigger burst can trim
// events before the channel sends them. The channel then sends a
// LIMITS_EVENTS_TRIMMED event and the list is reloaded (get_out_of_limits).
// Events that arrive while it loads are held and applied after, because they
// can be newer than what was loaded.
//
//   const sync = new OutOfLimitsSync({
//     load: () => api.get_out_of_limits(),
//     reset: (items) => { ... replace the list ... },
//     apply: (event) => { ... handle one parsed limits event ... },
//   })
//   sync.reload()                           // initial load
//   received: (messages) => sync.handleMessages(messages)
export class OutOfLimitsSync {
  // load: () => Promise of [target, packet, item, state] arrays
  // reset: (items) => replaces the list with the loaded items
  // apply: (event) => handles one parsed limits event (every type is passed)
  // onError: (error) => called when a load fails, the list is kept
  constructor({ load, reset, apply, onError }) {
    this.load = load
    this.reset = reset
    this.apply = apply
    this.onError = onError
    // Channel messages held while loading, null when not loading
    this.held = null
    this.generation = 0
  }

  // Reloads the list. Only the latest reload is applied.
  reload() {
    const generation = ++this.generation
    this.held ??= []
    return this.load()
      .then(
        (items) => {
          if (generation === this.generation) this.reset(items)
        },
        (error) => {
          if (generation === this.generation) this.onError?.(error)
        },
      )
      .finally(() => {
        if (generation !== this.generation) return
        const held = this.held
        this.held = null
        this.handleMessages(held)
      })
  }

  // Handles messages received from the LimitsEventsChannel
  handleMessages(messages) {
    for (const message of messages) {
      if (this.held) {
        this.held.push(message)
        continue
      }
      const event = JSON.parse(message.event)
      if (event.type === 'LIMITS_EVENTS_TRIMMED') {
        // Messages after this one are held until the reload finishes
        this.reload()
      } else {
        this.apply(event)
      }
    }
  }

  // Ignores any reload in progress and drops held messages
  stop() {
    this.generation++
    this.held = null
  }
}
