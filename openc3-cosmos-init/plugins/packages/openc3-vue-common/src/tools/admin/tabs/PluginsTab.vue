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
    <v-row no-gutters align="center" class="px-2">
      <v-col class="pa-2 mt-2">
        <v-btn append-icon="mdi-store" @click="openStore">
          Browse Plugins
        </v-btn>
        <v-btn
          append-icon="mdi-radar"
          class="ml-2"
          data-test="discover-hardware"
          @click="showDiscover = true"
        >
          Discover Hardware
        </v-btn>
        <v-btn append-icon="mdi-paperclip" class="mx-2" @click="selectFile">
          Install From File
        </v-btn>
        <label for="plugin-file-input" class="d-none">Plugin file</label>
        <input
          id="plugin-file-input"
          ref="fileInput"
          accept=".gem"
          style="display: none"
          type="file"
          @change="fileChange"
        />
        <br />
        <p class="mt-2">
          Note: Use <v-icon> mdi-dots-horizontal </v-icon> in the Installed
          Plugins list to upgrade existing plugins
        </p>
      </v-col>
      <v-col class="ml-4 mr-2" cols="4">
        <rux-progress :value="progress" />
      </v-col>
    </v-row>
    <v-row no-gutters class="px-2">
      <v-col align="right" class="mr-2">
        <div>* indicates a modified plugin</div>
        <div>Click target link to download modifications</div>
      </v-col>
    </v-row>
    <v-divider />
    <!-- TODO This alert shows both success and failure. Make consistent with rest of OpenC3. -->
    <v-alert
      v-model="showAlert"
      closable
      :type="alertType"
      :text="alert"
      data-test="plugin-alert"
    />
    <v-list
      v-if="Object.keys(processes).length > 0"
      class="list"
      data-test="process-list"
    >
      <v-row no-gutters class="px-4">
        <v-col class="text-h5"> Process List </v-col>
        <v-col align="right">
          <!-- See openc3/lib/openc3/utilities/process_manager.rb CLEANUP_CYCLE_SECONDS -->
          <div>Showing last 10 min of activity</div>
        </v-col>
      </v-row>
      <div v-for="process in processes" :key="process.name">
        <v-list-item>
          <v-list-item-title>
            <span
              :class="process.state.toLowerCase()"
              v-text="
                `Processing ${process.process_type}: ${process.detail} - ${process.state}`
              "
            />
          </v-list-item-title>
          <v-list-item-subtitle>
            <span
              v-text="
                ' Updated At: ' +
                formatNanoseconds(process.updated_at, timeZone)
              "
            />
          </v-list-item-subtitle>

          <template #append>
            <v-progress-circular
              v-if="process.state === 'Running'"
              indeterminate
              color="primary"
            />
            <v-tooltip v-else :open-delay="600" location="top">
              <template #activator="{ props }">
                <v-btn
                  v-bind="props"
                  icon="mdi-eye"
                  variant="text"
                  aria-label="Show Output"
                  data-test="show-output"
                  @click="showOutput(process)"
                />
              </template>
              <span> Show Output </span>
            </v-tooltip>
          </template>
        </v-list-item>
        <v-divider />
      </div>
    </v-list>
    <v-row no-gutters class="px-4">
      <v-col class="text-h5"> Installed Plugins </v-col>
      <v-col class="v-col-auto">
        <v-switch
          v-model="showDefaultTools"
          label="Show Default Tools"
          density="compact"
          hide-details
          data-test="show-default-tools"
        />
      </v-col>
    </v-row>
    <plugin-list
      :plugins="plugins"
      :targets="targets"
      :show-default-tools="showDefaultTools"
      :script-versions-enabled="scriptVersionsEnabled"
      @edit="editPlugin"
      @upgrade="upgradePlugin"
      @migrate-to-uv="migrateToUv"
      @delete="deletePrompt"
    />
    <plugin-dialog
      v-if="showPluginDialog"
      v-model="showPluginDialog"
      :plugin-name="pluginName"
      :variables="variables"
      :plugin-txt="pluginTxt"
      :plugin-text="pluginText"
      :exclude-plugin="currentPlugin || pluginName"
      :installed="currentPlugin !== null || editingInstalled"
      :existing-plugin-txt="existingPluginTxt"
      :store-plugin-id="storePluginId"
      :store-version-id="storeVersionId"
      :min-cosmos-version="minCosmosVersion"
      :preset-variables="presetVariables"
      @callback="pluginCallback"
    />
    <discover-dialog
      v-if="showDiscover"
      v-model="showDiscover"
      @install="installDiscovered"
    />
    <modified-plugin-dialog
      v-if="showModifiedPluginDialog"
      v-model="showModifiedPluginDialog"
      :plugin="currentPlugin"
      :targets="pluginTargets(currentPlugin)"
      :plugin-hash="pluginHashTmp"
      :plugin-delete="pluginDelete"
      :version-history="scriptVersionsEnabled"
      @submit="modifiedSubmit"
    />
    <!-- <download-dialog v-model="showDownloadDialog" /> -->
    <simple-text-dialog
      v-model="showProcessOutput"
      title="Process Output"
      :text="processOutput"
    />
    <v-bottom-sheet v-model="showPluginStore" fullscreen>
      <plugin-store
        @close="() => (showPluginStore = false)"
        @trigger-install="(storeData) => upload(null, storeData)"
      />
    </v-bottom-sheet>
  </div>
</template>

<script>
import { Api, OpenC3Api } from '@openc3/js-common/services'
import { SimpleTextDialog } from '@/components'
import {
  DiscoverDialog,
  ModifiedPluginDialog,
  PluginDialog,
} from '@/tools/admin'
import { PluginList } from '@/tools/admin/tabs/plugins'
import { PluginStore } from '@/plugins/plugin-store'
import { TimeFilters } from '@/util'

export default {
  components: {
    DiscoverDialog,
    PluginDialog,
    PluginList,
    PluginStore,
    ModifiedPluginDialog,
    SimpleTextDialog,
  },
  mixins: [TimeFilters],
  data() {
    return {
      // Control state
      pluginName: null,
      variables: {},
      // Values for the plugin dialog to start with, from hardware discovery
      presetVariables: null,
      showDiscover: false,
      storePluginId: null,
      storeVersionId: null,
      minCosmosVersion: null,
      pluginTxt: '',
      pluginText: null,
      file: null,
      currentPlugin: null,
      // Editing an installed plugin's variables (which doesn't set currentPlugin)
      editingInstalled: false,
      pluginHashTmp: null,
      existingPluginTxt: null,
      progress: 0,
      pluginDelete: false,

      api: new OpenC3Api(),
      plugins: [],
      targets: {},
      processes: {},
      alert: '',
      alertType: 'success',
      showAlert: false,
      showDownloadDialog: false,
      showProcessOutput: false,
      processOutput: '',
      showPluginStore: false,
      showPluginDialog: false,
      showModifiedPluginDialog: false,
      showDefaultTools: false,
      // Enterprise Version History backend availability (OPENC3_VERSION_HISTORY_DIR
      // set, reported by /openc3-api/info). Gates per-plugin Export/Import History.
      scriptVersionsEnabled: false,
      timeZone: 'local',
    }
  },
  watch: {
    // watcher to reset the file input when the dialog is closed
    showPluginDialog: function (newValue, oldValue) {
      if (newValue === false) {
        this.editingInstalled = false
        this.file = null
        this.$refs.fileInput.value = null
        // Presets are only for the install hardware discovery started
        this.presetVariables = null
      }
    },
  },
  created() {
    this.api.update_plugin_store()
    this.api
      .get_setting('time_zone')
      .then((response) => {
        if (response) {
          this.timeZone = response
        }
      })
      .catch(() => {
        // Do nothing
      })
  },
  mounted() {
    this.update()
    this.updateProcesses()

    // Detect whether the Enterprise Version History backend is enabled
    // (OPENC3_VERSION_HISTORY_DIR set) so per-plugin Export/Import History
    // actions can be shown. The promise is kept so the upgrade flow can wait
    // for it before opening ModifiedPluginDialog, which picks its flow once.
    this.infoLoaded = Api.get('/openc3-api/info')
      .then((response) => {
        this.scriptVersionsEnabled = !!response.data?.script_versions
      })
      .catch(() => {
        this.scriptVersionsEnabled = false
      })

    // Handle going "back" from the plugin store
    // (idk why v-bottom-sheet's close-on-back prop isn't working)
    window.onpopstate = () => {
      if (this.showPluginStore) {
        this.showPluginStore = false
        history.go(1)
      }
    }
  },
  methods: {
    resetControlState: function () {
      this.pluginName = null
      this.variables = {}
      this.presetVariables = null
      this.storePluginId = null
      this.storeVersionId = null
      this.minCosmosVersion = null
      this.pluginTxt = ''
      this.pluginText = null
      this.file = null
      this.currentPlugin = null
      this.editingInstalled = false
      this.pluginHashTmp = null
      this.existingPluginTxt = null
      this.progress = 0
      this.pluginDelete = false
    },
    pluginTargets: function (plugin) {
      let result = []
      for (const target in this.targets) {
        if (this.targets[target]['plugin'] === plugin) {
          result.push(this.targets[target])
        }
      }
      return result
    },
    isModified: function (plugin) {
      return Object.entries(this.targets).some(([targetName, target]) => {
        return target['plugin'] === plugin && target['modified'] === true
      })
    },
    showOutput: function (process) {
      this.processOutput = process.output
      this.showProcessOutput = true
    },
    update: function () {
      Api.get('/openc3-api/plugins/all')
        .then((response) => {
          this.plugins = Object.entries(response.data).map(
            ([_, plugin]) => plugin,
          )
        })
        .catch(console.error)
      Api.get('/openc3-api/targets_modified')
        .then((response) => {
          this.targets = response.data
        })
        .catch(console.error)
    },
    updateProcesses: function () {
      Api.get('openc3-api/process_status/plugin_?substr=true')
        .then((response) => {
          this.processes = response.data
          if (Object.keys(this.processes).length > 0) {
            setTimeout(() => {
              this.updateProcesses()
              this.update()
            }, 5000)
          }
        })
        .catch(console.error)
    },
    upload: function (existing = null, storeData = null) {
      const method = existing ? 'put' : 'post'
      const path = existing
        ? `/openc3-api/plugins/${existing}`
        : '/openc3-api/plugins'
      const formData = new FormData()
      if (storeData?.gem) {
        // A plugin gem already in COSMOS
        formData.append('gem', storeData.gem)
      } else if (storeData === null) {
        formData.append('plugin', this.file, this.file.name)
      } else {
        formData.append('store_plugin_id', storeData.id)
        formData.append('store_version_id', storeData.version_id)
      }
      const promise = Api[method](path, {
        data: formData,
        headers: { 'Content-Type': 'multipart/form-data' },
        onUploadProgress: (progressEvent) => {
          let percentCompleted = Math.round(
            (progressEvent.loaded * 100) / progressEvent.total,
          )
          this.progress = percentCompleted
        },
      })
      promise
        .then((response) => {
          this.progress = 100
          this.alert = 'Uploaded file'
          this.alertType = 'success'
          this.showAlert = true
          setTimeout(() => {
            this.showAlert = false
          }, 5000)
          this.update()
          let existingPluginTxt = null
          if (response.data.existing_plugin_txt_lines !== undefined) {
            existingPluginTxt =
              response.data.existing_plugin_txt_lines.join('\n')
          }
          let pluginTxt = response.data.plugin_txt_lines.join('\n')
          this.pluginName = response.data.name
          this.variables = response.data.variables
          this.storePluginId = response.data.store_plugin_id
          this.storeVersionId = response.data.store_version_id
          this.minCosmosVersion = response.data.minimum_cosmos_version
          this.pluginTxt = pluginTxt
          this.pluginText = response.data.plugin_text
          this.existingPluginTxt = existingPluginTxt
          this.showPluginDialog = true
          this.file = undefined
        })
        .catch((error) => {
          this.currentPlugin = null
          this.file = undefined
          this.presetVariables = null
        })
    },
    pluginCallback: async function (pluginHash) {
      this.showPluginDialog = false
      if (this.currentPlugin !== null) {
        pluginHash['name'] = this.currentPlugin
      }
      this.pluginHashTmp = pluginHash
      if (this.isModified(this.currentPlugin)) {
        // The upgrade flow depends on scriptVersionsEnabled
        await this.infoLoaded
        this.pluginDelete = false
        this.showModifiedPluginDialog = true
      } else {
        this.pluginInstall()
      }
    },
    modifiedSubmit: async function (decision) {
      // Delete the modified files the user opted to remove (non-scripts on
      // upgrade, or all files when deleting the plugin), grouped per target
      // because the endpoint is target-scoped.
      const deleteFiles = decision.deleteFiles || []
      if (deleteFiles.length) {
        const byTarget = {}
        for (const fullName of deleteFiles) {
          const targetName = fullName.split('/')[0]
          byTarget[targetName] ||= []
          byTarget[targetName].push(fullName)
        }
        const deletePromises = Object.entries(byTarget).map(
          async ([targetName, files]) => {
            await Api.post(
              `/openc3-api/targets/${targetName}/delete_modified`,
              {
                data: { files },
              },
            )
          },
        )
        await Promise.all(deletePromises)
      }
      if (this.pluginDelete) {
        this.deletePlugin(this.currentPlugin)
      } else {
        // Script files taken from the plugin are versioned + their modified
        // shadow removed by the backend during install.
        this.pluginInstall(decision.installFromPlugin || [])
      }
    },
    pluginInstall: function (versionHistoryFiles = []) {
      const pluginHash = { ...this.pluginHashTmp }
      if (versionHistoryFiles.length) {
        pluginHash['version_history_files'] = versionHistoryFiles
      }
      Api.post(`/openc3-api/plugins/install/${this.pluginName}`, {
        data: {
          plugin_hash: JSON.stringify(pluginHash),
        },
      })
        .then((response) => {
          this.alert = `Started installing plugin ${this.pluginName} ...`
          this.alertType = 'success'
          this.showAlert = true
          this.currentPlugin = null
          this.file = undefined
          this.variables = {}
          this.pluginTxt = ''
          this.pluginText = null
          this.existingPluginTxt = null
          this.storePluginId = null
          this.storeVersionId = null
          setTimeout(() => {
            this.showAlert = false
            this.updateProcesses()
          }, 5000)
          this.update()
        })
        .catch(console.error)
    },
    editPlugin: function (plugin) {
      this.resetControlState()
      Api.get(`/openc3-api/plugins/${plugin}`)
        .then((response) => {
          let existingPluginTxt = null
          if (response.data.existing_plugin_txt_lines !== undefined) {
            existingPluginTxt =
              response.data.existing_plugin_txt_lines.join('\n')
          }
          this.pluginName = response.data.name
          this.variables = response.data.variables
          this.storePluginId = response.data.store_plugin_id
          this.storeVersionId = response.data.store_version_id
          this.pluginTxt = response.data.plugin_txt_lines.join('\n')
          this.pluginText = response.data.plugin_text
          this.existingPluginTxt = existingPluginTxt
          this.editingInstalled = true
          this.showPluginDialog = true
        })
        .catch(console.error)
    },
    deletePrompt: function (plugin) {
      this.resetControlState()
      this.$dialog
        .confirm(`Are you sure you want to remove: ${plugin}`, {
          okText: 'Delete',
          cancelText: 'Cancel',
        })
        .then((dialog) => {
          if (this.isModified(plugin)) {
            this.currentPlugin = plugin
            this.pluginDelete = true
            this.showModifiedPluginDialog = true
          } else {
            this.deletePlugin(plugin)
          }
        })
    },
    deletePlugin: function (plugin) {
      this.alert = `Removing plugin ${plugin} ...`
      this.alertType = 'success'
      this.showAlert = true
      Api.delete(`/openc3-api/plugins/${plugin}`)
        .then((response) => {
          setTimeout(() => {
            this.showAlert = false
            this.updateProcesses()
          }, 5000)
        })
        .catch(console.error)
      this.update()
    },
    migrateToUv: async function (plugin) {
      try {
        await this.$dialog.confirm(
          `Migrate plugin ${plugin} to a per-plugin UV virtual environment?`,
          {
            okText: 'Migrate',
            cancelText: 'Cancel',
          },
        )
        try {
          await Api.post(`/openc3-api/plugins/${plugin}/migrate_to_uv`)
          this.alert = `Started migrating plugin ${plugin} to UV ...`
          this.alertType = 'success'
          this.showAlert = true
          setTimeout(() => {
            this.showAlert = false
            this.updateProcesses()
          }, 5000)
        } catch (error) {
          console.error(error)
        }
      } catch {
        // user cancelled, do nothing
      }
    },
    upgradePlugin(plugin) {
      this.resetControlState()
      this.currentPlugin = plugin
      this.$refs.fileInput.click()
    },
    selectFile() {
      this.resetControlState()
      this.$refs.fileInput.click()
    },
    fileChange(event) {
      const files = event.target.files
      if (files.length > 0) {
        this.file = files[0]
        if (this.currentPlugin !== null) {
          if (
            this.file.name.split('.gem')[0] ==
            this.currentPlugin.split('.gem')[0]
          ) {
            this.$dialog
              .confirm(
                `The new gem ${this.file.name} appears to be identical to the existing ${this.currentPlugin}. Install?`,
                {
                  okText: 'Ok',
                  cancelText: 'Cancel',
                },
              )
              .then(() => {
                this.upload(this.currentPlugin)
              })
              .catch((error) => {
                // do nothing
              })
          } else {
            // Split up the gem name to determine if this is an upgrade
            // or mistakenly trying to install a different gem
            // Gems are named like openc3-cosmos-demo-5.3.2.gem or
            // openc3-cosmos-pw-test-1.0.0.20230213074527.gem
            // So split on - and match everything until the first .
            let parts = this.file.name.split('-')
            let i = parts.findIndex((x) => x.includes('.'))
            let newName = parts.slice(0, i).join('-')
            parts = this.currentPlugin.split('-')
            i = parts.findIndex((x) => x.includes('.'))
            let existingName = parts.slice(0, i).join('-')
            if (newName !== existingName) {
              this.$dialog
                .confirm(
                  `The new gem base name ${newName} doesn't match the existing ${existingName}. Install?`,
                  {
                    okText: 'Ok',
                    cancelText: 'Cancel',
                  },
                )
                .then(() => {
                  this.upload(this.currentPlugin)
                })
            } else {
              this.upload(this.currentPlugin)
            }
          }
        } else {
          this.upload()
        }
      } else {
        // Reset the input element
        this.$refs.fileInput.value = null
      }
    },
    // Install a plugin hardware discovery proposed, starting with the device it found
    installDiscovered(candidate) {
      // Start a fresh install so a cancelled upgrade's plugin isn't replaced
      this.resetControlState()
      this.presetVariables = candidate.variables
      if (candidate.source === 'store') {
        this.upload(null, {
          id: candidate.store_id,
          version_id: candidate.store_version_id,
        })
      } else {
        this.upload(null, { gem: candidate.gem })
      }
    },
    openStore() {
      this.resetControlState()
      this.showPluginStore = true
    },
  },
}
</script>

<style scoped>
.crashed {
  color: red;
}
.list {
  background-color: var(--color-background-surface-default) !important;
  overflow-x: hidden;
}
</style>
