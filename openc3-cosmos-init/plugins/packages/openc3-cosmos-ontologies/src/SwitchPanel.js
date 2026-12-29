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
import SwitchPanel from './SwitchPanel.vue'

// PANEL SWITCH: controls any target which implements SWITCH
export default function switchPanel(sdk) {
  setSdk(sdk)
  return {
    label: 'Switch',
    description: 'Turn something on and off, with its reported state',
    icon: 'mdi-toggle-switch-outline',
    component: SwitchPanel,
    ontology: 'SWITCH 0.1',
    defaults: { w: 3, h: 4 },
    minSize: { w: 2, h: 3 },
    // One click, as people expect of a switch
    options: [{ ...sdk.CONFIRM_OPTION, default: 'CLICK' }],
  }
}
