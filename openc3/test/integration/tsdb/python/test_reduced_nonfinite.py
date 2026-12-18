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

"""Regression for reducing telemetry with encoded non-finite samples."""

import math
import statistics
import struct

import pytest
from conftest import requires_questdb

from openc3.utilities.questdb_client import (
    FLOAT32_NAN_STORED,
    FLOAT32_NEG_INF_STORED,
    FLOAT32_POS_INF_STORED,
    FLOAT64_NAN_SENTINEL,
    FLOAT64_NEG_INF_SENTINEL,
    FLOAT64_POS_INF_SENTINEL,
    QuestDBClient,
)


@requires_questdb
@pytest.mark.parametrize("bits", [32, 64])
def test_reduced_nonfinite_buckets(bits, questdb_client, clean_table, wait_for_data):
    target = "REDUCED"
    packet = f"NONFINITE{bits}"
    table, _ = QuestDBClient.sanitize_table_name(target, packet)
    clean_table(table)
    questdb_client.create_table(
        target,
        packet,
        {
            "items": [
                {
                    "name": "VALUE",
                    "data_type": "FLOAT",
                    "bit_size": bits,
                    "read_conversion": {"converted_type": "FLOAT", "converted_bit_size": bits},
                },
                {"name": "CONTROL", "data_type": "FLOAT", "bit_size": bits},
                {"name": "INTVAL", "data_type": "INT", "bit_size": 32},
            ]
        },
    )
    # One bucket per day so every supported reduction interval has the same membership.
    fixtures = [
        [10.0, 12.0],
        [10.0, math.nan, 12.0],
        [10.0, math.inf, 12.0],
        [10.0, -math.inf, 12.0],
        [math.nan, math.inf, -math.inf],
        [-1.0, 1.0],
        [0.0, 0.0, 0.0],
    ]
    base = 1_577_836_800_000_000_000
    count = 0
    for day, values in enumerate(fixtures):
        for i, value in enumerate(values):
            columns = questdb_client.process_json_data(
                {"VALUE": value, "VALUE__C": 2 * value, "CONTROL": float(i), "INTVAL": i}, table
            )
            columns["RECEIVED_COUNT"] = count
            ts = base + day * 86_400_000_000_000 + i * 1_000_000_000
            questdb_client.write_row(table, columns, ts)
            count += 1
    questdb_client.flush()
    assert wait_for_data(questdb_client, table, count, timeout=30) == count

    with questdb_client.query.cursor() as cur:
        cur.execute(f'SHOW COLUMNS FROM "{table}"')
        schema = {row[0]: row[1] for row in cur.fetchall()}
        for item, value_type, multiplier in (
            ("VALUE", "RAW", 1),
            ("VALUE", "CONVERTED", 2),
            ("CONTROL", "CONVERTED", 1),  # missing __C falls back to the raw float
            ("INTVAL", "RAW", 1),
        ):
            selects, _ = QuestDBClient.build_aggregation_selects(item, value_type, existing_columns=schema)
            for interval in ("1m", "1h", "1d"):
                cur.execute(
                    "SELECT CAST(PACKET_TIMESECONDS AS LONG) AS PACKET_TIMESECONDS, "
                    + ", ".join(selects)
                    + f' FROM "{table}" SAMPLE BY {interval} ALIGN TO CALENDAR ORDER BY PACKET_TIMESECONDS'
                )
                rows = cur.fetchall()
                assert len(rows) == len(fixtures)
                for day, (row, values) in enumerate(zip(rows, fixtures, strict=True)):
                    assert row[0] == base + day * 86_400_000_000_000
                    if item == "VALUE" and any(not math.isfinite(x) for x in values):
                        assert row[1:] == (None, None, None, None)
                    else:
                        samples = [multiplier * x for x in values] if item == "VALUE" else list(range(len(values)))
                        expected = (min(samples), max(samples), statistics.mean(samples), statistics.stdev(samples))
                        assert row[1:] == pytest.approx(expected)


@requires_questdb
@pytest.mark.parametrize("column_type", ["FLOAT", "DOUBLE"])
def test_reduced_sentinel_boundaries(column_type, questdb_client, clean_table):
    # FLOAT sentinels may survive a later schema widening to DOUBLE.
    sentinels = {FLOAT32_POS_INF_STORED, FLOAT32_NEG_INF_STORED, FLOAT32_NAN_STORED}
    if column_type == "DOUBLE":
        sentinels.update({FLOAT64_POS_INF_SENTINEL, FLOAT64_NEG_INF_SENTINEL, FLOAT64_NAN_SENTINEL})

    neighbors = set()
    for sentinel in sentinels:
        if column_type == "FLOAT":
            bits = struct.unpack("!I", struct.pack("!f", sentinel))[0]
            neighbors.update(struct.unpack("!f", struct.pack("!I", bits + offset))[0] for offset in (-1, 1))
        else:
            neighbors.update(math.nextafter(sentinel, direction) for direction in (-math.inf, math.inf))

    values = sorted(sentinels | {value for value in neighbors if math.isfinite(value)} | {0.0, 10.0, -12.0})
    table = f"REDUCED_SENTINEL_EDGE_{column_type}"
    clean_table(table)
    with questdb_client.query.cursor() as cur:
        cur.execute(f'CREATE TABLE "{table}" (ID INT, "VALUE" {column_type})')
        rows = ", ".join(f"({i}, {value!r})" for i, value in enumerate(values))
        cur.execute(f'INSERT INTO "{table}" VALUES {rows}, ({len(values)}, NULL)')
        for schema in ({"VALUE": column_type}, None):
            selects, _ = QuestDBClient.build_aggregation_selects("VALUE", "RAW", existing_columns=schema)
            cur.execute(f'SELECT ID, {selects[0]}, {selects[1]} FROM "{table}" GROUP BY ID ORDER BY ID')
            results = cur.fetchall()
            assert len(results) == len(values) + 1
            for i, value in enumerate(values):
                assert results[i][0] == i
                if value in sentinels:
                    assert results[i][1:] == (None, None)
                else:
                    assert all(result is not None for result in results[i][1:])
            assert results[-1][1:] == (None, None)
