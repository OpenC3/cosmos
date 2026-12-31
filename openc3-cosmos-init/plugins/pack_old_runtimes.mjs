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

// Usage: node pack_old_runtimes.mjs <folder>
//
// Packs each older runtime's vue-common (OLD_RUNTIMES) into a .tgz in <folder>,
// ready to publish. In this workspace every package needs its own name, but on
// npm they're all @openc3/vue-common: 8.0.0 is the current runtime's and
// 8.0.0-vuetify3-v1 is the one for vue3-vuetify3-v1. Build the packages first.

import { execFileSync } from 'node:child_process'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { pathToFileURL } from 'node:url'
import {
  OLD_RUNTIMES,
  RUNTIME_PACKAGE,
  versionSuffix,
} from './packages/openc3-js-common/viteRuntimePlugin.mjs'

// The package.json to publish for a workspace package such as
// @openc3/vue-common-vuetify3, which has the runtime's vue-common
export function publishedPackage({ private: _private, ...pkg }, runtime) {
  if (!pkg.name.startsWith(`${RUNTIME_PACKAGE}-`)) {
    throw new Error(`${pkg.name} isn't named ${RUNTIME_PACKAGE}-<vuetify>`)
  }
  const version = `${pkg.version}${versionSuffix(runtime)}`
  return { ...pkg, name: RUNTIME_PACKAGE, version }
}

function pack(name, runtime, destination) {
  const work = fs.mkdtempSync(path.join(os.tmpdir(), 'pack-old-runtime-'))
  try {
    const run = (cwd, command, ...args) =>
      execFileSync(command, args, { cwd, stdio: 'inherit' })
    const folder = path.join(
      import.meta.dirname,
      'packages',
      name.replace('@openc3/', 'openc3-'),
    )
    if (!fs.existsSync(path.join(folder, 'dist', 'shell.css'))) {
      throw new Error(`${name} isn't built: run pnpm build:common first`)
    }
    // Packing in the workspace replaces workspace:* with real versions
    run(folder, 'pnpm', 'pack', '--out', path.join(work, 'workspace.tgz'))
    run(work, 'tar', '-xzf', 'workspace.tgz')
    const dir = path.join(work, 'package')
    const file = path.join(dir, 'package.json')
    const source = JSON.parse(fs.readFileSync(file, 'utf8'))
    const pkg = publishedPackage(source, runtime)
    fs.writeFileSync(file, `${JSON.stringify(pkg, null, 2)}\n`)
    run(dir, 'pnpm', 'pack', '--pack-destination', destination)
  } finally {
    fs.rmSync(work, { recursive: true, force: true })
  }
}

if (import.meta.url === pathToFileURL(process.argv[1]).href) {
  if (!process.argv[2]) {
    throw new Error('Usage: node pack_old_runtimes.mjs <folder>')
  }
  const destination = path.resolve(process.argv[2])
  fs.mkdirSync(destination, { recursive: true })
  for (const [runtime, name] of Object.entries(OLD_RUNTIMES)) {
    pack(name, runtime, destination)
  }
}
