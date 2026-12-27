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
  <div :class="['sensor flex-grow-1', state.level ? `st-${state.level}` : '']">
    <panel-value
      class="value"
      :base="base"
      :state="state"
      :label="label"
      :units="units"
      data-test="sensor-value"
    >
      <svg class="glyph" viewBox="0 0 24 24" aria-hidden="true">
        <slot />
      </svg>
    </panel-value>
    <limits-bar
      v-if="state.limits"
      class="limits"
      :limits="state.limits"
      :value="state.number"
    />
    <sparkline
      v-if="showGraph"
      class="trend"
      :points="series[1] || []"
      :times="series[0]"
      :version="version"
      :window="[now - duration, now]"
      :hover-time="hover.time"
      :limits="state.limits"
      data-test="sensor-trend"
    />
  </div>
</template>

<script setup>
import { computed, ref } from 'vue'
import PanelValue from './PanelValue.vue'
import { sdk } from './panelSdk'

// One measurement, big, over its trend for the dashboard's time range. The
// drawing next to it is the default slot, in a 24 x 24 svg.
const props = defineProps({
  panel: { type: Object, required: true },
  itemName: { type: String, required: true },
  label: { type: String, required: true },
  units: { type: String, default: undefined },
})
defineSlots()

const { LimitsBar, Sparkline } = sdk.components
const base = sdk.useOntologyPanel(props)
const state = computed(() => base.item('STATUS', props.itemName))
const showGraph = computed(() => sdk.option(props.panel, 'GRAPH'))

// The series change in place, and the version says when
const version = ref(0)
const { hover, now, duration, series } = sdk.useTlmSeries(props, base, {
  sample: 'RANGE',
  seriesItems: () => (showGraph.value ? [state.value.item] : []),
  seriesUpdated: () => version.value++,
})
</script>

<style scoped>
.sensor {
  container-type: size;
  display: flex;
  flex-direction: column;
  align-items: center;
  justify-content: center;
  gap: 4px;
  min-height: 0;
  padding: 4px 16px 8px;
}
.value {
  display: flex;
  align-items: center;
  font-size: max(18px, min(20cqw, 42cqh));
  font-weight: 500;
  line-height: 1.1;
}
.glyph {
  flex: none;
  width: 1em;
  height: 1em;
  margin-right: 0.15em;
}
.limits {
  --limits-bar-track: 8px;
  flex: none;
  width: 100%;
}
.trend {
  flex: 1 1 0;
  min-height: 0;
  max-height: 40cqh;
}
/* No room under the value */
@container (max-height: 90px) {
  .value {
    font-size: max(18px, min(20cqw, 75cqh));
  }
  .limits,
  .trend {
    display: none !important;
  }
}
@container (max-width: 120px) {
  .value {
    font-size: 18px;
  }
  .glyph {
    display: none;
  }
}
</style>
