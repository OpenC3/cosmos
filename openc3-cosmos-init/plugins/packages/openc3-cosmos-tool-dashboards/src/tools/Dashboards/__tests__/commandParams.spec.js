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
import { sentValues, startValues } from '../panels/commandParams'

const PARAMS = [
  { name: 'SPEED', type: 'FLOAT', default: 1.5 },
  { name: 'COUNT', type: 'UINT', required: true, default: 7 },
  {
    name: 'MODE',
    type: 'UINT',
    default: 1,
    states: { SLOW: { value: 0 }, FAST: { value: 1 } },
  },
  { name: 'LABEL', type: 'STRING', default: null },
]

describe('the fields of a command', () => {
  it('start with the presets or the defaults', () => {
    expect(startValues(PARAMS)).toEqual({
      SPEED: '1.5',
      // Has to be entered
      COUNT: '',
      MODE: 'FAST',
      LABEL: '',
    })
    expect(startValues(PARAMS, { COUNT: '3', MODE: 'SLOW' })).toMatchObject({
      COUNT: '3',
      MODE: 'SLOW',
    })
  })

  it('are sent as the type of the parameter', () => {
    expect(
      sentValues(PARAMS, {
        SPEED: '-2.5',
        COUNT: '0x10',
        MODE: 'SLOW',
        LABEL: '"12"',
      }),
    ).toEqual({ SPEED: -2.5, COUNT: 16, MODE: 'SLOW', LABEL: '12' })
  })

  it('leave out empty ones, unless they are required', () => {
    expect(sentValues(PARAMS, { SPEED: '', COUNT: '1' })).toEqual({ COUNT: 1 })
    expect(() => sentValues(PARAMS, startValues(PARAMS))).toThrow(
      'COUNT is required',
    )
  })
})
