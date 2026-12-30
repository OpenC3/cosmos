# Copyright 2026 OpenC3, Inc.
# All Rights Reserved.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
# See LICENSE.md for more details.

# This file may also be used under the terms of a commercial license
# if purchased from OpenC3, Inc.

import importlib
import inspect
import pkgutil
import unittest

import openc3.api
from openc3.utilities import ontology_roles
from openc3.utilities.ontology_roles import resolve


def instance(target_name, name=None, label=None):
    prefix = "_".join(part for part in ("POWER_SUPPLY", name) if part)
    return {
        "target_name": target_name,
        "ontology": "POWER_SUPPLY",
        "versions": ["1.0"],
        "instance": name,
        "label": label,
        "commands": {
            "OFF": {"packet_name": f"{prefix}_OFF"},
            "SET_VOLTAGE": {"packet_name": f"{prefix}_SET_VOLTAGE"},
        },
        "telemetry": {"STATUS": {"packet_name": f"{prefix}_STATUS"}},
    }


class TestOntologyRoles(unittest.TestCase):
    def setUp(self):
        ontology_roles.clear()
        self.addCleanup(ontology_roles.clear)
        ontology_roles.set_role("BUS", "POWER_SUPPLY", instance("PS", "CH2", "Payload"), "DEFAULT")

    def resolve(self, method_name, *args, scope="DEFAULT"):
        return list(resolve(method_name, args, scope))

    def test_decides_what_roles_do_in_each_api_method_which_takes_a_target(self):
        target_params = {
            "args",
            "target_name",
            "target_names",
            "target_commands",
            "target_packets",
            "packets",
            "items",
            "ignored_items",
        }
        methods = {}
        for module in pkgutil.iter_modules(openc3.api.__path__):
            methods.update(vars(importlib.import_module(f"openc3.api.{module.name}")))
        takes_target = {
            name for name in openc3.api.WHITELIST if target_params & set(inspect.signature(methods[name]).parameters)
        }
        self.assertGreater(len(takes_target), 50)
        self.assertEqual(takes_target - set(ontology_roles.NAMES_KIND), set())

    def test_leaves_calls_without_a_role_alone(self):
        args = ("INST HEALTH_STATUS TEMP1",)
        self.assertIs(resolve("tlm", args, "DEFAULT"), args)
        self.assertEqual(self.resolve("get_tlm_cnts", [["INST", "HEALTH_STATUS"]]), [[["INST", "HEALTH_STATUS"]]])
        self.assertEqual(self.resolve("tlm"), [])
        self.assertEqual(self.resolve("get_overall_limits_state"), [])
        self.assertEqual(self.resolve("get_tlm_values", None), [None])
        self.assertEqual(self.resolve("get_limits_groups"), [])

    def test_leaves_other_methods_alone(self):
        self.assertEqual(self.resolve("stash_set", "choice", "$BUS"), ["choice", "$BUS"])

    def test_gives_commands_and_telemetry_real_names_in_either_calling_style(self):
        for method_name, args, expected in [
            ("cmd", ["$BUS SET_VOLTAGE with VOLTAGE 5"], ["PS POWER_SUPPLY_CH2_SET_VOLTAGE with VOLTAGE 5"]),
            (
                "cmd",
                ["$BUS", "SET_VOLTAGE", {"VOLTAGE": 5}],
                ["PS", "POWER_SUPPLY_CH2_SET_VOLTAGE", {"VOLTAGE": 5}],
            ),
            ("tlm", ["$BUS STATUS MEAS_VOLTAGE"], ["PS POWER_SUPPLY_CH2_STATUS MEAS_VOLTAGE"]),
            ("tlm", ["$BUS", "STATUS", "MEAS_VOLTAGE"], ["PS", "POWER_SUPPLY_CH2_STATUS", "MEAS_VOLTAGE"]),
            ("set_tlm", ['$BUS STATUS OUTPUT = "$BUS  ON"'], ['PS POWER_SUPPLY_CH2_STATUS OUTPUT = "$BUS  ON"']),
            # Case doesn't matter, like it doesn't for real names
            ("tlm", [" $bus status meas_voltage"], ["PS POWER_SUPPLY_CH2_STATUS meas_voltage"]),
        ]:
            self.assertEqual(self.resolve(method_name, *args), expected)

    def test_only_changes_the_roles_names_in_lists(self):
        self.assertEqual(
            self.resolve(
                "get_tlm_values", ["$BUS__STATUS__MEAS_VOLTAGE__RAW", None, "INST__HK__TEMP__RAW__LIMITS"], None
            ),
            [["PS__POWER_SUPPLY_CH2_STATUS__MEAS_VOLTAGE__RAW", None, "INST__HK__TEMP__RAW__LIMITS"], None],
        )
        self.assertEqual(
            self.resolve("get_tlm_cnts", [["$BUS", "STATUS"], ["INST", "HK"]]),
            [[["PS", "POWER_SUPPLY_CH2_STATUS"], ["INST", "HK"]]],
        )
        self.assertEqual(self.resolve("get_cmd_cnts", [("$BUS", "OFF")]), [[["PS", "POWER_SUPPLY_CH2_OFF"]]])

    def test_gives_the_real_target_where_no_packet_is_expected(self):
        for method_name, args, expected in [
            ("get_all_tlm", ["$BUS"], ["PS"]),
            ("interface_target_enable", ["PS_INT", "$BUS"], ["PS_INT", "PS"]),
            ("map_target_to_interface", [["INST", "$BUS"], "PS_INT"], [["INST", "PS"], "PS_INT"]),
            ("get_cmd_time", ["$BUS"], ["PS"]),
            ("get_cmd_time", ["$BUS", None], ["PS", None]),
        ]:
            self.assertEqual(self.resolve(method_name, *args), expected)

    def test_only_has_the_packets_of_the_ontology(self):
        with self.assertRaisesRegex(RuntimeError, r"^\$BUS is PS CH2, which has no POWER_SUPPLY SELF_TEST command$"):
            self.resolve("cmd", "$BUS SELF_TEST")
        with self.assertRaisesRegex(RuntimeError, r"which has no POWER_SUPPLY LATEST packet$"):
            self.resolve("tlm", "$BUS LATEST TEMP")

    def test_complains_about_roles_which_arent_declared(self):
        with self.assertRaisesRegex(RuntimeError, r"^Unknown role \$LAMP. Declare it with ontology_role first.$"):
            self.resolve("cmd", "$LAMP OFF")
        with self.assertRaisesRegex(RuntimeError, r"^\$BUS is a role in scope DEFAULT, not OTHER$"):
            self.resolve("cmd", "$BUS OFF", scope="OTHER")

    def test_refuses_limits(self):
        with self.assertRaisesRegex(RuntimeError, r"^set_limits doesn't work with \$BUS. Limits belong"):
            self.resolve("set_limits", "$BUS", "STATUS", "MEAS_VOLTAGE", 0, 1, 2, 3)
        with self.assertRaisesRegex(RuntimeError, r"^disable_limits doesn't work with \$BUS\."):
            self.resolve("disable_limits", "$BUS STATUS MEAS_VOLTAGE")
        with self.assertRaisesRegex(RuntimeError, r"\$BUS"):
            self.resolve("get_overall_limits_state", [["$BUS", "STATUS", None]])

    def test_refuses_roles_in_requests_for_what_the_server_keeps(self):
        for endpoint, data in [
            ("/openc3-api/timeline/TL/activities", {"data": {"command": "$BUS OFF"}}),
            ("/openc3-api/autonomic/DEFAULT/trigger", {"left": {"type": "item", "target": "$BUS"}}),
            ("/openc3-api/autonomic/reaction", {"actions": [{"type": "command", "value": "$LAMP OFF"}]}),
            ("/openc3-api/screen/$BUS/STATUS", None),
            ("/openc3-api/screen/%24BUS/STATUS", None),
        ]:
            with self.assertRaisesRegex(RuntimeError, r"can't use \$(BUS|LAMP), because only this script knows"):
                ontology_roles.check_request(endpoint, data)

    def test_allows_other_requests(self):
        for endpoint, data in [
            ("/openc3-api/timeline/TL/activities", {"data": {"command": "INST ABORT", "notes": "cost $5"}}),
            ("/openc3-api/metadata", {"metadata": {"note": "$BUS was off"}}),
            (None, None),
        ]:
            ontology_roles.check_request(endpoint, data)

    def test_refuses_roles_in_streams(self):
        for names in [
            ["DECOM__TLM__$BUS__STATUS__MEAS_VOLTAGE__RAW"],
            [["DECOM__TLM__$BUS__STATUS__MEAS_VOLTAGE__RAW", "1"]],
        ]:
            with self.assertRaisesRegex(RuntimeError, r"streaming API doesn't work with \$BUS\."):
                ontology_roles.check_stream(names)
        ontology_roles.check_stream(["DECOM__TLM__INST__HK__TEMP__RAW"])

    def test_shows_the_real_names_and_the_role(self):
        self.assertEqual(
            ontology_roles.describe("$bus", "status", "meas_voltage"),
            "PS POWER_SUPPLY_CH2_STATUS MEAS_VOLTAGE ($BUS)",
        )
        self.assertEqual(ontology_roles.describe("inst", "hk"), "INST HK")
        self.assertEqual(
            ontology_roles.resolve_call("cmd", ("$bus OFF",), "DEFAULT"), (("PS POWER_SUPPLY_CH2_OFF",), "  # $BUS")
        )
        self.assertEqual(ontology_roles.resolve_call("cmd", ("INST ABORT",), "DEFAULT"), (("INST ABORT",), ""))

    def test_adds_the_role_to_packets_subscribed_to_by_it(self):
        self.resolve("subscribe_packets", [["$BUS", "STATUS"], ["PS", "STATUS"]])
        packets = [
            {"target_name": "PS", "packet_name": "POWER_SUPPLY_CH2_STATUS"},
            {"target_name": "PS", "packet_name": "STATUS"},
        ]
        ontology_roles.add_names(packets, "DEFAULT")
        self.assertEqual((packets[0]["role_name"], packets[0]["role_packet_name"]), ("$BUS", "STATUS"))
        self.assertEqual(packets[1], {"target_name": "PS", "packet_name": "STATUS"})

    def test_never_uses_another_instance_than_the_one_named(self):
        channels = [instance("PS", "CH1"), instance("PS", "CH2")]
        self.assertIs(ontology_roles.find_instance("PS CH2", channels, "POWER_SUPPLY 1"), channels[1])
        for named, conforming, message in [
            ("PS", channels, "PS doesn't implement POWER_SUPPLY, but PS CH1 and PS CH2 do"),
            ("PS", channels[:1], "PS doesn't implement POWER_SUPPLY, but PS CH1 does"),
            ("INST", channels, "INST isn't installed or doesn't implement POWER_SUPPLY"),
        ]:
            with self.assertRaisesRegex(RuntimeError, f"^{message}$"):
                ontology_roles.find_instance(named, conforming, "POWER_SUPPLY")
