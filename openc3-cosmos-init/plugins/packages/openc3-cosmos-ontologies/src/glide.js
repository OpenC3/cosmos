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

import { sdk } from './panelSdk.js'

const LONGEST = 0.08 // seconds

// How long a movement takes on the screen. It's a little less than the time
// between two updates, so things glide instead of jumping but don't fall behind.
export function glideTime(panel) {
  const period = sdk.option(panel, 'POLLING_PERIOD')
  return `${Math.min(LONGEST, period * 0.8).toFixed(3)}s`
}
