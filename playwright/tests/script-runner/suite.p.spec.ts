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

import { Page } from '@playwright/test'
import { Utilities } from '../../utilities'
import { test, expect } from './../fixture'
import { toggleMenu } from '../../utilities'

test.use({
  toolPath: '/tools/scriptrunner',
  toolName: 'Script Runner',
})

// Opening, saving, or reloading a suite file makes the backend run
// Script.process_suite, which spawns a fresh Ruby/Python interpreter to
// enumerate the suite. Under CI load that synchronous call has been observed
// taking 8-12s (traces show GETs at ~11-12s, save POSTs at ~8.6s), so the
// suite controls (start-suite button, #sr-controls filename, post-run
// re-enable) and the "Saving..." snackbar can take longer than the 10s
// default. Use a generous timeout for assertions gated on that work.
const SUITE_PROCESSING_TIMEOUT = 30000

async function saveAs(page, filename: string) {
  await toggleMenu(page.locator('[data-test=script-runner-file]'))
  await page.locator('text=Save As...').click()
  await page
    .locator('[data-test=file-open-save-filename] input')
    .fill(`INST/procedures/${filename}`)
  await page.locator('[data-test=file-open-save-submit-btn]').click()

  // Handle Overwrite
  await page.waitForTimeout(1000) // hard wait for 1000ms
  // If we see overwrite, handle it
  if (await page.$('text=Are you sure you want to overwrite')) {
    await page.locator('text=Are you sure you want to overwrite').click()
    await page.locator('button:has-text("Overwrite")').click()
  }

  await expect(page.locator('[data-test=start-suite]')).toBeVisible({
    timeout: SUITE_PROCESSING_TIMEOUT,
  })
  await expect(page.locator('#sr-controls')).toContainText(
    `INST/procedures/${filename}`,
    { timeout: SUITE_PROCESSING_TIMEOUT },
  )
}

async function deleteFile(page: Page) {
  await toggleMenu(page.locator('[data-test=script-runner-file]'))
  await page.locator('text=Delete File').click()
  // Wait for the delete to finish: a test that ends first closes the page
  // before the request is sent, leaving the script and its lock behind, and
  // the next run's Save As then finds the script locked
  const deleted = page.waitForResponse(
    (response) =>
      response.request().method() === 'POST' &&
      /\/script-api\/scripts\/.*\/delete$/.test(
        new URL(response.url()).pathname,
      ),
  )
  await page.locator('button:has-text("Delete")').click()
  expect((await deleted).status()).toBe(200)
}

// Run by clicking on the passed startLocator and then wait for the results dialog
// Call the checker function to verify the textarea has the desired results
// and finally click OK to close the dialog
async function runAndCheckResults(
  page,
  utils,
  startLocator,
  validator,
  download = false,
) {
  await page.locator(startLocator).click()
  // Wait for the results ... allow for additional time
  await expect(page.locator('[role=dialog]')).toContainText('Script Results', {
    timeout: 30000,
  })
  // Allow the caller to validate the results
  validator(await page.inputValue('[role=dialog] >> textarea'))

  // Downloading the report is additional processing so we make it optional
  if (download) {
    await utils.download(
      page,
      'button:has-text("Download")',
      function (contents: string) {
        expect(contents).toContain('Script Report')
        validator(contents)
      },
    )
  }
  await page.locator('button:has-text("Ok")').click()
  await expect(page.locator('[role=dialog]')).not.toBeVisible()

  // Verify we're ready to run again. scriptComplete() reloads the file, which
  // re-runs process_suite, so allow the same generous timeout here.
  await expect(page.locator('[data-test=start-suite]')).toBeEnabled({
    timeout: SUITE_PROCESSING_TIMEOUT,
  })
  await expect(page.locator('[data-test=start-group]')).toBeEnabled()
  await expect(page.locator('[data-test=start-script]')).toBeEnabled()
}

async function suiteTemplate(page, utils, type) {
  await toggleMenu(page.locator('[data-test=script-runner-file]'))
  await page.getByText('New Suite').hover()
  await page.getByText(type, { exact: true }).click()
  await utils.sleep(1000)
  // Verify the drop downs are populated (gated on process_suite, see above)
  await expect(page.getByText('Suite:TestSuiteSuite:')).toBeEnabled({
    timeout: SUITE_PROCESSING_TIMEOUT,
  })
  await expect(page.getByText('Group:PowerGroup:')).toBeEnabled()
  await expect(page.getByText('Script:power_onScript:')).toBeEnabled()
  // Verify Suite Start buttons are enabled
  await expect(page.locator('[data-test=start-suite]')).toBeEnabled()
  await expect(page.locator('[data-test=start-group]')).toBeEnabled()
  await expect(page.locator('[data-test=start-script]')).toBeEnabled()
}

test('generates a ruby suite template', async ({ page, utils }) => {
  await suiteTemplate(page, utils, 'Ruby')
  await expect(
    page
      .locator('pre')
      .filter({ hasText: "require 'openc3/script/suite.rb'" })
      .first(),
  ).toBeVisible()
})

test('generates a python suite template', async ({ page, utils }) => {
  await suiteTemplate(page, utils, 'Python')
  await expect(
    page
      .locator('pre')
      .filter({ hasText: 'from openc3.script.suite import Suite, Group' })
      .first(),
  ).toBeVisible()
})

test('loads Suite controls when opening a suite', async ({ page, utils }) => {
  // Open the file
  await toggleMenu(page.locator('[data-test=script-runner-file]'))
  await page.locator('text=Open File').click()
  await expect(
    page.locator('[role=dialog]').getByText('INST2', { exact: true }),
  ).toBeVisible()
  await page
    .locator('[data-test=file-open-save-search] input')
    .fill('my_script_suite.rb')
  await expect(
    page.locator('[role=dialog] >> text=my_script_suite'),
  ).toBeVisible()
  await page.locator('[role=dialog] >> text=my_script_suite').click()
  await page.locator('[data-test=file-open-save-submit-btn]').click()
  await expect(page.locator('#sr-controls')).toContainText(
    `INST/procedures/my_script_suite.rb`,
    { timeout: SUITE_PROCESSING_TIMEOUT },
  )
  // Verify defaults in the Suite options
  await expect(page.locator('[data-test=pause-on-error] input')).toBeChecked()
  await expect(page.locator('[data-test=manual] input')).toBeChecked()
  await expect(
    page.locator('[data-test=continue-after-error] input'),
  ).toBeChecked()
  await expect(page.locator('[data-test=loop] input')).not.toBeChecked()
  await expect(
    page.locator('[data-test=abort-after-error] input'),
  ).not.toBeChecked()
  await expect(
    page.locator('[data-test=break-loop-on-error] input'),
  ).toBeDisabled()
  // Verify the drop downs are populated
  await expect(page.getByText('Suite:MySuiteSuite:')).toBeEnabled()
  await expect(page.getByText('Group:ExampleGroupGroup:')).toBeEnabled()
  await expect(page.getByText('Script:2Script:')).toBeEnabled()
  // // Verify Suite Start buttons are enabled
  await expect(page.locator('[data-test=start-suite]')).toBeEnabled()
  await expect(page.locator('[data-test=start-group]')).toBeEnabled()
  await expect(page.locator('[data-test=start-script]')).toBeEnabled()
  // Verify Script Start button is disabled
  await expect(page.locator('[data-test=start-button]')).toBeDisabled()

  // Verify Suite controls go away when loading a normal script
  await toggleMenu(page.locator('[data-test=script-runner-file]'))
  await page.locator('text=Open File').click()
  await expect(
    page.locator('[role=dialog]').getByText('INST2', { exact: true }),
  ).toBeVisible()
  await page
    .locator('[data-test=file-open-save-search] input')
    .fill('disconnect.rb')
  await expect(page.locator('[role=dialog] >> text=disconnect')).toBeVisible()
  await page.locator('[role=dialog] >> text=disconnect').click()
  await page.locator('[data-test=file-open-save-submit-btn]').click()
  await expect(page.locator('#sr-controls')).toContainText(
    `INST/procedures/disconnect.rb`,
  )
  await expect(page.locator('[data-test=start-suite]')).not.toBeVisible()
  await expect(page.locator('[data-test=start-group]')).not.toBeVisible()
  await expect(page.locator('[data-test=start-script]')).not.toBeVisible()
  await expect(page.locator('[data-test=setup-suite]')).not.toBeVisible()
  await expect(page.locator('[data-test=setup-group]')).not.toBeVisible()
  await expect(page.locator('[data-test=teardown-suite]')).not.toBeVisible()
  await expect(page.locator('[data-test=teardown-group]')).not.toBeVisible()
})

test('disables all suite buttons when running', async ({ page, utils }) => {
  test.slow()
  await page.locator('textarea').fill(`require "openc3/script/suite.rb"
class TestGroup < OpenC3::Group
  def test_test
    wait
  end
end
class TestSuite < OpenC3::Suite
  def initialize
    super()
    add_group("TestGroup")
  end
end`)
  await saveAs(page, 'test_suite_buttons.rb')

  await page.locator('[data-test=start-script]').click()
  await expect(page.locator('[data-test=state] input')).toHaveValue(
    /waiting \d+s/,
    {
      timeout: 20000,
    },
  )
  // After script starts the Script Start/Go and all Suite buttons should be disabled
  await expect(page.locator('[data-test=start-suite]')).toBeDisabled()
  await expect(page.locator('[data-test=start-group]')).toBeDisabled()
  await expect(page.locator('[data-test=start-script]')).toBeDisabled()
  await expect(page.locator('[data-test=setup-suite]')).toBeDisabled()
  await expect(page.locator('[data-test=setup-group]')).toBeDisabled()
  await expect(page.locator('[data-test=teardown-suite]')).toBeDisabled()
  await expect(page.locator('[data-test=teardown-group]')).toBeDisabled()
  await utils.sleep(2000)

  // Navigate to another tool and back to verify we can resume the script
  await page.goto('/tools/cmdsender')
  await expect(page.locator('#openc3-app-toolbar')).toContainText(
    'Command Sender',
  )
  await utils.sleep(1000)
  await page.goto('/tools/scriptrunner')
  await expect(page.locator('#openc3-app-toolbar')).toContainText(
    'Script Runner',
  )

  // Manually connect to the script
  await toggleMenu(page.locator('[data-test=script-runner-script]'))
  await page.getByText('Execution Status').click()
  await page.getByRole('tab', { name: 'Running Scripts' }).click()
  const table = page.locator('[data-test="running-scripts"]')
  const runningScriptRow = table
    .locator('tr', { hasText: 'test_suite_buttons.rb' })
    .filter({ visible: true })
    .first()
  await utils.sleep(200) // Allow the tab to render fully
  await runningScriptRow.getByRole('button', { name: 'Connect' }).click()
  await expect(page.locator('[data-test=state] input')).toHaveValue(
    /waiting \d+s/,
    { timeout: 20000 },
  )
  await expect(
    page.locator('[data-test="select-suite"]').getByText('TestSuite'),
  ).toBeVisible()
  await expect(
    page.locator('[data-test="select-group"]').getByText('TestGroup'),
  ).toBeVisible()
  await expect(
    page.locator('[data-test="select-script"]').getByText('test'),
  ).toBeVisible()
  await utils.sleep(2000)
  await page.locator('[data-test=go-button]').click()
  // Verify clicking Go actually resumed the script (left the waiting state).
  // This gives a clearer failure than the results dialog timeout if Go is a no-op.
  await expect(page.locator('[data-test=state] input')).not.toHaveValue(
    /waiting \d+s/,
    { timeout: 20000 },
  )
  // Wait for the results
  await expect(page.locator('[role=dialog]')).toContainText('Script Results', {
    timeout: 30000,
  })
  await page.locator('button:has-text("Ok")').click()
  await deleteFile(page)
})

async function startsSuite(page: Page, utils: Utilities, type: string) {
  if (type === 'Ruby') {
    await page.locator('textarea').fill(`require "openc3/script/suite.rb"
  class TestGroup < OpenC3::Group
    def test_test; puts "test"; end
  end
  class TestSuite < OpenC3::Suite
    def setup; OpenC3::Group.puts("setup"); end
    def teardown; OpenC3::Group.puts("teardown"); end
    def initialize
      super()
      add_group("TestGroup")
    end
  end`)
    await saveAs(page, 'test_suite1.rb')
  } else {
    // Python
    await page.locator('textarea')
      .fill(`from openc3.script.suite import Suite, Group
class TestGroup(Group):
  def test_test(self):
    print("test")
class TestSuite(Suite):
  def setup(self):
    Group.print("setup")
  def teardown(self):
    Group.print("teardown")
  def __init__(self):
    super().__init__()
    self.add_group(TestGroup)
`)
    await saveAs(page, 'test_suite1.py')
  }

  // Verify the suite startup, teardown buttons are enabled
  await expect(page.locator('[data-test=setup-suite]')).toBeEnabled()
  await expect(page.locator('[data-test=teardown-suite]')).toBeEnabled()
  await runAndCheckResults(
    page,
    utils,
    '[data-test=setup-suite]',
    function (textarea: string) {
      expect(textarea).toMatch('setup:PASS')
      expect(textarea).toMatch('Total Tests: 1')
      expect(textarea).toMatch('Pass: 1')
    },
  )

  // Run suite teardown
  await runAndCheckResults(
    page,
    utils,
    '[data-test=teardown-suite]',
    function (textarea: string) {
      expect(textarea).toMatch('teardown:PASS')
      expect(textarea).toMatch('Total Tests: 1')
      expect(textarea).toMatch('Pass: 1')
    },
  )

  // Run suite
  await runAndCheckResults(
    page,
    utils,
    '[data-test=start-suite]',
    function (textarea: string) {
      expect(textarea).toMatch('setup:PASS')
      expect(textarea).toMatch('teardown:PASS')
      expect(textarea).toMatch('Total Tests: 3')
      expect(textarea).toMatch('Pass: 3')
    },
    true,
  )

  // Verify we can download the report in the various formats
  const scriptName = type === 'Ruby' ? 'test_suite1.rb' : 'test_suite1.py'
  await toggleMenu(page.locator('[data-test="script-runner-script"]'))
  await page.getByText('Execution Status').click()
  await utils.sleep(1000)
  await page
    .locator('[data-test="completed-scripts"] tr', { hasText: scriptName })
    .getByRole('button')
    .nth(4)
    .click()
  await utils.download(page, 'text=Download as Text', function (contents) {
    expect(contents).toContain('--- Script Report ---')
    expect(contents).toContain('--- Test Summary ---')
    expect(contents).toContain('Pass: 3')
    expect(contents).toContain('Skip: 0')
    expect(contents).toContain('Fail: 0')
  })

  // Wait for the download menu to fully close before reopening
  await expect(page.locator('text=Download as Text')).not.toBeVisible()
  await page
    .locator('[data-test="completed-scripts"] tr', { hasText: scriptName })
    .getByRole('button')
    .nth(4)
    .click()
  await utils.download(page, 'text=Download as CTRF', function (contents) {
    expect(contents).toContain('"reportFormat":"CTRF')
    let json = JSON.parse(contents)
    expect(json.results.summary.tests).toEqual(3)
    expect(json.results.summary.passed).toEqual(3)
    expect(json.results.summary.skipped).toEqual(0)
    expect(json.results.summary.failed).toEqual(0)
  })
  await page.keyboard.press('Escape')

  // Rewrite the script but remove setup and teardown
  await page.locator('.ace_content').click()
  if (process.platform === 'darwin') {
    await page.keyboard.press('Meta+A')
  } else {
    await page.keyboard.press('Control+A')
  }
  await utils.sleep(1000)
  await page.keyboard.press('Backspace')
  await utils.sleep(1000)

  await page.locator('.ace_content').click()
  if (process.platform === 'darwin') {
    await page.keyboard.press('Meta+A')
  } else {
    await page.keyboard.press('Control+A')
  }
  await utils.sleep(1000)
  await page.keyboard.press('Backspace')
  await utils.sleep(1000)

  if (type === 'Ruby') {
    await page.locator('textarea').fill(`require "openc3/script/suite.rb"
  class TestGroup < OpenC3::Group
    def test_test; puts "test"; end
  end
  class TestSuite < OpenC3::Suite
    def initialize
      super()
      add_group("TestGroup")
    end
  end`)
  } else {
    // Python
    await page.locator('textarea')
      .fill(`from openc3.script.suite import Suite, Group
class TestGroup(Group):
  def test_test(self):
    print("test")
class TestSuite(Suite):
  def __init__(self):
    super().__init__()
    self.add_group(TestGroup)
`)
  }
  await utils.sleep(1000)
  // Verify filename is marked as edited
  await expect(page.locator('#sr-controls')).toContainText('*')
  // Save the new values which should refresh the controls
  if (process.platform === 'darwin') {
    await page.keyboard.press('Meta+S')
  } else {
    await page.keyboard.press('Control+S')
  }
  // Wait for save to complete before continuing. The save runs process_suite,
  // so the "Saving..." snackbar can linger longer than the 10s default.
  await expect(page.getByText('Saving...')).not.toBeVisible({
    timeout: SUITE_PROCESSING_TIMEOUT,
  })

  // Verify the suite startup, teardown buttons are disabled
  await expect(page.locator('[data-test=setup-suite]')).toBeDisabled()
  await expect(page.locator('[data-test=teardown-suite]')).toBeDisabled()

  await deleteFile(page)
}

test('starts a ruby suite', async ({ page, utils }) => {
  test.slow()
  await startsSuite(page, utils, 'Ruby')
})

test('starts a python suite', async ({ page, utils }) => {
  test.slow()
  await startsSuite(page, utils, 'Python')
})

test('starts a group', async ({ page, utils }) => {
  test.slow()

  await page.locator('textarea').fill(`require "openc3/script/suite.rb"
class TestGroup1 < OpenC3::Group
  def setup; OpenC3::Group.puts("setup"); end
  def teardown; OpenC3::Group.puts("teardown"); end
  def test_test1; puts "test"; end
end
class TestGroup2 < OpenC3::Group
  def test_test2; puts "test"; end
end
class TestSuite < OpenC3::Suite
  def initialize
    super()
    add_group("TestGroup1")
    add_group("TestGroup2")
  end
end`)
  await saveAs(page, 'test_suite2.rb')

  // Verify the group startup, teardown buttons are enabled
  await expect(page.locator('[data-test=setup-group]')).toBeEnabled()
  await expect(page.locator('[data-test=teardown-group]')).toBeEnabled()
  await runAndCheckResults(
    page,
    utils,
    '[data-test=setup-group]',
    function (textarea: string) {
      expect(textarea).toMatch('setup:PASS')
      expect(textarea).toMatch('Total Tests: 1')
      expect(textarea).toMatch('Pass: 1')
    },
  )

  // Run group teardown
  await runAndCheckResults(
    page,
    utils,
    '[data-test=teardown-group]',
    function (textarea: string) {
      expect(textarea).toMatch('teardown:PASS')
      expect(textarea).toMatch('Total Tests: 1')
      expect(textarea).toMatch('Pass: 1')
    },
  )

  // Run group
  await runAndCheckResults(
    page,
    utils,
    '[data-test=start-group]',
    function (textarea: string) {
      expect(textarea).toMatch('setup:PASS')
      expect(textarea).toMatch('teardown:PASS')
      expect(textarea).toMatch('Total Tests: 3')
      expect(textarea).toMatch('Pass: 3')
    },
  )

  // Rewrite the script but remove setup and teardown
  await utils.sleep(500)
  await page.locator('.ace_content').click()
  if (process.platform === 'darwin') {
    await page.keyboard.press('Meta+A')
  } else {
    await page.keyboard.press('Control+A')
  }
  await utils.sleep(1000)
  await page.keyboard.press('Backspace')
  await utils.sleep(1000)

  await page.locator('.ace_content').click()
  if (process.platform === 'darwin') {
    await page.keyboard.press('Meta+A')
  } else {
    await page.keyboard.press('Control+A')
  }
  await utils.sleep(1000)
  await page.keyboard.press('Backspace')
  await utils.sleep(1000)

  await page.locator('textarea').fill(`require "openc3/script/suite.rb"
class TestGroup1 < OpenC3::Group
  def test_test1; puts "test"; end
end
class TestGroup2 < OpenC3::Group
  def test_test2; puts "test"; end
end
class TestSuite < OpenC3::Suite
  def initialize
    super()
    add_group("TestGroup1")
    add_group("TestGroup2")
  end
end`)
  await utils.sleep(1000)
  // Verify filename is marked as edited
  await expect(page.locator('#sr-controls')).toContainText('*')
  // Save the new values which should refresh the controls
  if (process.platform === 'darwin') {
    await page.keyboard.press('Meta+S')
  } else {
    await page.keyboard.press('Control+S')
  }
  // Wait for save to complete before continuing. The save runs process_suite,
  // so the "Saving..." snackbar can linger longer than the 10s default.
  await expect(page.getByText('Saving...')).not.toBeVisible({
    timeout: SUITE_PROCESSING_TIMEOUT,
  })

  // Verify the group startup, teardown buttons are disabled
  await expect(page.locator('[data-test=setup-group]')).toBeDisabled()
  await expect(page.locator('[data-test=teardown-group]')).toBeDisabled()

  await deleteFile(page)
})

test('starts a script', async ({ page, utils }) => {
  await page.locator('textarea').fill(`require "openc3/script/suite.rb"
class TestGroup < OpenC3::Group
  def test_test1; puts "test1"; end
  def test_test2; puts "test2"; end
end
class TestSuite < OpenC3::Suite
  def initialize
    super()
    add_group("TestGroup")
  end
end`)
  await saveAs(page, 'test_suite3.rb')
  // Run script
  await runAndCheckResults(
    page,
    utils,
    '[data-test=start-script]',
    function (textarea: string) {
      expect(textarea).toMatch('test1')
      expect(textarea).toMatch('Total Tests: 1')
      expect(textarea).toMatch('Pass: 1')
    },
  )
  await deleteFile(page)
})

test('handles manual mode', async ({ page, utils }) => {
  await page.locator('textarea').fill(`require "openc3/script/suite.rb"
class TestGroup < OpenC3::Group
  def test_test1; OpenC3::Group.puts "manual1" if $manual; end
  def test_test2; OpenC3::Group.puts "manual2" unless $manual; end
end
class TestSuite < OpenC3::Suite
  def initialize
    super()
    add_group("TestGroup")
  end
end`)
  await saveAs(page, 'test_suite4.rb')

  // Run group
  await runAndCheckResults(
    page,
    utils,
    '[data-test=start-group]',
    function (textarea: string) {
      expect(textarea).toMatch('Manual = true')
      expect(textarea).toMatch('manual1')
      expect(textarea).not.toMatch('manual2')
      expect(textarea).toMatch('Total Tests: 2')
      expect(textarea).toMatch('Pass: 2')
    },
  )
  await page.locator('label:has-text("Manual")').click() // uncheck Manual
  // Run group
  await runAndCheckResults(
    page,
    utils,
    '[data-test=start-group]',
    function (textarea: string) {
      expect(textarea).toMatch('Manual = false')
      expect(textarea).not.toMatch('manual1')
      expect(textarea).toMatch('manual2')
      expect(textarea).toMatch('Total Tests: 2')
      expect(textarea).toMatch('Pass: 2')
    },
  )
  await deleteFile(page)
})
