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
import type { Utilities } from '../../utilities'
import { toggleMenu } from '../../utilities'

test.use({
  toolPath: '/tools/scriptrunner',
  toolName: 'Script Runner',
})

const EDITING = 'is editing this script'

function lockButton(page: Page) {
  return page.locator('[data-test=lock-button]')
}

// Drops the lock changes the server pushes to page (lock and unlock messages
// on AllScriptsChannel), like a page whose websocket missed them. Call before
// page loads Script Runner.
async function missLockChanges(page: Page) {
  await page.routeWebSocket(/\/script-api\/cable/, (ws) => {
    const server = ws.connectToServer()
    server.onMessage((message) => {
      let type
      try {
        type = JSON.parse(message.toString()).message?.type
      } catch {
        // Not JSON, so not a lock change
      }
      if (type === 'lock' || type === 'unlock') {
        return
      }
      ws.send(message)
    })
  })
}

// The toast saying who is editing the script. The lock button's tooltip and
// the Force Unlock dialog say it too.
function editingToast(page: Page) {
  return page.getByRole('status').getByText(EDITING)
}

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
  // The lock state is set with the contents, so once the lock button shows
  // it, the "is editing" toast has its answer too
  await expect(lockButton(page)).toHaveAttribute(
    'data-lock-state',
    /^(none|mine|other)$/,
  )
}

// Starts a new script, which releases the lock on the saved script that was
// open
async function closeSavedScript(page: Page, file: string) {
  const released = scriptResponse(page, `${file}/unlock`, 'POST')
  await toggleMenu(page.locator('[data-test=script-runner-file]'))
  await page.locator('text=New File').click()
  await released
}

// Saves contents as a new script named file, then starts a new script so
// this page doesn't hold its lock
async function createScript(
  page: Page,
  utils: Utilities,
  file: string,
  contents: string,
) {
  await page.locator('textarea').fill(contents)
  await toggleMenu(page.locator('[data-test=script-runner-file]'))
  await page.locator('text=Save File').click()
  await expect(page.locator('text=File Save As')).toBeVisible()
  await page.locator('[data-test=file-open-save-filename] input').fill(file)
  const saved = utils.saveComplete(file)
  await page.locator('[data-test=file-open-save-submit-btn]').click()
  await saved
  await closeSavedScript(page, file)
}

// Edits the script open on page and saves it, then closes it, which
// releases its lock
async function saveAndClose(
  page: Page,
  utils: Utilities,
  file: string,
  edit: string,
) {
  const locked = scriptResponse(page, `${file}/lock`, 'POST')
  await page.locator('textarea').fill(edit)
  expect((await locked).status()).toBe(200)
  const saved = utils.saveComplete(file)
  await utils.ctrlS()
  expect((await saved).status()).toBe(200)
  await closeSavedScript(page, file)
}

function saveKeys(page: Page) {
  return page
    .locator('textarea')
    .press(process.platform === 'darwin' ? 'Meta+S' : 'Control+S')
}

function scriptState(page: Page) {
  return page.locator('[data-test=state] input')
}

async function deleteScript(page: Page, file: string) {
  await toggleMenu(page.locator('[data-test=script-runner-file]'))
  await page.locator('text=Delete File').click()
  await expect(page.locator('text=Permanently delete file')).toBeVisible()
  const deleted = scriptResponse(page, `${file}/delete`, 'POST')
  await page.locator('button:has-text("Delete")').click()
  expect((await deleted).status()).toBe(200)
}

test('locks a script when it is edited, not when it is opened', async ({
  page,
  utils,
  context,
}) => {
  // Each run gets its own script, so no other worker or retry holds its lock
  const file = `INST/procedures/lock_test_${Date.now()}.rb`
  const contents = 'puts "lock test"'
  // Saving takes the lock, and starting a new script releases it
  await createScript(page, utils, file, contents)

  // Two people open the script and neither locks out the other
  const other = await context.newPage()
  await openByUrl(page, file, contents)
  await openByUrl(other, file, contents)
  await expect(editingToast(page)).not.toBeVisible()
  await expect(editingToast(other)).not.toBeVisible()

  // Editing takes the lock
  const lock = scriptResponse(page, `${file}/lock`, 'POST')
  await page.locator('textarea').fill('# edited by the first page\n')
  expect((await lock).status()).toBe(200)

  // The other page opened the script before the lock was taken. The server
  // tells it, so it shows the lock without reloading.
  await expect(editingToast(other)).toBeVisible()
  await expect(lockButton(other)).toHaveAttribute('data-lock-state', 'other')
  await expect(other.locator('[data-test=start-button]')).toBeDisabled()

  // Reopening the script from its URL shows the lock too
  await openByUrl(other, file, contents)
  await expect(editingToast(other)).toBeVisible()
  await expect(other.locator('[data-test=start-button]')).toBeDisabled()
  // and the script can't be deleted out from under the page editing it
  await toggleMenu(other.locator('[data-test=script-runner-file]'))
  await expect(
    other.locator('[data-test=script-runner-file-delete-file]'),
  ).toHaveClass(/v-list-item--disabled/)
  await other.keyboard.press('Escape')

  // Closing the script releases the lock
  const unlocked = scriptResponse(page, `${file}/unlock`, 'POST')
  await toggleMenu(page.locator('[data-test=script-runner-file]'))
  await page.locator('text=New File').click()
  await page.locator('button:has-text("Continue")').click()
  await unlocked
  // The other page is told
  await expect(lockButton(other)).toHaveAttribute('data-lock-state', 'none')
  await expect(editingToast(other)).not.toBeVisible()
  await openByUrl(other, file, contents)
  await expect(editingToast(other)).not.toBeVisible()
  await expect(other.locator('[data-test=start-button]')).toBeEnabled()

  await deleteScript(other, file)
  await other.close()
})

test('runs the saved script, not an old copy opened before it was saved', async ({
  page,
  utils,
  context,
}) => {
  const file = `INST/procedures/lock_run_${Date.now()}.rb`
  await createScript(page, utils, file, 'puts "version 1"')
  const other = await context.newPage()
  await openByUrl(other, file, 'version 1')
  await openByUrl(page, file, 'version 1')

  // Someone saves a new version while the other page still shows the old one
  await saveAndClose(page, utils, file, 'puts "version 2"\n')

  // Starting takes the lock and finds the new version. The other page runs
  // that instead of saving its old copy over it.
  await other.locator('[data-test=start-button]').click()
  await expect(other.locator('[data-test=state] input')).toHaveValue(
    'completed',
    { timeout: 20000 },
  )
  await expect(other.locator('.ace_content')).toContainText('version 2')
  await openByUrl(page, file, 'version 2')

  await deleteScript(page, file)
  await other.close()
})

test('asks before editing a script saved since it was opened', async ({
  page,
  utils,
  context,
}) => {
  const file = `INST/procedures/lock_edit_${Date.now()}.rb`
  await createScript(page, utils, file, 'puts "version 1"')
  const other = await context.newPage()
  await openByUrl(other, file, 'version 1')
  await openByUrl(page, file, 'version 1')
  await saveAndClose(page, utils, file, 'puts "version 2"\n')

  // Editing the old copy takes the lock, and the other page asks whether to
  // keep its changes or reload the saved version
  await other.locator('textarea').fill('puts "old copy edit"\n')
  await expect(other.getByText('after you opened it')).toBeVisible()
  await other.locator('button:has-text("Reload")').click()
  await expect(other.locator('.ace_content')).toContainText('version 2')
  await expect(other.locator('.ace_content')).not.toContainText('old copy edit')

  await deleteScript(other, file)
  await other.close()
})

test('keeps the open script when Save As targets a script someone is editing', async ({
  page,
  utils,
  context,
}) => {
  const file = `INST/procedures/lock_save_as_${Date.now()}.rb`
  await createScript(page, utils, file, 'puts "theirs"')
  await openByUrl(page, file, 'theirs')
  const locked = scriptResponse(page, `${file}/lock`, 'POST')
  await page.locator('textarea').fill('# editing\n')
  expect((await locked).status()).toBe(200)

  // Opening the script shows it's locked. A new script isn't, and can be
  // edited.
  const other = await context.newPage()
  await openByUrl(other, file, 'theirs')
  await expect(editingToast(other)).toBeVisible()
  await toggleMenu(other.locator('[data-test=script-runner-file]'))
  await other.locator('text=New File').click()
  await expect(editingToast(other)).not.toBeVisible()
  await other.locator('textarea').fill('puts "mine"')
  await expect(other.locator('.ace_content')).toContainText('mine')
  await expect(other.locator('[data-test=start-button]')).toBeEnabled()

  // Saving the new script over the locked one fails and leaves it open
  await toggleMenu(other.locator('[data-test=script-runner-file]'))
  await other.locator('text=Save File').click()
  await expect(other.locator('text=File Save As')).toBeVisible()
  await other.locator('[data-test=file-open-save-filename] input').fill(file)
  await other.locator('[data-test=file-open-save-submit-btn]').click()
  await other.locator('button:has-text("Overwrite")').click()
  await expect(other.getByText(`is editing ${file}`)).toBeVisible()
  await expect(editingToast(other)).not.toBeVisible()
  expect(other.url()).not.toContain('lock_save_as_')
  await other.locator('textarea').fill('# still editable\n')
  await expect(other.locator('.ace_content')).toContainText('still editable')

  await deleteScript(page, file)
  await other.close()
})

test('keeps a temp script when Save As fails', async ({ page, utils }) => {
  const file = `INST/procedures/lock_save_as_fail_${Date.now()}.rb`
  // Running a new script saves it as a temp file
  await page.locator('textarea').fill('puts "temp"')
  await page.locator('[data-test=start-button]').click()
  await expect(scriptState(page)).toHaveValue('completed', { timeout: 20000 })
  const filename = page.locator('[data-test=filename] [role=combobox]')
  await expect(filename).toHaveValue(/__TEMP__/)
  const temp = await filename.inputValue()

  const deletes: string[] = []
  page.on('request', (request) => {
    if (new URL(request.url()).pathname.endsWith('/delete')) {
      deletes.push(request.url())
    }
  })
  const destination = (url: URL) =>
    url.pathname === `/script-api/scripts/${file}`
  await page.route(destination, async (route) => {
    if (route.request().method() === 'POST') {
      await route.fulfill({
        status: 403,
        contentType: 'application/json',
        body: JSON.stringify({ status: 'error', message: 'Save refused' }),
      })
    } else {
      await route.continue()
    }
  })
  const saveAs = async () => {
    await toggleMenu(page.locator('[data-test=script-runner-file]'))
    await page.locator('text=Save As...').click()
    await expect(
      page.locator('[data-test=file-open-save-submit-btn]'),
    ).toBeEnabled()
    await page.locator('[data-test=file-open-save-filename] input').fill(file)
    await page.locator('[data-test=file-open-save-submit-btn]').click()
  }

  // The failed save leaves the temp script open and its file in place
  await saveAs()
  await expect(page.getByText('Save refused')).toBeVisible()
  await expect(filename).toHaveValue(temp)
  expect(deletes).toEqual([])

  // Trying again saves it and deletes the temp file
  await page.unroute(destination)
  const deleted = page.waitForRequest(
    (request) =>
      new URL(request.url()).pathname === `/script-api/scripts/${temp}/delete`,
  )
  const saved = utils.saveComplete(file)
  await saveAs()
  expect((await saved).status()).toBe(200)
  await deleted
  await expect(filename).toHaveValue(file)

  await deleteScript(page, file)
})

test('runs a new script without crypto.randomUUID', async ({ page, utils }) => {
  // crypto.randomUUID only exists over HTTPS or localhost, and COSMOS is
  // often reached over plain HTTP by hostname. Script Runner makes its lock
  // id and the temp file name of a new script without it.
  test.skip(
    process.env.ENTERPRISE === '1',
    'Enterprise login (keycloak-js) needs crypto.randomUUID itself',
  )
  await page.addInitScript(() => {
    try {
      delete (Crypto.prototype as { randomUUID?: unknown }).randomUUID
    } catch {
      // Keep the page loading if the browser won't allow it
    }
  })
  // The utils fixture opened Script Runner, so reload it without randomUUID
  await page.reload({ waitUntil: 'domcontentloaded' })
  expect(await page.evaluate(() => typeof crypto.randomUUID)).toBe('undefined')
  await page.locator('textarea').fill('puts "no randomUUID"')
  await page.locator('[data-test=start-button]').click()
  await expect(scriptState(page)).toHaveValue('completed', { timeout: 20000 })
  await expect(
    page.locator('[data-test=filename] [role=combobox]'),
  ).toHaveValue(/__TEMP__/)
})

test('explains a start blocked by someone editing the script', async ({
  page,
  utils,
  context,
}) => {
  const file = `INST/procedures/lock_start_${Date.now()}.rb`
  await createScript(page, utils, file, 'puts "version 1"')
  const other = await context.newPage()
  // Missed being told about the lock, so it only finds out when it starts
  await missLockChanges(other)
  await openByUrl(other, file, 'version 1')
  await openByUrl(page, file, 'version 1')

  // Someone edits and saves the script, and keeps it open
  const locked = scriptResponse(page, `${file}/lock`, 'POST')
  await page.locator('textarea').fill('puts "version 2"\n')
  expect((await locked).status()).toBe(200)
  const saved = utils.saveComplete(file)
  await utils.ctrlS()
  expect((await saved).status()).toBe(200)

  // Starting the old copy finds the lock. Nothing ran or failed: the page
  // shows who is editing and what they saved, read-only.
  const conflict = scriptResponse(other, `${file}/lock`, 'POST')
  await other.locator('[data-test=start-button]').click()
  expect((await conflict).status()).toBe(409)
  await expect(editingToast(other)).toBeVisible()
  await expect(other.locator('.ace_content')).toContainText('version 2')
  await expect(other.locator('[data-test=state] input')).toHaveValue('')
  await expect(other.locator('[data-test=start-button]')).toBeDisabled()

  // Deciding not to force the unlock still says why Start is disabled
  await other.locator('[data-test=unlock-button]').click()
  await other.locator('button:has-text("Cancel")').click()
  // The dialog also says "is editing this script", so wait for it to go
  await expect(
    other.getByText('Are you sure you want to unlock'),
  ).not.toBeVisible()
  await expect(editingToast(other)).toBeVisible()
  await expect(other.locator('[data-test=state] input')).toHaveValue('')

  await deleteScript(page, file)
  await other.close()
})

test('shows and changes who holds the lock with the lock button', async ({
  page,
  utils,
  context,
}) => {
  const file = `INST/procedures/lock_button_${Date.now()}.rb`
  await createScript(page, utils, file, 'puts "lock button"')
  await openByUrl(page, file, 'lock button')
  // Opening doesn't lock it
  await expect(lockButton(page)).toHaveAttribute('data-lock-state', 'none')

  // Clicking takes the lock
  let lock = scriptResponse(page, `${file}/lock`, 'POST')
  await lockButton(page).click()
  expect((await lock).status()).toBe(200)
  await expect(lockButton(page)).toHaveAttribute('data-lock-state', 'mine')
  // The lock message shares a channel with script starts, and doesn't
  // blank the running script count in the navigation bar
  await expect(page.getByText(/Scripts: \d+/)).toBeVisible()

  // Someone opening it sees the lock
  const other = await context.newPage()
  await openByUrl(other, file, 'lock button')
  await expect(lockButton(other)).toHaveAttribute('data-lock-state', 'other')
  await expect(editingToast(other)).toBeVisible()
  // and can still dismiss the toast and take the lock later
  await other.locator('button:has-text("Dismiss")').click()
  await expect(editingToast(other)).not.toBeVisible()

  // Clicking our lock releases it
  const unlocked = scriptResponse(page, `${file}/unlock`, 'POST')
  await lockButton(page).click()
  expect((await unlocked).status()).toBe(200)
  await expect(lockButton(page)).toHaveAttribute('data-lock-state', 'none')

  // The other page is told the lock is free, and takes it without being
  // asked to force it
  await expect(lockButton(other)).toHaveAttribute('data-lock-state', 'none')
  lock = scriptResponse(other, `${file}/lock`, 'POST')
  await lockButton(other).click()
  expect((await lock).status()).toBe(200)
  await expect(lockButton(other)).toHaveAttribute('data-lock-state', 'mine')
  await expect(
    other.getByText('Are you sure you want to unlock'),
  ).not.toBeVisible()
  await expect(other.locator('[data-test=start-button]')).toBeEnabled()
  await other.locator('textarea').fill('# editable\n')
  await expect(other.locator('.ace_content')).toContainText('editable')

  // and the first page is told the other page took it
  await expect(lockButton(page)).toHaveAttribute('data-lock-state', 'other')
  await expect(editingToast(page)).toBeVisible()

  await deleteScript(other, file)
  await other.close()
})

test('forces the lock from its holder with the lock button', async ({
  page,
  utils,
  context,
}) => {
  const file = `INST/procedures/lock_force_${Date.now()}.rb`
  await createScript(page, utils, file, 'puts "force"')
  await openByUrl(page, file, 'force')
  await lockButton(page).click()
  await expect(lockButton(page)).toHaveAttribute('data-lock-state', 'mine')

  const other = await context.newPage()
  await openByUrl(other, file, 'force')
  await other.locator('button:has-text("Dismiss")').click()

  // Someone still holds it, so taking it asks to force it
  await lockButton(other).click()
  await other.locator('button:has-text("Force Unlock")').click()
  await expect(lockButton(other)).toHaveAttribute('data-lock-state', 'mine')

  // The first page is told its lock was taken, so only one page shows it
  // holds the lock, and its editor is read-only
  await expect(lockButton(page)).toHaveAttribute('data-lock-state', 'other')
  await expect(editingToast(page)).toBeVisible()
  await expect(page.locator('[data-test=start-button]')).toBeDisabled()

  await deleteScript(other, file)
  await other.close()
})

test('checks its lock on reload after missing that it was forced', async ({
  page,
  utils,
  context,
}) => {
  const file = `INST/procedures/lock_missed_${Date.now()}.rb`
  await createScript(page, utils, file, 'puts "missed"')
  await missLockChanges(page)
  await openByUrl(page, file, 'missed')
  await lockButton(page).click()
  await expect(lockButton(page)).toHaveAttribute('data-lock-state', 'mine')

  const other = await context.newPage()
  await openByUrl(other, file, 'missed')
  await lockButton(other).click()
  await other.locator('button:has-text("Force Unlock")').click()
  await expect(lockButton(other)).toHaveAttribute('data-lock-state', 'mine')

  // The first page wasn't told, so it still shows the lock as its own, until
  // reloading checks
  await expect(lockButton(page)).toHaveAttribute('data-lock-state', 'mine')
  const lock = scriptResponse(page, `${file}/lock`, 'POST')
  await page.locator('[aria-label="Reload File"]').click()
  expect((await lock).status()).toBe(409)
  await expect(lockButton(page)).toHaveAttribute('data-lock-state', 'other')
  await expect(editingToast(page)).toBeVisible()

  await deleteScript(other, file)
  await other.close()
})

test('runs what was saved after it missed losing its lock', async ({
  page,
  utils,
  context,
}) => {
  const file = `INST/procedures/lock_missed_run_${Date.now()}.rb`
  await createScript(page, utils, file, 'puts "version 1"')
  await missLockChanges(page)
  await openByUrl(page, file, 'version 1')
  await lockButton(page).click()
  await expect(lockButton(page)).toHaveAttribute('data-lock-state', 'mine')

  // Someone forces the lock, saves a new version and closes the script
  const other = await context.newPage()
  await openByUrl(other, file, 'version 1')
  await lockButton(other).click()
  await other.locator('button:has-text("Force Unlock")').click()
  await expect(lockButton(other)).toHaveAttribute('data-lock-state', 'mine')
  await other.locator('textarea').fill('puts "version 2"\n')
  const saved = scriptResponse(other, file, 'POST')
  await saveKeys(other)
  expect((await saved).status()).toBe(200)
  await closeSavedScript(other, file)

  // The first page wasn't told, so it still thinks it holds the lock. Start
  // finds the new version and runs it rather than saving its old copy over it.
  await expect(lockButton(page)).toHaveAttribute('data-lock-state', 'mine')
  await page.locator('[data-test=start-button]').click()
  await expect(scriptState(page)).toHaveValue('completed', { timeout: 20000 })
  await expect(page.locator('.ace_content')).toContainText('version 2')
  await openByUrl(other, file, 'version 2')

  await deleteScript(page, file)
  await other.close()
})

test('leaves a running script alone when its lock is forced', async ({
  page,
  utils,
  context,
}) => {
  const file = `INST/procedures/lock_forced_run_${Date.now()}.rb`
  await createScript(page, utils, file, 'wait(30)\nputs "done"')
  await openByUrl(page, file, 'wait(30)')
  await page.locator('[data-test=start-button]').click()
  await expect(scriptState(page)).toHaveValue(/running|waiting/, {
    timeout: 20000,
  })

  // Reloading the script mid-run would re-enable controls the run disabled,
  // so no request for it should go out until the run is stopped
  let stopping = false
  const reloads: string[] = []
  page.on('request', (request) => {
    if (
      !stopping &&
      request.method() === 'GET' &&
      new URL(request.url()).pathname === `/script-api/scripts/${file}`
    ) {
      reloads.push(request.url())
    }
  })

  const other = await context.newPage()
  await openByUrl(other, file, 'wait(30)')
  const conflict = scriptResponse(page, `${file}/lock`, 'POST')
  await lockButton(other).click()
  await other.locator('button:has-text("Force Unlock")').click()
  await expect(lockButton(other)).toHaveAttribute('data-lock-state', 'mine')

  // The running page is told, checks its lock and shows who has it now, but
  // keeps running the script as it was
  expect((await conflict).status()).toBe(409)
  await expect(editingToast(page)).toBeVisible()
  stopping = true
  await page.locator('[data-test=stop-button]').click()
  await expect(scriptState(page)).toHaveValue('stopped')
  expect(reloads).toEqual([])

  await deleteScript(other, file)
  await other.close()
})

test('asks before unlocking a script with unsaved changes', async ({
  page,
  utils,
}) => {
  const file = `INST/procedures/lock_unsaved_${Date.now()}.rb`
  await createScript(page, utils, file, 'puts "unsaved"')
  await openByUrl(page, file, 'unsaved')
  const lock = scriptResponse(page, `${file}/lock`, 'POST')
  await page.locator('textarea').fill('# unsaved edit\n')
  expect((await lock).status()).toBe(200)
  await expect(lockButton(page)).toHaveAttribute('data-lock-state', 'mine')

  await lockButton(page).click()
  await expect(
    page.getByText('You have unsaved changes. Unlocking'),
  ).toBeVisible()
  await page.locator('button:has-text("Cancel")').click()
  await expect(lockButton(page)).toHaveAttribute('data-lock-state', 'mine')

  const unlocked = scriptResponse(page, `${file}/unlock`, 'POST')
  await lockButton(page).click()
  await page.locator('button:has-text("Unlock")').click()
  await unlocked
  await expect(lockButton(page)).toHaveAttribute('data-lock-state', 'none')

  // The next edit locks it again
  const relocked = scriptResponse(page, `${file}/lock`, 'POST')
  await page.locator('textarea').press('End')
  await page.keyboard.type('x')
  expect((await relocked).status()).toBe(200)
  await expect(lockButton(page)).toHaveAttribute('data-lock-state', 'mine')

  await deleteScript(page, file)
})
