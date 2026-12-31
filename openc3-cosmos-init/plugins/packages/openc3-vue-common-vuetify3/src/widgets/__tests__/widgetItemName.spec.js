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

const getItemCalls = []

vi.mock('@openc3/js-common/services', () => ({
  Api: class {},
  ConfigParserError: class extends Error {},
  OpenC3Api: class {
    get_item(...args) {
      getItemCalls.push(args)
      return Promise.resolve(null)
    }
  },
}))
vi.mock('@/plugins/store', () => ({ useStore: () => ({}) }))
vi.mock('@/util', () => ({ TimeFilters: {} }))
vi.mock('../../composables/useCurrentLimitsSet', () => ({
  useCurrentLimitsSet: () => ({ release() {} }),
}))

const { default: Widget } = await import('../Widget')
const { default: VWidget } = await import('../VWidget')
const { default: BarColumn } = await import('../BarColumn')

// A stand-in for the component instance: props, the mixin's own data and the
// methods created() calls. Options API data() reads props from this.
function instance(mixin, parameters) {
  const ctx = {
    parameters,
    value: null,
    limitsState: null,
    screenTimeZone: null,
    timeZone: 'local',
    appliedSettings: [],
    $emit: vi.fn(),
    ...Widget.methods,
    ...mixin.methods,
  }
  return Object.assign(ctx, mixin.data.call(ctx))
}

// Widgets are created again with the same parameters array when they
// remount, such as a Limits Monitor row coming back into view on a page
function mountTwice(mixin, parameters) {
  const first = instance(mixin, parameters)
  mixin.created.call(first)
  const second = instance(mixin, parameters)
  mixin.created.call(second)
  return [first, second]
}

describe('VWidget item names', () => {
  it('keeps an escaped item name with brackets across remounts', () => {
    const parameters = ['INST', 'HEALTH_STATUS', 'BRACKET[[0]]']
    const mounts = mountTwice(VWidget, parameters)
    expect(parameters).toEqual(['INST', 'HEALTH_STATUS', 'BRACKET[[0]]'])
    for (const mount of mounts) {
      expect(mount.itemName).toBe('BRACKET[0]')
      expect(mount.arrayIndex).toBe(null)
      // Without a type parameter the widget shows FORMATTED
      expect(mount.valueId).toBe('INST__HEALTH_STATUS__BRACKET[0]__FORMATTED')
    }
  })

  it('keeps an array index across remounts', () => {
    const parameters = ['INST', 'HEALTH_STATUS', 'ARY[2]', 'RAW']
    const mounts = mountTwice(VWidget, parameters)
    expect(parameters).toEqual(['INST', 'HEALTH_STATUS', 'ARY[2]', 'RAW'])
    for (const mount of mounts) {
      expect(mount.itemName).toBe('ARY')
      expect(mount.arrayIndex).toBe(2)
      expect(mount.valueId).toBe('INST__HEALTH_STATUS__ARY__RAW')
    }
  })

  it('uses the item name as given when the value is passed in', () => {
    const ctx = instance(VWidget, ['INST', 'HEALTH_STATUS', 'ARY[2]'])
    ctx.value = 5
    ctx.limitsState = 'GREEN'
    VWidget.created.call(ctx)
    expect(ctx.itemName).toBe('ARY[2]')
    expect(ctx.valueId).toBe(null)
  })
})

describe('BarColumn item names', () => {
  it('keeps an escaped item name with brackets across remounts', () => {
    getItemCalls.length = 0
    const parameters = ['INST', 'HEALTH_STATUS', 'BRACKET[[0]]']
    const mounts = mountTwice(BarColumn, parameters)
    expect(parameters).toEqual(['INST', 'HEALTH_STATUS', 'BRACKET[[0]]'])
    expect(getItemCalls).toEqual([
      ['INST', 'HEALTH_STATUS', 'BRACKET[0]'],
      ['INST', 'HEALTH_STATUS', 'BRACKET[0]'],
    ])
    for (const mount of mounts) {
      expect(mount.itemName).toBe('BRACKET[0]')
      expect(mount.valueId).toBe('INST__HEALTH_STATUS__BRACKET[0]__CONVERTED')
    }
  })
})
