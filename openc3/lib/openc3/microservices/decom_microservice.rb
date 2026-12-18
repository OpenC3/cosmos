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

require 'time'
require 'thread'
require 'openc3/microservices/microservice'
require 'openc3/microservices/decom_common'
require 'openc3/microservices/interface_decom_common'
require 'openc3/microservices/interface_microservice'
require 'openc3/topics/telemetry_decom_topic'
require 'openc3/topics/limits_event_topic'

module OpenC3
  class LimitsResponseThread
    def initialize(microservice_name:, queue:, logger:, metric:, scope:)
      @microservice_name = microservice_name
      @queue = queue
      @logger = logger
      @metric = metric
      @scope = scope
      @count = 0
      @error_count = 0
      @metric.set(name: 'limits_response_total', value: @count, type: 'counter')
      @metric.set(name: 'limits_response_error_total', value: @error_count, type: 'counter')
    end

    def start
      @thread = Thread.new do
        run()
      rescue Exception => e
        @logger.error "#{@microservice_name}: Limits Response thread died: #{e.formatted}"
        raise e
      end
      ThreadManager.instance.register(@thread, stop_object: self)
    end

    def stop
      if @thread
        OpenC3.kill_thread(self, @thread)
        @thread = nil
      end
    end

    def graceful_kill
      @queue << [nil, nil, nil]
    end

    def run
      while true
        packet, item, old_limits_state = @queue.pop()
        break if packet.nil?

        begin
          item.limits.response.call(packet, item, old_limits_state)
        rescue Exception => e
          @error_count += 1
          @metric.set(name: 'limits_response_error_total', value: @error_count, type: 'counter')
          @logger.error "#{packet.target_name} #{packet.packet_name} #{item.name} Limits Response Exception!"
          @logger.error "Called with old_state = #{old_limits_state}, new_state = #{item.limits.state}"
          @logger.error e.filtered
        end

        @count += 1
        @metric.set(name: 'limits_response_total', value: @count, type: 'counter')
      end
    end
  end

  class DecomMicroservice < Microservice
    include InterfaceDecomCommon
    LIMITS_STATE_INDEX = { RED_LOW: 0, YELLOW_LOW: 1, YELLOW_HIGH: 2, RED_HIGH: 3, GREEN_LOW: 4, GREEN_HIGH: 5 }
    # Queue the decom stream and CVT writes and flush them every update interval (seconds)
    DEFAULT_UPDATE_INTERVAL = 0.1

    # Decom never uses descriptions so don't keep them in memory
    def load_descriptions?
      false
    end

    def initialize(*args)
      super(*args)
      # Should only be one target, but there might be multiple decom microservices for a given target
      # First Decom microservice has no number in the name
      if @name =~ /__DECOM__/
        @topics << "#{@scope}__DECOMINTERFACE__{#{@target_names[0]}}"
      end
      @limits_event_topic = "#{@scope}__openc3_limits_events"
      @topics << @limits_event_topic
      Topic.update_topic_offsets(@topics, db_shard: @db_shard)
      setup_queued_writes()
      # Last limits event read, used to detect events trimmed before they were read.
      # Read from the stream rather than the thread's cached offsets. The run thread
      # starts reading at or after this point, so it can only cause an extra resync.
      @limits_event_offset = Topic.get_last_offset(@limits_event_topic, db_shard: @db_shard)
      # Initialize before assigning limits_change_callback - sync_system below
      # can fire the callback synchronously for any persisted-disabled items.
      @limits_response_queue = Queue.new
      @limits_response_thread = nil
      @resyncing_limits = false
      # Only for this microservice's targets. Other decom microservices in the same
      # process (a MULTI or MULTIGROUP) share System and handle their own targets.
      callback = method(:limits_change_callback)
      @target_names.each do |target_name|
        System.telemetry.packets(target_name).each do |_packet_name, packet|
          packet.limits_change_callback = callback
        end
      rescue RuntimeError
        # Target has no telemetry
      end
      # Likewise only apply limits events to this microservice's targets. Disabling
      # limits calls the target's limits change callback every time, so if every
      # decom in the process applied every event, each disable would be reported
      # (and its limits response run) once per decom. These are the live packet
      # hashes so dynamically added packets are included.
      @limits_telemetry = System.telemetry.all.select { |target_name, _packets| @target_names.include?(target_name) }
      LimitsEventTopic.sync_system(scope: @scope, telemetry: @limits_telemetry)
      target_model = TargetModel.get_model(name: @target_names[0], scope: @scope)
      @stored_limits_mode = target_model ? (target_model.stored_limits_mode || 'PROCESS') : 'PROCESS'
      @error_count = 0
      @metric.set(name: 'decom_total', value: @count, type: 'counter')
      @metric.set(name: 'decom_error_total', value: @error_count, type: 'counter')
    end

    # Queue the decom stream and CVT writes like interfaces queue the raw stream writes.
    # The UPDATE_INTERVAL option (TargetModel DECOM_UPDATE_INTERVAL) sets how often the
    # queue is flushed in one pipelined batch. 0 (or less) writes directly to Redis.
    def setup_queued_writes
      update_interval = DEFAULT_UPDATE_INTERVAL
      ((@config && @config['options']) || []).each do |option_name, option_value|
        update_interval = option_value.to_f if option_name.to_s.upcase == 'UPDATE_INTERVAL'
      end
      @queued = update_interval > 0.0
      if @queued
        # Apply to every db_shard since writes are routed to the shard of each target.
        # Decoms in a microservice group share the process's queues, so the fastest wins.
        EphemeralStoreQueued.set_update_interval_all_shards(update_interval, fastest: true)
        StoreQueued.set_update_interval_all_shards(update_interval, fastest: true)
      end
    end

    def run
      @limits_response_thread = LimitsResponseThread.new(microservice_name: @name, queue: @limits_response_queue, logger: @logger, metric: @metric, scope: @scope)
      @limits_response_thread.start()

      setup_microservice_topic()
      while true
        break if @cancel_thread

        begin
          limits_events_checked = false
          OpenC3.in_span("read_topics") do
            Topic.read_topics(@topics, db_shard: @db_shard) do |topic, msg_id, msg_hash, redis|
              break if @cancel_thread
              if topic == @microservice_topic
                microservice_cmd(topic, msg_id, msg_hash, redis)
              elsif topic == @limits_event_topic
                # Any gap is before the first event in a read so only check once per read
                unless limits_events_checked
                  resync_if_limits_events_trimmed()
                  limits_events_checked = true
                end
                @limits_event_offset = msg_id
                event = JSON.parse(msg_hash['event'], allow_nan: true, create_additions: true)
                LimitsEventTopic.process_event(event, scope: @scope, telemetry: @limits_telemetry)
              elsif topic =~ /__DECOMINTERFACE/
                if msg_hash.key?('inject_tlm')
                  handle_inject_tlm_with_ack(msg_hash['inject_tlm'], msg_id)
                  next
                end
                if msg_hash.key?('build_cmd')
                  handle_build_cmd(msg_hash['build_cmd'], msg_id)
                  next
                end
                if msg_hash.key?('get_tlm_buffer')
                  handle_get_tlm_buffer(msg_hash['get_tlm_buffer'], msg_id)
                  next
                end
              else
                decom_packet(topic, msg_id, msg_hash, redis)
                @metric.set(name: 'decom_total', value: @count, type: 'counter')
              end
              @count += 1
            end
          end
        rescue => e
          @error_count += 1
          @metric.set(name: 'decom_error_total', value: @error_count, type: 'counter')
          @error = e
          @logger.error("Decom error: #{e.formatted}")
        end
      end

      @limits_response_thread.stop()
      @limits_response_thread = nil
    end

    # Limits events are only read between batches of packets, so a decom microservice
    # working through a backlog can fall far enough behind that a flood of LIMITS_CHANGE
    # events trims control events (enable, settings, etc) before it reads them.
    # Recover by reloading all limits state from the store, which is always current.
    def resync_if_limits_events_trimmed
      if LimitsEventTopic.events_trimmed?(@limits_event_offset, scope: @scope, db_shard: @db_shard)
        @logger.warn("#{@name}: Limits events were trimmed before they could be read, resyncing limits")
        # Don't publish the limits changes the resync makes. Otherwise a large
        # resync can trim the stream again and cause another resync.
        @resyncing_limits = true
        begin
          LimitsEventTopic.resync_system(scope: @scope, telemetry: @limits_telemetry)
        ensure
          @resyncing_limits = false
        end
      end
    end

    def decom_packet(topic, msg_id, msg_hash, _redis)
      OpenC3.in_span("decom_packet") do
        update_topic_lag(topic, msg_id, metric_name: 'decom_topic_delta_seconds', help: 'Delta time between data written to stream and decom start')

        #######################################
        # Build packet object from topic data
        #######################################
        target_name = msg_hash["target_name"]
        packet_name = msg_hash["packet_name"]
        packet = System.telemetry.packet(target_name, packet_name)
        packet.stored = ConfigParser.handle_true_false(msg_hash["stored"])
        # Note: Packet time will be recalculated as part of decom so not setting
        packet.received_time = Time.from_nsec_from_epoch(msg_hash["received_time"].to_i)
        packet.received_count = msg_hash["received_count"].to_i
        extra = msg_hash["extra"]
        if extra and extra.length > 0
          extra = JSON.parse(extra, allow_nan: true, create_additions: true)
          packet.extra = extra
        end
        packet.buffer = msg_hash["buffer"]

        DecomCommon.decom_and_publish(
          packet,
          scope: @scope,
          target_names: @target_names,
          logger: @logger,
          name: @name,
          check_limits: true,
          stored_limits_mode: @stored_limits_mode,
          queued: @queued,
          metric: @metric,
          error_callback: ->(e) {
            @error_count += 1
            @metric.set(name: 'decom_error_total', value: @error_count, type: 'counter')
            @error = e
          },
        )
      end
    end

    # Called when an item in any packet changes limits states.
    #
    # @param packet [Packet] Packet which has had an item change limits state
    # @param item [PacketItem] The item which has changed limits state
    # @param old_limits_state [Symbol] The previous state of the item. See
    #   {PacketItemLimits#state}
    # @param value [Object] The current value of the item
    # @param log_change [Boolean] Whether to log this limits change event
    def limits_change_callback(packet, item, old_limits_state, value, log_change)
      return if @cancel_thread
      # Make a copy because packet_time is frozen
      if packet.packet_time
        packet_time = packet.packet_time.dup
      else
        packet_time = Time.now.utc
      end
      custom = item.limits.custom_for(System.limits_set)
      if item.limits.state.nil? && item.limits.enabled && custom
        # Custom limits returned no limits state (or failed)
        message = "#{packet.target_name} #{packet.packet_name} #{item.name} has no #{PacketItemLimits.custom_name(custom)} limits state"
      elsif item.limits.state.nil? && item.limits.enabled && (item.limits.values || item.limits.custom)
        # Items don't have to define DEFAULT so an enabled item can have no
        # limits in the current limits set, which clears its state
        message = "#{packet.target_name} #{packet.packet_name} #{item.name} has no #{System.limits_set} limits"
      elsif item.limits.state.nil? && item.limits.enabled && item.states && value.nil?
        # Changing the limits set cleared an item with STATE whose current state
        # has no color in the new limits set (or DEFAULT)
        message = "#{packet.target_name} #{packet.packet_name} #{item.name} has no #{System.limits_set} color for its state"
      elsif !value.nil?
        message = "#{packet.target_name} #{packet.packet_name} #{item.name} = #{value} is #{item.limits.state}"
        values = nil
        if item.limits.values && !custom
          values = item.limits.values[System.limits_set] || item.limits.values[:DEFAULT]
        end
        if custom
          message += " (#{PacketItemLimits.custom_name(custom)})"
        elsif values
          # Check if the state is RED_LOW, YELLOW_LOW, YELLOW_HIGH, RED_HIGH, GREEN_LOW, GREEN_HIGH
          if LIMITS_STATE_INDEX[item.limits.state]
            # Directly index into the values and return the value
            message += " (#{values[LIMITS_STATE_INDEX[item.limits.state]]})"
          elsif item.limits.state == :GREEN
            # If we're green we display the green range (YELLOW_LOW - YELLOW_HIGH)
            # falling back to red when yellow is undefined and infinity when both are
            low = values[1] || values[0] || '-Infinity'
            high = values[2] || values[3] || 'Infinity'
            message += " (#{low} to #{high})"
          elsif item.limits.state == :BLUE
            # If we're blue we display the blue range (GREEN_LOW - GREEN_HIGH)
            message += " (#{values[4]} to #{values[5]})"
          end
        elsif item.limits.change_type
          message += " (#{item.limits.change_type})"
        end
      else
        message = "#{packet.target_name} #{packet.packet_name} #{item.name} is disabled"
      end

      # Include the packet_time in the log json but not the log message
      time = { packet_time: packet_time.utc.iso8601(6) }
      if log_change
        case item.limits.state
        when :BLUE, :GREEN, :GREEN_LOW, :GREEN_HIGH
          # Only print INFO messages if we're changing ... not on initialization
          @logger.info(message, other: time) if old_limits_state
        when :YELLOW, :YELLOW_LOW, :YELLOW_HIGH
          @logger.warn(message, other: time, type: Logger::NOTIFICATION)
        when :RED, :RED_LOW, :RED_HIGH
          @logger.error(message, other: time, type: Logger::ALERT)
        end
      end

      # The openc3_limits_events topic can be listened to for all limits events, it is a continuous stream
      event = { type: :LIMITS_CHANGE, target_name: packet.target_name, packet_name: packet.packet_name,
                item_name: item.name, old_limits_state: old_limits_state.to_s, new_limits_state: item.limits.state.to_s,
                time_nsec: packet_time.to_nsec_from_epoch, message: message.to_s }
      suppress_stored = packet.stored && @stored_limits_mode != 'PROCESS'
      event[:suppress_stored] = true if suppress_stored
      LimitsEventTopic.write(event, scope: @scope, publish: !@resyncing_limits)

      if item.limits.response && !suppress_stored
        copied_packet = packet.deep_copy
        copied_item = packet.items[item.name]
        @limits_response_queue << [copied_packet, copied_item, old_limits_state]
      end
    end
  end
end

if __FILE__ == $0
  OpenC3::DecomMicroservice.run
  OpenC3::ThreadManager.instance.shutdown
  OpenC3::ThreadManager.instance.join
end
