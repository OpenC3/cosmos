<!--
# Copyright 2026 OpenC3, Inc.
# All Rights Reserved.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
# See LICENSE.md for more details.

# This file may also be used under the terms of a commercial license
# if purchased from OpenC3, Inc.
-->

<template>
  <!-- Edit Item dialog -->
  <v-dialog
    v-model="show"
    persistent
    max-width="700"
    @keydown.esc="$emit('cancel')"
  >
    <v-toolbar height="24">
      <v-spacer />
      <span> Edit Graph </span>
      <v-spacer />
    </v-toolbar>
    <v-card class="pa-3">
      <v-tabs v-model="tab" class="ml-3">
        <v-tab value="0"> Settings </v-tab>
        <v-tab value="1"> Scale / Lines </v-tab>
        <v-tab value="2"> Items </v-tab>
      </v-tabs>
      <v-tabs-window v-model="tab">
        <v-tabs-window-item value="0" eager>
          <div class="edit-box">
            <v-row>
              <v-col>
                <v-card-text class="pa-0">
                  <v-text-field
                    v-model="graph.title"
                    class="pb-2"
                    label="Title"
                    hide-details
                  />
                </v-card-text>
              </v-col>
              <v-col>
                <v-select
                  v-model="graph.legendPosition"
                  label="Legend Position"
                  hide-details
                  :items="legendPositions"
                  style="max-width: 280px"
                />
              </v-col>
            </v-row>
          </div>
          <div class="edit-box">
            <v-card-text class="pa-0">
              Graph by the time the packet was created or the time COSMOS
              received it. Applies to the start / end times and the time axis.
            </v-card-text>
            <v-radio-group
              v-model="graph.timeType"
              inline
              hide-details
              class="mb-2"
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
            <v-card-text class="pa-0 d-flex align-center">
              <span>
                Select a start date/time for the graph. Leave blank to start at
                current time.
              </span>
              <v-spacer />
              <v-btn
                size="small"
                variant="outlined"
                class="mr-2"
                data-test="edit-graph-last-hour"
                @click="setLastHour"
              >
                Last Hour
              </v-btn>
              <v-btn
                size="small"
                variant="outlined"
                data-test="edit-graph-clear-start"
                @click="clearStart"
              >
                Clear
              </v-btn>
            </v-card-text>
            <v-row>
              <v-col>
                <v-text-field
                  v-model="startDate"
                  label="Start Date"
                  :name="`date${Date.now()}`"
                  :rules="[rules.date]"
                  :error-messages="startDateError"
                  type="date"
                />
              </v-col>
              <v-col>
                <OpenC3TimePicker
                  v-model="startTime"
                  label="Start Time"
                  :rules="[rules.time]"
                  :error-messages="startTimeError"
                />
              </v-col>
            </v-row>
            <v-card-text class="pa-0 d-flex align-center">
              <span>
                Select a end date/time for the graph. Leave blank for continuous
                real-time graphing.
              </span>
              <v-spacer />
              <v-btn
                size="small"
                variant="outlined"
                data-test="edit-graph-clear-end"
                @click="clearEnd"
              >
                Clear
              </v-btn>
            </v-card-text>
            <v-row>
              <v-col>
                <v-text-field
                  v-model="endDate"
                  label="End Date"
                  :name="`date${Date.now()}`"
                  :rules="[rules.date]"
                  :error-messages="endDateError"
                  type="date"
                />
              </v-col>
              <v-col>
                <OpenC3TimePicker
                  v-model="endTime"
                  label="End Time"
                  :rules="[rules.time]"
                  :error-messages="endTimeError"
                />
              </v-col>
            </v-row>
          </div>
        </v-tabs-window-item>
        <v-tabs-window-item value="1" eager>
          <div class="edit-box">
            <v-card-text class="pa-0">
              Set a min or max Y value to override automatic scaling
            </v-card-text>
            <v-row density="compact">
              <v-col class="px-2">
                <v-number-input
                  v-model="graph.graphMinY"
                  control-variant="stacked"
                  hide-details
                  label="Min Y Axis (Optional)"
                />
              </v-col>
              <v-col class="px-2">
                <v-number-input
                  v-model="graph.graphMaxY"
                  control-variant="stacked"
                  hide-details
                  label="Max Y Axis (Optional)"
                />
              </v-col>
            </v-row>
          </div>
          <div class="edit-box">
            <v-card-text class="pa-0"> Draw style for data series </v-card-text>
            <v-select
              v-model="selectedDrawStyle"
              label="Draw Style"
              hide-details
              :items="drawStyles"
              item-title="title"
              item-value="value"
              style="max-width: 280px"
              data-test="draw-style-select"
            />
          </div>
          <div class="edit-box">
            <v-list density="compact" class="horizontal-lines">
              <v-list-item>
                <span style="padding-top: 5px">
                  Add horizontal lines to the graph
                </span>
                <v-spacer />
                <v-btn @click="addLine()"> New Line </v-btn>
              </v-list-item>
              <v-list-item
                v-for="(item, i) in graph.lines"
                :key="i"
                :value="item"
                color="primary"
              >
                <v-row>
                  <v-col>
                    <v-text-field v-model="item.yValue" label="Y Value" />
                  </v-col>
                  <v-col>
                    <v-select
                      v-model="item.color"
                      label="Color"
                      hide-details
                      :items="colors"
                    />
                  </v-col>
                  <v-col>
                    <v-btn
                      style="padding: 30px"
                      icon="mdi-delete"
                      variant="text"
                      aria-label="Remove Line"
                      @click="removeLine(item)"
                    />
                  </v-col>
                </v-row>
              </v-list-item>
            </v-list>
          </div>
          <div class="edit-box">
            <v-card-text class="pa-0 text-medium-emphasis">
              Choose a different item to use for the graph's X axis to create an
              X-Y plot. If unchecked, the graph will use the packet's
              PACKET_TIMESECONDS item if it exists, otherwise it will use
              RECEIVED_TIMESECONDS.
            </v-card-text>
            <v-checkbox
              v-model="customXAxisEnabled"
              :disabled="!xAxisItemPacket"
              label="Custom X axis item"
              density="compact"
              hide-details
              data-test="custom-x-axis-checkbox"
              @update:model-value="customXAxisToggled"
            />
            <v-card-text
              v-if="!xAxisItemPacket"
              class="pa-0 text-medium-emphasis"
            >
              All items on the graph must be in the same packet to enable this
              feature.
            </v-card-text>
            <target-packet-item-chooser
              v-if="customXAxisEnabled && xAxisItemPacket"
              :initial-target-name="xAxisItemPacket.targetName"
              :initial-packet-name="xAxisItemPacket.packetName"
              :initial-item-name="initialXAxisItem"
              choose-item
              lock-target
              lock-packet
              button-text="Set"
              @on-set="xAxisItemChanged"
              @add-item="xAxisItemSelected"
            />
          </div>
          <div v-if="!xAxisIsTime" class="edit-box">
            <v-card-text class="pa-0">
              Set a min or max X value to override automatic scaling
            </v-card-text>
            <v-row density="compact">
              <v-col class="px-2">
                <v-number-input
                  v-model="graph.graphMinX"
                  control-variant="stacked"
                  hide-details
                  label="Min X Axis (Optional)"
                />
              </v-col>
              <v-col class="px-2">
                <v-number-input
                  v-model="graph.graphMaxX"
                  control-variant="stacked"
                  hide-details
                  label="Max X Axis (Optional)"
                />
              </v-col>
            </v-row>
          </div>
        </v-tabs-window-item>
        <v-tabs-window-item value="2" eager>
          <v-data-table
            item-key="itemId"
            class="elevation-1 my-2"
            data-test="edit-graph-items"
            :headers="itemHeaders"
            :items="editItems"
            :items-per-page="5"
            :footer-props="{
              'items-per-page-options': [5],
            }"
          >
            <template #item.actions="{ item }">
              <v-btn
                icon="mdi-delete"
                variant="text"
                aria-label="Remove Item"
                @click="$emit('remove', item)"
              />
            </template>
            <template #no-data>
              <span> Currently no items on this graph </span>
            </template>
          </v-data-table>
        </v-tabs-window-item>
      </v-tabs-window>
      <v-card-actions class="px-2">
        <v-spacer />
        <v-btn variant="outlined" @click="$emit('cancel')"> Cancel </v-btn>
        <v-btn variant="flat" :disabled="isInvalid" @click="closeOk">
          Ok
        </v-btn>
      </v-card-actions>
    </v-card>
  </v-dialog>
</template>

<script>
import { TimeFilters } from '@/util'
import OpenC3TimePicker from './OpenC3TimePicker.vue'
import TargetPacketItemChooser from './TargetPacketItemChooser.vue'
import { isValid, parse, toDate } from 'date-fns'
export default {
  components: {
    OpenC3TimePicker,
    TargetPacketItemChooser,
  },
  mixins: [TimeFilters],
  props: {
    modelValue: Boolean, // modelValue is the default prop when using v-model
    title: {
      type: String,
      required: true,
    },
    legendPosition: {
      type: String,
      required: true,
    },
    items: {
      type: Array,
      required: true,
    },
    graphMinY: {
      type: Number,
      required: true,
    },
    graphMaxY: {
      type: Number,
      required: true,
    },
    lines: {
      type: Array,
      required: true,
    },
    colors: {
      type: Array,
      required: true,
    },
    startDateTime: {
      type: Number,
      default: null,
    },
    endDateTime: {
      type: Number,
      default: null,
    },
    timeType: {
      type: String,
      default: 'PACKET',
    },
    timeZone: {
      type: String,
      required: true,
    },
    xAxisItemPacket: {
      type: Object,
      default: undefined,
    },
    xAxisItem: {
      type: String,
      default: '__time',
    },
    xAxisIsTime: {
      type: Boolean,
      default: true,
    },
    drawStyle: {
      type: String,
      default: 'lines',
    },
    graphMinX: {
      type: Number,
      default: null,
    },
    graphMaxX: {
      type: Number,
      default: null,
    },
  },
  emits: ['cancel', 'ok', 'remove', 'update:modelValue', 'update:xAxisItem'],
  data: function () {
    return {
      tab: 0,
      graph: {},
      customXAxisEnabled: false,
      selectedXAxisItem: null,
      selectedDrawStyle: 'lines',
      pendingXAxisSelection: null,
      legendPositions: ['top', 'bottom', 'left', 'right'],
      drawStyles: [
        { title: 'Lines', value: 'lines' },
        { title: 'Points', value: 'points' },
      ],
      startDate: null,
      startTime: null,
      endDate: null,
      endTime: null,
      lineHeaders: [
        { title: 'Y Value', value: 'yValue' },
        { title: 'Color', value: 'color' },
        { title: 'Actions', value: 'actions', sortable: false },
      ],
      itemHeaders: [
        { title: 'Target Name', value: 'targetName' },
        { title: 'Packet Name', value: 'packetName' },
        { title: 'Item Name', value: 'itemName' },
        { title: 'Actions', value: 'actions', sortable: false },
      ],
    }
  },
  computed: {
    rules() {
      return {
        date: (value) => {
          if (!value) return true
          try {
            return (
              isValid(parse(value, 'yyyy-MM-dd', new Date())) ||
              'Invalid date (YYYY-MM-DD)'
            )
          } catch (e) {
            return 'Invalid date (YYYY-MM-DD)'
          }
        },
        time: (value) => {
          if (!value) return true
          try {
            return (
              isValid(parse(value, 'HH:mm:ss', new Date())) ||
              'Invalid time (HH:MM:SS)'
            )
          } catch (e) {
            return 'Invalid time (HH:MM:SS)'
          }
        },
      }
    },
    startDateError() {
      return this.startTime && !this.startDate ? ['Start Date required'] : []
    },
    startTimeError() {
      return this.startDate && !this.startTime ? ['Start Time required'] : []
    },
    endDateError() {
      return this.endTime && !this.endDate ? ['End Date required'] : []
    },
    endTimeError() {
      return this.endDate && !this.endTime ? ['End Time required'] : []
    },
    isInvalid() {
      return (
        !!this.startDate !== !!this.startTime ||
        !!this.endDate !== !!this.endTime
      )
    },
    show: {
      get() {
        return this.modelValue
      },
      set(value) {
        this.$emit('update:modelValue', value) // update is the default event when using v-model
      },
    },
    editItems: function () {
      if (!this.items) return []
      let itemId = 0
      return this.items.map((item) => {
        itemId += 1
        return { ...item, itemId }
      })
    },
    initialXAxisItem: function () {
      // Just for TargetPacketItemChooser
      if (this.xAxisItem === '__time') {
        return
      }
      return this.xAxisItem.split('__').at(4)
    },
  },
  created() {
    this.graph = {
      title: this.title,
      legendPosition: this.legendPosition,
      items: this.items,
      graphMinY: this.graphMinY,
      graphMaxY: this.graphMaxY,
      graphMinX: this.graphMinX,
      graphMaxX: this.graphMaxX,
      drawStyle: this.drawStyle,
      lines: [...this.lines],
      timeType: this.timeType,
    }
    this.selectedDrawStyle = this.drawStyle
    this.customXAxisEnabled = this.xAxisItem && this.xAxisItem !== '__time'
    this.selectedXAxisItem = this.xAxisItem
    // Set the date and time if they pass a dateTime or set a default
    // Start needs a default because if the timeZone is UTC the time will still be local time
    if (this.startDateTime) {
      // Use the passed dateTime as is
      let date = toDate(this.startDateTime / 1000000)
      this.startDate = this.formatDate(date, this.timeZone)
      this.startTime = this.formatTimeHMS(date, this.timeZone)
    }
    // Only set end date / time if it is explicitly passed
    if (this.endDateTime) {
      let date = toDate(this.endDateTime / 1000000)
      this.endDate = this.formatDate(date, this.timeZone)
      this.endTime = this.formatTimeHMS(date, this.timeZone)
    }
  },
  methods: {
    closeOk() {
      if (!!this.startDate !== !!this.startTime) {
        this.tab = 0
        return
      }
      if (!!this.endDate !== !!this.endTime) {
        this.tab = 0
        return
      }
      if (this.startDate && this.startTime) {
        this.graph.startDateTime = this.startDate + ' ' + this.startTime
      } else {
        this.graph.startDateTime = null
      }
      if (this.endDate && this.endTime) {
        this.graph.endDateTime = this.endDate + ' ' + this.endTime
      } else {
        this.graph.endDateTime = null
      }
      this.graph.drawStyle = this.selectedDrawStyle
      this.$emit('ok', this.graph)
    },
    setLastHour() {
      const date = new Date(Date.now() - 3600000)
      this.startDate = this.formatDate(date, this.timeZone)
      this.startTime = this.formatTimeHMS(date, this.timeZone)
    },
    clearStart() {
      this.startDate = null
      this.startTime = null
    },
    clearEnd() {
      this.endDate = null
      this.endTime = null
    },
    addLine() {
      this.graph.lines.push({ yValue: 0, color: 'white' })
    },
    removeLine(dline) {
      let i = this.graph.lines.indexOf(dline)
      this.graph.lines.splice(i, 1)
    },

    customXAxisToggled(enabled) {
      if (!enabled) {
        this.selectedXAxisItem = '__time'
        this.$emit('update:xAxisItem', '__time')
      }
    },
    xAxisItemChanged(selection) {
      this.pendingXAxisSelection = selection
    },
    xAxisItemSelected(selection) {
      if (selection.targetName && selection.packetName && selection.itemName) {
        const xAxisItemKey = `DECOM__TLM__${selection.targetName}__${selection.packetName}__${selection.itemName}__CONVERTED`
        this.selectedXAxisItem = xAxisItemKey
        this.$emit('update:xAxisItem', xAxisItemKey)
      }
    },
  },
}
</script>

<style>
.edit-box {
  color: hsla(0, 0%, 100%, 0.7);
  background-color: var(--color-background-surface-default);
  padding: 10px;
  margin-top: 10px;
}

/* For the Y Axis item editor within the Edit Dialog */
.v-small-dialog__content {
  background-color: var(--color-background-surface-selected);
  padding: 5px 5px;
}

.horizontal-lines {
  background-color: var(--color-background-surface-default);
}
</style>
