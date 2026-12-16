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

    # Data types only accessors like JSON and CBOR read. They have no binary encoding,
    # so XTCE can't describe them and the export leaves them out.
    NON_BINARY_DATA_TYPES = ("BOOL", "OBJECT", "ARRAY", "ANY")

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

    def _to_xtce_alias(self, name: str, parent: etree._Element) -> None:
        """Record a COSMOS name XTCE doesn't allow in an Alias in the COSMOS namespace.

        The AliasSet comes before everything else the element holds.

        Args:
            name: The COSMOS name.
            parent: The element the name belongs to.
        """
        if self.xtce_name(name) == name:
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
            if precision:
                attrs["minimumFractionDigits"] = precision
                attrs["maximumFractionDigits"] = precision
            if zero and width:
                integer_digits = int(width) - (int(precision) + 1 if precision else 0)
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
        if str(number_format.get("showThousandsGrouping", "")) == "true":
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
            precision = number_format.get("maximumFractionDigits")
            if precision is None and int(number_format.get("minimumFractionDigits", 0)) > 0:
                precision = number_format.get("minimumFractionDigits")
            spec = "%"
            if integer_digits > 1:
                spec += f"0{integer_digits + (int(precision) + 1 if precision else 0)}"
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
    def convert(cls, commands, telemetry, output_dir):
        """Output packet definitions in XTCE format

        Args:
            commands (dict): Hash of all command packets keyed by target name
            telemetry (dict): Hash of all telemetry packets keyed by target name
            output_dir (str): Directory to write XTCE files to
        """
        return cls(commands, telemetry, output_dir)

    def __init__(self, commands, telemetry, output_dir):
        """Initialize and perform the XTCE conversion

        Args:
            commands (dict): Hash of all command packets keyed by target name
            telemetry (dict): Hash of all telemetry packets keyed by target name
            output_dir (str): Directory to write XTCE files to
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

            # Remove existing file if it exists
            if os.path.exists(filename):
                os.remove(filename)

            # Create the XTCE file for this target
            self._create_xtce_file(filename, target_name, commands, telemetry)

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

    def _create_xtce_file(self, filename, target_name, commands, telemetry):
        """Create an XTCE XML file for a target

        Args:
            filename (str): Path to the output file
            target_name (str): Name of the target
            commands (dict): Command packets hash
            telemetry (dict): Telemetry packets hash
        """
        # The packet each item is in, for finding a variable sized item's length item
        self._item_packets: dict[int, Any] = {}
        for packets in (commands.get(target_name, {}), telemetry.get(target_name, {})):
            for packet in packets.values():
                for item in packet.sorted_items:
                    self._item_packets[id(item)] = packet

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

    def _create_telemetry(self, root, telemetry, target_name):
        """Create telemetry metadata in XTCE format

        Args:
            root: XML root element
            telemetry (dict): Telemetry packets hash
            target_name (str): Name of the target
        """
        # Nothing to emit for targets without telemetry (e.g. command-only targets).
        # An empty ParameterTypeSet/ParameterSet is invalid per the XTCE schema.
        if target_name not in telemetry:
            return

        # Gather and make unique all the packet items
        unique_items = self._get_unique(telemetry[target_name])

        tlm_meta = etree.SubElement(root, f"{{{self.XTCE_NAMESPACE}}}TelemetryMetaData")

        # ParameterTypeSet / ParameterSet (only when non-empty; the schema requires children)
        if unique_items:
            param_type_set = etree.SubElement(tlm_meta, f"{{{self.XTCE_NAMESPACE}}}ParameterTypeSet")
            for _item_name, item in unique_items.items():
                self._to_xtce_type(item, "Parameter", param_type_set)

            param_set = etree.SubElement(tlm_meta, f"{{{self.XTCE_NAMESPACE}}}ParameterSet")
            for _item_name, item in unique_items.items():
                self._to_xtce_item(item, "Parameter", param_set)

        # ContainerSet
        container_set = etree.SubElement(tlm_meta, f"{{{self.XTCE_NAMESPACE}}}ContainerSet")
        for packet_name, packet in telemetry[target_name].items():
            container_name = self.xtce_name(packet_name)
            attrs = {"name": container_name}
            if packet.description:
                attrs["shortDescription"] = packet.description

            # A RestrictionCriteria only exists on a BaseContainer, so a packet with ID
            # items needs an abstract container to inherit from and restrict. Without ID
            # items there is nothing to restrict, so emit a single container holding the
            # entries directly rather than an inheritance pair that says nothing.
            if packet.id_items and len(packet.id_items) > 0:
                base_attrs = {"name": f"{container_name}_Base", "abstract": "true"}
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
                self._to_xtce_container_header(packet_name, packet, container)
                etree.SubElement(container, f"{{{self.XTCE_NAMESPACE}}}EntryList")
                base_container_elem = etree.SubElement(
                    container,
                    f"{{{self.XTCE_NAMESPACE}}}BaseContainer",
                    attrib={"containerRef": f"{container_name}_Base"},
                )
                restriction = etree.SubElement(
                    base_container_elem,
                    f"{{{self.XTCE_NAMESPACE}}}RestrictionCriteria",
                )
                comparison_list = etree.SubElement(restriction, f"{{{self.XTCE_NAMESPACE}}}ComparisonList")
                for item in packet.id_items:
                    comparison_attrs = {"parameterRef": self.xtce_name(item.name), "value": str(item.id_value)}
                    # The value is the raw ID value. useCalibratedValue defaults to true, which
                    # makes the value a state name for an enumerated parameter.
                    if item.states:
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
                self._to_xtce_container_header(packet_name, packet, container)
                self._process_entry_list(container, packet, "TELEMETRY")

    def _to_xtce_container_header(self, packet_name: str, packet: Any, container: etree._Element) -> None:
        """Add what comes before a telemetry container's entries: its alias and ALLOW_SHORT.

        Args:
            packet_name: The COSMOS packet name.
            packet: The telemetry packet.
            container: The SequenceContainer element.
        """
        self._to_xtce_alias(packet_name, container)
        if packet.short_buffer_allowed:
            data_set = etree.SubElement(container, f"{{{self.XTCE_NAMESPACE}}}AncillaryDataSet")
            etree.SubElement(
                data_set, f"{{{self.XTCE_NAMESPACE}}}AncillaryData", attrib={"name": "ALLOW_SHORT"}
            ).text = "true"

    def _create_commands(self, root, commands, target_name):
        """Create command metadata in XTCE format

        Args:
            root: XML root element
            commands (dict): Command packets hash
            target_name (str): Name of the target
        """
        if target_name not in commands:
            return

        cmd_meta = etree.SubElement(root, f"{{{self.XTCE_NAMESPACE}}}CommandMetaData")

        # ArgumentTypeSet. Each command gets its own argument types, named for the
        # command like the Ruby converter does, since arguments with the same name in
        # different commands needn't be alike. The schema requires at least one type.
        arguments = [
            (packet_name, item)
            for packet_name, packet in commands[target_name].items()
            for item in packet.sorted_items
            if item.data_type != "DERIVED" and item.data_type not in self.NON_BINARY_DATA_TYPES
        ]
        if arguments:
            arg_type_set = etree.SubElement(cmd_meta, f"{{{self.XTCE_NAMESPACE}}}ArgumentTypeSet")
            for packet_name, arg in arguments:
                self._to_xtce_type(arg, "Argument", arg_type_set, prefix=f"{self.xtce_name(packet_name)}_")

        # MetaCommandSet
        meta_cmd_set = etree.SubElement(cmd_meta, f"{{{self.XTCE_NAMESPACE}}}MetaCommandSet")
        for packet_name, packet in commands[target_name].items():
            command_name = self.xtce_name(packet_name)
            has_id_items = bool(packet.id_items)

            # The ID values are ArgumentAssignments on a BaseMetaCommand, so a packet
            # with ID items needs an abstract MetaCommand to hold the arguments and
            # entries and inherit from. A packet without them gets neither, matching
            # the Ruby converter rather than emitting an unused abstract command.
            if has_id_items:
                arg_and_container_parent = etree.SubElement(
                    meta_cmd_set,
                    f"{{{self.XTCE_NAMESPACE}}}MetaCommand",
                    attrib={"name": f"{command_name}_Base", "abstract": "true"},
                )
            else:
                attrs = {"name": command_name}
                if packet.description:
                    attrs["shortDescription"] = packet.description
                arg_and_container_parent = etree.SubElement(
                    meta_cmd_set, f"{{{self.XTCE_NAMESPACE}}}MetaCommand", attrib=attrs
                )
                self._to_xtce_alias(packet_name, arg_and_container_parent)

            # ArgumentList. An empty one is not valid, so a packet of nothing but
            # DERIVED items gets none.
            arg_items = [
                item
                for item in packet.sorted_items
                if item.data_type != "DERIVED" and item.data_type not in self.NON_BINARY_DATA_TYPES
            ]
            if arg_items:
                arg_list = etree.SubElement(arg_and_container_parent, f"{{{self.XTCE_NAMESPACE}}}ArgumentList")
                for item in arg_items:
                    self._to_xtce_item(item, "Argument", arg_list, prefix=f"{command_name}_")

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
            self._to_xtce_alias(packet_name, meta_cmd)
            base_meta_cmd = etree.SubElement(
                meta_cmd,
                f"{{{self.XTCE_NAMESPACE}}}BaseMetaCommand",
                attrib={"metaCommandRef": f"{command_name}_Base"},
            )
            arg_assign_list = etree.SubElement(base_meta_cmd, f"{{{self.XTCE_NAMESPACE}}}ArgumentAssignmentList")
            for item in packet.id_items:
                etree.SubElement(
                    arg_assign_list,
                    f"{{{self.XTCE_NAMESPACE}}}ArgumentAssignment",
                    attrib={
                        "argumentName": self.xtce_name(item.name),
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

    def _get_unique(self, packets):
        """Get unique items from packets

        Args:
            packets (dict): Hash of packets

        Returns:
            dict: Hash of unique items
        """
        unique = {}
        for _packet_name, packet in packets.items():
            for item in packet.sorted_items:
                if item.data_type == "DERIVED" or item.data_type in self.NON_BINARY_DATA_TYPES:
                    continue

                # Keyed on the XTCE name, since names that become the same are one Parameter
                unique.setdefault(self.xtce_name(item.name), []).append(item)

        # Flatten arrays with single items, keep first for duplicates
        for item_name, unique_items in unique.items():
            if len(unique_items) <= 1:
                unique[item_name] = unique_items[0] if unique_items else None
            else:
                # TODO: Verify all items in the array are exactly the same
                unique[item_name] = unique_items[0]

        return unique

    def _process_entry_list(self, parent, packet, cmd_vs_tlm):
        """Process packet entry list for XTCE

        Args:
            parent: Parent XML element
            packet: Packet to process
            cmd_vs_tlm (str): "COMMAND" or "TELEMETRY"
        """
        type_name = "Argument" if cmd_vs_tlm == "COMMAND" else "Parameter"
        entry_list = etree.SubElement(parent, f"{{{self.XTCE_NAMESPACE}}}EntryList")

        # packed is a method on Packet, not a property, so it must be called.
        # Unpacked packets need an explicit LocationInContainerInBits per entry.
        packed = packet.packed()
        for item in packet.sorted_items:
            if item.data_type == "DERIVED":
                continue
            if item.data_type in self.NON_BINARY_DATA_TYPES:
                entry_list.append(
                    etree.Comment(
                        f" COSMOS {item.data_type} item {item.name} has no binary encoding and is not exported "
                    )
                )
                continue

            # Handle arrays
            if item.array_size is not None:
                # XTCE 1.2 gives Array{Argument,Parameter}RefEntry a dedicated
                # argumentRef / parameterRef attribute, so derive it from the type.
                array_ref = etree.SubElement(
                    entry_list,
                    f"{{{self.XTCE_NAMESPACE}}}Array{type_name}RefEntry",
                    attrib={f"{type_name.lower()}Ref": self.xtce_name(item.name)},
                )
                if not packed:
                    self._set_fixed_value(array_ref, item)

                self._to_xtce_dimension_list(item, type_name, array_ref)
            else:
                # Regular item
                ref_attrs = {f"{type_name.lower()}Ref": self.xtce_name(item.name)}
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
                    self._set_fixed_value(ref_entry, item)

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

    def _to_xtce_type(self, item: Any, param_or_arg: str, parent: etree._Element, prefix: str = "") -> None:
        """Convert item to XTCE type definition.

        Args:
            item: Packet item.
            param_or_arg: "Parameter" or "Argument".
            parent: Parent XML element.
            prefix: Prefix for the type name, the command name for arguments.

        Raises:
            ValueError: If the item is DERIVED, which has no XTCE type.
        """
        # Convert based on data type
        if self._unix_time(item, param_or_arg):
            self._to_xtce_time(item, param_or_arg, parent, prefix)
            return
        if item.data_type in ["INT", "UINT"]:
            self._to_xtce_int(item, param_or_arg, parent, prefix)
        elif item.data_type == "FLOAT":
            self._to_xtce_float(item, param_or_arg, parent, prefix)
        elif item.data_type == "STRING":
            self._to_xtce_string(item, param_or_arg, parent, "String", prefix)
        elif item.data_type == "BLOCK":
            self._to_xtce_string(item, param_or_arg, parent, "Binary", prefix)
        elif item.data_type == "DERIVED":
            raise ValueError("DERIVED data type not supported in XTCE")

        # Handle arrays
        if item.array_size is not None:
            attrs = {"name": f"{prefix}{self.xtce_name(item.name)}_ArrayType"}
            if item.description:
                attrs["shortDescription"] = item.description
            attrs["arrayTypeRef"] = f"{prefix}{self.xtce_name(item.name)}_Type"
            # XTCE 1.2 replaced the numberOfDimensions attribute with a required
            # DimensionList
            array_type = etree.SubElement(
                parent,
                f"{{{self.XTCE_NAMESPACE}}}Array{param_or_arg}Type",
                attrib=attrs,
            )
            self._to_xtce_dimension_list(item, param_or_arg, array_type)

    def _to_xtce_int(self, item: Any, param_or_arg: str, parent: etree._Element, prefix: str = "") -> None:
        """Convert integer item to XTCE.

        Args:
            item: Packet item.
            param_or_arg: "Parameter" or "Argument".
            parent: Parent XML element.
            prefix: Prefix for the type name, the command name for arguments.
        """
        attrs = {"name": f"{prefix}{self.xtce_name(item.name)}_Type"}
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
                if state_value == "ANY":  # Skip special OpenC3 state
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
            self._to_xtce_conversion(item, param_or_arg, encoding_elem)

            # ToString and ValidRange come first: they're on IntegerDataType while
            # DefaultAlarm is on the extending Integer{Parameter,Argument}Type, and the
            # XSD requires the base type's elements before the extension's.
            self._to_xtce_number_format(item, param_or_arg, int_type)
            self._to_xtce_valid_range(item, param_or_arg, int_type)
            if param_or_arg == "Parameter":
                self._to_xtce_limits(item, int_type)

    def _to_xtce_float(self, item: Any, param_or_arg: str, parent: etree._Element, prefix: str = "") -> None:
        """Convert float item to XTCE.

        Args:
            item: Packet item.
            param_or_arg: "Parameter" or "Argument".
            parent: Parent XML element.
            prefix: Prefix for the type name, the command name for arguments.
        """
        attrs = {"name": f"{prefix}{self.xtce_name(item.name)}_Type", "sizeInBits": str(item.bit_size)}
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
        self._to_xtce_conversion(item, param_or_arg, encoding_elem)

        # ToString and ValidRange before DefaultAlarm, same base / extension ordering
        # as the int type
        self._to_xtce_number_format(item, param_or_arg, float_type)
        self._to_xtce_valid_range(item, param_or_arg, float_type)
        if param_or_arg == "Parameter":
            self._to_xtce_limits(item, float_type)

    def _to_xtce_time(self, item: Any, param_or_arg: str, parent: etree._Element, prefix: str = "") -> None:
        """Convert an item holding UNIX seconds, converted to a time, to an XTCE absolute time.

        Args:
            item: Packet item.
            param_or_arg: "Parameter" or "Argument".
            parent: Parent XML element.
            prefix: Prefix for the type name, the command name for arguments.
        """
        attrs = {"name": f"{prefix}{self.xtce_name(item.name)}_Type"}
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
        self, item: Any, param_or_arg: str, parent: etree._Element, string_or_binary: str, prefix: str = ""
    ) -> None:
        """Convert string/binary item to XTCE.

        Args:
            item: Packet item.
            param_or_arg: "Parameter" or "Argument".
            parent: Parent XML element.
            string_or_binary: "String" or "Binary".
            prefix: Prefix for the type name, the command name for arguments.
        """
        attrs = {"name": f"{prefix}{self.xtce_name(item.name)}_Type"}
        if string_or_binary == "String":
            attrs["characterWidth"] = "8"

        if item.default and item.array_size is None:
            try:
                default = item.default
                # A STRING default comes out of the config parser as str, a BLOCK
                # default as bytes / bytearray. Both are compared as bytes below.
                if isinstance(default, str):
                    default = default.encode("utf-8")
                if isinstance(default, bytes | bytearray):
                    if string_or_binary == "Binary":
                        # Binary initialValue is xs:hexBinary: raw hex digits, no 0x
                        # prefix. Upper case is hexBinary's canonical form and matches
                        # the Ruby converter.
                        attrs["initialValue"] = default.hex().upper()
                    elif all(32 <= b < 127 for b in default) and bytes(default[0:2]).upper() != b"0X":
                        # String initialValue is the value itself, unquoted
                        attrs["initialValue"] = default.decode("utf-8")
                    else:
                        # XML can't carry the non printable bytes of a string default, so
                        # COSMOS writes them as a 0x prefixed hex escape. A printable
                        # default that starts with 0x is escaped the same way, otherwise
                        # the importer reads it back as binary and "0xABCD" round trips
                        # as the bytes \xAB\xCD.
                        attrs["initialValue"] = "0x" + default.hex().upper()
                else:
                    attrs["initialValue"] = str(item.default)
            except Exception:
                pass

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
                variable_elem = etree.SubElement(
                    encoding_elem,
                    f"{{{self.XTCE_NAMESPACE}}}Variable",
                    attrib={"maxSizeInBits": str(self._variable_string_max_bits(item))},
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

    def _to_xtce_item(self, item: Any, param_or_arg: str, parent: etree._Element, prefix: str = "") -> None:
        """Create XTCE item reference.

        Args:
            item: Packet item.
            param_or_arg: "Parameter" or "Argument".
            parent: Parent XML element.
            prefix: Prefix of the item's type name, the command name for arguments.
        """
        type_ref = (
            f"{prefix}{self.xtce_name(item.name)}_ArrayType"
            if item.array_size is not None
            else f"{prefix}{self.xtce_name(item.name)}_Type"
        )
        element = etree.SubElement(
            parent,
            f"{{{self.XTCE_NAMESPACE}}}{param_or_arg}",
            attrib={"name": self.xtce_name(item.name), f"{param_or_arg.lower()}TypeRef": type_ref},
        )
        self._to_xtce_alias(item.name, element)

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
        context calibrators that compare the parameter's own raw value.

        Args:
            item: Packet item.
            param_or_arg: "Parameter" or "Argument".

        Returns:
            The PolynomialConversion or SegmentedPolynomialConversion, or None.
        """
        conversion = item.read_conversion or item.write_conversion
        if type(conversion) is PolynomialConversion:
            return conversion
        if (
            type(conversion) is SegmentedPolynomialConversion
            and param_or_arg == "Parameter"
            and item.read_conversion is conversion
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

    def _to_xtce_conversion(self, item: Any, param_or_arg: str, parent: etree._Element) -> None:
        """Add the item's calibrator to its DataEncoding.

        Args:
            item: Packet item.
            param_or_arg: "Parameter" or "Argument".
            parent: The DataEncoding element.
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
                        "parameterRef": self.xtce_name(item.name),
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
        alarm = etree.SubElement(parent, f"{{{self.XTCE_NAMESPACE}}}DefaultAlarm", attrib=self._alarm_attributes(item))
        alarm_list = etree.SubElement(alarm, f"{{{self.XTCE_NAMESPACE}}}EnumerationAlarmList")
        for state_name, color in item.state_colors.items():
            etree.SubElement(
                alarm_list,
                f"{{{self.XTCE_NAMESPACE}}}EnumerationAlarm",
                attrib={"alarmLevel": self.STATE_COLOR_ALARM_LEVELS[color], "enumerationLabel": state_name},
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

        Args:
            value: The parameter.

        Returns:
            The parameter as it goes in a configuration line.
        """
        value = str(value)
        if value and not re.search(r"[\s\"'#]", value):
            return value
        return f"'{value}'" if '"' in value else f'"{value}"'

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
                # The DEFAULT set is an XTCE alarm unless it has an operational (green) range
                if limits_set == "DEFAULT" and len(values) <= 4:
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
        if item.states and (item.hazardous or item.messages_disabled):
            for state_name, state_value in item.states.items():
                if item.hazardous and state_name in item.hazardous:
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
        dynamic = etree.SubElement(parent, f"{{{self.XTCE_NAMESPACE}}}DynamicValue")
        if param_or_arg == "Argument":
            etree.SubElement(
                dynamic,
                f"{{{self.XTCE_NAMESPACE}}}ArgumentInstanceRef",
                attrib={"argumentRef": self.xtce_name(variable["length_item_name"])},
            )
        else:
            etree.SubElement(
                dynamic,
                f"{{{self.XTCE_NAMESPACE}}}ParameterInstanceRef",
                attrib={"parameterRef": self.xtce_name(variable["length_item_name"])},
            )
        if slope != "1" or intercept != "0":
            etree.SubElement(
                dynamic,
                f"{{{self.XTCE_NAMESPACE}}}LinearAdjustment",
                attrib={"slope": slope, "intercept": intercept},
            )

    def _variable_string_max_bits(self, item: Any) -> int:
        """The most bits a variable sized string can have.

        Args:
            item: Packet item with a variable_bit_size.

        Returns:
            The size from the largest value its length item holds, or
            DYNAMIC_STRING_LEN if that isn't known.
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
            if length_item.data_type == "UINT":
                max_count = 2**length_item.bit_size - 1
            else:
                max_count = 2 ** (length_item.bit_size - 1) - 1
            bits = max_count * variable["length_bits_per_count"] + variable["length_value_bit_offset"]
            if 0 < bits <= self.XS_LONG_MAX:
                return bits
        return self.DYNAMIC_STRING_LEN
