# Copyright 2026 OpenC3, Inc.
# All Rights Reserved.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
# See LICENSE.md for more details.

# This file may also be used under the terms of a commercial license
# if purchased from OpenC3, Inc.

import json
import unittest

from openc3.models.scope_model import ScopeModel
from openc3.utilities.store import Store
from test.test_helper import mock_redis


class TestScopeModel(unittest.TestCase):
    def setUp(self):
        mock_redis(self)

    def test_defaults_critical_cmd_approvers_to_1(self):
        self.assertEqual(ScopeModel(name="DEFAULT").critical_cmd_approvers, 1)
        self.assertEqual(ScopeModel(name="DEFAULT", critical_cmd_approvers=None).critical_cmd_approvers, 1)

    def test_converts_critical_cmd_approvers_to_int(self):
        self.assertEqual(ScopeModel(name="DEFAULT", critical_cmd_approvers="3").critical_cmd_approvers, 3)

    def test_raises_on_non_integer_critical_cmd_approvers(self):
        for value in [1.9, 2.0, "2oops", "1.9", "", " ", "-1", True]:
            with self.assertRaisesRegex(
                RuntimeError, rf"Invalid value for critical_cmd_approvers: {value} \(must be 1 to 10\)"
            ):
                ScopeModel(name="DEFAULT", critical_cmd_approvers=value)
        # Base 10, matching Ruby
        self.assertEqual(ScopeModel(name="DEFAULT", critical_cmd_approvers="010").critical_cmd_approvers, 10)

    def test_raises_on_critical_cmd_approvers_less_than_1(self):
        with self.assertRaisesRegex(RuntimeError, "Invalid value for critical_cmd_approvers"):
            ScopeModel(name="DEFAULT", critical_cmd_approvers=0)

    def test_allows_up_to_10_critical_cmd_approvers(self):
        self.assertEqual(ScopeModel(name="DEFAULT", critical_cmd_approvers=10).critical_cmd_approvers, 10)
        with self.assertRaisesRegex(RuntimeError, r"Invalid value for critical_cmd_approvers: 11 \(must be 1 to 10\)"):
            ScopeModel(name="DEFAULT", critical_cmd_approvers=11)

    def test_as_json_round_trip(self):
        model = ScopeModel(name="DEFAULT", critical_commanding="NORMAL", critical_cmd_approvers=2)
        json_data = model.as_json()
        self.assertEqual(json_data["critical_commanding"], "NORMAL")
        self.assertEqual(json_data["critical_cmd_approvers"], 2)
        model = ScopeModel.from_json(json_data)
        self.assertEqual(model.critical_cmd_approvers, 2)

    def test_from_json_without_critical_cmd_approvers(self):
        # Scopes saved before critical_cmd_approvers existed default to 1
        model = ScopeModel.from_json({"name": "DEFAULT", "critical_commanding": "ALL"})
        self.assertEqual(model.critical_cmd_approvers, 1)

    def test_enabled_defaults_to_true(self):
        self.assertTrue(ScopeModel(name="OTHER").enabled)
        # Scopes saved before enabled existed are enabled
        self.assertTrue(ScopeModel.from_json({"name": "OTHER"}).enabled)
        self.assertTrue(ScopeModel(name="OTHER", enabled="true").enabled)
        self.assertFalse(ScopeModel(name="OTHER", enabled="false").enabled)

    def test_disabled_scopes(self):
        ScopeModel(name="DEFAULT").create()
        ScopeModel(name="ON").create()
        ScopeModel(name="OFF", enabled=False).create()
        self.assertEqual(ScopeModel.disabled_scopes(), ["OFF"])
        self.assertTrue(ScopeModel.scope_enabled("ON"))
        self.assertFalse(ScopeModel.scope_enabled("OFF"))
        self.assertTrue(ScopeModel.scope_enabled("MISSING"))
        self.assertFalse(ScopeModel.get_model("OFF").as_json()["enabled"])

    def test_default_scope_cannot_be_disabled(self):
        model = ScopeModel(name="DEFAULT")
        model.create()
        model.enabled = False
        with self.assertRaisesRegex(RuntimeError, "DEFAULT scope cannot be disabled"):
            model.update()
        self.assertTrue(ScopeModel.scope_enabled("DEFAULT"))

    def test_raises_on_invalid_scope_names(self):
        for name, message in [
            ("INVALID:SCOPE", r"Invalid scope name: INVALID:SCOPE"),
            ("GOOD\nBAD", r"Invalid scope name"),
            ("BAD__SCOPE", r"double underscore not allowed"),
            ("1SAT", r"Invalid scope name: 1SAT \(must start with a letter\)"),
            ("_SAT", r"must start with a letter"),
        ]:
            model = ScopeModel(name=name)
            with self.subTest(name=name), self.assertRaisesRegex(RuntimeError, message):
                model.create()
        ScopeModel(name="GOOD_SCOPE").create()
        self.assertIn("GOOD_SCOPE", ScopeModel.names())

    def test_still_updates_a_scope_created_before_names_had_to_start_with_a_letter(self):
        Store.hset("openc3_scopes", "1SAT", json.dumps({"name": "1SAT"}))
        model = ScopeModel.get_model("1SAT")
        model.text_log_cycle_time = 100
        model.update()
        self.assertEqual(ScopeModel.get_model("1SAT").text_log_cycle_time, 100)
