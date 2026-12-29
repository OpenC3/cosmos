# encoding: ascii-8bit

# Copyright 2026 OpenC3, Inc.
# All Rights Reserved.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
# See LICENSE.md for more details.

# This file may also be used under the terms of a commercial license
# if purchased from OpenC3, Inc.

require 'openc3/models/model'
require 'openc3/utilities/store'

module OpenC3
  class PluginStoreModel < Model
    PRIMARY_KEY = 'openc3_plugin_store'
    DEFAULT_STORE_URL = 'https://store.openc3.com'
    # v1.3 adds the hardware discovery data of each plugin (see HardwareDiscovery).
    # Older stores (e.g. self-hosted) don't have it, so fall back to v1.2.
    JSON_ENDPOINT = '/api/v1.3/cosmos_plugins'
    FALLBACK_JSON_ENDPOINT = '/api/v1.2/cosmos_plugins'

    def self.set(plugin_store_data)
      Store.set(PRIMARY_KEY, plugin_store_data)
    end

    def self.all()
      Store.get(PRIMARY_KEY)
    end

    def self.plugin_store_error(message)
      Store.set(PRIMARY_KEY, {
        date: Time.now.utc.iso8601,
        title: 'Plugin Store Error',
        body: message,
        error: true,
      }.to_json)
    end

    def self.get_by_id(id)
      plugins = JSON.parse(all()) rescue []
      return nil unless plugins.is_a?(Array) # as opposed to a Hash, which indicates an error

      plugins.find { |plugin| plugin["id"] == Integer(id) }
    end

    def self.update
      url_setting = SettingModel.get(name: 'store_url', scope: 'DEFAULT')
      store_url = url_setting['data'] if url_setting
      store_url = DEFAULT_STORE_URL if store_url.nil? or store_url.strip.empty?

      api_key_setting = SettingModel.get(name: 'store_api_key', scope: 'DEFAULT')
      api_key = api_key_setting['data'] if api_key_setting

      conn = Faraday.new(url: store_url) do |faraday|
        if api_key && !api_key.strip.empty?
          faraday.headers['Authorization'] = "Bearer #{api_key}"
        end
      end

      response = conn.get(JSON_ENDPOINT)
      # Stores without v1.3 reject it as an unknown API version
      response = conn.get(FALLBACK_JSON_ENDPOINT) if [400, 404].include?(response.status)
      if response.success?
        self.set(response.body)
      else
        self.plugin_store_error("Error contacting plugin store at #{store_url} (status: #{response.status})")
      end
    rescue Exception => e
      self.plugin_store_error("Error contacting plugin store at #{store_url}. #{e.message})")
    end

    def self.ensure_exists
      plugins = self.all()
      self.update() if plugins.nil? or plugins.length.zero? or plugins[0]['error']
    end
  end
end
