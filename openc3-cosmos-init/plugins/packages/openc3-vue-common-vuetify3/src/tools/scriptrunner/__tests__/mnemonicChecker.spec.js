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

import { expect, it, vi } from 'vitest'
import MnemonicChecker from '../autocomplete/mnemonicChecker'

vi.mock('@openc3/js-common/services', () => ({
  Api: {
    get: (url) =>
      Promise.resolve({ data: url.includes('/cmd') ? ['cmd'] : ['tlm'] }),
  },
  OpenC3Api: class {
    get_target_names() {
      return Promise.resolve([])
    }
  },
}))

it('lists skipped lines in the order they appear in the script', async () => {
  const checker = new MnemonicChecker()
  await vi.waitFor(() =>
    expect(checker.cmdKeywordExpressions).not.toHaveLength(0),
  )
  const script = Array(11).fill('cmd("#{target} ABORT")').join('\n')

  const { skipped } = await checker.checkText(script)

  expect(skipped).toEqual([1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11])
})
