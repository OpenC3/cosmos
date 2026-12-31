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

# A portion of this file was funded by Blue Origin Enterprises, L.P.
# See https://github.com/OpenC3/cosmos/pull/1957
-->

<template>
  <div class="pt-4 pb-4">
    <v-row class="align-center" :no-gutters="!vertical">
      <v-col :cols="colSize" class="tpic-select pr-4" data-test="select-target">
        <v-autocomplete
          ref="targetAutocomplete"
          v-model="selectedTargetName"
          label="Select Target"
          hide-details
          auto-select-first
          density="compact"
          variant="outlined"
          :disabled="autocompleteDisabled || lockTarget"
          :items="rankedTargetNames"
          item-title="label"
          item-value="value"
          :custom-filter="tokenizedFilter"
          :filter-keys="filterKeys"
          @update:search="onSearch('targetAutocomplete', 'target', $event)"
          @update:model-value="targetNameChanged"
          @focus="resetSearchAndFocus('targetAutocomplete', 'target')"
        />
      </v-col>
      <v-col :cols="colSize" class="tpic-select pr-4" data-test="select-packet">
        <component
          :is="globEnabled ? 'v-combobox' : 'v-autocomplete'"
          ref="packetAutocomplete"
          v-model="selectedPacketName"
          label="Select Packet"
          hide-details
          auto-select-first
          density="compact"
          variant="outlined"
          :disabled="packetsDisabled || autocompleteDisabled || lockPacket"
          :items="rankedPacketNames"
          item-title="label"
          item-value="value"
          :custom-filter="tokenizedFilter"
          :filter-keys="filterKeys"
          @update:search="onSearch('packetAutocomplete', 'packet', $event)"
          @update:model-value="packetNameChanged"
          @update:focused="packetFocusChanged"
          @focus="resetSearchAndFocus('packetAutocomplete', 'packet')"
        />
      </v-col>
      <v-col
        v-if="mode === 'cmd' && showQueueSelect"
        :cols="colSize"
        class="tpic-select pr-4"
        data-test="select-queue"
      >
        <v-autocomplete
          ref="queueAutocomplete"
          v-model="selectedQueueName"
          label="Select Queue"
          hide-details
          auto-select-first
          density="compact"
          variant="outlined"
          :disabled="autocompleteDisabled || queueNames.length === 1"
          :items="rankedQueueNames"
          item-title="label"
          item-value="value"
          :custom-filter="tokenizedFilter"
          :filter-keys="filterKeys"
          @update:search="onSearch('queueAutocomplete', 'queue', $event)"
          @update:model-value="queueNameChanged"
          @focus="resetSearchAndFocus('queueAutocomplete', 'queue')"
        />
      </v-col>
      <v-col
        v-if="chooseItem"
        :cols="colSize"
        class="tpic-select pr-4"
        data-test="select-item"
      >
        <component
          :is="globEnabled ? 'v-combobox' : 'v-autocomplete'"
          ref="itemAutocomplete"
          v-model="selectedItemName"
          label="Select Item"
          hide-details
          auto-select-first
          density="compact"
          variant="outlined"
          :disabled="itemsDisabled || autocompleteDisabled"
          :items="rankedItemNames"
          item-title="label"
          item-value="value"
          :custom-filter="tokenizedFilter"
          :filter-keys="filterKeys"
          @update:search="onSearch('itemAutocomplete', 'item', $event)"
          @update:model-value="itemNameChanged($event)"
          @update:focused="itemFocusChanged"
          @focus="resetSearchAndFocus('itemAutocomplete', 'item')"
        />
      </v-col>
      <!-- min-width: 105px is enough to display a 2 digit index -->
      <v-col
        v-if="chooseItem && itemIsArray"
        cols="1"
        class="tpic-select pr-4"
        data-test="array-index"
        style="min-width: 105px"
      >
        <v-combobox
          ref="indexCombobox"
          v-model="selectedArrayIndex"
          label="Index"
          hide-details
          auto-select-first
          density="compact"
          variant="outlined"
          :disabled="itemsDisabled || autocompleteDisabled"
          :items="arrayIndexes"
          item-title="label"
          item-value="value"
          @update:model-value="indexChanged($event)"
          @focus="selectOnFocus('indexCombobox')"
        />
      </v-col>
      <v-col v-if="buttonText" :cols="colSize" style="max-width: 140px">
        <v-tooltip
          :disabled="!disableButtonText"
          :open-delay="600"
          location="top"
        >
          <template #activator="{ props }">
            <div v-bind="props" class="d-inline-block">
              <v-btn
                :disabled="buttonDisabled"
                color="primary"
                data-test="select-send"
                @click="buttonPressed"
              >
                {{ actualButtonText }}
              </v-btn>
            </div>
          </template>
          <span>{{ disableButtonText }}</span>
        </v-tooltip>
      </v-col>
    </v-row>
    <v-row v-if="selectTypes" class="pt-6 align-center" no-gutters>
      <v-col :cols="colSize" class="tpic-select pr-4" data-test="data-type">
        <v-autocomplete
          ref="valueTypeAutocomplete"
          v-model="selectedValueType"
          label="Value Type"
          hide-details
          auto-select-first
          density="compact"
          variant="outlined"
          :items="valueTypes"
          @focus="selectOnFocus('valueTypeAutocomplete')"
        />
      </v-col>
      <v-col :cols="colSize" class="tpic-select pr-4" data-test="reduced">
        <v-autocomplete
          ref="reducedAutocomplete"
          v-model="selectedReduced"
          label="Reduced"
          hide-details
          auto-select-first
          density="compact"
          variant="outlined"
          :items="reductionModes"
          @focus="selectOnFocus('reducedAutocomplete')"
        />
      </v-col>
      <v-col :cols="colSize" class="tpic-select pr-4" data-test="reduced-type">
        <v-autocomplete
          ref="reducedTypeAutocomplete"
          v-model="selectedReducedType"
          label="Reduced Type"
          hide-details
          auto-select-first
          density="compact"
          variant="outlined"
          :disabled="selectedReduced === 'DECOM'"
          :items="reducedTypes"
          @focus="selectOnFocus('reducedTypeAutocomplete')"
        />
      </v-col>
      <v-col :cols="colSize" style="max-width: 140px"> </v-col>
    </v-row>
    <v-row no-gutters class="pt-3 px-3 align-center">
      <v-col :cols="colSize">
        <div>Description: {{ description }}</div>
        <div
          v-if="isHazardous && showHazardous"
          class="openc3-yellow font-weight-bold mt-2"
          data-test="hazardous-description"
        >
          <v-icon class="mr-1">mdi-alert</v-icon>
          <!-- The HAZARDOUS keyword description is optional -->
          <template v-if="hazardousDescription">
            Hazardous: {{ hazardousDescription }}
          </template>
          <template v-else> Hazardous </template>
        </div>
      </v-col>
    </v-row>
  </div>
</template>

<script>
import { Api, OpenC3Api } from '@openc3/js-common/services'
import { tokenizedFilter, tokenizedSort } from '@openc3/js-common/utils'

export default {
  props: {
    allowAll: {
      type: Boolean,
      default: false,
    },
    allowAllTargets: {
      type: Boolean,
      default: false,
    },
    allowAllArrayIndex: {
      type: Boolean,
      default: false,
    },
    buttonText: {
      type: String,
      default: null,
    },
    chooseItem: {
      type: Boolean,
      default: false,
    },
    disabled: {
      type: Boolean,
      default: false,
    },
    disableButtonText: {
      type: String,
      default: null,
    },
    initialTargetName: {
      type: String,
      default: '',
    },
    initialPacketName: {
      type: String,
      default: '',
    },
    initialItemName: {
      type: String,
      default: '',
    },
    selectTypes: {
      type: Boolean,
      default: false,
    },
    showLatest: {
      type: Boolean,
      default: false,
    },
    mode: {
      type: String,
      default: 'tlm',
      // TODO: add validators throughout
      validator: (propValue) => {
        return ['cmd', 'tlm'].includes(propValue)
      },
    },
    unknown: {
      type: Boolean,
      default: false,
    },
    vertical: {
      type: Boolean,
      default: false,
    },
    hidden: {
      type: Boolean,
      default: false,
    },
    lockTarget: {
      type: Boolean,
      default: false,
    },
    lockPacket: {
      type: Boolean,
      default: false,
    },
    showQueueSelect: {
      type: Boolean,
      default: true,
    },
    // Show the hazardous warning below the description. Command Sender
    // marks hazardous commands itself, without moving the parameters.
    showHazardous: {
      type: Boolean,
      default: true,
    },
    parameterHazardous: {
      type: Boolean,
      default: false,
    },
    allowGlob: {
      type: Boolean,
      default: false,
    },
  },
  emits: ['on-set', 'addItem'],
  data() {
    return {
      targetNames: [],
      selectedTargetName: this.initialTargetName?.toUpperCase(),
      packetNames: [],
      selectedPacketName: this.initialPacketName?.toUpperCase(),
      queueNames: [{ label: 'None', value: null }],
      selectedQueueName: null,
      itemNames: [],
      selectedItemName: this.initialItemName?.toUpperCase(),
      valueTypes: ['CONVERTED', 'RAW'],
      selectedValueType: 'CONVERTED',
      reductionModes: [
        // Map NONE to DECOM for clarity
        { title: 'NONE', value: 'DECOM' },
        { title: 'REDUCED_MINUTE', value: 'REDUCED_MINUTE' },
        { title: 'REDUCED_HOUR', value: 'REDUCED_HOUR' },
        { title: 'REDUCED_DAY', value: 'REDUCED_DAY' },
      ],
      selectedArrayIndex: null,
      selectedReduced: 'DECOM',
      reducedTypes: ['MIN', 'MAX', 'AVG', 'STDDEV'],
      selectedReducedType: 'AVG',
      description: '',
      hazardous: false,
      hazardousDescription: '',
      internalDisabled: false,
      packetsDisabled: false,
      // Incremented by every updatePackets, see there
      packetsRequest: 0,
      queuesReady: null,
      itemsDisabled: false,
      api: null,
      // Restrict the dropdown search to the displayed name. Without this
      // Vuetify filters over every key of its internal item, including the
      // literal type of "item", so searching "ite" matches everything.
      // Note this is 'title' rather than 'label' because Vuetify has already
      // mapped item-title="label" onto its own title key by then.
      filterKeys: ['title'],
      // What the user has typed into each dropdown, tracked so the lists can
      // be ranked by how well they match
      searches: {
        target: '',
        packet: '',
        queue: '',
        item: '',
      },
      ALL: {
        label: '[ ALL ]',
        value: 'ALL',
        description: 'ALL',
      }, // Constant to indicate all packets or items
      UNKNOWN: {
        label: '[ UNKNOWN ]',
        value: 'UNKNOWN',
        description: 'UNKNOWN',
      },
      LATEST: {
        label: '[ LATEST ]',
        value: 'LATEST',
        description: 'Latest values from all packets',
      }, // Constant to indicate latest values from all packets
    }
  },
  computed: {
    actualButtonText: function () {
      if (this.selectedPacketName === 'ALL') {
        return 'Add Target'
      }
      if (this.selectedItemName === 'ALL') {
        return 'Add Packet'
      }
      return this.buttonText
    },
    autocompleteDisabled: function () {
      return this.disabled || this.internalDisabled
    },
    buttonDisabled: function () {
      return (
        this.disabled ||
        !!this.disableButtonText ||
        this.internalDisabled ||
        this.selectedTargetName === null ||
        this.selectedPacketName === null ||
        this.selectedItemNameWIndex === null
      )
    },
    colSize: function () {
      return this.vertical ? 12 : false
    },
    selectedItemNameWIndex: function () {
      if (
        this.itemIsArray &&
        this.selectedArrayIndex !== null &&
        this.selectedArrayIndex !== this.ALL.label
      ) {
        return `${this.selectedItemName}[${this.selectedArrayIndex}]`
      } else {
        return this.selectedItemName
      }
    },
    // Ranked copies of the lists for display only. Everything else keeps
    // working off the unranked source arrays, so lookups and the "first
    // packet" defaults are unaffected.
    rankedTargetNames: function () {
      return tokenizedSort(this.targetNames, this.searches.target, 'label')
    },
    rankedPacketNames: function () {
      return tokenizedSort(this.packetNames, this.searches.packet, 'label')
    },
    rankedQueueNames: function () {
      return tokenizedSort(this.queueNames, this.searches.queue, 'label')
    },
    rankedItemNames: function () {
      return tokenizedSort(this.itemNames, this.searches.item, 'label')
    },
    includeLatestPacketInDropdown: function () {
      return this.showLatest && this.mode === 'tlm' // because LATEST cmd doesn't have much use and thus isn't currently implemented
    },
    arrayIndexes: function () {
      let i = this.itemNames.findIndex(
        (item) => item.value === this.selectedItemName,
      )
      let indexes = [...new Array(this.itemNames[i].array).keys()]
      if (this.allowAll || this.allowAllArrayIndex) {
        indexes.unshift(this.ALL.label)
      }
      return indexes
    },
    itemIsArray: function () {
      let i = this.itemNames.findIndex(
        (item) => item.value === this.selectedItemName,
      )
      return (
        i !== -1 &&
        this.itemNames[i].array !== undefined &&
        !Number.isNaN(this.itemNames[i].array)
      )
    },
    isHazardous: function () {
      return this.hazardous || this.parameterHazardous
    },
    // Glob mode is only safe for telemetry — command packets carry hazardous
    // metadata that requires the per-packet API call in updatePacketDetails.
    globEnabled: function () {
      return this.allowGlob && this.mode === 'tlm'
    },
  },
  watch: {
    initialTargetName: function (val) {
      // These three "initial" watchers are here in case the parent component doesn't figure out its initial values
      // until after this component has already been created. All this logic incl. the "on-set" events could be
      // simplified with a refactor to use named v-models, but that's probably a significant breaking change.
      if (val) {
        this.selectedTargetName = val.toUpperCase()
      }
    },
    initialPacketName: function (val) {
      if (val) {
        this.selectedPacketName = val.toUpperCase()
      }
    },
    initialItemName: function (val) {
      if (val) {
        this.selectedItemName = val.toUpperCase()
      }
    },
    globEnabled: function (newVal) {
      if (!newVal) {
        // Clear any glob values when wildcards are disabled
        const globPattern = /[*?]|\[(?!\d+\])/
        if (
          typeof this.selectedPacketName === 'string' &&
          globPattern.test(this.selectedPacketName)
        ) {
          this.selectedPacketName = null
          this.selectedItemName = null
        }
        if (
          typeof this.selectedItemName === 'string' &&
          globPattern.test(this.selectedItemName)
        ) {
          this.selectedItemName = null
        }
      }
    },
    mode: function (newVal, oldVal) {
      this.selectedPacketName = null
      this.selectedItemName = null
      // This also updates packets and items as needed
      this.targetNameChanged(this.selectedTargetName)
    },
    chooseItem: function (newVal, oldVal) {
      if (newVal) {
        this.updateItems()
      } else {
        this.itemNames = []
      }
    },
    itemIsArray: function (val) {
      if (val) {
        this.selectedArrayIndex ||= 0
      } else {
        this.selectedArrayIndex = null
      }
    },
  },
  created() {
    this.internalDisabled = true
    this.api = new OpenC3Api()

    // Fetch queues if in command mode
    // Resolves true once the queue list has loaded, false if it couldn't be
    // loaded, so setSelection's caller can check a queue against it
    this.queuesReady = Promise.resolve(true)
    if (this.mode === 'cmd') {
      this.queuesReady = Api.get('/openc3-api/queues')
        .then((response) => {
          this.queueNames = [{ label: 'None', value: null }]
          if (response.data && Array.isArray(response.data)) {
            response.data.forEach((queue) => {
              this.queueNames.push({ label: queue.name, value: queue.name })
            })
          }
          return true
        })
        .catch((error) => {
          console.error('Error fetching queues:', error)
          // Keep default "None" option even if fetch fails
          return false
        })
    }

    this.api
      .get_target_names()
      .then((result) => {
        this.targetNames = result.flatMap((target) => {
          // Ignore the UNKNOWN target as it doesn't make sense to select this
          if (target == 'UNKNOWN') {
            return []
          }
          return { label: target, value: target }
        })
        // TODO: This is a nice enhancement but results in logs of API calls for many targets
        // See if we can reduce this to a single API call
        // Filter out any targets without packets
        // for (let i = this.targetNames.length - 1; i >= 0; i--) {
        //   const cmd =
        //     this.mode === 'tlm' ? 'get_all_tlm_names' : 'get_all_cmd_names'
        //   await this.api[cmd](this.targetNames[i].value).then((names) => {
        //     if (names.length === 0) {
        //       this.targetNames.splice(i, 1)
        //     }
        //   })
        // }
        if (this.allowAllTargets) {
          this.targetNames.unshift(this.ALL)
        }
        // If the initial target name is not set, default to the first target
        // which also updates packets and items as needed
        if (this.selectedTargetName) {
          // Selected target name was set but we still have to update packets
          this.updatePackets()
        } else if (this.targetNames.length === 0) {
          // No targets to select so re-enable and let the user see empty lists
          this.internalDisabled = false
        } else {
          this.selectedTargetName = this.targetNames[0].value
          this.targetNameChanged(this.selectedTargetName)
        }
        if (this.unknown) {
          this.targetNames.push(this.UNKNOWN)
        }
      })
      .catch(() => {
        // Re-enable the dropdowns so we're not stuck disabled forever
        this.internalDisabled = false
      })
  },
  methods: {
    tokenizedFilter,
    // A v-combobox (glob mode) keeps its model in sync with the text as you
    // type and commits whatever is left when it loses focus. With tokenized
    // search that text can be a multi word query like "heal stat", which is
    // never a valid name, so throw it away instead of selecting it - but only
    // once focus is gone, because while typing that same text is a half
    // finished query. Names are only rejected when they're unknown, so a
    // quoted name that really does contain a space still selects normally.
    packetFocusChanged: function (focused) {
      if (
        !focused &&
        this.isSearchText(this.selectedPacketName, this.packetNames)
      ) {
        this.selectedPacketName = null
      }
    },
    itemFocusChanged: function (focused) {
      if (
        !focused &&
        this.isSearchText(this.selectedItemName, this.itemNames)
      ) {
        this.selectedItemName = null
      }
    },
    isSearchText: function (value, names) {
      return (
        typeof value === 'string' &&
        /\s/.test(value) &&
        !names.some((name) => name.value === value)
      )
    },
    emitOnSet: function () {
      this.$emit('on-set', {
        targetName: this.selectedTargetName,
        packetName: this.selectedPacketName,
        itemName: this.selectedItemNameWIndex,
        valueType: this.selectedValueType,
        reduced: this.selectedReduced,
        reducedType: this.selectedReducedType,
        queueName: this.selectedQueueName,
      })
    },
    // Focus handler for the four name dropdowns. The search text sticks
    // around after a selection, so clear it to put the list back in name
    // order, then select the input contents as every other field does.
    // Vuetify scrolls a menu to the current selection when it opens, which
    // hides the best match (ranked first) once the user starts typing:
    // - The open scroll runs in a requestAnimationFrame with the selection's
    //   index in the unfiltered list, so typing right away gets it applied to
    //   the filtered list instead.
    // - Otherwise the offset is kept as the list is filtered and the browser
    //   clamps it to the shorter list.
    // Put each new search back at the top, in a frame queued after the open
    // scroll so it runs last.
    onSearch: function (refName, searchKey, search) {
      this.searches[searchKey] = search
      if (!search) return
      this.$nextTick(() => {
        requestAnimationFrame(() => {
          const input = this.$refs[refName]?.$el.querySelector(
            'input:not([type=hidden])',
          )
          const menuId = input?.getAttribute('aria-controls')
          const list = menuId
            ? document.getElementById(menuId)?.querySelector('.v-list')
            : null
          if (list) {
            list.scrollTop = 0
          }
        })
      })
    },
    resetSearchAndFocus: function (refName, searchKey) {
      this.searches[searchKey] = ''
      this.selectOnFocus(refName)
    },
    selectOnFocus: function (refName) {
      this.$nextTick(() => {
        const component = this.$refs[refName]
        if (component) {
          const input = component.$el.querySelector('input:not([type=hidden])')
          if (input) {
            input.select()
          }
        }
      })
    },
    updatePackets: function () {
      // Replies to an earlier call (e.g. a target selected right after
      // another) are ignored
      const request = ++this.packetsRequest
      if (this.selectedTargetName === 'UNKNOWN') {
        this.packetNames = [this.UNKNOWN]
        this.selectedPacketName = this.packetNames[0].value
        this.updatePacketDetails(this.UNKNOWN.value)
        this.description = 'UNKNOWN'
        return
      }
      if (this.selectedTargetName === 'ALL') {
        this.packetNames = [this.ALL]
        this.selectedPacketName = this.packetNames[0].value
        this.updatePacketDetails(this.ALL.value)
        this.description = 'ALL'
        return
      }
      this.internalDisabled = true
      const cmd =
        this.mode === 'tlm' ? 'get_all_tlm_names' : 'get_all_cmd_names'
      this.api[cmd](this.selectedTargetName, this.hidden)
        .then((names) => {
          if (request !== this.packetsRequest) return
          this.packetNames = names.map((name) => {
            return {
              label: name,
              value: name,
            }
          })
          if (this.includeLatestPacketInDropdown) {
            this.packetNames.unshift(this.LATEST)
          }
          if (this.allowAll) {
            this.packetNames.unshift(this.ALL)
          }
          // Nothing to select, e.g. a target with no commands. Don't call
          // updatePacketDetails which would request a null packet.
          if (this.packetNames.length === 0) {
            this.selectedPacketName = null
            this.itemNames = []
            this.selectedItemName = null
            this.description = ''
            this.hazardous = false
            this.hazardousDescription = ''
            this.internalDisabled = false
            // Tell the parent the selection is gone so it doesn't keep acting
            // on the previous packet / item
            this.emitOnSet()
            return
          }
          if (!this.selectedPacketName) {
            this.selectedPacketName = this.packetNames[0].value
            if (
              this.selectedPacketName === 'LATEST' &&
              this.packetNames.length > 1
            ) {
              this.selectedPacketName = this.packetNames[1].value
            }
          }
          // Note: updatePacketDetails calls updateItems if chooseItem is set
          this.updatePacketDetails(this.selectedPacketName)
          this.internalDisabled = false
        })
        .catch(() => {
          if (request !== this.packetsRequest) return
          // The request failed, e.g. the user doesn't have permission on this
          // target. Clear the packets but re-enable the dropdowns so they can
          // select a different target. The error itself is displayed by the
          // global error notification.
          this.packetNames = []
          this.selectedPacketName = null
          this.itemNames = []
          this.selectedItemName = null
          this.description = ''
          this.hazardous = false
          this.hazardousDescription = ''
          this.internalDisabled = false
          this.emitOnSet()
        })
    },

    updateItems: function () {
      if (this.selectedPacketName === 'ALL') {
        return
      }
      // No packet selected, e.g. a target with no packets, so nothing to request
      if (!this.selectedPacketName) {
        this.itemNames = []
        this.selectedItemName = null
        this.internalDisabled = false
        return
      }
      // In glob mode, skip API calls if the packet name is free text (not a known packet)
      if (this.globEnabled && typeof this.selectedPacketName === 'string') {
        const knownPacket = this.packetNames.find(
          (p) => this.selectedPacketName === p.value,
        )
        if (!knownPacket && this.selectedPacketName !== 'LATEST') {
          this.internalDisabled = false
          return
        }
      }
      this.internalDisabled = true

      if (this.selectedPacketName === 'LATEST') {
        this.api
          .get_all_tlm_item_names(this.selectedTargetName)
          .then((items) => {
            this.itemNames = items.map((item) => {
              return {
                label: item,
                value: item,
                description: `LATEST ${item}`,
                // Don't handle array for LATEST
              }
            })
            this.finishUpdateItems()
          })
          .catch(() => {
            this.itemNames = []
            this.selectedItemName = null
            this.internalDisabled = false
            this.emitOnSet()
          })
      } else {
        const cmd = this.mode === 'tlm' ? 'get_tlm' : 'get_cmd'
        this.api[cmd](this.selectedTargetName, this.selectedPacketName)
          .then((packet) => {
            let items = []
            packet.items.forEach((item) => {
              if (!item['hidden']) {
                items.push(item)
              }
            })
            this.itemNames = items.map((item) => {
              let label = item.name
              if (item.data_type == 'DERIVED') {
                label += ' *'
              }
              return {
                label: label,
                value: item.name,
                description: item.description,
                array: item.array_size / item.bit_size,
              }
            })
            this.itemNames.sort((a, b) => (a.label > b.label ? 1 : -1))
            this.finishUpdateItems()
          })
          .catch(() => {
            this.itemNames = []
            this.selectedItemName = null
            this.internalDisabled = false
            this.emitOnSet()
          })
      }
    },
    finishUpdateItems: function () {
      if (this.allowAll) {
        this.itemNames.unshift(this.ALL)
      }
      if (this.itemNames.length === 0) {
        this.selectedItemName = null
        this.description = ''
        this.internalDisabled = false
        this.emitOnSet()
        return
      }
      if (!this.selectedItemName) {
        this.selectedItemName = this.itemNames[0].value
      }
      this.description = this.itemNames[0].description
      this.emitOnSet()
      this.internalDisabled = false
    },

    targetNameChanged: function (value) {
      this.selectedTargetName = value
      this.selectedPacketName = ''
      this.selectedItemName = ''
      // When the target name is completed deleted in the v-autocomplete
      // the @change handler is fired but the value is null
      // In this case we don't want to update packets
      if (value !== null) {
        this.updatePackets()
      }
    },

    packetNameChanged: function (value) {
      this.selectedItemName = ''
      // v-combobox may return a full item object instead of just the value string
      if (value !== null && typeof value === 'object' && value.value) {
        value = value.value
        this.selectedPacketName = value
      }
      // When the packet name is completed deleted in the v-autocomplete
      // the @change handler is fired but the value is null
      // In this case we don't want to update packet details
      if (value !== null) {
        if (this.globEnabled && typeof value === 'string') {
          // In glob mode, only call the API if the value matches a known packet
          const knownPacket = this.packetNames.find((p) => value === p.value)
          if (knownPacket) {
            this.updatePacketDetails(value)
          } else {
            // Free-text entry (partial or glob): skip API calls
            this.itemsDisabled = false
            this.internalDisabled = false
          }
        } else {
          this.updatePacketDetails(value)
        }
      }
    },

    queueNameChanged: function (value) {
      this.selectedQueueName = value
      this.emitOnSet()
    },

    // Select a target and packet from code, e.g. a command pasted into
    // Command Sender. Loads the packet list and details and emits on-set like
    // a user selection. queueName (cmd mode) is left as is when undefined,
    // and only selected if it's in the queue list: otherwise the queue is
    // None and this returns false so the caller can say so. The caller
    // checks that the target and packet exist.
    setSelection: function (targetName, packetName, queueName) {
      let queueSelected = true
      if (queueName !== undefined) {
        queueSelected = this.queueNames.some(
          (queue) => queue.value === queueName,
        )
        this.selectedQueueName = queueSelected ? queueName : null
      }
      const target = targetName.toUpperCase()
      const packet = packetName.toUpperCase()
      // Reloading the packet list disables the dropdowns while it loads, so
      // only do it for a different target
      const sameTarget =
        target === this.selectedTargetName && this.packetNames.length > 0
      const samePacket = sameTarget && packet === this.selectedPacketName
      this.selectedTargetName = target
      this.selectedPacketName = packet
      this.selectedItemName = ''
      if (samePacket) {
        this.emitOnSet()
      } else if (sameTarget) {
        this.updatePacketDetails(packet)
      } else {
        this.updatePackets()
      }
      return queueSelected
    },

    updatePacketDetails: function (value) {
      if (value === 'ALL') {
        this.itemsDisabled = true
        this.internalDisabled = false
      } else if (value === 'LATEST') {
        this.itemsDisabled = false
        this.selectedPacketName = 'LATEST'
        this.description = 'Latest values from all packets'
        this.hazardous = false
        this.hazardousDescription = ''
      } else {
        this.itemsDisabled = false
        const packet = this.packetNames.find((packet) => {
          return value === packet.value
        })
        if (packet) {
          this.selectedPacketName = packet.value
          const cmd = this.mode === 'tlm' ? 'get_tlm' : 'get_cmd'
          // Only for the packet still selected when the reply arrives
          const target = this.selectedTargetName
          const selected = this.selectedPacketName
          const current = () =>
            this.selectedTargetName === target &&
            this.selectedPacketName === selected
          this.api[cmd](target, selected)
            .then((packet) => {
              if (!current()) return
              this.description = packet.description
              this.hazardous = packet.hazardous
              this.hazardousDescription = packet.hazardous_description || ''
            })
            .catch(() => {
              if (!current()) return
              this.description = ''
              this.hazardous = false
              this.hazardousDescription = ''
              this.internalDisabled = false
            })
        }
      }
      if (this.chooseItem) {
        this.updateItems()
      } else {
        this.emitOnSet()
      }
    },

    itemNameChanged: function (value) {
      // v-combobox may return a full item object instead of just the value string
      if (value !== null && typeof value === 'object' && value.value) {
        value = value.value
        this.selectedItemName = value
      }
      const item = this.itemNames.find((item) => {
        return value === item.value
      })
      if (item) {
        this.selectedItemName = item.value
        this.description = item.description
        this.emitOnSet()
      } else if (
        this.globEnabled &&
        typeof value === 'string' &&
        /[*?]|\[(?!\d+\])/.test(value)
      ) {
        // Accept free-text glob pattern even though it's not in the item list
        this.selectedItemName = value.toUpperCase()
      }
    },

    indexChanged: function (value) {
      this.emitOnSet()
    },

    buttonPressed: function () {
      if (this.selectedPacketName === 'ALL') {
        this.allTargetPacketItems()
      } else if (this.selectedItemName === 'ALL') {
        this.allPacketItems()
      } else if (this.chooseItem) {
        this.$emit('addItem', {
          targetName: this.selectedTargetName,
          packetName: this.selectedPacketName,
          itemName: this.selectedItemNameWIndex,
          valueType: this.selectedValueType,
          reduced: this.selectedReduced,
          reducedType: this.selectedReducedType,
        })
      } else {
        this.$emit('addItem', {
          targetName: this.selectedTargetName,
          packetName: this.selectedPacketName,
          valueType: this.selectedValueType,
          reduced: this.selectedReduced,
          reducedType: this.selectedReducedType,
        })
      }
    },

    allTargetPacketItems: function () {
      this.packetNames.forEach((packetName) => {
        if (packetName === this.ALL || packetName === this.LATEST) return
        const cmd = this.mode === 'tlm' ? 'get_tlm' : 'get_cmd'
        this.api[cmd](this.selectedTargetName, packetName.value).then(
          (packet) => {
            packet.items.forEach((item) => {
              if (!item['hidden']) {
                this.$emit('addItem', {
                  targetName: this.selectedTargetName,
                  packetName: packetName.value,
                  itemName: item['name'],
                  valueType: this.selectedValueType,
                  reduced: this.selectedReduced,
                  reducedType: this.selectedReducedType,
                })
              }
            })
          },
        )
      })
    },

    allPacketItems: function () {
      this.itemNames.forEach((item) => {
        if (item === this.ALL) return
        this.$emit('addItem', {
          targetName: this.selectedTargetName,
          packetName: this.selectedPacketName,
          itemName: item.value,
          valueType: this.selectedValueType,
          reduced: this.selectedReduced,
          reducedType: this.selectedReducedType,
        })
      })
    },
  },
}
</script>
<style scoped>
.button {
  padding: 4px;
}
.tpic-select {
  max-width: 400px;
}
.v-autocomplete .v-select__selections {
  word-break: break-all;
}
</style>
