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
import { itemLabel, itemLabels } from '../panels/itemLabels'

const item = (path, instance) => {
  const [targetName, packetName, itemName] = path.split(' ')
  return { targetName, packetName, itemName, ...(instance && { instance }) }
}
const labels = (...items) =>
  itemLabels(
    items.map((each) => (Array.isArray(each) ? item(...each) : item(each))),
  )

describe('itemLabels', () => {
  it('are the names, with the target when there are several', () => {
    expect(labels('INST HS TEMP1', 'INST HS TEMP2', 'INST ADCS Q1')).toEqual([
      'TEMP1',
      'TEMP2',
      'Q1',
    ])
    expect(labels('INST HS TEMP1', 'INST2 HS TEMP1')).toEqual([
      'INST TEMP1',
      'INST2 TEMP1',
    ])
    expect(labels()).toEqual([])
  })

  it('tell the channels of a target apart', () => {
    expect(
      labels(
        ['PS CH1_STATUS VOLTS', 'CH1'],
        ['PS CH2_STATUS VOLTS', 'CH2'],
        ['PS CH2_STATUS AMPS', 'CH2'],
      ),
    ).toEqual(['CH1 VOLTS', 'CH2 VOLTS', 'AMPS'])
    expect(
      labels(
        ['PS CH1_STATUS VOLTS', 'CH1'],
        ['PS CH2_STATUS VOLTS', 'CH2'],
        'INST HS VOLTS',
      ),
    ).toEqual(['PS CH1 VOLTS', 'PS CH2 VOLTS', 'INST VOLTS'])
  })

  it('have the packet when the instance is not enough', () => {
    expect(labels('PS OUT VOLTS', 'PS IN VOLTS')).toEqual([
      'OUT VOLTS',
      'IN VOLTS',
    ])
    expect(
      labels(['PS CH1_STATUS VOLTS', 'CH1'], 'PS CH2_STATUS VOLTS'),
    ).toEqual(['CH1_STATUS VOLTS', 'CH2_STATUS VOLTS'])
    expect(
      labels(['PS CH1_IN VOLTS', 'CH1'], ['PS CH1_OUT VOLTS', 'CH1']),
    ).toEqual(['CH1_IN VOLTS', 'CH1_OUT VOLTS'])
  })

  it('do not change for the same item twice', () => {
    expect(labels('INST HS TEMP1', 'INST HS TEMP1')).toEqual(['TEMP1', 'TEMP1'])
  })

  it('can be had for one item', () => {
    const items = [item('A P X'), item('B P X')]
    expect(itemLabel(items, items[1])).toBe('B X')
  })
})
