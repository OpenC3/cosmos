# Copyright 2026 OpenC3, Inc.
# All Rights Reserved.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
# See LICENSE.md for more details.

# This file may also be used under the terms of a commercial license
# if purchased from OpenC3, Inc.

import re
import unittest

from openc3.utilities.kubernetes_name import kubernetes_name, service_name


# Microservice name, Kubernetes name, service name. Ruby's kubernetes_name_spec.rb
# checks the same values, so the names a Python JsonApi connects to match the
# ones the services are created with.
NAMES = [
    ("DEFAULT__INTERFACE__INST_INT", "default-interface-inst-int", "default-interface-inst-int-service"),
    (
        "DEFAULT__TIMELINE__Test Recur",
        "default-timeline-test-recur-bb2dae30",
        "default-timeline-test-recur-bb2dae30-service",
    ),
    # A scope created before scopes had to start with a letter
    ("1SAT__USER__API", "sat-user-api-b6a23938", "sat-user-api-b6a23938-service"),
    ("DEFAULT__USER__" + "A" * 48, "default-user-" + "a" * 48, "default-user-" + "a" * 33 + "-6355bb1e-service"),
    (
        "DEFAULT__USER__" + "A" * 60,
        "default-user-" + "a" * 33 + "-a2454b2b",
        "default-user-" + "a" * 33 + "-a2454b2b-service",
    ),
    ("DEFAULT__TIMELINE__-Edge-", "default-timeline-edge-0ee7f077", "default-timeline-edge-0ee7f077-service"),
    ("DEFAULT__TIMELINE__Réseau", "default-timeline-r-seau-8e6b98a7", "default-timeline-r-seau-8e6b98a7-service"),
]


class TestKubernetesName(unittest.TestCase):
    def test_names_microservices_the_same_way_in_ruby_and_python(self):
        for microservice_name, expected_name, expected_service in NAMES:
            with self.subTest(microservice_name=microservice_name):
                self.assertEqual(kubernetes_name(microservice_name), expected_name)
                self.assertEqual(service_name(microservice_name), expected_service)

    def test_only_makes_names_kubernetes_accepts(self):
        for microservice_name in ["DEFAULT__TIMELINE__a.b/c:d", "9__USER__9", "_" * 70, "DEFAULT__USER__É"]:
            with self.subTest(microservice_name=microservice_name):
                name = kubernetes_name(microservice_name)
                self.assertRegex(name, r"\A[a-z]([-a-z0-9]*[a-z0-9])?\Z")
                self.assertLessEqual(len(name), 63)
                service = service_name(microservice_name)
                self.assertRegex(service, r"\A[a-z]([-a-z0-9]*[a-z0-9])?\Z")
                self.assertLessEqual(len(service), 63)

    def test_keeps_names_that_only_differ_in_refused_characters_distinct(self):
        names = {kubernetes_name(f"DEFAULT__TIMELINE__{n}") for n in ["Test Recur", "Test.Recur", "Test_Recur"]}
        self.assertEqual(len(names), 3)
        services = {service_name(n) for n in ["1SAT__USER__API", "SAT__USER__API"]}
        self.assertEqual(len(services), 2)

    def test_lowercases_only_ascii_letters_like_ruby(self):
        # The Kelvin sign lowercases to an ASCII "k" in Unicode, which would make
        # this name valid and unhashed here but not in Ruby
        self.assertNotEqual(kubernetes_name("DEFAULT__USER__K"), "default-user-k")
        self.assertTrue(re.fullmatch(r"default-user-[0-9a-f]{8}", kubernetes_name("DEFAULT__USER__K")))
