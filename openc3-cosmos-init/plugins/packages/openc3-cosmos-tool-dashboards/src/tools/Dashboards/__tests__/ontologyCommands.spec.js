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

import { beforeEach, describe, expect, it, vi } from 'vitest'
import { ref } from 'vue'
import { createOntologyCommands } from '../panels/ontologyCommands'
import { CONFIRM_OPTION, PANEL_TYPES } from '../panels/registry'

const instance = (target_name) => ({
  target_name,
  commands: {
    SET_VOLTAGE: {
      packet_name: 'POWER_SUPPLY_SET_VOLTAGE',
      parameters: {
        VOLTAGE: { minimum: 0, maximum: 20.399999618530273 },
        MODE: { minimum: null, maximum: null },
      },
    },
    ON: { packet_name: 'POWER_SUPPLY_ON' },
  },
})
const hazardous = new Error('PS1 POWER_SUPPLY_ON is Hazardous due to power')

let api, ask, base, commands, panel
beforeEach(() => {
  api = {
    cmd: vi.fn(() => Promise.resolve()),
    cmd_no_hazardous_check: vi.fn(() => Promise.resolve()),
  }
  ask = vi.fn(() => Promise.resolve())
  base = { timeZone: ref('UTC'), isEditing: ref(false), isPlayback: ref(false) }
  panel = ref({ type: 'STAT', settings: {}, instance: instance('PS1') })
  commands = createOntologyCommands({
    panel: () => panel.value,
    base,
    api,
    ask,
  })
})

describe('commands of an ontology', () => {
  it("are sent as the target's own", async () => {
    const params = { VOLTAGE: 5 }
    const sending = commands.send('SET_VOLTAGE', params)
    expect(commands.sending.value).toBe(true)
    expect(await sending).toBe('SENT')
    expect(commands.sending.value).toBe(false)
    const [target, command, sent] = api.cmd.mock.calls[0]
    expect([target, command, sent]).toEqual([
      'PS1',
      'POWER_SUPPLY_SET_VOLTAGE',
      { VOLTAGE: 5 },
    ])
    // The API client changes what it's given
    expect(sent).not.toBe(params)
    expect(commands.status.value).toContain(
      'Sent PS1 POWER_SUPPLY_SET_VOLTAGE at',
    )
  })

  it('are only there when the target has them', () => {
    expect(commands.has('ON')).toBe(true)
    expect(commands.has('OFF')).toBe(false)
    expect(commands.has('constructor')).toBe(false)
  })

  it('have the range of the target', () => {
    const problem = (value) => commands.problem('SET_VOLTAGE', 'VOLTAGE', value)
    expect(commands.range('SET_VOLTAGE', 'VOLTAGE')).toEqual({
      min: 0,
      max: 20.399999618530273,
    })
    expect(problem(0)).toBeNull()
    expect(problem(20)).toBeNull()
    expect(problem(20.5)).toBe('must be 0 to 20.4')
    expect(problem(-1)).toBe('must be 0 to 20.4')
    expect(problem(NaN)).toBe('must be a number')

    for (const name of ['MODE', 'MISSING', 'constructor']) {
      expect(commands.range('SET_VOLTAGE', name)).toBeNull()
      expect(commands.problem('SET_VOLTAGE', name, 1e9)).toBeNull()
    }
    expect(commands.range('ON', 'VOLTAGE')).toBeNull()
    expect(commands.range('OFF', 'VOLTAGE')).toBeNull()

    const other = instance('PS1')
    other.commands.SET_VOLTAGE.parameters.VOLTAGE.maximum = 8
    panel.value = { ...panel.value, instance: { ...other, instance: 'CH2' } }
    expect(problem(20)).toBe('must be 0 to 8')
    expect(commands.instanceId.value).toBe('PS1 CH2')
  })

  it('are off while editing and in playback', async () => {
    base.isEditing.value = true
    expect(commands.canSend.value).toBe(false)
    expect(await commands.send('ON')).toBe('ERROR')
    base.isEditing.value = false
    expect(commands.canSend.value).toBe(true)
    base.isPlayback.value = true
    expect(commands.canSend.value).toBe(false)
    expect(await commands.send('ON')).toBe('ERROR')
    expect(api.cmd).not.toHaveBeenCalled()
  })

  it('ask before sending a hazardous one', async () => {
    api.cmd.mockRejectedValue(hazardous)
    expect(await commands.send('ON')).toBe('SENT')
    expect(ask).toHaveBeenCalledWith(
      'PS1 POWER_SUPPLY_ON is hazardous. Send it?',
    )
    expect(api.cmd_no_hazardous_check).toHaveBeenCalledTimes(1)

    ask.mockRejectedValue(undefined)
    expect(await commands.send('ON')).toBe('HAZARDOUS')
    expect(api.cmd_no_hazardous_check).toHaveBeenCalledTimes(1)
    expect(commands.status.value).toBe('Hazardous command not sent')
  })

  it('go to the target in the question, not one chosen meanwhile', async () => {
    api.cmd.mockRejectedValue(hazardous)
    ask.mockImplementation(() => {
      panel.value = { ...panel.value, instance: instance('PS2') }
      return Promise.resolve()
    })
    await commands.send('ON')
    expect(api.cmd_no_hazardous_check.mock.calls[0][0]).toBe('PS1')
  })

  it.each(['isEditing', 'isPlayback'])(
    "aren't sent if %s starts while the question is open",
    async (state) => {
      api.cmd.mockRejectedValue(hazardous)
      ask.mockImplementation(() => {
        base[state].value = true
        return Promise.resolve()
      })
      expect(await commands.send('ON')).toBe('HAZARDOUS')
      expect(api.cmd_no_hazardous_check).not.toHaveBeenCalled()
      expect(commands.status.value).toBe('Hazardous command not sent')
    },
  )

  it("say so when the target doesn't have one", async () => {
    expect(await commands.send('OFF')).toBe('ERROR')
    expect(api.cmd).not.toHaveBeenCalled()
    expect(commands.status.value).toBe('Error: PS1 has no OFF command')
  })

  it('wait for approval when critical', async () => {
    const error = new Error('CriticalCmdError')
    error.object = {
      data: {
        instance_variables: {
          '@uuid': 'abc',
          '@command': { cmd_string: 'cmd("PS1 ON")', username: 'operator' },
        },
      },
    }
    api.cmd.mockRejectedValue(error)
    expect(await commands.send('ON')).toBe('CRITICAL')
    expect(commands.critical.value).toEqual({
      show: true,
      uuid: 'abc',
      cmdString: 'cmd("PS1 ON")',
      user: 'operator',
    })
  })

  it('say why one failed', async () => {
    api.cmd.mockRejectedValue(new Error('No interface'))
    expect(await commands.send('ON')).toBe('ERROR')
    expect(commands.status.value).toBe('Error: No interface')
    expect(commands.sending.value).toBe(false)
    commands.releasedEarly('On')
    expect(commands.status.value).toBe('Released early, On not sent')
  })

  it('are held to send only with the CONFIRM option', () => {
    expect(commands.confirm.value).toBe('CLICK')
    PANEL_TYPES.SUPPLY = { options: [CONFIRM_OPTION] }
    panel.value = { ...panel.value, type: 'SUPPLY' }
    expect(commands.confirm.value).toBe('HOLD')
    delete PANEL_TYPES.SUPPLY
  })
})
