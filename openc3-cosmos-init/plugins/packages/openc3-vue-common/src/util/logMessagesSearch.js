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

import { tokenizedSearch } from '@openc3/js-common/utils'

// Limits states are too alike for typos: RED is one edit from the REE in
// GREEN, so searching for RED with none logged would list the GREEN messages
const LIMITS_STATE = /(^|\s)(red|yellow|green|blue)(_|\s|$)/i

export const searchLogMessages = function (messages, search) {
  if (!search?.trim()) {
    return messages
  }
  const rows = messages.map((message) => ({
    message,
    text: [
      message.timestamp,
      message.level,
      message.microservice_name,
      message.message,
    ].join(' '),
  }))
  const matches = new Set(
    tokenizedSearch(rows, search, 'text', {
      typos: !LIMITS_STATE.test(search),
    }),
  )
  // tokenizedSearch puts the closest match first, but a log reads by time
  return rows.filter((row) => matches.has(row)).map((row) => row.message)
}
