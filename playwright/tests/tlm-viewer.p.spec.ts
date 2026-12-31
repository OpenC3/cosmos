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
import { format, sub } from 'date-fns'
import { toggleMenu } from '../utilities'
import { dropdown } from '../locators'

test.use({
  toolPath: '/tools/tlmviewer',
  toolName: 'Telemetry Viewer',
})

test.beforeEach(({ page, utils }) => {
  // Throw exceptions on any pageerror events
  page.on('pageerror', (exception) => {
    throw exception
  })
})

async function showScreen(
  page,
  utils,
  target,
  screen,
  close = true,
  callback = async () => {},
) {
  await page.locator('[data-test="select-target"]').click()
  await page.getByRole('option', { name: target, exact: true }).click()
  await page.locator('[data-test="select-screen"]').click()
  // The list only renders the options near the ones in view, so filter it
  await page.locator('[data-test="select-screen"] [role=combobox]').fill(screen)
  await page.getByRole('option', { name: screen, exact: true }).click()
  // Navigating to a screen displays it automatically unless already selected
  // In that case we need to click the Show button
  try {
    await expect(
      page.locator(
        `[data-test=screen-toolbar]:has-text("${target} ${screen}")`,
      ),
    ).toBeVisible({ timeout: 3000 })
  } catch {
    await page.locator('[data-test="show-screen"]').click()
    await expect(
      page.locator(
        `[data-test=screen-toolbar]:has-text("${target} ${screen}")`,
      ),
    ).toBeVisible()
  }
  await callback()
  if (close) {
    await page.locator('[data-test=close-screen-icon]').click()
    await expect(
      page.locator(
        `[data-test=screen-toolbar]:has-text("${target} ${screen}")`,
      ),
    ).not.toBeVisible()
  }
}

async function deleteScreen(page, utils, target, screen) {
  await expect(
    page.locator(`[data-test=screen-toolbar]:has-text("${target} ${screen}")`),
  ).toBeVisible()
  await page.locator('[data-test=edit-screen-icon]').click()
  await page.locator('[data-test=delete-screen-icon]').click()
  await page.locator('button:has-text("Delete")').click()
  await page.locator('[data-test="select-screen"]').click()
  await expect(
    page.getByRole('option', { name: screen, exact: true }),
  ).not.toBeVisible()
}

test('changes targets', async ({ page, utils }) => {
  await page.locator('[data-test="select-target"]').click()
  await page.getByRole('option', { name: 'SYSTEM', exact: true }).click()
  await expect(page.locator('[data-test="select-screen"]')).toContainText(
    'STATUS',
  )
})

test('displays INST ADCS', async ({ page, utils }) => {
  await showScreen(page, utils, 'INST', 'ADCS')
})

test('displays INST ARRAY', async ({ page, utils }) => {
  await showScreen(page, utils, 'INST', 'ARRAY')
})

test('displays INST BLOCK', async ({ page, utils }) => {
  await showScreen(page, utils, 'INST', 'BLOCK')
})

test('displays INST COMMANDING', async ({ page, utils }) => {
  await showScreen(page, utils, 'INST', 'COMMANDING', true, async function () {
    // This is the expansion panel button
    await page.locator('#innerapp button').first().click()

    await dropdown(page, 'NORMAL').click()
    await page.getByRole('option', { name: 'NORMAL' }).click()
    // Wait for the select menu to fully close before clicking the buttons
    // beneath it, otherwise the closing overlay swallows the next click and the
    // command is never sent (so the hazardous dialog below never appears).
    await expect(page.getByRole('option', { name: 'NORMAL' })).toHaveCount(0)
    await page.getByRole('button', { name: 'Start Collect' }).click()
    // Send clear command which is hazardous
    await page.getByRole('button', { name: 'Send' }).click()
    await expect(
      page.getByText('Warning: Command is Hazardous. Send?'),
    ).toBeVisible()
    await page.getByRole('dialog').getByRole('button', { name: 'Send' }).click()

    await dropdown(page, 'collect.rb').click()
    await page.getByText('checks.rb').click()
    const page1Promise = page.waitForEvent('popup')
    await page.getByRole('button', { name: 'Run Script' }).click()
    const page1 = await page1Promise
    await expect(page1.locator('[data-test=state] input')).toHaveValue(
      'error',
      {
        timeout: 30000,
      },
    )
    await page1.locator('[data-test="stop-button"]').click()
    await page1.close()
  })
})

// The BUTTON widget runs author-supplied JavaScript inside an opaque-origin
// sandbox iframe (openc3-vue-common/src/util/buttonScriptSandbox.js) instead of
// eval()ing it in the main window, so a screen author can't read
// localStorage.openc3Token. The next two tests pin the invariants that
// isolation rests on. Both need the sandbox to still be alive while they
// assert, so they park it on the hazardous-command confirmation dialog, which
// waits on the operator indefinitely.
async function pauseButtonScriptOnHazardous(page) {
  // Collapse the target/screen selector panel so it stops covering the screen
  await page.locator('#innerapp button').first().click()
  // GROUP defaults to 'Clear' (INST/screens/commanding.txt), so Send issues the
  // hazardous INST CLEAR and the sandbox blocks awaiting confirmation.
  await page.getByRole('button', { name: 'Send' }).click()
  await expect(
    page.getByText('Warning: Command is Hazardous. Send?'),
  ).toBeVisible()
}

test('runs BUTTON scripts in an opaque-origin sandbox', async ({
  page,
  utils,
}) => {
  await showScreen(page, utils, 'INST', 'COMMANDING', true, async function () {
    await pauseButtonScriptOnHazardous(page)
    const sandbox = page.locator('iframe[src="/sandbox.html"]')
    await expect(sandbox).toHaveCount(1)
    // 'allow-scripts' WITHOUT 'allow-same-origin' is what gives the frame its
    // unique opaque origin. Granting allow-same-origin would hand the session
    // token back to author JavaScript, so assert the whole attribute value
    // rather than a substring.
    await expect(sandbox).toHaveAttribute('sandbox', 'allow-scripts')
    await page
      .getByRole('dialog')
      .getByRole('button', { name: 'Cancel' })
      .click()
  })
})

test('ignores forged sandbox bridge messages', async ({ page, utils }) => {
  let dialogCount = 0
  page.on('dialog', async (dialog) => {
    dialogCount += 1
    await dialog.dismiss()
  })
  await showScreen(page, utils, 'INST', 'COMMANDING', true, async function () {
    await pauseButtonScriptOnHazardous(page)
    // Exactly the shape the real sandbox posts, but sent from the top window:
    // it carries a real event.origin and event.source === window, so both of
    // the bridge's guards must reject it. If either regressed, these would run
    // screen.open() and alert() with the parent's privileges.
    await page.evaluate(() => {
      window.postMessage(
        {
          type: 'call',
          id: 'forged-screen',
          target: 'screen',
          method: 'open',
          args: ['INST', 'HS'],
        },
        '*',
      )
      window.postMessage(
        { type: 'call', id: 'forged-alert', target: 'alert', args: ['forged'] },
        '*',
      )
    })
    // Cancelling resolves the paused run, so the sandbox finishes and the
    // parent tears the iframe down. A window delivers messages
    // FIFO, so the bridge has provably already handled (and rejected) them by
    // the time the iframe leaves the DOM.
    await page
      .getByRole('dialog')
      .getByRole('button', { name: 'Cancel' })
      .click()
    await expect(page.locator('iframe[src="/sandbox.html"]')).toHaveCount(0)
    await expect(
      page.locator('[data-test=screen-toolbar]:has-text("INST HS")'),
    ).toHaveCount(0)
    expect(dialogCount).toBe(0)
  })
})

test('displays INST GRAPHS', async ({ page, utils }) => {
  await showScreen(page, utils, 'INST', 'GRAPHS')
})

test('displays INST GROUND', async ({ page, utils }) => {
  await showScreen(page, utils, 'INST', 'GROUND')
})

test('displays INST HS', async ({ page, utils }) => {
  await showScreen(page, utils, 'INST', 'HS', true, async function () {
    await expect(page.locator('text=Health and Status')).toBeVisible()
    await page.locator('[data-test=minimize-screen-icon]').click()
    await expect(page.locator('text=Health and Status')).not.toBeVisible()
    await page.locator('[data-test=maximize-screen-icon]').click()
    await expect(page.locator('text=Health and Status')).toBeVisible()
  })
})

test('displays INST IMAGE', async ({ page, utils }) => {
  await showScreen(page, utils, 'INST', 'IMAGE')
})

test('displays INST LATEST', async ({ page, utils }) => {
  await showScreen(page, utils, 'INST', 'LATEST')
})

test('displays INST LAUNCHER', async ({ page, utils }) => {
  await page.locator('[data-test="select-target"]').click()
  await page.getByRole('option', { name: 'INST', exact: true }).click()
  await page
    .locator('[data-test="select-screen"] [role=combobox]')
    .fill('LAUNCHER')
  await page.getByRole('option', { name: 'LAUNCHER', exact: true }).click()
  await expect(
    page.locator('[data-test=screen-toolbar]:has-text("INST LAUNCHER")'),
  ).toBeVisible()
  await page.getByRole('button', { name: 'HS', exact: true }).click()
  await expect(
    page.locator('[data-test=screen-toolbar]:has-text("INST HS")'),
  ).toBeVisible()
  await page.getByRole('button', { name: 'CMD', exact: true }).click()
  await expect(
    page.locator('[data-test=screen-toolbar]:has-text("INST COMMANDING")'),
  ).toBeVisible()
  await page.getByRole('button', { name: 'GROUND', exact: true }).click()
  await expect(
    page.locator('[data-test=screen-toolbar]:has-text("INST GROUND")'),
  ).toBeVisible()
  await page.getByRole('button', { name: 'Close HS & CMD' }).click()
  await expect(
    page.locator('[data-test=screen-toolbar]:has-text("INST HS")'),
  ).not.toBeVisible()
  await expect(
    page.locator('[data-test=screen-toolbar]:has-text("INST COMMANDING")'),
  ).not.toBeVisible()
  await expect(
    page.locator('[data-test=screen-toolbar]:has-text("INST GROUND")'),
  ).toBeVisible()
  await page.getByRole('button', { name: 'Close All' }).click()
  await expect(
    page.locator('[data-test=screen-toolbar]:has-text("INST GROUND")'),
  ).not.toBeVisible()
  await expect(
    page.locator('[data-test=screen-toolbar]:has-text("INST LAUNCHER")'),
  ).not.toBeVisible()
})

test('displays INST LIMITS', async ({ page, utils }) => {
  await showScreen(page, utils, 'INST', 'LIMITS', true, async function () {
    // The second limits bar is LIMITSBAR INST LATEST TEMP1. Its limits come
    // from get_item, which renders 'undefined' in the tooltip if it fails.
    await page.locator('.limitsbar').nth(1).hover()
    await expect(page.getByRole('tooltip')).toHaveText(
      'RL/-80 YL/-70 YH/60 RH/80 GL/-20 GH/20',
    )
  })
})

test('displays INST MEMDUMP', async ({ page, utils }) => {
  await showScreen(page, utils, 'INST', 'MEMDUMP', true, async function () {
    const value = (item: string) =>
      page
        .locator(`[data-test="label"]:text-is("${item}:")`)
        .locator('..')
        .locator('[data-test="value"] input')
    // Dump with the screen defaults of OFFSET 0 and SIZE 256
    await page.getByRole('button', { name: 'Dump Memory' }).click()
    await expect(value('SIZE')).toHaveValue(/^256/)
    // The ground calculated CRC should match the CRC sent by the target
    await expect(value('CRC')).toHaveValue(/^0x[0-9A-F]{8}$/)
    const crc = await value('CRC').inputValue()
    await expect(value('CALC_CRC')).toHaveValue(crc)
  })
})

test('displays INST OTHER', async ({ page, utils }) => {
  await showScreen(page, utils, 'INST', 'OTHER')
})

test('displays INST PARAMS', async ({ page, utils }) => {
  await showScreen(page, utils, 'INST', 'PARAMS')
})

test('displays INST ROLLUP', async ({ page, utils }) => {
  await showScreen(page, utils, 'INST', 'ROLLUP')
})

test('displays INST SIMPLE', async ({ page, utils }) => {
  const text = 'TEST' + Math.floor(Math.random() * 10000)
  await showScreen(page, utils, 'INST', 'SIMPLE', true, async function () {
    await expect(page.locator(`text=${text}`)).not.toBeVisible()
    await page.locator('[data-test=edit-screen-icon]').click()
    await page.locator('textarea').fill(`SCREEN AUTO AUTO 0.5
LABEL ${text}
BIG INST HEALTH_STATUS TEMP2`)
    await page.locator('[data-test="edit-screen-save"]').click()
    await expect(page.locator(`text=${text}`)).toBeVisible()
    await page.locator('[data-test=edit-screen-icon]').click()
    await expect(
      page.locator(`[role=dialog]:has-text("Edit Screen")`),
    ).toBeVisible()
    await utils.download(
      page,
      '[data-test=download-screen-icon]',
      function (contents) {
        expect(contents).toContain(`LABEL ${text}`)
        expect(contents).toContain('BIG INST HEALTH_STATUS TEMP2')
      },
    )
    await page.locator('button:has-text("Cancel")').click()
    await expect(
      page.locator(`[role=dialog]:has-text("Edit Screen")`),
    ).not.toBeVisible()
  })
})

test('autocompletes screen keywords and their parameters', async ({
  page,
  utils,
}) => {
  // The screen editor completer splits the line being typed into tokens to work
  // out which parameter is being completed, so it has to keep counting tokens
  // correctly as the line grows. Uses ADCS because no other test saves it.
  await showScreen(page, utils, 'INST', 'ADCS', true, async function () {
    await page.locator('[data-test=edit-screen-icon]').click()
    await expect(
      page.locator('[role=dialog]:has-text("Edit Screen")'),
    ).toBeVisible()
    // Complete on a clean line at the end of the screen. fill() inserts at the
    // cursor rather than replacing the document, and drops the newline, which
    // would leave the keyword appended to the last line of the definition.
    const editor = page.locator('textarea').first()
    if (process.platform === 'darwin') {
      await page.keyboard.press('Meta+ArrowDown') // Ace "gotoend" on mac
    } else {
      await page.keyboard.press('Control+End')
    }
    await page.keyboard.press('Enter')

    const autocomplete = page.locator('.ace_autocomplete')
    // Ctrl-space is the editor's documented trigger, and works whether or not
    // live autocompletion fired on the keystrokes themselves
    const showCompletions = async () => {
      await page.keyboard.press('Control+Space')
      await expect(autocomplete).toBeVisible()
    }

    // One token so far: the keyword itself. The completer fetches its keyword
    // list when the editor opens, so retry until that request has landed.
    await editor.pressSequentially('LABELVA')
    await expect(async () => {
      await page.keyboard.press('Control+Space')
      await expect(autocomplete).toBeVisible({ timeout: 1000 })
    }).toPass({ timeout: 20000 })
    await expect(autocomplete).toContainText('LABELVALUE')
    // 60% of the window, or long commands are cut off
    await expect(autocomplete).toHaveCSS(
      'width',
      `${page.viewportSize()!.width * 0.6}px`,
    )

    // Two tokens: the first parameter is the target name
    await editor.pressSequentially('LUE INS')
    await showCompletions()
    await expect(autocomplete).toContainText('INST')

    // Three tokens: the packets of the target named in the second token
    await editor.pressSequentially('T HEALTH')
    await showCompletions()
    await expect(autocomplete).toContainText('HEALTH_STATUS')

    // Four tokens: the items of the packet named in the third token
    await editor.pressSequentially('_STATUS TEMP')
    await showCompletions()
    await expect(autocomplete).toContainText('TEMP1')

    // Dismiss the completion popup, then leave without saving
    await editor.press('Escape')
    await expect(autocomplete).not.toBeVisible()
    await page.keyboard.press('Escape')
    await expect(page.getByText('You have unsaved changes')).toBeVisible()
    await page
      .locator('[data-test="confirm-dialog-close without saving"]')
      .click()
    await expect(
      page.locator('[role=dialog]:has-text("Edit Screen")'),
    ).not.toBeVisible()
  })
})

test('displays INST TABS', async ({ page, utils }) => {
  await showScreen(page, utils, 'INST', 'TABS', true, async function () {
    // INST TABS sets LIMITS_STATE so every tab is outlined in the worst
    // limits color of its items. HS (the second tab) has TEMP1-4 which have
    // limits, and it is outlined even though it has never been shown.
    await expect(page.locator('[data-test="tab-limits-1"]')).toHaveAttribute(
      'data-limits-color',
      /^(green|yellow|red)$/,
    )
    // The tab also shows the matching Astro status icon
    await expect(page.locator('[data-test="tab-status-1"]')).toHaveAttribute(
      'status',
      /^(normal|caution|critical)$/,
    )
    // ADCS has no items with limits so it has no outline or icon
    await expect(page.locator('[data-test="tab-limits-0"]')).toHaveCount(0)
    await expect(page.locator('[data-test="tab-status-0"]')).toHaveCount(0)
    // NESTED holds a TABBOOK without LIMITS_STATE. Its INNER B tab has
    // never been shown but its TEMP1 still counts toward the NESTED outline.
    await expect(page.locator('[data-test="tab-limits-2"]')).toHaveAttribute(
      'data-limits-color',
      /^(green|yellow|red)$/,
    )
  })
})

test('INST2 TABS without LIMITS_STATE has no tab outlines', async ({
  page,
  utils,
}) => {
  await showScreen(page, utils, 'INST2', 'TABS', true, async function () {
    await expect(page.getByRole('tab', { name: 'HS' })).toBeVisible()
    await expect(page.locator('[data-test^="tab-limits-"]')).toHaveCount(0)
  })
})

test('displays INST WEB', async ({ page, utils }) => {
  await showScreen(page, utils, 'INST', 'WEB')
})

test('creates new blank screen', async ({ page, utils }) => {
  await page.locator('[data-test="new-screen"]').click()
  await expect(
    page.locator(`[role=dialog]:has-text("New Screen")`),
  ).toBeVisible()
  await page.locator('[data-test="new-screen-target"]').click()
  await page.getByRole('option', { name: 'INST2' }).click()
  // Wait for the dropdown to close before interacting with other fields
  await expect(page.getByRole('listbox')).not.toBeVisible()
  await expect(page.locator('[data-test="new-screen-target"]')).toContainText(
    'INST2',
  )
  // Check trying to create an existing screen
  await page.locator('[data-test="new-screen-name"] input').fill('adcs')
  await expect(page.locator('[role=dialog]')).toContainText(
    'Screen ADCS already exists!',
  )
  // Check a name ending in '*' is rejected since '*' marks a modified file
  await page.locator('[data-test="new-screen-name"] input').fill('adcs2*')
  await expect(page.locator('[role=dialog]')).toContainText(
    "adcs2* is not a valid filename. Must not end in '*'.",
  )
  await expect(page.getByRole('button', { name: 'Save' })).toBeDisabled()
  // Create the screen name as upcase because OpenC3 upcases the name
  const screen = 'SCREEN' + Math.floor(Math.random() * 10000)
  await page.locator('[data-test="new-screen-name"] input').fill(screen)
  await page.getByRole('button', { name: 'Save' }).click()
  await expect(
    page.locator(`[data-test=screen-toolbar]:has-text("INST2 ${screen}")`),
  ).toBeVisible()
  await deleteScreen(page, utils, 'INST2', screen)
})

test('reports why an unknown widget failed to load', async ({
  page,
  utils,
}) => {
  await page.locator('[data-test="new-screen"]').click()
  await page.locator('[data-test="new-screen-target"]').click()
  await page.getByRole('option', { name: 'INST2' }).click()
  await expect(page.getByRole('listbox')).not.toBeVisible()
  const screen = 'UNKNOWN' + Math.floor(Math.random() * 10000)
  await page.locator('[data-test="new-screen-name"] input').fill(screen)
  await page.getByRole('button', { name: 'Save' }).click()
  await expect(
    page.locator(`[data-test=screen-toolbar]:has-text("INST2 ${screen}")`),
  ).toBeVisible()

  await page.locator('[data-test=edit-screen-icon]').click()
  const editor = page.locator('[role=dialog] textarea').first()
  await editor.press('ControlOrMeta+a')
  await editor.fill(`SCREEN AUTO AUTO 1.0
LABEL "Unknown widget"
NONEXISTENTWIDGET`)
  await page.locator('[data-test="edit-screen-save"]').click()
  await expect(page.locator('[data-test="error-graph-icon"]')).toBeVisible()

  // The edit dialog lists each error with its line in the screen definition.
  // Soft so the screen is still deleted below if this fails.
  await page.locator('[data-test=edit-screen-icon]').click()
  await expect
    .soft(page.locator('[role=dialog]'))
    .toContainText(
      'At 3: (NONEXISTENTWIDGET) Unknown widget: NonexistentwidgetWidget: ',
    )
  await page.locator('[data-test="edit-screen-cancel"]').click()
  await expect(
    page.locator('[role=dialog]:has-text("Edit Screen")'),
  ).not.toBeVisible()
  await deleteScreen(page, utils, 'INST2', screen)
})

test('a screen with errors leaves the other screens usable', async ({
  page,
  utils,
}) => {
  const screen = 'ERRORS' + Math.floor(Math.random() * 10000)
  await page.locator('[data-test="new-screen"]').click()
  await page.locator('[data-test="new-screen-target"]').click()
  await page.getByRole('option', { name: 'INST2' }).click()
  await expect(page.getByRole('listbox')).not.toBeVisible()
  await page.locator('[data-test="new-screen-name"] input').fill(screen)
  await page.getByRole('button', { name: 'Save' }).click()
  await page.locator('[data-test=edit-screen-icon]').click()
  await page
    .locator('[role=dialog] textarea')
    .first()
    .fill('SCREEN AUTO AUTO 1.0\nNONEXISTENTWIDGET')
  await page.locator('[data-test="edit-screen-save"]').click()
  await expect(page.locator('[data-test="error-graph-icon"]')).toBeVisible()

  const edit = (name: string) =>
    page
      .locator(`[data-test=screen-toolbar]:has-text("${name}")`)
      .locator('[data-test=edit-screen-icon]')
  await showScreen(page, utils, 'INST2', 'ADCS', false)
  await edit('INST2 ADCS').click()
  await expect(
    page.locator('[role=dialog]:has-text("Edit Screen")'),
  ).toBeVisible()
  await page.locator('[data-test="edit-screen-cancel"]').click()

  await edit(`INST2 ${screen}`).click()
  await page.locator('[data-test=delete-screen-icon]').click()
  await page.getByRole('button', { name: 'Delete' }).click()
})

test('creates new screen based on packet', async ({ page, utils }) => {
  // The dialog takes the selected target when it opens, so wait for the
  // screen list to load and select the first target (INST)
  await expect(page.locator('[data-test="select-target"]')).toContainText(
    'INST',
  )
  await page.locator('[data-test="new-screen"]').click()
  await expect(
    page.locator(`[role=dialog]:has-text("New Screen")`),
  ).toBeVisible()
  await page.locator('[data-test="new-screen-packet"]').click()
  await page.getByRole('option', { name: 'HEALTH_STATUS' }).click()
  expect(await page.inputValue('[data-test=new-screen-name] input')).toMatch(
    'health_status',
  )
  await page.getByRole('button', { name: 'Save' }).click()
  await expect(
    page.locator(`[data-test=screen-toolbar]:has-text("INST HEALTH_STATUS")`),
  ).toBeVisible()
  await deleteScreen(page, utils, 'INST', 'HEALTH_STATUS')
})

// The demo INST target has screens/subsystems/thermal.txt which renders the
// partial screens/subsystems/_temps.txt and the parent screens/_footer.txt
test('displays a screen in a subdirectory', async ({ page, utils }) => {
  await showScreen(
    page,
    utils,
    'INST',
    'SUBSYSTEMS/THERMAL',
    true,
    async function () {
      await expect(page.getByText('INST Thermal Subsystem')).toBeVisible()
      // From the partial in the same subdirectory
      await expect(page.getByText('TEMP1:', { exact: true })).toBeVisible()
      await expect(page.getByText('TEMP4:', { exact: true })).toBeVisible()
      // From the partial in the parent screens directory
      await expect(
        page.getByText('PACKET_TIMEFORMATTED:', { exact: true }),
      ).toBeVisible()
    },
  )
  // Partials in subdirectories aren't screens
  await page.locator('[data-test="select-screen"]').click()
  await expect(
    page.getByRole('option', { name: 'SUBSYSTEMS/THERMAL', exact: true }),
  ).toBeVisible()
  await expect(page.getByRole('option', { name: /_TEMPS/ })).toHaveCount(0)
  await page.keyboard.press('Escape')
})

test('opens a screen in a subdirectory from the URL', async ({
  page,
  utils,
}) => {
  await page.goto('/tools/tlmviewer/INST/SUBSYSTEMS/THERMAL')
  await expect(
    page.locator(
      '[data-test=screen-toolbar]:has-text("INST SUBSYSTEMS/THERMAL")',
    ),
  ).toBeVisible()
  await expect(page.getByText('INST Thermal Subsystem')).toBeVisible()
})

test('creates and deletes a screen in a subdirectory', async ({
  page,
  utils,
}) => {
  await page.locator('[data-test="new-screen"]').click()
  await expect(
    page.locator(`[role=dialog]:has-text("New Screen")`),
  ).toBeVisible()
  await page.locator('[data-test="new-screen-target"]').click()
  await page.getByRole('option', { name: 'INST2' }).click()
  await expect(page.getByRole('listbox')).not.toBeVisible()
  await expect(page.locator('[data-test="new-screen-target"]')).toContainText(
    'INST2',
  )
  // A '/' is only allowed between subdirectory and screen names
  for (const name of ['sub/', '/sub', 'sub//screen', '../screen', 'a/./b']) {
    await page.locator('[data-test="new-screen-name"] input').fill(name)
    await expect(page.locator('[role=dialog]')).toContainText(
      `${name} is not a valid filename. Use '/' only between subdirectory and screen names.`,
    )
    await expect(page.getByRole('button', { name: 'Save' })).toBeDisabled()
  }
  // The subdirectories keep the case typed here (SubDir1234/Nested/screen.txt)
  // while the screen name is shown in uppercase and found without regard to
  // case when it's shown, reloaded, and deleted
  const typed = `SubDir${Math.floor(Math.random() * 10000)}/Nested/Screen`
  const screen = typed.toUpperCase()
  await page.locator('[data-test="new-screen-name"] input').fill(typed)
  await page.getByRole('button', { name: 'Save' }).click()
  await expect(
    page.locator(`[data-test=screen-toolbar]:has-text("INST2 ${screen}")`),
  ).toBeVisible()
  await page.locator('[data-test=close-screen-icon]').click()
  await expect(
    page.locator(`[data-test=screen-toolbar]:has-text("INST2 ${screen}")`),
  ).not.toBeVisible()

  // Reload so the screen comes from the server's list rather than the one
  // Telemetry Viewer added locally after saving
  await page.reload()
  await showScreen(page, utils, 'INST2', screen, false)
  await page.locator('[data-test=edit-screen-icon]').click()
  await page.locator('[data-test=delete-screen-icon]').click()
  await page.locator('button:has-text("Delete")').click()
  await expect(
    page.locator(`[data-test=screen-toolbar]:has-text("INST2 ${screen}")`),
  ).not.toBeVisible()

  // Deleted on the server, not just closed
  await page.reload()
  await page.locator('[data-test="select-target"]').click()
  await page.getByRole('option', { name: 'INST2', exact: true }).click()
  await page.locator('[data-test="select-screen"]').click()
  await expect(
    page.getByRole('option', { name: 'ADCS', exact: true }),
  ).toBeVisible()
  await expect(
    page.getByRole('option', { name: screen, exact: true }),
  ).toHaveCount(0)
})

// Lowercase screen files are recommended but any case works. Screens created
// in Telemetry Viewer are always lowercase, so upload a mixed case one.
test('displays and deletes a mixed case screen', async ({ page, utils }) => {
  const id = Math.floor(Math.random() * 10000)
  const label = `MIXED CASE SCREEN ${id}`
  await page.goto(
    '/tools/bucketexplorer/config%2FDEFAULT%2Ftargets_modified%2F',
  )
  await expect(page.locator('#openc3-app-toolbar')).toContainText(
    'Bucket Explorer',
  )
  await expect(page.getByLabel('prepended action')).toBeVisible()
  const [fileChooser] = await Promise.all([
    page.waitForEvent('filechooser'),
    page.getByLabel('prepended action').click(),
  ])
  await fileChooser.setFiles({
    name: 'Screen.txt',
    mimeType: 'text/plain',
    buffer: Buffer.from(`SCREEN AUTO AUTO 1.0\nLABEL "${label}"\n`),
  })
  await page
    .locator('[data-test="upload-file-path"] input')
    .fill(`DEFAULT/targets_modified/INST2/screens/MyDir${id}/Screen.txt`)
  await page.locator('[data-test="upload-file-submit-btn"]').click()
  await expect(
    page.locator('[data-test="upload-file-submit-btn"]'),
  ).toHaveCount(0)

  // Shown in uppercase and found without regard to case
  await page.goto('/tools/tlmviewer')
  await expect(page.locator('#openc3-app-toolbar')).toContainText(
    'Telemetry Viewer',
  )
  const screen = `MYDIR${id}/SCREEN`
  await showScreen(page, utils, 'INST2', screen, false)
  await expect(page.getByText(label)).toBeVisible()
  await page.locator('[data-test=edit-screen-icon]').click()
  await page.locator('[data-test=delete-screen-icon]').click()
  await page.locator('button:has-text("Delete")').click()
  await expect(
    page.locator(`[data-test=screen-toolbar]:has-text("INST2 ${screen}")`),
  ).not.toBeVisible()

  // Deleted the mixed case file on the server
  await page.reload()
  await page.locator('[data-test="select-target"]').click()
  await page.getByRole('option', { name: 'INST2', exact: true }).click()
  await page.locator('[data-test="select-screen"]').click()
  await expect(
    page.getByRole('option', { name: 'ADCS', exact: true }),
  ).toBeVisible()
  await expect(
    page.getByRole('option', { name: screen, exact: true }),
  ).toHaveCount(0)
})

test('opens SCREEN documentation from context menu', async ({
  page,
  utils,
}) => {
  await showScreen(page, utils, 'INST', 'ADCS', true, async function () {
    await page.locator('[data-test=edit-screen-icon]').click()
    await expect(
      page.locator(`[role=dialog]:has-text("Edit Screen")`),
    ).toBeVisible()
    await page
      .locator('pre div')
      .filter({ hasText: 'SCREEN' })
      .nth(0)
      .click({ button: 'right', position: { x: 10, y: 10 } })
    const page1Promise = page.waitForEvent('popup')
    await page.getByText('SCREEN documentation').click()
    const page1 = await page1Promise
    await expect(page1.locator('h1').nth(0)).toContainText('Screens')
    await page1.close()
    await page.locator('button:has-text("Cancel")').click()
  })
})

test('plays back to a screen', async ({ page, utils }) => {
  await showScreen(page, utils, 'INST', 'ADCS', false)
  await showScreen(page, utils, 'INST', 'GRAPHS', false)

  // Helper to parse timestamp string to epoch seconds
  const parseTime = (timeStr: string): number => {
    // Format: "2026-01-26 15:16:13.116"
    return Math.floor(new Date(timeStr).getTime() / 1000)
  }

  // Define the locator for the PACKET_TIMEFORMATTED value
  const packetTimeInput = page
    .locator('[data-test="label"]:has-text("PACKET_TIMEFORMATTED")')
    .locator('..')
    .locator('[data-test="value"] input')

  // Wait for it to have a valid timestamp value before entering playback mode
  await expect(packetTimeInput).toHaveValue(
    /\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}/,
  )

  await toggleMenu(page.locator('[data-test="telemetry-viewer-file"]'))
  await page.getByRole('checkbox', { name: 'Playback Mode' }).check()
  await page.keyboard.press('Escape') // Close the file menu

  // Open and close the time dialog
  await page.locator('[data-test="playback-time"]').getByRole('button').click()
  await utils.sleep(500)
  await page.keyboard.press('Escape')

  const start = sub(new Date(), { minutes: 2 })
  await page
    .locator('[data-test=playback-date] input')
    .fill(format(start, 'yyyy-MM-dd'))
  await page
    .locator('[data-test=playback-time] input')
    .fill(format(start, 'HH:mm:ss'))

  // Capture the live telemetry time just before entering playback
  const live_time = parseTime(await packetTimeInput.inputValue())

  // Click play and wait for playback to take over the display. Playback starts
  // ~2 minutes in the past, so the displayed time drops well below the live
  // time. We must wait for this transition before measuring increments;
  // otherwise we'd capture the stale (higher) live value, which the playback
  // values never exceed within the timeout, causing a flaky failure.
  await page.getByRole('button', { name: 'Play / Pause' }).click()
  await expect
    .poll(async () => parseTime(await packetTimeInput.inputValue()))
    .toBeLessThan(live_time)

  // Now that playback is driving the display, verify the time increments
  let previousTime = parseTime(await packetTimeInput.inputValue())
  await expect
    .poll(async () => parseTime(await packetTimeInput.inputValue()))
    .toBeGreaterThan(previousTime)
  await page.getByRole('button', { name: 'Play / Pause' }).click()
  await utils.sleep(500)

  // Verify step forward increments by 1s
  previousTime = parseTime(await packetTimeInput.inputValue())
  await page.locator('[data-test="playback-step-forward"]').click()
  await expect
    .poll(async () => parseTime(await packetTimeInput.inputValue()))
    .toBe(previousTime + 1)

  // Verify step backward decrements by 1s
  previousTime = parseTime(await packetTimeInput.inputValue())
  await page.locator('[data-test="playback-step-backward"]').click()
  await expect
    .poll(async () => parseTime(await packetTimeInput.inputValue()))
    .toBe(previousTime - 1)

  // Verify skip forward increments by 15s
  previousTime = parseTime(await packetTimeInput.inputValue())
  await page.locator('[data-test="playback-skip-forward"]').click()
  await expect
    .poll(async () => parseTime(await packetTimeInput.inputValue()))
    .toBe(previousTime + 10)

  // Verify skip backward decrements by 15s
  previousTime = parseTime(await packetTimeInput.inputValue())
  await page.locator('[data-test="playback-skip-backward"]').click()
  await expect
    .poll(async () => parseTime(await packetTimeInput.inputValue()))
    .toBe(previousTime - 10)

  // Change step value to 2 and verify step forward increments by 2s
  await page.locator('[data-test="playback-speed"] input').fill('2')
  previousTime = parseTime(await packetTimeInput.inputValue())
  await page.locator('[data-test="playback-step-forward"]').click()
  await expect
    .poll(async () => parseTime(await packetTimeInput.inputValue()))
    .toBe(previousTime + 2)

  // Change skip value to 15 and verify skip forward increments by 15s
  await page.locator('[data-test="skip"] input').fill('15')
  previousTime = parseTime(await packetTimeInput.inputValue())
  await page.locator('[data-test="playback-skip-forward"]').click()
  await expect
    .poll(async () => parseTime(await packetTimeInput.inputValue()))
    .toBe(previousTime + 15)
})

test('prompts before closing dirty edit screen on ESC', async ({
  page,
  utils,
}) => {
  await showScreen(page, utils, 'INST', 'ADCS', true, async function () {
    // Open the edit screen dialog
    await page.locator('[data-test=edit-screen-icon]').click()
    await expect(
      page.locator('[role=dialog]:has-text("Edit Screen")'),
    ).toBeVisible()

    // Press ESC without making changes - dialog should close immediately
    await page.keyboard.press('Escape')
    await expect(
      page.locator('[role=dialog]:has-text("Edit Screen")'),
    ).not.toBeVisible()

    // Reopen the edit screen dialog
    await page.locator('[data-test=edit-screen-icon]').click()
    await expect(
      page.locator('[role=dialog]:has-text("Edit Screen")'),
    ).toBeVisible()

    // Type something into the Ace editor to make it dirty
    await page
      .locator('textarea')
      .first()
      .fill('SCREEN AUTO AUTO 0.5\nLABEL DIRTY_CHANGE')
    await utils.sleep(500)

    // Press ESC - should show the unsaved changes confirmation dialog
    await page.keyboard.press('Escape')
    await expect(page.getByText('You have unsaved changes')).toBeVisible()

    // Click Cancel to stay in the editor
    await page.locator('[data-test="confirm-dialog-cancel"]').click()
    // The edit dialog should still be open
    await expect(
      page.locator('[role=dialog]:has-text("Edit Screen")'),
    ).toBeVisible()
    // Wait for the confirmation dialog to fully close before re-triggering it.
    // Otherwise the reopened dialog overlaps the closing one and the overlay
    // churn detaches the "close without saving" button mid-click.
    await expect(page.getByText('You have unsaved changes')).not.toBeVisible()

    // Press ESC again to re-trigger the confirmation
    await page.keyboard.press('Escape')
    await expect(page.getByText('You have unsaved changes')).toBeVisible()

    // This time confirm closing without saving
    await page
      .locator('[data-test="confirm-dialog-close without saving"]')
      .click()
    // The edit dialog should now be closed
    await expect(
      page.locator('[role=dialog]:has-text("Edit Screen")'),
    ).not.toBeVisible()
  })
})

test('links array item to TlmGrapher', async ({ page, utils }) => {
  await showScreen(page, utils, 'INST', 'ARRAY', true, async function () {
    // Right-click the ARY[0] value widget to open the context menu
    await page
      .locator('[data-test="label"]:has-text("ARY[0]:")')
      .locator('..')
      .locator('[data-test="value"]')
      .click({ button: 'right' })
    // Click "Graph" in the context menu, which opens TlmGrapher in a new tab
    const graphPagePromise = page.waitForEvent('popup')
    await page.getByText('Graph', { exact: true }).click()
    const graphPage = await graphPagePromise
    await expect(graphPage).toHaveURL(
      new RegExp(
        `/tools/tlmgrapher/INST/HEALTH_STATUS/ARY${encodeURIComponent('[0]')}`,
      ),
    )
    await graphPage.close()
  })
})

test('shows packet and received time in details', async ({ page, utils }) => {
  const timeRegex = /\d{4}\/\d{2}\/\d{2} \d{2}:\d{2}:\d{2}/
  const detailsDialog = page.locator('[role=dialog]')
  await showScreen(page, utils, 'INST', 'HS', true, async function () {
    await page
      .locator('[data-test="label"]:has-text("TEMP1:")')
      .locator('..')
      .locator('[data-test="value"]')
      .click({ button: 'right' })
    await page.getByText('Details', { exact: true }).click()
    await expect(detailsDialog).toContainText('INST HEALTH_STATUS TEMP1')
    await expect(
      detailsDialog.locator('[data-test="details-packet-time"]'),
    ).toHaveText(timeRegex)
    await expect(
      detailsDialog.locator('[data-test="details-received-time"]'),
    ).toHaveText(timeRegex)
    // Only shown for LATEST items
    await expect(
      detailsDialog.locator('[data-test="details-latest-packet"]'),
    ).not.toBeVisible()
    await page.keyboard.press('Escape')
    await expect(detailsDialog).not.toBeVisible()
  })
  await showScreen(page, utils, 'INST', 'LATEST', true, async function () {
    await page
      .locator('[data-test="label"]:has-text("CCSDSVER:")')
      .locator('..')
      .locator('[data-test="value"]')
      .click({ button: 'right' })
    await page.getByText('Details', { exact: true }).click()
    await expect(detailsDialog).toContainText('INST LATEST CCSDSVER')
    await expect(
      detailsDialog.locator('[data-test="details-packet-time"]'),
    ).toHaveText(timeRegex)
    await expect(
      detailsDialog.locator('[data-test="details-received-time"]'),
    ).toHaveText(timeRegex)
    // The packet the LATEST value came from, e.g. HEALTH_STATUS or ADCS
    await expect(
      detailsDialog.locator('[data-test="details-latest-packet"]'),
    ).toHaveText(/^[A-Z_]+$/)
    await page.keyboard.press('Escape')
    await expect(detailsDialog).not.toBeVisible()
  })
})
