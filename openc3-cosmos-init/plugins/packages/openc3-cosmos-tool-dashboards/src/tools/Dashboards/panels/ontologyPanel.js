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

import { computed } from 'vue'
import { instanceId } from '@openc3/js-common/utils'
import { useTlmPanel } from './tlmPanel'
import { baseKey } from '../composables/tlmPoller'

export function own(object, key) {
  return object && Object.hasOwn(object, key) ? object[key] : null
}

// Panels which show whatever target implements their ontology. They name items
// the way the ontology does, and it's up to the target which of the optional ones
// it has:
//
//   const { item, has } = useOntologyPanel(props)
//   item('STATE', 'LEFT_X').number
//   has('STATE', 'BUTTON_HOME')
//
// Takes useTlmPanel's options and returns what it does, plus:
//
//   target  name of the target shown
//   instanceId  the target with the name of its instance, such as 'PS CH2'. Clear
//           what someone entered when this changes, or it's sent to another
//           channel.
//   item    (packet, item) => its entry in itemStates, or null if the target
//           doesn't have it
//   has     (packet, item) => whether the target has the item. With just a name,
//           whether it has that telemetry packet or command.
export function useOntologyPanel(props, options = {}) {
  const base = useTlmPanel(props, options)

  const target = computed(() => props.panel.instance.target_name)
  const id = computed(() => instanceId(props.panel.instance))
  const statesByItem = computed(
    () =>
      new Map(
        base.itemStates.value.map((state) => [baseKey(state.item), state]),
      ),
  )

  function item(packetName, itemName) {
    const packet = own(props.panel.instance.telemetry, packetName)
    if (!packet) return null
    const key = baseKey({
      targetName: target.value,
      packetName: packet.packet_name,
      itemName,
    })
    return statesByItem.value.get(key) ?? null
  }
  function has(name, itemName) {
    const { telemetry, commands } = props.panel.instance
    if (itemName !== undefined)
      return !!own(own(telemetry, name)?.items, itemName)
    return !!(own(telemetry, name) || own(commands, name))
  }

  return { ...base, target, instanceId: id, item, has }
}
