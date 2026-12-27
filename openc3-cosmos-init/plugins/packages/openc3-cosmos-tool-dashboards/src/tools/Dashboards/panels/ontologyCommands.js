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

import { computed, inject } from 'vue'
import { OpenC3Api } from '@openc3/js-common/services'
import { createCommandSender } from './commandSender'
import { option } from './options'
import { own } from './ontologyPanel'

// The commands of an ontology, for panels which control a target. `base` is what
// useOntologyPanel returned:
//
//   const base = useOntologyPanel(props)
//   const commands = useOntologyCommands(props, base)
//   commands.send('SET_VOLTAGE', { VOLTAGE: 5 })
//
// The CommandButton and CommandStatus components take what it returns:
//
//   has      (command) => whether the target has the command
//   canSend  false while the dashboard is edited or played back
//   confirm  'HOLD' or 'CLICK', for types with the CONFIRM option
//   send     (command, params) => as createCommandSender's, and asks before
//            sending a hazardous one
//   sending, status, critical    see createCommandSender
//   releasedEarly  (label) => says that a button wasn't held long enough
export function useOntologyCommands(props, base) {
  const dialog = inject('dialog', null)
  return createOntologyCommands({
    panel: () => props.panel,
    base,
    api: new OpenC3Api(),
    ask: (text) =>
      dialog.confirm(text, {
        okText: 'Send',
        cancelText: 'Cancel',
        okClass: 'error',
      }),
  })
}

export function createOntologyCommands({ panel, base, api, ask }) {
  const sender = createCommandSender(api, base.timeZone)
  const canSend = computed(
    () => !base.isEditing.value && !base.isPlayback.value,
  )
  const confirm = computed(() => option(panel(), 'CONFIRM') ?? 'CLICK')
  const command = (name) => own(panel().instance.commands, name)

  async function send(name, params = {}) {
    if (!canSend.value) return 'ERROR'
    // The role can get another target while the question is open. The one
    // named in the question is the one to send to.
    const targetName = panel().instance.target_name
    const commandName = command(name)?.packet_name
    if (!commandName) {
      sender.status.value = `Error: ${targetName} has no ${name} command`
      return 'ERROR'
    }
    const result = await sender.send(targetName, commandName, params)
    if (result !== 'HAZARDOUS') return result
    try {
      await ask(`${targetName} ${commandName} is hazardous. Send it?`)
    } catch {
      return hazardousNotSent()
    }
    // Editing or playback can start while the question is open
    if (!canSend.value) return hazardousNotSent()
    return sender.send(targetName, commandName, params, true)
  }

  function hazardousNotSent() {
    sender.status.value = 'Hazardous command not sent'
    return 'HAZARDOUS'
  }

  return {
    ...sender,
    send,
    canSend,
    confirm,
    has: (name) => !!command(name),
    releasedEarly: (label) => {
      sender.status.value = `Released early, ${label} not sent`
    },
    isPlayback: base.isPlayback,
  }
}
