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
  <v-expansion-panels v-model="panel" class="expansion">
    <v-expansion-panel>
      <v-expansion-panel-title class="pulse-i"></v-expansion-panel-title>
      <v-expansion-panel-text>
        <div v-if="selectedGraphId === null">
          <v-row class="my-5">
            <v-spacer />
            <span> Add a graph or select an existing graph to continue </span>
            <v-spacer />
          </v-row>
        </div>

        <v-container v-else class="d-flex pb-0">
          <target-packet-item-chooser
            ref="chooser"
            class="flex-grow-1"
            :initial-target-name="$route.params.target"
            :initial-packet-name="$route.params.packet"
            :initial-item-name="$route.params.item"
            choose-item
            select-types
            show-latest
            @on-set="updateCurrentItem"
          />
          <div class="mt-4 ml-2">
            <v-btn-group density="comfortable" class="split-button">
              <v-btn
                color="primary"
                data-test="add-item"
                :disabled="!hasValidItem"
                @click="addItem(getCurrentItem())"
              >
                Add Item
              </v-btn>
              <v-menu location="bottom end">
                <template #activator="{ props }">
                  <v-btn
                    v-bind="props"
                    color="primary"
                    class="split-button-dropdown"
                    data-test="add-item-menu"
                    :disabled="!hasValidItem"
                  >
                    <v-icon>mdi-chevron-down</v-icon>
                  </v-btn>
                </template>
                <v-list data-test="add-item-graph-list">
                  <v-list-subheader>Add to Graph</v-list-subheader>
                  <v-list-item
                    v-for="graph in graphs"
                    :key="graph"
                    :data-test="`add-to-graph-${graph}`"
                    @click="addItemToGraph(getCurrentItem(), graph)"
                  >
                    <v-list-item-title>
                      {{ getGraphTitle(graph) }}
                    </v-list-item-title>
                  </v-list-item>
                </v-list>
              </v-menu>
            </v-btn-group>
          </div>
          <v-btn
            :class="{
              blink: isPaused,
              'mt-4': true,
              'ml-8': true,
            }"
            color="primary"
            :data-test="isPaused ? 'start-graph' : 'pause-graph'"
            :icon="isPaused ? 'mdi-play' : 'mdi-pause'"
            size="small"
            @click="togglePause"
          />
        </v-container>
      </v-expansion-panel-text>
    </v-expansion-panel>
  </v-expansion-panels>

  <v-btn
    v-if="!graphs?.length"
    class="ma-1"
    text="Add Graph"
    prepend-icon="mdi-plus"
    @click="addGraph"
  />
  <div ref="gridEl" class="grid">
    <div
      v-for="graph in graphs"
      v-show="timeZone"
      :id="`gridItem${graph}`"
      :key="graph"
      :ref="`gridItem${graph}`"
      class="item"
    >
      <div class="item-content">
        <graph
          :id="graph"
          :ref="`graph${graph}`"
          :state="state"
          :start-times="startTimes"
          :selected-graph-id="selectedGraphId"
          :seconds-graphed="settings.secondsGraphed.value"
          :points-saved="settings.pointsSaved.value"
          :points-graphed="settings.pointsGraphed.value"
          :refresh-interval-ms="settings.refreshIntervalMs.value"
          :hide-legend="settings.hideLegend.value"
          :time-zone="timeZone"
          tabindex="0"
          @close-graph="() => closeGraph(graph)"
          @min-max-graph="() => minMaxGraph(graph)"
          @resize="() => resize()"
          @pause="() => (state = 'pause')"
          @start="() => (state = 'start')"
          @click="() => graphSelected(graph)"
          @hide-legend="hideLegend"
          @edit="saveDefaultConfig(currentConfig)"
          @started="graphStarted"
        />
      </div>
    </div>
  </div>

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
  <!-- Note we're using v-if here so it gets re-created each time and refreshes the list -->
  <settings-dialog
    v-if="showSettingsDialog"
    v-model="showSettingsDialog"
    :settings="settings"
    @save="updateSettings"
  />
</template>

<script>
import Muuri from 'muuri'
import { OpenC3Api } from '@openc3/js-common/services'
import {
  Config,
  Graph,
  OpenConfigDialog,
  SaveConfigDialog,
  TargetPacketItemChooser,
} from '@openc3/vue-common/components'
import { useToolHeader } from '@openc3/vue-common/composables'
import SettingsDialog from './SettingsDialog'

const MUURI_REFRESH_TIME = 250
export default {
  components: {
    Graph,
    OpenConfigDialog,
    SaveConfigDialog,
    SettingsDialog,
    TargetPacketItemChooser,
  },
  mixins: [Config],
  data() {
    return {
      title: 'Telemetry Grapher',
      configKey: 'telemetry_grapher',
      showOpenConfig: false,
      showSaveConfig: false,
      showSettingsDialog: false,
      api: null,
      timeZone: null, // deliberately null so we know when it is set
      grid: null,
      panel: 0,
      state: 'stop', // Valid: stop, start, pause
      // Start time in nanoseconds for each time type ('PACKET' / 'RECEIVED')
      startTimes: {},
      // Setup defaults to show an initial graph
      graphs: [0],
      selectedGraphId: 0,
      counter: 1,
      applyingConfig: false,
      observer: null,
      hasValidItem: false,
      menus: [
        {
          label: 'File',
          items: [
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
                this.panel = 0 // Expand the expansion panel
                this.closeAllGraphs()
                this.resetConfigBase()
              },
            },
          ],
        },
        {
          label: 'Graph',
          items: [
            {
              label: 'Add Graph',
              icon: 'mdi-plus',
              command: () => {
                this.addGraph()
              },
            },
            {
              divider: true,
            },
            {
              label: 'Start / Resume',
              icon: 'mdi-play',
              command: () => {
                this.state = 'start'
              },
            },
            {
              label: 'Pause',
              icon: 'mdi-pause',
              command: () => {
                this.state = 'pause'
              },
            },
            {
              label: 'Stop',
              icon: 'mdi-stop',
              command: () => {
                this.state = 'stop'
              },
            },
            {
              divider: true,
            },
            {
              label: 'Clear All Data',
              icon: 'mdi-eraser',
              command: () => {
                this.clearAllData()
              },
            },
            {
              label: 'Settings',
              icon: 'mdi-cog',
              command: () => {
                this.showSettingsDialog = true
              },
            },
          ],
        },
      ],
      settings: {
        secondsGraphed: {
          title: 'Seconds Graphed',
          value: 1000,
          rules: [(value) => !!value || 'Required'],
        },
        pointsSaved: {
          title: 'Points Saved',
          value: 1000000,
          rules: [(value) => !!value || 'Required'],
        },
        pointsGraphed: {
          title: 'Points Graphed',
          value: 1000,
          rules: [(value) => !!value || 'Required'],
        },
        refreshIntervalMs: {
          title: 'Refresh Interval Ms',
          value: 100,
          rules: [(value) => !!value || 'Required'],
        },
        hideLegend: {
          title: 'Hide Legend',
          value: false,
        },
      },
    }
  },
  computed: {
    isPaused: function () {
      return this.state === 'pause'
    },
    currentConfig: function () {
      return {
        settings: {
          secondsGraphed: this.settings.secondsGraphed.value,
          pointsSaved: this.settings.pointsSaved.value,
          pointsGraphed: this.settings.pointsGraphed.value,
          refreshIntervalMs: this.settings.refreshIntervalMs.value,
          hideLegend: this.settings.hideLegend.value,
        },
        graphs: this.grid.getItems().map((item) => {
          // Map the gridItem id to the graph id
          const graphId = `graph${item.getElement().id.substring(8)}`
          const vueGraph = this.$refs[graphId][0]
          let config = {
            items: vueGraph.items,
            title: vueGraph.title,
            fullWidth: vueGraph.fullWidth,
            fullHeight: vueGraph.fullHeight,
            graphMinX: vueGraph.graphMinX,
            graphMaxX: vueGraph.graphMaxX,
            legendPosition: vueGraph.legendPosition,
            lines: vueGraph.lines,
            xAxisItem: vueGraph.xAxisItem,
            drawStyle: vueGraph.drawStyle,
            timeType: vueGraph.timeType,
          }
          // Only add the start and end time if we have both
          // This prevents adding just the start time and having the graph
          // try to pull a LOT of data from some previously set date / time
          if (vueGraph.graphStartDateTime && vueGraph.graphEndDateTime) {
            config.graphStartDateTime = vueGraph.graphStartDateTime
            config.graphEndDateTime = vueGraph.graphEndDateTime
          }
          return config
        }),
      }
    },
  },
  watch: {
    settings: {
      handler: function () {
        this.saveDefaultConfig(this.currentConfig)
      },
      deep: true,
    },
    panel: function () {
      this.resizeAll()
    },
  },
  created() {
    useToolHeader({ title: () => this.title, menus: () => this.menus })
    this.api = new OpenC3Api()
    this.api
      .get_setting('time_zone')
      .then((response) => {
        if (response) {
          this.timeZone = response
        } else {
          this.timeZone = 'local'
        }
        this.$nextTick(() => {
          this.setup()
        })
      })
      .catch((error) => {
        // Do nothing
      })
  },
  beforeUnmount() {
    this.observer.disconnect()
  },
  methods: {
    updateSettings(newValues) {
      for (const key in newValues) {
        this.settings[key].value = newValues[key]
      }
    },
    hideLegend() {
      this.settings.hideLegend.value = true
      this.saveDefaultConfig(this.currentConfig)
    },
    setup: function () {
      this.grid = new Muuri(this.$refs.gridEl, {
        dragEnabled: true,
        layoutOnResize: true,
        // Only allow drags starting from the v-toolbar title
        dragHandle: '.v-toolbar',
      })
      // Sometimes when we move graphs, other graphs become non-interactive
      // This seems to fix that issue
      this.grid.on('move', function (data) {
        data.item.getGrid().synchronize()
      })

      // Called like /tools/tlmgrapher?config=temps
      if (this.$route.query && this.$route.query.config) {
        this.openConfiguration(this.$route.query.config, true) // routed
      }
      // If we're passed in the route then manually addItem
      else if (
        this.$route.params.target &&
        this.$route.params.packet &&
        this.$route.params.item
      ) {
        this.addItem({
          targetName: this.$route.params.target.toUpperCase(),
          packetName: this.$route.params.packet.toUpperCase(),
          itemName: this.$route.params.item.toUpperCase(),
          valueType: 'CONVERTED',
          reduced: 'DECOM',
        })
      } else {
        let config = this.loadDefaultConfig()
        // Only apply the config if it's not an empty object (config does not exist)
        if (JSON.stringify(config) !== '{}') {
          void this.applyConfig(config)
        }
      }
      // Setup the observer to resize the graphs when the nav drawer is opened or closed
      this.observer = new MutationObserver(() => {
        this.resizeAll()
      })
      const navDrawer = document.getElementById('openc3-nav-drawer')
      this.observer.observe(navDrawer, {
        attributes: true,
        attributeOldValue: true,
        attributeFilter: ['class'],
      })
    },
    resizeAll: function () {
      setTimeout(() => {
        this.grid.getItems().map((item) => {
          // Map the gridItem id to the graph id
          const graphId = `graph${item.getElement().id.substring(8)}`
          const vueGraph = this.$refs[graphId][0]
          vueGraph.resize()
        })
        this.resize()
      }, MUURI_REFRESH_TIME)
    },
    graphSelected: function (id) {
      this.selectedGraphId = id
    },
    updateCurrentItem: function (item) {
      this.hasValidItem = !!(
        item.targetName &&
        item.packetName &&
        item.itemName
      )
    },
    getGraphTitle: function (graphId) {
      const graphRef = this.$refs[`graph${graphId}`]
      if (graphRef && graphRef[0]) {
        const title = graphRef[0].title
        if (title) {
          return title
        }
      }
      // Find the index of this graph in the graphs array for display
      const index = this.graphs.indexOf(graphId)
      return `Graph ${index + 1}`
    },
    getCurrentItem: function () {
      const chooser = this.$refs.chooser
      if (!chooser) return null
      return {
        targetName: chooser.selectedTargetName,
        packetName: chooser.selectedPacketName,
        itemName: chooser.selectedItemNameWIndex,
        valueType: chooser.selectedValueType,
        reduced: chooser.selectedReduced,
        reducedType: chooser.selectedReducedType,
      }
    },
    addItemToGraph: function (item, graphId) {
      // Add item to a specific graph
      this.addItem(item, true, graphId)
    },
    addItem: function (newItem, startGraphing = true, graphId = null) {
      const targetGraphId = graphId ?? this.selectedGraphId
      for (const item of this.$refs[`graph${targetGraphId}`][0].items) {
        if (
          newItem.targetName === item.targetName &&
          newItem.packetName === item.packetName &&
          newItem.itemName === item.itemName &&
          newItem.valueType === item.valueType &&
          newItem.reduced === item.reduced &&
          newItem.reducedType === item.reducedType
        ) {
          this.$notify.caution({
            title: 'Item Already Exists',
            body:
              `Item ${newItem.targetName} ${newItem.packetName} ${newItem.itemName} ` +
              `with ${newItem.valueType} ${newItem.reduced} ${newItem.reducedType} already exists!`,
          })
          return
        }
      }
      this.$refs[`graph${targetGraphId}`][0].addItems([newItem])
      if (startGraphing === true) {
        this.state = 'start'
      }
      this.saveDefaultConfig(this.currentConfig)
    },
    addGraph: async function (checkExisting = true) {
      const id = this.counter
      let halfWidth = false
      let halfHeight = false
      // If there are existing graphs figure out how the first one looks
      if (checkExisting && this.graphs.length != 0) {
        if (this.$refs[`graph${this.graphs[0]}`][0].fullWidth === false) {
          halfWidth = true
        }
        if (this.$refs[`graph${this.graphs[0]}`][0].fullHeight === false) {
          halfHeight = true
        }
      }
      // Set selectedGraphId before pushing so the expansion panel renders
      // the full chooser content before the graph mounts and calls getSize()
      this.selectedGraphId = id
      await this.$nextTick()
      this.graphs.push(id)
      this.counter += 1
      this.$nextTick(function () {
        let items = this.grid.add(this.$refs[`gridItem${id}`], {
          active: false,
        })
        this.grid.show(items)
        // Make the new graph match the first one
        if (halfWidth) {
          this.$refs[`graph${id}`][0].collapseWidth()
        }
        if (halfHeight) {
          this.$refs[`graph${id}`][0].collapseHeight()
        }
        setTimeout(() => {
          this.grid.refreshItems().layout()
        }, MUURI_REFRESH_TIME)
      })
      this.saveDefaultConfig(this.currentConfig)
    },
    closeGraph: function (id) {
      let items = this.grid.getItems(this.$refs[`gridItem${id}`])
      this.grid.remove(items)
      this.graphs.splice(this.graphs.indexOf(id), 1)
      // Clear out the startTimes if we close all the graphs ... we're starting over
      if (this.graphs.length === 0) {
        this.startTimes = {}
        this.selectedGraphId = null
      } else {
        this.selectedGraphId = this.graphs[0]
      }
      this.saveDefaultConfig(this.currentConfig)
    },
    closeAllGraphs: function () {
      // Make a copy of this.graphs to iterate on since closeGraph modifies in place
      for (let graph of [...this.graphs]) {
        this.closeGraph(graph)
      }
      this.counter = 0
    },
    clearAllData: function () {
      for (let graph of this.graphs) {
        this.$refs[`graph${graph}`][0].clearAllData()
      }
    },
    minMaxGraph: function (id) {
      this.selectedGraphId = id
      setTimeout(
        () => {
          this.grid.refreshItems().layout()
        },
        MUURI_REFRESH_TIME * 2, // Double the time since there is more animation
      )
      this.saveDefaultConfig(this.currentConfig)
    },
    resize: function () {
      // Calculate the largest height of the legend elements and apply it to all
      const elements = this.$refs.gridEl.querySelectorAll('.u-legend')
      let maxHeight = 0
      elements.forEach((element) => {
        element.style.height = ''
        if (element.clientHeight > maxHeight) {
          maxHeight = element.clientHeight
        }
      })
      if (maxHeight !== 0) {
        elements.forEach((element) => {
          if (element.clientHeight !== maxHeight) {
            element.style.height = `${maxHeight}px`
          }
        })
      }

      setTimeout(
        () => {
          this.grid.refreshItems().layout()
        },
        MUURI_REFRESH_TIME * 2, // Double the time since there is more animation
      )
    },
    graphStarted: function (time, timeType = 'PACKET') {
      // Only set the start time once when notified by the first graph to start
      // This allows us to have a uniform start time on all graphs. Keep one
      // per time type since a packet time and a received time can differ.
      if (this.startTimes[timeType] == null) {
        this.startTimes = { ...this.startTimes, [timeType]: time }
      }
    },
    togglePause: function () {
      if (this.state === 'start') {
        this.state = 'pause'
      } else {
        this.state = 'start'
      }
    },
    applyConfig: async function (config) {
      // Don't save the default config while we're applying new config
      this.dontSaveDefaultConfig = true
      this.closeAllGraphs()
      await this.$nextTick()

      this.settings.secondsGraphed.value = config.settings.secondsGraphed
      this.settings.pointsSaved.value = config.settings.pointsSaved
      this.settings.pointsGraphed.value = config.settings.pointsGraphed
      this.settings.refreshIntervalMs.value = config.settings.refreshIntervalMs
      if (config.settings.hideLegend !== undefined) {
        this.settings.hideLegend.value = config.settings.hideLegend
      }

      let graphs = config.graphs
      for (let _graph of graphs) {
        // eslint-disable-next-line no-await-in-loop -- addGraph reads/increments this.counter across a tick, so calls must be sequential
        await this.addGraph(false) // Don't check existing graphs
      }
      await this.$nextTick()
      graphs.forEach((graph, i) => {
        let vueGraph = this.$refs[`graph${i}`][0]
        vueGraph.title = graph.title
        vueGraph.fullWidth = graph.fullWidth
        vueGraph.fullHeight = graph.fullHeight
        vueGraph.graphMinX = graph.graphMinX
        vueGraph.graphMaxX = graph.graphMaxX
        vueGraph.graphStartDateTime = graph.graphStartDateTime
        vueGraph.graphEndDateTime = graph.graphEndDateTime
        vueGraph.moveLegend(graph.legendPosition)
        if (graph.drawStyle) {
          vueGraph.drawStyle = graph.drawStyle
        }
        // Set before adding items so they subscribe with it. Older configs
        // don't have it and were always packet time.
        vueGraph.setTimeType(graph.timeType || 'PACKET')
        vueGraph.addItems([...graph.items])
        vueGraph.lines = graph.lines
        vueGraph.xAxisItem = graph.xAxisItem
      })
      this.state = 'start'
      this.dontSaveDefaultConfig = false
    },
    openConfiguration: function (name, routed = false) {
      this.openConfigBase(name, routed, async (config) => {
        await this.applyConfig(config)
        this.saveDefaultConfig(config)
      })
      this.panel = null // Minimize the expansion panel
    },
    saveConfiguration: function (name) {
      this.saveConfigBase(name, this.currentConfig)
    },
  },
}
</script>

<style lang="scss" scoped>
.expansion {
  background-color: var(--color-background-base-default) !important;
  padding: 5px;
  padding-bottom: 10px;
}
.v-container {
  max-width: unset;
  padding-top: 0px;
  padding-bottom: 10px;
}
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
.v-navigation-drawer {
  z-index: 2;
}
.grid {
  position: relative;
  overflow-y: hidden;
}
.item {
  position: absolute;
  z-index: 1;
  margin: 0;
}
.item.muuri-item-dragging {
  z-index: 3;
}
.item.muuri-item-releasing {
  z-index: 2;
}
.item.muuri-item-hidden {
  z-index: 0;
}
/* Graph.vue 'width = width / 2.0 - 12' is based on the margin: 6px */
.item-content {
  position: relative;
  cursor: pointer;
  border-radius: 6px;
  margin: 6px;
}
.split-button-dropdown {
  border-left: 1px solid rgba(255, 255, 255, 0.3) !important;
}
</style>
