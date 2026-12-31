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
  <v-dialog v-model="show" scrollable width="700">
    <v-card>
      <v-toolbar :height="24">
        <v-spacer />
        <span> Details </span>
        <v-spacer />
      </v-toolbar>

      <v-card-title>
        {{ targetName }} {{ packetName }} {{ itemName }}
      </v-card-title>
      <v-card-subtitle>{{ details.description }}</v-card-subtitle>
      <v-card-text style="max-height: 70vh; overflow-y: auto">
        <v-container fluid>
          <v-row v-if="type === 'tlm'" no-gutters>
            <v-col cols="5" class="label">Item Values</v-col>
            <v-col />
          </v-row>
          <v-row class="align-center" no-gutters>
            <v-col cols="1"></v-col>
            <v-col cols="4" class="label">Raw Value</v-col>
            <v-col :class="limitsColorClass" class="d-flex align-center">
              <rux-status
                v-if="astroStatus"
                class="mr-1"
                :status="astroStatus"
              />
              {{ rawValue }}
            </v-col>
          </v-row>
          <v-row class="align-center" no-gutters>
            <v-col cols="1"></v-col>
            <v-col cols="4" class="label">Converted Value</v-col>
            <v-col :class="limitsColorClass" class="d-flex align-center">
              <rux-status
                v-if="astroStatus"
                class="mr-1"
                :status="astroStatus"
              />
              {{ convertedValue }}
            </v-col>
          </v-row>
          <v-row class="align-center" no-gutters>
            <v-col cols="1"></v-col>
            <v-col cols="4" class="label">Formatted Value</v-col>
            <v-col :class="limitsColorClass" class="d-flex align-center">
              <rux-status
                v-if="astroStatus"
                class="mr-1"
                :status="astroStatus"
              />
              {{ formattedValue }}
            </v-col>
          </v-row>
          <template v-if="type === 'tlm'">
            <v-row no-gutters>
              <v-col cols="1"></v-col>
              <v-col cols="4" class="label">Packet Time</v-col>
              <v-col data-test="details-packet-time">{{ packetTime }}</v-col>
            </v-row>
            <v-row no-gutters>
              <v-col cols="1"></v-col>
              <v-col cols="4" class="label">Received Time</v-col>
              <v-col data-test="details-received-time">
                {{ receivedTime }}
              </v-col>
            </v-row>
            <v-row v-if="packetName === 'LATEST'" no-gutters>
              <v-col cols="1"></v-col>
              <v-col cols="4" class="label">Latest Packet</v-col>
              <v-col data-test="details-latest-packet">
                {{ latestPacketName }}
              </v-col>
            </v-row>
          </template>
          <v-row no-gutters>
            <v-col cols="5" class="label">Bit Offset</v-col>
            <v-col>{{ details.bit_offset }}</v-col>
          </v-row>
          <v-row no-gutters>
            <v-col cols="5" class="label">Bit Size</v-col>
            <v-col>{{ details.bit_size }}</v-col>
          </v-row>
          <v-row v-if="details.array_size" no-gutters>
            <v-col cols="5" class="label">Array Size</v-col>
            <v-col>{{ details.array_size }}</v-col>
          </v-row>
          <v-row no-gutters>
            <v-col cols="5" class="label">Data Type</v-col>
            <v-col>{{ details.data_type }}</v-col>
          </v-row>
          <v-row v-if="type === 'cmd'" no-gutters>
            <v-col cols="5" class="label">Minimum</v-col>
            <v-col>{{ details.minimum }}</v-col>
          </v-row>
          <v-row v-if="type === 'cmd'" no-gutters>
            <v-col cols="5" class="label">Maximum</v-col>
            <v-col>{{ details.maximum }}</v-col>
          </v-row>
          <v-row v-if="type === 'cmd'" no-gutters>
            <v-col cols="5" class="label">Default</v-col>
            <v-col>{{ details.default }}</v-col>
          </v-row>
          <v-row no-gutters>
            <v-col cols="5" class="label">Format String</v-col>
            <v-col>{{ details.format_string }}</v-col>
          </v-row>
          <v-row no-gutters>
            <v-col cols="5" class="label">Read Conversion</v-col>
            <v-col v-if="details.read_conversion">
              Class: {{ details.read_conversion.class }}
              <br />
              Params:
              {{ details.read_conversion.params }}
            </v-col>
            <v-col v-else></v-col>
          </v-row>
          <v-row no-gutters>
            <v-col cols="5" class="label">Write Conversion</v-col>
            <v-col v-if="details.write_conversion">
              Class: {{ details.write_conversion.class }}
              <br />
              Params:
              {{ details.write_conversion.params }}
            </v-col>
            <v-col v-else></v-col>
          </v-row>
          <v-row no-gutters>
            <v-col cols="5" class="label">Id Value</v-col>
            <v-col>{{ details.id_value }}</v-col>
          </v-row>
          <v-row no-gutters>
            <v-col cols="5" class="label">Units Full</v-col>
            <v-col>{{ details.units_full }}</v-col>
          </v-row>
          <v-row no-gutters>
            <v-col cols="5" class="label">Units Abbr</v-col>
            <v-col>{{ details.units }}</v-col>
          </v-row>
          <v-row no-gutters>
            <v-col cols="5" class="label">Endianness</v-col>
            <v-col>{{ details.endianness }}</v-col>
          </v-row>
          <div v-if="details.states">
            <v-row no-gutters>
              <v-col cols="5" class="label">States</v-col>
              <v-col />
            </v-row>
            <v-row v-for="(state, key) in details.states" :key="key" no-gutters>
              <v-col cols="1"></v-col>
              <v-col cols="4" class="label">{{ key }}</v-col>
              <v-col>{{ formatState(state) }}</v-col>
            </v-row>
          </div>
          <v-row v-else no-gutters>
            <v-col cols="5" class="label">States</v-col>
            <v-col>None</v-col>
          </v-row>
          <div v-if="details.limits">
            <v-row no-gutters>
              <v-col cols="5" class="label">Limits</v-col>
              <v-col></v-col>
            </v-row>
            <v-row v-for="(limit, key) in details.limits" :key="key" no-gutters>
              <v-col cols="1"></v-col>
              <v-col v-if="key === 'enabled'" cols="4" class="label"
                >Enabled</v-col
              >
              <v-switch
                v-if="key === 'enabled'"
                v-model="details.limits.enabled"
                density="compact"
                color="primary"
                class="compact-switch"
                hide-details
                @update:model-value="changeLimitsEnabled"
              ></v-switch>
              <v-col v-if="key !== 'enabled'" cols="4" class="label">{{
                key
              }}</v-col>
              <v-col v-if="key !== 'enabled'">
                <div class="limits-text">{{ formatLimit(limit) }}</div>
                <LimitsBar
                  v-if="limit.red_low !== undefined"
                  :red-low="limit.red_low"
                  :yellow-low="limit.yellow_low"
                  :yellow-high="limit.yellow_high"
                  :red-high="limit.red_high"
                  :green-low="limit.green_low"
                  :green-high="limit.green_high"
                  :value="convertedValue"
                  :width="300"
                  :height="22"
                />
              </v-col>
            </v-row>
          </div>
          <v-row v-else no-gutters>
            <v-col cols="5" class="label">Limits</v-col>
            <v-col>None</v-col>
          </v-row>
          <div v-if="details.meta">
            <v-row no-gutters>
              <v-col cols="5" class="label">Meta</v-col>
              <v-col></v-col>
            </v-row>
            <v-row v-for="(value, key) in details.meta" :key="key" no-gutters>
              <v-col cols="1"></v-col>
              <v-col cols="4" class="label">{{ key }}</v-col>
              <v-col>{{ value.join(', ') }}</v-col>
            </v-row>
          </div>
          <v-row v-else no-gutters>
            <v-col cols="5" class="label">Meta</v-col>
            <v-col>None</v-col>
          </v-row>
        </v-container>
      </v-card-text>
    </v-card>
  </v-dialog>
</template>

<script>
import { OpenC3Api } from '@openc3/js-common/services'
import LimitsBar from './LimitsBar.vue'
import {
  customLimitsDescription,
  limitsDescription,
} from '../util/limitsDisplay'
import { limitsColor, astroStatus } from '../widgets/LimitsColor'

const TIME_ITEMS = [
  'PACKET_TIMESECONDS',
  'PACKET_TIMEFORMATTED',
  'RECEIVED_TIMEFORMATTED',
]

export default {
  components: {
    LimitsBar,
  },
  props: {
    type: {
      default: 'tlm',
      validator: function (value) {
        // The value must match one of these strings
        return ['cmd', 'tlm'].indexOf(value) !== -1
      },
    },
    targetName: {
      type: String,
      default: null,
    },
    packetName: {
      type: String,
      default: null,
    },
    itemName: {
      type: String,
      default: null,
    },
    modelValue: Boolean,
  },
  emits: ['update:modelValue'],
  data() {
    return {
      details: Object,
      available: null,
      updater: null,
      rawValue: null,
      convertedValue: null,
      formattedValue: null,
      currentLimitsState: null,
      // Packets whose time items are polled. One packet normally, but a
      // LATEST item can come from any packet containing it.
      timePackets: [],
      packetTime: null,
      receivedTime: null,
      latestPacketName: null,
    }
  },
  computed: {
    show: {
      get() {
        return this.modelValue
      },
      set(value) {
        this.$emit('update:modelValue', value)
      },
    },
    limitsColor() {
      return limitsColor(this.currentLimitsState)
    },
    astroStatus() {
      return astroStatus(this.limitsColor)
    },
    limitsColorClass() {
      if (this.limitsColor) {
        return 'openc3-' + this.limitsColor
      }
      return ''
    },
  },
  watch: {
    // Create a watcher on value which is the indicator to display the dialog
    // If value is true we request the details from the server
    // If this is a tlm dialog we setup an interval to get the telemetry values
    modelValue: function (newValue, oldValue) {
      if (newValue) {
        this.requestDetails()
        if (this.type === 'tlm') {
          this.updater = setInterval(() => {
            if (this.available && this.details) {
              const itemCount = this.available.length
              const items = this.available.concat(this.timeItems())
              this.api.get_tlm_values(items).then((values) => {
                this.updateTimes(values.slice(itemCount))
                values = values.slice(0, itemCount)
                for (let value of values) {
                  let rawString = null
                  // Check for raw encoded strings (non-ascii)
                  if (
                    value[0]['json_class'] === 'String' &&
                    value[0]['raw'] !== undefined
                  ) {
                    rawString = value[0]['raw']
                  } else if (this.details.data_type === 'BLOCK') {
                    rawString = value[0]
                  }
                  if (rawString !== null) {
                    // Slice the number of bytes in case they added UNITS
                    // Otherwise we would render the units,
                    // e.g. UNITS of 'B' becomes 20 42 (space, B)
                    rawString = rawString.slice(
                      0,
                      Number.parseInt(this.details.bit_size) / 8,
                    )
                    // Only display the first 64 bytes at which point ...
                    let ellipse = false
                    if (rawString.length > 64) {
                      ellipse = true
                    }
                    value[0] = Array.from(
                      rawString.slice(0, 64),
                      function (byte) {
                        // Can't really display spaces so change to 20 (hex)
                        if (byte === ' ') {
                          return '20'
                        } else {
                          return ('0' + (byte & 0xff).toString(16)).slice(-2)
                        }
                      },
                    )
                      .join(' ')
                      .toUpperCase()
                    if (ellipse) {
                      value[0] += '...'
                    }
                  }
                }
                if (
                  this.details.data_type.includes('INT') &&
                  !this.details.array_size
                ) {
                  // For INT and UINT display both dec and hex
                  this.rawValue = `${values[0][0]} (0x${values[0][0]
                    .toString(16)
                    .toUpperCase()})`
                } else {
                  this.rawValue = values[0][0]
                }
                this.convertedValue = values[1][0]
                this.formattedValue = values[2][0]
                this.currentLimitsState = values[1][1]
              })
            }
          }, 1000)
        }
      } else {
        clearInterval(this.updater)
        this.updater = null
        this.timePackets = []
        this.packetTime = null
        this.receivedTime = null
        this.latestPacketName = null
      }
    },
  },
  created() {
    this.api = new OpenC3Api()
  },
  beforeUnmount() {
    clearInterval(this.updater)
    this.updater = null
  },
  methods: {
    // This check is necessary because COSMOS 5.20 was setting limits.enabled to false
    // even if the item did not have limits. While the backend changed we still need to
    // support the old results. Thus we check if the item has limits by checking if any
    // limits set is defined (DEFAULT is optional), if a limits set gives state colors
    // (LIMITS_STATE), or if any of the states have a color.
    hasLimits(details) {
      let result = Object.values(details.limits).some(
        (limit) =>
          limit !== null &&
          typeof limit === 'object' &&
          (limit.red_low !== undefined ||
            limit.change_type !== undefined ||
            limit.custom !== undefined ||
            limit.state_colors !== undefined),
      )
      if (details.states) {
        Object.getOwnPropertyNames(details.states).forEach((state) => {
          if (details.states[state].color) {
            result = true
          }
        })
      }
      return result
    },
    // Time items requested along with the item values. For each packet in
    // timePackets: PACKET_TIMESECONDS, PACKET_TIMEFORMATTED, RECEIVED_TIMEFORMATTED
    timeItems() {
      return this.timePackets.flatMap((packet) =>
        TIME_ITEMS.map(
          (item) => `${this.targetName}__${packet}__${item}__CONVERTED`,
        ),
      )
    },
    updateTimes(values) {
      // Pick the packet with the newest packet time. That's the packet a
      // LATEST item comes from (see CvtModel.determine_latest_packet_for_item).
      // With a single packet it's simply that packet.
      let latest = null
      this.timePackets.forEach((packet, index) => {
        const [seconds, packetTime, receivedTime] = values
          .slice(index * TIME_ITEMS.length, (index + 1) * TIME_ITEMS.length)
          .map((value) => value?.[0])
        if (latest === null || (seconds ?? -1) > latest.seconds) {
          latest = { packet, seconds: seconds ?? -1, packetTime, receivedTime }
        }
      })
      if (latest) {
        this.packetTime = latest.packetTime ?? null
        this.receivedTime = latest.receivedTime ?? null
        this.latestPacketName = latest.packet
      }
    },
    async requestTimePackets() {
      if (this.packetName !== 'LATEST') {
        this.timePackets = [this.packetName]
        return
      }
      const packets = await this.api.get_all_tlm(this.targetName)
      this.timePackets = packets
        .filter((packet) =>
          packet.items.some((item) => item.name === this.itemName),
        )
        .map((packet) => packet.packet_name)
    },
    async requestDetails() {
      if (this.type === 'tlm') {
        await this.requestTimePackets()
        const available = await this.api.get_tlm_available([
          `${this.targetName}__${this.packetName}__${this.itemName}__RAW`,
          `${this.targetName}__${this.packetName}__${this.itemName}__CONVERTED`,
          `${this.targetName}__${this.packetName}__${this.itemName}__FORMATTED`,
        ])
        if (available && available.length > 0) {
          this.available = available
        }
        const details = await this.api.get_item(
          this.targetName,
          this.packetName,
          this.itemName,
        )
        this.details = details
        // If the item does not have limits explicitly null it
        // to make the check in the template easier
        if (!this.hasLimits(details)) {
          this.details.limits = null
        }
      } else {
        const details = await this.api.get_parameter(
          this.targetName,
          this.packetName,
          this.itemName,
        )
        this.details = details
      }
    },
    async changeLimitsEnabled() {
      if (this.details.limits.enabled) {
        await this.api.enable_limits(
          this.targetName,
          this.packetName,
          this.itemName,
        )
      } else {
        await this.api.disable_limits(
          this.targetName,
          this.packetName,
          this.itemName,
        )
      }
    },
    // The state value followed by its DEFAULT color if it has one
    formatState(state) {
      if (state.color) {
        return `${state.value} (${state.color})`
      }
      return state.value
    },
    formatLimit(limit) {
      if (limit.hasOwnProperty('change_type')) {
        let text = limit.change_type + ' ' + limit.change_color
        if (limit.sequence_step && limit.sequence_step !== 1) {
          text += ' STEP ' + limit.sequence_step
        }
        return text
      } else if (limit.hasOwnProperty('custom')) {
        return customLimitsDescription(limit)
      } else if (limit.hasOwnProperty('state_colors')) {
        // The state colors which differ from the DEFAULT state colors
        return Object.entries(limit.state_colors)
          .map(([state, color]) => `${state} ${color}`)
          .join(', ')
      } else if (limit.hasOwnProperty('red_low')) {
        // Undefined (null) limits are left out
        return limitsDescription([
          limit.red_low,
          limit.yellow_low,
          limit.yellow_high,
          limit.red_high,
          limit.green_low,
          limit.green_high,
        ])
      } else {
        return limit
      }
    },
  },
}
</script>

<style lang="scss" scoped>
.label {
  font-weight: bold;
  text-transform: capitalize;
}

:deep(.v-input--selection-controls) {
  padding: 0px;
  margin: 0px;
}

:deep(.v-switch .v-selection-control) {
  min-height: 28px;
}

.limits-text {
  margin-bottom: 4px;
}
</style>
