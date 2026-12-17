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
  customLimitsDescription,
  customLimitsSets,
  fillLimitsForBar,
  limitsDescription,
  numericLimitsSettings,
} from '../limitsDisplay'

describe('fillLimitsForBar', () => {
  it('leaves fully defined limits alone', () => {
    expect(fillLimitsForBar([-80, -70, 60, 80, -20, 20])).toEqual({
      limits: [-80, -70, 60, 80, -20, 20],
      lowEdge: 'red',
      highEdge: 'red',
    })
  })

  it('draws yellow to the edge without red limits', () => {
    expect(fillLimitsForBar([null, -70, 60, null])).toEqual({
      limits: [-70, -70, 60, 60],
      lowEdge: 'yellow',
      highEdge: 'yellow',
    })
  })

  it('draws no yellow without yellow limits', () => {
    expect(fillLimitsForBar([-80, null, null, 80])).toEqual({
      limits: [-80, -80, 80, 80],
      lowEdge: 'red',
      highEdge: 'red',
    })
  })

  it('draws green to the edge on a side without limits', () => {
    expect(fillLimitsForBar([null, null, 60, 80])).toEqual({
      limits: [40, 40, 60, 80],
      lowEdge: 'green',
      highEdge: 'red',
    })
    expect(fillLimitsForBar([-80, -70, null, null, -60, -50])).toEqual({
      limits: [-80, -70, -20, -20, -60, -50],
      lowEdge: 'red',
      highEdge: 'green',
    })
  })

  it('makes up a range for a single limit', () => {
    expect(fillLimitsForBar([null, null, null, 80]).limits).toEqual([
      0, 0, 80, 80,
    ])
    expect(fillLimitsForBar([0, null, null, null]).limits).toEqual([0, 0, 1, 1])
  })
})

describe('limitsDescription', () => {
  it('describes the defined limits', () => {
    expect(limitsDescription([-80, -70, 60, 80])).toBe(
      'RL/-80 YL/-70 YH/60 RH/80',
    )
    expect(limitsDescription([null, -70, 60, null, -20, 20])).toBe(
      'YL/-70 YH/60 GL/-20 GH/20',
    )
  })
})

describe('customLimitsDescription', () => {
  it('describes custom limits with their parameters', () => {
    expect(
      customLimitsDescription({
        custom: 'TempRiseLimits',
        filename: 'temp_rise_limits.rb',
        params: ['4.0', '5.5', '60'],
      }),
    ).toBe('CUSTOM TempRiseLimits 4.0 5.5 60')
    expect(customLimitsDescription({ custom: 'MyLimits', params: [] })).toBe(
      'CUSTOM MyLimits',
    )
    expect(customLimitsDescription({ custom: 'MyLimits' })).toBe(
      'CUSTOM MyLimits',
    )
  })
})

describe('customLimitsSets', () => {
  it('lists the limits sets with custom limits', () => {
    expect(
      customLimitsSets({
        enabled: true,
        persistence_setting: 1,
        DEFAULT: { red_low: 1, yellow_low: 2, yellow_high: 3, red_high: 4 },
        TVAC: { custom: 'TempRiseLimits', params: [] },
      }),
    ).toEqual(['TVAC'])
    expect(customLimitsSets(undefined)).toEqual([])
    expect(customLimitsSets(null)).toEqual([])
  })
})

describe('numericLimitsSettings', () => {
  it('returns the numeric limits sets like get_limits', () => {
    expect(
      numericLimitsSettings({
        enabled: true,
        persistence_setting: 1,
        DEFAULT: {
          red_low: -80,
          yellow_low: -70,
          yellow_high: 60,
          red_high: 80,
          green_low: -20,
          green_high: 20,
        },
        TVAC: {
          red_low: -80,
          yellow_low: -30,
          yellow_high: 30,
          red_high: 80,
        },
        SAFE: { custom: 'TempRiseLimits', filename: 'x.rb', params: [] },
      }),
    ).toEqual({
      DEFAULT: [-80, -70, 60, 80, -20, 20],
      TVAC: [-80, -30, 30, 80],
    })
  })

  it('returns an empty object without limits', () => {
    expect(numericLimitsSettings(undefined)).toEqual({})
    expect(numericLimitsSettings(null)).toEqual({})
  })
})
