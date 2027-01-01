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
import { AGING_MIN, AGING_START, AGING_UPDATES, agingLevel } from '../aging'

describe('agingLevel', () => {
  it('starts bright when the value just changed', () => {
    expect(agingLevel(0)).toBe(AGING_START)
  })

  it('fades on every update until it reaches the minimum', () => {
    expect(agingLevel(1)).toBeLessThan(AGING_START)
    expect(agingLevel(AGING_UPDATES - 1)).toBeGreaterThan(AGING_MIN)
    expect(agingLevel(AGING_UPDATES)).toBe(AGING_MIN)
    expect(agingLevel(AGING_UPDATES + 100)).toBe(AGING_MIN)
  })
})
