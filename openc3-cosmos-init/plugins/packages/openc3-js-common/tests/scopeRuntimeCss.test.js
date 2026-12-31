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
import { createRequire } from 'node:module'
import { test } from 'node:test'
import {
  nearestMarker,
  scopeRuntimeCss,
  scopeSelector,
} from '../scopeRuntimeCss.mjs'

const require = createRequire(import.meta.url)
const postcss = createRequire(require.resolve('vite'))('postcss')
const near = nearestMarker('v3')
const scope = (css, options) =>
  scopeRuntimeCss(postcss, css, { id: 'v3', ...options })

test('the condition goes on the element a selector matches', () => {
  assert.equal(scopeSelector('.a > .b', 'X'), '.a > .bX')
  assert.equal(scopeSelector('.a:not(.b .c)', 'X'), '.a:not(.b .c)X')
  assert.equal(scopeSelector('[type="a b"]', 'X'), '[type="a b"]X')
})

test('the condition goes ahead of a pseudo-element', () => {
  assert.equal(scopeSelector('.a::before', 'X'), '.aX::before')
  assert.equal(scopeSelector('.a:hover:after', 'X'), '.a:hoverX:after')
  assert.equal(scopeSelector('::selection', 'X'), '*X::selection')
})

test('escaped characters are part of the class name', () => {
  assert.equal(scopeSelector('.w-1\\:2', 'X'), '.w-1\\:2X')
})

test('the condition adds no specificity', () => {
  assert.match(near, /^:where\(.*\)$/)
})

test('page rules apply to the marker, and to the page only when asked', () => {
  assert.equal(
    scope('html{line-height:2}'),
    `${near}{}:where(.o3rt-v3):not(o3rt){line-height:2}`,
  )
  assert.equal(
    scope(':root{--a:1}', { page: true }),
    `${near}{}:root{--a:1}.o3rt-v3{--a:1}`,
  )
})

test('the marker does not take the page overflow', () => {
  assert.equal(
    scope('html{overflow-x:hidden;line-height:2}', { page: true }),
    `${near}{}html{overflow-x:hidden;line-height:2}:where(.o3rt-v3):not(o3rt){line-height:2}`,
  )
  assert.equal(scope('html{overflow-y:scroll}'), `${near}{}`)
})

test('the marker leaves text its surrounding color and size', () => {
  const css = 'body{color:#333;font-size:14px;color-scheme:dark}'
  assert.equal(
    scope(css, { page: true }),
    `${near}{}${css}:where(.o3rt-v3):not(o3rt){color-scheme:dark}`,
  )
})

test('rules for the import map panel are for the page', () => {
  assert.equal(scope('.imo-a b{top:0}'), `${near}{}.imo-a b{top:0}`)
})

test("rules for the code editor's popup are for the page", () => {
  assert.equal(
    scope('.ace_autocomplete{width:60vw}', { page: true }),
    `${near}{}.ace_autocomplete{width:60vw}`,
  )
})

test('page state rules keep applying to the page', () => {
  const css = 'html.v-overlay-scroll-blocked{position:fixed}'
  assert.equal(scope(css), `${near}{}${css}`)
})

test('the rest of the sheet is nested in one condition', () => {
  assert.equal(
    scope('.a,.b>.c::before{top:0}@layer x{@media print{.b{top:0}}}'),
    `@layer x;${near}{.a&,.b>.c&::before{top:0}@layer x{@media print{.b&{top:0}}}}`,
  )
})

test('a rule for the page and other elements is split', () => {
  assert.equal(
    scope('@layer x{html,.a{top:0}}'),
    `@layer x;${near}{@layer x{.a&{top:0}}}@layer x{:where(.o3rt-v3):not(o3rt){top:0}}`,
  )
})

test('layers keep the order they first appear in', () => {
  assert.equal(
    scope('.a{top:0}@layer x{.b{top:0}}@layer y;@layer x{@layer p,q;}'),
    `@layer x,y,x.p,x.q;${near}{.a&{top:0}@layer x{.b&{top:0}}@layer x{}}`,
  )
})

test('keyframes are renamed where they are defined and used', () => {
  assert.equal(
    scope('@keyframes spin{from{top:0}}.a{animation:spin 1s,fade 2s}'),
    `${near}{.a&{animation:o3rt-v3-spin 1s,fade 2s}}@keyframes o3rt-v3-spin{from{top:0}}`,
  )
})
