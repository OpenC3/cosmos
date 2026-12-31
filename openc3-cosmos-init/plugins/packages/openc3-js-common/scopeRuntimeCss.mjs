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

// Limits a runtime's stylesheet to the parts of the page that belong to that
// runtime, so two Vuetify majors (which share class names) can be on one page.
// Each part's root element has the classes o3rt and o3rt-<id>, and a rule
// applies to an element only when its nearest o3rt ancestor (or itself) is
// this runtime's.
//
// The condition is a :where(), so every selector keeps its specificity and
// a plugin's own `.v-btn { ... }` overrides Vuetify exactly as it would on a
// page with one Vuetify. Don't replace it with @scope: scoping proximity comes
// before source order, so Vuetify would then beat the plugin's rule. Nor with
// a cascade layer, which reverses which !important rule wins.

export const MARKER = 'o3rt'

const PAGE_ROOT = /^(html|body|:root|:host)$/
// A rule on the page itself, such as html.v-overlay-scroll-blocked
const PAGE_STATE = /^(html|body|:root)[.:[]/

export const markerClass = (id) => `${MARKER}-${id}`

// "The nearest marker is own", for markers nested up to five deep. The shell,
// a tool, a widget and a nested widget are four.
export function nearestMarker(id) {
  const own = `.${markerClass(id)}`
  const other = `.${MARKER}:not(${own})`
  const within = (path) => `${path},${path} *`
  const ownOther = `${own} ${other}`
  const ownOtherOwn = `${ownOther} ${own}`
  const ownOtherOwnOther = `${ownOtherOwn} ${other}`
  const once = `:is(${within(own)}):not(${within(ownOther)})`
  const again = `:is(${within(ownOtherOwn)}):not(${within(ownOtherOwnOther)})`
  return `:where(${once},${again})`
}

// css with every rule limited to runtime id. With page: true the rules for the
// page itself (html, body, :root) also apply to the page, which one runtime,
// the shell's, has to style.
//
// The condition is about 250 characters and Vuetify has over 10,000 selectors,
// so it's written once: the whole sheet is nested in it and each selector
// refers to it with &. What CSS doesn't allow inside a rule goes outside.
export function scopeRuntimeCss(postcss, css, { id, page = false }) {
  const root = postcss.parse(css)
  const before = postcss.root()
  const after = postcss.root()
  renameKeyframes(root, id)
  const layers = layerOrder(root)
  if (layers.length) {
    before.append({ name: 'layer', params: layers.join(',') })
  }
  root.walkAtRules((rule) => {
    if (rule.name === 'layer' && !rule.nodes) rule.remove()
    else if (/^(charset|import)$/i.test(rule.name)) hoist(rule, before)
    else if (/^(property|font-face)$|keyframes$/i.test(rule.name)) {
      hoist(rule, after)
    }
  })
  root.walkRules((rule) => {
    const selectors = rule.selectors.map((selector) => selector.trim())
    const roots = selectors.filter((text) => PAGE_ROOT.test(text))
    const onPage = selectors.filter(
      (text) => isPage(text) && (page || !PAGE_ROOT.test(text)),
    )
    if (onPage.length) hoist(rule, after, rule.clone({ selectors: onPage }))
    if (roots.length) {
      const marker = rule.clone({
        selectors: roots.map((text) => markerSelector(text, id)),
      })
      marker.walkDecls(PAGE_ONLY, (decl) => decl.remove())
      if (marker.nodes.length) hoist(rule, after, marker)
    }
    const rest = selectors.filter((text) => !isPage(text))
    if (rest.length === 0) rule.remove()
    else rule.selectors = rest.map((text) => scopeSelector(text, '&'))
  })
  before.raws.semicolon = true
  return `${before}${nearestMarker(id)}{${root}}${after}`
}

// Every named layer (a, a.b, ...) in the order it first appears, which is what
// decides their priority. Stated up front because moving rules outside the
// nested sheet, and dropping the @layer statements it can't contain, would
// otherwise change it.
function layerOrder(root) {
  const names = new Set()
  root.walkAtRules('layer', (rule) => {
    const parents = []
    for (let node = rule.parent; node; node = node.parent) {
      if (node.name === 'layer') parents.unshift(node.params)
    }
    for (const name of rule.params.split(',')) {
      if (name.trim()) names.add([...parents, name.trim()].join('.'))
    }
  })
  return [...names]
}

// Declarations for the page that make no sense on a part of it. With overflow
// a marker would be a scroll container, and Vuetify would size menus to it
// instead of to the window. And a widget's text takes its color
// and size from the card it's on, which these would replace with the page's.
const PAGE_ONLY = /^(overflow|background|color$|font-size|height|min-height)/i

// Not part of any runtime: the import-map-overrides panel and the code editor's
// autocomplete popup, which are added to the page itself
const UNSCOPED = /^\.(imo-|ace_autocomplete)/

const isPage = (text) =>
  UNSCOPED.test(text) ||
  PAGE_ROOT.test(text) ||
  (PAGE_STATE.test(text) && !/[\s>+~]/.test(text))

// The marker stands in for the page at the same specificity: :not(o3rt) matches
// every element and counts as one element selector, like html.
const markerSelector = (text, id) =>
  text.startsWith(':')
    ? `.${markerClass(id)}`
    : `:where(.${markerClass(id)}):not(${MARKER})`

// Move node (or put copy, if given) into target, inside copies of the layers
// and media queries it was in
function hoist(node, target, copy) {
  let moved = copy ?? node.clone()
  for (let parent = node.parent; parent?.type === 'atrule';) {
    const wrapper = parent.clone({ nodes: [] })
    wrapper.append(moved)
    moved = wrapper
    parent = parent.parent
  }
  target.append(moved)
  if (!copy) node.remove()
}

// Insert the condition into the last compound selector, ahead of any
// pseudo-element, which has to stay last
export function scopeSelector(selector, condition) {
  const start = lastCompound(selector)
  const compound = selector.slice(start)
  const pseudo = pseudoElement(compound)
  const subject = compound.slice(0, pseudo)
  return (
    selector.slice(0, start) +
    (subject || '*') +
    condition +
    compound.slice(pseudo)
  )
}

function lastCompound(selector) {
  let depth = 0
  for (let i = selector.length - 1; i >= 0; i--) {
    const char = selector[i]
    if (selector[i - 1] === '\\') continue
    if (char === ')' || char === ']') depth++
    else if (char === '(' || char === '[') depth--
    else if (depth === 0 && /[\s>+~]/.test(char)) return i + 1
  }
  return 0
}

function pseudoElement(compound) {
  let depth = 0
  for (let i = 0; i < compound.length; i++) {
    const char = compound[i]
    if (char === '\\') i++
    else if (char === '(' || char === '[') depth++
    else if (char === ')' || char === ']') depth--
    else if (
      depth === 0 &&
      /^(::|:(before|after|first-line|first-letter)\b)/.test(compound.slice(i))
    ) {
      return i
    }
  }
  return compound.length
}

// @keyframes are global whatever the selector, so each runtime gets its own
function renameKeyframes(root, id) {
  const names = new Set()
  root.walkAtRules(/keyframes$/i, (rule) => {
    names.add(rule.params)
    rule.params = `${markerClass(id)}-${rule.params}`
  })
  root.walkDecls(/^(-webkit-)?animation(-name)?$/i, (decl) => {
    decl.value = decl.value
      .split(/([\s,]+)/)
      .map((word) => (names.has(word) ? `${markerClass(id)}-${word}` : word))
      .join('')
  })
}
