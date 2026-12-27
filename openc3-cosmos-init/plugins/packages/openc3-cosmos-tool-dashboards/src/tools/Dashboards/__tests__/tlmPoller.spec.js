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
import { TlmPoller } from '../composables/tlmPoller'

vi.mock('@openc3/js-common/services', () => ({
  parseJson: JSON.parse,
  OpenC3Api: class {
    decode_openc3_type = (value) => (value?.raw === 'NaN' ? NaN : null)
    get_tlm_available = vi.fn((keys) => Promise.resolve(keys))
    get_tlm_values = vi.fn((keys) =>
      Promise.resolve(keys.map(() => [1, 'GREEN'])),
    )
  },
}))

// Lets queued microtasks, timers and the poll's awaits run
async function settle(ms = 0) {
  await vi.advanceTimersByTimeAsync(ms)
}

// The dashboard's connection, and the TlmValuesChannel at the other end
function fakeServer() {
  const server = { requests: [], subscriptions: 0 }
  server.cable = {
    createSubscription: vi.fn((channel, scope, callbacks) => {
      server.subscriptions++
      server.callbacks = callbacks
      const perform = vi.fn((action, data) => {
        server.requests.push(data)
        return Promise.resolve()
      })
      queueMicrotask(() => callbacks.connected())
      return Promise.resolve({ perform })
    }),
  }
  // Each period of the last request and its items
  server.polls = () =>
    Object.fromEntries(
      (server.requests.at(-1)?.polls ?? []).map((p) => [p.period, p.items]),
    )
  // Sends { item: value } for one period, for the last request or an older one
  server.send = (period, values, { request = server.requests.at(-1) } = {}) => {
    const poll = request.polls.findIndex((p) => p.period === period)
    const { items } = request.polls[poll]
    const changes = Object.entries(values).map(([item, value]) => [
      items.indexOf(item),
      value,
      null,
    ])
    server.callbacks.received({
      version: request.version,
      poll,
      values: JSON.stringify(changes),
    })
  }
  return server
}

describe('TlmPoller', () => {
  let poller, server, page
  beforeEach(() => {
    vi.useFakeTimers()
    page = Object.assign(new EventTarget(), { hidden: false })
    vi.stubGlobal('document', page)
    vi.stubGlobal('window', { openc3Scope: 'DEFAULT' })
    vi.stubGlobal('localStorage', { openc3Token: 'token' })
    server = fakeServer()
    poller = new TlmPoller({ cable: server.cable })
  })
  afterEach(() => {
    poller.stop()
    vi.unstubAllGlobals()
    vi.useRealTimers()
  })
  const calls = () => poller.api.get_tlm_values.mock.calls.length

  it('polls once a period', async () => {
    poller.register(['A'])
    poller.start(1)
    await settle(3000)
    // The register, start, then one per second
    expect(calls()).toBeLessThanOrEqual(5)
    expect(calls()).toBeGreaterThanOrEqual(3)
  })

  it('polls right away only for keys nobody polled yet', async () => {
    poller.register(['A'])
    await settle(300)
    expect(calls()).toBe(1)
    // Another panel with the same key: already polled
    poller.register(['A'])
    await settle(300)
    expect(calls()).toBe(1)
    poller.register(['B'])
    await settle(300)
    expect(calls()).toBe(2)
  })

  it("doesn't poll early when a panel's keys change", async () => {
    poller.register(['A'])
    await settle(300)
    // e.g. a Limits panel on every limits event
    for (let i = 0; i < 10; i++) {
      poller.replace(['A'], ['A', `X${i}`])
      poller.replace(['A', `X${i}`], ['A'])
    }
    await settle(300)
    expect(calls()).toBe(1)
    expect(poller.counts.get('A')).toBe(1)
  })

  it('keeps values of keys in both lists', async () => {
    poller.register(['A', 'B'])
    await settle(300)
    expect(poller.values.A).toBeDefined()
    poller.replace(['A', 'B'], ['A', 'C'])
    expect(poller.values.A).toBeDefined()
    expect(poller.values.B).toBeUndefined()
    expect([...poller.counts.keys()]).toEqual(['A', 'C'])
  })

  it('polls new keys no more than every 250 ms', async () => {
    poller.register(['A'])
    await settle(10)
    poller.register(['B'])
    await settle(10)
    // Still within 250 ms of the first poll
    expect(calls()).toBe(1)
    await settle(300)
    expect(calls()).toBe(2)
  })

  it("doesn't connect for panels without a period of their own", async () => {
    poller.register(['A'])
    poller.start(1)
    await settle(3000)
    expect(server.subscriptions).toBe(0)
  })

  describe('panels with a period of their own', () => {
    const polled = (key) =>
      poller.api.get_tlm_values.mock.calls.filter(([keys]) =>
        keys.includes(key),
      ).length

    beforeEach(async () => {
      poller.register(['SLOW'])
      poller.register(['STICK'], { period: 0.1 })
      poller.start(1)
      await settle(900)
      poller.api.get_tlm_values.mockClear()
    })

    it('are streamed instead of polled once their values arrive', async () => {
      expect(server.polls()).toEqual({ 0.1: ['STICK'] })
      expect(server.requests.at(-1).token).toBe('token')
      await settle(1000)
      expect(polled('STICK')).toBe(1)
      server.send(0.1, { STICK: 0.5 })
      expect(poller.values.STICK.value).toBe(0.5)
      await settle(10000)
      expect(polled('STICK')).toBe(1)
      expect(polled('SLOW')).toBe(11)
      server.send(0.1, { STICK: 0.6 })
      expect(poller.values.STICK.value).toBe(0.6)
      // One request for all of it
      expect(server.requests.length).toBe(1)
    })

    it('decode values like the API does', () => {
      server.send(0.1, { STICK: { json_class: 'Float', raw: 'NaN' } })
      expect(poller.values.STICK.value).toBeNaN()
    })

    it("keep a streamed value when a poll's answer comes later", async () => {
      let answer
      poller.api.get_tlm_values.mockImplementationOnce(
        () => new Promise((resolve) => (answer = resolve)),
      )
      await settle(200)
      expect(polled('STICK')).toBe(1)
      server.send(0.1, { STICK: 0.7 })
      answer([
        [5, null],
        [0.1, null],
      ])
      await settle(10)
      expect(poller.values.SLOW.value).toBe(5)
      expect(poller.values.STICK.value).toBe(0.7)
    })

    it('stop when the panel goes away, but not for others with the key', async () => {
      server.send(0.1, { STICK: 0.5 })
      const old = server.requests.at(-1)
      poller.register(['STICK'])
      poller.unregister(['STICK'], { period: 0.1 })
      await settle(2000)
      expect(server.polls()).toEqual({})
      expect(polled('STICK')).toBe(2)
      // On its way when the panel went away
      server.send(0.1, { STICK: 0.9 }, { request: old })
      expect(poller.values.STICK.value).toBe(1)
    })

    it('move along with the keys', async () => {
      server.send(0.1, { STICK: 0.5 })
      poller.replace(['STICK'], ['STICK2'], { period: 0.1 })
      await settle(2000)
      expect(poller.values.STICK).toBeUndefined()
      expect(polled('STICK')).toBe(0)
      expect(server.polls()).toEqual({ 0.1: ['STICK2'] })
    })

    it('have a value when removed and added back at once', async () => {
      server.send(0.1, { STICK: 0.5 })
      poller.unregister(['STICK'], { period: 0.1 })
      poller.register(['STICK'], { period: 0.1 })
      await settle(300)
      expect(poller.values.STICK).toBeDefined()
      await settle(3000)
      expect(polled('STICK')).toBe(1)
    })

    it('are left to the regular poll while there is no connection', async () => {
      server.send(0.1, { STICK: 0.5 })
      server.callbacks.disconnected()
      await settle(3000)
      expect(polled('STICK')).toBe(3)
      server.callbacks.connected()
      expect(server.requests.length).toBe(2)
      server.send(0.1, { STICK: 0.8 })
      expect(poller.values.STICK.value).toBe(0.8)
      await settle(3000)
      expect(polled('STICK')).toBe(3)
    })

    it('are left to the regular poll until a failure is over', async () => {
      vi.spyOn(console, 'error').mockImplementation(() => {})
      server.send(0.1, { STICK: 0.5 })
      const { version } = server.requests.at(-1)
      server.callbacks.received({ version, poll: 0, error: 'down' })
      expect(server.requests.length).toBe(1)
      await settle(200)
      expect(polled('STICK')).toBe(1)
      expect(server.requests.length).toBe(2)
      server.send(0.1, { STICK: 0.8 })
      await settle(3000)
      expect(polled('STICK')).toBe(1)
      expect(poller.values.STICK.value).toBe(0.8)
    })

    it("aren't streamed in playback, on a hidden page or while stopped", async () => {
      server.send(0.1, { STICK: 0.5 })
      poller.setPlaybackTime(new Date(0))
      await settle(1000)
      expect(server.polls()).toEqual({})
      expect(polled('STICK')).toBe(1)
      poller.setPlaybackTime(null)
      expect(server.polls()).toEqual({ 0.1: ['STICK'] })

      page.hidden = true
      page.dispatchEvent(new Event('visibilitychange'))
      expect(server.polls()).toEqual({})
      page.hidden = false
      page.dispatchEvent(new Event('visibilitychange'))
      expect(server.polls()).toEqual({ 0.1: ['STICK'] })

      poller.stop()
      expect(server.polls()).toEqual({})
      page.dispatchEvent(new Event('visibilitychange'))
      expect(server.polls()).toEqual({})
    })

    it('each have their own period, up to 50 times a second', async () => {
      poller.register(['HALF'], { period: 0.5 })
      poller.register(['RARE'], { period: 5 })
      poller.register(['FAST'], { period: 0.02 })
      poller.register(['FASTER'], { period: 0.001 })
      await settle(1000)
      expect(server.polls()).toEqual({
        0.02: ['FAST', 'FASTER'],
        0.1: ['STICK'],
        0.5: ['HALF'],
        5: ['RARE'],
      })
    })

    it('get a shared key as often as the panel which needs it most', async () => {
      poller.register(['STICK'], { period: 5 })
      poller.register(['SLOW'], { period: 5 })
      await settle(1000)
      expect(server.polls()).toEqual({ 0.1: ['STICK'] })
      // Leaves only the panel with 5 seconds
      poller.unregister(['STICK'], { period: 0.1 })
      poller.unregister(['SLOW'])
      await settle(1000)
      expect(server.polls()).toEqual({ 5: ['STICK', 'SLOW'] })
    })

    it("don't ask for items which don't exist", async () => {
      poller.api.get_tlm_available.mockImplementation((keys) =>
        Promise.resolve(keys.map(() => null)),
      )
      poller.register(['NOPE'], { period: 0.1 })
      await settle(1000)
      expect(server.polls()).toEqual({ 0.1: ['STICK'] })
    })

    it('still tick for panels which sample, when all keys are streamed', async () => {
      poller.unregister(['SLOW'])
      server.send(0.1, { STICK: 0.5 })
      const { tick } = poller.clock
      await settle(3000)
      expect(poller.clock.tick).toBe(tick + 3)
      expect(calls()).toBe(0)
    })
  })
})
