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
  <v-text-field
    v-model="inputValue"
    :label="label"
    :rules="computedRules"
    :error-messages="errorMessages"
    :hide-details="hideDetails"
    :variant="variant"
    :density="density"
    :style="computedStyle"
    :class="textFieldClass"
    :disabled="disabled"
    :data-test="dataTest"
    @blur="handleBlur"
    @focus="$emit('focus', $event)"
    @keydown.enter="handleBlur"
  >
    <template #prepend-inner>
      <v-menu
        v-model="menu"
        :close-on-content-click="false"
        transition="scale-transition"
        offset="16"
      >
        <template #activator="{ props: menuProps }">
          <v-icon v-bind="menuProps" class="cursor-pointer">
            mdi-clock-outline
          </v-icon>
        </template>
        <v-card class="time-picker-card">
          <v-time-picker
            v-model="tempTime"
            :format="timeFormat"
            scrollable
            use-seconds
            hide-header
          />
          <v-card-actions>
            <v-spacer />
            <v-btn variant="text" @click="cancel">Cancel</v-btn>
            <v-btn color="primary" variant="text" @click="save">OK</v-btn>
          </v-card-actions>
        </v-card>
      </v-menu>
    </template>
  </v-text-field>
</template>

<script>
import { getCachedSetting, peekCachedSetting } from '../util'

export default {
  inheritAttrs: false,
  props: {
    modelValue: {
      type: String,
      default: '',
    },
    label: {
      type: String,
      default: 'Time',
    },
    rules: {
      type: Array,
      default: () => [],
    },
    errorMessages: {
      type: [String, Array],
      default: () => [],
    },
    hideDetails: {
      type: [Boolean, String],
      default: false,
    },
    variant: {
      type: String,
      default: 'filled',
    },
    density: {
      type: String,
      default: 'default',
    },
    style: {
      type: [String, Object],
      default: '',
    },
    textFieldClass: {
      type: String,
      default: '',
    },
    dataTest: {
      type: String,
      default: '',
    },
    disabled: {
      type: Boolean,
      default: false,
    },
  },
  emits: ['update:modelValue', 'focus'],
  data() {
    return {
      menu: false,
      // peek returns undefined until the first instance resolves the setting;
      // null then marks "still loading" so the watcher defers formatting.
      timeFormat: peekCachedSetting('time_format') ?? null,
      tempTime: null,
      inputValue: '',
    }
  },
  computed: {
    computedStyle() {
      if (typeof this.style === 'string') {
        return this.style
      }
      return this.style
    },
    computedRules() {
      // Wrap the passed rules to validate against the 24-hour modelValue
      return this.rules.map((rule) => {
        return () => {
          return rule(this.modelValue)
        }
      })
    },
  },
  watch: {
    modelValue: {
      immediate: true,
      handler(newVal) {
        // Skip until timeFormat has loaded — created() will do the initial
        // format. Otherwise we'd flash the default ('ampm') style first.
        if (!this.menu && this.timeFormat !== null) {
          this.inputValue = this.formatForDisplay(newVal)
        }
      },
    },
    inputValue(newVal) {
      // Immediately emit empty value when input is cleared for instant validation
      if (newVal === '' && this.modelValue) {
        this.$emit('update:modelValue', '')
      }
    },
    menu(newVal) {
      if (newVal) {
        // When menu opens, initialize tempTime with current value
        // Normalize to HH:mm:ss format (v-time-picker doesn't handle milliseconds)
        this.tempTime = this.normalizeTime(this.modelValue) || '00:00:00'
      }
    },
    tempTime(newVal) {
      // Update input display in real-time when using the time picker
      if (this.menu && newVal) {
        this.inputValue = this.formatForDisplay(newVal)
      }
    },
  },
  async created() {
    // If the cache was already populated, the immediate modelValue watcher has
    // already done the initial format — nothing to do.
    if (this.timeFormat !== null) return
    const previousDisplay = this.inputValue
    this.timeFormat = await getCachedSetting('time_format', 'ampm')
    // Only overwrite if the user hasn't typed during the await.
    if (!this.menu && this.inputValue === previousDisplay) {
      this.inputValue = this.formatForDisplay(this.modelValue)
    }
  },
  methods: {
    formatForDisplay(time24) {
      if (!time24) return ''
      if (this.timeFormat === '24hr') {
        return time24
      }
      return this.convertTo12Hour(time24)
    },
    handleBlur() {
      // Parse input and update modelValue
      const parsed = this.parseTimeInput(this.inputValue)
      if (parsed) {
        this.$emit('update:modelValue', parsed)
        this.inputValue = this.formatForDisplay(parsed)
      } else if (this.inputValue === '') {
        this.$emit('update:modelValue', '')
      } else {
        // Invalid input, revert to current modelValue display
        this.inputValue = this.formatForDisplay(this.modelValue)
      }
    },
    parseTimeInput(input) {
      if (!input || input.trim() === '') return ''

      // Try to parse 24-hour format: HH:mm:ss or HH:mm
      const time24Match = input.match(/^(\d{1,2}):(\d{2})(?::(\d{2}))?$/)
      if (time24Match) {
        const hours = Number.parseInt(time24Match[1], 10)
        const minutes = Number.parseInt(time24Match[2], 10)
        const seconds = time24Match[3] ? Number.parseInt(time24Match[3], 10) : 0
        if (
          hours >= 0 &&
          hours <= 23 &&
          minutes >= 0 &&
          minutes <= 59 &&
          seconds >= 0 &&
          seconds <= 59
        ) {
          return `${hours.toString().padStart(2, '0')}:${minutes.toString().padStart(2, '0')}:${seconds.toString().padStart(2, '0')}`
        }
      }

      // Try to parse 12-hour format: HH:mm:ss AM/PM or HH:mm AM/PM
      const time12Match = input.match(
        /^(\d{1,2}):(\d{2})(?::(\d{2}))?\s*(AM|PM|am|pm)$/i,
      )
      if (time12Match) {
        let hours = Number.parseInt(time12Match[1], 10)
        const minutes = Number.parseInt(time12Match[2], 10)
        const seconds = time12Match[3] ? Number.parseInt(time12Match[3], 10) : 0
        const period = time12Match[4].toUpperCase()

        if (
          hours >= 1 &&
          hours <= 12 &&
          minutes >= 0 &&
          minutes <= 59 &&
          seconds >= 0 &&
          seconds <= 59
        ) {
          // Convert to 24-hour format
          if (period === 'AM') {
            if (hours === 12) hours = 0
          } else if (hours !== 12) hours += 12
          return `${hours.toString().padStart(2, '0')}:${minutes.toString().padStart(2, '0')}:${seconds.toString().padStart(2, '0')}`
        }
      }

      return null // Invalid format
    },
    save() {
      this.$emit('update:modelValue', this.tempTime)
      this.inputValue = this.formatForDisplay(this.tempTime)
      this.menu = false
    },
    cancel() {
      this.tempTime = this.normalizeTime(this.modelValue) || '00:00:00'
      this.inputValue = this.formatForDisplay(this.modelValue)
      this.menu = false
    },
    // Normalize time to HH:mm:ss format (strips milliseconds if present)
    normalizeTime(time) {
      if (!time) return ''
      const parts = time.split(':')
      if (parts.length < 2) return time
      const hours = Number.parseInt(parts[0], 10)
      const minutes = Number.parseInt(parts[1], 10)
      // Strip milliseconds from seconds (e.g., "45.123" -> 45)
      const seconds = parts.length > 2 ? Number.parseInt(parts[2], 10) : 0
      if (
        Number.isNaN(hours) ||
        Number.isNaN(minutes) ||
        Number.isNaN(seconds)
      ) {
        return ''
      }
      return `${hours.toString().padStart(2, '0')}:${minutes.toString().padStart(2, '0')}:${seconds.toString().padStart(2, '0')}`
    },
    convertTo12Hour(time24) {
      if (!time24) return ''
      const parts = time24.split(':')
      if (parts.length < 2) return time24
      let hours = Number.parseInt(parts[0], 10)
      const minutes = Number.parseInt(parts[1], 10)
      // Strip milliseconds from seconds (e.g., "45.123" -> 45)
      const seconds = parts.length > 2 ? Number.parseInt(parts[2], 10) : 0
      // Validate all parts are valid numbers
      if (
        Number.isNaN(hours) ||
        Number.isNaN(minutes) ||
        Number.isNaN(seconds)
      ) {
        return time24 // Return original if parsing fails
      }
      const ampm = hours >= 12 ? 'PM' : 'AM'
      hours = hours % 12
      hours = hours ? hours : 12 // 0 should be 12
      const paddedHours = hours.toString().padStart(2, '0')
      const paddedMinutes = minutes.toString().padStart(2, '0')
      const paddedSeconds = seconds.toString().padStart(2, '0')
      return `${paddedHours}:${paddedMinutes}:${paddedSeconds} ${ampm}`
    },
  },
}
</script>

<style scoped>
.time-picker-card {
  background-color: var(--color-background-surface-default);
}
.time-picker-card :deep(.v-time-picker) {
  background-color: var(--color-background-surface-default);
}
.time-picker-card :deep(.v-time-picker-clock__container) {
  background-color: var(--color-background-surface-default);
}
.time-picker-card :deep(.v-time-picker-clock) {
  background-color: var(--color-background-base-default);
}
.time-picker-card :deep(.v-picker__header) {
  background-color: var(--color-background-surface-header);
}
.time-picker-card :deep(.v-picker-title) {
  background-color: var(--color-background-surface-header);
}
.cursor-pointer {
  cursor: pointer;
}
</style>
