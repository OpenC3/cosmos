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

require 'spec_helper'
require 'openc3/models/environment_model'

module OpenC3
  describe EnvironmentModel, type: :model do
    before(:each) do
      mock_redis()
    end

    describe "self.names" do
      it "returns the sorted names in the scope" do
        EnvironmentModel.new(name: 'b', key: 'K2', value: 'V2', scope: 'DEFAULT').create
        EnvironmentModel.new(name: 'a', key: 'K1', value: 'V1', scope: 'DEFAULT').create
        EnvironmentModel.new(name: 'c', key: 'K3', value: 'V3', scope: 'OTHER').create
        expect(EnvironmentModel.names(scope: 'DEFAULT')).to eql %w(a b)
        expect(EnvironmentModel.names(scope: 'OTHER')).to eql %w(c)
      end
    end
  end
end
