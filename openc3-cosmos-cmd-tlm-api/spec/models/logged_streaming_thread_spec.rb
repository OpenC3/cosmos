# encoding: ascii-8bit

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

require "rails_helper"

RSpec.describe LoggedStreamingThread, type: :model do
  let(:sent) { [] }
  let(:streaming_api) { double("StreamingApi", include_times: false) }
  let(:collection) { StreamingObjectCollection.new }
  let(:start_time) { (Time.now.to_i - 300) * 1_000_000_000 }
  # The rows of each table, and the [first, last] row numbers of each query of it
  let(:tables) { { "FAST" => [], "SLOW" => [] } }
  let(:queries) { { "FAST" => [], "SLOW" => [] } }
  let(:row_bytes) { 200 }
  # Rows stored right after a query which reached the end of a table
  let(:arriving) { [] }
  let(:tsdb_down) { false }

  before(:each) do
    mock_redis()
    allow(streaming_api).to receive(:transmit_results) { |results, **| sent << results.dup }
    allow_any_instance_of(StreamingObject).to receive(:authorize)
    allow_any_instance_of(OpenC3::LocalApi).to receive(:get_tlm_available) { |_api, items, **| items }
    allow(ObjectSpace).to receive(:memsize_of) { |result| result.ntuples * row_bytes }

    client = OpenC3::QuestDBClient
    allow(client).to receive_messages(table_names: nil, table_has_data?: true, db_shard_for_target: 0)
    allow(client).to receive(:fetch_packet_def).and_return({ "items" => [{ "name" => "X", "data_type" => "FLOAT", "bit_size" => 64 }] })
    allow(client).to receive(:table_columns).and_return({ "X" => "DOUBLE", "TEXT" => "VARCHAR" })
    allow(client).to receive(:query_with_retry) do |query, **|
      raise OpenC3::QuestDBClient::QuestDBError, "no connection" if tsdb_down

      name = query[/__(FAST|SLOW)"/, 1]
      first, last = query.match(/LIMIT (\d+), (\d+)\z/).captures.map(&:to_i)
      queries[name] << [first, last]
      rows = tables[name]
      end_time = query[/PACKET_TIMESECONDS < (\d+)/, 1]
      rows = rows.select { |time, _| time < end_time.to_i } if end_time
      interval = query[/SAMPLE BY (\d+)T/, 1]
      rows = interval ? slices(rows, interval.to_i) : page(rows, query)
      result = rows[first...last] || []
      result.define_singleton_method(:ntuples) { length }
      tables[name].concat(arriving.shift(arriving.length)) if result.length < last - first
      result
    end
    allow(OpenC3::DbShardResolver).to receive(:for_target).and_return(0)
  end

  def page(rows, query)
    columns = query[/\ASELECT (.*?)CAST/, 1].delete('"').split(", ")
    rows.map { |time, value| columns.map { |column| [column, value] } + [["PACKET_TIMESECONDS", time], ["COSMOS_EXTRA", nil]] }
  end

  # What SAMPLE BY returns
  def slices(rows, interval_ms)
    rows.group_by { |time, _| time / 1_000_000 / interval_ms }.values.map do |slice|
      low = slice.min_by(&:last)
      high = slice.max_by(&:last)
      { "first_time" => slice[0][0], "last_time" => slice[-1][0], "row_count" => slice.length, "last0" => slice[-1][1],
        "min0" => low[1], "min_time0" => low[0], "max0" => high[1], "max_time0" => high[0] }
    end
  end

  def rows(count, period: 4_000_000, from: start_time)
    Array.new(count) { |index| [from + (index * period), index.to_f] }
  end

  def key(packet_name, item_name = "X")
    "DECOM__TLM__INST__#{packet_name}__#{item_name}__RAW"
  end

  def topic(packet_name)
    "DEFAULT__DECOM__{INST}__#{packet_name}"
  end

  # Reads everything the TSDB has for the packets
  def stream(*packet_names, item_names: ["X"], **sampling)
    packet_names.product(item_names).each do |packet_name, item_name|
      item_key = key(packet_name, item_name)
      collection.add(StreamingObject.new(item_key, start_time, nil, item_key: item_key, scope: "DEFAULT"))
    end
    thread = LoggedStreamingThread.new(streaming_api, collection, scope: "DEFAULT", token: nil, **sampling)
    thread.tsdb_thread_body(collection.objects)
    thread
  end

  def sent_values(packet_name)
    sent.flatten.filter_map { |entry| entry[key(packet_name)] }
  end

  describe "reading items from the TSDB" do
    it "reads in larger pages than it sends" do
      tables["FAST"] = rows(12_345)
      stream("FAST")
      expect(sent_values("FAST")).to eql(tables["FAST"].map(&:last))
      expect(sent.map(&:length).max).to eql 600
      expect(queries["FAST"]).to eql [[0, 600], [600, 10_600], [10_600, 20_600]]
    end

    it "merges the packets by time" do
      tables["FAST"] = rows(2000)
      tables["SLOW"] = rows(20, period: 400_000_000, from: start_time + 1)
      stream("FAST", "SLOW")
      times = sent.flatten.map { |entry| entry["__time"] }
      expect(times).to eql((tables["FAST"] + tables["SLOW"]).map(&:first).sort)
    end

    context "with large rows" do
      let(:row_bytes) { 10_000 }

      it "limits the size of the pages" do
        tables["FAST"] = rows(5000)
        stream("FAST")
        expect(sent_values("FAST").length).to eql 5000
        expect(queries["FAST"]).to eql [[0, 600], [600, 2600], [2600, 4600], [4600, 6600]]
      end

      it "shares the size between the packets" do
        tables["FAST"] = rows(2000)
        tables["SLOW"] = rows(2000)
        stream("FAST", "SLOW")
        expect(queries.values).to all(eql([[0, 600], [600, 1600], [1600, 2600]]))
      end
    end
  end

  def delivered?(thread, packet_name, time)
    !thread.skip_message?(topic(packet_name), { "time" => time.to_s, "stored" => "false" })
  end

  describe "sampling items in the TSDB" do
    # Slices start at multiples of their width, and so do these rows
    let(:start_time) { ((Time.now.to_i / 300) - 1) * 300 * 1_000_000_000 }

    it "sends the lowest and highest value of each slice, and the newest value" do
      # 250 rows a second in slices of 75 rows, with one spike
      tables["FAST"] = rows(1000)
      tables["FAST"][100][1] = 1e6
      stream("FAST", sample_interval: 300)
      times = tables["FAST"].map(&:first)
      sampled = sent.flatten.map { |entry| [entry["__time"], entry[key("FAST")]] }
      expect(sampled.first(4)).to eql [[times[0], 0.0], [times[74], 74.0], [times[75], 75.0], [times[149], 1e6]]
      expect(sampled.length).to eql((14 * 2) + 1)
      expect(sampled.last).to eql [times[999], 999.0]
      expect(queries["FAST"].length).to eql 1
    end

    it "sends the last row of each slice" do
      tables["FAST"] = rows(150)
      stream("FAST", sample_interval: 300, sample_type: :LAST)
      expect(sent_values("FAST")).to eql [74.0, 149.0]
    end

    it "sends rows which are further apart than the slices as they are" do
      tables["SLOW"] = rows(1500, period: 1_000_000_000)
      stream("SLOW", sample_interval: 300)
      expect(sent_values("SLOW")).to eql(tables["SLOW"].map(&:last))
      expect(sent.map(&:length)).to eql [600, 600, 300]
    end

    it "reads more slices than fit in a page" do
      stub_const("LoggedStreamingThread::TSDB_MAX_PAGE_ROWS", 700)
      tables["SLOW"] = rows(1500, period: 1_000_000_000)
      stream("SLOW", sample_interval: 300)
      expect(sent_values("SLOW")).to eql(tables["SLOW"].map(&:last))
      expect(queries["SLOW"]).to eql [[0, 700], [700, 1400], [1400, 2100]]
    end

    it "continues in Valkey after the newest row" do
      tables["FAST"] = rows(1000)
      thread = stream("FAST", "SLOW", sample_interval: 300)
      newest = tables["FAST"].last.first
      expect(delivered?(thread, "FAST", newest)).to be false
      expect(delivered?(thread, "FAST", newest + 1)).to be true
      expect(delivered?(thread, "SLOW", start_time)).to be true
    end

    it "reads items which can't be sampled in full, up to the same row" do
      tables["FAST"] = rows(100)
      late = rows(1, from: tables["FAST"].last.first + 1)
      arriving.concat(late)
      thread = stream("FAST", item_names: ["X", "TEXT"], sample_interval: 300)
      entries = sent.flatten
      expect(sent_values("FAST").length).to eql 5
      expect(entries.count { |entry| entry[key("FAST", "TEXT")] }).to eql 100
      expect(delivered?(thread, "FAST", late.first.first)).to be true
    end

    it "reads times which are calculated in full" do
      tables["FAST"] = rows(100)
      stream("FAST", item_names: ["X", "PACKET_TIMEFORMATTED"], sample_interval: 300)
      expect(sent.flatten.count { |entry| entry[key("FAST", "PACKET_TIMEFORMATTED")] }).to eql 100
    end

    it "samples a short range in the TSDB too" do
      now = Time.now.to_i
      allow(OpenC3::Topic).to receive(:get_oldest_message).and_return(["#{(now - 1000) * 1000}-0", { "time" => ((now - 1000) * 1_000_000_000).to_s }])
      collection.add(StreamingObject.new(key("FAST"), start_time, nil, item_key: key("FAST"), scope: "DEFAULT"))
      modes = [{}, { sample_interval: 300 }].map do |sampling|
        thread = LoggedStreamingThread.new(streaming_api, collection, scope: "DEFAULT", token: nil, **sampling)
        thread.setup_thread_body(collection.objects)
        thread.instance_variable_get(:@thread_mode)
      end
      expect(modes).to eql [:STREAM, :TSDB]
    end

    context "without the TSDB" do
      let(:tsdb_down) { true }

      it "continues in Valkey from the start time" do
        now = Time.now.to_i
        allow(OpenC3::Topic).to receive(:get_oldest_message).and_return(["#{(now - 1000) * 1000}-0", { "time" => ((now - 1000) * 1_000_000_000).to_s }])
        thread = stream("FAST", sample_interval: 300)
        expect(thread.instance_variable_get(:@thread_mode)).to eql :STREAM
        overlap = LoggedStreamingThread::TSDB_STREAM_OVERLAP_NSEC
        expect(collection.objects[0].offset).to eql "#{(start_time - overlap) / 1_000_000}-0"
        expect { stream("FAST") }.to raise_error(OpenC3::QuestDBClient::QuestDBError)
      end
    end
  end

  describe "continuing from Valkey" do
    it "doesn't skip messages because another packet has newer rows" do
      tables["FAST"] = rows(100)
      tables["SLOW"] = rows(10)
      fast_time = tables["FAST"].last.first
      slow_time = tables["SLOW"].last.first
      thread = stream("FAST", "SLOW")
      expect(delivered?(thread, "SLOW", slow_time)).to be false
      expect(delivered?(thread, "SLOW", slow_time + 1)).to be true
      expect(delivered?(thread, "FAST", fast_time)).to be false
      expect(delivered?(thread, "FAST", fast_time + 1)).to be true
    end

    it "doesn't skip rows stored after the last page was read" do
      all = rows(20_700)
      tables["FAST"] = all.first(700)
      arriving.concat(all.drop(700))
      thread = stream("FAST")
      expect(sent_values("FAST")).to eql(all.first(700).map(&:last))
      expect(delivered?(thread, "FAST", all[700].first)).to be true
    end

    it "starts a packet without rows from the start time" do
      tables["FAST"] = rows(10)
      now = Time.now.to_i
      allow(OpenC3::Topic).to receive(:get_oldest_message).and_return(["#{(now - 1000) * 1000}-0", { "time" => ((now - 1000) * 1_000_000_000).to_s }])
      stream("FAST", "SLOW")
      slow = collection.objects.find { |object| object.packet_name == "SLOW" }
      overlap = LoggedStreamingThread::TSDB_STREAM_OVERLAP_NSEC
      expect(slow.offset).to eql "#{(start_time - overlap) / 1_000_000}-0"
    end
  end
end
