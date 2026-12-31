/*
# Copyright 2026 OpenC3, Inc.
# All Rights Reserved.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
# See LICENSE.md for more details.
*/

import { test, expect } from '../fixture'

test.use({
  toolPath: '/tools/admin/packages',
  toolName: 'Administrator',
  storageState: 'adminStorageState.json',
})

test('displays gem names', async ({ page, utils }) => {
  await expect(page.locator('[data-test=packageList]')).toContainText(
    /openc3-cosmos-demo-\d{1,2}\.\d{1,2}\.\d{1,2}.*\.gem/,
  )
  await expect(page.locator('[data-test=packageList]')).toContainText(
    /openc3-cosmos-tool-cmdsender-\d{1,2}\.\d{1,2}\.\d{1,2}.*\.gem/,
  )
})

// A wheel the system venv already has can't be upgraded from the shared folder,
// which comes after it on PYTHONPATH, so the upload dialog warns while shared is
// the target. The demo plugin has a venv, so the dialog offers a choice. The test
// cancels before anything uploads, so it changes no state.
test('warns when a shared upload duplicates a system package', async ({
  page,
  utils,
}) => {
  // The dialog compares the upload against the package lists the tab loads
  // when it opens, so reload and wait for both before uploading
  const loaded = Promise.all([
    page.waitForResponse(
      (r) => /\/openc3-api\/packages(\?|$)/.test(r.url()) && r.ok(),
    ),
    page.waitForResponse(
      (r) => r.url().includes('/openc3-api/packages/system') && r.ok(),
    ),
  ])
  await page.reload({ waitUntil: 'domcontentloaded' })
  await loaded

  const [fileChooser] = await Promise.all([
    page.waitForEvent('filechooser'),
    page.getByRole('button', { name: 'Install Package' }).click(),
  ])
  // requests is an openc3 dependency, so the system venv always has it
  await fileChooser.setFiles({
    name: 'requests-99.0.0-py3-none-any.whl',
    mimeType: 'application/octet-stream',
    buffer: Buffer.from(''),
  })

  const dialog = page.locator(
    '[role=dialog]:has-text("Select Plugin Environment")',
  )
  const select = dialog.locator('[data-test=python-venv-select]')
  const warning = dialog.locator('[data-test=python-system-conflict]')
  await expect(select).toBeVisible()
  // Nothing is preselected when there is a choice
  await expect(warning).toHaveCount(0)

  await select.click()
  await page.getByRole('option', { name: 'shared', exact: true }).click()
  await expect(warning).toContainText(/requests \S+ \(uploading 99\.0\.0\)/)

  // A plugin venv comes before the system venv, so it gets no warning
  await select.click()
  await page
    .getByRole('option', { name: /openc3-cosmos-demo/ })
    .first()
    .click()
  await expect(warning).toHaveCount(0)

  await dialog.getByRole('button', { name: 'Cancel' }).click()
  await expect(select).toBeHidden()
})
