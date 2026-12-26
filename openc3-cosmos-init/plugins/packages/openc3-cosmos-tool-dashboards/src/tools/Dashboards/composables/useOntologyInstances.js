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

import { ref, shallowRef } from 'vue'
import { OpenC3Api } from '@openc3/js-common/services'

// Which targets implement which ontologies, for choosing a role's target.
// instances is null until the first load() succeeds; loadError is the message
// when the latest one failed.
export function useOntologyInstances() {
  const instances = shallowRef(null)
  const loadError = ref(null)
  let latest = 0

  async function load() {
    const request = ++latest
    try {
      const loaded = await new OpenC3Api().get_ontology_instances()
      if (request !== latest) return
      instances.value = loaded
      loadError.value = null
    } catch (error) {
      if (request === latest) loadError.value = error.message || String(error)
    }
  }

  return { instances, loadError, load }
}
