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
require 'timeout'

RSpec.describe RunningScriptReplayThread, type: :model do
  let(:subscription_key) { 'running-script-test-uuid' }
  let(:id) { '42' }
  let(:topic) { "running-script-channel:#{id}:replay" }

  # Timestamps of each read_topics call, pushed from the broadcaster thread.
  # Queue#pop(timeout:) gives us race-free "wait until the thread reads"
  # synchronization instead of sleeping fixed amounts.
  let(:reads) { Queue.new }

  def wait_for_read(timeout)
    Timeout.timeout(timeout) { reads.pop }
  rescue Timeout::Error
    nil
  end

  after(:each) do
    if @thread_under_test
      @thread_under_test.stop
      @thread_under_test.instance_variable_get(:@thread)&.join(2)
    end
  end

  def start_thread(**kwargs)
    @thread_under_test = RunningScriptReplayThread.new(subscription_key, id, kwargs.delete(:start_offset) || '0-0', **kwargs)
    @thread_under_test.start
    @thread_under_test
  end

  describe '#initialize' do
    it 'guards a nil start offset back to 0-0 so read_topics cannot raise' do
      thread = RunningScriptReplayThread.new(subscription_key, id, nil)
      expect(thread.instance_variable_get(:@offsets)).to eq(['0-0'])
    end

    it 'starts armed when no arm delay is given' do
      allow(OpenC3::Topic).to receive(:read_topics) do
        reads << Time.now
        sleep 0.05
        nil
      end
      start_thread
      expect(wait_for_read(1.0)).not_to be_nil
    end
  end

  describe '#arm' do
    it 'defers the first read until armed, then reads immediately' do
      allow(OpenC3::Topic).to receive(:read_topics) do
        reads << Time.now
        sleep 0.05
        nil
      end
      # Delay far longer than the test: if arm() did not short-circuit it,
      # wait_for_read below would time out
      thread = start_thread(arm_delay: 30.0)
      expect(wait_for_read(0.3)).to be_nil # not yet armed: no reads
      thread.arm
      expect(wait_for_read(1.0)).not_to be_nil
    end

    it 'falls back to reading after arm_delay when ready never arrives' do
      allow(OpenC3::Topic).to receive(:read_topics) do
        reads << Time.now
        sleep 0.05
        nil
      end
      start = Time.now
      start_thread(arm_delay: 0.3)
      first_read = wait_for_read(2.0)
      expect(first_read).not_to be_nil
      expect(first_read - start).to be >= 0.3
    end
  end

  describe '#stop' do
    it 'ends the thread during the arm wait without ever reading' do
      allow(OpenC3::Topic).to receive(:read_topics) do
        reads << Time.now
        nil
      end
      thread = start_thread(arm_delay: 30.0)
      thread.stop
      expect(thread.instance_variable_get(:@thread).join(2)).not_to be_nil
      expect(reads).to be_empty
    end
  end

  describe '#start' do
    it 'streams from the given offset and broadcasts events together to the subscription' do
      broadcasts = []
      allow(ActionCable.server).to receive(:broadcast) { |key, event| broadcasts << [key, event] }
      line_event = { 'type' => 'line', 'line_no' => 1 }
      complete_event = { 'type' => 'complete' }
      offsets_seen = nil
      allow(OpenC3::Topic).to receive(:read_topics) do |topics, offsets, &block|
        expect(topics).to eq([topic])
        offsets_seen = offsets.dup
        block.call(topic, '101-0', { 'data' => line_event.to_json }, nil)
        block.call(topic, '102-0', { 'data' => complete_event.to_json }, nil)
      end

      thread = start_thread(start_offset: '100-0')
      # 'complete' is terminal: the thread must end on its own (self-cleaning
      # even when the client disconnects abruptly and unsubscribed never fires)
      expect(thread.instance_variable_get(:@thread).join(2)).not_to be_nil
      expect(offsets_seen).to eq(['100-0'])
      expected = [subscription_key, [line_event, complete_event]]
      expect(broadcasts).to eq([expected])
    end

    it 'skips entries with no data and keeps streaming' do
      broadcasts = []
      allow(ActionCable.server).to receive(:broadcast) { |key, event| broadcasts << [key, event] }
      event = { 'type' => 'complete' }
      allow(OpenC3::Topic).to receive(:read_topics) do |_topics, _offsets, &block|
        block.call(topic, '101-0', {}, nil)
        block.call(topic, '102-0', { 'data' => event.to_json }, nil)
      end

      thread = start_thread
      expect(thread.instance_variable_get(:@thread).join(2)).not_to be_nil
      expect(broadcasts).to eq([[subscription_key, [event]]])
    end

    it 'streams events holding NaN or Infinity, which the Python writer allows' do
      broadcasts = []
      allow(ActionCable.server).to receive(:broadcast) { |_key, events| broadcasts << events }
      # A script prompt's arguments are written as is, e.g. ask("Value?", float("nan"))
      prompt = '{"type": "script", "method": "ask", "args": ["Value?", NaN, Infinity, -Infinity]}'
      allow(OpenC3::Topic).to receive(:read_topics) do |_topics, _offsets, &block|
        block.call(topic, '101-0', { 'data' => prompt }, nil)
        block.call(topic, '102-0', { 'data' => { 'type' => 'complete' }.to_json }, nil)
      end

      thread = start_thread
      expect(thread.instance_variable_get(:@thread).join(2)).not_to be_nil
      events = broadcasts.flatten
      expect(events.map { |event| event['type'] }).to eq(%w(script complete))
      _question, nan, infinity, negative_infinity = events[0]['args']
      expect(nan).to be_nan
      expect(infinity).to eq(Float::INFINITY)
      expect(negative_infinity).to eq(-Float::INFINITY)
    end

    it 'caps batches and flushes the terminal partial batch in order' do
      broadcasts = []
      allow(ActionCable.server).to receive(:broadcast) { |_key, events| broadcasts << events }
      events = (1..RunningScriptReplayThread::MAX_BATCH_SIZE).map do |line_no|
        { 'type' => 'line', 'line_no' => line_no }
      end
      events << { 'type' => 'complete' }
      allow(OpenC3::Topic).to receive(:read_topics) do |_topics, _offsets, &block|
        events.each_with_index do |event, index|
          block.call(topic, "#{index + 1}-0", { 'data' => event.to_json }, nil)
        end
      end

      thread = start_thread
      expect(thread.instance_variable_get(:@thread).join(2)).not_to be_nil
      expect(broadcasts.map(&:length)).to eq([RunningScriptReplayThread::MAX_BATCH_SIZE, 1])
      expect(broadcasts.flatten).to eq(events)
    end

    it 'broadcasts the batch parsed before a bad entry rather than losing it' do
      broadcasts = []
      allow(ActionCable.server).to receive(:broadcast) { |_key, events| broadcasts << events }
      event = { 'type' => 'line', 'line_no' => 1 }
      allow(OpenC3::Topic).to receive(:read_topics) do |_topics, _offsets, &block|
        block.call(topic, '101-0', { 'data' => event.to_json }, nil)
        block.call(topic, '102-0', { 'data' => 'not json' }, nil)
      end

      # The bad entry still kills the thread, but the events it already parsed
      # must reach the client -- batching must not turn one corrupt entry into
      # a lost batch.
      thread = start_thread
      expect(thread.instance_variable_get(:@thread).join(2)).not_to be_nil
      expect(broadcasts).to eq([[event]])
    end
  end

  # The writer records the output line count before and after each entry, so
  # entries trimmed by MAXLEN before this thread read them show up as a jump
  describe 'skipped output' do
    def entry(event, before, after)
      { 'data' => event.to_json, 'lines_before' => before.to_s, 'lines_after' => after.to_s }
    end

    let(:broadcast_events) { [] }

    before(:each) do
      allow(ActionCable.server).to receive(:broadcast) { |_key, events| broadcast_events.concat(events) }
    end

    it 'tells the client exactly how many output lines were trimmed before it read them' do
      first = { 'type' => 'output', 'line' => "one\n" }
      second = { 'type' => 'output', 'line' => "five\n" }
      complete = { 'type' => 'complete' }
      allow(OpenC3::Topic).to receive(:read_topics) do |_topics, _offsets, &block|
        block.call(topic, '101-0', entry(first, 0, 1), nil)
        # Lines 2-4 were trimmed before this read
        block.call(topic, '105-0', entry(second, 4, 5), nil)
        block.call(topic, '106-0', entry(complete, 5, 5), nil)
      end

      thread = start_thread(output_lines: 0)
      expect(thread.instance_variable_get(:@thread).join(2)).not_to be_nil
      expect(broadcast_events.length).to eq(4)
      expect(broadcast_events[0]).to eq(first)
      notice = broadcast_events[1]
      expect(notice['type']).to eq('output')
      expect(notice['line']).to include('(SCRIPTRUNNER): 3 lines of output skipped')
      expect(notice['line']).to include('message log')
      expect(broadcast_events[2..]).to eq([second, complete])
    end

    it 'reports a gap right at the start of streaming' do
      event = { 'type' => 'output', 'line' => "later\n" }
      allow(OpenC3::Topic).to receive(:read_topics) do |_topics, _offsets, &block|
        block.call(topic, '120-0', entry(event, 12, 13), nil)
        block.call(topic, '121-0', entry({ 'type' => 'complete' }, 13, 13), nil)
      end

      # The channel's backlog ended with 10 lines published
      thread = start_thread(start_offset: '110-0', output_lines: 10)
      expect(thread.instance_variable_get(:@thread).join(2)).not_to be_nil
      expect(broadcast_events[0]['line']).to include('2 lines of output skipped')
      expect(broadcast_events[1]).to eq(event)
    end

    it 'says nothing when only line updates were trimmed' do
      line = { 'type' => 'line', 'line_no' => 7 }
      complete = { 'type' => 'complete' }
      allow(OpenC3::Topic).to receive(:read_topics) do |_topics, _offsets, &block|
        block.call(topic, '101-0', entry(line, 3, 3), nil)
        # Entries 102-109 were trimmed, but they printed nothing
        block.call(topic, '110-0', entry(complete, 3, 3), nil)
      end

      thread = start_thread(output_lines: 3)
      expect(thread.instance_variable_get(:@thread).join(2)).not_to be_nil
      expect(broadcast_events).to eq([line, complete])
    end

    it 'does not guess for entries from a writer that does not record line counts' do
      events = [{ 'type' => 'output', 'line' => "old\n" }, { 'type' => 'complete' }]
      allow(OpenC3::Topic).to receive(:read_topics) do |_topics, _offsets, &block|
        block.call(topic, '101-0', { 'data' => events[0].to_json }, nil)
        block.call(topic, '102-0', { 'data' => events[1].to_json }, nil)
      end

      thread = start_thread(output_lines: 0)
      expect(thread.instance_variable_get(:@thread).join(2)).not_to be_nil
      expect(broadcast_events).to eq(events)
    end
  end
end
