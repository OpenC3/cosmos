<!--
# Copyright 2025 OpenC3, Inc.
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
  <v-card v-if="show">
    <v-card-title> 404 Not Found </v-card-title>
    <v-card-text class="d-flex align-center mt-3">
      The requested URL
      <code class="mx-1"> {{ $route.fullPath }} </code>
      was not routable.
      <span class="text-h3 mx-1"> 🦄 </span>
    </v-card-text>
  </v-card>
  <div v-if="showSpinner" class="d-flex justify-center align-center">
    <v-progress-circular indeterminate />
  </div>
</template>

<script>
import { getMountedApps } from 'single-spa'

const POLL_INTERVAL_MS = 50
const NOT_FOUND_TIMEOUT_MS = 2000
const TOOL_CHANGE_EVENTS = ['single-spa:app-change', 'openc3-tools-changed']

// Tools are single-spa apps in base tools from before tool panes
const isToolShown = () =>
  getMountedApps().length > 0 ||
  document.querySelector('[data-tool-pane]') !== null

// This component is actually always loaded for every route other than /login
// because of the catch-all path in tool-base's router, so we need logic to
// hide it when a tool is loaded.
export default {
  data() {
    return {
      appsMounted: false,
      show: false,
      hideSpinner: false,
      pollInterval: null,
    }
  },
  computed: {
    showSpinner: function () {
      return !this.hideSpinner && !this.show
    },
  },
  created() {
    for (const event of TOOL_CHANGE_EVENTS) {
      window.addEventListener(event, this.handleToolChange)
    }
  },
  mounted() {
    this.pollForMountedApps()
    // This gives some time to allow slow connections to find the apps before flashing the 404
    setTimeout(() => {
      if (!this.appsMounted) {
        this.show = true
        if (this.pollInterval) {
          clearInterval(this.pollInterval)
        }
      }
    }, NOT_FOUND_TIMEOUT_MS)
  },
  unmounted() {
    for (const event of TOOL_CHANGE_EVENTS) {
      window.removeEventListener(event, this.handleToolChange)
    }
    if (this.pollInterval) {
      clearInterval(this.pollInterval)
    }
  },
  methods: {
    handleToolChange: async function () {
      await this.$nextTick()
      this.show = !isToolShown()
      this.hideSpinner = true
    },
    pollForMountedApps: function () {
      // Check to see if there are tools that matched the route.
      // The change events don't cover this case...
      this.pollInterval = setInterval(() => {
        this.appsMounted = isToolShown()
        if (this.appsMounted) {
          this.hideSpinner = true
          clearInterval(this.pollInterval)
        }
      }, POLL_INTERVAL_MS)
    },
  },
}
</script>
