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
  <v-dialog
    v-model="show"
    persistent
    scrollable
    :width="bucketFile ? '85vw' : 600"
    @keydown.esc="cancelHandler"
  >
    <v-card>
      <v-toolbar height="24">
        <v-spacer />
        <span class="text" v-text="title" />
        <v-spacer />
      </v-toolbar>
      <div class="pa-2" style="max-height: 60vh; overflow: auto">
        <v-card-text class="text">
          <v-row v-if="subtitle" class="mb-2">
            <v-card-subtitle>{{ subtitle }}</v-card-subtitle>
          </v-row>
          <v-row class="mt-1">
            <span v-text="message" />
          </v-row>
          <v-row v-if="description" class="mt-4">
            <span>Description: {{ description }}</span>
          </v-row>
          <v-row v-if="hazardous" class="mt-4">
            <span
              class="openc3-yellow font-weight-bold"
              data-test="hazardous-description"
            >
              <v-icon class="mr-1">mdi-alert</v-icon>
              Hazardous: {{ hazardous }}
            </span>
          </v-row>
          <v-row v-if="details" class="mt-3">
            <span v-text="details" />
          </v-row>
        </v-card-text>
      </div>
      <div v-if="bucketFile" class="px-4 pb-2">
        <div class="text-caption text-medium-emphasis mb-1">
          {{ bucketFile }}
        </div>
        <v-progress-linear v-if="fileLoading" indeterminate />
        <div
          v-else-if="fileError"
          class="openc3-red"
          data-test="prompt-bucket-file-error"
        >
          {{ fileError }}
        </div>
        <pre
          v-else
          class="bucket-file"
          data-test="prompt-bucket-file"
          v-text="fileContent"
        />
      </div>
      <div v-if="layout === 'combo'">
        <v-row class="ma-2">
          <v-select
            v-model="selectedItem"
            label="Select"
            color="secondary"
            variant="outlined"
            density="compact"
            hide-details
            class="ma-1"
            data-test="prompt-select"
            :items="buttons"
            :multiple="multiple === true"
            @update:model-value="selectOkDisabled = false"
          />
        </v-row>
        <v-card-actions class="px-2">
          <v-spacer />
          <v-btn
            variant="outlined"
            data-test="prompt-cancel"
            @click="cancelHandler"
          >
            Cancel
          </v-btn>
          <v-btn
            variant="flat"
            data-test="prompt-ok"
            :disabled="selectOkDisabled"
            @click="submitHandler"
          >
            Ok
          </v-btn>
        </v-card-actions>
      </div>
      <div v-else-if="layout === 'check'">
        <v-row class="ma-2">
          <v-col>
            <v-checkbox
              v-for="(button, index) in buttons"
              :key="index"
              v-model="checkedItems"
              :label="button.title"
              :value="button.value"
              color="secondary"
              density="compact"
              hide-details
              :data-test="`prompt-check-${button.value}`"
            />
          </v-col>
        </v-row>
        <v-card-actions class="px-2">
          <v-spacer />
          <v-btn
            variant="outlined"
            data-test="prompt-cancel"
            @click="cancelHandler"
          >
            Cancel
          </v-btn>
          <v-btn
            variant="flat"
            data-test="prompt-ok"
            :disabled="checkedItems.length === 0"
            @click="submitChecked"
          >
            Ok
          </v-btn>
        </v-card-actions>
      </div>
      <div v-else>
        <v-card-actions :class="layoutClass">
          <v-spacer v-if="layout !== 'vertical'" />
          <v-btn
            variant="outlined"
            data-test="prompt-cancel"
            @click="cancelHandler"
          >
            Cancel
          </v-btn>
          <div v-for="(button, index) in buttons" :key="index">
            <v-btn
              variant="flat"
              :data-test="`prompt-${button.text}`"
              @click="submitWrapper(button.value)"
            >
              {{ button.text }}
            </v-btn>
          </div>
        </v-card-actions>
      </div>
    </v-card>
  </v-dialog>
</template>

<script setup>
import { ref, computed, onMounted } from 'vue'
import { Api } from '@openc3/js-common/services'
import { bucketFileUrl, decodeBase64Text } from '../bucketFile.js'

const props = defineProps({
  title: {
    type: String,
    default: 'Prompt Dialog',
  },
  subtitle: {
    type: String,
    default: '',
  },
  message: {
    type: String,
    required: true,
  },
  details: {
    type: String,
    default: '',
  },
  description: {
    type: String,
    default: '',
  },
  hazardous: {
    type: String,
    default: '',
  },
  // "BUCKET/path/to/file" of a text file to display preformatted
  bucketFile: {
    type: String,
    default: '',
  },
  buttons: {
    type: Array,
    default: () => [],
  },
  layout: {
    type: String,
    default: 'horizontal',
    validator(value) {
      // 'combo' for ComboBox, or 'check' for CheckBox
      return ['horizontal', 'vertical', 'combo', 'check'].includes(value)
    },
  },
  multiple: {
    type: Boolean,
    default: false,
    required: false,
  },
})

const show = defineModel({ type: Boolean, required: true })
const emit = defineEmits(['response'])
const checkedItems = ref([])

const selectOkDisabled = ref(true)
const selectedItem = ref(null)

const fileContent = ref('')
const fileError = ref('')
const fileLoading = ref(false)

async function loadBucketFile() {
  fileLoading.value = true
  try {
    const response = await Api.get(bucketFileUrl(props.bucketFile))
    fileContent.value = decodeBase64Text(response.data.contents)
  } catch (error) {
    const message = error.response?.data?.message || error.message || error
    fileError.value = `Unable to load ${props.bucketFile}: ${message}`
  } finally {
    fileLoading.value = false
  }
}

onMounted(() => {
  if (props.bucketFile) {
    void loadBucketFile() // Reports its own errors
  }
})

const layoutClass = computed(() => {
  const layout = 'px-2 d-flex align-start'
  if (props.layout === 'vertical') {
    return `${layout} flex-column prompt-buttons-vertical`
  } else {
    return `${layout} flex-row flex-wrap prompt-buttons-horizontal`
  }
})

function submitWrapper(output) {
  selectedItem.value = output
  submitHandler()
}

function submitHandler() {
  emit('response', selectedItem.value)
}

function submitChecked() {
  emit('response', checkedItems.value)
}

function cancelHandler() {
  // Emit a unique value that indicates cancel was clicked so that the caller
  // can differentiate between cancel and a button with the text 'Cancel'
  emit('response', 'COSMOS__CANCEL')
}
</script>

<style scoped>
.v-card__subtitle {
  padding: 0;
  padding-bottom: 10px;
}

.text {
  font-size: 1rem;
  white-space: pre-line;
}

.bucket-file {
  font-family: monospace;
  font-size: 0.875rem;
  white-space: pre;
  overflow: auto;
  max-height: 60vh;
  padding: 8px;
  border: 1px solid rgba(var(--v-border-color), var(--v-border-opacity));
  border-radius: 4px;
}

.prompt-buttons-vertical {
  max-height: 50vh;
  overflow-y: auto;
}

.prompt-buttons-horizontal {
  max-height: 50vh;
  overflow-y: auto;
  gap: 8px;
}
</style>
