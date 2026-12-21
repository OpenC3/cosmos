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
import {
  LATEST_MAX_ITEMS,
  latestListsAll,
  latestSelectionSearch,
  selectLatestItems,
} from '../latestItems'

function itemNames(count, prefix = 'ITEM') {
  return Array.from({ length: count }, (_, index) => `${prefix}${index}`)
}

// Calls selectLatestItems with a plain substring search standing in for
// tokenizedSearch
function select(names, { search = '', pinned = [], hidden = [] } = {}) {
  return selectLatestItems({
    names,
    nameSet: new Set(names),
    search,
    pinned,
    hidden: new Set(hidden),
    find: (text) => names.filter((name) => name.includes(text)),
  })
}

describe('latestListsAll', () => {
  it('polls every item up to LATEST_MAX_ITEMS', () => {
    expect(latestListsAll(0)).toBe(true)
    expect(latestListsAll(LATEST_MAX_ITEMS)).toBe(true)
    expect(latestListsAll(LATEST_MAX_ITEMS + 1)).toBe(false)
  })
})

describe('latestSelectionSearch', () => {
  const large = LATEST_MAX_ITEMS + 1

  it('ignores the search on a small target', () => {
    expect(latestSelectionSearch('TEMP1', 100)).toBe('')
  })

  it('needs 3 characters on a large target', () => {
    expect(latestSelectionSearch('TE', large)).toBe('')
    expect(latestSelectionSearch(' TEM ', large)).toBe('TEM')
    expect(latestSelectionSearch(null, large)).toBe('')
  })
})

describe('selectLatestItems', () => {
  it('polls every item of a small target without a search', () => {
    const names = itemNames(LATEST_MAX_ITEMS)
    const result = select(names)
    expect(result.itemNames).toEqual(names)
    expect(result.shownCount).toBe(result.matchCount)
  })

  it('polls nothing on a large target without a search', () => {
    const result = select(itemNames(LATEST_MAX_ITEMS + 1))
    expect(result).toEqual({ itemNames: [], matchCount: 0, shownCount: 0 })
  })

  it('still polls pinned items on a large target without a search', () => {
    const result = select(itemNames(LATEST_MAX_ITEMS + 1), {
      pinned: ['ITEM5', 'GONE'],
    })
    expect(result.itemNames).toEqual(['ITEM5'])
  })

  it('polls at most LATEST_MAX_ITEMS matches on a large target', () => {
    const names = itemNames(3000)
    const result = select(names, { search: 'ITEM' })
    expect(result.itemNames).toEqual(names.slice(0, LATEST_MAX_ITEMS))
    expect(result.matchCount).toBe(3000)
    expect(result.shownCount).toBe(LATEST_MAX_ITEMS)
  })

  it('counts pinned matches as shown, beyond the cap', () => {
    const names = itemNames(3000)
    const result = select(names, { search: 'ITEM', pinned: ['ITEM2999'] })
    expect(result.itemNames).toHaveLength(LATEST_MAX_ITEMS + 1)
    expect(result.itemNames[0]).toBe('ITEM2999')
    expect(result.matchCount).toBe(3000)
    expect(result.shownCount).toBe(LATEST_MAX_ITEMS + 1)
  })

  it('leaves hidden items out before applying the cap', () => {
    const hidden = itemNames(LATEST_MAX_ITEMS, 'TEMP')
    const names = hidden.concat(['TEMP_VISIBLE'], itemNames(500, 'OTHER'))
    const result = select(names, { search: 'TEMP', hidden })
    expect(result.itemNames).toEqual(['TEMP_VISIBLE'])
    expect(result.matchCount).toBe(1)
    expect(result.shownCount).toBe(1)
  })

  it('leaves hidden items out on a small target', () => {
    const result = select(['A', 'B', 'C'], { hidden: ['B'] })
    expect(result.itemNames).toEqual(['A', 'C'])
  })
})
