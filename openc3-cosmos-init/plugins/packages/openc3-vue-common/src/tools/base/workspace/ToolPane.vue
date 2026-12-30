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
  <section
    :class="['tool-pane', { tiled, active, closing: pane.closing.value }]"
    :data-tool-pane="tiled ? 'tiled' : 'single'"
    :data-test="`tool-pane-${pane.id}`"
    :aria-label="title"
    @pointerdown.capture="activate"
    @focusin="activate"
  >
    <div
      v-if="tiled"
      class="tool-pane-header"
      data-test="tool-pane-header"
      @pointerdown="startMove"
    >
      <v-icon icon="mdi-drag" size="small" class="flex-shrink-0" />
      <tool-header
        :title="title"
        :menus="header?.menus"
        compact
        class="flex-grow-1"
      />
      <v-btn
        icon="mdi-close"
        variant="text"
        size="x-small"
        :aria-label="`Close ${title}`"
        data-test="tool-pane-close"
        @click="workspace.close(pane.id)"
      />
    </div>
    <v-alert
      v-if="error"
      type="error"
      variant="tonal"
      class="ma-2"
      :title="`${pane.session.value.tool.title} could not be loaded`"
      :text="error"
    />
    <!-- The tool's elements go in here, so keep it empty in this template.
         Tools built before panes look for #openc3-tool. -->
    <div
      :id="bodyId"
      ref="body"
      class="tool-pane-body"
      :style="{ '--openc3-tool-height': tiled ? `${toolHeight}px` : null }"
    />
  </section>
</template>

<script setup>
import { computed, onBeforeUnmount, onMounted, ref, watch } from 'vue'
import ToolHeader from '@/components/ToolHeader.vue'
import { mountTool } from './toolMount'
import { workspace } from './workspace'

const props = defineProps({
  pane: { type: Object, required: true },
})
const emit = defineEmits(['start-move'])

const body = ref(null)
const error = ref(null)

const { tiled } = workspace
const active = computed(
  () => tiled.value && workspace.activeId.value === props.pane.id,
)
const header = computed(() => props.pane.session.value.header.value)
const title = computed(
  () => header.value?.title || props.pane.session.value.tool.title,
)
const bodyId = computed(() =>
  props.pane.id === workspace.primaryId.value && !props.pane.closing.value
    ? 'openc3-tool'
    : `openc3-tool-${props.pane.key}`,
)

function activate() {
  workspace.activate(props.pane.id)
}

function startMove(event) {
  if (event.button !== 0 || event.target.closest('button')) return
  emit('start-move', event)
}

const PADDING = 8 // px, on each side of the body when tiled
const toolHeight = ref(0)
const observer = new ResizeObserver(() => {
  toolHeight.value = body.value.clientHeight - 2 * PADDING
})
onMounted(() => observer.observe(body.value))
onBeforeUnmount(() => observer.disconnect())

// Stops the running tool, if any, then starts the session's. One at a time:
// a tool has to finish unmounting before the next one uses its element.
let unmount = null
let queue = Promise.resolve()
function run(session) {
  queue = queue.then(async () => {
    try {
      await unmount?.()
    } catch (e) {
      console.error('Error unmounting tool', e)
    }
    unmount = null
    body.value.replaceChildren()
    if (props.pane.closing.value) {
      workspace.discard(props.pane)
      return
    }
    // Skip a tool that has been replaced already
    if (session !== props.pane.session.value) return
    error.value = null
    try {
      unmount = await mountTool(session, body.value, { onActivate: activate })
    } catch (e) {
      console.error(`Error mounting ${session.tool.name}`, e)
      error.value = e.message
    }
  })
}
onMounted(() => run(props.pane.session.value))
watch([props.pane.session, props.pane.closing], ([session]) => run(session))
</script>

<style scoped>
.tool-pane {
  height: 100%;
}
.tool-pane.closing {
  display: none;
}
.tool-pane-body {
  height: 100%;
  overflow: auto;
}
.tool-pane.tiled {
  position: absolute;
  display: flex;
  flex-direction: column;
  border: 1px solid var(--color-border-interactive-muted);
  border-radius: 4px;
  overflow: hidden;
  /* Keep the tool's z-indexes from putting it over the dividers */
  isolation: isolate;
}
.tool-pane.tiled.closing {
  display: none;
}
/* Mixed from the inactive color, which in some themes is brighter than the
   theme's primary color */
.tool-pane.active {
  border-color: color-mix(
    in srgb,
    var(--color-border-interactive-muted),
    rgb(var(--v-theme-on-surface)) 20%
  );
}
.tool-pane-header {
  display: flex;
  align-items: center;
  flex: none;
  gap: 4px;
  height: 40px;
  padding: 0 4px;
  background-color: var(--color-background-surface-header);
  cursor: grab;
  user-select: none;
  touch-action: none;
}
.tool-pane.tiled .tool-pane-body {
  flex: 1;
  height: auto;
  min-height: 0;
  padding: 0 8px 8px;
  /* Dashboards turns this off while the window scrolls instead */
  overflow: auto !important;
}
/* Not on the body, where the tool would show above its own sticky elements as
   it scrolls */
.tool-pane.tiled .tool-pane-body > :deep(*) {
  box-sizing: border-box;
  padding-top: 8px;
}
.tool-pane-body :deep(.openc3-tool-frame) {
  display: block;
  width: 100%;
  height: 100%;
  border: none;
}
</style>
