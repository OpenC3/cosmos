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

RSpec.describe StreamingThread, type: :model do
  let(:topic) { "DEFAULT__DECOM__{INST}__HEALTH_STATUS" }
  let(:streaming_api) { double("StreamingApi", transmit_results: nil) }
  let(:object) do
    Struct.new(:offset, :db_shard, :topic, :time_type).new("0-0", 0, topic, :PACKET)
  end
  let(:collection) do
    double("Collection", objects: [object], topics_offsets_and_objects: [[topic], ["0-0"], { topic => [object] }, {}])
  end

  describe "redis_thread_body" do
    it "reads with a count bounded by the batch size" do
      thread = StreamingThread.new(streaming_api, collection, 25)
      expect(OpenC3::Topic).to receive(:read_topics).with([topic], ["0-0"], 500, 25).and_return({ topic => [["1-0", {}]] })
      thread.redis_thread_body
    end

    it "advances offsets past stored packets so a capped read makes progress" do
      thread = StreamingThread.new(streaming_api, collection, 25)
      allow(OpenC3::Topic).to receive(:read_topics) do |*_args, **_kwargs, &block|
        block.call(topic, "5-0", { "stored" => "true" }, nil)
        { topic => [["5-0", {}]] }
      end
      expect(thread).not_to receive(:handle_message)
      thread.redis_thread_body
      expect(object.offset).to eql "5-0"
    end

    it "skips and advances past messages already delivered from TSDB in LoggedStreamingThread" do
      thread = LoggedStreamingThread.new(streaming_api, collection, 25, scope: "DEFAULT", token: nil)
      thread.instance_variable_set(:@last_tsdb_times, { topic => 100 })
      allow(OpenC3::Topic).to receive(:read_topics) do |*_args, **_kwargs, &block|
        block.call(topic, "6-0", { "time" => "100" }, nil)
        { topic => [["6-0", {}]] }
      end
      expect(thread).not_to receive(:handle_message)
      thread.redis_thread_body
      expect(object.offset).to eql "6-0"
      expect(thread.instance_variable_get(:@last_tsdb_times)).to eql({ topic => 100 })
    end
  end

  describe "start" do
    # QuestDBClient connections are thread-local, so the thread's own connection
    # stays open after the thread ends until GC collects it, unless the thread closes it
    let(:conn) { instance_double(PG::Connection, finished?: false, "type_map_for_results=": nil) }

    before do
      allow(PG::BasicTypeMapForResults).to receive(:new).and_return(nil)
      allow(PG::Connection).to receive(:new).and_return(conn)
      allow(streaming_api).to receive(:complete_thread)
    end

    # Runs one pass that opens a QuestDB connection, as tsdb_thread_body does
    def run_logged_thread
      thread = LoggedStreamingThread.new(streaming_api, collection, scope: "DEFAULT", token: nil)
      allow(thread).to receive(:thread_body) do
        OpenC3::QuestDBClient.connection(db_shard: 0)
        yield if block_given?
        thread.stop
      end
      thread.start
      expect(thread.join(5)).to be true
      thread
    end

    it "closes the thread's QuestDB connection when a LoggedStreamingThread finishes" do
      expect(conn).to receive(:finish)
      thread = run_logged_thread
      expect(streaming_api).to have_received(:complete_thread).with(thread)
    end

    it "closes the thread's QuestDB connection when a LoggedStreamingThread dies" do
      allow(OpenC3::Logger).to receive(:error)
      expect(conn).to receive(:finish)
      thread = run_logged_thread { raise "boom" }
      expect(streaming_api).to have_received(:complete_thread).with(thread)
    end

    it "still completes the thread if closing the QuestDB connection fails" do
      allow(OpenC3::Logger).to receive(:error)
      expect(conn).to receive(:finish).and_raise(PG::ConnectionBad, "gone")
      thread = run_logged_thread
      expect(streaming_api).to have_received(:complete_thread).with(thread)
    end
  end
end
