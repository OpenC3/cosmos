# encoding: ascii-8bit

# Copyright 2022 Ball Aerospace & Technologies Corp.
# All Rights Reserved.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
# See LICENSE.md for more details.

# Modified by OpenC3, Inc.
# All changes Copyright 2026, OpenC3, Inc.
# All Rights Reserved
#
# This file may also be used under the terms of a commercial license
# if purchased from OpenC3, Inc.

require 'openc3/models/model'
require 'openc3/models/db_sharded_model'
require 'openc3/utilities/db_shard_resolver'

module OpenC3
  class MicroserviceStatusModel < Model
    include DbShardedModel

    PRIMARY_KEY = 'openc3_microservice_status'

    attr_accessor :state
    attr_accessor :count
    attr_accessor :error
    attr_accessor :custom

    # Look up db_shard from the corresponding MicroserviceModel.
    def self._lookup_db_shard(name, scope:) # NOSONAR
      DbShardResolver.lookup(:microservice, name) || 0
    end

    # Collect all unique db_shard values from MicroserviceModels.
    def self._collect_db_shards(scope:)
      DbShardResolver.active_db_shards(['openc3_microservices'], name_prefix: scope ? "#{scope}__" : nil)
    end

    # NOTE: The following three class methods are used by the ModelController
    # and are reimplemented to enable various Model class methods to work
    def self.get(name:, scope:)
      _db_sharded_get("#{scope}__#{PRIMARY_KEY}", name: name, scope: scope)
    end

    def self.names(scope:)
      _db_sharded_names("#{scope}__#{PRIMARY_KEY}", scope: scope)
    end

    def self.all(scope:)
      _db_sharded_all("#{scope}__#{PRIMARY_KEY}", scope: scope)
    end

    def initialize(
      name:,
      state: nil,
      count: 0,
      error: nil,
      custom: nil,
      updated_at: nil,
      plugin: nil,
      scope:
    )
      super("#{scope}__#{PRIMARY_KEY}", name: name, updated_at: updated_at, plugin: plugin, scope: scope)
      @state = state
      @count = count
      @error = error
      @custom = custom
    end

    def create(update: false, force: false, queued: false)
      _db_sharded_create(self.class._db_shard_for_name(@name, scope: @scope, use_cache: true), update: update, force: force, queued: queued)
    end

    def destroy
      _db_sharded_destroy(self.class._db_shard_for_name(@name, scope: @scope))
    end

    def as_json(*a)
      {
        'name' => @name,
        'state' => @state,
        'count' => @count,
        'error' => @error.as_json(),
        'custom' => @custom.as_json(),
        'plugin' => @plugin,
        'updated_at' => @updated_at
      }
    end
  end
end
