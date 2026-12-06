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
require 'open3'
require 'rbconfig'

describe 'Standalone model loading' do
  %w(interface_status_model metric_model microservice_status_model).each do |model|
    it "loads the db_shard resolver when requiring #{model}" do
      # spec_helper loads the resolver indirectly, so use a fresh process to
      # exercise the dependencies available to a standalone model consumer.
      _stdout, stderr, status = Open3.capture3(
        RbConfig.ruby, '-I', File.expand_path('../../lib', __dir__),
        '-e', 'require ARGV.fetch(0); OpenC3::DbShardResolver',
        "openc3/models/#{model}"
      )
      expect(status.success?).to be(true), stderr
    end
  end
end
