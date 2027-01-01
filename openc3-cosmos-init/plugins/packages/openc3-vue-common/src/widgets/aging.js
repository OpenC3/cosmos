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

// A value fades from AGING_START to AGING_MIN by AGING_RATE on every update
// where it didn't change. The screen uses AGING_UPDATES to know when the fade
// is done and it can stop pushing unchanged values to the widget.
export const AGING_START = 80
export const AGING_MIN = 30
export const AGING_RATE = 5
export const AGING_UPDATES = Math.ceil((AGING_START - AGING_MIN) / AGING_RATE)

export function agingLevel(updatesSinceChange) {
  return Math.max(AGING_START - updatesSinceChange * AGING_RATE, AGING_MIN)
}
