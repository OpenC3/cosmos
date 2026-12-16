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

// Node, but with .vue files compiled for the client. Vitest's own node
// environment compiles them for server rendering, which can't be mounted.
export default {
  name: 'vue-client',
  viteEnvironment: 'client',
  setup: () => ({ teardown: () => {} }),
}
