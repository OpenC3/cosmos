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

import type { Page } from '@playwright/test'
import type { Utilities } from '../utilities'
import { test, expect } from './fixture'
import { format, add, sub } from 'date-fns'
import { toggleMenu } from '../utilities'
import { dropdown } from '../locators'

test.use({
  toolPath: '/tools/dataextractor',
  toolName: 'Data Extractor',
})

// Inject INST HEALTH_STATUS packets with TEMP2 set to each special float so an
// export is guaranteed rows containing them. The sim only writes these values
// outside QUIET mode (which global setup only turns off when the run starts)
// and only at points in its TEMP2 sweep, so waiting for it needs up to a minute
// of history that a freshly started stack doesn't have.
async function injectSpecialFloats(utils: Utilities) {
  // inject_tlm starts from the current packet, so without these each packet
  // would keep the last sim packet's PACKET_TIME (from TIMESEC and TIMEUS) and
  // the TSDB would store them all as one row. A random microsecond base keeps
  // them clear of the sim's packets and of another test injecting this second.
  // Stamp them in the past: the end time only has whole seconds, so a packet
  // stamped now can land just after it.
  const timesec = Math.floor(Date.now() / 1000) - 2
  const timeusBase = Math.floor(Math.random() * 900000)
  const values = ['NaN', 'Infinity', '-Infinity']
  for (const [index, raw] of values.entries()) {
    await utils.api('inject_tlm', [
      'INST',
      'HEALTH_STATUS',
      {
        TIMESEC: timesec,
        TIMEUS: timeusBase + index,
        TEMP2: { json_class: 'Float', raw },
      },
    ])
  }
}

// Inject, then move the end time (set when the page loaded, so before the
// injected packets) up to now so the export includes them
async function injectAndSetEnd(page: Page, utils: Utilities) {
  await injectSpecialFloats(utils)
  const end = new Date()
  await page
    .locator('[data-test=end-date] input')
    .fill(format(end, 'yyyy-MM-dd'))
  await page.locator('[data-test=end-time] input').fill(format(end, 'HH:mm:ss'))
}

test('loads and saves the configuration', async ({ page, utils }) => {
  await utils.addTargetPacketItem('INST', 'HEALTH_STATUS', 'TEMP1')
  await utils.addTargetPacketItem('INST', 'HEALTH_STATUS', 'TEMP2')

  let config = 'spec' + Math.floor(Math.random() * 10000)
  await toggleMenu(page.locator('[data-test=data-extractor-file]'))
  await page.locator('text=Save Configuration').click()
  await page
    .locator('[data-test=name-input-save-config-dialog] input')
    .fill(config)
  await page.locator('button:has-text("Ok")').click()
  await expect(page.getByText(`Saved configuration${config}`)).toBeVisible()
  // Saving the config shows a toast banner that auto-hides after ~5s, so its
  // Dismiss button can disappear (or be briefly covered by a transitioning
  // toast) before the click lands. Tolerate it already being gone.
  await page
    .getByRole('button', { name: 'Dismiss' })
    .click({ timeout: 5000 })
    .catch(() => {})

  await expect(page.locator('tbody > tr')).toHaveCount(2)
  await page.locator('[data-test=delete-all]').click()
  await expect(
    page.getByRole('cell', { name: 'No data available' }),
  ).toBeVisible()

  await toggleMenu(page.locator('[data-test=data-extractor-file]'))
  await page.locator('text=Open Configuration').click()
  await page.locator(`td:has-text("${config}")`).click()
  await page.locator('button:has-text("Ok")').click()
  // Opening the config shows a toast banner that auto-hides after ~5s; tolerate
  // its Dismiss button already being gone before the click lands.
  await page
    .getByRole('button', { name: 'Dismiss' })
    .click({ timeout: 5000 })
    .catch(() => {})
  await expect(page.locator('tbody > tr')).toHaveCount(2)

  // Delete this test configuration
  await toggleMenu(page.locator('[data-test=data-extractor-file]'))
  await page.locator('text=Open Configuration').click()
  await page.locator(`tr:has-text("${config}") [data-test=item-delete]`).click()
  await page.locator('button:has-text("Delete")').click()
  await page.locator('[data-test=open-config-cancel-btn]').click()
})

test('validates dates and times', async ({ page, utils }) => {
  // Date validation
  const d = new Date()
  await expect(page.locator('text=Required')).not.toBeVisible()
  // await page.locator("[data-test=start-date]").click();
  // await page.keyboard.press('Delete')
  await page.locator('[data-test=start-date] input').fill('')
  await expect(page.locator('text=Required')).toBeVisible()
  // Note: Firefox doesn't implement min/max the same way as Chrome
  // Chromium limits you to just putting in the day since it has a min/max value
  // Firefox doesn't appear to limit at all so you need to enter entire date
  // End result is that in Chromium the date gets entered as the 2 digit year
  // e.g. "22", which is fine because even if you go big it will round down.
  // The 'yyyy-MM-dd' format isn't how the date is displayed, but that's how it's
  // filled programmatically. (https://github.com/microsoft/playwright/pull/1676)
  await page
    .locator('[data-test=start-date] input')
    .fill(format(d, 'yyyy-MM-dd'))
  await page.keyboard.press('Tab') // Move focus to trigger validation
  await expect(page.locator('text=Required')).not.toBeVisible()
  await page.locator('[data-test=start-time] input').fill('')
  await expect(page.locator('text=Required')).toBeVisible()
  await page.locator('[data-test=start-time] input').fill('12:15:15')
  await page.keyboard.press('Tab') // Move focus to trigger validation
  await expect(page.locator('text=Required')).not.toBeVisible()
})

test("won't start with 0 items", async ({ page, utils }) => {
  await expect(page.locator('text=Process')).toBeDisabled()
})

test('warns with duplicate item', async ({ page, utils }) => {
  await utils.addTargetPacketItem('INST', 'HEALTH_STATUS', 'TEMP2')
  await page.locator('[data-test=select-send]').click() // Send again
  await expect(
    page.locator('text=This item has already been added'),
  ).toBeVisible()
})

test('warns with no time delta', async ({ page, utils }) => {
  const date = new Date()
  const start = sub(date, { minutes: 1 })
  await page
    .locator('[data-test=start-date] input')
    .fill(format(date, 'yyyy-MM-dd'))
  await page
    .locator('[data-test=start-time] input')
    .fill(format(start, 'HH:mm:ss'))
  await page
    .locator('[data-test=end-date] input')
    .fill(format(date, 'yyyy-MM-dd'))
  await page
    .locator('[data-test=end-time] input')
    .fill(format(start, 'HH:mm:ss'))
  await utils.addTargetPacketItem('INST', 'HEALTH_STATUS', 'TEMP2')
  await page.locator('text=Process').click()
  await expect(
    page.locator('text=Start date/time is equal to end date/time'),
  ).toBeVisible()
})

test('warns with no data', async ({ page, utils }) => {
  const start = sub(new Date(), { seconds: 10 })
  await page
    .locator('[data-test=start-time] input')
    .fill(format(start, 'HH:mm:ss'))
  await page.locator('label:has-text("Command")').click()
  await utils.sleep(500) // Allow the command to switch
  await utils.addTargetPacketItem(
    'EXAMPLE',
    'START',
    'RECEIVED_TIMEFORMATTED *',
  )
  await page.locator('text=Process').click()
  await expect(page.locator('text=No data found')).toBeVisible()
})

test('cancels a process', async ({ page, utils }) => {
  const start = sub(new Date(), { minutes: 2 })
  await page
    .locator('[data-test=start-date] input')
    .fill(format(start, 'yyyy-MM-dd'))
  await page
    .locator('[data-test=start-time] input')
    .fill(format(start, 'HH:mm:ss'))
  let endTime = add(start, { hours: 1 })
  await page
    .locator('[data-test=end-time] input')
    .fill(format(endTime, 'HH:mm:ss'))
  // Set the end-date in case the day wrapped by adding a hour
  await page
    .locator('[data-test=end-date] input')
    .fill(format(endTime, 'yyyy-MM-dd'))
  await utils.addTargetPacketItem('INST', 'ADCS', 'CCSDSVER')
  await page.locator('text=Process').click()
  await expect(
    page.locator('text=End date/time is greater than current date/time'),
  ).toBeVisible()
  await utils.sleep(5000)
  await utils.download(page, 'text=Cancel')
  // Ensure the Cancel button goes back to Process
  await expect(page.locator('text=Process')).toBeVisible()
})

test('adds an entire target', async ({ page, utils }) => {
  await utils.addTargetPacketItem('INST')
  // Includes INST LIMITS_GROUP: 3 groups with an _ENABLED item each plus 5 reserved items
  await expect(page.getByText('1-20 of 351')).toBeVisible()
})

test('adds an entire packet', async ({ page, utils }) => {
  await utils.addTargetPacketItem('INST', 'HEALTH_STATUS')
  await expect(page.getByText('1-20 of 46')).toBeVisible()
})

test('add, edits, deletes items', async ({ page, utils }) => {
  const start = sub(new Date(), { minutes: 1 })
  await page
    .locator('[data-test=start-time] input')
    .fill(format(start, 'HH:mm:ss'))
  await utils.addTargetPacketItem('INST', 'ADCS', 'CCSDSVER')
  await utils.addTargetPacketItem('INST', 'ADCS', 'CCSDSTYPE')
  await utils.addTargetPacketItem('INST', 'ADCS', 'CCSDSSHF')
  await expect(page.locator('tbody > tr')).toHaveCount(3)
  // Delete CCSDSVER by clicking Delete icon
  let row = page.locator('tr:has-text("CCSDSVER")')
  await row.locator('[data-test="delete-row"]').click()
  await expect(page.locator('tbody > tr')).toHaveCount(2)
  // Delete CCSDSTYPE
  row = page.locator('tr:has-text("CCSDSTYPE")')
  await row.locator('[data-test="delete-row"]').click()
  await expect(page.locator('tbody > tr')).toHaveCount(1)
  // Edit CCSDSSHF
  row = page.locator('tr:has-text("CCSDSSHF")')
  await expect(row.locator('td:has-text("CONVERTED")')).toBeVisible()
  await row.locator('[data-test="edit-row"]').click()
  await dropdown(page, 'Value Type').click()
  await page.locator('text=RAW').click()
  await page.locator('button:has-text("CLOSE")').click()
  await expect(row.locator('td:has-text("RAW")')).toBeVisible()

  await utils.download(page, 'text=Process', function (contents) {
    const lines = contents.split('\n')
    expect(lines[0]).toContain('CCSDSSHF (RAW)')
    expect(lines[1]).not.toContain('FALSE')
    expect(lines[1]).toContain('0')
  })
})

test('edit all items', async ({ page, utils }) => {
  const start = sub(new Date(), { minutes: 1 })
  await page
    .locator('[data-test=start-time] input')
    .fill(format(start, 'HH:mm:ss'))
  await utils.addTargetPacketItem('INST', 'ADCS')
  await expect(page.getByText('1-20 of 36')).toBeVisible()
  await expect(page.locator('tr:has-text("CONVERTED")')).toHaveCount(20)
  await page.locator('[data-test=editAll]').click()
  await dropdown(page, 'Value Type').click()
  await page.locator('text=RAW').click()
  await page.locator('button:has-text("Ok")').click()
  await expect(page.locator('tr:has-text("CONVERTED")')).not.toBeVisible()
  await expect(page.locator('tr:has-text("RAW")')).toHaveCount(20)
})

test('processes commands', async ({ page, utils }) => {
  // Preload an ABORT command
  await page.goto('/tools/cmdsender/INST/ABORT/')
  await expect(page.locator('#openc3-app-toolbar')).toContainText(
    'Command Sender',
  )
  await utils.selectTargetPacketItem('INST', 'ABORT')
  await page.locator('[data-test=select-send]').click()
  await expect(page.locator('text=cmd("INST ABORT") sent')).toBeVisible()

  const start = sub(new Date(), { minutes: 1 })
  await page.goto('/tools/dataextractor')
  await expect(page.locator('#openc3-app-toolbar')).toContainText(
    'Data Extractor',
  )
  await page.locator('[data-test="nav-drawer-toggle"]').click()
  await page
    .locator('[data-test=start-date] input')
    .fill(format(start, 'yyyy-MM-dd'))
  await page
    .locator('[data-test=start-time] input')
    .fill(format(start, 'HH:mm:ss'))
  await page.locator('label:has-text("Command")').click()
  await utils.sleep(500) // Allow the command to switch
  await utils.addTargetPacketItem('INST', 'ABORT', 'RECEIVED_TIMEFORMATTED *')
  await utils.download(page, 'text=Process', function (contents) {
    const lines = contents.split('\n')
    expect(lines[1]).toContain('INST')
    expect(lines[1]).toContain('ABORT')
  })
})

test('creates CSV output', async ({ page, utils }) => {
  const start = sub(new Date(), { minutes: 1 })
  await injectAndSetEnd(page, utils)
  await toggleMenu(page.locator('[data-test=data-extractor-file]'))
  await page.locator('text=Comma Delimited').click()
  await page
    .locator('[data-test=start-date] input')
    .fill(format(start, 'yyyy-MM-dd'))
  await page
    .locator('[data-test=start-time] input')
    .fill(format(start, 'HH:mm:ss'))
  await utils.addTargetPacketItem('INST', 'HEALTH_STATUS', 'TEMP1')
  await utils.addTargetPacketItem('INST', 'HEALTH_STATUS', 'TEMP2')

  await utils.download(page, 'text=Process', function (contents) {
    expect(contents).toContain('NaN')
    expect(contents).toContain('Infinity')
    expect(contents).toContain('-Infinity')
    let lines = contents.split('\n')
    expect(lines[0]).toContain('TEMP1')
    expect(lines[0]).toContain('TEMP2')
    expect(lines[0]).toContain(',') // csv
    expect(lines.length).toBeGreaterThan(3) // header plus the injected rows
  })
})

test('creates tab delimited output', async ({ page, utils }) => {
  const start = sub(new Date(), { minutes: 1 })
  await injectAndSetEnd(page, utils)
  await toggleMenu(page.locator('[data-test=data-extractor-file]'))
  await page.locator('text=Tab Delimited').click()
  await page
    .locator('[data-test=start-time] input')
    .fill(format(start, 'HH:mm:ss'))
  await utils.addTargetPacketItem('INST', 'HEALTH_STATUS', 'TEMP1')
  await utils.addTargetPacketItem('INST', 'HEALTH_STATUS', 'TEMP2')

  await utils.download(page, 'text=Process', function (contents) {
    let lines = contents.split('\n')
    expect(lines[0]).toContain('TEMP1')
    expect(lines[0]).toContain('TEMP2')
    expect(lines[0]).toContain('\t') // tab delimited
    expect(lines.length).toBeGreaterThan(3) // header plus the injected rows
  })
})

test('outputs full column names', async ({ page, utils }) => {
  let start = sub(new Date(), { minutes: 1 })
  await toggleMenu(page.locator('[data-test=data-extractor-mode]'))
  await page.locator('text=Full Column Names').click()
  await toggleMenu(page.locator('[data-test=data-extractor-mode]'))
  await page
    .locator('[data-test=start-time] input')
    .fill(format(start, 'HH:mm:ss'))
  await utils.addTargetPacketItem('INST', 'HEALTH_STATUS', 'TEMP1')
  await utils.addTargetPacketItem('INST', 'HEALTH_STATUS', 'TEMP2')

  await utils.download(page, 'text=Process', function (contents) {
    let lines = contents.split('\n')
    expect(lines[0]).toContain('INST HEALTH_STATUS TEMP1')
    expect(lines[0]).toContain('INST HEALTH_STATUS TEMP2')
  })
  await utils.sleep(1000)

  // Switch back and verify
  await toggleMenu(page.locator('[data-test=data-extractor-mode]'))
  await page.locator('text=Normal Columns').click()
  await toggleMenu(page.locator('[data-test=data-extractor-mode]'))
  // Create a new end time so we get a new filename
  start = sub(new Date(), { minutes: 2 })
  await page
    .locator('[data-test=start-time] input')
    .fill(format(start, 'HH:mm:ss'))
  await utils.download(page, 'text=Process', function (contents) {
    expect(contents).toContain('TARGET,PACKET,TEMP1,TEMP2')
  })
})

test('fills values', async ({ page, utils }) => {
  const start = sub(new Date(), { minutes: 1 })
  await toggleMenu(page.locator('[data-test=data-extractor-mode]'))
  await page.locator('text=Fill Down').click()
  await toggleMenu(page.locator('[data-test=data-extractor-mode]'))
  await page
    .locator('[data-test=start-time] input')
    .fill(format(start, 'HH:mm:ss'))
  await toggleMenu(page.locator('[data-test=data-extractor-mode]'))
  await page.locator('text=Full Column Names').click()
  await toggleMenu(page.locator('[data-test=data-extractor-mode]'))
  // Deliberately test with two different packets
  await utils.addTargetPacketItem('INST', 'ADCS', 'CCSDSSEQCNT')
  await utils.addTargetPacketItem('INST', 'HEALTH_STATUS', 'CCSDSSEQCNT')

  await utils.download(page, 'text=Process', function (contents) {
    let lines = contents.split('\n')
    expect(lines[0]).toContain('CCSDSSEQCNT')
    let header3 = lines[0].split(',')[2]
    let adcsFirst = false
    if (header3 === 'INST ADCS CCSDSSEQCNT') {
      adcsFirst = true
    }
    let firstHS = -2
    for (let i = 1; i < lines.length; i++) {
      if (firstHS > 0) {
        if (adcsFirst) {
          let [tgt1, pkt1, adcs1, hs1] = lines[firstHS].split(',')
          let [tgt2, pkt2, adcs2, hs2] = lines[i].split(',')
          expect(tgt1).toEqual(tgt2) // Both INST
          expect(pkt1).toEqual('HEALTH_STATUS')
          expect(pkt2).toEqual('ADCS')
          expect(parseInt(adcs1) + 1).toEqual(parseInt(adcs2)) // ADCS goes up by one each time
          expect(parseInt(hs1)).toBeGreaterThan(1) // Double check for a value
          expect(hs1).toEqual(hs2) // HEALTH_STATUS should be the same
        } else {
          let [tgt1, pkt1, hs1, adcs1] = lines[firstHS].split(',')
          let [tgt2, pkt2, hs2, adcs2] = lines[i].split(',')
          expect(tgt1).toEqual(tgt2) // Both INST
          expect(pkt1).toEqual('HEALTH_STATUS')
          expect(pkt2).toEqual('ADCS')
          expect(parseInt(adcs1) + 1).toEqual(parseInt(adcs2)) // ADCS goes up by one each time
          expect(parseInt(hs1)).toBeGreaterThan(1) // Double check for a value
          expect(hs1).toEqual(hs2) // HEALTH_STATUS should be the same
        }
        break
      } else if (lines[i].includes('HEALTH_STATUS')) {
        // Look for the second line containing HEALTH_STATUS
        if (firstHS === -2) {
          firstHS = -1
        } else {
          firstHS = i
        }
      }
    }
  })
})

test('adds Matlab headers', async ({ page, utils }) => {
  const start = sub(new Date(), { minutes: 1 })
  await toggleMenu(page.locator('[data-test=data-extractor-mode]'))
  await page.locator('text=Matlab Header').click()
  await toggleMenu(page.locator('[data-test=data-extractor-mode]'))
  await page
    .locator('[data-test=start-time] input')
    .fill(format(start, 'HH:mm:ss'))
  await utils.addTargetPacketItem('INST', 'ADCS', 'Q1')
  await utils.addTargetPacketItem('INST', 'ADCS', 'Q2')

  await utils.download(page, 'text=Process', function (contents) {
    expect(contents).toContain('% TIME,TARGET,PACKET,Q1,Q2') // % is matlab
  })
})

test('outputs unique values only', async ({ page, utils }) => {
  const start = sub(new Date(), { minutes: 1 })
  await toggleMenu(page.locator('[data-test=data-extractor-mode]'))
  await page.locator('text=Unique Only').click()
  await toggleMenu(page.locator('[data-test=data-extractor-mode]'))
  await page
    .locator('[data-test=start-time] input')
    .fill(format(start, 'HH:mm:ss'))
  await utils.addTargetPacketItem('INST', 'HEALTH_STATUS', 'CCSDSVER')

  await utils.download(page, 'text=Process', function (contents) {
    let lines = contents.split('\n')
    expect(lines[0]).toContain('CCSDSVER')
    expect(lines.length).toEqual(2) // header and a single value
  })
})

test('works with LATEST', async ({ page, utils }) => {
  await utils.addTargetPacketItem('INST', '[ LATEST ]', 'ITEM4')
  await utils.sleep(500)

  await utils.download(page, 'text=Process', function (contents) {
    expect(contents).toContain('INST,LATEST,HTML')
    expect(contents).toContain('INST,LATEST,XML')
    expect(contents).toContain('INST,LATEST,CBOR')
    expect(contents).toContain('INST,LATEST,JSON')
  })
})

// The DEMO simulator fills TIMESEC / TIMEUS (which PACKET_TIME is derived
// from) with the current time, so packet time always equals received time.
// Inject a stored INST MEMDUMP whose packet time and received time are a year
// apart, years in the past, so each time type selects different data. Stored
// packets don't update the current value table or realtime streams, MEMDUMP has
// no limits, and the sim only sends it when commanded, so other tests never see
// it. Reruns inject the same packet so the row is effectively idempotent.
test('extracts by packet time or received time', async ({ page, utils }) => {
  const packetTime = new Date('2020-01-02T03:04:05Z')
  const receivedTime = new Date('2021-02-03T04:05:06Z')
  const offset = 1571 // OFFSET value which identifies the injected packet

  await utils.injectReceivedTimeMemdump(offset, packetTime, receivedTime)

  // Times are entered in local time like the rest of these tests
  const setRange = async (time: Date) => {
    const start = sub(time, { seconds: 5 })
    const end = add(time, { seconds: 5 })
    await page
      .locator('[data-test=start-date] input')
      .fill(format(start, 'yyyy-MM-dd'))
    await page
      .locator('[data-test=start-time] input')
      .fill(format(start, 'HH:mm:ss'))
    await page
      .locator('[data-test=end-date] input')
      .fill(format(end, 'yyyy-MM-dd'))
    await page
      .locator('[data-test=end-time] input')
      .fill(format(end, 'HH:mm:ss'))
  }
  await utils.addTargetPacketItem('INST', 'MEMDUMP', 'OFFSET')

  // Packet Time is the default and finds the packet by its packet time
  await setRange(packetTime)
  await utils.download(page, 'text=Process', function (contents) {
    const lines = contents.split('\n')
    expect(lines[0]).toEqual('TIME,TARGET,PACKET,OFFSET')
    expect(lines[1]).toEqual(
      `2020-01-02T03:04:05.000000000Z,INST,MEMDUMP,${offset}`,
    )
  })

  // Received Time doesn't find it in the packet time range
  await page.locator('label:has-text("Received Time")').click()
  await page.locator('text=Process').click()
  await expect(
    page.locator(
      'text=No data found for the items in the requested received time range',
    ),
  ).toBeVisible()

  // But does in the received time range, and outputs the received time
  await setRange(receivedTime)
  await utils.download(page, 'text=Process', function (contents) {
    const lines = contents.split('\n')
    expect(lines[0]).toEqual('RECEIVED_TIME,TARGET,PACKET,OFFSET')
    expect(lines[1]).toEqual(
      `2021-02-03T04:05:06.000000000Z,INST,MEMDUMP,${offset}`,
    )
  })
})
