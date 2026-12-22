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
import { limitsEventsCsv } from '../limitsEventsCsv'

const HEADER = 'Time,Type,Target,Packet,Item,Old State,New State,Message'
const formatTime = (nsec) => `t${nsec}`

describe('limitsEventsCsv', () => {
  it('writes events oldest first with blanks for missing fields', () => {
    const events = [
      {
        type: 'LIMITS_SET',
        set: 'TVAC',
        time_nsec: 2,
        message: 'Setting Limits Set: TVAC',
      },
      {
        type: 'LIMITS_CHANGE',
        target_name: 'INST',
        packet_name: 'HEALTH_STATUS',
        item_name: 'TEMP1',
        old_limits_state: 'GREEN',
        new_limits_state: 'RED_HIGH',
        time_nsec: 1,
        message: 'INST HEALTH_STATUS TEMP1 = 90 is RED_HIGH (80.0)',
      },
    ]
    expect(limitsEventsCsv(events, formatTime).split('\n')).toEqual([
      HEADER,
      't1,LIMITS_CHANGE,INST,HEALTH_STATUS,TEMP1,GREEN,RED_HIGH,INST HEALTH_STATUS TEMP1 = 90 is RED_HIGH (80.0)',
      't2,LIMITS_SET,,,,,,Setting Limits Set: TVAC',
    ])
    // The table's own array must keep its order
    expect(events[0].time_nsec).toBe(2)
  })

  it('sorts by time when events arrive out of order', () => {
    const events = [
      { type: 'X', time_nsec: 1, message: 'late' },
      { type: 'X', time_nsec: 2, message: 'second' },
      { type: 'X', time_nsec: 2, message: 'first' },
    ]
    expect(limitsEventsCsv(events, formatTime).split('\n')).toEqual([
      HEADER,
      't1,X,,,,,,late',
      't2,X,,,,,,first',
      't2,X,,,,,,second',
    ])
  })

  it('quotes fields with commas, quotes and newlines', () => {
    const events = [{ type: 'X', time_nsec: 1, message: 'a, "b"\nc' }]
    expect(limitsEventsCsv(events, formatTime)).toBe(
      `${HEADER}\nt1,X,,,,,,"a, ""b""\nc"`,
    )
  })
})
