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

// Runs an async update, such as a telemetry poll, so that a new request is
// never started while the previous one is still running. Polling on a timer
// without this piles up requests whenever the server takes longer than the
// polling period, which slows the server down further.
//
// update(isStale) is called with a function that returns true once reset()
// has been called since, so a late response can be dropped rather than
// shown for a selection the user has left.
//
// Options:
//   queue: run again once the current update finishes if run() was called
//     meanwhile, rather than dropping the call. Use this when callers run
//     an update because something changed, not just on a timer.
//   canRun(): checked before every update, including one queued while
//     another ran. run() does nothing while it returns false, e.g. while a
//     screen is frozen or after it has been closed.
//   onError(error): called when the update rejects
//   backoff: { min, max } in ms. After a failure, run() does nothing until
//     a delay has passed, starting at min and doubling with each failure in
//     a row up to max. A success resets it.
export class SerialUpdater {
  constructor(
    update,
    { queue = false, canRun = null, onError = null, backoff = null } = {},
  ) {
    this.update = update
    this.queue = queue
    this.canRun = canRun
    this.onError = onError
    this.backoff = backoff
    this.generation = 0
    this.running = null
    this.pending = false
    this.failures = 0
    this.retryAt = 0
  }

  get busy() {
    return this.running !== null
  }

  // Starts an update unless one is running, a failure is being backed off or
  // canRun() says not to. Returns the running update's promise, which never
  // rejects.
  run() {
    if (this.canRun && !this.canRun()) {
      this.pending = false
      return this.running ?? Promise.resolve()
    }
    if (this.running) {
      if (this.queue) {
        this.pending = true
      }
      return this.running
    }
    if (Date.now() < this.retryAt) {
      return Promise.resolve()
    }
    const generation = this.generation
    const isStale = () => generation !== this.generation
    let result
    try {
      result = this.update(isStale)
    } catch (error) {
      result = Promise.reject(error)
    }
    const running = Promise.resolve(result)
      .then(
        () => {
          if (!isStale()) {
            this.failures = 0
            this.retryAt = 0
          }
        },
        (error) => {
          if (isStale()) {
            return
          }
          if (this.backoff) {
            this.failures += 1
            const delay = Math.min(
              this.backoff.min * 2 ** (this.failures - 1),
              this.backoff.max,
            )
            this.retryAt = Date.now() + delay
          }
          this.onError?.(error)
        },
      )
      .finally(() => {
        // reset() hands the slot to a newer update, leave it alone
        if (this.running !== running) {
          return
        }
        this.running = null
        if (this.pending) {
          this.pending = false
          void this.run()
        }
      })
    this.running = running
    return running
  }

  // Forgets the running update, any queued run and the backoff, so the next
  // run() starts right away, e.g. when the user selects something else.
  reset() {
    this.generation += 1
    this.running = null
    this.pending = false
    this.failures = 0
    this.retryAt = 0
  }
}
