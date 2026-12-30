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

import unittest

from openc3.api.ontology_api import get_ontologies, get_ontology
from openc3.models.ontology_model import OntologyModel
from test.test_helper import mock_redis


class TestOntologyApi(unittest.TestCase):
    def setUp(self):
        mock_redis(self)
        telemetry = {"STATUS": {"packet_name": "STATUS", "items": [{"name": "LEVEL"}]}}
        commands = {"RESET": {"packet_name": "RESET", "items": []}}
        OntologyModel(
            name="BATTERY", version="1.0", commands=commands, telemetry=telemetry, plugin="PLUGIN", scope="DEFAULT"
        ).create()
        OntologyModel(name="GAMEPAD", version="2.1", scope="DEFAULT").create()

    def test_gets_all_ontologies_by_name(self):
        ontologies = get_ontologies(scope="DEFAULT")
        self.assertEqual(sorted(ontologies), ["BATTERY", "GAMEPAD"])
        self.assertEqual(ontologies["GAMEPAD"]["version"], "2.1")
        self.assertEqual(get_ontologies(scope="OTHER"), {})

    def test_gets_an_ontology_whatever_the_case(self):
        ontology = get_ontology("battery", scope="DEFAULT")
        assert ontology is not None
        self.assertEqual(ontology["name"], "BATTERY")
        self.assertEqual(ontology["plugin"], "PLUGIN")
        self.assertEqual(ontology["telemetry"]["STATUS"]["items"], [{"name": "LEVEL"}])
        self.assertEqual(ontology["commands"], {"RESET": {"packet_name": "RESET", "items": []}})

    def test_returns_none_if_the_ontology_isnt_installed(self):
        self.assertIsNone(get_ontology("NOPE", scope="DEFAULT"))
        self.assertIsNone(get_ontology("BATTERY", scope="OTHER"))

    def test_lists_ontology_names(self):
        self.assertEqual(OntologyModel.names(scope="DEFAULT"), ["BATTERY", "GAMEPAD"])
