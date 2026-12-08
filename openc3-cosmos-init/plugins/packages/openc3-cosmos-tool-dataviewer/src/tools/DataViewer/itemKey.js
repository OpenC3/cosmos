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

// Key of an item's value in the streamed ITEMS data. DataViewer filters the
// entries for each tab with it and ItemTableComponent reads its columns with it.
// AddComponentDialog sets cmdOrTlm to 'CMD' or 'TLM'.
export function itemKey(item) {
  let key = `${item.mode}__${item.cmdOrTlm}__${item.targetName}__${item.packetName}__${item.itemName}`
  if (item.mode === 'DECOM') key += `__${item.valueType}`
  return key
}

// Key DataViewer subscribes to an item with. It keeps the item's cmdOrTlm so a
// command item isn't streamed from a telemetry packet with the same names.
export function itemSubscriptionKey(item) {
  return `DECOM__${item.cmdOrTlm}__${item.targetName}__${item.packetName}__${item.itemName}__${item.valueType}`
}
