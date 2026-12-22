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
require 'openc3/models/activity_model'
require 'openc3/models/microservice_model'
require 'openc3/topics/timeline_topic'
require 'openc3/config/config_parser'

module OpenC3
  class TimelineError < StandardError; end

  class TimelineInputError < TimelineError; end

  class TimelineModel < Model
    attr_reader :execute

    PRIMARY_KEY = 'openc3_timelines'.freeze # MUST be equal to ActivityModel::PRIMARY_KEY without leading __
    KEY = '__TIMELINE__'.freeze

    # @return [TimelineModel] Return the object with the name at
    def self.get(name:, scope:)
      json = super(PRIMARY_KEY, name: "#{scope}#{KEY}#{name}")
      unless json.nil?
        self.from_json(json, name: name, scope: scope)
      end
    end

    # Overrides Model.get_model because get already returns a model, not a Hash
    # @return [TimelineModel|nil] Model object or nil if name not found
    def self.get_model(name:, scope:)
      get(name: name, scope: scope)
    end

    # All scopes share one Redis hash, so the scope is part of each field name.
    # @param scope [String, nil] Scope to return, or nil for every scope
    # @return [Hash<String, Hash>] Timelines keyed by timeline name, or by the
    #   full "SCOPE__TIMELINE__NAME" field name if scope is nil
    def self.all(scope: nil)
      timelines = super(PRIMARY_KEY)
      return timelines unless scope

      prefix = "#{scope}#{KEY}"
      timelines.select { |field, _| field.start_with?(prefix) }
               .transform_keys { |field| field.delete_prefix(prefix) }
    end

    # @param scope [String, nil] Scope to return, or nil for every scope
    # @return [Array<String>] Timeline names, or the full "SCOPE__TIMELINE__NAME"
    #   field names if scope is nil
    def self.names(scope: nil)
      fields = super(PRIMARY_KEY)
      return fields unless scope

      prefix = "#{scope}#{KEY}"
      fields.select { |field| field.start_with?(prefix) }
            .map { |field| field.delete_prefix(prefix) }
    end

    # Deletes the timeline and its activities.
    def self.delete(name:, scope:, force: false)
      key = "#{scope}__#{PRIMARY_KEY}__#{name}"
      z = Store.zcard(key)
      if force == false && z > 0
        raise TimelineError.new "timeline contains activities, must force remove"
      end

      Store.multi do |multi|
        multi.del(key)
        multi.hdel(PRIMARY_KEY, "#{scope}#{KEY}#{name}")
      end
      return name
    end

    # @param name [String, nil] Timeline name, or nil to use the name in the JSON
    # @return [TimelineModel] Model generated from the passed JSON
    def self.from_json(json, scope:, name: nil)
      json = JSON.parse(json, allow_nan: true, create_additions: true) if String === json
      raise "json data is nil" if json.nil?
      json = json.transform_keys(&:to_sym)
      self.new(**json, name: name || json[:name], scope: scope)
    end

    def initialize(name:, scope:, updated_at: nil, color: nil, shard: 0, execute: true)
      if name.nil? || scope.nil?
        raise TimelineInputError.new "name or scope must not be nil"
      end

      super(PRIMARY_KEY, name: "#{scope}#{KEY}#{name}", scope: scope)
      @updated_at = updated_at
      @timeline_name = name
      @shard = shard.to_i # to_i to handle nil
      self.color = color
      self.execute = execute
    end

    def color=(color)
      if color.nil?
        color = '#%06x' % (rand * 0xffffff)
      end
      unless color =~ /#?([0-9a-fA-F]{6})/
        raise TimelineInputError.new "invalid color, must be in hex format, e.g. #FF0000"
      end
      color = "##{color}" unless color.start_with?('#')
      @color = color
    end

    def execute=(value)
      @execute = ConfigParser.handle_true_false(value)
    end

    # @return [Hash] generated from the TimelineModel
    def as_json(*a)
      {
        'name' => @timeline_name,
        'color' => @color,
        'execute' => @execute,
        'shard' => @shard,
        'scope' => @scope,
        'updated_at' => @updated_at
      }
    end

    # @return [] update the redis stream / timeline topic that something has changed
    def notify(kind:)
      notification = {
        'data' => JSON.generate(as_json, allow_nan: true),
        'kind' => kind,
        'type' => 'timeline',
        'timeline' => @timeline_name
      }
      begin
        TimelineTopic.write_activity(notification, scope: @scope)
      rescue StandardError => e
        raise TimelineInputError.new "Failed to write to stream: #{notification}, #{e}"
      end
    end

    def deploy
      topics = ["#{@scope}__#{PRIMARY_KEY}"]
      microservice = MicroserviceModel.new(
        name: @name,
        folder_name: nil,
        cmd: ['ruby', 'timeline_microservice.rb', @name],
        work_dir: '/openc3-enterprise/lib/openc3-enterprise/microservices',
        options: [],
        topics: topics,
        target_names: [],
        plugin: nil,
        shard: @shard,
        scope: @scope
      )
      microservice.create
      notify(kind: 'created')
    end

    def undeploy
      model = MicroserviceModel.get_model(name: @name, scope: @scope)
      if model
        model.destroy
        notify(kind: 'deleted')
      end
    end
  end
end
