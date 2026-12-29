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

import { describe, expect, it, vi } from 'vitest'
import MnemonicChecker from '../autocomplete/mnemonicChecker'

vi.mock('@openc3/js-common/services', () => ({
  Api: {
    get: (url) =>
      Promise.resolve({
        data: url.endsWith('/cmd') ? ['cmd'] : ['check', 'wait_check'],
      }),
  },
  OpenC3Api: class {
    get_target_names() {
      return Promise.resolve(['INST'])
    }
    get_all_cmds() {
      return Promise.resolve([{ packet_name: 'ABORT', items: [] }])
    }
  },
}))

async function check(...lines) {
  const checker = new MnemonicChecker()
  // The constructor doesn't return its requests
  await vi.waitFor(() => {
    expect(checker.targets).toHaveProperty('INST')
    expect(checker.cmdKeywordExpressions).not.toHaveLength(0)
    expect(checker.tlmKeywordExpressions).not.toHaveLength(0)
  })
  const { skipped, problems } = await checker.checkText(lines.join('\n'))
  return {
    skipped,
    problems: problems.map(({ lineNumber, error }) => [lineNumber, error]),
  }
}

describe('MnemonicChecker', () => {
  it("finds targets which don't exist", async () => {
    expect(await check('cmd("INST ABORT")', 'cmd("NOPE ABORT")')).toEqual({
      skipped: [],
      problems: [[2, 'Target "NOPE" does not exist.']],
    })
  })

  it("doesn't check roles, which have no target until the script runs", async () => {
    expect(
      await check(
        'ontology_role("SWITCH")',
        'cmd("$SWITCH OFF")',
        'cmd("$SWITCH", "OFF")',
        'wait_check("$BUS STATUS MEAS_VOLTAGE < 0.5", 10)',
      ),
    ).toEqual({ skipped: [2, 3, 4], problems: [] })
  })
})
