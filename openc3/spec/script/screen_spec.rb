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

require 'spec_helper'
require 'openc3'
require 'openc3/script'

module OpenC3
  describe Script do
    before(:each) do
      @requests = []
      @response = double("response", status: 200, body: 'SCREEN')
      @api_server = double("api_server")
      allow(@api_server).to receive(:request) do |*args, **kwargs|
        @requests << [args, kwargs]
        @response
      end
      $api_server = @api_server
    end

    after(:each) do
      $api_server = nil
    end

    describe "get_screen_list" do
      it "names screens by their path under screens without the extension" do
        filenames = [
          'INST/screens/adcs.txt',
          'INST/screens/hs.txt*',
          'INST/screens/sub/nested.txt',
          'INST/screens/sub/dir/deep.txt*',
          'INST2/screens/adcs.txt',
        ]
        allow(@response).to receive(:body).and_return(JSON.generate(filenames))
        expected = {
          'INST' => ['ADCS', 'HS', 'SUB/NESTED', 'SUB/DIR/DEEP'],
          'INST2' => ['ADCS'],
        }
        expect(get_screen_list()).to eql(expected)
      end
    end

    describe "get_screen_definition" do
      it "requests a screen in a subdirectory" do
        expect(get_screen_definition('inst', 'sub/nested')).to eql 'SCREEN'
        args, _kwargs = @requests[0]
        expect(args).to eql ['get', '/openc3-api/screen/INST/SUB/NESTED']
      end
    end
  end
end
