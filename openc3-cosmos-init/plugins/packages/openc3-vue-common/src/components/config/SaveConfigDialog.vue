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
  <v-dialog v-model="show" persistent width="600" @keydown.esc="cancel">
    <v-card>
      <form @submit.prevent="success">
        <v-toolbar height="24">
          <v-spacer />
          <span>Save Configuration</span>
          <v-spacer />
        </v-toolbar>

        <v-card-text>
          <div class="mt-4 pa-3">
            <v-row density="compact">
              <v-text-field
                v-model="search"
                label="search"
                type="text"
                prepend-inner-icon="mdi-magnify"
                clearable
                variant="outlined"
                density="compact"
                clear-icon="mdi-close-circle-outline"
                single-line
                hide-details
                data-test="search"
              />
            </v-row>
            <v-data-table
              v-model="selectedRows"
              show-select
              select-strategy="single"
              item-value="configId"
              :search="search"
              :headers="headers"
              :items="configs"
              :items-per-page="5"
              :items-per-page-options="[5]"
              @click:row="($event, row) => selectRow(row)"
            >
              <template #item.actions="{ item }">
                <v-btn
                  class="mt-1"
                  icon="mdi-delete"
                  variant="text"
                  data-test="item-delete"
                  :disabled="deleting"
                  @click="deleteConfig(item)"
                />
              </template>
            </v-data-table>
            <v-row density="compact">
              <v-text-field
                v-model="configName"
                hide-details
                autofocus
                :disabled="!!selectedItem"
                label="Configuration Name"
                data-test="name-input-save-config-dialog"
              />
            </v-row>
            <v-row density="compact">
              <span v-show="error" class="ma-2 text-red" v-text="error" />
            </v-row>
          </div>
        </v-card-text>
        <v-card-actions class="px-2">
          <v-spacer />
          <v-btn variant="outlined" @click="cancel"> Cancel </v-btn>
          <v-btn
            variant="flat"
            type="submit"
            data-test="save-config-submit-btn"
            :disabled="!!error || deleting"
            @click.prevent="success"
          >
            Ok
          </v-btn>
        </v-card-actions>
      </form>
    </v-card>
  </v-dialog>
</template>

<script>
import { OpenC3Api } from '@openc3/js-common/services'

export default {
  props: {
    configKey: {
      type: String,
      default: null,
    },
    modelValue: Boolean, // modelValue is the default prop when using v-model
  },
  emits: ['update:modelValue', 'warning', 'success'],
  data() {
    return {
      configName: '',
      configs: [],
      deleting: false,
      headers: [
        {
          title: 'Configuration',
          value: 'config',
        },
        {
          title: 'Actions',
          value: 'actions',
          align: 'end',
          sortable: false,
        },
      ],
      search: null,
      selectedRows: [],
    }
  },
  computed: {
    selectedItem: function () {
      if (this.selectedRows.length) {
        return this.configs.find(
          (config) => config.configId === this.selectedRows[0],
        )
      }
      return null
    },
    error: function () {
      if (!this.configName) {
        return 'Config must have a name'
      }
      if (!/^[A-Za-z0-9_\-. ]+$/.test(this.configName)) {
        return 'Config name must only contain letters, numbers, hyphens, underscores, spaces, and periods'
      }
      return null
    },
    show: {
      get() {
        return this.modelValue
      },
      set(value) {
        this.$emit('update:modelValue', value) // update is the default event when using v-model
      },
    },
  },
  watch: {
    selectedItem: function (val) {
      if (val) {
        this.configName = val.config
      }
    },
  },
  mounted() {
    let configId = -1
    new OpenC3Api()
      .list_configs(this.configKey)
      .then((response) => {
        this.configs = response.map((config) => {
          configId += 1
          return { configId, config }
        })
      })
      .catch((error) => {
        this.$emit('warning', `Failed to connect to OpenC3. ${error}`)
      })
  },
  methods: {
    selectRow: function (row) {
      this.selectedRows = [row.item.configId]
    },
    success: function () {
      if (this.deleting) return
      this.$emit('success', this.configName)
      this.show = false
      this.search = null
      this.selectedRows = []
      this.configName = ''
    },
    cancel: function () {
      this.show = false
      this.search = null
      this.selectedRows = []
      this.configName = ''
    },
    deleteConfig: function (item) {
      this.$dialog
        .confirm(`Are you sure you want to delete: ${item.config}`, {
          okText: 'Delete',
          cancelText: 'Cancel',
        })
        .then(() => {
          this.deleting = true
          return new OpenC3Api().delete_config(this.configKey, item.config)
        })
        .then(() => {
          if (this.selectedItem?.config === item.config) {
            this.selectedRows = []
            this.configName = ''
          }
          const index = this.configs.indexOf(item)
          if (index >= 0) {
            this.configs.splice(index, 1)
          }
        })
        .catch((error) => {
          if (error !== true) {
            this.$emit(
              'warning',
              `Failed to delete config ${item.config} Error: ${error}`,
            )
          }
        })
        .finally(() => {
          this.deleting = false
        })
    },
  },
}
</script>
