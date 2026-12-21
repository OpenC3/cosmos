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

import errno
import os
import select
import socket

from openc3.config.config_parser import ConfigParser
from openc3.streams.tcpip_socket_stream import TcpipSocketStream
from openc3.top_level import close_socket


# connect_ex results meaning "still connecting": EINPROGRESS on Unix,
# WSAEWOULDBLOCK on Windows.
_CONNECT_IN_PROGRESS = {errno.EINPROGRESS, getattr(errno, "WSAEWOULDBLOCK", errno.EINPROGRESS)}


class TcpipClientStream(TcpipSocketStream):
    """Stream that reads and writes to TCPIP sockets as a client.

    This class creates the actual sockets based on the constructor parameters.
    The rest of the stream is implemented by the superclass TcpipSocketStream.
    """

    def __init__(
        self,
        hostname: str,
        write_port: int | str | None,
        read_port: int | str | None,
        write_timeout: float | str | None,
        read_timeout: float | str | None,
        connect_timeout: float | str | None = 5.0,
    ) -> None:
        """Create the socket(s) without connecting them.

        Args:
            hostname: The host to connect to. 'localhost' is mapped to 127.0.0.1.
            write_port: The port to write. Pass None to make this a read only stream.
            read_port: The port to read. Pass None to make this a write only stream.
                If it equals write_port, one socket is used for both.
            write_timeout: Seconds to wait before aborting writes.
            read_timeout: Seconds to wait before aborting reads. Pass None to
                block until the read is complete.
            connect_timeout: Seconds to wait before aborting connect. Pass None
                to block until the connection is complete.

        Raises:
            RuntimeError: If hostname can't be resolved.
        """
        try:
            socket.gethostbyname(hostname)
        except socket.gaierror as error:
            raise RuntimeError(f"Invalid hostname {hostname}") from error
        self.hostname = hostname
        if str(hostname).upper() == "LOCALHOST":
            self.hostname = "127.0.0.1"
        self.write_port = ConfigParser.handle_none(write_port)
        if self.write_port:
            self.write_port = int(self.write_port)
        self.read_port = ConfigParser.handle_none(read_port)
        if self.read_port:
            self.read_port = int(self.read_port)

        write_socket = None
        if self.write_port:
            write_socket = socket.socket(socket.AF_INET, socket.SOCK_STREAM, 0)
            write_socket.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
            write_socket.setblocking(False)
        read_socket = None
        if self.read_port:
            if self.write_port != self.read_port:
                read_socket = socket.socket(socket.AF_INET, socket.SOCK_STREAM, 0)
                read_socket.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
                read_socket.setblocking(False)
            else:
                read_socket = write_socket

        self.connect_timeout = ConfigParser.handle_none(connect_timeout)
        if self.connect_timeout is not None:
            self.connect_timeout = float(self.connect_timeout)

        super().__init__(write_socket, read_socket, write_timeout, read_timeout)

    def connect(self) -> None:
        """Connect the socket(s), closing both if either fails.

        Raises:
            TimeoutError: If a connection doesn't complete within connect_timeout.
            OSError: If a connection fails, e.g. ConnectionRefusedError.
        """
        try:
            if self.write_socket and self.write_port:
                self._connect(self.write_socket, self.hostname, self.write_port)
            if self.read_socket and self.read_port and self.read_socket != self.write_socket:
                self._connect(self.read_socket, self.hostname, self.read_port)
        except Exception:
            close_socket(self.write_socket)
            close_socket(self.read_socket)
            raise
        super().connect()

    def _connect(self, sock: socket.socket, hostname: str, port: int) -> None:
        """Connect a non-blocking socket, waiting up to connect_timeout.

        The result is read from SO_ERROR rather than by calling connect again,
        because a second connect reports different errors on Linux, macOS, and
        Windows.

        Args:
            sock: The non-blocking socket to connect.
            hostname: The host to connect to.
            port: The port to connect to.

        Raises:
            TimeoutError: If the connection doesn't complete within connect_timeout.
            OSError: If the connection fails, e.g. ConnectionRefusedError.
        """
        err: int = sock.connect_ex((hostname, port))
        if err == 0:
            return
        elif err in _CONNECT_IN_PROGRESS:
            # Windows signals a failed connect in the exception set, not the write set
            _, writable, failed = select.select([], [sock], [sock], self.connect_timeout)
            if not writable and not failed:
                raise TimeoutError(f"Connection to {hostname}:{port} timed out after {self.connect_timeout} seconds")
        else:
            raise OSError(err, os.strerror(err))
        err = sock.getsockopt(socket.SOL_SOCKET, socket.SO_ERROR)
        if err != 0:
            raise OSError(err, os.strerror(err))
