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
import GamepadPanel from './GamepadPanel.vue'

// PANEL GAMEPAD: the controls of any target which implements GAMEPAD
export default function gamepadPanel(sdk) {
  setSdk(sdk)
  return {
    label: 'Gamepad',
    description: 'Sticks, triggers and buttons of a gamepad as they move',
    icon: 'mdi-controller',
    component: GamepadPanel,
    ontology: 'GAMEPAD 1',
    virtual: true,
    defaults: { w: 5, h: 7 },
    minSize: { w: 2, h: 4 },
    options: [sdk.POLLING_PERIOD_OPTION],
  }
}
