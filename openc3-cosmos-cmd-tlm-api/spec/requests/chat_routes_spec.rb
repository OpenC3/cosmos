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

RSpec.describe 'AI chat routes', type: :routing do
  # The route table is inspected directly because core resolves the controller
  # to a stub class that the Rails route recognizers cannot introspect
  def recognize(verb, path)
    route = Rails.application.routes.routes.find do |r|
      r.verb == verb.to_s.upcase && r.path.spec.to_s.delete_suffix("(.:format)") == "/openc3-api#{path}"
    end
    route && route.requirements.slice(:controller, :action)
  end

  {
    [:post, '/chat/stream'] => 'stream',
    [:get, '/chat/config'] => 'config_show',
    [:post, '/chat/config'] => 'config_update',
    [:post, '/chat/models'] => 'models',
  }.each do |(verb, path), action|
    it "routes #{verb.upcase} #{path} to chat##{action}" do
      expect(recognize(verb, path)).to eq(controller: 'chat', action: action)
    end
  end
end
