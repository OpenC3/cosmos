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
import { findItem, isIgnored, overallState } from '../limitsItems'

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
