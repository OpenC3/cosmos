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

class TlmValuesChannel < ApplicationCable::Channel
  include ApplicationCable::BroadcasterChannel

  broadcaster_prefix 'tlm_values'

  # Replaces what this subscription sends. See TlmValuesApi#set for the data.
  def set(data)
    # There's no broadcaster if this races a rejected or closed subscription
    broadcaster()&.set(data)
  rescue OpenC3::AuthError, OpenC3::ForbiddenError
    transmit({ 'version' => data['version'], 'error' => 'unauthorized' })
  rescue => e
    transmit({ 'version' => data['version'], 'error' => "#{e.class}: #{e.message}" })
  end

  private

  def create_broadcaster
    TlmValuesApi.new(subscription_key, scope: scope)
  end
end
