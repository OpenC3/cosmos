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

import { isSplit, paneIds, parseLayout, serializeLayout } from './layout'

// One tool has a plain URL, the same as if it were the only tool there is.
// With several, the URL is the primary pane's own URL plus the layout and the
// other panes' URLs:
//   /tools/cmdsender/INST/ABORT?panes=r(1:50,2:50)&pane2=/tools/packetviewer
// The primary pane is the one in the layout without a pane<id> parameter.
const LAYOUT_PARAM = 'panes'
const PANE_PARAM = /^pane(\d+)$/

function splitUrl(url) {
  const [, path, query = '', hash = ''] = url.match(
    /^([^?#]*)(?:\?([^#]*))?(#.*)?$/,
  )
  return { path, params: query.split('&').filter(Boolean), hash }
}

function joinUrl({ path, params, hash }) {
  return path + (params.length ? `?${params.join('&')}` : '') + hash
}

// The characters these leave alone are legal in a query, and easier to read
function encodeParam(value) {
  return encodeURIComponent(value).replaceAll(
    /%(?:2F|3A|2C|3F|3D)/g,
    decodeURIComponent,
  )
}

export function composeWorkspaceUrl(layout, urls, primaryId) {
  const primary = urls[primaryId]
  if (!isSplit(layout)) return primary
  const { path, params, hash } = splitUrl(primary)
  return joinUrl({
    path,
    params: [
      ...params,
      `${LAYOUT_PARAM}=${serializeLayout(layout)}`,
      ...paneIds(layout)
        .filter((id) => id !== primaryId)
        .map((id) => `pane${id}=${encodeParam(urls[id])}`),
    ],
    hash,
  })
}

// Returns { layout, urls, primaryId }, or with a null layout when the URL is
// for a single tool, whose own URL is then in primaryUrl
export function parseWorkspaceUrl(url) {
  const { path, params, hash } = splitUrl(url)
  const search = new URLSearchParams(params.join('&'))
  if (!search.has(LAYOUT_PARAM)) return { layout: null, primaryUrl: url }
  const name = (param) => param.split('=')[0]
  const primaryUrl = joinUrl({
    path,
    params: params.filter(
      (param) => name(param) !== LAYOUT_PARAM && !PANE_PARAM.test(name(param)),
    ),
    hash,
  })
  const layout = parseLayout(search.get(LAYOUT_PARAM))
  const urls = {}
  for (const id of paneIds(layout)) {
    urls[id] = search.get(`pane${id}`)
  }
  const missing = paneIds(layout).filter((id) => !urls[id])
  if (!isSplit(layout) || missing.length !== 1) {
    return { layout: null, primaryUrl }
  }
  const [primaryId] = missing
  urls[primaryId] = primaryUrl
  return { layout, urls, primaryId, primaryUrl }
}

// Whether two URLs are the same apart from how their query is encoded, which
// vue-router changes when it rewrites the current URL
export function sameUrl(a, b) {
  if (a === b) return true
  if (!a || !b) return false
  const [first, second] = [splitUrl(a), splitUrl(b)]
  return (
    first.path === second.path &&
    first.hash === second.hash &&
    new URLSearchParams(first.params.join('&')).toString() ===
      new URLSearchParams(second.params.join('&')).toString()
  )
}
