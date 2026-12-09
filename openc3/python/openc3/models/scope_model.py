# Copyright 2026 OpenC3, Inc.
# All Rights Reserved.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
# See LICENSE.md for more details.

# This file may also be used under the terms of a commercial license
# if purchased from OpenC3, Inc.

import json
import re
from typing import Any

from openc3.models.model import Model


class ScopeModel(Model):
    PRIMARY_KEY = "openc3_scopes"
    MAX_CRITICAL_CMD_APPROVERS = 10

    # NOTE: The following three class methods are used by the ModelController
    # and are reimplemented to enable various Model class methods to work
    @classmethod
    def get(cls, name: str, scope: str = None):
        return super().get(cls.PRIMARY_KEY, name=name)

    @classmethod
    def names(cls, scope: str = None):
        return super().names(cls.PRIMARY_KEY)

    @classmethod
    def all(cls, scope: str = None):
        return super().all(cls.PRIMARY_KEY)

    # END NOTE

    @classmethod
    def from_json(cls, json_data: str | dict):
        """
        Return:
            [Model] Model generated from the passed JSON
        """
        if isinstance(json_data, str):
            json_data = json.loads(json_data)
        if json_data is None:
            raise RuntimeError("json data is nil")
        return cls(**json_data)

    @classmethod
    def get_model(cls, name: str):
        """Calls self.get_model and then from_json to turn the Hash configuration into a Ruby Model object.
        Return:
            [Object|nil] Model object or nil if name not found under primary_key
        """
        json_data = cls.get(name)
        return cls.from_json(json_data) if json_data else None

    @classmethod
    def disabled_scopes(cls) -> list[str]:
        """Get the scopes whose microservices have been disabled.

        Returns:
            The names of the disabled scopes.
        """
        return [name for name, json_data in cls.all().items() if json_data.get("enabled") is False]

    @classmethod
    def scope_enabled(cls, name: str) -> bool:
        """Check whether a scope's microservices should run.

        Matches the Ruby ScopeModel.enabled? method.

        Args:
            name: Name of the scope.

        Returns:
            False if the scope is disabled, True otherwise (including unknown scopes).
        """
        json_data = cls.get(name)
        if not json_data:
            return True
        return json_data.get("enabled") is not False

    def __init__(
        self,
        name: str,
        text_log_cycle_time: int = 600,
        text_log_cycle_size: int = 50_000_000,
        text_log_retain_time: int | None = None,
        tool_log_retain_time: int | None = None,
        cleanup_poll_time: int = 3600,
        command_authority: bool = False,
        critical_commanding: str = "OFF",
        critical_cmd_approvers: int | str | None = 1,
        shard: int = 0,
        enabled: bool | str = True,
        updated_at: int | None = None,
    ) -> None:
        """Create a scope model.

        Args:
            name: Name of the scope.
            text_log_cycle_time: Seconds before a new text log file is started.
            text_log_cycle_size: Bytes before a new text log file is started.
            text_log_retain_time: Seconds to keep text logs, None to keep forever.
            tool_log_retain_time: Seconds to keep tool logs, None to keep forever.
            cleanup_poll_time: Seconds between log cleanup checks.
            command_authority: Whether command authority is required.
            critical_commanding: OFF, NORMAL, or ALL.
            critical_cmd_approvers: Number of approvers required for each critical command (1 to 10).
            shard: Operator shard that runs the scope microservices.
            enabled: Whether the scope microservices run. A disabled scope keeps its
                configuration and data but the operators stop all of its microservices.
            updated_at: Nanosecond timestamp of the last update.

        Raises:
            RuntimeError: If critical_commanding or critical_cmd_approvers is invalid.
        """
        super().__init__(
            self.PRIMARY_KEY,
            name=name,
            updated_at=updated_at,
            # This sets the @scope variable which is sort of redundant for the ScopeModel
            # (since its the same as @name) but every model has a @scope
            scope=name,
        )
        self.text_log_cycle_time = text_log_cycle_time
        self.text_log_cycle_size = text_log_cycle_size
        self.text_log_retain_time = text_log_retain_time
        self.tool_log_retain_time = tool_log_retain_time
        self.cleanup_poll_time = cleanup_poll_time
        self.command_authority = command_authority
        self.critical_commanding = str(critical_commanding).upper()
        if len(self.critical_commanding) == 0:
            self.critical_commanding = "OFF"
        if self.critical_commanding not in ["OFF", "NORMAL", "ALL"]:
            raise RuntimeError(f"Invalid value for critical_commanding: {self.critical_commanding}")
        # Number of distinct users (other than the sender) who must approve each critical command
        # Only accept whole numbers so values like 1.9 or "2oops" aren't silently truncated
        approvers = critical_cmd_approvers if critical_cmd_approvers is not None else 1
        if isinstance(approvers, str):
            approvers = approvers.strip()
        self.critical_cmd_approvers = None
        if (isinstance(approvers, int) and not isinstance(approvers, bool)) or (
            isinstance(approvers, str) and re.fullmatch(r"\d+", approvers)
        ):
            self.critical_cmd_approvers = int(approvers)
        if (
            self.critical_cmd_approvers is None
            or self.critical_cmd_approvers < 1
            or self.critical_cmd_approvers > self.MAX_CRITICAL_CMD_APPROVERS
        ):
            raise RuntimeError(
                f"Invalid value for critical_cmd_approvers: {critical_cmd_approvers} "
                f"(must be 1 to {self.MAX_CRITICAL_CMD_APPROVERS})"
            )
        self.shard = shard
        if self.shard is None:
            self.shard = 0
        # Scopes created before this setting existed are enabled
        self.enabled = not (enabled is False or str(enabled).lower() == "false")
        self.children = []

    def create(self, update: bool = False, force: bool = False, queued: bool = False) -> None:
        """Store the scope.

        Args:
            update: Whether this is an update to an existing scope.
            force: Store even if the scope already exists (or doesn't, for update).
            queued: Write through the queued store.

        Raises:
            RuntimeError: If the scope name is invalid or the DEFAULT scope is being disabled.
        """
        name = str(self.name)
        # Ensure there are no "." in the scope name - prevents gems accidentally becoming scope names
        if not re.fullmatch(r"[a-zA-Z0-9_-]+", name):
            raise RuntimeError(f"Invalid scope name: {name}")
        # Double underscore is the COSMOS separator used to build microservice and topic names
        if "__" in name:
            raise RuntimeError(f"Invalid scope name: {name} (double underscore not allowed)")
        # Microservice names start with the scope and Kubernetes names must start
        # with a letter. Scopes created before this was required can still be updated.
        if not update and not re.match(r"[a-zA-Z]", name):
            raise RuntimeError(f"Invalid scope name: {name} (must start with a letter)")
        # DEFAULT runs the cluster wide microservices (NOSCOPE logging, periodic, etc)
        if str(self.name).upper() == "DEFAULT" and not self.enabled:
            raise RuntimeError("DEFAULT scope cannot be disabled")
        super().create(update=update, force=force, queued=queued)

    def as_json(self) -> dict[str, Any]:
        """Encode the scope as JSON.

        Returns:
            The scope settings.
        """
        return {
            "name": self.name,
            "updated_at": self.updated_at,
            "text_log_cycle_time": self.text_log_cycle_time,
            "text_log_cycle_size": self.text_log_cycle_size,
            "text_log_retain_time": self.text_log_retain_time,
            "tool_log_retain_time": self.tool_log_retain_time,
            "cleanup_poll_time": self.cleanup_poll_time,
            "command_authority": self.command_authority,
            "critical_commanding": self.critical_commanding,
            "critical_cmd_approvers": self.critical_cmd_approvers,
            "shard": self.shard,
            "enabled": self.enabled,
        }
