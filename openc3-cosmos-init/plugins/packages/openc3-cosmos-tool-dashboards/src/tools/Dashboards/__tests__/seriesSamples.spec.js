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
import { insertPoint, sliceWidth } from '../composables/seriesSamples'

// Points of [time in seconds, value] in slices of a second
function build(sample, points, width = 1000) {
  const series = { times: [], values: [] }
  for (const [time, value] of points) {
    insertPoint(series, sample, width, time, value)
  }
  return series.times.map((time, i) => [time, series.values[i]])
}

// Same numbers every run
function random(seed) {
  let state = seed
  return () => {
    state = (state * 48271) % 2147483647
    return state / 2147483647
  }
}

describe('sliceWidth', () => {
  it('is a thousandth of the time range, in whole milliseconds', () => {
    expect(sliceWidth(300)).toBe(300)
    expect(sliceWidth(86400)).toBe(86400)
    expect(sliceWidth(30.5)).toBe(31)
    expect(sliceWidth(0.5)).toBe(1)
  })
})

describe('RANGE', () => {
  it('keeps the lowest and highest value of a slice in the order they happened', () => {
    const points = [
      [10, 5],
      [10.2, 9],
      [10.4, 1],
      [10.6, 4],
      [11, 7],
    ]
    expect(build('RANGE', points)).toEqual([
      [10, 9],
      [10.6, 1],
      [11, 7],
    ])
  })

  it('ends with the newest value while the slice goes on', () => {
    const points = [
      [10, 5],
      [10.2, 9],
      [10.4, 1],
      [10.6, 4],
    ]
    expect(build('RANGE', points)).toEqual([
      [10, 9],
      [10.3, 1],
      [10.6, 4],
    ])
  })

  it('leaves values further apart than the slices as they are', () => {
    const points = [
      [10, 5],
      [12.5, 9],
      [15.1, 1],
    ]
    expect(build('RANGE', points)).toEqual(points)
  })

  it('leaves out missing values', () => {
    const points = [
      [10, null],
      [10.2, 9],
      [11, null],
    ]
    expect(build('RANGE', points)).toEqual([[10.2, 9]])
  })

  it('continues a slice the server sampled', () => {
    // The three rows of the newest slice, then live values
    const stored = [
      [10, 9],
      [10.3, 1],
      [10.6, 4],
    ]
    expect(build('RANGE', [...stored, [10.7, 3], [10.8, 12]])).toEqual([
      [10, 1],
      [10.4, 12],
      [10.8, 12],
    ])
    expect(build('RANGE', [...stored, [10.7, 3], [11, 2]])).toEqual([
      [10, 9],
      [10.7, 1],
      [11, 2],
    ])
  })

  it('takes late values', () => {
    const points = [
      [10, 5],
      [10.5, 6],
      [12, 7],
    ]
    const late = (point) => build('RANGE', [...points, point])
    // Lower or higher than the rest of its slice, or neither
    expect(late([10.2, 1])[0]).toEqual([10, 6])
    expect(late([10.2, 1])[1]).toEqual([10.5, 1])
    expect(late([10.2, 5.5])).toEqual(points)
    // In a slice of its own
    expect(late([11, 8])[2]).toEqual([11, 8])
    // Before everything
    expect(late([9, 8])[0]).toEqual([9, 8])
  })

  it('gets the same values again after a reconnect', () => {
    const points = [
      [10, 5],
      [10.5, 6],
      [11, 7],
    ]
    expect(build('RANGE', [...points, [11, 7]])).toEqual(points)
  })

  it('has the lowest and highest values of all the data', () => {
    const next = random(7)
    const width = 120
    let time = 1798394151.2
    const points = Array.from({ length: 5000 }, () => {
      time += next() * 0.02
      return [time, next() < 0.01 ? next() * 1000 : next()]
    })
    const bySlice = (all) => {
      const slices = new Map()
      for (const [t, value] of all) {
        const slice = Math.floor((t * 1000 + 0.001) / width)
        slices.set(slice, [...(slices.get(slice) ?? []), value])
      }
      return [...slices].map(([slice, values]) => [
        slice,
        Math.min(...values),
        Math.max(...values),
      ])
    }
    const sampled = build('RANGE', points, width)
    expect(bySlice(sampled)).toEqual(bySlice(points))
    expect(sampled.at(-1)).toEqual(points.at(-1))
    expect(sampled.length).toBeLessThan(1000)
    const times = sampled.map(([t]) => t)
    expect(times).toEqual([...times].sort((a, b) => a - b))
  })
})

describe('LAST', () => {
  it('keeps the newest value of each slice', () => {
    const points = [
      [10, 5],
      [10.6, 4],
      [11, 7],
      [11.5, 8],
      // Late: the slice has a newer one, and one without
      [10.3, 1],
      [9.5, 2],
    ]
    expect(build('LAST', points)).toEqual([
      [9.5, 2],
      [10.6, 4],
      [11.5, 8],
    ])
  })

  it('keeps a missing value, so the items of a packet have the same times', () => {
    const points = [
      [10, 5],
      [10.6, null],
    ]
    expect(build('LAST', points)).toEqual([[10.6, null]])
  })
})

describe('ALL', () => {
  it('keeps every value', () => {
    const points = [
      [10, 5],
      [10.1, null],
      [10.2, 4],
    ]
    expect(build('ALL', [...points].reverse())).toEqual(points)
  })
})
