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
  <div class="switch flex-grow-1">
    <component
      :is="reported && base.openDetails ? 'button' : 'div'"
      :class="[
        'state',
        value.toLowerCase(),
        {
          'cursor-pointer': reported && base.openDetails,
          stale: reported?.stale,
        },
      ]"
      :title="
        reported ? 'Reported state' : 'This target doesn\'t report its state'
      "
      :data-state="value"
      data-test="switch-state"
      @click="reported && base.showDetails(reported.item)"
    >
      <svg class="toggle" viewBox="0 0 44 24" aria-hidden="true">
        <rect class="track" x="1" y="1" width="42" height="22" rx="11" />
        <circle class="knob" cy="12" r="8" :cx="KNOB[value] ?? KNOB.UNKNOWN" />
      </svg>
      {{ value }}
    </component>
    <div class="controls">
      <command-button
        v-for="{ name, label } in buttons"
        :key="name"
        :commands="commands"
        :name="name"
        :label="label"
      />
    </div>
    <command-status class="status" :commands="commands" />
  </div>
</template>

<script setup>
import { computed } from 'vue'
import { sdk } from './panelSdk'

const props = defineProps({
  panel: { type: Object, required: true },
})

const { CommandButton, CommandStatus } = sdk.components
const base = sdk.useOntologyPanel(props)
const commands = sdk.useOntologyCommands(props, base)

const KNOB = { OFF: 12, UNKNOWN: 22, ON: 32 }

// Only what the device reports, never what was last sent
const reported = computed(() => base.item('STATUS', 'STATE'))
const value = computed(() => reported.value?.value ?? 'UNKNOWN')
const buttons = computed(() =>
  [
    { name: 'ON', label: 'On' },
    { name: 'OFF', label: 'Off' },
    { name: 'TOGGLE', label: 'Toggle' },
  ].filter(({ name }) => commands.has(name)),
)
</script>

<style scoped>
.switch {
  container-type: size;
  display: flex;
  flex-direction: column;
  align-items: center;
  justify-content: center;
  gap: 8px;
  min-height: 0;
  padding: 4px 16px 6px;
}
.state {
  display: flex;
  align-items: center;
  gap: 0.4em;
  color: inherit;
  font-size: clamp(16px, min(11cqw, calc(55cqh - 34px)), 96px);
  font-weight: 500;
  line-height: 1.1;
}
.state.stale {
  opacity: var(--v-disabled-opacity);
}
.toggle {
  flex: none;
  width: 1.9em;
}
.track {
  fill: rgba(var(--v-theme-on-surface), 0.08);
  stroke: rgba(var(--v-theme-on-surface), 0.6);
  stroke-width: 1.5;
}
.knob {
  fill: rgba(var(--v-theme-on-surface), 0.75);
  transition: cx 0.2s;
}
.on .track {
  fill: rgb(var(--v-theme-secondary));
  stroke: rgb(var(--v-theme-secondary));
}
.on .knob {
  fill: rgb(var(--v-theme-surface));
}
.unknown .track {
  fill: none;
  stroke-dasharray: 3 3;
}
.controls {
  display: flex;
  flex: none;
  flex-wrap: wrap;
  justify-content: center;
  gap: 8px;
  width: 100%;
}
.controls > * {
  flex: 1 1 72px;
  width: auto;
  max-width: 160px;
}
.status {
  flex: none;
  width: 100%;
  min-height: 16px;
  line-height: 16px;
  text-align: center;
}
@container (max-height: 90px) {
  .status {
    display: none;
  }
}
@media (prefers-reduced-motion: reduce) {
  .knob {
    transition: none;
  }
}
</style>
