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
require 'openc3/accessors/template_accessor'
require 'openc3/interfaces/protocols/cmd_response_protocol'
require 'openc3/interfaces/interface'
require 'openc3/streams/stream'
require 'openc3/utilities/logger'
require 'openc3/packets/packet_config'
require 'openc3/packets/telemetry'

module OpenC3
  describe CmdResponseProtocol do
    class CmdResponseStream < Stream
      def connect; end

      def connected?; true; end

      def disconnect; end

      def read_nonblock; []; end

      def write(buffer) $write_buffer = buffer; end

      def read; $read_buffer; end
    end

    before(:each) do
      @interface = StreamInterface.new
      allow(@interface).to receive(:connected?) { true }
      $write_buffer = ''
      $read_buffer = ''
      $read_cnt = 0
    end

    # The stub streams below return data forever so cap the read queue rather
    # than letting the read thread buffer the full default budget
    before(:each) do
      @interface.set_option('READ_QUEUE_MAX_SIZE', ['65536'])
    end

    after(:each) do
      # Stop the StreamInterface read thread started by reading
      @interface.stop_read_queue_thread if @interface
    end

    describe "disconnect" do
      it "unblocks writes waiting for responses" do
        @interface.instance_variable_set(:@stream, CmdResponseStream.new)
        @interface.add_protocol(CmdResponseProtocol, [], :READ_WRITE)
        packet = Packet.new('TGT', 'CMD')
        packet.template = "SOUR:VOLT"
        packet.response = ["TGT", "READ_VOLTAGE"]
        packet.restore_defaults
        # write blocks waiting for the response so spawn a thread
        thread = Thread.new { @interface.write(packet) }
        sleep 0.1
        @interface.disconnect
        sleep 0.1
        expect(thread.alive?).to be false
      end
    end

    describe "write" do
      it "works without a response" do
        @interface.instance_variable_set(:@stream, CmdResponseStream.new)
        @interface.add_protocol(CmdResponseProtocol, [], :READ_WRITE)
        packet = Packet.new('TGT', 'CMD')
        packet.append_item("VOLTAGE", 16, :UINT)
        packet.get_item("VOLTAGE").default = 1
        packet.append_item("CHANNEL", 16, :UINT)
        packet.get_item("CHANNEL").default = 2
        packet.template = "SOUR:VOLT <VOLTAGE>, (@<CHANNEL>)"
        packet.accessor = TemplateAccessor.new(packet)
        packet.restore_defaults
        @interface.write(packet)
        expect($write_buffer).to eql("SOUR:VOLT 1, (@2)")
      end

      it "logs an error if it doesn't receive a response" do
        @interface.instance_variable_set(:@stream, CmdResponseStream.new)
        @interface.add_protocol(CmdResponseProtocol, %w(1.5), :READ_WRITE)
        @interface.target_names = ['TGT']
        packet = Packet.new('TGT', 'CMD')
        packet.template = "GO"
        packet.response = ["TGT", "DATA"]
        packet.restore_defaults
        @interface.connect
        start = Time.now
        logger = class_double("OpenC3::Logger").as_stubbed_const(:transfer_nested_constants => true)
        expect(logger).to receive(:error).with("StreamInterface: Timeout waiting for response")
        @interface.write(packet)
        expect(Time.now - start).to be_within(0.1).of(1.5)
      end

      it "disconnects if it doesn't receive a response" do
        @interface.instance_variable_set(:@stream, CmdResponseStream.new)
        @interface.add_protocol(CmdResponseProtocol, %w(1.5 0.02 true), :READ_WRITE)
        @interface.target_names = ['TGT']
        packet = Packet.new('TGT', 'CMD')
        packet.template = "GO"
        packet.response = ["TGT", "DATA"]
        packet.restore_defaults
        @interface.connect
        start = Time.now
        expect { @interface.write(packet) }.to raise_error(/Timeout waiting for response/)
        expect(Time.now - start).to be_within(0.1).of(1.5)
      end

      it "doesn't expect responses for empty response fields" do
        @interface.instance_variable_set(:@stream, CmdResponseStream.new)
        @interface.add_protocol(CmdResponseProtocol, [], :READ_WRITE)
        @interface.target_names = ['TGT']
        packet = Packet.new('TGT', 'CMD')
        packet.template = "GO"
        packet.restore_defaults
        @interface.connect
        logger = class_double("OpenC3::Logger").as_stubbed_const(:transfer_nested_constants => true)
        expect(logger).to_not receive(:error)
        @interface.write(packet)
      end

      it "processes responses with no ID fields" do
        tf = Tempfile.new('unittest')
        tf.puts 'TELEMETRY TGT READ_VOLTAGE BIG_ENDIAN'
        tf.puts '  ACCESSOR TemplateAccessor'
        tf.puts '  TEMPLATE "<VOLTAGE>"'
        tf.puts '  APPEND_ITEM VOLTAGE 16 UINT'
        tf.close
        pc = PacketConfig.new
        pc.process_file(tf.path, "SYSTEM")
        telemetry = Telemetry.new(pc)
        tf.unlink

        allow(System).to receive_message_chain(:telemetry).and_return(telemetry)
        @interface.instance_variable_set(:@stream, CmdResponseStream.new)
        @interface.add_protocol(CmdResponseProtocol, [], :READ_WRITE)
        # Add extra target names to the interface to ensure we grab the correct one
        @interface.target_names = ['BLAH', 'TGT', 'OTHER']
        packet = Packet.new('TGT', 'CMD')
        packet.accessor = TemplateAccessor.new(packet)
        packet.append_item("VOLTAGE", 16, :UINT)
        packet.get_item("VOLTAGE").default = 11
        packet.append_item("CHANNEL", 16, :UINT)
        packet.get_item("CHANNEL").default = 1
        packet.template = "SOUR:VOLT <VOLTAGE>, (@<CHANNEL>)"
        packet.response = ["TGT", "READ_VOLTAGE"]
        packet.restore_defaults
        @interface.connect
        read_result = nil
        $read_buffer = "\x31\x30" # ASCII 31, 30 is '10'
        Thread.new { sleep(0.1); read_result = @interface.read }
        @interface.write(packet)
        sleep 0.15
        expect($write_buffer).to eql("SOUR:VOLT 11, (@1)")
        expect(read_result.read("VOLTAGE")).to eql(10)
      end

      it "releases a write with no response timeout when its response is rejected" do
        response = Packet.new('TGT', 'READ_VOLTAGE')
        response.append_item("LENGTH", 32, :UINT)
        item = response.append_item("DATA", 0, :BLOCK)
        item.variable_bit_size = { 'length_item_name' => 'LENGTH', 'length_bits_per_count' => 8, 'length_value_bit_offset' => 0 }
        response.set_item(item)
        telemetry = double("Telemetry")
        allow(telemetry).to receive(:packet).with('TGT', 'READ_VOLTAGE').and_return(response)
        allow(System).to receive(:telemetry).and_return(telemetry)

        @interface.instance_variable_set(:@stream, CmdResponseStream.new)
        # No response timeout so the write waits until a response arrives
        @interface.add_protocol(CmdResponseProtocol, ['nil'], :READ_WRITE)
        protocol = @interface.read_protocols[0]
        @interface.target_names = ['TGT']
        packet = Packet.new('TGT', 'CMD')
        packet.template = "GO"
        packet.response = ["TGT", "READ_VOLTAGE"]
        packet.restore_defaults
        # LENGTH claims 65536 bytes of DATA but only 2 follow
        $read_buffer = [65536].pack("N") + "\x03\x04"
        @interface.connect
        write_thread = Thread.new { @interface.write(packet) }
        deadline = Time.now + 5
        sleep 0.01 until protocol.instance_variable_get(:@response_packet) or Time.now > deadline
        expect { @interface.read }.to raise_error(VariableBitSizeError)
        expect(write_thread.join(5)).to_not be_nil
        expect($write_buffer).to eql("GO")
      ensure
        # Without the fix the write never returns, so disconnect to release it
        @interface.disconnect
        write_thread&.join(5)
      end
    end

    describe "write_details" do
      it "returns the protocol configuration details" do
        @interface.add_protocol(CmdResponseProtocol, [], :READ_WRITE)
        protocol = @interface.write_protocols[0]
        details = protocol.write_details

        expect(details).to be_a(Hash)
        expect(details['name']).to eq('CmdResponseProtocol')
        expect(details.key?('write_data_input_time')).to be true
        expect(details.key?('write_data_input')).to be true
        expect(details.key?('write_data_output_time')).to be true
        expect(details.key?('write_data_output')).to be true
      end

      it "includes cmd response protocol-specific configuration" do
        @interface.add_protocol(CmdResponseProtocol, %w(2.0 0.05 true), :READ_WRITE)
        protocol = @interface.write_protocols[0]
        details = protocol.write_details

        expect(details['response_timeout']).to eq(2.0)
        expect(details['response_polling_period']).to eq(0.05)
        expect(details['raise_exceptions']).to eq(true)
      end
    end

    describe "read_details" do
      it "returns the protocol configuration details" do
        @interface.add_protocol(CmdResponseProtocol, [], :READ_WRITE)
        protocol = @interface.read_protocols[0]
        details = protocol.read_details

        expect(details).to be_a(Hash)
        expect(details['name']).to eq('CmdResponseProtocol')
        expect(details.key?('read_data_input_time')).to be true
        expect(details.key?('read_data_input')).to be true
        expect(details.key?('read_data_output_time')).to be true
        expect(details.key?('read_data_output')).to be true
      end

      it "includes cmd response protocol-specific configuration" do
        @interface.add_protocol(CmdResponseProtocol, %w(3.0 0.1 false), :READ_WRITE)
        protocol = @interface.read_protocols[0]
        details = protocol.read_details

        expect(details['response_timeout']).to eq(3.0)
        expect(details['response_polling_period']).to eq(0.1)
        expect(details['raise_exceptions']).to eq(false)
      end
    end
  end
end
