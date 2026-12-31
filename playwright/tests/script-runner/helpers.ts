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

import type { Page } from '@playwright/test'
import type { Utilities } from '../../utilities'
import { expect } from '../fixture'
import { toggleMenu } from '../../utilities'

// Open a target procedure in Script Runner from File > Open File
export async function openFile(page: Page, utils: Utilities, filename: string) {
  await toggleMenu(page.locator('[data-test=script-runner-file]'))
  await page.locator('text=Open File').click()
  await utils.sleep(500) // Allow background data to fetch
  await expect(
    page.locator('[role=dialog]').getByText('INST2', { exact: true }),
  ).toBeVisible()
  await page.locator('[data-test=file-open-save-search] input').fill(filename)
  await page.locator(`[role=dialog] >> text=${filename}`).click()
  await page.locator('[data-test=file-open-save-submit-btn]').click()
  await expect(page.locator('[role=dialog]')).not.toBeVisible()

  // Check for potential "<User> is editing this script"
  // This can happen if we had to do a retry on this test
  // Both the read-only banner and the lock button's tooltip say this
  const someone = page.getByText('is editing this script').first()
  if (await someone.isVisible()) {
    await page.locator('[data-test="unlock-button"]').click()
    await page.locator('[data-test="confirm-dialog-force unlock"]').click()
  }
}

// Script Messages is a virtual table, so only the rows on screen are rendered.
// A plain toContainText misses a line that has scrolled out of view, and a
// not.toContainText passes whatever was printed. Filter the table with its
// Search box first so every buffered line that matches is rendered. Search is
// a case-insensitive substring match, so a RegExp needs a literal `search`.
export async function expectMessage(
  page: Page,
  expected: string | RegExp,
  options: {
    not?: boolean
    search?: string
    ignoreCase?: boolean
    timeout?: number
  } = {},
) {
  const { not = false, search, ...matchOptions } = options
  const filter = search ?? expected
  if (typeof filter !== 'string') {
    throw new Error('expectMessage needs a search string for a RegExp')
  }
  const searchInput = page.locator('[data-test=search-messages] input')
  await searchInput.fill(filter)
  const output = page.locator('[data-test=output-messages]')
  try {
    if (not) {
      await expect(output).not.toContainText(expected, matchOptions)
    } else {
      await expect(output).toContainText(expected, matchOptions)
    }
  } finally {
    await searchInput.fill('')
  }
}
