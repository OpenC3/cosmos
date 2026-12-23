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
import { searchLogMessages } from '../logMessagesSearch'

const log = (level, microservice_name, message) => ({
  timestamp: '2026-12-21 10:00:00.000',
  level,
  microservice_name,
  message,
})
const DECOM = 'DEFAULT__DECOM__INST'
const redLow = log('ERROR', DECOM, 'INST HEALTH_STATUS TEMP1 = -90 is RED_LOW')
const red = log('ERROR', DECOM, 'INST HEALTH_STATUS GROUND1STATUS = 0 is RED')
const yellow = log(
  'WARN',
  DECOM,
  'INST HEALTH_STATUS TEMP2 = 65 is YELLOW_HIGH',
)
const green = log('INFO', DECOM, 'INST HEALTH_STATUS TEMP3 = 0 is GREEN')
const greenLow = log('INFO', DECOM, 'INST HEALTH_STATUS TEMP4 = 0 is GREEN_LOW')
const otherRed = log('ERROR', DECOM, 'INST PARAMS VALUE2 = 1 is RED')
const connect = log(
  'INFO',
  'DEFAULT__INTERFACE__INST_INT',
  'Connection Success',
)
const messages = [redLow, otherRed, green, red, connect, yellow, greenLow]

describe('searchLogMessages', () => {
  it('lists the RED limits of a packet, in the order they came in', () => {
    expect(searchLogMessages(messages, 'HEALTH_STATUS RED')).toEqual([
      redLow,
      red,
    ])
    expect(searchLogMessages(messages, ' red  health ')).toEqual([redLow, red])
  })

  it('does not list other limits states when the one typed is missing', () => {
    const noRed = [green, yellow, greenLow]
    for (const search of ['RED', 'HEALTH_STATUS RED', 'temp red_low']) {
      expect(searchLogMessages(noRed, search)).toEqual([])
    }
  })

  it('matches words across columns', () => {
    expect(searchLogMessages(messages, 'error params')).toEqual([otherRed])
    expect(searchLogMessages(messages, 'inst_int success')).toEqual([connect])
  })

  it('allows typos when nothing matches as typed', () => {
    expect(searchLogMessages(messages, 'conection sucess')).toEqual([connect])
  })

  it('returns every message for a blank search', () => {
    // Clearing the search field sets it to null
    for (const search of ['', '  ', null]) {
      expect(searchLogMessages(messages, search)).toBe(messages)
    }
  })
})
