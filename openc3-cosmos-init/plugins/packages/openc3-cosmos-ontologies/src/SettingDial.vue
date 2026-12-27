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
  <svg
    :class="['dial', { disabled }]"
    viewBox="-24 -24 48 48"
    role="slider"
    :tabindex="disabled ? -1 : 0"
    :aria-label="label"
    :aria-valuemin="range.min"
    :aria-valuemax="range.max"
    :aria-valuenow="value ?? undefined"
    :aria-disabled="disabled"
    @pointerdown="start"
    @pointermove="turn"
    @pointerup="drag = null"
    @pointercancel="drag = null"
    @keydown="press"
  >
    <title>{{ `${label}: ${range.min} to ${range.max}. Drag to turn.` }}</title>
    <path class="track" :d="arcTo(FULL_TURN, 21)" />
    <path v-if="value !== null" class="set" :d="arcTo(angle, 21)" />
    <circle class="grip" r="15.5" />
    <circle class="cap" r="12.5" />
    <line
      v-if="value !== null"
      class="pointer"
      y1="-6"
      y2="-15"
      :transform="`rotate(${angle})`"
    />
  </svg>
</template>

<script setup>
import { computed, ref } from 'vue'
import { FULL_TURN, afterKey, angleOf, arcTo, dragged } from './dial'

// A knob for a number. It only emits `edit` with the new text, and sends nothing.
const props = defineProps({
  // One for which hasDial is true
  range: { type: Object, required: true },
  // Number, or null when there's none
  value: { type: Number, default: null },
  label: { type: String, required: true },
  disabled: { type: Boolean, default: false },
})
const emit = defineEmits(['edit'])

const angle = computed(() => angleOf(props.range, props.value))
const from = () => props.value ?? props.range.min
const drag = ref(null)

function start(event) {
  if (props.disabled || event.button !== 0) return
  event.currentTarget.setPointerCapture(event.pointerId)
  const { clientX: x, clientY: y } = event
  drag.value = { x, y, value: from(), moved: false }
}
// Up and right turn it up
function turn(event) {
  if (!drag.value || props.disabled) return
  const { x, y, value } = drag.value
  const pixels = event.clientX - x + (y - event.clientY)
  // A click alone changes nothing
  if (!pixels && !drag.value.moved) return
  drag.value.moved = true
  emit('edit', dragged(props.range, value, pixels))
}
function press(event) {
  if (props.disabled) return
  const text = afterKey(props.range, from(), event.key)
  if (text === null) return
  // Or the dashboard scrolls
  event.preventDefault()
  emit('edit', text)
}
</script>

<style scoped>
.dial {
  cursor: grab;
  touch-action: none;
  user-select: none;
}
.dial:active {
  cursor: grabbing;
}
.dial.disabled {
  opacity: 0.5;
  cursor: default;
}
.dial:focus {
  outline: none;
}
.track,
.set {
  fill: none;
  stroke-width: 2.5;
  stroke-linecap: round;
}
.track {
  stroke: rgba(var(--v-theme-on-surface), 0.16);
}
.set {
  stroke: rgb(var(--v-theme-secondary));
}
/* The dashes are the ridges around the knob */
.grip {
  fill: rgba(var(--v-theme-on-surface), 0.14);
  stroke: rgba(var(--v-theme-on-surface), 0.42);
  stroke-width: 2.4;
  stroke-dasharray: 1.6 1.443;
}
.cap {
  fill: rgba(var(--v-theme-on-surface), 0.12);
  stroke: rgba(0, 0, 0, 0.45);
}
.dial:focus-visible .cap {
  stroke: rgb(var(--v-theme-on-surface));
  stroke-width: 2;
}
.pointer {
  stroke: rgb(var(--v-theme-on-surface));
  stroke-width: 2.2;
  stroke-linecap: round;
}
</style>
