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
  DEFAULT_MESSAGE_BUFFER_SIZE,
  MAX_MESSAGE_BUFFER_SIZE,
  MESSAGE_BUFFER_KEY,
  MIN_MESSAGE_BUFFER_SIZE,
  clampMessageBufferSize,
  loadMessageBufferSize,
  saveMessageBufferSize,
} from '../messageBuffer.js'

function memoryStorage(initial = {}) {
  const items = { ...initial }
  return {
    items,
    getItem: (key) => (key in items ? items[key] : null),
    setItem: (key, value) => {
      items[key] = value
    },
  }
}

describe('clampMessageBufferSize', () => {
  it('keeps sizes inside the range', () => {
    expect(clampMessageBufferSize(5000)).toBe(5000)
    expect(clampMessageBufferSize('2500')).toBe(2500)
  })

  it('clamps sizes outside the range', () => {
    expect(clampMessageBufferSize(1)).toBe(MIN_MESSAGE_BUFFER_SIZE)
    expect(clampMessageBufferSize(-10)).toBe(MIN_MESSAGE_BUFFER_SIZE)
    expect(clampMessageBufferSize(10000000)).toBe(MAX_MESSAGE_BUFFER_SIZE)
  })

  it('returns null for values that are not numbers', () => {
    expect(clampMessageBufferSize('')).toBeNull()
    expect(clampMessageBufferSize('abc')).toBeNull()
    expect(clampMessageBufferSize(null)).toBeNull()
    expect(clampMessageBufferSize(undefined)).toBeNull()
  })
})

describe('loadMessageBufferSize', () => {
  it('defaults to more than the old fixed 200 lines', () => {
    expect(DEFAULT_MESSAGE_BUFFER_SIZE).toBeGreaterThan(200)
    expect(loadMessageBufferSize(memoryStorage())).toBe(
      DEFAULT_MESSAGE_BUFFER_SIZE,
    )
  })

  it('reads the saved size', () => {
    const storage = memoryStorage({ [MESSAGE_BUFFER_KEY]: '7500' })
    expect(loadMessageBufferSize(storage)).toBe(7500)
  })

  it('falls back to the default for a corrupt saved value', () => {
    const storage = memoryStorage({ [MESSAGE_BUFFER_KEY]: 'lots' })
    expect(loadMessageBufferSize(storage)).toBe(DEFAULT_MESSAGE_BUFFER_SIZE)
  })

  it('clamps a saved value outside the range', () => {
    const storage = memoryStorage({ [MESSAGE_BUFFER_KEY]: '99999999' })
    expect(loadMessageBufferSize(storage)).toBe(MAX_MESSAGE_BUFFER_SIZE)
  })

  it('uses the default when there is no storage', () => {
    expect(loadMessageBufferSize(undefined)).toBe(DEFAULT_MESSAGE_BUFFER_SIZE)
  })
})

describe('saveMessageBufferSize', () => {
  it('saves and returns the clamped size', () => {
    const storage = memoryStorage()
    expect(saveMessageBufferSize('20', storage)).toBe(MIN_MESSAGE_BUFFER_SIZE)
    expect(storage.items[MESSAGE_BUFFER_KEY]).toBe(
      String(MIN_MESSAGE_BUFFER_SIZE),
    )
  })

  it('saves nothing for a value that is not a number', () => {
    const storage = memoryStorage({ [MESSAGE_BUFFER_KEY]: '3000' })
    expect(saveMessageBufferSize('abc', storage)).toBeNull()
    expect(storage.items[MESSAGE_BUFFER_KEY]).toBe('3000')
  })

  it('returns the size when storage refuses the write', () => {
    const storage = {
      getItem: () => null,
      setItem: () => {
        throw new DOMException('full', 'QuotaExceededError')
      },
    }
    expect(saveMessageBufferSize('5000', storage)).toBe(5000)
  })
})
