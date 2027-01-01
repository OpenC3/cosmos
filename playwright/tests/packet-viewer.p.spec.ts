/*
# Copyright 2022 Ball Aerospace & Technologies Corp.
# All Rights Reserved.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
# See LICENSE.md for more details.
#
# Modified by OpenC3, Inc.
# All changes Copyright 2026, OpenC3, Inc.
# All Rights Reserved
*/

import type { Page, Request } from '@playwright/test'
import { test, expect } from './fixture'

test.use({
  toolPath: '/tools/packetviewer',
  toolName: 'Packet Viewer',
})

// Checks the ITEM value against a regular expression.
async function matchItem(page, item, regex) {
  // Poll since inputValue is immediate
  await expect
    .poll(async () => {
      return await page.inputValue(`tr:has(td div:text-is("${item}")) input`)
    })
    .toMatch(regex)
}

test('displays INST HEALTH_STATUS and polls the api', async ({
  page,
  utils,
}) => {
  // Verify we can hit it using the route
  await page.goto('/tools/packetviewer/INST/HEALTH_STATUS/')
  await expect(page.locator('.v-app-bar')).toContainText('Packet Viewer')
  await utils.dropdownSelectedValue(page, '[data-test=select-target]', 'INST')
  await utils.dropdownSelectedValue(
    page,
    '[data-test=select-packet]',
    'HEALTH_STATUS',
  )
  await expect(page.locator('id=openc3-tool')).toContainText(
    'Health and status',
  ) // Description

  page.on('request', (request) => {
    expect(request.url()).toMatch('/openc3-api/api')
  })
  page.on('response', (response) => {
    expect(response.status()).toBe(200)
  })
  await utils.sleep(2000)
})

test('routes to a packet with a period in the name', async ({
  page,
  utils,
}) => {
  await page.goto('/tools/packetviewer/INST2/PARAMS.PKT/')
  await expect(page.locator('.v-app-bar')).toContainText('Packet Viewer')
  await utils.dropdownSelectedValue(page, '[data-test=select-target]', 'INST2')
  await utils.dropdownSelectedValue(
    page,
    '[data-test=select-packet]',
    'PARAMS.PKT',
  )
  await expect(page.locator('id=openc3-tool')).toContainText('VALUE1')
})

test('selects a target and packet to display', async ({ page, utils }) => {
  await page.goto('/tools/packetviewer/EXAMPLE/STATUS/')
  await expect(page.locator('tr:has(td:nth-child(2))').nth(0)).toContainText(
    'PACKET_TIMESECONDS *',
  )
  await utils.selectTargetPacketItem('INST', 'IMAGE')
  await utils.dropdownSelectedValue(page, '[data-test=select-target]', 'INST')
  await utils.dropdownSelectedValue(page, '[data-test=select-packet]', 'IMAGE')
  await expect(page.locator('id=openc3-tool')).toContainText(
    'Packet with image data',
  )
  await expect(page.locator('id=openc3-tool')).toContainText('BYTES')
})

test('gets help info', async ({ page, utils }) => {
  await page.goto('/tools/packetviewer/INST/IMAGE/')
  await page.locator('.mdi-information-variant-circle').hover()
  await expect(page.getByText('Name with * indicates DERIVED')).toBeVisible()
  await expect(page.getByText('Right click name to pin item')).toBeVisible()
  await expect(
    page.getByText('Right click value for details / graph'),
  ).toBeVisible()

  const [newPage] = await Promise.all([
    page.context().waitForEvent('page'),
    await page.getByRole('link', { name: 'DERIVED' }).click(),
  ])
  await newPage.waitForURL('**/docs/configuration/telemetry#derived-items')
})

test('gets details with right click', async ({ page, utils }) => {
  await page.goto('/tools/packetviewer/INST/HEALTH_STATUS/')
  // The derived items come first and the table is virtualized, so search for
  // TEMP1 since it might not be rendered
  await page.locator('[data-test="search"] input').fill('TEMP1')
  await page
    .getByRole('cell', { name: 'TEMP1', exact: true })
    .locator('xpath=..') // parent row
    .locator('[data-test="value"]')
    .click({
      button: 'right',
    })
  await page.getByText('Details', { exact: true }).click()
  // Scope to the dialog overlay specifically: a lingering Vuetify tooltip is
  // also a `.v-overlay--active`, which made the bare selector match 2 elements
  // and fail strict mode. The details popup is a `.v-dialog`.
  const detailsDialog = page.locator('.v-overlay--active.v-dialog')
  await expect(detailsDialog).toBeVisible()
  await expect(detailsDialog).toContainText('INST HEALTH_STATUS TEMP1')
  // Check that a few of the details are there ... that proves the API request
  await expect(detailsDialog).toContainText('UINT')
  await expect(detailsDialog).toContainText('PolynomialConversion')
  await expect(detailsDialog).toContainText('CELSIUS')
  await expect(detailsDialog).toContainText('ExampleLimitsResponse')

  // Get out of the details dialog
  await page.locator('[data-test="notifications"]').click({ force: true })
  await expect(detailsDialog).not.toBeVisible()

  // PACKET_TIMESECONDS is near the end of the packet, so search for it: the
  // table is virtualized and doesn't render rows far outside the view
  await page.locator('[data-test="search"] input').fill('PACKET_TIMESECONDS')
  await page
    .getByRole('row', { name: 'PACKET_TIMESECONDS' })
    .locator('[data-test="value"]')
    .click({
      button: 'right',
    })
  await page.getByText('Details', { exact: true }).click()
  await expect(detailsDialog).toBeVisible()
  await expect(detailsDialog).toContainText(
    'INST HEALTH_STATUS PACKET_TIMESECONDS',
  )
  // Check that a few of the details are there ... that proves the API request
  await expect(detailsDialog).toContainText('DERIVED')
  await expect(detailsDialog).toContainText('PacketTimeSecondsConversion')

  // Get out of the details dialog
  await page.keyboard.press('Escape')
  await expect(detailsDialog).not.toBeVisible()

  // CCSDSSEQCNT has SEQUENCE change limits but is an ignored item. It comes
  // after the derived items so search for it like PACKET_TIMESECONDS above.
  await page.locator('[data-test=packet-viewer-view]').click()
  await page.locator('text=Show Ignored').click()
  await page.locator('[data-test=packet-viewer-view]').click()
  await page.locator('[data-test="search"] input').fill('CCSDSSEQCNT')
  await page
    .getByRole('cell', { name: 'CCSDSSEQCNT', exact: true })
    .locator('xpath=..') // parent row
    .locator('[data-test="value"]')
    .click({
      button: 'right',
    })
  await page.getByText('Details', { exact: true }).click()
  await expect(detailsDialog).toBeVisible()
  await expect(detailsDialog).toContainText('INST HEALTH_STATUS CCSDSSEQCNT')
  await expect(detailsDialog).toContainText('SEQUENCE RED')
  await expect(detailsDialog).not.toContainText('STEP')
  await page.keyboard.press('Escape')
  await expect(detailsDialog).not.toBeVisible()

  // No demo item uses a non-default sequence step so rewrite the get_item
  // response to check that the step is displayed
  await page.route('**/openc3-api/api', async (route) => {
    if (!route.request().postData()?.includes('"get_item"')) {
      return route.fallback()
    }
    const response = await route.fetch()
    const json = await response.json()
    json.result.limits.DEFAULT.sequence_step = -1
    await route.fulfill({ response, json })
  })
  await page
    .getByRole('cell', { name: 'CCSDSSEQCNT', exact: true })
    .locator('xpath=..') // parent row
    .locator('[data-test="value"]')
    .click({
      button: 'right',
    })
  // The closed details dialog can linger in the DOM so scope to the menu item
  await page
    .locator('.v-list-item-title')
    .getByText('Details', { exact: true })
    .click()
  await expect(detailsDialog).toBeVisible()
  await expect(detailsDialog).toContainText('SEQUENCE RED STEP -1')
  await page.keyboard.press('Escape')
  await expect(detailsDialog).not.toBeVisible()
  await page.unroute('**/openc3-api/api')

  // TEMP4 has numeric DEFAULT limits and custom TVAC limits
  await page.locator('[data-test="search"] input').fill('TEMP4')
  await page
    .getByRole('cell', { name: 'TEMP4', exact: true })
    .locator('xpath=..') // parent row
    .locator('[data-test="value"]')
    .click({
      button: 'right',
    })
  await page
    .locator('.v-list-item-title')
    .getByText('Details', { exact: true })
    .click()
  await expect(detailsDialog).toBeVisible()
  await expect(detailsDialog).toContainText('RL/-80 YL/-70 YH/60 RH/80')
  await expect(detailsDialog).toContainText('CUSTOM TempRiseLimits 1.5 2.0 60')
  await page.keyboard.press('Escape')
  await expect(detailsDialog).not.toBeVisible()

  await page.locator('[data-test="search"] input').clear()
  await page.locator('[data-test=packet-viewer-view]').click()
  await page.locator('text=Show Ignored').click()
  await page.locator('[data-test=packet-viewer-view]').click()
})

test('stops polling the previous packet after switching', async ({
  page,
  utils,
}) => {
  // Match the polling call for one specific packet. get_tlm_packet is sent as
  // JSON-RPC with params [target, packet, valueType, staleLimit], so the packet
  // name appears quoted in the body. Matching the packet (rather than every
  // request the page makes) keeps unrelated periodic traffic (auth token
  // refresh, notifications, cable reconnects) from being counted.
  const isPoll = (packet: string, url: string, postData: string | null) =>
    url.includes('/openc3-api/api') &&
    !!postData?.includes('"get_tlm_packet"') &&
    !!postData?.includes(`"${packet}"`)
  let adcsCount = 0
  page.on('request', (request) => {
    if (isPoll('ADCS', request.url(), request.postData())) {
      adcsCount++
    }
  })
  await page.goto('/tools/packetviewer/INST/ADCS/')
  // Wait for polling to actually start rather than assuming it has after a
  // fixed sleep. App boot can take several seconds on a loaded CI runner.
  await page.waitForRequest((request) =>
    isPoll('ADCS', request.url(), request.postData()),
  )
  // Switching packets is a client-side route change, so the tool has to clear
  // its own interval. Note this can't be tested by navigating to another tool
  // with page.goto: that tears down the whole JS context, which kills the
  // interval no matter what the tool does, and the test would pass regardless.
  await utils.selectTargetPacketItem('INST', 'HEALTH_STATUS')
  await page.waitForRequest((request) =>
    isPoll('HEALTH_STATUS', request.url(), request.postData()),
  )
  const count = adcsCount
  await utils.sleep(2000) // Allow a leaked ADCS interval time to fire
  expect(adcsCount).toBe(count) // no change, so the old interval was cleared
})

const API = '**/openc3-api/api'

const isApiCall = (request: Request, method: string) =>
  request.url().includes('/openc3-api/api') &&
  !!request.postData()?.includes(`"${method}"`)

const isPacketPoll = (request: Request) => isApiCall(request, 'get_tlm_packet')

// Returns a function that reports how many requests for the API method the
// page has sent so far
function countRequests(page: Page, method: string) {
  let count = 0
  page.on('request', (request) => {
    if (isApiCall(request, method)) {
      count++
    }
  })
  return () => count
}

// Routes the API requests for the given methods to a target that doesn't exist,
// so the real server answers as it does once a plugin is uninstalled or its
// target is renamed: get_tlm_packet raises "does not exist", get_target
// returns null and get_all_tlm_item_names returns []. This avoids installing
// and removing a plugin in the test.
async function rerouteToMissingTarget(page: Page, methods: string[]) {
  await page.route(API, async (route) => {
    const body = route.request().postDataJSON()
    if (methods.includes(body?.method) && body.params?.[0] === 'INST') {
      body.params[0] = 'REMOVED_TARGET'
      return await route.continue({ postData: JSON.stringify(body) })
    }
    return await route.fallback()
  })
}

const unavailableAlert = (page: Page) =>
  page.locator('[data-test=packet-unavailable]')

// While a packet is unavailable the checks for it back off, so allow time for
// a few of them before the tool notices it is back
const RECOVERY_TIMEOUT = 20000

test('grays unchanged items while their rows are not rendered', async ({
  page,
  utils,
}) => {
  // Repeat the first response so that no value changes after the first poll
  let frozen: string | null = null
  let polls = 0
  await page.route(API, async (route) => {
    if (!isPacketPoll(route.request())) {
      return await route.fallback()
    }
    if (frozen === null) {
      const response = await route.fetch()
      frozen = await response.text()
    }
    polls++
    await route.fulfill({ contentType: 'application/json', body: frozen })
  })
  await page.goto('/tools/packetviewer/INST/HEALTH_STATUS/')
  const row = page.locator('tr:has(td div:text-is("BLOCKTEST"))')
  const search = page.locator('[data-test="search"] input')
  await expect(page.locator('[data-test=value]').first()).toBeVisible()
  // Search rather than scroll the row away: the virtualized table still
  // renders rows a little outside the view, which can be the whole packet
  await search.fill('TEMP1')
  await expect(row).toHaveCount(0)
  // A value takes 10 updates to fade completely
  const hiddenAt = polls
  await expect
    .poll(() => polls - hiddenAt, { timeout: 30000 })
    .toBeGreaterThan(11)

  // The short timeout is less than the time it would take to fade from the
  // start once the row is back
  await search.fill('BLOCKTEST')
  const container = row.locator('.value-widget-container')
  await expect(container).toHaveAttribute('style', /--aging: 30\b/, {
    timeout: 3000,
  })
  await utils.sleep(1500) // It stays gray after the next update
  await expect(container).toHaveAttribute('style', /--aging: 30\b/, {
    timeout: 100,
  })

  // Ignored items also fade while they are hidden
  await search.fill('CCSDSVER')
  await page.locator('[data-test=packet-viewer-view]').click()
  await page.locator('text=Show Ignored').click()
  await expect(
    page
      .locator('tr:has(td div:text-is("CCSDSVER"))')
      .locator('.value-widget-container'),
  ).toHaveAttribute('style', /--aging: 30\b/, { timeout: 3000 })
})

test('stops polling a removed target and resumes when it returns', async ({
  page,
  utils,
}) => {
  const polls = countRequests(page, 'get_tlm_packet')
  const targetChecks = countRequests(page, 'get_target')
  await page.goto('/tools/packetviewer/INST/HEALTH_STATUS/')
  await expect(page.locator('id=openc3-tool')).toContainText(
    'Health and status',
  )
  await page.waitForRequest(isPacketPoll)
  await expect(unavailableAlert(page)).not.toBeVisible()

  await rerouteToMissingTarget(page, ['get_tlm_packet', 'get_target'])
  await expect(unavailableAlert(page)).toContainText(
    'Target INST no longer exists',
  )
  const pollCount = polls()
  const checkCount = targetChecks()
  await utils.sleep(7000) // Allow several polling intervals to fire
  expect(polls()).toBe(pollCount) // get_tlm_packet is no longer requested
  // The checks for the target back off (1, 2, then 4 seconds apart) rather
  // than running on each 1 second polling interval
  expect(targetChecks() - checkCount).toBeLessThanOrEqual(4)

  // The target comes back, e.g. the plugin upgrade finished
  await page.unroute(API)
  await expect(unavailableAlert(page)).not.toBeVisible({
    timeout: RECOVERY_TIMEOUT,
  })
  await page.waitForRequest(isPacketPoll)
  // TEMP1 might not be rendered in the virtualized table so search for it
  await page.locator('[data-test="search"] input').fill('TEMP1')
  await matchItem(page, 'TEMP1', /\d+/)
})

test('stops polling a removed packet and resumes when it returns', async ({
  page,
  utils,
}) => {
  const polls = countRequests(page, 'get_tlm_packet')
  await page.goto('/tools/packetviewer/INST/HEALTH_STATUS/')
  await page.waitForRequest(isPacketPoll)

  // The target still exists but no longer has the packet, e.g. a plugin
  // upgrade dropped or renamed it
  await page.route(API, async (route) => {
    const body = route.request().postDataJSON()
    if (body?.method === 'get_tlm_packet') {
      body.params[1] = 'REMOVED_PACKET'
      return await route.continue({ postData: JSON.stringify(body) })
    }
    if (body?.method === 'get_all_tlm_names') {
      const response = await route.fetch()
      const json = await response.json()
      json.result = json.result.filter(
        (name: string) => name !== 'HEALTH_STATUS',
      )
      return await route.fulfill({ response, json })
    }
    return await route.fallback()
  })
  await expect(unavailableAlert(page)).toContainText(
    'Packet INST HEALTH_STATUS no longer exists',
  )
  const count = polls()
  await utils.sleep(3000) // Allow a few polling intervals to fire
  expect(polls()).toBe(count) // get_tlm_packet is no longer requested

  await page.unroute(API)
  await expect(unavailableAlert(page)).not.toBeVisible({
    timeout: RECOVERY_TIMEOUT,
  })
  // TEMP1 might not be rendered in the virtualized table so search for it
  await page.locator('[data-test="search"] input').fill('TEMP1')
  await matchItem(page, 'TEMP1', /\d+/)
})

test('keeps polling when the packet fails but the target exists', async ({
  page,
  utils,
}) => {
  const polls = countRequests(page, 'get_tlm_packet')
  await page.goto('/tools/packetviewer/INST/HEALTH_STATUS/')
  await page.waitForRequest(isPacketPoll)

  // get_tlm_packet fails but INST and its HEALTH_STATUS packet still exist, as
  // can happen while a plugin is upgraded, so polling has to continue
  await rerouteToMissingTarget(page, ['get_tlm_packet'])
  await page.waitForResponse(
    async (response) =>
      isPacketPoll(response.request()) &&
      (await response.text()).includes('does not exist'),
  )
  const count = polls()
  await utils.sleep(3000) // Allow a few polling intervals to fire
  expect(polls()).toBeGreaterThan(count)
  await expect(unavailableAlert(page)).not.toBeVisible()
})

test('keeps waiting when reloading a returned target fails', async ({
  page,
  utils,
}) => {
  // One route whose behavior changes by phase, so no request slips through
  // unrouted between phases
  let phase = 'live'
  let targetChecks = 0
  await page.route(API, async (route) => {
    const body = route.request().postDataJSON()
    const toMissingTarget = async () => {
      body.params[0] = 'REMOVED_TARGET'
      return await route.continue({ postData: JSON.stringify(body) })
    }
    if (body?.params?.[0] === 'INST') {
      if (
        phase === 'removed' &&
        ['get_tlm_packet', 'get_target'].includes(body.method)
      ) {
        return await toMissingTarget()
      }
      if (phase === 'flapping' && body.method === 'get_target') {
        // Odd calls check whether the target is back and find it, even calls
        // are the reload that follows, which finds it gone again
        targetChecks++
        if (targetChecks % 2 === 0) {
          return await toMissingTarget()
        }
      }
      if (
        phase === 'reload-fails' &&
        body.method === 'get_packet_derived_items'
      ) {
        return await toMissingTarget()
      }
    }
    return await route.fallback()
  })
  await page.goto('/tools/packetviewer/INST/HEALTH_STATUS/')
  await page.waitForRequest(isPacketPoll)
  phase = 'removed'
  await expect(unavailableAlert(page)).toContainText(
    'Target INST no longer exists',
  )

  // The target disappears again during the reload, as can happen part way
  // through a plugin upgrade. The tool must keep waiting rather than clear
  // the selection.
  phase = 'flapping'
  await expect
    .poll(() => targetChecks, { timeout: RECOVERY_TIMEOUT })
    .toBeGreaterThanOrEqual(2)
  await expect(unavailableAlert(page)).toBeVisible()
  await expect(page).toHaveURL(/\/tools\/packetviewer\/INST\/HEALTH_STATUS/)

  // The target exists but loading its packet fails, as when the target is
  // installed before its packets
  phase = 'reload-fails'
  await page.waitForResponse(
    (response) => isApiCall(response.request(), 'get_packet_derived_items'),
    { timeout: RECOVERY_TIMEOUT },
  )
  await utils.sleep(500) // Allow the failed reload to finish
  await expect(unavailableAlert(page)).toBeVisible()

  phase = 'back'
  await expect(unavailableAlert(page)).not.toBeVisible({
    timeout: RECOVERY_TIMEOUT,
  })
  await matchItem(page, 'TEMP1', /\d+/)
})

test('waits for LATEST items when the target has none', async ({ page }) => {
  // get_all_tlm_item_names returns [] instead of raising for a target with no
  // packets, as happens while a plugin upgrade is still loading them. The
  // empty list must not be kept as the item list.
  await rerouteToMissingTarget(page, ['get_all_tlm_item_names'])
  await page.goto('/tools/packetviewer/INST/LATEST/')
  await expect(unavailableAlert(page)).toContainText(
    'Target INST has no telemetry packets',
  )

  // The packets finish loading, so LATEST shows telemetry without reselecting
  await page.unroute(API)
  await expect(unavailableAlert(page)).not.toBeVisible({
    timeout: RECOVERY_TIMEOUT,
  })
  // LATEST lists every INST item and the table only renders the rows in view,
  // so filter down to TEMP1 before reading it
  await page.locator('[data-test=search] input').fill('TEMP1')
  await matchItem(page, 'TEMP1', /\d+/)
})

// Collects the number of items in each get_tlm_available request
function availableRequests(page: Page) {
  const requested: number[] = []
  page.on('request', (request) => {
    if (isApiCall(request, 'get_tlm_available')) {
      requested.push(request.postDataJSON().params[0].length)
    }
  })
  return requested
}

test('lists a small LATEST without a search', async ({ page }) => {
  // INST has fewer than 1,000 LATEST items, so they are all polled and the
  // search only filters the rows shown
  const requested = availableRequests(page)
  await page.goto('/tools/packetviewer/INST/LATEST/')
  const search = page.locator('[data-test=search]')
  const table = page.locator('.v-data-table')
  await expect(
    table.locator('tbody tr [data-test=value]').first(),
  ).toBeVisible()
  await expect(search).not.toContainText('Type at least 3 characters')
  expect(Math.max(...requested)).toBeGreaterThan(50)

  const lookups = requested.length
  await search.locator('input').fill('TEMP1')
  await matchItem(page, 'TEMP1', /\d+/)
  // Filtering doesn't look the items up again
  expect(requested.length).toBe(lookups)

  await search.locator('input').fill('xyzzy')
  await expect(table).toContainText('No INST LATEST item names match xyzzy')
})

test('lists a large LATEST once the search has 3 characters', async ({
  page,
}) => {
  // Pad INST past 1,000 LATEST items. A large target's LATEST holds hundreds
  // of thousands of items, so only the items matching the search may be
  // looked up, never the whole target.
  await page.route(API, async (route) => {
    if (isApiCall(route.request(), 'get_all_tlm_item_names')) {
      const response = await route.fetch()
      const json = await response.json()
      json.result = json.result.concat(
        Array.from({ length: 1000 }, (_, index) => `FILLER${index}`),
      )
      return await route.fulfill({ response, json })
    }
    return await route.fallback()
  })
  const requested = availableRequests(page)
  await page.goto('/tools/packetviewer/INST/LATEST/')
  const search = page.locator('[data-test=search]')
  const table = page.locator('.v-data-table')
  await expect(search).toContainText(
    'Type at least 3 characters to list LATEST items',
  )
  await expect(table).toContainText(
    'Type at least 3 characters in Search to list LATEST items',
  )

  await search.locator('input').fill('TE')
  await expect(search).toContainText('Type at least 3 characters')
  await expect(page.locator('tr:has(td div:text-is("TEMP1"))')).toHaveCount(0)

  await search.locator('input').fill('TEMP1')
  await matchItem(page, 'TEMP1', /\d+/)
  await expect(search).not.toContainText('Type at least 3 characters')
  expect(requested.length).toBeGreaterThan(0)
  // TEMP1 and its limits and statistics items, not all of INST
  expect(Math.max(...requested)).toBeLessThan(20)

  await search.locator('input').fill('xyzzy')
  await expect(table).toContainText('No INST LATEST item names match xyzzy')

  // Back under 3 characters lists nothing again
  await search.locator('input').fill('TE')
  await expect(table).toContainText(
    'Type at least 3 characters in Search to list LATEST items',
  )
})

test('handles a failed load after browser navigation', async ({
  page,
  utils,
}) => {
  const pageErrors: Error[] = []
  page.on('pageerror', (error) => pageErrors.push(error))
  await page.goto('/tools/packetviewer/INST/HEALTH_STATUS/')
  await page.waitForRequest(isPacketPoll)
  await utils.selectTargetPacketItem('INST', 'ADCS')
  await expect(page).toHaveURL(/\/tools\/packetviewer\/INST\/ADCS/)

  // Going back changes the route params, which the tool handles in a watcher
  // by loading the packet. Make that load fail: its error must be handled
  // rather than surface as an unhandled promise rejection.
  await page.route(API, async (route) => {
    if (isApiCall(route.request(), 'get_target')) {
      return await route.abort()
    }
    return await route.fallback()
  })
  const targetRequest = page.waitForRequest((request) =>
    isApiCall(request, 'get_target'),
  )
  await page.goBack()
  await targetRequest
  await utils.sleep(1000) // Allow an unhandled rejection to be reported
  expect(pageErrors).toEqual([])
})

// Changing the polling rate is fraught with danger because it's all
// about waiting for changes and detecting changes
test('changes the polling rate', async ({ page, utils }) => {
  await page.goto('/tools/packetviewer/INST/HEALTH_STATUS/')
  await page.locator('[data-test=packet-viewer-file]').click()
  await page.locator('[data-test=packet-viewer-file-options]').click()
  // Verify the dialog opens with default value of 1 second
  await expect(page.locator('[data-test=refresh-interval] input')).toHaveValue(
    '1',
  )
  // Change to 5 seconds (input is in seconds, not milliseconds)
  await page.locator('[data-test=refresh-interval] input').fill('5')
  // Test Cancel button - should NOT save changes
  await page.locator('[data-test=options-cancel-btn]').click()
  await expect(page.locator('.v-dialog')).not.toBeVisible()
  // Re-open and verify value is still 1 (cancel didn't save)
  await page.locator('[data-test=packet-viewer-file]').click()
  await page.locator('[data-test=packet-viewer-file-options]').click()
  await expect(page.locator('[data-test=refresh-interval] input')).toHaveValue(
    '1',
  )
  // Now change to 5 seconds and Save
  await page.locator('[data-test=refresh-interval] input').fill('5')
  await page.locator('[data-test=options-save-btn]').click()
  await expect(page.locator('.v-dialog')).not.toBeVisible()
  // Verify the change took effect by checking RECEIVED_COUNT
  const received = parseInt(
    await page.inputValue('tr:has-text("RECEIVED_COUNT") input'),
  )
  await utils.sleep(7000)
  const received2 = parseInt(
    await page.inputValue('tr:has-text("RECEIVED_COUNT") input'),
  )
  expect(received2 - received).toBeLessThanOrEqual(6) // Allow slop
  expect(received2 - received).toBeGreaterThanOrEqual(4) // Allow slop
  // Verify the saved value persists
  await page.locator('[data-test=packet-viewer-file]').click()
  await page.locator('[data-test=packet-viewer-file-options]').click()
  await expect(page.locator('[data-test=refresh-interval] input')).toHaveValue(
    '5',
  )
  // Set it back to 1 second
  await page.locator('[data-test=refresh-interval] input').fill('1')
  await page.locator('[data-test=options-save-btn]').click()
  await expect(page.locator('.v-dialog')).not.toBeVisible()
})

//
// Test the View menu
//
test('searches on packets without data', async ({ page, utils }) => {
  await page.goto('/tools/packetviewer/EXAMPLE/STATUS/')
  await page.locator('[data-test="search"] input').fill('STRING')
  await expect
    .poll(() => page.locator('tr:has(td:nth-child(2))').count())
    .toEqual(1)
})

test('displays raw items', async ({ page, utils }) => {
  await page.goto('/tools/packetviewer/INST/HEALTH_STATUS/')
  await page.locator('[data-test="search"] input').fill('TEMP1')
  await page.locator('[data-test=packet-viewer-view]').click()
  await page.locator('text=Raw').click()
  // // Check for a raw number 1 to 99999
  await matchItem(page, 'TEMP1', /^\d{1,5}$/)
})

test('displays converted items', async ({ page, utils }) => {
  await page.goto('/tools/packetviewer/INST/HEALTH_STATUS/')
  await page.locator('[data-test="search"] input').fill('TEMP1')
  await page.locator('[data-test=packet-viewer-view]').click()
  await page.locator('text=Converted').click()
  // Check for unformatted decimal points (4+)
  await matchItem(page, 'TEMP1', /^-?\d+\.\d{4,}$/)
})

test('displays formatted items', async ({ page, utils }) => {
  await page.goto('/tools/packetviewer/INST/HEALTH_STATUS/')
  await page.locator('[data-test="search"] input').fill('TEMP1')
  await page.locator('[data-test=packet-viewer-view]').click()
  await page.locator('text=Formatted').click()
  // Check for exactly 3 decimal points followed by units
  await matchItem(page, 'TEMP1', /^-?\d+\.\d{3}\s\S$/)
})

test('shows ignored items', async ({ page, utils }) => {
  await page.goto('/tools/packetviewer/INST/HEALTH_STATUS/')
  await page.locator('[data-test=packet-viewer-view]').click()
  await page.locator('text=Display Derived').click()
  await page.locator('[data-test=packet-viewer-view]').click()
  await expect(page.getByRole('cell', { name: 'CCSDSVER' })).not.toBeVisible()
  await page.locator('[data-test=packet-viewer-view]').click()
  await page.locator('text=Show Ignored').click()
  await page.locator('[data-test=packet-viewer-view]').click()
  await expect(page.getByRole('cell', { name: 'CCSDSVER' })).toBeVisible()
  await page.locator('[data-test=packet-viewer-view]').click()
  await page.locator('text=Show Ignored').click()
  await page.locator('[data-test=packet-viewer-view]').click()
  await expect(page.getByRole('cell', { name: 'CCSDSVER' })).not.toBeVisible()
})

test('displays derived first', async ({ page, utils }) => {
  await page.goto('/tools/packetviewer/INST/HEALTH_STATUS/')
  await expect(page.locator('tr:has(td:nth-child(2))').nth(0)).toContainText(
    'PACKET_TIMESECONDS',
  )
  await page.locator('[data-test=packet-viewer-view]').click()
  await page.locator('text=Display Derived').click()
  await page.locator('[data-test=packet-viewer-view]').click()
  await expect(page.locator('tr:has(td:nth-child(2))').nth(0)).toContainText(
    'TIMESEC',
  )
  // Check 3 because TIMESEC is included in PACKET_<TIMESEC>ONDS
  // so the first check could result in a false positive
  await expect(page.locator('tr:has(td:nth-child(2))').nth(1)).toContainText(
    'TIMEUS',
  )
})

test('pins items to the top of the list', async ({ page, utils }) => {
  await page.goto('/tools/packetviewer/INST/HEALTH_STATUS/')
  // Default sort order
  await expect(page.locator('tr:has(td:nth-child(2))').nth(0)).toContainText(
    'PACKET_TIMESECONDS *',
  )

  await page.getByText('PACKET_TIME *').click({
    button: 'right',
  })
  await page.getByText('Pin Item', { exact: true }).click()
  await expect(page.locator('tr:has(td:nth-child(2))').nth(0)).toContainText(
    'PACKET_TIME *',
  )
  // Verify pin is not affected by sorting
  await page.getByText('Name', { exact: true }).click()
  await expect(page.locator('tr:has(td:nth-child(2))').nth(0)).toContainText(
    'PACKET_TIME *',
  )
  await page.getByText('Name', { exact: true }).click()
  await expect(page.locator('tr:has(td:nth-child(2))').nth(0)).toContainText(
    'PACKET_TIME *',
  )
  await page.getByText('Name', { exact: true }).click()
  await expect(page.locator('tr:has(td:nth-child(2))').nth(0)).toContainText(
    'PACKET_TIME *',
  )
  await page.getByText('Value', { exact: true }).click()
  await expect(page.locator('tr:has(td:nth-child(2))').nth(0)).toContainText(
    'PACKET_TIME *',
  )
  await page.getByText('Value', { exact: true }).click()
  await expect(page.locator('tr:has(td:nth-child(2))').nth(0)).toContainText(
    'PACKET_TIME *',
  )
  await page.getByText('Value', { exact: true }).click()
  await expect(page.locator('tr:has(td:nth-child(2))').nth(0)).toContainText(
    'PACKET_TIME *',
  )

  await page.locator('[data-test="search"] input').fill('GROUND')
  await expect(page.locator('tr:has(td:nth-child(2))').nth(0)).toContainText(
    'PACKET_TIME *',
  )
  await page.getByText('GROUND1STATUS', { exact: true }).click({
    button: 'right',
  })
  await page.getByText('Pin Item', { exact: true }).click()
  await page.locator('[data-test="search"] input').fill('')
  // Default sort order is packet order so PACKET_TIME is first
  await expect(page.locator('tr:has(td:nth-child(2))').nth(0)).toContainText(
    'PACKET_TIME *',
  )
  await expect(page.locator('tr:has(td:nth-child(2))').nth(1)).toContainText(
    'GROUND1STATUS',
  )

  await page.getByText('GROUND1STATUS', { exact: true }).click({
    button: 'right',
  })
  await page.getByText('Unpin Item').click()
  await expect(page.locator('tr:has(td:nth-child(2))').nth(0)).toContainText(
    'PACKET_TIME *',
  )
  await expect(
    page.locator('tr:has(td:nth-child(2))').nth(1),
  ).not.toContainText('GROUND1STATUS')

  await page.locator('[data-test="packet-viewer-file"]').click()
  await page.getByText('Reset Configuration').click()
  // Return to default sort order
  await expect(page.locator('tr:has(td:nth-child(2))').nth(0)).toContainText(
    'PACKET_TIMESECONDS *',
  )
})

//
// Test the tokenized search over the item table. This is a different code
// path from the chooser dropdowns (v-data-table-virtual's own filter), so it
// is covered separately from tokenized-search.p.spec.ts.
//
test('searches items with tokens typed in any order', async ({ page }) => {
  await page.goto('/tools/packetviewer/INST/HEALTH_STATUS/')
  await expect(
    page.locator('tr:has(td div:text-is("TEMP1_MEGA"))'),
  ).toBeVisible()

  await page.locator('[data-test="search"] input').fill('temp mega')
  await expect(
    page.locator('tr:has(td div:text-is("TEMP1_MEGA"))'),
  ).toBeVisible()
  // Every token has to match, so the plain TEMP items drop out
  await expect(page.locator('tr:has(td div:text-is("TEMP1"))')).toHaveCount(0)
  await expect(
    page.locator('tr:has(td div:text-is("TEMP1_MICRO"))'),
  ).toHaveCount(0)

  // Order does not matter
  await page.locator('[data-test="search"] input').fill('mega temp')
  await expect(
    page.locator('tr:has(td div:text-is("TEMP1_MEGA"))'),
  ).toBeVisible()
})

test('searches items despite typos', async ({ page }) => {
  await page.goto('/tools/packetviewer/INST/HEALTH_STATUS/')
  await page.locator('[data-test="search"] input').fill('tmep mega')
  await expect(
    page.locator('tr:has(td div:text-is("TEMP1_MEGA"))'),
  ).toBeVisible()
  await expect(page.locator('tr:has(td div:text-is("TEMP1"))')).toHaveCount(0)
})

test('lists the item whose full name is typed first', async ({ page }) => {
  await page.goto('/tools/packetviewer/INST/HEALTH_STATUS/')
  await expect(
    page.locator('tr:has(td div:text-is("TEMP1_MEGA"))'),
  ).toBeVisible()

  // Names containing TEMP1 still show, but not TEMP2, which is only a typo
  // away
  await page.locator('[data-test="search"] input').fill('temp1')
  await expect(
    page
      .locator('tr:has(td:nth-child(2))')
      .nth(0)
      .locator('td div:text-is("TEMP1")'),
  ).toBeVisible()
  await expect(
    page.locator('tr:has(td div:text-is("TEMP1_MEGA"))'),
  ).toBeVisible()
  await expect(page.locator('tr:has(td div:text-is("TEMP2"))')).toHaveCount(0)
})

test('allows typos only when nothing matches as typed', async ({ page }) => {
  await page.goto('/tools/packetviewer/INST/HEALTH_STATUS/')
  await expect(
    page.locator('tr:has(td div:text-is("TEMP1_MEGA"))'),
  ).toBeVisible()

  // TEMP1HIGH and TEMP1_MEGA are each a typo away from temp1m, but
  // TEMP1MAX, TEMP1MIN and TEMP1MEAN contain it as typed
  await page.locator('[data-test="search"] input').fill('temp1m')
  await expect(page.locator('tr:has(td div:text-is("TEMP1MAX"))')).toBeVisible()
  await expect
    .poll(() => page.locator('tr:has(td:nth-child(2))').count())
    .toEqual(3)
  await expect(page.locator('tr:has(td div:text-is("TEMP1HIGH"))')).toHaveCount(
    0,
  )
})

test('searches item names rather than values', async ({ page }) => {
  await page.goto('/tools/packetviewer/INST/HEALTH_STATUS/')
  const row = page.locator('tr:has(td div:text-is("GROUND1STATUS"))')
  await expect(row).toBeVisible()

  // Read whatever the item currently reads, then search for exactly that.
  // The table filters on the name column only: searching values would make
  // rows appear and disappear as telemetry changes.
  await expect
    .poll(async () => {
      return await page.inputValue(
        'tr:has(td div:text-is("GROUND1STATUS")) input',
      )
    })
    .toMatch(/CONNECTED|UNAVAILABLE/)
  const value = await page.inputValue(
    'tr:has(td div:text-is("GROUND1STATUS")) input',
  )

  await page.locator('[data-test="search"] input').fill(value)
  await expect(row).toHaveCount(0)
})
