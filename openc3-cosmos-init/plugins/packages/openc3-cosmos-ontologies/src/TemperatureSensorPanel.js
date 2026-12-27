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
import TemperatureSensorPanel from './TemperatureSensorPanel.vue'

// PANEL TEMPERATURE_SENSOR: the reading of any target which implements TEMPERATURE_SENSOR
export default function temperatureSensorPanel(sdk) {
  setSdk(sdk)
  return {
    label: 'Temperature',
    description: 'Temperature with its limits and trend',
    icon: 'mdi-thermometer',
    component: TemperatureSensorPanel,
    ontology: 'TEMPERATURE_SENSOR 0.1',
    virtual: true,
    titleOnlyWhenNarrow: true,
    defaults: { w: 3, h: 4 },
    minSize: { w: 1, h: 2 },
    options: [
      {
        name: 'GRAPH',
        type: 'boolean',
        label: 'Show graph',
        default: true,
      },
    ],
  }
}
