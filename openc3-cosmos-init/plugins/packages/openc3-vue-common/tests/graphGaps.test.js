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
import { readFileSync } from 'node:fs'
import { test } from 'node:test'
import { runInNewContext } from 'node:vm'
import bs from 'binary-search'
import uPlot from 'uplot'
import { parse } from 'vue/compiler-sfc'

// Exercise the actual Options API methods without mounting the dialogs,
// network subscriptions or the rest of the COSMOS application.
const { descriptor } = parse(
  readFileSync(new URL('../src/components/Graph.vue', import.meta.url), 'utf8'),
)
const script = descriptor.script.content
const component = runInNewContext(
  '(' + script.slice(script.indexOf('export default {') + 'export default '.length).trim() + ')',
  {
    Array,
    GraphEditDialog: {},
    GraphEditItemDialog: {},
    TimeFilters: {},
    DEFAULT_X_AXIS_ITEM: '__time',
    bs,
  },
)
const methods = component.methods

function graphState() {
  const state = {
    data: [[], [], []],
    indexes: { A: 1, B: 2 },
    items: ['A', 'B'],
    actualXAxisItem: '__time',
    xAxisConverter: (value) => value,
    xAxisIsAlsoGraphedItem: false,
    xAxisIsTime: false,
    pointsSaved: 0,
    sharedStartTime: 0,
    playbackMode: 'playback',
    drawStyle: 'lines',
    notifyNonNumeric: false,
    formatLabel: (item) => item,
    subscriptionKey: (item) => item,
    graph: { setData() {} },
  }
  for (const name of ['processDataBatch', 'setDataAtIndex', 'bsComparator']) {
    state[name] = methods[name].bind(state)
  }
  return state
}

// Use the pinned uPlot path builder itself. No drawing or DOM is required
// to inspect its computed gap intervals; Path2D only receives path commands.
function gapsFor(state, seriesIndex, config) {
  const original = globalThis.Path2D
  globalThis.Path2D = class {
    lineTo() {}
    moveTo() {}
    rect() {}
  }
  try {
    const paths = uPlot.paths.linear()(
      {
        mode: 1,
        _data: state.data,
        series: [
          { scale: 'x' },
          ...[1, 2].map(() => ({
            ...config,
            scale: 'y',
            pxRound: (value) => value,
            gaps: (_plot, _series, _start, _end, gaps) => gaps,
          })),
        ],
        scales: {
          x: { ori: 0, dir: 1 },
          y: { ori: 1, dir: 1 },
        },
        bbox: { left: 0, top: 0, width: 100, height: 100 },
        valToPosH: (value) => value * 10,
        valToPosV: (value) => value,
      },
      seriesIndex,
      0,
      state.data[0].length - 1,
    )
    return paths.gaps ?? []
  } finally {
    if (original === undefined) delete globalThis.Path2D
    else globalThis.Path2D = original
  }
}

test('reduced graph gaps preserve independently timed series', () => {
  const state = graphState()
  state.processDataBatch([
    { __time: 1, A: 10, B: 20 },
    { __time: 2, B: 21 },
    { __time: 3, A: null },
    { __time: 5, A: 12, B: 22 },
    { __time: 4, B: 23 }, // out of order
  ])

  assert.deepEqual(state.data[0], [1, 2, 3, 4, 5])
  assert.deepEqual(state.data[1], [10, undefined, null, undefined, 12])
  assert.deepEqual(state.data[2], [20, 21, undefined, 23, 22])
  assert.equal(state.notifyNonNumeric, false)

  for (const config of [
    methods.createSeriesConfig.call(state, 'A'),
    methods.createOverviewSeriesConfig.call(state),
  ]) {
    assert.deepEqual(gapsFor(state, 1, config), [[20, 40]])
    assert.deepEqual(gapsFor(state, 2, config), [])
  }
})

test('repeated and out-of-order samples replace only their own alignment slots', () => {
  const state = graphState()
  state.processDataBatch([
    { __time: 1, A: 10 },
    { __time: 4, A: 13 },
    { __time: 2, B: 20 },
    { __time: 3, A: null },
    { __time: 4, B: 24 },
    { __time: 3, B: 23 },
  ])
  assert.deepEqual(state.data[1], [10, undefined, null, 13])
  assert.deepEqual(state.data[2], [undefined, 20, 23, 24])

  // Clearing one series leaves alignment slots, not new gaps.
  methods.clearData.call(state, ['B'])
  assert.deepEqual(state.data[2], Array(4).fill(undefined))
  state.processDataBatch([{ __time: 3, A: 12 }])
  assert.deepEqual(state.data[1], [10, undefined, 12, 13])
  assert.deepEqual(
    gapsFor(state, 1, methods.createSeriesConfig.call(state, 'A')),
    [],
  )
})
