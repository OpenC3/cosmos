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
import {
  parseDashboard,
  parsePanel,
  roleNameProblem,
  serializePanel,
} from '../dashboardParser'
import {
  compatibleVersion,
  ontologySections,
  rangeFill,
  registerOntologyPanels,
} from '../panels/ontologyPanels'
import { useOntologyPanel } from '../panels/ontologyPanel'
import {
  PANEL_TYPES,
  panelProblem,
  panelTitle,
  registerPanelType,
} from '../panels/registry'
import { createPanelResolver, needsInstances } from '../panels/panelRoles'

vi.mock('../panels/tlmPanel', () => ({
  useTlmPanel: (props) => ({
    itemStates: {
      value: props.panel.items.map((item) => ({ item, text: item.itemName })),
    },
  }),
}))

const item = (name, extra = {}) => ({
  name,
  description: `About ${name}`,
  data_type: 'FLOAT',
  minimum: null,
  maximum: null,
  states: null,
  ...extra,
})
const definition = (name, extra = {}) => ({
  name,
  version: '1.2',
  description: `${name} things`,
  commands: {},
  telemetry: {
    STATE: {
      packet_name: 'STATE',
      items: [
        item('LEFT_X', { minimum: -1, maximum: 1 }),
        item('SPEED'),
        item('HOME', { states: { UP: { value: 0 }, DOWN: { value: 1 } } }),
        item('MODE', {
          states: { A: { value: 1 }, B: { value: 2 } },
        }),
      ],
    },
    EXTRA: { packet_name: 'EXTRA', items: [item('TEMP')] },
  },
  ...extra,
})
const instance = (target_name, ontology, version = '1.2') => ({
  target_name,
  ontology,
  version,
  telemetry: {
    STATE: {
      packet_name: `${ontology}_STATE`,
      items: { LEFT_X: [['JOY', 'X']], HOME: [['JOY', 'H']] },
    },
  },
})

const builtIn = new Set(Object.keys(PANEL_TYPES))
afterEach(() => {
  for (const type of Object.keys(PANEL_TYPES)) {
    if (!builtIn.has(type)) delete PANEL_TYPES[type]
  }
})
const component = {}

describe('panel types for an ontology', () => {
  it('take one TARGET instead of items', () => {
    expect(
      registerPanelType('PAD', { component, ontology: 'GAMEPAD 1' }),
    ).toBeNull()
    expect(PANEL_TYPES.PAD.ontology).toEqual({
      ontology: 'GAMEPAD',
      version: '1',
    })
    const text = 'PANEL PAD 0 0 4 4\n  TARGET XBOX1\nEND'
    const { model, errors } = parsePanel(text, 12, [])
    expect(errors).toEqual([])
    expect(serializePanel(model).trim()).toBe(text)
    expect(panelTitle(model)).toBe('PAD')
    expect(panelProblem(model)).toBeNull()
    expect(panelProblem({ ...model, targets: [] })).toBe('Choose a target')
    const messages = (lines) =>
      parsePanel(`PANEL PAD 0 0 4 4\n${lines}\nEND`, 12, []).errors.map(
        ({ message }) => message,
      )
    expect(messages('  TARGET A\n  TARGET B')[0]).toContain(
      'PAD panels show 1 target',
    )
    expect(messages('  TARGET A\n  ITEM A B C')[0]).toContain('ITEM')
  })

  it('need a name and a version', () => {
    for (const ontology of ['GAMEPAD', 'GAMEPAD one', 'gamepad 1', '1']) {
      expect(registerPanelType('PAD', { component, ontology })).toContain(
        `invalid ontology '${ontology}'`,
      )
    }
    expect(PANEL_TYPES.PAD).toBeUndefined()
  })

  it('only take roles for their ontology', () => {
    registerPanelType('PAD', { component, ontology: 'GAMEPAD 1' })
    const errors = (role) =>
      parseDashboard(
        `DASHBOARD "A"\n  ROLE X ${role} 1\nPANEL PAD 0 0 4 4\n  TARGET $X\nEND`,
      ).errors.map(({ message }) => message)
    expect(errors('GAMEPAD')).toEqual([])
    expect(errors('BATTERY')[0]).toContain(
      '$X is for BATTERY, but this panel needs GAMEPAD 1',
    )
  })
})

describe('resolving a panel for an ontology', () => {
  const panel = (target) => ({
    uid: 1,
    type: 'PAD',
    targets: [target],
    items: [],
    settings: [],
  })
  const instances = [
    instance('XBOX1', 'GAMEPAD'),
    instance('OLD', 'GAMEPAD', '2.0'),
  ]
  const roles = (ontology, version) => ({
    A: { ontology, instance: instance('XBOX1', ontology, version) },
  })
  function resolve(...parameters) {
    registerPanelType('PAD', { component, ontology: 'GAMEPAD 1.1' })
    return createPanelResolver()(...parameters)
  }

  it('gives it the items the target has', () => {
    for (const [target, given] of [
      ['XBOX1', {}],
      ['$A', roles('GAMEPAD', '1.2')],
    ]) {
      const { panel: shown, problem } = resolve(panel(target), given, instances)
      expect(problem).toBeNull()
      expect(shown.targets).toEqual(['XBOX1'])
      expect(shown.instance.target_name).toBe('XBOX1')
      expect(
        shown.items.map((each) => [
          each.targetName,
          each.packetName,
          each.itemName,
        ]),
      ).toEqual([
        ['XBOX1', 'GAMEPAD_STATE', 'LEFT_X'],
        ['XBOX1', 'GAMEPAD_STATE', 'HOME'],
      ])
    }
  })

  it('keeps the same objects while nothing changes', () => {
    registerPanelType('PAD', { component, ontology: 'GAMEPAD 1' })
    const resolver = createPanelResolver()
    const original = panel('XBOX1')
    const first = resolver(original, {}, instances).panel
    const again = structuredClone(instances)
    expect(resolver(original, {}, again).panel).toBe(first)
  })

  it('says why a target can not be used', () => {
    const problem = (...parameters) => resolve(...parameters).problem.message
    expect(problem(panel('INST'), {}, instances)).toBe(
      "INST isn't installed or doesn't implement GAMEPAD 1.1",
    )
    expect(problem(panel('OLD'), {}, instances)).toContain('OLD')
    expect(problem(panel('XBOX1'), {}, null)).toBe(
      'Waiting to find out which targets implement GAMEPAD 1.1',
    )
    expect(problem(panel('$A'), roles('GAMEPAD', '1.0'), instances)).toBe(
      '$A is GAMEPAD 1.0, not GAMEPAD 1.1',
    )
    expect(problem({ ...panel('X'), targets: [] }, {}, instances)).toBe(
      'Choose a target for this panel',
    )
  })

  it('needs to know the targets for ontology panels and roles', () => {
    registerPanelType('PAD', { component, ontology: 'GAMEPAD 1' })
    const needs = (text) => needsInstances(parseDashboard(text).model)
    expect(needs('DASHBOARD "A"\nPANEL TEXT 0 0 2 2\nEND')).toBe(false)
    expect(needs('DASHBOARD "A"\nPANEL NOT_INSTALLED 0 0 2 2\nEND')).toBe(false)
    expect(needs('DASHBOARD "A"\n  ROLE X GAMEPAD 1')).toBe(true)
    expect(needs('DASHBOARD "A"\nPANEL PAD 0 0 2 2\n  TARGET XBOX1\nEND')).toBe(
      true,
    )
  })
})

describe('useOntologyPanel', () => {
  it("finds items by the ontology's names", () => {
    const shown = instance('XBOX1', 'GAMEPAD')
    const items = [
      {
        targetName: 'XBOX1',
        packetName: 'GAMEPAD_STATE',
        itemName: 'LEFT_X',
      },
    ]
    const panel = useOntologyPanel({ panel: { instance: shown, items } })
    expect(panel.target.value).toBe('XBOX1')
    expect(panel.item('STATE', 'LEFT_X').text).toBe('LEFT_X')
    expect(panel.item('STATE', 'MISSING')).toBeNull()
    expect(panel.item('OTHER', 'LEFT_X')).toBeNull()
    expect(panel.has('STATE')).toBe(true)
    expect(panel.has('STATE', 'HOME')).toBe(true)
    expect(panel.has('STATE', 'constructor')).toBe(false)
    expect(panel.has('RUMBLE')).toBe(false)
  })
})

describe('panels made from a definition', () => {
  it('accept every compatible version', () => {
    expect(compatibleVersion('1.2')).toBe('1')
    expect(compatibleVersion('2')).toBe('2')
    expect(compatibleVersion('0.1.3')).toBe('0.1')
    expect(compatibleVersion('0')).toBe('0.0')
  })

  it('are only for ontologies without a panel by that name', () => {
    registerPanelType('GAMEPAD', { component, ontology: 'GAMEPAD 1' })
    const command = (optional) => ({ commands: { ON: { optional } } })
    registerOntologyPanels({
      GAMEPAD: definition('GAMEPAD'),
      IMU: definition('IMU', { version: '0.1' }),
      LAMP: definition('LAMP', command(false)),
      BUZZER: definition('BUZZER', command(true)),
      // Named like a built-in type, which stays
      STAT: definition('STAT'),
    })
    expect(PANEL_TYPES.GAMEPAD.definition).toBeUndefined()
    expect(PANEL_TYPES.STAT.ontology).toBeFalsy()
    expect(PANEL_TYPES.IMU).toMatchObject({
      label: 'IMU',
      description: 'IMU things',
      ontology: { ontology: 'IMU', version: '0.1' },
      hidden: false,
    })
    // No target can implement it until commands can be mapped
    expect(PANEL_TYPES.LAMP.hidden).toBe(true)
    expect(PANEL_TYPES.BUZZER.hidden).toBe(false)
  })

  it("hide a plugin's own panel while no target can implement its ontology", () => {
    registerPanelType('LAMP', { component, ontology: 'LAMP 1' })
    registerPanelType('PAD', { component, ontology: 'GAMEPAD 1' })
    registerPanelType('GONE', { component, ontology: 'GONE 1' })
    registerOntologyPanels({
      LAMP: definition('LAMP', { commands: { ON: { optional: false } } }),
      GAMEPAD: definition('GAMEPAD', { commands: { ON: { optional: true } } }),
    })
    expect(PANEL_TYPES.LAMP.hidden).toBe(true)
    expect(PANEL_TYPES.LAMP.component).toBe(component)
    expect(PANEL_TYPES.PAD.hidden).toBeFalsy()
    expect(PANEL_TYPES.GONE.hidden).toBeFalsy()
  })

  it('show what the target has', () => {
    const items = ['LEFT_X', 'SPEED', 'HOME', 'MODE']
    const has = (packet, name) =>
      packet === 'STATE' && (name === undefined || items.includes(name))
    const sections = ontologySections(definition('PAD'), has)
    expect(sections).toHaveLength(1)
    const [{ name, rows, indicators }] = sections
    expect(name).toBe('STATE')
    expect(rows.map((row) => [row.name, row.range])).toEqual([
      ['LEFT_X', { min: -1, max: 1 }],
      ['SPEED', null],
      // Neither of its two states is 0, so neither means off
      ['MODE', null],
    ])
    expect(indicators.map((each) => [each.name, each.onState])).toEqual([
      ['HOME', 'DOWN'],
    ])
    items.splice(0, 1)
    expect(ontologySections(definition('PAD'), has)[0].rows).toHaveLength(2)
  })

  it('fill bars from zero', () => {
    const centered = { min: -1, max: 1 }
    expect(rangeFill(centered, 0.5)).toEqual({ left: 50, width: 25 })
    expect(rangeFill(centered, -1)).toEqual({ left: 0, width: 50 })
    expect(rangeFill(centered, 7)).toEqual({ left: 50, width: 50 })
    expect(rangeFill({ min: 0, max: 100 }, 25)).toEqual({ left: 0, width: 25 })
    expect(rangeFill({ min: 10, max: 20 }, 15)).toEqual({ left: 0, width: 50 })
    expect(rangeFill(centered, null)).toBeNull()
  })
})

describe('roleNameProblem', () => {
  it('needs a new, valid name', () => {
    const roles = [{ name: 'PAD' }]
    expect(roleNameProblem('PAD_2', roles)).toBeNull()
    expect(roleNameProblem('PAD', roles)).toBe('Role PAD is already defined')
    for (const name of ['', 'PAD ONE', '2PAD', 'PAD__2', 'PAD_']) {
      expect(roleNameProblem(name, roles)).toContain('Invalid role name')
    }
  })
})
