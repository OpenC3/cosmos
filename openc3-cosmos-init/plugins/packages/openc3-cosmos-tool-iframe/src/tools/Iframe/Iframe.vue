<!--
# Copyright 2023 OpenC3, Inc.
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
  <div>
    <div
      v-if="url"
      style="
        display: flex;
        width: 100%;
        height: 100%;
        flex-direction: column;
        overflow: hidden;
      "
    >
      <iframe
        :src="url"
        :title="title"
        style="
          flex-grow: 1;
          border: none;
          margin: 0;
          padding: 0;
          height: var(--openc3-tool-height, calc(100vh - 118px));
        "
      ></iframe>
    </div>
  </div>
</template>

<script>
import { sanitizeUrl } from '@braintree/sanitize-url'
import { useToolHeader } from '@openc3/vue-common/composables'

export default {
  computed: {
    // From the route each time, since the nav can open another page in an
    // Iframe tool that's already running
    title: function () {
      return this.$route.query.title || 'Iframe'
    },
    url: function () {
      const { url } = this.$route.query
      return url ? sanitizeUrl(url) : null
    },
  },
  created() {
    useToolHeader({ title: () => this.title })
  },
}
</script>
