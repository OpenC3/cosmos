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

import { build } from 'vite'
import { panelConfig } from './vite-panel.config.js'

// Each panel's entry file in src and its type. The types also need a PANEL line in
// plugin.txt.
const PANELS = {
  BatteryPanel: 'BATTERY',
  EarthPositionPanel: 'EARTH_POSITION',
  GamepadPanel: 'GAMEPAD',
  HumiditySensorPanel: 'HUMIDITY_SENSOR',
  ImuPanel: 'IMU',
  LightPanel: 'LIGHT',
  MobileBasePanel: 'MOBILE_BASE',
  PowerSupplyPanel: 'POWER_SUPPLY',
  SwitchPanel: 'SWITCH',
  TemperatureSensorPanel: 'TEMPERATURE_SENSOR',
}

await Promise.all(
  Object.entries(PANELS).map(([name, type]) => build(panelConfig(name, type))),
)
