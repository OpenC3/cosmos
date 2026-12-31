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
    <v-alert v-model="showAlert" closable :type="alertType">{{
      alert
    }}</v-alert>
    <div class="text-body-small text-medium-emphasis mt-2 mb-2 ml-4">
      <template v-if="hasServiceFilter && filteredServiceCount === 0">
        No microservices match filter (showing 0 / {{ totalServiceCount }})
      </template>
      <template v-else-if="hasServiceFilter">
        Showing {{ filteredServiceCount }} /
        {{ totalServiceCount }} microservices
      </template>
      <template v-else> {{ totalServiceCount }} microservices </template>
    </div>
    <v-row v-if="hasServiceFilter" class="ml-1 mb-1">
      <v-col cols="auto">
        <v-btn
          color="primary"
          prepend-icon="mdi-filter-off"
          aria-label="Filter applied. Click to clear filter and show all services."
          @click="clearServiceFilter"
        >
          Show All
        </v-btn>
      </v-col>
      <v-col cols="auto">
        <v-btn
          color="warning"
          prepend-icon="mdi-refresh"
          :disabled="restartableMicroservices.length === 0"
          @click="bulkRestartServices"
        >
          Restart All
        </v-btn>
      </v-col>
      <v-col cols="auto">
        <v-btn
          color="error"
          prepend-icon="mdi-stop"
          :disabled="filteredServiceCount === 0"
          @click="bulkStopServices"
        >
          Stop All
        </v-btn>
      </v-col>
    </v-row>
    <v-list class="list" data-test="microserviceList">
      <div v-for="row in rows" :key="row.key">
        <v-list-item
          v-if="row.type === 'group'"
          data-test="microservice-group"
          :style="indent(0)"
        >
          <template #prepend>
            <div class="toggle-cell">
              <v-btn
                :icon="row.collapsed ? 'mdi-chevron-right' : 'mdi-chevron-down'"
                :aria-label="
                  row.collapsed
                    ? `Expand microservice group ${row.name}`
                    : `Collapse microservice group ${row.name}`
                "
                variant="text"
                size="small"
                @click="toggleCollapsed(row.key)"
              />
            </div>
          </template>
          <v-list-item-title>
            Microservice Group: {{ row.name }}
          </v-list-item-title>
          <v-list-item-subtitle>
            Scope: {{ row.scope }}, {{ row.count }} microservices in the group's
            shared processes
          </v-list-item-subtitle>
        </v-list-item>
        <v-list-item v-else :style="indent(row.depth)">
          <!-- Every row reserves the toggle column so titles line up -->
          <template v-if="hasToggles" #prepend>
            <div class="toggle-cell">
              <v-btn
                v-if="row.childCount > 0"
                :icon="row.collapsed ? 'mdi-chevron-right' : 'mdi-chevron-down'"
                :aria-label="
                  row.collapsed
                    ? `Expand ${row.microservice.name}`
                    : `Collapse ${row.microservice.name}`
                "
                variant="text"
                size="small"
                @click="toggleCollapsed(row.key)"
              />
            </div>
          </template>
          <v-list-item-title>{{ row.microservice.name }}</v-list-item-title>
          <v-list-item-subtitle
            v-if="microservice_status[row.microservice.name]"
          >
            Updated:
            {{
              formatNanoseconds(
                microservice_status[row.microservice.name].updated_at,
                timeZone,
              )
            }}, Enabled:
            {{ isEnabled(row.microservice.name) ? 'True' : 'False' }}, Count:
            {{ microservice_status[row.microservice.name].count }}
          </v-list-item-subtitle>
          <template #append>
            <v-btn
              v-show="microservice_status[row.microservice.name]?.error"
              icon="mdi-alert"
              variant="text"
              @click="showMicroserviceError(row.microservice.name)"
            />
            <v-tooltip
              v-if="row.microservice.shared_resource"
              :text="sharedResourceTooltip(row.microservice)"
              location="top"
            >
              <template #activator="{ props }">
                <v-chip
                  v-bind="props"
                  :color="isDormant(row.microservice) ? 'grey' : 'primary'"
                  size="small"
                  label
                  class="mr-2"
                  prepend-icon="mdi-share-variant"
                  data-test="shared-resource-chip"
                >
                  {{ row.microservice.shared_resource }}:
                  {{ sharedResourceText(row.microservice) }}
                </v-chip>
              </template>
            </v-tooltip>
            <v-chip
              v-if="microservice_status[row.microservice.name]"
              :color="getStateColor(row.microservice.name)"
              size="small"
              label
            >
              {{ getStateText(row.microservice.name) }}
            </v-chip>
            <v-tooltip
              v-if="isDormant(row.microservice)"
              :text="`Make ${row.microservice.shared_resource} active in this scope`"
              location="top"
            >
              <template #activator="{ props }">
                <v-btn
                  v-bind="props"
                  aria-label="Activate Shared Resource Here"
                  icon="mdi-swap-horizontal"
                  variant="text"
                  :disabled="
                    sharedResources[row.microservice.shared_resource]?.state ===
                    'RELEASING'
                  "
                  data-test="activate-shared-resource"
                  @click="activateSharedResource(row.microservice)"
                />
              </template>
            </v-tooltip>
            <v-tooltip
              v-else
              :text="isEnabled(row.microservice.name) ? 'Restart' : 'Start'"
              location="top"
            >
              <template #activator="{ props }">
                <v-btn
                  v-bind="props"
                  :aria-label="
                    isEnabled(row.microservice.name)
                      ? 'Restart Microservice'
                      : 'Start Microservice'
                  "
                  :icon="
                    isRestarting(row.microservice.name) ||
                    isStarting(row.microservice.name)
                      ? 'mdi-loading'
                      : isEnabled(row.microservice.name)
                        ? 'mdi-refresh'
                        : 'mdi-play'
                  "
                  :class="{
                    'rotating-icon':
                      isRestarting(row.microservice.name) ||
                      isStarting(row.microservice.name),
                  }"
                  variant="text"
                  :disabled="isOperationInProgress(row.microservice.name)"
                  @click="restartMicroservice(row.microservice.name)"
                />
              </template>
            </v-tooltip>
            <v-tooltip text="Stop" location="top">
              <template #activator="{ props }">
                <v-btn
                  v-bind="props"
                  aria-label="Stop Microservice"
                  :icon="
                    isStopping(row.microservice.name)
                      ? 'mdi-loading'
                      : 'mdi-stop'
                  "
                  :class="{
                    'rotating-icon': isStopping(row.microservice.name),
                  }"
                  variant="text"
                  :disabled="isOperationInProgress(row.microservice.name)"
                  @click="stopMicroservice(row.microservice.name)"
                />
              </template>
            </v-tooltip>
            <v-tooltip text="Show Details" location="top">
              <template #activator="{ props }">
                <v-btn
                  v-bind="props"
                  aria-label="Show Microservice Details"
                  icon="mdi-eye"
                  variant="text"
                  @click="showMicroservice(row.microservice.name)"
                />
              </template>
            </v-tooltip>
          </template>
        </v-list-item>
        <v-divider />
      </div>
    </v-list>
    <output-dialog
      v-if="showDialog"
      v-model="showDialog"
      :content="jsonContent"
      type="Microservice"
      :name="dialogTitle"
      @submit="dialogCallback"
    />
    <text-box-dialog
      v-if="showError"
      v-model="showError"
      :text="jsonContent"
      :title="dialogTitle"
    />
  </div>
</template>

<script>
import { Api, OpenC3Api } from '@openc3/js-common/services'
import {
  sharedResourceActive,
  sharedResourceStatus,
} from '@openc3/js-common/utils'
import { OutputDialog, TextBoxDialog } from '@/components'
import { TimeFilters } from '@/util'
import { microserviceRows } from './microserviceGroups.js'

export default {
  components: {
    OutputDialog,
    TextBoxDialog,
  },
  mixins: [TimeFilters],
  data() {
    return {
      filteredMicroservices: [],
      allMicroservices: [],
      microservice_status: {},
      microservice_id: null,
      jsonContent: '',
      dialogTitle: '',
      showDialog: false,
      showError: false,
      alert: '',
      alertType: 'success',
      showAlert: false,
      updater: null,
      timeZone: 'local',
      // { service_name:
      //   { operation: 'stopping' | 'restarting' | 'starting',
      //     enabled_states: []
      //     initial_updated_at: timestamp
      //     time_started: timestamp
      //   }
      // }
      microserviceOperations: {},
      // Keys of collapsed parent microservices and microservice groups
      collapsed: [],
      // Shared resource name => record from get_shared_resources
      sharedResources: {},
    }
  },
  computed: {
    serviceFilter() {
      const services = this.$route.query.services
      if (!services) return null
      return services
        .split(',')
        .map((s) => s.trim())
        .filter((s) => s)
    },
    hasServiceFilter() {
      return this.serviceFilter && this.serviceFilter.length > 0
    },
    totalServiceCount() {
      return this.allMicroservices.length
    },
    filteredServiceCount() {
      return this.filteredMicroservices.length
    },
    // Microservices run by a parent (MULTI or MULTIGROUP) are shown under it,
    // and the microservices of a microservice group under a header for it
    rows() {
      return microserviceRows(
        this.filteredMicroservices,
        new Set(this.collapsed),
      )
    },
    // A flat list (no groups or parents) needs no toggle column
    hasToggles() {
      return this.rows.some((row) => row.type === 'group' || row.childCount > 0)
    },
    // Dormant shared resource members can't be started in this scope
    restartableMicroservices() {
      return this.filteredMicroservices.filter((m) => !this.isDormant(m))
    },
  },
  watch: {
    '$route.query.services': function () {
      this.applyServiceFilter()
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
    this.updater = setInterval(() => {
      this.update()
    }, 2000)
  },
  beforeUnmount() {
    clearInterval(this.updater)
    this.updater = null
  },
  methods: {
    indent: function (depth) {
      // Each level indents by one toggle column, so a child's toggle sits
      // under its parent's title
      return { paddingInlineStart: `${16 + depth * 40}px` }
    },
    toggleCollapsed: function (key) {
      if (this.collapsed.includes(key)) {
        this.collapsed = this.collapsed.filter((k) => k !== key)
      } else {
        this.collapsed = [...this.collapsed, key]
      }
    },
    isOperationInProgress: function (name) {
      return !!this.microserviceOperations[name]
    },
    isEnabled: function (name) {
      const microservice = this.allMicroservices.find((ms) => ms.name === name)
      return microservice?.enabled !== false
    },
    isRestarting: function (name) {
      return this.microserviceOperations[name]?.operation === 'restarting'
    },
    isStarting: function (name) {
      return this.microserviceOperations[name]?.operation === 'starting'
    },
    isStopping: function (name) {
      return this.microserviceOperations[name]?.operation === 'stopping'
    },
    // Member of a shared resource which isn't active in this scope
    isDormant: function (microservice) {
      if (!microservice.shared_resource) return false
      return !sharedResourceActive(
        this.sharedResources[microservice.shared_resource],
        window.openc3Scope,
      )
    },
    sharedResourceText: function (microservice) {
      const resource = this.sharedResources[microservice.shared_resource]
      if (!resource) return 'Unknown'
      return sharedResourceStatus(resource)
    },
    sharedResourceTooltip: function (microservice) {
      const name = microservice.shared_resource
      if (this.isDormant(microservice)) {
        return `Shared resource ${name} is not active in this scope so this microservice is not running`
      }
      return `Shared resource ${name} is active in this scope`
    },
    activateSharedResource: async function (microservice) {
      const name = microservice.shared_resource
      const resource = this.sharedResources[name]
      let message = `Make shared resource ${name} active in scope ${window.openc3Scope}?`
      if (resource?.owner) {
        message += ` Its microservices in scope ${resource.owner} will be stopped first.`
      }
      try {
        await this.$dialog.confirm(message, {
          okText: 'Activate',
          cancelText: 'Cancel',
        })
      } catch {
        return // User cancelled
      }
      try {
        await new OpenC3Api().switch_shared_resource(name)
        this.alert = `Switching shared resource ${name} to scope ${window.openc3Scope}`
        this.alertType = 'success'
      } catch (error) {
        this.alert = `Failed to switch shared resource ${name}: ${error.message || error}`
        this.alertType = 'error'
      }
      this.showAlert = true
      setTimeout(() => {
        this.showAlert = false
      }, 5000)
      this.update()
    },
    update: function () {
      new OpenC3Api()
        .get_shared_resources()
        .then((resources) => {
          const byName = {}
          for (const resource of resources || []) {
            byName[resource.name] = resource
          }
          this.sharedResources = byName
        })
        .catch(console.error)
      Api.get('/openc3-api/microservice_status/all')
        .then((response) => {
          this.microservice_status = response.data
          this.checkOperationCompletion()
        })
        .catch(console.error)
      Api.get('/openc3-api/microservices/all')
        .then((response) => {
          // Convert hash of microservices to array of microservices
          this.allMicroservices = Object.values(response.data).sort((a, b) =>
            a.name.localeCompare(b.name),
          )
          this.applyServiceFilter()
        })
        .catch(console.error)
    },
    checkOperationCompletion: function () {
      for (const [name, tracking] of Object.entries(
        this.microserviceOperations,
      )) {
        const microservice = this.allMicroservices.find(
          (ms) => ms.name === name,
        )
        if (!microservice) continue

        const currentEnabled = microservice.enabled !== false
        const lastEnabled =
          tracking.enabled_states[tracking.enabled_states.length - 1]

        // Only add state if it changed
        if (currentEnabled !== lastEnabled) {
          tracking.enabled_states.push(currentEnabled)
        }

        const isComplete = this.isOperationComplete(name, tracking)
        if (isComplete) {
          delete this.microserviceOperations[name]
        }
      }
    },
    isOperationComplete: function (serviceName, tracking) {
      // Check for timeout (30 seconds)
      const elapsed = Date.now() - tracking.time_started
      if (elapsed > 30000) {
        this.alert = `${serviceName} timed out when ${tracking.operation}.`
        this.alertType = 'error'
        this.showAlert = true
        setTimeout(() => {
          this.showAlert = false
        }, 5000)
        delete this.microserviceOperations[serviceName]
        return true
      }

      if (tracking.operation === 'stopping') {
        // Track true -> false
        return tracking.enabled_states.includes(false)
      }
      if (tracking.operation === 'starting') {
        // Track false -> true
        return tracking.enabled_states.includes(true)
      }
      if (tracking.operation === 'restarting') {
        // Check if updated_at has changed
        const currentUpdatedAt =
          this.microservice_status[serviceName]?.updated_at
        if (currentUpdatedAt && tracking.initial_updated_at) {
          return currentUpdatedAt !== tracking.initial_updated_at
        }
        return false
      }
      return false
    },
    applyServiceFilter: function () {
      if (this.hasServiceFilter) {
        this.filteredMicroservices = this.allMicroservices.filter((ms) =>
          this.serviceFilter.includes(ms.name),
        )
      } else {
        this.filteredMicroservices = this.allMicroservices
      }
    },
    clearServiceFilter: function () {
      this.$router.push({ query: {} })
    },
    startService: async function (name) {
      try {
        await Api.post(`/openc3-api/microservices/${name}/start`)
      } catch (error) {
        this.alert = `Start command failed for ${name}: ${error}`
        this.alertType = 'error'
        this.showAlert = true
        setTimeout(() => {
          this.showAlert = false
        }, 5000)
        delete this.microserviceOperations[name]
      }
    },
    bulkRestartServices: async function () {
      const microserviceNames = this.restartableMicroservices.map((m) => m.name)
      if (microserviceNames.length === 0) return
      const microserviceList = microserviceNames.join(', ')
      const confirmMessage = `Are you sure you want to restart ${microserviceNames.length} microservice(s)? ${microserviceList}`

      try {
        await this.$dialog.confirm(confirmMessage, {
          okText: 'Restart',
          cancelText: 'Cancel',
        })
        microserviceNames.forEach((name) => {
          const microservice = this.allMicroservices.find(
            (ms) => ms.name === name,
          )
          const currentEnabled = microservice?.enabled !== false
          const initialUpdatedAt = this.microservice_status[name]?.updated_at
          this.microserviceOperations[name] = {
            operation: 'restarting',
            enabled_states: [currentEnabled],
            initial_updated_at: initialUpdatedAt,
            time_started: Date.now(),
          }
          void this.startService(name)
        })
      } catch {
        // User cancelled
      }
    },
    stopService: async function (name) {
      try {
        await Api.post(`/openc3-api/microservices/${name}/stop`)
      } catch (error) {
        this.alert = `Stop command failed for ${name}: ${error}`
        this.alertType = 'error'
        this.showAlert = true
        setTimeout(() => {
          this.showAlert = false
        }, 5000)
        delete this.microserviceOperations[name]
      }
    },
    bulkStopServices: async function () {
      const microserviceNames = this.filteredMicroservices.map((m) => m.name)
      const microserviceList = microserviceNames.join(', ')
      const confirmMessage = `Are you sure you want to stop ${microserviceNames.length} microservice(s)?\n\n${microserviceList}`

      try {
        await this.$dialog.confirm(confirmMessage, {
          okText: 'Stop',
          cancelText: 'Cancel',
        })
        microserviceNames.forEach((name) => {
          const microservice = this.allMicroservices.find(
            (ms) => ms.name === name,
          )
          const currentEnabled = microservice?.enabled !== false
          this.microserviceOperations[name] = {
            operation: 'stopping',
            enabled_states: [currentEnabled],
            time_started: Date.now(),
          }
          void this.stopService(name)
        })
      } catch {
        // User cancelled
      }
    },
    stopMicroservice: async function (name) {
      try {
        await this.$dialog.confirm(
          `Are you sure you want to stop microservice: ${name}?`,
          {
            okText: 'Stop',
            cancelText: 'Cancel',
          },
        )
        const microservice = this.allMicroservices.find(
          (ms) => ms.name === name,
        )
        const currentEnabled = microservice?.enabled !== false
        this.microserviceOperations[name] = {
          operation: 'stopping',
          enabled_states: [currentEnabled],
          time_started: Date.now(),
        }
        void this.stopService(name)
      } catch {
        // User cancelled
      }
    },
    restartMicroservice: async function (name) {
      try {
        await this.$dialog.confirm(
          `Are you sure you want to restart microservice: ${name}?`,
          {
            okText: 'Restart',
            cancelText: 'Cancel',
          },
        )
        const microservice = this.allMicroservices.find(
          (ms) => ms.name === name,
        )
        const currentEnabled = microservice?.enabled !== false
        this.microserviceOperations[name] = {
          operation: 'restarting',
          enabled_states: [currentEnabled],
          initial_updated_at: this.microservice_status[name]?.updated_at,
          time_started: Date.now(),
        }
        void this.startService(name)
      } catch {
        // User cancelled
      }
    },
    showMicroservice: async function (name) {
      const response = await Api.get(`/openc3-api/microservices/${name}`)
      this.microservice_id = name
      this.dialogTitle = name
      this.jsonContent = JSON.stringify(response.data, null, '\t')
      this.showDialog = true
    },
    showMicroserviceError: function (name) {
      this.dialogTitle = name
      const e = this.microservice_status[name].error
      this.jsonContent = JSON.stringify(e, null, '\t')
      this.showError = true
    },
    // States are determined by the microservice and not from an explicitly defined set
    // However, we can provide useful colors for errors and common states
    getStateColor(microserviceName) {
      const status = this.microservice_status[microserviceName]
      if (!status) return 'grey'
      if (this.isDormantName(microserviceName)) return 'grey'
      if (status.error) return 'red'
      // If not enabled, show as stopped even if state is "running"
      if (!this.isEnabled(microserviceName) || status.state === 'STOPPED')
        return 'yellow'
      if (status.state === 'RUNNING') return 'green'
      return 'grey'
    },
    isDormantName(microserviceName) {
      const microservice = this.allMicroservices.find(
        (ms) => ms.name === microserviceName,
      )
      return microservice ? this.isDormant(microservice) : false
    },
    getStateText(microserviceName) {
      if (this.isDormantName(microserviceName)) {
        return 'DORMANT'
      }
      if (!this.isEnabled(microserviceName)) {
        return 'STOPPED'
      }
      return this.microservice_status[microserviceName].state
    },
    dialogCallback: async function (content) {
      this.showDialog = false
      if (content !== null) {
        let parsed = JSON.parse(content)
        let method = 'put'
        let url = `/openc3-api/microservices/${this.microservice_id}`
        if (parsed['name'] !== this.microservice_id) {
          method = 'post'
          url = '/openc3-api/microservices'
        }

        await Api[method](url, {
          data: {
            json: content,
          },
        })
        this.alert = 'Modified Microservice'
        this.alertType = 'success'
        this.showAlert = true
        setTimeout(() => {
          this.showAlert = false
        }, 5000)
        this.update()
      }
    },
  },
}
</script>

<style scoped>
.list {
  background-color: var(--color-background-surface-default) !important;
  overflow-x: hidden;
}
/* Matches the width of a small icon v-btn and the indent per depth */
.toggle-cell {
  width: 40px;
  display: flex;
  align-items: center;
}
.rotating-icon {
  animation: spin 1s linear infinite;
}
@media (prefers-reduced-motion: reduce) {
  .rotating-icon {
    animation: none;
  }
}
@keyframes spin {
  from {
    transform: rotate(0deg);
  }
  to {
    transform: rotate(360deg);
  }
}
</style>
