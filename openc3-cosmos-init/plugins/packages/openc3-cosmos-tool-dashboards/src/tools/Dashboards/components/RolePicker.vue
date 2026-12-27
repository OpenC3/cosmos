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
  <v-menu location="bottom start">
    <template #activator="{ props: activatorProps }">
      <v-btn
        v-bind="activatorProps"
        :variant="prominent ? 'outlined' : 'text'"
        :size="prominent ? undefined : 'small'"
        :density="prominent ? undefined : 'compact'"
        :color="unusable ? 'warning' : undefined"
        :class="['role-picker text-none', { compact, 'px-1': !prominent }]"
        :aria-label="`Target: ${text}`"
        :title="compact ? `Target: ${text}` : 'Choose the target'"
        data-test="role-picker"
      >
        <v-icon
          v-if="unusable"
          icon="mdi-alert-outline"
          size="16"
          class="mr-1"
        />
        <span class="role-label mono text-truncate">{{ text }}</span>
        <v-icon icon="mdi-chevron-down" size="16" />
      </v-btn>
    </template>
    <!-- Teleported out of the page, so it needs dashboards-root for the
         shared styles -->
    <v-card
      class="dashboards-root"
      min-width="260"
      max-height="60vh"
      data-test="role-menu"
    >
      <v-list
        v-for="role in choices"
        :key="role.name"
        density="compact"
        class="db-current-list py-1"
        :data-test="`role-${role.name}`"
      >
        <v-list-subheader>
          {{ roles.length > 1 ? `$${role.name}: targets` : 'Targets' }} with
          {{ role.ontology }} {{ role.version }}
        </v-list-subheader>
        <div
          v-if="role.users.length > 1"
          class="px-4 pb-1 text-caption text-medium-emphasis"
          data-test="role-shared"
        >
          {{ sharedText(role) }}
        </div>
        <v-list-item
          v-if="editing"
          title="Choose when viewing"
          :class="{ current: role.selected === null }"
          :aria-current="role.selected === null || undefined"
          data-test="role-target-any"
          @click="$emit('choose', role.name, null)"
        />
        <v-list-item
          v-for="target in role.targets"
          :key="target"
          :class="{ current: target === role.selected }"
          :aria-current="target === role.selected || undefined"
          :data-test="`role-target-${target}`"
          @click="$emit('choose', role.name, target)"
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
        <template
          v-if="canSave && role.instance && role.selected !== role.target"
        >
          <v-divider class="my-1" />
          <v-list-item
            prepend-icon="mdi-content-save-outline"
            title="Save as default"
            :subtitle="`Everyone's dashboard opens with ${role.selected}`"
            data-test="role-save-default"
            @click="$emit('save-default', role.name)"
          />
        </template>
      </v-list>
    </v-card>
  </v-menu>
</template>

<script setup>
import { computed } from 'vue'

// Picks the target of each role a panel uses, usually one. While viewing it
// shows the target in use; while editing, the one saved in the dashboard.
const props = defineProps({
  // From useDashboardRoles
  roles: { type: Array, required: true },
  // Shown on the button once every role has a target, instead of their names
  label: { type: String, default: '' },
  editing: { type: Boolean, default: false },
  // Offer to save the target in use as the dashboard's default
  canSave: { type: Boolean, default: false },
  // A regular button, for a panel which is empty until a target is chosen
  prominent: { type: Boolean, default: false },
  // Just the arrow, where there's no room for more
  compact: { type: Boolean, default: false },
})
// choose carries the role's name, and a target name or null for "Choose when
// viewing"
defineEmits(['choose', 'save-default'])

const choices = computed(() =>
  props.roles.map((role) => ({
    ...role,
    selected: props.editing
      ? role.target
      : (role.instance?.target_name ?? role.missing),
  })),
)
const unusable = computed(() =>
  choices.value.some(
    ({ selected, targets }) => selected && !targets.includes(selected),
  ),
)
const text = computed(() => {
  const shown = props.roles.every(({ instance }) => instance)
  if (shown && !props.editing && props.label) return props.label
  const none = props.editing ? 'Choose when viewing' : 'Choose a target'
  return [
    ...new Set(choices.value.map(({ selected }) => selected ?? none)),
  ].join(' · ')
})

function sharedText({ users }) {
  const others = users.length - 1
  return `Also changes ${others} other ${others === 1 ? 'panel' : 'panels'}`
}
</script>

<style scoped>
.role-picker {
  min-width: 0;
  letter-spacing: normal;
}
.role-picker :deep(.v-btn__content) {
  min-width: 0;
}
.role-picker:not(.v-btn--variant-outlined) .role-label {
  font-size: 12px;
  color: rgba(var(--v-theme-on-surface), var(--v-medium-emphasis-opacity));
}
.role-picker.compact .role-label {
  display: none;
}
/* PanelFrame drops its subtitle at this width too */
@container (max-width: 200px) {
  .role-picker:not(.v-btn--variant-outlined) .role-label {
    display: none;
  }
}
</style>
