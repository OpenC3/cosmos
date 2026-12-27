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

require 'openc3'
OpenC3.require_file 'openc3/api/api'
OpenC3.require_file 'openc3/models/cvt_model'

# Sends current values as they change, for displays which would otherwise have to
# call get_tlm_values many times a second. The values are the same, including
# limits states, STALE and overrides.
class TlmValuesApi
  include OpenC3::Api

  MIN_PERIOD = 0.02 # seconds
  MAX_PERIOD = 3600.0
  # Values this old will do, unless they're checked even more often
  MAX_CACHE_TIME = 0.1
  STALE_TIME = 30
  KILL_TIMEOUT_SECONDS = 1.1

  Poll = Struct.new(:version, :index, :period, :items, :due, :sent)

  def initialize(subscription_key, scope:)
    @subscription_key = subscription_key
    @scope = scope
    @polls = []
    @mutex = Mutex.new
    @changed = ConditionVariable.new
    @killed = false
    @thread = nil
  end

  # Replaces everything that is sent
  #
  # data format:
  # version: returned in each message, so the client can tell which set it belongs to
  # token: authorization token
  # polls: [ { period: seconds between checks for new values,
  #            items: [ TARGET__PACKET__ITEM__VALUETYPE ] as for get_tlm_values } ]
  #
  # Messages are { version, poll, values }, where poll is an index in polls and values is
  # the JSON of [[index in items, value, limits state], ...]. The first message of a poll
  # has all of its items, and later ones just those which changed. A poll which
  # can't be read is dropped after sending { version, poll, error }.
  def set(data)
    polls = []
    polls = data['polls'].each_with_index.map { |poll, index| build_poll(data, poll, index) }
  ensure
    # Also after an error, because the client no longer expects the previous ones
    replace(polls)
  end

  def kill
    @mutex.synchronize do
      @killed = true
      @changed.signal
    end
    @thread&.join(KILL_TIMEOUT_SECONDS)
  end

  private

  def now
    Process.clock_gettime(Process::CLOCK_MONOTONIC)
  end

  def build_poll(data, poll, index)
    items = poll['items'].map do |item|
      parts = item.to_s.upcase.split('__')
      raise ArgumentError, "items must be formatted as TGT__PKT__ITEM__TYPE" unless parts.length.between?(4, 5)

      parts
    end
    items.flat_map { |target_name, packet_name, item_name| packets_of(target_name, packet_name, item_name) }.uniq.each do |target_name, packet_name|
      authorize(permission: 'tlm', target_name: target_name, packet_name: packet_name, manual: false, scope: @scope, token: data['token'])
    end
    Poll.new(data['version'], index, Float(poll['period']).clamp(MIN_PERIOD, MAX_PERIOD), items, now(), [])
  end

  # Which packet is the LATEST can change later, so every candidate has to be allowed
  def packets_of(target_name, packet_name, item_name)
    return [[target_name, packet_name]] unless packet_name == 'LATEST'

    _tlm_packet_names(target_name, packet_name, item_name, scope: @scope).map { |name| [target_name, name] }
  end

  def replace(polls)
    @mutex.synchronize do
      return if @killed

      @polls = polls
      @thread = Thread.new { run() } unless polls.empty? or @thread&.alive?
      @changed.signal
    end
  end

  def run
    while (poll = wait_for_due_poll())
      send_changes(poll)
    end
  rescue => e
    OpenC3::Logger.error("#{self.class.name} unexpectedly died\n#{e.formatted}")
  end

  # Returns nil once killed
  def wait_for_due_poll
    @mutex.synchronize do
      until @killed
        poll = @polls.min_by(&:due)
        wait = poll.due - now() if poll
        if poll and wait <= 0
          # Skips the checks there was no time for rather than catching up
          poll.due = [poll.due + poll.period, now()].max
          return poll
        end
        @changed.wait(@mutex, wait)
      end
    end
  end

  def send_changes(poll)
    # as_json also makes NaN equal to itself
    values = current_values(poll).as_json
    changes = values.each_with_index.filter_map do |(value, state), index|
      [index, value, state] unless poll.sent[index] == [value, state]
    end
    poll.sent = values
    transmit(poll, 'values' => JSON.generate(changes)) unless changes.empty?
  rescue => e
    OpenC3::Logger.warn("Current values can't be sent: #{e.class}: #{e.message}", scope: @scope)
    @mutex.synchronize { @polls -= [poll] }
    transmit(poll, 'error' => "#{e.class}: #{e.message}")
  end

  def current_values(poll)
    cache_timeout = [MAX_CACHE_TIME, poll.period / 2].min
    packets = {}
    latest = _tlm_latest_packets(poll.items, cache_timeout: cache_timeout, scope: @scope, packets: packets)
    items = poll.items.map do |target_name, packet_name, item_name, value_type|
      packet_name = latest[target_name][item_name] if packet_name == 'LATEST'
      [target_name, packet_name, item_name, value_type]
    end
    OpenC3::CvtModel.get_tlm_values(items, stale_time: STALE_TIME, cache_timeout: cache_timeout, scope: @scope, packets: packets)
  end

  # values are a JSON String so that clients can parse large integers without losing digits
  def transmit(poll, message)
    ActionCable.server.broadcast(@subscription_key, { 'version' => poll.version, 'poll' => poll.index, **message })
  end
end
