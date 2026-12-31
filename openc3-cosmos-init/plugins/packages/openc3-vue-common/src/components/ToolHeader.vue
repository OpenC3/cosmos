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
  <div v-if="compact" class="d-flex align-center flex-nowrap overflow-hidden">
    <span class="mr-2 text-truncate" style="font-size: 1.125rem" :title="title">
      {{ title }}
    </span>
    <top-bar-menu
      v-for="(menu, i) in menus"
      :key="`${i}-top-menu`"
      :menu="menu"
      :title="title"
      compact
      @submenu-click="(submenu) => submenu.command(submenu)"
    />
  </div>
  <template v-else>
    <!-- Mobile: a smaller title that truncates, and menus that scroll
         sideways -->
    <v-row no-gutters>
      <v-col align-self="end" :class="{ 'overflow-hidden': mobile }">
        <span
          :class="['app-title mr-2', { 'd-block text-truncate': mobile }]"
          :style="{ fontSize: mobile ? '1.25rem' : '2rem' }"
        >
          {{ title }}
        </span>
      </v-col>
    </v-row>
    <v-row dense :class="['flex-nowrap', { 'overflow-x-auto': mobile }]">
      <top-bar-menu
        v-for="(menu, i) in menus"
        :key="`${i}-top-menu`"
        :menu="menu"
        :title="title"
        @submenu-click="(submenu) => submenu.command(submenu)"
      />
    </v-row>
  </template>
</template>

<script setup>
import { useDisplay } from 'vuetify'
import TopBarMenu from './TopBarMenu.vue'

defineProps({
  title: { type: String, default: '' },
  menus: { type: Array, default: () => [] },
  // One line, for the header of a pane
  compact: { type: Boolean, default: false },
})

const { xs: mobile } = useDisplay()
</script>
