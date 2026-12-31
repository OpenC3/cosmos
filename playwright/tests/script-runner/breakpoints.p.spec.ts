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

import { test, expect } from '../fixture'
import { toggleMenu } from '../../utilities'

test.use({
  toolPath: '/tools/scriptrunner',
  toolName: 'Script Runner',
})

// Run this file's tests sequentially in one worker (overrides fullyParallel).
// Breakpoints are stored server-side per filename and 'remembers breakpoints
// and clears all' hits /script-api/breakpoints/delete/all, which wipes the
// breakpoint 'sets and clears breakpoints' just saved if they overlap.
// No other spec sets breakpoints, so the file as a whole can run alongside
// the other parallel specs.
test.describe.configure({ mode: 'default' })

test('sets and clears breakpoints', async ({ page, utils }) => {
  await page.locator('textarea').fill(`puts "a"
puts "b"
puts "c"
# This is a comment so it can't have a breakpoint
puts "d"
puts "e"`)
  await page.locator('.ace_gutter-cell').nth(2).click({ force: true })
  // Clicking the comment line's gutter must not set a breakpoint
  await page.locator('.ace_gutter-cell').nth(3).click({ force: true })
  await expect(page.locator('.ace_gutter-cell').nth(2)).toHaveClass(
    /ace_breakpoint/,
  )
  await expect(page.locator('.ace_gutter-cell').nth(3)).not.toHaveClass(
    /ace_breakpoint/,
  )

  await page.locator('[data-test=start-button]').click()
  await expect(page.locator('[data-test=state] input')).toHaveValue(
    'breakpoint',
    {
      timeout: 20000,
    },
  )
  await page.locator('[data-test=go-button]').click()
  await expect(page.locator('[data-test=state] input')).toHaveValue(
    'completed',
    {
      timeout: 20000,
    },
  )
  await expect(page.locator('[data-test=start-button]')).toBeEnabled()
  await utils.sleep(500) // Allow script to fully complete

  // Disable the breakpoint
  await page.locator('.ace_gutter-cell').nth(2).click({ force: true })
  await page.locator('[data-test=start-button]').click()
  await expect(page.locator('[data-test=state] input')).toHaveValue(
    'Connecting...',
    {
      timeout: 5000,
    },
  )
  await expect(page.locator('[data-test=state] input')).toHaveValue(
    'completed',
    {
      timeout: 20000,
    },
  )
})

test('remembers breakpoints and clears all', async ({ page, utils }) => {
  await toggleMenu(page.locator('[data-test=script-runner-file]'))
  await page.locator('text=Open File').click()
  await utils.sleep(500)
  await page
    .locator('[data-test=file-open-save-search] input')
    .fill('checks.rb')
  await page.locator('[role=dialog] >> text=checks >> nth=0').click() // nth=0 because INST, INST2
  await page.locator('[data-test=file-open-save-submit-btn]').click()
  await expect(page.locator('#sr-controls')).toContainText(
    `INST/procedures/checks.rb`,
  )
  await utils.sleep(1000) // Clicking on the ace gutters requires a little wait
  await page.locator('.ace_gutter-cell').nth(1).click({ force: true })
  await page.locator('.ace_gutter-cell').nth(3).click({ force: true })
  await toggleMenu(page.locator('[data-test=script-runner-file]'))
  // The save claims the lock before it posts, so a fixed sleep can reload the
  // page before the breakpoints are stored
  const saved = utils.saveComplete('INST/procedures/checks.rb')
  await page.locator('text=Save File').click()
  await saved
  await page.reload()
  await utils.sleep(1000) // allow page to reload
  // Reloading the page should bring up the previous script
  await expect(page.locator('#sr-controls')).toContainText(
    `INST/procedures/checks.rb`,
  )

  // Match just the breakpoint class rather than the full class attribute: ace
  // adds others of its own (ace_gutter-active-line, ace_error, ...) depending
  // on where the cursor and script state happen to be
  await expect(page.locator('.ace_gutter-cell').nth(1)).toHaveClass(
    /ace_breakpoint/,
  )
  await expect(page.locator('.ace_gutter-cell').nth(3)).toHaveClass(
    /ace_breakpoint/,
  )

  await toggleMenu(page.locator('[data-test=script-runner-script]'))
  await page.getByText('Delete All Breakpoints').click()
  await page.locator('[role=dialog] >> button:has-text("Delete")').click()

  await expect(page.locator('.ace_gutter-cell').nth(1)).not.toHaveClass(
    /ace_breakpoint/,
  )
  await expect(page.locator('.ace_gutter-cell').nth(3)).not.toHaveClass(
    /ace_breakpoint/,
  )
})
