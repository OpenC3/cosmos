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

// How much of an item's history to keep. The streaming API samples what's
// stored the same way (sample_type), so both can be added to one series.
export const SAMPLES = {
  // Every value
  ALL: 'ALL',
  // The lowest and highest value of each slice of the time range: enough to
  // draw a line which looks the same, spikes included
  RANGE: 'RANGE',
  // The newest value of each slice, for items which belong together
  LAST: 'LAST',
}

// More than the pixels of most graphs
const SLICES = 1000

// Milliseconds in a slice of a time range in seconds
export function sliceWidth(seconds) {
  return Math.max(1, Math.ceil((seconds * 1000) / SLICES))
}

// Adds a point ({ times, values } in seconds, oldest first, changed in place)
export function insertPoint(series, sample, width, time, value) {
  if (sample === SAMPLES.RANGE) insertRange(series, width, time, value)
  else if (sample === SAMPLES.LAST) insertLast(series, width, time, value)
  else insertEvery(series, time, value)
}

// The slices start at multiples of their width since the epoch, like the
// server's. The 1 µs is for times in seconds, which can't be exact: one at the
// start of a slice could end up just before it.
function sliceOf(time, width) {
  return Math.floor((time * 1000 + 0.001) / width)
}

// Points mostly arrive in order; the same time again replaces the value
function insertEvery({ times, values }, time, value) {
  let index = times.length
  while (index > 0 && times[index - 1] > time) index--
  if (index > 0 && times[index - 1] === time) {
    values[index - 1] = value
  } else {
    times.splice(index, 0, time)
    values.splice(index, 0, value)
  }
}

// Rows without a value are kept, so items from the same packet still have the
// same times
function insertLast({ times, values }, width, time, value) {
  const slice = sliceOf(time, width)
  let index = times.length
  while (index > 0 && sliceOf(times[index - 1], width) > slice) index--
  if (index > 0 && sliceOf(times[index - 1], width) === slice) {
    if (time < times[index - 1]) return
    times[index - 1] = time
    values[index - 1] = value
  } else {
    times.splice(index, 0, time)
    values.splice(index, 0, value)
  }
}

// A slice has up to two points: its lowest and highest value in the order they
// happened, at the times of its first and last values. Items from the same
// packet then share their times. The newest slice has a third one at the end
// for the newest value, with the second one halfway.
function insertRange({ times, values }, width, time, value) {
  if (value === null) return
  const slice = sliceOf(time, width)
  let end = times.length
  while (end > 0 && sliceOf(times[end - 1], width) > slice) end--
  let start = end
  while (start > 0 && sliceOf(times[start - 1], width) === slice) start--
  const count = end - start
  const newest = end === times.length
  if (count === 0) {
    if (newest) finishSlice(times, values, width)
    // Finishing the slice before can remove a point
    const index = newest ? times.length : start
    times.splice(index, 0, time)
    values.splice(index, 0, value)
    return
  }
  if (count === 1) {
    if (time === times[start]) {
      values[start] = value
    } else {
      const index = time > times[start] ? end : start
      times.splice(index, 0, time)
      values.splice(index, 0, value)
    }
    return
  }
  const low = Math.min(values[start], values[start + 1])
  const high = Math.max(values[start], values[start + 1])
  const [earlier, later] =
    value < low
      ? [high, value]
      : value > high
        ? [low, value]
        : [values[start], values[start + 1]]
  const first = Math.min(times[start], time)
  const last = Math.max(times[end - 1], time)
  if (newest) {
    const current = time >= times[end - 1] ? value : values[end - 1]
    times.splice(start, count, first, (first + last) / 2, last)
    values.splice(start, count, earlier, later, current)
  } else {
    times.splice(start, count, first, last)
    values.splice(start, count, earlier, later)
  }
}

// Once there's a newer slice, only the lowest and highest value are kept
function finishSlice(times, values, width) {
  const end = times.length
  if (end < 3) return
  const slice = sliceOf(times[end - 1], width)
  if (sliceOf(times[end - 3], width) !== slice) return
  times.splice(end - 2, 1)
  values.pop()
}
