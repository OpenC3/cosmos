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

import { test, expect } from './fixture'

test.use({
  toolPath: '/tools/dashboards',
  toolName: 'Dashboards',
})

test.beforeEach(({ page }) => {
  // Throw exceptions on any pageerror events
  page.on('pageerror', (exception) => {
    throw exception
  })
})

// Every test takes `utils`: that fixture is what opens the tool and logs in

// Dashboard names are saved uppercase; keep them unique across parallel runs
function uniqueName(prefix: string) {
  return `${prefix}_${Date.now().toString(36)}${Math.floor(Math.random() * 1000)}`.toUpperCase()
}

async function openDashboard(page, key: string) {
  await page.goto(`/tools/dashboards/${key}`)
  await expect(page.locator('[data-test="dashboard-title"]')).toBeVisible()
  await expect(page.locator('[data-test="dashboard-opening"]')).toHaveCount(0)
}

async function fileMenu(page, item: string) {
  await page.getByRole('button', { name: 'File' }).click()
  await page.getByText(item, { exact: true }).click()
}

// Creates INST/<name> from the File menu; it opens in edit mode
async function createDashboard(page, name: string) {
  await fileMenu(page, 'New Dashboard')
  await page.locator('[data-test="dashboard-dialog-target"]').click()
  await page.getByRole('option', { name: 'INST', exact: true }).click()
  await page.locator('[data-test="dashboard-dialog-name"] input').fill(name)
  await page.locator('[data-test="dashboard-dialog-submit"]').click()
  await expect(page.locator('[data-test="dashboard-save"]')).toBeVisible()
  await expect(page).toHaveURL(new RegExp(`/tools/dashboards/INST/${name}$`))
}

// Replaces the dashboard with `lines` in the Code dialog (applied as typed)
async function setCode(page, lines: string[]) {
  await page.locator('[data-test="dashboard-code-btn"]').click()
  await page
    .locator('[data-test="dashboard-code"] textarea')
    .fill(lines.join('\n'))
  // Closing blurs the text, which applies it right away
  await page.locator('[data-test="code-dialog"]').getByLabel('Close').click()
  const title = /^DASHBOARD "(.*)"$/.exec(lines[0])?.[1]
  if (title) {
    await expect(
      page.locator('[data-test="dashboard-title-input"] input'),
    ).toHaveValue(title)
  }
}

async function save(page) {
  await page.locator('[data-test="dashboard-save"]').click()
  await expect(page.locator('[data-test="dashboard-status"]')).toHaveText(
    'Saved',
  )
}

function panelByTitle(page, title: string) {
  return page.locator('[data-test="dashboard-panel"]').filter({
    has: page.locator('[data-test="panel-title"]').getByText(title, {
      exact: true,
    }),
  })
}

// Chooses the target of a panel in the menu next to its title
async function chooseTarget(page, panel, target: string) {
  // An empty panel has the same menu again in its middle
  await panel.locator('[data-test="role-picker"]').first().click()
  // Menus which were closed are still in the page
  const menu = page.locator('[data-test="role-menu"]:visible')
  await menu.locator(`[data-test="role-target-${target}"]`).click()
  await expect(menu).toHaveCount(0)
}

// Holds a button of a panel for an ontology until its command is sent
async function holdCommand(page, panel, command: string, packet: string) {
  const request = commandRequest(page, packet)
  await panel.locator(`[data-test="command-${command}"]`).hover()
  await page.mouse.down()
  await request
  await page.mouse.up()
  await expectSent(panel, packet)
}

async function clickCommand(page, panel, button: string, packet: string) {
  const request = commandRequest(page, packet)
  await panel.locator(`[data-test="${button}"]`).click()
  await request
  await expectSent(panel, packet)
}

// The status may still be about the last time it was sent
function commandRequest(page, packet: string) {
  return page.waitForRequest((request) => {
    if (!request.url().endsWith('/openc3-api/api')) return false
    const { method, params } = request.postDataJSON()
    return method === 'cmd' && params[1] === packet
  })
}

async function expectSent(panel, packet: string) {
  await expect(panel.locator('[data-test="command-status"]')).toContainText(
    `Sent INST ${packet} at`,
  )
}

// Deletes the open dashboard and checks the navigator no longer lists it
async function deleteDashboard(page, name: string) {
  await fileMenu(page, 'Delete Dashboard')
  await page.getByRole('button', { name: 'Delete', exact: true }).click()
  await expect(page.locator('[data-test="dashboard-title"]')).toHaveCount(0)
  await page.locator('[data-test="dashboard-choose"]').click()
  await page.locator('[data-test="navigator-search"] input').fill(name)
  await expect(page.locator('[data-test="navigator-item"]')).toHaveCount(0)
  await page.keyboard.press('Escape')
}

test('shows the demo dashboard with live values and health', async ({
  page,
  utils,
}) => {
  await openDashboard(page, 'INST/OVERVIEW')
  await expect(page.locator('[data-test="dashboard-health"]')).toBeVisible()
  const titles = page.locator('[data-test="panel-title"]')
  for (const title of ['Temperatures', 'Health', 'Limits', 'Collect', 'ADCS']) {
    await expect(titles.filter({ hasText: title }).first()).toBeVisible()
  }
  // Values update from the poller
  const value = page.locator('[data-test="values-value"]').first()
  await expect(value).not.toHaveText('--')
  const first = await value.textContent()
  await expect(value).not.toHaveText(first as string, { timeout: 10000 })
  // Graph legends show the latest streamed value
  await expect(
    page.locator('[data-test="graph-legend-value"]').first(),
  ).not.toHaveText('--')
  await expect(
    page.locator('[data-test="graph-plot"] canvas').first(),
  ).toBeVisible()
})

test('finds and opens dashboards from the navigator', async ({
  page,
  utils,
}) => {
  await openDashboard(page, 'INST/OVERVIEW')

  // Ctrl+O opens it on the dashboard that's open
  await page.keyboard.press('Control+o')
  const navigator = page.locator('[data-test="dashboard-navigator"]')
  await expect(navigator).toBeVisible()
  await expect(
    navigator.locator('[data-test="navigator-item"].highlighted'),
  ).toContainText('INST Overview')

  // Folders list each target's dashboards
  await navigator.locator('[data-test="navigator-folder-INST2"]').click()
  await expect(navigator.locator('[data-test="navigator-pane"]')).toContainText(
    'INST2/dashboards/',
  )
  await expect(
    navigator.locator('[data-test="navigator-item"]').filter({
      hasText: 'INST2 Overview',
    }),
  ).toBeVisible()

  // Search covers every folder, and Enter opens the highlighted result
  const search = navigator.locator('[data-test="navigator-search"] input')
  await search.fill('Map and Orbit')
  await expect(navigator.locator('[data-test="navigator-item"]')).toHaveCount(2)
  await search.press('Enter')
  await expect(navigator).not.toBeVisible()
  await expect(page.locator('[data-test="dashboard-title"]')).toContainText(
    'Map and Orbit',
  )
  await expect(page).toHaveURL(/\/tools\/dashboards\/INST2?\/MAPANDORBIT$/)
})

test('makes a dashboard of standard panels for a target', async ({
  page,
  utils,
}) => {
  await openDashboard(page, 'INST2/_STANDARD')
  await expect(page.locator('[data-test="dashboard-generated"]')).toBeVisible()
  const titles = page.locator('[data-test="panel-title"]')
  await expect(titles.filter({ hasText: 'Power supply' })).toHaveCount(2)
  await expect(titles.filter({ hasText: 'Limits' })).toHaveCount(1)

  // Not listed, as INST2 has dashboards of its own
  await page.keyboard.press('Control+o')
  const listed = page.locator('[data-test="navigator-item"]')
  await expect(listed.filter({ hasText: 'INST2 Overview' })).toBeVisible()
  await expect(listed.filter({ hasText: 'Standard Panels' })).toHaveCount(0)
  await page.getByRole('button', { name: 'Close', exact: true }).click()

  // Changing it takes a copy, which is a normal dashboard
  await page.locator('[data-test="dashboard-edit"]').click()
  const name = uniqueName('PW_STANDARD')
  await page.locator('[data-test="dashboard-dialog-name"] input').fill(name)
  await page.locator('[data-test="dashboard-dialog-submit"]').click()
  await expect(page.locator('[data-test="editor-header"]')).toBeVisible()
  await expect(page).toHaveURL(new RegExp(`/INST2/${name}$`))
  await expect(titles.filter({ hasText: 'Power supply' })).toHaveCount(2)
  await page.locator('[data-test="dashboard-cancel"]').click()
  await expect(page.locator('[data-test="dashboard-generated"]')).toHaveCount(0)
  await deleteDashboard(page, name)
})

test('changes the time range and enters playback', async ({ page, utils }) => {
  await openDashboard(page, 'INST/OVERVIEW')

  await page.locator('[data-test="time-range"]').click()
  await page.locator('[data-test="time-range-300"]').click()
  await expect(page.locator('[data-test="time-range"]')).toContainText(
    'Last 5 minutes',
  )

  // A custom range from the same menu
  await page.locator('[data-test="time-range"]').click()
  await page.locator('[data-test="time-range-amount"] input').fill('10')
  await page.locator('[data-test="time-range-apply"]').click()
  await expect(page.locator('[data-test="time-range"]')).toContainText(
    'Last 10 minutes',
  )

  // Playback shows its controls; clicking again goes back to live
  await page.locator('[data-test="dashboard-playback"]').click()
  await expect(page.locator('[data-test="playback-bar"]')).toBeVisible()
  await page.locator('[data-test="dashboard-playback"]').click()
  await expect(page.locator('[data-test="playback-bar"]')).toHaveCount(0)
})

test('builds a multi-target panel and saves it', async ({ page, utils }) => {
  const name = uniqueName('PW_PANEL')
  await createDashboard(page, name)

  await page.locator('[data-test="panel-add"]').click()
  const dialog = page.locator('[data-test="panel-dialog"]')
  await dialog.locator('[data-test="panel-type"]').click()
  await page.locator('[data-test="panel-type-VALUES"]').click()
  await utils.addTargetPacketItem('INST', 'HEALTH_STATUS', 'TEMP1')
  await utils.addTargetPacketItem('INST2', 'HEALTH_STATUS', 'TEMP1')
  await expect(dialog.locator('[data-test="config-items"]')).toContainText(
    'INST2 HEALTH_STATUS TEMP1',
  )
  await dialog
    .locator('[data-test="panel-title-input"] input')
    .fill('Both temps')
  await dialog.locator('[data-test="panel-save"]').click()

  const rows = page.locator('[data-test="values-row"]')
  await expect(rows).toHaveCount(2)
  await expect(rows.nth(0)).toContainText('INST TEMP1')
  await expect(rows.nth(1)).toContainText('INST2 TEMP1')
  await expect(page.locator('[data-test="dashboard-status"]')).toHaveText(
    'Unsaved changes',
  )

  // Undo removes the panel, redo brings it back
  await page.locator('[data-test="editor-undo"]').click()
  await expect(rows).toHaveCount(0)
  await page.locator('[data-test="editor-redo"]').click()
  await expect(rows).toHaveCount(2)

  await save(page)

  // Reload and the dashboard comes back from the server
  await page.reload()
  await expect(
    page.locator('[data-test="panel-title"]').filter({ hasText: 'Both temps' }),
  ).toBeVisible()
  await expect(page.locator('[data-test="values-row"]')).toHaveCount(2)

  await deleteDashboard(page, name)
})

test('edits the dashboard as code', async ({ page, utils }) => {
  const name = uniqueName('PW_CODE')
  await createDashboard(page, name)

  // Problems are reported with their line numbers
  await page.locator('[data-test="dashboard-code-btn"]').click()
  await page
    .locator('[data-test="dashboard-code"] textarea')
    .fill('DASHBOARD "Bad"\nPANEL STAT 0 0 3 3\n  BOGUS\nEND\n')
  await expect(
    page.locator('[data-test="dashboard-code-error"]').first(),
  ).toContainText('Line 3')
  await page.locator('[data-test="code-dialog"]').getByLabel('Close').click()

  await setCode(page, [
    'DASHBOARD "Code Test"',
    '  COLUMNS 24',
    'PANEL STAT 0 0 6 3',
    '  ITEM INST HEALTH_STATUS TEMP2',
    'END',
    'PANEL STATE 6 0 6 3',
    '  ITEM INST2 HEALTH_STATUS GROUND1STATUS',
    'END',
    'PANEL GAUGE 12 0 6 4',
    '  ITEM INST HEALTH_STATUS TEMP3',
    'END',
    'PANEL LIMITS 18 0 6 5 "All limits"',
    '  TARGET INST',
    'END',
    'PANEL GRAPH 0 5 12 6',
    '  ITEM INST HEALTH_STATUS TEMP1',
    '  ITEM INST2 HEALTH_STATUS TEMP1',
    'END',
  ])
  await expect(
    page.locator('[data-test="dashboard-title-input"] input'),
  ).toHaveValue('Code Test')
  await expect(page.locator('[data-test="stat-value"]')).not.toHaveText('--')
  await expect(page.locator('[data-test="state-value"]')).not.toHaveText('--')
  await expect(page.locator('[data-test="gauge-value"]')).not.toHaveText('--')
  await expect(
    page.locator('[data-test="panel-title"]').filter({ hasText: 'All limits' }),
  ).toBeVisible()
  await expect(page.locator('[data-test="graph-plot"] canvas')).toBeVisible()

  await save(page)
  await deleteDashboard(page, name)
})

test('sends commands with hold and click confirmation', async ({
  page,
  utils,
}) => {
  const name = uniqueName('PW_CMD')
  await createDashboard(page, name)
  await setCode(page, [
    'DASHBOARD "Commands"',
    'PANEL COMMAND 0 0 4 6 "Hold abort"',
    '  COMMAND INST ABORT',
    'END',
    'PANEL COMMAND 4 0 4 6 "Click clear"',
    '  COMMAND INST CLEAR',
    '  SETTING CONFIRM CLICK',
    'END',
    'PANEL COMMAND 8 0 4 8 "Wide enough"',
    '  COMMAND INST COLLECT',
    'END',
  ])
  // Commands only send outside the editor
  await save(page)
  await page.locator('[data-test="dashboard-done"]').click()
  await expect(page.locator('[data-test="dashboard-edit"]')).toBeVisible()

  const panels = page.locator('[data-test="dashboard-panel"]')
  const hold = panels.filter({ hasText: 'Hold abort' })
  const click = panels.filter({ hasText: 'Click clear' })

  // The names of the parameters aren't cut off
  const label = panels
    .filter({ hasText: 'Wide enough' })
    .locator('label', { hasText: 'DURATION' })
  await expect(label).toBeVisible()
  expect(
    await label.evaluate((el) => el.scrollWidth - el.clientWidth),
  ).toBeLessThanOrEqual(0)

  // Releasing early doesn't send
  const holdButton = hold.locator('[data-test="command-send"]')
  await expect(holdButton).toBeEnabled()
  await holdButton.hover()
  await page.mouse.down()
  await expect(holdButton).toContainText('Keep holding')
  await page.mouse.up()
  await expect(hold.locator('[data-test="command-status"]')).toContainText(
    'not sent',
  )

  // Holding sends
  // The send fires while still held, once the hold time is up
  await holdButton.hover()
  await page.mouse.down()
  await expect(hold.locator('[data-test="command-status"]')).toContainText(
    'Sent INST ABORT',
  )
  await page.mouse.up()

  // CLEAR is hazardous so clicking asks first, and cancel doesn't send
  await expect(click.locator('[data-test="command-hazardous"]')).toBeVisible()
  await click.locator('[data-test="command-send"]').click()
  await page.getByRole('button', { name: 'Cancel', exact: true }).click()
  await expect(click.locator('[data-test="command-status"]')).toContainText(
    'not sent',
  )

  await deleteDashboard(page, name)
})

test('asks for the target of a role and keeps the role on save', async ({
  page,
  utils,
}) => {
  const name = uniqueName('PW_ROLE')
  await createDashboard(page, name)
  await setCode(page, [
    'DASHBOARD "Role Test"',
    // No target can implement a version this high
    '  ROLE PAD GAMEPAD 99',
    'PANEL STAT 0 0 4 4 "Stick"',
    '  ITEM $PAD STATE LEFT_X',
    'END',
    'PANEL STAT 4 0 4 4 "Real target"',
    '  ITEM INST HEALTH_STATUS TEMP1',
    'END',
  ])
  const problem = page.locator('[data-test="panel-role-problem"]')
  await expect(problem).toHaveText('No installed target implements GAMEPAD 99.')
  // Only the panel which uses the role has a menu for it
  await expect(page.locator('[data-test="role-picker"]')).toHaveText(
    /^\s*Choose when viewing\s*$/,
  )
  await expect(page.locator('[data-test="stat-value"]')).not.toHaveText('--')

  await save(page)
  await page.reload()
  await expect(problem).toHaveText('No installed target implements GAMEPAD 99.')
  await page.locator('[data-test="dashboard-code-btn"]').click()
  const code = page.locator('[data-test="dashboard-code"] textarea')
  await expect(code).toHaveValue(/ROLE PAD GAMEPAD 99\n/)
  await expect(code).toHaveValue(/ITEM \$PAD STATE LEFT_X/)
  await page.locator('[data-test="code-dialog"]').getByLabel('Close').click()

  await deleteDashboard(page, name)
})

test('shows the gamepad and battery of whichever target is chosen', async ({
  page,
  utils,
}) => {
  await openDashboard(page, 'INST/ONTOLOGIES')
  const stick = page.locator('[data-test="gamepad-LEFT_STICK"]')
  const position = async () => [
    await stick.getAttribute('data-x'),
    await stick.getAttribute('data-y'),
  ]
  const moves = async () => {
    const from = await position()
    await expect.poll(position).not.toEqual(from)
  }
  const gamepad = page
    .locator('[data-test="dashboard-panel"]')
    .filter({ has: page.locator('[data-test="gamepad"]') })
  await expect(gamepad).toContainText('INST')
  await moves()
  await expect(page.locator('[data-test="battery-level"]')).toContainText(
    /\d+\s*%/,
  )
  // Optional in the ontology, and the demo's gamepad doesn't have it
  await expect(
    page.locator('[data-test="gamepad-BUTTON_TOUCHPAD"]'),
  ).toHaveCount(0)

  // The same dashboard with the Python target,
  // chosen in each panel, but only while editing
  const menus = page.locator('[data-test="role-picker"]')
  await expect(menus).toHaveCount(0)
  await page.locator('[data-test="dashboard-edit"]').click()
  await expect(menus).toHaveCount(4)
  await chooseTarget(page, gamepad, 'INST2')
  await expect(gamepad).toContainText('INST2')
  await moves()
  // The stick values use the same role, and the battery has its own
  const target = (title: string) =>
    panelByTitle(page, title).locator('[data-test="role-picker"]')
  await expect(target('Left stick')).toContainText('INST2')
  await expect(target('Battery')).toHaveText(/^\s*INST\s*$/)

  // Or in a link, without changing the dashboard
  await page.locator('[data-test="dashboard-cancel"]').click()
  await page.getByRole('button', { name: 'Discard' }).click()
  await openDashboard(page, 'INST/ONTOLOGIES?PAD=INST2')
  await expect(gamepad).toContainText('INST2')
  await expect(menus).toHaveCount(0)
})

test('shows the position and sensors of whichever target is chosen', async ({
  page,
  utils,
}) => {
  await openDashboard(page, 'INST/POSITIONANDSENSORS')
  // One map of the world and one of the track
  await expect(page.locator('[data-test="position-marker"]')).toHaveCount(2)
  await expect(page.locator('[data-test="imu-axes"]')).toContainText(
    /[01]\.\d\d g/,
  )
  await expect(page.locator('[data-test="sensor-value"]')).toContainText([
    /\d+\.\d\s*°C/,
    /\d+\s*%/,
  ])
  const arrow = page.locator('[data-test="imu-arrow"]')
  const from = await arrow.getAttribute('data-x')
  await expect.poll(() => arrow.getAttribute('data-x')).not.toBe(from)

  // INST2 stays around Denver
  await openDashboard(page, 'INST/POSITIONANDSENSORS?VEHICLE=INST2')
  await expect(
    page.locator('[data-test="position-latitude"]').first(),
  ).toContainText(/^\s*39\.\d{6}\s*°N/)
  await expect(
    page.locator('[data-test="position-longitude"]').first(),
  ).toContainText(/^\s*10[45]\.\d{6}\s*°W/)
})

test('controls one channel of a power supply', async ({ page, utils }) => {
  await openDashboard(page, 'INST/POWERANDSWITCHING')
  const bus = panelByTitle(page, 'Main bus')
  const payload = panelByTitle(page, 'Payload')
  await expect(bus).toContainText('INST CH1')
  await expect(payload).toContainText('INST CH2')

  const output = payload.locator('[data-test="supply-output"]')
  for (const state of ['OFF', 'ON']) {
    await holdCommand(page, payload, state, `POWER_SUPPLY_CH2_${state}`)
    await expect(output).toContainText(state)
  }

  // Each channel has its own maximum
  const input = (panel) =>
    panel.locator('[data-test="supply-SET_VOLTAGE-input"]')
  await expect(input(bus)).toHaveAttribute('title', '0 to 20')
  await expect(input(payload)).toHaveAttribute('title', '0 to 8')
  await input(payload).fill('9')
  await expect(payload.locator('[data-test="supply-problem"]')).toHaveText(
    'Voltage must be 0 to 8',
  )
  const set = payload.locator('[data-test="command-SET_VOLTAGE"]')
  await expect(set).toBeDisabled()

  const measured = (panel) => panel.locator('[data-test="supply-MEAS_VOLTAGE"]')
  for (const voltage of ['3.25', '6.5']) {
    await input(payload).fill(voltage)
    await expect(set).toBeEnabled()
    await holdCommand(
      page,
      payload,
      'SET_VOLTAGE',
      'POWER_SUPPLY_CH2_SET_VOLTAGE',
    )
    await expect(measured(payload)).toContainText(Number(voltage).toFixed(3))
  }
  await expect(measured(bus)).not.toContainText('6.500')

  // The demo's load takes 20 ohms, so 0.1 A holds it at 2 V
  const limited = payload.locator('[data-test="supply-cc"]')
  await expect(limited).toHaveCount(0)
  for (const [limit, volts, count] of [
    ['0.1', '2.000', 1],
    ['0.5', '6.500', 0],
  ] as const) {
    await payload.locator('[data-test="supply-SET_CURRENT-input"]').fill(limit)
    await holdCommand(
      page,
      payload,
      'SET_CURRENT',
      'POWER_SUPPLY_CH2_SET_CURRENT',
    )
    await expect(measured(payload)).toContainText(volts)
    await expect(limited).toHaveCount(count)
  }

  const relay = panelByTitle(page, 'Relay')
  const state = relay.locator('[data-test="switch-state"]')
  await clickCommand(page, relay, 'command-ON', 'SWITCH_ON')
  await expect(state).toContainText('ON')
  // The toggle itself sends the other state
  await clickCommand(page, relay, 'switch-toggle', 'SWITCH_OFF')
  await expect(state).toContainText('OFF')
  await clickCommand(page, relay, 'command-TOGGLE', 'SWITCH_TOGGLE')
  await expect(state).toContainText('ON')

  const lamp = panelByTitle(page, 'Lamp')
  await clickCommand(page, lamp, 'light-blue', 'LIGHT_SET_COLOR')
  await expect(lamp.locator('[data-test="light-bulb"]')).toHaveAttribute(
    'data-color',
    '#0000ff',
  )
  // Any other color is sent once the mouse is released
  await lamp.locator('[data-test="light-color"]').click()
  const picker = page.locator('[data-test="color-picker"]')
  const setColor = commandRequest(page, 'LIGHT_SET_COLOR')
  await picker.locator('canvas').first().click()
  await setColor
  await expect(lamp.locator('[data-test="light-bulb"]')).not.toHaveAttribute(
    'data-color',
    '#0000ff',
  )
  await page.keyboard.press('Escape')
  await expect(picker).toBeHidden()
  // The lamp's own whites
  const white = page.locator('[data-test="light-temperature"]')
  await expect(white).toHaveAttribute('min', '2200')
  await expect(white).toHaveAttribute('max', '9000')

  // A channel in a link
  await openDashboard(page, 'INST/POWERANDSWITCHING?BUS=INST2+CH2')
  await expect(bus).toContainText('INST2 CH2')
  await expect(input(bus)).toHaveAttribute('title', '0 to 8')
})

test('turns a knob of a power supply', async ({ page, utils }) => {
  await openDashboard(page, 'INST/POWERANDSWITCHING')
  const payload = panelByTitle(page, 'Payload')
  const input = payload.locator('[data-test="supply-SET_VOLTAGE-input"]')
  const set = payload.locator('[data-test="command-SET_VOLTAGE"]')
  const knob = payload.getByRole('slider', { name: 'Voltage knob' })
  // Another test can be setting this voltage
  const reported = /^\d+\.\d{3}$/
  await expect(input).toHaveValue(reported)

  const box = (await knob.boundingBox())!
  const x = box.x + box.width / 2
  const y = box.y + box.height / 2
  await page.mouse.move(x, y)
  await page.mouse.down()
  // Far enough for the ends, which are the ones of this channel
  await page.mouse.move(x, y + 400, { steps: 4 })
  await expect(input).toHaveValue('0')
  await page.mouse.move(x, y - 400, { steps: 4 })
  await expect(input).toHaveValue('8')
  await page.mouse.up()
  // It's up to Set to send it
  await expect(set).toBeEnabled()

  await knob.press('ArrowDown')
  await expect(input).toHaveValue('7.99')
  await knob.press('Escape')
  await expect(input).toHaveValue(reported)
  await expect(set).toBeDisabled()
})

test('keeps the colors of a panel when others load after it', async ({
  page,
  utils,
}) => {
  // Every panel's file has the styles they share
  await page.route(/\/panels\/(?!POWER_SUPPLY)\w+\/\w+\.js/, async (route) => {
    await new Promise((resolve) => setTimeout(resolve, 1500))
    await route.continue()
  })
  const last = page.waitForResponse(/\/panels\/IMU\/IMU\.js/)
  await openDashboard(page, 'INST/POWERANDSWITCHING')
  await last
  const color = (name) =>
    panelByTitle(page, 'Main bus')
      .locator(`[data-test="supply-${name}"]`)
      .evaluate((element) => getComputedStyle(element).color)
  await expect(page.locator('[data-test="switch-state"]')).toBeVisible()
  expect(await color('MEAS_VOLTAGE')).not.toBe(await color('output'))
})

test('chooses a channel by its label', async ({ page, utils }) => {
  const name = uniqueName('PW_CHANNEL')
  await createDashboard(page, name)
  await page.locator('[data-test="panel-add"]').click()
  const dialog = page.locator('[data-test="panel-dialog"]')
  await dialog.locator('[data-test="panel-type"]').click()
  await page.locator('[data-test="panel-type-POWER_SUPPLY"]').click()
  await dialog.locator('[data-test="config-ontology-target"]').click()
  const choice = page.locator('[data-test="config-ontology-target-INST CH2"]')
  await expect(choice).toContainText('Payload')
  await choice.click()
  await dialog.locator('[data-test="panel-save"]').click()

  const panel = page.locator('[data-test="dashboard-panel"]')
  await expect(panel).toContainText('INST CH2')
  await chooseTarget(page, panel, 'INST2 CH1')
  await save(page)
  await page.reload()
  await expect(panel).toContainText('INST2 CH1')
  await expect(
    panel.locator('[data-test="supply-SET_VOLTAGE-input"]'),
  ).toHaveAttribute('title', '0 to 20')

  await deleteDashboard(page, name)
})

test('drops a value typed for another channel', async ({ page, utils }) => {
  const name = uniqueName('PW_DRAFT')
  await createDashboard(page, name)
  await setCode(page, [
    'DASHBOARD "Draft"',
    '  ROLE BUS POWER_SUPPLY 1',
    'PANEL POWER_SUPPLY 0 0 5 6 "Bus"',
    '  TARGET $BUS',
    'END',
  ])
  await save(page)
  await page.locator('[data-test="dashboard-done"]').click()

  const panel = panelByTitle(page, 'Bus')
  const input = panel.locator('[data-test="supply-SET_VOLTAGE-input"]')
  const set = panel.locator('[data-test="command-SET_VOLTAGE"]')
  await chooseTarget(page, panel, 'INST CH1')
  // A first value which arrives during fill() would be left in front of the text
  await expect(input).toHaveValue(/^\d+\.\d{3}$/)
  await input.fill('7.77')
  await expect(set).toBeEnabled()
  // Or Set would send it to this one
  await chooseTarget(page, panel, 'INST CH2')
  await expect(input).toHaveValue(/^\d+\.\d{3}$/)
  await expect(set).toBeDisabled()

  await deleteDashboard(page, name)
})

test('adds panels which each have their own target', async ({
  page,
  utils,
}) => {
  const name = uniqueName('PW_ONTOLOGY')
  await createDashboard(page, name)

  await page.locator('[data-test="panel-add"]').click()
  const dialog = page.locator('[data-test="panel-dialog"]')
  await dialog.locator('[data-test="panel-type"]').click()
  await page.locator('[data-test="panel-type-GAMEPAD"]').click()
  const target = dialog.locator('[data-test="config-ontology-target"]')
  await expect(dialog.locator('[data-test="panel-save"]')).toBeDisabled()
  await target.click()
  await page.locator('[data-test="config-ontology-target-ANY"]').click()
  await dialog.locator('[data-test="config-ontology-role"] input').fill('pilot')
  const period = dialog.locator('[data-test="option-POLLING_PERIOD"] input')
  await expect(period).toHaveValue('0.1')
  await period.fill('0')
  await expect(dialog).toContainText('Update every must be at least 0.02')
  await expect(dialog.locator('[data-test="panel-save"]')).toBeDisabled()
  await period.fill('0.5')
  await dialog.locator('[data-test="panel-save"]').click()

  // A copy gets a role of its own. Undo takes away both.
  const panels = page.locator('[data-test="dashboard-panel"]')
  await panels.locator('[data-test="panel-menu"]').click()
  await page.locator('[data-test="panel-duplicate"]').click()
  await expect(panels).toHaveCount(2)
  await page.locator('[data-test="editor-undo"]').click()
  await expect(panels).toHaveCount(1)
  await page.locator('[data-test="editor-redo"]').click()
  await expect(panels).toHaveCount(2)
  await chooseTarget(page, panels.nth(1), 'INST2')

  await save(page)
  await page.reload()
  const gamepads = page.locator('[data-test="gamepad"]')
  await expect(gamepads).toHaveCount(1)
  await expect(panels.nth(0)).toContainText(
    'This panel shows any target with GAMEPAD 1.',
  )
  await chooseTarget(page, panels.nth(0), 'INST')
  await expect(gamepads).toHaveCount(2)
  await expect(page).toHaveURL(/\?PILOT=INST$/)
  // This one's target is saved, so it's only shown
  await expect(panels.nth(1)).toContainText('INST2')
  await expect(panels.nth(1).locator('[data-test="role-picker"]')).toHaveCount(
    0,
  )

  await page.locator('[data-test="dashboard-code-btn"]').click()
  const code = page.locator('[data-test="dashboard-code"] textarea')
  await expect(code).toHaveValue(
    /ROLE PILOT GAMEPAD 1\n  ROLE GAMEPAD GAMEPAD 1 INST2\n/,
  )
  await expect(code).toHaveValue(
    /PANEL GAMEPAD [\d ]+\n  TARGET \$PILOT\n  SETTING POLLING_PERIOD 0\.5\nEND/,
  )
  await page.locator('[data-test="code-dialog"]').getByLabel('Close').click()

  await deleteDashboard(page, name)
})

test('says when a target has no such ontology', async ({ page, utils }) => {
  const name = uniqueName('PW_MOBILE_BASE')
  await createDashboard(page, name)
  // Nothing in the demo implements it
  await setCode(page, [
    'DASHBOARD "Switch"',
    'PANEL MOBILE_BASE 0 0 4 4',
    '  TARGET INST',
    'END',
  ])
  await expect(page.locator('[data-test="panel-role-problem"]')).toHaveText(
    /INST isn't installed or doesn't implement MOBILE_BASE/,
  )
  await page.locator('[data-test="dashboard-code-btn"]').click()
  await expect(
    page.locator('[data-test="dashboard-code"] textarea'),
  ).toHaveValue(/PANEL MOBILE_BASE 0 0 4 4\n  TARGET INST\nEND/)
  await page.locator('[data-test="code-dialog"]').getByLabel('Close').click()
  await deleteDashboard(page, name)
})

test('keeps a missing plugin panel as written', async ({ page, utils }) => {
  const name = uniqueName('PW_PLUGIN')
  await createDashboard(page, name)
  // Written as a plugin's dashboard would be: the editor won't apply a
  // panel type that isn't installed, but a saved file can have one
  const text = [
    'DASHBOARD "Plugin panel"',
    'PANEL NOT_INSTALLED 0 0 4 4 "From a plugin"',
    '  ITEM INST HEALTH_STATUS TEMP1',
    '  SETTING ANYTHING 1',
    'END',
  ].join('\n')
  await page.evaluate(
    async ({ name, text }) => {
      const response = await fetch('/openc3-api/dashboard', {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          Authorization: localStorage.openc3Token,
        },
        body: JSON.stringify({
          scope: 'DEFAULT',
          target: 'INST',
          dashboard: name,
          text,
        }),
      })
      if (!response.ok) throw new Error(`Save failed: ${response.status}`)
    },
    { name, text },
  )
  await page.reload()

  const panel = page
    .locator('[data-test="dashboard-panel"]')
    .filter({ hasText: 'From a plugin' })
  await expect(panel).toContainText('NOT_INSTALLED plugin not installed')
  await expect(page.locator('[data-test="dashboard-errors"]')).toContainText(
    "Panel type 'NOT_INSTALLED' isn't installed",
  )

  // Kept as written, so installing the plugin later brings it back
  await page.locator('[data-test="dashboard-code-btn"]').click()
  const code = page.locator('[data-test="dashboard-code"] textarea')
  await expect(code).toHaveValue(/PANEL NOT_INSTALLED 0 0 4 4 "From a plugin"/)
  await expect(code).toHaveValue(/SETTING ANYTHING 1/)
  await page.locator('[data-test="code-dialog"]').getByLabel('Close').click()

  await deleteDashboard(page, name)
})
