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

// The command for the other state, or null when there's none to send. ON and OFF
// rather than TOGGLE, so that a second click before the new state is reported
// repeats the first one instead of undoing it.
export function flipCommand(state, has) {
  const name = { ON: 'OFF', OFF: 'ON' }[state] ?? 'TOGGLE'
  return has(name) ? name : null
}
