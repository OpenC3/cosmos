---
title: XTCE Support
description: XTCE Command and Telemetry Definition Standard
sidebar_custom_props:
  myEmoji: 😵
---

COSMOS supports the [XTCE Command and Telemetry Definition Standard](https://www.omg.org/xtce/index.htm), an open standard for moving command and telemetry definitions between ground systems. COSMOS can run directly from an .xtce file, convert an .xtce file into COSMOS configuration files, and export COSMOS configuration files as XTCE.

COSMOS reads and writes the XTCE elements that describe packet layout, data encodings, calibrations, alarms and command significance. It is compliant with XTCE 1.3 except for the features listed under [What COSMOS Does Not Support](#what-cosmos-does-not-support).

## Using XTCE Files

### Running COSMOS from an .xtce File

A single .xtce file holding a target's command and telemetry definitions can replace the target's COSMOS command and telemetry definition files. Place the .xtce file in the target's `cmd_tlm` folder and COSMOS uses it.

### Converting an .xtce File to COSMOS Configuration

This command converts an .xtce file into COSMOS configuration files, written to a target folder in the output directory:

```
openc3.sh cli xtce_converter --import <xtce_filename> --output <output_dir>
```

Add `--validate` to check the file against the schema of the XTCE version it declares before importing it. The result is reported and the import goes ahead either way, because COSMOS accepts more than the schemas do. A file declaring XTCE 1.0 or 1.1 isn't validated.

### Converting COSMOS Configuration to XTCE

This command converts a plugin into .xtce files, one per target, written to a target folder in the output directory:

```
openc3.sh cli xtce_converter --plugin <plugin.gem> --output <output_dir>
```

Exported files are checked against the XTCE 1.3 schema, and an invalid file fails the export with a non-zero exit code. Pass `--no-validate` to write the files anyway.

Validation works offline, including on an air-gapped system. The OMG schemas ship in the gem (`data/xtce_schemas`). Exported files declare an omg.org URL in `schemaLocation` for other ground systems, but COSMOS never fetches it.

On Windows use `openc3.bat` in place of `openc3.sh`.

## XTCE Versions

COSMOS exports **XTCE 1.3** (namespace `http://www.omg.org/spec/XTCE/20250214`). The Ruby and Python exporters write the same version. COSMOS 7.6 and earlier exported XTCE 1.2 (namespace `http://www.omg.org/spec/XTCE/20180204`).

COSMOS imports files declaring XTCE 1.0, 1.1, 1.2 or 1.3. Where the versions differ, both spellings are accepted:

- An `ArrayArgumentRefEntry` may use `argumentRef` (1.2 and later) or `parameterRef` (1.0, 1.1, and COSMOS 7.3 and earlier).
- Byte order may be a `ByteOrderList` (1.0 and 1.1) or the `byteOrder` attribute (1.2 and later).
- A relative time argument type may be the 1.2 schema's misspelled `RelativeTimeAgumentType` or 1.3's `RelativeTimeArgumentType`.
- A string `initialValue` may be quoted (COSMOS 7.3 and earlier) or unquoted (the standard, and what COSMOS 7.4 and later write).

Files exported by COSMOS 7.6 and earlier import into this version. The reverse doesn't always work. An importer in COSMOS 7.6 or earlier doesn't know the 1.3 namespace. It mostly loads the file, but it ignores or misreads the features in [How COSMOS Maps to XTCE](#how-cosmos-maps-to-xtce) that this version added, such as a `ContextCalibratorList`, without an error. An importer in COSMOS 7.3 or earlier also expects `parameterRef` on an `ArrayArgumentRefEntry` and reads a binary `initialValue` as text unless it starts with `0x`.

## What COSMOS Does Not Support

An .xtce file that uses any of these features either fails to import or imports without them. COSMOS supports everything else in XTCE 1.3.

### The Import Fails

A file fails to import when it uses a feature that changes where items are or how their values are read, and COSMOS can't represent that feature. Without the feature, COSMOS would decode the values wrong and report no error. The error message names the element and where it is in the file.

| Feature                                       | XTCE                                                                                                                                                                                                                                                                  |
| --------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Integer encodings                             | `signMagnitude`, `onesComplement`, `BCD` and `packedBCD`. COSMOS reads `unsigned` and `twosComplement`.                                                                                                                                                               |
| Float encodings                               | `MILSTD_1750A`, `DEC`, `IBM`, `TI`, and IEEE floats other than 32 and 64 bits                                                                                                                                                                                         |
| String encodings                              | `UTF-16` and `UTF-32`                                                                                                                                                                                                                                                 |
| Bit and byte order                            | `bitOrder="leastSignificantBitFirst"`, and byte orders that are neither big nor little endian (`2,3,0,1`, for example)                                                                                                                                                |
| Strings                                       | `LeadingSize`, a `TerminationChar` other than `00`, and a string sized only by its termination character anywhere but the end of a container                                                                                                                          |
| Conditional entries                           | `IncludeCondition`                                                                                                                                                                                                                                                    |
| Other entry kinds                             | `IndirectParameterRefEntry`, `ParameterSegmentRefEntry`, `ContainerSegmentRefEntry` and `StreamSegmentEntry`                                                                                                                                                          |
| Entry locations                               | A location from a `DynamicValue` or `DiscreteLookupList`, `referenceLocation="nextEntry"`, a variable sized entry placed before an entry listed earlier in the `EntryList`, and an entry placed from the container start after a variable sized entry                 |
| Repeated entries                              | A `RepeatEntry` with an `Offset`, or on an array, a `FixedValueEntry` or a variable sized value                                                                                                                                                                       |
| Sizes and counts from another item            | A `DynamicValue` that references an item in another container or another instance of an item, that doesn't come to a whole number of bits, that comes from an enumerated item, or that uses the raw value (`useCalibratedValue="false"`) of an item with a conversion |
| Sizes and counts from a lookup                | `DiscreteLookupList`                                                                                                                                                                                                                                                  |
| Calibrators                                   | `MathOperationCalibrator`, and a `SplineCalibrator` of order 2 or more                                                                                                                                                                                                |
| Context calibrators                           | Any on an argument. On a parameter, any that doesn't compare the parameter's own raw value with `>=`, from the highest value to the lowest, with polynomial calibrators.                                                                                              |
| Types                                         | Aggregate types, arrays of arrays, and arrays whose indexes don't start at a fixed value                                                                                                                                                                              |
| Identifying containers                        | `BooleanExpression`, `NextContainer`, and a `Comparison` other than `==`                                                                                                                                                                                              |
| Base types                                    | A `baseType` defined after the types that extend it, and a qualified `baseType` (`/ROOT/BASE_Type`) when more than one type in the file has its name                                                                                                                  |
| Fixed values                                  | A `FixedValueEntry` whose `binaryValue` has fewer bits than its `sizeInBits`                                                                                                                                                                                          |
| [COSMOS AncillaryData](#cosmos-ancillarydata) | A keyword other than the ones listed there                                                                                                                                                                                                                            |

### The Feature Is Skipped With a Warning

COSMOS has nothing to put these features in. None of them changes how an item's raw value is read, so COSMOS skips each one and its contents, and reports a warning the first time it finds it.

- Command and telemetry behavior: `ContextAlarmList`, `ContextSignificanceList`, `TransmissionConstraintList`, `Interlock`, `VerifierSet`, `ParameterToSetList`, `ParametersToSuspendAlarmsOnSet`, `ValidityCondition` and `SizeRangeInCharacters`
- Other sets: `CommandContainerSet`, `BlockMetaCommand`, `AlgorithmSet`, `StreamSet`, `ServiceSet`, `MessageSet`, `FromBinaryTransformAlgorithm` and `ToBinaryTransformAlgorithm`
- Alarms other than static ranges and enumeration alarms: `AlarmConditions`, `CustomAlarm`, `ChangeAlarmRanges`, `AlarmMultiRanges`, `StringAlarmList`, `BinaryAlarm`, `BooleanAlarm` and `AlarmList`, plus a `minConformance` other than 1 and `rangeForm="inside"`
- `ErrorDetectCorrect` on a data encoding, where the value is read as an integer, or on a container's `BinaryEncoding`, as XTCE 1.3 prefers: the check isn't calculated
- `consequenceLevel` `user1` and `user2`
- A `NumberFormat` that has no COSMOS format string, such as one with `showThousandsGrouping` or a line break in a prefix or suffix

COSMOS reads these features differently from XTCE, and it warns when it does:

- **Alarm levels.** COSMOS has yellow and red limits where XTCE has five levels. A `WarningRange` is yellow and a `CriticalRange` red. When either is missing, a `WatchRange` stands in for yellow and a `DistressRange` or `SevereRange` for red. In an enumeration alarm, `watch` is yellow and `distress` and `severe` are red.
- **Multi-dimensional arrays.** A fixed size multi-dimensional array is read as one array of all its elements.
- **Enumeration ranges.** An `Enumeration` with a `maxValue` becomes a state with only its `value`.
- **Absolute times COSMOS can't show as times.** COSMOS reads an absolute time as a time only for telemetry in seconds since the UNIX epoch with no calibrator, scale or offset. Any other absolute time, including every absolute time argument, is read as a number of its units since its epoch.

### Imported Without a Warning

- `Header`, `DefaultRateInStream`, `RateInStreamSet`, and a container's `BinaryEncoding`. A container-level `ErrorDetectCorrect` in it is skipped with a warning.
- An `Alias`, except one in the `COSMOS` namespace on a `Parameter` or `Argument` (see [Item Name Round Trip](#item-name-round-trip))
- `AncillaryData` with a name other than `COSMOS` or `ALLOW_SHORT`

Each `SpaceSystem` is a target. The root `SpaceSystem`'s packets get the name of the target the file is loaded for, and the packets in a nested `SpaceSystem` get that `SpaceSystem`'s name as their target, so one file can define packets for several targets.

### Exporting

COSMOS writes everything it can as XTCE, and writes what XTCE can't hold as [COSMOS AncillaryData](#cosmos-ancillarydata). These COSMOS features have no XTCE form:

- **Code.** XTCE can't hold Ruby or Python code. `DERIVED` items are written as XML comments, and conversions other than polynomials, segmented polynomials and UNIX times aren't exported. Processors and limits responses aren't exported either.
- **Non-binary items.** `BOOL`, `OBJECT`, `ARRAY` and `ANY` items are read by accessors like JSON and CBOR, and have no binary encoding. They are left out, with an XML comment where they were. XTCE can't identify a packet by one, so a packet with one as an ID item fails the export.
- **Ranges.** XTCE gives enumerated arguments no valid range, so they import with the full range of their encoding. XTCE integer ranges are 64 bit signed values, so a range outside that, like the full range of a 64 bit `UINT`, isn't exported. A 64 bit default above 9223372036854775807 isn't written to the integer type's `initialValue` either. Both exporters write a command argument's default to the `Argument`'s `initialValue`, which XTCE 1.3 types as a string, so a large default is kept there.
- **Fixed-size command arrays.** The command entry references the whole array with `ArgumentRefEntry`; its argument type carries the dimensions. Variable-length command arrays and telemetry arrays still carry dimensions on the entry.
- **Shared names.** Telemetry items with the same name in different packets of a target share one XTCE parameter when they are defined the same way. When they aren't, for example a variable sized item whose size comes from a different length item in each packet, each definition gets its own parameter (see [Item Name Round Trip](#item-name-round-trip)). Each command has its own argument types. In a Ruby export, commands whose ID items have the same name and encoding share one parameter, whose valid range covers every command's ID value. An ID item with a different size, type, byte order, states or conversion gets its own parameter. The Python exporter writes each command's ID items as its own arguments, with their values in `ArgumentAssignment` elements.

## How COSMOS Maps to XTCE

| COSMOS                                          | XTCE                                                                                                                                                                                                                                                                                                                       |
| ----------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `INT`, `UINT`, `FLOAT`, `STRING`, `BLOCK`       | `Integer`, `Float`, `String` and `Binary` parameter and argument types                                                                                                                                                                                                                                                     |
| `STATE`                                         | `Enumerated` types. `Boolean` types import as states.                                                                                                                                                                                                                                                                      |
| `STATE` colors                                  | `EnumerationAlarm`: `GREEN` is `normal`, `YELLOW` is `warning` and `RED` is `critical`. An `ANY` state has no enumeration, so it and its color are COSMOS AncillaryData.                                                                                                                                                   |
| Arrays                                          | `Array` types with one `Dimension`                                                                                                                                                                                                                                                                                         |
| `VARIABLE_BIT_SIZE`                             | A `DynamicValue` from the length item: the `Variable` size of a string, the `SizeInBits` of binary data, and the `EndingIndex` of an array. A `RepeatEntry` count imports as one too. A `LinearAdjustment` with a nonzero `intercept` imports as a bit offset.                                                             |
| Item locations                                  | `LocationInContainerInBits` from the container start, the container end or the previous entry. COSMOS moves the items after a variable sized item by its size, so those are exported from the previous entry.                                                                                                              |
| `UNITS`                                         | `UnitSet`                                                                                                                                                                                                                                                                                                                  |
| `POLY_READ_CONVERSION`, `POLY_WRITE_CONVERSION` | `PolynomialCalibrator`                                                                                                                                                                                                                                                                                                     |
| `SEG_POLY_READ_CONVERSION`                      | A `DefaultCalibrator` with the lowest segment, and a `ContextCalibratorList` that compares the parameter's own raw value. Segments with the same lower bound are COSMOS AncillaryData instead, since XTCE can't say which one applies. A `SplineCalibrator` of order 0 or 1 imports as one.                                |
| `UnixTimeConversion` of the item's own value    | `AbsoluteTime` type with the UNIX epoch and seconds                                                                                                                                                                                                                                                                        |
| Time units                                      | An `AbsoluteTime` or `RelativeTime` type imports with its `Encoding` units, and with its `scale` and `offset` as a polynomial conversion. An argument's range and default are then times. An argument fails to import when its `scale` is 0, or when it has a calibrator and a `scale` or `offset` other than the default. |
| `FORMAT_STRING`                                 | `ToString` with a `NumberFormat`                                                                                                                                                                                                                                                                                           |
| `LIMITS DEFAULT`                                | `DefaultAlarm` with `StaticAlarmRanges`. The persistence is `minViolations`, and `DISABLED` is `disabled="true"`.                                                                                                                                                                                                          |
| Minimum, maximum and default                    | `ValidRange` and `initialValue`. An `Argument`'s `initialValue` overrides its type's.                                                                                                                                                                                                                                      |
| `ID_ITEM`, `ID_PARAMETER`                       | `RestrictionCriteria` comparisons. `ArgumentAssignment` imports too.                                                                                                                                                                                                                                                       |
| Fixed values                                    | A `FixedValueEntry` imports as an item whose range and default are its value                                                                                                                                                                                                                                               |
| `HAZARDOUS`                                     | `DefaultSignificance` `critical`, with the description as `reasonForWarning`. `forbidden` imports as hazardous too.                                                                                                                                                                                                        |
| `RESTRICTED`                                    | `DefaultSignificance` `vital`                                                                                                                                                                                                                                                                                              |
| `ALLOW_SHORT`                                   | `AncillaryData` named `ALLOW_SHORT` on the container                                                                                                                                                                                                                                                                       |
| Type inheritance                                | `baseType` imports                                                                                                                                                                                                                                                                                                         |

### COSMOS AncillaryData

COSMOS item settings that XTCE has no element for are exported as `AncillaryData` named `COSMOS` on the item's type. Each one holds a COSMOS keyword line, and the COSMOS importer applies it as if it were in a COSMOS definition file:

```xml
<xtce:IntegerParameterType name="TEMP_Type" signed="false">
  <xtce:AncillaryDataSet>
    <xtce:AncillaryData name="COSMOS">LIMITS COLD 3 ENABLED 0.0 5.0 50.0 60.0</xtce:AncillaryData>
  </xtce:AncillaryDataSet>
  ...
</xtce:IntegerParameterType>
<xtce:EnumeratedArgumentType name="THRUST_FIRE_Type">
  <xtce:AncillaryDataSet>
    <xtce:AncillaryData name="COSMOS">STATE FIRE 1 HAZARDOUS "Fires the thruster"</xtce:AncillaryData>
  </xtce:AncillaryDataSet>
  ...
</xtce:EnumeratedArgumentType>
```

COSMOS writes these settings this way:

- `LIMITS` for limits sets other than `DEFAULT`, for a `DEFAULT` set with an operational (green) range, and for a `DEFAULT` set on a type with no `DefaultAlarm`, such as an absolute time
- `FORMAT_STRING` when no `NumberFormat` gives the same format string
- `SEG_POLY_WRITE_CONVERSION`, and `SEG_POLY_READ_CONVERSION` on arguments, command ID items and enumerated types, and for segments with the same lower bound
- `STATE` lines for `HAZARDOUS` and `DISABLE_MESSAGES` states, and for `ANY` states with their color

A parameter holding both quote characters is written in double quotes, with each double quote and backslash in it escaped by a backslash.

The importer accepts only these keywords: `LIMITS`, `FORMAT_STRING`, `SEG_POLY_READ_CONVERSION`, `SEG_POLY_WRITE_CONVERSION` and `STATE`. They load no code, so importing an .xtce file can't run code. Any other keyword fails the import. Other ground systems ignore `AncillaryData`.

### Item Name Round Trip

XTCE doesn't allow some characters that COSMOS allows in an item name: `/`, `.`, `[`, `]`, `:`, space and tab. The exporter replaces them with `_`. When the Ruby exporter writes a command ID item as a parameter whose name a telemetry parameter already has, it prefixes the name with `CMD_`. A command ID item named `ID` stays `ID` unless telemetry also has an `ID`. When two different items would still get the same name, like `A.B` and `A_B`, or two telemetry items named `DATA` that are defined differently, the one whose name had to change, or else the second one, gets a numbered name such as `A_B_2` or `DATA_2`. Whenever the exporter writes a different name, it records the original in an `Alias` in the `COSMOS` namespace, and the importer restores it. So `CMD_ID` comes back as `ID`, and `CMD_0__ATTRIBUTES_ID` as `CMD[0].ATTRIBUTES/ID`.

Packet names are changed the same way, so `TLM:PKT` and `TLM_PKT` are written as `TLM_PKT_2` and `TLM_PKT`. COSMOS writes aliases on `SequenceContainer`, `MetaCommand` and `SpaceSystem`, but the importer doesn't restore them, because a packet is registered under its name as soon as it is created. So `TLM:PKT` comes back as `TLM_PKT_2`.

### How Packets Are Structured on Export

A packet with ID items is exported as a pair of containers: an abstract container holding the entries, and a concrete container that inherits from it and adds the ID comparisons. The comparisons have to be in a `RestrictionCriteria`, which only exists on a `BaseContainer`, so the concrete container needs something to inherit from.

- Telemetry: `<SequenceContainer name="PKT_Base" abstract="true">` with the `EntryList`, then `<SequenceContainer name="PKT">` with a `BaseContainer` referencing `PKT_Base` and the `RestrictionCriteria` inside it.
- Commands: `<MetaCommand name="CMD_Base" abstract="true">` with the `ArgumentList` and a `CommandContainer` named `CMD_CommandsBase`, then `<MetaCommand name="CMD">` with a `BaseMetaCommand` and a `CommandContainer` whose `BaseContainer` holds the `RestrictionCriteria`. The Python exporter gives the command ID values as an `ArgumentAssignmentList` on the `BaseMetaCommand` instead.

A packet with no ID items is a single container holding its entries.

Each `Comparison` holds the raw ID value. When the ID item has states, the `Comparison` also has `useCalibratedValue="false"`, because otherwise XTCE reads the value as an enumeration label. On import, a `Comparison` on an enumerated parameter may give the label (the XTCE default) or, with `useCalibratedValue="false"`, the raw value. A value that isn't a label is read as a raw value, so files from earlier COSMOS versions still import.

If you need a feature COSMOS doesn't support, please open an issue on GitHub.
