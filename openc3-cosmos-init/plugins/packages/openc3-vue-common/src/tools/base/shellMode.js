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

// ?chromeless=1 leaves out the nav, app bar, and footer
export function isChromeless() {
  return !!new URLSearchParams(globalThis.location.search).get('chromeless')
}

// Whether this whole page is in a tool pane of another COSMOS page, which has
// the nav and everything else around the tool (see toolMount.js)
export function isToolFrame() {
  return globalThis.frameElement?.dataset.openc3ToolFrame !== undefined
}
