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

import { describe, test } from 'node:test'
import assert from 'node:assert/strict'

import {
  RoleError,
  chooseInstance,
  conformingInstances,
  instanceChoices,
  instanceId,
  isRole,
  missingInstanceText,
  ontologyVersionCompatible,
  resolveInstance,
  resolvePacketName,
  resolveTargetName,
  roleName,
  roleNativeItems,
} from '../src/utils/ontologyRoles.js'

const gamepad = (target_name, ...versions) => ({
  target_name,
  ontology: 'GAMEPAD',
  versions: versions.length ? versions : ['1.0'],
  instance: null,
  label: null,
  telemetry: {
    STATE: {
      packet_name: 'GAMEPAD_STATE',
      items: {
        LEFT_X: [['JOYSTICK', 'AXIS_0']],
        LEFT_Y: [
          ['JOYSTICK', 'AXIS_1'],
          ['JOYSTICK_BT', 'AXIS_1'],
        ],
      },
    },
  },
})
const XBOX1 = gamepad('XBOX1')
const XBOX2 = gamepad('XBOX2')
const channel = (instance, target_name = 'PS') => ({
  target_name,
  ontology: 'POWER_SUPPLY',
  versions: ['0.1'],
  instance,
  label: null,
  telemetry: {
    STATUS: {
      packet_name: ['POWER_SUPPLY', instance, 'STATUS']
        .filter(Boolean)
        .join('_'),
      items: { OUTPUT: [['MEAS', `OUTPUT_${instance}`]] },
    },
  },
})
const [CH1, CH2] = [channel('CH1'), channel('CH2')]

describe('ontologyVersionCompatible', () => {
  // The same cases as spec/models/ontology_model_spec.rb
  test('needs the same major version and at least the requested version', () => {
    for (const [version, requested] of [
      ['1.2', '1'],
      ['1.2', '1.2'],
      ['1.2', '1.1.9'],
      ['1.0', '1.0.0'],
      ['1.10', '1.9'],
      ['0.2.1', '0.2'],
      ['0.0', '0'],
    ]) {
      assert.equal(
        ontologyVersionCompatible(version, requested),
        true,
        `${version} ${requested}`,
      )
    }
    for (const [version, requested] of [
      ['1.2', '1.3'],
      ['1.2', '2'],
      ['2.0', '1'],
      ['1.2.0', '1.2.1'],
      ['0.3', '0.2'],
      ['0.1', '0'],
    ]) {
      assert.equal(
        ontologyVersionCompatible(version, requested),
        false,
        `${version} ${requested}`,
      )
    }
  })
})

describe('conformingInstances', () => {
  test('matches the ontology and version', () => {
    const battery = { ...gamepad('XBOX1'), ontology: 'BATTERY' }
    const newer = gamepad('XBOX3', '2.0')
    assert.deepEqual(
      conformingInstances([XBOX1, battery, newer], {
        ontology: 'GAMEPAD',
        version: '1',
      }),
      [XBOX1],
    )
  })

  test('accepts any of the versions a target meets', () => {
    const [old, both, newer] = [
      gamepad('OLD', '1.0', '1.4'),
      gamepad('BOTH', '1.0', '2.1'),
      gamepad('NEW', '2.1'),
    ]
    for (const [version, conforming] of [
      ['1', [old, both]],
      ['1.4', [old]],
      ['2', [both, newer]],
      ['2.2', []],
      ['3', []],
      [null, [old, both, newer]],
    ]) {
      assert.deepEqual(
        conformingInstances([old, both, newer], {
          ontology: 'GAMEPAD',
          version,
        }),
        conforming,
        version,
      )
    }
  })
})

describe('chooseInstance', () => {
  const both = [XBOX1, XBOX2]

  test('uses the URL, then the saved target, then the last choice', () => {
    const names = { url: 'XBOX1', saved: 'XBOX2', last: 'XBOX1' }
    assert.equal(chooseInstance(both, names).instance, XBOX1)
    assert.equal(chooseInstance(both, { ...names, url: null }).instance, XBOX2)
    assert.equal(chooseInstance(both, { last: 'XBOX1' }).instance, XBOX1)
  })

  test('uses the only conforming target when nothing names one', () => {
    assert.equal(chooseInstance([XBOX2]).instance, XBOX2)
    assert.deepEqual(chooseInstance(both), { instance: null, missing: null })
    assert.deepEqual(chooseInstance([]), { instance: null, missing: null })
  })

  test('never replaces a named target which is missing', () => {
    for (const names of [
      { url: 'GONE', saved: 'XBOX2', last: 'XBOX2' },
      { saved: 'GONE', last: 'XBOX2' },
      { last: 'GONE' },
    ]) {
      assert.deepEqual(chooseInstance([XBOX2], names), {
        instance: null,
        missing: 'GONE',
      })
    }
  })
})

describe('several instances of a target', () => {
  const supply = { ontology: 'POWER_SUPPLY', version: '0.1' }
  const all = [CH1, CH2, channel(null, 'BENCH')]

  test('are written with their name', () => {
    assert.deepEqual(all.map(instanceId), ['PS CH1', 'PS CH2', 'BENCH'])
  })

  test('are offered with their label, in order', () => {
    const labeled = { ...channel('CH10'), label: 'Channel 10' }
    assert.deepEqual(instanceChoices([labeled, CH2, XBOX1]), [
      { name: 'PS CH2', label: null },
      { name: 'PS CH10', label: 'Channel 10' },
      { name: 'XBOX1', label: null },
    ])
  })

  test('are chosen by their name', () => {
    assert.equal(chooseInstance(all, { url: 'PS CH2' }).instance, CH2)
    assert.equal(chooseInstance(all, { saved: 'BENCH' }).instance, all[2])
    // Any channel would be a guess, also when there's only one
    for (const conforming of [all, [CH1]]) {
      assert.deepEqual(chooseInstance(conforming, { saved: 'PS' }), {
        instance: null,
        missing: 'PS',
      })
    }
  })

  test('are found by their name', () => {
    assert.equal(resolveInstance('PS CH2', supply, {}, all), CH2)
    const roles = { BUS: { ontology: 'POWER_SUPPLY', instance: CH2 } }
    assert.equal(resolveTargetName('$BUS', roles), 'PS')
    assert.deepEqual(resolvePacketName('$BUS', 'STATUS', roles), [
      'PS',
      'POWER_SUPPLY_CH2_STATUS',
    ])
    assert.deepEqual(roleNativeItems('$BUS', roles), [['MEAS', 'OUTPUT_CH2']])
    assert.throws(() => resolvePacketName('$BUS', 'NOPE', roles), {
      message: 'PS CH2 has no POWER_SUPPLY NOPE packet',
    })
  })

  test('are listed when another one is missing', () => {
    const missing = (named, instances = all) =>
      missingInstanceText(named, instances, supply)
    assert.equal(
      missing('PS'),
      "PS doesn't implement POWER_SUPPLY 0.1, but PS CH1 and PS CH2 do",
    )
    assert.equal(
      missing('PS CH9', [CH1]),
      "PS CH9 doesn't implement POWER_SUPPLY 0.1, but PS CH1 does",
    )
    assert.equal(
      missing('GONE CH1'),
      "GONE CH1 isn't installed or doesn't implement POWER_SUPPLY 0.1",
    )
    assert.throws(() => resolveInstance('PS', supply, {}, all), {
      name: 'RoleError',
      message: missing('PS'),
    })
  })
})

describe('resolving names', () => {
  const roles = {
    PAD: { ontology: 'GAMEPAD', instance: XBOX1 },
    OTHER: { ontology: 'GAMEPAD', instance: null },
  }

  test('tells roles from real targets', () => {
    assert.equal(isRole('$PAD'), true)
    assert.equal(isRole('PAD'), false)
    assert.equal(isRole(null), false)
    assert.equal(roleName('$PAD'), 'PAD')
    assert.equal(roleName('PAD'), null)
  })

  test('leaves real names alone', () => {
    assert.equal(resolveTargetName('INST', roles), 'INST')
    assert.deepEqual(resolvePacketName('INST', 'ADCS', roles), ['INST', 'ADCS'])
  })

  test('finds the target and its ontology packets', () => {
    assert.equal(resolveTargetName('$PAD', roles), 'XBOX1')
    assert.deepEqual(resolvePacketName('$PAD', 'STATE', roles), [
      'XBOX1',
      'GAMEPAD_STATE',
    ])
  })

  test("doesn't find the target's own packets", () => {
    assert.throws(() => resolvePacketName('$PAD', 'JOYSTICK', roles), {
      name: 'RoleError',
      message: 'XBOX1 has no GAMEPAD JOYSTICK packet',
      role: 'PAD',
      unassigned: false,
    })
    assert.throws(
      () => resolvePacketName('$PAD', 'RUMBLE', roles, 'commands'),
      /XBOX1 has no GAMEPAD RUMBLE command/,
    )
    // Inherited properties aren't packets or roles
    assert.throws(() => resolvePacketName('$PAD', 'toString', roles), RoleError)
    assert.throws(() => resolveTargetName('$toString', roles), RoleError)
  })

  test('says when a role is unknown or has no target', () => {
    assert.throws(() => resolveTargetName('$NOPE', roles), {
      message: 'Unknown role $NOPE',
      unassigned: false,
    })
    assert.throws(() => resolvePacketName('$OTHER', 'STATE', roles), {
      role: 'OTHER',
      unassigned: true,
    })
    assert.throws(() => roleNativeItems('$OTHER', roles), { unassigned: true })
  })

  test('lists the native items a role is read from', () => {
    assert.deepEqual(roleNativeItems('$PAD', roles), [
      ['JOYSTICK', 'AXIS_0'],
      ['JOYSTICK', 'AXIS_1'],
      ['JOYSTICK_BT', 'AXIS_1'],
    ])
  })
})

describe('resolveInstance', () => {
  const needed = { ontology: 'GAMEPAD', version: '1' }
  const roles = (instance, ontology = 'GAMEPAD') => ({
    PAD: { ontology, instance },
  })

  test('finds a real target or the one in a role', () => {
    const instances = [XBOX1, XBOX2, gamepad('NEW', '2.0')]
    assert.equal(resolveInstance('XBOX2', needed, {}, instances), XBOX2)
    assert.equal(resolveInstance('$PAD', needed, roles(XBOX1), null), XBOX1)
  })

  test('explains why there is none', () => {
    const fails = (parameters, message) =>
      assert.throws(
        () => resolveInstance(...parameters),
        (error) => error instanceof RoleError && error.message === message,
      )
    fails(
      ['NEW', needed, {}, [gamepad('NEW', '2.0')]],
      'NEW implements GAMEPAD 2.0, but 1 is needed',
    )
    fails(
      ['NEW', needed, {}, [gamepad('NEW', '2.0', '2.1', '3.0')]],
      'NEW implements GAMEPAD 2.0, 2.1 and 3.0, but 1 is needed',
    )
    fails(
      ['GONE', { ...needed, version: null }, {}, [XBOX1]],
      "GONE isn't installed or doesn't implement GAMEPAD",
    )
    fails(
      ['XBOX1', needed, {}, null],
      'Waiting to find out which targets implement GAMEPAD 1',
    )
    fails(
      ['$PAD', needed, roles({ ...XBOX1, ontology: 'BATTERY' }, 'BATTERY')],
      '$PAD is BATTERY 1.0, not GAMEPAD 1',
    )
    fails(
      ['$PAD', { ...needed, version: '1.1' }, roles(XBOX1), null],
      '$PAD is GAMEPAD 1.0, not GAMEPAD 1.1',
    )
    fails(
      ['$PAD', { ...needed, version: '3' }, roles(gamepad('A', '1.0', '2.0'))],
      '$PAD is GAMEPAD 1.0 and 2.0, not GAMEPAD 3',
    )
    fails(['$PAD', needed, roles(null), null], 'No target is chosen for $PAD')
  })
})
