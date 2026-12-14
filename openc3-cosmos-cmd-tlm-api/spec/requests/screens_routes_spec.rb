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

RSpec.describe 'Screen routes', type: :routing do
  it 'routes GET of a screen to screens#show' do
    expect(get: '/openc3-api/screen/INST/ADCS').to route_to(
      controller: 'screens', action: 'show', target: 'INST', screen: 'ADCS'
    )
  end

  it 'routes GET of a screen in a subdirectory to screens#show' do
    expect(get: '/openc3-api/screen/INST/SUB/DIR/ADCS').to route_to(
      controller: 'screens', action: 'show', target: 'INST', screen: 'SUB/DIR/ADCS'
    )
  end

  it 'keeps a dot in the screen name' do
    expect(get: '/openc3-api/screen/INST/ADCS.V2').to route_to(
      controller: 'screens', action: 'show', target: 'INST', screen: 'ADCS.V2'
    )
  end

  it 'routes DELETE of a screen in a subdirectory to screens#destroy' do
    expect(delete: '/openc3-api/screen/INST/SUB/ADCS').to route_to(
      controller: 'screens', action: 'destroy', target: 'INST', screen: 'SUB/ADCS'
    )
  end
end
