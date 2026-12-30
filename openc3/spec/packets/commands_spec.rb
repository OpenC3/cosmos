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
require 'openc3/packets/commands'
require 'tempfile'

module OpenC3
  describe Commands do
    describe "initialize" do
      it "has no warnings" do
        expect(Commands.new(PacketConfig.new).warnings).to be_empty
      end
    end

    before(:all) do
      setup_system()
    end

    before(:each) do
      tf = Tempfile.new('unittest')
      tf.puts '# This is a comment'
      tf.puts '#'
      tf.puts 'COMMAND tgt1 pkt1 LITTLE_ENDIAN "TGT1 PKT1 Description"'
      tf.puts '  APPEND_ID_PARAMETER item1 8 UINT 1 1 1 "Item1"'
      tf.puts '  APPEND_PARAMETER item2 8 UINT 0 200 2 "Item2"'
      tf.puts '  APPEND_PARAMETER item3 8 UINT 0 200 3 "Item3"'
      tf.puts '  APPEND_PARAMETER item4 8 UINT 0 200 4 "Item4"'
      tf.puts 'COMMAND tgt1 pkt2 LITTLE_ENDIAN "TGT1 PKT2 Description"'
      tf.puts '  APPEND_ID_PARAMETER item1 8 UINT 2 2 2 "Item1"'
      tf.puts '  APPEND_PARAMETER item2 8 UINT 0 255 2 "Item2"'
      tf.puts '    STATE BAD1 0 HAZARDOUS "Hazardous"'
      tf.puts '    STATE BAD2 1 HAZARDOUS'
      tf.puts '    STATE GOOD 2 DISABLE_MESSAGES'
      tf.puts '  APPEND_PARAMETER item3 32 FLOAT 0 1 0 "Item3"'
      tf.puts '    STATE S1 0.0'
      tf.puts '    STATE S2 0.25'
      tf.puts '    STATE S3 0.5'
      tf.puts '    STATE S4 0.75'
      tf.puts '    STATE S5 1.0'
      tf.puts '  APPEND_PARAMETER item4 40 STRING "HELLO"'
      tf.puts '    STATE HI HELLO'
      tf.puts '    STATE WO WORLD'
      tf.puts '    STATE JA JASON'
      tf.puts 'COMMAND tgt2 pkt3 LITTLE_ENDIAN "TGT2 PKT3 Description"'
      tf.puts '  HAZARDOUS "Hazardous"'
      tf.puts '  APPEND_ID_PARAMETER item1 8 UINT 3 3 3 "Item1"'
      tf.puts '  APPEND_PARAMETER item2 8 UINT 0 255 2 "Item2"'
      tf.puts '    REQUIRED'
      tf.puts 'COMMAND tgt2 pkt4 LITTLE_ENDIAN "TGT2 PKT4 Description"'
      tf.puts '  APPEND_ID_PARAMETER item1 8 UINT 4 4 4 "Item1"'
      tf.puts '  APPEND_PARAMETER item2 2048 STRING "Item2"'
      tf.puts '    OVERFLOW TRUNCATE'
      tf.puts 'COMMAND tgt2 pkt5 LITTLE_ENDIAN "TGT2 PKT5 Description"'
      tf.puts '  APPEND_ID_PARAMETER item1 8 UINT 5 5 5 "Item1"'
      tf.puts '  APPEND_PARAMETER item2 8 UINT 0 100 0 "Item2"'
      tf.puts '    POLY_WRITE_CONVERSION 0 2'
      tf.puts 'COMMAND tgt2 pkt6 BIG_ENDIAN "TGT2 PKT6 Description"'
      tf.puts '  APPEND_ID_PARAMETER item1 16 UINT 6 6 6 "Item1"'
      tf.puts '  APPEND_PARAMETER item2 16 UINT MIN MAX 0 "Item2" LITTLE_ENDIAN'
      tf.puts '  APPEND_PARAMETER item3 16 UINT MIN MAX 0 "Item3"'
      tf.puts 'COMMAND tgt2 pkt7 BIG_ENDIAN "TGT2 PKT7 Description"'
      tf.puts '  APPEND_ID_PARAMETER item1 16 UINT 6 6 6 "Item1"'
      tf.puts '  APPEND_PARAMETER item2 16 UINT MIN MAX 0 "Item2" LITTLE_ENDIAN'
      tf.puts '  APPEND_PARAMETER item3 16 UINT MIN MAX 0 "Item3"'
      tf.puts '    OBFUSCATE'
      tf.puts 'COMMAND tgt2 JSONSTRUCT BIG_ENDIAN "JSON Structure"'
      tf.puts '  VIRTUAL'
      tf.puts '  ACCESSOR JsonAccessor'
      tf.puts '  TEMPLATE \'{"id_item":1, "item1":101, "more": { "item2":12, "item3":3.14, "item4":"Example", "item5":[4, 3, 2, 1] } }\''
      tf.puts '  APPEND_PARAMETER ITEM0 32 INT 1 1 1 "Int Item"'
      tf.puts '    KEY $.id_item'
      tf.puts '  APPEND_PARAMETER ITEM1 16 UINT MIN MAX 101 "Int Item 2"'
      tf.puts '    KEY $.item1'
      tf.puts '    UNITS CELSIUS C'
      tf.puts '  APPEND_PARAMETER ITEM2 16 UINT MIN MAX 12 "Int Item 3"'
      tf.puts '    KEY $.more.item2'
      tf.puts '    FORMAT_STRING "0x%X"'
      tf.puts '  APPEND_PARAMETER ITEM3 64 FLOAT MIN MAX 3.14 "Float Item"'
      tf.puts '    KEY $.more.item3'
      tf.puts '  APPEND_PARAMETER ITEM4 128 STRING "Example" "String Item"'
      tf.puts '    KEY $.more.item4'
      tf.puts '  APPEND_ARRAY_PARAMETER ITEM5 8 UINT 0 "Array Item"'
      tf.puts '    KEY $.more.item5'
      tf.puts 'COMMAND tgt2 CBORSTRUCT BIG_ENDIAN "CBOR Structure"'
      tf.puts '  VIRTUAL'
      tf.puts '  ACCESSOR CborAccessor'
      tf.puts '  TEMPLATE_BASE64 o2dpZF9pdGVtAmVpdGVtMRhlZG1vcmWkZWl0ZW0yDGVpdGVtM/tACR64UeuFH2VpdGVtNGdFeGFtcGxlZWl0ZW01hAQDAgE='
      tf.puts '  APPEND_PARAMETER ITEM0 32 INT 2 2 2 "Int Item"'
      tf.puts '    KEY $.id_item'
      tf.puts '  APPEND_PARAMETER ITEM1 16 UINT MIN MAX 101 "Int Item 2"'
      tf.puts '    KEY $.item1'
      tf.puts '    UNITS CELSIUS C'
      tf.puts '  APPEND_PARAMETER ITEM2 16 UINT MIN MAX 12 "Int Item 3"'
      tf.puts '    KEY $.more.item2'
      tf.puts '    FORMAT_STRING "0x%X"'
      tf.puts '  APPEND_PARAMETER ITEM3 64 FLOAT MIN MAX 3.14 "Float Item"'
      tf.puts '    KEY $.more.item3'
      tf.puts '  APPEND_PARAMETER ITEM4 128 STRING "Example" "String Item"'
      tf.puts '    KEY $.more.item4'
      tf.puts '  APPEND_ARRAY_PARAMETER ITEM5 8 UINT 0 "Array Item"'
      tf.puts '    KEY $.more.item5'
      tf.puts 'COMMAND tgt2 HYBRIDCMD BIG_ENDIAN "Hybrid Accessor Command"'
      tf.puts '  APPEND_ID_PARAMETER ID 32 UINT MIN MAX 0'
      tf.puts '  APPEND_PARAMETER JSON_LENGTH 32 UINT MIN MAX 0'
      tf.puts '    HIDDEN'
      tf.puts '  APPEND_STRUCTURE JSON 0 CMD tgt2 JSONSTRUCT'
      tf.puts '    VARIABLE_BIT_SIZE JSON_LENGTH'
      tf.puts '  APPEND_PARAMETER CBOR_LENGTH 32 UINT MIN MAX 0'
      tf.puts '    HIDDEN'
      tf.puts '  APPEND_STRUCTURE CBOR 0 CMD tgt2 CBORSTRUCT'
      tf.puts '    VARIABLE_BIT_SIZE CBOR_LENGTH'
      tf.close

      pc = PacketConfig.new
      pc.process_file(tf.path, "SYSTEM")
      @cmd = Commands.new(pc)
      tf.unlink
    end

    describe "target_names" do
      it "returns an empty array if no targets" do
        expect(Commands.new(PacketConfig.new).target_names).to eql []
      end

      it "returns all target names" do
        expect(@cmd.target_names).to eql ["TGT1", "TGT2"]
      end
    end

    describe "packets" do
      it "complains about non-existent targets" do
        expect { @cmd.packets("tgtX") }.to raise_error(RuntimeError, "Command target 'TGTX' does not exist (packets lookup)")
      end

      it "returns all packets target TGT1" do
        pkts = @cmd.packets("TGT1")
        expect(pkts.length).to eql 2
        expect(pkts.keys).to include("PKT1")
        expect(pkts.keys).to include("PKT2")
      end

      it "returns all packets target TGT2" do
        pkts = @cmd.packets("TGT2")
        expect(pkts.length).to eql 8
        expect(pkts.keys).to include("PKT3")
        expect(pkts.keys).to include("PKT4")
        expect(pkts.keys).to include("PKT5")
        expect(pkts.keys).to include("PKT6")
        expect(pkts.keys).to include("PKT7")
        expect(pkts.keys).to include("JSONSTRUCT")
        expect(pkts.keys).to include("CBORSTRUCT")
        expect(pkts.keys).to include("HYBRIDCMD")
      end
    end

    describe "params" do
      it "complains about non-existent targets" do
        expect { @cmd.params("TGTX", "PKT1") }.to raise_error(RuntimeError, "Command target 'TGTX' does not exist (packets lookup)")
      end

      it "complains about non-existent packets" do
        expect { @cmd.params("TGT1", "PKTX") }.to raise_error(RuntimeError, "Command packet 'TGT1 PKTX' does not exist (packet lookup)")
      end

      it "returns all items from packet TGT1/PKT1" do
        items = @cmd.params("TGT1", "PKT1")
        expect(items.length).to eql 9
        # These are the items auto-added by define_reserved_items()
        # Note: TIMESTAMP and RX_TIMESTAMP are in RESERVED_ITEM_NAMES but
        # are not auto-added - they're just reserved to prevent user collision
        auto_added_items = %w(PACKET_TIMESECONDS PACKET_TIMEFORMATTED RECEIVED_TIMESECONDS RECEIVED_TIMEFORMATTED RECEIVED_COUNT)
        auto_added_items.each do |reserved|
          expect(items.map { |item| item.name }).to include(reserved)
        end
        expect(items[5].name).to eql "ITEM1"
        expect(items[6].name).to eql "ITEM2"
        expect(items[7].name).to eql "ITEM3"
        expect(items[8].name).to eql "ITEM4"
      end
    end

    describe "packet" do
      it "complains about non-existent targets" do
        expect { @cmd.packet("tgtX", "pkt1") }.to raise_error(RuntimeError, "Command target 'TGTX' does not exist (packets lookup)")
      end

      it "complains about non-existent packets" do
        expect { @cmd.packet("TGT1", "PKTX") }.to raise_error(RuntimeError, "Command packet 'TGT1 PKTX' does not exist (packet lookup)")
      end

      it "returns the specified packet" do
        pkt = @cmd.packet("TGT1", "PKT1")
        expect(pkt.target_name).to eql "TGT1"
        expect(pkt.packet_name).to eql "PKT1"
      end
    end

    describe "identify" do
      it "return nil with a nil buffer" do
        expect(@cmd.identify(nil, ["TGTX"])).to be_nil
      end

      it "only checks the targets given" do
        buffer = "\x01\x02\x03\x04"
        pkt = @cmd.identify(buffer, ["TGT1"])
        pkt.enable_method_missing
        expect(pkt.item1).to eql 1
        expect(pkt.item2).to eql 2
        expect(pkt.item3).to eql 3
        expect(pkt.item4).to eql 4
      end

      it "works in unique id mode or not" do
        System.targets["TGT1"] = Target.new("TGT1", Dir.pwd)
        System.commands.config.cmd_unique_id_mode["TGT1"] = false
        buffer = "\x01\x02\x03\x04"
        pkt = @cmd.identify(buffer, ["TGT1"])
        pkt.enable_method_missing
        expect(pkt.item1).to eql 1
        expect(pkt.item2).to eql 2
        expect(pkt.item3).to eql 3
        expect(pkt.item4).to eql 4
        System.commands.config.cmd_unique_id_mode["TGT1"] = true
        buffer = "\x01\x02\x01\x02"
        pkt = @cmd.identify(buffer, ["TGT1"])
        pkt.enable_method_missing
        expect(pkt.item1).to eql 1
        expect(pkt.item2).to eql 2
        expect(pkt.item3).to eql 1
        expect(pkt.item4).to eql 2
        System.commands.config.cmd_unique_id_mode["TGT1"] = false
      end

      it "returns nil with unknown targets given" do
        buffer = "\x01\x02\x03\x04"
        expect(@cmd.identify(buffer, ["TGTX"])).to be_nil
      end

      context "with an unknown buffer" do
        it "logs an invalid sized buffer" do
          capture_io do |stdout|
            buffer = "\x01\x02\x03"
            pkt = @cmd.identify(buffer)
            pkt.enable_method_missing
            expect(pkt.item1).to eql 1
            expect(pkt.item2).to eql 2
            expect(pkt.item3).to eql 3
            expect(pkt.item4).to be_nil
            expect(stdout.string).to match(/TGT1 PKT1 received with actual packet length of 3 but defined length of 4/)
          end
        end

        it "logs an invalid sized buffer" do
          capture_io do |stdout|
            buffer = "\x01\x02\x03\x04\x05"
            pkt = @cmd.identify(buffer)
            pkt.enable_method_missing
            expect(pkt.item1).to eql 1
            expect(pkt.item2).to eql 2
            expect(pkt.item3).to eql 3
            expect(pkt.item4).to eql 4
            expect(stdout.string).to match(/TGT1 PKT1 received with actual packet length of 5 but defined length of 4/)
          end
        end

        it "identifies TGT1 PKT1 but not affect the latest data table" do
          buffer = "\x01\x02\x03\x04"
          pkt = @cmd.identify(buffer)
          pkt.enable_method_missing
          expect(pkt.item1).to eql 1
          expect(pkt.item2).to eql 2
          expect(pkt.item3).to eql 3
          expect(pkt.item4).to eql 4

          pkt = @cmd.packet("TGT1", "PKT1")
          pkt.enable_method_missing
          expect(pkt.item1).to eql 0
          expect(pkt.item2).to eql 0
          expect(pkt.item3).to eql 0
          expect(pkt.item4).to eql 0
        end

        it "identifies TGT1 PKT2" do
          buffer = "\x02\x02"
          pkt = @cmd.identify(buffer)
          pkt.enable_method_missing
          expect(pkt.item1).to eql 2
          expect(pkt.item2).to eql "GOOD"
        end

        it "identifies TGT2 PKT1" do
          buffer = "\x03\x02"
          pkt = @cmd.identify(buffer)
          pkt.enable_method_missing
          expect(pkt.item1).to eql 3
          expect(pkt.item2).to eql 2
        end
      end
    end

    describe "build_cmd" do
      [true, false].each do |range_checking|
        [true, false].each do |raw|
          it "complains about non-existent targets" do
            expect { @cmd.build_cmd("tgtX", "pkt1", range_checking, raw) }.to raise_error(RuntimeError, "Command target 'TGTX' does not exist (build_cmd)")
          end

          it "complains about non-existent packets" do
            expect { @cmd.build_cmd("tgt1", "pktX", range_checking, raw) }.to raise_error(RuntimeError, "Command packet 'TGT1 PKTX' does not exist (build_cmd)")
          end

          it "complains about non-existent items" do
            expect { @cmd.build_cmd("tgt1", "pkt1", { "itemX" => 1 }, range_checking, raw) }.to raise_error(RuntimeError, "Item 'TGT1 PKT1 ITEMX' does not exist (Packet)")
          end

          it "complains about missing required parameters" do
            expect { @cmd.build_cmd("tgt2", "pkt3", {}, range_checking, raw) }.to raise_error(ArgumentError, "Required command parameter 'TGT2 PKT3 ITEM2' not given")
          end

          it "creates a command packet with mixed endianness" do
            items = { "ITEM2" => 0xABCD, "ITEM3" => 0x6789 }
            cmd = @cmd.build_cmd("TGT2", "PKT6", items, range_checking, raw)
            cmd.enable_method_missing
            expect(cmd.item1).to eql 6
            expect(cmd.item2).to eql 0xABCD
            expect(cmd.item3).to eql 0x6789
            expect(cmd.buffer).to eql "\x00\x06\xCD\xAB\x67\x89"
          end

          it "resets the buffer size" do
            packet = @cmd.packet('TGT1', 'PKT1')
            packet.buffer = "\x00" * (packet.defined_length + 1)
            expect(packet.length).to eql 5
            items = { "ITEM2" => 10 }
            cmd = @cmd.build_cmd("TGT1", "PKT1", items, range_checking, raw)
            expect(cmd.read("ITEM2")).to eql 10
            expect(cmd.length).to eql 4
          end

          it "creates a populated command packet with default values" do
            cmd = @cmd.build_cmd("TGT1", "PKT1", {}, range_checking, raw)
            cmd.enable_method_missing
            expect(cmd.raw).to eql raw
            expect(cmd.item1).to eql 1
            expect(cmd.item2).to eql 2
            expect(cmd.item3).to eql 3
            expect(cmd.item4).to eql 4
            cmd = @cmd.build_cmd("TGT2", "HYBRIDCMD")
            expect(cmd.read("JSON_LENGTH")).to eql 106
            expect(cmd.read("CBOR_LENGTH")).to eql 71
            expect(cmd.read("JSON.ITEM0")).to eql 1
            expect(cmd.read("CBOR.ITEM0")).to eql 2
          end

          it "creates a command packet with override item values" do
            items = { "ITEM2" => 10, "ITEM4" => 11 }
            cmd = @cmd.build_cmd("TGT1", "PKT1", items, range_checking, raw)
            cmd.enable_method_missing
            expect(cmd.raw).to eql raw
            expect(cmd.item1).to eql 1
            expect(cmd.item2).to eql 10
            expect(cmd.item3).to eql 3
            expect(cmd.item4).to eql 11
          end

          it "creates a command packet with override item value states" do
            if raw
              items = { "ITEM2" => 2, "ITEM3" => 0.5, "ITEM4" => "WORLD" }
            else
              # Converted (not raw) can take either states or values
              items = { "ITEM2" => 2, "ITEM3" => "S3", "ITEM4" => "WO" }
            end
            cmd = @cmd.build_cmd("TGT1", "PKT2", items, range_checking, raw)
            cmd.enable_method_missing
            expect(cmd.item1).to eql 2
            expect(cmd.item2).to eql "GOOD"
            expect(cmd.read("ITEM2", :RAW)).to eql 2
            expect(cmd.item3).to eql "S3"
            expect(cmd.read("ITEM3", :RAW)).to eql 0.5
            expect(cmd.item4).to eql "WO"
            expect(cmd.read("ITEM4", :RAW)).to eql 'WORLD'
          end

          if range_checking
            it "complains about out of range item values" do
              expect { @cmd.build_cmd("tgt1", "pkt1", { "item2" => 255 }, range_checking, raw) }.to raise_error(RangeError, "Command parameter 'TGT1 PKT1 ITEM2' = 255 not in valid range of 0 to 200")
            end

            it "complains about out of range item states" do
              items = { "ITEM2" => 3, "ITEM3" => 0.0, "ITEM4" => "WORLD" }
              if raw
                expect { @cmd.build_cmd("tgt1", "pkt2", items, range_checking, raw) }.to raise_error(RangeError, "Command parameter 'TGT1 PKT2 ITEM2' = 3 not one of 0, 1, 2")
              else
                expect { @cmd.build_cmd("tgt1", "pkt2", items, range_checking, raw) }.to raise_error(RangeError, "Command parameter 'TGT1 PKT2 ITEM2' = 3 not one of BAD1, BAD2, GOOD")
              end

              items = { "ITEM2" => 0, "ITEM3" => 2.0, "ITEM4" => "WORLD" }
              if raw
                expect { @cmd.build_cmd("tgt1", "pkt2", items, range_checking, raw) }.to raise_error(RangeError, "Command parameter 'TGT1 PKT2 ITEM3' = 2.0 not one of 0.0, 0.25, 0.5, 0.75, 1.0")
              else
                expect { @cmd.build_cmd("tgt1", "pkt2", items, range_checking, raw) }.to raise_error(RangeError, "Command parameter 'TGT1 PKT2 ITEM3' = 2.0 not one of S1, S2, S3, S4, S5")
              end

              items = { "ITEM2" => 0, "ITEM3" => 0.0, "ITEM4" => "TESTY" }
              if raw
                expect { @cmd.build_cmd("tgt1", "pkt2", items, range_checking, raw) }.to raise_error(RangeError, "Command parameter 'TGT1 PKT2 ITEM4' = TESTY not one of HELLO, WORLD, JASON")
              else
                expect { @cmd.build_cmd("tgt1", "pkt2", items, range_checking, raw) }.to raise_error(RangeError, "Command parameter 'TGT1 PKT2 ITEM4' = TESTY not one of HI, WO, JA")
              end
            end
          else
            it "ignores out of range item values if requested" do
              cmd = @cmd.build_cmd("tgt1", "pkt1", { "item2" => 255 }, range_checking, raw)
              cmd.enable_method_missing
              expect(cmd.item1).to eql 1
              expect(cmd.item2).to eql 255
              expect(cmd.item3).to eql 3
              expect(cmd.item4).to eql 4
            end

            it "ignores out of range item states if requested" do
              items = { "ITEM2" => 3, "ITEM3" => 0.0, "ITEM4" => "WORLD" }
              cmd = @cmd.build_cmd("tgt1", "pkt2", items, range_checking, raw)
              expect(cmd.read("ITEM2", :RAW)).to eql 3
              expect(cmd.read("ITEM3", :RAW)).to eql 0.0
              expect(cmd.read("ITEM4", :RAW)).to eql 'WORLD'

              items = { "ITEM2" => 0, "ITEM3" => 2.0, "ITEM4" => "WORLD" }
              cmd = @cmd.build_cmd("tgt1", "pkt2", items, range_checking, raw)
              expect(cmd.read("ITEM2", :RAW)).to eql 0
              expect(cmd.read("ITEM3", :RAW)).to eql 2.0
              expect(cmd.read("ITEM4", :RAW)).to eql 'WORLD'

              items = { "ITEM2" => 0, "ITEM3" => 0.0, "ITEM4" => "TESTY" }
              cmd = @cmd.build_cmd("tgt1", "pkt2", items, range_checking, raw)
              expect(cmd.read("ITEM2", :RAW)).to eql 0
              expect(cmd.read("ITEM3", :RAW)).to eql 0.0
              expect(cmd.read("ITEM4", :RAW)).to eql 'TESTY'
            end
          end
        end
      end
    end

    describe "format" do
      it "creates a string representation of a command" do
        pkt = @cmd.packet("TGT1", "PKT1")
        expect(@cmd.format(pkt)).to eql "cmd(\"TGT1 PKT1 with ITEM1 0, ITEM2 0, ITEM3 0, ITEM4 0\")"

        pkt = @cmd.packet("TGT2", "PKT4")
        string = ''
        pkt.write("ITEM2", "HELLO WORLD")
        expect(@cmd.format(pkt)).to eql "cmd(\"TGT2 PKT4 with ITEM1 0, ITEM2 'HELLO WORLD'\")"

        pkt = @cmd.packet("TGT2", "PKT4")
        string = ''
        pkt.write("ITEM2", "HELLO WORLD")
        pkt.raw = true
        expect(@cmd.format(pkt)).to eql "cmd_raw(\"TGT2 PKT4 with ITEM1 0, ITEM2 'HELLO WORLD'\")"

        (1..2028).each { |_i| string << 'A' }
        pkt.write("ITEM2", string)
        pkt.raw = false
        result = @cmd.format(pkt)
        expect(result).to match(/cmd\("TGT2 PKT4 with ITEM1 0, ITEM2 'AAAAAAAAAAA/)
        expect(result).to match(/AAAAAAAAAAA.../)
      end

      it "ignores parameters" do
        pkt = @cmd.packet("TGT1", "PKT1")
        expect(@cmd.format(pkt, ['ITEM3', 'ITEM4'])).to eql "cmd(\"TGT1 PKT1 with ITEM1 0, ITEM2 0\")"
      end

      it "handles obfuscated items" do
        pkt = @cmd.packet("TGT2", "PKT7")
        expect(@cmd.format(pkt, [])).to eql "cmd(\"TGT2 PKT7 with ITEM1 0, ITEM2 0, ITEM3 *****\")"
      end
    end

    describe "cmd_hazardous?" do
      it "complains about non-existent targets" do
        expect { @cmd.cmd_hazardous?("tgtX", "pkt1") }.to raise_error(RuntimeError, "Command target 'TGTX' does not exist (build_cmd)")
      end

      it "complains about non-existent packets" do
        expect { @cmd.cmd_hazardous?("tgt1", "pktX") }.to raise_error(RuntimeError, "Command packet 'TGT1 PKTX' does not exist (build_cmd)")
      end

      it "complains about non-existent items" do
        expect { @cmd.cmd_hazardous?("tgt1", "pkt1", { "itemX" => 1 }) }.to raise_error(RuntimeError, "Item 'TGT1 PKT1 ITEMX' does not exist (Packet)")
      end

      it "returns true if the command overall is hazardous" do
        hazardous, description = @cmd.cmd_hazardous?("TGT1", "PKT1")
        expect(hazardous).to be false
        expect(description).to be_nil
        hazardous, description = @cmd.cmd_hazardous?("tgt2", "pkt3")
        expect(hazardous).to be true
        expect(description).to eql "Hazardous"
      end

      it "returns true if a command parameter is hazardous" do
        hazardous, description = @cmd.cmd_hazardous?("TGT1", "PKT2", { "ITEM2" => 0 })
        expect(hazardous).to be true
        expect(description).to eql "Hazardous"
        hazardous, description = @cmd.cmd_hazardous?("TGT1", "PKT2", { "ITEM2" => 1 })
        expect(hazardous).to be true
        expect(description).to eql ""
        hazardous, description = @cmd.cmd_hazardous?("TGT1", "PKT2", { "ITEM2" => 2 })
        expect(hazardous).to be false
        expect(description).to be_nil
      end
    end

    describe "all" do
      it "returns all packets" do
        expect(@cmd.all.keys).to eql %w(UNKNOWN TGT1 TGT2)
      end
    end

    describe "identify with subpackets" do
      before(:each) do
        tf = Tempfile.new('unittest')
        tf.puts 'COMMAND tgt3 pkt1 LITTLE_ENDIAN "Normal Command"'
        tf.puts '  APPEND_ID_PARAMETER item1 8 UINT 1 1 1 "Item1"'
        tf.puts '  APPEND_PARAMETER item2 8 UINT 0 255 2 "Item2"'
        tf.puts 'COMMAND tgt3 sub1 LITTLE_ENDIAN "Subcommand 1"'
        tf.puts '  SUBPACKET'
        tf.puts '  APPEND_ID_PARAMETER item1 8 UINT 10 10 10 "Item1"'
        tf.puts '  APPEND_PARAMETER item2 8 UINT 0 255 2 "Item2"'
        tf.puts 'COMMAND tgt3 sub2 LITTLE_ENDIAN "Subcommand 2"'
        tf.puts '  SUBPACKET'
        tf.puts '  APPEND_ID_PARAMETER item1 8 UINT 20 20 20 "Item1"'
        tf.puts '  APPEND_PARAMETER item2 8 UINT 0 255 3 "Item2"'
        tf.close

        pc = PacketConfig.new
        pc.process_file(tf.path, "TGT3")
        @cmd3 = Commands.new(pc)
        tf.unlink
      end

      it "identifies normal packet when subpackets: false" do
        buffer = "\x01\x02"
        pkt = @cmd3.identify(buffer, ["TGT3"], subpackets: false)
        expect(pkt).to_not be_nil
        expect(pkt.packet_name).to eql "PKT1"
      end

      it "does not identify subpacket when subpackets: false" do
        buffer = "\x0A\x02"
        pkt = @cmd3.identify(buffer, ["TGT3"], subpackets: false)
        expect(pkt).to be_nil
      end

      it "identifies subpacket when subpackets: true" do
        buffer = "\x0A\x02"
        pkt = @cmd3.identify(buffer, ["TGT3"], subpackets: true)
        expect(pkt).to_not be_nil
        expect(pkt.packet_name).to eql "SUB1"
      end

      it "does not identify normal packet when subpackets: true" do
        buffer = "\x01\x02"
        pkt = @cmd3.identify(buffer, ["TGT3"], subpackets: true)
        expect(pkt).to be_nil
      end

      it "identifies different subpackets" do
        buffer = "\x14\x03"
        pkt = @cmd3.identify(buffer, ["TGT3"], subpackets: true)
        expect(pkt).to_not be_nil
        expect(pkt.packet_name).to eql "SUB2"
      end
    end

    describe "cmd_unique_id_mode" do
      it "returns unique_id_mode for target" do
        expect(@cmd.cmd_unique_id_mode("TGT1")).to be_falsey
        # TGT2 has pkt6 and pkt7 with same ID but different bit sizes, triggering unique_id_mode
        expect(@cmd.cmd_unique_id_mode("TGT2")).to be_truthy
      end
    end

    describe "cmd_subpacket_unique_id_mode" do
      it "returns subpacket unique_id_mode for target" do
        expect(@cmd.cmd_subpacket_unique_id_mode("TGT1")).to be_falsey
        expect(@cmd.cmd_subpacket_unique_id_mode("TGT2")).to be_falsey
      end
    end

    describe "build_cmd with REQUIRED parameters" do
      before(:each) do
        tf = Tempfile.new('unittest')
        tf.puts 'COMMAND TGT1 STAT_FILE BIG_ENDIAN'
        tf.puts '  APPEND_ID_PARAMETER OPCODE 8 UINT 1 1 1'
        tf.puts '  APPEND_PARAMETER OPTION1 1024 STRING "Default" "Option 1"'
        tf.puts '    REQUIRED'
        tf.puts '  APPEND_PARAMETER OPTION2 256 STRING nil "Option 2"'
        tf.puts '    REQUIRED'
        tf.puts '  APPEND_PARAMETER OPTION3 16 UINT MIN MAX NONE "Option 3"'
        tf.puts '    REQUIRED'
        tf.close
        pc = PacketConfig.new
        pc.process_file(tf.path, "TGT1")
        tf.unlink
        @cmd = Commands.new(pc)
      end

      it "reports missing required parameters before writing defaults" do
        expect { @cmd.build_cmd("TGT1", "STAT_FILE", { "OPTION1" => "test", "OPTION3" => 1 }) }.to \
          raise_error(ArgumentError, "Required command parameter 'TGT1 STAT_FILE OPTION2' not given")
        # A default that can't be written must not hide the missing parameter
        @cmd.packet("TGT1", "STAT_FILE").get_item("OPTION2").default = "X" * 50
        expect { @cmd.build_cmd("TGT1", "STAT_FILE", { "OPTION1" => "test", "OPTION3" => 1 }) }.to \
          raise_error(ArgumentError, "Required command parameter 'TGT1 STAT_FILE OPTION2' not given")
        # Symbol and lowercase names count as given
        cmd = @cmd.build_cmd("TGT1", "STAT_FILE", { option1: "test", "option2" => "value", "Option3" => 3 })
        expect(cmd.read("OPTION1")).to eql "test"
        expect(cmd.read("OPTION2")).to eql "value"
        expect(cmd.read("OPTION3")).to eql 3
      end

      it "skips nil defaults when required parameters aren't checked" do
        cmd = @cmd.build_cmd("TGT1", "STAT_FILE", {}, true, false, false)
        expect(cmd.read("OPTION1")).to eql "Default"
        expect(cmd.read("OPTION2")).to eql ""
        expect(cmd.read("OPTION3")).to eql 0
      end

      it "names the parameter when a given value doesn't fit" do
        expect { @cmd.build_cmd("TGT1", "STAT_FILE", { "OPTION1" => "test", "OPTION2" => "X" * 33, "OPTION3" => 1 }) }.to \
          raise_error(ArgumentError, "Command parameter 'TGT1 STAT_FILE OPTION2': value of 33 bytes does not fit into 32 bytes for data_type STRING")
      end

      it "names the parameter when its default doesn't fit" do
        @cmd.packet("TGT1", "STAT_FILE").get_item("OPTION2").default = "X" * 50
        expect { @cmd.build_cmd("TGT1", "STAT_FILE", { "OPTION1" => "test" }, true, false, false) }.to \
          raise_error(ArgumentError, "TGT1 STAT_FILE OPTION2 default value: value of 50 bytes does not fit into 32 bytes for data_type STRING")
      end
    end

    describe "build_cmd with variable_bit_size arrays" do
      it "skips auto-managed length fields for variable_bit_size arrays" do
        # Writing the length before its array would make the array write see no size
        # change, so later items would keep stale bit offsets
        tf = Tempfile.new('unittest')
        tf.puts 'COMMAND TGT1 VARARRAYS BIG_ENDIAN'
        tf.puts '  APPEND_PARAMETER ARRAY1_LENGTH 32 UINT 0 100 0'
        tf.puts '  APPEND_ARRAY_PARAMETER ARRAY1 8 UINT 0'
        tf.puts '    VARIABLE_BIT_SIZE ARRAY1_LENGTH 8 0'
        tf.puts '  APPEND_PARAMETER ARRAY2_LENGTH 32 UINT 0 100 0'
        tf.puts '  APPEND_ARRAY_PARAMETER ARRAY2 8 UINT 0'
        tf.puts '    VARIABLE_BIT_SIZE ARRAY2_LENGTH 8 0'
        tf.close

        pc = PacketConfig.new
        pc.process_file(tf.path, "TGT1")
        cmd = Commands.new(pc)
        tf.unlink

        items = {
          "ARRAY1_LENGTH" => 99,
          "ARRAY1" => [0x01, 0x02, 0x03],
          "ARRAY2_LENGTH" => 88,
          "ARRAY2" => [0xAA, 0xBB]
        }
        command = cmd.build_cmd("TGT1", "VARARRAYS", items, false, false)

        expect(command.read("ARRAY1_LENGTH")).to eql 3
        expect(command.read("ARRAY2_LENGTH")).to eql 2
        expect(command.read("ARRAY1")).to eql [0x01, 0x02, 0x03]
        expect(command.read("ARRAY2")).to eql [0xAA, 0xBB]
      end

      it "builds the same packet whether or not the auto-managed length field is given" do
        tf = Tempfile.new('unittest')
        tf.puts 'COMMAND TGT1 LENGTH_OFFSET BIG_ENDIAN'
        tf.puts '  APPEND_PARAMETER PKT_LENGTH 16 UINT 0 65535 5'
        tf.puts '  APPEND_PARAMETER DATA 32 BLOCK 0x01020304'
        tf.puts '    VARIABLE_BIT_SIZE PKT_LENGTH 8 -8'
        tf.puts '  APPEND_PARAMETER TRAILER 8 UINT 0 255 0xEE'
        tf.puts 'COMMAND TGT1 NONEMPTY_DEFAULT BIG_ENDIAN'
        tf.puts '  APPEND_PARAMETER DATA_LENGTH 16 UINT 0 65535 4'
        tf.puts '  APPEND_PARAMETER DATA 32 BLOCK 0x01020304'
        tf.puts '    VARIABLE_BIT_SIZE DATA_LENGTH'
        tf.puts '  APPEND_PARAMETER TRAILER 8 UINT 0 255 0xEE'
        tf.puts 'COMMAND TGT1 ZERO_SIZE_AFTER BIG_ENDIAN'
        tf.puts '  APPEND_PARAMETER PKT_LENGTH 16 UINT 0 65535 5'
        tf.puts '  APPEND_PARAMETER DATA 32 BLOCK 0x01020304'
        tf.puts '    VARIABLE_BIT_SIZE PKT_LENGTH 8 -8'
        tf.puts '  APPEND_PARAMETER REST 0 BLOCK 0x05'
        tf.close

        pc = PacketConfig.new
        pc.process_file(tf.path, "TGT1")
        cmd = Commands.new(pc)
        tf.unlink

        [
          ["LENGTH_OFFSET", "PKT_LENGTH", {}, "\x00\x05\x01\x02\x03\x04\xEE"],
          ["LENGTH_OFFSET", "PKT_LENGTH", { "DATA" => "\x0A\x0B" }, "\x00\x03\x0A\x0B\xEE"],
          ["NONEMPTY_DEFAULT", "DATA_LENGTH", {}, "\x00\x04\x01\x02\x03\x04\xEE"],
          ["NONEMPTY_DEFAULT", "DATA_LENGTH", { "DATA" => "\x0A\x0B" }, "\x00\x02\x0A\x0B\xEE"],
          ["ZERO_SIZE_AFTER", "PKT_LENGTH", {}, "\x00\x05\x01\x02\x03\x04\x05"],
          ["ZERO_SIZE_AFTER", "PKT_LENGTH", { "DATA" => "\x0A\x0B" }, "\x00\x03\x0A\x0B\x05"]
        ].each do |packet_name, length_name, params, expected|
          expect(cmd.build_cmd("TGT1", packet_name, params).buffer).to eql expected
          [length_name, length_name.downcase, length_name.to_sym].each do |given_name|
            expect(cmd.build_cmd("TGT1", packet_name, { given_name => 99 }.merge(params)).buffer).to eql expected
          end
        end
      end

      it "builds the same packet when the length defaults can't all be written up front" do
        tf = Tempfile.new('unittest')
        tf.puts 'COMMAND TGT1 MISMATCHED_SIBLING BIG_ENDIAN'
        tf.puts '  APPEND_PARAMETER DATA_LENGTH 16 UINT 0 65535 4'
        tf.puts '  APPEND_PARAMETER DATA 32 BLOCK 0x01020304'
        tf.puts '    VARIABLE_BIT_SIZE DATA_LENGTH'
        tf.puts '  APPEND_PARAMETER MORE_LENGTH 16 UINT 0 65535 0'
        tf.puts '  APPEND_PARAMETER MORE 16 BLOCK 0x0506'
        tf.puts '    VARIABLE_BIT_SIZE MORE_LENGTH'
        tf.puts 'COMMAND TGT1 CONVERTED_LENGTH BIG_ENDIAN'
        tf.puts '  APPEND_PARAMETER DATA_LENGTH 16 UINT 0 65535 4'
        tf.puts '    POLY_WRITE_CONVERSION 0 1'
        tf.puts '  APPEND_PARAMETER DATA 32 BLOCK 0x01020304'
        tf.puts '    VARIABLE_BIT_SIZE DATA_LENGTH'
        tf.puts 'COMMAND TGT1 QUIC BIG_ENDIAN'
        tf.puts '  APPEND_PARAMETER DATA_LENGTH 2 UINT 0 3 1'
        tf.puts '  APPEND_PARAMETER DATA 14 UINT 0 16383 1000'
        tf.puts '    VARIABLE_BIT_SIZE DATA_LENGTH'
        tf.puts '  APPEND_PARAMETER TRAILER 8 UINT 0 255 0xEE'
        tf.close

        pc = PacketConfig.new
        pc.process_file(tf.path, "TGT1")
        cmd = Commands.new(pc)
        tf.unlink

        [
          ["MISMATCHED_SIBLING", "DATA_LENGTH", { "DATA" => "\x0A\x0B" }],
          ["CONVERTED_LENGTH", "DATA_LENGTH", { "DATA" => "\x0A\x0B" }],
          ["QUIC", "DATA_LENGTH", { "DATA" => 2000 }]
        ].each do |packet_name, length_name, params|
          left_out = cmd.build_cmd("TGT1", packet_name, params)
          given = cmd.build_cmd("TGT1", packet_name, { length_name => 1 }.merge(params))
          expect(left_out.read("DATA")).to eql params["DATA"]
          expect(given.buffer).to eql left_out.buffer
        end
      end

      it "builds a command after identifying a shorter one" do
        tf = Tempfile.new('unittest')
        tf.puts 'COMMAND TGT1 PKT BIG_ENDIAN'
        tf.puts '  APPEND_ID_PARAMETER ID 8 UINT 1 1 1'
        tf.puts '  APPEND_PARAMETER DATA_LENGTH 8 UINT 0 255 4'
        tf.puts '  APPEND_PARAMETER DATA 32 BLOCK 0x01020304'
        tf.puts '    VARIABLE_BIT_SIZE DATA_LENGTH'
        tf.puts '  APPEND_PARAMETER MORE_LENGTH 8 UINT 0 255 2'
        tf.puts '  APPEND_PARAMETER MORE 16 BLOCK 0x0506'
        tf.puts '    VARIABLE_BIT_SIZE MORE_LENGTH'
        tf.puts '  APPEND_PARAMETER REST 0 BLOCK 0x07'
        tf.puts 'COMMAND TGT1 WRONG_DEFAULT BIG_ENDIAN'
        tf.puts '  APPEND_ID_PARAMETER ID 8 UINT 2 2 2'
        tf.puts '  APPEND_PARAMETER DATA_LENGTH 8 UINT 0 255 0'
        tf.puts '  APPEND_PARAMETER DATA 32 BLOCK 0x01020304'
        tf.puts '    VARIABLE_BIT_SIZE DATA_LENGTH'
        tf.puts '  APPEND_PARAMETER TRAILER 8 UINT 0 255 0xEE'
        tf.close

        pc = PacketConfig.new
        pc.process_file(tf.path, "TGT1")
        cmd = Commands.new(pc)
        tf.unlink

        expect(cmd.identify("\x01\x01\x0A\x01\x0B", ["TGT1"]).read("MORE")).to eql "\x0B"
        expect(cmd.build_cmd("TGT1", "PKT", { "DATA_LENGTH" => 4 }).buffer).to eql "\x01\x04\x01\x02\x03\x04\x02\x05\x06\x07"

        cmd.identify("\x02\x04\x01\x02\x03\x04\xEE", ["TGT1"]).write("DATA", "\x0A")
        expect(cmd.build_cmd("TGT1", "WRONG_DEFAULT", { "DATA_LENGTH" => 4 }).buffer).to eql "\x02\x04\x01\x02\x03\x04\xEE"
      end

      it "accepts a given length field which can't be written early" do
        tf = Tempfile.new('unittest')
        tf.puts 'COMMAND TGT1 STATE_LENGTH BIG_ENDIAN'
        tf.puts '  APPEND_PARAMETER DATA_LENGTH 8 UINT 0 255 0'
        tf.puts '    STATE FOUR 4'
        tf.puts '  APPEND_PARAMETER DATA 32 BLOCK 0x01020304'
        tf.puts '    VARIABLE_BIT_SIZE DATA_LENGTH'
        tf.puts 'COMMAND TGT1 DEPENDENT_LENGTH BIG_ENDIAN'
        tf.puts '  APPEND_PARAMETER SCALE 8 UINT 0 255 1'
        tf.puts '  APPEND_PARAMETER DATA_LENGTH 8 UINT 0 255 4'
        tf.puts '    GENERIC_WRITE_CONVERSION_START'
        tf.puts '      value / packet.read("SCALE")'
        tf.puts '    GENERIC_WRITE_CONVERSION_END'
        tf.puts '  APPEND_PARAMETER DATA 32 BLOCK 0x01020304'
        tf.puts '    VARIABLE_BIT_SIZE DATA_LENGTH'
        tf.puts 'COMMAND TGT1 JSON_HEADER BIG_ENDIAN'
        tf.puts '  ACCESSOR JsonAccessor'
        tf.puts '  APPEND_PARAMETER LEN 32 UINT 0 255 4'
        tf.puts '    KEY $.len'
        tf.puts '  TEMPLATE {"len":4}'
        tf.puts 'COMMAND TGT1 HEADER_LENGTH BIG_ENDIAN'
        tf.puts '  APPEND_STRUCTURE HDR 72 CMD TGT1 JSON_HEADER'
        tf.puts '  APPEND_PARAMETER DATA 32 BLOCK 0x01020304'
        tf.puts '    VARIABLE_BIT_SIZE HDR.LEN'
        tf.puts 'COMMAND TGT1 NESTED_LENGTH BIG_ENDIAN'
        tf.puts '  APPEND_PARAMETER SIZE 2 UINT 0 3 1'
        tf.puts '  APPEND_PARAMETER DATA_LENGTH 14 UINT 0 16383 4'
        tf.puts '    VARIABLE_BIT_SIZE SIZE'
        tf.puts '  APPEND_PARAMETER DATA 32 BLOCK 0x01020304'
        tf.puts '    VARIABLE_BIT_SIZE DATA_LENGTH'
        tf.close

        pc = PacketConfig.new
        pc.process_file(tf.path, "TGT1")
        cmd = Commands.new(pc)
        tf.unlink

        params = { "DATA_LENGTH" => 2, "DATA" => "\x0A\x0B" }
        # The bytes after the data are left over because a length matching a state value isn't supported
        expect(cmd.build_cmd("TGT1", "STATE_LENGTH", params).buffer).to eql "\x02\x0A\x0B\x00\x00\x00\x00"
        expect(cmd.build_cmd("TGT1", "DEPENDENT_LENGTH", params).buffer).to eql "\x01\x02\x0A\x0B"
        command = cmd.build_cmd("TGT1", "HEADER_LENGTH", { "HDR.LEN" => 4 })
        expect(command.buffer).to eql "{\"len\":4}\x01\x02\x03\x04"
        command = cmd.build_cmd("TGT1", "NESTED_LENGTH", { "DATA_LENGTH" => 4 })
        expect(command.read("DATA")).to eql "\x01\x02\x03\x04"
      end

      it "only moves the items after a resized item" do
        tf = Tempfile.new('unittest')
        tf.puts 'COMMAND TGT1 EMPTY_BEFORE BIG_ENDIAN'
        tf.puts '  APPEND_PARAMETER NAME_LENGTH 8 UINT 0 255 0'
        tf.puts '  APPEND_PARAMETER DATA_LENGTH 8 UINT 0 255 4'
        tf.puts '  APPEND_PARAMETER NAME 0 BLOCK ""'
        tf.puts '    VARIABLE_BIT_SIZE NAME_LENGTH'
        tf.puts '  APPEND_PARAMETER DATA 32 BLOCK 0x01'
        tf.puts '    VARIABLE_BIT_SIZE DATA_LENGTH'
        tf.puts 'COMMAND TGT1 SHARED_OFFSET BIG_ENDIAN'
        tf.puts '  PARAMETER DATA_LENGTH 0 8 UINT 0 255 0'
        tf.puts '  PARAMETER TRAILER 8 8 UINT 0 255 0xEE'
        tf.puts '  PARAMETER DATA 8 0 BLOCK 0x0102'
        tf.puts '    VARIABLE_BIT_SIZE DATA_LENGTH'
        tf.close

        pc = PacketConfig.new
        pc.process_file(tf.path, "TGT1")
        cmd = Commands.new(pc)
        tf.unlink

        command = cmd.build_cmd("TGT1", "EMPTY_BEFORE", { "DATA_LENGTH" => 4, "NAME" => "\x0A\x0B" })
        expect(command.buffer).to eql "\x02\x01\x0A\x0B\x01"

        command = cmd.build_cmd("TGT1", "SHARED_OFFSET", { "DATA" => "\x0A\x0B", "TRAILER" => 5 })
        expect(command.buffer).to eql "\x02\x0A\x0B\x05"
      end

      it "ignores a length field default which doesn't describe the defined size" do
        tf = Tempfile.new('unittest')
        tf.puts 'COMMAND TGT1 ZERO_SIZE BIG_ENDIAN'
        tf.puts '  APPEND_PARAMETER DATA_LENGTH 16 UINT 0 65535 4'
        tf.puts '  APPEND_PARAMETER DATA 0 BLOCK 0x01020304'
        tf.puts '    VARIABLE_BIT_SIZE DATA_LENGTH'
        tf.puts '  APPEND_PARAMETER TRAILER 8 UINT 0 255 0xEE'
        tf.puts 'COMMAND TGT1 UNUSABLE_DEFAULT BIG_ENDIAN'
        tf.puts '  APPEND_PARAMETER DATA_LENGTH 8 UINT 0 255 999'
        tf.puts '  APPEND_PARAMETER DATA 0 BLOCK 0x01'
        tf.puts '    VARIABLE_BIT_SIZE DATA_LENGTH'
        tf.puts 'COMMAND TGT1 LENGTH_LAST BIG_ENDIAN'
        tf.puts '  APPEND_PARAMETER DATA 0 BLOCK 0x01020304'
        tf.puts '    VARIABLE_BIT_SIZE DATA_LENGTH'
        tf.puts '  APPEND_PARAMETER DATA_LENGTH 16 UINT 0 65535 0'
        tf.puts 'COMMAND TGT1 MIXED BIG_ENDIAN'
        tf.puts '  APPEND_PARAMETER NAME 8 STRING a'
        tf.puts '    VARIABLE_BIT_SIZE NAME_LENGTH'
        tf.puts '  APPEND_PARAMETER DATA_LENGTH 8 UINT 0 255 0'
        tf.puts '  APPEND_PARAMETER DATA 32 BLOCK 0x01020304'
        tf.puts '    VARIABLE_BIT_SIZE DATA_LENGTH'
        tf.puts '  APPEND_PARAMETER NAME_LENGTH 16 UINT 0 65535 1'
        tf.puts '  APPEND_PARAMETER REST 0 BLOCK 0x05'
        tf.puts 'COMMAND TGT1 SHORT_DEFAULT BIG_ENDIAN'
        tf.puts '  APPEND_PARAMETER PKT_LENGTH 16 UINT 0 65535 3'
        tf.puts '  APPEND_PARAMETER DATA 32 BLOCK 0x0102'
        tf.puts '    VARIABLE_BIT_SIZE PKT_LENGTH 8 -8'
        tf.puts 'COMMAND TGT1 WRONG_DEFAULT BIG_ENDIAN'
        tf.puts '  APPEND_PARAMETER DATA_LENGTH 8 UINT 0 255 10'
        tf.puts '  APPEND_PARAMETER DATA 32 BLOCK 0x01020304'
        tf.puts '    VARIABLE_BIT_SIZE DATA_LENGTH'
        tf.puts 'COMMAND TGT1 PARTLY_WRITABLE BIG_ENDIAN'
        tf.puts '  APPEND_PARAMETER NAME 16 BLOCK 0x0102'
        tf.puts '    VARIABLE_BIT_SIZE NAME_LENGTH'
        tf.puts '  APPEND_PARAMETER DATA_LENGTH 8 UINT 0 255 0'
        tf.puts '    STATE FOUR 4'
        tf.puts '  APPEND_PARAMETER DATA 32 BLOCK 0x01020304'
        tf.puts '    VARIABLE_BIT_SIZE DATA_LENGTH'
        tf.puts '  APPEND_PARAMETER NAME_LENGTH 8 UINT 0 255 2'
        tf.puts '  APPEND_PARAMETER REST 0 BLOCK 0x05'
        tf.puts 'COMMAND TGT1 OTHER_STATE BIG_ENDIAN'
        tf.puts '  APPEND_PARAMETER DATA_LENGTH 8 UINT 0 255 0'
        tf.puts '    STATE NINE 9'
        tf.puts '  APPEND_PARAMETER DATA 32 BLOCK 0x01020304'
        tf.puts '    VARIABLE_BIT_SIZE DATA_LENGTH'
        tf.puts 'COMMAND TGT1 ZERO_DEFAULT BIG_ENDIAN'
        tf.puts '  APPEND_PARAMETER DATA_LENGTH 16 UINT 0 65535 0'
        tf.puts '  APPEND_PARAMETER DATA 32 BLOCK 0x00000000'
        tf.puts '    VARIABLE_BIT_SIZE DATA_LENGTH'
        tf.puts 'COMMAND TGT1 ZERO_DEFAULT_OFFSET BIG_ENDIAN'
        tf.puts '  APPEND_PARAMETER DATA_LENGTH 16 UINT 0 65535 0'
        tf.puts '  APPEND_PARAMETER DATA 32 BLOCK 0x00000000'
        tf.puts '    VARIABLE_BIT_SIZE DATA_LENGTH 8 -8'
        tf.puts 'COMMAND TGT1 SHORT_LENGTH_LAST BIG_ENDIAN'
        tf.puts '  APPEND_PARAMETER DATA 32 STRING ab'
        tf.puts '    VARIABLE_BIT_SIZE DATA_LENGTH'
        tf.puts '  APPEND_PARAMETER DATA_LENGTH 16 UINT 0 65535 4'
        tf.puts 'COMMAND TGT1 QUIC BIG_ENDIAN'
        tf.puts '  APPEND_PARAMETER DATA_LENGTH 2 UINT 0 3 0'
        tf.puts '  APPEND_PARAMETER DATA 14 UINT 0 16383 5'
        tf.puts '    VARIABLE_BIT_SIZE DATA_LENGTH'
        tf.puts 'COMMAND TGT1 TWO_LENGTHS BIG_ENDIAN'
        tf.puts '  APPEND_PARAMETER DATA_LENGTH 16 UINT 0 65535 0'
        tf.puts '  APPEND_PARAMETER DATA 32 BLOCK 0x01020304'
        tf.puts '    VARIABLE_BIT_SIZE DATA_LENGTH'
        tf.puts '  APPEND_PARAMETER MORE_LENGTH 16 UINT 0 65535 0'
        tf.puts '  APPEND_PARAMETER MORE 16 BLOCK 0x0506'
        tf.puts '    VARIABLE_BIT_SIZE MORE_LENGTH'
        tf.puts '  APPEND_PARAMETER TRAILER 8 UINT 0 255 0xEE'
        tf.close

        pc = PacketConfig.new
        pc.process_file(tf.path, "TGT1")
        cmd = Commands.new(pc)
        tf.unlink

        [
          ["ZERO_SIZE", "DATA_LENGTH", {}, "\x00\x04\x01\x02\x03\x04\xEE"],
          ["ZERO_SIZE", "DATA_LENGTH", { "DATA" => "\x0A\x0B" }, "\x00\x02\x0A\x0B\xEE"],
          ["UNUSABLE_DEFAULT", "DATA_LENGTH", {}, "\x01\x01"],
          ["LENGTH_LAST", "DATA_LENGTH", {}, "\x01\x02\x03\x04\x00\x04"],
          ["MIXED", "DATA_LENGTH", {}, "a\x04\x01\x02\x03\x04\x00\x01\x05"],
          ["PARTLY_WRITABLE", "DATA_LENGTH", {}, "\x01\x02\x04\x01\x02\x03\x04\x02\x05"],
          ["OTHER_STATE", "DATA_LENGTH", { "DATA" => "\x0A\x0B" }, "\x02\x0A\x0B"],
          ["SHORT_DEFAULT", "PKT_LENGTH", { "DATA" => "\x0A\x0B" }, "\x00\x03\x0A\x0B"],
          ["WRONG_DEFAULT", "DATA_LENGTH", { "DATA" => "\x0A\x0B" }, "\x02\x0A\x0B"],
          ["ZERO_DEFAULT", "DATA_LENGTH", { "DATA" => "\x0A\x0B" }, "\x00\x02\x0A\x0B"],
          ["ZERO_DEFAULT_OFFSET", "DATA_LENGTH", { "DATA" => "\x0A\x0B" }, "\x00\x03\x0A\x0B"],
          ["SHORT_LENGTH_LAST", "DATA_LENGTH", {}, "ab\x00\x02"],
          ["QUIC", "DATA_LENGTH", { "DATA" => 3 }, "\x03"],
          ["TWO_LENGTHS", "DATA_LENGTH", { "DATA" => "\x0A\x0B" }, "\x00\x02\x0A\x0B\x00\x02\x05\x06\xEE"]
        ].each do |packet_name, length_name, params, expected|
          expect(cmd.build_cmd("TGT1", packet_name, params).buffer).to eql expected
          expect(cmd.build_cmd("TGT1", packet_name, { length_name => 1 }.merge(params)).buffer).to eql expected
        end

        params = { "DATA_LENGTH" => 1, "MORE_LENGTH" => 1, "DATA" => "\x0A\x0B" }
        expect(cmd.build_cmd("TGT1", "TWO_LENGTHS", params).buffer).to eql "\x00\x02\x0A\x0B\x00\x02\x05\x06\xEE"
      end

      it "restores the defaults of a structure's items named like a given length field" do
        tf = Tempfile.new('unittest')
        tf.puts 'COMMAND TGT1 INNER BIG_ENDIAN'
        tf.puts '  APPEND_PARAMETER DATA_LENGTH 8 UINT 0 255 7'
        tf.puts '  APPEND_PARAMETER VALUE 8 UINT 0 255 9'
        tf.puts 'COMMAND TGT1 OUTER BIG_ENDIAN'
        tf.puts '  APPEND_PARAMETER DATA_LENGTH 8 UINT 0 255 4'
        tf.puts '  APPEND_PARAMETER DATA 32 BLOCK 0x01020304'
        tf.puts '    VARIABLE_BIT_SIZE DATA_LENGTH'
        tf.puts '  APPEND_STRUCTURE HDR 16 CMD TGT1 INNER'
        tf.close

        pc = PacketConfig.new
        pc.process_file(tf.path, "TGT1")
        cmd = Commands.new(pc)
        tf.unlink

        # Given first because the structure keeps its values between builds
        [{ "DATA_LENGTH" => 1 }, {}].each do |params|
          expect(cmd.build_cmd("TGT1", "OUTER", params).buffer).to eql "\x04\x01\x02\x03\x04\x07\x09"
        end
      end

      it "keeps the data of different sized items sharing a length field" do
        tf = Tempfile.new('unittest')
        tf.puts 'COMMAND TGT1 SHARED BIG_ENDIAN'
        tf.puts '  APPEND_PARAMETER DATA_LENGTH 8 UINT 0 255 2'
        tf.puts '  APPEND_PARAMETER DATA 16 BLOCK 0x0102'
        tf.puts '    VARIABLE_BIT_SIZE DATA_LENGTH'
        tf.puts '  APPEND_PARAMETER MORE 32 BLOCK 0x05060708'
        tf.puts '    VARIABLE_BIT_SIZE DATA_LENGTH'
        tf.close

        pc = PacketConfig.new
        pc.process_file(tf.path, "TGT1")
        cmd = Commands.new(pc)
        tf.unlink

        params = { "DATA" => "\x0A\x0B", "MORE" => "\x0C\x0D" }
        [params, { "DATA_LENGTH" => 2 }.merge(params)].each do |given|
          expect(cmd.build_cmd("TGT1", "SHARED", given).buffer).to include("\x0C\x0D")
        end
      end

      it "correctly builds multiple variable_bit_size array commands without template corruption" do
        # Array writes modify the packet's items, so each build needs its own deep copy
        tf = Tempfile.new('unittest')
        tf.puts 'COMMAND TGT1 VARARRAYS BIG_ENDIAN'
        tf.puts '  APPEND_PARAMETER ARRAY1_LENGTH 32 UINT 0 100 0'
        tf.puts '  APPEND_ARRAY_PARAMETER ARRAY1 8 UINT 0'
        tf.puts '    VARIABLE_BIT_SIZE ARRAY1_LENGTH 8 0'
        tf.puts '  APPEND_PARAMETER ARRAY2_LENGTH 32 UINT 0 100 0'
        tf.puts '  APPEND_ARRAY_PARAMETER ARRAY2 8 UINT 0'
        tf.puts '    VARIABLE_BIT_SIZE ARRAY2_LENGTH 8 0'
        tf.close

        pc = PacketConfig.new
        pc.process_file(tf.path, "TGT1")
        cmd = Commands.new(pc)
        tf.unlink

        command1 = cmd.build_cmd("TGT1", "VARARRAYS", {
          "ARRAY1" => [0x01, 0x02, 0x03],
          "ARRAY2" => [0x04, 0x05]
        }, false, false)

        expect(command1.length).to eql 13
        expect(command1.read("ARRAY1_LENGTH")).to eql 3
        expect(command1.read("ARRAY1")).to eql [0x01, 0x02, 0x03]
        expect(command1.read("ARRAY2_LENGTH")).to eql 2
        expect(command1.read("ARRAY2")).to eql [0x04, 0x05]

        buffer = command1.buffer
        expect(buffer[0..3]).to eql "\x00\x00\x00\x03"
        expect(buffer[4..6]).to eql "\x01\x02\x03"
        expect(buffer[7..10]).to eql "\x00\x00\x00\x02"
        expect(buffer[11..12]).to eql "\x04\x05"

        command2 = cmd.build_cmd("TGT1", "VARARRAYS", {
          "ARRAY1" => [0xAA],
          "ARRAY2" => [0xBB, 0xCC, 0xDD, 0xEE]
        }, false, false)

        expect(command2.length).to eql 13
        expect(command2.read("ARRAY1_LENGTH")).to eql 1
        expect(command2.read("ARRAY1")).to eql [0xAA]
        expect(command2.read("ARRAY2_LENGTH")).to eql 4
        expect(command2.read("ARRAY2")).to eql [0xBB, 0xCC, 0xDD, 0xEE]

        expect(command1.read("ARRAY1")).to eql [0x01, 0x02, 0x03]
        expect(command1.read("ARRAY2")).to eql [0x04, 0x05]
      end
    end
  end
end
