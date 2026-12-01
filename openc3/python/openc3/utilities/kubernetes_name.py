# Copyright 2026 OpenC3, Inc.
# All Rights Reserved.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
# See LICENSE.md for more details.

# This file may also be used under the terms of a commercial license
# if purchased from OpenC3, Inc.

"""Names of the Kubernetes objects a microservice runs as.

Whatever creates a microservice's deployment and service, and whatever connects
to that service (JsonApi), must use these so the names agree. The Ruby
OpenC3::KubernetesName must produce exactly the same names.
"""

import hashlib
import re


# Deployment and container names and label values must be DNS-1123 labels:
# lowercase alphanumerics and '-', starting and ending with an alphanumeric
DNS_LABEL_REGEX = re.compile(r"[a-z0-9]([-a-z0-9]*[a-z0-9])?")
# Service names must be DNS-1035 labels, which also must start with a letter
SERVICE_NAME_REGEX = re.compile(r"[a-z]([-a-z0-9]*[a-z0-9])?")
MAX_LENGTH = 63
SERVICE_SUFFIX = "-service"

_ASCII_LOWERCASE = str.maketrans("ABCDEFGHIJKLMNOPQRSTUVWXYZ", "abcdefghijklmnopqrstuvwxyz")


def kubernetes_name(microservice_name: str) -> str:
    """Return the name of a microservice's deployment, container and app label.

    A name Kubernetes accepts keeps the mapping it has always had, since existing
    deployments depend on it. Any other name (e.g. a timeline named "Test Recur")
    gets a valid hashed name. Only ASCII letters are lowercased so the result is
    the same in Ruby and Python.

    Args:
        microservice_name: The microservice name, e.g. DEFAULT__USER__API.

    Returns:
        The Kubernetes name, e.g. default-user-api.
    """
    name = microservice_name.translate(_ASCII_LOWERCASE).replace("__", "-").replace("_", "-")
    if len(name) <= MAX_LENGTH and DNS_LABEL_REGEX.fullmatch(name):
        return name
    return _hashed_name(name, microservice_name)


def service_name(microservice_name: str) -> str:
    """Return the name of the service exposing a microservice's ports.

    A name Kubernetes accepts keeps the "<kubernetes_name>-service" it has always
    had. Otherwise, e.g. a scope starting with a digit or a kubernetes_name too
    long for the suffix, it gets a valid hashed name.

    Args:
        microservice_name: The microservice name, e.g. DEFAULT__USER__API.

    Returns:
        The service name, e.g. default-user-api-service.
    """
    kube_name = kubernetes_name(microservice_name)
    name = f"{kube_name}{SERVICE_SUFFIX}"
    if len(name) <= MAX_LENGTH and SERVICE_NAME_REGEX.fullmatch(name):
        return name
    return f"{_hashed_name(kube_name, kube_name)}{SERVICE_SUFFIX}"


def _hashed_name(name: str, source: str) -> str:
    """Return a valid name, short enough to take SERVICE_SUFFIX, made from name.

    The characters Kubernetes refuses are replaced. The name starts with a letter
    so it is valid for every kind of object, and ends with a hash of source so
    names that differed only in refused or truncated characters stay distinct.

    Args:
        name: The name to clean up.
        source: The name to hash.

    Returns:
        The hashed name.
    """
    digest = hashlib.sha256(source.encode("utf-8")).hexdigest()[:8]
    max_base_length = MAX_LENGTH - len(SERVICE_SUFFIX) - len(digest) - 1
    base = re.sub(r"[^a-z0-9]+", "-", name)
    base = re.sub(r"\A[^a-z]+", "", base)[:max_base_length]
    base = re.sub(r"-+\Z", "", base)
    if not base:
        base = "microservice"
    return f"{base}-{digest}"
