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
import { test, expect } from './../fixture'

test.use({
  toolPath: '/tools/scriptrunner',
  toolName: 'Script Runner',
})

const EDITING = 'is editing this script'

function scriptResponse(page: Page, path: string, method: 'GET' | 'POST') {
  return page.waitForResponse(
    (response) =>
      new URL(response.url()).pathname === `/script-api/scripts/${path}` &&
      response.request().method() === method,
  )
}

// Opens the script from its URL, the way a link or a page reload does, and
// waits until its contents and lock holder have loaded
async function openByUrl(page: Page, file: string, contents: string) {
  const loaded = scriptResponse(page, file, 'GET')
  await page.goto(`/tools/scriptrunner?file=${encodeURIComponent(file)}`, {
    waitUntil: 'domcontentloaded',
  })
  expect((await loaded).status()).toBe(200)
  await expect(page.locator('.ace_content')).toContainText(contents)
  // Let the lock message render (or not) after the contents land
  await page.waitForTimeout(500)
}

test('locks a script when it is edited, not when it is opened', async ({
  page,
  utils,
  context,
}) => {
  // Each run gets its own script, so no other worker or retry holds its lock
  const file = `INST/procedures/lock_test_${Date.now()}.rb`
  const contents = 'puts "lock test"'
  await page.locator('textarea').fill(contents)
  await page.locator('[data-test=script-runner-file]').click()
  await page.locator('text=Save File').click()
  await expect(page.locator('text=File Save As')).toBeVisible()
  await page.locator('[data-test=file-open-save-filename] input').fill(file)
  const saved = utils.saveComplete(file)
  await page.locator('[data-test=file-open-save-submit-btn]').click()
  await saved

  // Saving took the lock, and starting a new script releases it
  const released = scriptResponse(page, `${file}/unlock`, 'POST')
  await page.locator('[data-test=script-runner-file]').click()
  await page.locator('text=New File').click()
  await released

  // Two people open the script and neither locks out the other
  const other = await context.newPage()
  await openByUrl(page, file, contents)
  await openByUrl(other, file, contents)
  await expect(page.getByText(EDITING)).not.toBeVisible()
  await expect(other.getByText(EDITING)).not.toBeVisible()

  // Editing takes the lock
  let lock = scriptResponse(page, `${file}/lock`, 'POST')
  await page.locator('textarea').fill('# edited by the first page\n')
  expect((await lock).status()).toBe(200)

  // The other page opened the script before the lock was taken, so it finds
  // out when it tries to edit
  lock = scriptResponse(other, `${file}/lock`, 'POST')
  await other.locator('textarea').fill('# edited by the other page\n')
  expect((await lock).status()).toBe(409)
  await expect(other.getByText(EDITING)).toBeVisible()
  await expect(other.locator('[data-test=start-button]')).toBeDisabled()

  // Reopening the script from its URL shows the lock too
  await openByUrl(other, file, contents)
  await expect(other.getByText(EDITING)).toBeVisible()
  await expect(other.locator('[data-test=start-button]')).toBeDisabled()
  // and the script can't be deleted out from under the page editing it
  await other.locator('[data-test=script-runner-file]').click()
  await expect(
    other.locator('[data-test=script-runner-file-delete-file]'),
  ).toHaveClass(/v-list-item--disabled/)
  await other.keyboard.press('Escape')

  // Closing the script releases the lock
  const unlocked = scriptResponse(page, `${file}/unlock`, 'POST')
  await page.locator('[data-test=script-runner-file]').click()
  await page.locator('text=New File').click()
  await page.locator('button:has-text("Continue")').click()
  await unlocked
  await openByUrl(other, file, contents)
  await expect(other.getByText(EDITING)).not.toBeVisible()
  await expect(other.locator('[data-test=start-button]')).toBeEnabled()

  await other.locator('[data-test=script-runner-file]').click()
  await other.locator('text=Delete File').click()
  await expect(other.locator('text=Permanently delete file')).toBeVisible()
  const deleted = scriptResponse(other, `${file}/delete`, 'POST')
  await other.locator('button:has-text("Delete")').click()
  expect((await deleted).status()).toBe(200)
  await other.close()
})
