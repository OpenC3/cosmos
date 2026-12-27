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
  <div class="supply flex-grow-1">
    <div :class="['meters', { off: output.value === 'OFF' }]">
      <panel-value
        class="output"
        :base="base"
        :state="output"
        label="Output"
        data-test="supply-output"
      >
        <span
          :class="['lamp', { on: output.value === 'ON' }]"
          aria-hidden="true"
        />
      </panel-value>
      <panel-value
        v-for="{ name, label, state } in meters"
        :key="name"
        :class="['meter', state.level ? `st-${state.level}` : '']"
        :base="base"
        :state="state"
        :label="label"
        :data-test="`supply-${name}`"
      />
    </div>
    <div class="settings">
      <form
        v-for="{
          name,
          label,
          parameter,
          draft,
          state,
          range,
          empty,
          problem,
        } in settings"
        :key="name"
        class="setting"
        @submit.prevent
      >
        <label :for="`${uid}-${name}`">{{ label }}</label>
        <input
          :id="`${uid}-${name}`"
          class="num"
          inputmode="decimal"
          autocomplete="off"
          :value="draft.value.value"
          :title="range"
          :aria-invalid="empty || !!problem"
          :disabled="!commands.canSend.value"
          :data-test="`supply-${name}-input`"
          @input="draft.edit($event.target.value)"
          @keydown.esc="draft.clear()"
        />
        <span class="unit">{{ state.units }}</span>
        <command-button
          class="set"
          :commands="commands"
          :name="name"
          :params="{ [parameter]: Number(draft.value.value) }"
          label="Set"
          :unavailable="!draft.changed.value || empty || !!problem"
          @sent="draft.sent()"
        />
      </form>
    </div>
    <div class="controls">
      <command-button :commands="commands" name="ON" label="On" />
      <command-button :commands="commands" name="OFF" label="Off" />
    </div>
    <div
      v-if="problems.length"
      class="status problem"
      aria-live="polite"
      data-test="supply-problem"
    >
      {{ problems.join(', ') }}
    </div>
    <command-status v-else class="status" :commands="commands" />
  </div>
</template>

<script setup>
import { computed, useId } from 'vue'
import PanelValue from './PanelValue.vue'
import { sdk } from './panelSdk'
import { useDraft } from './useDraft'

const props = defineProps({
  panel: { type: Object, required: true },
})

const { CommandButton, CommandStatus } = sdk.components
const base = sdk.useOntologyPanel(props)
const commands = sdk.useOntologyCommands(props, base)
const uid = useId()

const output = computed(() => base.item('STATUS', 'OUTPUT'))
const meters = computed(() =>
  [
    ['MEAS_VOLTAGE', 'Measured voltage'],
    ['MEAS_CURRENT', 'Measured current'],
    ['MEAS_POWER', 'Measured power'],
  ]
    .map(([name, label]) => ({ name, label, state: base.item('STATUS', name) }))
    .filter(({ state }) => state),
)

// What was set, which is also where to change it
const SETTINGS = [
  { name: 'SET_VOLTAGE', label: 'Voltage', parameter: 'VOLTAGE' },
  { name: 'SET_CURRENT', label: 'Limit', parameter: 'CURRENT' },
].map((setting) => ({
  ...setting,
  draft: useDraft(
    computed(() => {
      const { number, text } = base.item('STATUS', setting.name)
      return number === null ? null : text
    }),
    base.instanceId,
  ),
}))
const settings = computed(() =>
  SETTINGS.map((setting) => {
    const { name, parameter, draft } = setting
    const text = String(draft.value.value ?? '').trim()
    const range = commands.range(name, parameter)
    return {
      ...setting,
      state: base.item('STATUS', name),
      range: range ? `${range.min} to ${range.max}` : undefined,
      empty: text === '',
      problem:
        draft.changed.value && text !== ''
          ? commands.problem(name, parameter, Number(text))
          : null,
    }
  }),
)
const problems = computed(() =>
  settings.value
    .filter(({ problem }) => problem)
    .map(({ label, problem }) => `${label} ${problem}`),
)
</script>

<style scoped>
.supply {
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
.meters {
  display: flex;
  flex: none;
  flex-wrap: wrap;
  align-items: baseline;
  justify-content: center;
  gap: 0 0.7em;
  font-size: clamp(18px, min(6.2cqw, calc(42cqh - 50px)), 84px);
  font-weight: 500;
  line-height: 1.15;
}
/* --status is the color of the target's limits state (dashboards.scss) */
.meter {
  color: var(--status, inherit);
}
.off .meter {
  opacity: 0.55;
}
.output {
  font-size: 0.6em;
}
.lamp {
  display: inline-block;
  width: 0.7em;
  height: 0.7em;
  margin-right: 0.35em;
  border: 1.5px solid rgba(var(--v-theme-on-surface), 0.6);
  border-radius: 50%;
}
.lamp.on {
  border-color: rgb(var(--v-theme-secondary));
  background: rgb(var(--v-theme-secondary));
}
.settings {
  display: flex;
  flex: none;
  flex-wrap: wrap;
  justify-content: center;
  gap: 6px 20px;
  width: 100%;
}
.setting {
  display: flex;
  flex: 1 1 190px;
  align-items: center;
  min-width: 0;
  gap: 8px;
  max-width: 300px;
  font-size: 13px;
}
.setting label {
  width: 48px;
  opacity: 0.7;
}
.setting input {
  flex: 1 1 0;
  width: 0;
  min-width: 40px;
  height: 28px;
  padding: 0 8px;
  border: thin solid rgba(var(--v-theme-on-surface), 0.4);
  border-radius: 4px;
  color: inherit;
  text-align: right;
}
.setting input[aria-invalid='true'] {
  border-color: rgb(var(--v-theme-error));
}
.setting input:focus-visible {
  outline: 2px solid rgb(var(--v-theme-primary));
}
.setting input:disabled {
  opacity: 0.5;
}
.unit {
  opacity: 0.7;
}
.setting .set {
  flex: 0 0 52px;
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
.problem {
  color: rgb(var(--v-theme-error));
  font-size: 12px;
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
