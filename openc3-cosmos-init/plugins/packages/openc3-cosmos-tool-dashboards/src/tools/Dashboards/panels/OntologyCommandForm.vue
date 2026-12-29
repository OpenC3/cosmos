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
  <form
    :class="['command', { wide: command.params.length }]"
    :title="command.description"
    :data-test="`ontology-command-${command.name}`"
    @submit.prevent
  >
    <div v-for="param in command.params" :key="param.name" class="param">
      <label
        :for="`${uid}-${param.name}`"
        :title="[param.name, param.description].filter(Boolean).join(': ')"
        class="mono text-medium-emphasis text-truncate"
      >
        {{ param.name }}
      </label>
      <command-param-field
        :id="`${uid}-${param.name}`"
        v-model="values[param.name]"
        :param="param"
        :disabled="!commands.canSend.value"
      />
    </div>
    <command-button
      class="send"
      :commands="commands"
      :name="command.name"
      :params="toSend ?? {}"
      :label="command.name"
      :unavailable="!toSend || !!problem"
    />
    <div
      v-if="problem"
      class="problem text-caption text-error"
      data-test="ontology-command-problem"
    >
      {{ problem }}
    </div>
  </form>
</template>

<script setup>
import { computed, ref, useId } from 'vue'
import CommandButton from '../components/CommandButton.vue'
import CommandParamField from './CommandParamField.vue'
import { sentValues, startValues, unsetRequired } from './commandParams'

// One command of an ontology with a field for each parameter, for OntologyPanel.
// Give it another key when the panel shows another target, so that nothing which
// was entered for one is sent to the next.
const props = defineProps({
  // From ontologyCommandForms
  command: { type: Object, required: true },
  // From useOntologyCommands
  commands: { type: Object, required: true },
})

const uid = useId()
const values = ref(startValues(props.command.params))

const toSend = computed(() =>
  unsetRequired(props.command.params, values.value).length
    ? null
    : sentValues(props.command.params, values.value),
)
const problem = computed(() => {
  const { name: commandName, params } = props.command
  const { range, problem: problemOf } = props.commands
  for (const { name } of params) {
    const value = toSend.value?.[name]
    if (value === undefined || !range(commandName, name)) continue
    const text = problemOf(commandName, name, value)
    if (text) return `${name} ${text}`
  }
  return null
})
</script>

<style scoped>
.command {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 6px 12px;
}
.wide {
  width: 100%;
}
.param {
  display: flex;
  flex: 1 1 auto;
  align-items: center;
  gap: 8px;
  min-width: 0;
  max-width: 320px;
}
.param label {
  flex: 0 1 auto;
  font-size: 12px;
}
.param > :last-child {
  flex: 1 0 96px;
  width: 96px;
}
.param :deep(.v-field__input) {
  font-size: 13px;
}
.send {
  flex: none;
  /* A hold button is as wide as it can be */
  width: auto !important;
  padding-inline: 14px;
}
.problem {
  width: 100%;
}
</style>
