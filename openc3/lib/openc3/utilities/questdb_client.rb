# encoding: utf-8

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

require 'base64'
require 'bigdecimal'
require 'concurrent'
require 'json'
require 'pg'
require 'set'
require 'time'
require 'openc3/models/target_model'
require 'openc3/utilities/db_shard_resolver'

module OpenC3
  # Utility class for QuestDB data encoding and decoding.
  # This provides a common interface for serializing/deserializing COSMOS data types
  # when writing to and reading from QuestDB.
  class QuestDBClient
    class QuestDBError < StandardError; end

    # Thread-local PG connection storage using Concurrent::ThreadLocalVar.
    # Each thread gets its own connections (per db_shard) to avoid thread-safety issues with PG::Connection.
    # Connections are automatically garbage collected when threads terminate.
    # Value is a Hash: { db_shard_number => PG::Connection }
    @thread_conns = Concurrent::ThreadLocalVar.new { Hash.new } # NOSONAR

    # Resolve the hostname for a given db_shard number.
    # If OPENC3_TSDB_HOSTNAME contains "SHARDNUM", it is replaced with the db_shard number.
    # Otherwise, all db_shards connect to the same host (backward compatible).
    def self.hostname_for_db_shard(db_shard)
      ENV['OPENC3_TSDB_HOSTNAME'].to_s.gsub("SHARDNUM", db_shard.to_s)
    end

    # Look up the db_shard number for a target with a 1-minute cache.
    # Non-target-specific data (nil target_name) always returns db_shard 0.
    # See DbShardResolver.for_target.
    def self.db_shard_for_target(target_name, scope: "DEFAULT")
      DbShardResolver.for_target(target_name, scope: scope)
    end

    # Get or create a thread-local PG connection for the given db_shard with type mapping configured.
    # The port defaults to OPENC3_TSDB_QUERY_PORT.
    # Returns the thread-local connection - callers should not close it.
    def self.connection(db_shard: 0, port: nil)
      conns = @thread_conns.value
      conn = conns[db_shard]
      if conn and not conn.finished?
        begin
          conn.check_socket
          return conn
        rescue
          # Will need to reconnect
        end
      end
      conn = PG::Connection.new(
        host: hostname_for_db_shard(db_shard),
        port: port || ENV.fetch('OPENC3_TSDB_QUERY_PORT', nil),
        user: ENV['OPENC3_TSDB_USERNAME'],
        password: ENV['OPENC3_TSDB_PASSWORD'],
        dbname: 'qdb'
      )
      conn.type_map_for_results = PG::BasicTypeMapForResults.new(conn)
      conns[db_shard] = conn
      @thread_conns.value = conns
      conn
    end

    # Reset the connection(s) for the current thread. Used after errors.
    # If db_shard is nil, closes all db_shard connections. Otherwise closes only the specified db_shard.
    def self.disconnect(db_shard: nil)
      conns = @thread_conns.value
      if db_shard.nil?
        conns.each_value do |conn|
          conn.finish if conn && !conn.finished?
        end
        @thread_conns.value = {}
      else
        conn = conns[db_shard]
        if conn && !conn.finished?
          conn.finish
        end
        conns.delete(db_shard)
        @thread_conns.value = conns
      end
    end

    # Health check - attempt to connect and immediately close.
    # The port defaults to OPENC3_TSDB_QUERY_PORT.
    # Returns true if successful, raises on failure.
    def self.check_connection(db_shard: 0, port: nil)
      conn = PG::Connection.new(
        host: hostname_for_db_shard(db_shard),
        port: port || ENV.fetch('OPENC3_TSDB_QUERY_PORT', nil),
        user: ENV['OPENC3_TSDB_USERNAME'],
        password: ENV['OPENC3_TSDB_PASSWORD'],
        dbname: 'qdb'
      )
      conn.close
      true
    end

    # Special timestamp items that are calculated from PACKET_TIMESECONDS/RECEIVED_TIMESECONDS columns
    # rather than stored as separate columns. PACKET_TIMESECONDS and RECEIVED_TIMESECONDS are stored
    # as timestamp_ns columns and need conversion to float seconds on read. The TIMEFORMATTED items
    # are derived from these timestamp columns.
    TIMESTAMP_ITEMS = {
      'PACKET_TIMEFORMATTED' => { source: 'PACKET_TIMESECONDS', format: :formatted },
      'RECEIVED_TIMEFORMATTED' => { source: 'RECEIVED_TIMESECONDS', format: :formatted }
    }.freeze

    # Stored timestamp items that are stored as timestamp_ns columns and need
    # conversion to float seconds on read. Distinguished from calculated items above.
    STORED_TIMESTAMP_ITEMS = Set.new(['PACKET_TIMESECONDS', 'RECEIVED_TIMESECONDS']).freeze

    # Sentinel values for storing float special values (inf, -inf, nan) in QuestDB.
    # QuestDB stores these as NULL, so we use sentinel values near float max instead.

    # 64-bit double sentinels (for FLOAT 64-bit columns)
    FLOAT64_POS_INF_SENTINEL = 1.7976931348623155e308
    FLOAT64_NEG_INF_SENTINEL = -1.7976931348623155e308
    FLOAT64_NAN_SENTINEL = -1.7976931348623153e308

    # 32-bit float sentinels (what we read back after 32-bit storage)
    FLOAT32_POS_INF_STORED = 3.4028232635611926e38
    FLOAT32_NEG_INF_STORED = -3.4028232635611926e38
    FLOAT32_NAN_STORED = -3.4028230607370965e38

    # Decode sentinel values back to float special values (inf, -inf, nan).
    # Checks against both 32-bit and 64-bit sentinel values since we may not
    # know the original column type at read time.
    #
    # @param value [Float] The float value to potentially decode
    # @return [Float] The value with sentinels replaced by special values
    def self.decode_float_special_values(value)
      return value unless value.is_a?(Float)

      # Check 64-bit sentinels
      return Float::INFINITY if value == FLOAT64_POS_INF_SENTINEL
      return -Float::INFINITY if value == FLOAT64_NEG_INF_SENTINEL
      return Float::NAN if value == FLOAT64_NAN_SENTINEL

      # Check 32-bit sentinels (stored values after precision loss)
      return Float::INFINITY if value == FLOAT32_POS_INF_STORED
      return -Float::INFINITY if value == FLOAT32_NEG_INF_STORED
      return Float::NAN if value == FLOAT32_NAN_STORED

      value
    end

    # Decode a value retrieved from QuestDB back to its original Ruby type.
    #
    # QuestDB stores certain COSMOS types as encoded strings:
    # - Arrays are JSON-encoded: "[1, 2, 3]" or '["a", "b"]'
    # - Objects/Hashes are JSON-encoded: '{"key": "value"}'
    # - Binary data (BLOCK) is base64-encoded
    # - Large integers (≥64-bit) are stored as VARCHAR strings
    #
    # @param value [Object] The value to decode
    # @param data_type [String] COSMOS data type (INT, UINT, FLOAT, STRING, BLOCK, DERIVED, etc.)
    # @param array_size [Integer, nil] If not nil, indicates this is an array item
    # @return [Object] The decoded value
    def self.decode_value(value, data_type: nil, array_size: nil)
      # Handle BigDecimal values from legacy QuestDB DECIMAL columns
      # (pre-existing tables may still use DECIMAL; new tables use VARCHAR)
      if value.is_a?(BigDecimal)
        return value.to_i if data_type == 'INT' || data_type == 'UINT'
        return value
      end

      # Decode float sentinel values back to inf/nan
      return decode_float_special_values(value) if value.is_a?(Float)

      # Non-strings don't need decoding (already handled by PG type mapping)
      return value unless value.is_a?(String)

      # Empty strings stay as empty strings
      return value if value.empty?

      # Handle based on data type if provided
      if data_type == 'BLOCK'
        begin
          return Base64.strict_decode64(value)
        rescue ArgumentError
          return value
        end
      end

      # Arrays are JSON-encoded
      if array_size
        begin
          return JSON.parse(value, allow_nan: true, create_additions: true)
        rescue JSON::ParserError
          return value
        end
      end

      # Integer values stored as VARCHAR strings (≥64-bit integers)
      if data_type == 'INT' || data_type == 'UINT'
        begin
          return Integer(value)
        rescue ArgumentError
          return value
        end
      end

      # DERIVED items with declared converted_type are stored as typed columns
      # (float, int, etc.) and will be returned as non-strings, handled above.
      # DERIVED items without declared type or with complex types (ARRAY, OBJECT, ANY)
      # are stored as VARCHAR and JSON-encoded.
      if data_type == 'DERIVED'
        begin
          return JSON.parse(value, allow_nan: true, create_additions: true)
        rescue JSON::ParserError
          # Could be a plain string from DERIVED with converted_type=STRING
          return value
        end
      end

      # No data_type provided - fall back to heuristic decoding
      if data_type.nil?
        first_char = value[0]
        # Try JSON for arrays/objects
        if first_char == '[' || first_char == '{'
          begin
            return JSON.parse(value, allow_nan: true, create_additions: true)
          rescue JSON::ParserError
            # Not valid JSON
          end
        # Try integer conversion for numeric strings
        elsif value =~ /\A-?\d+\z/
          begin
            return Integer(value)
          rescue ArgumentError
            # Not a valid integer
          end
        end
      end

      # Return as-is (STRING type or unknown)
      value
    end

    # Sanitize a table name for QuestDB.
    # See https://questdb.com/docs/reference/api/ilp/advanced-settings/#name-restrictions
    #
    # @param target_name [String] Target name
    # @param packet_name [String] Packet name
    # @param cmd_or_tlm [String, Symbol] "CMD" or "TLM" prefix (default "TLM")
    # @param scope [String] Scope name (default "DEFAULT")
    # @return [String] Sanitized table name
    def self.sanitize_table_name(target_name, packet_name, cmd_or_tlm = "TLM", scope: "DEFAULT")
      "#{scope}__#{cmd_or_tlm}__#{target_name}__#{packet_name}".gsub(/[?,'"\\\/:\)\(\+\*\%~]/, '_')
    end

    # Sanitize a column name for QuestDB.
    # See https://questdb.com/docs/reference/api/ilp/advanced-settings/#name-restrictions
    #
    # @param item_name [String] Item name
    # @return [String] Sanitized column name
    # ILP protocol special characters that must be sanitized in column names
    def self.sanitize_column_name(item_name)
      item_name.to_s.gsub(/[?\.,'"\\\/:\)\(\+=\-\*\%~;!@#\$\^&]/, '_')
    end

    # Find an item definition within a packet definition by name.
    #
    # @param packet_def [Hash, nil] Packet definition from TargetModel.packet
    # @param item_name [String] Item name to find
    # @return [Hash, nil] Item definition hash or nil if not found
    def self.find_item_def(packet_def, item_name)
      return nil unless packet_def
      packet_def['items']&.each do |item|
        return item if item['name'] == item_name
      end
      nil
    end

    # Resolve the data_type and array_size for a QuestDB column based on the
    # item definition and requested value type. This encapsulates the common
    # logic for determining how to decode a value read from QuestDB.
    #
    # @param item_def [Hash, nil] Item definition from packet definition
    # @param value_type [String] One of 'RAW', 'CONVERTED', 'FORMATTED'
    # @return [Hash] { 'data_type' => String|nil, 'array_size' => Integer|nil }
    def self.resolve_item_type(item_def, value_type)
      case value_type
      when 'FORMATTED', 'WITH_UNITS' # WITH_UNITS is deprecated
        { 'data_type' => 'STRING', 'array_size' => nil }
      when 'CONVERTED'
        if item_def
          rc = item_def['read_conversion']
          if rc && rc['converted_type']
            { 'data_type' => rc['converted_type'], 'array_size' => item_def['array_size'] }
          elsif item_def['states']
            { 'data_type' => 'STRING', 'array_size' => nil }
          else
            { 'data_type' => item_def['data_type'], 'array_size' => item_def['array_size'] }
          end
        else
          { 'data_type' => nil, 'array_size' => nil }
        end
      else # RAW or default
        if item_def
          { 'data_type' => item_def['data_type'], 'array_size' => item_def['array_size'] }
        else
          { 'data_type' => nil, 'array_size' => nil }
        end
      end
    end

    # Errors where the connection to QuestDB failed rather than the query. Only these
    # are retried since an error in the query itself, such as an unknown column, fails
    # the same way every time.
    CONNECTION_ERRORS = [IOError, PG::ConnectionBad, PG::UnableToSend].freeze

    # Execute a SQL query, reconnecting and retrying on connection errors.
    # Handles PG connection management and retries up to max_retries times.
    # An error in the query itself is raised without retrying.
    #
    # @param query [String] SQL query to execute
    # @param params [Array] Query parameters for parameterized queries (uses exec_params)
    # @param max_retries [Integer] Maximum number of retry attempts (default 5)
    # @param label [String, nil] Optional label for log messages
    # @return [PG::Result, nil] Query result
    # @raise [QuestDBError] On a query error, or a connection error after exhausting retries
    def self.query_with_retry(query, params: [], max_retries: 5, label: nil, db_shard: 0)
      retry_count = 0
      begin
        conn = connection(db_shard: db_shard)
        if params.empty?
          return conn.exec(query)
        else
          return conn.exec_params(query, params)
        end
      rescue *CONNECTION_ERRORS => e
        # Disconnect first so a broken connection isn't left behind when retries run out
        disconnect(db_shard: db_shard)
        retry_count += 1
        if retry_count > (max_retries - 1)
          raise QuestDBError.new("Error querying TSDB#{label ? " (#{label})" : ""}: #{e.message}")
        end
        Logger.warn("TSDB#{label ? " #{label}" : ""}: Retrying due to error: #{e.message}")
        Logger.warn("TSDB#{label ? " #{label}" : ""}: Last query: #{query}")
        sleep 0.1
        retry
      rescue PG::Error => e
        # Disconnect to reset the connection after a query error, matching the Python client
        disconnect(db_shard: db_shard)
        raise QuestDBError.new("Error querying TSDB#{label ? " (#{label})" : ""}: #{e.message}")
      end
    end

    # Convert a nanosecond integer timestamp to a UTC Time object.
    #
    # @param nsec [Integer] Nanoseconds since epoch
    # @return [Time] UTC Time object
    def self.nsec_to_utc_time(nsec)
      return nil unless nsec
      Time.at(nsec / 1_000_000_000, nsec % 1_000_000_000, :nsec, in: '+00:00')
    end

    # Coerce a value from QuestDB (which may be a Time, Float, Integer, String,
    # or PG timestamp object) into a Ruby UTC Time.
    #
    # @param value [Object] Timestamp value in any supported format
    # @return [Time, nil] UTC Time object or nil
    def self.coerce_to_utc(value)
      return nil unless value
      case value
      when Time
        # PG driver returns Time objects with UTC values but in local timezone,
        # so reconstruct as UTC from components rather than converting
        pg_timestamp_to_utc(value)
      when Float
        Time.at(value).utc
      when Integer
        nsec_to_utc_time(value).utc
      when String
        Time.parse(value).utc
      else
        raise QuestDBError.new("Unsupported timestamp value #{value} with type: #{value.class}")
      end
    end

    # Convert a PG timestamp to UTC.
    # PG driver returns timestamps as naive Time objects that need UTC treatment.
    # QuestDB stores timestamps in UTC, but the PG driver applies local timezone.
    #
    # @param pg_time [Time] Timestamp from PG query result
    # @return [Time] UTC timestamp
    def self.pg_timestamp_to_utc(pg_time)
      return nil unless pg_time
      Time.utc(pg_time.year, pg_time.month, pg_time.day,
               pg_time.hour, pg_time.min, pg_time.sec, pg_time.usec)
    end

    # Format a UTC timestamp according to the specified format.
    #
    # @param utc_time [Time] UTC timestamp
    # @param format [Symbol] :seconds for Unix seconds (float), :formatted for ISO 8601
    # @return [Float, String, nil] Formatted timestamp or nil if utc_time is nil
    def self.format_timestamp(utc_time, format)
      return nil unless utc_time
      case format
      when :seconds
        utc_time.to_f
      when :formatted
        utc_time.strftime('%Y-%m-%dT%H:%M:%S.%6NZ')
      else
        nil
      end
    end

    # Return the QuestDB column suffix for a given value type.
    #
    # @param value_type [String] One of 'RAW', 'CONVERTED', 'FORMATTED'
    # @return [String] Column suffix (e.g., '__C', '__F', or '')
    def self.column_suffix_for_value_type(value_type)
      case value_type
      when 'FORMATTED', 'WITH_UNITS' # WITH_UNITS is deprecated
        '__F'
      when 'CONVERTED'
        '__C'
      else
        ''
      end
    end

    # Determine the value type from a QuestDB column name's suffix.
    #
    # @param column_name [String] Column name possibly ending in __C, __F, __L
    # @return [String] One of 'FORMATTED', 'CONVERTED', 'RAW'
    def self.value_type_for_column_suffix(column_name)
      if column_name.end_with?('__F')
        'FORMATTED'
      elsif column_name.end_with?('__C')
        'CONVERTED'
      else
        'RAW'
      end
    end

    # Returns the timestamp column that filters and orders data for a time type.
    #
    # @param time_type [Symbol] :PACKET or :RECEIVED
    # @return [String] PACKET_TIMESECONDS or RECEIVED_TIMESECONDS
    def self.time_column(time_type)
      time_type == :RECEIVED ? 'RECEIVED_TIMESECONDS' : 'PACKET_TIMESECONDS'
    end

    # Build a SQL WHERE clause for time range filtering.
    #
    # @param start_time [Integer, String] Start timestamp (nanoseconds)
    # @param end_time [Integer, String, nil] End timestamp (nanoseconds), or nil for open-ended
    # @param prefix [String] Table alias prefix (e.g., 'T0.') — default ''
    # @param time_type [Symbol] :PACKET filters on PACKET_TIMESECONDS, :RECEIVED on RECEIVED_TIMESECONDS
    # @param packet_bounds [Array<Integer, nil>, nil] [min, max] PACKET_TIMESECONDS limits (inclusive,
    #   either may be nil) added to a :RECEIVED filter so QuestDB can skip partitions. See packet_time_bounds.
    # @return [String] SQL WHERE clause fragment (includes leading space)
    def self.time_where_clause(start_time, end_time, prefix: '', time_type: :PACKET, packet_bounds: nil)
      column = "#{prefix}#{time_column(time_type)}"
      where = " WHERE #{column} >= #{start_time}"
      where += " AND #{column} < #{end_time}" if end_time
      if time_type == :RECEIVED and packet_bounds
        min_time, max_time = packet_bounds
        where += " AND #{prefix}PACKET_TIMESECONDS >= #{Integer(min_time)}" if min_time
        where += " AND #{prefix}PACKET_TIMESECONDS <= #{Integer(max_time)}" if max_time
      end
      where
    end

    # PACKET_TIMESECONDS is the designated timestamp so rows already come back in
    # that order. RECEIVED_TIMESECONDS is a regular column and needs an explicit sort,
    # which also keeps LIMIT pagination stable.
    #
    # @param time_type [Symbol] :PACKET or :RECEIVED
    # @return [String] SQL ORDER BY clause (includes leading space) or ''
    def self.time_order_clause(time_type)
      time_type == :RECEIVED ? " ORDER BY RECEIVED_TIMESECONDS, PACKET_TIMESECONDS" : ''
    end

    # Fetch a packet definition from TargetModel, returning nil if not found.
    #
    # @param target_name [String] Target name
    # @param packet_name [String] Packet name
    # @param type [Symbol] :CMD or :TLM (default :TLM)
    # @param scope [String] Scope name
    # @return [Hash, nil] Packet definition or nil
    def self.fetch_packet_def(target_name, packet_name, type: :TLM, scope: "DEFAULT")
      TargetModel.packet(target_name, packet_name, type: type, scope: scope)
    rescue RuntimeError
      nil
    end

    # Build a hash mapping sanitized column names to item definitions.
    # Used for type-aware decoding of QuestDB SELECT * results.
    #
    # @param packet_def [Hash, nil] Packet definition from TargetModel.packet
    # @return [Hash] { sanitized_column_name => item_def_hash }
    def self.build_item_defs_map(packet_def)
      map = {}
      return map unless packet_def
      packet_def['items']&.each do |item|
        map[sanitize_column_name(item['name'])] = item
      end
      map
    end

    # Build aggregation SELECT columns (min/max/avg/stddev) for a single item.
    # Returns the SELECT fragments and a column_mapping hash.
    #
    # @param safe_item_name [String] Sanitized column name
    # @param value_type [Symbol] :RAW or :CONVERTED
    # @param item_name [String, nil] Original (unsanitized) item name for mapping values.
    #   Defaults to safe_item_name if not provided.
    # @param existing_columns [Hash{String=>String}, nil] Map of column name to QuestDB
    #   column type for the table. When provided and a converted (__C) column is absent or
    #   non-numeric (e.g. a states column stored as VARCHAR), CONVERTED aggregation falls
    #   back to the raw column (mirrors the non-reduced read path). When nil, no fallback
    #   check is performed.
    # @return [Array<String>, Hash] Two-element array: [select_fragments, column_mapping]
    #   column_mapping maps result column alias to [item_name, reduced_type, value_type]
    def self.build_aggregation_selects(safe_item_name, value_type, item_name: nil, existing_columns: nil)
      item_name ||= safe_item_name
      selects = []
      mapping = {}
      case value_type
      when :RAW
        col = safe_item_name
        { 'N' => :MIN, 'X' => :MAX, 'A' => :AVG, 'S' => :STDDEV }.each do |suffix, reduced_type|
          alias_name = "#{safe_item_name}__#{suffix}"
          selects << "#{reduced_type.to_s.downcase}(\"#{col}\") as \"#{alias_name}\""
          mapping[alias_name] = [item_name, reduced_type, :RAW]
        end
      when :CONVERTED
        # The converted (__C) column only exists, and is only numerically aggregatable, when
        # the item has a numeric conversion. When it is absent (e.g. POSPROGRESS, which only
        # has a raw and __F column) or non-numeric (e.g. a states column stored as VARCHAR),
        # aggregate the raw column instead, matching the CONVERTED fallback in
        # decode_packet_row/JsonPacket#read.
        converted_col = "#{safe_item_name}__C"
        col = if existing_columns.nil? || numeric_column_type?(existing_columns[converted_col])
          converted_col
        else
          safe_item_name
        end
        { 'CN' => :MIN, 'CX' => :MAX, 'CA' => :AVG, 'CS' => :STDDEV }.each do |suffix, reduced_type|
          alias_name = "#{safe_item_name}__#{suffix}"
          selects << "#{reduced_type.to_s.downcase}(\"#{col}\") as \"#{alias_name}\""
          mapping[alias_name] = [item_name, reduced_type, :CONVERTED]
        end
      else
        # No aggregation for FORMATTED type since it is a string
        raise QuestDBError.new("Unsupported value type for aggregation: #{value_type}")
      end
      [selects, mapping]
    end

    # Build aggregation SELECT columns for all numeric items in a packet definition.
    # Filters out STRING, BLOCK, and DERIVED items since they can't be aggregated.
    #
    # @param packet_def [Hash, nil] Packet definition from TargetModel.packet
    # @param value_type [Symbol] :RAW or :CONVERTED
    # @param existing_columns [Set<String>, nil] Column names that actually exist in the
    #   table, used for CONVERTED-to-raw fallback (see build_aggregation_selects).
    # @param time_type [Symbol] :PACKET or :RECEIVED, which timestamp the samples are bucketed by
    # @return [Array<String>, Boolean] Two-element array: [select_fragments, has_numeric_items]
    #   select_fragments includes the timestamp_select as the first element.
    def self.build_packet_reduced_selects(packet_def, value_type, existing_columns: nil, time_type: :PACKET)
      selects = [timestamp_select(time_type)]
      has_items = false
      return [selects, false] unless packet_def && packet_def['items']

      packet_def['items'].each do |item|
        data_type = item['data_type']
        next if data_type.nil?
        next if ['STRING', 'BLOCK', 'DERIVED'].include?(data_type)
        next unless value_type == :RAW || value_type == :CONVERTED

        safe_name = sanitize_column_name(item['name'])
        agg_selects, _mapping = build_aggregation_selects(safe_name, value_type, existing_columns: existing_columns)
        selects.concat(agg_selects)
        has_items = true
      end

      [selects, has_items]
    end

    # Add TIMESECONDS and TIMEFORMATTED entries to a hash from a nanosecond timestamp.
    # Used when building packet entries from CAST(timestamp AS LONG) columns.
    #
    # @param entry [Hash] Entry hash to populate
    # @param timestamp_ns [Integer] Nanoseconds since epoch
    # @param prefix [String] 'PACKET' or 'RECEIVED'
    def self.add_timestamp_entries!(entry, timestamp_ns, prefix)
      return unless timestamp_ns
      utc_time = nsec_to_utc_time(timestamp_ns)
      entry["#{prefix}_TIMESECONDS"] = format_timestamp(utc_time, :seconds)
      entry["#{prefix}_TIMEFORMATTED"] = format_timestamp(utc_time, :formatted)
    end

    # SQL: nanosecond-precision packet timestamp for explicit SELECT lists.
    # PG wire protocol truncates timestamp_ns to microseconds; CAST AS LONG preserves full precision.
    TIMESTAMP_SELECT = 'CAST(PACKET_TIMESECONDS AS LONG) as PACKET_TIMESECONDS'

    # SQL: nanosecond-precision timestamp select for the given time type.
    #
    # @param time_type [Symbol] :PACKET or :RECEIVED
    # @return [String] SELECT fragment aliased to the timestamp column name
    def self.timestamp_select(time_type)
      column = time_column(time_type)
      "CAST(#{column} AS LONG) as #{column}"
    end

    # SQL: nanosecond-precision received timestamp for explicit SELECT lists that
    # order by received time. Aliased to avoid colliding with a RECEIVED_TIMESECONDS item column.
    RECEIVED_TIMESTAMP_SELECT = 'CAST(RECEIVED_TIMESECONDS AS LONG) as "__rx_time_ns"'

    # SQL: nanosecond-precision timestamps for SELECT * queries (different aliases avoid column name collision).
    TIMESTAMP_EXTRAS = 'CAST(PACKET_TIMESECONDS AS LONG) as "__pkt_time_ns", CAST(RECEIVED_TIMESECONDS AS LONG) as "__rx_time_ns"'

    # Returns the SAMPLE BY interval string for a given stream_mode symbol.
    #
    # @param stream_mode [Symbol] :REDUCED_MINUTE, :REDUCED_HOUR, or :REDUCED_DAY
    # @return [String] QuestDB SAMPLE BY interval string
    def self.sample_interval_for(stream_mode)
      case stream_mode
      when :REDUCED_MINUTE then '1m'
      when :REDUCED_HOUR then '1h'
      when :REDUCED_DAY then '1d'
      else '1m'
      end
    end

    # Returns true if the given TSDB table exists and has at least one row in the time range.
    #
    # @param table_name [String] Sanitized table name
    # @param start_time [Integer] Nanosecond start time
    # @param end_time [Integer, nil] Nanosecond end time
    # @param time_type [Symbol] :PACKET or :RECEIVED, which timestamp the range applies to
    # @return [Boolean]
    def self.table_has_data?(table_name, start_time, end_time, db_shard: 0, time_type: :PACKET)
      query = "SELECT 1 FROM \"#{table_name}\""
      query += time_where_clause(start_time, end_time, time_type: time_type)
      query += " LIMIT 1"
      result = query_with_retry(query, max_retries: 1, label: "table_has_data", db_shard: db_shard)
      result && result.ntuples > 0
    rescue QuestDBError, RuntimeError
      # A table which doesn't exist fails the query
      false
    end

    # Returns the PACKET_TIMESECONDS range of the rows received in a time range.
    # RECEIVED_TIMESECONDS is a regular column, so QuestDB scans every partition to
    # filter on it. Adding these limits to a received-time query (packet_bounds:) lets
    # QuestDB skip the partitions outside them, so paging through the results doesn't
    # scan the whole table for every page.
    #
    # @param table_name [String] Sanitized table name
    # @param start_time [Integer] Nanosecond received start time
    # @param end_time [Integer, nil] Nanosecond received end time
    # @return [Array<Integer>, nil] [min, max] nanosecond packet times, or nil if no rows were received in the range
    def self.packet_time_bounds(table_name, start_time, end_time, db_shard: 0)
      query = "SELECT CAST(min(PACKET_TIMESECONDS) AS LONG) as min_time, CAST(max(PACKET_TIMESECONDS) AS LONG) as max_time FROM \"#{table_name}\""
      query += time_where_clause(start_time, end_time, time_type: :RECEIVED)
      result = query_with_retry(query, label: "packet_time_bounds", db_shard: db_shard)
      return nil if result.nil? or result.ntuples == 0
      row = result[0]
      return nil if row['min_time'].nil? or row['max_time'].nil?
      [row['min_time'].to_i, row['max_time'].to_i]
    end

    # Return the telemetry packets which have a table. The TSDB microservice only
    # creates tables for its initial packets so a packet added later has no table
    # until it's received. If the table names can't be fetched assume they all exist.
    #
    # @param packets [Array<Array(String, String)>] [target_name, packet_name] pairs
    # @return [Set<Array(String, String)>] The pairs which have a table
    def self.tlm_packets_with_tables(packets, scope: "DEFAULT")
      existing = Set.new
      packets.group_by { |target_name, _| db_shard_for_target(target_name, scope: scope) }.each do |db_shard, shard_packets|
        names = table_names(db_shard: db_shard)
        shard_packets.each do |target_name, packet_name|
          if names.nil? or names.include?(sanitize_table_name(target_name, packet_name, scope: scope).upcase)
            existing << [target_name, packet_name]
          end
        end
      end
      existing
    end

    # Return the names of all tables in a single query. Used to avoid querying
    # (and failing on) tables that were never created, e.g. commands that have
    # never been sent, which is the common case for targets with thousands of packets.
    # QuestDB table names are case insensitive so the names are upcased.
    #
    # @return [Set<String>, nil] Upcased table names, or nil if they cannot be queried
    def self.table_names(db_shard: 0)
      result = query_with_retry("SELECT table_name FROM tables()", max_retries: 1, label: "table names", db_shard: db_shard)
      return nil unless result
      result.values.each_with_object(Set.new) { |row, set| set << row[0].to_s.upcase }
    rescue StandardError
      nil
    end

    # QuestDB column types that can be aggregated with min/max/avg/stddev.
    # Used by reduced queries to decide whether a converted (__C) column is
    # numeric or must fall back to the raw column (e.g. states stored as VARCHAR).
    NUMERIC_COLUMN_TYPES = Set.new(['BYTE', 'SHORT', 'INT', 'LONG', 'FLOAT', 'DOUBLE']).freeze

    # Return true if the given QuestDB column type can be numerically aggregated.
    #
    # @param column_type [String, nil] QuestDB column type (e.g. 'DOUBLE', 'VARCHAR')
    # @return [Boolean]
    def self.numeric_column_type?(column_type)
      !column_type.nil? && NUMERIC_COLUMN_TYPES.include?(column_type.to_s.upcase)
    end

    # Return a hash mapping column name to QuestDB column type for a table.
    # Used by reduced queries to fall back to raw columns when a converted
    # (__C) column was never created (e.g. items with no read_conversion) or
    # is non-numeric (e.g. states stored as VARCHAR).
    #
    # @param table_name [String] Sanitized table name
    # @return [Hash{String=>String}, nil] { column_name => column_type }, or nil if
    #   the table does not exist or the schema cannot be queried
    def self.table_columns(table_name, db_shard: 0)
      result = query_with_retry("SHOW COLUMNS FROM \"#{table_name}\"", max_retries: 1, label: "show columns", db_shard: db_shard)
      return nil unless result
      # SHOW COLUMNS returns rows of [column, type, ...]
      result.values.each_with_object({}) { |row, hash| hash[row[0]] = row[1] }
    rescue StandardError
      nil
    end

    # Execute a paginated TSDB query, yielding each non-empty PG::Result page.
    # Handles LIMIT pagination and retry on error.
    #
    # @param query [String] Base SQL query (without LIMIT clause)
    # @param page_size [Integer] Number of rows per page
    # @param label [String] Label for log messages
    # @yield [PG::Result] Each page of results
    def self.paginate_query(query, page_size, label:, db_shard: 0)
      min = 0
      max = page_size
      loop do
        query_offset = "#{query} LIMIT #{min}, #{max}"
        Logger.debug("QuestDB #{label}: #{query_offset}")
        result = query_with_retry(query_offset, label: label, db_shard: db_shard)
        min += page_size
        max += page_size
        if result.nil? or result.ntuples == 0
          return
        else
          yield result
        end
      end
    end

    # Build a SELECT query for specific item columns from a single table.
    #
    # @param table_name [String] Sanitized QuestDB table name
    # @param column_names [Array<String>] Quoted column expressions (e.g., '"TEMP1__C"')
    # @param start_time [Integer] Start timestamp in nanoseconds
    # @param end_time [Integer, nil] End timestamp in nanoseconds
    # @param include_received_ts [Boolean] Whether to include RECEIVED_TIMESECONDS
    # @param time_type [Symbol] :PACKET or :RECEIVED, which timestamp filters and orders the rows.
    #   :RECEIVED also selects the nanosecond received time as "__rx_time_ns".
    # @param include_times [Boolean] Also select the nanosecond received time as "__rx_time_ns"
    #   so decode_item_row can return both the packet and received times
    # @param packet_bounds [Array<Integer, nil>, nil] PACKET_TIMESECONDS limits for :RECEIVED (see time_where_clause)
    # @return [String] Complete SQL query (without LIMIT clause)
    def self.build_item_columns_query(table_name, column_names, start_time, end_time, include_received_ts: false, time_type: :PACKET, include_times: false, packet_bounds: nil)
      names = column_names.dup
      names << TIMESTAMP_SELECT
      names << "RECEIVED_TIMESECONDS" if include_received_ts
      names << RECEIVED_TIMESTAMP_SELECT if time_type == :RECEIVED or include_times
      names << "COSMOS_EXTRA"
      query = "SELECT #{names.join(', ')} FROM \"#{table_name}\""
      query += time_where_clause(start_time, end_time, time_type: time_type, packet_bounds: packet_bounds)
      query += time_order_clause(time_type)
      query
    end

    # Build a SELECT * query for full packet data from a single table.
    #
    # @param table_name [String] Sanitized QuestDB table name
    # @param start_time [Integer] Start timestamp in nanoseconds
    # @param end_time [Integer, nil] End timestamp in nanoseconds
    # @param time_type [Symbol] :PACKET or :RECEIVED, which timestamp filters and orders the rows
    # @param packet_bounds [Array<Integer, nil>, nil] PACKET_TIMESECONDS limits for :RECEIVED (see time_where_clause)
    # @return [String] Complete SQL query (without LIMIT clause)
    def self.build_packet_query(table_name, start_time, end_time, time_type: :PACKET, packet_bounds: nil)
      query = "SELECT *, #{TIMESTAMP_EXTRAS} FROM \"#{table_name}\""
      query += time_where_clause(start_time, end_time, time_type: time_type, packet_bounds: packet_bounds)
      query += time_order_clause(time_type)
      query
    end

    # Build a SAMPLE BY aggregation query for reduced data.
    #
    # @param table_name [String] Sanitized QuestDB table name
    # @param select_columns [Array<String>] SELECT column expressions including aggregations
    # @param start_time [Integer] Start timestamp in nanoseconds
    # @param end_time [Integer, nil] End timestamp in nanoseconds
    # @param sample_interval [String] QuestDB SAMPLE BY interval ('1m', '1h', '1d')
    # @param time_type [Symbol] :PACKET or :RECEIVED, which timestamp filters and buckets the rows.
    #   select_columns should start with timestamp_select(time_type).
    # @param packet_bounds [Array<Integer, nil>, nil] PACKET_TIMESECONDS limits for :RECEIVED (see time_where_clause)
    # @return [String] Complete SQL query (without LIMIT clause)
    def self.build_reduced_query(table_name, select_columns, start_time, end_time, sample_interval, time_type: :PACKET, packet_bounds: nil)
      column = time_column(time_type)
      query = "SELECT #{select_columns.join(', ')} FROM "
      if time_type == :RECEIVED
        # SAMPLE BY buckets on the designated timestamp (PACKET_TIMESECONDS), so
        # sort a subquery by received time and declare that as its timestamp
        query += "(SELECT * FROM \"#{table_name}\""
        query += time_where_clause(start_time, end_time, time_type: time_type, packet_bounds: packet_bounds)
        query += " ORDER BY #{column}) timestamp(#{column})"
      else
        query += "\"#{table_name}\""
        query += time_where_clause(start_time, end_time, time_type: time_type, packet_bounds: packet_bounds)
      end
      query += " SAMPLE BY #{sample_interval}"
      query += " ALIGN TO CALENDAR"
      query += " ORDER BY #{column}"
      query
    end

    # Build a query for one row per slice of a time range, which decode_sampled_row turns
    # into the lowest and highest value of each column (:RANGE) or the last row (:LAST).
    # Slices start at multiples of the interval since the epoch.
    #
    # @param table_name [String] Sanitized QuestDB table name
    # @param columns [Array<Array(String, String)>] [column name, QuestDB column type] of numeric columns
    # @param start_time [Integer] Start timestamp in nanoseconds
    # @param end_time [Integer, nil] End timestamp in nanoseconds
    # @param interval_ms [Integer] Width of a slice in milliseconds
    # @param sample_type [Symbol] :RANGE or :LAST
    # @return [String] Complete SQL query (without LIMIT clause)
    def self.build_sampled_query(table_name, columns, start_time, end_time, interval_ms, sample_type: :RANGE)
      # The aliases in a subquery keep the time column from clashing with the one SAMPLE BY uses
      values = ['PACKET_TIMESECONDS as slice', 'CAST(PACKET_TIMESECONDS AS LONG) as time']
      selects = ['last(time) as last_time']
      selects += ['first(time) as first_time', 'count() as row_count'] if sample_type == :RANGE
      columns.each_with_index do |(name, type), index|
        value = "value#{index}"
        values << "#{sample_type == :RANGE ? finite_column(name, type) : "\"#{name}\""} as #{value}"
        selects << "last(#{value}) as last#{index}"
        next unless sample_type == :RANGE

        selects << "min(#{value}) as min#{index}" << "arg_min(time, #{value}) as min_time#{index}"
        selects << "max(#{value}) as max#{index}" << "arg_max(time, #{value}) as max_time#{index}"
      end
      query = "SELECT #{selects.join(', ')} FROM (SELECT #{values.join(', ')} FROM \"#{table_name}\""
      query += time_where_clause(start_time, end_time)
      query += ") timestamp(slice) SAMPLE BY #{interval_ms}T ALIGN TO CALENDAR"
      query
    end

    # SQL: a column without the values stored in place of inf, -inf and nan, which would
    # otherwise be the lowest or highest value
    def self.finite_column(name, type)
      limit = { 'FLOAT' => FLOAT32_NAN_STORED, 'DOUBLE' => FLOAT64_NAN_SENTINEL }[type.to_s.upcase]
      return "\"#{name}\"" unless limit

      "CASE WHEN abs(\"#{name}\") < #{limit.abs} THEN \"#{name}\" ELSE NULL END"
    end

    # Decode a single row from a per-table item columns query into an entry hash.
    # Handles stored timestamps, calculated timestamps, and regular value decoding.
    #
    # @param row [PG::Result row] Single row (iterable as [col_name, value] pairs)
    # @param sql_to_local [Array<Integer>] Mapping from SQL column index to meta position
    # @param meta [Hash] Per-table metadata with keys:
    #   :item_keys [Array<String>] - ordered list of item key identifiers
    #   :item_types [Array<Hash>] - type info per position ({ 'data_type' =>, 'array_size' => })
    #   :stored_timestamp_item_keys [Hash] - { item_key => { column: col_name } }
    #   :calculated_positions [Hash] - { local_idx => { source: col_name, format: :seconds/:formatted } }
    # @param time_type [Symbol] :PACKET sets __time to the packet time, :RECEIVED to the
    #   received time (requires the "__rx_time_ns" column from build_item_columns_query)
    # @param include_times [Boolean] Also set __packet_time and __received_time (requires
    #   build_item_columns_query with include_times: true)
    # @return [Hash] Entry hash with __type, item_key => value, __time, COSMOS_EXTRA
    #   and optionally __packet_time and __received_time
    def self.decode_item_row(row, sql_to_local, meta, time_type: :PACKET, include_times: false)
      num_sql_item_cols = sql_to_local.length

      entry = { "__type" => "ITEMS" }
      timestamp_values = {}
      time_ns = nil
      received_time_ns = nil
      cosmos_extra = nil

      values = Array.new(meta[:item_keys].length)

      row.each_with_index do |tuple, sql_index|
        col_name = tuple[0]
        value = tuple[1]

        # Fixed columns come after item columns
        if sql_index >= num_sql_item_cols
          case col_name
          when 'PACKET_TIMESECONDS'
            time_ns = value.to_i
            timestamp_values['PACKET_TIMESECONDS'] = nsec_to_utc_time(time_ns)
          when 'RECEIVED_TIMESECONDS'
            timestamp_values['RECEIVED_TIMESECONDS'] = value if value
          when '__rx_time_ns'
            received_time_ns = value.to_i if value
          when 'COSMOS_EXTRA'
            cosmos_extra = value
          # No else because we're only interested in these specific extra columns; others can be ignored
          end
          next
        end

        local_idx = sql_to_local[sql_index]

        # Track timestamp values from item columns
        if col_name == 'RECEIVED_TIMESECONDS'
          timestamp_values['RECEIVED_TIMESECONDS'] = value
        end

        next if value.nil?

        type_info = meta[:item_types][local_idx] || {}
        if meta[:stored_timestamp_item_keys].key?(meta[:item_keys][local_idx])
          ts_utc = coerce_to_utc(value)
          values[local_idx] = format_timestamp(ts_utc, :seconds) if ts_utc
        else
          values[local_idx] = decode_value(
            value,
            data_type: type_info['data_type'],
            array_size: type_info['array_size']
          )
        end
      end

      # Build ordered entry hash with calculated items in their natural position
      meta[:item_keys].each_with_index do |item_key, local_idx|
        if meta[:calculated_positions].key?(local_idx)
          calc_info = meta[:calculated_positions][local_idx]
          ts_value = timestamp_values[calc_info[:source]]
          next unless ts_value
          ts_utc = coerce_to_utc(ts_value)
          calculated_value = format_timestamp(ts_utc, calc_info[:format])
          entry[item_key] = calculated_value if calculated_value
        elsif !values[local_idx].nil?
          entry[item_key] = values[local_idx]
        end
      end

      entry_time = (time_type == :RECEIVED) ? received_time_ns : time_ns
      entry['__time'] = entry_time if entry_time
      if include_times
        entry['__packet_time'] = time_ns if time_ns
        entry['__received_time'] = received_time_ns if received_time_ns
      end
      entry['COSMOS_EXTRA'] = cosmos_extra if cosmos_extra
      entry
    end

    # Decode a single row from a SELECT * packet query into an entry hash.
    # Handles nanosecond timestamp CAST columns, value-type column preference,
    # and type-aware decoding.
    #
    # @param row [PG::Result row] Single row as iterable [col_name, value] pairs
    # @param value_type [Symbol] :RAW, :CONVERTED, :FORMATTED
    # @param packet_def [Hash, nil] Packet definition for type-aware decoding
    # @param time_type [Symbol] :PACKET sets __time to the packet time, :RECEIVED to the received time
    # @param include_times [Boolean] Also set __packet_time and __received_time
    # @return [Hash] Entry hash with item => value, __time, COSMOS_EXTRA, timestamp entries
    #   and optionally __packet_time and __received_time
    def self.decode_packet_row(row, value_type, packet_def, time_type: :PACKET, include_times: false)
      entry = {}
      item_defs = build_item_defs_map(packet_def)

      # First pass: build a hash of all columns for value-type preference lookups
      columns = {}
      row.each do |tuple|
        columns[tuple[0]] = tuple[1]
      end

      cosmos_timestamp_ns = nil
      received_timestamp_ns = nil

      # Second pass: process columns based on value_type
      row.each do |tuple|
        column_name = tuple[0]
        raw_value = tuple[1]

        if column_name == '__pkt_time_ns'
          cosmos_timestamp_ns = raw_value.to_i
          entry['__time'] = cosmos_timestamp_ns unless time_type == :RECEIVED
          next
        end

        if column_name == '__rx_time_ns'
          received_timestamp_ns = raw_value.to_i
          entry['__time'] = received_timestamp_ns if time_type == :RECEIVED
          next
        end

        # Skip PG timestamp versions - handled via CAST AS LONG columns above
        next if column_name == 'PACKET_TIMESECONDS'
        next if column_name == 'RECEIVED_TIMESECONDS'
        next if column_name == 'COSMOS_DATA_TAG'

        if column_name == 'COSMOS_EXTRA'
          entry['COSMOS_EXTRA'] = raw_value
          next
        end

        base_name = column_name.sub(/(__C|__F|__U)$/, '')
        item_def = item_defs[base_name]

        col_value_type = value_type_for_column_suffix(column_name)
        type_info = resolve_item_type(item_def, col_value_type)
        value = decode_value(raw_value, data_type: type_info['data_type'], array_size: type_info['array_size'])

        case value_type
        when :RAW
          next if column_name.end_with?('__C', '__F', '__U')
          entry[column_name] = value
        when :CONVERTED
          if column_name.end_with?('__C')
            entry[column_name.sub(/__C$/, '')] = value
          elsif !column_name.end_with?('__F', '__U') && !columns.key?("#{column_name}__C")
            entry[column_name] = value
          end
        when :FORMATTED
          if column_name.end_with?('__F')
            entry[column_name.sub(/__F$/, '')] = value
          elsif column_name.end_with?('__C') && !columns.key?("#{column_name.sub(/__C$/, '')}__F")
            entry[column_name.sub(/__C$/, '')] = value
          elsif !column_name.end_with?('__C', '__F', '__U') && !columns.key?("#{column_name}__F") && !columns.key?("#{column_name}__C")
            entry[column_name] = value
          end
        else
          raise QuestDBError.new("Unsupported value type for packet decoding: #{value_type}")
        end
      end

      add_timestamp_entries!(entry, cosmos_timestamp_ns, 'PACKET')
      add_timestamp_entries!(entry, received_timestamp_ns, 'RECEIVED')
      if include_times
        entry['__packet_time'] = cosmos_timestamp_ns if cosmos_timestamp_ns
        entry['__received_time'] = received_timestamp_ns if received_timestamp_ns
      end
      entry
    end

    # Decode a single row from a SAMPLE BY aggregation query.
    # All non-timestamp columns are decoded as DOUBLE (aggregation results are always numeric).
    # The bucket timestamp column is PACKET_TIMESECONDS or RECEIVED_TIMESECONDS
    # depending on the time type passed to timestamp_select.
    #
    # @param row [PG::Result row] Single row as iterable [col_name, value] pairs
    # @return [Hash] { col_name => decoded_value, '__time' => ns_integer }
    def self.decode_reduced_row(row)
      entry = {}
      row.each do |tuple|
        col_name = tuple[0]
        value = tuple[1]
        if STORED_TIMESTAMP_ITEMS.include?(col_name)
          entry['__time'] = value.to_i
        else
          entry[col_name] = decode_value(value, data_type: 'DOUBLE', array_size: nil)
        end
      end
      entry
    end

    # Decode a single row from build_sampled_query into entry hashes, oldest first.
    #
    # A :RANGE slice becomes two entries at the times of its first and last rows, with each
    # item's lowest and highest value in the order they happened. The newest slice also gets
    # its last values, so the newest value is always the real one.
    #
    # @param row [Hash] Single row
    # @param item_keys [Array<String>] Item key of each column passed to build_sampled_query
    # @param newest [Boolean] Whether this is the newest slice
    # @return [Array<Hash>] Entry hashes with __type, __time and item_key => value
    def self.decode_sampled_row(row, item_keys, sample_type: :RANGE, newest: false)
      last_time = row['last_time'].to_i
      times = [last_time]
      if sample_type == :RANGE and row['row_count'].to_i > 1
        first_time = row['first_time'].to_i
        times = [first_time, last_time]
        times.insert(1, (first_time + last_time) / 2) if newest and row['row_count'].to_i > 2
      end

      entries = times.map { |time| { '__type' => 'ITEMS', '__time' => time } }
      item_keys.each_with_index do |item_key, index|
        last = decode_float_special_values(row["last#{index}"])
        if times.length == 1
          values = [last]
        else
          values = [row["min#{index}"], row["max#{index}"]]
          values.reverse! if row["min_time#{index}"].to_i > row["max_time#{index}"].to_i
          values << last if times.length == 3
        end
        entries.zip(values) { |entry, value| entry[item_key] = value unless value.nil? }
      end
      entries.select { |entry| entry.length > 2 }
    end

    # Query historical telemetry data from QuestDB for a list of items.
    # Builds the SQL query, executes it, and decodes all results.
    # Supports cross-db_shard queries by grouping items by db_shard, executing
    # separate queries per db_shard, and aligning the results by packet time.
    #
    # @param items [Array] Array of [target_name, packet_name, item_name, value_type, limits]
    #   item_name may be nil to indicate a placeholder (non-existent item)
    # @param start_time [String, Numeric] Start timestamp for the query
    # @param end_time [String, Numeric, nil] End timestamp, or nil for "latest single row"
    # @param scope [String] Scope name
    # @param flatten [Boolean] Whether a single row result is returned as a flat array
    # @return [Array, Hash] Array of [value, limits_state] pairs per row, or {} if no results.
    #   Single-row results return a flat array (unless flatten is false); multi-row results return array of arrays.
    # @raise [RuntimeError] If a packet or item doesn't exist
    # @raise [QuestDBError] If the query fails
    def self.tsdb_lookup(items, start_time:, end_time: nil, scope: "DEFAULT", flatten: true)
      # Every item is a placeholder for an item which doesn't exist, so there's
      # nothing to query. Return a single row of nil values, one per item.
      if items.all? { |item| item[2].nil? }
        row = Array.new(items.length) { [nil, nil] }
        return flatten ? row : [row]
      end

      # Group items by db_shard number while preserving their original positions
      db_shard_groups = {} # db_shard => { positions: [], items: [] }
      items.each_with_index do |item, pos|
        target_name = item[0]
        db_shard = db_shard_for_target(target_name, scope: scope)
        db_shard_groups[db_shard] ||= { positions: [], items: [] }
        db_shard_groups[db_shard][:positions] << pos
        db_shard_groups[db_shard][:items] << item
      end

      # Single-db_shard fast path (most common case)
      if db_shard_groups.length == 1
        db_shard, group = db_shard_groups.first
        return tsdb_lookup_single_db_shard(group[:items], start_time: start_time, end_time: end_time, scope: scope, db_shard: db_shard, flatten: flatten)
      end

      # Cross-db_shard: a single query can't ASOF JOIN tables on different QuestDBs
      tsdb_lookup_db_shards(items, db_shard_groups, start_time: start_time, end_time: end_time, scope: scope, flatten: flatten)
    end

    # Cross-db_shard lookup which matches the rows of a single db_shard ASOF JOIN.
    # The packet of the first item drives the rows (like T0 in a single db_shard query) so
    # its db_shard is queried as usual. Every packet on another db_shard is queried on its
    # own and aligned to each driving row's packet time, using its last row at or before
    # that time (like ASOF JOIN). Each packet is aligned independently and includes its
    # last row before start_time, so its value carries forward like it would in ASOF JOIN.
    def self.tsdb_lookup_db_shards(items, db_shard_groups, start_time:, end_time:, scope:, flatten: true)
      driver = db_shard_for_target(items.find { |item| item[2] }[0], scope: scope)
      driver_rows = tsdb_lookup_single_db_shard(db_shard_groups[driver][:items], start_time: start_time, end_time: end_time, scope: scope, db_shard: driver, flatten: false, with_time: true)
      return {} if !driver_rows.is_a?(Array) or driver_rows.empty?

      # The packet time in nanoseconds is the last value of each row
      times = driver_rows.map { |row| row[-1][0] }

      merged = driver_rows.map do |driver_row|
        row = Array.new(items.length) { [nil, nil] }
        db_shard_groups[driver][:positions].each_with_index do |orig_pos, db_shard_idx|
          row[orig_pos] = driver_row[db_shard_idx] if driver_row[db_shard_idx]
        end
        row
      end

      db_shard_groups.each do |db_shard, group|
        next if db_shard == driver

        # Group the items by packet, leaving placeholders as nils
        packets = {} # [target_name, packet_name] => { positions: [], items: [] }
        group[:positions].zip(group[:items]).each do |orig_pos, item|
          next unless item[2]

          packet = (packets[[item[0], item[1]]] ||= { positions: [], items: [] })
          packet[:positions] << orig_pos
          packet[:items] << item
        end

        packets.each_value do |packet|
          rows = tsdb_lookup_packet_rows(packet[:items], times, start_time: start_time, end_time: end_time, scope: scope, db_shard: db_shard)
          index = -1 # Index of the last packet row at or before the driving row
          times.each_with_index do |driver_time, row_num|
            index += 1 while index + 1 < rows.length and rows[index + 1][-1][0] <= driver_time
            next if index < 0

            packet[:positions].each_with_index do |orig_pos, packet_idx|
              merged[row_num][orig_pos] = rows[index][packet_idx] if rows[index][packet_idx]
            end
          end
        end
      end

      # Match the single db_shard behavior of returning a flat array for a single row
      return merged[0] if flatten and merged.length == 1

      merged
    end

    # Query the rows of a single packet needed to align it to the driving row times.
    # Each row ends with its packet time in nanoseconds.
    def self.tsdb_lookup_packet_rows(items, times, start_time:, end_time:, scope:, db_shard:)
      if end_time
        # The last row before start_time followed by the rows in the range
        queries = [{ start_time: start_time }, { start_time: start_time, end_time: end_time }]
      else
        # The single driving row is before start_time so get the last row at or before it
        queries = [{ start_time: nsec_to_iso(times[0]), inclusive: true }]
      end
      queries.flat_map do |query|
        result = tsdb_lookup_single_db_shard(items, scope: scope, db_shard: db_shard, flatten: false, with_time: true, **query)
        result.is_a?(Array) ? result : []
      end
    end

    # Convert a nanosecond integer timestamp to an ISO 8601 string with nanosecond precision
    def self.nsec_to_iso(nsec)
      Time.at(nsec / 1_000_000_000, nsec % 1_000_000_000, :nsec).utc.strftime('%Y-%m-%dT%H:%M:%S.%9NZ')
    end

    # Execute a tsdb_lookup query against a single db_shard.
    # This contains the original ASOF JOIN logic for items all on the same QuestDB instance.
    # When flatten is true a single row result is returned as a flat array rather than an array of rows.
    # When inclusive is true a query without an end_time returns the last row at or before start_time.
    # When with_time is true each row ends with its packet time in nanoseconds.
    def self.tsdb_lookup_single_db_shard(items, start_time:, end_time: nil, scope: "DEFAULT", db_shard: 0, flatten: true, inclusive: false, with_time: false)
      tables = {}
      names = []
      nil_count = 0
      packet_cache = {}
      item_types = {}
      calculated_items = {}
      needed_timestamps = {}
      current_position = 0
      # Columns with the same name in different tables come back renamed by QuestDB
      # (e.g. VALUE and VALUE_2) so alias every column and map it back when decoding
      aliases = {}
      add_column = lambda do |col_name|
        alias_name = "__col#{aliases.length}"
        aliases[alias_name] = col_name
        names << "\"#{col_name}\" as #{alias_name}"
      end

      items.each do |item|
        target_name, packet_name, orig_item_name, value_type, limits = item
        if orig_item_name.nil?
          names << "PACKET_TIMESECONDS as __nil#{nil_count}"
          nil_count += 1
          current_position += 1
          next
        end

        cache_key = [target_name, packet_name]
        unless packet_cache.key?(cache_key)
          packet_cache[cache_key] = fetch_packet_def(target_name, packet_name, scope: scope)
        end

        packet_def = packet_cache[cache_key]
        # Check the definitions since QuestDB rejects an unknown table or column with an SQL error.
        # Check the packet before the timestamp items since they need its table too.
        raise "Packet '#{target_name} #{packet_name}' does not exist" unless packet_def

        table_name = sanitize_table_name(target_name, packet_name, scope: scope)
        tables[table_name] = 1
        index = tables.find_index {|k,_v| k == table_name }

        if STORED_TIMESTAMP_ITEMS.include?(orig_item_name)
          add_column.call("T#{index}.#{orig_item_name}")
          current_position += 1
          next
        end

        if TIMESTAMP_ITEMS.key?(orig_item_name)
          ts_info = TIMESTAMP_ITEMS[orig_item_name]
          calculated_items[current_position] = {
            source: ts_info[:source],
            format: ts_info[:format],
            table_index: index
          }
          needed_timestamps[index] ||= Set.new
          needed_timestamps[index] << ts_info[:source]
          current_position += 1
          next
        end

        safe_item_name = sanitize_column_name(orig_item_name)
        item_def = find_item_def(packet_def, orig_item_name)
        raise "Item '#{target_name} #{packet_name} #{orig_item_name}' does not exist" unless item_def

        suffix = column_suffix_for_value_type(value_type)
        col_name = "T#{index}.#{safe_item_name}#{suffix}"
        add_column.call(col_name)
        item_types[col_name] = resolve_item_type(item_def, value_type)
        current_position += 1
        if limits
          add_column.call("T#{index}.#{safe_item_name}__L")
        end
      end

      # Every item in this db_shard is a placeholder so there's no table to query.
      # Return no results and let tsdb_lookup fill these positions with [nil, nil]
      # when it merges the db_shards (an all placeholder lookup returns before this)
      return {} if tables.empty?

      # Add needed timestamp columns to the SELECT for calculated items
      needed_timestamps.each do |table_index, ts_columns|
        ts_columns.each do |ts_col|
          names << "T#{table_index}.#{ts_col} as T#{table_index}___ts_#{ts_col}"
        end
      end
      names << "cast(T0.PACKET_TIMESECONDS as long) as __time" if with_time

      # Build the SQL query
      query = "SELECT #{names.join(", ")} FROM "
      tables.each_with_index do |(table_name, _), index|
        if index == 0
          query += "\"#{table_name}\" as T#{index} "
        else
          query += "ASOF JOIN \"#{table_name}\" as T#{index} "
        end
      end
      query_params = []
      if start_time && !end_time
        query += "WHERE T0.PACKET_TIMESECONDS #{inclusive ? '<=' : '<'} $1 LIMIT -1"
        query_params << start_time
      elsif start_time && end_time
        query += "WHERE T0.PACKET_TIMESECONDS >= $1 AND T0.PACKET_TIMESECONDS < $2"
        query_params << start_time
        query_params << end_time
      end

      result = query_with_retry(query, params: query_params, label: "tsdb_lookup", db_shard: db_shard)
      if result.nil? or result.ntuples == 0
        return {}
      end

      data = []
      result.each_with_index do |tuples, row_num|
        data[row_num] ||= []
        row_index = 0
        row_timestamps = {}
        tuples.each do |tuple|
          col_name = aliases.fetch(tuple[0], tuple[0])
          col_value = tuple[1]
          if col_name.include?("__L")
            data[row_num][row_index - 1][1] = col_value
          elsif col_name =~ /^__nil/
            data[row_num][row_index] = [nil, nil]
            row_index += 1
          elsif col_name == '__time'
            data[row_num][row_index] = [Integer(col_value), nil]
            row_index += 1
          elsif col_name =~ /^T(\d+)___ts_(.+)$/
            table_idx = $1.to_i
            ts_source = $2
            row_timestamps["T#{table_idx}.#{ts_source}"] = col_value
          elsif col_name.end_with?('.PACKET_TIMESECONDS', '.RECEIVED_TIMESECONDS') || col_name == 'PACKET_TIMESECONDS' || col_name == 'RECEIVED_TIMESECONDS'
            ts_utc = coerce_to_utc(col_value)
            seconds_value = format_timestamp(ts_utc, :seconds)
            data[row_num][row_index] = [seconds_value, nil]
            row_index += 1
            if col_name.include?('.')
              row_timestamps[col_name] = col_value
            else
              row_timestamps["T0.#{col_name}"] = col_value
            end
          else
            type_info = item_types[col_name]
            unless type_info
              tables.length.times do |i|
                prefixed_name = "T#{i}.#{col_name}"
                type_info = item_types[prefixed_name]
                break if type_info
              end
              type_info ||= {}
            end
            decoded_value = decode_value(
              col_value,
              data_type: type_info['data_type'],
              array_size: type_info['array_size']
            )
            data[row_num][row_index] = [decoded_value, nil]
            row_index += 1
          end
        end

        calculated_items.keys.sort.each do |position|
          calc_info = calculated_items[position]
          ts_key = "T#{calc_info[:table_index]}.#{calc_info[:source]}"
          ts_value = row_timestamps[ts_key]
          ts_utc = coerce_to_utc(ts_value)
          calculated_value = format_timestamp(ts_utc, calc_info[:format])
          data[row_num].insert(position, [calculated_value, nil])
        end
      end
      if flatten and result.ntuples == 1
        data = data[0]
      end
      data
    end
  end
end
