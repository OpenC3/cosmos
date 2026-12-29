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
    <div :class="['display', { off: output.value === 'OFF' }]">
      <div class="main">
        <panel-value
          v-for="{ name, label, state } in meters.slice(0, 2)"
          :key="name"
          :class="['meter', state.level ? `st-${state.level}` : '']"
          :base="base"
          :state="state"
          :label="label"
          text=""
          :data-test="`supply-${name}`"
        >
          <segment-display :text="state.text" :digits="DIGITS" />
        </panel-value>
      </div>
      <div class="line">
        <div class="modes">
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
          <span
            v-if="limited"
            class="limited"
            title="Constant current: the output is at its limit, so its voltage is below the setting"
            data-test="supply-cc"
          >
            CC
          </span>
        </div>
        <panel-value
          v-for="{ name, label, state } in meters.slice(2)"
          :key="name"
          :class="['meter', state.level ? `st-${state.level}` : '']"
          :base="base"
          :state="state"
          :label="label"
          text=""
          :data-test="`supply-${name}`"
        >
          <segment-display :text="state.text" :digits="DIGITS" />
        </panel-value>
      </div>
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
          dial,
          number,
          empty,
          problem,
        } in settings"
        :key="name"
        class="setting"
        @submit.prevent
        @keydown.esc="draft.clear()"
      >
        <setting-dial
          v-if="dial"
          class="dial"
          :range="dial"
          :value="number"
          :label="`${label} knob`"
          :disabled="!commands.canSend.value"
          :data-test="`supply-${name}-dial`"
          @edit="draft.edit($event)"
        />
        <label :for="`${uid}-${name}`">{{ label }}</label>
        <div class="entry">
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
        </div>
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
import SegmentDisplay from './SegmentDisplay.vue'
import SettingDial from './SettingDial.vue'
import { isCurrentLimited } from './currentLimit'
import { hasDial } from './dial'
import { sdk } from './panelSdk'
import { useDraft } from './useDraft'

const props = defineProps({
  panel: { type: Object, required: true },
})

const { CommandButton, CommandStatus } = sdk.components
const base = sdk.useOntologyPanel(props)
const commands = sdk.useOntologyCommands(props, base)
const uid = useId()

// Enough for 99.999, so that the numbers don't move
const DIGITS = 5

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
const limited = computed(() => {
  const number = (name) => base.item('STATUS', name).number
  return isCurrentLimited({
    on: output.value.value === 'ON',
    mode: base.item('STATUS', 'MODE')?.value,
    setVoltage: number('SET_VOLTAGE'),
    setCurrent: number('SET_CURRENT'),
    voltage: number('MEAS_VOLTAGE'),
    current: number('MEAS_CURRENT'),
  })
})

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
      dial: hasDial(range) ? range : null,
      number:
        text !== '' && Number.isFinite(Number(text)) ? Number(text) : null,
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
  gap: 8px;
  min-height: 0;
  padding: 4px 16px 6px;
  overflow-y: auto;
}
/* On the children, as the container's units don't work on itself */
.supply > * {
  --knob: clamp(48px, min(15cqw, 25cqh), 130px);
}
/* Takes the height the controls leave */
.display {
  --settings: max(52px, var(--knob));
  /* 112px is everything but the digits and settings. The lines of the display take
     up twice the digits' height. */
  --free: calc(100cqh - 112px - var(--settings));
  --digit: max(16px, min(9.4cqw, var(--free) / 2));

  display: flex;
  flex: 1 0 auto;
  flex-direction: column;
  justify-content: center;
  gap: calc(var(--digit) * 0.3);
  padding: 10px max(8px, 3cqw);
  border: thin solid rgba(var(--v-theme-on-surface), 0.2);
  border-radius: 6px;
  background: rgba(0, 0, 0, 0.45);
  box-shadow: inset 0 2px 8px rgba(0, 0, 0, 0.6);
  font-weight: 500;
  line-height: 1;
}
.main,
.line {
  display: flex;
  align-items: baseline;
  justify-content: space-between;
}
.main {
  font-size: var(--digit);
}
.line {
  font-size: max(14px, calc(var(--digit) * 0.5));
}
/* --status is the color of the target's limits state (dashboards.scss) */
.meter {
  color: var(--status, rgb(var(--v-theme-secondary)));
}
.off .meter {
  opacity: 0.5;
}
.modes {
  display: flex;
  align-items: baseline;
  gap: 0.6em;
}
.limited {
  padding: 0.1em 0.3em;
  border: 1.5px solid;
  border-radius: 4px;
  color: rgb(var(--v-theme-secondary));
  font-size: 0.7em;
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
  box-shadow: 0 0 0.5em rgba(var(--v-theme-secondary), 0.8);
}
.settings {
  --setting: 200px;

  display: flex;
  flex: none;
  flex-wrap: wrap;
  gap: 8px 20px;
}
.setting {
  display: grid;
  flex: 1 1 var(--setting);
  grid-template-columns: auto 1fr;
  align-content: center;
  align-items: center;
  min-width: 0;
  gap: 2px 12px;
  font-size: 13px;
}
.dial {
  grid-row: 1 / 3;
  width: var(--knob);
}
.setting label {
  align-self: end;
  opacity: 0.7;
}
.entry {
  display: flex;
  grid-column: 2;
  align-items: center;
  align-self: start;
  min-width: 0;
  gap: 8px;
}
.entry input {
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
.entry input[aria-invalid='true'] {
  border-color: rgb(var(--v-theme-error));
}
.entry input:focus-visible {
  outline: 2px solid rgb(var(--v-theme-primary));
}
.entry input:disabled {
  opacity: 0.5;
}
.unit {
  opacity: 0.7;
}
.entry .set {
  flex: 0 0 52px;
}
.controls {
  display: flex;
  flex: none;
  align-items: center;
  gap: 8px;
}
.controls > * {
  flex: 1 1 60px;
  width: auto;
}
.status {
  flex: none;
  width: 100%;
  min-height: 20px;
  line-height: 20px;
  text-align: center;
}
.problem {
  color: rgb(var(--v-theme-error));
  font-size: 12px;
}
/* No room for knobs. Below 420px the settings take two rows with them. */
@container (max-height: 239px) or (max-width: 239px) or ((max-width: 419px) and (max-height: 339px)) {
  .dial {
    display: none;
  }
  .settings {
    --setting: 170px;
  }
  .display {
    --settings: 64px;
  }
  .setting {
    grid-template-columns: 48px 1fr;
  }
  .setting label {
    align-self: center;
  }
}
/* One row without knobs */
@container (min-width: 360px) and ((max-height: 239px) or ((max-width: 419px) and (max-height: 339px))) {
  .display {
    --settings: 28px;
  }
}
/* Two rows with them */
@container (min-width: 240px) and (max-width: 419px) and (min-height: 340px) {
  .display {
    --settings: calc(max(52px, var(--knob)) * 2 + 8px);
  }
}
/* Narrow and high: current below voltage, both twice as large */
@container (max-width: 299px) and (min-height: 300px) {
  .display {
    --digit: max(16px, min(18cqw, var(--free) / 3.4));
  }
  .main {
    flex-direction: column;
    align-items: flex-end;
    gap: calc(var(--digit) * 0.4);
  }
}
/* Leaves the labels to screen readers */
@container (max-width: 220px) {
  .setting {
    grid-template-columns: 1fr;
  }
  .entry {
    grid-column: 1;
  }
  .setting label {
    position: absolute;
    width: 1px;
    height: 1px;
    overflow: hidden;
    clip-path: inset(50%);
  }
}
</style>
