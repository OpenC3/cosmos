# encoding: ascii-8bit

# Copyright 2026 OpenC3, Inc.
# All Rights Reserved.
#
# This program is free software; you can modify and/or redistribute it
# under the terms of the GNU Affero General Public License
# as published by the Free Software Foundation; version 3 with
# attribution addendums as found in the LICENSE.txt
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
# GNU Affero General Public License for more details.
#
# This file may also be used under the terms of a commercial license
# if purchased from OpenC3, Inc.

require 'spec_helper'
require 'openc3/microservices/text_log_microservice'
require 'openc3/models/microservice_model'
require 'openc3/utilities/bucket_utilities'

module OpenC3
  describe TextLogMicroservice do
    DEFAULT_TOPIC = 'DEFAULT__openc3_log_messages'
    NOSCOPE_TOPIC = 'NOSCOPE__openc3_log_messages'

    before(:each) do
      mock_redis()
      # The test doubles below can't be used by a shutdown at process exit
      allow_any_instance_of(Microservice).to receive(:at_exit)
      MicroserviceModel.new(name: 'DEFAULT__OPENC3__LOG', options: [['CYCLE_TIME', 600], ['CYCLE_SIZE', 50_000_000]],
                            topics: [DEFAULT_TOPIC, NOSCOPE_TOPIC], scope: 'DEFAULT').create
      # Real writers, so a write error goes through TextLogWriter#write's own rescue
      allow(BucketUtilities).to receive(:move_log_file_to_bucket).and_return(nil)
      @written = Hash.new { |hash, key| hash[key] = [] }
      @on_write_entry = nil # Called before each entry is written, e.g. to raise a write error
      allow(TextLogWriter).to receive(:new).and_wrap_original do |original, remote_log_directory, *args|
        writer = original.call(remote_log_directory, *args, cycle_thread: false)
        allow(writer).to receive(:write_entry).and_wrap_original do |write_entry, time, data|
          @on_write_entry&.call
          write_entry.call(time, data)
          @written[remote_log_directory] << JSON.parse(data)['message']
        end
        writer
      end
      @tlm = TextLogMicroservice.new('DEFAULT__OPENC3__LOG')
    end

    after(:each) do
      @tlm.shutdown
    end

    # Behaves like XREAD BLOCK: returns up to count entries from each requested
    # stream and only blocks for the timeout when none of them has entries
    def fake_xread(streams)
      blocked_ms_with_backlog = 0
      allow(Topic).to receive(:read_topics) do |topics, _offsets = nil, timeout_ms = 1000, count = nil, &block|
        count ||= 1000
        result = {}
        topics.each do |topic|
          messages = streams[topic].shift(count)
          result[topic] = messages unless messages.empty?
        end
        if result.empty?
          if streams.values.all?(&:empty?)
            @tlm.instance_variable_set(:@cancel_thread, true)
          else
            # Blocked on an empty stream while another one still had a backlog
            blocked_ms_with_backlog += timeout_ms
          end
        end
        result.each do |topic, messages|
          messages.each { |msg_id, msg_hash| block.call(topic, msg_id, msg_hash, nil) }
        end
        result
      end
      -> { blocked_ms_with_backlog }
    end

    def messages(prefix, num)
      now = Time.now
      Array.new(num) do |i|
        ["#{(now.to_f * 1000).to_i}-#{i}", { 'time' => now.to_nsec_from_epoch.to_s, 'message' => "#{prefix} #{i}" }]
      end
    end

    it "reads all its topics in one read so an empty topic doesn't throttle a busy one" do
      streams = { DEFAULT_TOPIC => messages('DEFAULT', 3000), NOSCOPE_TOPIC => messages('NOSCOPE', 1) }
      blocked_ms = fake_xread(streams)

      @tlm.run

      expect(blocked_ms.call).to eql 0
      expect(@written['DEFAULT/text_logs/openc3_log_messages']).to eql Array.new(3000) { |i| "DEFAULT #{i}" }
      expect(@written['NOSCOPE/text_logs/openc3_log_messages']).to eql ['NOSCOPE 0']
    end

    it "starts its counters at 0 under the names the metrics API sums" do
      data = @tlm.instance_variable_get(:@metric).data
      expect(data['text_log_total']['value']).to eql 0
      expect(data['text_log_error_total']['value']).to eql 0
      expect(data).to_not have_key('text_error_total')
    end

    it "counts each logged message once" do
      fake_xread({ DEFAULT_TOPIC => messages('DEFAULT', 5), NOSCOPE_TOPIC => messages('NOSCOPE', 2) })

      @tlm.run

      expect(@tlm.count).to eql 7
      expect(@tlm.instance_variable_get(:@metric).data['text_log_total']['value']).to eql 7
    end

    it "doesn't count messages that fail to be written" do
      fake_xread({ DEFAULT_TOPIC => messages('DEFAULT', 3), NOSCOPE_TOPIC => [] })
      calls = 0
      @on_write_entry = lambda do
        calls += 1
        raise Errno::ENOSPC if calls == 2
      end

      @tlm.run

      expect(@written['DEFAULT/text_logs/openc3_log_messages']).to eql ['DEFAULT 0', 'DEFAULT 2']
      expect(@tlm.count).to eql 2
      expect(@tlm.instance_variable_get(:@metric).data['text_log_total']['value']).to eql 2
      expect(@tlm.instance_variable_get(:@metric).data['text_log_error_total']['value']).to eql 1
    end
  end
end
