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

require 'nokogiri'
require 'spec_helper'
require 'openc3'
require 'openc3/packets/packet_config'
require 'openc3/packets/parsers/xtce_converter'
require 'tempfile'
require 'equivalent-xml'

module OpenC3
  describe XtceConverter do
    before(:all) do
      setup_system()
    end

    def xml_file(target)
      tf = Tempfile.new(["unittest", ".xtce"])
      tf.puts '<?xml version="1.0" encoding="UTF-8"?>'
      tf.puts "<xtce:SpaceSystem xmlns:xtce=\"http://www.omg.org/spec/XTCE/20250214\" xmlns:xsi=\"http://www.w3.org/2001/XMLSchema-instance\" name=\"#{target}\" xsi:schemaLocation=\"http://www.omg.org/spec/XTCE/20250214 https://www.omg.org/spec/XTCE/20250214/SpaceSystem.xsd\">"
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

    def command_file(target)
      file = xml_file(target) do |tf|
        tf.puts '  <xtce:CommandMetaData>'
        yield tf
        tf.puts '  </xtce:CommandMetaData>'
      end
      file
    end

    def sample_simple_tlm_packet_with_alias(tf, with_allow_short: false)
      tf.puts "    <xtce:ParameterTypeSet>"
      tf.puts "      <xtce:IntegerParameterType name=\"TLM_OPCODE_Type\" shortDescription=\"TLM_OPCODE Description\" signed=\"false\">"
      tf.puts "        <xtce:UnitSet/>"
      tf.puts "        <xtce:IntegerDataEncoding sizeInBits=\"8\" encoding=\"unsigned\"/>"
      tf.puts "      </xtce:IntegerParameterType>"
      tf.puts "    </xtce:ParameterTypeSet>"
      tf.puts "    <xtce:ParameterSet>"
      tf.puts "      <xtce:Parameter name=\"TLM_OPCODE\" parameterTypeRef=\"TLM_OPCODE_Type\">"
      tf.puts "        <xtce:AliasSet>"
      tf.puts "          <xtce:Alias nameSpace=\"COSMOS\" alias=\"TLM.OPCODE\"/>"
      tf.puts "        </xtce:AliasSet>"
      tf.puts "      </xtce:Parameter>"
      tf.puts "    </xtce:ParameterSet>"
      tf.puts "    <xtce:ContainerSet>"
      # A packet with ID items inherits from an abstract container holding the entries
      # so the ID comparisons have a BaseContainer to live on
      tf.puts "      <xtce:SequenceContainer name=\"TLMPKT_Base\" abstract=\"true\">"
      tf.puts "        <xtce:EntryList>"
      tf.puts "          <xtce:ParameterRefEntry parameterRef=\"TLM_OPCODE\"/>"
      tf.puts "        </xtce:EntryList>"
      tf.puts "      </xtce:SequenceContainer>"
      tf.puts "      <xtce:SequenceContainer name=\"TLMPKT\" shortDescription=\"TLMPKT Description\">"
      if with_allow_short
        tf.puts "        <xtce:AncillaryDataSet>"
        tf.puts "          <xtce:AncillaryData name=\"ALLOW_SHORT\">true</xtce:AncillaryData>"
        tf.puts "        </xtce:AncillaryDataSet>"
      end
      tf.puts "        <xtce:EntryList/>"
      tf.puts "        <xtce:BaseContainer containerRef=\"TLMPKT_Base\">"
      tf.puts "          <xtce:RestrictionCriteria>"
      tf.puts "            <xtce:ComparisonList>"
      tf.puts "              <xtce:Comparison parameterRef=\"TLM_OPCODE\" value=\"0\"/>"
      tf.puts "            </xtce:ComparisonList>"
      tf.puts "          </xtce:RestrictionCriteria>"
      tf.puts "        </xtce:BaseContainer>"
      tf.puts "      </xtce:SequenceContainer>"
      tf.puts "    </xtce:ContainerSet>"
      tf
    end

    def sample_simple_cmd_packet_with_alias(tf)
      tf.puts "    <xtce:ParameterTypeSet>"
      tf.puts "      <xtce:IntegerParameterType name=\"CMD_0__ATTRIBUTES_ID_Type\" initialValue=\"0\" shortDescription=\"CMD_ID Description\" signed=\"false\">"
      tf.puts "        <xtce:UnitSet/>"
      tf.puts "        <xtce:IntegerDataEncoding sizeInBits=\"16\" encoding=\"unsigned\" byteOrder=\"leastSignificantByteFirst\"/>"
      tf.puts "        <xtce:ValidRange minInclusive=\"0\" maxInclusive=\"0\"/>"
      tf.puts "      </xtce:IntegerParameterType>"
      tf.puts "    </xtce:ParameterTypeSet>"
      tf.puts "    <xtce:ParameterSet>"
      tf.puts "      <xtce:Parameter name=\"CMD_0__ATTRIBUTES_ID\" parameterTypeRef=\"CMD_0__ATTRIBUTES_ID_Type\">"
      tf.puts "        <xtce:AliasSet>"
      tf.puts "          <xtce:Alias nameSpace=\"COSMOS\" alias=\"CMD[0].ATTRIBUTES/ID\"/>"
      tf.puts "        </xtce:AliasSet>"
      tf.puts "      </xtce:Parameter>"
      tf.puts "    </xtce:ParameterSet>"
      tf.puts "    <xtce:ArgumentTypeSet>"
      tf.puts "      <xtce:EnumeratedArgumentType name=\"CMDPKT_CMD_0__ATTRIBUTES_BOOL_Type\" initialValue=\"TRUE\" shortDescription=\"Unsigned\">"
      tf.puts "        <xtce:UnitSet/>"
      tf.puts "        <xtce:IntegerDataEncoding sizeInBits=\"16\" encoding=\"unsigned\" byteOrder=\"leastSignificantByteFirst\"/>"
      tf.puts "        <xtce:EnumerationList>"
      tf.puts "          <xtce:Enumeration value=\"0\" label=\"FALSE\"/>"
      tf.puts "          <xtce:Enumeration value=\"1\" label=\"TRUE\"/>"
      tf.puts "        </xtce:EnumerationList>"
      tf.puts "      </xtce:EnumeratedArgumentType>"
      tf.puts "    </xtce:ArgumentTypeSet>"
      tf.puts "    <xtce:MetaCommandSet>"
      # A command with ID items inherits from an abstract MetaCommand holding the
      # arguments and entries so the ID comparisons have a BaseContainer to live on
      tf.puts "      <xtce:MetaCommand name=\"CMDPKT_Base\" abstract=\"true\">"
      tf.puts "        <xtce:ArgumentList>"
      tf.puts "          <xtce:Argument name=\"CMD_0__ATTRIBUTES_BOOL\" argumentTypeRef=\"CMDPKT_CMD_0__ATTRIBUTES_BOOL_Type\" initialValue=\"TRUE\">"
      tf.puts "            <xtce:AliasSet>"
      tf.puts "              <xtce:Alias nameSpace=\"COSMOS\" alias=\"CMD[0].ATTRIBUTES/BOOL\"/>"
      tf.puts "            </xtce:AliasSet>"
      tf.puts "          </xtce:Argument>"
      tf.puts "        </xtce:ArgumentList>"
      tf.puts "        <xtce:CommandContainer name=\"CMDPKT_CommandsBase\">"
      tf.puts "          <xtce:EntryList>"
      tf.puts "            <xtce:ParameterRefEntry parameterRef=\"CMD_0__ATTRIBUTES_ID\"/>"
      tf.puts "            <xtce:ArgumentRefEntry argumentRef=\"CMD_0__ATTRIBUTES_BOOL\"/>"
      tf.puts "          </xtce:EntryList>"
      tf.puts "        </xtce:CommandContainer>"
      tf.puts "      </xtce:MetaCommand>"
      tf.puts "      <xtce:MetaCommand name=\"CMDPKT\" shortDescription=\"Command\">"
      tf.puts "        <xtce:BaseMetaCommand metaCommandRef=\"CMDPKT_Base\"/>"
      tf.puts "        <xtce:CommandContainer name=\"CMDPKT_Commands\">"
      tf.puts "          <xtce:EntryList/>"
      tf.puts "          <xtce:BaseContainer containerRef=\"CMDPKT_CommandsBase\">"
      tf.puts "            <xtce:RestrictionCriteria>"
      tf.puts "              <xtce:ComparisonList>"
      tf.puts "                <xtce:Comparison parameterRef=\"CMD_0__ATTRIBUTES_ID\" value=\"0\"/>"
      tf.puts "              </xtce:ComparisonList>"
      tf.puts "            </xtce:RestrictionCriteria>"
      tf.puts "          </xtce:BaseContainer>"
      tf.puts "        </xtce:CommandContainer>"
      tf.puts "      </xtce:MetaCommand>"
      tf.puts "    </xtce:MetaCommandSet>"
      tf
    end

    def sample_tlm_with_dynamic_string(tf)
      tf.puts "    <xtce:ParameterTypeSet>"
      tf.puts "      <xtce:IntegerParameterType name=\"OPCODE_Type\" shortDescription=\"OPCODE Description\" signed=\"false\">"
      tf.puts "        <xtce:UnitSet/>"
      tf.puts "        <xtce:IntegerDataEncoding sizeInBits=\"8\" encoding=\"unsigned\"/>"
      tf.puts "      </xtce:IntegerParameterType>"
      tf.puts "      <xtce:StringParameterType name=\"DYNAMIC_Type\" characterWidth=\"8\" shortDescription=\"DYNAMIC Description\">"
      tf.puts "        <xtce:UnitSet/>"
      tf.puts "        <xtce:StringDataEncoding encoding=\"UTF-8\">"
      tf.puts "          <xtce:SizeInBits>"
      tf.puts "            <xtce:Fixed>"
      tf.puts "              <xtce:FixedValue>2048</xtce:FixedValue>"
      tf.puts "            </xtce:Fixed>"
      tf.puts "            <xtce:TerminationChar>00</xtce:TerminationChar>"
      tf.puts "          </xtce:SizeInBits>"
      tf.puts "        </xtce:StringDataEncoding>"
      tf.puts "      </xtce:StringParameterType>"
      tf.puts "    </xtce:ParameterTypeSet>"
      tf.puts "    <xtce:ParameterSet>"
      tf.puts "      <xtce:Parameter name=\"OPCODE\" parameterTypeRef=\"OPCODE_Type\"/>"
      tf.puts "      <xtce:Parameter name=\"DYNAMIC\" parameterTypeRef=\"DYNAMIC_Type\"/>"
      tf.puts "    </xtce:ParameterSet>"
      tf.puts "    <xtce:ContainerSet>"
      tf.puts "      <xtce:SequenceContainer name=\"TLMPKT_Base\" abstract=\"true\">"
      tf.puts "        <xtce:EntryList>"
      tf.puts "          <xtce:ParameterRefEntry parameterRef=\"OPCODE\"/>"
      tf.puts "          <xtce:ParameterRefEntry parameterRef=\"DYNAMIC\"/>"
      tf.puts "        </xtce:EntryList>"
      tf.puts "      </xtce:SequenceContainer>"
      tf.puts "      <xtce:SequenceContainer name=\"TLMPKT\" shortDescription=\"TLMPKT Description\">"
      tf.puts "        <xtce:EntryList/>"
      tf.puts "        <xtce:BaseContainer containerRef=\"TLMPKT_Base\">"
      tf.puts "          <xtce:RestrictionCriteria>"
      tf.puts "            <xtce:ComparisonList>"
      tf.puts "              <xtce:Comparison parameterRef=\"OPCODE\" value=\"0\"/>"
      tf.puts "            </xtce:ComparisonList>"
      tf.puts "          </xtce:RestrictionCriteria>"
      tf.puts "        </xtce:BaseContainer>"
      tf.puts "      </xtce:SequenceContainer>"
      tf.puts "    </xtce:ContainerSet>"
      tf
    end

    def no_root_specified(target_1, target_2)
      tf = Tempfile.new(["unittest", ".xtce"])
      tf.puts '<?xml version="1.0" encoding="UTF-8"?>'
      tf.puts "<xtce:SpaceSystem xmlns:xtce=\"http://www.omg.org/spec/XTCE/20250214\" xmlns:xsi=\"http://www.w3.org/2001/XMLSchema-instance\" name=\"root\" xsi:schemaLocation=\"http://www.omg.org/spec/XTCE/20250214 https://www.omg.org/spec/XTCE/20250214/SpaceSystem.xsd\">"
      tf.puts "  <xtce:SpaceSystem name=\"#{target_1}\">"
      tf.puts '  <xtce:TelemetryMetaData>'
      sample_simple_tlm_packet_with_alias(tf)
      tf.puts '  </xtce:TelemetryMetaData>'
      tf.puts '  <xtce:CommandMetaData>'
      sample_simple_cmd_packet_with_alias(tf)
      tf.puts '  </xtce:CommandMetaData>'
      tf.puts '</xtce:SpaceSystem>'
      tf.puts "  <xtce:SpaceSystem name=\"#{target_2}\">"
      tf.puts '  <xtce:TelemetryMetaData>'
      sample_simple_tlm_packet_with_alias(tf)
      tf.puts '  </xtce:TelemetryMetaData>'
      tf.puts '  <xtce:CommandMetaData>'
      sample_simple_cmd_packet_with_alias(tf)
      tf.puts '  </xtce:CommandMetaData>'
      tf.puts '</xtce:SpaceSystem>'
      tf.puts '</xtce:SpaceSystem>'
      tf.close
      tf
    end

    def root_specified(root, non_root)
      tf = Tempfile.new(["unittest", ".xtce"])
      tf.puts '<?xml version="1.0" encoding="UTF-8"?>'
      tf.puts "<xtce:SpaceSystem xmlns:xtce=\"http://www.omg.org/spec/XTCE/20250214\" xmlns:xsi=\"http://www.w3.org/2001/XMLSchema-instance\" name=\"#{root}\" xsi:schemaLocation=\"http://www.omg.org/spec/XTCE/20250214 https://www.omg.org/spec/XTCE/20250214/SpaceSystem.xsd\">"
      tf.puts '  <xtce:TelemetryMetaData>'
      sample_simple_tlm_packet_with_alias(tf)
      tf.puts '  </xtce:TelemetryMetaData>'
      tf.puts '  <xtce:CommandMetaData>'
      sample_simple_cmd_packet_with_alias(tf)
      tf.puts '  </xtce:CommandMetaData>'
      tf.puts "<xtce:SpaceSystem name=\"#{non_root}\">"
      tf.puts '  <xtce:TelemetryMetaData>'
      sample_simple_tlm_packet_with_alias(tf)
      tf.puts '  </xtce:TelemetryMetaData>'
      tf.puts '  <xtce:CommandMetaData>'
      sample_simple_cmd_packet_with_alias(tf)
      tf.puts '  </xtce:CommandMetaData>'
      tf.puts '</xtce:SpaceSystem>'
      tf.puts '</xtce:SpaceSystem>'
      tf.close
      tf
    end
    def basic_types
      tf = Tempfile.new(['unittest', '.xtce'])
      tf.puts "<?xml version=\"1.0\" encoding=\"UTF-8\"?>"
      tf.puts "<xtce:SpaceSystem xmlns:xtce=\"http://www.omg.org/spec/XTCE/20250214\" xmlns:xsi=\"http://www.w3.org/2001/XMLSchema-instance\" name=\"TGT1\" xsi:schemaLocation=\"http://www.omg.org/spec/XTCE/20250214 https://www.omg.org/spec/XTCE/20250214/SpaceSystem.xsd\">"
      tf.puts "  <xtce:TelemetryMetaData>"
      tf.puts "    <xtce:ParameterTypeSet>"
      tf.puts "      <xtce:IntegerParameterType name=\"OPCODE_Type\" shortDescription=\"Opcode\" signed=\"false\">"
      tf.puts "        <xtce:UnitSet/>"
      tf.puts "        <xtce:IntegerDataEncoding sizeInBits=\"8\" encoding=\"unsigned\"/>"
      tf.puts "      </xtce:IntegerParameterType>"
      tf.puts "      <xtce:EnumeratedParameterType name=\"UNSIGNED_Type\" shortDescription=\"Unsigned\">"
      tf.puts "        <xtce:UnitSet/>"
      tf.puts "        <xtce:IntegerDataEncoding sizeInBits=\"8\" encoding=\"unsigned\"/>"
      tf.puts "        <xtce:EnumerationList>"
      tf.puts "          <xtce:Enumeration value=\"0\" label=\"FALSE\"/>"
      tf.puts "          <xtce:Enumeration value=\"1\" label=\"TRUE\"/>"
      tf.puts "        </xtce:EnumerationList>"
      tf.puts "      </xtce:EnumeratedParameterType>"
      tf.puts "      <xtce:IntegerParameterType name=\"SIGNED_Type\" shortDescription=\"Signed\" signed=\"true\">"
      tf.puts "        <xtce:UnitSet>"
      tf.puts "          <xtce:Unit description=\"Kilos\">K</xtce:Unit>"
      tf.puts "        </xtce:UnitSet>"
      tf.puts "        <xtce:IntegerDataEncoding sizeInBits=\"8\" encoding=\"twosComplement\"/>"
      tf.puts "      </xtce:IntegerParameterType>"
      tf.puts "      <xtce:IntegerParameterType name=\"ARRAY_ITEM_Type\" shortDescription=\"Array\" signed=\"false\">"
      tf.puts "        <xtce:UnitSet/>"
      tf.puts "        <xtce:IntegerDataEncoding sizeInBits=\"8\" encoding=\"unsigned\"/>"
      tf.puts "      </xtce:IntegerParameterType>"
      tf.puts "      <xtce:ArrayParameterType name=\"ARRAY_ITEM_ArrayType\" shortDescription=\"Array\" arrayTypeRef=\"ARRAY_ITEM_Type\">"
      tf.puts "        <xtce:DimensionList>"
      tf.puts "          <xtce:Dimension>"
      tf.puts "            <xtce:StartingIndex>"
      tf.puts "              <xtce:FixedValue>0</xtce:FixedValue>"
      tf.puts "            </xtce:StartingIndex>"
      tf.puts "            <xtce:EndingIndex>"
      # 80 bits of 8 bit items is 10 elements, so the inclusive ending index is 9
      tf.puts "              <xtce:FixedValue>9</xtce:FixedValue>"
      tf.puts "            </xtce:EndingIndex>"
      tf.puts "          </xtce:Dimension>"
      tf.puts "        </xtce:DimensionList>"
      tf.puts "      </xtce:ArrayParameterType>"
      tf.puts "      <xtce:FloatParameterType name=\"FLOAT_Type\" sizeInBits=\"32\" shortDescription=\"Float\">"
      tf.puts "        <xtce:UnitSet/>"
      tf.puts "        <xtce:FloatDataEncoding sizeInBits=\"32\" encoding=\"IEEE754_1985\">"
      tf.puts "          <xtce:DefaultCalibrator>"
      tf.puts "            <xtce:PolynomialCalibrator>"
      tf.puts "              <xtce:Term coefficient=\"10.0\" exponent=\"0\"/>"
      tf.puts "              <xtce:Term coefficient=\"0.5\" exponent=\"1\"/>"
      tf.puts "              <xtce:Term coefficient=\"0.25\" exponent=\"2\"/>"
      tf.puts "            </xtce:PolynomialCalibrator>"
      tf.puts "          </xtce:DefaultCalibrator>"
      tf.puts "        </xtce:FloatDataEncoding>"
      tf.puts "      </xtce:FloatParameterType>"
      tf.puts "      <xtce:FloatParameterType name=\"DOUBLE_Type\" sizeInBits=\"64\" shortDescription=\"Double\">"
      tf.puts "        <xtce:UnitSet/>"
      tf.puts "        <xtce:FloatDataEncoding sizeInBits=\"64\" encoding=\"IEEE754_1985\"/>"
      tf.puts "        <xtce:DefaultAlarm>"
      tf.puts "          <xtce:StaticAlarmRanges>"
      tf.puts "            <xtce:WarningRange minInclusive=\"-70.0\" maxInclusive=\"60.0\"/>"
      tf.puts "            <xtce:CriticalRange minInclusive=\"-80.0\" maxInclusive=\"80.0\"/>"
      tf.puts "          </xtce:StaticAlarmRanges>"
      tf.puts "        </xtce:DefaultAlarm>"
      tf.puts "      </xtce:FloatParameterType>"
      tf.puts "      <xtce:StringParameterType name=\"STRING_Type\" characterWidth=\"8\" shortDescription=\"String\">"
      tf.puts "        <xtce:UnitSet/>"
      tf.puts "        <xtce:StringDataEncoding encoding=\"UTF-8\">"
      tf.puts "          <xtce:SizeInBits>"
      tf.puts "            <xtce:Fixed>"
      tf.puts "              <xtce:FixedValue>32</xtce:FixedValue>"
      tf.puts "            </xtce:Fixed>"
      tf.puts "            <xtce:TerminationChar>00</xtce:TerminationChar>"
      tf.puts "          </xtce:SizeInBits>"
      tf.puts "        </xtce:StringDataEncoding>"
      tf.puts "      </xtce:StringParameterType>"
      tf.puts "      <xtce:BinaryParameterType name=\"BLOCK_Type\" shortDescription=\"Block\">"
      tf.puts "        <xtce:UnitSet/>"
      tf.puts "        <xtce:BinaryDataEncoding>"
      tf.puts "          <xtce:SizeInBits>"
      tf.puts "            <xtce:FixedValue>32</xtce:FixedValue>"
      tf.puts "          </xtce:SizeInBits>"
      tf.puts "        </xtce:BinaryDataEncoding>"
      tf.puts "      </xtce:BinaryParameterType>"
      tf.puts "      <xtce:IntegerParameterType name=\"NOT_PACKED_Type\" shortDescription=\"Not packed\" signed=\"false\">"
      tf.puts "        <xtce:UnitSet/>"
      tf.puts "        <xtce:IntegerDataEncoding sizeInBits=\"8\" encoding=\"unsigned\"/>"
      tf.puts "      </xtce:IntegerParameterType>"
      tf.puts "    </xtce:ParameterTypeSet>"
      tf.puts "    <xtce:ParameterSet>"
      tf.puts "      <xtce:Parameter name=\"OPCODE\" parameterTypeRef=\"OPCODE_Type\"/>"
      tf.puts "      <xtce:Parameter name=\"UNSIGNED\" parameterTypeRef=\"UNSIGNED_Type\"/>"
      tf.puts "      <xtce:Parameter name=\"SIGNED\" parameterTypeRef=\"SIGNED_Type\"/>"
      tf.puts "      <xtce:Parameter name=\"ARRAY_ITEM\" parameterTypeRef=\"ARRAY_ITEM_ArrayType\">"
      tf.puts "        <xtce:AliasSet>"
      tf.puts "          <xtce:Alias nameSpace=\"COSMOS\" alias=\"ARRAY.ITEM\"/>"
      tf.puts "        </xtce:AliasSet>"
      tf.puts "      </xtce:Parameter>"
      tf.puts "      <xtce:Parameter name=\"FLOAT\" parameterTypeRef=\"FLOAT_Type\"/>"
      tf.puts "      <xtce:Parameter name=\"DOUBLE\" parameterTypeRef=\"DOUBLE_Type\"/>"
      tf.puts "      <xtce:Parameter name=\"STRING\" parameterTypeRef=\"STRING_Type\"/>"
      tf.puts "      <xtce:Parameter name=\"BLOCK\" parameterTypeRef=\"BLOCK_Type\"/>"
      tf.puts "      <xtce:Parameter name=\"NOT_PACKED\" parameterTypeRef=\"NOT_PACKED_Type\"/>"
      tf.puts "    </xtce:ParameterSet>"
      tf.puts "    <xtce:ContainerSet>"
      tf.puts "      <xtce:SequenceContainer name=\"TLM_PKT_Base\" abstract=\"true\">"
      tf.puts "        <xtce:EntryList>"
      tf.puts "          <xtce:ParameterRefEntry parameterRef=\"OPCODE\">"
      tf.puts "            <xtce:LocationInContainerInBits referenceLocation=\"containerStart\">"
      tf.puts "              <xtce:FixedValue>0</xtce:FixedValue>"
      tf.puts "            </xtce:LocationInContainerInBits>"
      tf.puts "          </xtce:ParameterRefEntry>"
      tf.puts "          <xtce:ParameterRefEntry parameterRef=\"UNSIGNED\">"
      tf.puts "            <xtce:LocationInContainerInBits referenceLocation=\"containerStart\">"
      tf.puts "              <xtce:FixedValue>8</xtce:FixedValue>"
      tf.puts "            </xtce:LocationInContainerInBits>"
      tf.puts "          </xtce:ParameterRefEntry>"
      tf.puts "          <xtce:ParameterRefEntry parameterRef=\"SIGNED\">"
      tf.puts "            <xtce:LocationInContainerInBits referenceLocation=\"containerStart\">"
      tf.puts "              <xtce:FixedValue>16</xtce:FixedValue>"
      tf.puts "            </xtce:LocationInContainerInBits>"
      tf.puts "          </xtce:ParameterRefEntry>"
      tf.puts "          <xtce:ArrayParameterRefEntry parameterRef=\"ARRAY_ITEM\">"
      tf.puts "            <xtce:LocationInContainerInBits referenceLocation=\"containerStart\">"
      tf.puts "              <xtce:FixedValue>24</xtce:FixedValue>"
      tf.puts "            </xtce:LocationInContainerInBits>"
      tf.puts "            <xtce:DimensionList>"
      tf.puts "              <xtce:Dimension>"
      tf.puts "                <xtce:StartingIndex>"
      tf.puts "                  <xtce:FixedValue>0</xtce:FixedValue>"
      tf.puts "                </xtce:StartingIndex>"
      tf.puts "                <xtce:EndingIndex>"
      tf.puts "                  <xtce:FixedValue>9</xtce:FixedValue>"
      tf.puts "                </xtce:EndingIndex>"
      tf.puts "              </xtce:Dimension>"
      tf.puts "            </xtce:DimensionList>"
      tf.puts "          </xtce:ArrayParameterRefEntry>"
      tf.puts "          <xtce:ParameterRefEntry parameterRef=\"FLOAT\">"
      tf.puts "            <xtce:LocationInContainerInBits referenceLocation=\"containerStart\">"
      tf.puts "              <xtce:FixedValue>104</xtce:FixedValue>"
      tf.puts "            </xtce:LocationInContainerInBits>"
      tf.puts "          </xtce:ParameterRefEntry>"
      tf.puts "          <xtce:ParameterRefEntry parameterRef=\"DOUBLE\">"
      tf.puts "            <xtce:LocationInContainerInBits referenceLocation=\"containerStart\">"
      tf.puts "              <xtce:FixedValue>136</xtce:FixedValue>"
      tf.puts "            </xtce:LocationInContainerInBits>"
      tf.puts "          </xtce:ParameterRefEntry>"
      tf.puts "          <xtce:ParameterRefEntry parameterRef=\"STRING\">"
      tf.puts "            <xtce:LocationInContainerInBits referenceLocation=\"containerStart\">"
      tf.puts "              <xtce:FixedValue>200</xtce:FixedValue>"
      tf.puts "            </xtce:LocationInContainerInBits>"
      tf.puts "          </xtce:ParameterRefEntry>"
      tf.puts "          <xtce:ParameterRefEntry parameterRef=\"BLOCK\">"
      tf.puts "            <xtce:LocationInContainerInBits referenceLocation=\"containerStart\">"
      tf.puts "              <xtce:FixedValue>232</xtce:FixedValue>"
      tf.puts "            </xtce:LocationInContainerInBits>"
      tf.puts "          </xtce:ParameterRefEntry>"
      tf.puts "          <xtce:ParameterRefEntry parameterRef=\"NOT_PACKED\">"
      tf.puts "            <xtce:LocationInContainerInBits referenceLocation=\"containerStart\">"
      tf.puts "              <xtce:FixedValue>300</xtce:FixedValue>"
      tf.puts "            </xtce:LocationInContainerInBits>"
      tf.puts "          </xtce:ParameterRefEntry>"
      tf.puts "        </xtce:EntryList>"
      tf.puts "      </xtce:SequenceContainer>"
      tf.puts "      <xtce:SequenceContainer name=\"TLM_PKT\" shortDescription=\"Telemetry\">"
      tf.puts "        <xtce:AliasSet>"
      tf.puts "          <xtce:Alias nameSpace=\"COSMOS\" alias=\"TLM/PKT\"/>"
      tf.puts "        </xtce:AliasSet>"
      tf.puts "        <xtce:EntryList/>"
      tf.puts "        <xtce:BaseContainer containerRef=\"TLM_PKT_Base\">"
      tf.puts "          <xtce:RestrictionCriteria>"
      tf.puts "            <xtce:ComparisonList>"
      tf.puts "              <xtce:Comparison parameterRef=\"OPCODE\" value=\"1\"/>"
      tf.puts "            </xtce:ComparisonList>"
      tf.puts "          </xtce:RestrictionCriteria>"
      tf.puts "        </xtce:BaseContainer>"
      tf.puts "      </xtce:SequenceContainer>"
      tf.puts "    </xtce:ContainerSet>"
      tf.puts "  </xtce:TelemetryMetaData>"
      tf.puts "  <xtce:CommandMetaData>"
      tf.puts "    <xtce:ParameterTypeSet>"
      tf.puts "      <xtce:IntegerParameterType name=\"CMD_OPCODE_Type\" initialValue=\"0\" shortDescription=\"Opcode\" signed=\"false\">"
      tf.puts "        <xtce:UnitSet/>"
      tf.puts "        <xtce:IntegerDataEncoding sizeInBits=\"16\" encoding=\"unsigned\" byteOrder=\"leastSignificantByteFirst\"/>"
      tf.puts "        <xtce:ValidRange minInclusive=\"0\" maxInclusive=\"0\"/>"
      tf.puts "      </xtce:IntegerParameterType>"
      tf.puts "    </xtce:ParameterTypeSet>"
      tf.puts "    <xtce:ParameterSet>"
      tf.puts "      <xtce:Parameter name=\"CMD_OPCODE\" parameterTypeRef=\"CMD_OPCODE_Type\">"
      tf.puts "        <xtce:AliasSet>"
      tf.puts "          <xtce:Alias nameSpace=\"COSMOS\" alias=\"OPCODE\"/>"
      tf.puts "        </xtce:AliasSet>"
      tf.puts "      </xtce:Parameter>"
      tf.puts "    </xtce:ParameterSet>"
      tf.puts "    <xtce:ArgumentTypeSet>"
      tf.puts "      <xtce:EnumeratedArgumentType name=\"CMD_PKT_CMD_UNSIGNED_Type\" initialValue=\"TRUE\" shortDescription=\"Unsigned\">"
      tf.puts "        <xtce:UnitSet/>"
      tf.puts "        <xtce:IntegerDataEncoding sizeInBits=\"16\" encoding=\"unsigned\" byteOrder=\"leastSignificantByteFirst\"/>"
      tf.puts "        <xtce:EnumerationList>"
      tf.puts "          <xtce:Enumeration value=\"0\" label=\"FALSE\"/>"
      tf.puts "          <xtce:Enumeration value=\"1\" label=\"TRUE\"/>"
      tf.puts "        </xtce:EnumerationList>"
      tf.puts "      </xtce:EnumeratedArgumentType>"
      tf.puts "      <xtce:IntegerArgumentType name=\"CMD_PKT_CMD_SIGNED_Type\" initialValue=\"0\" shortDescription=\"Signed\" signed=\"true\">"
      tf.puts "        <xtce:UnitSet>"
      tf.puts "          <xtce:Unit description=\"Kilos\">K</xtce:Unit>"
      tf.puts "        </xtce:UnitSet>"
      tf.puts "        <xtce:IntegerDataEncoding sizeInBits=\"16\" encoding=\"twosComplement\" byteOrder=\"leastSignificantByteFirst\"/>"
      tf.puts "        <xtce:ValidRangeSet>"
      tf.puts "          <xtce:ValidRange minInclusive=\"-100\" maxInclusive=\"100\"/>"
      tf.puts "        </xtce:ValidRangeSet>"
      tf.puts "      </xtce:IntegerArgumentType>"
      tf.puts "      <xtce:FloatArgumentType name=\"CMD_PKT_CMD_ARRAY_Type\" sizeInBits=\"64\" shortDescription=\"Array of 10 64bit floats\">"
      tf.puts "        <xtce:UnitSet/>"
      tf.puts "        <xtce:FloatDataEncoding sizeInBits=\"64\" encoding=\"IEEE754_1985\" byteOrder=\"leastSignificantByteFirst\"/>"
      tf.puts "      </xtce:FloatArgumentType>"
      tf.puts "      <xtce:ArrayArgumentType name=\"CMD_PKT_CMD_ARRAY_ArrayType\" shortDescription=\"Array of 10 64bit floats\" arrayTypeRef=\"CMD_PKT_CMD_ARRAY_Type\">"
      tf.puts "        <xtce:DimensionList>"
      tf.puts "          <xtce:Dimension>"
      tf.puts "            <xtce:StartingIndex>"
      tf.puts "              <xtce:FixedValue>0</xtce:FixedValue>"
      tf.puts "            </xtce:StartingIndex>"
      tf.puts "            <xtce:EndingIndex>"
      tf.puts "              <xtce:FixedValue>9</xtce:FixedValue>"
      tf.puts "            </xtce:EndingIndex>"
      tf.puts "          </xtce:Dimension>"
      tf.puts "        </xtce:DimensionList>"
      tf.puts "      </xtce:ArrayArgumentType>"
      tf.puts "      <xtce:FloatArgumentType name=\"CMD_PKT_CMD_FLOAT_Type\" sizeInBits=\"32\" initialValue=\"10.0\" shortDescription=\"Float\">"
      tf.puts "        <xtce:UnitSet/>"
      tf.puts "        <xtce:FloatDataEncoding sizeInBits=\"32\" encoding=\"IEEE754_1985\" byteOrder=\"leastSignificantByteFirst\">"
      tf.puts "          <xtce:DefaultCalibrator>"
      tf.puts "            <xtce:PolynomialCalibrator>"
      tf.puts "              <xtce:Term coefficient=\"10.0\" exponent=\"0\"/>"
      tf.puts "              <xtce:Term coefficient=\"0.5\" exponent=\"1\"/>"
      tf.puts "              <xtce:Term coefficient=\"0.25\" exponent=\"2\"/>"
      tf.puts "            </xtce:PolynomialCalibrator>"
      tf.puts "          </xtce:DefaultCalibrator>"
      tf.puts "        </xtce:FloatDataEncoding>"
      # MIN / MAX on a 32 bit FLOAT argument is a finite range, which FloatRangeType
      # (xs:double) can express
      tf.puts "        <xtce:ValidRangeSet>"
      tf.puts "          <xtce:ValidRange minInclusive=\"-3.402823e+38\" maxInclusive=\"3.402823e+38\"/>"
      tf.puts "        </xtce:ValidRangeSet>"
      tf.puts "      </xtce:FloatArgumentType>"
      tf.puts "      <xtce:FloatArgumentType name=\"CMD_PKT_CMD_DOUBLE_Type\" sizeInBits=\"64\" initialValue=\"0.0\" shortDescription=\"Double\">"
      tf.puts "        <xtce:UnitSet/>"
      tf.puts "        <xtce:FloatDataEncoding sizeInBits=\"64\" encoding=\"IEEE754_1985\" byteOrder=\"leastSignificantByteFirst\"/>"
      tf.puts "        <xtce:ValidRangeSet>"
      tf.puts "          <xtce:ValidRange minInclusive=\"-1.7976931348623157e+308\" maxInclusive=\"1.7976931348623157e+308\"/>"
      tf.puts "        </xtce:ValidRangeSet>"
      tf.puts "      </xtce:FloatArgumentType>"
      # String initialValue is the value itself, unquoted
      tf.puts "      <xtce:StringArgumentType name=\"CMD_PKT_CMD_STRING_Type\" characterWidth=\"8\" initialValue=\"DEAD\" shortDescription=\"String\">"
      tf.puts "        <xtce:UnitSet/>"
      tf.puts "        <xtce:StringDataEncoding encoding=\"UTF-8\">"
      tf.puts "          <xtce:SizeInBits>"
      tf.puts "            <xtce:Fixed>"
      tf.puts "              <xtce:FixedValue>32</xtce:FixedValue>"
      tf.puts "            </xtce:Fixed>"
      tf.puts "            <xtce:TerminationChar>00</xtce:TerminationChar>"
      tf.puts "          </xtce:SizeInBits>"
      tf.puts "        </xtce:StringDataEncoding>"
      tf.puts "      </xtce:StringArgumentType>"
      tf.puts "      <xtce:StringArgumentType name=\"CMD_PKT_CMD_STRING2_Type\" characterWidth=\"8\" initialValue=\"0xDEAD\" shortDescription=\"Binary\">"
      tf.puts "        <xtce:UnitSet/>"
      tf.puts "        <xtce:StringDataEncoding encoding=\"UTF-8\">"
      tf.puts "          <xtce:SizeInBits>"
      tf.puts "            <xtce:Fixed>"
      tf.puts "              <xtce:FixedValue>32</xtce:FixedValue>"
      tf.puts "            </xtce:Fixed>"
      tf.puts "            <xtce:TerminationChar>00</xtce:TerminationChar>"
      tf.puts "          </xtce:SizeInBits>"
      tf.puts "        </xtce:StringDataEncoding>"
      tf.puts "      </xtce:StringArgumentType>"
      tf.puts "      <xtce:BinaryArgumentType name=\"CMD_PKT_CMD_BLOCK_Type\" initialValue=\"BEEF\" shortDescription=\"Block\">"
      tf.puts "        <xtce:UnitSet/>"
      tf.puts "        <xtce:BinaryDataEncoding>"
      tf.puts "          <xtce:SizeInBits>"
      tf.puts "            <xtce:FixedValue>32</xtce:FixedValue>"
      tf.puts "          </xtce:SizeInBits>"
      tf.puts "        </xtce:BinaryDataEncoding>"
      tf.puts "      </xtce:BinaryArgumentType>"
      tf.puts "    </xtce:ArgumentTypeSet>"
      tf.puts "    <xtce:MetaCommandSet>"
      tf.puts "      <xtce:MetaCommand name=\"CMD_PKT_Base\" abstract=\"true\">"
      tf.puts "        <xtce:ArgumentList>"
      tf.puts "          <xtce:Argument name=\"CMD_UNSIGNED\" argumentTypeRef=\"CMD_PKT_CMD_UNSIGNED_Type\" initialValue=\"TRUE\"/>"
      tf.puts "          <xtce:Argument name=\"CMD_SIGNED\" argumentTypeRef=\"CMD_PKT_CMD_SIGNED_Type\" initialValue=\"0\"/>"
      tf.puts "          <xtce:Argument name=\"CMD_ARRAY\" argumentTypeRef=\"CMD_PKT_CMD_ARRAY_ArrayType\"/>"
      tf.puts "          <xtce:Argument name=\"CMD_FLOAT\" argumentTypeRef=\"CMD_PKT_CMD_FLOAT_Type\" initialValue=\"10.0\"/>"
      tf.puts "          <xtce:Argument name=\"CMD_DOUBLE\" argumentTypeRef=\"CMD_PKT_CMD_DOUBLE_Type\" initialValue=\"0.0\"/>"
      tf.puts "          <xtce:Argument name=\"CMD_STRING\" argumentTypeRef=\"CMD_PKT_CMD_STRING_Type\" initialValue=\"DEAD\"/>"
      tf.puts "          <xtce:Argument name=\"CMD_STRING2\" argumentTypeRef=\"CMD_PKT_CMD_STRING2_Type\" initialValue=\"0xDEAD\"/>"
      tf.puts "          <xtce:Argument name=\"CMD_BLOCK\" argumentTypeRef=\"CMD_PKT_CMD_BLOCK_Type\" initialValue=\"BEEF\"/>"
      tf.puts "        </xtce:ArgumentList>"
      tf.puts "        <xtce:CommandContainer name=\"CMD_PKT_CommandsBase\">"
      tf.puts "          <xtce:EntryList>"
      tf.puts "            <xtce:ParameterRefEntry parameterRef=\"CMD_OPCODE\"/>"
      tf.puts "            <xtce:ArgumentRefEntry argumentRef=\"CMD_UNSIGNED\"/>"
      tf.puts "            <xtce:ArgumentRefEntry argumentRef=\"CMD_SIGNED\"/>"
      tf.puts "            <xtce:ArrayArgumentRefEntry argumentRef=\"CMD_ARRAY\">"
      tf.puts "              <xtce:DimensionList>"
      tf.puts "                <xtce:Dimension>"
      tf.puts "                  <xtce:StartingIndex>"
      tf.puts "                    <xtce:FixedValue>0</xtce:FixedValue>"
      tf.puts "                  </xtce:StartingIndex>"
      tf.puts "                  <xtce:EndingIndex>"
      tf.puts "                    <xtce:FixedValue>9</xtce:FixedValue>"
      tf.puts "                  </xtce:EndingIndex>"
      tf.puts "                </xtce:Dimension>"
      tf.puts "              </xtce:DimensionList>"
      tf.puts "            </xtce:ArrayArgumentRefEntry>"
      tf.puts "            <xtce:ArgumentRefEntry argumentRef=\"CMD_FLOAT\"/>"
      tf.puts "            <xtce:ArgumentRefEntry argumentRef=\"CMD_DOUBLE\"/>"
      tf.puts "            <xtce:ArgumentRefEntry argumentRef=\"CMD_STRING\"/>"
      tf.puts "            <xtce:ArgumentRefEntry argumentRef=\"CMD_STRING2\"/>"
      tf.puts "            <xtce:ArgumentRefEntry argumentRef=\"CMD_BLOCK\"/>"
      tf.puts "          </xtce:EntryList>"
      tf.puts "        </xtce:CommandContainer>"
      tf.puts "      </xtce:MetaCommand>"
      tf.puts "      <xtce:MetaCommand name=\"CMD_PKT\" shortDescription=\"Command\">"
      tf.puts "        <xtce:AliasSet>"
      tf.puts "          <xtce:Alias nameSpace=\"COSMOS\" alias=\"CMD/PKT\"/>"
      tf.puts "        </xtce:AliasSet>"
      tf.puts "        <xtce:BaseMetaCommand metaCommandRef=\"CMD_PKT_Base\"/>"
      tf.puts "        <xtce:CommandContainer name=\"CMD_PKT_Commands\">"
      tf.puts "          <xtce:EntryList/>"
      tf.puts "          <xtce:BaseContainer containerRef=\"CMD_PKT_CommandsBase\">"
      tf.puts "            <xtce:RestrictionCriteria>"
      tf.puts "              <xtce:ComparisonList>"
      tf.puts "                <xtce:Comparison parameterRef=\"CMD_OPCODE\" value=\"0\"/>"
      tf.puts "              </xtce:ComparisonList>"
      tf.puts "            </xtce:RestrictionCriteria>"
      tf.puts "          </xtce:BaseContainer>"
      tf.puts "        </xtce:CommandContainer>"
      tf.puts "      </xtce:MetaCommand>"
      tf.puts "    </xtce:MetaCommandSet>"
      tf.puts "  </xtce:CommandMetaData>"
      tf.puts "</xtce:SpaceSystem>"
      tf.close
      tf
    end

    def algorithm_xtce
      tf = Tempfile.new(["unittest", ".xtce"])

      tf.puts "<?xml version=\"1.0\" encoding=\"UTF-8\"?>"
      tf.puts "<xtce:SpaceSystem xmlns:xtce=\"http://www.omg.org/spec/XTCE/20250214\" xmlns:xsi=\"http://www.w3.org/2001/XMLSchema-instance\" name=\"TGT1\" xsi:schemaLocation=\"http://www.omg.org/spec/XTCE/20250214 https://www.omg.org/spec/XTCE/20250214/SpaceSystem.xsd\">"
      tf.puts "  <xtce:TelemetryMetaData>"
      tf.puts "    <xtce:ParameterTypeSet>"
      tf.puts "<!--TODO: "
      tf.puts "	<xtce:TODOParameterType name=\"ITEM1_DERIVED_Type\" shortDescription=\"DERIVED Item\" />"
      tf.puts "-->"
      tf.puts ""
      tf.puts "<!--TODO: "
      tf.puts "	<xtce:TODOParameterType name=\"ITEM2_DERIVED_Type\" shortDescription=\"DERIVED Item\" />"
      tf.puts "-->"
      tf.puts "<xtce:IntegerParameterType name=\"ID_Type\" shortDescription=\"Integer Item\" signed=\"true\"><xtce:UnitSet/><xtce:IntegerDataEncoding sizeInBits=\"16\" encoding=\"twosComplement\" byteOrder=\"leastSignificantByteFirst\"/></xtce:IntegerParameterType></xtce:ParameterTypeSet>"
      tf.puts "    <xtce:ParameterSet>"
      tf.puts "<!-- TODO: "
      tf.puts "	<xtce:Parameter name=\"ITEM1_DERIVED\" parameterTypeRef=\"ITEM1_DERIVED_Type\">"
      tf.puts "\t\t<xtce:ParameterProperties dataSource=\"derived\"/>"
      tf.puts "		<xtce:AliasSet>"
      tf.puts "			<xtce:Alias nameSpace=\"COSMOS\" alias=\"ITEM1_DERIVED\"/>"
      tf.puts "		</xtce:AliasSet>"
      tf.puts "	</xtce:Parameter>"
      tf.puts "-->"
      tf.puts ""
      tf.puts "<!-- TODO: "
      tf.puts "	<xtce:Parameter name=\"ITEM2_DERIVED\" parameterTypeRef=\"ITEM2_DERIVED_Type\">"
      tf.puts "\t\t<xtce:ParameterProperties dataSource=\"derived\"/>"
      tf.puts "		<xtce:AliasSet>"
      tf.puts "			<xtce:Alias nameSpace=\"COSMOS\" alias=\"ITEM2_DERIVED\"/>"
      tf.puts "		</xtce:AliasSet>"
      tf.puts "	</xtce:Parameter>"
      tf.puts "-->"
      tf.puts "<xtce:Parameter name=\"ID\" parameterTypeRef=\"ID_Type\"/></xtce:ParameterSet>"
      tf.puts "    <xtce:ContainerSet>"
      tf.puts "      <xtce:SequenceContainer name=\"PKT2\" shortDescription=\"Packet\">"
      tf.puts "        <xtce:EntryList>"
      tf.puts "          <xtce:ParameterRefEntry parameterRef=\"ID\"/>"
      tf.puts "        </xtce:EntryList>"
      tf.puts "      </xtce:SequenceContainer>"
      tf.puts "      <xtce:SequenceContainer name=\"PKT1\" shortDescription=\"Packet\">"
      tf.puts "        <xtce:EntryList>"
      tf.puts "          <xtce:ParameterRefEntry parameterRef=\"ID\"/>"
      tf.puts "        </xtce:EntryList>"
      tf.puts "      </xtce:SequenceContainer>"
      tf.puts "    </xtce:ContainerSet>"
      tf.puts "  </xtce:TelemetryMetaData>"
      tf.puts "  <!--TODO "
      tf.puts "<AlgorithmSet>"
      tf.puts "  <CustomAlgorithm name=\"PKT2_ITEM2_DERIVED_Conversion2\">"
      tf.puts "    <ExternalAlgorithmSet>"
      tf.puts "      <ExternalAlgorithm implementationName=\"TODO\" algorithmLocation=\"TODO\"/>"
      tf.puts "    </ExternalAlgorithmSet>"
      tf.puts "    <InputSet>"
      tf.puts "      <InputParameterInstanceRef parameterRef=\"TODO\" instance=\"0\" useCalibratedValue=\"TODO\"/>"
      tf.puts "    </InputSet>"
      tf.puts "    <OutputSet>"
      tf.puts "      <OutputParameterRef parameterRef=\"ITEM2_DERIVED\"/>"
      tf.puts "    </OutputSet>"
      tf.puts "    <TriggerSet name=\"triggerSet\">"
      tf.puts "      <OnParameterUpdateTrigger parameterRef=\"TODO\"/>"
      tf.puts "    </TriggerSet>"
      tf.puts "  </CustomAlgorithm>"
      tf.puts "  <CustomAlgorithm name=\"PKT1_ITEM1_DERIVED_Conversion2\">"
      tf.puts "    <ExternalAlgorithmSet>"
      tf.puts "      <ExternalAlgorithm implementationName=\"TODO\" algorithmLocation=\"TODO\"/>"
      tf.puts "    </ExternalAlgorithmSet>"
      tf.puts "    <InputSet>"
      tf.puts "      <InputParameterInstanceRef parameterRef=\"TODO\" instance=\"0\" useCalibratedValue=\"TODO\"/>"
      tf.puts "    </InputSet>"
      tf.puts "    <OutputSet>"
      tf.puts "      <OutputParameterRef parameterRef=\"ITEM1_DERIVED\"/>"
      tf.puts "    </OutputSet>"
      tf.puts "    <TriggerSet name=\"triggerSet\">"
      tf.puts "      <OnParameterUpdateTrigger parameterRef=\"TODO\"/>"
      tf.puts "    </TriggerSet>"
      tf.puts "  </CustomAlgorithm>"
      tf.puts "</AlgorithmSet>"
      tf.puts ""
      tf.puts "-->"
      tf.puts "</xtce:SpaceSystem>"
      tf.close
      tf
    end

    def special_packet_time_xtce
      tf = Tempfile.new(["unittest", ".xtce"])

      tf.puts "<?xml version=\"1.0\" encoding=\"UTF-8\"?>"
      tf.puts "<xtce:SpaceSystem xmlns:xtce=\"http://www.omg.org/spec/XTCE/20250214\" xmlns:xsi=\"http://www.w3.org/2001/XMLSchema-instance\" name=\"TGT1\" xsi:schemaLocation=\"http://www.omg.org/spec/XTCE/20250214 https://www.omg.org/spec/XTCE/20250214/SpaceSystem.xsd\">"
      tf.puts "  <xtce:TelemetryMetaData>"
      tf.puts "    <xtce:ParameterTypeSet>"
      tf.puts "<!--TODO: "
      tf.puts "	<xtce:AbsoluteTimeParameterType name=\"PACKET_TIME_Type\">"
      tf.puts "		<TODO/>"
      tf.puts "	</xtce:AbsoluteTimeParameterType>"
      tf.puts "-->"
      tf.puts "<xtce:IntegerParameterType name=\"ID_Type\" shortDescription=\"Integer Item\" signed=\"true\"><xtce:UnitSet/><xtce:IntegerDataEncoding sizeInBits=\"16\" encoding=\"twosComplement\" byteOrder=\"leastSignificantByteFirst\"/></xtce:IntegerParameterType></xtce:ParameterTypeSet>"
      tf.puts "    <xtce:ParameterSet>"
      tf.puts "<!-- TODO: "
      tf.puts "	<xtce:Parameter name=\"PACKET_TIME\" parameterTypeRef=\"PACKET_TIME_Type\">"
      tf.puts "		<xtce:ParameterProperties dataSource=\"derived\"/>"
      tf.puts "	</xtce:Parameter>"
      tf.puts "-->"
      tf.puts "<xtce:Parameter name=\"ID\" parameterTypeRef=\"ID_Type\"><xtce:ParameterProperties><xtce:TimeAssociation parameterRef=\"PACKET_TIME\"/></xtce:ParameterProperties></xtce:Parameter></xtce:ParameterSet>"
      tf.puts "    <xtce:ContainerSet>"
      tf.puts "      <xtce:SequenceContainer name=\"PKT1\" shortDescription=\"Packet\">"
      tf.puts "        <xtce:EntryList>"
      tf.puts "          <xtce:ParameterRefEntry parameterRef=\"ID\"/>"
      tf.puts "        </xtce:EntryList>"
      tf.puts "      </xtce:SequenceContainer>"
      tf.puts "    </xtce:ContainerSet>"
      tf.puts "  </xtce:TelemetryMetaData>"
      tf.puts "</xtce:SpaceSystem>"
      tf.close
      tf
    end


    describe "Convert CMD and TLM definitions" do
      before(:each) do
        @pc = PacketConfig.new
      end

      after(:each) do
        # Several tests here define a top-level Conversion2 class via `load`. Ruby
        # reopens (not replaces) the constant, so a custom initialize would leak
        # into other spec files that also define Conversion2. Remove it to isolate.
        Object.send(:remove_const, :Conversion2) if Object.const_defined?(:Conversion2)
      end

      # Validate a generated XTCE file against the vendored OMG XTCE schema it declares.
      # The schema imports xml.xsd via a relative path, so validate from within the
      # schema directory to resolve it offline.
      def assert_xtce_schema_valid(xml_path)
        errors = XtceConverter.schema_errors(xml_path)
        expect(errors).to be_empty, "XTCE schema validation errors:\n#{errors.join("\n")}"
      end

      it "converts simple tlm and aliases name" do
        expected_tf = telemetry_file("TGT1") do |telem_file|
          sample_simple_tlm_packet_with_alias(telem_file)
        end
        tf = Tempfile.new('unittest')
        tlm1 = "TELEMETRY TGT1 TLMPKT BIG_ENDIAN \"TLMPKT Description\"\n"\
               "  ID_ITEM TLM.OPCODE 0 8 UINT 0 \"TLM_OPCODE Description\"\n"
        tf.puts tlm1
        tf.close
        @pc.process_file(tf.path, "TGT1")
        spec_install = File.join("..", "..", "install")
        @pc.to_xtce(spec_install, "PACKET_TIME")
        xml_path = File.join(spec_install, "TGT1", "cmd_tlm", "tgt1.xtce")
        assert_xtce_schema_valid(xml_path)
        xtce_doc = Nokogiri::XML(File.open(xml_path))
        expected_output = Nokogiri::XML(File.open(expected_tf.path))
        expect(xtce_doc).to be_equivalent_to(expected_output)
        expected_tf.unlink
        tf.unlink
        FileUtils.rm_rf File.join(spec_install, "TGT1")
      end

      it "converts simple cmd and aliases name" do
        expected_tf = command_file("TGT1") do |cmd_file|
          sample_simple_cmd_packet_with_alias(cmd_file)
        end
        tf = Tempfile.new('unittest')
        cmd = "COMMAND TGT1 CMDPKT LITTLE_ENDIAN \"Command\"\n"\
              "  ID_PARAMETER CMD[0].ATTRIBUTES/ID 0 16 UINT 0 0 0 \"CMD_ID Description\"\n"\
              "  PARAMETER CMD[0].ATTRIBUTES/BOOL 16 16 UINT 0 65535 1 \"Unsigned\"\n"\
              "    STATE FALSE 0\n"\
              "    STATE TRUE 1\n"
        tf.puts cmd
        tf.close
        @pc.process_file(tf.path, "TGT1")
        spec_install = File.join("..", "..", "install")
        @pc.to_xtce(spec_install, "PACKET_TIME")
        xml_path = File.join(spec_install, "TGT1", "cmd_tlm", "tgt1.xtce")
        assert_xtce_schema_valid(xml_path)
        Nokogiri::XML(File.open(xml_path))
        Nokogiri::XML(File.open(expected_tf.path))
        expected_tf.unlink
        tf.unlink
        FileUtils.rm_rf File.join(spec_install, "TGT1")
      end

      it "converts tlm packet with dynamic string" do
        expected_tf = telemetry_file("TGT1") do |file|
          sample_tlm_with_dynamic_string(file)
        end
        tf = Tempfile.new('unittest')
        tlm1 = "TELEMETRY TGT1 TLMPKT BIG_ENDIAN \"TLMPKT Description\"\n"\
               "  ID_ITEM OPCODE 0 8 UINT 0 \"OPCODE Description\"\n"\
               "  APPEND_ITEM DYNAMIC 0 STRING \"DYNAMIC Description\"\n"
        tf.puts tlm1
        tf.close
        @pc.process_file(tf.path, "TGT1")
        spec_install = File.join("..", "..", "install")
        @pc.to_xtce(spec_install, "PACKET_TIME")
        xml_path = File.join(spec_install, "TGT1", "cmd_tlm", "tgt1.xtce")
        assert_xtce_schema_valid(xml_path)
        xtce_doc = Nokogiri::XML(File.open(xml_path))
        expected_output = Nokogiri::XML(File.open(expected_tf.path))
        expect(xtce_doc).to be_equivalent_to(expected_output)
        expected_tf.unlink
        tf.unlink
        FileUtils.rm_rf File.join(spec_install, "TGT1")
      end

      it "converts adds ancillary data to indicate packet is 'ALLOW_SHORT'" do
        expected_tf = telemetry_file("TGT1") do |file|
          sample_simple_tlm_packet_with_alias(file, with_allow_short: true)
        end
        tf = Tempfile.new('unittest')
        tlm1 = "TELEMETRY TGT1 TLMPKT BIG_ENDIAN \"TLMPKT Description\"\n"\
               "  ALLOW_SHORT \n"\
               "  ID_ITEM TLM.OPCODE 0 8 UINT 0 \"TLM_OPCODE Description\"\n"
        tf.puts tlm1
        tf.close
        @pc.process_file(tf.path, "TGT1")
        spec_install = File.join("..", "..", "install")
        @pc.to_xtce(spec_install, "PACKET_TIME")
        xml_path = File.join(spec_install, "TGT1", "cmd_tlm", "tgt1.xtce")
        assert_xtce_schema_valid(xml_path)
        xtce_doc = Nokogiri::XML(File.open(xml_path))
        expected_output = Nokogiri::XML(File.open(expected_tf.path))
        expect(xtce_doc).to be_equivalent_to(expected_output)
        expected_tf.unlink
        tf.unlink
        FileUtils.rm_rf File.join(spec_install, "TGT1")
      end

      it "comibnes two targets' xtce files with no root specified" do
        expected_tf = no_root_specified("TGT1", "TGT2")
        tf_tgt1 = Tempfile.new('unittest')
        tlm = "TELEMETRY TGT1 TLMPKT BIG_ENDIAN \"TLMPKT Description\"\n"\
               "  ID_ITEM TLM.OPCODE 0 8 UINT 0 \"TLM_OPCODE Description\"\n"
        tf_tgt1.puts tlm
        cmd = "COMMAND TGT1 CMDPKT LITTLE_ENDIAN \"Command\"\n"\
              "  ID_PARAMETER CMD[0].ATTRIBUTES/ID 0 16 UINT 0 0 0 \"CMD_ID Description\"\n"\
              "  PARAMETER CMD[0].ATTRIBUTES/BOOL 16 16 UINT 0 65535 1 \"Unsigned\"\n"\
              "    STATE FALSE 0\n"\
              "    STATE TRUE 1\n"
        tf_tgt1.puts cmd
        tf_tgt1.close
        @pc.process_file(tf_tgt1.path, "TGT1")
        tf_tgt2 = Tempfile.new('unittest')
        tlm = "TELEMETRY TGT2 TLMPKT BIG_ENDIAN \"TLMPKT Description\"\n"\
               "  ID_ITEM TLM.OPCODE 0 8 UINT 0 \"TLM_OPCODE Description\"\n"
        tf_tgt2.puts tlm
        cmd = "COMMAND TGT2 CMDPKT LITTLE_ENDIAN \"Command\"\n"\
              "  ID_PARAMETER CMD[0].ATTRIBUTES/ID 0 16 UINT 0 0 0 \"CMD_ID Description\"\n"\
              "  PARAMETER CMD[0].ATTRIBUTES/BOOL 16 16 UINT 0 65535 1 \"Unsigned\"\n"\
              "    STATE FALSE 0\n"\
              "    STATE TRUE 1\n"
        tf_tgt2.puts cmd
        tf_tgt2.close
        @pc.process_file(tf_tgt2.path, "TGT2")
        spec_install = File.join("..", "..", "install")
        @pc.to_xtce(spec_install, "PACKET_TIME")
        combination_dir = File.join(spec_install)
        output_path = XtceConverter.combine_output_xtce(combination_dir)
        assert_xtce_schema_valid(output_path)
        result_xml = Nokogiri::XML(File.open(output_path))

        expected_output = Nokogiri::XML(File.open(expected_tf.path))
        expect(result_xml).to be_equivalent_to(expected_output)
        expected_tf.unlink
        tf_tgt1.unlink
        tf_tgt2.unlink
        FileUtils.rm_rf File.join(spec_install, "TGT1")
        FileUtils.rm_rf File.join(spec_install, "TGT2")
        FileUtils.rm_rf File.join(spec_install, "TARGETS_COMBINED")
      end

      it "combines two targets' xtce files with TGT1 as the root" do
        expected_tf = root_specified("TGT1", "TGT2")
        tf_tgt1 = Tempfile.new('unittest')
        tlm = "TELEMETRY TGT1 TLMPKT BIG_ENDIAN \"TLMPKT Description\"\n"\
               "  ID_ITEM TLM.OPCODE 0 8 UINT 0 \"TLM_OPCODE Description\"\n"
        tf_tgt1.puts tlm
        cmd = "COMMAND TGT1 CMDPKT LITTLE_ENDIAN \"Command\"\n"\
              "  ID_PARAMETER CMD[0].ATTRIBUTES/ID 0 16 UINT 0 0 0 \"CMD_ID Description\"\n"\
              "  PARAMETER CMD[0].ATTRIBUTES/BOOL 16 16 UINT 0 65535 1 \"Unsigned\"\n"\
              "    STATE FALSE 0\n"\
              "    STATE TRUE 1\n"
        tf_tgt1.puts cmd
        tf_tgt1.close
        @pc.process_file(tf_tgt1.path, "TGT1")
        tf_tgt2 = Tempfile.new('unittest')
        tlm = "TELEMETRY TGT2 TLMPKT BIG_ENDIAN \"TLMPKT Description\"\n"\
               "  ID_ITEM TLM.OPCODE 0 8 UINT 0 \"TLM_OPCODE Description\"\n"
        tf_tgt2.puts tlm
        cmd = "COMMAND TGT2 CMDPKT LITTLE_ENDIAN \"Command\"\n"\
              "  ID_PARAMETER CMD[0].ATTRIBUTES/ID 0 16 UINT 0 0 0 \"CMD_ID Description\"\n"\
              "  PARAMETER CMD[0].ATTRIBUTES/BOOL 16 16 UINT 0 65535 1 \"Unsigned\"\n"\
              "    STATE FALSE 0\n"\
              "    STATE TRUE 1\n"
        tf_tgt2.puts cmd
        tf_tgt2.close
        @pc.process_file(tf_tgt2.path, "TGT2")
        spec_install = File.join("..", "..", "install")
        @pc.to_xtce(spec_install, "PACKET_TIME")
        combination_dir = File.join(spec_install)
        output_path = XtceConverter.combine_output_xtce(combination_dir, "TGT1")
        assert_xtce_schema_valid(output_path)
        result_xml = Nokogiri::XML(File.open(output_path))

        expected_output = Nokogiri::XML(File.open(expected_tf.path))
        expect(result_xml).to be_equivalent_to(expected_output)
        expected_tf.unlink
        tf_tgt1.unlink
        tf_tgt2.unlink
        FileUtils.rm_rf File.join(spec_install, "TGT1")
        FileUtils.rm_rf File.join(spec_install, "TGT2")
        FileUtils.rm_rf File.join(spec_install, "TARGETS_COMBINED")
      end

      it "combines two targets' xtce files with TGT2 as the root" do
        expected_tf = root_specified("TGT2", "TGT1")
        tf_tgt1 = Tempfile.new('unittest')
        tlm = "TELEMETRY TGT1 TLMPKT BIG_ENDIAN \"TLMPKT Description\"\n"\
               "  ID_ITEM TLM.OPCODE 0 8 UINT 0 \"TLM_OPCODE Description\"\n"
        tf_tgt1.puts tlm
        cmd = "COMMAND TGT1 CMDPKT LITTLE_ENDIAN \"Command\"\n"\
              "  ID_PARAMETER CMD[0].ATTRIBUTES/ID 0 16 UINT 0 0 0 \"CMD_ID Description\"\n"\
              "  PARAMETER CMD[0].ATTRIBUTES/BOOL 16 16 UINT 0 65535 1 \"Unsigned\"\n"\
              "    STATE FALSE 0\n"\
              "    STATE TRUE 1\n"
        tf_tgt1.puts cmd
        tf_tgt1.close
        @pc.process_file(tf_tgt1.path, "TGT1")
        tf_tgt2 = Tempfile.new('unittest')
        tlm = "TELEMETRY TGT2 TLMPKT BIG_ENDIAN \"TLMPKT Description\"\n"\
               "  ID_ITEM TLM.OPCODE 0 8 UINT 0 \"TLM_OPCODE Description\"\n"
        tf_tgt2.puts tlm
        cmd = "COMMAND TGT2 CMDPKT LITTLE_ENDIAN \"Command\"\n"\
              "  ID_PARAMETER CMD[0].ATTRIBUTES/ID 0 16 UINT 0 0 0 \"CMD_ID Description\"\n"\
              "  PARAMETER CMD[0].ATTRIBUTES/BOOL 16 16 UINT 0 65535 1 \"Unsigned\"\n"\
              "    STATE FALSE 0\n"\
              "    STATE TRUE 1\n"
        tf_tgt2.puts cmd
        tf_tgt2.close
        @pc.process_file(tf_tgt2.path, "TGT2")
        spec_install = File.join("..", "..", "install")
        @pc.to_xtce(spec_install, "PACKET_TIME")
        combination_dir = File.join(spec_install)
        output_path = XtceConverter.combine_output_xtce(combination_dir, "TGT2")
        assert_xtce_schema_valid(output_path)
        result_xml = Nokogiri::XML(File.open(output_path))
        expected_output = Nokogiri::XML(File.open(expected_tf.path))
        expect(result_xml).to be_equivalent_to(expected_output)
        expected_tf.unlink
        tf_tgt1.unlink
        tf_tgt2.unlink
        FileUtils.rm_rf File.join(spec_install, "TGT1")
        FileUtils.rm_rf File.join(spec_install, "TGT2")
        FileUtils.rm_rf File.join(spec_install, "TARGETS_COMBINED")
      end

      it "does not combine xtce since no target exists" do
        spec_install = File.join("..", "..", "install")
        combination_dir = File.join(spec_install)
        output_path = XtceConverter.combine_output_xtce(combination_dir)
        expect(output_path).to be_equivalent_to(nil)
      end

      it "does not combine xtce since only one target exists" do
        tf_tgt1 = Tempfile.new('unittest')
        tlm = "TELEMETRY TGT1 TLMPKT BIG_ENDIAN \"TLMPKT Description\"\n"\
               "  ID_ITEM TLM.OPCODE 0 8 UINT 0 \"TLM_OPCODE Description\"\n"
        tf_tgt1.puts tlm
        cmd = "COMMAND TGT1 CMDPKT LITTLE_ENDIAN \"Command\"\n"\
              "  ID_PARAMETER CMD[0].ATTRIBUTES/ID 0 16 UINT 0 0 0 \"CMD_ID Description\"\n"\
              "  PARAMETER CMD[0].ATTRIBUTES/BOOL 16 16 UINT 0 65535 1 \"Unsigned\"\n"\
              "    STATE FALSE 0\n"\
              "    STATE TRUE 1\n"
        tf_tgt1.puts cmd
        tf_tgt1.close
        @pc.process_file(tf_tgt1.path, "TGT1")
        spec_install = File.join("..", "..", "install")
        @pc.to_xtce(spec_install, "PACKET_TIME")
        combination_dir = File.join(spec_install)
        output_path = XtceConverter.combine_output_xtce(combination_dir)
        expect(output_path).to be_equivalent_to(nil)
        tf_tgt1.unlink
        FileUtils.rm_rf File.join(spec_install, "TGT1")
      end


      it "converts basic types provided in cosmos definitions" do
        expected_tf = basic_types()
        tf = Tempfile.new('unittest')
        cmd = "COMMAND TGT1 CMD/PKT LITTLE_ENDIAN \"Command\"\n"\
              "  ID_PARAMETER OPCODE 0 16 UINT 0 0 0 \"Opcode\"\n"\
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
        tlm1 = "TELEMETRY TGT1 TLM/PKT BIG_ENDIAN \"Telemetry\"\n"\
               "  ID_ITEM OPCODE 0 8 UINT 1 \"Opcode\"\n"\
               "  ITEM UNSIGNED 8 8 UINT \"Unsigned\"\n"\
               "    STATE FALSE 0\n"\
               "    STATE TRUE 1\n"\
               "  ITEM SIGNED 16 8 INT \"Signed\"\n"\
               "    UNITS Kilos K\n"\
               "  ARRAY_ITEM ARRAY.ITEM 24 8 UINT 80 \"Array\"\n"\
               "  ITEM FLOAT 104 32 FLOAT \"Float\"\n"\
               "    POLY_READ_CONVERSION 10.0 0.5 0.25\n"\
               "  ITEM DOUBLE 136 64 FLOAT \"Double\"\n"\
               "    LIMITS DEFAULT 1 ENABLED -80.0 -70.0 60.0 80.0\n"\
               "  ITEM STRING 200 32 STRING \"String\"\n"\
               "  ITEM BLOCK 232 32 BLOCK \"Block\"\n"\
               "  ITEM NOT_PACKED 300 8 UINT \"Not packed\"\n"
        tf.puts tlm1
        tf.close
        @pc.process_file(tf.path, "TGT1")
        spec_install = File.join("..", "..", "install")
        @pc.to_xtce(spec_install, "PACKET_TIME")
        xml_path = File.join(spec_install, "TGT1", "cmd_tlm", "tgt1.xtce")
        assert_xtce_schema_valid(xml_path)
        expect(File.exist?(xml_path)).to be true
        xtce_doc = Nokogiri::XML(File.open(xml_path))
        expected_result_xml = Nokogiri::XML(File.open(expected_tf))
        expect(xtce_doc).to be_equivalent_to(expected_result_xml)
        expected_tf.unlink
        tf.unlink
        FileUtils.rm_rf File.join(spec_install, "TGT1")
      end

      it "generates XTCE that validates against the OMG XTCE 1.2 schema" do
        tf = Tempfile.new('unittest')
        # Include an array argument to exercise ArrayArgumentRefEntry, which the
        # XTCE 1.2 schema requires to use argumentRef (not parameterRef).
        cmd = "COMMAND TGT1 CMDPKT LITTLE_ENDIAN \"Command\"\n"\
              "  ID_PARAMETER OPCODE 0 16 UINT 0 0 0 \"Opcode\"\n"\
              "  ARRAY_PARAMETER CMD_ARRAY 16 64 FLOAT 640 \"Array of 10 64bit floats\"\n"
        tf.puts cmd
        tf.close
        @pc.process_file(tf.path, "TGT1")
        spec_install = File.join("..", "..", "install")
        @pc.to_xtce(spec_install, "PACKET_TIME")
        xml_path = File.join(spec_install, "TGT1", "cmd_tlm", "tgt1.xtce")
        assert_xtce_schema_valid(xml_path)
        tf.unlink
        FileUtils.rm_rf File.join(spec_install, "TGT1")
      end

      it "rejects ArrayArgumentRefEntry using parameterRef against the XTCE 1.2 schema" do
        # Guards the fix for the regression where array command arguments were
        # exported with parameterRef. The XTCE 1.2 schema requires argumentRef, so
        # the buggy form below must be reported as invalid.
        buggy = <<~XTCE
          <?xml version="1.0" encoding="UTF-8"?>
          <xtce:SpaceSystem xmlns:xtce="http://www.omg.org/spec/XTCE/20180204" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" name="TGT1" xsi:schemaLocation="http://www.omg.org/spec/XTCE/20180204 https://www.omg.org/spec/XTCE/20180204/SpaceSystem.xsd">
            <xtce:CommandMetaData>
              <xtce:ArgumentTypeSet>
                <xtce:FloatArgumentType name="CMDPKT_CMD_ARRAY_Type" sizeInBits="64">
                  <xtce:UnitSet/>
                  <xtce:FloatDataEncoding sizeInBits="64" encoding="IEEE754_1985"/>
                </xtce:FloatArgumentType>
                <xtce:ArrayArgumentType name="CMDPKT_CMD_ARRAY_ArrayType" arrayTypeRef="CMDPKT_CMD_ARRAY_Type">
                  <xtce:DimensionList>
                    <xtce:Dimension>
                      <xtce:StartingIndex><xtce:FixedValue>0</xtce:FixedValue></xtce:StartingIndex>
                      <xtce:EndingIndex><xtce:FixedValue>0</xtce:FixedValue></xtce:EndingIndex>
                    </xtce:Dimension>
                  </xtce:DimensionList>
                </xtce:ArrayArgumentType>
              </xtce:ArgumentTypeSet>
              <xtce:MetaCommandSet>
                <xtce:MetaCommand name="CMDPKT">
                  <xtce:ArgumentList>
                    <xtce:Argument name="CMD_ARRAY" argumentTypeRef="CMDPKT_CMD_ARRAY_ArrayType"/>
                  </xtce:ArgumentList>
                  <xtce:CommandContainer name="CMDPKT_Commands">
                    <xtce:EntryList>
                      <xtce:ArrayArgumentRefEntry parameterRef="CMD_ARRAY">
                        <xtce:DimensionList>
                          <xtce:Dimension>
                            <xtce:StartingIndex><xtce:FixedValue>0</xtce:FixedValue></xtce:StartingIndex>
                            <xtce:EndingIndex><xtce:FixedValue>9</xtce:FixedValue></xtce:EndingIndex>
                          </xtce:Dimension>
                        </xtce:DimensionList>
                      </xtce:ArrayArgumentRefEntry>
                    </xtce:EntryList>
                  </xtce:CommandContainer>
                </xtce:MetaCommand>
              </xtce:MetaCommandSet>
            </xtce:CommandMetaData>
          </xtce:SpaceSystem>
        XTCE
        tf = Tempfile.new(['unittest', '.xtce'])
        tf.write(buggy)
        tf.close
        messages = XtceConverter.schema_errors(tf.path).join("\n")
        tf.unlink
        expect(messages).to match(/parameterRef.*not allowed/)
        expect(messages).to match(/argumentRef.*required/)
      end

      it "converts little endian conversions, ranges and unpacked items" do
        tf = Tempfile.new('unittest')
        cmd = "COMMAND TGT1 CMDPKT LITTLE_ENDIAN \"Command\"\n"\
              "  PARAMETER CMD_INT 0 16 INT -100 100 0 \"Int with a conversion\"\n"\
              "    POLY_WRITE_CONVERSION 10.0 0.5\n"\
              "  PARAMETER CMD_FLOAT 16 32 FLOAT -1.5 1.5 0.0 \"Float with a range\"\n"
        tf.puts cmd
        # A second packet sharing the ID parameter name exercises the unique ID lookup
        cmd2 = "COMMAND TGT1 CMDPKT2 LITTLE_ENDIAN \"Command\"\n"\
               "  ID_PARAMETER OPCODE 0 8 UINT 0 1 1 \"Opcode\"\n"\
               "COMMAND TGT1 CMDPKT3 LITTLE_ENDIAN \"Command\"\n"\
               "  ID_PARAMETER OPCODE 0 8 UINT 0 1 0 \"Opcode\"\n"
        tf.puts cmd2
        # A gap between items makes the packet unpacked, which locates each entry
        # explicitly. TRAILER is relative to the end of the packet.
        tlm = "TELEMETRY TGT1 TLMPKT BIG_ENDIAN \"Telemetry\"\n"\
              "  ITEM HEAD 0 8 UINT \"Head\"\n"\
              "  ITEM TRAILER -16 16 UINT \"Trailer\"\n"\
              "  ITEM DERIVED_ITEM 0 0 DERIVED \"Derived without a conversion\"\n"
        tf.puts tlm
        tf.close
        @pc.process_file(tf.path, "TGT1")
        spec_install = File.join("..", "..", "install")
        @pc.to_xtce(spec_install, "PACKET_TIME")
        xml_path = File.join(spec_install, "TGT1", "cmd_tlm", "tgt1.xtce")
        assert_xtce_schema_valid(xml_path)

        doc = Nokogiri::XML(File.read(xml_path))
        doc.remove_namespaces!
        # An integer with a polynomial conversion is exported as a float type
        int_encoding = doc.at_xpath("//FloatArgumentType[@name='CMDPKT_CMD_INT_Type']/IntegerDataEncoding")
        expect(int_encoding['byteOrder']).to eql "leastSignificantByteFirst"
        expect(int_encoding.at_xpath("DefaultCalibrator")).to_not be_nil

        float_range = doc.at_xpath("//FloatArgumentType[@name='CMDPKT_CMD_FLOAT_Type']/ValidRangeSet/ValidRange")
        expect(float_range['minInclusive']).to eql "-1.5"
        expect(float_range['maxInclusive']).to eql "1.5"

        trailer = doc.at_xpath("//ParameterRefEntry[@parameterRef='TRAILER']/LocationInContainerInBits")
        expect(trailer['referenceLocation']).to eql "containerEnd"
        expect(trailer.at_xpath("FixedValue").text).to eql "16"

        tf.unlink
        FileUtils.rm_rf File.join(spec_install, "TGT1")
      end

      it "round trips BLOCK defaults as hexBinary" do
        tf = Tempfile.new('unittest')
        # BLOCK initialValue is xs:hexBinary regardless of whether the bytes happen
        # to be printable, so both defaults export as raw hex digits.
        cmd = "COMMAND TGT1 CMDPKT BIG_ENDIAN \"Command\"\n"\
              "  ID_PARAMETER OPCODE 0 16 UINT 0 0 0 \"Opcode\"\n"\
              "  PARAMETER PRINTABLE 16 32 BLOCK \"DEAD\" \"Printable block\"\n"\
              "  PARAMETER UNPRINTABLE 48 32 BLOCK 0xDEADBEEF \"Unprintable block\"\n"
        tf.puts cmd
        tf.close
        @pc.process_file(tf.path, "TGT1")
        spec_install = File.join("..", "..", "install")
        @pc.to_xtce(spec_install, "PACKET_TIME")
        xml_path = File.join(spec_install, "TGT1", "cmd_tlm", "tgt1.xtce")
        assert_xtce_schema_valid(xml_path)

        doc = Nokogiri::XML(File.read(xml_path))
        doc.remove_namespaces!
        printable = doc.at_xpath("//BinaryArgumentType[@name='CMDPKT_PRINTABLE_Type']")
        expect(printable['initialValue']).to eql "44454144"
        unprintable = doc.at_xpath("//BinaryArgumentType[@name='CMDPKT_UNPRINTABLE_Type']")
        expect(unprintable['initialValue']).to eql "DEADBEEF"

        # Importing the generated file gives back the original defaults
        pc = PacketConfig.new
        pc.process_file(xml_path, "TGT1")
        packet = pc.commands["TGT1"]["CMDPKT"]
        expect(packet.get_item("PRINTABLE").default).to eql "DEAD"
        expect(packet.get_item("UNPRINTABLE").default).to eql "\xDE\xAD\xBE\xEF"

        tf.unlink
        FileUtils.rm_rf File.join(spec_install, "TGT1")
      end

      it "round trips STRING defaults without quoting them" do
        tf = Tempfile.new('unittest')
        cmd = "COMMAND TGT1 CMDPKT BIG_ENDIAN \"Command\"\n"\
              "  ID_PARAMETER OPCODE 0 16 UINT 0 0 0 \"Opcode\"\n"\
              "  PARAMETER STR 16 32 STRING \"DEAD\" \"String\"\n"
        tf.puts cmd
        tf.close
        @pc.process_file(tf.path, "TGT1")
        spec_install = File.join("..", "..", "install")
        @pc.to_xtce(spec_install, "PACKET_TIME")
        xml_path = File.join(spec_install, "TGT1", "cmd_tlm", "tgt1.xtce")
        assert_xtce_schema_valid(xml_path)

        doc = Nokogiri::XML(File.read(xml_path))
        doc.remove_namespaces!
        # A quoted initialValue would make the quotes part of the default for every
        # reader but our own importer
        str_type = doc.at_xpath("//StringArgumentType[@name='CMDPKT_STR_Type']")
        expect(str_type['initialValue']).to eql "DEAD"

        pc = PacketConfig.new
        pc.process_file(xml_path, "TGT1")
        expect(pc.commands["TGT1"]["CMDPKT"].get_item("STR").default).to eql "DEAD"

        tf.unlink
        FileUtils.rm_rf File.join(spec_install, "TGT1")
      end

      it "round trips a STRING default that starts with 0x" do
        tf = Tempfile.new('unittest')
        cmd = "COMMAND TGT1 CMDPKT BIG_ENDIAN \"Command\"\n"\
              "  ID_PARAMETER OPCODE 0 16 UINT 0 0 0 \"Opcode\"\n"\
              "  PARAMETER STR 16 48 STRING \"0xABCD\" \"String\"\n"
        tf.puts cmd
        tf.close
        @pc.process_file(tf.path, "TGT1")
        spec_install = File.join("..", "..", "install")
        @pc.to_xtce(spec_install, "PACKET_TIME")
        xml_path = File.join(spec_install, "TGT1", "cmd_tlm", "tgt1.xtce")
        assert_xtce_schema_valid(xml_path)

        doc = Nokogiri::XML(File.read(xml_path))
        doc.remove_namespaces!
        # Written unquoted, "0xABCD" would come back as the bytes \xAB\xCD, so it goes
        # out as the same 0x prefixed hex escape used for non printable defaults
        str_type = doc.at_xpath("//StringArgumentType[@name='CMDPKT_STR_Type']")
        expect(str_type['initialValue']).to eql "0x307841424344"

        pc = PacketConfig.new
        pc.process_file(xml_path, "TGT1")
        expect(pc.commands["TGT1"]["CMDPKT"].get_item("STR").default).to eql "0xABCD"

        tf.unlink
        FileUtils.rm_rf File.join(spec_install, "TGT1")
      end

      it "still imports the quoted STRING defaults written by COSMOS 7.2 and earlier" do
        tf = Tempfile.new(['unittest', '.xtce'])
        tf.puts <<~XTCE
          <?xml version="1.0" encoding="UTF-8"?>
          <xtce:SpaceSystem xmlns:xtce="http://www.omg.org/spec/XTCE/20180204" name="TGT1">
            <xtce:CommandMetaData>
              <xtce:ArgumentTypeSet>
                <xtce:StringArgumentType name="STR_Type" characterWidth="8" initialValue="&quot;DEAD&quot;">
                  <xtce:UnitSet/>
                  <xtce:StringDataEncoding encoding="UTF-8">
                    <xtce:SizeInBits>
                      <xtce:Fixed><xtce:FixedValue>32</xtce:FixedValue></xtce:Fixed>
                    </xtce:SizeInBits>
                  </xtce:StringDataEncoding>
                </xtce:StringArgumentType>
              </xtce:ArgumentTypeSet>
              <xtce:MetaCommandSet>
                <xtce:MetaCommand name="CMDPKT">
                  <xtce:ArgumentList>
                    <xtce:Argument name="STR" argumentTypeRef="STR_Type"/>
                  </xtce:ArgumentList>
                  <xtce:CommandContainer name="CMDPKT_Commands">
                    <xtce:EntryList>
                      <xtce:ArgumentRefEntry argumentRef="STR"/>
                    </xtce:EntryList>
                  </xtce:CommandContainer>
                </xtce:MetaCommand>
              </xtce:MetaCommandSet>
            </xtce:CommandMetaData>
          </xtce:SpaceSystem>
        XTCE
        tf.close
        @pc.process_file(tf.path, "TGT1")
        expect(@pc.commands["TGT1"]["CMDPKT"].get_item("STR").default).to eql "DEAD"
        tf.unlink
      end

      it "emits no ParameterTypeSet when a target's items are all DERIVED" do
        tf = Tempfile.new('unittest')
        # An empty ParameterTypeSet / ParameterSet is invalid per the schema
        tlm = "TELEMETRY TGT1 TLMPKT BIG_ENDIAN \"Derived only\"\n"\
              "  ITEM DERIVED_ITEM 0 0 DERIVED \"Derived\"\n"
        tf.puts tlm
        tf.close
        @pc.process_file(tf.path, "TGT1")
        spec_install = File.join("..", "..", "install")
        @pc.to_xtce(spec_install, "PACKET_TIME")
        xml_path = File.join(spec_install, "TGT1", "cmd_tlm", "tgt1.xtce")
        assert_xtce_schema_valid(xml_path)

        doc = Nokogiri::XML(File.read(xml_path))
        doc.remove_namespaces!
        expect(doc.at_xpath("//ParameterTypeSet")).to be_nil
        expect(doc.at_xpath("//ParameterSet")).to be_nil

        tf.unlink
        FileUtils.rm_rf File.join(spec_install, "TGT1")
      end

      it "does not emit a container that inherits from itself" do
        tf = Tempfile.new('unittest')
        tlm = "TELEMETRY TGT1 TLMPKT BIG_ENDIAN \"Telemetry\"\n"\
              "  ID_ITEM OPCODE 0 8 UINT 1 \"Opcode\"\n"\
              "  ITEM VALUE 8 16 UINT \"Value\"\n"
        tf.puts tlm
        # A distinct ID name so the exporter's CMD_ prefix for names shared with
        # telemetry doesn't come into it
        cmd = "COMMAND TGT1 CMDPKT BIG_ENDIAN \"Command\"\n"\
              "  ID_PARAMETER FUNC_CODE 0 8 UINT 1 1 1 \"Function code\"\n"\
              "  PARAMETER ARG 8 16 UINT 0 100 0 \"Arg\"\n"
        tf.puts cmd
        tf.close
        @pc.process_file(tf.path, "TGT1")
        spec_install = File.join("..", "..", "install")
        @pc.to_xtce(spec_install, "PACKET_TIME")
        xml_path = File.join(spec_install, "TGT1", "cmd_tlm", "tgt1.xtce")
        assert_xtce_schema_valid(xml_path)

        doc = Nokogiri::XML(File.read(xml_path))
        doc.remove_namespaces!
        # The ID comparisons need a BaseContainer, which must reference something other
        # than its own container or consumers resolving inheritance hit a cycle
        containers = doc.xpath("//SequenceContainer | //CommandContainer")
        expect(containers.size).to be > 0
        containers.each do |container|
          base = container.at_xpath("BaseContainer")
          next unless base

          expect(base['containerRef']).to_not eql container['name']
        end
        expect(doc.at_xpath("//SequenceContainer[@name='TLMPKT']/BaseContainer")['containerRef']).to eql "TLMPKT_Base"
        expect(doc.at_xpath("//SequenceContainer[@name='TLMPKT_Base']")['abstract']).to eql "true"
        expect(doc.at_xpath("//MetaCommand[@name='CMDPKT']/BaseMetaCommand")['metaCommandRef']).to eql "CMDPKT_Base"

        # And the packets still import with all their items and ID values
        pc = PacketConfig.new
        pc.process_file(xml_path, "TGT1")
        packet = pc.telemetry["TGT1"]["TLMPKT"]
        expect(packet.sorted_items.map(&:name)).to include("OPCODE", "VALUE")
        expect(packet.get_item("OPCODE").id_value).to eql 1
        command = pc.commands["TGT1"]["CMDPKT"]
        expect(command.sorted_items.map(&:name)).to include("FUNC_CODE", "ARG")
        expect(command.get_item("FUNC_CODE").id_value).to eql 1

        tf.unlink
        FileUtils.rm_rf File.join(spec_install, "TGT1")
      end

      it "only emits a ValidRange the schema can express" do
        tf = Tempfile.new('unittest')
        cmd = "COMMAND TGT1 CMDPKT BIG_ENDIAN \"Command\"\n"\
              "  PARAMETER U64 0 64 UINT MIN MAX 0 \"Uint64\"\n"\
              "  PARAMETER F64 64 64 FLOAT MIN MAX 0.0 \"Float64\"\n"\
              "  PARAMETER I16 128 16 INT -100 100 0 \"Int16\"\n"
        tf.puts cmd
        tf.close
        @pc.process_file(tf.path, "TGT1")
        spec_install = File.join("..", "..", "install")
        @pc.to_xtce(spec_install, "PACKET_TIME")
        xml_path = File.join(spec_install, "TGT1", "cmd_tlm", "tgt1.xtce")
        assert_xtce_schema_valid(xml_path)

        doc = Nokogiri::XML(File.read(xml_path))
        doc.remove_namespaces!
        # A full 64 bit UINT range exceeds IntegerRangeType's xs:long bounds
        expect(doc.at_xpath("//IntegerArgumentType[@name='CMDPKT_U64_Type']/ValidRangeSet")).to be_nil
        # FloatRangeType is xs:double, so even the FLOAT MIN / MAX defaults fit
        float_range = doc.at_xpath("//FloatArgumentType[@name='CMDPKT_F64_Type']/ValidRangeSet/ValidRange")
        expect(float_range['minInclusive'].to_f).to eql(-Float::MAX)
        expect(float_range['maxInclusive'].to_f).to eql Float::MAX
        int_range = doc.at_xpath("//IntegerArgumentType[@name='CMDPKT_I16_Type']/ValidRangeSet/ValidRange")
        expect(int_range['minInclusive']).to eql "-100"
        expect(int_range['maxInclusive']).to eql "100"

        tf.unlink
        FileUtils.rm_rf File.join(spec_install, "TGT1")
      end

      it "references arguments by the name they are declared with" do
        tf = Tempfile.new('unittest')
        # A command argument sharing a name with a telemetry parameter used to be
        # referenced as CMD_<NAME> while still being declared as <NAME>, which the
        # schema cannot catch (refs are plain strings) and which fails to re-import
        tlm = "TELEMETRY TGT1 TLMPKT BIG_ENDIAN \"Telemetry\"\n"\
              "  APPEND_ID_ITEM ID 16 INT 1 \"Identifier\"\n"\
              "  APPEND_ITEM VALUE 32 FLOAT \"Value\"\n"
        tf.puts tlm
        cmd = "COMMAND TGT1 CMDPKT BIG_ENDIAN \"Command\"\n"\
              "  APPEND_ID_PARAMETER ID 16 INT 1 1 1 \"Identifier\"\n"\
              "  APPEND_PARAMETER VALUE 32 FLOAT 0 10 5 \"Value\"\n"
        tf.puts cmd
        tf.close
        @pc.process_file(tf.path, "TGT1")
        spec_install = File.join("..", "..", "install")
        @pc.to_xtce(spec_install, "PACKET_TIME")
        xml_path = File.join(spec_install, "TGT1", "cmd_tlm", "tgt1.xtce")
        assert_xtce_schema_valid(xml_path)

        doc = Nokogiri::XML(File.read(xml_path))
        doc.remove_namespaces!
        declared = doc.xpath("//ArgumentList/Argument").map { |node| node['name'] }
        referenced = doc.xpath("//EntryList/ArgumentRefEntry | //EntryList/ArrayArgumentRefEntry").map do |node|
          node['argumentRef']
        end
        expect(referenced).to_not be_empty
        expect(referenced - declared).to be_empty
        # The ID item is a Parameter in CommandMetaData, where CMD_ does disambiguate it
        # from the telemetry parameter of the same name
        expect(doc.at_xpath("//CommandMetaData//Parameter[@name='CMD_ID']")).to_not be_nil

        # And the file imports, which it could not do with a dangling reference
        pc = PacketConfig.new
        pc.process_file(xml_path, "TGT1")
        expect(pc.commands["TGT1"]["CMDPKT"].get_item("VALUE").default).to eql 5.0

        tf.unlink
        FileUtils.rm_rf File.join(spec_install, "TGT1")
      end

      it "round trips ID values of items whose state names look like numbers" do
        tf = Tempfile.new('unittest')
        # The Comparison holds the raw ID value. Without useCalibratedValue="false" the
        # importer reads it as a state name first, and state "2" is raw value 1.
        tf.puts <<~CONFIG
          TELEMETRY TGT1 TLMPKT BIG_ENDIAN "Telemetry"
            APPEND_ID_ITEM MODE 8 UINT 2 "Mode"
              STATE "2" 1
              STATE OTHER 2
            APPEND_ITEM VALUE 16 UINT "Value"
          COMMAND TGT1 CMDPKT BIG_ENDIAN "Command"
            APPEND_ID_PARAMETER OPCODE 8 UINT 0 255 2 "Opcode"
              STATE "2" 1
              STATE OTHER 2
            APPEND_PARAMETER VALUE 16 UINT 0 10 5 "Value"
        CONFIG
        tf.close
        @pc.process_file(tf.path, "TGT1")
        spec_install = File.join("..", "..", "install")
        @pc.to_xtce(spec_install, "PACKET_TIME")
        xml_path = File.join(spec_install, "TGT1", "cmd_tlm", "tgt1.xtce")
        assert_xtce_schema_valid(xml_path)

        doc = Nokogiri::XML(File.read(xml_path))
        doc.remove_namespaces!
        expect(doc.at_xpath("//Comparison[@parameterRef='MODE']")['useCalibratedValue']).to eql "false"
        expect(doc.at_xpath("//Comparison[@parameterRef='OPCODE']")['useCalibratedValue']).to eql "false"

        pc = PacketConfig.new
        pc.process_file(xml_path, "TGT1")
        expect(pc.telemetry["TGT1"]["TLMPKT"].get_item("MODE").id_value).to eql 2
        expect(pc.commands["TGT1"]["CMDPKT"].get_item("OPCODE").id_value).to eql 2

        tf.unlink
        FileUtils.rm_rf File.join(spec_install, "TGT1")
      end

      it "omits useCalibratedValue for ID items without states" do
        tf = Tempfile.new('unittest')
        tf.puts <<~CONFIG
          TELEMETRY TGT1 TLMPKT BIG_ENDIAN "Telemetry"
            APPEND_ID_ITEM ID 8 UINT 1 "Identifier"
        CONFIG
        tf.close
        @pc.process_file(tf.path, "TGT1")
        spec_install = File.join("..", "..", "install")
        @pc.to_xtce(spec_install, "PACKET_TIME")
        xml_path = File.join(spec_install, "TGT1", "cmd_tlm", "tgt1.xtce")

        doc = Nokogiri::XML(File.read(xml_path))
        doc.remove_namespaces!
        comparison = doc.at_xpath("//Comparison[@parameterRef='ID']")
        expect(comparison['value']).to eql "1"
        expect(comparison['useCalibratedValue']).to be_nil

        tf.unlink
        FileUtils.rm_rf File.join(spec_install, "TGT1")
      end

      it "round trips a packet with gaps between items" do
        tf = Tempfile.new('unittest')
        # Unpacked items carry a LocationInContainerInBits each, which is what lets the
        # gaps survive. The last item is positioned from the container end.
        tlm = "TELEMETRY TGT1 TLMPKT BIG_ENDIAN \"Telemetry\"\n"\
              "  ID_ITEM ID 0 16 UINT 1 \"Identifier\"\n"\
              "  ITEM AFTER_GAP 32 16 UINT \"Item after a 16 bit gap\"\n"\
              "  ITEM TRAILER -16 16 UINT \"Item from the end\"\n"
        tf.puts tlm
        tf.close
        @pc.process_file(tf.path, "TGT1")
        original = @pc.telemetry["TGT1"]["TLMPKT"].sorted_items.reject { |item| item.data_type == :DERIVED }
        spec_install = File.join("..", "..", "install")
        @pc.to_xtce(spec_install, "PACKET_TIME")
        xml_path = File.join(spec_install, "TGT1", "cmd_tlm", "tgt1.xtce")
        assert_xtce_schema_valid(xml_path)

        pc = PacketConfig.new
        pc.process_file(xml_path, "TGT1")
        reimported = pc.telemetry["TGT1"]["TLMPKT"].sorted_items.reject { |item| item.data_type == :DERIVED }

        expect(reimported.map(&:name)).to eql original.map(&:name)
        expect(reimported.map(&:bit_offset)).to eql original.map(&:bit_offset)
        expect(reimported.map(&:bit_size)).to eql original.map(&:bit_size)

        tf.unlink
        FileUtils.rm_rf File.join(spec_install, "TGT1")
      end

      it "round trips undefined (nil) limits as one sided alarm ranges" do
        tf = Tempfile.new('unittest')
        tf.puts 'TELEMETRY TGT1 TLMPKT BIG_ENDIAN "Telemetry"'
        tf.puts '  ID_ITEM ID 0 16 UINT 1 "Identifier"'
        tf.puts '  ITEM YELLOW_ONLY 16 16 INT "No red limits"'
        tf.puts '    LIMITS DEFAULT 1 ENABLED NONE -70.0 60.0 NONE'
        tf.puts '  ITEM HIGH_ONLY 32 16 INT "Only high limits"'
        tf.puts '    LIMITS DEFAULT 1 ENABLED NONE NONE 60.0 80.0'
        tf.close
        @pc.process_file(tf.path, "TGT1")
        spec_install = File.join("..", "..", "install")
        @pc.to_xtce(spec_install, "PACKET_TIME")
        xml_path = File.join(spec_install, "TGT1", "cmd_tlm", "tgt1.xtce")
        assert_xtce_schema_valid(xml_path)
        xml = File.read(xml_path)
        expect(xml).to include('<xtce:WarningRange minInclusive="-70.0" maxInclusive="60.0"/>')
        expect(xml).to include('<xtce:WarningRange maxInclusive="60.0"/>')
        expect(xml).to include('<xtce:CriticalRange maxInclusive="80.0"/>')
        expect(xml.scan('<xtce:CriticalRange').length).to eql 1

        pc = PacketConfig.new
        pc.process_file(xml_path, "TGT1")
        packet = pc.telemetry["TGT1"]["TLMPKT"]
        expect(packet.get_item("YELLOW_ONLY").limits.values[:DEFAULT]).to eql [nil, -70.0, 60.0, nil]
        expect(packet.get_item("HIGH_ONLY").limits.values[:DEFAULT]).to eql [nil, nil, 60.0, 80.0]

        tf.unlink
        FileUtils.rm_rf File.join(spec_install, "TGT1")
      end

      it "round trips item names it had to change to write valid XTCE" do
        tf = Tempfile.new('unittest')
        # Two reasons a written name differs from the item name: characters XTCE forbids,
        # and the CMD_ prefix on a command ID parameter sharing a telemetry name. Both
        # are recorded in a COSMOS AliasSet, which the importer reads back.
        tlm = "TELEMETRY TGT1 TLMPKT BIG_ENDIAN \"Telemetry\"\n"\
              "  APPEND_ID_ITEM ID 16 UINT 1 \"Identifier\"\n"
        tf.puts tlm
        cmd = "COMMAND TGT1 CMDPKT BIG_ENDIAN \"Command\"\n"\
              "  APPEND_ID_PARAMETER ID 16 UINT 1 1 1 \"Identifier\"\n"\
              "  APPEND_PARAMETER ARG[0].VALUE 16 UINT 0 100 5 \"Mangled name\"\n"
        tf.puts cmd
        tf.close
        @pc.process_file(tf.path, "TGT1")
        spec_install = File.join("..", "..", "install")
        @pc.to_xtce(spec_install, "PACKET_TIME")
        xml_path = File.join(spec_install, "TGT1", "cmd_tlm", "tgt1.xtce")
        assert_xtce_schema_valid(xml_path)

        doc = Nokogiri::XML(File.read(xml_path))
        doc.remove_namespaces!
        # Written names are XTCE safe and the originals are carried in an alias
        expect(doc.at_xpath("//CommandMetaData//Parameter[@name='CMD_ID']/AliasSet/Alias")['alias']).to eql "ID"
        expect(doc.at_xpath("//Argument[@name='ARG_0__VALUE']/AliasSet/Alias")['alias']).to eql "ARG[0].VALUE"

        pc = PacketConfig.new
        pc.process_file(xml_path, "TGT1")
        command = pc.commands["TGT1"]["CMDPKT"]
        expect(command.sorted_items.map(&:name)).to include("ID", "ARG[0].VALUE")
        expect(command.get_item("ID").id_value).to eql 1
        expect(command.get_item("ARG[0].VALUE").default).to eql 5

        tf.unlink
        FileUtils.rm_rf File.join(spec_install, "TGT1")
      end

      it "uses whatever item name it is given for the TimeAssociation" do
        tf = Tempfile.new('unittest')
        # Nothing about the time association is specific to the name PACKET_TIME, which
        # is what makes the --time_association_name CLI flag worth passing through
        tf.puts 'TELEMETRY TGT1 TLMPKT LITTLE_ENDIAN "Packet"'
        tf.puts '  ID_ITEM ID 0 16 INT 1 "Integer Item"'
        tf.puts '  ITEM MY_TIME 16 32 UINT "Time item"'
        tf.close
        @pc.process_file(tf.path, "TGT1")
        spec_install = File.join("..", "..", "install")
        @pc.to_xtce(spec_install, "MY_TIME")
        xml_path = File.join(spec_install, "TGT1", "cmd_tlm", "tgt1.xtce")
        assert_xtce_schema_valid(xml_path)

        doc = Nokogiri::XML(File.read(xml_path))
        doc.remove_namespaces!
        association = doc.at_xpath("//Parameter[@name='ID']/ParameterProperties/TimeAssociation")
        expect(association['parameterRef']).to eql "MY_TIME"
        associations = doc.xpath("//ParameterProperties/TimeAssociation")
        expect(associations.map { |node| node['parameterRef'] }.uniq).to eql ["MY_TIME"]
        # The time item is the source of the association, not a subject of it
        expect(doc.at_xpath("//Parameter[@name='MY_TIME']/ParameterProperties")).to be_nil
        expect(associations.length).to eql doc.xpath("//ParameterSet/Parameter").length - 1

        tf.unlink
        FileUtils.rm_rf File.join(spec_install, "TGT1")
      end

      it "validates a file against the vendored schema from any working directory" do
        tf = Tempfile.new('unittest')
        tlm = "TELEMETRY TGT1 TLMPKT BIG_ENDIAN \"Telemetry\"\n"\
              "  ID_ITEM OPCODE 0 8 UINT 1 \"Opcode\"\n"
        tf.puts tlm
        tf.close
        @pc.process_file(tf.path, "TGT1")
        spec_install = File.join("..", "..", "install")
        @pc.to_xtce(spec_install, "PACKET_TIME")
        xml_path = File.expand_path(File.join(spec_install, "TGT1", "cmd_tlm", "tgt1.xtce"))

        # The schema imports xml.xsd relative to itself, so a naive File.read of it only
        # resolves when the process happens to be sitting in the schema directory
        Dir.chdir(Dir.tmpdir) do
          expect(XtceConverter.schema_errors(xml_path)).to be_empty
          expect(XtceConverter.xtce_namespace(xml_path)).to eql XtceConverter::XTCE_1_3_NAMESPACE
        end

        tf.unlink
        FileUtils.rm_rf File.join(spec_install, "TGT1")
      end

      it "exports XTCE 1.3" do
        tf = Tempfile.new('unittest')
        tf.puts "TELEMETRY TGT1 TLMPKT BIG_ENDIAN \"Telemetry\"\n  APPEND_ITEM ITEM1 8 UINT \"Item\"\n"
        tf.close
        @pc.process_file(tf.path, "TGT1")
        spec_install = File.join("..", "..", "install")
        @pc.to_xtce(spec_install, "PACKET_TIME")
        xml_path = File.join(spec_install, "TGT1", "cmd_tlm", "tgt1.xtce")

        expect(XtceConverter::XTCE_NAMESPACE).to eql "http://www.omg.org/spec/XTCE/20250214"
        root = Nokogiri::XML(File.read(xml_path)).root
        expect(root.namespace.href).to eql XtceConverter::XTCE_1_3_NAMESPACE
        expect(root['xsi:schemaLocation']).to eql "http://www.omg.org/spec/XTCE/20250214 https://www.omg.org/spec/XTCE/20250214/SpaceSystem.xsd"
        assert_xtce_schema_valid(xml_path)

        tf.unlink
        FileUtils.rm_rf File.join(spec_install, "TGT1")
      end

      it "validates each file against the schema of the XTCE version it declares" do
        # systemType on SpaceSystem is new in XTCE 1.3, so the same document is valid
        # when it declares 1.3 and invalid when it declares 1.2. A valid 1.2 file must
        # also still pass, rather than being measured against the 1.3 schema.
        { XtceConverter::XTCE_1_2_NAMESPACE => '', XtceConverter::XTCE_1_3_NAMESPACE => ' systemType="asset"' }.each do |namespace, attribute|
          tf = Tempfile.new(['unittest', '.xtce'])
          tf.puts <<~XTCE
            <?xml version="1.0" encoding="UTF-8"?>
            <xtce:SpaceSystem xmlns:xtce="#{namespace}" name="TGT1"#{attribute}>
              <xtce:TelemetryMetaData/>
            </xtce:SpaceSystem>
          XTCE
          tf.close
          expect(XtceConverter.schema_errors(tf.path)).to be_empty
          tf.unlink
        end

        tf = Tempfile.new(['unittest', '.xtce'])
        tf.puts <<~XTCE
          <?xml version="1.0" encoding="UTF-8"?>
          <xtce:SpaceSystem xmlns:xtce="#{XtceConverter::XTCE_1_2_NAMESPACE}" name="TGT1" systemType="asset">
            <xtce:TelemetryMetaData/>
          </xtce:SpaceSystem>
        XTCE
        tf.close
        expect(XtceConverter.schema_errors(tf.path).join("\n")).to match(/systemType.*not allowed/)
        tf.unlink
      end

      it "replaces characters the XTCE NameType forbids and aliases the original" do
        # XTCE 1.3 reserves ':' (and disallows whitespace) in names, on top of '/', '.', '[' and ']'
        tf = Tempfile.new('unittest')
        tf.puts "TELEMETRY TGT1 TLM:PKT BIG_ENDIAN \"Telemetry\"\n  APPEND_ITEM ITEM:ONE 8 UINT \"Item\"\n"
        tf.close
        @pc.process_file(tf.path, "TGT1")
        spec_install = File.join("..", "..", "install")
        @pc.to_xtce(spec_install, "PACKET_TIME")
        xml_path = File.join(spec_install, "TGT1", "cmd_tlm", "tgt1.xtce")
        assert_xtce_schema_valid(xml_path)

        doc = Nokogiri::XML(File.read(xml_path))
        doc.remove_namespaces!
        expect(doc.at_xpath("//Parameter[@name='ITEM_ONE']/AliasSet/Alias")['alias']).to eql "ITEM:ONE"
        expect(doc.at_xpath("//SequenceContainer[@name='TLM_PKT']/AliasSet/Alias")['alias']).to eql "TLM:PKT"

        # The alias restores the original item name on import
        pc = PacketConfig.new
        pc.process_file(xml_path, "TGT1")
        expect(pc.telemetry["TGT1"]["TLM_PKT"].items.keys).to include("ITEM:ONE")

        tf.unlink
        FileUtils.rm_rf File.join(spec_install, "TGT1")
      end

      it "leaves out an argument default that XTCE 1.3 cannot hold as a long" do
        # XTCE 1.3 narrowed IntegerArgumentType initialValue to xs:long, so a 64 bit
        # UINT default above 2^63 - 1 would make the file invalid
        tf = Tempfile.new('unittest')
        tf.puts 'COMMAND TGT1 CMDPKT BIG_ENDIAN "Command"'
        tf.puts '  PARAMETER BIG 0 64 UINT MIN MAX MAX "64 bit default"'
        tf.puts '  PARAMETER SMALL 64 64 UINT MIN MAX 5 "Small default"'
        tf.close
        @pc.process_file(tf.path, "TGT1")
        spec_install = File.join("..", "..", "install")
        @pc.to_xtce(spec_install, "PACKET_TIME")
        xml_path = File.join(spec_install, "TGT1", "cmd_tlm", "tgt1.xtce")
        assert_xtce_schema_valid(xml_path)

        doc = Nokogiri::XML(File.read(xml_path))
        doc.remove_namespaces!
        expect(doc.at_xpath("//IntegerArgumentType[@name='CMDPKT_BIG_Type']")['initialValue']).to be_nil
        expect(doc.at_xpath("//IntegerArgumentType[@name='CMDPKT_SMALL_Type']")['initialValue']).to eql "5"

        tf.unlink
        FileUtils.rm_rf File.join(spec_install, "TGT1")
      end

      it "reports schema errors and the declared namespace of an older file" do
        tf = Tempfile.new(['unittest', '.xtce'])
        tf.puts <<~XTCE
          <?xml version="1.0" encoding="UTF-8"?>
          <xtce:SpaceSystem xmlns:xtce="http://www.omg.org/space/xtce" name="TGT1">
            <xtce:TelemetryMetaData>
              <xtce:ParameterTypeSet/>
            </xtce:TelemetryMetaData>
          </xtce:SpaceSystem>
        XTCE
        tf.close

        # An XTCE 1.0 file is not measured against the 1.2 schema, it just reports which
        # namespace it declared so a caller can skip validation
        expect(XtceConverter.xtce_namespace(tf.path)).to eql "http://www.omg.org/space/xtce"
        expect(XtceConverter.schema_errors(tf.path)).to_not be_empty
        tf.unlink
      end

      it "sizes an array type's dimension from the element count" do
        tf = Tempfile.new('unittest')
        tlm = "TELEMETRY TGT1 TLMPKT BIG_ENDIAN \"Telemetry\"\n"\
              "  ARRAY_ITEM ARRAY_ITEM 0 8 UINT 80 \"Array of 10 8 bit items\"\n"
        tf.puts tlm
        tf.close
        @pc.process_file(tf.path, "TGT1")
        spec_install = File.join("..", "..", "install")
        @pc.to_xtce(spec_install, "PACKET_TIME")
        xml_path = File.join(spec_install, "TGT1", "cmd_tlm", "tgt1.xtce")
        assert_xtce_schema_valid(xml_path)

        doc = Nokogiri::XML(File.read(xml_path))
        doc.remove_namespaces!
        # One dimension is the single Dimension element; the indices are inclusive and
        # give that dimension's length, so 10 elements ends at 9
        dimensions = doc.xpath("//ArrayParameterType[@name='ARRAY_ITEM_ArrayType']/DimensionList/Dimension")
        expect(dimensions.size).to eql 1
        expect(dimensions[0].at_xpath("StartingIndex/FixedValue").text).to eql "0"
        expect(dimensions[0].at_xpath("EndingIndex/FixedValue").text).to eql "9"

        tf.unlink
        FileUtils.rm_rf File.join(spec_install, "TGT1")
      end


      it "converts the DERIVED Tlm" do
        filename = File.join(File.dirname(__FILE__), "../../conversion2.rb")
        File.open(filename, 'w') do |file|
          file.puts "require 'openc3/conversions/conversion'"
          file.puts "class Conversion2 < OpenC3::Conversion"
          file.puts "  def initialize(parameter_name)"
          file.puts "    super()"
          file.puts "    @converted_type = :STRING"
          file.puts "    @parameter_name = parameter_name"
          file.puts "    @converted_bit_size = 0"
          file.puts "    @params = nil"
          file.puts "  end"
          file.puts "  def call(value, packet, buffer)"
          file.puts "    value * 2"
          file.puts "  end"
          file.puts "end"
        end
        saved_verbose = $VERBOSE
        $VERBOSE = nil
        load 'conversion2.rb'
        $VERBOSE = saved_verbose

        tf = Tempfile.new('unittest')
        tf.puts 'TELEMETRY TGT1 pkt1 LITTLE_ENDIAN "Packet"'
        tf.puts '  ITEM ID 0 16 INT "Integer Item"'
        tf.puts '  APPEND_ITEM item1.derived 0 DERIVED "DERIVED Item"'
        tf.puts '  READ_CONVERSION conversion2.rb ID'
        tf.puts '                                       '
        tf.puts 'TELEMETRY TGT1 pkt2 LITTLE_ENDIAN "Packet"'
        tf.puts '  ITEM ID 0 16 INT "Integer Item"'
        tf.puts '  APPEND_ITEM item1.derived 0 DERIVED "DERIVED Item"'
        tf.puts '  READ_CONVERSION conversion2.rb ID'
        tf.puts '  APPEND_ITEM item2.derived 0 DERIVED "DERIVED Item"'
        tf.puts '  READ_CONVERSION conversion2.rb ID'
        tf.close
        @pc.process_file(tf.path, "TGT1")
        spec_install = File.join("..", "..", "install")
        @pc.to_xtce(spec_install, "PACKET_TIME")
        xml_path = File.join(spec_install, "TGT1", "cmd_tlm", "tgt1.xtce")
        assert_xtce_schema_valid(xml_path)
        expect(File.exist?(xml_path)).to be true
        xtce_doc = Nokogiri::XML(File.open(xml_path))
        expected_xtce_file = algorithm_xtce()
        expected_result_xml = Nokogiri::XML(File.open(expected_xtce_file))
        string_output = xtce_doc.canonicalize(nil, nil, true)
        expected_string_output = expected_result_xml.canonicalize(nil, nil, true)
        expect(string_output).to eq(expected_string_output)
        tf.unlink
        expected_xtce_file.unlink
        File.delete(filename) if File.exist?(filename)
      end

      it "converts the PACKET_TIME special case" do
        filename = File.join(File.dirname(__FILE__), "../../conversion2.rb")
        File.open(filename, 'w') do |file|
          file.puts "require 'openc3/conversions/conversion'"
          file.puts "class Conversion2 < OpenC3::Conversion"
          file.puts "  def initialize(parameter_name)"
          file.puts "    super()"
          file.puts "    @converted_type = :STRING"
          file.puts "    @parameter_name = parameter_name"
          file.puts "    @converted_bit_size = 0"
          file.puts "    @params = nil"
          file.puts "  end"
          file.puts "  def call(value, packet, buffer)"
          file.puts "    value * 2"
          file.puts "  end"
          file.puts "end"
        end
        saved_verbose = $VERBOSE
        $VERBOSE = nil
        load 'conversion2.rb'
        $VERBOSE = saved_verbose

        tf = Tempfile.new('unittest')
        tf.puts 'TELEMETRY TGT1 pkt1 LITTLE_ENDIAN "Packet"'
        tf.puts '  ITEM ID 0 16 INT "Integer Item"'
        tf.puts '  APPEND_ITEM PACKET_TIME 0 DERIVED "DERIVED Item"'
        tf.puts '  READ_CONVERSION conversion2.rb ID'
        tf.close
        @pc.process_file(tf.path, "TGT1")
        spec_install = File.join("..", "..", "install")
        @pc.to_xtce(spec_install, "PACKET_TIME")
        xml_path = File.join(spec_install, "TGT1", "cmd_tlm", "tgt1.xtce")
        assert_xtce_schema_valid(xml_path)
        expect(File.exist?(xml_path)).to be true
        xtce_doc = Nokogiri::XML(File.open(xml_path))
        expected_xtce_file = special_packet_time_xtce()
        expected_result_xml = Nokogiri::XML(File.open(expected_xtce_file))
        string_output = xtce_doc.canonicalize(nil, nil, true)
        expected_string_output = expected_result_xml.canonicalize(nil, nil, true)
        expect(string_output).to eq(expected_string_output)
        tf.unlink
        expected_xtce_file.unlink
        File.delete(filename) if File.exist?(filename)
      end

      it "converts items with read and write conversions" do
        tf = Tempfile.new('unittest')
        tlm = "TELEMETRY TGT1 TLM_PKT BIG_ENDIAN \"Telemetry\"\n"\
              "  ITEM ITEM1 0 16 UINT \"Item with conversion\"\n"\
              "    GENERIC_READ_CONVERSION_START\n"\
              "      value * 2\n"\
              "    GENERIC_READ_CONVERSION_END\n"\
              "  ITEM ITEM2 16 16 UINT \"Item with poly conversion\"\n"\
              "    POLY_READ_CONVERSION 1.0 2.0\n"
        tf.puts tlm
        cmd = "COMMAND TGT1 CMD_PKT LITTLE_ENDIAN \"Command\"\n"\
              "  PARAMETER CMD_ITEM1 0 16 UINT 0 65535 0 \"Command item\"\n"\
              "    GENERIC_WRITE_CONVERSION_START\n"\
              "      value / 2\n"\
              "    GENERIC_WRITE_CONVERSION_END\n"
        tf.puts cmd
        tf.close
        @pc.process_file(tf.path, "TGT1")
        spec_install = File.join("..", "..", "install")
        @pc.to_xtce(spec_install, "PACKET_TIME")
        xml_path = File.join(spec_install, "TGT1", "cmd_tlm", "tgt1.xtce")
        assert_xtce_schema_valid(xml_path)
        expect(File.exist?(xml_path)).to be true
        xtce_doc = Nokogiri::XML(File.open(xml_path))
        # Verify conversions are present
        expect(xtce_doc.to_s).to include("DefaultCalibrator")
        tf.unlink
        FileUtils.rm_rf File.join(spec_install, "TGT1")
      end

      it "converts items with limits groups" do
        tf = Tempfile.new('unittest')
        tlm = "TELEMETRY TGT1 TLM_PKT BIG_ENDIAN \"Telemetry\"\n"\
              "  ITEM ITEM1 0 16 UINT \"Item with limits\"\n"\
              "    LIMITS DEFAULT 1 ENABLED -10.0 -5.0 5.0 10.0\n"\
              "  ITEM ITEM2 16 16 INT \"Item with limits\"\n"\
              "    LIMITS DEFAULT 1 ENABLED -100 -50 50 100\n"
        tf.puts tlm
        tf.close
        @pc.process_file(tf.path, "TGT1")
        spec_install = File.join("..", "..", "install")
        @pc.to_xtce(spec_install, "PACKET_TIME")
        xml_path = File.join(spec_install, "TGT1", "cmd_tlm", "tgt1.xtce")
        assert_xtce_schema_valid(xml_path)
        expect(File.exist?(xml_path)).to be true
        xtce_doc = Nokogiri::XML(File.open(xml_path))
        # Verify DEFAULT limits are present
        expect(xtce_doc.to_s).to include("DefaultAlarm")
        expect(xtce_doc.to_s).to include("StaticAlarmRanges")
        tf.unlink
        FileUtils.rm_rf File.join(spec_install, "TGT1")
      end

      it "converts items with different endianness" do
        tf = Tempfile.new('unittest')
        cmd = "COMMAND TGT1 CMD_PKT BIG_ENDIAN \"Command\"\n"\
              "  PARAMETER PARAM1 0 32 UINT 0 100 0 \"Big endian parameter\"\n"\
              "  PARAMETER PARAM2 32 32 UINT 0 100 0 \"Little endian parameter\" LITTLE_ENDIAN\n"
        tf.puts cmd
        tf.close
        @pc.process_file(tf.path, "TGT1")
        spec_install = File.join("..", "..", "install")
        @pc.to_xtce(spec_install, "PACKET_TIME")
        xml_path = File.join(spec_install, "TGT1", "cmd_tlm", "tgt1.xtce")
        assert_xtce_schema_valid(xml_path)
        expect(File.exist?(xml_path)).to be true
        xtce_doc = Nokogiri::XML(File.open(xml_path))
        # Verify little endian byte order is present
        expect(xtce_doc.to_s).to include("byteOrder=\"leastSignificantByteFirst\"")
        tf.unlink
        FileUtils.rm_rf File.join(spec_install, "TGT1")
      end

      it "converts boolean parameters" do
        tf = Tempfile.new('unittest')
        cmd = "COMMAND TGT1 CMD_PKT LITTLE_ENDIAN \"Command\"\n"\
              "  PARAMETER CMD_BOOL 0 8 UINT 0 1 0 \"Boolean parameter\"\n"\
              "    STATE FALSE 0\n"\
              "    STATE TRUE 1\n"
        tf.puts cmd
        tf.close
        @pc.process_file(tf.path, "TGT1")
        spec_install = File.join("..", "..", "install")
        @pc.to_xtce(spec_install, "PACKET_TIME")
        xml_path = File.join(spec_install, "TGT1", "cmd_tlm", "tgt1.xtce")
        assert_xtce_schema_valid(xml_path)
        expect(File.exist?(xml_path)).to be true
        xtce_doc = Nokogiri::XML(File.open(xml_path))
        expect(xtce_doc.to_s).to include("EnumeratedArgumentType")
        tf.unlink
        FileUtils.rm_rf File.join(spec_install, "TGT1")
      end

      it "handles items with min/max values" do
        tf = Tempfile.new('unittest')
        tlm = "TELEMETRY TGT1 TLM_PKT BIG_ENDIAN \"Telemetry\"\n"\
              "  ITEM ITEM1 0 16 INT \"Item with min/max\"\n"\
              "  ITEM ITEM2 16 32 FLOAT \"Float with range\"\n"
        tf.puts tlm
        tf.close
        @pc.process_file(tf.path, "TGT1")
        spec_install = File.join("..", "..", "install")
        @pc.to_xtce(spec_install, "PACKET_TIME")
        xml_path = File.join(spec_install, "TGT1", "cmd_tlm", "tgt1.xtce")
        assert_xtce_schema_valid(xml_path)
        expect(File.exist?(xml_path)).to be true
        tf.unlink
        FileUtils.rm_rf File.join(spec_install, "TGT1")
      end

      it "handles string with different encodings" do
        tf = Tempfile.new('unittest')
        tlm = "TELEMETRY TGT1 TLM_PKT BIG_ENDIAN \"Telemetry\"\n"\
              "  ITEM STR1 0 64 STRING \"String item\"\n"\
              "  ITEM STR2 64 64 STRING \"Another string\"\n"
        tf.puts tlm
        tf.close
        @pc.process_file(tf.path, "TGT1")
        spec_install = File.join("..", "..", "install")
        @pc.to_xtce(spec_install, "PACKET_TIME")
        xml_path = File.join(spec_install, "TGT1", "cmd_tlm", "tgt1.xtce")
        assert_xtce_schema_valid(xml_path)
        expect(File.exist?(xml_path)).to be true
        xtce_doc = Nokogiri::XML(File.open(xml_path))
        expect(xtce_doc.to_s).to include("StringDataEncoding")
        tf.unlink
        FileUtils.rm_rf File.join(spec_install, "TGT1")
      end

      it "handles packed vs unpacked items" do
        tf = Tempfile.new('unittest')
        tlm = "TELEMETRY TGT1 TLM_PKT BIG_ENDIAN \"Telemetry\"\n"\
              "  ITEM ITEM1 0 8 UINT \"Packed item\"\n"\
              "  ITEM ITEM2 100 8 UINT \"Unpacked item\"\n"
        tf.puts tlm
        tf.close
        @pc.process_file(tf.path, "TGT1")
        spec_install = File.join("..", "..", "install")
        @pc.to_xtce(spec_install, "PACKET_TIME")
        xml_path = File.join(spec_install, "TGT1", "cmd_tlm", "tgt1.xtce")
        assert_xtce_schema_valid(xml_path)
        expect(File.exist?(xml_path)).to be true
        xtce_doc = Nokogiri::XML(File.open(xml_path))
        # Unpacked items should have LocationInContainerInBits
        expect(xtce_doc.to_s).to include("LocationInContainerInBits")
        tf.unlink
        FileUtils.rm_rf File.join(spec_install, "TGT1")
      end

      it "handles multiple id parameters" do
        tf = Tempfile.new('unittest')
        cmd = "COMMAND TGT1 CMD_PKT LITTLE_ENDIAN \"Command\"\n"\
              "  ID_PARAMETER CMD_ID1 0 8 UINT 1 1 1 \"First ID\"\n"\
              "  ID_PARAMETER CMD_ID2 8 8 UINT 2 2 2 \"Second ID\"\n"\
              "  PARAMETER CMD_PARAM 16 16 UINT 0 65535 0 \"Parameter\"\n"
        tf.puts cmd
        tf.close
        @pc.process_file(tf.path, "TGT1")
        spec_install = File.join("..", "..", "install")
        @pc.to_xtce(spec_install, "PACKET_TIME")
        xml_path = File.join(spec_install, "TGT1", "cmd_tlm", "tgt1.xtce")
        assert_xtce_schema_valid(xml_path)
        expect(File.exist?(xml_path)).to be true
        xtce_doc = Nokogiri::XML(File.open(xml_path))
        # Should have both ID parameters
        expect(xtce_doc.to_s).to include("CMD_ID1")
        expect(xtce_doc.to_s).to include("CMD_ID2")
        tf.unlink
        FileUtils.rm_rf File.join(spec_install, "TGT1")
      end

      it "handles array items in telemetry" do
        tf = Tempfile.new('unittest')
        tlm = "TELEMETRY TGT1 TLM_PKT BIG_ENDIAN \"Telemetry\"\n"\
              "  ARRAY_ITEM ARRAY1 0 8 UINT 80 \"Array of 10 bytes\"\n"\
              "  ITEM ITEM1 80 16 UINT \"Regular item\"\n"
        tf.puts tlm
        tf.close
        @pc.process_file(tf.path, "TGT1")
        spec_install = File.join("..", "..", "install")
        @pc.to_xtce(spec_install, "PACKET_TIME")
        xml_path = File.join(spec_install, "TGT1", "cmd_tlm", "tgt1.xtce")
        assert_xtce_schema_valid(xml_path)
        expect(File.exist?(xml_path)).to be true
        xtce_doc = Nokogiri::XML(File.open(xml_path))
        expect(xtce_doc.to_s).to include("ArrayParameterType")
        expect(xtce_doc.to_s).to include("ArrayParameterRefEntry")
        tf.unlink
        FileUtils.rm_rf File.join(spec_install, "TGT1")
      end

      it "maps only the NumberFormat bounds a printf precision can hold" do
        # A minimum alone allows more digits than a printf precision would show
        expect(XtceConverter.number_format_to_format_string({ 'minimumFractionDigits' => '2' }, true)).to be_nil
        expect(XtceConverter.number_format_to_format_string({ 'minimumFractionDigits' => '2', 'maximumFractionDigits' => '2' }, true)).to eql '%.2f'
        # No decimal point is printed with no fraction digits
        attrs = XtceConverter.format_string_to_number_format('%06.0f', true)
        expect(attrs).to eql({ 'minimumFractionDigits' => '0', 'maximumFractionDigits' => '0', 'minimumIntegerDigits' => '6' })
        expect(XtceConverter.number_format_to_format_string(attrs, true)).to eql '%06.0f'
        # A scientific width counts the exponent
        expect(XtceConverter.format_string_to_number_format('%012.3e', true)).to be_nil
        # A range of fraction digits, or none at all, has no printf precision
        expect(XtceConverter.number_format_to_format_string({ 'minimumFractionDigits' => '1', 'maximumFractionDigits' => '3' }, true)).to be_nil
        expect(XtceConverter.number_format_to_format_string({ 'maximumFractionDigits' => '3' }, true)).to be_nil
        expect(XtceConverter.number_format_to_format_string({}, true)).to be_nil
        expect(XtceConverter.number_format_to_format_string({ 'maximumFractionDigits' => '0' }, true)).to eql '%.0f'
        # A printf conversion with no precision shows six fraction digits
        expect(XtceConverter.format_string_to_number_format('%f', true)).to eql({ 'minimumFractionDigits' => '6', 'maximumFractionDigits' => '6' })
        expect(XtceConverter.format_string_to_number_format('%e', true)).to eql({ 'notation' => 'scientific', 'minimumFractionDigits' => '6', 'maximumFractionDigits' => '6' })
        expect(XtceConverter.format_string_to_number_format('%010f', true)).to eql({ 'minimumFractionDigits' => '6', 'maximumFractionDigits' => '6', 'minimumIntegerDigits' => '3' })
      end

      it "reports a malformed file the schema would accept once recovered" do
        tf = Tempfile.new(['unittest', '.xtce'])
        tf.puts %(<?xml version="1.0" encoding="UTF-8"?>)
        tf.puts %(<xtce:SpaceSystem xmlns:xtce="#{XtceConverter::XTCE_NAMESPACE}" name="TGT1">)
        tf.puts %(  <xtce:TelemetryMetaData/>)
        # Truncated: the root is never closed
        tf.close
        expect(XtceConverter.schema_errors(tf.path)).not_to be_empty
        tf.unlink
      end

      it "combines only the files it is given" do
        Dir.mktmpdir do |dir|
          XtceConverter.written_files.clear
          { 'TGT1' => 'A', 'TGT2' => 'B' }.each do |target_name, item_name|
            tf = Tempfile.new('unittest')
            tf.puts %(TELEMETRY #{target_name} PKT BIG_ENDIAN "packet"\n  APPEND_ITEM #{item_name} 8 UINT "item"\n)
            tf.close
            @pc.process_file(tf.path, target_name)
            tf.unlink
          end
          # A file an earlier export left in the directory, which is not XTCE 1.3
          FileUtils.mkdir_p(File.join(dir, 'OLD', 'cmd_tlm'))
          File.write(File.join(dir, 'OLD', 'cmd_tlm', 'old.xtce'), %(<xtce:SpaceSystem xmlns:xtce="#{XtceConverter::XTCE_1_2_NAMESPACE}" name="OLD"/>))
          @pc.to_xtce(dir, nil)
          expect(XtceConverter.written_files.map { |file| File.basename(file) }).to contain_exactly('tgt1.xtce', 'tgt2.xtce')
          combined = XtceConverter.combine_output_xtce(dir, nil, XtceConverter.written_files)
          expect(File.basename(combined)).not_to include('old')
          assert_xtce_schema_valid(combined)
          expect(File.read(combined)).not_to include('name="OLD"')
        end
      end

      describe "round trip through XTCE" do
        let(:spec_install) { File.join("..", "..", "install") }
        let(:xml_path) { File.join(spec_install, "TGT1", "cmd_tlm", "tgt1.xtce") }

        after(:each) do
          FileUtils.rm_rf File.join(spec_install, "TGT1")
        end

        # Every COSMOS feature here either maps to XTCE or is carried in COSMOS AncillaryData
        def round_trip_config
          <<~COSMOS
            TELEMETRY TGT1 PKT BIG_ENDIAN "pkt"
              APPEND_ID_ITEM ID 8 UINT 1 "id"
              APPEND_ITEM LEN 8 UINT "length"
              APPEND_ITEM VAR 0 BLOCK "variable block"
                VARIABLE_BIT_SIZE LEN
              APPEND_ITEM SLEN 16 UINT "string length"
              APPEND_ITEM VSTR 0 STRING "variable string"
                VARIABLE_BIT_SIZE SLEN 8 16
              APPEND_ITEM COUNT 8 UINT "array count"
              APPEND_ARRAY_ITEM ARR 16 UINT 0 "variable array"
                VARIABLE_BIT_SIZE COUNT 16
              APPEND_ITEM TEMP 16 UINT "temp"
                SEG_POLY_READ_CONVERSION 0 0 1
                SEG_POLY_READ_CONVERSION 100 50 2
                FORMAT_STRING "%0.2f"
                UNITS Celsius C
                LIMITS DEFAULT 3 ENABLED 10 20 80 90 40 60
                LIMITS COLD 3 ENABLED 0 5 50 60
              APPEND_ITEM VOLTS 16 INT "volts"
                POLY_READ_CONVERSION 1.5 0.25
                FORMAT_STRING "%.3f"
                LIMITS DEFAULT 1 DISABLED -10 -5 5 10
              APPEND_ITEM HEX 16 UINT "hex"
                FORMAT_STRING "0x%04x"
              APPEND_ITEM MODE 8 UINT "mode"
                STATE SAFE 0 GREEN
                STATE WARN 1 YELLOW
                STATE BAD 2 RED
              APPEND_ITEM SECS 32 UINT "time"
                READ_CONVERSION unix_time_conversion.rb SECS
              APPEND_ITEM FSECS 64 FLOAT "float time"
                READ_CONVERSION unix_time_conversion.rb FSECS
              APPEND_ITEM AFTER 8 UINT "after variables"
            COMMAND TGT1 CMD BIG_ENDIAN "cmd"
              APPEND_ID_PARAMETER OP 8 UINT 1 1 1 "op"
              APPEND_PARAMETER FIRE 8 UINT 0 2 0 "fire"
                STATE NO 0
                STATE YES 1 HAZARDOUS "Really fire?"
                STATE QUIET 2 DISABLE_MESSAGES
              APPEND_PARAMETER GAIN 16 UINT 0 1000 0 "gain"
                SEG_POLY_WRITE_CONVERSION 0 0 1
                SEG_POLY_WRITE_CONVERSION 10 5 2
              APPEND_PARAMETER NLEN 8 UINT 0 255 0 "name length"
              APPEND_PARAMETER NAME 0 STRING "" "name"
                VARIABLE_BIT_SIZE NLEN
              HAZARDOUS "Dangerous command"
            COMMAND TGT1 RCMD BIG_ENDIAN "restricted cmd"
              APPEND_ID_PARAMETER OP 8 UINT 2 2 2 "op"
              RESTRICTED
          COSMOS
        end

        def export_and_import(config)
          tf = Tempfile.new('unittest')
          tf.puts config
          tf.close
          @pc.process_file(tf.path, "TGT1")
          tf.unlink
          @pc.to_xtce(spec_install, "PACKET_TIME")
          assert_xtce_schema_valid(xml_path)
          imported = PacketConfig.new
          imported.process_file(xml_path, "TGT1")
          imported
        end

        it "reads back the same items, limits and command flags" do
          imported = export_and_import(round_trip_config)
          expect(imported.limits_sets).to eql @pc.limits_sets
          { 'TELEMETRY' => :telemetry, 'COMMAND' => :commands }.each do |keyword, kind|
            @pc.send(kind)['TGT1'].each do |packet_name, packet|
              other = imported.send(kind)['TGT1'][packet_name]
              expect(other.hazardous).to eql packet.hazardous
              expect(other.hazardous_description).to eql packet.hazardous_description
              expect(other.restricted).to eql packet.restricted
              packet.sorted_items.each do |item|
                next if Packet::RESERVED_ITEM_NAMES.include?(item.name)

                # A shared ID parameter's range covers every command's ID value
                if item.name == 'OP'
                  expect(other.get_item('OP').range).to eql 1..2
                  next
                end

                before = item.to_config(kind == :telemetry ? :TELEMETRY : :COMMAND, packet.default_endianness)
                after = other.get_item(item.name).to_config(kind == :telemetry ? :TELEMETRY : :COMMAND, packet.default_endianness)
                # XTCE gives enumerated arguments no range, so they come back with their encoding's full range
                before = before.sub('UINT 0 2 0', 'UINT 0 255 0') if item.name == 'FIRE'
                # Segmented polynomial coefficients come back as floats
                before = before.gsub(/SEG_POLY_READ_CONVERSION .*/) { |line| line.split.map { |v| v =~ /\A-?\d+\z/ ? "#{v}.0" : v }.join(' ') }
                expect(after).to eql(before), "#{keyword} #{packet_name} #{item.name}"
              end
            end
          end
          op = imported.commands['TGT1']['CMD'].get_item('OP')
          expect(op.id_value).to eql 1
          expect(imported.commands['TGT1']['RCMD'].get_item('OP').id_value).to eql 2
        end

        it "decodes a packet the same way" do
          # A string length that counts only the string itself, so the bytes are easy to build
          imported = export_and_import(round_trip_config.sub('VARIABLE_BIT_SIZE SLEN 8 16', 'VARIABLE_BIT_SIZE SLEN 8'))
          buffer = [1, 3].pack('CC') + "\x01\x02\x03" + [5].pack('n') + "HELLO" + [4].pack('C') + [10, 20, 30, 40].pack('n*') +
                   [150].pack('n') + [-7].pack('s>') + [0xBEEF].pack('n') + [2, 1_700_000_000].pack('CN') + [1_700_000_000.5].pack('G') + "\x5A"
          packet = @pc.telemetry['TGT1']['PKT']
          other = imported.telemetry['TGT1']['PKT']
          packet.buffer = buffer
          other.buffer = buffer
          packet.sorted_items.each do |item|
            next if Packet::RESERVED_ITEM_NAMES.include?(item.name)

            expect(other.read(item.name, :FORMATTED)).to eql(packet.read(item.name, :FORMATTED)), item.name
          end
          expect(other.read('TEMP')).to eql 350.0
          expect(other.read('AFTER')).to eql 0x5A
          packet.check_limits
          other.check_limits
          expect(other.get_item('MODE').limits.state).to eql :RED
        end

        it "keeps undefined (NONE) limits in place" do
          config = %(TELEMETRY TGT1 LPKT BIG_ENDIAN "limits"\n) +
                   %(  APPEND_ITEM PRESSURE 16 UINT "pressure"\n) +
                   %(    LIMITS DEFAULT 1 ENABLED NONE 20 80 NONE 40 60\n) +
                   %(    LIMITS HOT 1 ENABLED 10 20 NONE NONE\n)
          imported = export_and_import(config)
          expect(File.read(xml_path)).to include('LIMITS HOT 1 ENABLED 10.0 20.0 NONE NONE')
          expect(imported.telemetry['TGT1']['LPKT'].get_item('PRESSURE').limits.values).to eql @pc.telemetry['TGT1']['LPKT'].get_item('PRESSURE').limits.values
        end

        it "keeps distinct items whose XTCE names would be the same apart" do
          config = %(TELEMETRY TGT1 PKT1 BIG_ENDIAN "one"\n  APPEND_ITEM A.B 8 UINT "dotted"\n) +
                   %(TELEMETRY TGT1 PKT2 BIG_ENDIAN "two"\n  APPEND_ITEM A_B 16 UINT "underscored"\n)
          imported = export_and_import(config)
          xml = File.read(xml_path)
          # The name XTCE already allows keeps it, and the changed name gets a number
          expect(xml).to include('<xtce:Parameter name="A_B" parameterTypeRef="A_B_Type"/>')
          expect(xml).to include('<xtce:Parameter name="A_B_2" parameterTypeRef="A_B_2_Type">')
          expect(imported.telemetry['TGT1']['PKT1'].get_item('A.B').bit_size).to eql 8
          expect(imported.telemetry['TGT1']['PKT2'].get_item('A_B').bit_size).to eql 16
        end

        it "shares a Parameter only between items written the same way" do
          config = %(TELEMETRY TGT1 PKT1 BIG_ENDIAN "one"\n) +
                   %(  APPEND_ITEM LEN_A 8 UINT "length"\n) +
                   %(  APPEND_ITEM DATA 0 BLOCK "data"\n) +
                   %(    VARIABLE_BIT_SIZE LEN_A\n) +
                   %(  APPEND_ITEM SAME 8 UINT "same"\n) +
                   %(TELEMETRY TGT1 PKT2 BIG_ENDIAN "two"\n) +
                   %(  APPEND_ITEM LEN_B 8 UINT "length"\n) +
                   %(  APPEND_ITEM DATA 0 BLOCK "data"\n) +
                   %(    VARIABLE_BIT_SIZE LEN_B\n) +
                   %(  APPEND_ITEM SAME 8 UINT "same"\n)
          imported = export_and_import(config)
          xml = File.read(xml_path)
          expect(xml).to include('<xtce:Parameter name="DATA_2" parameterTypeRef="DATA_2_Type">')
          expect(xml.scan('<xtce:Parameter name="SAME"').length).to eql 1
          expect(xml).not_to include('SAME_2')
          expect(imported.telemetry['TGT1']['PKT1'].get_item('DATA').variable_bit_size['length_item_name']).to eql 'LEN_A'
          expect(imported.telemetry['TGT1']['PKT2'].get_item('DATA').variable_bit_size['length_item_name']).to eql 'LEN_B'
        end

        it "references a command ID parameter by the name it is declared with" do
          config = %(TELEMETRY TGT1 TLM BIG_ENDIAN "tlm"\n  APPEND_ITEM A_B 8 UINT "telemetry"\n) +
                   %(COMMAND TGT1 CMD BIG_ENDIAN "cmd"\n  APPEND_ID_PARAMETER A:B 16 UINT 0 1000 7 "id"\n)
          imported = export_and_import(config)
          xml = File.read(xml_path)
          expect(xml).to include('<xtce:Parameter name="CMD_A_B" parameterTypeRef="CMD_A_B_Type">')
          expect(xml).to include('<xtce:Comparison parameterRef="CMD_A_B" value="7"/>')
          expect(xml).to include('<xtce:ParameterRefEntry parameterRef="CMD_A_B"/>')
          item = imported.commands['TGT1']['CMD'].get_item('A:B')
          expect(item.bit_size).to eql 16
          expect(item.id_value).to eql 7
        end

        it "treats an item as an ID only in its own command" do
          config = %(COMMAND TGT1 C1 BIG_ENDIAN "one"\n  APPEND_ID_PARAMETER A:B 8 UINT 1 1 1 "id"\n) +
                   %(COMMAND TGT1 C2 BIG_ENDIAN "two"\n  APPEND_PARAMETER A_B 16 UINT 0 1000 5 "argument"\n)
          imported = export_and_import(config)
          expect(File.read(xml_path)).to include('<xtce:IntegerArgumentType name="C2_A_B_Type"')
          item = imported.commands['TGT1']['C2'].get_item('A_B')
          expect(item.bit_size).to eql 16
          expect(item.default).to eql 5
        end

        it "gives every command argument its own type name" do
          config = %(COMMAND TGT1 A BIG_ENDIAN "a"\n  APPEND_PARAMETER B_C 8 UINT 0 10 1 "small"\n) +
                   %(COMMAND TGT1 A_B BIG_ENDIAN "a_b"\n  APPEND_PARAMETER C 16 UINT 0 1000 2 "big"\n)
          imported = export_and_import(config)
          xml = File.read(xml_path)
          expect(xml.scan('<xtce:IntegerArgumentType name="A_B_C_Type"').length).to eql 1
          expect(xml.scan('<xtce:IntegerArgumentType name="A_B_C_2_Type"').length).to eql 1
          expect(imported.commands['TGT1']['A'].get_item('B_C').bit_size).to eql 8
          expect(imported.commands['TGT1']['A_B'].get_item('C').bit_size).to eql 16
        end

        it "keeps distinct argument names in a command apart" do
          config = %(COMMAND TGT1 CMD BIG_ENDIAN "cmd"\n) +
                   %(  APPEND_PARAMETER A:B 8 UINT 0 10 1 "colon"\n) +
                   %(  APPEND_PARAMETER A_B 16 UINT 0 1000 2 "underscore"\n)
          imported = export_and_import(config)
          command = imported.commands['TGT1']['CMD']
          expect(command.get_item('A:B').bit_size).to eql 8
          expect(command.get_item('A_B').bit_size).to eql 16
        end

        it "sizes an argument from a command ID item with a parameter reference" do
          config = %(COMMAND TGT1 CMD BIG_ENDIAN "cmd"\n) +
                   %(  APPEND_ID_PARAMETER LEN 8 UINT 0 255 3 "length and id"\n) +
                   %(  APPEND_PARAMETER DATA 0 BLOCK "" "data"\n) +
                   %(    VARIABLE_BIT_SIZE LEN\n)
          imported = export_and_import(config)
          xml = File.read(xml_path)
          expect(xml).to include('<xtce:ParameterInstanceRef parameterRef="LEN"/>')
          expect(xml).not_to include('ArgumentInstanceRef')
          expect(imported.commands['TGT1']['CMD'].get_item('DATA').variable_bit_size['length_item_name']).to eql 'LEN'
        end

        it "never gives a variable string a maximum size below a valid one" do
          config = %(TELEMETRY TGT1 PKT BIG_ENDIAN "strings"\n) +
                   %(  APPEND_ITEM WIDE 64 UINT "64 bit byte count"\n) +
                   %(  APPEND_ITEM WSTR 0 STRING "string"\n) +
                   %(    VARIABLE_BIT_SIZE WIDE\n) +
                   %(  APPEND_ITEM CONV 8 UINT "converted byte count"\n) +
                   %(    POLY_READ_CONVERSION 0 2\n) +
                   %(  APPEND_ITEM CSTR 0 STRING "string"\n) +
                   %(    VARIABLE_BIT_SIZE CONV\n)
          export_and_import(config)
          xml = File.read(xml_path)
          expect(xml.scan('<xtce:Variable maxSizeInBits="9223372036854775807">').length).to eql 2
          expect(xml).not_to include('maxSizeInBits="2048"')
        end

        it "keeps the segmented conversion of an enumerated item" do
          config = %(TELEMETRY TGT1 PKT BIG_ENDIAN "pkt"\n) +
                   %(  APPEND_ITEM MODE 8 UINT "mode"\n) +
                   %(    STATE SAFE 0\n) +
                   %(    STATE ARMED 1\n) +
                   %(    SEG_POLY_READ_CONVERSION 0 0 1\n) +
                   %(    SEG_POLY_READ_CONVERSION 10 5 2\n)
          imported = export_and_import(config)
          expect(File.read(xml_path)).not_to include('ContextCalibratorList')
          conversion = imported.telemetry['TGT1']['PKT'].get_item('MODE').read_conversion
          expect(conversion).to be_a SegmentedPolynomialConversion
          expect(conversion.segments.map(&:lower_bound)).to contain_exactly(0.0, 10.0)
        end

        it "writes a command ID item's segmented conversion as AncillaryData" do
          config = %(COMMAND TGT1 CMD BIG_ENDIAN "cmd"\n) +
                   %(  APPEND_ID_PARAMETER OP 8 UINT 0 255 1 "op"\n) +
                   %(    SEG_POLY_READ_CONVERSION 0 0 1\n) +
                   %(    SEG_POLY_READ_CONVERSION 10 5 2\n)
          imported = export_and_import(config)
          expect(File.read(xml_path)).not_to include('ContextCalibratorList')
          item = imported.commands['TGT1']['CMD'].get_item('OP')
          expect(item.read_conversion).to be_a SegmentedPolynomialConversion
          expect(item.id_value).to eql 1
        end

        it "keeps the DEFAULT limits of a type with no alarm" do
          config = %(TELEMETRY TGT1 PKT BIG_ENDIAN "pkt"\n) +
                   %(  APPEND_ITEM SECS 32 UINT "time"\n) +
                   %(    READ_CONVERSION unix_time_conversion.rb SECS\n) +
                   %(    LIMITS DEFAULT 1 ENABLED 0 10 90 100\n)
          imported = export_and_import(config)
          expect(File.read(xml_path)).to include('<xtce:AbsoluteTimeParameterType')
          expect(imported.telemetry['TGT1']['PKT'].get_item('SECS').limits.values).to eql @pc.telemetry['TGT1']['PKT'].get_item('SECS').limits.values
        end

        it "keeps an AncillaryData value with both quote characters one parameter" do
          # An unquoted parameter is the only way a definition file holds both quotes
          config = %(TELEMETRY TGT1 PKT BIG_ENDIAN "pkt"\n  APPEND_ITEM TEXT 64 STRING "text"\n    FORMAT_STRING %s'ok'"q"\n)
          tf = Tempfile.new('unittest')
          tf.puts config
          tf.close
          @pc.process_file(tf.path, "TGT1")
          tf.unlink
          @pc.to_xtce(spec_install, "PACKET_TIME")
          assert_xtce_schema_valid(xml_path)
          doc = Nokogiri::XML(File.read(xml_path))
          doc.remove_namespaces!
          line = doc.at_xpath("//AncillaryData[@name='COSMOS']").text
          expect(line).to eql %(FORMAT_STRING "%s'ok'\\"q\\"")
          expect(line.scan(ConfigParser::PARSING_REGEX).length).to eql 2
          imported = PacketConfig.new
          imported.process_file(xml_path, "TGT1")
          expect(imported.telemetry['TGT1']['PKT'].get_item('TEXT').format_string).to eql %(%s'ok'"q")
        end

        it "writes no ArgumentTypeSet for commands with only ID parameters" do
          imported = export_and_import(%(COMMAND TGT1 PING BIG_ENDIAN "ping"\n  APPEND_ID_PARAMETER OP 8 UINT 3 3 3 "op"\n))
          expect(File.read(xml_path)).not_to include('ArgumentTypeSet')
          expect(imported.commands['TGT1']['PING'].get_item('OP').id_value).to eql 3
        end

        it "leaves out items with no binary encoding" do
          config = %(COMMAND TGT1 JCMD BIG_ENDIAN "json"\n) +
                   %(  APPEND_ID_PARAMETER OP 8 UINT 3 3 3 "op"\n) +
                   %(  APPEND_PARAMETER FLAG 8 BOOL true "flag"\n) +
                   %(  APPEND_PARAMETER DATA 0 OBJECT {} "data"\n) +
                   %(  APPEND_PARAMETER COUNT 8 UINT 0 10 0 "count"\n)
          imported = export_and_import(config)
          xml = File.read(xml_path)
          expect(xml).to include('<!-- COSMOS BOOL item FLAG has no binary encoding and is not exported -->')
          expect(xml).to include('<!-- COSMOS OBJECT item DATA has no binary encoding and is not exported -->')
          packet = imported.commands['TGT1']['JCMD']
          expect(packet.items.keys).to include('OP', 'COUNT')
          expect(packet.items.keys).not_to include('FLAG', 'DATA')
        end

        it "gives command ID items with the same name but different encodings their own Parameters" do
          config = %(COMMAND TGT1 CMD_A BIG_ENDIAN "a"\n) +
                   %(  APPEND_ID_PARAMETER OPCODE 8 UINT 1 1 1 "op"\n) +
                   %(  APPEND_PARAMETER VAL 8 UINT 0 10 0 "val"\n) +
                   %(COMMAND TGT1 CMD_B BIG_ENDIAN "b"\n) +
                   %(  APPEND_ID_PARAMETER OPCODE 16 UINT 2 2 2 "op"\n) +
                   %(  APPEND_PARAMETER VAL 8 UINT 0 10 0 "val"\n) +
                   %(COMMAND TGT1 CMD_C BIG_ENDIAN "c"\n) +
                   %(  APPEND_ID_PARAMETER OPCODE 8 UINT 3 3 3 "op"\n)
          imported = export_and_import(config)
          commands = imported.commands['TGT1']
          expect(commands['CMD_A'].get_item('OPCODE').bit_size).to eql 8
          expect(commands['CMD_B'].get_item('OPCODE').bit_size).to eql 16
          expect(commands['CMD_B'].get_item('VAL').bit_offset).to eql 16
          expect(commands['CMD_C'].get_item('OPCODE').bit_size).to eql 8
          # CMD_A and CMD_C still share one Parameter, whose range holds both ID values
          xml = File.read(xml_path)
          expect(xml.scan(/<xtce:Parameter name="(OPCODE[_0-9]*)"/).flatten).to contain_exactly('OPCODE', 'OPCODE_2')
          expect(commands['CMD_B'].get_item('OPCODE').id_value).to eql 2
          expect(commands['CMD_C'].get_item('OPCODE').id_value).to eql 3
        end

        it "imports a calibrated integer argument with a fractional range and default" do
          config = %(COMMAND TGT1 CMD BIG_ENDIAN "cmd"\n) +
                   %(  APPEND_PARAMETER V 16 UINT 0.5 10.5 2.5 "volts"\n) +
                   %(    POLY_WRITE_CONVERSION 10.0 0.5\n)
          imported = export_and_import(config)
          item = imported.commands['TGT1']['CMD'].get_item('V')
          expect(item.range).to eql(0.5..10.5)
          expect(item.default).to eql 2.5
        end

        it "writes XTCE for the COSMOS features XTCE can express" do
          export_and_import(round_trip_config)
          xml = File.read(xml_path)
          expect(xml).to include('<xtce:DefaultSignificance consequenceLevel="critical" reasonForWarning="Dangerous command"/>')
          expect(xml).to include('<xtce:DefaultSignificance consequenceLevel="vital"/>')
          expect(xml).to include('<xtce:EnumerationAlarm alarmLevel="critical" enumerationLabel="BAD"/>')
          expect(xml).to include('<xtce:DefaultAlarm disabled="true">')
          expect(xml).to include('<xtce:ContextCalibratorList>')
          expect(xml).to include('<xtce:Epoch>UNIX</xtce:Epoch>')
          expect(xml).to include('<xtce:NumberFormat numberBase="Hexadecimal" minimumIntegerDigits="4" positivePrefix="0x" negativePrefix="0x-"/>')
          expect(xml).to include('<xtce:LinearAdjustment slope="8" intercept="16"/>')
          # What XTCE can't say goes in COSMOS AncillaryData
          expect(xml).to include('<xtce:AncillaryData name="COSMOS">LIMITS COLD 3 ENABLED 0.0 5.0 50.0 60.0</xtce:AncillaryData>')
          expect(xml).to include('<xtce:AncillaryData name="COSMOS">STATE YES 1 HAZARDOUS "Really fire?"</xtce:AncillaryData>')
        end

        it "gives packets whose XTCE names would be the same different names" do
          config = %(TELEMETRY TGT1 TLM:PKT BIG_ENDIAN "colon"\n  APPEND_ID_ITEM ID 8 UINT 1 "id"\n) +
                   %(TELEMETRY TGT1 TLM_PKT BIG_ENDIAN "underscore"\n  APPEND_ID_ITEM ID 8 UINT 2 "id"\n) +
                   %(COMMAND TGT1 CMD:ONE BIG_ENDIAN "colon"\n  APPEND_ID_PARAMETER OP 8 UINT 1 1 1 "op"\n) +
                   %(COMMAND TGT1 CMD_ONE BIG_ENDIAN "underscore"\n  APPEND_ID_PARAMETER OP 8 UINT 2 2 2 "op"\n)
          imported = export_and_import(config)
          xml = File.read(xml_path)
          # The name XTCE already allows keeps it, and the changed name gets a number
          expect(xml).to include('<xtce:SequenceContainer name="TLM_PKT_2" shortDescription="colon">')
          expect(xml).to include('<xtce:Alias nameSpace="COSMOS" alias="TLM:PKT"/>')
          expect(xml).to include('<xtce:MetaCommand name="CMD_ONE_2" shortDescription="colon">')
          expect(imported.telemetry['TGT1'].keys).to include('TLM_PKT', 'TLM_PKT_2')
          expect(imported.commands['TGT1'].keys).to include('CMD_ONE', 'CMD_ONE_2')
        end

        it "associates each packet's measurements with that packet's time" do
          config = %(TELEMETRY TGT1 PKT1 BIG_ENDIAN "one"\n  APPEND_ITEM TIME 32 UINT "time"\n  APPEND_ITEM SAME 8 UINT "same"\n) +
                   %(TELEMETRY TGT1 PKT2 BIG_ENDIAN "two"\n  APPEND_ITEM TIME 64 FLOAT "time"\n  APPEND_ITEM SAME 8 UINT "same"\n) +
                   %(TELEMETRY TGT1 PKT3 BIG_ENDIAN "no time"\n  APPEND_ITEM OTHER 8 UINT "other"\n)
          tf = Tempfile.new('unittest')
          tf.puts config
          tf.close
          @pc.process_file(tf.path, "TGT1")
          tf.unlink
          @pc.to_xtce(spec_install, "TIME")
          assert_xtce_schema_valid(xml_path)
          doc = Nokogiri::XML(File.read(xml_path))
          doc.remove_namespaces!
          # The Parameter a packet's entry names, and the Parameter its time association names
          entry_of = ->(packet, prefix) { doc.at_xpath("//SequenceContainer[@name='#{packet}']//ParameterRefEntry[starts-with(@parameterRef, '#{prefix}')]")['parameterRef'] }
          time_of = ->(name) { doc.at_xpath("//Parameter[@name='#{name}']//TimeAssociation")&.[]('parameterRef') }
          # SAME needs a Parameter for each packet, since each has its own time
          ['PKT1', 'PKT2'].each do |packet|
            same = entry_of.call(packet, 'SAME')
            expect(time_of.call(same)).to eql(entry_of.call(packet, 'TIME')), packet
          end
          expect(entry_of.call('PKT1', 'SAME')).not_to eql entry_of.call('PKT2', 'SAME')
          expect(time_of.call('OTHER')).to be_nil
        end

        it "fails on an ID item with no binary encoding, which XTCE can't compare" do
          [%(TELEMETRY TGT1 PKT BIG_ENDIAN "pkt"\n  APPEND_ID_ITEM FLAG 8 BOOL true "flag"\n),
           %(COMMAND TGT1 CMD BIG_ENDIAN "cmd"\n  APPEND_ID_PARAMETER FLAG 8 BOOL true "flag"\n)].each do |config|
            @pc = PacketConfig.new
            tf = Tempfile.new('unittest')
            tf.puts config
            tf.close
            @pc.process_file(tf.path, "TGT1")
            tf.unlink
            expect { @pc.to_xtce(spec_install, "PACKET_TIME") }.to raise_error(RuntimeError, /TGT1 (PKT|CMD): XTCE can't identify the packet by BOOL item FLAG/)
          end
        end

        it "says when a variable string can be longer than XTCE's largest maxSizeInBits" do
          config = %(TELEMETRY TGT1 PKT BIG_ENDIAN "strings"\n) +
                   %(  APPEND_ITEM WIDE 64 UINT "64 bit byte count"\n) +
                   %(  APPEND_ITEM WSTR 0 STRING "string"\n) +
                   %(    VARIABLE_BIT_SIZE WIDE\n) +
                   %(  APPEND_ITEM NARROW 8 UINT "8 bit byte count"\n) +
                   %(  APPEND_ITEM NSTR 0 STRING "string"\n) +
                   %(    VARIABLE_BIT_SIZE NARROW\n)
          export_and_import(config)
          xml = File.read(xml_path)
          expect(xml).to include('<!-- COSMOS STRING item WSTR can be longer than the largest maxSizeInBits XTCE allows -->')
          expect(xml).not_to include('item NSTR can be longer')
        end

        it "keeps comments valid when an item name has two hyphens in a row" do
          config = %(TELEMETRY TGT1 PKT BIG_ENDIAN "hyphens"\n) +
                   %(  APPEND_ITEM FLAG--A 8 BOOL "flag"\n) +
                   %(  APPEND_ITEM WIDE 64 UINT "64 bit byte count"\n) +
                   %(  APPEND_ITEM TEXT---RAW 0 STRING "string"\n) +
                   %(    VARIABLE_BIT_SIZE WIDE\n)
          export_and_import(config)
          xml = File.read(xml_path)
          expect(xml).to include('<!-- COSMOS BOOL item FLAG- -A has no binary encoding and is not exported -->')
          expect(xml).to include('<!-- COSMOS STRING item TEXT- - -RAW can be longer than the largest maxSizeInBits XTCE allows -->')
        end

        # Exports config with time_item as each packet's time, and returns the XML
        def export_with_time(config, time_item)
          tf = Tempfile.new('unittest')
          tf.puts config
          tf.close
          @pc.process_file(tf.path, "TGT1")
          tf.unlink
          @pc.to_xtce(spec_install, time_item)
          assert_xtce_schema_valid(xml_path)
          File.read(xml_path)
        end

        it "associates no time with a time item that has no binary encoding" do
          config = %(TELEMETRY TGT1 PKT BIG_ENDIAN "pkt"\n) +
                   %(  APPEND_ITEM FLAG 8 BOOL "flag"\n) +
                   %(  APPEND_ITEM VAL 8 UINT "value"\n)
          xml = export_with_time(config, 'FLAG')
          expect(xml).not_to include('TimeAssociation')
        end

        it "keeps the comment for a DERIVED item valid when its name has two hyphens in a row" do
          config = %(TELEMETRY TGT1 PKT BIG_ENDIAN "pkt"\n) +
                   %(  APPEND_ITEM VAL 8 UINT "value"\n) +
                   %(  ITEM A--B 0 0 DERIVED "derived -- item"\n)
          xml = export_with_time(config, 'PACKET_TIME')
          expect(xml).to include('A- -B_Type')
          expect(xml).to include('derived - - item')
        end

        it "compares a calibrated telemetry ID by its raw value" do
          config = %(TELEMETRY TGT1 PKT BIG_ENDIAN "pkt"\n) +
                   %(  APPEND_ID_ITEM ID 8 UINT 7 "id"\n) +
                   %(    POLY_READ_CONVERSION 100 1\n) +
                   %(  APPEND_ITEM VAL 8 UINT "value"\n)
          imported = export_and_import(config)
          expect(File.read(xml_path)).to include('<xtce:Comparison parameterRef="ID" value="7" useCalibratedValue="false"/>')
          expect(imported.telemetry['TGT1']['PKT'].get_item('ID').id_value).to eql 7
        end

        it "writes segments with the same lower bound as COSMOS AncillaryData" do
          config = %(TELEMETRY TGT1 PKT BIG_ENDIAN "pkt"\n) +
                   %(  APPEND_ITEM TEMP 16 UINT "temp"\n) +
                   %(    SEG_POLY_READ_CONVERSION 10 1\n) +
                   %(    SEG_POLY_READ_CONVERSION 10 2\n) +
                   %(    SEG_POLY_READ_CONVERSION 0 5\n)
          imported = export_and_import(config)
          xml = File.read(xml_path)
          expect(xml).not_to include('ContextCalibratorList')
          expect(xml).to include('<xtce:AncillaryData name="COSMOS">SEG_POLY_READ_CONVERSION 0.0 5</xtce:AncillaryData>')
          packet = @pc.telemetry['TGT1']['PKT']
          other = imported.telemetry['TGT1']['PKT']
          [5, 20].each do |raw|
            packet.write('TEMP', raw, :RAW)
            other.write('TEMP', raw, :RAW)
            expect(other.read('TEMP')).to eql packet.read('TEMP')
          end
        end

        it "keeps the color of a state for any other value as COSMOS AncillaryData" do
          config = %(TELEMETRY TGT1 PKT BIG_ENDIAN "pkt"\n) +
                   %(  APPEND_ITEM MODE 8 UINT "mode"\n) +
                   %(    STATE SAFE 0 GREEN\n) +
                   %(    STATE UNKNOWN ANY RED\n) +
                   %(  APPEND_ITEM OTHER 8 UINT "other"\n) +
                   %(    STATE ON 1\n) +
                   %(    STATE ELSE ANY YELLOW\n)
          imported = export_and_import(config)
          xml = File.read(xml_path)
          # XTCE has no enumeration for any other value, so no alarm can name it
          expect(xml).to include('<xtce:EnumerationAlarm alarmLevel="normal" enumerationLabel="SAFE"/>')
          expect(xml).not_to include('enumerationLabel="UNKNOWN"')
          expect(xml).not_to include('enumerationLabel="ELSE"')
          expect(xml).to include('<xtce:AncillaryData name="COSMOS">STATE UNKNOWN ANY RED</xtce:AncillaryData>')
          mode = imported.telemetry['TGT1']['PKT'].get_item('MODE')
          expect(mode.states).to eql({ 'SAFE' => 0, 'UNKNOWN' => 'ANY' })
          expect(mode.state_colors).to eql({ SAFE: :GREEN, UNKNOWN: :RED }.transform_keys(&:to_s))
          other = imported.telemetry['TGT1']['PKT'].get_item('OTHER')
          expect(other.states).to eql({ 'ON' => 1, 'ELSE' => 'ANY' })
          expect(other.state_colors).to eql({ 'ELSE' => :YELLOW })
        end

        it "shares a variable sized item's type only when its length is the same Parameter" do
          # Each LEN is after its DATA, so it has no Parameter name yet when DATA is compared
          config = %(TELEMETRY TGT1 PKT1 BIG_ENDIAN "one"\n) +
                   %(  ITEM LEN -8 8 UINT "byte count"\n) +
                   %(  ITEM DATA 0 0 BLOCK "data"\n) +
                   %(    VARIABLE_BIT_SIZE LEN\n) +
                   %(TELEMETRY TGT1 PKT2 BIG_ENDIAN "two"\n) +
                   %(  ITEM LEN -16 16 UINT "byte count"\n) +
                   %(  ITEM DATA 0 0 BLOCK "data"\n) +
                   %(    VARIABLE_BIT_SIZE LEN\n)
          export_with_time(config, 'PACKET_TIME')
          doc = Nokogiri::XML(File.read(xml_path))
          doc.remove_namespaces!
          length_of = lambda do |container|
            data = doc.at_xpath("//SequenceContainer[@name='#{container}']//ParameterRefEntry[starts-with(@parameterRef, 'DATA')]")['parameterRef']
            len = doc.at_xpath("//SequenceContainer[@name='#{container}']//ParameterRefEntry[starts-with(@parameterRef, 'LEN')]")['parameterRef']
            type = doc.at_xpath("//Parameter[@name='#{data}']")['parameterTypeRef']
            [doc.at_xpath("//BinaryParameterType[@name='#{type}']//ParameterInstanceRef")['parameterRef'], len]
          end
          ['PKT1', 'PKT2'].each do |container|
            data_length, length = length_of.call(container)
            expect(data_length).to eql(length), container
          end
        end

        it "places an entry after a variable sized one from the entry before it" do
          config = %(TELEMETRY TGT1 PKT BIG_ENDIAN "gap"\n) +
                   %(  APPEND_ITEM LEN 8 UINT "byte count"\n) +
                   %(  APPEND_ITEM DATA 0 BLOCK "data"\n) +
                   %(    VARIABLE_BIT_SIZE LEN\n) +
                   %(  ITEM TAIL 24 8 UINT "tail"\n)
          imported = export_and_import(config)
          doc = Nokogiri::XML(File.read(xml_path))
          doc.remove_namespaces!
          location = ->(name) { doc.at_xpath("//ParameterRefEntry[@parameterRef='#{name}']/LocationInContainerInBits") }
          # LEN doesn't move, and TAIL moves with DATA, 16 bits after it
          expect(location.call('LEN')['referenceLocation']).to eql 'containerStart'
          expect(location.call('TAIL')['referenceLocation']).to eql 'previousEntry'
          expect(location.call('TAIL').at_xpath('FixedValue').text).to eql '16'
          buffer = "\x02\x0A\x0B\x00\x00\x2A"
          packet = @pc.telemetry['TGT1']['PKT']
          other = imported.telemetry['TGT1']['PKT']
          packet.buffer = buffer
          other.buffer = buffer
          expect(packet.read('TAIL')).to eql 42
          expect(other.read('TAIL')).to eql 42
        end

        it "bounds a variable string by its largest size over every length" do
          # With a negative size per count, the largest string comes from a length of 0
          config = %(TELEMETRY TGT1 PKT BIG_ENDIAN "strings"\n) +
                   %(  APPEND_ITEM LEN 8 UINT "byte count"\n) +
                   %(  APPEND_ITEM STR 0 STRING "string"\n) +
                   %(    VARIABLE_BIT_SIZE LEN -8 4096\n)
          export_and_import(config)
          expect(File.read(xml_path)).to include('<xtce:Variable maxSizeInBits="4096">')
        end
      end
    end
  end
end
