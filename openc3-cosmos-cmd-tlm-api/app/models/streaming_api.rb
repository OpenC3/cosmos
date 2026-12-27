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
#
# A portion of this file was funded by Blue Origin Enterprises, L.P.
# See https://github.com/OpenC3/cosmos/pull/1957

require 'openc3'
require_relative 'logged_streaming_thread'
require_relative 'realtime_streaming_thread'
require_relative 'streaming_key'
require_relative 'streaming_object'
require_relative 'streaming_object_collection'
OpenC3.require_file 'openc3/utilities/authorization'
OpenC3.require_file 'openc3/models/target_model'

class StreamingApi
  include OpenC3::Authorization

  KILL_TIMEOUT_SECONDS = 1.1

  SAMPLE_TYPES = [:RANGE, :LAST].freeze
  MIN_SAMPLE_INTERVAL = 0.001 # seconds

  def initialize(subscription_key, scope: nil)
    @subscription_key = subscription_key
    @scope = scope
    @mutex = Mutex.new
    @realtime_thread = nil
    @logged_threads = []
    @notices = false
    @include_times = false
  end

  # True once a client asked for __packet_time and __received_time in each result
  attr_reader :include_times

  # Create new StreamingObjects using the data['items'] and add them to the StreamingObjectCollection
  def build_item_collection(collection, data, start_time: nil, end_time: nil, scope: nil, token: nil, time_type: :PACKET)
    data["items"].each do |key, item_key|
      item_key = key unless item_key
      # Unwrap LATEST packet into individual items
      parsed = StreamingKey.parse(key, item_key: true)
      if parsed.packet_name == 'LATEST'
        # The item to packet map only covers telemetry
        raise "LATEST is only supported for telemetry: #{key}" if parsed.cmd_or_tlm == :CMD
        item_map = OpenC3::TargetModel.get_item_to_packet_map(parsed.target_name, scope: scope)
        packet_names = item_map[parsed.item_name]
        raise "Item '#{parsed.target_name} LATEST #{parsed.item_name}' does not exist for scope: #{scope}" unless packet_names
        # Skip packets the user can't access unless they can't access any of them
        auth_error = nil
        added = false
        packet_names.each do |packet_name|
          new_key = parsed.with(packet_name: packet_name).to_key_string
          collection.add(StreamingObject.new(new_key, start_time, end_time, item_key: item_key, source_key: key, scope: scope, token: token, time_type: time_type))
          added = true
        rescue OpenC3::AuthError, OpenC3::ForbiddenError => e
          OpenC3::Logger.info("Skipping unauthorized LATEST packet: #{new_key}")
          auth_error = e
        end
        raise auth_error if auth_error and not added
      else
        collection.add(StreamingObject.new(key, start_time, end_time, item_key: item_key, scope: scope, token: token, time_type: time_type))
      end
    end
  end

  # Expand ANY packet key containing COSMOS_ALL into individual packet keys.
  # Supports:
  #   MODE__CMDORTLM__COSMOS_ALL[__VALUETYPE]          - all targets, all packets
  #   MODE__CMDORTLM__TARGET__COSMOS_ALL[__VALUETYPE]  - one target, all packets
  # Unauthorized packets are silently skipped (Option A).
  def expand_all_packets(data, scope:)
    return unless data["packets"]

    expanded = []
    data["packets"].each do |key|
      parsed = StreamingKey.parse(key)

      if parsed.target_name == 'COSMOS_ALL'
        # MODE__CMDORTLM__COSMOS_ALL[__VALUETYPE]
        # When target_name is COSMOS_ALL, the value type occupies the packet_name position
        value_type = parsed.packet_name.empty? ? nil : parsed.packet_name
        targets = OpenC3::TargetModel.names(scope: scope)
        targets.each do |target_name|
          next if target_name == 'UNKNOWN' and parsed.stream_mode != :RAW

          packet_names = fetch_target_packet_names(target_name, type: parsed.packet_type, scope: scope)
          next unless packet_names

          packet_names.each do |packet_name|
            expanded << build_packet_key(parsed, target_name: target_name, packet_name: packet_name, value_type: value_type)
          end
        end
      elsif parsed.packet_name == 'COSMOS_ALL'
        # MODE__CMDORTLM__TARGET__COSMOS_ALL[__VALUETYPE]
        value_type = (parsed.stream_mode != :RAW) ? parsed.value_type : nil
        packet_names = fetch_target_packet_names(parsed.target_name, type: parsed.packet_type, scope: scope)
        next unless packet_names

        packet_names.each do |packet_name|
          expanded << build_packet_key(parsed, packet_name: packet_name, value_type: value_type)
        end
      else
        expanded << key
      end
    end
    data["packets"] = expanded
  end

  # Expand glob patterns (*, ?, []) in item keys into concrete item entries.
  # Mutates data["items"] in-place, replacing glob entries with expanded pairs.
  def expand_item_globs(data, scope:)
    return unless data["items"]

    expanded = []
    data["items"].each do |entry|
      key = entry.is_a?(Array) ? entry[0] : entry
      parsed = StreamingKey.parse(key, item_key: true)

      unless parsed.has_glob?
        expanded << entry
        next
      end

      if parsed.packet_name == 'LATEST'
        # LATEST + item glob: resolve item names from the item-to-packet map
        item_map = OpenC3::TargetModel.get_item_to_packet_map(parsed.target_name, scope: scope)
        item_map.each_key do |item_name|
          next unless File.fnmatch(escape_array_brackets(parsed.item_name.to_s), item_name, File::FNM_CASEFOLD)
          concrete_key = parsed.with(item_name: item_name).to_key_string
          expanded << [concrete_key, concrete_key]
        end
      else
        # Determine which packets to iterate over
        if parsed.packet_glob?
          packet_names = fetch_target_packet_names(parsed.target_name, type: parsed.packet_type, scope: scope)
          next unless packet_names

          packet_pattern = escape_array_brackets(parsed.packet_name.to_s)
          matched_packet_names = packet_names.select { |name| File.fnmatch(packet_pattern, name, File::FNM_CASEFOLD) }
        else
          matched_packet_names = [parsed.packet_name.to_s]
        end

        matched_packet_names.each do |pkt_name|
          if parsed.item_glob? || (parsed.packet_glob? && parsed.item_name)
            # Fetch packet items and filter by item name (glob or exact match)
            packet_def = fetch_packet_definition(parsed.target_name, pkt_name, type: parsed.packet_type, scope: scope)
            next unless packet_def

            item_pattern = escape_array_brackets(parsed.item_name.to_s)
            packet_def['items'].each do |item|
              next unless File.fnmatch(item_pattern, item['name'], File::FNM_CASEFOLD)
              concrete_key = parsed.with(packet_name: pkt_name, item_name: item['name']).to_key_string
              expanded << [concrete_key, concrete_key]
            end
          else
            # Packet glob only, no item name
            concrete_key = parsed.with(packet_name: pkt_name).to_key_string
            expanded << [concrete_key, concrete_key]
          end
        end
      end
    end
    data["items"] = expanded
  end

  # Request to add data to the stream
  #
  # data format:
  # scope: scope name
  # token: authorization token
  # start_time: 64-bit nanoseconds from unix epoch - If not present then realtime
  # end_time: 64-bit nanoseconds from unix epoch - If not present stream forever
  # time_type: PACKET (default) or RECEIVED - Whether start_time and end_time select data by
  #   packet time or received time. The chosen time is also what is returned as __time.
  #   RECEIVED is not supported for historical RAW packets.
  # include_times: true to also return __packet_time and __received_time (nanoseconds) in each
  #   result, regardless of time_type. Not added to REDUCED results, which only have a bucket time.
  # sample_interval: Seconds (at least 0.001) of the slices the stored values of DECOM items are
  #   sampled in, instead of sending every one of them. Realtime values aren't sampled. Only
  #   used with start_time, and not supported with time_type RECEIVED.
  # sample_type: RANGE (default) to send the lowest and highest value of each slice, or LAST
  #   to send its last row. Items which aren't numbers are always sent in full.
  # notices: true to also receive notice Hashes, e.g. { "__type" => "NOTICE", "notice" => "SKIPPED",
  #   "message" => "...", "skipped_seconds" => 12.3 } when realtime streaming falls behind and skips ahead
  # items: [ [ MODE__CMDORTLM__TARGET__PACKET__ITEM__VALUETYPE__REDUCEDTYPE, item_key] ]
  #   MODE - RAW, DECOM, REDUCED_MINUTE, REDUCED_HOUR, or REDUCED_DAY
  #   CMDORTLM - CMD or TLM
  #   TARGET - Target name
  #   PACKET - Packet name
  #   ITEM - Item Name
  #   VALUETYPE - RAW, CONVERTED, FORMATTED
  #   REDUCEDTYPE - MIN, MAX, AVG, STDDEV (only for reduced modes)
  # packets: [ MODE__CMDORTLM__TARGET__PACKET__VALUETYPE ]
  #   MODE - RAW, DECOM, REDUCED_MINUTE, REDUCED_HOUR, or REDUCED_DAY
  #   CMDORTLM - CMD or TLM
  #   TARGET - Target name
  #   PACKET - Packet name
  #   VALUETYPE - RAW, CONVERTED, FORMATTED, or PURE (pure means all types as stored in log)
  #   Use ALL in place of TARGET or PACKET to subscribe to all targets/packets
  #
  def add(data)
    # OpenC3::Logger.debug "start:#{Time.at(data["start_time"].to_i/1_000_000_000.0).formatted}" if data["start_time"]
    # OpenC3::Logger.debug "end:#{Time.at(data["end_time"].to_i/1_000_000_000.0).formatted}" if data["end_time"]
    @mutex.synchronize do
      # Preprocess request fields
      start_time = nil
      start_time = data["start_time"].to_i if data["start_time"]
      end_time = nil
      end_time = data["end_time"].to_i if data["end_time"]
      scope = data["scope"]
      token = data["token"]
      time_type = StreamingObject.parse_time_type(data["time_type"])
      sampling = parse_sampling(data, time_type)
      # Clients opt in to out-of-band notices (a Hash rather than the usual
      # Array of results) so older clients never see a message they can't parse
      @notices = true if data["notices"]
      # Same opt in for the extra time fields so older clients see results unchanged
      @include_times = true if data["include_times"]

      # Expand ALL wildcards in packets before building the collection
      expand_all_packets(data, scope: scope)
      # Expand glob patterns in item keys before building the collection
      expand_item_globs(data, scope: scope)

      # Build the collection of streaming objects for this request
      collection = StreamingObjectCollection.new
      if data["items"]
        build_item_collection(collection, data, start_time: start_time, end_time: end_time, scope: scope, token: token, time_type: time_type)
      end
      if data["packets"]
        data["packets"].each do |key|
          begin
            collection.add(StreamingObject.new(key, start_time, end_time, scope: scope, token: token, time_type: time_type))
          rescue OpenC3::AuthError, OpenC3::ForbiddenError
            OpenC3::Logger.info("Skipping unauthorized packet: #{key}")
          end
        end
      end

      if start_time
        # Create a thread that will first try to stream from log files for each topic (packet)
        thread = LoggedStreamingThread.new(self, collection, scope: scope, token: token, **sampling)
        thread.start
        @logged_threads << thread
      elsif end_time.nil? or end_time > Time.now.to_nsec_from_epoch
        # Create a single realtime streaming thread to use the entire collection
        if @realtime_thread.nil? or not @realtime_thread.alive?
          OpenC3::Logger.debug("Creating new realtime thread")
          @realtime_thread = RealtimeStreamingThread.new(self, collection, scope: @scope)
          @realtime_thread.start
        else
          OpenC3::Logger.debug("Adding to existing realtime thread")
          @realtime_thread.add(collection)
        end
      end
    end
    OpenC3::Logger.debug("Added to stream: #{data.except("token")}")
  end

  # Request to remove data from the stream
  #
  # data format:
  # scope: scope name
  # token: authorization token
  # time_type: PACKET or RECEIVED - Only remove subscriptions added with this time_type.
  #   If not present remove the subscriptions for every time_type.
  # items: [ MODE__CMDORTLM__TARGET__PACKET__ITEM__VALUETYPE__REDUCEDTYPE ]
  #   MODE - RAW, DECOM, REDUCED_MINUTE, REDUCED_HOUR, or REDUCED_DAY
  #   CMDORTLM - CMD or TLM
  #   TARGET - Target name
  #   PACKET - Packet name
  #   ITEM - Item Name
  #   VALUETYPE - RAW, CONVERTED, FORMATTED
  #   REDUCEDTYPE - MIN, MAX, AVG, STDDEV (only for reduced modes)
  # packets: [ MODE__CMDORTLM__TARGET__PACKET__VALUETYPE ]
  #   MODE - RAW, DECOM, REDUCED_MINUTE, REDUCED_HOUR, or REDUCED_DAY
  #   CMDORTLM - CMD or TLM
  #   TARGET - Target name
  #   PACKET - Packet name
  #   VALUETYPE - RAW, CONVERTED, FORMATTED, or PURE (pure means all types as stored in log)
  #
  def remove(data)
    scope = data["scope"]
    token = data["token"]

    # Expand ALL wildcards in packets before building the collection
    expand_all_packets(data, scope: scope)
    # Expand glob patterns in item keys before building the collection
    expand_item_globs(data, scope: scope)

    time_types = data["time_type"] ? [StreamingObject.parse_time_type(data["time_type"])] : StreamingObject::TIME_TYPES

    # Build the collection of streaming objects for this request
    collection = StreamingObjectCollection.new
    time_types.each do |time_type|
      if data["items"]
        build_item_collection(collection, data, scope: scope, token: token, time_type: time_type)
      end
      if data["packets"]
        data["packets"].each do |key|
          begin
            collection.add(StreamingObject.new(key, nil, nil, scope: scope, token: token, time_type: time_type))
          rescue OpenC3::AuthError, OpenC3::ForbiddenError
            OpenC3::Logger.info("Skipping unauthorized packet: #{key}")
          end
        end
      end
    end

    @mutex.synchronize do
      @realtime_thread.remove(collection) if @realtime_thread
      @logged_threads.each do |thread|
        thread.remove(collection)
      end
    end
    OpenC3::Logger.debug("Removed from stream: #{data.except("token")}")
  end

  # Stream closed
  # Need to shutdown all threads
  def kill
    threads = []
    @mutex.synchronize do
      if @realtime_thread
        @realtime_thread.stop
        threads << @realtime_thread
      end
      @logged_threads.each do |thread|
        thread.stop
        threads << thread
      end
      @realtime_thread = nil
      @logged_threads = []
    end
    # Allow the threads a chance to stop before returning (1.1s total across all threads)
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + KILL_TIMEOUT_SECONDS
    threads.each do |thread|
      remaining = deadline - Process.clock_gettime(Process::CLOCK_MONOTONIC)
      unless thread.join(remaining)
        OpenC3::Logger.warn "#{thread.class.name} did not stop within #{KILL_TIMEOUT_SECONDS}s of kill"
      end
    end
  end

  def complete_thread(thread)
    @mutex.synchronize do
      if thread == @realtime_thread
        @realtime_thread = nil
      end
      @logged_threads.delete(thread)
      if @logged_threads.length == 0 and not @realtime_thread
        OpenC3::Logger.debug "Sending stream complete marker"
        transmit_results([], force: true)
      end
    end
  end

  def transmit_results(results, force: false)
    if results.length > 0 or force
      ActionCable.server.broadcast(@subscription_key, results.as_json())
    end
  end

  # Send an out-of-band notice (e.g. that data was skipped) to clients that opted in
  def transmit_notice(notice, message, **extra)
    return unless @notices
    # Notices are a Hash while normal results are an Array, which is how clients
    # tell them apart. Extra keys are stringified to match the JSON the client sees.
    ActionCable.server.broadcast(@subscription_key, { "__type" => "NOTICE", "notice" => notice, "message" => message }.merge(extra.transform_keys(&:to_s)))
  end

  # Returns if the calling thread should be canceled or not
  def handoff_to_realtime(collection)
    @mutex.synchronize do
      if @realtime_thread and @realtime_thread.alive?
        @realtime_thread.handoff(collection)
        if collection.empty?
          return true
        else
          return false
        end
      else
        @realtime_thread = RealtimeStreamingThread.new(self, collection, scope: @scope)
        @realtime_thread.start
        return true
      end
    end
  end

  private

  # Returns the sampling arguments for LoggedStreamingThread
  def parse_sampling(data, time_type)
    unless data["sample_interval"]
      raise ArgumentError, "sample_type requires a sample_interval" if data["sample_type"]

      return {}
    end
    interval = Float(data["sample_interval"])
    raise ArgumentError, "sample_interval must be at least #{MIN_SAMPLE_INTERVAL} seconds" unless interval >= MIN_SAMPLE_INTERVAL and interval.finite?

    sample_type = (data["sample_type"] || :RANGE).to_s.upcase.to_sym
    raise ArgumentError, "Unknown sample_type: #{data["sample_type"]}. Must be one of #{SAMPLE_TYPES.join(', ')}" unless SAMPLE_TYPES.include?(sample_type)
    raise ArgumentError, "sample_interval is not supported with time_type RECEIVED" if time_type == :RECEIVED

    { sample_interval: (interval * 1000).round, sample_type: sample_type }
  end

  # Fetch all packet names for a target, returning nil if the target/type doesn't exist.
  # Only the names are needed for expansion and parsing every packet definition is
  # very expensive for targets with thousands of packets.
  def fetch_target_packet_names(target_name, type:, scope:)
    OpenC3::TargetModel.packet_names(target_name, type: type, scope: scope)
  rescue RuntimeError
    nil
  end

  # Fetch a single packet definition, returning nil if it doesn't exist.
  def fetch_packet_definition(target_name, packet_name, type:, scope:)
    OpenC3::TargetModel.packet(target_name, packet_name, type: type, scope: scope)
  rescue RuntimeError
    nil
  end

  # Escape array-index brackets (e.g. [0], [12]) in a glob pattern so that
  # File.fnmatch treats them as literal characters rather than character classes.
  # Brackets containing non-digit content (e.g. [1-3], [A-C]) are left alone
  # so they are still interpreted as glob character classes.
  def escape_array_brackets(pattern)
    pattern.gsub(/\[(\d+)\]/) { "\\[#{$1}\\]" }
  end

  # Build a packet key string for COSMOS_ALL expansion.
  def build_packet_key(parsed, target_name: parsed.target_name, packet_name:, value_type: nil)
    key = "#{parsed.stream_mode}__#{parsed.cmd_or_tlm}__#{target_name}__#{packet_name}"
    key += "__#{value_type}" if value_type
    key
  end
end
