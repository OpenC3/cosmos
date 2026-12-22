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

const RESERVED_ITEM_NAMES = new Set([
  'PACKET_TIMESECONDS',
  'PACKET_TIMEFORMATTED',
  'RECEIVED_TIMESECONDS',
  'RECEIVED_TIMEFORMATTED',
  'RECEIVED_COUNT',
  'COSMOS_DATA_TAG',
  'COSMOS_EXTRA',
])
const STORAGE_SQL =
  'SELECT tableName, partitionCount, rowCount, diskSize FROM table_storage;'

const byName = (a, b) => a.name.localeCompare(b.name)
const sorted = (models) => Object.values(models).toSorted(byName)
const yesNo = (value) => (value ? 'Yes' : 'No')
const onOff = (value) => (value ? 'On' : 'Off')

function formatDate(date) {
  return `${date.toISOString().slice(0, 19).replace('T', ' ')} UTC`
}

function formatNanoseconds(nanoseconds) {
  return nanoseconds ? formatDate(new Date(nanoseconds / 1_000_000)) : null
}

function formatCell(value) {
  return String(value ?? '-')
    .replace(/\s+/g, ' ')
    .replaceAll('|', String.raw`\|`)
}

function table(header, rows) {
  if (rows.length === 0) return 'None\n'
  const lines = [header, ...rows].map((row) => row.map(formatCell))
  const widths = header.map((_, i) =>
    Math.max(...lines.map((line) => line[i].length)),
  )
  lines.splice(
    1,
    0,
    widths.map((width) => '-'.repeat(width)),
  )
  return lines
    .map((line) => line.map((cell, i) => cell.padEnd(widths[i])).join(' | '))
    .map((line) => `| ${line} |\n`)
    .join('')
}

async function section(title, header, getRows) {
  try {
    const rows = await getRows()
    return { rows, text: `## ${title}\n\n${table(header, rows)}` }
  } catch (error) {
    const message = error.response?.data?.message ?? error.message
    return { text: `## ${title}\n\nCould not be read: ${message}\n` }
  }
}

function pluginNameVersion(plugin) {
  const gem = (plugin ?? '').split('__')[0].replace(/\.gem$/, '')
  const dash = gem.lastIndexOf('-')
  return dash === -1 ? [gem, null] : [gem.slice(0, dash), gem.slice(dash + 1)]
}

async function packetCounts(request) {
  try {
    const packets = await request
    const items = packets
      .flatMap((packet) => packet.items ?? [])
      .filter((item) => !RESERVED_ITEM_NAMES.has(item.name))
    const limits = items.filter((item) =>
      Object.keys(item.limits ?? {}).some(
        (key) => !['enabled', 'persistence_setting'].includes(key),
      ),
    )
    return [packets.length, items.length, limits.length]
  } catch {
    return ['?', '?', '?']
  }
}

async function targetRows(targets, api) {
  const rows = []
  for (const { name, plugin, language, modified } of targets) {
    /* eslint-disable no-await-in-loop */
    const [cmds, params] = await packetCounts(api.get_all_cmds(name))
    const tlm = await packetCounts(api.get_all_tlm(name))
    /* eslint-enable no-await-in-loop */
    const [pluginName] = pluginNameVersion(plugin)
    rows.push([
      name,
      pluginName,
      language,
      cmds,
      params,
      ...tlm,
      yesNo(modified),
    ])
  }
  return rows
}

function interfaceRows(models, info, txIndex, rxIndex) {
  const statuses = Object.fromEntries(info.map((row) => [row[0], row]))
  return sorted(models).map(({ name, target_names }) => {
    const status = statuses[name] ?? []
    return [
      name,
      status[1] ?? 'UNKNOWN',
      target_names?.join(', '),
      status[txIndex],
      status[rxIndex],
    ]
  })
}

async function storageRows(targets, execSql, scope) {
  const dbShards = [...new Set([0, ...targets.map((t) => t.db_shard ?? 0)])]
  const responses = await Promise.all(
    dbShards.map((dbShard) => execSql(STORAGE_SQL, dbShard)),
  )
  const groups = {}
  responses.forEach(({ data }, i) => {
    for (const [tableName, partitions, rows, bytes] of data.rows) {
      const [tableScope, type, target] = tableName.split('__')
      if (tableScope !== scope) continue
      const key = `${target} ${type}`
      groups[key] ??= [target, type, dbShards[i], 0, 0, 0, 0]
      groups[key][3] += 1
      groups[key][4] += Number(partitions)
      groups[key][5] += Number(rows)
      groups[key][6] += Number(bytes) / 1_000_000
    }
  })
  return Object.keys(groups)
    .toSorted((a, b) => a.localeCompare(b))
    .map((key) => groups[key].with(6, groups[key][6].toFixed(1)))
}

// Only list specific settings: others can hold credentials
function settingRows(settings, editor) {
  const value = (name, fallback) => settings[name]?.data ?? fallback
  const astro = JSON.parse(value('astro', '{}'))
  const { targetName, packetName, itemName } = astro.itemClock ?? {}
  return [
    ['Theme', value('theme', 'cosmosDark')],
    ['Time zone', value('time_zone', 'local')],
    ['Time format', value('time_format', 'ampm')],
    ['Astro clock', onOff(!astro.hideClock)],
    [
      'Telemetry item clock',
      astro.showItemClock ? `${targetName} ${packetName} ${itemName}` : 'Off',
    ],
    ['Script file locking', onOff(value('script_runner_locking', true))],
    ['Script lifecycle', onOff(value('script_runner_lifecycle', false))],
    ['Default scripting language (this browser)', editor.language],
    ['Vim mode (this browser)', onOff(editor.vimMode)],
  ]
}

function packageRows({ ruby, python }, system) {
  const { cached: _cached, ...environments } = python
  return [
    ...ruby.map((name) => ['Ruby', name.replace(/\.gem$/, '')]),
    ...Object.entries({ system, ...environments }).flatMap(([venv, names]) =>
      names.map((name) => [`Python (${venv})`, name]),
    ),
  ]
}

export async function generateReport({
  get,
  api,
  execSql,
  scope,
  date,
  editor,
}) {
  const targetsRequest = get('targets_modified').then((targets) =>
    sorted(targets).filter(({ name }) => name !== 'UNKNOWN'),
  )

  const sections = await Promise.all([
    section('System', ['Property', 'Value'], async () => {
      const info = await get('info')
      return [
        ['Generated', formatDate(date)],
        ['Scope', scope],
        ['COSMOS version', info.version],
        ['Edition', info.enterprise ? 'Enterprise' : 'Core'],
      ]
    }),
    section(
      'Plugins',
      ['Plugin', 'Version', 'Included with COSMOS', 'Installed'],
      async () =>
        sorted(await get('plugins/all'))
          .toSorted((a, b) => Number(a.default) - Number(b.default))
          .map((plugin) => [
            ...pluginNameVersion(plugin.name),
            yesNo(plugin.default),
            formatNanoseconds(plugin.updated_at),
          ]),
    ),
    section(
      'Targets',
      [
        'Target',
        'Plugin',
        'Language',
        'Commands',
        'Parameters',
        'Tlm Packets',
        'Tlm Items',
        'With Limits',
        'Modified',
      ],
      async () => targetRows(await targetsRequest, api),
    ),
    section('Modified Target Files', ['File'], async () => {
      const modified = (await targetsRequest).filter((t) => t.modified)
      const files = await Promise.all(
        modified.map(({ name }) => get(`targets/${name}/modified_files`)),
      )
      return files.flat().map((file) => [file])
    }),
    section(
      'Interfaces',
      ['Name', 'State', 'Targets', 'Tx Packets', 'Rx Packets'],
      async () =>
        interfaceRows(
          ...(await Promise.all([
            get('interfaces/all'),
            api.get_all_interface_info(),
          ])),
          7,
          8,
        ),
    ),
    section(
      'Routers',
      ['Name', 'State', 'Targets', 'Tx Packets', 'Rx Packets'],
      async () =>
        // get_all_router_info returns rx before tx, unlike get_all_interface_info
        interfaceRows(
          ...(await Promise.all([
            get('routers/all'),
            api.get_all_router_info(),
          ])),
          8,
          7,
        ),
    ),
    section(
      'Microservices',
      ['Name', 'Enabled', 'State', 'Count', 'Last Update', 'Error'],
      async () => {
        const [microservices, statuses] = await Promise.all([
          get('microservices/all'),
          get('microservice_status/all'),
        ])
        return sorted(microservices).map(({ name, enabled }) => {
          const status = statuses[name]
          return [
            name,
            yesNo(enabled !== false),
            status?.state ?? 'UNKNOWN',
            status?.count,
            formatNanoseconds(status?.updated_at),
            status?.error?.message ?? status?.error,
          ]
        })
      },
    ),
    section(
      'QuestDB Table Storage',
      [
        'Target',
        'Type',
        'DB Shard',
        'Tables',
        'Partitions',
        'Rows',
        'Disk Size (MB)',
      ],
      async () => storageRows(await targetsRequest, execSql, scope),
    ),
    section('Settings', ['Setting', 'Value'], async () =>
      settingRows(await api.get_all_settings(), editor),
    ),
    section('Packages', ['Environment', 'Package'], async () =>
      packageRows(
        ...(await Promise.all([get('packages'), get('packages/system')])),
      ),
    ),
  ])

  const [system, plugins, targets, , interfaces, routers, microservices] =
    sections
  const storage = sections[7]
  const count = ({ rows }) => rows?.length ?? '?'
  const total = ({ rows }, column) =>
    rows
      ? Math.round(
          rows.reduce((sum, row) => sum + (Number(row[column]) || 0), 0),
        )
      : '?'
  const summary = table(
    ['Metric', 'Count'],
    [
      ['Plugins', count(plugins)],
      ['Targets', count(targets)],
      ['Command packets', total(targets, 3)],
      ['Command parameters', total(targets, 4)],
      ['Telemetry packets', total(targets, 5)],
      ['Telemetry items', total(targets, 6)],
      ['Telemetry items with limits', total(targets, 7)],
      ['Interfaces', count(interfaces)],
      ['Routers', count(routers)],
      ['Microservices', count(microservices)],
      ['QuestDB rows', total(storage, 5)],
      ['QuestDB disk size (MB)', total(storage, 6)],
    ],
  )
  return [
    '# COSMOS System Configuration Report\n',
    system.text,
    `## Summary\n\n${summary}`,
    ...sections.slice(1).map(({ text }) => text),
  ].join('\n')
}
