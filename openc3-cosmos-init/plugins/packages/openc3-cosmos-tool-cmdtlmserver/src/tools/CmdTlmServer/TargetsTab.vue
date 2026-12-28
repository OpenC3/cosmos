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
  <v-card>
    <v-card-title class="d-flex align-center justify-content-space-between">
      {{ data.length }} Targets
      <v-spacer />
      <v-tooltip
        :open-delay="600"
        location="top"
        :disabled="enterprise && commandAuthority"
      >
        <template #activator="{ props }">
          <!-- This is a little weird because it captures all the clicks -->
          <!-- including the clicks on the button so the tooltipHandler -->
          <!-- is also the button handler. Keydown is .self because Enter on -->
          <!-- the enabled button already fires a click that bubbles here -->
          <div
            v-bind="props"
            :tabindex="commandAuthority ? undefined : 0"
            @click="tooltipHandler('takeAll')"
            @keydown.enter.self="tooltipHandler('takeAll')"
          >
            <v-btn
              color="primary"
              class="mr-2"
              :disabled="!commandAuthority || !cmdUser || !!pendingAction"
              :loading="pendingAction === 'take-all'"
              data-test="take-all"
            >
              Take All Cmd Authority
              <v-icon end> mdi-account-check </v-icon>
            </v-btn>
          </div>
        </template>
        <span v-if="enterprise">
          Command Authority is disabled.<br />Click the button above to navigate
          to the Admin Console / Scopes Tab.
        </span>
        <span v-else>
          Command Authority is Enterprise Only.<br />Click the button above to
          learn more.
        </span>
      </v-tooltip>
      <v-tooltip
        :open-delay="600"
        location="top"
        :disabled="enterprise && commandAuthority"
      >
        <template #activator="{ props }">
          <div
            v-bind="props"
            :tabindex="commandAuthority ? undefined : 0"
            @click="tooltipHandler('releaseAll')"
            @keydown.enter.self="tooltipHandler('releaseAll')"
          >
            <v-btn
              color="primary"
              class="mr-2"
              :disabled="!commandAuthority || !cmdUser || !!pendingAction"
              :loading="pendingAction === 'release-all'"
              data-test="release-all"
            >
              Release All Cmd Authority
              <v-icon end> mdi-account-cancel </v-icon>
            </v-btn>
          </div>
        </template>
        <span v-if="enterprise">
          Command Authority is disabled.<br />Click the button above to navigate
          to the Admin Console / Scopes Tab.
        </span>
        <span v-else>
          Command Authority is Enterprise Only.<br />Click the button above to
          learn more.
        </span>
      </v-tooltip>
      <v-text-field
        v-model="search"
        label="Search"
        prepend-inner-icon="mdi-magnify"
        clearable
        variant="outlined"
        density="compact"
        single-line
        hide-details
        class="search"
      />
    </v-card-title>
    <v-data-table
      :headers="headers"
      :items="data"
      :search="search"
      :items-per-page="10"
      :items-per-page-options="[10, 20, -1]"
      multi-sort
      data-test="targets-table"
    >
      <template #item.take="{ item }">
        <span v-if="item.name === 'UNKNOWN'">N/A</span>
        <v-btn
          v-if="item.name != 'UNKNOWN'"
          block
          color="primary"
          :disabled="!commandAuthority || !cmdUser || !!pendingAction"
          :loading="pendingAction === `take:${item.name}`"
          @click="take(item.name)"
        >
          Take
          <v-icon end> mdi-account-check </v-icon>
        </v-btn>
      </template>
      <template #item.release="{ item }">
        <span v-if="item.name === 'UNKNOWN'">N/A</span>
        <v-btn
          v-if="item.name != 'UNKNOWN'"
          block
          color="primary"
          :disabled="!commandAuthority || !cmdUser || !!pendingAction"
          :loading="pendingAction === `release:${item.name}`"
          @click="release(item.name)"
        >
          Release
          <v-icon end> mdi-account-cancel </v-icon>
        </v-btn>
      </template>
    </v-data-table>
    <upgrade-to-enterprise-dialog
      v-model="showUpgradeToEnterpriseDialog"
      reason="Command Authority is Enterprise Only"
    />
  </v-card>
</template>

<script>
import {
  Api,
  Cable,
  OpenC3Api,
  logUnlessAuthRequired,
} from '@openc3/js-common/services'
import { UpgradeToEnterpriseDialog } from '@openc3/vue-common/components'
import Updater from './Updater'
import { runCmdAuthRequest } from './cmdAuthority'

export default {
  components: {
    UpgradeToEnterpriseDialog,
  },
  mixins: [Updater],
  props: {
    tabId: { type: Number, default: null },
    curTab: { type: Number, default: null },
  },
  data() {
    return {
      api: new OpenC3Api(),
      search: '',
      data: [],
      cable: new Cable(),
      enterprise: false,
      headers: [
        { title: 'Target Name', key: 'name' },
        { title: 'Interfaces', key: 'interface' },
        {
          title: 'Command Authority Username',
          key: 'username',
        },
        { title: 'Take Command Authority', key: 'take' },
        { title: 'Release Command Authority', key: 'release' },
      ],
      cmdAuth: {},
      commandAuthority: false,
      cmdUser: false,
      // Name of the command authority request in flight, e.g. 'take-all'
      pendingAction: null,
      showUpgradeToEnterpriseDialog: false,
    }
  },
  created: async function () {
    await Api.get('/openc3-api/info').then((response) => {
      if (response.data.enterprise) {
        this.enterprise = true
      }
    })
    // Populate the table once and then just update the data in the
    // update() method. This ensures the data doesn't get deleted
    // on each update which can break takeAll and releaseAll
    this.api.get_target_interfaces().then((info) => {
      for (let x of info) {
        this.data.push({
          name: x[0],
          interface: x[1],
          username: '',
        })
      }
    })
    if (this.enterprise) {
      // Check user permissions for cmd authority
      let roles = OpenC3Auth.userroles()
      if (roles.some((role) => role == 'operator' || role == 'runner')) {
        this.cmdUser = true
      } else {
        // Custom roles - check permissions from backend in parallel
        const customRoles = roles.filter(
          (role) => role != 'viewer' && role != 'admin' && role != 'approver',
        )
        // allSettled so one failed lookup doesn't discard a cmd grant from another role
        const results = await Promise.allSettled(
          customRoles.map((role) => Api.get(`/openc3-api/roles/${role}`)),
        )
        if (
          results.some(
            (result) =>
              result.status === 'fulfilled' &&
              result.value.data?.permissions?.some(
                (i) => i.permission == 'cmd',
              ),
          )
        ) {
          this.cmdUser = true
        }
      }
      // Get the initial scope setting
      Api.get(`/openc3-api/scopes/${window.openc3Scope}`).then((response) => {
        if (response.data.command_authority) {
          this.commandAuthority = true
        }
      })
      // Get the initial command authority settings
      Api.get('/openc3-api/cmdauth').then((response) => {
        this.cmdAuth = response.data
      })
      // Create a cable to the SystemEventsChannel so we can maintain
      // state with the backend
      this.cable
        .createSubscription('SystemEventsChannel', window.openc3Scope, {
          received: (data) => {
            this.cable.recordPing()
            this.handleMessages(data)
          },
        })
        .then((systemSubscription) => {
          this.systemSubscription = systemSubscription
        })
    }
  },
  unmounted() {
    if (this.systemSubscription) {
      this.systemSubscription.unsubscribe()
    }
    this.cable.disconnect()
  },
  methods: {
    // Enterprise only
    handleMessages(data) {
      data.forEach((message) => {
        let event = JSON.parse(message['event'])
        switch (event.type) {
          case 'scope':
            if (window.openc3Scope === event.name) {
              this.commandAuthority = event.command_authority
            }
            break
          case 'cmd_auth_take':
            this.cmdAuth[event.name] = event
            break
          case 'cmd_auth_release':
            delete this.cmdAuth[event.name]
            break
          // There is also 'role' but we don't care
        }
      })
    },
    tooltipHandler(method) {
      if (this.enterprise) {
        if (this.commandAuthority && this.cmdUser) {
          this[method]()
        } else if (!this.commandAuthority) {
          window.open('/tools/admin/scopes', '_blank')
        }
      } else {
        this.showUpgradeToEnterpriseDialog = true
      }
    },
    update() {
      if (this.tabId != this.curTab) return
      if (this.data.length !== 0) {
        this.api.get_target_interfaces().then((info) => {
          for (let i = 0; i < info.length; i++) {
            this.data[i].name = info[i][0]
            this.data[i].interface = info[i][1]
            if (this.enterprise) {
              if (this.cmdAuth[this.data[i].name]) {
                this.data[i].username =
                  this.cmdAuth[this.data[i].name]['username']
              } else {
                this.data[i].username = ''
              }
            }
          }
        })
      }
    },
    cmdAuthRequest(action, path, options) {
      return runCmdAuthRequest(
        this,
        action,
        () => Api.post(`/openc3-api/cmdauth/${path}`, options),
        logUnlessAuthRequired,
      )
    },
    take(target_name) {
      return this.cmdAuthRequest(`take:${target_name}`, 'take', {
        data: { target_name },
      })
    },
    release(target_name) {
      return this.cmdAuthRequest(`release:${target_name}`, 'release', {
        data: { target_name },
      })
    },
    takeAll() {
      return this.cmdAuthRequest('take-all', 'take-all')
    },
    releaseAll() {
      return this.cmdAuthRequest('release-all', 'release-all')
    },
  },
}
</script>
