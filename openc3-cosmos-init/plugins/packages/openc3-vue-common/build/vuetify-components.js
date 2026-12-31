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

// Stands in for 'vuetify/components', which vuetify-sonner imports, so toasts
// use the copy of Vuetify that tool-base serves. The build would otherwise
// bundle a second copy, which reads process.env and fails in a browser.
import { components } from 'vuetify'

export const {
  VAvatar,
  VBtn,
  VCard,
  VCardActions,
  VCardText,
  VExpandTransition,
  VIcon,
  VImg,
  VProgressCircular,
  VProgressLinear,
  VSpacer,
} = components
