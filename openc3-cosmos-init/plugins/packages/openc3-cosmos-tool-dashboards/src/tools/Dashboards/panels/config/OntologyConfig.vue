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
      {{ ontology.version }}. The panel has a menu to choose another one, unless
      it always shows the same target.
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
        v-if="own && !savedOwn"
        :model-value="own.name"
        label="Role name"
        :hint="`Other panels can use $${own.name} to show the same target`"
        persistent-hint
        density="compact"
        variant="outlined"
        data-test="config-ontology-role"
        @update:model-value="rename"
      />
    </div>
    <v-checkbox
      v-if="isTarget"
      :model-value="!!own"
      label="Can be changed while viewing"
      density="compact"
      hide-details
      data-test="config-ontology-changeable"
      @update:model-value="setChangeable"
    />
  </div>
</template>

<script setup>
import { computed, inject, onMounted, unref, watch } from 'vue'
import {
  conformingInstances,
  isRole,
  ontologyVersionCompatible,
} from '@openc3/js-common/utils'
import { PANEL_TYPES } from '../registry'
import { ownRole, unusedRoleName } from '../panelRoles'

// The target of a panel for an ontology. Unless it's fixed, the panel has a
// role of its own, whose target is chosen in the panel's header, or shares the
// role of other panels. The panel dialog adds a new or changed role of its own
// (panel.newRole) to the dashboard along with the panel.
const props = defineProps({
  panel: { type: Object, required: true },
})
const emit = defineEmits(['update'])

const ANY = 'ANY'

const roles = inject('roles', [])
const { instances, loadError, load } = inject('ontologyInstances')
// Targets come and go with plugins
onMounted(() => void load())

const ontology = computed(() => PANEL_TYPES[props.panel.type].ontology)
const target = computed(() => props.panel.targets[0] ?? null)
// The panel's own role as the dashboard has it, and with the changes made here
const savedOwn = computed(() => ownRole(props.panel, unref(roles)))
const own = computed(() => {
  const { newRole } = props.panel
  return newRole && target.value === `$${newRole.name}`
    ? newRole
    : savedOwn.value
})
const selected = computed(() =>
  own.value ? (own.value.target ?? ANY) : target.value,
)
const isTarget = computed(
  () => !!selected.value && selected.value !== ANY && !isRole(selected.value),
)

// Only roles whose every target works with this panel
const sharedRoles = computed(() =>
  unref(roles).filter(
    (role) =>
      role.name !== savedOwn.value?.name &&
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
    { title: 'Choose when viewing', value: ANY },
    { title: 'Targets', value: '__targets', header: true },
    ...targets.value.map((name) => ({ title: name, value: name })),
  ]
  if (instances.value && !targets.value.length) {
    result.push({
      title: 'No installed target implements it',
      value: '__none',
      disabled: true,
    })
  }
  if (sharedRoles.value.length) {
    result.push(
      { title: 'Same as other panels', value: '__roles', header: true },
      ...sharedRoles.value.map((role) => ({
        title: `$${role.name}`,
        value: `$${role.name}`,
        subtitle: role.target ?? 'Chosen when viewing',
      })),
    )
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

// Gives the panel a role of its own, with a target to start with or null
function setOwn(startTarget) {
  const role = own.value ?? {
    ...ontology.value,
    name: unusedRoleName(ontology.value.ontology, unref(roles)),
  }
  const { name, ontology: ontologyName, version } = role
  emit('update', {
    targets: [`$${name}`],
    newRole: { name, ontology: ontologyName, version, target: startTarget },
  })
}
function choose(value) {
  if (value === ANY) setOwn(null)
  else if (isRole(value) || (isTarget.value && !own.value)) setFixed(value)
  else setOwn(value)
}
function setFixed(value) {
  emit('update', { targets: [value], newRole: null })
}
function setChangeable(changeable) {
  if (changeable) setOwn(selected.value)
  else setFixed(selected.value)
}
function rename(text) {
  const name = text.toUpperCase()
  emit('update', {
    targets: [`$${name}`],
    newRole: { ...own.value, name },
  })
}

// A new panel, or one which just became this type
watch(
  target,
  (name) => {
    if (!name) setOwn(null)
  },
  { immediate: true },
)
</script>

<style scoped>
.fields {
  display: grid;
  grid-template-columns: repeat(2, minmax(0, 1fr));
  align-items: start;
  gap: 12px;
}
</style>
