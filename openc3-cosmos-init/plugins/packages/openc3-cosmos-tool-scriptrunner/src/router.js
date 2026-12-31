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

import { createRouter } from 'vue-router'
import { prependBasePath } from '@openc3/js-common/utils'
import { NotFound } from '@openc3/vue-common/components'
import { ScriptRunner } from '@openc3/vue-common/tools/scriptrunner'

const routes = [
  {
    path: '/:id?',
    name: 'ScriptRunner',
    component: ScriptRunner,
  },
  {
    path: '/:pathMatch(.)*',
    name: 'NotFound',
    component: NotFound,
  },
]
routes.forEach((route) => prependBasePath(route, __BASE_URL__))

export default function createToolRouter(history) {
  return createRouter({ history, routes })
}
