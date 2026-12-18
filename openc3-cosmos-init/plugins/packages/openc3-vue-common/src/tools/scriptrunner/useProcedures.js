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

// Procedure list for the Script Runner library, shared so every
// instance loads once and stays in sync. Also holds the explorer's
// Show All Files setting, which the file tree and library both follow.

import { computed, ref, shallowRef, watch } from 'vue'
import {
  isListed,
  loadFiles,
  loadTargets,
  toProcedure,
} from '@/tools/scriptrunner/scriptFiles'

const SHOW_ALL_KEY = 'script_runner__explorer_show_all'

// Show every file instead of only procedures and scripts
const showAllFiles = ref(localStorage[SHOW_ALL_KEY] === 'true')
watch(showAllFiles, (value) => {
  localStorage[SHOW_ALL_KEY] = value
})

// Every file in every target, filtered by showAllFiles into procedures
// so toggling it doesn't reload
const files = shallowRef([])
const procedures = computed(() =>
  files.value
    .filter((file) => isListed(file.path, showAllFiles.value))
    .map((file) => toProcedure(file.path)),
)
const loading = ref(false)
let pending = null

// Several navigators can ask at once so share the in-flight request
function load() {
  pending ??= (async () => {
    loading.value = true
    try {
      const targets = await loadTargets()
      const results = await Promise.all(targets.map(loadFiles))
      files.value = results.flat()
    } finally {
      loading.value = false
      pending = null
    }
  })()
  return pending
}

// Whether a file was in the last load, shown or not
function hasFile(path) {
  return files.value.some((file) => file.path === path)
}

// Procedures grouped by target, each sorted by name. Sections with
// grouped: true are a single target's procedures.
function sections() {
  const result = []
  const byTarget = new Map()
  for (const item of procedures.value) {
    if (!byTarget.has(item.target)) byTarget.set(item.target, [])
    byTarget.get(item.target).push(item)
  }
  for (const [target, items] of byTarget) {
    items.sort((a, b) => a.name.localeCompare(b.name))
    result.push({ title: target, items, grouped: true })
  }
  return result
}

export function useProcedures() {
  return {
    procedures,
    loading,
    load,
    hasFile,
    sections,
    showAllFiles,
  }
}
