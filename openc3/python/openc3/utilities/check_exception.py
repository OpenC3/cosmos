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

# openc3.api and openc3.script both use this module. It must not import either
# one: if openc3.api imports openc3.script, openc3.script generates its methods
# from a partial WHITELIST and most of them are missing.

import inspect
import traceback
from types import ModuleType
from typing import Any

from openc3.environment import OPENC3_SCOPE


class CheckError(Exception):
    """Raised when a telemetry check such as `check` or `wait_check` fails."""

    pass


def _check_exception(namespace: ModuleType, method_kind: str, method_name: str, *args: Any, **kwargs: Any) -> None:
    """Call namespace.method_name and raise CheckError unless it raises.

    Shared by the openc3.script and openc3.api versions of check_exception.

    Args:
        namespace: Module to look the method up in.
        method_kind: Describes the namespace in the error for an unknown method.
        method_name: Name of the method to call.
        *args: Positional arguments passed to the method.
        **kwargs: Keyword arguments passed to the method. scope defaults to
            OPENC3_SCOPE if not given and the method accepts it.

    Raises:
        CheckError: If the method does not exist, the arguments don't match
            its signature, or it does not raise an exception.
    """
    method = getattr(namespace, method_name, None)
    if not callable(method):
        raise CheckError(f"check_exception: {method_name} is not {method_kind}")
    orig_kwargs = kwargs.copy()
    try:
        signature = inspect.signature(method)
    except (TypeError, ValueError):
        signature = None  # Can't inspect it so pass scope as always
    if "scope" not in kwargs and (signature is None or _accepts_keyword(signature, "scope")):
        kwargs["scope"] = OPENC3_SCOPE
    # A call with the wrong arguments raises TypeError, which must not count as the expected exception
    if signature is not None:
        try:
            signature.bind(*args, **kwargs)
        except TypeError as error:
            raise CheckError(f"check_exception: invalid arguments for {method_name}: {error}") from error
    try:
        method(*args, **kwargs)
    except Exception:
        print(f"CHECK: {method_name} raised {traceback.format_exc()}")
    else:
        call = f"{method_name}({', '.join(str(arg) for arg in args)}"
        if orig_kwargs:
            call += f", {orig_kwargs}"
        call += ")"
        raise CheckError(f"{call} should have raised an exception but did not.")


def _accepts_keyword(signature: inspect.Signature, name: str) -> bool:
    """Return whether a callable with this signature accepts a keyword argument.

    Args:
        signature: Signature of the callable.
        name: Name of the keyword argument.

    Returns:
        True if the callable has a matching parameter or takes **kwargs.
    """
    return any(
        (param.name == name and param.kind != inspect.Parameter.POSITIONAL_ONLY)
        or param.kind == inspect.Parameter.VAR_KEYWORD
        for param in signature.parameters.values()
    )
