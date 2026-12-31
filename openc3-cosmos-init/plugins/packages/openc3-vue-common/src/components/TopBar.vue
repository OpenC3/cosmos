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
  <teleport to="#openc3-menu">
    <!-- The menu bar is the shell's, which may use another runtime -->
    <div :class="RUNTIME_CLASSES" style="display: contents">
      <!-- Mobile: a smaller title that truncates, and menus that scroll
         sideways -->
      <v-row no-gutters>
        <v-col class="align-self-end" :class="{ 'overflow-hidden': mobile }">
          <span
            :class="[
              'app-title mr-2',
              { 'd-block text-truncate small': mobile },
            ]"
          >
            {{ title }}
          </span>
        </v-col>
      </v-row>
      <v-row
        density="compact"
        :class="['flex-nowrap', { 'overflow-x-auto': mobile }]"
      >
        <TopBarMenu
          v-for="(menu, i) in menus"
          :key="i + '-top-menu'"
          :ref="'topmenu'"
          :menu="menu"
          :title="title"
          @submenu-click="subMenuClick"
        />
      </v-row>
    </div>
  </teleport>
</template>

<script>
import { RUNTIME_CLASSES } from '@/plugins/runtime'
import TopBarMenu from './TopBarMenu.vue'

export default {
  components: {
    TopBarMenu,
  },
  props: {
    menus: {
      type: Array,
      default: function () {
        return []
      },
    },
    title: {
      type: String,
      default: '',
    },
  },
  computed: {
    mobile() {
      return this.$vuetify.display.xs
    },
  },
  created() {
    this.RUNTIME_CLASSES = RUNTIME_CLASSES
  },
  mounted() {
    document.title = this.title
  },
  methods: {
    subMenuClick(submenu) {
      submenu.command(submenu)
      this.$refs.topmenu[0].isActive = false
    },
  },
}
</script>

<style scoped>
.app-title {
  font-size: 2rem;
}
.app-title.small {
  font-size: 1.25rem;
}
/* The next three styles effectively style the button like a select drop down */
.menu-button {
  border-color: var(--color-border-interactive-muted) !important;
  background-color: var(--color-background-base-default) !important;
}
.menu-button-icon {
  background-color: var(--color-background-surface-selected);
  border: 1px solid currentColor;
  border-radius: 3px;
  height: calc(var(--v-btn-height));
  width: calc(var(--v-btn-height));
  margin-top: -1px;
  margin-bottom: -1px;
  margin-left: 3px; /* parent's left margin (4px) - border (1px) */
  margin-right: -13px; /* parent's right margin (4px) - border (1px) - padding (16px) */
}
.list-action :deep(label) {
  color: white;
  padding-left: 20px;
}
.v-list :deep(.v-label) {
  margin-left: 5px;
}
.v-list-item-action {
  /* For some reason the default margin-right is huge */
  margin-right: 15px !important;
}
.v-list-item-title {
  color: white;
}
</style>
