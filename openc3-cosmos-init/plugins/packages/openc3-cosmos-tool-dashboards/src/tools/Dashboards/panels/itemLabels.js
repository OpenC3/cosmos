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

// Labels for all the items of a panel: their names, with the target when the items
// mix targets. Items of one target with the same name, such as MEAS_VOLTAGE of two
// channels, get the instance (CH1) if that tells them apart, and else the packet.
export function itemLabels(items) {
  const multiTarget = new Set(items.map((item) => item.targetName)).size > 1
  const nameOf = (item) => `${item.targetName} ${item.itemName}`
  const sources = new Map()
  for (const item of items) {
    const packets = sources.get(nameOf(item)) ?? new Map()
    sources.set(nameOf(item), packets.set(item.packetName, item.instance))
  }
  return items.map((item) => {
    const packets = sources.get(nameOf(item))
    const parts = [item.itemName]
    if (packets.size > 1) {
      const instances = new Set([...packets.values()].filter(Boolean))
      parts.unshift(
        instances.size === packets.size ? item.instance : item.packetName,
      )
    }
    if (multiTarget) parts.unshift(item.targetName)
    return parts.join(' ')
  })
}

export function itemLabel(items, item) {
  return itemLabels(items)[items.indexOf(item)]
}
