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

import { setSdk } from './panelSdk'
import LightPanel from './LightPanel.vue'

// PANEL LIGHT: controls any target which implements LIGHT
export default function lightPanel(sdk) {
  setSdk(sdk)
  return {
    label: 'Light',
    description: 'Turn a light on and off, and set its brightness and color',
    icon: 'mdi-lightbulb-outline',
    component: LightPanel,
    ontology: 'LIGHT 0.1',
    defaults: { w: 4, h: 6 },
    minSize: { w: 2, h: 5 },
  }
}
