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
import { createSSRApp } from 'vue'
import { renderToString } from 'vue/server-renderer'
import Config from '../Config'

// Needs a browser
vi.mock('@openc3/js-common/services', () => ({ OpenC3Api: class {} }))

describe('Config', () => {
  it("doesn't share data between components that use it", async () => {
    const instances = []
    const Tool = {
      mixins: [Config],
      data: () => ({ configKey: 'tool', graphs: [] }),
      created() {
        instances.push(this)
      },
      render: () => null,
    }
    await renderToString(createSSRApp(Tool))
    await renderToString(createSSRApp(Tool))

    instances[0].graphs.push('graph')
    expect(instances[1].graphs).toEqual([])
  })
})
