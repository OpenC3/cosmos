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

// @openc3/vue-common for unit tests: the mixins format.js borrows methods
// from. Add names here when the tool imports more from these entry points.
export const FormatValueBase = { methods: {} }
export const TimeFilters = { methods: {} }
export const CmdUtilities = { methods: {} }
// Not stubs: these need nothing else
export {
  convertToValue,
  removeQuotes,
} from '../../../openc3-vue-common/src/util/cmdUtilities.js'
export default {}
