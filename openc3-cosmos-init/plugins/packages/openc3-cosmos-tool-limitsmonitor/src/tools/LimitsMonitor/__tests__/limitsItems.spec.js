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
  findItem,
  isIgnored,
  limitsCounts,
  mergeOutOfLimits,
  overallState,
} from '../limitsItems'

function row(key, limitsState) {
  return { key, limitsState }
}

describe('findItem', () => {
  it('matches the exact item, not one whose name starts the same', () => {
    const items = [row('INST__HEALTH__TEMP10', 'RED')]
    expect(findItem(items, 'INST__HEALTH__TEMP1')).toBe(-1)
    expect(findItem(items, 'INST__HEALTH__TEMP10')).toBe(0)
    expect(findItem(items, 'INST__HEALTH__TEMP')).toBe(-1)
    expect(findItem(items, 'INST__HEALT')).toBe(-1)
  })
})

describe('isIgnored', () => {
  it('matches an ignored item exactly', () => {
    expect(isIgnored(['INST__HEALTH__TEMP1'], 'INST__HEALTH__TEMP1')).toBe(true)
    expect(isIgnored(['INST__HEALTH__TEMP1'], 'INST__HEALTH__TEMP10')).toBe(
      false,
    )
    expect(isIgnored(['NST__HEALTH__TEMP1'], 'INST__HEALTH__TEMP1')).toBe(false)
  })

  it('matches every item in an ignored packet, and only that packet', () => {
    expect(isIgnored(['INST__PKT1'], 'INST__PKT1__TEMP1')).toBe(true)
    expect(isIgnored(['INST__PKT1'], 'INST__PKT10__TEMP1')).toBe(false)
    expect(isIgnored(['INST__PKT'], 'INST__PKT1__TEMP1')).toBe(false)
    expect(isIgnored([], 'INST__PKT1__TEMP1')).toBe(false)
  })
})

describe('limitsCounts', () => {
  it('counts the red and yellow items', () => {
    expect(limitsCounts([], [])).toEqual({ red: 0, yellow: 0 })
    const items = [
      row('A__B__C', 'RED_HIGH'),
      row('A__B__D', 'RED'),
      row('A__B__E', 'YELLOW_LOW'),
      row('A__B__F', 'YELLOW'),
      row('A__B__G', 'YELLOW_HIGH'),
      row('A__B__H', 'GREEN'),
      row('A__B__I', 'BLUE'),
      row('A__B__J', undefined),
    ]
    expect(limitsCounts(items, [])).toEqual({ red: 2, yellow: 3 })
  })

  it('leaves out ignored items and packets', () => {
    const items = [
      row('A__B__C', 'RED'),
      row('A__B__D', 'YELLOW'),
      row('A__X__E', 'RED_LOW'),
    ]
    expect(limitsCounts(items, ['A__B__C'])).toEqual({ red: 1, yellow: 1 })
    expect(limitsCounts(items, ['A__X'])).toEqual({ red: 1, yellow: 1 })
  })
})

describe('overallState', () => {
  it('is the worst state of the items', () => {
    expect(overallState([], [])).toBe('GREEN')
    expect(overallState([row('A__B__C', 'GREEN')], [])).toBe('GREEN')
    expect(
      overallState([row('A__B__C', 'YELLOW_LOW'), row('A__B__D', 'GREEN')], []),
    ).toBe('YELLOW')
    expect(
      overallState([row('A__B__C', 'YELLOW'), row('A__B__D', 'RED_HIGH')], []),
    ).toBe('RED')
  })

  it('uses the limits state, not the item name', () => {
    expect(overallState([row('A__B__REDUNDANT', 'GREEN')], [])).toBe('GREEN')
    expect(overallState([row('A__B__YELLOWSTONE', 'GREEN')], [])).toBe('GREEN')
  })

  it('skips ignored items', () => {
    const items = [row('A__B__TEMP1', 'RED'), row('A__B__TEMP10', 'YELLOW')]
    expect(overallState(items, ['A__B__TEMP1'])).toBe('YELLOW')
    expect(overallState(items, ['A__B'])).toBe('GREEN')
  })
})

describe('mergeOutOfLimits', () => {
  // A new row from a get_out_of_limits item, stamped with the reload time
  function newRow(item) {
    return { key: item.slice(0, 3).join('__'), limitsState: item[3], new: true }
  }

  it('keeps rows for items back in limits so the operator can review them', () => {
    const rows = [
      { key: 'A__B__TEMP1', limitsState: 'RED', timestamp: 't1' },
      { key: 'A__B__TEMP2', limitsState: 'GREEN_HIGH', timestamp: 't2' },
    ]
    expect(mergeOutOfLimits(rows, [], [], newRow)).toEqual([
      { key: 'A__B__TEMP1', limitsState: 'GREEN', timestamp: 't1' },
      { key: 'A__B__TEMP2', limitsState: 'GREEN_HIGH', timestamp: 't2' },
    ])
  })

  it('updates the state of rows still out of limits and keeps their time', () => {
    const rows = [
      { key: 'A__B__TEMP1', limitsState: 'YELLOW', timestamp: 't1' },
    ]
    expect(
      mergeOutOfLimits(rows, [['A', 'B', 'TEMP1', 'RED_LOW']], [], newRow),
    ).toEqual([{ key: 'A__B__TEMP1', limitsState: 'RED_LOW', timestamp: 't1' }])
  })

  it('adds rows for items newly out of limits', () => {
    const rows = [{ key: 'A__B__TEMP1', limitsState: 'RED', timestamp: 't1' }]
    expect(
      mergeOutOfLimits(
        rows,
        [
          ['A', 'B', 'TEMP1', 'RED'],
          ['A', 'B', 'TEMP10', 'YELLOW'],
        ],
        [],
        newRow,
      ),
    ).toEqual([
      { key: 'A__B__TEMP1', limitsState: 'RED', timestamp: 't1' },
      { key: 'A__B__TEMP10', limitsState: 'YELLOW', new: true },
    ])
  })

  it('leaves out ignored items', () => {
    const rows = [{ key: 'A__B__TEMP1', limitsState: 'RED', timestamp: 't1' }]
    const loaded = [
      ['A', 'B', 'TEMP1', 'RED'],
      ['A', 'C', 'TEMP2', 'RED'],
    ]
    expect(mergeOutOfLimits(rows, loaded, ['A__B__TEMP1'], newRow)).toEqual([
      { key: 'A__C__TEMP2', limitsState: 'RED', new: true },
    ])
    expect(mergeOutOfLimits(rows, loaded, ['A__C'], newRow)).toEqual(rows)
  })
})
