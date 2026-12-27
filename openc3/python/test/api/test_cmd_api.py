# Copyright 2026 OpenC3, Inc.
# All Rights Reserved.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
# See LICENSE.md for more details.

# This file may also be used under the terms of a commercial license
# if purchased from OpenC3, Inc.

import contextlib
import struct
import threading
import time
import unittest
from unittest.mock import Mock, patch

from openc3.api.cmd_api import (
    DisabledError,
    TargetModel,
    build_cmd,
    cmd,
    cmd_no_checks,  # noqa: F401 - accessed dynamically via globals()
    cmd_no_hazardous_check,  # noqa: F401 - accessed dynamically via globals()
    cmd_no_range_check,  # noqa: F401 - accessed dynamically via globals()
    cmd_raw,  # noqa: F401 - accessed dynamically via globals()
    cmd_raw_no_checks,  # noqa: F401 - accessed dynamically via globals()
    cmd_raw_no_hazardous_check,  # noqa: F401 - accessed dynamically via globals()
    cmd_raw_no_range_check,  # noqa: F401 - accessed dynamically via globals()
    disable_cmd,
    enable_cmd,
    get_all_cmd_names,
    get_all_cmds,
    get_cmd,
    get_cmd_buffer,
    get_cmd_cnt,
    get_cmd_cnts,
    get_cmd_hazardous,
    get_cmd_time,
    get_cmd_value,
    get_param,
    send_raw,
)
from openc3.interfaces.interface import Interface
from openc3.microservices.decom_microservice import DecomMicroservice
from openc3.microservices.interface_microservice import InterfaceCmdHandlerThread
from openc3.models.interface_model import InterfaceModel
from openc3.models.interface_status_model import InterfaceStatusModel
from openc3.models.microservice_model import MicroserviceModel
from openc3.packets.packet import Packet
from openc3.top_level import HazardousError
from openc3.utilities.store import EphemeralStore
from test.test_helper import capture_io, mock_redis, setup_system, shard_redis, wait_for_first_topic_read


class MyInterface(Interface):
    interface_data = ""

    def connected(self):
        return True

    def read_interface(self):
        pass

    def write_interface(self, data, extra=None):
        MyInterface.interface_data = data


class TestCmdApi(unittest.TestCase):
    def setUp(self):
        redis = mock_redis(self)
        setup_system()

        self.process = True
        orig_xread = redis.xread

        # Override xread to ignore the block and count keywords
        def xread_side_effect(*args, **kwargs):
            result = None
            if self.process:
                with contextlib.suppress(Exception):
                    result = orig_xread(*args)

            # Create a slight delay to simulate the blocking call
            if result and len(result) == 0:
                time.sleep(0.001)
            return result

        redis.xread = Mock()
        redis.xread.side_effect = xread_side_effect

        model = TargetModel(folder_name="INST", name="INST", scope="DEFAULT")
        model.create()

        # Create an Interface we can use in the InterfaceCmdHandlerThread
        # It has to have a valid list of target_names as that is what 'receive_commands'
        # in the Store uses to determine which topics to read
        self.interface = MyInterface()
        self.interface.name = "INST_INT"
        self.interface.target_names = ["INST"]
        self.interface.cmd_target_names = ["INST"]
        self.interface.tlm_target_names = ["INST"]
        self.interface.cmd_target_enabled = {"INST": True}
        self.interface.tlm_target_enabled = {"INST": True}
        model = InterfaceModel(name="INST_INT", scope="DEFAULT")
        model.create()
        InterfaceStatusModel.set(self.interface.as_json(), scope="DEFAULT")

        self.icht = InterfaceCmdHandlerThread(self.interface, None, scope="DEFAULT")
        self.thread = self.icht.start()
        # The handler thread starts reading from the newest message the first time it reads a topic.
        # Wait for it to record its offsets or a command written before then is never seen (and acked).
        offsets = EphemeralStore.instance().topic_offsets
        topics = [f"{{DEFAULT__CMD}}TARGET__{name}" for name in self.interface.cmd_target_names]
        topics.append(f"{{DEFAULT__CMD}}INTERFACE__{self.interface.name}")
        topics.append("OPENC3__SYSTEM__EVENTS")
        deadline = time.time() + 5
        while not all(topic in offsets.get(self.thread.native_id, {}) for topic in topics):
            if time.time() > deadline:
                self.fail("Interface cmd handler thread never started reading")
            time.sleep(0.001)

    def tearDown(self):
        self.icht.graceful_kill()
        self.thread.join()

    def test_cmd_complains_about_unknown_targets_commands_and_parameters(self):
        with self.assertRaisesRegex(RuntimeError, "does not exist"):
            cmd("BLAH COLLECT with TYPE NORMAL")
        with self.assertRaisesRegex(RuntimeError, "does not exist"):
            cmd("INST UNKNOWN with TYPE NORMAL")

    def test_cmd_processes_a_string(self):
        for name in [
            "cmd",
            "cmd_no_range_check",
            "cmd_no_hazardous_check",
            "cmd_no_checks",
            "cmd_raw",
            "cmd_raw_no_range_check",
            "cmd_raw_no_hazardous_check",
            "cmd_raw_no_checks",
        ]:
            func = globals()[name]
            if "raw" in name:
                command = func("inst Collect with type 0, Duration 5")
            else:
                command = func("inst Collect with type NORMAL, Duration 5")
            self.assertEqual(command["target_name"], "INST")
            self.assertEqual(command["cmd_name"], "COLLECT")
            if "raw" in name:
                self.assertEqual(command["cmd_params"], {"TYPE": 0, "DURATION": 5})
            else:
                self.assertEqual(command["cmd_params"], {"TYPE": "NORMAL", "DURATION": 5})

    def test_cmd_complains_if_parameters_not_separated_by_commas(self):
        for name in [
            "cmd",
            "cmd_no_range_check",
            "cmd_no_hazardous_check",
            "cmd_no_checks",
            "cmd_raw",
            "cmd_raw_no_range_check",
            "cmd_raw_no_hazardous_check",
            "cmd_raw_no_checks",
        ]:
            func = globals()[name]
            with self.assertRaisesRegex(RuntimeError, "Missing comma"):
                func("INST COLLECT with TYPE NORMAL DURATION 5")

    def test_cmd_complains_if_parameters_dont_have_values(self):
        for name in [
            "cmd",
            "cmd_no_range_check",
            "cmd_no_hazardous_check",
            "cmd_no_checks",
            "cmd_raw",
            "cmd_raw_no_range_check",
            "cmd_raw_no_hazardous_check",
            "cmd_raw_no_checks",
        ]:
            func = globals()[name]
            with self.assertRaisesRegex(RuntimeError, "Missing value"):
                func("INST COLLECT with TYPE")

    def test_cmd_processes_parameters(self):
        for name in [
            "cmd",
            "cmd_no_range_check",
            "cmd_no_hazardous_check",
            "cmd_no_checks",
            "cmd_raw",
            "cmd_raw_no_range_check",
            "cmd_raw_no_hazardous_check",
            "cmd_raw_no_checks",
        ]:
            func = globals()[name]
            if "raw" in name:
                command = func("inst", "Collect", {"TYPE": 0, "Duration": 5})
            else:
                command = func("inst", "Collect", {"TYPE": "NORMAL", "Duration": 5})
            self.assertEqual(command["target_name"], "INST")
            self.assertEqual(command["cmd_name"], "COLLECT")
            if "raw" in name:
                self.assertEqual(command["cmd_params"], {"TYPE": 0, "DURATION": 5})
            else:
                self.assertEqual(command["cmd_params"], {"TYPE": "NORMAL", "DURATION": 5})

    def test_cmd_processes_commands_without_parameters(self):
        for name in [
            "cmd",
            "cmd_no_range_check",
            "cmd_no_hazardous_check",
            "cmd_no_checks",
            "cmd_raw",
            "cmd_raw_no_range_check",
            "cmd_raw_no_hazardous_check",
            "cmd_raw_no_checks",
        ]:
            func = globals()[name]
            command = func("INST", "ABORT")
            self.assertEqual(command["target_name"], "INST")
            self.assertEqual(command["cmd_name"], "ABORT")
            self.assertEqual(command["cmd_params"], {})

    def test_cmd_complains_about_too_many_parameters(self):
        for name in [
            "cmd",
            "cmd_no_range_check",
            "cmd_no_hazardous_check",
            "cmd_no_checks",
            "cmd_raw",
            "cmd_raw_no_range_check",
            "cmd_raw_no_hazardous_check",
            "cmd_raw_no_checks",
        ]:
            func = globals()[name]
            with self.assertRaisesRegex(RuntimeError, "Invalid number of arguments"):
                func("INST", "COLLECT", "TYPE", "DURATION")

    def test_cmd_records_the_original_queuing_user(self):
        for name in [
            "cmd",
            "cmd_no_range_check",
            "cmd_no_hazardous_check",
            "cmd_no_checks",
            "cmd_raw",
            "cmd_raw_no_range_check",
            "cmd_raw_no_hazardous_check",
            "cmd_raw_no_checks",
        ]:
            func = globals()[name]
            command = func("INST", "ABORT", queue_username="original_author")
            # queue_username (author, shown as "Queued By") is recorded separately
            # from username (executor, shown as "Executed By")
            self.assertEqual(command["queue_username"], "original_author")
            # username is the executing user/process, not the author
            self.assertNotEqual(command["username"], "original_author")

    def test_cmd_carries_extra_metadata(self):
        extra = {"flow_uuid": "1234-5678", "hv_id": 42}
        for name in [
            "cmd",
            "cmd_no_range_check",
            "cmd_no_hazardous_check",
            "cmd_no_checks",
            "cmd_raw",
            "cmd_raw_no_range_check",
            "cmd_raw_no_hazardous_check",
            "cmd_raw_no_checks",
        ]:
            command = globals()[name]("INST", "ABORT", extra=extra)
            self.assertEqual(command["extra"], extra)

    def test_cmd_rejects_invalid_extra_metadata(self):
        with self.assertRaisesRegex(RuntimeError, "Invalid extra parameter: invalid. Must be a dict"):
            cmd("INST", "ABORT", extra="invalid")

    def test_cmd_warns_about_required_parameters(self):
        for name in [
            "cmd",
            "cmd_no_range_check",
            "cmd_no_hazardous_check",
            "cmd_no_checks",
            "cmd_raw",
            "cmd_raw_no_range_check",
            "cmd_raw_no_hazardous_check",
            "cmd_raw_no_checks",
        ]:
            func = globals()[name]
            with self.assertRaisesRegex(RuntimeError, "Required"):
                func("INST COLLECT with DURATION 5")

    def test_cmd_warns_about_out_of_range_parameters(self):
        for name in [
            "cmd",
            "cmd_no_hazardous_check",
            "cmd_raw",
            "cmd_raw_no_hazardous_check",
        ]:
            func = globals()[name]
            if "raw" in name:
                with self.assertRaisesRegex(RuntimeError, "not in valid range"):
                    func("INST COLLECT with TYPE 0, DURATION 1000")
            else:
                with self.assertRaisesRegex(RuntimeError, "not in valid range"):
                    func("INST COLLECT with TYPE NORMAL, DURATION 1000")
        for name in [
            "cmd_no_range_check",
            "cmd_no_checks",
            "cmd_raw_no_range_check",
            "cmd_raw_no_checks",
        ]:
            func = globals()[name]
            try:
                if "raw" in name:
                    func("INST COLLECT with TYPE 0, DURATION 1000")
                else:
                    func("INST COLLECT with TYPE NORMAL, DURATION 1000")
            except Exception:
                self.fail(f"{name} raised RuntimeError unexpectedly!")

    def test_cmd_warns_about_hazardous_parameters(self):
        for name in [
            "cmd",
            "cmd_no_range_check",
            "cmd_raw",
            "cmd_raw_no_range_check",
        ]:
            func = globals()[name]
            if "raw" in name:
                with self.assertRaisesRegex(HazardousError, "Hazardous"):
                    func("INST COLLECT with TYPE 1")
            else:
                with self.assertRaisesRegex(HazardousError, "Hazardous"):
                    func("INST COLLECT with TYPE SPECIAL")
        for name in [
            "cmd_no_hazardous_check",
            "cmd_no_checks",
            "cmd_raw_no_hazardous_check",
            "cmd_raw_no_checks",
        ]:
            func = globals()[name]
            try:
                if "raw" in name:
                    func("INST COLLECT with TYPE 1")
                else:
                    func("INST COLLECT with TYPE SPECIAL")
            except HazardousError:
                self.fail(f"{name} raised HazardousError unexpectedly!")

    def test_cmd_warns_about_hazardous_commands(self):
        for name in [
            "cmd",
            "cmd_no_range_check",
            "cmd_raw",
            "cmd_raw_no_range_check",
        ]:
            func = globals()[name]
            with self.assertRaisesRegex(HazardousError, "Hazardous"):
                func("INST CLEAR")
        for name in [
            "cmd_no_hazardous_check",
            "cmd_no_checks",
            "cmd_raw_no_hazardous_check",
            "cmd_raw_no_checks",
        ]:
            func = globals()[name]
            try:
                func("INST CLEAR")
            except HazardousError:
                self.fail(f"{name} raised HazardousError unexpectedly!")

    def test_cmd_warns_about_disabled_commands(self):
        for name in [
            "cmd",
            "cmd_no_range_check",
            "cmd_no_hazardous_check",
            "cmd_no_checks",
            "cmd_raw",
            "cmd_raw_no_range_check",
            "cmd_raw_no_hazardous_check",
            "cmd_raw_no_checks",
        ]:
            func = globals()[name]
            with self.assertRaisesRegex(DisabledError, "INST DISABLED is Disabled"):
                func("INST DISABLED")

    def test_cmd_does_not_send_ontology_commands_which_are_sent_as_a_disabled_command(self) -> None:
        original = TargetModel.packet
        ontology = {"name": "GEAR", "version": "1.0", "packet": "STOP", "native_command": "DISABLED"}

        def packet(target_name: str, packet_name: str, **kwargs) -> dict:
            if packet_name != "GEAR_STOP":
                return original(target_name, packet_name, **kwargs)
            return {**original(target_name, "ABORT", **kwargs), "packet_name": "GEAR_STOP", "ontology": ontology}

        with (
            patch("openc3.api.cmd_api.TargetModel.packet", side_effect=packet),
            patch("openc3.api.cmd_api.CommandTopic.send_command") as send_command,
        ):
            for func in (cmd, cmd_no_checks, cmd_raw, cmd_raw_no_checks):
                with self.assertRaisesRegex(DisabledError, "INST DISABLED is Disabled"):
                    func("INST GEAR_STOP")
        send_command.assert_not_called()

    def test_times_out_if_the_interface_does_not_process_the_command(self):
        for name in [
            "cmd",
            "cmd_no_range_check",
            "cmd_no_hazardous_check",
            "cmd_no_checks",
            "cmd_raw",
            "cmd_raw_no_range_check",
            "cmd_raw_no_hazardous_check",
            "cmd_raw_no_checks",
        ]:
            func = globals()[name]
            # https://github.com/OpenC3/cosmos/issues/4291
            with self.assertRaisesRegex(RuntimeError, "Invalid timeout parameter: YES. Must be numeric"):
                func("INST", "ABORT", timeout="YES")
            self.process = False
            with self.assertRaisesRegex(RuntimeError, "Timeout of 0.003s waiting for cmd ack"):
                func("INST", "ABORT", timeout=0.003)

    def test_cmd_log_message_output(self):
        for name in [
            "cmd",
            "cmd_no_range_check",
            "cmd_no_hazardous_check",
            "cmd_no_checks",
            "cmd_raw",
            "cmd_raw_no_range_check",
            "cmd_raw_no_hazardous_check",
            "cmd_raw_no_checks",
        ]:
            func = globals()[name]

            for stdout in capture_io():
                if "raw" in name:
                    func("INST COLLECT with TYPE 0, DURATION 5")
                else:
                    func("INST COLLECT with TYPE NORMAL, DURATION 5")
                self.assertIn(
                    "INST COLLECT",
                    stdout.getvalue(),
                )
                # Check that various other parameters do not appear
                self.assertNotIn(
                    "CCSDSVER",
                    stdout.getvalue(),
                )
                # Check that the given parameters do appear
                self.assertIn(
                    "TYPE",
                    stdout.getvalue(),
                )
                self.assertIn(
                    "DURATION",
                    stdout.getvalue(),
                )

            # Test alternative syntax with dict for parameters
            for stdout in capture_io():
                if "raw" in name:
                    func("INST", "COLLECT", {"TYPE": 0, "DURATION": 5})
                else:
                    func("INST", "COLLECT", {"TYPE": "NORMAL", "DURATION": 5})
                self.assertIn(
                    "INST COLLECT",
                    stdout.getvalue(),
                )
                # Check that various other parameters do not appear
                self.assertNotIn(
                    "CCSDSVER",
                    stdout.getvalue(),
                )
                # Check that the given parameters do appear
                self.assertIn(
                    "TYPE",
                    stdout.getvalue(),
                )
                self.assertIn(
                    "DURATION",
                    stdout.getvalue(),
                )

            for stdout in capture_io():
                func(
                    "INST",
                    "MEMLOAD",
                    {"DATA": b"\xaa\xbb\xcc\xdd\xee\xff"},
                    log_message=True,
                )
                self.assertIn(
                    "INST MEMLOAD",
                    stdout.getvalue(),
                )
                # Check that the binary data was encoded
                self.assertIn(
                    "\\\\xaa\\\\xbb\\\\xcc\\\\xdd\\\\xee\\\\xff",
                    stdout.getvalue(),
                )

            with self.assertRaisesRegex(RuntimeError, "Must be True or False"):
                func("INST", "ABORT", log_message="YES")

            for stdout in capture_io():
                func("INST ABORT", log_message=True)
                self.assertIn(
                    "INST ABORT",
                    stdout.getvalue(),
                )
                # Check that the method name appears in the output
                self.assertIn(
                    name,
                    stdout.getvalue(),
                )

            for stdout in capture_io():
                func("INST ABORT", log_message=False)
                self.assertNotIn(
                    "INST ABORT",
                    stdout.getvalue(),
                )

            for stdout in capture_io():
                func("INST SETPARAMS")  # This has DISABLE_MESSAGES applied
                self.assertNotIn(
                    "INST SETPARAMS",
                    stdout.getvalue(),
                )

            for stdout in capture_io():
                func("INST SETPARAMS", log_message=True)  # Force log message
                self.assertIn(
                    "INST SETPARAMS",
                    stdout.getvalue(),
                )

            for stdout in capture_io():
                func("INST ARYCMD with ARRAY [1, 2, 3, 4]")
                self.assertIn(
                    "INST ARYCMD with ARRAY [1, 2, 3, 4]",
                    stdout.getvalue(),
                )

            # Check that array parameters are logged corre
            for stdout in capture_io():
                func("INST ASCIICMD with STRING 'NOOP'")  # This has DISABLE_MESSAGES applied
                self.assertNotIn(
                    "INST ASCIICMD",
                    stdout.getvalue(),
                )

            for stdout in capture_io():
                func("INST ASCIICMD with STRING 'NOOP'", log_message=True)  # Force log message
                self.assertIn(
                    "INST ASCIICMD",
                    stdout.getvalue(),
                )

    def test_enable_cmd_complains_about_unknown_commands(self):
        with self.assertRaisesRegex(RuntimeError, "does not exist"):
            enable_cmd("INST", "BLAH")
        with self.assertRaisesRegex(RuntimeError, "does not exist"):
            enable_cmd("INST   BLAH")

    def test_enable_cmd_complains_about_missing_command(self):
        with self.assertRaisesRegex(RuntimeError, "Target name and command name required"):
            enable_cmd("INST")

    def test_disable_cmd_complains_about_unknown_command(self):
        with self.assertRaisesRegex(RuntimeError, "does not exist"):
            disable_cmd("INST", "BLAH")
        with self.assertRaisesRegex(RuntimeError, "does not exist"):
            disable_cmd("INST   BLAH")

    def test_disable_cmd_complains_about_missing_command(self):
        with self.assertRaisesRegex(RuntimeError, "Target name and command name required"):
            disable_cmd("INST")

    def test_enable_disable_cmd(self):
        cmd("INST ABORT")
        disable_cmd("INST ABORT")
        with self.assertRaisesRegex(DisabledError, "INST ABORT is Disabled"):
            cmd("INST ABORT")
        enable_cmd("INST ABORT")
        cmd("INST ABORT")

    def test_get_cmd_buffer_complains_about_unknown_commands(self):
        with self.assertRaisesRegex(RuntimeError, "does not exist"):
            get_cmd_buffer("INST", "BLAH")
        with self.assertRaisesRegex(RuntimeError, "does not exist"):
            get_cmd_buffer("INST   BLAH")

    def test_get_cmd_buffer_returns_none_if_the_command_has_not_yet_been_sent(self):
        self.assertIsNone(get_cmd_buffer("INST", "ABORT"))
        self.assertIsNone(get_cmd_buffer("INST    ABORT"))

    def test_get_cmd_buffer_returns_a_command_packet_buffer(self):
        cmd("INST ABORT")
        output = get_cmd_buffer("inst", "Abort")
        self.assertEqual(struct.unpack(">H", output["buffer"][6:8])[0], 2)
        output = get_cmd_buffer("inst Abort")
        self.assertEqual(struct.unpack(">H", output["buffer"][6:8])[0], 2)
        cmd("INST COLLECT with TYPE NORMAL, DURATION 5")
        output = get_cmd_buffer("INST", "COLLECT")
        self.assertEqual(struct.unpack(">H", output["buffer"][6:8])[0], 1)
        output = get_cmd_buffer("INST  COLLECT")
        self.assertEqual(struct.unpack(">H", output["buffer"][6:8])[0], 1)

    def test_send_raw_raises_on_unknown_interfaces(self):
        with self.assertRaisesRegex(RuntimeError, "Interface 'BLAH_INT' does not exist"):
            send_raw("BLAH_INT", b"\x00\x01\x02\x03")

    def test_send_raw_sends_raw_data_to_an_interface(self):
        send_raw("inst_int", b"\x00\x01\x02\x03")
        time.sleep(0.001)
        self.assertEqual(MyInterface.interface_data, b"\x00\x01\x02\x03")

    def test_get_all_commands_complains_with_a_unknown_target(self):
        with self.assertRaisesRegex(RuntimeError, "does not exist"):
            get_all_cmds("BLAH")

    def test_get_all_commands_returns_an_array_of_commands_as_hashes(self):
        result = get_all_cmds("inst")
        self.assertEqual(type(result), list)
        for command in result:
            self.assertEqual(type(command), dict)
            self.assertEqual(command["target_name"], ("INST"))
            self.assertIn("target_name", command.keys())
            self.assertIn("packet_name", command.keys())
            self.assertIn("description", command.keys())
            self.assertIn("endianness", command.keys())
            self.assertIn("items", command.keys())

    def test_get_all_command_names_returns_empty_array_with_a_unknown_target(self):
        self.assertEqual(get_all_cmd_names("BLAH"), [])

    def test_get_all_command_names_returns_an_array_of_command_names(self):
        result = get_all_cmd_names("inst")
        self.assertEqual(type(result), list)
        self.assertEqual(type(result[0]), str)

    def test_get_all_cmd_names_excludes_hidden_commands_unless_hidden_is_true(self):
        names = get_all_cmd_names("inst")
        self.assertEqual(names, sorted(names))
        self.assertIn("ABORT", names)
        self.assertNotIn("DISABLED", names)
        self.assertIn("DISABLED", get_all_cmd_names("inst", hidden=True))

    def test_get_all_cmd_names_builds_the_hidden_list_once(self):
        # setup_system stores the packets without the hidden list like an older install
        with patch.object(TargetModel, "packets", wraps=TargetModel.packets) as packets:
            self.assertNotIn("DISABLED", get_all_cmd_names("inst"))
            self.assertNotIn("DISABLED", get_all_cmd_names("inst"))
        packets.assert_called_once()

    def test_get_parameter_returns_parameter_hash_for_state_parameter(self):
        result = get_param("inst", "Collect", "Type")
        self.assertEqual(result["name"], "TYPE")
        self.assertEqual(list(result["states"].keys()), ["NORMAL", "SPECIAL"])
        self.assertEqual({"value": 0}, result["states"]["NORMAL"])
        self.assertEqual({"value": 1, "hazardous": ""}, result["states"]["SPECIAL"])
        result = get_param("inst Collect Type")
        self.assertEqual(result["name"], "TYPE")
        self.assertEqual(list(result["states"].keys()), ["NORMAL", "SPECIAL"])
        self.assertEqual({"value": 0}, result["states"]["NORMAL"])
        self.assertEqual({"value": 1, "hazardous": ""}, result["states"]["SPECIAL"])

    def test_get_parameter_raises_with_invalid_params(self):
        with self.assertRaisesRegex(RuntimeError, "Target name, command name and parameter name required"):
            get_param("INST COLLECT")

    def test_get_parameter_returns_parameter_hash_for_array_parameter(self):
        result = get_param("INST", "ARYCMD", "ARRAY")
        self.assertEqual(result["name"], "ARRAY")
        self.assertEqual(result["bit_size"], 64)
        self.assertEqual(result["array_size"], 640)
        self.assertEqual(result["data_type"], "FLOAT")

    def test_get_command_returns_hash_for_the_command_and_parameters(self):
        result = get_cmd("inst", "Collect")
        self.assertEqual(type(result), dict)
        self.assertEqual(result["target_name"], "INST")
        self.assertEqual(result["packet_name"], "COLLECT")
        for parameter in result["items"]:
            self.assertEqual(type(parameter), dict)
            self.assertIn("name", parameter.keys())
            self.assertIn("bit_offset", parameter.keys())
            self.assertIn("bit_size", parameter.keys())
            self.assertIn("data_type", parameter.keys())
            self.assertIn("description", parameter.keys())
            self.assertIn("endianness", parameter.keys())
            self.assertIn("overflow", parameter.keys())
            # Non-Reserved items have default, min, max
            if parameter["name"] not in Packet.RESERVED_ITEM_NAMES:
                self.assertIn("default", parameter.keys())
                self.assertIn("minimum", parameter.keys())
                self.assertIn("maximum", parameter.keys())

                # Check a few of the parameters
                if parameter["name"] == "TYPE":
                    self.assertEqual(parameter["default"], 0)
                    self.assertEqual(parameter["data_type"], "UINT")
                    self.assertEqual(
                        parameter["states"],
                        (
                            {
                                "NORMAL": {"value": 0},
                                "SPECIAL": {"value": 1, "hazardous": ""},
                            }
                        ),
                    )
                    self.assertEqual(parameter["description"], "Collect type")
                    self.assertTrue(parameter["required"])
                    self.assertIsNone(parameter.get("units"))
                if parameter["name"] == "TEMP":
                    self.assertEqual(parameter["default"], 0.0)
                    self.assertEqual(parameter["data_type"], "FLOAT")
                    self.assertIsNone(parameter.get("states"))
                    self.assertEqual(parameter["description"], "Collect temperature")
                    self.assertEqual(parameter["units_full"], "Celsius")
                    self.assertEqual(parameter["units"], "C")
                    self.assertFalse(parameter["required"])

        result = get_cmd("inst   Collect")
        self.assertEqual(type(result), dict)
        self.assertEqual(result["target_name"], "INST")
        self.assertEqual(result["packet_name"], "COLLECT")

    def test_get_cmd_hazardous_returns_whether_the_command_with_parameters_is_hazardous(
        self,
    ):
        self.assertFalse(get_cmd_hazardous("inst collect with type NORMAL"))
        self.assertTrue(get_cmd_hazardous("INST COLLECT with TYPE SPECIAL"))

        self.assertFalse(get_cmd_hazardous("INST", "COLLECT", {"TYPE": "NORMAL"}))
        self.assertTrue(get_cmd_hazardous("INST", "COLLECT", {"TYPE": "SPECIAL"}))
        self.assertFalse(get_cmd_hazardous("INST", "COLLECT", {"TYPE": 0}))
        self.assertTrue(get_cmd_hazardous("INST", "COLLECT", {"TYPE": 1}))

    def test_get_cmd_hazardous_skips_parameters_not_passed_or_without_states(self):
        # https://github.com/OpenC3/cosmos/issues/4289
        # TYPE has states but is not passed
        self.assertFalse(get_cmd_hazardous("INST", "COLLECT", {}))
        # DURATION is passed but has no states
        self.assertFalse(get_cmd_hazardous("INST", "COLLECT", {"DURATION": 5}))
        self.assertTrue(get_cmd_hazardous("INST", "COLLECT", {"TYPE": "SPECIAL", "DURATION": 5}))

    def test_get_cmd_hazardous_uppercases_parameter_keys(self):
        # Matches Ruby's transform_keys(&:upcase) for every calling style
        self.assertTrue(get_cmd_hazardous("INST", "COLLECT", {"type": "SPECIAL"}))
        self.assertTrue(get_cmd_hazardous("INST", "COLLECT", {"TYPE": "SPECIAL"}))
        self.assertFalse(get_cmd_hazardous("INST", "COLLECT", {"type": "NORMAL"}))
        self.assertFalse(get_cmd_hazardous("INST", "COLLECT", {}))

    def test_get_cmd_hazardous_returns_whether_the_command_is_hazardous(self):
        self.assertTrue(get_cmd_hazardous("INST CLEAR"))
        self.assertTrue(get_cmd_hazardous("INST", "CLEAR"))

    def test_get_cmd_hazardous_raises_with_invalid_params(self):
        with self.assertRaisesRegex(RuntimeError, "Both Target Name and Command Name must be given"):
            get_cmd_hazardous("INST")

    def test_get_cmd_hazardous_raises_with_the_wrong_number_of_arguments(self):
        with self.assertRaisesRegex(RuntimeError, "Invalid number of arguments"):
            get_cmd_hazardous("INST", "COLLECT", "TYPE", "SPECIAL")

    def test_get_cmd_value_returns_command_values(self):
        before_cmd = time.time()
        cmd("INST COLLECT with TYPE NORMAL, DURATION 5")
        after_cmd = time.time()
        time.sleep(0.001)
        self.assertEqual(get_cmd_value("inst collect type"), "NORMAL")
        self.assertEqual(get_cmd_value("inst collect type", type="RAW"), 0)
        self.assertEqual(get_cmd_value("INST COLLECT DURATION"), 5.0)
        received_time = get_cmd_value("INST COLLECT RECEIVED_TIMESECONDS")
        packet_time = get_cmd_value("INST COLLECT PACKET_TIMESECONDS")
        self.assertGreaterEqual(received_time, before_cmd)
        self.assertLessEqual(received_time, after_cmd)
        self.assertGreaterEqual(packet_time, before_cmd)
        self.assertLessEqual(packet_time, after_cmd)
        self.assertEqual(get_cmd_value("INST COLLECT RECEIVED_COUNT"), 1)

        cmd("INST COLLECT with TYPE NORMAL, DURATION 7")
        time.sleep(0.001)
        self.assertEqual(get_cmd_value("INST COLLECT RECEIVED_COUNT"), 2)
        self.assertEqual(get_cmd_value("INST COLLECT DURATION"), 7.0)

    def test_get_cmd_value_returns_command_values_old_style(self):
        before_cmd = time.time()
        cmd("INST COLLECT with TYPE NORMAL, DURATION 5")
        after_cmd = time.time()
        time.sleep(0.001)
        self.assertEqual(get_cmd_value("inst", "collect", "type"), "NORMAL")
        self.assertEqual(get_cmd_value("INST", "COLLECT", "DURATION"), 5.0)
        received_time = get_cmd_value("INST", "COLLECT", "RECEIVED_TIMESECONDS")
        packet_time = get_cmd_value("INST", "COLLECT", "PACKET_TIMESECONDS")
        self.assertGreaterEqual(received_time, before_cmd)
        self.assertLessEqual(received_time, after_cmd)
        self.assertGreaterEqual(packet_time, before_cmd)
        self.assertLessEqual(packet_time, after_cmd)
        self.assertEqual(get_cmd_value("INST", "COLLECT", "RECEIVED_COUNT"), 1)

        cmd("INST COLLECT with TYPE NORMAL, DURATION 7")
        time.sleep(0.001)
        self.assertEqual(get_cmd_value("INST", "COLLECT", "RECEIVED_COUNT"), 2)
        self.assertEqual(get_cmd_value("INST", "COLLECT", "DURATION"), 7.0)

    def test_get_cmd_time_returns_command_times(self):
        now = time.time()
        cmd("INST COLLECT with TYPE NORMAL, DURATION 5")
        time.sleep(0.001)
        result = get_cmd_time("inst", "collect")
        self.assertEqual(result[0], ("INST"))
        self.assertEqual(result[1], ("COLLECT"))
        self.assertAlmostEqual(result[2], int(now), delta=1)

        result = get_cmd_time("INST")
        self.assertEqual(result[0], ("INST"))
        self.assertEqual(result[1], ("COLLECT"))
        self.assertAlmostEqual(result[2], int(now), delta=1)

        result = get_cmd_time()
        self.assertEqual(result[0], ("INST"))
        self.assertEqual(result[1], ("COLLECT"))
        self.assertAlmostEqual(result[2], int(now), delta=1)

        now = time.time()
        cmd("INST ABORT")
        time.sleep(0.001)
        result = get_cmd_time("INST")
        self.assertEqual(result[0], ("INST"))
        self.assertEqual(result[1], ("ABORT"))  # New latest is ABORT
        self.assertAlmostEqual(result[2], int(now), delta=1)

        result = get_cmd_time()
        self.assertEqual(result[0], ("INST"))
        self.assertEqual(result[1], ("ABORT"))
        self.assertAlmostEqual(result[2], int(now), delta=1)

    def test_get_cmd_time_returns_the_target_of_the_latest_command(self):
        # A target sorted after INST with no commands sent must not be returned
        TargetModel(folder_name="ZZZ", name="ZZZ", scope="DEFAULT").create()
        cmd("INST ABORT")
        time.sleep(0.001)
        result = get_cmd_time()
        self.assertEqual(result[0], "INST")
        self.assertEqual(result[1], "ABORT")

    def test_get_cmd_time_returns_0_if_no_times_are_set(self):
        self.assertEqual(get_cmd_time("INST", "ABORT"), ("INST", "ABORT", 0, 0))
        self.assertEqual(get_cmd_time("INST"), (None, None, 0, 0))
        self.assertEqual(get_cmd_time(), (None, None, 0, 0))

    def test_get_cmd_cnt_complains_about_non_existant_targets(self):
        with self.assertRaisesRegex(RuntimeError, "Packet definition 'BLAH ABORT' does not exist"):
            get_cmd_cnt("BLAH", "ABORT")

    def test_get_cmd_cnt_complains_about_non_existant_packets(self):
        with self.assertRaisesRegex(RuntimeError, "Packet definition 'INST BLAH' does not exist"):
            get_cmd_cnt("INST BLAH")

    def test_get_cmd_cnt_returns_the_transmit_count(self):
        start = get_cmd_cnt("inst", "collect")
        cmd("INST COLLECT with TYPE NORMAL, DURATION 5")
        # Send unrelated commands to ensure specific command count
        cmd("INST ABORT")
        cmd_no_hazardous_check("INST CLEAR")
        time.sleep(0.001)

        count = get_cmd_cnt("INST", "COLLECT")
        self.assertEqual(count, start + 1)
        count = get_cmd_cnt("INST   COLLECT")
        self.assertEqual(count, start + 1)

    def test_get_cmd_cnts_returns_transmit_count_for_commands(self):
        cmd("INST ABORT")
        cmd("INST COLLECT with TYPE NORMAL, DURATION 5")
        time.sleep(0.001)
        cnts = get_cmd_cnts([["inst", "abort"], ["INST", "COLLECT"]])
        self.assertEqual(cnts, ([1, 1]))
        cmd("INST ABORT")
        cmd("INST ABORT")
        cmd("INST COLLECT with TYPE NORMAL, DURATION 5")
        time.sleep(0.001)
        cnts = get_cmd_cnts([["INST", "ABORT"], ["INST", "COLLECT"]])
        self.assertEqual(cnts, ([3, 2]))

    def test_get_cmd_cnts_raises_with_invalid_input(self):
        # https://github.com/OpenC3/cosmos/issues/4291
        for target_commands in ([], ["INST", "ABORT"], "INST ABORT"):
            with self.assertRaisesRegex(RuntimeError, "get_cmd_cnts takes a list of lists"):
                get_cmd_cnts(target_commands)

    def test_cmd_variants_forward_manual(self):
        # https://github.com/OpenC3/cosmos/issues/4290
        for name in [
            "cmd",
            "cmd_no_range_check",
            "cmd_no_hazardous_check",
            "cmd_no_checks",
            "cmd_raw",
            "cmd_raw_no_range_check",
            "cmd_raw_no_hazardous_check",
            "cmd_raw_no_checks",
        ]:
            func = globals()[name]
            with patch("openc3.api.cmd_api.authorize", return_value={"username": "user"}) as authorize:
                func("INST ABORT", manual=True)
                self.assertTrue(authorize.call_args.kwargs["manual"])


# INST is installed on db_shard 1 while its interface stays on db_shard 0
class TestCmdApiMultipleDbShards(unittest.TestCase):
    def setUp(self):
        mock_redis(self)
        setup_system(db_shards={"INST": 1})

        self.interface = MyInterface()
        self.interface.name = "INST_INT"
        self.interface.target_names = ["INST"]
        self.interface.cmd_target_names = ["INST"]
        self.interface.tlm_target_names = ["INST"]
        self.interface.cmd_target_enabled = {"INST": True}
        self.interface.tlm_target_enabled = {"INST": True}
        InterfaceModel(name="INST_INT", scope="DEFAULT").create()
        InterfaceStatusModel.set(self.interface.as_json(), scope="DEFAULT")

        self.icht = InterfaceCmdHandlerThread(self.interface, None, scope="DEFAULT")
        self.thread = self.icht.start()
        # cmd writes to INST's CMD topic on db_shard 1 once, so the handler thread
        # must have started reading it or it skips the command and cmd times out
        wait_for_first_topic_read(shard_redis(1), self.thread)

    def tearDown(self):
        self.icht.graceful_kill()
        self.thread.join()

    def test_cmd_is_sent_acked_and_logged_on_the_target_db_shard(self):
        command = cmd("INST ABORT", timeout=2)
        self.assertEqual(command["cmd_name"], "ABORT")
        shard0 = shard_redis(0)
        shard1 = shard_redis(1)
        for topic in ["{DEFAULT__CMD}TARGET__INST", "{DEFAULT__ACKCMD}TARGET__INST", "DEFAULT__COMMAND__{INST}__ABORT"]:
            self.assertEqual(shard1.xlen(topic), 1, topic)
            self.assertFalse(shard0.exists(topic), topic)
        self.assertEqual(shard1.hget("DEFAULT__COMMANDCNTS__{INST}", "ABORT"), b"1")
        self.assertFalse(shard0.exists("DEFAULT__COMMANDCNTS__{INST}"))
        self.assertEqual(get_cmd_buffer("INST ABORT")["target_name"], b"INST")


class BuildCommand(unittest.TestCase):
    @patch("openc3.microservices.microservice.System")
    @patch("openc3.microservices.decom_microservice.LimitsEventTopic")
    def setUp(self, mock_let, mock_system):
        redis = mock_redis(self)
        setup_system()

        orig_xread = redis.xread

        # Override xread to ignore the block and count keywords
        def xread_side_effect(*args, **kwargs):
            return orig_xread(*args)

        redis.xread = Mock()
        redis.xread.side_effect = xread_side_effect

        model = MicroserviceModel(
            name="DEFAULT__DECOM__INST_INT",
            scope="DEFAULT",
            target_names=["INST"],
        )
        model.create()
        self.dm = DecomMicroservice("DEFAULT__DECOM__INST_INT")
        self.dm_thread = threading.Thread(target=self.dm.run)
        self.dm_thread.start()
        # build_cmd writes to DECOMINTERFACE once, so the run thread must have
        # started reading or it skips the request and build_cmd times out
        wait_for_first_topic_read(redis, self.dm_thread)

    def tearDown(self):
        self.dm.shutdown()
        self.dm_thread.join()

    def test_complains_about_unknown_targets(self):
        with self.assertRaisesRegex(
            RuntimeError,
            "Timeout of 0.001s waiting for cmd ack. Does target 'BLAH' exist?",
        ):
            build_cmd("BLAH COLLECT", timeout=0.001)

    def test_complains_about_unknown_commands(self):
        with self.assertRaisesRegex(RuntimeError, "does not exist"):
            build_cmd("INST", "BLAH")

    def test_build_command_processes_a_string(self):
        cmd = build_cmd("inst Collect with type NORMAL, Duration 5")
        self.assertEqual(cmd["target_name"], "INST")
        self.assertEqual(cmd["packet_name"], "COLLECT")
        self.assertEqual(
            cmd["buffer"],
            b"\x13\xe7\xc0\x00\x00\x00\x00\x01\x00\x00@\xa0\x00\x00\xab\x00\x00\x00\x00",
        )

    def test_complains_if_parameters_are_not_separated_by_commas(self):
        with self.assertRaisesRegex(RuntimeError, "Missing comma"):
            build_cmd("INST COLLECT with TYPE NORMAL DURATION 5")

    def test_complains_if_parameters_dont_have_values(self):
        with self.assertRaisesRegex(RuntimeError, "Missing value"):
            build_cmd("INST COLLECT with TYPE")

    def test_processes_parameters(self):
        cmd = build_cmd("inst", "Collect", {"TYPE": "NORMAL", "Duration": 5})
        self.assertEqual(cmd["target_name"], "INST")
        self.assertEqual(cmd["packet_name"], "COLLECT")
        self.assertEqual(
            cmd["buffer"],
            b"\x13\xe7\xc0\x00\x00\x00\x00\x01\x00\x00@\xa0\x00\x00\xab\x00\x00\x00\x00",
        )

    def test_processes_commands_without_parameters(self):
        cmd = build_cmd("INST", "ABORT")
        self.assertEqual(cmd["target_name"], "INST")
        self.assertEqual(cmd["packet_name"], "ABORT")
        self.assertEqual(cmd["buffer"], b"\x13\xe7\xc0\x00\x00\x00\x00\x02")  # Pkt ID 2

        cmd = build_cmd("INST CLEAR")
        self.assertEqual(cmd["target_name"], "INST")
        self.assertEqual(cmd["packet_name"], "CLEAR")
        self.assertEqual(cmd["buffer"], b"\x13\xe7\xc0\x00\x00\x00\x00\x03")  # Pkt ID 3

    def test_complains_about_too_many_parameters(self):
        with self.assertRaisesRegex(RuntimeError, "Invalid number of arguments"):
            build_cmd("INST", "COLLECT", "TYPE", "DURATION")

    def test_warns_about_required_parameters(self):
        with self.assertRaisesRegex(RuntimeError, "Required"):
            build_cmd("INST COLLECT with DURATION 5")

    def test_warns_about_out_of_range_parameters(self):
        with self.assertRaisesRegex(RuntimeError, "not in valid range"):
            build_cmd("INST COLLECT with TYPE NORMAL, DURATION 1000")
        cmd = build_cmd("INST COLLECT with TYPE NORMAL, DURATION 1000", range_check=False)
        self.assertEqual(cmd["target_name"], "INST")
        self.assertEqual(cmd["packet_name"], "COLLECT")
