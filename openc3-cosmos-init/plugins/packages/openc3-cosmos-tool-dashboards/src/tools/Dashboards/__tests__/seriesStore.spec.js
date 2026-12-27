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

import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { nextTick, reactive } from 'vue'
import { SeriesStore, alignSeries } from '../composables/seriesStore'

const A = 'DECOM__TLM__INST__HEALTH_STATUS__TEMP1__CONVERTED'
const B = 'DECOM__TLM__INST__ADCS__POSX__CONVERTED'

function makeStore() {
  const subscription = { perform: vi.fn(), unsubscribe: vi.fn() }
  const cable = {
    createSubscription: vi.fn(() => Promise.resolve(subscription)),
    recordPing: vi.fn(),
  }
  const poller = {
    clock: { loading: 0 },
    available: {},
    resolve: vi.fn((keys) => {
      for (const key of keys) poller.available[key] = key
      return Promise.resolve()
    }),
    api: { get_tlm_values: vi.fn() },
  }
  const timeline = reactive({ on: false, time: null })
  const store = new SeriesStore({
    poller,
    cable,
    timeRange: reactive({ seconds: 120 }),
    timeline,
  })
  return { store, cable, subscription, poller, timeline }
}

// Adds rows of { __time, key: value } like the stream, which has the entries' ids
function append(store, rows, sample) {
  store.append(
    rows.map(({ __time, ...values }) => ({
      __time,
      ...Object.fromEntries(
        Object.entries(values).map(([key, value]) => [
          store.get(key, sample)?.id ?? key,
          value,
        ]),
      ),
    })),
  )
}

function performed(subscription, action) {
  return subscription.perform.mock.calls
    .filter(([name]) => name === action)
    .map(([, data]) => data)
}

async function connect(cable) {
  await Promise.resolve()
  await Promise.resolve()
  cable.createSubscription.mock.calls.at(-1)[2].connected()
  await Promise.resolve()
}

let stores = []
beforeEach(() => {
  // The store reads the scope and token the COSMOS page sets
  vi.stubGlobal('window', { openc3Scope: 'DEFAULT' })
  vi.stubGlobal('localStorage', { openc3Token: 'token' })
})
afterEach(() => {
  vi.unstubAllGlobals()
  stores.forEach((store) => store.dispose())
  stores = []
  vi.useRealTimers()
})

describe('alignSeries', () => {
  it('returns one series as is, without copying', () => {
    const entry = { times: [1, 2], values: [10, 20] }
    const [times, values] = alignSeries([entry])
    expect(times).toBe(entry.times)
    expect(values).toBe(entry.values)
  })

  it('puts several series on one time axis with nulls in the gaps', () => {
    const a = { times: [1, 3], values: [10, 30] }
    const b = { times: [2, 3], values: [200, 300] }
    expect(alignSeries([a, b])).toEqual([
      [1, 2, 3],
      [10, null, 30],
      [null, 200, 300],
    ])
  })

  it('treats a missing entry as empty', () => {
    expect(alignSeries([null])).toEqual([[], []])
    expect(alignSeries([{ times: [1], values: [5] }, null])).toEqual([
      [1],
      [5],
      [null],
    ])
  })
})

describe('SeriesStore', () => {
  it('keeps each key in time order and replaces repeated times', () => {
    const { store } = makeStore()
    stores.push(store)
    store.acquire([A, B])
    append(store, [
      { __time: 2e9, [A]: 2 },
      { __time: 1e9, [A]: 1, [B]: 100 },
      { __time: 2e9, [A]: 22 },
      { __time: 3e9, [B]: 'text' },
    ])
    expect(store.get(A).times).toEqual([1, 2])
    expect(store.get(A).values).toEqual([1, 22])
    expect(store.get(A).latest).toBe(22)
    // Non numbers are kept as gaps
    expect(store.get(B).values).toEqual([100, null])
    expect(store.get(B).latest).toBe(100)
  })

  it('stores NaN and infinities as gaps, since they cannot be drawn', () => {
    const { store } = makeStore()
    stores.push(store)
    store.acquire([A])
    append(store, [
      { __time: 1e9, [A]: 1 },
      { __time: 2e9, [A]: Number.NaN },
      { __time: 3e9, [A]: Number.POSITIVE_INFINITY },
    ])
    expect(store.get(A).values).toEqual([1, null, null])
    expect(store.get(A).latest).toBe(1)
  })

  it('ignores rows for keys nobody acquired', () => {
    const { store } = makeStore()
    stores.push(store)
    store.acquire([A])
    const { id } = store.get(A)
    store.release([A])
    store.acquire([A])
    // Still on its way when the panel released it
    store.append([{ __time: 1e9, [id]: 5 }])
    expect(store.get(A).values).toEqual([])
    expect(store.get(B)).toBeNull()
  })

  it('counts references and removes a key when the last panel releases it', () => {
    const { store } = makeStore()
    stores.push(store)
    store.acquire([A])
    store.acquire([A])
    store.release([A])
    expect(store.get(A)).not.toBeNull()
    store.release([A])
    expect(store.get(A)).toBeNull()
  })

  it('drops points older than the time range on each tick', () => {
    vi.useFakeTimers()
    vi.setSystemTime(new Date(1000 * 1000))
    const { store } = makeStore()
    stores.push(store)
    store.acquire([A])
    append(store, [
      { __time: 800 * 1e9, [A]: 1 },
      { __time: 950 * 1e9, [A]: 2 },
    ])
    const listener = vi.fn()
    store.onTick(listener)
    const version = store.state.version
    store.tick()
    expect(store.get(A).times).toEqual([950])
    expect(store.state.now).toBe(1000)
    expect(store.state.version).toBe(version + 1)
    expect(listener).toHaveBeenCalledOnce()
  })

  it('runs each listener as often as it asks', () => {
    vi.useFakeTimers()
    const { store, timeline } = makeStore()
    stores.push(store)
    const graph = vi.fn()
    const statistics = vi.fn()
    const removeGraph = store.onTick(graph, 0.1)
    store.onTick(statistics)
    vi.advanceTimersByTime(3000)
    expect(graph).toHaveBeenCalledTimes(30)
    expect(statistics).toHaveBeenCalledTimes(3)

    // A change can't wait for the next time
    store.tick()
    expect(graph).toHaveBeenCalledTimes(31)
    expect(statistics).toHaveBeenCalledTimes(4)

    // Nothing moves between the steps of playback
    timeline.on = true
    graph.mockClear()
    vi.advanceTimersByTime(3000)
    expect(graph).toHaveBeenCalledTimes(3)
    timeline.on = false

    removeGraph()
    graph.mockClear()
    statistics.mockClear()
    vi.advanceTimersByTime(3000)
    expect(graph).not.toHaveBeenCalled()
    expect(statistics).toHaveBeenCalledTimes(3)
    expect(vi.getTimerCount()).toBe(1)
  })

  it('drops old points and counts versions once a second, however fast the panels are', () => {
    vi.useFakeTimers()
    vi.setSystemTime(new Date(1000 * 1000))
    const { store } = makeStore()
    stores.push(store)
    store.onTick(() => {}, 0.02)
    vi.advanceTimersByTime(1000)
    const { version } = store.state
    store.acquire([A])
    append(store, [{ __time: 881.05 * 1e9, [A]: 1 }])
    vi.advanceTimersByTime(500)
    expect(store.state.now).toBe(1001.5)
    expect(store.get(A).times).toEqual([881.05])
    vi.advanceTimersByTime(500)
    expect(store.get(A).times).toEqual([])
    expect(store.state.version).toBe(version + 1)
  })

  it('shares one subscription across panels and adds every key once connected', async () => {
    const { store, cable, subscription } = makeStore()
    stores.push(store)
    store.acquire([A])
    store.acquire([B])
    await connect(cable)
    expect(cable.createSubscription).toHaveBeenCalledOnce()
    const adds = performed(subscription, 'add')
    expect(adds).toHaveLength(1)
    expect(adds[0].items).toEqual([
      [A, store.get(A).id],
      [B, store.get(B).id],
    ])
    expect(adds[0]).not.toHaveProperty('sample_interval')
  })

  it('asks for the samples each panel needs, as a series of its own', async () => {
    const { store, cable, subscription } = makeStore()
    stores.push(store)
    store.acquire([A])
    store.acquire([A, B], 'RANGE')
    store.acquire([B], 'LAST')
    await connect(cable)
    const [all, range, last] = performed(subscription, 'add')
    expect(all.items).toEqual([[A, store.get(A).id]])
    expect(range.items).toEqual([
      [A, store.get(A, 'RANGE').id],
      [B, store.get(B, 'RANGE').id],
    ])
    // A thousandth of 120 seconds
    expect(range).toMatchObject({ sample_interval: 0.12, sample_type: 'RANGE' })
    expect(last).toMatchObject({ sample_interval: 0.12, sample_type: 'LAST' })
    // Releasing one leaves the other
    const { id } = store.get(A, 'RANGE')
    store.release([A], 'RANGE')
    expect(performed(subscription, 'remove')[0].items).toEqual([[A, id]])
    expect(store.get(A)).not.toBeNull()
  })

  it('continues each kind of samples from its newest point on a reconnect', async () => {
    vi.useFakeTimers()
    vi.setSystemTime(new Date(1000 * 1000))
    const { store, cable, subscription } = makeStore()
    stores.push(store)
    store.acquire([A])
    store.acquire([A, B], 'RANGE')
    await connect(cable)
    append(store, [{ __time: 990e9, [A]: 1 }])
    append(store, [{ __time: 995e9, [A]: 1, [B]: 2 }], 'RANGE')
    subscription.perform.mockClear()
    cable.createSubscription.mock.calls[0][2].connected()
    const starts = performed(subscription, 'add').map((add) => add.start_time)
    expect(starts).toEqual([990e9, 995e9])
  })

  it('loads the whole window after a change, whatever still arrives from the last stream', async () => {
    const { store, cable, subscription } = makeStore()
    stores.push(store)
    store.acquire([A])
    store.acquire([A], 'RANGE')
    await connect(cable)
    const late = {
      __time: Date.now() * 1e6,
      [store.get(A).id]: 1,
      [store.get(A, 'RANGE').id]: 1,
    }

    store.timeRange.seconds = 1800
    await nextTick()
    await Promise.resolve()
    // The server names both streams alike, so this one gets the last one's rows
    cable.createSubscription.mock.calls.at(-1)[2].received([late])
    await connect(cable)

    const adds = performed(subscription, 'add').slice(-2)
    for (const { start_time } of adds) {
      expect(Date.now() / 1000 - start_time / 1e9).toBeCloseTo(1800, -1)
    }
    expect(store.get(A).times).toEqual([])
    expect(store.get(A, 'RANGE').times).toEqual([])
  })

  it('keeps the same number of points however fast the items are', () => {
    vi.useFakeTimers()
    vi.setSystemTime(new Date(1120 * 1000))
    const { store } = makeStore()
    stores.push(store)
    store.acquire([A], 'RANGE')
    store.acquire([A], 'LAST')
    // 250 a second for the whole 120 seconds
    const rows = Array.from({ length: 30000 }, (_, i) => ({
      __time: 1000e9 + i * 4e6,
      [A]: Math.sin(i),
    }))
    append(store, rows, 'RANGE')
    append(store, rows, 'LAST')
    // The first and last slice can be cut off
    expect(store.get(A, 'RANGE').times.length).toBeLessThanOrEqual(2003)
    expect(store.get(A, 'LAST').times.length).toBeLessThanOrEqual(1001)
    expect(store.get(A, 'RANGE').latest).toBe(Math.sin(29999))
  })

  describe('playback', () => {
    // At 1000 seconds, with the window's requests sent
    async function play(acquire) {
      const made = makeStore()
      stores.push(made.store)
      acquire(made.store)
      made.timeline.on = true
      made.timeline.time = new Date(1000e3)
      await nextTick()
      await connect(made.cable)
      const callbacks = made.cable.createSubscription.mock.calls.at(-1)[2]
      return { ...made, receive: callbacks.received, callbacks }
    }
    // What the API returns: a row of [value, limits state] for each time
    const values = (...times) =>
      times.map((time) => [
        [time, null],
        [time * 2, null],
      ])
    const settle = () => new Promise((resolve) => setTimeout(resolve))

    it('loads the window before the time, sampled like the live stream', async () => {
      const { store, subscription, poller, receive } = await play((s) => {
        s.acquire([A], 'RANGE')
      })
      const [request] = performed(subscription, 'add')
      expect(request).toMatchObject({
        items: [[A, store.get(A, 'RANGE').id]],
        start_time: 880e9,
        end_time: 1000e9,
        sample_interval: 0.12,
        sample_type: 'RANGE',
      })
      expect(poller.clock.loading).toBe(1)
      receive([{ __time: 990e9, [store.get(A, 'RANGE').id]: 5 }])
      receive([])
      expect(poller.clock.loading).toBe(0)
      expect(store.get(A, 'RANGE').values).toEqual([5])
      expect(poller.api.get_tlm_values).not.toHaveBeenCalled()
    })

    it('sends one request at a time', async () => {
      const { store, subscription, poller, receive } = await play((s) => {
        s.acquire([A])
        s.acquire([A], 'RANGE')
      })
      expect(performed(subscription, 'add')).toHaveLength(1)
      // A panel scrolled into view
      store.acquire([B])
      await Promise.resolve()
      expect(performed(subscription, 'add')).toHaveLength(1)
      receive([])
      receive([])
      expect(poller.clock.loading).toBe(1)
      receive([])
      expect(performed(subscription, 'add').map((r) => r.items[0][0])).toEqual([
        A,
        A,
        B,
      ])
      expect(poller.clock.loading).toBe(0)
    })

    it('adds every step forward to the window', async () => {
      const { store, poller, timeline, subscription, receive } = await play(
        (s) => s.acquire([A]),
      )
      receive([{ __time: 990e9, [store.get(A).id]: 1 }])
      receive([])
      // The second step before the first one has loaded
      const replies = []
      poller.api.get_tlm_values.mockImplementation(
        () => new Promise((resolve) => replies.push(resolve)),
      )
      timeline.time = new Date(1001e3)
      await settle()
      timeline.time = new Date(1002e3)
      await settle()
      replies[1](values(1001.5, 1001.9))
      replies[0](values(1000.5))
      await settle()
      expect(store.get(A).times).toEqual([990, 1000.5, 1001.5, 1001.9])
      expect(poller.clock.loading).toBe(0)
      expect(performed(subscription, 'add')).toHaveLength(1)
    })

    it('ignores a step which loads after picking another time', async () => {
      const { store, poller, timeline, receive } = await play((s) =>
        s.acquire([A]),
      )
      receive([])
      let reply = null
      poller.api.get_tlm_values.mockImplementation(
        () => new Promise((resolve) => (reply = resolve)),
      )
      timeline.time = new Date(1001e3)
      await settle()
      timeline.time = new Date(500e3)
      await settle()
      reply(values(1000.5))
      await settle()
      expect(store.get(A).times).toEqual([])
    })

    it('starts over for another time, without waiting for the last one', async () => {
      const { store, cable, subscription, poller, timeline, receive } =
        await play((s) => s.acquire([A]))
      timeline.time = new Date(500e3)
      await nextTick()
      expect(poller.clock.loading).toBe(0)
      expect(subscription.unsubscribe).toHaveBeenCalled()
      await connect(cable)
      expect(performed(subscription, 'add').at(-1)).toMatchObject({
        start_time: 380e9,
        end_time: 500e9,
      })
      // From the first one, which was on its way
      receive([{ __time: 990e9, [store.get(A).id]: 1 }])
      expect(store.get(A).times).toEqual([])
      expect(poller.clock.loading).toBe(1)
    })

    it('loads what is missing after a reconnect', async () => {
      const { subscription, poller, receive, callbacks } = await play((s) => {
        s.acquire([A])
        s.acquire([B], 'RANGE')
      })
      receive([])
      subscription.perform.mockClear()
      callbacks.disconnected()
      callbacks.connected()
      const requests = performed(subscription, 'add')
      expect(requests.map((r) => r.items[0][0])).toEqual([B])
      receive([])
      expect(poller.clock.loading).toBe(0)
      subscription.perform.mockClear()
      callbacks.connected()
      expect(performed(subscription, 'add')).toEqual([])
    })

    it('gets the values from the API if the stream refuses an item', async () => {
      const error = vi.spyOn(console, 'error').mockImplementation(() => {})
      const { store, cable, poller, receive } = await play((s) => {
        s.acquire([A])
        s.acquire([B])
      })
      poller.api.get_tlm_values.mockResolvedValue(values(990, 991))
      receive({ error: 'unauthorized' })
      await settle()
      expect(poller.api.get_tlm_values).toHaveBeenCalledTimes(2)
      expect(store.get(A).values).toEqual([1980, 1982])
      expect(store.get(B).values).toEqual([1980, 1982])
      expect(poller.clock.loading).toBe(0)
      expect(error).toHaveBeenCalled()
      error.mockRestore()
      // The next panel needs a new subscription
      cable.createSubscription.mockClear()
      store.acquire([A], 'RANGE')
      await Promise.resolve()
      expect(cable.createSubscription).toHaveBeenCalledOnce()
    })
  })
})
