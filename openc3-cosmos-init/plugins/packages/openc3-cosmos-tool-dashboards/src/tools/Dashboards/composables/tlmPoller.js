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

import { reactive } from 'vue'
import { OpenC3Api } from '@openc3/js-common/services'
import { equal } from './equal'

const MAX_PERIOD = 3600 // seconds
// Newly registered keys are polled right away (so a panel doesn't wait a
// period for its first values), but no more often than this
const MIN_GAP_MS = 250
// Live keys: fast enough to follow a hand on a gamepad's sticks
const LIVE_PERIOD = 0.1 // seconds

// TGT__PKT__ITEM, the identity of an item regardless of value type
export function baseKey(item) {
  return `${item.targetName}__${item.packetName}__${item.itemName}`
}

// TGT__PKT__ITEM__TYPE as used by get_tlm_values
export function itemKey(item, valueType = item.valueType || 'CONVERTED') {
  return `${baseKey(item)}__${valueType}`
}

// Received time of the packet an item comes from
export function packetTimeKey(item) {
  return itemKey({ ...item, itemName: 'PACKET_TIMEFORMATTED' }, 'CONVERTED')
}

// Arrays, binary strings and NaN/Infinity arrive as objects
const sameValue = equal

// How many panels use each key. Returns whether any of the keys is new.
function addCounts(counts, keys) {
  let added = false
  for (const key of keys) {
    const count = counts.get(key) || 0
    if (!count) added = true
    counts.set(key, count + 1)
  }
  return added
}
// Returns the keys nothing uses any more
function removeCounts(counts, keys) {
  const removed = []
  for (const key of keys) {
    const count = (counts.get(key) || 0) - 1
    if (count > 0) {
      counts.set(key, count)
    } else {
      counts.delete(key)
      removed.push(key)
    }
  }
  return removed
}

// One poller per dashboard. Panels register the item keys they display and
// read results from `values`, so the whole dashboard makes a single
// get_tlm_values request per period no matter how many panels it has.
//
// Keys registered as live have a faster poll of their own, which takes them
// over from the regular one once they have a value.
export class TlmPoller {
  constructor(periodSeconds = 1) {
    this.api = new OpenC3Api()
    // requested key => { value, state, changedAt }. An entry is only replaced
    // when its value or state changes, so unchanged items don't re-render.
    this.values = reactive({})
    // tick: bumped after every poll, for panels that sample over time.
    // loading: requests in flight, so playback waits before stepping on.
    this.clock = reactive({ tick: 0, loading: 0 })
    // In playback, values are looked up as of this Date instead of polled
    this.playbackTime = null
    this.counts = new Map()
    // The live keys, which are in counts too
    this.liveCounts = new Map()
    this.liveTimer = null
    this.liveBusy = false
    // requested key => key from get_tlm_available (null if the item is unknown)
    this.available = {}
    this.period = periodSeconds
    this.timer = null
    this.busy = false
    this.pending = false
    // Resolved once a poll and any queued behind it finish (nextPoll)
    this.waiters = []
    // When the last poll started (ms), for MIN_GAP_MS
    this.lastPoll = 0
  }

  // Resolves after the next poll completes, e.g. so a dashboard that just
  // opened shows with values rather than '--'. Right away when nothing is
  // registered (no poll will run).
  nextPoll() {
    if (this.counts.size === 0) return Promise.resolve()
    return new Promise((resolve) => this.waiters.push(resolve))
  }

  // A panel showing these keys appeared. Keys nobody polled yet bring the
  // next poll forward, so it doesn't wait a period for its first values.
  register(keys, { live = false } = {}) {
    if (live) {
      addCounts(this.liveCounts, keys)
      this.syncLive()
    }
    if (addCounts(this.counts, keys)) this.schedule()
  }

  // A shown panel's keys changed from oldKeys to newKeys (new items, the
  // Limits panel's list as items go in and out of limits). They join the
  // regular poll rather than polling early, so changes can't add requests:
  // a Limits panel changes on every limits event. New keys are counted
  // before old ones are released, so keys in both keep their values.
  replace(oldKeys = [], newKeys = [], { live = false } = {}) {
    if (
      oldKeys.length === newKeys.length &&
      oldKeys.every((key, index) => key === newKeys[index])
    ) {
      return
    }
    if (live) addCounts(this.liveCounts, newKeys)
    // Playback only polls when its time moves, so new keys can't wait
    if (addCounts(this.counts, newKeys) && this.playbackTime) this.schedule()
    this.unregister(oldKeys, { live })
  }

  unregister(keys, { live = false } = {}) {
    if (live) {
      removeCounts(this.liveCounts, keys)
      this.syncLive()
    }
    for (const key of removeCounts(this.counts, keys)) delete this.values[key]
  }

  // Panels mount one after another; batch their registrations into one
  // poll, at least MIN_GAP_MS after the last
  schedule() {
    if (this.scheduled) return
    this.scheduled = true
    queueMicrotask(() => {
      const wait = this.lastPoll + MIN_GAP_MS - Date.now()
      setTimeout(
        () => {
          this.scheduled = false
          void this.poll()
        },
        Math.max(0, wait),
      )
    })
  }

  start(periodSeconds = this.period) {
    this.stop()
    // Longer than setInterval's 24.8 day limit would fire right away
    this.period = Math.min(MAX_PERIOD, Math.max(0.1, periodSeconds))
    // Playback fetches when its time changes, not on a timer
    if (this.playbackTime) return
    this.timer = setInterval(() => void this.poll(), this.period * 1000)
    this.syncLive()
    void this.poll()
  }

  // Show values as of `time` (a Date); null goes back to live polling
  setPlaybackTime(time) {
    const wasLive = !this.playbackTime
    this.playbackTime = time
    if (time) {
      this.stop()
      void this.poll()
    } else if (!wasLive) {
      this.start()
    }
  }

  stop() {
    if (this.timer) {
      clearInterval(this.timer)
      this.timer = null
    }
    this.syncLive()
  }

  // Runs the live poll while there's a use for it. Playback has none, because
  // its values only change when its time does.
  syncLive() {
    const wanted =
      !!this.timer && this.liveCounts.size > 0 && this.period > LIVE_PERIOD
    if (wanted === !!this.liveTimer) return
    clearInterval(this.liveTimer)
    this.liveTimer = wanted
      ? setInterval(() => void this.pollLive(), LIVE_PERIOD * 1000)
      : null
  }

  // Each key belongs to one of the two polls. If both had it, an older value
  // could arrive after a newer one.
  isPolledLive(key) {
    return !!this.liveTimer && this.liveCounts.has(key) && !!this.values[key]
  }

  async pollLive() {
    if (this.liveBusy) return
    const keys = [...this.liveCounts.keys()].filter((key) =>
      this.isPolledLive(key),
    )
    if (!keys.length) return
    this.liveBusy = true
    try {
      await this.fetchValues(keys, { cacheTimeout: LIVE_PERIOD / 2 })
    } catch (error) {
      // The regular poll has these keys until it works again
      clearInterval(this.liveTimer)
      this.liveTimer = null
      console.error('Dashboards live telemetry poll failed:', error)
    } finally {
      this.liveBusy = false
    }
  }

  async resolve(keys) {
    const unknown = keys.filter((key) => !(key in this.available))
    if (unknown.length === 0) return
    const result = await this.api.get_tlm_available(
      unknown,
      {},
      { 'Ignore-Errors': '404' },
    )
    unknown.forEach((key, index) => {
      this.available[key] = result?.[index] ?? null
    })
  }

  // Gets the values of these keys now or, in playback, as of its time
  async fetchValues(requested, { cacheTimeout }) {
    const time = this.playbackTime
    const keys = requested.filter((key) => this.available[key])
    if (keys.length === 0) return
    const results = await this.api.get_tlm_values(
      keys.map((key) => this.available[key]),
      30, // stale time
      time ? null : cacheTimeout,
      time, // playback: values as of this time
      null,
      { 'Ignore-Errors': '403' },
    )
    // The time just switched (back to live, or to another moment) while
    // this was loading; its results are for the wrong time
    if (time !== this.playbackTime) return
    const now = time ? time.getTime() : Date.now()
    keys.forEach((key, index) => {
      // Its panel went away while this was loading
      if (!this.counts.has(key)) return
      const [value, state] = results[index] || []
      const previous = this.values[key]
      if (!previous) {
        // changedAt stays null until a change is actually seen, so panels
        // don't report the time the dashboard opened as a state change
        this.values[key] = { value, state, changedAt: null }
      } else if (
        !sameValue(previous.value, value) ||
        previous.state !== state
      ) {
        this.values[key] = { value, state, changedAt: now }
      }
    })
    return true
  }

  async poll() {
    if (this.counts.size === 0) return
    if (this.busy) {
      // Run again when the current poll finishes so new keys aren't skipped
      this.pending = true
      return
    }
    this.busy = true
    this.lastPoll = Date.now()
    this.clock.loading++
    try {
      const requested = [...this.counts.keys()].filter(
        (key) => !this.isPolledLive(key),
      )
      await this.resolve(requested)
      const fetched = await this.fetchValues(requested, { cacheTimeout: 0.1 })
      // With a live poll, there can be nothing left to get in this one
      if (fetched || this.liveTimer) this.clock.tick++
      // Again, after it failed
      this.syncLive()
    } catch (error) {
      // Transient errors are retried on the next period
      console.error('Dashboards telemetry poll failed:', error)
    } finally {
      this.busy = false
      this.clock.loading--
      if (this.pending) {
        this.pending = false
        void this.poll()
      }
      // Done, with nothing queued behind it
      if (!this.pending && !this.busy) {
        this.waiters.splice(0).forEach((resolve) => resolve())
      }
    }
  }
}
