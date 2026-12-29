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
  <span class="segments">
    <svg
      v-if="paths"
      :viewBox="`-1 0 ${paths.width} ${HEIGHT}`"
      preserveAspectRatio="xMaxYMid"
      aria-hidden="true"
    >
      <g transform="skewX(-5) translate(1.5 0)">
        <path class="unlit" :d="paths.unlit" />
        <path class="lit" :d="paths.lit" />
      </g>
    </svg>
    <span :class="{ hidden: paths }">{{ text }}</span>
  </span>
</template>

<script setup>
import { computed } from 'vue'
import { HEIGHT, segmentPaths } from './segments'

// A number on a seven segment display, as high as the font. The text itself is there
// for screen readers, and for what seven segments can't show.
const props = defineProps({
  text: { type: String, required: true },
  // Shorter numbers start with empty digits
  digits: { type: Number, default: 0 },
})
const paths = computed(() => segmentPaths(props.text, props.digits))
</script>

<style scoped>
.segments {
  position: relative;
  display: inline-flex;
}
svg {
  height: 1em;
  max-width: 100%;
  fill: currentcolor;
}
.unlit {
  opacity: 0.09;
}
.hidden {
  position: absolute;
  width: 1px;
  height: 1px;
  overflow: hidden;
  clip-path: inset(50%);
}
</style>
