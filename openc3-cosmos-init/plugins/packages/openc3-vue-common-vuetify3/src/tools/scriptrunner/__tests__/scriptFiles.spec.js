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
import { searchProcedures, toProcedure } from '../scriptFiles'

vi.mock('@openc3/js-common/services', () => ({ Api: {} }))

const items = [
  'INST/procedures/my_test_suite.rb',
  'INST/procedures/test.py',
  'INST2/procedures/collect.rb',
].map(toProcedure)
const search = (query) => searchProcedures(items, query).map((i) => i.path)

describe('searchProcedures', () => {
  it('ranks the best match first', () => {
    expect(search('test')).toEqual([
      'INST/procedures/test.py',
      'INST/procedures/my_test_suite.rb',
    ])
  })

  it('needs every word to match', () => {
    expect(search('collect inst2')).toEqual(['INST2/procedures/collect.rb'])
    expect(search('collect nothing')).toEqual([])
  })

  it('returns everything for an empty query', () => {
    expect(search('')).toHaveLength(3)
  })
})
