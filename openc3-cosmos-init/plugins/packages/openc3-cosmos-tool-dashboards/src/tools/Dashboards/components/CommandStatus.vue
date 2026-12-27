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
  <div
    class="text-caption text-medium-emphasis text-truncate"
    :title="text"
    aria-live="polite"
    data-test="command-status"
  >
    {{ text }}
    <critical-cmd-dialog
      v-model="critical.show"
      :uuid="critical.uuid"
      :cmd-string="critical.cmdString"
      :cmd-user="critical.user"
    />
  </div>
</template>

<script setup>
import { computed } from 'vue'
import { CriticalCmdDialog } from '@openc3/vue-common/components'

// What happened to the last command, and the approval dialog of a critical one
const props = defineProps({
  // From useOntologyCommands
  commands: { type: Object, required: true },
})
const critical = computed(() => props.commands.critical.value)
const text = computed(() =>
  props.commands.isPlayback.value
    ? 'Off during playback'
    : props.commands.status.value,
)
</script>
