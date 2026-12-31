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

// Components with more than one root element have a text node as their $el
const elementOf = (node) => (node?.closest ? node : node?.parentElement)

/**
 * The element that scrolls the tool that node is in, or null if that's the
 * window. Each tool scrolls in its own pane when there's more than one on the
 * page.
 */
export function toolScroller(node) {
  return (
    elementOf(node)?.closest('[data-tool-pane="tiled"] > .tool-pane-body') ??
    null
  )
}

/**
 * Where to look for a tool's own elements, since other tools on the page can
 * have elements that match the same selector
 */
export function toolRoot(node) {
  return elementOf(node)?.closest('[data-tool-pane]') ?? document
}
