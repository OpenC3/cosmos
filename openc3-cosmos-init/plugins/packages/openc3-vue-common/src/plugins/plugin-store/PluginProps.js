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

import { Api, OpenC3Api } from '@openc3/js-common/services'

const SETTING_NAME = 'store_url'
const DEFAULT_STORE_URL = 'https://store.openc3.com'

export default {
  props: {
    id: Number,
    name: String,
    title: String,
    // titleSlug: String,
    author: String,
    // authorSlug: String,
    author_extra: Object,
    description: String,
    keywords: Array,
    img_path: String, // Set for local plugins
    image_url: String, // Set for OpenC3 Store plugins
    licenses: Array,
    // rating: Number,
    // downloads: Number,
    homepage: String,
    repository: String,
    gem_url: String,
    minimum_cosmos_version: String,
    checksum: String,
    versions: Array,
    current_version_id: Number,
    access: String,
    entitled: Boolean,
    installAllowed: {
      type: Boolean,
      default: true,
    },
  },
  data: function () {
    return {
      _api: new OpenC3Api(),
      _storeUrl: '',
      imageContents: null,
    }
  },
  computed: {
    plugin: function () {
      return {
        id: this.id,
        name: this.name,
        title: this.title,
        // titleSlug: this.titleSlug,
        author: this.author,
        // authorSlug: this.authorSlug,
        author_extra: this.author_extra,
        description: this.description,
        keywords: this.keywords,
        img_path: this.img_path,
        image_url: this.image_url,
        licenses: this.licenses,
        // rating: this.rating,
        // downloads: this.downloads,
        homepage: this.homepage,
        repository: this.repository,
        gem_url: this.gem_url,
        minimum_cosmos_version: this.minimum_cosmos_version,
        checksum: this.checksum,
        versions: this.versions,
        current_version_id: this.current_version_id,
        access: this.access,
        entitled: this.entitled,
        installAllowed: this.installAllowed,
      }
    },
    canInstall: function () {
      return this.entitled && this.installAllowed
    },
    installTooltip: function () {
      if (!this.installAllowed) {
        return 'Only admin users can install plugins.'
      }
      return this.accessTooltip
    },
    imageContentsWithMimeType: function () {
      if (this.imageContents) {
        const magicNumbers = {
          'image/bmp': [0x42, 0x4d],
          'image/jpeg': [0xff, 0xd8, 0xff],
          'image/png': [0x89, 0x50, 0x4e, 0x47],
          'image/gif': [0x47, 0x49, 0x46, 0x38],
          'image/webp': [0x52, 0x49, 0x46, 0x46],
        }
        // Decode only the first 8 base64 chars (6 bytes) and read the raw byte
        // values; TextEncoder would UTF-8 encode bytes >= 0x80 into two bytes
        const fileHead = Array.from(
          globalThis.atob(this.imageContents.slice(0, 8)),
          (char) => char.codePointAt(0),
        )
        const found = Object.entries(magicNumbers).find(([_, magicNumber]) => {
          return magicNumber.every((byte, i) => byte === fileHead[i])
        })
        if (found) {
          const [mimeType] = found
          return `data:${mimeType};base64,${this.imageContents}`
        }
      }
      return undefined
    },
    _navigableStoreUrl: function () {
      return this._storeUrl.replace('host.docker.internal', 'localhost')
    },
    storeLink: function () {
      if (this.hasStoreListing && this._navigableStoreUrl) {
        return new URL(`/cosmos_plugins/${this.id}`, this._navigableStoreUrl)
      }
      return null
    },
    hasStoreListing: function () {
      return !!this.id
    },
    hasDetails: function () {
      if (this.hasStoreListing) {
        return true
      }
      return !!this.title && !!this.description
    },
    isPluginInstalled: function () {
      return !!this.name // Plugins only have a title, not a name, from the store
    },
    accessTooltip: function () {
      if (this.entitled) {
        return ''
      }
      if (localStorage.getItem('pluginStore.isApiKeySet') !== 'true') {
        return 'Please add your OpenC3 Store API key using the settings cog icon.'
      }
      if (this.access === 'enterprise') {
        return 'A COSMOS Enterprise license is required for this plugin.'
      } else {
        return 'Please contact sales@openc3.com for access to this plugin.'
      }
    },
  },
  created: async function () {
    try {
      this._storeUrl =
        (await this._api.get_setting(SETTING_NAME)) || DEFAULT_STORE_URL
    } catch {
      this._storeUrl = DEFAULT_STORE_URL
    }
    if (this.img_path) {
      try {
        const params = new URLSearchParams({
          volume: 'OPENC3_GEMS_VOLUME',
          scope: globalThis.openc3Scope,
        })
        const { data } = await Api.get(
          `/openc3-api/storage/download_file/${encodeURIComponent(this.img_path)}?${params}`,
        )
        this.imageContents = data.contents
      } catch {
        // Failed to get image, don't do anything
      }
    }
  },
}
