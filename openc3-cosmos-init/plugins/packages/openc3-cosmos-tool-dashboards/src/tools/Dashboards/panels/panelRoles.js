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

import { toRaw } from 'vue'
import {
  RoleError,
  instanceMeets,
  isRole,
  resolveInstance,
  resolvePacketName,
  resolveTargetName,
  roleName,
  roleNativeItems,
} from '@openc3/js-common/utils'
import { itemSettingNames } from './options'
import { PANEL_TYPES } from './registry'
import { equal } from '../composables/equal'

// Every name in a panel which can be a role ($PAD), without repeats
export function panelRoleNames(panel) {
  const names = [
    ...(panel.items ?? []).map((item) => item.targetName),
    ...(panel.targets ?? []),
    panel.command?.targetName,
    panel.screen?.targetName,
    ...itemSettingNames(panel.type).map((name) => panel.settings?.[name]?.[0]),
  ]
  return [
    ...new Set(names.filter(isRole).map((name) => String(name).toUpperCase())),
  ]
}

// GAMEPAD, then GAMEPAD_2
export function unusedRoleName(ontology, roles) {
  const names = new Set(roles.map((role) => role.name))
  if (!names.has(ontology)) return ontology
  let number = 2
  while (names.has(`${ontology}_${number}`)) number++
  return `${ontology}_${number}`
}

// The version to ask for so that every compatible version is accepted, whichever
// one is installed now: 1 for 1.2, and 0.1 for 0.1.3 since any 0.x can differ
export function compatibleVersion(version) {
  const [major, minor = '0'] = version.split('.')
  return major === '0' ? `0.${minor}` : major
}

// The version a panel's own role asks for. `type` is the panel's PANEL_TYPES entry,
// `role` the one it has now or null, and `instances` the ones to choose from: only
// the chosen target if there is one.
export function ownRoleVersion({ ontology, definitions }, role, instances) {
  if (
    role &&
    (!instances.length || instances.some((each) => instanceMeets(each, role)))
  ) {
    return role.version
  }
  if (ontology.version) return ontology.version
  // The oldest, as targets made for a newer version can meet it too
  const [oldest = definitions.at(-1).version] = instances
    .map(({ versions }) => versions[0])
    .sort((a, b) => a.localeCompare(b, undefined, { numeric: true }))
  return compatibleVersion(oldest)
}

// The role of a panel for an ontology which no other panel uses, or null.
// `roles` are from useDashboardRoles.
export function ownRole(panel, roles) {
  const role = roles.find(({ name }) => panel.targets[0] === `$${name}`)
  return role?.users.every((uid) => uid === panel.uid) ? role : null
}

// A copy of a panel for an ontology gets a role of its own too, or choosing a
// target in one would change both. Changes the copy, and returns the role to add
// or null.
export function separateRole(copy, roles) {
  if (!PANEL_TYPES[copy.type].ontology) return null
  const role = roles.find(({ name }) => copy.targets[0] === `$${name}`)
  if (!role) return null
  const name = unusedRoleName(role.ontology, roles)
  copy.targets = [`$${name}`]
  const { ontology, version, target } = role
  return { name, ontology, version, target }
}

// Roles without the ones whose last panel is gone. Only panels show them, so
// nobody could remove one. A role no panel used before stays, as it was written
// that way in the Code dialog.
export function rolesStillUsed(roles, panelsBefore, panelsAfter) {
  const [before, after] = [panelsBefore, panelsAfter].map(
    (panels) => new Set(panels.flatMap(panelRoleNames)),
  )
  return roles.filter(
    ({ name }) => after.has(`$${name}`) || !before.has(`$${name}`),
  )
}

// Whether showing the dashboard takes knowing what each target implements
export function needsInstances({ roles, panels }) {
  return (
    roles.length > 0 || panels.some(({ type }) => PANEL_TYPES[type].ontology)
  )
}

function resolveItem(item, roles) {
  const [targetName, packetName] = resolvePacketName(
    item.targetName,
    item.packetName,
    roles,
  )
  const instance =
    isRole(item.targetName) &&
    roles[roleName(item.targetName)].instance.instance
  // Named for its label
  return { ...item, targetName, packetName, ...(instance && { instance }) }
}

// SETTING values <Target> <Packet> <Item>
function resolveItemSettings(panel, roles) {
  const settings = { ...panel.settings }
  for (const name of itemSettingNames(panel.type)) {
    if (!isRole(settings[name]?.[0])) continue
    const [target, packet, ...rest] = settings[name].map((value) =>
      value.toUpperCase(),
    )
    settings[name] = [...resolvePacketName(target, packet, roles), ...rest]
  }
  return settings
}

// { TARGET: { parts, items: ['PACKET__ITEM', ...] } } for targets the panel only
// names by role: which part of the target the panel is about, such as
// ['CH2 POWER_SUPPLY']. A target which is also named directly is left out, as all
// of it is shown.
function roleTargets(targets, roles) {
  const result = {}
  for (const name of targets.filter(isRole)) {
    const target = resolveTargetName(name, roles)
    if (targets.includes(target)) continue
    const { parts = [], items = [] } = result[target] ?? {}
    const { ontology, instance } = roles[roleName(name)]
    const part = [instance.instance, ontology].filter(Boolean).join(' ')
    const native = roleNativeItems(name, roles).map((item) => item.join('__'))
    result[target] = {
      parts: [...new Set([...parts, part])],
      items: [...new Set([...items, ...native])],
    }
  }
  return result
}

// The items an instance has of its ontology, as if the panel had an ITEM line for
// each. Panels for an ontology then poll, show limits and scroll out of view the
// same way as the ones with items.
function instanceItems({ target_name, telemetry }) {
  return Object.values(telemetry).flatMap((packet) =>
    Object.keys(packet.items).map((itemName) => ({
      targetName: target_name,
      packetName: packet.packet_name,
      itemName,
      valueType: 'CONVERTED',
      settings: {},
    })),
  )
}

// Returns resolve(panel, roles, instances) => { panel, problem }, where panel is
// a copy with real names in place of roles. `problem` is the RoleError when that
// isn't possible yet, and then panel is the one passed in. Panels without roles
// or an ontology are passed through as the same object. A panel for an ontology
// also gets its items, and its `instance`: the target's entry in instances, which
// are what get_ontology_instances returns (null until they're loaded).
//
// A part of a copy which comes out the same as last time is the same object,
// since panels start over when theirs is replaced: CommandPanel would clear a
// half filled form whenever anything else on the dashboard changed.
export function createPanelResolver() {
  const previous = new WeakMap()
  function stable(source, value) {
    const key = toRaw(source)
    const last = previous.get(key)
    if (last && equal(last, value)) return last
    previous.set(key, value)
    return value
  }

  function copy(panel, roles, instances) {
    const { items, targets, command, screen, settings } = panel
    const { ontology } = PANEL_TYPES[panel.type]
    const result = { ...panel }
    if (ontology) {
      const [target] = targets
      if (!target) throw new RoleError('Choose a target for this panel')
      const instance = resolveInstance(target, ontology, roles, instances)
      result.instance = instance
      result.targets = stable(targets, [instance.target_name])
      result.items = stable(items, instanceItems(instance))
    } else if (items?.length) {
      result.items = stable(
        items,
        items.map((item) => resolveItem(item, roles)),
      )
    }
    if (targets?.length && !ontology) {
      result.targets = stable(targets, [
        ...new Set(targets.map((name) => resolveTargetName(name, roles))),
      ])
      result.roleTargets = roleTargets(targets, roles)
    }
    if (command) {
      const [targetName, commandName] = resolvePacketName(
        command.targetName,
        command.commandName,
        roles,
        'commands',
      )
      result.command = stable(command, { ...command, targetName, commandName })
    }
    if (screen) {
      const targetName = resolveTargetName(screen.targetName, roles)
      result.screen = stable(screen, { ...screen, targetName })
    }
    if (settings) {
      result.settings = stable(settings, resolveItemSettings(panel, roles))
    }
    return stable(panel, result)
  }

  return function resolve(panel, roles, instances = null) {
    const { ontology } = PANEL_TYPES[panel.type]
    if (!ontology && !panelRoleNames(panel).length) {
      return { panel, problem: null }
    }
    try {
      return { panel: copy(panel, roles, instances), problem: null }
    } catch (error) {
      if (!(error instanceof RoleError)) throw error
      return { panel, problem: error }
    }
  }
}
