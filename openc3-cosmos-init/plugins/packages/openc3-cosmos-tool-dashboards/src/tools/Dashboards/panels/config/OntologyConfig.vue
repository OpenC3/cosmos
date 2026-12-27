<!--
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
-->

<template>
  <div>
    <div class="text-subtitle-2 mb-1">Target</div>
    <div class="text-caption text-medium-emphasis mb-3">
      Any target which implements {{ ontology.ontology }}
      {{ ontology.version }}. A role ($NAME) lets each person choose the target
      when they view the dashboard, and several panels can share one.
    </div>
    <v-alert
      v-if="loadError"
      type="error"
      variant="tonal"
      density="compact"
      class="mb-3"
      data-test="config-ontology-error"
    >
      Unable to look up the targets: {{ loadError }}
    </v-alert>
    <div class="fields">
      <v-select
        :model-value="selected"
        :items="choices"
        item-title="title"
        item-value="value"
        :item-props="itemProps"
        label="Target"
        density="compact"
        variant="outlined"
        hide-details
        data-test="config-ontology-target"
        @update:model-value="choose"
      >
        <template #item="{ props: listItemProps, item }">
          <v-list-subheader v-if="item.raw.header">
            {{ item.raw.title }}
          </v-list-subheader>
          <v-list-item
            v-else
            v-bind="listItemProps"
            :subtitle="item.raw.subtitle"
            :data-test="`config-ontology-target-${item.raw.value}`"
          />
        </template>
      </v-select>
      <v-text-field
        v-if="newRole"
        :model-value="newRole.name"
        label="Role name"
        density="compact"
        variant="outlined"
        hide-details
        data-test="config-ontology-role"
        @update:model-value="rename"
      />
    </div>
  </div>
</template>

<script setup>
import { computed, inject, onMounted, unref } from 'vue'
import {
  conformingInstances,
  ontologyVersionCompatible,
} from '@openc3/js-common/utils'
import { PANEL_TYPES } from '../registry'

// The target of a panel for an ontology: one which implements it, one of the
// dashboard's roles, or a new role. The panel dialog adds the new role
// (panel.newRole) to the dashboard along with the panel.
const props = defineProps({
  panel: { type: Object, required: true },
})
const emit = defineEmits(['update'])

const NEW_ROLE = 'NEW'

const roles = inject('roles', [])
const { instances, loadError, load } = inject('ontologyInstances')
// Targets come and go with plugins
onMounted(() => void load())

const ontology = computed(() => PANEL_TYPES[props.panel.type].ontology)
const newRole = computed(() => props.panel.newRole ?? null)
const selected = computed(() =>
  newRole.value ? NEW_ROLE : (props.panel.targets[0] ?? null),
)

// Only roles whose every target works with this panel
const usableRoles = computed(() =>
  unref(roles).filter(
    (role) =>
      role.ontology === ontology.value.ontology &&
      ontologyVersionCompatible(role.version, ontology.value.version),
  ),
)
const targets = computed(() =>
  conformingInstances(instances.value ?? [], ontology.value)
    .map((instance) => instance.target_name)
    .sort((a, b) => a.localeCompare(b)),
)
const choices = computed(() => {
  const result = [
    { title: 'Roles', value: '__roles', header: true },
    ...usableRoles.value.map(({ name, target }) => ({
      title: `$${name}`,
      value: `$${name}`,
      subtitle: target
        ? `${target} unless another target is chosen`
        : 'Chosen when viewing',
    })),
    {
      title: 'Choose when viewing',
      value: NEW_ROLE,
      subtitle: 'Adds a role to this dashboard',
    },
    { title: 'Targets', value: '__targets', header: true },
    ...targets.value.map((target) => ({ title: target, value: target })),
  ]
  if (instances.value && !targets.value.length) {
    result.push({
      title: 'No installed target implements it',
      value: '__none',
      disabled: true,
    })
  }
  // A target which was uninstalled, or a role this panel can't use
  if (selected.value && !result.some(({ value }) => value === selected.value)) {
    result.push({ title: selected.value, value: selected.value })
  }
  return result
})

function itemProps({ header, disabled }) {
  return header || disabled ? { disabled: true } : {}
}

function choose(value) {
  if (value === NEW_ROLE) rename(unusedName())
  else emit('update', { targets: [value], newRole: null })
}
function rename(text) {
  const name = text.toUpperCase()
  emit('update', {
    targets: [`$${name}`],
    newRole: { ...ontology.value, name, target: null },
  })
}
// GAMEPAD, then GAMEPAD_2
function unusedName() {
  const names = new Set(unref(roles).map((role) => role.name))
  const base = ontology.value.ontology
  if (!names.has(base)) return base
  let number = 2
  while (names.has(`${base}_${number}`)) number++
  return `${base}_${number}`
}
</script>

<style scoped>
.fields {
  display: grid;
  grid-template-columns: repeat(2, minmax(0, 1fr));
  gap: 12px;
}
</style>
