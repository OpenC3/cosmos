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
    :class="['imu flex-grow-1', { stale }]"
    :style="{ '--lines': 4 * groups.length, '--glide': glide }"
  >
    <svg
      class="axes"
      viewBox="-50 -52 100 104"
      role="img"
      :aria-label="`Measured acceleration ${gravities} g`"
      data-test="imu-axes"
    >
      <g v-for="axis in AXES" :key="axis.name">
        <line class="axis" x2="0" y2="0" :x1="axis.x * 34" :y1="axis.y * 34" />
        <text class="axis-name" :x="axis.x * 42" :y="axis.y * 42">
          {{ axis.name }}
        </text>
      </g>
      <line
        class="arrow"
        :x2="arrow.x"
        :y2="arrow.y"
        :data-x="arrow.x"
        :data-y="arrow.y"
        data-test="imu-arrow"
      />
      <circle class="tip" :cx="arrow.x" :cy="arrow.y" r="4" />
      <text class="gravities num" y="45">{{ gravities }} g</text>
    </svg>
    <div class="groups">
      <section v-for="group in groups" :key="group.prefix">
        <div class="heading">
          {{ group.label }} <span class="unit">{{ group.units }}</span>
        </div>
        <div
          v-for="{ axis, state, fill } in group.rows"
          :key="axis"
          :class="['row', state.level ? `st-${state.level}` : '']"
        >
          <span class="axis-label">{{ axis }}</span>
          <span class="bar" aria-hidden="true">
            <span
              v-if="fill"
              class="fill"
              :style="{ left: `${fill.left}%`, width: `${fill.width}%` }"
            />
          </span>
          <panel-value
            class="value"
            :base="base"
            :state="state"
            :label="`${group.label} ${axis}`"
            units=""
            :data-test="`imu-${group.prefix}_${axis}`"
          />
        </div>
      </section>
    </div>
  </div>
</template>

<script setup>
import { computed, ref, watch } from 'vue'
import PanelValue from './PanelValue.vue'
import { glideTime } from './glide'
import { sdk } from './panelSdk'
import { AXES, STANDARD_GRAVITY, barScale, centeredBar, project } from './imu'

const props = defineProps({
  panel: { type: Object, required: true },
})

const base = sdk.useOntologyPanel(props)
const { item, has, instanceId } = base
const glide = computed(() => glideTime(props.panel))

const GROUPS = [
  { prefix: 'GYRO', label: 'Rotation', smallest: 10 },
  { prefix: 'ACCEL', label: 'Acceleration', smallest: 20 },
  { prefix: 'MAG', label: 'Magnetic field', smallest: 50 },
]
const states = computed(() =>
  GROUPS.filter(({ prefix }) =>
    AXES.some(({ name }) => has('STATUS', `${prefix}_${name}`)),
  ).map((group) => ({
    ...group,
    axes: AXES.map(({ name }) => ({
      axis: name,
      state: item('STATUS', `${group.prefix}_${name}`),
    })).filter(({ state }) => state),
  })),
)

// The ontology has no ranges, so each group's bars fit the largest value so far
const largest = ref({})
watch(instanceId, () => {
  largest.value = {}
})
watch(
  states,
  (groups) => {
    for (const { prefix, axes } of groups) {
      const values = axes.map(({ state }) => Math.abs(state.number ?? 0))
      const most = Math.max(...values)
      if (most > (largest.value[prefix] ?? 0)) largest.value[prefix] = most
    }
  },
  { immediate: true },
)
const groups = computed(() =>
  states.value.map(({ axes, smallest, ...group }) => {
    const scale = barScale(largest.value[group.prefix] ?? 0, smallest)
    return {
      ...group,
      units: axes[0].state.units,
      rows: axes.map((row) => ({
        ...row,
        fill: centeredBar(row.state.number, scale),
      })),
    }
  }),
)

const acceleration = computed(() =>
  AXES.map(({ name }) => item('STATUS', `ACCEL_${name}`).number ?? 0),
)
const stale = computed(() => item('STATUS', 'ACCEL_X').stale)
const gravities = computed(() =>
  (Math.hypot(...acceleration.value) / STANDARD_GRAVITY).toFixed(2),
)
// As long as an axis at 1 g, and at most a little longer
const arrow = computed(() => project(acceleration.value, 34, 40))
</script>

<style scoped>
.imu {
  container-type: size;
  display: flex;
  align-items: center;
  gap: 16px;
  min-height: 0;
  padding: 4px 16px 8px;
}
.axes {
  flex: 0 1 34%;
  min-width: 0;
  max-height: 100%;
}
.axis {
  stroke: rgba(var(--v-theme-on-surface), 0.35);
  stroke-width: 1.5;
}
.axis-name,
.gravities {
  fill: rgba(var(--v-theme-on-surface), 0.7);
  font-size: 9px;
  text-anchor: middle;
  dominant-baseline: central;
}
.arrow {
  stroke: rgb(var(--v-theme-secondary));
  stroke-width: 3;
  stroke-linecap: round;
}
.tip {
  fill: rgb(var(--v-theme-secondary));
}
.groups {
  flex: 1 1 0;
  min-width: 0;
  max-height: 100%;
  overflow-y: auto;
  /* Fits every line, down to a readable size */
  font-size: clamp(11px, min(3.4cqw, calc(100cqh / var(--lines) / 1.6)), 28px);
  line-height: 1.5;
}
.heading {
  font-size: max(0.85em, 11px);
  opacity: 0.7;
}
.unit {
  opacity: 0.8;
}
.row {
  display: flex;
  align-items: center;
  gap: 0.6em;
}
.axis-label {
  width: 1em;
  opacity: 0.7;
}
.bar {
  position: relative;
  flex: 1 1 0;
  height: 0.5em;
  border-radius: 3px;
  overflow: hidden;
  background: rgba(var(--v-border-color), var(--v-border-opacity));
}
/* Zero */
.bar::after {
  content: '';
  position: absolute;
  inset: 0 auto 0 50%;
  border-left: 1px solid rgba(var(--v-theme-on-surface), 0.6);
}
/* --status is the color of the target's limits state (dashboards.scss) */
.fill {
  position: absolute;
  inset-block: 0;
  background: var(--status, rgb(var(--v-theme-secondary)));
  transition:
    left var(--glide) linear,
    width var(--glide) linear;
}
.value {
  min-width: 4.2em;
  text-align: right;
}
.stale .axes,
.stale .bar {
  opacity: var(--v-disabled-opacity);
}
@container (max-width: 300px) {
  .axes {
    display: none;
  }
  .groups {
    font-size: clamp(11px, calc(100cqh / var(--lines) / 1.6), 16px);
  }
}
@container (max-width: 130px) {
  .bar {
    display: none;
  }
}
@media (prefers-reduced-motion: reduce) {
  .fill {
    transition: none;
  }
}
</style>
