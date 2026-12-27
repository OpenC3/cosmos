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

  before(:each) do
    mock_redis()
    allow(streaming_api).to receive(:transmit_results) { |results, **| sent << results.dup }
    allow_any_instance_of(StreamingObject).to receive(:authorize)
    allow_any_instance_of(OpenC3::LocalApi).to receive(:get_tlm_available) { |_api, items, **| items }
    allow(ObjectSpace).to receive(:memsize_of) { |result| result.ntuples * row_bytes }

    client = OpenC3::QuestDBClient
    allow(client).to receive_messages(table_names: nil, table_has_data?: true, db_shard_for_target: 0)
    allow(client).to receive(:fetch_packet_def).and_return({ "items" => [{ "name" => "X", "data_type" => "FLOAT", "bit_size" => 64 }] })
    allow(client).to receive(:query_with_retry) do |query, **|
      name = query[/__(FAST|SLOW)"/, 1]
      first, last = query.match(/LIMIT (\d+), (\d+)\z/).captures.map(&:to_i)
      queries[name] << [first, last]
      result = page(tables[name][first...last] || [])
      tables[name].concat(arriving.shift(arriving.length)) if result.length < last - first
      result
    end
    allow(OpenC3::DbShardResolver).to receive(:for_target).and_return(0)
  end

  def page(rows)
    result = rows.map { |time, value| [["X", value], ["PACKET_TIMESECONDS", time], ["COSMOS_EXTRA", nil]] }
    result.define_singleton_method(:ntuples) { length }
    result
  end

  def rows(count, period: 4_000_000, from: start_time)
    Array.new(count) { |index| [from + (index * period), index.to_f] }
  end

  def key(packet_name)
    "DECOM__TLM__INST__#{packet_name}__X__RAW"
  end

  def topic(packet_name)
    "DEFAULT__DECOM__{INST}__#{packet_name}"
  end

  # Reads everything the TSDB has for the packets
  def stream(*packet_names)
    packet_names.each do |packet_name|
      collection.add(StreamingObject.new(key(packet_name), start_time, nil, item_key: key(packet_name), scope: "DEFAULT"))
    end
    thread = LoggedStreamingThread.new(streaming_api, collection, scope: "DEFAULT", token: nil)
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

  describe "continuing from Valkey" do
    def delivered?(thread, packet_name, time)
      !thread.skip_message?(topic(packet_name), { "time" => time.to_s, "stored" => "false" })
    end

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
