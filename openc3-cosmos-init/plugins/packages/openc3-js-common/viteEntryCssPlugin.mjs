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

import { posix } from 'node:path'

// Tools are ES modules loaded by the single-spa shell, not pages with their
// own index.html. In an ES build Vite writes each chunk's CSS to a separate
// .css file and only loads it for chunks reached through a dynamic import()
// (its preload helper adds the <link>). CSS from the entry chunk and from the
// chunks it imports statically would never be loaded, since that normally
// happens through the <link> tags Vite writes into index.html.
//
// This plugin prepends a few lines to each entry chunk that add a
// <link rel="stylesheet"> for every CSS file in the entry's static import
// graph, resolved against import.meta.url so it works from any base, and
// wait for them to load (top-level await) so a tool doesn't mount unstyled.
//
// It also makes the build's base relative ('./') unless the config sets one.
// Vite's preload helper fetches a dynamic import's chunk and CSS from base +
// file name before importing it, and the default base '/' points at
// /<chunk>.js instead of /tools/<tool>/<chunk>.js. With a relative base it
// resolves them against import.meta.url, which works wherever the tool is
// served from (COSMOS or a local dev server through import-map-overrides).
export const entryCssPlugin = () => ({
  name: 'openc3-entry-css',
  apply: 'build',
  enforce: 'post',
  config(config) {
    if (config.base === undefined) return { base: './' }
  },
  generateBundle(options, bundle) {
    if (options.format !== 'es') return
    for (const chunk of Object.values(bundle)) {
      if (chunk.type !== 'chunk' || !chunk.isEntry) continue
      const cssFiles = collectCss(chunk, bundle)
      if (cssFiles.length === 0) continue
      const dir = posix.dirname(chunk.fileName)
      const hrefs = cssFiles.map((file) => {
        const rel = posix.relative(dir, file)
        return rel.startsWith('.') ? rel : `./${rel}`
      })
      chunk.code = loaderCode(hrefs) + chunk.code
      // The loader is a single line followed by a newline, so the original
      // code moved down exactly one line: add an empty first line to the map
      const mapAsset = bundle[`${chunk.fileName}.map`]
      if (mapAsset?.type === 'asset') {
        const map = JSON.parse(mapAsset.source.toString())
        map.mappings = `;${map.mappings}`
        mapAsset.source = JSON.stringify(map)
      }
      if (chunk.map) {
        chunk.map.mappings = `;${chunk.map.mappings}`
      }
    }
  },
})

// CSS files of the chunk and everything it imports statically, dependencies
// first so the cascade order matches the order the modules run in
function collectCss(entry, bundle) {
  const files = []
  const seen = new Set()
  const visit = (chunk) => {
    if (!chunk || chunk.type !== 'chunk' || seen.has(chunk.fileName)) return
    seen.add(chunk.fileName)
    for (const imported of chunk.imports) visit(bundle[imported])
    for (const css of chunk.viteMetadata?.importedCss ?? []) {
      if (!files.includes(css)) files.push(css)
    }
  }
  visit(entry)
  return files
}

function loaderCode(hrefs) {
  return (
    `await Promise.all(${JSON.stringify(hrefs)}.map((h)=>{` +
    `const u=new URL(h,import.meta.url).href;` +
    `if(document.querySelector('link[rel="stylesheet"][href="'+u+'"]'))return;` +
    `const l=document.createElement('link');l.rel='stylesheet';l.href=u;` +
    `const p=new Promise((r)=>{l.onload=l.onerror=r});` +
    `document.head.appendChild(l);return p}));\n`
  )
}
