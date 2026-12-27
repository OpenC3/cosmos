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
  <div class="gamepad flex-grow-1" :style="{ '--glide': glide }">
    <svg
      :viewBox="`0 0 ${WIDTH} ${HEIGHT}`"
      preserveAspectRatio="xMidYMid meet"
      :class="{ stale, details: openDetails }"
      role="img"
      :aria-label="summary"
      data-test="gamepad"
    >
      <path class="outline" :d="OUTLINE" />

      <g
        v-for="trigger in triggers"
        :key="trigger.name"
        :class="['control trigger', { pressed: trigger.pressed }]"
        :data-test="`gamepad-${trigger.name}`"
        :data-value="trigger.value"
        @click="showDetails(trigger.item)"
      >
        <title>{{ trigger.path }}</title>
        <rect
          class="part"
          :x="trigger.x - TRIGGER_WIDTH / 2"
          :y="trigger.y - TRIGGER_HEIGHT / 2"
          :width="TRIGGER_WIDTH"
          :height="TRIGGER_HEIGHT"
          rx="4"
        />
        <rect
          class="travel"
          :x="trigger.x - TRIGGER_WIDTH / 2"
          :y="trigger.y - TRIGGER_HEIGHT / 2"
          :width="TRIGGER_WIDTH * trigger.value"
          :height="TRIGGER_HEIGHT"
          rx="4"
        />
        <text class="reading" :x="trigger.x" :y="trigger.y">
          {{ trigger.text }}
        </text>
      </g>

      <g
        v-for="button in buttons"
        :key="button.name"
        :class="['control', { pressed: button.pressed }]"
        :data-test="`gamepad-${button.name}`"
        :aria-pressed="button.pressed"
        @click="showDetails(button.item)"
      >
        <title>{{ button.path }}</title>
        <circle
          v-if="button.r"
          class="part"
          :cx="button.x"
          :cy="button.y"
          :r="button.r"
        />
        <rect
          v-else
          class="part"
          :x="button.x - button.w / 2"
          :y="button.y - button.h / 2"
          :width="button.w"
          :height="button.h"
          rx="3"
        />
      </g>

      <g
        v-for="stick in sticks"
        :key="stick.name"
        :class="['control', { pressed: stick.pressed }]"
        :data-test="`gamepad-${stick.name}_STICK`"
        :data-x="stick.dx"
        :data-y="stick.dy"
        @click="showDetails(stick.item)"
      >
        <title>{{ stick.path }}</title>
        <circle class="part" :cx="stick.x" :cy="stick.y" :r="STICK_RADIUS" />
        <path
          class="cross"
          :d="`M${stick.x - STICK_RADIUS} ${stick.y}h${2 * STICK_RADIUS}M${stick.x} ${stick.y - STICK_RADIUS}v${2 * STICK_RADIUS}`"
        />
        <circle
          class="knob"
          :cx="stick.x"
          :cy="stick.y"
          :r="KNOB_RADIUS"
          :style="{
            transform: `translate(${stick.dx * TRAVEL}px, ${-stick.dy * TRAVEL}px)`,
          }"
        />
      </g>
    </svg>
    <div class="readings num" aria-hidden="true">
      <span v-for="stick in sticks" :key="stick.name">{{ stick.text }}</span>
    </div>
  </div>
</template>

<script setup>
import { computed } from 'vue'
import { sdk } from './panelSdk'
import { glideTime } from './glide'
import {
  BUTTONS,
  HEIGHT,
  KNOB_RADIUS,
  OUTLINE,
  STICKS,
  STICK_RADIUS,
  TRIGGERS,
  TRIGGER_HEIGHT,
  TRIGGER_WIDTH,
  WIDTH,
} from './gamepadLayout'

const props = defineProps({
  panel: { type: Object, required: true },
})

const { item, has, itemStates, showDetails, openDetails } =
  sdk.useOntologyPanel(props)

const TRAVEL = STICK_RADIUS - KNOB_RADIUS
const glide = computed(() => glideTime(props.panel))

const state = (name) => item('STATE', name)
const pressed = (name) => state(name)?.value === 'PRESSED'
const within = (value, min, max) => Math.min(max, Math.max(min, value ?? 0))

const buttons = computed(() =>
  BUTTONS.filter(({ name }) => has('STATE', name)).map((button) => ({
    ...button,
    pressed: pressed(button.name),
    item: state(button.name).item,
    path: state(button.name).path,
  })),
)
const triggers = computed(() =>
  TRIGGERS.map((trigger) => {
    const { number, text, item, path } = state(trigger.name)
    return {
      ...trigger,
      value: within(number, 0, 1),
      text,
      pressed: pressed(trigger.button),
      item,
      path,
    }
  }),
)
const sticks = computed(() =>
  STICKS.map((stick) => {
    const [x, y] = [state(`${stick.name}_X`), state(`${stick.name}_Y`)]
    return {
      ...stick,
      dx: within(x.number, -1, 1),
      dy: within(y.number, -1, 1),
      text: `${x.text}, ${y.text}`,
      pressed: pressed(stick.button),
      item: x.item,
      path: `${x.path} and ${stick.name}_Y`,
    }
  }),
)
// Nothing received, or not lately: the controls may be somewhere else by now
const stale = computed(() => {
  const { stale, value } = state('LEFT_X')
  return stale || value === null
})
const summary = computed(() => {
  if (stale.value) return 'Gamepad, no current telemetry'
  const names = itemStates.value
    .filter(({ value }) => value === 'PRESSED')
    .map(({ item }) => item.itemName)
  return `Gamepad, pressed: ${names.join(', ') || 'nothing'}`
})
</script>

<style scoped>
.gamepad {
  container-type: size;
  display: flex;
  flex-direction: column;
  align-items: center;
  justify-content: center;
  min-height: 0;
  padding: 4px 12px 8px;
}
/* As tall as its width allows, so the readings stay next to the drawing */
svg {
  flex: 0 1 auto;
  width: 100%;
  min-height: 0;
}
.outline {
  fill: rgba(var(--v-theme-on-surface), 0.04);
  stroke: rgba(var(--v-theme-on-surface), 0.35);
  stroke-width: 1.5;
}
.part {
  fill: rgb(var(--v-theme-surface));
  stroke: rgba(var(--v-theme-on-surface), 0.6);
  stroke-width: 1.5;
}
.cross {
  stroke: rgba(var(--v-theme-on-surface), 0.15);
}
.knob {
  fill: rgba(var(--v-theme-on-surface), 0.75);
  transition: transform var(--glide) linear;
}
.travel {
  fill: rgba(var(--v-theme-secondary), 0.45);
  transition: width var(--glide) linear;
}
.pressed .part {
  stroke: rgb(var(--v-theme-secondary));
  fill: rgb(var(--v-theme-secondary));
}
.pressed .knob {
  fill: rgb(var(--v-theme-on-surface));
}
/* A trigger counts as pressed early in its travel, so keep showing how far */
.trigger.pressed .part {
  fill: rgb(var(--v-theme-surface));
}
.trigger.pressed .travel {
  fill: rgba(var(--v-theme-secondary), 0.8);
}
.reading {
  font-size: 14px;
  text-anchor: middle;
  dominant-baseline: central;
  fill: rgb(var(--v-theme-on-surface));
  font-variant-numeric: tabular-nums;
}
.stale .control,
.stale + .readings {
  opacity: 0.4;
}
.details .control {
  cursor: pointer;
}
.details .control:hover .part {
  stroke: rgb(var(--v-theme-on-surface));
}
.readings {
  display: flex;
  flex: none;
  justify-content: space-around;
  /* About as wide as the drawing when the height limits it */
  width: min(100%, 145cqh);
  font-size: max(12px, min(3.4cqw, 4.8cqh));
}
/* Small enough that the drawing's own text would be hard to read */
@container (max-width: 330px) or (max-height: 190px) {
  .reading {
    font-size: 17px;
  }
}
@container (max-width: 180px) {
  .readings {
    display: none;
  }
}
@media (prefers-reduced-motion: reduce) {
  .knob,
  .travel {
    transition: none;
  }
}
</style>
