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
  <v-menu
    v-model="open"
    :close-on-content-click="false"
    :disabled="disabled"
    location="top"
  >
    <template #activator="{ props: button }">
      <slot :button="button" />
    </template>
    <v-color-picker
      :model-value="shown"
      :disabled="disabled"
      mode="hex"
      :modes="['hex']"
      hide-inputs
      width="256"
      data-test="color-picker"
      @pointerdown.capture="press"
      @keydown.capture="press"
      @update:model-value="edit"
    />
  </v-menu>
</template>

<script setup>
import { onScopeDispose, ref, watch } from 'vue'

// A color picker which opens from the button in its slot. It emits `edit` with
// #rrggbb while a color is being chosen, and `chosen` once the mouse or key is
// released, unlike the browser's own, which only tells when it closes. It opens with
// `color`, and then only shows what is chosen in it.
const props = defineProps({
  color: { type: String, required: true },
  disabled: { type: Boolean, default: false },
})
const emit = defineEmits(['edit', 'chosen'])

const open = ref(false)
const shown = ref(props.color)
watch(open, (isOpen) => {
  if (isOpen) shown.value = props.color
})

const RELEASES = ['pointerup', 'pointercancel', 'keyup']
let pressed = false
let latest = null
let timer = null

// Captured, as the sliders set the color in their own keydown
function press() {
  // It can come before the last release was handled
  clearTimeout(timer)
  pressed = true
  for (const name of RELEASES) window.addEventListener(name, release)
}
function stopListening() {
  for (const name of RELEASES) window.removeEventListener(name, release)
}
function release() {
  stopListening()
  // The picker's sliders set the color once more on mouseup, which comes next
  timer = setTimeout(() => {
    pressed = false
    choose()
  })
}
function edit(color) {
  latest = color.slice(0, 7).toLowerCase()
  shown.value = latest
  emit('edit', latest)
  // From the eyedropper, for example
  if (!pressed) choose()
}
function choose() {
  if (latest === null) return
  emit('chosen', latest)
  latest = null
}
onScopeDispose(() => {
  stopListening()
  clearTimeout(timer)
})
</script>
