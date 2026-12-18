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

import { describe, expect, it } from 'vitest'
import { PolledItems } from '../polledItems'

// A fake OpenC3Api whose calls stay pending until the test resolves them, so
// the test controls the order responses arrive in
function fakeApi(names = {}) {
  const api = {
    available: [],
    values: [],
    get_tlm_available(items) {
      return new Promise((resolve, reject) => {
        api.available.push({
          items,
          resolve: () =>
            resolve(items.map((item) => (item in names ? names[item] : item))),
          reject,
        })
      })
    },
    get_tlm_values(items) {
      return new Promise((resolve) => {
        api.values.push({ items, resolve })
      })
    },
  }
  return api
}

// Lets the .then() callbacks of resolved promises run
function flush() {
  return new Promise((resolve) => setTimeout(resolve, 0))
}

async function addAll(polled, api, valueIds) {
  for (const valueId of valueIds) {
    polled.add(valueId)
    api.available.at(-1).resolve()
  }
  await flush()
}

describe('PolledItems', () => {
  it('maps values to the items requested when an add resolves mid-poll', async () => {
    const api = fakeApi()
    const polled = new PolledItems(api)
    await addAll(polled, api, ['TGT__PKT__B', 'TGT__PKT__C'])

    const poll = polled.poll()
    await addAll(polled, api, ['TGT__PKT__A'])
    api.values.at(-1).resolve([
      [2, 'YELLOW'],
      [3, 'RED'],
    ])
    const values = await poll

    expect(values).toEqual({
      TGT__PKT__B: [2, 'YELLOW'],
      TGT__PKT__C: [3, 'RED'],
    })
  })
  it('keeps values with their items when adds resolve out of order', async () => {
    const api = fakeApi()
    const polled = new PolledItems(api)
    polled.add('TGT__PKT__A')
    polled.add('TGT__PKT__B')
    api.available[1].resolve()
    api.available[0].resolve()
    await flush()

    const poll = polled.poll()
    const request = api.values.at(-1)
    request.resolve(request.items.map((item) => [item, 'GREEN']))
    const values = await poll

    expect(values['TGT__PKT__A']).toEqual(['TGT__PKT__A', 'GREEN'])
    expect(values['TGT__PKT__B']).toEqual(['TGT__PKT__B', 'GREEN'])
  })

  it('polls a LATEST item by its packet but returns it under the widget name', async () => {
    const api = fakeApi({
      INST__LATEST__TEMP1__CONVERTED: 'INST__HEALTH_STATUS__TEMP1__CONVERTED',
    })
    const polled = new PolledItems(api)
    await addAll(polled, api, ['INST__LATEST__TEMP1__CONVERTED'])

    const poll = polled.poll()
    expect(api.values.at(-1).items).toEqual([
      'INST__HEALTH_STATUS__TEMP1__CONVERTED',
    ])
    api.values.at(-1).resolve([[10, 'RED']])
    expect(await poll).toEqual({ INST__LATEST__TEMP1__CONVERTED: [10, 'RED'] })
  })

  it('looks up and polls an item once however many times it is added', async () => {
    const api = fakeApi()
    const polled = new PolledItems(api)
    // The limits bar shows one item in two subwidgets, and rows mount again
    // as items go in and out of limits
    polled.add('TGT__PKT__A')
    polled.add('TGT__PKT__A')
    polled.add('TGT__PKT__B')
    expect(api.available).toHaveLength(2)
    api.available.forEach((request) => request.resolve())
    await flush()
    polled.add('TGT__PKT__A')
    expect(api.available).toHaveLength(2)

    polled.poll()
    expect(api.values.at(-1).items).toEqual(['TGT__PKT__A', 'TGT__PKT__B'])
  })
  it('retries a lookup that failed when the item is added again', async () => {
    const api = fakeApi()
    const polled = new PolledItems(api)
    polled.add('TGT__PKT__A')
    api.available.at(-1).reject(new Error('timeout'))
    await flush()

    polled.add('TGT__PKT__A')
    expect(api.available).toHaveLength(2)
    api.available.at(-1).resolve()
    await flush()

    polled.poll()
    expect(api.values.at(-1).items).toEqual(['TGT__PKT__A'])
  })

  it('stops polling items whose row is no longer listed', async () => {
    const api = fakeApi()
    const polled = new PolledItems(api)
    // A limits bar row adds FORMATTED and CONVERTED, and item names can
    // contain __
    await addAll(polled, api, [
      'TGT__PKT__A__FORMATTED',
      'TGT__PKT__A__CONVERTED',
      'TGT__PKT__MY__ITEM__FORMATTED',
      'TGT__PKT__B__FORMATTED',
    ])

    const dropped = polled.retain(new Set(['TGT__PKT__MY__ITEM']))
    expect(dropped).toEqual([
      'TGT__PKT__A__FORMATTED',
      'TGT__PKT__A__CONVERTED',
      'TGT__PKT__B__FORMATTED',
    ])
    polled.poll()
    expect(api.values.at(-1).items).toEqual(['TGT__PKT__MY__ITEM__FORMATTED'])
  })

  it('ignores a lookup that answers after its row was dropped', async () => {
    const api = fakeApi()
    const polled = new PolledItems(api)
    await addAll(polled, api, ['TGT__PKT__A__FORMATTED'])

    polled.add('TGT__PKT__B__FORMATTED')
    polled.retain(new Set(['TGT__PKT__A']))
    api.available.at(-1).resolve()
    await flush()

    polled.poll()
    expect(api.values.at(-1).items).toEqual(['TGT__PKT__A__FORMATTED'])
  })

  it('polls an item again when its row comes back', async () => {
    const api = fakeApi()
    const polled = new PolledItems(api)
    await addAll(polled, api, ['TGT__PKT__A__FORMATTED'])
    polled.retain(new Set())

    await addAll(polled, api, ['TGT__PKT__A__FORMATTED'])
    expect(api.available).toHaveLength(2)
    polled.poll()
    expect(api.values.at(-1).items).toEqual(['TGT__PKT__A__FORMATTED'])
  })

  it('keeps a re-added item when the lookup from before it was dropped fails', async () => {
    const api = fakeApi()
    const polled = new PolledItems(api)
    polled.add('TGT__PKT__A__FORMATTED')
    polled.retain(new Set())
    polled.add('TGT__PKT__A__FORMATTED')

    api.available[0].reject(new Error('timeout'))
    api.available[1].resolve()
    await flush()

    polled.poll()
    expect(api.values.at(-1).items).toEqual(['TGT__PKT__A__FORMATTED'])
    expect(polled.retain(new Set())).toEqual(['TGT__PKT__A__FORMATTED'])
  })

  it('leaves out values for items dropped mid-poll', async () => {
    const api = fakeApi()
    const polled = new PolledItems(api)
    await addAll(polled, api, [
      'TGT__PKT__A__FORMATTED',
      'TGT__PKT__B__FORMATTED',
    ])

    const poll = polled.poll()
    polled.retain(new Set(['TGT__PKT__B']))
    api.values.at(-1).resolve([
      [1, 'RED'],
      [2, 'GREEN'],
    ])

    expect(await poll).toEqual({ TGT__PKT__B__FORMATTED: [2, 'GREEN'] })
  })

  it('does not poll an item that does not exist', async () => {
    const api = fakeApi({ TGT__PKT__NOPE: null })
    const polled = new PolledItems(api)
    await addAll(polled, api, ['TGT__PKT__A', 'TGT__PKT__NOPE'])

    polled.poll()
    expect(api.values.at(-1).items).toEqual(['TGT__PKT__A'])
  })
})
