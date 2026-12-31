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
  <v-card>
    <v-card-title>Classification Banner Settings</v-card-title>
    <v-alert v-model="errorLoading" type="error" closable density="compact">
      Error loading previous configuration due to {{ errorText }}
    </v-alert>
    <v-alert v-model="errorSaving" type="error" closable density="compact">
      Error saving due to {{ errorText }}
    </v-alert>
    <v-alert v-model="successSaving" type="success" closable density="compact">
      Saved! (Refresh the page to see changes)
    </v-alert>
    <v-card-text class="pb-0">
      <v-row density="compact">
        <v-col>
          <v-text-field
            v-model="text"
            label="Text"
            :disabled="settingsLoading"
            data-test="classification-banner-text"
          />
        </v-col>
      </v-row>
      <v-row density="compact">
        <v-col>
          <v-select
            v-model="selectedBackgroundColor"
            label="Background color"
            :items="colors"
            item-title="text"
            :disabled="settingsLoading"
            data-test="classification-banner-background-color"
          >
            <template v-if="selectedBackgroundColor" #prepend-inner>
              <v-icon :color="selectedBackgroundColor"> mdi-square </v-icon>
            </template>
            <template #item="{ props, internalItem: item }">
              <v-list-item v-bind="props" :value="item.text">
                <template #prepend>
                  <v-icon v-if="item.value" :color="item.value">
                    mdi-square
                  </v-icon>
                </template>
              </v-list-item>
            </template>
          </v-select>
        </v-col>
        <v-col>
          <v-text-field
            v-model="customBackgroundColor"
            label="Custom background color"
            :hint="customColorHint"
            :disabled="settingsLoading || selectedBackgroundColor !== false"
            :rules="[rules.customColor]"
            data-test="classification-banner-custom-background-color"
          >
            <template #prepend-inner>
              <v-icon
                v-show="!selectedBackgroundColor"
                :color="customBackgroundColor"
              >
                mdi-square
              </v-icon>
            </template>
          </v-text-field>
        </v-col>
        <v-col>
          <v-select
            v-model="selectedFontColor"
            label="Font color"
            :items="colors"
            item-title="text"
            :disabled="settingsLoading"
            data-test="classification-banner-font-color"
          >
            <template v-if="selectedFontColor" #prepend-inner>
              <v-icon v-show="selectedFontColor" :color="selectedFontColor">
                mdi-square
              </v-icon>
            </template>
            <template #item="{ props, internalItem: item }">
              <v-list-item v-bind="props" :value="item.text">
                <template #prepend>
                  <v-icon v-if="item.value" :color="item.value">
                    mdi-square
                  </v-icon>
                </template>
              </v-list-item>
            </template>
          </v-select>
        </v-col>
        <v-col>
          <v-text-field
            v-model="customFontColor"
            label="Custom font color"
            :hint="customColorHint"
            :disabled="settingsLoading || selectedFontColor !== false"
            :rules="[rules.customColor]"
            data-test="classification-banner-custom-font-color"
          >
            <template #prepend-inner>
              <v-icon v-show="!selectedFontColor" :color="customFontColor">
                mdi-square
              </v-icon>
            </template>
          </v-text-field>
        </v-col>
      </v-row>
      <v-row density="compact">
        <v-col>
          <v-switch
            v-model="displayTopBanner"
            label="Display top banner"
            color="primary"
            :disabled="settingsLoading"
            data-test="display-top-banner"
          />
        </v-col>
        <v-col>
          <v-number-input
            v-model="topHeight"
            control-variant="stacked"
            label="Top height"
            :disabled="settingsLoading || !displayTopBanner"
            suffix="px"
            data-test="classification-banner-top-height"
          />
        </v-col>
        <v-col>
          <v-switch
            v-model="displayBottomBanner"
            label="Display bottom banner"
            color="primary"
            :disabled="settingsLoading"
            data-test="display-bottom-banner"
          />
        </v-col>
        <v-col>
          <v-number-input
            v-model="bottomHeight"
            control-variant="stacked"
            label="Bottom height"
            :disabled="settingsLoading || !displayBottomBanner"
            suffix="px"
            data-test="classification-banner-bottom-height"
          />
        </v-col>
      </v-row>
    </v-card-text>
    <v-card-actions>
      <v-btn
        :disabled="!formValid"
        color="success"
        variant="text"
        data-test="save-classification-banner"
        @click="save"
      >
        Save
      </v-btn>
    </v-card-actions>
  </v-card>
</template>

<script>
import Settings from './settings.js'

const settingName = 'classification_banner'
export default {
  mixins: [Settings],
  data() {
    return {
      text: '',
      displayTopBanner: false,
      displayBottomBanner: false,
      topHeight: 0,
      bottomHeight: 0,
      selectedBackgroundColor: 'red',
      customBackgroundColor: '',
      selectedFontColor: 'white',
      customFontColor: '',
      customColorHint: 'Enter a 3 or 6-digit hex color code',
      colors: [
        {
          text: 'Yellow',
          value: 'yellow',
        },
        {
          text: 'Orange',
          value: 'orange',
        },
        {
          text: 'Red',
          value: 'red',
        },
        {
          text: 'Purple',
          value: 'purple',
        },
        {
          text: 'Blue',
          value: 'blue',
        },
        {
          text: 'Green',
          value: 'green',
        },
        {
          text: 'Black',
          value: 'black',
        },
        {
          text: 'White',
          value: 'white',
        },
        {
          text: 'Custom',
          value: false,
        },
      ],
      rules: {
        customColor: (value) => {
          return (
            /^#(?:[0-9a-fA-F]{3}){1,2}$/.test(value) || this.customColorHint
          )
        },
      },
    }
  },
  computed: {
    saveObj: function () {
      return JSON.stringify({
        text: this.text,
        fontColor: this.selectedFontColor || this.customFontColor,
        backgroundColor:
          this.selectedBackgroundColor || this.customBackgroundColor,
        topHeight: this.displayTopBanner ? this.topHeight : 0,
        bottomHeight: this.displayBottomBanner ? this.bottomHeight : 0,
      })
    },
    formValid: function () {
      return (
        (this.selectedFontColor ||
          this.rules.customColor(this.customFontColor) === true) &&
        (this.selectedBackgroundColor ||
          this.rules.customColor(this.customBackgroundColor) === true)
      )
    },
  },
  watch: {
    displayTopBanner: function (val) {
      this.topHeight = val ? this.topHeight || 20 : 0
    },
    displayBottomBanner: function (val) {
      this.bottomHeight = val ? this.bottomHeight || 20 : 0
    },
    customFontColor: function (val) {
      if (val?.length && !val.startsWith('#')) {
        this.customFontColor = `#${val}`
      }
    },
    customBackgroundColor: function (val) {
      if (val?.length && !val.startsWith('#')) {
        this.customBackgroundColor = `#${val}`
      }
    },
  },
  created() {
    this.loadSetting(settingName)
  },
  methods: {
    save() {
      this.saveSetting(settingName, this.saveObj)
    },
    parseSetting: function (response) {
      if (response) {
        let parsed
        try {
          parsed = JSON.parse(response)
        } catch (error) {
          // Surface it in the existing load error alert and keep the defaults,
          // so the form is still editable and saving replaces the bad value.
          this.errorText = `the stored value is not valid JSON (${error.message})`
          this.errorLoading = true
          return
        }
        // Every key falls back to its data() default because the stored value
        // isn't always one this page wrote: OPENC3_SETTING_CLASSIFICATION_BANNER
        // seeds it at deploy time and a hand-written blob like {"text":"FOOBAR"}
        // omits most keys. Assigning undefined to a color left formValid false
        // with no invalid field to fix, so Save stayed disabled forever and the
        // banner could not be edited at all.
        this.text = parsed.text || ''
        this.topHeight = parsed.topHeight || 0
        this.bottomHeight = parsed.bottomHeight || 0
        this.displayTopBanner = this.topHeight !== 0
        this.displayBottomBanner = this.bottomHeight !== 0
        if (parsed.backgroundColor?.startsWith('#')) {
          this.customBackgroundColor = parsed.backgroundColor
          this.selectedBackgroundColor = false
        } else {
          this.selectedBackgroundColor = parsed.backgroundColor || 'red'
        }
        if (parsed.fontColor?.startsWith('#')) {
          this.customFontColor = parsed.fontColor
          this.selectedFontColor = false
        } else {
          this.selectedFontColor = parsed.fontColor || 'white'
        }
      }
    },
  },
}
</script>
