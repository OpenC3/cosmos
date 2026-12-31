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
import { scopeRuntimeCss } from './scopeRuntimeCss.mjs'

// A runtime is the set of shared frontend libraries a tool or widget is built
// against and loads through the import map: vue, vuetify, vue-router, pinia,
// and the ES builds of @openc3/js-common and @openc3/vue-common. A page has to
// have one vue, as a widget from one runtime renders inside a tool from another,
// so in tool-base's public/js/runtime/:
// - vue<major>/ has vue, vue-router, pinia and js-common, shared by every
//   runtime of that vue major
// - <runtime>/ has the runtime's own vuetify, its CSS and vue-common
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
// openc3-runtime.json next to the plugin's built files, naming its runtime, and
// COSMOS reads it when it installs the plugin: it refuses a plugin that names
// no runtime or one it doesn't serve, and when a plugin's runtime isn't the
// default one (the one the top-level imports point at), /openc3-api/map.json
// scopes the plugin's folder to its runtime.
//
// runtimePlugin() is for the tool-base build only. It copies the ES build
// (dist/**/*.js) of each package into <package>-<content hash>/ in the folders
// above, limits each runtime's CSS to its own part of the page (see
// scopeRuntimeCss.mjs) and links it from index.html, then adds to
// js/importmap.json:
// - an import for each export of each package
// - a scope for js/runtime/<runtime>/, so the runtime's own modules (vue-common
//   importing vue, vuetify or js-common) resolve within the runtime. Without
//   it, an old runtime's vue-common would import the newest runtime's vuetify.
//
// The content hash in the folder name changes whenever the files do, so a
// browser never reuses an old copy and the files can be cached (see
// BucketUtilities.get_cache_control). The files are minified unless the build
// writes sourcemaps (the coverage build), which copies them as they are along
// with their .map files.
//
// When a new vuetify major makes a new runtime, copy vue-common to
// openc3-vue-common-vuetify<old major>, as its README describes, and add it to
// OLD_RUNTIMES.
export const RUNTIME = 'vue3-vuetify4-v1'

// The file runtimeManifestPlugin writes and COSMOS reads when it installs a
// tool, widget or panel (OpenC3::FrontendRuntime)
export const RUNTIME_MANIFEST = 'openc3-runtime.json'

const RUNTIME_NAME = /^vue\d+-vuetify\d+-v\d+$/
const SHARED_PACKAGE = '@openc3/js-common'
export const RUNTIME_PACKAGE = '@openc3/vue-common'
const STYLES = `${RUNTIME_PACKAGE}/styles`
// The older runtimes COSMOS still serves, and the package with each one's
// version of vue-common. Its dist/shell.css has COSMOS's overrides of that
// vuetify's styles. The tool-base project needs each package as a dependency.
// These names are only for this workspace: pack_old_runtimes.mjs publishes them
// to npm as versions of @openc3/vue-common, e.g. 8.0.0-vuetify3-v1.
export const OLD_RUNTIMES = {
  'vue3-vuetify3-v1': '@openc3/vue-common-vuetify3',
}

// What an older runtime's vue-common adds to its npm version. It has the
// runtime's v<n>, as COSMOS can serve two runtimes of one vuetify major.
export const versionSuffix = (runtime) => runtime.replace(/^vue\d+/, '')

// Vite's minify, from the vite of the project at root. An import of 'vite'
// here would resolve from wherever this package sits, which needn't have
// vite: a link: dependency gets no dependencies installed (the enterprise
// image links /openc3-js-common, outside its pnpm workspace).
export async function loadMinify(root) {
  return (await loadVite(root)).minify
}

// The package.json of a package the project has installed, if any
function installedPackage(root, name) {
  for (let dir = path.resolve(root); ; dir = path.dirname(dir)) {
    const file = path.join(dir, 'node_modules', name, 'package.json')
    if (fs.existsSync(file)) return JSON.parse(fs.readFileSync(file, 'utf8'))
    if (dir === path.dirname(dir)) return undefined
  }
}

// ^8.0.0-vuetify3-v1 also matches 8.0.0, so a version range can silently install
// the vue-common of another runtime
function checkVueCommon(root, runtime) {
  // In this workspace a package can have the old runtime's vue-common beside
  // the current one, to build some of its widgets against each
  const old = OLD_RUNTIMES[runtime]
  if (old && installedPackage(root, old)) return
  const installed = installedPackage(root, RUNTIME_PACKAGE)
  const actual = /\d+/.exec(installed?.dependencies?.vuetify)?.[0]
  const expected = /-vuetify(\d+)-/.exec(runtime)[1]
  if (!actual || actual === expected) return
  const suffix = old ? versionSuffix(runtime) : ''
  throw new Error(
    `The runtime ${runtime} needs the ${RUNTIME_PACKAGE} for Vuetify ${expected}, but ${installed.version} is for Vuetify ${actual}. In package.json, set "${RUNTIME_PACKAGE}": "${jsCommonVersion()}${suffix}" (an exact version, without ^).`,
  )
}

function jsCommonVersion() {
  return JSON.parse(
    fs.readFileSync(path.join(import.meta.dirname, 'package.json'), 'utf8'),
  ).version
}

// runtime is the one to build against: this version's own, or an older one
// COSMOS still serves, e.g. 'vue3-vuetify3-v1' to keep a plugin on Vuetify 3
export const runtimeManifestPlugin = ({ runtime } = {}) => {
  const served = [RUNTIME, ...Object.keys(OLD_RUNTIMES)]
  // No default: it would move a plugin to a newer Vuetify than it was written
  // for when its author updates js-common
  if (!served.includes(runtime)) {
    throw new Error(
      runtime
        ? `runtimeManifestPlugin: COSMOS has no runtime ${runtime}, only ${served.join(', ')}`
        : `runtimeManifestPlugin needs a runtime, e.g. runtimeManifestPlugin({ runtime: '${RUNTIME}' }). COSMOS has ${served.join(', ')}`,
    )
  }
  let logger
  return {
    name: 'openc3-runtime-manifest',
    apply: 'build',
    enforce: 'pre',
    configResolved(config) {
      logger = config.logger
      checkVueCommon(config.root, runtime)
    },
    // COSMOS already loads these, limited to the runtime's part of the page. A
    // bundled copy isn't limited, so it would restyle all of COSMOS.
    resolveId(source) {
      if (source === STYLES) return `\0${STYLES}`
    },
    load(id) {
      if (id !== `\0${STYLES}`) return
      logger.info(`Left out ${STYLES}: COSMOS already loads it`)
      return ''
    },
    generateBundle() {
      const version = jsCommonVersion()
      this.emitFile({
        type: 'asset',
        fileName: RUNTIME_MANIFEST,
        source: `${JSON.stringify({ runtime, version }, null, 2)}\n`,
      })
    },
  }
}

export const runtimePlugin = ({
  runtime = RUNTIME,
  oldRuntimes = OLD_RUNTIMES,
} = {}) => {
  if (!RUNTIME_NAME.test(runtime ?? '')) {
    throw new Error(
      `runtimePlugin needs a runtime named vue<major>-vuetify<major>-v<n>, got ${runtime}`,
    )
  }
  let config
  let vite
  let shared
  let runtimes
  let failed = false
  return {
    name: 'openc3-runtime',
    apply: 'build',
    configResolved(resolved) {
      config = resolved
    },
    // The import map is known before the build: the vendored libraries in
    // public/js/importmap.json plus each package's folder, which is named by
    // the hash of its dist files
    async buildStart() {
      vite = await loadVite(config.root)
      const { imports, scopes = {} } = JSON.parse(
        fs.readFileSync(
          path.join(config.publicDir, 'js', 'importmap.json'),
          'utf8',
        ),
      )
      const plan = (name, dir, url) =>
        planPackage(name, dir, url, Boolean(config.build.sourcemap))
      const installed = (name) =>
        fs.realpathSync(path.join(config.root, 'node_modules', name))
      const sharedUrl = `/js/runtime/${runtime.split('-')[0]}/`
      shared = plan(SHARED_PACKAGE, installed(SHARED_PACKAGE), sharedUrl)
      shared.runtimeUrl = sharedUrl
      runtimes = [
        { name: runtime, common: RUNTIME_PACKAGE, vendored: {} },
        ...Object.entries(oldRuntimes).map(([name, common]) => ({
          name,
          common,
          vendored: scopes[`/js/runtime/${name}/`],
        })),
      ].map(({ name, common, vendored }) => {
        const url = `/js/runtime/${name}/`
        // Imported by the same name in every runtime
        const own = plan(RUNTIME_PACKAGE, installed(common), url)
        return {
          name,
          url,
          plan: own,
          imports: {
            ...imports,
            ...vendored,
            ...shared.imports,
            ...own.imports,
          },
        }
      })
    },
    // tool-base's own chunks import the shared packages by URL, so the
    // browser can load tool-base natively (es-module-shims skips it)
    outputOptions(options) {
      return { ...options, paths: (id) => runtimes[0].imports[id] ?? id }
    },
    // closeBundle runs even when the build failed. Its own error would then
    // replace the build's, so it does nothing.
    buildEnd(error) {
      failed = Boolean(error)
    },
    renderError() {
      failed = true
    },
    async closeBundle() {
      if (failed) return
      const outDir = path.resolve(config.root, config.build.outDir)
      const minify = config.build.sourcemap ? undefined : vite.minify
      const rewriter = (imports) => (file, code) =>
        rewriteSpecifiers(vite.parseSync, file, code, imports)
      const folders = [
        { url: shared.runtimeUrl, plan: shared, imports: runtimes[0].imports },
        ...runtimes,
      ]
      for (const { url, plan, imports } of folders) {
        const dir = path.join(outDir, url)
        if (!fs.existsSync(dir)) {
          throw new Error(
            `${dir} doesn't exist: the vendored libraries belong in public${url}`,
          )
        }
        const rewrite = rewriter(imports)
        for (const file of listFiles(dir).filter((f) => f.endsWith('.js'))) {
          const full = path.join(dir, file)
          fs.writeFileSync(full, rewrite(full, fs.readFileSync(full, 'utf8')))
        }
        await writePackage(plan, dir, rewrite, minify)
        config.logger.info(`Runtime package ${plan.name} at ${plan.url}`)
      }
      const importmapPath = path.join(outDir, 'js', 'importmap.json')
      const importmap = { imports: runtimes[0].imports, scopes: {} }
      for (const { url, imports } of runtimes) {
        importmap.scopes[url] = Object.fromEntries(
          Object.entries(imports).filter(([, target]) =>
            target.startsWith('/js/runtime/'),
          ),
        )
      }
      fs.writeFileSync(importmapPath, `${JSON.stringify(importmap, null, 2)}\n`)
      writeStyles(outDir, runtimes, loadPostcss(config.root))
      // tool-base's own chunks got URLs from outputOptions. Native loading
      // fails on any bare specifier left, so fail the build instead. js/ is
      // copied from public/, and its runtimes were checked above.
      for (const file of listFiles(outDir).filter(
        (f) => f.endsWith('.js') && !f.startsWith('js/'),
      )) {
        const full = path.join(outDir, file)
        rewriteSpecifiers(
          vite.parseSync,
          full,
          fs.readFileSync(full, 'utf8'),
          {},
        )
      }
    },
  }
}

// Limit each runtime's CSS to its own part of the page (scopeRuntimeCss) and
// link it from index.html: vuetify's, then for the older runtimes the shell and
// vue-common CSS they were built with. The current runtime's is the shell's own
// bundle, limited in place.
function writeStyles(outDir, runtimes, postcss) {
  const links = { vuetify: [], shell: [] }
  for (const [index, { name, url, plan }] of runtimes.entries()) {
    const current = index === 0
    const scope = (css) =>
      scopeRuntimeCss(postcss, css, { id: name, page: current })
    const write = (kind, css) => {
      const hash = createHash('sha256').update(css).digest('hex').slice(0, 20)
      fs.writeFileSync(path.join(outDir, url, `${kind}-${hash}.css`), css)
      links[kind].push(
        `<link rel="stylesheet" href="${url}${kind}-${hash}.css" />`,
      )
    }
    const runtimeDir = path.join(outDir, url)
    for (const file of fs.readdirSync(runtimeDir)) {
      if (!/^vuetify.*\.css$/.test(file)) continue
      const full = path.join(runtimeDir, file)
      write('vuetify', scope(fs.readFileSync(full, 'utf8')))
      fs.rmSync(full)
    }
    if (current) {
      const assets = path.join(outDir, 'assets')
      for (const file of fs.readdirSync(assets)) {
        if (!file.endsWith('.css')) continue
        const full = path.join(assets, file)
        fs.writeFileSync(full, scope(fs.readFileSync(full, 'utf8')))
      }
    } else {
      const shell = fs.readFileSync(
        path.join(plan.distDir, 'shell.css'),
        'utf8',
      )
      const common = fs.readFileSync(
        path.join(plan.distDir, 'vue-common.css'),
        'utf8',
      )
      write('shell', scope(`${common}\n${shell}`))
    }
  }
  const indexPath = path.join(outDir, 'index.html')
  let html = fs.readFileSync(indexPath, 'utf8')
  for (const [kind, tags] of Object.entries(links)) {
    const slot = `<!-- OPENC3 RUNTIME CSS ${kind} -->`
    if (!html.includes(slot)) throw new Error(`index.html has no ${slot}`)
    html = html.replace(slot, tags.join('\n    '))
  }
  fs.writeFileSync(indexPath, html)
}

// vite's own postcss, so a plugin project needs no extra dependency
function loadPostcss(root) {
  const require = createRequire(path.join(root, 'package.json'))
  return createRequire(require.resolve('vite'))('postcss')
}

// The vite of the project at root (see loadMinify)
function loadVite(root) {
  const require = createRequire(path.join(root, 'package.json'))
  return import(pathToFileURL(require.resolve('vite')).href)
}

// Replace each bare import specifier in code (static imports, re-exports and
// import() of a string) with its URL from imports. Throws on a bare specifier
// imports doesn't have: es-module-shims loads the runtime natively, without
// an import map. parseSync is vite's (oxc).
export function rewriteSpecifiers(parseSync, file, code, imports) {
  const { module, errors } = parseSync(file, code, { sourceType: 'module' })
  if (errors.length) {
    throw new Error(`Parsing ${file} failed: ${errors[0].message}`)
  }
  const requests = new Map()
  for (const { moduleRequest } of module.staticImports) {
    requests.set(moduleRequest.start, moduleRequest)
  }
  for (const { entries } of module.staticExports) {
    for (const { moduleRequest } of entries) {
      if (moduleRequest) requests.set(moduleRequest.start, moduleRequest)
    }
  }
  for (const { moduleRequest } of module.dynamicImports) {
    const text = code.slice(moduleRequest.start, moduleRequest.end)
    // Only a plain string: import(x) or a template with ${} isn't knowable
    const match = /^(["'`])([^"'`$\\]*)\1$/.exec(text)
    if (match)
      requests.set(moduleRequest.start, { ...moduleRequest, value: match[2] })
  }
  const unresolved = []
  let result = code
  for (const request of [...requests.values()].sort(
    (a, b) => b.start - a.start,
  )) {
    if (/^(\.{0,2}\/|[a-z][a-z0-9+.-]*:)/i.test(request.value)) continue
    const url = imports[request.value]
    if (!url) {
      unresolved.push(request.value)
      continue
    }
    result =
      result.slice(0, request.start) +
      JSON.stringify(url) +
      result.slice(request.end)
  }
  if (unresolved.length) {
    throw new Error(
      `${file} imports ${[...new Set(unresolved)].join(', ')}, which the runtime doesn't have: the browser loads it natively, without an import map`,
    )
  }
  return result
}

// Which files of one package's ES build go to <package>-<hash>/ in the
// runtime, and the import map entries for its exports
function planPackage(name, pkgDir, runtimeUrl, sourcemap) {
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
  const url = `${runtimeUrl}${folder}/`
  const imports = {}
  for (const [subpath, target] of Object.entries(pkg.exports ?? {})) {
    const file = typeof target === 'string' ? target : target.import
    if (!file?.endsWith('.js')) continue
    imports[path.posix.join(name, subpath)] =
      `${url}${path.posix.relative('./dist', file)}`
  }
  return { name, distDir, files, folder, url, imports }
}

// Copy one package's ES build to <runtimeDir>/<folder>/, its bare imports
// replaced with URLs. Without minify (the coverage build) it keeps the
// sourcemaps, which the replaced import specifiers shift by a few columns on
// their lines.
async function writePackage(plan, runtimeDir, rewrite, minify) {
  const destDir = path.join(runtimeDir, plan.folder)
  await Promise.all(
    plan.files.map(async (file) => {
      const dest = path.join(destDir, file)
      fs.mkdirSync(path.dirname(dest), { recursive: true })
      const source = fs.readFileSync(path.join(plan.distDir, file), 'utf8')
      if (!file.endsWith('.js')) {
        fs.writeFileSync(dest, source)
        return
      }
      const code = rewrite(path.join(plan.distDir, file), source)
      if (!minify) {
        fs.writeFileSync(dest, code)
        return
      }
      const result = await minify(file, code, { module: true })
      if (result.errors?.length) {
        throw new Error(
          `Minifying ${plan.name}/dist/${file} failed: ${result.errors.map((e) => e.message).join(', ')}`,
        )
      }
      fs.writeFileSync(dest, result.code)
    }),
  )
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
