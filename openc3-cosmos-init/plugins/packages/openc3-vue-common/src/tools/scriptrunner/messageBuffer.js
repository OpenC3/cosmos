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

// How many Script Messages lines Script Runner keeps in the browser. Each
// user sets it from Edit > Message Buffer Size, and it's saved in
// localStorage. The messages table is virtual, so only the visible rows
// render and the size only bounds browser memory. It never changes what the
// server replays when a client connects to a running script: that backlog is
// capped separately in RunningScriptChannel. The full output is always in the
// script's message log.
export const MESSAGE_BUFFER_KEY = 'script_runner__message_buffer_size'
export const DEFAULT_MESSAGE_BUFFER_SIZE = 1000
export const MIN_MESSAGE_BUFFER_SIZE = 100
export const MAX_MESSAGE_BUFFER_SIZE = 50000

// Returns the value as an integer clamped to the allowed range, or null if it
// isn't a number.
export function clampMessageBufferSize(value) {
  const size = Number.parseInt(value, 10)
  if (Number.isNaN(size)) {
    return null
  }
  return Math.min(
    MAX_MESSAGE_BUFFER_SIZE,
    Math.max(MIN_MESSAGE_BUFFER_SIZE, size),
  )
}

export function loadMessageBufferSize(storage = globalThis.localStorage) {
  const size = clampMessageBufferSize(storage?.getItem(MESSAGE_BUFFER_KEY))
  return size ?? DEFAULT_MESSAGE_BUFFER_SIZE
}

// Saves the clamped size and returns it, or returns null and saves nothing if
// the value isn't a number. If the browser refuses the write (storage full or
// blocked), the size is still returned so it applies to this session.
export function saveMessageBufferSize(
  value,
  storage = globalThis.localStorage,
) {
  const size = clampMessageBufferSize(value)
  if (size !== null) {
    try {
      storage?.setItem(MESSAGE_BUFFER_KEY, String(size))
    } catch {
      // Not saved, so the next visit uses the default or the old size
    }
  }
  return size
}
