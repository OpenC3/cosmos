# encoding: ascii-8bit

# Copyright 2022 Ball Aerospace & Technologies Corp.
# All Rights Reserved.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
# See LICENSE.md for more details.

# Modified by OpenC3, Inc.
# All changes Copyright 2026, OpenC3, Inc.
# All Rights Reserved
#
# This file may also be used under the terms of a commercial license
# if purchased from OpenC3, Inc.

require 'spec_helper'
require 'openc3/streams/tcpip_client_stream'

module OpenC3
  describe TcpipClientStream do
    before(:all) do
      addr = Socket.pack_sockaddr_in(8888, "0.0.0.0")
      if RUBY_ENGINE == 'ruby'
        @listen_socket = Socket.new(Socket::AF_INET, Socket::SOCK_STREAM, 0)
      else
        @listen_socket = ServerSocket.new(Socket::AF_INET, Socket::SOCK_STREAM, 0)
      end
      @listen_socket.setsockopt(Socket::SOL_SOCKET, Socket::SO_REUSEADDR, 1) unless Kernel.is_windows?
      if RUBY_ENGINE == 'ruby'
        @listen_socket.bind(addr)
        @listen_socket.listen(5)
      else
        @listen_socket.bind(addr, 5)
      end
    end

    after(:all) do
      @listen_socket.close
    end

    describe "initialize" do
      it "complains if the host is bad" do
        expect { TcpipClientStream.new('asdf', 8888, 8888, 10.0, nil) }.to raise_error(/Invalid hostname/)
      end

      it "uses the same socket if read_port == write_port" do
        ss = TcpipClientStream.new('localhost', 8888, 8888, 10.0, nil)
        ss.connect
        expect(ss.connected?).to be true
        ss.disconnect
      end

      it "creates the write socket" do
        ss = TcpipClientStream.new('localhost', 8888, nil, 10.0, nil)
        ss.connect
        expect(ss.connected?).to be true
        ss.disconnect
      end

      it "creates the read socket" do
        ss = TcpipClientStream.new('localhost', nil, 8888, 10.0, nil)
        ss.connect
        expect(ss.connected?).to be true
        ss.disconnect
      end
    end

    # Linux never reports EISCONN on the first check after a connect completes,
    # so these stub the sequence macOS produces: in progress, then EISCONN.
    describe "connect when the check reports EISCONN" do
      def stub_eisconn(stream)
        socket = stream.write_socket
        calls = 0
        allow(socket).to receive(:connect_nonblock) do
          calls += 1
          raise IO::EINPROGRESSWaitWritable if calls == 1

          raise Errno::EISCONN
        end
        allow(IO).to receive(:select).and_return([nil, [socket], nil])
        socket
      end

      def so_error(value)
        Socket::Option.int(:INET, :SOCKET, :ERROR, value)
      end

      it "connects when SO_ERROR is 0" do
        ss = TcpipClientStream.new('localhost', 8888, 8888, 10.0, nil)
        socket = stub_eisconn(ss)
        allow(socket).to receive(:getsockopt).with(Socket::SOL_SOCKET, Socket::SO_ERROR).and_return(so_error(0))
        ss.connect
        expect(ss.connected?).to be true
        ss.disconnect
      end

      it "raises the SO_ERROR error when the connect failed" do
        ss = TcpipClientStream.new('localhost', 8888, 8888, 10.0, nil)
        socket = stub_eisconn(ss)
        allow(socket).to receive(:getsockopt).with(Socket::SOL_SOCKET, Socket::SO_ERROR).and_return(so_error(Errno::ECONNREFUSED::Errno))
        expect { ss.connect }.to raise_error(Errno::ECONNREFUSED)
        expect(ss.connected?).to be false
      end

      it "raises Connect canceled if the socket closes before SO_ERROR is read" do
        ss = TcpipClientStream.new('localhost', 8888, 8888, 10.0, nil)
        socket = stub_eisconn(ss)
        allow(socket).to receive(:getsockopt).and_raise(IOError)
        expect { ss.connect }.to raise_error("Connect canceled")
        expect(ss.connected?).to be false
      end
    end
  end
end
