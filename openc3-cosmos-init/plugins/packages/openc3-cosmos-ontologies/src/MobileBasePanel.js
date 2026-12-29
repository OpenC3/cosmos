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
import MobileBasePanel from './MobileBasePanel.vue'

// PANEL MOBILE_BASE: controls any target which implements MOBILE_BASE
export default function mobileBasePanel(sdk) {
  setSdk(sdk)
  return {
    label: 'Mobile base',
    description: 'Stop, arm and disarm a robot or vehicle',
    icon: 'mdi-robot-mower-outline',
    component: MobileBasePanel,
    ontology: 'MOBILE_BASE 0.1',
    defaults: { w: 4, h: 5 },
    minSize: { w: 2, h: 3 },
    options: [sdk.CONFIRM_OPTION],
    // Until there are controls for driving, which need safety rules first
    hidden: true,
  }
}
