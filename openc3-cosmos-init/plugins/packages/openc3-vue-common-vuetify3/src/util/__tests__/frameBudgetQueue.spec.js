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

import { beforeEach, describe, expect, it } from 'vitest'
import { FrameBudgetQueue } from '../frameBudgetQueue'

describe('FrameBudgetQueue', () => {
  let processed
  let frames
  let nextHandle
  let hidden
  let time
  let processItem
  let options

  // Runs the animation frames scheduled so far, like the browser would
  function runFrames() {
    const due = frames
    frames = new Map()
    for (const callback of due.values()) {
      callback()
    }
  }

  beforeEach(() => {
    processed = []
    frames = new Map()
    nextHandle = 1
    hidden = false
    time = 0
    processItem = (item) => processed.push(item)
    options = {
      budgetMs: 10,
      isHidden: () => hidden,
      requestFrame: (callback) => {
        const handle = nextHandle++
        frames.set(handle, callback)
        return handle
      },
      cancelFrame: (handle) => frames.delete(handle),
      now: () => time,
    }
  })

  it('processes items on the next animation frame while visible', () => {
    const queue = new FrameBudgetQueue(processItem, options)
    queue.push(1)
    queue.push(2)
    expect(processed).toEqual([])
    expect(frames.size).toBe(1)
    expect(queue.busy).toBe(true)

    runFrames()
    expect(processed).toEqual([1, 2])
    expect(frames.size).toBe(0)
    expect(queue.busy).toBe(false)
  })

  it('processes items as they arrive while the tab is hidden', () => {
    // Browsers don't run animation frames in a hidden tab, so nothing pushed
    // would be processed until the tab was shown again
    hidden = true
    const queue = new FrameBudgetQueue(processItem, options)
    queue.push(1)
    queue.push(2)
    expect(processed).toEqual([1, 2])
    expect(frames.size).toBe(0)
    expect(queue.busy).toBe(false)
  })

  it('works off the backlog when the tab is hidden with a frame pending', () => {
    const queue = new FrameBudgetQueue(processItem, options)
    queue.push(1)
    expect(frames.size).toBe(1)

    // The tab is hidden before the frame runs, so it never will
    hidden = true
    queue.push(2)
    expect(processed).toEqual([1, 2])
    expect(frames.size).toBe(0)
    expect(queue.busy).toBe(false)
  })

  it('ignores the time budget while hidden', () => {
    hidden = true
    processItem = (item) => {
      processed.push(item)
      time += 50
    }
    const queue = new FrameBudgetQueue(processItem, options)
    queue.push(1)
    queue.push(2)
    expect(processed).toEqual([1, 2])
    expect(frames.size).toBe(0)
  })

  it('yields to the next frame when the time budget runs out', () => {
    processItem = (item) => {
      processed.push(item)
      time += 6
    }
    const queue = new FrameBudgetQueue(processItem, options)
    for (let i = 1; i <= 5; i++) {
      queue.push(i)
    }
    runFrames()
    // 6ms is under the 10ms budget, 12ms is over it
    expect(processed).toEqual([1, 2])
    expect(frames.size).toBe(1)
    expect(queue.busy).toBe(true)

    runFrames()
    expect(processed).toEqual([1, 2, 3, 4])
    runFrames()
    expect(processed).toEqual([1, 2, 3, 4, 5])
    expect(frames.size).toBe(0)
    expect(queue.busy).toBe(false)
  })

  it('flush processes everything and cancels the pending frame', () => {
    processItem = (item) => {
      processed.push(item)
      time += 6
    }
    const queue = new FrameBudgetQueue(processItem, options)
    for (let i = 1; i <= 5; i++) {
      queue.push(i)
    }
    // Run out the budget so items are still waiting behind a frame
    runFrames()
    expect(processed).toEqual([1, 2])
    expect(frames.size).toBe(1)

    // flush ignores the budget: 3 items at 6ms each is well over 10ms
    queue.flush()
    expect(processed).toEqual([1, 2, 3, 4, 5])
    expect(frames.size).toBe(0)
    expect(queue.busy).toBe(false)
  })

  it('clear drops waiting items and the pending frame', () => {
    const queue = new FrameBudgetQueue(processItem, options)
    queue.push(1)
    queue.clear()
    expect(frames.size).toBe(0)
    expect(queue.busy).toBe(false)
    runFrames()
    expect(processed).toEqual([])
  })

  it('stops processing when an item clears the queue', () => {
    let queue
    processItem = (item) => {
      processed.push(item)
      if (item === 2) {
        queue.clear()
      }
    }
    queue = new FrameBudgetQueue(processItem, options)
    queue.push(1)
    queue.push(2)
    queue.push(3)
    runFrames()
    expect(processed).toEqual([1, 2])
    expect(queue.busy).toBe(false)

    // The queue still works afterwards
    queue.push(4)
    runFrames()
    expect(processed).toEqual([1, 2, 4])
  })

  it('processes items pushed while processing in the same drain', () => {
    let queue
    processItem = (item) => {
      processed.push(item)
      if (item === 1) {
        queue.push(2)
      }
    }
    queue = new FrameBudgetQueue(processItem, options)
    queue.push(1)
    runFrames()
    expect(processed).toEqual([1, 2])
    expect(frames.size).toBe(0)
  })
})
