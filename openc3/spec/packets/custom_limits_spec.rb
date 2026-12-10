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
require 'openc3/packets/custom_limits'

module OpenC3
  describe CustomLimits do
    describe "call" do
      it "raises an exception" do
        expect { CustomLimits.new.call(nil, nil, nil, :DEFAULT) }.to raise_error(/defined by subclass/)
      end
    end

    describe "reset" do
      it "does nothing by default" do
        expect(CustomLimits.new.reset).to be_nil
      end
    end

    describe "to_s" do
      it "returns the class name without the module" do
        stub_const("OpenC3::MyLimits", Class.new(CustomLimits))
        expect(MyLimits.new.to_s).to eql 'MyLimits'
      end
    end

    describe "filename and params" do
      it "are set by the parser" do
        limits = CustomLimits.new
        expect(limits.filename).to be_nil
        expect(limits.params).to eql []
        limits.filename = 'my_limits.rb'
        limits.params = ['1']
        expect(limits.filename).to eql 'my_limits.rb'
        expect(limits.params).to eql ['1']
      end
    end
  end
end
