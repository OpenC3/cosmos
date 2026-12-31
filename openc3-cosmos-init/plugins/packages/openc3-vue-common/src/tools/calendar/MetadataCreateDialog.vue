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
  <div>
    <v-dialog v-model="show" persistent width="600" @keydown.esc="clearHandler">
      <v-card>
        <v-toolbar height="24">
          <v-spacer />
          <span v-if="metadata">Update Metadata</span>
          <span v-else>Create Metadata</span>
          <v-spacer />
          <v-btn
            icon="mdi-close-box"
            variant="text"
            density="compact"
            data-test="close-metadata-icon"
            @click="clearHandler"
          />
        </v-toolbar>
        <v-stepper
          v-model="dialogStep"
          editable
          :items="['Metadata Times', 'Metadata Input']"
        >
          <template v-if="dialogStep === 2" #actions>
            <v-row class="ma-0 px-6 pb-4">
              <v-btn variant="text" @click="() => (dialogStep -= 1)">
                Previous
              </v-btn>
              <v-spacer />
              <v-btn variant="outlined" class="mr-4" @click="clearHandler">
                Cancel
              </v-btn>
              <v-btn
                type="submit"
                color="primary"
                :disabled="!!typeError"
                @click.prevent="submitHandler"
              >
                Ok
              </v-btn>
            </v-row>
          </template>

          <template #item.1>
            <v-card-text>
              <div class="pa-2">
                <color-select-form v-model="color" />
                <v-row density="compact">
                  <v-text-field
                    v-model="startDate"
                    type="date"
                    label="Start Date"
                    class="mx-1"
                    :rules="[rules.required]"
                    data-test="metadata-start-date"
                  />
                  <OpenC3TimePicker
                    v-model="startTime"
                    label="Start Time"
                    text-field-class="mx-1"
                    :rules="[rules.required]"
                    data-test="metadata-start-time"
                  />
                </v-row>
              </div>
            </v-card-text>
          </template>

          <template #item.2>
            <v-card-text>
              <div class="pa-2">
                <div style="min-height: 200px">
                  <metadata-input-form v-model="metadataVals" />
                </div>
                <v-row v-show="typeError">
                  <span class="ma-2 text-red" v-text="typeError" />
                </v-row>
              </div>
            </v-card-text>
          </template>
        </v-stepper>
      </v-card>
    </v-dialog>
  </div>
</template>

<script>
import { Api } from '@openc3/js-common/services'
import { TimeFilters } from '@/util'
import OpenC3TimePicker from '@/components/OpenC3TimePicker.vue'
import ColorSelectForm from './ColorSelectForm.vue'
import CreateDialog from './CreateDialog'
import MetadataInputForm from './MetadataInputForm.vue'

export default {
  components: {
    ColorSelectForm,
    MetadataInputForm,
    OpenC3TimePicker,
  },
  mixins: [CreateDialog, TimeFilters],
  props: {
    modelValue: Boolean,
    metadata: {
      type: Object,
      default: null,
    },
  },
  emits: ['update:modelValue', 'update'],
  data() {
    return {
      dialogStep: 1,
      color: '#003784',
      metadataVals: [],
      rules: {
        required: (value) => !!value || 'Required',
      },
    }
  },
  computed: {
    typeError: function () {
      if (!this.color) {
        return 'A color is required.'
      }
      if (this.metadataVals.length < 1) {
        return 'Please enter a value in the metadata table.'
      }
      const emptyKeyValue = this.metadataVals.find(
        (meta) => meta.key === '' || meta.value === '',
      )
      if (emptyKeyValue) {
        return 'Missing or empty key, value in the metadata table.'
      }
      return null
    },
    show: {
      get() {
        return this.modelValue
      },
      set(value) {
        this.$emit('update:modelValue', value)
      },
    },
  },
  mounted: function () {
    this.updateValues()
  },
  methods: {
    updateValues: function () {
      this.dialogStep = 1
      if (this.metadata) {
        const sDate = new Date(this.metadata.start * 1000)
        this.startDate = this.formatDate(sDate, this.timeZone)
        this.startTime = this.formatTimeHMS(sDate, this.timeZone)
        this.color = this.metadata.color
        this.metadataVals = Object.keys(this.metadata.metadata).map((k) => {
          return { key: k, value: this.metadata.metadata[k] }
        })
      } else {
        this.calcStartDateTime()
        this.color = '#003784'
        this.metadataVals = []
      }
    },
    clearHandler: function () {
      this.show = !this.show
    },
    async submitHandler() {
      const color = this.color
      const metadata = this.metadataVals.reduce((result, element) => {
        result[element.key] = element.value
        return result
      }, {})
      const data = { color, metadata }
      if (this.timeZone === 'local') {
        data.start = new Date(
          this.startDate + ' ' + this.startTime,
        ).toISOString()
      } else {
        data.start = new Date(
          this.startDate + ' ' + this.startTime + 'Z',
        ).toISOString()
      }
      try {
        let response
        if (this.metadata) {
          response = await Api.put(
            `/openc3-api/metadata/${this.metadata.start}`,
            {
              data,
            },
          )
          this.$notify.normal({
            title: 'Updated Metadata',
            body: `Metadata updated: (${response.data.start})`,
          })
        } else {
          response = await Api.post('/openc3-api/metadata', {
            data,
          })
          this.$notify.normal({
            title: 'Created new Metadata',
            body: `Metadata: (${response.data.start})`,
          })
        }
        this.$emit('update', response.data)
        this.show = !this.show
      } catch (error) {
        this.errorHandler(error)
      }
      // We don't do the $emit or set show here because it has to be in the callback
    },
    // Only one metadata entry can exist per second, so a start that duplicates
    // an existing entry comes back as a 409. Notify and leave the dialog open
    // (the start time is the thing the user has to change) rather than failing
    // silently, which looks like the Ok button simply did nothing.
    errorHandler: function (error) {
      const message = error.response?.data?.message || error
      this.$notify.serious({
        title: 'Error',
        body: `Failed to save metadata due to ${message}`,
      })
    },
  },
}
</script>

<style scoped>
.v-stepper--vertical .v-stepper__content {
  width: auto;
  margin: 0px 0px 0px 36px;
  padding: 0px;
}
</style>
