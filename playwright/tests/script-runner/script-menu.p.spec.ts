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

import { test, expect } from './../fixture'
import { format } from 'date-fns'

test.use({
  toolPath: '/tools/scriptrunner',
  toolName: 'Script Runner',
})

test('show started scripts', async ({ page, utils }) => {
  // Have to fill on an editable area like the textarea
  await page
    .locator('textarea')
    .fill(`puts "now we wait"\nwait\nputs "now we're done"`)
  // NOTE: We can't check that there are no running scripts because
  // the tests run in parallel and there actually could be running scripts

  // Start the script
  await page.locator('[data-test=start-button]').click()
  await expect(page.locator('[data-test=state] input')).toHaveValue(
    /waiting \d+s/,
    {
      timeout: 20000,
    },
  )
  // Get the name of the running script
  let filename = await page.locator('[data-test=filename] input').inputValue()

  await page.locator('[data-test=script-runner-script]').click()
  await page.getByText('Execution Status').click()
  await utils.sleep(1000)
  await page.getByText('Running Scripts').click()
  await expect(
    page.locator('[data-test="running-scripts"] thead').getByText('Connect'),
  ).toBeVisible()
  // Each section has a Refresh button so click the first one
  await page.getByRole('button', { name: 'Refresh' }).first().click()
  await expect(page.locator('[data-test=running-scripts]')).toContainText(
    format(new Date(), 'yyyy_MM_dd'),
  )

  // Get out of the Running Scripts sheet
  await page.keyboard.press('Escape')
  await page.locator('[data-test=go-button]').click()
  await expect(page.locator('[data-test=state] input')).toHaveValue('completed')
  await page.locator('[data-test=script-runner-script]').click()
  await page.getByText('Execution Status').click()
  await utils.sleep(1000)
  await page.getByText('Running Scripts').click()
  await expect(
    page.locator('[data-test="running-scripts"] thead').getByText('Connect'),
  ).toBeVisible()
  await page.locator('button:has-text("Refresh")').first().click()
  await expect(page.locator('[data-test=running-scripts]')).not.toContainText(
    filename,
  )
  await page.getByText('Completed Scripts').click()
  await expect(page.locator('[data-test=completed-scripts]')).toContainText(
    filename,
  )
})

test('sets environment variables', async ({ page, utils }) => {
  await page.locator('textarea').fill(`puts ENV.inspect`)
  await page.locator('[data-test=script-runner-script]').click()
  await page.locator('text=Global Environment').click()
  await page.locator('[data-test=env-key] input').fill('KEY')
  await page.locator('[data-test=env-value] input').fill('VALUE')
  await page.locator('[data-test=add-env]').click()
  await page.locator('[data-test=env-key] input').fill('USER')
  await page.locator('[data-test=env-value] input').fill('RYAN')
  await page.locator('[data-test=add-env]').click()
  await page.locator('.v-dialog').press('Escape')

  await page.locator('[data-test="env-button"]').click()
  await page.locator('[data-test="new-metadata-icon"]').click()
  await page.locator('[data-test="key-0"] input').fill('USER')
  await page.locator('[data-test="value-0"] input').fill('JASON')
  await page.locator('[data-test="environment-dialog-save"]').click()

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
  await expect(page.locator('[data-test=output-messages]')).toContainText(
    '"KEY" => "VALUE"',
  )
  await expect(page.locator('[data-test=output-messages]')).toContainText(
    '"USER" => "JASON"', // JASON not RYAN because it was overridden locally
  )
  await page.locator('[data-test=clear-log]').click()
  await page.locator('button:has-text("Clear")').click()

  // Clear the local override
  await page.locator('[data-test="env-button"]').click()
  await page.locator('[data-test="remove-env-icon-0"]').click()
  await page.locator('[data-test="environment-dialog-save"]').click()

  // Re-run and verify the global is output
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
  await expect(page.locator('[data-test=output-messages]')).toContainText(
    '"KEY" => "VALUE"',
  )
  await expect(page.locator('[data-test=output-messages]')).toContainText(
    '"USER" => "RYAN"',
  )

  // Clear the globals
  await page.locator('[data-test=script-runner-script]').click()
  await page.locator('text=Global Environment').click()
  await page
    .getByRole('row', { name: 'KEY VALUE' })
    .locator('[data-test="item-delete"]')
    .click()
  await page.locator('[data-test="confirm-dialog-delete"]').click()
  await page
    .getByRole('row', { name: 'USER RYAN' })
    .locator('[data-test="item-delete"]')
    .click()
  await page.locator('[data-test="confirm-dialog-delete"]').click()
})

test('shows when a script fails to start', async ({ page, utils }) => {
  await page.locator('textarea').fill(`puts "never runs"`)
  // PATH is reserved, so the run request is rejected with a 400
  await page.locator('[data-test="env-button"]').click()
  await page.locator('[data-test="new-metadata-icon"]').click()
  await page.locator('[data-test="key-0"] input').fill('PATH')
  await page.locator('[data-test="value-0"] input').fill('x')
  await page.locator('[data-test="environment-dialog-save"]').click()

  await page.locator('[data-test=start-button]').click()
  await expect(page.locator('[data-test=state] input')).toHaveValue(
    'start failed',
    {
      timeout: 5000,
    },
  )
  await expect(page.locator('[data-test=state]')).toHaveClass(
    /script-state-red/,
  )
  await expect(page.locator('[data-test=start-button]')).toBeEnabled()
  await expect(page.locator('[data-test=output-messages]')).not.toContainText(
    'never runs',
  )
})

test('show overrides', async ({ page, utils }) => {
  await page.locator('textarea').fill(`
set_tlm("INST HEALTH_STATUS COLLECTS = 5")
override_tlm("INST HEALTH_STATUS COLLECTS = 10")
override_tlm("INST", "HEALTH_STATUS", "DURATION", "10", type: :CONVERTED)`)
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
  // Run twice to view the overrides in the output messages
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
  await expect(page.locator('[data-test=output-messages]')).toContainText(
    'The following overrides were present',
  )
  await expect(page.locator('[data-test=output-messages]')).toContainText(
    'INST HEALTH_STATUS COLLECTS = 10, type: :RAW',
  )
  await expect(page.locator('[data-test=output-messages]')).toContainText(
    'INST HEALTH_STATUS COLLECTS = 10, type: :CONVERTED',
  )
  await expect(page.locator('[data-test=output-messages]')).toContainText(
    'INST HEALTH_STATUS COLLECTS = 10, type: :FORMATTED',
  )
  await expect(page.locator('[data-test=output-messages]')).toContainText(
    'INST HEALTH_STATUS DURATION = 10, type: :CONVERTED',
  )

  await page.locator('[data-test=script-runner-script]').click()
  await page.locator('[data-test="script-runner-script-overrides"]').click()
  await expect(page.locator('.v-dialog >> tbody > tr')).toHaveCount(4)
  await expect(page.locator('.v-dialog >> tbody')).toContainText(
    'INSTHEALTH_STATUSCOLLECTSRAW10',
  )
  await expect(page.locator('.v-dialog >> tbody')).toContainText(
    'INSTHEALTH_STATUSCOLLECTSCONVERTED10',
  )
  await expect(page.locator('.v-dialog >> tbody')).toContainText(
    'INSTHEALTH_STATUSCOLLECTSFORMATTED10',
  )
  await expect(page.locator('.v-dialog >> tbody')).toContainText(
    'INSTHEALTH_STATUSDURATIONCONVERTED10',
  )
  const firstRow = page.locator('.v-dialog >> tbody > tr').nth(0)
  const deletedText = (await firstRow.textContent()) ?? ''
  await firstRow.getByRole('button').click()
  // check that the text from the deleted row is gone, not just that the count dropped
  await expect(page.locator('.v-dialog >> tbody')).not.toContainText(
    deletedText,
  )
  await expect(page.locator('.v-dialog >> tbody > tr')).toHaveCount(3)
  // Clear all overrides
  await page.locator('[data-test="overrides-dialog-clear-all"]').click()
  await expect(
    page.getByRole('cell', { name: 'No data available' }),
  ).toBeVisible()
  await page.locator('[data-test=overrides-dialog-ok]').click()
  await expect(page.locator('.v-dialog')).not.toBeVisible()
})

test('syntax check', async ({ page, utils }) => {
  await page.locator('textarea').fill('puts "TEST"')
  await page.locator('[data-test=script-runner-script]').click()
  await page.locator('text=Syntax Check').click()
  await expect(page.locator('.v-dialog')).toContainText('Syntax OK')
  await page.locator('.v-dialog >> button').click()

  await page.locator('textarea').fill(`puts "MORE"\nif true\nputs "TRUE"`)
  await page.locator('[data-test=script-runner-script]').click()
  await page.locator('text=Syntax Check').click()
  await expect(page.locator('.v-dialog')).toContainText('syntax error')
  await page.locator('.v-dialog >> button').click()
})

test('mnemonic check', async ({ page, utils }) => {
  await page.locator('textarea').fill(`cmd("INST ABORT")`)
  await page.locator('[data-test=script-runner-script]').click()
  await page.locator('text=Mnemonic Check').click()
  await expect(page.locator('.v-dialog')).toContainText(
    'Everything looks good!',
  )
  await page.locator('button:has-text("Ok")').click()
  await page.locator('[data-test=script-runner-file]').click()
  await page.locator('text=New File').click()
  await page.locator('button:has-text("Continue")').click()

  await page
    .locator('textarea')
    .fill(`cmd("BLAH ABORT")\ncmd("INST ABORT with ANGER")`)
  await page.locator('[data-test=script-runner-script]').click()
  await page.locator('text=Mnemonic Check').click()
  await expect(page.locator('.v-dialog')).toContainText(
    'Target "BLAH" does not exist',
  )
  await expect(page.locator('.v-dialog')).toContainText(
    'Command "INST ABORT" param "ANGER" does not exist',
  )
  await page.locator('button:has-text("Ok")').click()
})

test('view instrumented script', async ({ page, utils }) => {
  await page.locator('textarea').fill('puts "HI"')
  await page.locator('[data-test=script-runner-script]').click()
  await page.locator('text=Instrumented Script').click()
  await expect(page.locator('.v-dialog')).toContainText('binding')
  await page.locator('button:has-text("Ok")').click()
})

test('loads the script contents when connecting to a running script', async ({
  page,
  utils,
  context,
}) => {
  // Park the script in 'waiting' so it stays connectable. The state it
  // republishes about once a second is what drives the attach path under test.
  await page
    .locator('textarea')
    .fill(`puts "CONNECT_MARKER"\nwait\nputs "done"`)
  await page.locator('[data-test=start-button]').click()
  await expect(page.locator('[data-test=state] input')).toHaveValue(
    /waiting \d+s/,
    { timeout: 20000 },
  )
  const filename = await page.locator('[data-test=filename] input').inputValue()

  // Attach from a second page: it has never loaded this file, so connecting has
  // to fetch the contents. That is the case where processLine caches an empty
  // placeholder (so it doesn't slam the API) while the fetch is in flight.
  const attachPage = await context.newPage()
  // Go to a non-existent script first to prevent reloading the script cache.
  // Script ids count up for the life of the stack, so use one far past any a
  // test run reaches (a small one like 999 exists after enough runs).
  const missingId = 999999999
  await attachPage.goto(`/tools/scriptrunner/${missingId}`)
  await expect(attachPage.locator('.v-app-bar')).toContainText(
    'Script Runner',
    {
      timeout: 20000,
    },
  )
  const toast = attachPage.locator('[data-test=toast]', {
    hasText: `Running Script ${missingId} not found`,
  })
  await expect(toast).toBeVisible()
  await toast.locator('button:has-text("Dismiss")').click()
  // This automatically brings up the Running Scripts sheet, so we can connect to the running script
  await attachPage.getByText('Running Scripts').click()
  // Wait for the search results, or the first Connect button can belong to
  // another script listed before the search
  const searched = attachPage.waitForResponse((response) => {
    const url = new URL(response.url())
    return (
      url.pathname === '/script-api/running-script' &&
      url.searchParams.get('search') === filename
    )
  })
  await attachPage.locator('[data-test=running-search] input').fill(filename)
  await searched
  await attachPage
    .locator('[data-test=running-scripts] tbody tr')
    .filter({ hasText: filename })
    .getByRole('button', { name: 'Connect' })
    .click()
  await expect(attachPage.locator('[data-test=filename] input')).toHaveValue(
    filename,
  )

  // The point of the test: the editor shows the running script, not an empty
  // buffer.
  await expect(attachPage.locator('.ace_content')).toContainText(
    'CONNECT_MARKER',
    { timeout: 25000 },
  )
  await attachPage.close()

  // Don't leave the script running for the rest of the suite
  await page.locator('[data-test=go-button]').click()
  await expect(page.locator('[data-test=state] input')).toHaveValue('completed')
})

test('keeps each running script on its own row when the list refreshes', async ({
  page,
  utils,
}) => {
  // The list comes from the server in whatever order it likes, and refreshes
  // every 5 seconds. Each row must stay with its script, or a click landing
  // during a refresh hits another script's Connect or Stop button.
  let ids = ['101', '102']
  await page.route(
    (url) => url.pathname === '/script-api/running-script',
    async (route) => {
      const items = ids.map((id) => ({
        name: id,
        filename: `INST/procedures/row_${id}.rb`,
        username: 'operator',
        user_full_name: 'Operator',
        start_time: new Date().toISOString(),
      }))
      await route.fulfill({ json: { items, total: items.length } })
    },
  )
  await page.locator('[data-test=script-runner-script]').click()
  await page.getByText('Execution Status').click()
  await page.getByRole('tab', { name: 'Running Scripts' }).click()
  const rows = page.locator('[data-test=running-scripts] tbody tr')
  await expect(rows.first()).toContainText('row_101')
  const row101 = await rows.first().elementHandle()

  // The next refresh lists the same scripts in the other order
  ids = ['102', '101']
  await page.getByRole('button', { name: 'Refresh' }).first().click()
  await expect(rows.first()).toContainText('row_102')
  expect(await row101?.textContent()).toContain('row_101')
})

// Remaining menu items tested in other cosmos-script-runner tests
