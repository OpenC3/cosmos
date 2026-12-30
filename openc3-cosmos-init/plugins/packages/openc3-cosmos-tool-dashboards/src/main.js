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

import '@openc3/vue-common/styles'
import App from './App.vue'
import createRouter from './router'
import { createToolLifecycles } from '@openc3/vue-common/plugins'

export const { bootstrap, mount, unmount } = createToolLifecycles({
  component: App,
  createRouter,
})
