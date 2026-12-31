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

import type { Browser, Page } from '@playwright/test'
import * as fs from 'node:fs'
import * as http from 'node:http'
import type { AddressInfo } from 'node:net'
import * as path from 'node:path'
import { toggleMenu, Utilities } from '../utilities'
import { ADMIN_STORAGE_STATE } from '../playwright.config'
import { expect, saveAuthState, test } from './fixture'

// A plugin built against Vuetify 3 keeps working in COSMOS on Vuetify 4. The
// gem is built by `./playwright.sh build-plugin` from the stock generators.
const plugin = 'openc3-cosmos-pw-vuetify3'
const pluginGem = `${plugin}-1.0.0.gem`

// One install serves every test in the file
test.describe.configure({ mode: 'serial' })

test.use({
  toolPath: '/tools/tlmviewer',
  toolName: 'Telemetry Viewer',
})

async function withPluginsPage(
  browser: Browser,
  baseURL: string | undefined,
  callback: (page: Page, known: Process[]) => Promise<void>,
) {
  const context = await browser.newContext({
    ...(baseURL && { baseURL }),
    storageState: ADMIN_STORAGE_STATE,
  })
  const page = await context.newPage()
  const known = processes(page)
  await page.goto('/tools/admin/plugins', { waitUntil: 'domcontentloaded' })
  const plugins = page.locator('[data-test=plugin-list]')
  // Enterprise ends a session after 30 idle minutes, and the utils fixture only
  // renews the one its own page uses
  const signin = page.getByText('Sign in to your account')
  await expect(signin.or(plugins)).toBeVisible({ timeout: 20000 })
  if (await signin.isVisible()) {
    await new Utilities(page).signIn('admin', 'admin')
    await saveAuthState(context, ADMIN_STORAGE_STATE)
  }
  // The demo is always installed, so its row means that the list has loaded
  await expect(plugins).toContainText('openc3-cosmos-demo')
  await callback(page, await known)
  await context.close()
}

type Process = { name: string; process_type: string; state: string }

// The next answer to the page's own polling that accept likes
async function processes(
  page: Page,
  accept: (list: Process[]) => boolean = () => true,
): Promise<Process[]> {
  const response = await page.waitForResponse(
    async (r) =>
      r.url().includes('/process_status/plugin_') &&
      accept(Object.values(await r.json())),
    { timeout: 60000 },
  )
  return Object.values(await response.json())
}

// Runs action and waits for the process it starts. The list keeps finished
// processes for 10 minutes, so an earlier run's would match by its text.
async function runProcess(
  page: Page,
  type: string,
  known: Process[],
  action: () => Promise<void>,
) {
  const names = known.map(({ name }) => name)
  const started = (list: Process[]) =>
    list.find((p) => p.process_type === type && !names.includes(p.name))
  const finished = processes(page, (list) => {
    const state = started(list)?.state
    return state !== undefined && state !== 'Running'
  })
  await action()
  expect(started(await finished)?.state).toBe('Complete')
}

async function uninstall(page: Page, known: Process[]) {
  const installed = page
    .locator('[data-test=plugin-list-item]')
    .filter({ hasText: plugin })
  if ((await installed.count()) === 0) return
  await runProcess(page, 'plugin_uninstall', known, async () => {
    await installed.locator('[data-test=plugin-actions]').click()
    await page.locator('[data-test=delete-plugin]').click()
    await page.locator('[data-test=confirm-dialog-delete]').click()
  })
  await expect(installed).toHaveCount(0)
}

test.beforeAll(async ({ browser, baseURL }) => {
  test.setTimeout(3 * 60 * 1000)
  await withPluginsPage(browser, baseURL, async (page, known) => {
    await uninstall(page, known)
    await runProcess(page, 'plugin_install', known, async () => {
      const [fileChooser] = await Promise.all([
        page.waitForEvent('filechooser'),
        page.getByRole('button', { name: 'Install From File' }).click(),
      ])
      await fileChooser.setFiles(`./${plugin}/${pluginGem}`)
      await page.locator('data-test=edit-submit').click()
    })
  })
})

test.afterAll(async ({ browser, baseURL }) => {
  test.setTimeout(2 * 60 * 1000)
  await withPluginsPage(browser, baseURL, uninstall)
})

test.beforeEach(({ page }) => {
  page.on('pageerror', (exception) => {
    throw exception
  })
})

async function newScreen(page: Page, name: string, lines: string[]) {
  await page.locator('[data-test="new-screen"]').click()
  await page.locator('[data-test="new-screen-target"]').click()
  await page.getByRole('option', { name: 'INST', exact: true }).click()
  await expect(page.getByRole('listbox')).not.toBeVisible()
  await page.locator('[data-test="new-screen-name"] input').fill(name)
  await page.getByRole('button', { name: 'Save' }).click()
  await expect(
    page.locator(`[data-test=screen-toolbar]:has-text("INST ${name}")`),
  ).toBeVisible()
  await page.locator('[data-test=edit-screen-icon]').click()
  await page.locator('[role=dialog] textarea').first().fill(lines.join('\n'))
  await page.locator('[data-test="edit-screen-save"]').click()
}

async function deleteScreen(page: Page) {
  await page.locator('[data-test=edit-screen-icon]').click()
  await page.locator('[data-test=delete-screen-icon]').click()
  await page.getByRole('button', { name: 'Delete' }).click()
}

test('a Vuetify 3 tool runs in the Vuetify 4 shell', async ({
  page,
  utils,
}) => {
  await page.goto('/tools/pwvuetify3')
  // Vuetify 3's own button spacing: Vuetify 4 has 0.1px
  const button = page.getByRole('button', { name: 'Send Command' })
  await expect(button).toHaveCSS('letter-spacing', '1.25px')

  const file = page.getByRole('button', { name: 'File' })
  const command = page
    .getByText('Send Command', { exact: true })
    .filter({ visible: true })
  await toggleMenu(file)
  await expect(command).toHaveCount(2)
  await toggleMenu(file)
  await expect(command).toHaveCount(1)

  // Going to a stock tool from the menu keeps the Vuetify 3 styles loaded
  await page.getByRole('link', { name: 'Command Sender' }).click()
  const send = page.locator('[data-test="select-send"]')
  await expect(send).toHaveCSS('letter-spacing', '0.114286px')
})

test('a Vuetify 3 widget draws with its own Vuetify', async ({
  page,
  utils,
}) => {
  const screen = `RUNTIME${Date.now() % 100000}`
  await newScreen(page, screen, [
    'SCREEN AUTO AUTO 1.0',
    'PWVUETIFY3 INST HEALTH_STATUS TEMP1',
    'VALUE INST HEALTH_STATUS TEMP1',
  ])
  const values = page.locator('[data-test=value]')
  await expect(values).toHaveCount(2)
  // Which runtime draws each one, and so whose styles apply to it
  for (const [index, runtime] of [
    'vue3-vuetify3-v1',
    'vue3-vuetify4-v1',
  ].entries()) {
    const value = values.nth(index)
    await expect(value.locator('input')).toHaveValue(/^-?\d+\.\d+/)
    expect(
      await value.evaluate((element) => element.closest('.o3rt')?.className),
    ).toContain(`o3rt-${runtime}`)
  }
  await deleteScreen(page)
})

test("a widget's dialog keeps its own Vuetify", async ({ page, utils }) => {
  const screen = `RUNTIME${Date.now() % 100000}`
  // BIG is the demo's own widget, which stays on Vuetify 3
  await newScreen(page, screen, [
    'SCREEN AUTO AUTO 1.0',
    'BIG INST HEALTH_STATUS TEMP1',
    'VALUE INST HEALTH_STATUS TEMP2',
  ])
  const values = page.locator('[data-test=value]')
  await expect(values).toHaveCount(2)
  for (const [index, item, letterSpacing, runtime] of [
    [0, 'TEMP1', '0.225px', 'vue3-vuetify3-v1'],
    [1, 'TEMP2', 'normal', 'vue3-vuetify4-v1'],
  ] as const) {
    await values.nth(index).click({ button: 'right' })
    await page.getByText('Details', { exact: true }).click()
    const dialog = page.getByRole('dialog')
    const title = dialog.getByText(`INST HEALTH_STATUS ${item}`)
    await expect(title).toBeVisible()
    await expect(title).toHaveCSS('letter-spacing', letterSpacing)
    expect(
      await title.evaluate((element) => element.closest('.o3rt')?.className),
    ).toContain(`o3rt-${runtime}`)
    await page.keyboard.press('Escape')
    await expect(dialog).toHaveCount(0)
  }
  await deleteScreen(page)
})

test('changing the theme changes both runtimes', async ({ page, utils }) => {
  const screen = `RUNTIME${Date.now() % 100000}`
  await newScreen(page, screen, [
    'SCREEN AUTO AUTO 1.0',
    'BIG INST HEALTH_STATUS TEMP1',
    'VALUE INST HEALTH_STATUS TEMP2',
  ])
  const values = page.locator('[data-test=value]')
  await expect(values).toHaveCount(2)
  const surfaces = () =>
    values.evaluateAll((elements) =>
      elements.map((element) =>
        getComputedStyle(element).getPropertyValue('--v-theme-surface'),
      ),
    )
  const [before, other] = await surfaces()
  expect(before).toBeTruthy()
  expect(other).toBe(before)

  // What the shell does with the theme setting, which every other test shares
  await page.evaluate(() => {
    document.documentElement.dataset.openc3Theme = 'cosmosDarkEmerald'
  })
  await expect.poll(async () => (await surfaces())[0]).not.toBe(before)
  const [vuetify3, vuetify4] = await surfaces()
  expect(vuetify4).toBe(vuetify3)
  await deleteScreen(page)
})

test('the navigation icons stay when the theme changes', async ({
  page,
  utils,
}) => {
  const icon = page.locator('nav rux-icon').first()
  await expect(icon).toBeVisible()
  await page.evaluate(() => {
    document.documentElement.dataset.openc3Theme = 'cosmosDarkEmerald'
  })
  await expect(icon).toHaveClass(/cosmosDarkEmerald/)
  await expect(icon).toBeVisible()
})

test('a Vuetify 3 panel shows on a dashboard', async ({ page, utils }) => {
  await page.goto('/tools/dashboards')
  const name = `RUNTIME${Date.now() % 100000}`
  await page.getByRole('button', { name: 'File' }).click()
  await page.getByText('New Dashboard', { exact: true }).click()
  await page.locator('[data-test="dashboard-dialog-target"]').click()
  await page.getByRole('option', { name: 'INST', exact: true }).click()
  await page.locator('[data-test="dashboard-dialog-name"] input').fill(name)
  await page.locator('[data-test="dashboard-dialog-submit"]').click()
  await page.locator('[data-test="dashboard-code-btn"]').click()
  await page
    .locator('[data-test="dashboard-code"] textarea')
    .fill(
      [
        'DASHBOARD "Runtimes"',
        'PANEL PWVUETIFY3 0 0 3 3 "Vuetify 3"',
        '  ITEM INST HEALTH_STATUS TEMP1',
        'END',
      ].join('\n'),
    )
  await page.locator('[data-test="code-dialog"]').getByLabel('Close').click()
  const panel = page
    .locator('[data-test="dashboard-panel"]')
    .filter({ hasText: 'Vuetify 3' })
  await expect(panel).toContainText(/TEMP1\s*-?\d+\.\d+/)

  await page.getByRole('button', { name: 'File' }).click()
  await page.getByText('Delete Dashboard', { exact: true }).click()
  await page.getByRole('button', { name: 'Delete', exact: true }).click()
  await expect(page.locator('[data-test="dashboard-title"]')).toHaveCount(0)
})

// Local development (custom tools guide): an import map override makes COSMOS
// load a plugin from the developer's own server
async function withServer(
  handler: http.RequestListener,
  callback: (url: string) => Promise<void>,
) {
  const server = http.createServer(handler)
  await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', resolve))
  try {
    await callback(`http://localhost:${(server.address() as AddressInfo).port}`)
  } finally {
    server.closeAllConnections()
    server.close()
  }
}

async function override(page: Page, name: string, url: string) {
  await page.evaluate(
    ([key, value]) => localStorage.setItem(key!, value!),
    [`import-map-override:${name}`, url],
  )
}

test('a local build of a Vuetify 3 tool and widget gets Vuetify 3', async ({
  page,
  utils,
}) => {
  const requests: string[] = []
  const serve: http.RequestListener = (request, response) => {
    requests.push(request.url!)
    const root = path.resolve(plugin)
    const file = path.resolve(root, `.${request.url}`)
    response.setHeader('Access-Control-Allow-Origin', '*')
    if (!file.startsWith(root + path.sep) || !fs.existsSync(file)) {
      response.writeHead(404).end()
      return
    }
    response.setHeader(
      'Content-Type',
      file.endsWith('.json') ? 'application/json' : 'text/javascript',
    )
    response.end(fs.readFileSync(file))
  }
  await withServer(serve, async (url) => {
    const tool = '/tools/pwvuetify3/main.js'
    const widget = '/tools/widgets/Pwvuetify3Widget/Pwvuetify3Widget.js'
    await override(page, '@openc3/tool-pwvuetify3', url + tool)
    // A widget's key can be a path or, as TlmViewer loads it, a full URL
    await override(page, new URL(widget, page.url()).href, url + widget)

    await page.goto('/tools/pwvuetify3')
    await expect(page.getByRole('button', { name: 'Send Command' })).toHaveCSS(
      'letter-spacing',
      '1.25px',
    )
    expect(requests).toContain(tool)

    await page.goto('/tools/tlmviewer')
    await newScreen(page, `RUNTIME${Date.now() % 100000}`, [
      'SCREEN AUTO AUTO 1.0',
      'PWVUETIFY3 INST HEALTH_STATUS TEMP1',
    ])
    const value = page.locator('[data-test=value]')
    await expect(value).toBeVisible()
    expect(requests).toContain(widget)
    expect(
      await value.evaluate((element) => element.closest('.o3rt')?.className),
    ).toContain('o3rt-vue3-vuetify3-v1')
    await deleteScreen(page)
  })
})

test("COSMOS loads when an override's server doesn't answer", async ({
  page,
  utils,
}) => {
  const warnings: string[] = []
  page.on('console', (message) => {
    if (message.type() === 'warning') warnings.push(message.text())
  })
  const hang = () => {}
  await withServer(hang, async (url) => {
    await override(page, '@openc3/tool-pwvuetify3', `${url}/main.js`)
    await page.goto('/tools/cmdsender')
    await expect(page.locator('[data-test="select-send"]')).toBeVisible({
      timeout: 8000,
    })
  })
  expect(
    warnings.filter((text) => text.includes('@openc3/tool-pwvuetify3')),
  ).toHaveLength(1)
})

test('Safari 17.1 is told to update', async ({ browser }) => {
  test.skip(
    process.env.ENTERPRISE === '1',
    "Enterprise's shell has no browser check",
  )
  const context = await browser.newContext({
    userAgent:
      'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.1 Safari/605.1.15',
  })
  const page = await context.newPage()
  const messages: string[] = []
  page.on('dialog', async (dialog) => {
    messages.push(dialog.message())
    await dialog.accept()
  })
  await page.goto('/')
  await expect
    .poll(() => messages)
    .toEqual([expect.stringContaining('version 17.2 or later')])
  // Closing the message doesn't bring up another
  expect(messages).toHaveLength(1)
  await context.close()
})
