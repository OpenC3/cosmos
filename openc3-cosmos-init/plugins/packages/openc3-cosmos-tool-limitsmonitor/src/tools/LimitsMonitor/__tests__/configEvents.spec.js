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
import { targetDeleted } from '../configEvents'

// Batches as ConfigEventsChannel delivers them: TopicsThread broadcasts
// results.as_json, so each batch arrives as an array of objects, not a
// JSON string
const event = (kind, type, name) => ({
  kind,
  type,
  name,
  plugin: 'openc3-cosmos-demo-1.0.0.gem__20261205000000',
  msg_id: '1764950400000-0',
})

describe('targetDeleted', () => {
  it('is true when the batch deleted a target', () => {
    expect(
      targetDeleted([
        event('created', 'microservice', 'DEFAULT__DECOM__INST'),
        event('deleted', 'target', 'INST'),
      ]),
    ).toBe(true)
  })

  it('is false for created targets and for other deletions', () => {
    expect(
      targetDeleted([
        event('created', 'target', 'INST'),
        event('deleted', 'tool', 'limitsmonitor'),
        event('deleted', 'interface', 'INST_INT'),
      ]),
    ).toBe(false)
  })

  it('is false for an empty batch', () => {
    expect(targetDeleted([])).toBe(false)
  })
})
