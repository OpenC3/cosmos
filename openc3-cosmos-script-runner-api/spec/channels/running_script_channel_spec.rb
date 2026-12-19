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

require 'rails_helper'

RSpec.describe RunningScriptChannel, type: :channel do
  let(:uuid) { 'test-uuid' }
  # Keyed by (connection, script id) -- not connection alone -- so tearing down
  # one script's subscription can't stop another's replay thread
  let(:subscription_key) { "running-script-#{uuid}-42" }
  let(:broadcaster) { instance_double(RunningScriptReplayThread, start: nil, arm: nil, stop: nil) }

  before(:each) do
    mock_redis
    # Connections without the url_authenticated identifier are treated as
    # authenticated (see ApplicationCable::Channel#connection_url_authenticated?)
    stub_connection uuid: uuid, scope: 'DEFAULT'
    RunningScriptChannel.class_variable_set(:@@broadcasters, {})
    allow(RunningScriptReplayThread).to receive(:new).and_return(broadcaster)
  end

  after(:each) do
    RunningScriptChannel.class_variable_set(:@@broadcasters, {})
  end

  # Seed the replay stream the way running_script.rb does, so subscribed()
  # exercises the real xrange backlog read
  def backlog(*events)
    events.each_with_index do |event, i|
      OpenC3::Topic.write_topic("running-script-channel:42:replay", { 'data' => event.to_json }, "10#{i}-0")
    end
  end

  # Seed entries the way the current writer does, with the script's output
  # line count before and after each one
  def counted_backlog(*entries)
    entries.each_with_index do |(event, lines_before, lines_after), i|
      msg_hash = { 'data' => event.to_json, 'lines_before' => lines_before, 'lines_after' => lines_after }
      OpenC3::Topic.write_topic("running-script-channel:42:replay", msg_hash, "10#{i}-0")
    end
  end

  describe '#subscribed' do
    it 'transmits the backlog and starts streaming live events bounded by the arm timeout' do
      backlog({ 'type' => 'line', 'line_no' => 1 }, { 'type' => 'output', 'line' => 'hi' })
      subscribe id: '42'
      expect(subscription).to be_confirmed
      expected = [
        { 'type' => 'line', 'line_no' => 1 },
        { 'type' => 'output', 'line' => 'hi' },
      ]
      expect(transmissions).to eq([expected])
      # Streaming must start strictly after the transmitted backlog (no gap, no
      # duplicates) and stay unarmed for up to ARM_TIMEOUT unless the
      # client performs 'ready'
      expect(RunningScriptReplayThread).to have_received(:new).with(
        subscription_key, '42', '101-0', arm_delay: RunningScriptChannel::ARM_TIMEOUT, output_lines: nil
      )
      expect(broadcaster).to have_received(:start)
    end

    it 'does not start streaming when the backlog already holds the terminal complete' do
      backlog({ 'type' => 'line', 'line_no' => 1 }, { 'type' => 'complete' })
      subscribe id: '42'
      expect(subscription).to be_confirmed
      expected = [
        { 'type' => 'line', 'line_no' => 1 },
        { 'type' => 'complete' },
      ]
      expect(transmissions.last).to eq(expected)
      expect(RunningScriptReplayThread).not_to have_received(:new)
    end

    it 'transmits a large backlog in bounded, ordered batches' do
      events = (1..(RunningScriptReplayThread::MAX_BATCH_SIZE + 1)).map do |line_no|
        { 'type' => 'line', 'line_no' => line_no }
      end
      backlog(*events)

      subscribe id: '42'

      expect(transmissions.map(&:length)).to eq([RunningScriptReplayThread::MAX_BATCH_SIZE, 1])
      expect(transmissions.flatten).to eq(events)
    end

    it 'transmits the batch parsed before a bad backlog entry rather than losing it' do
      backlog({ 'type' => 'line', 'line_no' => 1 })
      OpenC3::Topic.write_topic("running-script-channel:42:replay", { 'data' => 'not json' }, '102-0')

      subscribe id: '42'

      # Batching must not let one corrupt entry discard the whole preceding
      # backlog and leave the client with no state for a script that already ran
      expect(subscription).to be_confirmed
      expect(transmissions).to eq([[{ 'type' => 'line', 'line_no' => 1 }]])
    end

    it 'transmits backlog events holding NaN or Infinity, which the Python writer allows' do
      # A script prompt's arguments are written as is, e.g. ask("Value?", float("nan"))
      prompt = '{"type": "script", "method": "ask", "args": ["Value?", NaN, Infinity, -Infinity]}'
      OpenC3::Topic.write_topic("running-script-channel:42:replay", { 'data' => prompt }, '101-0')

      subscribe id: '42'

      expect(subscription).to be_confirmed
      events = transmissions.flatten
      expect(events.length).to eq(1)
      _question, nan, infinity, negative_infinity = events[0]['args']
      expect(nan).to be_nan
      expect(infinity).to eq(Float::INFINITY)
      expect(negative_infinity).to eq(-Float::INFINITY)
    end

    it 'replays only the newest events that fit under the size cap' do
      stub_const('RunningScriptChannel::MAX_REPLAY_BYTES', 100)
      # Each event is ~40 bytes of JSON so only the newest two fit
      events = (1..5).map { |i| { 'type' => 'output', 'line' => "line #{i}".ljust(20) } }
      backlog(*events)

      subscribe id: '42'

      expect(subscription).to be_confirmed
      replayed = transmissions.flatten
      expect(replayed[0]['type']).to eq('output')
      expect(replayed[0]['line']).to include('3 earlier events omitted')
      expect(replayed[1..]).to eq(events[3..])
      # Streaming still starts after the newest entry, not the oldest replayed
      expect(RunningScriptReplayThread).to have_received(:new).with(
        subscription_key, '42', '104-0', arm_delay: RunningScriptChannel::ARM_TIMEOUT, output_lines: nil
      )
    end

    it 'keeps a contiguous tail rather than skipping one large event' do
      stub_const('RunningScriptChannel::MAX_REPLAY_BYTES', 100)
      small = { 'type' => 'line', 'line_no' => 1 }
      backlog(small, { 'type' => 'file', 'text' => 'x' * 200 }, { 'type' => 'line', 'line_no' => 2 })

      subscribe id: '42'

      replayed = transmissions.flatten
      expect(replayed[0]['line']).to include('2 earlier events omitted')
      expect(replayed[1..]).to eq([{ 'type' => 'line', 'line_no' => 2 }])
    end

    it 'always delivers complete, dropping an oversized report' do
      stub_const('RunningScriptChannel::MAX_REPLAY_BYTES', 100)
      backlog({ 'type' => 'line', 'line_no' => 1 }, { 'type' => 'complete', 'report' => 'r' * 200 })

      subscribe id: '42'

      expect(transmissions.flatten.last).to eq({ 'type' => 'complete' })
      expect(RunningScriptReplayThread).not_to have_received(:new)
    end

    it 'says how many earlier output lines are not shown when the stream was trimmed' do
      # The first 7 lines were trimmed from the stream before this subscribe
      counted_backlog(
        [{ 'type' => 'output', 'line' => "eight\n" }, 7, 8],
        [{ 'type' => 'line', 'line_no' => 3 }, 8, 8],
      )
      subscribe id: '42'

      replayed = transmissions.flatten
      expect(replayed[0]['type']).to eq('output')
      expect(replayed[0]['line']).to include('(SCRIPTRUNNER): 7 earlier lines of output not shown')
      expect(replayed[0]['line']).to include('message log')
      expect(replayed[1..]).to eq([{ 'type' => 'output', 'line' => "eight\n" }, { 'type' => 'line', 'line_no' => 3 }])
      # Streaming checks for trimmed lines from the newest entry's count on
      expect(RunningScriptReplayThread).to have_received(:new).with(
        subscription_key, '42', '101-0', arm_delay: RunningScriptChannel::ARM_TIMEOUT, output_lines: 8
      )
    end

    it 'counts lines left out by the size cap as earlier lines not shown' do
      stub_const('RunningScriptChannel::MAX_REPLAY_BYTES', 100)
      events = (1..5).map { |i| { 'type' => 'output', 'line' => "line #{i}".ljust(20) } }
      counted_backlog(*events.each_with_index.map { |event, i| [event, i, i + 1] })

      subscribe id: '42'

      replayed = transmissions.flatten
      expect(replayed[0]['line']).to include('3 earlier lines of output not shown')
      expect(replayed[1..]).to eq(events[3..])
    end

    it 'counts every output line as not shown when the newest event is over the size cap' do
      stub_const('RunningScriptChannel::MAX_REPLAY_BYTES', 100)
      counted_backlog(
        [{ 'type' => 'output', 'line' => "one\n" }, 0, 1],
        [{ 'type' => 'output', 'line' => "two\n" }, 1, 2],
        [{ 'type' => 'file', 'text' => 'x' * 200 }, 2, 2],
      )

      subscribe id: '42'

      replayed = transmissions.flatten
      expect(replayed.length).to eq(1)
      expect(replayed[0]['line']).to include('2 earlier lines of output not shown')
    end

    it 'says how many output lines are missing between two backlog entries' do
      # A failed queue flush in the writer dropped the entry for line two
      counted_backlog(
        [{ 'type' => 'output', 'line' => "one\n" }, 0, 1],
        [{ 'type' => 'output', 'line' => "three\n" }, 2, 3],
      )
      subscribe id: '42'

      replayed = transmissions.flatten
      expect(replayed.length).to eq(3)
      expect(replayed[0]).to eq({ 'type' => 'output', 'line' => "one\n" })
      expect(replayed[1]['line']).to include('(SCRIPTRUNNER): 1 line of output skipped')
      expect(replayed[2]).to eq({ 'type' => 'output', 'line' => "three\n" })
    end

    it 'does not check for missing lines after a backlog entry without counts' do
      OpenC3::Topic.write_topic("running-script-channel:42:replay", { 'data' => { 'type' => 'output', 'line' => "one\n" }.to_json }, "100-0")
      OpenC3::Topic.write_topic("running-script-channel:42:replay", { 'data' => { 'type' => 'output', 'line' => "three\n" }.to_json, 'lines_before' => 2, 'lines_after' => 3 }, "101-0")
      subscribe id: '42'

      expect(transmissions.flatten.map { |event| event['line'] }).to eq(["one\n", "three\n"])
    end

    it 'says nothing when every output line is in the backlog' do
      counted_backlog([{ 'type' => 'output', 'line' => "one\n" }, 0, 1])
      subscribe id: '42'
      expect(transmissions).to eq([[{ 'type' => 'output', 'line' => "one\n" }]])
    end

    it 'starts streaming from a zero line count before the script has written anything' do
      subscribe id: '42'
      expect(RunningScriptReplayThread).to have_received(:new).with(
        subscription_key, '42', '0-0', arm_delay: RunningScriptChannel::ARM_TIMEOUT, output_lines: 0
      )
    end

    it 'stops a leftover broadcaster for the same connection before starting a new one' do
      old_broadcaster = instance_double(RunningScriptReplayThread, stop: nil)
      RunningScriptChannel.class_variable_set(:@@broadcasters, { subscription_key => old_broadcaster })
      backlog({ 'type' => 'line', 'line_no' => 1 })
      subscribe id: '42'
      expect(old_broadcaster).to have_received(:stop)
      expect(RunningScriptChannel.class_variable_get(:@@broadcasters)[subscription_key]).to eq(broadcaster)
    end
  end

  describe '#ready' do
    it 'starts streaming events without waiting out the arm timeout' do
      backlog({ 'type' => 'line', 'line_no' => 1 })
      subscribe id: '42'
      perform :ready
      expect(broadcaster).to have_received(:arm)
    end

    it 'no-ops when the script already completed and no broadcaster exists' do
      backlog({ 'type' => 'complete' })
      subscribe id: '42'
      expect { perform :ready }.not_to raise_error
      expect(broadcaster).not_to have_received(:arm)
    end

    it 'is safe to perform repeatedly (client reconnects report ready again)' do
      backlog({ 'type' => 'line', 'line_no' => 1 })
      subscribe id: '42'
      perform :ready
      perform :ready
      expect(broadcaster).to have_received(:arm).twice
    end
  end

  describe '#unsubscribed' do
    it 'stops the broadcaster and clears it from the registry' do
      backlog({ 'type' => 'line', 'line_no' => 1 })
      subscribe id: '42'
      subscription.unsubscribe_from_channel
      expect(broadcaster).to have_received(:stop)
      expect(RunningScriptChannel.class_variable_get(:@@broadcasters)).to be_empty
    end
  end
end
