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

import { describe, expect, it } from 'vitest'
import { generateReport } from '../systemConfigurationReport.js'

const context = {
  scope: 'DEFAULT',
  date: new Date('2026-01-02T03:04:05Z'),
  editor: { language: 'python', vimMode: true },
}

const reserved = [{ name: 'PACKET_TIMESECONDS' }, { name: 'RECEIVED_COUNT' }]

function responses() {
  return {
    info: { version: '7.7.1', enterprise: false },
    'plugins/all': {
      a: { name: 'a-tool-7.0.0.gem__0', default: true },
      b: {
        name: 'my-plugin-1.2.3.gem__0',
        default: false,
        updated_at: 1767323045000000000,
        variables: { password: { value: 'hunter2' } },
      },
    },
    targets_modified: {
      UNKNOWN: { name: 'UNKNOWN', modified: false },
      INST: {
        name: 'INST',
        plugin: 'my-plugin-1.2.3.gem__0',
        language: 'ruby',
        db_shard: 1,
        modified: true,
      },
    },
    'targets/INST/modified_files': ['INST/screens/new.txt'],
    'interfaces/all': {
      INST_INT: {
        name: 'INST_INT',
        target_names: ['INST'],
        config_params: ['interface.rb', 'hunter2'],
      },
    },
    'routers/all': { ROUTE: { name: 'ROUTE', target_names: ['INST'] } },
    'microservices/all': { M: { name: 'M', enabled: false } },
    'microservice_status/all': {
      M: { state: 'DIED', count: 5, error: { message: 'bad | thing\nhere' } },
    },
    packages: {
      ruby: ['rake-13.0.0.gem'],
      python: { cached: ['unused-1.0'], shared: ['numpy-2.0.0'] },
    },
    'packages/system': ['requests-2.0.0'],
    settings: {
      theme: { data: 'cosmosDarkSlate' },
      astro: {
        data: JSON.stringify({
          hideClock: true,
          showItemClock: true,
          itemClock: { targetName: 'T', packetName: 'P', itemName: 'I' },
        }),
      },
      store_api_key: { data: 'hunter2' },
    },
    storage: {
      0: [['DEFAULT__TLM__SYSTEM__META', 1, 5, 1024]],
      1: [
        ['DEFAULT__TLM__INST__HEALTH', 2, '10', '1024'],
        ['DEFAULT__TLM__INST__ADCS', 1, 20, 1024],
        ['DEFAULT__CMD__INST__ABORT', 0, 0, 512],
        ['OTHER__TLM__INST__HEALTH', 9, 9, 9],
      ],
    },
  }
}

function clients(overrides = {}) {
  const data = { ...responses(), ...overrides }
  return {
    get: (path) =>
      data[path] instanceof Error
        ? Promise.reject(data[path])
        : Promise.resolve(data[path]),
    scope: 'DEFAULT',
    execSql: (_sql, dbShard) =>
      data.storage instanceof Error
        ? Promise.reject(data.storage)
        : Promise.resolve({ data: { rows: data.storage[dbShard] } }),
    api: {
      get_all_settings: () => Promise.resolve(data.settings),
      get_all_interface_info: () =>
        Promise.resolve([
          ['INST_INT', 'CONNECTED', 1, 0, 0, 10, 20, 30, 40, false],
        ]),
      get_all_router_info: () =>
        Promise.resolve([['ROUTE', 'CONNECTED', 1, 0, 0, 10, 20, 40, 30]]),
      get_all_cmds: () =>
        Promise.resolve([{ items: [...reserved, { name: 'ID' }] }]),
      get_all_tlm: () =>
        Promise.resolve([
          {
            items: [
              ...reserved,
              {
                name: 'T1',
                limits: { enabled: true, DEFAULT: { red_low: 0 } },
              },
              {
                name: 'T2',
                limits: { enabled: false, persistence_setting: 1 },
              },
              { name: 'T3' },
            ],
          },
        ]),
    },
  }
}

function generate(overrides) {
  return generateReport({ ...clients(overrides), ...context })
}

function row(report, name) {
  return report
    .split('\n')
    .find((line) => line.startsWith(`| ${name} `))
    ?.split(/(?<!\\)\|/)
    .slice(1, -1)
    .map((cell) => cell.trim())
}

describe('system configuration report', () => {
  it('reports the version and totals', async () => {
    const report = await generate()
    expect(row(report, 'Generated')[1]).toBe('2026-01-02 03:04:05 UTC')
    expect(row(report, 'COSMOS version')[1]).toBe('7.7.1')
    expect(row(report, 'Targets')[1]).toBe('1')
    expect(row(report, 'Telemetry items')[1]).toBe('3')
    expect(report).not.toContain('Could not be read')
  })

  it('lists added plugins before the ones included with COSMOS', async () => {
    const report = await generate()
    expect(row(report, 'my-plugin')).toEqual([
      'my-plugin',
      '1.2.3',
      'No',
      '2026-01-02 03:04:05 UTC',
    ])
    expect(report.indexOf('| my-plugin ')).toBeLessThan(
      report.indexOf('| a-tool '),
    )
  })

  it('counts items without the reserved items or UNKNOWN target', async () => {
    const report = await generate()
    expect(row(report, 'INST')).toEqual([
      'INST',
      'my-plugin',
      'ruby',
      '1',
      '1',
      '1',
      '3',
      '1',
      'Yes',
    ])
    expect(row(report, 'UNKNOWN')).toBeUndefined()
    expect(report).toContain('| INST/screens/new.txt |')
  })

  it('reports the same tx and rx order for interfaces and routers', async () => {
    const report = await generate()
    const expected = ['CONNECTED', 'INST', '30', '40']
    expect(row(report, 'INST_INT').slice(1)).toEqual(expected)
    expect(row(report, 'ROUTE').slice(1)).toEqual(expected)
  })

  it('keeps multi-line microservice errors in one cell', async () => {
    expect(row(await generate(), 'M')).toEqual([
      'M',
      'No',
      'DIED',
      '5',
      '-',
      String.raw`bad \| thing here`,
    ])
  })

  it('lists installed packages but not the download cache', async () => {
    const report = await generate()
    expect(report).toMatch(/\| Ruby +\| rake-13\.0\.0 /)
    expect(report).toMatch(/\| Python \(system\) +\| requests-2\.0\.0 /)
    expect(report).toMatch(/\| Python \(shared\) +\| numpy-2\.0\.0 /)
    expect(report).not.toContain('unused-1.0')
  })

  it('sums QuestDB storage per target from every db_shard in use', async () => {
    const report = await generate()
    const storage = report.slice(report.indexOf('## QuestDB Table Storage'))
    expect(row(storage, 'INST')).toEqual([
      'INST',
      'CMD',
      '1',
      '1',
      '0',
      '0',
      '0.0',
    ])
    expect(storage).toMatch(/\| INST +\| TLM +\| 1 +\| 2 +\| 3 +\| 30 /)
    expect(storage).toMatch(/\| SYSTEM +\| TLM +\| 0 +\| 1 +\| 1 +\| 5 /)
    expect(row(report, 'QuestDB rows')[1]).toBe('35')
  })

  it('reports when QuestDB storage is not permitted', async () => {
    const report = await generate({ storage: new Error('Forbidden') })
    expect(report).toContain('Could not be read: Forbidden')
    expect(row(report, 'QuestDB rows')[1]).toBe('?')
  })

  it('lists saved settings and defaults', async () => {
    const report = await generate()
    expect(row(report, 'Theme')[1]).toBe('cosmosDarkSlate')
    expect(row(report, 'Time zone')[1]).toBe('local')
    expect(row(report, 'Astro clock')[1]).toBe('Off')
    expect(row(report, 'Telemetry item clock')[1]).toBe('T P I')
    expect(row(report, 'Script file locking')[1]).toBe('On')
    expect(row(report, 'Vim mode (this browser)')[1]).toBe('On')
  })

  it('leaves out variables, parameters, and unlisted settings', async () => {
    expect(await generate()).not.toContain('hunter2')
  })

  it('still generates when a request fails', async () => {
    const report = await generate({ 'plugins/all': new Error('redis down') })
    expect(report).toContain('## Plugins\n\nCould not be read: redis down')
    expect(row(report, 'Plugins')).toEqual(['Plugins', '?'])
    expect(row(report, 'INST')).toBeDefined()
  })
})
