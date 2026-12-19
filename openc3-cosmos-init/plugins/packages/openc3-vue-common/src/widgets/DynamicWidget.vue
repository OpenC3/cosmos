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
  <component :is="widgetType" v-bind="{ ...$props, ...$attrs }"></component>
</template>

<script>
import { markRaw } from 'vue'
import { ConfigParserError } from '@openc3/js-common/services'

// Deliberately doesn't use the Widget mixin. This is only a wrapper: the
// imported widget has the mixin, and a second copy here would register (and
// later clear) the same NAMED_WIDGET. So declare just the props needed to
// report an error; the template passes them on to the imported widget.
export default {
  props: {
    name: { type: String, default: null },
    parameters: { type: Array, default: () => [] },
    line: { type: String, default: '' },
    lineNumber: { type: Number, default: 0 },
  },
  data() {
    return {
      widgetType: null,
    }
  },
  computed: {
    url: function () {
      return `${window.location.origin}/tools/widgets/${this.name}/${this.name}.js`
    },
  },
  async mounted() {
    try {
      // Plugin widgets are ES modules whose default export is the component.
      // importShim resolves their vue and vuetify imports through the import map
      const module = await window.importShim(this.url)
      this.widgetType = markRaw(module.default)
    } catch (e) {
      // Vue routes a rejected async lifecycle hook through errorCaptured, so
      // throwing here still reports against the screen definition line
      throw new ConfigParserError(
        {
          line: this.line,
          lineNumber: this.lineNumber,
          keyword: this.name,
          parameters: this.parameters,
        },
        `Unknown widget: ${this.name}: ${e}`,
        '',
        'https://docs.openc3.com/docs/configuration',
      )
    }
  },
}
</script>
