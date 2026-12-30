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
    :class="['light flex-grow-1', value.toLowerCase()]"
    :style="{ '--light': color, '--glow': glow }"
  >
    <component
      :is="reported && base.openDetails ? 'button' : 'div'"
      :class="[
        'stage',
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
      <span class="reading" data-test="light-value">
        {{ value === 'UNKNOWN' ? '' : value }}
      </span>
      <svg
        class="bulb"
        viewBox="0 0 48 72"
        :data-color="color"
        aria-hidden="true"
        data-test="light-bulb"
      >
        <defs>
          <radialGradient :id="`${uid}-glass`" cx="0.5" cy="0.42" r="0.6">
            <stop class="core" offset="0" />
            <stop class="edge" offset="0.75" />
          </radialGradient>
        </defs>
        <path
          class="glass"
          :fill="value === 'ON' ? `url(#${uid}-glass)` : 'none'"
          d="M24 3a20 20 0 0 0-13 35.2c3.2 2.8 5 5.6 5 9.8v1h16v-1c0-4.2 1.8-7 5-9.8A20 20 0 0 0 24 3Z"
        />
        <path class="filament" d="M19 48V33l-3-5 4 2 4-3 4 3 4-2-3 5v15" />
        <path class="base" d="M16.5 54h15M17.5 59h13M20.5 64h7" />
      </svg>
      <span class="reading end num" data-test="light-reading">
        <template v-if="value === 'ON'">
          <span v-if="summary">{{ summary }}</span>
          <small v-if="reportedKelvin">
            {{ Math.round(reportedKelvin) }} K
          </small>
        </template>
      </span>
    </component>
    <div v-if="commands.has('SET_BRIGHTNESS')" class="setting">
      <label :for="`${uid}-brightness`">Brightness</label>
      <input
        :id="`${uid}-brightness`"
        class="slider brightness"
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
        :class="['slider', { unset: !kelvin.value.value }]"
        type="range"
        :min="whites.min"
        :max="whites.max"
        step="100"
        :value="kelvin.value.value ?? 4000"
        :style="{ '--track': whiteTrack }"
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
      <div v-if="commands.has('SET_COLOR')" class="colors">
        <button
          v-for="{ name, hex } in COLORS"
          :key="hex"
          type="button"
          class="swatch"
          :style="{ background: hex }"
          :aria-label="name"
          :aria-pressed="chosen === hex"
          :title="name"
          :disabled="!commands.canSend.value"
          :data-test="`light-${name.toLowerCase()}`"
          @click="setColor(hex)"
        />
        <color-picker
          :key="base.instanceId.value"
          v-slot="{ button }"
          :color="rgb.value.value ?? START_COLOR"
          :disabled="!commands.canSend.value"
          @edit="rgb.edit($event)"
          @chosen="sendColor"
        >
          <button
            v-bind="button"
            type="button"
            class="swatch custom"
            aria-label="Other color"
            :aria-pressed="
              !!chosen && !COLORS.some(({ hex }) => hex === chosen)
            "
            title="Other color"
            :disabled="!commands.canSend.value"
            data-test="light-color"
          />
        </color-picker>
      </div>
      <div class="power">
        <command-button
          v-for="{ name, label } in POWER"
          :key="name"
          bare
          :class="['segment', { active: value === name }]"
          :commands="commands"
          :name="name"
          :label="label"
          :unavailable="changing"
          :aria-pressed="value === name"
          @sent="sent"
        >
          {{ label }}
        </command-button>
      </div>
    </div>
    <command-status class="status" :commands="commands" />
  </div>
</template>

<script setup>
import { computed, useId } from 'vue'
import { sdk } from './panelSdk'
import {
  COLORS,
  START_COLOR,
  fromHex,
  reportedColor,
  whiteColors,
  whiteRange,
} from './lightColor'
import { stateName } from './stateName'
import { useChange } from './useChange'
import { useDraft } from './useDraft'

const props = defineProps({
  panel: { type: Object, required: true },
})

const { ColorPicker, CommandButton, CommandStatus } = sdk.components
const base = sdk.useOntologyPanel(props)
const commands = sdk.useOntologyCommands(props, base)
const uid = useId()

const POWER = [
  { name: 'ON', label: 'On' },
  { name: 'OFF', label: 'Off' },
]
const number = (name) => base.item('STATUS', name)?.number ?? null

// Only what the light reports, never what was last sent
const reported = computed(() => base.item('STATUS', 'STATE'))
const value = computed(() => stateName(reported.value))
const { changing, sent } = useChange(
  computed(() => (reported.value ? value.value : null)),
  commands.sending,
  commands.instanceId,
)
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
const whiteTrack = computed(
  () => `linear-gradient(to right, ${whiteColors(whites.value).join(', ')})`,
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
const chosen = computed(() =>
  reportedKelvin.value && !rgb.changed.value ? null : rgb.value.value,
)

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
function setColor(hex) {
  rgb.edit(hex)
  return sendColor(hex)
}
async function sendColor(hex) {
  // Not when it was for the target the panel showed before
  if (rgb.changed.value) await set(rgb, 'SET_COLOR', fromHex(hex))
}
</script>

<style scoped>
.light {
  container-type: size;
  display: flex;
  flex-direction: column;
  gap: 8px;
  min-height: 0;
  padding: 4px 16px 6px;
  overflow-y: auto;
}
/* Takes the height the controls leave */
.stage {
  position: relative;
  display: grid;
  flex: 1 1 0;
  grid-template-columns: 1fr auto 1fr;
  align-items: center;
  min-height: 56px;
  gap: 8px;
  padding: 6px max(8px, 3cqw);
  overflow: hidden;
  border: thin solid rgba(var(--v-theme-on-surface), 0.2);
  border-radius: 8px;
  /* Dark in every theme, or the light wouldn't show */
  background: rgb(14, 17, 22);
  color: rgba(255, 255, 255, 0.9);
  text-align: left;
}
.stage::before {
  position: absolute;
  inset: 0;
  background: radial-gradient(
    ellipse 75% 110% at 50% 42%,
    var(--light, #ffe9b8),
    transparent 72%
  );
  opacity: 0;
  transition: opacity 0.4s;
  content: '';
}
.on .stage::before {
  opacity: calc(var(--glow) * 0.6);
}
.stage > * {
  position: relative;
}
.stage.stale {
  opacity: var(--v-disabled-opacity);
}
.stage:focus-visible {
  outline: 2px solid rgb(var(--v-theme-primary));
  outline-offset: 2px;
}
.bulb {
  height: 100%;
  min-height: 0;
  /* The width keeps room for the text in tall, narrow panels */
  max-height: min(260px, 48cqw);
}
.on .bulb {
  filter: drop-shadow(0 0 calc(var(--glow) * 14px) var(--light, #ffe9b8));
}
.filament,
.base {
  fill: none;
}
.glass,
.filament,
.base {
  stroke: rgba(255, 255, 255, 0.55);
  stroke-width: 1.5;
  stroke-linecap: round;
  stroke-linejoin: round;
}
.base {
  stroke-width: 3;
}
.filament {
  stroke-width: 1;
  opacity: 0.6;
}
.core {
  stop-color: #fff;
}
.edge {
  stop-color: var(--light, #ffe9b8);
}
.on .glass {
  fill-opacity: var(--glow);
  stroke: rgba(255, 255, 255, 0.85);
}
.on .filament {
  stroke: #fff;
  opacity: 0.9;
}
.unknown .glass {
  stroke-dasharray: 3 4;
}
.reading {
  overflow: hidden;
  font-size: clamp(16px, min(8cqw, 12cqh), 56px);
  font-weight: 500;
  line-height: 1.1;
  text-shadow: 0 1px 6px rgba(0, 0, 0, 0.8);
  white-space: nowrap;
}
.reading.end {
  display: flex;
  flex-direction: column;
  align-items: flex-end;
}
.reading small {
  font-size: max(0.45em, 12px);
  opacity: 0.85;
}
.setting {
  display: flex;
  flex: none;
  align-items: center;
  gap: 10px;
  font-size: 12px;
}
.setting label {
  width: 60px;
  opacity: 0.7;
}
.amount {
  width: 46px;
  text-align: right;
}
.slider {
  --track: linear-gradient(to right, #20242b, var(--light, #ffe9b8));

  flex: 1 1 0;
  height: 20px;
  min-width: 0;
  margin: 0;
  border: thin solid rgba(var(--v-theme-on-surface), 0.3);
  border-radius: 999px;
  background: var(--track);
  appearance: none;
  cursor: pointer;
}
/* The two can't share a rule: a browser drops one with a part it doesn't know */
.slider::-webkit-slider-thumb {
  width: 18px;
  height: 18px;
  border: 3px solid #fff;
  border-radius: 50%;
  background: rgba(0, 0, 0, 0.55);
  box-shadow: 0 0 4px rgba(0, 0, 0, 0.8);
  appearance: none;
}
.slider::-moz-range-thumb {
  box-sizing: border-box;
  width: 18px;
  height: 18px;
  border: 3px solid #fff;
  border-radius: 50%;
  background: rgba(0, 0, 0, 0.55);
  box-shadow: 0 0 4px rgba(0, 0, 0, 0.8);
}
.slider.unset::-webkit-slider-thumb {
  opacity: 0.45;
}
.slider.unset::-moz-range-thumb {
  opacity: 0.45;
}
.controls {
  display: flex;
  flex: none;
  flex-wrap: wrap;
  align-items: center;
  justify-content: space-between;
  gap: 8px 16px;
}
.colors {
  display: flex;
  flex: 0 1 280px;
  gap: 8px;
}
.swatch {
  position: relative;
  flex: 1 1 0;
  max-width: 24px;
  aspect-ratio: 1;
  border: 2px solid rgba(255, 255, 255, 0.25);
  border-radius: 50%;
  cursor: pointer;
}
.swatch[aria-pressed='true'] {
  outline: 2px solid rgb(var(--v-theme-on-surface));
  outline-offset: 1px;
}
.custom {
  background: conic-gradient(#f00, #ff0, #0f0, #0ff, #00f, #f0f, #f00);
}
.swatch:focus-visible,
.slider:focus-visible {
  outline: 2px solid rgb(var(--v-theme-primary));
  outline-offset: 2px;
}
.power {
  display: flex;
  flex: 1 1 130px;
  max-width: 240px;
  margin-left: auto;
  overflow: hidden;
  border: thin solid rgba(var(--v-theme-on-surface), 0.4);
  border-radius: 999px;
}
.segment {
  flex: 1 1 0;
  height: 28px;
  font-size: 13px;
  font-weight: 500;
  text-align: center;
}
.segment + .segment {
  border-left: thin solid rgba(var(--v-theme-on-surface), 0.4);
}
.segment:hover:not(:disabled) {
  background: rgba(var(--v-theme-on-surface), 0.1);
}
.segment.active {
  background: rgb(var(--v-theme-primary));
  color: rgb(var(--v-theme-on-primary));
}
.segment:focus-visible {
  outline: 2px solid rgb(var(--v-theme-on-surface));
  outline-offset: -3px;
}
.segment:disabled,
.slider:disabled,
.swatch:disabled {
  opacity: 0.5;
  cursor: default;
}
.status {
  flex: none;
  width: 100%;
  min-height: 16px;
  line-height: 16px;
  text-align: center;
}
/* On and off get a row of their own */
@container (max-width: 425px) {
  .colors {
    flex-basis: 100%;
    justify-content: space-between;
  }
  .power {
    max-width: none;
  }
}
/* Leaves the labels to screen readers */
@container (max-width: 260px) {
  .setting label {
    position: absolute;
    width: 1px;
    height: 1px;
    overflow: hidden;
    clip-path: inset(50%);
  }
  .colors {
    gap: 4px;
  }
}
</style>
