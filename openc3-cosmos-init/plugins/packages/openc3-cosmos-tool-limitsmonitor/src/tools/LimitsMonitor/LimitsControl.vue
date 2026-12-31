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
    <v-card class="pa-5">
      <v-row class="ma-1">
        <v-text-field
          density="compact"
          variant="outlined"
          readonly
          hide-details
          label="Overall Limits State"
          :model-value="overallStateFormatted"
          :class="textFieldClass"
          style="margin-right: 10px; max-width: 280px"
          data-test="overall-state"
        >
          <template v-if="astroStatus" #prepend-inner>
            <rux-status :status="astroStatus" />
          </template>
        </v-text-field>
        <v-text-field
          density="compact"
          variant="outlined"
          readonly
          hide-details
          label="Current Limits Set"
          :model-value="currentLimitsSet"
          style="max-width: 200px"
          data-test="limits-set"
        />
        <v-spacer></v-spacer>
        <v-select
          v-model="stateFilter"
          :items="stateFilterOptions"
          item-title="label"
          item-value="value"
          label="Filter by State"
          multiple
          clearable
          variant="outlined"
          density="compact"
          hide-details
          class="mr-2"
          style="max-width: 300px"
          data-test="state-filter"
        >
          <template #selection="{ index }">
            <span v-if="index === 0"> {{ stateFilter.length }} selected </span>
          </template>
          <template #item="{ props: itemProps, item: selectItem }">
            <v-list-item v-bind="itemProps">
              <template #prepend>
                <rux-status :status="selectItem.raw.status" class="mr-2" />
              </template>
            </v-list-item>
          </template>
        </v-select>
        <v-text-field
          v-model="search"
          label="Search"
          prepend-inner-icon="mdi-magnify"
          clearable
          variant="outlined"
          density="compact"
          single-line
          hide-details
          style="max-width: 300px"
          data-test="search"
        />
      </v-row>

      <v-data-table
        v-model:items-per-page="itemsPerPage"
        :headers="headers"
        :items="items"
        :search="search"
        :custom-filter="customFilter"
        :row-props="rowProps"
        item-value="key"
        data-test="limits-table"
        class="limits-table"
        density="compact"
      >
        <template #item.timestamp="{ item }">
          {{ item.timestamp }}
        </template>
        <template #item.value="{ item }">
          <valuelimitsbar-widget
            v-if="item.limits"
            :parameters="item.parameters"
            :settings="valueLimitsBarWidgetSettings"
            :screen-values="screenValues"
            :screen-time-zone="timeZone"
            @add-item="addItem"
          />
          <value-widget
            v-else
            :parameters="item.parameters"
            :settings="valueWidgetSettings"
            :screen-values="screenValues"
            :screen-time-zone="timeZone"
            @add-item="addItem"
          />
        </template>
        <template #item.actions="{ item }">
          <v-menu>
            <template #activator="{ props: menuProps }">
              <v-btn
                icon="mdi-dots-horizontal"
                variant="text"
                density="compact"
                aria-label="Item Options"
                v-bind="menuProps"
              />
            </template>
            <v-list>
              <v-list-item @click="ignorePacket(item.key)">
                <template #prepend>
                  <v-icon>mdi-close-circle-multiple</v-icon>
                </template>
                <v-list-item-title>Ignore Entire Packet</v-list-item-title>
              </v-list-item>
              <v-list-item @click="ignoreItem(item.key)">
                <template #prepend>
                  <v-icon>mdi-close-circle</v-icon>
                </template>
                <v-list-item-title>Ignore Item</v-list-item-title>
              </v-list-item>
              <v-list-item @click="removeItem(item.key)">
                <template #prepend>
                  <v-icon>mdi-eye-off</v-icon>
                </template>
                <v-list-item-title>Temporarily Hide Item</v-list-item-title>
              </v-list-item>
            </v-list>
          </v-menu>
        </template>
        <!-- eslint-disable-next-line vue/no-unused-vars -->
        <template #item.limits="{ item }">
          <v-spacer></v-spacer>
        </template>
        <template #bottom>
          <div class="d-flex align-center flex-wrap">
            <div
              class="limits-counts d-flex align-center"
              data-test="limits-counts"
            >
              <span
                class="d-inline-flex align-center mr-4"
                data-test="red-count"
              >
                <rux-status status="critical" class="mr-1" />
                Red: {{ counts.red }}
              </span>
              <span class="d-inline-flex align-center" data-test="yellow-count">
                <rux-status status="caution" class="mr-1" />
                Yellow: {{ counts.yellow }}
              </span>
            </div>
            <v-spacer />
            <v-data-table-footer />
          </div>
        </template>
      </v-data-table>
      <div class="footer">
        Note: Timestamp is "now" for items currently out of limits when the page
        is loaded.
      </div>
    </v-card>
    <!-- Changes in this dialog are applied immediately, so persistent is not necessary -->
    <v-dialog v-model="ignoredItemsDialog" max-width="600">
      <v-card>
        <v-toolbar height="24">
          <v-spacer />
          <span>Ignored Items</span>
          <v-spacer />
        </v-toolbar>
        <v-card-text class="mt-2">
          <div>
            <div v-for="(item, index) in ignoredFormatted" :key="index">
              <v-row class="ma-1 align-center">
                <span class="font-weight-black"> {{ item }} </span>
                <v-spacer />
                <v-btn
                  icon="mdi-delete"
                  density="compact"
                  variant="text"
                  aria-label="Remove Ignored Item"
                  :data-test="`remove-ignore-${index}`"
                  @click="restoreItem(index)"
                />
              </v-row>
              <v-divider
                v-if="index < ignoredFormatted.length - 1"
                :key="index"
              />
            </div>
          </div>
        </v-card-text>
        <v-card-actions class="px-2">
          <v-btn variant="outlined" @click="clearAll"> Clear All </v-btn>
          <v-spacer />
          <v-btn variant="flat" @click="ignoredItemsDialog = false"> Ok </v-btn>
        </v-card-actions>
      </v-card>
    </v-dialog>
  </div>
</template>

<script>
import { Cable, OpenC3Api } from '@openc3/js-common/services'
import { OutOfLimitsSync, TimeFilters } from '@openc3/vue-common/util'
import { ValueWidget, ValuelimitsbarWidget } from '@openc3/vue-common/widgets'
import {
  findItem,
  isIgnored,
  limitsCounts,
  mergeOutOfLimits,
  overallState,
} from './limitsItems'
import { targetDeleted } from './configEvents'
import { PolledItems } from './polledItems'

export default {
  components: {
    ValueWidget,
    ValuelimitsbarWidget,
  },
  mixins: [TimeFilters],
  props: {
    modelValue: {
      type: Array,
      default: () => [],
    },
    timeZone: {
      type: String,
      default: 'local',
    },
  },
  emits: ['update:modelValue'],
  data() {
    return {
      api: null,
      cable: new Cable(),
      ignored: [],
      ignoredItemsDialog: false,
      overallState: 'GREEN',
      currentLimitsSet: '',
      items: [],
      screenValues: {},
      updateCounter: 0,
      itemsPerPage: 25,
      search: '',
      stateFilter: [],
      stateFilterOptions: [
        { value: 'RED', label: 'Critical', status: 'critical' },
        { value: 'YELLOW', label: 'Caution', status: 'caution' },
        { value: 'GREEN', label: 'Normal', status: 'normal' },
        { value: 'BLUE', label: 'Standby', status: 'standby' },
      ],
      headers: [
        {
          title: 'Timestamp',
          key: 'timestamp',
          width: '130px',
          sortable: true,
          nowrap: true,
        },
        {
          title: 'Item',
          key: 'item',
          // parameters[2] has brackets escaped for the widgets
          value: (item) => item.itemName,
          sortable: true,
          minWidth: '100px',
          width: '200px',
          maxWidth: '410px', // Widest without overflow at 100% zoom
        },
        {
          title: 'Value',
          key: 'value',
          width: '380px',
          sortable: false,
        },
        { title: 'Controls', key: 'actions', width: '80px', sortable: false },
        { title: '', key: 'limits', sortable: false },
      ],
      valueLimitsBarWidgetSettings: [
        ['WIDTH', '380px'], // Total of two subwidgets
        ['0', 'WIDTH', '200px'],
        ['1', 'WIDTH', '180px'],
      ],
      valueWidgetSettings: [['WIDTH', '200px']],
    }
  },
  computed: {
    textFieldClass() {
      if (this.overallState) {
        return `textfield-${this.overallState.toLowerCase()}`
      } else {
        return ''
      }
    },
    overallStateFormatted() {
      if (this.ignored.length === 0) {
        return this.overallState
      } else {
        return `${this.overallState} (Some items ignored)`
      }
    },
    counts() {
      return limitsCounts(this.items, this.ignored)
    },
    ignoredFormatted() {
      return this.ignored.map((x) => x.replaceAll('__', ' '))
    },
    // The rows listed, whichever page they're on
    listedKeys() {
      return new Set(this.items.map((item) => item.key))
    },
    astroStatus() {
      switch (this.overallState) {
        case 'GREEN':
          return 'normal'
        case 'YELLOW':
          return 'caution'
        case 'RED':
          return 'critical'
        case 'BLUE':
          // This one is a little weird but it matches our color scheme
          return 'standby'
        default:
          return null
      }
    },
  },
  watch: {
    // Stop polling rows that were ignored, removed or dropped by a reload
    listedKeys(keys) {
      for (const valueId of this.polledItems.retain(keys)) {
        delete this.screenValues[valueId]
      }
    },
  },
  created() {
    this.api = new OpenC3Api()
    this.polledItems = new PolledItems(this.api)
    // Reloads the list when the channel missed limits events
    this.outOfLimitsSync = new OutOfLimitsSync({
      load: () => this.api.get_out_of_limits(),
      reset: (items, { trimmed }) => {
        if (trimmed) {
          // Keep the rows the operator hasn't hidden, like events do
          this.items = mergeOutOfLimits(
            this.items,
            items,
            this.ignored,
            this.newItem,
          )
          this.calcOverallState()
        } else {
          this.setOutOfLimits(items)
        }
      },
      apply: (event) => this.handleEvent(event),
    })
    // Value is passed in as the list of ignored items
    for (let item of this.modelValue) {
      if (item.split('__').length >= 3) {
        // TARGET__PACKET__ITEM
        this.ignoreItem(item, true)
      } else {
        // TARGET__PACKET
        this.ignorePacket(item, true)
      }
    }
    this.updateOutOfLimits()
    this.getCurrentLimitsSet()
    this.currentSetRefreshInterval = setInterval(
      this.getCurrentLimitsSet,
      10 * 1000,
    )

    this.cable
      .createSubscription('LimitsEventsChannel', window.openc3Scope, {
        received: (parsed) => {
          this.cable.recordPing()
          this.handleMessages(parsed)
        },
      })
      .then((limitsSubscription) => {
        this.limitsSubscription = limitsSubscription
      })
    this.cable
      .createSubscription('ConfigEventsChannel', window.openc3Scope, {
        // Each batch arrives already parsed, as an array of events
        received: (events) => {
          this.cable.recordPing()
          this.handleConfigEvents(events)
        },
      })
      .then((configSubscription) => {
        this.configSubscription = configSubscription
      })
  },
  mounted() {
    this.updater = setInterval(() => {
      this.update()
    }, 1000)
  },
  unmounted() {
    if (this.updater != null) {
      clearInterval(this.updater)
      this.updater = null
    }
    if (this.limitsSubscription) {
      this.limitsSubscription.unsubscribe()
    }
    this.outOfLimitsSync.stop()
    if (this.configSubscription) {
      this.configSubscription.unsubscribe()
    }
    this.cable.disconnect()
  },
  methods: {
    rowProps({ item }) {
      if (
        this.stateFilter.length > 0 &&
        !this.stateFilter.some((filter) => item.limitsState?.includes(filter))
      ) {
        return { class: 'state-filtered-row' }
      }
      return {}
    },
    // Escape brackets in item names so VWidget doesn't interpret them as array indexes
    escapeBrackets(itemName) {
      if (itemName.includes('[')) {
        return itemName.replaceAll('[', '[[').replaceAll(']', ']]')
      }
      return itemName
    },
    getCurrentLimitsSet: function () {
      this.api.get_limits_set().then((result) => {
        this.currentLimitsSet = result
      })
    },
    updateOutOfLimits() {
      this.outOfLimitsSync.reload()
    },
    setOutOfLimits(items) {
      this.items = items
        .filter((item) => !isIgnored(this.ignored, item.slice(0, 3).join('__')))
        .map(this.newItem)
      this.calcOverallState()
    },
    // The row for a get_out_of_limits item: [target, packet, item, state]
    newItem(item) {
      return {
        key: item.slice(0, 3).join('__'),
        itemName: item[2],
        parameters: [item[0], item[1], this.escapeBrackets(item[2])],
        timestamp: this.formatDateTime(new Date(), this.timeZone),
        limitsState: item[3],
        limits: !(item[3] == 'YELLOW' || item[3] == 'RED'),
      }
    },
    calcOverallState() {
      this.overallState = overallState(this.items, this.ignored)
    },
    ignorePacket(item, noUpdate) {
      let [target_name, packet_name] = item.split('__')
      let newIgnored = `${target_name}__${packet_name}`
      this.ignored.push(newIgnored)
      noUpdate || this.updateIgnored()
      this.items = this.items.filter((row) => !isIgnored([newIgnored], row.key))
      this.calcOverallState()
    },
    ignoreItem(item, noUpdate) {
      this.ignored.push(item)
      noUpdate || this.updateIgnored()
      this.removeItem(item)
      this.calcOverallState()
    },
    restoreItem(index) {
      this.ignored.splice(index, 1)
      this.updateIgnored()
      this.updateOutOfLimits()
    },
    removeItem(item) {
      const index = findItem(this.items, item)
      if (index !== -1) {
        this.items.splice(index, 1)
      }
    },
    clearAll() {
      this.ignored = []
      this.updateIgnored()
      this.updateOutOfLimits()
    },
    updateIgnored() {
      this.$emit('update:modelValue', this.ignored)
    },
    handleConfigEvents(events) {
      // When a target is deleted we refresh the list of items
      if (targetDeleted(events)) {
        this.updateOutOfLimits()
      }
    },
    handleMessages(messages) {
      this.outOfLimitsSync.handleMessages(messages)
    },
    handleEvent(message) {
      // We only want to handle LIMITS_CHANGE messages
      // NOTE: The channel also sends LIMITS_SETTINGS and LIMITS_SET messages
      if (message.type != 'LIMITS_CHANGE') {
        return
      }
      // Skip events from stored packets where limits are suppressed
      // (STORED_LIMITS_MODE LOG or DISABLE) so they don't affect the UI state
      if (message.suppress_stored) {
        return
      }

      let itemName = `${message.target_name}__${message.packet_name}__${message.item_name}`
      const index = findItem(this.items, itemName)
      // If we find an existing item we update the state and re-calc overall state
      if (index !== -1) {
        this.items[index].limitsState = message.new_limits_state
        this.calcOverallState()
        return
      }
      // Skip ignored items
      if (isIgnored(this.ignored, itemName)) {
        return
      }
      // Only process items who have gone out of limits
      if (
        message.new_limits_state &&
        !(
          message.new_limits_state.includes('YELLOW') ||
          message.new_limits_state.includes('RED')
        )
      ) {
        return
      }
      let itemInfo = {
        key: itemName,
        itemName: message.item_name,
        timestamp: this.formatNanoseconds(message.time_nsec, this.timeZone),
        parameters: [
          message.target_name,
          message.packet_name,
          this.escapeBrackets(message.item_name),
        ],
        limitsState: message.new_limits_state,
      }
      if (
        message.new_limits_state == 'YELLOW' ||
        message.new_limits_state == 'RED'
      ) {
        itemInfo['limits'] = false
      } else {
        itemInfo['limits'] = true
      }
      this.items.push(itemInfo)
      this.calcOverallState()
    },
    update() {
      this.polledItems.poll().then((values) => {
        this.updateValues(values)
      })
    },
    updateValues: function (values) {
      this.updateCounter += 1
      for (const [valueId, value] of Object.entries(values)) {
        value.push(this.updateCounter)
        this.screenValues[valueId] = value
      }
    },
    addItem: function (valueId) {
      if (!(valueId in this.screenValues)) {
        this.screenValues[valueId] = [null, null, 0]
      }
      this.polledItems.add(valueId)
    },

    // Menu options
    showIgnored() {
      this.ignoredItemsDialog = true
    },

    // Search filter
    customFilter(value, search, item) {
      if (!search || search.trim() === '') return true

      search = search.toLowerCase()

      // Check if any parameter matches the search
      if (item.parameters && item.parameters.length > 0) {
        for (const param of item.parameters) {
          if (param.toLowerCase().includes(search)) {
            return true
          }
        }
      }

      // Check for timestamp match
      if (item.timestamp && item.timestamp.toLowerCase().includes(search)) {
        return true
      }

      // Check the key
      if (item.key && item.key.toLowerCase().includes(search)) {
        return true
      }

      return false
    },
  },
}
</script>

<style scoped>
.footer {
  padding-top: 5px;
}

.v-input {
  background-color: var(--color-background-base-default);
}

.textfield-green {
  color: rgb(0, 200, 0);
}

.textfield-yellow {
  color: rgb(255, 220, 0);
}

.textfield-red {
  color: rgb(255, 45, 45);
}

.limits-table {
  margin-top: 5px;
  margin-bottom: 10px;
}

.limits-counts {
  padding-left: 16px;
  white-space: nowrap;
}

.limits-table :deep(th) {
  font-weight: bold;
  background-color: var(--color-background-base-default);
}

.limits-table :deep(.state-filtered-row) {
  display: none;
}
</style>
