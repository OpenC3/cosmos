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
import unittest
from unittest.mock import patch

from openc3.io.json_api import JsonApi
from openc3.utilities.kubernetes_name import service_name


def generate_url(**kwargs):
    # Build the URL without connecting
    return JsonApi.__new__(JsonApi)._generate_url(**kwargs)


@patch.dict(os.environ, {"KUBERNETES_SERVICE_HOST": "10.0.0.1"})
class TestJsonApiUrlOnKubernetes(unittest.TestCase):
    def setUp(self):
        os.environ.pop("OPENC3_OPERATOR_HOSTNAME", None)

    def test_connects_to_the_service_of_a_scope_microservice(self):
        url = generate_url(microservice_name="API", prefix="api", port=7777, scope="DEFAULT")
        self.assertEqual(url, "http://default-user-api-service:7777/api")

    def test_connects_to_the_service_a_name_kubernetes_refuses_is_created_with(self):
        url = generate_url(microservice_name="API", prefix="/api", port=7777, scope="1SAT")
        self.assertEqual(url, "http://sat-user-api-fb3d73f7-service:7777/api")
        url = generate_url(microservice_name="My Api", prefix="/api", port=7777, scope="DEFAULT")
        self.assertEqual(url, f"http://{service_name('DEFAULT__USER__My Api')}:7777/api")

    def test_treats_a_hostname_as_the_microservice_name(self):
        url = generate_url(microservice_name="API", prefix="/api", port=7777, hostname="1SAT__USER__API")
        self.assertEqual(url, "http://sat-user-api-fb3d73f7-service:7777/api")


@patch.dict(os.environ, {})
class TestJsonApiUrlOutsideKubernetes(unittest.TestCase):
    def setUp(self):
        os.environ.pop("KUBERNETES_SERVICE_HOST", None)
        os.environ.pop("OPENC3_OPERATOR_HOSTNAME", None)

    def test_connects_to_the_operator(self):
        url = generate_url(microservice_name="API", prefix="/api", port=7777, scope="1SAT")
        self.assertEqual(url, "http://openc3-operator:7777/api")
        os.environ["OPENC3_OPERATOR_HOSTNAME"] = "openc3-operator-1"
        url = generate_url(microservice_name="API", prefix="/api", port=7777, scope="1SAT")
        self.assertEqual(url, "http://openc3-operator-1:7777/api")
