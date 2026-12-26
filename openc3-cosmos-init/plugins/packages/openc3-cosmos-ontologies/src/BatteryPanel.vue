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
  <div
    :class="[
      'battery flex-grow-1',
      level.level ? `st-${level.level}` : '',
      { stale: level.stale },
    ]"
  >
    <component
      :is="tag"
      :type="buttonType"
      :class="['charge', { 'cursor-pointer': openDetails }]"
      :title="openDetails ? 'Charge remaining: details' : 'Charge remaining'"
      data-test="battery-level"
      @click="showDetails(level.item)"
    >
      <svg
        class="cell"
        viewBox="0 0 48 24"
        role="img"
        :aria-label="charging ? 'Charging' : 'Battery'"
      >
        <rect class="case" x="1" y="1" width="41" height="22" rx="4" />
        <rect class="case tip" x="43.5" y="8" width="3" height="8" rx="1.5" />
        <rect
          class="fill"
          x="4"
          y="4"
          :width="(35 * percent) / 100"
          height="16"
          rx="2"
        />
        <path
          v-if="charging"
          class="bolt"
          d="M23.5 4 L16 13 H21 L19.5 20 L27 11 H22 Z"
          data-test="battery-charging"
        />
      </svg>
      <span class="level num">
        {{ level.text }}<span class="unit">{{ level.units }}</span>
      </span>
    </component>
    <div v-if="details.length" class="details">
      <component
        :is="tag"
        v-for="{ name, label, state } in details"
        :key="name"
        :type="buttonType"
        :class="['detail num', { 'cursor-pointer': openDetails }]"
        :title="openDetails ? `${label}: details` : label"
        :data-test="`battery-${name.toLowerCase()}`"
        @click="showDetails(state.item)"
      >
        {{ state.text }}<span class="unit">{{ state.units }}</span>
      </component>
    </div>
  </div>
</template>

<script setup>
import { computed } from 'vue'
import { sdk } from './panelSdk'

const props = defineProps({
  panel: { type: Object, required: true },
})

const { item, showDetails, openDetails } = sdk.useOntologyPanel(props)

const tag = openDetails ? 'button' : 'div'
const buttonType = openDetails ? 'button' : undefined

const level = computed(() => item('STATUS', 'LEVEL'))
const percent = computed(() =>
  Math.min(100, Math.max(0, level.value.number ?? 0)),
)
const charging = computed(() => item('STATUS', 'CHARGING')?.value === 'TRUE')
const details = computed(() =>
  [
    ['VOLTAGE', 'Voltage'],
    ['CURRENT', 'Current, positive while charging'],
  ]
    .map(([name, label]) => ({ name, label, state: item('STATUS', name) }))
    .filter(({ state }) => state),
)
</script>

<style scoped>
.battery {
  container-type: size;
  display: flex;
  flex-direction: column;
  align-items: center;
  justify-content: center;
  gap: 4px;
  padding: 4px 16px 8px;
}
/* Everything is sized from this: the row is under 5em wide at 100%, and under
   2em tall with the details */
.charge,
.details {
  font-size: max(16px, min(19cqw, 46cqh));
}
.charge {
  display: flex;
  align-items: center;
  gap: 0.3em;
  color: inherit;
}
.cell {
  flex: none;
  width: max(36px, 1.8em);
}
.case {
  fill: none;
  stroke: rgba(var(--v-theme-on-surface), 0.6);
  stroke-width: 2;
}
.tip {
  fill: rgba(var(--v-theme-on-surface), 0.6);
  stroke: none;
}
/* --status is the color of the level's limits state (dashboards.scss) */
.fill {
  fill: var(--status, rgb(var(--v-theme-secondary)));
  transition: width 0.4s;
}
.bolt {
  fill: rgb(var(--v-theme-on-surface));
  stroke: rgb(var(--v-theme-surface));
  stroke-width: 1.5;
  paint-order: stroke;
}
.level {
  font-weight: 500;
  line-height: 1.1;
}
.unit {
  margin-left: 0.15em;
  font-size: max(0.6em, 11px);
  opacity: 0.7;
}
.details {
  display: flex;
  flex-wrap: wrap;
  justify-content: center;
  gap: 0 0.4em;
}
.detail {
  color: inherit;
  font-size: max(14px, 0.34em);
}
.stale .num {
  opacity: var(--v-disabled-opacity);
}
.charge:focus-visible,
.detail:focus-visible {
  outline: 2px solid rgb(var(--v-theme-primary));
  outline-offset: 2px;
}
/* One column wide */
@container (max-width: 120px) {
  .charge {
    flex-direction: column;
    align-items: flex-start;
    gap: 4px;
  }
}
/* Too short for a second line */
@container (max-height: 60px) {
  .charge {
    font-size: max(16px, min(19cqw, 75cqh));
  }
  .details {
    display: none;
  }
}
@media (prefers-reduced-motion: reduce) {
  .fill {
    transition: none;
  }
}
</style>
