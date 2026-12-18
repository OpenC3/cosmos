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

/**
 * Run one command authority request at a time and track it in
 * state.pendingAction so the UI can show it in flight.
 *
 * Api.post refreshes the auth token before it sends anything, so a request
 * started from a click isn't on the wire yet when the promise is created.
 * Awaiting it here keeps the pending state accurate until the server has
 * answered, and catching it avoids an unhandled rejection (HTTP errors are
 * already shown by the axios interceptor's Network error banner).
 *
 * @param {{ pendingAction: string | null }} state - Reactive component state
 * @param {string} action - Name of the action, e.g. 'take-all' or 'take:INST'
 * @param {() => Promise<unknown>} request - Sends the request
 * @param {(error: unknown) => void} onError - Called if the request rejects
 * @returns {Promise<boolean>} True if the request succeeded, false if it
 *   failed or was skipped because another request was still pending
 */
export async function runCmdAuthRequest(state, action, request, onError) {
  if (state.pendingAction) return false
  state.pendingAction = action
  try {
    await request()
    return true
  } catch (error) {
    onError(error)
    return false
  } finally {
    state.pendingAction = null
  }
}
