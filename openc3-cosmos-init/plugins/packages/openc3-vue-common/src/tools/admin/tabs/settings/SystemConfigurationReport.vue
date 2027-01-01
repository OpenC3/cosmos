<!--
# Copyright 2026 OpenC3, Inc.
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
  <v-card>
    <v-card-title> System configuration report </v-card-title>
    <v-card-subtitle>
      Download a report of what is installed and running in this scope.
    </v-card-subtitle>
    <v-alert v-model="showError" type="error" closable density="compact">
      Error generating report due to {{ errorText }}
    </v-alert>
    <v-card-actions>
      <v-btn
        color="success"
        variant="text"
        :loading="generating"
        data-test="generate-system-configuration-report"
        @click="generate"
      >
        Generate System Configuration Report
      </v-btn>
    </v-card-actions>
  </v-card>
</template>

<script setup>
import { ref } from 'vue'
import { Api, OpenC3Api } from '@openc3/js-common/services'
import { AceEditorUtils } from '@/components/ace'
import { useDownloadFile } from '@/composables'
import { execSql } from '../tsdb/tsdbApi'
import { generateReport } from './systemConfigurationReport.js'

const { saveBlob } = useDownloadFile()

const generating = ref(false)
const showError = ref(false)
const errorText = ref('')

async function generate() {
  generating.value = true
  showError.value = false
  try {
    const scope = globalThis.openc3Scope
    const date = new Date()
    const report = await generateReport({
      get: async (path) => (await Api.get(`/openc3-api/${path}`)).data,
      api: new OpenC3Api(),
      execSql,
      scope,
      date,
      editor: {
        language: AceEditorUtils.getDefaultScriptingLanguage(),
        vimMode: AceEditorUtils.isVimModeEnabled(),
      },
    })
    saveBlob(
      new Blob([report], { type: 'text/markdown' }),
      `${date.toISOString().slice(0, 19).replace(/[-T:]/g, '_')}_${scope}_system_configuration.md`,
    )
  } catch (error) {
    errorText.value = error.message
    showError.value = true
  } finally {
    generating.value = false
  }
}
</script>
