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

import { beforeAll, expect, test, vi } from 'vitest'

let onlyBrowserNavigation
let popstate

beforeAll(async () => {
  vi.stubGlobal('window', {
    addEventListener: (_name, listener) => (popstate = listener),
  })
  ;({ onlyBrowserNavigation } = await import('../backButton'))
})

function fakeRouter() {
  const listeners = []
  const history = {
    location: '/tools/scriptrunner',
    listen: (callback) => listeners.push(callback),
  }
  // As when single-spa calls the captured listeners: ours, then the router's
  const navigate = (event) => {
    popstate(event)
    listeners.forEach((listener) => listener('/to', '/from'))
  }
  return { router: { options: { history } }, listeners, navigate }
}

test('hears the browser going back but not single-spa', () => {
  const { router, navigate } = fakeRouter()
  onlyBrowserNavigation(router)
  const heard = vi.fn()
  router.options.history.listen(heard)

  navigate({ singleSpa: true, singleSpaTrigger: 'replaceState' })
  expect(heard).not.toHaveBeenCalled()

  navigate({})
  expect(heard).toHaveBeenCalledExactlyOnceWith('/to', '/from')
  expect(router.options.history.location).toBe('/tools/scriptrunner')
})

test('wraps a router once, and does nothing without one', () => {
  const { router } = fakeRouter()
  onlyBrowserNavigation(router)
  const { history } = router.options
  onlyBrowserNavigation(router)
  expect(router.options.history).toBe(history)
  expect(() => onlyBrowserNavigation(undefined)).not.toThrow()
})
