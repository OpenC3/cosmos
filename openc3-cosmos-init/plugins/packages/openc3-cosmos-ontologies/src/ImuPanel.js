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
import ImuPanel from './ImuPanel.vue'

// PANEL IMU: the measurements of any target which implements IMU
export default function imuPanel(sdk) {
  setSdk(sdk)
  return {
    label: 'IMU',
    description: 'Rotation, acceleration and magnetic field in each axis',
    icon: 'mdi-axis-arrow',
    component: ImuPanel,
    ontology: 'IMU 0.1',
    virtual: true,
    defaults: { w: 5, h: 7 },
    minSize: { w: 2, h: 5 },
    options: [sdk.POLLING_PERIOD_OPTION],
  }
}
