# Copyright 2026 OpenC3, Inc.
# All Rights Reserved.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
# See LICENSE.md for more details.

# This file may also be used under the terms of a commercial license
# if purchased from OpenC3, Inc.

import copy
from typing import Any

from openc3.packets.custom_limits import CustomLimits


class PacketItemLimits:
    """Maintains knowledge of limits for a PacketItem"""

    # Array of all limit states
    LIMITS_STATES = [
        "RED",
        "RED_HIGH",
        "RED_LOW",
        "YELLOW",
        "YELLOW_HIGH",
        "YELLOW_LOW",
        "GREEN",
        "GREEN_HIGH",
        "GREEN_LOW",
        "BLUE",
        # Never set on an item. Only returned by CvtModel.get_tlm_values for
        # items whose packet hasn't been received recently.
        "STALE",
        None,
    ]
    # Array of all limit states which should be considered in error
    OUT_OF_LIMITS_STATES = [
        "RED",
        "RED_HIGH",
        "RED_LOW",
        "YELLOW",
        "YELLOW_HIGH",
        "YELLOW_LOW",
    ]
    # Array of change limits types. SEQUENCE means the value must increment by
    # the sequence step (default 1) each sample, CHANGE means the value must change each sample, and
    # STATIC means the value must not change.
    CHANGE_TYPES = ["SEQUENCE", "CHANGE", "STATIC"]
    # Array of limits states a change limit can go to when violated
    CHANGE_COLORS = ["RED", "YELLOW"]
    # Limits states which custom limits can return
    CUSTOM_STATES = [state for state in LIMITS_STATES if state != "STALE"]
    # Words which leave a red or yellow limit undefined in a LIMITS definition
    NIL_LIMITS_VALUES = ["NIL", "NULL", "NONE"]

    @staticmethod
    def check_values(
        red_low: float | None,
        yellow_low: float | None,
        yellow_high: float | None,
        red_high: float | None,
        green_low: float | None = None,
        green_high: float | None = None,
    ) -> None:
        """Verify a set of limits values.

        Any of the red and yellow limits can be None to leave that limit undefined
        (e.g. no red limits or only high limits) but at least one must be defined.
        The defined limits must be in order. The green limits are only checked if
        both are given.

        Args:
            red_low: Red low limit
            yellow_low: Yellow low limit
            yellow_high: Yellow high limit
            red_high: Red high limit
            green_low: Green low limit
            green_high: Green high limit

        Raises:
            ValueError: If the limits are invalid
        """
        for value in [red_low, yellow_low, yellow_high, red_high, green_low, green_high]:
            if value is not None and (isinstance(value, bool) or not isinstance(value, (int, float))):
                raise ValueError(f"Invalid limits specified. Limits must be numbers or None but got {value!r}.")
        if all(value is None for value in [red_low, yellow_low, yellow_high, red_high]):
            raise ValueError("Invalid limits specified. At least one red or yellow limit must be defined.")

        # A missing yellow limit means the item goes straight from green to red
        low = red_low if yellow_low is None else yellow_low
        high = red_high if yellow_high is None else yellow_high
        if (
            (red_low is not None and yellow_low is not None and red_low > yellow_low)
            or (low is not None and high is not None and low >= high)
            or (yellow_high is not None and red_high is not None and yellow_high > red_high)
        ):
            raise ValueError("Invalid limits specified. Ensure yellow limits are within red limits.")
        if (
            green_low is not None
            and green_high is not None
            and (
                (low is not None and low > green_low)
                or (green_low >= green_high)
                or (high is not None and green_high > high)
            )
        ):
            raise ValueError("Invalid limits specified. Ensure green limits are within yellow limits.")

    @staticmethod
    def custom_name(custom: Any) -> str:
        """Return the name of a custom limits class.

        Args:
            custom: Custom limits object.

        Returns:
            The class name.
        """
        return str(custom)

    def __init__(self) -> None:
        """Create limits with no values, change limits, custom limits, or state colors, disabled, and a persistence of 1."""
        self.values = None
        # Filename and params from the LIMITS keyword of each custom limits set.
        # Kept here rather than on the custom limits object so the user's class
        # owns all of its own attributes.
        self.__custom_definitions: dict[str, dict[str, Any]] | None = None
        self.custom = None
        self.enabled = False
        self.state = None
        self.response = None
        self.persistence_setting = 1
        self.persistence_count = 0
        self.change_type = None
        self.change_color = None
        # Amount a SEQUENCE value must change by each sample. Negative values count down.
        self.sequence_step = 1
        # State colors for each limits set of an item with STATE, given as
        # {LIMITS_SET: {STATE_NAME: COLOR}}. A set only holds the states whose
        # color differs from the item's state_colors (the DEFAULT colors), so a
        # state it doesn't list falls back to its DEFAULT color. The DEFAULT set is
        # always empty because its colors are the item's state_colors. None if the
        # item has no LIMITS keyword.
        self.state_colors = None
        # Previous value used to evaluate change limits, or the last state checked for an item with STATE
        self.last_value = None
        # Previous stored (non-realtime) value used to evaluate change limits. Kept separate
        # so interleaved stored and realtime packets are each compared against their own stream.
        self.last_stored_value = None

    @property
    def values(self):
        return self.__values

    @values.setter
    def values(self, values):
        if values is not None:
            if not isinstance(values, dict):
                raise TypeError(f"values must be a Hash but is a {values.__class__.__name__}")
            self.__values = values
        else:
            self.__values = None

    @property
    def custom(self) -> dict[str, CustomLimits] | None:
        """Custom limits keyed by limits set, or None.

        A limits set has either values or custom limits, never both.

        Returns:
            The custom limits by limits set.
        """
        return self.__custom

    @custom.setter
    def custom(self, custom: dict[str, CustomLimits] | None) -> None:
        """Set the custom limits by limits set.

        Definitions (filename and params) of limits sets no longer present are
        removed. None removes all custom limits and definitions.

        Args:
            custom: The custom limits objects by limits set, or None.

        Raises:
            TypeError: If custom isn't a dict of CustomLimits.
        """
        if custom is not None:
            if not isinstance(custom, dict) or not all(isinstance(value, CustomLimits) for value in custom.values()):
                raise TypeError(f"custom must be a dict of CustomLimits but is {custom!r}")
            self.__custom = dict(custom)
            if self.__custom_definitions:
                self.__custom_definitions = {
                    limits_set: definition
                    for limits_set, definition in self.__custom_definitions.items()
                    if limits_set in self.__custom
                }
        else:
            self.__custom = None
            self.__custom_definitions = None

    def set_custom(self, limits_set: str, custom: CustomLimits, filename: str, params: list[str]) -> None:
        """Set the custom limits of a limits set and the LIMITS keyword that defined them.

        Args:
            limits_set: The limits set.
            custom: The custom limits object.
            filename: The filename from the LIMITS keyword.
            params: The parameters after the filename.

        Raises:
            TypeError: If custom isn't a CustomLimits.
        """
        custom_dict = {name: value for name, value in (self.__custom or {}).items() if name != limits_set}
        custom_dict[limits_set] = custom
        self.custom = custom_dict
        if self.__custom_definitions is None:
            self.__custom_definitions = {}
        self.__custom_definitions[limits_set] = {"filename": filename, "params": list(params)}

    def clone(self) -> "PacketItemLimits":
        """Return a copy of these limits with their own values, custom limits, and state colors dicts.

        The custom limits objects are shared. Use renew_custom to give the copy its own.

        Returns:
            The copy.
        """
        limits = copy.copy(self)
        limits.values = dict(self.values) if self.values else None
        limits.custom = dict(self.__custom) if self.__custom else None
        # The setter copies each limits set's colors
        limits.state_colors = self.__state_colors
        if self.__custom_definitions:
            limits.__custom_definitions = dict(self.__custom_definitions)
        return limits

    def renew_custom(self) -> None:
        """Replace each custom limits object with a new one created from its LIMITS definition.

        The new objects start without any history. Used when a structure item is
        copied for APPEND_STRUCTURE since every copy needs its own history. Custom
        limits without a definition are kept.
        """
        if not self.__custom:
            return
        self.__custom = {
            limits_set: (
                type(custom)(*self.custom_params(limits_set))
                if self.__custom_definitions and limits_set in self.__custom_definitions
                else custom
            )
            for limits_set, custom in self.__custom.items()
        }

    def custom_filename(self, limits_set: str) -> str | None:
        """Return the filename from the LIMITS keyword of a custom limits set.

        Args:
            limits_set: The limits set.

        Returns:
            The filename, or None if the limits set has no custom limits definition.
        """
        definition = (self.__custom_definitions or {}).get(limits_set)
        return definition["filename"] if definition else None

    def custom_params(self, limits_set: str) -> list[str]:
        """Return the parameters from the LIMITS keyword of a custom limits set.

        Args:
            limits_set: The limits set.

        Returns:
            The parameters after the filename, or an empty list.
        """
        definition = (self.__custom_definitions or {}).get(limits_set)
        return definition["params"] if definition else []

    def resolve_set(self, limits_set: str) -> str:
        """Return the limits set to check.

        Args:
            limits_set: The current limits set.

        Returns:
            limits_set if the item defines values or custom limits for it, otherwise "DEFAULT".
        """
        if (self.__values and limits_set in self.__values) or (self.__custom and limits_set in self.__custom):
            return limits_set
        return "DEFAULT"

    def custom_for(self, limits_set: str) -> CustomLimits | None:
        """Return the custom limits to check for a limits set.

        Args:
            limits_set: The current limits set.

        Returns:
            The custom limits for the limits set (falling back to DEFAULT) or None.
        """
        if not self.__custom:
            return None
        return self.__custom.get(self.resolve_set(limits_set))

    @property
    def state(self):
        return self.__state

    @state.setter
    def state(self, state):
        if state not in PacketItemLimits.LIMITS_STATES:
            raise ValueError(f"state must be one of {PacketItemLimits.LIMITS_STATES} but is {state}")
        self.__state = state

    @property
    def response(self):
        return self.__response

    @response.setter
    def response(self, response):
        if response is not None:
            if "LimitsResponse" not in response.__class__.__name__:
                raise TypeError(f"response must be a LimitsResponse but is a {response.__class__.__name__}")
            self.__response = response
        else:
            self.__response = None

    @property
    def change_type(self):
        return self.__change_type

    @change_type.setter
    def change_type(self, change_type):
        if change_type is not None and change_type not in PacketItemLimits.CHANGE_TYPES:
            raise ValueError(f"change_type must be one of {PacketItemLimits.CHANGE_TYPES} but is {change_type}")
        self.__change_type = change_type

    @property
    def change_color(self):
        return self.__change_color

    @change_color.setter
    def change_color(self, change_color):
        if change_color is not None and change_color not in PacketItemLimits.CHANGE_COLORS:
            raise ValueError(f"change_color must be one of {PacketItemLimits.CHANGE_COLORS} but is {change_color}")
        self.__change_color = change_color

    @property
    def sequence_step(self):
        return self.__sequence_step

    @sequence_step.setter
    def sequence_step(self, sequence_step):
        if type(sequence_step) is not int or sequence_step == 0:
            raise ValueError(f"sequence_step must be a non-zero integer but is {sequence_step}")
        self.__sequence_step = sequence_step

    @property
    def state_colors(self) -> dict[str, dict[str, str]] | None:
        """The state colors by limits set of an item with STATE.

        Returns:
            The state colors given as {LIMITS_SET: {STATE_NAME: COLOR}} or None
            if the item has no LIMITS keyword.
        """
        return self.__state_colors

    @state_colors.setter
    def state_colors(self, state_colors: dict[str, dict[str, str]] | None) -> None:
        """Set the state colors by limits set, copying each set's colors.

        Args:
            state_colors: The state colors given as {LIMITS_SET: {STATE_NAME: COLOR}}
                or None to remove them.

        Raises:
            TypeError: If state_colors isn't a dict or None.
        """
        if state_colors is not None:
            if not isinstance(state_colors, dict):
                raise TypeError(f"state_colors must be a Hash but is a {state_colors.__class__.__name__}")
            self.__state_colors = {limits_set: dict(colors) for limits_set, colors in state_colors.items()}
        else:
            self.__state_colors = None

    def as_json(self) -> dict[str, Any]:
        """Return the limits as a JSON-serializable dict.

        Custom limits are listed under custom as {limits set: {"custom",
        "filename", "params"}} and state colors under state_colors as
        {limits set: {state name: color}}.

        Returns:
            The limits attributes.
        """
        limits: dict[str, Any] = {}
        limits["values"] = self.__values
        limits["enabled"] = self.enabled
        limits["state"] = self.__state
        if self.__response:
            limits["response"] = str(self.__response)
        else:
            limits["response"] = None
        limits["persistence_setting"] = self.persistence_setting
        limits["persistence_count"] = self.persistence_count
        if self.__custom:
            limits["custom"] = {}
            for limits_set, custom in self.__custom.items():
                limits["custom"][limits_set] = {
                    "custom": PacketItemLimits.custom_name(custom),
                    "filename": self.custom_filename(limits_set),
                    "params": self.custom_params(limits_set),
                }
        if self.__change_type:
            limits["change_type"] = self.__change_type
            limits["change_color"] = self.__change_color
            if self.__change_type == "SEQUENCE":
                limits["sequence_step"] = self.__sequence_step
        if self.__state_colors is not None:
            limits["state_colors"] = {limits_set: dict(colors) for limits_set, colors in self.__state_colors.items()}
        return limits
