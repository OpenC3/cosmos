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
      return new Promise((resolve) => {
        api.available.push({
          items,
          resolve: () =>
            resolve(items.map((item) => (item in names ? names[item] : item))),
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
  it('keeps the other items when a delete arrives before its add resolves', async () => {
    const api = fakeApi()
    const polled = new PolledItems(api)
    await addAll(polled, api, ['INST__HEALTH__TEMP1', 'INST__HEALTH__TEMP2'])

    // A row mounts and unmounts before get_tlm_available answers
    polled.add('INST__HEALTH__TEMP3')
    polled.delete('INST__HEALTH__TEMP3')
    api.available.at(-1).resolve()
    await flush()

    polled.poll()
    expect(api.values.at(-1).items).toEqual([
      'INST__HEALTH__TEMP1',
      'INST__HEALTH__TEMP2',
    ])
  })

  it('maps values to the items requested when a delete happens mid-poll', async () => {
    const api = fakeApi()
    const polled = new PolledItems(api)
    await addAll(polled, api, ['TGT__PKT__A', 'TGT__PKT__B', 'TGT__PKT__C'])

    const poll = polled.poll()
    polled.delete('TGT__PKT__A')
    api.values.at(-1).resolve([
      [1, 'GREEN'],
      [2, 'YELLOW'],
      [3, 'RED'],
    ])
    const values = await poll

    expect(values['TGT__PKT__B']).toEqual([2, 'YELLOW'])
    expect(values['TGT__PKT__C']).toEqual([3, 'RED'])
    expect(Object.keys(values)).not.toContain('undefined')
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

  it('polls an item until every widget showing it is deleted', async () => {
    const api = fakeApi()
    const polled = new PolledItems(api)
    // The limits bar shows one item in two subwidgets
    await addAll(polled, api, ['TGT__PKT__A', 'TGT__PKT__A', 'TGT__PKT__B'])

    polled.delete('TGT__PKT__A')
    polled.poll()
    expect(api.values.at(-1).items).toContain('TGT__PKT__A')

    polled.delete('TGT__PKT__A')
    polled.poll()
    expect(api.values.at(-1).items).toEqual(['TGT__PKT__B'])
  })

  it('ignores a delete for an item it never added', async () => {
    const api = fakeApi()
    const polled = new PolledItems(api)
    await addAll(polled, api, ['TGT__PKT__A'])

    polled.delete('TGT__PKT__Z')
    polled.poll()
    expect(api.values.at(-1).items).toEqual(['TGT__PKT__A'])
  })

  it('does not poll an item that does not exist', async () => {
    const api = fakeApi({ TGT__PKT__NOPE: null })
    const polled = new PolledItems(api)
    await addAll(polled, api, ['TGT__PKT__A', 'TGT__PKT__NOPE'])

    polled.poll()
    expect(api.values.at(-1).items).toEqual(['TGT__PKT__A'])
  })
})
