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

import type { Locator, Page } from '@playwright/test'

// The only place for selectors that depend on Vuetify's markup, so a Vuetify
// upgrade changes them once. Use these only for what has no role, label or
// data-test to select by.

// The text box of a v-select, v-autocomplete or v-combobox. They also have a
// hidden input, so a plain 'input' matches two.
export const DROPDOWN_INPUT = '[role=combobox]'

// The chosen value a dropdown shows
export const SELECTED_TEXT = '.v-autocomplete__selection-text'

// An option's title, without its subtitle
export const OPTION_TITLE = '.v-list-item-title'

// A v-data-table's rows, without its "no data" and spacer rows
export const TABLE_ROW = 'tr.v-data-table__tr'

// The dropdown showing the given label or value. Its text box is covered by
// the value, so click this to open it.
export function dropdown(parent: Page | Locator, text: string): Locator {
  return parent.locator('.v-field').filter({ hasText: text })
}
