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

module OpenC3
  # Test subpacketizer class for unit tests
  class TestSubpacketizer
    attr_reader :args

    def initialize(packet, *args)
      @packet = packet
      @args = args
    end

    def call(packet)
      [packet]
    end
  end

  describe PacketConfig do
    describe "process_file" do
      before(:all) do
        setup_system()
      end

      before(:each) do
        @pc = PacketConfig.new
      end

      it "complains about unknown keywords" do
        tf = Tempfile.new('unittest')
        tf.puts("BLAH")
        tf.close
        expect { @pc.process_file(tf.path, 'SYSTEM') }.to raise_error(ConfigParser::Error, /Unknown keyword 'BLAH'/)
        tf.unlink
      end

      it "does not render ERB at runtime (ERB only runs at plugin install)" do
        # ERB is rendered once, at plugin install (TargetModel#deploy). At runtime
        # config is parsed as data, never executed, so an ERB tag is treated literally
        # rather than evaluated. This prevents the targets_modified overlay from
        # injecting code via ERB.
        tf = Tempfile.new('unittest')
        tf.puts('TELEMETRY TGT PKT BIG_ENDIAN "Packet"')
        tf.puts('  APPEND_ITEM ITEM 16 UINT "<%= 6 * 7 %>"')
        tf.close
        @pc.process_file(tf.path, 'TGT')
        item = @pc.telemetry['TGT']['PKT'].get_item('ITEM')
        expect(item.description).to eql '<%= 6 * 7 %>'
        expect(item.description).to_not eql '42'
        tf.unlink
      end

      it "drops packet and item descriptions when descriptions is false" do
        tf = Tempfile.new('unittest')
        tf.puts('TELEMETRY TGT PKT BIG_ENDIAN "Tlm packet"')
        tf.puts('  APPEND_ITEM ITEM 16 UINT "Tlm item"')
        tf.puts('  APPEND_ITEM ITEM2 16 UINT')
        tf.puts('    DESCRIPTION "Tlm item 2"')
        tf.puts('COMMAND TGT CMD BIG_ENDIAN "Cmd packet"')
        tf.puts('  APPEND_PARAMETER PARAM 16 UINT MIN MAX 0 "Cmd param"')
        tf.puts('SELECT_TELEMETRY TGT PKT')
        tf.puts('  SELECT_ITEM ITEM')
        tf.puts('    DESCRIPTION "Selected item"')
        tf.close

        pc = PacketConfig.new(descriptions: false)
        pc.process_file(tf.path, 'TGT')
        tlm = pc.telemetry['TGT']['PKT']
        cmd = pc.commands['TGT']['CMD']
        expect(tlm.description).to be_nil
        expect(tlm.get_item('ITEM').description).to be_nil
        expect(tlm.get_item('ITEM2').description).to be_nil
        expect(tlm.get_item('PACKET_TIMESECONDS').description).to be_nil
        expect(tlm.get_item('RECEIVED_COUNT').description).to be_nil
        expect(cmd.description).to be_nil
        expect(cmd.get_item('PARAM').description).to be_nil
        expect(cmd.get_item('RECEIVED_TIMEFORMATTED').description).to be_nil

        @pc.process_file(tf.path, 'TGT')
        tlm = @pc.telemetry['TGT']['PKT']
        expect(tlm.description).to eql 'Tlm packet'
        expect(tlm.get_item('ITEM').description).to eql 'Selected item'
        expect(tlm.get_item('ITEM2').description).to eql 'Tlm item 2'
        expect(tlm.get_item('RECEIVED_COUNT').description).to eql 'OpenC3 packet received count'
        expect(@pc.commands['TGT']['CMD'].get_item('PARAM').description).to eql 'Cmd param'
        tf.unlink
      end

      it "creates UNKNOWN cmd/tlm packets" do
        # Only one target called "UNKNOWN"
        expect(@pc.commands.keys).to eql ["UNKNOWN"]
        expect(@pc.telemetry.keys).to eql ["UNKNOWN"]
        # Only one cmd/tlm packet called "UNKNOWN"
        expect(@pc.commands["UNKNOWN"].keys).to eql ["UNKNOWN"]
        expect(@pc.telemetry["UNKNOWN"].keys).to eql ["UNKNOWN"]
      end

      it "dynamically adds packets" do
        tf = Tempfile.new('unittest')
        tf.puts 'TELEMETRY tgt1 pkt1 BIG_ENDIAN "Packet"'
        tf.puts 'ID_ITEM myitem 0 8 UINT 1 "Test Item id=1"'
        tf.puts 'COMMAND tgt1 pkt10 BIG_ENDIAN "Packet"'
        tf.puts 'ID_PARAMETER myitem 0 8 UINT 10 10 10 "Test Item id=1"'
        tf.close
        @pc.process_file(tf.path, "TGT1")
        tf.unlink

        expect(@pc.tlm_id_value_hash["TGT1"].keys).to eql([[1]])
        expect(@pc.cmd_id_value_hash["TGT1"].keys).to eql([[10]])

        pkt = Packet.new("TGT1", "PKT2")
        pkt.append_item("item2", 32, :UINT, nil, :BIG_ENDIAN, :ERROR, nil, nil, nil, 2)
        @pc.dynamic_add_packet(pkt, :TELEMETRY, affect_ids: true)
        expect(@pc.telemetry["TGT1"]["PKT2"]).to eql pkt
        expect(@pc.tlm_id_value_hash["TGT1"].keys).to eql([[1], [2]])

        pkt = Packet.new("TGT1", "PKT11")
        pkt.append_item("item12", 32, :UINT, nil, :BIG_ENDIAN, :ERROR, nil, nil, nil, 11)
        @pc.dynamic_add_packet(pkt, :COMMAND, affect_ids: true)
        expect(@pc.commands["TGT1"]["PKT11"]).to eql pkt
        expect(@pc.cmd_id_value_hash["TGT1"].keys).to eql([[10], [11]])
      end

      it "outputs parsed definitions back to a file" do
        tf = Tempfile.new('unittest')
        tlm = "TELEMETRY TGT1 PKT1 LITTLE_ENDIAN \"Telemetry\"\n"\
              "  ITEM BYTE 0 8 UINT \"Item\"\n"
        tf.write tlm
        cmd = "COMMAND TGT1 PKT1 LITTLE_ENDIAN \"Command\"\n"\
              "  PARAMETER PARAM 0 16 UINT 0 0 0 \"Param\"\n"
        tf.write cmd
        limits = "LIMITS_GROUP TVAC\n"\
                 "  LIMITS_GROUP_ITEM TGT1 PKT1 ITEM1\n"\
                 "  NESTED_LIMITS_GROUP THERMAL\n"\
                 "  NESTED_LIMITS_GROUP TGT2 POWER\n"
        tf.write limits
        tf.close
        @pc.process_file(tf.path, "TGT1")
        @pc.build_limits_group_packet("TGT1")
        @pc.to_config(OpenC3::USERPATH)
        @pc.to_xtce(OpenC3::USERPATH, "PACKET_TIME")
        expect(cmd.strip).to eql File.read(File.join(OpenC3::USERPATH, 'TGT1', 'cmd_tlm', 'tgt1_cmd.txt')).strip
        expect(tlm.strip).to eql File.read(File.join(OpenC3::USERPATH, 'TGT1', 'cmd_tlm', 'tgt1_tlm.txt')).strip
        # The generated LIMITS_GROUP packet isn't written since the limits groups recreate it
        expect(limits.strip).to eql File.read(File.join(OpenC3::USERPATH, 'TGT1', 'cmd_tlm', 'limits_groups.txt')).strip
        tf.unlink
        FileUtils.rm_rf(File.join(OpenC3::USERPATH, 'TGT1'))
      end

      it "quotes limits set names with spaces or a leading # when outputting definitions" do
        tf = Tempfile.new('unittest')
        tf.puts 'TELEMETRY TGT1 PKT1 BIG_ENDIAN "Telemetry"'
        tf.puts '  APPEND_ITEM TEMP 16 INT "Temp"'
        tf.puts '    LIMITS DEFAULT 1 ENABLED -80 -70 60 80'
        tf.puts '    LIMITS "Thermal vac" 1 ENABLED -50 -40 40 50'
        tf.puts '    LIMITS "#TVAC" 1 ENABLED -30 -20 20 30'
        tf.puts '  APPEND_ITEM MODE 8 UINT "Mode"'
        tf.puts '    STATE ON 1 GREEN'
        tf.puts '    STATE OFF 0 YELLOW'
        tf.puts '    LIMITS "Thermal vac" 1 ENABLED'
        tf.puts '      LIMITS_STATE ON RED'
        tf.puts '    LIMITS "#TVAC" 1 ENABLED'
        tf.puts '      LIMITS_STATE OFF RED'
        tf.close
        @pc.process_file(tf.path, "TGT1")
        @pc.to_config(OpenC3::USERPATH)
        pc = PacketConfig.new
        pc.process_file(File.join(OpenC3::USERPATH, 'TGT1', 'cmd_tlm', 'tgt1_tlm.txt'), "TGT1")
        packet = pc.telemetry["TGT1"]["PKT1"]
        expect(packet.get_item("TEMP").limits.values).to eql({ DEFAULT: [-80.0, -70.0, 60.0, 80.0], "THERMAL VAC": [-50.0, -40.0, 40.0, 50.0], "#TVAC": [-30.0, -20.0, 20.0, 30.0] })
        expect(packet.get_item("MODE").limits.state_colors).to eql({ "THERMAL VAC": { "ON" => :RED }, "#TVAC": { "OFF" => :RED } })
        tf.unlink
        FileUtils.rm_rf(File.join(OpenC3::USERPATH, 'TGT1'))
      end

      context "with all telemetry keywords" do
        before(:all) do
          # top level keywords
          @top_keywords = %w(SELECT_COMMAND SELECT_TELEMETRY LIMITS_GROUP LIMITS_GROUP_ITEM NESTED_LIMITS_GROUP)
          # Keywords that require a current packet from TELEMETRY keyword
          @tlm_keywords = %w(SELECT_ITEM ITEM ID_ITEM ARRAY_ITEM APPEND_ITEM APPEND_ID_ITEM APPEND_ARRAY_ITEM PROCESSOR META)
          # Keywords that require both a current packet and current item
          @item_keywords = %w(STATE READ_CONVERSION WRITE_CONVERSION POLY_READ_CONVERSION)
          @item_keywords += %w(POLY_WRITE_CONVERSION SEG_POLY_READ_CONVERSION SEG_POLY_WRITE_CONVERSION)
          @item_keywords += %w(GENERIC_READ_CONVERSION_START GENERIC_WRITE_CONVERSION_START REQUIRED)
          @item_keywords += %w(LIMITS LIMITS_RESPONSE UNITS FORMAT_STRING DESCRIPTION OBFUSCATE)
          @item_keywords += %w(MINIMUM_VALUE MAXIMUM_VALUE DEFAULT_VALUE OVERFLOW OVERLAP KEY VARIABLE_BIT_SIZE)
        end

        it "complains if a current packet is not defined" do
          # Check for missing TELEMETRY line
          @tlm_keywords.each do |keyword|
            tf = Tempfile.new('unittest')
            tf.puts(keyword)
            tf.close
            expect { @pc.process_file(tf.path, "SYSTEM") }.to raise_error(ConfigParser::Error, /No current packet for #{keyword}/)
            tf.unlink
          end # end for each tlm_keywords
        end

        it "complains if a current item is not defined" do
          # Check for missing ITEM definitions
          @item_keywords.each do |keyword|
            next if %w(META).include? keyword

            tf = Tempfile.new('unittest')
            tf.puts 'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"'
            tf.puts keyword
            tf.close
            expect { @pc.process_file(tf.path, "TGT1") }.to raise_error(ConfigParser::Error, /No current item for #{keyword}/)
            tf.unlink
          end
        end

        it "complains if there are not enough parameters" do
          @top_keywords.each do |keyword|
            tf = Tempfile.new('unittest')
            tf.puts(keyword)
            tf.close
            expect { @pc.process_file(tf.path, "SYSTEM") }.to raise_error(ConfigParser::Error, /Not enough parameters for #{keyword}/)
            tf.unlink
          end

          @tlm_keywords.each do |keyword|
            tf = Tempfile.new('unittest')
            tf.puts 'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"'
            tf.puts keyword
            tf.close
            expect { @pc.process_file(tf.path, "TGT1") }.to raise_error(ConfigParser::Error, /Not enough parameters for #{keyword}/)
            tf.unlink
          end

          @item_keywords.each do |keyword|
            ignore = %w(GENERIC_READ_CONVERSION_START GENERIC_WRITE_CONVERSION_START)
            # The following have 0 parameters
            ignore += %w(OVERLAP)
            # The following are command only
            ignore += %w(REQUIRED MINIMUM_VALUE MAXIMUM_VALUE DEFAULT_VALUE OBFUSCATE)
            next if ignore.include? keyword

            tf = Tempfile.new('unittest')
            tf.puts 'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"'
            tf.puts 'ITEM myitem 0 8 UINT "Test Item"'
            tf.puts keyword
            tf.close
            expect { @pc.process_file(tf.path, "TGT1") }.to raise_error(ConfigParser::Error, /Not enough parameters for #{keyword}/)
            tf.unlink
          end
        end

        it "builds the id value hash" do
          @tlm_keywords.each do |keyword|
            next if %w(PROCESSOR META).include? keyword

            tf = Tempfile.new('unittest')
            tf.puts 'TELEMETRY tgt1 pkt1 BIG_ENDIAN "Packet"'
            tf.puts 'ID_ITEM myitem 0 8 UINT 13 "Test Item id=1"'
            tf.puts 'APPEND_ID_ITEM myitem 8 UINT 114 "Test Item id=1"'
            tf.puts 'COMMAND tgt1 pkt1 BIG_ENDIAN "Packet"'
            tf.puts 'ID_PARAMETER myitem 0 8 UINT 12 12 12 "Test Item id=1"'
            tf.puts 'APPEND_ID_PARAMETER myitem 8 UINT 115 115 115 "Test Item id=1"'
            tf.close
            @pc.process_file(tf.path, "TGT1")
            expected_tlm_hash = {}
            expected_tlm_hash["TGT1"] = {}
            expected_tlm_hash["TGT1"][[13, 114]] = @pc.telemetry["TGT1"]["PKT1"]
            expected_cmd_hash = {}
            expected_cmd_hash["TGT1"] = {}
            expected_cmd_hash["TGT1"][[12, 115]] = @pc.commands["TGT1"]["PKT1"]
            expect(@pc.tlm_id_value_hash).to eql expected_tlm_hash
            expect(@pc.cmd_id_value_hash).to eql expected_cmd_hash
            tf.unlink
          end
        end

        it "complains if there are too many parameters" do
          @top_keywords.each do |keyword|
            tf = Tempfile.new('unittest')
            case keyword
            when "SELECT_COMMAND"
              tf.puts 'SELECT_COMMAND tgt1 pkt1 extra'
            when "SELECT_TELEMETRY"
              tf.puts 'SELECT_TELEMETRY tgt1 pkt1 extra'
            when 'LIMITS_GROUP'
              tf.puts "LIMITS_GROUP name extra"
            when 'LIMITS_GROUP_ITEM'
              tf.puts "LIMITS_GROUP_ITEM target packet item extra"
            when 'NESTED_LIMITS_GROUP'
              tf.puts "NESTED_LIMITS_GROUP target group extra"
            end
            tf.close
            expect { @pc.process_file(tf.path, "TGT1") }.to raise_error(ConfigParser::Error, /Too many parameters for #{keyword}/)
            tf.unlink
          end

          @tlm_keywords.each do |keyword|
            next if %w(PROCESSOR META).include? keyword

            tf = Tempfile.new('unittest')
            tf.puts 'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"'
            case keyword
            when "ITEM"
              tf.puts 'ITEM myitem 0 8 UINT "Test Item" BIG_ENDIAN extra'
            when "APPEND_ITEM"
              tf.puts 'APPEND_ITEM myitem 8 UINT "Test Item" BIG_ENDIAN extra'
            when "ID_ITEM"
              tf.puts 'ID_ITEM myitem 0 8 UINT 1 "Test Item id=1" LITTLE_ENDIAN extra'
            when "APPEND_ID_ITEM"
              tf.puts 'APPEND_ID_ITEM myitem 8 UINT 1 "Test Item id=1" BIG_ENDIAN extra'
            when "ARRAY_ITEM"
              tf.puts 'ARRAY_ITEM myitem 0 8 UINT 24 "Test Item array" LITTLE_ENDIAN extra'
            when "APPEND_ARRAY_ITEM"
              tf.puts 'APPEND_ARRAY_ITEM myitem 0 8 UINT 24 "Test Item array" BIG_ENDIAN extra'
            when "SELECT_ITEM"
              tf.puts 'ITEM myitem 0 8 UINT'
              tf.puts 'SELECT_ITEM myitem extra'
            end
            tf.close
            expect { @pc.process_file(tf.path, "TGT1") }.to raise_error(ConfigParser::Error, /Too many parameters for #{keyword}/)
            tf.unlink
          end

          @item_keywords.each do |keyword|
            # The following can have an "unlimited" number of arguments
            ignore = %w(POLY_READ_CONVERSION POLY_WRITE_CONVERSION READ_CONVERSION WRITE_CONVERSION)
            ignore += %w(SEG_POLY_READ_CONVERSION SEG_POLY_WRITE_CONVERSION LIMITS_RESPONSE META)
            # The following are command only
            ignore += %w(REQUIRED MINIMUM_VALUE MAXIMUM_VALUE DEFAULT_VALUE OBFUSCATE)
            next if ignore.include? keyword

            tf = Tempfile.new('unittest')
            tf.puts 'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"'
            tf.puts 'ITEM myitem 0 8 UINT "Test Item"'
            case keyword
            when "STATE"
              tf.puts 'STATE mystate 0 RED extra'
            when "GENERIC_READ_CONVERSION_START", "GENERIC_WRITE_CONVERSION_START"
              tf.puts "#{keyword} FLOAT 64 extra"
            when "LIMITS"
              tf.puts 'LIMITS mylimits 1 ENABLED 0 10 20 30 12 18 20'
            when "UNITS"
              tf.puts 'UNITS degrees deg extra'
            when "FORMAT_STRING", "DESCRIPTION", "OVERFLOW", "KEY"
              tf.puts "#{keyword} 'string' extra"
            when "VARIABLE_BIT_SIZE"
              tf.puts "#{keyword} LEN 8 0 extra"
            else
              tf.puts "#{keyword} extra"
            end
            tf.close
            expect { @pc.process_file(tf.path, "TGT1") }.to raise_error(ConfigParser::Error, /Too many parameters for #{keyword}/)
            tf.unlink
          end
        end
      end

      context "with SELECT_COMMAND or SELECT_TELEMETRY" do
        it "complains if the packet is not found" do
          %w(SELECT_COMMAND SELECT_TELEMETRY).each do |keyword|
            tf = Tempfile.new('unittest')
            tf.puts keyword + ' tgt1 pkt1'
            tf.puts 'SELECT_ITEM ITEM1'
            tf.puts '  DESCRIPTION "New description"'
            tf.close
            expect { @pc.process_file(tf.path, "TGT1") }.to raise_error(ConfigParser::Error, /Packet not found/)
            tf.unlink
          end
        end

        it "selects a packet for modification" do
          %w(SELECT_COMMAND SELECT_TELEMETRY).each do |keyword|
            tf = Tempfile.new('unittest')
            tf.puts 'COMMAND tgt1 pkt1 LITTLE_ENDIAN "Packet"'
            tf.puts '  APPEND_PARAMETER item1 16 UINT 0 0 0 "Item"'
            tf.puts 'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"'
            tf.puts '  APPEND_ITEM item1 16 UINT "Item"'
            tf.close
            @pc.process_file(tf.path, "TGT1")
            pkt = @pc.commands["TGT1"]["PKT1"] if /COMMAND/.match?(keyword)
            pkt = @pc.telemetry["TGT1"]["PKT1"] if /TELEMETRY/.match?(keyword)
            expect(pkt.get_item("ITEM1").description).to eql "Item"
            tf.unlink

            tf = Tempfile.new('unittest')
            tf.puts keyword + ' tgt1 pkt1'
            tf.puts 'SELECT_PARAMETER ITEM1' if /COMMAND/.match?(keyword)
            tf.puts 'SELECT_ITEM ITEM1' if /TELEMETRY/.match?(keyword)
            tf.puts '  DESCRIPTION "New description"'
            tf.close
            @pc.process_file(tf.path, "TGT1")
            pkt = @pc.commands["TGT1"]["PKT1"] if /COMMAND/.match?(keyword)
            pkt = @pc.telemetry["TGT1"]["PKT1"] if /TELEMETRY/.match?(keyword)
            expect(pkt.get_item("ITEM1").description).to eql "New description"
            tf.unlink
          end
        end

        it "substitutes the target name" do
          %w(SELECT_COMMAND SELECT_TELEMETRY).each do |keyword|
            tf = Tempfile.new('unittest')
            tf.puts 'COMMAND tgt1 pkt1 LITTLE_ENDIAN "Packet"'
            tf.puts '  APPEND_PARAMETER item1 16 UINT 0 0 0 "Item"'
            tf.puts 'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"'
            tf.puts '  APPEND_ITEM item1 16 UINT "Item"'
            tf.close
            @pc.process_file(tf.path, "NEW")
            pkt = @pc.commands["NEW"]["PKT1"] if /COMMAND/.match?(keyword)
            pkt = @pc.telemetry["NEW"]["PKT1"] if /TELEMETRY/.match?(keyword)
            expect(pkt.get_item("ITEM1").description).to eql "Item"
            tf.unlink

            tf = Tempfile.new('unittest')
            tf.puts keyword + ' tgt1 pkt1'
            tf.puts 'SELECT_PARAMETER ITEM1' if /COMMAND/.match?(keyword)
            tf.puts 'SELECT_ITEM ITEM1' if /TELEMETRY/.match?(keyword)
            tf.puts '  DESCRIPTION "New description"'
            tf.close
            @pc.process_file(tf.path, "NEW")
            pkt = @pc.commands["NEW"]["PKT1"] if /COMMAND/.match?(keyword)
            pkt = @pc.telemetry["NEW"]["PKT1"] if /TELEMETRY/.match?(keyword)
            expect(pkt.get_item("ITEM1").description).to eql "New description"
            tf.unlink
          end
        end
      end

      context "with SELECT_PARAMETER" do
        it "complains if used with SELECT_TELEMETRY" do
          tf = Tempfile.new('unittest')
          tf.puts 'TELEMETRY TGT PKT LITTLE_ENDIAN "Packet"'
          tf.puts '  APPEND_ITEM ITEM 16 UINT "Item"'
          tf.puts 'SELECT_TELEMETRY TGT PKT'
          tf.puts '  SELECT_PARAMETER ITEM'
          tf.close
          expect { @pc.process_file(tf.path, "TGT") }.to raise_error(ConfigParser::Error, /SELECT_PARAMETER only applies to command packets/)
        end

        it "complains if the parameter is not found" do
          tf = Tempfile.new('unittest')
          tf.puts 'COMMAND TGT PKT LITTLE_ENDIAN "Packet"'
          tf.puts '  APPEND_PARAMETER PARAM 16 UINT 0 0 0 "Param"'
          tf.close
          @pc.process_file(tf.path, "TGT")
          pkt = @pc.commands["TGT"]["PKT"]
          expect(pkt.get_item("PARAM").description).to eql "Param"
          tf.unlink

          tf = Tempfile.new('unittest')
          tf.puts 'SELECT_COMMAND TGT PKT'
          tf.puts '  SELECT_PARAMETER PARAMX'
          tf.puts '    DESCRIPTION "New description"'
          tf.close
          expect { @pc.process_file(tf.path, "TGT") }.to raise_error(ConfigParser::Error, /PARAMX not found in command packet TGT PKT/)
        end
      end

      context "with SELECT_ITEM" do
        it "complains if used with SELECT_COMMAND" do
          tf = Tempfile.new('unittest')
          tf.puts 'COMMAND TGT PKT LITTLE_ENDIAN "Packet"'
          tf.puts '  APPEND_PARAMETER PARAM 16 UINT 0 0 0 "Param"'
          tf.puts 'SELECT_COMMAND TGT PKT'
          tf.puts '  SELECT_ITEM PARAM'
          tf.close
          expect { @pc.process_file(tf.path, "TGT") }.to raise_error(ConfigParser::Error, /SELECT_ITEM only applies to telemetry packets/)
        end

        it "complains if the item is not found" do
          tf = Tempfile.new('unittest')
          tf.puts 'TELEMETRY TGT PKT LITTLE_ENDIAN "Packet"'
          tf.puts '  APPEND_ITEM ITEM 16 UINT "Item"'
          tf.close
          @pc.process_file(tf.path, "TGT")
          pkt = @pc.telemetry["TGT"]["PKT"]
          expect(pkt.get_item("ITEM").description).to eql "Item"
          tf.unlink

          tf = Tempfile.new('unittest')
          tf.puts 'SELECT_TELEMETRY TGT PKT'
          tf.puts '  SELECT_ITEM ITEMX'
          tf.puts '    DESCRIPTION "New description"'
          tf.close
          expect { @pc.process_file(tf.path, "TGT") }.to raise_error(ConfigParser::Error, /ITEMX not found in telemetry packet TGT PKT/)
        end
      end

      context "with LIMITS_GROUP" do
        it "creates a new limits group" do
          tf = Tempfile.new('unittest')
          tf.puts 'LIMITS_GROUP TVAC'
          tf.puts 'LIMITS_GROUP VIBE'
          tf.close
          expect(@pc.limits_groups).to be_empty
          @pc.process_file(tf.path, "TGT1")
          expect(@pc.limits_groups["TGT1"]).to include('TVAC', 'VIBE')
          tf.unlink
        end

        it "keeps the groups of each target separate" do
          tf = Tempfile.new('unittest')
          tf.puts 'LIMITS_GROUP TEMPS'
          tf.puts '  LIMITS_GROUP_ITEM TGT1 PKT1 ITEM1'
          tf.close
          @pc.process_file(tf.path, "TGT1")
          @pc.process_file(tf.path, "TGT2")
          expect(@pc.limits_groups).to eql({ "TGT1" => { "TEMPS" => [%w(TGT1 PKT1 ITEM1)] }, "TGT2" => { "TEMPS" => [%w(TGT1 PKT1 ITEM1)] } })
          tf.unlink
        end

        it "skips with a warning group names which can't be LIMITS_GROUP items" do
          bad_names = {
            'TEMP__A' => /cannot contain a double underscore/,
            'TEMP_' => /cannot end with an underscore/,
            'FOO_ENABLED' => /LIMITS_GROUP FOO_ENABLED cannot end with _ENABLED/,
            'received_count' => /LIMITS_GROUP RECEIVED_COUNT is a reserved item name/,
            'packet_time' => /LIMITS_GROUP PACKET_TIME would replace the packet time of LIMITS_GROUP/,
            'A' * 120 => /must be 119 characters or less/,
            # These would share a column with TEMP_A
            'TEMP.A' => /cannot contain '\.' since the time-series database replaces it with an underscore/,
            'TEMP-A' => /cannot contain '-' since the time-series database replaces it with an underscore/,
          }
          bad_names.each do |name, error|
            tf = Tempfile.new('unittest')
            tf.puts "LIMITS_GROUP #{name}"
            # The group's members are skipped too
            tf.puts "  LIMITS_GROUP_ITEM TGT1 PKT1 ITEM1"
            tf.close
            expect(Logger).to receive(:warn).with(/#{error.source}.*\. Skipping the group\. \(#{Regexp.escape(tf.path)}:1\)/)
            @pc.process_file(tf.path, "TGT1")
            expect(@pc.warnings[-1]).to match(error)
            expect(@pc.limits_groups["TGT1"]).to be_nil
            tf.unlink
          end
          tf = Tempfile.new('unittest')
          tf.puts "LIMITS_GROUP #{'A' * 119}"
          tf.close
          @pc.process_file(tf.path, "TGT1")
          expect(@pc.limits_groups["TGT1"]).to include('A' * 119)
          tf.unlink
        end
      end

      it "rejects exactly the group name characters the time-series database replaces" do
        require 'openc3/utilities/questdb_client'
        chars = (32..126).map(&:chr)
        replaced = chars.select { |char| QuestDBClient.sanitize_column_name("A#{char}B") != "A#{char}B" }
        expect(chars.select { |char| char.match?(PacketConfig::LIMITS_GROUP_COLUMN_INVALID_CHARS) }).to eql replaced
      end

      context "with LIMITS_ITEM" do
        it "adds a new limits item to the group" do
          tf = Tempfile.new('unittest')
          tf.puts 'LIMITS_GROUP TVAC'
          tf.puts 'LIMITS_GROUP_ITEM TGT1 PKT1 ITEM1'
          tf.close
          expect(@pc.limits_groups).to be_empty
          @pc.process_file(tf.path, "TGT1")
          expect(@pc.limits_groups["TGT1"]["TVAC"]).to eql [%w(TGT1 PKT1 ITEM1)]
          tf.unlink

          # Show we can 're-open' the group and add items
          tf = Tempfile.new('unittest')
          tf.puts 'LIMITS_GROUP TVAC'
          tf.puts 'LIMITS_GROUP_ITEM TGT1 PKT1 ITEM2'
          tf.close
          @pc.process_file(tf.path, "TGT1")
          expect(@pc.limits_groups["TGT1"]["TVAC"]).to eql [%w(TGT1 PKT1 ITEM1), %w(TGT1 PKT1 ITEM2)]
          tf.unlink
        end

        it "adds a nested group with NESTED_LIMITS_GROUP as its LIMITS_GROUP item" do
          tf = Tempfile.new('unittest')
          tf.puts 'LIMITS_GROUP SPACECRAFT'
          tf.puts 'NESTED_LIMITS_GROUP thermal'
          tf.puts 'NESTED_LIMITS_GROUP tgt2 POWER'
          tf.close
          @pc.process_file(tf.path, "TGT1")
          expect(@pc.limits_groups["TGT1"]["SPACECRAFT"]).to eql [%w(TGT1 LIMITS_GROUP THERMAL), %w(TGT2 LIMITS_GROUP POWER)]
          tf.unlink
        end

        it "skips with a warning a LIMITS_GROUP_ITEM in a LIMITS_GROUP packet" do
          tf = Tempfile.new('unittest')
          tf.puts 'LIMITS_GROUP SPACECRAFT'
          tf.puts 'LIMITS_GROUP_ITEM TGT2 LIMITS_GROUP POWER'
          tf.puts 'LIMITS_GROUP_ITEM TGT1 PKT1 ITEM1'
          tf.close
          expect(Logger).to receive(:warn).with(/LIMITS_GROUP SPACECRAFT member TGT2 LIMITS_GROUP POWER: use NESTED_LIMITS_GROUP TGT2 POWER to nest a limits group. Skipping the member/)
          @pc.process_file(tf.path, "TGT1")
          expect(@pc.limits_groups["TGT1"]["SPACECRAFT"]).to eql [%w(TGT1 PKT1 ITEM1)]
          tf.unlink
        end

        it "complains about a LIMITS_GROUP_ITEM with one parameter" do
          tf = Tempfile.new('unittest')
          tf.puts 'LIMITS_GROUP SPACECRAFT'
          tf.puts 'LIMITS_GROUP_ITEM THERMAL'
          tf.close
          expect { @pc.process_file(tf.path, "TGT1") }.to raise_error(ConfigParser::Error, /Not enough parameters for LIMITS_GROUP_ITEM/)
          tf.unlink
        end

        it "skips with a warning a nested group name LIMITS_GROUP doesn't accept" do
          ['"CHILD GROUP"', 'TGT2 "CHILD GROUP"', 'CHILD__GROUP', 'TGT2 CHILD_ENABLED', 'RECEIVED_COUNT'].each do |member|
            pc = PacketConfig.new
            tf = Tempfile.new('unittest')
            tf.puts 'LIMITS_GROUP SPACECRAFT'
            tf.puts "NESTED_LIMITS_GROUP #{member}"
            tf.puts 'LIMITS_GROUP_ITEM TGT1 PKT1 ITEM1'
            tf.close
            expect(Logger).to receive(:warn).with(/LIMITS_GROUP SPACECRAFT member NESTED_LIMITS_GROUP .* Skipping the member/)
            pc.process_file(tf.path, "TGT1")
            expect(pc.limits_groups["TGT1"]["SPACECRAFT"]).to eql [%w(TGT1 PKT1 ITEM1)]
            tf.unlink
          end
          # Items of other packets aren't group names
          tf = Tempfile.new('unittest')
          tf.puts 'LIMITS_GROUP SPACECRAFT'
          tf.puts 'LIMITS_GROUP_ITEM TGT2 PKT "ITEM NAME"'
          tf.close
          @pc.process_file(tf.path, "TGT1")
          expect(@pc.limits_groups["TGT1"]["SPACECRAFT"]).to eql [["TGT2", "PKT", "ITEM NAME"]]
          tf.unlink
        end

        it "complains about two parameters" do
          tf = Tempfile.new('unittest')
          tf.puts 'LIMITS_GROUP TVAC'
          tf.puts 'LIMITS_GROUP_ITEM TGT1 PKT1'
          tf.close
          expect { @pc.process_file(tf.path, "TGT1") }.to raise_error(ConfigParser::Error, /Not enough parameters for LIMITS_GROUP_ITEM/)
          tf.unlink
        end
      end

      context "with build_limits_group_packet" do
        it "adds nothing for a target without limits groups" do
          @pc.build_limits_group_packet("TGT1")
          expect(@pc.telemetry["TGT1"]).to be_nil
        end

        it "adds a visible LIMITS_GROUP packet which is never identified" do
          tf = Tempfile.new('unittest')
          tf.puts 'TELEMETRY TGT1 PKT1 BIG_ENDIAN "Packet"'
          tf.puts '  ITEM ITEM1 0 8 UINT'
          tf.puts 'LIMITS_GROUP VIBE'
          tf.puts 'LIMITS_GROUP TVAC'
          tf.close
          @pc.process_file(tf.path, "TGT1")
          @pc.build_limits_group_packet("TGT1")
          packet = @pc.telemetry["TGT1"]["LIMITS_GROUP"]
          expect(packet.target_name).to eql "TGT1"
          expect(packet.virtual).to be true
          expect(packet.hidden).to be false
          expect(packet.disabled).to be false
          expect(packet.identify?("\x00")).to be false
          names = packet.sorted_items.map(&:name)
          expect(names).to include("TVAC", "TVAC_ENABLED", "VIBE", "VIBE_ENABLED", "RECEIVED_COUNT")
          expect(packet.get_item("TVAC").states).to eql({ 'GREEN' => 0, 'YELLOW' => 1, 'RED' => 2, 'BLUE' => 3, 'DISABLED' => 4 })
          expect(packet.get_item("TVAC_ENABLED").states).to eql({ 'FALSE' => 0, 'TRUE' => 1, 'PARTIAL' => 2 })
          tf.unlink
        end

        it "rejects a telemetry packet named LIMITS_GROUP" do
          # With or without limits groups, and in any case
          ['', 'LIMITS_GROUP TVAC'].each do |groups|
            tf = Tempfile.new('unittest')
            tf.puts 'TELEMETRY TGT1 limits_group BIG_ENDIAN "Packet"'
            tf.puts '  ITEM ITEM1 0 8 UINT'
            tf.puts groups
            tf.close
            expect { @pc.process_file(tf.path, "TGT1") }.to raise_error(ConfigParser::Error, /Telemetry packet name LIMITS_GROUP is reserved/)
            tf.unlink
          end
        end

        it "allows a command packet named LIMITS_GROUP" do
          tf = Tempfile.new('unittest')
          tf.puts 'COMMAND TGT1 LIMITS_GROUP BIG_ENDIAN "Packet"'
          tf.close
          @pc.process_file(tf.path, "TGT1")
          expect(@pc.commands["TGT1"]["LIMITS_GROUP"]).to_not be_nil
          tf.unlink
        end
      end

      context "with ALLOW_SHORT" do
        it "marks the packet as allowing short buffers" do
          tf = Tempfile.new('unittest')
          tf.puts 'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Description"'
          tf.puts 'ALLOW_SHORT'
          tf.puts 'TELEMETRY tgt1 pkt2 LITTLE_ENDIAN "Description"'
          tf.close
          @pc.process_file(tf.path, "TGT1")
          expect(@pc.telemetry["TGT1"]["PKT1"].short_buffer_allowed).to be true
          expect(@pc.telemetry["TGT1"]["PKT2"].short_buffer_allowed).to be false
          tf.unlink
        end
      end

      context "with META" do
        it "saves metadata" do
          tf = Tempfile.new('unittest')
          tf.puts 'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Description"'
          tf.puts 'META TYPE "struct packet"'
          tf.puts 'TELEMETRY tgt1 pkt2 LITTLE_ENDIAN "Description"'
          tf.puts 'META TYPE "struct packet2"'
          tf.close
          @pc.process_file(tf.path, "TGT1")
          expect(@pc.telemetry["TGT1"]["PKT1"].meta['TYPE']).to eql ["struct packet"]
          expect(@pc.telemetry["TGT1"]["PKT2"].meta['TYPE']).to eql ["struct packet2"]
          tf.unlink
        end
      end

      context "with DISABLE_MESSAGES" do
        it "marks the packet as messages disabled" do
          tf = Tempfile.new('unittest')
          tf.puts 'COMMAND tgt1 pkt1 LITTLE_ENDIAN "Description"'
          tf.puts 'DISABLE_MESSAGES'
          tf.puts 'COMMAND tgt1 pkt2 LITTLE_ENDIAN "Description"'
          tf.close
          @pc.process_file(tf.path, "TGT1")
          expect(@pc.commands["TGT1"]["PKT1"].messages_disabled).to be true
          expect(@pc.commands["TGT1"]["PKT2"].messages_disabled).to be false
          tf.unlink
        end
      end

      context "with HIDDEN" do
        it "marks the packet as hidden" do
          tf = Tempfile.new('unittest')
          tf.puts 'COMMAND tgt1 pkt1 LITTLE_ENDIAN "Description"'
          tf.puts 'HIDDEN'
          tf.puts 'COMMAND tgt1 pkt2 LITTLE_ENDIAN "Description"'
          tf.close
          @pc.process_file(tf.path, "TGT1")
          expect(@pc.commands["TGT1"]["PKT1"].hidden).to be true
          expect(@pc.commands["TGT1"]["PKT1"].disabled).to be false
          expect(@pc.commands["TGT1"]["PKT2"].hidden).to be false
          expect(@pc.commands["TGT1"]["PKT2"].disabled).to be false
          tf.unlink
        end
      end

      context "with DISABLED" do
        it "marks the packet as disabled" do
          tf = Tempfile.new('unittest')
          tf.puts 'COMMAND tgt1 pkt1 LITTLE_ENDIAN "Description"'
          tf.puts 'DISABLED'
          tf.puts 'COMMAND tgt1 pkt2 LITTLE_ENDIAN "Description"'
          tf.close
          @pc.process_file(tf.path, "TGT1")
          expect(@pc.commands["TGT1"]["PKT1"].hidden).to be true
          expect(@pc.commands["TGT1"]["PKT1"].disabled).to be true
          expect(@pc.commands["TGT1"]["PKT2"].hidden).to be false
          expect(@pc.commands["TGT1"]["PKT2"].disabled).to be false
          tf.unlink
        end
      end

      context "with VIRTUAL" do
        it "marks the packet as a virtual packet" do
          tf = Tempfile.new('unittest')
          tf.puts 'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Description"'
          tf.puts 'VIRTUAL'
          tf.close
          @pc.process_file(tf.path, "TGT1")
          expect(@pc.telemetry["TGT1"]["PKT1"].hidden).to be true
          expect(@pc.telemetry["TGT1"]["PKT1"].disabled).to be true
          expect(@pc.telemetry["TGT1"]["PKT1"].virtual).to be true
          tf.unlink
        end
      end

      context "with no ID_ITEMS" do
        it "warns for telemetry packet with no ID items" do
          tf = Tempfile.new('unittest')
          tf.puts 'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Description"'
          tf.puts '  ITEM item1 0 8 UINT'
          tf.close
          @pc.process_file(tf.path, "TGT1")
          expect(@pc.warnings).to include("Telemetry packet TGT1 PKT1 has no ID_ITEMS and will match all buffers")
          tf.unlink
        end

        it "warns for command packet with no ID items" do
          tf = Tempfile.new('unittest')
          tf.puts 'COMMAND tgt1 pkt1 LITTLE_ENDIAN "Description"'
          tf.puts '  PARAMETER item1 0 8 UINT 0 255 0'
          tf.close
          @pc.process_file(tf.path, "TGT1")
          expect(@pc.warnings).to include("Command packet TGT1 PKT1 has no ID_ITEMS and will match all buffers")
          tf.unlink
        end

        it "does not warn for packets with ID items" do
          tf = Tempfile.new('unittest')
          tf.puts 'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Description"'
          tf.puts '  APPEND_ID_ITEM item1 8 UINT 1'
          tf.close
          @pc.process_file(tf.path, "TGT1")
          expect(@pc.warnings.select { |w| w.include?("no ID_ITEMS") }).to be_empty
          tf.unlink
        end

        it "does not warn for virtual packets" do
          tf = Tempfile.new('unittest')
          tf.puts 'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Description"'
          tf.puts '  VIRTUAL'
          tf.puts '  ITEM item1 0 8 UINT'
          tf.close
          @pc.process_file(tf.path, "TGT1")
          expect(@pc.warnings.select { |w| w.include?("no ID_ITEMS") }).to be_empty
          tf.unlink
        end

        it "does not warn for disabled packets" do
          tf = Tempfile.new('unittest')
          tf.puts 'COMMAND tgt1 pkt1 LITTLE_ENDIAN "Description"'
          tf.puts '  DISABLED'
          tf.puts '  PARAMETER item1 0 8 UINT 0 255 0'
          tf.close
          @pc.process_file(tf.path, "TGT1")
          expect(@pc.warnings.select { |w| w.include?("no ID_ITEMS") }).to be_empty
          tf.unlink
        end

        it "does not warn for catchall packets" do
          tf = Tempfile.new('unittest')
          tf.puts 'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Description"'
          tf.puts '  CATCHALL'
          tf.puts '  ITEM item1 0 8 UINT'
          tf.close
          @pc.process_file(tf.path, "TGT1")
          expect(@pc.warnings.select { |w| w.include?("no ID_ITEMS") }).to be_empty
          tf.unlink
        end
      end

      context "with ACCESSOR" do
        it "sets the accessor for the packet" do
          tf = Tempfile.new('unittest')
          tf.puts 'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Description"'
          tf.puts 'ACCESSOR XmlAccessor'
          tf.puts 'COMMAND tgt2 pkt1 LITTLE_ENDIAN "Description"'
          tf.puts 'ACCESSOR CborAccessor'
          tf.close
          @pc.process_file(tf.path, "SYSTEM")
          expect(@pc.telemetry["TGT1"]["PKT1"].accessor.class).to be OpenC3::XmlAccessor
          expect(@pc.commands["TGT2"]["PKT1"].accessor.class).to be OpenC3::CborAccessor
          tf.unlink
        end
      end

      context "with RESPONSE" do
        it "only applies to commands" do
          tf = Tempfile.new('unittest')
          tf.puts('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"')
          tf.puts("  ITEM item1 0 8 UINT")
          tf.puts("  RESPONSE TGT1 PKT1")
          tf.close
          expect { @pc.process_file(tf.path, "TGT") }.to raise_error(/RESPONSE only applies to command packets/)
          tf.unlink
        end

        it "requires two params" do
          tf = Tempfile.new('unittest')
          tf.puts('COMMAND tgt1 pkt1 LITTLE_ENDIAN "Packet"')
          tf.puts("  RESPONSE TGT1")
          tf.close
          expect { @pc.process_file(tf.path, "TGT") }.to raise_error(/Not enough parameters for RESPONSE/)
          tf.unlink
        end

        it "can't have extra params" do
          tf = Tempfile.new('unittest')
          tf.puts('COMMAND tgt1 pkt1 LITTLE_ENDIAN "Packet"')
          tf.puts("  RESPONSE TGT1 PKT1 ITEM1")
          tf.close
          expect { @pc.process_file(tf.path, "TGT") }.to raise_error(/Too many parameters for RESPONSE/)
          tf.unlink
        end

        it "sets the packet response" do
          tf = Tempfile.new('unittest')
          tf.puts('COMMAND tgt1 pkt1 LITTLE_ENDIAN "Packet"')
          tf.puts("  RESPONSE TGT2 PKT2")
          tf.close
          @pc.process_file(tf.path, "TGT1")
          expect(@pc.commands["TGT1"]["PKT1"].response).to eql ["TGT2", "PKT2"]
          expect(@pc.commands["TGT1"]["PKT1"].error_response).to be_nil
          tf.unlink
        end
      end

      context "with ERROR_RESPONSE" do
        it "only applies to commands" do
          tf = Tempfile.new('unittest')
          tf.puts('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"')
          tf.puts("  ITEM item1 0 8 UINT")
          tf.puts("  ERROR_RESPONSE TGT1 PKT1")
          tf.close
          expect { @pc.process_file(tf.path, "TGT") }.to raise_error(/ERROR_RESPONSE only applies to command packets/)
          tf.unlink
        end

        it "requires two params" do
          tf = Tempfile.new('unittest')
          tf.puts('COMMAND tgt1 pkt1 LITTLE_ENDIAN "Packet"')
          tf.puts("  ERROR_RESPONSE TGT1")
          tf.close
          expect { @pc.process_file(tf.path, "TGT") }.to raise_error(/Not enough parameters for ERROR_RESPONSE/)
          tf.unlink
        end

        it "can't have extra params" do
          tf = Tempfile.new('unittest')
          tf.puts('COMMAND tgt1 pkt1 LITTLE_ENDIAN "Packet"')
          tf.puts("  ERROR_RESPONSE TGT1 PKT1 ITEM1")
          tf.close
          expect { @pc.process_file(tf.path, "TGT") }.to raise_error(/Too many parameters for ERROR_RESPONSE/)
          tf.unlink
        end

        it "sets the packet error response" do
          tf = Tempfile.new('unittest')
          tf.puts('COMMAND tgt1 pkt1 LITTLE_ENDIAN "Packet"')
          tf.puts("  ERROR_RESPONSE TGT2 PKT2")
          tf.close
          @pc.process_file(tf.path, "TGT1")
          expect(@pc.commands["TGT1"]["PKT1"].error_response).to eql ["TGT2", "PKT2"]
          expect(@pc.commands["TGT1"]["PKT1"].response).to be_nil
          tf.unlink
        end
      end

      context "with SCREEN" do
        it "only applies to commands" do
          tf = Tempfile.new('unittest')
          tf.puts('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"')
          tf.puts("  ITEM item1 0 8 UINT")
          tf.puts("  SCREEN TGT1 SCREEN")
          tf.close
          expect { @pc.process_file(tf.path, "TGT") }.to raise_error(/SCREEN only applies to command packets/)
          tf.unlink
        end

        it "requires two params" do
          tf = Tempfile.new('unittest')
          tf.puts('COMMAND tgt1 pkt1 LITTLE_ENDIAN "Packet"')
          tf.puts("  SCREEN TGT1")
          tf.close
          expect { @pc.process_file(tf.path, "TGT") }.to raise_error(/Not enough parameters for SCREEN/)
          tf.unlink
        end

        it "can't have extra params" do
          tf = Tempfile.new('unittest')
          tf.puts('COMMAND tgt1 pkt1 LITTLE_ENDIAN "Packet"')
          tf.puts("  SCREEN TGT1 SCREEN ANOTHER")
          tf.close
          expect { @pc.process_file(tf.path, "TGT") }.to raise_error(/Too many parameters for SCREEN/)
          tf.unlink
        end

        it "sets the command screen" do
          tf = Tempfile.new('unittest')
          tf.puts('COMMAND tgt1 pkt1 LITTLE_ENDIAN "Packet"')
          tf.puts("  SCREEN TGT1 SCREEN")
          tf.close
          @pc.process_file(tf.path, "TGT1")
          expect(@pc.commands["TGT1"]["PKT1"].screen).to eql ["TGT1", "SCREEN"]
          tf.unlink
        end
      end

      context "with RELATED_ITEM" do
        it "only applies to commands" do
          tf = Tempfile.new('unittest')
          tf.puts('TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"')
          tf.puts("  ITEM item1 0 8 UINT")
          tf.puts("  RELATED_ITEM TGT1 PKT1 ITEM1")
          tf.close
          expect { @pc.process_file(tf.path, "TGT") }.to raise_error(/RELATED_ITEM only applies to command packets/)
          tf.unlink
        end

        it "requires three params" do
          tf = Tempfile.new('unittest')
          tf.puts('COMMAND tgt1 pkt1 LITTLE_ENDIAN "Packet"')
          tf.puts("  RELATED_ITEM TGT1")
          tf.close
          expect { @pc.process_file(tf.path, "TGT") }.to raise_error(/Not enough parameters for RELATED_ITEM/)
          tf.unlink

          tf = Tempfile.new('unittest')
          tf.puts('COMMAND tgt1 pkt1 LITTLE_ENDIAN "Packet"')
          tf.puts("  RELATED_ITEM TGT1 PKT1")
          tf.close
          expect { @pc.process_file(tf.path, "TGT") }.to raise_error(/Not enough parameters for RELATED_ITEM/)
          tf.unlink
        end

        it "can't have extra params" do
          tf = Tempfile.new('unittest')
          tf.puts('COMMAND tgt1 pkt1 LITTLE_ENDIAN "Packet"')
          tf.puts("  RELATED_ITEM TGT1 PKT1 ITEM1 ITEM2")
          tf.close
          expect { @pc.process_file(tf.path, "TGT") }.to raise_error(/Too many parameters for RELATED_ITEM/)
          tf.unlink
        end

        it "sets the related items" do
          tf = Tempfile.new('unittest')
          tf.puts('COMMAND tgt1 pkt1 LITTLE_ENDIAN "Packet"')
          tf.puts("  RELATED_ITEM TGT1 PKT1 ITEM1")
          tf.puts("  RELATED_ITEM TGT2 PKT2 ITEM2")
          tf.close
          @pc.process_file(tf.path, "TGT1")
          expect(@pc.commands["TGT1"]["PKT1"].related_items).to eql [["TGT1", "PKT1", "ITEM1"], ["TGT2", "PKT2", "ITEM2"]]
          tf.unlink
        end
      end

      context "with TEMPLATE" do
        it "sets the template" do
          tf = Tempfile.new('unittest')
          tf.puts 'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Description"'
          tf.puts 'TEMPLATE "This is a template"'
          tf.puts 'COMMAND tgt2 pkt1 LITTLE_ENDIAN "Description"'
          tf.puts 'TEMPLATE "Another Template"'
          tf.close
          @pc.process_file(tf.path, "SYSTEM")
          expect(@pc.telemetry["TGT1"]["PKT1"].template).to eq "This is a template"
          expect(@pc.commands["TGT2"]["PKT1"].template).to eq "Another Template"
          tf.unlink
        end
      end

      context "with TEMPLATE_FILE" do
        it "sets the template via file" do
          tf = Tempfile.new('unittest')
          filename = "datafile2.txt"
          File.open(File.dirname(tf.path) + '/' + filename, 'wb') do |file|
            file.write("relative file")
          end
          subdir = File.join(File.dirname(tf.path), 'templates')
          FileUtils.mkdir_p(subdir)
          File.open(File.join(subdir, 'datafile3.txt'), 'wb') do |file|
            file.write("subdir file")
          end
          tf.puts 'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Description"'
          tf.puts "TEMPLATE_FILE templates/datafile3.txt"
          tf.puts 'COMMAND tgt2 pkt1 LITTLE_ENDIAN "Description"'
          tf.puts "TEMPLATE_FILE #{filename}"
          tf.close
          @pc.process_file(tf.path, "SYSTEM")
          expect(@pc.telemetry["TGT1"]["PKT1"].template).to eq "subdir file"
          expect(@pc.commands["TGT2"]["PKT1"].template).to eq "relative file"
          File.delete(File.dirname(tf.path) + '/' + filename)
          FileUtils.rm_rf(subdir)
          tf.unlink
        end

        it "rejects absolute template paths" do
          data_file = Tempfile.new('unittest')
          data_file.write("File data")
          data_file.close
          tf = Tempfile.new('unittest')
          tf.puts 'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Description"'
          tf.puts "TEMPLATE_FILE #{data_file.path}"
          tf.close
          expect { @pc.process_file(tf.path, "SYSTEM") }.to raise_error(ConfigParser::Error, /Absolute paths are not allowed/)
          data_file.unlink
          tf.unlink
        end

        it "rejects template paths which traverse out of the config directory" do
          tf = Tempfile.new('unittest')
          tf.puts 'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Description"'
          tf.puts "TEMPLATE_FILE ../../../../etc/passwd"
          tf.close
          expect { @pc.process_file(tf.path, "SYSTEM") }.to raise_error(ConfigParser::Error, /Path traversal is not allowed/)
          tf.unlink
        end
      end

      context "with HAZARDOUS" do
        it "marks the packet as hazardous" do
          tf = Tempfile.new('unittest')
          tf.puts 'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Description"'
          tf.puts 'HAZARDOUS'
          tf.puts 'TELEMETRY tgt1 pkt2 LITTLE_ENDIAN "Description"'
          tf.puts 'COMMAND tgt2 pkt1 LITTLE_ENDIAN "Description"'
          tf.puts 'HAZARDOUS'
          tf.puts 'COMMAND tgt2 pkt2 LITTLE_ENDIAN "Description"'
          tf.close
          @pc.process_file(tf.path, "SYSTEM")
          expect(@pc.telemetry["TGT1"]["PKT1"].hazardous).to be true
          expect(@pc.telemetry["TGT1"]["PKT2"].hazardous).to be false
          expect(@pc.commands["TGT2"]["PKT1"].hazardous).to be true
          expect(@pc.commands["TGT2"]["PKT2"].hazardous).to be false
          tf.unlink
        end

        it "takes a description" do
          tf = Tempfile.new('unittest')
          tf.puts 'COMMAND tgt1 pkt1 LITTLE_ENDIAN "Description"'
          tf.puts 'HAZARDOUS "Hazardous description"'
          tf.close
          @pc.process_file(tf.path, "TGT1")
          expect(@pc.commands["TGT1"]["PKT1"].hazardous).to be true
          expect(@pc.commands["TGT1"]["PKT1"].hazardous_description).to eql "Hazardous description"
          tf.unlink
        end
      end

      context "with READ_CONVERSION and WRITE_CONVERSION", no_ext: true do
        it "complains about missing conversion file" do
          filename = File.join(File.dirname(__FILE__), "../test_only.rb")
          File.delete(filename) if File.exist?(filename)
          @pc = PacketConfig.new

          tf = Tempfile.new('unittest')
          tf.puts 'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"'
          tf.puts '  ITEM item1 0 16 INT "Integer Item"'
          tf.puts '  READ_CONVERSION test_only.rb'
          tf.close
          expect { @pc.process_file(tf.path, "TGT1") }.to raise_error(/Unable to require test_only.rb due to cannot load such file -- test_only.rb. Ensure test_only.rb is in the OpenC3 lib directory./)
          tf.unlink

          tf = Tempfile.new('unittest')
          tf.puts 'COMMAND tgt1 pkt1 LITTLE_ENDIAN "Packet"'
          tf.puts '  PARAMETER item1 0 16 INT 0 0 0'
          tf.puts '  WRITE_CONVERSION test_only.rb'
          tf.close
          expect { @pc.process_file(tf.path, "TGT1") }.to raise_error(/Unable to require test_only.rb due to cannot load such file -- test_only.rb. Ensure test_only.rb is in the OpenC3 lib directory./)
          tf.unlink
        end

        it "complains about a non OpenC3::Conversion class" do
          filename = File.join(File.dirname(__FILE__), "../conversion1.rb")
          File.open(filename, 'w') do |file|
            file.puts "class Conversion1"
            file.puts "  def call(value,packet,buffer)"
            file.puts "  end"
            file.puts "end"
          end
          load 'conversion1.rb'
          File.delete(filename) if File.exist?(filename)

          tf = Tempfile.new('unittest')
          tf.puts 'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"'
          tf.puts '  ITEM item1 0 16 INT "Integer Item"'
          tf.puts '  READ_CONVERSION conversion1.rb'
          tf.close
          expect { @pc.process_file(tf.path, "TGT1") }.to raise_error(ConfigParser::Error, /read_conversion must be a OpenC3::Conversion but is a Conversion1/)
          tf.unlink

          tf = Tempfile.new('unittest')
          tf.puts 'COMMAND tgt1 pkt1 LITTLE_ENDIAN "Packet"'
          tf.puts '  PARAMETER item1 0 16 INT 0 0 0'
          tf.puts '  WRITE_CONVERSION conversion1.rb'
          tf.close
          expect { @pc.process_file(tf.path, "TGT1") }.to raise_error(ConfigParser::Error, /write_conversion must be a OpenC3::Conversion but is a Conversion1/)
          tf.unlink
        end

        it "parses the conversion" do
          filename = File.join(File.dirname(__FILE__), "../conversion2.rb")
          File.open(filename, 'w') do |file|
            file.puts "require 'openc3/conversions/conversion'"
            file.puts "class Conversion2 < OpenC3::Conversion"
            file.puts "  def call(value,packet,buffer)"
            file.puts "    value * 2"
            file.puts "  end"
            file.puts "end"
          end
          load 'conversion2.rb'

          tf = Tempfile.new('unittest')
          tf.puts 'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"'
          tf.puts '  ITEM item1 0 16 INT "Integer Item"'
          tf.puts '  READ_CONVERSION conversion2.rb'
          tf.close
          @pc.process_file(tf.path, "TGT1")
          @pc.telemetry["TGT1"]["PKT1"].buffer = "\x01\x00"
          expect(@pc.telemetry["TGT1"]["PKT1"].read("ITEM1")).to eql 2
          tf.unlink

          tf = Tempfile.new('unittest')
          tf.puts 'COMMAND tgt1 pkt1 LITTLE_ENDIAN "Packet"'
          tf.puts '  PARAMETER item1 0 16 INT 0 0 0'
          tf.puts '  WRITE_CONVERSION conversion2.rb'
          tf.close
          @pc.process_file(tf.path, "TGT1")
          @pc.commands["TGT1"]["PKT1"].write("ITEM1", 3)
          expect(@pc.commands["TGT1"]["PKT1"].read("ITEM1")).to eql 6
          tf.unlink

          File.delete(filename) if File.exist?(filename)
        end
      end

      context "with POLY_READ_CONVERSION and POLY_WRITE_CONVERSION" do
        it "performs a polynomial conversion" do
          tf = Tempfile.new('unittest')
          tf.puts 'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"'
          tf.puts '  ITEM item1 0 16 INT "Integer Item"'
          tf.puts '  POLY_READ_CONVERSION 5 2'
          tf.close
          @pc.process_file(tf.path, "TGT1")
          @pc.telemetry["TGT1"]["PKT1"].buffer = "\x01\x00"
          expect(@pc.telemetry["TGT1"]["PKT1"].read("ITEM1")).to eql 7.0
          tf.unlink

          tf = Tempfile.new('unittest')
          tf.puts 'COMMAND tgt1 pkt1 LITTLE_ENDIAN "Packet"'
          tf.puts '  PARAMETER item1 0 16 INT 0 0 0'
          tf.puts '  POLY_WRITE_CONVERSION 5 2'
          tf.close
          @pc.process_file(tf.path, "TGT1")
          @pc.commands["TGT1"]["PKT1"].write("ITEM1", 3)
          expect(@pc.commands["TGT1"]["PKT1"].read("ITEM1")).to eql 11
          tf.unlink
        end
      end

      context "with SEG_POLY_READ_CONVERSION and SEG_POLY_WRITE_CONVERSION" do
        it "performs a segmented polynomial conversion" do
          tf = Tempfile.new('unittest')
          tf.puts 'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"'
          tf.puts '  ITEM item1 0 16 INT "Integer Item"'
          tf.puts '  SEG_POLY_READ_CONVERSION 0 1 2'
          tf.puts '  SEG_POLY_READ_CONVERSION 5 2 3'
          tf.close
          @pc.process_file(tf.path, "TGT1")
          @pc.telemetry["TGT1"]["PKT1"].buffer = "\x01\x00"
          expect(@pc.telemetry["TGT1"]["PKT1"].read("ITEM1")).to eql 3.0
          @pc.telemetry["TGT1"]["PKT1"].buffer = "\x05\x00"
          expect(@pc.telemetry["TGT1"]["PKT1"].read("ITEM1")).to eql 17.0
          tf.unlink

          tf = Tempfile.new('unittest')
          tf.puts 'COMMAND tgt1 pkt1 LITTLE_ENDIAN "Packet"'
          tf.puts '  PARAMETER item1 0 16 INT 0 0 0'
          tf.puts '  SEG_POLY_WRITE_CONVERSION 0 1 2'
          tf.puts '  SEG_POLY_WRITE_CONVERSION 5 2 3'
          tf.close
          @pc.process_file(tf.path, "TGT1")
          @pc.commands["TGT1"]["PKT1"].write("ITEM1", 1)
          expect(@pc.commands["TGT1"]["PKT1"].read("ITEM1")).to eql 3
          @pc.commands["TGT1"]["PKT1"].write("ITEM1", 5)
          expect(@pc.commands["TGT1"]["PKT1"].read("ITEM1")).to eql 17
          tf.unlink
        end
      end

      context "with GENERIC_READ_CONVERSION and GENERIC_WRITE_CONVERSION" do
        it "processes a generic conversion" do
          tf = Tempfile.new('unittest')
          tf.puts 'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"'
          tf.puts '  APPEND_ITEM item1 16 UINT "Item"'
          tf.puts '    GENERIC_WRITE_CONVERSION_START'
          tf.puts '      2.0 * value'
          tf.puts '    GENERIC_WRITE_CONVERSION_END'
          tf.puts '  APPEND_ITEM item2 8 UINT "Item"'
          tf.puts '    GENERIC_READ_CONVERSION_START'
          tf.puts '      "Number #{value}"'
          tf.puts '    GENERIC_READ_CONVERSION_END'
          tf.close
          @pc.process_file(tf.path, "TGT1")
          pkt = @pc.telemetry["TGT1"]["PKT1"]
          pkt.enable_method_missing
          pkt.item1 = 2
          expect(pkt.item1).to eql 4
          expect(pkt.item2).to eql "Number 0"
          tf.unlink
        end

        it "processes a generic conversion with a defined type" do
          tf = Tempfile.new('unittest')
          tf.puts 'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"'
          tf.puts '  APPEND_ITEM item1 16 UINT "Item"'
          tf.puts '    GENERIC_WRITE_CONVERSION_START UINT 8'
          tf.puts '      2.0 * value'
          tf.puts '    GENERIC_WRITE_CONVERSION_END'
          tf.puts '  APPEND_ITEM item2 64 FLOAT "Item"'
          tf.puts '    GENERIC_READ_CONVERSION_START FLOAT 32'
          tf.puts '      2.0 * value'
          tf.puts '    GENERIC_READ_CONVERSION_END'
          tf.close
          @pc.process_file(tf.path, "TGT1")
          pkt = @pc.telemetry["TGT1"]["PKT1"]
          pkt.enable_method_missing
          pkt.item1 = 400
          expect(pkt.item1).to eql 800
          pkt.item2 = 400
          expect(pkt.item2).to eql 800.0
          tf.unlink
        end
      end

      context "with LIMITS" do
        it "ensures limits sets have unique names" do
          tf = Tempfile.new('unittest')
          tf.puts 'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"'
          tf.puts '  APPEND_ITEM item1 16 UINT "Item"'
          tf.puts '    LIMITS DEFAULT 1 ENABLED 1 2 6 7'
          tf.puts '    LIMITS TVAC 1 ENABLED 1 2 6 7'
          tf.puts '    LIMITS DEFAULT 1 ENABLED 8 9 12 13'
          tf.close
          @pc.process_file(tf.path, "TGT1")
          item = @pc.telemetry["TGT1"]["PKT1"].items["ITEM1"]
          expect(item.limits.values.length).to eql 2
          # Verify the last defined DEFAULT limits wins
          @pc.telemetry["TGT1"]["PKT1"].buffer = "\x04\x00"
          @pc.telemetry["TGT1"]["PKT1"].enable_limits("ITEM1")
          @pc.telemetry["TGT1"]["PKT1"].check_limits
          expect(item.limits.state).to eql :RED_LOW
          tf.unlink
        end
      end

      context "with UNITS" do
        it "apply units when read :WITH_UNITS" do
          tf = Tempfile.new('unittest')
          tf.puts 'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"'
          tf.puts '  ITEM item1 0 8 UINT'
          tf.puts '    UNITS Volts V'
          tf.close
          @pc.process_file(tf.path, "TGT1")
          expect(@pc.telemetry["TGT1"]["PKT1"].read("ITEM1", :WITH_UNITS)).to eql "0 V"
          tf.unlink
        end
      end

      context "with KEY" do
        it "saves key" do
          tf = Tempfile.new('unittest')
          tf.puts 'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"'
          tf.puts '  ITEM item1 0 8 UINT'
          tf.puts '    KEY mykey'
          tf.close
          @pc.process_file(tf.path, "TGT1")
          expect(@pc.telemetry["TGT1"]["PKT1"].get_item("ITEM1").key).to eql "mykey"
          tf.unlink
        end
      end

      context "with META" do
        it "saves metadata for items" do
          tf = Tempfile.new('unittest')
          tf.puts 'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"'
          tf.puts '  ITEM item1 0 8 UINT'
          tf.puts '    META TYPE "unsigned int"'
          tf.puts '    META OTHER'
          tf.close
          @pc.process_file(tf.path, "TGT1")
          expect(@pc.telemetry["TGT1"]["PKT1"].get_item('item1').meta['TYPE']).to eql ['unsigned int']
          expect(@pc.telemetry["TGT1"]["PKT1"].get_item('item1').meta['OTHER']).to eql []
          tf.unlink
        end
      end

      context "with OVERFLOW" do
        it "sets the overflow type for items" do
          tf = Tempfile.new('unittest')
          tf.puts 'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"'
          tf.puts '  ITEM item1 0 8 UINT'
          tf.puts '    OVERFLOW TRUNCATE'
          tf.puts '  ITEM item2 8 8 UINT'
          tf.puts '    OVERFLOW SATURATE'
          tf.puts '  ITEM item3 16 8 UINT'
          tf.puts '    OVERFLOW ERROR'
          tf.puts '  ITEM item4 24 8 INT'
          tf.puts '    OVERFLOW ERROR_ALLOW_HEX'
          tf.close
          @pc.process_file(tf.path, "TGT1")
          expect(@pc.telemetry["TGT1"]["PKT1"].get_item('item1').overflow).to eql :TRUNCATE
          expect(@pc.telemetry["TGT1"]["PKT1"].get_item('item2').overflow).to eql :SATURATE
          expect(@pc.telemetry["TGT1"]["PKT1"].get_item('item3').overflow).to eql :ERROR
          expect(@pc.telemetry["TGT1"]["PKT1"].get_item('item4').overflow).to eql :ERROR_ALLOW_HEX
          tf.unlink
        end
      end

      context "with VARIABLE_BIT_SIZE" do
        it "sets the variable bit size variables" do
          tf = Tempfile.new('unittest')
          tf.puts 'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"'
          tf.puts '  ITEM item1 0 8 UINT'
          tf.puts '    VARIABLE_BIT_SIZE LEN 16 8'
          tf.close
          @pc.process_file(tf.path, "TGT1")
          vbs = {"length_item_name"=>"LEN", "length_bits_per_count"=>16, "length_value_bit_offset"=>8}
          expect(@pc.telemetry["TGT1"]["PKT1"].get_item('item1').variable_bit_size).to eql vbs
          tf.unlink
        end
      end

      context "with OVERLAP" do
        it "allows item overlap" do
          tf = Tempfile.new('unittest')
          tf.puts 'TELEMETRY tgt1 pkt2 LITTLE_ENDIAN "Packet"'
          tf.puts "  ITEM item1 0 8 UINT"
          tf.puts "    OVERLAP"
          tf.puts "  ITEM item2 0 2 UINT"
          tf.puts "    OVERLAP"
          tf.close
          @pc.process_file(tf.path, "TGT1")
          puts @pc.warnings
          expect(@pc.warnings.select { |w| w.include?("overlap") }).to be_empty
          tf.unlink

          tf = Tempfile.new('unittest')
          tf.puts 'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"'
          tf.puts "  ITEM item1 0 8 UINT"
          tf.puts "  ITEM item2 0 2 UINT"
          tf.close
          @pc.process_file(tf.path, "TGT1")
          expect(@pc.warnings).to include("Bit definition overlap at bit offset 0 for packet TGT1 PKT1 items ITEM2 and ITEM1")
          tf.unlink
        end
      end

      context "with REQUIRED" do
        it "only applies to a command parameter" do
          tf = Tempfile.new('unittest')
          tf.puts 'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"'
          tf.puts '  ITEM item1 0 8 UINT'
          tf.puts '    REQUIRED'
          tf.close
          expect { @pc.process_file(tf.path, "TGT1") }.to raise_error(ConfigParser::Error, /REQUIRED only applies to command parameters/)
          tf.unlink

          tf = Tempfile.new('unittest')
          tf.puts 'COMMAND tgt1 pkt1 LITTLE_ENDIAN "Packet"'
          tf.puts '  REQUIRED'
          tf.close
          expect { @pc.process_file(tf.path, "TGT1") }.to raise_error(ConfigParser::Error, /No current item for REQUIRED/)
          tf.unlink
        end

        it "marks a command parameter as required" do
          tf = Tempfile.new('unittest')
          tf.puts 'COMMAND tgt1 pkt1 LITTLE_ENDIAN "Packet"'
          tf.puts '  PARAMETER item1 0 8 UINT 0 1 1'
          tf.puts '    REQUIRED'
          tf.puts '  PARAMETER item2 0 8 UINT 0 1 1'
          tf.close
          @pc.process_file(tf.path, "TGT1")
          expect(@pc.commands["TGT1"]["PKT1"].items["ITEM1"].required).to be true
          expect(@pc.commands["TGT1"]["PKT1"].items["ITEM2"].required).to be false
          tf.unlink
        end
      end

      context "with MINIMUM_VALUE, MAXIMUM_VALUE, DEFAULT_VALUE" do
        it "complains if used on telemetry items" do
          tf = Tempfile.new('unittest')
          tf.puts 'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"'
          tf.puts '  APPEND_ITEM item1 16 UINT'
          tf.puts '    MINIMUM_VALUE 1'
          tf.close
          expect { @pc.process_file(tf.path, "TGT1") }.to raise_error(ConfigParser::Error, /MINIMUM_VALUE only applies to command parameters/)
          tf.unlink

          tf = Tempfile.new('unittest')
          tf.puts 'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"'
          tf.puts '  APPEND_ITEM item1 16 UINT'
          tf.puts '    MAXIMUM_VALUE 3'
          tf.close
          expect { @pc.process_file(tf.path, "TGT1") }.to raise_error(ConfigParser::Error, /MAXIMUM_VALUE only applies to command parameters/)
          tf.unlink
        end

        it "allows overriding the defined value" do
          tf = Tempfile.new('unittest')
          tf.puts 'COMMAND tgt1 pkt1 LITTLE_ENDIAN "Packet"'
          tf.puts '  APPEND_PARAMETER item1 16 UINT 0 1 1'
          tf.puts '  APPEND_PARAMETER item2 16 STRING "HI"'
          tf.close
          @pc.process_file(tf.path, "TGT1")
          @pc.commands["TGT1"]["PKT1"].restore_defaults
          expect(@pc.commands["TGT1"]["PKT1"].read("ITEM1")).to eql 1
          expect(@pc.commands["TGT1"]["PKT1"].items["ITEM1"].range).to eql(0..1)
          expect(@pc.commands["TGT1"]["PKT1"].read("ITEM2")).to eql "HI"
          tf.unlink

          # Now override the values from above
          tf = Tempfile.new('unittest')
          tf.puts 'SELECT_COMMAND tgt1 pkt1'
          tf.puts 'SELECT_PARAMETER item1'
          tf.puts '  MINIMUM_VALUE 1'
          tf.puts '  MAXIMUM_VALUE 3'
          tf.puts '  DEFAULT_VALUE 2'
          tf.puts 'SELECT_PARAMETER item2'
          tf.puts '  DEFAULT_VALUE "NO"'
          tf.close
          @pc.process_file(tf.path, "TGT1")
          @pc.commands["TGT1"]["PKT1"].restore_defaults
          expect(@pc.commands["TGT1"]["PKT1"].read("ITEM1")).to eql 2
          expect(@pc.commands["TGT1"]["PKT1"].items["ITEM1"].range).to eql(1..3)
          expect(@pc.commands["TGT1"]["PKT1"].read("ITEM2")).to eql "NO"
          tf.unlink
        end

        it "supports hex values in min max default" do
          # Test basic hex values with lowercase 0x
          tf = Tempfile.new('unittest')
          tf.puts 'COMMAND tgt1 pkt1 LITTLE_ENDIAN "Packet"'
          tf.puts '  APPEND_PARAMETER item1 16 UINT 0 65535 0'
          tf.puts '  MINIMUM_VALUE 0x10'
          tf.puts '  MAXIMUM_VALUE 0xff'
          tf.puts '  DEFAULT_VALUE 0x80'
          tf.close
          @pc.process_file(tf.path, "TGT1")
          @pc.commands["TGT1"]["PKT1"].restore_defaults
          expect(@pc.commands["TGT1"]["PKT1"].items["ITEM1"].range.first).to eql 0x10
          expect(@pc.commands["TGT1"]["PKT1"].items["ITEM1"].range.last).to eql 0xFF
          expect(@pc.commands["TGT1"]["PKT1"].read("ITEM1")).to eql 0x80
          tf.unlink

          # Test uppercase 0X notation
          tf = Tempfile.new('unittest')
          tf.puts 'COMMAND tgt1 pkt1 LITTLE_ENDIAN "Packet"'
          tf.puts '  APPEND_PARAMETER item1 32 UINT 0 4294967295 0'
          tf.puts '  MINIMUM_VALUE 0X100'
          tf.puts '  MAXIMUM_VALUE 0XFFFF'
          tf.puts '  DEFAULT_VALUE 0X1000'
          tf.close
          @pc.process_file(tf.path, "TGT1")
          @pc.commands["TGT1"]["PKT1"].restore_defaults
          expect(@pc.commands["TGT1"]["PKT1"].items["ITEM1"].range.first).to eql 0x100
          expect(@pc.commands["TGT1"]["PKT1"].items["ITEM1"].range.last).to eql 0xFFFF
          expect(@pc.commands["TGT1"]["PKT1"].read("ITEM1")).to eql 0x1000
          tf.unlink

          # Test mixed case hex digits
          tf = Tempfile.new('unittest')
          tf.puts 'COMMAND tgt1 pkt1 LITTLE_ENDIAN "Packet"'
          tf.puts '  APPEND_PARAMETER item1 32 UINT 0 4294967295 0'
          tf.puts '  MINIMUM_VALUE 0xAbC'
          tf.puts '  MAXIMUM_VALUE 0xDeAdBeEf'
          tf.puts '  DEFAULT_VALUE 0xCaFeBaBe'
          tf.close
          @pc.process_file(tf.path, "TGT1")
          @pc.commands["TGT1"]["PKT1"].restore_defaults
          expect(@pc.commands["TGT1"]["PKT1"].items["ITEM1"].range.first).to eql 0xABC
          expect(@pc.commands["TGT1"]["PKT1"].items["ITEM1"].range.last).to eql 0xDEADBEEF
          expect(@pc.commands["TGT1"]["PKT1"].read("ITEM1")).to eql 0xCAFEBABE
          tf.unlink

          # Test hex with SELECT_PARAMETER
          tf = Tempfile.new('unittest')
          tf.puts 'COMMAND tgt1 pkt1 LITTLE_ENDIAN "Packet"'
          tf.puts '  APPEND_PARAMETER item1 8 UINT 0 255 0'
          tf.close
          @pc.process_file(tf.path, "TGT1")
          tf.unlink

          # Override with hex values
          tf = Tempfile.new('unittest')
          tf.puts 'SELECT_COMMAND tgt1 pkt1'
          tf.puts 'SELECT_PARAMETER item1'
          tf.puts '  MINIMUM_VALUE 0x01'
          tf.puts '  MAXIMUM_VALUE 0xFE'
          tf.puts '  DEFAULT_VALUE 0x7F'
          tf.close
          @pc.process_file(tf.path, "TGT1")
          @pc.commands["TGT1"]["PKT1"].restore_defaults
          expect(@pc.commands["TGT1"]["PKT1"].items["ITEM1"].range.first).to eql 0x01
          expect(@pc.commands["TGT1"]["PKT1"].items["ITEM1"].range.last).to eql 0xFE
          expect(@pc.commands["TGT1"]["PKT1"].read("ITEM1")).to eql 0x7F
          tf.unlink

          # Test single digit hex
          tf = Tempfile.new('unittest')
          tf.puts 'COMMAND tgt1 pkt1 LITTLE_ENDIAN "Packet"'
          tf.puts '  APPEND_PARAMETER item1 8 UINT 0 255 0'
          tf.puts '  MINIMUM_VALUE 0x0'
          tf.puts '  MAXIMUM_VALUE 0xF'
          tf.puts '  DEFAULT_VALUE 0xA'
          tf.close
          @pc.process_file(tf.path, "TGT1")
          @pc.commands["TGT1"]["PKT1"].restore_defaults
          expect(@pc.commands["TGT1"]["PKT1"].items["ITEM1"].range.first).to eql 0x0
          expect(@pc.commands["TGT1"]["PKT1"].items["ITEM1"].range.last).to eql 0xF
          expect(@pc.commands["TGT1"]["PKT1"].read("ITEM1")).to eql 0xA
          tf.unlink

          # Test hex values with INT type (signed)
          tf = Tempfile.new('unittest')
          tf.puts 'COMMAND tgt1 pkt1 LITTLE_ENDIAN "Packet"'
          tf.puts '  APPEND_PARAMETER item1 16 INT -32768 32767 0'
          tf.puts '  MINIMUM_VALUE 0x10'
          tf.puts '  MAXIMUM_VALUE 0x7FFF'
          tf.puts '  DEFAULT_VALUE 0x100'
          tf.close
          @pc.process_file(tf.path, "TGT1")
          @pc.commands["TGT1"]["PKT1"].restore_defaults
          expect(@pc.commands["TGT1"]["PKT1"].items["ITEM1"].range.first).to eql 0x10
          expect(@pc.commands["TGT1"]["PKT1"].items["ITEM1"].range.last).to eql 0x7FFF
          expect(@pc.commands["TGT1"]["PKT1"].read("ITEM1")).to eql 0x100
          tf.unlink
        end
      end

      context "with APPEND" do
        it "allows appending derived items" do
          tf = Tempfile.new('unittest')
          tf.puts 'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"'
          tf.puts '  APPEND_ITEM item1 0 DERIVED'
          tf.close
          @pc.process_file(tf.path, "TGT1")
          expect(@pc.telemetry["TGT1"]["PKT1"].items["ITEM1"].data_type).to be :DERIVED
          tf.unlink
        end
      end

      context "with IGNORE_OVERLAP" do
        it "detects overlapping items without IGNORE_OVERLAP" do
          tf = Tempfile.new('unittest')
          tf.puts 'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"'
          tf.puts '  ITEM item1 0 8 UINT'
          tf.puts '  ITEM item2 4 4 UINT'
          tf.close
          @pc.process_file(tf.path, "TGT1")
          expect(@pc.warnings).to include("Bit definition overlap at bit offset 4 for packet TGT1 PKT1 items ITEM2 and ITEM1")
          tf.unlink
        end

        it "ignores overlapping items with IGNORE_OVERLAP" do
          tf = Tempfile.new('unittest')
          tf.puts 'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"'
          tf.puts '  IGNORE_OVERLAP'
          tf.puts '  ITEM item1 0 8 UINT'
          tf.puts '  ITEM item2 4 4 UINT'
          tf.close
          @pc.process_file(tf.path, "TGT1")
          expect(@pc.warnings.select { |w| w.include?("overlap") }).to be_empty
          tf.unlink
        end
      end

      context "with SUBPACKET" do
        it "marks packet as subpacket" do
          tf = Tempfile.new('unittest')
          tf.puts 'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"'
          tf.puts '  SUBPACKET'
          tf.puts '  APPEND_ID_ITEM item1 8 UINT 1 "Item1"'
          tf.close
          @pc.process_file(tf.path, "TGT1")
          expect(@pc.telemetry["TGT1"]["PKT1"].subpacket).to be true
          tf.unlink
        end

        it "builds subpacket ID hash for telemetry" do
          tf = Tempfile.new('unittest')
          tf.puts 'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Normal Packet"'
          tf.puts '  APPEND_ID_ITEM item1 8 UINT 1 "Item1"'
          tf.puts 'TELEMETRY tgt1 sub1 LITTLE_ENDIAN "Subpacket 1"'
          tf.puts '  SUBPACKET'
          tf.puts '  APPEND_ID_ITEM item1 8 UINT 10 "Item1"'
          tf.puts 'TELEMETRY tgt1 sub2 LITTLE_ENDIAN "Subpacket 2"'
          tf.puts '  SUBPACKET'
          tf.puts '  APPEND_ID_ITEM item1 8 UINT 20 "Item1"'
          tf.close
          @pc.process_file(tf.path, "TGT1")
          expect(@pc.tlm_id_value_hash["TGT1"].keys).to eql([[1]])
          expect(@pc.tlm_subpacket_id_value_hash["TGT1"].keys).to contain_exactly([10], [20])
          expect(@pc.tlm_subpacket_id_value_hash["TGT1"][[10]].packet_name).to eql("SUB1")
          expect(@pc.tlm_subpacket_id_value_hash["TGT1"][[20]].packet_name).to eql("SUB2")
          tf.unlink
        end

        it "builds subpacket ID hash for commands" do
          tf = Tempfile.new('unittest')
          tf.puts 'COMMAND tgt1 pkt1 LITTLE_ENDIAN "Normal Command"'
          tf.puts '  APPEND_ID_PARAMETER item1 8 UINT 1 1 1 "Item1"'
          tf.puts 'COMMAND tgt1 sub1 LITTLE_ENDIAN "Subcommand 1"'
          tf.puts '  SUBPACKET'
          tf.puts '  APPEND_ID_PARAMETER item1 8 UINT 10 10 10 "Item1"'
          tf.puts 'COMMAND tgt1 sub2 LITTLE_ENDIAN "Subcommand 2"'
          tf.puts '  SUBPACKET'
          tf.puts '  APPEND_ID_PARAMETER item1 8 UINT 20 20 20 "Item1"'
          tf.close
          @pc.process_file(tf.path, "TGT1")
          expect(@pc.cmd_id_value_hash["TGT1"].keys).to eql([[1]])
          expect(@pc.cmd_subpacket_id_value_hash["TGT1"].keys).to contain_exactly([10], [20])
          expect(@pc.cmd_subpacket_id_value_hash["TGT1"][[10]].packet_name).to eql("SUB1")
          expect(@pc.cmd_subpacket_id_value_hash["TGT1"][[20]].packet_name).to eql("SUB2")
          tf.unlink
        end

        it "detects unique_id_mode for subpackets" do
          tf = Tempfile.new('unittest')
          tf.puts 'TELEMETRY tgt1 sub1 LITTLE_ENDIAN "Subpacket 1"'
          tf.puts '  SUBPACKET'
          tf.puts '  APPEND_ID_ITEM item1 8 UINT 10 "Item1"'
          tf.puts 'TELEMETRY tgt1 sub2 LITTLE_ENDIAN "Subpacket 2"'
          tf.puts '  SUBPACKET'
          tf.puts '  APPEND_ID_ITEM item1 16 UINT 20 "Item1"'
          tf.close
          @pc.process_file(tf.path, "TGT1")
          expect(@pc.tlm_subpacket_unique_id_mode["TGT1"]).to be true
          tf.unlink
        end

        # Packets with identical ID layouts but different accessors (e.g. CBOR + JSON)
        # must trigger unique_id_mode. Otherwise the hash-lookup path uses the first
        # packet's accessor for every incoming buffer, which fails when the buffer's
        # encoding differs from that accessor's expected format. See issue #3178.
        it "detects unique_id_mode when accessors differ within a target" do
          tf = Tempfile.new('unittest')
          tf.puts 'TELEMETRY tgt1 cbor_pkt BIG_ENDIAN "CBOR Packet"'
          tf.puts '  ACCESSOR CborAccessor'
          tf.puts '  APPEND_ID_ITEM id 16 UINT 100 "ID"'
          tf.puts '    KEY $.id'
          tf.puts 'TELEMETRY tgt1 json_pkt BIG_ENDIAN "JSON Packet"'
          tf.puts '  ACCESSOR JsonAccessor'
          tf.puts '  APPEND_ID_ITEM id 16 UINT 101 "ID"'
          tf.puts '    KEY $.id'
          tf.close
          @pc.process_file(tf.path, "TGT1")
          expect(@pc.tlm_unique_id_mode["TGT1"]).to be true
          tf.unlink
        end

        # With language='python', packet.accessor is a PythonProxy whose `class`
        # method returns a String (the python class name) rather than a Class
        # object. The id signature must use a method that works on both Class
        # and String — calling `.name` on a String raises NoMethodError.
        it "detects unique_id_mode when python accessors differ within a target" do
          tf = Tempfile.new('unittest')
          tf.puts 'TELEMETRY tgt1 cbor_pkt BIG_ENDIAN "CBOR Packet"'
          tf.puts '  ACCESSOR openc3.accessors.cbor_accessor.CborAccessor'
          tf.puts '  APPEND_ID_ITEM id 16 UINT 100 "ID"'
          tf.puts '    KEY $.id'
          tf.puts 'TELEMETRY tgt1 json_pkt BIG_ENDIAN "JSON Packet"'
          tf.puts '  ACCESSOR openc3.accessors.json_accessor.JsonAccessor'
          tf.puts '  APPEND_ID_ITEM id 16 UINT 101 "ID"'
          tf.puts '    KEY $.id'
          tf.close
          @pc.process_file(tf.path, "TGT1", 'python')
          expect(@pc.tlm_unique_id_mode["TGT1"]).to be true
          tf.unlink
        end

        # Same accessor class with different args (e.g. HttpAccessor wrapping
        # JsonAccessor vs CborAccessor) still decodes the buffer differently,
        # so unique_id_mode must trigger. Without args in the signature both
        # packets would look identical and the wrong accessor would be used
        # for any buffer that doesn't match the first-registered packet's body.
        it "detects unique_id_mode when accessor args differ within a target" do
          tf = Tempfile.new('unittest')
          tf.puts 'TELEMETRY tgt1 http_json BIG_ENDIAN "Http JSON Packet"'
          tf.puts '  ACCESSOR HttpAccessor JsonAccessor'
          tf.puts '  APPEND_ID_ITEM id 16 UINT 100 "ID"'
          tf.puts '    KEY $.id'
          tf.puts 'TELEMETRY tgt1 http_cbor BIG_ENDIAN "Http CBOR Packet"'
          tf.puts '  ACCESSOR HttpAccessor CborAccessor'
          tf.puts '  APPEND_ID_ITEM id 16 UINT 101 "ID"'
          tf.puts '    KEY $.id'
          tf.close
          @pc.process_file(tf.path, "TGT1")
          expect(@pc.tlm_unique_id_mode["TGT1"]).to be true
          tf.unlink
        end

        # Two packets with the same outer (default Binary) accessor but
        # STRUCTUREs whose source packets have different accessors must
        # trigger unique_id_mode. The cloned structure id_items are decoded
        # via the parent's structure accessor, so the structure accessor
        # belongs in the signature.
        it "detects unique_id_mode when structure accessors differ within a target" do
          tf = Tempfile.new('unittest')
          tf.puts 'TELEMETRY tgt1 sub_a BIG_ENDIAN "Structure Source A"'
          tf.puts '  SUBPACKET'
          tf.puts '  ACCESSOR JsonAccessor'
          tf.puts '  APPEND_ID_ITEM id 16 UINT 100 "ID"'
          tf.puts '    KEY $.id'
          tf.puts 'TELEMETRY tgt1 sub_b BIG_ENDIAN "Structure Source B"'
          tf.puts '  SUBPACKET'
          tf.puts '  ACCESSOR CborAccessor'
          tf.puts '  APPEND_ID_ITEM id 16 UINT 101 "ID"'
          tf.puts '    KEY $.id'
          tf.puts 'TELEMETRY tgt1 pkt_a BIG_ENDIAN "Packet A"'
          tf.puts '  APPEND_STRUCTURE my_struct 16 TLM TGT1 SUB_A'
          tf.puts 'TELEMETRY tgt1 pkt_b BIG_ENDIAN "Packet B"'
          tf.puts '  APPEND_STRUCTURE my_struct 16 TLM TGT1 SUB_B'
          tf.close
          @pc.process_file(tf.path, "TGT1")
          expect(@pc.tlm_unique_id_mode["TGT1"]).to be true
          tf.unlink
        end

        # Two packets with the same outer accessor AND structures with the
        # same accessor (and same args) must NOT trigger unique_id_mode —
        # the signature should match so the shared hash-lookup path is used.
        it "does not trigger unique_id_mode when structure accessors match" do
          tf = Tempfile.new('unittest')
          tf.puts 'TELEMETRY tgt1 sub_a BIG_ENDIAN "Structure Source A"'
          tf.puts '  SUBPACKET'
          tf.puts '  ACCESSOR JsonAccessor'
          tf.puts '  APPEND_ID_ITEM id 16 UINT 100 "ID"'
          tf.puts '    KEY $.id'
          tf.puts 'TELEMETRY tgt1 sub_b BIG_ENDIAN "Structure Source B"'
          tf.puts '  SUBPACKET'
          tf.puts '  ACCESSOR JsonAccessor'
          tf.puts '  APPEND_ID_ITEM id 16 UINT 101 "ID"'
          tf.puts '    KEY $.id'
          tf.puts 'TELEMETRY tgt1 pkt_a BIG_ENDIAN "Packet A"'
          tf.puts '  APPEND_STRUCTURE my_struct 16 TLM TGT1 SUB_A'
          tf.puts 'TELEMETRY tgt1 pkt_b BIG_ENDIAN "Packet B"'
          tf.puts '  APPEND_STRUCTURE my_struct 16 TLM TGT1 SUB_B'
          tf.close
          @pc.process_file(tf.path, "TGT1")
          expect(@pc.tlm_unique_id_mode["TGT1"]).to be_falsey
          tf.unlink
        end
      end

      context "with SUBPACKETIZER" do
        it "sets subpacketizer on telemetry packet" do
          tf = Tempfile.new('unittest')
          tf.puts 'TELEMETRY tgt1 pkt1 LITTLE_ENDIAN "Packet"'
          tf.puts '  SUBPACKETIZER TestSubpacketizer'
          tf.puts '  APPEND_ID_ITEM item1 8 UINT 1 "Item1"'
          tf.close
          @pc.process_file(tf.path, "TGT1")
          expect(@pc.telemetry["TGT1"]["PKT1"].subpacketizer).to_not be_nil
          tf.unlink
        end

        it "sets subpacketizer on command packet" do
          tf = Tempfile.new('unittest')
          tf.puts 'COMMAND tgt1 pkt1 LITTLE_ENDIAN "Packet"'
          tf.puts '  SUBPACKETIZER TestSubpacketizer'
          tf.puts '  APPEND_ID_PARAMETER item1 8 UINT 1 1 1 "Item1"'
          tf.close
          @pc.process_file(tf.path, "TGT1")
          expect(@pc.commands["TGT1"]["PKT1"].subpacketizer).to_not be_nil
          tf.unlink
        end
      end

      context "with ONTOLOGY" do
        let(:native) { "TELEMETRY TGT1 RAW BIG_ENDIAN\n  APPEND_ITEM X 8 UINT\n" }
        let(:pad) { "TELEMETRY TGT1 PAD_STATE BIG_ENDIAN\n  APPEND_ITEM X 32 FLOAT\n  APPEND_ITEM LEVEL 32 FLOAT\n" }

        def process(text)
          Tempfile.create('unittest') do |file|
            file.write(text)
            file.close
            @pc.process_file(file.path, "TGT1")
          end
        end

        it "describes a generated packet which LATEST never resolves to" do
          process("#{native}#{pad}  ONTOLOGY PAD 1.0 STATE\n  MAP_TLM RAW\n    MAP_ITEM X X\n    MAP_ITEM LEVEL X\n")
          packet = @pc.telemetry["TGT1"]["PAD_STATE"]
          expect(packet.as_json['ontology']).to eql({ 'name' => 'PAD', 'version' => '1.0', 'packet' => 'STATE', 'instance' => nil, 'label' => nil })
          expect(packet.ontology_generated?).to be true
          expect(packet.disabled).to be false
          expect(@pc.telemetry["TGT1"]["RAW"].as_json).not_to include('ontology')
          expect(@pc.latest_data["TGT1"]["X"].map(&:packet_name)).to eql ["RAW"]
          expect(@pc.latest_data["TGT1"]).not_to include("LEVEL")
        end

        it "stores the instance and its label" do
          process("#{native}#{pad}  ONTOLOGY PAD 1.0 STATE left \"Left 'hand' #1\"\n  MAP_TLM RAW\n    MAP_ITEM X X\n")
          expect(@pc.telemetry["TGT1"]["PAD_STATE"].as_json['ontology']).to include('packet' => 'STATE', 'instance' => 'LEFT', 'label' => "Left 'hand' #1")
          process("COMMAND TGT1 PAD_STOP BIG_ENDIAN\n  ONTOLOGY PAD 1.0 STOP LEFT\n")
          expect(@pc.commands["TGT1"]["PAD_STOP"].ontology).to include('packet' => 'STOP', 'instance' => 'LEFT', 'label' => nil)
        end

        it "leaves generated packets out of written config" do
          process("#{native}#{pad}  ONTOLOGY PAD 1.0 STATE\n  MAP_TLM RAW\n    MAP_ITEM X X\n    MAP_ITEM LEVEL X\n")
          Dir.mktmpdir do |dir|
            @pc.to_config(dir)
            text = File.read(File.join(dir, 'TGT1', 'cmd_tlm', 'tgt1_tlm.txt'))
            expect(text).to include('RAW')
            expect(text).not_to include('PAD_STATE')
          end
        end

        {
          "  MAP_TLM RAW\n" => /MAP_TLM requires ONTOLOGY/,
          "  ONTOLOGY PAD 1.0 STATE\n  MAP_ITEM X X\n" => /MAP_ITEM requires MAP_TLM/,
          "  ONTOLOGY PAD 1.0 STATE\n  MAP_TLM RAW\n    MAP_ITEM NOPE X\n" => /NOPE not found/,
          "  ONTOLOGY PAD 1.0 STATE\n  MAP_TLM RAW\n  APPEND_ITEM Y 8 UINT\n" => /APPEND_ITEM can't be used after MAP_TLM/,
          "  ONTOLOGY PAD 1.0 STATE\n  MAP_TLM RAW\n    MAP_ITEM X X\n      UNITS Volts V\n" => /UNITS can't be used after MAP_TLM/,
          "  ONTOLOGY PAD 1.0 STATE\n  MAP_CMD RAW\n" => /MAP_CMD requires ONTOLOGY/,
          "COMMAND TGT1 CMD BIG_ENDIAN\n  MAP_CMD RAW\n" => /MAP_CMD requires ONTOLOGY/,
          "COMMAND TGT1 CMD BIG_ENDIAN\n  ONTOLOGY PAD 1.0 STOP\n  MAP_TLM RAW\n" => /MAP_TLM requires ONTOLOGY/,
          "COMMAND TGT1 CMD BIG_ENDIAN\n  ONTOLOGY PAD 1.0 STOP\n  MAP_PARAM X X\n" => /MAP_PARAM requires MAP_CMD/,
          "COMMAND TGT1 CMD BIG_ENDIAN\n  ONTOLOGY PAD 1.0 STOP\n  SET_PARAM X 1\n" => /SET_PARAM requires MAP_CMD/,
          "COMMAND TGT1 CMD BIG_ENDIAN\n  ONTOLOGY PAD 1.0 STOP\n  MAP_CMD HALT\n    MAP_ITEM X X\n" => /MAP_ITEM can't be used after MAP_CMD/,
          "COMMAND TGT1 CMD BIG_ENDIAN\n  ONTOLOGY PAD 1.0 STOP\n  MAP_CMD HALT\n  HAZARDOUS\n" => /HAZARDOUS can't be used after MAP_CMD/,
          "COMMAND TGT1 CMD BIG_ENDIAN\n  ONTOLOGY PAD 1.0 STOP\n  MAP_CMD HALT\n    SET_PARAM X 1\n" => /X not found in command packet TGT1 HALT/,
        }.each do |text, error|
          it "complains #{error.source}" do
            expect { process(pad + text) }.to raise_error(ConfigParser::Error, error)
          end
        end
      end
    end
  end
end
