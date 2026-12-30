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
import { remember } from '../navigator/navigatorStore'
import { targetDashboards } from '../targetDashboards'

// The dashboards made from what each target implements. instances, loadError and
// load are from useOntologyInstances.
export function useTargetDashboards({ instances, loadError, load }) {
  // The panel types, which aren't reactive, are registered
  const ready = ref(false)
  const models = computed(() =>
    ready.value ? targetDashboards(instances.value ?? []) : {},
  )
  const keys = computed(() => Object.keys(models.value))
  // For the navigator, like the summaries of saved ones
  watch(models, (made) => {
    for (const [key, model] of Object.entries(made)) remember(key, model)
  })

  // panelTypes resolves once the panels of plugins are loaded
  async function start(panelTypes) {
    await Promise.all([load(), panelTypes])
    ready.value = true
  }

  // The dashboard as the target is now. Throws an error which says why if there's
  // none.
  async function make(key) {
    await load()
    const model = targetDashboards(instances.value ?? [])[key]
    if (model) return model
    const [target] = key.split('/')
    throw new Error(
      loadError.value
        ? `Unable to look up what ${target} implements: ${loadError.value}`
        : `${target} isn't installed or has no standard panels`,
    )
  }

  return { keys, start, make }
}
