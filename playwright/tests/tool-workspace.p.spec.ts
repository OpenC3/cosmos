/*
# Copyright 2026 OpenC3, Inc.
# All Rights Reserved.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
# See LICENSE.md for more details.
*/

import type { Page } from '@playwright/test'
import { test, expect } from './fixture'

test.use({
  toolPath: '/tools/packetviewer/INST/ADCS',
  toolName: 'Packet Viewer',
})

const panes = (page: Page) => page.locator('[data-tool-pane]')
const pane = (page: Page, id: number) =>
  page.locator(`[data-test=tool-pane-${id}]`)
const paneHeader = (page: Page, id: number) =>
  pane(page, id).locator('[data-test=tool-pane-header]')
const appBar = (page: Page) => page.locator('#openc3-menu')

// The fixture closes the nav drawer, so open it for the click
async function fromNav(page: Page, click: () => Promise<void>) {
  await page.locator('[data-test=nav-drawer-toggle]').click()
  await click()
  await page.locator('[data-test=nav-drawer-toggle]').click()
  await expect(page.locator('#openc3-nav-drawer')).not.toBeInViewport()
}

async function openBeside(page: Page, name: string) {
  const count = await panes(page).count()
  await fromNav(page, () =>
    page.locator(`[data-test=open-beside-${name}]`).click(),
  )
  await expect(panes(page)).toHaveCount(count + 1)
}

async function box(page: Page, id: number) {
  const bounds = await pane(page, id).boundingBox()
  expect(bounds).not.toBeNull()
  return bounds!
}

test('shows tools side by side with their own titles and menus', async ({
  page,
  utils,
}) => {
  await expect(appBar(page)).toContainText('Packet Viewer')
  await openBeside(page, 'limits-monitor')

  await expect(paneHeader(page, 1)).toContainText('Packet Viewer')
  await expect(paneHeader(page, 2)).toContainText('Limits Monitor')
  await expect(appBar(page)).not.toContainText('Packet Viewer')
  // Opening another tool doesn't reload the first
  await expect(pane(page, 1)).toContainText('ADCS')

  const [left, right] = [await box(page, 1), await box(page, 2)]
  expect(right.x).toBeGreaterThanOrEqual(left.x + left.width)
  expect(Math.abs(left.width - right.width)).toBeLessThan(2)
  expect(left.y).toBe(right.y)

  // The menu runs its own tool's command
  await page.locator('[data-test=packet-viewer-file]').click()
  await page.locator('[data-test=packet-viewer-file-options]').click()
  await expect(page.locator('.v-dialog')).toContainText('Refresh Interval')
})

test('resizes with the divider and keeps the layout on reload', async ({
  page,
  utils,
}) => {
  await openBeside(page, 'limits-monitor')
  const before = await box(page, 1)
  const divider = page.locator('[data-test=tool-divider]')
  const grip = (await divider.boundingBox())!
  await page.mouse.move(grip.x + grip.width / 2, grip.y + 200)
  await page.mouse.down()
  await page.mouse.move(grip.x + 200, grip.y + 200, { steps: 5 })
  await page.mouse.up()
  const after = await box(page, 1)
  expect(after.width - before.width).toBeGreaterThan(150)

  await page.reload()
  await expect(panes(page)).toHaveCount(2)
  await expect(paneHeader(page, 1)).toContainText('Packet Viewer')
  await expect(paneHeader(page, 2)).toContainText('Limits Monitor')
  // The nav drawer is open again, so compare each tool's share of the page
  const [left, right] = [await box(page, 1), await box(page, 2)]
  expect(left.width).toBeGreaterThan(right.width)

  await divider.focus()
  await page.keyboard.press('ArrowLeft')
  await expect
    .poll(async () => (await box(page, 1)).width)
    .toBeLessThan(left.width)
})

test('moves a tool by dragging its title bar', async ({ page, utils }) => {
  await openBeside(page, 'limits-monitor')
  const header = (await paneHeader(page, 2).boundingBox())!
  const target = await box(page, 1)
  await page.mouse.move(header.x + 6, header.y + header.height / 2)
  await page.mouse.down()
  await page.mouse.move(
    target.x + target.width / 2,
    target.y + target.height - 40,
    { steps: 8 },
  )
  await expect(page.locator('[data-test=tool-drop-area]')).toBeVisible()
  await page.mouse.up()

  const [top, bottom] = [await box(page, 1), await box(page, 2)]
  expect(bottom.y).toBeGreaterThanOrEqual(top.y + top.height)
  expect(bottom.x).toBe(top.x)
})

test('closes a tool and brings it back with the back button', async ({
  page,
  utils,
}) => {
  await openBeside(page, 'limits-monitor')
  await pane(page, 1).locator('[data-test=tool-pane-close]').click()
  await expect(panes(page)).toHaveCount(1)
  await expect(appBar(page)).toContainText('Limits Monitor')
  await expect(page).toHaveURL(/\/tools\/limitsmonitor$/)

  await page.goBack()
  await expect(panes(page)).toHaveCount(2)
  await expect(paneHeader(page, 1)).toContainText('Packet Viewer')
  await expect(paneHeader(page, 2)).toContainText('Limits Monitor')
})

test('opens tools from the nav in the active pane', async ({ page, utils }) => {
  await openBeside(page, 'limits-monitor')
  await paneHeader(page, 1).click()
  await fromNav(page, () =>
    page
      .locator('#openc3-nav-drawer')
      .getByText('Handbooks', { exact: true })
      .click(),
  )
  await expect(paneHeader(page, 1)).toContainText('Handbooks')
  await expect(paneHeader(page, 2)).toContainText('Limits Monitor')
})

test('runs two copies of a tool independently', async ({ page, utils }) => {
  await fromNav(page, () =>
    page
      .locator('#openc3-nav-drawer')
      .getByText('Telemetry Grapher', { exact: true })
      .click(),
  )
  await expect(appBar(page)).toContainText('Telemetry Grapher')
  await openBeside(page, 'telemetry-grapher')
  const graphs = (id: number) =>
    pane(page, id).locator('[data-test=close-graph-icon]')
  await expect(graphs(1)).toHaveCount(1)
  await expect(graphs(2)).toHaveCount(1)

  await paneHeader(page, 2)
    .locator('[data-test=telemetry-grapher-graph]')
    .click()
  await page.locator('[data-test=telemetry-grapher-graph-add-graph]').click()
  await expect(graphs(2)).toHaveCount(2)
  await expect(graphs(1)).toHaveCount(1)
})

test('shows the menus of a tool built before panes', async ({
  page,
  utils,
}) => {
  // Without supportsPanes on its mount, the tool runs in an iframe
  await page.route('**/tools/cmdsender/main.js', (route) =>
    route.fulfill({
      contentType: 'text/javascript',
      body: `
        import * as tool from './main.js?original'
        export const bootstrap = tool.bootstrap
        export const mount = (props) => tool.mount(props)
        export const unmount = tool.unmount
      `,
    }),
  )
  await openBeside(page, 'command-sender')
  await expect(paneHeader(page, 2)).toContainText('Command Sender')

  const frame = pane(page, 2).frameLocator('iframe')
  const menu = frame.locator('[data-test=command-sender-file]')
  await expect(menu).toBeVisible({ timeout: 20000 })
  // The pane has the title. A second one pushes the menus out of the bar.
  await expect(
    frame.locator('#openc3-menu').getByText('Command Sender'),
  ).toBeHidden()
  const bar = (await frame.locator('#openc3-app-toolbar').boundingBox())!
  const button = (await menu.boundingBox())!
  expect(button.y).toBeGreaterThanOrEqual(bar.y)
  expect(button.y + button.height).toBeLessThanOrEqual(bar.y + bar.height)

  // It selects a command, which the page's URL picks up
  await expect(page).toHaveURL(/pane2=\/tools\/cmdsender\/\w+/)
})
