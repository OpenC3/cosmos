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
import { computed, nextTick, reactive, ref, shallowRef } from 'vue'
import { useDashboardHistory } from '../composables/useDashboardHistory'
import { useDashboardRoles } from '../composables/useDashboardRoles'
import { parseDashboard } from '../dashboardParser'

const route = reactive({ name: 'Dashboards', params: {}, query: {} })
const router = {
  replace: vi.fn((to) => Object.assign(route, to)),
}
vi.mock('vue-router', () => ({
  useRoute: () =>
    new Proxy(route, {
      get: (target, key) =>
        key === 'fullPath'
          ? JSON.stringify([target.params, target.query])
          : target[key],
    }),
  useRouter: () => router,
}))

const instance = (target_name, ontology = 'GAMEPAD', version = '1.0') => ({
  target_name,
  ontology,
  version,
  telemetry: {},
})

let storage
beforeEach(() => {
  storage = {}
  vi.stubGlobal('localStorage', {
    getItem: (key) => storage[key] ?? null,
    setItem: (key, value) => {
      storage[key] = value
    },
    removeItem: (key) => {
      delete storage[key]
    },
  })
  router.replace.mockClear()
  Object.assign(route, { params: {}, query: {} })
})

function goTo(target, dashboard, query = {}) {
  Object.assign(route, { params: { target, dashboard }, query })
}

// The dashboard INST/TELEOP with one role, open in the page
function open({
  saved = '',
  query = {},
  targets = ['XBOX2', 'XBOX1'],
  instances = targets.map((name) => instance(name)),
  saveWorks = true,
} = {}) {
  goTo('INST', 'TELEOP', query)
  const model = ref(
    parseDashboard(`DASHBOARD "Teleop"\n  ROLE PAD GAMEPAD 1 ${saved}\n`).model,
  )
  const history = useDashboardHistory(model, {
    apply: (snapshot) => {
      model.value = snapshot
    },
  })
  history.markSaved()
  const editing = ref(false)
  const current = ref('INST/TELEOP')
  const loaded = shallowRef(instances)
  const save = vi.fn(() => {
    if (saveWorks) history.markSaved()
    return Promise.resolve()
  })
  const load = vi.fn()
  const page = useDashboardRoles({
    model,
    editing,
    currentKey: computed(() => current.value),
    history,
    save,
    instances: loaded,
    load,
  })
  const target = () => page.roles.value[0].instance?.target_name ?? null
  return {
    ...page,
    model,
    history,
    editing,
    current,
    loaded,
    save,
    load,
    target,
  }
}

describe('choosing the target', () => {
  it('uses the URL, the saved target, the last choice, then the only one', () => {
    storage.dashboards__role_targets = JSON.stringify({
      'INST/TELEOP': { PAD: 'XBOX3' },
    })
    const targets = ['XBOX1', 'XBOX2', 'XBOX3']
    const query = { PAD: 'xbox1' }
    expect(open({ query, saved: 'XBOX2', targets }).target()).toBe('XBOX1')
    expect(open({ saved: 'XBOX2', targets }).target()).toBe('XBOX2')
    expect(open({ targets }).target()).toBe('XBOX3')
    storage = {}
    expect(open({ targets }).target()).toBeNull()
    expect(open({ targets: ['XBOX2'] }).target()).toBe('XBOX2')
  })

  it('asks instead of switching when the named target is missing', () => {
    for (const options of [
      { query: { PAD: 'GONE' }, saved: 'XBOX2' },
      { saved: 'GONE' },
    ]) {
      const page = open({ ...options, targets: ['XBOX2'] })
      expect(page.target()).toBeNull()
      expect(page.roles.value).toMatchObject([
        { name: 'PAD', missing: 'GONE', targets: ['XBOX2'] },
      ])
      expect(page.assignments.value).toEqual({
        PAD: { ontology: 'GAMEPAD', instance: null },
      })
    }
  })

  it('only offers targets with the ontology and a compatible version', () => {
    const page = open({
      instances: [
        instance('XBOX2'),
        instance('XBOX1', 'GAMEPAD', '1.3'),
        instance('XBOX3', 'GAMEPAD', '2.0'),
        instance('BATTERY1', 'BATTERY'),
      ],
    })
    expect(page.roles.value[0].targets).toEqual(['XBOX1', 'XBOX2'])
  })

  it('ignores storage it did not write', () => {
    for (const text of ['null', '"text"', '{"INST/TELEOP":null}', '{']) {
      storage.dashboards__role_targets = text
      expect(open().target()).toBeNull()
    }
  })
})

describe('changing the target while viewing', () => {
  it('changes the URL and not the dashboard', async () => {
    const page = open({ saved: 'XBOX1', query: { scope: 'DEFAULT' } })
    page.choose('PAD', 'XBOX2')
    expect(page.target()).toBe('XBOX2')
    expect(route.query).toEqual({ scope: 'DEFAULT', PAD: 'XBOX2' })
    expect(route.params).toEqual({ target: 'INST', dashboard: 'TELEOP' })
    expect(page.model.value.roles[0].target).toBe('XBOX1')
    expect(page.history.changed.value).toBe(false)
    await nextTick()
    expect(page.target()).toBe('XBOX2')
    // The next visit starts from the saved target again
    expect(open({ saved: 'XBOX1' }).target()).toBe('XBOX1')
  })

  it('is remembered in this browser for dashboards without a saved target', () => {
    storage.dashboards__role_targets = JSON.stringify({
      'INST/OTHER': { PAD: 'XBOX9' },
    })
    open().choose('PAD', 'XBOX2')
    expect(open().target()).toBe('XBOX2')
    expect(JSON.parse(storage.dashboards__role_targets)).toEqual({
      'INST/OTHER': { PAD: 'XBOX9' },
      'INST/TELEOP': { PAD: 'XBOX2' },
    })
  })

  it("doesn't carry over to the next dashboard", async () => {
    const page = open({ saved: 'XBOX1' })
    page.choose('PAD', 'XBOX2')
    await nextTick()
    // The page changes first, then the URL
    page.current.value = 'INST/NEXT'
    await nextTick()
    expect(page.target()).toBe('XBOX1')
    goTo('INST', 'NEXT')
    await nextTick()
    expect(page.target()).toBe('XBOX1')
  })

  it('stays while the browser goes back to another dashboard', async () => {
    const page = open({ saved: 'XBOX1' })
    page.choose('PAD', 'XBOX2')
    await nextTick()
    // The URL changes first, then the page once it has loaded
    goTo('INST', 'PREVIOUS', { PAD: 'XBOX1' })
    await nextTick()
    expect(page.target()).toBe('XBOX2')
    page.current.value = 'INST/PREVIOUS'
    await nextTick()
    expect(page.target()).toBe('XBOX1')
  })
})

describe('saving the target', () => {
  it('saves the one in use as the default', async () => {
    const page = open({ saved: 'XBOX1' })
    page.choose('PAD', 'XBOX2')
    await page.saveAsDefault('PAD')
    expect(page.save).toHaveBeenCalledOnce()
    expect(page.model.value.roles[0].target).toBe('XBOX2')
    expect(page.history.changed.value).toBe(false)
    expect(page.target()).toBe('XBOX2')
    expect(route.query).toEqual({})
  })

  it('goes back to the saved dashboard when that fails', async () => {
    const page = open({ saved: 'XBOX1', saveWorks: false })
    page.choose('PAD', 'XBOX2')
    await page.saveAsDefault('PAD')
    expect(page.model.value.roles[0].target).toBe('XBOX1')
    expect(page.history.changed.value).toBe(false)
    // Still what the user chose for this visit
    expect(page.target()).toBe('XBOX2')
  })

  it('is part of the dashboard while editing', async () => {
    const page = open({ saved: 'XBOX1', query: { PAD: 'XBOX2' } })
    page.history.reset()
    page.editing.value = true
    // Panels show what would be saved
    expect(page.target()).toBe('XBOX1')
    page.choose('PAD', null)
    expect(page.model.value.roles[0].target).toBeNull()
    expect(page.history.changed.value).toBe(true)
    page.history.undo()
    expect(page.model.value.roles[0].target).toBe('XBOX1')
    page.choose('PAD', 'XBOX2')
    expect(page.target()).toBe('XBOX2')
    // The URL doesn't bring the old choice back once editing is done
    await nextTick()
    page.editing.value = false
    expect(route.query).toEqual({})
    expect(page.target()).toBe('XBOX2')
    // Choices made while editing aren't this browser's
    expect(storage).toEqual({})
  })
})

it('loads the targets when a role is typed in', async () => {
  const page = open({ instances: null })
  page.model.value.roles = []
  await nextTick()
  expect(page.load).not.toHaveBeenCalled()
  page.model.value.roles = [
    { name: 'PAD', ontology: 'GAMEPAD', version: '1', target: null },
  ]
  await nextTick()
  expect(page.load).toHaveBeenCalledOnce()
})

it('knows which panels use a role', () => {
  const page = open()
  expect(page.roles.value[0].users).toEqual([])
  const { panels } = parseDashboard(
    `DASHBOARD "A"
  ROLE PAD GAMEPAD 1
PANEL STAT 0 0 3 3
  ITEM $PAD STATE LEFT_X
END
PANEL STAT 3 0 3 3
  ITEM INST HEALTH_STATUS TEMP1
END
PANEL LIMITS 6 0 3 3
  TARGET $PAD
END`,
  ).model
  page.model.value.panels = panels
  expect(page.roles.value[0].users).toEqual([panels[0].uid, panels[2].uid])
})

it('adds or replaces a role along with its panel', async () => {
  const page = open({ saved: 'XBOX1', query: { PAD: 'XBOX2' } })
  const pad = { name: 'PAD', ontology: 'GAMEPAD', version: '1' }
  page.editing.value = true
  page.put({ ...pad, name: 'PAD_2', target: null })
  page.put({ ...pad, target: 'XBOX1' })
  expect(page.model.value.roles).toEqual([
    { ...pad, target: 'XBOX1' },
    { ...pad, name: 'PAD_2', target: null },
  ])
  // The URL doesn't bring the old choice back
  await nextTick()
  page.editing.value = false
  expect(route.query).toEqual({})
  expect(page.target()).toBe('XBOX1')
})
