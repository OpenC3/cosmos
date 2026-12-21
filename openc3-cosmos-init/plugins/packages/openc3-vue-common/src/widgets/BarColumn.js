/*
# Copyright 2026 OpenC3, Inc.
# All Rights Reserved.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
# See LICENSE.md for more details.

# This file may also be used under the terms of a commercial license
# if purchased from OpenC3, Inc.
*/

import Widget from './Widget'
import { OpenC3Api } from '@openc3/js-common/services'
import {
  customLimitsSets,
  numericLimitsSettings,
  fillLimitsForBar,
  LIMITS_COLORS,
} from '../util/limitsDisplay'
import { useCurrentLimitsSet } from '../composables/useCurrentLimitsSet'

export default {
  mixins: [Widget],
  data() {
    return {
      minValue: null,
      maxValue: null,
      redLow: 0,
      yellowLow: 0,
      greenLow: 0,
      greenHigh: 0,
      yellowHigh: 0,
      redHigh: 0,
      blue: 0,
      // Colors of the outer zones, which are yellow or green rather than red
      // when the red or yellow limits aren't defined
      lowEdgeColor: LIMITS_COLORS.red,
      highEdgeColor: LIMITS_COLORS.red,
      api: null,
      // The item to look up, parsed from parameters[2] in created (see VWidget)
      itemName: null,
      limitsSettings: {
        DEFAULT: [],
      },
      // Limits sets which use custom limits code. They have no values to draw.
      customSets: [],
      // Holds the shared current limits set (see useCurrentLimitsSet)
      limitsSet: null,
    }
  },
  computed: {
    cssProps: function () {
      if (!this.screenValues[this.valueId]) {
        return {}
      }
      let value = this.screenValues[this.valueId][0]
      let limits = this.modifyLimits(this.selectedLimits)
      this.calcLimits(limits)
      return {
        '--height': this.height + 'px',
        '--width': this.width + 'px',
        '--container-height': this.height - 5 + 'px',
        // Without limits in the current set the bar is drawn empty (white)
        // and doesn't mark the value
        '--position': limits ? this.calcPosition(value, limits) + '%' : '0%',
        '--marker-display': limits ? 'block' : 'none',
        '--redlow-width': this.redLow + '%',
        '--redhigh-width': this.redHigh + '%',
        '--yellowlow-width': this.yellowLow + '%',
        '--yellowhigh-width': this.yellowHigh + '%',
        '--greenlow-width': this.greenLow + '%',
        '--greenhigh-width': this.greenHigh + '%',
        '--blue-width': this.blue + '%',
        '--redlow-color': this.lowEdgeColor,
        '--redhigh-color': this.highEdgeColor,
      }
    },
    currentLimitsSet: function () {
      // limitsSet is reactive so its ref is unwrapped and tracked here
      return this.limitsSet?.currentLimitsSet ?? 'DEFAULT'
    },
    // Limits values for the current limits set, or undefined when the current
    // set uses custom limits code which has no values to draw
    selectedLimits: function () {
      if (this.customSets.includes(this.currentLimitsSet)) {
        return undefined
      }
      return this.limitsSettings[this.selectedLimitsSet]
    },
    // Whether the item has any limits, numeric or custom
    hasLimits: function () {
      return (
        Object.keys(this.limitsSettings).length > 0 ||
        this.customSets.length > 0
      )
    },
    selectedLimitsSet: function () {
      return this.limitsSettings.hasOwnProperty(this.currentLimitsSet)
        ? this.currentLimitsSet
        : 'DEFAULT'
    },
  },
  created() {
    this.api = new OpenC3Api()

    const parsed = this.parseItemName(this.parameters[2])
    this.itemName = parsed.name

    // get_item has both the numeric and the custom limits sets. If it fails
    // no limits are drawn.
    void this.api
      .get_item(this.parameters[0], this.parameters[1], parsed.name)
      .then((item) => {
        this.customSets = customLimitsSets(item?.limits)
        this.limitsSettings = numericLimitsSettings(item?.limits)
      })
    this.limitsSet = useCurrentLimitsSet()

    this.appliedSettings.forEach((setting) => {
      if (setting[0] === 'MIN_VALUE') {
        this.minValue = Number.parseInt(setting[1])
      }
      if (setting[0] === 'MAX_VALUE') {
        this.maxValue = Number.parseInt(setting[1])
      }
    })
    this.width = this.setWidth(this.parameters[4], 'px', this.width)
    this.height = this.setHeight(this.parameters[5], 'px', this.height)
    // Always pass CONVERTED so we can calculate the value against the limits (in converted units)
    this.valueId = `${this.parameters[0]}__${this.parameters[1]}__${this.itemName}__CONVERTED`

    this.$emit('addItem', this.valueId)
  },
  unmounted() {
    this.limitsSet.release()
  },
  methods: {
    modifyLimits(limitsSettings) {
      if (!limitsSettings) {
        // Items don't have to define the DEFAULT limits set so an item can have
        // no limits in the current limits set. Clear the zones so the previous
        // limits set's zones aren't left drawn.
        this.redLow = 0
        this.yellowLow = 0
        this.greenLow = 0
        this.greenHigh = 0
        this.yellowHigh = 0
        this.redHigh = 0
        this.blue = 0
        return
      }
      // Fill in undefined (null) limits. This returns a copy so the
      // limitsSettings from the server aren't modified below.
      const filled = fillLimitsForBar(limitsSettings)
      limitsSettings = filled.limits
      this.lowEdgeColor = LIMITS_COLORS[filled.lowEdge]
      this.highEdgeColor = LIMITS_COLORS[filled.highEdge]
      // By default the red bars take 10% of the display
      this.redLow = 10
      this.redHigh = 10

      // Modify values to respect the user defined minimum
      if (this.minValue !== null) {
        if (limitsSettings[0] <= this.minValue) {
          limitsSettings[0] = this.minValue
          // No red low will be displayed
          this.redLow = 0
        }
        if (limitsSettings[1] <= this.minValue) {
          limitsSettings[1] = this.minValue
        }
        if (limitsSettings[2] <= this.minValue) {
          limitsSettings[2] = this.minValue
        }
        if (limitsSettings[3] <= this.minValue) {
          limitsSettings[3] = this.minValue
        }
        if (limitsSettings.length > 4 && limitsSettings[4] <= this.minValue) {
          limitsSettings[4] = this.minValue
        }
        if (limitsSettings.length > 4 && limitsSettings[5] <= this.minValue) {
          limitsSettings[5] = this.minValue
        }
      }
      if (this.maxValue !== null) {
        if (limitsSettings[0] >= this.maxValue) {
          limitsSettings[0] = this.maxValue
        }
        if (limitsSettings[1] >= this.maxValue) {
          limitsSettings[1] = this.maxValue
        }
        if (limitsSettings[2] >= this.maxValue) {
          limitsSettings[2] = this.maxValue
        }
        if (limitsSettings[3] >= this.maxValue) {
          limitsSettings[3] = this.maxValue
          // No red high will be displayed
          this.redHigh = 0
        }
        if (limitsSettings.length > 4 && limitsSettings[4] >= this.maxValue) {
          limitsSettings[4] = this.maxValue
        }
        if (limitsSettings.length > 4 && limitsSettings[5] >= this.maxValue) {
          limitsSettings[5] = this.maxValue
        }
      }
      // If the red low matches yellow low there is no yellow low
      if (limitsSettings[0] == limitsSettings[1]) {
        this.yellowLow = 0
      }
      // If the red high matches yellow high there is no yellow high
      if (limitsSettings[2] == limitsSettings[3]) {
        this.yellowHigh = 0
      }

      let divisor = 80
      if (this.redLow == 0) {
        divisor += 10
      }
      if (this.redHigh == 0) {
        divisor += 10
      }
      this.scale = (limitsSettings[3] - limitsSettings[0]) / divisor

      return limitsSettings
    },
    calcPosition(value, limitsSettings) {
      if (value == null || !limitsSettings) {
        return
      }
      let lowValue = limitsSettings[0] - 10 * this.scale
      if (this.minValue && this.minValue == limitsSettings[0]) {
        lowValue = limitsSettings[0]
      }

      if (value.raw) {
        if (value.raw === '-Infinity') {
          return 0
        } else {
          // NaN and Infinity
          return 100
        }
      }
      if (value < this.min) {
        return 0
      } else if (value > this.max) {
        return 100
      } else {
        const result = Number.parseInt((value - lowValue) / this.scale)
        if (result > 100) {
          return 100
        } else if (result < 0) {
          return 0
        } else {
          return result
        }
      }
    },
    calcLimits(limitsSettings) {
      if (!limitsSettings) {
        return
      }
      this.yellowLow = Math.round(
        (limitsSettings[1] - limitsSettings[0]) / this.scale,
      )
      this.yellowHigh = Math.round(
        (limitsSettings[3] - limitsSettings[2]) / this.scale,
      )
      if (limitsSettings.length > 4) {
        this.greenLow = Math.round(
          (limitsSettings[4] - limitsSettings[1]) / this.scale,
        )
        this.greenHigh = Math.round(
          (limitsSettings[2] - limitsSettings[5]) / this.scale,
        )
        this.blue = Math.round(
          100 -
            this.redLow -
            this.yellowLow -
            this.greenLow -
            this.greenHigh -
            this.yellowHigh -
            this.redHigh,
        )
      } else {
        this.greenLow = Math.round(
          100 - this.redLow - this.yellowLow - this.yellowHigh - this.redHigh,
        )
        this.greenHigh = 0
        this.blue = 0
      }
    },
  },
}
