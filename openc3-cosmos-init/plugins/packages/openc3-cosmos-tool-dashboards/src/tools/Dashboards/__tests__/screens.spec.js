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
import { Api } from '@openc3/js-common/services'
import { listScreens } from '../panels/screens'

vi.mock('@openc3/js-common/services', () => ({
  Api: { get: vi.fn(), post: vi.fn() },
}))

describe('listScreens', () => {
  it('names screens by their path under screens without the extension', async () => {
    Api.get.mockResolvedValue({
      data: [
        'INST/screens/adcs.txt',
        'INST/screens/hs.txt*',
        'INST/screens/subsystems/thermal.txt',
        'INST/screens/sub/dir/deep.txt*',
        'INST2/screens/adcs.txt',
      ],
    })
    expect(await listScreens()).toEqual({
      INST: ['ADCS', 'HS', 'SUBSYSTEMS/THERMAL', 'SUB/DIR/DEEP'],
      INST2: ['ADCS'],
    })
    expect(Api.get).toHaveBeenCalledWith('/openc3-api/screens')
  })
})
