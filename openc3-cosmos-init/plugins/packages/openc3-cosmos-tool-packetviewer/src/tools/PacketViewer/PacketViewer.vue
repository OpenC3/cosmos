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
  <div
    :style="{ height: containerHeight }"
    class="d-flex flex-column overflow-hidden"
  >
    <top-bar :menus="menus" :title="title" />
    <v-expansion-panels v-model="panel" class="mb-1">
      <v-expansion-panel>
        <v-expansion-panel-title class="pulse-i"></v-expansion-panel-title>
        <v-expansion-panel-text>
          <target-packet-item-chooser
            class="pa-4"
            :initial-target-name="$route.params.target"
            :initial-packet-name="$route.params.packet"
            show-latest
            @on-set="packetChanged($event)"
          />
        </v-expansion-panel-text>
      </v-expansion-panel>
    </v-expansion-panels>
    <v-alert
      v-if="unavailable"
      type="warning"
      variant="tonal"
      density="compact"
      class="mb-1 flex-0-0"
      data-test="packet-unavailable"
    >
      {{ unavailableMessage }}
    </v-alert>
    <v-card
      class="d-flex flex-column flex-shrink-1"
      style="overflow: hidden !important"
    >
      <v-card-title class="d-flex align-center justify-content-space-between">
        Items {{ rows.length ? `(${rows.length})` : '' }}
        <v-spacer />
        <v-tooltip location="right" close-delay="2000">
          <template #activator="{ props }">
            <v-icon v-bind="props" class="mr-2">
              mdi-information-variant-circle
            </v-icon>
          </template>
          <span>
            Name with * indicates
            <a
              href="/tools/staticdocs/docs/configuration/telemetry#derived-items"
              target="_blank"
              >DERIVED</a
            >&nbsp;item<br />
            Right click name to pin item<br />
            Right click value for details / graph
          </span>
        </v-tooltip>
        <v-text-field
          v-model="search"
          label="Search"
          prepend-inner-icon="mdi-magnify"
          clearable
          variant="outlined"
          density="compact"
          single-line
          :hint="searchHint"
          :persistent-hint="!!searchHint"
          :hide-details="!searchHint"
          class="search"
          data-test="search"
        />
      </v-card-title>
      <v-data-table-virtual
        class="overflow-hidden"
        :headers="headers"
        :header-props="{
          style: 'width: 50%',
        }"
        :no-data-text="noDataText"
        :items="displayRows"
        :sort-by="sortBy"
        :loading="loading > 0"
        multi-sort
        fixed-header
        density="compact"
      >
        <template #loading>
          <v-skeleton-loader type="table-row@10"></v-skeleton-loader>
        </template>
        <template #item.name="{ item }">
          <div @contextmenu="(event) => showContextMenu(event, item)">
            <v-tooltip
              :key="`${item.name}-${isPinned(item.name)}`"
              :open-delay="600"
              location="bottom"
            >
              <template #activator="{ props }">
                <v-icon
                  v-if="isPinned(item.name)"
                  v-bind="props"
                  class="pin-item"
                >
                  mdi-pin
                </v-icon>
              </template>
              <span>
                Pinned items remain at the top.<br />
                Right click to unpin.
              </span>
            </v-tooltip>
            {{ item.name }}<span v-if="item.derived">&nbsp;*</span>
          </div>
        </template>
        <template #item.value="{ item }">
          <value-widget
            :key="item.name"
            :value="item.value"
            :limits-state="item.limitsState"
            :counter="item.counter"
            :updates-since-change="item.updatesSinceChange"
            :parameters="[targetName, packetName, item.name]"
            :settings="[['WIDTH', '100%']]"
            :screen-time-zone="timeZone"
          />
        </template>
      </v-data-table-virtual>
    </v-card>
    <v-dialog
      v-model="optionsDialog"
      max-width="360px"
      persistent
      @keydown.esc="cancelOptions"
    >
      <v-card>
        <v-form v-model="optionsFormValid" @submit.prevent>
          <v-toolbar :height="24">
            <v-spacer />
            <span>Options</span>
            <v-spacer />
          </v-toolbar>
          <v-card-text>
            <div class="pa-3">
              <v-row>
                <v-number-input
                  v-model="optionsRefreshInterval"
                  control-variant="stacked"
                  :min="1"
                  :max="3600"
                  :step="1"
                  label="Refresh Interval (s)"
                  :rules="[rules.required, rules.min]"
                  data-test="refresh-interval"
                />
              </v-row>
              <v-row>
                <v-number-input
                  v-model="optionsStaleLimit"
                  control-variant="stacked"
                  :min="1"
                  :max="10000"
                  :step="1"
                  label="Time at which to mark data Stale (s)"
                  :rules="[rules.required, rules.min]"
                  min-width="280px"
                  data-test="stale-limit"
                />
              </v-row>
              <v-row class="mt-5">
                <v-spacer />
                <v-btn
                  variant="outlined"
                  class="mx-2"
                  data-test="options-cancel-btn"
                  @click="cancelOptions"
                >
                  Cancel
                </v-btn>
                <v-btn
                  type="submit"
                  color="primary"
                  class="mx-2"
                  :disabled="!optionsFormValid"
                  data-test="options-save-btn"
                  @click="saveOptions"
                >
                  Save
                </v-btn>
              </v-row>
            </div>
          </v-card-text>
        </v-form>
      </v-card>
    </v-dialog>
    <!-- Note we're using v-if here so it gets re-created each time and refreshes the list -->
    <open-config-dialog
      v-if="showOpenConfig"
      v-model="showOpenConfig"
      :config-key="configKey"
      @success="openConfiguration"
    />
    <!-- Note we're using v-if here so it gets re-created each time and refreshes the list -->
    <save-config-dialog
      v-if="showSaveConfig"
      v-model="showSaveConfig"
      :config-key="configKey"
      @success="saveConfiguration"
    />
    <v-menu v-model="contextMenuShown" :target="[x, y]" absolute>
      <v-list>
        <v-list-item
          v-for="(item, index) in contextMenuOptions"
          :key="index"
          @click.stop="item.action"
        >
          <v-list-item-title>{{ item.title }}</v-list-item-title>
        </v-list-item>
      </v-list>
    </v-menu>
  </div>
</template>

<script>
import { OpenC3Api } from '@openc3/js-common/services'
import {
  Config,
  OpenConfigDialog,
  SaveConfigDialog,
  TargetPacketItemChooser,
  TopBar,
} from '@openc3/vue-common/components'
import { ValueWidget } from '@openc3/vue-common/widgets'
import { useContainerHeight } from '@openc3/vue-common/composables'
import { SerialUpdater } from '@openc3/vue-common/util'
import { tokenizedSearch } from '@openc3/js-common/utils'
import {
  LATEST_MAX_TYPO_ITEMS,
  LATEST_MIN_SEARCH,
  latestListsAll,
  latestSelectionSearch,
  selectLatestItems,
} from './latestItems'
import { ValueAges } from './valueAges'

// Used in the menu and openConfiguration lookup
const valueTypeToRadioGroup = {
  FORMATTED: 'Formatted Items',
  CONVERTED: 'Converted Items',
  RAW: 'Raw Items',
}

export default {
  components: {
    TargetPacketItemChooser,
    ValueWidget,
    TopBar,
    OpenConfigDialog,
    SaveConfigDialog,
  },
  mixins: [Config],
  setup() {
    const containerHeight = useContainerHeight()

    return { containerHeight }
  },
  data() {
    return {
      panel: 0,
      loadingPacket: false,
      loadingTlmData: false,
      title: 'Packet Viewer',
      configKey: 'packet_viewer',
      showOpenConfig: false,
      showSaveConfig: false,
      timeZone: 'local',
      search: '',
      data: [],
      headers: [
        {
          title: 'Name',
          key: 'name',
          align: 'end',
        },
        { title: 'Value', key: 'value' },
      ],
      sortBy: [{ key: 'pinned', order: 'desc' }],
      optionsDialog: false,
      optionsFormValid: true,
      optionsRefreshInterval: 1,
      optionsStaleLimit: 30,
      rules: {
        required: (value) => !!value || 'Required',
        min: (value) => value >= 1 || 'Must be at least 1',
      },
      showIgnored: false,
      derivedLast: false,
      ignoredItems: [],
      derivedItems: [],
      updater: null,
      // 'target' or 'packet' when the polled target or packet no longer exists
      // (e.g. its plugin was uninstalled or reinstalled under another name),
      // otherwise null
      unavailable: null,
      checkingAvailability: false,
      availabilityCheckDelay: 0,
      nextAvailabilityCheck: 0,
      // Incremented by each packetChanged so a slower, older call can tell
      // that a newer selection replaced it while it was awaiting the API
      selectionGeneration: 0,
      unmounted: false,
      counter: 0,
      targetName: '',
      packetName: '',
      valueType: 'FORMATTED',
      refreshInterval: 1000,
      staleLimit: 30,
      rows: [],
      menuItems: [],
      itemsPerPage: 20,
      api: null,
      pinnedItems: [],
      contextMenuShown: false,
      itemName: '',
      x: 0,
      y: 0,
      // How many item names the target's LATEST has, null until they load
      latestNameCount: null,
      // How many LATEST items match the search, and how many of those are
      // polled: the pinned matches plus at most LATEST_MAX_ITEMS others
      latestMatchCount: 0,
      latestShownCount: 0,
      // The search the polled LATEST items were chosen for
      latestListedSearch: null,
    }
  },
  computed: {
    // Whether LATEST needs a search to list items, which is only once its
    // names have loaded and there are too many to poll them all
    latestNeedsSearch: function () {
      return (
        this.latestNameCount !== null && !latestListsAll(this.latestNameCount)
      )
    },
    // The search that LATEST's polled items are chosen for: '' when every
    // item is polled or the search is too short to list any
    latestSearch: function () {
      return latestSelectionSearch(this.search, this.latestNameCount ?? 0)
    },
    searchHint: function () {
      if (this.packetName !== 'LATEST' || !this.latestNeedsSearch) {
        return ''
      }
      if (!this.latestSearch) {
        return `Type at least ${LATEST_MIN_SEARCH} characters to list LATEST items`
      }
      if (this.latestShownCount < this.latestMatchCount) {
        return `Showing ${this.latestShownCount.toLocaleString()} of ${this.latestMatchCount.toLocaleString()} matches`
      }
      return ''
    },
    noDataText: function () {
      const search = this.search?.trim()
      if (this.packetName === 'LATEST') {
        if (this.latestNameCount === null) {
          return `Loading ${this.targetName} LATEST item names`
        }
        if (this.latestNeedsSearch) {
          if (!this.latestSearch) {
            return `Type at least ${LATEST_MIN_SEARCH} characters in Search to list LATEST items`
          }
          if (this.latestListedSearch !== this.latestSearch) {
            return `Searching ${this.targetName} LATEST item names for ${this.latestSearch}`
          }
        }
        if (search) {
          return `No ${this.targetName} LATEST item names match ${search}`
        }
      }
      return 'No data available'
    },
    // The rows matching the search, closest match first, with an item whose
    // full name was typed at the top. Typos are only allowed when no name
    // matches as typed. Only the item name is searched, not the live value,
    // which would make rows come and go as values change.
    displayRows: function () {
      if (!this.search?.trim()) {
        return this.rows
      }
      // Pinned items stay visible no matter what's typed
      const pinned = this.rows.filter((row) => row.pinned)
      const matches = tokenizedSearch(this.rows, this.search, 'name')
      return pinned.concat(matches.filter((row) => !row.pinned))
    },
    loading: function () {
      return this.loadingPacket || this.loadingTlmData
    },
    unavailableMessage: function () {
      const target = this.targetName
      const packet = this.packetName
      if (this.unavailable === 'target') {
        return `Target ${target} no longer exists, so ${target} ${packet} is not being updated. Updates resume if the target is reinstalled.`
      }
      if (packet === 'LATEST') {
        return `Target ${target} has no telemetry packets, so ${target} LATEST is not being updated. Updates resume once it has packets.`
      }
      return `Packet ${target} ${packet} no longer exists, so it is not being updated. Updates resume if the packet is reinstalled.`
    },
    menus: function () {
      return [
        {
          label: 'File',
          items: [
            {
              label: 'Options',
              icon: 'mdi-cog',
              command: () => {
                this.optionsRefreshInterval = this.refreshInterval / 1000
                this.optionsStaleLimit = this.staleLimit
                this.optionsDialog = true
              },
            },
            {
              divider: true,
            },
            {
              label: 'Open Configuration',
              icon: 'mdi-folder-open',
              command: () => {
                this.showOpenConfig = true
              },
            },
            {
              label: 'Save Configuration',
              icon: 'mdi-content-save',
              command: () => {
                this.showSaveConfig = true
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
        {
          label: 'View',
          items: [
            {
              label: 'Show Ignored Items',
              checkbox: true,
              checked: this.showIgnored,
              command: (item) => {
                this.showIgnored = !this.showIgnored
              },
            },
            {
              label: 'Display DERIVED Last',
              checkbox: true,
              checked: this.derivedLast,
              command: (item) => {
                this.derivedLast = !this.derivedLast
              },
            },
            {
              divider: true,
            },
            {
              radioGroup: true,
              value: this.valueType,
              default: 'FORMATTED',
              command: (value) => {
                this.valueType = value
              },
              choices: [
                {
                  label: valueTypeToRadioGroup['FORMATTED'],
                  value: 'FORMATTED',
                },
                {
                  label: valueTypeToRadioGroup['CONVERTED'],
                  value: 'CONVERTED',
                },
                {
                  label: valueTypeToRadioGroup['RAW'],
                  value: 'RAW',
                },
              ],
            },
          ],
        },
      ]
    },
    currentConfig: function () {
      return {
        target: this.targetName,
        packet: this.packetName,
        refreshInterval: this.refreshInterval,
        staleLimit: this.staleLimit,
        showIgnored: this.showIgnored,
        derivedLast: this.derivedLast,
        valueType: this.valueType,
        itemsPerPage: this.itemsPerPage,
        pinnedItems: this.pinnedItems,
      }
    },
    contextMenuOptions: function () {
      let options = []
      if (this.isPinned(this.itemName)) {
        options.push({
          title: 'Unpin Item',
          action: () => {
            this.contextMenuShown = false
            this.pinnedItems = this.pinnedItems.filter(
              (item) =>
                !(
                  item.target === this.targetName &&
                  item.packet === this.packetName &&
                  item.item === this.itemName
                ),
            )
          },
        })
      } else {
        options.push({
          title: 'Pin Item',
          action: () => {
            this.contextMenuShown = false
            this.pinnedItems.push({
              target: this.targetName,
              packet: this.packetName,
              item: this.itemName,
            })
          },
        })
      }
      return options
    },
  },
  watch: {
    showIgnored: function () {
      this.saveDefaultConfig(this.currentConfig)
    },
    derivedLast: function () {
      this.saveDefaultConfig(this.currentConfig)
    },
    valueType: function () {
      this.saveDefaultConfig(this.currentConfig)
    },
    // Create a watcher on refreshInterval so we can change the updater
    refreshInterval: function () {
      this.changeUpdater(false)
      this.saveDefaultConfig(this.currentConfig)
    },
    staleLimit: function () {
      this.saveDefaultConfig(this.currentConfig)
    },
    itemsPerPage: function () {
      this.saveDefaultConfig(this.currentConfig)
    },
    pinnedItems: {
      handler(_newVal, _oldVal) {
        this.saveDefaultConfig(this.currentConfig)
      },
      deep: true, // Because pinnedItems is an array
    },
    // A large target's LATEST only polls the items matching the search, so
    // fetch the new matches once typing pauses instead of waiting for the
    // next poll. A small target's search is always '' as it polls every item.
    latestSearch: function () {
      if (this.packetName !== 'LATEST') {
        return
      }
      clearTimeout(this.searchTimer)
      // Until the timer fires, polls keep the items chosen for the previous
      // search rather than looking up each partly typed one
      this.latestSearchPending = true
      this.searchTimer = setTimeout(() => {
        this.latestSearchPending = false
        if (
          this.packetName !== 'LATEST' ||
          this.unmounted ||
          this.unavailable
        ) {
          return
        }
        // Drop a response still coming for the previous search
        this.poller.reset()
        void this.poller.run() // Handles its own errors
      }, 300)
    },
    '$route.params': function ({ target, packet }) {
      this.packetChanged({
        targetName: target.toUpperCase(),
        packetName: packet.toUpperCase(),
      }).catch(console.error)
    },
  },
  async created() {
    this.api = new OpenC3Api()
    // Not reactive on purpose: LATEST on a large target lists hundreds of
    // thousands of names and Vue would wrap every one
    this.resetLatest()
    this.valueAges = new ValueAges() // Not reactive on purpose, as above
    // One request at a time: a large target (especially LATEST) can take
    // longer than the refresh interval to answer, and polling regardless
    // piles requests up on the server. Back off while requests are failing.
    this.poller = new SerialUpdater((isStale) => this.fetchTlm(isStale), {
      onError: (error) => this.handleUpdateError(error),
      backoff: { min: 1000, max: 30000 },
    })
    this.api
      .get_setting('time_zone')
      .then((response) => {
        if (response) {
          this.timeZone = response
        }
      })
      .catch((error) => {
        // Do nothing
      })

    // Called like /tools/packetviewer?config=temps
    if (this.$route.query && this.$route.query.config) {
      this.openConfiguration(this.$route.query.config, true) // routed
    } else {
      // Merge default config into the currentConfig in case default isn't yet defined
      let config = { ...this.currentConfig, ...this.loadDefaultConfig() }
      this.applyConfig(config)
      // Resolve target/packet from route params, falling back to saved config
      let target = this.$route.params.target
      let packet = this.$route.params.packet
      if (!target || !packet) {
        target = config.target
        packet = config.packet
        // Chooser probably won't be at the right packet so push the route
        if (target && packet) {
          this.$router.push({
            name: 'PackerViewer',
            params: { target, packet },
          })
        }
      }
      if (target && packet) {
        await this.packetChanged(
          {
            targetName: target.toUpperCase(),
            packetName: packet.toUpperCase(),
          },
          true,
        )
      } else {
        this.changeUpdater(true)
      }
    }
  },
  beforeUnmount() {
    // Stop pending packetChanged / checkAvailability calls from restarting polling
    // or routing back to Packet Viewer after the user has left
    this.unmounted = true
    clearTimeout(this.searchTimer)
    if (this.updater != null) {
      clearInterval(this.updater)
      this.updater = null
    }
  },
  methods: {
    saveOptions() {
      if (this.optionsRefreshInterval && this.optionsRefreshInterval >= 1) {
        this.refreshInterval = this.optionsRefreshInterval * 1000
      }
      if (this.optionsStaleLimit && this.optionsStaleLimit >= 1) {
        this.staleLimit = Number.parseInt(this.optionsStaleLimit)
      }
      this.optionsDialog = false
    },
    cancelOptions() {
      this.optionsRefreshInterval = this.refreshInterval / 1000
      this.optionsStaleLimit = this.staleLimit
      this.optionsDialog = false
    },
    showContextMenu(e, item) {
      e.preventDefault()
      this.itemName = item.name
      this.contextMenuShown = false
      this.x = e.clientX
      this.y = e.clientY
      this.$nextTick(() => {
        this.contextMenuShown = true
      })
    },
    isPinned(name) {
      return this.pinnedItems.find(
        (item) =>
          item.target === this.targetName &&
          item.packet === this.packetName &&
          item.item === name,
      )
    },
    // Pass recovering when reloading a packet that became available again:
    // if the target is gone once more it keeps waiting instead of clearing
    // the selection
    async packetChanged(event, force = false, recovering = false) {
      if (
        this.targetName === event.targetName &&
        this.packetName === event.packetName &&
        !force
      ) {
        return // No change
      }
      // The chooser clears its selection when the target has no packets or the
      // request failed (e.g. no permission). Nothing to look up in that case.
      if (!event.targetName || !event.packetName || this.unmounted) {
        return
      }
      const generation = ++this.selectionGeneration
      const isStale = () =>
        generation !== this.selectionGeneration || this.unmounted
      try {
        this.loadingPacket = true
        const target = await this.api.get_target(event.targetName)
        if (isStale()) {
          return
        }
        if (target) {
          this.ignoredItems = target.ignored_items
          this.targetName = event.targetName
          this.packetName = event.packetName
          const currentTarget = this.$route.params.target?.toUpperCase()
          const currentPacket = this.$route.params.packet?.toUpperCase()
          if (event.packetName === 'LATEST') {
            // For LATEST, we can't get specific packet derived items
            this.derivedItems = []
          } else {
            // Regular packet handling
            const derived = await this.api.get_packet_derived_items(
              event.targetName,
              event.packetName,
            )
            if (isStale()) {
              return
            }
            if (derived) {
              this.derivedItems = derived
            }
          }
          if (
            currentTarget !== event.targetName ||
            currentPacket !== event.packetName
          ) {
            this.saveDefaultConfig(this.currentConfig)
            this.$router.push({
              name: 'PackerViewer',
              params: {
                target: this.targetName,
                packet: this.packetName,
              },
              query: this.$route.query,
            })
          }
          // Cleared only once the reload succeeded so a failed recovery keeps
          // waiting for the packet
          this.unavailable = null
          this.changeUpdater(true)
        } else if (recovering) {
          // Gone again, e.g. mid-upgrade, so keep waiting for it
          this.setUnavailable('target')
        } else {
          // Probably got here from an old config or URL params that point to something that no longer exists
          // (e.g. the plugin that defined this target was deleted). Unset these to avoid API errors.
          this.unavailable = null
          this.targetName = null
          this.packetName = null
          this.$router.push({
            name: 'PackerViewer',
            params: {},
          })
        }
      } finally {
        // A newer call owns the loading state if this one was superseded
        if (generation === this.selectionGeneration) {
          this.loadingPacket = false
        }
      }
    },
    latestGetTlmValues(values) {
      if (values != null && values.length > 0) {
        this.counter += 1
        let derived = []
        let other = []
        this.latestItemNames.forEach((itemName, index) => {
          if (!this.showIgnored && this.ignoredItems.includes(itemName)) {
            return
          }
          const itemValue = values[index]
          if (itemValue) {
            const updatesSinceChange = this.valueAges.update(
              itemName,
              itemValue[0],
            )
            if (this.derivedItems.includes(itemName)) {
              derived.push({
                name: itemName,
                value: itemValue[0],
                limitsState: itemValue[1],
                derived: true,
                counter: this.counter,
                updatesSinceChange,
                pinned: this.isPinned(itemName),
              })
            } else {
              other.push({
                name: itemName,
                value: itemValue[0],
                limitsState: itemValue[1],
                derived: false,
                counter: this.counter,
                updatesSinceChange,
                pinned: this.isPinned(itemName),
              })
            }
          }
        })
        if (this.derivedLast) {
          this.rows = other.concat(derived)
        } else {
          this.rows = derived.concat(other)
        }
      }
    },
    changeUpdater(clearExisting) {
      if (this.updater != null) {
        clearInterval(this.updater)
        this.updater = null
      }
      if (clearExisting) {
        this.rows = []
        this.valueAges.clear()
        this.resetLatest()
        // Drop any response still coming for the previous packet and fetch the
        // new one right away
        this.poller.reset()
      }
      let loadingFirstTlm = false
      if (!this.rows.length) {
        this.loadingTlmData = true
        loadingFirstTlm = true
      }
      const update = () => {
        if (!this.targetName || !this.packetName) {
          if (loadingFirstTlm) {
            loadingFirstTlm = false
            this.loadingTlmData = false
          }
          return // noop if target/packet aren't set
        }
        // While the target or packet is gone only check whether it has come
        // back, with calls that return empty results rather than raising
        // errors the API logs
        if (this.unavailable) {
          if (Date.now() >= this.nextAvailabilityCheck) {
            void this.checkAvailability() // Handles its own errors
          }
          return
        }

        void this.poller.run() // Handles its own errors
        if (loadingFirstTlm) {
          loadingFirstTlm = false
          this.loadingTlmData = false
        }
      }
      update() // Fetch immediately
      this.updater = setInterval(update, this.refreshInterval)
    },
    // Fetches the selected packet once. Run through this.poller, which calls
    // handleUpdateError if this rejects. isStale() returns true once the
    // selection changed, so a late response isn't shown for the new one.
    fetchTlm(isStale) {
      if (this.packetName === 'LATEST') {
        return this.fetchLatest(isStale)
      }
      return this.api
        .get_tlm_packet(
          this.targetName,
          this.packetName,
          this.valueType,
          this.staleLimit,
        )
        .then((data) => {
          // Make sure data isn't null or undefined. Note this is the only valid use of == or !=
          if (data == null || isStale()) {
            return
          }
          this.counter += 1
          let derived = []
          let other = []
          data.forEach((value) => {
            // Before the ignored check so hidden items keep aging
            const updatesSinceChange = this.valueAges.update(value[0], value[1])
            if (!this.showIgnored && this.ignoredItems.includes(value[0])) {
              return
            }
            if (this.derivedItems.includes(value[0])) {
              derived.push({
                name: value[0],
                value: value[1],
                limitsState: value[2],
                derived: true,
                counter: this.counter,
                updatesSinceChange,
                pinned: this.isPinned(value[0]),
              })
            } else {
              other.push({
                name: value[0],
                value: value[1],
                limitsState: value[2],
                derived: false,
                counter: this.counter,
                updatesSinceChange,
                pinned: this.isPinned(value[0]),
              })
            }
          })
          if (this.derivedLast) {
            this.rows = other.concat(derived)
          } else {
            this.rows = derived.concat(other)
          }
        })
    },
    // Forgets LATEST's item names and the items being polled, e.g. when
    // another target is selected
    resetLatest() {
      this.latestNames = null
      this.latestNameRows = null
      this.latestNameSet = null
      this.latestNameCount = null
      // What the polled items were chosen for: value type, search and pins
      this.latestKey = null
      this.latestItemNames = []
      this.latestAvailable = []
      this.latestMatchCount = 0
      this.latestShownCount = 0
      this.latestListedSearch = null
    },
    // Names of the items pinned in this target's LATEST
    latestPinnedNames() {
      return this.pinnedItems
        .filter(
          (item) => item.target === this.targetName && item.packet === 'LATEST',
        )
        .map((item) => item.item)
    },
    // LATEST has no packet to request, so find the target's item names once,
    // then poll the pinned items and either every other item (small target)
    // or the closest matches to the search (large target). The value type
    // available for each is looked up whenever that list changes.
    fetchLatest(isStale) {
      if (!this.latestNames) {
        const targetName = this.targetName
        return this.api.get_all_tlm_item_names(targetName).then((names) => {
          // get_all_tlm_item_names returns [] rather than raising when the
          // target (or its packets, mid-upgrade) doesn't exist. Don't cache
          // that as the item list: treat it as a failure so the target is
          // checked and discovery is retried on the next update.
          if (!names?.length) {
            throw new Error(`No telemetry items found for ${targetName}`)
          }
          if (isStale()) {
            return
          }
          this.latestNames = names
          this.latestNameRows = names.map((name) => ({ name }))
          this.latestNameSet = new Set(names)
          this.latestNameCount = names.length
          return this.fetchLatest(isStale)
        })
      }
      const pinned = this.latestPinnedNames()
      const search = this.latestSearch
      const key = [this.valueType, this.showIgnored, search, ...pinned].join(
        '\n',
      )
      if (key === this.latestKey || this.latestSearchPending) {
        if (!this.latestAvailable.length) {
          return Promise.resolve() // Nothing pinned or searched for
        }
        return this.api
          .get_tlm_values(this.latestAvailable, this.staleLimit)
          .then((values) => {
            if (!isStale()) {
              this.latestGetTlmValues(values)
            }
          })
      }
      const { itemNames, matchCount, shownCount } = selectLatestItems({
        names: this.latestNames,
        nameSet: this.latestNameSet,
        search,
        pinned,
        hidden: new Set(this.showIgnored ? [] : this.ignoredItems),
        find: (text) =>
          tokenizedSearch(this.latestNameRows, text, 'name', {
            typos: this.latestNames.length <= LATEST_MAX_TYPO_ITEMS,
          }).map((row) => row.name),
      })
      this.latestMatchCount = matchCount
      this.latestShownCount = shownCount
      if (!itemNames.length) {
        this.latestKey = key
        this.latestListedSearch = search
        this.latestItemNames = []
        this.valueAges.clear()
        this.latestAvailable = []
        this.rows = []
        return Promise.resolve()
      }
      const targetName = this.targetName
      const valueType = this.valueType
      // Build items array in format TGT__LATEST__ITEM__TYPE
      const items = itemNames.map(
        (item) => `${targetName}__LATEST__${item}__${valueType}`,
      )
      return this.api
        .get_tlm_available(items)
        .then((available) => {
          if (!available || isStale()) {
            return null
          }
          this.latestKey = key
          this.latestListedSearch = search
          this.latestItemNames = itemNames
          this.valueAges.retain(itemNames)
          this.latestAvailable = available
          return this.api.get_tlm_values(available, this.staleLimit)
        })
        .then((values) => {
          if (values && !isStale()) {
            this.latestGetTlmValues(values)
          }
        })
    },
    handleUpdateError(error) {
      console.error(error)
      void this.checkAvailability() // Handles its own errors
    },
    // A failed update can mean the target or packet was removed for good or
    // that its plugin is being upgraded (which removes and re-adds the
    // target). Stop requesting telemetry while it is gone, and reload the
    // packet once it exists again.
    async checkAvailability() {
      // Skip if a check is already running (get_target can be slow) or a
      // packet is loading, which starts its own updates
      if (this.checkingAvailability || this.loadingPacket) {
        return
      }
      this.checkingAvailability = true
      const generation = this.selectionGeneration
      const targetName = this.targetName
      const packetName = this.packetName
      try {
        const unavailable = await this.findUnavailable(targetName, packetName)
        if (generation !== this.selectionGeneration || this.unmounted) {
          return // The user picked another packet or left while we checked
        }
        if (unavailable) {
          this.setUnavailable(unavailable)
        } else if (this.unavailable) {
          // Reload so derived and ignored items match the reinstalled packet
          await this.packetChanged({ targetName, packetName }, true, true)
        }
      } catch {
        // The API may be restarting, or the reload failed because the plugin
        // is still being installed. Keep checking.
        if (this.unavailable) {
          this.setUnavailable(this.unavailable)
        }
      } finally {
        this.checkingAvailability = false
      }
    },
    // Returns 'target' or 'packet' for whichever no longer exists, or null.
    // These calls return null or [] rather than raising, so the API logs
    // nothing however long the tab waits.
    async findUnavailable(targetName, packetName) {
      const target = await this.api.get_target(targetName)
      if (!target) {
        return 'target'
      }
      if (packetName === 'LATEST') {
        const items = await this.api.get_all_tlm_item_names(targetName)
        return items?.length ? null : 'packet'
      }
      const packets = await this.api.get_all_tlm_names(targetName, true) // include hidden
      return packets?.includes(packetName) ? null : 'packet'
    },
    setUnavailable(kind) {
      // Back off while it stays gone, since a tab can be left open for days
      this.availabilityCheckDelay = this.unavailable
        ? Math.min(this.availabilityCheckDelay * 2, 30000)
        : this.refreshInterval
      this.nextAvailabilityCheck = Date.now() + this.availabilityCheckDelay
      this.unavailable = kind
      this.rows = []
    },
    resetConfig: function () {
      this.refreshInterval = 1000
      this.staleLimit = 30
      this.showIgnored = false
      this.derivedLast = false
      this.valueType = 'FORMATTED'
      this.itemsPerPage = 20
      this.pinnedItems = []
    },
    applyConfig: function (config) {
      this.targetName = config.target
      this.packetName = config.packet
      this.refreshInterval = config.refreshInterval || 1000
      this.staleLimit = config.staleLimit || 30
      this.showIgnored = config.showIgnored || false
      this.derivedLast = config.derivedLast || false
      this.valueType = config.valueType || 'FORMATTED'
      this.itemsPerPage = config.itemsPerPage || 20
      this.pinnedItems = config.pinnedItems || []
    },
    openConfiguration: function (name, routed = false) {
      // Always pass routed=true to prevent openConfigBase's query-only push
      // from racing with packetChanged and reverting to old params
      this.openConfigBase(name, true, async (config) => {
        this.applyConfig(config)
        if (
          this.$route.params.target !== config.target ||
          this.$route.params.packet !== config.packet ||
          this.$route.query.config !== name
        ) {
          this.$router.push({
            name: 'PackerViewer',
            params: {
              target: config.target,
              packet: config.packet,
            },
            query: {
              config: name,
            },
          })
        }
        if (config.target && config.packet) {
          await this.packetChanged(
            {
              targetName: config.target.toUpperCase(),
              packetName: config.packet.toUpperCase(),
            },
            true,
          )
        }
      })
    },
    saveConfiguration: function (name) {
      this.saveConfigBase(name, this.currentConfig)
    },
  },
}
</script>

<style scoped>
a {
  color: blue;
}

.pin-item {
  float: left;
}

/* The global .search style colors the whole input, which includes the LATEST
   hint below the box. Color only the box so the hint sits on the header. */
.search {
  background-color: transparent;
}
.search :deep(.v-field) {
  background-color: var(--color-background-base-default);
}
</style>
