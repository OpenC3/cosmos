# Copyright 2026 OpenC3, Inc.
# All Rights Reserved.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
# See LICENSE.md for more details.

# This file may also be used under the terms of a commercial license
# if purchased from OpenC3, Inc.

import pytest

from openc3.io.json_api import JsonApi
from openc3.utilities.kubernetes_name import service_name


def generate_url(**kwargs):
    # Build the URL without connecting
    return JsonApi.__new__(JsonApi)._generate_url(**kwargs)


@pytest.fixture
def on_kubernetes(monkeypatch):
    monkeypatch.setenv("KUBERNETES_SERVICE_HOST", "10.0.0.1")
    monkeypatch.delenv("OPENC3_OPERATOR_HOSTNAME", raising=False)


@pytest.fixture
def outside_kubernetes(monkeypatch):
    monkeypatch.delenv("KUBERNETES_SERVICE_HOST", raising=False)
    monkeypatch.delenv("OPENC3_OPERATOR_HOSTNAME", raising=False)


@pytest.mark.usefixtures("on_kubernetes")
class TestJsonApiUrlOnKubernetes:
    def test_connects_to_the_service_of_a_scope_microservice(self):
        url = generate_url(microservice_name="API", prefix="api", port=7777, scope="DEFAULT")
        assert url == "http://default-user-api-service:7777/api"

    def test_connects_to_the_service_a_name_kubernetes_refuses_is_created_with(self):
        # Too long for the service suffix
        url = generate_url(microservice_name="A" * 48, prefix="/api", port=7777, scope="DEFAULT")
        assert url == f"http://default-user-{'a' * 33}-6355bb1e-service:7777/api"
        url = generate_url(microservice_name="My Api", prefix="/api", port=7777, scope="DEFAULT")
        assert url == f"http://{service_name('DEFAULT__USER__MY API')}:7777/api"

    def test_connects_to_the_service_of_the_uppercase_name_the_microservice_is_stored_with(self):
        # MicroserviceModel.handle_config uppercases the name, and the hash in a
        # hashed name depends on case
        url = generate_url(microservice_name="a" * 48, prefix="/api", port=7777, scope="default")
        assert url == f"http://default-user-{'a' * 33}-6355bb1e-service:7777/api"
        url = generate_url(microservice_name="my.api", prefix="/api", port=7777, scope="DEFAULT")
        assert url == f"http://{service_name('DEFAULT__USER__MY.API')}:7777/api"

    def test_treats_a_hostname_as_the_microservice_name(self):
        url = generate_url(microservice_name="API", prefix="/api", port=7777, hostname="DEFAULT__USER__" + "A" * 48)
        assert url == f"http://default-user-{'a' * 33}-6355bb1e-service:7777/api"


@pytest.mark.usefixtures("outside_kubernetes")
class TestJsonApiUrlOutsideKubernetes:
    def test_connects_to_the_operator(self, monkeypatch):
        url = generate_url(microservice_name="API", prefix="/api", port=7777, scope="DEFAULT")
        assert url == "http://openc3-operator:7777/api"
        monkeypatch.setenv("OPENC3_OPERATOR_HOSTNAME", "openc3-operator-1")
        url = generate_url(microservice_name="API", prefix="/api", port=7777, scope="DEFAULT")
        assert url == "http://openc3-operator-1:7777/api"
