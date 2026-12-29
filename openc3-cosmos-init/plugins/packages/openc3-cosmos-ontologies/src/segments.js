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

// Seven segment digits, like the ones of an instrument, as SVG paths. A digit is 10
// wide and HEIGHT high. The next one starts ADVANCE further, which leaves room for a
// decimal point in between.
export const HEIGHT = 18
const ADVANCE = 14

const across = (x, y) => `M${x + 1.3} ${y}l1-1h5.4l1 1l-1 1h-5.4z`
const down = (x, y) => `M${x} ${y + 0.3}l1 1v5.4l-1 1l-1-1v-5.4z`
const SEGMENTS = {
  a: (x) => across(x, 1),
  b: (x) => down(x + 9, 1),
  c: (x) => down(x + 9, 9),
  d: (x) => across(x, 17),
  e: (x) => down(x + 1, 9),
  f: (x) => down(x + 1, 1),
  g: (x) => across(x, 9),
}
const point = (x) =>
  `M${x + 10.7} 16.8a1.2 1.2 0 1 0 2.4 0a1.2 1.2 0 1 0-2.4 0z`
const LIT = {
  0: 'abcdef',
  1: 'bc',
  2: 'abdeg',
  3: 'abcdg',
  4: 'bcfg',
  5: 'acdfg',
  6: 'acdefg',
  7: 'abc',
  8: 'abcdefg',
  9: 'abcdfg',
  '-': 'g',
  ' ': '',
}

// Returns { width, lit, unlit } with the paths of the segments which are on and off,
// or null for a text seven segments can't show, such as 1e+20. Shorter ones than
// `digits` start with empty digits, so that a value doesn't move when it gets longer.
export function segmentPaths(text, digits = 0) {
  const cells = String(text).match(/[-\d ]\.?/g) ?? []
  if (!cells.length || cells.join('') !== String(text)) return null
  while (cells.length < digits) cells.unshift(' ')
  let lit = ''
  let unlit = ''
  cells.forEach(([character, dot], index) => {
    const x = index * ADVANCE
    for (const [name, path] of Object.entries(SEGMENTS)) {
      if (LIT[character].includes(name)) lit += path(x)
      else unlit += path(x)
    }
    if (dot) lit += point(x)
  })
  return { width: cells.length * ADVANCE, lit, unlit }
}
