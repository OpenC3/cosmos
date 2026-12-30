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

from typing import Any

from openc3.api import WHITELIST
from openc3.environment import OPENC3_SCOPE
from openc3.models.ontology_model import OntologyModel
from openc3.models.target_model import TargetModel
from openc3.utilities.authorization import authorize


WHITELIST.extend(
    [
        "get_ontologies",
        "get_ontology",
        "get_ontology_instances",
        "target_implements",
    ]
)


def get_ontologies(scope: str = OPENC3_SCOPE) -> dict[str, dict[str, dict[str, Any]]]:
    """Return the definitions of all installed ontologies.

    Args:
        scope: COSMOS scope.

    Returns:
        Ontology definitions keyed by name and version, from the oldest version to the newest.
    """
    authorize(permission="system", scope=scope)
    return OntologyModel.definitions(scope=scope)


def get_ontology(ontology_name: str, version: str | None = None, scope: str = OPENC3_SCOPE) -> dict[str, Any] | None:
    """Return the definition of an installed ontology.

    Args:
        ontology_name: Name of the ontology.
        version: Version the definition must be compatible with. None allows any version.
        scope: COSMOS scope.

    Returns:
        The newest definition, or None if there is none.
    """
    authorize(permission="system", scope=scope)
    ontology = OntologyModel.get(name=ontology_name.upper(), scope=scope)
    if ontology is None:
        return None
    definition = OntologyModel.newest(ontology["versions"], None if version is None else str(version))
    if definition is None:
        return None
    return {"name": ontology["name"], "plugin": ontology["plugin"], **definition}


def get_ontology_instances(
    ontology_name: str | None = None, version: str | None = None, scope: str = OPENC3_SCOPE
) -> list[dict[str, Any]]:
    """Return the ontologies targets implement.

    Args:
        ontology_name: Only return this ontology. None returns all of them.
        version: Only return the ones which meet this version.
        scope: COSMOS scope.

    Returns:
        The target_name, ontology, versions, instance, label, commands, and telemetry of
        each. versions has every installed version the target meets, from the oldest to
        the newest. A target which implements an ontology more than once has one for each
        instance. instance and label are None if it doesn't name them. commands is keyed
        by ontology command name and gives its packet_name in the target and the
        parameters the target supports, each with its minimum and maximum (None without a
        range). telemetry is keyed by ontology packet name and gives its packet_name in
        the target and its items, each with the [packet name, item name] of the native
        items it's read from.
    """
    authorize(permission="system", scope=scope)
    return TargetModel.ontology_instances(
        ontology_name=None if ontology_name is None else ontology_name.upper(),
        version=None if version is None else str(version),
        scope=scope,
    )


def target_implements(
    target_name: str, ontology_name: str, version: str | None = None, scope: str = OPENC3_SCOPE
) -> bool:
    """Return whether a target implements an ontology.

    Args:
        target_name: Name of the target.
        ontology_name: Name of the ontology.
        version: Version the target must meet. None allows any version.
        scope: COSMOS scope.

    Returns:
        Whether the target implements the ontology.

    Raises:
        RuntimeError: If the target doesn't exist.
    """
    target_name = target_name.upper()
    authorize(permission="system", target_name=target_name, scope=scope)
    target = TargetModel.get(name=target_name, scope=scope)
    if target is None:
        raise RuntimeError(f"Target '{target_name}' does not exist")
    return any(
        TargetModel.implements(instance, ontology_name.upper(), None if version is None else str(version))
        for instance in target.get("ontologies") or []
    )
