<!--
# Copyright 2022 Ball Aerospace & Technologies Corp.
# All Rights Reserved.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
# See LICENSE.md for more details.

# Modified by OpenC3, Inc.
# All changes Copyright 2026, OpenC3, Inc.
# All Rights Reserved
#
# This file may also be used under the terms of a commercial license
# if purchased from OpenC3, Inc.
-->

<template>
  <v-card class="d-flex flex-column h-100">
    <v-card-title class="d-flex align-center">
      <v-btn
        class="mx-2"
        icon="mdi-download"
        variant="text"
        density="compact"
        data-test="download-log"
        aria-label="Download Log"
        @click="downloadLog"
      />
      Script Messages
      <v-spacer />
      <v-select
        v-model="messageOrder"
        density="compact"
        hide-details
        variant="outlined"
        :items="messageOrderOptions"
        class="mr-2"
        style="max-width: 200px"
        data-test="message-order"
      />
      <v-spacer />
      <v-text-field
        v-model="search"
        label="Search"
        prepend-inner-icon="mdi-magnify"
        clearable
        variant="outlined"
        density="compact"
        single-line
        hide-details
        class="search"
        data-test="search-messages"
      />

      <v-btn
        class="mx-2"
        icon="mdi-delete-sweep"
        variant="text"
        density="compact"
        data-test="clear-log"
        aria-label="Clear Log"
        @click="clearLog"
      />
    </v-card-title>
    <!-- Virtual so only the visible rows render, however large the message
         buffer (Edit > Message Buffer Size) is -->
    <v-card-text class="flex-grow-1 position-relative" style="min-height: 0">
      <v-data-table-virtual
        id="script-log-messages"
        class="message-table"
        :headers="headers"
        :items="messages"
        :search="search"
        height="100%"
        fixed-header
        density="compact"
        data-test="output-messages"
      >
        <template #item.message="{ item }">
          <div :class="messageClass(item.message)">{{ item.message }}</div>
        </template>
      </v-data-table-virtual>
    </v-card-text>
  </v-card>
</template>

<script setup>
import { ref, watch, inject } from 'vue'
import { format } from 'date-fns'

const messages = defineModel({ type: Array, required: true })
const emit = defineEmits(['sort'])

const dialog = inject('dialog')

const search = ref('')
const headers = [{ title: 'Message', value: 'message', sortable: false }]
const messageOrderOptions = ['Newest on Top', 'Newest on Bottom']
const messageOrder = ref('Newest on Top')

watch(messageOrder, (newValue) => {
  emit('sort', newValue)
})

function messageClass(message) {
  if (
    message.match(/(CHECK|WAIT): .*(success|was within range.*) with value/)
  ) {
    return 'openc3-green'
  } else if (
    message.match(
      /(CHECK|WAIT): .*(failed|failed to be within range.*) with value/,
    )
  ) {
    return 'openc3-red'
  } else {
    return ''
  }
}

function downloadLog() {
  const output = messages.value.map((message) => message.message).join('\n')
  const blob = new Blob([output], {
    type: 'text/plain',
  })
  // Make a link and then 'click' on it to start the download
  const link = document.createElement('a')
  link.href = URL.createObjectURL(blob)
  link.setAttribute(
    'download',
    format(Date.now(), 'yyyy_MM_dd_HH_mm_ss') + '_sr_message_log.txt',
  )
  link.click()
}

async function clearLog() {
  try {
    await dialog.confirm('Are you sure you want to clear the log?', {
      okText: 'Clear',
      cancelText: 'Cancel',
    })
    messages.value = []
  } catch (err) {
    // Canceling the dialog forces catch and sets err to true
  }
}
</script>

<style scoped>
/* The virtual table only virtualizes with a fixed height: Vuetify applies
   height to its inner wrapper, and 100% of an auto-height parent is auto, which
   renders every row. Absolute positioning gives it the card body's height. */
.message-table {
  position: absolute;
  inset: 0 16px;
}
</style>
