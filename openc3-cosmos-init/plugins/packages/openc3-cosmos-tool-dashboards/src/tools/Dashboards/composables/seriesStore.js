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

import { effectScope, reactive, watch } from 'vue'
import { Cable } from '@openc3/js-common/services'
import { SAMPLES, insertPoint, sliceWidth } from './seriesSamples'
import { clampPeriod } from './tlmPoller'

// Seconds between dropping old points, and for listeners which don't say
const TICK_PERIOD = 1

// The same key with other samples is a series of its own
const entryName = (key, sample) => `${sample} ${key}`

// 'DECOM__TLM__TGT__PKT__ITEM__TYPE' -> { target, packet, pollKey }
function parseKey(key) {
  const [, , target, packet, item, type] = key.split('__')
  return { target, packet, pollKey: `${target}__${packet}__${item}__${type}` }
}

// Telemetry history for every graph and sparkline on a dashboard, like the
// poller is for current values: panels acquire the stream keys they draw
// and share one StreamingChannel subscription, one backfill per item and
// one clock, however many panels show the same item.
//
// Each key keeps its own times (seconds) and values, oldest first, trimmed
// to the dashboard's time range, and thinned out when the panel only draws
// them (SAMPLES in seriesSamples.js). They're plain arrays updated in place;
// `state.version` is bumped once a second (and on changes) so panels know
// to redraw, and `state.now` is the end of the window (the playback time
// during playback). Listeners added with onTick run as often as they ask.
export class SeriesStore {
  // timeRange: { seconds }, timeline: { on, time } (both reactive)
  constructor({ poller, cable = null, timeRange, timeline }) {
    this.poller = poller
    this.socket = cable || new Cable()
    this.ownSocket = !cable
    this.timeRange = timeRange
    this.timeline = timeline
    // entryName() => { id, key, sample, refs, times, values, latest }, and the
    // same by the id which the streamed rows have instead of the key
    this.entries = new Map()
    this.entriesById = new Map()
    this.lastId = 0
    this.state = reactive({ now: Date.now() / 1000, version: 0 })
    // fn => { period, ranAt }
    this.listeners = new Map()
    this.trimmed = { period: TICK_PERIOD, ranAt: 0 }
    this.subscription = null
    this.subscribing = false
    this.connected = false
    // Set on every (re)connect: all keys are (re)added once the
    // subscription is ready, which can be before or after it connects
    this.needsResume = false
    // Bumped by every restart, so a subscription still connecting from an
    // earlier one is dropped instead of streaming alongside the new one
    this.generation = 0
    this.pending = new Set()
    // Requests for the window before the playback time ({ entries, request }),
    // the first one running
    this.loads = []
    this.loading = false
    this.flushQueued = false
    this.timer = null
    this.timerPeriod = null
    this.setTimer()
    // The stream lives outside Vue: start over when the window or playback
    // changes, and step forward through playback without reloading
    this.scope = effectScope(true)
    this.scope.run(() => {
      watch(
        () => [this.timeRange.seconds, this.timeline.on],
        () => this.restart(),
      )
      watch(
        () => (this.timeline.on ? this.timeline.time : null),
        (time, previous) => this.playbackMoved(time, previous),
      )
    })
  }

  get duration() {
    return this.timeRange.seconds
  }

  get playbackTime() {
    return this.timeline.on ? this.timeline.time : null
  }

  // The arrays for a key ({ times, values, latest }), or null
  get(key, sample = SAMPLES.ALL) {
    return this.entries.get(entryName(key, sample)) ?? null
  }

  // Call when the panel draws these keys; release them when it stops
  acquire(keys, sample = SAMPLES.ALL) {
    for (const key of keys) {
      const acquired = this.get(key, sample)
      if (acquired) {
        acquired.refs++
        continue
      }
      const entry = { key, sample, refs: 1 }
      Object.assign(entry, { times: [], values: [], latest: null })
      this.entries.set(entryName(key, sample), entry)
      this.identify(entry)
      this.pending.add(entry)
    }
    this.queueFlush()
  }

  identify(entry) {
    entry.id = `${++this.lastId}`
    this.entriesById.set(entry.id, entry)
  }

  release(keys, sample = SAMPLES.ALL) {
    // Panels release as the dashboard unmounts, after dispose: nothing to
    // tell a stream that's gone
    if (this.disposed) return
    const removed = []
    for (const key of keys) {
      const entry = this.get(key, sample)
      if (!entry) continue
      if (--entry.refs > 0) continue
      this.entries.delete(entryName(key, sample))
      this.entriesById.delete(entry.id)
      this.pending.delete(entry)
      removed.push([key, entry.id])
    }
    if (removed.length && !this.timeline.on) {
      this.perform('remove', { items: removed })
    }
  }

  // Runs fn() every `seconds` (1 at most), and when the history starts
  // over or playback moves; returns a function that removes it
  onTick(fn, seconds = TICK_PERIOD) {
    const period = Math.min(TICK_PERIOD, clampPeriod(seconds))
    this.listeners.set(fn, { period, ranAt: 0 })
    this.setTimer()
    return () => {
      this.listeners.delete(fn)
      this.setTimer()
    }
  }

  // One timer, as fast as the fastest panel, so graphs scroll together
  setTimer() {
    if (this.disposed) return
    const periods = [...this.listeners.values()].map(({ period }) => period)
    const period = Math.min(TICK_PERIOD, ...periods)
    if (period === this.timerPeriod) return
    this.timerPeriod = period
    clearInterval(this.timer)
    this.timer = setInterval(() => this.runDue(), period * 1000)
  }

  dispose() {
    this.disposed = true
    this.generation++
    this.stopLoads()
    clearInterval(this.timer)
    this.scope.stop()
    close(this.subscription)
    this.subscription = null
    if (this.ownSocket) this.socket.disconnect()
    this.listeners.clear()
  }

  // Panels mount one after another; start their keys in one request
  queueFlush() {
    if (this.flushQueued) return
    this.flushQueued = true
    queueMicrotask(() => {
      this.flushQueued = false
      this.flush()
    })
  }

  flush() {
    if (!this.pending.size) return
    // Picking a time starts over
    if (this.timeline.on && !this.playbackTime) return
    if (!this.subscription) {
      // Connecting adds every key, these included
      if (!this.subscribing) this.subscribe()
      return
    }
    if (!this.connected) return
    const entries = [...this.pending]
    this.pending.clear()
    this.addToStream(entries)
  }

  windowStart(end) {
    return new Date(end.getTime() - this.duration * 1000)
  }

  restart() {
    this.generation++
    this.stopLoads()
    close(this.subscription)
    this.subscription = null
    this.subscribing = false
    this.connected = false
    this.needsResume = false
    this.entriesById.clear()
    for (const entry of this.entries.values()) {
      // Rows of the last stream can still arrive on the new one. With the id
      // they have, the history would only be loaded from there on.
      this.identify(entry)
      entry.times.length = 0
      entry.values.length = 0
      entry.latest = null
      this.pending.add(entry)
    }
    this.tick()
    this.queueFlush()
  }

  // Stepping forward adds just the new range; anything else reloads
  playbackMoved(time, previous) {
    if (!time) return
    const step = previous ? time - previous : 0
    if (step > 0 && step <= this.duration * 1000) {
      void this.loadRange([...this.entries.values()], previous, time)
    } else {
      this.restart()
    }
  }

  subscribe() {
    const generation = this.generation
    this.subscribing = true
    this.socket
      .createSubscription('StreamingChannel', window.openc3Scope, {
        received: (message) => {
          if (generation !== this.generation) return
          this.socket.recordPing()
          if (message.error) this.requestFailed(message.error)
          else if (message.length) this.append(message)
          // An empty message ends a request which has an end time
          else this.loadFinished()
        },
        // Fires on every (re)connect: add everything, resuming from the
        // newest point held so reconnects don't refetch the whole window
        connected: () => {
          if (generation !== this.generation) return
          this.connected = true
          this.needsResume = true
          this.tryResume()
        },
        disconnected: () => {
          this.connected = false
        },
      })
      .then((subscription) => {
        if (generation !== this.generation) {
          close(subscription)
          return
        }
        this.subscription = subscription
        this.subscribing = false
        this.tryResume()
      })
  }

  tryResume() {
    if (!this.subscription || !this.connected || !this.needsResume) return
    this.needsResume = false
    // Nothing new arrives during playback, so only what isn't loaded yet
    const entries = this.timeline.on
      ? new Set([...this.pending, ...this.loads.flatMap((l) => l.entries)])
      : this.entries.values()
    this.loads = []
    this.pending.clear()
    this.addToStream([...entries])
  }

  // Live from the start of the window, or the newest points held, and during
  // playback the window before its time. A request has one kind of samples.
  addToStream(entries) {
    const end = this.playbackTime
    const start = this.windowStart(end ?? new Date()).getTime()
    const idle = !this.loads.length
    for (const sample of Object.values(SAMPLES)) {
      const group = entries.filter((entry) => entry.sample === sample)
      if (!group.length) continue
      const request = {
        items: group.map((entry) => [entry.key, entry.id]),
        start_time: start * 1_000_000,
        ...(sample !== SAMPLES.ALL && {
          sample_interval: sliceWidth(this.duration) / 1000,
          sample_type: sample,
        }),
      }
      if (end) {
        request.end_time = end.getTime() * 1_000_000
        this.loads.push({ entries: group, request })
      } else {
        const newest = group.map((entry) => (entry.times.at(-1) ?? 0) * 1000)
        const from = Math.max(start, Math.min(...newest))
        request.start_time = Math.floor(from) * 1_000_000
        this.perform('add', request)
      }
    }
    if (idle) this.startLoad()
  }

  // One at a time, because the message which ends a request doesn't say which.
  // The playback controls wait while the poller's clock is loading.
  startLoad() {
    const [load] = this.loads
    if (load) this.perform('add', load.request)
    if (!!load === this.loading) return
    this.loading = !!load
    this.poller.clock.loading += load ? 1 : -1
  }

  loadFinished() {
    if (!this.loads.length) return
    this.loads.shift()
    this.startLoad()
    this.tick()
  }

  stopLoads() {
    this.loads = []
    this.startLoad()
  }

  // One item the user may not see fails the whole request. The API used to step
  // through playback gets the others.
  requestFailed(error) {
    console.error('Dashboards history failed:', error)
    const end = this.playbackTime
    if (!end) return
    const entries = this.loads.flatMap((load) => load.entries)
    this.stopLoads()
    // The server doesn't answer on this one any more
    close(this.subscription)
    this.subscription = null
    this.connected = false
    void this.loadRange(entries, this.windowStart(end), end)
  }

  // perform() waits for the subscription and rejects if it closed in the
  // meantime, e.g. the panels' removes as the whole grid unmounts. The
  // stream is going away then, so that's not an error.
  perform(action, data) {
    this.subscription
      ?.perform(action, {
        scope: window.openc3Scope,
        token: localStorage.openc3Token,
        ...data,
      })
      ?.catch?.(() => {})
  }

  // Values for a step through playback, per packet so each item is timed by
  // its own packet
  async loadRange(entries, start, end) {
    const generation = this.generation
    const packets = new Map()
    for (const { id, key } of entries) {
      const { target, packet, pollKey } = parseKey(key)
      const name = `${target}__${packet}`
      if (!packets.has(name)) packets.set(name, [])
      packets.get(name).push({ id, pollKey })
    }
    const poller = this.poller
    poller.clock.loading++
    try {
      await Promise.all(
        [...packets].map(async ([name, items]) => {
          const pollKeys = [
            `${name}__PACKET_TIMESECONDS__RAW`,
            ...items.map((item) => item.pollKey),
          ]
          await poller.resolve(pollKeys)
          const data = await poller.api.get_tlm_values(
            pollKeys.map((key) => poller.available[key]),
            30,
            null,
            start,
            end,
            { 'Ignore-Errors': '403' },
          )
          // Another window by now. Steps forward keep it, so they're all added.
          if (generation !== this.generation) return
          // One row comes back unwrapped
          const rows =
            Array.isArray(data?.[0]) && Array.isArray(data[0][0])
              ? data
              : [data]
          this.append(
            rows
              .filter((row) => typeof row?.[0]?.[0] === 'number')
              .map((row) =>
                Object.fromEntries([
                  ['__time', row[0][0] * 1e9],
                  ...items.map((item, i) => [item.id, row[i + 1]?.[0]]),
                ]),
              ),
          )
        }),
      )
      if (generation === this.generation) this.tick()
    } catch (error) {
      console.error('Dashboards playback history failed:', error)
    } finally {
      poller.clock.loading--
    }
  }

  // Rows as the stream delivers them: { __time (ns), id: value, ... }
  append(rows) {
    const width = sliceWidth(this.duration)
    for (const row of rows) {
      if (!row.__time) continue
      const t = row.__time / 1e9
      for (const id in row) {
        const entry = this.entriesById.get(id)
        if (!entry) continue
        // NaN and ±Infinity can't be drawn: gaps, like missing values
        const value = Number.isFinite(row[id]) ? row[id] : null
        const newest = t >= (entry.times.at(-1) ?? 0)
        insertPoint(entry, entry.sample, width, t, value)
        if (newest && value !== null) entry.latest = value
      }
    }
  }

  runDue() {
    const now = performance.now()
    // Timers are a little early or late
    const due = ({ ranAt, period }) =>
      now - ranAt >= (period - this.timerPeriod / 2) * 1000
    // Playback stands still between its steps, which run every listener
    if (this.timeline.on && !due(this.trimmed)) return
    this.run(due)
  }

  tick() {
    this.run(() => true)
  }

  run(isDue) {
    this.state.now = (this.playbackTime?.getTime() ?? Date.now()) / 1000
    if (isDue(this.trimmed)) this.trim()
    for (const [fn, listener] of this.listeners) {
      if (!isDue(listener)) continue
      listener.ranAt = performance.now()
      fn()
    }
  }

  // Drop points that scrolled off the left edge
  trim() {
    this.trimmed.ranAt = performance.now()
    const cutoff = this.state.now - this.duration
    for (const entry of this.entries.values()) {
      let drop = 0
      while (drop < entry.times.length && entry.times[drop] < cutoff) drop++
      if (drop) {
        entry.times.splice(0, drop)
        entry.values.splice(0, drop)
      }
    }
    this.state.version++
  }
}

// unsubscribe() also rejects when the subscription already closed, which
// is the state we want anyway
function close(subscription) {
  subscription?.unsubscribe()?.catch?.(() => {})
}

// The keys' series on one time axis, the shape uPlot draws:
// [times, values of the first key, ...], null where a key has no point
export function alignSeries(entries) {
  if (entries.length === 1) {
    const entry = entries[0]
    return entry ? [entry.times, entry.values] : [[], []]
  }
  const times = []
  const seen = new Set()
  for (const entry of entries) {
    for (const t of entry?.times ?? []) {
      if (!seen.has(t)) {
        seen.add(t)
        times.push(t)
      }
    }
  }
  times.sort((a, b) => a - b)
  const index = new Map(times.map((t, i) => [t, i]))
  const columns = entries.map((entry) => {
    const column = new Array(times.length).fill(null)
    if (entry) {
      entry.times.forEach((t, i) => {
        column[index.get(t)] = entry.values[i]
      })
    }
    return column
  })
  return [times, ...columns]
}
