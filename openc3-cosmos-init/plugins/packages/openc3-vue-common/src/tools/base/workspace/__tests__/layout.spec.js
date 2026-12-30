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
  insertPane,
  layoutAreas,
  movePane,
  paneIds,
  parseLayout,
  removePane,
  resizeSplit,
  serializeLayout,
} from '../layout'

const parse = (text) => {
  const layout = parseLayout(text)
  expect(layout).not.toBeNull()
  return layout
}

describe('insertPane', () => {
  it('puts panes side by side in equal shares by default', () => {
    let layout = insertPane(null, 1, 'right')
    expect(serializeLayout(layout)).toBe('1')
    layout = insertPane(layout, 2, 'right')
    expect(serializeLayout(layout)).toBe('r(1:50,2:50)')
    layout = insertPane(layout, 3, 'right')
    expect(serializeLayout(layout)).toBe('r(1:33.3,2:33.3,3:33.3)')
  })

  it('keeps the proportions of the panes that make room', () => {
    const layout = insertPane(parse('r(1:75,2:25)'), 3, 'right')
    expect(serializeLayout(layout)).toBe('r(1:50,2:16.7,3:33.3)')
  })

  it('splits the target pane in half', () => {
    const layout = parse('r(1:50,2:50)')
    expect(serializeLayout(insertPane(layout, 3, 'bottom', 2))).toBe(
      'r(1:50,c(2:50,3:50):50)',
    )
    expect(serializeLayout(insertPane(layout, 3, 'top', 2))).toBe(
      'r(1:50,c(3:50,2:50):50)',
    )
    expect(serializeLayout(insertPane(layout, 3, 'left', 2))).toBe(
      'r(1:50,3:25,2:25)',
    )
  })

  it('can take a whole side of the layout', () => {
    expect(serializeLayout(insertPane(parse('r(1:50,2:50)'), 3, 'top'))).toBe(
      'c(3:50,r(1:50,2:50):50)',
    )
  })
})

describe('removePane', () => {
  it('gives the space to the panes that are left', () => {
    expect(serializeLayout(removePane(parse('r(1:50,2:25,3:25)'), 1))).toBe(
      'r(2:50,3:50)',
    )
  })

  it('removes splits that are no longer needed', () => {
    const layout = parse('r(1:50,c(2:50,r(3:50,4:50):50):50)')
    expect(serializeLayout(removePane(layout, 2))).toBe('r(1:50,3:25,4:25)')
    expect(serializeLayout(removePane(parse('r(1:50,2:50)'), 1))).toBe('2')
    expect(removePane(parse('1'), 1)).toBeNull()
  })
})

describe('movePane', () => {
  const layout = parseLayout('r(1:60,c(2:50,3:50):40)')

  it('trades places when dropped in the center', () => {
    expect(serializeLayout(movePane(layout, 1, 'center', 3))).toBe(
      'r(3:60,c(2:50,1:50):40)',
    )
  })

  it('moves beside another pane or to a side of the layout', () => {
    expect(serializeLayout(movePane(layout, 3, 'left', 1))).toBe(
      'r(3:30,1:30,2:40)',
    )
    expect(serializeLayout(movePane(layout, 1, 'bottom'))).toBe(
      'c(2:33.3,3:33.3,1:33.3)',
    )
  })

  it('does nothing when dropped on itself or alone', () => {
    expect(movePane(layout, 1, 'left', 1)).toBe(layout)
    const single = { id: 1 }
    expect(movePane(single, 1, 'left')).toBe(single)
  })
})

describe('resizeSplit', () => {
  it('moves one divider and leaves the other panes alone', () => {
    const layout = parse('r(1:50,2:25,3:25)')
    expect(serializeLayout(resizeSplit(layout, [], 1, 0.6))).toBe(
      'r(1:50,2:10,3:40)',
    )
  })

  it('resizes a nested split', () => {
    const layout = parse('r(1:50,c(2:50,3:50):50)')
    expect(serializeLayout(resizeSplit(layout, [1], 0, 0.2))).toBe(
      'r(1:50,c(2:20,3:80):50)',
    )
  })

  it('stops at the minimum size', () => {
    const layout = parse('r(1:50,2:50)')
    expect(serializeLayout(resizeSplit(layout, [], 0, -1, 0.2))).toBe(
      'r(1:20,2:80)',
    )
    expect(serializeLayout(resizeSplit(layout, [], 0, 2, 0.2))).toBe(
      'r(1:80,2:20)',
    )
    // No room for both minimums
    expect(serializeLayout(resizeSplit(layout, [], 0, 0, 0.9))).toBe(
      'r(1:50,2:50)',
    )
  })
})

describe('layoutAreas', () => {
  it('places panes and dividers', () => {
    const { panes, dividers } = layoutAreas(parse('r(1:50,c(2:25,3:75):50)'))
    expect(panes).toEqual({
      1: { left: 0, top: 0, width: 0.5, height: 1 },
      2: { left: 0.5, top: 0, width: 0.5, height: 0.25 },
      3: { left: 0.5, top: 0.25, width: 0.5, height: 0.75 },
    })
    expect(dividers).toMatchObject([
      { key: '0', dir: 'row', path: [], position: 0.5, end: 1 },
      { key: '1.0', dir: 'column', path: [1], position: 0.25, end: 1 },
    ])
  })

  it('is empty with no layout', () => {
    expect(layoutAreas(null)).toEqual({ panes: {}, dividers: [] })
  })
})

describe('parseLayout', () => {
  it('reads back what serializeLayout wrote', () => {
    for (const text of [
      '1',
      'r(1:50,2:50)',
      'c(4:20,r(1:50,c(2:30,3:70):50):80)',
    ]) {
      expect(serializeLayout(parse(text))).toBe(text)
    }
    expect(paneIds(parse('c(4:20,r(1:50,c(2:30,3:70):50):80)'))).toEqual([
      4, 1, 2, 3,
    ])
  })

  it('scales sizes that do not add up to 100', () => {
    expect(serializeLayout(parse('r(1:1,2:3)'))).toBe('r(1:25,2:75)')
  })

  it('returns null for anything invalid', () => {
    for (const text of [
      '',
      'x',
      'r(1:50',
      'r(1:50,2)',
      'r(1:50,2:50))',
      'r(1:50,1:50)',
      'r(1:0,2:50)',
      'r()',
      'r(1:50 ,2:50)',
      '1.5',
      '-1',
    ]) {
      expect(parseLayout(text), text).toBeNull()
    }
  })
})
