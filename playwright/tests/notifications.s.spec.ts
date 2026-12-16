/*
# Copyright 2026 OpenC3, Inc.
# All Rights Reserved.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
# See LICENSE.md for more details.
*/

import type { Browser, Page } from '@playwright/test'
import { STORAGE_STATE } from './../playwright.config'
import { expect, test } from './fixture'

// Run inside Script Runner so we can emit log messages from a script. The
// Notifications toolbar (which shows the toast) is present in every tool.
test.use({
  toolPath: '/tools/scriptrunner',
  toolName: 'Script Runner',
  // This spec toggles the alert popups itself (and needs them on to assert on
  // toasts), so opt out of the fixture default that disables them.
  disableToasts: false,
})

// Emit a single log message from a running script.
async function runLog(page: Page, ruby: string) {
  await page.locator('[data-test=script-runner-file]').click()
  await page.locator('text=New File').click()
  // Wait for the Ace editor to mount before filling so its async init doesn't
  // clobber the text.
  await expect(page.locator('.ace_content')).toBeVisible()
  await page.locator('textarea').fill(ruby)
  await page.locator('[data-test=start-button]').click()
}

// Set the QUIET state on both demo sim targets so they stop generating their
// own out-of-limits telemetry (which would raise unrelated limit alerts and
// pollute the toasts these tests assert on). Runs in its own authenticated
// context since before/afterAll have no test-scoped page.
async function setQuiet(
  browser: Browser,
  baseURL: string | undefined,
  state: string,
) {
  const context = await browser.newContext({ storageState: STORAGE_STATE })
  const page = await context.newPage()
  await page.goto(`${baseURL}/tools/scriptrunner`, {
    waitUntil: 'domcontentloaded',
  })
  await expect(page.locator('.v-app-bar')).toContainText('Script Runner', {
    timeout: 20000,
  })
  await runLog(
    page,
    `cmd("INST QUIET with STATE ${state}")\ncmd("INST2 QUIET with STATE ${state}")`,
  )

  // Wait for the command script to finish so the QUIET cmds are actually sent
  // before tearing down the context.
  await expect(page.locator('[data-test=state] input')).toHaveValue(
    /stopped|completed/,
    { timeout: 20000 },
  )
  await context.close()
}

test.beforeAll(async ({ browser, baseURL }) => {
  await setQuiet(browser, baseURL, 'TRUE')
})

test.afterAll(async ({ browser, baseURL }) => {
  await setQuiet(browser, baseURL, 'FALSE')
})

// Close the notifications menu.
//
// Vuetify only lets the top overlay in its global stack handle Escape, and it
// updates that "am I on top" flag inside a setTimeout. An Escape sent in the
// same tick the menu opened is therefore dropped by every overlay, the menu
// stays up, and its scrim then swallows every later click until the test times
// out. Retry until the menu is really gone.
async function closeNotifications(page: Page) {
  const pane = page.locator('[data-test=notification-list]')
  await expect(async () => {
    await page.keyboard.press('Escape')
    await expect(pane).toBeHidden({ timeout: 1000 })
  }).toPass({ timeout: 10000 })
}

// Open Notification settings and set a switch to the desired state (only
// clicking if it isn't already there), then close the dialog.
async function setSetting(page: Page, dataTest: string, enable: boolean) {
  await page.locator('[data-test=notifications]').click()
  await page.locator('[data-test=notification-settings]').click()
  const input = page.locator(`[data-test=${dataTest}] input`)
  if ((await input.isChecked()) !== enable) {
    // Click the toggle control itself, not the full-width switch row.
    await page
      .locator(`[data-test=${dataTest}] .v-selection-control__input`)
      .click()
  }
  await expect(input).toBeChecked({ checked: enable })
  await page.locator('button:has-text("Close")').click()
  // Close the notifications menu so its overlay stops intercepting clicks.
  await closeNotifications(page)
}

// Open Notification settings and choose the alert popup position ('top' or
// 'bottom') via its radio group, then close the dialog.
async function setToastPosition(page: Page, position: 'top' | 'bottom') {
  await page.locator('[data-test=notifications]').click()
  await page.locator('[data-test=notification-settings]').click()
  const label = position === 'bottom' ? 'Bottom' : 'Top'
  // Click the radio's selection control (the circle), not the label text, so
  // the value actually toggles.
  const radio = page.locator('[data-test=toast-position] .v-radio', {
    hasText: label,
  })
  await radio.locator('.v-selection-control__input').click()
  await expect(radio.locator('input')).toBeChecked()
  await page.locator('button:has-text("Close")').click()
  await closeNotifications(page)
}

test('plain notifications only appear in the menu, not as a toast', async ({
  page,
  utils,
}) => {
  const notifyText = 'Playwright notification only test'
  await runLog(
    page,
    `OpenC3::Logger.warn("${notifyText}", type: OpenC3::Logger::NOTIFICATION)`,
  )

  // It shows up in the notifications menu, which proves the client processed
  // the message (same code path that would have toasted it).
  await page.locator('[data-test=notifications]').click()
  await expect(page.locator('[data-test=notification-list]')).toContainText(
    notifyText,
  )

  // A plain notification never toasts.
  await expect(
    page.locator('[data-test=toast]', { hasText: notifyText }),
  ).toHaveCount(0)
})

test('limit alerts toast whenever alerts are enabled (no separate toggle)', async ({
  page,
  utils,
}) => {
  // The red-limit-specific toggle was removed; any ALERT toasts when the master
  // "Show alerts" toggle is on, regardless of its limits_state.
  const redText = 'Playwright RED limit test'
  const emitRed =
    `OpenC3::Logger.error("${redText}", ` +
    `type: OpenC3::Logger::ALERT, other: { limits_state: 'RED_LOW' })`
  const redToast = page.locator('[data-test=toast]', { hasText: redText })

  await runLog(page, emitRed)
  await expect(redToast).toBeVisible({ timeout: 20000 })
  await redToast.getByRole('button', { name: 'Acknowledge' }).click()
  await expect(redToast).toBeHidden()
})

test('yellow limit changes never toast, only show in the menu', async ({
  page,
  utils,
}) => {
  const yellowText = 'Playwright YELLOW limit test'
  const emitYellow =
    `OpenC3::Logger.warn("${yellowText}", ` +
    `type: OpenC3::Logger::NOTIFICATION, other: { limits_state: 'YELLOW_LOW' })`
  const yellowToast = page.locator('[data-test=toast]', { hasText: yellowText })

  // Yellow limit changes are notifications, never toasts. They appear in the
  // menu, which proves the client processed the message.
  await runLog(page, emitYellow)
  await page.locator('[data-test=notifications]').click()
  await expect(page.locator('[data-test=notification-list]')).toContainText(
    yellowText,
  )
  await expect(yellowToast).toHaveCount(0)
})

// Reload and wait for the tool to come back before asserting on anything the
// reloaded app produces. In Enterprise a reload bounces through Keycloak
// (redirect, token exchange, full app boot) and only then does the message
// stream resubscribe and replay history. reload() resolves on the load event of
// the pre-redirect document, so the Keycloak round trip runs *after* it - on a
// loaded CI runner that round trip alone has taken 20s+ (a locator waiting
// through it reports "waiting for navigation to finish" and then dies with the
// element never found). Absorbing it here keeps it out of the toast timeouts.
async function reloadAndWaitForApp(page: Page) {
  await page.reload({ waitUntil: 'domcontentloaded' })
  await expect(page.locator('.v-app-bar')).toContainText('Script Runner', {
    timeout: 60000,
  })
}

// A menu row (v-list-item) for the alert carrying the given text.
function menuRow(page: Page, text: string) {
  return page.locator('[data-test=notification-list] .v-list-item', {
    hasText: text,
  })
}

test('acking a toast marks the same alert read in the menu (event round trip)', async ({
  page,
  utils,
}) => {
  const alertText = 'Playwright toast round-trip test'
  await runLog(
    page,
    `OpenC3::Logger.error("${alertText}", type: OpenC3::Logger::ALERT)`,
  )
  const toast = page.locator('[data-test=toast]', { hasText: alertText })
  await expect(toast).toBeVisible({ timeout: 20000 })

  // The alert is unread in the menu (opening then closing the menu must not
  // mark an alert read - only an explicit ack does).
  await page.locator('[data-test=notifications]').click()
  await expect(
    menuRow(page, alertText).locator('[data-test=ack-notification]'),
  ).toBeVisible()
  await closeNotifications(page)

  // Acknowledge from the toast; the openc3-ack-alert event marks the menu row
  // read even though the toast lives in a separate app instance.
  await toast.getByRole('button', { name: 'Acknowledge' }).click()
  await expect(toast).toBeHidden()

  await page.locator('[data-test=notifications]').click()
  await expect(
    menuRow(page, alertText).locator('[data-test=ack-notification]'),
  ).toHaveCount(0)
})

// Open a second tab of the same tool in the same browser context, which shares
// localStorage and BroadcastChannel with the fixture's page like a real tab.
async function openSecondTab(page: Page) {
  const second = await page.context().newPage()
  await second.goto(page.url(), { waitUntil: 'domcontentloaded' })
  await expect(second.locator('.v-app-bar')).toContainText('Script Runner', {
    timeout: 60000,
  })
  return second
}

test('acking a toast in one tab acks the alert in other tabs', async ({
  page,
  utils,
}) => {
  // Budget: 60s second-tab boot + two 20s toast waits + ack assertions.
  test.setTimeout(120000)
  const second = await openSecondTab(page)
  const alertText = 'Playwright cross-tab toast ack'
  await runLog(
    page,
    `OpenC3::Logger.error("${alertText}", type: OpenC3::Logger::ALERT)`,
  )
  const toast = page.locator('[data-test=toast]', { hasText: alertText })
  const secondToast = second.locator('[data-test=toast]', {
    hasText: alertText,
  })
  await expect(toast).toBeVisible({ timeout: 20000 })
  await expect(secondToast).toBeVisible({ timeout: 20000 })

  // Acknowledging in the first tab clears the toast and the menu Ack button
  // in the second without touching it.
  await toast.getByRole('button', { name: 'Acknowledge' }).click()
  await expect(toast).toBeHidden()
  await expect(secondToast).toBeHidden()
  await second.locator('[data-test=notifications]').click()
  await expect(menuRow(second, alertText)).toBeVisible()
  await expect(
    menuRow(second, alertText).locator('[data-test=ack-notification]'),
  ).toHaveCount(0)
  await second.close()
})

test('acking an alert from the menu in one tab acks it in other tabs', async ({
  page,
  utils,
}) => {
  // Budget: 60s second-tab boot + two 20s toast waits + ack assertions.
  test.setTimeout(120000)
  const second = await openSecondTab(page)
  const alertText = 'Playwright cross-tab menu ack'
  await runLog(
    page,
    `OpenC3::Logger.error("${alertText}", type: OpenC3::Logger::ALERT)`,
  )
  const toast = page.locator('[data-test=toast]', { hasText: alertText })
  const secondToast = second.locator('[data-test=toast]', {
    hasText: alertText,
  })
  await expect(toast).toBeVisible({ timeout: 20000 })
  await expect(secondToast).toBeVisible({ timeout: 20000 })

  await page.locator('[data-test=notifications]').click()
  const ack = menuRow(page, alertText).locator('[data-test=ack-notification]')
  await expect(ack).toBeVisible()
  await ack.click()
  await expect(ack).toHaveCount(0)
  await expect(toast).toBeHidden()
  await expect(secondToast).toBeHidden()
  await second.locator('[data-test=notifications]').click()
  await expect(menuRow(second, alertText)).toBeVisible()
  await expect(
    menuRow(second, alertText).locator('[data-test=ack-notification]'),
  ).toHaveCount(0)
  await second.close()
})

test('Acknowledge All in one tab acks those alerts in other tabs', async ({
  page,
  utils,
}) => {
  // Budget: 60s second-tab boot + multi-toast waits + ack-all assertions.
  test.setTimeout(120000)
  const second = await openSecondTab(page)
  const textA = 'Playwright cross-tab ack-all A'
  const textB = 'Playwright cross-tab ack-all B'
  await runLog(
    page,
    `OpenC3::Logger.error("${textA}", type: OpenC3::Logger::ALERT)\n` +
      `OpenC3::Logger.error("${textB}", type: OpenC3::Logger::ALERT)`,
  )
  const secondToastA = second.locator('[data-test=toast]', { hasText: textA })
  const secondToastB = second.locator('[data-test=toast]', { hasText: textB })
  await expect(secondToastA).toBeVisible({ timeout: 20000 })
  await expect(secondToastB).toBeVisible()
  // Wait for the first tab to have both alerts too, so Acknowledge All
  // covers them.
  await expect(
    page.locator('[data-test=toast]', { hasText: textB }),
  ).toBeVisible()

  await page.locator('[data-test=notifications]').click()
  await page.locator('[data-test=ack-all-notifications]').click()
  await expect(secondToastA).toBeHidden()
  await expect(secondToastB).toBeHidden()
  await second.locator('[data-test=notifications]').click()
  await expect(
    second.locator(
      '[data-test=notification-list] [data-test=ack-notification]',
    ),
  ).toHaveCount(0)
  await second.close()
})

test('acknowledging an alert from the menu marks it read and clears its toast', async ({
  page,
  utils,
}) => {
  const alertText = 'Playwright menu ack test'
  await runLog(
    page,
    `OpenC3::Logger.error("${alertText}", type: OpenC3::Logger::ALERT)`,
  )
  const toast = page.locator('[data-test=toast]', { hasText: alertText })
  await expect(toast).toBeVisible({ timeout: 20000 })

  // Open the menu; an unread alert row exposes an Ack button.
  await page.locator('[data-test=notifications]').click()
  const row = menuRow(page, alertText)
  const ack = row.locator('[data-test=ack-notification]')
  await expect(ack).toBeVisible()

  // Acking from the menu removes the row's Ack button (now read) and also
  // dismisses the matching toast.
  await ack.click()
  await expect(ack).toHaveCount(0)
  await expect(toast).toBeHidden()
})

test('Acknowledge All acks every alert and clears their toasts', async ({
  page,
  utils,
}) => {
  const textA = 'Playwright ack-all A'
  const textB = 'Playwright ack-all B'
  await runLog(
    page,
    `OpenC3::Logger.error("${textA}", type: OpenC3::Logger::ALERT)\n` +
      `OpenC3::Logger.error("${textB}", type: OpenC3::Logger::ALERT)`,
  )
  const toastA = page.locator('[data-test=toast]', { hasText: textA })
  const toastB = page.locator('[data-test=toast]', { hasText: textB })
  await expect(toastA).toBeVisible({ timeout: 20000 })
  await expect(toastB).toBeVisible()

  // Acknowledge All acks both alerts and dismisses both toasts.
  await page.locator('[data-test=notifications]').click()
  await page.locator('[data-test=ack-all-notifications]').click()
  await expect(toastA).toBeHidden()
  await expect(toastB).toBeHidden()
  await expect(
    page.locator('[data-test=notification-list] [data-test=ack-notification]'),
  ).toHaveCount(0)
})

test('up to three alerts toast; a fourth collapses them into one summary toast', async ({
  page,
  utils,
}) => {
  const alertText = 'Playwright alert flood'
  const alertToasts = page.locator('[data-test=toast]', { hasText: alertText })
  const summary = page.locator('[data-test=toast]', {
    hasText: 'unacknowledged alerts',
  })
  const emit = (from: number, to: number) =>
    runLog(
      page,
      `(${from}..${to}).each do |i|
        OpenC3::Logger.error("${alertText} #{i}", type: OpenC3::Logger::ALERT)
      end`,
    )

  await emit(1, 3)
  await expect(alertToasts).toHaveCount(3, { timeout: 20000 })
  await expect(summary).toHaveCount(0)

  await emit(4, 10)
  await expect(summary).toContainText('10 unacknowledged alerts', {
    timeout: 20000,
  })
  await expect(alertToasts).toHaveCount(0)

  // The menu only renders rows in view, so count via the summary
  await summary.getByRole('button', { name: 'View Alerts' }).click()
  const acks = menuRow(page, alertText).locator('[data-test=ack-notification]')
  for (let remaining = 9; remaining >= 4; remaining--) {
    await acks.first().click()
    await expect(summary).toContainText(`${remaining} unacknowledged alerts`)
  }

  await acks.first().click()
  await expect(summary).toHaveCount(0)
  await expect(alertToasts).toHaveCount(3)

  await page.locator('[data-test=ack-all-notifications]').click()
  await expect(alertToasts).toHaveCount(0)
})

test('Clear Read removes read notifications but keeps un-acked alerts', async ({
  page,
  utils,
}) => {
  const notifyText = 'Playwright clear notification'
  const alertText = 'Playwright clear alert'
  await runLog(
    page,
    `OpenC3::Logger.warn("${notifyText}", type: OpenC3::Logger::NOTIFICATION)\n` +
      `OpenC3::Logger.error("${alertText}", type: OpenC3::Logger::ALERT)`,
  )
  // Wait for the alert toast so we know both messages arrived.
  await expect(
    page.locator('[data-test=toast]', { hasText: alertText }),
  ).toBeVisible({ timeout: 20000 })

  await page.locator('[data-test=notifications]').click()
  const list = page.locator('[data-test=notification-list]')
  await expect(list).toContainText(notifyText)
  await expect(list).toContainText(alertText)

  // Clear Read marks non-alerts read and removes them, leaving the un-acked
  // alert.
  await page.locator('[data-test=clear-notifications]').click()
  await expect(list).not.toContainText(notifyText)
  await expect(list).toContainText(alertText)
})

test('un-acked alerts survive a page reload (must-ack persists)', async ({
  page,
  utils,
}) => {
  // Emit, reload (Keycloak round trip plus app boot) and then wait on a stream
  // replay: more sequential waiting than the 60s default allows for, and
  // blowing that cap reports an opaque test timeout instead of naming the
  // assertion that failed. Budgeted for the worst case each step is allowed:
  // 20s emit + 60s reload + 30s replay.
  test.setTimeout(180000)
  const alertText = 'Playwright reload persist test'
  await runLog(
    page,
    `OpenC3::Logger.error("${alertText}", type: OpenC3::Logger::ALERT)`,
  )
  const toast = page.locator('[data-test=toast]', { hasText: alertText })
  await expect(toast).toBeVisible({ timeout: 20000 })

  // Open and close the menu without acking. This must not advance the stream
  // offset past the un-acked alert, otherwise the reload below would drop it.
  await page.locator('[data-test=notifications]').click()
  await closeNotifications(page)

  // The re-toast only happens if the un-acked alert lowered the persisted
  // reconnect offset (Notifications.vue persistStreamOffset), so the reloaded
  // app resubscribes from before it. Check that here: otherwise a regression
  // in the offset bookkeeping - or a malformed "<ms>-<seq>" id, which makes the
  // server-side XREAD fail and the stream deliver nothing at all - surfaces
  // only as a missing toast 30s after the reload.
  await expect
    .poll(() => page.evaluate(() => localStorage.notificationStreamOffset))
    .toMatch(/^\d+-\d+$/)

  // After reload the un-acked alert is re-fetched and toasts again. This waits
  // on a stream replay rather than a freshly emitted message, so it gets a
  // longer timeout than the emit-then-assert cases above.
  await reloadAndWaitForApp(page)
  await expect(toast).toBeVisible({ timeout: 30000 })
  await toast.getByRole('button', { name: 'Acknowledge' }).click()
  await expect(toast).toBeHidden()
})

test('acked alerts stay acked across a reload (no re-toast)', async ({
  page,
  utils,
}) => {
  // Same reload cost as the test above, plus a second emit-and-toast for the
  // sentinel.
  test.setTimeout(180000)
  const alertText = 'Playwright reload acked test'
  await runLog(
    page,
    `OpenC3::Logger.error("${alertText}", type: OpenC3::Logger::ALERT)`,
  )
  const toast = page.locator('[data-test=toast]', { hasText: alertText })
  await expect(toast).toBeVisible({ timeout: 20000 })

  // Acknowledge, then reload. The acked msg_id is persisted, so the alert must
  // not re-toast and must not reappear as unread in the menu.
  await toast.getByRole('button', { name: 'Acknowledge' }).click()
  await expect(toast).toBeHidden()

  await reloadAndWaitForApp(page)

  // Emit a fresh sentinel alert after the reload. Once its toast appears we
  // know the stream reconnected and replayed history, so the acked alert has
  // had its chance to (wrongly) re-toast.
  const sentinelText = 'Playwright reload acked sentinel'
  await runLog(
    page,
    `OpenC3::Logger.error("${sentinelText}", type: OpenC3::Logger::ALERT)`,
  )
  const sentinel = page.locator('[data-test=toast]', { hasText: sentinelText })
  await expect(sentinel).toBeVisible({ timeout: 20000 })

  // The acked alert must not have re-toasted.
  await expect(toast).toHaveCount(0)

  // Ack the sentinel so it doesn't leak into later shared-context tests.
  await sentinel.getByRole('button', { name: 'Acknowledge' }).click()
  await expect(sentinel).toBeHidden()

  await page.locator('[data-test=notifications]').click()
  await expect(
    menuRow(page, alertText).locator('[data-test=ack-notification]'),
  ).toHaveCount(0)
})

test('turning off Show alerts dismisses existing toasts and suppresses new ones', async ({
  page,
  utils,
}) => {
  const firstText = 'Playwright master toggle existing'
  await runLog(
    page,
    `OpenC3::Logger.error("${firstText}", type: OpenC3::Logger::ALERT)`,
  )
  const firstToast = page.locator('[data-test=toast]', { hasText: firstText })
  await expect(firstToast).toBeVisible({ timeout: 20000 })

  // Turning the master "Show alerts" toggle off dismisses all current toasts.
  await setSetting(page, 'show-alerts', false)
  await expect(firstToast).toBeHidden()

  // Dismissing the toast via the toggle must NOT acknowledge the alert - it
  // remains un-acked in the menu (its Ack button is still shown).
  await page.locator('[data-test=notifications]').click()
  await expect(
    menuRow(page, firstText).locator('[data-test=ack-notification]'),
  ).toBeVisible()
  await closeNotifications(page)

  // With the master toggle off, a new alert does not toast (still logged to
  // the menu).
  const secondText = 'Playwright master toggle new'
  await runLog(
    page,
    `OpenC3::Logger.error("${secondText}", type: OpenC3::Logger::ALERT)`,
  )
  // The new alert still logs to the menu (proves the client processed it)...
  await page.locator('[data-test=notifications]').click()
  await expect(menuRow(page, secondText)).toBeVisible()
  await closeNotifications(page)
  // ...but does not toast while the master toggle is off.
  await expect(
    page.locator('[data-test=toast]', { hasText: secondText }),
  ).toHaveCount(0)

  // Re-enable alerts so later shared-context tests start from defaults.
  await setSetting(page, 'show-alerts', true)
})

test('the alert popup position setting moves the toaster top or bottom', async ({
  page,
  utils,
}) => {
  const toaster = page.locator('[data-sonner-toaster]')

  // Emit an alert so the toaster is present in the DOM.
  const alertText = 'Playwright position test top'
  await runLog(
    page,
    `OpenC3::Logger.error("${alertText}", type: OpenC3::Logger::ALERT)`,
  )
  const toast = page.locator('[data-test=toast]', { hasText: alertText })
  await expect(toast).toBeVisible({ timeout: 20000 })

  // Default position is top.
  await expect(toaster).toHaveAttribute('data-y-position', 'top')

  // Switching to Bottom repositions the toaster.
  await setToastPosition(page, 'bottom')

  const alertText2 = 'Playwright position test bottom'
  await runLog(
    page,
    `OpenC3::Logger.error("${alertText2}", type: OpenC3::Logger::ALERT)`,
  )
  const toast2 = page.locator('[data-test=toast]', { hasText: alertText2 })
  await expect(toast2).toBeVisible({ timeout: 20000 })
  await expect(toaster).toHaveAttribute('data-y-position', 'bottom')
  await toast2.getByRole('button', { name: 'Acknowledge' }).click()
  await expect(toast2).toBeHidden()

  // And back to Top.
  await setToastPosition(page, 'top')
})
