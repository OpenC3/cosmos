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
  <div class="base flex-grow-1">
    <panel-value
      class="armed"
      :base="base"
      :state="armed"
      label="Whether it accepts motion"
      :text="ARMED[armed?.value]"
      data-test="base-armed"
    >
      <span
        :class="['lamp', { on: armed?.value === 'TRUE' }]"
        aria-hidden="true"
      />
    </panel-value>
    <command-button
      class="stop"
      :commands="commands"
      name="STOP"
      label="Stop"
      icon="mdi-stop-circle-outline"
      immediate
    />
    <div v-if="commands.has('ARM') || commands.has('DISARM')" class="controls">
      <command-button
        v-if="commands.has('ARM')"
        :commands="commands"
        name="ARM"
        label="Arm"
      />
      <command-button
        v-if="commands.has('DISARM')"
        :commands="commands"
        name="DISARM"
        label="Disarm"
      />
    </div>
    <command-status class="status" :commands="commands" />
  </div>
</template>

<script setup>
import { computed } from 'vue'
import PanelValue from './PanelValue.vue'
import { sdk } from './panelSdk'

// Has no controls for VELOCITY: driving from a browser needs something closer to the
// robot to stop it when the connection drops
const props = defineProps({
  panel: { type: Object, required: true },
})

const { CommandButton, CommandStatus } = sdk.components
const base = sdk.useOntologyPanel(props)
const commands = sdk.useOntologyCommands(props, base)

const ARMED = { TRUE: 'Armed', FALSE: 'Disarmed' }
const armed = computed(() => base.item('STATUS', 'ARMED'))
</script>

<style scoped>
.base {
  container-type: size;
  display: flex;
  flex-direction: column;
  align-items: center;
  justify-content: center;
  gap: 8px;
  min-height: 0;
  padding: 4px 16px 6px;
}
.armed {
  flex: none;
  font-size: clamp(16px, min(8cqw, 14cqh), 48px);
  font-weight: 500;
  line-height: 1.1;
}
.lamp {
  display: inline-block;
  width: 0.65em;
  height: 0.65em;
  margin-right: 0.4em;
  border: 1.5px solid rgba(var(--v-theme-on-surface), 0.6);
  border-radius: 50%;
}
.lamp.on {
  border-color: rgb(var(--v-theme-secondary));
  background: rgb(var(--v-theme-secondary));
}
.stop {
  flex: 1 1 0;
  width: 100%;
  min-height: 36px !important;
  max-height: 220px;
  font-size: clamp(16px, min(9cqw, 16cqh), 48px) !important;
  font-weight: 700;
  color: #fff !important;
  background-color: #c62828 !important;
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
@container (max-height: 110px) {
  .armed,
  .status {
    display: none;
  }
}
</style>
