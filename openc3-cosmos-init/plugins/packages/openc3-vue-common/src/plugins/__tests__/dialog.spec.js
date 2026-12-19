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

import { afterEach, describe, expect, it, vi } from 'vitest'

const root = { dialog: vi.fn() }
const confirmApp = { use: vi.fn(), mount: vi.fn(() => root) }
const createApp = vi.fn(() => confirmApp)

vi.mock('vue', () => ({ createApp }))
vi.mock('@/plugins', () => ({ vuetify: { name: 'vuetify' } }))
vi.mock('../dialog/ConfirmDialog.vue', () => ({
  default: { name: 'ConfirmDialog' },
}))

const { default: DialogPlugin } = await import('../dialog/index.js')

function installDialog() {
  const app = { provide: vi.fn(), config: { globalProperties: {} } }
  DialogPlugin.install(app)
  return app.config.globalProperties.$dialog
}

describe('Dialog plugin', () => {
  afterEach(() => {
    vi.unstubAllGlobals()
  })

  it('mounts the confirm dialog without a window.Vue global', () => {
    // Pages load vue as an ES module, so there is no global build on window
    vi.stubGlobal('window', {})
    const toolbar = { appendChild: vi.fn() }
    vi.stubGlobal('document', {
      createElement: vi.fn(() => ({})),
      querySelector: vi.fn(() => toolbar),
    })

    const dialog = installDialog()
    dialog.confirm('Delete it?', {})

    expect(createApp).toHaveBeenCalledWith({ name: 'ConfirmDialog' })
    expect(confirmApp.use).toHaveBeenCalledWith({ name: 'vuetify' })
    expect(toolbar.appendChild).toHaveBeenCalledTimes(1)
    expect(root.dialog).toHaveBeenCalledWith(
      expect.objectContaining({ text: 'Delete it?' }),
      expect.any(Function),
      expect.any(Function),
    )
  })
})
