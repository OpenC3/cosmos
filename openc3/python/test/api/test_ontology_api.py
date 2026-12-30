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

import json
import unittest

from openc3.api.ontology_api import get_ontologies, get_ontology, get_ontology_instances, target_implements
from openc3.models.ontology_model import OntologyModel
from openc3.models.target_model import TargetModel
from openc3.utilities.store import Store
from test.test_helper import mock_redis


class TestOntologyApi(unittest.TestCase):
    def setUp(self):
        mock_redis(self)
        telemetry = {"STATUS": {"packet_name": "STATUS", "items": [{"name": "LEVEL"}]}}
        commands = {"RESET": {"packet_name": "RESET", "items": []}}
        versions = {
            version: {"version": version, "commands": commands, "telemetry": telemetry}
            for version in ("1.0", "1.2", "2.0")
        }
        OntologyModel(name="BATTERY", versions=versions, plugin="PLUGIN", scope="DEFAULT").create()
        OntologyModel(name="GAMEPAD", versions={"2.1": {"version": "2.1"}}, scope="DEFAULT").create()

    def test_gets_every_version_by_name(self):
        ontologies = get_ontologies(scope="DEFAULT")
        self.assertEqual(sorted(ontologies), ["BATTERY", "GAMEPAD"])
        self.assertEqual(list(ontologies["BATTERY"]), ["1.0", "1.2", "2.0"])
        self.assertEqual(ontologies["BATTERY"]["1.2"]["version"], "1.2")
        self.assertEqual(get_ontologies(scope="OTHER"), {})

    def test_gets_an_ontology_whatever_the_case(self):
        ontology = get_ontology("battery", scope="DEFAULT")
        assert ontology is not None
        self.assertEqual(ontology["name"], "BATTERY")
        self.assertEqual(ontology["plugin"], "PLUGIN")
        self.assertEqual(ontology["telemetry"]["STATUS"]["items"], [{"name": "LEVEL"}])
        self.assertEqual(ontology["commands"], {"RESET": {"packet_name": "RESET", "items": []}})

    def test_gets_the_newest_version_or_the_newest_which_is_compatible(self):
        for requested, version in [(None, "2.0"), ("1", "1.2"), ("1.0", "1.2"), ("1.2", "1.2"), ("2", "2.0")]:
            ontology = get_ontology("BATTERY", requested, scope="DEFAULT")
            assert ontology is not None
            self.assertEqual(ontology["version"], version)
        self.assertIsNone(get_ontology("BATTERY", "1.3", scope="DEFAULT"))

    def test_returns_none_if_the_ontology_isnt_installed(self):
        self.assertIsNone(get_ontology("NOPE", scope="DEFAULT"))
        self.assertIsNone(get_ontology("BATTERY", scope="OTHER"))

    def test_lists_ontology_names(self):
        self.assertEqual(OntologyModel.names(scope="DEFAULT"), ["BATTERY", "GAMEPAD"])

    def test_compares_versions(self):
        for version, requested in [
            ("1.2", "1"),
            ("1.2", "1.1.9"),
            ("1.0", "1.0.0"),
            ("1.10", "1.9"),
            ("0.2.1", "0.2"),
            ("0.0", "0"),
        ]:
            self.assertTrue(OntologyModel.version_compatible(version, requested), f"{version} {requested}")
        for version, requested in [
            ("1.2", "1.3"),
            ("1.2", "2"),
            ("2.0", "1"),
            ("1.2.0", "1.2.1"),
            ("0.3", "0.2"),
            ("0.1", "0"),
        ]:
            self.assertFalse(OntologyModel.version_compatible(version, requested), f"{version} {requested}")


class TestTargetOntologies(unittest.TestCase):
    def setUp(self):
        mock_redis(self)
        self.battery = {
            "ontology": "BATTERY",
            "versions": ["1.2"],
            "instance": None,
            "label": None,
            "telemetry": {"STATUS": {"packet_name": "BATTERY_STATUS", "items": {"LEVEL": [["HK", "BATT"]]}}},
        }
        gamepad = {"ontology": "GAMEPAD", "versions": ["1.3", "2.1"], "instance": None, "label": None, "telemetry": {}}
        # Ruby stores these when it installs a target
        for name, ontologies in {"ROVER": [self.battery, gamepad], "CAR": [self.battery], "INST": []}.items():
            Store.hset("DEFAULT__openc3_targets", name, json.dumps({"name": name, "ontologies": ontologies}))
        # Installed before targets had ontologies
        Store.hset("DEFAULT__openc3_targets", "OLD", json.dumps({"name": "OLD"}))

    def test_gets_their_packets_and_native_items(self):
        instances = get_ontology_instances(scope="DEFAULT")
        self.assertEqual(
            [(instance["target_name"], instance["ontology"]) for instance in instances],
            [("CAR", "BATTERY"), ("ROVER", "BATTERY"), ("ROVER", "GAMEPAD")],
        )
        self.assertEqual(instances[0], {"target_name": "CAR", **self.battery})

    def test_filters_them_by_name_and_version(self):
        self.assertEqual(len(get_ontology_instances("battery", scope="DEFAULT")), 2)
        self.assertEqual(len(get_ontology_instances("BATTERY", "1.1", scope="DEFAULT")), 2)
        self.assertEqual(get_ontology_instances("BATTERY", "2", scope="DEFAULT"), [])
        self.assertEqual(get_ontology_instances(scope="OTHER"), [])

    def test_accepts_any_version_a_target_meets(self):
        for version in ("1", "1.3", "2", "2.1"):
            self.assertEqual(len(get_ontology_instances("GAMEPAD", version, scope="DEFAULT")), 1, version)
        for version in ("1.4", "2.2", "3"):
            self.assertFalse(target_implements("ROVER", "GAMEPAD", version, scope="DEFAULT"), version)

    def test_gets_each_instance_in_the_order_the_target_lists_them(self):
        channels = [
            {**self.battery, "instance": instance, "label": label}
            for instance, label in (("CH2", "Channel 2"), ("CH1", None))
        ]
        Store.hset("DEFAULT__openc3_targets", "BANK", json.dumps({"name": "BANK", "ontologies": channels}))
        instances = get_ontology_instances("BATTERY", "1", scope="DEFAULT")
        self.assertEqual(
            [(instance["target_name"], instance["instance"], instance["label"]) for instance in instances],
            [("BANK", "CH2", "Channel 2"), ("BANK", "CH1", None), ("CAR", None, None), ("ROVER", None, None)],
        )
        self.assertTrue(target_implements("BANK", "BATTERY", scope="DEFAULT"))

    def test_checks_one_target(self):
        self.assertTrue(target_implements("rover", "gamepad", scope="DEFAULT"))
        self.assertFalse(target_implements("CAR", "GAMEPAD", scope="DEFAULT"))
        self.assertTrue(target_implements("CAR", "BATTERY", "1.2", scope="DEFAULT"))
        self.assertFalse(target_implements("CAR", "BATTERY", "1.3", scope="DEFAULT"))
        self.assertFalse(target_implements("OLD", "BATTERY", scope="DEFAULT"))
        with self.assertRaisesRegex(RuntimeError, "Target 'NOPE' does not exist"):
            target_implements("NOPE", "BATTERY", scope="DEFAULT")

    def test_can_create_the_model_of_a_stored_target(self):
        model = TargetModel.get_model(name="CAR", scope="DEFAULT")
        assert isinstance(model, TargetModel)
        self.assertEqual(model.ontologies, [self.battery])
