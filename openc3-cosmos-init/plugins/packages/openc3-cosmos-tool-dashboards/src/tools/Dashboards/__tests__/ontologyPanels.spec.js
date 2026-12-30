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
  commandProblem,
  definitionFor,
  ontologyCommandForms,
  ontologySections,
  rangeFill,
  registerOntologyPanels,
} from '../panels/ontologyPanels'
import { useOntologyPanel } from '../panels/ontologyPanel'
import {
  CONFIRM_OPTION,
  PANEL_TYPES,
  panelProblem,
  panelTitle,
  registerPanelType,
} from '../panels/registry'
import {
  compatibleVersion,
  createPanelResolver,
  needsInstances,
} from '../panels/panelRoles'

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
  versions: [version],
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

  it('can show one instance of a target', () => {
    registerPanelType('PAD', { component, ontology: 'GAMEPAD 1' })
    const text = 'PANEL PAD 0 0 4 4\n  TARGET PS CH2\nEND'
    const { model, errors } = parsePanel(text.toLowerCase(), 12, [])
    expect(errors).toEqual([])
    expect(model.targets).toEqual(['PS CH2'])
    expect(serializePanel(model).trim()).toBe(text)
    expect(PANEL_TYPES.PAD.subtitle(model)).toBe('PS CH2')

    const roles = [
      { name: 'A', ontology: 'GAMEPAD', version: '1', target: null },
    ]
    for (const [type, target, usage] of [
      ['PAD', 'PS CH2 EXTRA', 'TARGET <Target> [Instance]'],
      ['PAD', '$A CH2', 'TARGET <Target> [Instance]'],
      // Shows everything on a target, unless it's a role
      ['LIMITS', 'PS CH2', 'TARGET <Target>'],
    ]) {
      const wrong = `PANEL ${type} 0 0 4 4\n  TARGET ${target}\nEND`
      const [error] = parsePanel(wrong, 12, roles).errors
      expect(error).toMatchObject({
        message: expect.stringContaining('Too many parameters'),
        usage,
      })
    }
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

  it('gives it the items of the chosen instance', () => {
    const channels = ['CH1', 'CH2'].map((name) => ({
      ...instance('PS', 'GAMEPAD'),
      instance: name,
      telemetry: {
        STATE: { packet_name: `GAMEPAD_${name}_STATE`, items: { HOME: [] } },
      },
    }))
    const { panel: shown } = resolve(panel('PS CH2'), {}, channels)
    expect(shown.targets).toEqual(['PS'])
    expect(shown.items.map(({ packetName }) => packetName)).toEqual([
      'GAMEPAD_CH2_STATE',
    ])
    expect(PANEL_TYPES.PAD.subtitle(shown)).toBe('PS CH2')
    expect(useOntologyPanel({ panel: shown }).instanceId.value).toBe('PS CH2')
    delete PANEL_TYPES.PAD
    expect(resolve(panel('PS'), {}, channels).problem.message).toBe(
      "PS doesn't implement GAMEPAD 1.1, but PS CH1 and PS CH2 do",
    )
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
    expect(panel.instanceId.value).toBe('XBOX1')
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
    registerOntologyPanels({
      GAMEPAD: { 1.2: definition('GAMEPAD') },
      IMU: {
        0.1: definition('IMU', { version: '0.1', description: 'Old' }),
        1.2: definition('IMU'),
      },
      LAMP: {
        0.1: definition('LAMP', { commands: { ON: { packet_name: 'ON' } } }),
        1.2: definition('LAMP'),
      },
      // Named like a built-in type, which stays
      STAT: { 1.2: definition('STAT') },
    })
    expect(PANEL_TYPES.GAMEPAD.definitions).toBeUndefined()
    expect(PANEL_TYPES.STAT.ontology).toBeFalsy()
    expect(PANEL_TYPES.IMU).toMatchObject({
      label: 'IMU',
      description: 'IMU things',
      ontology: { ontology: 'IMU', version: null },
      options: [],
      virtual: true,
    })
    expect(PANEL_TYPES.LAMP).toMatchObject({
      options: [CONFIRM_OPTION],
      virtual: false,
    })
    for (const type of ['IMU', 'LAMP']) {
      expect(PANEL_TYPES[type].hidden).toBeFalsy()
    }
  })

  it('show any version of the ontology', () => {
    registerOntologyPanels({
      GAMEPAD: {
        1.2: definition('GAMEPAD'),
        '2.0': definition('GAMEPAD', { version: '2.0' }),
      },
    })
    const panel = { uid: 1, type: 'GAMEPAD', targets: ['A'], items: [] }
    for (const version of ['1.0', '2.0', '3.0']) {
      const instances = [instance('A', 'GAMEPAD', version)]
      const { panel: shown } = createPanelResolver()(panel, {}, instances)
      expect(shown.instance).toEqual(instances[0])
    }
    expect(createPanelResolver()(panel, {}, []).problem.message).toBe(
      "A isn't installed or doesn't implement GAMEPAD",
    )
    const { errors } = parseDashboard(
      'DASHBOARD "A"\n  ROLE X BATTERY 1\nPANEL GAMEPAD 0 0 4 4\n  TARGET $X\nEND',
    )
    expect(errors[0].message).toContain(
      '$X is for BATTERY, but this panel needs GAMEPAD',
    )
  })

  it('are drawn from the newest version the target meets', () => {
    const definitions = ['1.0', '1.3', '2.0'].map((version) => ({ version }))
    for (const [versions, version] of [
      [['1.0'], '1.3'],
      [['1.0', '1.3', '2.0'], '2.0'],
      [['1.3'], '1.3'],
      // The ontology's plugin was changed since
      [['1.4'], '2.0'],
      [['3.0'], '2.0'],
    ]) {
      expect(definitionFor(definitions, { versions }).version).toBe(version)
    }
  })

  it('have the commands of the target, with the parameters it takes', () => {
    const command = (packet_name, items = []) => ({
      packet_name,
      description: `Do ${packet_name}`,
      items,
    })
    const thermostat = definition('THERMOSTAT', {
      commands: {
        OFF: command('OFF'),
        HEAT: command('HEAT', [
          { name: 'PACKET_TIMESECONDS', data_type: 'DERIVED' },
          item('TEMPERATURE', { required: true, units: 'C', default: null }),
          item('SPEED', { states: { LOW: { value: 0 } }, default: 0 }),
          item('SECRET', { hidden: true }),
          item('HUMIDITY'),
        ]),
        COOL: command('COOL'),
      },
    })
    const parameters = { TEMPERATURE: {}, SPEED: {}, SECRET: {} }
    const forms = ontologyCommandForms(thermostat, {
      commands: {
        HEAT: { packet_name: 'THERMOSTAT_HEAT', parameters },
        OFF: { packet_name: 'THERMOSTAT_OFF', parameters: {} },
      },
    })
    expect(forms.map(({ name, params }) => [name, params.length])).toEqual([
      ['OFF', 0],
      ['HEAT', 2],
    ])
    expect(forms[1].description).toBe('Do HEAT')
    expect(forms[1].params[0]).toMatchObject({
      name: 'TEMPERATURE',
      type: 'FLOAT',
      units: 'C',
      required: true,
      states: null,
    })
    expect(forms[1].params[1].states).toEqual({ LOW: { value: 0 } })
    expect(ontologyCommandForms(definition('IMU'), {})).toEqual([])
  })

  it('check the numbers of a command, but not its states', () => {
    const range = (command, name) => (name === 'NOTE' ? null : { max: 1 })
    const problem = (command, name, value) =>
      value <= 1 ? null : 'must be a number'
    const params = [
      { name: 'FAN', states: { OFF: { value: 0 }, ON: { value: 1 } } },
      { name: 'SPEED', states: null },
      { name: 'NOTE', states: null },
    ]
    const check = (values) =>
      commandProblem({ name: 'SET', params }, values, { range, problem })
    expect(check({ FAN: 'ON', SPEED: 1, NOTE: 'x' })).toBeNull()
    expect(check({ FAN: 'ON' })).toBeNull()
    expect(check({ FAN: 'ON', SPEED: 2, NOTE: 'x' })).toBe(
      'SPEED must be a number',
    )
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
