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

import { computed, ref, watch } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import {
  chooseInstance,
  conformingInstances,
  instanceChoices,
  implementedVersions,
  missingInstanceText,
} from '@openc3/js-common/utils'
import { readJson, writeJson } from './storage'
import { routeKey } from './useDashboardFile'
import { needsInstances, panelRoleNames } from '../panels/panelRoles'

const LAST_KEY = 'dashboards__role_targets'

// { 'TARGET/NAME': { ROLE: 'XBOX1' } }, the targets last chosen in this browser.
// A target can be one of its instances everywhere here, such as 'PS CH2'.
function lastTargets() {
  const stored = readJson(LAST_KEY, {})
  return stored && typeof stored === 'object' ? stored : {}
}

// The targets chosen in a page URL, e.g. ?PAD=XBOX1. Role names are uppercase,
// so they never match the lowercase parameters COSMOS uses (?scope=).
function targetsFromQuery(query) {
  return Object.fromEntries(
    Object.entries(query)
      .map(([name, value]) => [name, [value].flat()[0]])
      .filter(([, value]) => value)
      .map(([name, value]) => [name, value.toUpperCase()]),
  )
}

// The target each of the dashboard's roles stands for, and changing it. A
// choice made while viewing lasts for the visit and is in the page URL. While
// editing it's part of the dashboard, so the saved target comes before the URL
// there. instances and load are from useOntologyInstances; the rest are the
// page's.
export function useDashboardRoles({
  model,
  editing,
  currentKey,
  history,
  instances,
  load,
}) {
  const route = useRoute()
  const router = useRouter()
  // Role name => target, from the URL
  const visit = ref({})
  const last = ref(lastTargets())

  // The URL still names the previous dashboard for a moment after another one
  // opens, and its targets aren't meant for the new one
  watch(
    [currentKey, () => route.fullPath],
    ([key], [previousKey] = []) => {
      if (key && routeKey(route.params) === key) {
        visit.value = targetsFromQuery(route.query)
      } else if (key !== previousKey) {
        visit.value = {}
      }
    },
    { immediate: true },
  )
  // Typed in the Code dialog: opening a dashboard which needs them loads them first
  watch(
    () => needsInstances(model.value),
    (needed) => {
      if (needed && !instances.value) void load()
    },
  )

  // Each role with the targets which can fill it (instanceChoices), the instance
  // chosen (or null), the name of a chosen target which can't be used, why, and the
  // newest version it implements instead (or null), and the uids of the panels which use
  // the role
  const roles = computed(() => {
    const panels = model.value.panels.map((panel) => ({
      uid: panel.uid,
      names: panelRoleNames(panel),
    }))
    const lastChosen = last.value[currentKey.value] ?? {}
    return model.value.roles.map((role) => {
      const conforming = conformingInstances(instances.value ?? [], role)
      const chosen = chooseInstance(conforming, {
        url: editing.value && role.target ? null : visit.value[role.name],
        saved: role.target,
        last: lastChosen[role.name],
      })
      return {
        ...role,
        ...chosen,
        problem:
          chosen.missing &&
          missingInstanceText(chosen.missing, instances.value ?? [], role),
        otherVersion:
          chosen.missing &&
          (implementedVersions(
            chosen.missing,
            instances.value ?? [],
            role.ontology,
          ).at(-1) ??
            null),
        targets: instanceChoices(conforming),
        users: panels
          .filter(({ names }) => names.includes(`$${role.name}`))
          .map(({ uid }) => uid),
      }
    })
  })
  // As the resolver in js-common takes them
  const assignments = computed(() =>
    Object.fromEntries(
      roles.value.map(({ name, ontology, instance }) => [
        name,
        { ontology, instance },
      ]),
    ),
  )

  function setVisit(name, target) {
    const { [name]: _old, ...query } = route.query
    if (target) query[name] = target
    visit.value = targetsFromQuery(query)
    void router.replace({ name: route.name, params: route.params, query })
  }
  function setSaved(name, target) {
    model.value.roles = model.value.roles.map((role) =>
      role.name === name ? { ...role, target } : role,
    )
    history.commit()
  }

  // target is null for "Choose when viewing", only offered while editing
  function choose(name, target) {
    if (editing.value) {
      setSaved(name, target)
      setVisit(name, null)
      return
    }
    setVisit(name, target)
    const key = currentKey.value
    // Read again, as another tab may have changed it
    const stored = lastTargets()
    last.value = { ...stored, [key]: { ...stored[key], [name]: target } }
    writeJson(LAST_KEY, last.value)
  }
  // While editing: adds a role, or replaces the one with its name. The caller
  // commits it along with the panel it's for.
  function put(role) {
    const others = model.value.roles
    model.value.roles = others.some(({ name }) => name === role.name)
      ? others.map((each) => (each.name === role.name ? role : each))
      : [...others, role]
    // Or the URL would bring the old choice back once editing is done
    if (visit.value[role.name]) setVisit(role.name, null)
  }

  return { roles, assignments, choose, put }
}
