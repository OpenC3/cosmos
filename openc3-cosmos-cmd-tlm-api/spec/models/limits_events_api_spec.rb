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

RSpec.describe LimitsEventsApi, type: :model do
  let(:topic) { "DEFAULT__openc3_limits_events" }

  before(:each) do
    mock_redis
    setup_system
    @broadcasts = []
    allow(ActionCable.server).to receive(:broadcast) { |_key, msgs| @broadcasts << msgs }
    # Run the thread's steps by hand rather than in a background thread
    allow_any_instance_of(TopicsThread).to receive(:start)
  end

  def write_events(count, maxlen: 1000)
    count.times do |i|
      event = { type: :LIMITS_CHANGE, target_name: "TGT", packet_name: "PKT", item_name: "ITEM#{i}", new_limits_state: "RED" }
      OpenC3::Topic.write_topic(topic, { event: JSON.generate(event) }, "*", maxlen)
    end
  end

  # Starts reading after the events already in the stream, like a new subscription
  def setup_reader
    thread = LimitsEventsApi.new("key", scope: "DEFAULT").instance_variable_get(:@thread)
    thread.instance_variable_set(:@offsets, ["0-0"])
    thread.thread_setup
    thread
  end

  # Each read returns at most 100 events
  def read_all(thread)
    20.times do
      count = @broadcasts.length
      thread.thread_body
      break if @broadcasts.length == count
    end
  end

  def events
    @broadcasts.flatten.map { |msg| JSON.parse(msg["event"]) }
  end

  it "sends a LIMITS_EVENTS_TRIMMED event when events are trimmed before they're read" do
    write_events(1)
    thread = setup_reader
    # A burst larger than the stream trims events the reader hasn't read
    write_events(1100)
    read_all(thread)

    expect(events[0]["type"]).to eql "LIMITS_EVENTS_TRIMMED"
    expect(events[0]["message"]).to be_a(String)
    expect(events[0]["time_nsec"]).to be_a(Integer)
    expect(events[1..].map { |event| event["type"] }.uniq).to eql ["LIMITS_CHANGE"]
    expect(events.length).to eql 1001

    # Only once per gap
    @broadcasts.clear
    write_events(5)
    read_all(thread)
    expect(events.map { |event| event["type"] }).to eql ["LIMITS_CHANGE"] * 5
  end

  it "doesn't send LIMITS_EVENTS_TRIMMED when nothing was missed" do
    write_events(1)
    thread = setup_reader
    write_events(10)
    read_all(thread)
    expect(events.map { |event| event["type"] }).to eql ["LIMITS_CHANGE"] * 10
  end

  it "doesn't send LIMITS_EVENTS_TRIMMED when the stream started empty" do
    thread = setup_reader
    write_events(10)
    read_all(thread)
    expect(events.map { |event| event["type"] }).to eql ["LIMITS_CHANGE"] * 10
  end
end
