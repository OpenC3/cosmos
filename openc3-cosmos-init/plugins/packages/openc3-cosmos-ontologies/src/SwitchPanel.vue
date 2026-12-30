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
    <div
      :class="[
        'state',
        value.toLowerCase(),
        { changing, stale: reported?.stale },
      ]"
    >
      <component
        :is="flip ? CommandButton : 'span'"
        class="flip"
        v-bind="flipProps"
        data-test="switch-toggle"
      >
        <svg class="toggle" viewBox="0 0 44 24" aria-hidden="true">
          <rect class="track" x="1" y="1" width="42" height="22" rx="11" />
          <circle
            class="knob"
            cy="12"
            r="8"
            :cx="KNOB[value] ?? KNOB.UNKNOWN"
          />
        </svg>
      </component>
      <component
        :is="reported && base.openDetails ? 'button' : 'span'"
        :class="{ 'cursor-pointer': reported && base.openDetails }"
        :title="
          reported ? 'Reported state' : 'This target doesn\'t report its state'
        "
        :data-state="value"
        data-test="switch-state"
        @click="reported && base.showDetails(reported.item)"
      >
        {{ value }}
      </component>
    </div>
    <div class="controls">
      <command-button
        v-for="{ name, label } in buttons"
        :key="name"
        :commands="commands"
        :name="name"
        :label="label"
        :unavailable="changing"
        @sent="sent"
      />
    </div>
    <command-status class="status" :commands="commands" />
  </div>
</template>

<script setup>
import { computed } from 'vue'
import { sdk } from './panelSdk'
import { flipCommand } from './flipCommand'
import { stateName } from './stateName'
import { useChange } from './useChange'

const props = defineProps({
  panel: { type: Object, required: true },
})

const { CommandButton, CommandStatus } = sdk.components
const base = sdk.useOntologyPanel(props)
const commands = sdk.useOntologyCommands(props, base)

const KNOB = { OFF: 12, UNKNOWN: 22, ON: 32 }

// Only what the device reports, never what was last sent
const reported = computed(() => base.item('STATUS', 'STATE'))
const value = computed(() => stateName(reported.value))
const { changing, sent } = useChange(
  computed(() => (reported.value ? value.value : null)),
  commands.sending,
  commands.instanceId,
)
const LABELS = { ON: 'On', OFF: 'Off', TOGGLE: 'Toggle' }
const buttons = computed(() =>
  Object.entries(LABELS)
    .map(([name, label]) => ({ name, label }))
    .filter(({ name }) => commands.has(name)),
)
const flip = computed(() => flipCommand(value.value, commands.has))
const flipProps = computed(() => {
  if (!flip.value) return {}
  const name = flip.value
  const action = { ON: 'Turn on', OFF: 'Turn off', TOGGLE: 'Toggle' }[name]
  return {
    bare: true,
    commands,
    name,
    label: LABELS[name],
    unavailable: changing.value,
    onSent: sent,
    'aria-label': action,
    title:
      commands.confirm.value === 'HOLD'
        ? `Hold to ${action.toLowerCase()}`
        : action,
  }
})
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
.state button {
  color: inherit;
  font: inherit;
}
.flip {
  display: flex;
  border-radius: 999px;
}
button.flip:not(:disabled) {
  cursor: pointer;
}
button.flip:hover:not(:disabled) .track {
  stroke: rgb(var(--v-theme-on-surface));
}
.state button:focus-visible {
  outline: 2px solid rgb(var(--v-theme-on-surface));
  outline-offset: 2px;
}
.state.stale {
  opacity: var(--v-disabled-opacity);
}
.toggle {
  flex: none;
  width: 1.9em;
}
.changing .toggle {
  opacity: var(--v-disabled-opacity);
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
