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


from openc3.models.db_sharded_model import DbShardedModel
from openc3.models.model import Model
from openc3.utilities.db_shard_resolver import DbShardResolver


# Stores the status about an interface. This class also implements logic
# to handle status for a router since the functionality is identical
# (only difference is the Redis key used).
class InterfaceStatusModel(DbShardedModel, Model):
    INTERFACES_PRIMARY_KEY = "openc3_interface_status"
    ROUTERS_PRIMARY_KEY = "openc3_router_status"

    _db_shard_cache = {}

    @classmethod
    def _lookup_db_shard(cls, name: str, scope: str) -> int:
        """Look up db_shard from the corresponding InterfaceModel or RouterModel.

        Args:
            name: Interface or router name.
            scope: Scope name.

        Returns:
            The db_shard or 0 if the interface or router is unknown.
        """
        return DbShardResolver.lookup(cls._kind(), name, scope=scope) or 0

    @classmethod
    def _collect_db_shards(cls, scope: str) -> set[int]:
        """Collect all unique db_shard values from InterfaceModels or RouterModels.

        Args:
            scope: Scope name.

        Returns:
            The db_shards, always including 0.
        """
        return DbShardResolver.active_db_shards([DbShardResolver.model_key(cls._kind(), scope)])

    @classmethod
    def _kind(cls) -> str:
        """Return the DbShardResolver kind of the model this status is for.

        Returns:
            "interface" or "router".
        """
        return "interface" if cls._get_type() == "INTERFACESTATUS" else "router"

    # NOTE: The following three class methods are used by the ModelController
    # and are reimplemented to enable various Model class methods to work
    @classmethod
    def get(cls, name: str, scope: str):
        return cls._db_sharded_get(f"{scope}__{cls._get_key()}", name, scope)

    # Like get but returns default instead of None when no status exists
    @classmethod
    def get_or_default(cls, name: str, scope: str, default: dict | None = None):
        status = cls.get(name=name, scope=scope)
        if status is not None:
            return status
        return default if default is not None else {"state": "UNKNOWN"}

    @classmethod
    def names(cls, scope: str):
        return cls._db_sharded_names(f"{scope}__{cls._get_key()}", scope)

    @classmethod
    def all(cls, scope: str):
        return cls._db_sharded_all(f"{scope}__{cls._get_key()}", scope)

    # END NOTE

    # Helper method to return the correct type based on class name
    @classmethod
    def _get_type(cls):
        return cls.__name__.split("Model")[0].upper()

    # Helper method to return the correct primary key based on class name
    @classmethod
    def _get_key(cls):
        type_ = cls._get_type()
        match type_:
            case "INTERFACESTATUS":
                return InterfaceStatusModel.INTERFACES_PRIMARY_KEY
            case "ROUTERSTATUS":
                return InterfaceStatusModel.ROUTERS_PRIMARY_KEY
            case _:
                raise RuntimeError(f"Unknown type {type_} from class {cls.__name__}")

    def __init__(
        self,
        name,
        state,
        clients=0,
        txsize=0,
        rxsize=0,
        txbytes=0,
        rxbytes=0,
        txcnt=0,
        rxcnt=0,
        updated_at=None,
        plugin=None,
        scope=None,
    ):
        if self.__class__._get_type() == "INTERFACESTATUS":
            super().__init__(
                f"{scope}__{InterfaceStatusModel.INTERFACES_PRIMARY_KEY}",
                name=name,
                updated_at=updated_at,
                plugin=plugin,
                scope=scope,
            )
        else:
            super().__init__(
                f"{scope}__{InterfaceStatusModel.ROUTERS_PRIMARY_KEY}",
                name=name,
                updated_at=updated_at,
                plugin=plugin,
                scope=scope,
            )
        self.state = state
        self.clients = clients
        self.txsize = txsize
        self.rxsize = rxsize
        self.txbytes = txbytes
        self.rxbytes = rxbytes
        self.txcnt = txcnt
        self.rxcnt = rxcnt

    def create(self, update=False, force=False, queued=False):
        self._db_sharded_create(
            self.__class__._db_shard_for_name(self.name, self.scope, use_cache=True),
            update=update,
            force=force,
            queued=queued,
        )

    def destroy(self):
        self._db_sharded_destroy(self.__class__._db_shard_for_name(self.name, self.scope))

    def as_json(self):
        return {
            "name": self.name,
            "state": self.state,
            "clients": self.clients,
            "txsize": self.txsize,
            "rxsize": self.rxsize,
            "txbytes": self.txbytes,
            "rxbytes": self.rxbytes,
            "txcnt": self.txcnt,
            "rxcnt": self.rxcnt,
            "plugin": self.plugin,
            "updated_at": self.updated_at,
        }
