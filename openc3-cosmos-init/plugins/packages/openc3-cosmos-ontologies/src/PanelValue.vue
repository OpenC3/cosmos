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
  <component
    :is="base.openDetails ? 'button' : 'div'"
    v-if="state"
    :type="base.openDetails ? 'button' : undefined"
    :class="[
      'panel-value num',
      { 'cursor-pointer': base.openDetails, stale: state.stale },
    ]"
    :title="base.openDetails ? `${label}: details` : label"
    @click="base.showDetails(state.item)"
  >
    <slot />{{ text ?? state.text
    }}<span v-if="shownUnits" class="unit">{{ shownUnits }}</span>
  </component>
</template>

<script setup>
import { computed } from 'vue'

// One of the target's values with its units, which opens the item's details. Not
// there when the target doesn't have the item.
const props = defineProps({
  // From useOntologyPanel
  base: { type: Object, required: true },
  // An entry of its itemStates, or null
  state: { type: Object, default: null },
  label: { type: String, required: true },
  // To show in place of the item's own
  text: { type: String, default: undefined },
  units: { type: String, default: undefined },
})
const shownUnits = computed(() => props.units ?? props.state?.units)
</script>

<style scoped>
/* Every panel's bundle has a copy of these styles, and the last one to load comes
   after the styles of all other panels. :where lets a panel's own color win. */
:where(.panel-value) {
  color: inherit;
}
.panel-value {
  white-space: nowrap;
}
.unit {
  margin-left: 0.15em;
  font-size: max(0.6em, 11px);
  opacity: 0.7;
}
.stale {
  opacity: var(--v-disabled-opacity);
}
.panel-value:focus-visible {
  outline: 2px solid rgb(var(--v-theme-primary));
  outline-offset: 2px;
}
</style>
