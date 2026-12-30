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

from openc3.environment import OPENC3_SCOPE
from openc3.models.model import Model


class OntologyModel(Model):
    """An ontology installed by a plugin. Plugins are only installed by Ruby, which parses the definition."""

    PRIMARY_KEY = "openc3_ontologies"

    # NOTE: The following three class methods are used by the ModelController
    # and are reimplemented to enable various Model class methods to work
    @classmethod
    def get(cls, name: str, scope: str = OPENC3_SCOPE) -> dict[str, Any] | None:  # ty: ignore[incompatible-method-override]
        """Return the definition of an ontology.

        Args:
            name: Ontology name.
            scope: COSMOS scope.

        Returns:
            The ontology with its definitions, or None if it isn't installed.
        """
        return super().get(f"{scope}__{cls.PRIMARY_KEY}", name=name)

    @classmethod
    def names(cls, scope: str = OPENC3_SCOPE) -> list[str]:  # ty: ignore[lost-keyword-for-regular-parameter]
        """Return the names of all installed ontologies.

        Args:
            scope: COSMOS scope.

        Returns:
            Sorted ontology names.
        """
        return super().names(f"{scope}__{cls.PRIMARY_KEY}")

    @classmethod
    def all(cls, scope: str = OPENC3_SCOPE) -> dict[str, dict[str, Any]]:  # ty: ignore[lost-keyword-for-regular-parameter]
        """Return all installed ontologies.

        Args:
            scope: COSMOS scope.

        Returns:
            Ontologies with their definitions, keyed by name.
        """
        return super().all(f"{scope}__{cls.PRIMARY_KEY}")

    @classmethod
    def definitions(cls, scope: str = OPENC3_SCOPE) -> dict[str, dict[str, dict[str, Any]]]:
        """Return the definitions of all installed ontologies.

        Args:
            scope: COSMOS scope.

        Returns:
            Definitions keyed by name and version, from the oldest version to the newest.
        """
        return {name: ontology["versions"] for name, ontology in cls.all(scope=scope).items()}

    @classmethod
    def newest(cls, versions: dict[str, dict[str, Any]], requested_version: str | None = None) -> dict[str, Any] | None:
        """Return the newest definition which works with a version.

        Args:
            versions: Definitions by version, from the oldest to the newest.
            requested_version: Version it has to work with. None allows any version.

        Returns:
            The definition, or None if there is none.
        """
        for version, definition in reversed(versions.items()):
            if requested_version is None or cls.version_compatible(version, requested_version):
                return definition
        return None

    @staticmethod
    def version_compatible(version: str, requested_version: str) -> bool:
        """Return whether something written for one version of an ontology works with another.

        Minor versions only add to an ontology, except before 1.0 when any version
        can change it.

        Args:
            version: Version of the definition, e.g. 1.2.
            requested_version: Version it has to work with, e.g. 1 or 1.2.

        Returns:
            Whether the versions are compatible.
        """
        # Missing parts are 0 so 1 and 1.0.0 are the same
        parts = ([int(part) for part in version.split(".")] + [0, 0])[:3]
        requested_parts = ([int(part) for part in requested_version.split(".")] + [0, 0])[:3]
        if parts[0] != requested_parts[0] or (parts[0] == 0 and parts[1] != requested_parts[1]):
            return False
        return parts >= requested_parts

    def __init__(
        self,
        name: str,
        versions: dict[str, dict[str, Any]] | None = None,
        updated_at: int | None = None,
        plugin: str | None = None,
        scope: str = OPENC3_SCOPE,
    ) -> None:
        """Create an ontology model.

        Args:
            name: Ontology name.
            versions: Definitions by version, from the oldest to the newest.
            updated_at: Time of the last update in nanoseconds since the epoch.
            plugin: Name of the plugin which installed the ontology.
            scope: COSMOS scope.
        """
        super().__init__(
            f"{scope}__{self.PRIMARY_KEY}",
            name=name,
            updated_at=updated_at,
            plugin=plugin,
            scope=scope,
        )
        self.versions = versions or {}

    def as_json(self) -> dict[str, Any]:
        """Return the model as it is stored.

        Returns:
            The ontology with its definitions.
        """
        return {
            "name": self.name,
            "versions": self.versions,
            "updated_at": self.updated_at,
            "plugin": self.plugin,
        }
