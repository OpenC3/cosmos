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

import assert from 'node:assert/strict'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { test } from 'node:test'
import { pathToFileURL } from 'node:url'
import { build, createLogger, parseSync } from 'vite'
import {
  RUNTIME,
  OLD_RUNTIMES,
  RUNTIME_MANIFEST,
  rewriteSpecifiers,
  runtimeManifestPlugin,
  runtimePlugin,
} from '../viteRuntimePlugin.mjs'

test('RUNTIME follows vue<major>-vuetify<major>-v<n>', () => {
  assert.match(RUNTIME, /^vue\d+-vuetify\d+-v\d+$/)
})

test('the manifest names the runtime and the js-common version', () => {
  const emitted = []
  runtimeManifestPlugin({ runtime: RUNTIME }).generateBundle.call({
    emitFile: (file) => emitted.push(file),
  })
  assert.equal(emitted.length, 1)
  assert.equal(emitted[0].type, 'asset')
  assert.equal(emitted[0].fileName, RUNTIME_MANIFEST)
  const { version } = JSON.parse(fs.readFileSync('package.json', 'utf8'))
  assert.deepEqual(JSON.parse(emitted[0].source), { runtime: RUNTIME, version })
})

test('runtimeManifestPlugin builds against any served runtime', () => {
  for (const runtime of [RUNTIME, ...Object.keys(OLD_RUNTIMES)]) {
    assert.doesNotThrow(() => runtimeManifestPlugin({ runtime }))
  }
})

test('runtimeManifestPlugin needs a runtime COSMOS serves, and lists them', () => {
  const served = /vue3-vuetify4-v1, vue3-vuetify3-v1/
  assert.throws(() => runtimeManifestPlugin(), /needs a runtime/)
  assert.throws(() => runtimeManifestPlugin(), served)
  const old = () => runtimeManifestPlugin({ runtime: 'vue3-vuetify2-v1' })
  assert.throws(old, /no runtime vue3-vuetify2-v1/)
  assert.throws(old, served)
})

// A plugin project with a vue-common built for the given vuetify installed
function projectWith(t, vuetify) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'runtime-common-'))
  t.after(() => fs.rmSync(root, { recursive: true, force: true }))
  const common = path.join(root, 'node_modules', '@openc3', 'vue-common')
  fs.mkdirSync(common, { recursive: true })
  fs.writeFileSync(
    path.join(common, 'package.json'),
    JSON.stringify({ version: '8.0.0', dependencies: { vuetify } }),
  )
  return root
}

test("runtimeManifestPlugin rejects another runtime's vue-common", (t) => {
  const { version } = JSON.parse(fs.readFileSync('package.json', 'utf8'))
  const configure = (runtime, root) => () =>
    runtimeManifestPlugin({ runtime }).configResolved({ root })
  const vuetify3 = projectWith(t, '3.13.8')
  const vuetify4 = projectWith(t, '4.4.2')
  assert.doesNotThrow(configure('vue3-vuetify3-v1', vuetify3))
  assert.doesNotThrow(configure('vue3-vuetify4-v1', vuetify4))
  assert.throws(configure('vue3-vuetify3-v1', vuetify4), {
    message: new RegExp(`"@openc3/vue-common": "${version}-vuetify3-v1"`),
  })
  assert.throws(configure('vue3-vuetify4-v1', vuetify3), {
    message: new RegExp(`"@openc3/vue-common": "${version}"`),
  })
})

test("runtimeManifestPlugin accepts the workspace's copy for an old runtime", (t) => {
  const root = projectWith(t, '4.4.2')
  const configure = (runtime) => () =>
    runtimeManifestPlugin({ runtime }).configResolved({ root })
  assert.throws(configure('vue3-vuetify3-v1'), /Vuetify 4/)
  const old = path.join(root, 'node_modules', OLD_RUNTIMES['vue3-vuetify3-v1'])
  fs.mkdirSync(old, { recursive: true })
  fs.writeFileSync(
    path.join(old, 'package.json'),
    JSON.stringify({ version: '8.0.0', dependencies: { vuetify: '3.13.8' } }),
  )
  assert.doesNotThrow(configure('vue3-vuetify3-v1'))
  assert.doesNotThrow(configure('vue3-vuetify4-v1'))
})

test('runtimeManifestPlugin finds a vue-common installed above the project', (t) => {
  const root = path.join(projectWith(t, '4.4.2'), 'packages', 'tool')
  fs.mkdirSync(root, { recursive: true })
  const plugin = runtimeManifestPlugin({ runtime: 'vue3-vuetify3-v1' })
  assert.throws(() => plugin.configResolved({ root }), /Vuetify 4/)
})

test('runtimeManifestPlugin allows a plugin without vue-common', (t) => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'runtime-none-'))
  t.after(() => fs.rmSync(root, { recursive: true, force: true }))
  const plugin = runtimeManifestPlugin({ runtime: RUNTIME })
  assert.doesNotThrow(() => plugin.configResolved({ root }))
})

test('runtimeManifestPlugin leaves the vue-common styles to COSMOS', async (t) => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'runtime-styles-'))
  t.after(() => fs.rmSync(root, { recursive: true, force: true }))
  const common = path.join(root, 'node_modules', '@openc3', 'vue-common')
  fs.mkdirSync(common, { recursive: true })
  fs.writeFileSync(
    path.join(common, 'package.json'),
    JSON.stringify({
      name: '@openc3/vue-common',
      exports: { './styles': './styles.css' },
    }),
  )
  fs.writeFileSync(path.join(common, 'styles.css'), '.v-sheet{color:red}')
  fs.writeFileSync(path.join(root, 'own.css'), '.my-plugin{color:blue}')
  fs.writeFileSync(
    path.join(root, 'main.js'),
    `import '@openc3/vue-common/styles'\nimport './own.css'\nexport default 1\n`,
  )
  const messages = []
  const { output } = await build({
    root,
    configFile: false,
    customLogger: {
      ...createLogger('info'),
      info: (message) => messages.push(message),
    },
    build: {
      write: false,
      rolldownOptions: {
        input: path.join(root, 'main.js'),
        preserveEntrySignatures: 'strict',
      },
    },
    plugins: [runtimeManifestPlugin({ runtime: RUNTIME })],
  })
  const css = output
    .filter(({ fileName }) => fileName.endsWith('.css'))
    .map(({ source }) => source.toString())
    .join('')
  assert.match(css, /my-plugin/)
  assert.doesNotMatch(css, /v-sheet/)
  assert.equal(
    messages.filter((message) => message.includes('@openc3/vue-common/styles'))
      .length,
    1,
  )
})

test('runtimePlugin defaults to RUNTIME and rejects badly named runtimes', () => {
  assert.equal(runtimePlugin().name, 'openc3-runtime')
  assert.throws(() => runtimePlugin({ runtime: 'vue3-vuetify3' }), /runtime/)
})

test('runtimePlugin leaves a failed build its own error', async (t) => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'runtime-failed-'))
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }))
  const plugin = runtimePlugin()
  plugin.configResolved({ root: dir, build: { outDir: 'dist' } })
  plugin.buildEnd?.(new Error('Could not load layout.scss'))
  await assert.doesNotReject(plugin.closeBundle())
})

test('loads vite from the project root, not from where js-common sits', async (t) => {
  // The enterprise image links js-common from a folder with no node_modules,
  // so a bare import of 'vite' in the plugin can't resolve there
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'js-common-'))
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }))
  fs.copyFileSync(
    'viteRuntimePlugin.mjs',
    path.join(dir, 'viteRuntimePlugin.mjs'),
  )
  fs.copyFileSync('scopeRuntimeCss.mjs', path.join(dir, 'scopeRuntimeCss.mjs'))
  fs.copyFileSync('package.json', path.join(dir, 'package.json'))
  const { loadMinify } = await import(
    pathToFileURL(path.join(dir, 'viteRuntimePlugin.mjs')).href
  )
  const minify = await loadMinify(process.cwd())
  const result = await minify('a.js', 'export const answer = 40 + 2\n', {
    module: true,
  })
  assert.deepEqual(result.errors, [])
  assert.match(result.code, /42/)
})

test('rewriteSpecifiers replaces bare imports with their URLs', () => {
  const imports = {
    vue: '/js/runtime/v/vue.js',
    pinia: '/js/runtime/v/pinia.js',
  }
  const code = [
    "import { ref } from 'vue'",
    "export * from 'pinia'",
    "export { a } from './a.js'",
    "import b from '/js/b.js'",
    "const lazy = () => import('vue')",
    'const computed = (x) => import(x)',
  ].join('\n')
  assert.equal(
    rewriteSpecifiers(parseSync, 'a.js', code, imports),
    [
      'import { ref } from "/js/runtime/v/vue.js"',
      'export * from "/js/runtime/v/pinia.js"',
      "export { a } from './a.js'",
      "import b from '/js/b.js'",
      'const lazy = () => import("/js/runtime/v/vue.js")',
      'const computed = (x) => import(x)',
    ].join('\n'),
  )
})

test('rewriteSpecifiers refuses a bare import the runtime lacks', () => {
  assert.throws(
    () =>
      rewriteSpecifiers(parseSync, 'a.js', "import x from 'lodash'", {
        vue: '/vue.js',
      }),
    /a\.js imports lodash, which the runtime doesn't have/,
  )
})
