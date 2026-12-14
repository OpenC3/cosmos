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

// Whether a batch from ConfigEventsChannel deleted a target. The channel
// sends each batch as an array of already-parsed events, like
// { kind: 'deleted', type: 'target', name: 'INST', plugin: '...' }, so it
// must not be passed through JSON.parse.
export function targetDeleted(events) {
  return events.some(
    (event) => event.kind === 'deleted' && event.type === 'target',
  )
}
