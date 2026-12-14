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

import { describe, expect, it } from 'vitest'
import { bucketFileUrl, decodeBase64Text } from '../bucketFile.js'

describe('bucketFileUrl', () => {
  it('maps the bucket to its env name and encodes the path', () => {
    expect(
      bucketFileUrl('config/DEFAULT/targets_modified/INST/data/dump.csv'),
    ).toBe(
      '/openc3-api/storage/download_file/DEFAULT%2Ftargets_modified%2FINST%2Fdata%2Fdump.csv?bucket=OPENC3_CONFIG_BUCKET',
    )
  })

  it('ignores leading, doubled, and dot segments', () => {
    expect(bucketFileUrl('/LOGS//DEFAULT/./a b.txt')).toBe(
      '/openc3-api/storage/download_file/DEFAULT%2Fa%20b.txt?bucket=OPENC3_LOGS_BUCKET',
    )
  })

  it('rejects paths without a file', () => {
    expect(() => bucketFileUrl('config')).toThrow(/BUCKET\/path\/to\/file/)
    expect(() => bucketFileUrl('')).toThrow(/BUCKET\/path\/to\/file/)
    expect(() => bucketFileUrl(null)).toThrow(/BUCKET\/path\/to\/file/)
  })

  it('rejects traversal and odd bucket names', () => {
    expect(() => bucketFileUrl('config/DEFAULT/../x.txt')).toThrow(/'\.\.'/)
    expect(() => bucketFileUrl('con?fig/DEFAULT/x.txt')).toThrow(
      /Invalid bucket name/,
    )
  })
})

describe('decodeBase64Text', () => {
  it('decodes multi-byte UTF-8 and keeps whitespace', () => {
    const text = '  {\n    "temp": "25 °C"\n  }\n'
    const base64 = Buffer.from(text, 'utf8').toString('base64')
    // Ruby's Base64.encode64 inserts a newline every 60 characters
    const wrapped = base64.replaceAll(/(.{60})/g, '$1\n')
    expect(decodeBase64Text(wrapped)).toBe(text)
  })
})
