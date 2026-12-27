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
#
# A portion of this file was funded by Blue Origin Enterprises, L.P.
# See https://github.com/OpenC3/cosmos/pull/1953

import base64
import os
import re
import tempfile
import traceback

from openc3.config.config_parser import ConfigParser
from openc3.conversions.generic_conversion import GenericConversion
from openc3.conversions.polynomial_conversion import PolynomialConversion
from openc3.conversions.segmented_polynomial_conversion import (
    SegmentedPolynomialConversion,
)
from openc3.packets.ontology_command import OntologyCommand
from openc3.packets.ontology_mapping import OntologyMapping
from openc3.packets.packet import Packet
from openc3.packets.parsers.format_string_parser import FormatStringParser
from openc3.packets.parsers.limits_parser import LimitsParser
from openc3.packets.parsers.limits_response_parser import LimitsResponseParser
from openc3.packets.parsers.packet_item_parser import PacketItemParser
from openc3.packets.parsers.packet_parser import PacketParser
from openc3.packets.parsers.processor_parser import ProcessorParser
from openc3.packets.parsers.state_parser import StateParser
from openc3.top_level import get_class_from_module
from openc3.utilities.extract import convert_to_value
from openc3.utilities.logger import Logger
from openc3.utilities.string import (
    class_name_to_filename,
    filename_to_class_name,
    filename_to_module,
    quote_if_necessary,
)


class PacketConfig:
    # Limits groups become items in the <TARGET> LIMITS_GROUP packet of the target
    # which defines them, named <GROUP> and <GROUP>_ENABLED
    LIMITS_GROUP_PACKET = "LIMITS_GROUP"
    LIMITS_GROUP_ENABLED_SUFFIX = "_ENABLED"
    # BLUE when every member is BLUE, DISABLED when limits are disabled on every member
    LIMITS_GROUP_STATES = {"GREEN": 0, "YELLOW": 1, "RED": 2, "BLUE": 3, "DISABLED": 4}
    # PARTIAL when limits are enabled on some members but not all
    LIMITS_GROUP_ENABLED_STATES = {"FALSE": 0, "TRUE": 1, "PARTIAL": 2}
    # QuestDB column name limit (TargetModel MAX_COLUMN_HEADER_LENGTH) minus room for _ENABLED
    MAX_LIMITS_GROUP_NAME_LENGTH = 127 - len(LIMITS_GROUP_ENABLED_SUFFIX)
    # Characters QuestDBClient.sanitize_column_name replaces with '_'. Group names
    # can't contain them so every group has its own column (TEMP.A and TEMP_A would share one).
    LIMITS_GROUP_COLUMN_INVALID_CHARS = r'[?\.,\'"\\/:)(+=\-*%~;!@#$^&]'
    COMMAND_STRING = "Command"
    TELEMETRY_STRING = "Telemetry"
    # Note: DERIVED is not a valid converted type. Also TIME is currently only a converted type
    CONVERTED_DATA_TYPES = [
        "INT",
        "UINT",
        "FLOAT",
        "STRING",
        "BLOCK",
        "BOOL",
        "OBJECT",
        "ARRAY",
        "ANY",
        "TIME",
    ]

    # Packet and item keywords allowed after MAP_TLM and MAP_CMD. ONTOLOGY and the mapping
    # keywords are only for the file the Ruby OntologyGenerator writes, which checks the
    # names they give.
    ONTOLOGY_MAPPING_KEYWORDS = {
        "MAP_TLM": [
            "MAP_TLM",
            "MAP_ITEM",
            "READ_CONVERSION",
            "POLY_READ_CONVERSION",
            "SEG_POLY_READ_CONVERSION",
        ],
        "MAP_CMD": [
            "MAP_PARAM",
            "SET_PARAM",
            "WRITE_CONVERSION",
            "POLY_WRITE_CONVERSION",
            "SEG_POLY_WRITE_CONVERSION",
        ],
    }

    # descriptions: Whether to keep packet and item descriptions. Pass False in
    #   processes that never display them (e.g. decom and interface microservices)
    #   to reduce memory on large definitions.
    def __init__(self, descriptions=True):
        self.descriptions = descriptions
        self.name = None
        self.telemetry = {}
        self.commands = {}
        # Limits groups keyed by the name of the target which defines them and then by
        # the group name. Each member is [target_name, packet_name, item_name] and a
        # nested group is the member [<TARGET>, "LIMITS_GROUP", <GROUP>].
        self.limits_groups = {}
        self.limits_sets = ["DEFAULT"]
        self.converted_type = None
        self.converted_bit_size = None
        self.proc_text = ""
        self.building_generic_conversion = False
        # Used for errors raised when finishing an item
        self._current_parser: ConfigParser | None = None
        # Hash of Hashes. First index by target name and then item name.
        # Returns an array of packets with that target and item.
        self.latest_data = {}
        # The ontology packets filled in from each native packet, keyed by target name
        # and then native packet name
        self.ontology_mappings: dict[str, dict[str, list[OntologyMapping]]] = {}
        # The translation of each generated ontology command, keyed by target name and then
        # ontology command name
        self.ontology_commands: dict[str, dict[str, OntologyCommand]] = {}
        self.warnings = []
        self.cmd_id_value_hash = {}
        self.cmd_subpacket_id_value_hash = {}
        self.cmd_id_signature = {}
        self.cmd_subpacket_id_signature = {}
        self.cmd_unique_id_mode = {}
        self.cmd_subpacket_unique_id_mode = {}
        self.tlm_id_value_hash = {}
        self.tlm_subpacket_id_value_hash = {}
        self.tlm_id_signature = {}
        self.tlm_subpacket_id_signature = {}
        self.tlm_unique_id_mode = {}
        self.tlm_subpacket_unique_id_mode = {}

        # Create unknown packets
        self.commands["UNKNOWN"] = {}
        self.commands["UNKNOWN"]["UNKNOWN"] = Packet("UNKNOWN", "UNKNOWN", "BIG_ENDIAN")
        self.telemetry["UNKNOWN"] = {}
        self.telemetry["UNKNOWN"]["UNKNOWN"] = Packet("UNKNOWN", "UNKNOWN", "BIG_ENDIAN")

        self.reset_processing_variables()

    #########################################################################
    # The following methods process a command or telemetry packet config file
    #########################################################################

    def process_file(self, filename: str, process_target_name: str | None) -> None:
        """Process a COSMOS configuration file to build up the commands, telemetry, and limits groups.

        Partial files (whose names start with an underscore) are skipped since
        they are included into another file.

        Args:
            filename: The name of the configuration file
            process_target_name: The target name

        Raises:
            NotImplementedError: If the file is an XTCE file
            ValueError: If process_target_name is None
            ConfigParser.Error: If the configuration is invalid
        """
        # Handle .xtce files
        file_ext = os.path.splitext(filename)[1].lower()
        if file_ext == ".xtce":
            raise NotImplementedError(
                f"XTCE file parsing is not yet implemented in Python. "
                f"File: {filename}\n"
                f"Please use OpenC3 .txt format or convert from XTCE using external tools."
            )

        # Partial files are included into another file and thus aren't directly processed
        # Partials start with underscore
        if os.path.basename(filename)[0] == "_":
            return

        self.converted_type = None
        self.converted_bit_size = None
        self.proc_text = ""
        self.building_generic_conversion = False

        if process_target_name:
            process_target_name = process_target_name.upper()
        else:
            raise ValueError("process_target_name is required (XTCE parsing not yet implemented)")
        parser = ConfigParser("https://docs.openc3.com/docs")
        parser.target_name = process_target_name
        self._current_parser = parser
        for keyword, params in parser.parse_file(filename):
            if self.building_generic_conversion:
                match keyword:
                    # Complete a generic conversion
                    case "GENERIC_READ_CONVERSION_END" | "GENERIC_WRITE_CONVERSION_END":
                        parser.verify_num_parameters(0, 0, keyword)
                        if not self.current_item:
                            raise parser.error(f"{keyword} requires a current item")
                        if "READ" in keyword:
                            self.current_item.read_conversion = GenericConversion(
                                self.proc_text,
                                self.converted_type,
                                self.converted_bit_size,
                            )
                        if "WRITE" in keyword:
                            self.current_item.write_conversion = GenericConversion(
                                self.proc_text,
                                self.converted_type,
                                self.converted_bit_size,
                            )
                        self.building_generic_conversion = False
                        parser.set_preserve_lines(False)
                    # Add the current config.line to the conversion being built
                    case _:
                        if parser.line:
                            self.proc_text += parser.line + "\n"

            else:  # not building generic conversion
                match keyword:
                    # Start a new packet
                    case "COMMAND":
                        self.finish_packet()
                        self.current_packet = PacketParser.parse_command(
                            parser, process_target_name, self.commands, self.warnings
                        )
                        self.current_cmd_or_tlm = PacketConfig.COMMAND_STRING

                    case "TELEMETRY":
                        self.finish_packet()
                        # LIMITS_GROUP is generated from the target's limits groups (see build_limits_group_packet)
                        if len(params) > 1 and params[1].upper() == self.LIMITS_GROUP_PACKET:
                            raise parser.error(
                                f"Telemetry packet name {self.LIMITS_GROUP_PACKET} is reserved for the limits groups a target defines. Rename the packet."
                            )
                        self.current_packet = PacketParser.parse_telemetry(
                            parser,
                            process_target_name,
                            self.telemetry,
                            self.latest_data,
                            self.warnings,
                        )
                        self.current_cmd_or_tlm = PacketConfig.TELEMETRY_STRING

                    # Select an existing packet for editing
                    case "SELECT_COMMAND" | "SELECT_TELEMETRY":
                        usage = f"{keyword} <TARGET NAME> <PACKET NAME>"
                        self.finish_packet()
                        parser.verify_num_parameters(2, 2, usage)
                        target_name = process_target_name
                        if target_name == "SYSTEM":
                            target_name = params[0].upper()
                        packet_name = params[1].upper()

                        self.current_packet = None
                        if "COMMAND" in keyword:
                            self.current_cmd_or_tlm = PacketConfig.COMMAND_STRING
                            if self.commands.get(target_name):
                                self.current_packet = self.commands[target_name][packet_name]
                        else:
                            self.current_cmd_or_tlm = PacketConfig.TELEMETRY_STRING
                            if self.telemetry.get(target_name):
                                self.current_packet = self.telemetry[target_name][packet_name]

                        if not self.current_packet:
                            raise parser.error("Packet not found", usage)

                    # Start the creation of a new limits group
                    case "LIMITS_GROUP":
                        usage = "LIMITS_GROUP <GROUP NAME>"
                        parser.verify_num_parameters(1, 1, usage)
                        self.current_limits_group = params[0].upper()
                        # The group becomes items in <TARGET> LIMITS_GROUP so a name which can't
                        # is skipped, along with its LIMITS_GROUP_ITEM and NESTED_LIMITS_GROUP lines
                        error = PacketConfig.limits_group_name_error(self.current_limits_group)
                        if error:
                            self._limits_group_warning(
                                parser, f"LIMITS_GROUP {self.current_limits_group} {error}. Skipping the group."
                            )
                            self.current_limits_group = None
                        else:
                            self.limits_groups.setdefault(process_target_name, {}).setdefault(
                                self.current_limits_group, []
                            )

                    # Add a telemetry item to the limits group
                    case "LIMITS_GROUP_ITEM":
                        usage = "LIMITS_GROUP_ITEM <TARGET NAME> <PACKET NAME> <ITEM NAME>"
                        parser.verify_num_parameters(3, 3, usage)
                        if self.current_limits_group:
                            item = [params[0].upper(), params[1].upper(), params[2].upper()]
                            # Members in a LIMITS_GROUP packet are nested groups, added with NESTED_LIMITS_GROUP
                            if item[1] == self.LIMITS_GROUP_PACKET:
                                self._limits_group_warning(
                                    parser,
                                    f"LIMITS_GROUP {self.current_limits_group} member {' '.join(item)}: use NESTED_LIMITS_GROUP {item[0]} {item[2]} to nest a limits group. Skipping the member.",
                                )
                            else:
                                self.limits_groups[process_target_name][self.current_limits_group].append(item)

                    # Add a nested limits group to the limits group
                    case "NESTED_LIMITS_GROUP":
                        usage = "NESTED_LIMITS_GROUP <GROUP NAME> or NESTED_LIMITS_GROUP <TARGET NAME> <GROUP NAME>"
                        parser.verify_num_parameters(1, 2, usage)
                        if self.current_limits_group:
                            # A nested group is stored as the item which carries its rollup. A
                            # group name alone is a group of this target.
                            if len(params) == 1:
                                item = [process_target_name, self.LIMITS_GROUP_PACKET, params[0].upper()]
                            else:
                                item = [params[0].upper(), self.LIMITS_GROUP_PACKET, params[1].upper()]
                            # The name must be one LIMITS_GROUP accepts (the child can be installed later)
                            error = PacketConfig.limits_group_name_error(item[2])
                            if error:
                                self._limits_group_warning(
                                    parser,
                                    f"LIMITS_GROUP {self.current_limits_group} member NESTED_LIMITS_GROUP {item[0]} {item[2]}: LIMITS_GROUP {item[2]} {error}. Skipping the member.",
                                )
                            else:
                                self.limits_groups[process_target_name][self.current_limits_group].append(item)

                    #######################################################################
                    # All the following keywords must have a current packet defined
                    #######################################################################
                    case (
                        "SELECT_ITEM"
                        | "SELECT_PARAMETER"
                        | "DELETE_ITEM"
                        | "DELETE_PARAMETER"
                        | "ITEM"
                        | "PARAMETER"
                        | "ID_ITEM"
                        | "ID_PARAMETER"
                        | "ARRAY_ITEM"
                        | "ARRAY_PARAMETER"
                        | "APPEND_ITEM"
                        | "APPEND_PARAMETER"
                        | "APPEND_ID_ITEM"
                        | "APPEND_ID_PARAMETER"
                        | "APPEND_ARRAY_ITEM"
                        | "APPEND_ARRAY_PARAMETER"
                        | "ALLOW_SHORT"
                        | "HAZARDOUS"
                        | "RESTRICTED"
                        | "PROCESSOR"
                        | "META"
                        | "DISABLE_MESSAGES"
                        | "HIDDEN"
                        | "DISABLED"
                        | "SUBPACKET"
                        | "VIRTUAL"
                        | "CATCHALL"
                        | "ACCESSOR"
                        | "VALIDATOR"
                        | "SUBPACKETIZER"
                        | "TEMPLATE"
                        | "TEMPLATE_BASE64"
                        | "TEMPLATE_FILE"
                        | "RESPONSE"
                        | "ERROR_RESPONSE"
                        | "SCREEN"
                        | "RELATED_ITEM"
                        | "IGNORE_OVERLAP"
                        | "STRUCTURE"
                        | "APPEND_STRUCTURE"
                        | "ONTOLOGY"
                        | "MAP_TLM"
                        | "MAP_ITEM"
                        | "MAP_CMD"
                        | "MAP_PARAM"
                        | "SET_PARAM"
                    ):
                        if not self.current_packet:
                            raise parser.error(f"No current packet for {keyword}")
                        self._check_ontology_mapping_keyword(parser, keyword)
                        self.process_current_packet(parser, keyword, params)

                    #######################################################################
                    # All the following keywords must have a current item defined
                    #######################################################################
                    case (
                        "STATE"
                        | "READ_CONVERSION"
                        | "WRITE_CONVERSION"
                        | "POLY_READ_CONVERSION"
                        | "POLY_WRITE_CONVERSION"
                        | "SEG_POLY_READ_CONVERSION"
                        | "SEG_POLY_WRITE_CONVERSION"
                        | "GENERIC_READ_CONVERSION_START"
                        | "GENERIC_WRITE_CONVERSION_START"
                        | "CONVERTED_DATA"
                        | "REQUIRED"
                        | "LIMITS"
                        | "LIMITS_STATE"
                        | "LIMITS_RESPONSE"
                        | "UNITS"
                        | "FORMAT_STRING"
                        | "DESCRIPTION"
                        | "MINIMUM_VALUE"
                        | "MAXIMUM_VALUE"
                        | "DEFAULT_VALUE"
                        | "OVERFLOW"
                        | "OVERLAP"
                        | "KEY"
                        | "VARIABLE_BIT_SIZE"
                        | "OBFUSCATE"
                    ):
                        if not self.current_item:
                            raise parser.error(f"No current item for {keyword}")
                        self._check_ontology_mapping_keyword(parser, keyword)
                        self.process_current_item(parser, keyword, params)

                    case _:
                        # blank config.lines will have a None keyword and should not raise an exception
                        if keyword:
                            raise parser.error(f"Unknown keyword '{keyword}'")

        # Complete the last defined packet
        self.finish_packet()
        self._current_parser = None

    def to_config(self, output_dir):
        """Export packet configurations to text files

        Args:
            output_dir (str): Directory to write configuration files to
        """
        os.makedirs(output_dir, exist_ok=True)

        # Export telemetry packets
        for target_name, packets in self.telemetry.items():
            if target_name == "UNKNOWN":
                continue

            target_cmd_tlm_dir = os.path.join(output_dir, target_name, "cmd_tlm")
            os.makedirs(target_cmd_tlm_dir, exist_ok=True)
            filename = os.path.join(target_cmd_tlm_dir, f"{target_name.lower()}_tlm.txt")

            # Remove existing file if it exists
            if os.path.exists(filename):
                os.remove(filename)

            # Write all telemetry packets for this target
            for packet_name, packet in packets.items():
                # The limits group packet is generated from the limits groups written below,
                # and ontology packets are generated from the target's IMPLEMENTS lines
                if packet_name == self.LIMITS_GROUP_PACKET or packet.ontology_generated:
                    continue
                if "../" in filename or "..\\" in filename:
                    raise ValueError(f"Path traversal detected in filename: {filename}")

                with open(filename, "a") as f:
                    f.write(packet.to_config("TELEMETRY"))
                    f.write("\n")

        # Export command packets
        for target_name, packets in self.commands.items():
            if target_name == "UNKNOWN":
                continue

            target_cmd_tlm_dir = os.path.join(output_dir, target_name, "cmd_tlm")
            os.makedirs(target_cmd_tlm_dir, exist_ok=True)
            filename = os.path.join(target_cmd_tlm_dir, f"{target_name.lower()}_cmd.txt")

            # Remove existing file if it exists
            if os.path.exists(filename):
                os.remove(filename)

            # Write all command packets for this target
            for _packet_name, packet in packets.items():
                if packet.ontology_generated:
                    continue
                with open(filename, "a") as f:
                    f.write(packet.to_config("COMMAND"))
                    f.write("\n")

        # Export limits groups into the target which defines them
        for target_name, groups in self.limits_groups.items():
            if not groups:
                continue
            target_cmd_tlm_dir = os.path.join(output_dir, target_name, "cmd_tlm")
            os.makedirs(target_cmd_tlm_dir, exist_ok=True)
            filename = os.path.join(target_cmd_tlm_dir, "limits_groups.txt")

            if "../" in filename or "..\\" in filename:
                raise ValueError(f"Path traversal detected in filename: {filename}")

            with open(filename, "w") as f:
                for limits_group_name, limits_group_items in groups.items():
                    f.write(f"LIMITS_GROUP {quote_if_necessary(limits_group_name)}\n")
                    for item_target_name, packet_name, item_name in limits_group_items:
                        if packet_name == self.LIMITS_GROUP_PACKET:
                            if item_target_name == target_name:
                                f.write(f"  NESTED_LIMITS_GROUP {quote_if_necessary(item_name)}\n")
                            else:
                                f.write(
                                    f"  NESTED_LIMITS_GROUP {quote_if_necessary(item_target_name)} {quote_if_necessary(item_name)}\n"
                                )
                        else:
                            f.write(
                                f"  LIMITS_GROUP_ITEM {quote_if_necessary(item_target_name)} "
                                f"{quote_if_necessary(packet_name)} {quote_if_necessary(item_name)}\n"
                            )
                    f.write("\n")

    def to_xtce(self, output_dir):
        """Export packet configurations to XTCE format

        Args:
            output_dir (str): Directory to write XTCE files to
        """
        from openc3.packets.parsers.xtce_converter import XtceConverter

        XtceConverter.convert(self.commands, self.telemetry, output_dir)

    # Add current packet into hash if it exists
    def finish_packet(self):
        self.finish_item()
        if self.current_packet:
            if not self.descriptions:
                self.current_packet.description = None
                # Reserved items (PACKET_TIMESECONDS, etc.) get descriptions from
                # define_reserved_items and never pass through finish_item
                for item in self.current_packet.sorted_items:
                    item.description = None
            warnings = self.current_packet.check_bit_offsets()
            if len(warnings) > 0:
                self.warnings += warnings
            if (
                not self.current_packet.virtual
                and not self.current_packet.disabled
                and not self.current_packet.catchall
                and self.current_packet.target_name != "UNKNOWN"
                and not self.current_packet.id_items
            ):
                pkt_type = "Command" if self.current_cmd_or_tlm == PacketConfig.COMMAND_STRING else "Telemetry"
                self.warnings.append(
                    f"{pkt_type} packet {self.current_packet.target_name} {self.current_packet.packet_name} has no ID_ITEMS and will match all buffers"
                )
            if self.current_cmd_or_tlm == PacketConfig.COMMAND_STRING:
                PacketParser.check_item_data_types(self.current_packet)
                self.commands[self.current_packet.target_name][self.current_packet.packet_name] = self.current_packet
                if not self.current_packet.virtual:
                    if self.current_packet.subpacket:
                        self.build_id_metadata(
                            self.current_packet,
                            self.cmd_subpacket_id_value_hash,
                            self.cmd_subpacket_id_signature,
                            self.cmd_subpacket_unique_id_mode,
                        )
                    else:
                        self.build_id_metadata(
                            self.current_packet,
                            self.cmd_id_value_hash,
                            self.cmd_id_signature,
                            self.cmd_unique_id_mode,
                        )
            else:
                self.telemetry[self.current_packet.target_name][self.current_packet.packet_name] = self.current_packet
                if not self.current_packet.virtual:
                    if self.current_packet.subpacket:
                        self.build_id_metadata(
                            self.current_packet,
                            self.tlm_subpacket_id_value_hash,
                            self.tlm_subpacket_id_signature,
                            self.tlm_subpacket_unique_id_mode,
                        )
                    else:
                        self.build_id_metadata(
                            self.current_packet,
                            self.tlm_id_value_hash,
                            self.tlm_id_signature,
                            self.tlm_unique_id_mode,
                        )
                if self.current_packet.ontology_generated:
                    self._remove_latest_data(self.current_packet)

            self.current_packet = None
            self.current_item = None
            self._current_ontology_mapping = None

    def _remove_latest_data(self, packet: Packet) -> None:
        """Remove a generated ontology packet from the packets LATEST can resolve to.

        Its items can share a name with a native item but use a different range.

        Args:
            packet: The ontology packet.
        """
        target_latest_data = self.latest_data[packet.target_name]
        for item in packet.sorted_items:
            if item.name not in target_latest_data:
                continue
            packets = [latest_packet for latest_packet in target_latest_data[item.name] if latest_packet is not packet]
            if packets:
                target_latest_data[item.name] = packets
            else:
                del target_latest_data[item.name]

    def dynamic_add_packet(self, packet, cmd_or_tlm="TELEMETRY", affect_ids=False):
        if cmd_or_tlm == "COMMAND":
            self.commands[packet.target_name][packet.packet_name] = packet

            if affect_ids and not packet.virtual:
                if packet.subpacket:
                    self.build_id_metadata(
                        packet,
                        self.cmd_subpacket_id_value_hash,
                        self.cmd_subpacket_id_signature,
                        self.cmd_subpacket_unique_id_mode,
                    )
                else:
                    self.build_id_metadata(
                        packet,
                        self.cmd_id_value_hash,
                        self.cmd_id_signature,
                        self.cmd_unique_id_mode,
                    )
        else:
            self.telemetry[packet.target_name][packet.packet_name] = packet

            # Update latest_data lookup for telemetry
            for item in packet.sorted_items:
                target_latest_data = self.latest_data[packet.target_name]
                if not target_latest_data.get(item.name, None):
                    target_latest_data[item.name] = []
                latest_data_packets = target_latest_data[item.name]
                if packet not in latest_data_packets:
                    latest_data_packets.append(packet)

            if affect_ids and not packet.virtual:
                if packet.subpacket:
                    self.build_id_metadata(
                        packet,
                        self.tlm_subpacket_id_value_hash,
                        self.tlm_subpacket_id_signature,
                        self.tlm_subpacket_unique_id_mode,
                    )
                else:
                    self.build_id_metadata(
                        packet,
                        self.tlm_id_value_hash,
                        self.tlm_id_signature,
                        self.tlm_unique_id_mode,
                    )

    def build_id_metadata(self, packet, id_value_hash, id_signature_hash, unique_id_mode_hash):
        """Build identification metadata for a packet.

        Args:
            packet: The packet to build metadata for
            id_value_hash: Hash mapping target names to ID value hashes
            id_signature_hash: Hash mapping target names to ID signatures
            unique_id_mode_hash: Hash mapping target names to unique ID mode flags
        """
        target_id_value_hash = id_value_hash.get(packet.target_name)
        if not target_id_value_hash:
            target_id_value_hash = {}
            id_value_hash[packet.target_name] = target_id_value_hash
        self.update_id_value_hash(packet, target_id_value_hash, id_signature_hash, unique_id_mode_hash)

    def update_id_value_hash(self, packet, target_id_value_hash, id_signature_hash, unique_id_mode_hash):
        """Update the ID value hash for a packet and track ID signatures.

        Args:
            packet: The packet to update
            target_id_value_hash: Hash mapping ID values to packets for this target
            id_signature_hash: Hash mapping target names to ID signatures
            unique_id_mode_hash: Hash mapping target names to unique ID mode flags
        """
        if packet.id_items and len(packet.id_items) > 0:
            key = []
            id_signature = ""
            # Accessor class AND args are part of the signature so packets in the
            # same target with different accessors -- or the same accessor class
            # configured with different args -- trigger unique_id_mode. Different
            # accessors (or same accessor, different args) decode the buffer
            # differently, so the shared hash-lookup path is unsafe.
            for item in packet.id_items:
                key.append(item.id_value)
                id_signature += f"__{item.name}__{item.bit_offset}__{item.bit_size}__{item.data_type}__{packet.accessor.__class__.__name__}__{packet.accessor.args!r}"
                # STRUCTURE-derived id_items are decoded by the parent's structure
                # accessor (see Accessor.read_item), so include that accessor's
                # class and args in the signature too.
                if item.parent_item is not None:
                    parent = packet.get_item(item.parent_item)
                    structure = parent.structure
                    if structure is not None:
                        structure_accessor = structure.accessor
                        id_signature += f"__{structure_accessor.__class__.__name__}__{structure_accessor.args!r}"
            target_id_value_hash[repr(key)] = packet
            target_id_signature = id_signature_hash.get(packet.target_name)
            if target_id_signature:
                if id_signature != target_id_signature:
                    unique_id_mode_hash[packet.target_name] = True
            else:
                id_signature_hash[packet.target_name] = id_signature
        else:
            target_id_value_hash["CATCHALL"] = packet

    # This method provides way to quickly test packet configs
    #
    # from openc3.packets.packet_config import PacketConfig
    #
    # config = """
    #   ...
    # """
    #
    # pc = PacketConfig.from_config(config, "MYTARGET")
    # c = pc.commands['CMDADCS']['SET_POINTING_CMD']
    # c.restore_defaults()
    # c.write("MYITEM", 5)
    # print(c.buffer)
    @classmethod
    def from_config(cls, config, process_target_name):
        pc = cls()
        with tempfile.NamedTemporaryFile(mode="w+t", suffix=".txt") as tf:
            tf.write(config)
            tf.seek(0)
            pc.process_file(tf.name, process_target_name)
        return pc

    def reset_processing_variables(self) -> None:
        """Clear the current packet, item, limits group, and limits set being processed."""
        self.current_cmd_or_tlm = None
        self.current_packet = None
        self.current_item = None
        self.current_limits_group = None
        self.current_state_limits_set = None
        self._current_ontology_mapping: OntologyMapping | OntologyCommand | None = None

    def _check_ontology_mapping_keyword(self, parser: ConfigParser, keyword: str) -> None:
        """Check that a keyword can be used where the current packet's mappings are.

        Args:
            parser: Configuration parser.
            keyword: Keyword to check.

        Raises:
            ConfigParser.Error: If it can't.
        """
        if not self._current_ontology_mapping:
            return
        map_keyword = "MAP_CMD" if isinstance(self._current_ontology_mapping, OntologyCommand) else "MAP_TLM"
        if keyword not in self.ONTOLOGY_MAPPING_KEYWORDS[map_keyword]:
            raise parser.error(f"{keyword} can't be used after {map_keyword}")

    @staticmethod
    def _make_ontology_packet_virtual(packet: Packet) -> None:
        """Never use the packet to identify data, but unlike a VIRTUAL packet keep it visible in the tools.

        Args:
            packet: The ontology packet.
        """
        packet.virtual = True
        packet.hidden = False
        packet.disabled = False

    def process_current_packet(self, parser, keyword, params):
        if not self.current_packet:
            raise RuntimeError(f"process_current_packet() called for {keyword} without a current packet")

        match keyword:
            # Select or delete an item in the current packet
            case "SELECT_PARAMETER" | "SELECT_ITEM" | "DELETE_PARAMETER" | "DELETE_ITEM":
                if (self.current_cmd_or_tlm == PacketConfig.COMMAND_STRING) and (keyword.split("_")[1] == "ITEM"):
                    raise parser.error(f"{keyword} only applies to telemetry packets")
                if (self.current_cmd_or_tlm == PacketConfig.TELEMETRY_STRING) and (
                    keyword.split("_")[1] == "PARAMETER"
                ):
                    raise parser.error(f"{keyword} only applies to command packets")

                usage = f"{keyword} <{keyword.split('_')[1]} NAME>"
                self.finish_item()
                parser.verify_num_parameters(1, 1, usage)
                try:
                    if "SELECT" in keyword:
                        self.current_item = self.current_packet.get_item(params[0])
                    else:  # DELETE
                        self.current_packet.delete_item(params[0])
                except Exception as error:  # Rescue the default exception to provide a nicer error message
                    cmd_or_tlm_str = self.current_cmd_or_tlm.lower() if self.current_cmd_or_tlm else "unknown"
                    raise parser.error(
                        f"{params[0]} not found in {cmd_or_tlm_str} packet {self.current_packet.target_name} {self.current_packet.packet_name}",
                        usage,
                    ) from error

            # Start a new telemetry item in the current packet
            case (
                "ITEM"
                | "PARAMETER"
                | "ID_ITEM"
                | "ID_PARAMETER"
                | "ARRAY_ITEM"
                | "ARRAY_PARAMETER"
                | "APPEND_ITEM"
                | "APPEND_PARAMETER"
                | "APPEND_ID_ITEM"
                | "APPEND_ID_PARAMETER"
                | "APPEND_ARRAY_ITEM"
                | "APPEND_ARRAY_PARAMETER"
                | "STRUCTURE"
                | "APPEND_STRUCTURE"
            ):
                self.start_item(parser)

            # Allow this packet to be received with less data than the defined length.
            # Items that are beyond the buffer will return None when read.
            case "ALLOW_SHORT":
                usage = keyword
                parser.verify_num_parameters(0, 0, usage)
                if not self.current_packet:
                    raise parser.error(f"{keyword} requires a current packet")
                self.current_packet.short_buffer_allowed = True

            # Mark the current command as hazardous
            case "HAZARDOUS":
                usage = "HAZARDOUS <HAZARDOUS DESCRIPTION (Optional)>"
                parser.verify_num_parameters(0, 1, usage)
                if not self.current_packet:
                    raise parser.error(f"{keyword} requires a current packet")
                self.current_packet.hazardous = True
                if len(params) == 1:
                    self.current_packet.hazardous_description = params[0]

            # Define a processor class that will be called once case a packet is received
            case "PROCESSOR":
                if not self.current_packet:
                    raise parser.error(f"{keyword} requires a current packet")
                ProcessorParser.parse(parser, self.current_packet, self.current_cmd_or_tlm)

            case "DISABLE_MESSAGES":
                usage = keyword
                parser.verify_num_parameters(0, 0, usage)
                if not self.current_packet:
                    raise parser.error(f"{keyword} requires a current packet")
                self.current_packet.messages_disabled = True

            # Store user defined metadata for the packet or a packet item
            case "META":
                usage = "META <META NAME> <META VALUES (optional)>"
                parser.verify_num_parameters(1, None, usage)
                if len(params) > 1:
                    meta_values = params[1:]
                else:
                    meta_values = []
                for index, value in enumerate(meta_values):
                    if isinstance(value, str):
                        meta_values[index] = value
                if self.current_item:
                    # Item META
                    self.current_item.meta[params[0].upper()] = meta_values
                else:
                    # Packet META
                    if not self.current_packet:
                        raise parser.error(f"{keyword} requires a current packet or item")
                    self.current_packet.meta[params[0].upper()] = meta_values

            case "HIDDEN":
                usage = keyword
                parser.verify_num_parameters(0, 0, usage)
                if self.current_item:
                    self.current_item.hidden = True
                else:
                    self.current_packet.hidden = True

            case "DISABLED":
                usage = keyword
                parser.verify_num_parameters(0, 0, usage)
                if not self.current_packet:
                    raise parser.error(f"{keyword} requires a current packet")
                self.current_packet.hidden = True
                self.current_packet.disabled = True

            case "VIRTUAL":
                usage = keyword
                parser.verify_num_parameters(0, 0, usage)
                if not self.current_packet:
                    raise parser.error(f"{keyword} requires a current packet")
                self.current_packet.hidden = True
                self.current_packet.disabled = True
                self.current_packet.virtual = True

            case "SUBPACKET":
                usage = keyword
                parser.verify_num_parameters(0, 0, usage)
                if not self.current_packet:
                    raise parser.error(f"{keyword} requires a current packet")
                self.current_packet.subpacket = True

            case "RESTRICTED":
                usage = keyword
                parser.verify_num_parameters(0, 0, usage)
                if not self.current_packet:
                    raise parser.error(f"{keyword} requires a current packet")
                self.current_packet.restricted = True

            case "CATCHALL":
                usage = keyword
                parser.verify_num_parameters(0, 0, usage)
                if not self.current_packet:
                    raise parser.error(f"{keyword} requires a current packet")
                self.current_packet.catchall = True

            case "ACCESSOR" | "VALIDATOR" | "SUBPACKETIZER":
                usage = f"{keyword} <File name> <Optional parameters> ..."
                parser.verify_num_parameters(1, None, usage)
                klass = None
                try:
                    klass = get_class_from_module(
                        filename_to_module(params[0]),
                        filename_to_class_name(params[0]),
                    )
                except ModuleNotFoundError:
                    try:
                        # Fall back to the deprecated behavior of passing the ClassName
                        filename = class_name_to_filename(params[0])
                        if keyword == "ACCESSOR":
                            klass = get_class_from_module(f"openc3.accessors.{filename}", params[0])
                        elif keyword == "SUBPACKETIZER":
                            klass = get_class_from_module(f"openc3.subpacketizers.{filename}", params[0])
                        else:
                            raise parser.error(
                                f"ModuleNotFoundError parsing {params[0]}. Usage: {usage}\n{traceback.format_exc()}"
                            )
                    except ModuleNotFoundError as error:
                        raise parser.error(
                            f"ModuleNotFoundError parsing {params[0]}. Usage: {usage}\n{traceback.format_exc()}"
                        ) from error

                if not klass:
                    raise parser.error(f"Failed to load class for {keyword}")

                keyword_attr = keyword.lower()
                if len(params) > 1:
                    setattr(
                        self.current_packet,
                        keyword_attr,
                        klass(self.current_packet, *params[1:]),
                    )
                else:
                    setattr(self.current_packet, keyword_attr, klass(self.current_packet))

            case "TEMPLATE":
                usage = f"{keyword} <Template string>"
                parser.verify_num_parameters(1, 1, usage)
                self.current_packet.template = bytearray(params[0], "ascii")

            case "TEMPLATE_BASE64":
                usage = f"{keyword} <Template base64>"
                parser.verify_num_parameters(1, 1, usage)
                self.current_packet.template = bytearray(base64.b64decode(params[0]))

            case "TEMPLATE_FILE":
                usage = f"{keyword} <Template file path>"
                parser.verify_num_parameters(1, 1, usage)

                try:
                    self.current_packet.template = parser.read_file(params[0])
                except OSError as error:
                    raise parser.error(str(error)) from error

            case "RESPONSE":
                usage = f"{keyword} <Target Name> <Packet Name>"
                parser.verify_num_parameters(2, 2, usage)
                if self.current_cmd_or_tlm == PacketConfig.TELEMETRY_STRING:
                    raise parser.error(f"{keyword} only applies to command packets")
                self.current_packet.response = [params[0].upper(), params[1].upper()]

            case "ERROR_RESPONSE":
                usage = f"{keyword} <Target Name> <Packet Name>"
                parser.verify_num_parameters(2, 2, usage)
                if self.current_cmd_or_tlm == PacketConfig.TELEMETRY_STRING:
                    raise parser.error(f"{keyword} only applies to command packets")
                self.current_packet.error_response = [
                    params[0].upper(),
                    params[1].upper(),
                ]

            case "SCREEN":
                usage = f"{keyword} <Target Name> <Screen Name>"
                parser.verify_num_parameters(2, 2, usage)
                if self.current_cmd_or_tlm == PacketConfig.TELEMETRY_STRING:
                    raise parser.error(f"{keyword} only applies to command packets")
                self.current_packet.screen = [params[0].upper(), params[1].upper()]

            case "RELATED_ITEM":
                usage = f"{keyword} <Target Name> <Packet Name> <Item Name>"
                parser.verify_num_parameters(3, 3, usage)
                if self.current_cmd_or_tlm == PacketConfig.TELEMETRY_STRING:
                    raise parser.error(f"{keyword} only applies to command packets")
                if not self.current_packet.related_items:
                    self.current_packet.related_items = []
                self.current_packet.related_items.append([params[0].upper(), params[1].upper(), params[2].upper()])

            case "IGNORE_OVERLAP":
                usage = f"{keyword}"
                parser.verify_num_parameters(0, 0, usage)
                self.current_packet.ignore_overlap = True

            case "ONTOLOGY":
                usage = "ONTOLOGY <Name> <Version> <Ontology Packet Name> <Instance Name (optional)> <Label (optional)>"
                parser.verify_num_parameters(3, 5, usage)
                self.current_packet.ontology = {
                    "name": params[0].upper(),
                    "version": params[1],
                    "packet": params[2].upper(),
                    "instance": params[3].upper() if len(params) > 3 else None,
                    "label": params[4] if len(params) > 4 else None,
                }

            case "MAP_TLM":
                usage = "MAP_TLM <Native Packet Name>"
                parser.verify_num_parameters(1, 1, usage)
                if not self.current_packet.ontology or self.current_cmd_or_tlm != PacketConfig.TELEMETRY_STRING:
                    raise parser.error("MAP_TLM requires ONTOLOGY", usage)
                self.finish_item()
                self._make_ontology_packet_virtual(self.current_packet)
                previous = self._current_ontology_mapping
                mapping = OntologyMapping(
                    self.current_packet, previous.values if isinstance(previous, OntologyMapping) else None
                )
                self._current_ontology_mapping = mapping
                self.ontology_mappings.setdefault(self.current_packet.target_name, {}).setdefault(
                    params[0].upper(), []
                ).append(mapping)

            case "MAP_ITEM":
                usage = "MAP_ITEM <Item Name> <Native Item Name (optional)>"
                parser.verify_num_parameters(1, 2, usage)
                if not isinstance(self._current_ontology_mapping, OntologyMapping):
                    raise parser.error("MAP_ITEM requires MAP_TLM", usage)
                self.finish_item()
                item = self.current_packet.items.get(params[0].upper())
                if not item:
                    raise parser.error(
                        f"{params[0]} not found in telemetry packet {self.current_packet.target_name} {self.current_packet.packet_name}",
                        usage,
                    )
                source_name = params[1].upper() if len(params) > 1 else None
                self.current_item = self._current_ontology_mapping.add_item(item, source_name)

            case "MAP_CMD":
                usage = "MAP_CMD <Native Command Name>"
                parser.verify_num_parameters(1, 1, usage)
                if not self.current_packet.ontology or self.current_cmd_or_tlm != PacketConfig.COMMAND_STRING:
                    raise parser.error("MAP_CMD requires ONTOLOGY", usage)
                self.finish_item()
                self._make_ontology_packet_virtual(self.current_packet)
                native_name = params[0].upper()
                # Included in the packet's JSON so the API can tell when the native command is disabled
                self.current_packet.ontology["native_command"] = native_name
                command = OntologyCommand(native_name)
                self._current_ontology_mapping = command
                self.ontology_commands.setdefault(self.current_packet.target_name, {})[
                    self.current_packet.packet_name
                ] = command

            case "MAP_PARAM":
                usage = "MAP_PARAM <Parameter Name> <Native Parameter Name>"
                parser.verify_num_parameters(2, 2, usage)
                if not isinstance(self._current_ontology_mapping, OntologyCommand):
                    raise parser.error("MAP_PARAM requires MAP_CMD", usage)
                self.current_item = self._current_ontology_mapping.map_param(params[0].upper(), params[1].upper())

            case "SET_PARAM":
                usage = "SET_PARAM <Native Parameter Name> <Value>"
                parser.verify_num_parameters(2, 2, usage)
                if not isinstance(self._current_ontology_mapping, OntologyCommand):
                    raise parser.error("SET_PARAM requires MAP_CMD", usage)
                native_name = self._current_ontology_mapping.native_name
                native = self.commands[self.current_packet.target_name].get(native_name)
                item = native.items.get(params[0].upper()) if native else None
                if not item:
                    raise parser.error(
                        f"{params[0]} not found in command packet {self.current_packet.target_name} {native_name}",
                        usage,
                    )
                self._current_ontology_mapping.set_param(item.name, OntologyCommand.constant(item, params[1]))
                self.current_item = None

    def process_current_item(self, parser: ConfigParser, keyword: str, params: list[str]) -> None:
        """Process a keyword which modifies the current item.

        A LIMITS keyword on an item with STATE starts the limits set which the
        LIMITS_STATE keywords after it give colors in.

        Args:
            parser: Configuration parser
            keyword: The item modifier keyword, e.g. LIMITS or LIMITS_STATE
            params: The keyword's parameters

        Raises:
            RuntimeError: If there is no current item or packet
            ConfigParser.Error: If the keyword or its parameters are invalid
        """
        if not self.current_item:
            raise RuntimeError(f"process_current_item() called for {keyword} without a current item")
        if not self.current_packet:
            raise RuntimeError(f"process_current_item() called for {keyword} without a current packet")

        match keyword:
            # Add a state to the current telemety item
            case "STATE":
                StateParser.parse(
                    parser,
                    self.current_packet,
                    self.current_cmd_or_tlm,
                    self.current_item,
                    self.warnings,
                )

            # Apply a conversion to the current item after it is read to or
            # written from the packet
            case "READ_CONVERSION" | "WRITE_CONVERSION":
                usage = f"{keyword} <conversion class filename> <custom parameters> ..."
                parser.verify_num_parameters(1, None, usage)
                try:
                    klass = get_class_from_module(
                        filename_to_module(params[0]),
                        filename_to_class_name(params[0]),
                    )
                    conversion = klass(*params[1:])
                    if "READ" in keyword:
                        self.current_item.read_conversion = conversion
                    else:
                        self.current_item.write_conversion = conversion
                except Exception as error:
                    raise parser.error(str(error)) from error

            # Apply a polynomial conversion to the current item
            case "POLY_READ_CONVERSION" | "POLY_WRITE_CONVERSION":
                usage = f"{keyword} <C0> <C1> <C2> ..."
                parser.verify_num_parameters(1, None, usage)
                if "READ" in keyword:
                    self.current_item.read_conversion = PolynomialConversion(*params)
                else:
                    self.current_item.write_conversion = PolynomialConversion(*params)

            # Apply a segmented polynomial conversion to the current item
            # after it is read from the telemetry packet
            case "SEG_POLY_READ_CONVERSION":
                usage = "SEG_POLY_READ_CONVERSION <Lower Bound> <C0> <C1> <C2> ..."
                parser.verify_num_parameters(2, None, usage)
                if (
                    self.current_item.read_conversion is None
                    or self.current_item.read_conversion.__class__ != SegmentedPolynomialConversion
                ):
                    self.current_item.read_conversion = SegmentedPolynomialConversion()
                self.current_item.read_conversion.add_segment(float(params[0]), *params[1:])

            # Apply a segmented polynomial conversion to the current item
            # before it is written to the telemetry packet
            case "SEG_POLY_WRITE_CONVERSION":
                usage = "SEG_POLY_WRITE_CONVERSION <Lower Bound> <C0> <C1> <C2> ..."
                parser.verify_num_parameters(2, None, usage)
                if (
                    self.current_item.write_conversion is None
                    or self.current_item.write_conversion.__class__ != SegmentedPolynomialConversion
                ):
                    self.current_item.write_conversion = SegmentedPolynomialConversion()
                self.current_item.write_conversion.add_segment(float(params[0]), *params[1:])

            # Start the definition of a generic conversion.
            # All config.lines following this config.line are considered part
            # of the conversion until an end of conversion marker is found
            case "GENERIC_READ_CONVERSION_START" | "GENERIC_WRITE_CONVERSION_START":
                # As of COSMOS 7 the converted type and bit size are deprecated
                # but we're still allowing them to be defined as parameters for backward compatibility
                parser.verify_num_parameters(0, 2, keyword)
                self.proc_text = ""
                self.building_generic_conversion = True
                parser.set_preserve_lines(True)
                self.converted_type = None
                self.converted_bit_size = None
                if len(params) == 2:
                    self.converted_type = params[0].upper()
                    if self.converted_type not in self.CONVERTED_DATA_TYPES:
                        raise parser.error(f"Invalid converted_type: {self.converted_type}.")
                    self.converted_bit_size = int(params[1])

            # Define the converted data type, bit size, and optional array size
            # for items with read conversions (especially DERIVED items)
            case "CONVERTED_DATA":
                usage = "CONVERTED_DATA <Converted Bit Size> <Converted Type> <Converted Array Size (optional)>"
                parser.verify_num_parameters(2, 3, usage)
                if self.current_item is None:
                    raise parser.error(f"{keyword} requires a current item")
                if self.current_item.read_conversion is None and self.current_item.write_conversion is None:
                    raise parser.error(f"{keyword} requires a current item with a read conversion")
                converted_bit_size = int(params[0])
                converted_type = params[1].upper()
                if converted_type not in self.CONVERTED_DATA_TYPES:
                    raise parser.error(f"Invalid converted_type: {converted_type}.")
                if self.current_item.read_conversion is not None:
                    self.current_item.read_conversion.converted_type = converted_type
                    self.current_item.read_conversion.converted_bit_size = converted_bit_size
                    if len(params) >= 3:
                        self.current_item.read_conversion.converted_array_size = int(params[2])
                if self.current_item.write_conversion is not None:
                    self.current_item.write_conversion.converted_type = converted_type
                    self.current_item.write_conversion.converted_bit_size = converted_bit_size
                    if len(params) >= 3:
                        self.current_item.write_conversion.converted_array_size = int(params[2])

            # Define a set of limits for the current telemetry item
            case "LIMITS":
                limits_set = LimitsParser.parse(
                    parser,
                    self.current_packet,
                    self.current_cmd_or_tlm,
                    self.current_item,
                    self.warnings,
                )
                self.limits_sets.append(limits_set)
                self.limits_sets = list(set(self.limits_sets))
                # LIMITS_STATE keywords that follow set the state colors in this limits set
                self.current_state_limits_set = limits_set if self.current_item.states is not None else None

            # Set the color of a state in the limits set of the previous LIMITS keyword
            case "LIMITS_STATE":
                LimitsParser.parse_state(
                    parser, self.current_cmd_or_tlm, self.current_item, self.current_state_limits_set
                )

            # Define a response class that will be called case the limits state of the:
            # current item changes.
            case "LIMITS_RESPONSE":
                LimitsResponseParser.parse(parser, self.current_item, self.current_cmd_or_tlm)

            # Define a printf style formatting string for the current telemetry item
            case "FORMAT_STRING":
                FormatStringParser.parse(parser, self.current_item)

            # Define the units of the current telemetry item
            case "UNITS":
                usage = "UNITS <FULL UNITS NAME> <ABBREVIATED UNITS NAME>"
                parser.verify_num_parameters(2, 2, usage)
                self.current_item.units_full = params[0]
                self.current_item.units = params[1]

            # Obfuscate the parameter in logs
            case "OBFUSCATE":
                usage = "OBFUSCATE"
                parser.verify_num_parameters(0, 0, usage)
                self.current_item.obfuscate = True
                self.current_packet.update_obfuscated_items_cache(self.current_item)

            # Update the description for the current telemetry item
            case "DESCRIPTION":
                usage = "DESCRIPTION <DESCRIPTION>"
                parser.verify_num_parameters(1, 1, usage)
                self.current_item.description = params[0]

            # Mark the current command parameter as required.
            # This means it must be given a value and not just use its default.
            case "REQUIRED":
                usage = "REQUIRED"
                parser.verify_num_parameters(0, 0, usage)
                if self.current_cmd_or_tlm == PacketConfig.COMMAND_STRING:
                    self.current_item.required = True
                else:
                    raise parser.error(f"{keyword} only applies to command parameters")

            # Update the minimum value for the current command parameter
            case "MINIMUM_VALUE":
                if self.current_cmd_or_tlm == PacketConfig.TELEMETRY_STRING:
                    raise parser.error(f"{keyword} only applies to command parameters")

                usage = "MINIMUM_VALUE <MINIMUM VALUE>"
                parser.verify_num_parameters(1, 1, usage)
                min = ConfigParser.handle_defined_constants(
                    convert_to_value(params[0]),
                    self.current_item.data_type,
                    self.current_item.bit_size,
                )
                self.current_item.minimum = min

            # Update the maximum value for the current command parameter
            case "MAXIMUM_VALUE":
                if self.current_cmd_or_tlm == PacketConfig.TELEMETRY_STRING:
                    raise parser.error(f"{keyword} only applies to command parameters")

                usage = "MAXIMUM_VALUE <MAXIMUM VALUE>"
                parser.verify_num_parameters(1, 1, usage)
                max = ConfigParser.handle_defined_constants(
                    convert_to_value(params[0]),
                    self.current_item.data_type,
                    self.current_item.bit_size,
                )
                self.current_item.maximum = max

            # Update the default value for the current command parameter
            case "DEFAULT_VALUE":
                usage = "DEFAULT_VALUE <DEFAULT VALUE>"
                parser.verify_num_parameters(1, 1, usage)
                if (self.current_item.data_type == "STRING") or (self.current_item.data_type == "BLOCK"):
                    self.current_item.default = params[0]
                else:
                    self.current_item.default = ConfigParser.handle_defined_constants(
                        convert_to_value(params[0]),
                        self.current_item.data_type,
                        self.current_item.bit_size,
                    )

            # Update the overflow type for the current command parameter
            case "OVERFLOW":
                usage = "OVERFLOW <OVERFLOW VALUE - ERROR, ERROR_ALLOW_HEX, TRUNCATE, or SATURATE>"
                parser.verify_num_parameters(1, 1, usage)
                self.current_item.overflow = params[0].upper()

            case "OVERLAP":
                parser.verify_num_parameters(0, 0, "OVERLAP")
                self.current_item.overlap = True

            case "KEY":
                parser.verify_num_parameters(1, 1, "KEY <key or path into data>")
                self.current_item.key = params[0]

            case "VARIABLE_BIT_SIZE":
                parser.verify_num_parameters(
                    1,
                    3,
                    "VARIABLE_BIT_SIZE <length_item_name> <length_bits_per_count = 8> <length_value_bit_offset = 0>",
                )

                variable_bit_size = {
                    "length_bits_per_count": 8,
                    "length_value_bit_offset": 0,
                }
                variable_bit_size["length_item_name"] = params[0].upper()
                if len(params) > 1:
                    variable_bit_size["length_bits_per_count"] = int(params[1])
                if len(params) > 2:
                    variable_bit_size["length_value_bit_offset"] = int(params[2])
                self.current_item.variable_bit_size = variable_bit_size

    def start_item(self, parser):
        self.finish_item()
        self.current_item = PacketItemParser.parse(
            parser, self, self.current_packet, self.current_cmd_or_tlm, self.warnings
        )

    # Finish updating packet item
    # Adds the <TARGET> LIMITS_GROUP packet for the limits groups the target defines.
    # Call once all of the target's configuration files are processed.
    def build_limits_group_packet(self, target_name):
        target_name = target_name.upper()
        groups = self.limits_groups.get(target_name)
        if not groups:
            return
        self.telemetry.setdefault(target_name, {})[self.LIMITS_GROUP_PACKET] = (
            PacketConfig.generate_limits_group_packet(target_name, groups.keys())
        )

    # Group names become item names and QuestDB column names in <TARGET> LIMITS_GROUP.
    # They follow the naming rules of LIMITS_GROUP parameters (see
    # ConfigParser.verify_parameter_naming) plus the rules of the generated items.
    # Returns why the upper case name can't be a limits group, None if it can.
    @classmethod
    def limits_group_name_error(cls, group_name):
        if group_name.endswith("_"):
            return "cannot end with an underscore ('_')"
        if "__" in group_name:
            return "cannot contain a double underscore ('__')"
        if "[[" in group_name or "]]" in group_name:
            return "cannot contain double brackets ('[[' or ']]')"
        if " " in group_name:
            return "cannot contain a space (' ')"
        if '"' in group_name or "'" in group_name:
            return "cannot contain a quote (' or \")"
        if "{" in group_name or "}" in group_name:
            return "cannot contain a curly bracket ('{' or '}')"
        if len(group_name) > cls.MAX_LIMITS_GROUP_NAME_LENGTH:
            return f"must be {cls.MAX_LIMITS_GROUP_NAME_LENGTH} characters or less"
        match = re.search(cls.LIMITS_GROUP_COLUMN_INVALID_CHARS, group_name)
        if match:
            return f"cannot contain '{match.group(0)}' since the time-series database replaces it with an underscore"
        if group_name.endswith(cls.LIMITS_GROUP_ENABLED_SUFFIX):
            return f"cannot end with {cls.LIMITS_GROUP_ENABLED_SUFFIX}"
        if group_name in Packet.RESERVED_ITEM_NAMES:
            return "is a reserved item name"
        # Packet.packet_time reads an item named PACKET_TIME instead of the received time
        if group_name == "PACKET_TIME":
            return f"would replace the packet time of {cls.LIMITS_GROUP_PACKET}"
        return None

    # Builds the <TARGET> LIMITS_GROUP packet with a <GROUP> and <GROUP>_ENABLED
    # item for each group, sorted by group name. The packet is virtual so it's never
    # used to identify received data (the limits group microservice publishes it)
    # but unlike a VIRTUAL packet it stays visible and enabled in the tools.
    @classmethod
    def generate_limits_group_packet(cls, target_name, group_names):
        packet = Packet(
            target_name,
            cls.LIMITS_GROUP_PACKET,
            "BIG_ENDIAN",
            f"Rolled-up limits state of each limits group defined by {target_name}",
        )
        packet.virtual = True
        packet.hidden = False
        packet.disabled = False
        packet.define_reserved_items()
        for group in sorted(group_names):
            item = packet.append_item(group, 8, "UINT")
            item.states = dict(cls.LIMITS_GROUP_STATES)
            item.description = (
                f"Most severe limits state of the enabled members, or DISABLED when none are, of limits group {group}"
            )
            item = packet.append_item(f"{group}{cls.LIMITS_GROUP_ENABLED_SUFFIX}", 8, "UINT")
            item.states = dict(cls.LIMITS_GROUP_ENABLED_STATES)
            item.description = f"Whether limits are enabled on all (TRUE), none (FALSE) or some (PARTIAL) of the members of limits group {group}"
        return packet

    # Skipping a limits group isn't fatal, but log it since parser warnings aren't shown on install
    def _limits_group_warning(self, parser, message):
        message = f"{message} ({parser.filename}:{parser.line_number})"
        self.warnings.append(message)
        Logger.warn(message)

    def finish_item(self) -> None:
        """Add the current item to the current packet and clear the current item and its limits set.

        Raises:
            RuntimeError: If there is a current item but no current packet
        """
        if self._current_ontology_mapping:
            self.current_item = None
        elif self.current_item:
            if not self.current_packet:
                raise RuntimeError("Cannot finish item without a current packet")
            if not self.descriptions:
                self.current_item.description = None
            self.current_packet.set_item(self.current_item)
            if self.current_cmd_or_tlm == PacketConfig.TELEMETRY_STRING:
                target_latest_data = self.latest_data[self.current_packet.target_name]
                if not target_latest_data.get(self.current_item.name):
                    target_latest_data[self.current_item.name] = []
                latest_data_packets = target_latest_data[self.current_item.name]
                if self.current_packet not in latest_data_packets:
                    latest_data_packets.append(self.current_packet)
            self.current_item = None
        self.current_state_limits_set = None
