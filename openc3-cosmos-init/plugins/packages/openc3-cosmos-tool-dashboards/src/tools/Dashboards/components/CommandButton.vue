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
  <v-btn
    v-if="immediate || commands.confirm.value === 'CLICK'"
    :size="immediate ? 'large' : 'small'"
    :color="immediate ? 'error' : 'primary'"
    :prepend-icon="icon"
    :disabled="disabled"
    :data-test="`command-${name}`"
    @click="send"
  >
    {{ label }}
  </v-btn>
  <!-- The key ends a hold when the panel shows another target -->
  <hold-button
    v-else
    :key="commands.instanceId.value"
    slim
    :disabled="disabled"
    title="Hold to send"
    :data-test="`command-${name}`"
    @held="send"
    @released="commands.releasedEarly(label)"
  >
    <v-icon v-if="icon" :icon="icon" size="16" />
    {{ label }}
  </hold-button>
</template>

<script setup>
import { computed } from 'vue'
import HoldButton from './HoldButton.vue'

// Sends one of an ontology's commands, on a click or after holding it depending
// on the panel's CONFIRM option. `immediate` is for stopping things: always a
// click, and it doesn't wait for another command to finish.
const props = defineProps({
  // From useOntologyCommands
  commands: { type: Object, required: true },
  name: { type: String, required: true },
  params: { type: Object, default: () => ({}) },
  label: { type: String, required: true },
  icon: { type: String, default: undefined },
  unavailable: { type: Boolean, default: false },
  immediate: { type: Boolean, default: false },
})
const emit = defineEmits(['sent'])

const disabled = computed(
  () =>
    props.unavailable ||
    !props.commands.canSend.value ||
    (props.commands.sending.value && !props.immediate),
)

async function send() {
  const result = await props.commands.send(props.name, props.params)
  if (result === 'SENT') emit('sent')
}
</script>
