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
require 'tmpdir'
require 'openc3'
require 'openc3/packets/packet_config'
require 'openc3/packets/commands'

# test/integration/cmd_tlm/generate_cmd_tlm.rb builds the BIG target used by
# the benchmarks and the performance tests, so every generated command has to
# be sendable as generated.
module OpenC3
  describe 'generate_cmd_tlm.rb' do
    SCRIPT = File.expand_path(File.join(__dir__, '..', '..', '..', 'test', 'integration', 'cmd_tlm', 'generate_cmd_tlm.rb'))

    # 4 states per item and parameter, like the default sizes, over 10 packets
    # so packet IDs go past the S0-S3 state values
    SIZES = %w(
      --tlm-packets 10 --tlm-items 40 --tlm-states 160 --tlm-item1-states 4
      --cmd-packets 10 --cmd-params 40 --cmd-states 160 --cmd-param1-states 4
      --desc-min 5 --desc-max 10
    ).freeze

    # Later args override SIZES
    def generate(dir, *args)
      output, status = Open3.capture2e('ruby', SCRIPT, '-o', dir, *SIZES, *args)
      expect(status.success?).to be(true), output
      config = PacketConfig.new
      config.process_file(File.join(dir, 'targets', 'BIG', 'cmd_tlm', 'cmd.txt'), 'BIG')
      config.process_file(File.join(dir, 'targets', 'BIG', 'cmd_tlm', 'tlm.txt'), 'BIG')
      config
    end

    it 'builds every command with all its parameters at their defaults' do
      Dir.mktmpdir do |dir|
        config = generate(dir, '--vehicles', '0')
        commands = Commands.new(config)
        errors = []
        config.commands['BIG'].each do |name, packet|
          # Command Sender sends every parameter, the ID parameter included
          params = {}
          packet.sorted_items.each do |item|
            params[item.name] = item.default unless Packet::RESERVED_ITEM_NAMES.include?(item.name)
          end
          begin
            commands.build_cmd('BIG', name, params, true)
          rescue RangeError => e
            errors << e.message
          end
        end
        expect(errors).to be_empty
        config.commands['BIG'].each do |name, packet|
          opcode = packet.get_item('OPCODE')
          expect(opcode.states).to eql({ name => opcode.id_value })
        end
      end
    end

    it 'gives every telemetry ID item a state for its own value' do
      Dir.mktmpdir do |dir|
        # Every item is in a limits group and every other one gets LIMITS. An odd
        # number of items per packet alternates the ID items between the two.
        config = generate(dir, '--tlm-items', '1010', '--tlm-states', '4040', '--vehicles', '1', '--limits-group-items', '1010')
        expect(config.telemetry['BIG'].values.count { |packet| packet.get_item('PKT_ID').states }).to be > 0
        config.telemetry['BIG'].each do |name, packet|
          pkt_id = packet.get_item('PKT_ID')
          # A limits group item with LIMITS can't have states
          next if pkt_id.limits.values

          expect(pkt_id.states).to eql({ name => pkt_id.id_value })
        end
      end
    end

    it 'keeps the requested number of states' do
      Dir.mktmpdir do |dir|
        config = generate(dir, '--vehicles', '0')
        %w(commands telemetry).each do |type|
          states = config.public_send(type)['BIG'].values.sum do |packet|
            packet.sorted_items.sum { |item| item.states ? item.states.length : 0 }
          end
          expect(states).to eql(160)
        end
      end
    end
  end
end
