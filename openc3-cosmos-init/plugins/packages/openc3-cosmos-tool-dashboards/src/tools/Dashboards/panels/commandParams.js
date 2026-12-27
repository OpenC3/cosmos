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

import { convertToValue, removeQuotes } from '@openc3/vue-common/util'

// Same list as CommandEditor in vue-common: items every packet has that
// aren't real command parameters
const RESERVED = new Set([
  'PACKET_TIMESECONDS',
  'PACKET_TIMEFORMATTED',
  'RECEIVED_TIMESECONDS',
  'RECEIVED_TIMEFORMATTED',
  'RECEIVED_COUNT',
])

// get_target / get_cmd promises, keyed by 'TARGET' and 'TARGET COMMAND', so
// every COMMAND panel and the panel dialog share one request per definition
const targets = new Map()
const commands = new Map()

// The cached promise for `key`, or a new one from `fetch`. A failed request
// is dropped so the next call retries.
function cached(cache, key, fetch) {
  if (!cache.has(key)) {
    cache.set(
      key,
      fetch().catch((error) => {
        cache.delete(key)
        throw error
      }),
    )
  }
  return cache.get(key)
}

// Forget the cached definitions, e.g. after plugins change
export function clearCommandCache() {
  targets.clear()
  commands.clear()
}

// The command definition and the parameters a user can set, with hidden,
// reserved and target-ignored parameters left out. Shared by the COMMAND
// panel and its editor so both always offer the same parameters.
export async function loadCommandParams(api, targetName, commandName) {
  const [target, command] = await Promise.all([
    cached(targets, targetName, () => api.get_target(targetName)),
    cached(commands, `${targetName} ${commandName}`, () =>
      api.get_cmd(targetName, commandName),
    ),
  ])
  const ignored = target?.ignored_parameters || []
  const params = command.items
    .filter(
      (p) => !p.hidden && !RESERVED.has(p.name) && !ignored.includes(p.name),
    )
    .map((p) => ({
      name: p.name,
      states: p.states || null,
      units: p.units || '',
      type: p.data_type,
      required: p.required,
      default: p.default,
      description: p.description,
    }))
  // A copy, as the definition is shared and CommandPanel marks its own
  // command hazardous when the server says so
  return { command: { ...command }, params }
}

// Names of the required parameters with no value in `values`. Only
// `names` are checked when given (e.g. the hidden ones).
export function unsetRequired(params, values, names = null) {
  return params
    .filter(
      (param) =>
        param.required &&
        (!names || names.includes(param.name)) &&
        [undefined, null, ''].includes(values[param.name]),
    )
    .map((param) => param.name)
}

// What the fields of `params` start with: `presets` by name, else the defaults
export function startValues(params, presets = {}) {
  return Object.fromEntries(
    params.map((param) => [
      param.name,
      presets[param.name] ?? startValue(param),
    ]),
  )
}

function startValue({ required, states, default: value }) {
  if (required || value === undefined || value === null) return ''
  if (!states) return String(value)
  return Object.keys(states).find((name) => states[name].value === value) || ''
}

// The parameters to send for what is in the fields. Throws if a required one is
// empty. The rest are left out, so the server uses their defaults.
export function sentValues(params, values) {
  const result = {}
  for (const param of params) {
    const value = values[param.name]
    if (value === '' || value === undefined) {
      if (param.required) throw new Error(`${param.name} is required`)
      continue
    }
    if (param.states) {
      // The name of the state
      result[param.name] = value
    } else if (param.type === 'STRING' || param.type === 'BLOCK') {
      result[param.name] = removeQuotes(String(value))
    } else {
      result[param.name] = convertToValue({
        val: String(value),
        type: param.type,
      })
    }
  }
  return result
}
