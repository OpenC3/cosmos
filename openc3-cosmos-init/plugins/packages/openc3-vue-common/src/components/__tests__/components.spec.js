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

const api = vi.hoisted(() => ({ get: vi.fn() }))
vi.mock('@openc3/js-common/services', () => ({
  Api: api,
  Cable: class {},
  OpenC3Api: class {},
  logUnlessAuthRequired: () => {},
}))
vi.mock('uplot', () => ({ default: {} }))
vi.mock('uplot/dist/uPlot.min.css', () => ({}))
vi.mock('@/plugins/store', () => ({ useStore: () => ({}) }))
vi.mock('@/util', () => ({
  TimeFilters: {},
  getCachedSetting: () => Promise.resolve('ampm'),
  peekCachedSetting: () => 'ampm',
}))
vi.mock('@/icons', () => ({ AstroStatusColors: {}, UnknownToAstroStatus: {} }))
vi.mock('../ace', () => ({ AceEditorModes: {} }))
vi.mock('../GraphEditDialog.vue', () => ({ default: {} }))

import Graph from '../Graph.vue'
import LogMessages from '../LogMessages.vue'
import OpenC3TimePicker from '../OpenC3TimePicker.vue'
import OutputDialog from '../OutputDialog.vue'
import ScriptChooser from '../ScriptChooser.vue'

// Stands in for the link a download clicks
function stubLink() {
  const link = { setAttribute: vi.fn(), click: vi.fn() }
  vi.stubGlobal('document', { createElement: () => link })
  vi.stubGlobal('URL', { createObjectURL: () => 'blob:test' })
  return link
}

afterEach(() => {
  vi.unstubAllGlobals()
})

describe('Graph limits', () => {
  it('starts the red low shading at the top of a plot below that limit', () => {
    const ctx = { fillRect: vi.fn() }
    for (const name of ['save', 'restore', 'beginPath', 'stroke']) {
      ctx[name] = () => {}
    }
    ctx.moveTo = ctx.lineTo = ctx.stroke
    const plugin = Graph.methods.linesPlugin.call({
      drawnLimits: () => [20, 30, 40, 50],
      lines: [],
    })
    plugin.hooks.draw({
      ctx,
      bbox: { left: 5, width: 100 },
      scales: { y: { min: 0, max: 10 } },
      // The plot is 100 high, with 10 at its top
      valToPos: (value) => 100 - value * 10,
    })
    expect(ctx.fillRect.mock.calls).toEqual([[5, 0, 100, 100]])
  })
})

describe('LogMessages download', () => {
  it('leaves the order of the shown messages alone', () => {
    stubLink()
    const shownData = [{ time: 3 }, { time: 2 }, { time: 1 }]
    LogMessages.methods.downloadLog.call({ shownData })
    expect(shownData.map(({ time }) => time)).toEqual([3, 2, 1])
  })
})

describe('OpenC3TimePicker cancel', () => {
  it('puts back the time from before the picker opened', () => {
    const picker = {
      ...OpenC3TimePicker.methods,
      modelValue: '08:00:00',
      timeFormat: '24hr',
      tempTime: '11:30:00',
      inputValue: '11:30:00',
      menu: true,
    }
    picker.cancel()
    expect(picker.inputValue).toBe('08:00:00')
    expect(picker.menu).toBe(false)
  })
})

describe('OutputDialog download', () => {
  const dialog = { editor: { getValue: () => 'text' } }

  it('needs no type or name when it has a filename', () => {
    const link = stubLink()
    OutputDialog.methods.download.call({
      ...dialog,
      type: null,
      name: null,
      filename: 'target.txt',
    })
    expect(link.setAttribute).toHaveBeenCalledWith('download', 'target.txt')
  })

  it('is named by its type and name without a filename', () => {
    const link = stubLink()
    OutputDialog.methods.download.call({
      ...dialog,
      type: 'Target',
      name: 'INST',
      filename: null,
    })
    expect(link.setAttribute).toHaveBeenCalledWith(
      'download',
      'target_inst.json',
    )
  })
})

describe('ScriptChooser', () => {
  it('shows it is loading until the scripts arrive', async () => {
    const { promise, resolve } = Promise.withResolvers()
    api.get.mockReturnValue(promise)
    const chooser = { modelValue: null, loading: false }
    ScriptChooser.created.call(chooser)
    expect(chooser.loading).toBe(true)
    resolve({ data: ['INST/procedures/a.rb', 'INST/data.bin'] })
    await vi.waitFor(() => expect(chooser.loading).toBe(false))
    expect(chooser.items).toEqual(['INST/procedures/a.rb'])
  })
})
