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
  <div class="light flex-grow-1">
    <component
      :is="reported && base.openDetails ? 'button' : 'div'"
      :class="[
        'state',
        {
          'cursor-pointer': reported && base.openDetails,
          stale: reported?.stale,
        },
      ]"
      :title="
        reported ? 'Reported state' : 'This target doesn\'t report its state'
      "
      :data-state="value"
      data-test="light-state"
      @click="reported && base.showDetails(reported.item)"
    >
      <svg
        :class="['bulb', value.toLowerCase()]"
        viewBox="0 0 24 24"
        :style="{ '--light': color, '--glow': glow }"
        :data-color="color"
        aria-hidden="true"
        data-test="light-bulb"
      >
        <path
          class="glass"
          d="M12 2a7 7 0 0 0-4 12.7V17h8v-2.3A7 7 0 0 0 12 2Z"
          stroke-linejoin="round"
        />
        <path class="base" d="M9 19.5h6M10 22h4" stroke-linecap="round" />
      </svg>
      <span v-if="value !== 'UNKNOWN'" data-test="light-value">
        {{ value }}
        <span v-if="value === 'ON' && summary" class="summary num">
          {{ summary }}
        </span>
      </span>
    </component>
    <div v-if="commands.has('SET_BRIGHTNESS')" class="setting">
      <label :for="`${uid}-brightness`">Brightness</label>
      <input
        :id="`${uid}-brightness`"
        type="range"
        min="0"
        max="100"
        :value="brightness.value.value ?? 100"
        :disabled="!commands.canSend.value"
        data-test="light-brightness"
        @input="brightness.edit(Number($event.target.value))"
        @change="setBrightness"
      />
      <span class="amount num">
        {{
          brightness.value.value === null
            ? '--'
            : `${Math.round(brightness.value.value)}%`
        }}
      </span>
    </div>
    <div v-if="commands.has('SET_COLOR_TEMPERATURE')" class="setting">
      <label :for="`${uid}-temperature`">White</label>
      <input
        :id="`${uid}-temperature`"
        class="kelvin"
        type="range"
        :min="whites.min"
        :max="whites.max"
        step="100"
        :value="kelvin.value.value ?? 4000"
        :disabled="!commands.canSend.value"
        data-test="light-temperature"
        @input="kelvin.edit(Number($event.target.value))"
        @change="setColorTemperature"
      />
      <span class="amount num">
        {{ kelvin.value.value ? `${Math.round(kelvin.value.value)} K` : '--' }}
      </span>
    </div>
    <div class="controls">
      <command-button :commands="commands" name="ON" label="On" />
      <command-button :commands="commands" name="OFF" label="Off" />
      <input
        v-if="commands.has('SET_COLOR')"
        class="color"
        type="color"
        aria-label="Color"
        title="Color"
        :value="rgb.value.value ?? START_COLOR"
        :disabled="!commands.canSend.value"
        data-test="light-color"
        @input="editColor"
        @change="setColor"
      />
    </div>
    <command-status class="status" :commands="commands" />
  </div>
</template>

<script setup>
import { computed, useId } from 'vue'
import { sdk } from './panelSdk'
import { START_COLOR, fromHex, reportedColor, whiteRange } from './lightColor'
import { useDraft } from './useDraft'

const props = defineProps({
  panel: { type: Object, required: true },
})

const { CommandButton, CommandStatus } = sdk.components
const base = sdk.useOntologyPanel(props)
const commands = sdk.useOntologyCommands(props, base)
const uid = useId()

const number = (name) => base.item('STATUS', name)?.number ?? null

// Only what the light reports, never what was last sent
const reported = computed(() => base.item('STATUS', 'STATE'))
const value = computed(() => reported.value?.value ?? 'UNKNOWN')
// 0 while it shows a color
const reportedKelvin = computed(() => number('COLOR_TEMPERATURE') || null)
const color = computed(() =>
  reportedColor(['RED', 'GREEN', 'BLUE'].map(number), reportedKelvin.value),
)
// Never so dim that it looks off
const glow = computed(() => 0.35 + (0.65 * (number('BRIGHTNESS') ?? 100)) / 100)
const whites = computed(() =>
  whiteRange(commands.range('SET_COLOR_TEMPERATURE', 'COLOR_TEMPERATURE')),
)
const summary = computed(() =>
  number('BRIGHTNESS') === null ? '' : `${Math.round(number('BRIGHTNESS'))}%`,
)

const brightness = useDraft(
  computed(() => number('BRIGHTNESS')),
  base.instanceId,
)
const kelvin = useDraft(reportedKelvin, base.instanceId)
const rgb = useDraft(color, base.instanceId)

async function set(draft, name, params) {
  if ((await commands.send(name, params)) === 'SENT') draft.sent()
  else draft.clear()
}
const setBrightness = (event) =>
  set(brightness, 'SET_BRIGHTNESS', { BRIGHTNESS: Number(event.target.value) })
const setColorTemperature = (event) =>
  set(kelvin, 'SET_COLOR_TEMPERATURE', {
    COLOR_TEMPERATURE: Number(event.target.value),
  })
const setColor = (event) => set(rgb, 'SET_COLOR', fromHex(event.target.value))
function editColor({ target: { value: hex } }) {
  // Closing the chooser with Escape only goes back to the color it opened with
  if (hex === color.value) rgb.clear()
  else rgb.edit(hex)
}
</script>

<style scoped>
.light {
  container-type: size;
  display: flex;
  flex-direction: column;
  align-items: center;
  justify-content: center;
  gap: 8px;
  min-height: 0;
  padding: 4px 16px 6px;
  overflow-y: auto;
}
.state {
  display: flex;
  align-items: center;
  gap: 0.3em;
  color: inherit;
  font-size: clamp(16px, min(11cqw, calc(60cqh - 90px)), 96px);
  font-weight: 500;
  line-height: 1.1;
}
.state.stale {
  opacity: var(--v-disabled-opacity);
}
.summary {
  font-size: 0.7em;
  opacity: 0.7;
}
.bulb {
  flex: none;
  width: 1.5em;
}
.glass,
.base {
  fill: none;
  stroke: rgba(var(--v-theme-on-surface), 0.6);
  stroke-width: 1.5;
}
.on .glass {
  fill: var(--light, #ffe9b8);
  fill-opacity: var(--glow);
}
.unknown .glass {
  stroke-dasharray: 2.5 2.5;
}
.setting {
  display: flex;
  flex: none;
  align-items: center;
  gap: 8px;
  width: 100%;
  max-width: 420px;
  font-size: 12px;
}
.setting label {
  width: 64px;
  opacity: 0.7;
}
.setting input {
  flex: 1 1 0;
  min-width: 0;
  accent-color: rgb(var(--v-theme-secondary));
}
.amount {
  width: 48px;
  text-align: right;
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
.controls .color {
  flex: 0 0 44px;
  height: 28px;
  padding: 2px;
  border: thin solid rgba(var(--v-theme-on-surface), 0.4);
  border-radius: 8px;
  background: none;
  cursor: pointer;
}
input:disabled {
  opacity: 0.5;
}
input:focus-visible {
  outline: 2px solid rgb(var(--v-theme-primary));
  outline-offset: 2px;
}
/* Leaves the labels to screen readers */
@container (max-width: 220px) {
  .setting label {
    position: absolute;
    width: 1px;
    height: 1px;
    overflow: hidden;
    clip-path: inset(50%);
  }
}
</style>
