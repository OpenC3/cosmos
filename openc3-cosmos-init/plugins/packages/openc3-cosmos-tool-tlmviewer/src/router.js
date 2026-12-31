/*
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
*/

import { createRouter } from 'vue-router'
import { prependBasePath } from '@openc3/js-common/utils'
import { NotFound } from '@openc3/vue-common/components'

const routes = [
  {
    // The screen can include subdirectories of TARGET/screens/, e.g.
    // /tools/tlmviewer/INST/SUB/FOO opens screen SUB/FOO
    path: '/:target?/:screen(.*)?',
    name: 'TlmViewer',
    component: () => import('./tools/TlmViewer/TlmViewer.vue'),
  },
  {
    path: '/:pathMatch(.*)*',
    name: 'NotFound',
    component: NotFound,
  },
]
routes.forEach((route) => prependBasePath(route, __BASE_URL__))

export default function createToolRouter(history) {
  return createRouter({ history, routes })
}
