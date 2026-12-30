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

// The state a target reports, from an entry of useOntologyPanel's item(). A value
// which matches none of the item's states is reported as a number.
export function stateName(reported) {
  return String(reported?.value ?? 'UNKNOWN')
}
