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
    v-if="isPlayback"
    class="d-flex flex-column align-center justify-center ga-2 flex-grow-1 pa-4 text-center text-body-small text-medium-emphasis"
    data-test="limits-playback"
  >
    <v-icon icon="mdi-history" size="24" />
    Limits show the live state only. Go back to live to see them.
  </div>
  <div v-else class="d-flex flex-column flex-grow-1 min-h-0">
    <div class="d-flex flex-wrap ga-2 px-4 pt-2">
      <v-chip
        v-for="count in counts"
        :key="count.level"
        size="small"
        variant="tonal"
        label
        :data-test="`limits-count-${count.level}`"
      >
        <status-symbol :level="count.level" decorative class="mr-2" />
        <span class="num font-weight-bold mr-1">{{ count.n }}</span>
        {{ count.label }}
      </v-chip>
    </div>
    <!-- Virtual rows: only the ones in view are rendered -->
    <div class="flex-grow-1 min-h-0 mt-2" aria-live="polite">
      <v-virtual-scroll
        v-if="rows.length"
        :items="rows"
        :item-height="52"
        class="h-100"
      >
        <template #default="{ item: row }">
          <div
            :key="row.key"
            :class="[
              'db-row d-flex align-center ga-3 px-4 py-2',
              `t-${row.level}`,
            ]"
            data-test="limits-row"
          >
            <status-symbol :level="row.level" />
            <div class="flex-grow-1 min-w-0">
              <div class="mono text-body-small font-weight-bold text-truncate">
                {{ row.path }}
              </div>
              <div class="text-body-small text-medium-emphasis text-truncate">
                {{ row.reason }}
              </div>
            </div>
            <div class="num text-right text-body-small flex-shrink-0">
              <div class="text-body-medium font-weight-bold">
                {{ row.value }}
              </div>
              <div class="text-medium-emphasis">{{ durationOf(row) }}</div>
            </div>
          </div>
        </template>
      </v-virtual-scroll>
      <div
        v-else
        class="d-flex align-center ga-2 pa-4 text-body-small text-medium-emphasis"
      >
        <status-symbol level="normal" decorative />
        All items within limits
      </div>
    </div>
  </div>
</template>

<script setup>
import { computed, inject, onMounted, onUnmounted, ref, watch } from 'vue'
import { Cable, OpenC3Api } from '@openc3/js-common/services'
import { OutOfLimitsSync } from '@openc3/vue-common/util'
import StatusSymbol from '../components/StatusSymbol.vue'
import { panelProps, usePanel } from './panelBase'
import { baseKey, itemKey } from '../composables/tlmPoller'
import { applyLimitsEvent, resetEntries } from './limitsEntries'
import { formatTelemetry } from '../composables/format'
import { dependOn } from '../composables/dependOn'
import { LEVEL_LABELS, limitsReason, stateToLevel } from '../status'

const HISTORY_COUNT = 1000

// Live list of items out of limits for the panel's targets (all targets when
// none are listed). Seeded from get_out_of_limits and kept current from the
// limits event stream, whose history also tells us how long items have been out.
const props = defineProps(panelProps)

const { poller, itemInfo, cable, isPlayback } = usePanel(props, {
  pollKeys: () => {
    if (!streaming.value) return []
    return visible.value.map((entry) => itemKey(entry, 'CONVERTED'))
  },
  // Rows are sorted critical first
  panelLevel: () => rows.value[0]?.level ?? null,
})

// TGT__PKT__ITEM => { targetName, packetName, itemName, state, since }
const entries = ref({})
// The dashboard's 1 s clock (SeriesStore), in ms; a panel outside a grid
// keeps its own. Only the duration text reads it, so the tick doesn't
// re-sort and nothing re-renders while no item is out of limits.
const seriesStore = inject('seriesStore', null)
const ownNow = ref(Date.now())
const now = computed(() => {
  if (!seriesStore) return ownNow.value
  // Recomputes on each tick; wall time, since durations are live
  dependOn(seriesStore.state.version)
  return Date.now()
})

const api = new OpenC3Api()
const socket = cable || new Cable()
let subscription = null
let sync = null
let clock = null
// Bumped by start and stop, so a seed or subscription still loading
// from an earlier start is dropped
let generation = 0

const visible = computed(() => {
  const targets = props.panel.targets
  return Object.values(entries.value).filter(
    (entry) => !targets.length || targets.includes(entry.targetName),
  )
})
const rows = computed(() =>
  visible.value
    .map((entry) => {
      const polled = poller.values[itemKey(entry, 'CONVERTED')]
      const info = itemInfo.get(entry)
      const text = formatTelemetry(polled?.value, info.formatString)
      return {
        key: baseKey(entry),
        level: stateToLevel(entry.state),
        path: `${entry.targetName} ${entry.packetName} ${entry.itemName}`,
        reason: limitsReason(entry.state, itemInfo.limits(entry)),
        value: polled ? `${text} ${info.units}`.trim() : '',
        since: entry.since || 0,
      }
    })
    .sort((a, b) => {
      // Critical first, then the most recent within a level
      if (a.level === b.level) return b.since - a.since
      return a.level === 'critical' ? -1 : 1
    }),
)
const counts = computed(() =>
  ['critical', 'caution'].map((level) => ({
    level,
    label: LEVEL_LABELS[level],
    n: rows.value.filter((row) => row.level === level).length,
  })),
)
const streaming = computed(() => !isPlayback.value)

// Live only: not in playback (past limits states aren't available). Watched
// because playback is toggled outside the panel and owns the socket.
watch(streaming, (live) => {
  if (live) {
    entries.value = {}
    start()
  } else {
    stop()
  }
})

if (streaming.value) start()

onMounted(() => {
  if (!seriesStore) {
    clock = setInterval(() => {
      ownNow.value = Date.now()
    }, 1000)
  }
})
onUnmounted(() => {
  clearInterval(clock)
  stop()
  if (!cable) socket.disconnect()
})

// Load what's out of limits now and follow the event stream. Events that
// arrive while loading are applied after it, and the list is loaded again
// if the stream trimmed events before they were sent.
function start() {
  const current = ++generation
  const currentSync = new OutOfLimitsSync({
    load: () => api.get_out_of_limits(),
    reset: (items) => {
      entries.value = resetEntries(entries.value, items)
    },
    apply: (event) => applyLimitsEvent(entries.value, event),
    onError: (error) => {
      console.error('Dashboards limits panel failed to load:', error)
    },
  })
  sync = currentSync
  currentSync.reload()
  socket
    .createSubscription(
      'LimitsEventsChannel',
      window.openc3Scope,
      {
        received: (messages) => {
          if (current !== generation) return
          socket.recordPing()
          currentSync.handleMessages(messages)
        },
      },
      { history_count: HISTORY_COUNT },
    )
    .then((created) => {
      if (current !== generation) {
        created.unsubscribe()
        return
      }
      subscription = created
    })
}

function stop() {
  generation++
  sync?.stop()
  sync = null
  subscription?.unsubscribe()
  subscription = null
}

function durationOf(row) {
  return row.since ? formatDuration(now.value - row.since) : ''
}

function formatDuration(ms) {
  const seconds = Math.max(0, Math.floor(ms / 1000))
  if (seconds < 60) return `${seconds}s`
  const minutes = Math.floor(seconds / 60)
  if (minutes < 60) return `${minutes}m`
  const hours = Math.floor(minutes / 60)
  if (hours < 24) return `${hours}h ${minutes % 60}m`
  return `${Math.floor(hours / 24)}d ${hours % 24}h`
}
</script>
