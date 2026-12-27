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
import PowerSupplyPanel from './PowerSupplyPanel.vue'

// PANEL POWER_SUPPLY: controls any target which implements POWER_SUPPLY
export default function powerSupplyPanel(sdk) {
  setSdk(sdk)
  return {
    label: 'Power supply',
    description: 'Output, measurements and settings of a power supply channel',
    icon: 'mdi-power-plug-outline',
    component: PowerSupplyPanel,
    ontology: 'POWER_SUPPLY 0.1',
    defaults: { w: 5, h: 6 },
    minSize: { w: 2, h: 5 },
    options: [sdk.CONFIRM_OPTION],
  }
}
