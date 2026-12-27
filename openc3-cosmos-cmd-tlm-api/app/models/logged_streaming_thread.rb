# encoding: utf-8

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

require 'objspace'
require_relative 'streaming_thread'
require_relative 'streaming_object_file_reader'
OpenC3.require_file 'openc3/api/api'
OpenC3.require_file 'openc3/utilities/bucket_file_cache'
OpenC3.require_file 'openc3/utilities/questdb_client'

module OpenC3
  class LocalApi
    include Api
  end
end

class LoggedStreamingThread < StreamingThread
  ALLOWABLE_START_TIME_OFFSET_NSEC = 60 * Time::NSEC_PER_SECOND

  # Item rows are read in larger pages than they are sent in, because each TSDB query
  # takes about 10 ms however few rows it returns (see the worker settings in
  # openc3-tsdb/Dockerfile). The bytes are shared by all tables of a request and keep
  # wide rows and large values from using too much memory.
  TSDB_MAX_PAGE_ROWS = 10_000
  TSDB_MAX_PAGE_BYTES = 20_000_000
  # Rough size of one value of a TSDB result
  TSDB_VALUE_BYTES = 40

  # sample_interval is the width in milliseconds of the slices the stored items are sampled
  # in (nil to read every row), and sample_type is what to send of each: :RANGE or :LAST
  def initialize(streaming_api, collection, max_batch_size = 600, scope:, token:, sample_interval: nil, sample_type: :RANGE)
    super(streaming_api, collection, max_batch_size, scope: scope)
    @sample_interval = sample_interval
    @sample_type = sample_type
    @thread_mode = :SETUP
    @token = token
    @local_api = OpenC3::LocalApi.new
    @last_tsdb_times = {} # topic => last nanosecond timestamp read from TSDB
    # All objects in one request share a time_type (:PACKET or :RECEIVED) which
    # selects the timestamp used to filter, order, and report (__time) the data
    first_object = collection.objects[0]
    @time_type = first_object ? first_object.time_type : :PACKET
  end

  def thread_body
    objects = @collection.objects
    # Cancel if we don't have any objects ... this can happen as things are processed
    # or if someone calls remove() from the StreamingApi
    @cancel_thread = true unless objects and objects.length > 0
    return if @cancel_thread

    if @thread_mode == :SETUP
      setup_thread_body(objects)
    elsif @thread_mode == :STREAM
      redis_thread_body()
      @cancel_thread = attempt_handoff_to_realtime()
    else # @thread_mode == :TSDB
      tsdb_thread_body(objects)
    end
  end

  # QuestDBClient keeps one connection per thread (per db_shard). Close this
  # thread's connections when it exits, otherwise every historical request
  # leaves a QuestDB connection open until GC collects the dead thread.
  def release_resources
    OpenC3::QuestDBClient.disconnect
  end

  def setup_thread_body(objects)
    first_object = objects[0]

    # The goal of this mode is to determine if we are starting with files or from
    # realtime

    # start_time can be at most 1 minute in the future to prevent
    # spinning up threads that just block forever
    if (first_object.start_time - ALLOWABLE_START_TIME_OFFSET_NSEC) > Time.now.to_nsec_from_epoch
      OpenC3::Logger.debug "Finishing stream start_time too far in future"
      finish(objects)
      @cancel_thread = true
      return
    end

    # Messages in Redis have to be decoded one by one, so sampling in the TSDB is faster
    # however short the range is
    if @sample_interval
      @thread_mode = :TSDB
      return
    end

    # Check the topic to figure out what we have in Redis
    oldest_msg_id, oldest_msg_hash = get_oldest_realtime_message(first_object.topic, first_object.db_shard)

    if oldest_msg_id
      # We have data in Redis
      # Determine oldest timestamp in stream to determine if we need to go to file
      oldest_time = message_time(oldest_msg_hash, @time_type)

      # OpenC3::Logger.debug "first start time:#{first_object.start_time} oldest:#{oldest_time}"
      if first_object.start_time < oldest_time
        # Stream from database
        @thread_mode = :TSDB
      else
        if first_object.end_time and first_object.end_time < oldest_time
          # Bad times - just end
          OpenC3::Logger.debug "Finishing stream - start_time after end_time"
          finish(objects)
          @cancel_thread = true
          return
        else
          # Stream from Redis
          # Guesstimate start offset in stream based on first packet time and redis time
          redis_time = oldest_msg_id.split('-')[0].to_i * 1_000_000
          delta = redis_time - oldest_time
          # The delay between a message's time and its stream write varies, so a single
          # delta can land after messages at or after start_time. Start earlier by the
          # overlap buffer; before_start_time? skips anything before start_time.
          offset_ms = (first_object.start_time - TSDB_STREAM_OVERLAP_NSEC + delta) / 1_000_000
          offset = (offset_ms > 0 ? offset_ms.to_s : '0') + '-0'
          # OpenC3::Logger.debug "stream from Redis offset:#{offset} redis_time:#{redis_time} delta:#{delta}"
          objects.each {|object| object.offset = offset}
          @thread_mode = :STREAM
        end
      end
    else
      # Might still have data in the database
      @thread_mode = :TSDB
    end
  end

  def tsdb_thread_body(objects)
    topics, offsets, item_objects_by_topic, packet_objects_by_topic = @collection.topics_offsets_and_objects
    @tsdb_table_names = {} # Refresh the known tables once per pass
    done = false

    unless item_objects_by_topic.empty?
      # Separate reduced mode objects from regular objects
      reduced_objects_by_topic = {}
      regular_objects_by_topic = {}

      item_objects_by_topic.each do |topic, objs|
        objs.each do |obj|
          if [:REDUCED_MINUTE, :REDUCED_HOUR, :REDUCED_DAY].include?(obj.stream_mode)
            reduced_objects_by_topic[topic] ||= []
            reduced_objects_by_topic[topic] << obj
          else
            regular_objects_by_topic[topic] ||= []
            regular_objects_by_topic[topic] << obj
          end
        end
      end

      # Stream regular items
      unless regular_objects_by_topic.empty?
        begin
          done = stream_items(regular_objects_by_topic, topics, offsets)
        rescue OpenC3::QuestDBClient::QuestDBError => e
          raise unless @sample_interval

          # Setup would have used Redis for a short range, which doesn't need the TSDB
          OpenC3::Logger.error("Can't sample items in the TSDB, continuing with realtime data: #{e.message}")
        end
      end

      # Stream reduced items using SAMPLE BY
      unless reduced_objects_by_topic.empty?
        done = stream_reduced_items(reduced_objects_by_topic)
      end
    end
    unless packet_objects_by_topic.empty?
      done = stream_packets(packet_objects_by_topic, topics, offsets)
    end

    if done # We reached the end time
      OpenC3::Logger.debug "Finishing LoggedStreamingThread for #{@collection.length} objects - Reached End Time"
      finish(@collection.objects)
      return
    end

    # Bridge TSDB offsets to Valkey stream offsets before switching modes
    bridge_tsdb_to_stream()

    # Switch to Redis
    @thread_mode = :STREAM
  end

  # Overlap buffer when estimating a Valkey stream offset from a time (setup and
  # the TSDB to Valkey bridge). The offset interpolation is approximate, so we start
  # reading 2 seconds earlier to guarantee overlap. skip_message? and before_start_time?
  # filter the extra messages.
  TSDB_STREAM_OVERLAP_NSEC = 2 * 1_000_000_000

  def bridge_tsdb_to_stream
    # Calculate Valkey stream offset per topic
    offset_by_topic = {}
    # Build topic-to-db_shard map from objects
    topic_db_shard_map = {}
    # A topic without rows in the TSDB continues from the start time
    last_times = {}
    @collection.objects.each do |obj|
      topic_db_shard_map[obj.topic] = obj.db_shard
      last_times[obj.topic] = @last_tsdb_times[obj.topic] || obj.start_time
    end

    last_times.each do |topic, last_time|
      topic_db_shard = topic_db_shard_map[topic] || 0
      oldest_msg_id, oldest_msg_hash = get_oldest_realtime_message(topic, topic_db_shard)
      if oldest_msg_id
        oldest_time = message_time(oldest_msg_hash, @time_type)
        # Use the same interpolation formula as setup_thread_body
        redis_time = oldest_msg_id.split('-')[0].to_i * 1_000_000
        delta = redis_time - oldest_time
        # Subtract overlap buffer to ensure no gaps from interpolation imprecision
        offset_ms = (last_time - TSDB_STREAM_OVERLAP_NSEC + delta) / 1_000_000
        offset = (offset_ms > 0 ? offset_ms.to_s : '0') + '-0'
        offset_by_topic[topic] = offset
        OpenC3::Logger.debug "TSDB->STREAM bridge: topic=#{topic} last_tsdb_time=#{last_time} offset=#{offset}"
      else
        OpenC3::Logger.debug "TSDB->STREAM bridge: topic=#{topic} no Valkey messages, using 0-0"
      end
    end

    # Apply per-topic offsets to objects
    @collection.objects.each do |obj|
      offset = offset_by_topic[obj.topic]
      obj.offset = offset if offset
    end
  end

  # Number of messages read at a time while looking past stored messages
  OLDEST_REALTIME_SCAN_COUNT = 100
  # Most messages read while looking past stored messages. A topic can hold only
  # stored messages (e.g. a FileInterface feed), and reading all of it on every
  # historical request is slow.
  OLDEST_REALTIME_SCAN_MAX = 2000

  # Returns the oldest [msg_id, msg_hash] in the topic that isn't stored, or nil.
  # Stored messages (e.g. telemetry played back from a recorder) share the topic
  # with realtime ones, but their packet and received times can be anything and
  # redis_thread_body skips them. Using one as the oldest message would make a
  # start time after it stream from Redis instead of the TSDB and return nothing.
  # Returns nil if no realtime message is found within OLDEST_REALTIME_SCAN_MAX
  # messages. Callers treat nil as no realtime data: setup reads from the TSDB
  # and the bridge keeps the current offset.
  def get_oldest_realtime_message(topic, db_shard)
    msg_id, msg_hash = OpenC3::Topic.get_oldest_message(topic, db_shard: db_shard)
    return nil unless msg_id
    return [msg_id, msg_hash] unless OpenC3::ConfigParser.handle_true_false(msg_hash['stored'])

    store = OpenC3::EphemeralStore.instance(db_shard: db_shard)
    scanned = 1
    while scanned < OLDEST_REALTIME_SCAN_MAX
      # A '(' start is exclusive so this reads the messages after msg_id
      count = [OLDEST_REALTIME_SCAN_COUNT, OLDEST_REALTIME_SCAN_MAX - scanned].min
      messages = store.xrange(topic, "(#{msg_id}", '+', count: count)
      return nil if messages.nil? or messages.empty?

      messages.each do |id, hash|
        return [id, hash] unless OpenC3::ConfigParser.handle_true_false(hash['stored'])
      end
      scanned += messages.length
      msg_id = messages[-1][0]
    end
    nil
  end

  # Override parent to also filter overlap during TSDB→STREAM transition
  def skip_message?(topic, msg_hash)
    return true if super

    # Check per-topic overlap filter
    last_time = @last_tsdb_times[topic]
    if last_time
      # Skip messages already delivered from TSDB
      return true if message_time(msg_hash, @time_type) <= last_time
      # Past the overlap for this topic - clear its filter
      @last_tsdb_times.delete(topic)
    end
    false
  end

  def stream_items(objects_by_topic, topics, offsets)
    items = []
    # Cache packet definitions to avoid repeated lookups
    packet_cache = {}

    start_time, end_time = compute_time_range(objects_by_topic)

    item_cmd_or_tlm = [] # Track CMD/TLM per item for type-aware lookups
    array_indices = {} # maps global item index to integer array index for items like ARY[0]
    objects_by_topic.each do |topic, objects|
      break if @cancel_thread
      objects.each do |object|
        # Strip array index so get_tlm_available and find_item_def see the base item name (e.g. ARY not ARY[0])
        base_name, arr_idx = parse_array_index(object.item_name)
        items << "#{object.target_name}__#{object.packet_name}__#{base_name}__#{object.value_type}"
        array_indices[items.length - 1] = arr_idx if arr_idx
        item_cmd_or_tlm << object.cmd_or_tlm.to_s
      end
    end

    # Figure out what is actually available - handle CMD and TLM separately
    available = Array.new(items.length)

    # Resolve TLM items using get_tlm_available
    tlm_indices = items.each_index.select { |i| item_cmd_or_tlm[i] == 'TLM' }
    unless tlm_indices.empty?
      tlm_results = @local_api.get_tlm_available(tlm_indices.map { |i| items[i] }, scope: @scope, token: @token)
      tlm_indices.each_with_index do |orig_idx, result_idx|
        available[orig_idx] = tlm_results[result_idx]
      end
    end

    # Resolve CMD items manually (no get_cmd_available API exists)
    items.each_with_index do |item_str, idx|
      next unless item_cmd_or_tlm[idx] == 'CMD'
      target_name, packet_name, item_name, value_type = item_str.split('__')
      begin
        item_def = OpenC3::TargetModel.packet_item(target_name, packet_name, item_name, type: :CMD, scope: @scope)
        if item_def['array_size']
          value_type = 'RAW'
        end
        resolved = case value_type
          when 'FORMATTED', 'WITH_UNITS'
            if item_def['format_string'] or item_def['units']
              'FORMATTED'
            elsif item_def['states'] || (item_def['read_conversion'] && item_def['data_type'] != 'DERIVED')
              'CONVERTED'
            else
              'RAW'
            end
          when 'CONVERTED'
            if item_def['states'] || (item_def['read_conversion'] && item_def['data_type'] != 'DERIVED')
              'CONVERTED'
            else
              'RAW'
            end
          else
            'RAW'
          end
        available[idx] = [target_name, packet_name, item_name, resolved].join('__')
      rescue RuntimeError
        available[idx] = nil
      end
    end

    # Build per-table metadata: each table gets its own column names, item keys,
    # item types, and timestamp tracking. Tables are queried independently and
    # merged by timestamp using a k-way merge.
    per_table = {} # table_name => { cmd_or_tlm:, names:, item_keys:, ... }

    item_index = 0
    objects_by_topic.each do |topic, objects|
      break if @cancel_thread

      objects.each do |object|
        break if @cancel_thread
        table_name = OpenC3::QuestDBClient.sanitize_table_name(object.target_name, object.packet_name, object.cmd_or_tlm, scope: @scope)

        per_table[table_name] ||= {
          cmd_or_tlm: object.cmd_or_tlm,
          names: [],
          item_keys: [],
          item_types: [],
          stored_timestamp_item_keys: {},
          calculated_positions: {},  # local_index => { source:, format: }
          timestamp_source_columns: {},
          array_indices: {},  # item_key => integer index for array element extraction
          samples: {}, # item_key => [column name, column type] of the items to sample
          topics: Set.new,
          db_shard: OpenC3::QuestDBClient.db_shard_for_target(object.target_name, scope: @scope)
        }
        meta = per_table[table_name]
        meta[:topics] << topic

        item = available[item_index]
        if item.nil?
          item_index += 1
          next # API probably requested something that doesn't exist, so we'll ignore it and return nothing for it
        end
        tgt, pkt, orig_item_name, value_type = item.split('__')

        # Check if this is a stored timestamp item (PACKET_TIMESECONDS or RECEIVED_TIMESECONDS)
        # These are stored as timestamp_ns columns and need conversion to float seconds on read
        if OpenC3::QuestDBClient::STORED_TIMESTAMP_ITEMS.include?(orig_item_name)
          meta[:names] << "\"#{orig_item_name}\""
          meta[:item_types] << { 'data_type' => 'TIMESTAMP', 'array_size' => nil }
          meta[:stored_timestamp_item_keys][object.item_key] = { column: orig_item_name }
          meta[:item_keys] << object.item_key
          meta[:timestamp_source_columns][orig_item_name] ||= nil
          item_index += 1
          next
        end

        # Check if this is a calculated timestamp item (PACKET_TIMEFORMATTED or RECEIVED_TIMEFORMATTED)
        # These get a positional slot (NULL in SQL) and are computed in-place during result processing
        if OpenC3::QuestDBClient::TIMESTAMP_ITEMS.key?(orig_item_name)
          calc_info = OpenC3::QuestDBClient::TIMESTAMP_ITEMS[orig_item_name]
          local_idx = meta[:names].length
          meta[:names] << nil  # placeholder - not a SQL column
          meta[:item_keys] << object.item_key
          meta[:item_types] << { 'data_type' => 'CALCULATED_TIMESTAMP', 'array_size' => nil }
          meta[:calculated_positions][local_idx] = { source: calc_info[:source], format: calc_info[:format] }
          meta[:timestamp_source_columns][calc_info[:source]] ||= nil
          item_index += 1
          next
        end

        safe_item_name = OpenC3::QuestDBClient.sanitize_column_name(orig_item_name)
        column = "#{safe_item_name}#{OpenC3::QuestDBClient.column_suffix_for_value_type(value_type)}"
        if @sample_interval
          column_type = tsdb_column_type(table_name, column, meta)
          if OpenC3::QuestDBClient.numeric_column_type?(column_type)
            meta[:samples][object.item_key] = [column, column_type]
            item_index += 1
            next
          end
        end

        meta[:item_keys] << object.item_key
        # Record array index so apply_array_indices can extract the element after decode
        meta[:array_indices][object.item_key] = array_indices[item_index] if array_indices[item_index]

        # Look up item type info from packet definition
        pkt_type = (item_cmd_or_tlm[item_index] == 'CMD') ? :CMD : :TLM
        cache_key = [tgt, pkt, pkt_type]
        unless packet_cache.key?(cache_key)
          packet_cache[cache_key] = OpenC3::QuestDBClient.fetch_packet_def(tgt, pkt, type: pkt_type, scope: @scope)
        end

        packet_def = packet_cache[cache_key]
        item_def = OpenC3::QuestDBClient.find_item_def(packet_def, orig_item_name)

        meta[:names] << "\"#{column}\""
        meta[:item_types] << OpenC3::QuestDBClient.resolve_item_type(item_def, value_type)
        item_index += 1
      end
    end

    # Filter to tables that exist and have data in the queried range
    per_table.select! { |table_name, meta| tsdb_table_exists?(table_name, meta[:db_shard]) }
    stream_sampled_items(per_table, start_time, end_time) if @sample_interval
    if @time_type == :RECEIVED
      # The packet time bounds lookup also finds the tables without data
      per_table.select! do |table_name, meta|
        meta[:packet_bounds] = received_packet_bounds(table_name, start_time, end_time, meta[:db_shard])
      end
    elsif per_table.size > 1
      per_table.select! do |table_name, meta|
        db_shard = meta[:db_shard]
        OpenC3::QuestDBClient.table_has_data?(table_name, start_time, end_time, db_shard: db_shard, time_type: @time_type)
      end
    end

    # Build per-table queries independently.
    # Each table gets its own simple SELECT with only its columns.
    # Results are merged by timestamp using a k-way merge.
    cursors = []

    per_table.each do |table_name, meta|
      needs_received_ts = meta[:timestamp_source_columns].any? { |k, _| k.include?('RECEIVED_TIMESECONDS') }

      query_names = meta[:names].compact.dup  # compact removes nil (calculated) placeholders

      # Pre-compute mapping from SQL column index to local meta index.
      # Calculated positions (names[i] == nil) have no SQL column.
      sql_to_local = []
      meta[:names].each_with_index do |name, i|
        sql_to_local << i unless name.nil?
      end

      query = OpenC3::QuestDBClient.build_item_columns_query(table_name, query_names, start_time, meta[:end_time] || end_time, include_received_ts: needs_received_ts, time_type: @time_type, include_times: @streaming_api.include_times, packet_bounds: meta[:packet_bounds])
      OpenC3::Logger.debug("QuestDB per-table query: #{query}")

      cursors << {
        query: query,
        meta: meta,
        sql_to_local: sql_to_local,
        result: nil,      # current PG::Result page
        row_index: 0,      # position within current page
        row: nil,          # current row
        time: nil,         # timestamp of the current row
        offset: 0,         # LIMIT offset for next fetch
        page_size: @max_batch_size, # rows in the next fetch
        last_page: false,
        exhausted: false,
        table_name: table_name,
        db_shard: meta[:db_shard]
      }
    end

    if cursors.empty?
      return past_end_time?(end_time) ? true : false
    end

    cursors.each { |c| c[:max_page_bytes] = TSDB_MAX_PAGE_BYTES / cursors.length }

    # Initialize: fetch first page for each cursor
    cursors.each { |c| tsdb_advance_cursor(c) }

    # K-way merge loop: always pick the cursor with the lowest timestamp
    results = []
    loop do
      break if @cancel_thread

      # Find cursor with lowest timestamp (linear scan — table count is small)
      min_cursor = nil
      min_time = nil
      cursors.each do |c|
        next if c[:exhausted]
        row_time = c[:time]
        if row_time && (min_time.nil? || row_time < min_time)
          min_time = row_time
          min_cursor = c
        end
      end

      break unless min_cursor # All cursors exhausted

      # Process this row
      entry = decode_cursor_row(min_cursor)
      if entry
        # For array-indexed items (e.g. ARY[0]), replace the full array with the requested element
        apply_array_indices(entry, min_cursor[:meta])
        # Only this table's topics: the others can still be missing rows before this time,
        # which would then be skipped in Valkey as already delivered
        min_cursor[:meta][:topics].each { |t| track_tsdb_time(t, entry['__time']) }
        results << entry
      end

      # Advance cursor
      min_cursor[:row_index] += 1
      if min_cursor[:result].nil? || min_cursor[:row_index] >= min_cursor[:result].ntuples
        tsdb_advance_cursor(min_cursor)
      else
        tsdb_read_row(min_cursor)
      end

      # Transmit batch when full
      if results.length >= @max_batch_size
        @streaming_api.transmit_results(results)
        results = []
      end
    end

    # Transmit remaining results
    @streaming_api.transmit_results(results) unless results.empty?
    past_end_time?(end_time) ? true : false
  end

  # The type of a table's column, or nil if there's no such column
  def tsdb_column_type(table_name, column, meta)
    return nil unless tsdb_table_exists?(table_name, meta[:db_shard])

    meta[:columns] ||= OpenC3::QuestDBClient.table_columns(table_name, db_shard: meta[:db_shard]) || {}
    meta[:columns][column]
  end

  # Sends the items to sample and leaves only the others in per_table
  def stream_sampled_items(per_table, start_time, end_time)
    per_table.select { |_table_name, meta| meta[:samples].any? }.each do |table_name, meta|
      break if @cancel_thread

      newest_time = stream_samples(table_name, meta, start_time, end_time)
      if newest_time and meta[:item_keys].any?
        # A topic continues in Valkey from one time for all its items, so don't read rows
        # which arrived after sampling
        meta[:end_time] = newest_time + 1
      else
        per_table.delete(table_name)
      end
    end
  end

  # Sends the items to sample of one table. Returns the time of the newest row, or nil if
  # there are no rows in the time range.
  def stream_samples(table_name, meta, start_time, end_time)
    item_keys = meta[:samples].keys
    query = OpenC3::QuestDBClient.build_sampled_query(table_name, meta[:samples].values, start_time, end_time, @sample_interval, sample_type: @sample_type)
    # Every page samples the whole range again, so read all of it in one page if possible
    values = 3 + (item_keys.length * (@sample_type == :RANGE ? 5 : 1))
    cursor = {
      query: query,
      offset: 0,
      page_size: (TSDB_MAX_PAGE_BYTES / (values * TSDB_VALUE_BYTES)).clamp(@max_batch_size, TSDB_MAX_PAGE_ROWS),
      max_page_bytes: TSDB_MAX_PAGE_BYTES,
      last_page: false,
      db_shard: meta[:db_shard]
    }
    results = []
    previous = nil
    until @cancel_thread or cursor[:last_page]
      page = tsdb_fetch_page(cursor)
      break unless page

      page.each do |row|
        results.concat(OpenC3::QuestDBClient.decode_sampled_row(previous, item_keys, sample_type: @sample_type)) if previous
        previous = row
        @streaming_api.transmit_results(results.shift(@max_batch_size)) if results.length >= @max_batch_size
      end
    end
    return nil unless previous

    results.concat(OpenC3::QuestDBClient.decode_sampled_row(previous, item_keys, sample_type: @sample_type, newest: true))
    results.each_slice(@max_batch_size) { |batch| @streaming_api.transmit_results(batch) }
    newest_time = previous['last_time'].to_i
    meta[:topics].each { |topic| track_tsdb_time(topic, newest_time) }
    newest_time
  end

  # Reads the current row of a cursor and the timestamp the rows are ordered by
  # (PACKET_TIMESECONDS or the received time). Kept in the cursor because PG::Result
  # builds a new Hash each time a row is read.
  def tsdb_read_row(cursor)
    cursor[:row] = cursor[:result][cursor[:row_index]]
    time_column = (@time_type == :RECEIVED) ? '__rx_time_ns' : 'PACKET_TIMESECONDS'
    # Row may be a Hash (real PG::Result) or array of [col, val] pairs (mock).
    # Iterate to find the time column reliably in both cases.
    time = cursor[:row]&.find { |tuple| tuple[0] == time_column }
    cursor[:time] = time ? time[1].to_i : nil
  end

  # Fetches the next page for a cursor, or marks it as exhausted
  def tsdb_advance_cursor(cursor)
    return if cursor[:exhausted]
    result = tsdb_fetch_page(cursor) unless cursor[:last_page]
    if result.nil? || result.ntuples == 0
      cursor.merge!(result: nil, row: nil, time: nil, exhausted: true)
    else
      cursor[:result] = result
      cursor[:row_index] = 0
      tsdb_read_row(cursor)
    end
  end

  def tsdb_fetch_page(cursor)
    page_size = cursor[:page_size]
    query_offset = "#{cursor[:query]} LIMIT #{cursor[:offset]}, #{cursor[:offset] + page_size}"
    OpenC3::Logger.debug("QuestDB cursor fetch: #{query_offset}")
    result = OpenC3::QuestDBClient.query_with_retry(query_offset, label: "cursor fetch", db_shard: cursor[:db_shard])
    return nil if result.nil? || result.ntuples == 0

    cursor[:offset] += page_size
    # Rows stored since then would be missing from the start of another page. They come from
    # Valkey instead.
    cursor[:last_page] = result.ntuples < page_size
    cursor[:page_size] = next_page_size(cursor, result)
    result
  end

  # As many rows as fit in the cursor's bytes, going by the size of the rows just read
  def next_page_size(cursor, result)
    row_bytes = ObjectSpace.memsize_of(result) / result.ntuples
    (cursor[:max_page_bytes] / [row_bytes, 1].max).clamp(@max_batch_size, [TSDB_MAX_PAGE_ROWS, @max_batch_size].max)
  end

  # Decode the current row of a cursor using QuestDBClient
  def decode_cursor_row(cursor)
    return nil unless cursor[:row]

    OpenC3::QuestDBClient.decode_item_row(cursor[:row], cursor[:sql_to_local], cursor[:meta], time_type: @time_type, include_times: @streaming_api.include_times)
  end

  # Stream reduced (aggregated) items using QuestDB SAMPLE BY
  # This generates min, max, avg, stddev aggregations on-the-fly
  def stream_reduced_items(objects_by_topic)
    # Group objects by table and stream_mode for efficient querying
    objects_by_table_and_mode = {}
    start_time, end_time = compute_time_range(objects_by_topic)

    objects_by_topic.each do |topic, objects|
      break if @cancel_thread
      objects.each do |object|
        break if @cancel_thread
        table_name = OpenC3::QuestDBClient.sanitize_table_name(object.target_name, object.packet_name, object.cmd_or_tlm, scope: @scope)
        key = [table_name, object.stream_mode]
        objects_by_table_and_mode[key] ||= { objects: [], db_shard: OpenC3::QuestDBClient.db_shard_for_target(object.target_name, scope: @scope) }
        objects_by_table_and_mode[key][:objects] << object
      end
    end

    return end_time ? true : false if objects_by_table_and_mode.empty?

    # Skip tables that don't exist (yet). The TSDB microservice creates them at startup,
    # which can take a while for targets with thousands of packets; dynamically added
    # packets and tables dropped via Admin also have no table until the next write.
    # Querying a missing table raises QuestDBError and kills this thread.
    objects_by_table_and_mode.select! { |(table_name, _stream_mode), group_info| tsdb_table_exists?(table_name, group_info[:db_shard]) }
    return past_end_time?(end_time) ? true : false if objects_by_table_and_mode.empty?

    done = false

    objects_by_table_and_mode.each do |(table_name, stream_mode), group_info|
      break if @cancel_thread
      objects = group_info[:objects]
      db_shard = group_info[:db_shard]

      sample_interval = OpenC3::QuestDBClient.sample_interval_for(stream_mode)

      # Group objects by item to build efficient query
      # Each object has: target_name, packet_name, item_name, value_type, reduced_type
      items_to_query = {}
      reduced_array_indices = {} # object.item_key => integer array index for element extraction
      objects.each do |object|
        # Use base name (without array index) so column names and grouping match the DB schema
        base_name, arr_idx = parse_array_index(object.item_name)
        items_to_query[base_name] ||= { objects: [], value_types: Set.new }
        items_to_query[base_name][:objects] << object
        items_to_query[base_name][:value_types] << object.value_type
        reduced_array_indices[object.item_key] = arr_idx if arr_idx
      end

      # Build the SELECT clause with aggregations
      selects = [OpenC3::QuestDBClient.timestamp_select(@time_type)]
      column_mapping = {} # Maps result column name to [item_key, reduced_type, value_type]

      # CONVERTED requests need the table's column types so we can fall back to the raw
      # column when an item has no converted (__C) column (e.g. it only has a format string)
      # or a non-numeric one (e.g. a states column stored as VARCHAR).
      need_converted = items_to_query.any? { |_, info| info[:value_types].include?(:CONVERTED) }
      existing_columns = need_converted ? OpenC3::QuestDBClient.table_columns(table_name, db_shard: db_shard) : nil

      items_to_query.each do |item_name, info|
        safe_item_name = OpenC3::QuestDBClient.sanitize_column_name(item_name)

        info[:value_types].each do |value_type|
          next unless value_type == :RAW || value_type == :CONVERTED
          agg_selects, agg_mapping = OpenC3::QuestDBClient.build_aggregation_selects(safe_item_name, value_type, item_name: item_name, existing_columns: existing_columns)
          selects.concat(agg_selects)
          column_mapping.merge!(agg_mapping)
        end
      end

      packet_bounds = received_packet_bounds(table_name, start_time, end_time, db_shard)
      unless packet_bounds
        done = true if past_end_time?(end_time)
        next
      end
      query = OpenC3::QuestDBClient.build_reduced_query(table_name, selects, start_time, end_time, sample_interval, time_type: @time_type, packet_bounds: packet_bounds)

      OpenC3::QuestDBClient.paginate_query(query, @max_batch_size, label: "reduced query", db_shard: db_shard) do |result|
        break if @cancel_thread
        results = []
        result.each do |tuples|
          decoded = OpenC3::QuestDBClient.decode_reduced_row(tuples)
          entry = { "__type" => "ITEMS" }
          entry['__time'] = decoded['__time']

          decoded.each do |col_name, decoded_value|
            next if col_name == '__time'
            mapping = column_mapping[col_name]
            next unless mapping

            item_name, reduced_type, value_type = mapping

            objects.each do |object|
              # Match using base name since column_mapping keys are base names (no array index)
              obj_base_name = parse_array_index(object.item_name)[0]
              if obj_base_name == item_name &&
                 object.reduced_type == reduced_type &&
                 object.value_type == value_type
                value = decoded_value
                # Extract specific array element if this is an array-indexed item (e.g. ARY[0])
                arr_idx = reduced_array_indices[object.item_key]
                if arr_idx && value.is_a?(Array)
                  value = (arr_idx < value.length) ? value[arr_idx] : nil
                end
                entry[object.item_key] = value
              end
            end
          end

          if entry.keys.length > 2 # Has more than __type and __time
            objects.each { |obj| track_tsdb_time(obj.topic, entry['__time']) }
            results << entry
          end
        end
        @streaming_api.transmit_results(results) unless results.empty?
      end

      done = true if past_end_time?(end_time)
    end

    done
  end

  def stream_packets(objects_by_topic, topics, offsets)
    # Separate RAW packets (stream from files) from DECOM packets (stream from TSDB)
    # and reduced packets (aggregated from TSDB)
    raw_objects_by_topic = {}
    decom_objects_by_topic = {}
    reduced_objects_by_topic = {}

    objects_by_topic.each do |topic, objects|
      objects.each do |object|
        if object.stream_mode == :RAW
          raw_objects_by_topic[topic] ||= []
          raw_objects_by_topic[topic] << object
        elsif [:REDUCED_MINUTE, :REDUCED_HOUR, :REDUCED_DAY].include?(object.stream_mode)
          reduced_objects_by_topic[topic] ||= []
          reduced_objects_by_topic[topic] << object
        else
          decom_objects_by_topic[topic] ||= []
          decom_objects_by_topic[topic] << object
        end
      end
    end

    done = false

    # Stream RAW packets from files
    unless raw_objects_by_topic.empty?
      done = stream_raw_packets_from_files(raw_objects_by_topic)
    end

    # Stream DECOM packets from TSDB
    unless decom_objects_by_topic.empty?
      done = stream_decom_packets_from_tsdb(decom_objects_by_topic)
    end

    # Stream reduced packets from TSDB using SAMPLE BY
    unless reduced_objects_by_topic.empty?
      done = stream_reduced_packets_from_tsdb(reduced_objects_by_topic)
    end

    done
  end

  def stream_raw_packets_from_files(objects_by_topic)
    results = []

    # This will read out packets until nothing is left
    file_reader = StreamingObjectFileReader.new(@collection, scope: @scope)
    done = file_reader.each do |packet, topic|
      break if @cancel_thread

      # Get the packet objects that need this topic
      objects = objects_by_topic[topic]

      if objects
        # Track the latest timestamp per topic for TSDB→STREAM bridge
        track_tsdb_time(topic, packet.packet_time.to_nsec_from_epoch)

        objects.each do |object|
          break if @cancel_thread
          result_entry = handle_packet(packet, [object])
          results << result_entry if result_entry
          # Transmit if we have a full batch or more
          if results.length >= @max_batch_size
            @streaming_api.transmit_results(results)
            results.clear
          end
        end
      end

      break if @cancel_thread
    end
    return false if @cancel_thread

    # Transmit less than a batch if we have that
    @streaming_api.transmit_results(results)
    results.clear

    done
  end

  def stream_decom_packets_from_tsdb(objects_by_topic)
    start_time, end_time = compute_time_range(objects_by_topic)
    packet_objects = []

    objects_by_topic.each do |topic, objects|
      break if @cancel_thread
      objects.each do |object|
        break if @cancel_thread
        packet_objects << object
      end
    end

    return end_time ? true : false if packet_objects.empty?

    # Group objects by table (cmd_or_tlm__target__packet) for efficient querying
    objects_by_table = {}
    packet_objects.each do |object|
      # Same sanitization as tsdb_microservice.py create_table()
      table_name = OpenC3::QuestDBClient.sanitize_table_name(object.target_name, object.packet_name, object.cmd_or_tlm, scope: @scope)
      objects_by_table[table_name] ||= { objects: [], db_shard: OpenC3::QuestDBClient.db_shard_for_target(object.target_name, scope: @scope) }
      objects_by_table[table_name][:objects] << object
    end

    # Skip tables that don't exist (yet). The TSDB microservice creates them at startup,
    # which can take a while for targets with thousands of packets; dynamically added
    # packets and tables dropped via Admin also have no table until the next write.
    # Querying a missing table raises QuestDBError and kills this thread.
    objects_by_table.select! { |table_name, group_info| tsdb_table_exists?(table_name, group_info[:db_shard]) }
    return past_end_time?(end_time) ? true : false if objects_by_table.empty?

    done = false

    objects_by_table.each do |table_name, group_info|
      break if @cancel_thread
      objects = group_info[:objects]
      db_shard = group_info[:db_shard]

      first_object = objects[0]
      value_type = first_object.value_type

      pkt_type = (first_object.cmd_or_tlm == :CMD) ? :CMD : :TLM
      packet_def = OpenC3::QuestDBClient.fetch_packet_def(first_object.target_name, first_object.packet_name, type: pkt_type, scope: @scope)

      packet_bounds = received_packet_bounds(table_name, start_time, end_time, db_shard)
      unless packet_bounds
        done = true if past_end_time?(end_time)
        next
      end
      query = OpenC3::QuestDBClient.build_packet_query(table_name, start_time, end_time, time_type: @time_type, packet_bounds: packet_bounds)

      OpenC3::QuestDBClient.paginate_query(query, @max_batch_size, label: "packet query", db_shard: db_shard) do |result|
        break if @cancel_thread
        results = []
        result.each do |tuples|
          objects.each do |object|
            decoded = OpenC3::QuestDBClient.decode_packet_row(tuples, value_type, packet_def, time_type: @time_type, include_times: @streaming_api.include_times)
            if decoded
              entry = decoded.merge("__type" => "PACKET", "__packet" => object.key)
              track_tsdb_time(object.topic, entry['__time'])
              results << entry
            end
          end
        end
        @streaming_api.transmit_results(results) unless results.empty?
      end

      done = true if past_end_time?(end_time)
    end

    done
  end

  # Stream reduced (aggregated) packets using QuestDB SAMPLE BY
  # This generates min, max, avg, stddev aggregations for all numeric columns
  def stream_reduced_packets_from_tsdb(objects_by_topic)
    start_time, end_time = compute_time_range(objects_by_topic)
    packet_objects = []

    objects_by_topic.each do |topic, objects|
      break if @cancel_thread
      objects.each do |object|
        break if @cancel_thread
        packet_objects << object
      end
    end

    return end_time ? true : false if packet_objects.empty?

    # Group objects by table and stream_mode for efficient querying
    objects_by_table_and_mode = {}
    packet_objects.each do |object|
      table_name = OpenC3::QuestDBClient.sanitize_table_name(object.target_name, object.packet_name, object.cmd_or_tlm, scope: @scope)
      key = [table_name, object.stream_mode]
      objects_by_table_and_mode[key] ||= { objects: [], db_shard: OpenC3::QuestDBClient.db_shard_for_target(object.target_name, scope: @scope) }
      objects_by_table_and_mode[key][:objects] << object
    end

    # Skip tables that don't exist (yet). The TSDB microservice creates them at startup,
    # which can take a while for targets with thousands of packets; dynamically added
    # packets and tables dropped via Admin also have no table until the next write.
    # Querying a missing table raises QuestDBError and kills this thread.
    objects_by_table_and_mode.select! { |(table_name, _stream_mode), group_info| tsdb_table_exists?(table_name, group_info[:db_shard]) }
    return past_end_time?(end_time) ? true : false if objects_by_table_and_mode.empty?

    done = false

    objects_by_table_and_mode.each do |(table_name, stream_mode), group_info|
      break if @cancel_thread
      objects = group_info[:objects]
      db_shard = group_info[:db_shard]

      first_object = objects[0]
      value_type = first_object.value_type
      sample_interval = OpenC3::QuestDBClient.sample_interval_for(stream_mode)

      pkt_type = (first_object.cmd_or_tlm == :CMD) ? :CMD : :TLM
      packet_def = OpenC3::QuestDBClient.fetch_packet_def(first_object.target_name, first_object.packet_name, type: pkt_type, scope: @scope)

      # CONVERTED requests need the table's column types to fall back to raw columns for
      # items that have no converted (__C) column or a non-numeric one.
      existing_columns = (value_type == :CONVERTED) ? OpenC3::QuestDBClient.table_columns(table_name, db_shard: db_shard) : nil
      selects, has_items = OpenC3::QuestDBClient.build_packet_reduced_selects(packet_def, value_type, existing_columns: existing_columns, time_type: @time_type)
      unless has_items
        OpenC3::Logger.warn("No numeric items found for reduced packet query on #{table_name}")
        next
      end

      packet_bounds = received_packet_bounds(table_name, start_time, end_time, db_shard)
      unless packet_bounds
        done = true if past_end_time?(end_time)
        next
      end
      query = OpenC3::QuestDBClient.build_reduced_query(table_name, selects, start_time, end_time, sample_interval, time_type: @time_type, packet_bounds: packet_bounds)

      OpenC3::QuestDBClient.paginate_query(query, @max_batch_size, label: "reduced packet query", db_shard: db_shard) do |result|
        break if @cancel_thread
        results = []
        result.each do |tuples|
          decoded = OpenC3::QuestDBClient.decode_reduced_row(tuples)
          objects.each do |object|
            entry = decoded.merge("__type" => "PACKET", "__packet" => object.key)
            track_tsdb_time(object.topic, entry['__time'])
            results << entry
          end
        end
        @streaming_api.transmit_results(results) unless results.empty?
      end

      done = true if past_end_time?(end_time)
    end

    done
  end

  # --- TSDB query helpers (shared across stream_* methods) ---

  # Returns [start_time, end_time] from the min/max of all objects' time bounds.
  def compute_time_range(objects_by_topic)
    start_time = nil
    end_time = nil
    objects_by_topic.each_value do |objects|
      objects.each do |object|
        start_time = object.start_time if object.start_time and (start_time.nil? or object.start_time < start_time)
        end_time = object.end_time if object.end_time and (end_time.nil? or object.end_time > end_time)
      end
    end
    [start_time, end_time]
  end

  # Returns true if the TSDB table exists. All table names for a db_shard are fetched
  # with a single query per pass so streams covering thousands of packets don't query
  # (and error on) a table per packet. If the names can't be fetched assume it exists.
  def tsdb_table_exists?(table_name, db_shard)
    @tsdb_table_names ||= {}
    unless @tsdb_table_names.key?(db_shard)
      @tsdb_table_names[db_shard] = OpenC3::QuestDBClient.table_names(db_shard: db_shard)
    end
    table_names = @tsdb_table_names[db_shard]
    table_names.nil? or table_names.include?(table_name.upcase)
  end

  # Updates @last_tsdb_times for the given topic if time_ns is newer.
  def track_tsdb_time(topic, time_ns)
    return unless time_ns
    prev = @last_tsdb_times[topic]
    @last_tsdb_times[topic] = time_ns if !prev or time_ns > prev
  end

  # Valkey reads start before start_time (see TSDB_STREAM_OVERLAP_NSEC), so skip the
  # earlier messages. This only applies here: after handoff the realtime thread
  # delivers everything, as it did before the overlap read existed.
  def before_start_time?(object, time)
    object.start_time and time < object.start_time
  end

  # Returns true if end_time is set and has been reached.
  def past_end_time?(end_time)
    end_time and end_time <= Time.now.to_nsec_from_epoch
  end

  # Returns the packet_bounds to pass to a QuestDBClient query builder: [nil, nil] for
  # packet time, or the [min, max] packet times of the rows received in the range.
  # Returns nil when no rows were received in the range.
  # Received time isn't the designated timestamp, so without these limits every page of
  # a received-time query scans and sorts the whole table.
  def received_packet_bounds(table_name, start_time, end_time, db_shard)
    return [nil, nil] unless @time_type == :RECEIVED
    bounds = OpenC3::QuestDBClient.packet_time_bounds(table_name, start_time, end_time, db_shard: db_shard)
    return nil unless bounds
    # Rows can still be written in an open-ended or recent range and their packet times
    # can be later than the max found now, so only limit from below until the range is done
    bounds[1] = nil unless past_end_time?(end_time && (end_time + TSDB_STREAM_OVERLAP_NSEC))
    bounds
  end

  # Splits "ARY[0]" into ["ARY", 0] and "TEMP1" into ["TEMP1", nil]
  def parse_array_index(item_name)
    if item_name =~ /\A(.+)\[(\d+)\]\z/
      [$1, $2.to_i]
    else
      [item_name, nil]
    end
  end

  # Extracts array elements for items that have array indices tracked in meta
  def apply_array_indices(entry, meta)
    return unless meta[:array_indices] && !meta[:array_indices].empty?
    meta[:array_indices].each do |item_key, idx|
      value = entry[item_key]
      if value.is_a?(Array)
        entry[item_key] = (idx < value.length) ? value[idx] : nil
      end
    end
  end

  def handle_packet(packet, objects)
    first_object = objects[0]
    if first_object.stream_mode == :RAW
      received_time = packet.received_time ? packet.received_time.to_nsec_from_epoch : nil
      return handle_raw_packet(packet.buffer(false), objects, packet.packet_time.to_nsec_from_epoch, received_time: received_time)
    else # @stream_mode == :DECOM
      return handle_json_packet(packet, objects)
    end
  end

  # Transfers item to realtime thread when complete (if continued)
  # Needs to mutex transfer
  #   checks if equal offset if packet already exists in realtime
  #   if doesn't exist adds with item offset
  #   if does exist and equal - transfer
  #   if does exist and less than - add item with less offset
  #   if does exist and greater than - catch up and try again
  def attempt_handoff_to_realtime
    if @collection.includes_realtime
      return @streaming_api.handoff_to_realtime(@collection)
    end
    return false
  end
end
