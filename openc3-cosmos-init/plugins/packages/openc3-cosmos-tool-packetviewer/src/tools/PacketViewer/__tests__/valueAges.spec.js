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
import { ValueAges } from '../valueAges'

describe('ValueAges', () => {
  it('counts the updates since a value changed', () => {
    const ages = new ValueAges()
    expect(ages.update('TEMP1', 10)).toBe(0)
    expect(ages.update('TEMP1', 10)).toBe(1)
    expect(ages.update('TEMP1', 10)).toBe(2)
    expect(ages.update('TEMP1', 11)).toBe(0)
    expect(ages.update('TEMP1', 11)).toBe(1)
  })

  it('tracks each item separately', () => {
    const ages = new ValueAges()
    ages.update('TEMP1', 10)
    ages.update('TEMP2', 10)
    expect(ages.update('TEMP1', 10)).toBe(1)
    expect(ages.update('TEMP2', 20)).toBe(0)
  })

  it('treats a missing value as a value', () => {
    const ages = new ValueAges()
    expect(ages.update('TEMP1', null)).toBe(0)
    expect(ages.update('TEMP1', null)).toBe(1)
    expect(ages.update('TEMP1', 0)).toBe(0)
  })

  it('compares the contents of arrays and objects', () => {
    const ages = new ValueAges()
    const block = (raw) => ({ json_class: 'String', raw })
    ages.update('ARY', [1, 2])
    ages.update('BLOCK', block([1, 2]))
    expect(ages.update('ARY', [1, 2])).toBe(1)
    expect(ages.update('BLOCK', block([1, 2]))).toBe(1)
    expect(ages.update('ARY', [1, 3])).toBe(0)
    expect(ages.update('BLOCK', block([1, 3]))).toBe(0)
  })

  it('starts over once cleared', () => {
    const ages = new ValueAges()
    ages.update('TEMP1', 10)
    ages.update('TEMP1', 10)
    ages.clear()
    expect(ages.update('TEMP1', 10)).toBe(0)
  })
})
