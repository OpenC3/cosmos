/* Copyright 2026 OpenC3, Inc. All Rights Reserved. See LICENSE.md. */

import assert from 'node:assert/strict'
import { test } from 'node:test'
import {
  SHARED_VENV,
  parsePackageFilename,
  systemPackageConflicts,
  wheelInstallTargets,
} from '../src/tools/admin/tabs/pythonVenvTargets.js'

// The /openc3-api/packages python response: 'cached' is the UV cache and
// 'shared' the PYTHONUSERBASE folder; every other key is a plugin venv.

test('offers no choice when the only keys are the cache and shared folder', () => {
  // A seeded cache used to open the venv dialog with nothing to pick
  assert.deepEqual(
    wheelInstallTargets({ cached: ['numpy-2.4.6'], shared: ['requests-2.34.2'] }),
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
  assert.deepEqual(
    parsePackageFilename('Requests-2.34.2-py3-none-any.whl'),
    ['requests', '2.34.2'],
  )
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
