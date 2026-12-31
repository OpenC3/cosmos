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

import { describe, expect, it, vi } from 'vitest'
import { splitParameters } from '../screenCompleter'

vi.mock('@openc3/js-common/services', () => ({ Api: {}, OpenC3Api: class {} }))

describe('splitParameters', () => {
  it.each([
    ['', ['']],
    ['LABELVALUE', ['LABELVALUE']],
    ['LABELVALUE INST ', ['LABELVALUE', 'INST', '']],
    ['LABELVALUE  INST', ['LABELVALUE', '', 'INST']],
    [
      'LABEL <Number of characters> 12',
      ['LABEL', '<Number of characters>', '12'],
    ],
    ['LABEL <Number of', ['LABEL', '<Number', 'of']],
    ['LABEL <a b> <c d>', ['LABEL', '<a b>', '<c d>']],
  ])('splits %j', (line, expected) => {
    expect(splitParameters(line)).toEqual(expected)
  })

  it('splits a very long line quickly', () => {
    const start = performance.now()
    expect(splitParameters(' '.repeat(200000))).toHaveLength(200001)
    expect(performance.now() - start).toBeLessThan(2000)
  })
})
