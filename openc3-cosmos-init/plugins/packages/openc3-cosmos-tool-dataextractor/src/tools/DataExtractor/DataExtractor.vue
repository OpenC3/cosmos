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
    <v-card>
      <v-container>
        <v-row>
          <v-col>
            <v-text-field
              v-model="startDate"
              label="Start Date"
              type="date"
              :max="todaysDate"
              :rules="[rules.required]"
              data-test="start-date"
            />
          </v-col>
          <v-col>
            <OpenC3TimePicker
              v-model="startTime"
              label="Start Time"
              :rules="[rules.required]"
              data-test="start-time"
            />
          </v-col>
          <v-col>
            <v-text-field
              v-model="endDate"
              label="End Date"
              type="date"
              :max="todaysDate"
              :rules="[rules.required]"
              data-test="end-date"
            />
          </v-col>
          <v-col>
            <OpenC3TimePicker
              v-model="endTime"
              label="End Time"
              :rules="[rules.required]"
              data-test="end-time"
            />
          </v-col>
        </v-row>
        <v-row no-gutters>
          <v-col>
            <v-radio-group v-model="cmdOrTlm" inline hide-details class="mt-0">
              <v-radio label="Command" value="cmd" data-test="cmd-radio" />
              <v-radio label="Telemetry" value="tlm" data-test="tlm-radio" />
            </v-radio-group>
          </v-col>
          <v-col>
            <!-- Selects which timestamp the start / end times apply to and the TIME column contains -->
            <v-radio-group
              v-model="timeType"
              inline
              hide-details
              class="mt-0"
              data-test="time-type"
            >
              <v-radio
                label="Packet Time"
                value="PACKET"
                data-test="packet-time-radio"
              />
              <v-radio
                label="Received Time"
                value="RECEIVED"
                data-test="received-time-radio"
              />
            </v-radio-group>
          </v-col>
        </v-row>
        <v-row>
          <v-col>
            <target-packet-item-chooser
              button-text="Add Item"
              :mode="cmdOrTlm"
              :hidden="true"
              choose-item
              allow-all
              :allow-glob="allowWildcards"
              show-latest
              @add-item="addItem($event)"
            />
          </v-col>
        </v-row>
      </v-container>
      <v-toolbar class="pl-3">
        <v-progress-circular :model-value="progress" />
        &nbsp; Processed: {{ totalPacketsReceived }} packets,
        {{ totalItemsReceived }} items
        <v-spacer />
        <v-btn
          class="bg-primary"
          :disabled="items.length < 1"
          @click="processItems"
        >
          {{ processButtonText }}
        </v-btn>
        <v-spacer />
        <v-btn
          icon="mdi-pencil-box-multiple"
          variant="text"
          density="compact"
          :disabled="items.length < 1"
          data-test="editAll"
          aria-label="Edit All Items"
          @click="editAll = true"
        />
        <v-btn
          icon="mdi-delete-sweep"
          variant="text"
          density="compact"
          :disabled="items.length < 1"
          data-test="delete-all"
          aria-label="Delete All Items"
          @click="deleteAll"
        />
      </v-toolbar>
      <!-- <v-row no-gutters> -->
      <v-card width="100%">
        <v-card-title>
          Items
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
          />
        </v-card-title>
        <v-data-table
          v-model:items-per-page="itemsPerPage"
          :headers="headers"
          :items="items"
          :search="search"
          :items-per-page-options="[10, 20, 50, 100, -1]"
          multi-sort
          density="compact"
        >
          <template #item.edit="{ item }">
            <v-btn
              icon="mdi-pencil"
              variant="text"
              data-test="edit-row"
              aria-label="Edit Item"
              @click.stop="item.edit = true"
            />
            <v-dialog
              v-model="item.edit"
              max-width="600"
              persistent
              @keydown.esc="item.edit = false"
            >
              <v-card>
                <v-toolbar height="24">
                  <v-spacer />
                  <span> DataExtractor: Edit Item Mode </span>
                  <v-spacer />
                </v-toolbar>
                <v-card-text>
                  <v-row class="mt-3 title-font">
                    <v-col>
                      {{ getItemLabel(item) }}
                    </v-col>
                  </v-row>
                  <v-row>
                    <v-col>
                      <v-select
                        v-model="item.mode"
                        hide-details
                        :items="modes"
                        label="Mode"
                        variant="outlined"
                      />
                    </v-col>
                  </v-row>
                  <v-row>
                    <v-col>
                      <v-select
                        v-model="item.valueType"
                        hide-details
                        :items="valueTypes"
                        label="Value Type"
                        variant="outlined"
                      />
                    </v-col>
                  </v-row>
                  <v-row>
                    <v-col>
                      <v-select
                        v-model="item.reducedType"
                        hide-details
                        :items="reducedTypes"
                        label="Reduced Type"
                        variant="outlined"
                      />
                    </v-col>
                  </v-row>
                </v-card-text>
                <v-card-actions class="px-6 py-3">
                  <v-spacer />
                  <v-btn variant="flat" @click="item.edit = false">
                    Close
                  </v-btn>
                </v-card-actions>
              </v-card>
            </v-dialog>
          </template>
          <template #item.delete="{ item }">
            <v-btn
              icon="mdi-delete"
              variant="text"
              data-test="delete-row"
              aria-label="Delete Item"
              @click="deleteItem(item)"
            />
          </template>
        </v-data-table>
      </v-card>
    </v-card>
    <v-dialog
      v-model="editAll"
      max-width="600"
      persistent
      @keydown.esc="editAll = false"
    >
      <v-card>
        <v-toolbar height="24">
          <v-spacer />
          <span> DataExtractor: Edit All Items</span>
          <v-spacer />
        </v-toolbar>
        <v-card-text>
          <v-row class="mt-3">
            <v-col>
              This will change all items to the following data type!
            </v-col>
          </v-row>
          <v-row>
            <v-col>
              <v-select
                v-model="allItemMode"
                hide-details
                :items="modes"
                label="Mode"
                variant="outlined"
              />
            </v-col>
          </v-row>
          <v-row>
            <v-col>
              <v-select
                v-model="allItemValueType"
                hide-details
                :items="valueTypes"
                label="Value Type"
                variant="outlined"
              />
            </v-col>
          </v-row>
          <v-row>
            <v-col>
              <v-select
                v-model="allItemReducedType"
                hide-details
                :items="reducedTypes"
                label="Reduced Type"
                variant="outlined"
              />
            </v-col>
          </v-row>
        </v-card-text>
        <v-card-actions class="px-6 py-3">
          <v-spacer />
          <v-btn variant="outlined" @click="editAll = false"> Cancel </v-btn>
          <v-btn
            variant="flat"
            :disabled="!allItemValueType"
            @click="editAllItems()"
          >
            Ok
          </v-btn>
        </v-card-actions>
      </v-card>
    </v-dialog>
    <!-- Note we're using v-if here so it gets re-created each time and refreshes the list -->
    <open-config-dialog
      v-if="openConfig"
      v-model="openConfig"
      :config-key="configKey"
      @success="openConfiguration"
    />
    <!-- Note we're using v-if here so it gets re-created each time and refreshes the list -->
    <save-config-dialog
      v-if="saveConfig"
      v-model="saveConfig"
      :config-key="configKey"
      @success="saveConfiguration"
    />
  </div>
</template>

<script>
// Putting large data into Vue data section causes lots of overhead
let dataExtractorRawData = []

import {
  Api,
  Cable,
  OpenC3Api,
  logUnlessAuthRequired,
} from '@openc3/js-common/services'
import {
  Config,
  OpenC3TimePicker,
  OpenConfigDialog,
  SaveConfigDialog,
  TargetPacketItemChooser,
} from '@openc3/vue-common/components'
import { TimeFilters } from '@openc3/vue-common/util'
import { useToolHeader } from '@openc3/vue-common/composables'

export default {
  components: {
    OpenC3TimePicker,
    OpenConfigDialog,
    SaveConfigDialog,
    TargetPacketItemChooser,
  },
  mixins: [Config, TimeFilters],
  data() {
    return {
      title: 'Data Extractor',
      configKey: 'data_extractor',
      openConfig: false,
      saveConfig: false,
      api: null,
      timeZone: 'local',
      progress: 0,
      packetsReceived: 0,
      totalPacketsReceived: 0,
      itemsReceived: 0,
      totalItemsReceived: 0,
      processButtonText: 'Process',
      todaysDate: null,
      startDate: null,
      startTime: null,
      endTime: null,
      endDate: null,
      startDateTime: null,
      endDateTime: null,
      startDateTimeFilename: '',
      rules: {
        required: (value) => !!value || 'Required',
      },
      cmdOrTlm: 'tlm',
      timeType: 'PACKET',
      // timeType captured when an extraction starts so changing the selection
      // mid-extraction can't relabel the timestamps already requested
      activeTimeType: 'PACKET',
      items: [],
      search: '',
      headers: [
        { title: 'Target', value: 'targetName' },
        { title: 'Packet', value: 'packetName' },
        { title: 'Item', value: 'itemName' },
        { title: 'Mode', value: 'mode' },
        { title: 'ValueType', value: 'valueType' },
        { title: 'ReducedType', value: 'reducedType' },
        { title: 'Edit', value: 'edit' },
        { title: 'Delete', value: 'delete' },
      ],
      itemsPerPage: 20,
      columnMap: {},
      delimiter: ',',
      columnMode: 'normal',
      fileCount: 0,
      skipIgnored: true,
      fillDown: false,
      matlabHeader: false,
      uniqueOnly: false,
      allowWildcards: false,
      keyMap: {},
      modes: ['DECOM', 'REDUCED_MINUTE', 'REDUCED_HOUR', 'REDUCED_DAY'],
      valueTypes: ['CONVERTED', 'RAW', 'FORMATTED'],
      reducedTypes: ['SAMPLE', 'MIN', 'MAX', 'AVG', 'STDDEV'],
      editAll: false,
      allItemMode: 'DECOM',
      allItemValueType: 'CONVERTED',
      allItemReducedType: 'SAMPLE',
      // uniqueIgnoreOptions: ['NO', 'YES'],
      cable: new Cable(),
      subscription: null,
      enterprise: false,
    }
  },
  computed: {
    hasCommands: function () {
      return this.items.some((item) => item.cmdOrTlm === 'CMD')
    },
    menus: function () {
      return [
        {
          label: 'File',
          items: [
            {
              label: 'Open Configuration',
              icon: 'mdi-folder-open',
              command: () => {
                this.openConfig = true
              },
            },
            {
              label: 'Save Configuration',
              icon: 'mdi-content-save',
              command: () => {
                this.saveConfig = true
              },
            },
            {
              label: 'Reset Configuration',
              icon: 'mdi-monitor-shimmer',
              command: () => {
                this.resetConfig()
                this.resetConfigBase()
              },
            },
            {
              divider: true,
            },
            {
              radioGroup: true,
              value: this.delimiter,
              command: (value) => {
                this.delimiter = value
              },
              choices: [
                {
                  label: 'Comma Delimited',
                  value: ',',
                },
                {
                  label: 'Tab Delimited',
                  value: '\t',
                },
              ],
            },
          ],
        },
        {
          label: 'Mode',
          // radioGroup: 'Normal Columns', // Default radio selected
          items: [
            // TODO: Currently unimplemented
            // {
            //   label: 'Skip Ignored on Add',
            //   checkbox: true,
            //   checked: true, // Skip Ignored is the default
            //   command: () => {
            //     this.skipIgnored = !this.skipIgnored
            //   },
            // },
            // {
            //   divider: true,
            // },
            {
              label: 'Fill Down',
              checkbox: true,
              checked: this.fillDown,
              command: () => {
                this.fillDown = !this.fillDown
              },
            },
            {
              label: 'Matlab Header',
              checkbox: true,
              checked: this.matlabHeader,
              command: (item) => {
                this.matlabHeader = !this.matlabHeader
              },
            },
            {
              label: 'Unique Only',
              checkbox: true,
              checked: this.uniqueOnly,
              command: (item) => {
                this.uniqueOnly = !this.uniqueOnly
              },
            },
            {
              label: 'Allow Wildcards',
              checkbox: true,
              checked: this.allowWildcards,
              command: () => {
                this.allowWildcards = !this.allowWildcards
              },
            },
            {
              divider: true,
            },
            {
              radioGroup: true,
              value: this.columnMode,
              command: (value) => {
                this.columnMode = value
              },
              choices: [
                {
                  label: 'Normal Columns',
                  value: 'normal',
                },
                {
                  label: 'Full Column Names',
                  value: 'full',
                },
              ],
            },
          ],
        },
      ]
    },
    currentConfig: function () {
      return {
        delimiter: this.delimiter,
        fillDown: this.fillDown,
        matlabHeader: this.matlabHeader,
        uniqueOnly: this.uniqueOnly,
        allowWildcards: this.allowWildcards,
        columnMode: this.columnMode,
        cmdOrTlm: this.cmdOrTlm,
        timeType: this.timeType,
        items: this.items,
        itemsPerPage: this.itemsPerPage,
      }
    },
  },
  watch: {
    delimiter: function () {
      this.saveDefaultConfig(this.currentConfig)
    },
    fillDown: function () {
      this.saveDefaultConfig(this.currentConfig)
    },
    matlabHeader: function () {
      this.saveDefaultConfig(this.currentConfig)
    },
    uniqueOnly: function () {
      this.saveDefaultConfig(this.currentConfig)
    },
    allowWildcards: function () {
      this.saveDefaultConfig(this.currentConfig)
    },
    columnNode: function () {
      this.saveDefaultConfig(this.currentConfig)
    },
    timeType: function () {
      this.saveDefaultConfig(this.currentConfig)
    },
    cmdOrTlm: function () {
      if (this.items.length === 0) {
        this.saveDefaultConfig(this.currentConfig)
      } else {
        // Setting this.items will trigger a saveDefaultConfig() in the handler below
        this.items = []
      }
    },
    items: {
      handler: function () {
        this.saveDefaultConfig(this.currentConfig)
      },
      deep: true,
    },
    itemsPerPage: function () {
      this.saveDefaultConfig(this.currentConfig)
    },
  },
  async created() {
    useToolHeader({ title: () => this.title, menus: () => this.menus })
    this.api = new OpenC3Api()
    await this.api
      .get_setting('time_zone')
      .then((response) => {
        if (response) {
          this.timeZone = response
        }
      })
      .catch((error) => {
        // Do nothing
      })
    await Api.get('/openc3-api/info').then((response) => {
      if (response.data.enterprise) {
        this.enterprise = true
      }
    })
    let now = new Date()
    this.todaysDate = this.formatDate(now, this.timeZone)
    this.startDate = this.formatDate(now - 3600000, this.timeZone) // last hr data
    this.startTime = this.formatTimeHMS(now - 3600000, this.timeZone) // last hr data
    this.endTime = this.formatTimeHMS(now, this.timeZone)
    this.endDate = this.formatDate(now, this.timeZone)
  },
  mounted: function () {
    // Called like /tools/dataextractor?config=config
    if (this.$route.query && this.$route.query.config) {
      this.openConfiguration(this.$route.query.config, true) // routed
    } else {
      let config = this.loadDefaultConfig()
      // Only apply the config if it's not an empty object (config does not exist)
      if (JSON.stringify(config) !== '{}') {
        this.applyConfig(config)
      }
    }
  },
  unmounted: function () {
    if (this.subscription) {
      this.subscription.unsubscribe()
    }
    this.cable.disconnect()
  },
  methods: {
    resetConfig: function () {
      this.delimiter = ','
      this.fillDown = false
      this.matlabHeader = false
      this.uniqueOnly = false
      this.allowWildcards = false
      this.columnMode = 'normal'
      let now = new Date()
      this.startDate = this.formatDate(now - 3600000, this.timeZone) // last hr data
      this.startTime = this.formatTimeHMS(now - 3600000, this.timeZone) // last hr data
      this.endTime = this.formatTimeHMS(now, this.timeZone)
      this.endDate = this.formatDate(now, this.timeZone)
      this.cmdOrTlm = 'tlm'
      this.timeType = 'PACKET'
      this.items = []
      this.itemsPerPage = 20
      this.applyConfig(this.currentConfig)
    },
    applyConfig: function (config) {
      this.delimiter = config.delimiter || ','
      this.menus[0].radioGroup =
        this.delimiter === ',' ? 'Comma Delimited' : 'Tab Delimited'
      this.fillDown = config.fillDown
      this.menus[1].items[0].checked = this.fillDown || false
      this.matlabHeader = config.matlabHeader
      this.menus[1].items[1].checked = this.matlabHeader || false
      this.uniqueOnly = config.uniqueOnly
      this.menus[1].items[2].checked = this.uniqueOnly || false
      this.allowWildcards = config.allowWildcards
      this.menus[1].items[3].checked = this.allowWildcards || false
      this.columnMode = config.columnMode
      this.menus[1].radioGroup =
        this.columnMode === 'normal' ? 'Normal Columns' : 'Full Column Names'
      this.cmdOrTlm = config.cmdOrTlm
      // Configs saved before the time type existed used packet time
      this.timeType = config.timeType || 'PACKET'
      this.items = config.items
      this.itemsPerPage = config.itemsPerPage
    },
    openConfiguration: function (name, routed = false) {
      this.openConfigBase(name, routed, (config) => {
        this.applyConfig(config)
        this.startDate = config.startDate
        this.startTime = config.startTime
        this.endTime = config.endTime
        this.endDate = config.endDate
        this.saveDefaultConfig(this.currentConfig)
      })
    },
    saveConfiguration: function (name) {
      let config = this.currentConfig
      config.startDate = this.startDate
      config.startTime = this.startTime
      config.endTime = this.endTime
      config.endDate = this.endDate
      this.saveConfigBase(name, config)
    },
    addItem: function (item) {
      // Traditional for loop so we can return if we find a match
      for (const listItem of this.items) {
        if (
          listItem.itemName === item.itemName &&
          listItem.packetName === item.packetName &&
          listItem.targetName === item.targetName &&
          listItem.valueType === 'CONVERTED' &&
          listItem.reducedType === 'SAMPLE' &&
          listItem.mode === 'DECOM'
        ) {
          this.$notify.caution({
            body: 'This item has already been added!',
          })
          return
        }
      }
      item.cmdOrTlm = this.cmdOrTlm.toUpperCase()
      item.edit = false
      item.valueType = 'CONVERTED'
      item.reducedType = 'SAMPLE'
      item.mode = 'DECOM'
      // item.uniqueIgnoreAdd = 'NO'
      this.items.push(item)
    },
    deleteItem: function (item) {
      let index = this.items.indexOf(item)
      this.items.splice(index, 1)
    },
    deleteAll: function () {
      this.items = []
    },
    editAllItems: function () {
      this.editAll = false
      for (let item of this.items) {
        item.mode = this.allItemMode
        item.valueType = this.allItemValueType
        item.reducedType = this.allItemReducedType
      }
    },
    getItemLabel: function (item) {
      let label = [`${item.targetName} - ${item.packetName} - ${item.itemName}`]
      if (item.mode !== 'DECOM') {
        label.push(`{ ${item.mode} }`)
      }
      if (item.valueType !== 'CONVERTED') {
        label.push(`( ${item.valueType} )`)
      }
      if (item.reducedType !== 'SAMPLE') {
        label.push(`[ ${item.reducedType} ]`)
      }
      return label.join(' ')
    },
    setTimestamps: function () {
      this.startDateTimeFilename = this.startDate + '_' + this.startTime
      // Replace the colons, dashes and periods with underscores in the filename
      this.startDateTimeFilename = this.startDateTimeFilename.replace(
        /(:|-|\.)\s*/g,
        '_',
      )
      let startTemp
      let endTemp
      try {
        if (this.timeZone === 'local') {
          startTemp = new Date(this.startDate + ' ' + this.startTime)
          endTemp = new Date(this.endDate + ' ' + this.endTime)
        } else {
          startTemp = new Date(this.startDate + ' ' + this.startTime + 'Z')
          endTemp = new Date(this.endDate + ' ' + this.endTime + 'Z')
          this.startDateTimeFilename += '_UTC'
        }
      } catch (e) {
        return
      }
      this.startDateTime = startTemp.getTime() * 1_000_000
      this.endDateTime = endTemp.getTime() * 1_000_000
    },
    processItems: function () {
      // Check for a process in progress
      if (this.processButtonText === 'Cancel') {
        void this.finished()
        return
      }
      // Check for an empty time period
      this.setTimestamps()
      if (!this.startDateTime || !this.endDateTime) {
        this.$notify.caution({
          body: 'Invalid date/time selected!',
        })
        return
      }
      if (this.startDateTime === this.endDateTime) {
        this.$notify.caution({
          body: 'Start date/time is equal to end date/time!',
        })
        return
      }
      if (this.endDateTime - this.startDateTime < 0) {
        this.$notify.caution({
          body: 'Start date/time is greater then end date/time!',
        })
        return
      }
      // Check for a future End Time
      if (new Date(this.endDateTime / 1_000_000) > Date.now()) {
        this.$notify.caution({
          title: 'Note',
          body: `End date/time is greater than current date/time. Data will
            continue to stream in real-time until
            ${new Date(this.endDateTime / 1_000_000).toISOString()} is reached.`,
        })
      }

      this.progress = 0
      this.activeTimeType = this.timeType
      this.processButtonText = 'Cancel'
      // We're using the ActionCable implementation of AnyCable via mapping of events:
      // https://github.com/anycable/anycable-client/blob/master/packages/core/create-cable/index.js#L218
      // Here's the anycable lifecycle: https://github.com/anycable/anycable-client/blob/master/docs/lifecycle.md
      this.cable
        .createSubscription('StreamingChannel', window.openc3Scope, {
          received: (data) => this.received(data),
          connected: () => this.onConnected(),
          // The "disconnect" event is trigger when the connection was lost or the server disconnected the client.
          // disconnect maps to disconnected with allowReconnect: true
          // close maps to disconnected with allowReconnect: false
          disconnected: (data) => {
            // If allowReconnect is true it means we got a disconnect due to connection lost or server disconnect
            // If allowReconnect is false this is a normal server close or client close
            if (data.allowReconnect) {
              this.$notify.caution({
                body: 'OpenC3 backend connection disconnected.',
              })
            }
          },
          // close maps to rejected if there is an error
          rejected: () => {
            this.$notify.caution({
              body: 'OpenC3 backend connection rejected.',
            })
          },
        })
        .then((subscription) => {
          this.subscription = subscription
        })
    },
    resetAllVars: function () {
      this.fileCount = 0
      this.totalPacketsReceived = 0
      this.totalItemsReceived = 0
      this.columnHeaders = []
      this.columnMap = {}
      this.keyMap = {}
      this.resetPerFileVars()
    },
    resetPerFileVars: function () {
      dataExtractorRawData = []
      this.packetsReceived = 0
      this.itemsReceived = 0
    },
    onConnected: function () {
      this.resetAllVars()
      let items = []
      this.items.forEach((item, index) => {
        let key = `${item.mode}__${item.cmdOrTlm}__${item.targetName}__${item.packetName}__${item.itemName}__${item.valueType}`
        if (item.reducedType !== 'SAMPLE') {
          key = key + '__' + item.reducedType
        }
        let indexString = String(index)
        this.keyMap[indexString] = key
        items.push([key, indexString])
      })
      OpenC3Auth.updateToken(OpenC3Auth.defaultMinValidity)
        .then((refreshed) => {
          if (refreshed) {
            OpenC3Auth.setTokens()
          }
          this.subscription.perform('add', {
            scope: window.openc3Scope,
            token: localStorage.openc3Token,
            items: items,
            start_time: this.startDateTime,
            end_time: this.endDateTime,
            time_type: this.activeTimeType,
          })
        })
        // An AuthRequiredError means we have no token and are being redirected
        // to login, so don't try to subscribe. Anything else is unexpected and
        // still gets logged.
        .catch(logUnlessAuthRequired)
    },
    received: function (data) {
      this.cable.recordPing()
      if (data.error) {
        this.$notify.serious({
          body: data.error,
        })
        return
      }
      this.packetsReceived += data.length
      this.totalPacketsReceived += data.length
      // Initially we just build up the list of data
      if (data.length > 0) {
        // Get all the items present in the data to pass to buildHeaders
        let keys = new Set()
        for (let packet of data) {
          let packetKeys = Object.keys(packet)
          packetKeys.forEach(keys.add, keys)
          // Don't count metadata keys (__type, __time, COSMOS_EXTRA)
          let metadataCount = packetKeys.filter(
            (k) => k.startsWith('__') || k === 'COSMOS_EXTRA',
          ).length
          this.itemsReceived += packetKeys.length - metadataCount
          this.totalItemsReceived += packetKeys.length - metadataCount
        }
        keys.delete('__type')
        keys.delete('__time')
        keys.delete('COSMOS_EXTRA')
        this.buildHeaders([...keys])
        dataExtractorRawData.push(data)
        this.progress = Math.ceil(
          (100 * (data[0]['__time'] - this.startDateTime)) /
            (this.endDateTime - this.startDateTime),
        )

        let delimiterOverhead = this.columnHeaders.length * this.packetsReceived
        let estimatedSize = delimiterOverhead + this.itemsReceived * 8 // Assume average of 8 bytes per item
        if (estimatedSize > 100000000) {
          void this.createFile()
        }
      } else {
        void this.finished()
      }
      data = null
    },
    buildHeaders: function (itemKeys) {
      // Normal column mode has the target and packet listed for each item
      if (this.columnHeaders.length === 0 && this.columnMode === 'normal') {
        // __time holds the packet or received time depending on activeTimeType
        this.columnHeaders.push(
          this.activeTimeType === 'RECEIVED' ? 'RECEIVED_TIME' : 'TIME',
        )
        this.columnHeaders.push('TARGET')
        this.columnHeaders.push('PACKET')
        // Only add USERNAME and APPROVER columns for command data
        if (this.hasCommands) {
          this.columnHeaders.push('USERNAME')
          // APPROVER is only available in Enterprise
          if (this.enterprise) {
            this.columnHeaders.push('APPROVER')
          }
        }
      }
      itemKeys.forEach((item) => {
        if (item.slice(0, 2) === '__') return
        if (this.columnMap[item]) return
        this.columnMap[item] = this.columnHeaders.length // Uses short name
        item = this.keyMap[item] || item // Decode to full name (glob-expanded keys are already full)
        const [
          mode,
          cmdTlm,
          targetName,
          packetName,
          itemName,
          valueType,
          reducedType,
        ] = item.split('__')
        let name = itemName
        if (this.columnMode === 'full') {
          name = targetName + ' ' + packetName + ' ' + itemName
        }
        if (mode && mode !== 'DECOM') {
          name = name + ' {' + mode + '}'
        }
        if (valueType && valueType !== 'CONVERTED') {
          name = name + ' (' + valueType + ')'
        }
        if (reducedType) {
          name = name + ' [' + reducedType + ']'
        }
        this.columnHeaders.push(name)
      })
    },
    createFile: async function () {
      let rawData = dataExtractorRawData.flat()
      let columnHeaders = this.columnHeaders
      let columnMap = this.columnMap
      let outputFile = []
      this.resetPerFileVars()

      let headers = ''
      if (this.matlabHeader) {
        headers += '% '
      }
      headers += columnHeaders
        .map((h) => this.quoteField(h))
        .join(this.delimiter)
      outputFile.push(headers)

      // Sort everything by time so we can output in order
      await this.yieldToMain()
      rawData.sort((a, b) => a.__time - b.__time)
      await this.yieldToMain()

      let currentValues = []
      let row = []
      let previousRow = null
      let count = 0
      for (let packet of rawData) {
        // Flag tracks if anything has changed for uniqueOnly mode
        let changed = false

        // Start a new row with either the previous row data (fillDown) or a blank row
        if (this.fillDown && previousRow) {
          row = [...previousRow] // Copy the previous
        } else {
          row = []
        }

        // regularKey is any non-metadata key to get the targetName and packetName from
        let regularKey = ''

        // Get all the values from this packet
        Object.keys(packet).forEach((key) => {
          if (key.slice(0, 2) === '__' || key === 'COSMOS_EXTRA') return // Skip metadata

          // Update regularKey for use when we build the beginning of the row
          regularKey = key

          let columnIndex = columnMap[key]
          // Get the value and put it into the correct column
          if (typeof packet[key] === 'object') {
            if (packet[key] === null) {
              row[columnIndex] = ''
            } else if (Array.isArray(packet[key])) {
              row[columnIndex] = '[' + packet[key] + ']'
            } else {
              let rawVal = packet[key]['raw']
              if (Array.isArray(rawVal)) {
                let hexString = '0x'
                rawVal.forEach((val) => {
                  hexString += val.toString(16).padStart(2, '0').toUpperCase()
                })
                row[columnIndex] = hexString
              } else {
                row[columnIndex] = "'" + rawVal + "'"
              }
            }
          } else {
            row[columnIndex] = packet[key]
          }
          if (
            this.uniqueOnly &&
            currentValues[columnIndex] !== row[columnIndex]
          ) {
            changed = true
          }
          currentValues[columnIndex] = row[columnIndex]
        })

        // Copy row before pushing on target / packet names
        if (this.fillDown) {
          previousRow = [...row]
        }

        if (!this.uniqueOnly || changed) {
          // Normal column mode means each row has time / target name / packet name
          if (this.columnMode === 'normal') {
            regularKey = this.keyMap[regularKey] || regularKey // Decode to full name (glob-expanded keys are already full)
            const [
              mode,
              cmdTlm,
              targetName,
              packetName,
              itemName,
              valueType,
              reducedType,
            ] = regularKey.split('__')
            // Format __time (nanoseconds) as ISO 8601 with nanosecond precision
            // Date.toISOString() only has millisecond precision so we format manually
            const timeNs = BigInt(packet['__time'])
            const timeMs = Number(timeNs / 1000000n)
            const subMillis = Number(timeNs % 1000000n)
            const isoMs = new Date(timeMs).toISOString() // "...T12:34:56.789Z"
            // Replace ".789Z" with ".789000000Z" using the remaining nanoseconds
            const subMs = String(subMillis).padStart(6, '0')
            row[0] = isoMs.replace(/\.(\d{3})Z$/, (_, ms) => `.${ms}${subMs}Z`)
            row[1] = targetName
            row[2] = packetName
            // Add username and approver columns for command data
            if (this.hasCommands) {
              const extra = packet['COSMOS_EXTRA']
                ? JSON.parse(packet['COSMOS_EXTRA'])
                : {}
              row[3] = extra?.username || ''
              if (this.enterprise) {
                row[4] = extra?.approver || ''
              }
            }
          }
          outputFile.push(
            row.map((v) => this.quoteField(v)).join(this.delimiter),
          )
        }
        count += 1
        if (count % 1000 == 0) {
          // eslint-disable-next-line no-await-in-loop -- yield to the event loop every 1000 rows so the UI stays responsive
          await this.yieldToMain()
        }
      }

      let downloadFileExtension = '.csv'
      let type = 'text/csv'
      if (this.delimiter === '\t') {
        downloadFileExtension = '.txt'
        type = 'text/tab-separated-values'
      }
      await this.yieldToMain()
      const blob = new Blob([outputFile.join('\n')], {
        type: type,
      })
      await this.yieldToMain()
      // Make a link and then 'click' on it to start the download
      const link = document.createElement('a')
      link.href = URL.createObjectURL(blob)
      link.setAttribute(
        'download',
        this.startDateTimeFilename +
          '_' +
          this.fileCount +
          downloadFileExtension,
      )
      link.click()

      this.fileCount += 1
    },
    yieldToMain: function () {
      return new Promise((resolve) => {
        setTimeout(resolve, 0)
      })
    },
    // Quote a single field for the active delimiter following RFC 4180:
    // wrap in double quotes when the stringified value contains the
    // delimiter, a double quote, CR, or LF, and double any embedded
    // double quotes. Numbers, booleans, and BigInts cannot contain those
    // characters, so we return them untouched and let Array.prototype.join
    // stringify them at the join. Objects/arrays are stringified defensively
    // and run through the same scan.
    quoteField: function (value) {
      if (value === null || value === undefined) return ''
      const t = typeof value
      if (t === 'number' || t === 'boolean' || t === 'bigint') return value
      const s = t === 'string' ? value : String(value)
      if (
        s.includes(this.delimiter) ||
        s.includes('"') ||
        s.includes('\n') ||
        s.includes('\r')
      ) {
        return '"' + s.replaceAll('"', '""') + '"'
      }
      return s
    },
    finished: async function () {
      this.progress = 95 // Indicate we're almost done
      this.subscription.unsubscribe()

      if (dataExtractorRawData.length !== 0) {
        await this.createFile()
      } else if (this.fileCount === 0) {
        let start = new Date(this.startDateTime / 1000000).toISOString()
        let end = new Date(this.endDateTime / 1000000).toISOString()
        let timeName =
          this.activeTimeType === 'RECEIVED' ? 'received' : 'packet'
        this.$notify.caution({
          body: `No data found for the items in the requested ${timeName} time range of ${start} to ${end}`,
        })
      }

      this.progress = 100
      this.processButtonText = 'Process'
    },
  },
}
</script>

<style lang="scss" scoped>
.title-font {
  font-size: 1.125rem;
}

// Disable transition animations to allow bar to grow faster
.v-progress-linear__determinate {
  transition: none !important;
}
</style>
