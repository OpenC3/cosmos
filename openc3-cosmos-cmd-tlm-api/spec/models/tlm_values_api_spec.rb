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

RSpec.describe TlmValuesApi, type: :model do
  let(:messages) { Queue.new }
  let(:api) { TlmValuesApi.new('key', scope: 'DEFAULT') }

  before(:each) do
    mock_redis
    # Values cached by other examples
    OpenC3::CvtModel.class_variable_set(:@@packet_cache, {})
    OpenC3::CvtModel.class_variable_set(:@@override_cache, {})
    allow(ActionCable.server).to receive(:broadcast) { |_key, message| messages << message }
    write('X' => 1, 'Y' => 2, 'Y__L' => 'RED_HIGH')
  end
  after(:each) { api.kill }

  # Like another process would, so nothing is in this one's cache
  def write(packet_name = 'STICKS', time: Time.now.to_f, **values)
    hash = { 'RECEIVED_TIMESECONDS' => time, 'PACKET_TIMESECONDS' => time }.merge(values)
    OpenC3::Store.hset('DEFAULT__tlm__PAD', packet_name, JSON.generate(hash.as_json, allow_nan: true))
  end

  def set(*polls, version: 1)
    api.set({ 'version' => version, 'token' => 'secret', 'polls' => polls.map { |period, *items| { 'period' => period, 'items' => items } } })
  end

  def receive_message
    message = messages.pop(timeout: 5)
    raise 'Nothing was sent' unless message

    message['values'] ? message.merge('values' => JSON.parse(message['values'])) : message
  end

  # A check which had already started still sends what it reads. Clients ignore that
  # because of its version.
  def expect_nothing_more_for(item_name)
    write(item_name => 100)
    messages.pop(timeout: 0.2)
    write(item_name => 101)
    expect(messages.pop(timeout: 0.2)).to be_nil
  end

  it "sends every item first and then only what changed" do
    set([0.02, 'PAD__STICKS__X__CONVERTED', 'PAD__STICKS__Y__CONVERTED__LIMITS', 'PAD__STICKS__NOPE__RAW'], version: 7)
    expect(receive_message).to eql({ 'version' => 7, 'poll' => 0, 'values' => [[0, 1, nil], [1, 2, 'RED_HIGH'], [2, nil, nil]] })
    write('X' => 5, 'Y' => 2, 'Y__L' => 'RED_HIGH')
    expect(receive_message['values']).to eql [[0, 5, nil]]
    write('X' => 5, 'Y' => 2, 'Y__L' => 'GREEN')
    expect(receive_message['values']).to eql [[1, 2, 'GREEN']]
    # The packet keeps coming in without a change
    write('X' => 5, 'Y' => 2, 'Y__L' => 'GREEN')
    expect(messages.pop(timeout: 0.2)).to be_nil
  end

  it "sends the values get_tlm_values returns" do
    set([0.02, 'PAD__STICKS__X__CONVERTED'])
    expect(receive_message['values']).to eql [[0, 1, nil]]
    OpenC3::CvtModel.override('PAD', 'STICKS', 'X', 9, type: :CONVERTED, scope: 'DEFAULT')
    expect(receive_message['values']).to eql [[0, 9, nil]]
    OpenC3::CvtModel.normalize('PAD', 'STICKS', 'X', scope: 'DEFAULT')
    expect(receive_message['values']).to eql [[0, 1, nil]]
    write('X' => 1, time: Time.now.to_f - 31)
    expect(receive_message['values']).to eql [[0, 1, 'STALE']]
  end

  it "follows the latest packet" do
    allow(OpenC3::TargetModel).to receive(:get_item_to_packet_map).and_return({ 'X' => ['STICKS', 'OTHER'] })
    write('OTHER', 'X' => 20, time: Time.now.to_f - 5)
    expect(api).to receive(:authorize).with(hash_including(packet_name: 'STICKS'))
    expect(api).to receive(:authorize).with(hash_including(packet_name: 'OTHER'))
    set([0.02, 'PAD__LATEST__X__RAW'])
    expect(receive_message['values']).to eql [[0, 1, nil]]
    write('OTHER', 'X' => 21, time: Time.now.to_f + 5)
    expect(receive_message['values']).to eql [[0, 21, nil]]
  end

  it "sends large integers and values which aren't numbers like the API" do
    write('X' => (2**64) - 1, 'Y' => Float::NAN)
    set([0.02, 'PAD__STICKS__X__RAW', 'PAD__STICKS__Y__RAW'])
    message = messages.pop(timeout: 5)
    expect(message['values']).to eql '[[0,18446744073709551615,null],[1,{"json_class":"Float","raw":"NaN"},null]]'
    write('X' => 1, 'Y' => Float::NAN)
    expect(receive_message['values']).to eql [[0, 1, nil]]
  end

  it "checks each poll as often as it asks for" do
    set([0.02, 'PAD__STICKS__X__RAW'], [3600, 'PAD__STICKS__Y__RAW'])
    expect([receive_message, receive_message].map { |message| message['poll'] }).to eql [0, 1]
    write('X' => 3, 'Y' => 4)
    expect(receive_message).to include('poll' => 0, 'values' => [[0, 3, nil]])
    expect(messages.pop(timeout: 0.2)).to be_nil
  end

  it "keeps periods within limits" do
    set([0, 'PAD__STICKS__X__RAW'], [1e9, 'PAD__STICKS__Y__RAW'])
    expect(api.instance_variable_get(:@polls).map(&:period)).to eql [0.02, 3600.0]
  end

  it "replaces what it sends" do
    set([0.02, 'PAD__STICKS__X__RAW'])
    receive_message
    set([0.02, 'PAD__STICKS__Y__RAW'], version: 2)
    expect(receive_message).to eql({ 'version' => 2, 'poll' => 0, 'values' => [[0, 2, 'RED_HIGH']] })
    write('X' => 8, 'Y' => 2, 'Y__L' => 'RED_HIGH')
    expect(messages.pop(timeout: 0.2)).to be_nil
    set(version: 3)
    expect_nothing_more_for('Y')
  end

  it "drops a poll it can't read and keeps the others" do
    allow(OpenC3::Logger).to receive(:warn)
    set([0.02, 'GONE__STICKS__X__RAW'], [0.02, 'PAD__STICKS__X__RAW'])
    failed, worked = [receive_message, receive_message].sort_by { |message| message['poll'] }
    expect(failed).to include('version' => 1, 'poll' => 0, 'error' => /'GONE STICKS' has no current values/)
    expect(worked['values']).to eql [[0, 1, nil]]
    write('X' => 6)
    expect(receive_message).to include('poll' => 1, 'values' => [[0, 6, nil]])
    expect(OpenC3::Logger).to have_received(:warn).once
  end

  it "checks permissions once and sends nothing without them" do
    expect(api).to receive(:authorize).once.with(hash_including(permission: 'tlm', target_name: 'PAD', packet_name: 'STICKS', scope: 'DEFAULT', token: 'secret'))
    set([0.02, 'PAD__STICKS__X__RAW', 'PAD__STICKS__Y__RAW'])
    receive_message
    expect(api).to receive(:authorize).and_raise(OpenC3::ForbiddenError)
    expect { set([0.02, 'PAD__STICKS__X__RAW'], version: 2) }.to raise_error(OpenC3::ForbiddenError)
    expect_nothing_more_for('X')
  end

  it "stops when the subscription ends" do
    set([3600, 'PAD__STICKS__X__RAW'])
    receive_message
    thread = api.instance_variable_get(:@thread)
    expect(thread).to be_alive
    api.kill
    expect(thread).not_to be_alive
    set([0.02, 'PAD__STICKS__X__RAW'], version: 2)
    expect(messages.pop(timeout: 0.1)).to be_nil
  end
end
