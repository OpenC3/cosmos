# Copyright 2026 OpenC3, Inc.
# All Rights Reserved.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
# See LICENSE.md for more details.

# This file may also be used under the terms of a commercial license
# if purchased from OpenC3, Inc.

# A portion of this file was funded by Blue Origin Enterprises, L.P.
# See https://github.com/OpenC3/cosmos/pull/1957

import contextlib
import inspect
import json
import re
import threading
import time
import unittest
from datetime import datetime, timedelta, timezone
from unittest.mock import *

from openc3.api.tlm_api import *
from openc3.api.tlm_api import _tlm_limits_values
from openc3.microservices.decom_microservice import DecomMicroservice
from openc3.models.interface_model import InterfaceModel
from openc3.models.microservice_model import MicroserviceModel
from openc3.topics.telemetry_decom_topic import TelemetryDecomTopic
from openc3.topics.telemetry_topic import TelemetryTopic
from openc3.utilities.logger import Logger
from openc3.utilities.questdb_client import TlmItem
from openc3.utilities.store import EphemeralStore
from openc3.utilities.time import formatted
from test.test_helper import System, mock_redis, setup_system, shard_redis


ORIGINAL_PACKET = TargetModel.packet
PLAIN_TEMP1 = {"name": "TEMP1", "data_type": "UINT", "limits": {}}
TVAC_TEMP1 = {
    "name": "TEMP1",
    "data_type": "UINT",
    "limits": {
        "enabled": True,
        "TVAC": {"red_low": -80.0, "yellow_low": -70.0, "yellow_high": 60.0, "red_high": 80.0},
    },
}
SETTINGS_TEMP1 = {"name": "TEMP1", "data_type": "UINT", "limits": {"enabled": False, "persistence_setting": 1}}


# Make TEMP1 a LATEST item in HEALTH_STATUS and PARAMS. PARAMS TEMP1 is the
# same as HEALTH_STATUS TEMP1 unless params_temp1 is given.
def latest_candidates(params_temp1=None):
    def packet(target_name, packet_name, type="TLM", scope="DEFAULT"):
        result = ORIGINAL_PACKET(target_name, packet_name, type=type, scope=scope)
        if packet_name == "PARAMS":
            temp1 = params_temp1 or TargetModel.packet_item("INST", "HEALTH_STATUS", "TEMP1", scope=scope)
            result = {**result, "items": [*result["items"], temp1]}
        return result

    def item_map(target_name, scope="DEFAULT"):
        return {"TEMP1": ["HEALTH_STATUS", "PARAMS"]}

    def packets_with_tables(packets, scope="DEFAULT"):
        return set(packets)

    def decorator(func):
        func = patch.object(TargetModel, "packet", new=packet)(func)
        func = patch.object(CvtModel, "tsdb_packets_with_tables", new=packets_with_tables)(func)
        return patch.object(TargetModel, "get_item_to_packet_map", new=item_map)(func)

    return decorator


class TestTlmApi(unittest.TestCase):
    def setUp(self):
        redis = mock_redis(self)
        setup_system()
        # Other tests can leave a fake item map in the class level cache
        TargetModel.item_map_cache = {}

        self.process = True
        orig_xread = redis.xread

        # Override xread to ignore the block and count keywords
        def xread_side_effect(*args, **kwargs):
            result = None
            if self.process:
                with contextlib.suppress(Exception):
                    result = orig_xread(*args)

            # # Create a slight delay to simulate the blocking call
            if result and len(result) == 0:
                time.sleep(0.01)
            return result

        redis.xread = Mock()
        redis.xread.side_effect = xread_side_effect

        model = TargetModel(name="INST", scope="DEFAULT")
        model.create()
        model = TargetModel(name="SYSTEM", scope="DEFAULT")
        model.create()

        packet = System.telemetry.packet("INST", "HEALTH_STATUS")
        packet.received_time = datetime.now(timezone.utc)
        packet.stored = False
        packet.check_limits()
        TelemetryDecomTopic.write_packet(packet, scope="DEFAULT")
        time.sleep(0.01)  # Allow the write to happen

    # tlm, tlm_raw, tlm_formatted, tlm_with_units
    def test_tlm_complains_about_unknown_targets_commands_and_parameters(self):
        for name in [
            "tlm",
            "tlm_raw",
            "tlm_formatted",
            "tlm_with_units",
        ]:
            func = globals()[name]
            with self.assertRaisesRegex(RuntimeError, "does not exist"):
                func("BLAH HEALTH_STATUS COLLECTS")
            with self.assertRaisesRegex(RuntimeError, "does not exist"):
                func("INST HEALTH_STATUS BLAH")
            with self.assertRaisesRegex(RuntimeError, "does not exist"):
                func("BLAH", "HEALTH_STATUS", "COLLECTS")
            with self.assertRaisesRegex(RuntimeError, "does not exist"):
                func("INST", "UNKNOWN", "COLLECTS")
            with self.assertRaisesRegex(RuntimeError, "does not exist"):
                func("INST", "HEALTH_STATUS", "BLAH")

    def test_processes_a_string(self):
        self.assertEqual(tlm("INST HEALTH_STATUS TEMP1"), -100.0)
        self.assertEqual(tlm_raw("INST HEALTH_STATUS TEMP1"), 0)
        self.assertEqual(tlm_formatted("INST HEALTH_STATUS TEMP1"), "-100.000 C")
        self.assertEqual(tlm_with_units("INST HEALTH_STATUS TEMP1"), "-100.000 C")

    def test_processes_parameters(self):
        self.assertEqual(tlm("INST", "HEALTH_STATUS", "TEMP1"), -100.0)
        self.assertEqual(tlm_raw("INST", "HEALTH_STATUS", "TEMP1"), 0)
        self.assertEqual(tlm_formatted("INST", "HEALTH_STATUS", "TEMP1"), "-100.000 C")
        self.assertEqual(tlm_with_units("INST", "HEALTH_STATUS", "TEMP1"), "-100.000 C")

    def test_complains_if_too_many_parameters(self):
        with self.assertRaisesRegex(RuntimeError, "Invalid number of arguments"):
            tlm("INST", "HEALTH_STATUS", "TEMP1", "TEMP2")

    def test_returns_the_value_using_latest(self):
        now = datetime.now(timezone.utc)
        packet = System.telemetry.packet("INST", "IMAGE")
        packet.received_time = now
        packet.write("CCSDSVER", 1)
        json_hash = CvtModel.build_json_from_packet(packet)
        CvtModel.set(
            json_hash,
            packet.target_name,
            packet.packet_name,
            scope="DEFAULT",
        )
        packet = System.telemetry.packet("INST", "ADCS")
        packet.received_time = now + timedelta(seconds=1)
        packet.write("CCSDSVER", 2)
        json_hash = CvtModel.build_json_from_packet(packet)
        CvtModel.set(
            json_hash,
            packet.target_name,
            packet.packet_name,
            scope="DEFAULT",
        )
        time.sleep(0.01)  # Allow the writes to happen
        self.assertEqual(tlm("INST LATEST CCSDSVER"), 2)
        # Ensure case doesn't matter ... it still works
        self.assertEqual(tlm("inst Latest CcsdsVER"), 2)

    # set_tlm
    def test_set_tlm_complains_about_unknown_targets_packets_and_parameters(self):
        with self.assertRaisesRegex(RuntimeError, "does not exist"):
            set_tlm("BLAH HEALTH_STATUS COLLECTS = 1")
        with self.assertRaisesRegex(RuntimeError, "does not exist"):
            set_tlm("INST UNKNOWN COLLECTS = 1")
        with self.assertRaisesRegex(RuntimeError, "does not exist"):
            set_tlm("INST HEALTH_STATUS BLAH = 1")
        with self.assertRaisesRegex(RuntimeError, "does not exist"):
            set_tlm("BLAH", "HEALTH_STATUS", "COLLECTS", 1)
        with self.assertRaisesRegex(RuntimeError, "does not exist"):
            set_tlm("INST", "UNKNOWN", "COLLECTS", 1)
        with self.assertRaisesRegex(RuntimeError, "does not exist"):
            set_tlm("INST", "HEALTH_STATUS", "BLAH", 1)

    def test_set_tlm_complains_with_too_many_parameters(self):
        with self.assertRaisesRegex(RuntimeError, "Invalid number of arguments"):
            set_tlm("INST", "HEALTH_STATUS", "TEMP1", "TEMP2", 0.0)

    def test_set_tlm_complains_with_unknown_types(self):
        with self.assertRaisesRegex(RuntimeError, "Unknown type 'BLAH'"):
            set_tlm("INST", "HEALTH_STATUS", "TEMP1", 0.0, type="BLAH")

    def test_set_tlm_processes_a_string(self):
        set_tlm("inst Health_Status temp1 = 0.0")  # match doesn't matter:
        self.assertEqual(tlm("INST HEALTH_STATUS TEMP1"), (0.0))
        set_tlm("INST HEALTH_STATUS TEMP1 = 100.0")
        self.assertEqual(tlm("INST HEALTH_STATUS TEMP1"), (100.0))

    def test_set_tlm_processes_parameters(self):
        set_tlm("inst", "Health_Status", "Temp1", 0.0)  # match doesn't matter:
        self.assertEqual(tlm("INST HEALTH_STATUS TEMP1"), (0.0))
        set_tlm("INST", "HEALTH_STATUS", "TEMP1", -50.0)
        self.assertEqual(tlm("INST HEALTH_STATUS TEMP1"), (-50.0))

    def test_set_tlm_sets_the_value_in_the_given_scope(self):
        # https://github.com/OpenC3/cosmos/issues/4288
        with (
            patch(
                "openc3.api.tlm_api._set_tlm_process_args",
                return_value=("INST", "HEALTH_STATUS", "TEMP1", 5),
            ),
            patch("openc3.api.tlm_api.CvtModel.set_item") as set_item,
        ):
            set_tlm("INST HEALTH_STATUS TEMP1 = 5", scope="OTHER")
            set_item.assert_called_once_with("INST", "HEALTH_STATUS", "TEMP1", 5, "CONVERTED", scope="OTHER")

    def test_set_tlm_sets_raw_telemetry(self):
        set_tlm("INST HEALTH_STATUS TEMP1 = 10.0", type="RAW")
        self.assertEqual(tlm("INST HEALTH_STATUS TEMP1", type="RAW"), 10.0)
        set_tlm("INST", "HEALTH_STATUS", "TEMP1", 0.0, type="RAW")
        self.assertEqual(tlm("INST HEALTH_STATUS TEMP1", type="RAW"), 0.0)
        set_tlm("INST HEALTH_STATUS ARY = [1,2,3]", type="RAW")
        self.assertEqual(tlm("INST HEALTH_STATUS ARY", type="RAW"), [1, 2, 3])

    def test_set_tlm_sets_converted_telemetry(self):
        set_tlm("INST HEALTH_STATUS TEMP1 = 10.0", type="CONVERTED")
        self.assertEqual(tlm("INST HEALTH_STATUS TEMP1"), 10.0)
        set_tlm("INST", "HEALTH_STATUS", "TEMP1", 0.0, type="CONVERTED")
        self.assertEqual(tlm("INST HEALTH_STATUS TEMP1"), 0.0)
        set_tlm("INST HEALTH_STATUS ARY = [1,2,3]", type="CONVERTED")
        self.assertEqual(tlm("INST HEALTH_STATUS ARY"), [1, 2, 3])

    def test_set_tlm_sets_formatted_telemetry(self):
        set_tlm("INST HEALTH_STATUS TEMP1 = '10.000'", type="FORMATTED")
        self.assertEqual(tlm("INST HEALTH_STATUS TEMP1", type="FORMATTED"), "10.000")
        set_tlm("INST", "HEALTH_STATUS", "TEMP1", 0.0, type="FORMATTED")  # Float
        self.assertEqual(tlm("INST HEALTH_STATUS TEMP1", type="FORMATTED"), "0.0")  # String
        set_tlm("INST HEALTH_STATUS ARY = '[1,2,3]'", type="FORMATTED")
        self.assertEqual(tlm("INST HEALTH_STATUS ARY", type="FORMATTED"), "[1,2,3]")

    def test_set_tlm_sets_with_units_telemetry(self):
        set_tlm("INST HEALTH_STATUS TEMP1 = '10.0 C'", type="WITH_UNITS")
        self.assertEqual(tlm("INST HEALTH_STATUS TEMP1", type="WITH_UNITS"), "10.0 C")
        set_tlm("INST", "HEALTH_STATUS", "TEMP1", 0.0, type="WITH_UNITS")  # Float
        self.assertEqual(tlm("INST HEALTH_STATUS TEMP1", type="WITH_UNITS"), "0.0")  # String
        set_tlm("INST HEALTH_STATUS ARY = '[1,2,3]'", type="WITH_UNITS")
        self.assertEqual(tlm("INST HEALTH_STATUS ARY", type="WITH_UNITS"), "[1,2,3]")

    def decom_stuff(self):
        model = MicroserviceModel(
            name="DEFAULT__DECOM__INST_INT",
            scope="DEFAULT",
            topics=[
                "DEFAULT__TELEMETRY__{INST}__HEALTH_STATUS",
                "DEFAULT__TELEMETRY__{SYSTEM}__META",
            ],
            target_names=["INST"],
        )
        model.create()
        self.dm = DecomMicroservice("DEFAULT__DECOM__INST_INT")
        self.dm_thread = threading.Thread(target=self.dm.run)
        self.dm_thread.start()
        packet = System.telemetry.packet("INST", "HEALTH_STATUS")
        TelemetryTopic.write_packet(packet, scope="DEFAULT")
        # Wait until the microservice run loop has actually started and decommed
        # the packet just written (count increments) before returning. A fixed
        # 0.001s sleep was racy: callers immediately call inject_tlm, which writes
        # to the DECOMINTERFACE topic and waits up to 5s for an ack -- if the run
        # loop had not started reading yet on a loaded CI runner the ack could be
        # delayed past that timeout. It also makes RECEIVED_COUNT deterministic:
        # a late decom of this packet could otherwise overwrite the count after
        # an inject_tlm had already bumped it.
        start = time.time()
        while self.dm.count < 1 and (time.time() - start) < 5:
            time.sleep(0.001)

    def test_inject_tlm_complains_about_non_existant_targets(self):
        with self.assertRaisesRegex(RuntimeError, "Packet definition 'BLAH HEALTH_STATUS' does not exist"):
            inject_tlm("BLAH", "HEALTH_STATUS")

    def test_inject_tlm_complains_about_non_existant_packets(self):
        with self.assertRaisesRegex(RuntimeError, "Packet definition 'INST BLAH' does not exist"):
            inject_tlm("INST", "BLAH")

    def test_inject_tlm_complains_about_non_existant_items(self):
        with self.assertRaisesRegex(RuntimeError, r"Item\(s\) 'INST HEALTH_STATUS BLAH' does not exist"):
            inject_tlm("INST", "HEALTH_STATUS", {"BLAH": 0})

    def test_inject_tlm_complains_about_bad_types(self):
        with self.assertRaisesRegex(RuntimeError, "Unknown type 'BLAH'"):
            inject_tlm("INST", "HEALTH_STATUS", {"TEMP1": 0}, type="BLAH")

    @patch("openc3.api.tlm_api.InterfaceTopic")
    def test_inject_tlm_uses_the_interface(self, obj):
        model = InterfaceModel(
            name="INST_INT",
            scope="DEFAULT",
            target_names=["INST"],
            cmd_target_names=["INST"],
            tlm_target_names=["INST"],
        )
        model.create()
        inject_tlm("INST", "HEALTH_STATUS", {"TEMP1": 5})
        time.sleep(0.1)
        obj.inject_tlm.assert_called_once()

    @patch("openc3.microservices.microservice.System")
    def test_inject_tlm_injects_a_packet_into_target_without_an_interface(self, mock_system):
        self.decom_stuff()
        try:
            # Case doesn't matter
            inject_tlm("inst", "Health_Status", {"temp1": 10, "Temp2": 20}, type="CONVERTED")
            time.sleep(0.1)
            self.assertAlmostEqual(tlm("INST HEALTH_STATUS TEMP1"), 10.0, delta=0.1)
            self.assertAlmostEqual(tlm("INST HEALTH_STATUS TEMP2"), 20.0, delta=0.1)

            inject_tlm("INST", "HEALTH_STATUS", {"TEMP1": 0, "TEMP2": 0}, type="RAW")
            time.sleep(0.1)
            self.assertEqual(tlm("INST HEALTH_STATUS TEMP1"), (-100.0))
            self.assertEqual(tlm("INST HEALTH_STATUS TEMP2"), (-100.0))
        finally:
            self.dm.shutdown()

    @patch("openc3.microservices.microservice.System")
    def test_inject_tlm_bumps_the_received_count(self, mock_system):
        self.decom_stuff()
        try:
            inject_tlm("INST", "HEALTH_STATUS")
            time.sleep(0.1)
            self.assertEqual(tlm("INST HEALTH_STATUS RECEIVED_COUNT"), 1)
            inject_tlm("INST", "HEALTH_STATUS")
            time.sleep(0.1)
            self.assertEqual(tlm("INST HEALTH_STATUS RECEIVED_COUNT"), 2)
            inject_tlm("INST", "HEALTH_STATUS")
            time.sleep(0.1)
            self.assertEqual(tlm("INST HEALTH_STATUS RECEIVED_COUNT"), 3)
        finally:
            self.dm.shutdown()

    @patch("openc3.microservices.microservice.System")
    def test_inject_tlm_raises_error_for_derived_item_without_write_conversion(self, mock_system):
        self.decom_stuff()
        try:
            with self.assertRaises(RuntimeError) as context:
                inject_tlm("INST", "HEALTH_STATUS", {"RECEIVED_TIMESECONDS": 123.0})
            self.assertIsInstance(context.exception.args[0], str)
            self.assertIn("Cannot write DERIVED item", context.exception.args[0])
        finally:
            self.dm.shutdown()

    @patch("openc3.microservices.microservice.System")
    def test_inject_tlm_does_not_update_cvt_when_stored_is_true(self, mock_system):
        self.decom_stuff()
        try:
            inject_tlm("INST", "HEALTH_STATUS", {"TEMP1": 50}, type="CONVERTED")
            time.sleep(0.1)
            self.assertAlmostEqual(tlm("INST HEALTH_STATUS TEMP1"), 50.0, delta=0.1)

            inject_tlm("INST", "HEALTH_STATUS", {"TEMP1": 99}, type="CONVERTED", stored=True)
            time.sleep(0.1)
            # CVT should still have the old value since stored packets don't update CVT
            self.assertAlmostEqual(tlm("INST HEALTH_STATUS TEMP1"), 50.0, delta=0.1)

            inject_tlm("INST", "HEALTH_STATUS", {"TEMP1": 99}, type="CONVERTED", stored=False)
            time.sleep(0.1)
            self.assertAlmostEqual(tlm("INST HEALTH_STATUS TEMP1"), 99.0, delta=0.1)
        finally:
            self.dm.shutdown()

    # override_tlm
    def test_overrides_complains_about_unknown_targets_packets_and_parameters(self):
        with self.assertRaisesRegex(RuntimeError, "does not exist"):
            override_tlm("BLAH HEALTH_STATUS COLLECTS = 1")
        with self.assertRaisesRegex(RuntimeError, "does not exist"):
            override_tlm("INST UNKNOWN COLLECTS = 1")
        with self.assertRaisesRegex(RuntimeError, "does not exist"):
            override_tlm("INST HEALTH_STATUS BLAH = 1")
        with self.assertRaisesRegex(RuntimeError, "does not exist"):
            override_tlm("BLAH", "HEALTH_STATUS", "COLLECTS", 1)
        with self.assertRaisesRegex(RuntimeError, "does not exist"):
            override_tlm("INST", "UNKNOWN", "COLLECTS", 1)
        with self.assertRaisesRegex(RuntimeError, "does not exist"):
            override_tlm("INST", "HEALTH_STATUS", "BLAH", 1)

    def test_overrides_and_normalizes_latest_in_every_packet_which_contains_the_item(self):
        packet_names = TargetModel.get_item_to_packet_map("INST", scope="DEFAULT")["CCSDSSEQCNT"]
        self.assertGreater(len(packet_names), 1)
        override_tlm("INST LATEST CCSDSSEQCNT = 5", type="RAW")
        self.assertCountEqual([o["packet_name"] for o in get_overrides()], packet_names)
        for packet_name in packet_names:
            self.assertEqual(tlm("INST", packet_name, "CCSDSSEQCNT", type="RAW"), 5)
        normalize_tlm("INST LATEST CCSDSSEQCNT")
        self.assertEqual(get_overrides(), [])

    def test_overrides_complains_with_too_many_parameters(self):
        with self.assertRaisesRegex(RuntimeError, "Invalid number of arguments"):
            override_tlm("INST", "HEALTH_STATUS", "TEMP1", "TEMP2", 0.0)

    def test_overrides_all_values(self):
        self.assertEqual(tlm("INST", "HEALTH_STATUS", "TEMP1", type="RAW"), (0))
        self.assertEqual(tlm("INST", "HEALTH_STATUS", "TEMP1", type="CONVERTED"), -100.0)
        self.assertEqual(tlm("INST", "HEALTH_STATUS", "TEMP1", type="FORMATTED"), ("-100.000 C"))
        self.assertEqual(tlm("INST", "HEALTH_STATUS", "TEMP1", type="WITH_UNITS"), ("-100.000 C"))
        # Case doesn't matter
        override_tlm("inst Health_Status Temp1 = 10")
        self.assertEqual(tlm("INST", "HEALTH_STATUS", "TEMP1", type="RAW"), (10))
        self.assertEqual(tlm("INST", "HEALTH_STATUS", "TEMP1", type="CONVERTED"), (10))
        self.assertEqual(tlm("INST", "HEALTH_STATUS", "TEMP1", type="FORMATTED"), ("10"))
        self.assertEqual(tlm("INST", "HEALTH_STATUS", "TEMP1", type="WITH_UNITS"), ("10"))
        override_tlm("INST", "HEALTH_STATUS", "TEMP1", 5.0)  # other syntax
        self.assertEqual(tlm("INST", "HEALTH_STATUS", "TEMP1", type="RAW"), (5.0))
        self.assertEqual(tlm("INST", "HEALTH_STATUS", "TEMP1", type="CONVERTED"), (5.0))
        self.assertEqual(tlm("INST", "HEALTH_STATUS", "TEMP1", type="FORMATTED"), ("5.0"))
        self.assertEqual(tlm("INST", "HEALTH_STATUS", "TEMP1", type="WITH_UNITS"), ("5.0"))
        # NOTE: As a user you can override with weird values and this is allowed
        override_tlm("INST", "HEALTH_STATUS", "TEMP1", "what?")
        self.assertEqual(tlm("INST", "HEALTH_STATUS", "TEMP1", type="RAW"), ("what?"))
        self.assertEqual(tlm("INST", "HEALTH_STATUS", "TEMP1", type="CONVERTED"), ("what?"))
        self.assertEqual(tlm("INST", "HEALTH_STATUS", "TEMP1", type="FORMATTED"), ("what?"))
        self.assertEqual(tlm("INST", "HEALTH_STATUS", "TEMP1", type="WITH_UNITS"), ("what?"))
        normalize_tlm("INST HEALTH_STATUS TEMP1")

    def test_overrides_all_array_values(self):
        self.assertEqual(
            tlm("INST", "HEALTH_STATUS", "ARY", type="RAW"),
            ([0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
        )
        self.assertEqual(
            tlm("INST", "HEALTH_STATUS", "ARY", type="CONVERTED"),
            ([0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
        )
        self.assertEqual(
            tlm("INST", "HEALTH_STATUS", "ARY", type="FORMATTED"),
            ("['0 V', '0 V', '0 V', '0 V', '0 V', '0 V', '0 V', '0 V', '0 V', '0 V']"),
        )
        self.assertEqual(
            tlm("INST", "HEALTH_STATUS", "ARY", type="WITH_UNITS"),
            ("['0 V', '0 V', '0 V', '0 V', '0 V', '0 V', '0 V', '0 V', '0 V', '0 V']"),
        )
        override_tlm("INST HEALTH_STATUS ARY = [1,2,3]")
        self.assertEqual(tlm("INST", "HEALTH_STATUS", "ARY", type="RAW"), ([1, 2, 3]))
        self.assertEqual(tlm("INST", "HEALTH_STATUS", "ARY"), ([1, 2, 3]))
        self.assertEqual(tlm("INST", "HEALTH_STATUS", "ARY", type="FORMATTED"), ("[1, 2, 3]"))
        self.assertEqual(tlm("INST", "HEALTH_STATUS", "ARY", type="WITH_UNITS"), ("[1, 2, 3]"))  # NOTE: 'V' not applied
        normalize_tlm("INST HEALTH_STATUS ARY")

    def test_overrides_raw_values(self):
        self.assertEqual(tlm("INST", "HEALTH_STATUS", "TEMP1", type="RAW"), 0)
        override_tlm("INST", "HEALTH_STATUS", "TEMP1", 5.0, type="RAW")
        self.assertEqual(tlm("INST", "HEALTH_STATUS", "TEMP1", type="RAW"), 5.0)
        set_tlm("INST", "HEALTH_STATUS", "TEMP1", 10.0, type="RAW")
        self.assertEqual(tlm("INST", "HEALTH_STATUS", "TEMP1", type="RAW"), 5.0)
        normalize_tlm("INST HEALTH_STATUS TEMP1")

    def test_overrides_converted_values(self):
        self.assertEqual(tlm("INST HEALTH_STATUS TEMP1"), -100.0)
        override_tlm("INST HEALTH_STATUS TEMP1 = 60.0", type="CONVERTED")
        self.assertEqual(tlm("INST HEALTH_STATUS TEMP1"), 60.0)
        override_tlm("INST HEALTH_STATUS TEMP1 = 50.0", type="CONVERTED")
        self.assertEqual(tlm("INST HEALTH_STATUS TEMP1"), 50.0)
        set_tlm("INST HEALTH_STATUS TEMP1 = 10.0")
        self.assertEqual(tlm("INST HEALTH_STATUS TEMP1"), 50.0)
        normalize_tlm("INST HEALTH_STATUS TEMP1")

    def test_overrides_formatted_values(self):
        self.assertEqual(tlm("INST", "HEALTH_STATUS", "TEMP1", type="FORMATTED"), "-100.000 C")
        override_tlm("INST", "HEALTH_STATUS", "TEMP1", "5.000", type="FORMATTED")
        self.assertEqual(tlm("INST", "HEALTH_STATUS", "TEMP1", type="FORMATTED"), "5.000")
        set_tlm("INST", "HEALTH_STATUS", "TEMP1", "10.000", type="FORMATTED")
        self.assertEqual(tlm("INST", "HEALTH_STATUS", "TEMP1", type="FORMATTED"), "5.000")
        normalize_tlm("INST HEALTH_STATUS TEMP1")

    def test_overrides_with_units_values(self):
        self.assertEqual(tlm("INST", "HEALTH_STATUS", "TEMP1", type="WITH_UNITS"), "-100.000 C")
        override_tlm("INST", "HEALTH_STATUS", "TEMP1", "5.00 C", type="WITH_UNITS")
        self.assertEqual(tlm("INST", "HEALTH_STATUS", "TEMP1", type="WITH_UNITS"), "5.00 C")
        set_tlm("INST", "HEALTH_STATUS", "TEMP1", 10.0, type="WITH_UNITS")
        self.assertEqual(tlm("INST", "HEALTH_STATUS", "TEMP1", type="WITH_UNITS"), "5.00 C")
        normalize_tlm("INST HEALTH_STATUS TEMP1")

    # get_overrides
    def test_get_overrides_returns_empty_array_with_no_overrides(self):
        self.assertEqual(get_overrides(), ([]))

    def test_returns_all_overrides(self):
        override_tlm("INST HEALTH_STATUS temp1 = 10")
        override_tlm("INST HEALTH_STATUS ARY = [1,2,3]", type="RAW")
        overrides = get_overrides()
        self.assertEqual(len(overrides), 4)  # 3 for TEMP1 and 1 for ARY
        self.assertEqual(
            overrides[0],
            (
                {
                    "target_name": "INST",
                    "packet_name": "HEALTH_STATUS",
                    "item_name": "TEMP1",
                    "value_type": "RAW",
                    "value": 10,
                }
            ),
        )
        self.assertEqual(
            overrides[1],
            (
                {
                    "target_name": "INST",
                    "packet_name": "HEALTH_STATUS",
                    "item_name": "TEMP1",
                    "value_type": "CONVERTED",
                    "value": 10,
                }
            ),
        )
        self.assertEqual(
            overrides[2],
            (
                {
                    "target_name": "INST",
                    "packet_name": "HEALTH_STATUS",
                    "item_name": "TEMP1",
                    "value_type": "FORMATTED",
                    "value": "10",
                }
            ),
        )
        self.assertEqual(
            overrides[3],
            (
                {
                    "target_name": "INST",
                    "packet_name": "HEALTH_STATUS",
                    "item_name": "ARY",
                    "value_type": "RAW",
                    "value": [1, 2, 3],
                }
            ),
        )

    # normalize_tlm
    def test_normalize_tlm_complains_about_unknown_targets_packets_and_parameters(self):
        with self.assertRaisesRegex(RuntimeError, "does not exist"):
            normalize_tlm("BLAH HEALTH_STATUS COLLECTS")
        with self.assertRaisesRegex(RuntimeError, "does not exist"):
            normalize_tlm("INST UNKNOWN COLLECTS")
        with self.assertRaisesRegex(RuntimeError, "does not exist"):
            normalize_tlm("INST HEALTH_STATUS BLAH")
        with self.assertRaisesRegex(RuntimeError, "does not exist"):
            normalize_tlm("BLAH", "HEALTH_STATUS", "COLLECTS")
        with self.assertRaisesRegex(RuntimeError, "does not exist"):
            normalize_tlm("INST", "UNKNOWN", "COLLECTS")
        with self.assertRaisesRegex(RuntimeError, "does not exist"):
            normalize_tlm("INST", "HEALTH_STATUS", "BLAH")

    def test_normalize_tlm_complains_with_too_many_parameters(self):
        with self.assertRaisesRegex(RuntimeError, "Invalid number of arguments"):
            normalize_tlm("INST", "HEALTH_STATUS", "TEMP1", "TEMP2")

    def test_normalize_tlm_clears_all_overrides(self):
        override_tlm("INST", "HEALTH_STATUS", "TEMP1", 5.0, type="RAW")
        override_tlm("INST", "HEALTH_STATUS", "TEMP1", 50.0, type="CONVERTED")
        override_tlm("INST", "HEALTH_STATUS", "TEMP1", "50.00", type="FORMATTED")
        override_tlm("INST", "HEALTH_STATUS", "TEMP1", "50.00 F", type="WITH_UNITS")
        self.assertEqual(tlm("INST", "HEALTH_STATUS", "TEMP1", type="RAW"), (5.0))
        self.assertEqual(tlm("INST", "HEALTH_STATUS", "TEMP1", type="CONVERTED"), (50.0))
        self.assertEqual(tlm("INST", "HEALTH_STATUS", "TEMP1", type="FORMATTED"), ("50.00 F"))
        self.assertEqual(tlm("INST", "HEALTH_STATUS", "TEMP1", type="WITH_UNITS"), ("50.00 F"))
        normalize_tlm("INST", "HEALTH_STATUS", "temp1")
        self.assertEqual(tlm("INST", "HEALTH_STATUS", "TEMP1", type="RAW"), (0))
        self.assertEqual(tlm("INST", "HEALTH_STATUS", "TEMP1", type="CONVERTED"), -100.0)
        self.assertEqual(tlm("INST", "HEALTH_STATUS", "TEMP1", type="FORMATTED"), ("-100.000 C"))
        self.assertEqual(tlm("INST", "HEALTH_STATUS", "TEMP1", type="WITH_UNITS"), ("-100.000 C"))

    # get_tlm_buffer
    def test_get_tlm_buffer_returns_a_telemetry_packet_buffer(self):
        buffer = b"\x01\x02\x03\x04"
        packet = System.telemetry.packet("INST", "HEALTH_STATUS")
        packet.buffer = buffer
        TelemetryTopic.write_packet(packet, scope="DEFAULT")
        output = get_tlm_buffer("INST", "Health_Status")
        self.assertEqual(output["buffer"][0:4], buffer)
        output = get_tlm_buffer("INST Health_Status")
        self.assertEqual(output["buffer"][0:4], buffer)

    def test_get_tlm_buffer_returns_a_subpacket_buffer_from_the_decom_microservice(self):
        # DecomInterfaceTopic.get_tlm_buffer already decodes the keys to str
        msg_hash = {"target_name": "INST", "packet_name": "HEALTH_STATUS", "buffer": b"\x01\x02", "stored": False}
        with (
            patch("openc3.api.tlm_api.TargetModel.packet", return_value={"subpacket": True}),
            patch("openc3.api.tlm_api.DecomInterfaceTopic.get_tlm_buffer", return_value=msg_hash) as get_buffer,
        ):
            output = get_tlm_buffer("INST", "HEALTH_STATUS", timeout=2)
        get_buffer.assert_called_once_with("INST", "HEALTH_STATUS", timeout=2, scope="DEFAULT")
        self.assertEqual(output, msg_hash)

    def test_get_tlm_buffer_returns_none_for_no_current_packet(self):
        output = get_tlm_buffer("INST", "MECH")
        self.assertIsNone(output)
        output = get_tlm_buffer("INST   MECH")
        self.assertIsNone(output)

    # get_all_tlm
    def test_get_all_tlm_raises_if_the_target_does_not_exist(self):
        with self.assertRaisesRegex(RuntimeError, r"Target 'BLAH' does not exist.*\(TargetModel\)"):
            get_all_tlm("BLAH", scope="DEFAULT")

    def test_get_all_tlm_returns_an_array_of_all_packet_hashes(self):
        pkts = get_all_tlm("inst", scope="DEFAULT")
        self.assertEqual(type(pkts), list)
        names = []
        for pkt in pkts:
            self.assertEqual(type(pkt), dict)
            self.assertEqual(pkt["target_name"], "INST")
            names.append(pkt["packet_name"])
        self.assertIn("ADCS", names)
        self.assertIn("HEALTH_STATUS", names)
        self.assertIn("PARAMS", names)
        self.assertIn("IMAGE", names)
        self.assertIn("MECH", names)

    # get_all_tlm_names
    def test_get_all_tlm_names_returns_an_empty_array_if_the_target_does_not_exist(
        self,
    ):
        self.assertEqual(get_all_tlm_names("BLAH"), [])

    def test_get_all_tlm_names_returns_an_array_of_all_packet_names(self):
        names = get_all_tlm_names("inst", scope="DEFAULT")
        print(names)
        self.assertEqual(type(names), list)
        self.assertIn("ADCS", names)
        self.assertIn("HEALTH_STATUS", names)
        self.assertIn("PARAMS", names)
        self.assertIn("IMAGE", names)
        self.assertIn("MECH", names)
        self.assertNotIn("HIDDEN", names)
        names = get_all_tlm_names("inst", hidden=True, scope="DEFAULT")
        print(names)
        self.assertEqual(type(names), list)
        self.assertIn("ADCS", names)
        self.assertIn("HEALTH_STATUS", names)
        self.assertIn("PARAMS", names)
        self.assertIn("IMAGE", names)
        self.assertIn("MECH", names)
        self.assertIn("HIDDEN", names)

    # get_all_tlm_item_names
    def test_get_all_tlm_item_names_returns_an_empty_array_if_the_target_does_not_exist(
        self,
    ):
        self.assertEqual(get_all_tlm_item_names("BLAH"), [])

    def test_get_all_tlm_item_names_returns_an_array_of_all_item_names(self):
        items = get_all_tlm_item_names("INST", scope="DEFAULT")
        self.assertEqual(type(items), list)
        self.assertEqual(len(items), 65)
        self.assertIn("ARY", items)
        self.assertIn("ATTPROGRESS", items)
        self.assertIn("BLOCKTEST", items)
        self.assertIn("CCSDSAPID", items)
        self.assertTrue(all(isinstance(item, str) for item in items))
        # A second call reads the existing list rather than rebuilding it
        items = get_all_tlm_item_names("INST", scope="DEFAULT")
        self.assertIn("ARY", items)
        self.assertTrue(all(isinstance(item, str) for item in items))

    # get_tlm
    def test_get_tlm_raises_if_the_target_or_packet_do_not_exist(self):
        with self.assertRaisesRegex(RuntimeError, "Packet definition 'BLAH HEALTH_STATUS' does not exist"):
            get_tlm("BLAH", "HEALTH_STATUS", scope="DEFAULT")
        with self.assertRaisesRegex(RuntimeError, "Packet definition 'INST BLAH' does not exist"):
            get_tlm("INST BLAH", scope="DEFAULT")

    def test_get_tlm_returns_a_packet_hash(self):
        pkt = get_tlm("inst", "Health_Status", scope="DEFAULT")
        self.assertEqual(type(pkt), dict)
        self.assertEqual(pkt["target_name"], "INST")
        self.assertEqual(pkt["packet_name"], "HEALTH_STATUS")
        pkt = get_tlm("inst   Health_Status", scope="DEFAULT")
        self.assertEqual(type(pkt), dict)

    def test_get_telemetry_forwards_scope_to_get_tlm(self):
        with patch.object(TargetModel, "packet", return_value={"packet_name": "HEALTH_STATUS"}) as packet:
            with self.assertWarns(FutureWarning):
                get_telemetry("INST", "HEALTH_STATUS", scope="OTHER")
            packet.assert_called_with("INST", "HEALTH_STATUS", scope="OTHER")
            with self.assertWarns(FutureWarning):
                get_telemetry("INST HEALTH_STATUS", scope="OTHER")
            packet.assert_called_with("INST", "HEALTH_STATUS", scope="OTHER")

    def test_inject_tlm_received_time_is_keyword_only(self):
        # A positional received_time would be ambiguous with the positional scope before it
        received_time = inspect.signature(inject_tlm).parameters["received_time"]
        self.assertEqual(received_time.kind, inspect.Parameter.KEYWORD_ONLY)

    # get_item
    def test_get_item_raises_if_the_target_or_packet_or_item_do_not_exist(self):
        with self.assertRaisesRegex(RuntimeError, "Packet definition 'BLAH HEALTH_STATUS' does not exist"):
            get_item("BLAH", "HEALTH_STATUS", "CCSDSVER", scope="DEFAULT")
        with self.assertRaisesRegex(RuntimeError, "Packet definition 'INST BLAH' does not exist"):
            get_item("INST BLAH CCSDSVER", scope="DEFAULT")
        with self.assertRaisesRegex(RuntimeError, r"Item 'INST HEALTH_STATUS BLAH' does not exist \(TargetModel\)"):
            get_item("INST", "HEALTH_STATUS", "BLAH", scope="DEFAULT")
        with self.assertRaisesRegex(RuntimeError, "ERROR: Target name, packet name and item name required."):
            get_item("INST HEALTH_STATUS", scope="DEFAULT")

    def test_get_item_complains_about_only_target(self):
        with self.assertRaisesRegex(
            RuntimeError,
            re.escape("Target name, packet name and item name required"),
        ):
            get_item("INST")

    def test_get_item_complains_about_only_target_packet(self):
        with self.assertRaisesRegex(
            RuntimeError,
            re.escape("Invalid number of arguments (2) passed to get_item"),
        ):
            get_item("INST", "HEALTH_STATUS")

    def test_get_item_complains_about_extra_params(self):
        with self.assertRaisesRegex(
            RuntimeError,
            re.escape("Invalid number of arguments (4) passed to get_item"),
        ):
            get_item("INST", "HEALTH_STATUS", "TEMP1", "TEMP2")

    def test_get_item_returns_an_item_hash(self):
        item = get_item("inst", "Health_Status", "CcsdsVER", scope="DEFAULT")
        self.assertEqual(type(item), dict)
        self.assertEqual(item["name"], "CCSDSVER")
        self.assertEqual(item["bit_offset"], 0)
        item = get_item("inst   Health_Status   CcsdsVER", scope="DEFAULT")
        self.assertEqual(type(item), dict)

    # get_tlm_packet
    def test_complains_about_non_existant_targets(self):
        with self.assertRaisesRegex(RuntimeError, "Packet definition 'BLAH HEALTH_STATUS' does not exist"):
            get_tlm_packet("BLAH", "HEALTH_STATUS")

    def test_complains_about_non_existant_packets(self):
        with self.assertRaisesRegex(RuntimeError, "Packet definition 'INST BLAH' does not exist"):
            get_tlm_packet("INST BLAH")

    def test_complains_using_latest(self):
        with self.assertRaisesRegex(RuntimeError, "LATEST is not supported by get_tlm_packet"):
            get_tlm_packet("INST", "LATEST")

    def test_complains_about_non_existant_value_types(self):
        with self.assertRaisesRegex(TypeError, "Unknown type 'MINE' for INST HEALTH_STATUS"):
            get_tlm_packet("INST HEALTH_STATUS", type="MINE")

    def test_reads_all_telemetry_items_as_converted_with_their_limits_states(self):
        vals = get_tlm_packet("inst", "Health_Status")
        # Spot check a few
        self.assertEqual(vals[11][0], "TEMP1")
        self.assertEqual(vals[11][1], -100.0)
        self.assertEqual(vals[11][2], "RED_LOW")
        self.assertEqual(vals[12][0], "TEMP2")
        self.assertEqual(vals[12][1], -100.0)
        self.assertEqual(vals[12][2], "RED_LOW")
        self.assertEqual(vals[13][0], "TEMP3")
        self.assertEqual(vals[13][1], -100.0)
        self.assertEqual(vals[13][2], "RED_LOW")
        self.assertEqual(vals[14][0], "TEMP4")
        self.assertEqual(vals[14][1], -100.0)
        self.assertEqual(vals[14][2], "RED_LOW")
        # Derived items are last (after BRACKET[0], 1BIT, 63BITS, 64BITS)
        self.assertEqual(vals[27][0], "PACKET_TIMESECONDS")
        self.assertGreater(vals[27][1], 0)
        self.assertIsNone(vals[27][2])
        self.assertEqual(vals[28][0], "PACKET_TIMEFORMATTED")
        self.assertEqual(
            vals[28][1].split(" ")[0],
            formatted(datetime.now(timezone.utc)).split(" ")[0],
        )  # Match the date
        self.assertIsNone(vals[28][2])
        self.assertEqual(vals[29][0], "RECEIVED_TIMESECONDS")
        self.assertGreater(vals[29][1], 0)
        self.assertIsNone(vals[29][2])
        self.assertEqual(vals[30][0], "RECEIVED_TIMEFORMATTED")
        self.assertEqual(
            vals[30][1].split(" ")[0],
            formatted(datetime.now(timezone.utc)).split(" ")[0],
        )  # Match the date
        self.assertIsNone(vals[30][2])
        self.assertEqual(vals[31][0], "RECEIVED_COUNT")
        self.assertEqual(vals[31][1], 0)
        self.assertIsNone(vals[31][2])

    def test_reads_all_telemetry_items_as_raw(self):
        vals = get_tlm_packet("INST   HEALTH_STATUS", type="RAW")
        self.assertEqual(vals[11][0], "TEMP1")
        self.assertEqual(vals[11][1], 0)
        self.assertEqual(vals[11][2], "RED_LOW")
        self.assertEqual(vals[12][0], "TEMP2")
        self.assertEqual(vals[12][1], 0)
        self.assertEqual(vals[12][2], "RED_LOW")
        self.assertEqual(vals[13][0], "TEMP3")
        self.assertEqual(vals[13][1], 0)
        self.assertEqual(vals[13][2], "RED_LOW")
        self.assertEqual(vals[14][0], "TEMP4")
        self.assertEqual(vals[14][1], 0)
        self.assertEqual(vals[14][2], "RED_LOW")

    def test_reads_all_telemetry_items_as_formatted(self):
        vals = get_tlm_packet("INST", "HEALTH_STATUS", type="FORMATTED")
        self.assertEqual(vals[11][0], "TEMP1")
        self.assertEqual(vals[11][1], "-100.000 C")
        self.assertEqual(vals[11][2], "RED_LOW")
        self.assertEqual(vals[12][0], "TEMP2")
        self.assertEqual(vals[12][1], "-100.000 C")
        self.assertEqual(vals[12][2], "RED_LOW")
        self.assertEqual(vals[13][0], "TEMP3")
        self.assertEqual(vals[13][1], "-100.000 C")
        self.assertEqual(vals[13][2], "RED_LOW")
        self.assertEqual(vals[14][0], "TEMP4")
        self.assertEqual(vals[14][1], "-100.000 C")
        self.assertEqual(vals[14][2], "RED_LOW")

    def test_reads_all_telemetry_items_as_with_units(self):
        vals = get_tlm_packet("INST HEALTH_STATUS", type="WITH_UNITS")
        self.assertEqual(vals[11][0], "TEMP1")
        self.assertEqual(vals[11][1], "-100.000 C")
        self.assertEqual(vals[11][2], "RED_LOW")
        self.assertEqual(vals[12][0], "TEMP2")
        self.assertEqual(vals[12][1], "-100.000 C")
        self.assertEqual(vals[12][2], "RED_LOW")
        self.assertEqual(vals[13][0], "TEMP3")
        self.assertEqual(vals[13][1], "-100.000 C")
        self.assertEqual(vals[13][2], "RED_LOW")
        self.assertEqual(vals[14][0], "TEMP4")
        self.assertEqual(vals[14][1], "-100.000 C")
        self.assertEqual(vals[14][2], "RED_LOW")

    def test_marks_data_as_stale(self):
        packet = System.telemetry.packet("INST", "HEALTH_STATUS")
        packet.received_time = datetime.now(timezone.utc) - timedelta(seconds=100)
        packet.stored = False
        packet.check_limits()
        TelemetryDecomTopic.write_packet(packet, scope="DEFAULT")
        time.sleep(0.01)  # Allow the write to happen

        # Use the default stale_time of 30s
        vals = get_tlm_packet("INST", "HEALTH_STATUS")
        # Spot check a few
        self.assertEqual(vals[11][0], "TEMP1")
        self.assertEqual(vals[11][1], -100.0)
        self.assertEqual(vals[11][2], "STALE")
        self.assertEqual(vals[12][0], "TEMP2")
        self.assertEqual(vals[12][1], -100.0)
        self.assertEqual(vals[12][2], "STALE")
        self.assertEqual(vals[13][0], "TEMP3")
        self.assertEqual(vals[13][1], -100.0)
        self.assertEqual(vals[13][2], "STALE")
        self.assertEqual(vals[14][0], "TEMP4")
        self.assertEqual(vals[14][1], -100.0)
        self.assertEqual(vals[14][2], "STALE")

        vals = get_tlm_packet("INST", "HEALTH_STATUS", stale_time=101)
        # Verify it goes back to the limits setting and not STALE
        self.assertEqual(vals[11][0], "TEMP1")
        self.assertEqual(vals[11][1], -100.0)
        self.assertEqual(vals[11][2], "RED_LOW")
        self.assertEqual(vals[12][0], "TEMP2")
        self.assertEqual(vals[12][1], -100.0)
        self.assertEqual(vals[12][2], "RED_LOW")
        self.assertEqual(vals[13][0], "TEMP3")
        self.assertEqual(vals[13][1], -100.0)
        self.assertEqual(vals[13][2], "RED_LOW")
        self.assertEqual(vals[14][0], "TEMP4")
        self.assertEqual(vals[14][1], -100.0)
        self.assertEqual(vals[14][2], "RED_LOW")

    # get_tlm_values
    def test_get_tlm_values_reads_each_latest_candidate_packet_once_however_many_items_share_it(self):
        expected = [tlm_raw("INST LATEST CCSDSVER"), tlm_raw("INST LATEST CCSDSTYPE")]
        packet_names = TargetModel.get_item_to_packet_map("INST", scope="DEFAULT")["CCSDSVER"]
        self.assertGreater(len(packet_names), 1)
        redis = shard_redis(0)
        with (
            patch.object(CvtModel, "get", side_effect=AssertionError("CvtModel.get called")),
            patch.object(redis, "hmget", wraps=redis.hmget) as hmget,
        ):
            # No cache_timeout so the tlm_raw calls above aren't reused
            vals = get_tlm_values(["INST__LATEST__CCSDSVER__RAW", "INST__LATEST__CCSDSTYPE__RAW"], cache_timeout=0)
        hmget.assert_called_once_with("DEFAULT__tlm__INST", packet_names)
        self.assertEqual([val[0] for val in vals], expected)

    def test_get_tlm_values_complains_about_non_existant_targets(self):
        with self.assertRaisesRegex(RuntimeError, "Packet 'BLAH HEALTH_STATUS' has no current values in CVT"):
            get_tlm_values(["BLAH__HEALTH_STATUS__TEMP1__CONVERTED"])

    def test_get_tlm_values_complains_about_non_existant_packets(self):
        with self.assertRaisesRegex(RuntimeError, "Packet 'INST BLAH' has no current values in CVT"):
            get_tlm_values(["INST__BLAH__TEMP1__CONVERTED"])

    def test_get_tlm_values_complains_about_non_existant_items(self):
        with self.assertRaisesRegex(RuntimeError, r"Item 'INST HEALTH_STATUS BLAH' does not exist \(get_tlm_values\)"):
            get_tlm_values(["INST__HEALTH_STATUS__BLAH__CONVERTED"])
        with self.assertRaisesRegex(RuntimeError, "Item 'INST LATEST BLAH' does not exist for scope: DEFAULT"):
            get_tlm_values(["INST__LATEST__BLAH__CONVERTED"])

    def test_get_tlm_values_complains_about_non_existant_value_types(self):
        with self.assertRaisesRegex(ValueError, "Unknown value type 'MINE'"):
            get_tlm_values(["INST__HEALTH_STATUS__TEMP1__MINE"])

    def test_get_tlm_values_complains_about_bad_arguments(self):
        with self.assertRaisesRegex(TypeError, "items must be array of strings"):
            get_tlm_values([])
        with self.assertRaisesRegex(TypeError, "items must be array of strings"):
            get_tlm_values([["INST", "HEALTH_STATUS", "TEMP1"]])
        with self.assertRaisesRegex(ValueError, "items must be formatted"):
            get_tlm_values(["INST", "HEALTH_STATUS", "TEMP1"])
        with self.assertRaisesRegex(ValueError, "items must be formatted"):
            get_tlm_values(["INST__HEALTH_STATUS__TEMP1__CONVERTED__LIMITS__EXTRA"])

    def test_get_tlm_values_historical_passes_the_limits_flag_to_the_tsdb_lookup(self):
        # get_tlm_available tacks on __LIMITS which must be accepted and passed along
        items = [
            "INST__HEALTH_STATUS__TEMP1__CONVERTED",
            "INST__HEALTH_STATUS__TEMP2__CONVERTED__LIMITS",
        ]
        with patch("openc3.models.cvt_model.QuestDBClient.tsdb_lookup") as tsdb_lookup:
            tsdb_lookup.return_value = [[[0.0, None], [(-100.0), "RED_LOW"]]]
            vals = get_tlm_values(items, start_time="2026-09-13T00:00:00Z", end_time="2026-09-13T01:00:00Z")
        self.assertEqual(vals, [[[0.0, None], [(-100.0), "RED_LOW"]]])
        lookup_items = tsdb_lookup.call_args[0][0]
        self.assertEqual(lookup_items[0], TlmItem("INST", "HEALTH_STATUS", "TEMP1", "CONVERTED", None))
        self.assertEqual(lookup_items[1], TlmItem("INST", "HEALTH_STATUS", "TEMP2", "CONVERTED", "LIMITS"))
        self.assertEqual(lookup_items[1].limits, "LIMITS")
        self.assertEqual(tsdb_lookup.call_args.kwargs["scope"], "DEFAULT")

    def test_get_tlm_values_historical_passes_the_scope_to_the_tsdb_lookup(self):
        with patch("openc3.models.cvt_model.QuestDBClient.tsdb_lookup") as tsdb_lookup:
            tsdb_lookup.return_value = [[0.0, None]]
            with patch("openc3.api.tlm_api.authorize"):
                get_tlm_values(
                    ["INST__HEALTH_STATUS__TEMP1__CONVERTED"], start_time="2026-09-13T00:00:00Z", scope="OTHER"
                )
        self.assertEqual(tsdb_lookup.call_args.kwargs["scope"], "OTHER")

    def _latest_history_item(self, packet_name, item_name, value_type="CONVERTED"):
        return TlmItem("INST", packet_name, item_name, value_type, None)

    @latest_candidates()
    def test_get_tlm_values_historical_latest_queries_each_candidate_at_a_point_in_time(self):
        item = self._latest_history_item
        lookups = {
            (item("HEALTH_STATUS", "TEMP2"),): [[[5.0, None]]],
            (item("HEALTH_STATUS", "TEMP1"), item("HEALTH_STATUS", "PACKET_TIMESECONDS", "RAW")): [
                [[10.0, None], [100.0, None]]
            ],
            (item("PARAMS", "TEMP1"), item("PARAMS", "PACKET_TIMESECONDS", "RAW")): [[[20.0, "RED"], [200.0, None]]],
        }

        def tsdb_lookup(query, start_time, scope, flatten):
            self.assertFalse(flatten)
            return lookups[tuple(query)]

        with patch.object(CvtModel, "tsdb_lookup", side_effect=tsdb_lookup):
            vals = get_tlm_values(
                ["INST__LATEST__TEMP1__CONVERTED", "INST__HEALTH_STATUS__TEMP2__CONVERTED"],
                start_time="2026-09-13T00:00:00Z",
            )
        self.assertEqual(vals, [[20.0, "RED"], [5.0, None]])

    @latest_candidates()
    def test_get_tlm_values_historical_latest_ignores_candidates_without_data(self):
        def tsdb_lookup(query, **_kw):
            return {} if query[0].packet_name == "PARAMS" else [[[10.0, None], [100.0, None]]]

        with patch.object(CvtModel, "tsdb_lookup", side_effect=tsdb_lookup):
            vals = get_tlm_values(["INST__LATEST__TEMP1__CONVERTED"], start_time="2026-09-13T00:00:00Z")
        self.assertEqual(vals, [[10.0, None]])

    @latest_candidates()
    def test_get_tlm_values_historical_latest_returns_nothing_when_nothing_is_found(self):
        with patch.object(CvtModel, "tsdb_lookup", return_value={}):
            vals = get_tlm_values(
                ["INST__LATEST__TEMP1__CONVERTED", "INST__HEALTH_STATUS__TEMP2__CONVERTED"],
                start_time="2026-09-13T00:00:00Z",
            )
        self.assertEqual(vals, {})

    @latest_candidates()
    def test_get_tlm_values_historical_latest_joins_candidates_to_regular_rows_in_a_range(self):
        item = self._latest_history_item
        with patch.object(CvtModel, "tsdb_lookup") as tsdb_lookup:
            tsdb_lookup.return_value = [
                [[5.0, None], [10.0, None], [300.0, None], [20.0, None], [200.0, None]],
                [[6.0, None], [11.0, None], [300.0, None], [21.0, None], [400.0, None]],
                [[7.0, None], [None, None], [None, None], [None, None], [None, None]],
            ]
            vals = get_tlm_values(
                ["INST__LATEST__TEMP1__CONVERTED", "INST__HEALTH_STATUS__TEMP2__CONVERTED"],
                start_time="2026-09-13T00:00:00Z",
                end_time="2026-09-13T01:00:00Z",
            )
        self.assertEqual(
            tsdb_lookup.call_args[0][0],
            [
                item("HEALTH_STATUS", "TEMP2"),
                item("HEALTH_STATUS", "TEMP1"),
                item("HEALTH_STATUS", "PACKET_TIMESECONDS", "RAW"),
                item("PARAMS", "TEMP1"),
                item("PARAMS", "PACKET_TIMESECONDS", "RAW"),
            ],
        )
        self.assertFalse(tsdb_lookup.call_args.kwargs["flatten"])
        self.assertEqual(vals, [[[10.0, None], [5.0, None]], [[21.0, None], [6.0, None]], [[None, None], [7.0, None]]])

    @latest_candidates()
    def test_get_tlm_values_historical_latest_range_of_only_latest_uses_the_current_packet(self):
        with (
            patch.object(CvtModel, "determine_latest_packets_for_items", return_value={"TEMP1": "PARAMS"}),
            patch.object(CvtModel, "tsdb_lookup", return_value=[]) as tsdb_lookup,
        ):
            get_tlm_values(
                ["INST__LATEST__TEMP1__CONVERTED"],
                start_time="2026-09-13T00:00:00Z",
                end_time="2026-09-13T01:00:00Z",
            )
        self.assertEqual(tsdb_lookup.call_args[0][0], [self._latest_history_item("PARAMS", "TEMP1")])
        self.assertNotIn("flatten", tsdb_lookup.call_args.kwargs)

    @latest_candidates()
    def test_get_tlm_values_historical_latest_skips_candidates_without_a_table_at_a_point_in_time(self):
        item = self._latest_history_item
        queries = []

        def tsdb_lookup(query, **_kw):
            queries.append(query)
            return [[[10.0, None], [100.0, None]]]

        with (
            patch.object(CvtModel, "tsdb_packets_with_tables", return_value={("INST", "HEALTH_STATUS")}) as tables,
            patch.object(CvtModel, "tsdb_lookup", side_effect=tsdb_lookup),
        ):
            vals = get_tlm_values(["INST__LATEST__TEMP1__CONVERTED"], start_time="2026-09-13T00:00:00Z")
        tables.assert_called_once_with([("INST", "HEALTH_STATUS"), ("INST", "PARAMS")], scope="DEFAULT")
        self.assertEqual(
            queries, [[item("HEALTH_STATUS", "TEMP1"), item("HEALTH_STATUS", "PACKET_TIMESECONDS", "RAW")]]
        )
        self.assertEqual(vals, [[10.0, None]])

    @latest_candidates()
    def test_get_tlm_values_historical_latest_skips_candidates_without_a_table_in_a_range(self):
        item = self._latest_history_item
        with (
            patch.object(CvtModel, "tsdb_packets_with_tables", return_value={("INST", "HEALTH_STATUS")}),
            patch.object(CvtModel, "tsdb_lookup", return_value=[[[5.0, None], [10.0, None], [300.0, None]]]) as lookup,
        ):
            vals = get_tlm_values(
                ["INST__LATEST__TEMP1__CONVERTED", "INST__HEALTH_STATUS__TEMP2__CONVERTED"],
                start_time="2026-09-13T00:00:00Z",
                end_time="2026-09-13T01:00:00Z",
            )
        self.assertEqual(
            lookup.call_args[0][0],
            [
                item("HEALTH_STATUS", "TEMP2"),
                item("HEALTH_STATUS", "TEMP1"),
                item("HEALTH_STATUS", "PACKET_TIMESECONDS", "RAW"),
            ],
        )
        self.assertEqual(vals, [[10.0, None], [5.0, None]])

    @latest_candidates()
    def test_get_tlm_values_historical_latest_returns_none_when_no_candidate_has_a_table(self):
        with (
            patch.object(CvtModel, "tsdb_packets_with_tables", return_value=set()),
            patch.object(CvtModel, "tsdb_lookup", return_value=[[[5.0, None]]]) as lookup,
        ):
            vals = get_tlm_values(
                ["INST__LATEST__TEMP1__CONVERTED", "INST__HEALTH_STATUS__TEMP2__CONVERTED"],
                start_time="2026-09-13T00:00:00Z",
            )
        lookup.assert_called_once()
        self.assertEqual(vals, [[None, None], [5.0, None]])

    @latest_candidates(params_temp1=PLAIN_TEMP1)
    def test_get_tlm_values_historical_latest_queries_each_candidate_for_its_type_and_limits(self):
        item = self._latest_history_item
        queries = []

        def tsdb_lookup(query, **_kw):
            queries.append(query)
            return {}

        with patch.object(CvtModel, "tsdb_lookup", side_effect=tsdb_lookup):
            get_tlm_values(["INST__LATEST__TEMP1__FORMATTED__LIMITS"], start_time="2026-09-13T00:00:00Z")
        self.assertCountEqual(
            queries,
            [
                [
                    TlmItem("INST", "HEALTH_STATUS", "TEMP1", "FORMATTED", "LIMITS"),
                    item("HEALTH_STATUS", "PACKET_TIMESECONDS", "RAW"),
                ],
                [TlmItem("INST", "PARAMS", "TEMP1", "RAW", None), item("PARAMS", "PACKET_TIMESECONDS", "RAW")],
            ],
        )

    @latest_candidates(params_temp1=PLAIN_TEMP1)
    def test_get_tlm_values_historical_latest_range_of_only_latest_uses_the_current_packet_type_and_limits(self):
        with (
            patch.object(CvtModel, "determine_latest_packets_for_items", return_value={"TEMP1": "PARAMS"}),
            patch.object(CvtModel, "tsdb_lookup", return_value=[]) as tsdb_lookup,
        ):
            get_tlm_values(
                ["INST__LATEST__TEMP1__FORMATTED__LIMITS"],
                start_time="2026-09-13T00:00:00Z",
                end_time="2026-09-13T01:00:00Z",
            )
        self.assertEqual(tsdb_lookup.call_args[0][0], [TlmItem("INST", "PARAMS", "TEMP1", "RAW", None)])

    @latest_candidates(params_temp1=PLAIN_TEMP1)
    def test_get_tlm_available_returns_the_best_type_and_limits_of_any_latest_packet(self):
        with patch.object(CvtModel, "determine_latest_packets_for_items", return_value={"TEMP1": "PARAMS"}):
            self.assertEqual(
                get_tlm_available(["INST__LATEST__TEMP1__FORMATTED"]), ["INST__LATEST__TEMP1__FORMATTED__LIMITS"]
            )

    @latest_candidates(params_temp1=TVAC_TEMP1)
    def test_get_tlm_available_flags_limits_for_items_without_default_limits(self):
        self.assertEqual(get_tlm_available(["INST__PARAMS__TEMP1__RAW"]), ["INST__PARAMS__TEMP1__RAW__LIMITS"])

    @latest_candidates(params_temp1=SETTINGS_TEMP1)
    def test_get_tlm_available_doesnt_flag_limits_for_items_with_only_limits_settings(self):
        self.assertEqual(get_tlm_available(["INST__PARAMS__TEMP1__RAW"]), ["INST__PARAMS__TEMP1__RAW"])

    @patch("openc3.api.tlm_api.authorize")
    def test_get_tlm_available_authorizes_and_reads_each_latest_candidate_packet_once(self, mock_authorize):
        with patch.object(TargetModel, "packet_item", side_effect=AssertionError("packet_item called")):
            available = get_tlm_available(
                [
                    "INST__LATEST__CCSDSVER__CONVERTED",
                    "INST__LATEST__CCSDSTYPE__CONVERTED",
                    "INST__LATEST__CCSDSSHF__CONVERTED",
                ]
            )
        self.assertEqual(
            available,
            ["INST__LATEST__CCSDSVER__RAW", "INST__LATEST__CCSDSTYPE__CONVERTED", "INST__LATEST__CCSDSSHF__CONVERTED"],
        )
        authorized = [
            (call.kwargs["target_name"], call.kwargs["packet_name"]) for call in mock_authorize.call_args_list
        ]
        # CCSDSVER is in every INST packet
        self.assertGreater(len(authorized), 1)
        self.assertEqual(len(authorized), len(set(authorized)))

    @latest_candidates()
    @patch("openc3.api.tlm_api.authorize")
    def test_get_tlm_available_latest_authorizes_every_candidate(self, mock_authorize):
        with patch.object(CvtModel, "determine_latest_packets_for_items", return_value={"TEMP1": "PARAMS"}):
            get_tlm_available(["INST__LATEST__TEMP1__CONVERTED"])
        self.assertCountEqual(
            [call.kwargs["packet_name"] for call in mock_authorize.call_args_list], ["HEALTH_STATUS", "PARAMS"]
        )

    @latest_candidates()
    @patch("openc3.api.tlm_api.authorize")
    def test_get_tlm_values_historical_latest_authorizes_every_candidate(self, mock_authorize):
        with patch.object(CvtModel, "tsdb_lookup", return_value={}):
            get_tlm_values(["INST__LATEST__TEMP1__CONVERTED"], start_time="2026-09-13T00:00:00Z")
        self.assertCountEqual(
            [call.kwargs["packet_name"] for call in mock_authorize.call_args_list], ["HEALTH_STATUS", "PARAMS"]
        )

    def test_packet_apis_complain_that_latest_does_not_identify_a_packet(self):
        for method in [get_tlm_buffer, get_tlm_packet, get_tlm, get_tlm_cnt, get_packet_derived_items]:
            with self.assertRaisesRegex(
                RuntimeError, f"LATEST is not supported by {method.__name__}\\(\\), specify a packet name"
            ):
                method("INST", "LATEST")
            with self.assertRaisesRegex(RuntimeError, "LATEST is not supported"):
                method("inst latest")

    def test_subscribe_packets_and_inject_tlm_complain_about_latest(self):
        with self.assertRaisesRegex(RuntimeError, r"LATEST is not supported by subscribe_packets\(\)"):
            subscribe_packets([["INST", "latest"]])
        with self.assertRaisesRegex(RuntimeError, r"LATEST is not supported by inject_tlm\(\)"):
            inject_tlm("INST", "latest", {"TEMP1": 10})

    def test_limits_group_cannot_be_written_for_a_target_which_defines_limits_groups(self):
        # Ruby's TargetModel stores the names of the limits groups the target defines
        Store.hset("DEFAULT__openc3_targets", "GRP", json.dumps({"name": "GRP", "limits_groups": ["TEMPS"]}))
        with self.assertRaisesRegex(
            RuntimeError, r"GRP LIMITS_GROUP is read-only and is not supported by inject_tlm\(\)"
        ):
            inject_tlm("grp", "limits_group", {"TEMPS": 0})
        with self.assertRaisesRegex(RuntimeError, r"GRP LIMITS_GROUP is read-only and is not supported by set_tlm\(\)"):
            set_tlm("GRP LIMITS_GROUP TEMPS = 0")
        with self.assertRaisesRegex(
            RuntimeError, r"GRP LIMITS_GROUP is read-only and is not supported by override_tlm\(\)"
        ):
            override_tlm("GRP LIMITS_GROUP TEMPS = 0")

    def test_limits_group_is_never_chosen_by_latest(self):
        # Ruby's TargetModel stores the names of the limits groups the target defines
        Store.hset("DEFAULT__openc3_targets", "GRP", json.dumps({"name": "GRP", "limits_groups": ["TEMPS", "TEMP1"]}))
        # The TEMP1 group shares its name with the TEMP1 item in STATUS
        for packet_name, items in {"STATUS": ["TEMP1"], "LIMITS_GROUP": ["TEMPS", "TEMP1"]}.items():
            packet = {"target_name": "GRP", "packet_name": packet_name, "items": [{"name": name} for name in items]}
            Store.hset("DEFAULT__openc3tlm__GRP", packet_name, json.dumps(packet))
        # LIMITS_GROUP was received most recently
        CvtModel.set({"TEMP1": 1, "PACKET_TIMESECONDS": 1.0}, target_name="GRP", packet_name="STATUS", scope="DEFAULT")
        limits_group = {"TEMPS": 0, "TEMP1": 0, "PACKET_TIMESECONDS": 2.0}
        CvtModel.set(dict(limits_group), target_name="GRP", packet_name="LIMITS_GROUP", scope="DEFAULT")

        with self.assertRaisesRegex(RuntimeError, "Item 'GRP LATEST TEMPS' does not exist"):
            set_tlm("GRP LATEST TEMPS = 2")
        with self.assertRaisesRegex(RuntimeError, "Item 'GRP LATEST TEMPS' does not exist"):
            override_tlm("GRP LATEST TEMPS = 2")
        self.assertEqual(tlm("GRP LATEST TEMP1"), 1)
        set_tlm("GRP LATEST TEMP1 = 5")
        override_tlm("GRP LATEST TEMP1 = 6")
        self.assertEqual(CvtModel.get("GRP", "STATUS", scope="DEFAULT")["TEMP1__C"], 5)
        self.assertEqual({override["packet_name"] for override in CvtModel.overrides(scope="DEFAULT")}, {"STATUS"})
        self.assertEqual(CvtModel.get("GRP", "LIMITS_GROUP", scope="DEFAULT"), limits_group)

    def test_limits_group_is_never_found_by_latest(self):
        # LIMITS_GROUP is a reserved telemetry packet name so any such packet is the generated one
        TargetModel(name="NOGRP", scope="DEFAULT").create()
        packet = {"target_name": "NOGRP", "packet_name": "LIMITS_GROUP", "items": [{"name": "VALUE"}]}
        Store.hset("DEFAULT__openc3tlm__NOGRP", "LIMITS_GROUP", json.dumps(packet))
        with self.assertRaisesRegex(RuntimeError, "does not exist"):
            tlm("NOGRP LATEST VALUE")
        with self.assertRaisesRegex(RuntimeError, "read-only"):
            inject_tlm("NOGRP", "LIMITS_GROUP", {"VALUE": 0})

    def test_get_tlm_values_accepts_the_limits_suffix_from_the_cvt(self):
        vals = get_tlm_values(["INST__HEALTH_STATUS__TEMP1__CONVERTED__LIMITS"])
        self.assertEqual(vals[0][0], (-100.0))
        self.assertEqual(vals[0][1], "RED_LOW")

    def test_get_tlm_values_returns_none_for_items_which_do_not_exist(self):
        # get_tlm_available returns None for an item which doesn't exist
        vals = get_tlm_values([None, "INST__HEALTH_STATUS__TEMP1__CONVERTED", None])
        self.assertEqual(vals[0], [None, None])
        self.assertEqual(vals[1][0], (-100.0))
        self.assertEqual(vals[1][1], "RED_LOW")
        self.assertEqual(vals[2], [None, None])

    def test_get_tlm_values_takes_the_get_tlm_available_result_directly(self):
        items = [
            "INST__HEALTH_STATUS__TEMP1__CONVERTED",
            "INST__HEALTH_STATUS__BLAH__CONVERTED",
        ]
        available = get_tlm_available(items)
        self.assertEqual(available[0], "INST__HEALTH_STATUS__TEMP1__CONVERTED__LIMITS")
        self.assertIsNone(available[1])
        vals = get_tlm_values(available)
        self.assertEqual(vals[0][0], (-100.0))
        self.assertEqual(vals[0][1], "RED_LOW")
        self.assertEqual(vals[1], [None, None])

    def test_get_tlm_values_historical_returns_nones_when_no_item_exists(self):
        # Nothing to query, so this doesn't need (or touch) the time series database
        vals = get_tlm_values([None, None], start_time="2026-09-13T00:00:00Z", end_time="2026-09-13T01:00:00Z")
        self.assertEqual(vals, [[None, None], [None, None]])

    def test_get_tlm_values_historical_passes_a_placeholder_for_items_which_do_not_exist(self):
        with patch("openc3.models.cvt_model.QuestDBClient.tsdb_lookup") as tsdb_lookup:
            tsdb_lookup.return_value = [[[0.0, None], [None, None]]]
            get_tlm_values(
                ["INST__HEALTH_STATUS__TEMP1__CONVERTED", None],
                start_time="2026-09-13T00:00:00Z",
                end_time="2026-09-13T01:00:00Z",
            )
        lookup_items = tsdb_lookup.call_args[0][0]
        self.assertEqual(lookup_items[1], TlmItem(None, None, None, None, None))

    def test_get_tlm_values_reads_all_the_specified_items(self):
        items = []
        items.append("inst__Health_Status__Temp1__converted")  # Case doesn't matter
        items.append("INST__LATEST__TEMP2__CONVERTED")
        items.append("INST__HEALTH_STATUS__TEMP3__CONVERTED")
        items.append("INST__LATEST__TEMP4__CONVERTED")
        items.append("INST__HEALTH_STATUS__DURATION__CONVERTED")
        vals = get_tlm_values(items)
        self.assertEqual(vals[0][0], (-100.0))
        self.assertEqual(vals[1][0], (-100.0))
        self.assertEqual(vals[2][0], (-100.0))
        self.assertEqual(vals[3][0], (-100.0))
        self.assertEqual(vals[4][0], (0.0))
        self.assertEqual(vals[0][1], "RED_LOW")
        self.assertEqual(vals[1][1], "RED_LOW")
        self.assertEqual(vals[2][1], "RED_LOW")
        self.assertEqual(vals[3][1], "RED_LOW")
        self.assertIsNone(vals[4][1])

    def test_get_tlm_values_reads_all_the_specified_raw_items(self):
        items = []
        items.append("INST__HEALTH_STATUS__TEMP1__RAW")
        items.append("INST__HEALTH_STATUS__TEMP2__RAW")
        items.append("INST__HEALTH_STATUS__TEMP3__RAW")
        items.append("INST__HEALTH_STATUS__TEMP4__RAW")
        vals = get_tlm_values(items)
        self.assertEqual(vals[0][0], 0)
        self.assertEqual(vals[1][0], 0)
        self.assertEqual(vals[2][0], 0)
        self.assertEqual(vals[3][0], 0)
        self.assertEqual(vals[0][1], "RED_LOW")
        self.assertEqual(vals[1][1], "RED_LOW")
        self.assertEqual(vals[2][1], "RED_LOW")
        self.assertEqual(vals[3][1], "RED_LOW")

    def test_get_tlm_values_reads_all_the_specified_items_with_different_conversions(
        self,
    ):
        items = []
        items.append("INST__HEALTH_STATUS__TEMP1__RAW")
        items.append("INST__HEALTH_STATUS__TEMP2__CONVERTED")
        items.append("INST__HEALTH_STATUS__TEMP3__FORMATTED")
        items.append("INST__HEALTH_STATUS__TEMP4__WITH_UNITS")
        vals = get_tlm_values(items)
        self.assertEqual(vals[0][0], 0)
        self.assertEqual(vals[1][0], (-100.0))
        self.assertEqual(vals[2][0], "-100.000 C")
        self.assertEqual(vals[3][0], "-100.000 C")
        self.assertEqual(vals[0][1], "RED_LOW")
        self.assertEqual(vals[1][1], "RED_LOW")
        self.assertEqual(vals[2][1], "RED_LOW")
        self.assertEqual(vals[3][1], "RED_LOW")

    def test_get_tlm_values_returns_even_when_requesting_items_that_do_not_yet_exist_in_cvt(
        self,
    ):
        items = []
        items.append("INST__HEALTH_STATUS__TEMP1__CONVERTED")
        items.append("INST__PARAMS__VALUE1__CONVERTED")
        items.append("INST__MECH__SLRPNL1__CONVERTED")
        items.append("INST__ADCS__POSX__CONVERTED")
        vals = get_tlm_values(items)
        self.assertEqual(vals[0][0], (-100.0))
        self.assertIsNone(vals[1][0])
        self.assertIsNone(vals[2][0])
        self.assertIsNone(vals[3][0])
        self.assertEqual(vals[0][1], "RED_LOW")
        self.assertIsNone(vals[1][1])
        self.assertIsNone(vals[2][1])
        self.assertIsNone(vals[3][1])

    def test_get_tlm_values_handles_block_data_as_binary(self):
        items = []
        items.append("INST__HEALTH_STATUS__BLOCKTEST__RAW")
        vals = get_tlm_values(items)
        self.assertEqual(vals[0][0], b"\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00")
        self.assertIsNone(vals[0][1])

    def test_get_tlm_values_marks_data_as_stale(self):
        packet = System.telemetry.packet("INST", "HEALTH_STATUS")
        packet.received_time = datetime.now(timezone.utc) - timedelta(seconds=100)
        packet.stored = False
        packet.check_limits()
        TelemetryDecomTopic.write_packet(packet, scope="DEFAULT")
        time.sleep(0.01)  # Allow the write to happen

        items = []
        items.append("INST__HEALTH_STATUS__TEMP1__CONVERTED")
        items.append("INST__LATEST__TEMP2__CONVERTED")
        items.append("INST__HEALTH_STATUS__TEMP3__CONVERTED")
        items.append("INST__LATEST__TEMP4__CONVERTED")
        items.append("INST__HEALTH_STATUS__DURATION__CONVERTED")
        # Use the default stale_time of 30s
        vals = get_tlm_values(items)
        self.assertEqual(vals[0][0], -100.0)
        self.assertEqual(vals[1][0], -100.0)
        self.assertEqual(vals[2][0], -100.0)
        self.assertEqual(vals[3][0], -100.0)
        self.assertEqual(vals[4][0], 0.0)
        self.assertEqual(vals[0][1], "STALE")
        self.assertEqual(vals[1][1], "STALE")
        self.assertEqual(vals[2][1], "STALE")
        self.assertEqual(vals[3][1], "STALE")
        self.assertEqual(vals[4][1], "STALE")

        vals = get_tlm_values(items, stale_time=101)
        self.assertEqual(vals[0][0], -100.0)
        self.assertEqual(vals[1][0], -100.0)
        self.assertEqual(vals[2][0], -100.0)
        self.assertEqual(vals[3][0], -100.0)
        self.assertEqual(vals[4][0], 0.0)
        self.assertEqual(vals[0][1], "RED_LOW")
        self.assertEqual(vals[1][1], "RED_LOW")
        self.assertEqual(vals[2][1], "RED_LOW")
        self.assertEqual(vals[3][1], "RED_LOW")
        self.assertIsNone(vals[4][1])

    def test_get_tlm_available_complains_about_bad_arguments(self):
        with self.assertRaisesRegex(ValueError, "items must be formatted"):
            get_tlm_available(["INST"])
        with self.assertRaisesRegex(ValueError, "items must be formatted"):
            get_tlm_available(["INST__HEALTH_STATUS"])
        with self.assertRaisesRegex(ValueError, "items must be formatted"):
            get_tlm_available(["INST__HEALTH_STATUS__TEMP1"])

    def test_get_tlm_available_returns_proper_value_types_based_on_item_configuration(
        self,
    ):
        # Test items with different conversion types
        items = [
            "INST__HEALTH_STATUS__TEMP1__WITH_UNITS",  # Has units
            "INST__HEALTH_STATUS__TEMP2__FORMATTED",  # Has format_string
            "INST__HEALTH_STATUS__TEMP3__CONVERTED",  # Has read_conversion
            "INST__HEALTH_STATUS__DURATION__RAW",  # Raw only
        ]
        result = get_tlm_available(items)

        # TEMP1 has units, so should return FORMATTED
        self.assertEqual(result[0], "INST__HEALTH_STATUS__TEMP1__FORMATTED__LIMITS")
        # TEMP2 has format_string, so should return FORMATTED
        self.assertEqual(result[1], "INST__HEALTH_STATUS__TEMP2__FORMATTED__LIMITS")
        # TEMP3 has read_conversion, so should return CONVERTED
        self.assertEqual(result[2], "INST__HEALTH_STATUS__TEMP3__CONVERTED__LIMITS")
        # DURATION should return RAW (no conversions)
        self.assertEqual(result[3], "INST__HEALTH_STATUS__DURATION__RAW")

    def test_get_tlm_available_returns_raw_for_derived_items_with_a_read_conversion(self):
        # Packet.decom stores a DERIVED item's read conversion as the raw value with no __C
        items = [
            "INST__HEALTH_STATUS__DERIVED_GENERIC__CONVERTED",
            "INST__HEALTH_STATUS__DERIVED_GENERIC__FORMATTED",
        ]
        result = get_tlm_available(items)
        self.assertEqual(result[0], "INST__HEALTH_STATUS__DERIVED_GENERIC__RAW")
        self.assertEqual(result[1], "INST__HEALTH_STATUS__DERIVED_GENERIC__RAW")

    def test_get_tlm_available_handles_fallback_value_types(self):
        # Test fallback logic: WITH_UNITS -> FORMATTED -> CONVERTED -> RAW
        items = [
            "INST__HEALTH_STATUS__TEMP1__WITH_UNITS",  # Should fall back to FORMATTED since no units
            "INST__HEALTH_STATUS__TEMP2__FORMATTED",  # Should fall back to CONVERTED since no format_string for this test
        ]
        result = get_tlm_available(items)

        # These would fall back based on what's actually available for these items
        self.assertIsNotNone(result[0])
        self.assertIsNotNone(result[1])
        self.assertTrue(result[0].endswith("__LIMITS"))
        self.assertTrue(result[1].endswith("__LIMITS"))

    def test_get_tlm_available_handles_latest_packet_resolution(self):
        items = ["INST__LATEST__TEMP1__CONVERTED"]
        result = get_tlm_available(items)

        # Should resolve LATEST to actual packet name and return proper format
        self.assertEqual(result[0], "INST__LATEST__TEMP1__CONVERTED__LIMITS")

    def test_get_tlm_available_handles_nonexistent_items(self):
        items = [
            "INST__HEALTH_STATUS__NONEXISTENT__RAW",
            "INST__HEALTH_STATUS__TEMP1__RAW",  # This one should work
        ]
        result = get_tlm_available(items)

        # Nonexistent item should return None
        self.assertIsNone(result[0])
        # Valid item should return proper format
        self.assertEqual(result[1], "INST__HEALTH_STATUS__TEMP1__RAW__LIMITS")

    def test_get_tlm_available_handles_reserved_item_names(self):
        # Test with a reserved item name that should force RAW type
        items = ["INST__HEALTH_STATUS__RECEIVED_COUNT__WITH_UNITS"]
        result = get_tlm_available(items)

        # Reserved items should always be RAW regardless of requested type
        self.assertEqual(result[0], "INST__HEALTH_STATUS__RECEIVED_COUNT__RAW")

    def test_get_tlm_available_handles_array_items(self):
        # This would need a packet item with array_size configured
        # For now, test the basic case - arrays with STRING/BLOCK data should return None
        items = ["INST__HEALTH_STATUS__TEMP1__RAW"]  # Regular item for comparison
        result = get_tlm_available(items)

        # Regular items should work normally
        self.assertEqual(result[0], "INST__HEALTH_STATUS__TEMP1__RAW__LIMITS")

    def test_get_tlm_available_returns_a_valid_list_of_items_based_on_inputs(self):
        items = []
        # Ask for WITH_UNITS for an item which has various formats
        items.append("INST__HEALTH_STATUS__TEMP1__WITH_UNITS")
        items.append("INST__ADCS__Q1__WITH_UNITS")
        items.append("INST__LATEST__CCSDSTYPE__WITH_UNITS")
        items.append("INST__LATEST__CCSDSVER__WITH_UNITS")
        # Ask for FORMATTED for an item which has various formats
        items.append("INST__ADCS__Q2__FORMATTED")
        items.append("INST__ADCS__CCSDSTYPE__FORMATTED")
        items.append("INST__ADCS__CCSDSVER__FORMATTED")
        # Ask for CONVERTED for an item which has various formats
        items.append("INST__HEALTH_STATUS__COLLECT_TYPE__CONVERTED")  # states but no conversion
        items.append("INST__ADCS__STAR1ID__CONVERTED")  # conversion but no states
        items.append("INST__ADCS__CCSDSVER__CONVERTED")
        # Ask for RAW item
        items.append("INST__HEALTH_STATUS__TEMP2__RAW")
        # Ask for items that do not exist
        items.append("BLAH__HEALTH_STATUS__TEMP1__WITH_UNITS")
        items.append("INST__NOPE__TEMP1__WITH_UNITS")
        items.append("INST__HEALTH_STATUS__NOPE__WITH_UNITS")
        # Ask for the special items
        items.append("INST__ADCS__PACKET_TIMEFORMATTED__WITH_UNITS")
        items.append("INST__ADCS__PACKET_TIMESECONDS__FORMATTED")
        items.append("INST__ADCS__RECEIVED_TIMEFORMATTED__CONVERTED")
        items.append("INST__ADCS__RECEIVED_TIMESECONDS__RAW")
        # Ask for array items
        items.append("INST__HEALTH_STATUS__ARY__WITH_UNITS")
        items.append("INST__HEALTH_STATUS__ARY2__WITH_UNITS")

        vals = get_tlm_available(items)
        expected = [
            "INST__HEALTH_STATUS__TEMP1__FORMATTED__LIMITS",
            "INST__ADCS__Q1__FORMATTED",
            "INST__LATEST__CCSDSTYPE__CONVERTED",
            "INST__LATEST__CCSDSVER__RAW",
            "INST__ADCS__Q2__FORMATTED",
            "INST__ADCS__CCSDSTYPE__CONVERTED",
            "INST__ADCS__CCSDSVER__RAW",
            "INST__HEALTH_STATUS__COLLECT_TYPE__CONVERTED",
            "INST__ADCS__STAR1ID__CONVERTED",
            "INST__ADCS__CCSDSVER__RAW",
            "INST__HEALTH_STATUS__TEMP2__RAW__LIMITS",
            None,
            None,
            None,
            "INST__ADCS__PACKET_TIMEFORMATTED__RAW",
            "INST__ADCS__PACKET_TIMESECONDS__RAW",
            "INST__ADCS__RECEIVED_TIMEFORMATTED__RAW",
            "INST__ADCS__RECEIVED_TIMESECONDS__RAW",
            "INST__HEALTH_STATUS__ARY__RAW",
            "INST__HEALTH_STATUS__ARY2__RAW",
        ]
        self.assertEqual(vals, expected)

    def test_subscribe_packets_with_bad_input(self):
        with self.assertRaisesRegex(RuntimeError, "packets must be nested array"):
            subscribe_packets(["inst", "Health_Status"], ["INST", "ADCS"])

    def test_streams_packets_since_the_subscription_was_created(self):
        # Write an initial packet that should not be returned
        packet = System.telemetry.packet("INST", "HEALTH_STATUS")
        packet.received_time = datetime.now(timezone.utc)
        packet.write("DURATION", 1.0)
        TelemetryDecomTopic.write_packet(packet, scope="DEFAULT")
        time.sleep(0.01)

        id = subscribe_packets([["inst", "Health_Status"], ["INST", "ADCS"]])
        time.sleep(0.01)

        # Write some packets that should be returned and one that will not
        packet.received_time = datetime.now(timezone.utc)
        packet.write("DURATION", 2.0)
        TelemetryDecomTopic.write_packet(packet, scope="DEFAULT")
        packet.received_time = datetime.now(timezone.utc)
        packet.write("DURATION", 3.0)
        TelemetryDecomTopic.write_packet(packet, scope="DEFAULT")
        packet = System.telemetry.packet("INST", "ADCS")
        packet.received_time = datetime.now(timezone.utc)
        TelemetryDecomTopic.write_packet(packet, scope="DEFAULT")
        packet = System.telemetry.packet("INST", "IMAGE")  # Not subscribed
        packet.received_time = datetime.now(timezone.utc)
        TelemetryDecomTopic.write_packet(packet, scope="DEFAULT")

        id, packets = get_packets(id)
        for index, packet in enumerate(packets):
            self.assertEqual(packet["target_name"], "INST")
            match index:
                case 0:
                    self.assertEqual(packet["packet_name"], "HEALTH_STATUS")
                    self.assertEqual(packet["DURATION"], 2.0)
                case 1:
                    self.assertEqual(packet["packet_name"], "HEALTH_STATUS")
                    self.assertEqual(packet["DURATION"], 3.0)
                case 2:
                    self.assertEqual(packet["packet_name"], "ADCS")
                case _:
                    raise RuntimeError("Found too many packets")

    def test_get_tlm_cnt_complains_about_non_existant_targets(self):
        with self.assertRaisesRegex(RuntimeError, "Packet definition 'BLAH ABORT' does not exist"):
            get_tlm_cnt("BLAH", "ABORT")

    def test_get_tlm_cnt_complains_about_non_existant_packets(self):
        with self.assertRaisesRegex(RuntimeError, "Packet definition 'INST BLAH' does not exist"):
            get_tlm_cnt("INST", "BLAH")

    def test_get_tlm_cnt_complains_about_missing_packet(self):
        with self.assertRaisesRegex(
            RuntimeError,
            re.escape("Both target name and packet name required"),
        ):
            get_tlm_cnt("INST")

    def test_get_tlm_cnt_complains_about_extra_params(self):
        with self.assertRaisesRegex(
            RuntimeError,
            re.escape("Invalid number of arguments (3) passed to get_tlm_cnt"),
        ):
            get_tlm_cnt("INST", "HEALTH_STATUS", "TEMP1")

    def test_get_tlm_cnt_returns_the_receive_count(self):
        start = get_tlm_cnt("inst", "Health_Status")

        TargetModel.increment_telemetry_count("INST", "HEALTH_STATUS", 1, scope="DEFAULT")

        count = get_tlm_cnt("INST", "HEALTH_STATUS")
        self.assertEqual(count, start + 1)

    def test_get_tlm_cnts_returns_receive_counts_for_telemetry_packets(self):
        result = TargetModel.increment_telemetry_count("INST", "ADCS", 100, scope="DEFAULT")
        cnts = get_tlm_cnts([["inst", "Adcs"]])
        self.assertEqual(cnts, ([result]))

    def test_get_packet_derived_items_complains_about_non_existant_targets(self):
        with self.assertRaisesRegex(RuntimeError, "Packet definition 'BLAH ABORT' does not exist"):
            get_packet_derived_items("BLAH", "ABORT")

    def test_get_packet_derived_items_complains_about_non_existant_packets(self):
        with self.assertRaisesRegex(RuntimeError, "Packet definition 'INST BLAH' does not exist"):
            get_packet_derived_items("INST", "BLAH")

    def test_get_packet_derived_items_returns_the_packet_derived_items(self):
        items = get_packet_derived_items("inst", "Health_Status")
        self.assertIn("RECEIVED_TIMESECONDS", items)
        self.assertIn("RECEIVED_TIMEFORMATTED", items)
        self.assertIn("RECEIVED_COUNT", items)


class TestGetPacketsMissed(unittest.TestCase):
    TOPIC = "DEFAULT__DECOM__{INST}__HEALTH_STATUS"

    def setUp(self):
        mock_redis(self)
        setup_system()
        # Newer than anything the setup wrote, so the stream accepts the IDs
        self.base_ms = int(time.time() * 1000) + 60_000
        patcher = patch.object(Logger.instance(), "warn")
        self.warn = patcher.start()
        self.addCleanup(patcher.stop)

    def write_entry(self, received_count):
        """Write the packet with this received count. Its stream ID grows with the count."""
        Topic.write_topic(
            self.TOPIC,
            {
                "target_name": "INST",
                "packet_name": "HEALTH_STATUS",
                "received_count": str(received_count),
                "json_data": json.dumps({"COUNT": received_count}),
            },
            f"{self.base_ms + received_count}-0",
        )

    def trim_to(self, length):
        EphemeralStore.instance().xtrim(self.TOPIC, length, approximate=False)

    def missed_warnings(self):
        return [call for call in self.warn.call_args_list if "get_packets may have missed" in str(call.args[0])]

    def test_warns_with_the_number_of_packets_missed(self):
        self.write_entry(1)
        id = subscribe_packets([["INST", "HEALTH_STATUS"]])
        for count in range(2, 5):
            self.write_entry(count)
        # Packets 1-3 are trimmed before get_packets reads them
        self.trim_to(1)

        _, packets = get_packets(id)
        self.assertEqual([packet["COUNT"] for packet in packets], [4])
        warnings = self.missed_warnings()
        self.assertEqual(len(warnings), 1)
        self.assertIn("get_packets may have missed 2 INST HEALTH_STATUS packets", warnings[0].args[0])
        self.assertEqual(warnings[0].kwargs["scope"], "DEFAULT")

    def test_keeps_finding_missed_packets_on_later_calls(self):
        self.write_entry(1)
        id = subscribe_packets([["INST", "HEALTH_STATUS"]])
        self.write_entry(2)
        # A slow packet: the trim only removed the packet already read
        self.trim_to(1)
        id, packets = get_packets(id)
        self.assertEqual([packet["COUNT"] for packet in packets], [2])
        self.assertEqual(self.missed_warnings(), [])

        for count in range(3, 7):
            self.write_entry(count)
        self.trim_to(1)
        _, packets = get_packets(id)
        self.assertEqual([packet["COUNT"] for packet in packets], [6])
        self.assertIn("get_packets may have missed 3 INST HEALTH_STATUS packets", self.missed_warnings()[0].args[0])

    def test_does_not_warn_when_the_received_count_jumps_but_nothing_was_trimmed(self):
        # Another interface for the same target can advance the count
        self.write_entry(1)
        id = subscribe_packets([["INST", "HEALTH_STATUS"]])
        self.write_entry(5)
        _, packets = get_packets(id)
        self.assertEqual([packet["COUNT"] for packet in packets], [5])
        self.assertEqual(self.missed_warnings(), [])

    def test_says_packets_may_have_been_missed_when_the_count_jumps_and_only_the_saved_packet_was_trimmed(self):
        # The trim only removed the packet already read, so a count jump from
        # another interface looks the same as missed packets
        self.write_entry(1)
        id = subscribe_packets([["INST", "HEALTH_STATUS"]])
        self.write_entry(5)
        self.trim_to(1)
        _, packets = get_packets(id)
        self.assertEqual([packet["COUNT"] for packet in packets], [5])
        self.assertIn("get_packets may have missed 3 INST HEALTH_STATUS packets", self.missed_warnings()[0].args[0])

    def test_treats_an_empty_or_non_numeric_saved_count_as_no_count(self):
        for bad_count in ["", "abc"]:
            with self.subTest(bad_count=bad_count):
                mock_redis(self)
                setup_system()
                self.warn.reset_mock()
                self.write_entry(1)
                id = subscribe_packets([["INST", "HEALTH_STATUS"]])
                offset = id.split("____")[1].split("@")[0]
                self.write_entry(2)
                self.write_entry(3)
                self.trim_to(1)
                next_id, packets = get_packets(f"{self.TOPIC}____{offset}@{bad_count}")
                self.assertEqual([packet["COUNT"] for packet in packets], [3])
                self.assertEqual(next_id, f"{self.TOPIC}____{self.base_ms + 3}-0@3")
                self.assertEqual(self.missed_warnings(), [])

    def test_returns_the_packets_when_checking_for_missed_packets_fails(self):
        self.write_entry(1)
        id = subscribe_packets([["INST", "HEALTH_STATUS"]])
        for count in range(2, 5):
            self.write_entry(count)
        self.trim_to(1)

        with patch.object(Topic, "trimmed_past", side_effect=RuntimeError("lookup failed")):
            next_id, packets = get_packets(id)
        self.assertEqual([packet["COUNT"] for packet in packets], [4])
        self.assertEqual(next_id, f"{self.TOPIC}____{self.base_ms + 4}-0@4")
        messages = [call.args[0] for call in self.warn.call_args_list]
        self.assertIn(f"get_packets could not check {self.TOPIC} for missed packets: lookup failed", messages)

    def test_accepts_an_id_saved_before_received_counts_were_kept_in_it(self):
        self.write_entry(1)
        self.write_entry(2)
        self.trim_to(1)
        id, packets = get_packets(f"{self.TOPIC}____999-0")
        self.assertEqual([packet["COUNT"] for packet in packets], [2])
        self.assertEqual(self.missed_warnings(), [])

        self.write_entry(3)
        self.write_entry(4)
        self.trim_to(1)
        _, packets = get_packets(id)
        self.assertEqual([packet["COUNT"] for packet in packets], [4])
        self.assertIn("get_packets may have missed 1 INST HEALTH_STATUS packets", self.missed_warnings()[0].args[0])

    def test_checks_for_trimming_after_releasing_the_read_connection(self):
        # The read holds a pool connection while it yields entries, and the pool
        # isn't reentrant, so checking inside the read would take a second one.
        # With every connection held by a reader that would deadlock.
        self.write_entry(1)
        id = subscribe_packets([["INST", "HEALTH_STATUS"]])
        for count in range(2, 5):
            self.write_entry(count)
        self.trim_to(1)
        pool = EphemeralStore.instance().redis_pool
        checked_out = []
        trimmed_past = Topic.trimmed_past

        def record_checked_out(*args, **kwargs):
            checked_out.append(pool.count - pool.pool.qsize())
            return trimmed_past(*args, **kwargs)

        with patch.object(Topic, "trimmed_past", side_effect=record_checked_out):
            get_packets(id)
        self.assertEqual(checked_out, [0])
        self.assertEqual(len(self.missed_warnings()), 1)


# INST is installed on db_shard 1 while SYSTEM stays on db_shard 0. Data is
# written straight to each db_shard so only the API reads are under test.
class TestTlmApiMultipleDbShards(unittest.TestCase):
    def setUp(self):
        mock_redis(self)
        setup_system(db_shards={"INST": 1})
        CvtModel.packet_cache = {}
        CvtModel.override_cache = {}

    def test_tlm_reads_the_target_db_shard(self):
        shard_redis(1).hset(
            "DEFAULT__tlm__INST",
            "HEALTH_STATUS",
            json.dumps({"TEMP1": 1, "TEMP1__C": 2.0, "TEMP1__F": "2.00 C"}),
        )
        self.assertEqual(tlm("INST HEALTH_STATUS TEMP1"), 2.0)
        self.assertEqual(tlm_raw("INST HEALTH_STATUS TEMP1"), 1)

    def test_get_tlm_buffer_reads_the_target_db_shard(self):
        Topic.write_topic("DEFAULT__TELEMETRY__{INST}__HEALTH_STATUS", {"buffer": b"\x01\x02"}, db_shard=1)
        self.assertEqual(get_tlm_buffer("INST", "HEALTH_STATUS")["buffer"], b"\x01\x02")

    def test_get_packets_reads_each_target_from_its_db_shard(self):
        id = subscribe_packets([["INST", "HEALTH_STATUS"], ["SYSTEM", "LIMITS_CHANGE"]])
        msg_hash = {"time": 0, "received_time": 0, "stored": "false", "received_count": 1}
        Topic.write_topic(
            "DEFAULT__DECOM__{INST}__HEALTH_STATUS",
            msg_hash | {"target_name": "INST", "packet_name": "HEALTH_STATUS", "json_data": '{"TEMP1": 1}'},
            db_shard=1,
        )
        Topic.write_topic(
            "DEFAULT__DECOM__{SYSTEM}__LIMITS_CHANGE",
            msg_hash | {"target_name": "SYSTEM", "packet_name": "LIMITS_CHANGE", "json_data": '{"COUNT": 2}'},
            db_shard=0,
        )
        _, packets = get_packets(id)
        self.assertEqual(sorted(packet["target_name"] for packet in packets), ["INST", "SYSTEM"])

    def test_get_packets_checks_for_packets_trimmed_from_the_target_db_shard(self):
        topic = "DEFAULT__DECOM__{INST}__HEALTH_STATUS"
        base_ms = int(time.time() * 1000) + 60_000
        for received_count in range(1, 4):
            Topic.write_topic(
                topic,
                {
                    "target_name": "INST",
                    "packet_name": "HEALTH_STATUS",
                    "received_count": str(received_count),
                    "json_data": "{}",
                },
                f"{base_ms + received_count}-0",
            )
            if received_count == 1:
                id = subscribe_packets([["INST", "HEALTH_STATUS"]])
        shard_redis(1).xtrim(topic, 1, approximate=False)
        # An untrimmed copy on db_shard 0 would hide the trim if checked there
        shard_redis(0).xadd(topic, {"json_data": "{}"}, id="1-0")

        with patch.object(Logger.instance(), "warn") as warn:
            get_packets(id)
        messages = [call.args[0] for call in warn.call_args_list]
        self.assertTrue(
            any("get_packets may have missed 1 INST HEALTH_STATUS packets" in message for message in messages)
        )


class TestTlmLimitsValues(unittest.TestCase):
    def test_treats_items_with_only_custom_limits_as_having_limits(self):
        custom = {"enabled": True, "TVAC": {"custom": "MyLimits", "filename": "my_limits.py", "params": []}}
        self.assertTrue(_tlm_limits_values({"limits": custom}))
        self.assertFalse(_tlm_limits_values({"limits": {"enabled": True}}))
