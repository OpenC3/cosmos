/*
# Copyright 2026 OpenC3, Inc.
# All Rights Reserved.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
# See LICENSE.md for more details.
*/

import { Page } from '@playwright/test'
import { test, expect } from './fixture'
import { toggleMenu } from '../utilities'

test.use({
  toolPath: '/tools/bucketexplorer',
  toolName: 'Bucket Explorer',
})

// Script Runner's File menu button is teleported into the tool bar while the
// tool is still fetching its file list and the user's roles. A click that lands
// mid-mount is swallowed and the menu never opens, so the follow-up
// `text=New File` waits out the whole action timeout. Retry the open, and only
// click when the menu is actually closed so we never toggle it shut again.
async function openScriptRunnerFileMenu(page: Page) {
  await expect(async () => {
    if (!(await page.locator('text=New File').isVisible())) {
      await toggleMenu(page.locator('[data-test=script-runner-file]'))
    }
    await expect(page.locator('text=New File')).toBeVisible({ timeout: 2000 })
  }).toPass()
}

// Run a trivial script so that config/DEFAULT/targets_modified/__TEMP__ exists
// and has something in it for the bucket explorer tests below.
async function runTempScript(page: Page) {
  await page.goto('/tools/scriptrunner')
  await expect(page.locator('#openc3-app-toolbar')).toContainText(
    'Script Runner',
  )
  await openScriptRunnerFileMenu(page)
  await page.locator('text=New File').click()
  await expect(page.locator('textarea')).toHaveText('')
  await page.locator('textarea').fill(`print('hello world')`)
  await page.locator('[data-test=start-button]').click()
  await expect(page.locator('[data-test=state] input')).toHaveValue(
    'completed',
    {
      timeout: 30000,
    },
  )
}

//
// Test the basic functionality of the application
//
test('navigate config bucket', async ({ page, utils }) => {
  // Initially empty
  await expect(
    page.getByRole('cell', { name: 'No data available' }),
  ).toBeVisible()

  await page.getByText('config', { exact: true }).click()
  await expect(page).toHaveURL(/.*\/tools\/bucketexplorer\/config%2F/)
  await page.getByRole('cell', { name: 'DEFAULT' }).click()
  await expect(page.locator('[data-test="file-path"]')).toContainText(
    '/ DEFAULT /',
  )
  await expect(page).toHaveURL(/.*\/tools\/bucketexplorer\/config%2FDEFAULT%2F/)
  await page.getByRole('cell', { name: 'targets', exact: true }).click()
  await expect(page.locator('[data-test="file-path"]')).toContainText(
    '/ DEFAULT / targets /',
  )
  await expect(page).toHaveURL(
    /.*\/tools\/bucketexplorer\/config%2FDEFAULT%2Ftargets%2F/,
  )
  await page.getByRole('cell', { name: 'INST', exact: true }).click()
  await expect(page.locator('[data-test="file-path"]')).toContainText(
    '/ DEFAULT / targets / INST /',
  )
  await expect(page).toHaveURL(
    /.*\/tools\/bucketexplorer\/config%2FDEFAULT%2Ftargets%2FINST%2F/,
  )
  // Don't hard-code the row count: it changes whenever the demo target adds
  // folders or files (e.g. dashboards)
  await expect(
    page.getByRole('cell', { name: 'dashboards', exact: true }),
  ).toBeVisible()
  await expect(page.locator('tbody > tr:has-text("target.txt")')).toHaveCount(1)
  const rowCount = await page.locator('tbody > tr').count()

  // Clicking a file should do nothing
  await page.getByRole('cell', { name: 'target.txt' }).click()
  await expect(page).toHaveURL(
    /.*\/tools\/bucketexplorer\/config%2FDEFAULT%2Ftargets%2FINST%2F/,
  )
  await expect(page.locator('tbody > tr')).toHaveCount(rowCount)
  // Download the file
  await utils.download(
    page,
    'tbody > tr:has-text("target.txt") [data-test="download-file"]',
    function (contents) {
      expect(contents).toContain('LANGUAGE')
      expect(contents).toContain('IGNORE_PARAMETER')
      expect(contents).toContain('IGNORE_ITEM')
    },
  )

  await page.locator('[data-test="be-nav-back"]').click()
  await expect(page.locator('[data-test="file-path"]')).toContainText(
    '/ DEFAULT / targets /',
  )
  await expect(page).toHaveURL(
    /.*\/tools\/bucketexplorer\/config%2FDEFAULT%2Ftargets%2F/,
  )
  await page.locator('[data-test="be-nav-back"]').click()
  await expect(page.locator('[data-test="file-path"]')).toContainText(
    '/ DEFAULT /',
  )
  await expect(page).toHaveURL(/.*\/tools\/bucketexplorer\/config%2FDEFAULT%2F/)
  await page.locator('[data-test="be-nav-back"]').click()
  await expect(page.locator('[data-test="file-path"]')).toHaveText('/')
  await expect(page).toHaveURL(/.*\/tools\/bucketexplorer\/config%2F/)
  // Back again just to show that doesn't break things
  await page.locator('[data-test="be-nav-back"]').click()
  await expect(page.locator('[data-test="file-path"]')).toHaveText('/')
  await expect(page).toHaveURL(/.*\/tools\/bucketexplorer\/config%2F/)
})

test('navigate gems volume', async ({ page, utils }) => {
  await page.getByText('gems').click()
  // Note the URL is prefixed with %2F, i.e. '/'
  await expect(page).toHaveURL(/.*\/tools\/bucketexplorer\/%2Fgems%2F/)
  await page.getByRole('cell', { name: 'cosmoscache' }).click()
  await expect(page.locator('[data-test="file-path"]')).toContainText(
    '/ cosmoscache /',
  )
  await expect(page).toHaveURL(
    /.*\/tools\/bucketexplorer\/%2Fgems%2Fcosmoscache%2F/,
  )

  await page.locator('[data-test="search-input"] input').fill('bucket')
  expect(await page.locator('tbody > tr').count()).toBeGreaterThanOrEqual(1)
  // Download the file
  await utils.download(page, 'tbody > tr [data-test="download-file"] >> nth=0')

  // Reload and ensure we get to the same place
  await page.reload()
  await expect(page.locator('[data-test="file-path"]')).toContainText(
    '/ cosmoscache /',
  )
  await expect(page).toHaveURL(
    /.*\/tools\/bucketexplorer\/%2Fgems%2Fcosmoscache%2F/,
  )
  await page.locator('[data-test="search-input"] input').fill('bucket')
  expect(await page.locator('tbody > tr').count()).toBeGreaterThanOrEqual(1)
})

// Volume downloads used to be base64 encoded into JSON which fails for files
// over ~2GB (Ruby memory / browser max string length). Create a sparse >2GB
// file in the plugin_default volume via Script Runner (which shares /plugins
// with the API) so it takes no real disk space. Runs as admin because the
// cleanup deletes from a volume, which is admin-only (core users are always
// admin, Enterprise's default operator is not). The @admin tag makes the
// fixture sign in as admin if the saved session has gone stale.
test.describe(() => {
  test.use({ storageState: 'adminStorageState.json' })
  test(
    'download large file from volume',
    { tag: '@admin' },
    async ({ page, utils }) => {
      // Kubernetes doesn't mount the plugin volume at /plugins, so the script
      // can't create the file. The volume download is the same code either
      // way and the Docker runs cover it.
      test.skip(
        !!process.env.OPENC3_KUBERNETES,
        'Kubernetes does not mount /plugins in Script Runner',
      )
      test.setTimeout(5 * 60 * 1000)
      const filename = `large_download_${Math.ceil(Math.random() * 1_000_000)}.bin`
      const size = 2_200_000_000

      await page.goto('/tools/scriptrunner')
      await expect(page.locator('#openc3-app-toolbar')).toContainText(
        'Script Runner',
      )
      await openScriptRunnerFileMenu(page)
      await page.locator('text=New File').click()
      await expect(page.locator('textarea')).toHaveText('')
      // Leading puts forces Ruby language detection
      await page
        .locator('textarea')
        .fill(
          `puts "start"\nFile.open('/plugins/DEFAULT/${filename}', 'wb') { |f| f.truncate(${size}) }`,
        )
      await page.locator('[data-test=start-button]').click()
      await expect(page.locator('[data-test=state] input')).toHaveValue(
        'completed',
        { timeout: 30000 },
      )

      try {
        await page.goto('/tools/bucketexplorer/%2Fplugin_default%2F')
        await expect(page.locator('#openc3-app-toolbar')).toContainText(
          'Bucket Explorer',
        )
        await page.locator('[data-test="search-input"] input').fill(filename)
        await expect(page.getByRole('cell', { name: filename })).toBeVisible()

        // Either the browser starts a download or we get the failure toast
        const downloadPromise = page.waitForEvent('download', {
          timeout: 120000,
        })
        const failurePromise = page
          .getByText(`Unable to download file ${filename}`)
          .waitFor({ timeout: 120000 })
          .then(() => {
            throw new Error(`Failed to download ${filename} from volume`)
          })
        failurePromise.catch(() => {}) // Ignore the loser of the race
        await page
          .locator(`tr:has-text("${filename}") [data-test="download-file"]`)
          .click()
        const download = await Promise.race([downloadPromise, failurePromise])
        expect(download.suggestedFilename()).toBe(filename)
        // Streaming started which is all we need, don't write 2GB to disk
        await download.cancel()
      } finally {
        await page.goto('/tools/bucketexplorer/%2Fplugin_default%2F')
        await page.locator('[data-test="search-input"] input').fill(filename)
        await page
          .locator(`tr:has-text("${filename}") [data-test="delete-file"]`)
          .click()
        await page.locator('[data-test="confirm-dialog-delete"]').click()
        await expect(
          page.getByRole('cell', { name: filename }),
        ).not.toBeVisible()
      }
    },
  )
})

test('direct URLs', async ({ page, utils }) => {
  await utils.sleep(500) // Wait for the app to be ready
  // Verify using slashes rather than %2F works
  await page.goto('/tools/bucketexplorer/config%2FDEFAULT%2Ftargets%2F')
  await expect(page.locator('#openc3-app-toolbar')).toContainText(
    'Bucket Explorer',
  )
  // Can't match exact because Enterprise has the PW_TEST target
  await expect.poll(() => page.locator('tr').count()).toBeGreaterThan(4)

  // Basic makes it a bucket
  await page.goto('/tools/bucketexplorer/blah')
  await expect(page.locator('#openc3-app-toolbar')).toContainText(
    'Bucket Explorer',
  )
  await expect(
    page.getByText('Unknown bucket / volume OPENC3_BLAH_BUCKET', {
      exact: true,
    }),
  ).toBeVisible()
  // Prepending %2F makes it a volume
  await page.goto('/tools/bucketexplorer/%2FBAD')
  await expect(page.locator('#openc3-app-toolbar')).toContainText(
    'Bucket Explorer',
  )
  await expect(
    page.getByText('Unknown bucket / volume OPENC3_BAD_VOLUME', {
      exact: true,
    }),
  ).toBeVisible()
})

test('view file', async ({ page, utils }) => {
  await page.getByText('config', { exact: true }).click()
  await page.getByRole('cell', { name: 'DEFAULT' }).click()
  await page.getByRole('cell', { name: 'targets', exact: true }).click()
  await page.getByRole('cell', { name: 'INST', exact: true }).click()
  await page.getByRole('cell', { name: 'procedures' }).click()
  await page.locator('[data-test="search-input"] input').fill('calendar')
  await page.locator('[data-test="view-file"]').first().click()
  await expect(page.locator('pre')).toContainText('create_timeline')
  await page.getByRole('button', { name: 'Ok' }).click()
  await page.locator('[data-test="search-input"] input').fill('')
  await page.getByText('INST', { exact: true }).click()
  await utils.sleep(500) // Allow the page to render
  await page.locator('[data-test="search-input"] input').fill('target.txt')
  await page.locator('[data-test="view-file"]').first().click()
  await expect(page.locator('pre')).toContainText('LANGUAGE ruby')
  await page.getByRole('button', { name: 'Ok' }).click()
})

test('upload and delete', async ({ page, utils }) => {
  // Create a file so we have something in __TEMP__
  await runTempScript(page)

  await page.goto('/tools/bucketexplorer')
  await page.getByText('config', { exact: true }).click()
  await expect(page).toHaveURL(/.*\/tools\/bucketexplorer\/config%2F/)
  await expect(page.locator('[data-test="file-path"]')).toHaveText('/')
  await page.getByRole('cell', { name: 'DEFAULT' }).click()
  await expect(page.locator('[data-test="file-path"]')).toHaveText(
    '/ DEFAULT /',
  )
  await page.getByRole('cell', { name: 'targets_modified' }).click()
  await expect(page.locator('[data-test="file-path"]')).toHaveText(
    '/ DEFAULT / targets_modified /',
  )
  await page.getByRole('cell', { name: '__TEMP__' }).click()
  await expect(page.locator('[data-test="file-path"]')).toHaveText(
    '/ DEFAULT / targets_modified / __TEMP__ /',
  )

  // Note that Promise.all prevents a race condition
  // between clicking and waiting for the file chooser.
  await expect(page.getByLabel('prepended action')).toBeVisible()
  const [fileChooser] = await Promise.all([
    // It is important to call waitForEvent before click to set up waiting.
    page.waitForEvent('filechooser'),
    // Opens the file chooser.
    await page.getByLabel('prepended action').click(),
  ])
  await fileChooser.setFiles('package.json')
  await page.locator('[data-test="upload-file-submit-btn"]').click()

  await expect(page.getByRole('cell', { name: 'package.json' })).toBeVisible()
  await page
    .locator('tr:has-text("package.json") [data-test="delete-file"]')
    .click()
  await page.locator('[data-test="confirm-dialog-delete"]').click()
})

// Helper to upload package.json to a renamed path inside __TEMP__
async function uploadAs(page: any, filename: string) {
  await expect(page.getByLabel('prepended action')).toBeVisible()
  const [fileChooser] = await Promise.all([
    page.waitForEvent('filechooser'),
    page.getByLabel('prepended action').click(),
  ])
  await fileChooser.setFiles('package.json')
  await page
    .locator('[data-test="upload-file-path"] input')
    .fill(`DEFAULT/targets_modified/__TEMP__/${filename}`)
  await page.locator('[data-test="upload-file-submit-btn"]').click()
  await expect(page.getByRole('cell', { name: filename })).toBeVisible()
}

test('delete multiple selected files', async ({ page, utils }) => {
  const id = Math.ceil(Math.random() * 1_000_000)
  const files = [
    `multi_${id}_a.json`,
    `multi_${id}_b.json`,
    `multi_${id}_c.json`,
  ]

  await page.goto(
    '/tools/bucketexplorer/config%2FDEFAULT%2Ftargets_modified%2F__TEMP__%2F',
  )
  await expect(page.locator('#openc3-app-toolbar')).toContainText(
    'Bucket Explorer',
  )

  for (const f of files) {
    await uploadAs(page, f)
  }

  // Select all uploaded files via per-row checkbox
  for (const f of files) {
    await page.locator(`tr:has-text("${f}") input[type="checkbox"]`).check()
  }

  // Both action buttons visible with count
  await expect(page.locator('[data-test="delete-selected"]')).toContainText(
    'Delete 3 Selected',
  )
  await expect(page.locator('[data-test="download-selected"]')).toContainText(
    'Download 3 Selected',
  )

  // Trigger delete + confirm
  await page.locator('[data-test="delete-selected"]').click()
  await page.locator('[data-test="confirm-dialog-delete"]').click()

  // Results phase shown, success summary, OK to dismiss
  await expect(page.locator('[data-test="delete-results"]')).toContainText(
    'Deleted 3 of 3',
  )
  await expect(page.locator('[data-test="delete-failed-list"]')).toHaveCount(0)
  await page.locator('[data-test="delete-results-ok"]').click()

  // Files gone, action button gone
  for (const f of files) {
    await expect(page.getByRole('cell', { name: f })).not.toBeVisible()
  }
  await expect(page.locator('[data-test="delete-selected"]')).not.toBeVisible()
  await expect(
    page.locator('[data-test="download-selected"]'),
  ).not.toBeVisible()
})

test('navigate logs and tools bucket', async ({ page, utils }) => {
  // raw_logs only appears once the raw packet log file is cut to the bucket,
  // which happens on INST's TLM_LOG_CYCLE_TIME (60s in CI, 300s locally), so
  // allow enough time for that cycle plus the reload retries below.
  test.setTimeout(7 * 60 * 1000)
  // Keep clicking alternatively on tools and then logs to force a refresh
  // This allows the DEFAULT folder to appear in time
  await expect(async () => {
    await page.getByText('tools', { exact: true }).click()
    await page.getByText('logs', { exact: true }).click()
    await expect(page.getByRole('cell', { name: 'DEFAULT' })).toBeVisible()
  }).toPass()
  await expect(page).toHaveURL(/.*\/tools\/bucketexplorer\/logs%2F/)

  await page.getByRole('cell', { name: 'DEFAULT' }).click()
  await expect(page.locator('[data-test="file-path"]')).toHaveText(
    '/ DEFAULT /',
  )
  await expect(page).toHaveURL(/.*\/tools\/bucketexplorer\/logs%2FDEFAULT%2F/)
  // Don't require the Enterprise 'notebooks' folder here: it is only created
  // once a notebook is actually run (Notebook.run puts the running copy into
  // OPENC3_LOGS_BUCKET), so it exists only if the enterprise notebooks spec
  // already ran in this stack. Allow it, but don't depend on it.
  await expect(page.locator('tbody > tr').first()).toHaveText(
    /notebooks|\w+_logs/,
  )
  await expect(page.locator('tbody > tr').last()).toHaveText(/\w+_logs/)
  // Reload (also verifies we return to the same place) until the raw_logs
  // folder has been cut to the bucket - on a fresh instance it isn't there
  // until the first TLM_LOG_CYCLE_TIME elapses, and the listing only refreshes
  // on reload.
  await expect(async () => {
    await page.reload()
    await expect(page.locator('[data-test="file-path"]')).toHaveText(
      '/ DEFAULT /',
    )
    await expect(page).toHaveURL(/.*\/tools\/bucketexplorer\/logs%2FDEFAULT%2F/)
    await expect(page.getByRole('cell', { name: 'raw_logs' })).toBeVisible()
  }).toPass({ timeout: 6 * 60 * 1000 })
  // Ensure the log files have the correct dates
  let date = new Date().toISOString().split('T')[0].replace(/-/g, '')
  await page.getByRole('cell', { name: 'raw_logs' }).click()
  await page.getByRole('cell', { name: 'tlm' }).click()
  await page.getByRole('cell', { name: 'INST', exact: true }).click()
  // Verify no bad dates
  await expect(page.getByText('1970')).not.toBeVisible()
  await page.getByRole('cell', { name: date }).click()
  // Don't check for date because 2 files could be present
  await expect(
    page.getByText('DEFAULT__INST__ALL__rt__raw').first(),
  ).toBeVisible()

  await page.getByText('tools').click()
  await expect(page).toHaveURL(/.*\/tools\/bucketexplorer\/tools%2F/)
  // Don't hard-code the tool count: it changes whenever a tool is added.
  // Check a few tools that exist in both Core and Enterprise instead.
  for (const tool of [
    'cmdsender',
    'cmdtlmserver',
    'dashboards',
    'scriptrunner',
    'tlmviewer',
  ]) {
    await expect(
      page.getByRole('cell', { name: tool, exact: true }),
    ).toBeVisible()
  }
})

test('auto refreshes to update files', async ({ page, utils, context }) => {
  test.slow()
  const identifier = Math.ceil(Math.random() * 1000)
  const filename = `refresh_package_${identifier}.json`
  // Create a file so we have something in __TEMP__
  await runTempScript(page)

  // Open another tab and navigate to the __TEMP__ dir
  const pageTwo = await context.newPage()
  pageTwo.goto('/tools/bucketexplorer')
  await pageTwo.getByText('config', { exact: true }).click()
  await pageTwo.getByRole('cell', { name: 'DEFAULT' }).click()
  await pageTwo.getByRole('cell', { name: 'targets_modified' }).click()
  await pageTwo.getByRole('cell', { name: '__TEMP__' }).click()

  // Set the refresh interval on the second tab to be really slow
  await toggleMenu(pageTwo.locator('[data-test=bucket-explorer-file]'))
  await pageTwo.locator('[data-test=bucket-explorer-file-options]').click()
  await pageTwo
    .locator('[role=dialog] [data-test=refresh-interval] input')
    .fill('1000')
  await pageTwo.getByRole('button', { name: 'Save' }).click()

  // Upload a file from the first tab
  await page.goto(
    'tools/bucketexplorer/config%2FDEFAULT%2Ftargets_modified%2F__TEMP__%2F',
  )
  await expect(page.locator('#openc3-app-toolbar')).toContainText(
    'Bucket Explorer',
  )
  await expect(page.getByLabel('prepended action')).toBeVisible()
  const [fileChooser] = await Promise.all([
    page.waitForEvent('filechooser'),
    await page.getByLabel('prepended action').click(),
  ])
  await fileChooser.setFiles('package.json')
  await page
    .locator('[data-test="upload-file-path"] input')
    .fill(`DEFAULT/targets_modified/__TEMP__/${filename}`)
  await page.locator('[data-test="upload-file-submit-btn"]').click()

  // The second tab shouldn't have refreshed yet, so the file shouldn't be there
  await expect(pageTwo.getByRole('cell', { name: filename })).not.toBeVisible({
    timeout: 10000,
  })

  // Set the refresh interval on the second tab to 1s
  await toggleMenu(pageTwo.locator('[data-test=bucket-explorer-file]'))
  await pageTwo.locator('[data-test=bucket-explorer-file-options]').click()
  await pageTwo
    .locator('[role=dialog] [data-test=refresh-interval] input')
    .fill('1')
  await pageTwo.getByRole('button', { name: 'Save' }).click()

  // Second tab should auto refresh in 1s and then the file should be there
  await expect(pageTwo.getByRole('cell', { name: filename })).toBeVisible()

  // Cleanup
  await page
    .locator(`tr:has-text("${filename}") [data-test="delete-file"]`)
    .click()
  await page.locator('[data-test="confirm-dialog-delete"]').click()
})
