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
import { test, expect } from './../fixture'

test.use({
  toolPath: '/tools/scriptrunner',
  toolName: 'Script Runner',
})

test('keeps a debug command history', async ({ page, utils }) => {
  await page.locator('textarea').fill(`x = 12345
wait
puts "x:#{x}"
puts "one"
puts "two"`)
  await page.locator('[data-test=start-button]').click()
  await expect(page.locator('[data-test=state] input')).toHaveValue(
    /waiting \d+s/,
    {
      timeout: 20000,
    },
  )
  await page.locator('[data-test=debug-button]').click()
  await expect(page.locator('[data-test=debug-text]')).toBeVisible()
  await page.locator('[data-test=debug-text]').locator('input').fill('x')
  await page.keyboard.press('Enter')
  await expect(page.locator('[data-test=output-messages]')).toContainText(
    '12345',
  )
  await page
    .locator('[data-test=debug-text]')
    .locator('input')
    .fill('puts "abc123!"')
  await page.keyboard.press('Enter')
  await expect(page.locator('[data-test=output-messages]')).toContainText(
    'abc123!',
  )
  await page
    .locator('[data-test=debug-text]')
    .locator('input')
    .fill('x = 67890')
  await page.keyboard.press('Enter')
  // Test the history
  await page.locator('[data-test=debug-text]').click()
  await page.keyboard.press('ArrowUp')
  expect(await page.inputValue('[data-test=debug-text] input')).toMatch(
    'x = 67890',
  )
  await page.keyboard.press('ArrowUp')
  expect(await page.inputValue('[data-test=debug-text] input')).toMatch(
    'puts "abc123!"',
  )
  await page.keyboard.press('ArrowUp')
  expect(await page.inputValue('[data-test=debug-text] input')).toMatch('x')
  await page.keyboard.press('ArrowUp') // history wraps
  expect(await page.inputValue('[data-test=debug-text] input')).toMatch(
    'x = 67890',
  )
  await page.keyboard.press('ArrowDown')
  expect(await page.inputValue('[data-test=debug-text] input')).toMatch('x')
  await page.keyboard.press('ArrowDown')
  expect(await page.inputValue('[data-test=debug-text] input')).toMatch(
    'puts "abc123!"',
  )
  await page.keyboard.press('ArrowDown')
  expect(await page.inputValue('[data-test=debug-text] input')).toMatch(
    'x = 67890',
  )
  await page.keyboard.press('ArrowDown') // history wraps
  expect(await page.inputValue('[data-test=debug-text] input')).toMatch('x')
  await page.keyboard.press('Escape') // clear the debug
  expect(await page.inputValue('[data-test=debug-text] input')).toMatch('')
  // Step
  await page.locator('[data-test=step-button]').click()
  await expect(page.locator('[data-test=state] input')).toHaveValue(
    /paused \d+s/,
  )
  await page.locator('[data-test=step-button]').click()
  await expect(page.locator('[data-test=state] input')).toHaveValue(
    /paused \d+s/,
  )
  // Go
  await page.locator('[data-test=go-button]').click()
  await expect(page.locator('[data-test=state] input')).toHaveValue('completed')
  // Verify we were able to change the 'x' variable
  await expect(page.locator('[data-test=output-messages]')).toContainText(
    'x:67890',
  )

  await page.locator('[data-test=debug-button]').click()
  await expect(page.locator('[data-test=debug-text]')).not.toBeVisible()
})

// Starts the goto script and steps once so it is paused on line 2
async function pauseOnSecondLine(page: Page) {
  await page.locator('textarea').fill(`wait
puts "line two"
puts "line three"
puts "line four"`)
  await page.locator('[data-test=start-button]').click()
  await expect(page.locator('[data-test=state] input')).toHaveValue(
    /waiting \d+s/,
    {
      timeout: 20000,
    },
  )
  await page.locator('[data-test=debug-button]').click()
  await page.locator('[data-test=step-button]').click()
  await expect(page.locator('[data-test=state] input')).toHaveValue(
    /paused \d+s/,
  )
}

test('goto button moves execution without running the line', async ({
  page,
  utils,
}) => {
  await pauseOnSecondLine(page)
  await page.locator('[data-test=goto-line] input').fill('3')
  await page.locator('[data-test=goto-button]').click()
  // Lands paused on line 3 without running it
  await expect(page.locator('[data-test=state] input')).toHaveValue(
    /paused \d+s/,
  )
  await expect(page.locator('.ace_gutter-active-line')).toHaveText('3')
  await expect(page.locator('[data-test=output-messages]')).not.toContainText(
    'line three',
  )
  // Step runs the line we jumped to
  await page.locator('[data-test=step-button]').click()
  await expect(page.locator('[data-test=output-messages]')).toContainText(
    'line three',
  )
  await page.locator('[data-test=go-button]').click()
  await expect(page.locator('[data-test=state] input')).toHaveValue('completed')
  await expect(page.locator('[data-test=output-messages]')).toContainText(
    'line four',
  )
  await expect(page.locator('[data-test=output-messages]')).not.toContainText(
    'line two',
  )
})

test('GOTO at the debug prompt moves execution', async ({ page, utils }) => {
  await pauseOnSecondLine(page)
  await page.locator('[data-test=debug-text] input').fill('GOTO 4')
  await page.keyboard.press('Enter')
  await expect(page.locator('.ace_gutter-active-line')).toHaveText('4')
  await expect(page.locator('[data-test=state] input')).toHaveValue(
    /paused \d+s/,
  )
  await page.locator('[data-test=go-button]').click()
  await expect(page.locator('[data-test=state] input')).toHaveValue('completed')
  await expect(page.locator('[data-test=output-messages]')).toContainText(
    'line four',
  )
  await expect(page.locator('[data-test=output-messages]')).not.toContainText(
    'line two',
  )
  await expect(page.locator('[data-test=output-messages]')).not.toContainText(
    'line three',
  )
})

test('goto before start runs the script from that line', async ({
  page,
  utils,
}) => {
  await page.locator('textarea').fill(`puts "line one"
puts "line two"
puts "line three"`)
  await page.locator('[data-test=debug-button]').click()
  await page.locator('[data-test=goto-line] input').fill('2')
  await page.locator('[data-test=goto-button]').click()
  await expect(page.locator('.ace_gutter-active-line')).toHaveText('2')
  await expect(page.locator('.startLineMarker')).toHaveCount(1)
  await page.locator('[data-test=start-button]').click()
  await expect(page.locator('[data-test=state] input')).toHaveValue(
    'completed',
    { timeout: 20000 },
  )
  await expect(page.locator('[data-test=output-messages]')).toContainText(
    'line three',
  )
  await expect(page.locator('[data-test=output-messages]')).toContainText(
    'line two',
  )
  await expect(page.locator('[data-test=output-messages]')).not.toContainText(
    'line one',
  )
})

test('GOTO at the debug prompt before start sets the start line', async ({
  page,
  utils,
}) => {
  await page.locator('textarea').fill(`puts "line one"
puts "line two"
puts "line three"`)
  await page.locator('[data-test=debug-button]').click()
  await page.locator('[data-test=debug-text] input').fill('GOTO 3')
  await page.keyboard.press('Enter')
  await expect(page.locator('.ace_gutter-active-line')).toHaveText('3')
  await page.locator('[data-test=start-button]').click()
  await expect(page.locator('[data-test=state] input')).toHaveValue(
    'completed',
    { timeout: 20000 },
  )
  await expect(page.locator('[data-test=output-messages]')).toContainText(
    'line three',
  )
  await expect(page.locator('[data-test=output-messages]')).not.toContainText(
    'line two',
  )
})

test('editing the script clears a goto start line', async ({ page, utils }) => {
  await page.locator('textarea').fill(`puts "line one"
puts "line two"`)
  await page.locator('[data-test=debug-button]').click()
  await page.locator('[data-test=goto-line] input').fill('2')
  await page.locator('[data-test=goto-button]').click()
  await expect(page.locator('.startLineMarker')).toHaveCount(1)
  await page.locator('textarea').press('End')
  await page.locator('textarea').type(' # edited')
  await expect(page.locator('.startLineMarker')).toHaveCount(0)
})

test('Clear Goto Line makes Start run from the top', async ({
  page,
  utils,
}) => {
  await page.locator('textarea').fill(`puts "line one"
puts "line two"`)
  await page.locator('[data-test=debug-button]').click()
  await page.locator('[data-test=goto-line] input').fill('2')
  await page.locator('[data-test=goto-button]').click()
  await expect(page.locator('.startLineMarker')).toHaveCount(1)
  await page.locator('.ace_content').click({ button: 'right' })
  await page.locator('[data-test=clear-goto-line]').click()
  await expect(page.locator('.startLineMarker')).toHaveCount(0)
  // Only offered while a Goto start line is set
  await page.locator('.ace_content').click({ button: 'right' })
  await expect(page.getByText('Execute Selection')).toBeVisible()
  await expect(page.locator('[data-test=clear-goto-line]')).toHaveCount(0)
  // Vuetify can drop an Escape sent right after the menu opens, so retry
  await expect(async () => {
    await page.keyboard.press('Escape')
    await expect(page.getByText('Execute Selection')).toBeHidden({
      timeout: 500,
    })
  }).toPass()

  await page.locator('[data-test=start-button]').click()
  await expect(page.locator('[data-test=state] input')).toHaveValue(
    'completed',
    { timeout: 20000 },
  )
  await expect(page.locator('[data-test=output-messages]')).toContainText(
    'line one',
  )
})

// The parent script writes a child procedure, calls it with start(), and keeps
// running afterward. The child waits on line 2 so the test can pause there and
// Goto line 4, skipping line 3. A Goto in a started file finishes that file and
// returns to the caller, so the parent must still print 'parent done'. Before
// that fix the Goto completed the whole script and the parent stopped.
const gotoInStartedFile = [
  {
    language: 'ruby',
    parent: (child: string) => `puts "parent one"
child = "${child}"
put_target_file(child, "puts 'child one'\\nwait\\nputs 'child skipped'\\nputs 'child four'\\n")
begin
  start(child)
ensure
  delete_target_file(child)
end
puts "parent done"`,
    child: (suffix: string) => `INST/procedures/goto_child_${suffix}.rb`,
  },
  {
    language: 'python',
    // The import makes Script Runner treat the untitled buffer as Python
    parent: (child: string) => `import time
print("parent one")
child = "${child}"
put_target_file(child, "print('child one')\\nwait()\\nprint('child skipped')\\nprint('child four')\\n")
try:
    start(child)
finally:
    delete_target_file(child)
print("parent done")`,
    child: (suffix: string) => `INST2/procedures/goto_child_${suffix}.py`,
  },
]

for (const { language, parent, child } of gotoInStartedFile) {
  test(`goto in a ${language} started file returns to the calling script`, async ({
    page,
    utils,
  }, testInfo) => {
    // Unique per browser and retry since the parallel projects share the bucket
    const childFile = child(
      `${testInfo.project.name}_${testInfo.retry}_${Date.now()}`,
    )
    await page.locator('textarea').fill(parent(childFile))
    await page.locator('[data-test=start-button]').click()
    // Waiting on line 2 of the child
    await expect(page.locator('[data-test=state] input')).toHaveValue(
      /waiting \d+s/,
      { timeout: 20000 },
    )
    await expect(page.locator('[data-test=output-messages]')).toContainText(
      'child one',
    )

    // Step pauses on the wait line (line 2 of the child)
    await page.locator('[data-test=debug-button]').click()
    await page.locator('[data-test=step-button]').click()
    await expect(page.locator('[data-test=state] input')).toHaveValue(
      /paused \d+s/,
    )
    await expect(page.locator('.ace_gutter-active-line')).toHaveText('2')

    // Goto line 4 of the child without running line 3
    await page.locator('[data-test=goto-line] input').fill('4')
    await page.locator('[data-test=goto-button]').click()
    await expect(page.locator('.ace_gutter-active-line')).toHaveText('4')
    await expect(page.locator('[data-test=state] input')).toHaveValue(
      /paused \d+s/,
    )

    await page.locator('[data-test=go-button]').click()
    await expect(page.locator('[data-test=state] input')).toHaveValue(
      'completed',
      { timeout: 20000 },
    )
    const output = page.locator('[data-test=output-messages]')
    await expect(output).toContainText('child four')
    // The parent kept running after the child finished
    await expect(output).toContainText('parent done')
    await expect(output).not.toContainText('child skipped')
  })
}

// Goto runs from its line to the end of the file as top level code, so a line
// inside a method body would run outside the method. Both languages refuse it,
// leave the script paused where it was, and running on goes through the method.
const gotoIntoMethod = [
  {
    language: 'ruby',
    script: `def collect
  wait
  puts "method skipped"
  puts "method end"
end
collect()
puts "script done"`,
    pausedLine: '2',
    gotoLine: '4',
    error: 'Cannot start at line 4',
  },
  {
    language: 'python',
    // The import makes Script Runner treat the untitled buffer as Python
    script: `import time
def collect():
    wait()
    print("method skipped")
    print("method end")
collect()
print("script done")`,
    pausedLine: '3',
    gotoLine: '5',
    error: 'Cannot start at line 5 of',
  },
]

for (const {
  language,
  script,
  pausedLine,
  gotoLine,
  error,
} of gotoIntoMethod) {
  test(`goto into a ${language} method body is refused`, async ({
    page,
    utils,
  }) => {
    await page.locator('textarea').fill(script)
    await page.locator('[data-test=start-button]').click()
    await expect(page.locator('[data-test=state] input')).toHaveValue(
      /waiting \d+s/,
      { timeout: 20000 },
    )
    // Step pauses on the wait line inside the method
    await page.locator('[data-test=debug-button]').click()
    await page.locator('[data-test=step-button]').click()
    await expect(page.locator('[data-test=state] input')).toHaveValue(
      /paused \d+s/,
    )
    await expect(page.locator('.ace_gutter-active-line')).toHaveText(pausedLine)

    await page.locator('[data-test=goto-line] input').fill(gotoLine)
    await page.locator('[data-test=goto-button]').click()
    const output = page.locator('[data-test=output-messages]')
    await expect(output).toContainText(error)
    if (language === 'python') {
      await expect(output).toContainText("inside the method 'collect'")
    } else {
      await expect(output).toContainText('inside a method or block')
    }
    // Nothing ran and the script is still paused where it was
    await expect(page.locator('[data-test=state] input')).toHaveValue(
      /paused \d+s/,
    )
    await expect(page.locator('.ace_gutter-active-line')).toHaveText(pausedLine)
    await expect(output).not.toContainText('method end')

    // Go runs the rest of the method, then returns to the caller
    await page.locator('[data-test=go-button]').click()
    await expect(page.locator('[data-test=state] input')).toHaveValue(
      'completed',
      { timeout: 20000 },
    )
    await expect(output).toContainText('method skipped')
    await expect(output).toContainText('method end')
    await expect(output).toContainText('script done')
  })
}

test('retries failed checks', async ({ page, utils }) => {
  await page.locator('textarea').fill('check_expression("1 == 2")')
  await page.locator('[data-test=start-button]').click()
  await expect(page.locator('[data-test=state] input')).toHaveValue('error', {
    timeout: 20000,
  })
  // Check for the initial check message
  await expect(page.locator('[data-test=output-messages]')).toContainText(
    '1 == 2 is FALSE',
  )
  await page.locator('[data-test=pause-retry-button]').click() // Retry
  // Now we should have two error messages
  await expect(
    page.locator('[data-test=output-messages] td:has-text("1 == 2 is FALSE")'),
  ).toHaveCount(2)
  await expect(page.locator('[data-test=state] input')).toHaveValue('error')
  await page.locator('[data-test=go-button]').click()
  await expect(page.locator('[data-test=state] input')).toHaveValue('completed')
})

test('displays the call stack', async ({ page, utils }) => {
  // Call Stack is disabled unless a script is running
  await page.locator('[data-test=script-runner-script]').click()
  // NOTE: This doesn't work in playwright 1.21.0 due to unexpected value "false"
  // await expect(page.locator('text=Call Stack')).toBeDisabled()
  // See: https://github.com/microsoft/playwright/issues/13583
  // See: https://github.com/vuetifyjs/vuetify/issues/14968
  // await expect(
  //   page.locator('[data-test=script-runner-script-call-stack]')
  // ).toBeDisabled()
  await expect(
    page.locator('[data-test=script-runner-script-call-stack]'),
  ).toHaveClass(/v-list-item--disabled/)

  await page.locator('textarea').fill(`def one
  two()
end
def two
  wait
end
one()`)
  await page.locator('[data-test=start-button]').click()
  await expect(page.locator('[data-test=state] input')).toHaveValue(
    /waiting \d+s/,
    {
      timeout: 20000,
    },
  )
  await page.locator('[data-test=pause-retry-button]').click()
  await expect(page.locator('[data-test=state] input')).toHaveValue(
    /paused \d+s/,
  )

  await page.locator('[data-test=script-runner-script]').click()
  await page.locator('text=Call Stack').click()
  await expect(page.locator('.v-dialog')).toContainText('Call Stack')
  await page.locator('button:has-text("Ok")').click()
  await page.locator('[data-test=stop-button]').click()
  await expect(page.locator('[data-test=state] input')).toHaveValue('stopped')

  await page.locator('[data-test=script-runner-script]').click()
  await expect(
    page.locator('[data-test=script-runner-script-call-stack]'),
  ).toHaveClass(/v-list-item--disabled/)
})

// Create (or overwrite) a script through the Script Runner API
async function saveScript(page: Page, name: string, text: string) {
  const status = await page.evaluate(
    async ({ name, text }) => {
      const response = await fetch(
        `/script-api/scripts/${name}?scope=DEFAULT`,
        {
          method: 'POST',
          headers: {
            'Content-Type': 'application/json',
            Authorization: localStorage.openc3Token,
          },
          body: JSON.stringify({ text }),
        },
      )
      return response.status
    },
    { name, text },
  )
  expect(status, `failed to create ${name}`).toBe(200)
}

async function deleteScript(page: Page, name: string) {
  await page.evaluate(async (name) => {
    await fetch(`/script-api/scripts/${name}/delete?scope=DEFAULT`, {
      method: 'POST',
      headers: { Authorization: localStorage.openc3Token },
    })
  }, name)
}

// While paused, the Filename dropdown holds every file on the call stack.
// Picking a calling file must mark the line that called into the next file,
// not the line number the script is paused on in the innermost file.
test('shows the calling line when changing the stack file', async ({
  page,
  utils,
}) => {
  const id = `${Date.now()}_${Math.floor(Math.random() * 10000)}`
  const caller = `INST/procedures/stack_caller_${id}.rb`
  const utility = `INST/procedures/stack_utility_${id}.rb`
  // Paused on line 3 of the utility, called from line 6 of the caller
  await saveScript(
    page,
    utility,
    `def stack_utility
  puts "in utility"
  prompt("Paused in utility")
end
`,
  )
  await saveScript(
    page,
    caller,
    `load_utility '${utility}'
puts "caller line 2"
puts "caller line 3"
puts "caller line 4"
puts "caller line 5"
stack_utility()
puts "caller done"
`,
  )

  try {
    await page.goto(`/tools/scriptrunner?file=${caller}`, {
      waitUntil: 'domcontentloaded',
    })
    await expect(page.locator('#sr-controls')).toContainText(caller)
    await page.locator('[data-test=start-button]').click()
    await expect(page.locator('.v-dialog')).toContainText('Paused in utility', {
      timeout: 20000,
    })
    await page.locator('.v-dialog >> button:has-text("Cancel")').click()
    await expect(page.locator('[data-test=state] input')).toHaveValue(
      /paused \d+s/,
    )
    await expect(page.locator('[data-test=filename] input')).toHaveValue(
      utility,
    )
    await expect(page.locator('.ace_gutter-active-line')).toHaveText('3')

    await page.locator('[data-test=filename]').click()
    await page.getByRole('option', { name: caller, exact: true }).click()
    await expect(page.locator('.ace_content')).toContainText('caller done')
    await expect(page.locator('.ace_gutter-active-line')).toHaveText('6')
    // A paused script republishes its line about once a second. That must
    // not move the marker in the calling file to the utility's line number.
    await utils.sleep(2500)
    await expect(page.locator('[data-test=filename] input')).toHaveValue(caller)
    await expect(page.locator('.ace_gutter-active-line')).toHaveText('6')

    // Going back to the utility shows where the script is paused
    await page.locator('[data-test=filename]').click()
    await page.getByRole('option', { name: utility, exact: true }).click()
    await expect(page.locator('.ace_content')).toContainText('in utility')
    await expect(page.locator('.ace_gutter-active-line')).toHaveText('3')

    await page.locator('[data-test=stop-button]').click()
    await expect(page.locator('[data-test=state] input')).toHaveValue('stopped')
  } finally {
    await deleteScript(page, caller)
    await deleteScript(page, utility)
  }
})

test('displays disconnect icon', async ({ page, utils }) => {
  // Initialize the values so we know what we're comparing against
  await page
    .locator('textarea')
    .fill(
      'cmd("INST SETPARAMS with VALUE1 0, VALUE2 1, VALUE3 2, VALUE4 1, VALUE5 0")',
    )
  await page.locator('[data-test=start-button]').click()
  await expect(page.locator('[data-test=state] input')).toHaveValue(
    'completed',
    {
      timeout: 20000,
    },
  )

  await page.locator('[data-test=script-runner-script]').click()
  await page.locator('text=Toggle Disconnect').click()
  await page.locator('[data-test=script-runner-file]').click()
  await page.locator('text=New File').click()

  // In Disconnect mode all commands go nowhere, all checks pass,
  // and all waits are immediate (no waiting)
  // Only read-only methods are allowed and tlm methods can take
  // a disconnect kwarg to set a return value
  await page.locator('textarea').fill(`cmd("INST SETPARAMS with VALUE1 0")
set_tlm("INST PARAMS VALUE2 = 0")
wait_check_expression("1 == 2", 5)
wait
wait_check("INST PARAMS VALUE1 == 'BAD'", 5)
wait_check("INST PARAMS VALUE2 == 'BAD'", 5)
val = tlm("INST HEALTH_STATUS COLLECTS", disconnect: 100)
puts "disconnect:#{val}"`)

  await page.locator('[data-test=start-button]').click()
  await expect(page.locator('[data-test=state] input')).toHaveValue(
    'Connecting...',
    {
      timeout: 5000,
    },
  )
  await expect(page.locator('[data-test=state] input')).toHaveValue(
    'completed',
    {
      timeout: 20000,
    },
  )
  await expect(page.locator('[data-test=output-messages]')).toContainText(
    "CHECK: INST PARAMS VALUE1 == 'BAD' failed",
  )
  await expect(page.locator('[data-test=output-messages]')).toContainText(
    "CHECK: INST PARAMS VALUE2 == 'BAD' success",
  )
  await expect(page.locator('[data-test=output-messages]')).toContainText(
    'disconnect:100',
  )

  await page.locator('[data-test=script-runner-script]').click()
  await page.locator('text=Toggle Disconnect').click()
})

// If this fails update openc3-cosmos-script-runner-api/scripts/run_script.py
test('does not expose secrets in python', async ({ page, utils }) => {
  await page.locator('textarea').fill(`import os
print(os.environ)`)
  await page.locator('[data-test=start-button]').click()
  await expect(page.locator('[data-test=state] input')).toHaveValue(
    'completed',
    {
      timeout: 20000,
    },
  )
  await expect(page.locator('[data-test=output-messages]')).not.toContainText(
    'username',
    { ignoreCase: true },
  )
  await expect(page.locator('[data-test=output-messages]')).not.toContainText(
    'password',
    { ignoreCase: true },
  )
})

// If this fails update openc3-cosmos-script-runner-api/scripts/run_script.rb
test('does not expose secrets in ruby', async ({ page, utils }) => {
  await page.locator('textarea').fill('puts `env`')
  await page.locator('[data-test=start-button]').click()
  await expect(page.locator('[data-test=state] input')).toHaveValue(
    'completed',
    {
      timeout: 20000,
    },
  )
  await expect(page.locator('[data-test=output-messages]')).not.toContainText(
    'username',
    { ignoreCase: true },
  )
  await expect(page.locator('[data-test=output-messages]')).not.toContainText(
    'password',
    { ignoreCase: true },
  )
})
