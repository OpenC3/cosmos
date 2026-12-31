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
    <v-row no-gutters class="px-2 align-center">
      <v-col class="pa-2 mt-2">
        <v-btn @click="selectFile">Install Package</v-btn>
        <label for="package-file-input" class="d-none">Package file</label>
        <input
          id="package-file-input"
          ref="fileInput"
          style="display: none"
          type="file"
          @change="fileChange"
        />
      </v-col>
      <v-col class="ml-4 mr-2" cols="4">
        <rux-progress :value="progress"></rux-progress>
      </v-col>
    </v-row>
    <v-list
      v-if="Object.keys(processes).length > 0"
      class="list"
      data-test="process-list"
    >
      <v-row no-gutters class="px-4">
        <v-col class="text-title-large">Process List</v-col>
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

          <template v-if="process.state !== 'Running'" #append>
            <v-tooltip :open-delay="600" location="top">
              <template #activator="{ props }">
                <v-btn
                  v-bind="props"
                  icon="mdi-eye"
                  variant="text"
                  aria-label="Show Output"
                  @click="showOutput(process)"
                />
              </template>
              <span>Show Output</span>
            </v-tooltip>
          </template>
        </v-list-item>
        <v-divider />
      </div>
    </v-list>
    <v-list class="list" data-test="packageList">
      <v-row class="px-4"
        ><v-col class="text-title-large">Ruby Gems</v-col></v-row
      >
      <div v-for="(gem, index) in gems" :key="index">
        <v-list-item>
          <v-list-item-title>{{ gem }}</v-list-item-title>

          <template #append>
            <v-btn
              icon="mdi-delete"
              variant="text"
              aria-label="Delete Ruby Gem"
              @click="deletePackage(gem)"
            />
          </template>
        </v-list-item>
        <v-divider />
      </div>
      <v-row class="px-4"
        ><v-col class="text-title-large">Python Packages</v-col></v-row
      >
      <div v-for="pluginName in orderedPluginNames" :key="pluginName">
        <v-list-subheader
          class="font-weight-bold plugin-header"
          @click="togglePlugin(pluginName)"
        >
          <v-icon size="small" class="mr-1">
            {{
              expandedPlugins[pluginName]
                ? 'mdi-chevron-down'
                : 'mdi-chevron-right'
            }}
          </v-icon>
          {{ formatPluginName(pluginName) }}
          ({{ python[pluginName].length }}) [{{ venvPath(pluginName) }}]
        </v-list-subheader>
        <div v-if="expandedPlugins[pluginName]">
          <div
            v-for="(pkg, index) in formattedPackages(
              pluginName,
              python[pluginName],
            )"
            :key="`${pluginName}-${index}`"
          >
            <v-list-item class="pl-8">
              <v-list-item-title>{{ pkg }}</v-list-item-title>

              <template
                v-if="pluginName !== 'cached' && pluginName !== 'shared'"
                #append
              >
                <v-btn
                  icon="mdi-delete"
                  variant="text"
                  aria-label="Delete Python Package"
                  @click="deletePythonPackage(pkg, pluginName)"
                />
              </template>
            </v-list-item>
            <v-divider />
          </div>
        </div>
      </div>
    </v-list>
    <download-dialog v-model="showDownloadDialog" />
    <simple-text-dialog
      v-model="showProcessOutput"
      title="Process Output"
      :text="processOutput"
    />
    <v-dialog v-model="showPluginSelect" max-width="500" persistent>
      <v-card>
        <v-card-title>Select Plugin Environment</v-card-title>
        <v-card-text>
          <v-select
            v-model="selectedPlugin"
            :items="dialogTargets"
            label="Install into python venv"
            density="comfortable"
            data-test="python-venv-select"
          />
          <v-alert
            v-if="sharedConflicts.length > 0"
            type="warning"
            variant="tonal"
            density="compact"
            data-test="python-system-conflict"
          >
            The system environment already has {{ sharedConflictSummary }}.
            System packages can't be upgraded or replaced from the shared
            folder: the system environment comes first on the Python path, so
            the shared copy is never imported.
            <template v-if="pythonVenvOptions.length > 0">
              Select a plugin venv to use the uploaded version.
            </template>
          </v-alert>
          <v-alert
            v-if="sharedUnchecked"
            type="info"
            variant="tonal"
            density="compact"
            data-test="python-system-unchecked"
          >
            The system package list didn't load, so this upload wasn't checked
            against it. The shared folder can't upgrade or replace a package the
            system environment already has.
          </v-alert>
        </v-card-text>
        <v-card-actions>
          <v-spacer />
          <v-btn variant="text" @click="cancelPluginSelect">Cancel</v-btn>
          <v-btn
            color="primary"
            variant="flat"
            :disabled="!selectedPlugin"
            @click="confirmPluginInstall"
          >
            OK
          </v-btn>
        </v-card-actions>
      </v-card>
    </v-dialog>
  </div>
</template>

<script>
import { Api, OpenC3Api } from '@openc3/js-common/services'
import { SimpleTextDialog } from '@/components'
import { DownloadDialog } from '@/tools/admin'
import { TimeFilters } from '@/util'
import {
  CACHED_VENV,
  SHARED_VENV,
  conflictsForTarget,
  pluginVenvNames,
  uploadPlan,
  uploadPluginParam,
  wheelInstallTargets,
} from './pythonVenvTargets.js'

export default {
  components: {
    DownloadDialog,
    SimpleTextDialog,
  },
  mixins: [TimeFilters],
  data() {
    return {
      showDownloadDialog: false,
      showProcessOutput: false,
      processOutput: '',
      files: [],
      loadingPackage: false,
      progress: 0,
      gems: [],
      python: {},
      // null until /openc3-api/packages/system loads
      systemPackages: null,
      pythonTrees: {},
      expandedPlugins: {},
      processes: {},
      timeZone: 'local',
      showPluginSelect: false,
      selectedPlugin: null,
      pendingFiles: null,
      pendingConflicts: [],
      pendingUnchecked: false,
      dialogTargets: [],
    }
  },
  computed: {
    pythonVenvOptions() {
      return wheelInstallTargets(this.python)
    },
    sharedConflicts() {
      return conflictsForTarget(this.selectedPlugin, this.pendingConflicts)
    },
    sharedUnchecked() {
      return this.pendingUnchecked && this.selectedPlugin === SHARED_VENV
    },
    // e.g. "requests 2.32.3 (uploading 2.34.2)"
    sharedConflictSummary() {
      return this.sharedConflicts
        .map((c) => `${c.name} ${c.systemVersion} (uploading ${c.version})`)
        .join(', ')
    },
    orderedPluginNames() {
      const names = Object.keys(this.python)
      // Cached first, then plugin venvs sorted, then shared last
      const cached = names.filter((k) => k === CACHED_VENV)
      const shared = names.filter((k) => k === SHARED_VENV)
      return [...cached, ...pluginVenvNames(this.python), ...shared]
    },
  },
  created() {
    new OpenC3Api()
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
  },
  methods: {
    showOutput: function (process) {
      this.processOutput = process.output
      this.showProcessOutput = true
    },
    update() {
      Api.get('/openc3-api/packages')
        .then((response) => {
          this.gems = response.data.ruby
          this.python = response.data.python
        })
        .catch(console.error)
      this.loadSystemPackages().catch(console.error)
      Api.get('/openc3-api/packages/trees')
        .then((response) => {
          this.pythonTrees = response.data
        })
        .catch(console.error)
    },
    updateProcesses: function () {
      Api.get('/openc3-api/process_status/package_?substr=true')
        .then((response) => {
          this.processes = response.data
          if (Object.keys(this.processes).length > 0) {
            // process_manager.rb script operates on a 5 second cycle
            setTimeout(() => {
              this.updateProcesses()
              this.update()
            }, 2500)
          }
        })
        .catch(console.error)
    },
    selectFile() {
      this.progress = 0
      this.$refs.fileInput.click()
    },
    // Leaves systemPackages null when the request fails
    loadSystemPackages() {
      return Api.get('/openc3-api/packages/system')
        .then((response) => {
          this.systemPackages = response.data
        })
        .catch(console.error)
    },
    async fileChange(event) {
      const files = event.target.files
      if (files.length > 0) {
        // A file picked before the list arrived, or after its request failed,
        // must still be checked against the system packages
        if (this.systemPackages === null) {
          await this.loadSystemPackages()
        }
        const plan = uploadPlan(
          [...files].map((f) => f.name),
          this.python,
          this.systemPackages,
        )
        if (plan.open) {
          this.pendingFiles = files
          this.pendingConflicts = plan.conflicts
          this.pendingUnchecked = plan.unchecked
          this.dialogTargets = plan.targets
          this.selectedPlugin = plan.selected
          this.showPluginSelect = true
        } else {
          this.uploadFiles(files)
        }
      }
    },
    uploadFiles(files, plugin = null) {
      this.loadingPackage = true
      const promises = [...files].map((file) => {
        const formData = new FormData()
        formData.append('package', file, file.name)
        if (plugin && !file.name.endsWith('.gem')) {
          formData.append('plugin', plugin)
        }
        return Api.post('/openc3-api/packages', {
          data: formData,
          headers: { 'Content-Type': 'multipart/form-data' },
          onUploadProgress: (progressEvent) => {
            let percentCompleted = Math.round(
              (progressEvent.loaded * 100) / progressEvent.total,
            )
            this.progress = percentCompleted
          },
        })
      })
      Promise.all(promises)
        .then((responses) => {
          this.$notify.normal({
            body: `Uploaded ${responses.length} package${
              responses.length > 1 ? 's' : ''
            }`,
          })
          this.loadingPackage = false
          this.files = []
          setTimeout(() => {
            this.updateProcesses()
          }, 2500)
        })
        .catch((error) => {
          this.loadingPackage = false
        })
    },
    confirmPluginInstall() {
      const files = this.pendingFiles
      const plugin = uploadPluginParam(this.selectedPlugin)
      this.showPluginSelect = false
      this.pendingFiles = null
      this.pendingConflicts = []
      this.pendingUnchecked = false
      this.uploadFiles(files, plugin)
    },
    cancelPluginSelect() {
      this.showPluginSelect = false
      this.pendingFiles = null
      this.pendingConflicts = []
      this.pendingUnchecked = false
      this.selectedPlugin = null
      this.$refs.fileInput.value = ''
    },
    togglePlugin(pluginName) {
      this.expandedPlugins[pluginName] = !this.expandedPlugins[pluginName]
    },
    formattedPackages(pluginName, packages) {
      if (this.pythonTrees[pluginName]) {
        return this.parseTreeOutput(this.pythonTrees[pluginName])
      }
      return packages.map((pkg) => this.formatPackageName(pkg))
    },
    formatPackageName(pkg) {
      // Transform dist-info format "numpy-2.4.4" to pip format "numpy==2.4.4"
      const match = pkg.match(/^(.+?)-(\d.*)$/)
      if (match) {
        return `${match[1]}==${match[2]}`
      }
      return pkg
    },
    parseTreeOutput(treeText) {
      // Parse "uv pip list" output, skip header lines, return name==version strings
      const lines = treeText.split('\n')
      const packages = []
      for (const line of lines) {
        const trimmed = line.trim()
        if (
          !trimmed ||
          trimmed.startsWith('Package') ||
          trimmed.startsWith('---')
        ) {
          continue
        }
        const parts = trimmed.split(/\s+/)
        if (parts.length >= 2) {
          packages.push(`${parts[0]}==${parts[1]}`)
        }
      }
      return packages
    },
    formatPluginName(name) {
      if (name === 'cached') {
        return 'Cached'
      }
      if (name === 'shared') {
        return 'Shared'
      }
      // Strip the sanitized version/counter suffix for readability
      // e.g. "openc3-cosmos-demo-7_1_1_pre_beta0_gem__0" -> "openc3-cosmos-demo"
      return name.replace(/-\d[\d_a-z]*_gem__\d+$/, '').replace(/__\d+$/, '')
    },
    venvPath(pluginName) {
      if (pluginName === 'cached') {
        return '/gems/uv'
      }
      if (pluginName === 'shared') {
        return '/gems/python_packages'
      }
      return `/gems/plugin_venvs/${pluginName}/.venv`
    },
    confirmAndDeletePackage(displayName, deleteUrl) {
      this.$dialog
        .confirm(`Are you sure you want to remove: ${displayName}`, {
          okText: 'Delete',
          cancelText: 'Cancel',
        })
        .then(() => Api.delete(deleteUrl))
        .then(() => {
          this.$notify.normal({
            body: `Removed package ${displayName}`,
          })
          setTimeout(() => {
            this.updateProcesses()
          }, 2500)
        })
        .catch((error) => {
          // Dialog cancel also triggers catch, only notify on actual errors
          if (error) {
            this.$notify.serious({
              body: `Failed to remove package ${displayName}`,
            })
          }
        })
    },
    deletePackage(pkg) {
      this.confirmAndDeletePackage(pkg, `/openc3-api/packages/${pkg}`)
    },
    deletePythonPackage(formattedPkg, pluginName) {
      // Convert display format "name==version" to dist-info format "name-version"
      const rawPkg = formattedPkg.replace('==', '-')
      this.confirmAndDeletePackage(
        formattedPkg,
        `/openc3-api/packages/${rawPkg}?plugin=${pluginName}`,
      )
    },
  },
}
</script>

<style scoped>
.list {
  background-color: var(--color-background-surface-default) !important;
  overflow-x: hidden;
}
.plugin-header {
  cursor: pointer;
  user-select: none;
}
</style>
