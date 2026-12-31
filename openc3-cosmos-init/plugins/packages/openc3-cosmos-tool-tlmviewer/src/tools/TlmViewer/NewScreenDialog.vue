<!--
# Copyright 2026 OpenC3, Inc.
# All Rights Reserved.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
# See LICENSE.md for more details.
#
# This file may also be used under the terms of a commercial license
# if purchased from OpenC3, Inc.
-->

<template>
  <!-- Dialog for creating new screen -->
  <v-dialog v-model="show" persistent width="600" @keydown.esc="show = false">
    <v-card>
      <v-toolbar height="24">
        <v-spacer />
        <span>Create New Screen</span>
        <v-spacer />
        <v-btn
          icon="mdi-close-box"
          variant="text"
          density="compact"
          data-test="new-screen-close-icon"
          @click="show = false"
        />
      </v-toolbar>
      <v-card-text>
        <v-alert
          v-model="duplicateScreenAlert"
          type="error"
          closable
          density="compact"
        >
          Screen {{ newScreenName.toUpperCase() }} already exists!
        </v-alert>
        <v-row class="pt-3">
          <v-col> Screens must belong to a target. Select a target: </v-col>
        </v-row>
        <v-row density="compact">
          <v-col>
            <v-select
              v-model="selectedTarget"
              label="Select Target"
              :disabled="targets.length === 0"
              :items="targets"
              item-title="label"
              item-value="value"
              data-test="new-screen-target"
              @update:model-value="targetSelect"
            />
          </v-col>
        </v-row>

        <v-row density="compact">
          <v-col>
            Screens can be auto-generated based on an existing Packet. This
            creates a LABELVALUE line for every item in the packet. The screen
            can then be edited and customized.
          </v-col>
        </v-row>
        <v-row density="compact">
          <v-col> Leave this blank to start with a blank screen. </v-col>
        </v-row>
        <v-row density="compact">
          <v-col>
            <v-autocomplete
              v-model="selectedPacketName"
              label="New screen packet"
              hide-details
              density="compact"
              :items="packetNames"
              item-title="label"
              item-value="value"
              data-test="new-screen-packet"
            />
          </v-col>
        </v-row>
        <v-row density="compact">
          <v-col>
            <v-text-field
              v-model="newScreenName"
              flat
              autofocus
              clearable
              label="Screen Name (without .txt, use / for subdirectories)"
              :rules="[rules.required]"
              :error-messages="error"
              data-test="new-screen-name"
              @keyup="newScreenKeyup($event)"
            />
            <div v-if="newScreenSaving" class="pl-2">
              <v-progress-circular indeterminate color="primary" />
            </div>
          </v-col>
        </v-row>
      </v-card-text>
      <v-divider />
      <v-card-actions class="px-2">
        <v-spacer />
        <v-btn variant="outlined" @click="show = false"> Cancel </v-btn>
        <v-btn variant="flat" :disabled="!!error" @click="saveNewScreen">
          Save
        </v-btn>
      </v-card-actions>
    </v-card>
  </v-dialog>
</template>

<script>
import { OpenC3Api } from '@openc3/js-common/services'

export default {
  props: {
    modelValue: Boolean,
    target: {
      type: String,
      default: null,
    },
    screens: {
      type: Object,
      default: null,
    },
  },
  emits: ['update:modelValue', 'success'],
  data() {
    return {
      api: null,
      targets: [],
      newScreenSaving: false,
      newScreenName: '',
      duplicateScreenAlert: false,
      packetNames: [],
      selectedTarget: '',
      selectedPacketName: '',
      rules: {
        required: (value) => !!value || 'Required.',
      },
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
    existingScreens() {
      if (this.screens[this.selectedTarget]) {
        return this.screens[this.selectedTarget].join(', ')
      } else {
        return 'None'
      }
    },
    error: function () {
      const name = this.newScreenName
      // Empty is handled by the required rule
      if (!name) return null
      if (name.endsWith('*')) {
        return `${name} is not a valid filename. Must not end in '*'.`
      }
      // A '/' puts the screen in a subdirectory of screens/ (sub/foo) so each
      // part must be a real name: no empty, '.' or '..' parts
      if (
        name
          .split('/')
          .some((part) => part === '' || part === '.' || part === '..')
      ) {
        return `${name} is not a valid filename. Use '/' only between subdirectory and screen names.`
      }
      return null
    },
  },
  watch: {
    selectedPacketName: function (value) {
      if (value === 'BLANK') {
        this.newScreenName = ''
        this.duplicateScreenAlert = false
      } else {
        this.newScreenName = value.toLowerCase()
        if (
          this.screens[this.selectedTarget] &&
          this.screens[this.selectedTarget].indexOf(
            this.newScreenName.toUpperCase(),
          ) !== -1
        ) {
          this.duplicateScreenAlert = true
        } else {
          this.duplicateScreenAlert = false
        }
      }
    },
    newScreenName: function (value) {
      if (
        this.screens[this.selectedTarget] &&
        this.screens[this.selectedTarget].indexOf(value.toUpperCase()) !== -1
      ) {
        this.duplicateScreenAlert = true
      } else {
        this.duplicateScreenAlert = false
      }
    },
  },
  created() {
    this.api = new OpenC3Api()
    this.duplicateScreenAlert = false
    this.newScreenSaving = false
    this.selectedTarget = this.target
    this.api
      .get_target_names({ params: { scope: window.openc3Scope } })
      .then((targets) => {
        this.targets = targets.filter((item) => item !== 'UNKNOWN')
      })
    this.targetSelect(this.selectedTarget)
  },
  methods: {
    targetSelect(target) {
      this.selectedTarget = target
      this.api.get_all_tlm_names(this.selectedTarget).then((names) => {
        this.packetNames = names.map((name) => {
          return {
            label: name,
            value: name,
          }
        })
        this.packetNames.unshift({
          label: '[ BLANK ]',
          value: 'BLANK',
        })
      })
    },
    newScreenKeyup(event) {
      if (event.key === 'Enter') {
        this.saveNewScreen()
      }
    },
    saveNewScreen() {
      if (this.duplicateScreenAlert || !this.newScreenName || this.error) {
        return
      }
      this.newScreenSaving = true
      // Send the name as typed so a new subdirectory keeps its case. The
      // filename is lowercased on save and the name is shown in uppercase.
      this.$emit(
        'success',
        this.newScreenName,
        this.selectedPacketName,
        this.selectedTarget,
      )
    },
  },
}
</script>

<style scoped>
.v-alert {
  margin-bottom: 0px;
}
</style>
