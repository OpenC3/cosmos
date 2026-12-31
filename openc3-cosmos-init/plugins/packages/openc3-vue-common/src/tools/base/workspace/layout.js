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

// The arrangement of tool panes, as a tree. A leaf is one pane, { id }. A
// split is { dir: 'row' | 'column', children, sizes }, where sizes are
// fractions that add up to 1. Every function returns a new tree.

const SIDES = {
  left: { dir: 'row', before: true },
  right: { dir: 'row', before: false },
  top: { dir: 'column', before: true },
  bottom: { dir: 'column', before: false },
}

const isPane = (node) => node.id !== undefined

export function isSplit(layout) {
  return !!layout && !isPane(layout)
}

export function paneIds(layout) {
  if (!layout) return []
  return isPane(layout) ? [layout.id] : layout.children.flatMap(paneIds)
}

// Keeps the tree minimal: a split inside a split of the same direction is
// merged into it, and a split with one child becomes that child
function split(dir, entries) {
  const flat = entries.flatMap(({ node, size }) =>
    node.dir === dir
      ? node.children.map((child, i) => ({
          node: child,
          size: size * node.sizes[i],
        }))
      : [{ node, size }],
  )
  if (flat.length === 0) return null
  if (flat.length === 1) return flat[0].node
  const total = flat.reduce((sum, { size }) => sum + size, 0)
  return {
    dir,
    children: flat.map(({ node }) => node),
    sizes: flat.map(({ size }) => size / total),
  }
}

function replacePane(node, id, replacement) {
  if (isPane(node)) return node.id === id ? replacement(node) : node
  return split(
    node.dir,
    node.children
      .map((child, i) => ({
        node: replacePane(child, id, replacement),
        size: node.sizes[i],
      }))
      .filter((entry) => entry.node),
  )
}

// Adds a pane on one side of targetId, which gives up half its space. With
// no targetId it goes on that side of the whole layout, with an equal share.
export function insertPane(layout, id, side, targetId = null) {
  if (!layout) return { id }
  const { dir, before } = SIDES[side]
  const beside = (node, share) => {
    const existing = { node, size: 1 - share }
    const added = { node: { id }, size: share }
    return split(dir, before ? [added, existing] : [existing, added])
  }
  if (targetId === null) {
    const count = layout.dir === dir ? layout.children.length : 1
    return beside(layout, 1 / (count + 1))
  }
  return replacePane(layout, targetId, (node) => beside(node, 0.5))
}

export function removePane(layout, id) {
  return layout && replacePane(layout, id, () => null)
}

// side is as for insertPane, or 'center' to trade places with targetId
export function movePane(layout, id, side, targetId = null) {
  if (id === targetId || !isSplit(layout)) return layout
  if (side === 'center') {
    const trade = (node) =>
      isPane(node)
        ? { id: { [id]: targetId, [targetId]: id }[node.id] ?? node.id }
        : { ...node, children: node.children.map(trade) }
    return trade(layout)
  }
  return insertPane(removePane(layout, id), id, side, targetId)
}

// Moves the divider after child `index` of the split at `path` (child indexes
// from the root) to `position`, a fraction of that split. Neither neighbor
// shrinks below `min`, also a fraction of the split.
export function resizeSplit(layout, path, index, position, min = 0) {
  if (path.length > 0) {
    const [child, ...rest] = path
    const children = [...layout.children]
    children[child] = resizeSplit(children[child], rest, index, position, min)
    return { ...layout, children }
  }
  const start = layout.sizes.slice(0, index).reduce((a, b) => a + b, 0)
  const both = layout.sizes[index] + layout.sizes[index + 1]
  const smallest = Math.min(min, both / 2)
  const size = Math.min(Math.max(position - start, smallest), both - smallest)
  const sizes = [...layout.sizes]
  sizes[index] = size
  sizes[index + 1] = both - size
  return { ...layout, sizes }
}

// Where everything goes, as fractions of the whole area. A divider's area is
// the split it belongs to, and its start, end, and position (all fractions of
// that split) are the edges of the two neighbors it moves between.
export function layoutAreas(layout) {
  const panes = {}
  const dividers = []
  const visit = (node, area, path) => {
    if (isPane(node)) {
      panes[node.id] = area
      return
    }
    let start = 0
    node.children.forEach((child, index) => {
      const size = node.sizes[index]
      const position = start + size
      visit(
        child,
        node.dir === 'row'
          ? {
              ...area,
              left: area.left + start * area.width,
              width: size * area.width,
            }
          : {
              ...area,
              top: area.top + start * area.height,
              height: size * area.height,
            },
        [...path, index],
      )
      if (index < node.children.length - 1) {
        dividers.push({
          key: [...path, index].join('.'),
          dir: node.dir,
          path,
          index,
          area,
          start,
          position,
          end: position + node.sizes[index + 1],
        })
      }
      start = position
    })
  }
  if (layout) visit(layout, { left: 0, top: 0, width: 1, height: 1 }, [])
  return { panes, dividers }
}

// The URL form: r(1:50,c(2:50,3:50):50) is pane 1 on the left half with panes
// 2 and 3 stacked on the right half
export function serializeLayout(layout) {
  if (isPane(layout)) return String(layout.id)
  const children = layout.children.map(
    (child, i) =>
      `${serializeLayout(child)}:${Number((layout.sizes[i] * 100).toFixed(1))}`,
  )
  return `${layout.dir === 'row' ? 'r' : 'c'}(${children.join(',')})`
}

// Returns null when the text isn't a valid layout
export function parseLayout(text) {
  const tokens = text.match(/[rc]\(|\d+(?:\.\d+)?|[:,)]/g) ?? []
  if (tokens.join('') !== text) return null
  const expect = (token) => {
    if (tokens.shift() !== token) throw new SyntaxError(`Expected ${token}`)
  }
  const number = (pattern) => {
    const token = tokens.shift()
    if (!pattern.test(token) || Number(token) <= 0) {
      throw new SyntaxError(`Unexpected ${token}`)
    }
    return Number(token)
  }
  const parseNode = () => {
    if (tokens[0] !== 'r(' && tokens[0] !== 'c(') {
      return { id: number(/^\d+$/) }
    }
    const dir = tokens.shift() === 'r(' ? 'row' : 'column'
    const entries = []
    do {
      const node = parseNode()
      expect(':')
      entries.push({ node, size: number(/^[\d.]+$/) })
    } while (tokens[0] === ',' && tokens.shift())
    expect(')')
    return split(dir, entries)
  }
  try {
    const layout = parseNode()
    const ids = paneIds(layout)
    if (tokens.length > 0 || new Set(ids).size !== ids.length) return null
    return layout
  } catch (error) {
    if (error instanceof SyntaxError) return null
    throw error
  }
}
