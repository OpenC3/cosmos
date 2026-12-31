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
    <v-container :id="target">
      <div class="text-display-medium text-center">{{ target }}</div>
      <v-row>
        <v-col class="ml-3 text-headline-large">Commands</v-col>
      </v-row>
      <v-row
        v-for="packet in commands"
        :key="packet.packetName"
        density="compact"
        class="mb-4"
      >
        <v-col :cols="12">
          <packet
            :packet="packet"
            :columns="columns"
            :hide-ignored="hideIgnored"
            :hide-derived="hideDerived"
            :ignored="ignoredParams"
          />
        </v-col>
      </v-row>
      <v-row>
        <v-col class="ml-3 text-headline-large">Telemetry</v-col>
      </v-row>
      <v-row
        v-for="packet in telemetry"
        :key="packet.packetName"
        density="compact"
        class="mb-4"
      >
        <v-col :cols="12">
          <packet
            :packet="packet"
            :columns="columns"
            :hide-ignored="hideIgnored"
            :hide-derived="hideDerived"
            :ignored="ignoredItems"
          />
        </v-col>
      </v-row>
    </v-container>
  </v-card>
</template>

<script>
import { OpenC3Api } from '@openc3/js-common/services'
import Packet from './Packet'

export default {
  components: {
    Packet,
  },
  props: {
    target: {
      type: String,
      required: true,
    },
    columns: {
      type: Number,
      required: true,
    },
    hideIgnored: {
      type: Boolean,
      required: true,
    },
    hideDerived: {
      type: Boolean,
      required: true,
    },
  },
  data() {
    return {
      api: null,
      commands: [],
      telemetry: [],
      ignoredParams: [],
      ignoredItems: [],
    }
  },

  created() {
    this.api = new OpenC3Api()
    this.api.get_target(this.target).then((target) => {
      this.ignoredParams = target.ignored_parameters
      this.ignoredItems = target.ignored_items
    })
    // TODO: Test with large DB as this returns ALL commands
    this.api.get_all_cmds(this.target).then((packets) => {
      this.commands = packets
    })
    this.api.get_all_tlm(this.target).then((packets) => {
      this.telemetry = packets
    })
  },
}
</script>
