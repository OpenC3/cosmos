/*
# Copyright 2026 OpenC3, Inc.
# All Rights Reserved.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
# See LICENSE.md for more details.
*/

// COSMOS loads its modules with es-module-shims in shim mode, which runs a
// rewritten copy of each module rather than the file the server sent: every
// static import specifier becomes a blob: URL made for that page, import() and
// import.meta are rewritten, and a sourceURL comment naming the real URL is
// appended. V8 reports coverage for the rewritten copy, so:
//  - every page reports a different source for the same bundle (the blob URLs
//    differ), MCR identifies sources by their text, and so it keeps and
//    remaps one copy of every bundle and its sourcemap per page - which ran
//    the merge out of memory;
//  - the offsets are into the rewritten text, but the bundle's sourcemap is
//    for the file the server sent, so every range after the first import is
//    attributed to the wrong original code.
// unshimCoverage swaps the rewritten source for the served one and moves the
// offsets to match.

// Text es-module-shims inserts in one place is at most a blob: URL or an
// importShim._r["<url>"].m expression; what it removes is at most an
// import.meta or an import attribute clause
const MAX_INSERTED = 4096
const MAX_REMOVED = 256
// How many characters must match for the two texts to be back in step, longest
// first: consecutive rewritten imports can leave only ~20 characters between
// them (`";import{t as n}from"`)
const RESYNC = [32, 16, 8]

// Where both texts next continue with the same text, as [removed, inserted]
// counts from i and j, trying the longest match first
function resync(original, shimmed, i, j) {
  for (const length of RESYNC) {
    const window = shimmed.slice(j, j + MAX_INSERTED + length)
    for (let removed = 0; removed <= MAX_REMOVED; removed++) {
      if (i + removed >= original.length) break
      const at = window.indexOf(
        original.slice(i + removed, i + removed + length),
      )
      if (at !== -1) return [removed, at]
    }
  }
  return undefined
}

// The [shimmedStart, originalStart, length] runs of text the two have in
// common, in order. Returns undefined if they can't be lined up.
export function alignShimmed(original, shimmed) {
  const runs = []
  let i = 0
  let j = 0
  while (i < original.length && j < shimmed.length) {
    const start = i
    const shimmedStart = j
    while (
      i < original.length &&
      j < shimmed.length &&
      original.codePointAt(i) === shimmed.codePointAt(j)
    ) {
      i++
      j++
    }
    if (i > start) runs.push([shimmedStart, start, i - start])
    if (i === original.length || j === shimmed.length) break
    const step = resync(original, shimmed, i, j)
    if (!step) return undefined
    i += step[0]
    j += step[1]
  }
  // Only es-module-shims' own trailing comments may be left over
  if (i < original.length) return undefined
  return runs
}

// Maps an offset into the shimmed text to the original text. An offset in
// inserted text maps to where the insertion was made.
function offsetMapper(runs) {
  return (offset) => {
    let low = 0
    let high = runs.length - 1
    let found = -1
    while (low <= high) {
      const mid = (low + high) >> 1
      if (runs[mid][0] <= offset) {
        found = mid
        low = mid + 1
      } else {
        high = mid - 1
      }
    }
    if (found === -1) return 0
    const [shimmedStart, originalStart, length] = runs[found]
    return originalStart + Math.min(offset - shimmedStart, length)
  }
}

// Whether es-module-shims ran this script: it always appends the sourceURL
const isShimmed = (entry) =>
  typeof entry.source === 'string' &&
  entry.source.includes(`\n//# sourceURL=${entry.url}`)

// Rewrites V8 coverage entries for shimmed modules to the served source.
// fetchSource(url) returns the served text, or undefined if it can't. Entries
// that can't be lined up with it are dropped rather than reported wrongly, with
// a warning the first time for each URL.
const warned = new Set()
const skip = (url, reason) => {
  if (warned.has(url)) return
  warned.add(url)
  process.stderr.write(`Coverage skipped for ${url}: ${reason}\n`)
}

export async function unshimCoverage(entries, fetchSource) {
  const results = []
  for (const entry of entries) {
    // The shells es-module-shims builds for circular imports aren't our code
    if (entry.url.endsWith('?cycle')) continue
    if (!isShimmed(entry)) {
      results.push(entry)
      continue
    }
    const original = await fetchSource(entry.url)
    if (typeof original !== 'string') {
      skip(entry.url, 'could not fetch the served file')
      continue
    }
    const runs = alignShimmed(original, entry.source)
    if (!runs) {
      skip(entry.url, "could not line up es-module-shims' copy with it")
      continue
    }
    const map = offsetMapper(runs)
    results.push({
      ...entry,
      source: original,
      functions: entry.functions.map((fn) => ({
        ...fn,
        ranges: fn.ranges.map((range) => ({
          ...range,
          startOffset: map(range.startOffset),
          endOffset: map(range.endOffset),
        })),
      })),
    })
  }
  return results
}
