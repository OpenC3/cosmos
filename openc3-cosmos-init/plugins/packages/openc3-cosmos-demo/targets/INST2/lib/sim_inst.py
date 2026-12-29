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

import os
import math
import time
import base64
import random
import struct
import threading
from io import BytesIO
from typing import Any
from openc3.utilities.simulated_target import SimulatedTarget
from openc3.packets.structure import Structure
from openc3.packets.packet import Packet
from openc3.system.system import System
from openc3.top_level import kill_thread
from openc3.accessors.binary_accessor import BinaryAccessor
from openc3.utilities.crc import Crc32


# Simulated instrument for the demo. Populates several packets and cycles
# the telemetry to simulate an active target.
class SimInst(SimulatedTarget):
    SOLAR_PANEL_DFLTS = [-179.0, 179.0, -179.0, 179.0, -95.0]
    HANDSET_BUTTONS = [
        "BTN_NORTH",
        "BTN_WEST",
        "BTN_SOUTH",
        "BTN_EAST",
        "L1",
        "R1",
        "L2_BTN",
        "R2_BTN",
        "START",
        "SELECT",
        "HAT_UP",
        "HAT_DOWN",
        "HAT_LEFT",
        "HAT_RIGHT",
        "L3",
        "R3",
    ]

    def __init__(self, target_name):
        super().__init__(target_name)

        self.target = System.targets[target_name]
        position_filename = os.path.join(self.target.dir, "data", "position.bin")
        attitude_filename = os.path.join(self.target.dir, "data", "attitude.bin")
        position_data = None
        with open(position_filename, "rb") as f:
            position_data = f.read()
        attitude_data = None
        with open(attitude_filename, "rb") as f:
            attitude_data = f.read()
        self.position_file = BytesIO(position_data)
        self.position_file_size = len(position_data)
        self.attitude_file = BytesIO(attitude_data)
        self.attitude_file_size = len(attitude_data)
        self.position_file_bytes_read = 0
        self.attitude_file_bytes_read = 0

        self.images = []
        with open(os.path.join(self.target.dir, "public", "spiral.jpg"), "rb") as f:
            data = f.read()
            self.images.append(base64.b64encode(data))
        with open(os.path.join(self.target.dir, "public", "sun.jpg"), "rb") as f:
            data = f.read()
            self.images.append(base64.b64encode(data))
        with open(os.path.join(self.target.dir, "public", "ganymede.jpg"), "rb") as f:
            data = f.read()
            self.images.append(base64.b64encode(data))
        self.cur_image = 0

        self.pos_packet = Structure("BIG_ENDIAN")
        self.pos_packet.append_item("DAY", 16, "UINT")
        self.pos_packet.append_item("MSOD", 32, "UINT")
        self.pos_packet.append_item("USOMS", 16, "UINT")
        self.pos_packet.append_item("POSX", 32, "FLOAT")
        self.pos_packet.append_item("POSY", 32, "FLOAT")
        self.pos_packet.append_item("POSZ", 32, "FLOAT")
        self.pos_packet.append_item("SPARE1", 16, "UINT")
        self.pos_packet.append_item("SPARE2", 32, "UINT")
        self.pos_packet.append_item("SPARE3", 16, "UINT")
        self.pos_packet.append_item("VELX", 32, "FLOAT")
        self.pos_packet.append_item("VELY", 32, "FLOAT")
        self.pos_packet.append_item("VELZ", 32, "FLOAT")
        self.pos_packet.append_item("SPARE4", 32, "UINT")

        self.att_packet = Structure("BIG_ENDIAN")
        self.att_packet.append_item("DAY", 16, "UINT")
        self.att_packet.append_item("MSOD", 32, "UINT")
        self.att_packet.append_item("USOMS", 16, "UINT")
        self.att_packet.append_item("Q1", 32, "FLOAT")
        self.att_packet.append_item("Q2", 32, "FLOAT")
        self.att_packet.append_item("Q3", 32, "FLOAT")
        self.att_packet.append_item("Q4", 32, "FLOAT")
        self.att_packet.append_item("BIASX", 32, "FLOAT")
        self.att_packet.append_item("BIASY", 32, "FLOAT")
        self.att_packet.append_item("BIASZ", 32, "FLOAT")
        self.att_packet.append_item("SPARE", 32, "FLOAT")

        packet = self.tlm_packets["HEALTH_STATUS"]
        packet.write("CcsdsSeqFlags", "NOGROUP")
        packet.write("CcsdsLength", len(packet.buffer) - 7)
        packet.write("temp1", 50.0)
        packet.write("temp2", -20.0)
        packet.write("temp3", 85.0)
        packet.write("temp4", 0.0)
        packet.write("duration", 10.0)
        packet.write("collects", 0.0)
        packet.write("collect_type", "NORMAL")

        packet = self.tlm_packets["ADCS"]
        packet.write("CcsdsSeqFlags", "NOGROUP")
        packet.write("CcsdsLength", len(packet.buffer) - 7)

        packet = self.tlm_packets["PARAMS.PKT"]
        packet.write("CcsdsSeqFlags", "NOGROUP")
        packet.write("CcsdsLength", len(packet.buffer) - 7)
        packet.write("value1", 0)
        packet.write("value2", 0)
        packet.write("value3", 2)
        packet.write("value4", 0)
        packet.write("value5", 0)
        packet.write("P_2.2,2", BinaryAccessor.MIN_INT64)
        packet.write("P-3+3=3", BinaryAccessor.MAX_INT64)
        packet.write("P4!@#$%^&*?", 0)
        packet.write("P</5|\\>", 1740684371613049856)
        packet.write("P(:6;)", BinaryAccessor.MAX_UINT64)

        packet = self.tlm_packets["IMAGE"]
        packet.write("CcsdsSeqFlags", "NOGROUP")
        packet.write("CcsdsLength", len(packet.buffer) - 7)

        packet = self.tlm_packets["MECH"]
        packet.write("CcsdsSeqFlags", "NOGROUP")
        packet.write("CcsdsLength", len(packet.buffer) - 7)

        for name in ("POWER", "HANDSET", "NAV", "MOTION", "WEATHER", "PSU", "LAMP", "RELAY"):
            packet = self.tlm_packets[name]
            packet.write("CcsdsSeqFlags", "NOGROUP")
            packet.write("CcsdsLength", len(packet.buffer) - 7)

        packet = self.tlm_packets["MEMDUMP"]
        packet.write("CcsdsSeqFlags", "NOGROUP")

        self.solar_panel_positions = SimInst.SOLAR_PANEL_DFLTS[:]
        self.solar_panel_thread = None
        self.solar_panel_thread_cancel = False

        self.trackStars = list(range(10))
        self.trackStars[0] = 1237
        self.trackStars[1] = 1329
        self.trackStars[2] = 1333
        self.trackStars[3] = 1139
        self.trackStars[4] = 1161
        self.trackStars[5] = 682
        self.trackStars[6] = 717
        self.trackStars[7] = 814
        self.trackStars[8] = 583
        self.trackStars[9] = 622

        self.bad_temp2 = False
        self.last_temp2 = 0
        self.quiet = True
        self.time_offset = 0
        self.ip_address = 0
        self.variable_arrays_updated = False
        self.memdump_response = None
        self.crc = Crc32()

        # In volts, amps and ohms. The current limits allow the maximum voltage. Everything
        # starts in another state than on INST.
        self.supply: list[dict[str, Any]] = [
            {"on": True, "voltage": 5.0, "current": 2.5, "max_voltage": 20.0, "max_current": 3.0, "load": 8.0},
            {"on": True, "voltage": 3.3, "current": 0.5, "max_voltage": 8.0, "max_current": 1.0, "load": 20.0},
        ]
        self.lamp: dict[str, Any] = {"lit": "YES", "level": 128, "color": (16, 160, 255), "kelvin": 0}
        self.relay_closed = True
        # Packets to send right away because a command changed them
        self.changed: list[str] = []

    def set_rates(self):
        self.set_rate("ADCS", 10)
        self.set_rate("HEALTH_STATUS", 100)
        self.set_rate("PARAMS.PKT", 100)
        self.set_rate("IMAGE", 100)
        self.set_rate("MECH", 10)
        self.set_rate("JSONTLM", 500)
        self.set_rate("CBORTLM", 500)
        self.set_rate("XMLTLM", 500)
        self.set_rate("HTMLTLM", 500)
        self.set_rate("HYBRIDTLM", 500)
        self.set_rate("POWER", 100)
        self.set_rate("HANDSET", 10)
        self.set_rate("NAV", 100)
        self.set_rate("MOTION", 10)
        self.set_rate("WEATHER", 100)
        self.set_rate("PSU", 100)
        self.set_rate("LAMP", 100)
        self.set_rate("RELAY", 100)

    def tick_period_seconds(self):
        return 0.1  # Override this method to optimize

    def tick_increment(self):
        return 10  # Override this method to optimize

    def write(self, packet):
        name = packet.packet_name.upper()

        hs_packet = self.tlm_packets["HEALTH_STATUS"]
        params_packet = self.tlm_packets["PARAMS.PKT"]
        arrays_packet = self.tlm_packets["VARIABLE_ARRAYS"]
        json_packet = self.tlm_packets["JSONTLM"]
        cbor_packet = self.tlm_packets["CBORTLM"]
        xml_packet = self.tlm_packets["XMLTLM"]
        html_packet = self.tlm_packets["HTMLTLM"]
        hybrid_packet = self.tlm_packets["HYBRIDTLM"]

        match name:
            case "COLLECT":
                hs_packet.write("cmd_acpt_cnt", hs_packet.read("cmd_acpt_cnt") + 1)
                hs_packet.write("collects", hs_packet.read("collects") + 1)
                hs_packet.write("duration", packet.read("duration"))
                hs_packet.write("collect_type", packet.read("type"))
            case "ABORT" | "FLTCMD" | "ARYCMD":
                hs_packet.write("cmd_acpt_cnt", hs_packet.read("cmd_acpt_cnt") + 1)
            case "CLEAR":
                hs_packet.write("cmd_acpt_cnt", 0)
                hs_packet.write("collects", 0)
            case "SETPARAMS":
                hs_packet.write("cmd_acpt_cnt", hs_packet.read("cmd_acpt_cnt") + 1)
                params_packet.write("value1", packet.read("value1"))
                params_packet.write("value2", packet.read("value2"))
                params_packet.write("value3", packet.read("value3"))
                params_packet.write("value4", packet.read("value4"))
                params_packet.write("value5", packet.read("value5"))
                params_packet.write("P4!@#$%^&*?", packet.read("bigint"))
            case "ASCIICMD":
                hs_packet.write("cmd_acpt_cnt", hs_packet.read("cmd_acpt_cnt") + 1)
                hs_packet.write("asciicmd", packet.read("string"))
            case "SLRPNLDEPLOY":
                hs_packet.write("cmd_acpt_cnt", hs_packet.read("cmd_acpt_cnt") + 1)
                if self.solar_panel_thread and self.solar_panel_thread.is_alive():
                    return
                self.solar_panel_thread = threading.Thread(
                    target=self.solar_panel_thread_method
                )
                self.solar_panel_thread.start()
            case "SLRPNLRESET":
                hs_packet.write("cmd_acpt_cnt", hs_packet.read("cmd_acpt_cnt") + 1)
                kill_thread(self, self.solar_panel_thread)
                self.solar_panel_positions = SimInst.SOLAR_PANEL_DFLTS[:]
            case "MEMLOAD" | "BLOCK":
                hs_packet.write("cmd_acpt_cnt", hs_packet.read("cmd_acpt_cnt") + 1)
                hs_packet.write("blocktest", packet.read("data"))
            case "QUIET":
                hs_packet.write("cmd_acpt_cnt", hs_packet.read("cmd_acpt_cnt") + 1)
                if packet.read("state") == "TRUE":
                    self.quiet = True
                else:
                    self.quiet = False
            case "TIME_OFFSET":
                hs_packet.write("cmd_acpt_cnt", hs_packet.read("cmd_acpt_cnt") + 1)
                self.time_offset = packet.read("seconds")
                self.ip_address = packet.read("ip_address")
            case "HIDDEN":
                # Deliberately do not increment cmd_acpt_cnt
                self.tlm_packets["HIDDEN"].count = packet.read("count")
            case "JSONCMD":
                json_packet.buffer = packet.buffer
            case "CBORCMD":
                cbor_packet.buffer = packet.buffer
            case "XMLCMD":
                xml_packet.buffer = packet.buffer
            case "HTMLCMD":
                html_packet.buffer = packet.buffer
            case "HYBRIDCMD":
                hybrid_packet.buffer = packet.buffer
            case "VARIABLE_ARRAYS":
                self.variable_arrays_updated = True
                # Reset buffer to ensure proper bit_offset recalculation
                arrays_packet.buffer = bytearray(b"\x00" * arrays_packet.defined_length)
                # Write only arrays - variable_bit_size will auto-update length fields
                arrays_packet.write("array1", packet.read("ARRAY1"))
                arrays_packet.write("array2", packet.read("ARRAY2"))
            case "MEMDUMP":
                offset = packet.read("OFFSET")
                size = packet.read("SIZE")
                bad_crc = packet.read("BAD_CRC", "RAW")
                # Reject the command if the CRC over OFFSET, SIZE and BAD_CRC doesn't match
                if packet.read("CRC") != self.crc.calc(struct.pack(">IIB", offset, size, bad_crc)):
                    return
                # Reject sizes outside the command's range since cmd_raw skips range checks
                size_item = packet.get_item("SIZE")
                if not size_item.minimum <= size <= size_item.maximum:
                    return
                hs_packet.write("cmd_acpt_cnt", hs_packet.read("cmd_acpt_cnt") + 1)
                # Simulated memory is a byte counter where each byte holds its address
                data = bytearray((offset + i) & 0xFF for i in range(size))
                crc = self.crc.calc(data)
                if bad_crc == 1:
                    # Flip a random bit after calculating the CRC to simulate downlink corruption
                    bit = random.randrange(size * 8)  # NOSONAR - simulated bit error, not security related
                    data[bit // 8] ^= 0x80 >> (bit % 8)
                # Commands arrive on a different thread than read so only hand off the
                # values here and let read write them into the MEMDUMP packet
                self.memdump_response = (offset, bytes(data), crc)
            case "PSU_OUTPUT" | "PSU_VOLTAGE" | "PSU_CURRENT":
                self.command_supply(name, packet)
            case "LAMP_POWER" | "LAMP_LEVEL" | "LAMP_COLOR" | "LAMP_WHITE":
                hs_packet.write("cmd_acpt_cnt", hs_packet.read("cmd_acpt_cnt") + 1)
                self.command_lamp(name, packet)
            case "RELAY_SET":
                hs_packet.write("cmd_acpt_cnt", hs_packet.read("cmd_acpt_cnt") + 1)
                self.relay_closed = packet.read("CONTACT") == "CLOSED"
                self.changed.append("RELAY")
            case "RELAY_TOGGLE":
                hs_packet.write("cmd_acpt_cnt", hs_packet.read("cmd_acpt_cnt") + 1)
                self.relay_closed = not self.relay_closed
                self.changed.append("RELAY")

    def command_supply(self, name: str, packet: Packet) -> None:
        """Changes a channel of the power supply.

        Args:
            name: Name of the command.
            packet: The command.
        """
        number = packet.read("CHANNEL")
        # cmd_raw and cmd_no_range_check can send any number
        if not 1 <= number <= len(self.supply):
            return
        channel = self.supply[number - 1]
        if name == "PSU_OUTPUT":
            channel["on"] = packet.read("STATE") == "ENABLED"
        elif name == "PSU_VOLTAGE":
            voltage = packet.read("MILLIVOLTS") / 1000
            if voltage > channel["max_voltage"]:
                return
            channel["voltage"] = voltage
        else:
            current = packet.read("MILLIAMPS") / 1000
            if current > channel["max_current"]:
                return
            channel["current"] = current
        hs_packet = self.tlm_packets["HEALTH_STATUS"]
        hs_packet.write("cmd_acpt_cnt", hs_packet.read("cmd_acpt_cnt") + 1)
        self.changed.append("PSU")

    def command_lamp(self, name: str, packet: Packet) -> None:
        """Changes the lamp.

        Args:
            name: Name of the command.
            packet: The command.
        """
        if name == "LAMP_POWER":
            self.lamp["lit"] = packet.read("LIT")
        elif name == "LAMP_LEVEL":
            self.lamp["level"] = packet.read("LEVEL")
        elif name == "LAMP_COLOR":
            self.lamp["color"] = tuple(packet.read(color) for color in ("RED", "GREEN", "BLUE"))
            self.lamp["kelvin"] = 0
        else:
            self.lamp["kelvin"] = packet.read("KELVIN")
        self.changed.append("LAMP")

    def solar_panel_thread_method(self):
        self.solar_panel_thread_cancel = False
        for i in reversed(self.solar_panel_positions):
            while (self.solar_panel_positions[i] > 0.1) or (
                self.solar_panel_positions[i] < -0.1
            ):
                if self.solar_panel_positions[i] > 3.0:
                    self.solar_panel_positions[i] -= 3.0
                elif self.solar_panel_positions[i] < -3.0:
                    self.solar_panel_positions[i] += 3.0
                else:
                    self.solar_panel_positions[i] = 0.0
                time.sleep(0.10)
                if self.solar_panel_thread_cancel:
                    break
            if self.solar_panel_thread_cancel:
                self.solar_panel_thread_cancel = False
                break

    def graceful_kill(self):
        self.solar_panel_thread_cancel = True

    def read(self, count_100hz, time):
        pending_packets = self.get_pending_packets(count_100hz)
        changed, self.changed = self.changed, []
        for name in dict.fromkeys(changed):
            packet = self.tlm_packets[name]
            if not any(packet is pending for pending in pending_packets):
                pending_packets.append(packet)

        for packet in pending_packets:
            match packet.packet_name:
                case "ADCS":
                    # Read 44 Bytes for Position Data
                    pos_data = None
                    try:
                        pos_data = self.position_file.read(44)
                        self.position_file_bytes_read += 44
                    except OSError:
                        pass  # Do Nothing

                    if pos_data is None or len(pos_data) == 0:
                        # Assume end of file - close and reopen
                        self.position_file.seek(0)
                        pos_data = self.position_file.read(44)
                        self.position_file_bytes_read = 44

                    self.pos_packet.buffer = pos_data
                    packet.write("posx", self.pos_packet.read("posx"))
                    packet.write("posy", self.pos_packet.read("posy"))
                    packet.write("posz", self.pos_packet.read("posz"))
                    packet.write("velx", self.pos_packet.read("velx"))
                    packet.write("vely", self.pos_packet.read("vely"))
                    packet.write("velz", self.pos_packet.read("velz"))

                    # Read 40 Bytes for Attitude Data
                    att_data = None
                    try:
                        att_data = self.attitude_file.read(40)
                        self.attitude_file_bytes_read += 40
                    except OSError:
                        pass  # Do Nothing

                    if att_data is None or len(att_data) == 0:
                        self.attitude_file.seek(0)
                        att_data = self.attitude_file.read(40)
                        self.attitude_file_bytes_read = 40

                    self.att_packet.buffer = att_data
                    packet.write("q1", self.att_packet.read("q1"))
                    packet.write("q2", self.att_packet.read("q2"))
                    packet.write("q3", self.att_packet.read("q3"))
                    packet.write("q4", self.att_packet.read("q4"))
                    packet.write("biasx", self.att_packet.read("biasx"))
                    packet.write("biasy", self.att_packet.read("biasy"))
                    packet.write("biasy", self.att_packet.read("biasz"))

                    packet.write(
                        "star1id", self.trackStars[(int(count_100hz / 100) + 0) % 10]
                    )
                    packet.write(
                        "star2id", self.trackStars[(int(count_100hz / 100) + 1) % 10]
                    )
                    packet.write(
                        "star3id", self.trackStars[(int(count_100hz / 100) + 2) % 10]
                    )
                    packet.write(
                        "star4id", self.trackStars[(int(count_100hz / 100) + 3) % 10]
                    )
                    packet.write(
                        "star5id", self.trackStars[(int(count_100hz / 100) + 4) % 10]
                    )

                    packet.write(
                        "posprogress",
                        (
                            float(self.position_file_bytes_read)
                            / float(self.position_file_size)
                        )
                        * 100.0,
                    )
                    packet.write(
                        "attprogress",
                        (
                            float(self.attitude_file_bytes_read)
                            / float(self.attitude_file_size)
                        )
                        * 100.0,
                    )

                    packet.write("timesec", int(time - self.time_offset))
                    packet.write("timeus", int((time % 1) * 1000000))
                    packet.write("ccsdsseqcnt", packet.read("ccsdsseqcnt") + 1)

                case "HEALTH_STATUS":
                    if self.quiet:
                        self.bad_temp2 = False
                        self.cycle_tlm_item(packet, "temp1", -15.0, 15.0, 5.0)
                        self.cycle_tlm_item(packet, "temp2", -50.0, 25.0, -1.0)
                        self.cycle_tlm_item(packet, "temp3", 0.0, 50.0, 2.0)
                        self.cycle_tlm_item(packet, "temp4", 0.0, 20.0, -0.1)
                        self.cycle_tlm_item(packet, "bracket[0]", 0, 100, 10)
                    else:
                        self.cycle_tlm_item(packet, "temp1", -95.0, 95.0, 5.0)
                        if self.bad_temp2:
                            packet.write("temp2", self.last_temp2)
                            self.bad_temp2 = False
                        self.last_temp2 = self.cycle_tlm_item(
                            packet, "temp2", -50.0, 50.0, -1.0
                        )
                        if abs(abs(packet.read("temp2")) - 30) < 2:
                            packet.write("temp2", float("nan"))
                            self.bad_temp2 = True
                        elif abs(abs(packet.read("temp2")) - 20) < 2:
                            packet.write("temp2", float("-inf"))
                            self.bad_temp2 = True
                        elif abs(abs(packet.read("temp2")) - 10) < 2:
                            packet.write("temp2", float("inf"))
                            self.bad_temp2 = True
                        self.cycle_tlm_item(packet, "temp3", -30.0, 80.0, 2.0)
                        self.cycle_tlm_item(packet, "temp4", 0.0, 20.0, -0.1)
                        self.cycle_tlm_item(packet, "bracket[0]", 0, 255, 10)

                    packet.write("timesec", int(time - self.time_offset))
                    packet.write("timeus", int((time % 1) * 1000000))
                    packet.write("ccsdsseqcnt", packet.read("ccsdsseqcnt") + 1)

                    ary = []
                    for index in range(0, 10):
                        ary.append(index)
                    packet.write("ary", ary)

                    if self.quiet:
                        packet.write("ground1status", "CONNECTED")
                        packet.write("ground2status", "CONNECTED")
                    else:
                        if count_100hz % 1000 == 0:
                            if packet.read("ground1status") == "CONNECTED":
                                packet.write("ground1status", "UNAVAILABLE")
                            else:
                                packet.write("ground1status", "CONNECTED")

                        if count_100hz % 500 == 0:
                            if packet.read("ground2status") == "CONNECTED":
                                packet.write("ground2status", "UNAVAILABLE")
                            else:
                                packet.write("ground2status", "CONNECTED")

                case "PARAMS.PKT":
                    packet.write("timesec", int(time - self.time_offset))
                    packet.write("timeus", int((time % 1) * 1000000))
                    packet.write("ccsdsseqcnt", packet.read("ccsdsseqcnt") + 1)
                    packet.write("ip_address", self.ip_address)

                    if self.quiet:
                        packet.write("value2", 0)
                        packet.write("value4", 0)
                    else:
                        packet.write("value2", 1)
                        packet.write("value4", 1)

                case "IMAGE":
                    packet.write("timesec", int(time - self.time_offset))
                    packet.write("timeus", int((time % 1) * 1000000))
                    packet.write("ccsdsseqcnt", packet.read("ccsdsseqcnt") + 1)
                    if packet.read("ccsdsseqcnt") % 20 == 0:
                        self.cur_image += 1
                        if self.cur_image == len(self.images):
                            self.cur_image = 0
                        packet.write("image", self.images[self.cur_image])
                    # Create an Array of random bytes
                    packet.write("block", random.randbytes(1000))

                case "MECH":
                    packet.write("timesec", int(time - self.time_offset))
                    packet.write("timeus", int((time % 1) * 1000000))
                    packet.write("ccsdsseqcnt", packet.read("ccsdsseqcnt") + 1)
                    packet.write("slrpnl1", self.solar_panel_positions[0])
                    packet.write("slrpnl2", self.solar_panel_positions[1])
                    packet.write("slrpnl3", self.solar_panel_positions[2])
                    packet.write("slrpnl4", self.solar_panel_positions[3])
                    packet.write("slrpnl5", self.solar_panel_positions[4])
                    packet.write("current", 0.5)
                    packet.write(
                        "strings",
                        [
                            "STRING1".ljust(256, "\x00"),
                            "STRING2".ljust(256, "\x00"),
                            "STRING3".ljust(256, "\x00"),
                        ],
                    )
                    packet.write("CcsdsLength", len(packet.buffer) - 7)

                case "POWER":
                    packet.write("timesec", int(time - self.time_offset))
                    packet.write("timeus", int((time % 1) * 1000000))
                    packet.write("ccsdsseqcnt", packet.read("ccsdsseqcnt") + 1)
                    # Discharges for two minutes and then charges for one,
                    # a minute ahead of INST
                    seconds = (count_100hz // 100 + 60) % 180
                    charging = seconds >= 120
                    used = (180 - seconds) / 60.0 if charging else seconds / 120.0
                    # Low enough for its limits, unless quiet
                    lowest = 40.0 if self.quiet else 15.0
                    charge = 100.0 - (100.0 - lowest) * used
                    packet.write("batt_charge", charge)
                    packet.write("batt_voltage", round(10500 + charge * 21))
                    packet.write("batt_current", -2500 if charging else 1250)
                    packet.write("charger", "CONNECTED" if charging else "DISCONNECTED")

                case "HANDSET":
                    packet.write("timesec", int(time - self.time_offset))
                    packet.write("timeus", int((time % 1) * 1000000))
                    packet.write("ccsdsseqcnt", packet.read("ccsdsseqcnt") + 1)
                    # The other way around from INST
                    angle = -count_100hz / 100.0
                    packet.write("lx", round(127.5 + 127.5 * math.cos(angle)))
                    packet.write("ly", round(127.5 - 127.5 * math.sin(angle)))
                    packet.write("rx", round(127.5 + 127.5 * math.sin(angle / 2)))
                    packet.write("ry", round(127.5 - 127.5 * math.sin(angle / 3)))
                    # One button at a time, with a trigger's travel while it's pressed
                    pressed = self.HANDSET_BUTTONS[(count_100hz // 100) % len(self.HANDSET_BUTTONS)]
                    for button in self.HANDSET_BUTTONS:
                        packet.write(button, 1 if button == pressed else 0)
                    packet.write("l2", 200 if pressed == "L2_BTN" else 0)
                    packet.write("r2", 200 if pressed == "R2_BTN" else 0)

                case "NAV":
                    packet.write("timesec", int(time - self.time_offset))
                    packet.write("timeus", int((time % 1) * 1000000))
                    packet.write("ccsdsseqcnt", packet.read("ccsdsseqcnt") + 1)
                    # Flies circles of 20 km around Denver in 10 minutes, where INST is
                    # in orbit
                    heading = (time % 600) / 600 * 360
                    bearing = math.radians(heading - 90)
                    latitude = 39.7392 + 0.18 * math.cos(bearing)
                    longitude = -104.9903 + 0.18 * math.sin(bearing) / math.cos(math.radians(39.7392))
                    packet.write("lat", round(latitude * 1e7))
                    packet.write("lon", round(longitude * 1e7))
                    packet.write("alt", 3000.0)
                    packet.write("vel", 209.4)
                    packet.write("heading", round(heading * 100))
                    # Loses its position for ten seconds every three minutes
                    locked = (count_100hz // 100) % 180 < 170
                    packet.write("receiver", "LOCKED" if locked else "SEARCHING")
                    packet.write("sats", 11 if locked else 2)

                case "MOTION":
                    packet.write("timesec", int(time - self.time_offset))
                    packet.write("timeus", int((time % 1) * 1000000))
                    packet.write("ccsdsseqcnt", packet.read("ccsdsseqcnt") + 1)
                    # Rocks slowly, so gravity moves between the axes. The other way
                    # around from INST.
                    seconds = -count_100hz / 100.0
                    roll = math.radians(30 * math.sin(seconds / 3))
                    pitch = math.radians(20 * math.sin(seconds / 2))
                    packet.write("rate_x", round(-1000 * math.cos(seconds / 3)))
                    packet.write("rate_y", round(-1000 * math.cos(seconds / 2)))
                    packet.write("rate_z", round(200 * math.sin(seconds / 5)))
                    packet.write("acc_x", round(-1000 * math.sin(pitch)))
                    packet.write("acc_y", round(1000 * math.sin(roll) * math.cos(pitch)))
                    packet.write("acc_z", round(1000 * math.cos(roll) * math.cos(pitch)))
                    packet.write("field_x", round(200 * math.cos(seconds / 20)))
                    packet.write("field_y", round(200 * math.sin(seconds / 20)))
                    packet.write("field_z", -450)

                case "WEATHER":
                    packet.write("timesec", int(time - self.time_offset))
                    packet.write("timeus", int((time % 1) * 1000000))
                    packet.write("ccsdsseqcnt", packet.read("ccsdsseqcnt") + 1)
                    angle = count_100hz / 100.0 / 60
                    # Colder and wetter than INST
                    packet.write("air_temp", 8.0 + 4 * math.sin(angle))
                    packet.write("air_humidity", 71.0 - 12 * math.sin(angle))

                case "PSU":
                    packet.write("timesec", int(time - self.time_offset))
                    packet.write("timeus", int((time % 1) * 1000000))
                    packet.write("ccsdsseqcnt", packet.read("ccsdsseqcnt") + 1)
                    for number, channel in enumerate(self.supply, start=1):
                        # Above the current limit, the voltage drops until the load only takes that much
                        current = min(channel["voltage"] / channel["load"], channel["current"]) if channel["on"] else 0
                        voltage = current * channel["load"]
                        packet.write(f"OUT_{number}", "ENABLED" if channel["on"] else "DISABLED")
                        packet.write(f"VSET_{number}", round(channel["voltage"] * 1000))
                        packet.write(f"ISET_{number}", round(channel["current"] * 1000))
                        packet.write(f"VOUT_{number}", round(voltage * 1000))
                        packet.write(f"IOUT_{number}", round(current * 1000))
                        packet.write(f"POUT_{number}", round(voltage * current * 1000))
                        limited = channel["voltage"] / channel["load"] > channel["current"]
                        regulation = "CURRENT" if limited else "VOLTAGE"
                        packet.write(f"REG_{number}", regulation if channel["on"] else "NOTHING")

                case "LAMP":
                    packet.write("timesec", int(time - self.time_offset))
                    packet.write("timeus", int((time % 1) * 1000000))
                    packet.write("ccsdsseqcnt", packet.read("ccsdsseqcnt") + 1)
                    packet.write("lit", self.lamp["lit"])
                    packet.write("level", self.lamp["level"])
                    for name, value in zip(("red", "green", "blue"), self.lamp["color"], strict=True):
                        packet.write(name, value)
                    packet.write("kelvin", self.lamp["kelvin"])

                case "RELAY":
                    packet.write("timesec", int(time - self.time_offset))
                    packet.write("timeus", int((time % 1) * 1000000))
                    packet.write("ccsdsseqcnt", packet.read("ccsdsseqcnt") + 1)
                    packet.write("contact", "CLOSED" if self.relay_closed else "OPEN")

        # Every 10s throw an unknown packet at the server just to demo that
        if not self.quiet and count_100hz % 1000 == 900:
            pending_packets.append(
                Packet(None, None, "BIG_ENDIAN", None, random.randbytes(10))
            )

        if self.variable_arrays_updated:
            self.variable_arrays_updated = False
            arrays_packet = self.tlm_packets["VARIABLE_ARRAYS"]
            arrays_packet.write("timesec", int(time - self.time_offset))
            arrays_packet.write("timeus", int((time % 1) * 1000000))
            arrays_packet.write("ccsdsseqcnt", arrays_packet.read("ccsdsseqcnt") + 1)
            pending_packets.append(arrays_packet)

        memdump_response, self.memdump_response = self.memdump_response, None
        if memdump_response:
            offset, data, crc = memdump_response
            memdump_packet = self.tlm_packets["MEMDUMP"]
            memdump_packet.write("OFFSET", offset)
            # Writing DATA resizes the packet and updates SIZE due to VARIABLE_BIT_SIZE
            memdump_packet.write("DATA", data)
            memdump_packet.write("CRC", crc)
            memdump_packet.write("ccsdslength", len(memdump_packet.buffer) - 7)
            memdump_packet.write("timesec", int(time - self.time_offset))
            memdump_packet.write("timeus", int((time % 1) * 1000000))
            memdump_packet.write("ccsdsseqcnt", memdump_packet.read("ccsdsseqcnt") + 1)
            pending_packets.append(memdump_packet)

        return pending_packets
