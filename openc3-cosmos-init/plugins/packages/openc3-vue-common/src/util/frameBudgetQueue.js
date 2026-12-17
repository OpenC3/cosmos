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

// Buffers items and processes them on animation frames, spending at most
// budgetMs per frame so a flood of data can't block painting or user input.
//
// Browsers don't run animation frames in a hidden tab, so while the page is
// hidden items are processed as soon as they arrive. Otherwise the buffer
// grows for as long as the tab is in the background and has to be worked off
// a few milliseconds per frame when it comes back, while new data keeps
// arriving behind it.
export class FrameBudgetQueue {
  constructor(
    processItem,
    {
      budgetMs = 10,
      isHidden = () => typeof document !== 'undefined' && document.hidden,
      requestFrame = (callback) => requestAnimationFrame(callback),
      cancelFrame = (handle) => cancelAnimationFrame(handle),
      now = () => performance.now(),
    } = {},
  ) {
    this.processItem = processItem
    this.budgetMs = budgetMs
    this.isHidden = isHidden
    this.requestFrame = requestFrame
    this.cancelFrame = cancelFrame
    this.now = now
    this.items = []
    // Index of the next item to process. Removing processed items once per
    // drain instead of shift() per item keeps a large backlog from costing
    // O(n) for every item.
    this.head = 0
    this.frame = null
    this.draining = false
  }

  // True while items are waiting or a frame is scheduled to process them
  get busy() {
    return this.head < this.items.length || this.frame !== null
  }

  push(item) {
    this.items.push(item)
    if (this.draining) {
      // processItem led to a push, the running drain picks it up
      return
    }
    if (this.isHidden()) {
      this.flush()
    } else if (this.frame === null) {
      this.frame = this.requestFrame(() => {
        this.frame = null
        this.drain(this.budgetMs)
      })
    }
  }

  // Process everything waiting now, without a time budget
  flush() {
    this.drain(Infinity)
  }

  // Drop everything waiting and cancel any scheduled frame
  clear() {
    this.cancel()
    this.items = []
    this.head = 0
  }

  cancel() {
    if (this.frame !== null) {
      this.cancelFrame(this.frame)
      this.frame = null
    }
  }

  drain(budgetMs) {
    if (this.draining) {
      return
    }
    this.cancel()
    this.draining = true
    const startTime = this.now()
    try {
      // Re-read this.items and this.head every pass: processItem can call
      // clear(), which must stop the loop
      while (this.head < this.items.length) {
        this.processItem(this.items[this.head++])
        if (
          this.head < this.items.length &&
          this.now() - startTime > budgetMs
        ) {
          // Yield so the browser can paint, then carry on next frame
          this.frame = this.requestFrame(() => {
            this.frame = null
            this.drain(this.budgetMs)
          })
          break
        }
      }
    } finally {
      this.items.splice(0, this.head)
      this.head = 0
      this.draining = false
    }
  }
}
