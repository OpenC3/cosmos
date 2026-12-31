/*
# Copyright 2026 OpenC3, Inc.
# All Rights Reserved.
#
# This file may also be used under the terms of a commercial license
# if purchased from OpenC3, Inc.
*/

import { createRouter } from 'vue-router'
import { prependBasePath } from '@openc3/js-common/utils'
import { NotFound } from '@openc3/vue-common/components'

const routes = [
  {
    path: '/',
    name: 'jruby',
    component: () => import('./tools/<%= tool_name %>/<%= tool_name %>.vue'),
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
