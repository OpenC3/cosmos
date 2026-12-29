# Copyright 2026 OpenC3, Inc.
# All Rights Reserved.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
# See LICENSE.md for more details.

# This file may also be used under the terms of a commercial license
# if purchased from OpenC3, Inc.

import inspect
import time
import traceback
import warnings
from collections.abc import Callable, Iterator, Mapping
from contextlib import contextmanager
from types import ModuleType
from typing import Any

import openc3.script
from openc3.api.api_types import ValueType
from openc3.environment import OPENC3_SCOPE
from openc3.utilities import ontology_roles
from openc3.utilities.extract import (
    compare_values,
    extract_comparison,
    extract_fields_from_check_text,
    extract_fields_from_tlm_text,
)

from .exceptions import CheckError


DEFAULT_TLM_POLLING_RATE = 0.25

# NOTE: The formatting applied throughout uses :.Xf meaning X decimal points
# This allows extremely small wait times to simply be displayed 0.000.
# Without the 'f' :.X means display X significant figures


def check(*args: Any, type: ValueType = "CONVERTED", scope: str = OPENC3_SCOPE) -> None:
    """Check the value of a telemetry item against a condition.

    Always prints the value of the telemetry item. Accepts two calling styles::

        check("TGT PKT ITEM > 1")
        check("TGT", "PKT", "ITEM", "> 1")

    The comparison is optional, in which case the value is only printed. In
    disconnect mode a failed check is printed instead of raised.

    Args:
        *args: A single "TGT PKT ITEM comparison" string, or the target, packet
            and item names followed by an optional comparison string.
        type: Value type to check: RAW, CONVERTED (default) or FORMATTED.
        scope: COSMOS scope.
    """
    return _check(*args, type=type, scope=scope)


def check_raw(*args: Any, scope: str = OPENC3_SCOPE) -> None:
    """Check the RAW value of a telemetry item against a condition. See `check` for the calling styles.

    Args:
        *args: A single "TGT PKT ITEM comparison" string, or the target, packet
            and item names followed by an optional comparison string.
        scope: COSMOS scope.
    """
    return _check(*args, type="RAW", scope=scope)


def check_formatted(*args: Any, scope: str = OPENC3_SCOPE) -> None:
    """Check the FORMATTED value of a telemetry item against a condition. See `check` for the calling styles.

    Args:
        *args: A single "TGT PKT ITEM comparison" string, or the target, packet
            and item names followed by an optional comparison string.
        scope: COSMOS scope.
    """
    return _check(*args, type="FORMATTED", scope=scope)


# DEPRECATED
def check_with_units(*args: Any, scope: str = OPENC3_SCOPE) -> None:
    """Check the FORMATTED value of a telemetry item against a condition.

    .. deprecated:: 7.0.0
       WITH_UNITS was removed, use `check_formatted` instead.

    Args:
        *args: A single "TGT PKT ITEM comparison" string, or the target, packet
            and item names followed by an optional comparison string.
        scope (str): COSMOS scope.
    """
    warnings.warn("check_with_units is deprecated, use check_formatted", FutureWarning, stacklevel=2)
    return _check(*args, type="FORMATTED", scope=scope)


def check_exception(method_name: str, *args: Any, **kwargs: Any) -> None:
    """Call a scripting method by name and expect it to raise an exception.

    The raised exception is printed. For example::

        check_exception("cmd", "INST ABORT with BAD_PARAM 1")

    Args:
        method_name: Name of the openc3.script method to call.
        *args: Positional arguments passed to the method.
        **kwargs: Keyword arguments passed to the method. scope defaults to
            OPENC3_SCOPE if not given and the method accepts it.

    Raises:
        CheckError: If the method does not exist, the arguments don't match
            its signature, or it does not raise an exception.
    """
    # Resolve from the whole scripting API, not just this module
    _check_exception(openc3.script, "a scripting method", method_name, *args, **kwargs)


def _check_exception(namespace: ModuleType, method_kind: str, method_name: str, *args: Any, **kwargs: Any) -> None:
    """Call namespace.method_name and raise CheckError unless it raises.

    Shared by the openc3.script and openc3.api versions of check_exception.
    method_kind describes the namespace in the error for an unknown method.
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
    """Return whether a callable with this signature accepts the keyword argument name."""
    return any(
        (param.name == name and param.kind != inspect.Parameter.POSITIONAL_ONLY)
        or param.kind == inspect.Parameter.VAR_KEYWORD
        for param in signature.parameters.values()
    )


def check_tolerance(*args: Any, type: ValueType = "CONVERTED", scope: str = OPENC3_SCOPE) -> None:
    """Check the value of a telemetry item is within a tolerance of an expected value.

    Always prints the value of the telemetry item. Accepts two calling styles::

        check_tolerance("TGT PKT ITEM", expected_value, tolerance)
        check_tolerance("TGT", "PKT", "ITEM", expected_value, tolerance)

    For an array item, expected_value and tolerance can each be a list with
    one entry per element or a single value applied to every element. In
    disconnect mode a failed check is printed instead of raised.

    Args:
        *args: A single "TGT PKT ITEM" string, or the target, packet and item
            names, followed by the expected value and the tolerance.
        type: Value type to check: RAW or CONVERTED (default).
        scope: COSMOS scope.

    Raises:
        RuntimeError: If type is not RAW or CONVERTED.
        CheckError: If the value, or any array element, is outside the tolerance.
    """
    if type not in ["RAW", "CONVERTED"]:
        raise RuntimeError(f"Invalid type '{type}' for check_tolerance")

    (
        target_name,
        packet_name,
        item_name,
        expected_value,
        tolerance,
    ) = _check_tolerance_process_args(args)
    value = openc3.script.API_SERVER.tlm(target_name, packet_name, item_name, type=type, scope=scope)
    if isinstance(value, list):
        expected_value, tolerance = _array_tolerance_process_args(
            len(value), expected_value, tolerance, "check_tolerance"
        )

        message = ""
        all_checks_ok = True
        for i in range(len(value)):
            range_bottom = expected_value[i] - tolerance[i]
            range_top = expected_value[i] + tolerance[i]
            check_str = f"CHECK: {_upcase(target_name, packet_name, item_name)}[{i}]"
            range_str = f"range {_frange(range_bottom)} to {_frange(range_top)} with value == {value[i]}"
            if value[i] >= range_bottom and value[i] <= range_top:
                message += f"{check_str} was within {range_str}\n"
            else:
                message += f"{check_str} failed to be within {range_str}\n"
                all_checks_ok = False

        if all_checks_ok:
            print(message)
        else:
            if openc3.script.DISCONNECT:
                print(f"ERROR: {message}")
            else:
                raise CheckError(message)
    else:
        range_bottom = expected_value - tolerance
        range_top = expected_value + tolerance
        check_str = f"CHECK: {_upcase(target_name, packet_name, item_name)}"
        range_str = f"range {_frange(range_bottom)} to {_frange(range_top)} with value == {value}"
        if value >= range_bottom and value <= range_top:
            print(f"{check_str} was within {range_str}")
        else:
            message = f"{check_str} failed to be within {range_str}"
            if openc3.script.DISCONNECT:
                print(f"ERROR: {message}")
            else:
                raise CheckError(message)


def check_expression(
    exp_to_eval: str, globals: dict[str, Any] | None = None, locals: Mapping[str, Any] | None = None
) -> None:
    """Check that a Python expression is true without waiting.

    In disconnect mode a failed check is printed instead of raised.

    Args:
        exp_to_eval: Python expression to evaluate. Must be ASCII.
        globals: Global namespace used to evaluate the expression.
        locals: Local namespace used to evaluate the expression.

    Raises:
        CheckError: If the expression is not true.
    """
    success = _openc3_script_wait_expression(exp_to_eval, 0, DEFAULT_TLM_POLLING_RATE, globals, locals)
    if success:
        print(f"CHECK: {exp_to_eval} is TRUE")
    else:
        message = f"CHECK: {exp_to_eval} is FALSE"
        if openc3.script.DISCONNECT:
            print(f"ERROR: {message}")
        else:
            raise CheckError(message)


def wait(*args: Any, type: ValueType = "CONVERTED", quiet: bool = False, scope: str = OPENC3_SCOPE) -> float | bool:
    """Wait for a time, or for a telemetry item to pass a comparison.

    On a timeout execution continues without raising. Accepts these calling
    styles, where polling_rate is optional::

        wait()
        wait(5)
        wait("TGT PKT ITEM > 1", timeout, polling_rate)
        wait("TGT", "PKT", "ITEM", "> 1", timeout, polling_rate)

    With no arguments, waits until the user continues.

    Args:
        *args: Nothing, a number of seconds, or a "TGT PKT ITEM comparison"
            string (or the target, packet and item names and the comparison)
            followed by the timeout and an optional polling rate in seconds.
        type: Value type to compare: RAW, CONVERTED (default) or FORMATTED.
        quiet: Whether to suppress printing the result.
        scope: COSMOS scope.

    Returns:
        The seconds actually waited for a time wait, or whether the comparison
        passed before the timeout.

    Raises:
        RuntimeError: If the wait time is not numeric or the number of arguments is invalid.
    """
    time_diff = None

    match len(args):
        # wait() # indefinitely until they click Go
        case 0:
            start_time = time.time()
            openc3_script_sleep()
            time_diff = time.time() - start_time
            if not quiet:
                print(f"WAIT: Indefinite for actual time of {time_diff:.3f} seconds")
            return time_diff

        # wait(5) # absolute wait time
        case 1:
            try:
                value = float(args[0])
            except ValueError:
                raise RuntimeError("Non-numeric wait time specified") from None

            start_time = time.time()
            openc3_script_sleep(value)
            time_diff = time.time() - start_time
            if not quiet:
                print(f"WAIT: {value} seconds with actual time of {time_diff:.3f} seconds")
            return time_diff

        # wait('target_name packet_name item_name > 1', timeout, polling_rate) # polling_rate is optional
        case 2 | 3:
            (
                target_name,
                packet_name,
                item_name,
                comparison_to_eval,
            ) = extract_fields_from_check_text(args[0])
            timeout = args[1]
            if len(args) == 3:
                polling_rate = args[2]
            else:
                polling_rate = DEFAULT_TLM_POLLING_RATE
            return _execute_wait(
                target_name,
                packet_name,
                item_name,
                type,
                comparison_to_eval,
                timeout,
                polling_rate,
                quiet,
                scope,
            )

        # wait('target_name', 'packet_name', 'item_name', comparison_to_eval, timeout, polling_rate) # polling_rate is optional
        case 5 | 6:
            target_name = args[0]
            packet_name = args[1]
            item_name = args[2]
            comparison_to_eval = args[3]
            timeout = args[4]
            if len(args) == 6:
                polling_rate = args[5]
            else:
                polling_rate = DEFAULT_TLM_POLLING_RATE
            return _execute_wait(
                target_name,
                packet_name,
                item_name,
                type,
                comparison_to_eval,
                timeout,
                polling_rate,
                quiet,
                scope,
            )

    # Invalid number of arguments
    raise RuntimeError(f"ERROR: Invalid number of arguments ({len(args)}) passed to wait()")


def wait_tolerance(*args: Any, type: ValueType = "CONVERTED", quiet: bool = False, scope: str = OPENC3_SCOPE) -> bool:
    """Wait for a telemetry item to be within a tolerance of an expected value.

    On a timeout execution continues without raising. Accepts two calling
    styles, where polling_rate is optional::

        wait_tolerance("TGT PKT ITEM", expected_value, tolerance, timeout, polling_rate)
        wait_tolerance("TGT", "PKT", "ITEM", expected_value, tolerance, timeout, polling_rate)

    For an array item, expected_value and tolerance can each be a list with
    one entry per element or a single value applied to every element.

    Args:
        *args: A single "TGT PKT ITEM" string, or the target, packet and item
            names, followed by the expected value, tolerance, timeout and an
            optional polling rate in seconds.
        type: Value type to compare: RAW or CONVERTED (default).
        quiet: Whether to suppress printing the result.
        scope: COSMOS scope.

    Returns:
        Whether the value was within the tolerance before the timeout.

    Raises:
        RuntimeError: If type is not RAW or CONVERTED.
    """
    if type not in ["RAW", "CONVERTED"]:
        raise RuntimeError(f"Invalid type '{type}' for wait_tolerance")

    (
        target_name,
        packet_name,
        item_name,
        expected_value,
        tolerance,
        timeout,
        polling_rate,
    ) = _wait_tolerance_process_args(args, "wait_tolerance")
    start_time = time.time()
    value = openc3.script.API_SERVER.tlm(target_name, packet_name, item_name, type=type, scope=scope)
    if isinstance(value, list):
        expected_value, tolerance = _array_tolerance_process_args(
            len(value), expected_value, tolerance, "wait_tolerance"
        )
        success, value = _openc3_script_wait_array_tolerance(
            len(value),
            target_name,
            packet_name,
            item_name,
            type,
            expected_value,
            tolerance,
            timeout,
            polling_rate,
            scope=scope,
        )
        time_diff = time.time() - start_time

        message = ""
        for i in range(0, len(value)):
            range_bottom = expected_value[i] - tolerance[i]
            range_top = expected_value[i] + tolerance[i]
            check_str = f"WAIT: {_upcase(target_name, packet_name, item_name)}[{i}]"
            range_str = f"range {_frange(range_bottom)} to {_frange(range_top)} with value == {value[i]} after waiting {time_diff:.3f} seconds"
            if value[i] >= range_bottom and value[i] <= range_top:
                message += f"{check_str} was within {range_str}\n"
            else:
                message += f"{check_str} failed to be within {range_str}\n"

        if not quiet:
            if success:
                print(message)
            else:
                print(f"WARN: {message}")
    else:
        success, value = _openc3_script_wait_tolerance(
            target_name,
            packet_name,
            item_name,
            type,
            expected_value,
            tolerance,
            timeout,
            polling_rate,
            scope=scope,
        )
        time_diff = time.time() - start_time
        range_bottom = expected_value - tolerance
        range_top = expected_value + tolerance
        wait_str = f"WAIT: {_upcase(target_name, packet_name, item_name)}"
        range_str = f"range {_frange(range_bottom)} to {_frange(range_top)} with value == {value} after waiting {time_diff:.3f} seconds"
        if not quiet:
            if success:
                print(f"{wait_str} was within {range_str}")
            else:
                print(f"WARN: {wait_str} failed to be within {range_str}")
    return success


def wait_expression(
    exp_to_eval: str,
    timeout: float,
    polling_rate: float = DEFAULT_TLM_POLLING_RATE,
    globals: dict[str, Any] | None = None,
    locals: Mapping[str, Any] | None = None,
    quiet: bool = False,
) -> bool:
    """Wait for a Python expression to be true.

    On a timeout execution continues without raising.

    Args:
        exp_to_eval: Python expression to evaluate. Must be ASCII.
        timeout: Seconds to wait before giving up.
        polling_rate: Seconds between evaluations.
        globals: Global namespace used to evaluate the expression.
        locals: Local namespace used to evaluate the expression.
        quiet: Whether to suppress printing the result.

    Returns:
        True if the expression became true before the timeout, otherwise False.
    """
    start_time = time.time()
    success = _openc3_script_wait_expression(exp_to_eval, timeout, polling_rate, globals, locals)
    time_diff = time.time() - start_time
    if not quiet:
        if success:
            print(f"WAIT: {exp_to_eval} is TRUE after waiting {time_diff:.3f} seconds")
        else:
            print(f"WARN: WAIT: {exp_to_eval} is FALSE after waiting {time_diff:.3f} seconds")
    return success


def wait_check(*args: Any, type: ValueType = "CONVERTED", scope: str = OPENC3_SCOPE) -> float:
    """Wait for a telemetry item to pass a comparison, then check it.

    Accepts two calling styles, where polling_rate is optional::

        wait_check("TGT PKT ITEM > 1", timeout, polling_rate)
        wait_check("TGT", "PKT", "ITEM", "> 1", timeout, polling_rate)

    In disconnect mode a failed check is printed instead of raised.

    Args:
        *args: A single "TGT PKT ITEM comparison" string, or the target, packet
            and item names and the comparison, followed by the timeout and an
            optional polling rate in seconds.
        type: Value type to compare: RAW, CONVERTED (default) or FORMATTED.
        scope: COSMOS scope.

    Returns:
        The seconds actually waited.

    Raises:
        CheckError: If the comparison did not pass before the timeout.
    """
    (
        target_name,
        packet_name,
        item_name,
        comparison_to_eval,
        timeout,
        polling_rate,
    ) = _wait_check_process_args(args)
    start_time = time.time()
    success, value = _openc3_script_wait_value(
        target_name,
        packet_name,
        item_name,
        type,
        comparison_to_eval,
        timeout,
        polling_rate,
        scope=scope,
    )
    if isinstance(value, str):
        value = f"'{value}'"  # Show user the check against a quoted string
    time_diff = time.time() - start_time
    check_str = f"CHECK: {_upcase(target_name, packet_name, item_name)}"
    if comparison_to_eval:
        check_str += f" {comparison_to_eval}"
    with_value_str = f"with value == {value} after waiting {time_diff:.3f} seconds"
    if success:
        print(f"{check_str} success {with_value_str}")
    else:
        message = f"{check_str} failed {with_value_str}"
        if openc3.script.DISCONNECT:
            print(f"ERROR: {message}")
        else:
            raise CheckError(message)
    return time_diff


def wait_check_tolerance(*args: Any, type: ValueType = "CONVERTED", scope: str = OPENC3_SCOPE) -> float:
    """Wait for a telemetry item to be within a tolerance of an expected value, then check it.

    Accepts two calling styles, where polling_rate is optional::

        wait_check_tolerance("TGT PKT ITEM", expected_value, tolerance, timeout, polling_rate)
        wait_check_tolerance("TGT", "PKT", "ITEM", expected_value, tolerance, timeout, polling_rate)

    For an array item, expected_value and tolerance can each be a list with
    one entry per element or a single value applied to every element. In
    disconnect mode a failed check is printed instead of raised.

    Args:
        *args: A single "TGT PKT ITEM" string, or the target, packet and item
            names, followed by the expected value, tolerance, timeout and an
            optional polling rate in seconds.
        type: Value type to compare: RAW or CONVERTED (default).
        scope: COSMOS scope.

    Returns:
        The seconds actually waited.

    Raises:
        RuntimeError: If type is not RAW or CONVERTED.
        CheckError: If the value was not within the tolerance before the timeout.
    """
    if type not in ["RAW", "CONVERTED"]:
        raise RuntimeError(f"Invalid type '{type}' for wait_check_tolerance")

    (
        target_name,
        packet_name,
        item_name,
        expected_value,
        tolerance,
        timeout,
        polling_rate,
    ) = _wait_tolerance_process_args(args, "wait_check_tolerance")
    start_time = time.time()
    value = openc3.script.API_SERVER.tlm(target_name, packet_name, item_name, type=type, scope=scope)
    if isinstance(value, list):
        expected_value, tolerance = _array_tolerance_process_args(
            len(value), expected_value, tolerance, "wait_check_tolerance"
        )
        success, value = _openc3_script_wait_array_tolerance(
            len(value),
            target_name,
            packet_name,
            item_name,
            type,
            expected_value,
            tolerance,
            timeout,
            polling_rate,
            scope=scope,
        )
        time_diff = time.time() - start_time

        message = ""
        for i in range(0, len(value)):
            range_bottom = expected_value[i] - tolerance[i]
            range_top = expected_value[i] + tolerance[i]
            check_str = f"CHECK: {_upcase(target_name, packet_name, item_name)}[{i}]"
            range_str = f"range {_frange(range_bottom)} to {_frange(range_top)} with value == {value[i]} after waiting {time_diff:.3f} seconds"
            if value[i] >= range_bottom and value[i] <= range_top:
                message += f"{check_str} was within {range_str}\n"
            else:
                message += f"{check_str} failed to be within {range_str}\n"

        if success:
            print(message)
        else:
            if openc3.script.DISCONNECT:
                print(f"ERROR: {message}")
            else:
                raise CheckError(message)
    else:
        success, value = _openc3_script_wait_tolerance(
            target_name,
            packet_name,
            item_name,
            type,
            expected_value,
            tolerance,
            timeout,
            polling_rate,
            scope,
        )
        time_diff = time.time() - start_time
        range_bottom = expected_value - tolerance
        range_top = expected_value + tolerance
        check_str = f"CHECK: {_upcase(target_name, packet_name, item_name)}"
        range_str = f"range {_frange(range_bottom)} to {_frange(range_top)} with value == {value} after waiting {time_diff:.3f} seconds"
        if success:
            print(f"{check_str} was within {range_str}")
        else:
            message = f"{check_str} failed to be within {range_str}"
            if openc3.script.DISCONNECT:
                print(f"ERROR: {message}")
            else:
                raise CheckError(message)
    return time_diff


def wait_check_expression(
    exp_to_eval: str,
    timeout: float,
    polling_rate: float = DEFAULT_TLM_POLLING_RATE,
    globals: dict[str, Any] | None = None,
    locals: Mapping[str, Any] | None = None,
) -> float:
    """Wait for a Python expression to be true, then check it.

    In disconnect mode a failed check is printed instead of raised.

    Args:
        exp_to_eval: Python expression to evaluate. Must be ASCII.
        timeout: Seconds to wait before giving up.
        polling_rate: Seconds between evaluations.
        globals: Global namespace used to evaluate the expression.
        locals: Local namespace used to evaluate the expression.

    Returns:
        The seconds actually waited.

    Raises:
        CheckError: If the expression was not true before the timeout.
    """
    start_time = time.time()
    success = _openc3_script_wait_expression(exp_to_eval, timeout, polling_rate, globals, locals)
    time_diff = time.time() - start_time
    if success:
        print(f"CHECK: {exp_to_eval} is TRUE after waiting {time_diff:.3f} seconds")
    else:
        message = f"CHECK: {exp_to_eval} is FALSE after waiting {time_diff:.3f} seconds"
        if openc3.script.DISCONNECT:
            print(f"ERROR: {message}")
        else:
            raise CheckError(message)
    return time_diff


def wait_packet(
    target_name: str,
    packet_name: str,
    num_packets: int,
    timeout: float,
    polling_rate: float = DEFAULT_TLM_POLLING_RATE,
    quiet: bool = False,
    scope: str = OPENC3_SCOPE,
) -> bool:
    """Wait for a telemetry packet to be received a number of times.

    Counts packets received after the call. On a timeout execution continues
    without raising.

    Args:
        target_name: Target name of the packet.
        packet_name: Packet name. LATEST is not supported.
        num_packets: Number of new packets to wait for.
        timeout: Seconds to wait before giving up.
        polling_rate: Seconds between checks of the received count.
        quiet: Whether to suppress printing the result.
        scope: COSMOS scope.

    Returns:
        Whether the packets were received before the timeout.

    Raises:
        RuntimeError: If packet_name is LATEST.
    """
    success, _ = _wait_packet(
        False,
        target_name,
        packet_name,
        num_packets,
        timeout,
        polling_rate,
        quiet,
        scope,
    )
    return success


def wait_check_packet(
    target_name: str,
    packet_name: str,
    num_packets: int,
    timeout: float,
    polling_rate: float = DEFAULT_TLM_POLLING_RATE,
    quiet: bool = False,
    scope: str = OPENC3_SCOPE,
) -> float:
    """Wait for a telemetry packet to be received a number of times, then check it.

    Counts packets received after the call. In disconnect mode a failed check
    is printed instead of raised.

    Args:
        target_name: Target name of the packet.
        packet_name: Packet name. LATEST is not supported.
        num_packets: Number of new packets to wait for.
        timeout: Seconds to wait before giving up.
        polling_rate: Seconds between checks of the received count.
        quiet: Whether to suppress printing the result.
        scope: COSMOS scope.

    Returns:
        The seconds actually waited.

    Raises:
        RuntimeError: If packet_name is LATEST.
        CheckError: If the packets were not received before the timeout.
    """
    _, time_diff = _wait_packet(True, target_name, packet_name, num_packets, timeout, polling_rate, quiet, scope)
    return time_diff


@contextmanager
def disable_instrumentation() -> Iterator[None]:
    """Disable Script Runner line instrumentation inside a with block.

    Code in the block runs faster but its lines are not highlighted or
    stepped. Outside Script Runner this has no effect. For example::

        with disable_instrumentation():
            for _ in range(1000):
                value = tlm("INST HEALTH_STATUS TEMP1")

    Yields:
        None.
    """
    if openc3.script.RUNNING_SCRIPT:
        openc3.script.RUNNING_SCRIPT.instance.use_instrumentation = False
        try:
            yield
        finally:
            openc3.script.RUNNING_SCRIPT.instance.use_instrumentation = True
    else:
        yield


def set_line_delay(delay: float) -> None:
    """Set the delay Script Runner adds between executing each script line.

    Has no effect outside Script Runner or for a negative delay.

    Args:
        delay: Seconds to delay between lines.
    """
    if openc3.script.RUNNING_SCRIPT and delay >= 0.0:
        openc3.script.RUNNING_SCRIPT.line_delay = delay
        print(f"set_line_delay({delay})")


def get_line_delay() -> float | None:
    """Get the delay Script Runner adds between executing each script line.

    Returns:
        The line delay in seconds, or None outside Script Runner.
    """
    if openc3.script.RUNNING_SCRIPT:
        return openc3.script.RUNNING_SCRIPT.line_delay
    return None


def set_max_output(characters: int | str) -> None:
    """Set the maximum number of characters of script output Script Runner publishes per line.

    Longer output is truncated. Has no effect outside Script Runner.

    Args:
        characters: Maximum number of characters. Converted with int().
    """
    if openc3.script.RUNNING_SCRIPT:
        openc3.script.RUNNING_SCRIPT.max_output_characters = int(characters)


def get_max_output() -> int | None:
    """Get the maximum number of characters of script output Script Runner publishes per line.

    Returns:
        The maximum number of characters, or None outside Script Runner.
    """
    if openc3.script.RUNNING_SCRIPT:
        return openc3.script.RUNNING_SCRIPT.max_output_characters
    return None


###########################################################################
# Scripts Outside of ScriptRunner Support
# ScriptRunner overrides these methods to work in the OpenC3 cluster
# They are only here to allow for scripts to have a chance to work
# unaltered outside of the cluster
###########################################################################


# Exec a procedure
def start(procedure_name: str) -> None:
    """Execute another Python script file in place.

    Script Runner overrides this to run the procedure inside the running
    script.

    Args:
        procedure_name: Path of the script file to execute.
    """
    with open(procedure_name) as f:
        exec(f.read())


def goto(line_no_or_procedure_name: int | str, line_no: int | None = None) -> None:
    """Jump to a line in the current script or another script.

    Only supported in Script Runner, which overrides this function.

    Args:
        line_no_or_procedure_name: Line number in the current script, or the
            procedure name when line_no is given.
        line_no: Line number in the named procedure.

    Raises:
        RuntimeError: Always, outside Script Runner.
    """
    raise RuntimeError("goto is not supported outside of ScriptRunner")


# Require an additional python file
def load_utility(procedure_name: str) -> None:
    """Load a Python utility file into the running script.

    Only supported in Script Runner, which overrides this function.

    Args:
        procedure_name: Path of the utility file to load.

    Raises:
        RuntimeError: Always, outside Script Runner.
    """
    raise RuntimeError("load_utility not supported outside of Script Runner")


###########################################################################
# Private implementation details
###########################################################################


def openc3_script_sleep(sleep_time: float | None = None) -> bool | None:
    """Sleep for a time, or until the user presses a key.

    Script Runner overrides this with a version that can be paused or
    canceled.

    Args:
        sleep_time: Seconds to sleep. If None, waits for keyboard input.

    Returns:
        Whether the sleep was canceled early. Callers treat a truthy result as
        canceled; this implementation never cancels and returns None.
    """
    if sleep_time is not None:
        time.sleep(float(sleep_time))
    else:
        input("Press any key to continue...")


def _upcase(target_name: str, packet_name: str, item_name: str):
    """Create a string with the parameters upcased."""
    return ontology_roles.describe(target_name, packet_name, item_name)


def _check(*args: Any, type: ValueType = "CONVERTED", scope: str = OPENC3_SCOPE):
    """Implement the various check commands.

    This method should not be called directly by application code.
    """
    target_name, packet_name, item_name, comparison_to_eval = _check_process_args(args, "check")
    value = openc3.script.API_SERVER.tlm(target_name, packet_name, item_name, type=type, scope=scope)
    if comparison_to_eval:
        _check_comparison(target_name, packet_name, item_name, type, comparison_to_eval, value, scope)
    else:
        print(f"CHECK: {_upcase(target_name, packet_name, item_name)} == {value}")


def _check_process_args(args: tuple[Any, ...], method_name: str):
    match len(args):
        case 1:
            (
                target_name,
                packet_name,
                item_name,
                comparison_to_eval,
            ) = extract_fields_from_check_text(args[0])
        case 3:
            target_name = args[0]
            packet_name = args[1]
            item_name = args[2]
            comparison_to_eval = None
        case 4:
            target_name = args[0]
            packet_name = args[1]
            item_name = args[2]
            comparison_to_eval = args[3]
        case _:
            # Invalid number of arguments
            raise RuntimeError(f"ERROR: Invalid number of arguments ({len(args)}) passed to {method_name}()")
    if comparison_to_eval and not comparison_to_eval.isascii():
        raise RuntimeError(f"ERROR: Invalid comparison to non-ascii value: {comparison_to_eval}")
    return target_name, packet_name, item_name, comparison_to_eval


def _check_tolerance_process_args(args: tuple[Any, ...]):
    length = len(args)
    if length == 3:
        target_name, packet_name, item_name = extract_fields_from_tlm_text(args[0])
        expected_value = args[1]
        if isinstance(args[2], list):
            tolerance = [abs(x) for x in args[2]]
        else:
            tolerance = abs(args[2])
    elif length == 5:
        target_name = args[0]
        packet_name = args[1]
        item_name = args[2]
        expected_value = args[3]
        if isinstance(args[4], list):
            tolerance = [abs(x) for x in args[4]]
        else:
            tolerance = abs(args[4])
    else:
        # Invalid number of arguments
        raise RuntimeError(f"ERROR: Invalid number of arguments ({length}) passed to check_tolerance()")
    return target_name, packet_name, item_name, expected_value, tolerance


def _wait_packet(
    check: bool,
    target_name: str,
    packet_name: str,
    num_packets: int,
    timeout: float,
    polling_rate: float = DEFAULT_TLM_POLLING_RATE,
    quiet: bool = False,
    scope: str = OPENC3_SCOPE,
):
    """Wait for a telemetry packet to be received a certain number of times or timeout."""
    if check:
        type = "CHECK"
    else:
        type = "WAIT"
    # LATEST would compare the RECEIVED_COUNT of whichever packet was received most recently
    if str(packet_name).upper() == "LATEST":
        raise RuntimeError("LATEST is not supported by wait_packet, specify a packet name")
    initial_count = openc3.script.API_SERVER.tlm(target_name, packet_name, "RECEIVED_COUNT", scope=scope)
    # If the packet has not been received the initial_count could be None
    if initial_count is None:
        initial_count = 0
    start_time = time.time()
    success, value = _openc3_script_wait_value(
        target_name,
        packet_name,
        "RECEIVED_COUNT",
        "CONVERTED",
        f">= {initial_count + num_packets}",
        timeout,
        polling_rate,
        scope,
    )
    # If the packet has not been received the value could be None
    if not value:
        value = 0
    time_diff = time.time() - start_time
    if success:
        if not quiet:
            print(
                f"{type}: {ontology_roles.describe(target_name, packet_name)} received {value - initial_count} times after waiting {time_diff:.3f} seconds"
            )
    else:
        message = f"{type}: {ontology_roles.describe(target_name, packet_name)} expected to be received {num_packets} times but only received {value - initial_count} times after waiting {time_diff:.3f} seconds"
        if check:
            if openc3.script.DISCONNECT:
                print(f"ERROR: {message}")
            else:
                raise CheckError(message)
        elif not quiet:
            print(f"WARN: {message}")
    return success, time_diff


def _execute_wait(
    target_name: str,
    packet_name: str,
    item_name: str,
    value_type: ValueType,
    comparison_to_eval: str | None,
    timeout: float,
    polling_rate: float,
    quiet: bool,
    scope: str,
):
    start_time = time.time()
    success, value = _openc3_script_wait_value(
        target_name,
        packet_name,
        item_name,
        value_type,
        comparison_to_eval,
        timeout,
        polling_rate,
        scope,
    )
    if isinstance(value, str):
        value = f"'{value}'"  # Show user the check against a quoted string
    time_diff = time.time() - start_time
    wait_str = f"WAIT: {_upcase(target_name, packet_name, item_name)} {comparison_to_eval}"
    value_str = f"with value == {value} after waiting {time_diff:.3f} seconds"
    if not quiet:
        if success:
            print(f"{wait_str} success {value_str}")
        else:
            print(f"WARN: {wait_str} failed {value_str}")
    return success


def _wait_tolerance_process_args(args: tuple[Any, ...], function_name: str):
    length = len(args)
    if length == 4 or length == 5:
        target_name, packet_name, item_name = extract_fields_from_tlm_text(args[0])
        expected_value = args[1]
        if isinstance(args[2], list):
            tolerance = [abs(x) for x in args[2]]
        else:
            tolerance = abs(args[2])
        timeout = args[3]
        if length == 5:
            polling_rate = args[4]
        else:
            polling_rate = DEFAULT_TLM_POLLING_RATE
    elif length == 6 or length == 7:
        target_name = args[0]
        packet_name = args[1]
        item_name = args[2]
        expected_value = args[3]
        if isinstance(args[4], list):
            tolerance = [abs(x) for x in args[4]]
        else:
            tolerance = abs(args[4])
        timeout = args[5]
        if length == 7:
            polling_rate = args[6]
        else:
            polling_rate = DEFAULT_TLM_POLLING_RATE
    else:
        # Invalid number of arguments
        raise RuntimeError(f"ERROR: Invalid number of arguments ({length}) passed to {function_name}()")
    return (
        target_name,
        packet_name,
        item_name,
        expected_value,
        tolerance,
        timeout,
        polling_rate,
    )


def _array_tolerance_process_args(array_size: int, expected_value: Any, tolerance: Any, function_name: str):
    """Expand the expected value and tolerance for an array tolerance check.

    When testing an array with a tolerance, the expected value and tolerance
    can both be supplied as either an array or a single value.  If a single
    value is passed in, that value will be used for all array elements.
    """
    if isinstance(expected_value, list):
        if array_size != len(expected_value):
            raise RuntimeError(f"ERROR: Invalid array size for expected_value passed to {function_name}()")
    else:
        expected_value = [expected_value] * array_size
    if isinstance(tolerance, list):
        if array_size != len(tolerance):
            raise RuntimeError(f"ERROR: Invalid array size for tolerance passed to {function_name}()")
    else:
        tolerance = [tolerance] * array_size
    return expected_value, tolerance


def _wait_check_process_args(args: tuple[Any, ...]):
    length = len(args)
    if length == 2 or length == 3:
        (
            target_name,
            packet_name,
            item_name,
            comparison_to_eval,
        ) = extract_fields_from_check_text(args[0])
        timeout = args[1]
        if length == 3:
            polling_rate = args[2]
        else:
            polling_rate = DEFAULT_TLM_POLLING_RATE
    elif length == 5 or length == 6:
        target_name = args[0]
        packet_name = args[1]
        item_name = args[2]
        comparison_to_eval = args[3]
        timeout = args[4]
        if length == 6:
            polling_rate = args[5]
        else:
            polling_rate = DEFAULT_TLM_POLLING_RATE
    else:
        # Invalid number of arguments
        raise RuntimeError(f"ERROR: Invalid number of arguments ({len(args)}) passed to wait_check()")
    return (
        target_name,
        packet_name,
        item_name,
        comparison_to_eval,
        timeout,
        polling_rate,
    )


def _openc3_script_wait(
    target_name: str,
    packet_name: str,
    item_name: str,
    value_type: ValueType,
    timeout: float,
    polling_rate: float,
    comparison: Callable[[Any], bool] | None,
    scope: str,
):
    """Wait for the comparison to be true or the timeout to expire.

    The comparison is a callable which takes the telemetry value and returns True or False.
    """
    value = None
    end_time = time.time() + timeout
    while True:
        work_start = time.time()
        value = openc3.script.API_SERVER.tlm(target_name, packet_name, item_name, type=value_type, scope=scope)
        if comparison and comparison(value):
            return True, value
        if time.time() >= end_time:
            break

        delta = time.time() - work_start
        sleep_time = polling_rate - delta
        end_delta = end_time - time.time()
        if end_delta < sleep_time:
            sleep_time = end_delta
        if sleep_time < 0:
            sleep_time = 0
        canceled = openc3_script_sleep(sleep_time)

        if canceled:
            value = openc3.script.API_SERVER.tlm(target_name, packet_name, item_name, type=value_type, scope=scope)
            if comparison and comparison(value):
                return True, value
            else:
                return False, value

    return False, value


def _comparison_implementation(
    target_name: str,
    packet_name: str,
    item_name: str,
    value_type: ValueType,
    comparison_to_eval: str | None,
    scope: str = OPENC3_SCOPE,
):
    """Build a callable which compares a telemetry value against a comparison string such as "> 1".

    Returns None if there is no comparison, e.g. a check with no comparison.
    Raises if the comparison is invalid, e.g. an unsupported operator or unparsable operand.
    """
    if not comparison_to_eval:
        return None
    if not comparison_to_eval.isascii():
        raise RuntimeError("ERROR: Invalid comparison to non-ascii value")

    operator, operand = extract_comparison(
        comparison_to_eval,
        value_type,
        lambda: openc3.script.API_SERVER.get_item(target_name, packet_name, item_name, scope=scope),
    )
    if operator is None:
        return None
    return lambda value: compare_values(value, operator, operand)


def _tolerance_implementation(expected_value: Any, tolerance: Any):
    """Build a callable which checks a telemetry value is within the given tolerance."""

    def _comparison(value: Any):
        try:
            return (expected_value - abs(tolerance)) <= value <= (expected_value + abs(tolerance))
        except TypeError:
            return False

    return _comparison


def _array_tolerance_implementation(array_size: int, expected_value: list[Any], tolerance: list[Any]):
    """Build a callable which checks every telemetry value is within the given tolerance."""

    def _comparison(values: Any):
        try:
            if not isinstance(values, list) or len(values) != array_size:
                return False
            return all(
                (expected_value[i] - abs(tolerance[i])) <= values[i] <= (expected_value[i] + abs(tolerance[i]))
                for i in range(array_size)
            )
        except TypeError:
            return False

    return _comparison


# Wait for a converted telemetry item to pass a comparison
def _openc3_script_wait_value(
    target_name: str,
    packet_name: str,
    item_name: str,
    value_type: ValueType,
    comparison_to_eval: str | None,
    timeout: float,
    polling_rate: float = DEFAULT_TLM_POLLING_RATE,
    scope: str = OPENC3_SCOPE,
):
    return _openc3_script_wait(
        target_name,
        packet_name,
        item_name,
        value_type,
        timeout,
        polling_rate,
        _comparison_implementation(target_name, packet_name, item_name, value_type, comparison_to_eval, scope),
        scope,
    )


def _openc3_script_wait_tolerance(
    target_name: str,
    packet_name: str,
    item_name: str,
    value_type: ValueType,
    expected_value: Any,
    tolerance: Any,
    timeout: float,
    polling_rate: float = DEFAULT_TLM_POLLING_RATE,
    scope: str = OPENC3_SCOPE,
):
    return _openc3_script_wait(
        target_name,
        packet_name,
        item_name,
        value_type,
        timeout,
        polling_rate,
        _tolerance_implementation(expected_value, tolerance),
        scope,
    )


def _openc3_script_wait_array_tolerance(
    array_size: int,
    target_name: str,
    packet_name: str,
    item_name: str,
    value_type: ValueType,
    expected_value: list[Any],
    tolerance: list[Any],
    timeout: float,
    polling_rate: float = DEFAULT_TLM_POLLING_RATE,
    scope: str = OPENC3_SCOPE,
):
    return _openc3_script_wait(
        target_name,
        packet_name,
        item_name,
        value_type,
        timeout,
        polling_rate,
        _array_tolerance_implementation(array_size, expected_value, tolerance),
        scope,
    )


def _openc3_script_wait_expression(
    exp_to_eval: str,
    timeout: float,
    polling_rate: float,
    globals: dict[str, Any] | None,
    locals: Mapping[str, Any] | None,
):
    """Wait on an expression to be true."""
    end_time = time.time() + timeout
    if not exp_to_eval.isascii():
        raise RuntimeError(f"Invalid comparison to non-ascii value: {exp_to_eval}")

    try:
        while True:
            work_start = time.time()
            if eval(exp_to_eval, globals, locals):
                return True
            if time.time() >= end_time:
                break

            delta = time.time() - work_start
            sleep_time = polling_rate - delta
            end_delta = end_time - time.time()
            if end_delta < sleep_time:
                sleep_time = end_delta
            if sleep_time < 0:
                sleep_time = 0
            canceled = openc3_script_sleep(sleep_time)

            if canceled:
                return bool(eval(exp_to_eval, globals, locals))
    except NameError as error:
        parts = error.args[0].split("'")
        new_error = NameError(f"Uninitialized constant {parts[1]}. Did you mean '{parts[1]}' as a string?")
        raise new_error from error

    return False


def _check_comparison(
    target_name: str,
    packet_name: str,
    item_name: str,
    value_type: ValueType,
    comparison_to_eval: str,
    value: Any,
    scope: str = OPENC3_SCOPE,
):
    check_str = f"CHECK: {_upcase(target_name, packet_name, item_name)} {comparison_to_eval}"
    # Show user the check against a quoted string
    if isinstance(value, str):
        value_str = f"'{value}'"
    else:
        value_str = value
    with_value = f"with value == {value_str}"

    operator, operand = extract_comparison(
        comparison_to_eval,
        value_type,
        lambda: openc3.script.API_SERVER.get_item(target_name, packet_name, item_name, scope=scope),
    )
    if not _valid_comparison(value, operator, operand):
        message = "Invalid comparison for types"
        if openc3.script.DISCONNECT:
            print(f"ERROR: {message}")
        else:
            raise CheckError(message)

    if compare_values(value, operator, operand):
        print(f"{check_str} success {with_value}")
    else:
        message = f"{check_str} failed {with_value}"
        if openc3.script.DISCONNECT:
            print(f"ERROR: {message}")
        else:
            raise CheckError(message)


def _frange(value: Any):
    if isinstance(value, float):
        # Display at most 6 significant figures on a range value
        # This truncates float values like 1.6500000000000001 to simply 1.65
        return f"{value:.6}"
    else:
        return value


def _valid_comparison(value: Any, operator: str | None, operand: Any):
    """Return whether the value and operand can be meaningfully compared with the operator.

    Note this is only used by check() because wait() polls until the value changes.
    """
    if operator is None:
        return True

    if operator in [">=", "<=", ">", "<"]:
        if value is None or operand is None:
            return False
        if isinstance(value, list) or isinstance(operand, list):
            return False
        if isinstance(value, str) != isinstance(operand, str):
            return False
    # Note 'in' does not need a check here because the parser already requires a list operand
    return True


# Interesting formatter to a specific number of significant digits:
# https://stackoverflow.com/questions/3410976/how-to-round-a-number-to-significant-figures-in-python?rq=3
# def format(value, sigfigs=9):
#     if isinstance(value, float):
#         return "{:.{p}g}".format(float("{:.{p}g}".format(value, p=sigfigs)), p=sigfigs)
#     else:
#         return value
