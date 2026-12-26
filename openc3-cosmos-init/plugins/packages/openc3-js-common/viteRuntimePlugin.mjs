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

import { createHash } from 'node:crypto'
import fs from 'node:fs'
import { createRequire } from 'node:module'
import path from 'node:path'
import { pathToFileURL } from 'node:url'

// A runtime is the set of shared frontend libraries a tool or widget is built
// against and loads through the import map: vue, vuetify, vue-router, pinia,
// and the ES builds of @openc3/js-common and @openc3/vue-common. Each runtime
// lives in its own folder, public/js/runtime/<runtime>/ in tool-base.
//
// A runtime is named vue<major>-vuetify<major>-v<n>, e.g. vue3-vuetify3-v1.
// Within a runtime, changes have to be backwards compatible: a plugin built
// against it must keep working on every later COSMOS that still serves it.
// Any breaking change needs a new runtime name and folder, and the old runtime
// stays in the image for the plugins built against it:
// - a vue or vuetify major starts a new name at v1 (vue3-vuetify4-v1)
// - any other breaking change, such as a vue-router or pinia major or
//   removing or changing anything plugins use from js-common or vue-common,
//   increments n (vue3-vuetify3-v2)
//
// Plugins share only the plugin API of js-common and vue-common:
//   /^@openc3\/(js-common\/(services|utils)|vue-common\/(components|composables|icons|plugins|util|widgets))$/
// The vue-common tools/* exports are COSMOS's own tool internals and may change
// within a runtime. COSMOS's tools are built with the runtime, so they share
// every export (/^@openc3\/(js|vue)-common\/(?!styles$)/). A plugin that
// imports tools/* bundles its own copy.
//
// RUNTIME is the runtime this version of js-common and vue-common belongs
// to. Change it here (and only here) for a breaking change; the tool-base
// build, the plugins built against these packages and the release audit
// (scripts/release/package_audit_lib.rb) all read it from this file.
//
// runtimeManifestPlugin() goes in every plugin's vite config. It writes
// openc3-runtime.json next to the plugin's built files, naming RUNTIME, and
// COSMOS reads it when it installs the plugin: it refuses a plugin built
// against a runtime it doesn't serve, and when a plugin's runtime isn't the
// default one (the one the top-level imports point at), /openc3-api/map.json
// scopes the plugin's folder to its runtime. A plugin without a manifest uses
// the default runtime.
//
// runtimePlugin() is for the tool-base build only. It copies the ES build
// (dist/**/*.js) of each package into js/runtime/<runtime>/<package>-<content
// hash>/ in the build output, then adds to js/importmap.json:
// - an import for each export of each package
// - a scope for js/runtime/<runtime>/, so the runtime's own modules (vue-common
//   importing vue, vuetify or js-common) resolve within the runtime. Without
//   it, an old runtime's vue-common would import the newest runtime's vuetify
//   once the image serves more than one.
//
// The content hash in the folder name changes whenever the files do, so a
// browser never reuses an old copy and the files can be cached (see
// BucketUtilities.get_cache_control). The files are minified unless the build
// writes sourcemaps (the coverage build), which copies them as they are along
// with their .map files.
export const RUNTIME = 'vue3-vuetify3-v1'

// The file runtimeManifestPlugin writes and COSMOS reads when it installs a
// tool, widget or panel (OpenC3::FrontendRuntime)
export const RUNTIME_MANIFEST = 'openc3-runtime.json'

const RUNTIME_NAME = /^vue\d+-vuetify\d+-v\d+$/
const DEFAULT_PACKAGES = ['@openc3/js-common', '@openc3/vue-common']

// Vite's minify, from the vite of the project at root. An import of 'vite'
// here would resolve from wherever this package sits, which needn't have
// vite: a link: dependency gets no dependencies installed (the enterprise
// image links /openc3-js-common, outside its pnpm workspace).
export async function loadMinify(root) {
  const require = createRequire(path.join(root, 'package.json'))
  const vite = await import(pathToFileURL(require.resolve('vite')).href)
  return vite.minify
}

export const runtimeManifestPlugin = () => ({
  name: 'openc3-runtime-manifest',
  apply: 'build',
  generateBundle() {
    const pkg = JSON.parse(
      fs.readFileSync(path.join(import.meta.dirname, 'package.json'), 'utf8'),
    )
    this.emitFile({
      type: 'asset',
      fileName: RUNTIME_MANIFEST,
      source: `${JSON.stringify({ runtime: RUNTIME, version: pkg.version }, null, 2)}\n`,
    })
  },
})

export const runtimePlugin = ({
  runtime = RUNTIME,
  packages = DEFAULT_PACKAGES,
} = {}) => {
  if (!RUNTIME_NAME.test(runtime ?? '')) {
    throw new Error(
      `runtimePlugin needs a runtime named vue<major>-vuetify<major>-v<n>, got ${runtime}`,
    )
  }
  let config
  return {
    name: 'openc3-runtime',
    apply: 'build',
    configResolved(resolved) {
      config = resolved
    },
    async closeBundle() {
      const outDir = path.resolve(config.root, config.build.outDir)
      const runtimeUrl = `/js/runtime/${runtime}/`
      const runtimeDir = path.join(outDir, runtimeUrl)
      if (!fs.existsSync(runtimeDir)) {
        throw new Error(
          `${runtimeDir} doesn't exist: the vendored vue and vuetify for runtime ${runtime} belong in public${runtimeUrl}`,
        )
      }
      const importmapPath = path.join(outDir, 'js', 'importmap.json')
      const importmap = JSON.parse(fs.readFileSync(importmapPath, 'utf8'))
      const sourcemap = Boolean(config.build.sourcemap)
      const minify = sourcemap ? undefined : await loadMinify(config.root)
      const shared = await Promise.all(
        packages.map((name) =>
          sharePackage(name, config.root, runtimeDir, runtimeUrl, minify),
        ),
      )
      for (const { name, url, imports } of shared) {
        Object.assign(importmap.imports, imports)
        config.logger.info(`Runtime ${runtime}: ${name} at ${url}`)
      }
      // Everything the runtime holds resolves within it
      const scope = Object.fromEntries(
        Object.entries(importmap.imports).filter(([, url]) =>
          url.startsWith(runtimeUrl),
        ),
      )
      importmap.scopes = { ...importmap.scopes, [runtimeUrl]: scope }
      fs.writeFileSync(importmapPath, `${JSON.stringify(importmap, null, 2)}\n`)
    },
  }
}

// Copy one package's ES build to <runtimeDir>/<package>-<hash>/ and return
// the import map entries for its exports. Without minify (the coverage build)
// it copies the files as they are, with their sourcemaps.
async function sharePackage(name, root, runtimeDir, runtimeUrl, minify) {
  const sourcemap = !minify
  const pkgDir = fs.realpathSync(path.join(root, 'node_modules', name))
  const pkg = JSON.parse(
    fs.readFileSync(path.join(pkgDir, 'package.json'), 'utf8'),
  )
  const distDir = path.join(pkgDir, 'dist')
  const files = listFiles(distDir).filter(
    (file) => file.endsWith('.js') || (sourcemap && file.endsWith('.js.map')),
  )
  if (files.length === 0) {
    throw new Error(`${name} has no ES build in ${distDir}`)
  }
  const hash = createHash('sha256')
  for (const file of files) {
    hash.update(file)
    hash.update(fs.readFileSync(path.join(distDir, file)))
  }
  const folder = `${name.replace('@', '').replace('/', '-')}-${hash.digest('hex').slice(0, 20)}`
  const destDir = path.join(runtimeDir, folder)
  await Promise.all(
    files.map(async (file) => {
      const dest = path.join(destDir, file)
      fs.mkdirSync(path.dirname(dest), { recursive: true })
      const source = fs.readFileSync(path.join(distDir, file), 'utf8')
      if (sourcemap || !file.endsWith('.js')) {
        fs.writeFileSync(dest, source)
        return
      }
      const result = await minify(file, source, { module: true })
      if (result.errors?.length) {
        throw new Error(
          `Minifying ${name}/dist/${file} failed: ${result.errors.map((e) => e.message).join(', ')}`,
        )
      }
      fs.writeFileSync(dest, result.code)
    }),
  )
  const url = `${runtimeUrl}${folder}/`
  const imports = {}
  for (const [subpath, target] of Object.entries(pkg.exports ?? {})) {
    const file = typeof target === 'string' ? target : target.import
    if (!file?.endsWith('.js')) continue
    imports[path.posix.join(name, subpath)] =
      `${url}${path.posix.relative('./dist', file)}`
  }
  return { name, url, imports }
}

// Every file under dir, as paths relative to it
function listFiles(dir, prefix = '') {
  return fs.readdirSync(dir, { withFileTypes: true }).flatMap((entry) => {
    const rel = path.posix.join(prefix, entry.name)
    return entry.isDirectory()
      ? listFiles(path.join(dir, entry.name), rel)
      : [rel]
  })
}
