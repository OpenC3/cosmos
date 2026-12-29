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
  <div class="dial">
    <!-- Unseen on top of the drawing, for the keyboard and screen readers. Its own
         dragging, which is sideways, is prevented. -->
    <input
      type="range"
      :min="range.min"
      :max="range.max"
      step="any"
      :value="from()"
      :disabled="disabled"
      :aria-label="label"
      :title="`${label}: ${range.min} to ${range.max}. Drag to turn.`"
      @pointerdown="start"
      @pointermove="turn"
      @pointerup="drag = null"
      @pointercancel="drag = null"
      @mousedown.prevent
      @touchstart.prevent
      @keydown="press"
      @input="emit('edit', stopAt(range, Number($event.target.value)))"
    />
    <svg viewBox="-24 -24 48 48" aria-hidden="true">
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
  </div>
</template>

<script setup>
import { computed, ref } from 'vue'
import { FULL_TURN, afterKey, angleOf, arcTo, dragged, stopAt } from './dial'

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
  if (event.button !== 0) return
  event.currentTarget.focus({ preventScroll: true })
  event.currentTarget.setPointerCapture(event.pointerId)
  const { clientX: x, clientY: y } = event
  drag.value = { x, y, value: from(), moved: false }
}
// Up and right turn it up
function turn(event) {
  // In case the release was missed, such as while it was disabled
  if (!event.buttons) drag.value = null
  if (!drag.value || props.disabled) return
  const { x, y, value } = drag.value
  const pixels = event.clientX - x + (y - event.clientY)
  // A click alone changes nothing
  if (!pixels && !drag.value.moved) return
  drag.value.moved = true
  emit('edit', dragged(props.range, value, pixels))
}
function press(event) {
  const text = afterKey(props.range, from(), event.key)
  if (text === null) return
  // Its own steps don't stop at round numbers
  event.preventDefault()
  emit('edit', text)
}
</script>

<style scoped>
.dial {
  position: relative;
}
input {
  position: absolute;
  inset: 0;
  width: 100%;
  height: 100%;
  margin: 0;
  opacity: 0;
  cursor: grab;
  touch-action: none;
}
input:active {
  cursor: grabbing;
}
input:disabled {
  cursor: default;
}
input:disabled + svg {
  opacity: 0.5;
}
svg {
  display: block;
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
input:focus-visible + svg .cap {
  stroke: rgb(var(--v-theme-on-surface));
  stroke-width: 2;
}
.pointer {
  stroke: rgb(var(--v-theme-on-surface));
  stroke-width: 2.2;
  stroke-linecap: round;
}
</style>
