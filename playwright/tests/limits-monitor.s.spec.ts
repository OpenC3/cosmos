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

// Serial because the limits_resync procedures stall a decom microservice for
// 30s and flood the limits event stream, and changing the limits set changes
// the limits state of every item, which breaks tests running alongside.

import type { Page } from '@playwright/test'
import type { Utilities } from '../utilities'
import { test, expect } from './fixture'
import { expectMessage } from './script-runner/helpers'
import { toggleMenu } from '../utilities'

test.use({
  toolPath: '/tools/limitsmonitor',
  toolName: 'Limits Monitor',
})

// Each new tab can go through Keycloak and then load its tool bundle before
// the tool is ready. Allow for the slower startup with all tabs on a CI runner.
const TOOL_READY_TIMEOUT = 30000

// Collects the log messages sent to CmdTlmServer over the cable, without passing
// them on to the page. Rendering the thousands that follow the flood pins the
// page, which then receives messages more than 30s late or not at all.
// The subscription starts with up to 200 history messages, sent in several
// batches, which can include a previous attempt's messages. Skip anything
// logged before `since` (the attempt start, in ms since the epoch).
async function openCmdTlmServer(page: Page, since: number) {
  const server = await page.context().newPage()
  const messages: string[] = []
  let subscribed = false
  await server.routeWebSocket(/\/cable/, (ws) => {
    ws.connectToServer().onMessage((payload) => {
      const entries = logEntries(payload)
      if (!entries) {
        ws.send(payload)
        return
      }
      subscribed = true
      for (const entry of entries) {
        if (
          typeof entry.message === 'string' &&
          Date.parse(entry['@timestamp']) >= since
        ) {
          messages.push(entry.message)
        }
      }
    })
  })
  await server.goto('/tools/cmdtlmserver')
  await expect
    .poll(() => subscribed, { timeout: TOOL_READY_TIMEOUT })
    .toBe(true)
  return messages
}

// The log messages in a cable frame, or null if it's any other frame
function logEntries(payload: string | Buffer) {
  if (typeof payload !== 'string') return null
  try {
    const { message } = JSON.parse(payload)
    return Array.isArray(message) && message[0]?.['@timestamp'] ? message : null
  } catch {
    return null
  }
}

async function runProcedure(page: Page, filename: string) {
  const scriptRunner = await page.context().newPage()
  await scriptRunner.goto('/tools/scriptrunner')
  await toggleMenu(scriptRunner.locator('[data-test=script-runner-file]'))
  await scriptRunner.locator('text=Open File').click()
  await expect(
    scriptRunner.locator('[role=dialog]').getByText('INST2', { exact: true }),
  ).toBeVisible()
  await scriptRunner
    .locator('[data-test=file-open-save-search] input')
    .fill(filename)
  await scriptRunner.locator(`[role=dialog] >> text=${filename}`).click()
  await scriptRunner.locator('[data-test=file-open-save-submit-btn]').click()
  await expect(scriptRunner.locator('[role=dialog]')).not.toBeVisible()
  // Check for potential "<User> is editing this script" from a retry
  // Both the read-only banner and the lock button's tooltip say this
  const someone = scriptRunner.getByText('is editing this script').first()
  if (await someone.isVisible()) {
    await scriptRunner.locator('[data-test="unlock-button"]').click()
    await scriptRunner
      .locator('[data-test="confirm-dialog-force unlock"]')
      .click()
  }
  await scriptRunner.locator('[data-test=start-button]').click()
  return scriptRunner
}

for (const { language, filename, target, group } of [
  {
    language: 'Ruby',
    filename: 'limits_resync.rb',
    target: 'INST',
    group: 'INST TEMPS',
  },
  {
    language: 'Python',
    filename: 'limits_resync.py',
    target: 'INST2',
    group: 'INST2 TEMPS',
  },
]) {
  test(`${language} decom resyncs limits after limits events are trimmed`, async ({
    page,
    utils, // Requesting utils is what opens Limits Monitor on page
  }, testInfo) => {
    // The procedure stalls decom for 30s, floods the stream and then verifies
    test.setTimeout(5 * 60 * 1000)
    const microservice = `DEFAULT__DECOM__${target}`
    // Margin for clock differences between the test runner and the server
    const since = Date.now() - 10000
    // The flood is thousands of limits events and log messages. Limits Monitor
    // and CmdTlmServer render every one, which pins a browser renderer for
    // minutes and starves the other pages (and in CI, the stack itself), so
    // neither tool may be streaming while the flood runs. Leave Limits Monitor
    // now and open CmdTlmServer once the flood is over. Decom only logs the
    // messages below after the flood, when it resumes.
    await page.goto('about:blank')
    const scriptRunner = await runProcedure(page, filename)
    // Proves the flood trimmed the group event before decom could read it
    await expectMessage(scriptRunner, 'trimmed from the limits event stream', {
      timeout: 2 * 60 * 1000,
    })
    const messages = await openCmdTlmServer(page, since)

    await expect(scriptRunner.locator('[data-test=state] input')).toHaveValue(
      'completed',
      { timeout: 3 * 60 * 1000 },
    )
    await expectMessage(
      scriptRunner,
      `PASS: ${target} decom microservice resynced and stopped checking limits on TEMP2`,
    )

    // Decom fell behind while stalled, then detected the trimmed events and resynced.
    // Decom reports catching up a few seconds after the procedure completes.
    const log = () => messages.join('\n')
    const timeout = 30000
    await expect
      .poll(log, { timeout })
      .toContain(
        `${microservice}: Limits events were trimmed before they could be read, resyncing limits`,
      )
    // Decom doesn't repeat a lag notification within OPENC3_LAG_RENOTIFY_SECONDS
    // (default 300s), so a retry stalls it again without any lag messages
    if (testInfo.retry === 0) {
      await expect
        .poll(log, { timeout })
        .toContain(`${microservice} is falling behind processing`)
      await expect
        .poll(log, { timeout })
        .toContain(`${microservice} has caught up processing`)
    }

    // The procedure re-enables the group when it finishes. Limits Monitor loads
    // the newest 1000 limits events, so the flood is no longer in the way.
    await page.goto('/tools/limitsmonitor')
    const limitsEvents = page.locator('[data-test=limits-events]')
    // Events show once any sign in redirect is over, which would clear the search
    await expect(limitsEvents).toContainText('HEALTH_STATUS', {
      timeout: TOOL_READY_TIMEOUT,
    })
    await searchLimitsEvents(page, `Enabling Limits Group: ${group}`)
    await expect(limitsEvents).toContainText(`Enabling Limits Group: ${group}`)
  })
}

async function changeLimitsSet(page: Page, limitsSet: string) {
  await toggleMenu(page.locator('[data-test="limits-monitor-file"]'))
  await page
    .locator('[data-test="limits-monitor-file-change-limits-set"]')
    .click()
  await page
    .getByRole('dialog')
    .locator('[data-test="change-limits-set"]')
    .click()
  await page.getByRole('option', { name: limitsSet }).click()
  await page.getByRole('button', { name: 'Ok' }).click()
  // Poll since inputValue is immediate
  await expect
    .poll(
      async () =>
        await page
          .locator('[data-test=limits-set]')
          .locator('input')
          .inputValue(),
      {
        timeout: 15000,
      },
    )
    .toBe(limitsSet)
  // Search since a flood of limits events can push it out of the virtual table
  await searchLimitsEvents(page, 'Setting Limits Set')
  await expect(page.locator('[data-test=limits-events]')).toContainText(
    `Setting Limits Set: ${limitsSet}`,
  )
  await searchLimitsEvents(page, '')
}

// The limits events table is virtual so only the visible rows are rendered.
// Search to show the events for an item.
async function searchLimitsEvents(page: Page, text: string) {
  await page.locator('[data-test=search-limits-events] input').fill(text)
}

const LIMITS_COLOR = /openc3-(green|yellow|red|blue)/
const TVAC_ITEMS = ['TVAC_ONLY', 'TVAC_HIGH_ONLY']

// Open Packet Viewer on a target's HEALTH_STATUS in its own tab, showing only
// the items without DEFAULT limits (TVAC_ONLY and TVAC_HIGH_ONLY)
async function openPacketViewer(page: Page, utils: Utilities, target: string) {
  const viewer = await page.context().newPage()
  await viewer.goto(`/tools/packetviewer/${target}/HEALTH_STATUS/`)
  await expect(viewer.locator('#openc3-app-toolbar')).toContainText(
    'Packet Viewer',
    {
      timeout: TOOL_READY_TIMEOUT,
    },
  )
  await utils.dropdownSelectedValue(
    viewer,
    '[data-test=select-target]',
    new RegExp(`^${target}$`),
  )
  await viewer.locator('[data-test="search"] input').fill('TVAC_')
  for (const item of TVAC_ITEMS) {
    // Wait for a value so the limits state has been read
    await expect(packetViewerValue(viewer, item).locator('input')).toHaveValue(
      /\d/,
    )
  }
  return viewer
}

// The value of an item in Packet Viewer, which is colored by its limits state
function packetViewerValue(viewer: Page, item: string) {
  return viewer.locator(`tr:has(td div:text-is("${item}")) [data-test=value]`)
}

// Telemetry Viewer's INST LIMITS screen in its own tab. It has a
// LABELVALUELIMITSBAR and LIMITSCOLUMN for each of the TVAC_ITEMS.
async function openLimitsScreen(page: Page) {
  const viewer = await page.context().newPage()
  await viewer.goto('/tools/tlmviewer/INST/LIMITS')
  await expect(
    viewer.locator('[data-test=screen-toolbar]:has-text("INST LIMITS")'),
  ).toBeVisible({ timeout: TOOL_READY_TIMEOUT })
  return viewer
}

// The bar of an item's LABELVALUELIMITSBAR (label > label value > bar row)
function limitsBar(viewer: Page, item: string) {
  return viewer
    .locator(`[data-test="label"]:text-is("${item}:")`)
    .locator('../..')
    .locator('.limitsbar')
}

// Items without limits in the current set keep their bar, drawn empty
// without the value marker, so the screen layout doesn't change
async function expectEmptyLimitsBars(viewer: Page) {
  for (const item of TVAC_ITEMS) {
    await expect(limitsBar(viewer, item)).toBeVisible()
    await expect(
      limitsBar(viewer, item).locator('.limitsbar__arrow'),
    ).toBeHidden()
  }
}

// GROUND1STATUS and GROUND2STATUS are STATE items whose colors change with the
// limits set (LIMITS_STATE in TVAC). INST is decommutated in Ruby and INST2 in
// Python, so check both.
const GROUND_ITEMS = ['INST', 'INST2'].flatMap((target) =>
  ['GROUND1STATUS', 'GROUND2STATUS'].map(
    (item) => `${target}__HEALTH_STATUS__${item}__CONVERTED`,
  ),
)
const GROUND_COLORS: Record<'DEFAULT' | 'TVAC', Record<string, string>> = {
  DEFAULT: { CONNECTED: 'GREEN', UNAVAILABLE: 'YELLOW' },
  TVAC: { CONNECTED: 'BLUE', UNAVAILABLE: 'RED' },
}

// The ground items whose limits color isn't the one the limits set gives
// their current state, as 'ITEM VALUE COLOR'. Empty when they all match.
async function groundColorMismatches(
  page: Page,
  limitsSet: 'DEFAULT' | 'TVAC',
): Promise<string[]> {
  const values: [string, string][] = await page.evaluate(async (items) => {
    const response = await fetch('/openc3-api/api', {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json-rpc',
        Authorization: localStorage.openc3Token,
      },
      body: JSON.stringify({
        jsonrpc: '2.0',
        method: 'get_tlm_values',
        params: [items],
        id: 1,
        keyword_params: { scope: 'DEFAULT' },
      }),
    })
    return (await response.json()).result
  }, GROUND_ITEMS)
  return values
    .map(([value, color], index) =>
      GROUND_COLORS[limitsSet][value] === color
        ? null
        : `${GROUND_ITEMS[index]} ${value} ${color}`,
    )
    .filter((mismatch) => mismatch !== null)
}

test('changes the limits set', async ({ page, utils }) => {
  // Startup is sequential for two Packet Viewers and one Telemetry Viewer.
  test.setTimeout(120000)
  const limitsSet = page.locator('[data-test=limits-set]').locator('input')
  await expect(limitsSet).not.toHaveValue('')
  // Other tests expect DEFAULT so restore it if an earlier run failed in TVAC
  if ((await limitsSet.inputValue()) !== 'DEFAULT') {
    await changeLimitsSet(page, 'DEFAULT')
  }

  // TVAC_ONLY and TVAC_HIGH_ONLY only define TVAC limits (no DEFAULT) so they
  // have no limits state with the DEFAULT limits set. Open the viewers before
  // changing the limits set to keep TVAC current as briefly as possible since
  // other tests expect DEFAULT limits.
  const viewers = [
    await openPacketViewer(page, utils, 'INST'),
    await openPacketViewer(page, utils, 'INST2'),
  ]
  const screen = await openLimitsScreen(page)
  await expectEmptyLimitsBars(screen)
  // Give the limits state time to update before checking it isn't colored
  await utils.sleep(2000)
  for (const viewer of viewers) {
    for (const item of TVAC_ITEMS) {
      await expect(packetViewerValue(viewer, item)).not.toHaveClass(
        LIMITS_COLOR,
      )
    }
  }

  try {
    await changeLimitsSet(page, 'TVAC')
    // The bars follow the limits set within the expect timeout (they used to
    // poll for it every 60s)
    for (const item of TVAC_ITEMS) {
      await expect(
        limitsBar(screen, item).locator('.limitsbar__arrow'),
      ).toBeVisible()
    }
    // Items without DEFAULT limits get a limits state once their set is current
    for (const viewer of viewers) {
      for (const item of TVAC_ITEMS) {
        await expect(packetViewerValue(viewer, item)).toHaveClass(LIMITS_COLOR)
      }
    }
    // The events table keeps earlier events so check the newest ones
    // The virtual table has spacer rows so only get the rows with events
    const events = page
      .locator('[data-test=limits-events]')
      .getByRole('row')
      .filter({ hasText: 'HEALTH_STATUS' })
    await searchLimitsEvents(page, 'TVAC_ONLY')
    await expect(events.nth(0)).toContainText(
      /INST2? HEALTH_STATUS TVAC_ONLY = /,
    )
    await searchLimitsEvents(page, '')
    // The ground STATE colors change with the next HEALTH_STATUS packet (1 Hz).
    // Allow longer in case the limits group specs have them disabled right now.
    await expect
      .poll(() => groundColorMismatches(page, 'TVAC'), { timeout: 60000 })
      .toEqual([])

    await changeLimitsSet(page, 'DEFAULT')
    await expectEmptyLimitsBars(screen)
    // Changing to a limits set the item doesn't define clears its limits state
    // right away rather than waiting for its next packet
    for (const viewer of viewers) {
      for (const item of TVAC_ITEMS) {
        await expect(packetViewerValue(viewer, item)).not.toHaveClass(
          LIMITS_COLOR,
        )
      }
    }
    await searchLimitsEvents(page, 'TVAC_ONLY')
    const cleared = [
      'INST HEALTH_STATUS TVAC_ONLY has no DEFAULT limits',
      'INST2 HEALTH_STATUS TVAC_ONLY has no DEFAULT limits',
    ]
    await expect
      .poll(async () => [
        await events.nth(0).innerText(),
        await events.nth(1).innerText(),
      ])
      .toEqual([
        expect.stringContaining('has no DEFAULT limits'),
        expect.stringContaining('has no DEFAULT limits'),
      ])
    for (const message of cleared) {
      await expect(page.locator('[data-test=limits-events]')).toContainText(
        message,
      )
    }
    await expect
      .poll(() => groundColorMismatches(page, 'DEFAULT'), { timeout: 60000 })
      .toEqual([])
  } finally {
    // Other tests expect DEFAULT so restore it even if this test fails
    if ((await limitsSet.inputValue()) !== 'DEFAULT') {
      await changeLimitsSet(page, 'DEFAULT')
    }
    for (const viewer of viewers) {
      await viewer.close()
    }
    await screen.close()
  }
})
