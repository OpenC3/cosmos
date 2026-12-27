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

RSpec.describe TlmValuesChannel, :type => :channel do
  let(:registry) { ApplicationCable::BroadcasterRegistry }

  before(:each) do
    mock_redis
    allow(ActionCable.server).to receive(:broadcast)
    stub_connection uuid: '12345', scope: 'DEFAULT'
  end
  after(:each) { registry.unregister('tlm_values_12345') }

  it "sends to its own subscription" do
    subscribe()
    expect(subscription).to be_confirmed
    expect(subscription).to have_stream_from('tlm_values_12345')
    expect(registry.get('tlm_values_12345')).to be_a(TlmValuesApi)
    unsubscribe()
    expect(registry.registered?('tlm_values_12345')).to be false
  end

  it "passes on what to send" do
    subscribe()
    data = { 'version' => 1, 'polls' => [] }
    expect(registry.get('tlm_values_12345')).to receive(:set).with(data)
    subscription.set(data)
  end

  it "reports what it can't send without ending the subscription" do
    subscribe()
    subscription.set({ 'version' => 2, 'polls' => [{ 'period' => 1, 'items' => ['INST'] }] })
    expect(transmissions.last).to include('version' => 2, 'error' => /must be formatted as/)

    allow(registry.get('tlm_values_12345')).to receive(:authorize).and_raise(OpenC3::ForbiddenError)
    subscription.set({ 'version' => 3, 'polls' => [{ 'period' => 1, 'items' => ['INST__PKT__ITEM__RAW'] }] })
    expect(transmissions.last).to eql({ 'version' => 3, 'error' => 'unauthorized' })
    expect(subscription).not_to be_rejected
  end

  it "ignores a request which races an unsubscribe" do
    subscribe()
    registry.unregister('tlm_values_12345')
    expect { subscription.set({ 'version' => 1, 'polls' => [] }) }.not_to(change { transmissions.length })
    expect(subscription).not_to be_rejected
  end
end
