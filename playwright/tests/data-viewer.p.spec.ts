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
import { format, add, sub } from 'date-fns'
import { toggleMenu } from '../utilities'
import { TABLE_ROW } from '../locators'

test.use({
  toolPath: '/tools/dataviewer',
  toolName: 'Data Viewer',
})

async function addComponent(page, utils, target: string, packet: string) {
  await page.locator('[data-test=new-tab]').click()
  await utils.sleep(500) // wait for the component selector to be clickable
  await utils.selectTargetPacketItem(target, packet)
  await page.locator('[data-test=select-send]').click() // add the packet to the list
  await page.locator('[data-test=add-component]').click()
}

test('saves, opens, and resets the configuration', async ({ page, utils }) => {
  test.slow()
  await addComponent(page, utils, 'INST', 'ADCS')
  await page.locator('[data-test="tab"]').click({
    button: 'right',
  })
  await page.locator('[data-test="context-menu-rename"]').click()
  await page.locator('[data-test="rename-tab-input"] input').fill('Test1')
  await page.locator('[data-test="rename"]').click()
  await expect(page.getByRole('tab', { name: 'Test1' })).toBeVisible()
  // Change a display setting
  await page.locator('[data-test=history-component-open-settings]').click()
  await expect(page.locator('[data-test=display-settings-card]')).toBeVisible()
  await page
    .locator('[data-test=history-component-settings-history] input')
    .fill('200')
  await page.locator('#openc3-menu >> text=Data Viewer').click({ force: true })

  // Add a new component with a different type
  await page.locator('[data-test=new-tab]').click()
  await page.locator('[data-test=select-component]').click()
  await page.getByRole('option', { name: 'Current Time' }).click()
  await utils.sleep(100) // Wait for TPI chooser to be clickable
  await utils.selectTargetPacketItem('INST', 'HEALTH_STATUS')
  await page.locator('[data-test=select-send]').click() // add the packet to the list
  await page.locator('[data-test=add-component]').click()
  await page.locator('[data-test="tab"]').nth(1).click({
    button: 'right',
  })
  await page.locator('[data-test="context-menu-rename"]').click()
  await page.locator('[data-test="rename-tab-input"] input').fill('Test2')
  await page.locator('[data-test="rename"]').click()
  await expect(page.getByRole('tab', { name: 'Test2' })).toBeVisible()

  await toggleMenu(page.locator('[data-test="data-viewer-file"]'))
  await page.locator('text=Save Configuration').click()
  await page
    .locator('[data-test="name-input-save-config-dialog"] input')
    .fill('playwright')
  await page.locator('button:has-text("Ok")').click()
  await expect(page.getByText(`Saved configurationplaywright`)).toBeVisible()
  // Saving the config shows a toast banner that auto-hides after ~5s, so its
  // Dismiss button can disappear (or be briefly covered by a transitioning
  // toast) before the click lands. Tolerate it already being gone, then make
  // sure no toast remains over the page before continuing.
  await page
    .getByRole('button', { name: 'Dismiss' })
    .click({ timeout: 5000 })
    .catch(() => {})

  // Open the config
  await toggleMenu(page.locator('[data-test="data-viewer-file"]'))
  await page.locator('text=Open Configuration').click()
  await page.locator(`td:has-text("playwright")`).click()
  await page.locator('button:has-text("Ok")').click()
  // Opening the config shows a toast banner that auto-hides after ~5s, so its
  // Dismiss button can disappear (or be briefly covered by a transitioning
  // toast) before the click lands. Tolerate it already being gone, then make
  // sure no toast remains over the page before continuing.
  await page
    .getByRole('button', { name: 'Dismiss' })
    .click({ timeout: 5000 })
    .catch(() => {})
  await expect(page.getByRole('button', { name: 'Dismiss' })).toBeHidden({
    timeout: 10000,
  })

  // Verify the config
  await expect(page.getByText('Current Time:')).toBeVisible()
  await page.getByRole('tab', { name: 'Test2' }).getByRole('button').click()
  await expect(page.getByText('COSMOS Packet Raw/Decom')).toBeVisible()
  // Verify display setting
  await page.locator('[data-test=history-component-open-settings]').click()
  await expect(page.locator('[data-test=display-settings-card]')).toBeVisible()
  await expect(
    page.locator('[data-test=history-component-settings-history] input'),
  ).toHaveValue('200')
  await page.locator('#openc3-menu >> text=Data Viewer').click({ force: true })
  await expect(
    page.locator('[data-test=display-settings-card]'),
  ).not.toBeVisible()

  // Reset this test configuration
  await toggleMenu(page.locator('[data-test=data-viewer-file]'))
  await page.locator('text=Reset Configuration').click()
  await expect(page.getByText("You're not viewing any packets")).toBeVisible()

  // Delete this test configuration
  await toggleMenu(page.locator('[data-test="data-viewer-file"]'))
  await page.locator('text=Open Configuration').click()
  await page
    .locator(`tr:has-text("playwright") [data-test=item-delete]`)
    .click()
  await page.locator('button:has-text("Delete")').click()
  await page.locator('[data-test=open-config-cancel-btn]').click()
})

test('adds a raw packet to a new tab', async ({ page, utils }) => {
  await addComponent(page, utils, 'INST', 'ADCS')
  await page.locator('[data-test=start-button]').click()
  await expect(
    page.locator('[data-test=history-component-text-area] textarea'),
  ).toHaveValue(/Received seconds:/)
  await expect(
    page.locator('[data-test=history-component-text-area] textarea'),
  ).toHaveValue(/00000010:/)
  await expect(
    page.locator('[data-test=history-component-text-area] textarea'),
  ).toHaveValue(/00000020:/)
})

test('adds a decom packet to a new tab', async ({ page, utils }) => {
  await page.locator('[data-test=new-tab]').click()
  await utils.selectTargetPacketItem('INST', 'ADCS')
  await page.locator('label:has-text("Decom")').click()
  await page.locator('[data-test=add-packet-value-type]').click()
  await page.getByRole('option', { name: 'CONVERTED' }).click()
  await page.locator('[data-test=select-send]').click() // add the packet to the list
  await page.locator('[data-test=add-component]').click()
  await page.locator('[data-test=start-button]').click()
  await expect(
    page.locator('[data-test=history-component-text-area] textarea'),
  ).toHaveValue(/POSX:/)
  await expect(
    page.locator('[data-test=history-component-text-area] textarea'),
  ).toHaveValue(/POSY:/)
  await expect(
    page.locator('[data-test=history-component-text-area] textarea'),
  ).toHaveValue(/POSZ:/)
  await expect(
    page.locator('[data-test=history-component-text-area] textarea'),
  ).not.toHaveValue(/00000010:/)
})

test('adds a custom component to a new tab', async ({ page, utils }) => {
  await page.locator('[data-test=new-tab]').click()
  await page.locator('[data-test="select-component"]').click()
  await page.getByText('Quaternion').click()
  await expect(
    page.getByRole('option').getByText('Quaternion'),
  ).not.toBeVisible()
  await utils.selectTargetPacketItem('INST', 'ADCS')
  await page.locator('label:has-text("Decom")').click()
  await page.locator('[data-test=select-send]').click() // add the packet to the list
  await page.locator('[data-test=add-component]').click()

  await page.locator('[data-test=start-button]').click()
  await expect(
    page.locator('[data-test=history-component-text-area] textarea'),
  ).toHaveValue(/(.*\n)+Magnitude:.*/)
  await page
    .locator('[data-test=history-component-search] input')
    .fill('Magnitude:')
  await expect(
    page.locator('[data-test=history-component-text-area] textarea'),
  ).toHaveValue(/^Magnitude:.*$/)
})

test('renames a tab', async ({ page, utils }) => {
  await addComponent(page, utils, 'INST', 'ADCS')
  await page.locator('[data-test=tab]').click({ button: 'right' })
  await page.locator('[data-test=context-menu-rename] > div').click()
  await page
    .locator('[data-test=rename-tab-input] input')
    .fill('Testing tab name')
  await page.locator('[data-test=rename]').click()
  await expect(page.getByRole('tab')).toHaveText('Testing tab name')
  await page.locator('[data-test=tab]').click({ button: 'right' })
  await page.locator('[data-test=context-menu-rename] > div').click()
  await page.locator('[data-test=rename-tab-input] input').fill('Cancel this')
  await page.locator('[data-test=cancel-rename]').click()
  await expect(page.getByRole('tab')).toHaveText('Testing tab name')
})

test('deletes a component and tab', async ({ page, utils }) => {
  await addComponent(page, utils, 'INST', 'ADCS')
  await expect(
    page.getByRole('tab', { name: 'INST ADCS [ RAW ]' }),
  ).toBeVisible()
  await page
    .getByRole('tab', { name: 'INST ADCS [ RAW ]' })
    .getByRole('button')
    .click()
  await expect(page.getByText("You're not viewing any packets")).toBeVisible()
})

test('controls playback', async ({ page, utils }) => {
  await addComponent(page, utils, 'INST', 'ADCS')
  await page.locator('[data-test=start-button]').click()
  await utils.sleep(1000) // Allow a few packets to come in
  await page.locator('[data-test=history-component-play-pause]').click()
  await utils.sleep(500) // Ensure it's stopped and draws the last packet contents
  let content: string = await page
    .locator('[data-test=history-component-text-area] textarea')
    .inputValue()
  // Step back and forth
  await page.getByLabel('prepended action').click()
  await expect(
    page.locator('[data-test=history-component-text-area] textarea'),
  ).not.toHaveValue(content)
  await page.getByLabel('appended action').click()
  await expect(
    page.locator('[data-test=history-component-text-area] textarea'),
  ).toHaveValue(content)
  // Resume
  await page.locator('[data-test=history-component-play-pause]').click()
  await expect(
    page.locator('[data-test=history-component-text-area] textarea'),
  ).not.toHaveValue(content)
  // Stop
  await page.locator('[data-test="stop-button"]').click()
  await utils.sleep(500) // Ensure it's stopped and draws the last packet contents
  content = await page
    .locator('[data-test=history-component-text-area] textarea')
    .inputValue()
  await utils.sleep(500) // Wait for potential changes
  await expect(
    page.locator('[data-test=history-component-text-area] textarea'),
  ).toHaveValue(content)
})

test('changes display settings', async ({ page, utils }) => {
  test.slow()
  await addComponent(page, utils, 'INST', 'ADCS')
  await page.locator('[data-test=start-button]').click()
  await utils.sleep(1000) // Allow a few packets to come in
  await page.locator('[data-test=history-component-open-settings]').click()
  await expect(page.locator('[data-test=display-settings-card]')).toBeVisible()
  // Both times are shown by default
  await expect(
    page.locator('[data-test=history-component-text-area] textarea'),
  ).toHaveValue(/Packet seconds:(.*\n)+.*Received seconds:/)
  await page.getByText('Show packet time').click()
  await expect(
    page.locator('[data-test=history-component-text-area] textarea'),
  ).not.toHaveValue(/Packet seconds:/)
  await expect(
    page.locator('[data-test=history-component-text-area] textarea'),
  ).toHaveValue(/Received seconds:/)
  await page.getByText('Show received time').click()
  await expect(
    page.locator('[data-test=history-component-text-area] textarea'),
  ).not.toHaveValue(/(Received seconds:|\*{44})/)
  await page.getByText('Show packet time').click()
  await page.getByText('Show received time').click()
  await expect(
    page.locator('[data-test=history-component-text-area] textarea'),
  ).toHaveValue(/Packet seconds:(.*\n)+.*Received seconds:/)
  await page.getByText('Show ASCII').click()
  await expect(
    page.locator('[data-test=history-component-text-area] textarea'),
  ).toHaveValue(
    /(\s\w\w){16}\s?(?!\s)/, // per https://regex101.com/
  )
  await page.getByText('Show ASCII').click()
  await expect(
    page.locator('[data-test=history-component-text-area] textarea'),
  ).toHaveValue(
    /(\s\w\w){16}\s{4}\S*/, // per https://regex101.com/
  )
  await page.getByText('Show line address').click()
  await expect(
    page.locator('[data-test=history-component-text-area] textarea'),
  ).not.toHaveValue(/00000000:/)
  await page.getByText('Show line address').click()
  await expect(
    page.locator('[data-test=history-component-text-area] textarea'),
  ).toHaveValue(/00000000:/)
  await page
    .locator('[data-test=history-component-settings-num-bytes] input')
    .fill('8')
  await expect(
    page.locator('[data-test=history-component-text-area] textarea'),
  ).toHaveValue(
    /(\s\w\w){8}\s{4}\S*/, // per https://regex101.com/
  )

  await expect(
    page.locator('[data-test=history-component-text-area] textarea'),
  ).not.toHaveValue(/Received seconds:(.*\n)+.*Received seconds:/)
  await page
    .locator('[data-test=history-component-settings-num-packets] input')
    .fill('2')
  await expect(
    page.locator('[data-test=history-component-text-area] textarea'),
  ).toHaveValue(
    /Received seconds:(.*\n)+.*Received seconds:/, // per https://regex101.com/
  )
})

test('downloads a file', async ({ page, utils }) => {
  await addComponent(page, utils, 'INST', 'ADCS')
  await page.locator('[data-test=start-button]').click()
  await utils.sleep(1000) // Allow a few packets to come in
  await page.locator('[data-test=history-component-play-pause]').click()

  const textarea = await page
    .locator('[data-test=history-component-text-area] textarea')
    .inputValue()
  await utils.download(
    page,
    '[data-test=history-component-download]',
    function (contents) {
      expect(contents).toEqual(textarea)
    },
  )
})

test('validates start and end time inputs', async ({ page, utils }) => {
  // validate start date
  await page.locator('[data-test=start-date] input').fill('')
  await expect(page.getByText('Required')).toBeVisible()
  // Even though the format is mm/dd/yyyy we enter the date like yyyy-mm-dd
  await page.locator('[data-test=start-date] input').fill('2020-01-01')
  await expect(page.getByText('Required')).not.toBeVisible()
  await expect(page.getByText('Invalid')).not.toBeVisible()
  // validate start time
  await page.locator('[data-test=start-time] input').fill('')
  await expect(page.getByText('Required')).toBeVisible()
  await page.locator('[data-test=start-time] input').fill('12:15:15')
  await page.keyboard.press('Tab') // Move focus to trigger validation
  await expect(page.getByText('Required')).not.toBeVisible()
  await expect(page.getByText('Invalid')).not.toBeVisible()

  // validate end date
  await page.locator('[data-test=end-date] input').fill('')
  // end date is optional so no Required message
  await expect(page.getByText('Required')).not.toBeVisible()
  // Even though the format is mm/dd/yyyy we enter the date like yyyy-mm-dd
  await page.locator('[data-test=end-date] input').fill('2020-01-01')
  await expect(page.getByText('Invalid')).not.toBeVisible()
  // validate end time
  await page.locator('[data-test=end-time] input').fill('12:15:16')
  await page.keyboard.press('Tab') // Move focus to trigger validation
  await expect(page.getByText('Required')).not.toBeVisible()
  await expect(page.getByText('Invalid')).not.toBeVisible()
})

test('validates start and end time values', async ({ page, utils }) => {
  // validate future start date
  await page.locator('[data-test=start-date] input').fill('4000-01-01')
  await page.locator('[data-test=start-time] input').fill('12:15:15')
  await page.locator('[data-test=start-button]').click()
  await expect(
    page
      .getByRole('alert')
      .filter({ hasText: 'Start date/time is in the future!' }),
  ).toBeVisible()

  // validate start/end time equal to each other
  await page.locator('[data-test=start-date] input').fill('2020-01-01')
  await page.locator('[data-test=start-time] input').fill('12:15:15')
  await page.locator('[data-test=end-date] input').fill('2020-01-01')
  await page.locator('[data-test=end-time] input').fill('12:15:15')
  await page.locator('[data-test=start-button]').click()
  await expect(
    page
      .getByRole('alert')
      .filter({ hasText: 'Start date/time is equal to end date/time!' }),
  ).toBeVisible()

  // validate future end date
  await page.locator('[data-test=start-date] input').fill('2020-01-01')
  await page.locator('[data-test=start-time] input').fill('12:15:15')
  await page.locator('[data-test=end-date] input').fill('4000-01-01')
  await page.locator('[data-test=end-time] input').fill('12:15:15')
  await page.locator('[data-test=start-button]').click()
  await expect(
    page
      .getByRole('alert')
      .filter({
        hasText:
          'Note: End date/time is greater than current date/time. Data will continue to stream in real-time until 4000-01-01 12:15:15 is reached.',
      }),
  ).toBeVisible()
})

test('adds single packet item', async ({ page, utils }) => {
  await toggleMenu(page.locator('[data-test="data-viewer-file"]'))
  await page.getByText('Reset Configuration').click()

  await page.locator('[data-test="new-tab"]').click()
  await page.locator('[data-test="select-component"]').click()
  await page.getByText('COSMOS Item Value').click()
  await expect(
    page.getByRole('option').getByText('COSMOS Item Value'),
  ).not.toBeVisible()
  await utils.selectTargetPacketItem('INST', 'HEALTH_STATUS', 'TEMP1')
  await page.locator('button:has-text("Add Item")').click()
  await page.locator('[data-test=add-component]').click()
  await page.locator('[data-test="start-button"]').click()

  await expect(page.locator('[data-test=history-component-text-area] textarea'))
    // Create regular expression to match the line:
    // Packet Time: 2024-10-01T01:15:49.419Z  Received Time: 2024-10-01T01:15:49.420Z  TEMP1: -1.119 C
    .toHaveValue(
      /Packet Time: \d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z\s+Received Time: \d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z\s+TEMP1: .*\.\d{3} C/,
    )
})

test('edits an existing component', async ({ page, utils }) => {
  await toggleMenu(page.locator('[data-test="data-viewer-file"]'))
  await page.getByText('Reset Configuration').click()

  await page.locator('[data-test="new-tab"]').click()
  await page.locator('[data-test="select-component"]').click()
  await page.getByText('COSMOS Item Value').click()
  await expect(
    page.getByRole('option').getByText('COSMOS Item Value'),
  ).not.toBeVisible()
  await utils.selectTargetPacketItem('INST', 'HEALTH_STATUS', 'TEMP1')
  await page.locator('button:has-text("Add Item")').click()
  await page.locator('[data-test=add-component]').click()
  await expect(page.locator('[data-test=tab]')).toContainText(
    'INST HEALTH_STATUS TEMP1',
  )
  await page.locator('[data-test="start-button"]').click()
  const textarea = page.locator(
    '[data-test=history-component-text-area] textarea',
  )
  await expect(textarea).toHaveValue(/TEMP1: /)

  // Edit from the component's tab: swap TEMP1 for TEMP2
  await page.locator('[data-test=edit-component]').click()
  await expect(page.getByText('Edit Component')).toBeVisible()
  await expect(page.locator('[data-test=select-component]')).toContainText(
    'COSMOS Item Value',
  )
  await page.getByRole('button', { name: 'Delete Item' }).click()
  await utils.selectTargetPacketItem('INST', 'HEALTH_STATUS', 'TEMP2')
  await page.locator('button:has-text("Add Item")').click()
  await page.locator('[data-test=add-component]').click()

  // The default tab name follows the new item
  await expect(page.locator('[data-test=tab]')).toContainText(
    'INST HEALTH_STATUS TEMP2',
  )
  await expect(textarea).toHaveValue(/TEMP2: /)
  await expect(textarea).not.toHaveValue(/TEMP1: /)

  // Edit from the tab's context menu and switch to another item component.
  // Packet components aren't offered since they can't use the tab's items.
  await page.locator('[data-test=tab]').click({ button: 'right' })
  await page.locator('[data-test=context-menu-edit]').click()
  await page.locator('[data-test=select-component]').click()
  await expect(
    page.getByRole('option', { name: 'COSMOS Packet Raw/Decom' }),
  ).toHaveCount(0)
  await page.getByRole('option', { name: 'COSMOS Item Table' }).click()
  // The item list is kept
  await expect(
    page
      .locator('[role=dialog]')
      .getByRole('cell', { name: 'TEMP2', exact: true }),
  ).toBeVisible()
  await page.locator('[data-test=add-component]').click()
  await expect(page.locator('[data-test=tab]')).toContainText(
    'INST HEALTH_STATUS TEMP2',
  )
  await expect(page.locator('[data-test=item-table] thead th')).toHaveText([
    'PACKET TIME',
    'TEMP2',
  ])
  await expect(textarea).toHaveCount(0)
})

// Choose a component in the open Configure / Edit Component dialog
async function selectComponent(page, name: string) {
  await page.locator('[data-test="select-component"]').click()
  // getByRole as other tabs show the component name in their titles
  await page.getByRole('option', { name }).click()
  await expect(page.getByRole('option').getByText(name)).not.toBeVisible()
}

// Add a COSMOS Item Value tab with the given INST HEALTH_STATUS items
async function addItemValueTab(page, utils, items: string[]) {
  await page.locator('[data-test="new-tab"]').click()
  await selectComponent(page, 'COSMOS Item Value')
  await addItems(page, utils, items)
  await page.locator('[data-test=add-component]').click()
}

// Wait for two new lines in a history text area so data already in flight
// when the subscription changed is out of the way, then check the newest
async function expectNewestLine(textarea, regex: RegExp) {
  const newestLine = async () => (await textarea.inputValue()).split('\n')[0]
  for (let i = 0; i < 2; i++) {
    const line = await newestLine()
    await expect.poll(newestLine).not.toEqual(line)
  }
  expect(await newestLine()).toMatch(regex)
}

test('edits a stopped component', async ({ page, utils }) => {
  await toggleMenu(page.locator('[data-test="data-viewer-file"]'))
  await page.getByText('Reset Configuration').click()
  await addItemValueTab(page, utils, ['TEMP1'])

  // A renamed tab keeps its name when its items change
  await page.locator('[data-test=tab]').click({ button: 'right' })
  await page.locator('[data-test=context-menu-rename] > div').click()
  await page.locator('[data-test=rename-tab-input] input').fill('Temperatures')
  await page.locator('[data-test=rename]').click()
  await expect(page.locator('[data-test=tab]')).toHaveText('Temperatures')
  await page.locator('[data-test=edit-component]').click()
  await page.getByRole('button', { name: 'Delete Item' }).click()
  await addItems(page, utils, ['TEMP2'])
  await page.locator('[data-test=add-component]').click()
  await expect(page.locator('[data-test=tab]')).toHaveText('Temperatures')

  // Cancel leaves the tab's items alone
  await page.locator('[data-test=edit-component]').click()
  await expect(
    page
      .locator('[role=dialog]')
      .getByRole('cell', { name: 'TEMP2', exact: true }),
  ).toBeVisible()
  await page.getByRole('button', { name: 'Delete Item' }).click()
  await expect(page.locator('[data-test=add-component]')).toBeDisabled()
  await page.locator('[data-test=cancel-component]').click()

  // Start subscribes to the items from the edit
  await page.locator('[data-test="start-button"]').click()
  const textarea = page.locator(
    '[data-test=history-component-text-area] textarea',
  )
  await expect(textarea).toHaveValue(/TEMP2: /)
  await expect(textarea).not.toHaveValue(/TEMP1: /)
})

test('switches a tab between items and packets', async ({ page, utils }) => {
  await toggleMenu(page.locator('[data-test="data-viewer-file"]'))
  await page.getByText('Reset Configuration').click()
  await addItemValueTab(page, utils, ['TEMP1'])
  await page.locator('[data-test="start-button"]').click()
  const textarea = page.locator(
    '[data-test=history-component-text-area] textarea',
  )
  await expect(textarea).toHaveValue(/TEMP1: /)

  // Deleting every item offers the packet components
  await page.locator('[data-test=edit-component]').click()
  await page.getByRole('button', { name: 'Delete Item' }).click()
  await selectComponent(page, 'COSMOS Packet Raw/Decom')
  await utils.addTargetPacketItem('INST', 'ADCS')

  // Once there's a packet only packet components are offered
  await page.locator('[data-test=select-component]').click()
  await expect(
    page.getByRole('option', { name: 'COSMOS Item Value' }),
  ).toHaveCount(0)
  await page.getByRole('option', { name: 'COSMOS Packet Raw/Decom' }).click()
  await page.locator('[data-test=add-component]').click()

  await expect(page.locator('[data-test=tab]')).toContainText(
    'INST ADCS [ RAW ]',
  )
  await expect(textarea).toHaveValue(/00000010:/)
  await expect(textarea).not.toHaveValue(/TEMP1: /)

  // And back from packets to items
  await page.locator('[data-test=edit-component]').click()
  await page.getByRole('button', { name: 'Delete Item' }).click()
  await selectComponent(page, 'COSMOS Item Table')
  await addItems(page, utils, ['TEMP2'])
  await page.locator('[data-test=add-component]').click()

  await expect(page.locator('[data-test=tab]')).toContainText(
    'INST HEALTH_STATUS TEMP2',
  )
  const table = page.locator('[data-test=item-table]')
  await expect(table.locator('thead th')).toHaveText(['PACKET TIME', 'TEMP2'])
  await expect(
    table.locator(TABLE_ROW).first().locator('td').nth(1),
  ).toHaveText(/.*\.\d{3} C/)
  await expect(textarea).toHaveCount(0)
})

// Editing a packet tab remounted its component, which emptied it, and the
// packets it kept weren't streamed again
test('keeps the shown packets when editing a packet tab', async ({
  page,
  utils,
}) => {
  await toggleMenu(page.locator('[data-test="data-viewer-file"]'))
  await page.getByText('Reset Configuration').click()
  await addComponent(page, utils, 'INST', 'HEALTH_STATUS')
  // Show every entry so the packets from before the edit stay on screen
  await page.locator('[data-test=history-component-open-settings]').click()
  await page
    .locator('[data-test=history-component-settings-history] input')
    .fill('1000')
  await page
    .locator('[data-test=history-component-settings-num-packets] input')
    .fill('1000')
  await page.keyboard.press('Escape')
  await page.locator('[data-test=start-button]').click()

  const textarea = page.locator(
    '[data-test=history-component-text-area] textarea',
  )
  await expect(textarea).toHaveValue(/Packet time: /)
  const entries = async () =>
    (await textarea.inputValue()).match(/Packet time: \S+/g) || []
  const before = await entries()

  await page.locator('[data-test=edit-component]').click()
  await utils.sleep(500) // wait for the packet chooser to be clickable
  await utils.selectTargetPacketItem('INST', 'ADCS')
  await page.locator('[data-test=select-send]').click()
  await page.locator('[data-test=add-component]').click()

  // ADCS arrives at 10Hz so it's streamed when the entries jump. The kept
  // packet's entries from before the edit remain.
  await expect
    .poll(async () => (await entries()).length)
    .toBeGreaterThan(before.length + 5)
  expect(await entries()).toEqual(expect.arrayContaining(before))
})

test('keeps streaming items shared with another tab', async ({
  page,
  utils,
}) => {
  await toggleMenu(page.locator('[data-test="data-viewer-file"]'))
  await page.getByText('Reset Configuration').click()
  await addItemValueTab(page, utils, ['TEMP1', 'TEMP2'])
  await addItemValueTab(page, utils, ['TEMP1', 'TEMP2'])
  await page.locator('[data-test="start-button"]').click()

  const tabs = page.locator('[data-test=tab]')
  // Every tab's component is rendered so index them by tab
  const textareas = page.locator(
    '[data-test=tab-panel] [data-test=history-component-text-area] textarea',
  )
  await expect(textareas.nth(1)).toHaveValue(/TEMP1: .*TEMP2: /)

  // Removing TEMP1 from the first tab keeps it streaming to the second
  await tabs.nth(0).click({ button: 'right' })
  await page.locator('[data-test=context-menu-edit]').click()
  await page
    .locator('[role=dialog] tr', {
      has: page.getByRole('cell', { name: 'TEMP1', exact: true }),
    })
    .getByRole('button', { name: 'Delete Item' })
    .click()
  await page.locator('[data-test=add-component]').click()
  await expect(tabs.nth(0)).toHaveText('INST HEALTH_STATUS TEMP2')
  await expect(textareas.nth(0)).toHaveValue(/TEMP2: /)
  await expect(textareas.nth(0)).not.toHaveValue(/TEMP1: /)
  await expectNewestLine(textareas.nth(1), /TEMP1: .*TEMP2: /)

  // Deleting the first tab keeps TEMP2 streaming to the second
  await tabs.nth(0).getByRole('button').click()
  await expect(tabs).toHaveCount(1)
  await expectNewestLine(textareas.first(), /TEMP1: .*TEMP2: /)
})

test('backfills an added item without replaying it into other tabs', async ({
  page,
  utils,
}) => {
  await toggleMenu(page.locator('[data-test="data-viewer-file"]'))
  await page.getByText('Reset Configuration').click()
  await chooseItemTable(page)
  await addItems(page, utils, ['TEMP1'])
  await page.locator('[data-test=add-component]').click()
  await chooseItemTable(page)
  await addItems(page, utils, ['TEMP2'])
  await page.locator('[data-test=add-component]').click()
  // The start time is when the page loaded so both tabs are backfilled
  await page.locator('[data-test="start-button"]').click()

  const tabs = page.locator('[data-test=tab]')
  // Every tab's component is rendered so index them by tab
  const windows = page.locator('[data-test=tab-panel]')
  // utils.download takes a selector string
  const download =
    '[data-test=tab-panel] >> nth=0 >> [data-test=item-table-download]'
  await tabs.nth(0).click()
  await expect
    .poll(() => windows.nth(0).locator(TABLE_ROW).count())
    .toBeGreaterThan(2)
  let oldest = ''
  await utils.download(page, download, function (contents) {
    oldest = contents.trim().split('\n').at(-1).split(',')[0]
  })

  // Adding TEMP1 to the second tab backfills it from the start time
  await tabs.nth(1).click({ button: 'right' })
  await page.locator('[data-test=context-menu-edit]').click()
  await addItems(page, utils, ['TEMP1'])
  await page.locator('[data-test=add-component]').click()
  await windows
    .nth(1)
    .locator('[data-test=item-table-search] input')
    .fill(oldest)
  const backfilled = windows.nth(1).locator(TABLE_ROW).first()
  await expect(backfilled.locator('td').nth(0)).toHaveText(oldest)
  await expect(backfilled.locator('td').nth(1)).not.toHaveText('')
  await expect(backfilled.locator('td').nth(2)).not.toHaveText('')

  // The first tab doesn't get the backfill again, which would put older rows
  // above the newer ones
  await tabs.nth(0).click()
  await utils.download(page, download, function (contents) {
    const times = contents
      .trim()
      .split('\n')
      .slice(1)
      .map((line) => line.split(',')[0])
    expect(times.at(-1)).toEqual(oldest)
    expect(times).toEqual([...new Set(times)].sort().reverse())
  })
})

test('selects data by packet time or received time', async ({
  page,
  utils,
}) => {
  const packetTime = new Date('2019-05-06T07:08:09Z')
  const receivedTime = new Date('2022-06-07T08:09:10Z')
  const offset = 1573 // OFFSET value which identifies the injected packet
  await utils.injectReceivedTimeMemdump(offset, packetTime, receivedTime)

  await toggleMenu(page.locator('[data-test="data-viewer-file"]'))
  await page.getByText('Reset Configuration').click()
  await page.locator('[data-test="new-tab"]').click()
  await page.locator('[data-test="select-component"]').click()
  await page.getByText('COSMOS Item Value').click()
  await expect(
    page.getByRole('option').getByText('COSMOS Item Value'),
  ).not.toBeVisible()
  await utils.selectTargetPacketItem('INST', 'MEMDUMP', 'OFFSET')
  await page.locator('button:has-text("Add Item")').click()
  await page.locator('[data-test=add-component]').click()

  // Stream 5s either side of the received time, entered in local time
  const start = sub(receivedTime, { seconds: 5 })
  const end = add(receivedTime, { seconds: 5 })
  await page
    .locator('[data-test=start-date] input')
    .fill(format(start, 'yyyy-MM-dd'))
  await page
    .locator('[data-test=start-time] input')
    .fill(format(start, 'HH:mm:ss'))
  await page
    .locator('[data-test=end-date] input')
    .fill(format(end, 'yyyy-MM-dd'))
  await page.locator('[data-test=end-time] input').fill(format(end, 'HH:mm:ss'))
  // The time picker only takes the typed time when it loses focus
  await page.locator('[data-test=end-time] input').press('Tab')
  const textarea = page.locator(
    '[data-test=history-component-text-area] textarea',
  )

  // Packet Time is the default and doesn't find the packet by its received
  // time. Checked first because restarting doesn't clear the history.
  await expect(
    page.locator('[data-test=packet-time-radio] input'),
  ).toBeChecked()
  await page.locator('[data-test="start-button"]').click()
  // The time type can't change while streaming
  await expect(
    page.locator('[data-test=received-time-radio] input'),
  ).toBeDisabled()
  await utils.sleep(5000) // Give the TSDB query time to return
  await expect(textarea).not.toHaveValue(new RegExp(`OFFSET: ${offset}`))
  await page.locator('[data-test="stop-button"]').click()

  // Received Time finds it, and both times are shown
  await page.locator('[data-test=received-time-radio]').click()
  await page.locator('[data-test="start-button"]').click()
  await expect(textarea).toHaveValue(
    new RegExp(
      `Packet Time: ${packetTime.toISOString()}\\s+Received Time: ${receivedTime.toISOString()}\\s+OFFSET: ${offset}`,
    ),
  )
  await page.locator('[data-test="stop-button"]').click()

  // Reset puts the time type back to packet time
  await toggleMenu(page.locator('[data-test="data-viewer-file"]'))
  await page.getByText('Reset Configuration').click()
  await expect(
    page.locator('[data-test=packet-time-radio] input'),
  ).toBeChecked()
})

test('selects raw packets by packet time', async ({ page, utils }) => {
  await toggleMenu(page.locator('[data-test="data-viewer-file"]'))
  await page.getByText('Reset Configuration').click()

  await page.locator('[data-test=received-time-radio]').click()
  await addComponent(page, utils, 'INST', 'ADCS')
  await page.locator('[data-test="start-button"]').click()
  await expect(
    page
      .getByRole('alert')
      .filter({ hasText: 'Raw packets are selected by packet time' }),
  ).toBeVisible()
  await expect(
    page.locator('[data-test=history-component-text-area] textarea'),
  ).toHaveValue(/00000010:/)
})

test('adds multiple packet items', async ({ page, utils }) => {
  await page.locator('[data-test="new-tab"]').click()
  await page.locator('[data-test="select-component"]').click()
  await page.getByText('COSMOS Item Value').click()
  await expect(
    page.getByRole('option').getByText('COSMOS Item Value'),
  ).not.toBeVisible()
  await utils.selectTargetPacketItem('INST', 'HEALTH_STATUS', 'TEMP3')
  await page.locator('button:has-text("Add Item")').click()
  await utils.selectTargetPacketItem('INST', 'HEALTH_STATUS', 'PACKET_TIME *')
  await page.locator('button:has-text("Add Item")').click()
  await page.locator('[data-test=add-component]').click()
  await page.locator('[data-test="start-button"]').click()

  await expect(page.locator('[data-test=history-component-text-area] textarea'))
    // Create regular expression to match the line:
    // Packet Time: 2024-10-01T02:12:42.419Z  Received Time: 2024-10-01T02:12:42.420Z  TEMP3: -20.785 C  PACKET_TIME: 2024-10-01 02:12:42 +0000
    .toHaveValue(
      /Time: \d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z\s+TEMP3: .*\.\d{3} C\s+PACKET_TIME: \d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}/,
    )
})

test('displays event message format', async ({ page, utils }) => {
  await toggleMenu(page.locator('[data-test="data-viewer-file"]'))
  await page.getByText('Reset Configuration').click()

  await page.locator('[data-test="new-tab"]').click()
  await page.locator('[data-test="select-component"]').click()
  await page.getByText('COSMOS Event Message').click()
  await expect(
    page.getByRole('option').getByText('COSMOS Event Message'),
  ).not.toBeVisible()
  await utils.selectTargetPacketItem('INST', 'HEALTH_STATUS', 'CCSDSVER')
  await page.locator('button:has-text("Add Item")').click()
  await page.locator('[data-test=add-component]').click()
  await page.locator('[data-test="start-button"]').click()

  await expect(page.locator('[data-test=history-component-text-area] textarea'))
    // Create regular expression to match the line:
    // Time: 2024-10-01T01:15:49.419Z  TEMP1: -1.119 C
    .toHaveValue(/\d*/)
  await expect(page.locator('[data-test=history-component-text-area] textarea'))
    // Create regular expression to match the line:
    // Time: 2024-10-01T01:15:49.419Z  TEMP1: -1.119 C
    .not.toHaveValue(
      /Time: \d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z\s+CCSDSVER: .*/,
    )
})

// Open the add component dialog with the COSMOS Item Table selected
async function chooseItemTable(page) {
  await page.locator('[data-test="new-tab"]').click()
  await selectComponent(page, 'COSMOS Item Table')
}

async function addItems(page, utils, items: string[]) {
  for (const item of items) {
    await utils.selectTargetPacketItem('INST', 'HEALTH_STATUS', item)
    await page.locator('button:has-text("Add Item")').click()
  }
}

test('keeps the create button visible with many items', async ({
  page,
  utils,
}) => {
  // A short window so a handful of items overflows the dialog
  await page.setViewportSize({ width: 1600, height: 600 })
  await chooseItemTable(page)
  await addItems(page, utils, [
    'TEMP1',
    'TEMP2',
    'TEMP3',
    'TEMP4',
    'GROUND1STATUS',
    'GROUND2STATUS',
    'CCSDSVER',
    'CCSDSTYPE',
  ])
  await expect(page.locator('[data-test=add-component]')).toBeInViewport()
  await page.locator('[data-test=add-component]').click()
  await expect(page.locator('[data-test=item-table]')).toBeVisible()
})

test('displays items in a table', async ({ page, utils }) => {
  await toggleMenu(page.locator('[data-test="data-viewer-file"]'))
  await page.getByText('Reset Configuration').click()

  await chooseItemTable(page)
  await addItems(page, utils, ['TEMP1', 'TEMP2'])
  await page.locator('[data-test=add-component]').click()
  await page.locator('[data-test="start-button"]').click()

  const table = page.locator('[data-test=item-table]')
  await expect(table.locator('thead th')).toHaveText([
    'PACKET TIME',
    'TEMP1',
    'TEMP2',
  ])
  // Each row is: PACKET TIME | TEMP1 | TEMP2
  const row = table.locator(TABLE_ROW).first()
  await expect(row.locator('td').nth(0)).toHaveText(
    /\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z/,
  )
  await expect(row.locator('td').nth(1)).toHaveText(/.*\.\d{3} C/)
  await expect(row.locator('td').nth(2)).toHaveText(/.*\.\d{3} C/)
  // A new row is added for each packet
  await expect.poll(() => table.locator(TABLE_ROW).count()).toBeGreaterThan(1)
})

// Send a command through the JSON-RPC API as the user signed in on this page
async function sendCmd(page, command: string) {
  const error = await page.evaluate(async (command) => {
    const response = await fetch('/openc3-api/api', {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json-rpc',
        Authorization: localStorage.openc3Token,
      },
      body: JSON.stringify({
        jsonrpc: '2.0',
        method: 'cmd',
        params: [command],
        id: 1,
        keyword_params: { scope: 'DEFAULT' },
      }),
    })
    return (await response.json()).error
  }, command)
  expect(error).toBeUndefined()
}

// Command items were subscribed to as telemetry, so they showed the values of
// a telemetry packet with the same names, or nothing when there wasn't one
test('displays command items in a table', async ({ page, utils }) => {
  await toggleMenu(page.locator('[data-test="data-viewer-file"]'))
  await page.getByText('Reset Configuration').click()

  await chooseItemTable(page)
  await page.locator('[data-test=command-packet-radio]').click()
  for (const item of ['DURATION', 'TEMP']) {
    await utils.selectTargetPacketItem('INST', 'COLLECT', item)
    await page.locator('button:has-text("Add Item")').click()
  }
  await page.locator('[data-test=add-component]').click()
  await page.locator('[data-test="start-button"]').click()

  const table = page.locator('[data-test=item-table]')
  await expect(table.locator('thead th')).toHaveText([
    'PACKET TIME',
    'DURATION',
    'TEMP',
  ])
  // No other test sends these durations so the rows are from these commands
  await sendCmd(page, 'INST COLLECT with TYPE NORMAL, DURATION 7.75, TEMP 12.5')
  await sendCmd(page, 'INST COLLECT with TYPE NORMAL, DURATION 3.25, TEMP 21.5')
  const rows = table.locator(TABLE_ROW)
  const first = rows.filter({
    has: page.getByRole('cell', { name: '7.75', exact: true }),
  })
  const second = rows.filter({
    has: page.getByRole('cell', { name: '3.25', exact: true }),
  })
  await expect(first.locator('td').nth(2)).toHaveText(/^12\.5/)
  await expect(second.locator('td').nth(2)).toHaveText(/^21\.5/)
})

test('displays only changed items in a table', async ({ page, utils }) => {
  await toggleMenu(page.locator('[data-test="data-viewer-file"]'))
  await page.getByText('Reset Configuration').click()

  await chooseItemTable(page)
  // CCSDSVER is always 0 which also checks that falsy values are displayed
  await page.locator('[data-test=add-packet-value-type]').click()
  await page.getByRole('option', { name: 'RAW', exact: true }).click()
  await addItems(page, utils, ['CCSDSVER'])
  await page.locator('[data-test=add-component]').click()
  await page.locator('[data-test="start-button"]').click()

  // Every packet is shown until only changes is turned on
  const rows = page.locator(`[data-test=item-table] ${TABLE_ROW}`)
  await expect(rows.first().locator('td').nth(1)).toHaveText('0')
  await expect.poll(() => rows.count()).toBeGreaterThan(2)

  // Turning on only changes also hides the rows already in the table.
  // The value never changes so only the first packet is shown.
  await page.locator('[data-test=item-table-only-changes] input').check()
  await expect(rows).toHaveCount(1)
  await expect(rows.first().locator('td').nth(1)).toHaveText('0')
  await utils.sleep(3000) // HEALTH_STATUS arrives at 1Hz
  await expect(rows).toHaveCount(1)

  // Turning off only changes shows every packet again
  await page.locator('[data-test=item-table-only-changes] input').uncheck()
  await expect.poll(() => rows.count()).toBeGreaterThan(4)

  // The first packet still shows once it's past the history buffer since
  // it's when the value was first seen
  await page.locator('[data-test=item-table-open-settings]').click()
  await page.locator('[data-test=item-table-settings-history] input').fill('2')
  await page.keyboard.press('Escape')
  await expect(rows).toHaveCount(2)
  await page.locator('[data-test=item-table-only-changes] input').check()
  await expect(rows).toHaveCount(1)
  await expect(rows.first().locator('td').nth(1)).toHaveText('0')
})

test('pauses, searches, and downloads an item table', async ({
  page,
  utils,
}) => {
  await toggleMenu(page.locator('[data-test="data-viewer-file"]'))
  await page.getByText('Reset Configuration').click()

  await chooseItemTable(page)
  await page.locator('[data-test=add-packet-value-type]').click()
  await page.getByRole('option', { name: 'CONVERTED', exact: true }).click()
  await addItems(page, utils, ['TEMP1'])
  // INST2 also has TEMP1 so both get a full name
  await utils.selectTargetPacketItem('INST2', 'HEALTH_STATUS', 'TEMP1')
  await page.locator('button:has-text("Add Item")').click()
  await page.locator('[data-test=add-component]').click()
  await page.locator('[data-test="start-button"]').click()

  const table = page.locator('[data-test=item-table]')
  await expect(table.locator('thead th')).toHaveText([
    'PACKET TIME',
    'INST HEALTH_STATUS TEMP1 (CONVERTED)',
    'INST2 HEALTH_STATUS TEMP1 (CONVERTED)',
  ])
  const rows = table.locator(TABLE_ROW)
  // Each packet only fills in its own items
  const instRow = rows.filter({
    has: page.locator('td:nth-child(2)', { hasText: /\d/ }),
  })
  await expect(instRow.first().locator('td').nth(2)).toHaveText('')
  const inst2Row = rows.filter({
    has: page.locator('td:nth-child(3)', { hasText: /\d/ }),
  })
  await expect(inst2Row.first().locator('td').nth(1)).toHaveText('')

  // Pausing stops new rows from being added. The table is virtual so only
  // the rows on screen are rendered: check the newest (top) row's time.
  const time = rows.first().locator('td').nth(0)
  await page.locator('[data-test=item-table-play-pause]').click()
  await expect(
    page.locator('[data-test=item-table-play-pause]'),
  ).toHaveAttribute('aria-label', 'Play')
  const pausedTime = await time.textContent()
  await utils.sleep(2000) // HEALTH_STATUS arrives at 1Hz
  await expect(time).toHaveText(pausedTime)
  // The time columns don't sort so the table keeps the download's order
  await table.locator('thead th').first().click()
  await expect(time).toHaveText(pausedTime)

  // The download has the rows in the table, newest first
  await utils.download(
    page,
    '[data-test=item-table-download]',
    function (contents) {
      const lines = contents.split('\n')
      expect(lines[0]).toEqual(
        'PACKET TIME,INST HEALTH_STATUS TEMP1 (CONVERTED),INST2 HEALTH_STATUS TEMP1 (CONVERTED)',
      )
      expect(lines.length).toBeGreaterThan(2)
      expect(lines[1]).toMatch(new RegExp(`^${pausedTime},`))
    },
  )

  // Searching matches any column
  const search = page.locator('[data-test=item-table-search] input')
  await search.fill(pausedTime)
  // Wait for the debounced search to filter out the other rows
  await expect
    .poll(async () => {
      const times = await rows.locator('td:first-child').allTextContents()
      return times.length > 0 && times.every((text) => text === pausedTime)
    })
    .toBe(true)
  await search.fill('NO MATCH')
  await expect(rows).toHaveCount(0)
  await search.fill('')
  await expect.poll(() => rows.count()).toBeGreaterThan(1)

  // Playing shows the rows that came in while paused
  await page.locator('[data-test=item-table-play-pause]').click()
  await expect(
    page.locator('[data-test=item-table-play-pause]'),
  ).toHaveAttribute('aria-label', 'Pause')
  await expect(time).not.toHaveText(pausedTime)
})

test('changes item table settings', async ({ page, utils }) => {
  await toggleMenu(page.locator('[data-test="data-viewer-file"]'))
  await page.getByText('Reset Configuration').click()

  await chooseItemTable(page)
  await addItems(page, utils, ['TEMP1'])
  await page.locator('[data-test=add-component]').click()
  await page.locator('[data-test="start-button"]').click()

  const table = page.locator('[data-test=item-table]')
  const rows = table.locator(TABLE_ROW)
  await expect.poll(() => rows.count()).toBeGreaterThan(1)

  await page.locator('[data-test=item-table-open-settings]').click()
  await page
    .locator('[data-test=item-table-settings-show-timestamp] input')
    .uncheck()
  await page
    .locator('[data-test=item-table-settings-show-received-time] input')
    .check()
  await expect(table.locator('thead th')).toHaveText(['RECEIVED TIME', 'TEMP1'])

  // Newest at the bottom puts the rows in time order
  await page
    .locator('[data-test=item-table-settings-newest-bottom] input')
    .check()
  await utils.sleep(1500) // Wait for another packet
  const times = await rows.locator('td:first-child').allTextContents()
  expect(times.length).toBeGreaterThan(1)
  expect([...times].sort()).toEqual(times)

  // An empty history buffer keeps the rows until it's filled in
  const history = page.locator('[data-test=item-table-settings-history] input')
  const count = await rows.count()
  await history.fill('')
  await expect(page.getByText('Required.')).toBeVisible()
  await utils.sleep(2000) // Wait for more packets
  expect(await rows.count()).toBeGreaterThan(count)
  await history.fill('3')
  await expect(page.getByText('Required.')).not.toBeVisible()
  await page.keyboard.press('Escape')
  await expect(rows).toHaveCount(3)
  // Rows beyond the history buffer are dropped
  await utils.sleep(2000)
  await expect(rows).toHaveCount(3)
})

test('hides items in an item table', async ({ page, utils }) => {
  await toggleMenu(page.locator('[data-test="data-viewer-file"]'))
  await page.getByText('Reset Configuration').click()

  await chooseItemTable(page)
  // CCSDSVER is always 0 and CCSDSSEQCNT changes with every packet
  await page.locator('[data-test=add-packet-value-type]').click()
  await page.getByRole('option', { name: 'RAW', exact: true }).click()
  await addItems(page, utils, ['CCSDSVER', 'CCSDSSEQCNT'])
  await page.locator('[data-test=add-component]').click()
  await page.locator('[data-test="start-button"]').click()

  const table = page.locator('[data-test=item-table]')
  const rows = table.locator(TABLE_ROW)
  await expect(table.locator('thead th')).toHaveText([
    'PACKET TIME',
    'CCSDSVER',
    'CCSDSSEQCNT',
  ])
  await expect.poll(() => rows.count()).toBeGreaterThan(1)

  // The time toggles stay in the settings and the items have their own menu
  await page.locator('[data-test=item-table-open-settings]').click()
  const showTimestamp = page.locator(
    '[data-test=item-table-settings-show-timestamp]',
  )
  await expect(showTimestamp).toBeVisible()
  await expect(
    page.locator('[data-test=item-table-settings-show-received-time]'),
  ).toBeVisible()
  const itemsMenu = page.locator('[data-test=item-table-settings-items-menu]')
  await expect(itemsMenu).not.toBeVisible()
  const showItems = page.locator('[data-test=item-table-settings-items]')
  await expect(showItems).toContainText('2 of 2')
  await showItems.click()
  // Only long lists have a filter
  await expect(itemsMenu).toBeVisible()
  await expect(
    page.locator('[data-test=item-table-settings-items-filter]'),
  ).not.toBeVisible()
  const showAll = itemsMenu.locator('[data-test=item-table-settings-items-all]')
  const seqcnt = itemsMenu.locator('[data-test=item-table-settings-item]', {
    hasText: 'CCSDSSEQCNT',
  })
  await expect(showAll.locator('input')).toBeChecked()
  await seqcnt.click()
  await expect(seqcnt.locator('input')).not.toBeChecked()
  await expect(showAll.locator('input')).toBeChecked({ indeterminate: true })
  await expect(table.locator('thead th')).toHaveText([
    'PACKET TIME',
    'CCSDSVER',
  ])
  await expect(showItems).toContainText('1 of 2')
  await expect(showTimestamp).toBeVisible()
  await page.keyboard.press('Escape')
  await expect(itemsMenu).not.toBeVisible()
  await page.keyboard.press('Escape')
  await expect(showTimestamp).not.toBeVisible()

  // Only show changes ignores the hidden item. CCSDSVER never changes so only
  // the first packet is shown.
  await page.locator('[data-test=item-table-only-changes] input').check()
  await expect(rows).toHaveCount(1)
  await expect(rows.first().locator('td')).toHaveCount(2)

  // The download leaves out the hidden item
  await utils.download(
    page,
    '[data-test=item-table-download]',
    function (contents) {
      expect(contents.split('\n')[0]).toEqual('PACKET TIME,CCSDSVER')
    },
  )

  // Showing the item again shows every packet since CCSDSSEQCNT changed
  await page.locator('[data-test=item-table-open-settings]').click()
  await showItems.click()
  await seqcnt.click()
  await expect(seqcnt.locator('input')).toBeChecked()
  await expect(table.locator('thead th')).toHaveText([
    'PACKET TIME',
    'CCSDSVER',
    'CCSDSSEQCNT',
  ])
  await expect(showItems).toContainText('2 of 2')
  await expect.poll(() => rows.count()).toBeGreaterThan(1)

  // Show all hides every item when they're all shown and shows them again
  await showAll.click()
  await expect(showAll.locator('input')).not.toBeChecked()
  await expect(table.locator('thead th')).toHaveText(['PACKET TIME'])
  await expect(showItems).toContainText('0 of 2')
  await showAll.click()
  await expect(showAll.locator('input')).toBeChecked()
  await expect(table.locator('thead th')).toHaveText([
    'PACKET TIME',
    'CCSDSVER',
    'CCSDSSEQCNT',
  ])
})

test('filters the items to show in an item table', async ({ page, utils }) => {
  await toggleMenu(page.locator('[data-test="data-viewer-file"]'))
  await page.getByText('Reset Configuration').click()

  await chooseItemTable(page)
  await page.locator('[data-test=add-packet-value-type]').click()
  await page.getByRole('option', { name: 'RAW', exact: true }).click()
  await addItems(page, utils, [
    'TEMP1',
    'TEMP2',
    'TEMP3',
    'TEMP4',
    'GROUND1STATUS',
    'GROUND2STATUS',
    'CCSDSVER',
    'CCSDSTYPE',
    'CCSDSSHF',
    'CCSDSAPID',
  ])
  // INST2 also has TEMP1 so both show where they're from
  await utils.selectTargetPacketItem('INST2', 'HEALTH_STATUS', 'TEMP1')
  await page.locator('button:has-text("Add Item")').click()
  await page.locator('[data-test=add-component]').click()

  await page.locator('[data-test=item-table-open-settings]').click()
  const showItems = page.locator('[data-test=item-table-settings-items]')
  await expect(showItems).toContainText('11 of 11')
  await showItems.click()
  const itemsMenu = page.locator('[data-test=item-table-settings-items-menu]')
  const items = itemsMenu.locator('[data-test=item-table-settings-item]')
  await expect(items).toHaveCount(11)
  await expect(items.filter({ hasText: 'TEMP1' })).toHaveText([
    'TEMP1INST HEALTH_STATUS (RAW)',
    'TEMP1INST2 HEALTH_STATUS (RAW)',
  ])

  // Show all only applies to the items matching the filter
  const filter = itemsMenu.locator(
    '[data-test=item-table-settings-items-filter] input',
  )
  const showAll = itemsMenu.locator('[data-test=item-table-settings-items-all]')
  await filter.fill('temp')
  await expect(items).toHaveCount(5)
  await showAll.click()
  await expect(showAll.locator('input')).not.toBeChecked()
  await expect(showItems).toContainText('6 of 11')
  await filter.fill('INST2')
  await expect(items).toHaveCount(1)
  await showAll.click()
  await expect(showItems).toContainText('7 of 11')
  const table = page.locator('[data-test=item-table]')
  await expect(table.locator('thead th')).toHaveText([
    'PACKET TIME',
    'GROUND1STATUS',
    'GROUND2STATUS',
    'CCSDSVER',
    'CCSDSTYPE',
    'CCSDSSHF',
    'CCSDSAPID',
    'INST2 HEALTH_STATUS TEMP1 (RAW)',
  ])

  await filter.fill('NO MATCH')
  await expect(items).toHaveCount(0)
  await expect(itemsMenu.getByText('No matching items')).toBeVisible()
  await filter.fill('')
  await expect(items).toHaveCount(11)
  await expect(showAll.locator('input')).toBeChecked({ indeterminate: true })
})

test('displays missing, null, and object values', async ({ page, utils }) => {
  // The received time is missing when the source doesn't have one, a value
  // can be null, and a derived item can return an object. None of these
  // happen with the demo items so rewrite the stream.
  await page.routeWebSocket(/\/openc3-api\/cable/, (ws) => {
    const server = ws.connectToServer()
    server.onMessage((message) => {
      const data = typeof message === 'string' && JSON.parse(message)
      if (Array.isArray(data?.message) && data.message[0]?.__type === 'ITEMS') {
        data.message.forEach((entry) => {
          delete entry.__received_time
          // Each tab's item keys start with the tab's ref
          Object.keys(entry).forEach((key) => {
            if (key.endsWith('__INST__HEALTH_STATUS__TEMP1__CONVERTED')) {
              entry[key] = null
            } else if (
              key.endsWith('__INST__HEALTH_STATUS__TEMP2__CONVERTED')
            ) {
              entry[key] = { units: 'C', value: 1.5 }
            } else if (
              key.endsWith('__INST__HEALTH_STATUS__TEMP3__CONVERTED')
            ) {
              entry[key] = 'A\rB'
            }
          })
        })
        ws.send(JSON.stringify(data))
      } else {
        ws.send(message)
      }
    })
  })
  await page.reload()

  await chooseItemTable(page)
  await page.locator('[data-test=add-packet-value-type]').click()
  await page.getByRole('option', { name: 'CONVERTED', exact: true }).click()
  await addItems(page, utils, ['TEMP1', 'TEMP2', 'TEMP3'])
  await page.locator('[data-test=add-component]').click()
  await page.locator('[data-test="start-button"]').click()

  await page.locator('[data-test=item-table-open-settings]').click()
  await page
    .locator('[data-test=item-table-settings-show-received-time] input')
    .check()
  await page.keyboard.press('Escape')

  const table = page.locator('[data-test=item-table]')
  await expect(table.locator('thead th')).toHaveText([
    'PACKET TIME',
    'RECEIVED TIME',
    'TEMP1',
    'TEMP2',
    'TEMP3',
  ])
  // Each row is: PACKET TIME | RECEIVED TIME | TEMP1 | TEMP2 | TEMP3
  const row = table.locator(TABLE_ROW).first()
  await expect(row.locator('td').nth(0)).toHaveText(/\d{4}-\d{2}-\d{2}T/)
  await expect(row.locator('td').nth(1)).toHaveText('')
  await expect(row.locator('td').nth(2)).toHaveText('')
  await expect(row.locator('td').nth(3)).toHaveText('{"units":"C","value":1.5}')

  // Fields with quotes, commas, and line breaks are quoted in the download
  await page.locator('[data-test=item-table-play-pause]').click()
  await utils.download(
    page,
    '[data-test=item-table-download]',
    function (contents) {
      const lines = contents.split('\n')
      expect(lines[0]).toEqual('PACKET TIME,RECEIVED TIME,TEMP1,TEMP2,TEMP3')
      expect(lines[1]).toMatch(
        /^[^,]+,,,"{""units"":""C"",""value"":1.5}","A\rB"$/,
      )
    },
  )
})

// TODO: Additional testing to cover the following:
// - Multiple tabs, packet vs items
// - Multiple tabs with the same packet, then delete a tab and verify the other continues
// - Check code coverage
