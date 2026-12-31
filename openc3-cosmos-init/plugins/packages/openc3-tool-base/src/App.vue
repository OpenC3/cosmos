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
  <v-app id="app" :style="toolFrame ? undefined : classificationStyles">
    <app-nav class="d-print-none" />

    <!-- Sizes your content based upon application components -->
    <!-- consider changing min-height to height, as long as it doesn't cause any double scroll bars -->
    <v-main :style="mainStyle" min-height="100vh">
      <v-container fluid height="100%">
        <div><router-view /></div>
        <tool-workspace />
      </v-container>
    </v-main>
    <app-footer app class="d-print-none" />
    <time-check v-if="!toolFrame" />
  </v-app>
</template>

<script>
import {
  AppFooter,
  AppNav,
  ClassificationBanners,
  ThemeSwitcher,
  TimeCheck,
  ToolWorkspace,
  isChromeless,
  isToolFrame,
} from '@openc3/vue-common/tools/base'

export default {
  components: {
    AppFooter,
    AppNav,
    TimeCheck,
    ToolWorkspace,
  },
  mixins: [ClassificationBanners, ThemeSwitcher],
  data() {
    return {
      mainStyle: {},
      toolFrame: isToolFrame(),
    }
  },
  created() {
    if (this.toolFrame) {
      // The height of AppNav's tool-frame-bar
      this.mainStyle = { 'padding-top': '44px !important' }
    } else if (isChromeless()) {
      this.mainStyle = { 'padding-top': '0px !important' }
    }
  },
}
</script>

<style>
/* Classification banners */
#app {
  margin-top: var(--classification-height-top);
}
#app::before,
#app::after {
  z-index: 9999;
  position: fixed;
  left: 0;
  right: 0;
  text-align: center;
  content: var(--classification-text);
  color: var(--classification-font-color);
  background-color: var(--classification-background-color);
}
#app::before {
  top: 0;
  font-size: calc(var(--classification-height-top) * 0.7);
  height: var(--classification-height-top);
}
#app::after {
  bottom: 0;
  font-size: calc(var(--classification-height-bottom) * 0.7);
  height: var(--classification-height-bottom);
}
/* END classification banners */
</style>
