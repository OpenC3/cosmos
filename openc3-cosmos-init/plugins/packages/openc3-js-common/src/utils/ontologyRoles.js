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
// A target which implements an ontology several times, such as a power supply
// with several channels, names each instance. "PS CH2" is instance CH2 of target
// PS wherever a target can be chosen: dashboard files, page URLs and menus.
//
// `instances` below are what the get_ontology_instances API method returns. Each has
// every version of the ontology it meets, from the oldest to the newest. What a role
// or panel needs is { ontology, version }, where version is null if any will do.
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

/** How an entry of `instances` is written: 'PS CH2', or 'PS' if it has no name */
export function instanceId({ target_name, instance }) {
  return instance ? `${target_name} ${instance}` : target_name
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

/** Whether an entry of `instances` meets { ontology, version } */
export function instanceMeets(instance, { ontology, version }) {
  return (
    instance.ontology === ontology &&
    (!version ||
      instance.versions.some((met) => ontologyVersionCompatible(met, version)))
  )
}

/** The instances which can fill a role: { ontology, version } */
export function conformingInstances(instances, needed) {
  return instances.filter((instance) => instanceMeets(instance, needed))
}

/** 'GAMEPAD 1', or 'GAMEPAD' for any version */
export function neededOntologyText({ ontology, version }) {
  return [ontology, version].filter(Boolean).join(' ')
}

/**
 * What can be chosen out of the `conforming` instances of an ontology, for menus:
 * [{ name: 'PS CH2', label: 'Channel 2' }] where label is null if it has none
 */
export function instanceChoices(conforming) {
  return conforming
    .map((instance) => ({
      name: instanceId(instance),
      label: instance.label ?? null,
    }))
    .sort((a, b) => a.name.localeCompare(b.name, undefined, { numeric: true }))
}

/** The versions of an ontology which `named`, such as 'PS CH2', meets */
export function implementedVersions(named, instances, ontology) {
  const instance = instances.find(
    (each) => each.ontology === ontology && instanceId(each) === named,
  )
  return instance?.versions ?? []
}

// 'A, B and C'
function listText(names) {
  return [names.slice(0, -1).join(', '), names.at(-1)]
    .filter(Boolean)
    .join(' and ')
}

/**
 * Why `named`, such as 'PS CH2', isn't one of the `instances` which conform to an
 * ontology. 'PS' alone doesn't stand for its only channel, because it could get
 * another one.
 */
export function missingInstanceText(named, instances, needed) {
  const { ontology, version } = needed
  const versions = implementedVersions(named, instances, ontology)
  if (versions.length) {
    return `${named} implements ${ontology} ${listText(versions)}, but ${version} is needed`
  }
  const [target] = named.split(' ')
  const others = conformingInstances(instances, needed)
    .filter(({ target_name }) => target_name === target)
    .map(instanceId)
  const text = neededOntologyText(needed)
  if (others.length) {
    const verb = others.length > 1 ? 'do' : 'does'
    return `${named} doesn't implement ${text}, but ${listText(others)} ${verb}`
  }
  return `${named} isn't installed or doesn't implement ${text}`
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
    const instance = conforming.find((each) => instanceId(each) === named)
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
      `${instanceId(instance)} has no ${ontology} ${packetName} ${cmdOrTlm === 'commands' ? 'command' : 'packet'}`,
      { role: roleName(targetName) },
    )
  }
  return [instance.target_name, packets[packetName].packet_name]
}

/**
 * What a target implements of an ontology, its entry from `instances`. The name can
 * be a real target's, with the instance's if it has one, or a role's. `instances` is
 * null until they're known.
 */
export function resolveInstance(targetName, needed, roles, instances) {
  const text = neededOntologyText(needed)
  if (isRole(targetName)) {
    const role = assignedRole(targetName, roles)
    const { instance } = role
    if (!instanceMeets(instance, needed)) {
      throw new RoleError(
        `${targetName} is ${role.ontology} ${listText(instance.versions)}, not ${text}`,
        { role: roleName(targetName) },
      )
    }
    return instance
  }
  if (!instances) {
    throw new RoleError(`Waiting to find out which targets implement ${text}`)
  }
  const conforming = conformingInstances(instances, needed)
  const instance = conforming.find((each) => instanceId(each) === targetName)
  if (!instance) {
    throw new RoleError(missingInstanceText(targetName, instances, needed))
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
