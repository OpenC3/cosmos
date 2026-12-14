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
#
# A portion of this file was funded by Blue Origin Enterprises, L.P.
# See https://github.com/OpenC3/cosmos/pull/1957
-->

<template>
  <div @click.prevent="$emit('click')">
    <v-card>
      <v-toolbar
        v-show="!hideToolbarData"
        height="24"
        class="pl-2 pr-2"
        :class="selectedGraphId === id ? 'active' : ''"
      >
        <v-btn
          v-show="errors.length !== 0"
          class="mx-2"
          icon="mdi-alert"
          density="compact"
          variant="text"
          aria-label="Show Errors"
          @click="
            () => {
              errorDialog = true
            }
          "
        />

        <v-btn
          icon="mdi-pencil"
          variant="text"
          density="compact"
          data-test="edit-graph-icon"
          aria-label="Edit Graph"
          @click="
            () => {
              editGraph = true
            }
          "
        />

        <v-tooltip
          v-if="legendHidden"
          text="Legend hidden. Restore via Graph > Settings dialog."
          location="bottom"
        >
          <template #activator="{ props }">
            <v-icon v-bind="props" size="small" class="mx-1">
              mdi-information-outline
            </v-icon>
          </template>
        </v-tooltip>

        <v-spacer />
        <span> {{ title }} </span>
        <v-spacer />

        <template v-if="expand">
          <v-btn
            v-if="calcFullSize"
            icon="mdi-arrow-collapse"
            variant="text"
            density="compact"
            data-test="collapse-all"
            @click="collapseAll"
          />
          <v-btn
            v-else
            icon="mdi-arrow-expand"
            variant="text"
            density="compact"
            data-test="expand-all"
            @click="expandAll"
          />

          <v-btn
            v-if="fullWidth"
            icon="mdi-arrow-collapse-horizontal"
            variant="text"
            density="compact"
            data-test="collapse-width"
            @click="collapseWidth"
          />
          <v-btn
            v-else
            icon="mdi-arrow-expand-horizontal"
            variant="text"
            density="compact"
            data-test="expand-width"
            @click="expandWidth"
          />

          <v-btn
            v-if="fullHeight"
            icon="mdi-arrow-collapse-vertical"
            variant="text"
            density="compact"
            data-test="collapse-height"
            @click="collapseHeight"
          />
          <v-btn
            v-else
            icon="mdi-arrow-expand-vertical"
            variant="text"
            density="compact"
            data-test="expand-height"
            @click="expandHeight"
          />
        </template>

        <v-btn
          v-if="expand"
          icon="mdi-window-minimize"
          variant="text"
          density="compact"
          data-test="minimize-screen-icon"
          @click="minMaxTransition"
        />
        <v-btn
          v-else
          icon="mdi-window-maximize"
          variant="text"
          density="compact"
          data-test="maximize-screen-icon"
          @click="minMaxTransition"
        />

        <v-btn
          icon="mdi-close-box"
          variant="text"
          density="compact"
          data-test="close-graph-icon"
          @click.stop="$emit('close-graph')"
        />
      </v-toolbar>

      <v-expand-transition @after-enter="resize">
        <div v-show="expand" id="chart" ref="chart" class="pa-1">
          <div :id="`chart${id}`"></div>
          <div id="betweenCharts"></div>
          <div v-show="showOverview" :id="`overview${id}`"></div>
        </div>
      </v-expand-transition>
    </v-card>

    <!-- Edit graph dialog -->
    <graph-edit-dialog
      v-if="editGraph"
      v-model="editGraph"
      v-model:x-axis-item="xAxisItem"
      :draw-style="drawStyle"
      :title="title"
      :legend-position="legendPosition"
      :items="items"
      :graph-min-y="graphMinY"
      :graph-max-y="graphMaxY"
      :graph-min-x="graphMinX"
      :graph-max-x="graphMaxX"
      :lines="lines"
      :colors="colors"
      :start-date-time="graphStartDateTime"
      :end-date-time="graphEndDateTime"
      :time-type="timeType"
      :time-zone="timeZone"
      :x-axis-item-packet="allowableXAxisItemPacket"
      :x-axis-is-time="xAxisIsTime"
      @remove="removeItems([$event])"
      @ok="editGraphClose"
      @cancel="editGraph = false"
    />

    <!-- Error dialog -->
    <v-dialog v-model="errorDialog" max-width="600">
      <v-toolbar height="24">
        <v-spacer />
        <span> Errors </span>
        <v-spacer />
      </v-toolbar>
      <v-card class="pa-3">
        <v-row dense>
          <v-text-field
            v-model="title"
            readonly
            hide-details
            class="pb-2"
            label="Graph Title"
          />
        </v-row>
        <v-row class="my-3">
          <v-textarea readonly rows="8" :model-value="error" />
        </v-row>
        <v-row>
          <v-btn block @click="clearErrors"> Clear </v-btn>
        </v-row>
      </v-card>
    </v-dialog>

    <!-- Edit right click context menu -->
    <v-menu
      v-if="editGraphMenu"
      v-model="editGraphMenu"
      :target="[editGraphMenuX, editGraphMenuY]"
      absolute
    >
      <v-list>
        <v-list-item @click="editGraph = true">
          <v-list-item-title style="cursor: pointer">
            Edit {{ title }}
          </v-list-item-title>
        </v-list-item>
      </v-list>
    </v-menu>

    <graph-edit-item-dialog
      v-if="editItem"
      v-model="editItem"
      :colors="colors"
      :item="selectedItem"
      @change-color="changeColor"
      @change-limits="changeLimits"
      @cancel="editItem = false"
      @close="closeEditItem"
    />

    <!-- Edit Item right click context menu -->
    <v-menu
      v-if="itemMenu"
      v-model="itemMenu"
      :target="[itemMenuX, itemMenuY]"
      absolute
    >
      <v-list nav density="compact">
        <v-list-subheader>
          {{ selectedItem.targetName }}
          {{ selectedItem.packetName }}
          {{ selectedItem.itemName }}
        </v-list-subheader>
        <v-list-item @click="editItem = true">
          <template #prepend>
            <v-icon icon="mdi-pencil" />
          </template>
          <v-list-item-title> Edit </v-list-item-title>
        </v-list-item>
        <v-list-item @click="clearData([selectedItem])">
          <template #prepend>
            <v-icon icon="mdi-eraser" />
          </template>
          <v-list-item-title> Clear </v-list-item-title>
        </v-list-item>
        <v-list-item @click="removeItems([selectedItem])">
          <template #prepend>
            <v-icon icon="mdi-delete" />
          </template>
          <v-list-item-title> Delete </v-list-item-title>
        </v-list-item>
      </v-list>
    </v-menu>

    <!-- Edit Legend right click context menu -->
    <v-menu
      v-if="legendMenu"
      v-model="legendMenu"
      :target="[legendMenuX, legendMenuY]"
      absolute
    >
      <v-list>
        <v-list-item @click="moveLegend('top')">
          <v-list-item-title style="cursor: pointer">
            Legend Top
          </v-list-item-title>
        </v-list-item>
        <v-list-item @click="moveLegend('bottom')">
          <v-list-item-title style="cursor: pointer">
            Legend Bottom
          </v-list-item-title>
        </v-list-item>
        <v-list-item @click="moveLegend('left')">
          <v-list-item-title style="cursor: pointer">
            Legend Left
          </v-list-item-title>
        </v-list-item>
        <v-list-item @click="moveLegend('right')">
          <v-list-item-title style="cursor: pointer">
            Legend Right
          </v-list-item-title>
        </v-list-item>
        <v-divider />
        <v-list-item @click="legendHide">
          <v-list-item-title style="cursor: pointer">
            Hide Legend
          </v-list-item-title>
        </v-list-item>
      </v-list>
    </v-menu>

    <div v-if="!sparkline" ref="info" class="u-series">
      <v-tooltip
        text="Click item to toggle, Right click to edit"
        location="top"
      >
        <template #activator="{ props }">
          <v-icon v-bind="props"> mdi-information-variant-circle </v-icon>
        </template>
      </v-tooltip>
    </div>
  </div>
</template>

<script>
import GraphEditDialog from './GraphEditDialog.vue'
import GraphEditItemDialog from './GraphEditItemDialog.vue'
import uPlot from 'uplot'
import bs from 'binary-search'
import {
  OpenC3Api,
  Cable,
  logUnlessAuthRequired,
} from '@openc3/js-common/services'
import { useStore } from '@/plugins/store'
import { TimeFilters } from '@/util'
import 'uplot/dist/uPlot.min.css'

const DEFAULT_X_AXIS_ITEM = '__time'
// Max milliseconds to spend processing buffered data per animation frame
// before yielding back to the browser for rendering
// We're calling requestAnimationFrame which is typically 60Hz or every 16.667ms
// A good rule of thumb is to stay within roughly half the frame budget, so 8–10ms.
// This leaves the other ~7–8ms for the browser to do layout, paint, compositing, and GC.
const MAX_PROCESSING_MS = 10
// Deadband (seconds) applied when comparing the projected realtime x-axis max
// against the newest received x-axis value. Small enough that a real offset is
// corrected immediately, large enough that normal packet arrival jitter does
// not re-anchor (and thus horizontally shift) the plot on every sample.
const REALTIME_ANCHOR_TOLERANCE = 0.25
// Minimum on screen movement (CSS pixels) of the right edge required to bother
// applying a new realtime x scale. With a wide window a single animation frame
// can move the axis a small fraction of a pixel, and every applied scale costs
// a full uPlot redraw.
const MIN_SCROLL_PIXELS = 0.5
// How far past the newest point the realtime right edge may scroll, as a
// fraction of secondsGraphed, before it stops advancing. Without this the axis
// scrolls forever when data stops arriving (interface down, reduced streaming
// with no producer) and the data eventually leaves the window entirely, so the
// graph goes blank. At 0.5 the newest data is still visible in the left half of
// the window when scrolling stops.
const MAX_EMPTY_WINDOW_FRACTION = 0.5

export default {
  components: {
    GraphEditDialog,
    GraphEditItemDialog,
  },
  mixins: [TimeFilters],
  props: {
    id: {
      type: Number,
      required: true,
    },
    selectedGraphId: {
      type: Number,
      default: null,
    },
    state: {
      type: String,
      required: true,
    },
    // start time in nanoseconds to start the graph
    // this allows multiple graphs to be synchronized
    startTime: {
      type: Number,
      default: null,
    },
    // Start times keyed by time type ('PACKET' / 'RECEIVED') in nanoseconds.
    // Overrides startTime so graphs using different time types each get a
    // start time taken in their own time type.
    startTimes: {
      type: Object,
      default: null,
    },
    secondsGraphed: {
      type: Number,
      required: true,
    },
    pointsSaved: {
      type: Number,
      required: true,
    },
    pointsGraphed: {
      type: Number,
      required: true,
    },
    refreshIntervalMs: {
      type: Number,
      default: 200,
    },
    hideToolbar: {
      type: Boolean,
      default: false,
    },
    hideOverview: {
      type: Boolean,
      default: false,
    },
    hideLegend: {
      type: Boolean,
      default: false,
    },
    sparkline: {
      type: Boolean,
      default: false,
    },
    initialItems: {
      type: Array,
      default: () => [],
    },
    initialXAxisItem: {
      type: String,
      default: DEFAULT_X_AXIS_ITEM,
    },
    // These allow the parent to force a specific height and/or width
    height: {
      type: Number,
      default: null,
    },
    width: {
      type: Number,
      default: null,
    },
    timeZone: {
      type: String,
      default: 'local',
    },
  },
  emits: [
    'click',
    'close-graph',
    'edit',
    'error',
    'min-max-graph',
    'pause',
    'recovered',
    'resize',
    'start',
    'started',
    'hide-legend',
  ],
  setup() {
    const store = useStore()
    return { store }
  },
  data() {
    return {
      api: null,
      lines: [],
      active: true,
      expand: true,
      fullWidth: true,
      fullHeight: true,
      graph: null,
      editGraph: false,
      editGraphMenu: false,
      editGraphMenuX: 0,
      editGraphMenuY: 0,
      editItem: false,
      itemMenu: false,
      itemMenuX: 0,
      itemMenuY: 0,
      legendMenu: false,
      legendMenuX: 0,
      legendMenuY: 0,
      legendHidden: this.hideLegend,
      legendPosition: 'bottom',
      selectedItem: null,
      hideToolbarData: this.hideToolbar,
      showOverview: !this.hideOverview,
      hideOverviewData: this.hideOverview,
      title: '',
      overview: null,
      data: [[]],
      dataChanged: false,
      interval: null,
      graphMinY: null,
      graphMaxY: null,
      graphMinX: null,
      graphMaxX: null,
      graphStartDateTime: null,
      graphEndDateTime: null,
      // 'PACKET' or 'RECEIVED': which time selects the data and is graphed as __time
      timeType: 'PACKET',
      xAxisItem: this.initialXAxisItem, // '__time' or something like 'DECOM__TLM__INST__ADCS__RECEIVED_COUNT__CONVERTED'
      drawStyle: 'lines', // 'lines' or 'points'
      indexes: {},
      items: this.initialItems,
      graphItems: [],
      lastPlaybackDateTime: null,
      limitsValues: [],
      drawInterval: null,
      zoomChart: false,
      zoomOverview: false,
      cable: new Cable(),
      subscription: null,
      needToUpdate: false,
      pendingData: [],
      processingRAF: null,
      scrollingRAF: null,
      realtimeXAxisAnchor: null,
      realtimeXAxisAnchorTime: null,
      lastScrolledMax: null,
      lastOverviewScaleTime: 0,
      lastOverviewSelectTime: 0,
      lastRenderTime: 0,
      subscribeTime: null,
      emptyDataNotified: false,
      notifyNonNumeric: false,
      errorDialog: false,
      errors: [],
      colorIndex: 0,
      colors: [
        // The first 3 are taken from the Astro css definitions for
        // --color-data-visualization-1 through 3
        '#00c7cb',
        '#938bdb',
        '#4dacff',
        'lime',
        'darkorange',
        'red',
        'gold',
        'hotpink',
        'tan',
        'cyan',
        'maroon',
        'blue',
        'teal',
        'purple',
        'green',
        'brown',
        'lightblue',
        'white',
        'black',
      ],
    }
  },
  computed: {
    // The shared start time, but only if it was taken in our time type.
    // A packet time start sent as a received time start (or the reverse)
    // selects the wrong data when the two clocks differ.
    sharedStartTime: function () {
      if (this.startTimes) {
        return this.startTimes[this.timeType] ?? null
      }
      // startTime alone is always a packet time
      return this.timeType === 'PACKET' ? this.startTime : null
    },
    calcFullSize: function () {
      return this.fullWidth || this.fullHeight
    },
    error: function () {
      if (this.errorDialog && this.errors.length > 0) {
        return JSON.stringify(this.errors, null, 4)
      }
      return null
    },
    itemSubscriptionKeys: function () {
      return this.items.map(this.subscriptionKey)
    },
    allowableXAxisItemPacket: function () {
      if (!this.canUseCustomXAxisItem || this.items.length === 0) {
        return undefined
      }
      const { targetName, packetName } = this.items[0]
      return { targetName, packetName }
    },
    canUseCustomXAxisItem: function () {
      // Make sure we're not mixing packets, because items from different packets will be received at different times.
      // If it was mixed, e.g. `xAxisItem` is 'INST__ADCS__RECEIVED_COUNT' and you were graphing
      // 'INST__HEALTH_STATUS__TEMP1', then the `received` handler wouldn't know which x-axis values to apply to the
      // received TEMP1 data points.
      if (this.items.length === 0) {
        return true
      }
      const { targetName, packetName } = this.items[0]
      return this.items.every(
        (item) =>
          item.targetName === targetName && item.packetName === packetName,
      )
    },
    actualXAxisItem: function () {
      if (this.canUseCustomXAxisItem && this.xAxisItem) {
        return this.xAxisItem
      } else {
        return DEFAULT_X_AXIS_ITEM
      }
    },
    xAxisConverter: function () {
      if (this.xAxisIsDefault) {
        return (val) => val / 1_000_000_000.0 // nsec to sec
      }
      return (val) => val
    },
    xAxisFormatter: function () {
      return (val) => {
        if (val == null) {
          return '--'
        } else if (this.xAxisIsTime) {
          // Convert the unix timestamp into a formatted date / time
          return this.formatSeconds(val, this.timeZone)
        }
        return val
      }
    },
    xAxisLabel: function () {
      if (this.xAxisIsDefault) {
        return this.timeType === 'RECEIVED' ? 'Received Time' : 'Packet Time'
      }
      // A custom x axis item can be one of the times too
      switch (this.actualXAxisItem.split('__').at(4)) {
        case 'PACKET_TIMESECONDS':
          return 'Packet Time'
        case 'RECEIVED_TIMESECONDS':
          return 'Received Time'
      }
      return this.actualXAxisItem.split('__').at(-2)
    },
    xAxisIsDefault: function () {
      return this.actualXAxisItem === DEFAULT_X_AXIS_ITEM
    },
    xAxisIsTime: function () {
      const timeItems = ['PACKET_TIMESECONDS', 'RECEIVED_TIMESECONDS']
      return (
        this.xAxisIsDefault ||
        timeItems.includes(this.actualXAxisItem.split('__').at(4))
      )
    },
    xAxisIsAlsoGraphedItem: function () {
      return this.itemSubscriptionKeys.includes(this.actualXAxisItem)
    },
    playbackMode: function () {
      return this.store.playback.playbackMode
    },
    playbackDateTime: function () {
      return this.store.playback.playbackDateTime
    },
    playbackStep: function () {
      return this.store.playback.playbackStep
    },
  },
  watch: {
    hideLegend: function (newVal) {
      this.legendHidden = newVal
    },
    legendHidden: function (newVal) {
      this.applyHideLegend(newVal)
    },
    notifyNonNumeric: function () {
      // This is a watcher on a boolean so that it only happens once per graph.
      // Otherwise, we spam the $notify function while receiving e.g. an array item.
      this.$notify.caution({
        title: 'Non-numeric item',
        body: 'Received ungraphable data.',
      })
    },
    state: function (newState, oldState) {
      switch (newState) {
        case 'start':
          // Only subscribe if we were previously stopped
          // If we were paused we do nothing ... see the data function
          if (oldState === 'stop') {
            this.startGraph()
          } else {
            this.startRealtimeScrolling()
          }
          break
        case 'pause':
          this.stopRealtimeScrolling()
          break
        case 'stop':
          this.stopGraph()
          break
      }
    },
    playbackMode: function (_newState, _oldState) {
      if (this.playbackMode === 'playback') {
        this.setupPlaybackMode()
      } else {
        // realtime
        this.lastPlaybackDateTime = null
        this.clearAllData()
        this.startGraph()
      }
    },
    playbackDateTime: function (_newState, _oldState) {
      if (this.playbackMode === 'playback') {
        if (
          this.lastPlaybackDateTime === null ||
          this.lastPlaybackDateTime > this.playbackDateTime
        ) {
          // If we are going backwards in time we need to clear the data
          this.clearAllData()
        } else {
          // Track that we're waiting for playback data
          // Increment store counter so skip buttons are disabled until all graphs finish loading
          this.store.updatePlayback({
            playbackLoading: this.store.playback.playbackLoading + 1,
          })
          this.api
            .get_tlm_values(
              this.graphItems,
              30, // stale timeout
              null, // no cache timeout
              this.lastPlaybackDateTime, // start time
              this.playbackDateTime, // end time
            )
            .then((data) => {
              if (data.length > 0) {
                // Normalize single-row response to match multi-row format
                // Multi-row: [[row0col0, row0col1, ...], [row1col0, ...]]
                // Single-row: [col0, col1, ...] — wrap in an array
                const rows =
                  Array.isArray(data[0]) && Array.isArray(data[0][0])
                    ? data
                    : [data]
                for (const row of rows) {
                  for (let j = 0; j < row.length; j++) {
                    this.data[j].push(row[j][0])
                  }
                }
              }
              this.dataChanged = true
              this.updateGraphData()
            })
            .catch((error) => {
              console.error('Error fetching playback telemetry:', error)
            })
            .finally(() => {
              // Decrement store counter now that playback request has completed
              this.store.updatePlayback({
                playbackLoading: Math.max(
                  0,
                  this.store.playback.playbackLoading - 1,
                ),
              })
            })
        }
        this.lastPlaybackDateTime = this.playbackDateTime
      }
    },
    data: function (newData, oldData) {
      this.dataChanged = true
    },
    graphMinY: function (newVal, oldVal) {
      let val = Number.parseFloat(newVal)
      if (Number.isFinite(val)) {
        this.graphMinY = val
      }
      this.setGraphRange()
    },
    graphMaxY: function (newVal, oldVal) {
      let val = Number.parseFloat(newVal)
      if (Number.isFinite(val)) {
        this.graphMaxY = val
      }
      this.setGraphRange()
    },
    graphMinX: function (newVal) {
      let val = Number.parseFloat(newVal)
      if (Number.isFinite(val)) {
        this.graphMinX = val
      }
      this.setGraphRange()
    },
    graphMaxX: function (newVal) {
      let val = Number.parseFloat(newVal)
      if (Number.isFinite(val)) {
        this.graphMaxX = val
      }
      this.setGraphRange()
    },
    graphStartDateTime: function (newVal, oldVal) {
      if (newVal && typeof newVal === 'string') {
        this.graphStartDateTime =
          this.parseDateTime(this.graphStartDateTime, this.timeZone) * 1000000
        if (this.graphStartDateTime !== oldVal) {
          this.needToUpdate = true
        }
      } else if (newVal === null && oldVal) {
        // If they clear the start date time we need to update
        this.graphStartDateTime = null
        this.needToUpdate = true
      }
    },
    graphEndDateTime: function (newVal, oldVal) {
      if (newVal && typeof newVal === 'string') {
        this.graphEndDateTime =
          this.parseDateTime(this.graphEndDateTime, this.timeZone) * 1000000
        if (this.graphEndDateTime !== oldVal) {
          this.needToUpdate = true
        }
      } else if (newVal === null && oldVal) {
        // If they clear the end date time we need to update
        this.graphEndDateTime = null
        this.needToUpdate = true
      }
      if (this.graphEndDateTime) {
        this.stopRealtimeScrolling()
      } else {
        this.startRealtimeScrolling()
      }
    },
    actualXAxisItem: function (newVal, oldVal) {
      this.rebuildChart()
    },
    drawStyle: function () {
      if (!this.graph || this.items.length === 0) return
      for (let i = this.items.length; i >= 1; i--) {
        this.graph.delSeries(i)
      }
      for (let i = 0; i < this.items.length; i++) {
        this.graph.addSeries(this.createSeriesConfig(this.items[i]), i + 1)
      }
      this.graph.setData(this.data)
    },
    refreshIntervalMs: function (val) {
      if (this.interval) {
        clearInterval(this.interval)
        this.interval = setInterval(() => {
          this.updateGraphData()
        }, val)
      }
    },
  },
  created() {
    this.api = new OpenC3Api()
    this.title = `Graph ${this.id}`
    for (const [index, item] of this.items.entries()) {
      this.data.push([]) // initialize the empty data arrays
      this.indexes[this.subscriptionKey(item)] = index + 1
      if (item.color === undefined) {
        item.color = this.colors[this.colorIndex]
      }
      this.colorIndex++
      if (this.colorIndex === this.colors.length) {
        this.colorIndex = 0
      }
    }
  },
  mounted() {
    // This code allows for temporary pulling in a patched uPlot
    // Also note you need to add 'async' before the mounted method for await
    // const plugin = document.createElement('script')
    // plugin.setAttribute(
    //   'src',
    //   'https://leeoniya.github.io/uPlot/dist/uPlot.iife.min.js'
    // )
    // plugin.async = true
    // document.head.appendChild(plugin)
    // await new Promise(r => setTimeout(r, 500)) // Allow the js to load

    // TODO: This is demo / performance code of multiple items with many data points
    // 10 items at 500,000 each renders immediately and uses 180MB in Chrome
    // Refresh still works, chrome is sluggish but once you pause it is very performant
    // 500,000 pts at 1Hz is 138.9hrs .. almost 6 days
    //
    // 10 items at 100,000 each is very performant ... 1,000,000 pts is Qt TlmGrapher default
    // 100,000 pts at 1Hz is 27.8hrs
    //
    // 100,000 takes 40ms, Chrome uses 160MB
    // this.data = []
    // const dataPoints = 100000
    // const items = 10
    // let pts = new Array(dataPoints)
    // let times = new Array(dataPoints)
    // let time = 1589398007
    // let series = [{}]
    // for (let i = 0; i < dataPoints; i++) {
    //   times[i] = time
    //   pts[i] = i
    //   time += 1
    // }
    // this.data.push(times)
    // for (let i = 0; i < items; i++) {
    //   this.data.push(pts.map(x => x + i))
    //   series.push({
    //     label: 'Item' + i,
    //     stroke: this.colors[i]
    //   })
    // }

    // NOTE: These are just initial settings ... actual series are added by this.graph.addSeries
    const { chartSeries, overviewSeries } = this.items.reduce(
      (seriesObj, item) => {
        seriesObj.chartSeries.push(this.createSeriesConfig(item))
        seriesObj.overviewSeries.push(this.createOverviewSeriesConfig())
        return seriesObj
      },
      { chartSeries: [], overviewSeries: [] },
    )

    this.chartOpts = {}
    if (this.sparkline) {
      this.hideToolbarData = true
      this.hideOverviewData = true
      this.showOverview = false
      this.chartOpts = {
        width: this.width,
        height: this.height,
        pxAlign: false,
        cursor: {
          show: false,
        },
        select: {
          show: false,
        },
        legend: {
          show: false,
        },
        scales: {
          x: {
            time: false,
          },
        },
        axes: [
          {
            show: false,
          },
          {
            show: false,
          },
        ],
        series: [
          {},
          {
            stroke: 'white', // TODO: Light / dark theme
          },
        ],
      }
      this.graph = new uPlot(
        this.chartOpts,
        this.data,
        document.getElementById(`chart${this.id}`),
      )
    } else {
      // Uplot wants the real timezone name ('local' doesn't work)
      let timeZoneName = Intl.DateTimeFormat().resolvedOptions().timeZone
      if (this.timeZone && this.timeZone !== 'local') {
        timeZoneName = this.timeZone
      }
      this.chartOpts = {
        ...this.getSize('chart'),
        ...this.getScales(),
        ...this.getAxes('chart'),
        // series: series, // TODO: Uncomment with the performance code
        plugins: [this.linesPlugin()],
        tzDate: (ts) => uPlot.tzDate(new Date(ts * 1e3), timeZoneName),
        series: [
          {
            label: this.xAxisLabel,
            value: (u, v) => this.xAxisFormatter(v),
          },
          ...chartSeries,
        ],
        cursor: {
          drag: {
            x: true,
            y: false,
          },
          // Sync the cursor across graphs so mouseovers are synced
          sync: {
            key: 'openc3',
            // setSeries links graphs so clicking an item to hide it also hides the other graph item
            // setSeries: true,
          },
          bind: {
            mouseup: (self, targ, handler) => {
              return (e) => {
                // Single click while paused will resume the graph
                // This makes it possible to resume in TlmViewer widgets
                if (this.state === 'pause' && self.select.width === 0) {
                  this.$emit('start')
                }
                handler(e)
              }
            },
          },
        },
        hooks: {
          setScale: [
            (chart, key) => {
              if (
                key === 'x' &&
                !this.zoomOverview &&
                this.overview &&
                this.overviewSyncDue('lastOverviewSelectTime')
              ) {
                this.zoomChart = true
                let left = Math.round(
                  this.overview.valToPos(chart.scales.x.min, 'x'),
                )
                let right = Math.round(
                  this.overview.valToPos(chart.scales.x.max, 'x'),
                )
                this.overview.setSelect({ left, width: right - left })
                this.zoomChart = false
              }
            },
          ],
          setSelect: [
            (chart) => {
              // Pause the graph while selecting a range to zoom
              if (this.state === 'start' && chart.select.width > 0) {
                this.$emit('pause')
              }
            },
          ],
          ready: [
            (u) => {
              let canvas = u.root.querySelector('.u-over')
              canvas.addEventListener('contextmenu', (e) => {
                e.preventDefault()
                this.itemMenu = false
                this.legendMenu = false
                this.editGraphMenuX = e.clientX
                this.editGraphMenuY = e.clientY
                this.editGraphMenu = true
              })
              let legend = u.root.querySelector('.u-legend')
              legend.addEventListener('contextmenu', (e) => {
                e.preventDefault()
                this.editGraphMenu = false
                this.legendMenu = false
                this.itemMenuX = e.clientX
                this.itemMenuY = e.clientY
                // Grab the closest series and then figure out which index it is
                let seriesEl = e.target.closest('.u-series')
                let seriesIdx = Array.prototype.slice
                  .call(legend.childNodes[0].childNodes)
                  .indexOf(seriesEl)
                let series = u.series[seriesIdx]
                if (series.item) {
                  this.selectedItem = series.item
                  this.itemMenu = true
                } else {
                  this.itemMenu = false
                  this.legendMenuX = e.clientX
                  this.legendMenuY = e.clientY
                  this.legendMenu = true
                }
              })
              // Append the info to the legend
              legend.querySelector('tbody').appendChild(this.$refs.info)
            },
          ],
        },
      }
      this.graph = new uPlot(
        this.chartOpts,
        this.data,
        document.getElementById(`chart${this.id}`),
      )

      this.overviewOpts = {
        ...this.getSize('overview'),
        ...this.getScales(),
        ...this.getAxes('overview'),
        // series: series, // TODO: Uncomment with the performance code
        tzDate: (ts) => uPlot.tzDate(new Date(ts * 1e3), timeZoneName),
        series: [...overviewSeries],
        cursor: {
          y: false,
          drag: {
            setScale: false,
            x: true,
            y: false,
          },
        },
        legend: {
          show: false,
        },
        hooks: {
          setSelect: [
            (chart) => {
              if (!this.zoomChart) {
                // Pause the graph while selecting an overview range to zoom
                if (this.state === 'start' && chart.select.width > 0) {
                  this.$emit('pause')
                }
                this.zoomOverview = true
                let min = chart.posToVal(chart.select.left, 'x')
                let max = chart.posToVal(
                  chart.select.left + chart.select.width,
                  'x',
                )
                this.graph.setScale('x', { min, max })
                this.zoomOverview = false
              }
            },
          ],
        },
      }
      if (!this.hideOverview) {
        this.overview = new uPlot(
          this.overviewOpts,
          this.data,
          document.getElementById(`overview${this.id}`),
        )
      }
      this.moveLegend(this.legendPosition)
      this.applyHideLegend(this.legendHidden)

      // Allow the charts to dynamically resize when the window resizes
      window.addEventListener('resize', this.resize)
    }

    if (this.playbackMode !== 'playback') {
      if (this.state !== 'stop') {
        this.startGraph()
      }
    } else {
      this.setupPlaybackMode()
    }
  },
  beforeUnmount: function () {
    this.stopGraph()
    this.cable.disconnect()
    window.removeEventListener('resize', this.resize)
  },
  methods: {
    setupPlaybackMode: function () {
      this.stopGraph()
      this.clearAllData()
      const screenItems = this.itemSubscriptionKeys.map((key) => {
        return key.split('__').slice(2).join('__')
      })
      if (this.actualXAxisItem === DEFAULT_X_AXIS_ITEM) {
        // When in playback we don't have the DEFAULT_X_AXIS_ITEM '__time' available from the stream
        // So parse the first item and add the PACKET_TIMESECONDS from that target / packet
        const tgtpkt = screenItems[0].split('__').slice(0, 2).join('__')
        screenItems.unshift(`${tgtpkt}__PACKET_TIMESECONDS__RAW`)
      } else if (!this.xAxisIsAlsoGraphedItem) {
        // We need to add the x-axis item if it isn't already being graphed
        screenItems.unshift(this.actualXAxisItem)
      }
      this.api.get_tlm_available(screenItems).then((data) => {
        this.graphItems = data
        // This must be the same or we're going to have problems
        // because the data comes back in an ordered array
        if (screenItems.length != data.length) {
          console.error(
            'Error getting tlm available',
            screenItems,
            this.graphItems,
          )
        }
      })
    },
    rebuildChart: function () {
      let clonedItems = JSON.parse(JSON.stringify(this.items))
      this.removeItems(clonedItems)
      this.graph.destroy()
      this.chartOpts.series[0].label = this.xAxisLabel
      this.chartOpts.scales.x.time = this.xAxisIsTime
      this.graph = new uPlot(
        this.chartOpts,
        this.data,
        document.getElementById(`chart${this.id}`),
      )
      if (!this.hideOverview) {
        this.overview.destroy()
        this.overviewOpts.scales.x.time = this.xAxisIsTime
        this.overview = new uPlot(
          this.overviewOpts,
          this.data,
          document.getElementById(`overview${this.id}`),
        )
      }
      this.addItems(clonedItems)
      // The legend placement lives on the uPlot root we just replaced
      this.moveLegend(this.legendPosition)
      if (this.legendHidden) {
        this.applyHideLegend(true)
      }
      this.startRealtimeScrolling()
      // Don't need to $emit('edit') because addItems() does that
    },
    startGraph: function () {
      this.subscribe()
      this.interval = setInterval(() => {
        this.updateGraphData()
      }, this.refreshIntervalMs)
      this.startRealtimeScrolling()
    },
    stopGraph: function () {
      this.stopRealtimeScrolling()
      if (this.processingRAF !== null) {
        cancelAnimationFrame(this.processingRAF)
        this.processingRAF = null
      }
      this.pendingData = []
      if (this.subscription) {
        this.subscription.unsubscribe()
        this.subscription = null
      }
      if (this.interval) {
        clearInterval(this.interval)
        this.interval = null
      }
    },
    shouldScrollRealtime: function () {
      return (
        this.playbackMode !== 'playback' &&
        this.state === 'start' &&
        this.xAxisIsTime &&
        !this.graphEndDateTime &&
        this.graph !== null
      )
    },
    startRealtimeScrolling: function () {
      if (this.scrollingRAF === null && this.shouldScrollRealtime()) {
        this.scrollingRAF = requestAnimationFrame(() =>
          this.scrollRealtimeGraph(),
        )
      }
    },
    stopRealtimeScrolling: function () {
      if (this.scrollingRAF !== null) {
        cancelAnimationFrame(this.scrollingRAF)
        this.scrollingRAF = null
      }
    },
    scrollRealtimeGraph: function () {
      this.scrollingRAF = null
      if (!this.shouldScrollRealtime()) {
        return
      }

      if (this.pendingData.length > 0 || this.processingRAF !== null) {
        // Data is still being buffered or processed. updateGraphData() throttles
        // renders during bursts and processDataBatch mutates the arrays uPlot
        // holds, so leave both the data and the scale alone this frame.
      } else if (this.dataChanged) {
        // processDataBatch mutates the arrays already held by uPlot. Commit the
        // batch before setScale causes a redraw, otherwise uPlot can briefly
        // draw a new point using the previous cached line path. setData(_, false)
        // nulls those cached paths without redrawing or autoscaling, so
        // setXAxisScale below is the only redraw this frame. dataChanged is
        // deliberately left set: the refreshIntervalMs interval still runs
        // updateGraphData(), which is what clears it and refreshes the overview.
        this.graph.setData(this.data, false)
        this.setXAxisScale(this.getRealtimeXAxisMax())
      } else {
        const realtimeMax = this.getRealtimeXAxisMax()
        if (this.xAxisPixelsMoved(realtimeMax) >= MIN_SCROLL_PIXELS) {
          this.setXAxisScale(realtimeMax)
        }
      }
      this.scrollingRAF = requestAnimationFrame(() =>
        this.scrollRealtimeGraph(),
      )
    },
    xAxisPixelsMoved: function (realtimeMax) {
      // valToPos() uses the currently applied scale, so this is how far the
      // right edge would move on screen if realtimeMax were applied.
      if (this.lastScrolledMax === null) {
        return Infinity
      }
      return Math.abs(
        this.graph.valToPos(realtimeMax, 'x') -
          this.graph.valToPos(this.lastScrolledMax, 'x'),
      )
    },
    overviewSyncDue: function (stampKey) {
      // Realtime scrolling changes the x scale every animation frame. Syncing
      // the overview that often is wasted work: each sync redraws the overview,
      // and it only gains new points at refreshIntervalMs anyway. User driven
      // scale changes (zoom, pan) are never throttled.
      if (this.scrollingRAF === null) {
        return true
      }
      const now = performance.now()
      if (now - this[stampKey] < this.refreshIntervalMs) {
        return false
      }
      this[stampKey] = now
      return true
    },
    getRealtimeXAxisMax: function () {
      if (
        this.realtimeXAxisAnchor === null ||
        this.realtimeXAxisAnchorTime === null
      ) {
        return Date.now() / 1000
      }
      const projected =
        this.realtimeXAxisAnchor +
        (performance.now() - this.realtimeXAxisAnchorTime) / 1000
      // The anchor is taken from the first batch we receive, which is historical
      // whenever we subscribe with a start time. In that case the anchor starts
      // an entire replay behind the live data and, without correction, the right
      // edge would stay that far behind forever. Re-anchor whenever the newest
      // point has passed the projection so the right edge can never clip live
      // data. Only correct forwards: a point arriving late leaves the newest
      // value behind the projection, and re-anchoring on that would drag the
      // plot leftwards. It also keeps the axis scrolling through data outages,
      // which is the whole point of the animation frame loop.
      const latest = this.data[0]?.at(-1)
      if (
        latest !== undefined &&
        latest - projected > REALTIME_ANCHOR_TOLERANCE
      ) {
        this.realtimeXAxisAnchor = latest
        this.realtimeXAxisAnchorTime = performance.now()
        return latest
      }
      // Stop advancing the right edge once it has run far enough past the newest
      // point that the data is about to scroll out of the window. The anchor is
      // deliberately left running so that the projection is still correct when
      // data resumes and the right edge can snap straight back to live.
      if (latest !== undefined && this.secondsGraphed > 0) {
        const limit = latest + this.secondsGraphed * MAX_EMPTY_WINDOW_FRACTION
        if (projected > limit) {
          return limit
        }
      }
      return projected
    },
    initializeRealtimeXAxisAnchor: function (latestXAxisValue) {
      // Establish the relationship between telemetry time and the browser's
      // monotonic clock once. Re-anchoring for every sample makes network
      // jitter move the entire plot horizontally when a point arrives.
      // getRealtimeXAxisMax() re-anchors later if the data outruns the
      // projection, which is how a historical first batch gets corrected.
      if (
        this.realtimeXAxisAnchor === null ||
        this.realtimeXAxisAnchorTime === null
      ) {
        this.realtimeXAxisAnchor = latestXAxisValue
        this.realtimeXAxisAnchorTime = performance.now()
      }
    },
    setXAxisScale: function (realtimeMax = null) {
      const xAxisData = this.data[0]
      if (xAxisData?.length) {
        let max = realtimeMax === null ? xAxisData.at(-1) : realtimeMax
        // Do not show history from before the first received point. The right
        // edge can advance into empty space, but the left edge should only
        // begin scrolling once the configured time/point window is full.
        const possibleMinValues = [xAxisData.at(0)]
        if (this.pointsGraphed <= xAxisData.length) {
          // Apply pointsGraphed as the duration spanned by that many points
          // rather than as the timestamp of the point itself. A raw timestamp
          // can only move when a point arrives, which makes the left edge step
          // one sample at a time while the right edge scrolls smoothly.
          // Measuring the duration and hanging it off max keeps both edges in
          // sync. When max is the newest point (no realtime scrolling) this
          // reduces exactly to that timestamp.
          const pointsDuration =
            xAxisData.at(-1) - xAxisData.at(-this.pointsGraphed)
          possibleMinValues.push(max - pointsDuration)
        }
        if (this.xAxisIsTime) {
          possibleMinValues.push(max - this.secondsGraphed)
        }
        const min = Math.max(...possibleMinValues)
        // realtimeMax is decoupled from the data, so min can reach or pass it
        // (e.g. pointsSaved trimming drops every point older than realtimeMax).
        // uPlot needs min < max.
        if (min >= max) {
          max = min + 1
        }
        if (
          this.overview &&
          realtimeMax !== null &&
          this.overviewSyncDue('lastOverviewScaleTime')
        ) {
          this.overview.setScale('x', { min: xAxisData.at(0), max })
        }
        this.graph.setScale('x', { min, max })
      } else if (this.graphStartDateTime) {
        const min = this.graphStartDateTime / 1_000_000_000
        const max = this.graphEndDateTime
          ? this.graphEndDateTime / 1_000_000_000
          : realtimeMax || Date.now() / 1000
        this.graph.setScale('x', { min, max })
      } else if (realtimeMax !== null) {
        const duration = this.secondsGraphed > 0 ? this.secondsGraphed : 3600
        this.graph.setScale('x', {
          min: realtimeMax - duration,
          max: realtimeMax,
        })
      }
      if (realtimeMax !== null) {
        this.lastScrolledMax = realtimeMax
      }
    },
    updateGraphData: function () {
      // Ignore changes to the data while we're paused
      if (this.state === 'pause') {
        return
      }
      // Check for empty-data notification independent of dataChanged: a truly
      // empty time range never triggers a received() so dataChanged stays
      // false and we'd never notify otherwise.
      if (
        !this.emptyDataNotified &&
        this.graphStartDateTime &&
        this.subscribeTime !== null &&
        performance.now() - this.subscribeTime > 5000 &&
        (!this.data[0] || this.data[0].length === 0)
      ) {
        this.emptyDataNotified = true
        this.$notify.caution({
          title: 'Empty graph data',
          body: 'No data was returned for the selected time range.',
        })
      }
      if (!this.dataChanged) {
        return
      }
      // Throttle renders while still receiving/processing burst data
      // to avoid expensive re-renders every 200ms during historical data floods
      if (this.pendingData.length > 0 || this.processingRAF !== null) {
        if (performance.now() - this.lastRenderTime < 1000) {
          return
        }
      }
      const realtimeMax = this.shouldScrollRealtime()
        ? this.getRealtimeXAxisMax()
        : null
      this.graph.setData(this.data)
      if (this.overview) {
        this.overview.setData(this.data)
      }
      this.lastRenderTime = performance.now()

      this.setXAxisScale(realtimeMax)

      this.dataChanged = false
    },
    formatLabel(item) {
      if (item.valueType === 'CONVERTED' && item.reduced === 'DECOM') {
        return item.itemName
      } else {
        let description = ''
        // Only display valueType if we're not CONVERTED
        if (item.valueType !== 'CONVERTED') {
          description += item.valueType
        }
        // Only display reduced if we're not DECOM
        if (item.reduced !== 'DECOM') {
          // If we already have the valueType add a space
          if (description !== '') {
            description += ' '
          }
          description += `${item.reduced.split('_')[1]} ${item.reducedType}`
        }
        return `${item.itemName} (${description})`
      }
    },
    applyHideLegend: function (hide) {
      if (!this.graph) return
      const legend = this.graph.root.querySelector('.u-legend')
      if (legend) {
        legend.style.display = hide ? 'none' : ''
      }
      this.resize()
    },
    legendHide: function () {
      this.legendHidden = true
      this.$emit('hide-legend')
    },
    moveLegend: function (desired) {
      switch (desired) {
        case 'bottom':
          this.graph.root.classList.remove('side-legend')
          this.graph.root.classList.remove('left-legend')
          this.graph.root.classList.remove('top-legend')
          break
        case 'top':
          this.graph.root.classList.remove('side-legend')
          this.graph.root.classList.remove('left-legend')
          this.graph.root.classList.add('top-legend')
          break
        case 'left':
          this.graph.root.classList.remove('top-legend')
          this.graph.root.classList.add('side-legend')
          this.graph.root.classList.add('left-legend')
          break
        case 'right':
          this.graph.root.classList.remove('top-legend')
          this.graph.root.classList.remove('left-legend')
          this.graph.root.classList.add('side-legend')
          break
      }
      this.legendPosition = desired
      this.resize()
    },
    clearErrors: function () {
      this.errors = []
    },
    // Our own error list is only reachable through the toolbar, which is hidden
    // when we're embedded in a screen (LINEGRAPH), so also emit so the screen
    // can show it. See emitScreenError in Widget.js.
    addError: function (error) {
      const entry = { time: new Date().getTime(), ...error }
      this.errors.push(entry)
      this.$emit('error', entry)
    },
    editGraphClose: function (graph) {
      this.editGraph = false
      this.title = graph.title
      // Don't need to copy items because we don't modify them
      this.legendPosition = graph.legendPosition
      this.graphMinY = graph.graphMinY
      this.graphMaxY = graph.graphMaxY
      this.graphMinX = graph.graphMinX
      this.graphMaxX = graph.graphMaxX
      this.drawStyle = graph.drawStyle
      this.lines = [...graph.lines]
      this.graphStartDateTime = graph.startDateTime
      this.graphEndDateTime = graph.endDateTime
      // Allow the watch to update needToUpdate
      this.$nextTick(() => {
        // Changing the time type rebuilds the chart which resubscribes with
        // the new start / end times as well, so don't do that twice below
        const timeTypeChanged = this.setTimeType(graph.timeType)
        if (this.needToUpdate) {
          if (this.subscription == null) {
            this.startGraph()
          } else if (!timeTypeChanged) {
            // NOTE: removing and adding back to back broke the streaming_api
            // because the messages got out of order (add before remove)
            // Code in openc3-cosmos-cmd-tlm-api/app/channels/application_cable/channel.rb
            // fixed the issue to enforce ordering.
            // Clone the items first because removeItems modifies this.items
            let clonedItems = JSON.parse(JSON.stringify(this.items))
            this.removeItems(clonedItems)
            setTimeout(() => {
              this.addItems(clonedItems)
            }, 0)
          }
          this.needToUpdate = false
        }
      })
      this.moveLegend(this.legendPosition)
      this.$emit('edit')
    },
    // Returns whether the time type changed
    setTimeType: function (timeType = 'PACKET') {
      if (timeType === this.timeType) {
        return false
      }
      this.timeType = timeType
      if (this.graph) {
        // The axis label and every point graphed so far depend on the time type
        // so rebuild, which also resubscribes all the items with the new type.
        // removeItems only unsubscribes the graphed items so also drop a
        // custom x axis item or it keeps streaming with the old type.
        this.pendingData = []
        // The realtime x axis anchor is a time in the old time type
        this.resetRealtimeXAxis()
        if (!this.xAxisIsDefault) {
          this.removeItemsFromSubscription([this.actualXAxisItem])
        }
        this.rebuildChart()
      }
      return true
    },
    resize: function () {
      if (!this.graph) return
      this.graph.setSize(this.getSize('chart'))
      if (this.overview) {
        this.overview.setSize(this.getSize('overview'))
      }
      this.$emit('resize', this.id)
    },
    expandAll: function () {
      this.fullWidth = true
      this.fullHeight = true
      this.resize()
    },
    collapseAll: function () {
      this.fullWidth = false
      this.fullHeight = false
      this.resize()
    },
    expandWidth: function () {
      this.fullWidth = true
      this.resize()
    },
    collapseWidth: function () {
      this.fullWidth = false
      this.resize()
    },
    expandHeight: function () {
      this.fullHeight = true
      this.resize()
    },
    collapseHeight: function () {
      this.fullHeight = false
      this.resize()
    },
    minMaxTransition: function () {
      this.expand = !this.expand
      this.$emit('min-max-graph', this.id)
    },
    setGraphRange: function () {
      let yPad = 0.1
      if (
        this.graphMinY ||
        this.graphMinY === 0 ||
        this.graphMaxY ||
        this.graphMaxY === 0
      ) {
        yPad = 0
      }
      this.graph.scales.y.range = (u, dataMin, dataMax) => {
        let min = dataMin
        if (this.graphMinY || this.graphMinY === 0) {
          min = this.graphMinY
        }
        let max = dataMax
        if (this.graphMaxY || this.graphMaxY === 0) {
          max = this.graphMaxY
        }
        return uPlot.rangeNum(min, max, yPad, true)
      }
      if (!this.xAxisIsTime) {
        this.graph.scales.x.range = (u, dataMin = 0, dataMax = 1) => {
          let min = dataMin
          let max = dataMax
          if (this.graphMinX || this.graphMinX === 0) {
            min = this.graphMinX
          }
          if (this.graphMaxX || this.graphMaxX === 0) {
            max = this.graphMaxX
          }
          return [min, max]
        }
      }
    },
    subscribe: function () {
      this.cable
        .createSubscription('StreamingChannel', window.openc3Scope, {
          received: (data) => this.received(data),
          connected: () => {
            // The connection is back, so drop the disconnect we reported below
            // and tell whoever embedded us (LINEGRAPH) to do the same
            this.errors = this.errors.filter((error) => !error.transient)
            this.$emit('recovered')
            const itemsToAdd = [...this.items]
            if (!this.xAxisIsDefault && !this.xAxisIsAlsoGraphedItem) {
              itemsToAdd.push(this.actualXAxisItem)
            }
            this.addItemsToSubscription(itemsToAdd)
          },
          disconnected: (data) => {
            // If allowReconnect is true it means we got a disconnect due to connection lost or server disconnect
            // If allowReconnect is false this is a normal server close or client close
            if (data.allowReconnect) {
              this.addError({
                type: 'disconnected',
                message: 'OpenC3 backend connection disconnected',
                // Cleared when 'connected' fires again, not left on the screen
                transient: true,
              })
            }
          },
          rejected: () => {
            this.addError({
              type: 'rejected',
              message: 'OpenC3 backend connection rejected',
            })
          },
        })
        .then((subscription) => {
          this.subscription = subscription
        })
    },
    // throttle(cb, limit) {
    //   let wait = false
    //   return () => {
    //     if (!wait) {
    //       requestAnimationFrame(cb)
    //       wait = true
    //       setTimeout(() => {
    //         wait = false
    //       }, limit)
    //     }
    //   }
    // },
    getSize: function (type) {
      let navDrawerWidth = 0
      const navDrawer = document.getElementById('openc3-nav-drawer')
      if (navDrawer) {
        navDrawerWidth = navDrawer.classList.contains(
          'v-navigation-drawer--active',
        )
          ? navDrawer.clientWidth
          : 0
      }
      let legendWidth = 0
      if (this.legendPosition === 'right' || this.legendPosition === 'left') {
        const legend = document.getElementsByClassName('u-legend')[0]
        legendWidth = legend.clientWidth
      }
      const viewWidth =
        Math.max(document.documentElement.clientWidth, window.innerWidth || 0) -
        navDrawerWidth -
        legendWidth
      const viewHeight = Math.max(
        document.documentElement.clientHeight,
        window.innerHeight || 0,
      )

      const panel = document.getElementsByClassName('v-expansion-panel')[0]
      let height = 100
      if (type === 'overview') {
        // Show overview if we're full height and we're not explicitly hiding it
        if (this.fullHeight && !this.hideOverviewData) {
          this.showOverview = true
        } else {
          this.showOverview = false
        }
      } else {
        // Height of chart is viewportSize - expansion-panel - overview - fudge factor (primarily padding)
        height = viewHeight - panel.clientHeight - height - 250
        if (!this.fullHeight) {
          height = height / 2.0 + 10 // 5px padding top and bottom
        }
      }
      // subtract off some arbitrary padding left and right to make the layout work
      let width = viewWidth - 70
      if (!this.fullWidth) {
        // 6px padding left and right defined in TlmGrapher.vue .item-content
        width = width / 2.0 - 12
      }
      return {
        width: this.width || width,
        height: this.height || height,
      }
    },
    getScales: function () {
      return {
        scales: {
          x: {
            range: (u, dataMin, dataMax) => {
              if (dataMin == null) {
                if (this.graphStartDateTime) {
                  const max = this.graphEndDateTime
                    ? this.graphEndDateTime / 1_000_000_000
                    : Date.now() / 1000
                  return [this.graphStartDateTime / 1_000_000_000, max]
                }
                if (this.xAxisIsTime) {
                  const now = Date.now() / 1000
                  return [now - 3600, now] // 1hr
                }
                return [0, 1]
              }
              let min = dataMin
              let max = dataMax
              if (!this.xAxisIsTime) {
                if (
                  this.graphMinX !== null &&
                  this.graphMinX !== undefined &&
                  Number.isFinite(this.graphMinX)
                ) {
                  min = this.graphMinX
                }
                if (
                  this.graphMaxX !== null &&
                  this.graphMaxX !== undefined &&
                  Number.isFinite(this.graphMaxX)
                ) {
                  max = this.graphMaxX
                }
              }
              return [min, max]
            },
            time: this.xAxisIsTime,
          },
          y: {
            range: (u, dataMin, dataMax) => {
              if (dataMin == null) return [-100, 100]
              return uPlot.rangeNum(dataMin, dataMax, 0.1, true)
            },
          },
        },
      }
    },
    getAxes: function (type) {
      let strokeColor = 'rgba(255, 255, 255, .1)'
      let axisColor = 'white'
      return {
        axes: [
          {
            stroke: axisColor,
            grid: {
              show: true,
              stroke: strokeColor,
              width: 2,
            },
          },
          {
            size: 80, // This size supports values up to 8 digits plus sign
            stroke: axisColor,
            grid: {
              show: type === 'overview' ? false : true,
              stroke: strokeColor,
              width: 2,
            },
            // Forces the axis values to be formatted correctly
            // especially with really small or large values
            values(u, splits) {
              if (
                splits.some((el) => el >= 10000000) ||
                splits.every((el) => el < 0.01)
              ) {
                splits = splits.map((split) => split.toExponential(3))
              }
              return splits
            },
          },
        ],
      }
    },
    closeEditItem: function (event) {
      this.editItem = false
      if (
        // If we have an end time and anything was changed we basically regraph
        (this.graphEndDateTime !== null && this.selectedItem !== event) ||
        // If we're live graphing we just regraph if the types change
        this.selectedItem.valueType !== event.valueType ||
        this.selectedItem.reduced !== event.reduced ||
        this.selectedItem.reducedType !== event.reducedType
      ) {
        this.changeItem(event)
      }
    },
    changeColor: function (event) {
      let key = this.subscriptionKey(this.selectedItem)
      let index = this.indexes[key]
      this.items[index - 1].color = event
      this.selectedItem.color = event
      this.graph.root.querySelectorAll('.u-marker')[index].style.borderColor =
        event
    },
    changeLimits: function (limits) {
      let key = this.subscriptionKey(this.selectedItem)
      let index = this.indexes[key]
      this.items[index - 1].limits = limits
      this.selectedItem.limits = limits
      this.limitsValues = limits
    },
    // The limits to draw with undefined (null) red and yellow limits moved to
    // the edge of the graph so their zones aren't drawn. A missing yellow limit
    // goes to the red limit (no yellow zone) and a missing red limit goes to
    // the edge (yellow to the edge, or green if both are missing).
    drawnLimits: function (min, max) {
      if (this.limitsValues.length === 0) {
        return this.limitsValues
      }
      const [redLow, yellowLow, yellowHigh, redHigh, ...green] =
        this.limitsValues
      const yl = yellowLow ?? redLow ?? Math.min(min, ...green)
      const yh = yellowHigh ?? redHigh ?? Math.max(max, ...green)
      return [
        redLow ?? Math.min(min, yl),
        yl,
        yh,
        redHigh ?? Math.max(max, yh),
        ...green,
      ]
    },
    linesPlugin: function () {
      return {
        hooks: {
          draw: (u) => {
            const { ctx, bbox } = u
            const limits = this.drawnLimits(u.scales.y.min, u.scales.y.max)
            // These are all in canvas units
            const yMin = u.valToPos(u.scales.y.min, 'y', true)
            const yMax = u.valToPos(u.scales.y.max, 'y', true)
            const redLow = u.valToPos(limits[0], 'y', true)
            const yellowLow = u.valToPos(limits[1], 'y', true)
            const yellowHigh = u.valToPos(limits[2], 'y', true)
            const redHigh = u.valToPos(limits[3], 'y', true)

            // NOTE: These comparisons are tricky because the canvas
            // starts in the upper left with 0,0. Thus it grows downward
            // and to the right with increasing values. The comparisons
            // of scale and limitsValues use graph coordinates but the
            // fillRect calculations use the canvas coordinates.

            // Draw Y axis lines
            this.lines.forEach((line) => {
              if (
                u.scales.y.min <= line.yValue &&
                line.yValue <= u.scales.y.max
              ) {
                ctx.save()
                ctx.beginPath()
                ctx.strokeStyle = line.color
                ctx.lineWidth = 2
                ctx.moveTo(bbox.left, u.valToPos(line.yValue, 'y', true))
                ctx.lineTo(
                  bbox.left + bbox.width,
                  u.valToPos(line.yValue, 'y', true),
                )
                ctx.stroke()
                ctx.restore()
              }
            })

            ctx.save()
            ctx.beginPath()

            // Draw red limits
            ctx.fillStyle = 'rgba(255,0,0,0.15)'
            if (u.scales.y.min < limits[0]) {
              let start = redLow < yMax ? yMax : redLow
              ctx.fillRect(bbox.left, redLow, bbox.width, yMin - start)
            }
            if (u.scales.y.max > limits[3]) {
              let end = yMin < redHigh ? yMin : redHigh
              ctx.fillRect(bbox.left, yMax, bbox.width, end - yMax)
            }

            // Draw yellow limits
            ctx.fillStyle = 'rgba(255,255,0,0.15)'
            if (
              u.scales.y.min < limits[1] && // yellowLow
              u.scales.y.max > limits[0] // redLow
            ) {
              let start = yellowLow < yMax ? yMax : yellowLow
              ctx.fillRect(bbox.left, start, bbox.width, redLow - start)
            }
            if (
              u.scales.y.max > limits[2] && // yellowHigh
              u.scales.y.min < limits[3] // redHigh
            ) {
              let start = yMin < redHigh ? yMin : redHigh
              let end = yMin < yellowHigh ? yMin : yellowHigh
              ctx.fillRect(bbox.left, start, bbox.width, end - start)
            }

            // Draw green limits & operational limits
            ctx.fillStyle = 'rgba(0,255,0,0.15)'
            // If there are no operational limits the interior is all green
            if (limits.length === 4) {
              // Determine if we show any green
              if (
                u.scales.y.min < limits[2] && // yellowHigh
                u.scales.y.max > limits[1] // yellowLow
              ) {
                let start = yellowHigh < yMax ? yMax : yellowHigh
                let end = yMin < yellowLow ? yMin : yellowLow
                ctx.fillRect(bbox.left, start, bbox.width, end - start)
              }
            } else {
              // Operational limits
              const greenLow = u.valToPos(limits[4], 'y', true)
              const greenHigh = u.valToPos(limits[5], 'y', true)
              if (
                u.scales.y.min < limits[4] && // greenLow
                u.scales.y.max > limits[1] // yellowLow
              ) {
                let start = greenLow < yMax ? yMax : greenLow
                ctx.fillRect(bbox.left, start, bbox.width, yellowLow - start)
              }
              if (
                u.scales.y.max > limits[5] && // greenHigh
                u.scales.y.min < limits[2] // yellowHigh
              ) {
                let start = yMin < yellowHigh ? yMin : yellowHigh
                let end = yMin < greenHigh ? yMin : greenHigh
                ctx.fillRect(bbox.left, start, bbox.width, end - start)
              }
              ctx.fillStyle = 'rgba(0,0,255,0.15)'
              let start = greenHigh < yMax ? yMax : greenHigh
              let end = yMin < greenLow ? yMin : greenLow
              ctx.fillRect(bbox.left, start, bbox.width, end - start)
            }
            ctx.stroke()
            ctx.restore()
          },
        },
      }
    },
    changeItem: function (event) {
      // NOTE: removing and adding items back to back broke the streaming_api
      // because the messages got out of order (add before remove)
      // Code in openc3-cosmos-cmd-tlm-api/app/channels/application_cable/channel.rb
      // fixed the issue to enforce ordering.
      this.removeItems([this.selectedItem])
      this.selectedItem.valueType = event.valueType
      this.selectedItem.reduced = event.reduced
      this.selectedItem.reducedType = event.reducedType
      setTimeout(() => {
        this.addItems([this.selectedItem])
      }, 0)
    },
    addItems: function (itemArray, type = 'CONVERTED') {
      itemArray.forEach((item) => {
        item.valueType ||= type // set the default type
        item.color ||= this.colors[this.colorIndex]
        item.limits ||= []

        if (item.limits.length > 0) {
          this.limitsValues = item.limits
        }

        this.colorIndex = (this.colorIndex + 1) % this.colors.length
        this.items.push(item)

        const index = this.data.length
        this.graph.addSeries(this.createSeriesConfig(item), index)

        if (this.overview) {
          this.overview.addSeries(this.createOverviewSeriesConfig(), index)
        }

        this.data.splice(index, 0, Array(this.data[0].length))
        this.indexes[this.subscriptionKey(item)] = index
      })

      this.updateColorIndex(itemArray)
      if (!this.xAxisIsDefault) {
        itemArray.push(this.actualXAxisItem)
      }
      this.addItemsToSubscription(itemArray)
      this.$emit('resize')
      this.$emit('edit')
    },
    createSeriesConfig: function (item) {
      const config = {
        // uPlot spans undefined alignment slots, but breaks at explicit nulls.
        spanGaps: false,
        item: item,
        label: this.formatLabel(item),
        stroke: (u, seriesIdx) => this.items[seriesIdx - 1].color,
        width: 2,
        value: (self, rawValue) => {
          if (typeof rawValue === 'string' || Number.isNaN(rawValue)) {
            return 'NaN'
          } else if (rawValue == null) {
            return '--'
          } else if (
            (Math.abs(rawValue) < 0.01 && rawValue !== 0) ||
            Math.abs(rawValue) >= 10000000
          ) {
            return rawValue.toExponential(6)
          } else {
            return rawValue.toFixed(6)
          }
        },
      }
      if (this.drawStyle === 'points') {
        config.paths = () => null
        config.width = 0
        config.points = {
          show: true,
          size: 6,
          fill: (u, seriesIdx) => this.items[seriesIdx - 1].color,
          stroke: (u, seriesIdx) => this.items[seriesIdx - 1].color,
        }
      }
      return config
    },
    createOverviewSeriesConfig: function () {
      return {
        // uPlot spans undefined alignment slots, but breaks at explicit nulls.
        spanGaps: false,
        stroke: (u, seriesIdx) => this.items[seriesIdx - 1].color,
      }
    },
    updateColorIndex: function (itemArray) {
      const lastItem = itemArray[itemArray.length - 1]
      if (lastItem) {
        const index = this.colors.indexOf(lastItem.color)
        if (index !== -1) {
          this.colorIndex = (index + 1) % this.colors.length
        }
      }
    },
    addItemsToSubscription: function (itemArray = this.items) {
      let theStartTime = this.sharedStartTime
      if (this.graphStartDateTime) {
        theStartTime = this.graphStartDateTime
      }
      const items = itemArray.map((item) => {
        if (typeof item === 'object') {
          return this.subscriptionKey(item)
        } else if (typeof item === 'string') {
          return item
        } else {
          throw new Error(
            `Invalid subscription item type for ${item}: ${typeof item}`,
          )
        }
      })
      if (this.subscription) {
        this.subscribeTime = performance.now()
        this.emptyDataNotified = false
        OpenC3Auth.updateToken(OpenC3Auth.defaultMinValidity)
          .then((refreshed) => {
            if (refreshed) {
              OpenC3Auth.setTokens()
            }
            // this.subscription may have been torn down (stopGraph nulls it on
            // unsubscribe/re-subscribe) while the async token refresh above was
            // pending, so re-check rather than crash on null.perform.
            this.subscription?.perform('add', {
              scope: window.openc3Scope,
              token: localStorage.openc3Token,
              items: items,
              start_time: theStartTime,
              end_time: this.graphEndDateTime,
              time_type: this.timeType,
              // Ask to be told when realtime streaming skips data
              notices: true,
            })
          })
          // An AuthRequiredError means we have no token and are being
          // redirected to login, so don't try to subscribe. Anything else is
          // unexpected and still gets logged.
          .catch(logUnlessAuthRequired)
      }
    },
    resetRealtimeXAxis: function () {
      this.realtimeXAxisAnchor = null
      this.realtimeXAxisAnchorTime = null
      this.lastScrolledMax = null
    },
    clearAllData: function () {
      this.resetRealtimeXAxis()
      // Clear all data so delete the time data as well
      this.data[0] = []
      this.clearData(this.items)
    },
    clearData: function (itemArray) {
      for (const key of itemArray.map(this.subscriptionKey)) {
        let index = this.indexes[key]
        this.data[index] = new Array(this.data[0].length).fill(undefined)
        this.graph.setData(this.data)
        if (this.overview) {
          this.overview.setData(this.data)
        }
      }
      // data.length of 2 means we only have 1 item
      // so delete all the time (data[0]) to start fresh
      if (this.data.length === 2) {
        this.data[0] = []
        this.graph.setData(this.data)
        if (this.overview) {
          this.overview.setData(this.data)
        }
      }
    },
    removeItems: function (itemArray) {
      this.removeItemsFromSubscription(itemArray)

      for (const key of itemArray.map(this.subscriptionKey)) {
        const index = this.reorderIndexes(key)
        this.items.splice(index - 1, 1)
        this.data.splice(index, 1)
        this.graph.delSeries(index)
        this.graph.setData(this.data)
        if (this.overview) {
          this.overview.delSeries(index)
          this.overview.setData(this.data)
        }
      }
      // data.length of 1 means we've deleted all our items
      // so delete all the time (data[0]) to start fresh
      if (this.data.length === 1) {
        this.data[0] = []
        this.graph.setData(this.data)
        if (this.overview) {
          this.overview.setData(this.data)
        }
      }
      this.$emit('resize')
      this.$emit('edit')
    },
    removeItemsFromSubscription: function (itemArray = this.items) {
      if (this.subscription) {
        const items = itemArray.map((item) => {
          if (typeof item === 'object') {
            return this.subscriptionKey(item)
          } else if (typeof item === 'string') {
            return item
          } else {
            throw new Error(
              `Invalid subscription item type for ${item}: ${typeof item}`,
            )
          }
        })
        this.subscription.perform('remove', {
          scope: window.openc3Scope,
          token: localStorage.openc3Token,
          items: items,
        })
      }
    },
    reorderIndexes: function (key) {
      let index = this.indexes[key]
      delete this.indexes[key]
      for (let i in this.indexes) {
        if (this.indexes[i] > index) {
          this.indexes[i] -= 1
        }
      }
      return index
    },
    received: function (data) {
      this.cable.recordPing()
      // Data always arrives as an Array, notices we opted into are an Object
      if (!Array.isArray(data)) {
        this.receivedNotice(data)
        return
      }
      // Buffer incoming data and schedule processing via requestAnimationFrame
      // to prevent blocking the main thread during historical data floods
      this.pendingData.push(data)
      if (this.processingRAF === null) {
        this.processingRAF = requestAnimationFrame(() =>
          this.processReceivedData(),
        )
      }
    },
    receivedNotice: function (notice) {
      // Ignore anything we don't understand so new notice types added on the
      // server don't break older clients
      if (notice.__type !== 'NOTICE' || notice.notice !== 'SKIPPED') {
        return
      }
      // Coalesce repeated skips into one entry so a graph that can't keep up
      // doesn't bury every other error, and only re-report it to an embedding
      // screen (which keeps its own list) once a minute
      const now = Date.now()
      const existing = this.errors.find((error) => error.type === 'skipped')
      // Accumulate the totals across every skip since the entry was created
      const skippedSeconds =
        (existing?.skippedSeconds || 0) + notice.skipped_seconds
      const count = (existing?.count || 0) + 1
      let message = `Streaming fell behind realtime, skipped ${skippedSeconds.toFixed(1)}s of data`
      if (count > 1) {
        message += ` (${count} times)`
      }
      if (existing) {
        // Update in place so the errors list shows the latest totals
        existing.skippedSeconds = skippedSeconds
        existing.count = count
        existing.message = message
        existing.time = now
        // Throttle emits to the parent, which would otherwise add a new entry per skip
        if (now - existing.emitted > 60000) {
          existing.emitted = now
          this.$emit('error', existing)
        }
      } else {
        // First skip: addError stamps the time and emits to the parent
        this.addError({
          type: 'skipped',
          message: message,
          skippedSeconds: skippedSeconds,
          count: count,
          emitted: now,
        })
      }
    },
    // Drains the pendingData buffer in a time-boxed loop. Each call is
    // triggered by a single requestAnimationFrame scheduled in received().
    // When processing exceeds MAX_PROCESSING_MS we schedule another frame
    // so the browser can paint and handle user input between batches.
    processReceivedData: function () {
      // The rAF that invoked us has already fired, so clear the handle
      this.processingRAF = null
      const startTime = performance.now()
      while (this.pendingData.length > 0) {
        const batch = this.pendingData.shift()
        this.processDataBatch(batch)
        // Yield to the browser if processing is taking too long
        if (
          performance.now() - startTime > MAX_PROCESSING_MS &&
          this.pendingData.length > 0
        ) {
          this.processingRAF = requestAnimationFrame(() =>
            this.processReceivedData(),
          )
          break
        }
      }
    },
    processDataBatch: function (data) {
      for (let i = 0; i < data.length; i++) {
        if (!data[i].hasOwnProperty(this.actualXAxisItem)) {
          // This happens if the streaming thread was already sending something when we switched xAxisItems.
          // Nothing we can do but throw away the point. It'll come back when the graph is reset anyway.
          continue
        }
        let xAxisVal = this.xAxisConverter(data[i][this.actualXAxisItem])
        let length = this.data[0].length
        if (length === 0 || xAxisVal > this.data[0][length - 1]) {
          // Nominal case - append new data to end
          for (let j = 0; j < this.data.length; j++) {
            this.data[j].push(undefined)
          }
          this.setDataAtIndex(this.data[0].length - 1, xAxisVal, data[i])
        } else if (xAxisVal === this.data[0][length - 1]) {
          // Same timestamp as last point - merge data into existing slot
          this.setDataAtIndex(length - 1, xAxisVal, data[i])
        } else {
          let index = bs(this.data[0], xAxisVal, this.bsComparator)
          if (index >= 0) {
            // Found a slot with the exact same time value - merge data into it
            this.setDataAtIndex(index, xAxisVal, data[i])
          } else {
            // Insert an alignment slot at the ideal index for an out-of-order timestamp
            const idealIndex = -index - 1
            for (let j = 0; j < this.data.length; j++) {
              this.data[j].splice(idealIndex, 0, undefined)
            }
            this.setDataAtIndex(idealIndex, xAxisVal, data[i])
          }
        }
      }

      // Enforce pointsSaved limit - remove oldest data points if exceeded
      // Add 300 point buffer to avoid removing points too often
      if (
        this.pointsSaved > 0 &&
        this.data[0].length > this.pointsSaved + 300
      ) {
        const pointsToRemove = this.data[0].length - this.pointsSaved
        for (let j = 0; j < this.data.length; j++) {
          this.data[j].splice(0, pointsToRemove)
        }
      }

      // If we weren't passed a startTime notify grapher of our start
      if (this.sharedStartTime == null && this.data[0][0]) {
        let newStartTime = this.data[0][0] * 1_000_000_000
        this.$emit('started', newStartTime, this.timeType)
      }
      if (
        this.playbackMode !== 'playback' &&
        this.xAxisIsTime &&
        this.data[0].length > 0
      ) {
        this.initializeRealtimeXAxisAnchor(this.data[0].at(-1))
      }
      this.dataChanged = true
    },
    bsComparator: function (element, needle) {
      return element - needle
    },
    setDataAtIndex: function (index, xAxisVal, newData) {
      this.data[0][index] = xAxisVal
      for (const [key, value] of Object.entries(newData)) {
        if (key === this.actualXAxisItem && !this.xAxisIsAlsoGraphedItem) {
          continue
        }
        const keyIndex = this.indexes[key]
        if (keyIndex) {
          let array = this.data[keyIndex]
          // Unavailable reduced values and non-finite values are graph gaps.
          // The latter are sent as objects with raw set to NaN or infinity.
          if (value === null || value?.raw) {
            array[index] = null
          } else if (typeof value !== 'number') {
            // Can only graph numbers so just set to null
            array[index] = null
            this.notifyNonNumeric = true
            // If it's not already RAW, change the type to RAW
            // NOTE: Some items are RAW strings so they won't ever work
            if (!key.includes('__RAW')) {
              for (let item of this.items) {
                if (this.subscriptionKey(item) === key) {
                  this.selectedItem = item
                  break
                }
              }
              this.changeItem({
                valueType: 'RAW',
                reduced: this.selectedItem.reduced,
                reducedType: this.selectedItem.reducedType,
              })
            }
          } else {
            array[index] = value
          }
        }
      }
    },
    subscriptionKey: function (item) {
      let key = `${item.reduced}__TLM__${item.targetName}__${item.packetName}__${item.itemName}__${item.valueType}`
      if (
        item.reduced === 'REDUCED_MINUTE' ||
        item.reduced === 'REDUCED_HOUR' ||
        item.reduced === 'REDUCED_DAY'
      ) {
        key += `__${item.reducedType}`
      }
      return key
    },
  },
}
</script>

<style>
.v-window-item {
  background-color: var(--color-background-surface-default);
}

/* left right stacked legend */
.uplot.side-legend {
  display: flex;
  width: auto;
}

.uplot.side-legend .u-wrap {
  flex: none;
}

.uplot.side-legend .u-legend {
  text-align: left;
  margin-left: 0;
  width: 220px;
}

.uplot.side-legend .u-legend,
.uplot.side-legend .u-legend tr,
.uplot.side-legend .u-legend th,
.uplot.side-legend .u-legend td {
  display: revert;
}

/* left side we need to order the legend before the plot */
.uplot.left-legend .u-legend {
  order: -1;
}

/* top legend */
.uplot.top-legend {
  display: flex;
  flex-direction: column;
}

.uplot.top-legend .u-legend {
  order: -1;
}

/* This value is large enough to support negative scientific notation
   that we use on the value with rawValue.toExponential(6) */
.u-legend.u-inline .u-series .u-value {
  width: 105px;
}

/* This value is large enough to support our date format: YYYY-MM-DD HH:MM:SS.sss */
.u-legend.u-inline .u-series:first-child .u-value {
  width: 185px;
}

.u-select {
  background-color: rgba(255, 255, 255, 0.07);
}
</style>
<style scoped>
.active {
  background-color: var(--color-background-surface-selected) !important;
}
</style>
