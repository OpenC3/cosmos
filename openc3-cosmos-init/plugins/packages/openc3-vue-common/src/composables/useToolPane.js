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

import { inject } from 'vue'

export const TOOL_PANE = 'openc3ToolPane'

const WHOLE_PAGE = { isActive: () => true, isTiled: () => false }

/**
 * The pane this tool is in. Several tools can be on the page at once, so a
 * tool that listens for keys on the window should ignore them unless
 * isActive().
 *
 * @returns {{ isActive: () => boolean, isTiled: () => boolean }}
 */
export function useToolPane() {
  return inject(TOOL_PANE, WHOLE_PAGE)
}
