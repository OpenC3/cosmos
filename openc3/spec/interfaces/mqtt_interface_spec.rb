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
require 'openc3/interfaces/mqtt_interface'
require 'openc3/interfaces/protocols/protocol'

module OpenC3
  describe MqttInterface do
    MQTT_CLIENT = 'MQTT::Client'.freeze

    before(:all) do
      setup_system()
    end

    describe "initialize" do
      it "sets all the instance variables" do
        i = MqttInterface.new('localhost', '1883')
        expect(i.name).to eql "MqttInterface"
        expect(i.instance_variable_get(:@hostname)).to eql 'localhost'
        expect(i.instance_variable_get(:@port)).to eql 1883
      end
    end

    describe "connection_string" do
      it "builds a human readable connection string" do
        i = MqttInterface.new('localhost', '1883')
        expect(i.connection_string).to eql "localhost:1883 (ssl: false)"
        i = MqttInterface.new('localhost', '1883', true)
        expect(i.connection_string).to eql "localhost:1883 (ssl: true)"
      end
    end

    describe "connect" do
      it "sets various ssl settings based on options" do
        double = double(MQTT_CLIENT)
        expect(double).to receive(:ack_timeout=).with(10.0)
        expect(double).to receive(:host=).with('localhost')
        expect(double).to receive(:port=).with(1883)
        expect(double).to receive(:username=).with('test_user')
        expect(double).to receive(:password=).with('test_pass')
        expect(double).to receive(:ssl=).with(false)
        expect(double).to receive(:ssl=).with(true).twice
        expect(double).to receive(:cert_file=)
        expect(double).to receive(:key_file=)
        expect(double).to receive(:ca_file=)
        expect(double).to receive(:connect)
        expect(double).to receive(:connected?).and_return(true)
        # inst_tlm.txt declares META TOPIC on the first 2 packets
        expect(double).to receive(:subscribe).with('HEALTH_STATUS')
        expect(double).to receive(:subscribe).with('ADCS')
        allow(MQTT::Client).to receive(:new).and_return(double)

        i = MqttInterface.new('localhost', '1883')
        i.set_option('USERNAME', ['test_user'])
        i.set_option('PASSWORD', ['test_pass'])
        i.set_option('CERT', ['cert_content'])
        i.set_option('KEY', ['key_content'])
        i.set_option('CA_FILE', ['ca_file_content'])
        i.set_option('ACK_TIMEOUT', ['10.0'])
        i.connect()
        expect(i.connected?).to be true
      end

      it "sets ssl even without cert_file, key_file, or ca_file" do
        double = double(MQTT_CLIENT).as_null_object
        expect(double).to receive(:ssl=).with(true)
        expect(double).to receive(:connected?).and_return(true)
        allow(MQTT::Client).to receive(:new).and_return(double)

        i = MqttInterface.new('localhost', '1883', true)
        i.connect()
        expect(i.connected?).to be true
      end
    end

    describe "disconnect" do
      it "disconnects the mqtt client" do
        double = double(MQTT_CLIENT).as_null_object
        expect(double).to receive(:connect)
        expect(double).to receive(:disconnect)
        allow(MQTT::Client).to receive(:new).and_return(double)

        i = MqttInterface.new('localhost', '1883')
        i.connect()
        i.disconnect()
        expect(i.connected?).to be false
        i.disconnect() # Safe to call twice
      end
    end

    describe "read" do
      it "reads a message from the mqtt client" do
        double = double(MQTT_CLIENT).as_null_object
        expect(double).to receive(:connect)
        expect(double).to receive(:connected?).and_return(true)
        expect(double).to receive(:get).and_return(['HEALTH_STATUS', "\x00\x00\x00\x00\x00\x00"])
        expect(double).to receive(:get).and_return(['ADCS', "\x00\x00\x00\x00\x00\x00"])
        allow(MQTT::Client).to receive(:new).and_return(double)

        i = MqttInterface.new('localhost', '1883')
        i.connect()
        packet = i.read()
        expect(packet.target_name).to eql "INST"
        expect(packet.packet_name).to eql "HEALTH_STATUS"
        packet = i.read()
        expect(packet.target_name).to eql "INST"
        expect(packet.packet_name).to eql "ADCS"
      end

      # A read protocol whose response packet definition rejects payloads
      # starting with 0xFF, as CmdResponseProtocol does with a malformed response
      class MqttRejectingProtocol < Protocol
        def read_packet(packet)
          raise VariableBitSizeError, "bad length" if packet.buffer.start_with?("\xFF")

          packet
        end
      end

      it "drops the topic of a payload a read protocol rejects" do
        double = double(MQTT_CLIENT).as_null_object
        expect(double).to receive(:connect)
        allow(double).to receive(:connected?).and_return(true)
        expect(double).to receive(:get).and_return(['HEALTH_STATUS', "\xFF\x00\x00\x00\x00\x00"])
        expect(double).to receive(:get).and_return(['ADCS', "\x00\x00\x00\x00\x00\x00"])
        allow(MQTT::Client).to receive(:new).and_return(double)

        i = MqttInterface.new('localhost', '1883')
        i.add_protocol(MqttRejectingProtocol, [], :READ)
        i.connect()
        expect { i.read() }.to raise_error(VariableBitSizeError, "bad length")
        # The next payload is identified by its own topic, not the rejected one
        packet = i.read()
        expect(packet.target_name).to eql "INST"
        expect(packet.packet_name).to eql "ADCS"
      end

      it "disconnects if the mqtt client returns no data" do
        double = double(MQTT_CLIENT).as_null_object
        expect(double).to receive(:connect)
        expect(double).to receive(:connected?).and_return(true)
        expect(double).to receive(:get).and_return(['HEALTH_STATUS', nil])
        allow(MQTT::Client).to receive(:new).and_return(double)

        capture_io do |stdout|
          i = MqttInterface.new('localhost', '1883')
          i.connect()
          i.read()
          expect(stdout.string).to match(/read returned nil/)
          expect(stdout.string).to match(/read_interface requested disconnect/)
        end
      end
    end

    describe "write" do
      it "writes a message to the mqtt client" do
        double = double(MQTT_CLIENT).as_null_object
        expect(double).to receive(:connect)
        expect(double).to receive(:connected?).and_return(true)
        allow(MQTT::Client).to receive(:new).and_return(double)

        i = MqttInterface.new('localhost', '1883')
        i.connect()
        pkt = System.commands.packet('INST', 'COLLECT')
        pkt.restore_defaults()
        expect(double).to receive(:publish).with('COLLECT', pkt.buffer)
        i.write(pkt)
      end

      it "raises on packets without META TOPIC" do
        double = double(MQTT_CLIENT).as_null_object
        expect(double).to receive(:connect)
        allow(MQTT::Client).to receive(:new).and_return(double)

        i = MqttInterface.new('localhost', '1883')
        i.connect()
        pkt = System.commands.packet('INST', 'CLEAR')
        pkt.restore_defaults()
        expect { i.write(pkt) }.to raise_error(RuntimeError, "Command packet 'INST CLEAR' requires a META TOPIC or TOPICS")
      end
    end

    describe "details" do
      it "returns detailed interface information" do
        i = MqttInterface.new('test-server', '1883', true)

        details = i.details

        expect(details).to be_a(Hash)
        expect(details['hostname']).to eql('test-server')
        expect(details['port']).to eql(1883)
        expect(details['ssl']).to be true

        # Check that base interface details are included
        expect(details['name']).to eql('MqttInterface')
        expect(details).to have_key('read_allowed')
        expect(details).to have_key('write_allowed')
        expect(details).to have_key('options')
      end

      it "masks sensitive information" do
        i = MqttInterface.new('test-server', '1883')
        i.set_option('USERNAME', ['test_user'])
        i.set_option('PASSWORD', ['secret_pass'])
        i.set_option('CERT', ['cert_content'])
        i.set_option('KEY', ['key_content'])
        i.set_option('CA_FILE', ['ca_content'])

        details = i.details

        expect(details['username']).to eql('test_user')
        expect(details['password']).to eql('Set')
        expect(details['cert']).to eql('Set')
        expect(details['key']).to eql('Set')
        expect(details['ca_file']).to eql('Set')

        # Verify sensitive options are removed from options hash
        expect(details['options']).to_not have_key('PASSWORD')
        expect(details['options']).to_not have_key('CERT')
        expect(details['options']).to_not have_key('KEY')
        expect(details['options']).to_not have_key('CA_FILE')
      end

      it "handles missing sensitive fields" do
        i = MqttInterface.new('test-server', '1883')

        details = i.details

        expect(details).to_not have_key('password')
        expect(details).to_not have_key('cert')
        expect(details).to_not have_key('key')
        expect(details).to_not have_key('ca_file')
      end
    end
  end
end
