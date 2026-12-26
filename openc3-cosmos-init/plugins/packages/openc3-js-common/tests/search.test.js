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

import assert from 'node:assert/strict'
import { test } from 'node:test'
import { tokenizedSearch } from '../src/utils/search.js'

// Some of the INST HEALTH_STATUS items
const rows = [
  'TEMP1',
  'TEMP2',
  'TEMP1HIGH',
  'TEMP1MAX',
  'TEMP1MIN',
  'TEMP1MEAN',
  'TEMP1_MICRO',
  'TEMP1_MEGA',
  'GROUND1STATUS',
].map((name) => ({ name }))

const search = (query) =>
  tokenizedSearch(rows, query, 'name').map((row) => row.name)

test('lists every name containing the search, full name first', () => {
  // TEMP2 is one typo away from temp1 so it's left out
  assert.deepEqual(search('  temp1  '), [
    'TEMP1',
    'TEMP1HIGH',
    'TEMP1MAX',
    'TEMP1MIN',
    'TEMP1MEAN',
    'TEMP1_MICRO',
    'TEMP1_MEGA',
  ])
  const items = ['ITEM10', 'ITEM100', 'ITEM2', 'ITEM1'].map((name) => ({
    name,
  }))
  assert.deepEqual(
    tokenizedSearch(items, 'item1', 'name').map((row) => row.name),
    ['ITEM1', 'ITEM10', 'ITEM100'],
  )
})

test('leaves out typo matches when something matches as typed', () => {
  // TEMP1HIGH and TEMP1_MEGA are each a typo away from temp1m
  assert.deepEqual(search('temp1m'), ['TEMP1MAX', 'TEMP1MIN', 'TEMP1MEAN'])
  assert.deepEqual(search('mega temp'), ['TEMP1_MEGA'])
})

test('allows typos when nothing matches as typed', () => {
  assert.deepEqual(search('grnd1status'), ['GROUND1STATUS'])
  // Fewest typos first: TEMP1_MEGA needs one (tmep) and TEMP1MEAN two
  assert.deepEqual(search('tmep mega'), ['TEMP1_MEGA', 'TEMP1MEAN'])
})

test('allows no typos when asked not to', () => {
  const exact = (query) =>
    tokenizedSearch(rows, query, 'name', { typos: false }).map(
      (row) => row.name,
    )
  assert.deepEqual(exact('grnd1status'), [])
  assert.deepEqual(exact('tmep mega'), [])
  assert.deepEqual(exact('temp1m'), ['TEMP1MAX', 'TEMP1MIN', 'TEMP1MEAN'])
})

test('ranks earlier matches first and keeps the order otherwise', () => {
  assert.deepEqual(search('mi'), ['TEMP1MIN', 'TEMP1_MICRO'])
})

test('returns everything for a blank query and nothing for no match', () => {
  assert.equal(tokenizedSearch(rows, '', 'name'), rows)
  assert.equal(tokenizedSearch(rows, '   ', 'name'), rows)
  assert.deepEqual(search('xyzzy'), [])
})
