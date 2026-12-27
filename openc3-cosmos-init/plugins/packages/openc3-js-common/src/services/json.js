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

import { parse, isInteger, isSafeNumber } from 'lossless-json'

// Large integers become BigInts, so they keep all their digits
export function parseJson(text) {
  return parse(text, undefined, (value) =>
    isInteger(value) && !isSafeNumber(value)
      ? BigInt(value)
      : Number.parseFloat(value),
  )
}
