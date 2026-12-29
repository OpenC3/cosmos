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
    type="button"
    :class="[
      'hold position-relative overflow-hidden',
      bare
        ? 'bare'
        : 'd-flex align-center justify-center rounded-lg text-body-2 w-100',
      { slim, holding, hz: hazardous },
    ]"
    :disabled="disabled"
    @pointerdown="start"
    @pointerup="release"
    @pointerleave="release"
    @keydown.space.prevent="start"
    @keydown.enter.prevent="start"
    @keyup="release"
  >
    <span
      class="hold-fill position-absolute"
      :style="{ transitionDuration: holding ? `${duration}ms` : '0ms' }"
    />
    <span
      class="d-inline-flex align-center ga-2 position-relative font-weight-bold"
    >
      <slot :holding="holding" />
    </span>
  </button>
</template>

<script setup>
import { onUnmounted, ref } from 'vue'

// A button which only acts once it has been held for `duration` ms, so a stray
// click does nothing. Emits `held`, or `released` when let go early.
const props = defineProps({
  duration: { type: Number, default: 800 },
  disabled: { type: Boolean, default: false },
  hazardous: { type: Boolean, default: false },
  slim: { type: Boolean, default: false },
  // Only what's in the slot, which fills while it's held
  bare: { type: Boolean, default: false },
})
const emit = defineEmits(['held', 'released'])

const holding = ref(false)
let timer = null

function start(event) {
  if (event.repeat || holding.value || props.disabled) return
  holding.value = true
  timer = setTimeout(() => {
    holding.value = false
    if (!props.disabled) emit('held')
  }, props.duration)
}
function release() {
  if (!holding.value) return
  cancel()
  emit('released')
}
function cancel() {
  clearTimeout(timer)
  holding.value = false
}

onUnmounted(cancel)
defineExpose({ cancel })
</script>

<style scoped>
.hold {
  user-select: none;
  touch-action: none;
  min-height: 44px;
  cursor: pointer;
  /* The theme's colors: a primary tint and fill, with the text and outline
     in secondary, the lighter partner every theme gives primary (primary
     itself is too dark to read on a dark panel). Warning for hazardous. */
  --hold-color: var(--v-theme-primary);
  --hold-ink: var(--v-theme-secondary);
  color: rgb(var(--hold-ink));
  background: rgba(var(--hold-color), 0.12);
  border: thin solid rgba(var(--hold-ink), 0.5);
}
.hold.hz {
  --hold-color: var(--v-theme-warning);
  --hold-ink: var(--v-theme-warning);
}
.hold.slim {
  min-height: 28px;
  font-size: 12px;
}
.hold:disabled {
  opacity: 0.5;
  cursor: default;
}
.hold.bare {
  min-height: 0;
  color: inherit;
  font-size: inherit;
  background: none;
  border: none;
}
.hold.bare:disabled {
  opacity: inherit;
}
.hold.bare .hold-fill {
  z-index: 1;
  background: rgba(var(--v-theme-on-surface), 0.35);
}
.hold-fill {
  inset: 0 auto 0 0;
  width: 0;
  /* The lighter ink color, so the fill stands out from the primary tint
     (hazardous is unchanged: its ink is warning too) */
  background: rgba(var(--hold-ink), 0.35);
  transition-property: width;
  transition-timing-function: linear;
}
.hold.holding .hold-fill {
  width: 100%;
}
.hold:focus-visible {
  outline: 2px solid rgb(var(--v-theme-on-surface));
  outline-offset: 2px;
}
</style>
