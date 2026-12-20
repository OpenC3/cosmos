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

// Prepends a tool's base path (e.g. /tools/cmdtlmserver) to a vue-router
// route and its children. js-common is shared by every tool through the
// runtime, so the tool passes its base path, usually its __BASE_URL__ define:
//   routes.forEach((route) => prependBasePath(route, __BASE_URL__))
const prependBasePath = function (route, basePath) {
  if (typeof basePath !== 'string') {
    throw new TypeError(
      'prependBasePath(route, basePath) needs the tool base path, e.g. __BASE_URL__',
    )
  }
  if (route.name !== 'NotFound') {
    route.path = `${basePath}/${route.path.replace(/^\//, '')}`
  }
  route.children?.forEach((child) => prependBasePath(child, basePath))
}

export { prependBasePath }
