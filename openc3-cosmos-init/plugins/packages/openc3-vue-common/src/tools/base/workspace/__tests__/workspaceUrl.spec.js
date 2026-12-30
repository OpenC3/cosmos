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

import { describe, expect, it } from 'vitest'
import { parseLayout } from '../layout'
import {
  composeWorkspaceUrl,
  parseWorkspaceUrl,
  sameUrl,
} from '../workspaceUrl'

const layout = parseLayout('r(1:50,c(2:50,3:50):50)')
const urls = {
  1: '/tools/cmdsender/INST/ABORT?scope=DEFAULT',
  2: '/tools/packetviewer/INST/HEALTH_STATUS',
  3: '/tools/scriptrunner?file=INST/procedures/a b&c.rb#x',
}

describe('composeWorkspaceUrl', () => {
  it('is just the URL of a single tool', () => {
    expect(composeWorkspaceUrl({ id: 2 }, urls, 2)).toBe(urls[2])
  })

  it('adds the layout and the other tools to the primary URL', () => {
    expect(composeWorkspaceUrl(layout, urls, 1)).toBe(
      '/tools/cmdsender/INST/ABORT?scope=DEFAULT' +
        '&panes=r(1:50,c(2:50,3:50):50)' +
        '&pane2=/tools/packetviewer/INST/HEALTH_STATUS' +
        '&pane3=/tools/scriptrunner?file=INST/procedures/a%20b%26c.rb%23x',
    )
  })

  it('reads back with any pane as the primary', () => {
    for (const primaryId of [1, 2, 3]) {
      const url = composeWorkspaceUrl(layout, urls, primaryId)
      expect(parseWorkspaceUrl(url)).toEqual({
        layout,
        urls,
        primaryId,
        primaryUrl: urls[primaryId],
      })
    }
  })
})

describe('parseWorkspaceUrl', () => {
  it("leaves a single tool's URL alone", () => {
    const url = '/tools/x?pane2=a&title=My%20Tool#y'
    expect(parseWorkspaceUrl(url)).toEqual({ layout: null, primaryUrl: url })
  })

  it('falls back to the primary tool when the layout is unusable', () => {
    for (const query of [
      'panes=nope',
      'panes=1',
      'panes=r(1:50,2:50)',
      'panes=r(1:50,2:50)&pane1=/tools/a&pane2=/tools/b',
    ]) {
      expect(parseWorkspaceUrl(`/tools/x?a=1&${query}`)).toEqual({
        layout: null,
        primaryUrl: '/tools/x?a=1',
      })
    }
  })
})

describe('sameUrl', () => {
  it('ignores how the query is encoded', () => {
    expect(sameUrl('/a?t=My%20Tool', '/a?t=My+Tool')).toBe(true)
    expect(sameUrl('/a?t=1', '/a?t=2')).toBe(false)
    expect(sameUrl('/a', '/b')).toBe(false)
    expect(sameUrl('/a', null)).toBe(false)
  })
})
