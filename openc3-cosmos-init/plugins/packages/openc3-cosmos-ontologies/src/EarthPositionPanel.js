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
import EarthPositionPanel from './EarthPositionPanel.vue'

// PANEL EARTH_POSITION: where any target which implements EARTH_POSITION is
export default function earthPositionPanel(sdk) {
  setSdk(sdk)
  return {
    label: 'Earth position',
    description: 'Map with the position and track of a target',
    icon: 'mdi-earth',
    component: EarthPositionPanel,
    ontology: 'EARTH_POSITION 0.1',
    virtual: true,
    defaults: { w: 6, h: 8 },
    minSize: { w: 2, h: 2 },
    options: [
      {
        name: 'VIEW',
        type: 'select',
        label: 'Map',
        default: 'WORLD',
        items: [
          { title: 'The whole world', value: 'WORLD' },
          { title: 'Zoom to the track', value: 'TRACK' },
        ],
      },
    ],
  }
}
