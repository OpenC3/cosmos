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

test.use({
  toolPath: '/tools/tlmgrapher',
  toolName: 'Telemetry Grapher',
})

// Wait for a chart's bounding box to stabilize (animation complete)
async function waitForStableSize(locator, timeout = 5000) {
  const start = Date.now()
  let lastBox = await locator.boundingBox()
  while (Date.now() - start < timeout) {
    await new Promise((r) => setTimeout(r, 200))
    const box = await locator.boundingBox()
    if (
      box &&
      lastBox &&
      box.width === lastBox.width &&
      box.height === lastBox.height
    ) {
      return box
    }
    lastBox = box
  }
  if (!lastBox) throw new Error('Unable to get stable bounding box')
  return lastBox
}

test('add item start, pause, resume and stop', async ({ page, utils }) => {
  await utils.selectTargetPacketItem('INST', 'HEALTH_STATUS', 'TEMP1')
  await page.locator('[data-test="add-item"]').click()
  await expect(page.locator('#chart0')).toContainText('TEMP1')
  await utils.sleep(3000) // Wait for graphing to occur
  // Add another item while it is already graphing
  await utils.selectTargetPacketItem('INST', 'HEALTH_STATUS', 'TEMP2')
  await page.locator('[data-test=data-type] i').click()
  await page.getByRole('option', { name: 'RAW', exact: true }).click()
  await page.locator('[data-test="add-item"]').click()
  await expect(page.locator('#chart0')).toContainText('TEMP2 (RAW)')
  // Use the graph buttons first
  await page.locator('[data-test=pause-graph]').click()
  await utils.sleep(1000) // Wait for graphing to pause
  await page.locator('[data-test=start-graph]').click()
  await utils.sleep(1000) // Wait for graphing to resume
  // Use the graph menu now
  await page.locator('[data-test=telemetry-grapher-graph]').click()
  await page.locator('text=Pause').click()
  await utils.sleep(1000) // Wait for graphing to pause
  await page.locator('[data-test=telemetry-grapher-graph]').click()
  await page.locator('text=Start').click()
  await utils.sleep(1000) // Wait for graphing to resume
  await page.locator('[data-test=telemetry-grapher-graph]').click()
  await page.locator('text=Stop').click()
  await utils.sleep(1000) // Wait for graphing to stop
})

test('adds multiple graphs', async ({ page, utils }) => {
  await utils.selectTargetPacketItem('INST', 'HEALTH_STATUS', 'TEMP1')
  await page.locator('[data-test="add-item"]').click()
  await expect(page.locator('#chart0')).toContainText('TEMP1')
  await utils.sleep(1000) // Wait for graphing to occur
  await page.locator('[data-test=telemetry-grapher-graph]').click()
  await page.locator('text=Add Graph').click()
  await utils.selectTargetPacketItem('INST', 'HEALTH_STATUS', 'TEMP2')
  await page.locator('[data-test="add-item"]').click()
  await expect(page.locator('#chart1')).toContainText('TEMP2')
  await expect(page.locator('#chart1')).not.toContainText('TEMP1')
  await expect(page.locator('#chart0')).not.toContainText('TEMP2')
  // Close the charts
  await page.locator('[data-test=close-graph-icon]').first().click()
  await expect(page.locator('#chart0')).not.toBeVisible()
  await expect(page.locator('#chart1')).toBeVisible()
  await page.locator('[data-test=close-graph-icon]').click()
  await expect(page.locator('#chart1')).not.toBeVisible()
})

test('minimizes a graph', async ({ page, utils }) => {
  await page.locator('[data-test="telemetry-grapher-file"]').click()
  await page.getByText('Reset Configuration').click()
  await page.getByRole('button', { name: 'Add Graph' }).click()
  const chart = page.locator('#chart0')
  await chart.waitFor({ state: 'visible' })
  const origBox = await waitForStableSize(chart)

  // Minimize / maximized the graph
  await page.locator('[data-test=minimize-screen-icon]').click()
  await expect(page.locator('#chart0')).not.toBeVisible()
  await page.locator('[data-test=maximize-screen-icon]').click()
  await expect(page.locator('#chart0')).toBeVisible()
  const maximizeBox = await waitForStableSize(chart)
  expect(maximizeBox.width).toEqual(origBox.width)
  expect(maximizeBox.height).toEqual(origBox.height)
})

test('shrinks and expands a graph width', async ({ page, utils }) => {
  await page.locator('[data-test="telemetry-grapher-file"]').click()
  await page.getByText('Reset Configuration').click()
  await page.getByRole('button', { name: 'Add Graph' }).click()
  const chart = page.locator('#chart0')
  await chart.waitFor({ state: 'visible' })
  const origBox = await waitForStableSize(chart)

  await page.locator('[data-test=collapse-width]').click()
  const halfWidthBox = await waitForStableSize(chart)

  // Check that we're now half with only 1 digit of precision
  expect(origBox.width / halfWidthBox.width).toBeCloseTo(2, 1)
  expect(halfWidthBox.height).toEqual(origBox.height)

  await page.locator('[data-test=expand-width]').click()
  const fullBox = await waitForStableSize(chart)
  expect(origBox.width).toEqual(fullBox.width)
  expect(fullBox.height).toEqual(origBox.height)
})

test('shrinks and expands a graph height', async ({ page, utils }) => {
  await page.locator('[data-test="telemetry-grapher-file"]').click()
  await page.getByText('Reset Configuration').click()
  await page.getByRole('button', { name: 'Add Graph' }).click()
  const chart = page.locator('#chart0')
  await chart.waitFor({ state: 'visible' })
  const origBox = await waitForStableSize(chart)

  await page.locator('[data-test=collapse-height]').click()
  const collapseHeightBox = await waitForStableSize(chart)

  // Check that we're less than original ... it's not half
  expect(collapseHeightBox.height).toBeLessThan(origBox.height)
  expect(collapseHeightBox.width).toEqual(origBox.width)

  await page.locator('[data-test=expand-height]').click()
  const expandHeightBox = await waitForStableSize(chart)
  expect(expandHeightBox.width).toEqual(origBox.width)
  expect(Math.abs(origBox.height - expandHeightBox.height)).toBeLessThanOrEqual(
    1.1,
  )
})

test('shrinks and expands both width and height', async ({ page, utils }) => {
  await page.locator('[data-test="telemetry-grapher-file"]').click()
  await page.getByText('Reset Configuration').click()
  await page.getByRole('button', { name: 'Add Graph' }).click()
  const chart = page.locator('#chart0')
  await chart.waitFor({ state: 'visible' })
  await waitForStableSize(chart)

  await page.locator('[data-test=collapse-all]').click()
  const minBox = await waitForStableSize(chart)
  await page.locator('[data-test=expand-all]').click()
  const maxBox = await waitForStableSize(chart)

  // Check that width is double with only 1 digit of precision
  expect(maxBox.width / minBox.width).toBeCloseTo(2, 1)
  // Height is simply larger
  expect(maxBox.height).toBeGreaterThan(minBox.height)

  await page.locator('[data-test=collapse-all]').click()
  const minBox2 = await waitForStableSize(chart)
  expect(minBox.width).toEqual(minBox2.width)
  expect(Math.abs(minBox.height - minBox2.height)).toBeLessThanOrEqual(1.1)
})

test('edits a graph', async ({ page, utils }) => {
  await utils.selectTargetPacketItem('INST', 'HEALTH_STATUS', 'TEMP1')
  await page.locator('[data-test="add-item"]').click()
  await expect(page.locator('#chart0')).toContainText('TEMP1')
  await utils.sleep(3000) // Wait for graphing to occur

  await page.locator('[data-test=edit-graph-icon]').click()
  await expect(page.locator('[role=dialog]')).toContainText('Edit Graph')
  await page.getByLabel('Title').fill('Test Graph Title')

  const start = sub(new Date(), { minutes: 2 })
  await page.getByLabel('Start Date').fill(format(start, 'yyyy-MM-dd'))
  await page.getByLabel('Start Time').fill(format(start, 'HH:mm:ss'))

  await page.getByRole('tab', { name: 'Scale / Lines' }).click()
  await page.getByLabel('Min Y Axis (Optional)').fill('-50')
  await page.getByLabel('Max Y Axis (Optional)').fill('50')
  await page.getByRole('button', { name: 'New Line' }).click()
  await page.getByLabel('Y Value').fill('20')
  await page.getByText('white').click()
  // The color list is virtually scrolled and opens anchored on the selected
  // color (white), so scroll up until darkorange is rendered
  const colorList = page.getByRole('listbox', { name: 'Color' })
  const darkorange = colorList.getByRole('option', { name: 'darkorange' })
  await expect(async () => {
    await colorList.hover()
    await page.mouse.wheel(0, -200)
    await expect(darkorange).toBeVisible({ timeout: 500 })
  }).toPass()
  await darkorange.click()

  await page.getByRole('tab', { name: 'Items' }).click()
  await expect(page.locator('[data-test=edit-graph-items]')).toContainText(
    'TEMP1',
  )

  await page.getByRole('button', { name: 'Ok' }).click()

  // Validate our settings, have to use gridItem0 because chart0 doesn't include title
  await expect(page.locator('#gridItem0')).toContainText('Test Graph Title')
  await utils.sleep(5000) // Allow data to flow
})

test('custom x-axis item with RECEIVED_COUNT', async ({ page, utils }) => {
  await utils.selectTargetPacketItem('INST', 'ADCS', 'POSX')
  await page.locator('[data-test="add-item"]').click()
  await expect(page.locator('#chart0')).toContainText('POSX')
  await expect(page.locator('#chart0')).toContainText('Packet Time')

  await page.locator('[data-test=edit-graph-icon]').click()
  await expect(page.locator('[role=dialog]')).toContainText('Edit Graph')
  await page.getByRole('tab', { name: 'Scale / Lines' }).click()
  await page.getByLabel('Custom X axis item').check()
  await page.locator('[role=dialog] [data-test=select-item] i').click()
  await page
    .locator('[role=dialog]')
    .getByLabel('Select Item')
    .fill('RECEIVED_COUNT')
  await page.getByRole('option', { name: 'RECEIVED_COUNT' }).click()
  await page.getByRole('button', { name: 'Set' }).click()
  await page.getByRole('button', { name: 'Ok' }).click()
  await expect(page.locator('#chart0')).toContainText('RECEIVED_COUNT')
})

test('XY scatter plot with draw style switching and X axis bounds', async ({
  page,
  utils,
}) => {
  // Add a Y-axis item and let data flow with default lines draw style
  await utils.selectTargetPacketItem('INST', 'ADCS', 'POSY')
  await page.locator('[data-test="add-item"]').click()
  await expect(page.locator('#chart0')).toContainText('POSY')
  await utils.sleep(3000) // Let line data accumulate for rendering

  // Open edit dialog and configure as XY scatter plot
  await page.locator('[data-test=edit-graph-icon]').click()
  await expect(page.locator('[role=dialog]')).toContainText('Edit Graph')
  await page.getByRole('tab', { name: 'Scale / Lines' }).click()

  // Change draw style to Points
  await page.locator('[data-test=draw-style-select]').click()
  await page.getByRole('option', { name: 'Points' }).click()

  // Enable custom X axis and set POSX as the X axis item
  await page.getByLabel('Custom X axis item').check()
  await page.locator('[role=dialog] [data-test=select-item] i').click()
  await page.locator('[role=dialog]').getByLabel('Select Item').fill('POSX')
  await page.getByRole('option', { name: 'POSX' }).click()
  await page.getByRole('button', { name: 'Set' }).click()

  // Verify min/max X fields appear for non-time X axis and set values
  await expect(page.getByLabel('Min X Axis (Optional)')).toBeVisible()
  await expect(page.getByLabel('Max X Axis (Optional)')).toBeVisible()
  await page.getByLabel('Min X Axis (Optional)').fill('-100')
  await page.getByLabel('Max X Axis (Optional)').fill('100')

  await page.getByRole('button', { name: 'Ok' }).click()

  // Verify the graph now shows the custom X axis label and let scatter render
  await expect(page.locator('#chart0')).toContainText('POSX')
  await utils.sleep(3000)

  // Switch draw style back to Lines while graph is running
  await page.locator('[data-test=edit-graph-icon]').click()
  await page.getByRole('tab', { name: 'Scale / Lines' }).click()
  await page.locator('[data-test=draw-style-select]').click()
  await page.getByRole('option', { name: 'Lines' }).click()
  await page.getByRole('button', { name: 'Ok' }).click()

  // Verify the graph still renders with the item after switching styles
  await expect(page.locator('#chart0')).toContainText('POSX')
  await expect(page.locator('#chart0')).toContainText('POSY')
})

test('graphs by packet time or received time', async ({ page, utils }) => {
  const packetTime = new Date('2020-03-04T05:06:07Z')
  const receivedTime = new Date('2021-04-05T06:07:08Z')
  const offset = 1572 // OFFSET value which identifies the injected packet
  await utils.injectReceivedTimeMemdump(offset, packetTime, receivedTime)

  await utils.selectTargetPacketItem('INST', 'MEMDUMP', 'OFFSET')
  await page.locator('[data-test="add-item"]').click()
  await expect(page.locator('#chart0')).toContainText('OFFSET')

  // Graph 5s either side of time, entered in local time like 'edits a graph'
  const graphRange = async (time: Date, timeType: string) => {
    await page.locator('[data-test=edit-graph-icon]').click()
    await expect(page.locator('[role=dialog]')).toContainText('Edit Graph')
    await page.locator(`[role=dialog] label:has-text("${timeType}")`).click()
    const start = sub(time, { seconds: 5 })
    const end = add(time, { seconds: 5 })
    await page.getByLabel('Start Date').fill(format(start, 'yyyy-MM-dd'))
    await page.getByLabel('Start Time').fill(format(start, 'HH:mm:ss'))
    await page.getByLabel('End Date').fill(format(end, 'yyyy-MM-dd'))
    await page.getByLabel('End Time').fill(format(end, 'HH:mm:ss'))
    // The time picker only takes the typed time when it loses focus
    await page.getByLabel('End Time').press('Tab')
    await page.getByRole('button', { name: 'Ok' }).click()
  }
  // The packet is the only point, in the middle of the graph, so hovering
  // anywhere puts its value in the legend. Without data it shows '--'.
  // uPlot only updates the legend when the mouse moves, so move off the
  // chart first or hovering the same spot again does nothing.
  const legend = page.locator('#chart0 .u-legend')
  const hoverChart = async () => {
    await page.mouse.move(0, 0)
    await page.locator('#chart0 .u-over').hover()
  }
  const expectGraphed = async () => {
    await expect(async () => {
      await hoverChart()
      await expect(legend).toContainText(`${offset}.000000`, { timeout: 500 })
    }).toPass()
  }

  // Packet Time is the default and finds the packet by its packet time
  await graphRange(packetTime, 'Packet Time')
  await expectGraphed()
  await expect(legend).toContainText('Packet Time')

  // Received Time doesn't find it in the packet time range. Give the TSDB
  // query the same 5s the graph waits before reporting empty data.
  await graphRange(packetTime, 'Received Time')
  await expect(legend).toContainText('Received Time')
  await expect(legend).not.toContainText('Packet Time')
  await utils.sleep(5000)
  await hoverChart()
  await expect(legend).not.toContainText(`${offset}.000000`)

  // But does in the received time range
  await graphRange(receivedTime, 'Received Time')
  await expectGraphed()

  // The time type is saved with the graph and restored on reload
  await page.reload()
  await expect(page.locator('#chart0')).toContainText('OFFSET')
  await expect(legend).toContainText('Received Time')
  await expectGraphed()
})
