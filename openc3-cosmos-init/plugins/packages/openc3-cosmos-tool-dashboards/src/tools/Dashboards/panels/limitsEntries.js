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

import { baseKey } from '../composables/tlmPoller'

// The limits panel's out-of-limits items, keyed TGT__PKT__ITEM. Each entry is
// { targetName, packetName, itemName, state, since } where since is when it
// went out of limits (ms), or null if that isn't known.

// Adds or updates an item, or removes it once it's back in limits
export function setEntry(
  entries,
  targetName,
  packetName,
  itemName,
  state,
  since,
) {
  const key = baseKey({ targetName, packetName, itemName })
  const out = state && (state.startsWith('RED') || state.startsWith('YELLOW'))
  if (!out) {
    delete entries[key]
    return
  }
  const existing = entries[key]
  entries[key] = {
    targetName,
    packetName,
    itemName,
    state,
    // Keep the original time while the item stays out of limits
    since:
      existing && existing.state === state && existing.since
        ? existing.since
        : since,
  }
}

// Returns the entries for what's out of limits now (get_out_of_limits). An
// item still in the same state keeps the time it went out of limits.
export function resetEntries(previous, items) {
  const entries = {}
  for (const [targetName, packetName, itemName, state] of items) {
    const key = baseKey({ targetName, packetName, itemName })
    if (previous[key]) entries[key] = previous[key]
    setEntry(entries, targetName, packetName, itemName, state, null)
  }
  return entries
}

// The entries for a panel's targets (all of them when it lists none). A target
// the panel only names by role shows the items mapped into the role, since
// other faults on it aren't about the role (see panelRoles.js).
export function shownEntries(entries, { targets, roleTargets }) {
  return Object.values(entries).filter(
    ({ targetName, packetName, itemName }) => {
      if (targets.length && !targets.includes(targetName)) return false
      const role = roleTargets?.[targetName]
      return !role || role.items.includes(`${packetName}__${itemName}`)
    },
  )
}

// Applies a limits event from the LimitsEventsChannel
export function applyLimitsEvent(entries, event) {
  // The channel also sends LIMITS_SETTINGS and LIMITS_SET events
  if (event.type !== 'LIMITS_CHANGE' || event.suppress_stored) return
  setEntry(
    entries,
    event.target_name,
    event.packet_name,
    event.item_name,
    event.new_limits_state,
    Math.floor(event.time_nsec / 1_000_000),
  )
}
