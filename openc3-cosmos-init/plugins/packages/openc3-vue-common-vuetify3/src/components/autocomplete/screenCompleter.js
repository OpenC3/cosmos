/*
# Copyright 2026 OpenC3, Inc.
# All Rights Reserved.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
# See LICENSE.md for more details.

# This file may also be used under the terms of a commercial license
# if purchased from OpenC3, Inc.
*/

import { Api, OpenC3Api } from '@openc3/js-common/services'

// Test data useful for testing ScreenCompleter
// let autocompleteData = [
//   {
//     caption: 'HORIZONTAL',
//     meta: 'Places the widgets it encapsulates horizontally',
//     snippet: 'HORIZONTAL ${1:<Margin>}',
//   },
//   {
//     caption: 'LABELVALUE',
//     meta: 'Displays a LABEL with the item name followed by a VALUE',
//     value: 'LABELVALUE ',
//     command: 'startAutocomplete',
//     params: [
//       { 'Target name': 1 },
//       { 'Packet name': 1 },
//       { 'Item name': 1 },
//       { RAW: 'raw description', CONVERTED: 1, FORMATTED: 1 },
//       { '<Number of characters>': 'characters description' },
//     ],
//   },
// ]

// Split on spaces, except those inside a <bracketed parameter>
export function splitParameters(line) {
  const parameters = []
  let end = line.length
  let bracketed = false
  for (let i = line.length - 1; i >= 0; i--) {
    if (line[i] === '>') bracketed = true
    else if (line[i] === '<') bracketed = false
    else if (line[i] === ' ' && !bracketed) {
      parameters.push(line.slice(i + 1, end))
      end = i
    }
  }
  parameters.push(line.slice(0, end))
  return parameters.reverse()
}

export default class ScreenCompleter {
  constructor() {
    // See openc3-cosmos-cmd-tlm-api/app/controllers/script_autocomplete_controller.rb
    // for how the autocompleteData is built

    Api.get(`/openc3-api/autocomplete/data/screen`)
      .then((response) => {
        this.autocompleteData = response.data
      })
      .catch(console.error)
    this.api = new OpenC3Api()
  }

  async getCompletions(editor, session, pos, prefix, callback) {
    if (!this.autocompleteData) return callback(null, [])
    let line = session.getLine(pos.row)
    let lineBefore = line.slice(0, pos.column)
    let parsedLine = splitParameters(lineBefore.trimStart())
    let suggestions = this.autocompleteData
    // If we have more than 1 we've selected a keyword
    if (parsedLine.length > 1) {
      suggestions = suggestions.find((x) => x.caption === parsedLine[0])
    }
    let result = {}
    let more = true
    // If we found suggestions and the suggestions have params
    // then we do logic to substitute suggestions using the actual
    // target, packet, item data
    if (suggestions?.['params']) {
      // Check if this is the last autocomplete parameter
      if (suggestions['params'].length == parsedLine.length - 1) {
        more = false
      }
      // parsedLine.length - 2 because the last element is blank
      // e.g. ['LABELVALUE', 'INST', '']
      let current = suggestions['params'][parsedLine.length - 2]
      // Check for Target name, Packet name, and Item name and use
      // api calls to substitute actual values for suggestions
      if (current['Target name']) {
        let target_names = await this.api.get_target_names()
        suggestions = target_names.reduce((acc, curr) => {
          acc[curr] = 1
          return acc
        }, {})
      } else if (current['Packet name']) {
        let target_name = parsedLine[parsedLine.length - 2]
        let packets = await this.api.get_all_tlm(target_name)
        suggestions = packets.reduce((acc, pkt) => {
          acc[pkt.packet_name] = pkt.description
          return acc
        }, {})
        suggestions['LATEST'] = 'LATEST values from all packets'
      } else if (current['Item name']) {
        let target_name = parsedLine[parsedLine.length - 3]
        let packet_name = parsedLine[parsedLine.length - 2]
        if (packet_name === 'LATEST') {
          let items = await this.api.get_all_tlm_item_names(target_name)
          suggestions = {}
          items.forEach((item) => {
            suggestions[item] = `LATEST ${item}`
          })
        } else {
          let packet = await this.api.get_tlm(target_name, packet_name)
          suggestions = packet.items.reduce((acc, item) => {
            acc[item.name] = item.description
            return acc
          }, {})
        }
      } else {
        // Not a special case so just use the param as is
        suggestions = current
      }

      result = Object.keys(suggestions || {}).map((x) => {
        let completions = {
          value: x + (more ? ' ' : ''),
          // We want the autoComplete to continue right up
          // to the last parameter
          command: more && 'startAutocomplete',
        }
        // Only add the meta (description) if we have a string
        // This prevents adding (Object) descriptions
        if (typeof suggestions[x] === 'string') {
          completions['meta'] = suggestions[x]
        }
        return completions
      })
    } else {
      // The snippet case where we just inject the snippet
      result = suggestions
    }
    callback(null, result)
  }
}
