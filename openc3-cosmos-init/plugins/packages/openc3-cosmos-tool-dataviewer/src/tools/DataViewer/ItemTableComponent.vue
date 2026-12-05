<!--
# Copyright 2026 OpenC3, Inc.
# All Rights Reserved.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
# See LICENSE.md for more details.

# This file may also be used under the terms of a commercial license
# if purchased from OpenC3, Inc.
-->

<template>
  <div class="pa-2">
    <v-row dense class="mb-2" align="center">
      <v-col cols="4">
        <v-text-field
          v-model="filterText"
          label="Search"
          prepend-inner-icon="mdi-magnify"
          clearable
          variant="outlined"
          density="compact"
          single-line
          hide-details
          data-test="item-table-search"
        />
      </v-col>
      <v-col>
        <v-switch
          v-model="currentConfig.onlyChanges"
          label="Only show changes"
          density="compact"
          color="primary"
          hide-details
          data-test="item-table-only-changes"
        />
      </v-col>
      <v-col cols="auto">
        <v-menu :close-on-content-click="false" :min-width="500">
          <template #activator="{ props: menuProps }">
            <v-btn
              class="ml-2"
              color="secondary"
              v-bind="menuProps"
              icon="astro:settings"
              size="small"
              aria-label="Settings"
              data-test="item-table-open-settings"
            />
          </template>
          <v-card>
            <v-card-title>Display settings</v-card-title>
            <v-card-text>
              <v-row>
                <v-col>
                  <v-switch
                    v-model="currentConfig.showTimestamp"
                    label="Show packet time"
                    density="compact"
                    color="primary"
                    hide-details
                    data-test="item-table-settings-show-timestamp"
                  />
                  <v-switch
                    v-model="currentConfig.showReceivedTime"
                    label="Show received time"
                    density="compact"
                    color="primary"
                    hide-details
                    data-test="item-table-settings-show-received-time"
                  />
                </v-col>
                <v-col>
                  <v-radio-group
                    v-model="currentConfig.newestAtTop"
                    label="Print newest to the"
                  >
                    <v-radio
                      label="Top"
                      :value="true"
                      data-test="item-table-settings-newest-top"
                    />
                    <v-radio
                      label="Bottom"
                      :value="false"
                      data-test="item-table-settings-newest-bottom"
                    />
                  </v-radio-group>
                </v-col>
                <v-col>
                  <v-number-input
                    v-model="currentConfig.history"
                    control-variant="stacked"
                    label="History Buffer"
                    :min="1"
                    :rules="[rules.required]"
                    data-test="item-table-settings-history"
                  />
                </v-col>
              </v-row>
            </v-card-text>
          </v-card>
        </v-menu>
        <v-btn
          class="ml-2"
          color="secondary"
          icon="mdi-file-download"
          size="small"
          aria-label="Download"
          data-test="item-table-download"
          @click="download"
        />
        <v-btn
          class="ml-2"
          :class="{ blink: paused }"
          color="primary"
          :icon="paused ? 'mdi-play' : 'mdi-pause'"
          size="large"
          :aria-label="paused ? 'Play' : 'Pause'"
          data-test="item-table-play-pause"
          @click="paused = !paused"
        />
      </v-col>
    </v-row>
    <v-data-table-virtual
      :headers="headers"
      :items="displayRows"
      density="compact"
      fixed-header
      height="60vh"
      class="item-table"
      data-test="item-table"
    />
  </div>
</template>

<script setup>
import { computed, reactive, ref, shallowRef, watch } from 'vue'
import debounce from 'lodash/debounce'
import { useDownloadFile } from '@openc3/vue-common/composables'
import { itemKey } from '@/tools/DataViewer/itemKey'

const props = defineProps({
  config: {
    type: Object,
    default: () => ({}),
  },
  packets: {
    type: Array, // of item objects from AddComponentDialog
    default: () => [],
  },
})
const emit = defineEmits(['config'])
const { saveBlob } = useDownloadFile()

const currentConfig = reactive({
  history: 1000,
  showTimestamp: true, // Packet time
  showReceivedTime: false,
  onlyChanges: false,
  newestAtTop: true,
  ...props.config,
})
watch(currentConfig, (val) => emit('config', { ...val }), {
  deep: true,
  immediate: true,
})

// :min="1" keeps the value at 1 or more but it's null while the field is empty
const rules = {
  required: (value) => !!value || 'Required.',
}

// Rows are never modified once created so only the arrays need to be
// reactive. receive() replaces rows.value once per batch.
const rows = shallowRef([]) // Oldest first
const pausedRows = shallowRef([])
const paused = ref(false)
const filterText = ref(null)
// Debounced copy of filterText so typing doesn't refilter every keystroke
const search = ref(null)
watch(
  filterText,
  debounce((val) => (search.value = val), 300),
)
// Last value seen for each item, used by "Only show changes"
let lastValues = {}
let rowId = 0

const columns = computed(() => {
  const counts = {}
  props.packets.forEach((item) => {
    counts[item.itemName] = (counts[item.itemName] || 0) + 1
  })
  return props.packets.map((item) => {
    // Use the short item name unless it's ambiguous
    let title = item.itemName
    // AddComponentDialog only adds DECOM items so there's always a valueType
    if (counts[item.itemName] > 1) {
      title = `${item.targetName} ${item.packetName} ${item.itemName} (${item.valueType})`
    }
    const key = itemKey(item)
    return {
      title,
      key,
      // Item keys contain characters vuetify would treat as a path
      value: (row) => row[key],
      sortable: false,
    }
  })
})

const headers = computed(() => {
  const result = []
  if (currentConfig.showTimestamp) {
    result.push({ title: 'PACKET TIME', key: '__packet_time' })
  }
  if (currentConfig.showReceivedTime) {
    result.push({ title: 'RECEIVED TIME', key: '__received_time' })
  }
  return result.concat(columns.value)
})

const displayRows = computed(() => {
  let result = paused.value ? pausedRows.value : rows.value
  if (currentConfig.onlyChanges) {
    result = result.filter((row) => row.__changed)
  }
  if (search.value) {
    const text = search.value.toLowerCase()
    const keys = headers.value.map((header) => header.key)
    result = result.filter((row) =>
      keys.some((key) => row[key].toLowerCase().includes(text)),
    )
  }
  if (currentConfig.newestAtTop) {
    result = [...result].reverse()
  }
  return result
})

watch(paused, (val) => {
  if (val) pausedRows.value = rows.value
})

function timeText(nanoseconds) {
  if (nanoseconds === undefined || nanoseconds === null) return ''
  return new Date(nanoseconds / 1000000).toISOString()
}

function valueText(value) {
  if (value === undefined || value === null) return ''
  if (typeof value === 'object') return JSON.stringify(value)
  return `${value}`
}

// DataViewer only sends entries with at least one of this table's items
function receive(data) {
  const newRows = data.map((entry) => {
    let changed = false
    const row = {
      id: rowId++,
      __packet_time: timeText(entry.__packet_time),
      __received_time: timeText(entry.__received_time),
    }
    columns.value.forEach(({ key }) => {
      // Items from other packets aren't in this entry so leave them blank.
      // Check for undefined since 0, false and '' are valid values.
      if (entry[key] === undefined) {
        row[key] = ''
        return
      }
      const text = valueText(entry[key])
      if (lastValues[key] !== text) changed = true
      lastValues[key] = text
      row[key] = text
    })
    // Keep every row so toggling "Only show changes" also applies to
    // the rows already in the table
    row.__changed = changed
    return row
  })
  // Trim here rather than when the setting changes so editing the
  // History Buffer field doesn't throw away rows
  const history = currentConfig.history || 1
  rows.value = rows.value.concat(newRows).slice(-history)
}

// DataViewer calls reset() on start so the first row of a new run is
// compared against nothing rather than the previous run's last values
function reset() {
  lastValues = {}
}

// Local time as YYYY_MM_DD_HH_MM_SS to match the other components' downloads
function fileTimestamp(date) {
  const pad = (num) => `${num}`.padStart(2, '0')
  return [
    date.getFullYear(),
    pad(date.getMonth() + 1),
    pad(date.getDate()),
    pad(date.getHours()),
    pad(date.getMinutes()),
    pad(date.getSeconds()),
  ].join('_')
}

function csvField(text) {
  if (/[",\n]/.test(text)) return `"${text.replaceAll('"', '""')}"`
  return text
}

function download() {
  const lines = [headers.value.map((header) => csvField(header.title))]
  displayRows.value.forEach((row) => {
    lines.push(headers.value.map((header) => csvField(row[header.key])))
  })
  const blob = new Blob([lines.map((line) => line.join(',')).join('\n')], {
    type: 'text/csv',
  })
  saveBlob(blob, `${fileTimestamp(new Date())}.csv`)
}

// DataViewer calls receive() to feed this component data
defineExpose({ receive, reset })
</script>

<style scoped>
.item-table {
  font-family: 'Courier New', Courier, monospace;
}
</style>
