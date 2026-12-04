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
require 'openc3/microservices/multi_microservice'
require 'openc3/models/microservice_model'

module OpenC3
  describe MultiMicroservice do
    let(:name) { 'DEFAULT__MULTIGROUP__HK' }

    before(:each) do
      mock_redis()
      allow(System).to receive(:setup_targets)
      MicroserviceModel.new(name: name, scope: 'DEFAULT').create
      MicroserviceModel.new(name: 'DEFAULT__DECOM__B', parent: name, target_names: ['B'], cmd: ['ruby', 'decom_microservice.rb'], scope: 'DEFAULT').create
      MicroserviceModel.new(name: 'DEFAULT__DECOM__A', parent: name, target_names: ['A'], cmd: ['ruby', 'decom_microservice.rb'], scope: 'DEFAULT').create
      MicroserviceModel.new(name: 'DEFAULT__PACKETLOG__A', parent: name, cmd: ['ruby', 'log_microservice.rb'], scope: 'DEFAULT').create
      MicroserviceModel.new(name: 'DEFAULT__DECOM__C', parent: name, target_names: ['C'], enabled: false, scope: 'DEFAULT').create
      MicroserviceModel.new(name: 'DEFAULT__DECOM__D', parent: 'DEFAULT__MULTI__D', target_names: ['D'], scope: 'DEFAULT').create
      @mm = MultiMicroservice.new(name)
    end

    after(:each) do
      @mm.shutdown
    end

    it "leaves System for its children" do
      # Its own setup would build an empty System, and the first setup decides
      # which targets System has, so only run sets it up (for its children)
      expect(System).not_to receive(:setup_targets)
      MultiMicroservice.new(name).shutdown
    end

    it "runs the microservices given on the command line" do
      stub_const('ARGV', ['DEFAULT__DECOM__D', 'DEFAULT__PACKETLOG__A'])
      expect(@mm.child_models.map(&:name)).to eql ['DEFAULT__DECOM__D', 'DEFAULT__PACKETLOG__A']
    end

    it "otherwise runs the enabled microservices that name it as their parent" do
      stub_const('ARGV', [])
      expect(@mm.child_models.map(&:name)).to eql ['DEFAULT__DECOM__A', 'DEFAULT__DECOM__B', 'DEFAULT__PACKETLOG__A']
    end

    it "sets up System for every child's targets before starting them" do
      stub_const('ARGV', [])
      threads = []
      allow(Thread).to receive(:new) { |&_block| threads << double('thread'); threads[-1] }
      allow(ThreadManager.instance).to receive(:register)
      allow(ThreadManager.instance).to receive(:monitor)
      allow(ThreadManager.instance).to receive(:shutdown)
      expect(System).to receive(:setup_targets).with(['A', 'B'], anything, scope: 'DEFAULT', descriptions: false).ordered
      expect(Thread).to receive(:new).exactly(3).times.ordered
      @mm.run
      expect(ThreadManager.instance).to have_received(:register).exactly(3).times
    end

    it "starts no children once shutdown has started" do
      stub_const('ARGV', [])
      allow(ThreadManager.instance).to receive(:monitor)
      @mm.shutdown
      expect(Thread).not_to receive(:new)
      expect(ThreadManager.instance).not_to receive(:register)
      @mm.run
      expect(ThreadManager.instance).not_to have_received(:monitor)
    end

    it "doesn't create a child whose thread starts after shutdown" do
      # The operator can stop the process while the child threads are starting
      stub_const('ARGV', [])
      blocks = []
      allow(Thread).to receive(:new) { |&block| blocks << block; double('thread') }
      allow(ThreadManager.instance).to receive(:register)
      allow(ThreadManager.instance).to receive(:monitor)
      allow(ThreadManager.instance).to receive(:shutdown)
      @mm.run
      expect(blocks.length).to eql 3
      @mm.shutdown
      expect(OpenC3).not_to receive(:set_working_dir)
      blocks.each(&:call)
    end

    it "sizes the Redis connection pools for its children" do
      models = [MicroserviceModel.new(name: 'DEFAULT__DECOM__X', db_shard: 1, scope: 'DEFAULT')] * 150
      MultiMicroservice.ensure_pool_sizes(models)
      # Two connections per child on top of the default, on shard 0 and every child's shard
      [0, 1].each do |db_shard|
        expect(Store.instance(db_shard: db_shard).pool_size).to eql 400
        expect(EphemeralStore.instance(db_shard: db_shard).pool_size).to eql 400
      end
    end

    it "waits for a shutdown if it has no children" do
      stub_const('ARGV', [])
      empty = MultiMicroservice.new('DEFAULT__MULTIGROUP__EMPTY')
      thread = Thread.new { empty.run }
      sleep 0.1
      expect(thread).to be_alive
      empty.shutdown
      # Shutdown also stops metrics, which can take a moment on a busy machine
      thread.join(10)
      expect(thread).to_not be_alive
    end

    it "stops without an error when shutdown cancels its sleep before setting cancel_thread" do
      stub_const('ARGV', [])
      empty = MultiMicroservice.new('DEFAULT__MULTIGROUP__EMPTY')
      thread = Thread.new { empty.run }
      thread.report_on_exception = false
      sleep 0.1 until empty.instance_variable_get(:@sleeper)
      # shutdown cancels the sleeper and then logs before it sets cancel_thread
      empty.instance_variable_get(:@sleeper).cancel
      expect(thread.join(5)).to_not be_nil
      expect { thread.value }.to_not raise_error
      empty.shutdown
    end
  end
end
