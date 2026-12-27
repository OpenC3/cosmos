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
  <v-menu location="bottom end">
    <template #activator="{ props: activatorProps }">
      <v-btn
        v-bind="activatorProps"
        variant="outlined"
        :color="unusable ? 'warning' : undefined"
        :prepend-icon="unusable ? 'mdi-alert-outline' : 'mdi-swap-horizontal'"
        append-icon="mdi-chevron-down"
        :title="`Target for ${role.name} (${role.ontology} ${role.version})`"
        :data-test="`role-${role.name}`"
      >
        <span class="text-medium-emphasis mr-1">{{ role.name }}</span>
        <span class="mono">{{ label }}</span>
      </v-btn>
    </template>
    <!-- Teleported out of the page, so it needs dashboards-root for the
         shared styles -->
    <v-card
      class="dashboards-root"
      min-width="260"
      :data-test="`role-${role.name}-menu`"
    >
      <v-list density="compact" class="db-current-list py-1">
        <v-list-subheader>
          Targets with {{ role.ontology }} {{ role.version }}
        </v-list-subheader>
        <v-list-item
          v-if="editing"
          title="Choose when viewing"
          :class="{ current: selected === null }"
          :aria-current="selected === null || undefined"
          data-test="role-target-any"
          @click="$emit('choose', null)"
        />
        <v-list-item
          v-for="target in role.targets"
          :key="target"
          :class="{ current: target === selected }"
          :aria-current="target === selected || undefined"
          :data-test="`role-target-${target}`"
          @click="$emit('choose', target)"
        >
          <v-list-item-title class="mono">{{ target }}</v-list-item-title>
          <template #append>
            <span
              v-if="target === role.target && !editing"
              class="text-caption text-medium-emphasis ml-4"
            >
              Default
            </span>
          </template>
        </v-list-item>
        <v-list-item v-if="!role.targets.length" disabled>
          No installed target implements it
        </v-list-item>
      </v-list>
      <template v-if="editing && !role.used">
        <v-divider />
        <v-list density="compact" class="py-1">
          <v-list-item
            prepend-icon="mdi-delete"
            title="Remove role"
            subtitle="No panel uses it"
            data-test="role-remove"
            @click="$emit('remove')"
          />
        </v-list>
      </template>
      <template v-if="canSave && role.instance && selected !== role.target">
        <v-divider />
        <v-list density="compact" class="py-1">
          <v-list-item
            prepend-icon="mdi-content-save-outline"
            title="Save as default"
            :subtitle="`Everyone's dashboard opens with ${selected}`"
            data-test="role-save-default"
            @click="$emit('save-default')"
          />
        </v-list>
      </template>
    </v-card>
  </v-menu>
</template>

<script setup>
import { computed } from 'vue'

// Picks the target a role stands for. While viewing it shows the target in
// use; while editing, the one saved in the dashboard.
const props = defineProps({
  // From useDashboardRoles
  role: { type: Object, required: true },
  editing: { type: Boolean, default: false },
  // Offer to save the target in use as the dashboard's default
  canSave: { type: Boolean, default: false },
})
// choose carries a target name, or null for "Choose when viewing"
defineEmits(['choose', 'remove', 'save-default'])

const selected = computed(() =>
  props.editing
    ? props.role.target
    : (props.role.instance?.target_name ?? props.role.missing),
)
const unusable = computed(
  () => !!selected.value && !props.role.targets.includes(selected.value),
)
const label = computed(() => {
  if (selected.value) return selected.value
  return props.editing ? 'Choose when viewing' : 'Choose a target'
})
</script>
