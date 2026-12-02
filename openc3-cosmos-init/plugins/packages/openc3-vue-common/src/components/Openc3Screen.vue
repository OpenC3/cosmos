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
# This screen expects to be inside of two parent elements.
# An overall item, and then a container for all screens
-->

<template>
  <div ref="bar" :style="computedStyle">
    <v-card
      v-if="!inline"
      :min-height="height"
      :min-width="width"
      style="cursor: default"
    >
      <v-toolbar height="24" :class="{ 'floated-toolbar': floated }">
        <v-btn
          v-show="errors.length !== 0"
          icon="mdi-alert"
          variant="text"
          density="compact"
          data-test="error-graph-icon"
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
          data-test="edit-screen-icon"
          aria-label="Edit Screen"
          @click="openEdit"
        />
        <v-tooltip v-if="!fixFloated" :open-delay="600" location="top">
          <template #activator="{ props }">
            <div v-bind="props">
              <v-btn
                :icon="floated ? 'mdi-balloon' : 'mdi-view-grid-outline'"
                variant="text"
                density="compact"
                data-test="float-screen-icon"
                :aria-label="floated ? 'Unfloat Screen' : 'Float Screen'"
                @click="floatScreen"
              />
            </div>
          </template>
          <span> {{ floated ? 'Unfloat Screen' : 'Float Screen' }} </span>
        </v-tooltip>
        <v-tooltip v-if="floated" :open-delay="600" location="top">
          <template #activator="{ props }">
            <div v-bind="props">
              <v-btn
                icon="mdi-arrow-up"
                variant="text"
                density="compact"
                data-test="up-screen-icon"
                aria-label="Move Screen Up"
                @click="upScreen"
              />
            </div>
          </template>
          <span> Move Screen Up </span>
        </v-tooltip>
        <v-tooltip
          v-if="floated && zIndex > minZ"
          :open-delay="600"
          location="top"
        >
          <template #activator="{ props }">
            <div v-bind="props">
              <v-btn
                icon="mdi-arrow-down"
                variant="text"
                density="compact"
                data-test="down-screen-icon"
                aria-label="Move Screen Down"
                @click="downScreen"
              />
            </div>
          </template>
          <span> Move Screen Down </span>
        </v-tooltip>
        <v-spacer />
        <span> {{ target }} {{ screen }} </span>
        <v-spacer />
        <v-btn
          v-if="expand"
          icon="mdi-window-minimize"
          variant="text"
          density="compact"
          data-test="minimize-screen-icon"
          aria-label="Minimize Screen"
          @click="minMaxTransition"
        />
        <v-btn
          v-else
          icon="mdi-window-maximize"
          variant="text"
          density="compact"
          data-test="maximize-screen-icon"
          aria-label="Maximize Screen"
          @click="minMaxTransition"
        />
        <v-btn
          v-if="showClose"
          icon="mdi-close-box"
          variant="text"
          density="compact"
          data-test="close-screen-icon"
          aria-label="Close Screen"
          @click="$emit('close-screen')"
        />
      </v-toolbar>
      <v-expand-transition v-if="!editDialog">
        <div
          v-show="expand"
          ref="screen"
          class="pa-1"
          style="position: relative"
        >
          <v-overlay
            style="pointer-events: none"
            :model-value="errors.length !== 0"
            opacity="0.8"
            contained
            scroll-strategy="none"
          />
          <vertical-widget
            :key="screenKey"
            :widgets="layoutStack[0].widgets"
            :screen-values="screenValues"
            :screen-time-zone="timeZone"
            @add-item="addItem"
            @delete-item="deleteItem"
            @open="open"
            @close="close"
            @close-all="closeAll"
            @screen-error="addError"
            @screen-check-items="checkItems"
            @screen-errors-cleared="clearErrorSource"
          />
        </div>
      </v-expand-transition>
    </v-card>

    <div v-if="inline" class="pa-1" style="position: relative">
      <v-overlay
        style="pointer-events: none"
        :model-value="errors.length !== 0"
        opacity="0.8"
        contained
        scroll-strategy="none"
      />
      <v-btn
        v-show="errors.length !== 0"
        icon="mdi-alert"
        variant="text"
        density="compact"
        data-test="error-graph-icon"
        aria-label="Show Errors"
        @click="
          () => {
            errorDialog = true
          }
        "
      />
      <vertical-widget
        :key="screenKey"
        :widgets="layoutStack[0].widgets"
        :screen-values="screenValues"
        :screen-time-zone="timeZone"
        @add-item="addItem"
        @delete-item="deleteItem"
        @open="open"
        @close="close"
        @close-all="closeAll"
        @screen-error="addError"
        @screen-check-items="checkItems"
        @screen-errors-cleared="clearErrorSource"
      />
    </div>

    <edit-screen-dialog
      v-if="editDialog"
      v-model="editDialog"
      :target="target"
      :screen="screen"
      :definition="currentDefinition"
      :keywords="keywords"
      :errors="errors"
      @save="saveEdit"
      @cancel="cancelEdit"
      @delete="deleteScreen"
    />

    <!-- Error dialog -->
    <v-dialog v-model="errorDialog" width="60vw">
      <v-toolbar height="24">
        <v-spacer />
        <span> Screen: {{ target }} {{ screen }} Errors </span>
        <v-spacer />
      </v-toolbar>
      <v-card>
        <v-textarea class="errors" readonly rows="13" :model-value="error" />
        <v-card-actions class="pb-5">
          <v-spacer />
          <v-btn variant="outlined" class="mr-2" @click="clearErrors">
            Clear Errors
          </v-btn>
          <v-btn variant="flat" class="mr-2" @click="errorDialog = false">
            Close
          </v-btn>
        </v-card-actions>
      </v-card>
    </v-dialog>
  </div>
</template>

<script>
import { uniqueId } from 'lodash'
import {
  Api,
  ConfigParserError,
  ConfigParserService,
  OpenC3Api,
} from '@openc3/js-common/services'
import WidgetComponents from '@/widgets/WidgetComponents'
import { AGING_UPDATES } from '@/widgets/VWidget'
import { SerialUpdater } from '@/util/serialUpdater'
import EditScreenDialog from './EditScreenDialog.vue'

const MAX_ERRORS = 20
// Identifies our own get_tlm_values poll as the source of a transient error
const POLL_ERROR_SOURCE = 'screen:get_tlm_values'

// Values compare equal if they're the same primitive or have equal contents.
// Array and object values (ARRAY widgets, BLOCK, etc) come back as new objects
// every poll. Compare recursively because telemetry can contain BigInts.
function sameValue(a, b) {
  if (Object.is(a, b)) {
    return true
  }
  if (
    a === null ||
    b === null ||
    typeof a !== 'object' ||
    typeof b !== 'object' ||
    Array.isArray(a) !== Array.isArray(b)
  ) {
    return false
  }
  const keys = Object.keys(a)
  return (
    keys.length === Object.keys(b).length &&
    keys.every((key) => Object.hasOwn(b, key) && sameValue(a[key], b[key]))
  )
}

export default {
  components: {
    EditScreenDialog,
  },
  mixins: [WidgetComponents],
  props: {
    target: {
      type: String,
      default: '',
    },
    screen: {
      type: String,
      default: '',
    },
    definition: {
      type: String,
      default: '',
    },
    keywords: {
      type: Array,
      default: () => [],
    },
    initialFloated: {
      type: Boolean,
      default: false,
    },
    initialTop: {
      type: Number,
      default: 0,
    },
    initialLeft: {
      type: Number,
      default: 0,
    },
    initialZ: {
      type: Number,
      default: 0,
    },
    initialWidth: {
      type: Number,
      default: null,
    },
    minZ: {
      type: Number,
      default: 0,
    },
    fixFloated: {
      type: Boolean,
      default: false,
    },
    count: {
      type: Number,
      default: 0,
    },
    showClose: {
      type: Boolean,
      default: true,
    },
    timeZone: {
      type: String,
      default: 'local',
    },
    inline: {
      type: Boolean,
      default: false,
    },
    playbackMode: {
      type: String,
      default: 'realtime',
    },
    playbackDateTime: {
      type: Date,
      default: null,
    },
    frozen: {
      type: Boolean,
      default: false,
    },
    frozenValues: {
      type: Object,
      default: null,
    },
  },
  emits: [
    'close-screen',
    'delete-screen',
    'drag-screen',
    'edit-screen',
    'float-screen',
    'min-max-screen',
    'unfloat-screen',
  ],
  data() {
    return {
      api: null,
      backup: '',
      currentDefinition: this.definition,
      editDialog: false,
      expand: true,
      configParser: null,
      currentLayout: null,
      layoutStack: [],
      namedWidgets: {},
      dynamicWidgets: [],
      width: null,
      height: null,
      staleTime: 30,
      cacheTimeout: 0.1,
      globalSettings: [],
      substitute: false,
      original_target_name: null,
      force_substitute: false,
      pollingPeriod: 1,
      errors: [],
      errorDialog: false,
      screenKey: null,
      dragX: 0,
      dragY: 0,
      floated: this.initialFloated,
      top: this.initialTop,
      left: this.initialLeft,
      zIndex: this.initialZ,
      floatedWidth: this.initialWidth,
      changeCounter: 0,
      screenItems: [],
      actualScreenItems: [],
      screenValues: {},
      updateCounter: 0,
      updater: null,
      closed: false,
      screenId: uniqueId('openc3-screen_'),
      tlmAvailableTimeout: null,
    }
  },
  computed: {
    error: function () {
      if (this.errorDialog && this.errors.length > 0) {
        let messages = new Set()
        let result = ''
        for (const error of this.errors) {
          if (messages.has(error.message)) {
            continue
          }
          let msg = `${error.time}: (${error.type}) ${error.message}\n`
          result += msg
          messages.add(error.message)
        }
        return result
      }
      return null
    },
    computedStyle() {
      let style = {}
      const origWidth =
        this.width || this.floatedWidth || this.$refs.bar?.clientWidth
      if (this.floated) {
        style['position'] = 'absolute'
        style['top'] = this.top + 'px'
        style['left'] = this.left + 'px'
        style['width'] = origWidth + 'px'
      }
      return style
    },
  },
  watch: {
    count: {
      handler(newValue, oldValue) {
        this.currentDefinition = this.definition
        this.rerender()
      },
    },
    playbackDateTime: {
      handler(newValue, oldValue) {
        if (this.playbackMode === 'playback' && newValue) {
          this.update()
        }
      },
    },
    playbackMode: {
      handler(newValue, oldValue) {
        if (newValue === 'realtime') {
          this.updateRefreshInterval()
        } else {
          // Initially playback just clears all updates
          // The play button restarts the updater
          clearInterval(this.updater)
          this.updater = null
          // Drop the realtime poll still running, if any
          this.poller.reset()
        }
      },
    },
    frozen: {
      handler(newValue) {
        if (newValue) {
          // Stop updates when frozen
          if (this.updater) {
            clearInterval(this.updater)
            this.updater = null
          }
          // Drop the poll still running, if any, so it doesn't overwrite the
          // frozen values
          this.poller.reset()
        } else if (this.playbackMode === 'realtime') {
          // Resume updates when unfrozen
          this.updateRefreshInterval()
        }
      },
    },
    frozenValues: {
      immediate: true,
      handler(newValue) {
        if (newValue && this.frozen) {
          // Apply frozen values to screenValues
          Object.assign(this.screenValues, newValue)
        }
      },
    },
  },
  // Called when an error from any descendent component is captured
  // We need this because an error can occur from any of the children
  // in the widget stack and are typically thrown on create()
  errorCaptured(err, vm, info) {
    // Keep the stack for debugging, it isn't preserved in this.errors
    console.error('Screen widget error', err, info)
    // Widgets throw ConfigParserError (see screenError in Widget.js) which
    // carries the screen definition line, but anything else thrown from a
    // widget lands here too, so pull out what's there rather than assuming.
    this.addError({
      type: err.usage ? 'usage' : 'error',
      // ConfigParserError isn't an Error so String(err) is useless on it,
      // but a bare throw of a non-Error still needs something readable
      message: err.message ?? String(err),
      usage: err.usage,
      line: err.line,
      lineNumber: err.lineNumber,
    })
    return false
  },
  created() {
    // Consecutive polls each item has come back unchanged. Deliberately not
    // reactive, nothing renders from it.
    this.unchangedCounts = {}
    this.api = new OpenC3Api()
    // One realtime get_tlm_values at a time so a slow server (e.g. LATEST
    // items on a large target) doesn't get a new request every polling period.
    // An update asked for meanwhile, like the poll after the screen's items
    // change, runs once the current one ends.
    // Checked again before a queued update, which can come due after the
    // screen was frozen, switched to playback or closed.
    this.poller = new SerialUpdater((isStale) => this.fetchValues(isStale), {
      queue: true,
      canRun: () =>
        !this.frozen && this.playbackMode === 'realtime' && !this.closed,
    })
    this.configParser = new ConfigParserService()
    this.parseDefinition()
    this.screenKey = Math.floor(Math.random() * 1000000)
  },
  mounted() {
    if (this.playbackMode === 'realtime' && !this.frozen) {
      this.updateRefreshInterval()
    }
    // If frozen with frozenValues, apply them after parsing
    if (this.frozen && this.frozenValues) {
      this.$nextTick(() => {
        Object.assign(this.screenValues, this.frozenValues)
      })
    }
    if (this.floated) {
      this.$refs.bar.onmousedown = this.dragMouseDown
      this.$refs.bar.parentElement.parentElement.style =
        'z-index: ' + this.zIndex
    }
  },
  unmounted() {
    this.closed = true
    this.poller.reset()
    if (this.updater != null) {
      clearInterval(this.updater)
      this.updater = null
    }
    if (this.tlmAvailableTimeout != null) {
      clearTimeout(this.tlmAvailableTimeout)
      this.tlmAvailableTimeout = null
    }
  },
  methods: {
    // These are API methods that ButtonWidget uses to open and close screens
    open(target, screen) {
      this.$parent.showScreen(target, screen)
    },
    close(target, screen) {
      this.$parent.closeScreenByName(target, screen)
    },
    closeAll() {
      this.$parent.closeAll()
    },
    clearErrors: function () {
      this.errors = []
    },
    // A transient error belongs to whatever produced it and is cleared when
    // that recovers, so this only drops the errors from one source. Clearing
    // every transient error on any success would let a screen that both polls
    // and streams hide a stream that is still disconnected.
    clearErrorSource: function ({ source }) {
      this.errors = this.errors.filter(
        (error) => !error.transient || error.source !== source,
      )
    },
    // Single entry point for every screen error: errorCaptured for widgets that
    // throw while building, and the 'screen-error' event (emitScreenError in
    // Widget.js) for widgets that fail after they're built.
    addError: function (error) {
      if (!error?.message || this.errors.length >= MAX_ERRORS) {
        return
      }
      // A widget that keeps failing (a reconnect loop, say) would otherwise
      // fill the list with the same message and push out everything else
      const duplicate = this.errors.find(
        (existing) =>
          existing.message === error.message &&
          existing.lineNumber === error.lineNumber,
      )
      if (duplicate) {
        return
      }
      this.errors.push({
        ...error,
        type: error.type || 'error',
        time: error.time || new Date().getTime(),
      })
    },
    updateRefreshInterval: function () {
      if (this.updater) {
        clearInterval(this.updater)
        this.updater = null
      }
      // If pollingPeriod is 0, don't poll the screen
      if (this.pollingPeriod === 0) {
        return
      }
      // Poll right away so values appear immediately rather than after a full
      // polling period, then continue on the interval from this point
      this.update()
      let refreshInterval = this.pollingPeriod * 1000
      this.updater = setInterval(() => {
        this.update()
      }, refreshInterval)
    },
    parseDefinition: function () {
      // Each time we start over and parse the screen definition
      this.clearErrors()
      this.screenItems = []
      this.unchangedCounts = {}
      // Reset what we poll along with it. The new definition may register no
      // items at all (a screen of nothing but graphs, say) in which case
      // nothing calls debouncedUpdateTlmAvailable and this would otherwise
      // keep polling the previous screen's items forever.
      this.actualScreenItems = []
      if (this.tlmAvailableTimeout != null) {
        clearTimeout(this.tlmAvailableTimeout)
        this.tlmAvailableTimeout = null
      }
      this.namedWidgets = {}
      this.layoutStack = []
      this.dynamicWidgets = []
      // Every screen starts with a VerticalWidget
      this.layoutStack.push({
        type: 'VerticalWidget',
        parameters: [],
        // SETTING with no widget in front of it applies to the layout, so this
        // has to exist even though nothing can set it on the implicit one
        settings: [],
        widgets: [],
      })
      this.currentLayout = this.layoutStack[this.layoutStack.length - 1]

      // parse_string runs our callback synchronously, so anything it throws
      // comes back out here. It has to be caught: this runs from created() and
      // from rerender(), neither of which is a place errorCaptured can see, so
      // an uncaught throw takes down the whole screen instead of reporting the
      // bad line.
      try {
        this.parseKeywords()
      } catch (error) {
        this.addError({
          type: error.usage ? 'usage' : 'error',
          message: error.message ?? String(error),
          usage: error.usage,
          line: error.line,
          lineNumber: error.lineNumber,
        })
      }
      // This can happen if there is a typo in a layout widget with a corresponding END
      if (typeof this.layoutStack[0] === 'undefined') {
        // Warn about any of the Dynamic widgets we found .. they could be typos
        const names = this.dynamicWidgets.map(
          (widget) => `${widget.name} (line ${widget.lineNumber})`,
        )
        // lineNumber must stay numeric so the errors sort and format correctly,
        // so anchor the error on the first suspect and name the rest in the
        // message
        const suspect = this.dynamicWidgets[0]
        this.addError({
          type: 'usage',
          message: `Unknown widget! Are these widgets: ${names.join(', ')}?`,
          line: suspect?.line,
          lineNumber: suspect?.lineNumber,
        })
        // Create a simple VerticalWidget to replace the bad widget so
        // the layout stack can successfully unwind
        this.layoutStack[0] = {
          type: 'VerticalWidget',
          parameters: [],
          settings: [],
          widgets: [],
        }
      } else {
        this.applyGlobalSettings(this.layoutStack[0].widgets)
      }
    },
    parseKeywords: function () {
      this.configParser.parse_string(
        this.currentDefinition,
        '',
        false,
        true,
        (keyword, parameters, line, lineNumber) => {
          if (keyword) {
            switch (keyword) {
              case 'SCREEN': {
                this.configParser.verify_num_parameters(
                  3,
                  4,
                  `${keyword} <Width or AUTO> <Height or AUTO> <Polling Period>`,
                )
                // Validate width - must be numeric or 'AUTO'
                if (parameters[0].toUpperCase() === 'AUTO') {
                  this.width = null
                } else if (Number.isFinite(Number.parseInt(parameters[0]))) {
                  this.width = Number.parseInt(parameters[0])
                } else {
                  throw new ConfigParserError(
                    this.configParser,
                    `SCREEN width must be a number or AUTO, got '${parameters[0]}'`,
                    `${keyword} <Width or AUTO> <Height or AUTO> <Polling Period>`,
                  )
                }
                // Validate height - must be numeric or 'AUTO'
                if (parameters[1].toUpperCase() === 'AUTO') {
                  this.height = null
                } else if (Number.isFinite(Number.parseInt(parameters[1]))) {
                  this.height = Number.parseInt(parameters[1])
                } else {
                  throw new ConfigParserError(
                    this.configParser,
                    `SCREEN height must be a number or AUTO, got '${parameters[1]}'`,
                    `${keyword} <Width or AUTO> <Height or AUTO> <Polling Period>`,
                  )
                }
                // Validate polling period - must be numeric (0 means no polling)
                const pollingValue = Number.parseFloat(parameters[2])
                if (
                  Number.isNaN(pollingValue) ||
                  pollingValue < 0 ||
                  (pollingValue > 0 && pollingValue < 0.1)
                ) {
                  throw new ConfigParserError(
                    this.configParser,
                    `SCREEN polling period must be a number 0 or >= 0.1, got '${parameters[2]}'`,
                    `${keyword} <Width or AUTO> <Height or AUTO> <Polling Period>`,
                  )
                }
                this.pollingPeriod = pollingValue
                break
              }
              case 'END':
                this.configParser.verify_num_parameters(0, 0, `${keyword}`)
                // Never pop the implicit VerticalWidget every screen starts
                // with. Without this an extra END leaves currentLayout
                // undefined and the next keyword dies with a TypeError.
                if (this.layoutStack.length === 1) {
                  throw new ConfigParserError(
                    this.configParser,
                    'END without a matching layout widget',
                    `${keyword}`,
                  )
                }
                this.layoutStack.pop()
                this.currentLayout =
                  this.layoutStack[this.layoutStack.length - 1]
                break
              case 'STALE_TIME':
                this.configParser.verify_num_parameters(
                  1,
                  1,
                  `${keyword} <Time (s)>`,
                )
                this.staleTime = Number.parseInt(parameters[0])
                if (Number.isNaN(this.staleTime)) {
                  throw new ConfigParserError(
                    this.configParser,
                    `SCREEN stale time must be a number, got '${parameters[0]}'`,
                    `${keyword} <Time (s)>`,
                  )
                }
                break
              case 'SUBSETTING':
                this.configParser.verify_num_parameters(
                  3,
                  null,
                  `${keyword} <Index> <Widget Type> <Widget Settings...>`,
                )
                if (parameters[1] === 'RAW') {
                  parameters[1] = 'RAW__' + parameters[2].toLowerCase()
                }
              // falls through
              case 'SETTING': {
                this.configParser.verify_num_parameters(
                  2,
                  null,
                  `${keyword} <Widget Type> <Widget Settings...>`,
                )
                if (parameters[0] === 'RAW') {
                  parameters[0] = 'RAW__' + parameters[1].toLowerCase()
                }
                const widget =
                  this.currentLayout.widgets[
                    this.currentLayout.widgets.length - 1
                  ] ?? this.currentLayout
                widget.settings.push(parameters)
                break
              }
              case 'TOOLTIP': {
                this.configParser.verify_num_parameters(
                  1,
                  2,
                  `${keyword} <Tooltip Text> <Delay (ms)>`,
                )
                let delay = 600 // Default delay in ms
                if (parameters[1] !== undefined) {
                  delay = Number.parseInt(parameters[1])
                  if (Number.isNaN(delay)) {
                    throw new ConfigParserError(
                      this.configParser,
                      `SCREEN tooltip delay must be a number, got '${parameters[1]}'`,
                      `${keyword} <Tooltip Text> <Delay (ms)>`,
                    )
                  }
                }

                // Add TOOLTIP to the previous widget's settings (like SETTING does)
                const tooltipWidget =
                  this.currentLayout.widgets[
                    this.currentLayout.widgets.length - 1
                  ] ?? this.currentLayout
                tooltipWidget.settings.push(['TOOLTIP', parameters[0], delay])
                break
              }
              case 'GLOBAL_SUBSETTING':
                this.configParser.verify_num_parameters(
                  3,
                  null,
                  `${keyword} <Index> <Widget Type> <Widget Settings...>`,
                )
                if (parameters[2] === 'RAW') {
                  parameters[2] = 'RAW__' + parameters[3].toLowerCase()
                }
              // falls through
              case 'GLOBAL_SETTING':
                this.configParser.verify_num_parameters(
                  2,
                  null,
                  `${keyword} <Widget Type> <Widget Settings...>`,
                )
                if (parameters[1] === 'RAW') {
                  parameters[1] = 'RAW__' + parameters[2].toLowerCase()
                }
                this.globalSettings.push(parameters)
                break
              default:
                this.processWidget(keyword, parameters, line, lineNumber)
                break
            } // switch keyword
          } // if keyword
        },
      )
    },
    openEdit: function () {
      // Make a copy in case they edit and cancel
      this.backup = this.currentDefinition.repeat(1)
      this.editDialog = true
    },
    upScreen: function () {
      this.zIndex += 1
      this.$refs.bar.parentElement.parentElement.style =
        'z-index: ' + this.zIndex
      this.$emit('drag-screen', [
        this.floated,
        this.top,
        this.left,
        this.zIndex,
        this.floatedWidth,
      ])
    },
    downScreen: function () {
      if (this.zIndex > this.minZ) {
        this.zIndex -= 1
        this.$refs.bar.parentElement.parentElement.style =
          'z-index: ' + this.zIndex
        this.$emit('drag-screen', [
          this.floated,
          this.top,
          this.left,
          this.zIndex,
        ])
      }
    },
    floatScreen: function () {
      if (this.floated) {
        this.$refs.bar.onmousedown = null
        this.$refs.bar.parentElement.parentElement.style = 'z-index: 0'
        this.floated = false
        this.$emit('unfloat-screen', [
          this.floated,
          this.top,
          this.left,
          this.zIndex,
          this.floatedWidth,
        ])
      } else {
        let bodyRect =
          this.$refs.bar.parentElement.parentElement.parentElement.getBoundingClientRect()
        let elemRect = this.$refs.bar.getBoundingClientRect()
        this.top = elemRect.top - bodyRect.top - 5
        this.left = elemRect.left - bodyRect.left - 5
        this.floatedWidth = this.$refs.bar.clientWidth
        this.$refs.bar.onmousedown = this.dragMouseDown
        this.$refs.bar.parentElement.parentElement.style =
          'z-index: ' + this.zIndex
        this.floated = true
        this.$emit('float-screen', [
          this.floated,
          this.top,
          this.left,
          this.zIndex,
          this.floatedWidth,
        ])
      }
    },
    dragMouseDown: function (e) {
      e = e || window.event
      const target = e.target

      // Only allow dragging from the toolbar, not the screen content
      const isInToolbar = target.closest('.v-toolbar')
      if (!isInToolbar) {
        return
      }

      // Don't allow dragging from interactive elements (buttons, inputs, etc.)
      const interactiveTags = ['INPUT', 'TEXTAREA', 'BUTTON', 'SELECT']
      const interactiveSelectors = [
        'button',
        '.v-btn',
        'input',
        'textarea',
        '.v-text-field',
        '.v-select',
        '.v-combobox',
        '.v-autocomplete',
      ]

      const isInteractive =
        interactiveTags.includes(target.tagName) ||
        interactiveSelectors.some((selector) => target.closest(selector))

      if (!isInteractive) {
        e.preventDefault()
        // get the mouse cursor position at startup:
        this.dragX = e.clientX
        this.dragY = e.clientY
        document.onmouseup = this.closeDragElement
        // call a function whenever the cursor moves:
        document.onmousemove = this.elementDrag
      }
    },
    elementDrag: function (e) {
      e = e || window.event
      e.preventDefault()
      // calculate the new cursor position:
      let xOffset = this.dragX - e.clientX
      let yOffset = this.dragY - e.clientY
      this.dragX = e.clientX
      this.dragY = e.clientY
      // set the element's new position:
      this.top = this.$refs.bar.offsetTop - yOffset
      this.left = this.$refs.bar.offsetLeft - xOffset
      this.$emit('drag-screen', [
        this.floated,
        this.top,
        this.left,
        this.zIndex,
        this.floatedWidth,
      ])
    },
    closeDragElement: function () {
      // stop moving when mouse button is released:
      document.onmouseup = null
      document.onmousemove = null
    },
    rerender: function () {
      this.parseDefinition()
      this.updateRefreshInterval()
      // Force re-render
      this.screenKey = Math.floor(Math.random() * 1000000)
      // Don't clear errors here: parseDefinition already cleared the previous
      // screen's, and the widgets report theirs as they're created, which
      // happens before this tick runs
      this.$nextTick(function () {
        this.$emit('edit-screen')
      })
    },
    cancelEdit: function () {
      this.file = null
      this.editDialog = false
      // Restore the backup since we cancelled
      this.currentDefinition = this.backup
      this.rerender()
    },
    saveEdit: function (definition) {
      this.editDialog = false
      this.currentDefinition = definition
      this.rerender()
      this.$nextTick(function () {
        Api.post(
          '/openc3-api/screen/',
          {
            data: {
              scope: window.openc3Scope,
              target: this.target,
              screen: this.screen,
              text: this.currentDefinition,
            },
          },
          0,
        ).catch(console.error)
      })
    },
    deleteScreen: function () {
      this.editDialog = false
      Api.delete(`/openc3-api/screen/${this.target}/${this.screen}`)
        .then((response) => {
          this.$emit('delete-screen')
        })
        .catch(console.error)
    },
    minMaxTransition: function () {
      this.expand = !this.expand
      this.$emit('min-max-screen')
    },
    processWidget: function (keyword, parameters, line, lineNumber) {
      let widgetName = null
      if (keyword === 'NAMED_WIDGET') {
        this.configParser.verify_num_parameters(
          2,
          null,
          `${keyword} <Widget Name> <Widget Type> <Widget Settings... (optional)>`,
        )
        widgetName = parameters[0].toUpperCase()
        keyword = parameters[1].toUpperCase()
        parameters = parameters.slice(2, parameters.length)
      }
      const componentName =
        keyword.charAt(0).toUpperCase() +
        keyword.slice(1).toLowerCase() +
        'Widget'
      let settings = []
      // Give all the widgets a reference to this screen
      // Use settings so we don't break existing custom widgets
      settings.push(['__SCREEN_ID__', this.screenId])
      if (widgetName !== null) {
        // Push a reference to the screen so the layout can register when it is created
        // We do this because the widget isn't actually created until
        // the layout happens with <component :is='type'>
        settings.push(['NAMED_WIDGET', widgetName])
      }
      // If this is a layout widget we add it to the layoutStack and reset the currentLayout
      if (
        keyword === 'VERTICAL' ||
        keyword === 'VERTICALBOX' ||
        keyword === 'HORIZONTAL' ||
        keyword === 'HORIZONTALBOX' ||
        keyword === 'MATRIXBYCOLUMNS' ||
        keyword === 'TABBOOK' ||
        keyword === 'TABITEM' ||
        keyword === 'CANVAS' ||
        keyword === 'RADIOGROUP' ||
        keyword === 'SCROLLWINDOW'
      ) {
        const layout = {
          type: componentName,
          parameters: parameters,
          settings: settings,
          screenValues: this.screenValues,
          screenTimeZone: this.timeZone,
          widgets: [],
        }
        this.layoutStack.push(layout)
        this.currentLayout.widgets.push(layout)
        this.currentLayout = layout
      } else if (this.$options.components[componentName]) {
        this.currentLayout.widgets.push({
          type: componentName,
          target: this.target,
          parameters: parameters,
          settings: settings,
          screenValues: this.screenValues,
          screenTimeZone: this.timeZone,
          line: line,
          lineNumber: lineNumber,
        })
      } else {
        let widget = {
          type: 'DynamicWidget',
          target: this.target,
          parameters: parameters,
          settings: settings,
          screenValues: this.screenValues,
          screenTimeZone: this.timeZone,
          name: componentName,
          line: line,
          lineNumber: lineNumber,
        }
        this.currentLayout.widgets.push(widget)
        this.dynamicWidgets.push(widget)
      }
    },
    applyGlobalSettings: function (widgets) {
      widgets.forEach((widget) => {
        this.globalSettings.forEach((setting) => {
          // widget.type is already the full camelcase widget name like LabelWidget
          // so we have to lower case both and tack on 'widget' to compare
          if (
            widget.type.toLowerCase() ===
            setting[0].toLowerCase() + 'widget'
          ) {
            const existingSetting = widget.settings.find(
              (s) => s[0] === setting[1],
            )
            if (!existingSetting) {
              widget.settings.push(setting.slice(1))
            }
          }
        })
        // Recursively apply to all widgets contained in layouts
        if (widget.widgets) {
          this.applyGlobalSettings(widget.widgets)
        }
      })
    },
    update: function () {
      // Don't update if frozen
      if (this.frozen) {
        return
      }
      // Playback asks for a different time on every step, and showing each
      // as it arrives keeps the display moving even when the historical
      // lookup takes longer than a step
      if (this.playbackMode === 'playback') {
        void this.fetchValues() // Handles its own errors
        return
      }
      void this.poller.run() // fetchValues handles its own errors
    },
    // isStale() is true once the poller has been reset, e.g. by freezing the
    // screen, meaning this request's values are no longer wanted
    fetchValues: function (isStale = () => false) {
      // Frozen screens show saved values
      if (this.frozen) {
        return
      }
      // Only pass the dateTime if we're in playback mode, null means realtime
      let dateTime =
        this.playbackMode === 'playback' ? this.playbackDateTime : null
      const items = this.actualScreenItems
      if (items.length !== 0) {
        return this.api
          .get_tlm_values(
            items,
            this.staleTime,
            this.cacheTimeout,
            dateTime,
            null,
            // A user without 'tlm' permission on these items gets a 403 on every
            // update. Don't raise the global notification, we display the error
            // on the screen itself (click the error icon in the screen toolbar).
            { 'Ignore-Errors': '403' },
          )
          .then((data) => {
            // The items changed while this was running. Their update is
            // queued behind this one, so drop these values. Also drop them if
            // the screen was frozen or closed meanwhile.
            if (
              items !== this.actualScreenItems ||
              isStale() ||
              this.frozen ||
              this.closed
            ) {
              return
            }
            if (data && data.length > 0) {
              this.updateValues(data)
              // Clear the errors from this poll on a successful fetch, but not
              // errors from anything else: a streaming widget's disconnect has
              // nothing to do with whether the REST API answered.
              this.clearErrorSource({ source: POLL_ERROR_SOURCE })
            }
          })
          .catch((error) => {
            if (isStale() || this.closed) {
              return
            }
            // Note: OpenC3Api rejects with an Error built from the server
            // response so the message is the useful part. JSON.stringify on an
            // Error returns '{}' because its fields aren't enumerable.
            this.addError({
              message: error.message || JSON.stringify(error, null, 2),
              transient: true,
              source: POLL_ERROR_SOURCE,
            })
          })
      }
    },
    updateValues: function (values) {
      this.updateCounter += 1
      if (
        values.length != this.screenItems.length ||
        values.length != this.actualScreenItems.length
      ) {
        console.error(
          `get_tlm_values mismatch: data.length: ${values.length}, screenItems.length: ${this.screenItems.length}, actualScreenItems.length: ${this.actualScreenItems.length}`,
          JSON.stringify(values),
          JSON.stringify(this.screenItems),
          JSON.stringify(this.actualScreenItems),
        )
      } else {
        // The same item can appear more than once in screenItems but it
        // should only count as one poll per update
        const seen = new Set()
        for (let i = 0; i < values.length; i++) {
          const valueId = this.screenItems[i]
          if (seen.has(valueId)) {
            continue
          }
          seen.add(valueId)
          const previous = this.screenValues[valueId]
          if (
            previous &&
            sameValue(previous[0], values[i][0]) &&
            previous[1] === values[i][1]
          ) {
            const count = (this.unchangedCounts[valueId] || 0) + 1
            this.unchangedCounts[valueId] = count
            // Widgets fade unchanged values on each counter bump. Once the
            // fade is done another update changes nothing on screen, so skip
            // it rather than re-render every widget on every poll.
            if (count > AGING_UPDATES) {
              continue
            }
          } else {
            this.unchangedCounts[valueId] = 0
          }
          values[i].push(this.updateCounter)
          this.screenValues[valueId] = values[i]
        }
      }
    },
    // The screen can be re-parsed while a get_tlm_available call is in flight.
    // The response describes the items we asked for, so it only applies if the
    // screen still has exactly those items in the same order.
    sameScreenItems: function (items) {
      return (
        items.length === this.screenItems.length &&
        items.every((item, index) => item === this.screenItems[index])
      )
    },
    debouncedUpdateTlmAvailable: function () {
      // Skip API calls when frozen - we're using saved values
      if (this.frozen) {
        return
      }
      if (this.tlmAvailableTimeout != null) {
        clearTimeout(this.tlmAvailableTimeout)
      }
      this.tlmAvailableTimeout = setTimeout(() => {
        const requestedItems = [...this.screenItems]
        this.api
          .get_tlm_available(requestedItems, {}, { 'Ignore-Errors': '403' })
          .then((data) => {
            if (!this.sameScreenItems(requestedItems)) {
              return
            }
            this.actualScreenItems = data
            // mounted() starts the interval before any widget has registered an
            // item, so its immediate poll had nothing to ask for. Now that we
            // know what to request, poll immediately instead of leaving the
            // screen blank until the interval comes back around.
            if (this.updater !== null) {
              this.updateRefreshInterval()
            }
            // This must be the same or we're going to have problems
            // because the data comes back in an ordered array
            if (this.screenItems.length != data.length) {
              console.error(
                'Error getting tlm available',
                this.screenItems,
                this.actualScreenItems,
              )
            } else {
              for (let i = 0; i < this.actualScreenItems.length; i++) {
                if (this.actualScreenItems[i] === null) {
                  // Try to find the line in the screen definition for this item
                  const parts = this.screenItems[i].split('__')
                  const lines = this.currentDefinition.split('\n')
                  const itemLine =
                    lines.findIndex(
                      (line) =>
                        line.includes(parts[0]) &&
                        line.includes(parts[1]) &&
                        line.includes(parts[2]),
                    ) + 1 // +1 for 1-based line number
                  if (itemLine > 0) {
                    this.addError({
                      type: 'usage',
                      message: `Null for ${parts.join(' ')}! Does it exist?`,
                      line: lines[itemLine - 1], // 0-based line array
                      lineNumber: itemLine,
                    })
                  } else {
                    this.addError({
                      message: `Null for ${parts.join(' ')}! Does it exist?`,
                    })
                  }
                }
              }
            }
          })
          .catch((error) => {
            console.error('Error getting tlm available', error)
            if (this.sameScreenItems(requestedItems)) {
              this.actualScreenItems = [...this.screenItems]
              if (this.updater !== null) {
                this.updateRefreshInterval()
              }
            }
          })
        this.tlmAvailableTimeout = null
      }, 100)
    },
    // Widgets that stream their own data (the graphs) ask us to confirm their
    // items exist. Unlike screenItems these aren't polled, we just look them up
    // once so a typo shows up as a screen error instead of an empty series.
    checkItems: function ({ valueIds, line, lineNumber }) {
      if (!valueIds?.length) {
        return
      }
      // rerender() clears the errors and installs a different definition, so a
      // response that arrives after it would report the previous screen's line
      // text and number against the new screen
      const requestedKey = this.screenKey
      this.api
        .get_tlm_available(valueIds, {}, { 'Ignore-Errors': '403' })
        .then((available) => {
          if (this.screenKey !== requestedKey) {
            return
          }
          available.forEach((item, index) => {
            if (item !== null) {
              return
            }
            const parts = valueIds[index].split('__').slice(0, 3)
            this.addError({
              type: 'usage',
              message: `Null for ${parts.join(' ')}! Does it exist?`,
              line: line,
              lineNumber: lineNumber,
            })
          })
        })
        .catch((error) => {
          console.error('Error getting tlm available', error)
        })
    },
    addItem: function (valueId) {
      this.screenItems.push(valueId)
      // The value is reset below so a new widget starts its fade from scratch
      delete this.unchangedCounts[valueId]
      // If frozen and we have a saved value for this item, use it
      // Otherwise initialize to null
      if (this.frozen && this.frozenValues?.[valueId]) {
        this.screenValues[valueId] = this.frozenValues[valueId]
      } else {
        this.screenValues[valueId] = [null, null, 0]
      }
      this.debouncedUpdateTlmAvailable()
    },
    deleteItem: function (valueId) {
      let index = this.screenItems.indexOf(valueId)
      this.screenItems.splice(index, 1)
      this.debouncedUpdateTlmAvailable()
    },
    // Get current screen values for saving (used by notebooks)
    getScreenValues: function () {
      // Return a copy of the current screen values
      return JSON.parse(JSON.stringify(this.screenValues))
    },
  },
}
</script>

<style scoped>
.errors {
  padding-top: 0px;
  margin-top: 0px;
}

.v-textarea :deep(textarea) {
  padding: 5px;
  -webkit-mask-image: unset;
  mask-image: unset;
}
</style>

<style>
/* Unscoped styles for cursor on floated toolbars */
.floated-toolbar.v-toolbar,
.floated-toolbar .v-toolbar__content {
  cursor: grab !important;
}

.floated-toolbar.v-toolbar:active,
.floated-toolbar .v-toolbar__content:active {
  cursor: grabbing !important;
}

/* Ensure grab cursor on spacers and text */
.floated-toolbar .v-spacer,
.floated-toolbar span {
  cursor: grab !important;
}

/* Keep pointer cursor on buttons and their children */
.floated-toolbar .v-btn,
.floated-toolbar .v-btn *,
.floated-toolbar button,
.floated-toolbar button * {
  cursor: pointer !important;
}
</style>
