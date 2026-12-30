# Copyright 2026 OpenC3, Inc.
# All Rights Reserved.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
# See LICENSE.md for more details.

# This file may also be used under the terms of a commercial license
# if purchased from OpenC3, Inc.

import os
import time
import unittest
from datetime import UTC, datetime, timedelta
from typing import Any
from unittest.mock import MagicMock, patch

import openc3.script
from openc3.script import ontology_role
from openc3.script.server_proxy import ApiServerProxy
from openc3.utilities import ontology_roles
from test.test_helper import capture_io


def instance(target_name, ontology, name=None, label=None):
    prefix = "_".join(part for part in (ontology, name) if part)
    return {
        "target_name": target_name,
        "ontology": ontology,
        "versions": ["1.0"],
        "instance": name,
        "label": label,
        "commands": {"OFF": {"packet_name": f"{prefix}_OFF"}},
        "telemetry": {"STATUS": {"packet_name": f"{prefix}_STATUS"}},
    }


class FakeServer:
    """Answers what ontology_role asks the server, and records the other calls"""

    def __init__(self):
        self.calls = []
        self.value: Any = 0.1
        self.versions = []
        self.request = MagicMock()
        self.instances = [
            instance("PS", "POWER_SUPPLY", "CH1"),
            instance("PS", "POWER_SUPPLY", "CH2", "Payload"),
            instance("RELAY", "SWITCH"),
        ]

    def get_ontology_instances(self, ontology_name, version, scope):
        self.versions.append(version)
        return [each for each in self.instances if each["ontology"] == ontology_name]

    def get_ontology(self, ontology_name, scope):
        return {"name": "LIGHT"} if ontology_name == "LIGHT" else None

    def __getattr__(self, method_name):
        def method(*args, **kwargs):
            self.calls.append([method_name, *args])
            if "log_message" in kwargs:
                target_name, cmd_name = args[0].split()
                return {"target_name": target_name, "cmd_name": cmd_name, "cmd_params": {}, "obfuscated_items": []}
            return self.value

        return method


class OntologyTestCase(unittest.TestCase):
    def setUp(self):
        self.server = FakeServer()
        # Without its constructor, which connects to the server
        proxy: Any = object.__new__(ApiServerProxy)
        proxy.json_drb = self.server
        self.enterContext(patch.object(openc3.script, "API_SERVER", proxy))
        self.set_env("OPENC3_SCRIPT_INTERACTIVE", "false")
        os.environ.pop("ROLE_BUS", None)
        ontology_roles.clear()
        self.addCleanup(ontology_roles.clear)

    def set_env(self, name, value):
        # Restores the whole environment afterwards
        self.enterContext(patch.dict(os.environ, {name: value}))

    def output(self, method, *args, **kwargs):
        for stdout in capture_io():
            method(*args, **kwargs)
            return stdout.getvalue()


class TestOntologyRole(OntologyTestCase):
    def test_stands_for_the_target(self):
        self.assertEqual(self.output(ontology_role, "switch", target="relay"), "$SWITCH is RELAY\n")
        self.assertEqual(self.output(openc3.script.cmd, "$SWITCH OFF"), 'cmd("RELAY SWITCH_OFF")  # $SWITCH\n')
        self.assertEqual(self.server.calls, [["cmd", "RELAY SWITCH_OFF"]])

    def test_returns_what_the_target_implements(self):
        chosen = ontology_role("SWITCH", target="RELAY")
        self.assertEqual(chosen["target_name"], "RELAY")
        self.assertEqual(chosen["commands"], {"OFF": {"packet_name": "SWITCH_OFF"}})

    def test_asks_the_server_for_compatible_versions(self):
        ontology_role("SWITCH", 1, target="RELAY")
        ontology_role("SWITCH", version="1.0", target="RELAY")
        self.assertEqual(self.server.versions, ["1", "1.0"])

    def test_uses_the_target_of_the_call_before_the_environment(self):
        self.set_env("ROLE_BUS", "PS CH1")
        self.assertEqual(
            self.output(ontology_role, "POWER_SUPPLY", name="bus", target="ps", instance="ch2"),
            "$BUS is PS CH2 (Payload)\n",
        )
        self.assertEqual(
            self.output(ontology_role, "POWER_SUPPLY", name="BUS", target="PS CH2"), "$BUS is PS CH2 (Payload)\n"
        )
        self.assertEqual(self.output(ontology_role, "POWER_SUPPLY", name="BUS"), "$BUS is PS CH1, from ROLE_BUS\n")

    def test_never_uses_another_target_than_the_one_named(self):
        with self.assertRaisesRegex(RuntimeError, "^PS doesn't implement POWER_SUPPLY 1, but PS CH1 and PS CH2 do$"):
            ontology_role("POWER_SUPPLY", 1, target="PS")
        with (
            patch.dict(os.environ, {"ROLE_SWITCH": "INST"}),
            self.assertRaisesRegex(RuntimeError, "^INST isn't installed or doesn't implement SWITCH$"),
        ):
            ontology_role("SWITCH")

    def test_asks_the_user(self):
        self.set_env("OPENC3_SCRIPT_INTERACTIVE", "true")
        with patch.object(openc3.script, "combo_box", side_effect=["something else", "PS CH2 (Payload)"]) as combo_box:
            self.assertEqual(
                self.output(ontology_role, "POWER_SUPPLY", name="BUS"), "$BUS is PS CH2 (Payload), chosen by the user\n"
            )
            combo_box.assert_called_with("Which POWER_SUPPLY should $BUS be?", "PS CH1", "PS CH2 (Payload)")
            # Procedures which use the same role don't ask again
            self.assertEqual(
                self.output(ontology_role, "POWER_SUPPLY", name="BUS"), "$BUS is PS CH2 (Payload) as before\n"
            )

    def test_asks_even_if_only_one_target_implements_the_ontology(self):
        with self.assertRaisesRegex(
            RuntimeError, "no user to ask. Set the environment variable ROLE_SWITCH to one of: RELAY$"
        ):
            ontology_role("SWITCH")
        self.set_env("OPENC3_SCRIPT_INTERACTIVE", "true")
        with patch.object(openc3.script, "combo_box", return_value="RELAY") as combo_box:
            self.assertEqual(self.output(ontology_role, "SWITCH"), "$SWITCH is RELAY, chosen by the user\n")
            combo_box.assert_called_once_with("Which SWITCH should $SWITCH be?", "RELAY")

    def test_asks_again_if_the_target_is_gone(self):
        self.set_env("OPENC3_SCRIPT_INTERACTIVE", "true")
        ontology_role("POWER_SUPPLY", name="BUS", target="PS CH2")
        self.server.instances = [self.server.instances[0], instance("PS2", "POWER_SUPPLY")]
        with patch.object(openc3.script, "combo_box", return_value="ps2"):
            self.assertEqual(
                self.output(ontology_role, "POWER_SUPPLY", name="BUS"), "$BUS is PS2, chosen by the user\n"
            )

    def test_fails_if_theres_no_user_to_ask(self):
        with patch.object(openc3.script, "combo_box") as combo_box:
            with self.assertRaisesRegex(
                RuntimeError,
                r"^No target is chosen for \$BUS and there's no user to ask. "
                r"Set the environment variable ROLE_BUS to one of: PS CH1, PS CH2$",
            ):
                ontology_role("POWER_SUPPLY", name="BUS")
            os.environ.pop("OPENC3_SCRIPT_INTERACTIVE")
            with (
                patch("sys.stdin", MagicMock(isatty=lambda: False)),
                self.assertRaisesRegex(RuntimeError, "no user to ask"),
            ):
                ontology_role("POWER_SUPPLY", name="BUS")
            combo_box.assert_not_called()

    def test_says_whats_missing(self):
        with self.assertRaisesRegex(RuntimeError, "^No installed target implements LIGHT 1.2$"):
            ontology_role("LIGHT", "1.2")
        with self.assertRaisesRegex(RuntimeError, "^Ontology LIHGT isn't installed$"):
            ontology_role("LIHGT")

    def test_checks_its_arguments(self):
        for name in ("$BUS", "MY__BUS", "2ND"):
            with self.assertRaisesRegex(RuntimeError, "^Invalid role name"):
                ontology_role("SWITCH", name=name)
        with self.assertRaisesRegex(RuntimeError, "^instance 'CH2' needs the target it belongs to$"):
            ontology_role("POWER_SUPPLY", instance="CH2")


class TestRole(OntologyTestCase):
    def setUp(self):
        super().setUp()
        ontology_role("POWER_SUPPLY", name="BUS", target="PS CH2")

    def test_works_in_checks_and_waits(self):
        self.assertEqual(
            self.output(openc3.script.check, "$BUS STATUS MEAS_VOLTAGE < 0.5"),
            "CHECK: PS POWER_SUPPLY_CH2_STATUS MEAS_VOLTAGE ($BUS) < 0.5 success with value == 0.1\n",
        )
        self.assertIn(
            "CHECK: PS POWER_SUPPLY_CH2_STATUS MEAS_VOLTAGE ($BUS) < 0.5 success",
            self.output(openc3.script.wait_check, "$BUS", "STATUS", "MEAS_VOLTAGE", "< 0.5", 1),
        )
        self.assertIn(
            "WARN: WAIT: PS POWER_SUPPLY_CH2_STATUS ($BUS) expected to be received 1 times",
            self.output(openc3.script.wait_packet, "$BUS", "STATUS", 1, 0.01, 0.01),
        )
        self.assertEqual({tuple(call[1:3]) for call in self.server.calls}, {("PS", "POWER_SUPPLY_CH2_STATUS")})

    def test_works_in_methods_which_print_their_call(self):
        for method_name, args, expected in [
            (
                "set_tlm",
                ["$BUS STATUS MEAS_VOLTAGE = 5"],
                'set_tlm("PS POWER_SUPPLY_CH2_STATUS MEAS_VOLTAGE = 5", type="CONVERTED")  # $BUS\n',
            ),
            (
                "override_tlm",
                ["$BUS", "STATUS", "MEAS_VOLTAGE", 5],
                'override_tlm("PS", "POWER_SUPPLY_CH2_STATUS", "MEAS_VOLTAGE", 5, type="ALL")  # $BUS\n',
            ),
            (
                "normalize_tlm",
                ["$BUS STATUS MEAS_VOLTAGE"],
                'normalize_tlm("PS POWER_SUPPLY_CH2_STATUS MEAS_VOLTAGE", type="ALL")  # $BUS\n',
            ),
            (
                "inject_tlm",
                ["$BUS", "STATUS", {"MEAS_VOLTAGE": 5}],
                'inject_tlm("PS", "POWER_SUPPLY_CH2_STATUS", '
                "{'MEAS_VOLTAGE': 5}, type=\"CONVERTED\", stored=False)  # $BUS\n",
            ),
        ]:
            self.assertEqual(self.output(getattr(openc3.script, method_name), *args), expected)
        self.assertNotIn("$", str(self.server.calls))

    def test_works_when_disconnected(self):
        self.server.value = {"target_name": "PS", "packet_name": "OFF", "items": [], "obfuscated_items": []}
        with patch.object(openc3.script, "DISCONNECT", True):
            self.assertIn('cmd("PS POWER_SUPPLY_CH2_OFF")  # $BUS\n', self.output(openc3.script.cmd, "$BUS", "OFF"))
        self.assertEqual(self.server.calls, [["get_cmd", "PS", "POWER_SUPPLY_CH2_OFF"]])

    def test_names_the_packets_it_subscribed_to(self):
        self.server.value = "ID"
        id = openc3.script.API_SERVER.subscribe_packets([["$BUS", "STATUS"]])
        packet = {"target_name": "PS", "packet_name": "POWER_SUPPLY_CH2_STATUS", "MEAS_VOLTAGE": 5}
        self.server.value = ("ID2", [dict(packet)])
        id, packets = openc3.script.get_packets(id)
        self.assertEqual(id, "ID2")
        self.assertEqual(packets, [{**packet, "role_name": "$BUS", "role_packet_name": "STATUS"}])

    def test_isnt_sent_to_the_server_by_methods_which_dont_support_it(self):
        start = datetime.fromtimestamp(time.time(), UTC) + timedelta(minutes=1)
        stop = start + timedelta(seconds=5)
        with self.assertRaisesRegex(RuntimeError, r"can't use \$BUS"):
            openc3.script.create_timeline_activity(
                "TL", kind="COMMAND", start=start, stop=stop, data={"command": "$BUS OFF"}
            )
        with self.assertRaisesRegex(RuntimeError, r"doesn't work with \$BUS"):
            openc3.script.API_SERVER.set_limits("$BUS", "STATUS", "MEAS_VOLTAGE", 0, 1, 2, 3)
        self.server.request.assert_not_called()
        self.assertEqual(self.server.calls, [])
