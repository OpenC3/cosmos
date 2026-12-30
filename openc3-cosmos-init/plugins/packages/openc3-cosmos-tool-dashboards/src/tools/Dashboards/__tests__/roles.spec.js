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

import { afterEach, beforeEach, describe, expect, it } from 'vitest'
import { reactive } from 'vue'
import {
  parseDashboard,
  parsePanel,
  serializeDashboard,
  serializePanel,
} from '../dashboardParser'
import { describeDashboardChange } from '../dashboardChanges'
import { cloneData } from '../composables/clone'
import { ontologyFolder } from '../navigator/navigatorStore'
import { PANEL_TYPES } from '../panels/registry'
import { itemLabels } from '../panels/itemLabels'
import { shownEntries } from '../panels/limitsEntries'
import {
  createPanelResolver,
  ownRole,
  ownRoleVersion,
  panelRoleNames,
  rolesStillUsed,
  separateRole,
  unusedRoleName,
} from '../panels/panelRoles'

const TEXT = `DASHBOARD "Teleop"
  ROLE PAD GAMEPAD 1 XBOX1
  ROLE BASE MOBILE_BASE 0.2

PANEL GRAPH 0 0 6 6 "Sticks"
  ITEM $PAD STATE LEFT_X
  ITEM INST ADCS POSX RAW
  SETTING THRESHOLDS $PAD STATE LEFT_X
END

PANEL LIMITS 6 0 6 6
  TARGET $BASE
  TARGET INST
END

PANEL COMMAND 0 6 4 6
  COMMAND $BASE STOP
  PARAMETER RATE 1
END

PANEL SCREEN 4 6 4 6
  SCREEN $PAD OVERVIEW
END

PANEL STAT 8 6 3 3
  ITEM INST HEALTH_STATUS TEMP1
END
`

const instance = (target_name, ontology, packets, native) => ({
  target_name,
  ontology,
  versions: ['1.0'],
  telemetry: { STATE: { packet_name: `${ontology}_STATE`, items: native } },
  commands: packets,
})
const roles = (pad = 'XBOX1', base = 'DOG1') => ({
  PAD: {
    ontology: 'GAMEPAD',
    instance:
      pad && instance(pad, 'GAMEPAD', {}, { LEFT_X: [['JOYSTICK', 'AXIS_0']] }),
  },
  BASE: {
    ontology: 'MOBILE_BASE',
    instance:
      base &&
      instance(
        base,
        'MOBILE_BASE',
        { STOP: { packet_name: 'MOBILE_BASE_STOP' } },
        { ARMED: [['STATUS', 'MOTORS_ON']] },
      ),
  },
})

const parse = (text) => {
  const { model, errors } = parseDashboard(text)
  expect(errors).toEqual([])
  return model
}
const errorsOf = (text) =>
  parseDashboard(text).errors.map(
    ({ lineNumber, message }) => `${lineNumber}: ${message}`,
  )

describe('ROLE', () => {
  it('is read with and without a saved target', () => {
    expect(parse(TEXT).roles).toEqual([
      { name: 'PAD', ontology: 'GAMEPAD', version: '1', target: 'XBOX1' },
      { name: 'BASE', ontology: 'MOBILE_BASE', version: '0.2', target: null },
    ])
    expect(parse('DASHBOARD "Plain"\n').roles).toEqual([])
    expect(
      parse('DASHBOARD "Lower"\n  ROLE pad gamepad 1.0 xbox1\n').roles,
    ).toEqual([
      { name: 'PAD', ontology: 'GAMEPAD', version: '1.0', target: 'XBOX1' },
    ])
  })

  it('can name one instance of a target', () => {
    const text = `DASHBOARD "Power"\n  ROLE BUS POWER_SUPPLY 0.1 PS CH2\n`
    expect(parse(text.toLowerCase()).roles).toEqual([
      {
        name: 'BUS',
        ontology: 'POWER_SUPPLY',
        version: '0.1',
        target: 'PS CH2',
      },
    ])
    expect(serializeDashboard(parse(text))).toBe(text)
  })

  it('is kept when saved, along with the names which use it', () => {
    const text = serializeDashboard(parse(TEXT))
    expect(text).toContain(
      'DASHBOARD "Teleop"\n  ROLE PAD GAMEPAD 1 XBOX1\n  ROLE BASE MOBILE_BASE 0.2\n\n',
    )
    for (const line of [
      '  ITEM $PAD STATE LEFT_X',
      '  SETTING THRESHOLDS $PAD STATE LEFT_X',
      '  TARGET $BASE',
      '  COMMAND $BASE STOP',
      '  SCREEN $PAD OVERVIEW',
    ]) {
      expect(text.split('\n')).toContain(line)
    }
    expect(serializeDashboard(parse(text))).toBe(text)
  })

  it('reports lines which are wrong', () => {
    const lines = {
      'ROLE PAD GAMEPAD': /Not enough parameters/,
      'ROLE PAD GAMEPAD 1 PS CH2 EXTRA': /Too many parameters/,
      'ROLE $PAD GAMEPAD 1': /Invalid role name '\$PAD'/,
      'ROLE MY__PAD GAMEPAD 1': /Invalid role name/,
      'ROLE PAD GAMEPAD latest': /Invalid version 'latest'/,
      'ROLE PAD GAMEPAD 1 $OTHER': /must be a real target, got '\$OTHER'/,
    }
    for (const [line, message] of Object.entries(lines)) {
      const { model, errors } = parseDashboard(`DASHBOARD "Bad"\n${line}\n`)
      expect(errors, line).toHaveLength(1)
      expect(errors[0].message).toMatch(message)
      expect(errors[0].lineNumber).toBe(2)
      expect(model.roles).toEqual([])
    }
    expect(
      errorsOf('DASHBOARD "Bad"\nROLE PAD GAMEPAD 1\nROLE pad BATTERY 1\n'),
    ).toEqual(['3: Role PAD is already defined'])
    expect(
      errorsOf(
        'DASHBOARD "Bad"\nPANEL LIMITS 0 0 4 6\nEND\nROLE PAD GAMEPAD 1\n',
      ),
    ).toEqual(['4: ROLE must come before the first PANEL'])
  })

  it('must exist for the panels which use it, which are kept', () => {
    const { model, errors } = parseDashboard(
      TEXT.replace('  ROLE BASE MOBILE_BASE 0.2\n', ''),
    )
    expect(errors.map((error) => error.message)).toEqual([
      "LIMITS panel: $BASE isn't defined. Add ROLE BASE <Ontology> <Version> before the first PANEL",
      "COMMAND panel: $BASE isn't defined. Add ROLE BASE <Ontology> <Version> before the first PANEL",
    ])
    expect(model.panels).toHaveLength(5)
    expect(model.panels[1].targets).toEqual(['$BASE', 'INST'])
  })

  it('is known to the panel dialog, which counts lines from its own text', () => {
    const { roles: defined, panels } = parse(TEXT)
    const code = serializePanel(panels[0])
    expect(parsePanel(code, 12, defined).errors).toEqual([])
    expect(parsePanel(code, 12, defined).model.items[0].targetName).toBe('$PAD')
    expect(parsePanel(code, 12).errors[0].message).toMatch(
      /\$PAD isn't defined/,
    )
    expect(
      parsePanel('PANEL LIMITS 0 0 4 6\n  NOPE\nEND', 12, defined).errors[0]
        .lineNumber,
    ).toBe(2)
  })

  it('is in the version history', () => {
    const next = TEXT.replace('GAMEPAD 1 XBOX1', 'GAMEPAD 1 XBOX2')
    expect(describeDashboardChange(TEXT, next)).toBe('Changed roles')
  })
})

describe('createPanelResolver', () => {
  it('replaces roles everywhere a panel names a target', () => {
    const resolve = createPanelResolver()
    const [graph, limits, command, screen] = parse(TEXT).panels.map(
      (panel) => resolve(panel, roles()).panel,
    )
    expect(
      graph.items.map(({ targetName, packetName, itemName, valueType }) =>
        [targetName, packetName, itemName, valueType].join(' '),
      ),
    ).toEqual(['XBOX1 GAMEPAD_STATE LEFT_X CONVERTED', 'INST ADCS POSX RAW'])
    expect(graph.settings).toEqual({
      THRESHOLDS: ['XBOX1', 'GAMEPAD_STATE', 'LEFT_X'],
    })
    expect(limits.targets).toEqual(['DOG1', 'INST'])
    expect(command.command).toEqual({
      targetName: 'DOG1',
      commandName: 'MOBILE_BASE_STOP',
    })
    expect(command.parameters).toEqual({ RATE: '1' })
    expect(screen.screen).toEqual({
      targetName: 'XBOX1',
      screenName: 'OVERVIEW',
    })
  })

  it("doesn't change the panels it's given", () => {
    const resolve = createPanelResolver()
    const model = parse(TEXT)
    const before = cloneData(model)
    for (const panel of model.panels) {
      const shown = resolve(panel, roles()).panel
      expect(shown.uid).toBe(panel.uid)
    }
    expect(model).toEqual(before)
  })

  it('labels the items of each channel', () => {
    const channel = (name) => ({
      ...instance('PS', 'POWER_SUPPLY'),
      instance: name,
      telemetry: {
        STATUS: { packet_name: `POWER_SUPPLY_${name}_STATUS`, items: {} },
      },
    })
    const assigned = {
      A: { ontology: 'POWER_SUPPLY', instance: channel('CH1') },
      B: { ontology: 'POWER_SUPPLY', instance: channel('CH2') },
    }
    const text = `DASHBOARD "Power"
  ROLE A POWER_SUPPLY 0.1
  ROLE B POWER_SUPPLY 0.1
PANEL VALUES 0 0 4 4
  ITEM $A STATUS MEAS_VOLTAGE
  ITEM $B STATUS MEAS_VOLTAGE
END`
    const { panel } = createPanelResolver()(parse(text).panels[0], assigned)
    expect(itemLabels(panel.items)).toEqual([
      'CH1 MEAS_VOLTAGE',
      'CH2 MEAS_VOLTAGE',
    ])
  })

  it('passes panels without roles through', () => {
    const resolve = createPanelResolver()
    const panel = reactive(parse(TEXT).panels[4])
    expect(panelRoleNames(panel)).toEqual([])
    const result = resolve(panel, {})
    expect(result.panel).toBe(panel)
    expect(result.problem).toBeNull()
  })

  it('keeps the parts which are still the same', () => {
    const resolve = createPanelResolver()
    const model = reactive(parse(TEXT))
    const command = model.panels[2]
    const first = resolve(command, roles()).panel
    // Another role's target changed
    expect(resolve(command, roles('XBOX2')).panel).toBe(first)
    // The panel moved
    command.x = 1
    const moved = resolve(command, roles()).panel
    expect(moved.x).toBe(1)
    expect(moved.command).toBe(first.command)
    // Its own role's target changed
    const switched = resolve(command, roles('XBOX1', 'DOG2')).panel
    expect(switched.command.targetName).toBe('DOG2')
  })

  it("returns the panel and the reason when it can't be shown", () => {
    const resolve = createPanelResolver()
    const [graph, , command] = parse(TEXT).panels
    const waiting = resolve(graph, roles(null))
    expect(waiting.panel).toBe(graph)
    expect(waiting.problem.message).toBe('No target is chosen for $PAD')
    expect(waiting.problem.unassigned).toBe(true)
    expect(resolve(command, roles('XBOX1', null)).problem.role).toBe('BASE')
    const native = parse(
      TEXT.replace('$PAD STATE LEFT_X\n', '$PAD JOYSTICK X\n'),
    )
    expect(resolve(native.panels[0], roles()).problem.message).toBe(
      'XBOX1 has no GAMEPAD JOYSTICK packet',
    )
  })
})

describe("a panel's own role", () => {
  const pad = (name, target = null) => ({
    name,
    ontology: 'GAMEPAD',
    version: '1',
    target,
  })
  const panel = (uid, target, type = 'PAD_VIEW') => ({
    uid,
    type,
    items: [],
    targets: [target],
    settings: {},
  })
  beforeEach(() => {
    PANEL_TYPES.PAD_VIEW = { ontology: { ontology: 'GAMEPAD', version: '1' } }
  })
  afterEach(() => {
    delete PANEL_TYPES.PAD_VIEW
  })

  it('gets a name which is free', () => {
    expect(unusedRoleName('GAMEPAD', [])).toBe('GAMEPAD')
    const roles = [pad('GAMEPAD'), pad('GAMEPAD_2'), pad('PAD')]
    expect(unusedRoleName('GAMEPAD', roles)).toBe('GAMEPAD_3')
  })

  it('asks for a version the most targets have', () => {
    const met = (...versions) => ({ ontology: 'GAMEPAD', versions })
    const type = (version, ...definitions) => ({
      ontology: { ontology: 'GAMEPAD', version },
      definitions: definitions.map((each) => ({ version: each })),
    })
    const role = { ontology: 'GAMEPAD', version: '1' }

    // What the panel needs, or anything if it's made from the definitions
    expect(ownRoleVersion(type('2'), null, [met('1.0', '2.1')])).toBe('2')
    const any = type(null, '1.3', '2.1')
    expect(ownRoleVersion(any, null, [met('2.1'), met('1.3', '2.1')])).toBe('1')
    expect(ownRoleVersion(any, null, [met('2.1')])).toBe('2')
    expect(ownRoleVersion(any, null, [met('0.10'), met('0.9')])).toBe('0.9')
    expect(ownRoleVersion(any, null, [])).toBe('2')

    // The role stays as it is while the chosen target meets it
    expect(ownRoleVersion(any, role, [met('1.0', '2.1')])).toBe('1')
    expect(ownRoleVersion(any, role, [])).toBe('1')
    expect(ownRoleVersion(any, role, [met('2.1')])).toBe('2')
    const old = { ...role, version: '0.1' }
    expect(ownRoleVersion(type('1'), old, [met('1.0')])).toBe('1')
  })

  it("isn't one which other panels use", () => {
    const own = { ...pad('GAMEPAD'), users: [1] }
    const shared = { ...pad('PAD'), users: [1, 2] }
    const roles = [own, shared]
    expect(ownRole(panel(1, '$GAMEPAD'), roles)).toEqual(own)
    expect(ownRole(panel(1, '$PAD'), roles)).toBeNull()
    // Set in the panel dialog, before it's applied
    expect(ownRole(panel(3, '$GAMEPAD'), roles)).toBeNull()
    expect(ownRole(panel(1, 'XBOX1'), roles)).toBeNull()
  })

  it('is a new one for a copy of the panel, with the same target', () => {
    const copy = panel(2, '$PAD')
    expect(separateRole(copy, [pad('PAD', 'XBOX1')])).toEqual(
      pad('GAMEPAD', 'XBOX1'),
    )
    expect(copy.targets).toEqual(['$GAMEPAD'])
  })

  it('is only for panels which show an ontology', () => {
    const roles = [pad('PAD', 'XBOX1')]
    for (const copy of [panel(2, '$PAD', 'LIMITS'), panel(2, 'XBOX1')]) {
      const targets = [...copy.targets]
      expect(separateRole(copy, roles)).toBeNull()
      expect(copy.targets).toEqual(targets)
    }
  })

  it('goes away with the last panel which used it', () => {
    const roles = [pad('PAD'), pad('WRITTEN_BY_HAND')]
    const [first, second] = [panel(1, '$PAD'), panel(2, '$PAD', 'LIMITS')]
    expect(rolesStillUsed(roles, [first, second], [second])).toEqual(roles)
    expect(rolesStillUsed(roles, [second], [])).toEqual([roles[1]])
    expect(rolesStillUsed(roles, [], [first])).toEqual(roles)
  })
})

describe('LIMITS panels with a role', () => {
  const entry = (path) => {
    const [targetName, packetName, itemName] = path.split(' ')
    return { targetName, packetName, itemName, state: 'RED', since: null }
  }
  const PATHS = [
    'DOG1 STATUS MOTORS_ON',
    'DOG1 STATUS CPU_TEMP',
    'DOG1 POWER MOTORS_ON',
    'XBOX1 JOYSTICK AXIS_0',
    'INST ADCS POSX',
  ]
  const entries = Object.fromEntries(PATHS.map((path) => [path, entry(path)]))
  const show = (targets, assigned = roles()) => {
    const text = [
      'DASHBOARD "Limits"',
      'ROLE PAD GAMEPAD 1',
      'ROLE BASE MOBILE_BASE 1',
      'PANEL LIMITS 0 0 4 6',
      ...targets.map((target) => `TARGET ${target}`),
      'END',
    ].join('\n')
    const { panel } = createPanelResolver()(parse(text).panels[0], assigned)
    return {
      subtitle: PANEL_TYPES.LIMITS.subtitle(panel),
      paths: shownEntries(entries, panel).map((each) =>
        [each.targetName, each.packetName, each.itemName].join(' '),
      ),
    }
  }

  it('list only the items mapped into the role', () => {
    expect(show(['$BASE'])).toEqual({
      subtitle: 'DOG1 MOBILE_BASE',
      paths: ['DOG1 STATUS MOTORS_ON'],
    })
    expect(show(['$BASE', 'INST'])).toEqual({
      subtitle: 'DOG1 MOBILE_BASE, INST',
      paths: ['DOG1 STATUS MOTORS_ON', 'INST ADCS POSX'],
    })
  })

  it('combine roles which are on the same target', () => {
    expect(show(['$BASE', '$PAD'], roles('DOG1', 'DOG1'))).toEqual({
      subtitle: 'DOG1 MOBILE_BASE + GAMEPAD',
      paths: ['DOG1 STATUS MOTORS_ON'],
    })
  })

  it('list only the items of the instance', () => {
    const channel = (name, item) => ({
      ...instance('DOG1', 'POWER_SUPPLY', {}, { OUT: [['STATUS', item]] }),
      instance: name,
    })
    const assigned = {
      PAD: { ontology: 'POWER_SUPPLY', instance: channel('CH1', 'CPU_TEMP') },
      BASE: { ontology: 'POWER_SUPPLY', instance: channel('CH2', 'MOTORS_ON') },
    }
    expect(show(['$BASE'], assigned)).toEqual({
      subtitle: 'DOG1 CH2 POWER_SUPPLY',
      paths: ['DOG1 STATUS MOTORS_ON'],
    })
    expect(show(['$BASE', '$PAD'], assigned)).toEqual({
      subtitle: 'DOG1 CH2 POWER_SUPPLY + CH1 POWER_SUPPLY',
      paths: ['DOG1 STATUS MOTORS_ON', 'DOG1 STATUS CPU_TEMP'],
    })
  })

  it('list everything on targets named directly', () => {
    const dog = PATHS.filter((path) => path.startsWith('DOG1'))
    expect(show(['DOG1'])).toEqual({ subtitle: 'DOG1', paths: dog })
    expect(show(['$BASE', 'DOG1'])).toEqual({ subtitle: 'DOG1', paths: dog })
    expect(show([])).toEqual({ subtitle: 'All targets', paths: PATHS })
  })
})

it('tells ontology folders from targets', () => {
  expect(ontologyFolder('ONTOLOGY__GAMEPAD')).toBe('GAMEPAD')
  expect(ontologyFolder('GAMEPAD')).toBeNull()
  expect(ontologyFolder('ONTOLOGY_1')).toBeNull()
})
