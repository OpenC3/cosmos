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
    ref="root"
    :class="['tool-workspace', { tiled, dragging: resizing || moving }]"
    :style="tiled ? { height: `${height}px` } : undefined"
    data-test="tool-workspace"
  >
    <tool-pane
      v-for="pane in workspace.panes"
      :key="pane.key"
      :pane="pane"
      :style="tiled ? areaStyle(areas.panes[pane.id], GAP) : undefined"
      @start-move="(event) => startMove(event, pane.id)"
    />
    <template v-if="tiled">
      <div
        v-for="divider in areas.dividers"
        :key="divider.key"
        :class="['divider', divider.dir]"
        :style="dividerStyle(divider)"
        role="separator"
        tabindex="0"
        aria-label="Resize"
        :aria-orientation="divider.dir === 'row' ? 'vertical' : 'horizontal'"
        :aria-valuenow="dividerPercent(divider)"
        data-test="tool-divider"
        @pointerdown="(event) => startResize(event, divider)"
        @keydown="(event) => resizeWithKeys(event, divider)"
        @dblclick="equalize(divider)"
      />
      <div
        v-if="dropArea"
        class="drop-area"
        :style="areaStyle(dropArea, GAP)"
        data-test="tool-drop-area"
      />
    </template>
  </div>
</template>

<script setup>
import {
  computed,
  nextTick,
  onBeforeUnmount,
  onMounted,
  ref,
  shallowRef,
  watch,
  watchEffect,
} from 'vue'
import { layoutAreas, movePane, resizeSplit } from './layout'
import ToolPane from './ToolPane.vue'
import { workspace } from './workspace'

const GAP = 6 // px between panes
const MIN_SIZE = 160 // px a divider leaves for the panes beside it
const DRAG_DISTANCE = 5 // px the pointer moves before a pane does
const KEY_STEP = 0.02 // of the split, per arrow key press
const OUTER_EDGE = 24 // px from the workspace's edge that docks to the edge
const PANE_EDGE = 0.3 // of a pane, from its edge, that docks beside it

const { tiled, layout } = workspace
const root = ref(null)
const height = ref(0)
const areas = computed(() => layoutAreas(layout.value))

function areaStyle(area, gap = 0) {
  if (!area) return undefined
  return {
    left: `calc(${area.left * 100}% + ${gap / 2}px)`,
    top: `calc(${area.top * 100}% + ${gap / 2}px)`,
    width: `calc(${area.width * 100}% - ${gap}px)`,
    height: `calc(${area.height * 100}% - ${gap}px)`,
  }
}

function dividerStyle({ dir, area, position }) {
  return dir === 'row'
    ? {
        left: `${(area.left + position * area.width) * 100}%`,
        top: `${area.top * 100}%`,
        height: `${area.height * 100}%`,
      }
    : {
        top: `${(area.top + position * area.height) * 100}%`,
        left: `${area.left * 100}%`,
        width: `${area.width * 100}%`,
      }
}

function dividerPercent({ start, position, end }) {
  return Math.round(((position - start) / (end - start)) * 100)
}

// Size of the area in pixels along the divider's direction
function splitLength({ dir, area }) {
  return dir === 'row'
    ? area.width * root.value.clientWidth
    : area.height * root.value.clientHeight
}

function setDivider(divider, position) {
  workspace.resize(
    resizeSplit(
      layout.value,
      divider.path,
      divider.index,
      position,
      MIN_SIZE / splitLength(divider),
    ),
  )
}

// Calls onMove for each pointer move until the button is released, then onEnd
// with whether it was released normally rather than canceled. Capturing the
// pointer keeps the moves coming while it's over a pane's iframe.
function trackPointer(event, onMove, onEnd) {
  const target = event.currentTarget
  const controller = new AbortController()
  const { signal } = controller
  const end = (completed) => {
    controller.abort()
    onEnd(completed)
  }
  target.setPointerCapture(event.pointerId)
  target.addEventListener('pointermove', onMove, { signal })
  target.addEventListener('pointerup', () => end(true), { signal })
  target.addEventListener('pointercancel', () => end(false), { signal })
  window.addEventListener(
    'keydown',
    (key) => {
      if (key.key === 'Escape') end(false)
    },
    { signal, capture: true },
  )
}

const resizing = ref(false)
function startResize(event, divider) {
  if (event.button !== 0) return
  const before = layout.value
  const { left, top } = root.value.getBoundingClientRect()
  const { dir, area } = divider
  const offset =
    dir === 'row'
      ? left + area.left * root.value.clientWidth
      : top + area.top * root.value.clientHeight
  resizing.value = true
  trackPointer(
    event,
    (move) => {
      const pointer = dir === 'row' ? move.clientX : move.clientY
      setDivider(divider, (pointer - offset) / splitLength(divider))
    },
    (completed) => {
      resizing.value = false
      if (!completed) workspace.resize(before)
      workspace.saveLayout()
    },
  )
}

function resizeWithKeys(event, divider) {
  const [less, more] =
    divider.dir === 'row'
      ? ['ArrowLeft', 'ArrowRight']
      : ['ArrowUp', 'ArrowDown']
  if (event.key !== less && event.key !== more) return
  event.preventDefault()
  const step = event.key === more ? KEY_STEP : -KEY_STEP
  setDivider(divider, divider.position + step)
  workspace.saveLayout()
}

function equalize(divider) {
  setDivider(divider, (divider.start + divider.end) / 2)
  workspace.saveLayout()
}

const moving = ref(false)
const drop = shallowRef(null)
// Where the pane would end up
const dropArea = computed(
  () =>
    drop.value &&
    layoutAreas(
      movePane(
        layout.value,
        drop.value.id,
        drop.value.side,
        drop.value.targetId,
      ),
    ).panes[drop.value.id],
)

function startMove(event, id) {
  trackPointer(
    event,
    (move) => {
      const distance = Math.hypot(
        move.clientX - event.clientX,
        move.clientY - event.clientY,
      )
      if (!moving.value && distance < DRAG_DISTANCE) return
      moving.value = true
      drop.value = findDrop(move, id)
    },
    (completed) => {
      if (completed && drop.value) {
        workspace.move(id, drop.value.side, drop.value.targetId)
      }
      moving.value = false
      drop.value = null
    },
  )
}

// What dropping the pane at the pointer would do: { id, side, targetId } for
// workspace.move, or null
function findDrop({ clientX, clientY }, id) {
  const { left, top } = root.value.getBoundingClientRect()
  const { clientWidth, clientHeight } = root.value
  const x = clientX - left
  const y = clientY - top
  if (x < 0 || y < 0 || x > clientWidth || y > clientHeight) return null
  const nearest = (distances, limit) => {
    const [side, distance] = Object.entries(distances).sort(
      (a, b) => a[1] - b[1],
    )[0]
    return distance <= limit ? side : null
  }
  const outer = nearest(
    { left: x, right: clientWidth - x, top: y, bottom: clientHeight - y },
    OUTER_EDGE,
  )
  if (outer) return { id, side: outer, targetId: null }

  const over = Object.entries(areas.value.panes)
    .map(([paneId, area]) => ({
      targetId: Number(paneId),
      x: (x / clientWidth - area.left) / area.width,
      y: (y / clientHeight - area.top) / area.height,
    }))
    .find((pane) => pane.x >= 0 && pane.x <= 1 && pane.y >= 0 && pane.y <= 1)
  if (!over || over.targetId === id) return null
  const side = nearest(
    { left: over.x, right: 1 - over.x, top: over.y, bottom: 1 - over.y },
    PANE_EDGE,
  )
  return { id, side: side ?? 'center', targetId: over.targetId }
}

// Tiled, the workspace fills the space between the app bar and the footer and
// each pane scrolls. With one tool the window scrolls, so its height is its
// own.
function measure() {
  if (!tiled.value) return
  const footer = document.getElementById('footer')
  const bottom = footer?.getBoundingClientRect().top ?? window.innerHeight
  height.value = Math.max(0, bottom - root.value.getBoundingClientRect().top)
}

// Tools fit their content to the window, so tell them their space changed the
// same way
let resizeFrame = null
function notifyTools() {
  resizeFrame ??= requestAnimationFrame(() => {
    resizeFrame = null
    window.dispatchEvent(new Event('resize'))
  })
}

let observer = null
onMounted(() => {
  window.addEventListener('resize', measure)
  let size = null
  observer = new ResizeObserver(() => {
    measure()
    const { clientWidth, clientHeight } = root.value
    const newSize = `${clientWidth}x${clientHeight}`
    if (tiled.value && size !== newSize) notifyTools()
    size = newSize
  })
  observer.observe(root.value)
  // The app bar moves when the classification banner loads
  observer.observe(document.body)
})
onBeforeUnmount(() => {
  window.removeEventListener('resize', measure)
  cancelAnimationFrame(resizeFrame)
  observer.disconnect()
})

watch(layout, async (value, before) => {
  // NotFound shows while there are no tools
  window.dispatchEvent(new Event('openc3-tools-changed'))
  if (!tiled.value && !before?.dir) return
  await nextTick()
  measure()
  notifyTools()
})

watchEffect(() => {
  const session = workspace.activePane.value?.session.value
  const header = session?.header.value
  if (header) {
    document.title = header.documentTitle || header.title
  } else if (session && !session.ownsLocation.value) {
    document.title = session.tool.title
  }
})
</script>

<style scoped>
.tool-workspace {
  height: 100%;
}
.tool-workspace.tiled {
  position: relative;
  /* Use most of the page's padding, panes have their own. All of it at the
     bottom, or the page scrolls. */
  margin: -13px -13px -16px;
}
.tool-workspace.dragging :deep(.tool-pane-body) {
  pointer-events: none;
}
.divider {
  position: absolute;
  z-index: 3;
  touch-action: none;
}
.divider.row {
  width: 6px;
  margin-left: -3px;
  cursor: col-resize;
}
.divider.column {
  height: 6px;
  margin-top: -3px;
  cursor: row-resize;
}
.divider:hover,
.divider:focus-visible {
  background-color: rgb(var(--v-theme-primary));
  outline: none;
}
.drop-area {
  position: absolute;
  z-index: 4;
  border: 2px dashed rgb(var(--v-theme-primary));
  border-radius: 4px;
  background-color: var(--color-background-surface-selected);
  opacity: 0.5;
  pointer-events: none;
}
</style>
