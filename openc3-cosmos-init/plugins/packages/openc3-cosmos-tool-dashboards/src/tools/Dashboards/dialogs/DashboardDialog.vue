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
  <v-dialog v-model="show" persistent width="560" @keydown.esc="show = false">
    <v-card>
      <dialog-toolbar :title="heading" @close="show = false" />
      <v-card-text class="d-flex flex-column ga-4 pt-4">
        <div class="text-body-2 text-medium-emphasis">
          Dashboards are saved with a target, like screens, but can show items
          from any target.
        </div>
        <v-select
          v-model="target"
          label="Saved with target"
          :items="targets"
          density="compact"
          variant="outlined"
          hide-details
          data-test="dashboard-dialog-target"
        />
        <v-text-field
          v-model="name"
          label="Dashboard name (without .txt)"
          autofocus
          density="compact"
          variant="outlined"
          :error-messages="error"
          data-test="dashboard-dialog-name"
          @keyup.enter="submit"
        />
        <!-- A copy keeps its source's grid -->
        <div v-if="mode === 'new'">
          <div class="text-body-2 mb-2">Grid columns</div>
          <v-btn-toggle
            v-model="columns"
            mandatory
            divided
            variant="outlined"
            density="compact"
            class="db-toggle"
            data-test="dashboard-dialog-columns"
          >
            <v-btn :value="12" prepend-icon="mdi-monitor">12 columns</v-btn>
            <v-btn :value="24" prepend-icon="mdi-monitor-screenshot">
              24 columns
            </v-btn>
          </v-btn-toggle>
          <div class="text-caption text-medium-emphasis mt-2">
            Fits most screens. Choose 24 for big monitors and ultra wide
            screens.
          </div>
        </div>
      </v-card-text>
      <v-divider />
      <v-card-actions class="px-2">
        <v-spacer />
        <v-btn variant="outlined" @click="show = false">Cancel</v-btn>
        <v-btn
          variant="flat"
          :disabled="!!error || !name"
          data-test="dashboard-dialog-submit"
          @click="submit"
        >
          {{ TEXT[mode].submit }}
        </v-btn>
      </v-card-actions>
    </v-card>
  </v-dialog>
</template>

<script setup>
import { computed, onMounted, ref } from 'vue'
import DialogToolbar from '../components/DialogToolbar.vue'
import { targetNames } from '../composables/targets'
import { GRID_COLUMNS } from '../layout'

// Where a dashboard is saved: its target and file name, and for a new one its
// grid (COLUMNS). Used to create a new dashboard ('new') or copy an existing
// one, to have ('duplicate') or to edit right away ('edit'). The parent mounts a
// fresh dialog each time it opens (a new :key), so the form starts from the
// props here.
const props = defineProps({
  mode: { type: String, default: 'new' },
  // Target and name filled in when the dialog opens
  initialTarget: { type: String, default: null },
  initialName: { type: String, default: '' },
  // 'TARGET/NAME' of every existing dashboard, to prevent overwrites
  existing: { type: Array, default: () => [] },
})
const emit = defineEmits(['submit'])
const show = defineModel({ type: Boolean })

const TEXT = {
  new: { heading: 'New Dashboard', submit: 'Create' },
  duplicate: { heading: 'Duplicate Dashboard', submit: 'Duplicate' },
  edit: { heading: 'Edit a Copy', submit: 'Copy and Edit' },
}

const targets = ref([])
const target = ref(props.initialTarget)
const name = ref(props.initialName)
const columns = ref(GRID_COLUMNS)

// Fetched once per page (targets.js caches them)
onMounted(async () => {
  try {
    const names = await targetNames()
    targets.value = names
    target.value ||= names[0] || null
  } catch {
    // Left empty: no targets to pick from
  }
})

const heading = computed(() => TEXT[props.mode].heading)
const error = computed(() => {
  if (!name.value) return ''
  if (!/^[A-Za-z0-9_-]+$/.test(name.value))
    return 'Use letters, numbers, - and _ only'
  if (name.value.startsWith('_'))
    return "Names which start with _ aren't listed"
  if (props.existing.includes(`${target.value}/${name.value.toUpperCase()}`)) {
    return 'A dashboard with this name already exists'
  }
  return ''
})

function submit() {
  if (error.value || !name.value || !target.value) return
  emit('submit', {
    target: target.value,
    name: name.value.toUpperCase(),
    columns: columns.value,
  })
  name.value = ''
  show.value = false
}
</script>
