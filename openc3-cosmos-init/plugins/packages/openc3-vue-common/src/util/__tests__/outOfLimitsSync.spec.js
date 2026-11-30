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

import { describe, expect, it, vi } from 'vitest'
import { OutOfLimitsSync } from '../outOfLimitsSync'

function message(event) {
  return { event: JSON.stringify(event) }
}

function change(item, state) {
  return message({
    type: 'LIMITS_CHANGE',
    target_name: 'TGT',
    packet_name: 'PKT',
    item_name: item,
    new_limits_state: state,
  })
}

const TRIMMED = message({ type: 'LIMITS_EVENTS_TRIMMED', message: 'missed' })

// A load the test resolves by hand
function deferred() {
  let resolve, reject
  const promise = new Promise((res, rej) => {
    resolve = res
    reject = rej
  })
  return { promise, resolve, reject }
}

// Records reset and apply calls in order
function setup() {
  const loads = []
  const calls = []
  const onError = vi.fn()
  const sync = new OutOfLimitsSync({
    load: () => {
      const load = deferred()
      loads.push(load)
      return load.promise
    },
    reset: (items) => calls.push(['reset', items]),
    apply: (event) => calls.push(['apply', event.item_name || event.type]),
    onError,
  })
  return { sync, loads, calls, onError }
}

describe('OutOfLimitsSync', () => {
  it('applies events when not loading', () => {
    const { sync, loads, calls } = setup()
    sync.handleMessages([change('A', 'RED'), message({ type: 'LIMITS_SET' })])
    expect(loads.length).toBe(0)
    expect(calls).toEqual([
      ['apply', 'A'],
      ['apply', 'LIMITS_SET'],
    ])
  })

  it('reloads when events were trimmed and holds the events after it', async () => {
    const { sync, loads, calls } = setup()
    sync.handleMessages([change('A', 'RED'), TRIMMED, change('B', 'RED')])
    sync.handleMessages([change('C', 'RED')])
    expect(loads.length).toBe(1)
    expect(calls).toEqual([['apply', 'A']])

    loads[0].resolve([['TGT', 'PKT', 'X', 'RED']])
    await vi.waitFor(() => expect(calls.length).toBe(4))
    expect(calls).toEqual([
      ['apply', 'A'],
      ['reset', [['TGT', 'PKT', 'X', 'RED']]],
      ['apply', 'B'],
      ['apply', 'C'],
    ])

    // Back to applying events directly
    sync.handleMessages([change('D', 'RED')])
    expect(calls.at(-1)).toEqual(['apply', 'D'])
  })

  it('holds events during the initial load', async () => {
    const { sync, loads, calls } = setup()
    const done = sync.reload()
    sync.handleMessages([change('A', 'RED')])
    expect(calls).toEqual([])
    loads[0].resolve([])
    await done
    expect(calls).toEqual([
      ['reset', []],
      ['apply', 'A'],
    ])
  })

  it('reloads again when a held event says more were trimmed', async () => {
    const { sync, loads, calls } = setup()
    const first = sync.reload()
    sync.handleMessages([TRIMMED, change('A', 'RED')])
    loads[0].resolve([])
    await first
    // The held TRIMMED started a second load which holds A
    expect(loads.length).toBe(2)
    expect(calls).toEqual([['reset', []]])
    loads[1].resolve([['TGT', 'PKT', 'Y', 'RED']])
    await vi.waitFor(() => expect(calls.length).toBe(3))
    expect(calls.slice(1)).toEqual([
      ['reset', [['TGT', 'PKT', 'Y', 'RED']]],
      ['apply', 'A'],
    ])
  })

  it('only applies the latest reload', async () => {
    const { sync, loads, calls } = setup()
    const first = sync.reload()
    sync.handleMessages([change('A', 'RED')])
    const second = sync.reload()
    loads[0].resolve([['TGT', 'PKT', 'OLD', 'RED']])
    await first
    expect(calls).toEqual([])
    loads[1].resolve([['TGT', 'PKT', 'NEW', 'RED']])
    await second
    expect(calls).toEqual([
      ['reset', [['TGT', 'PKT', 'NEW', 'RED']]],
      ['apply', 'A'],
    ])
  })

  it('keeps the list and applies held events when a load fails', async () => {
    const { sync, loads, calls, onError } = setup()
    const done = sync.reload()
    sync.handleMessages([change('A', 'RED')])
    const error = new Error('down')
    loads[0].reject(error)
    await done
    expect(onError).toHaveBeenCalledWith(error)
    expect(calls).toEqual([['apply', 'A']])
  })

  it('drops a reload in progress when stopped', async () => {
    const { sync, loads, calls } = setup()
    const done = sync.reload()
    sync.handleMessages([change('A', 'RED')])
    sync.stop()
    loads[0].resolve([['TGT', 'PKT', 'X', 'RED']])
    await done
    expect(calls).toEqual([])
  })
})
