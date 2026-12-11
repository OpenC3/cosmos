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
require 'openc3'
require 'openc3/utilities/python_proxy'

module OpenC3
  describe PythonProxy do
    describe "CustomLimits" do
      it "exposes the filename" do
        proxy = PythonProxy.new('CustomLimits', 'temp_rise_limits.py', '4')
        expect(proxy.filename).to eql 'temp_rise_limits.py'
      end
    end
  end
end
