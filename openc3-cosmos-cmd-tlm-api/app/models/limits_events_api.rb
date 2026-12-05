# encoding: ascii-8bit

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

require_relative 'topics_thread'
OpenC3.require_file 'openc3/topics/limits_event_topic'

# The limits event stream keeps only ~1000 events, so a burst bigger than that
# (e.g. every item in a large target going red) can trim events before they're
# read. Clients can't tell, so this sends a LIMITS_EVENTS_TRIMMED event first
# and they reload the current limits state (get_out_of_limits).
class LimitsEventsThread < TopicsThread
  def initialize(topics, subscription_key, history_count = 0, scope:)
    super(topics, subscription_key, history_count)
    @scope = scope
  end

  def thread_body
    previous_offset = @offsets[0]
    checked = false
    results = []
    OpenC3::Topic.read_topics(@topics, @offsets, 1000, @max_batch_size) do |topic, msg_id, msg_hash, _redis|
      # Any gap is before the first event in a read so only check once per read.
      # Check after the read starts so a trim just before it isn't missed.
      unless checked
        checked = true
        results << trimmed_message if OpenC3::LimitsEventTopic.events_trimmed?(previous_offset, scope: @scope)
      end
      @offsets[@offset_index_by_topic[topic]] = msg_id
      results << msg_hash
      if results.length >= @max_batch_size
        transmit_results(results)
        results.clear
      end
      break if @cancel_thread
    end
    transmit_results(results)
  end

  def trimmed_message
    event = {
      type: 'LIMITS_EVENTS_TRIMMED',
      time_nsec: Time.now.to_nsec_from_epoch,
      message: 'Too many limits events arrived at once and some were missed. Reloading the current limits state.',
    }
    { 'event' => JSON.generate(event) }
  end
end

class LimitsEventsApi
  def initialize(subscription_key, history_count = 0, scope:)
    topics = ["#{scope}__openc3_limits_events"]
    @thread = LimitsEventsThread.new(topics, subscription_key, history_count, scope: scope)
    @thread.start
  end

  def kill
    @thread.stop
  end
end
