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

// Limits Monitor rows are keyed TARGET__PACKET__ITEM and ignored entries are
// a packet (TARGET__PACKET) or an item (TARGET__PACKET__ITEM). Names are
// matched exactly: a substring match ties TEMP1 to TEMP10 and PKT1 to PKT10.

// Whether an item is ignored, by itself or by its packet
export function isIgnored(ignored, key) {
  return ignored.some((entry) => key === entry || key.startsWith(`${entry}__`))
}

// Index of an item's row, or -1 if it has none
export function findItem(items, key) {
  return items.findIndex((item) => item.key === key)
}

// The worst limits state of the rows that aren't ignored: RED, YELLOW or GREEN
export function overallState(items, ignored) {
  let overall = 'GREEN'
  for (const item of items) {
    if (isIgnored(ignored, item.key)) continue
    if (item.limitsState?.includes('RED')) return 'RED'
    if (item.limitsState?.includes('YELLOW')) overall = 'YELLOW'
  }
  return overall
}

// How many rows that aren't ignored are RED and how many are YELLOW
export function limitsCounts(items, ignored) {
  const counts = { red: 0, yellow: 0 }
  for (const item of items) {
    if (isIgnored(ignored, item.key)) continue
    if (item.limitsState?.includes('RED')) counts.red += 1
    else if (item.limitsState?.includes('YELLOW')) counts.yellow += 1
  }
  return counts
}

// Merges a reload after missed limits events (get_out_of_limits items) into
// the rows. Rows stay until the operator hides them, so a row whose item is
// back in limits is kept and shown GREEN, and a row keeps the time it was
// added. newRow(item) makes the row for an item that has none.
export function mergeOutOfLimits(rows, loaded, ignored, newRow) {
  const loadedByKey = new Map()
  for (const item of loaded) {
    const key = item.slice(0, 3).join('__')
    if (!isIgnored(ignored, key)) loadedByKey.set(key, item)
  }
  const merged = []
  for (const row of rows) {
    if (isIgnored(ignored, row.key)) continue
    const item = loadedByKey.get(row.key)
    if (item) {
      merged.push({ ...row, limitsState: item[3] })
      loadedByKey.delete(row.key)
    } else if (/RED|YELLOW/.test(row.limitsState ?? '')) {
      merged.push({ ...row, limitsState: 'GREEN' })
    } else {
      merged.push(row)
    }
  }
  for (const item of loadedByKey.values()) merged.push(newRow(item))
  return merged
}
