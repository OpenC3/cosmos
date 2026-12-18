# Copyright 2026 OpenC3, Inc.
# All Rights Reserved.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
# See LICENSE.md for more details.

# This file may also be used under the terms of a commercial license
# if purchased from OpenC3, Inc.

import unittest
from unittest.mock import ANY, Mock, patch

from openc3.interfaces.mqtt_interface import MqttInterface
from openc3.interfaces.protocols.protocol import Protocol
from openc3.packets.structure import VariableBitSizeError
from openc3.system.system import System
from test.test_helper import mock_redis, setup_system


class MqttRejectingProtocol(Protocol):
    """Rejects payloads starting with 0xFF, as CmdResponseProtocol does with a malformed response."""

    def read_packet(self, packet):
        if packet.buffer.startswith(b"\xff"):
            raise VariableBitSizeError("bad length")
        return packet


class TestMqttInterface(unittest.TestCase):
    def setUp(self):
        mock_redis(self)
        setup_system()

    def test_sets_all_the_instance_variables(self):
        i = MqttInterface("localhost", "1883")
        self.assertEqual(i.name, "MqttInterface")
        self.assertEqual(i.hostname, "localhost")
        self.assertFalse(i.ssl)
        self.assertEqual(i.port, 1883)
        self.assertEqual(i.ack_timeout, 5.0)

    def test_builds_a_human_readable_connection_string(self):
        i = MqttInterface("localhost", "1883", False)
        self.assertEqual(i.connection_string(), "localhost:1883 (ssl: False)")
        i = MqttInterface("localhost", "1883", True)
        self.assertEqual(i.connection_string(), "localhost:1883 (ssl: True)")

    @patch("openc3.interfaces.mqtt_interface.mqtt.Client")
    def test_connects_to_mqtt_broker(self, mock_client):
        mock_client_instance = mock_client.return_value
        mock_client_instance.is_connected.return_value = True
        i = MqttInterface("localhost", "1883")
        i.set_option("ACK_TIMEOUT", ["10.0"])
        i.set_option("USERNAME", ["test_user"])
        i.set_option("PASSWORD", ["test_pass"])
        i.set_option("CERT", ["cert_content"])
        i.set_option("KEY", ["key_content"])
        i.set_option("CA_FILE", ["ca_file_content"])
        i.connect()
        self.assertTrue(i.connected())
        self.assertEqual(i.ack_timeout, 10.0)
        mock_client_instance.username_pw_set.assert_called_with("test_user", "test_pass")
        mock_client_instance.tls_set.assert_called_with(ca_certs=ANY, certfile=ANY, keyfile=ANY)
        mock_client_instance.loop_start.assert_called_once()
        mock_client_instance.connect.assert_called_with("localhost", 1883)
        mock_client_instance.is_connected.assert_called()
        # Manually call the callback
        reason_code = Mock()
        reason_code.is_failure = False
        mock_client_instance.on_connect(mock_client_instance, None, None, reason_code, None)
        mock_client_instance.subscribe.assert_any_call("HEALTH_STATUS")
        mock_client_instance.subscribe.assert_any_call("ADCS")

    @patch("openc3.interfaces.mqtt_interface.mqtt.Client")
    def test_disconnects_the_mqtt_client(self, mock_client):
        mock_client_instance = mock_client.return_value
        i = MqttInterface("localhost", "1883")
        i.connect()
        i.disconnect()
        self.assertFalse(i.connected())
        i.disconnect()  # Safe to call twice
        mock_client_instance.disconnect.assert_called_once()
        mock_client_instance.loop_stop.assert_called_once()

    @patch("openc3.interfaces.mqtt_interface.mqtt.Client")
    def test_only_queues_one_disconnect_marker_per_connection(self, _):
        i = MqttInterface("localhost", "1883")
        i.connect()
        i.disconnect()
        i.disconnect()
        self.assertEqual(i.pkt_queue.qsize(), 1)
        # The next connect discards it so it doesn't immediately disconnect
        i.connect()
        self.assertTrue(i.pkt_queue.empty())
        i.disconnect()

    @patch("openc3.interfaces.mqtt_interface.mqtt.Client")
    def test_reads_a_message_from_the_mqtt_client(self, mock_client):
        mock_client_instance = mock_client.return_value
        i = MqttInterface("localhost", "1883")
        i.connect()
        message = Mock()
        message.topic = "HEALTH_STATUS"
        message.payload = b"\x00\x00\x00\x00\x00\x00"
        mock_client_instance.on_message(mock_client_instance, i.pkt_queue, message)
        packet = i.read()
        assert packet is not None
        self.assertEqual(packet.target_name, "INST")
        self.assertEqual(packet.packet_name, "HEALTH_STATUS")

    @patch("openc3.interfaces.mqtt_interface.mqtt.Client")
    def test_drops_the_topic_of_a_payload_a_read_protocol_rejects(self, mock_client):
        mock_client_instance = mock_client.return_value
        i = MqttInterface("localhost", "1883")
        i.add_protocol(MqttRejectingProtocol, [], "READ")
        i.connect()
        for topic, payload in (("HEALTH_STATUS", b"\xff\x00\x00\x00\x00\x00"), ("ADCS", b"\x00\x00\x00\x00\x00\x00")):
            message = Mock()
            message.topic = topic
            message.payload = payload
            mock_client_instance.on_message(mock_client_instance, i.pkt_queue, message)
        with self.assertRaisesRegex(VariableBitSizeError, "bad length"):
            i.read()
        # The next payload is identified by its own topic, not the rejected one
        packet = i.read()
        assert packet is not None
        self.assertEqual(packet.target_name, "INST")
        self.assertEqual(packet.packet_name, "ADCS")

    @patch("openc3.interfaces.mqtt_interface.mqtt.Client")
    def test_writes_a_message_to_the_mqtt_client(self, mock_client):
        mock_client_instance = mock_client.return_value
        i = MqttInterface("localhost", "1883")
        i.connect()
        pkt = System.commands.packet("INST", "COLLECT")
        pkt.restore_defaults()
        i.write(pkt)
        mock_client_instance.publish.assert_called_with("COLLECT", pkt.buffer)

    @patch("openc3.interfaces.mqtt_interface.mqtt.Client")
    def test_raises_on_packets_without_meta_topic(self, _):
        i = MqttInterface("localhost", "1883")
        i.connect()
        pkt = System.commands.packet("INST", "CLEAR")
        with self.assertRaisesRegex(RuntimeError, "Command packet 'INST CLEAR' requires a META TOPIC or TOPICS"):
            i.write(pkt)

    def test_details(self):
        i = MqttInterface("mqtt.example.com", "1883", True)
        details = i.details()

        # Verify it returns a dictionary
        self.assertIsInstance(details, dict)

        # Check that it includes the expected keys specific to MqttInterface
        self.assertIn("hostname", details)
        self.assertIn("port", details)
        self.assertIn("ssl", details)
        self.assertIn("ack_timeout", details)
        self.assertIn("username", details)
        self.assertIn("read_packets_by_topic", details)

        # Verify the specific values are correct
        self.assertEqual(details["hostname"], "mqtt.example.com")
        self.assertEqual(details["port"], 1883)
        self.assertTrue(details["ssl"])
        self.assertEqual(details["ack_timeout"], 5.0)  # default value
        self.assertIsNone(details["username"])
        self.assertIsInstance(details["read_packets_by_topic"], dict)

    def test_details_with_sensitive_data(self):
        i = MqttInterface("mqtt.example.com", "1883", False)
        i.set_option("USERNAME", ["test_user"])
        i.set_option("PASSWORD", ["secret_pass"])
        i.set_option("CERT", ["cert_content"])
        i.set_option("KEY", ["key_content"])
        i.set_option("CA_FILE", ["ca_file_content"])
        details = i.details()

        # Verify it returns a dictionary
        self.assertIsInstance(details, dict)

        # Verify basic settings
        self.assertEqual(details["hostname"], "mqtt.example.com")
        self.assertEqual(details["port"], 1883)
        self.assertFalse(details["ssl"])
        self.assertEqual(details["username"], "test_user")

        # Verify sensitive fields show "Set" instead of actual values
        self.assertEqual(details["password"], "Set")
        self.assertEqual(details["cert"], "Set")
        self.assertEqual(details["key"], "Set")
        self.assertEqual(details["ca_file"], "Set")

        # Verify sensitive options are removed from options dict
        self.assertNotIn("PASSWORD", details["options"])
        self.assertNotIn("CERT", details["options"])
        self.assertNotIn("KEY", details["options"])
        self.assertNotIn("CA_FILE", details["options"])

    def test_details_without_sensitive_data(self):
        i = MqttInterface("localhost", "1883", False)
        i.set_option("ACK_TIMEOUT", ["10.0"])
        details = i.details()

        # Verify it returns a dictionary
        self.assertIsInstance(details, dict)

        # Verify sensitive keys are not present when not set
        self.assertNotIn("password", details)
        self.assertNotIn("cert", details)
        self.assertNotIn("key", details)
        self.assertNotIn("ca_file", details)

        # Verify non-sensitive options remain
        self.assertEqual(details["ack_timeout"], 10.0)
