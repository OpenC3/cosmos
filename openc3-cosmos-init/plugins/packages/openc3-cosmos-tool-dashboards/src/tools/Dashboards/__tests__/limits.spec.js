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
import { levelOf, limitLines, limitZones, paddedScale } from '../limits'

const levels = (zones) => zones.map((zone) => zone.level)

describe('limits with undefined (null) red and yellow limits', () => {
  const full = { red_low: 0, yellow_low: 10, yellow_high: 90, red_high: 100 }
  const yellowOnly = {
    red_low: null,
    yellow_low: 10,
    yellow_high: 90,
    red_high: null,
  }
  const highOnly = {
    red_low: null,
    yellow_low: null,
    yellow_high: 60,
    red_high: 80,
  }

  it('scales to the defined limits', () => {
    expect(paddedScale(full)).toEqual({ min: -10, max: 110 })
    expect(paddedScale(yellowOnly)).toEqual({ min: 2, max: 98 })
    // The low side is made up an equal distance below the high limits
    expect(paddedScale(highOnly)).toEqual({ min: 36, max: 84 })
    expect(paddedScale(null)).toBeNull()
    expect(
      paddedScale({
        red_low: null,
        yellow_low: null,
        yellow_high: null,
        red_high: null,
      }),
    ).toBeNull()
  })

  it('colors the zones past undefined limits', () => {
    expect(levels(limitZones(full, -10, 110))).toEqual([
      'critical',
      'caution',
      'normal',
      'caution',
      'critical',
    ])
    expect(levels(limitZones(yellowOnly, 2, 98))).toEqual([
      'caution',
      'caution',
      'normal',
      'caution',
      'caution',
    ])
    const zones = limitZones(highOnly, 36, 84)
    expect(levels(zones)).toEqual([
      'normal',
      'caution',
      'normal',
      'caution',
      'critical',
    ])
    expect(zones.every((zone) => Number.isFinite(zone.from))).toBe(true)
    expect(zones.every((zone) => Number.isFinite(zone.to))).toBe(true)
  })

  it('draws lines only for the defined limits', () => {
    expect(limitLines(highOnly).map((line) => line.key)).toEqual(['rh', 'yh'])
  })

  it('checks values against the defined limits', () => {
    expect(levelOf(-1000, highOnly)).toBe('normal')
    expect(levelOf(70, highOnly)).toBe('caution')
    expect(levelOf(90, highOnly)).toBe('critical')
    expect(levelOf(1000, yellowOnly)).toBe('caution')
  })
})
