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
  <v-dialog v-model="show" persistent width="500" @keydown.esc="cancel">
    <v-card>
      <v-toolbar height="24">
        <v-spacer />
        <span>Message Buffer Size</span>
        <v-spacer />
      </v-toolbar>
      <v-form v-model="valid" @submit.prevent="save">
        <v-card-text>
          <p class="mb-4">
            How many lines Script Messages keeps in this browser. Older lines
            are dropped from the view, but the full output is always saved to
            the script's message log.
          </p>
          <v-text-field
            v-model="size"
            type="number"
            label="Lines"
            :min="MIN_MESSAGE_BUFFER_SIZE"
            :max="MAX_MESSAGE_BUFFER_SIZE"
            :rules="[rangeRule]"
            :hint="`Default ${DEFAULT_MESSAGE_BUFFER_SIZE}`"
            persistent-hint
            variant="outlined"
            density="compact"
            autofocus
            data-test="message-buffer-size"
          />
        </v-card-text>
        <v-card-actions class="px-2">
          <v-spacer />
          <v-btn
            variant="outlined"
            data-test="message-buffer-cancel"
            @click="cancel"
          >
            Cancel
          </v-btn>
          <v-btn
            variant="flat"
            type="submit"
            :disabled="!valid"
            data-test="message-buffer-save"
          >
            Save
          </v-btn>
        </v-card-actions>
      </v-form>
    </v-card>
  </v-dialog>
</template>

<script setup>
import { ref } from 'vue'
import {
  DEFAULT_MESSAGE_BUFFER_SIZE,
  MAX_MESSAGE_BUFFER_SIZE,
  MIN_MESSAGE_BUFFER_SIZE,
} from '@/tools/scriptrunner/messageBuffer.js'

const props = defineProps({
  bufferSize: {
    type: Number,
    required: true,
  },
})

const show = defineModel({ type: Boolean, required: true })
const emit = defineEmits(['update'])

const size = ref(String(props.bufferSize))
const valid = ref(true)

function rangeRule(value) {
  const number = Number(value)
  if (
    Number.isInteger(number) &&
    number >= MIN_MESSAGE_BUFFER_SIZE &&
    number <= MAX_MESSAGE_BUFFER_SIZE
  ) {
    return true
  }
  return `Enter a whole number from ${MIN_MESSAGE_BUFFER_SIZE} to ${MAX_MESSAGE_BUFFER_SIZE}`
}

function save() {
  if (!valid.value) {
    return
  }
  emit('update', Number(size.value))
  show.value = false
}

function cancel() {
  show.value = false
}
</script>
