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

const COLUMNS = [
  ['Time', 'time'],
  ['Type', 'type'],
  ['Target', 'target_name'],
  ['Packet', 'packet_name'],
  ['Item', 'item_name'],
  ['Old State', 'old_limits_state'],
  ['New State', 'new_limits_state'],
  ['Message', 'message'],
]

function csvField(value) {
  const text = `${value ?? ''}`
  if (/[",\r\n]/.test(text)) return `"${text.replaceAll('"', '""')}"`
  return text
}

export function limitsEventsCsv(events, formatTime) {
  const lines = [COLUMNS.map(([title]) => title)]
  // Stored packets can arrive late, so arrival order isn't always time order
  const sorted = events.toReversed().sort((a, b) => a.time_nsec - b.time_nsec)
  for (const event of sorted) {
    const row = { ...event, time: formatTime(event.time_nsec) }
    lines.push(COLUMNS.map(([, key]) => csvField(row[key])))
  }
  return lines.map((line) => line.join(',')).join('\n')
}
