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

import json
import re
import secrets
from typing import Any

from openc3.config.config_parser import ConfigParser
from openc3.models.microservice_model import MicroserviceModel
from openc3.models.model import Model
from openc3.topics.timeline_topic import TimelineTopic
from openc3.utilities.store import Store


class TimelineError(RuntimeError):
    """Raised when a timeline operation fails."""


class TimelineInputError(TimelineError):
    """Raised when a timeline is given invalid values."""


class TimelineModel(Model):
    """A calendar timeline and the microservice that runs its activities."""

    # MUST be equal to ActivityModel.PRIMARY_KEY without leading __
    PRIMARY_KEY = "openc3_timelines"
    KEY = "__TIMELINE__"

    @classmethod
    def get(cls, name: str, scope: str) -> "TimelineModel | None":
        """Return a timeline as a model object, not a dict like Model.get.

        Args:
            name: Timeline name.
            scope: Scope of the timeline.

        Returns:
            The timeline model, or None if it doesn't exist.
        """
        json_data = super().get(cls.PRIMARY_KEY, name=f"{scope}{cls.KEY}{name}")
        if json_data is None:
            return None
        return cls.from_json(json_data, name=name, scope=scope)

    @classmethod
    def get_model(cls, name: str, scope: str) -> "TimelineModel | None":
        """Return a timeline model.

        Overrides Model.get_model because get already returns a model, not a dict.

        Args:
            name: Timeline name.
            scope: Scope of the timeline.

        Returns:
            The timeline model, or None if it doesn't exist.
        """
        return cls.get(name=name, scope=scope)

    @classmethod
    def all(cls, scope: str | None = None) -> dict[str, dict[str, Any]]:
        """Return the stored timelines.

        All scopes share one Redis hash, so the scope is part of each field name.

        Args:
            scope: Scope to return, or None for every scope.

        Returns:
            Timelines keyed by timeline name, or by the full
            "SCOPE__TIMELINE__NAME" field name if scope is None.
        """
        timelines = super().all(cls.PRIMARY_KEY)
        if scope is None:
            return timelines
        prefix = f"{scope}{cls.KEY}"
        return {field.removeprefix(prefix): value for field, value in timelines.items() if field.startswith(prefix)}

    @classmethod
    def names(cls, scope: str | None = None) -> list[str]:
        """Return the stored timeline names.

        Args:
            scope: Scope to return, or None for every scope.

        Returns:
            Timeline names, or the full "SCOPE__TIMELINE__NAME" field names if
            scope is None.
        """
        fields = super().names(cls.PRIMARY_KEY)
        if scope is None:
            return fields
        prefix = f"{scope}{cls.KEY}"
        return [field.removeprefix(prefix) for field in fields if field.startswith(prefix)]

    @classmethod
    def delete(cls, name: str, scope: str, force: bool = False) -> str:
        """Delete a timeline and its activities.

        Args:
            name: Timeline name.
            scope: Scope of the timeline.
            force: Delete the timeline even if it has activities.

        Returns:
            The name of the deleted timeline.

        Raises:
            TimelineError: If the timeline has activities and force is False.
        """
        key = f"{scope}__{cls.PRIMARY_KEY}__{name}"
        z = Store.zcard(key)
        if not force and z > 0:
            raise TimelineError("timeline contains activities, must force remove")

        Store.delete(key)
        Store.hdel(cls.PRIMARY_KEY, f"{scope}{cls.KEY}{name}")
        return name

    @classmethod
    def from_json(cls, json_data: str | bytes | dict[str, Any], scope: str, name: str | None = None) -> "TimelineModel":
        """Build a timeline model from its stored JSON.

        Args:
            json_data: Timeline as a JSON string or dict.
            scope: Scope of the timeline. Overrides the scope in the JSON.
            name: Timeline name, or None to use the name in the JSON.

        Returns:
            The timeline model.

        Raises:
            RuntimeError: If json_data is None.
            TimelineInputError: If there is no name or scope, or the color is invalid.
        """
        if isinstance(json_data, (str, bytes)):
            json_data = json.loads(json_data)
        if json_data is None:
            raise RuntimeError("json data is nil")
        fields: dict[str, Any] = {**json_data, "scope": scope}
        fields["name"] = fields.get("name") if name is None else name
        return cls(**fields)

    def __init__(
        self,
        name: str,
        scope: str,
        updated_at: int | None = None,
        color: str | None = None,
        shard: int | str | None = 0,
        execute: bool | str = True,
    ) -> None:
        """Create a timeline model without storing it.

        Args:
            name: Timeline name.
            scope: Scope of the timeline.
            updated_at: Time of the last update in nanoseconds since the epoch.
            color: Hex color, e.g. #FF0000, or None for a random color.
            shard: Operator shard that runs the timeline microservice.
            execute: Whether the timeline runs its activities.

        Raises:
            TimelineInputError: If name or scope is None, or the color is invalid.
        """
        if name is None or scope is None:
            raise TimelineInputError("name or scope must not be nil")

        super().__init__(self.PRIMARY_KEY, name=f"{scope}{self.KEY}{name}", scope=scope)
        self.updated_at = updated_at
        self.timeline_name = name
        self.shard = int(shard) if shard is not None else 0
        self.color = color
        self.execute = execute

    @property
    def color(self) -> str:
        """Hex color of the timeline, e.g. #FF0000."""
        return self._color

    @color.setter
    def color(self, value: str | None) -> None:
        """Set the color.

        Args:
            value: Hex color, with or without the leading #, or None for a random color.

        Raises:
            TimelineInputError: If value is not a hex color.
        """
        if value is None:
            # secrets, not random, because static analyzers flag random as a weak PRNG
            value = f"#{secrets.randbelow(0x1000000):06x}"
        if not re.search(r"#?([0-9a-fA-F]{6})", value):
            raise TimelineInputError("invalid color, must be in hex format, e.g. #FF0000")
        if not value.startswith("#"):
            value = f"#{value}"
        self._color = value

    @property
    def execute(self) -> Any:
        """Whether the timeline runs its activities."""
        return self._execute

    @execute.setter
    def execute(self, value: bool | str) -> None:
        """Set whether the timeline runs its activities.

        Args:
            value: A bool, or "TRUE" or "FALSE" in any case.
        """
        self._execute = ConfigParser.handle_true_false(value)

    def as_json(self) -> dict[str, Any]:
        """Return the timeline as a dict.

        Returns:
            The timeline's stored fields, with its short name.
        """
        return {
            "name": self.timeline_name,
            "color": self._color,
            "execute": self._execute,
            "shard": self.shard,
            "scope": self.scope,
            "updated_at": self.updated_at,
        }

    def notify(self, kind: str) -> None:
        """Write a change notification to the timeline topic.

        Args:
            kind: What changed, e.g. "created", "updated", or "deleted".

        Raises:
            TimelineInputError: If writing to the topic fails.
        """
        notification = {
            "data": json.dumps(self.as_json()),
            "kind": kind,
            "type": "timeline",
            "timeline": self.timeline_name,
        }
        try:
            TimelineTopic.write_activity(notification, scope=self.scope)
        except Exception as e:
            raise TimelineInputError(f"Failed to write to stream: {notification}, {e}") from e

    def deploy(self, gem_path: str | None = None, variables: Any = None) -> None:
        """Create the timeline's microservice and send a "created" notification.

        Args:
            gem_path: Unused.
            variables: Unused.
        """
        del gem_path, variables  # unused — kept for base-class compatibility
        topics = [f"{self.scope}__{self.PRIMARY_KEY}"]
        microservice = MicroserviceModel(
            name=self.name,
            folder_name=None,
            cmd=["ruby", "timeline_microservice.rb", self.name],
            work_dir="/openc3-enterprise/lib/openc3-enterprise/microservices",
            options=[],
            topics=topics,
            target_names=[],
            plugin=None,
            shard=self.shard,
            scope=self.scope,
        )
        microservice.create()
        self.notify(kind="created")

    def undeploy(self) -> None:
        """Remove the timeline's microservice, if any, and send a "deleted" notification."""
        model = MicroserviceModel.get_model(name=self.name, scope=self.scope)
        if model:
            model.destroy()
            self.notify(kind="deleted")
