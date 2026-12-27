# encoding: ascii-8bit

# Copyright 2026 OpenC3, Inc.
# All Rights Reserved
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
# See LICENSE.md for more details.
#
# This file may also be used under the terms of a commercial license
# if purchased from OpenC3, Inc.

require "spec_helper"
require "openc3/utilities/questdb_client"

module OpenC3
  describe QuestDBClient, no_ext: true do
    describe "tsdb_lookup" do
      it "returns a row of nils when every item is a placeholder" do
        # get_tlm_available returns nil for items which don't exist, which arrive
        # here as [nil, nil, nil, nil, nil]. There's no table to query so the values
        # come back nil rather than building a query with no FROM clause.
        items = Array.new(3) { Array.new(5) }
        expect(QuestDBClient.tsdb_lookup(items, start_time: "2026-09-13T00:00:00Z", end_time: "2026-09-13T01:00:00Z")).to eq([[nil, nil], [nil, nil], [nil, nil]])
      end

      it "returns a row of nils for a placeholder without an end_time" do
        expect(QuestDBClient.tsdb_lookup([Array.new(5)], start_time: "2026-09-13T00:00:00Z")).to eq([[nil, nil]])
      end

      it "returns a list of rows for placeholders when not flattening" do
        expect(QuestDBClient.tsdb_lookup([Array.new(5)], start_time: "2026-09-13T00:00:00Z", flatten: false)).to eq([[[nil, nil]]])
      end

      it "passes flatten to a single db_shard lookup" do
        allow(QuestDBClient).to receive(:tsdb_lookup_single_db_shard).and_return([[[1.0, nil]]])
        QuestDBClient.tsdb_lookup([["INST", "HEALTH_STATUS", "TEMP1", "CONVERTED", nil]], start_time: "2026-09-13T00:00:00Z", flatten: false)
        expect(QuestDBClient).to have_received(:tsdb_lookup_single_db_shard).with(anything, hash_including(flatten: false))
      end

      it "raises for an item which doesn't exist without querying" do
        allow(QuestDBClient).to receive(:db_shard_for_target).and_return(0)
        allow(QuestDBClient).to receive(:fetch_packet_def).and_return({ 'items' => [{ 'name' => 'TEMP1' }] })
        expect(QuestDBClient).not_to receive(:query_with_retry)
        items = [["INST", "HEALTH_STATUS", "TEMP1", "CONVERTED", nil], ["INST", "HEALTH_STATUS", "TEMP1X", "CONVERTED", nil]]
        expect { QuestDBClient.tsdb_lookup(items, start_time: "2026-09-13T00:00:00Z") }.to raise_error(RuntimeError, "Item 'INST HEALTH_STATUS TEMP1X' does not exist")
      end

      it "raises for a packet which doesn't exist without querying" do
        allow(QuestDBClient).to receive(:db_shard_for_target).and_return(0)
        allow(TargetModel).to receive(:packet).and_raise(RuntimeError, "Packet definition 'INST BOGUS' does not exist")
        expect(QuestDBClient).not_to receive(:query_with_retry)
        items = [["INST", "BOGUS", "TEMP1", "CONVERTED", nil]]
        expect { QuestDBClient.tsdb_lookup(items, start_time: "2026-09-13T00:00:00Z") }.to raise_error(RuntimeError, "Packet 'INST BOGUS' does not exist")
      end

      # Stored and calculated timestamp items are handled separately from other items
      ["PACKET_TIMESECONDS", "RECEIVED_TIMEFORMATTED"].each do |item_name|
        it "raises for a packet which doesn't exist with #{item_name} without querying" do
          allow(QuestDBClient).to receive(:db_shard_for_target).and_return(0)
          allow(TargetModel).to receive(:packet).and_raise(RuntimeError, "Packet definition 'INST BOGUS' does not exist")
          expect(QuestDBClient).not_to receive(:query_with_retry)
          items = [["INST", "BOGUS", item_name, "RAW", nil]]
          expect { QuestDBClient.tsdb_lookup(items, start_time: "2026-09-13T00:00:00Z") }.to raise_error(RuntimeError, "Packet 'INST BOGUS' does not exist")
        end
      end

      it "queries the items which exist and the timestamp items" do
        allow(QuestDBClient).to receive(:db_shard_for_target).and_return(0)
        allow(QuestDBClient).to receive(:fetch_packet_def).and_return({ 'items' => [{ 'name' => 'TEMP1' }] })
        allow(QuestDBClient).to receive(:query_with_retry).and_return(double("PG::Result", ntuples: 0))
        items = [
          ["INST", "HEALTH_STATUS", "TEMP1", "CONVERTED", nil],
          ["INST", "HEALTH_STATUS", "PACKET_TIMESECONDS", "RAW", nil],
          ["INST", "HEALTH_STATUS", "RECEIVED_TIMEFORMATTED", "RAW", nil],
        ]
        expect(QuestDBClient.tsdb_lookup(items, start_time: "2026-09-13T00:00:00Z")).to eq({})
        expect(QuestDBClient).to have_received(:query_with_retry).with(include('"T0.TEMP1__C"'), params: ["2026-09-13T00:00:00Z"], label: "tsdb_lookup", db_shard: 0)
      end

      context "with items across db_shards" do
        # Base time for the db_shard tests. Table times are in seconds after it.
        let(:base_ns) { 1_789_257_600_000_000_000 } # 2026-09-13T00:00:00Z
        # Target name => db_shard
        let(:db_shards) { { "INST" => 0, "INST2" => 1 } }
        # [target_name, packet_name] => [[seconds, { item_name => value }]]
        let(:tables) do
          {
            ["INST", "HEALTH_STATUS"] => [[10, { "TEMP1" => 1, "TEMP2" => 2 }], [30, { "TEMP1" => 3, "TEMP2" => 4 }], [50, { "TEMP1" => 5, "TEMP2" => 6 }]],
            ["INST2", "HEALTH_STATUS"] => [[20, { "TEMP1" => 20 }], [30, { "TEMP1" => 30 }], [40, { "TEMP1" => 40 }], [60, { "TEMP1" => 60 }]],
            # Only a row before the start of the range lookups
            ["INST2", "EARLY"] => [[0, { "TEMP1" => 0 }]],
            # A row between the last two INST2 HEALTH_STATUS rows in the range lookups
            ["INST2", "LATER"] => [[45, { "TEMP1" => 45 }]],
          }
        end

        before(:each) do
          allow(QuestDBClient).to receive(:db_shard_for_target) { |target_name, **| db_shards.fetch(target_name, 0) }
          @queries = []
          allow(QuestDBClient).to receive(:tsdb_lookup_single_db_shard) { |items, **kwargs| fake_single_db_shard(items, **kwargs) }
        end

        def iso(seconds)
          QuestDBClient.nsec_to_iso(base_ns + (seconds * 1_000_000_000))
        end

        def iso_to_nsec(value)
          seconds, fraction = value.delete_suffix("Z").split(".")
          (Time.strptime("#{seconds}Z", "%Y-%m-%dT%H:%M:%S%z").to_i * 1_000_000_000) + fraction.ljust(9, "0").to_i
        end

        def table_rows(target_name, packet_name)
          tables.fetch([target_name, packet_name]).map { |seconds, values| [base_ns + (seconds * 1_000_000_000), values] }
        end

        # Stands in for one QuestDB query: the first packet (T0) is filtered by time and
        # every other packet is ASOF JOINed to it, using its last row at or before each T0 row
        def fake_single_db_shard(items, start_time:, end_time: nil, db_shard: 0, flatten: true, inclusive: false, with_time: false, **)
          expect(flatten).to be false
          @queries << [db_shard, items.map { |item| item[1] }]
          real_items = items.select { |item| item[2] }
          real_items.each { |item| expect(db_shards[item[0]]).to eq(db_shard), "#{item[0]} queried on db_shard #{db_shard}" }
          start = iso_to_nsec(start_time)
          rows = table_rows(real_items[0][0], real_items[0][1])
          if end_time
            rows = rows.select { |time, _| time >= start and time < iso_to_nsec(end_time) }
          else
            rows = rows.select { |time, _| time < start or (inclusive and time == start) }.last(1)
          end

          result = rows.map do |time, _|
            row = items.map do |item|
              next [nil, nil] unless item[2]
              next [time / 1_000_000_000.0, nil] if item[2] == "PACKET_TIMESECONDS"

              joined = table_rows(item[0], item[1]).select { |joined_time, _| joined_time <= time }
              [joined.empty? ? nil : joined[-1][1][item[2]], nil]
            end
            row << [time, nil] if with_time
            row
          end
          result.empty? ? {} : result
        end

        # Items are "TARGET PACKET ITEM", or "TARGET PACKET" for a placeholder
        def lookup(items, start, finish = nil, flatten: true)
          items = items.map do |item|
            parts = item.split
            parts.length == 3 ? parts + ["CONVERTED", nil] : parts + [nil, nil, nil]
          end
          QuestDBClient.tsdb_lookup(items, start_time: iso(start), end_time: finish && iso(finish), flatten: flatten)
        end

        it "uses the single db_shard fast path" do
          items = [["INST", "HEALTH_STATUS", "TEMP1", "CONVERTED", nil], ["INST", "HEALTH_STATUS", "TEMP2", "CONVERTED", nil]]
          allow(QuestDBClient).to receive(:tsdb_lookup_single_db_shard).and_return("result")
          expect(QuestDBClient.tsdb_lookup(items, start_time: iso(0), scope: "OTHER")).to eq("result")
          expect(QuestDBClient).to have_received(:tsdb_lookup_single_db_shard).once.with(items, hash_including(db_shard: 0, scope: "OTHER"))
        end

        it "aligns the other db_shards to the first item's db_shard by packet time" do
          expected = [
            # No INST2 row at or before 10 seconds
            [[1, nil], [nil, nil], [2, nil]],
            # The INST2 row at the same time
            [[3, nil], [30, nil], [4, nil]],
            # The last INST2 row before 50 seconds and never the later 60 second row
            [[5, nil], [40, nil], [6, nil]],
          ]
          expect(lookup(["INST HEALTH_STATUS TEMP1", "INST2 HEALTH_STATUS TEMP1", "INST HEALTH_STATUS TEMP2"], 5, 55)).to eq(expected)
        end

        it "drives the rows from the db_shard of the first item" do
          expected = [[[20, nil], [1, nil]], [[30, nil], [3, nil]], [[40, nil], [3, nil]]]
          expect(lookup(["INST2 HEALTH_STATUS TEMP1", "INST HEALTH_STATUS TEMP1"], 5, 55)).to eq(expected)
        end

        it "carries forward a row before start_time" do
          expected = [[[1, nil], [0, nil]], [[3, nil], [0, nil]], [[5, nil], [0, nil]]]
          expect(lookup(["INST HEALTH_STATUS TEMP1", "INST2 EARLY TEMP1"], 5, 55)).to eq(expected)
        end

        it "aligns each packet on a db_shard independently" do
          items = ["INST HEALTH_STATUS TEMP1", "INST2 HEALTH_STATUS TEMP1", "INST2 LATER TEMP1"]
          # INST2 LATER is aligned to INST at 50 seconds, not INST2 HEALTH_STATUS at 40 seconds
          expected = [
            [[1, nil], [nil, nil], [nil, nil]],
            [[3, nil], [30, nil], [nil, nil]],
            [[5, nil], [40, nil], [45, nil]],
          ]
          expect(lookup(items, 5, 55)).to eq(expected)
          expect(lookup(items, 55)).to eq([[5, nil], [40, nil], [45, nil]])
          # Each packet on another db_shard is queried on its own
          expect(@queries.select { |db_shard, _| db_shard == 1 }.map(&:last).uniq).to contain_exactly(["HEALTH_STATUS"], ["LATER"])
        end

        it "returns the last row at or before the driving row" do
          # INST drives at 50 seconds so INST2 returns its 40 second row, not its 60 second row
          expect(lookup(["INST HEALTH_STATUS TEMP1", "INST2 HEALTH_STATUS TEMP1"], 70)).to eq([[5, nil], [40, nil]])
          # Including a row at the same time as the driving row
          expect(lookup(["INST HEALTH_STATUS TEMP1", "INST2 HEALTH_STATUS TEMP1"], 31)).to eq([[3, nil], [30, nil]])
        end

        it "returns a single row as a flat array" do
          expect(lookup(["INST HEALTH_STATUS TEMP1", "INST2 HEALTH_STATUS TEMP1"], 25, 35)).to eq([[3, nil], [30, nil]])
        end

        it "keeps a single row as a list of rows when not flattening" do
          expect(lookup(["INST HEALTH_STATUS TEMP1", "INST2 HEALTH_STATUS TEMP1"], 25, 35, flatten: false)).to eq([[[3, nil], [30, nil]]])
        end

        it "fills another db_shard with no rows with nils" do
          expect(lookup(["INST HEALTH_STATUS TEMP1", "INST2 HEALTH_STATUS TEMP1"], 5, 15)).to eq([[1, nil], [nil, nil]])
        end

        it "returns empty when the db_shard of the first item has no rows" do
          expect(lookup(["INST HEALTH_STATUS TEMP1", "INST2 HEALTH_STATUS TEMP1"], 55, 58)).to eq({})
          expect(lookup(["INST HEALTH_STATUS TEMP1", "INST2 HEALTH_STATUS TEMP1"], 5)).to eq({})
        end

        it "doesn't query a db_shard with only placeholders" do
          expect(lookup(["INST2 HEALTH_STATUS", "INST HEALTH_STATUS TEMP1", "INST2 LATER"], 25, 35)).to eq([[nil, nil], [3, nil], [nil, nil]])
          expect(@queries).to eq([[0, ["HEALTH_STATUS"]]])
        end

        it "doesn't query the placeholders on another db_shard" do
          expect(lookup(["INST HEALTH_STATUS TEMP1", "INST2 HEALTH_STATUS TEMP1", "INST2 LATER"], 25, 35)).to eq([[3, nil], [30, nil], [nil, nil]])
          expect(@queries).not_to include([1, ["LATER"]])
        end
      end
    end

    describe "query_with_retry" do
      let(:conn) { double("PG::Connection") }

      before(:each) do
        allow(QuestDBClient).to receive(:connection).and_return(conn)
        allow(QuestDBClient).to receive(:disconnect)
        allow(QuestDBClient).to receive(:sleep)
      end

      it "reconnects and retries a connection error" do
        calls = 0
        allow(conn).to receive(:exec) do
          calls += 1
          raise PG::ConnectionBad, "server closed the connection unexpectedly" if calls == 1

          "result"
        end
        expect(QuestDBClient.query_with_retry("SELECT 1", db_shard: 2)).to eq("result")
        expect(QuestDBClient).to have_received(:connection).with(db_shard: 2).twice
        expect(QuestDBClient).to have_received(:disconnect).once.with(db_shard: 2)
      end

      it "raises a connection error after the last retry" do
        allow(conn).to receive(:exec).and_raise(PG::UnableToSend, "no connection to the server")
        expect { QuestDBClient.query_with_retry("SELECT 1", max_retries: 3, label: "test", db_shard: 2) }.to raise_error(QuestDBClient::QuestDBError, "Error querying TSDB (test): no connection to the server")
        expect(conn).to have_received(:exec).exactly(3).times
        # The broken connection is dropped after the last attempt too
        expect(QuestDBClient).to have_received(:disconnect).exactly(3).times.with(db_shard: 2)
      end

      it "raises a query error without retrying" do
        # QuestDB rejects an unknown column with a server error
        allow(conn).to receive(:exec_params).and_raise(PG::ServerError, "Invalid column: T0.TEMP1X__C")
        expect(Logger).not_to receive(:warn)
        expect { QuestDBClient.query_with_retry("SELECT T0.TEMP1X__C", params: [1], label: "tsdb_lookup", db_shard: 2) }.to raise_error(QuestDBClient::QuestDBError, "Error querying TSDB (tsdb_lookup): Invalid column: T0.TEMP1X__C")
        expect(conn).to have_received(:exec_params).once
        expect(QuestDBClient).to have_received(:disconnect).once.with(db_shard: 2)
        expect(QuestDBClient).not_to have_received(:sleep)
      end
    end

    describe "tlm_packets_with_tables" do
      it "returns the packets with a table queried by db_shard" do
        allow(QuestDBClient).to receive(:db_shard_for_target) { |target_name, **| target_name == "INST2" ? 1 : 0 }
        tables = { 0 => Set["DEFAULT__TLM__INST__HEALTH_STATUS"], 1 => Set["DEFAULT__TLM__INST2__ADCS"] }
        expect(QuestDBClient).to receive(:table_names).twice { |db_shard:| tables[db_shard] }
        packets = [["INST", "HEALTH_STATUS"], ["INST", "PARAMS"], ["INST2", "ADCS"]]
        expect(QuestDBClient.tlm_packets_with_tables(packets)).to eql(Set[["INST", "HEALTH_STATUS"], ["INST2", "ADCS"]])
      end

      it "assumes all the packets have a table if the table names can't be fetched" do
        allow(QuestDBClient).to receive(:db_shard_for_target).and_return(0)
        allow(QuestDBClient).to receive(:table_names).and_return(nil)
        packets = [["INST", "HEALTH_STATUS"], ["INST", "PARAMS"]]
        expect(QuestDBClient.tlm_packets_with_tables(packets)).to eql(Set.new(packets))
      end

      it "doesn't query without packets" do
        expect(QuestDBClient).not_to receive(:table_names)
        expect(QuestDBClient.tlm_packets_with_tables([])).to eql(Set.new)
      end
    end

    describe "table_names" do
      it "returns the upcased table names" do
        result = double("PG::Result", values: [["DEFAULT__TLM__INST__PARAMS"], ["default__cmd__inst__collect"]])
        allow(QuestDBClient).to receive(:query_with_retry).and_return(result)
        expect(QuestDBClient.table_names).to eql(Set['DEFAULT__TLM__INST__PARAMS', 'DEFAULT__CMD__INST__COLLECT'])
      end

      it "returns nil if the tables cannot be queried" do
        allow(QuestDBClient).to receive(:query_with_retry).and_raise(QuestDBClient::QuestDBError.new("down"))
        expect(QuestDBClient.table_names).to be_nil
      end
    end

    describe "numeric_column_type?" do
      it "returns true for aggregatable numeric types (case-insensitive)" do
        ['BYTE', 'SHORT', 'INT', 'LONG', 'FLOAT', 'DOUBLE', 'double', 'float'].each do |type|
          expect(QuestDBClient.numeric_column_type?(type)).to be true
        end
      end

      it "returns false for non-numeric types and nil" do
        ['VARCHAR', 'SYMBOL', 'STRING', 'BOOLEAN', 'TIMESTAMP', nil].each do |type|
          expect(QuestDBClient.numeric_column_type?(type)).to be false
        end
      end
    end

    describe "build_aggregation_selects" do
      it "aggregates the raw column for RAW value type" do
        selects, mapping = QuestDBClient.build_aggregation_selects("TEMP1", :RAW)
        expect(selects).to eq([
          'min("TEMP1") as "TEMP1__N"',
          'max("TEMP1") as "TEMP1__X"',
          'avg("TEMP1") as "TEMP1__A"',
          'stddev("TEMP1") as "TEMP1__S"',
        ])
        expect(mapping["TEMP1__N"]).to eq(["TEMP1", :MIN, :RAW])
      end

      it "aggregates the __C column for CONVERTED value type" do
        selects, mapping = QuestDBClient.build_aggregation_selects("TEMP1", :CONVERTED)
        expect(selects).to eq([
          'min("TEMP1__C") as "TEMP1__CN"',
          'max("TEMP1__C") as "TEMP1__CX"',
          'avg("TEMP1__C") as "TEMP1__CA"',
          'stddev("TEMP1__C") as "TEMP1__CS"',
        ])
        expect(mapping["TEMP1__CN"]).to eq(["TEMP1", :MIN, :CONVERTED])
      end

      it "aggregates the __C column when it exists and is numeric" do
        existing = { "TEMP1" => "FLOAT", "TEMP1__C" => "DOUBLE", "TEMP1__F" => "VARCHAR" }
        selects, = QuestDBClient.build_aggregation_selects("TEMP1", :CONVERTED, existing_columns: existing)
        expect(selects.first).to eq('min("TEMP1__C") as "TEMP1__CN"')
      end

      # Items without a read_conversion (e.g. POSPROGRESS, which only has a format
      # string) have no __C column in the table. CONVERTED reduced queries must fall
      # back to the raw column rather than referencing a non-existent __C column.
      it "falls back to the raw column when the __C column does not exist" do
        existing = { "POSPROGRESS" => "FLOAT", "POSPROGRESS__F" => "VARCHAR" }
        selects, mapping = QuestDBClient.build_aggregation_selects("POSPROGRESS", :CONVERTED, existing_columns: existing)
        expect(selects).to eq([
          'min("POSPROGRESS") as "POSPROGRESS__CN"',
          'max("POSPROGRESS") as "POSPROGRESS__CX"',
          'avg("POSPROGRESS") as "POSPROGRESS__CA"',
          'stddev("POSPROGRESS") as "POSPROGRESS__CS"',
        ])
        # The mapping value type stays CONVERTED so the requested object still matches.
        expect(mapping["POSPROGRESS__CN"]).to eq(["POSPROGRESS", :MIN, :CONVERTED])
      end

      # States items store their converted value as a VARCHAR string, which can't be
      # aggregated with min/max/avg/stddev. Fall back to the raw (numeric) column.
      it "falls back to the raw column when the __C column is non-numeric (states VARCHAR)" do
        existing = { "MODE" => "INT", "MODE__C" => "VARCHAR" }
        selects, = QuestDBClient.build_aggregation_selects("MODE", :CONVERTED, existing_columns: existing)
        expect(selects.first).to eq('min("MODE") as "MODE__CN"')
      end

      it "uses the original item name in the mapping when provided" do
        selects, mapping = QuestDBClient.build_aggregation_selects("ARY", :RAW, item_name: "ARY[0]")
        expect(selects.first).to eq('min("ARY") as "ARY__N"')
        expect(mapping["ARY__N"]).to eq(["ARY[0]", :MIN, :RAW])
      end

      it "raises for FORMATTED value type since strings cannot be aggregated" do
        expect { QuestDBClient.build_aggregation_selects("STR", :FORMATTED) }
          .to raise_error(QuestDBClient::QuestDBError, /Unsupported value type/)
      end
    end

    describe "build_packet_reduced_selects" do
      let(:packet_def) do
        {
          "items" => [
            { "name" => "TEMP1", "data_type" => "FLOAT" },
            { "name" => "POSPROGRESS", "data_type" => "FLOAT" },
            { "name" => "LABEL", "data_type" => "STRING" }, # skipped, can't aggregate
          ],
        }
      end

      it "builds aggregations for numeric items and skips strings" do
        selects, has_items = QuestDBClient.build_packet_reduced_selects(packet_def, :RAW)
        expect(has_items).to be true
        expect(selects.first).to eq(QuestDBClient::TIMESTAMP_SELECT)
        expect(selects).to include('avg("TEMP1") as "TEMP1__A"')
        expect(selects).to include('avg("POSPROGRESS") as "POSPROGRESS__A"')
        expect(selects.join).to_not include("LABEL")
      end

      it "falls back to raw columns for CONVERTED when no numeric __C column exists" do
        existing = { "TEMP1" => "FLOAT", "TEMP1__C" => "DOUBLE", "POSPROGRESS" => "FLOAT" }
        selects, = QuestDBClient.build_packet_reduced_selects(packet_def, :CONVERTED, existing_columns: existing)
        # TEMP1 has a numeric __C column, POSPROGRESS does not
        expect(selects).to include('avg("TEMP1__C") as "TEMP1__CA"')
        expect(selects).to include('avg("POSPROGRESS") as "POSPROGRESS__CA"')
      end

      it "returns no items for an empty packet definition" do
        selects, has_items = QuestDBClient.build_packet_reduced_selects(nil, :RAW)
        expect(has_items).to be false
        expect(selects).to eq([QuestDBClient::TIMESTAMP_SELECT])
      end

      it "buckets by received time for the RECEIVED time type" do
        selects, = QuestDBClient.build_packet_reduced_selects(packet_def, :RAW, time_type: :RECEIVED)
        expect(selects.first).to eq('CAST(RECEIVED_TIMESECONDS AS LONG) as RECEIVED_TIMESECONDS')
      end
    end

    describe "time_type queries" do
      it "filters on PACKET_TIMESECONDS by default" do
        expect(QuestDBClient.time_where_clause(1, 2)).to eq(" WHERE PACKET_TIMESECONDS >= 1 AND PACKET_TIMESECONDS < 2")
        expect(QuestDBClient.timestamp_select(:PACKET)).to eq(QuestDBClient::TIMESTAMP_SELECT)
      end

      it "filters on RECEIVED_TIMESECONDS for the RECEIVED time type" do
        expect(QuestDBClient.time_where_clause(1, 2, prefix: 'T0.', time_type: :RECEIVED)).to eq(" WHERE T0.RECEIVED_TIMESECONDS >= 1 AND T0.RECEIVED_TIMESECONDS < 2")
        expect(QuestDBClient.time_where_clause(1, nil, time_type: :RECEIVED)).to eq(" WHERE RECEIVED_TIMESECONDS >= 1")
      end

      it "builds an unsorted item query by packet time" do
        query = QuestDBClient.build_item_columns_query("TBL", ['"TEMP1"'], 1, 2)
        expect(query).to eq('SELECT "TEMP1", CAST(PACKET_TIMESECONDS AS LONG) as PACKET_TIMESECONDS, COSMOS_EXTRA FROM "TBL" WHERE PACKET_TIMESECONDS >= 1 AND PACKET_TIMESECONDS < 2')
      end

      it "builds an item query filtered and sorted by received time" do
        query = QuestDBClient.build_item_columns_query("TBL", ['"TEMP1"'], 1, 2, time_type: :RECEIVED)
        expect(query).to eq('SELECT "TEMP1", CAST(PACKET_TIMESECONDS AS LONG) as PACKET_TIMESECONDS, CAST(RECEIVED_TIMESECONDS AS LONG) as "__rx_time_ns", COSMOS_EXTRA FROM "TBL" WHERE RECEIVED_TIMESECONDS >= 1 AND RECEIVED_TIMESECONDS < 2 ORDER BY RECEIVED_TIMESECONDS, PACKET_TIMESECONDS')
      end

      it "builds a packet query filtered and sorted by received time" do
        expect(QuestDBClient.build_packet_query("TBL", 1, 2)).to_not include("ORDER BY")
        query = QuestDBClient.build_packet_query("TBL", 1, 2, time_type: :RECEIVED)
        expect(query).to end_with('FROM "TBL" WHERE RECEIVED_TIMESECONDS >= 1 AND RECEIVED_TIMESECONDS < 2 ORDER BY RECEIVED_TIMESECONDS, PACKET_TIMESECONDS')
      end

      it "builds a reduced query by packet time" do
        query = QuestDBClient.build_reduced_query("TBL", [QuestDBClient::TIMESTAMP_SELECT, 'avg("TEMP1") as "TEMP1__A"'], 1, 2, '1m')
        expect(query).to eq('SELECT CAST(PACKET_TIMESECONDS AS LONG) as PACKET_TIMESECONDS, avg("TEMP1") as "TEMP1__A" FROM "TBL" WHERE PACKET_TIMESECONDS >= 1 AND PACKET_TIMESECONDS < 2 SAMPLE BY 1m ALIGN TO CALENDAR ORDER BY PACKET_TIMESECONDS')
      end

      it "builds a reduced query sampled by received time" do
        selects = [QuestDBClient.timestamp_select(:RECEIVED), 'avg("TEMP1") as "TEMP1__A"']
        query = QuestDBClient.build_reduced_query("TBL", selects, 1, 2, '1h', time_type: :RECEIVED)
        expect(query).to eq('SELECT CAST(RECEIVED_TIMESECONDS AS LONG) as RECEIVED_TIMESECONDS, avg("TEMP1") as "TEMP1__A" FROM (SELECT * FROM "TBL" WHERE RECEIVED_TIMESECONDS >= 1 AND RECEIVED_TIMESECONDS < 2 ORDER BY RECEIVED_TIMESECONDS) timestamp(RECEIVED_TIMESECONDS) SAMPLE BY 1h ALIGN TO CALENDAR ORDER BY RECEIVED_TIMESECONDS')
      end

      it "checks for data in the received time range" do
        result = double("result", ntuples: 1)
        allow(QuestDBClient).to receive(:query_with_retry).and_return(result)
        expect(QuestDBClient.table_has_data?("TBL", 1, 2, db_shard: 1, time_type: :RECEIVED)).to be true
        expect(QuestDBClient).to have_received(:query_with_retry).with('SELECT 1 FROM "TBL" WHERE RECEIVED_TIMESECONDS >= 1 AND RECEIVED_TIMESECONDS < 2 LIMIT 1', max_retries: 1, label: "table_has_data", db_shard: 1)
      end

      it "limits received time queries to the packet time bounds" do
        expect(QuestDBClient.time_where_clause(1, 2, time_type: :RECEIVED, packet_bounds: [10, 20])).to eq(" WHERE RECEIVED_TIMESECONDS >= 1 AND RECEIVED_TIMESECONDS < 2 AND PACKET_TIMESECONDS >= 10 AND PACKET_TIMESECONDS <= 20")
        expect(QuestDBClient.time_where_clause(1, nil, time_type: :RECEIVED, packet_bounds: [10, nil])).to eq(" WHERE RECEIVED_TIMESECONDS >= 1 AND PACKET_TIMESECONDS >= 10")
        # Packet time queries already filter on the designated timestamp
        expect(QuestDBClient.time_where_clause(1, 2, packet_bounds: [10, 20])).to eq(" WHERE PACKET_TIMESECONDS >= 1 AND PACKET_TIMESECONDS < 2")
        query = QuestDBClient.build_item_columns_query("TBL", ['"TEMP1"'], 1, 2, time_type: :RECEIVED, packet_bounds: [10, 20])
        expect(query).to end_with('WHERE RECEIVED_TIMESECONDS >= 1 AND RECEIVED_TIMESECONDS < 2 AND PACKET_TIMESECONDS >= 10 AND PACKET_TIMESECONDS <= 20 ORDER BY RECEIVED_TIMESECONDS, PACKET_TIMESECONDS')
        query = QuestDBClient.build_packet_query("TBL", 1, 2, time_type: :RECEIVED, packet_bounds: [10, 20])
        expect(query).to end_with('WHERE RECEIVED_TIMESECONDS >= 1 AND RECEIVED_TIMESECONDS < 2 AND PACKET_TIMESECONDS >= 10 AND PACKET_TIMESECONDS <= 20 ORDER BY RECEIVED_TIMESECONDS, PACKET_TIMESECONDS')
        query = QuestDBClient.build_reduced_query("TBL", [QuestDBClient.timestamp_select(:RECEIVED)], 1, 2, '1h', time_type: :RECEIVED, packet_bounds: [10, 20])
        expect(query).to include('(SELECT * FROM "TBL" WHERE RECEIVED_TIMESECONDS >= 1 AND RECEIVED_TIMESECONDS < 2 AND PACKET_TIMESECONDS >= 10 AND PACKET_TIMESECONDS <= 20 ORDER BY RECEIVED_TIMESECONDS)')
      end

      it "looks up the packet time bounds of the rows received in a range" do
        result = double("result", ntuples: 1)
        allow(result).to receive(:[]).with(0).and_return({ 'min_time' => '10', 'max_time' => '20' })
        allow(QuestDBClient).to receive(:query_with_retry).and_return(result)
        expect(QuestDBClient.packet_time_bounds("TBL", 1, 2, db_shard: 1)).to eq([10, 20])
        expect(QuestDBClient).to have_received(:query_with_retry).with('SELECT CAST(min(PACKET_TIMESECONDS) AS LONG) as min_time, CAST(max(PACKET_TIMESECONDS) AS LONG) as max_time FROM "TBL" WHERE RECEIVED_TIMESECONDS >= 1 AND RECEIVED_TIMESECONDS < 2', label: "packet_time_bounds", db_shard: 1)
      end

      it "returns nil packet time bounds when no rows were received in the range" do
        result = double("result", ntuples: 1)
        allow(result).to receive(:[]).with(0).and_return({ 'min_time' => nil, 'max_time' => nil })
        allow(QuestDBClient).to receive(:query_with_retry).and_return(result)
        expect(QuestDBClient.packet_time_bounds("TBL", 1, 2)).to be_nil
      end

      it "returns the requested time as __time from item rows" do
        meta = { item_keys: ['TEMP1'], item_types: [{ 'data_type' => 'FLOAT', 'array_size' => nil }], stored_timestamp_item_keys: {}, calculated_positions: {} }
        row = [["TEMP1", 1.5], ["PACKET_TIMESECONDS", 100], ["__rx_time_ns", 250], ["COSMOS_EXTRA", nil]]
        expect(QuestDBClient.decode_item_row(row, [0], meta)['__time']).to eq(100)
        entry = QuestDBClient.decode_item_row(row, [0], meta, time_type: :RECEIVED)
        expect(entry['__time']).to eq(250)
        expect(entry['TEMP1']).to eq(1.5)
      end

      it "returns the requested time as __time from packet rows" do
        row = [["TEMP1", 1.5], ["__pkt_time_ns", 100], ["__rx_time_ns", 250]]
        expect(QuestDBClient.decode_packet_row(row, :RAW, nil)['__time']).to eq(100)
        entry = QuestDBClient.decode_packet_row(row, :RAW, nil, time_type: :RECEIVED)
        expect(entry['__time']).to eq(250)
        # Both timestamps are still returned as items
        expect(entry['PACKET_TIMESECONDS']).to eq(100 / 1_000_000_000.0)
        expect(entry['RECEIVED_TIMESECONDS']).to eq(250 / 1_000_000_000.0)
      end

      it "selects the received time for item queries that include both times" do
        query = QuestDBClient.build_item_columns_query("TBL", ['"TEMP1"'], 1, 2, include_times: true)
        expect(query).to eq('SELECT "TEMP1", CAST(PACKET_TIMESECONDS AS LONG) as PACKET_TIMESECONDS, CAST(RECEIVED_TIMESECONDS AS LONG) as "__rx_time_ns", COSMOS_EXTRA FROM "TBL" WHERE PACKET_TIMESECONDS >= 1 AND PACKET_TIMESECONDS < 2')
        # Only selected once when also filtering by received time
        query = QuestDBClient.build_item_columns_query("TBL", ['"TEMP1"'], 1, 2, time_type: :RECEIVED, include_times: true)
        expect(query.scan('"__rx_time_ns"').length).to eq(1)
      end

      it "returns both times from item rows only when asked" do
        meta = { item_keys: ['TEMP1'], item_types: [{ 'data_type' => 'FLOAT', 'array_size' => nil }], stored_timestamp_item_keys: {}, calculated_positions: {} }
        row = [["TEMP1", 1.5], ["PACKET_TIMESECONDS", 100], ["__rx_time_ns", 250], ["COSMOS_EXTRA", nil]]
        entry = QuestDBClient.decode_item_row(row, [0], meta)
        expect(entry).to_not have_key('__packet_time')
        expect(entry).to_not have_key('__received_time')
        entry = QuestDBClient.decode_item_row(row, [0], meta, time_type: :RECEIVED, include_times: true)
        expect(entry['__time']).to eq(250)
        expect(entry['__packet_time']).to eq(100)
        expect(entry['__received_time']).to eq(250)
      end

      it "returns both times from packet rows only when asked" do
        row = [["TEMP1", 1.5], ["__pkt_time_ns", 100], ["__rx_time_ns", 250]]
        entry = QuestDBClient.decode_packet_row(row, :RAW, nil)
        expect(entry).to_not have_key('__packet_time')
        expect(entry).to_not have_key('__received_time')
        entry = QuestDBClient.decode_packet_row(row, :RAW, nil, include_times: true)
        expect(entry['__time']).to eq(100)
        expect(entry['__packet_time']).to eq(100)
        expect(entry['__received_time']).to eq(250)
      end

      it "decodes the received time bucket of reduced rows as __time" do
        entry = QuestDBClient.decode_reduced_row([["RECEIVED_TIMESECONDS", 60_000_000_000], ["TEMP1__A", 2.0]])
        expect(entry).to eq({ '__time' => 60_000_000_000, 'TEMP1__A' => 2.0 })
      end
    end

    describe "sampled queries" do
      it "builds a query for the lowest and highest values of each slice" do
        query = QuestDBClient.build_sampled_query("TBL", [["TEMP1__C", "DOUBLE"], ["COUNT", "INT"]], 1, 2, 300)
        expect(query).to eq(<<~SQL.split("\n").join(" "))
          SELECT last(time) as last_time, first(time) as first_time, count() as row_count,
          last(value0) as last0, min(value0) as min0, arg_min(time, value0) as min_time0, max(value0) as max0, arg_max(time, value0) as max_time0,
          last(value1) as last1, min(value1) as min1, arg_min(time, value1) as min_time1, max(value1) as max1, arg_max(time, value1) as max_time1
          FROM (SELECT PACKET_TIMESECONDS as slice, CAST(PACKET_TIMESECONDS AS LONG) as time,
          CASE WHEN abs("TEMP1__C") < 1.7976931348623153e+308 THEN "TEMP1__C" ELSE NULL END as value0, "COUNT" as value1
          FROM "TBL" WHERE PACKET_TIMESECONDS >= 1 AND PACKET_TIMESECONDS < 2) timestamp(slice) SAMPLE BY 300T ALIGN TO CALENDAR
        SQL
      end

      it "leaves out the values stored for inf, -inf and nan" do
        expect(QuestDBClient.finite_column("X", "FLOAT")).to eq('CASE WHEN abs("X") < 3.4028230607370965e+38 THEN "X" ELSE NULL END')
        expect(QuestDBClient.finite_column("X", "LONG")).to eq('"X"')
      end

      it "builds a query for the last row of each slice" do
        query = QuestDBClient.build_sampled_query("TBL", [["LATITUDE", "DOUBLE"]], 1, nil, 1000, sample_type: :LAST)
        expect(query).to eq(<<~SQL.split("\n").join(" "))
          SELECT last(time) as last_time, last(value0) as last0
          FROM (SELECT PACKET_TIMESECONDS as slice, CAST(PACKET_TIMESECONDS AS LONG) as time, "LATITUDE" as value0
          FROM "TBL" WHERE PACKET_TIMESECONDS >= 1) timestamp(slice) SAMPLE BY 1000T ALIGN TO CALENDAR
        SQL
      end

      let(:row) do
        { 'first_time' => 100, 'last_time' => 200, 'row_count' => 5,
          'min0' => 1.0, 'min_time0' => 180, 'max0' => 9.0, 'max_time0' => 120, 'last0' => 4.0,
          'min1' => -3, 'min_time1' => 110, 'max1' => 3, 'max_time1' => 190, 'last1' => 0 }
      end

      it "returns the lowest and highest values in the order they happened" do
        low_and_high = [
          { '__type' => 'ITEMS', '__time' => 100, 'A' => 9.0, 'B' => -3 },
          { '__type' => 'ITEMS', '__time' => 200, 'A' => 1.0, 'B' => 3 }
        ]
        expect(QuestDBClient.decode_sampled_row(row, ['A', 'B'])).to eq(low_and_high)
      end

      it "adds the last values of the newest slice" do
        entries = QuestDBClient.decode_sampled_row(row, ['A', 'B'], newest: true)
        expect(entries.map { |entry| entry['__time'] }).to eq([100, 150, 200])
        expect(entries.map { |entry| entry['A'] }).to eq([9.0, 1.0, 4.0])
        # Two rows are already the lowest and highest, and the second one is the last
        expect(QuestDBClient.decode_sampled_row(row.merge('row_count' => 2), ['A'], newest: true).length).to eq(2)
      end

      it "returns a single row as it is" do
        single = { 'first_time' => 100, 'last_time' => 100, 'row_count' => 1, 'min0' => 5, 'min_time0' => 100, 'max0' => 5, 'max_time0' => 100, 'last0' => 5 }
        expect(QuestDBClient.decode_sampled_row(single, ['A'], newest: true)).to eq([{ '__type' => 'ITEMS', '__time' => 100, 'A' => 5 }])
      end

      it "leaves out items without values, and slices without any" do
        empty = row.merge('min1' => nil, 'min_time1' => nil, 'max1' => nil, 'max_time1' => nil, 'last1' => nil)
        expect(QuestDBClient.decode_sampled_row(empty, ['A', 'B'], newest: true).flat_map(&:keys)).to_not include('B')
        expect(QuestDBClient.decode_sampled_row({ 'last_time' => 200, 'last0' => nil }, ['A'], sample_type: :LAST)).to eq([])
      end

      it "decodes the last row of a slice" do
        last = { 'last_time' => 200, 'last0' => 4.0, 'last1' => QuestDBClient::FLOAT64_NAN_SENTINEL }
        entry, = QuestDBClient.decode_sampled_row(last, ['A', 'B'], sample_type: :LAST)
        expect(entry).to include('__time' => 200, 'A' => 4.0)
        expect(entry['B']).to be_nan
      end
    end

    describe "multiple db_shards" do
      before(:each) do
        mock_redis()
        # INST lives on db_shard 1 while SYSTEM stays on db_shard 0
        TargetModel.new(name: "INST", scope: "DEFAULT", db_shard: 1).create
        TargetModel.new(name: "SYSTEM", scope: "DEFAULT", db_shard: 0).create
      end

      it "looks up the target's db_shard" do
        expect(QuestDBClient.db_shard_for_target("INST", scope: "DEFAULT")).to eql 1
        expect(QuestDBClient.db_shard_for_target("SYSTEM", scope: "DEFAULT")).to eql 0
        expect(QuestDBClient.db_shard_for_target(nil, scope: "DEFAULT")).to eql 0
      end

      it "queries each item on its target's db_shard" do
        items = [
          ["INST", "HEALTH_STATUS", "TEMP1", "CONVERTED", nil],
          ["SYSTEM", "META", "OPERATOR_NAME", "CONVERTED", nil],
        ]
        # Each row ends with its packet time, with SYSTEM just before INST
        allow(QuestDBClient).to receive(:tsdb_lookup_single_db_shard) do |_items, db_shard:, **|
          db_shard == 1 ? [[[1.0, nil], [1_000, nil]]] : [[["JASON", nil], [999, nil]]]
        end
        expect(QuestDBClient.tsdb_lookup(items, start_time: "2026-09-13T00:00:00Z")).to eq([[1.0, nil], ["JASON", nil]])
        expect(QuestDBClient).to have_received(:tsdb_lookup_single_db_shard).with([items[0]], hash_including(db_shard: 1))
        expect(QuestDBClient).to have_received(:tsdb_lookup_single_db_shard).with([items[1]], hash_including(db_shard: 0))
      end
    end
  end
end
