# Copyright 2026 OpenC3, Inc.
# All Rights Reserved.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
# See LICENSE.md for more details.

# This file may also be used under the terms of a commercial license
# if purchased from OpenC3, Inc.

"""
Shared QuestDB client for connection management, table creation, and data ingestion.
Used by both TsdbMicroservice (real-time) and MigrationMicroservice (historical data).
"""

import base64
import contextlib
import json
import math
import os
import re
import threading
import time
from datetime import datetime, timezone
from decimal import Decimal
from typing import TYPE_CHECKING, Any, NamedTuple

import numpy
import psycopg
from psycopg.rows import dict_row
from questdb import Protocol, QuestDBError, Sender, TimestampNanos


if TYPE_CHECKING:
    from openc3.api.api_types import ValueType


# Sentinel values for storing float special values (inf, -inf, nan) in QuestDB.
# QuestDB stores these as NULL, so we use sentinel values near float max instead.
# 64-bit double sentinels (for FLOAT 64-bit columns)
FLOAT64_POS_INF_SENTINEL = 1.7976931348623155e308
FLOAT64_NEG_INF_SENTINEL = -1.7976931348623155e308
FLOAT64_NAN_SENTINEL = -1.7976931348623153e308

# 32-bit float sentinels (for FLOAT 32-bit columns)
# These are the values to write; they'll be truncated to 32-bit precision on storage
FLOAT32_POS_INF_SENTINEL = 3.4028233e38
FLOAT32_NEG_INF_SENTINEL = -3.4028233e38
FLOAT32_NAN_SENTINEL = -3.4028231e38

# What we'll read back after 32-bit storage (for comparison on read)
FLOAT32_POS_INF_STORED = 3.4028232635611926e38
FLOAT32_NEG_INF_STORED = -3.4028232635611926e38
FLOAT32_NAN_STORED = -3.4028230607370965e38


def encode_float_special_values(value, bit_size=64):
    """
    Convert float special values (inf, -inf, nan) to sentinel values for QuestDB storage.

    Args:
        value: The float value to potentially encode
        bit_size: 32 for single precision, 64 for double precision

    Returns:
        The value with special values replaced by sentinels
    """
    if not isinstance(value, float):
        return value

    if bit_size == 32:
        if math.isinf(value):
            return FLOAT32_POS_INF_SENTINEL if value > 0 else FLOAT32_NEG_INF_SENTINEL
        if math.isnan(value):
            return FLOAT32_NAN_SENTINEL
    else:
        if math.isinf(value):
            return FLOAT64_POS_INF_SENTINEL if value > 0 else FLOAT64_NEG_INF_SENTINEL
        if math.isnan(value):
            return FLOAT64_NAN_SENTINEL

    return value


def decode_float_special_values(value):
    """
    Convert sentinel values back to float special values (inf, -inf, nan).

    Checks against both 32-bit and 64-bit sentinel values since we may not
    know the original column type at read time.

    Args:
        value: The float value to potentially decode

    Returns:
        The value with sentinels replaced by special values
    """
    if not isinstance(value, float):
        return value

    # Check 64-bit sentinels
    if value == FLOAT64_POS_INF_SENTINEL:
        return float("inf")
    if value == FLOAT64_NEG_INF_SENTINEL:
        return float("-inf")
    if value == FLOAT64_NAN_SENTINEL:
        return float("nan")

    # Check 32-bit sentinels (stored values after precision loss)
    if value == FLOAT32_POS_INF_STORED:
        return float("inf")
    if value == FLOAT32_NEG_INF_STORED:
        return float("-inf")
    if value == FLOAT32_NAN_STORED:
        return float("nan")

    return value


class TlmItem(NamedTuple):
    """A telemetry item to look up in the CVT or QuestDB.

    All fields are None for a placeholder representing an item which doesn't exist
    (get_tlm_available returns None for these). limits is "LIMITS" when the limits
    state should also be returned (only used by the QuestDB lookup).
    """

    target_name: str | None
    packet_name: str | None
    item_name: str | None
    value_type: str | None
    limits: str | None = None


class QuestDBClient:
    """
    QuestDB client for managing connections and data ingestion.

    Provides:
    - HTTP ILP connection for high-throughput writes
    - PostgreSQL connection for queries and DDL
    - Table creation from packet definitions
    - Value conversion and sanitization
    - Schema-safe ingestion with error handling
    """

    # Special timestamp items that are calculated from PACKET_TIMESECONDS/RECEIVED_TIMESECONDS columns
    # rather than stored as separate columns. PACKET_TIMESECONDS and RECEIVED_TIMESECONDS are stored
    # as timestamp_ns columns and need conversion to float seconds on read. The TIMEFORMATTED items
    # are derived from these timestamp columns.
    TIMESTAMP_ITEMS = {
        "PACKET_TIMEFORMATTED": {"source": "PACKET_TIMESECONDS", "format": "formatted"},
        "RECEIVED_TIMEFORMATTED": {
            "source": "RECEIVED_TIMESECONDS",
            "format": "formatted",
        },
    }

    # Stored timestamp items that are stored as timestamp_ns columns and need
    # conversion to float seconds on read. Distinguished from calculated items above.
    STORED_TIMESTAMP_ITEMS = frozenset(["PACKET_TIMESECONDS", "RECEIVED_TIMESECONDS"])

    # Class-level shared connections for query operations (per-db_shard singleton pattern)
    # { db_shard_number: psycopg_connection }
    _shared_conns = {}
    _shared_conns_mutex = threading.Lock()

    @staticmethod
    def hostname_for_db_shard(db_shard=0):
        """Resolve the hostname for a given db_shard number.

        If OPENC3_TSDB_HOSTNAME contains "SHARDNUM", it is replaced with the db_shard number.
        Otherwise, all db_shards connect to the same host (backward compatible).
        """
        hostname = os.environ.get("OPENC3_TSDB_HOSTNAME", "")
        return hostname.replace("SHARDNUM", str(db_shard))

    @staticmethod
    def _create_query_connection(db_shard=0, port=None, **extra_kwargs):
        """Create a new psycopg connection to QuestDB using standard env vars.

        Args:
            db_shard: DB_Shard number (default 0). Used to resolve hostname.
            port: Query port (default OPENC3_TSDB_QUERY_PORT)
            **extra_kwargs: Additional keyword arguments passed to psycopg.connect
                (e.g., autocommit=True, connect_timeout=2).

        Returns:
            A new psycopg connection.
        """
        return psycopg.connect(
            host=QuestDBClient.hostname_for_db_shard(db_shard),
            port=port or os.environ.get("OPENC3_TSDB_QUERY_PORT"),
            user=os.environ.get("OPENC3_TSDB_USERNAME"),
            password=os.environ.get("OPENC3_TSDB_PASSWORD"),
            dbname="qdb",
            **extra_kwargs,
        )

    @classmethod
    def connection(cls, db_shard=0):
        """Get or create a thread-safe shared psycopg connection for the given db_shard.

        Returns a shared singleton connection — callers should not close it.
        """
        with cls._shared_conns_mutex:
            conn = cls._shared_conns.get(db_shard)
            if conn is None:
                conn = cls._create_query_connection(db_shard=db_shard)
                cls._shared_conns[db_shard] = conn
            return conn

    @classmethod
    def disconnect(cls, db_shard=None):
        """Reset the shared connection(s). Used after errors.

        If db_shard is None, closes all db_shard connections. Otherwise closes only the specified db_shard.
        """
        with cls._shared_conns_mutex:
            if db_shard is None:
                for conn in cls._shared_conns.values():
                    with contextlib.suppress(Exception):
                        conn.close()
                cls._shared_conns = {}
            else:
                conn = cls._shared_conns.pop(db_shard, None)
                if conn is not None:
                    with contextlib.suppress(Exception):
                        conn.close()

    @classmethod
    def check_connection(cls, db_shard=0, port=None):
        """Health check — attempt to connect and immediately close.

        Returns True if successful, raises on failure.
        """
        conn = cls._create_query_connection(db_shard=db_shard, port=port, autocommit=True, connect_timeout=2)
        conn.close()
        return True

    # QuestDB name restrictions - characters that need to be replaced
    # See https://questdb.com/docs/reference/api/ilp/advanced-settings/#name-restrictions
    TABLE_NAME_INVALID_CHARS = r'[?,\'"\\/:)(+*%~]'
    # ILP protocol special characters that must be sanitized in column names
    COLUMN_NAME_INVALID_CHARS = r'[?\.,\'"\\/:)(+=\-*%~;!@#$^&]'

    @staticmethod
    def decode_value(value, data_type=None, array_size=None):
        """
        Decode a value retrieved from QuestDB back to its original Python type.

        QuestDB stores certain COSMOS types specially:
        - Arrays are JSON-encoded: "[1, 2, 3]" or '["a", "b"]'
        - Objects/Dicts are JSON-encoded: '{"key": "value"}'
        - Binary data (BLOCK) is base64-encoded
        - Large integers (≥64-bit) are stored as VARCHAR strings

        Args:
            value: The value to decode
            data_type: COSMOS data type (INT, UINT, FLOAT, STRING, BLOCK, DERIVED, etc.)
            array_size: If not None, indicates this is an array item

        Returns:
            The decoded value
        """
        # Handle Decimal values from legacy QuestDB DECIMAL columns
        # (pre-existing tables may still use DECIMAL; new tables use VARCHAR)
        if isinstance(value, Decimal):
            if data_type in ("INT", "UINT"):
                return int(value)
            return value

        # Decode float sentinel values back to inf/nan
        if isinstance(value, float):
            return decode_float_special_values(value)

        # Non-strings don't need decoding (already handled by psycopg type mapping)
        if not isinstance(value, str):
            return value

        # Handle based on data type if provided
        if data_type == "BLOCK":
            # Empty string should be empty bytes for BLOCK type
            if not value:
                return b""
            try:
                return base64.b64decode(value)
            except Exception:
                return value

        # Empty strings stay as empty strings (for non-BLOCK types)
        if not value:
            return value

        # Arrays are JSON-encoded
        if array_size is not None:
            try:
                return json.loads(value)
            except json.JSONDecodeError:
                return value

        # Integer values stored as VARCHAR strings (≥64-bit integers)
        if data_type in ("INT", "UINT"):
            try:
                return int(value)
            except (ValueError, OverflowError):
                return value

        # DERIVED items are JSON-encoded (could be any type)
        if data_type == "DERIVED":
            try:
                return json.loads(value)
            except json.JSONDecodeError:
                # Could be a plain string from DERIVED
                return value

        # No data_type provided - fall back to heuristic decoding
        if data_type is None:
            first_char = value[0]
            # Try JSON for arrays/objects
            if first_char == "[" or first_char == "{":
                try:
                    return json.loads(value)
                except json.JSONDecodeError:
                    pass
            # Try integer conversion for numeric strings
            elif (first_char == "-" or first_char.isdigit()) and value.lstrip("-").isdigit():
                try:
                    return int(value)
                except (ValueError, OverflowError):
                    pass

        # Return as-is (STRING type or unknown)
        return value

    # Rows buffered before write_row flushes. Each commit has a fixed cost
    # (adaptive commit mode flushes every WAL file of the commit to disk), so
    # fewer, larger commits ingest faster.
    DEFAULT_BATCH_SIZE = 5000
    # Values (columns) buffered before write_row flushes, whatever the row count.
    # Pending rows are kept in memory for replay, so this bounds memory for wide
    # packets (e.g. 250 rows of a 2000 item packet).
    DEFAULT_MAX_PENDING_VALUES = 500_000

    # Ingest protocols selectable with OPENC3_TSDB_INGEST_PROTOCOL. QWP over
    # WebSocket (ws/wss) is the default; ILP over HTTP (http/https) is kept as a
    # fallback. All of them use the HTTP port (OPENC3_TSDB_INGEST_PORT).
    INGEST_PROTOCOLS = {
        "ws": Protocol.Ws,
        "wss": Protocol.Wss,
        "http": Protocol.Http,
        "https": Protocol.Https,
    }
    QWP_PROTOCOLS = ("ws", "wss")
    DEFAULT_INGEST_PROTOCOL = "ws"
    # How long flush waits for QWP acknowledgements without any progress before
    # treating the server as unresponsive. ILP/HTTP has its own request timeouts.
    QWP_ACK_TIMEOUT_MS = 30_000

    def __init__(
        self,
        logger=None,
        name=None,
        batch_size=None,
        db_shard=0,
        ingest_port=None,
        query_port=None,
        max_pending_values=None,
    ):
        """
        Initialize QuestDB client.

        Args:
            logger: Optional logger instance. If not provided, uses print.
            name: Optional name for error messages (e.g., microservice name)
            batch_size: Number of rows to buffer before auto-flushing (default: DEFAULT_BATCH_SIZE)
            max_pending_values: Number of values (columns across all buffered rows) to buffer
                before auto-flushing (default: DEFAULT_MAX_PENDING_VALUES)
            db_shard: DB_Shard number (default 0). Used to resolve hostname via SHARDNUM replacement.
            ingest_port: ILP ingest port (default OPENC3_TSDB_INGEST_PORT)
            query_port: PostgreSQL query port (default OPENC3_TSDB_QUERY_PORT)
        """
        self.batch_size = batch_size or self.DEFAULT_BATCH_SIZE
        self.max_pending_values = max_pending_values or self.DEFAULT_MAX_PENDING_VALUES
        self.logger = logger
        self.name = name or "QuestDBClient"
        self.db_shard = db_shard
        self.ingest_port = ingest_port
        self.query_port = query_port
        self.ingest_protocol = self.ingest_protocol_from_env()
        self.ingest = None
        self.query = None
        # Track columns that need JSON serialization due to type conflicts or DERIVED type
        # Key is "table__column", value is True
        self.json_columns = {}
        # Track columns that are VARCHAR type (for ≥64-bit integers, state __C columns, etc.)
        # Non-string values must be converted to strings before ILP ingestion.
        # Key is "table__column", value is True
        self.varchar_columns = {}
        # Track FLOAT column bit sizes for proper inf/nan sentinel encoding
        # Key is "table__column", value is bit_size (32 or 64)
        self.float_bit_sizes = {}
        # Declared column types per table from create_table, used to send every
        # value of a column as the same type. QWP senders fix a column's type the
        # first time they see it and reject a value of another type afterwards.
        # Key is table_name, value is a dict of column_name -> canonical type (e.g. "DOUBLE")
        self.column_types = {}
        # Columns already warned about having non-integer values truncated
        self.truncation_warned = set()
        # Track pending rows for error recovery (cleared on successful flush)
        # Each entry is (table_name, columns_dict, timestamp_ns)
        self.pending_rows = []
        # Number of values in pending_rows, for max_pending_values
        self.pending_values = 0

    def _log_info(self, msg):
        if self.logger:
            self.logger.info(msg)
        else:
            print(f"INFO: {msg}")

    def _log_warn(self, msg):
        if self.logger:
            self.logger.warn(msg)
        else:
            print(f"WARN: {msg}")

    def _log_error(self, msg):
        if self.logger:
            self.logger.error(msg)
        else:
            print(f"ERROR: {msg}")

    def _get_connection_env(self, port_env_var, port=None):
        """Read and validate QuestDB connection environment variables.

        Args:
            port_env_var: Name of the port environment variable
            port: Port which overrides the port environment variable

        Returns:
            Tuple of (host, port, username, password)

        Raises:
            RuntimeError: If any required environment variable is missing
        """
        host = self.hostname_for_db_shard(self.db_shard)
        port = port or os.environ.get(port_env_var)
        username = os.environ.get("OPENC3_TSDB_USERNAME")
        password = os.environ.get("OPENC3_TSDB_PASSWORD")

        if not host:
            raise RuntimeError(f"{self.name} missing env var OPENC3_TSDB_HOSTNAME")
        if not port:
            raise RuntimeError(f"{self.name} missing env var {port_env_var}")
        if not username:
            raise RuntimeError(f"{self.name} missing env var OPENC3_TSDB_USERNAME")
        if not password:
            raise RuntimeError(f"{self.name} missing env var OPENC3_TSDB_PASSWORD")

        return host, int(port), username, password

    @classmethod
    def ingest_protocol_from_env(cls):
        """Ingest protocol name from OPENC3_TSDB_INGEST_PROTOCOL (default ws).

        Raises:
            RuntimeError: If the protocol is not one of INGEST_PROTOCOLS
        """
        protocol = os.environ.get("OPENC3_TSDB_INGEST_PROTOCOL") or cls.DEFAULT_INGEST_PROTOCOL
        protocol = protocol.strip().lower()
        if protocol not in cls.INGEST_PROTOCOLS:
            raise RuntimeError(
                f"Invalid OPENC3_TSDB_INGEST_PROTOCOL '{protocol}', must be one of {', '.join(cls.INGEST_PROTOCOLS)}"
            )
        return protocol

    @property
    def is_qwp(self):
        """True when ingesting over QWP (QuestDB Wire Protocol) rather than ILP."""
        return self.ingest_protocol in self.QWP_PROTOCOLS

    def connect_ingest(self):
        """
        Establish the ingest connection (QWP over WebSocket by default, see
        OPENC3_TSDB_INGEST_PROTOCOL).

        Raises:
            RuntimeError: If required environment variables are missing
            ConnectionError: If connection fails
        """
        host, port, username, password = self._get_connection_env("OPENC3_TSDB_INGEST_PORT", self.ingest_port)

        try:
            self._close_ingest()
            # Flushing is driven by write_row (batch_size) and the caller's flush
            # period, so turn off the sender's row and time based auto flush (QWP
            # would otherwise flush every 600 rows). QWP keeps its byte based auto
            # flush: a QWP frame is capped by the server (about 2 MB by default)
            # and a larger flush is refused, which wide packets can exceed. flush()
            # still waits for every frame, and pending_rows covers them all.
            auto_flush: dict[str, Any]
            if self.is_qwp:
                auto_flush = {"auto_flush_rows": False, "auto_flush_interval": False}
            else:
                auto_flush = {"auto_flush": False}
            self.ingest = Sender(
                self.INGEST_PROTOCOLS[self.ingest_protocol],
                host,
                port,
                username=username,
                password=password,
                **auto_flush,
            )
            self.ingest.establish()
        except Exception as e:
            raise ConnectionError(f"Failed to connect to QuestDB: {e}") from e

    def _close_ingest(self):
        """Close the ingest sender, if any, sending anything still buffered.

        A sender that hit a server rejection refuses to flush (QWP refuses
        every later call), so fall back to closing without flushing. The
        rejected rows are still in pending_rows for the caller to replay.
        """
        if self.ingest:
            try:
                self.ingest.close()
            except Exception:
                with contextlib.suppress(Exception):
                    self.ingest.close(flush=False)
            self.ingest = None

    def connect_query(self):
        """
        Establish PostgreSQL connection for queries and DDL.

        Raises:
            ConnectionError: If connection fails
        """
        try:
            if self.query:
                self.query.close()

            self.query = self._create_query_connection(db_shard=self.db_shard, port=self.query_port, autocommit=True)
        except Exception as e:
            raise ConnectionError(f"Failed to connect to QuestDB: {e}") from e

    def close(self):
        """Close all connections."""
        if self.ingest:
            # Normal shutdown: send whatever is still buffered
            with contextlib.suppress(Exception):
                self.ingest.close()
            self.ingest = None
        if self.query:
            with contextlib.suppress(Exception):
                self.query.close()
            self.query = None

    def _get_column_type_from_conversion(self, table_name, column_name, converted_type, converted_bit_size):
        """
        Determine the QuestDB column type based on a read_conversion's converted_type and converted_bit_size.

        Args:
            table_name: Table name for tracking column metadata
            column_name: Column name for tracking column metadata
            converted_type: The converted_type from read_conversion (FLOAT, INT, UINT, TIME, STRING, BLOCK, etc.)
            converted_bit_size: The converted_bit_size from read_conversion

        Returns:
            Tuple of (column_type_sql, needs_json) where:
                - column_type_sql is the QuestDB column type string (e.g., "float", "double", "varchar")
                - needs_json is True if the column should be JSON-serialized
        """
        if converted_type == "FLOAT":
            if converted_bit_size == 32:
                self.float_bit_sizes[f"{table_name}__{column_name}"] = 32
                return "float", False
            else:
                self.float_bit_sizes[f"{table_name}__{column_name}"] = 64
                return "double", False
        elif converted_type in ("INT", "UINT"):
            if converted_bit_size < 32:
                return "int", False
            elif converted_bit_size < 64:
                return "long", False
            else:
                # ≥64-bit integers stored as VARCHAR to avoid LONG NULL sentinel
                # (0x8000000000000000) and DECIMAL limitations
                self.varchar_columns[f"{table_name}__{column_name}"] = True
                return "varchar", False
        elif converted_type == "TIME" or converted_type == "STRING":
            return "varchar", False
        elif converted_type == "BLOCK":
            # BLOCK type is base64 encoded, not JSON
            return "varchar", False
        else:
            # Unknown converted_type - fall back to JSON serialization
            return "varchar", True

    @staticmethod
    def find_item_def(packet_def, item_name):
        """Find an item definition within a packet definition by name.

        Args:
            packet_def: Packet definition dict from TargetModel.packet, or None
            item_name: Item name to find

        Returns:
            Item definition dict, or None if not found
        """
        if not packet_def:
            return None
        for item in packet_def.get("items", []):
            if item.get("name") == item_name:
                return item
        return None

    @staticmethod
    def resolve_item_type(item_def, value_type):
        """Resolve the data_type and array_size for a QuestDB column based on
        the item definition and requested value type.

        Args:
            item_def: Item definition dict from packet definition, or None
            value_type: One of 'RAW', 'CONVERTED', 'FORMATTED', 'WITH_UNITS'

        Returns:
            dict with 'data_type' and 'array_size' keys
        """
        if value_type in ("FORMATTED", "WITH_UNITS"):
            return {"data_type": "STRING", "array_size": None}
        elif value_type == "CONVERTED":
            if item_def:
                rc = item_def.get("read_conversion")
                if rc and rc.get("converted_type"):
                    return {
                        "data_type": rc.get("converted_type"),
                        "array_size": item_def.get("array_size"),
                    }
                elif item_def.get("states"):
                    return {"data_type": "STRING", "array_size": None}
                else:
                    return {
                        "data_type": item_def.get("data_type"),
                        "array_size": item_def.get("array_size"),
                    }
            else:
                return {"data_type": None, "array_size": None}
        else:  # RAW or default
            if item_def:
                return {
                    "data_type": item_def.get("data_type"),
                    "array_size": item_def.get("array_size"),
                }
            else:
                return {"data_type": None, "array_size": None}

    @classmethod
    def query_with_retry(
        cls,
        query: str,
        params: list[Any] | tuple[Any, ...] | None = None,
        max_retries: int = 5,
        label: str | None = None,
        db_shard: int = 0,
    ) -> list[dict[str, Any]]:
        """Execute a SQL query, reconnecting and retrying on connection errors.

        Only connection errors are retried. An error in the query itself, such as an
        unknown column, fails the same way every time so it is raised without retrying.

        Args:
            query: SQL query string
            params: Query parameters (list/tuple), or None
            max_retries: Maximum number of retry attempts (default 5)
            label: Optional label for log messages
            db_shard: DB_Shard number to query (default 0)

        Returns:
            List of result rows (dicts)

        Raises:
            RuntimeError: On a query error, or a connection error after exhausting retries
        """
        from openc3.utilities.logger import Logger

        retry_count = 0
        label_str = f" ({label})" if label else ""
        while True:
            try:
                conn = cls.connection(db_shard=db_shard)
                with conn.cursor(binary=True, row_factory=dict_row) as cursor:
                    cursor.execute(query, params or None)
                    return cursor.fetchall()
            except (*cls._CONNECTION_ERROR_TYPES, OSError) as e:
                # Disconnect first so a broken connection isn't left behind when retries run out
                cls.disconnect(db_shard=db_shard)
                retry_count += 1
                if retry_count >= max_retries:
                    raise RuntimeError(f"Error querying TSDB{label_str}: {e!s}") from e
                Logger.warn(f"TSDB{label_str}: Retrying due to error: {e!s}")
                Logger.warn(f"TSDB{label_str}: Last query: {query}")
                time.sleep(0.1)
            except psycopg.Error as e:
                # The connection isn't autocommit, so a query error leaves it in a failed
                # transaction that rejects every later query. Disconnect to reset it.
                cls.disconnect(db_shard=db_shard)
                raise RuntimeError(f"Error querying TSDB{label_str}: {e!s}") from e

    @classmethod
    def table_names(cls, db_shard: int = 0) -> set[str] | None:
        """Return the names of all tables in a single query. Used to avoid querying
        (and failing on) tables that were never created, e.g. commands that have
        never been sent, which is the common case for targets with thousands of packets.
        QuestDB table names are case insensitive so the names are upcased.

        Args:
            db_shard: DB_Shard number to query (default 0)

        Returns:
            Set of upcased table names, or None if they cannot be queried
        """
        try:
            rows = cls.query_with_retry(
                "SELECT table_name FROM tables()", max_retries=1, label="table names", db_shard=db_shard
            )
        except Exception:
            return None
        return {str(row["table_name"]).upper() for row in rows}

    @staticmethod
    def nsec_to_utc_time(nsec):
        """Convert a nanosecond integer timestamp to a UTC datetime.

        Args:
            nsec: Nanoseconds since epoch

        Returns:
            UTC-aware datetime or None
        """
        if nsec is None:
            return None
        seconds = nsec / 1_000_000_000
        remainder_ns = nsec % 1_000_000_000
        microseconds = remainder_ns / 1000
        return datetime.fromtimestamp(seconds, tz=timezone.utc).replace(microsecond=int(microseconds))

    @staticmethod
    def coerce_to_utc(value):
        """Coerce a value from QuestDB into a UTC datetime.

        Handles datetime, float (unix seconds), int (nanoseconds), and string timestamps.

        Args:
            value: Timestamp value in any supported format

        Returns:
            UTC-aware datetime or None
        """
        if value is None:
            return None
        if isinstance(value, datetime):
            if value.tzinfo is None:
                return value.replace(tzinfo=timezone.utc)
            return value.astimezone(timezone.utc)
        elif isinstance(value, float):
            return datetime.fromtimestamp(value, tz=timezone.utc)
        elif isinstance(value, int):
            return QuestDBClient.nsec_to_utc_time(value)
        elif isinstance(value, str):
            from datetime import datetime as dt

            parsed = dt.fromisoformat(value.replace("Z", "+00:00"))
            return parsed.astimezone(timezone.utc)
        else:
            # Assume PG timestamp-like object
            return QuestDBClient.pg_timestamp_to_utc(value)

    # QuestDB column types that can be aggregated with min/max/avg/stddev. Used by reduced
    # queries to decide whether a converted (__C) column is numeric or must fall back to the
    # raw column (e.g. states stored as VARCHAR).
    NUMERIC_COLUMN_TYPES = frozenset({"BYTE", "SHORT", "INT", "LONG", "FLOAT", "DOUBLE"})

    @staticmethod
    def numeric_column_type(column_type):
        """Return True if the given QuestDB column type can be numerically aggregated.

        Args:
            column_type: QuestDB column type (e.g. 'DOUBLE', 'VARCHAR'), or None

        Returns:
            True if the type can be aggregated with min/max/avg/stddev
        """
        return column_type is not None and str(column_type).upper() in QuestDBClient.NUMERIC_COLUMN_TYPES

    @staticmethod
    def column_suffix_for_value_type(value_type):
        """Return the QuestDB column suffix for a given value type.

        Args:
            value_type: One of 'RAW', 'CONVERTED', 'FORMATTED', 'WITH_UNITS'

        Returns:
            Column suffix ('__C', '__F', or '')
        """
        return {"FORMATTED": "__F", "WITH_UNITS": "__F", "CONVERTED": "__C"}.get(value_type, "")

    @staticmethod
    def value_type_for_column_suffix(column_name):
        """Determine the value type from a QuestDB column name's suffix.

        Args:
            column_name: Column name possibly ending in __C, __F, __L

        Returns:
            One of 'FORMATTED', 'CONVERTED', 'RAW'
        """
        if column_name.endswith("__F"):
            return "FORMATTED"
        elif column_name.endswith("__C"):
            return "CONVERTED"
        else:
            return "RAW"

    @staticmethod
    def fetch_packet_def(target_name, packet_name, type="TLM", scope="DEFAULT"):
        """Fetch a packet definition from TargetModel, returning None if not found.

        Args:
            target_name: Target name
            packet_name: Packet name
            type: 'CMD' or 'TLM' (default 'TLM')
            scope: Scope name

        Returns:
            Packet definition dict or None
        """
        from openc3.models.target_model import TargetModel

        try:
            return TargetModel.packet(target_name, packet_name, type=type, scope=scope)
        except RuntimeError:
            return None

    @classmethod
    def build_item_defs_map(cls, packet_def):
        """Build a dict mapping sanitized column names to item definitions.

        Args:
            packet_def: Packet definition dict from TargetModel.packet, or None

        Returns:
            dict of {sanitized_column_name: item_def_dict}
        """
        result = {}
        if not packet_def:
            return result
        for item in packet_def.get("items", []):
            result[cls.sanitize_column_name(item["name"])] = item
        return result

    @staticmethod
    def reduced_aggregate(column: str, reduced_type: str, column_type: str | None) -> str:
        """Build an aggregate that returns NULL for encoded non-finite samples.

        Args:
            column: Sanitized column name.
            reduced_type: MIN, MAX, AVG or STDDEV.
            column_type: QuestDB column type, or None if unknown.

        Returns:
            SQL aggregate expression.
        """
        aggregate = f'{reduced_type.lower()}("{column}")'
        column_type = str(column_type).upper() if column_type else None
        if column_type and column_type not in ("FLOAT", "DOUBLE"):
            return aggregate

        # DOUBLE columns can also contain widened FLOAT sentinels.
        sentinels = [FLOAT32_POS_INF_STORED, FLOAT32_NEG_INF_STORED, FLOAT32_NAN_STORED]
        if column_type != "FLOAT":
            sentinels += [FLOAT64_POS_INF_SENTINEL, FLOAT64_NEG_INF_SENTINEL, FLOAT64_NAN_SENTINEL]
        predicate = f'CAST("{column}" AS DOUBLE) IN ({", ".join(map(str, sentinels))})'
        return f"CASE WHEN bool_or({predicate}) THEN NULL ELSE {aggregate} END"

    @staticmethod
    def build_aggregation_selects(
        safe_item_name: str,
        value_type: "ValueType",
        item_name: str | None = None,
        existing_columns: dict[str, str] | None = None,
    ) -> tuple[list[str], dict[str, list[str]]]:
        """Build aggregation SELECT columns (min/max/avg/stddev) for a single item.

        Args:
            safe_item_name: Sanitized column name
            value_type: 'RAW' or 'CONVERTED'
            item_name: Original (unsanitized) item name for mapping values.
                Defaults to safe_item_name if not provided.
            existing_columns: Optional dict mapping column name to QuestDB column type for the
                table. When provided and a converted (__C) column is absent or non-numeric
                (e.g. a states column stored as VARCHAR), CONVERTED aggregation falls back to
                the raw column (mirrors the non-reduced read path). Column types also
                determine which non-finite sentinel values need to be checked.

        Returns:
            A pair of SELECT fragments and a mapping of result aliases to
            [item_name, reduced_type, value_type].
        """
        if item_name is None:
            item_name = safe_item_name
        selects = []
        mapping = {}
        if value_type == "RAW":
            col = safe_item_name
            for suffix, reduced_type in [("N", "MIN"), ("X", "MAX"), ("A", "AVG"), ("S", "STDDEV")]:
                alias_name = f"{safe_item_name}__{suffix}"
                aggregate = QuestDBClient.reduced_aggregate(col, reduced_type, (existing_columns or {}).get(col))
                selects.append(f'{aggregate} as "{alias_name}"')
                mapping[alias_name] = [item_name, reduced_type, "RAW"]
        elif value_type == "CONVERTED":
            # The converted (__C) column only exists, and is only numerically aggregatable, when
            # the item has a numeric conversion. When it is absent (e.g. an item with only a
            # format string) or non-numeric (e.g. a states column stored as VARCHAR), aggregate
            # the raw column instead.
            col = f"{safe_item_name}__C"
            if existing_columns is not None and not QuestDBClient.numeric_column_type(existing_columns.get(col)):
                col = safe_item_name
            for suffix, reduced_type in [("CN", "MIN"), ("CX", "MAX"), ("CA", "AVG"), ("CS", "STDDEV")]:
                alias_name = f"{safe_item_name}__{suffix}"
                aggregate = QuestDBClient.reduced_aggregate(col, reduced_type, (existing_columns or {}).get(col))
                selects.append(f'{aggregate} as "{alias_name}"')
                mapping[alias_name] = [item_name, reduced_type, "CONVERTED"]
        return selects, mapping

    @classmethod
    def add_timestamp_entries(cls, entry, timestamp_ns, prefix):
        """Add TIMESECONDS and TIMEFORMATTED entries to a dict from a nanosecond timestamp.

        Args:
            entry: Entry dict to populate
            timestamp_ns: Nanoseconds since epoch
            prefix: 'PACKET' or 'RECEIVED'
        """
        if timestamp_ns is None:
            return
        utc_time = cls.nsec_to_utc_time(timestamp_ns)
        entry[f"{prefix}_TIMESECONDS"] = cls.format_timestamp(utc_time, "seconds")
        entry[f"{prefix}_TIMEFORMATTED"] = cls.format_timestamp(utc_time, "formatted")

    @classmethod
    def db_shard_for_target(cls, target_name, scope="DEFAULT"):
        """Look up the db_shard number for a target (cached). None target_name returns db_shard 0."""
        from openc3.utilities.store import Store

        return Store.db_shard_for_target(target_name, scope=scope)

    @classmethod
    def tlm_packets_with_tables(cls, packets, scope="DEFAULT"):
        """Return the telemetry packets which have a table. The TSDB microservice only
        creates tables for its initial packets so a packet added later has no table
        until it's received. If the table names can't be fetched assume they all exist.

        Args:
            packets: Iterable of (target_name, packet_name) pairs
            scope: Scope name

        Returns:
            Set of the (target_name, packet_name) pairs which have a table
        """
        by_db_shard = {}
        for target_name, packet_name in packets:
            db_shard = cls.db_shard_for_target(target_name, scope=scope)
            by_db_shard.setdefault(db_shard, []).append((target_name, packet_name))
        existing = set()
        for db_shard, shard_packets in by_db_shard.items():
            names = cls.table_names(db_shard=db_shard)
            for target_name, packet_name in shard_packets:
                table_name, _ = cls.sanitize_table_name(target_name, packet_name, scope=scope)
                if names is None or table_name.upper() in names:
                    existing.add((target_name, packet_name))
        return existing

    @classmethod
    def tsdb_lookup(
        cls,
        items: list[Any],
        start_time: str,
        end_time: str | None = None,
        scope: str = "DEFAULT",
        flatten: bool = True,
    ) -> list[Any] | dict[Any, Any]:
        """Query historical telemetry data from QuestDB for a list of items.

        Builds the SQL query, executes it, and decodes all results.
        Supports cross-db_shard queries by grouping items by db_shard, executing
        separate queries per db_shard, and aligning the results by packet time.

        Args:
            items: List of TlmItem (or [target_name, packet_name, item_name, value_type, limits]).
                item_name may be None to indicate a placeholder (non-existent item).
            start_time: Start timestamp for the query
            end_time: End timestamp, or None for "latest single row"
            scope: Scope name
            flatten: Whether a single row result is returned as a flat array

        Returns:
            Array of [value, limits_state] pairs per row, or {} if no results.
            Single-row results return a flat array (unless flatten is False); multi-row results
            return array of arrays.

        Raises:
            RuntimeError: If a packet or item doesn't exist, or the query fails
        """
        items = [TlmItem(*item) for item in items]

        # Every item is a placeholder for an item which doesn't exist, so there's
        # nothing to query. Return a single row of None values, one per item.
        if all(item.item_name is None for item in items):
            row = [[None, None] for _ in items]
            return row if flatten else [row]

        # Group items by db_shard number while preserving their original positions
        db_shard_groups = {}  # db_shard => {"positions": [], "items": []}
        for pos, item in enumerate(items):
            db_shard = cls.db_shard_for_target(item.target_name, scope=scope)
            group = db_shard_groups.setdefault(db_shard, {"positions": [], "items": []})
            group["positions"].append(pos)
            group["items"].append(item)

        # Single-db_shard fast path (most common case)
        if len(db_shard_groups) == 1:
            db_shard, group = next(iter(db_shard_groups.items()))
            return cls._tsdb_lookup_single_db_shard(
                group["items"],
                start_time=start_time,
                end_time=end_time,
                scope=scope,
                db_shard=db_shard,
                flatten=flatten,
            )

        # Cross-db_shard: a single query can't ASOF JOIN tables on different QuestDBs
        return cls._tsdb_lookup_db_shards(
            items, db_shard_groups, start_time=start_time, end_time=end_time, scope=scope, flatten=flatten
        )

    @classmethod
    def _tsdb_lookup_db_shards(cls, items, db_shard_groups, start_time, end_time, scope, flatten=True):
        """Cross-db_shard lookup which matches the rows of a single db_shard ASOF JOIN.
        The packet of the first item drives the rows (like T0 in a single db_shard query) so
        its db_shard is queried as usual. Every packet on another db_shard is queried on its
        own and aligned to each driving row's packet time, using its last row at or before
        that time (like ASOF JOIN). Each packet is aligned independently and includes its
        last row before start_time, so its value carries forward like it would in ASOF JOIN.
        """
        first = next(item for item in items if item.item_name is not None)
        driver = cls.db_shard_for_target(first.target_name, scope=scope)
        driver_rows = cls._tsdb_lookup_single_db_shard(
            db_shard_groups[driver]["items"],
            start_time=start_time,
            end_time=end_time,
            scope=scope,
            db_shard=driver,
            flatten=False,
            with_time=True,
        )
        if not driver_rows:
            return {}
        # The packet time in nanoseconds is the last value of each row
        times = [row[-1][0] for row in driver_rows]

        merged = [[[None, None] for _ in items] for _ in driver_rows]
        for row_num, driver_row in enumerate(driver_rows):
            for db_shard_idx, orig_pos in enumerate(db_shard_groups[driver]["positions"]):
                if driver_row[db_shard_idx]:
                    merged[row_num][orig_pos] = driver_row[db_shard_idx]

        for db_shard, group in db_shard_groups.items():
            if db_shard == driver:
                continue
            # Group the items by packet, leaving placeholders as Nones
            packets = {}  # (target_name, packet_name) => {"positions": [], "items": []}
            for orig_pos, item in zip(group["positions"], group["items"], strict=True):
                if item.item_name is None:
                    continue
                packet = packets.setdefault((item.target_name, item.packet_name), {"positions": [], "items": []})
                packet["positions"].append(orig_pos)
                packet["items"].append(item)

            for packet in packets.values():
                rows = cls._tsdb_lookup_packet_rows(
                    packet["items"], times, start_time=start_time, end_time=end_time, scope=scope, db_shard=db_shard
                )
                index = -1  # Index of the last packet row at or before the driving row
                for row_num, driver_time in enumerate(times):
                    while index + 1 < len(rows) and rows[index + 1][-1][0] <= driver_time:
                        index += 1
                    if index < 0:
                        continue
                    for packet_idx, orig_pos in enumerate(packet["positions"]):
                        if rows[index][packet_idx]:
                            merged[row_num][orig_pos] = rows[index][packet_idx]

        # Match the single db_shard behavior of returning a flat array for a single row
        if flatten and len(merged) == 1:
            return merged[0]
        return merged

    @classmethod
    def _tsdb_lookup_packet_rows(
        cls,
        items: list[TlmItem],
        times: list[int],
        start_time: str,
        end_time: str | None,
        scope: str,
        db_shard: int,
    ) -> list[Any]:
        """Query the rows of a single packet needed to align it to the driving row times.

        Args:
            items: Items to look up, all in the same packet
            times: Packet times in nanoseconds of the driving rows
            start_time: Start timestamp for the query
            end_time: End timestamp, or None for a single driving row before start_time
            scope: Scope name
            db_shard: DB_Shard number to query

        Returns:
            Rows of [value, limits_state] pairs, each ending with its packet time in nanoseconds

        Raises:
            RuntimeError: If a packet or item doesn't exist, or the query fails
        """
        queries: list[dict[str, Any]]
        if end_time:
            # The last row before start_time followed by the rows in the range
            queries = [{"start_time": start_time}, {"start_time": start_time, "end_time": end_time}]
        else:
            # The single driving row is before start_time so get the last row at or before it
            queries = [{"start_time": cls.nsec_to_iso(times[0]), "inclusive": True}]
        rows = []
        for query in queries:
            result = cls._tsdb_lookup_single_db_shard(
                items, scope=scope, db_shard=db_shard, flatten=False, with_time=True, **query
            )
            if result:
                rows.extend(result)
        return rows

    @staticmethod
    def nsec_to_iso(nsec):
        """Convert a nanosecond integer timestamp to an ISO 8601 string with nanosecond precision"""
        return time.strftime("%Y-%m-%dT%H:%M:%S", time.gmtime(nsec // 1_000_000_000)) + f".{nsec % 1_000_000_000:09d}Z"

    @classmethod
    def _tsdb_lookup_single_db_shard(
        cls,
        items: list[TlmItem],
        start_time: str,
        end_time: str | None = None,
        scope: str = "DEFAULT",
        db_shard: int = 0,
        flatten: bool = True,
        inclusive: bool = False,
        with_time: bool = False,
    ) -> list[Any] | dict[Any, Any]:
        """Execute a tsdb_lookup query against a single db_shard.

        This contains the ASOF JOIN logic for items all on the same QuestDB instance.

        Args:
            items: Items to look up, all on this db_shard. item_name may be None for a placeholder.
            start_time: Start timestamp for the query
            end_time: End timestamp, or None for the last row before start_time
            scope: Scope name
            db_shard: DB_Shard number to query
            flatten: Whether a single row result is returned as a flat array rather than a list of rows
            inclusive: Whether a query without an end_time returns the last row at or before start_time
            with_time: Whether each row ends with its packet time in nanoseconds

        Returns:
            Array of [value, limits_state] pairs per row, or {} if no results

        Raises:
            RuntimeError: If a packet or item doesn't exist, or the query fails
        """
        tables = {}
        names = []
        nil_count = 0
        packet_cache = {}
        item_types = {}
        calculated_items = {}
        needed_timestamps = {}
        current_position = 0
        # Columns with the same name in different tables come back renamed by QuestDB
        # (e.g. VALUE and VALUE_2) so alias every column and map it back when decoding
        aliases = {}

        def add_column(col_name):
            alias_name = f"__col{len(aliases)}"
            aliases[alias_name] = col_name
            names.append(f'"{col_name}" as {alias_name}')

        for item in items:
            target_name, packet_name, item_name, value_type, limits = item
            if item_name is None:
                names.append(f"PACKET_TIMESECONDS as __nil{nil_count}")
                nil_count += 1
                current_position += 1
                continue

            cache_key = (target_name, packet_name)
            if cache_key not in packet_cache:
                packet_cache[cache_key] = cls.fetch_packet_def(target_name, packet_name, scope=scope)

            packet_def = packet_cache[cache_key]
            # Check the definitions since QuestDB rejects an unknown table or column with an SQL error.
            # Check the packet before the timestamp items since they need its table too.
            if packet_def is None:
                raise RuntimeError(f"Packet '{target_name} {packet_name}' does not exist")

            table_name, _ = cls.sanitize_table_name(target_name, packet_name, scope=scope)
            tables[table_name] = 1
            index = list(tables.keys()).index(table_name)

            if item_name in cls.STORED_TIMESTAMP_ITEMS:
                add_column(f"T{index}.{item_name}")
                current_position += 1
                continue

            if item_name in cls.TIMESTAMP_ITEMS:
                ts_info = cls.TIMESTAMP_ITEMS[item_name]
                calculated_items[current_position] = {
                    "source": ts_info["source"],
                    "format": ts_info["format"],
                    "table_index": index,
                }
                if index not in needed_timestamps:
                    needed_timestamps[index] = set()
                needed_timestamps[index].add(ts_info["source"])
                current_position += 1
                continue

            safe_item_name = cls.sanitize_column_name(item_name)
            item_def = cls.find_item_def(packet_def, item_name)
            if item_def is None:
                raise RuntimeError(f"Item '{target_name} {packet_name} {item_name}' does not exist")

            suffix = cls.column_suffix_for_value_type(value_type)
            col_name = f"T{index}.{safe_item_name}{suffix}"
            add_column(col_name)
            item_types[col_name] = cls.resolve_item_type(item_def, value_type)

            current_position += 1
            if limits:
                add_column(f"T{index}.{safe_item_name}__L")

        # Every item in this db_shard is a placeholder so there's no table to query.
        # Return no results and let tsdb_lookup fill these positions with [None, None]
        # when it merges the db_shards (an all placeholder lookup returns before this)
        if not tables:
            return {}

        # Add needed timestamp columns to the SELECT for calculated items
        for table_index, ts_columns in needed_timestamps.items():
            for ts_col in ts_columns:
                names.append(f"T{table_index}.{ts_col} as T{table_index}___ts_{ts_col}")
        if with_time:
            names.append("cast(T0.PACKET_TIMESECONDS as long) as __time")

        # Build the SQL query
        query = f"SELECT {', '.join(names)} FROM "
        for index, (table_name, _) in enumerate(tables.items()):
            if index == 0:
                query += f'"{table_name}" as T{index} '
            else:
                query += f'ASOF JOIN "{table_name}" as T{index} '

        query_params = []
        if start_time and not end_time:
            query += f"WHERE T0.PACKET_TIMESECONDS {'<=' if inclusive else '<'} %s LIMIT -1"
            query_params.append(start_time)
        elif start_time and end_time:
            query += "WHERE T0.PACKET_TIMESECONDS >= %s AND T0.PACKET_TIMESECONDS < %s"
            query_params.append(start_time)
            query_params.append(end_time)

        result = cls.query_with_retry(query, params=query_params or None, label="tsdb_lookup", db_shard=db_shard)

        if not result:
            return {}

        data = []
        for row_index, row in enumerate(result):
            data.append([])
            col_index = 0
            row_timestamps = {}
            for result_name, col_value in row.items():
                col_name = aliases.get(result_name, result_name)
                if "__L" in col_name:
                    if col_index > 0:
                        data[row_index][col_index - 1] = [
                            data[row_index][col_index - 1][0],
                            col_value,
                        ]
                elif col_name.startswith("__nil"):
                    data[row_index].append([None, None])
                    col_index += 1
                elif col_name == "__time":
                    data[row_index].append([int(col_value), None])
                    col_index += 1
                elif re.match(r"^T(\d+)___ts_(.+)$", col_name):
                    match = re.match(r"^T(\d+)___ts_(.+)$", col_name)
                    table_idx = int(match.group(1))
                    ts_source = match.group(2)
                    row_timestamps[f"T{table_idx}.{ts_source}"] = col_value
                elif (
                    col_name.endswith(".PACKET_TIMESECONDS")
                    or col_name.endswith(".RECEIVED_TIMESECONDS")
                    or col_name in ("PACKET_TIMESECONDS", "RECEIVED_TIMESECONDS")
                ):
                    ts_utc = cls.coerce_to_utc(col_value)
                    seconds_value = cls.format_timestamp(ts_utc, "seconds")
                    data[row_index].append([seconds_value, None])
                    col_index += 1
                    if "." in col_name:
                        row_timestamps[col_name] = col_value
                    else:
                        row_timestamps[f"T0.{col_name}"] = col_value
                else:
                    type_info = item_types.get(col_name, {})
                    if not type_info:
                        for prefix in [f"T{i}." for i in range(len(tables))]:
                            prefixed_name = prefix + col_name
                            type_info = item_types.get(prefixed_name, {})
                            if type_info:
                                break
                    decoded_value = cls.decode_value(
                        col_value,
                        data_type=type_info.get("data_type"),
                        array_size=type_info.get("array_size"),
                    )
                    data[row_index].append([decoded_value, None])
                    col_index += 1

            for position in sorted(calculated_items.keys()):
                calc_info = calculated_items[position]
                ts_key = f"T{calc_info['table_index']}.{calc_info['source']}"
                ts_value = row_timestamps.get(ts_key)
                ts_utc = cls.coerce_to_utc(ts_value)
                calculated_value = cls.format_timestamp(ts_utc, calc_info["format"])
                data[row_index].insert(position, [calculated_value, None])

        if flatten and len(result) == 1:
            data = data[0]
        return data

    @classmethod
    def sanitize_table_name(cls, target_name, packet_name, cmd_or_tlm="TLM", scope="DEFAULT"):
        """
        Create a valid QuestDB table name from target and packet names.

        Args:
            target_name: Target name
            packet_name: Packet name
            cmd_or_tlm: "CMD" or "TLM" prefix (default "TLM")
            scope: Scope name (default "DEFAULT")

        Returns:
            Tuple of (sanitized_table_name, original_table_name)
        """
        orig_table_name = f"{scope}__{cmd_or_tlm}__{target_name}__{packet_name}"
        table_name = re.sub(cls.TABLE_NAME_INVALID_CHARS, "_", orig_table_name)
        return table_name, orig_table_name

    @classmethod
    def sanitize_column_name(cls, item_name):
        """
        Create a valid QuestDB column name from an item name.

        Args:
            item_name: Original item name

        Returns:
            Sanitized column name
        """
        return re.sub(cls.COLUMN_NAME_INVALID_CHARS, "_", item_name)

    @staticmethod
    def pg_timestamp_to_utc(pg_time):
        """
        Convert a psycopg timestamp to UTC.
        psycopg returns timestamps as naive datetime objects that need UTC treatment.
        QuestDB stores timestamps in UTC, but the psycopg driver may return naive datetimes.

        Args:
            pg_time: Timestamp from psycopg query result (datetime)

        Returns:
            UTC-aware datetime
        """
        if pg_time is None:
            return None
        # Replace timezone info with UTC (psycopg may return naive datetimes)
        return pg_time.replace(tzinfo=timezone.utc)

    @staticmethod
    def format_timestamp(utc_time, format_type):
        """
        Format a UTC timestamp according to the specified format.

        Args:
            utc_time: UTC datetime
            format_type: 'seconds' for Unix seconds (float), 'formatted' for ISO 8601

        Returns:
            Formatted timestamp (float or string) or None if utc_time is None
        """
        if utc_time is None:
            return None
        if format_type == "seconds":
            return utc_time.timestamp()
        elif format_type == "formatted":
            return utc_time.strftime("%Y-%m-%dT%H:%M:%S.%fZ")
        else:
            return None

    # Maps SQL type strings used in CREATE TABLE to canonical type names returned by SHOW COLUMNS
    @staticmethod
    def _canonical_type(sql_type):
        """Normalize a SQL type string for comparison.

        Uppercases and strips internal whitespace so that parameterized types
        like 'DECIMAL(20, 0)' and 'DECIMAL(20,0)' compare equal.
        """
        return re.sub(r"\s+", "", sql_type.upper())

    # psycopg errors that indicate the connection itself is broken (vs a SQL error).
    # These are the only DDL and query failures we retry, along with OSError in
    # query_with_retry. Schema errors, missing tables, etc. bubble up so the caller
    # sees them.
    _CONNECTION_ERROR_TYPES = (psycopg.OperationalError, psycopg.InterfaceError)

    def _execute_ddl(self, sql, max_retries=3):
        """Execute a DDL statement, reconnecting and retrying on connection errors.

        Raises the last exception after retries are exhausted, or any non-connection
        psycopg error immediately.
        """
        for attempt in range(max_retries):
            try:
                with self.query.cursor() as cur:
                    cur.execute(sql)
                return
            except self._CONNECTION_ERROR_TYPES as error:
                if attempt == max_retries - 1:
                    raise
                self._log_warn(
                    f"QuestDB: DDL connection error on attempt {attempt + 1}/{max_retries}, reconnecting: {error}"
                )
                try:
                    self.connect_query()
                except Exception as reconnect_err:
                    self._log_warn(f"QuestDB: Reconnect failed: {reconnect_err}")
                time.sleep(0.1 * (attempt + 1))

    def _get_existing_columns(self, table_name, max_retries=3):
        """Query QuestDB for existing column names and types.

        Returns:
            Dict of column_name -> column_type, or None if the table does not exist.

        Raises:
            psycopg.OperationalError / psycopg.InterfaceError if the connection
            cannot be reestablished within max_retries.
        """
        for attempt in range(max_retries):
            try:
                with self.query.cursor() as cur:
                    cur.execute(f'SHOW COLUMNS FROM "{table_name}"')
                    columns = {}
                    for row in cur.fetchall():
                        columns[row[0]] = row[1]
                    return columns
            except self._CONNECTION_ERROR_TYPES as error:
                if attempt == max_retries - 1:
                    raise
                self._log_warn(
                    f"QuestDB: SHOW COLUMNS connection error on attempt {attempt + 1}/{max_retries}, "
                    f"reconnecting: {error}"
                )
                try:
                    self.connect_query()
                except Exception as reconnect_err:
                    self._log_warn(f"QuestDB: Reconnect failed: {reconnect_err}")
                time.sleep(0.1 * (attempt + 1))
            except (psycopg.Error, TypeError):
                # psycopg.Error: table doesn't exist in QuestDB
                # TypeError: can occur in unit tests with mock cursors
                return None
        return None

    @staticmethod
    def _has_limits_state(item: dict[str, Any]) -> bool:
        """Return whether a telemetry item can have a limits state.

        Items have a limits state when they define LIMITS in any limits set (items
        don't have to define DEFAULT), change limits (SEQUENCE, CHANGE, STATIC),
        custom limits, states with a color, or state colors in a limits set
        (LIMITS_STATE).

        Args:
            item: The item definition from the packet JSON

        Returns:
            Whether the item can have a limits state
        """
        limits = item.get("limits") or {}
        for values in limits.values():
            if isinstance(values, dict) and (
                "red_low" in values or "change_type" in values or "custom" in values or values.get("state_colors")
            ):
                return True
        states = item.get("states") or {}
        return any(isinstance(state, dict) and state.get("color") for state in states.values())

    def create_table(self, target_name, packet_name, packet, cmd_or_tlm="TLM", retain_time=None, scope="DEFAULT"):
        """
        Create a QuestDB table for a target/packet combination.

        Args:
            target_name: Target name
            packet_name: Packet name
            packet: Packet definition dict with 'items' list
            cmd_or_tlm: "CMD" or "TLM" prefix (default "TLM")
            retain_time: Optional Time To Live for the table (e.g., "30d", "1y")
            scope: Scope name (default "DEFAULT")

        Returns:
            The sanitized table name that was created
        """
        table_name, orig_table_name = self.sanitize_table_name(target_name, packet_name, cmd_or_tlm, scope=scope)

        if table_name != orig_table_name:
            self._log_warn(
                f"QuestDB: Target / packet {orig_table_name} changed to {table_name} due to invalid characters"
            )

        # Build desired column definitions: dict of column_name -> sql_type
        # Used both for CREATE TABLE (new tables) and ALTER TABLE (existing tables)
        desired_columns = {}

        items = packet.get("items", [])
        for item in items:
            name = item.get("name")
            if not name:
                continue
            item_name = self.sanitize_column_name(name)

            # Skip standard derived items as they're explicitly created
            if item_name in [
                "PACKET_TIMESECONDS",
                "RECEIVED_TIMESECONDS",
                "PACKET_TIMEFORMATTED",
                "RECEIVED_TIMEFORMATTED",
                "RECEIVED_COUNT",
            ]:
                continue

            data_type = item.get("data_type")

            # Create the limits state column up front rather than when the first limits
            # state is written. Otherwise a query asking for an item's limits state fails
            # until it has one, e.g. an item whose limits are only in a set that isn't active.
            if cmd_or_tlm == "TLM" and self._has_limits_state(item):
                desired_columns[f"{item_name}__L"] = "symbol"

            # DERIVED items: check if conversion declares a specific type
            # If so, use that type instead of falling back to VARCHAR/JSON
            if data_type == "DERIVED":
                rc = item.get("read_conversion")
                converted_type = rc.get("converted_type") if rc else None
                converted_bit_size = rc.get("converted_bit_size", 0) if rc else 0
                converted_array_size = rc.get("converted_array_size") if rc else None

                # Types that require JSON serialization (complex or unknown types)
                if converted_type is None or converted_type in ["ARRAY", "OBJECT", "ANY"] or converted_array_size:
                    desired_columns[item_name] = "varchar"
                    self.json_columns[f"{table_name}__{item_name}"] = True
                else:
                    col_type, needs_json = self._get_column_type_from_conversion(
                        table_name, item_name, converted_type, converted_bit_size
                    )
                    desired_columns[item_name] = col_type
                    if needs_json:
                        self.json_columns[f"{table_name}__{item_name}"] = True
                continue

            if item.get("array_size") is not None:
                # Always json encode arrays to avoid QuestDB array type issues
                desired_columns[item_name] = "varchar"
                self.json_columns[f"{table_name}__{item_name}"] = True
            else:
                # Determine the QuestDB column type based on item data type
                # We need to make sure to choose nullable types and choose types that
                # can support the full range of the given type. This is tricky because
                # QuestDB uses the minimum possible value in a given type as NULL.
                # See https://questdb.com/docs/reference/sql/datatypes for more details.
                bit_size = item.get("bit_size", 0)
                col_type, needs_json = self._get_column_type_from_conversion(table_name, item_name, data_type, bit_size)
                desired_columns[item_name] = col_type
                if needs_json:
                    self.json_columns[f"{table_name}__{item_name}"] = True

                if item.get("states"):
                    desired_columns[f"{item_name}__C"] = "varchar"
                    self.varchar_columns[f"{table_name}__{item_name}__C"] = True
                elif cmd_or_tlm == "CMD" and item.get("write_conversion"):
                    # Commands log the value the user gave rather than the post write
                    # conversion value in the buffer (see CommandDecomTopic.write_packet).
                    # Write conversions typically take engineering units so the given
                    # value can be a float even for an integer item. Use double so the
                    # value isn't truncated to the item data type.
                    if item.get("data_type") in ["STRING", "BLOCK"]:
                        desired_columns[f"{item_name}__C"] = "varchar"
                        self.varchar_columns[f"{table_name}__{item_name}__C"] = True
                    else:
                        desired_columns[f"{item_name}__C"] = "double"
                elif item.get("read_conversion"):
                    rc = item.get("read_conversion")
                    converted_type = rc.get("converted_type") if rc else None
                    converted_bit_size = rc.get("converted_bit_size", 0) if rc else 0
                    col_type, needs_json = self._get_column_type_from_conversion(
                        table_name,
                        f"{item_name}__C",
                        converted_type,
                        converted_bit_size,
                    )
                    desired_columns[f"{item_name}__C"] = col_type
                    if needs_json:
                        self.json_columns[f"{table_name}__{item_name}__C"] = True

                if item.get("format_string") or item.get("units"):
                    desired_columns[f"{item_name}__F"] = "varchar"

        self.column_types[table_name] = {col: self._canonical_type(t) for col, t in desired_columns.items()}

        # Check if table already exists and reconcile column types
        existing_columns = self._get_existing_columns(table_name)

        if existing_columns is not None:
            # Table exists — check for type mismatches and missing columns.
            # Connection errors bubble out of _execute_ddl (fatal). Non-connection
            # errors on a single column are logged so other columns still reconcile.
            altered = False
            for col_name, desired_sql_type in desired_columns.items():
                desired_canonical = self._canonical_type(desired_sql_type)
                existing_raw = existing_columns.get(col_name)
                existing_type = self._canonical_type(existing_raw) if existing_raw else None

                try:
                    if existing_type is None:
                        # Column doesn't exist yet — add it
                        alter = f'ALTER TABLE "{table_name}" ADD COLUMN "{col_name}" {desired_sql_type}'
                        self._execute_ddl(alter)
                        self._log_info(f"QuestDB: Added column: {alter}")
                        altered = True
                    elif existing_type != desired_canonical:
                        # Type mismatch — ALTER the column type
                        alter = f'ALTER TABLE "{table_name}" ALTER COLUMN "{col_name}" TYPE {desired_sql_type}'
                        self._execute_ddl(alter)
                        self._log_info(
                            f"QuestDB: Altered column type: {alter} (was {existing_type}, now {desired_canonical})"
                        )
                        altered = True
                except self._CONNECTION_ERROR_TYPES:
                    # Connection is fatally broken — let caller see it.
                    raise
                except psycopg.Error as error:
                    # Per-column schema error (bad type, constraint, etc.) — log and continue
                    # so other columns still reconcile.
                    self._log_error(f"QuestDB: Error reconciling column {col_name} in table {table_name}: {error}")

            if altered:
                # QuestDB applies ALTER asynchronously — wait for changes to propagate
                time.sleep(0.5)
                # Reconnect ILP sender to clear its cached schema
                self.connect_ingest()

            # TTL is only accepted in CREATE TABLE, so an existing table needs an explicit
            # ALTER to pick up a changed (or newly added / removed) retain time.
            self._reconcile_ttl(table_name, retain_time)
        else:
            # Table doesn't exist — create it. _execute_ddl retries connection errors;
            # any non-connection failure propagates so the caller knows table creation failed.
            columns_sql = ",\n".join(f'"{col}" {col_type}' for col, col_type in desired_columns.items())

            # Create table with COSMOS_DATA_TAG as a symbol for use as filtering/indexing column,
            sql = f"""
                CREATE TABLE IF NOT EXISTS "{table_name}" (
                    PACKET_TIMESECONDS timestamp_ns,
                    RECEIVED_TIMESECONDS timestamp_ns,
                    RECEIVED_COUNT long,
                    COSMOS_DATA_TAG symbol """

            # COSMOS command packets have an extra field for command information: user, approver, etc
            # COSMOS telemetry packets may also have an extra field for additional information that doesn't fit in defined items
            sql += ",\nCOSMOS_EXTRA varchar"
            if columns_sql:
                sql += f",\n{columns_sql}"

            # Primary DEDUP will be on PACKET_TIMESECONDS
            # If for some reason you're duplicating PACKET_TIMESECONDS you can
            # explicitly include COSMOS_DATA_TAG as well.
            sql += """
                ) TIMESTAMP(PACKET_TIMESECONDS)
                    PARTITION BY DAY
            """

            # Add TTL clause if specified
            # QuestDB TTL format: TTL <value> <unit> where unit is HOUR, DAY, WEEK, MONTH, YEAR
            if retain_time:
                retain_time_sql = self._convert_retain_time_to_questdb_format(retain_time)
                if retain_time_sql:
                    sql += f"\n                TTL {retain_time_sql}"

            # This is good debugging info but can be noisy in production especially with a lot of packets
            # self._log_info(f"QuestDB: Creating table:\n{sql}")
            self._execute_ddl(sql)

        return table_name

    def _reconcile_ttl(self, table_name, retain_time):
        """
        Apply retain_time to an already existing table via ALTER TABLE SET TTL.

        TTL can only be declared in CREATE TABLE, so a table created before a
        retain time was configured (or created with a different one) keeps its old
        TTL forever unless it is explicitly altered.

        This is best effort and never raises. Retention is not load bearing for ingest
        and callers such as the tsdb microservice ingress error recovery path clear
        buffered rows when create_table raises.

        Args:
            table_name: Sanitized table name
            retain_time: TTL string like "30d", or None to remove any existing TTL
        """
        desired = self._normalize_retain_time(retain_time)
        existing = self._get_existing_ttl(table_name)
        if existing is None:
            # Couldn't read the current TTL, don't guess and thrash the table with DDL
            return

        # QuestDB reports "no TTL" as value 0. Use the same sentinel for a removed retain time.
        if desired is None:
            if retain_time:
                # Invalid value, already warned in _normalize_retain_time. Leave the table alone.
                return
            desired = (0, "HOUR")

        if desired == existing:
            return

        try:
            self._execute_ddl(f'ALTER TABLE "{table_name}" SET TTL {desired[0]} {desired[1]}')
        except psycopg.Error as error:
            self._log_error(f"QuestDB: Error setting TTL on table {table_name}: {error}")
            return
        if desired[0] == 0:
            self._log_info(f"QuestDB: Removed TTL from table {table_name} (was {existing[0]} {existing[1]})")
        else:
            self._log_info(
                f"QuestDB: Set TTL on table {table_name} to {desired[0]} {desired[1]} (was {existing[0]} {existing[1]})"
            )

    def _get_existing_ttl(self, table_name):
        """
        Query QuestDB for the TTL currently set on a table.

        Returns:
            Tuple of (value, unit) where value 0 means no TTL, or None if the TTL
            could not be determined.
        """
        try:
            with self.query.cursor() as cur:
                cur.execute("SELECT ttlValue, ttlUnit FROM tables() WHERE table_name = %s", (table_name,))
                row = cur.fetchone()
                if not row:
                    return None
                return (int(row[0]), str(row[1]).upper())
        except (psycopg.Error, TypeError, ValueError) as error:
            # Connection errors are swallowed too. Retention is best effort and callers
            # like the ingress error recovery path drop buffered rows on exception.
            # TypeError / ValueError can occur in unit tests with mock cursors
            self._log_warn(f"QuestDB: Could not read TTL for table {table_name}: {error}")
            return None

    def _normalize_retain_time(self, retain_time):
        """
        Convert TTL from compact format (e.g., "30d") to the normalized (value, unit)
        pair QuestDB reports in tables().

        QuestDB rewrites TTLs into the largest unit that divides evenly (48 HOUR becomes
        2 DAY, 7 DAY becomes 1 WEEK, 12 MONTH becomes 1 YEAR), so applying the same
        normalization here lets the desired TTL be compared directly against the existing one.

        QuestDB also requires the TTL to be an integer multiple of the partition size and
        only ever drops whole partitions. Tables are PARTITION BY DAY, so an hours value
        that isn't a multiple of 24 is rejected outright by QuestDB and is rounded up to
        the next whole day here instead ("1h" and "23h" become 1 DAY, "25h" becomes 2 DAY).

        Args:
            retain_time: TTL string in format like "30d", "1w", "6M", "1y"

        Returns:
            Tuple of (value, unit) such as (30, "DAY"), or None if invalid
        """
        if not retain_time:
            return None

        # Map of unit suffixes to QuestDB TTL units
        unit_map = {
            "h": "HOUR",
            "d": "DAY",
            "w": "WEEK",
            "M": "MONTH",
            "y": "YEAR",
        }

        # Extract the numeric value and unit
        match = re.match(r"^(\d+)([hdwMy])$", retain_time)
        if not match:
            self._log_warn(f"QuestDB: Invalid retain_time format '{retain_time}', expected format like '30d', '1y'")
            return None

        value = int(match.group(1))
        unit = unit_map[match.group(2)]

        if value == 0:
            self._log_warn(f"QuestDB: Invalid retain_time '{retain_time}', value must be greater than 0")
            return None

        if unit == "HOUR":
            # Tables are PARTITION BY DAY and QuestDB drops whole partitions only, so round
            # up to the next whole day rather than retain less data than requested
            days = -(-value // 24)
            if value % 24 != 0:
                self._log_warn(
                    f"QuestDB: retain_time '{retain_time}' is not a multiple of the DAY partition size, "
                    f"using {days} DAY instead"
                )
            value = days
            unit = "DAY"
        if unit == "DAY" and value % 7 == 0:
            value //= 7
            unit = "WEEK"
        if unit == "MONTH" and value % 12 == 0:
            value //= 12
            unit = "YEAR"
        return (value, unit)

    def _convert_retain_time_to_questdb_format(self, retain_time):
        """
        Convert TTL from compact format (e.g., "30d", "1y") to QuestDB format (e.g., "30 DAY", "1 YEAR").

        Args:
            retain_time: TTL string in format like "30d", "1w", "6M", "1y"

        Returns:
            QuestDB-compatible TTL string or None if invalid
        """
        normalized = self._normalize_retain_time(retain_time)
        if normalized is None:
            return None
        return f"{normalized[0]} {normalized[1]}"

    def convert_value(self, value, item_name, table_name=None):
        """
        Convert a value to a QuestDB-compatible format.

        Args:
            value: The value to convert
            item_name: Sanitized item name (for json_columns lookup)
            table_name: Table name (for json_columns lookup)

        Returns:
            Tuple of (converted_value, should_skip) where should_skip is True if value should be skipped
        """
        # Check if this column needs JSON serialization (DERIVED items or prior type conflicts)
        if table_name:
            json_key = f"{table_name}__{item_name}"
            force_json = json_key in self.json_columns
        else:
            force_json = False

        # For DERIVED columns, serialize everything as JSON string to avoid type conflicts
        if force_json:
            if isinstance(value, bytes):
                return base64.b64encode(value).decode("ascii"), False
            elif not isinstance(value, str):
                return json.dumps(value), False
            return value, False

        # Check if this column is VARCHAR (e.g. state __C columns where values
        # may be numeric when they don't match any defined state)
        if table_name:
            varchar_key = f"{table_name}__{item_name}"
            is_varchar = varchar_key in self.varchar_columns
        else:
            is_varchar = False

        if is_varchar and not isinstance(value, str):
            return str(value), False

        # Handle various data types for non-DERIVED columns.
        # Numbers are sent as their column's declared type (column_types) so a
        # column always gets the same type: QWP rejects a column changing type,
        # e.g. 3 then 3.5. This runs for every value ingested so keep it cheap.
        match value:
            case int():  # Includes bool
                table_types = self.column_types.get(table_name)
                column_type = table_types.get(item_name) if table_types else None
                if column_type in self.FLOAT_COLUMN_TYPES:
                    value = float(value)
                elif type(value) is bool:
                    if column_type in self.INTEGER_COLUMN_RANGES:
                        value = int(value)
                # QuestDB Python client uses C long internally (signed 64-bit).
                # Values outside signed 64-bit range must be sent as strings.
                elif value > 9223372036854775807 or value < -9223372036854775808:
                    value = str(value)

            case float():
                # Encode inf/nan as sentinel values (QuestDB stores these as NULL)
                bit_size = 64
                if table_name:
                    float_key = f"{table_name}__{item_name}"
                    float_bit_size = self.float_bit_sizes.get(float_key)
                    if float_bit_size:
                        bit_size = float_bit_size
                    else:
                        # Not a float column, check for an integer column
                        table_types = self.column_types.get(table_name)
                        column_type = table_types.get(item_name) if table_types else None
                        if column_type in self.INTEGER_COLUMN_RANGES:
                            return self._float_to_integer_column(value, table_name, item_name, column_type), False
                value = encode_float_special_values(value, bit_size)

            case str() | None:
                pass

            case bytes():
                value = base64.b64encode(value).decode("ascii")

            case list():
                value = json.dumps(value)

            case dict():
                json_class = value.get("json_class")
                raw = value.get("raw")
                if json_class == "Float" and raw is not None:
                    value = float(raw)
                    # Must encode sentinel values here since match won't re-enter float() case
                    if table_name:
                        float_key = f"{table_name}__{item_name}"
                        bit_size = self.float_bit_sizes.get(float_key, 64)
                    else:
                        bit_size = 64
                    value = encode_float_special_values(value, bit_size)
                elif json_class == "String" and isinstance(raw, list):
                    value = base64.b64encode(bytes(raw)).decode("ascii")
                else:
                    value = json.dumps(value)
                if isinstance(value, list) and all(isinstance(b, int) and 0 <= b <= 255 for b in value):
                    value = base64.b64encode(bytes(value)).decode("ascii")

            case _:
                return None, True  # Skip unsupported types

        return value, False

    FLOAT_COLUMN_TYPES = ("FLOAT", "DOUBLE")

    def _float_to_integer_column(self, value, table_name, item_name, column_type):
        """Convert a float destined for an integer column to an int.

        Non-integer values are truncated (the same result as the cast applied
        when QuestDB rejects the value) and logged once per column, since they
        mean the item definition doesn't match the data. inf, nan and values
        out of the column's range become NULL.
        """
        if not math.isfinite(value):
            return None
        integer = int(value)
        low, high = self.INTEGER_COLUMN_RANGES[column_type]
        if not low <= integer <= high:
            return None
        if integer != value:
            key = f"{table_name}__{item_name}"
            if key not in self.truncation_warned:
                self.truncation_warned.add(key)
                self._log_warn(
                    f"QuestDB: Column {item_name} in table {table_name} is {column_type} "
                    f"but received non-integer value {value}. Truncating to {integer}."
                )
        return integer

    # Items that are derived from or stored in the PACKET_TIMESECONDS/RECEIVED_TIMESECONDS
    # timestamp columns and should not be stored as separate columns from json_data.
    # The timestamp values come from message metadata (time, received_time), not json_data.
    # PACKET_TIMESECONDS, RECEIVED_TIMESECONDS: stored as timestamp_ns columns (from message metadata)
    # PACKET_TIMEFORMATTED, RECEIVED_TIMEFORMATTED: calculated on read from timestamp columns
    SKIP_TIME_ITEMS = {
        "PACKET_TIMESECONDS",
        "PACKET_TIMEFORMATTED",
        "RECEIVED_TIMESECONDS",
        "RECEIVED_TIMEFORMATTED",
    }

    def process_json_data(self, json_data, table_name=None):
        """
        Process JSON data dict into QuestDB-compatible columns.

        Args:
            json_data: Dict of item_name -> value
            table_name: Optional table name for json_columns lookup

        Returns:
            Dict of sanitized_column_name -> converted_value
        """
        values = {}

        for orig_item_name, value in json_data.items():
            item_name = self.sanitize_column_name(orig_item_name)

            # Skip time-related items that are calculated from the PACKET_TIMESECONDS/RECEIVED_TIMESECONDS
            # timestamp columns. These values are derived on read and don't need separate storage.
            if item_name in self.SKIP_TIME_ITEMS:
                continue

            converted, skip = self.convert_value(value, item_name, table_name)
            if skip:
                self._log_warn(f"QuestDB: Unsupported value type for {orig_item_name}: {type(value)}")
                continue

            values[item_name] = converted

        return values

    def write_row(self, table_name, columns, timestamp_ns, rx_timestamp_ns=None):
        """
        Write a single row to QuestDB.

        Args:
            table_name: Target table name (already sanitized)
            columns: Dict of column_name -> value
            timestamp_ns: Packet timestamp in nanoseconds (stored as PACKET_TIMESECONDS)
            rx_timestamp_ns: Received timestamp in nanoseconds (stored as RECEIVED_TIMESECONDS, optional)

        Returns:
            True if a batch flush was performed, False otherwise
        """
        if rx_timestamp_ns is not None:
            # Keep full nanosecond precision like PACKET_TIMESECONDS. A datetime only holds
            # microseconds so streams couldn't match these rows to the same Valkey message.
            columns["RECEIVED_TIMESECONDS"] = TimestampNanos(rx_timestamp_ns)
        # pending_rows is also cleared by callers recovering from errors
        if not self.pending_rows:
            self.pending_values = 0
        self.pending_rows.append((table_name, columns.copy(), timestamp_ns))
        self.pending_values += len(columns)
        self._send_row(table_name, columns, timestamp_ns)
        # Flush in batches, bounded by rows and by values (memory for wide packets)
        if len(self.pending_rows) >= self.batch_size or self.pending_values >= self.max_pending_values:
            self.flush()
            return True
        return False

    def flush(self):
        """Flush pending writes to QuestDB.

        Raises:
            QuestDBError: If QuestDB rejected the rows (see handle_ingress_error)
            ConnectionError: If QWP acknowledgements stopped arriving
        """
        if self.ingest:
            self.ingest.flush()
            if self.is_qwp:
                # A QWP flush only queues the frame. Wait for the server to
                # acknowledge it so rejections surface here like they do with
                # ILP/HTTP, and pending_rows are only cleared once they're written.
                fsn = self.ingest.published_fsn()
                if fsn is not None and not self.ingest.await_acked_fsn(fsn, self.QWP_ACK_TIMEOUT_MS):
                    raise ConnectionError(
                        f"QuestDB: No QWP acknowledgement within {self.QWP_ACK_TIMEOUT_MS / 1000:.0f}s"
                    )
            self.pending_rows.clear()
            self.pending_values = 0

    def _convert_column_to_json(self, table_name, column_name, columns):
        """Mark a column for JSON serialization and convert its current value."""
        self.json_columns[f"{table_name}__{column_name}"] = True
        if column_name in columns:
            value = columns[column_name]
            if isinstance(value, numpy.ndarray):
                columns[column_name] = json.dumps(value.tolist())
            else:
                columns[column_name] = json.dumps(value)

    # Raised by a QWP sender (client side) when a column gets a value of a
    # different type than the first value it saw for that column
    QWP_TYPE_CHANGE_RE = re.compile(r'column "(.+)" changes type')

    def _send_row(self, table_name, columns, timestamp_ns):
        """Add a row to the sender. The row must already be last in pending_rows.

        A QWP sender fixes each column's type the first time it sees it, so a
        value of another type (e.g. a float after an int) is rejected before it
        reaches QuestDB. convert_value prevents this for declared columns. For
        anything else, flush the earlier rows and send this one on a new sender,
        letting QuestDB cast or reject it like it does with ILP.
        """
        try:
            self.ingest.row(table_name, columns=columns, at=TimestampNanos(timestamp_ns))
        except QuestDBError as error:
            if not (self.is_qwp and self.QWP_TYPE_CHANGE_RE.search(str(error))):
                raise
            self._log_warn(f"QuestDB: {error} in table {table_name}, starting a new QWP batch")
            row = self.pending_rows.pop()
            try:
                self.flush()
            finally:
                self.pending_rows.append(row)
                self.pending_values = sum(len(pending[1]) for pending in self.pending_rows)
            self.connect_ingest()
            self.ingest.row(table_name, columns=columns, at=TimestampNanos(timestamp_ns))

    def _reconnect_and_retry_pending(self):
        """Reconnect the ingest sender and replay all pending rows."""
        # Reconnect first so the rows stay pending if it fails
        self.connect_ingest()
        rows = self.pending_rows
        self.pending_rows = []
        for index, (table_name, columns, timestamp_ns) in enumerate(rows):
            self.pending_rows.append((table_name, columns, timestamp_ns))
            try:
                self._send_row(table_name, columns, timestamp_ns)
            except Exception:
                # Keep the rows that weren't replayed so a later recovery can retry them
                self.pending_rows.extend(rows[index + 1 :])
                raise

    # Map QuestDB column types to Python casting functions for value conversion.
    # Used by handle_ingress_error to cast mismatched values to fit the column type.
    COLUMN_TYPE_CASTERS = {
        "LONG": int,
        "INT": int,
        "SHORT": int,
        "BYTE": int,
        "FLOAT": float,
        "DOUBLE": float,
        "VARCHAR": str,
        "STRING": str,
        "SYMBOL": str,
        # Legacy DECIMAL columns accept string values via ILP auto-cast
        "DECIMAL": str,
    }

    # Valid range of each integer column type. QuestDB uses the minimum value as
    # NULL, so it isn't included.
    INTEGER_COLUMN_RANGES = {
        "BYTE": (-(2**7), 2**7 - 1),
        "SHORT": (-(2**15), 2**15 - 1),
        "INT": (-(2**31) + 1, 2**31 - 1),
        "LONG": (-(2**63) + 1, 2**63 - 1),
    }

    # QWP (QuestDB Wire Protocol) schema mismatch messages name the column but
    # not the table, since one QWP frame can hold rows for many tables, e.g.
    #   double value 1.5 loses precision when converted to LONG [column=TEMP1]
    #   cannot parse LONG from string [value=abc, column=TEMP1]
    #   integer value 4294967296 out of range for INT [column=TEMP1, min=..., max=...]
    #   cannot write DOUBLE_ARRAY to column [column=TEMP1, type=DOUBLE]
    QWP_COLUMN_RE = re.compile(r"[\[ ,]column=([^,\]\n]+)[,\]]")

    def _cast_value_to_column_type(self, value, column_type):
        """Attempt to cast a value to match the expected column type.

        Args:
            value: The value to cast
            column_type: QuestDB column type name (e.g., "LONG", "DOUBLE", "VARCHAR")

        Returns:
            The casted value, or None if casting fails or the value doesn't fit
            the column type.
        """
        caster = self.COLUMN_TYPE_CASTERS.get(column_type)
        if caster is None:
            return None
        try:
            casted = caster(value)
        except (ValueError, TypeError, OverflowError):
            return None
        int_range = self.INTEGER_COLUMN_RANGES.get(column_type)
        if int_range and isinstance(casted, int) and not (int_range[0] <= casted <= int_range[1]):
            return None
        return casted

    def _fix_pending_column(self, table_name, column_name, column_type, is_array, arrays_only=False):
        """Make the pending rows for table_name fit column_name's column type.

        For array errors the values are serialized to JSON (only the values that
        are arrays if arrays_only). Scalars are cast to the column type, or
        removed from the row (stored as NULL) if they can't be cast.

        Returns:
            True if any pending row was changed
        """
        fixed = False
        for row_table, columns, _row_ts in self.pending_rows:
            if row_table != table_name or column_name not in columns:
                continue
            if is_array:
                if not arrays_only or isinstance(columns[column_name], (list, tuple, numpy.ndarray)):
                    self._convert_column_to_json(table_name, column_name, columns)
                    fixed = True
                continue
            if columns[column_name] is None:
                # NULL fits any column (and str() would make it the string "None")
                continue
            casted = self._cast_value_to_column_type(columns[column_name], column_type)
            if casted is not None:
                columns[column_name] = casted
            else:
                del columns[column_name]
            fixed = True
        if fixed and not is_array and column_type in ("VARCHAR", "STRING", "DECIMAL"):
            self.varchar_columns[f"{table_name}__{column_name}"] = True
        return fixed

    def _parse_ilp_type_error(self, error_message):
        """Parse an ILP cast error into [(table, column, column_type)], is_array
        and a description of the value received.

        ILP errors name the table, column and type, e.g.
          table: INST__HEALTH_STATUS, column: TEMP1; cast error from protocol type: DOUBLE to column type: LONG
        """
        table_match = re.search(r"table:\s+(\S[^,\n]*),", error_message)
        column_match = re.search(r"column:\s+(\S[^;\n]*);", error_message)
        if not (table_match and column_match):
            return None, False, None
        to_type_match = re.search(r"column type:\s+([A-Z]+)", error_message)
        column_type = to_type_match.group(1) if to_type_match else ""
        # "cast error from protocol type" includes the protocol type;
        # "cannot be converted to column type" does not
        type_match = re.search(r"protocol type:\s+([A-Z]+(?:\[\])?)\s", error_message)
        protocol_type = type_match.group(1) if type_match else None
        is_array = protocol_type is not None and (protocol_type.endswith("[]") or protocol_type.upper() == "ARRAY")
        return [(table_match.group(1), column_match.group(1), column_type)], is_array, protocol_type

    def _parse_qwp_type_error(self, error_message):
        """Parse a QWP schema mismatch into [(table, column, column_type)], is_array
        and a description of the value received.

        QWP errors don't name the table, so every pending table with the column
        is a candidate, using its actual column type from QuestDB. Casting a
        value that already fits its column is harmless, but only types we can
        cast are candidates so values in other tables are never removed. Tables
        without the column aren't candidates either: QWP adds missing columns.
        """
        column_match = self.QWP_COLUMN_RE.search(error_message)
        if not column_match:
            return None, False, None
        column_name = column_match.group(1)
        is_array = "ARRAY to column" in error_message
        targets = []
        for table_name in dict.fromkeys(row[0] for row in self.pending_rows if column_name in row[1]):
            existing = self._get_existing_columns(table_name) or {}
            column_type = str(existing.get(column_name, "")).upper()
            if column_type in self.COLUMN_TYPE_CASTERS or (is_array and column_type):
                targets.append((table_name, column_name, column_type))
        # QWP doesn't report the received type separately, the message describes it
        return targets, is_array, f"a value that doesn't fit ({error_message})"

    def handle_ingress_error(self, error):
        """
        Handle a rejected write (QuestDBError) by casting the value to fit the column type.

        Since create_table proactively reconciles column types on startup,
        type errors indicate the data doesn't match the user's definitions.
        We cast the value to fit the column type rather than altering the schema.

        Uses self.pending_rows (populated by write_row) to find and fix the
        affected row data, then replays all pending rows.

        Args:
            error: The QuestDBError from flush

        Returns:
            True if error was handled and retry succeeded, False otherwise
        """
        self._log_warn(f"QuestDB: Ingest error: {error}\n")

        error_message = str(error)
        is_ilp_type_error = (
            "cast error from protocol type" in error_message or "cannot be converted to column type" in error_message
        )
        is_qwp_type_error = not is_ilp_type_error and self.QWP_COLUMN_RE.search(error_message) is not None

        if not is_ilp_type_error and not is_qwp_type_error:
            self._log_error(f"QuestDB: Error writing to QuestDB: {error}\n")
            self.pending_rows.clear()
            try:
                time.sleep(0.1)
                self.connect_ingest()
                self._log_info("QuestDB: Reconnected after connection error")
            except Exception as reconnect_err:
                self._log_error(f"QuestDB: Failed to reconnect: {reconnect_err}")
            return False

        try:
            if is_ilp_type_error:
                targets, is_array, received = self._parse_ilp_type_error(error_message)
            else:
                targets, is_array, received = self._parse_qwp_type_error(error_message)

            if targets is None:
                self._log_error("QuestDB: Could not parse table or column from error message")
                return False

            fixed_tables = []
            for table_name, column_name, column_type in targets:
                # QWP errors don't name the table, so only fix values that are arrays
                if self._fix_pending_column(
                    table_name, column_name, column_type, is_array, arrays_only=is_qwp_type_error
                ):
                    fixed_tables.append((table_name, column_name, column_type))

            if not fixed_tables:
                if targets:
                    table_names = ", ".join(dict.fromkeys(target[0] for target in targets))
                    column_name = targets[0][1]
                else:
                    table_names = "any table"
                    column_match = self.QWP_COLUMN_RE.search(error_message)
                    column_name = column_match.group(1) if column_match else "unknown"
                self._log_error(f"QuestDB: Could not find column {column_name} in pending rows for table {table_names}")
                return False

            # Log the fix so the definition can be corrected
            for table_name, column_name, column_type in fixed_tables:
                if is_array:
                    self._log_warn(
                        f"QuestDB: Column {column_name} in table {table_name} "
                        f"received array data but column type is {column_type}. "
                        f"Serializing as JSON string."
                    )
                else:
                    self._log_warn(
                        f"QuestDB: Column {column_name} in table {table_name} "
                        f"expected {column_type} but received {received}. "
                        f"Value cast applied."
                    )

            self._reconnect_and_retry_pending()
            return True

        except Exception as exc:
            self._log_error(f"QuestDB: Error handling ingress error: {exc}")
            return False
