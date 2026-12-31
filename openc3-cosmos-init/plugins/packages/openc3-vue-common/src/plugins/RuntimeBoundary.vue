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

<!-- Wraps a plugin component built against this runtime when the page around it
     uses another one: the component gets this runtime's Vuetify (theme, icons,
     defaults) and CSS. See loadPluginComponent. -->

<template>
  <div ref="boundary" :class="RUNTIME_CLASSES" class="openc3-runtime-boundary">
    <v-defaults-provider :defaults="defaults">
      <slot />
    </v-defaults-provider>
  </div>
</template>

<script setup>
import {
  computed,
  getCurrentInstance,
  onMounted,
  provide,
  ref,
  useTemplateRef,
} from 'vue'
import vuetify from './vuetify'
import { RUNTIME_CLASSES } from './runtime'

vuetify.installOn(getCurrentInstance(), provide)

// Each runtime stacks its own overlays from the same z-index, so inside another
// runtime's dialog a menu would open behind it. Start above that dialog.
const boundary = useTemplateRef('boundary')
const zIndex = ref(null)
onMounted(() => {
  const overlay = boundary.value.closest('.v-overlay')
  if (overlay) zIndex.value = Number(getComputedStyle(overlay).zIndex) + 10
})
const defaults = computed(() =>
  zIndex.value
    ? Object.fromEntries(
        ['VDialog', 'VMenu', 'VOverlay', 'VTooltip'].map((name) => [
          name,
          { zIndex: zIndex.value },
        ]),
      )
    : {},
)
</script>

<style>
/* The wrapper isn't in the plugin author's layout, so it takes no part in it */
.openc3-runtime-boundary {
  display: contents;
}
</style>
