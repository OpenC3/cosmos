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
    <!-- Dialog for adding a new component to a tab -->
    <!-- width chosen to fit target-packet-item-chooser at full width -->
    <!-- scrollable keeps the Create button on screen as packets are added -->
    <v-dialog
      v-model="show"
      persistent
      scrollable
      width="1200"
      @keydown.esc="cancelAddComponent"
    >
      <v-card class="add-component-card">
        <v-toolbar height="24">
          <v-spacer />
          <span> {{ tab ? 'Edit Component' : 'Configure Component' }} </span>
          <v-spacer />
        </v-toolbar>
        <v-card-text>
          <v-container>
            <v-row class="align-center">
              <v-col>Select Component:</v-col>
              <v-col>
                <v-select
                  v-model="selectedComponent"
                  hide-details
                  density="compact"
                  variant="outlined"
                  :items="availableComponents"
                  :disabled="availableComponents.length < 2"
                  item-title="label"
                  item-value="value"
                  :item-props="componentProps"
                  return-object
                  data-test="select-component"
                />
              </v-col>
            </v-row>
            <v-row
              ><v-col>Add packets for this component to process.</v-col></v-row
            >
            <v-row>
              <v-col class="my-2">
                <v-radio-group
                  v-model="newPacketCmdOrTlm"
                  inline
                  hide-details
                  class="mt-0"
                >
                  <v-radio
                    label="Command"
                    value="cmd"
                    data-test="command-packet-radio"
                  />
                  <v-radio
                    label="Telemetry"
                    value="tlm"
                    data-test="telemetry-packet-radio"
                  />
                </v-radio-group>
              </v-col>
            </v-row>
            <v-row>
              <v-col>
                <target-packet-item-chooser
                  :button-text="chooseItem ? 'Add Item' : 'Add Packet'"
                  :mode="newPacketCmdOrTlm"
                  :choose-item="chooseItem"
                  :allow-all-array-index="arrayComponent"
                  @add-item="addValue"
                />
              </v-col>
            </v-row>
            <v-row>
              <v-col>
                <v-radio-group v-model="newPacketMode" inline hide-details>
                  <v-radio
                    label="Raw"
                    value="RAW"
                    :disabled="disableRadioOptions"
                    data-test="new-packet-raw-radio"
                  />
                  <v-radio
                    label="Decom"
                    value="DECOM"
                    :disabled="disableRadioOptions"
                    data-test="new-packet-decom-radio"
                  />
                </v-radio-group>
              </v-col>
              <v-col>
                <v-select
                  v-if="newPacketMode === 'DECOM'"
                  v-model="newPacketValueType"
                  hide-details
                  label="Value Type"
                  data-test="add-packet-value-type"
                  :items="valueTypes"
                />
              </v-col>
            </v-row>
            <v-row
              ><v-col>
                <v-data-table
                  v-model:items-per-page="itemsPerPage"
                  :headers="headers"
                  :items="packets"
                  :items-per-page-options="[10, 100]"
                  multi-sort
                  density="compact"
                >
                  <template #item.delete="{ item }">
                    <v-btn
                      icon="mdi-delete"
                      variant="text"
                      aria-label="Delete Item"
                      @click="deleteItem(item)"
                    />
                  </template>
                </v-data-table> </v-col
            ></v-row>
          </v-container>
        </v-card-text>
        <v-card-actions class="px-2">
          <v-spacer />
          <v-btn
            variant="outlined"
            data-test="cancel-component"
            @click="cancelAddComponent"
          >
            Cancel
          </v-btn>
          <v-btn
            variant="flat"
            data-test="add-component"
            :disabled="!valid"
            @click="addComponent"
          >
            {{ tab ? 'Save' : 'Create' }}
          </v-btn>
        </v-card-actions>
      </v-card>
    </v-dialog>
  </div>
</template>

<script>
import { TargetPacketItemChooser } from '@openc3/vue-common/components'

export default {
  components: {
    TargetPacketItemChooser,
  },
  props: {
    modelValue: Boolean,
    components: {
      type: Array,
      default: null,
    },
    // Existing DataViewer tab to edit, null when adding a new component
    tab: {
      type: Object,
      default: null,
    },
  },
  emits: ['add', 'cancel', 'update:modelValue'],
  data() {
    return {
      selectedComponent: this.initialComponent(),
      newPacket: null,
      newPacketCmdOrTlm: 'tlm',
      newPacketMode: 'RAW',
      valueTypes: ['CONVERTED', 'RAW', 'FORMATTED'],
      newPacketValueType: 'FORMATTED',
      chooseItem: false,
      disableRadioOptions: false,
      headers: [
        { title: 'Cmd/Tlm', value: 'cmdOrTlm' },
        { title: 'Target', value: 'targetName' },
        { title: 'Packet', value: 'packetName' },
        { title: 'Item', value: 'itemName' },
        { title: 'Mode', value: 'mode' },
        { title: 'ValueType', value: 'valueType' },
        { title: 'Delete', value: 'delete' },
      ],
      itemsPerPage: 20,
      // Copy so Cancel leaves the tab untouched
      packets: this.tab
        ? this.tab.packets.map((packet) => ({ ...packet }))
        : [],
    }
  },
  computed: {
    valid: function () {
      if (this.selectedComponent === null || this.packets.length === 0) {
        return false
      } else {
        return true
      }
    },
    show: {
      get() {
        return this.modelValue
      },
      set(value) {
        this.$emit('update:modelValue', value)
      },
    },
    arrayComponent: function () {
      return this.selectedComponent.array
    },
    // Packets and items aren't interchangeable so while an edited tab still
    // has some, only offer components that take the same input. Once the list
    // is emptied any component can be chosen.
    availableComponents: function () {
      if (!this.tab || this.packets.length === 0) return this.components
      return this.components.filter((component) =>
        this.sameInput(component, this.selectedComponent),
      )
    },
  },
  watch: {
    newPacketCmdOrTlm: {
      immediate: true,
      handler: function () {
        this.newPacket = null
      },
    },
    selectedComponent: {
      immediate: true,
      handler: function (newVal, oldVal) {
        // Switching between a packet and an item component clears the list
        if (oldVal && !this.sameInput(oldVal, newVal)) {
          this.packets = []
        }
        if (this.selectedComponent.items) {
          this.chooseItem = true
          this.newPacketMode = 'DECOM'
          this.disableRadioOptions = true
        } else {
          this.chooseItem = false
          this.newPacketMode = 'RAW'
          this.disableRadioOptions = false
        }
      },
    },
  },
  methods: {
    // Show the description under the name, two lines fits the longest
    componentProps: function (component) {
      return { subtitle: component.description, lines: 'two' }
    },
    // Whether two components or tabs take the same input (packets or items)
    sameInput: function (a, b) {
      return !!a.items === !!b.items
    },
    initialComponent: function () {
      if (!this.tab) return this.components[0]
      const available = this.components.filter((component) =>
        this.sameInput(component, this.tab),
      )
      // DataViewer stores user widgets (DATAVIEWERXXX) as XxxWidget
      const found = available.find(
        (component) =>
          component.value === this.tab.component ||
          `${component.value}WIDGET` === this.tab.component.toUpperCase(),
      )
      // The component may be a user widget that was since uninstalled
      return found || available[0]
    },
    addValue: function (event) {
      let type = this.newPacketValueType
      if (this.newPacketMode === 'RAW') {
        type = 'N/A'
      }
      this.packets.push({
        cmdOrTlm: this.newPacketCmdOrTlm.toUpperCase(),
        targetName: event.targetName,
        packetName: event.packetName,
        itemName: event.itemName,
        mode: this.newPacketMode,
        valueType: type,
      })
    },
    addComponent: function (event) {
      this.$emit('add', {
        packets: this.packets,
        component: this.selectedComponent,
        mode: this.newPacketMode,
        valueType: this.newPacketValueType,
      })
    },
    deleteItem: function (item) {
      let index = this.packets.indexOf(item)
      this.packets.splice(index, 1)
    },
    cancelAddComponent: function () {
      this.$emit('cancel', {})
    },
  },
}
</script>

<style scoped>
/* tool-base sets overflow: initial on every v-card
   (openc3-tool-base/src/assets/stylesheets/layout/_overrides.scss), which
   stops the card shrinking to fit the scrollable dialog. Without this the
   card grows past the window and the card text never scrolls. */
.add-component-card {
  min-height: 0;
}
</style>
