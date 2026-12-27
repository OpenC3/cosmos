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
  <!-- Always Celsius in the ontology -->
  <sensor-reading
    :panel="panel"
    item-name="TEMPERATURE"
    label="Temperature"
    units="°C"
  >
    <path
      class="tube"
      d="M15 13.5V5a3 3 0 0 0-6 0v8.5a5 5 0 1 0 6 0Z"
      stroke-linejoin="round"
    />
    <circle class="mercury" cx="12" cy="17.5" r="2.6" />
    <rect class="mercury" x="11" y="8" width="2" height="9" rx="1" />
  </sensor-reading>
</template>

<script setup>
import SensorReading from './SensorReading.vue'

defineProps({
  panel: { type: Object, required: true },
})
</script>

<style scoped>
.tube {
  fill: none;
  stroke: rgba(var(--v-theme-on-surface), 0.6);
  stroke-width: 1.5;
}
/* --status is the color of the target's limits state (dashboards.scss) */
.mercury {
  fill: var(--status, rgb(var(--v-theme-secondary)));
}
</style>
