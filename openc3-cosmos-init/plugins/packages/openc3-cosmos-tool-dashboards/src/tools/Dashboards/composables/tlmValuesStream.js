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

import { parseJson } from '@openc3/js-common/services'

// Current values which the server sends as they change, for keys which are
// shown so often that asking for them each time would take a lot of requests.
//
// Everything sent has the version of the request it belongs to. That way,
// values which were on their way when the keys changed are recognized.
export class TlmValuesStream {
  // [{ period, items: [[key, key for the server], ...] }]
  polls = []
  // What was last asked for, null to ask again
  requested = '[]'
  version = 0
  // Polls of this version which have arrived
  arrived = new Set()
  pollOf = new Map()
  subscription = null
  subscribing = false
  connected = false

  // receive(key, value, state) gets each value
  constructor({ cable, receive }) {
    this.cable = cable
    this.receive = receive
  }

  // Whether this has the current value of a key and keeps it up to date
  has(key) {
    return this.arrived.has(this.pollOf.get(key))
  }

  // Replaces what is streamed. The same polls again only do something after
  // a failure.
  set(polls) {
    const requested = JSON.stringify(polls)
    if (requested === this.requested) return
    this.requested = requested
    this.polls = polls
    this.pollOf = new Map(
      polls.flatMap(({ items }, poll) => items.map(([key]) => [key, poll])),
    )
    this.send()
  }

  send() {
    this.version++
    this.arrived.clear()
    if (!this.subscription) {
      if (this.polls.length) void this.subscribe()
      return
    }
    if (!this.connected) return
    // Rejects when the connection closes meanwhile. It's sent again once it's back.
    this.subscription
      .perform('set', {
        token: localStorage.openc3Token,
        version: this.version,
        polls: this.polls.map(({ period, items }) => ({
          period,
          items: items.map(([, item]) => item),
        })),
      })
      ?.catch?.(() => {})
  }

  async subscribe() {
    if (this.subscribing) return
    this.subscribing = true
    try {
      this.subscription = await this.cable.createSubscription(
        'TlmValuesChannel',
        window.openc3Scope,
        {
          received: (message) => this.received(message),
          // Also after every reconnect, when the server has forgotten the keys
          connected: () => {
            this.connected = true
            if (this.subscription) this.send()
          },
          disconnected: () => {
            this.connected = false
            this.arrived.clear()
          },
        },
      )
      if (this.connected) this.send()
    } catch (error) {
      this.failed(error)
    } finally {
      this.subscribing = false
    }
  }

  received({ version, poll, values, error }) {
    if (version !== this.version) return
    if (error) {
      this.arrived.delete(poll)
      this.failed(error)
      return
    }
    this.arrived.add(poll)
    const { items } = this.polls[poll]
    for (const [index, value, state] of parseJson(values)) {
      this.receive(items[index][0], value, state)
    }
  }

  failed(error) {
    this.requested = null
    console.error('Dashboards telemetry stream failed:', error)
  }
}
