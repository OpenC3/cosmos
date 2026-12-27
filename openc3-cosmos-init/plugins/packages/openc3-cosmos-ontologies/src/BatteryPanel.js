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
import BatteryPanel from './BatteryPanel.vue'

// PANEL BATTERY: the battery of any target which implements BATTERY
export default function batteryPanel(sdk) {
  setSdk(sdk)
  return {
    label: 'Battery',
    description: 'Charge, voltage and current of a battery',
    icon: 'mdi-battery-medium',
    component: BatteryPanel,
    ontology: 'BATTERY 1',
    virtual: true,
    titleOnlyWhenNarrow: true,
    defaults: { w: 3, h: 3 },
    minSize: { w: 1, h: 2 },
  }
}
