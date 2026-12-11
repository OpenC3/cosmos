# encoding: ascii-8bit

# Copyright 2026 OpenC3, Inc.
# All Rights Reserved.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
# See LICENSE.md for more details.

# This file may also be used under the terms of a commercial license
# if purchased from OpenC3, Inc.

# Tells every Script Runner (and the running script count in the navigation
# bar) when a script starts or completes (scripts/run_script.rb) and when a
# script's lock is taken or released (ScriptsController#broadcast_lock).
# Shared by all scopes: each message carries its scope.
class AllScriptsChannel < ApplicationCable::Channel
  STREAM = "script-api:all-scripts-channel"

  def subscribed
    # Defensive: if the auth before_subscribe callback rejected us, skip work.
    return if subscription_rejected?
    stream_from STREAM
  end
end
