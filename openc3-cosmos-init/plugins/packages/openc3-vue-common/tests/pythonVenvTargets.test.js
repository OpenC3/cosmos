/* Copyright 2026 OpenC3, Inc. All Rights Reserved. See LICENSE.md. */

import assert from 'node:assert/strict'
import { test } from 'node:test'
import {
  SHARED_VENV,
  conflictsForTarget,
  parsePackageFilename,
  systemPackageConflicts,
  uploadPlan,
  uploadPluginParam,
  wheelInstallTargets,
} from '../src/tools/admin/tabs/pythonVenvTargets.js'

// The /openc3-api/packages python response: 'cached' is the UV cache and
// 'shared' the PYTHONUSERBASE folder; every other key is a plugin venv.

test('offers no choice when the only keys are the cache and shared folder', () => {
  // A seeded cache used to open the venv dialog with nothing to pick
  assert.deepEqual(
    wheelInstallTargets({
      cached: ['numpy-2.4.6'],
      shared: ['requests-2.34.2'],
    }),
    [],
  )
  assert.deepEqual(wheelInstallTargets({ cached: ['numpy-2.4.6'] }), [])
  assert.deepEqual(wheelInstallTargets({}), [])
})

test('offers each plugin venv, sorted, then the shared folder', () => {
  assert.deepEqual(
    wheelInstallTargets({
      cached: ['numpy-2.4.6'],
      DEFAULT__zeta__0: [],
      DEFAULT__alpha__0: ['requests-2.34.2'],
    }),
    ['DEFAULT__alpha__0', 'DEFAULT__zeta__0', SHARED_VENV],
  )
})

test('offers the shared folder even when it has no packages yet', () => {
  // names() drops the 'shared' key while the folder is empty
  assert.deepEqual(wheelInstallTargets({ DEFAULT__demo__0: [] }), [
    'DEFAULT__demo__0',
    SHARED_VENV,
  ])
})

test('parses wheel and sdist file names to canonical name and version', () => {
  assert.deepEqual(parsePackageFilename('Requests-2.34.2-py3-none-any.whl'), [
    'requests',
    '2.34.2',
  ])
  assert.deepEqual(
    parsePackageFilename('my_custom.lib-1.0.0-1-py3-none-any (1).whl'),
    ['my-custom-lib', '1.0.0'],
  )
  assert.deepEqual(parsePackageFilename('django-2fa-1.0.tar.gz'), [
    'django-2fa',
    '1.0',
  ])
  assert.equal(parsePackageFilename('openc3-cosmos-demo-7.0.0.gem'), null)
  assert.equal(parsePackageFilename('notes.txt'), null)
})

test('strips only a numeric duplicate suffix before the extension', () => {
  assert.deepEqual(parsePackageFilename('django-2fa-1.0  (12).TAR.GZ'), [
    'django-2fa',
    '1.0',
  ])
  assert.deepEqual(parsePackageFilename('foo-1.0 (2).zip'), ['foo', '1.0'])
  assert.deepEqual(parsePackageFilename('foo-1.0 (beta).zip'), [
    'foo',
    '1.0 (beta)',
  ])
  assert.equal(parsePackageFilename('foo-1.0 (2).gem'), null)
})

test('parses a name with a long run of whitespace in linear time', () => {
  // The old /\s*\(\d+\)/ suffix regex took about 5 s on this
  const name = `a${' '.repeat(100_000)}x.whl`
  const start = performance.now()
  assert.equal(parsePackageFilename(name), null)
  assert.ok(performance.now() - start < 500)
})

test('flags uploads the system venv already has, with both versions', () => {
  const system = ['numpy-2.4.6', 'python-dateutil-2.9.0', 'requests-2.32.3']
  assert.deepEqual(
    systemPackageConflicts(
      [
        'requests-2.34.2-py3-none-any.whl',
        'python_dateutil-2.9.0-py2.py3-none-any.whl',
        'aioshelly-13.0.0-py3-none-any.whl',
      ],
      system,
    ),
    [
      {
        file: 'requests-2.34.2-py3-none-any.whl',
        name: 'requests',
        version: '2.34.2',
        systemVersion: '2.32.3',
      },
      {
        file: 'python_dateutil-2.9.0-py2.py3-none-any.whl',
        name: 'python-dateutil',
        version: '2.9.0',
        systemVersion: '2.9.0',
      },
    ],
  )
  // The system list has not loaded yet
  assert.deepEqual(
    systemPackageConflicts(['requests-2.34.2-py3-none-any.whl'], undefined),
    [],
  )
})

const SYSTEM = ['numpy-2.4.6', 'requests-2.32.3']
const REQUESTS_WHEEL = 'requests-2.34.2-py3-none-any.whl'
const NEW_WHEEL = 'aioshelly-13.0.0-py3-none-any.whl'
const VENVS = { cached: ['numpy-2.4.6'], DEFAULT__demo__0: [] }

test('uploads a wheel straight to shared with no plugin venvs and no system conflict', () => {
  const plan = uploadPlan([NEW_WHEEL], { cached: ['numpy-2.4.6'] }, SYSTEM)
  assert.equal(plan.open, false)
  assert.deepEqual(plan.conflicts, [])
})

test('never asks about a gem-only upload', () => {
  assert.equal(uploadPlan(['my-plugin-1.0.0.gem'], VENVS, SYSTEM).open, false)
})

test('opens with shared preselected to warn when there are no plugin venvs', () => {
  const plan = uploadPlan([REQUESTS_WHEEL], {}, SYSTEM)
  assert.equal(plan.open, true)
  assert.deepEqual(plan.targets, [SHARED_VENV])
  assert.equal(plan.selected, SHARED_VENV)
  assert.deepEqual(
    plan.conflicts.map((c) => [c.name, c.systemVersion, c.version]),
    [['requests', '2.32.3', '2.34.2']],
  )
})

test('asks for a target, with no preselection, when plugin venvs exist', () => {
  const plan = uploadPlan([NEW_WHEEL, 'my-plugin-1.0.0.gem'], VENVS, SYSTEM)
  assert.equal(plan.open, true)
  assert.deepEqual(plan.targets, ['DEFAULT__demo__0', SHARED_VENV])
  assert.equal(plan.selected, null)
})

test('warns about a system conflict only while shared is the target', () => {
  const { conflicts } = uploadPlan([REQUESTS_WHEEL], VENVS, SYSTEM)
  assert.equal(conflicts.length, 1)
  assert.deepEqual(conflictsForTarget(SHARED_VENV, conflicts), conflicts)
  assert.deepEqual(conflictsForTarget('DEFAULT__demo__0', conflicts), [])
  assert.deepEqual(conflictsForTarget(null, conflicts), [])
})

test('sends no plugin param for shared, so the server installs into the shared folder', () => {
  assert.equal(uploadPluginParam(SHARED_VENV), null)
  assert.equal(uploadPluginParam('DEFAULT__demo__0'), 'DEFAULT__demo__0')
})

test('opens the dialog when the system package list has not loaded', () => {
  // Unknown is not the same as no conflicts, even with no plugin venvs
  const plan = uploadPlan([NEW_WHEEL], {}, null)
  assert.equal(plan.open, true)
  assert.equal(plan.unchecked, true)
  assert.equal(plan.selected, SHARED_VENV)
  assert.deepEqual(plan.conflicts, [])
  // Once it loads, the same upload needs no dialog
  const loaded = uploadPlan([NEW_WHEEL], {}, SYSTEM)
  assert.equal(loaded.open, false)
  assert.equal(loaded.unchecked, false)
  // A gem never needs the list
  assert.equal(uploadPlan(['my-plugin-1.0.0.gem'], {}, null).open, false)
})
