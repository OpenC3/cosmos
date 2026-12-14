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

RSpec.describe ChatController, type: :controller do
  it 'reports that model listing needs COSMOS Enterprise' do
    post :models, params: { provider: 'anthropic', scope: 'DEFAULT' }
    expect(response).to have_http_status(:not_implemented)
    expect(JSON.parse(response.body)['message']).to match(/only available in COSMOS Enterprise/)
  end
end
