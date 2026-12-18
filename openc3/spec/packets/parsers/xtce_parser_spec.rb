# encoding: ascii-8bit

# Copyright 2022 Ball Aerospace & Technologies Corp.
# All Rights Reserved.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
# See LICENSE.md for more details.

# Modified by OpenC3, Inc.
# All changes Copyright 2026, OpenC3, Inc.
# All Rights Reserved
#
# This file may also be used under the terms of a commercial license
# if purchased from OpenC3, Inc.

require 'spec_helper'
require 'openc3'
require 'openc3/packets/packet_config'
require 'tempfile'

XTCE_START = <<~END
  <?xml version="1.0" encoding="UTF-8"?>
  <xtce:SpaceSystem xmlns:xtce="http://www.omg.org/space/xtce" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" name="INST" xsi:schemaLocation="http://www.omg.org/space/xtce http://www.omg.org/spec/XTCE/20061101/06-11-06.xsd">
    <xtce:TelemetryMetaData>
      <xtce:ParameterTypeSet>
        <xtce:IntegerParameterType name="A_Type" shortDescription="A" signed="false">
          <xtce:UnitSet/>
END
XTCE_END = <<~END
        </xtce:IntegerParameterType>
      </xtce:ParameterTypeSet>
      <xtce:ParameterSet>
        <xtce:Parameter name="A" parameterTypeRef="A_Type">
          <xtce:UnitSet/>
        </xtce:Parameter>
      </xtce:ParameterSet>
      <xtce:ContainerSet>
        <xtce:SequenceContainer name="B_Base" abstract="true">
          <xtce:EntryList>
            <xtce:ParameterRefEntry parameterRef="A"/>
          </xtce:EntryList>
        </xtce:SequenceContainer>
        <xtce:SequenceContainer name="B" shortDescription="B">
          <xtce:EntryList/>
          <xtce:BaseContainer containerRef="B_Base">
          </xtce:BaseContainer>
        </xtce:SequenceContainer>
      </xtce:ContainerSet>
    </xtce:TelemetryMetaData>
  </xtce:SpaceSystem>
END

module OpenC3
  describe XtceParser do
    before(:all) do
      setup_system()
    end

    def xml_file(target)
      tf = Tempfile.new(['unittest', '.xtce'])
      tf.puts '<?xml version="1.0" encoding="UTF-8"?>'
      tf.puts "<xtce:SpaceSystem xmlns:xtce=\"http://www.omg.org/space/xtce\" xmlns:xsi=\"http://www.w3.org/2001/XMLSchema-instance\" name=\"#{target}\" xsi:schemaLocation=\"http://www.omg.org/space/xtce http://www.omg.org/spec/XTCE/20061101/06-11-06.xsd\">"
      yield tf
      tf.puts '</xtce:SpaceSystem>'
      tf.close
      tf
    end

    def telemetry_file(target)
      file = xml_file(target) do |tf|
        tf.puts '  <xtce:TelemetryMetaData>'
        yield tf
        tf.puts '  </xtce:TelemetryMetaData>'
      end
      file
    end

    def add_tlm_packet_item(tf, packet, item)
      tf.puts "<xtce:ParameterTypeSet>"
      tf.puts "  <xtce:IntegerParameterType name=\"#{item}_Type\" shortDescription=\"#{item} Description\" signed=\"false\">"
      tf.puts "    <xtce:IntegerDataEncoding sizeInBits=\"8\" encoding=\"unsigned\"/>"
      yield tf
      tf.puts "  </xtce:IntegerParameterType>"
      tf.puts "</xtce:ParameterTypeSet>"
      tf.puts "<xtce:ParameterSet>"
      tf.puts "  <xtce:Parameter name=\"#{item}\" parameterTypeRef=\"#{item}_Type\"/>"
      tf.puts "</xtce:ParameterSet>"
      tf.puts "<xtce:ContainerSet>"
      tf.puts "  <xtce:SequenceContainer name=\"#{packet}_Base\" abstract=\"true\">"
      tf.puts "    <xtce:EntryList>"
      tf.puts "      <xtce:ParameterRefEntry parameterRef=\"#{item}\"/>"
      tf.puts "    </xtce:EntryList>"
      tf.puts "  </xtce:SequenceContainer>"
      tf.puts "  <xtce:SequenceContainer name=\"#{packet}\" shortDescription=\"Telemetry\">"
      tf.puts "    <xtce:EntryList/>"
      tf.puts "    <xtce:BaseContainer containerRef=\"#{packet}_Base\"/>"
      tf.puts "  </xtce:SequenceContainer>"
      tf.puts "  <xtce:SequenceContainer name=\"#{packet}_BY_REF\" shortDescription=\"Telemetry\">"
      tf.puts "    <xtce:ContainerRefEntry containerRef=\"#{packet}_Base\"/>"
      tf.puts "  </xtce:SequenceContainer>"
      tf.puts "</xtce:ContainerSet>"
    end

    def command_file(target)
      file = xml_file(target) do |tf|
        tf.puts '  <xtce:CommandMetaData>'
        yield tf
        tf.puts '  </xtce:CommandMetaData>'
      end
      file
    end

    def add_cmd_packet_item(tf, packet, item)
      tf.puts "<xtce:ArgumentTypeSet>"
      tf.puts "  <xtce:IntegerArgumentType name=\"#{item}_Type\" initialValue=\"0\" shortDescription=\"#{item} description\" signed=\"false\">"
      tf.puts "    <xtce:ByteOrderList>"
      tf.puts "      <xtce:Byte byteSignificance=\"0\"/>"
      tf.puts "      <xtce:Byte byteSignificance=\"1\"/>"
      tf.puts "    </xtce:ByteOrderList>"
      tf.puts "    <xtce:UnitSet/>"
      tf.puts "    <xtce:IntegerDataEncoding sizeInBits=\"16\" encoding=\"unsigned\"/>"
      tf.puts "    <xtce:ValidRange minInclusive=\"0\" maxInclusive=\"0\"/>"
      tf.puts "  </xtce:IntegerArgumentType>"
      tf.puts "</xtce:ArgumentTypeSet>"
      tf.puts "<xtce:MetaCommandSet>"
      tf.puts "  <xtce:MetaCommand name=\"#{packet}_Base\" abstract=\"true\">"
      tf.puts "    <xtce:ArgumentList>"
      tf.puts "      <xtce:Argument name=\"#{item}\" argumentTypeRef=\"#{item}_Type\"/>"
      tf.puts "    </xtce:ArgumentList>"
      tf.puts "    <xtce:CommandContainer name=\"#{packet}_CommandContainer\">"
      tf.puts "      <xtce:EntryList>"
      tf.puts "        <xtce:ArgumentRefEntry argumentRef=\"#{item}\"/>"
      tf.puts "      </xtce:EntryList>"
      tf.puts "    </xtce:CommandContainer>"
      tf.puts "  </xtce:MetaCommand>"
      tf.puts "  <xtce:MetaCommand name=\"#{packet}\" shortDescription=\"#{packet} description\">"
      tf.puts "    <xtce:BaseMetaCommand metaCommandRef=\"#{packet}_Base\"/>"
      tf.puts "  </xtce:MetaCommand>"
      tf.puts "</xtce:MetaCommandSet>"
    end

    describe "process_file" do
      before(:each) do
        @pc = PacketConfig.new
      end

      it "processes xtce telemetry" do
        tf = Tempfile.new(['unittest', '.xtce'])
        tf.puts XTCE_START
        tf.puts '<xtce:IntegerDataEncoding sizeInBits="32" encoding="unsigned"/>'
        tf.puts XTCE_END
        tf.close

        @pc.process_file(tf.path, 'TEST')
        packet = @pc.telemetry['TEST']['B']
        expect(packet).to_not be_nil
        expect(packet.get_item('A').endianness).to eql :BIG_ENDIAN
        tf.unlink
      end

      it "processes xtce commands" do
        tf = command_file("TGT") do |file|
          add_cmd_packet_item(file, "PKT", "PARAM1")
        end

        @pc.process_file(tf.path, 'TGT')
        packet = @pc.commands['TGT']['PKT']
        expect(packet).to_not be_nil
        expect(packet.get_item('PARAM1').bit_offset).to eql 0
        expect(packet.get_item('PARAM1').bit_size).to eql 16
        expect(packet.get_item('PARAM1').data_type).to eql :UINT
        expect(packet.get_item('PARAM1').endianness).to eql :LITTLE_ENDIAN
        tf.unlink
      end

      context "with an array argument" do
        # XTCE 1.2 requires argumentRef on ArrayArgumentRefEntry, but XTCE 1.0/1.1 and
        # files exported by prior COSMOS versions used parameterRef, so both must import.
        def array_cmd_file(ref_name, ref_value = "CMD_ARRAY")
          command_file("TGT") do |tf|
            tf.puts "<xtce:ArgumentTypeSet>"
            tf.puts "  <xtce:FloatArgumentType name=\"CMD_ARRAY_Type\" sizeInBits=\"64\">"
            tf.puts "    <xtce:UnitSet/>"
            tf.puts "    <xtce:FloatDataEncoding sizeInBits=\"64\" encoding=\"IEEE754_1985\"/>"
            tf.puts "  </xtce:FloatArgumentType>"
            tf.puts "  <xtce:ArrayArgumentType name=\"CMD_ARRAY_ArrayType\" arrayTypeRef=\"CMD_ARRAY_Type\">"
            tf.puts "    <xtce:DimensionList>"
            tf.puts "      <xtce:Dimension>"
            tf.puts "        <xtce:StartingIndex><xtce:FixedValue>0</xtce:FixedValue></xtce:StartingIndex>"
            tf.puts "        <xtce:EndingIndex><xtce:FixedValue>0</xtce:FixedValue></xtce:EndingIndex>"
            tf.puts "      </xtce:Dimension>"
            tf.puts "    </xtce:DimensionList>"
            tf.puts "  </xtce:ArrayArgumentType>"
            tf.puts "</xtce:ArgumentTypeSet>"
            tf.puts "<xtce:MetaCommandSet>"
            tf.puts "  <xtce:MetaCommand name=\"PKT_Base\" abstract=\"true\">"
            tf.puts "    <xtce:ArgumentList>"
            tf.puts "      <xtce:Argument name=\"CMD_ARRAY\" argumentTypeRef=\"CMD_ARRAY_ArrayType\"/>"
            tf.puts "    </xtce:ArgumentList>"
            tf.puts "    <xtce:CommandContainer name=\"PKT_CommandContainer\">"
            tf.puts "      <xtce:EntryList>"
            tf.puts "        <xtce:ArrayArgumentRefEntry #{ref_name}=\"#{ref_value}\">"
            tf.puts "          <xtce:DimensionList>"
            tf.puts "            <xtce:Dimension>"
            tf.puts "              <xtce:StartingIndex><xtce:FixedValue>0</xtce:FixedValue></xtce:StartingIndex>"
            tf.puts "              <xtce:EndingIndex><xtce:FixedValue>9</xtce:FixedValue></xtce:EndingIndex>"
            tf.puts "            </xtce:Dimension>"
            tf.puts "          </xtce:DimensionList>"
            tf.puts "        </xtce:ArrayArgumentRefEntry>"
            tf.puts "      </xtce:EntryList>"
            tf.puts "    </xtce:CommandContainer>"
            tf.puts "  </xtce:MetaCommand>"
            tf.puts "  <xtce:MetaCommand name=\"PKT\" shortDescription=\"PKT description\">"
            tf.puts "    <xtce:BaseMetaCommand metaCommandRef=\"PKT_Base\"/>"
            tf.puts "  </xtce:MetaCommand>"
            tf.puts "</xtce:MetaCommandSet>"
          end
        end

        it "processes argumentRef" do
          tf = array_cmd_file("argumentRef")
          @pc.process_file(tf.path, 'TGT')
          item = @pc.commands['TGT']['PKT'].get_item('CMD_ARRAY')
          expect(item.data_type).to eql :FLOAT
          expect(item.bit_size).to eql 64
          expect(item.array_size).to eql 640
          tf.unlink
        end

        it "processes parameterRef exported by older versions" do
          tf = array_cmd_file("parameterRef")
          @pc.process_file(tf.path, 'TGT')
          item = @pc.commands['TGT']['PKT'].get_item('CMD_ARRAY')
          expect(item.data_type).to eql :FLOAT
          expect(item.bit_size).to eql 64
          expect(item.array_size).to eql 640
          tf.unlink
        end

        it "complains about an unknown argumentRef" do
          tf = array_cmd_file("argumentRef", "NOPE")
          expect { @pc.process_file(tf.path, 'TGT') }.to raise_error(/argumentRef NOPE not found/)
          tf.unlink
        end

        it "complains about an unknown parameterRef" do
          tf = array_cmd_file("parameterRef", "NOPE")
          expect { @pc.process_file(tf.path, 'TGT') }.to raise_error(/parameterRef NOPE not found/)
          tf.unlink
        end
      end

      context "with string and binary argument defaults" do
        # Defaults are only assigned for commands (set_min_max_default returns early
        # for telemetry), so these all use command arguments.
        def string_arg_type(tf, name, initial_value = nil)
          attrs = "name=\"#{name}_Type\" characterWidth=\"8\""
          attrs += " initialValue=#{initial_value.encode(xml: :attr)}" if initial_value
          tf.puts "  <xtce:StringArgumentType #{attrs}>"
          tf.puts "    <xtce:UnitSet/>"
          tf.puts "    <xtce:StringDataEncoding encoding=\"UTF-8\">"
          tf.puts "      <xtce:SizeInBits><xtce:Fixed><xtce:FixedValue>40</xtce:FixedValue></xtce:Fixed></xtce:SizeInBits>"
          tf.puts "    </xtce:StringDataEncoding>"
          tf.puts "  </xtce:StringArgumentType>"
        end

        it "processes quoted, unquoted, hex, missing and array initial values" do
          names = ["QUOTED", "UNQUOTED", "HEX", "EMPTY"]
          tf = command_file("TGT") do |file|
            file.puts "<xtce:ArgumentTypeSet>"
            string_arg_type(file, "QUOTED", '"HELLO"')
            string_arg_type(file, "UNQUOTED", 'WORLD')
            string_arg_type(file, "HEX", '0xDEAD')
            string_arg_type(file, "EMPTY")
            string_arg_type(file, "ARRAY")
            file.puts "  <xtce:ArrayArgumentType name=\"ARRAY_ArrayType\" arrayTypeRef=\"ARRAY_Type\">"
            file.puts "    <xtce:DimensionList>"
            file.puts "      <xtce:Dimension>"
            file.puts "        <xtce:StartingIndex><xtce:FixedValue>0</xtce:FixedValue></xtce:StartingIndex>"
            file.puts "        <xtce:EndingIndex><xtce:FixedValue>0</xtce:FixedValue></xtce:EndingIndex>"
            file.puts "      </xtce:Dimension>"
            file.puts "    </xtce:DimensionList>"
            file.puts "  </xtce:ArrayArgumentType>"
            file.puts "</xtce:ArgumentTypeSet>"
            file.puts "<xtce:MetaCommandSet>"
            file.puts "  <xtce:MetaCommand name=\"PKT_Base\" abstract=\"true\">"
            file.puts "    <xtce:ArgumentList>"
            names.each do |name|
              file.puts "      <xtce:Argument name=\"#{name}\" argumentTypeRef=\"#{name}_Type\"/>"
            end
            file.puts "      <xtce:Argument name=\"ARRAY\" argumentTypeRef=\"ARRAY_ArrayType\"/>"
            file.puts "    </xtce:ArgumentList>"
            file.puts "    <xtce:CommandContainer name=\"PKT_CommandContainer\">"
            file.puts "      <xtce:EntryList>"
            names.each do |name|
              file.puts "        <xtce:ArgumentRefEntry argumentRef=\"#{name}\"/>"
            end
            file.puts "        <xtce:ArrayArgumentRefEntry argumentRef=\"ARRAY\">"
            file.puts "          <xtce:DimensionList>"
            file.puts "            <xtce:Dimension>"
            file.puts "              <xtce:StartingIndex><xtce:FixedValue>0</xtce:FixedValue></xtce:StartingIndex>"
            file.puts "              <xtce:EndingIndex><xtce:FixedValue>1</xtce:FixedValue></xtce:EndingIndex>"
            file.puts "            </xtce:Dimension>"
            file.puts "          </xtce:DimensionList>"
            file.puts "        </xtce:ArrayArgumentRefEntry>"
            file.puts "      </xtce:EntryList>"
            file.puts "    </xtce:CommandContainer>"
            file.puts "  </xtce:MetaCommand>"
            file.puts "  <xtce:MetaCommand name=\"PKT\" shortDescription=\"PKT description\">"
            file.puts "    <xtce:BaseMetaCommand metaCommandRef=\"PKT_Base\"/>"
            file.puts "  </xtce:MetaCommand>"
            file.puts "</xtce:MetaCommandSet>"
          end

          @pc.process_file(tf.path, 'TGT')
          packet = @pc.commands['TGT']['PKT']
          expect(packet.get_item('QUOTED').default).to eql "HELLO"
          expect(packet.get_item('UNQUOTED').default).to eql "WORLD"
          expect(packet.get_item('HEX').default).to eql "\xDE\xAD"
          expect(packet.get_item('EMPTY').default).to eql ""
          expect(packet.get_item('ARRAY').default).to eql []
          tf.unlink
        end

        it "restores the item name from a COSMOS alias" do
          # COSMOS writes an alias whenever it has to change a name to get valid XTCE:
          # characters XTCE forbids, or the CMD_ prefix on a command ID parameter that
          # shares its name with a telemetry parameter. Both must survive a round trip.
          tf = command_file("TGT") do |file|
            file.puts "<xtce:ParameterTypeSet>"
            file.puts "  <xtce:IntegerParameterType name=\"CMD_ID_Type\" signed=\"false\">"
            file.puts "    <xtce:UnitSet/>"
            file.puts "    <xtce:IntegerDataEncoding sizeInBits=\"16\" encoding=\"unsigned\"/>"
            file.puts "  </xtce:IntegerParameterType>"
            file.puts "</xtce:ParameterTypeSet>"
            file.puts "<xtce:ParameterSet>"
            file.puts "  <xtce:Parameter name=\"CMD_ID\" parameterTypeRef=\"CMD_ID_Type\">"
            file.puts "    <xtce:AliasSet>"
            file.puts "      <xtce:Alias nameSpace=\"COSMOS\" alias=\"ID\"/>"
            file.puts "    </xtce:AliasSet>"
            file.puts "  </xtce:Parameter>"
            file.puts "</xtce:ParameterSet>"
            file.puts "<xtce:ArgumentTypeSet>"
            file.puts "  <xtce:IntegerArgumentType name=\"MANGLED_Type\" signed=\"false\">"
            file.puts "    <xtce:UnitSet/>"
            file.puts "    <xtce:IntegerDataEncoding sizeInBits=\"16\" encoding=\"unsigned\"/>"
            file.puts "  </xtce:IntegerArgumentType>"
            file.puts "</xtce:ArgumentTypeSet>"
            file.puts "<xtce:MetaCommandSet>"
            file.puts "  <xtce:MetaCommand name=\"PKT\">"
            file.puts "    <xtce:ArgumentList>"
            file.puts "      <xtce:Argument name=\"MANGLED\" argumentTypeRef=\"MANGLED_Type\">"
            file.puts "        <xtce:AliasSet>"
            file.puts "          <xtce:Alias nameSpace=\"COSMOS\" alias=\"ARG[0].VALUE\"/>"
            file.puts "        </xtce:AliasSet>"
            file.puts "      </xtce:Argument>"
            file.puts "    </xtce:ArgumentList>"
            file.puts "    <xtce:CommandContainer name=\"PKT_CommandContainer\">"
            file.puts "      <xtce:EntryList>"
            file.puts "        <xtce:ParameterRefEntry parameterRef=\"CMD_ID\"/>"
            file.puts "        <xtce:ArgumentRefEntry argumentRef=\"MANGLED\"/>"
            file.puts "      </xtce:EntryList>"
            file.puts "      <xtce:BaseContainer containerRef=\"PKT_CommandContainer\">"
            file.puts "        <xtce:RestrictionCriteria>"
            file.puts "          <xtce:ComparisonList>"
            # The comparison uses the XTCE name, not the alias
            file.puts "            <xtce:Comparison parameterRef=\"CMD_ID\" value=\"5\"/>"
            file.puts "          </xtce:ComparisonList>"
            file.puts "        </xtce:RestrictionCriteria>"
            file.puts "      </xtce:BaseContainer>"
            file.puts "    </xtce:CommandContainer>"
            file.puts "  </xtce:MetaCommand>"
            file.puts "</xtce:MetaCommandSet>"
          end

          @pc.process_file(tf.path, 'TGT')
          packet = @pc.commands['TGT']['PKT']
          expect(packet.sorted_items.map(&:name)).to include("ID", "ARG[0].VALUE")
          expect(packet.sorted_items.map(&:name)).to_not include("CMD_ID", "MANGLED")
          # The ID value from the Comparison lands on the renamed item
          expect(packet.get_item("ID").id_value).to eql 5
          tf.unlink
        end

        it "keeps the XTCE name when an alias is from another namespace" do
          tf = command_file("TGT") do |file|
            file.puts "<xtce:ArgumentTypeSet>"
            file.puts "  <xtce:IntegerArgumentType name=\"ARG_Type\" signed=\"false\">"
            file.puts "    <xtce:UnitSet/>"
            file.puts "    <xtce:IntegerDataEncoding sizeInBits=\"16\" encoding=\"unsigned\"/>"
            file.puts "  </xtce:IntegerArgumentType>"
            file.puts "</xtce:ArgumentTypeSet>"
            file.puts "<xtce:MetaCommandSet>"
            file.puts "  <xtce:MetaCommand name=\"PKT\">"
            file.puts "    <xtce:ArgumentList>"
            file.puts "      <xtce:Argument name=\"ARG\" argumentTypeRef=\"ARG_Type\">"
            file.puts "        <xtce:AliasSet>"
            file.puts "          <xtce:Alias nameSpace=\"SOMEONE_ELSE\" alias=\"THEIR_NAME\"/>"
            file.puts "        </xtce:AliasSet>"
            file.puts "      </xtce:Argument>"
            file.puts "    </xtce:ArgumentList>"
            file.puts "    <xtce:CommandContainer name=\"PKT_CommandContainer\">"
            file.puts "      <xtce:EntryList>"
            file.puts "        <xtce:ArgumentRefEntry argumentRef=\"ARG\"/>"
            file.puts "      </xtce:EntryList>"
            file.puts "    </xtce:CommandContainer>"
            file.puts "  </xtce:MetaCommand>"
            file.puts "</xtce:MetaCommandSet>"
          end

          @pc.process_file(tf.path, 'TGT')
          expect(@pc.commands['TGT']['PKT'].sorted_items.map(&:name)).to include("ARG")
          tf.unlink
        end

        it "sets the ID value from an ArgumentAssignment" do
          # The shape the Python exporter writes: an abstract MetaCommand holding the
          # arguments and entries, and a concrete one assigning the ID value
          tf = command_file("TGT") do |file|
            file.puts "<xtce:ArgumentTypeSet>"
            file.puts "  <xtce:IntegerArgumentType name=\"OPCODE_Type\" signed=\"false\">"
            file.puts "    <xtce:UnitSet/>"
            file.puts "    <xtce:IntegerDataEncoding sizeInBits=\"8\" encoding=\"unsigned\"/>"
            file.puts "  </xtce:IntegerArgumentType>"
            file.puts "  <xtce:EnumeratedArgumentType name=\"MODE_Type\">"
            file.puts "    <xtce:UnitSet/>"
            file.puts "    <xtce:IntegerDataEncoding sizeInBits=\"8\" encoding=\"unsigned\"/>"
            file.puts "    <xtce:EnumerationList>"
            file.puts "      <xtce:Enumeration value=\"0\" label=\"OFF\"/>"
            file.puts "      <xtce:Enumeration value=\"1\" label=\"ON\"/>"
            file.puts "    </xtce:EnumerationList>"
            file.puts "  </xtce:EnumeratedArgumentType>"
            file.puts "</xtce:ArgumentTypeSet>"
            file.puts "<xtce:MetaCommandSet>"
            file.puts "  <xtce:MetaCommand name=\"PKT_Base\" abstract=\"true\">"
            file.puts "    <xtce:ArgumentList>"
            file.puts "      <xtce:Argument name=\"OPCODE\" argumentTypeRef=\"OPCODE_Type\"/>"
            file.puts "      <xtce:Argument name=\"MODE\" argumentTypeRef=\"MODE_Type\"/>"
            file.puts "    </xtce:ArgumentList>"
            file.puts "    <xtce:CommandContainer name=\"PKT_CommandContainer\">"
            file.puts "      <xtce:EntryList>"
            file.puts "        <xtce:ArgumentRefEntry argumentRef=\"OPCODE\"/>"
            file.puts "        <xtce:ArgumentRefEntry argumentRef=\"MODE\"/>"
            file.puts "      </xtce:EntryList>"
            file.puts "    </xtce:CommandContainer>"
            file.puts "  </xtce:MetaCommand>"
            file.puts "  <xtce:MetaCommand name=\"PKT\">"
            file.puts "    <xtce:BaseMetaCommand metaCommandRef=\"PKT_Base\">"
            file.puts "      <xtce:ArgumentAssignmentList>"
            # argumentValue is an xs:integer, which is base 10 even with a leading zero
            file.puts "        <xtce:ArgumentAssignment argumentName=\"OPCODE\" argumentValue=\"010\"/>"
            # A state name resolves through the enumeration rather than Integer()
            file.puts "        <xtce:ArgumentAssignment argumentName=\"MODE\" argumentValue=\"ON\"/>"
            file.puts "      </xtce:ArgumentAssignmentList>"
            file.puts "    </xtce:BaseMetaCommand>"
            file.puts "  </xtce:MetaCommand>"
            file.puts "</xtce:MetaCommandSet>"
          end

          @pc.process_file(tf.path, 'TGT')
          packet = @pc.commands['TGT']['PKT']
          expect(packet.get_item('OPCODE').id_value).to eql 10
          expect(packet.get_item('OPCODE').default).to eql 10
          expect(packet.get_item('MODE').id_value).to eql 1
          expect(packet.id_items.map(&:name)).to include("OPCODE", "MODE")
          tf.unlink
        end

        it "locates an entry relative to the previous entry" do
          tf = telemetry_file("TGT") do |file|
            file.puts "<xtce:ParameterTypeSet>"
            file.puts "  <xtce:IntegerParameterType name=\"ITEM_Type\" signed=\"false\">"
            file.puts "    <xtce:UnitSet/>"
            file.puts "    <xtce:IntegerDataEncoding sizeInBits=\"16\" encoding=\"unsigned\"/>"
            file.puts "  </xtce:IntegerParameterType>"
            file.puts "</xtce:ParameterTypeSet>"
            file.puts "<xtce:ParameterSet>"
            file.puts "  <xtce:Parameter name=\"FIRST\" parameterTypeRef=\"ITEM_Type\"/>"
            file.puts "  <xtce:Parameter name=\"SECOND\" parameterTypeRef=\"ITEM_Type\"/>"
            file.puts "</xtce:ParameterSet>"
            file.puts "<xtce:ContainerSet>"
            file.puts "  <xtce:SequenceContainer name=\"PKT\">"
            file.puts "    <xtce:EntryList>"
            file.puts "      <xtce:ParameterRefEntry parameterRef=\"FIRST\"/>"
            # 16 bits past the end of the previous entry, leaving a gap
            file.puts "      <xtce:ParameterRefEntry parameterRef=\"SECOND\">"
            file.puts "        <xtce:LocationInContainerInBits referenceLocation=\"previousEntry\">"
            file.puts "          <xtce:FixedValue>16</xtce:FixedValue>"
            file.puts "        </xtce:LocationInContainerInBits>"
            file.puts "      </xtce:ParameterRefEntry>"
            file.puts "    </xtce:EntryList>"
            file.puts "  </xtce:SequenceContainer>"
            file.puts "</xtce:ContainerSet>"
          end

          @pc.process_file(tf.path, 'TGT')
          packet = @pc.telemetry['TGT']['PKT']
          expect(packet.get_item('FIRST').bit_offset).to eql 0
          expect(packet.get_item('SECOND').bit_offset).to eql 32
          tf.unlink
        end

        it "names the offending argument when a binary initialValue isn't hexBinary" do
          tf = command_file("TGT") do |file|
            file.puts "<xtce:ArgumentTypeSet>"
            file.puts "  <xtce:BinaryArgumentType name=\"BLK_Type\" initialValue=\"nothex\">"
            file.puts "    <xtce:UnitSet/>"
            file.puts "    <xtce:BinaryDataEncoding>"
            file.puts "      <xtce:SizeInBits><xtce:FixedValue>32</xtce:FixedValue></xtce:SizeInBits>"
            file.puts "    </xtce:BinaryDataEncoding>"
            file.puts "  </xtce:BinaryArgumentType>"
            file.puts "</xtce:ArgumentTypeSet>"
            file.puts "<xtce:MetaCommandSet>"
            file.puts "  <xtce:MetaCommand name=\"PKT\">"
            file.puts "    <xtce:ArgumentList>"
            file.puts "      <xtce:Argument name=\"BLK\" argumentTypeRef=\"BLK_Type\"/>"
            file.puts "    </xtce:ArgumentList>"
            file.puts "    <xtce:CommandContainer name=\"PKT_CommandContainer\">"
            file.puts "      <xtce:EntryList>"
            file.puts "        <xtce:ArgumentRefEntry argumentRef=\"BLK\"/>"
            file.puts "      </xtce:EntryList>"
            file.puts "    </xtce:CommandContainer>"
            file.puts "  </xtce:MetaCommand>"
            file.puts "</xtce:MetaCommandSet>"
          end

          # Without this the failure surfaces as a bare Integer() ArgumentError from
          # deep inside hex_to_byte_string
          expect { @pc.process_file(tf.path, 'TGT') }.to raise_error(/BLK initialValue 'nothex' is not valid hexBinary/)
          tf.unlink
        end
      end

      context "with units" do
        it "processes description and value" do
          tf = telemetry_file("TGT") do |file|
            add_tlm_packet_item(file, "PKT", "TEMP1") do |file2|
              file2.puts '<xtce:UnitSet>'
              file2.puts '<xtce:Unit description="Volts">V</xtce:Unit>'
              file2.puts '</xtce:UnitSet>'
            end
          end

          @pc.process_file(tf.path, 'TGT')
          packet = @pc.telemetry['TGT']['PKT']
          expect(packet).to_not be_nil
          expect(packet.get_item('TEMP1').units).to eql 'V'
          expect(packet.get_item('TEMP1').units_full).to eql 'Volts'
          tf.unlink
        end

        it "processes description only" do
          tf = telemetry_file("TGT") do |file|
            add_tlm_packet_item(file, "PKT", "TEMP1") do |file2|
              file2.puts '<xtce:UnitSet>'
              file2.puts '<xtce:Unit description="Volts"/>'
              file2.puts '</xtce:UnitSet>'
            end
          end

          @pc.process_file(tf.path, 'TGT')
          packet = @pc.telemetry['TGT']['PKT']
          expect(packet).to_not be_nil
          expect(packet.get_item('TEMP1').units).to eql 'Volts'
          expect(packet.get_item('TEMP1').units_full).to eql 'Volts'

          packet2 = @pc.telemetry['TGT']['PKT_BY_REF']
          expect(packet2).to_not be_nil
          expect(packet2.get_item('TEMP1').units).to eql 'Volts'
          expect(packet2.get_item('TEMP1').units_full).to eql 'Volts'
          expect(packet2.sorted_items.length).to eql packet.sorted_items.length
          tf.unlink
        end

        it "processes value only" do
          tf = telemetry_file("TGT") do |file|
            add_tlm_packet_item(file, "PKT", "TEMP1") do |file2|
              file2.puts '<xtce:UnitSet>'
              file2.puts '<xtce:Unit>V</xtce:Unit>'
              file2.puts '</xtce:UnitSet>'
            end
          end

          @pc.process_file(tf.path, 'TGT')
          packet = @pc.telemetry['TGT']['PKT']
          expect(packet).to_not be_nil
          expect(packet.get_item('TEMP1').units).to eql 'V'
          expect(packet.get_item('TEMP1').units_full).to eql 'V'
          tf.unlink
        end

        it "processes multiple units" do
          tf = telemetry_file("TGT") do |file|
            add_tlm_packet_item(file, "PKT", "TEMP1") do |file2|
              file2.puts '<xtce:UnitSet>'
              file2.puts '<xtce:Unit description="Volts">V</xtce:Unit>'
              file2.puts '<xtce:Unit description="Mega">M</xtce:Unit>'
              file2.puts '</xtce:UnitSet>'
            end
          end

          @pc.process_file(tf.path, 'TGT')
          packet = @pc.telemetry['TGT']['PKT']
          expect(packet).to_not be_nil
          expect(packet.get_item('TEMP1').units).to eql 'V/M'
          expect(packet.get_item('TEMP1').units_full).to eql 'Volts/Mega'
          tf.unlink
        end
      end

      it "processes explicit big endian xtce telemetry" do
        tf = Tempfile.new(['unittest', '.xtce'])
        tf.puts XTCE_START
        tf.puts '<xtce:IntegerDataEncoding sizeInBits="32" encoding="unsigned">' + "\n"
        tf.puts '  <xtce:ByteOrderList>' + "\n"
        tf.puts '    <xtce:Byte byteSignificance="3"/>' + "\n"
        tf.puts '    <xtce:Byte byteSignificance="2"/>' + "\n"
        tf.puts '    <xtce:Byte byteSignificance="1"/>' + "\n"
        tf.puts '    <xtce:Byte byteSignificance="0"/>' + "\n"
        tf.puts '  </xtce:ByteOrderList>' + "\n"
        tf.puts '</xtce:IntegerDataEncoding>' + "\n"
        tf.puts XTCE_END
        tf.close

        @pc.process_file(tf.path, 'TEST')

        packet = @pc.telemetry['TEST']['B']
        expect(packet).to_not be_nil
        expect(packet.get_item('A').endianness).to eql :BIG_ENDIAN
        expect(@pc.warnings).to be_empty

        tf.unlink
      end

      it "processes explicit little endian xtce telemetry" do
        tf = Tempfile.new(['unittest', '.xtce'])
        tf.puts XTCE_START
        tf.puts '<xtce:IntegerDataEncoding sizeInBits="32" encoding="unsigned">' + "\n"
        tf.puts '  <xtce:ByteOrderList>' + "\n"
        tf.puts '    <xtce:Byte byteSignificance="0"/>' + "\n"
        tf.puts '    <xtce:Byte byteSignificance="1"/>' + "\n"
        tf.puts '    <xtce:Byte byteSignificance="2"/>' + "\n"
        tf.puts '    <xtce:Byte byteSignificance="3"/>' + "\n"
        tf.puts '  </xtce:ByteOrderList>' + "\n"
        tf.puts '</xtce:IntegerDataEncoding>' + "\n"
        tf.puts XTCE_END
        tf.close

        @pc.process_file(tf.path, 'TEST')

        packet = @pc.telemetry['TEST']['B']
        expect(packet).to_not be_nil
        expect(packet.get_item('A').endianness).to eql :LITTLE_ENDIAN
        expect(@pc.warnings).to be_empty

        tf.unlink
      end

      # The XTCE schema default for IntegerDataEncoding/@encoding is "unsigned"
      it "treats an IntegerDataEncoding without an encoding attribute as unsigned" do
        tf = telemetry_file("TGT") do |file|
          file.puts "<xtce:ParameterTypeSet>"
          file.puts "  <xtce:IntegerParameterType name=\"ID_Type\">"
          file.puts "    <xtce:IntegerDataEncoding sizeInBits=\"4\"/>"
          file.puts "  </xtce:IntegerParameterType>"
          file.puts "  <xtce:IntegerParameterType name=\"PAD_Type\" signed=\"true\">"
          file.puts "    <xtce:IntegerDataEncoding sizeInBits=\"4\"/>"
          file.puts "  </xtce:IntegerParameterType>"
          file.puts "  <xtce:IntegerParameterType name=\"VALUE_Type\">"
          file.puts "    <xtce:IntegerDataEncoding sizeInBits=\"16\"/>"
          file.puts "  </xtce:IntegerParameterType>"
          file.puts "  <xtce:IntegerParameterType name=\"SIGNED_Type\">"
          file.puts "    <xtce:IntegerDataEncoding sizeInBits=\"8\" encoding=\"twosComplement\"/>"
          file.puts "  </xtce:IntegerParameterType>"
          file.puts "  <xtce:IntegerParameterType name=\"RAW_SIGNED_Type\" signed=\"false\">"
          file.puts "    <xtce:IntegerDataEncoding sizeInBits=\"8\" encoding=\"twosComplement\"/>"
          file.puts "  </xtce:IntegerParameterType>"
          file.puts "</xtce:ParameterTypeSet>"
          file.puts "<xtce:ParameterSet>"
          file.puts "  <xtce:Parameter name=\"PKT_ID\" parameterTypeRef=\"ID_Type\"/>"
          file.puts "  <xtce:Parameter name=\"PAD\" parameterTypeRef=\"PAD_Type\"/>"
          file.puts "  <xtce:Parameter name=\"VALUE\" parameterTypeRef=\"VALUE_Type\"/>"
          file.puts "  <xtce:Parameter name=\"SIGNED\" parameterTypeRef=\"SIGNED_Type\"/>"
          file.puts "  <xtce:Parameter name=\"RAW_SIGNED\" parameterTypeRef=\"RAW_SIGNED_Type\"/>"
          file.puts "</xtce:ParameterSet>"
          file.puts "<xtce:ContainerSet>"
          file.puts "  <xtce:SequenceContainer name=\"HEADER\" abstract=\"true\">"
          file.puts "    <xtce:EntryList>"
          file.puts "      <xtce:ParameterRefEntry parameterRef=\"PKT_ID\"/>"
          file.puts "      <xtce:ParameterRefEntry parameterRef=\"PAD\"/>"
          file.puts "    </xtce:EntryList>"
          file.puts "  </xtce:SequenceContainer>"
          file.puts "  <xtce:SequenceContainer name=\"STATUS\">"
          file.puts "    <xtce:EntryList>"
          file.puts "      <xtce:ParameterRefEntry parameterRef=\"VALUE\"/>"
          file.puts "      <xtce:ParameterRefEntry parameterRef=\"SIGNED\"/>"
          file.puts "      <xtce:ParameterRefEntry parameterRef=\"RAW_SIGNED\"/>"
          file.puts "    </xtce:EntryList>"
          file.puts "    <xtce:BaseContainer containerRef=\"HEADER\">"
          file.puts "      <xtce:RestrictionCriteria>"
          file.puts "        <xtce:Comparison parameterRef=\"PKT_ID\" value=\"15\"/>"
          file.puts "      </xtce:RestrictionCriteria>"
          file.puts "    </xtce:BaseContainer>"
          file.puts "  </xtce:SequenceContainer>"
          file.puts "</xtce:ContainerSet>"
        end

        @pc.process_file(tf.path, 'TGT')
        packet = @pc.telemetry['TGT']['STATUS']
        expect(packet.get_item('PKT_ID').data_type).to eql :UINT
        # signed describes the engineering value, the encoding describes the raw bits
        expect(packet.get_item('PAD').data_type).to eql :UINT
        expect(packet.get_item('VALUE').data_type).to eql :UINT
        expect(packet.get_item('SIGNED').data_type).to eql :INT
        # An explicit encoding wins over signed="false" (the engineering value)
        expect(packet.get_item('RAW_SIGNED').data_type).to eql :INT

        buffer = ["F00001FFFE"].pack('H*')
        expect(packet.read('PKT_ID', :RAW, buffer)).to eql 15
        expect(packet.read('SIGNED', :RAW, buffer)).to eql(-1)
        expect(packet.read('RAW_SIGNED', :RAW, buffer)).to eql(-2)
        expect(packet.identify?(buffer)).to be true
        tf.unlink
      end

      it "processes boolean telemetry" do
        tf = telemetry_file("TGT") do |file|
          file.puts "<xtce:ParameterTypeSet>"
          file.puts "  <xtce:BooleanParameterType name=\"A_Type\" oneStringValue=\"YES\" zeroStringValue=\"NO\">"
          file.puts "    <xtce:StringDataEncoding>"
          file.puts "      <xtce:SizeInBits>"
          file.puts "        <xtce:Fixed>"
          file.puts "          <xtce:FixedValue>8</xtce:FixedValue>"
          file.puts "        </xtce:Fixed>"
          file.puts "      </xtce:SizeInBits>"
          file.puts "    </xtce:StringDataEncoding>"
          file.puts "  </xtce:BooleanParameterType>"
          file.puts "  <xtce:BooleanParameterType name=\"B_Type\">"
          file.puts "    <xtce:IntegerDataEncoding>"
          file.puts "      <xtce:SizeInBits>"
          file.puts "        <xtce:Fixed>"
          file.puts "          <xtce:FixedValue>16</xtce:FixedValue>"
          file.puts "        </xtce:Fixed>"
          file.puts "      </xtce:SizeInBits>"
          file.puts "    </xtce:IntegerDataEncoding>"
          file.puts "  </xtce:BooleanParameterType>"
          file.puts "  <xtce:BooleanParameterType name=\"C_Type\">"
          file.puts "    <xtce:IntegerDataEncoding sizeInBits=\"8\"/>"
          file.puts "  </xtce:BooleanParameterType>"
          file.puts "</xtce:ParameterTypeSet>"
          file.puts "<xtce:ParameterSet>"
          file.puts "  <xtce:Parameter name=\"A\" parameterTypeRef=\"A_Type\"/>"
          file.puts "  <xtce:Parameter name=\"B\" parameterTypeRef=\"B_Type\"/>"
          file.puts "  <xtce:Parameter name=\"C\" parameterTypeRef=\"C_Type\"/>"
          file.puts "</xtce:ParameterSet>"
          file.puts "<xtce:ContainerSet>"
          file.puts "  <xtce:SequenceContainer name=\"PKT_Base\" abstract=\"true\">"
          file.puts "    <xtce:EntryList>"
          file.puts "      <xtce:ParameterRefEntry parameterRef=\"A\"/>"
          file.puts "      <xtce:ParameterRefEntry parameterRef=\"B\"/>"
          file.puts "      <xtce:ParameterRefEntry parameterRef=\"C\"/>"
          file.puts "    </xtce:EntryList>"
          file.puts "  </xtce:SequenceContainer>"
          file.puts "  <xtce:SequenceContainer name=\"PKT\" shortDescription=\"Telemetry\">"
          file.puts "    <xtce:EntryList/>"
          file.puts "    <xtce:BaseContainer containerRef=\"PKT_Base\"/>"
          file.puts "  </xtce:SequenceContainer>"
          file.puts "</xtce:ContainerSet>"
        end

        @pc.process_file(tf.path, 'TGT')
        packet = @pc.telemetry['TGT']['PKT']
        expect(packet).to_not be_nil
        expect(packet.get_item('A').bit_offset).to eql 0
        expect(packet.get_item('A').bit_size).to eql 8
        expect(packet.get_item('A').data_type).to eql :STRING
        # Since the data type is string our state values are strings
        expect(packet.get_item('A').states).to eql({ "NO" => "0", "YES" => "1" })
        expect(packet.get_item('B').bit_offset).to eql 8
        expect(packet.get_item('B').bit_size).to eql 16
        expect(packet.get_item('B').data_type).to eql :UINT
        expect(packet.get_item('B').states).to eql({ "FALSE" => 0, "TRUE" => 1 })
        expect(packet.get_item('C').bit_offset).to eql 24
        expect(packet.get_item('C').bit_size).to eql 8
        expect(packet.get_item('C').data_type).to eql :UINT
        expect(packet.get_item('B').states).to eql({ "FALSE" => 0, "TRUE" => 1 })
        tf.unlink
      end

      it "processes time telemetry" do
        tf = telemetry_file("TGT") do |file|
          file.puts "<xtce:ParameterTypeSet>"
          file.puts "  <xtce:AbsoluteTimeParameterType name=\"A_Type\">"
          file.puts "    <xtce:Encoding units=\"seconds\" scale=\"0.0\" offset=\"0.0\">"
          file.puts "      <xtce:IntegerDataEncoding encoding=\"unsigned\" sizeInBits=\"56\"/>"
          file.puts "    </xtce:Encoding>"
          file.puts "    <ReferenceTime>"
          file.puts "      <Epoch>TAI</Epoch>"
          file.puts "    </ReferenceTime>"
          file.puts "  </xtce:AbsoluteTimeParameterType>"
          file.puts "  <xtce:RelativeTimeParameterType name=\"B_Type\">"
          file.puts "    <xtce:Encoding units=\"seconds\" scale=\"0.0\" offset=\"0.0\">"
          file.puts "      <xtce:IntegerDataEncoding encoding=\"twosComplement\" sizeInBits=\"56\"/>"
          file.puts "    </xtce:Encoding>"
          file.puts "    <ReferenceTime>"
          file.puts "      <Epoch>TAI</Epoch>"
          file.puts "    </ReferenceTime>"
          file.puts "  </xtce:RelativeTimeParameterType>"
          file.puts "</xtce:ParameterTypeSet>"
          file.puts "<xtce:ParameterSet>"
          file.puts "  <xtce:Parameter name=\"A\" parameterTypeRef=\"A_Type\"/>"
          file.puts "  <xtce:Parameter name=\"B\" parameterTypeRef=\"B_Type\"/>"
          file.puts "</xtce:ParameterSet>"
          file.puts "<xtce:ContainerSet>"
          file.puts "  <xtce:SequenceContainer name=\"PKT_Base\" abstract=\"true\">"
          file.puts "    <xtce:EntryList>"
          file.puts "      <xtce:ParameterRefEntry parameterRef=\"A\"/>"
          file.puts "      <xtce:ParameterRefEntry parameterRef=\"B\"/>"
          file.puts "    </xtce:EntryList>"
          file.puts "  </xtce:SequenceContainer>"
          file.puts "  <xtce:SequenceContainer name=\"PKT\" shortDescription=\"Telemetry\">"
          file.puts "    <xtce:EntryList/>"
          file.puts "    <xtce:BaseContainer containerRef=\"PKT_Base\"/>"
          file.puts "  </xtce:SequenceContainer>"
          file.puts "</xtce:ContainerSet>"
        end

        @pc.process_file(tf.path, 'TGT')
        packet = @pc.telemetry['TGT']['PKT']
        expect(packet).to_not be_nil
        expect(packet.get_item('A').bit_offset).to eql 0
        expect(packet.get_item('A').bit_size).to eql 56
        expect(packet.get_item('A').data_type).to eql :UINT
        expect(packet.get_item('B').bit_offset).to eql 56
        expect(packet.get_item('B').bit_size).to eql 56
        expect(packet.get_item('B').data_type).to eql :INT
        tf.unlink
      end

      it "processes crc command" do
        tf = command_file("TGT") do |file|
          file.puts "<xtce:ArgumentTypeSet>"
          file.puts "  <xtce:BinaryArgumentType name=\"A_Type\" shortDescription=\"Packet CRC\">"
          file.puts "    <xtce:UnitSet/>"
          file.puts "    <xtce:BinaryDataEncoding>"
          file.puts "      <xtce:ErrorDetectCorrect>"
          file.puts "        <xtce:CRC>"
          file.puts "          <xtce:Polynomial>"
          file.puts "            <xtce:Term coefficient=\"1.0\" exponent=\"16\"/>"
          file.puts "            <xtce:Term coefficient=\"1.0\" exponent=\"12\"/>"
          file.puts "            <xtce:Term coefficient=\"1.0\" exponent=\"5\"/>"
          file.puts "            <xtce:Term coefficient=\"1.0\" exponent=\"0\"/>"
          file.puts "          </xtce:Polynomial>"
          file.puts "        </xtce:CRC>"
          file.puts "      </xtce:ErrorDetectCorrect>"
          file.puts "      <xtce:SizeInBits>"
          file.puts "          <xtce:FixedValue>16</xtce:FixedValue>"
          file.puts "      </xtce:SizeInBits>"
          file.puts "    </xtce:BinaryDataEncoding>"
          file.puts "  </xtce:BinaryArgumentType>"
          file.puts "  <xtce:BinaryArgumentType name=\"B_Type\" shortDescription=\"Packet CRC\">"
          file.puts "    <xtce:UnitSet/>"
          file.puts "    <xtce:BinaryDataEncoding>"
          file.puts "      <xtce:ErrorDetectCorrect>"
          file.puts "        <xtce:Parity>"
          # TODO: Not sure what this looks like
          file.puts "        </xtce:Parity>"
          file.puts "      </xtce:ErrorDetectCorrect>"
          file.puts "      <xtce:SizeInBits>"
          file.puts "          <xtce:FixedValue>16</xtce:FixedValue>"
          file.puts "      </xtce:SizeInBits>"
          file.puts "    </xtce:BinaryDataEncoding>"
          file.puts "  </xtce:BinaryArgumentType>"
          file.puts "</xtce:ArgumentTypeSet>"
          file.puts "<xtce:MetaCommandSet>"
          file.puts "  <xtce:MetaCommand name=\"CMD_Base\" abstract=\"true\">"
          file.puts "    <xtce:ArgumentList>"
          file.puts "      <xtce:Argument name=\"A\" argumentTypeRef=\"A_Type\"/>"
          file.puts "      <xtce:Argument name=\"B\" argumentTypeRef=\"B_Type\"/>"
          file.puts "    </xtce:ArgumentList>"
          file.puts "    <xtce:CommandContainer name=\"CMD_CommandContainer\">"
          file.puts "      <xtce:EntryList>"
          file.puts "        <xtce:ArgumentRefEntry argumentRef=\"A\"/>"
          file.puts "        <xtce:ArgumentRefEntry argumentRef=\"B\"/>"
          file.puts "      </xtce:EntryList>"
          file.puts "    </xtce:CommandContainer>"
          file.puts "  </xtce:MetaCommand>"
          file.puts "  <xtce:MetaCommand name=\"CMD\" shortDescription=\"CMD description\">"
          file.puts "    <xtce:BaseMetaCommand metaCommandRef=\"CMD_Base\"/>"
          file.puts "  </xtce:MetaCommand>"
          file.puts "</xtce:MetaCommandSet>"
        end

        @pc.process_file(tf.path, 'TGT')
        packet = @pc.commands['TGT']['CMD']
        expect(packet).to_not be_nil
        expect(packet.get_item('A').bit_offset).to eql 0
        expect(packet.get_item('A').bit_size).to eql 16
        expect(packet.get_item('A').data_type).to eql :UINT
        expect(packet.get_item('B').bit_offset).to eql 16
        expect(packet.get_item('B').bit_size).to eql 16
        expect(packet.get_item('B').data_type).to eql :UINT
        # TODO: Not sure what the parity conversion should look like
        tf.unlink
      end

      it "processes intermixed endianness xtce telemetry" do
        tf = telemetry_file("TGT") do |file|
          file.puts "<xtce:ParameterTypeSet>"
          file.puts "  <xtce:IntegerParameterType name=\"A_Type\" shortDescription=\"Description\" signed=\"false\">"
          file.puts "    <xtce:IntegerDataEncoding sizeInBits=\"8\" encoding=\"unsigned\" byteOrder=\"mostSignificantByteFirst\"/>"
          file.puts "  </xtce:IntegerParameterType>"
          file.puts "  <xtce:IntegerParameterType name=\"B_Type\" shortDescription=\"Description\" signed=\"false\">"
          file.puts "    <xtce:IntegerDataEncoding sizeInBits=\"8\" encoding=\"unsigned\" byteOrder=\"leastSignificantByteFirst\"/>"
          file.puts "  </xtce:IntegerParameterType>"
          file.puts "  <xtce:IntegerParameterType name=\"C_Type\" shortDescription=\"Description\" signed=\"false\">"
          file.puts "    <xtce:IntegerDataEncoding sizeInBits=\"8\" encoding=\"unsigned\" byteOrder=\"mostSignificantByteFirst\"/>"
          file.puts "  </xtce:IntegerParameterType>"
          file.puts "</xtce:ParameterTypeSet>"
          file.puts "<xtce:ParameterSet>"
          file.puts "  <xtce:Parameter name=\"A\" parameterTypeRef=\"A_Type\"/>"
          file.puts "  <xtce:Parameter name=\"B\" parameterTypeRef=\"B_Type\"/>"
          file.puts "  <xtce:Parameter name=\"C\" parameterTypeRef=\"C_Type\"/>"
          file.puts "</xtce:ParameterSet>"
          file.puts "<xtce:ContainerSet>"
          file.puts "  <xtce:SequenceContainer name=\"PKT_Base\" abstract=\"true\">"
          file.puts "    <xtce:EntryList>"
          file.puts "      <xtce:ParameterRefEntry parameterRef=\"A\"/>"
          file.puts "      <xtce:ParameterRefEntry parameterRef=\"B\"/>"
          file.puts "      <xtce:ParameterRefEntry parameterRef=\"C\"/>"
          file.puts "    </xtce:EntryList>"
          file.puts "  </xtce:SequenceContainer>"
          file.puts "  <xtce:SequenceContainer name=\"PKT\" shortDescription=\"Telemetry\">"
          file.puts "    <xtce:EntryList/>"
          file.puts "    <xtce:BaseContainer containerRef=\"PKT_Base\"/>"
          file.puts "  </xtce:SequenceContainer>"
          file.puts "</xtce:ContainerSet>"
        end

        @pc.process_file(tf.path, 'TGT')
        packet = @pc.telemetry['TGT']['PKT']
        expect(packet).to_not be_nil
        expect(packet.get_item('A').endianness).to eql :BIG_ENDIAN
        expect(packet.get_item('B').endianness).to eql :LITTLE_ENDIAN
        expect(packet.get_item('C').endianness).to eql :BIG_ENDIAN
        tf.unlink
      end

      it "rejects a ByteOrderList with no least significant byte" do
        tf = Tempfile.new(['unittest', '.xtce'])
        tf.puts XTCE_START
        tf.puts '<xtce:IntegerDataEncoding sizeInBits="32" encoding="unsigned">' + "\n"
        tf.puts '  <xtce:ByteOrderList>' + "\n"
        tf.puts '    <xtce:Byte byteSignificance="1"/>' + "\n"
        tf.puts '    <xtce:Byte byteSignificance="2"/>' + "\n"
        tf.puts '    <xtce:Byte byteSignificance="3"/>' + "\n"
        tf.puts '    <xtce:Byte byteSignificance="4"/>' + "\n"
        tf.puts '  </xtce:ByteOrderList>' + "\n"
        tf.puts '</xtce:IntegerDataEncoding>' + "\n"
        tf.puts XTCE_END
        tf.close

        # COSMOS reads big or little endian values. Any other byte order would be read
        # wrong, so the import fails rather than warning.
        expect { @pc.process_file(tf.path, 'TEST') }.to raise_error(RuntimeError, /COSMOS does not support the byte order 1,2,3,4/)

        tf.unlink
      end

      it "rejects a ByteOrderList that is neither big nor little endian" do
        tf = Tempfile.new(['unittest', '.xtce'])
        tf.puts XTCE_START
        tf.puts '<xtce:IntegerDataEncoding sizeInBits="32" encoding="unsigned">' + "\n"
        tf.puts '  <xtce:ByteOrderList>' + "\n"
        tf.puts '    <xtce:Byte byteSignificance="0"/>' + "\n"
        tf.puts '    <xtce:Byte byteSignificance="2"/>' + "\n"
        tf.puts '    <xtce:Byte byteSignificance="1"/>' + "\n"
        tf.puts '    <xtce:Byte byteSignificance="3"/>' + "\n"
        tf.puts '  </xtce:ByteOrderList>' + "\n"
        tf.puts '</xtce:IntegerDataEncoding>' + "\n"
        tf.puts XTCE_END
        tf.close

        # COSMOS reads big or little endian values. Any other byte order would be read
        # wrong, so the import fails rather than warning.
        expect { @pc.process_file(tf.path, 'TEST') }.to raise_error(RuntimeError, /COSMOS does not support the byte order 0,2,1,3/)

        tf.unlink
      end

      context "with BaseContainer in CommandContainer referencing a TM SequenceContainer" do
        def base_container_xtce(target)
          tf = Tempfile.new(['unittest', '.xtce'])
          tf.puts '<?xml version="1.0" encoding="UTF-8"?>'
          tf.puts "<xtce:SpaceSystem name=\"#{target}\" xmlns:xtce=\"http://www.omg.org/spec/XTCE/20180204\">"
          tf.puts '  <xtce:TelemetryMetaData>'
          tf.puts '    <xtce:ParameterTypeSet>'
          tf.puts '      <xtce:IntegerParameterType name="uint3Type" signed="false">'
          tf.puts '        <xtce:IntegerDataEncoding sizeInBits="3" encoding="unsigned"/>'
          tf.puts '      </xtce:IntegerParameterType>'
          tf.puts '      <xtce:IntegerParameterType name="uint1Type" signed="false">'
          tf.puts '        <xtce:IntegerDataEncoding sizeInBits="1" encoding="unsigned"/>'
          tf.puts '      </xtce:IntegerParameterType>'
          tf.puts '      <xtce:IntegerParameterType name="uint11Type" signed="false">'
          tf.puts '        <xtce:IntegerDataEncoding sizeInBits="11" encoding="unsigned"/>'
          tf.puts '      </xtce:IntegerParameterType>'
          tf.puts '    </xtce:ParameterTypeSet>'
          tf.puts '    <xtce:ParameterSet>'
          tf.puts '      <xtce:Parameter name="pkt_version" parameterTypeRef="uint3Type"/>'
          tf.puts '      <xtce:Parameter name="pkt_type" parameterTypeRef="uint1Type"/>'
          tf.puts '      <xtce:Parameter name="apid" parameterTypeRef="uint11Type"/>'
          tf.puts '    </xtce:ParameterSet>'
          tf.puts '    <xtce:ContainerSet>'
          tf.puts '      <xtce:SequenceContainer name="CCSDS_Header" abstract="true">'
          tf.puts '        <xtce:EntryList>'
          tf.puts '          <xtce:ParameterRefEntry parameterRef="pkt_version"/>'
          tf.puts '          <xtce:ParameterRefEntry parameterRef="pkt_type"/>'
          tf.puts '          <xtce:ParameterRefEntry parameterRef="apid"/>'
          tf.puts '        </xtce:EntryList>'
          tf.puts '      </xtce:SequenceContainer>'
          tf.puts '    </xtce:ContainerSet>'
          tf.puts '  </xtce:TelemetryMetaData>'
          tf.puts '  <xtce:CommandMetaData>'
          tf.puts '    <xtce:ArgumentTypeSet>'
          tf.puts '      <xtce:IntegerArgumentType name="uint16ArgType" signed="false" initialValue="0">'
          tf.puts '        <xtce:IntegerDataEncoding sizeInBits="16" encoding="unsigned"/>'
          tf.puts '      </xtce:IntegerArgumentType>'
          tf.puts '    </xtce:ArgumentTypeSet>'
          tf.puts '    <xtce:MetaCommandSet>'
          tf.puts '      <xtce:MetaCommand name="CMD1" shortDescription="Test command">'
          tf.puts '        <xtce:ArgumentList>'
          tf.puts '          <xtce:Argument name="payload" argumentTypeRef="uint16ArgType"/>'
          tf.puts '        </xtce:ArgumentList>'
          tf.puts '        <xtce:CommandContainer name="CMD1_Container">'
          tf.puts '          <xtce:EntryList>'
          tf.puts '            <xtce:ArgumentRefEntry argumentRef="payload"/>'
          tf.puts '          </xtce:EntryList>'
          tf.puts '          <xtce:BaseContainer containerRef="CCSDS_Header">'
          tf.puts '            <xtce:RestrictionCriteria>'
          tf.puts '              <xtce:ComparisonList>'
          tf.puts '                <xtce:Comparison parameterRef="apid" value="100"/>'
          tf.puts '                <xtce:Comparison parameterRef="pkt_type" value="1"/>'
          tf.puts '              </xtce:ComparisonList>'
          tf.puts '            </xtce:RestrictionCriteria>'
          tf.puts '          </xtce:BaseContainer>'
          tf.puts '        </xtce:CommandContainer>'
          tf.puts '      </xtce:MetaCommand>'
          tf.puts '    </xtce:MetaCommandSet>'
          tf.puts '  </xtce:CommandMetaData>'
          tf.puts '</xtce:SpaceSystem>'
          tf.close
          tf
        end

        it "clones TM items into the command packet with correct range and default" do
          tf = base_container_xtce("TGT")
          @pc.process_file(tf.path, 'TGT')

          packet = @pc.commands['TGT']['CMD1']
          expect(packet).to_not be_nil

          pkt_version = packet.get_item('PKT_VERSION')
          expect(pkt_version.bit_size).to eql 3
          expect(pkt_version.data_type).to eql :UINT
          expect(pkt_version.range).to eql(0..7)
          expect(pkt_version.default).to eql 0

          pkt_type = packet.get_item('PKT_TYPE')
          expect(pkt_type.bit_size).to eql 1
          expect(pkt_type.data_type).to eql :UINT
          expect(pkt_type.range).to eql(0..1)

          apid = packet.get_item('APID')
          expect(apid.bit_size).to eql 11
          expect(apid.data_type).to eql :UINT
          expect(apid.range).to eql(0..2047)

          payload = packet.get_item('PAYLOAD')
          expect(payload.bit_size).to eql 16
          expect(payload.data_type).to eql :UINT
          expect(payload.range).to eql(0..65535)
          expect(payload.default).to eql 0
          tf.unlink
        end

        it "sets id_value from RestrictionCriteria Comparisons" do
          tf = base_container_xtce("TGT")
          @pc.process_file(tf.path, 'TGT')

          packet = @pc.commands['TGT']['CMD1']
          apid = packet.get_item('APID')
          expect(apid.id_value).to eql 100
          expect(apid.default).to eql 100

          pkt_type = packet.get_item('PKT_TYPE')
          expect(pkt_type.id_value).to eql 1
          expect(pkt_type.default).to eql 1
          tf.unlink
        end

        it "does not crash when calling to_config(:COMMAND)" do
          tf = base_container_xtce("TGT")
          @pc.process_file(tf.path, 'TGT')

          expect { @pc.commands['TGT']['CMD1'].to_config(:COMMAND) }.to_not raise_error
          tf.unlink
        end
      end

      it "outputs parsed definitions back to a file" do
        tf = Tempfile.new('unittest')
        cmd = "COMMAND TGT1 CMDPKT LITTLE_ENDIAN \"Command\"\n"\
              "  ID_PARAMETER CMD_OPCODE 0 16 UINT 0 0 0 \"Opcode\"\n"\
              "  PARAMETER CMD_UNSIGNED 16 16 UINT 0 65535 1 \"Unsigned\"\n"\
              "    STATE FALSE 0\n"\
              "    STATE TRUE 1\n"\
              "  PARAMETER CMD_SIGNED 32 16 INT -100 100 0 \"Signed\"\n"\
              "    UNITS Kilos K\n"\
              "  ARRAY_PARAMETER CMD_ARRAY 48 64 FLOAT 640 \"Array of 10 64bit floats\"\n"\
              "  PARAMETER CMD_FLOAT 688 32 FLOAT MIN MAX 10.0 \"Float\"\n"\
              "    POLY_WRITE_CONVERSION 10.0 0.5 0.25\n"\
              "  PARAMETER CMD_DOUBLE 720 64 FLOAT MIN MAX 0.0 \"Double\"\n"\
              "  PARAMETER CMD_STRING 784 32 STRING \"DEAD\" \"String\"\n"\
              "  PARAMETER CMD_STRING2 816 32 STRING 0xDEAD \"Binary\"\n"\
              "  PARAMETER CMD_BLOCK 848 32 BLOCK 0xBEEF \"Block\"\n"
        tf.puts cmd
        tlm1 = "TELEMETRY TGT1 TLMPKT BIG_ENDIAN \"Telemetry\"\n"\
               "  ID_ITEM TLM_OPCODE 0 8 UINT 1 \"Opcode\"\n"\
               "  ITEM UNSIGNED 8 8 UINT \"Unsigned\"\n"\
               "    STATE FALSE 0\n"\
               "    STATE TRUE 1\n"\
               "  ITEM SIGNED 16 8 INT \"Signed\"\n"\
               "    UNITS Kilos K\n"\
               "  ARRAY_ITEM ARRAY 24 8 UINT 80 \"Array\"\n"\
               "  ITEM FLOAT 104 32 FLOAT \"Float\"\n"\
               "    POLY_READ_CONVERSION 10.0 0.5 0.25\n"\
               "  ITEM DOUBLE 136 64 FLOAT \"Double\"\n"\
               "    LIMITS DEFAULT 1 ENABLED -80.0 -70.0 60.0 80.0\n"\
               "  ITEM STRING 200 32 STRING \"String\"\n"\
               "  ITEM BLOCK 232 32 BLOCK \"Block\"\n"\
               "  ITEM NOT_PACKED 300 8 UINT \"Not packed\"\n"
        tf.puts tlm1
        tlm2 = "TELEMETRY TGT1 TLMPKT2 BIG_ENDIAN \"Telemetry\"\n"\
               "  ID_ITEM TLM_OPCODE2 0 8 UINT 1 \"Opcode\"\n"\
               "  ITEM UNSIGNED2 8 32 UINT \"Little endian\" LITTLE_ENDIAN\n"\
               "    UNITS Kilos K\n"\
               "  ITEM SIGNED2 40 8 INT \"Signed\"\n"\
               "    LIMITS DEFAULT 1 ENABLED -80.0 -70.0 60.0 80.0\n"\
               "  ITEM SIGNED3 48 8 INT \"Signed3\"\n"
        tf.puts tlm2
        limits = "LIMITS_GROUP TVAC\n"\
                 "  LIMITS_GROUP_ITEM TGT1 TLMPKT UNSIGNED\n"
        tf.puts limits
        tf.close
        @pc.process_file(tf.path, "TGT1")
        spec_install = File.join("..", "..", "install")
        @pc.to_xtce(spec_install, "PACKET_TIME")
        xml_path = File.join(spec_install, "TGT1", "cmd_tlm", "tgt1.xtce")
        expect(File.exist?(xml_path)).to be true
        @pc.process_file(xml_path, "TGT1")
        @pc.to_config(spec_install)
        cmd_config_path = File.join(spec_install, "TGT1", "cmd_tlm", "tgt1_cmd.txt")
        expect(File.read(cmd_config_path)).to include(cmd)
        tlm_config_path = File.join(spec_install, "TGT1", "cmd_tlm", "tgt1_tlm.txt")
        tlm = File.read(tlm_config_path)
        expect(tlm).to include(tlm1)
        expect(tlm).to include(tlm2)
        tf.unlink
        FileUtils.rm_rf File.join(spec_install, "TGT1")
      end
    end

    describe "id metadata" do
      before(:each) do
        @pc = PacketConfig.new
      end

      # Two telemetry packets sharing an ID parameter with different values
      def id_value_xtce(target)
        tf = Tempfile.new(['unittest', '.xtce'])
        tf.puts '<?xml version="1.0" encoding="UTF-8"?>'
        tf.puts "<xtce:SpaceSystem name=\"#{target}\" xmlns:xtce=\"http://www.omg.org/spec/XTCE/20180204\">"
        tf.puts '  <xtce:TelemetryMetaData>'
        tf.puts '    <xtce:ParameterTypeSet>'
        tf.puts '      <xtce:IntegerParameterType name="uint8Type" signed="false">'
        tf.puts '        <xtce:IntegerDataEncoding sizeInBits="8" encoding="unsigned"/>'
        tf.puts '      </xtce:IntegerParameterType>'
        tf.puts '      <xtce:IntegerParameterType name="uint16Type" signed="false">'
        tf.puts '        <xtce:IntegerDataEncoding sizeInBits="16" encoding="unsigned"/>'
        tf.puts '      </xtce:IntegerParameterType>'
        tf.puts '    </xtce:ParameterTypeSet>'
        tf.puts '    <xtce:ParameterSet>'
        tf.puts '      <xtce:Parameter name="APID" parameterTypeRef="uint8Type"/>'
        tf.puts '      <xtce:Parameter name="DATA" parameterTypeRef="uint16Type"/>'
        tf.puts '    </xtce:ParameterSet>'
        tf.puts '    <xtce:ContainerSet>'
        tf.puts '      <xtce:SequenceContainer name="HEADER" abstract="true">'
        tf.puts '        <xtce:EntryList>'
        tf.puts '          <xtce:ParameterRefEntry parameterRef="APID"/>'
        tf.puts '        </xtce:EntryList>'
        tf.puts '      </xtce:SequenceContainer>'
        [1, 2].each do |id|
          tf.puts "      <xtce:SequenceContainer name=\"PKT#{id}\">"
          tf.puts '        <xtce:EntryList>'
          tf.puts '          <xtce:ParameterRefEntry parameterRef="DATA"/>'
          tf.puts '        </xtce:EntryList>'
          tf.puts '        <xtce:BaseContainer containerRef="HEADER">'
          tf.puts '          <xtce:RestrictionCriteria>'
          tf.puts '            <xtce:ComparisonList>'
          tf.puts "              <xtce:Comparison parameterRef=\"APID\" value=\"#{id}\"/>"
          tf.puts '            </xtce:ComparisonList>'
          tf.puts '          </xtce:RestrictionCriteria>'
          tf.puts '        </xtce:BaseContainer>'
          tf.puts '      </xtce:SequenceContainer>'
        end
        tf.puts '    </xtce:ContainerSet>'
        tf.puts '  </xtce:TelemetryMetaData>'
        tf.puts '</xtce:SpaceSystem>'
        tf.close
        tf
      end

      it "builds the tlm id value hash for xtce packets" do
        tf = id_value_xtce("TGT")
        @pc.process_file(tf.path, 'TGT')

        # XtceParser bypasses finish_packet, so without build_xtce_id_metadata
        # this hash is nil and Telemetry#identify raises NoMethodError on it
        expect(@pc.tlm_id_value_hash['TGT']).to_not be_nil
        expect(@pc.tlm_id_value_hash['TGT'][[1]]).to eql @pc.telemetry['TGT']['PKT1']
        expect(@pc.tlm_id_value_hash['TGT'][[2]]).to eql @pc.telemetry['TGT']['PKT2']
        tf.unlink
      end

      it "identifies xtce packets by id value" do
        tf = id_value_xtce("TGT")
        @pc.process_file(tf.path, 'TGT')
        tlm = Telemetry.new(@pc)
        allow(System).to receive(:telemetry).and_return(tlm)

        expect(tlm.identify("\x01\xAB\xCD", ['TGT']).packet_name).to eql 'PKT1'
        expect(tlm.identify("\x02\xAB\xCD", ['TGT']).packet_name).to eql 'PKT2'
        expect(tlm.identify("\x03\xAB\xCD", ['TGT'])).to be_nil
        tf.unlink
      end
    end

    # XTCE integers are base 10. Ruby's Integer() reads a leading zero as octal, which
    # gave the wrong value ("010" as 8) or raised ("08").
    describe "integers with leading zeros" do
      before(:each) do
        @pc = PacketConfig.new
      end

      it "reads telemetry sizes, enumeration values, and locations as base 10" do
        tf = telemetry_file("TGT") do |file|
          file.puts '<xtce:ParameterTypeSet>'
          file.puts '  <xtce:EnumeratedParameterType name="MODE_Type">'
          file.puts '    <xtce:IntegerDataEncoding sizeInBits="016" encoding="unsigned"/>'
          file.puts '    <xtce:EnumerationList>'
          file.puts '      <xtce:Enumeration value="010" label="TEN"/>'
          file.puts '    </xtce:EnumerationList>'
          file.puts '  </xtce:EnumeratedParameterType>'
          file.puts '  <xtce:StringParameterType name="STR_Type">'
          file.puts '    <xtce:StringDataEncoding>'
          file.puts '      <xtce:SizeInBits><xtce:Fixed><xtce:FixedValue>016</xtce:FixedValue></xtce:Fixed></xtce:SizeInBits>'
          file.puts '    </xtce:StringDataEncoding>'
          file.puts '  </xtce:StringParameterType>'
          file.puts '  <xtce:IntegerParameterType name="U8_Type" signed="false">'
          file.puts '    <xtce:IntegerDataEncoding sizeInBits="08" encoding="unsigned"/>'
          file.puts '  </xtce:IntegerParameterType>'
          file.puts '</xtce:ParameterTypeSet>'
          file.puts '<xtce:ParameterSet>'
          file.puts '  <xtce:Parameter name="MODE" parameterTypeRef="MODE_Type"/>'
          file.puts '  <xtce:Parameter name="STR" parameterTypeRef="STR_Type"/>'
          file.puts '  <xtce:Parameter name="AFTER" parameterTypeRef="U8_Type"/>'
          file.puts '</xtce:ParameterSet>'
          file.puts '<xtce:ContainerSet>'
          file.puts '  <xtce:SequenceContainer name="PKT">'
          file.puts '    <xtce:EntryList>'
          file.puts '      <xtce:ParameterRefEntry parameterRef="MODE"/>'
          file.puts '      <xtce:ParameterRefEntry parameterRef="STR"/>'
          file.puts '      <xtce:ParameterRefEntry parameterRef="AFTER">'
          file.puts '        <xtce:LocationInContainerInBits referenceLocation="containerStart">'
          file.puts '          <xtce:FixedValue>040</xtce:FixedValue>'
          file.puts '        </xtce:LocationInContainerInBits>'
          file.puts '      </xtce:ParameterRefEntry>'
          file.puts '    </xtce:EntryList>'
          file.puts '  </xtce:SequenceContainer>'
          file.puts '</xtce:ContainerSet>'
        end
        @pc.process_file(tf.path, 'TGT')
        packet = @pc.telemetry['TGT']['PKT']
        expect(packet.get_item('MODE').bit_size).to eql 16
        expect(packet.get_item('MODE').states).to eql({ 'TEN' => 10 })
        expect(packet.get_item('STR').bit_size).to eql 16
        expect(packet.get_item('AFTER').bit_offset).to eql 40
        expect(packet.get_item('AFTER').bit_size).to eql 8
        tf.unlink
      end

      it "reads command ranges and defaults as base 10" do
        tf = command_file("TGT") do |file|
          file.puts '<xtce:ArgumentTypeSet>'
          file.puts '  <xtce:IntegerArgumentType name="ARG_Type" signed="false" initialValue="012">'
          file.puts '    <xtce:IntegerDataEncoding sizeInBits="016" encoding="unsigned"/>'
          file.puts '    <xtce:ValidRange minInclusive="010" maxInclusive="0100"/>'
          file.puts '  </xtce:IntegerArgumentType>'
          file.puts '</xtce:ArgumentTypeSet>'
          file.puts '<xtce:MetaCommandSet>'
          file.puts '  <xtce:MetaCommand name="PKT">'
          file.puts '    <xtce:ArgumentList>'
          file.puts '      <xtce:Argument name="ARG" argumentTypeRef="ARG_Type"/>'
          file.puts '    </xtce:ArgumentList>'
          file.puts '    <xtce:CommandContainer name="PKT_Container">'
          file.puts '      <xtce:EntryList>'
          file.puts '        <xtce:ArgumentRefEntry argumentRef="ARG"/>'
          file.puts '      </xtce:EntryList>'
          file.puts '    </xtce:CommandContainer>'
          file.puts '  </xtce:MetaCommand>'
          file.puts '</xtce:MetaCommandSet>'
        end
        @pc.process_file(tf.path, 'TGT')
        arg = @pc.commands['TGT']['PKT'].get_item('ARG')
        expect(arg.bit_size).to eql 16
        expect(arg.range).to eql(10..100)
        expect(arg.default).to eql 12
        tf.unlink
      end
    end

    describe "XTCE 1.3 container BinaryEncoding" do
      before(:each) do
        @pc = PacketConfig.new
      end

      it "does not apply a container's size or error detection to a parameter type" do
        # XTCE 1.3 moves error detection to the container's BinaryEncoding (the one on
        # a DataEncoding is deprecated), which also holds the container SizeInBits.
        # Neither describes a parameter type, so neither may change the last type parsed.
        tf = Tempfile.new(['unittest', '.xtce'])
        tf.puts <<~XTCE
          <?xml version="1.0" encoding="UTF-8"?>
          <xtce:SpaceSystem name="DEMO" xmlns:xtce="http://www.omg.org/spec/XTCE/20250214">
            <xtce:TelemetryMetaData>
              <xtce:ParameterTypeSet>
                <xtce:IntegerParameterType name="U16_Type" signed="false">
                  <xtce:IntegerDataEncoding sizeInBits="16" encoding="unsigned"/>
                </xtce:IntegerParameterType>
                <xtce:FloatParameterType name="F32_Type" sizeInBits="32">
                  <xtce:FloatDataEncoding sizeInBits="32"/>
                </xtce:FloatParameterType>
              </xtce:ParameterTypeSet>
              <xtce:ParameterSet>
                <xtce:Parameter name="CRC" parameterTypeRef="U16_Type"/>
                <xtce:Parameter name="VALUE" parameterTypeRef="F32_Type"/>
              </xtce:ParameterSet>
              <xtce:ContainerSet>
                <xtce:SequenceContainer name="STATUS">
                  <xtce:BinaryEncoding>
                    <xtce:ErrorDetectCorrect>
                      <xtce:CRC width="16" parameterRef="CRC">
                        <xtce:Polynomial>1021</xtce:Polynomial>
                      </xtce:CRC>
                    </xtce:ErrorDetectCorrect>
                    <xtce:SizeInBits>
                      <xtce:FixedValue>128</xtce:FixedValue>
                    </xtce:SizeInBits>
                  </xtce:BinaryEncoding>
                  <xtce:EntryList>
                    <xtce:ParameterRefEntry parameterRef="VALUE"/>
                    <xtce:ParameterRefEntry parameterRef="CRC"/>
                  </xtce:EntryList>
                </xtce:SequenceContainer>
              </xtce:ContainerSet>
            </xtce:TelemetryMetaData>
          </xtce:SpaceSystem>
        XTCE
        tf.close
        expect(XtceConverter.schema_errors(tf.path)).to be_empty

        @pc.process_file(tf.path, "DEMO")
        packet = @pc.telemetry["DEMO"]["STATUS"]
        expect(packet.get_item("VALUE").data_type).to eql :FLOAT
        expect(packet.get_item("VALUE").bit_size).to eql 32
        expect(packet.get_item("CRC").data_type).to eql :UINT
        expect(packet.get_item("CRC").bit_offset).to eql 32
        # COSMOS doesn't check the CRC, so it says so
        expect(@pc.warnings.join).to include('COSMOS ignores XTCE ErrorDetectCorrect')
        tf.unlink
      end
    end

    describe "RelativeTimeArgumentType element" do
      before(:each) do
        @pc = PacketConfig.new
      end

      # XTCE 1.2 names the element RelativeTimeAgumentType and 1.3 corrects it to
      # RelativeTimeArgumentType. Both spellings must define the same argument type.
      {
        "http://www.omg.org/spec/XTCE/20180204" => "RelativeTimeAgumentType",
        "http://www.omg.org/spec/XTCE/20250214" => "RelativeTimeArgumentType",
      }.each do |namespace, element|
        it "imports an argument whose type is a #{element}" do
          tf = Tempfile.new(['unittest', '.xtce'])
          tf.puts <<~XTCE
            <?xml version="1.0" encoding="UTF-8"?>
            <xtce:SpaceSystem name="DEMO" xmlns:xtce="#{namespace}">
              <xtce:CommandMetaData>
                <xtce:ArgumentTypeSet>
                  <xtce:#{element} name="DELAY_Type">
                    <xtce:Encoding units="seconds">
                      <xtce:IntegerDataEncoding sizeInBits="32"/>
                    </xtce:Encoding>
                  </xtce:#{element}>
                </xtce:ArgumentTypeSet>
                <xtce:MetaCommandSet>
                  <xtce:MetaCommand name="WAIT">
                    <xtce:ArgumentList>
                      <xtce:Argument name="DELAY" argumentTypeRef="DELAY_Type"/>
                    </xtce:ArgumentList>
                    <xtce:CommandContainer name="WAIT_Container">
                      <xtce:EntryList>
                        <xtce:ArgumentRefEntry argumentRef="DELAY"/>
                      </xtce:EntryList>
                    </xtce:CommandContainer>
                  </xtce:MetaCommand>
                </xtce:MetaCommandSet>
              </xtce:CommandMetaData>
            </xtce:SpaceSystem>
          XTCE
          tf.close
          expect(XtceConverter.schema_errors(tf.path)).to be_empty

          @pc.process_file(tf.path, "DEMO")
          item = @pc.commands["DEMO"]["WAIT"].get_item("DELAY")
          expect(item.data_type).to eql :UINT
          expect(item.bit_size).to eql 32
          tf.unlink
        end
      end
    end

    describe "Comparison on an enumerated parameter" do
      before(:each) do
        @pc = PacketConfig.new
      end

      # The second enumeration label looks like a number but maps to a different raw value
      def enum_comparison_xtce(comparison)
        tf = Tempfile.new(['unittest', '.xtce'])
        tf.puts '<?xml version="1.0" encoding="UTF-8"?>'
        tf.puts '<xtce:SpaceSystem name="DEMO" xmlns:xtce="http://www.omg.org/spec/XTCE/20180204">'
        tf.puts '  <xtce:TelemetryMetaData>'
        tf.puts '    <xtce:ParameterTypeSet>'
        tf.puts '      <xtce:EnumeratedParameterType name="Mode_Type">'
        tf.puts '        <xtce:IntegerDataEncoding sizeInBits="8" encoding="unsigned"/>'
        tf.puts '        <xtce:EnumerationList>'
        tf.puts '          <xtce:Enumeration value="1" label="IDLE"/>'
        tf.puts '          <xtce:Enumeration value="3" label="2"/>'
        tf.puts '        </xtce:EnumerationList>'
        tf.puts '      </xtce:EnumeratedParameterType>'
        tf.puts '      <xtce:IntegerParameterType name="U16_Type">'
        tf.puts '        <xtce:IntegerDataEncoding sizeInBits="16" encoding="unsigned"/>'
        tf.puts '      </xtce:IntegerParameterType>'
        tf.puts '    </xtce:ParameterTypeSet>'
        tf.puts '    <xtce:ParameterSet>'
        tf.puts '      <xtce:Parameter name="MODE" parameterTypeRef="Mode_Type"/>'
        tf.puts '      <xtce:Parameter name="COUNTER" parameterTypeRef="U16_Type"/>'
        tf.puts '    </xtce:ParameterSet>'
        tf.puts '    <xtce:ContainerSet>'
        tf.puts '      <xtce:SequenceContainer name="HEADER" abstract="true">'
        tf.puts '        <xtce:EntryList>'
        tf.puts '          <xtce:ParameterRefEntry parameterRef="MODE"/>'
        tf.puts '        </xtce:EntryList>'
        tf.puts '      </xtce:SequenceContainer>'
        tf.puts '      <xtce:SequenceContainer name="STATUS">'
        tf.puts '        <xtce:EntryList>'
        tf.puts '          <xtce:ParameterRefEntry parameterRef="COUNTER"/>'
        tf.puts '        </xtce:EntryList>'
        tf.puts '        <xtce:BaseContainer containerRef="HEADER">'
        tf.puts '          <xtce:RestrictionCriteria>'
        tf.puts "            #{comparison}"
        tf.puts '          </xtce:RestrictionCriteria>'
        tf.puts '        </xtce:BaseContainer>'
        tf.puts '      </xtce:SequenceContainer>'
        tf.puts '    </xtce:ContainerSet>'
        tf.puts '  </xtce:TelemetryMetaData>'
        tf.puts '</xtce:SpaceSystem>'
        tf.close
        tf
      end

      def mode_id_value(comparison)
        tf = enum_comparison_xtce(comparison)
        @pc.process_file(tf.path, 'DEMO')
        @pc.telemetry['DEMO']['STATUS'].get_item('MODE').id_value
      ensure
        tf&.unlink
      end

      it "resolves an enumeration label to its raw value" do
        expect(mode_id_value('<xtce:Comparison parameterRef="MODE" value="IDLE"/>')).to eql 1
      end

      it "matches the label regardless of case" do
        expect(mode_id_value('<xtce:Comparison parameterRef="MODE" value="idle"/>')).to eql 1
      end

      it "prefers a label that looks like a number when useCalibratedValue is the default" do
        expect(mode_id_value('<xtce:Comparison parameterRef="MODE" value="2"/>')).to eql 3
      end

      it "accepts a raw value that is not a label" do
        expect(mode_id_value('<xtce:Comparison parameterRef="MODE" value="1"/>')).to eql 1
      end

      # XTCE ComparisonType: base 10 unless prefixed by 0x, 0o, or 0b
      it "reads numbers as base 10 unless they have a 0x, 0o, or 0b prefix" do
        expect(mode_id_value('<xtce:Comparison parameterRef="MODE" value="010"/>')).to eql 10
        expect(mode_id_value('<xtce:Comparison parameterRef="MODE" value="08"/>')).to eql 8
        expect(mode_id_value('<xtce:Comparison parameterRef="MODE" value="0x1F"/>')).to eql 31
        expect(mode_id_value('<xtce:Comparison parameterRef="MODE" value="0o17"/>')).to eql 15
        expect(mode_id_value('<xtce:Comparison parameterRef="MODE" value="0b101"/>')).to eql 5
      end

      it "uses the raw value when useCalibratedValue is false" do
        expect(mode_id_value('<xtce:Comparison parameterRef="MODE" value="2" useCalibratedValue="false"/>')).to eql 2
      end

      it "does not look up labels when useCalibratedValue is false" do
        expect { mode_id_value('<xtce:Comparison parameterRef="MODE" value="IDLE" useCalibratedValue="false"/>') }.to raise_error(ArgumentError, "Comparison value 'IDLE' for MODE is not an integer (useCalibratedValue is false)")
      end

      it "raises a clear error for a value that is neither a label nor an integer" do
        expect { mode_id_value('<xtce:Comparison parameterRef="MODE" value="BOGUS"/>') }.to raise_error(ArgumentError, "Comparison value 'BOGUS' for MODE is not a state of MODE or an integer")
      end
    end

    # XTCE 1.3 features COSMOS imports, and the ones it refuses rather than reading
    # wrong. Every file is checked against the 1.3 schema first, so each test is about
    # valid XTCE.
    describe "XTCE 1.3 import" do
      before(:each) do
        @pc = PacketConfig.new
      end

      # validate: false is only for files the 1.3 schema rejects but COSMOS still reads
      def import_xtce(body, validate: true)
        tf = nil
        tf = Tempfile.new(['unittest', '.xtce'])
        tf.puts '<?xml version="1.0" encoding="UTF-8"?>'
        tf.puts '<xtce:SpaceSystem name="DEMO" xmlns:xtce="http://www.omg.org/spec/XTCE/20250214">'
        tf.puts body
        tf.puts '</xtce:SpaceSystem>'
        tf.close
        expect(XtceConverter.schema_errors(tf.path)).to be_empty if validate
        @pc.process_file(tf.path, 'DEMO')
      ensure
        tf&.unlink
      end

      # Telemetry with one container, PKT, holding the given entries
      def telemetry(types, parameters, entries, container: '')
        <<~XTCE
          <xtce:TelemetryMetaData>
            <xtce:ParameterTypeSet>#{types}</xtce:ParameterTypeSet>
            <xtce:ParameterSet>#{parameters}</xtce:ParameterSet>
            <xtce:ContainerSet>
              <xtce:SequenceContainer name="PKT">
                #{container}
                <xtce:EntryList>#{entries}</xtce:EntryList>
              </xtce:SequenceContainer>
            </xtce:ContainerSet>
          </xtce:TelemetryMetaData>
        XTCE
      end

      # One command, CMD, holding the given entries
      def command(types, arguments, entries, significance: '')
        argument_list = arguments.empty? ? '' : "<xtce:ArgumentList>#{arguments}</xtce:ArgumentList>"
        <<~XTCE
          <xtce:CommandMetaData>
            <xtce:ArgumentTypeSet>#{types}</xtce:ArgumentTypeSet>
            <xtce:MetaCommandSet>
              <xtce:MetaCommand name="CMD">
                #{argument_list}
                <xtce:CommandContainer name="CMD_Container">
                  <xtce:EntryList>#{entries}</xtce:EntryList>
                </xtce:CommandContainer>
                #{significance}
              </xtce:MetaCommand>
            </xtce:MetaCommandSet>
          </xtce:CommandMetaData>
        XTCE
      end

      def u8_type(name = 'U8_Type')
        %(<xtce:IntegerParameterType name="#{name}" signed="false"><xtce:IntegerDataEncoding sizeInBits="8"/></xtce:IntegerParameterType>)
      end

      def parameter(name, type)
        %(<xtce:Parameter name="#{name}" parameterTypeRef="#{type}"/>)
      end

      def entry(name, children = '')
        %(<xtce:ParameterRefEntry parameterRef="#{name}">#{children}</xtce:ParameterRefEntry>)
      end

      # A single parameter VALUE of the given type, after an 8 bit LEN
      def import_value(type, value_children = '')
        import_xtce(telemetry(u8_type + type, parameter('LEN', 'U8_Type') + parameter('VALUE', 'VALUE_Type'),
                              entry('LEN') + entry('VALUE', value_children)))
        @pc.telemetry['DEMO']['PKT']
      end

      def int_type(encoding_attributes, children = '')
        %(<xtce:IntegerParameterType name="VALUE_Type"><xtce:IntegerDataEncoding #{encoding_attributes}>#{children}</xtce:IntegerDataEncoding></xtce:IntegerParameterType>)
      end

      ['signMagnitude', 'onesComplement', 'BCD', 'packedBCD'].each do |encoding|
        it "fails on #{encoding} integers, which COSMOS can't read" do
          expect { import_value(int_type(%(sizeInBits="16" encoding="#{encoding}"))) }.to raise_error(RuntimeError, /COSMOS does not support #{encoding} integers/)
        end
      end

      it "reads twosCompliment, the XTCE 1.0 spelling, as signed" do
        import_xtce(telemetry(int_type('sizeInBits="16" encoding="twosCompliment"'), parameter('VALUE', 'VALUE_Type'), entry('VALUE')), validate: false)
        expect(@pc.telemetry['DEMO']['PKT'].get_item('VALUE').data_type).to eql :INT
      end

      it "fails on floats COSMOS can't read" do
        float = ->(attrs) { %(<xtce:FloatParameterType name="VALUE_Type"><xtce:FloatDataEncoding #{attrs}/></xtce:FloatParameterType>) }
        expect { import_value(float.call('encoding="MILSTD_1750A" sizeInBits="32"')) }.to raise_error(RuntimeError, /MILSTD_1750A floats/)
        expect { import_value(float.call('sizeInBits="128"')) }.to raise_error(RuntimeError, /128 bit floats/)
      end

      it "reads a FloatDataEncoding without a size as 32 bits, the schema default" do
        packet = import_value(%(<xtce:FloatParameterType name="VALUE_Type"><xtce:FloatDataEncoding/></xtce:FloatParameterType>))
        expect(packet.get_item('VALUE').bit_size).to eql 32
      end

      it "reads byte orders that are big or little endian and fails on the rest" do
        packet = import_value(int_type('sizeInBits="32" byteOrder="0,1,2,3"'))
        expect(packet.get_item('VALUE').endianness).to eql :LITTLE_ENDIAN
        packet = import_value(int_type('sizeInBits="32" byteOrder="3,2,1,0"'))
        expect(packet.get_item('VALUE').endianness).to eql :BIG_ENDIAN
        expect { import_value(int_type('sizeInBits="32" byteOrder="2,3,0,1"')) }.to raise_error(RuntimeError, /byte order 2,3,0,1/)
        expect { import_value(int_type('sizeInBits="32" bitOrder="leastSignificantBitFirst"')) }.to raise_error(RuntimeError, /least significant bit first/)
      end

      it "keeps a signed integer holding a checksum signed" do
        checksum = '<xtce:ErrorDetectCorrect><xtce:Checksum name="sum16"/></xtce:ErrorDetectCorrect>'
        packet = import_value(int_type('sizeInBits="16" encoding="twosComplement"', checksum))
        expect(packet.get_item('VALUE').data_type).to eql :INT
        expect(@pc.warnings.join).to include('COSMOS ignores XTCE ErrorDetectCorrect')
      end

      it "fails on entries that are only present when a condition is true" do
        condition = '<xtce:IncludeCondition><xtce:Comparison parameterRef="LEN" value="1"/></xtce:IncludeCondition>'
        expect { import_value(u8_type('VALUE_Type'), condition) }.to raise_error(RuntimeError, /only present when a condition is true/)
      end

      it "fails on item locations that come from another item" do
        location = '<xtce:LocationInContainerInBits><xtce:DynamicValue><xtce:ParameterInstanceRef parameterRef="LEN"/></xtce:DynamicValue></xtce:LocationInContainerInBits>'
        expect { import_value(u8_type('VALUE_Type'), location) }.to raise_error(RuntimeError, /locations that come from another item/)
      end

      it "reads a repeated entry as an array" do
        packet = import_value(u8_type('VALUE_Type'), '<xtce:RepeatEntry><xtce:Count><xtce:FixedValue>3</xtce:FixedValue></xtce:Count></xtce:RepeatEntry>')
        expect(packet.get_item('VALUE').array_size).to eql 24

        count = '<xtce:Count><xtce:DynamicValue><xtce:ParameterInstanceRef parameterRef="LEN"/></xtce:DynamicValue></xtce:Count>'
        packet = import_value(u8_type('VALUE_Type'), "<xtce:RepeatEntry>#{count}</xtce:RepeatEntry>")
        expect(packet.get_item('VALUE').variable_bit_size).to eql({ 'length_item_name' => 'LEN', 'length_bits_per_count' => 8, 'length_value_bit_offset' => 0 })
        packet.buffer = "\x02\x0A\x0B"
        expect(packet.read('VALUE')).to eql [10, 11]

        offset = '<xtce:Offset><xtce:FixedValue>8</xtce:FixedValue></xtce:Offset>'
        expect { import_value(u8_type('VALUE_Type'), "<xtce:RepeatEntry><xtce:Count><xtce:FixedValue>3</xtce:FixedValue></xtce:Count>#{offset}</xtce:RepeatEntry>") }.to raise_error(RuntimeError, /space between them/)
      end

      it "reads a string sized by another parameter as VARIABLE_BIT_SIZE" do
        string = <<~XTCE
          <xtce:StringParameterType name="VALUE_Type">
            <xtce:StringDataEncoding>
              <xtce:Variable maxSizeInBits="2040">
                <xtce:DynamicValue>
                  <xtce:ParameterInstanceRef parameterRef="LEN"/>
                  <xtce:LinearAdjustment slope="8"/>
                </xtce:DynamicValue>
                <xtce:TerminationChar>00</xtce:TerminationChar>
              </xtce:Variable>
            </xtce:StringDataEncoding>
          </xtce:StringParameterType>
        XTCE
        import_xtce(telemetry(u8_type + string, parameter('LEN', 'U8_Type') + parameter('VALUE', 'VALUE_Type') + parameter('AFTER', 'U8_Type'),
                              entry('LEN') + entry('VALUE') + entry('AFTER')))
        packet = @pc.telemetry['DEMO']['PKT']
        expect(packet.get_item('VALUE').variable_bit_size).to eql({ 'length_item_name' => 'LEN', 'length_bits_per_count' => 8, 'length_value_bit_offset' => 0 })
        packet.buffer = "\x05HELLO\x2A"
        expect(packet.read('VALUE')).to eql 'HELLO'
        expect(packet.read('AFTER')).to eql 42
      end

      it "fails on a variable sized entry placed before an entry listed earlier" do
        binary = <<~XTCE
          <xtce:BinaryParameterType name="VALUE_Type">
            <xtce:BinaryDataEncoding>
              <xtce:SizeInBits>
                <xtce:DynamicValue>
                  <xtce:ParameterInstanceRef parameterRef="LEN"/>
                  <xtce:LinearAdjustment slope="8"/>
                </xtce:DynamicValue>
              </xtce:SizeInBits>
            </xtce:BinaryDataEncoding>
          </xtce:BinaryParameterType>
        XTCE
        at = ->(bit) { %(<xtce:LocationInContainerInBits referenceLocation="containerStart"><xtce:FixedValue>#{bit}</xtce:FixedValue></xtce:LocationInContainerInBits>) }
        parameters = parameter('LEN', 'U8_Type') + parameter('A', 'U8_Type') + parameter('B', 'U8_Type') + parameter('VALUE', 'VALUE_Type')
        # VALUE follows B, at bit 16, so COSMOS would move A, which is at bit 40 whatever VALUE's size
        expect do
          import_xtce(telemetry(u8_type + binary, parameters, entry('LEN') + entry('A', at.call(40)) + entry('B', at.call(8)) + entry('VALUE')))
        end.to raise_error(RuntimeError, /COSMOS does not support a variable sized entry placed before A, an entry listed earlier/)
      end

      it "fails on an entry at a fixed location after a variable sized entry, which COSMOS would move" do
        binary = <<~XTCE
          <xtce:BinaryParameterType name="VALUE_Type">
            <xtce:BinaryDataEncoding>
              <xtce:SizeInBits>
                <xtce:DynamicValue>
                  <xtce:ParameterInstanceRef parameterRef="LEN"/>
                  <xtce:LinearAdjustment slope="8"/>
                </xtce:DynamicValue>
              </xtce:SizeInBits>
            </xtce:BinaryDataEncoding>
          </xtce:BinaryParameterType>
        XTCE
        at = ->(bit) { %(<xtce:LocationInContainerInBits referenceLocation="containerStart"><xtce:FixedValue>#{bit}</xtce:FixedValue></xtce:LocationInContainerInBits>) }
        after = ->(bits) { %(<xtce:LocationInContainerInBits referenceLocation="previousEntry"><xtce:FixedValue>#{bits}</xtce:FixedValue></xtce:LocationInContainerInBits>) }
        parameters = parameter('LEN', 'U8_Type') + parameter('VALUE', 'VALUE_Type') + parameter('TAIL', 'U8_Type')
        expect do
          import_xtce(telemetry(u8_type + binary, parameters, entry('LEN') + entry('VALUE') + entry('TAIL', at.call(40))))
        end.to raise_error(RuntimeError, /COSMOS does not support an entry at a fixed location after VALUE, a variable sized entry/)

        # An entry measured from the one before it moves with the variable sized entry
        @pc = PacketConfig.new
        import_xtce(telemetry(u8_type + binary, parameters, entry('LEN') + entry('VALUE') + entry('TAIL', after.call(16))))
        packet = @pc.telemetry['DEMO']['PKT']
        packet.buffer = "\x02\x0A\x0B\x00\x00\x2A"
        expect(packet.read('TAIL')).to eql 42

        # An entry at a fixed location before the variable sized entry stays there
        @pc = PacketConfig.new
        import_xtce(telemetry(u8_type + binary, parameters, entry('LEN', at.call(8)) + entry('VALUE', at.call(16)) + entry('TAIL', at.call(0))))
        packet = @pc.telemetry['DEMO']['PKT']
        packet.buffer = "\x2A\x01\x0A"
        expect(packet.read('TAIL')).to eql 42
      end

      it "places an entry after a variable sized entry with an intercept where that entry ends" do
        binary = <<~XTCE
          <xtce:BinaryParameterType name="VALUE_Type">
            <xtce:BinaryDataEncoding>
              <xtce:SizeInBits>
                <xtce:DynamicValue>
                  <xtce:ParameterInstanceRef parameterRef="LEN"/>
                  <xtce:LinearAdjustment slope="8" intercept="16"/>
                </xtce:DynamicValue>
              </xtce:SizeInBits>
            </xtce:BinaryDataEncoding>
          </xtce:BinaryParameterType>
        XTCE
        import_xtce(telemetry(u8_type + binary, parameter('LEN', 'U8_Type') + parameter('VALUE', 'VALUE_Type') + parameter('AFTER', 'U8_Type'),
                              entry('LEN') + entry('VALUE') + entry('AFTER')))
        packet = @pc.telemetry['DEMO']['PKT']
        # LEN 1 makes VALUE 24 bits, so AFTER is at bit 32
        packet.buffer = "\x01\x0A\x0B\x0C\x2A"
        expect(packet.read('VALUE')).to eql "\x0A\x0B\x0C"
        expect(packet.read('AFTER')).to eql 42
      end

      it "fails on a size that comes from an enumerated parameter, which COSMOS reads as a state name" do
        length = <<~XTCE
          <xtce:EnumeratedParameterType name="LEN_Type">
            <xtce:IntegerDataEncoding sizeInBits="8"/>
            <xtce:EnumerationList><xtce:Enumeration value="1" label="ONE"/></xtce:EnumerationList>
          </xtce:EnumeratedParameterType>
        XTCE
        binary = <<~XTCE
          <xtce:BinaryParameterType name="VALUE_Type">
            <xtce:BinaryDataEncoding>
              <xtce:SizeInBits>
                <xtce:DynamicValue>
                  <xtce:ParameterInstanceRef parameterRef="LEN" useCalibratedValue="false"/>
                  <xtce:LinearAdjustment slope="8"/>
                </xtce:DynamicValue>
              </xtce:SizeInBits>
            </xtce:BinaryDataEncoding>
          </xtce:BinaryParameterType>
        XTCE
        expect do
          import_xtce(telemetry(length + binary, parameter('LEN', 'LEN_Type') + parameter('VALUE', 'VALUE_Type'), entry('LEN') + entry('VALUE')))
        end.to raise_error(RuntimeError, /COSMOS can't size an item by LEN, whose states turn its value into a name/)
      end

      it "reads binary data sized by another parameter as VARIABLE_BIT_SIZE" do
        binary = <<~XTCE
          <xtce:BinaryParameterType name="VALUE_Type">
            <xtce:BinaryDataEncoding>
              <xtce:SizeInBits>
                <xtce:DynamicValue>
                  <xtce:ParameterInstanceRef parameterRef="LEN"/>
                  <xtce:LinearAdjustment slope="8" intercept="16"/>
                </xtce:DynamicValue>
              </xtce:SizeInBits>
            </xtce:BinaryDataEncoding>
          </xtce:BinaryParameterType>
        XTCE
        packet = import_value(binary)
        expect(packet.get_item('VALUE').data_type).to eql :BLOCK
        expect(packet.get_item('VALUE').variable_bit_size).to eql({ 'length_item_name' => 'LEN', 'length_bits_per_count' => 8, 'length_value_bit_offset' => 16 })
      end

      it "reads a terminated string at the end of a container and fails on one anywhere else" do
        string = <<~XTCE
          <xtce:StringParameterType name="VALUE_Type">
            <xtce:StringDataEncoding>
              <xtce:Variable maxSizeInBits="800"><xtce:TerminationChar>00</xtce:TerminationChar></xtce:Variable>
            </xtce:StringDataEncoding>
          </xtce:StringParameterType>
        XTCE
        packet = import_value(string)
        expect(packet.get_item('VALUE').bit_size).to eql 0
        expect(packet.get_item('VALUE').data_type).to eql :STRING

        expect do
          import_xtce(telemetry(u8_type + string, parameter('LEN', 'U8_Type') + parameter('VALUE', 'VALUE_Type'), entry('VALUE') + entry('LEN')))
        end.to raise_error(RuntimeError, /VALUE has no size, only a termination character/)

        # Building a container that comes later in the file, for a ContainerRefEntry,
        # must not lose track of the terminated string in the container being built
        later_reference = <<~XTCE
          <xtce:TelemetryMetaData>
            <xtce:ParameterTypeSet>#{u8_type}#{string}</xtce:ParameterTypeSet>
            <xtce:ParameterSet>#{parameter('LEN', 'U8_Type')}#{parameter('VALUE', 'VALUE_Type')}#{parameter('OTHER', 'U8_Type')}</xtce:ParameterSet>
            <xtce:ContainerSet>
              <xtce:SequenceContainer name="PKT">
                <xtce:EntryList>#{entry('VALUE')}<xtce:ContainerRefEntry containerRef="LATER"/>#{entry('LEN')}</xtce:EntryList>
              </xtce:SequenceContainer>
              <xtce:SequenceContainer name="LATER" abstract="true">
                <xtce:EntryList>#{entry('OTHER')}</xtce:EntryList>
              </xtce:SequenceContainer>
            </xtce:ContainerSet>
          </xtce:TelemetryMetaData>
        XTCE
        expect { import_xtce(later_reference) }.to raise_error(RuntimeError, /VALUE has no size, only a termination character/)
      end

      it "fails on strings COSMOS can't read" do
        string = lambda do |encoding_attributes, size|
          %(<xtce:StringParameterType name="VALUE_Type"><xtce:StringDataEncoding #{encoding_attributes}>#{size}</xtce:StringDataEncoding></xtce:StringParameterType>)
        end
        fixed = '<xtce:SizeInBits><xtce:Fixed><xtce:FixedValue>64</xtce:FixedValue></xtce:Fixed><xtce:TerminationChar>0A</xtce:TerminationChar></xtce:SizeInBits>'
        expect { import_value(string.call('', fixed)) }.to raise_error(RuntimeError, /termination character other than 00 \(0A\)/)
        leading = '<xtce:Variable maxSizeInBits="64"><xtce:LeadingSize sizeInBitsOfSizeTag="8"/></xtce:Variable>'
        expect { import_value(string.call('', leading)) }.to raise_error(RuntimeError, /start with their own length/)
        utf16 = '<xtce:SizeInBits><xtce:Fixed><xtce:FixedValue>64</xtce:FixedValue></xtce:Fixed></xtce:SizeInBits>'
        expect { import_value(string.call('encoding="UTF-16"', utf16)) }.to raise_error(RuntimeError, /UTF-16 strings/)
      end

      it "reads an array's size from its type when the entry has no DimensionList" do
        array = <<~XTCE
          <xtce:ArrayParameterType name="VALUE_Type" arrayTypeRef="U8_Type">
            <xtce:DimensionList>
              <xtce:Dimension>
                <xtce:StartingIndex><xtce:FixedValue>0</xtce:FixedValue></xtce:StartingIndex>
                <xtce:EndingIndex><xtce:FixedValue>9</xtce:FixedValue></xtce:EndingIndex>
              </xtce:Dimension>
            </xtce:DimensionList>
          </xtce:ArrayParameterType>
        XTCE
        import_xtce(telemetry(u8_type + array, parameter('A', 'VALUE_Type') + parameter('B', 'VALUE_Type'),
                              '<xtce:ArrayParameterRefEntry parameterRef="A"/>' + entry('B')))
        packet = @pc.telemetry['DEMO']['PKT']
        expect(packet.get_item('A').array_size).to eql 80
        # A plain ParameterRefEntry can reference an array parameter too
        expect(packet.get_item('B').array_size).to eql 80
        expect(packet.get_item('B').bit_offset).to eql 80
      end

      it "reads a spline of straight lines as a segmented polynomial" do
        spline = <<~XTCE
          <xtce:DefaultCalibrator>
            <xtce:SplineCalibrator>
              <xtce:SplinePoint raw="0" calibrated="0"/>
              <xtce:SplinePoint raw="10" calibrated="100"/>
              <xtce:SplinePoint raw="20" calibrated="150"/>
            </xtce:SplineCalibrator>
          </xtce:DefaultCalibrator>
        XTCE
        packet = import_value(int_type('sizeInBits="8"', spline))
        expect(packet.get_item('VALUE').read_conversion).to be_a(SegmentedPolynomialConversion)
        packet.buffer = "\x00\x05"
        expect(packet.read('VALUE')).to eql 50.0
        packet.buffer = "\x00\x0F"
        expect(packet.read('VALUE')).to eql 125.0

        expect { import_value(int_type('sizeInBits="8"', spline.sub('<xtce:SplineCalibrator>', '<xtce:SplineCalibrator order="2">'))) }.to raise_error(RuntimeError, /order 2 spline calibrators/)
      end

      it "fails on math operation calibrators" do
        math = '<xtce:DefaultCalibrator><xtce:MathOperationCalibrator><xtce:ThisParameterOperand/><xtce:ValueOperand>2</xtce:ValueOperand><xtce:Operator>*</xtce:Operator></xtce:MathOperationCalibrator></xtce:DefaultCalibrator>'
        expect { import_value(int_type('sizeInBits="8"', math)) }.to raise_error(RuntimeError, /math operation calibrators/)
      end

      describe "context calibrators" do
        def context(parameter_ref, value, coefficient)
          <<~XTCE
            <xtce:ContextCalibrator>
              <xtce:ContextMatch>
                <xtce:Comparison parameterRef="#{parameter_ref}" useCalibratedValue="false" comparisonOperator="&gt;=" value="#{value}"/>
              </xtce:ContextMatch>
              <xtce:Calibrator>
                <xtce:PolynomialCalibrator><xtce:Term coefficient="#{coefficient}" exponent="1"/></xtce:PolynomialCalibrator>
              </xtce:Calibrator>
            </xtce:ContextCalibrator>
          XTCE
        end

        it "reads ones on the item's own raw value as a segmented polynomial" do
          contexts = "<xtce:ContextCalibratorList>#{context('VALUE', 100, 2)}#{context('VALUE', 0, 1)}</xtce:ContextCalibratorList>"
          packet = import_value(int_type('sizeInBits="8"', contexts))
          packet.buffer = "\x00\x0A"
          expect(packet.read('VALUE')).to eql 10.0
          packet.buffer = "\x00\x96"
          expect(packet.read('VALUE')).to eql 300.0
        end

        it "fails on ones that depend on another parameter" do
          contexts = "<xtce:ContextCalibratorList>#{context('LEN', 1, 2)}</xtce:ContextCalibratorList>"
          expect { import_value(int_type('sizeInBits="8"', contexts)) }.to raise_error(RuntimeError, /only supports context calibrators that compare VALUE's own raw value/)
        end

        it "fails clearly on one in a command rather than crashing" do
          contexts = "<xtce:ContextCalibratorList>#{context('LEN', 1, 2)}</xtce:ContextCalibratorList>"
          type = %(<xtce:IntegerArgumentType name="A_Type"><xtce:IntegerDataEncoding sizeInBits="8">#{contexts}</xtce:IntegerDataEncoding></xtce:IntegerArgumentType>)
          expect do
            import_xtce(command(type, '<xtce:Argument name="A" argumentTypeRef="A_Type"/>', '<xtce:ArgumentRefEntry argumentRef="A"/>'))
          end.to raise_error(RuntimeError, /COSMOS does not support context calibrators on arguments/)
        end
      end

      it "reads time units, scale and offset" do
        time = <<~XTCE
          <xtce:RelativeTimeParameterType name="VALUE_Type">
            <xtce:Encoding units="milliseconds" scale="0.5" offset="10">
              <xtce:IntegerDataEncoding sizeInBits="16"/>
            </xtce:Encoding>
          </xtce:RelativeTimeParameterType>
        XTCE
        packet = import_value(time)
        item = packet.get_item('VALUE')
        expect(item.units).to eql 'ms'
        expect(item.units_full).to eql 'milliseconds'
        packet.buffer = "\x00\x00\x64"
        expect(packet.read('VALUE')).to eql 60.0
      end

      it "reads a UNIX absolute time as a COSMOS time and warns about other epochs" do
        time = lambda do |epoch|
          <<~XTCE
            <xtce:AbsoluteTimeParameterType name="VALUE_Type">
              <xtce:Encoding units="seconds"><xtce:IntegerDataEncoding sizeInBits="32"/></xtce:Encoding>
              <xtce:ReferenceTime><xtce:Epoch>#{epoch}</xtce:Epoch></xtce:ReferenceTime>
            </xtce:AbsoluteTimeParameterType>
          XTCE
        end
        packet = import_value(time.call('UNIX'))
        expect(packet.get_item('VALUE').read_conversion).to be_a(UnixTimeConversion)

        packet = import_value(time.call('TAI'))
        expect(packet.get_item('VALUE').read_conversion).to be_nil
        expect(@pc.warnings.join).to include('as a number of seconds since the TAI epoch')
      end

      it "reads alarms as limits COSMOS checks" do
        alarm = <<~XTCE
          <xtce:DefaultAlarm minViolations="2">
            <xtce:StaticAlarmRanges>
              <xtce:WatchRange minInclusive="10" maxInclusive="90"/>
              <xtce:CriticalRange minInclusive="0" maxInclusive="100"/>
            </xtce:StaticAlarmRanges>
          </xtce:DefaultAlarm>
        XTCE
        packet = import_value(%(<xtce:IntegerParameterType name="VALUE_Type"><xtce:IntegerDataEncoding sizeInBits="8"/>#{alarm}</xtce:IntegerParameterType>))
        item = packet.get_item('VALUE')
        # COSMOS has no watch level, so the watch range stands in for the warning range
        expect(item.limits.values[:DEFAULT]).to eql [0.0, 10.0, 90.0, 100.0]
        expect(item.limits.persistence_setting).to eql 2
        expect(item.limits.enabled).to be true
        expect(@pc.warnings.join).to include('WatchRange is used as yellow')
        expect(packet.limits_items).to include(item)

        disabled = import_value(%(<xtce:IntegerParameterType name="VALUE_Type"><xtce:IntegerDataEncoding sizeInBits="8"/>#{alarm.sub('minViolations="2"', 'disabled="true"')}</xtce:IntegerParameterType>))
        expect(disabled.get_item('VALUE').limits.enabled).to be false
      end

      it "reads enumeration alarms as state colors COSMOS checks" do
        enumerated = <<~XTCE
          <xtce:EnumeratedParameterType name="VALUE_Type">
            <xtce:IntegerDataEncoding sizeInBits="8"/>
            <xtce:EnumerationList>
              <xtce:Enumeration value="0" label="OK"/>
              <xtce:Enumeration value="1" label="HOT"/>
              <xtce:Enumeration value="2" label="FIRE"/>
            </xtce:EnumerationList>
            <xtce:DefaultAlarm>
              <xtce:EnumerationAlarmList>
                <xtce:EnumerationAlarm alarmLevel="normal" enumerationLabel="OK"/>
                <xtce:EnumerationAlarm alarmLevel="warning" enumerationLabel="HOT"/>
                <xtce:EnumerationAlarm alarmLevel="critical" enumerationLabel="FIRE"/>
              </xtce:EnumerationAlarmList>
            </xtce:DefaultAlarm>
          </xtce:EnumeratedParameterType>
        XTCE
        packet = import_value(enumerated)
        item = packet.get_item('VALUE')
        expect(item.state_colors).to eql({ 'OK' => :GREEN, 'HOT' => :YELLOW, 'FIRE' => :RED })
        packet.buffer = "\x00\x02"
        packet.check_limits
        expect(item.limits.state).to eql :RED
      end

      it "skips context alarms rather than letting them replace the default alarm" do
        alarms = <<~XTCE
          <xtce:DefaultAlarm>
            <xtce:StaticAlarmRanges><xtce:WarningRange minInclusive="10" maxInclusive="90"/></xtce:StaticAlarmRanges>
          </xtce:DefaultAlarm>
          <xtce:ContextAlarmList>
            <xtce:ContextAlarm>
              <xtce:StaticAlarmRanges><xtce:WarningRange minInclusive="40" maxInclusive="50"/></xtce:StaticAlarmRanges>
              <xtce:ContextMatch><xtce:Comparison parameterRef="LEN" value="1"/></xtce:ContextMatch>
            </xtce:ContextAlarm>
          </xtce:ContextAlarmList>
        XTCE
        packet = import_value(%(<xtce:IntegerParameterType name="VALUE_Type"><xtce:IntegerDataEncoding sizeInBits="8"/>#{alarms}</xtce:IntegerParameterType>))
        expect(packet.get_item('VALUE').limits.values[:DEFAULT]).to eql [nil, 10.0, 90.0, nil]
        expect(@pc.warnings.join).to include('COSMOS ignores XTCE ContextAlarmList')
      end

      it "reads a NumberFormat as a format string" do
        format = '<xtce:ToString><xtce:NumberFormat minimumFractionDigits="2" maximumFractionDigits="2" positiveSuffix=" V" negativeSuffix=" V"/></xtce:ToString>'
        packet = import_value(%(<xtce:FloatParameterType name="VALUE_Type"><xtce:FloatDataEncoding/>#{format}</xtce:FloatParameterType>))
        expect(packet.get_item('VALUE').format_string).to eql '%.2f V'
        format = '<xtce:ToString><xtce:NumberFormat numberBase="Hexadecimal" minimumIntegerDigits="4"/></xtce:ToString>'
        packet = import_value(%(<xtce:IntegerParameterType name="VALUE_Type"><xtce:IntegerDataEncoding sizeInBits="16"/>#{format}</xtce:IntegerParameterType>))
        expect(packet.get_item('VALUE').format_string).to eql '%04x'
      end

      it "ignores a NumberFormat with thousands grouping, whichever way true is written" do
        ['true', '1'].each do |grouping|
          @pc = PacketConfig.new
          format = %(<xtce:ToString><xtce:NumberFormat showThousandsGrouping="#{grouping}"/></xtce:ToString>)
          packet = import_value(%(<xtce:IntegerParameterType name="VALUE_Type"><xtce:IntegerDataEncoding sizeInBits="16"/>#{format}</xtce:IntegerParameterType>))
          expect(packet.get_item('VALUE').format_string).to be_nil
          expect(@pc.warnings.join).to include("COSMOS can't write this NumberFormat as a format string")
        end
        ['false', '0'].each do |grouping|
          @pc = PacketConfig.new
          format = %(<xtce:ToString><xtce:NumberFormat showThousandsGrouping="#{grouping}"/></xtce:ToString>)
          packet = import_value(%(<xtce:IntegerParameterType name="VALUE_Type"><xtce:IntegerDataEncoding sizeInBits="16"/>#{format}</xtce:IntegerParameterType>))
          expect(packet.get_item('VALUE').format_string).to eql '%d'
        end
      end

      it "ignores a NumberFormat whose prefix or suffix has a line break, which would split its FORMAT_STRING line" do
        ['positivePrefix="&#10;" negativePrefix="&#10;-"', 'positiveSuffix="&#13;V" negativeSuffix="&#13;V"'].each do |affixes|
          @pc = PacketConfig.new
          format = %(<xtce:ToString><xtce:NumberFormat #{affixes}/></xtce:ToString>)
          packet = import_value(%(<xtce:IntegerParameterType name="VALUE_Type"><xtce:IntegerDataEncoding sizeInBits="16"/>#{format}</xtce:IntegerParameterType>))
          expect(packet.get_item('VALUE').format_string).to be_nil
          expect(@pc.warnings.join).to include("COSMOS can't write this NumberFormat as a format string")
        end
      end

      it "registers only the limits sets of telemetry that is imported" do
        type = <<~XTCE
          <xtce:IntegerParameterType name="COLD_Type">
            <xtce:AncillaryDataSet><xtce:AncillaryData name="COSMOS">LIMITS COLD 1 ENABLED 1 2 8 9</xtce:AncillaryData></xtce:AncillaryDataSet>
            <xtce:IntegerDataEncoding sizeInBits="8"/>
          </xtce:IntegerParameterType>
        XTCE
        containers = lambda do |base|
          <<~XTCE
            <xtce:TelemetryMetaData>
              <xtce:ParameterTypeSet>#{u8_type}#{type}</xtce:ParameterTypeSet>
              <xtce:ParameterSet>#{parameter('LEN', 'U8_Type')}#{parameter('TEMP', 'COLD_Type')}</xtce:ParameterSet>
              <xtce:ContainerSet>
                <xtce:SequenceContainer name="ABSTRACT" abstract="true"><xtce:EntryList>#{entry('TEMP')}</xtce:EntryList></xtce:SequenceContainer>
                <xtce:SequenceContainer name="PKT"><xtce:EntryList>#{entry('LEN')}</xtce:EntryList>#{base}</xtce:SequenceContainer>
              </xtce:ContainerSet>
            </xtce:TelemetryMetaData>
          XTCE
        end
        # The abstract container is removed, and the set only it uses with it
        import_xtce(containers.call(''))
        expect(@pc.limits_sets).to eql [:DEFAULT]

        # A packet based on the abstract container keeps the set
        @pc = PacketConfig.new
        import_xtce(containers.call('<xtce:BaseContainer containerRef="ABSTRACT"/>'))
        expect(@pc.telemetry['DEMO']['PKT'].get_item('TEMP').limits.values.keys).to include(:COLD)
        expect(@pc.limits_sets).to eql [:DEFAULT, :COLD]
      end

      it "reads a type's baseType" do
        types = <<~XTCE
          <xtce:IntegerParameterType name="BASE_Type">
            <xtce:UnitSet><xtce:Unit description="Volts">V</xtce:Unit></xtce:UnitSet>
            <xtce:IntegerDataEncoding sizeInBits="16" encoding="twosComplement" byteOrder="leastSignificantByteFirst"/>
          </xtce:IntegerParameterType>
          <xtce:IntegerParameterType name="VALUE_Type" baseType="BASE_Type">
            <xtce:IntegerDataEncoding sizeInBits="32" encoding="twosComplement" byteOrder="leastSignificantByteFirst"/>
          </xtce:IntegerParameterType>
        XTCE
        item = import_value(types).get_item('VALUE')
        expect(item.units).to eql 'V'
        expect(item.bit_size).to eql 32
        expect(item.data_type).to eql :INT
        expect(item.endianness).to eql :LITTLE_ENDIAN
      end

      it "reads ALLOW_SHORT AncillaryData on a container" do
        container = '<xtce:AncillaryDataSet><xtce:AncillaryData name="ALLOW_SHORT">true</xtce:AncillaryData></xtce:AncillaryDataSet>'
        import_xtce(telemetry(u8_type, parameter('LEN', 'U8_Type'), entry('LEN'), container: container))
        expect(@pc.telemetry['DEMO']['PKT'].short_buffer_allowed).to be true
      end

      it "refuses COSMOS AncillaryData keywords that would load code" do
        ancillary = '<xtce:AncillaryDataSet><xtce:AncillaryData name="COSMOS">READ_CONVERSION evil.rb</xtce:AncillaryData></xtce:AncillaryDataSet>'
        type = %(<xtce:IntegerParameterType name="VALUE_Type">#{ancillary}<xtce:IntegerDataEncoding sizeInBits="8"/></xtce:IntegerParameterType>)
        expect { import_value(type) }.to raise_error(RuntimeError, /AncillaryData keyword READ_CONVERSION is not supported/)
      end

      it "fails on identifying a container with anything but ==" do
        types = u8_type
        container = <<~XTCE
          <xtce:SequenceContainer name="BASE" abstract="true">
            <xtce:EntryList>#{entry('LEN')}</xtce:EntryList>
          </xtce:SequenceContainer>
          <xtce:SequenceContainer name="PKT">
            <xtce:EntryList/>
            <xtce:BaseContainer containerRef="BASE">
              <xtce:RestrictionCriteria><xtce:Comparison parameterRef="LEN" value="1" comparisonOperator="&gt;"/></xtce:RestrictionCriteria>
            </xtce:BaseContainer>
          </xtce:SequenceContainer>
        XTCE
        body = <<~XTCE
          <xtce:TelemetryMetaData>
            <xtce:ParameterTypeSet>#{types}</xtce:ParameterTypeSet>
            <xtce:ParameterSet>#{parameter('LEN', 'U8_Type')}</xtce:ParameterSet>
            <xtce:ContainerSet>#{container}</xtce:ContainerSet>
          </xtce:TelemetryMetaData>
        XTCE
        expect { import_xtce(body) }.to raise_error(RuntimeError, /identifying a container with a > comparison/)
      end

      it "reads the XML Schema booleans 1 and 0" do
        alarm = '<xtce:DefaultAlarm disabled="1"><xtce:StaticAlarmRanges><xtce:WarningRange minInclusive="10" maxInclusive="90"/></xtce:StaticAlarmRanges></xtce:DefaultAlarm>'
        packet = import_value(%(<xtce:IntegerParameterType name="VALUE_Type"><xtce:IntegerDataEncoding sizeInBits="8"/>#{alarm}</xtce:IntegerParameterType>))
        expect(packet.get_item('VALUE').limits.enabled).to be false

        # useCalibratedValue="0" is the raw value, which COSMOS can't size an item by
        # when the length item has a conversion
        len_type = '<xtce:IntegerParameterType name="LEN_Type" signed="false"><xtce:IntegerDataEncoding sizeInBits="8">' \
                   '<xtce:DefaultCalibrator><xtce:PolynomialCalibrator><xtce:Term coefficient="2" exponent="1"/></xtce:PolynomialCalibrator></xtce:DefaultCalibrator>' \
                   '</xtce:IntegerDataEncoding></xtce:IntegerParameterType>'
        binary = '<xtce:BinaryParameterType name="VALUE_Type"><xtce:BinaryDataEncoding><xtce:SizeInBits><xtce:DynamicValue>' \
                 '<xtce:ParameterInstanceRef parameterRef="LEN" useCalibratedValue="0"/>' \
                 '</xtce:DynamicValue></xtce:SizeInBits></xtce:BinaryDataEncoding></xtce:BinaryParameterType>'
        expect do
          import_xtce(telemetry(len_type + binary, parameter('LEN', 'LEN_Type') + parameter('VALUE', 'VALUE_Type'), entry('LEN') + entry('VALUE')))
        end.to raise_error(RuntimeError, /not the raw value/)

        # An abstract="0" container is a packet
        body = telemetry(u8_type, parameter('LEN', 'U8_Type'), entry('LEN')).sub('<xtce:SequenceContainer name="PKT">', '<xtce:SequenceContainer name="PKT" abstract="0">')
        import_xtce(body)
        expect(@pc.telemetry['DEMO']['PKT']).not_to be_nil
      end

      it "doesn't let a container add entries after a terminated string it inherits" do
        string = '<xtce:StringParameterType name="STR_Type"><xtce:StringDataEncoding><xtce:Variable maxSizeInBits="800"><xtce:TerminationChar>00</xtce:TerminationChar></xtce:Variable></xtce:StringDataEncoding></xtce:StringParameterType>'
        containers = lambda do |child_entries|
          <<~XTCE
            <xtce:TelemetryMetaData>
              <xtce:ParameterTypeSet>#{u8_type}#{string}</xtce:ParameterTypeSet>
              <xtce:ParameterSet>#{parameter('STR', 'STR_Type')}#{parameter('AFTER', 'U8_Type')}</xtce:ParameterSet>
              <xtce:ContainerSet>
                <xtce:SequenceContainer name="BASE" abstract="true">
                  <xtce:EntryList>#{entry('STR')}</xtce:EntryList>
                </xtce:SequenceContainer>
                <xtce:SequenceContainer name="PKT">
                  <xtce:EntryList>#{child_entries}</xtce:EntryList>
                  <xtce:BaseContainer containerRef="BASE"/>
                </xtce:SequenceContainer>
              </xtce:ContainerSet>
            </xtce:TelemetryMetaData>
          XTCE
        end
        expect { import_xtce(containers.call(entry('AFTER'))) }.to raise_error(RuntimeError, /STR has no size, only a termination character/)
        import_xtce(containers.call(''))
        expect(@pc.telemetry['DEMO']['PKT'].get_item('STR').data_type).to eql :STRING
      end

      it "doesn't size an item by an argument when the reference is to a parameter" do
        string = '<xtce:StringArgumentType name="STR_Type"><xtce:StringDataEncoding><xtce:Variable maxSizeInBits="800">' \
                 '<xtce:DynamicValue><xtce:ParameterInstanceRef parameterRef="LEN"/><xtce:LinearAdjustment slope="8"/></xtce:DynamicValue>' \
                 '<xtce:TerminationChar>00</xtce:TerminationChar></xtce:Variable></xtce:StringDataEncoding></xtce:StringArgumentType>'
        len = '<xtce:IntegerArgumentType name="LEN_Type"><xtce:IntegerDataEncoding sizeInBits="8"/></xtce:IntegerArgumentType>'
        arguments = '<xtce:Argument name="LEN" argumentTypeRef="LEN_Type"/><xtce:Argument name="STR" argumentTypeRef="STR_Type"/>'
        entries = '<xtce:ArgumentRefEntry argumentRef="LEN"/><xtce:ArgumentRefEntry argumentRef="STR"/>'
        expect { import_xtce(command(len + string, arguments, entries)) }.to raise_error(RuntimeError, /the size comes from parameter LEN.*but LEN in this packet is an argument/)

        @pc = PacketConfig.new
        import_xtce(command(len + string.sub('ParameterInstanceRef parameterRef', 'ArgumentInstanceRef argumentRef'), arguments, entries))
        expect(@pc.commands['DEMO']['CMD'].get_item('STR').variable_bit_size['length_item_name']).to eql 'LEN'
      end

      it "reads enumeration alarms on labels that aren't upper case" do
        enumerated = <<~XTCE
          <xtce:EnumeratedParameterType name="VALUE_Type">
            <xtce:IntegerDataEncoding sizeInBits="8"/>
            <xtce:EnumerationList>
              <xtce:Enumeration value="0" label="ok"/>
              <xtce:Enumeration value="1" label="Fire"/>
            </xtce:EnumerationList>
            <xtce:DefaultAlarm>
              <xtce:EnumerationAlarmList>
                <xtce:EnumerationAlarm alarmLevel="normal" enumerationLabel="ok"/>
                <xtce:EnumerationAlarm alarmLevel="critical" enumerationLabel="Fire"/>
              </xtce:EnumerationAlarmList>
            </xtce:DefaultAlarm>
          </xtce:EnumeratedParameterType>
        XTCE
        expect(import_value(enumerated).get_item('VALUE').state_colors).to eql({ 'OK' => :GREEN, 'FIRE' => :RED })
      end

      it "leaves out disabled enumeration alarms and warns about their persistence" do
        enumerated = lambda do |alarm_attributes|
          <<~XTCE
            <xtce:EnumeratedParameterType name="VALUE_Type">
              <xtce:IntegerDataEncoding sizeInBits="8"/>
              <xtce:EnumerationList><xtce:Enumeration value="0" label="OK"/><xtce:Enumeration value="1" label="FIRE"/></xtce:EnumerationList>
              <xtce:DefaultAlarm #{alarm_attributes}>
                <xtce:EnumerationAlarmList><xtce:EnumerationAlarm alarmLevel="critical" enumerationLabel="FIRE"/></xtce:EnumerationAlarmList>
              </xtce:DefaultAlarm>
            </xtce:EnumeratedParameterType>
          XTCE
        end
        item = import_value(enumerated.call('disabled="true"')).get_item('VALUE')
        expect(item.state_colors).to be_nil
        expect(@pc.warnings.join).to include("can't keep state colors disabled")

        @pc = PacketConfig.new
        item = import_value(enumerated.call('minViolations="3"')).get_item('VALUE')
        expect(item.state_colors).to eql({ 'FIRE' => :RED })
        expect(item.limits.persistence_setting).to eql 1
        expect(@pc.warnings.join).to include('COSMOS ignores XTCE DefaultAlarm minViolations')
      end

      it "keeps exclusive alarm bounds out of the alarm range" do
        alarm = '<xtce:DefaultAlarm><xtce:StaticAlarmRanges><xtce:WarningRange minExclusive="10" maxExclusive="90"/><xtce:CriticalRange minInclusive="0" maxInclusive="100"/></xtce:StaticAlarmRanges></xtce:DefaultAlarm>'
        packet = import_value(%(<xtce:IntegerParameterType name="VALUE_Type"><xtce:IntegerDataEncoding sizeInBits="8"/>#{alarm}</xtce:IntegerParameterType>))
        item = packet.get_item('VALUE')
        expect(item.limits.values[:DEFAULT]).to eql [0.0, 9.0, 91.0, 100.0]
        packet.buffer = "\x00\x5A"
        packet.check_limits
        expect(item.limits.state).to eql :GREEN

        packet = import_value(%(<xtce:FloatParameterType name="VALUE_Type"><xtce:FloatDataEncoding/>#{alarm}</xtce:FloatParameterType>))
        expect(packet.get_item('VALUE').limits.values[:DEFAULT]).to eql [0.0, 10.0.prev_float, 90.0.next_float, 100.0]
      end

      it "reads a calibrator that starts with an AncillaryDataSet" do
        calibrator = '<xtce:DefaultCalibrator><xtce:AncillaryDataSet><xtce:AncillaryData name="NOTE">x</xtce:AncillaryData></xtce:AncillaryDataSet>' \
                     '<xtce:PolynomialCalibrator><xtce:Term coefficient="2" exponent="1"/></xtce:PolynomialCalibrator></xtce:DefaultCalibrator>'
        packet = import_value(int_type('sizeInBits="8"', calibrator))
        packet.buffer = "\x00\x05"
        expect(packet.read('VALUE')).to eql 10.0
      end

      it "reads a UNIX time with the default scale and offset written out as a COSMOS time" do
        time = <<~XTCE
          <xtce:AbsoluteTimeParameterType name="VALUE_Type">
            <xtce:Encoding units="seconds" scale="1" offset="0"><xtce:IntegerDataEncoding sizeInBits="32"/></xtce:Encoding>
            <xtce:ReferenceTime><xtce:Epoch>UNIX</xtce:Epoch></xtce:ReferenceTime>
          </xtce:AbsoluteTimeParameterType>
        XTCE
        expect(import_value(time).get_item('VALUE').read_conversion).to be_a(UnixTimeConversion)
      end

      it "allows for rounding in a size from a decimal slope" do
        binary = lambda do |slope|
          '<xtce:BinaryParameterType name="VALUE_Type"><xtce:BinaryDataEncoding><xtce:SizeInBits><xtce:DynamicValue>' \
            "<xtce:ParameterInstanceRef parameterRef=\"LEN\"/><xtce:LinearAdjustment slope=\"#{slope}\"/>" \
            '</xtce:DynamicValue></xtce:SizeInBits></xtce:BinaryDataEncoding></xtce:BinaryParameterType>'
        end
        packet = import_value(binary.call('8.000000000000002'))
        expect(packet.get_item('VALUE').variable_bit_size['length_bits_per_count']).to eql 8
        expect { import_value(binary.call('2.5')) }.to raise_error(RuntimeError, /whole number of bits per count/)
      end

      it "uses a fixed size a type declares over the dynamic size of its baseType" do
        types = <<~XTCE
          <xtce:BinaryParameterType name="BASE_Type">
            <xtce:BinaryDataEncoding><xtce:SizeInBits><xtce:DynamicValue><xtce:ParameterInstanceRef parameterRef="LEN"/><xtce:LinearAdjustment slope="8"/></xtce:DynamicValue></xtce:SizeInBits></xtce:BinaryDataEncoding>
          </xtce:BinaryParameterType>
          <xtce:BinaryParameterType name="VALUE_Type" baseType="BASE_Type">
            <xtce:BinaryDataEncoding><xtce:SizeInBits><xtce:FixedValue>16</xtce:FixedValue></xtce:SizeInBits></xtce:BinaryDataEncoding>
          </xtce:BinaryParameterType>
        XTCE
        item = import_value(types).get_item('VALUE')
        expect(item.variable_bit_size).to be_nil
        expect(item.bit_size).to eql 16
      end

      it "resolves a qualified baseType only when one type has its name" do
        types = lambda do |extra|
          <<~XTCE
            <xtce:IntegerParameterType name="BASE_Type"><xtce:IntegerDataEncoding sizeInBits="16"/></xtce:IntegerParameterType>
            #{extra}
            <xtce:IntegerParameterType name="VALUE_Type" baseType="/DEMO/BASE_Type"/>
          XTCE
        end
        expect(import_value(types.call('')).get_item('VALUE').bit_size).to eql 16

        # SUB has its own BASE_Type, so which one /DEMO/BASE_Type names depends on the
        # SpaceSystem, which COSMOS doesn't keep track of
        sub = <<~XTCE
          <xtce:SpaceSystem name="SUB">
            <xtce:TelemetryMetaData>
              <xtce:ParameterTypeSet>
                <xtce:IntegerParameterType name="BASE_Type"><xtce:IntegerDataEncoding sizeInBits="8"/></xtce:IntegerParameterType>
                <xtce:IntegerParameterType name="SUB_Type" baseType="/DEMO/BASE_Type"/>
              </xtce:ParameterTypeSet>
            </xtce:TelemetryMetaData>
          </xtce:SpaceSystem>
        XTCE
        expect do
          import_xtce(telemetry(u8_type + types.call(''), parameter('LEN', 'U8_Type') + parameter('VALUE', 'VALUE_Type'), entry('LEN') + entry('VALUE')) + sub)
        end.to raise_error(RuntimeError, %r{qualified baseType /DEMO/BASE_Type, since more than one type is named BASE_Type})
      end

      it "doesn't resolve a qualified baseType when a type of the same name comes later in the file" do
        types = <<~XTCE
          <xtce:IntegerParameterType name="BASE_Type"><xtce:IntegerDataEncoding sizeInBits="8"/></xtce:IntegerParameterType>
          <xtce:IntegerParameterType name="VALUE_Type" baseType="/DEMO/OTHER/BASE_Type"/>
        XTCE
        other = <<~XTCE
          <xtce:SpaceSystem name="OTHER">
            <xtce:TelemetryMetaData>
              <xtce:ParameterTypeSet>
                <xtce:IntegerParameterType name="BASE_Type"><xtce:IntegerDataEncoding sizeInBits="16"/></xtce:IntegerParameterType>
              </xtce:ParameterTypeSet>
            </xtce:TelemetryMetaData>
          </xtce:SpaceSystem>
        XTCE
        expect do
          import_xtce(telemetry(u8_type + types, parameter('LEN', 'U8_Type') + parameter('VALUE', 'VALUE_Type'), entry('LEN') + entry('VALUE')) + other)
        end.to raise_error(RuntimeError, %r{qualified baseType /DEMO/OTHER/BASE_Type, since more than one type is named BASE_Type})
      end

      it "doesn't let a ContainerRefEntry add entries after a terminated string" do
        string = '<xtce:StringParameterType name="STR_Type"><xtce:StringDataEncoding><xtce:Variable maxSizeInBits="800"><xtce:TerminationChar>00</xtce:TerminationChar></xtce:Variable></xtce:StringDataEncoding></xtce:StringParameterType>'
        body = <<~XTCE
          <xtce:TelemetryMetaData>
            <xtce:ParameterTypeSet>#{u8_type}#{string}</xtce:ParameterTypeSet>
            <xtce:ParameterSet>#{parameter('STR', 'STR_Type')}#{parameter('AFTER', 'U8_Type')}</xtce:ParameterSet>
            <xtce:ContainerSet>
              <xtce:SequenceContainer name="BASE" abstract="true">
                <xtce:EntryList>#{entry('STR')}</xtce:EntryList>
              </xtce:SequenceContainer>
              <xtce:SequenceContainer name="MORE" abstract="true">
                <xtce:EntryList>#{entry('AFTER')}</xtce:EntryList>
              </xtce:SequenceContainer>
              <xtce:SequenceContainer name="PKT">
                <xtce:EntryList><xtce:ContainerRefEntry containerRef="MORE"/></xtce:EntryList>
                <xtce:BaseContainer containerRef="BASE"/>
              </xtce:SequenceContainer>
            </xtce:ContainerSet>
          </xtce:TelemetryMetaData>
        XTCE
        expect { import_xtce(body) }.to raise_error(RuntimeError, /STR has no size, only a termination character/)
      end

      it "doesn't round a slope that is a fraction of a bit away from a whole number" do
        binary = '<xtce:BinaryParameterType name="VALUE_Type"><xtce:BinaryDataEncoding><xtce:SizeInBits><xtce:DynamicValue>' \
                 '<xtce:ParameterInstanceRef parameterRef="LEN"/><xtce:LinearAdjustment slope="1000000000.5"/>' \
                 '</xtce:DynamicValue></xtce:SizeInBits></xtce:BinaryDataEncoding></xtce:BinaryParameterType>'
        expect { import_value(binary) }.to raise_error(RuntimeError, /whole number of bits per count/)
      end

      it "clears the state colors a type inherits when its own enumeration alarms are disabled" do
        enumerated = lambda do |name, base, alarm_attributes|
          <<~XTCE
            <xtce:EnumeratedParameterType name="#{name}" #{base}>
              <xtce:IntegerDataEncoding sizeInBits="8"/>
              <xtce:EnumerationList><xtce:Enumeration value="0" label="OK"/><xtce:Enumeration value="1" label="FIRE"/></xtce:EnumerationList>
              <xtce:DefaultAlarm #{alarm_attributes} defaultAlarmLevel="warning">
                <xtce:EnumerationAlarmList><xtce:EnumerationAlarm alarmLevel="critical" enumerationLabel="FIRE"/></xtce:EnumerationAlarmList>
              </xtce:DefaultAlarm>
            </xtce:EnumeratedParameterType>
          XTCE
        end
        item = import_value(enumerated.call('BASE_Type', '', '') + enumerated.call('VALUE_Type', 'baseType="BASE_Type"', 'disabled="true"')).get_item('VALUE')
        expect(item.state_colors).to be_nil
      end

      describe "commands" do
        def arg_type(name = 'A_Type', attributes = '')
          %(<xtce:IntegerArgumentType name="#{name}" #{attributes}><xtce:IntegerDataEncoding sizeInBits="8"/></xtce:IntegerArgumentType>)
        end

        it "reads a FixedValueEntry as an argument that can only hold its value" do
          import_xtce(command(arg_type, '<xtce:Argument name="A" argumentTypeRef="A_Type"/>',
                              '<xtce:FixedValueEntry name="SYNC" binaryValue="1ACF" sizeInBits="16"/><xtce:ArgumentRefEntry argumentRef="A"/>'))
          packet = @pc.commands['DEMO']['CMD']
          sync = packet.get_item('SYNC')
          expect(sync.bit_offset).to eql 0
          expect(sync.bit_size).to eql 16
          expect(sync.default).to eql 0x1ACF
          expect(sync.range).to eql 0x1ACF..0x1ACF
          expect(packet.get_item('A').bit_offset).to eql 16
        end

        it "reads DefaultSignificance as HAZARDOUS or RESTRICTED" do
          import_xtce(command(arg_type, '', '', significance: '<xtce:DefaultSignificance consequenceLevel="critical" reasonForWarning="Fires the thruster"/>'))
          packet = @pc.commands['DEMO']['CMD']
          expect(packet.hazardous).to be true
          expect(packet.hazardous_description).to eql 'Fires the thruster'

          @pc = PacketConfig.new
          import_xtce(command(arg_type, '', '', significance: '<xtce:DefaultSignificance consequenceLevel="vital"/>'))
          expect(@pc.commands['DEMO']['CMD'].hazardous).to be_falsey
          expect(@pc.commands['DEMO']['CMD'].restricted).to be true
        end

        it "uses an Argument's initialValue over its type's" do
          import_xtce(command(arg_type('A_Type', 'initialValue="1"'), '<xtce:Argument name="A" argumentTypeRef="A_Type" initialValue="7"/>',
                              '<xtce:ArgumentRefEntry argumentRef="A"/>'))
          expect(@pc.commands['DEMO']['CMD'].get_item('A').default).to eql 7
        end

        it "places a FixedValueEntry at the bit where the previous entry ends" do
          nibble = '<xtce:IntegerArgumentType name="N_Type"><xtce:IntegerDataEncoding sizeInBits="4"/></xtce:IntegerArgumentType>'
          location = '<xtce:LocationInContainerInBits referenceLocation="previousEntry"><xtce:FixedValue>0</xtce:FixedValue></xtce:LocationInContainerInBits>'
          import_xtce(command(nibble, '<xtce:Argument name="N" argumentTypeRef="N_Type"/>',
                              %(<xtce:ArgumentRefEntry argumentRef="N"/><xtce:FixedValueEntry name="F" binaryValue="0A" sizeInBits="4">#{location}</xtce:FixedValueEntry>)))
          expect(@pc.commands['DEMO']['CMD'].get_item('F').bit_offset).to eql 4
        end

        it "measures previousEntry from the entry before it, not from the end of the packet" do
          start = ->(bits) { %(<xtce:LocationInContainerInBits referenceLocation="containerStart"><xtce:FixedValue>#{bits}</xtce:FixedValue></xtce:LocationInContainerInBits>) }
          previous = '<xtce:LocationInContainerInBits referenceLocation="previousEntry"><xtce:FixedValue>0</xtce:FixedValue></xtce:LocationInContainerInBits>'
          arguments = '<xtce:Argument name="A" argumentTypeRef="A_Type"/><xtce:Argument name="B" argumentTypeRef="A_Type"/>'
          entries = %(<xtce:ArgumentRefEntry argumentRef="A">#{start.call(24)}</xtce:ArgumentRefEntry>) +
                    %(<xtce:ArgumentRefEntry argumentRef="B">#{start.call(0)}</xtce:ArgumentRefEntry>) +
                    %(<xtce:FixedValueEntry name="F" binaryValue="AA" sizeInBits="8">#{previous}</xtce:FixedValueEntry>) +
                    '<xtce:FixedValueEntry name="G" binaryValue="BB" sizeInBits="8"/>'
          import_xtce(command(arg_type, arguments, entries))
          packet = @pc.commands['DEMO']['CMD']
          expect(packet.get_item('F').bit_offset).to eql 8
          expect(packet.get_item('G').bit_offset).to eql 16
          expect(packet.get_item('A').bit_offset).to eql 24
        end

        it "fails on a referenceLocation the schema doesn't have" do
          location = '<xtce:LocationInContainerInBits referenceLocation="middle"><xtce:FixedValue>0</xtce:FixedValue></xtce:LocationInContainerInBits>'
          expect do
            import_xtce(command(arg_type, '<xtce:Argument name="A" argumentTypeRef="A_Type"/>', %(<xtce:ArgumentRefEntry argumentRef="A">#{location}</xtce:ArgumentRefEntry>)), validate: false)
          end.to raise_error(RuntimeError, /unknown referenceLocation middle/)
        end

        it "needs a binaryValue with enough bits for a FixedValueEntry of any size" do
          expect do
            import_xtce(command(arg_type, '', '<xtce:FixedValueEntry name="F" binaryValue="01" sizeInBits="16"/>'))
          end.to raise_error(RuntimeError, /needs a binaryValue of at least 2 bytes/)
        end

        it "doesn't give a FixedValueEntry the name of an argument after it" do
          import_xtce(command(arg_type, '<xtce:Argument name="FIXED_VALUE" argumentTypeRef="A_Type"/>',
                              '<xtce:FixedValueEntry binaryValue="AA" sizeInBits="8"/><xtce:ArgumentRefEntry argumentRef="FIXED_VALUE"/>'))
          packet = @pc.commands['DEMO']['CMD']
          expect(packet.get_item('FIXED_VALUE_1').default).to eql 0xAA
          expect(packet.get_item('FIXED_VALUE_1').bit_offset).to eql 0
          expect(packet.get_item('FIXED_VALUE').bit_offset).to eql 8
        end

        it "drops the bits of a FixedValueEntry's value beyond its size" do
          import_xtce(command(arg_type, '', '<xtce:FixedValueEntry name="F" binaryValue="FA" sizeInBits="4"/>'))
          item = @pc.commands['DEMO']['CMD'].get_item('F')
          expect(item.default).to eql 0xA
          expect(item.range).to eql 0xA..0xA
        end

        it "splits a FixedValueEntry longer than 64 bits into values that can't be changed" do
          import_xtce(command(arg_type, '<xtce:Argument name="A" argumentTypeRef="A_Type"/>',
                              '<xtce:FixedValueEntry name="SYNC" binaryValue="FF0102030405060708090A" sizeInBits="72"/><xtce:ArgumentRefEntry argumentRef="A"/>'))
          packet = @pc.commands['DEMO']['CMD']
          high = packet.get_item('SYNC')
          low = packet.get_item('SYNC_1')
          expect([high.bit_offset, high.bit_size, high.data_type, high.range]).to eql [0, 8, :UINT, 0x02..0x02]
          expect([low.bit_offset, low.bit_size, low.data_type, low.range]).to eql [8, 64, :UINT, 0x030405060708090A..0x030405060708090A]
          expect(packet.get_item('A').bit_offset).to eql 72
          packet.restore_defaults
          expect(packet.buffer[0, 9]).to eql "\x02\x03\x04\x05\x06\x07\x08\x09\x0A"

          @pc = PacketConfig.new
          expect do
            import_xtce(command(arg_type, '', '<xtce:FixedValueEntry name="SYNC" binaryValue="0102" sizeInBits="72"/>'))
          end.to raise_error(RuntimeError, /needs a binaryValue of at least 9 bytes/)
        end

        it "keeps exclusive float bounds out of an argument's range" do
          float = lambda do |size|
            %(<xtce:FloatArgumentType name="A_Type"><xtce:FloatDataEncoding sizeInBits="#{size}"/><xtce:ValidRangeSet><xtce:ValidRange minExclusive="0" maxExclusive="10"/></xtce:ValidRangeSet></xtce:FloatArgumentType>)
          end
          import_xtce(command(float.call(64), '<xtce:Argument name="A" argumentTypeRef="A_Type"/>', '<xtce:ArgumentRefEntry argumentRef="A"/>'))
          expect(@pc.commands['DEMO']['CMD'].get_item('A').range).to eql((0.0.next_float)..(10.0.prev_float))

          @pc = PacketConfig.new
          import_xtce(command(float.call(32), '<xtce:Argument name="A" argumentTypeRef="A_Type"/>', '<xtce:ArgumentRefEntry argumentRef="A"/>'))
          range = @pc.commands['DEMO']['CMD'].get_item('A').range
          expect(range.last).to eql [0x411FFFFF].pack('N').unpack1('g')
          expect(range.first).to eql [1].pack('N').unpack1('g')
        end

        it "fails on a ValidRangeSet of more than one range, which COSMOS can't check" do
          type = '<xtce:IntegerArgumentType name="A_Type"><xtce:IntegerDataEncoding sizeInBits="8"/><xtce:ValidRangeSet>' \
                 '<xtce:ValidRange minInclusive="1" maxInclusive="2"/><xtce:ValidRange minInclusive="10" maxInclusive="20"/></xtce:ValidRangeSet></xtce:IntegerArgumentType>'
          expect do
            import_xtce(command(type, '<xtce:Argument name="A" argumentTypeRef="A_Type"/>', '<xtce:ArgumentRefEntry argumentRef="A"/>'))
          end.to raise_error(RuntimeError, /one range, not the 2 ranges of A_Type's ValidRangeSet/)
        end

        it "writes an argument with a time scale and offset by inverting them" do
          time = '<xtce:RelativeTimeArgumentType name="A_Type"><xtce:Encoding units="seconds" scale="2" offset="10"><xtce:IntegerDataEncoding sizeInBits="16"/></xtce:Encoding></xtce:RelativeTimeArgumentType>'
          import_xtce(command(time, '<xtce:Argument name="A" argumentTypeRef="A_Type"/>', '<xtce:ArgumentRefEntry argumentRef="A"/>'))
          packet = @pc.commands['DEMO']['CMD']
          packet.write('A', 14)
          expect(packet.read('A', :RAW)).to eql 2
        end

        it "checks an argument with a time scale and offset in time units" do
          time = '<xtce:RelativeTimeArgumentType name="A_Type"><xtce:Encoding units="seconds" scale="2" offset="100"><xtce:IntegerDataEncoding sizeInBits="8"/></xtce:Encoding></xtce:RelativeTimeArgumentType>'
          import_xtce(command(time, '<xtce:Argument name="A" argumentTypeRef="A_Type"/>', '<xtce:ArgumentRefEntry argumentRef="A"/>'))
          commands = Commands.new(@pc)
          # Raw 0 to 255 is 100 to 610 seconds
          expect(commands.build_cmd('DEMO', 'CMD', { 'A' => 300 }).read('A', :RAW)).to eql 100
          expect(commands.build_cmd('DEMO', 'CMD', { 'A' => 610 }).read('A', :RAW)).to eql 255
          expect { commands.build_cmd('DEMO', 'CMD', { 'A' => 612 }) }.to raise_error(RangeError, /not in valid range of 100.0 to 610.0/)
          # With no initialValue the default is the time raw 0 stands for
          expect(@pc.commands['DEMO']['CMD'].get_item('A').default).to eql 100.0
          expect(commands.build_cmd('DEMO', 'CMD', {}).read('A', :RAW)).to eql 0
        end

        it "defaults a float argument with a time scale and offset to the time raw 0 stands for" do
          time = '<xtce:RelativeTimeArgumentType name="A_Type"><xtce:Encoding units="seconds" scale="2" offset="100"><xtce:FloatDataEncoding sizeInBits="64"/></xtce:Encoding></xtce:RelativeTimeArgumentType>'
          import_xtce(command(time, '<xtce:Argument name="A" argumentTypeRef="A_Type"/>', '<xtce:ArgumentRefEntry argumentRef="A"/>'))
          expect(@pc.commands['DEMO']['CMD'].get_item('A').default).to eql 100.0
          expect(Commands.new(@pc).build_cmd('DEMO', 'CMD', {}).read('A', :RAW)).to eql 0.0

          # An initialValue is a time, not a raw value
          @pc = PacketConfig.new
          import_xtce(command(time, '<xtce:Argument name="A" argumentTypeRef="A_Type" initialValue="110"/>', '<xtce:ArgumentRefEntry argumentRef="A"/>'))
          expect(Commands.new(@pc).build_cmd('DEMO', 'CMD', {}).read('A', :RAW)).to eql 5.0
        end

        it "keeps a calibrated argument's exclusive bounds next to them however they are written" do
          calibrator = '<xtce:DefaultCalibrator><xtce:PolynomialCalibrator><xtce:Term coefficient="0.5" exponent="1"/></xtce:PolynomialCalibrator></xtce:DefaultCalibrator>'
          # A calibrated value can be fractional, so the bound steps to the next float
          # whether it is written as an integer or not
          ['10', '10.0'].each do |bound|
            @pc = PacketConfig.new
            type = %(<xtce:FloatArgumentType name="A_Type"><xtce:IntegerDataEncoding sizeInBits="16">#{calibrator}</xtce:IntegerDataEncoding>) +
                   %(<xtce:ValidRangeSet><xtce:ValidRange minExclusive="#{bound}" maxExclusive="100"/></xtce:ValidRangeSet></xtce:FloatArgumentType>)
            import_xtce(command(type, '<xtce:Argument name="A" argumentTypeRef="A_Type"/>', '<xtce:ArgumentRefEntry argumentRef="A"/>'))
            expect(@pc.commands['DEMO']['CMD'].get_item('A').range).to eql((10.0.next_float)..(100.0.prev_float))
          end

          # Without a calibrator an integer bound still steps by one. The 1.3 schema has
          # no exclusive bounds for an integer argument, but COSMOS reads them.
          @pc = PacketConfig.new
          type = '<xtce:IntegerArgumentType name="A_Type"><xtce:IntegerDataEncoding sizeInBits="16"/>' \
                 '<xtce:ValidRangeSet><xtce:ValidRange minExclusive="10" maxExclusive="100"/></xtce:ValidRangeSet></xtce:IntegerArgumentType>'
          import_xtce(command(type, '<xtce:Argument name="A" argumentTypeRef="A_Type"/>', '<xtce:ArgumentRefEntry argumentRef="A"/>'), validate: false)
          expect(@pc.commands['DEMO']['CMD'].get_item('A').range).to eql(11..99)
        end

        it "applies a COSMOS STATE line to an argument with units" do
          type = <<~XTCE
            <xtce:EnumeratedArgumentType name="A_Type">
              <xtce:AncillaryDataSet><xtce:AncillaryData name="COSMOS">STATE ON 1 HAZARDOUS zap</xtce:AncillaryData></xtce:AncillaryDataSet>
              <xtce:UnitSet><xtce:Unit description="Volts">V</xtce:Unit></xtce:UnitSet>
              <xtce:IntegerDataEncoding sizeInBits="8"/>
              <xtce:EnumerationList><xtce:Enumeration value="1" label="ON"/></xtce:EnumerationList>
            </xtce:EnumeratedArgumentType>
          XTCE
          import_xtce(command(type, '<xtce:Argument name="A" argumentTypeRef="A_Type"/>', '<xtce:ArgumentRefEntry argumentRef="A"/>'))
          item = @pc.commands['DEMO']['CMD'].get_item('A')
          expect(item.hazardous['ON']).to eql 'zap'
          expect(item.units).to eql 'V'
        end

        describe "significance" do
          def inherited_significance(base_significance, child_significance = '')
            <<~XTCE
              <xtce:CommandMetaData>
                <xtce:MetaCommandSet>
                  <xtce:MetaCommand name="BASE" abstract="true">
                    <xtce:CommandContainer name="BASE_Container"><xtce:EntryList/></xtce:CommandContainer>
                    #{base_significance}
                  </xtce:MetaCommand>
                  <xtce:MetaCommand name="CHILD">
                    <xtce:BaseMetaCommand metaCommandRef="BASE"/>
                    <xtce:CommandContainer name="CHILD_Container"><xtce:EntryList/></xtce:CommandContainer>
                    #{child_significance}
                  </xtce:MetaCommand>
                </xtce:MetaCommandSet>
              </xtce:CommandMetaData>
            XTCE
          end

          it "inherits DefaultSignificance from the BaseMetaCommand" do
            import_xtce(inherited_significance('<xtce:DefaultSignificance consequenceLevel="critical" reasonForWarning="Fires"/>'))
            child = @pc.commands['DEMO']['CHILD']
            expect(child.hazardous).to be true
            expect(child.hazardous_description).to eql 'Fires'

            @pc = PacketConfig.new
            import_xtce(inherited_significance('<xtce:DefaultSignificance consequenceLevel="vital"/>'))
            expect(@pc.commands['DEMO']['CHILD'].restricted).to be true
          end

          it "uses a command's own DefaultSignificance, even normal, over its base's" do
            import_xtce(inherited_significance('<xtce:DefaultSignificance consequenceLevel="critical" reasonForWarning="Fires"/>',
                                               '<xtce:DefaultSignificance consequenceLevel="normal"/>'))
            child = @pc.commands['DEMO']['CHILD']
            expect(child.hazardous).to be false
            expect(child.hazardous_description).to be_nil
          end

          it "writes a reason for warning with line breaks on one line of a definition file" do
            significance = '<xtce:DefaultSignificance consequenceLevel="critical" reasonForWarning="Fires&#10;  PROCESSOR EVIL evil.rb"/>'
            import_xtce(command(arg_type, '', '', significance: significance))
            packet = @pc.commands['DEMO']['CMD']
            expect(packet.hazardous_description).to eql 'Fires   PROCESSOR EVIL evil.rb'
            expect(packet.to_config(:COMMAND).lines.grep(/PROCESSOR/)).to eql ["  HAZARDOUS \"Fires   PROCESSOR EVIL evil.rb\"\n"]
          end
        end
      end
    end

    describe "references to definitions later in the file" do
      before(:each) do
        @pc = PacketConfig.new
      end

      def later_reference_file(containers, space_system = "TGT")
        telemetry_file(space_system) do |file|
          file.puts '<xtce:ParameterTypeSet>'
          file.puts '  <xtce:IntegerParameterType name="U8_Type" signed="false">'
          file.puts '    <xtce:IntegerDataEncoding sizeInBits="8" encoding="unsigned"/>'
          file.puts '  </xtce:IntegerParameterType>'
          file.puts '</xtce:ParameterTypeSet>'
          file.puts '<xtce:ParameterSet>'
          file.puts '  <xtce:Parameter name="APID" parameterTypeRef="U8_Type"/>'
          file.puts '  <xtce:Parameter name="SEQ" parameterTypeRef="U8_Type"/>'
          file.puts '  <xtce:Parameter name="DATA" parameterTypeRef="U8_Type"/>'
          file.puts '</xtce:ParameterSet>'
          file.puts '<xtce:ContainerSet>'
          file.puts containers
          file.puts '</xtce:ContainerSet>'
        end
      end

      it "resolves a ContainerRefEntry to a later container through a chain of references" do
        tf = later_reference_file(<<~XML)
          <xtce:SequenceContainer name="PKT">
            <xtce:EntryList>
              <xtce:ContainerRefEntry containerRef="PRIMARY"/>
              <xtce:ParameterRefEntry parameterRef="DATA"/>
            </xtce:EntryList>
          </xtce:SequenceContainer>
          <xtce:SequenceContainer name="PRIMARY" abstract="true">
            <xtce:EntryList>
              <xtce:ParameterRefEntry parameterRef="SEQ"/>
            </xtce:EntryList>
            <xtce:BaseContainer containerRef="HEADER"/>
          </xtce:SequenceContainer>
          <xtce:SequenceContainer name="HEADER" abstract="true">
            <xtce:EntryList>
              <xtce:ParameterRefEntry parameterRef="APID"/>
            </xtce:EntryList>
          </xtce:SequenceContainer>
        XML
        @pc.process_file(tf.path, 'TGT')
        expect(@pc.telemetry['TGT'].keys).to eql ['PKT']
        packet = @pc.telemetry['TGT']['PKT']
        expect(packet.get_item('APID').bit_offset).to eql 0
        expect(packet.get_item('SEQ').bit_offset).to eql 8
        expect(packet.get_item('DATA').bit_offset).to eql 16
        tf.unlink
      end

      it "resolves a BaseContainer to a later container" do
        tf = later_reference_file(<<~XML)
          <xtce:SequenceContainer name="PKT">
            <xtce:EntryList>
              <xtce:ParameterRefEntry parameterRef="DATA"/>
            </xtce:EntryList>
            <xtce:BaseContainer containerRef="HEADER">
              <xtce:RestrictionCriteria>
                <xtce:ComparisonList>
                  <xtce:Comparison parameterRef="APID" value="5"/>
                </xtce:ComparisonList>
              </xtce:RestrictionCriteria>
            </xtce:BaseContainer>
          </xtce:SequenceContainer>
          <xtce:SequenceContainer name="HEADER" abstract="true">
            <xtce:EntryList>
              <xtce:ParameterRefEntry parameterRef="APID"/>
            </xtce:EntryList>
          </xtce:SequenceContainer>
        XML
        @pc.process_file(tf.path, 'TGT')
        packet = @pc.telemetry['TGT']['PKT']
        expect(packet.get_item('APID').bit_offset).to eql 0
        expect(packet.get_item('APID').id_value).to eql 5
        expect(packet.get_item('DATA').bit_offset).to eql 8
        tf.unlink
      end

      it "resolves a container, parameter, and type in a later SpaceSystem" do
        tf = Tempfile.new(['unittest', '.xtce'])
        tf.puts <<~XML
          <?xml version="1.0" encoding="UTF-8"?>
          <xtce:SpaceSystem name="ROOT" xmlns:xtce="http://www.omg.org/spec/XTCE/20180204">
            <xtce:TelemetryMetaData>
              <xtce:ParameterTypeSet>
                <xtce:IntegerParameterType name="U8_Type" signed="false">
                  <xtce:IntegerDataEncoding sizeInBits="8" encoding="unsigned"/>
                </xtce:IntegerParameterType>
              </xtce:ParameterTypeSet>
              <xtce:ParameterSet>
                <xtce:Parameter name="DATA" parameterTypeRef="U8_Type"/>
              </xtce:ParameterSet>
              <xtce:ContainerSet>
                <xtce:SequenceContainer name="PKT">
                  <xtce:EntryList>
                    <xtce:ContainerRefEntry containerRef="SUB_HEADER"/>
                    <xtce:ParameterRefEntry parameterRef="DATA"/>
                  </xtce:EntryList>
                </xtce:SequenceContainer>
              </xtce:ContainerSet>
            </xtce:TelemetryMetaData>
            <xtce:SpaceSystem name="SUB">
              <xtce:TelemetryMetaData>
                <xtce:ParameterTypeSet>
                  <xtce:IntegerParameterType name="U16_Type" signed="false">
                    <xtce:IntegerDataEncoding sizeInBits="16" encoding="unsigned"/>
                  </xtce:IntegerParameterType>
                </xtce:ParameterTypeSet>
                <xtce:ParameterSet>
                  <xtce:Parameter name="APID" parameterTypeRef="U16_Type"/>
                </xtce:ParameterSet>
                <xtce:ContainerSet>
                  <xtce:SequenceContainer name="SUB_HEADER" abstract="true">
                    <xtce:EntryList>
                      <xtce:ParameterRefEntry parameterRef="APID"/>
                    </xtce:EntryList>
                  </xtce:SequenceContainer>
                  <xtce:SequenceContainer name="SUB_PKT">
                    <xtce:EntryList/>
                    <xtce:BaseContainer containerRef="SUB_HEADER"/>
                  </xtce:SequenceContainer>
                </xtce:ContainerSet>
              </xtce:TelemetryMetaData>
            </xtce:SpaceSystem>
          </xtce:SpaceSystem>
        XML
        tf.close
        @pc.process_file(tf.path, nil)
        packet = @pc.telemetry['ROOT']['PKT']
        expect(packet.get_item('APID').bit_offset).to eql 0
        expect(packet.get_item('APID').bit_size).to eql 16
        expect(packet.get_item('DATA').bit_offset).to eql 16
        expect(@pc.telemetry['SUB'].keys).to eql ['SUB_PKT']
        expect(@pc.telemetry['SUB']['SUB_PKT'].get_item('APID').bit_size).to eql 16
        tf.unlink
      end

      it "defines a later container under the target name given to process_file" do
        tf = later_reference_file(<<~XML, "XTCE_NAME")
          <xtce:SequenceContainer name="PKT">
            <xtce:EntryList>
              <xtce:ParameterRefEntry parameterRef="DATA"/>
            </xtce:EntryList>
            <xtce:BaseContainer containerRef="HEADER"/>
          </xtce:SequenceContainer>
          <xtce:SequenceContainer name="HEADER">
            <xtce:EntryList>
              <xtce:ParameterRefEntry parameterRef="APID"/>
            </xtce:EntryList>
          </xtce:SequenceContainer>
        XML
        @pc.process_file(tf.path, 'TGT')
        expect(@pc.telemetry.keys).to_not include('XTCE_NAME')
        expect(@pc.telemetry['TGT'].keys.sort).to eql ['HEADER', 'PKT']
        tf.unlink
      end

      it "resolves a BaseMetaCommand to a later MetaCommand" do
        tf = command_file("TGT") do |file|
          file.puts <<~XML
            <xtce:ArgumentTypeSet>
              <xtce:IntegerArgumentType name="U8_Type" signed="false">
                <xtce:IntegerDataEncoding sizeInBits="8" encoding="unsigned"/>
              </xtce:IntegerArgumentType>
            </xtce:ArgumentTypeSet>
            <xtce:MetaCommandSet>
              <xtce:MetaCommand name="CMD">
                <xtce:BaseMetaCommand metaCommandRef="CMD_BASE"/>
              </xtce:MetaCommand>
              <xtce:MetaCommand name="CMD_BASE" abstract="true">
                <xtce:ArgumentList>
                  <xtce:Argument name="OPCODE" argumentTypeRef="U8_Type"/>
                </xtce:ArgumentList>
                <xtce:CommandContainer name="CMD_BASE_Container">
                  <xtce:EntryList>
                    <xtce:ArgumentRefEntry argumentRef="OPCODE"/>
                  </xtce:EntryList>
                </xtce:CommandContainer>
              </xtce:MetaCommand>
            </xtce:MetaCommandSet>
          XML
        end
        @pc.process_file(tf.path, 'TGT')
        expect(@pc.commands['TGT'].keys).to eql ['CMD']
        expect(@pc.commands['TGT']['CMD'].get_item('OPCODE').bit_size).to eql 8
        tf.unlink
      end

      it "sorts the items of a packet once rather than per item copied out of order" do
        comparisons = 0
        allow_any_instance_of(StructureItem).to receive(:<=>).and_wrap_original do |method, other|
          comparisons += 1
          method.call(other)
        end
        tf = telemetry_file("TGT") do |file|
          file.puts '<xtce:ParameterTypeSet>'
          file.puts '  <xtce:IntegerParameterType name="U8_Type" signed="false">'
          file.puts '    <xtce:IntegerDataEncoding sizeInBits="8" encoding="unsigned"/>'
          file.puts '  </xtce:IntegerParameterType>'
          file.puts '</xtce:ParameterTypeSet>'
          file.puts '<xtce:ParameterSet>'
          201.times { |i| file.puts "  <xtce:Parameter name=\"P#{i}\" parameterTypeRef=\"U8_Type\"/>" }
          file.puts '</xtce:ParameterSet>'
          file.puts '<xtce:ContainerSet>'
          file.puts '  <xtce:SequenceContainer name="SUB" abstract="true">'
          file.puts '    <xtce:EntryList>'
          200.times { |i| file.puts "      <xtce:ParameterRefEntry parameterRef=\"P#{i}\"/>" }
          file.puts '    </xtce:EntryList>'
          file.puts '  </xtce:SequenceContainer>'
          file.puts '  <xtce:SequenceContainer name="PKT">'
          file.puts '    <xtce:EntryList>'
          file.puts '      <xtce:ParameterRefEntry parameterRef="P200">'
          file.puts '        <xtce:LocationInContainerInBits referenceLocation="containerStart"><xtce:FixedValue>1600</xtce:FixedValue></xtce:LocationInContainerInBits>'
          file.puts '      </xtce:ParameterRefEntry>'
          file.puts '      <xtce:ContainerRefEntry containerRef="SUB"/>'
          file.puts '    </xtce:EntryList>'
          file.puts '  </xtce:SequenceContainer>'
          file.puts '</xtce:ContainerSet>'
        end
        @pc.process_file(tf.path, 'TGT')
        offsets = @pc.telemetry['TGT']['PKT'].sorted_items.reject { |item| item.data_type == :DERIVED }.map(&:bit_offset)
        expect(offsets).to eql((0..200).map { |i| i * 8 })
        expect(comparisons).to be < 10_000
        tf.unlink
      end

      it "still raises on a reference to a container that doesn't exist" do
        tf = later_reference_file(<<~XML)
          <xtce:SequenceContainer name="PKT">
            <xtce:EntryList>
              <xtce:ContainerRefEntry containerRef="MISSING"/>
            </xtce:EntryList>
          </xtce:SequenceContainer>
        XML
        expect { @pc.process_file(tf.path, 'TGT') }.to raise_error(RuntimeError, "Unknown ContainerRefEntry: MISSING")
        tf.unlink
      end

      def xtce_tempfile(xml)
        tf = Tempfile.new(['unittest', '.xtce'])
        tf.puts '<?xml version="1.0" encoding="UTF-8"?>'
        tf.puts xml
        tf.close
        tf
      end

      it "uses the type defined before a packet when a later SpaceSystem reuses the type name" do
        tf = xtce_tempfile(<<~XML)
          <xtce:SpaceSystem name="ROOT" xmlns:xtce="http://www.omg.org/spec/XTCE/20180204">
            <xtce:TelemetryMetaData>
              <xtce:ParameterTypeSet>
                <xtce:IntegerParameterType name="U_Type" signed="false">
                  <xtce:IntegerDataEncoding sizeInBits="8" encoding="unsigned"/>
                </xtce:IntegerParameterType>
              </xtce:ParameterTypeSet>
              <xtce:ParameterSet>
                <xtce:Parameter name="P" parameterTypeRef="U_Type"/>
              </xtce:ParameterSet>
              <xtce:ContainerSet>
                <xtce:SequenceContainer name="PKT">
                  <xtce:EntryList>
                    <xtce:ParameterRefEntry parameterRef="P"/>
                  </xtce:EntryList>
                </xtce:SequenceContainer>
              </xtce:ContainerSet>
            </xtce:TelemetryMetaData>
            <xtce:CommandMetaData>
              <xtce:ArgumentTypeSet>
                <xtce:IntegerArgumentType name="U_Arg_Type" signed="false">
                  <xtce:IntegerDataEncoding sizeInBits="8" encoding="unsigned"/>
                </xtce:IntegerArgumentType>
              </xtce:ArgumentTypeSet>
              <xtce:MetaCommandSet>
                <xtce:MetaCommand name="CMD">
                  <xtce:ArgumentList>
                    <xtce:Argument name="A" argumentTypeRef="U_Arg_Type"/>
                  </xtce:ArgumentList>
                  <xtce:CommandContainer name="CMD_Container">
                    <xtce:EntryList>
                      <xtce:ArgumentRefEntry argumentRef="A"/>
                    </xtce:EntryList>
                  </xtce:CommandContainer>
                </xtce:MetaCommand>
              </xtce:MetaCommandSet>
            </xtce:CommandMetaData>
            <xtce:SpaceSystem name="SUB">
              <xtce:TelemetryMetaData>
                <xtce:ParameterTypeSet>
                  <xtce:IntegerParameterType name="U_Type" signed="false">
                    <xtce:IntegerDataEncoding sizeInBits="16" encoding="unsigned"/>
                  </xtce:IntegerParameterType>
                </xtce:ParameterTypeSet>
                <xtce:ParameterSet>
                  <xtce:Parameter name="Q" parameterTypeRef="U_Type"/>
                </xtce:ParameterSet>
                <xtce:ContainerSet>
                  <xtce:SequenceContainer name="SUB_PKT">
                    <xtce:EntryList>
                      <xtce:ParameterRefEntry parameterRef="Q"/>
                    </xtce:EntryList>
                  </xtce:SequenceContainer>
                </xtce:ContainerSet>
              </xtce:TelemetryMetaData>
              <xtce:CommandMetaData>
                <xtce:ArgumentTypeSet>
                  <xtce:IntegerArgumentType name="U_Arg_Type" signed="false">
                    <xtce:IntegerDataEncoding sizeInBits="16" encoding="unsigned"/>
                  </xtce:IntegerArgumentType>
                </xtce:ArgumentTypeSet>
                <xtce:MetaCommandSet>
                  <xtce:MetaCommand name="SUB_CMD">
                    <xtce:ArgumentList>
                      <xtce:Argument name="B" argumentTypeRef="U_Arg_Type"/>
                    </xtce:ArgumentList>
                    <xtce:CommandContainer name="SUB_CMD_Container">
                      <xtce:EntryList>
                        <xtce:ArgumentRefEntry argumentRef="B"/>
                      </xtce:EntryList>
                    </xtce:CommandContainer>
                  </xtce:MetaCommand>
                </xtce:MetaCommandSet>
              </xtce:CommandMetaData>
            </xtce:SpaceSystem>
          </xtce:SpaceSystem>
        XML
        @pc.process_file(tf.path, nil)
        expect(@pc.telemetry['ROOT']['PKT'].get_item('P').bit_size).to eql 8
        expect(@pc.telemetry['SUB']['SUB_PKT'].get_item('Q').bit_size).to eql 16
        expect(@pc.commands['ROOT']['CMD'].get_item('A').bit_size).to eql 8
        expect(@pc.commands['SUB']['SUB_CMD'].get_item('B').bit_size).to eql 16
        tf.unlink
      end

      it "uses the parameter defined before a packet when a later SpaceSystem reuses the parameter name" do
        tf = xtce_tempfile(<<~XML)
          <xtce:SpaceSystem name="ROOT" xmlns:xtce="http://www.omg.org/spec/XTCE/20180204">
            <xtce:TelemetryMetaData>
              <xtce:ParameterTypeSet>
                <xtce:IntegerParameterType name="U8_Type" signed="false">
                  <xtce:IntegerDataEncoding sizeInBits="8" encoding="unsigned"/>
                </xtce:IntegerParameterType>
                <xtce:IntegerParameterType name="U16_Type" signed="false">
                  <xtce:IntegerDataEncoding sizeInBits="16" encoding="unsigned"/>
                </xtce:IntegerParameterType>
              </xtce:ParameterTypeSet>
              <xtce:ParameterSet>
                <xtce:Parameter name="P" parameterTypeRef="U8_Type"/>
              </xtce:ParameterSet>
              <xtce:ContainerSet>
                <xtce:SequenceContainer name="PKT">
                  <xtce:EntryList>
                    <xtce:ParameterRefEntry parameterRef="P"/>
                  </xtce:EntryList>
                  <xtce:BaseContainer containerRef="PKT_BASE">
                    <xtce:RestrictionCriteria>
                      <xtce:Comparison parameterRef="P" value="1"/>
                    </xtce:RestrictionCriteria>
                  </xtce:BaseContainer>
                </xtce:SequenceContainer>
                <xtce:SequenceContainer name="PKT_BASE" abstract="true">
                  <xtce:EntryList/>
                </xtce:SequenceContainer>
              </xtce:ContainerSet>
            </xtce:TelemetryMetaData>
            <xtce:SpaceSystem name="SUB">
              <xtce:TelemetryMetaData>
                <xtce:ParameterSet>
                  <xtce:Parameter name="P" parameterTypeRef="U16_Type"/>
                </xtce:ParameterSet>
                <xtce:ContainerSet>
                  <xtce:SequenceContainer name="SUB_PKT">
                    <xtce:EntryList>
                      <xtce:ParameterRefEntry parameterRef="P"/>
                    </xtce:EntryList>
                  </xtce:SequenceContainer>
                </xtce:ContainerSet>
              </xtce:TelemetryMetaData>
            </xtce:SpaceSystem>
          </xtce:SpaceSystem>
        XML
        @pc.process_file(tf.path, nil)
        packet = @pc.telemetry['ROOT']['PKT']
        expect(packet.get_item('P').bit_size).to eql 8
        expect(packet.get_item('P').id_value).to eql 1
        expect(@pc.telemetry['SUB']['SUB_PKT'].get_item('P').bit_size).to eql 16
        tf.unlink
      end

      it "raises on containers that are each based on the other" do
        tf = later_reference_file(<<~XML)
          <xtce:SequenceContainer name="A">
            <xtce:EntryList>
              <xtce:ParameterRefEntry parameterRef="APID"/>
            </xtce:EntryList>
            <xtce:BaseContainer containerRef="B"/>
          </xtce:SequenceContainer>
          <xtce:SequenceContainer name="B">
            <xtce:EntryList>
              <xtce:ParameterRefEntry parameterRef="SEQ"/>
            </xtce:EntryList>
            <xtce:BaseContainer containerRef="A"/>
          </xtce:SequenceContainer>
        XML
        expect { @pc.process_file(tf.path, 'TGT') }.to raise_error(RuntimeError, "Circular reference to SequenceContainer: A")
        tf.unlink
      end

      it "raises on a MetaCommand based on itself" do
        tf = command_file("TGT") do |file|
          file.puts <<~XML
            <xtce:MetaCommandSet>
              <xtce:MetaCommand name="CMD">
                <xtce:BaseMetaCommand metaCommandRef="CMD"/>
              </xtce:MetaCommand>
            </xtce:MetaCommandSet>
          XML
        end
        expect { @pc.process_file(tf.path, 'TGT') }.to raise_error(RuntimeError, "Circular reference to MetaCommand: CMD")
        tf.unlink
      end

      it "resolves a later BaseMetaCommand in its own SpaceSystem when an earlier SpaceSystem uses the same name" do
        tf = xtce_tempfile(<<~XML)
          <xtce:SpaceSystem name="ROOT" xmlns:xtce="http://www.omg.org/spec/XTCE/20180204">
            <xtce:CommandMetaData>
              <xtce:ArgumentTypeSet>
                <xtce:IntegerArgumentType name="U8_Type" signed="false">
                  <xtce:IntegerDataEncoding sizeInBits="8" encoding="unsigned"/>
                </xtce:IntegerArgumentType>
              </xtce:ArgumentTypeSet>
              <xtce:MetaCommandSet>
                <xtce:MetaCommand name="CMD_BASE" abstract="true">
                  <xtce:ArgumentList>
                    <xtce:Argument name="ROOT_ARG" argumentTypeRef="U8_Type"/>
                  </xtce:ArgumentList>
                  <xtce:CommandContainer name="ROOT_CMD_BASE_Container">
                    <xtce:EntryList>
                      <xtce:ArgumentRefEntry argumentRef="ROOT_ARG"/>
                    </xtce:EntryList>
                  </xtce:CommandContainer>
                </xtce:MetaCommand>
              </xtce:MetaCommandSet>
            </xtce:CommandMetaData>
            <xtce:SpaceSystem name="SUB">
              <xtce:CommandMetaData>
                <xtce:MetaCommandSet>
                  <xtce:MetaCommand name="CMD">
                    <xtce:BaseMetaCommand metaCommandRef="CMD_BASE"/>
                  </xtce:MetaCommand>
                  <xtce:MetaCommand name="CMD_BASE" abstract="true">
                    <xtce:ArgumentList>
                      <xtce:Argument name="SUB_ARG" argumentTypeRef="U8_Type"/>
                    </xtce:ArgumentList>
                    <xtce:CommandContainer name="SUB_CMD_BASE_Container">
                      <xtce:EntryList>
                        <xtce:ArgumentRefEntry argumentRef="SUB_ARG"/>
                      </xtce:EntryList>
                    </xtce:CommandContainer>
                  </xtce:MetaCommand>
                </xtce:MetaCommandSet>
              </xtce:CommandMetaData>
            </xtce:SpaceSystem>
          </xtce:SpaceSystem>
        XML
        @pc.process_file(tf.path, nil)
        command = @pc.commands['SUB']['CMD']
        expect(command.get_item('SUB_ARG').bit_offset).to eql 0
        expect { command.get_item('ROOT_ARG') }.to raise_error(RuntimeError, /does not exist/)
        tf.unlink
      end
    end

    describe "warnings" do
      it "adds bit overlap warnings to the PacketConfig" do
        pc = PacketConfig.new
        tf = telemetry_file("TGT") do |file|
          file.puts <<~XML
            <xtce:ParameterTypeSet>
              <xtce:IntegerParameterType name="U8_Type" signed="false">
                <xtce:IntegerDataEncoding sizeInBits="8" encoding="unsigned"/>
              </xtce:IntegerParameterType>
            </xtce:ParameterTypeSet>
            <xtce:ParameterSet>
              <xtce:Parameter name="A" parameterTypeRef="U8_Type"/>
              <xtce:Parameter name="B" parameterTypeRef="U8_Type"/>
            </xtce:ParameterSet>
            <xtce:ContainerSet>
              <xtce:SequenceContainer name="PKT">
                <xtce:EntryList>
                  <xtce:ParameterRefEntry parameterRef="A"/>
                  <xtce:ParameterRefEntry parameterRef="B">
                    <xtce:LocationInContainerInBits referenceLocation="containerStart">
                      <xtce:FixedValue>0</xtce:FixedValue>
                    </xtce:LocationInContainerInBits>
                  </xtce:ParameterRefEntry>
                </xtce:EntryList>
              </xtce:SequenceContainer>
            </xtce:ContainerSet>
          XML
        end
        pc.process_file(tf.path, 'TGT')
        expect(pc.warnings).to include("Bit definition overlap at bit offset 0 for packet TGT PKT items B and A")
        tf.unlink
      end

      it "reports each unknown element once" do
        pc = PacketConfig.new
        tf = telemetry_file("TGT") do |file|
          file.puts <<~XML
            <xtce:ParameterTypeSet>
              <xtce:IntegerParameterType name="U8_Type" signed="false">
                <xtce:IntegerDataEncoding sizeInBits="8" encoding="unsigned"/>
                <xtce:UnknownThing/>
              </xtce:IntegerParameterType>
              <xtce:IntegerParameterType name="U16_Type" signed="false">
                <xtce:IntegerDataEncoding sizeInBits="16" encoding="unsigned"/>
                <xtce:UnknownThing/>
              </xtce:IntegerParameterType>
            </xtce:ParameterTypeSet>
          XML
        end
        expect { pc.process_file(tf.path, 'TGT') }.to output("  Ignoring Unknown: <UnknownThing>\n").to_stdout
        tf.unlink
      end
    end
  end
end
