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

import { test, expect } from './fixture'
import type { Page } from '@playwright/test'
import { format } from 'date-fns'

test.use({
  toolPath: '/tools/limitsmonitor',
  toolName: 'Limits Monitor',
})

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
  expect(
    await page.locator('[data-test=limits-set]').locator('input').inputValue(),
  ).toBe('DEFAULT')
  await page.locator('[data-test="limits-monitor-file"]').click()
  await page
    .locator('[data-test="limits-monitor-file-change-limits-set"]')
    .click()
  await page
    .getByRole('dialog')
    .locator('[data-test="change-limits-set"]')
    .click()
  await page.getByRole('option', { name: 'TVAC' }).click()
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
    .toBe('TVAC')

  await expect(page.locator('[data-test=limits-events]')).toContainText(
    'Setting Limits Set: TVAC',
  )
  // The colors change with the next HEALTH_STATUS packet (1 Hz). Allow longer
  // in case the limits group specs have the ground items disabled right now.
  await expect
    .poll(() => groundColorMismatches(page, 'TVAC'), { timeout: 60000 })
    .toEqual([])
  await page.locator('[data-test="limits-monitor-file"]').click()
  await page
    .locator('[data-test="limits-monitor-file-change-limits-set"]')
    .click()
  await page
    .getByRole('dialog')
    .locator('[data-test="change-limits-set"]')
    .click()
  await page.getByRole('option', { name: 'DEFAULT' }).click()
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
    .toBe('DEFAULT')
  await expect(page.locator('[data-test=limits-events]')).toContainText(
    'Setting Limits Set: DEFAULT',
  )
  await expect
    .poll(() => groundColorMismatches(page, 'DEFAULT'), { timeout: 60000 })
    .toEqual([])
})

test('saves, opens, and resets the configuration', async ({ page, utils }) => {
  await expect
    .poll(
      () =>
        page
          .locator('[data-test=limits-table]')
          .getByText('GROUND1STATUS')
          .count(),
      {
        timeout: 60000,
      },
    )
    .toBeGreaterThan(0)
  await expect
    .poll(
      () =>
        page
          .locator('[data-test=limits-table]')
          .getByText('GROUND2STATUS')
          .count(),
      {
        timeout: 60000,
      },
    )
    .toBeGreaterThan(0)

  // Ignore so we have something to check
  // Open the menu and click "Ignore Item"
  await page
    .locator('[data-test=limits-table]')
    .getByText('GROUND1STATUS')
    .first()
    .locator('xpath=ancestor::tr')
    .getByRole('button')
    .click()
  // Wait for menu to be visible and then click the option
  await page.waitForSelector('.v-list-item:has-text("Ignore Item")')
  await page.click('.v-list-item:has-text("Ignore Item")')

  await page
    .locator('[data-test=limits-table]')
    .getByText('GROUND2STATUS')
    .first()
    .locator('xpath=ancestor::tr')
    .getByRole('button')
    .click()
  // Wait for menu to be visible and then click the option
  await page.waitForSelector('.v-list-item:has-text("Ignore Item")')
  await page.click('.v-list-item:has-text("Ignore Item")')
  expect(await page.inputValue('[data-test=overall-state] input')).toMatch(
    'Some items ignored',
  )

  await page.locator('[data-test=limits-monitor-file]').click()
  await page.locator('text=Save Configuration').click()
  await page.getByLabel('Configuration Name').fill('playwright')
  await page.locator('button:has-text("Ok")').click()
  await expect(page.getByText(`Saved configurationplaywright`)).toBeVisible()
  // Saving the config shows a toast banner that auto-hides after ~5s, so its
  // Dismiss button can disappear (or be briefly covered by a transitioning
  // toast) before the click lands. Tolerate it already being gone, then make
  // sure no toast remains over the page before continuing.
  await page
    .getByRole('button', { name: 'Dismiss' })
    .click({ timeout: 5000 })
    .catch(() => {})

  await page.locator('[data-test=limits-monitor-file]').click()
  await page.locator('text=Open Configuration').click()
  // Exact match so other tests' configs (e.g. playwright-ignored-mix) don't match
  await page.getByRole('cell', { name: 'playwright', exact: true }).click()
  await page.locator('button:has-text("Ok")').click()
  // Opening the config shows a toast banner that auto-hides after ~5s, so its
  // Dismiss button can disappear (or be briefly covered by a transitioning
  // toast) before the click lands. Tolerate it already being gone, then make
  // sure no toast remains over the page before continuing.
  await page
    .getByRole('button', { name: 'Dismiss' })
    .click({ timeout: 5000 })
    .catch(() => {})

  await page.locator('[data-test=limits-monitor-file]').click()
  await page.locator('text=Show Ignored').click()
  await expect(
    page.locator('div[role="dialog"]:has-text("Ignored Items")'),
  ).toContainText('GROUND1STATUS')
  await expect(
    page.locator('div[role="dialog"]:has-text("Ignored Items")'),
  ).toContainText('GROUND2STATUS')
  await page.locator('button:has-text("Ok")').click()

  // Reset this test configuration
  await page.locator('[data-test=limits-monitor-file]').click()
  await page.locator('text=Reset Configuration').click()
  await utils.sleep(200) // Allow menu to close
  expect(await page.inputValue('[data-test=overall-state] input')).not.toMatch(
    'Some items ignored',
  )

  // Delete this test configuration
  await page.locator('[data-test=limits-monitor-file]').click()
  await page.locator('text=Open Configuration').click()
  await page
    .getByRole('row')
    .filter({
      has: page.getByRole('cell', { name: 'playwright', exact: true }),
    })
    .locator('[data-test=item-delete]')
    .click()
  await page.locator('button:has-text("Delete")').click()
  await page.locator('[data-test=open-config-cancel-btn]').click()
})

test('temporarily hides items', async ({ page, utils }) => {
  // A hidden item only comes back when the demo next drives it out of limits (a
  // new LIMITS_CHANGE event) -- there is no periodic out-of-limits refresh -- so
  // both TEMP1s reappearing can take a while. Allow extra time; the default 60s
  // test timeout otherwise cuts the reappearance poll short.
  test.slow()
  // Since we're checking count() which is instant we need to poll
  await expect
    .poll(
      () => page.locator('[data-test=limits-table]').getByText('TEMP1').count(),
      {
        timeout: 60000,
      },
    )
    .toBe(2)

  // Hide both TEMP1s
  await page
    .locator('[data-test=limits-table]')
    .getByText('TEMP1')
    .first()
    .locator('xpath=ancestor::tr')
    .getByRole('button')
    .click()
  // Wait for menu to be visible and then click the option
  await page.waitForSelector('.v-list-item:has-text("Temporarily Hide Item")')
  await page.click('.v-list-item:has-text("Temporarily Hide Item")')

  await page
    .locator('[data-test=limits-table]')
    .getByText('TEMP1')
    .first()
    .locator('xpath=ancestor::tr')
    .getByRole('button')
    .click()
  // Wait for menu to be visible and then click the option
  await page.waitForSelector('.v-list-item:has-text("Temporarily Hide Item")')
  await page.click('.v-list-item:has-text("Temporarily Hide Item")')

  // Now wait for them to come back
  // Since we're checking count() which is instant we need to poll
  await expect
    .poll(
      () => page.locator('[data-test=limits-table]').getByText('TEMP1').count(),
      {
        timeout: 120000,
      },
    )
    .toBe(2)
})

test('ignores items', async ({ page, utils }) => {
  test.setTimeout(300000) // 5 min
  await expect
    .poll(
      () => page.locator('[data-test=limits-table]').getByText('TEMP1').count(),
      {
        timeout: 60000,
      },
    )
    .toBe(2)

  // Ignore both TEMP1s
  await page
    .locator('[data-test=limits-table]')
    .getByText('TEMP1')
    .first()
    .locator('xpath=ancestor::tr')
    .getByRole('button')
    .click()
  // Wait for menu to be visible and then click the option
  await page.waitForSelector('.v-list-item:has-text("Ignore Item")')
  await page.click('.v-list-item:has-text("Ignore Item")')

  await page
    .locator('[data-test=limits-table]')
    .getByText('TEMP1')
    .first()
    .locator('xpath=ancestor::tr')
    .getByRole('button')
    .click()
  // Wait for menu to be visible and then click the option
  await page.waitForSelector('.v-list-item:has-text("Ignore Item")')
  await page.click('.v-list-item:has-text("Ignore Item")')
  await expect(
    page.locator('[data-test=limits-table]').getByText('TEMP1'),
  ).not.toBeVisible()
  expect(await page.inputValue('[data-test=overall-state] input')).toMatch(
    'Some items ignored',
  )

  // Check the menu
  await page.locator('[data-test=limits-monitor-file]').click()
  await page.locator('text=Show Ignored').click()
  await expect(page.locator('.v-dialog')).toContainText('TEMP1')
  // Clear all ignored
  await page.locator('button:has-text("Clear All")').click()
  await page.locator('button:has-text("Ok")').click()
  await expect(page.locator('.v-dialog')).not.toBeInViewport()

  await page.locator('[data-test=limits-monitor-file]').click()
  await page.locator('text=Show Ignored').click()
  await expect(page.locator('.v-dialog')).not.toContainText('TEMP1')
  await page.locator('button:has-text("Ok")').click()
  await expect(page.locator('.v-dialog')).not.toBeVisible()
  // Wait for the TEMP1 to show up again
  await expect
    .poll(
      () => page.locator('[data-test=limits-table]').getByText('TEMP1').count(),
      {
        timeout: 60000,
      },
    )
    .toBe(2)
})

test('ignores entire packets', async ({ page, utils }) => {
  // The INST and INST2 targets both have VALUE2 and VALUE4 as red
  await expect(
    page.locator('[data-test=limits-table]').getByText('VALUE2'),
  ).toHaveCount(2)
  await expect(
    page.locator('[data-test=limits-table]').getByText('VALUE4'),
  ).toHaveCount(2)

  // Ignore the entire VALUE2 packet
  await page
    .locator('[data-test=limits-table]')
    .getByText('VALUE2')
    .first()
    .locator('xpath=ancestor::tr')
    .getByRole('button')
    .click()
  // Wait for menu to be visible and then click the option
  await page.waitForSelector('.v-list-item:has-text("Ignore Entire Packet")')
  await page.click('.v-list-item:has-text("Ignore Entire Packet")')
  await expect(
    page.locator('[data-test=limits-table]').getByText('VALUE2'),
  ).toHaveCount(1)
  await expect(
    page.locator('[data-test=limits-table]').getByText('VALUE4'),
  ).toHaveCount(1)

  // Check the menu
  await page.locator('[data-test=limits-monitor-file]').click()
  await page.locator('text=Show Ignored').click()
  await expect(page.locator('.v-dialog')).toContainText('PARAMS') // INST[2] PARAMS
  // Find the items and delete them to restore them
  await page.locator('[data-test=remove-ignore-0]').click()
  await expect(page.locator('.v-dialog')).not.toContainText('PARAMS') // INST[2] PARAMS
  await page.locator('button:has-text("Ok")').click()

  // Now we find both items again
  await expect
    .poll(
      () =>
        page.locator('[data-test=limits-table]').getByText('VALUE2').count(),
      {
        timeout: 10000,
      },
    )
    .toBe(2)
  await expect
    .poll(
      () =>
        page.locator('[data-test=limits-table]').getByText('VALUE4').count(),
      {
        timeout: 10000,
      },
    )
    .toBe(2)
})

test('restores ignored packets and items from a saved configuration', async ({
  page,
  utils,
}) => {
  test.setTimeout(300000) // 5 min
  const configName = 'playwright-ignored-mix'

  // Ignoring an entire packet stores TARGET__PACKET while ignoring a single item
  // stores TARGET__PACKET__ITEM. Saving both and re-opening the configuration
  // re-creates LimitsControl, whose created() hook has to tell them apart again.
  await expect(
    page.locator('[data-test=limits-table]').getByText('VALUE2'),
  ).toHaveCount(2)
  await page
    .locator('[data-test=limits-table]')
    .getByText('VALUE2')
    .first()
    .locator('xpath=ancestor::tr')
    .getByRole('button')
    .click()
  await page.waitForSelector('.v-list-item:has-text("Ignore Entire Packet")')
  await page.click('.v-list-item:has-text("Ignore Entire Packet")')

  await page
    .locator('[data-test=limits-table]')
    .getByText('GROUND1STATUS')
    .first()
    .locator('xpath=ancestor::tr')
    .getByRole('button')
    .click()
  await page.waitForSelector('.v-list-item:has-text("Ignore Item")')
  await page.click('.v-list-item:has-text("Ignore Item")')

  await page.locator('[data-test=limits-monitor-file]').click()
  await page.locator('text=Save Configuration').click()
  await page.getByLabel('Configuration Name').fill(configName)
  await page.locator('button:has-text("Ok")').click()
  await expect(page.getByText(`Saved configuration${configName}`)).toBeVisible()
  // The toast auto-hides after ~5s so its Dismiss button may already be gone
  await page
    .getByRole('button', { name: 'Dismiss' })
    .click({ timeout: 5000 })
    .catch(() => {})

  // Clear everything so re-opening the configuration has to restore it
  await page.locator('[data-test=limits-monitor-file]').click()
  await page.locator('text=Reset Configuration').click()
  await utils.sleep(200) // Allow menu to close
  await expect
    .poll(
      () =>
        page.locator('[data-test=limits-table]').getByText('VALUE2').count(),
      { timeout: 10000 },
    )
    .toBe(2)

  await page.locator('[data-test=limits-monitor-file]').click()
  await page.locator('text=Open Configuration').click()
  await page.locator(`td:has-text("${configName}")`).click()
  await page.locator('button:has-text("Ok")').click()
  await page
    .getByRole('button', { name: 'Dismiss' })
    .click({ timeout: 5000 })
    .catch(() => {})

  // The packet entry has to be re-applied as a packet: ignoring a packet drops
  // every item in it, so only the other target's VALUE2 and VALUE4 remain. If it
  // had been re-applied as an item instead, both would still be showing.
  await expect
    .poll(
      () =>
        page.locator('[data-test=limits-table]').getByText('VALUE2').count(),
      { timeout: 10000 },
    )
    .toBe(1)
  await expect(
    page.locator('[data-test=limits-table]').getByText('VALUE4'),
  ).toHaveCount(1)

  await page.locator('[data-test=limits-monitor-file]').click()
  await page.locator('text=Show Ignored').click()
  const ignoredDialog = page.locator(
    'div[role="dialog"]:has-text("Ignored Items")',
  )
  await expect(ignoredDialog).toContainText('PARAMS') // INST[2] PARAMS, the packet
  // The item keeps all three of its parts. Had it been re-applied as a packet
  // the item name would have been dropped, leaving only "<TARGET> HEALTH_STATUS"
  await expect(ignoredDialog).toContainText('HEALTH_STATUS GROUND1STATUS')
  await page.locator('button:has-text("Ok")').click()

  // Reset and delete this test configuration
  await page.locator('[data-test=limits-monitor-file]').click()
  await page.locator('text=Reset Configuration').click()
  await utils.sleep(200) // Allow menu to close
  await page.locator('[data-test=limits-monitor-file]').click()
  await page.locator('text=Open Configuration').click()
  await page
    .locator(`tr:has-text("${configName}") [data-test=item-delete]`)
    .click()
  await page.locator('button:has-text("Delete")').click()
  await page.locator('[data-test=open-config-cancel-btn]').click()
})

test('displays the limits log', async ({ page, utils }) => {
  // Just verify we see dates and the various red, yellow, green states
  await expect(page.locator('[data-test=limits-events]')).toContainText(
    format(new Date(), 'yyyy-MM-dd'),
  )
  // Force each state rather than waiting for the sim to sweep into them, which
  // can take longer than the timeout. TEMP4 is yellow from 60 and red above 80
  // and, unlike TEMP1, has no limits response that would send commands. The
  // sim's next packet puts it back to green. It's stored as a scaled integer,
  // so the logged values are close to the injected ones rather than exact.
  const events = page.locator('[data-test=limits-events]')
  await utils.api('inject_tlm', ['INST', 'HEALTH_STATUS', { TEMP4: 90 }])
  await expect(events).toContainText(
    /INST HEALTH_STATUS TEMP4 = [\d.]+ is RED_HIGH/,
  )
  await utils.api('inject_tlm', ['INST', 'HEALTH_STATUS', { TEMP4: 70 }])
  await expect(events).toContainText(
    /INST HEALTH_STATUS TEMP4 = [\d.]+ is YELLOW_HIGH/,
  )
  await expect(events).toContainText(
    /INST HEALTH_STATUS TEMP4 = [\d.]+ is GREEN/,
  )
})
