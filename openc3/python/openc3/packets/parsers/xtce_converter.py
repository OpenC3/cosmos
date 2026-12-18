# Copyright 2026 OpenC3, Inc.
# All Rights Reserved.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
# See LICENSE.md for more details.

# This file may also be used under the terms of a commercial license
# if purchased from OpenC3, Inc.

import math
import os
import re
from typing import Any

from lxml import etree  # type: ignore[import]

from openc3.conversions.polynomial_conversion import PolynomialConversion
from openc3.conversions.segmented_polynomial_conversion import SegmentedPolynomialConversion
from openc3.conversions.unix_time_conversion import UnixTimeConversion


class _NameAllocator:
    """Hands out XTCE names that stay distinct.

    A COSMOS name XTCE already allows keeps it. A name that had to change, or that is
    taken, gets a numbered suffix.
    """

    def __init__(self, cosmos_names: list[str]) -> None:
        """Reserve the COSMOS names XTCE already allows for themselves.

        Args:
            cosmos_names: The COSMOS names to allocate for.
        """
        self._reserved = {name for name in cosmos_names if XtceConverter.xtce_name(name) == name}
        self._used: set[str] = set()

    def allocate(self, cosmos_name: str | None, base: str | None = None) -> str:
        """Allocate an XTCE name.

        Args:
            cosmos_name: The COSMOS name the XTCE name is for.
            base: The name to use if it is free. Defaults to the XTCE form of cosmos_name.

        Returns:
            An XTCE name no earlier call returned.
        """
        if base is None:
            base = XtceConverter.xtce_name(cosmos_name or "")
        name = base
        index = 1
        while name in self._used or (name != cosmos_name and name in self._reserved):
            index += 1
            name = f"{base}_{index}"
        self._used.add(name)
        return name


class XtceConverter:
    """Converts OpenC3 packet definitions to XTCE (XML Telemetric and Command Exchange) format"""

    # XML namespaces are opaque identifiers matched by exact string comparison, not URLs
    # that get fetched, so these must stay http to match the namespaces OMG and W3C
    # defined. The schema location below is the only URL actually dereferenced and it
    # uses https.
    # XTCE 1.3, matching the Ruby converter so both implementations emit the same version
    XTCE_NAMESPACE = "http://www.omg.org/spec/XTCE/20250214"  # NOSONAR
    XSI_NAMESPACE = "http://www.w3.org/2001/XMLSchema-instance"  # NOSONAR
    SCHEMA_LOCATION = (
        "http://www.omg.org/spec/XTCE/20250214 https://www.omg.org/spec/XTCE/20250214/SpaceSystem.xsd"  # NOSONAR
    )

    # IntegerRangeType declares minInclusive / maxInclusive as xs:long, so an integer
    # range outside these bounds (a full 64 bit UINT, for example) cannot be expressed.
    # FloatRangeType uses xs:double and needs no such clamp.
    XS_LONG_MIN = -9223372036854775808
    XS_LONG_MAX = 9223372036854775807

    # Characters COSMOS allows in a name that XTCE's NameType forbids, and what the
    # exporter writes in their place. The original name goes in an Alias in the COSMOS
    # namespace, which the COSMOS importer restores.
    INVALID_NAME_CHARS = "[]./: \t"
    REPLACEMENT_CHAR = "_"
    ALIAS_NAMESPACE = "COSMOS"
    _NAME_TRANSLATION = str.maketrans(dict.fromkeys(INVALID_NAME_CHARS, REPLACEMENT_CHAR))

    # The size given to a string whose length isn't known, matching the Ruby converter
    DYNAMIC_STRING_LEN = 2048

    # The .xtce files written by exports in this process, in the order they were written
    written_files: list[str] = []

    # Data types only accessors like JSON and CBOR read. They have no binary encoding,
    # so XTCE can't describe them and the export leaves them out.
    NON_BINARY_DATA_TYPES = ("BOOL", "OBJECT", "ARRAY", "ANY")
    # The COSMOS state value for any value no other state has
    ANY_STATE = "ANY"

    # AncillaryData with this name holds a COSMOS keyword line that XTCE has no element
    # for. The COSMOS XTCE importer applies it.
    COSMOS_ANCILLARY_DATA_NAME = "COSMOS"

    # XTCE alarm levels for the COSMOS state colors
    STATE_COLOR_ALARM_LEVELS = {"GREEN": "normal", "YELLOW": "warning", "RED": "critical"}

    NUMBER_FORMAT_BASES = {"d": "Decimal", "i": "Decimal", "u": "Decimal", "x": "Hexadecimal", "o": "Octal"}
    NUMBER_FORMAT_NOTATIONS = {"f": "normal", "e": "scientific"}
    FORMAT_STRING_REGEX = re.compile(r"\A([^%]*)%(0)?(\d+)?(?:\.(\d+))?([a-zA-Z])([^%]*)\Z")

    @classmethod
    def xtce_name(cls, name: str) -> str:
        """The name XTCE allows for a COSMOS name.

        Args:
            name: A COSMOS packet or item name.

        Returns:
            The name with each character XTCE forbids replaced by an underscore.
        """
        return name.translate(cls._NAME_TRANSLATION)

    def _to_xtce_alias(self, name: str, parent: etree._Element, written_name: str | None = None) -> None:
        """Record a COSMOS name the element is written without in an Alias in the COSMOS namespace.

        The AliasSet comes before everything else the element holds.

        Args:
            name: The COSMOS name.
            parent: The element the name belongs to.
            written_name: The XTCE name the element is written with. Defaults to the
                XTCE form of name.
        """
        if (written_name if written_name is not None else self.xtce_name(name)) == name:
            return
        alias_set = etree.SubElement(parent, f"{{{self.XTCE_NAMESPACE}}}AliasSet")
        etree.SubElement(
            alias_set, f"{{{self.XTCE_NAMESPACE}}}Alias", attrib={"nameSpace": self.ALIAS_NAMESPACE, "alias": name}
        )

    @classmethod
    def format_string_to_number_format(cls, format_string: str, float_type: bool) -> dict[str, str] | None:
        """The XTCE NumberFormat attributes for a COSMOS format string.

        Args:
            format_string: printf style format string, e.g. '%0.2f V'.
            float_type: Whether the XTCE type is a float (True) or an integer (False).

        Returns:
            The NumberFormat attributes, or None if NumberFormat can't describe the
            format string.
        """
        match = cls.FORMAT_STRING_REGEX.match(str(format_string))
        if not match:
            return None

        prefix, zero, width, precision, conversion, suffix = match.groups()
        attrs: dict[str, str] = {}
        if float_type:
            notation = cls.NUMBER_FORMAT_NOTATIONS.get(conversion)
            if not notation:
                return None
            if notation != "normal":
                attrs["notation"] = notation
            # printf shows six fraction digits when no precision is given
            fraction_digits = precision or "6"
            attrs["minimumFractionDigits"] = fraction_digits
            attrs["maximumFractionDigits"] = fraction_digits
            if zero and width:
                # A scientific width also counts the exponent, which has no NumberFormat
                # attribute
                if notation != "normal":
                    return None
                # The decimal point takes a position only when there are fraction digits
                integer_digits = int(width) - (int(fraction_digits) + 1 if int(fraction_digits) > 0 else 0)
                if integer_digits > 1:
                    attrs["minimumIntegerDigits"] = str(integer_digits)
        else:
            base = cls.NUMBER_FORMAT_BASES.get(conversion)
            if not base or precision is not None:
                return None
            # Space padding has no NumberFormat attribute
            if width and not zero:
                return None
            if base != "Decimal":
                attrs["numberBase"] = base
            if width:
                attrs["minimumIntegerDigits"] = width
        if width and not zero:
            return None

        if prefix:
            attrs["positivePrefix"] = prefix
            attrs["negativePrefix"] = f"{prefix}-"
        if suffix:
            attrs["positiveSuffix"] = suffix
            attrs["negativeSuffix"] = suffix
        return attrs

    @classmethod
    def number_format_to_format_string(cls, number_format: dict[str, str], float_type: bool) -> str | None:
        """The COSMOS format string for an XTCE NumberFormat.

        Args:
            number_format: The NumberFormat attributes by name.
            float_type: Whether the XTCE type is a float (True) or an integer (False).

        Returns:
            The printf style format string, or None if there isn't one.
        """
        prefix = number_format.get("positivePrefix", "")
        suffix = number_format.get("positiveSuffix", "")
        # A format string has one prefix and suffix, for both signs
        if number_format.get("negativePrefix", "-") != f"{prefix}-":
            return None
        if number_format.get("negativeSuffix", "") != suffix:
            return None
        if "%" in prefix or "%" in suffix:
            return None
        # A line break would split the FORMAT_STRING line of a definition file
        if any(char in prefix or char in suffix for char in "\r\n"):
            return None
        # xs:boolean is true or 1
        if str(number_format.get("showThousandsGrouping", "")).strip() in ("true", "1"):
            return None
        if number_format.get("maximumIntegerDigits"):
            return None

        integer_digits = int(number_format.get("minimumIntegerDigits", 1))
        if float_type:
            if number_format.get("numberBase", "Decimal") != "Decimal":
                return None
            notation = number_format.get("notation", "normal")
            conversion = next((k for k, v in cls.NUMBER_FORMAT_NOTATIONS.items() if v == notation), None)
            if not conversion:
                return None
            # A printf precision shows exactly that many fraction digits, so it can only
            # stand for a NumberFormat whose minimum (default 0) and maximum (default no
            # limit) match
            precision = number_format.get("maximumFractionDigits")
            if precision is None or int(precision) != int(number_format.get("minimumFractionDigits", 0)):
                return None
            spec = "%"
            if integer_digits > 1:
                spec += f"0{integer_digits + (int(precision) + 1 if precision and int(precision) > 0 else 0)}"
            if precision:
                spec += f".{precision}"
            spec += conversion
        else:
            base = number_format.get("numberBase", "Decimal")
            conversion = next((k for k, v in cls.NUMBER_FORMAT_BASES.items() if v == base), None)
            if not conversion:
                return None
            spec = f"%0{integer_digits}{conversion}" if integer_digits > 1 else f"%{conversion}"
        return f"{prefix}{spec}{suffix}"

    @classmethod
    def convert(
        cls, commands: dict[str, dict[str, Any]], telemetry: dict[str, dict[str, Any]], output_dir: str
    ) -> "XtceConverter":
        """Output packet definitions in XTCE format.

        Args:
            commands: Command packets by target name, then packet name.
            telemetry: Telemetry packets by target name, then packet name.
            output_dir: Directory to write the XTCE files to.

        Returns:
            The converter, which has written one XTCE file per target.

        Raises:
            RuntimeError: A packet is identified by an item with no binary encoding,
                which XTCE can't compare. The export stops rather than leaving the
                packet out.
        """
        return cls(commands, telemetry, output_dir)

    def __init__(
        self, commands: dict[str, dict[str, Any]], telemetry: dict[str, dict[str, Any]], output_dir: str
    ) -> None:
        """Write an XTCE file for each target.

        Args:
            commands: Command packets by target name, then packet name.
            telemetry: Telemetry packets by target name, then packet name.
            output_dir: Directory to write the XTCE files to.

        Raises:
            RuntimeError: A packet is identified by an item with no binary encoding,
                which XTCE can't compare. The export stops rather than leaving the
                packet out, and the target's previous XTCE file is kept.
        """
        os.makedirs(output_dir, exist_ok=True)

        # Build target list
        targets = set()
        for target_name in telemetry:
            targets.add(target_name)
        for target_name in commands:
            targets.add(target_name)

        for target_name in targets:
            if target_name == "UNKNOWN":
                continue

            # Reverse order of packets for the target so things are in expected order for XTCE
            self._reverse_packet_order(target_name, commands)
            self._reverse_packet_order(target_name, telemetry)

            # Create output directory structure
            target_dir = os.path.join(output_dir, target_name, "cmd_tlm")
            os.makedirs(target_dir, exist_ok=True)
            filename = os.path.join(target_dir, f"{target_name.lower()}.xtce")

            # Create the XTCE file for this target
            self._create_xtce_file(filename, target_name, commands, telemetry)
            XtceConverter.written_files.append(filename)

    def _reverse_packet_order(self, target_name, cmd_or_tlm_hash):
        """Reverse the order of packets in the hash

        Args:
            target_name (str): Name of the target
            cmd_or_tlm_hash (dict): Hash of packets to reverse
        """
        if target_name not in cmd_or_tlm_hash:
            return

        packets = []
        names_to_remove = []

        for packet_name, packet in cmd_or_tlm_hash[target_name].items():
            packets.append(packet)
            names_to_remove.append(packet_name)

        # Remove all packets
        for name in names_to_remove:
            del cmd_or_tlm_hash[target_name][name]

        # Add them back in reverse order
        for packet in reversed(packets):
            cmd_or_tlm_hash[target_name][packet.packet_name] = packet

    def _create_xtce_file(
        self, filename: str, target_name: str, commands: dict[str, dict[str, Any]], telemetry: dict[str, dict[str, Any]]
    ) -> None:
        """Create an XTCE XML file for a target.

        Args:
            filename: Path to the output file.
            target_name: Name of the target.
            commands: Command packets by target name, then packet name.
            telemetry: Telemetry packets by target name, then packet name.

        Raises:
            RuntimeError: A packet is identified by an item with no binary encoding,
                which XTCE can't compare. The export stops before the previous file
                is removed.
        """
        # The packet each item is in, for finding a variable sized item's length item
        self._item_packets: dict[int, Any] = {}
        for packets in (commands.get(target_name, {}), telemetry.get(target_name, {})):
            for packet in packets.values():
                for item in packet.sorted_items:
                    self._item_packets[id(item)] = packet
        self._command_items: set[int] = {
            id(item) for packet in commands.get(target_name, {}).values() for item in packet.sorted_items
        }
        self._assign_names(telemetry.get(target_name, {}), commands.get(target_name, {}))

        # Names are assigned, which checks the ID items, so the export can go ahead
        if os.path.exists(filename):
            os.remove(filename)

        # Create root element with namespaces
        nsmap = {
            "xtce": self.XTCE_NAMESPACE,
            "xsi": self.XSI_NAMESPACE,
        }
        root = etree.Element(
            f"{{{self.XTCE_NAMESPACE}}}SpaceSystem",
            nsmap=nsmap,
            attrib={
                "name": target_name,
                f"{{{self.XSI_NAMESPACE}}}schemaLocation": self.SCHEMA_LOCATION,
            },
        )

        # Create telemetry metadata
        self._create_telemetry(root, telemetry, target_name)

        # Create command metadata
        self._create_commands(root, commands, target_name)

        # Write to file
        tree = etree.ElementTree(root)
        tree.write(filename, encoding="UTF-8", xml_declaration=True, pretty_print=True)

    def _assign_names(self, telemetry_packets: dict[str, Any], command_packets: dict[str, Any]) -> None:
        """Give every item the XTCE name it is written with.

        Characters XTCE forbids are replaced, and distinct items that would get the same
        name get numbered names, so no two definitions share one. A name that differs
        from the item's gets a COSMOS alias, which the importer restores.

        Telemetry items with the same name share a Parameter only when they are written
        the same way. A variable sized DATA sized by LEN_A in one packet and by LEN_B in
        another needs two. Arguments are named within their command, and each gets its
        own type, named for the command.

        Args:
            telemetry_packets: The target's telemetry packets by name.
            command_packets: The target's command packets by name.

        Raises:
            RuntimeError: A packet is identified by an item with no binary encoding,
                which XTCE can't compare. It propagates and stops the export rather
                than skipping the packet.
        """
        for packet in [*telemetry_packets.values(), *command_packets.values()]:
            for item in packet.id_items or []:
                if item.data_type in self.NON_BINARY_DATA_TYPES:
                    raise RuntimeError(
                        f"{packet.target_name} {packet.packet_name}: XTCE can't identify the packet by "
                        f"{item.data_type} item {item.name}, which has no binary encoding"
                    )
        self._container_names, self._container_base_names = self._allocate_packet_names(telemetry_packets)
        self._command_names, self._command_base_names = self._allocate_packet_names(command_packets)
        self._param_names = self._get_unique(telemetry_packets)

        self._arg_names: dict[int, str] = {}
        self._arg_type_names: dict[int, str] = {}
        type_names = _NameAllocator([])
        for packet_name, packet in command_packets.items():
            command_name = self._command_names[packet_name]
            arguments = [item for item in packet.sorted_items if self._binary_item(item)]
            argument_names = _NameAllocator([item.name for item in arguments])
            for item in arguments:
                self._arg_names[id(item)] = argument_names.allocate(item.name)
                self._arg_type_names[id(item)] = type_names.allocate(
                    None, f"{command_name}_{self._arg_names[id(item)]}"
                )

    def _allocate_packet_names(self, packets: dict[str, Any]) -> tuple[dict[str, str], dict[str, str]]:
        """Allocate XTCE names for packets, and for the abstract bases of those with ID items.

        The names are unique among the SequenceContainers or MetaCommands they are
        written with.

        Args:
            packets: The target's telemetry or command packets by name.

        Returns:
            The XTCE name of each packet, and of each packet's base, by packet name.
        """
        allocator = _NameAllocator(list(packets.keys()))
        names = {packet_name: allocator.allocate(packet_name) for packet_name in packets}
        bases = {}
        for packet_name, packet in packets.items():
            if packet.id_items:
                bases[packet_name] = allocator.allocate(None, f"{names[packet_name]}_Base")
        return names, bases

    def _binary_item(self, item: Any) -> bool:
        """Whether an item is written to XTCE: it isn't DERIVED and has a binary encoding.

        Args:
            item: Packet item.

        Returns:
            True if the item gets an XTCE declaration.
        """
        return item.data_type != "DERIVED" and item.data_type not in self.NON_BINARY_DATA_TYPES

    def _create_telemetry(self, root: etree._Element, telemetry: dict[str, dict[str, Any]], target_name: str) -> None:
        """Create telemetry metadata in XTCE format.

        Args:
            root: The SpaceSystem element.
            telemetry: Telemetry packets by target name, then packet name.
            target_name: Name of the target.
        """
        # Nothing to emit for targets without telemetry (e.g. command-only targets).
        # An empty ParameterTypeSet/ParameterSet is invalid per the XTCE schema.
        if target_name not in telemetry:
            return

        unique_items = self._parameters

        tlm_meta = etree.SubElement(root, f"{{{self.XTCE_NAMESPACE}}}TelemetryMetaData")

        # ParameterTypeSet / ParameterSet (only when non-empty; the schema requires children)
        if unique_items:
            param_type_set = etree.SubElement(tlm_meta, f"{{{self.XTCE_NAMESPACE}}}ParameterTypeSet")
            for name, item in unique_items.items():
                self._to_xtce_type(item, "Parameter", param_type_set, name)

            param_set = etree.SubElement(tlm_meta, f"{{{self.XTCE_NAMESPACE}}}ParameterSet")
            for name, item in unique_items.items():
                self._to_xtce_item(item, "Parameter", param_set, name)

        # ContainerSet
        container_set = etree.SubElement(tlm_meta, f"{{{self.XTCE_NAMESPACE}}}ContainerSet")
        for packet_name, packet in telemetry[target_name].items():
            container_name = self._container_names[packet_name]
            attrs = {"name": container_name}
            if packet.description:
                attrs["shortDescription"] = packet.description

            # A RestrictionCriteria only exists on a BaseContainer, so a packet with ID
            # items needs an abstract container to inherit from and restrict. Without ID
            # items there is nothing to restrict, so emit a single container holding the
            # entries directly rather than an inheritance pair that says nothing.
            if packet.id_items and len(packet.id_items) > 0:
                base_attrs = {"name": self._container_base_names[packet_name], "abstract": "true"}
                base_container = etree.SubElement(
                    container_set,
                    f"{{{self.XTCE_NAMESPACE}}}SequenceContainer",
                    attrib=base_attrs,
                )
                self._process_entry_list(base_container, packet, "TELEMETRY")

                container = etree.SubElement(
                    container_set,
                    f"{{{self.XTCE_NAMESPACE}}}SequenceContainer",
                    attrib=attrs,
                )
                self._to_xtce_container_header(packet_name, container_name, packet, container)
                etree.SubElement(container, f"{{{self.XTCE_NAMESPACE}}}EntryList")
                base_container_elem = etree.SubElement(
                    container,
                    f"{{{self.XTCE_NAMESPACE}}}BaseContainer",
                    attrib={"containerRef": self._container_base_names[packet_name]},
                )
                restriction = etree.SubElement(
                    base_container_elem,
                    f"{{{self.XTCE_NAMESPACE}}}RestrictionCriteria",
                )
                comparison_list = etree.SubElement(restriction, f"{{{self.XTCE_NAMESPACE}}}ComparisonList")
                for item in packet.id_items:
                    comparison_attrs = {"parameterRef": self._param_names[id(item)], "value": str(item.id_value)}
                    # The value is the raw ID value. useCalibratedValue defaults to true, which
                    # makes the value a state name for an enumerated parameter, and a
                    # calibrated value for one with a calibrator.
                    if item.states or item.read_conversion or item.write_conversion:
                        comparison_attrs["useCalibratedValue"] = "false"
                    etree.SubElement(
                        comparison_list,
                        f"{{{self.XTCE_NAMESPACE}}}Comparison",
                        attrib=comparison_attrs,
                    )
            else:
                container = etree.SubElement(
                    container_set,
                    f"{{{self.XTCE_NAMESPACE}}}SequenceContainer",
                    attrib=attrs,
                )
                self._to_xtce_container_header(packet_name, container_name, packet, container)
                self._process_entry_list(container, packet, "TELEMETRY")

    def _to_xtce_container_header(
        self, packet_name: str, container_name: str, packet: Any, container: etree._Element
    ) -> None:
        """Add what comes before a telemetry container's entries: its alias and ALLOW_SHORT.

        Args:
            packet_name: The COSMOS packet name.
            container_name: The XTCE name the container is written with.
            packet: The telemetry packet.
            container: The SequenceContainer element.
        """
        self._to_xtce_alias(packet_name, container, container_name)
        if packet.short_buffer_allowed:
            data_set = etree.SubElement(container, f"{{{self.XTCE_NAMESPACE}}}AncillaryDataSet")
            etree.SubElement(
                data_set, f"{{{self.XTCE_NAMESPACE}}}AncillaryData", attrib={"name": "ALLOW_SHORT"}
            ).text = "true"

    def _create_commands(self, root: etree._Element, commands: dict[str, dict[str, Any]], target_name: str) -> None:
        """Create command metadata in XTCE format.

        Args:
            root: The SpaceSystem element.
            commands: Command packets by target name, then packet name.
            target_name: Name of the target.
        """
        if target_name not in commands:
            return

        cmd_meta = etree.SubElement(root, f"{{{self.XTCE_NAMESPACE}}}CommandMetaData")

        # ArgumentTypeSet. Each command gets its own argument types, named for the
        # command like the Ruby converter does, since arguments with the same name in
        # different commands needn't be alike. The schema requires at least one type.
        arguments = [item for packet in commands[target_name].values() for item in packet.sorted_items]
        arguments = [item for item in arguments if id(item) in self._arg_names]
        if arguments:
            arg_type_set = etree.SubElement(cmd_meta, f"{{{self.XTCE_NAMESPACE}}}ArgumentTypeSet")
            for arg in arguments:
                self._to_xtce_type(arg, "Argument", arg_type_set, self._arg_type_names[id(arg)])

        # MetaCommandSet
        meta_cmd_set = etree.SubElement(cmd_meta, f"{{{self.XTCE_NAMESPACE}}}MetaCommandSet")
        for packet_name, packet in commands[target_name].items():
            command_name = self._command_names[packet_name]
            has_id_items = bool(packet.id_items)

            # The ID values are ArgumentAssignments on a BaseMetaCommand, so a packet
            # with ID items needs an abstract MetaCommand to hold the arguments and
            # entries and inherit from. A packet without them gets neither, matching
            # the Ruby converter rather than emitting an unused abstract command.
            if has_id_items:
                arg_and_container_parent = etree.SubElement(
                    meta_cmd_set,
                    f"{{{self.XTCE_NAMESPACE}}}MetaCommand",
                    attrib={"name": self._command_base_names[packet_name], "abstract": "true"},
                )
            else:
                attrs = {"name": command_name}
                if packet.description:
                    attrs["shortDescription"] = packet.description
                arg_and_container_parent = etree.SubElement(
                    meta_cmd_set, f"{{{self.XTCE_NAMESPACE}}}MetaCommand", attrib=attrs
                )
                self._to_xtce_alias(packet_name, arg_and_container_parent, command_name)

            # ArgumentList. An empty one is not valid, so a packet of nothing but
            # DERIVED items gets none.
            arg_items = [item for item in packet.sorted_items if id(item) in self._arg_names]
            if arg_items:
                arg_list = etree.SubElement(arg_and_container_parent, f"{{{self.XTCE_NAMESPACE}}}ArgumentList")
                for item in arg_items:
                    self._to_xtce_item(
                        item, "Argument", arg_list, self._arg_names[id(item)], self._arg_type_names[id(item)]
                    )

            # CommandContainer
            cmd_container = etree.SubElement(
                arg_and_container_parent,
                f"{{{self.XTCE_NAMESPACE}}}CommandContainer",
                attrib={"name": f"{self.xtce_name(target_name)}_{command_name}_CommandContainer"},
            )
            self._process_entry_list(cmd_container, packet, "COMMAND")

            if not has_id_items:
                self._to_xtce_significance(packet, arg_and_container_parent)
                continue

            # Actual MetaCommand
            attrs = {"name": command_name}
            if packet.description:
                attrs["shortDescription"] = packet.description
            meta_cmd = etree.SubElement(meta_cmd_set, f"{{{self.XTCE_NAMESPACE}}}MetaCommand", attrib=attrs)
            self._to_xtce_alias(packet_name, meta_cmd, command_name)
            base_meta_cmd = etree.SubElement(
                meta_cmd,
                f"{{{self.XTCE_NAMESPACE}}}BaseMetaCommand",
                attrib={"metaCommandRef": self._command_base_names[packet_name]},
            )
            arg_assign_list = etree.SubElement(base_meta_cmd, f"{{{self.XTCE_NAMESPACE}}}ArgumentAssignmentList")
            for item in packet.id_items:
                etree.SubElement(
                    arg_assign_list,
                    f"{{{self.XTCE_NAMESPACE}}}ArgumentAssignment",
                    attrib={
                        "argumentName": self._arg_names[id(item)],
                        "argumentValue": str(item.id_value),
                    },
                )
            self._to_xtce_significance(packet, meta_cmd)

    def _to_xtce_significance(self, packet: Any, meta_command: etree._Element) -> None:
        """Add a command's COSMOS HAZARDOUS or RESTRICTED flag as its DefaultSignificance.

        HAZARDOUS commands are XTCE critical. RESTRICTED commands, which need approval
        when critical commanding is on, are vital.

        Args:
            packet: The command packet.
            meta_command: The MetaCommand element, whose last child it becomes.
        """
        if packet.hazardous:
            attrs = {"consequenceLevel": "critical"}
            if packet.hazardous_description:
                attrs["reasonForWarning"] = packet.hazardous_description
        elif packet.restricted:
            attrs = {"consequenceLevel": "vital"}
        else:
            return
        etree.SubElement(meta_command, f"{{{self.XTCE_NAMESPACE}}}DefaultSignificance", attrib=attrs)

    def _get_unique(self, packets: dict[str, Any]) -> dict[int, str]:
        """Give each telemetry item the name of the Parameter it is written as.

        Items with the same name share a Parameter when their types are written the
        same way. Otherwise, and for distinct names that become the same XTCE name, each
        gets its own Parameter with a numbered name. The Parameters to write, by name,
        are left in self._parameters.

        Args:
            packets: The target's telemetry packets by name.

        Returns:
            The XTCE Parameter name of every item, keyed by the item's id().
        """
        items = [item for packet in packets.values() for item in packet.sorted_items if self._binary_item(item)]
        allocator = _NameAllocator([item.name for item in items])
        self._param_names: dict[int, str] = {}
        self._parameters: dict[str, Any] = {}
        self._signatures: dict[int, bytes] = {}
        definitions: dict[str, list[Any]] = {}
        for item in items:
            choices = definitions.setdefault(item.name, [])
            match = next((choice for choice in choices if self._same_definition(choice, item)), None)
            if match is not None:
                self._param_names[id(item)] = self._param_names[id(match)]
            else:
                name = allocator.allocate(item.name)
                self._param_names[id(item)] = name
                self._parameters[name] = item
                choices.append(item)
        return self._param_names

    def _same_definition(self, item: Any, other: Any) -> bool:
        """Whether two telemetry items with the same name can share one Parameter.

        Args:
            item: A telemetry item with a Parameter.
            other: A telemetry item with the same name.

        Returns:
            True if their types are written the same way.
        """
        if self._type_signature(item) != self._type_signature(other):
            return False
        # A length item after the item has no Parameter name yet, so the signatures can
        # name lengths that end up with different Parameters. The types are the same
        # only when the lengths share a Parameter.
        length = self._length_item(item)
        other_length = self._length_item(other)
        if length is None and other_length is None:
            return True
        return (
            length is not None
            and other_length is not None
            and length.name == other_length.name
            and self._same_definition(length, other_length)
        )

    def _length_item(self, item: Any) -> Any:
        """The item a variable sized item's size comes from, in its packet.

        Args:
            item: Packet item.

        Returns:
            The length item, or None if the item isn't variable sized or its packet
            doesn't have it.
        """
        if not item.variable_bit_size:
            return None
        packet = self._item_packets.get(id(item))
        return packet.items.get(item.variable_bit_size["length_item_name"]) if packet else None

    def _type_signature(self, item: Any) -> bytes:
        """The XML of an item's parameter type, under a placeholder name.

        Args:
            item: A telemetry item.

        Returns:
            The serialized type.
        """
        signature = self._signatures.get(id(item))
        if signature is None:
            holder = etree.Element(f"{{{self.XTCE_NAMESPACE}}}ParameterTypeSet")
            self._to_xtce_type(item, "Parameter", holder, "DEFINITION")
            signature = etree.tostring(holder)
            self._signatures[id(item)] = signature
        return signature

    def _entry_reference(self, item: Any) -> tuple[str, str]:
        """What declares an item and the name it is declared with.

        Args:
            item: Packet item.

        Returns:
            "Parameter" or "Argument", and the XTCE name.
        """
        if id(item) in self._command_items:
            return "Argument", self._arg_names.get(id(item), self.xtce_name(item.name))
        return "Parameter", self._param_names.get(id(item), self.xtce_name(item.name))

    def _process_entry_list(self, parent: etree._Element, packet: Any, cmd_vs_tlm: str) -> None:
        """Add a packet's EntryList.

        Args:
            parent: The SequenceContainer or CommandContainer element.
            packet: The packet.
            cmd_vs_tlm: "COMMAND" or "TELEMETRY".
        """
        type_name = "Argument" if cmd_vs_tlm == "COMMAND" else "Parameter"
        entry_list = etree.SubElement(parent, f"{{{self.XTCE_NAMESPACE}}}EntryList")

        # packed is a method on Packet, not a property, so it must be called.
        # Unpacked packets need an explicit LocationInContainerInBits per entry.
        packed = packet.packed()
        # The entry before this one, while COSMOS moves this one by a variable size
        previous = None
        for item in packet.sorted_items:
            if item.data_type == "DERIVED":
                continue
            if item.data_type in self.NON_BINARY_DATA_TYPES:
                entry_list.append(
                    etree.Comment(
                        self._xml_comment_text(
                            f" COSMOS {item.data_type} item {item.name} has no binary encoding and is not exported "
                        )
                    )
                )
                continue

            reference = self._entry_reference(item)[1]
            # A whole fixed command array can use the dimensions on its argument type.
            fixed_command_array = (
                type_name == "Argument"
                and item.array_size is not None
                and item.array_size > 0
                and item.bit_size > 0
                and not item.variable_bit_size
            )
            if item.array_size is not None and not fixed_command_array:
                # XTCE 1.2 gives Array{Argument,Parameter}RefEntry a dedicated
                # argumentRef / parameterRef attribute, so derive it from the type.
                array_ref = etree.SubElement(
                    entry_list,
                    f"{{{self.XTCE_NAMESPACE}}}Array{type_name}RefEntry",
                    attrib={f"{type_name.lower()}Ref": reference},
                )
                if not packed:
                    self._set_location(array_ref, item, previous)

                self._to_xtce_dimension_list(item, type_name, array_ref)
            else:
                # Regular item
                ref_attrs = {f"{type_name.lower()}Ref": reference}
                if packed:
                    etree.SubElement(
                        entry_list,
                        f"{{{self.XTCE_NAMESPACE}}}{type_name}RefEntry",
                        attrib=ref_attrs,
                    )
                else:
                    ref_entry = etree.SubElement(
                        entry_list,
                        f"{{{self.XTCE_NAMESPACE}}}{type_name}RefEntry",
                        attrib=ref_attrs,
                    )
                    self._set_location(ref_entry, item, previous)
            if previous is not None or self._moved_by_size(item):
                previous = item

    @staticmethod
    def _moved_by_size(item: Any) -> bool:
        """Whether COSMOS moves the entries after an item by the item's size.

        Args:
            item: Packet item.

        Returns:
            True for a variable sized item that isn't placed from the end of the packet.
        """
        return bool(item.variable_bit_size) and item.original_bit_offset >= 0 and item.parent_item is None

    def _set_location(self, parent: etree._Element, item: Any, previous: Any) -> None:
        """Add where an entry is.

        After a variable sized entry COSMOS moves an entry by that entry's size, so it
        is placed from the end of the entry before it, which XTCE moves the same way.

        Args:
            parent: The entry element.
            item: Packet item.
            previous: The entry before it, once an entry before it is variable sized.
        """
        if previous is None or item.original_bit_offset < 0:
            self._set_fixed_value(parent, item)
            return
        previous_size = (
            previous.original_array_size if previous.original_array_size is not None else previous.original_bit_size
        )
        location = etree.SubElement(
            parent,
            f"{{{self.XTCE_NAMESPACE}}}LocationInContainerInBits",
            attrib={"referenceLocation": "previousEntry"},
        )
        etree.SubElement(location, f"{{{self.XTCE_NAMESPACE}}}FixedValue").text = str(
            item.original_bit_offset - (previous.original_bit_offset + previous_size)
        )

    def _set_fixed_value(self, parent, item):
        """Set fixed value location for an item

        Args:
            parent: Parent XML element
            item: Packet item
        """
        if item.bit_offset >= 0:
            location = etree.SubElement(
                parent,
                f"{{{self.XTCE_NAMESPACE}}}LocationInContainerInBits",
                attrib={"referenceLocation": "containerStart"},
            )
            etree.SubElement(location, f"{{{self.XTCE_NAMESPACE}}}FixedValue").text = str(item.bit_offset)
        else:
            location = etree.SubElement(
                parent,
                f"{{{self.XTCE_NAMESPACE}}}LocationInContainerInBits",
                attrib={"referenceLocation": "containerEnd"},
            )
            etree.SubElement(location, f"{{{self.XTCE_NAMESPACE}}}FixedValue").text = str(-item.bit_offset)

    def _array_ending_index(self, item):
        """Ending index of an array item's single dimension

        XTCE indices are inclusive, so an array of N elements ends at N - 1. A
        non-positive bit size means a variable length array whose element count isn't
        known at export time, which is reported as a single element.

        Args:
            item: Packet item with an array_size

        Returns:
            int: The EndingIndex FixedValue
        """
        if item.bit_size <= 0 or item.array_size <= 0:
            return 0
        return (item.array_size // item.bit_size) - 1

    def _to_xtce_dimension_list(self, item: Any, param_or_arg: str, parent: etree._Element) -> None:
        """Add an array's single dimension.

        OpenC3 only supports one-dimensional arrays, so there is one Dimension, and its
        indices give its length. A variable sized array's ending index comes from its
        length item: the element count - 1.

        Args:
            item: Packet item with an array_size.
            param_or_arg: "Parameter" or "Argument".
            parent: The array type or array entry element.
        """
        dim_list = etree.SubElement(parent, f"{{{self.XTCE_NAMESPACE}}}DimensionList")
        dimension = etree.SubElement(dim_list, f"{{{self.XTCE_NAMESPACE}}}Dimension")
        start_idx = etree.SubElement(dimension, f"{{{self.XTCE_NAMESPACE}}}StartingIndex")
        etree.SubElement(start_idx, f"{{{self.XTCE_NAMESPACE}}}FixedValue").text = "0"
        end_idx = etree.SubElement(dimension, f"{{{self.XTCE_NAMESPACE}}}EndingIndex")
        if item.variable_bit_size:
            self._to_xtce_dynamic_value(item, param_or_arg, end_idx, item.bit_size, -1)
        else:
            etree.SubElement(end_idx, f"{{{self.XTCE_NAMESPACE}}}FixedValue").text = str(self._array_ending_index(item))

    def _to_xtce_type(self, item: Any, param_or_arg: str, parent: etree._Element, name: str) -> None:
        """Convert item to XTCE type definition.

        Args:
            item: Packet item.
            param_or_arg: "Parameter" or "Argument".
            parent: Parent XML element.
            name: The type is named name + "_Type", and name + "_ArrayType" for an array.
                For a parameter, name is also the parameter's name.

        Raises:
            ValueError: If the item is DERIVED, which has no XTCE type.
        """
        # Convert based on data type
        if self._unix_time(item, param_or_arg):
            self._to_xtce_time(item, param_or_arg, parent, name)
            return
        if item.data_type in ["INT", "UINT"]:
            self._to_xtce_int(item, param_or_arg, parent, name)
        elif item.data_type == "FLOAT":
            self._to_xtce_float(item, param_or_arg, parent, name)
        elif item.data_type == "STRING":
            self._to_xtce_string(item, param_or_arg, parent, "String", name)
        elif item.data_type == "BLOCK":
            self._to_xtce_string(item, param_or_arg, parent, "Binary", name)
        elif item.data_type == "DERIVED":
            raise ValueError("DERIVED data type not supported in XTCE")

        # Handle arrays
        if item.array_size is not None:
            attrs = {"name": f"{name}_ArrayType"}
            if item.description:
                attrs["shortDescription"] = item.description
            attrs["arrayTypeRef"] = f"{name}_Type"
            # XTCE 1.2 replaced the numberOfDimensions attribute with a required
            # DimensionList
            array_type = etree.SubElement(
                parent,
                f"{{{self.XTCE_NAMESPACE}}}Array{param_or_arg}Type",
                attrib=attrs,
            )
            self._to_xtce_dimension_list(item, param_or_arg, array_type)

    def _to_xtce_int(self, item: Any, param_or_arg: str, parent: etree._Element, name: str) -> None:
        """Convert integer item to XTCE.

        Args:
            item: Packet item.
            param_or_arg: "Parameter" or "Argument".
            parent: Parent XML element.
            name: The type is named name + "_Type". For a parameter, name is also the
                parameter's name.
        """
        attrs = {"name": f"{name}_Type"}
        if item.default and item.array_size is None:
            attrs["initialValue"] = str(item.default)
        if item.description:
            attrs["shortDescription"] = item.description

        # Check if item has states and set initial value from states
        if item.states and item.default:
            for state_name, state_value in item.states.items():
                if state_value == item.default:
                    attrs["initialValue"] = state_name
                    break

        signed = item.data_type == "INT"
        # XTCE 1.2 corrected the 1.0 'twosCompliment' misspelling
        encoding = "twosComplement" if signed else "unsigned"

        if item.states:
            # Enumerated type
            enum_type = etree.SubElement(
                parent,
                f"{{{self.XTCE_NAMESPACE}}}Enumerated{param_or_arg}Type",
                attrib=attrs,
            )
            self._to_xtce_ancillary_data(item, param_or_arg, enum_type)
            self._to_xtce_units(item, enum_type)
            enum_encoding = etree.SubElement(
                enum_type,
                f"{{{self.XTCE_NAMESPACE}}}IntegerDataEncoding",
                attrib={"sizeInBits": str(item.bit_size), "encoding": encoding},
            )
            self._to_xtce_endianness(item, enum_encoding)
            enum_list = etree.SubElement(enum_type, f"{{{self.XTCE_NAMESPACE}}}EnumerationList")
            for state_name, state_value in item.states.items():
                if state_value == self.ANY_STATE:  # Skip special OpenC3 state
                    continue
                etree.SubElement(
                    enum_list,
                    f"{{{self.XTCE_NAMESPACE}}}Enumeration",
                    attrib={"value": str(state_value), "label": state_name},
                )
            if param_or_arg == "Parameter":
                self._to_xtce_state_alarms(item, enum_type)
        else:
            has_poly_conversion = self._native_calibrator(item, param_or_arg) is not None

            if has_poly_conversion:
                type_string = f"Float{param_or_arg}Type"
            else:
                type_string = f"Integer{param_or_arg}Type"
                attrs["signed"] = "true" if signed else "false"
                # An integer initialValue is an xs:long (for arguments too since XTCE 1.3),
                # so a 64-bit unsigned default above XS_LONG_MAX cannot be written
                if isinstance(item.default, int) and not self.XS_LONG_MIN <= item.default <= self.XS_LONG_MAX:
                    attrs.pop("initialValue", None)

            int_type = etree.SubElement(parent, f"{{{self.XTCE_NAMESPACE}}}{type_string}", attrib=attrs)
            self._to_xtce_ancillary_data(item, param_or_arg, int_type)
            self._to_xtce_units(item, int_type)

            encoding_elem = etree.SubElement(
                int_type,
                f"{{{self.XTCE_NAMESPACE}}}IntegerDataEncoding",
                attrib={"sizeInBits": str(item.bit_size), "encoding": encoding},
            )
            self._to_xtce_endianness(item, encoding_elem)
            self._to_xtce_conversion(item, param_or_arg, encoding_elem, name)

            # ToString and ValidRange come first: they're on IntegerDataType while
            # DefaultAlarm is on the extending Integer{Parameter,Argument}Type, and the
            # XSD requires the base type's elements before the extension's.
            self._to_xtce_number_format(item, param_or_arg, int_type)
            self._to_xtce_valid_range(item, param_or_arg, int_type)
            if param_or_arg == "Parameter":
                self._to_xtce_limits(item, int_type)

    def _to_xtce_float(self, item: Any, param_or_arg: str, parent: etree._Element, name: str) -> None:
        """Convert float item to XTCE.

        Args:
            item: Packet item.
            param_or_arg: "Parameter" or "Argument".
            parent: Parent XML element.
            name: The type is named name + "_Type". For a parameter, name is also the
                parameter's name.
        """
        attrs = {"name": f"{name}_Type", "sizeInBits": str(item.bit_size)}
        if item.default and item.array_size is None:
            attrs["initialValue"] = str(item.default)
        if item.description:
            attrs["shortDescription"] = item.description

        float_type = etree.SubElement(parent, f"{{{self.XTCE_NAMESPACE}}}Float{param_or_arg}Type", attrib=attrs)
        self._to_xtce_ancillary_data(item, param_or_arg, float_type)
        self._to_xtce_units(item, float_type)

        encoding_elem = etree.SubElement(
            float_type,
            f"{{{self.XTCE_NAMESPACE}}}FloatDataEncoding",
            attrib={"sizeInBits": str(item.bit_size), "encoding": "IEEE754_1985"},
        )
        self._to_xtce_endianness(item, encoding_elem)
        self._to_xtce_conversion(item, param_or_arg, encoding_elem, name)

        # ToString and ValidRange before DefaultAlarm, same base / extension ordering
        # as the int type
        self._to_xtce_number_format(item, param_or_arg, float_type)
        self._to_xtce_valid_range(item, param_or_arg, float_type)
        if param_or_arg == "Parameter":
            self._to_xtce_limits(item, float_type)

    def _to_xtce_time(self, item: Any, param_or_arg: str, parent: etree._Element, name: str) -> None:
        """Convert an item holding UNIX seconds, converted to a time, to an XTCE absolute time.

        Args:
            item: Packet item.
            param_or_arg: "Parameter" or "Argument".
            parent: Parent XML element.
            name: The type is named name + "_Type". For a parameter, name is also the
                parameter's name.
        """
        attrs = {"name": f"{name}_Type"}
        if item.description:
            attrs["shortDescription"] = item.description
        time_type = etree.SubElement(parent, f"{{{self.XTCE_NAMESPACE}}}AbsoluteTime{param_or_arg}Type", attrib=attrs)
        self._to_xtce_ancillary_data(item, param_or_arg, time_type)
        encoding = etree.SubElement(time_type, f"{{{self.XTCE_NAMESPACE}}}Encoding", attrib={"units": "seconds"})
        if item.data_type == "FLOAT":
            data_encoding = etree.SubElement(
                encoding,
                f"{{{self.XTCE_NAMESPACE}}}FloatDataEncoding",
                attrib={"sizeInBits": str(item.bit_size), "encoding": "IEEE754_1985"},
            )
        else:
            data_encoding = etree.SubElement(
                encoding,
                f"{{{self.XTCE_NAMESPACE}}}IntegerDataEncoding",
                attrib={
                    "sizeInBits": str(item.bit_size),
                    "encoding": "twosComplement" if item.data_type == "INT" else "unsigned",
                },
            )
        self._to_xtce_endianness(item, data_encoding)
        reference_time = etree.SubElement(time_type, f"{{{self.XTCE_NAMESPACE}}}ReferenceTime")
        etree.SubElement(reference_time, f"{{{self.XTCE_NAMESPACE}}}Epoch").text = "UNIX"

    def _to_xtce_string(
        self, item: Any, param_or_arg: str, parent: etree._Element, string_or_binary: str, name: str
    ) -> None:
        """Convert string/binary item to XTCE.

        Args:
            item: Packet item.
            param_or_arg: "Parameter" or "Argument".
            parent: Parent XML element.
            string_or_binary: "String" or "Binary".
            name: The type is named name + "_Type". For a parameter, name is also the
                parameter's name.
        """
        attrs = {"name": f"{name}_Type"}
        if string_or_binary == "String":
            attrs["characterWidth"] = "8"

        initial_value = self._string_initial_value(item, string_or_binary)
        if initial_value is not None:
            attrs["initialValue"] = initial_value

        if item.description:
            attrs["shortDescription"] = item.description

        str_type = etree.SubElement(
            parent,
            f"{{{self.XTCE_NAMESPACE}}}{string_or_binary}{param_or_arg}Type",
            attrib=attrs,
        )
        self._to_xtce_ancillary_data(item, param_or_arg, str_type)
        self._to_xtce_units(item, str_type)

        # An array's elements are fixed size: the array itself is what varies
        variable = item.variable_bit_size and item.array_size is None
        if string_or_binary == "String":
            encoding_elem = etree.SubElement(
                str_type,
                f"{{{self.XTCE_NAMESPACE}}}StringDataEncoding",
                attrib={"encoding": "UTF-8"},
            )
            if variable:
                # The length item gives the size and the string ends at its first zero byte
                max_bits = self._variable_string_max_bits(item)
                # With no bound XTCE can hold, the largest it can is still a valid bound for
                # any string a packet can hold, but not for every value of the length item
                if max_bits is None:
                    encoding_elem.append(
                        etree.Comment(
                            self._xml_comment_text(
                                f" COSMOS STRING item {item.name} can be longer than the largest maxSizeInBits XTCE allows "
                            )
                        )
                    )
                variable_elem = etree.SubElement(
                    encoding_elem,
                    f"{{{self.XTCE_NAMESPACE}}}Variable",
                    attrib={"maxSizeInBits": str(max_bits if max_bits is not None else self.XS_LONG_MAX)},
                )
                self._to_xtce_dynamic_value(item, param_or_arg, variable_elem, 1)
                etree.SubElement(variable_elem, f"{{{self.XTCE_NAMESPACE}}}TerminationChar").text = "00"
            else:
                size_in_bits = etree.SubElement(encoding_elem, f"{{{self.XTCE_NAMESPACE}}}SizeInBits")
                fixed = etree.SubElement(size_in_bits, f"{{{self.XTCE_NAMESPACE}}}Fixed")
                etree.SubElement(fixed, f"{{{self.XTCE_NAMESPACE}}}FixedValue").text = str(item.bit_size)
        else:
            encoding_elem = etree.SubElement(str_type, f"{{{self.XTCE_NAMESPACE}}}BinaryDataEncoding")
            size_in_bits = etree.SubElement(encoding_elem, f"{{{self.XTCE_NAMESPACE}}}SizeInBits")
            if variable:
                self._to_xtce_dynamic_value(item, param_or_arg, size_in_bits, 1)
            else:
                etree.SubElement(size_in_bits, f"{{{self.XTCE_NAMESPACE}}}FixedValue").text = str(item.bit_size)

    def _string_initial_value(self, item: Any, string_or_binary: str) -> str | None:
        """The initialValue of a String or Binary type or argument.

        Args:
            item: Packet item.
            string_or_binary: "String" or "Binary".

        Returns:
            The initialValue, or None if the item has no default XTCE can hold.
        """
        if not item.default or item.array_size is not None:
            return None
        try:
            default = item.default
            # A STRING default comes out of the config parser as str, a BLOCK default as
            # bytes / bytearray. Both are compared as bytes below.
            if isinstance(default, str):
                default = default.encode("utf-8")
            if not isinstance(default, bytes | bytearray):
                return str(item.default)
            if string_or_binary == "Binary":
                # Binary initialValue is xs:hexBinary: raw hex digits, no 0x prefix.
                # Upper case is hexBinary's canonical form and matches the Ruby converter.
                return default.hex().upper()
            if all(32 <= b < 127 for b in default) and bytes(default[0:2]).upper() != b"0X":
                # String initialValue is the value itself, unquoted
                return default.decode("utf-8")
            # XML can't carry the non printable bytes of a string default, so COSMOS
            # writes them as a 0x prefixed hex escape. A printable default that starts
            # with 0x is escaped the same way, otherwise the importer reads it back as
            # binary and "0xABCD" round trips as the bytes \xAB\xCD.
            return "0x" + default.hex().upper()
        except Exception:
            return None

    def _argument_initial_value(self, item: Any) -> str | None:
        """The initialValue of an Argument, which overrides its type's.

        The Ruby converter writes it too. It is a string in XTCE 1.3, so it holds a 64
        bit default that the integer type's xs:long initialValue can't.

        Args:
            item: Command packet item.

        Returns:
            The initialValue, or None if the item has no default XTCE can hold.
        """
        if item.array_size is not None or item.default is None:
            return None
        if item.data_type in ("STRING", "BLOCK"):
            return self._string_initial_value(item, "Binary" if item.data_type == "BLOCK" else "String")
        if item.data_type not in ("INT", "UINT", "FLOAT"):
            return None
        if item.states:
            # The state name. A default that isn't one of the states is left out.
            return next((name for name, value in item.states.items() if value == item.default), None)
        if item.default == "1970-01-01T00:00:00Z":
            return "0"
        return str(item.default)

    def _to_xtce_item(
        self, item: Any, param_or_arg: str, parent: etree._Element, name: str, type_name: str | None = None
    ) -> None:
        """Create the Parameter or Argument that declares an item.

        Args:
            item: Packet item.
            param_or_arg: "Parameter" or "Argument".
            parent: Parent XML element.
            name: The XTCE name of the Parameter or Argument.
            type_name: The type is named type_name + "_Type", or "_ArrayType" for an
                array. Defaults to name, as a parameter's type is named for it.
        """
        type_name = type_name or name
        type_ref = f"{type_name}_ArrayType" if item.array_size is not None else f"{type_name}_Type"
        attrib = {"name": name, f"{param_or_arg.lower()}TypeRef": type_ref}
        if param_or_arg == "Argument":
            initial_value = self._argument_initial_value(item)
            if initial_value is not None:
                attrib["initialValue"] = initial_value
        element = etree.SubElement(parent, f"{{{self.XTCE_NAMESPACE}}}{param_or_arg}", attrib=attrib)
        # A name that differs from the COSMOS name gets an alias the importer restores
        if name != item.name:
            alias_set = etree.SubElement(element, f"{{{self.XTCE_NAMESPACE}}}AliasSet")
            etree.SubElement(
                alias_set,
                f"{{{self.XTCE_NAMESPACE}}}Alias",
                attrib={"nameSpace": self.ALIAS_NAMESPACE, "alias": item.name},
            )

    def _to_xtce_units(self, item, parent):
        """Add units to XTCE type

        Args:
            item: Packet item
            parent: Parent XML element
        """
        unit_set = etree.SubElement(parent, f"{{{self.XTCE_NAMESPACE}}}UnitSet")
        if hasattr(item, "units") and item.units:
            attrs = {}
            if hasattr(item, "units_full") and item.units_full:
                attrs["description"] = item.units_full
            etree.SubElement(unit_set, f"{{{self.XTCE_NAMESPACE}}}Unit", attrib=attrs).text = item.units

    def _to_xtce_endianness(self, item, encoding):
        """Add endianness to an XTCE DataEncoding element

        XTCE 1.2 removed ByteOrderList in favor of the byteOrder attribute on the
        DataEncoding. mostSignificantByteFirst is the schema default so it is only
        emitted for little endian items larger than a single byte.

        Args:
            item: Packet item
            encoding: DataEncoding XML element
        """
        if item.endianness == "LITTLE_ENDIAN" and item.bit_size > 8:
            encoding.set("byteOrder", "leastSignificantByteFirst")

    def _native_calibrator(self, item: Any, param_or_arg: str) -> Any:
        """The conversion XTCE can hold as the item's calibrator.

        That is a polynomial, or for a parameter a segmented polynomial, which becomes
        context calibrators that compare the parameter's own raw value. Only Integer and
        Float types write a calibrator, so an enumerated item has none.

        Args:
            item: Packet item.
            param_or_arg: "Parameter" or "Argument".

        Returns:
            The PolynomialConversion or SegmentedPolynomialConversion, or None.
        """
        if item.states or item.data_type not in ("INT", "UINT", "FLOAT"):
            return None
        conversion = item.read_conversion or item.write_conversion
        if type(conversion) is PolynomialConversion:
            return conversion
        # XTCE uses the first context that matches, so it can't say which of two segments
        # with the same lower bound COSMOS uses, and those stay COSMOS AncillaryData
        if (
            type(conversion) is SegmentedPolynomialConversion
            and param_or_arg == "Parameter"
            and item.read_conversion is conversion
            and len({segment.lower_bound for segment in conversion.segments}) == len(conversion.segments)
        ):
            return conversion
        return None

    def _to_xtce_polynomial(self, coeffs: Any, parent: etree._Element) -> None:
        """Add a PolynomialCalibrator.

        Args:
            coeffs: The coefficients, lowest exponent first.
            parent: The element to hold the calibrator.
        """
        poly_cal = etree.SubElement(parent, f"{{{self.XTCE_NAMESPACE}}}PolynomialCalibrator")
        for index, coeff in enumerate(coeffs):
            etree.SubElement(
                poly_cal,
                f"{{{self.XTCE_NAMESPACE}}}Term",
                attrib={"coefficient": str(float(coeff)), "exponent": str(index)},
            )

    def _to_xtce_conversion(self, item: Any, param_or_arg: str, parent: etree._Element, name: str) -> None:
        """Add the item's calibrator to its DataEncoding.

        Args:
            item: Packet item.
            param_or_arg: "Parameter" or "Argument".
            parent: The DataEncoding element.
            name: The parameter's XTCE name, which context calibrators compare.
        """
        conversion = self._native_calibrator(item, param_or_arg)
        if type(conversion) is PolynomialConversion:
            calibrator = etree.SubElement(parent, f"{{{self.XTCE_NAMESPACE}}}DefaultCalibrator")
            self._to_xtce_polynomial(conversion.coeffs, calibrator)
        elif type(conversion) is SegmentedPolynomialConversion:
            # COSMOS uses the segment with the highest lower bound at or below the raw
            # value and the lowest segment below them all. XTCE uses the first context
            # that matches, so the contexts go from the highest bound down, and the
            # default calibrator is the lowest segment.
            segments = sorted(conversion.segments, key=lambda segment: -segment.lower_bound)
            calibrator = etree.SubElement(parent, f"{{{self.XTCE_NAMESPACE}}}DefaultCalibrator")
            self._to_xtce_polynomial(segments[-1].coeffs, calibrator)
            context_list = etree.SubElement(parent, f"{{{self.XTCE_NAMESPACE}}}ContextCalibratorList")
            for segment in segments:
                context = etree.SubElement(context_list, f"{{{self.XTCE_NAMESPACE}}}ContextCalibrator")
                match = etree.SubElement(context, f"{{{self.XTCE_NAMESPACE}}}ContextMatch")
                etree.SubElement(
                    match,
                    f"{{{self.XTCE_NAMESPACE}}}Comparison",
                    attrib={
                        "parameterRef": name,
                        "useCalibratedValue": "false",
                        "comparisonOperator": ">=",
                        "value": str(float(segment.lower_bound)),
                    },
                )
                segment_calibrator = etree.SubElement(context, f"{{{self.XTCE_NAMESPACE}}}Calibrator")
                self._to_xtce_polynomial(segment.coeffs, segment_calibrator)

    def _to_xtce_valid_range(self, item, param_or_arg, parent):
        """Add the item minimum / maximum as an XTCE ValidRange

        Arguments require the range to be wrapped in a ValidRangeSet.

        Args:
            item: Packet item
            param_or_arg (str): "Parameter" or "Argument"
            parent: Type XML element
        """
        if item.minimum is None or item.maximum is None:
            return
        if item.data_type in ["INT", "UINT"]:
            # IntegerRangeType is xs:long, so a wider range (a full 64 bit UINT, for
            # example) can't be expressed and is dropped rather than emitted invalid.
            if item.minimum < self.XS_LONG_MIN or item.maximum > self.XS_LONG_MAX:
                return
        elif not (math.isfinite(item.minimum) and math.isfinite(item.maximum)):
            # FloatRangeType is xs:double, which covers any finite float. Infinity and
            # NaN have no valid xs:double lexical form here, so skip them.
            return

        attrs = {"minInclusive": str(item.minimum), "maxInclusive": str(item.maximum)}
        if param_or_arg == "Parameter":
            etree.SubElement(parent, f"{{{self.XTCE_NAMESPACE}}}ValidRange", attrib=attrs)
        else:
            range_set = etree.SubElement(parent, f"{{{self.XTCE_NAMESPACE}}}ValidRangeSet")
            etree.SubElement(range_set, f"{{{self.XTCE_NAMESPACE}}}ValidRange", attrib=attrs)

    def _alarm_attributes(self, item: Any) -> dict[str, str]:
        """The DefaultAlarm attributes for an item's persistence and enabled flag.

        Args:
            item: Packet item.

        Returns:
            The attributes, minViolations and disabled, that differ from the defaults.
        """
        attrs = {}
        persistence = item.limits.persistence_setting
        if persistence and persistence != 1:
            attrs["minViolations"] = str(persistence)
        if not item.limits.enabled:
            attrs["disabled"] = "true"
        return attrs

    def _to_xtce_limits(self, item: Any, parent: etree._Element) -> None:
        """Add the DEFAULT limits set as static alarm ranges.

        COSMOS's operational (green) range and other limits sets have no XTCE form, so
        they go in COSMOS AncillaryData.

        Args:
            item: Packet item.
            parent: Parent XML element.
        """
        limits_values = (item.limits_values or {}).get("DEFAULT")
        if not limits_values:
            return

        alarm = etree.SubElement(parent, f"{{{self.XTCE_NAMESPACE}}}DefaultAlarm", attrib=self._alarm_attributes(item))
        ranges = etree.SubElement(alarm, f"{{{self.XTCE_NAMESPACE}}}StaticAlarmRanges")
        # Undefined (None) limits are left out to create one sided ranges
        for range_name, low, high in [
            ("WarningRange", limits_values[1], limits_values[2]),
            ("CriticalRange", limits_values[0], limits_values[3]),
        ]:
            attrib = {}
            if low is not None:
                attrib["minInclusive"] = str(low)
            if high is not None:
                attrib["maxInclusive"] = str(high)
            if attrib:
                etree.SubElement(ranges, f"{{{self.XTCE_NAMESPACE}}}{range_name}", attrib=attrib)

    def _to_xtce_state_alarms(self, item: Any, parent: etree._Element) -> None:
        """Add an item's state colors as an enumeration alarm.

        Args:
            item: Packet item.
            parent: The EnumeratedParameterType element.
        """
        if not item.state_colors:
            return
        # A state for any other value has no enumeration for an alarm to name, so it is
        # COSMOS AncillaryData
        colors = {
            state_name: color
            for state_name, color in item.state_colors.items()
            if item.states.get(state_name) != self.ANY_STATE
        }
        if not colors:
            return
        alarm = etree.SubElement(parent, f"{{{self.XTCE_NAMESPACE}}}DefaultAlarm", attrib=self._alarm_attributes(item))
        alarm_list = etree.SubElement(alarm, f"{{{self.XTCE_NAMESPACE}}}EnumerationAlarmList")
        for state_name, color in colors.items():
            etree.SubElement(
                alarm_list,
                f"{{{self.XTCE_NAMESPACE}}}EnumerationAlarm",
                attrib={"alarmLevel": self.STATE_COLOR_ALARM_LEVELS[color], "enumerationLabel": state_name},
            )

    def _writes_default_alarm(self, item: Any, param_or_arg: str) -> bool:
        """Whether the item's type writes its DEFAULT limits as a DefaultAlarm.

        Args:
            item: Packet item.
            param_or_arg: "Parameter" or "Argument".

        Returns:
            True for Integer and Float parameter types, the only ones that do.
        """
        return (
            param_or_arg == "Parameter"
            and not item.states
            and item.data_type in ("INT", "UINT", "FLOAT")
            and not self._unix_time(item, param_or_arg)
        )

    def _unix_time(self, item: Any, param_or_arg: str) -> bool:
        """Whether a parameter converts its own raw seconds to a UNIX time.

        Args:
            item: Packet item.
            param_or_arg: "Parameter" or "Argument".

        Returns:
            True if the item is an XTCE absolute time with the UNIX epoch.
        """
        conversion = item.read_conversion
        return (
            param_or_arg == "Parameter"
            and type(conversion) is UnixTimeConversion
            and str(conversion.seconds_item_name).upper() == item.name
            and conversion.microseconds_item_name is None
            and conversion.seconds_type == "RAW"
            and item.data_type in ("INT", "UINT", "FLOAT")
            and item.array_size is None
        )

    def _xtce_float_type(self, item: Any, param_or_arg: str) -> bool:
        """Whether the item's XTCE type is a float, which decides its NumberFormat.

        Args:
            item: Packet item.
            param_or_arg: "Parameter" or "Argument".

        Returns:
            True for a float type.
        """
        return item.data_type == "FLOAT" or self._native_calibrator(item, param_or_arg) is not None

    def _exact_number_format(self, item: Any, param_or_arg: str) -> bool:
        """Whether the item's format string reads back the same from an XTCE NumberFormat.

        Args:
            item: Packet item.
            param_or_arg: "Parameter" or "Argument".

        Returns:
            True if the NumberFormat holds the whole format string.
        """
        if not item.format_string:
            return False
        # Only Integer and Float types have a ToString
        if item.states or self._unix_time(item, param_or_arg) or item.data_type not in ("INT", "UINT", "FLOAT"):
            return False
        float_type = self._xtce_float_type(item, param_or_arg)
        attrs = self.format_string_to_number_format(item.format_string, float_type)
        return attrs is not None and self.number_format_to_format_string(attrs, float_type) == item.format_string

    def _to_xtce_number_format(self, item: Any, param_or_arg: str, parent: etree._Element) -> None:
        """Add the item's format string as a ToString NumberFormat, where it has one.

        Args:
            item: Packet item.
            param_or_arg: "Parameter" or "Argument".
            parent: The Integer or Float type element.
        """
        if not item.format_string or item.states or item.data_type not in ("INT", "UINT", "FLOAT"):
            return
        attrs = self.format_string_to_number_format(item.format_string, self._xtce_float_type(item, param_or_arg))
        if attrs is None:
            return
        to_string = etree.SubElement(parent, f"{{{self.XTCE_NAMESPACE}}}ToString")
        etree.SubElement(to_string, f"{{{self.XTCE_NAMESPACE}}}NumberFormat", attrib=attrs)

    @staticmethod
    def _config_quote(value: Any) -> str:
        """Quote a COSMOS configuration parameter if it needs it.

        A value holding both quote characters is double quoted with its double quotes
        and backslashes escaped by a backslash, so it stays one parameter. The importer
        undoes the escapes when the quoted text holds an escaped quote.

        Args:
            value: The parameter.

        Returns:
            The parameter as it goes in a configuration line.
        """
        value = str(value)
        if value and not re.search(r"[\s\"'#]", value):
            return value
        if '"' not in value:
            return f'"{value}"'
        if "'" not in value:
            return f"'{value}'"
        escaped = value.replace("\\", "\\\\").replace('"', '\\"')
        return f'"{escaped}"'

    def _cosmos_lines(self, item: Any, param_or_arg: str) -> list[str]:
        """COSMOS keyword lines for the item settings XTCE has no element for.

        Args:
            item: Packet item.
            param_or_arg: "Parameter" or "Argument".

        Returns:
            The keyword lines, for COSMOS AncillaryData.
        """
        lines = []
        if param_or_arg == "Parameter" and item.limits_values:
            persistence = item.limits.persistence_setting or 1
            enabled = "ENABLED" if item.limits.enabled else "DISABLED"
            for limits_set, values in item.limits_values.items():
                # The DEFAULT set is an XTCE alarm unless it has an operational (green)
                # range, or the item's type has no alarm
                if limits_set == "DEFAULT" and len(values) <= 4 and self._writes_default_alarm(item, param_or_arg):
                    continue
                # NONE keeps an undefined limit's place
                limits = " ".join("NONE" if value is None else str(value) for value in values)
                lines.append(f"LIMITS {limits_set} {persistence} {enabled} {limits}")
        if item.format_string and not self._exact_number_format(item, param_or_arg):
            lines.append(f"FORMAT_STRING {self._config_quote(item.format_string)}")
        native = self._native_calibrator(item, param_or_arg)
        for conversion, read_or_write in [(item.read_conversion, "READ"), (item.write_conversion, "WRITE")]:
            if type(conversion) is not SegmentedPolynomialConversion or native is conversion:
                continue
            for segment in conversion.segments:
                coeffs = " ".join(str(coeff) for coeff in segment.coeffs)
                lines.append(f"SEG_POLY_{read_or_write}_CONVERSION {segment.lower_bound} {coeffs}")
        if item.states:
            for state_name, state_value in item.states.items():
                if state_value == self.ANY_STATE:
                    # XTCE has no enumeration for any other value
                    line = f"STATE {self._config_quote(state_name)} {state_value}"
                    if param_or_arg == "Parameter":
                        color = (item.state_colors or {}).get(state_name)
                        if color:
                            line += f" {color}"
                    elif item.hazardous and state_name in item.hazardous:
                        line += " HAZARDOUS"
                        description = item.hazardous[state_name]
                        if description:
                            line += f" {self._config_quote(description)}"
                    elif item.messages_disabled and item.messages_disabled.get(state_name):
                        line += " DISABLE_MESSAGES"
                    lines.append(line)
                elif item.hazardous and state_name in item.hazardous:
                    line = f"STATE {self._config_quote(state_name)} {self._config_quote(state_value)} HAZARDOUS"
                    description = item.hazardous[state_name]
                    if description:
                        line += f" {self._config_quote(description)}"
                    lines.append(line)
                elif item.messages_disabled and item.messages_disabled.get(state_name):
                    lines.append(
                        f"STATE {self._config_quote(state_name)} {self._config_quote(state_value)} DISABLE_MESSAGES"
                    )
        return lines

    def _to_xtce_ancillary_data(self, item: Any, param_or_arg: str, parent: etree._Element) -> None:
        """Add COSMOS AncillaryData, which comes before everything else a type holds.

        Args:
            item: Packet item.
            param_or_arg: "Parameter" or "Argument".
            parent: The type element.
        """
        lines = self._cosmos_lines(item, param_or_arg)
        if not lines:
            return
        data_set = etree.SubElement(parent, f"{{{self.XTCE_NAMESPACE}}}AncillaryDataSet")
        for line in lines:
            etree.SubElement(
                data_set, f"{{{self.XTCE_NAMESPACE}}}AncillaryData", attrib={"name": self.COSMOS_ANCILLARY_DATA_NAME}
            ).text = line

    @staticmethod
    def _xtce_number(value: float) -> str:
        """Write a number without a fractional part as an integer.

        Args:
            value: The number.

        Returns:
            Its XML text.
        """
        return str(int(value)) if value == int(value) else str(value)

    def _to_xtce_dynamic_value(
        self, item: Any, param_or_arg: str, parent: etree._Element, unit_bits: int, intercept_adjust: int = 0
    ) -> None:
        """Add the size of a variable sized item from its length item.

        The DynamicValue's LinearAdjustment turns the length into a count of
        unit_bits sized units.

        Args:
            item: Packet item with a variable_bit_size.
            param_or_arg: "Parameter" or "Argument".
            parent: The element to hold the DynamicValue.
            unit_bits: Bits in one unit of the size.
            intercept_adjust: Added to the intercept, -1 for an array's ending index.
        """
        variable = item.variable_bit_size
        slope = self._xtce_number(variable["length_bits_per_count"] / unit_bits)
        intercept = self._xtce_number(variable["length_value_bit_offset"] / unit_bits + intercept_adjust)
        packet = self._item_packets.get(id(item))
        length_item = packet.items.get(variable["length_item_name"]) if packet else None
        if length_item is not None:
            reference_type, length_name = self._entry_reference(length_item)
        else:
            reference_type, length_name = param_or_arg, self.xtce_name(variable["length_item_name"])
        dynamic = etree.SubElement(parent, f"{{{self.XTCE_NAMESPACE}}}DynamicValue")
        if reference_type == "Argument":
            etree.SubElement(
                dynamic, f"{{{self.XTCE_NAMESPACE}}}ArgumentInstanceRef", attrib={"argumentRef": length_name}
            )
        else:
            etree.SubElement(
                dynamic, f"{{{self.XTCE_NAMESPACE}}}ParameterInstanceRef", attrib={"parameterRef": length_name}
            )
        if slope != "1" or intercept != "0":
            etree.SubElement(
                dynamic,
                f"{{{self.XTCE_NAMESPACE}}}LinearAdjustment",
                attrib={"slope": slope, "intercept": intercept},
            )

    def _variable_string_max_bits(self, item: Any) -> int | None:
        """The most bits a variable sized string can have.

        Args:
            item: Packet item with a variable_bit_size.

        Returns:
            The largest size over every value its length item holds, or None when no bound
            fits maxSizeInBits, an xs:long.
        """
        variable = item.variable_bit_size
        packet = self._item_packets.get(id(item))
        length_item = packet.items.get(variable["length_item_name"]) if packet else None
        if (
            length_item is not None
            and length_item.data_type in ("INT", "UINT")
            and not length_item.read_conversion
            and length_item.bit_size > 0
        ):
            # The bits per count can be negative, so the most bits can come from the smallest length
            if length_item.data_type == "UINT":
                counts = [0, 2**length_item.bit_size - 1]
            else:
                counts = [-(2 ** (length_item.bit_size - 1)), 2 ** (length_item.bit_size - 1) - 1]
            bits = max(
                count * variable["length_bits_per_count"] + variable["length_value_bit_offset"] for count in counts
            )
            if 0 < bits <= self.XS_LONG_MAX:
                return bits
        return None

    @staticmethod
    def _xml_comment_text(text: str) -> str:
        """Makes text safe for an XML comment, which can't hold two hyphens in a row.

        Args:
            text: The comment text, which can include an item name.

        Returns:
            The text with a space between hyphens that are next to each other.
        """
        return re.sub(r"-(?=-)", "- ", text)
