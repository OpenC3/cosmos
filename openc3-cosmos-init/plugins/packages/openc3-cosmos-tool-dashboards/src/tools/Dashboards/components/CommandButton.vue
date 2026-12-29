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
  <button
    v-if="bare && click"
    type="button"
    :disabled="disabled"
    :data-test="`command-${name}`"
    @click="send"
  >
    <slot />
  </button>
  <v-btn
    v-else-if="click"
    :size="immediate ? 'large' : 'small'"
    :color="immediate ? 'error' : 'primary'"
    :prepend-icon="icon"
    :disabled="disabled"
    :data-test="`command-${name}`"
    @click="send"
  >
    {{ label }}
  </v-btn>
  <hold-button
    v-else
    ref="holdButton"
    slim
    :bare="bare"
    :disabled="disabled"
    title="Hold to send"
    :data-test="`command-${name}`"
    @held="send"
    @released="commands.releasedEarly(label)"
  >
    <slot>
      <v-icon v-if="icon" :icon="icon" size="16" />
      {{ label }}
    </slot>
  </hold-button>
</template>

<script setup>
import { computed, ref, watch } from 'vue'
import HoldButton from './HoldButton.vue'

// Sends one of an ontology's commands, on a click or after holding it depending
// on the panel's CONFIRM option. `immediate` is for stopping things: always a
// click, and it doesn't wait for another command to finish. `bare` is for drawing
// it yourself, in the default slot.
const props = defineProps({
  // From useOntologyCommands
  commands: { type: Object, required: true },
  name: { type: String, required: true },
  params: { type: Object, default: () => ({}) },
  label: { type: String, required: true },
  icon: { type: String, default: undefined },
  unavailable: { type: Boolean, default: false },
  immediate: { type: Boolean, default: false },
  bare: { type: Boolean, default: false },
})
const emit = defineEmits(['sent'])

const click = computed(
  () => props.immediate || props.commands.confirm.value === 'CLICK',
)

// A hold is for the command and the target there were when it started
const holdButton = ref(null)
watch([() => props.name, () => props.commands.instanceId.value], () =>
  holdButton.value?.cancel(),
)

const disabled = computed(
  () =>
    props.unavailable ||
    !props.commands.canSend.value ||
    (props.commands.sending.value && !props.immediate),
)

async function send() {
  // It can be for another command by the time this one was sent
  const { name } = props
  const result = await props.commands.send(name, props.params)
  if (result === 'SENT') emit('sent', name)
}
</script>
