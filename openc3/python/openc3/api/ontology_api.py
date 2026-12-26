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
from openc3.utilities.authorization import authorize


WHITELIST.extend(
    [
        "get_ontologies",
        "get_ontology",
    ]
)


def get_ontologies(scope: str = OPENC3_SCOPE) -> dict[str, dict[str, Any]]:
    """Return the definitions of all installed ontologies.

    Args:
        scope: COSMOS scope.

    Returns:
        Ontology definitions keyed by name.
    """
    authorize(permission="system", scope=scope)
    return OntologyModel.all(scope=scope)


def get_ontology(ontology_name: str, scope: str = OPENC3_SCOPE) -> dict[str, Any] | None:
    """Return the definition of an installed ontology.

    Args:
        ontology_name: Name of the ontology.
        scope: COSMOS scope.

    Returns:
        The ontology definition, or None if it isn't installed.
    """
    authorize(permission="system", scope=scope)
    return OntologyModel.get(name=ontology_name.upper(), scope=scope)
