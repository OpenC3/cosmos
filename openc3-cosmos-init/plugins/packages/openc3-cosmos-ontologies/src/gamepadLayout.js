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

// Where each control of a GAMEPAD is drawn, in the units of GamepadPanel's
// viewBox. Buttons are { name, x, y } around their center, plus r for round ones
// or w and h.

export const WIDTH = 320
export const HEIGHT = 208

export const STICKS = [
  { name: 'LEFT', button: 'BUTTON_LEFT_STICK', x: 118, y: 136 },
  { name: 'RIGHT', button: 'BUTTON_RIGHT_STICK', x: 202, y: 136 },
]
export const STICK_RADIUS = 25
export const KNOB_RADIUS = 10

export const TRIGGERS = [
  { name: 'LEFT_TRIGGER', button: 'BUTTON_LEFT_TRIGGER', x: 66, y: 14 },
  { name: 'RIGHT_TRIGGER', button: 'BUTTON_RIGHT_TRIGGER', x: 254, y: 14 },
]
export const TRIGGER_WIDTH = 60
export const TRIGGER_HEIGHT = 20

export const BUTTONS = [
  { name: 'BUTTON_LEFT_SHOULDER', x: 66, y: 36, w: 72, h: 12 },
  { name: 'BUTTON_RIGHT_SHOULDER', x: 254, y: 36, w: 72, h: 12 },

  { name: 'BUTTON_TOP', x: 254, y: 72, r: 9 },
  { name: 'BUTTON_LEFT', x: 234, y: 92, r: 9 },
  { name: 'BUTTON_RIGHT', x: 274, y: 92, r: 9 },
  { name: 'BUTTON_BOTTOM', x: 254, y: 112, r: 9 },

  { name: 'DPAD_UP', x: 66, y: 74, w: 14, h: 18 },
  { name: 'DPAD_LEFT', x: 48, y: 92, w: 18, h: 14 },
  { name: 'DPAD_RIGHT', x: 84, y: 92, w: 18, h: 14 },
  { name: 'DPAD_DOWN', x: 66, y: 110, w: 14, h: 18 },

  { name: 'BUTTON_SELECT', x: 116, y: 74, w: 10, h: 16 },
  { name: 'BUTTON_START', x: 204, y: 74, w: 10, h: 16 },
  { name: 'BUTTON_TOUCHPAD', x: 160, y: 76, w: 60, h: 28 },
  { name: 'BUTTON_HOME', x: 160, y: 110, r: 8 },
  { name: 'BUTTON_CAPTURE', x: 140, y: 100, w: 12, h: 6 },
  { name: 'BUTTON_CHAT', x: 180, y: 100, w: 12, h: 6 },
  { name: 'BUTTON_MUTE', x: 160, y: 132, w: 14, h: 6 },

  // On the back of a controller, so below the outline
  { name: 'BUTTON_LEFT_FUNCTION', x: 118, y: 172, w: 22, h: 6 },
  { name: 'BUTTON_RIGHT_FUNCTION', x: 202, y: 172, w: 22, h: 6 },
  { name: 'BUTTON_LEFT_PADDLE', x: 118, y: 187, w: 44, h: 9 },
  { name: 'BUTTON_RIGHT_PADDLE', x: 202, y: 187, w: 44, h: 9 },
  { name: 'BUTTON_LEFT_LOWER_PADDLE', x: 118, y: 200, w: 44, h: 9 },
  { name: 'BUTTON_RIGHT_LOWER_PADDLE', x: 202, y: 200, w: 44, h: 9 },
]

export const OUTLINE =
  'M66 48 H254 C292 48 302 78 306 116 C310 154 312 196 288 196 C264 196 256 166 236 166 H84 C64 166 56 196 32 196 C8 196 10 154 14 116 C18 78 28 48 66 48 Z'
