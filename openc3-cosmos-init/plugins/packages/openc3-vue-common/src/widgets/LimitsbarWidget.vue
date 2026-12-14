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
  <LimitsBar
    :red-low="limits?.[0]"
    :yellow-low="limits?.[1]"
    :yellow-high="limits?.[2]"
    :red-high="limits?.[3]"
    :green-low="limits?.[4]"
    :green-high="limits?.[5]"
    :limits-set="currentLimitsSet"
    :width="width"
    :height="height"
    :computed-style="mergedStyle"
    :hide-tooltip="!!tooltipText"
  />
</template>

<script>
import BarColumn from './BarColumn'
import LimitsBar from '../components/LimitsBar.vue'

export default {
  components: {
    LimitsBar,
  },
  mixins: [BarColumn],
  data() {
    return {
      width: 160, // px
      height: 22, // px
    }
  },
  computed: {
    limits() {
      let values = this.limitsSettings[this.selectedLimitsSet]
      if (values) {
        return values
      } else if (Object.keys(this.limitsSettings).length > 0) {
        // Items don't have to define the DEFAULT limits set. Keep drawing the
        // bar, empty, so the layout doesn't change with the limits set.
        return null
      } else {
        throw this.screenError(
          'LIMITSBAR',
          'Item has no limits settings',
          'Only items with limits',
        )
      }
    },
    mergedStyle() {
      // Merge cssProps from BarColumn with computedStyle from Widget
      return { ...this.cssProps, ...this.computedStyle }
    },
  },
  created() {
    this.verifyNumParams(
      'LIMITSBAR',
      3,
      6,
      'LIMITSBAR <TARGET> <PACKET> <ITEM> <TYPE> <WIDTH> <HEIGHT>',
    )
  },
}
</script>
