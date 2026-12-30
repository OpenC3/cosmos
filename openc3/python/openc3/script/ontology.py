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
from typing import Any

import openc3.script
from openc3.environment import OPENC3_SCOPE
from openc3.utilities import ontology_roles


def ontology_role(
    ontology_name: str,
    version: str | float | None = None,
    name: str | None = None,
    target: str | None = None,
    instance: str | None = None,
    scope: str = OPENC3_SCOPE,
) -> dict[str, Any]:
    """Declare a role, a name which stands for a target that implements an ontology.

    The script can then use the role like a target with the packets of the ontology::

        ontology_role("SWITCH")
        cmd("$SWITCH OFF")

    The first of these which names a target decides which one it is:

    1. The target given here
    2. The environment variable ROLE_<NAME>, such as ROLE_BUS="PS CH2"
    3. The target the script already uses for the role
    4. The user, who is asked even if there's only one choice. Without a user, because
       a timeline or reaction started the script, it's an error.

    Args:
        ontology_name: Ontology name.
        version: Version the target must be compatible with. None allows any version.
        name: Name of the role. The ontology's name if it isn't given.
        target: Target to use. Can include its instance: "PS CH2".
        instance: Instance of the target, if it implements the ontology more than once.
        scope: COSMOS scope.

    Returns:
        What the target implements, its entry from `get_ontology_instances`.

    Raises:
        RuntimeError: If the name isn't valid, the ontology isn't installed, the target
            doesn't implement it, or there's no user to choose one.
    """
    ontology_name = ontology_name.upper()
    name = (name or ontology_name).upper()
    if not ontology_roles.NAME_REGEX.fullmatch(name):
        raise RuntimeError(
            f"Invalid role name '{name}'. "
            "Must start with a letter and only contain letters, numbers, and single underscores"
        )
    if instance and not target:
        raise RuntimeError(f"instance '{instance}' needs the target it belongs to")

    needed = f"{ontology_name} {version}" if version is not None else ontology_name
    api = openc3.script.API_SERVER
    conforming = api.get_ontology_instances(ontology_name, None if version is None else str(version), scope=scope)
    if not conforming:
        if api.get_ontology(ontology_name, scope=scope):
            raise RuntimeError(f"No installed target implements {needed}")
        raise RuntimeError(f"Ontology {ontology_name} isn't installed")

    named = " ".join(part for part in (target, instance) if part)
    chosen, reason = _choose_ontology_instance(name, needed, conforming, named, scope)
    ontology_roles.set_role(name, ontology_name, chosen, scope)
    print(f"${name} is {next(iter(ontology_roles.choices([chosen])))}{reason}")
    return chosen


def _choose_ontology_instance(
    name: str, needed: str, conforming: list[dict[str, Any]], named: str, scope: str
) -> tuple[dict[str, Any], str]:
    """Return the entry of conforming to use, and why it was chosen."""
    if named.strip():
        return ontology_roles.find_instance(_normalize(named), conforming, needed), ""

    variable = f"ROLE_{name}"
    named = _normalize(os.environ.get(variable, ""))
    if named:
        return ontology_roles.find_instance(named, conforming, needed), f", from {variable}"

    role = ontology_roles.get_role(name)
    if role and role.scope == scope:
        used = ontology_roles.instance_id(role.instance)
        for each in conforming:
            if ontology_roles.instance_id(each) == used:
                return each, " as before"

    return _ask_for_ontology_instance(name, conforming, variable), ", chosen by the user"


def _ask_for_ontology_instance(name: str, conforming: list[dict[str, Any]], variable: str) -> dict[str, Any]:
    if not ontology_roles.can_ask():
        ids = ", ".join(ontology_roles.instance_id(each) for each in conforming)
        raise RuntimeError(
            f"No target is chosen for ${name} and there's no user to ask. "
            f"Set the environment variable {variable} to one of: {ids}"
        )

    choices = ontology_roles.choices(conforming)
    question = f"Which {conforming[0]['ontology']} should ${name} be?"
    while True:
        # Looked up here because Script Runner replaces it.
        # The command line version returns whatever the user types.
        answer = _normalize(str(openc3.script.combo_box(question, *choices)))
        for text, each in choices.items():
            if answer in (_normalize(text), ontology_roles.instance_id(each)):
                return each


def _normalize(named: str) -> str:
    return " ".join(named.upper().split())
