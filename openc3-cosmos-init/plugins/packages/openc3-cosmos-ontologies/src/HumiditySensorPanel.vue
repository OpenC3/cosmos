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
  <sensor-reading :panel="panel" item-name="HUMIDITY" label="Relative humidity">
    <path
      class="drop"
      d="M12 3C8 8 5.5 11.5 5.5 15a6.5 6.5 0 0 0 13 0C18.5 11.5 16 8 12 3Z"
      stroke-linejoin="round"
    />
  </sensor-reading>
</template>

<script setup>
import SensorReading from './SensorReading.vue'

defineProps({
  panel: { type: Object, required: true },
})
</script>

<style scoped>
/* --status is the color of the target's limits state (dashboards.scss) */
.drop {
  fill: color-mix(
    in srgb,
    var(--status, rgb(var(--v-theme-secondary))) 45%,
    transparent
  );
  stroke: var(--status, rgb(var(--v-theme-secondary)));
  stroke-width: 1.5;
}
</style>
