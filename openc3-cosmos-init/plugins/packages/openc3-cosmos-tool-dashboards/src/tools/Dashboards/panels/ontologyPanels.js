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

import { ontologyVersionCompatible } from '@openc3/js-common/utils'
import OntologyPanel from './OntologyPanel.vue'
import { own } from './ontologyPanel'
import { CONFIRM_OPTION, PANEL_TYPES, registerPanelType } from './registry'

// Adds a panel type for each installed ontology ({ name: { version: definition } }
// from get_ontologies) which has none by that name, made from its definitions. Call
// it after registering the plugins' own panels, which are better.
export function registerOntologyPanels(ontologies) {
  const names = Object.keys(ontologies).sort((a, b) => a.localeCompare(b))
  for (const name of names) {
    // Also an ontology named like a built-in type, which then has no panel
    if (PANEL_TYPES[name]) continue
    const definitions = Object.values(ontologies[name])
    const commands = definitions.some(hasCommands)
    registerPanelType(name, {
      description: definitions.at(-1).description,
      icon: 'mdi-view-list-outline',
      component: OntologyPanel,
      ontology: { ontology: name, version: null },
      definitions,
      // Far away panels are drawn anew, which would clear what someone entered
      virtual: !commands,
      options: commands ? [CONFIRM_OPTION] : [],
    })
  }
}

function hasCommands({ commands }) {
  return Object.keys(commands ?? {}).length > 0
}

// The newest of an ontology's definitions, which are sorted, that the target meets.
// Its plugin may have been upgraded since the target was installed.
export function definitionFor(definitions, { versions }) {
  return (
    definitions.findLast(({ version }) =>
      versions.some((met) => ontologyVersionCompatible(version, met)),
    ) ?? definitions.at(-1)
  )
}

// The commands OntologyPanel has buttons for: the ones in the definition which the
// `instance` has. Returns { name, description, params } where params has the same
// form as in commandParams.js, without the ones the target doesn't take.
export function ontologyCommandForms(definition, { commands }) {
  return Object.values(definition.commands ?? {})
    .filter(({ packet_name }) => own(commands, packet_name))
    .map(({ packet_name, description, items }) => ({
      name: packet_name,
      description,
      params: items
        .filter(
          ({ name, hidden }) =>
            !hidden && own(own(commands, packet_name).parameters, name),
        )
        .map((item) => ({
          name: item.name,
          states: item.states || null,
          units: item.units || '',
          type: item.data_type,
          required: item.required,
          default: item.default,
          description: item.description,
        })),
    }))
}

// Why the target wouldn't accept the values of a command from ontologyCommandForms,
// or null. `commands` is from useOntologyCommands.
export function commandProblem(
  { name: commandName, params },
  values,
  commands,
) {
  for (const { name, states } of params) {
    // Sent by name, and only the ones in the definition can be chosen
    if (states || !commands.range(commandName, name)) continue
    // Left empty, so the server uses its default
    if (values[name] === undefined) continue
    const text = commands.problem(commandName, name, values[name])
    if (text) return `${name} ${text}`
  }
  return null
}

// What OntologyPanel draws, from the ontology's definition and what the target has
// of it. Returns a section per packet: { name, rows, indicators } where indicators
// are the items which are just on or off. Each entry is { name, description,
// packetName, range, onState }.
export function ontologySections(definition, has) {
  return Object.values(definition.telemetry)
    .filter((packet) => has(packet.packet_name))
    .map((packet) => {
      const entries = packet.items
        .filter((item) => has(packet.packet_name, item.name))
        .map((item) => ({
          name: item.name,
          description: item.description,
          packetName: packet.packet_name,
          range: itemRange(item),
          onState: onState(item),
        }))
      return {
        name: packet.packet_name,
        rows: entries.filter((entry) => !entry.onState),
        indicators: entries.filter((entry) => entry.onState),
      }
    })
}

function itemRange({ minimum, maximum }) {
  return typeof minimum === 'number' && typeof maximum === 'number'
    ? { min: minimum, max: maximum }
    : null
}

// The state which means on, for an item whose two states are 0 and something else
function onState({ states }) {
  const entries = Object.entries(states ?? {})
  if (entries.length !== 2) return null
  const on = entries.filter(([, state]) => state.value !== 0)
  return on.length === 1 ? on[0][0] : null
}

// The filled part of a range's bar in percent, from zero (or the end of the range
// nearest to it) to the value
export function rangeFill({ min, max }, value) {
  if (value === null) return null
  const percent = (number) =>
    ((Math.min(max, Math.max(min, number)) - min) / (max - min)) * 100
  const [from, to] = [percent(0), percent(value)].sort((a, b) => a - b)
  return { left: from, width: to - from }
}
