/*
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
*/

import { fileURLToPath } from 'node:url'
import vue from '@vitejs/plugin-vue'
import { defineConfig } from 'vitest/config'

// Unit tests run in Node, mostly for the pure modules (e.g. the command string
// parser). The vue plugin lets a spec import a simple component, but anything
// that needs a browser or a running COSMOS belongs in the Playwright tests.
export default defineConfig({
  plugins: [vue()],
  resolve: {
    alias: {
      // Use the source so the tests don't need js-common built first
      '@openc3/js-common/services': fileURLToPath(
        new URL('../openc3-js-common/src/services/index.js', import.meta.url),
      ),
    },
  },
  test: {
    environment: './tests/vueClientEnvironment.js',
    include: ['src/**/__tests__/**/*.spec.js'],
  },
})
