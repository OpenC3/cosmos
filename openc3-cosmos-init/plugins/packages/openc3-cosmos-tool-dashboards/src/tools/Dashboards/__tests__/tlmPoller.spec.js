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
  OpenC3Api: class {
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

describe('TlmPoller', () => {
  let poller
  beforeEach(() => {
    vi.useFakeTimers()
    poller = new TlmPoller()
  })
  afterEach(() => {
    poller.stop()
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

  describe('panels with a period of their own', () => {
    const polled = (key) =>
      poller.api.get_tlm_values.mock.calls.filter(([keys]) =>
        keys.includes(key),
      ).length

    beforeEach(async () => {
      poller.register(['SLOW'])
      poller.register(['STICK'], { period: 0.1 })
      poller.start(1)
      await settle(1000)
      poller.api.get_tlm_values.mockClear()
    })

    it('polls them faster than the rest, and in one poll only', async () => {
      await settle(2000)
      expect(polled('STICK')).toBeGreaterThanOrEqual(19)
      expect(polled('SLOW')).toBe(2)
      const together = poller.api.get_tlm_values.mock.calls.some(
        ([keys]) => keys.includes('STICK') && keys.includes('SLOW'),
      )
      expect(together).toBe(false)
    })

    it('stops when the panel goes away, but not for others with the key', async () => {
      poller.register(['STICK'])
      poller.unregister(['STICK'], { period: 0.1 })
      await settle(2000)
      expect(polled('STICK')).toBe(2)
      expect(poller.values.STICK).toBeDefined()
    })

    it('moves along with the keys', async () => {
      poller.replace(['STICK'], ['STICK2'], { period: 0.1 })
      await settle(2000)
      expect(poller.values.STICK).toBeUndefined()
      expect(polled('STICK')).toBe(0)
      expect(polled('STICK2')).toBeGreaterThanOrEqual(8)
    })

    it('leaves it to the regular poll until a failure is over', async () => {
      poller.api.get_tlm_values.mockRejectedValueOnce(new Error('down'))
      vi.spyOn(console, 'error').mockImplementation(() => {})
      await settle(200)
      expect(polled('STICK')).toBe(1)
      await settle(2000)
      expect(polled('STICK')).toBeGreaterThanOrEqual(9)
    })

    it("doesn't run in playback or while stopped", async () => {
      poller.setPlaybackTime(new Date(0))
      await settle(1000)
      expect(polled('STICK')).toBe(1)
      poller.setPlaybackTime(null)
      await settle(1000)
      expect(polled('STICK')).toBeGreaterThanOrEqual(8)
      poller.stop()
      poller.api.get_tlm_values.mockClear()
      await settle(1000)
      expect(calls()).toBe(0)
    })

    it('polls each panel with its own period', async () => {
      poller.register(['HALF'], { period: 0.5 })
      poller.register(['RARE'], { period: 5 })
      await settle(1000)
      poller.api.get_tlm_values.mockClear()
      await settle(10000)
      expect(polled('STICK')).toBe(100)
      expect(polled('HALF')).toBe(20)
      expect(polled('SLOW')).toBe(10)
      expect(polled('RARE')).toBe(2)
    })

    it('polls up to 50 times a second', async () => {
      poller.register(['FAST'], { period: 0.02 })
      poller.register(['FASTER'], { period: 0.001 })
      await settle(1000)
      poller.api.get_tlm_values.mockClear()
      await settle(1000)
      expect(polled('FAST')).toBe(50)
      expect(polled('FASTER')).toBe(50)
    })

    it('polls a shared key as often as the panel which needs it most', async () => {
      poller.register(['STICK'], { period: 5 })
      poller.register(['SLOW'], { period: 5 })
      await settle(2000)
      expect(polled('STICK')).toBeGreaterThanOrEqual(19)
      expect(polled('SLOW')).toBe(2)
      // Leaves only the panel with 5 seconds
      poller.unregister(['STICK'], { period: 0.1 })
      poller.unregister(['SLOW'])
      poller.api.get_tlm_values.mockClear()
      await settle(10000)
      expect(polled('STICK')).toBe(2)
      expect(polled('SLOW')).toBe(2)
    })

    it('gets current values right after playback', async () => {
      poller.register(['RARE'], { period: 3600 })
      await settle(1000)
      poller.setPlaybackTime(new Date(0))
      await settle(1000)
      poller.api.get_tlm_values.mockClear()
      poller.setPlaybackTime(null)
      await settle(100)
      expect(polled('RARE')).toBe(1)
    })

    it('still ticks for panels which sample, when they have every key', async () => {
      poller.unregister(['SLOW'])
      const { tick } = poller.clock
      await settle(3000)
      expect(poller.clock.tick).toBe(tick + 3)
    })
  })
})
