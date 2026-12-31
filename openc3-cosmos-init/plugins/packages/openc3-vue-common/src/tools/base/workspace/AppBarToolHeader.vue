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
  <tool-header v-if="header" :title="header.title" :menus="header.menus" />
</template>

<script setup>
import { computed } from 'vue'
import ToolHeader from '@/components/ToolHeader.vue'
import { workspace } from './workspace'

// The title and menus of the tool on the page. With more than one tool, each
// has its own above it instead (ToolPane.vue).
const header = computed(() =>
  workspace.tiled.value
    ? null
    : workspace.activePane.value?.session.value.header.value,
)
</script>

<style>
/* Tools built with an older @openc3/vue-common teleport their title here, and
   relied on the base tool for its size */
#openc3-menu .app-title {
  font-size: 2rem;
}
#openc3-menu .app-title.small {
  font-size: 1.25rem;
}
</style>
