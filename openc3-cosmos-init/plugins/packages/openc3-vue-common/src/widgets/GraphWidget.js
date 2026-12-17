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

import { sub, parse } from 'date-fns'
import Widget from './Widget'

export default {
  mixins: [Widget],
  data: function () {
    return {
      id: Math.floor(Math.random() * 100000000000), // Unique-ish
      state: 'start',
      // LINEGRAPH names its item as parameters, ARRAYPLOT takes none and adds
      // them all with SETTING ITEM. Only seed an item if we were given one,
      // otherwise we subscribe to undefined/undefined/undefined and plot an
      // empty series for it.
      items: this.parameters[0]
        ? [
            {
              targetName: this.parameters[0],
              packetName: this.parameters[1],
              itemName: this.parameters[2],
              valueType: this.parameters[3] || 'CONVERTED',
              reduced: this.parameters[4] || 'DECOM',
              reducedType: this.parameters[5] || null,
            },
          ]
        : [],
      startTime: null,
      // 1hr of data by default
      secondsGraphed: 3600,
      pointsSaved: 3600,
      pointsGraphed: 3600,
      // Make it a decently sized graph
      size: {
        height: 300,
        width: 400,
      },
    }
  },
  created: function () {
    this.appliedSettings.forEach((setting) => {
      switch (setting[0]) {
        case 'ITEM':
          this.items.push({
            targetName: setting[1],
            packetName: setting[2],
            itemName: setting[3],
            valueType: setting[4] || 'CONVERTED',
            reduced: setting[5] || 'DECOM',
            reducedType: setting[6] || null,
          })
          break
        case 'STARTTIME': {
          let date = parse(setting[1], 'yyyy/MM/dd HH:mm:ss', new Date())
          this.startTime = date.getTime() * 1000000 // nanoseconds
          break
        }
        case 'HISTORY': {
          let amount = Number.parseInt(
            setting[1].slice(0, setting[1].length - 1),
          )
          let key = null
          let multiplier = 1
          switch (setting[1][setting[1].length - 1]) {
            case 'd':
              key = 'days'
              multiplier = 3600 * 24
              break
            case 'h':
              key = 'hours'
              multiplier = 3600
              break
            case 'm':
              key = 'minutes'
              multiplier = 60
              break
            case 's':
              key = 'seconds'
              break
            default:
              throw new Error(`Unknown time suffix: ${setting[1]}!`)
          }
          let obj = {}
          obj[key] = amount
          this.startTime = sub(new Date(), obj).getTime() * 1000000
          if (amount * multiplier > this.secondsGraphed) {
            this.secondsGraphed = amount * multiplier
          }
          if (amount * multiplier > this.pointsSaved) {
            this.pointsSaved = amount * multiplier
          }
          if (amount * multiplier > this.pointsGraphed) {
            this.pointsGraphed = amount * multiplier
          }
          break
        }
        case 'SECONDSGRAPHED':
          this.secondsGraphed = Number.parseInt(setting[1])
          break
        case 'POINTSSAVED':
          this.pointsSaved = Number.parseInt(setting[1])
          break
        case 'POINTSGRAPHED':
          this.pointsGraphed = Number.parseInt(setting[1])
          break
        case 'SIZE':
          this.size.width = Number.parseInt(setting[1])
          this.size.height = Number.parseInt(setting[2])
          break
      }
    })
    const validationIds = []
    this.items = this.items.map((item) => {
      const parsed = this.parseItemName(item.itemName)
      if (parsed.arrayIndex !== null) {
        // Keep the original bracketed name on the item; record the index so
        // downstream consumers can pick the element.
        this.arrayIndex = parsed.arrayIndex
      } else {
        // Un-escape [[...]] for real items whose names contain brackets;
        // a no-op for plain names.
        item.itemName = parsed.name
      }
      // Validate the base name, not the streaming name: ARY[0] is a valid
      // thing to stream but the packet only has an item called ARY, so
      // get_tlm_available would report every array element as nonexistent.
      validationIds.push(
        `${item.targetName}__${item.packetName}__${parsed.name}__${item.valueType}`,
      )
      // We don't emit 'addItem' because graphWidgets use streams in realtime
      // and manage their own playback requests
      return item
    })
    // We still want to know if any of them don't exist. Streaming just never
    // sends data for a bad item, so without this the screen looks fine and the
    // series stays empty.
    this.checkScreenItems(validationIds)
  },
}
