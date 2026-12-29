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

// Closer than this counts as the same, as a supply measures with some error
const TOLERANCE = 0.02

// Whether an output is held at its current limit instead of its voltage setting,
// which supplies show as CC (constant current). `mode` is what the supply reports,
// or undefined if it doesn't, and then it's what the numbers say. All of them can
// be null.
export function isCurrentLimited({
  on,
  mode,
  setVoltage,
  setCurrent,
  voltage,
  current,
}) {
  if (!on) return false
  if (mode !== undefined) return mode === 'CC'
  if ([setVoltage, setCurrent, voltage, current].includes(null)) return false
  return (
    Math.abs(current) >= Math.abs(setCurrent) * (1 - TOLERANCE) &&
    Math.abs(voltage) < Math.abs(setVoltage) * (1 - TOLERANCE)
  )
}
