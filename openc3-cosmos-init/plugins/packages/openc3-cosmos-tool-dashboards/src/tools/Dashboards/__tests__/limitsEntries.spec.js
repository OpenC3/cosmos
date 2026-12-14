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
  applyLimitsEvent,
  resetEntries,
  setEntry,
} from '../panels/limitsEntries'

function entry(itemName, state, since) {
  return { targetName: 'TGT', packetName: 'PKT', itemName, state, since }
}

function change(itemName, state, timeMs, extra = {}) {
  return {
    type: 'LIMITS_CHANGE',
    target_name: 'TGT',
    packet_name: 'PKT',
    item_name: itemName,
    new_limits_state: state,
    time_nsec: timeMs * 1_000_000,
    ...extra,
  }
}

describe('setEntry', () => {
  it('adds an item out of limits and removes it once back in limits', () => {
    const entries = {}
    setEntry(entries, 'TGT', 'PKT', 'A', 'RED_HIGH', 100)
    expect(entries).toEqual({ TGT__PKT__A: entry('A', 'RED_HIGH', 100) })
    setEntry(entries, 'TGT', 'PKT', 'A', 'GREEN', 200)
    expect(entries).toEqual({})
  })

  it('keeps the time while the state is the same and resets it on a change', () => {
    const entries = {}
    setEntry(entries, 'TGT', 'PKT', 'A', 'YELLOW', 100)
    setEntry(entries, 'TGT', 'PKT', 'A', 'YELLOW', 200)
    expect(entries.TGT__PKT__A.since).toBe(100)
    setEntry(entries, 'TGT', 'PKT', 'A', 'RED', 300)
    expect(entries.TGT__PKT__A.since).toBe(300)
  })
})

describe('resetEntries', () => {
  it('replaces the entries with the loaded items', () => {
    const previous = {
      TGT__PKT__GONE: entry('GONE', 'RED', 100),
      TGT__PKT__SAME: entry('SAME', 'RED', 200),
      TGT__PKT__CHANGED: entry('CHANGED', 'YELLOW', 300),
    }
    const entries = resetEntries(previous, [
      ['TGT', 'PKT', 'SAME', 'RED'],
      ['TGT', 'PKT', 'CHANGED', 'RED'],
      ['TGT', 'PKT', 'NEW', 'YELLOW_LOW'],
    ])
    // GONE went back in limits while events were missed, so it's dropped
    expect(entries).toEqual({
      TGT__PKT__SAME: entry('SAME', 'RED', 200),
      TGT__PKT__CHANGED: entry('CHANGED', 'RED', null),
      TGT__PKT__NEW: entry('NEW', 'YELLOW_LOW', null),
    })
    // The previous entries aren't changed
    expect(Object.keys(previous)).toEqual([
      'TGT__PKT__GONE',
      'TGT__PKT__SAME',
      'TGT__PKT__CHANGED',
    ])
  })
})

describe('applyLimitsEvent', () => {
  it('applies LIMITS_CHANGE events with their time in ms', () => {
    const entries = {}
    applyLimitsEvent(entries, change('A', 'RED', 1234))
    expect(entries).toEqual({ TGT__PKT__A: entry('A', 'RED', 1234) })
  })

  it('ignores other events and events from stored packets', () => {
    const entries = {}
    applyLimitsEvent(entries, { type: 'LIMITS_SET', set: 'DEFAULT' })
    applyLimitsEvent(entries, {
      type: 'LIMITS_EVENTS_TRIMMED',
      message: 'missed',
    })
    applyLimitsEvent(entries, change('A', 'RED', 1, { suppress_stored: true }))
    expect(entries).toEqual({})
  })
})
