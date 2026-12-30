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
  <v-card>
    <v-expansion-panels v-model="panel" style="margin-bottom: 5px">
      <v-expansion-panel>
        <v-expansion-panel-title class="pulse-i"></v-expansion-panel-title>
        <v-expansion-panel-text>
          <v-container>
            <v-row dense>
              <v-col>
                <v-text-field
                  v-model="startDate"
                  label="Start Date"
                  type="date"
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
                  :rules="endTime ? [rules.required] : []"
                  data-test="end-date"
                />
              </v-col>
              <v-col>
                <OpenC3TimePicker
                  v-model="endTime"
                  label="End Time"
                  :rules="endDate ? [rules.required] : []"
                  data-test="end-time"
                />
              </v-col>
              <v-col cols="auto" class="pt-4">
                <v-btn
                  v-if="running"
                  color="primary"
                  width="100"
                  data-test="stop-button"
                  @click="stop"
                >
                  Stop
                </v-btn>
                <v-btn
                  v-else
                  :disabled="!canStart"
                  color="primary"
                  width="100"
                  class="pulse"
                  data-test="start-button"
                  @click="start"
                >
                  Start
                </v-btn>
              </v-col>
            </v-row>
            <v-row dense>
              <v-col>
                <!-- Selects which timestamp the start / end times apply to -->
                <v-radio-group
                  v-model="config.timeType"
                  inline
                  hide-details
                  :disabled="running"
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
          </v-container>
        </v-expansion-panel-text>
      </v-expansion-panel>
    </v-expansion-panels>
    <div v-show="warning || error || connectionFailure" class="mb-3">
      <v-alert v-model="warning" type="warning" closable>
        {{ warningText }}
      </v-alert>
      <v-alert v-model="error" type="error" closable>
        {{ errorText }}
      </v-alert>
      <v-alert v-model="connectionFailure" type="error">
        OpenC3 backend connection failed.
      </v-alert>
    </div>
    <v-tabs ref="tabs" :key="`v-tabs_${config.tabs.length}`" v-model="curTab">
      <v-tab
        v-for="(tab, index) in config.tabs"
        :key="index"
        data-test="tab"
        @contextmenu="(event) => tabMenu(event, index)"
      >
        {{ tab.tabName }}
        <v-btn
          variant="text"
          icon="mdi-close"
          @click="() => deleteComponent(index)"
        />
      </v-tab>
      <v-btn
        icon="mdi-tab-plus"
        class="ml-2"
        variant="text"
        :class="config.tabs.length === 0 ? 'pulse' : ''"
        data-test="new-tab"
        @click="addTab"
      />
    </v-tabs>
    <v-tabs-window
      :key="`v-tabs-window_${config.tabs.length}`"
      :model-value="curTab"
    >
      <v-tabs-window-item
        v-for="(tab, index) in config.tabs"
        :key="tab.ref"
        eager
      >
        <keep-alive>
          <v-card flat>
            <v-divider />
            <v-card-title class="pa-3 d-flex align-center">
              <span v-text="tab.name" />
              <v-btn
                icon="mdi-pencil"
                variant="text"
                size="small"
                class="ml-2"
                aria-label="Edit Component"
                data-test="edit-component"
                @click="() => editComponent(index)"
              />
            </v-card-title>
            <component
              v-bind="$attrs"
              :is="tab.type"
              :ref="tab.ref"
              :name="tab.component"
              :config="tab.config"
              :packets="tab.packets"
              @config="(config) => (tab.config = config)"
            />
            <v-card-text v-if="receivedPackets.length === 0">
              No data! Make sure to hit the START button!
            </v-card-text>
          </v-card>
        </keep-alive>
      </v-tabs-window-item>
    </v-tabs-window>
    <v-card v-if="!config.tabs.length">
      <v-card-title>You're not viewing any packets</v-card-title>
      <v-card-text>Click the new tab icon to start.</v-card-text>
    </v-card>
  </v-card>
  <!-- Dialogs for opening and saving configs -->
  <open-config-dialog
    v-if="openConfig"
    v-model="openConfig"
    :config-key="configKey"
    @success="openConfiguration"
  />
  <save-config-dialog
    v-if="saveConfig"
    v-model="saveConfig"
    :config-key="configKey"
    @success="saveConfiguration"
  />
  <!-- Dialog for renaming a new tab -->
  <v-dialog
    v-model="tabNameDialog"
    width="600"
    persistent
    @keydown.esc="cancelTabRename"
  >
    <v-card>
      <v-toolbar height="24">
        <v-spacer />
        <span> DataViewer: Rename Tab</span>
        <v-spacer />
      </v-toolbar>
      <v-card-text>
        <v-text-field
          v-model="newTabName"
          label="Tab name"
          data-test="rename-tab-input"
        />
      </v-card-text>
      <v-card-actions class="px-2">
        <v-spacer />
        <v-btn
          variant="outlined"
          data-test="cancel-rename"
          @click="cancelTabRename"
        >
          Cancel
        </v-btn>
        <v-btn
          variant="flat"
          data-test="rename"
          :disabled="!newTabName"
          @click="renameTab"
        >
          Rename
        </v-btn>
      </v-card-actions>
    </v-card>
  </v-dialog>
  <!-- Menu for right clicking on a tab -->
  <v-menu v-model="showTabMenu" :target="[tabMenuX, tabMenuY]">
    <v-list>
      <v-list-item data-test="context-menu-rename">
        <v-list-item-title style="cursor: pointer" @click="openTabNameDialog">
          Rename
        </v-list-item-title>
      </v-list-item>
      <v-list-item data-test="context-menu-edit">
        <v-list-item-title
          style="cursor: pointer"
          @click="() => editComponent(curTab)"
        >
          Edit
        </v-list-item-title>
      </v-list-item>
    </v-list>
  </v-menu>
  <!-- Dialog for adding a new component or editing an existing one -->
  <add-component-dialog
    v-if="showAddComponentDialog"
    v-model="showAddComponentDialog"
    :components="components"
    :tab="editTabIndex === null ? null : config.tabs[editTabIndex]"
    @add="saveComponent"
    @cancel="cancelAddComponent"
  />
</template>

<script>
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
} from '@openc3/vue-common/components'
import { TimeFilters } from '@openc3/vue-common/util'
import { useToolHeader } from '@openc3/vue-common/composables'

import AddComponentDialog from '@/tools/DataViewer/AddComponentDialog'
// DynamicComponent is how we load custom user components
import DynamicComponent from '@/tools/DataViewer/DynamicComponent'
// Import the built-in DataViewer components
import DumpComponent from '@/tools/DataViewer/DumpComponent'
import EventMessageComponent from '@/tools/DataViewer/EventMessageComponent'
import ItemTableComponent from '@/tools/DataViewer/ItemTableComponent'
import ValueComponent from '@/tools/DataViewer/ValueComponent'

export default {
  components: {
    AddComponentDialog,
    OpenC3TimePicker,
    OpenConfigDialog,
    SaveConfigDialog,
    DynamicComponent,
    DumpComponent,
    EventMessageComponent,
    ItemTableComponent,
    ValueComponent,
  },
  mixins: [Config, TimeFilters],
  data() {
    return {
      title: 'Data Viewer',
      configKey: 'data_viewer',
      api: null,
      timeZone: 'local',
      // Initialize with all built-in components
      components: [
        {
          label: 'COSMOS Packet Raw/Decom',
          value: 'DumpComponent',
          items: false,
          description:
            'Whole packets as a hex/ASCII dump (Raw) or as item name / value text (Decom)',
        },
        {
          label: 'COSMOS Item Table',
          value: 'ItemTableComponent',
          items: true,
          description:
            'Items as columns in a table with one row per packet, optionally only rows where a value changed',
        },
        {
          label: 'COSMOS Item Value',
          value: 'ValueComponent',
          items: true,
          description:
            'Items on a single line of text per packet, optionally with the packet and received times',
        },
        {
          label: 'COSMOS Event Message',
          value: 'EventMessageComponent',
          items: true,
          array: true,
          description:
            'Just the item values, one per line, with each array element on its own line',
        },
      ],
      counter: 0,
      panel: 0,
      componentType: null,
      componentName: null,
      openConfig: false,
      saveConfig: false,
      cable: new Cable(),
      subscription: null,
      startDate: null,
      startTime: null,
      endDate: null,
      endTime: null,
      rules: {
        required: (value) => !!value || 'Required',
      },
      autoStart: false,
      canStart: false,
      running: false,
      curTab: null,
      receivedPackets: {},
      menus: [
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
          ],
        },
      ],
      warning: false,
      warningText: '',
      error: false,
      errorText: '',
      connectionFailure: false,
      config: {
        timeType: 'PACKET',
        tabs: [],
      },
      tabNameDialog: false,
      newTabName: '',
      showTabMenu: false,
      tabMenuX: 0,
      tabMenuY: 0,
      showAddComponentDialog: false,
      // Index of the tab being edited, null when adding a new component
      editTabIndex: null,
    }
  },
  computed: {
    startEndTime: function () {
      let startTemp = null
      let endTemp = null
      try {
        if (this.timeZone === 'local') {
          startTemp = new Date(this.startDate + ' ' + this.startTime)
          if (this.endDate !== null && this.endTime !== null) {
            endTemp = new Date(this.endDate + ' ' + this.endTime)
          }
        } else {
          startTemp = new Date(this.startDate + ' ' + this.startTime + 'Z')
          if (this.endDate !== null && this.endTime !== null) {
            endTemp = new Date(this.endDate + ' ' + this.endTime + 'Z')
          }
        }
      } catch (e) {
        return
      }
      return {
        start_time: startTemp.getTime() * 1000000,
        end_time: endTemp ? endTemp.getTime() * 1000000 : null,
      }
    },
  },
  watch: {
    // canStart is set by the subscription when it connects.
    // We set autoStart to true during mounted() when loading from
    // a route or a previous saved configuration.
    canStart: function (newVal, _) {
      if (newVal === true && this.autoStart) {
        this.start()
      }
    },
    config: {
      handler: function () {
        this.saveDefaultConfig(this.config)
      },
      deep: true,
    },
  },
  async created() {
    useToolHeader({ title: () => this.title, menus: () => this.menus })
    this.api = new OpenC3Api()
    try {
      const response = await this.api.get_setting('time_zone')
      if (response) {
        this.timeZone = response
      }
    } catch {
      // Do nothing
    }
    let now = new Date()
    this.startDate = this.formatDate(now, this.timeZone)
    this.startTime = this.formatTimeHMS(now, this.timeZone)

    // Determine if there are any user added widgets
    this.loadUserWidgets()
    this.subscribe()
  },
  mounted: function () {
    // Called like /tools/dataviewer?config=config
    if (this.$route.query && this.$route.query.config) {
      this.autoStart = true
      this.openConfiguration(this.$route.query.config, true) // routed
    } else {
      let config = this.loadDefaultConfig()
      // Only apply the config if it's not an empty object (config does not exist)
      if (JSON.stringify(config) !== '{}') {
        this.autoStart = true
        this.config = this.withDefaults(config)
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
    // Only list the widgets following the naming convention DataviewerxxxxxWidget
    loadUserWidgets: async function () {
      try {
        const { data: widgets } = await Api.get('/openc3-api/widgets')
        const matches = widgets
          .map((widget) => ({
            widget,
            found: widget.match(/DATAVIEWER([A-Z]+)/),
          }))
          .filter(({ found }) => found)
        // allSettled keeps the original widget order and lets one failed
        // widget request not discard the others
        const results = await Promise.allSettled(
          matches.map(({ widget }) => Api.get(`/openc3-api/widgets/${widget}`)),
        )
        results.forEach((result, index) => {
          if (result.status !== 'fulfilled') {
            console.error(
              'Unable to load widget',
              matches[index].widget,
              result.reason,
            )
            return
          }
          const response = result.value
          if (!response.data) {
            // Widget deleted between list and detail requests
            console.error('Unable to load widget', matches[index].widget)
            return
          }
          let label = response.data.label
          if (label === null) {
            label = response.data.name.slice(10)
            label = label.charAt(0) + label.slice(1).toLowerCase()
          }
          this.components.push({
            label: label,
            value: matches[index].found[0],
            items: response.data.items,
            description: 'Custom component added by a plugin',
          })
        })
      } catch (error) {
        // User widgets are optional, don't break DataViewer without them
        console.error('Unable to load user widgets', error)
      }
    },
    packetTitle: function (packet) {
      if (packet.itemName !== undefined) {
        return `${packet.targetName} ${packet.packetName} ${packet.itemName}`
      } else {
        return `${packet.targetName} ${packet.packetName} [ ${packet.mode} ]`
      }
    },
    start: function () {
      this.autoStart = false
      // Check for a future start time
      if (this.startEndTime.start_time > new Date().getTime() * 1000000) {
        this.warningText = 'Start date/time is in the future!'
        this.warning = true
        return
      }
      // Check for an empty time period
      if (this.startEndTime.start_time === this.startEndTime.end_time) {
        this.warningText = 'Start date/time is equal to end date/time!'
        this.warning = true
        return
      }
      // Check for a future End Time
      if (
        this.startEndTime.end_time &&
        this.startEndTime.end_time > new Date().getTime() * 1000000
      ) {
        this.warningText =
          'Note: End date/time is greater than current date/time. Data will continue to stream in real-time until ' +
          this.endDate +
          ' ' +
          this.endTime +
          ' is reached.'
        this.warning = true
      }
      this.running = true
      // Clear any per-run state like ItemTableComponent's last values
      this.config.tabs.forEach((tab) => {
        this.$refs[tab.ref]?.[0]?.reset?.()
      })
      this.addToSubscription()
    },
    stop: function () {
      this.running = false
      this.removeFromSubscription()
    },
    subscribe: function () {
      this.cable
        .createSubscription('StreamingChannel', window.openc3Scope, {
          received: (data) => this.received(data),
          connected: () => {
            this.canStart = true
            this.connectionFailure = false
          },
          disconnected: (data) => {
            // If allowReconnect is true it means we got a disconnect due to connection lost or server disconnect
            // If allowReconnect is false this is a normal server close or client close
            if (data.allowReconnect) {
              this.stop()
              this.canStart = false
              this.warningText = 'OpenC3 backend connection disconnected.'
              this.warning = true
              this.connectionFailure = true
            }
          },
          rejected: () => {
            this.warningText = 'OpenC3 backend connection rejected.'
            this.warning = true
          },
        })
        .then((subscription) => {
          this.subscription = subscription
          if (this.running) this.addToSubscription()
        })
    },
    // Splits the packets of the given tabs, or any objects with a ref and
    // packets, into item subscription pairs and packets
    subscriptionsFor: function (tabs) {
      let itemPairs = []
      let packetBased = []
      tabs.forEach((tab) => {
        tab.packets.forEach((packet) => {
          if (packet.itemName !== undefined) {
            itemPairs.push(this.itemSubscriptionPair(tab.ref, packet))
          } else {
            packetBased.push(packet)
          }
        })
      })
      return { itemPairs, packetBased }
    },
    addToSubscription: function (tabs = this.config.tabs) {
      const { itemPairs, packetBased } = this.subscriptionsFor(tabs)

      if (itemPairs.length > 0) {
        // Add the items to the subscription
        OpenC3Auth.updateToken(OpenC3Auth.defaultMinValidity)
          .then((refreshed) => {
            if (refreshed) {
              OpenC3Auth.setTokens()
            }
            this.subscription.perform('add', {
              scope: window.openc3Scope,
              token: localStorage.openc3Token,
              items: itemPairs,
              ...this.startEndTime,
              time_type: this.config.timeType,
              // Return __packet_time and __received_time so both can be shown
              include_times: true,
            })
          })
          // An AuthRequiredError means we have no token and are being
          // redirected to login, so don't try to subscribe. Anything else is
          // unexpected and still gets logged.
          .catch(logUnlessAuthRequired)
      }

      if (packetBased.length > 0) {
        // Group by mode
        const modeGroups = packetBased.reduce((groups, packet) => {
          if (groups[packet.mode]) {
            groups[packet.mode].push(packet)
          } else {
            groups[packet.mode] = [packet]
          }
          return groups
        }, {})
        Object.keys(modeGroups).forEach((mode) => {
          // This eliminates duplicates by converted to Set and back to Array
          modeGroups[mode] = [...new Set(modeGroups[mode])]
        })
        if (modeGroups['RAW'] && this.config.timeType === 'RECEIVED') {
          this.warningText =
            'Raw packets are selected by packet time because raw logs are stored by packet time.'
          this.warning = true
        }
        OpenC3Auth.updateToken(OpenC3Auth.defaultMinValidity)
          .then((refreshed) => {
            if (refreshed) {
              OpenC3Auth.setTokens()
            }
            Object.keys(modeGroups).forEach((mode) => {
              this.subscription.perform('add', {
                scope: window.openc3Scope,
                token: localStorage.openc3Token,
                packets: modeGroups[mode].map(this.subscriptionKey),
                ...this.startEndTime,
                time_type: this.packetTimeType(mode),
                // Return __packet_time and __received_time so both can be shown
                include_times: true,
              })
            })
          })
          // An AuthRequiredError means we have no token and are being
          // redirected to login, so don't try to subscribe. Anything else is
          // unexpected and still gets logged.
          .catch(logUnlessAuthRequired)
      }
    },
    removeFromSubscription: function (tabs = this.config.tabs) {
      const { itemPairs, packetBased } = this.subscriptionsFor(tabs)

      if (itemPairs.length > 0) {
        // Removing a pair only removes that tab's subscription to the item
        this.subscription.perform('remove', {
          scope: window.openc3Scope,
          token: localStorage.openc3Token,
          items: itemPairs,
        })
      }
      if (packetBased.length > 0) {
        this.subscription.perform('remove', {
          scope: window.openc3Scope,
          token: localStorage.openc3Token,
          packets: packetBased.map(this.subscriptionKey),
        })
      }
    },
    received: function (parsed) {
      this.cable.recordPing()
      if (parsed['error']) {
        this.errorText = parsed['error']
        this.error = true
        return
      }
      if (!parsed.length) {
        return
      }

      // Iterate over the parsed data and send it to the appropriate component

      // If the parsed data has a __type of ITEMS, we're dealing with an array
      // of items with attributes named after the item. We need to filter
      // the items per tab and send them to the appropriate component.
      if (parsed[0].__type === 'ITEMS') {
        this.config.tabs.forEach((tab, i) => {
          // Skip tabs without items
          if (!tab.items) return

          // Values come back under the tab's own item key (see
          // itemSubscriptionPair) and the components use the plain itemKey
          let keys = tab.packets.map((itemConfig) => [
            this.itemSubscriptionPair(tab.ref, itemConfig)[1],
            this.itemKey(itemConfig),
          ])
          let filtered = parsed
            .map((item) => {
              let newItem = {}
              // These fields are always in the item subscription
              newItem['__type'] = item['__type']
              newItem['__time'] = item['__time']
              newItem['__packet_time'] = item['__packet_time']
              newItem['__received_time'] = item['__received_time']
              let found = false
              keys.forEach(([tabKey, key]) => {
                // Check for undefined since 0, false and '' are valid values
                if (item[tabKey] !== undefined) {
                  found = true
                  newItem[key] = item[tabKey]
                }
              })
              if (found) {
                return newItem
              } else {
                return
              }
            })
            .filter(Boolean) // Remove undefined items
          if (
            filtered &&
            typeof this.$refs[tab.ref][0].receive === 'function'
          ) {
            this.$refs[tab.ref][0].receive(filtered)
          }
        })
      } else {
        const groupedPackets = parsed.reduce((groups, packet) => {
          if (groups[packet.__packet]) {
            groups[packet.__packet].push(packet)
          } else {
            groups[packet.__packet] = [packet]
          }
          return groups
        }, {})
        this.config.tabs.forEach((tab, i) => {
          // Skip tabs with items
          if (tab.items) return
          tab.packets.forEach((packetConfig) => {
            let packetName = this.packetKey(packetConfig)
            this.receivedPackets[packetName] = true
            if (
              groupedPackets[packetName] &&
              typeof this.$refs[tab.ref][0].receive === 'function'
            ) {
              this.$refs[tab.ref][0].receive(groupedPackets[packetName])
            }
          })
        })
        this.receivedPackets = { ...this.receivedPackets }
      }
    },
    packetKey: function (packet) {
      let key = packet.mode + '__'
      if (packet.cmdOrTlm === 'TLM') {
        key += 'TLM'
      } else {
        key += 'CMD'
      }
      key += `__${packet.targetName}__${packet.packetName}`
      if (packet.mode === 'DECOM') key += `__${packet.valueType}`
      return key
    },
    // Key of an item's value in the streamed ITEMS data that the components
    // read. ItemTableComponent builds its columns with the same key.
    itemKey: function (item) {
      let key = `${item.mode}__${item.cmdOrTlm}__${item.targetName}__${item.packetName}__${item.itemName}`
      if (item.mode === 'DECOM') key += `__${item.valueType}`
      return key
    },
    // Maybe combine subscriptionKey with itemSubscriptionKey
    subscriptionKey: function (packet) {
      const cmdOrTlm = packet.cmdOrTlm.toUpperCase()
      let key = `${packet.mode}__${cmdOrTlm}__${packet.targetName}__${packet.packetName}`
      if (packet.mode === 'DECOM') key += `__${packet.valueType}`
      return key
    },
    // Keeps the item's cmdOrTlm so a command item isn't streamed from a
    // telemetry packet with the same names
    itemSubscriptionKey: function (item) {
      return `DECOM__${item.cmdOrTlm}__${item.targetName}__${item.packetName}__${item.itemName}__${item.valueType}`
    },
    // Each tab subscribes to its items under its own item key, which the
    // stream returns the values under. Otherwise the history replayed when
    // one tab adds an item would also go to the other tabs showing it.
    itemSubscriptionPair: function (ref, item) {
      const key = this.itemSubscriptionKey(item)
      return [key, `${ref}__${key}`]
    },
    // RECEIVED isn't supported for historical RAW packets because the raw
    // logs are organized by packet time
    packetTimeType: function (mode) {
      return mode === 'RAW' ? 'PACKET' : this.config.timeType
    },
    // Configs saved before the time type existed used packet time
    withDefaults: function (config) {
      return { ...config, timeType: config.timeType || 'PACKET' }
    },
    resetConfig: function () {
      this.stop()
      this.receivedPackets = {}
      this.config.timeType = 'PACKET'
      this.config.tabs = []
    },
    openConfiguration: function (name, routed = false) {
      this.openConfigBase(name, routed, (config) => {
        this.stop()
        this.receivedPackets = {}
        this.config = this.withDefaults(config)
        // Only call start() if autoStart is false like during a reload.
        // Otherwise we might call start before the subscription is valid.
        // See watch on canStart for more info.
        if (this.autoStart === false) {
          this.start()
        }
      })
    },
    saveConfiguration: function (name) {
      this.saveConfigBase(name, this.config)
    },
    addTab: function () {
      this.cancelTabRename()
      this.editTabIndex = null
      this.showAddComponentDialog = true
    },
    cancelTabRename: function () {
      this.tabNameDialog = false
      this.newTabName = ''
    },
    tabMenu: function (event, index) {
      this.curTab = index
      event.preventDefault()
      this.showTabMenu = false
      this.tabMenuX = event.clientX
      this.tabMenuY = event.clientY
      this.$nextTick(() => {
        this.showTabMenu = true
      })
    },
    openTabNameDialog: function () {
      this.newTabName = this.config.tabs[this.curTab].tabName
      this.tabNameDialog = true
    },
    renameTab: function () {
      this.config.tabs[this.curTab].tabName = this.newTabName
      this.tabNameDialog = false
    },
    packetSelected: function (event) {
      this.newPacket = {
        target: event.targetName,
        packet: event.packetName,
        cmdOrTlm: this.newPacketCmdOrTlm,
      }
    },
    // Type and component name stored in a tab for an entry in the components
    // list. Built-in components are just themselves while user widgets
    // (DATAVIEWERXXX) are loaded by the DynamicComponent as XxxWidget.
    componentFor: function (component) {
      if (component.value.includes('DATAVIEWER')) {
        const name =
          component.value.charAt(0).toUpperCase() +
          component.value.slice(1).toLowerCase()
        return { type: 'DynamicComponent', component: `${name}Widget` }
      }
      return { type: component.value, component: component.value }
    },
    saveComponent: function (event) {
      if (this.editTabIndex === null) {
        this.addComponent(event)
      } else {
        this.updateComponent(this.editTabIndex, event)
      }
    },
    addComponent: function (event) {
      this.config.tabs.push({
        name: event.component.label,
        // Most tabs only have 1 packet so it's a good way to name them
        tabName: this.packetTitle(event.packets[0]),
        packets: [...event.packets], // Make a copy
        ...this.componentFor(event.component),
        items: event.component.items,
        config: { timeZone: this.timeZone },
        ref: Date.now(),
      })
      this.curTab = this.config.tabs.length - 1

      if (this.running) {
        this.addToSubscription([this.config.tabs[this.curTab]])
      }
      this.cancelAddComponent()
    },
    editComponent: function (tabIndex) {
      this.cancelTabRename()
      this.editTabIndex = tabIndex
      this.showAddComponentDialog = true
    },
    updateComponent: function (tabIndex, event) {
      const tab = this.config.tabs[tabIndex]
      const oldPackets = tab.packets
      const newPackets = [...event.packets]
      const { type, component } = this.componentFor(event.component)
      // A new ref remounts the component with an empty display. Every tab
      // shares a packet's stream so the packets this tab keeps can't be
      // streamed again, and keeping the component keeps their data. Item keys
      // include the ref so a new ref adds every item again, which backfills
      // the remounted component without replaying the items into other tabs.
      const keepComponent = !tab.items && tab.component === component
      const newRef = keepComponent ? tab.ref : Date.now()

      if (this.running) {
        // Only change the subscription for what was added or removed so the
        // packets this tab keeps continue streaming
        const oldKey = (packet) => this.subscriptionKeyFor(tab.ref, packet)
        const newKey = (packet) => this.subscriptionKeyFor(newRef, packet)
        const newKeys = new Set(newPackets.map(newKey))
        const oldKeys = new Set(oldPackets.map(oldKey))
        const removed = this.unusedPackets(
          tabIndex,
          oldPackets.filter((packet) => !newKeys.has(oldKey(packet))),
        )
        if (removed.length > 0) {
          this.removeFromSubscription([{ ref: tab.ref, packets: removed }])
        }
        const added = newPackets.filter(
          (packet) => !oldKeys.has(newKey(packet)),
        )
        if (added.length > 0) {
          this.addToSubscription([{ ref: newRef, packets: added }])
        }
      }

      // Keep a renamed tab's name but follow the packets if it was the default
      if (tab.tabName === this.packetTitle(oldPackets[0])) {
        tab.tabName = this.packetTitle(newPackets[0])
      }
      // Settings from one component type don't apply to another
      if (tab.component !== component) {
        tab.config = { timeZone: this.timeZone }
      }
      tab.name = event.component.label
      tab.packets = newPackets
      tab.type = type
      tab.component = component
      tab.items = event.component.items
      tab.ref = newRef
      this.cancelAddComponent()
    },
    cancelAddComponent: function () {
      this.showAddComponentDialog = false
      this.editTabIndex = null
    },
    // Tabs share packets but never items, whose keys include the tab's ref
    subscriptionKeyFor: function (ref, packet) {
      return packet.itemName !== undefined
        ? this.itemSubscriptionPair(ref, packet)[1]
        : this.packetKey(packet)
    },
    // Returns the given packets of a tab that no other tab is subscribed to
    unusedPackets: function (tabIndex, packets) {
      const ref = this.config.tabs[tabIndex].ref
      const inUse = new Set(
        this.config.tabs
          .filter((_, i) => i !== tabIndex)
          .flatMap((tab) =>
            tab.packets.map((packet) =>
              this.subscriptionKeyFor(tab.ref, packet),
            ),
          ),
      )
      return packets.filter(
        (packet) => !inUse.has(this.subscriptionKeyFor(ref, packet)),
      )
    },
    deleteComponent: function (tabIndex) {
      const tab = this.config.tabs[tabIndex]
      const filtered = this.unusedPackets(tabIndex, tab.packets)
      if (filtered.length > 0) {
        this.removeFromSubscription([{ ref: tab.ref, packets: filtered }])
      }
      this.config.tabs.splice(tabIndex, 1)
    },
  },
}
</script>

<style scoped>
.v-expansion-panel-text {
  .container {
    margin: 0px;
  }
}

.v-expansion-panel-title {
  z-index: 1;
  min-height: 10px;
  padding: 5px;
}

.text-component-missing-name {
  font-family: 'Courier New', Courier, monospace;
}

.v-tabs-items {
  overflow: visible;
}
</style>
