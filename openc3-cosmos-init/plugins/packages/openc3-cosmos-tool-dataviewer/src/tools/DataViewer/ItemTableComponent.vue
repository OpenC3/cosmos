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
    <v-row density="compact" class="mb-2 align-center">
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
          class="ml-4"
          density="compact"
          color="primary"
          hide-details
          data-test="item-table-only-changes"
        />
      </v-col>
      <v-col cols="auto">
        <v-menu :close-on-content-click="false">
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
          <v-card width="320">
            <v-card-title>Display settings</v-card-title>
            <v-card-text class="pb-0">
              <div class="text-label-medium">Columns</div>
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
            </v-card-text>
            <!-- A separate menu so a long list of items doesn't crowd the
              settings. The settings open at the right edge of the screen so
              the items open to the left. -->
            <v-menu :close-on-content-click="false" location="start top">
              <template #activator="{ props: itemsMenuProps }">
                <v-list-item
                  v-bind="itemsMenuProps"
                  title="Show items"
                  prepend-icon="mdi-chevron-left"
                  data-test="item-table-settings-items"
                >
                  <template #append>
                    <span class="text-body-small text-medium-emphasis">
                      {{ shownColumns.length }} of {{ columns.length }}
                    </span>
                  </template>
                </v-list-item>
              </template>
              <v-card width="280" data-test="item-table-settings-items-menu">
                <v-card-title>Items</v-card-title>
                <v-text-field
                  v-if="itemOptions.length > 10"
                  v-model="itemFilter"
                  placeholder="Filter"
                  prepend-inner-icon="mdi-magnify"
                  clearable
                  variant="outlined"
                  density="compact"
                  single-line
                  hide-details
                  class="mx-4 mb-2"
                  data-test="item-table-settings-items-filter"
                />
                <v-list density="compact" class="py-0">
                  <v-list-item
                    title="Show all"
                    data-test="item-table-settings-items-all"
                    @click="toggleAllItems"
                  >
                    <template #prepend>
                      <v-checkbox-btn
                        :model-value="filteredShownCount > 0"
                        :indeterminate="
                          filteredShownCount > 0 &&
                          filteredShownCount < filteredItemOptions.length
                        "
                        density="compact"
                        color="primary"
                      />
                    </template>
                  </v-list-item>
                </v-list>
                <v-divider />
                <v-list density="compact" max-height="360" class="py-0">
                  <v-list-item
                    v-for="option in filteredItemOptions"
                    :key="option.key"
                    :title="option.name"
                    :subtitle="option.source"
                    data-test="item-table-settings-item"
                    @click="toggleItem(option.key)"
                  >
                    <template #prepend>
                      <v-checkbox-btn
                        :model-value="
                          !currentConfig.hiddenItems.includes(option.key)
                        "
                        density="compact"
                        color="primary"
                      />
                    </template>
                  </v-list-item>
                  <v-list-item
                    v-if="filteredItemOptions.length === 0"
                    title="No matching items"
                    disabled
                  />
                </v-list>
              </v-card>
            </v-menu>
            <v-divider class="mt-2" />
            <v-card-text>
              <div class="text-label-medium">Rows</div>
              <v-radio-group
                v-model="currentConfig.newestAtTop"
                label="Print newest on"
                density="compact"
                inline
                hide-details
              >
                <v-radio
                  label="Top"
                  :value="true"
                  class="mr-4"
                  data-test="item-table-settings-newest-top"
                />
                <v-radio
                  label="Bottom"
                  :value="false"
                  data-test="item-table-settings-newest-bottom"
                />
              </v-radio-group>
              <v-number-input
                v-model="currentConfig.history"
                control-variant="stacked"
                label="History Buffer"
                :min="1"
                :rules="[rules.required]"
                density="compact"
                class="mt-4"
                data-test="item-table-settings-history"
              />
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
          :class="{
            blink: paused,
          }"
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

const DEFAULT_HISTORY = 1000
const currentConfig = reactive({
  history: DEFAULT_HISTORY,
  showTimestamp: true, // Packet time
  showReceivedTime: false,
  onlyChanges: false,
  newestAtTop: true,
  // Keys of the items not shown. Storing the hidden items rather than the
  // shown ones means items added to the tab later are shown.
  hiddenItems: [],
  ...props.config,
})
// Key DataViewer sends each item's value under (see DataViewer itemKey)
function itemKey(item) {
  let key = `${item.mode}__${item.cmdOrTlm}__${item.targetName}__${item.packetName}__${item.itemName}`
  if (item.mode === 'DECOM') key += `__${item.valueType}`
  return key
}

// Forget items removed from the tab so adding one back shows it
const itemKeys = new Set(props.packets.map(itemKey))
currentConfig.hiddenItems = currentConfig.hiddenItems.filter((key) =>
  itemKeys.has(key),
)
// Configs saved while the History Buffer field was empty have a null history
if (!currentConfig.history || currentConfig.history < 1)
  currentConfig.history = DEFAULT_HISTORY
// :min="1" keeps the value at 1 or more but it's null while the field is
// empty, so keep trimming to and saving the last valid size until it's filled
let history = currentConfig.history
watch(
  currentConfig,
  (val) => {
    if (val.history >= 1) history = val.history
    emit('config', { ...val, history })
  },
  { deep: true, immediate: true },
)

const rules = {
  required: (value) => !!value || 'Required.',
}

// Rows are never modified once created so only the arrays need to be
// reactive. receive() replaces rows.value once per batch.
const rows = shallowRef([]) // Oldest first
const pausedRows = shallowRef([])
// Row with the last change of each item, by item key. Only show changes keeps
// these after they leave the History Buffer so items that stopped changing
// still show their current value.
const lastChangeRows = shallowRef({})
const pausedLastChangeRows = shallowRef({})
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

// Number of items with each name. Items that share a name are labeled with
// their target, packet, and value type.
const nameCounts = computed(() => {
  const counts = {}
  props.packets.forEach((item) => {
    counts[item.itemName] = (counts[item.itemName] || 0) + 1
  })
  return counts
})

// AddComponentDialog only adds DECOM items so there's always a valueType
function itemSource(item) {
  return `${item.targetName} ${item.packetName} (${item.valueType})`
}

const columns = computed(() => {
  return props.packets.map((item) => {
    // Use the short item name unless it's ambiguous
    let title = item.itemName
    if (nameCounts.value[item.itemName] > 1) {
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

const shownColumns = computed(() =>
  columns.value.filter(
    (column) => !currentConfig.hiddenItems.includes(column.key),
  ),
)

// The Show items menu lists the short name and only shows where an item is
// from when the name is ambiguous, since the full name doesn't fit
const itemOptions = computed(() =>
  props.packets.map((item) => ({
    key: itemKey(item),
    name: item.itemName,
    source: nameCounts.value[item.itemName] > 1 ? itemSource(item) : null,
    filterText: `${item.itemName} ${itemSource(item)}`.toLowerCase(),
  })),
)
const itemFilter = ref(null)
const filteredItemOptions = computed(() => {
  if (!itemFilter.value) return itemOptions.value
  const text = itemFilter.value.toLowerCase()
  return itemOptions.value.filter((option) => option.filterText.includes(text))
})
const filteredShownCount = computed(
  () =>
    filteredItemOptions.value.filter(
      (option) => !currentConfig.hiddenItems.includes(option.key),
    ).length,
)

function toggleItem(key) {
  if (currentConfig.hiddenItems.includes(key)) {
    currentConfig.hiddenItems = currentConfig.hiddenItems.filter(
      (hidden) => hidden !== key,
    )
  } else {
    currentConfig.hiddenItems = [...currentConfig.hiddenItems, key]
  }
}

// Show all applies to the filtered items. It hides them when they're all
// shown and otherwise shows them.
function toggleAllItems() {
  const keys = filteredItemOptions.value.map((option) => option.key)
  const hidden = currentConfig.hiddenItems.filter((key) => !keys.includes(key))
  if (filteredShownCount.value === keys.length) {
    hidden.push(...keys)
  }
  currentConfig.hiddenItems = hidden
}

const headers = computed(() => {
  const result = []
  // Not sortable like the item columns so the table and download have the
  // same row order, which the newest on top setting controls
  if (currentConfig.showTimestamp) {
    result.push({ title: 'PACKET TIME', key: '__packet_time', sortable: false })
  }
  if (currentConfig.showReceivedTime) {
    result.push({
      title: 'RECEIVED TIME',
      key: '__received_time',
      sortable: false,
    })
  }
  return result.concat(shownColumns.value)
})

const displayRows = computed(() => {
  let result = paused.value ? pausedRows.value : rows.value
  if (currentConfig.onlyChanges) {
    // A change to a hidden item would show a row that looks unchanged
    const keys = new Set(shownColumns.value.map((column) => column.key))
    const changes = paused.value
      ? pausedLastChangeRows.value
      : lastChangeRows.value
    const firstId = result.length > 0 ? result[0].id : rowId
    const trimmed = [
      ...new Set([...keys].map((key) => changes[key]).filter(Boolean)),
    ]
      .filter((row) => row.id < firstId)
      .sort((a, b) => a.id - b.id)
    result = trimmed
      .concat(result)
      .filter((row) => row.__changedKeys.some((key) => keys.has(key)))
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
  if (val) {
    pausedRows.value = rows.value
    pausedLastChangeRows.value = lastChangeRows.value
  }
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
  const changes = { ...lastChangeRows.value }
  const newRows = data.map((entry) => {
    const changedKeys = []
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
      if (lastValues[key] !== text) changedKeys.push(key)
      lastValues[key] = text
      row[key] = text
    })
    // Keep every row so toggling "Only show changes" or hiding an item
    // also applies to the rows already in the table
    row.__changedKeys = changedKeys
    changedKeys.forEach((key) => (changes[key] = row))
    return row
  })
  lastChangeRows.value = changes
  // Trim here rather than when the setting changes so editing the
  // History Buffer field doesn't throw away rows
  rows.value = rows.value.concat(newRows).slice(-history)
}

// DataViewer calls reset() on start so the first row of a new run is
// compared against nothing rather than the previous run's last values
function reset() {
  lastValues = {}
  lastChangeRows.value = {}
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
  if (/[",\r\n]/.test(text)) return `"${text.replaceAll('"', '""')}"`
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
