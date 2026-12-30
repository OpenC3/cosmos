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

import { beforeAll, describe, expect, it, vi } from 'vitest'
import { ref, shallowRef } from 'vue'
import { useTargetDashboards } from '../composables/useTargetDashboards'
import { parseDashboard, serializeDashboard } from '../dashboardParser'
import { navigator } from '../navigator/navigatorStore'
import { registerPanelType } from '../panels/registry'
import {
  isTargetDashboard,
  listedDashboards,
  targetDashboards,
} from '../targetDashboards'

const instance = (target_name, ontology, name = null, ...versions) => ({
  target_name,
  ontology,
  versions: versions.length ? versions : ['1.0'],
  instance: name,
  telemetry: {},
  commands: {},
})

beforeAll(() => {
  const types = [
    ['POWER_SUPPLY', { ontology: 'POWER_SUPPLY 1', defaults: { w: 5, h: 6 } }],
    ['SWITCH', { ontology: 'SWITCH 1', defaults: { w: 3, h: 4 } }],
    ['BATTERY', { ontology: 'BATTERY 1', defaults: { w: 3, h: 3 } }],
    ['GAMEPAD', { ontology: 'GAMEPAD 1', defaults: { w: 5, h: 7 } }],
    ['MOBILE_BASE', { ontology: 'MOBILE_BASE 0.1', hidden: true }],
  ]
  for (const [name, definition] of types) {
    expect(registerPanelType(name, { component: {}, ...definition })).toBeNull()
  }
})

const describePanels = (model) =>
  model.panels.map(
    ({ type, targets, x, y, w, h }) => `${type} ${targets} ${x} ${y} ${w} ${h}`,
  )

// How many panels cover each cell of the grid
function coverage({ panels }) {
  const rows = Math.max(...panels.map(({ y, h }) => y + h))
  const cells = Array(rows * 12).fill(0)
  for (const { x, y, w, h } of panels) {
    for (let row = y; row < y + h; row++) {
      for (let column = x; column < x + w; column++) cells[row * 12 + column]++
    }
  }
  return [...new Set(cells)]
}

describe('targetDashboards', () => {
  it('has a panel for each instance, and the limits of the target', () => {
    const channels = ['CH1', 'CH2', 'CH3']
    const instances = channels.flatMap((channel) => [
      instance('PS', 'POWER_SUPPLY', channel),
      instance('PS', 'SWITCH', channel),
    ])
    const model = targetDashboards(instances)['PS/_STANDARD']
    expect(model.title).toBe('PS Standard Panels')
    expect(describePanels(model)).toEqual([
      'POWER_SUPPLY PS CH1 0 0 6 6',
      'POWER_SUPPLY PS CH2 6 0 6 6',
      'POWER_SUPPLY PS CH3 0 6 6 6',
      'SWITCH PS CH1 6 6 3 6',
      'SWITCH PS CH2 9 6 3 6',
      'SWITCH PS CH3 0 12 6 6',
      'LIMITS PS 6 12 6 6',
    ])
  })

  describe('with a switch', () => {
    const onAndOff = { ON: {}, OFF: {} }
    const reports = (items) => ({ STATUS: { items } })
    const supply = {
      ...instance('PS', 'POWER_SUPPLY', 'CH1'),
      commands: onAndOff,
      telemetry: reports({
        OUTPUT: [['STATUS', 'OUTPUT_1']],
        MEAS_VOLTAGE: [['STATUS', 'VOLTS_1']],
      }),
    }
    const relay = (item, target = 'PS') => ({
      ...instance(target, 'SWITCH', 'CH1'),
      commands: onAndOff,
      telemetry: reports({ STATE: [['STATUS', item]] }),
    })
    const types = (...instances) =>
      Object.values(targetDashboards(instances)).flatMap(({ panels }) =>
        panels.map(({ type }) => type),
      )

    it('leaves it out when another panel switches the same thing', () => {
      expect(types(supply, relay('OUTPUT_1'))).toEqual([
        'POWER_SUPPLY',
        'LIMITS',
      ])
    })

    it('keeps it when it is something else', () => {
      const both = ['POWER_SUPPLY', 'SWITCH', 'LIMITS']
      expect(types(supply, relay('OUTPUT_2'))).toEqual(both)
      // Nothing reported, so there's no telling
      expect(types(supply, { ...relay('OUTPUT_1'), telemetry: {} })).toEqual(
        both,
      )
      expect(types(supply, relay('OUTPUT_1', 'OTHER'))).toHaveLength(4)
    })

    it('keeps it when nothing else shown can switch it', () => {
      const readOnly = { ...supply, commands: {} }
      expect(types(readOnly, relay('OUTPUT_1'))).toContain('SWITCH')
      const noPanel = { ...supply, versions: ['2.0'] }
      expect(types(noPanel, relay('OUTPUT_1'))).toEqual(['SWITCH', 'LIMITS'])
    })
  })

  it('fills every row, whatever the target implements', () => {
    const ontologies = ['POWER_SUPPLY', 'SWITCH', 'BATTERY', 'GAMEPAD']
    for (let count = 1; count <= 12; count++) {
      const instances = Array.from({ length: count }, (_, i) =>
        instance('T', ontologies[(i * count) % 4], `N${i}`),
      )
      const model = targetDashboards(instances)['T/_STANDARD']
      expect(model.panels).toHaveLength(count + 1)
      expect(coverage(model)).toEqual([1])
    }
  })

  it('has the panels which work with any version the target meets', () => {
    const made = targetDashboards([
      instance('NEWER', 'BATTERY', null, '1.0', '2.0'),
      instance('NEWEST', 'BATTERY', null, '2.0'),
    ])
    expect(Object.keys(made)).toEqual(['NEWER/_STANDARD'])
  })

  it('is one dashboard per target, in order', () => {
    const made = targetDashboards([
      instance('XBOX', 'GAMEPAD'),
      instance('DUALSENSE', 'BATTERY'),
      instance('DUALSENSE', 'GAMEPAD'),
    ])
    expect(Object.keys(made)).toEqual(['DUALSENSE/_STANDARD', 'XBOX/_STANDARD'])
    expect(made['DUALSENSE/_STANDARD'].panels).toHaveLength(3)
  })

  it('leaves out ontologies without a panel which can show them', () => {
    const made = targetDashboards([
      instance('ROVER', 'MOBILE_BASE', null, '0.1'),
      instance('ROVER', 'GAMEPAD', null, '2.0'),
      instance('ROVER', 'NOT_INSTALLED'),
      // Has a panel type of its own by that name
      instance('ROVER', 'LIMITS'),
    ])
    expect(made).toEqual({})
  })

  it('can be saved like any other dashboard', () => {
    const model = targetDashboards([
      instance('PS', 'POWER_SUPPLY', 'CH2'),
      instance('PS', 'BATTERY'),
    ])['PS/_STANDARD']
    const { model: saved, errors } = parseDashboard(serializeDashboard(model))
    expect(errors).toEqual([])
    expect(describePanels(saved)).toEqual(describePanels(model))
  })
})

describe('listedDashboards', () => {
  const generated = ['GOVEE/_STANDARD', 'PS/_STANDARD']

  it('lists a generated one only for targets without any of their own', () => {
    expect(listedDashboards(['PS/CONTROL'], generated)).toEqual([
      'PS/CONTROL',
      'GOVEE/_STANDARD',
    ])
  })

  it("doesn't count dashboards of other targets or ontologies", () => {
    const saved = ['PS2/CONTROL', 'ONTOLOGY__POWER_SUPPLY/OVERVIEW']
    expect(listedDashboards(saved, generated)).toEqual([...saved, ...generated])
  })
})

describe('useTargetDashboards', () => {
  const setup = () => {
    const instances = shallowRef(null)
    const loadError = ref(null)
    const load = vi.fn(() => {
      instances.value ??= [instance('PS', 'SWITCH')]
      return Promise.resolve()
    })
    return {
      instances,
      loadError,
      load,
      ...useTargetDashboards({ instances, loadError, load }),
    }
  }

  it('lists the dashboards once the panel types are loaded', async () => {
    const page = setup()
    let loaded
    const started = page.start(new Promise((resolve) => (loaded = resolve)))
    await vi.waitFor(() => expect(page.instances.value).not.toBeNull())
    expect(page.keys.value).toEqual([])
    loaded()
    await started
    expect(page.keys.value).toEqual(['PS/_STANDARD'])
    expect(page.keys.value.every(isTargetDashboard)).toBe(true)
    await vi.waitFor(() =>
      expect(navigator.info['PS/_STANDARD']).toMatchObject({
        title: 'PS Standard Panels',
        panels: 2,
      }),
    )
  })

  it('makes a dashboard from what the target implements now', async () => {
    const page = setup()
    await page.start()
    page.instances.value = [instance('PS', 'SWITCH'), instance('PS', 'BATTERY')]
    expect((await page.make('PS/_STANDARD')).panels).toHaveLength(3)
  })

  it('says why there is none', async () => {
    const page = setup()
    await expect(page.make('GONE/_STANDARD')).rejects.toThrow(
      "GONE isn't installed or has no standard panels",
    )
    page.instances.value = []
    page.loadError.value = 'Network Error'
    await expect(page.make('PS/_STANDARD')).rejects.toThrow(
      'Unable to look up what PS implements: Network Error',
    )
  })
})
