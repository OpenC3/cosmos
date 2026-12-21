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

// A target's LATEST can hold every item of every packet, hundreds of
// thousands on a large target, and polling all of them every second swamps
// both cmd-tlm-api and the browser. So LATEST polls at most this many items
// besides the pinned ones. A target with no more items than that polls them
// all, and the search only filters the rows shown.
export const LATEST_MAX_ITEMS = 1000
// On a larger target LATEST lists nothing until the search has this many
// characters, then polls the closest matches
export const LATEST_MIN_SEARCH = 3
// The typo search, which only runs when nothing matches as typed, freezes
// the page for about 20 ms per 1,000 names (5 s for 270,000), so LATEST
// skips it on targets with more than this many items
export const LATEST_MAX_TYPO_ITEMS = 10000

// Whether a LATEST with this many item names polls every item rather than
// only the ones matching the search
export function latestListsAll(nameCount) {
  return nameCount <= LATEST_MAX_ITEMS
}

// The search LATEST's polled items are chosen by: '' when every item is
// polled, or when the search is too short to list any
export function latestSelectionSearch(search, nameCount) {
  const trimmed = search?.trim() ?? ''
  if (latestListsAll(nameCount) || trimmed.length < LATEST_MIN_SEARCH) {
    return ''
  }
  return trimmed
}

// Chooses the LATEST items to poll: the pinned items that exist, then every
// other item on a small target, or the closest search matches on a large
// one, at most LATEST_MAX_ITEMS. Hidden items are left out before the cap so
// they don't take up polling slots.
//   names: every LATEST item name, with nameSet the same names as a Set
//   search: from latestSelectionSearch
//   pinned: pinned item names, which may no longer exist
//   hidden: Set of names not shown (ignored items)
//   find(search): the names matching the search, closest first
// Returns the names to poll, how many items match, and how many of those
// are polled.
export function selectLatestItems({
  names,
  nameSet,
  search,
  pinned,
  hidden,
  find,
}) {
  let matches = []
  if (latestListsAll(names.length)) {
    matches = names
  } else if (search) {
    matches = find(search)
  }
  matches = matches.filter((name) => !hidden.has(name))
  const pinnedSet = new Set(pinned)
  const unpinned = matches.filter((name) => !pinnedSet.has(name))
  const shown = unpinned.slice(0, LATEST_MAX_ITEMS)
  return {
    itemNames: pinned.filter((name) => nameSet.has(name)).concat(shown),
    matchCount: matches.length,
    shownCount: matches.length - unpinned.length + shown.length,
  }
}
