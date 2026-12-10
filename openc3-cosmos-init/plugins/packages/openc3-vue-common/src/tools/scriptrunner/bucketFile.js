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

// Helpers for the prompt() bucket_file option, which displays a text file from
// a bucket in the Script Runner prompt dialog. The path uses the same
// "BUCKET/path/to/file" form as open_bucket_dialog's default_path, e.g.
// "config/DEFAULT/targets_modified/INST/data/dump.csv".

// Returns the storage API URL that downloads the file, or throws an Error
// describing why the path is invalid.
export function bucketFileUrl(bucketFile) {
  const parts = String(bucketFile ?? '')
    .split('/')
    .filter((part) => part !== '' && part !== '.')
  if (parts.includes('..')) {
    throw new Error(`Invalid bucket file "${bucketFile}": '..' is not allowed`)
  }
  if (parts.length < 2) {
    throw new Error(
      `Invalid bucket file "${bucketFile}": expected BUCKET/path/to/file`,
    )
  }
  const bucket = parts.shift()
  if (!/^[A-Za-z0-9_]+$/.test(bucket)) {
    throw new Error(`Invalid bucket name "${bucket}"`)
  }
  const objectId = encodeURIComponent(parts.join('/'))
  const bucketEnv = `OPENC3_${bucket.toUpperCase()}_BUCKET`
  return `/openc3-api/storage/download_file/${objectId}?bucket=${bucketEnv}`
}

// The storage API returns file contents as Base64. atob() alone yields one
// character per byte, which garbles multi-byte UTF-8, so decode the bytes.
export function decodeBase64Text(base64) {
  const binary = atob(String(base64 ?? '').replaceAll(/\s/g, ''))
  const bytes = Uint8Array.from(binary, (char) => char.codePointAt(0))
  return new TextDecoder().decode(bytes)
}
