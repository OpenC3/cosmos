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
require 'openc3/utilities/process_manager'

module OpenC3
  describe ProcessManagerProcess do
    before(:each) do
      mock_redis()
    end

    def start_process(pid)
      child = spy('ChildProcess', pid: pid)
      allow(ChildProcess).to receive(:build).and_return(child)
      process = ProcessManagerProcess.new(
        ['ruby', '/openc3/bin/openc3cli', 'load', 'plugin.gem', 'DEFAULT'],
        'plugin_install', 'plugin.gem', Time.now + 3600, scope: 'DEFAULT'
      )
      capture_io { process.start }
      process
    end

    describe "start" do
      it "creates a Running status named for the host and pid" do
        process = start_process(1234)
        expect(process.name).to start_with("#{Socket.gethostname}__1234__")
        status = ProcessStatusModel.get(name: process.name, scope: 'DEFAULT')
        expect(status['state']).to eql 'Running'
        expect(status['process_type']).to eql 'plugin_install'
        expect(status['detail']).to eql 'plugin.gem'
      end

      it "starts when a status from before a restart has the same host and pid" do
        # After a container restart the hostname is the same and pids start low
        # again, so a status left over from before the restart can share the
        # host and pid of a new process
        old_name = "#{Socket.gethostname}__1234"
        ProcessStatusModel.new(name: old_name, process_type: 'plugin_install', detail: 'old.gem', state: 'Complete', scope: 'DEFAULT').create

        process = start_process(1234)
        expect(process.name).not_to eql old_name
        expect(ProcessStatusModel.get(name: process.name, scope: 'DEFAULT')['detail']).to eql 'plugin.gem'
        # The old status is left alone for anyone still looking at it
        expect(ProcessStatusModel.get(name: old_name, scope: 'DEFAULT')['detail']).to eql 'old.gem'
      end

      it "gives processes with the same pid different names" do
        first = start_process(1234)
        second = start_process(1234)
        expect(second.name).not_to eql first.name
        expect(ProcessStatusModel.names(scope: 'DEFAULT')).to include(first.name, second.name)
      end
    end
  end
end
