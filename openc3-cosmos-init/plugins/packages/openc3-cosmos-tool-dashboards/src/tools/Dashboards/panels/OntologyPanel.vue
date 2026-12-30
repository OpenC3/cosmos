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
  <div class="ontology-panel flex-grow-1 min-h-0 overflow-y-auto mt-2 pb-2">
    <section
      v-for="section in sections"
      :key="section.name"
      data-test="ontology-section"
    >
      <div
        v-if="sections.length > 1"
        class="px-4 pt-2 pb-1 mono text-caption text-medium-emphasis"
      >
        {{ section.name }}
      </div>
      <component
        :is="tag"
        v-for="{ entry, state, fill } in section.rows"
        :key="entry.name"
        :type="buttonType"
        :class="[
          'db-row entry row d-flex align-center w-100 text-left',
          state.level ? `t-${state.level}` : '',
          { 'entry-button cursor-pointer': openDetails },
        ]"
        :title="entry.description"
        :data-test="`ontology-item-${entry.name}`"
        @click="showDetails(state.item)"
      >
        <span class="d-flex flex-shrink-0" style="width: 12px">
          <status-symbol :level="state.level" />
        </span>
        <span
          class="entry-name mono text-medium-emphasis text-truncate flex-grow-1"
        >
          {{ entry.name }}
        </span>
        <span v-if="entry.range" class="bar flex-shrink-0" aria-hidden="true">
          <span
            v-if="fill"
            class="bar-fill"
            :style="{ left: `${fill.left}%`, width: `${fill.width}%` }"
          />
        </span>
        <span
          :class="[
            'num font-weight-medium text-right text-no-wrap',
            { 'text-disabled': state.stale },
          ]"
          style="min-width: 64px"
        >
          {{ state.text }}
        </span>
        <span class="units text-caption text-disabled flex-shrink-0">
          {{ state.units }}
        </span>
      </component>
      <div
        v-if="section.indicators.length"
        class="d-flex flex-wrap ga-1 px-4 pt-2"
      >
        <component
          :is="tag"
          v-for="{ entry, state, on } in section.indicators"
          :key="entry.name"
          :type="buttonType"
          :class="[
            'entry indicator d-inline-flex align-center rounded',
            state.level ? `t-${state.level}` : '',
            {
              on,
              'entry-button cursor-pointer': openDetails,
              'text-disabled': state.stale,
            },
          ]"
          :title="entry.description"
          :data-test="`ontology-item-${entry.name}`"
          @click="showDetails(state.item)"
        >
          <span class="lamp flex-shrink-0" aria-hidden="true" />
          <span class="entry-name mono">{{ entry.name }}</span>
          <span class="entry-name font-weight-medium">{{ state.text }}</span>
        </component>
      </div>
    </section>
    <section
      v-if="forms.length"
      class="commands px-4 pt-3"
      data-test="ontology-commands"
    >
      <ontology-command-form
        v-for="command in forms"
        :key="`${base.instanceId.value} ${command.name}`"
        :command="command"
        :commands="commands"
      />
      <command-status class="w-100" :commands="commands" />
    </section>
  </div>
</template>

<script setup>
import { computed } from 'vue'
import { panelProps } from './panelBase'
import { useOntologyPanel } from './ontologyPanel'
import { useOntologyCommands } from './ontologyCommands'
import {
  definitionFor,
  ontologyCommandForms,
  ontologySections,
  rangeFill,
} from './ontologyPanels'
import { PANEL_TYPES } from './registry'
import OntologyCommandForm from './OntologyCommandForm.vue'
import CommandStatus from '../components/CommandStatus.vue'
import StatusSymbol from '../components/StatusSymbol.vue'

// Draws any ontology from its definition, for the ones without a panel of their
// own: a bar for an item with a range, a lamp for one which is on or off, the
// value for the rest, and a button for each command.
const props = defineProps(panelProps)
const base = useOntologyPanel(props)
const { item, has, showDetails, openDetails } = base
const commands = useOntologyCommands(props, base)

const tag = computed(() => (openDetails ? 'button' : 'div'))
const buttonType = computed(() => (openDetails ? 'button' : undefined))
const definition = computed(() =>
  definitionFor(
    PANEL_TYPES[props.panel.type].definitions,
    props.panel.instance,
  ),
)
const layout = computed(() => ontologySections(definition.value, has))
const forms = computed(() =>
  ontologyCommandForms(definition.value, props.panel.instance),
)
const sections = computed(() =>
  layout.value.map(({ name, rows, indicators }) => ({
    name,
    rows: rows.map((entry) => {
      const state = item(entry.packetName, entry.name)
      const fill = entry.range && rangeFill(entry.range, state.number)
      return { entry, state, fill }
    }),
    indicators: indicators.map((entry) => {
      const state = item(entry.packetName, entry.name)
      return { entry, state, on: state.value === entry.onState }
    }),
  })),
)
</script>

<style scoped>
.ontology-panel {
  container-type: inline-size;
}
.entry {
  color: inherit;
}
.entry-name {
  font-size: 12px;
}
.row {
  height: 32px;
  gap: 12px;
  padding-inline: 16px;
}
.units {
  width: 36px;
}
.commands {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 8px;
}
.bar {
  position: relative;
  width: 96px;
  height: 8px;
  border-radius: 3px;
  overflow: hidden;
  background: var(--track-color);
}
.bar-fill {
  position: absolute;
  top: 0;
  bottom: 0;
  /* Zero shows as a line, so it's not mistaken for no telemetry */
  min-width: 2px;
  background: rgb(var(--v-theme-secondary));
  transition:
    left 0.2s,
    width 0.2s;
}
.indicator {
  gap: 6px;
  padding: 3px 8px;
  border: thin solid rgba(var(--v-border-color), var(--v-border-opacity));
}
.lamp {
  width: 8px;
  height: 8px;
  border: 1px solid rgba(var(--v-theme-on-surface), 0.5);
  border-radius: 50%;
}
.on {
  border-color: rgb(var(--v-theme-secondary));
  .lamp {
    border-color: rgb(var(--v-theme-secondary));
    background: rgb(var(--v-theme-secondary));
  }
}
@container (max-width: 340px) {
  .row {
    gap: 8px;
    padding-inline: 12px;
  }
  .bar {
    width: 56px;
  }
}
@container (max-width: 260px) {
  .bar {
    display: none;
  }
}
.entry-button:hover {
  background-color: rgba(var(--v-theme-on-surface), 0.04);
}
.entry-button:focus-visible {
  outline: 2px solid rgb(var(--v-theme-primary));
  outline-offset: -2px;
}
@media (prefers-reduced-motion: reduce) {
  .bar-fill {
    transition: none;
  }
}
</style>
