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

import { ref } from 'vue'
import { clock } from '../composables/format'

// Sends commands for a panel, and has what CommandStatus shows about them:
// `sending`, the outcome in `status`, and the approval dialog of a `critical` one.
//
// send() resolves to 'SENT', 'CRITICAL' (queued for approval), 'ERROR', or
// 'HAZARDOUS' when the server didn't send it because it's hazardous. Ask the user,
// then send it again with `confirmed`.
export function createCommandSender(api, timeZone) {
  const sending = ref(false)
  const status = ref('')
  const critical = ref({ show: false, uuid: null, cmdString: null, user: null })

  async function send(targetName, commandName, params, confirmed = false) {
    sending.value = true
    const method = confirmed ? 'cmd_no_hazardous_check' : 'cmd'
    try {
      // A copy, since the API client encodes the values in place
      await api[method](
        targetName,
        commandName,
        { ...params },
        { 'Ignore-Errors': '428 500' },
      )
      status.value = `Sent ${targetName} ${commandName} at ${clock(Date.now(), timeZone.value)}`
      return 'SENT'
    } catch (error) {
      return notSent(error)
    } finally {
      sending.value = false
    }
  }

  function notSent(error) {
    const message = error.message || String(error)
    if (message.includes('CriticalCmdError')) {
      const vars = error.object?.data?.instance_variables || {}
      critical.value = {
        show: true,
        uuid: vars['@uuid'],
        cmdString: vars['@command']?.cmd_string,
        user: vars['@command']?.username,
      }
      status.value = 'Critical command queued for approval'
      return 'CRITICAL'
    }
    if (message.includes('is Hazardous')) {
      status.value = `Hazardous: ${message}. Confirm and send again.`
      return 'HAZARDOUS'
    }
    status.value = `Error: ${message}`
    return 'ERROR'
  }

  return { sending, status, critical, send }
}
