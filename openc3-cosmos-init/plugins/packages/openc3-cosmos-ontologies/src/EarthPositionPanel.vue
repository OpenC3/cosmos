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
  <div class="position flex-grow-1">
    <svg
      class="map"
      :viewBox="`-180 -90 ${MAP_WIDTH} ${MAP_HEIGHT}`"
      role="img"
      :aria-label="`Position ${latitude.text}, ${longitude.text}`"
      data-test="position-map"
    >
      <g
        v-for="offset in offsets"
        :key="offset"
        :transform="`scale(${view.scaleX} ${view.scaleY}) translate(${offset - view.longitude} ${view.latitude})`"
      >
        <rect class="sea" x="-180" y="-90" width="360" height="180" />
        <path class="land" :d="LAND" />
      </g>
      <path class="grid" :d="gridPath" />
      <path class="track" :d="track" data-test="position-track" />
      <g
        v-if="marker"
        :class="['marker', { lost, stale: latitude.stale }]"
        :transform="`translate(${marker.x} ${marker.y})`"
        :data-x="marker.x"
        :data-y="marker.y"
        data-test="position-marker"
      >
        <path
          v-if="course"
          class="course"
          d="M0 -15 L6 -3 H-6 Z"
          :transform="`rotate(${course.number})`"
          data-test="position-course"
        />
        <circle r="6" />
      </g>
    </svg>
    <div class="readings">
      <span v-if="lost" class="no-fix" data-test="position-no-fix">
        <status-symbol level="caution" class="mr-1" />No fix
      </span>
      <panel-value
        :base="base"
        :state="latitude"
        label="Latitude"
        :text="degrees(latitude)"
        :units="latitude.number < 0 ? '°S' : '°N'"
        data-test="position-latitude"
      />
      <panel-value
        :base="base"
        :state="longitude"
        label="Longitude"
        :text="degrees(longitude)"
        :units="longitude.number < 0 ? '°W' : '°E'"
        data-test="position-longitude"
      />
      <span v-for="{ name, label, units } in extras" :key="name" class="extra">
        <span class="label">{{ label }}</span>
        <panel-value
          :base="base"
          :state="item('STATUS', name)"
          :label="label"
          :units="units"
          :data-test="`position-${name.toLowerCase()}`"
        />
      </span>
      <span v-if="view !== WORLD" class="extra">
        <span class="label">Grid</span>
        <span class="num">{{ Number(grid.step.toPrecision(1)) }}°</span>
      </span>
    </div>
  </div>
</template>

<script setup>
import { computed, ref } from 'vue'
import PanelValue from './PanelValue.vue'
import { sdk } from './panelSdk'
import { LAND } from './land'
import {
  MAP_HEIGHT,
  MAP_WIDTH,
  WORLD,
  gridLines,
  landOffsets,
  toMap,
  trackPath,
  trackPositions,
  trackView,
} from './earthPosition'

const props = defineProps({
  panel: { type: Object, required: true },
})

const { StatusSymbol } = sdk.components
const base = sdk.useOntologyPanel(props)
const { item, has } = base

const latitude = computed(() => item('STATUS', 'LATITUDE'))
const longitude = computed(() => item('STATUS', 'LONGITUDE'))
const course = computed(() => {
  const state = item('STATUS', 'COURSE')
  return typeof state?.number === 'number' ? state : null
})
const lost = computed(() => item('STATUS', 'VALID')?.value === 'FALSE')
const extras = [
  { name: 'ALTITUDE', label: 'Altitude' },
  { name: 'SPEED', label: 'Speed' },
  { name: 'COURSE', label: 'Course', units: '°' },
  { name: 'SATELLITES', label: 'Satellites' },
].filter(({ name }) => has('STATUS', name))

// The hemisphere is after the number instead of a sign before it
const degrees = ({ text }) => text.replace(/^-/, '')

// The series change in place, so take a copy for the map each time
const positions = ref([])
const { series } = sdk.useTlmSeries(props, base, {
  // A latitude and longitude from the same packet
  sample: 'LAST',
  seriesItems: () => [latitude.value.item, longitude.value.item],
  seriesUpdated: () => {
    positions.value = trackPositions(series)
  },
})

const here = computed(() =>
  latitude.value.number === null || longitude.value.number === null
    ? null
    : [latitude.value.number, longitude.value.number],
)
const followsTrack = computed(() => sdk.option(props.panel, 'VIEW') === 'TRACK')
const view = computed(() => {
  if (!followsTrack.value) return WORLD
  return trackView([...positions.value, here.value].filter(Boolean))
})
const track = computed(() => trackPath(view.value, positions.value))
const marker = computed(() => here.value && toMap(view.value, ...here.value))

// A zoomed map fills the panel, so draw enough of it for a wide or a tall one
const size = computed(() => {
  const times = view.value === WORLD ? 1 : 4
  return { width: MAP_WIDTH * times, height: MAP_HEIGHT * times }
})
const offsets = computed(() => landOffsets(view.value, size.value.width))
const grid = computed(() =>
  gridLines(view.value, size.value.width, size.value.height),
)
const gridPath = computed(() => {
  const { width, height } = size.value
  const { vertical, horizontal } = grid.value
  return (
    vertical.map((x) => `M${x} ${-height / 2}v${height}`).join('') +
    horizontal.map((y) => `M${-width / 2} ${y}h${width}`).join('')
  )
})
</script>

<style scoped>
.position {
  container-type: size;
  display: flex;
  flex-direction: column;
  align-items: center;
  justify-content: center;
  gap: 6px;
  min-height: 0;
  padding: 4px 12px 8px;
}
.map {
  flex: 0 1 auto;
  width: 100%;
  min-height: 0;
  overflow: hidden;
}
.sea {
  fill: rgba(var(--v-theme-primary), 0.12);
}
.land {
  fill: rgba(var(--v-theme-on-surface), 0.16);
  stroke: rgba(var(--v-theme-on-surface), 0.35);
}
.grid {
  fill: none;
  stroke: rgba(var(--v-theme-on-surface), 0.1);
}
.track {
  fill: none;
  stroke: rgba(var(--v-theme-secondary), 0.7);
  stroke-width: 1.5;
  stroke-linejoin: round;
}
.land,
.grid,
.track {
  vector-effect: non-scaling-stroke;
}
.marker {
  fill: rgb(var(--v-theme-secondary));
  stroke: rgb(var(--v-theme-surface));
}
.marker.lost {
  fill: none;
  stroke: var(--color-status-caution);
  stroke-width: 2;
}
.marker.stale {
  opacity: var(--v-disabled-opacity);
}
.readings {
  display: flex;
  flex: none;
  flex-wrap: wrap;
  align-items: baseline;
  justify-content: center;
  gap: 0 1em;
  font-size: clamp(12px, min(2.8cqw, 6cqh), 22px);
}
.extra {
  display: inline-flex;
  align-items: baseline;
  gap: 0.4em;
}
.label {
  font-size: max(0.8em, 11px);
  opacity: 0.7;
}
.no-fix {
  display: inline-flex;
  align-items: center;
  font-weight: 500;
}
/* No room for a map */
@container (max-height: 110px) or (max-width: 160px) {
  .map {
    display: none;
  }
  .readings {
    font-size: 13px;
  }
}
</style>
