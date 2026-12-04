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

// Type and component name DataViewer stores in a tab for an entry in its
// components list. Built-in components are just themselves while user
// widgets (DATAVIEWERXXX) are loaded by the DynamicComponent as XxxWidget.
export function componentFor(component) {
  if (component.value.includes('DATAVIEWER')) {
    const name =
      component.value.charAt(0).toUpperCase() +
      component.value.slice(1).toLowerCase()
    return { type: 'DynamicComponent', component: `${name}Widget` }
  }
  return { type: component.value, component: component.value }
}
