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

// A role is a virtual target name starting with $, such as $PAD in
// "$PAD STATE LEFT_X". Once a target which implements the role's ontology is
// chosen, it stands for that target and its ontology packets:
// "XBOX1 GAMEPAD_STATE LEFT_X". Only clients know about roles, the server
// always gets real names.
//
// `instances` below are what the get_ontology_instances API method returns.
// `roles` is { PAD: { ontology: 'GAMEPAD', instance } } where instance is the
// chosen target's entry from instances, or null.

const PREFIX = '$'

/** Thrown when a name which uses a role can't be turned into a real one */
export class RoleError extends Error {
  constructor(message, { role = null, unassigned = false } = {}) {
    super(message)
    this.name = 'RoleError'
    this.role = role
    /** The role only needs a target to be chosen */
    this.unassigned = unassigned
  }
}

export function isRole(targetName) {
  return typeof targetName === 'string' && targetName.startsWith(PREFIX)
}

/** 'PAD' for '$PAD', and null for the name of a real target */
export function roleName(targetName) {
  return isRole(targetName) ? targetName.slice(PREFIX.length) : null
}

/**
 * The same rule as OntologyModel.version_compatible? in Ruby and Python.
 * Minor versions only add to an ontology, except before 1.0 when any version
 * can change it.
 */
export function ontologyVersionCompatible(version, requested) {
  const have = String(version).split('.').map(Number)
  const want = String(requested).split('.').map(Number)
  if (have[0] !== want[0]) return false
  if (have[0] === 0 && (have[1] ?? 0) !== (want[1] ?? 0)) return false
  for (let i = 0; i < Math.max(have.length, want.length); i++) {
    const difference = (have[i] ?? 0) - (want[i] ?? 0)
    if (difference) return difference > 0
  }
  return true
}

/** The instances which can fill a role: { ontology, version } */
export function conformingInstances(instances, { ontology, version }) {
  return instances.filter(
    (instance) =>
      instance.ontology === ontology &&
      ontologyVersionCompatible(instance.version, version),
  )
}

/**
 * Chooses the target for a role from `conforming`. The first of `url`, `saved`,
 * and `last` which names a target decides. If that target can't fill the role
 * it's returned as `missing` for the user to choose again: anything else would
 * move the user's controls to another target without them noticing.
 */
export function chooseInstance(conforming, { url, saved, last } = {}) {
  const named = url || saved || last
  if (named) {
    const instance = conforming.find((each) => each.target_name === named)
    return { instance: instance ?? null, missing: instance ? null : named }
  }
  return {
    instance: conforming.length === 1 ? conforming[0] : null,
    missing: null,
  }
}

function assignedRole(targetName, roles) {
  const name = roleName(targetName)
  const role = Object.hasOwn(roles, name) ? roles[name] : null
  if (!role) throw new RoleError(`Unknown role ${targetName}`, { role: name })
  if (!role.instance) {
    throw new RoleError(`No target is chosen for ${targetName}`, {
      role: name,
      unassigned: true,
    })
  }
  return role
}

/** The real target name, for a name used without a packet */
export function resolveTargetName(targetName, roles) {
  if (!isRole(targetName)) return targetName
  return assignedRole(targetName, roles).instance.target_name
}

/**
 * The real [target name, packet name]. Roles only have the packets of their
 * ontology, because other targets don't have the target's own packets.
 */
export function resolvePacketName(
  targetName,
  packetName,
  roles,
  cmdOrTlm = 'telemetry',
) {
  if (!isRole(targetName)) return [targetName, packetName]
  const { ontology, instance } = assignedRole(targetName, roles)
  const packets = instance[cmdOrTlm] ?? {}
  if (!Object.hasOwn(packets, packetName)) {
    throw new RoleError(
      `${instance.target_name} has no ${ontology} ${packetName} ${cmdOrTlm === 'commands' ? 'command' : 'packet'}`,
      { role: roleName(targetName) },
    )
  }
  return [instance.target_name, packets[packetName].packet_name]
}

/**
 * What a target implements of an ontology, its entry from `instances`. The name can
 * be a real target's or a role's. `instances` is null until they're known.
 */
export function resolveInstance(
  targetName,
  { ontology, version },
  roles,
  instances,
) {
  const needed = `${ontology} ${version}`
  if (isRole(targetName)) {
    const role = assignedRole(targetName, roles)
    const { instance } = role
    if (
      role.ontology !== ontology ||
      !ontologyVersionCompatible(instance.version, version)
    ) {
      throw new RoleError(
        `${targetName} is ${role.ontology} ${instance.version}, not ${needed}`,
        { role: roleName(targetName) },
      )
    }
    return instance
  }
  if (!instances) {
    throw new RoleError(`Waiting to find out which targets implement ${needed}`)
  }
  const instance = conformingInstances(instances, { ontology, version }).find(
    (each) => each.target_name === targetName,
  )
  if (!instance) {
    throw new RoleError(
      `${targetName} isn't installed or doesn't implement ${needed}`,
    )
  }
  return instance
}

/** The target's own [packet name, item name]s which the role's items are read from */
export function roleNativeItems(targetName, roles) {
  const { instance } = assignedRole(targetName, roles)
  return Object.values(instance.telemetry ?? {}).flatMap((packet) =>
    Object.values(packet.items ?? {}).flat(),
  )
}
