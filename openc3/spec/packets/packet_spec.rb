# encoding: ascii-8bit

# Copyright 2022 Ball Aerospace & Technologies Corp.
# All Rights Reserved.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
# See LICENSE.md for more details.
#
# Modified by OpenC3, Inc.
# All changes Copyright 2026, OpenC3, Inc.
# All Rights Reserved
#
# This file may also be used under the terms of a commercial license
# if purchased from OpenC3, Inc.
#
# A portion of this file was funded by Blue Origin Enterprises, L.P.
# See https://github.com/OpenC3/cosmos/pull/1953

require 'spec_helper'
require 'openc3'
require 'openc3/packets/packet'
require 'openc3/conversions/generic_conversion'

module OpenC3
  describe Packet do
    describe "initialize", no_ext: true do
      it "initializes the instance variables" do
        pkt = Packet.new("TGT", "PKT", :LITTLE_ENDIAN, "Description", "\x00\x01")
        expect(pkt.target_name).to eql "TGT"
        expect(pkt.packet_name).to eql "PKT"
        expect(pkt.default_endianness).to eql :LITTLE_ENDIAN
        expect(pkt.description).to eql "Description"
        expect(pkt.buffer).to eql "\x00\x01"
      end
    end

    describe "packed?" do
      it "is true when each item starts where the one before it ends" do
        pkt = Packet.new("TGT", "PKT")
        pkt.append_item("LEN", 8, :UINT)
        pkt.append_item("VALUE", 16, :UINT)
        expect(pkt.packed?).to be true
      end

      it "is false when an item after a zero sized item doesn't start where it does" do
        pkt = Packet.new("TGT", "PKT")
        pkt.append_item("LEN", 8, :UINT)
        pkt.append_item("DATA", 0, :BLOCK)
        pkt.define_item("TAIL", 24, 8, :UINT)
        expect(pkt.packed?).to be false
      end
    end

    describe "template=" do
      it "sets the template" do
        p = Packet.new("tgt", "pkt")
        p.template = "\x00\x01\x02\x03"
        expect(p.template).to eql "\x00\x01\x02\x03"

        p.template = nil
        expect(p.template).to eql nil
      end

      it "complains if the given template is not a String" do
        p = Packet.new("tgt", "pkt")
        expect { p.template = 1 }.to raise_error(ArgumentError, "template must be a String but is a Integer")
      end

      it "runs processors if present" do
        p = Packet.new("tgt", "pkt")
        p.processors['processor'] = double("call", :call => true)
        p.buffer = "\x00\x01\x02\x03"
      end
    end

    describe "buffer=" do
      it "sets the buffer" do
        p = Packet.new("tgt", "pkt")
        p.buffer = "\x00\x01\x02\x03"
        expect(p.buffer).to eql "\x00\x01\x02\x03"
      end

      it "complains if the given buffer is too big" do
        capture_io do |stdout|
          p = Packet.new("tgt", "pkt")
          p.append_item("test1", 16, :UINT)

          p.buffer = "\x00\x00\x00"
          expect(stdout.string).to match(/TGT PKT received with actual packet length of 3 but defined length of 2/)
        end
      end

      it "raises and keeps the previous buffer when a variable size is larger than the buffer" do
        p = Packet.new("tgt", "pkt")
        p.append_item("LENGTH", 32, :UINT)
        item = p.append_item("DATA", 0, :BLOCK)
        item.variable_bit_size = { 'length_item_name' => 'LENGTH', 'length_bits_per_count' => 8, 'length_value_bit_offset' => 0 }
        p.set_item(item)
        p.append_item("TRAILER", 32, :UINT)
        p.buffer = [2].pack("N") + "\x01\x02" + [0xDEADBEEF].pack("N")

        expect { p.buffer = [65536].pack("N") + "\x03\x04" + [0x11111111].pack("N") }.to raise_error(VariableBitSizeError)
        expect(p.read("LENGTH")).to eql 2
        expect(p.read("TRAILER")).to eql 0xDEADBEEF
      end

      def converted_length_packet
        p = Packet.new("tgt", "pkt")
        length = p.append_item("LENGTH", 32, :UINT)
        length.read_conversion = GenericConversion.new("value")
        item = p.append_item("DATA", 0, :BLOCK)
        item.variable_bit_size = { 'length_item_name' => 'LENGTH', 'length_bits_per_count' => 8, 'length_value_bit_offset' => 0 }
        p.set_item(item)
        p.append_item("TRAILER", 32, :UINT)
        p
      end

      it "keeps the previous buffer when a converted length is larger than the buffer" do
        p = converted_length_packet()
        good_buffer = [2].pack("N") + "\x01\x02" + [0xDEADBEEF].pack("N")
        p.buffer = good_buffer

        expect { p.buffer = [65536].pack("N") + "\x03\x04" + [0x11111111].pack("N") }.to raise_error(VariableBitSizeError)
        expect(p.buffer).to eql good_buffer
        expect(p.read("LENGTH")).to eql 2
        expect(p.read("TRAILER")).to eql 0xDEADBEEF

        # The next good buffer is laid out with its own length
        p.buffer = [1].pack("N") + "\x05" + [0xCAFEBABE].pack("N")
        expect(p.read("DATA")).to eql "\x05"
        expect(p.read("TRAILER")).to eql 0xCAFEBABE
      end

      it "lays out a new buffer with its own converted length after the old one was read" do
        p = converted_length_packet()
        p.buffer = [2].pack("N") + "\x01\x02" + [0xDEADBEEF].pack("N")
        expect(p.read("LENGTH")).to eql 2 # Caches the converted length

        p.buffer = [1].pack("N") + "\x05" + [0xCAFEBABE].pack("N")
        expect(p.read("DATA")).to eql "\x05"
        expect(p.read("TRAILER")).to eql 0xCAFEBABE
      end

      it "raises and unsets the buffer when the previous buffer can't be restored" do
        p = Packet.new("tgt", "pkt")
        p.append_item("LENGTH", 32, :UINT)
        item = p.append_item("DATA", 0, :BLOCK)
        item.variable_bit_size = { 'length_item_name' => 'LENGTH', 'length_bits_per_count' => 8, 'length_value_bit_offset' => 0 }
        p.set_item(item)
        p.append_item("TRAILER", 32, :UINT)
        capture_io do |_stdout|
          # Too short to hold LENGTH, which is logged and kept
          p.buffer = "\x00\x01"
        end
        expect(p.buffer(false)).to eql "\x00\x01"

        expect { p.buffer = [65536].pack("N") + "\x03\x04" + [0x11111111].pack("N") }.to raise_error(VariableBitSizeError)
        expect(p.get_item("TRAILER").bit_offset).to eql 32
        expect(p.buffer(false)).to_not include("\x03\x04")
      end

      it "does not complain if array with size 0" do
        capture_io do |stdout|
          p = Packet.new("tgt", "pkt")
          p.append_item("test1", 8, :UINT)
          p.append_item("test2", 16, :UINT, 0)
          p.define_item("test3", -8, 8, :UINT)
          p.buffer = "\xAA\x00\x00\x01\x01\x55"
          expect(stdout.string).to_not match(/TGT PKT received with actual packet length/)
        end
      end

      it "runs processors if present" do
        p = Packet.new("tgt", "pkt")
        p.processors['processor'] = double("call", :call => true)
        p.buffer = "\x00\x01\x02\x03"
      end
    end

    describe "target_name=", no_ext: true do
      it "sets the target_name to an uppercase String" do
        p = Packet.new("tgt", "pkt")
        expect(p.target_name).to eql "TGT"
      end

      it "sets target_name to nil" do
        p = Packet.new(nil, "pkt")
        expect(p.target_name).to be_nil
      end

      it "complains about non String target_names" do
        expect { Packet.new(5.1, "pkt") }.to raise_error(ArgumentError, "target_name must be a String but is a Float")
      end
    end

    describe "packet_name=", no_ext: true do
      it "sets the packet_name to an uppercase String" do
        p = Packet.new("tgt", "pkt")
        expect(p.packet_name).to eql "PKT"
      end

      it "sets packet_name to nil" do
        p = Packet.new("tgt", nil)
        expect(p.packet_name).to be_nil
      end

      it "complains about non String packet_names" do
        expect { Packet.new("tgt", 5.1) }.to raise_error(ArgumentError, "packet_name must be a String but is a Float")
      end
    end

    describe "description=", no_ext: true do
      it "sets the description to a String" do
        p = Packet.new("tgt", "pkt", :BIG_ENDIAN, "This is a description")
        expect(p.description).to eql "This is a description"
      end

      it "sets description to nil" do
        p = Packet.new("tgt", "pkt")
        p.description = nil
        expect(p.description).to be_nil
      end

      it "complains about non String descriptions" do
        p = Packet.new("tgt", "pkt")
        expect { p.description = 5.1 }.to raise_error(ArgumentError, "description must be a String but is a Float")
      end
    end

    describe "set_received_time_fast" do
      it "sets the received_time to a Time" do
        p = Packet.new("tgt", "pkt")
        t = Time.now
        p.set_received_time_fast(t)
        expect(p.received_time).to eql t
      end

      it "sets received_time to nil" do
        p = Packet.new("tgt", "pkt")
        p.received_time = nil
        expect(p.received_time).to be_nil
      end

      it "complains about non Time received_times" do
        p = Packet.new("tgt", "pkt")
        expect { p.received_time = "1pm" }.to raise_error(ArgumentError, "received_time must be a Time but is a String")
      end
    end

    describe "received_time=", no_ext: true do
      it "sets the received_time to a Time" do
        p = Packet.new("tgt", "pkt")
        t = Time.now
        p.received_time = t
        expect(p.received_time).to eql t
      end

      it "sets received_time to nil" do
        p = Packet.new("tgt", "pkt")
        p.received_time = nil
        expect(p.received_time).to be_nil
      end

      it "complains about non Time received_times" do
        p = Packet.new("tgt", "pkt")
        expect { p.received_time = "1pm" }.to raise_error(ArgumentError, "received_time must be a Time but is a String")
      end
    end

    describe "received_count=", no_ext: true do
      it "sets the received_count to a Fixnum" do
        p = Packet.new("tgt", "pkt")
        p.received_count = 10
        expect(p.received_count).to eql 10
      end

      it "complains about nil received_count" do
        p = Packet.new("tgt", "pkt")
        expect { p.received_count = nil }.to raise_error(ArgumentError, "received_count must be an Integer but is a NilClass")
      end

      it "complains about non Fixnum received_counts" do
        p = Packet.new("tgt", "pkt")
        expect { p.received_count = "5" }.to raise_error(ArgumentError, "received_count must be an Integer but is a String")
      end
    end

    describe "hazardous_description=" do
      it "sets the hazardous_description to a String" do
        p = Packet.new("tgt", "pkt")
        p.hazardous_description = "This is a description"
        expect(p.hazardous_description).to eql "This is a description"
      end

      it "sets hazardous_description to nil" do
        p = Packet.new("tgt", "pkt")
        p.hazardous_description = nil
        expect(p.hazardous_description).to be_nil
      end

      it "complains about non String hazardous_descriptions" do
        p = Packet.new("tgt", "pkt")
        expect { p.hazardous_description = 5.1 }.to raise_error(ArgumentError, "hazardous_description must be a String but is a Float")
      end
    end

    describe "given_values=" do
      it "sets the given_values to a Hash" do
        p = Packet.new("tgt", "pkt")
        gv = {}
        p.given_values = gv
        expect(p.given_values).to eql gv
      end

      it "sets given_values to nil" do
        p = Packet.new("tgt", "pkt")
        p.given_values = nil
        expect(p.given_values).to be_nil
      end

      it "complains about non Hash given_valuess" do
        p = Packet.new("tgt", "pkt")
        expect { p.given_values = [] }.to raise_error(ArgumentError, "given_values must be a Hash but is a Array")
      end
    end

    describe "meta" do
      it "allows adding items to the meta hash" do
        p = Packet.new("tgt", "pkt")
        p.meta['TYPE'] = 'float32'
        expect(p.meta['TYPE']).to eql 'float32'
      end
    end

    describe "limits_change_callback=" do
      it "sets the limits_change_callback to something that responds to call" do
        p = Packet.new("tgt", "pkt")
        callback = Object.new
        allow(callback).to receive(:call)
        expect { p.limits_change_callback = callback }.to_not raise_error
      end

      it "sets limits_change_callback to nil" do
        p = Packet.new("tgt", "pkt")
        expect { p.limits_change_callback = nil }.to_not raise_error
      end

      it "complains about non #call limits_change_callbacks" do
        p = Packet.new("tgt", "pkt")
        expect { p.limits_change_callback = "" }.to raise_error(ArgumentError, "limits_change_callback must respond to call")
      end
    end

    describe "define_item" do
      it "takes a format_string, read_conversion, write_conversion, and id_value" do
        p = Packet.new("tgt", "pkt")
        rc = GenericConversion.new("value / 2")
        wc = GenericConversion.new("value * 2")
        p.define_item("item", 0, 32, :FLOAT, nil, :BIG_ENDIAN, :ERROR, "%5.1f", rc, wc, 5)
        i = p.get_item("ITEM")
        expect(i.format_string).to eql "%5.1f"
        expect(i.read_conversion.to_s).to eql rc.to_s
        expect(i.write_conversion.to_s).to eql wc.to_s
        expect(i.id_value).to eql 5.0
      end

      it "initializes format_string, read_conversion, write_conversion, and id_value to nil" do
        p = Packet.new("tgt", "pkt")
        p.define_item("item", 0, 32, :FLOAT)
        i = p.get_item("ITEM")
        expect(i.format_string).to be_nil
        expect(i.read_conversion).to be_nil
        expect(i.write_conversion).to be_nil
        expect(i.id_value).to be_nil
      end

      it "handles blocks and size 0" do
        p = Packet.new("tgt", "pkt")
        p.restore_defaults
        p.enable_method_missing
        p.append_item("ccsdsheader", 32, :UINT)
        p.append_item("ccsdslength", 16, :UINT)
        p.append_item("timesec", 32, :UINT)
        p.append_item("timeus", 32, :UINT)
        p.append_item("pktid", 16, :UINT)
        p.append_item("block", 8000, :BLOCK)
        p.append_item("image", 0, :BLOCK)
        p.define_item("bytes", 128, 32, :UINT)
        p.define_item("derived", 0, 0, :DERIVED)
        data = "\xDE\xAD\xBE\xEF\x55\x55\x00\x01\x02\x03\x04\x05\x06\x07\x08\x09"
        data += Array.new(1000) { Array(0..15).sample }.pack("C*")
        image_data = File.read(File.join(SPEC_DIR, 'install', 'config', 'targets', 'INST', 'public', 'spiral.jpg'), mode: "rb")
        @image = Base64.encode64(image_data)
        data += @image

        5.times do
          p.buffer = data
          expect(p.read("ccsdsheader")).to eql 0xDEADBEEF
          expect(p.read("ccsdslength")).to eql 0x5555
          expect(p.read("timesec")).to eql 0x00010203
          expect(p.read("timeus")).to eql 0x04050607
          expect(p.read("pktid")).to eql 0x0809
          expect(p.read("block").length).to eql 1000
          expect(p.read("image")).to eql @image
        end

        p.ccsdslength = 0
        5.times do |x|
          p.image = @image
          p.block = Array.new(1000) { Array(0..15).sample }.pack("C*")
          p.ccsdslength = x
          expect(p.read("ccsdsheader")).to eql 0xDEADBEEF
          expect(p.read("ccsdslength")).to eql x
          expect(p.read("timesec")).to eql 0x00010203
          expect(p.read("timeus")).to eql 0x04050607
          expect(p.read("pktid")).to eql 0x0809
          expect(p.read("block").length).to eql 1000
          expect(p.read("image")).to eql @image
        end
      end
    end

    describe "define" do
      it "adds a PacketItem to a packet" do
        p = Packet.new("tgt", "pkt")
        rc = GenericConversion.new("value / 2")
        wc = GenericConversion.new("value * 2")
        pi = PacketItem.new("item1", 0, 32, :FLOAT, :BIG_ENDIAN, nil, :ERROR)
        pi.format_string = "%5.1f"
        pi.read_conversion = rc
        pi.write_conversion = wc
        pi.state_colors = { 'RED' => 0 }
        pi.id_value = 5
        p.define(pi)
        i = p.get_item("ITEM1")
        expect(i.format_string).to eql "%5.1f"
        expect(i.read_conversion.to_s).to eql rc.to_s
        expect(i.write_conversion.to_s).to eql wc.to_s
        expect(i.id_value).to eql 5.0
        expect(p.id_items.length).to eq 1
        expect(p.id_items[0].name).to eq 'ITEM1'
        expect(p.limits_items[0].name).to eq 'ITEM1'
        expect(p.defined_length).to eql 4
      end

      it "allows PacketItems to be defined on top of each other" do
        p = Packet.new("tgt", "pkt")
        pi = PacketItem.new("item1", 0, 8, :UINT, :BIG_ENDIAN)
        p.define(pi)
        pi = PacketItem.new("item2", 0, 32, :UINT, :BIG_ENDIAN)
        p.define(pi)
        expect(p.defined_length).to eql 4
        buffer = "\x01\x02\x03\x04"
        expect(p.read_item(p.get_item("item1"), :RAW, buffer)).to eql 1
        expect(p.read_item(p.get_item("item2"), :RAW, buffer)).to eql 0x1020304
      end
    end

    describe "append_item" do
      it "takes a format_string, read_conversion, write_conversion, and id_value" do
        p = Packet.new("tgt", "pkt")
        rc = GenericConversion.new("value / 2")
        wc = GenericConversion.new("value * 2")
        p.append_item("item", 32, :FLOAT, nil, :BIG_ENDIAN, :ERROR, "%5.1f", rc, wc, 5)
        i = p.get_item("ITEM")
        expect(i.format_string).to eql "%5.1f"
        expect(i.read_conversion.to_s).to eql rc.to_s
        expect(i.write_conversion.to_s).to eql wc.to_s
        expect(i.id_value).to eql 5.0
      end

      it "initializes format_string, read_conversion, write_conversion, and id_value to nil" do
        p = Packet.new("tgt", "pkt")
        p.append_item("item", 32, :FLOAT)
        i = p.get_item("ITEM")
        expect(i.format_string).to be_nil
        expect(i.read_conversion).to be_nil
        expect(i.write_conversion).to be_nil
        expect(i.id_value).to be_nil
      end
    end

    describe "append" do
      it "adds a PacketItem to the end of a packet" do
        p = Packet.new("tgt", "pkt")
        rc = GenericConversion.new("value / 2")
        wc = GenericConversion.new("value * 2")
        pi = PacketItem.new("item1", 0, 32, :FLOAT, :BIG_ENDIAN, nil, :ERROR)
        pi.format_string = "%5.1f"
        pi.read_conversion = rc
        pi.write_conversion = wc
        pi.limits.values = { :DEFAULT => [0, 1, 2, 3] }
        pi.id_value = 5
        p.append(pi)
        i = p.get_item("ITEM1")
        expect(i.format_string).to eql "%5.1f"
        expect(i.read_conversion.to_s).to eql rc.to_s
        expect(i.write_conversion.to_s).to eql wc.to_s
        expect(i.id_value).to eql 5.0
        expect(p.id_items.length).to eq 1
        expect(p.id_items[0].name).to eq 'ITEM1'
        expect(p.limits_items[0].name).to eq 'ITEM1'
        expect(p.defined_length).to eql 4

        pi = PacketItem.new("item2", 0, 32, :FLOAT, :BIG_ENDIAN, nil, :ERROR)
        p.append(pi)
        i = p.get_item("ITEM2")
        expect(i.bit_offset).to be 32 # offset updated inside the PacketItem
        expect(i.format_string).to be nil
        expect(i.read_conversion).to be nil
        expect(i.write_conversion).to be nil
        expect(i.id_value).to be nil
        expect(p.id_items.length).to eq 1
        expect(p.defined_length).to eql 8
      end
    end

    describe "get_item" do
      it "complains if an item doesn't exist" do
        p = Packet.new("tgt", "pkt")
        expect { p.get_item("test") }.to raise_error(RuntimeError, "Item 'TGT PKT TEST' does not exist (Packet)")
      end
    end

    describe "read and read_item" do
      before(:each) do
        @p = Packet.new("tgt", "pkt")
      end

      it "complains about unknown value_type" do
        @p.append_item("item", 32, :UINT)
        i = @p.get_item("ITEM")
        expect { @p.read("ITEM", :MINE, "\x01\x02\x03\x04") }.to raise_error(ArgumentError, "Unknown value type 'MINE', must be :RAW, :CONVERTED or :FORMATTED")
        expect { @p.read("ITEM", 'MINE', "\x01\x02\x03\x04") }.to raise_error(ArgumentError, "Unknown value type 'MINE', must be :RAW, :CONVERTED or :FORMATTED")
        expect { @p.read_item(i, :MINE, "\x01\x02\x03\x04") }.to raise_error(ArgumentError, "Unknown value type 'MINE', must be :RAW, :CONVERTED or :FORMATTED")
        expect { @p.read_item(i, 'ABCDEFGHIJKLMNOPQRSTUVWXYZ', "\x01\x02\x03\x04") }.to raise_error(ArgumentError, "Unknown value type 'ABCDEFGHIJ...', must be :RAW, :CONVERTED or :FORMATTED")
        buf = Array.new(1000) { Array(0..15).sample }.pack("C*")
        expect { @p.read("ITEM", buf) }.to raise_error(ArgumentError, /Unknown value type '.*', must be :RAW, :CONVERTED or :FORMATTED/)
      end

      it "reads the RAW value" do
        @p.append_item("item", 32, :UINT)
        i = @p.get_item("ITEM")
        expect(@p.read("ITEM", :RAW, "\x01\x02\x03\x04")).to eql 0x01020304
        expect(@p.read_item(i, :RAW, "\x01\x02\x03\x04")).to eql 0x01020304
        expect(@p.read_item(i, :RAW, "\x01\x02\x03\x04", 5)).to eql 5
      end

      it "reads the CONVERTED value" do
        @p.append_item("item", 8, :UINT)
        i = @p.get_item("ITEM")
        expect(@p.read("ITEM", :CONVERTED, "\x02")).to eql 2
        expect(@p.read_item(i, :CONVERTED, "\x02")).to eql 2
        expect(@p.read_item(i, :CONVERTED, "\x02", 4)).to eql 4
        i.read_conversion = GenericConversion.new("value / 2")
        expect(@p.read("ITEM", :CONVERTED, "\x02")).to eql 1
        expect(@p.read_item(i, :CONVERTED, "\x02")).to eql 1
        expect(@p.read_item(i, :CONVERTED, "\x02", 4)).to eql 2
      end

      it "clears the read conversion cache on clone" do
        @p.append_item("item", 8, :UINT)
        i = @p.get_item("ITEM")
        i.read_conversion = GenericConversion.new("value / 2")
        @p.buffer = "\x02"
        expect(@p.read("ITEM", :CONVERTED)).to eql 1
        expect(@p.read_item(i, :CONVERTED)).to eql 1
        cloned = @p.clone
        cloned.buffer = "\x04"
        expect(@p.read("ITEM", :CONVERTED)).to eql 1
        expect(@p.read_item(i, :CONVERTED)).to eql 1
        expect(cloned.read("ITEM", :CONVERTED)).to eql 2
        expect(cloned.read_item(i, :CONVERTED)).to eql 2
      end

      it "prevents the read conversion cache from being corrupted" do
        @p.append_item("item", 8, :UINT)
        i = @p.get_item("ITEM")
        i.read_conversion = GenericConversion.new("'A String'")
        i.units = "with units"
        value = @p.read_item(i, :CONVERTED)
        expect(value).to eql 'A String'
        value << 'That got modified'
        value = @p.read_item(i, :WITH_UNITS)
        expect(value).to eql 'A String with units'
        value << 'That got modified'
        expect(@p.read_item(i, :WITH_UNITS)).to eql 'A String with units'
        value = @p.read_item(i, :WITH_UNITS)
        value << ' more things'
        expect(@p.read_item(i, :WITH_UNITS)).to eql 'A String with units'

        @p.buffer = "\x00"
        i.read_conversion = GenericConversion.new("['A', 'B', 'C']")
        value = @p.read_item(i, :CONVERTED)
        expect(value).to eql ['A', 'B', 'C']
        value = @p.read_item(i, :WITH_UNITS)
        expect(value).to eql ['A with units', 'B with units', 'C with units']
        expect(@p.read_item(i, :WITH_UNITS)).to eql ['A with units', 'B with units', 'C with units']
        value = @p.read_item(i, :WITH_UNITS)
        expect(@p.read_item(i, :WITH_UNITS)).to eql ['A with units', 'B with units', 'C with units']
      end

      it "reads the CONVERTED value with states" do
        @p.append_item("item", 8, :UINT)
        i = @p.get_item("ITEM")
        i.states = { "TRUE" => 1, "FALSE" => 2 }
        expect(@p.read("ITEM", :CONVERTED, "\x00")).to eql 0
        expect(@p.read_item(i, :CONVERTED, "\x00")).to eql 0
        expect(@p.read("ITEM", :CONVERTED, "\x01")).to eql "TRUE"
        expect(@p.read_item(i, :CONVERTED, "\x01")).to eql "TRUE"
        expect(@p.read_item(i, :CONVERTED, "\x01", 2)).to eql "FALSE"
        i.read_conversion = GenericConversion.new("value / 2")
        expect(@p.read("ITEM", :CONVERTED, "\x04")).to eql "FALSE"
        expect(@p.read_item(i, :CONVERTED, "\x04")).to eql "FALSE"
        expect(@p.read_item(i, :CONVERTED, "\x04", 2)).to eql "TRUE"
      end

      it "reads the FORMATTED value" do
        @p.append_item("item", 8, :UINT)
        i = @p.get_item("ITEM")
        expect(@p.read("ITEM", :FORMATTED, "\x02")).to eql "2"
        expect(@p.read_item(i, :FORMATTED, "\x02")).to eql "2"
        i.format_string = "0x%x"
        expect(@p.read("ITEM", :FORMATTED, "\x02")).to eql "0x2"
        expect(@p.read_item(i, :FORMATTED, "\x02")).to eql "0x2"
        expect(@p.read_item(i, :FORMATTED, "\x02", 1)).to eql "0x1"
        i.states = { "TRUE" => 1, "FALSE" => 2 }
        expect(@p.read("ITEM", :FORMATTED, "\x01")).to eql "TRUE"
        expect(@p.read_item(i, :FORMATTED, "\x01")).to eql "TRUE"
        expect(@p.read("ITEM", :FORMATTED, "\x02")).to eql "FALSE"
        expect(@p.read_item(i, :FORMATTED, "\x02")).to eql "FALSE"
        expect(@p.read("ITEM", :FORMATTED, "\x04")).to eql "0x4"
        expect(@p.read_item(i, :FORMATTED, "\x04")).to eql "0x4"
        i.read_conversion = GenericConversion.new("value / 2")
        expect(@p.read("ITEM", :FORMATTED, "\x04")).to eql "FALSE"
        expect(@p.read_item(i, :FORMATTED, "\x04")).to eql "FALSE"
      end

      it "reads the WITH_UNITS value" do
        @p.append_item("item", 8, :UINT)
        i = @p.get_item("ITEM")
        i.units = "V"
        expect(@p.read("ITEM", :WITH_UNITS, "\x02")).to eql "2 V"
        expect(@p.read_item(i, :WITH_UNITS, "\x02")).to eql "2 V"
        i.format_string = "0x%x"
        expect(@p.read("ITEM", :WITH_UNITS, "\x02")).to eql "0x2 V"
        expect(@p.read_item(i, :WITH_UNITS, "\x02")).to eql "0x2 V"
        i.states = { "TRUE" => 1, "FALSE" => 2 }
        expect(@p.read("ITEM", :WITH_UNITS, "\x01")).to eql "TRUE"
        expect(@p.read_item(i, :WITH_UNITS, "\x01")).to eql "TRUE"
        expect(@p.read("ITEM", :WITH_UNITS, "\x02")).to eql "FALSE"
        expect(@p.read_item(i, :WITH_UNITS, "\x02")).to eql "FALSE"
        expect(@p.read("ITEM", :WITH_UNITS, "\x04")).to eql "0x4 V"
        expect(@p.read_item(i, :WITH_UNITS, "\x04")).to eql "0x4 V"
        i.read_conversion = GenericConversion.new("value / 2")
        expect(@p.read("ITEM", :WITH_UNITS, "\x04")).to eql "FALSE"
        expect(@p.read_item(i, :WITH_UNITS, "\x04")).to eql "FALSE"
      end

      it "reads the WITH_UNITS array value" do
        @p.append_item("item", 8, :UINT, 16)
        i = @p.get_item("ITEM")
        i.units = "V"
        expect(@p.read("ITEM", :WITH_UNITS, "\x01\x02")).to eql ["1 V", "2 V"]
        expect(@p.read_item(i, :WITH_UNITS, "\x01\x02")).to eql ["1 V", "2 V"]
        i.format_string = "0x%x"
        expect(@p.read("ITEM", :WITH_UNITS, "\x01\x02")).to eql ["0x1 V", "0x2 V"]
        expect(@p.read_item(i, :WITH_UNITS, "\x01\x02")).to eql ["0x1 V", "0x2 V"]
        i.states = { "TRUE" => 1, "FALSE" => 2 }
        expect(@p.read("ITEM", :WITH_UNITS, "\x01\x02")).to eql ["TRUE", "FALSE"]
        expect(@p.read_item(i, :WITH_UNITS, "\x01\x02")).to eql ["TRUE", "FALSE"]
        expect(@p.read("ITEM", :WITH_UNITS, "\x00\x01")).to eql ["0x0 V", "TRUE"]
        expect(@p.read_item(i, :WITH_UNITS, "\x00\x01")).to eql ["0x0 V", "TRUE"]
        expect(@p.read("ITEM", :WITH_UNITS, "\x02\x03")).to eql ["FALSE", "0x3 V"]
        expect(@p.read_item(i, :WITH_UNITS, "\x02\x03")).to eql ["FALSE", "0x3 V"]
        expect(@p.read("ITEM", :WITH_UNITS, "\x04\x00")).to eql ["0x4 V", "0x0 V"]
        expect(@p.read_item(i, :WITH_UNITS, "\x04\x00")).to eql ["0x4 V", "0x0 V"]
        expect(@p.read("ITEM", :WITH_UNITS, "\x04\x00")).to eql ["0x4 V", "0x0 V"]
        expect(@p.read_item(i, :WITH_UNITS, "\x04\x00")).to eql ["0x4 V", "0x0 V"]
        i.read_conversion = GenericConversion.new("value / 2")
        expect(@p.read("ITEM", :WITH_UNITS, "\x02\x04")).to eql ["TRUE", "FALSE"]
        expect(@p.read_item(i, :WITH_UNITS, "\x02\x04")).to eql ["TRUE", "FALSE"]
        expect(@p.read("ITEM", :WITH_UNITS, "\x08\x00")).to eql ["0x4 V", "0x0 V"]
        expect(@p.read_item(i, :WITH_UNITS, "\x08\x00")).to eql ["0x4 V", "0x0 V"]
        @p.define_item("item2", 0, 0, :DERIVED)
        i = @p.get_item("ITEM2")
        i.units = "V"
        i.read_conversion = GenericConversion.new("[1,2,3,4,5]")
        expect(@p.read("ITEM2", :FORMATTED, "")).to eql ["1 V", "2 V", "3 V", "4 V", "5 V"]
        expect(@p.read("ITEM2", :WITH_UNITS, "")).to eql ["1 V", "2 V", "3 V", "4 V", "5 V"]
      end

      context "with :DERIVED items" do
        it "returns nil if no read_conversion defined" do
          @p.append_item("item", 0, :DERIVED)
          i = @p.get_item("ITEM")
          i.format_string = "0x%x"
          i.states = { "TRUE" => 1, "FALSE" => 0 }
          i.units = "V"
          expect(@p.read("ITEM", :RAW, "")).to be_nil
          expect(@p.read_item(i, :RAW, "")).to be_nil
        end

        it "reads the RAW value" do
          @p.append_item("item", 0, :DERIVED)
          i = @p.get_item("ITEM")
          i.format_string = "0x%x"
          i.states = { "TRUE" => 1, "FALSE" => 0 }
          i.units = "V"
          i.read_conversion = GenericConversion.new("0")
          expect(@p.read("ITEM", :RAW, "")).to eql 0
          expect(@p.read_item(i, :RAW, "")).to eql 0
          i.read_conversion = GenericConversion.new("1")
          expect(@p.read("ITEM", :RAW, "")).to eql 1
          expect(@p.read_item(i, :RAW, "")).to eql 1
        end

        it "reads the CONVERTED value" do
          @p.append_item("item", 0, :DERIVED)
          i = @p.get_item("ITEM")
          i.format_string = "0x%x"
          i.states = { "TRUE" => 1, "FALSE" => 0 }
          i.units = "V"
          i.read_conversion = GenericConversion.new("0")
          expect(@p.read("ITEM", :CONVERTED, "")).to eql "FALSE"
          expect(@p.read_item(i, :CONVERTED, "")).to eql "FALSE"
          i.read_conversion = GenericConversion.new("1")
          expect(@p.read("ITEM", :CONVERTED, "")).to eql "TRUE"
          expect(@p.read_item(i, :CONVERTED, "")).to eql "TRUE"
        end

        it "reads the FORMATTED value" do
          @p.append_item("item", 0, :DERIVED)
          i = @p.get_item("ITEM")
          i.format_string = "0x%x"
          i.states = { "TRUE" => 1, "FALSE" => 0 }
          i.units = "V"
          i.read_conversion = GenericConversion.new("3")
          expect(@p.read("ITEM", :FORMATTED, "")).to eql "0x3 V"
          expect(@p.read_item(i, :FORMATTED, "")).to eql "0x3 V"
        end

        it "reads the WITH_UNITS value" do
          @p.append_item("item", 0, :DERIVED)
          i = @p.get_item("ITEM")
          i.format_string = "0x%x"
          i.states = { "TRUE" => 1, "FALSE" => 0 }
          i.units = "V"
          i.read_conversion = GenericConversion.new("3")
          expect(@p.read("ITEM", :WITH_UNITS, "")).to eql "0x3 V"
          expect(@p.read_item(i, :WITH_UNITS, "")).to eql "0x3 V"
        end
      end
    end

    describe "write and write_item" do
      before(:each) do
        @p = Packet.new("tgt", "pkt")
        @buffer = "\x00\x00\x00\x00"
      end

      it "complains about unknown value_type" do
        @p.append_item("item", 32, :UINT)
        i = @p.get_item("ITEM")
        expect { @p.write("ITEM", 0, :MINE) }.to raise_error(ArgumentError, "Unknown value type 'MINE', must be :RAW, :CONVERTED or :FORMATTED")
        expect { @p.write("ITEM", 0, 'MINE') }.to raise_error(ArgumentError, "Unknown value type 'MINE', must be :RAW, :CONVERTED or :FORMATTED")
        expect { @p.write_item(i, 0, :MINE) }.to raise_error(ArgumentError, "Unknown value type 'MINE', must be :RAW, :CONVERTED or :FORMATTED")
        expect { @p.write_item(i, 0, 'ABCDEFGHIJKLMNOPQRSTUVWXYZ') }.to raise_error(ArgumentError, "Unknown value type 'ABCDEFGHIJ...', must be :RAW, :CONVERTED or :FORMATTED")
        buf = Array.new(1000) { Array(0..15).sample }.pack("C*")
        expect { @p.write("ITEM", 0x01020304, buf) }.to raise_error(ArgumentError, /Unknown value type '.*', must be :RAW, :CONVERTED or :FORMATTED/)
      end

      it "writes the RAW value" do
        @p.append_item("item", 32, :UINT)
        i = @p.get_item("ITEM")
        @p.write("ITEM", 0x01020304, :RAW, @buffer)
        expect(@buffer).to eql "\x01\x02\x03\x04"
        @p.write_item(i, 0x05060708, :RAW, @buffer)
        expect(@buffer).to eql "\x05\x06\x07\x08"
      end

      it "clears the read cache" do
        @p.append_item("item", 8, :UINT)
        i = @p.get_item("ITEM")
        @p.buffer = "\x04"
        cache = @p.instance_variable_get(:@read_conversion_cache)
        i.read_conversion = GenericConversion.new("value / 2")
        expect(cache).to be nil
        expect(@p.read("ITEM")).to be 2
        cache = @p.instance_variable_get(:@read_conversion_cache)
        expect(cache[i]).to be 2
        @p.write("ITEM", 0x08, :RAW)
        expect(@p.buffer).to eql "\x08"
        expect(cache[i]).to be nil
        expect(@p.read("ITEM")).to be 4
        expect(cache[i]).to be 4
      end

      it "writes the CONVERTED value" do
        @p.append_item("item", 8, :UINT)
        i = @p.get_item("ITEM")
        @p.write("ITEM", 1, :CONVERTED, @buffer)
        expect(@buffer).to eql "\x01\x00\x00\x00"
        @p.write_item(i, 2, :CONVERTED, @buffer)
        expect(@buffer).to eql "\x02\x00\x00\x00"
        i.write_conversion = GenericConversion.new("value / 2")
        @p.write("ITEM", 1, :CONVERTED, @buffer)
        expect(@buffer).to eql "\x00\x00\x00\x00"
        @p.write_item(i, 2, :CONVERTED, @buffer)
        expect(@buffer).to eql "\x01\x00\x00\x00"
      end

      it "writes the CONVERTED value with states" do
        @p.append_item("item", 8, :UINT)
        i = @p.get_item("ITEM")
        i.states = { "TRUE" => 1, "FALSE" => 2 }
        @p.write("ITEM", 3, :CONVERTED, @buffer)
        expect(@buffer).to eql "\x03\x00\x00\x00"
        @p.write_item(i, 4, :CONVERTED, @buffer)
        expect(@buffer).to eql "\x04\x00\x00\x00"
        @p.write("ITEM", "TRUE", :CONVERTED, @buffer)
        expect(@buffer).to eql "\x01\x00\x00\x00"
        @p.write_item(i, "FALSE", :CONVERTED, @buffer)
        expect(@buffer).to eql "\x02\x00\x00\x00"
        expect { @p.write_item(i, "BLAH", :CONVERTED, @buffer) }.to raise_error(RuntimeError, "Unknown state 'BLAH' for ITEM, must be one of TRUE, FALSE")
        i.write_conversion = GenericConversion.new("value / 2")
        @p.write("ITEM", 4, :CONVERTED, @buffer)
        expect(@buffer).to eql "\x02\x00\x00\x00"
        @p.write("ITEM", "TRUE", :CONVERTED, @buffer)
        expect(@buffer).to eql "\x00\x00\x00\x00"
        @p.write_item(i, "FALSE", :CONVERTED, @buffer)
        expect(@buffer).to eql "\x01\x00\x00\x00"
      end

      it "complains about the FORMATTED value_type" do
        @p.append_item("item", 8, :UINT)
        i = @p.get_item("ITEM")
        expect { @p.write("ITEM", 3, :FORMATTED, @buffer) }.to raise_error(ArgumentError, "Invalid value type on write: FORMATTED")
        expect { @p.write_item(i, 3, :FORMATTED, @buffer) }.to raise_error(ArgumentError, "Invalid value type on write: FORMATTED")
      end

      it "complains about the WITH_UNITS value_type" do
        @p.append_item("item", 8, :UINT)
        i = @p.get_item("ITEM")
        expect { @p.write("ITEM", 3, :WITH_UNITS, @buffer) }.to raise_error(ArgumentError, "Invalid value type on write: WITH_UNITS")
        expect { @p.write_item(i, 3, :WITH_UNITS, @buffer) }.to raise_error(ArgumentError, "Invalid value type on write: WITH_UNITS")
      end
    end

    describe "read_items" do
      it "reads lists of items" do
        p = Packet.new("tgt", "pkt")
        i1 = p.append_item("test1", 8, :UINT, 16)
        i2 = p.append_item("test2", 16, :UINT)
        i2.states = { "TRUE" => 0x0304 }
        i3 = p.append_item("test3", 32, :UINT)
        i3.read_conversion = GenericConversion.new("value / 2")
        i4 = p.define_item("test4", 0, 0, :DERIVED)
        i4.read_conversion = GenericConversion.new("packet.read('TEST1')")

        buffer = "\x01\x02\x03\x04\x04\x06\x08\x0A"
        p.buffer = buffer
        vals = p.read_items([i1, i2, i3, i4], :RAW)
        expect(vals['TEST1']).to eql [1, 2]
        expect(vals['TEST2']).to eql 0x0304
        expect(vals['TEST3']).to eql 0x0406080A
        expect(vals['TEST4']).to eql [1, 2]

        vals = p.read_items([i1, i2, i3, i4], :CONVERTED)
        expect(vals['TEST1']).to eql [1, 2]
        expect(vals['TEST2']).to eql "TRUE"
        expect(vals['TEST3']).to eql 0x02030405
        expect(vals['TEST4']).to eql [1, 2]
      end
    end

    describe "write_items" do
      it "writes lists of items" do
        p = Packet.new("tgt", "pkt")
        i1 = p.append_item("test1", 8, :UINT, 16)
        i2 = p.append_item("test2", 16, :UINT)
        i2.states = { "TRUE" => 0x0304 }
        i3 = p.append_item("test3", 32, :UINT)
        i3.read_conversion = GenericConversion.new("value / 2")
        i4 = p.define_item("test4", 0, 0, :DERIVED)
        i4.read_conversion = GenericConversion.new("packet.read('TEST1')")

        buffer = "\x01\x02\x03\x04\x04\x06\x08\x0A"
        p.buffer = buffer
        p.write_items([i1, i2, i3, i4], [[3, 4], 2, 1, nil], :RAW)
        vals = p.read_items([i1, i2, i3, i4], :RAW)
        expect(vals['TEST1']).to eql [3, 4]
        expect(vals['TEST2']).to eql 0x0002
        expect(vals['TEST3']).to eql 0x00000001
        expect(vals['TEST4']).to eql [3, 4]

        p.write_items([i1, i2, i3], [[3, 4], 2, 1, nil], :CONVERTED)
        vals = p.read_items([i1, i2, i3, i4], :RAW)
        expect(vals['TEST1']).to eql [3, 4]
        expect(vals['TEST2']).to eql 0x0002
        expect(vals['TEST3']).to eql 0x00000001
        expect(vals['TEST4']).to eql [3, 4]
      end
    end

    describe "read_all" do
      it "defaults to read all CONVERTED items" do
        p = Packet.new("tgt", "pkt")
        p.append_item("test1", 8, :UINT, 16)
        p.append_item("test2", 16, :UINT)
        i = p.get_item("TEST2")
        i.states = { "TRUE" => 0x0304 }
        p.append_item("test3", 32, :UINT)
        i = p.get_item("TEST3")
        i.read_conversion = GenericConversion.new("value / 2")

        buffer = "\x01\x02\x03\x04\x04\x06\x08\x0A"
        p.buffer = buffer
        vals = p.read_all
        expect(vals[0][0]).to eql "TEST1"
        expect(vals[1][0]).to eql "TEST2"
        expect(vals[2][0]).to eql "TEST3"
        expect(vals[0][1]).to eql [1, 2]
        expect(vals[1][1]).to eql "TRUE"
        expect(vals[2][1]).to eql 0x02030405
      end
    end

    describe "read_all_with_limits_states" do
      it "returns an array of items with their limit states" do
        p = Packet.new("tgt", "pkt")
        p.append_item("test1", 8, :UINT)
        i = p.get_item("TEST1")
        i.states = { "TRUE" => 1, "FALSE" => 0 }
        i.state_colors = { "TRUE" => :GREEN, "FALSE" => :RED }
        p.update_limits_items_cache(i)
        p.write("TEST1", 0)
        p.enable_limits("TEST1")
        p.append_item("test2", 16, :UINT)
        i = p.get_item("TEST2")
        i.limits.values = { :DEFAULT => [1, 2, 4, 5] }
        p.write("TEST2", 3)
        p.enable_limits("TEST2")
        p.update_limits_items_cache(i)
        p.check_limits

        vals = p.read_all_with_limits_states
        expect(vals[0][0]).to eql "TEST1"
        expect(vals[1][0]).to eql "TEST2"
        expect(vals[0][1]).to eql "FALSE"
        expect(vals[1][1]).to eql 3
        expect(vals[0][2]).to eql :RED
        expect(vals[1][2]).to eql :GREEN
      end
    end

    describe "formatted" do
      it "prints out all the items" do
        p = Packet.new("tgt", "pkt")
        p.append_item("test1", 8, :UINT, 16)
        p.write("test1", [1, 2])
        p.append_item("test2", 16, :UINT)
        i = p.get_item("TEST2")
        i.states = { "TRUE" => 0x0304 }
        p.write("test2", 0x0304)
        p.append_item("test3", 32, :UINT)
        i = p.get_item("TEST3")
        i.read_conversion = GenericConversion.new("value / 2")
        p.write("test3", 0x0406080A)
        p.append_item("test4", 32, :BLOCK)
        i = p.get_item("TEST4")
        i.read_conversion = GenericConversion.new("value.to_s")
        p.write("test4", "Test")
        expect(p.formatted).to include("TEST1: [1, 2]")
        expect(p.formatted).to include("TEST2: TRUE")
        expect(p.formatted).to include("TEST3: 33752069")
        expect(p.formatted).to include("TEST4: Test")
        # Test the data_type parameter
        expect(p.formatted(:RAW)).to include("TEST1: [1, 2]")
        expect(p.formatted(:RAW)).to include("TEST2: 772")
        expect(p.formatted(:RAW)).to include("TEST3: 67504138")
        expect(p.formatted(:RAW)).to include("00000000: 54 65 73 74") # Raw TEST4 block
        # Test the indent parameter
        expect(p.formatted(:CONVERTED, 4)).to include("    TEST1: [1, 2]")
        # Test the buffer parameter
        buffer = "\x02\x03\x04\x05\x00\x00\x00\x02\x44\x45\x41\x44"
        expect(p.formatted(:CONVERTED, 0, buffer)).to include("TEST1: [2, 3]")
        expect(p.formatted(:CONVERTED, 0, buffer)).to include("TEST2: 1029")
        expect(p.formatted(:CONVERTED, 0, buffer)).to include("TEST3: 1")
        expect(p.formatted(:CONVERTED, 0, buffer)).to include("TEST4: DEAD")
        # Test the ignored parameter
        string = p.formatted(:CONVERTED, 0, p.buffer, %w(TEST1 TEST4))
        expect(string).not_to include("TEST1")
        expect(string).to include("TEST2: TRUE")
        expect(string).to include("TEST3: 33752069")
        expect(string).not_to include("TEST4")
      end
    end

    describe "check_bit_offsets" do
      it "complains about overlapping items" do
        p = Packet.new("tgt1", "pkt1")
        p.define_item("item1", 0, 8, :UINT)
        p.define_item("item2", 0, 8, :UINT)
        expect(p.check_bit_offsets[0]).to eql "Bit definition overlap at bit offset 0 for packet TGT1 PKT1 items ITEM2 and ITEM1"
      end

      it "does not complain with non-overlapping negative offsets" do
        p = Packet.new("tgt1", "pkt1")
        p.define_item("item1", 0, 8, :UINT)
        p.define_item("item2", 8, -16, :BLOCK)
        p.define_item("item3", -16, 16, :UINT)
        expect(p.check_bit_offsets[0]).to be_nil
      end

      it "complains with overlapping negative offsets" do
        p = Packet.new("tgt1", "pkt1")
        p.define_item("item1", 0, 8, :UINT)
        p.define_item("item2", 8, -16, :BLOCK)
        p.define_item("item3", -17, 16, :UINT)
        expect(p.check_bit_offsets[0]).to eql "Bit definition overlap at bit offset -17 for packet TGT1 PKT1 items ITEM3 and ITEM2"
      end

      it "complains about intersecting items" do
        p = Packet.new("tgt1", "pkt1")
        p.define_item("item1", 0, 32, :UINT)
        p.define_item("item2", 16, 32, :UINT)
        expect(p.check_bit_offsets[0]).to eql "Bit definition overlap at bit offset 16 for packet TGT1 PKT1 items ITEM2 and ITEM1"
      end

      it "complains about array overlapping items" do
        p = Packet.new("tgt1", "pkt1")
        p.define_item("item1", 0, 8, :UINT, 32)
        p.define_item("item2", 0, 8, :UINT, 32)
        expect(p.check_bit_offsets[0]).to eql "Bit definition overlap at bit offset 0 for packet TGT1 PKT1 items ITEM2 and ITEM1"
      end

      it "does not complain with array non-overlapping negative offsets" do
        p = Packet.new("tgt1", "pkt1")
        p.define_item("item1", 0, 8, :UINT)
        p.define_item("item2", 8, 8, :INT, -16)
        p.define_item("item3", -16, 16, :UINT)
        expect(p.check_bit_offsets[0]).to be_nil
      end

      it "complains with array overlapping negative offsets" do
        p = Packet.new("tgt1", "pkt1")
        p.define_item("item1", 0, 8, :UINT)
        p.define_item("item2", 8, 8, :INT, -16)
        p.define_item("item3", -17, 16, :UINT)
        expect(p.check_bit_offsets[0]).to eql "Bit definition overlap at bit offset -17 for packet TGT1 PKT1 items ITEM3 and ITEM2"
      end

      it "complains about array intersecting items" do
        p = Packet.new("tgt1", "pkt1")
        p.define_item("item1", 0, 8, :UINT, 32)
        p.define_item("item2", 16, 8, :UINT, 32)
        expect(p.check_bit_offsets[0]).to eql "Bit definition overlap at bit offset 16 for packet TGT1 PKT1 items ITEM2 and ITEM1"
      end

      it "does not complain about nonoverlapping big endian bitfields" do
        p = Packet.new("tgt1", "pkt1")
        p.define_item("item1", 0, 12, :UINT, nil, :BIG_ENDIAN)
        p.define_item("item2", 12, 4, :UINT, nil, :BIG_ENDIAN)
        p.define_item("item3", 16, 16, :UINT, nil, :BIG_ENDIAN)
        expect(p.check_bit_offsets[0]).to be_nil
      end

      it "complains about overlapping big endian bitfields" do
        p = Packet.new("tgt1", "pkt1")
        p.define_item("item1", 0, 12, :UINT, nil, :BIG_ENDIAN)
        p.define_item("item2", 10, 6, :UINT, nil, :BIG_ENDIAN)
        p.define_item("item3", 16, 16, :UINT, nil, :BIG_ENDIAN)
        expect(p.check_bit_offsets[0]).to eql "Bit definition overlap at bit offset 10 for packet TGT1 PKT1 items ITEM2 and ITEM1"
      end

      it "does not complain about nonoverlapping little endian bitfields" do
        p = Packet.new("tgt1", "pkt1")
        # bit offset in LITTLE_ENDIAN refers to MSB
        p.define_item("item1", 12, 12, :UINT, nil, :LITTLE_ENDIAN)
        p.define_item("item2", 16, 16, :UINT, nil, :LITTLE_ENDIAN)
        expect(p.check_bit_offsets[0]).to be_nil
      end

      it "complains about overlapping little endian bitfields" do
        p = Packet.new("tgt1", "pkt1")
        # bit offset in LITTLE_ENDIAN refers to MSB
        p.define_item("item1", 12, 12, :UINT, nil, :LITTLE_ENDIAN)
        p.define_item("item2", 10, 10, :UINT, nil, :LITTLE_ENDIAN)
        expect(p.check_bit_offsets[0]).to eql "Bit definition overlap at bit offset 12 for packet TGT1 PKT1 items ITEM1 and ITEM2"
      end

      it "does not complain about items with parent_item (accessor-based structure items)" do
        # Items with parent_item are accessor-based items within a structure (e.g., JSON, CBOR)
        # that don't have meaningful bit positions - they share the parent's bit_offset
        p = Packet.new("tgt1", "pkt1")
        p.define_item("header", 0, 32, :UINT)
        p.define_item("json_struct", 32, 0, :BLOCK)

        # Simulate what structurize_item does: create child items with same bit_offset and parent_item reference
        item1 = p.define_item("json_struct.item1", 32, 0, :UINT)
        item1.parent_item = "JSON_STRUCT"
        item2 = p.define_item("json_struct.item2", 32, 0, :STRING)
        item2.parent_item = "JSON_STRUCT"
        item3 = p.define_item("json_struct.item3", 32, 0, :INT)
        item3.parent_item = "JSON_STRUCT"

        # Should not complain about the items with parent_item even though they share bit_offset
        expect(p.check_bit_offsets).to eq []
      end
    end

    describe "id_items" do
      it "returns an array of the identifying items" do
        p = Packet.new("tgt", "pkt")
        p.define_item("item1", 0, 32, :FLOAT, nil, :BIG_ENDIAN, :ERROR, "%5.1f", nil, nil, nil)
        p.define_item("item2", 64, 32, :FLOAT, nil, :BIG_ENDIAN, :ERROR, "%5.1f", nil, nil, 5)
        p.define_item("item3", 96, 32, :FLOAT, nil, :BIG_ENDIAN, :ERROR, "%5.1f", nil, nil, nil)
        p.define_item("item4", 32, 32, :FLOAT, nil, :BIG_ENDIAN, :ERROR, "%5.1f", nil, nil, 6)
        expect(p.id_items).to be_a Array
        expect(p.id_items[0].name).to eq "ITEM4"
        expect(p.id_items[1].name).to eq "ITEM2"
      end
    end

    describe "read_id_values" do
      it "to read the right values" do
        buffer = "\x00\x00\x00\x04\x00\x00\x00\x03\x00\x00\x00\x02\x00\x00\x00\x01"
        p = Packet.new("tgt", "pkt")
        p.define_item("item1", 0, 32, :UINT, nil, :BIG_ENDIAN, :ERROR, nil, nil, nil, nil)
        p.define_item("item2", 64, 32, :UINT, nil, :BIG_ENDIAN, :ERROR, nil, nil, nil, 0)
        p.define_item("item3", 96, 32, :UINT, nil, :BIG_ENDIAN, :ERROR, nil, nil, nil, nil)
        p.define_item("item4", 32, 32, :UINT, nil, :BIG_ENDIAN, :ERROR, nil, nil, nil, 6)
        values = p.read_id_values(buffer)
        expect(values[0]).to eq 3
        expect(values[1]).to eq 2
      end
    end

    describe "identify?" do
      it "identifies a buffer based on id_items" do
        p = Packet.new("tgt", "pkt")
        p.append_item("item1", 8, :UINT)
        p.append_item("item2", 16, :UINT, nil, :BIG_ENDIAN, :ERROR, nil, nil, nil, 5)
        p.append_item("item3", 32, :UINT)
        expect(p.identify?("\x00\x00\x05\x01\x02\x03\x04")).to be true
        expect(p.identify?("\x00\x00\x04\x01\x02\x03\x04")).to be false
        expect(p.identify?("\x00")).to be false
      end

      it "identifies if the buffer is too short" do
        p = Packet.new("tgt", "pkt")
        p.append_item("item1", 8, :UINT)
        p.append_item("item2", 16, :UINT, nil, :BIG_ENDIAN, :ERROR, nil, nil, nil, 5)
        p.append_item("item3", 32, :UINT)
        expect(p.identify?("\x00\x00\x05\x01\x02\x03")).to be true
      end

      it "identifies if the buffer is too long" do
        p = Packet.new("tgt", "pkt")
        p.append_item("item1", 8, :UINT)
        p.append_item("item2", 16, :UINT, nil, :BIG_ENDIAN, :ERROR, nil, nil, nil, 5)
        p.append_item("item3", 32, :UINT)
        expect(p.identify?("\x00\x00\x05\x01\x02\x03\x04\x05")).to be true
      end
    end

    describe "identified?" do
      it "returns true if the target name and packet name are set" do
        expect(Packet.new('TGT', nil).identified?).to be false
        expect(Packet.new(nil, 'PKT').identified?).to be false
        expect(Packet.new('TGT', 'PKT').identified?).to be true
      end
    end

    describe "restore_defaults" do
      it "loads a template" do
        p = Packet.new("tgt", "pkt")
        p.template = '{"test": 1, "other": "value"}'
        expect(p.buffer).to eql ""
        p.restore_defaults
        expect(p.buffer).to eql '{"test": 1, "other": "value"}'
      end

      it "writes all the items back to their default values" do
        p = Packet.new("tgt", "pkt")
        p.append_item("test1", 8, :UINT, 16)
        i = p.get_item("TEST1")
        i.default = [3, 4]
        p.write("test1", [1, 2])
        p.append_item("test2", 16, :UINT)
        i = p.get_item("TEST2")
        i.default = 0x0102
        i.states = { "TRUE" => 0x0304 }
        p.write("test2", 0x0304)
        p.append_item("test3", 32, :UINT)
        i = p.get_item("TEST3")
        i.default = 0x02030405
        i.write_conversion = GenericConversion.new("value * 2")
        p.write("test3", 0x01020304)
        expect(p.buffer).to eql "\x01\x02\x03\x04\x02\x04\x06\x08"
        p.restore_defaults
        expect(p.buffer).to eql "\x03\x04\x01\x02\x04\x06\x08\x0A"
      end

      it "writes all except skipped items back to their default values" do
        p = Packet.new("tgt", "pkt")
        p.append_item("test1", 8, :UINT, 16)
        i = p.get_item("TEST1")
        i.default = [3, 4]
        p.write("test1", [1, 2])
        p.append_item("test2", 16, :UINT)
        i = p.get_item("TEST2")
        i.default = 0x0102
        i.states = { "TRUE" => 0x0304 }
        p.write("test2", 0x0304)
        p.append_item("test3", 32, :UINT)
        i = p.get_item("TEST3")
        i.default = 0x02030405
        i.write_conversion = GenericConversion.new("value * 2")
        p.write("test3", 0x01020304)
        expect(p.buffer).to eql "\x01\x02\x03\x04\x02\x04\x06\x08"
        p.restore_defaults(p.buffer(false), ["test1", "test2", "test3"])
        expect(p.buffer).to eql "\x01\x02\x03\x04\x02\x04\x06\x08"
        p.restore_defaults(p.buffer(false), ["test1", "test3"])
        expect(p.buffer).to eql "\x01\x02\x01\x02\x02\x04\x06\x08"
        p.restore_defaults(p.buffer(false), ["test3"])
        expect(p.buffer).to eql "\x03\x04\x01\x02\x02\x04\x06\x08"
        p.restore_defaults(p.buffer(false))
        expect(p.buffer).to eql "\x03\x04\x01\x02\x04\x06\x08\x0A"
      end
    end

    describe "clear_all_non_derived_items" do
      it "resets the packet to just derived items" do
        p = Packet.new("tgt", "pkt")
        p.append_item("test1", 8, :UINT, 16)
        p.append_item("test2", 16, :UINT)
        i3 = p.define_item("test3", 0, 0, :DERIVED)
        i3.read_conversion = GenericConversion.new("packet.read('TEST1')")
        expect(p.items.keys).to eql %w(TEST1 TEST2 TEST3)
        p.clear_all_non_derived_items()
        expect(p.items.keys).to eql %w(TEST3)
      end
    end

    describe "enable_limits" do
      it "enables limits on each packet item" do
        p = Packet.new("tgt", "pkt")
        p.append_item("test1", 8, :UINT, 16)
        p.append_item("test2", 16, :UINT)
        expect(p.get_item("TEST1").limits.enabled).to be false
        expect(p.get_item("TEST2").limits.enabled).to be false
        p.enable_limits("TEST1")
        expect(p.get_item("TEST1").limits.enabled).to be true
        expect(p.get_item("TEST2").limits.enabled).to be false
        p.enable_limits("TEST2")
        expect(p.get_item("TEST1").limits.enabled).to be true
        expect(p.get_item("TEST2").limits.enabled).to be true
      end
    end

    describe "disable_limits" do
      it "disables limits on each packet item" do
        p = Packet.new("tgt", "pkt")
        p.append_item("test1", 8, :UINT)
        p.append_item("test2", 16, :UINT)
        p.enable_limits("TEST1")
        p.enable_limits("TEST2")
        expect(p.get_item("TEST1").limits.enabled).to be true
        expect(p.get_item("TEST2").limits.enabled).to be true
        p.disable_limits("TEST1")
        expect(p.get_item("TEST1").limits.enabled).to be false
        expect(p.get_item("TEST2").limits.enabled).to be true
        p.disable_limits("TEST2")
        expect(p.get_item("TEST1").limits.enabled).to be false
        expect(p.get_item("TEST2").limits.enabled).to be false
      end

      it "calls the limits_change_callback for items with a limits state" do
        p = Packet.new("tgt", "pkt")
        p.append_item("test1", 8, :UINT)
        i = p.get_item("TEST1")
        i.limits.values = { :DEFAULT => [1, 2, 4, 5] }
        p.update_limits_items_cache(i)
        p.append_item("test2", 16, :UINT)
        i = p.get_item("TEST2")
        i.limits.values = { :DEFAULT => [1, 2, 4, 5] }
        p.update_limits_items_cache(i)
        p.write("TEST1", 3)
        p.write("TEST2", 3)
        p.enable_limits("TEST1")
        p.enable_limits("TEST2")

        callback = double("callback", :call => true)
        p.limits_change_callback = callback
        expect(callback).to receive(:call).with(p, p.get_item("TEST1"), nil, 3, true)
        expect(callback).to receive(:call).with(p, p.get_item("TEST2"), nil, 3, true)
        p.check_limits()
        expect(callback).to receive(:call).with(p, p.get_item("TEST1"), :GREEN, nil, false)
        expect(callback).to receive(:call).with(p, p.get_item("TEST2"), :GREEN, nil, false)
        p.disable_limits("TEST1")
        p.disable_limits("TEST2")
        expect(p.get_item("TEST1").limits.enabled).to be false
        expect(p.get_item("TEST2").limits.enabled).to be false
      end

      it "does not call the limits_change_callback for items without a limits state" do
        p = Packet.new("tgt", "pkt")
        p.append_item("test1", 8, :UINT)
        i = p.get_item("TEST1")
        i.limits.values = { :DEFAULT => [1, 2, 4, 5] }
        p.update_limits_items_cache(i)
        callback = double("callback", :call => true)
        p.limits_change_callback = callback
        expect(callback).not_to receive(:call)
        p.disable_limits("TEST1") # Never checked so no state
        expect(i.limits.enabled).to be false
      end
    end

    describe "limits_items" do
      it "returns all items with limits" do
        p = Packet.new("tgt", "pkt")
        p.append_item("test1", 8, :UINT)
        p.enable_limits("TEST1")
        p.append_item("test2", 16, :UINT)
        p.enable_limits("TEST2")
        expect(p.limits_items).to eql []

        test1 = p.get_item("TEST1")
        test1.limits.values = { :DEFAULT => [1, 2, 4, 5] }
        p.update_limits_items_cache(test1)
        expect(p.limits_items).to eql [test1]
        test2 = p.get_item("TEST2")
        test2.limits.values = { :DEFAULT => [1, 2, 4, 5] }
        p.update_limits_items_cache(test2)
        expect(p.limits_items).to eql [test1, test2]
      end
    end

    describe "out_of_limits" do
      it "returns an array indicating all items out of limits" do
        p = Packet.new("tgt", "pkt")
        p.append_item("test1", 8, :UINT)
        i = p.get_item("TEST1")
        i.limits.values = { :DEFAULT => [1, 2, 4, 5] }
        p.update_limits_items_cache(i)
        p.enable_limits("TEST1")
        p.write("TEST1", 3)
        p.append_item("test2", 16, :UINT)
        i = p.get_item("TEST2")
        i.limits.values = { :DEFAULT => [1, 2, 4, 5] }
        p.update_limits_items_cache(i)
        p.write("TEST2", 3)
        p.enable_limits("TEST2")
        p.check_limits
        expect(p.out_of_limits).to eql []

        p.write("TEST1", 6)
        p.check_limits
        expect(p.out_of_limits).to eql [["TGT", "PKT", "TEST1", :RED_HIGH]]
        p.write("TEST2", 2)
        p.check_limits
        expect(p.out_of_limits).to eql [["TGT", "PKT", "TEST1", :RED_HIGH], ["TGT", "PKT", "TEST2", :YELLOW_LOW]]
      end
    end

    describe "check_limits" do
      before(:each) do
        @p = Packet.new("tgt", "pkt")
        @p.append_item("test1", 8, :UINT)
        @p.append_item("test2", 16, :UINT)
        @p.append_item("test3", 32, :FLOAT)
      end

      it "does not call the limits_change_callback if limits are disabled" do
        expect(@p.get_item("TEST1").limits.enabled).to be false
        expect(@p.get_item("TEST2").limits.enabled).to be false
        callback = double("callback")
        allow(callback).to receive(:call)
        @p.limits_change_callback = callback
        @p.check_limits
        expect(callback).to_not receive(:call)
      end

      context "without DEFAULT limits" do
        before(:each) do
          @test1 = @p.get_item("TEST1")
          @test1.limits.values = { TVAC: [1, 2, 4, 5] }
          @test1.limits.persistence_setting = 3
          @p.update_limits_items_cache(@test1)
          @p.enable_limits("TEST1")
          @p.write("TEST1", 10)
        end

        it "has no limits state outside the limits sets it defines" do
          callback = double("callback")
          expect(callback).not_to receive(:call)
          @p.limits_change_callback = callback
          @p.check_limits(:DEFAULT)
          expect(@test1.limits.state).to be_nil
          @p.check_limits(:SAFE)
          expect(@test1.limits.state).to be_nil
        end

        it "checks the limits sets it defines" do
          @p.check_limits(:TVAC, true)
          expect(@test1.limits.state).to eql :RED_HIGH
        end

        it "clears the state right away when checked against a set it doesn't define" do
          @p.check_limits(:TVAC, true)
          callback = double("callback")
          # Clearing ignores persistence (3) and isn't logged
          expect(callback).to receive(:call).with(@p, @test1, :RED_HIGH, nil, false).once
          @p.limits_change_callback = callback
          @p.check_limits(:DEFAULT)
          expect(@test1.limits.state).to be_nil
          expect(@test1.limits.persistence_count).to eql 0
        end

        it "clears the state of items without the limits set" do
          @p.append_item("test4", 16, :INT)
          test4 = @p.get_item("TEST4")
          test4.limits.values = { DEFAULT: [1, 2, 4, 5], TVAC: [1, 2, 4, 5] }
          @p.update_limits_items_cache(test4)
          @p.enable_limits("TEST4")
          @p.write("TEST4", 10)
          @p.check_limits(:TVAC, true)
          expect(@test1.limits.state).to eql :RED_HIGH
          expect(test4.limits.state).to eql :RED_HIGH

          callback = double("callback")
          expect(callback).to receive(:call).with(@p, @test1, :RED_HIGH, nil, false).once
          @p.limits_change_callback = callback
          @p.clear_limits_states_without_set(:SAFE)
          expect(@test1.limits.state).to be_nil
          # TEST4 falls back to DEFAULT so it keeps its state until its next check
          expect(test4.limits.state).to eql :RED_HIGH

          # Already cleared so the callback isn't called again
          @p.clear_limits_states_without_set(:SAFE)
        end

        it "keeps the state of items with the limits set" do
          @p.check_limits(:TVAC, true)
          @p.clear_limits_states_without_set('tvac')
          expect(@test1.limits.state).to eql :RED_HIGH
        end

        it "doesn't report the clear as stored data when the last packet was stored" do
          @p.check_limits(:TVAC, true)
          @p.stored = true
          stored_in_callback = nil
          @p.limits_change_callback = ->(packet, _item, _old, _value, _log) { stored_in_callback = packet.stored }
          @p.clear_limits_states_without_set(:SAFE)
          # The decom callback suppresses current limits updates for stored packets
          expect(stored_in_callback).to be false
          expect(@p.stored).to be true
        end
      end

      context "with undefined (nil) limits" do
        # A value equal to a limit is in the outer (more severe) state
        {
          "yellow only" => [[nil, -2, 4, nil],
                            { -100 => :YELLOW_LOW, -2 => :YELLOW_LOW, -1 => :GREEN, 3 => :GREEN, 4 => :YELLOW_HIGH, 100 => :YELLOW_HIGH }],
          "high only" => [[nil, nil, 4, 6],
                          { -100 => :GREEN, 3 => :GREEN, 4 => :YELLOW_HIGH, 5 => :YELLOW_HIGH, 6 => :RED_HIGH, 100 => :RED_HIGH }],
          "low only" => [[-4, -2, nil, nil],
                         { -100 => :RED_LOW, -4 => :RED_LOW, -3 => :YELLOW_LOW, -2 => :YELLOW_LOW, -1 => :GREEN, 100 => :GREEN }],
          "red only" => [[-4, nil, nil, 6],
                         { -5 => :RED_LOW, -4 => :RED_LOW, -3 => :GREEN, 5 => :GREEN, 6 => :RED_HIGH, 7 => :RED_HIGH }],
          "red high only" => [[nil, nil, nil, 6],
                              { -100 => :GREEN, 5 => :GREEN, 6 => :RED_HIGH }],
          "yellow only with green" => [[nil, -2, 4, nil, 0, 2],
                                       { -3 => :YELLOW_LOW, -1 => :GREEN_LOW, 0 => :GREEN_LOW, 1 => :BLUE, 2 => :GREEN_HIGH, 3 => :GREEN_HIGH, 4 => :YELLOW_HIGH }],
        }.each do |description, (values, expected)|
          it "checks #{description} limits" do
            @p.append_item("test4", 16, :INT)
            test4 = @p.get_item("TEST4")
            test4.limits.values = { DEFAULT: values }
            @p.update_limits_items_cache(test4)
            @p.enable_limits("TEST4")
            expected.each do |value, state|
              @p.write("TEST4", value)
              @p.check_limits(:DEFAULT, true)
              expect(test4.limits.state).to eql(state), "value #{value} was #{test4.limits.state}"
            end
          end
        end
      end

      context "with states" do
        it "handles states without state colors on an item with limits values" do
          test1 = @p.get_item("TEST1")
          test1.states = { "TRUE" => 1, "FALSE" => 0 }
          test1.limits.values = { DEFAULT: [1, 2, 4, 5] }
          @p.update_limits_items_cache(test1)
          @p.enable_limits("TEST1")
          @p.write("TEST1", 0)
          @p.check_limits
          expect(test1.limits.state).to be_nil
        end

        it "calls the limits_change_callback" do
          test1 = @p.get_item("TEST1")
          expect(test1.limits.enabled).to be false
          test1.states = { "TRUE" => 1, "FALSE" => 0 }
          test1.state_colors = { "TRUE" => :GREEN, "FALSE" => :RED }
          @p.update_limits_items_cache(test1)
          @p.write("TEST1", 0)
          @p.enable_limits("TEST1")
          test2 = @p.get_item("TEST2")
          expect(test2.limits.enabled).to be false
          test2.states = { "TRUE" => 1, "FALSE" => 0 }
          test2.state_colors = { "TRUE" => :RED, "FALSE" => :GREEN }
          @p.write("TEST2", 0)
          @p.enable_limits("TEST2")
          @p.update_limits_items_cache(test2)

          # Mock the callback so we can see if it is called properly
          callback = double("callback", :call => true)
          @p.limits_change_callback = callback

          # Check the limits for the first time, TEST1 should be :RED and TEST2
          # should be :GREEN
          expect(callback).to receive(:call).once.with(@p, test1, nil, "FALSE", true)
          @p.check_limits

          # Change the TEST2 state to :RED, we were previously :GREEN
          @p.write("TEST2", 1)
          expect(callback).to receive(:call).once.with(@p, test2, :GREEN, "TRUE", true)
          @p.check_limits

          # Change the TEST2 value to something that doesn't map to a state
          @p.write("TEST2", 2)
          expect(callback).to receive(:call).once.with(@p, test2, :RED, 2, false)
          @p.check_limits
        end

        it "uses the state colors of the limits set and falls back to DEFAULT" do
          test1 = @p.get_item("TEST1")
          test1.states = { "ON" => 1, "OFF" => 0, "ERROR" => 2 }
          test1.state_colors = { "ON" => :GREEN, "OFF" => :YELLOW }
          test1.limits.state_colors = { TVAC: { "ON" => :RED, "ERROR" => :BLUE } }
          @p.update_limits_items_cache(test1)
          @p.enable_limits("TEST1")

          {
            [1, :DEFAULT] => :GREEN,
            [1, :TVAC] => :RED,
            [0, :TVAC] => :YELLOW, # Not in TVAC so uses the DEFAULT color
            [2, :DEFAULT] => nil,
            [2, :TVAC] => :BLUE,
            [1, :UNKNOWN] => :GREEN, # A set without state colors uses DEFAULT
          }.each do |(value, limits_set), state|
            @p.write("TEST1", value)
            @p.check_limits(limits_set)
            expect(test1.limits.state).to eql(state), "value #{value} in #{limits_set} was #{test1.limits.state.inspect}"
          end
        end

        it "checks an item whose only state colors are in a limits set" do
          test1 = @p.get_item("TEST1")
          test1.states = { "ON" => 1, "OFF" => 0 }
          # LIMITS TVAC with LIMITS_STATE and no STATE colors or DEFAULT set
          test1.limits.state_colors = { TVAC: { "ON" => :RED } }
          @p.update_limits_items_cache(test1)
          @p.enable_limits("TEST1")
          @p.write("TEST1", 1)
          @p.check_limits(:DEFAULT)
          expect(test1.limits.state).to be_nil
          @p.check_limits(:TVAC)
          expect(test1.limits.state).to eql :RED
          @p.check_limits(:DEFAULT)
          expect(test1.limits.state).to be_nil
        end

        it "clears the state of an item whose only state colors are in another limits set" do
          test1 = @p.get_item("TEST1")
          test1.states = { "ON" => 1, "OFF" => 0 }
          test1.limits.state_colors = { TVAC: { "ON" => :RED } }
          @p.update_limits_items_cache(test1)
          @p.enable_limits("TEST1")
          @p.write("TEST1", 1)
          @p.check_limits(:TVAC)
          expect(test1.limits.state).to eql :RED

          callback = double("callback")
          expect(callback).to receive(:call).with(@p, test1, :RED, nil, false).once
          @p.limits_change_callback = callback
          @p.clear_limits_states_without_set(:TVAC)
          expect(test1.limits.state).to eql :RED
          @p.clear_limits_states_without_set(:DEFAULT)
          expect(test1.limits.state).to be_nil
          # Already cleared so the callback isn't called again
          @p.clear_limits_states_without_set(:DEFAULT)
        end

        it "clears the state of an item without colors in the limits set without reading the packet" do
          test1 = @p.get_item("TEST1")
          test1.states = { "ON" => 1, "OFF" => 0 }
          test1.limits.state_colors = { TVAC: { "ON" => :RED } }
          @p.update_limits_items_cache(test1)
          @p.enable_limits("TEST1")
          @p.write("TEST1", 1)
          @p.check_limits(:TVAC)
          expect(test1.limits.state).to eql :RED

          # e.g. a short packet or a read conversion that raises
          expect(@p).not_to receive(:read_item)
          @p.clear_limits_states_without_set(:DEFAULT)
          expect(test1.limits.state).to be_nil
        end

        it "checks the last limits checked state rather than a stored packet in the buffer" do
          test1 = @p.get_item("TEST1")
          test1.states = { "ON" => 1, "OFF" => 0 }
          test1.state_colors = { "ON" => :RED }
          test1.limits.state_colors = { TVAC: { "ON" => :GREEN } }
          @p.update_limits_items_cache(test1)
          @p.enable_limits("TEST1")
          @p.write("TEST1", 1)
          @p.check_limits(:DEFAULT)
          expect(test1.limits.state).to eql :RED

          # A stored packet decommutated without limits checking (stored limits
          # mode DISABLE) leaves OFF, which has no color, in the buffer
          @p.stored = true
          @p.write("TEST1", 0)
          @p.clear_limits_states_without_set(:TVAC)
          # The realtime ON still has a color so its state isn't cleared
          expect(test1.limits.state).to eql :RED
        end

        it "clears later items when an item with STATE can't be read" do
          test1 = @p.get_item("TEST1")
          test1.states = { "ON" => 1, "OFF" => 0 }
          test1.state_colors = { "ON" => :RED }
          test1.limits.state_colors = { TVAC: { "ON" => :GREEN } }
          test1.read_conversion = GenericConversion.new("raise 'bad buffer' if value == 0; value")
          test2 = @p.get_item("TEST2")
          test2.states = { "ON" => 1, "OFF" => 0 }
          test2.limits.state_colors = { TVAC: { "ON" => :RED } }
          @p.update_limits_items_cache(test1)
          @p.update_limits_items_cache(test2)
          @p.enable_limits("TEST1")
          @p.enable_limits("TEST2")
          @p.write("TEST1", 1)
          @p.write("TEST2", 1)
          @p.check_limits(:TVAC)
          expect(test1.limits.state).to eql :GREEN
          expect(test2.limits.state).to eql :RED

          # The conversion raises on the buffer, e.g. one that is all zeros
          @p.write("TEST1", 0)
          @p.clear_limits_states_without_set(:DEFAULT)
          expect(test1.limits.state).to eql :GREEN
          expect(test2.limits.state).to be_nil
        end

        it "resets a pending persistence count when the limits set has no colors" do
          test1 = @p.get_item("TEST1")
          test1.states = { "ON" => 1, "OFF" => 0 }
          test1.limits.state_colors = { TVAC: { "ON" => :RED } }
          test1.limits.persistence_setting = 3
          @p.update_limits_items_cache(test1)
          @p.enable_limits("TEST1")
          @p.write("TEST1", 1)
          2.times { @p.check_limits(:TVAC) }
          expect(test1.limits.persistence_count).to eql 2

          @p.clear_limits_states_without_set(:DEFAULT)
          expect(test1.limits.persistence_count).to eql 0
          @p.check_limits(:TVAC)
          expect(test1.limits.state).to be_nil
        end

        it "clears the state of an item whose current state has no color in the limits set" do
          test1 = @p.get_item("TEST1")
          test1.states = { "ON" => 1, "OFF" => 0, "ERROR" => 2 }
          test1.state_colors = { "ON" => :GREEN }
          test1.limits.state_colors = { TVAC: { "ON" => :RED, "ERROR" => :BLUE } }
          @p.update_limits_items_cache(test1)
          @p.enable_limits("TEST1")

          # ON has a DEFAULT color so it keeps its state until its next check
          @p.write("TEST1", 1)
          @p.check_limits(:TVAC)
          expect(test1.limits.state).to eql :RED
          @p.clear_limits_states_without_set(:DEFAULT)
          expect(test1.limits.state).to eql :RED

          # ERROR only has a TVAC color
          @p.write("TEST1", 2)
          @p.check_limits(:TVAC)
          expect(test1.limits.state).to eql :BLUE
          @p.clear_limits_states_without_set(:SAFE)
          expect(test1.limits.state).to be_nil
        end

        it "restarts persistence when limits are disabled and re-enabled" do
          test1 = @p.get_item("TEST1")
          test1.states = { "ON" => 1, "OFF" => 0 }
          test1.state_colors = { "ON" => :RED }
          test1.limits.persistence_setting = 3
          @p.update_limits_items_cache(test1)
          @p.enable_limits("TEST1")
          @p.write("TEST1", 1)
          2.times { @p.check_limits }
          expect(test1.limits.state).to be_nil
          expect(test1.limits.persistence_count).to eql 2

          @p.disable_limits("TEST1")
          expect(test1.limits.persistence_count).to eql 0
          @p.enable_limits("TEST1")
          @p.check_limits
          expect(test1.limits.state).to be_nil
          2.times { @p.check_limits }
          expect(test1.limits.state).to eql :RED
        end

        it "doesn't color array items with STATE" do
          @p.append_item("ARR", 8, :UINT, 16)
          arr = @p.get_item("ARR")
          arr.states = { "ON" => 1, "OFF" => 0 }
          arr.state_colors = { "ON" => :RED }
          arr.limits.state_colors = { TVAC: { "OFF" => :YELLOW } }
          @p.update_limits_items_cache(arr)
          @p.enable_limits("ARR")
          @p.write("ARR", [1, 0])
          @p.check_limits(:DEFAULT)
          expect(arr.limits.state).to be_nil
          @p.check_limits(:TVAC)
          expect(arr.limits.state).to be_nil
        end

        it "applies persistence to state colors" do
          test1 = @p.get_item("TEST1")
          test1.states = { "ON" => 1, "OFF" => 0 }
          test1.state_colors = { "ON" => :GREEN, "OFF" => :RED }
          test1.limits.state_colors = { DEFAULT: {} }
          test1.limits.persistence_setting = 3
          @p.update_limits_items_cache(test1)
          @p.enable_limits("TEST1")
          calls = []
          @p.limits_change_callback = ->(packet, item, old_state, value, log_change) { calls << [packet, item, old_state, value, log_change] }

          @p.write("TEST1", 0)
          2.times { @p.check_limits }
          expect(calls).to be_empty
          expect(test1.limits.state).to be_nil
          expect(test1.limits.persistence_count).to eql 2

          @p.check_limits
          expect(calls).to eql [[@p, test1, nil, "OFF", true]]
          expect(test1.limits.state).to eql :RED
          expect(test1.limits.persistence_count).to eql 0

          # A value back in the current state clears the persistence count
          @p.write("TEST1", 1)
          @p.check_limits
          expect(test1.limits.persistence_count).to eql 1
          @p.write("TEST1", 0)
          @p.check_limits
          expect(test1.limits.persistence_count).to eql 0

          # ignore_persistence changes the state on the first sample
          @p.write("TEST1", 1)
          @p.check_limits(:DEFAULT, true)
          expect(calls.length).to eql 2
          expect(calls[-1]).to eql [@p, test1, :RED, "ON", true]
          expect(test1.limits.state).to eql :GREEN
        end
      end

      context "with values" do
        before(:each) do
          @test1 = @p.get_item("TEST1")
          expect(@test1.limits.enabled).to be false
          @test1.limits.values = { :DEFAULT => [1, 2, 4, 5] } # red yellow
          @p.update_limits_items_cache(@test1)
          @p.enable_limits("TEST1")

          @test2 = @p.get_item("TEST2")
          expect(@test2.limits.enabled).to be false
          @test2.limits.values = { :DEFAULT => [1, 2, 6, 7, 3, 5] } # red yellow and blue
          @p.update_limits_items_cache(@test2)
          @p.enable_limits("TEST2")

          @test3 = @p.get_item("TEST3")
          expect(@test3.limits.enabled).to be false
          @test3.limits.values = { :DEFAULT => [1, 1.5, 2.5, 3] } # red yellow
          @p.update_limits_items_cache(@test3)
          @p.enable_limits("TEST3")

          # Mock the callback so we can see if it is called properly
          @callback = double("callback", :call => true)
          @p.limits_change_callback = @callback
        end

        it "detects initial low states" do
          @p.write("TEST1", 0)
          @p.write("TEST2", 3)
          @p.write("TEST3", 1.25)
          @p.check_limits
          expect(@p.get_item("TEST1").limits.state).to eql :RED_LOW
          expect(@p.get_item("TEST2").limits.state).to eql :GREEN_LOW
          expect(@p.get_item("TEST3").limits.state).to eql :YELLOW_LOW
        end

        it "detects initial high states" do
          @p.write("TEST1", 6)
          @p.write("TEST2", 5)
          @p.write("TEST3", 2.75)
          @p.check_limits
          expect(@p.get_item("TEST1").limits.state).to eql :RED_HIGH
          expect(@p.get_item("TEST2").limits.state).to eql :GREEN_HIGH
          expect(@p.get_item("TEST3").limits.state).to eql :YELLOW_HIGH
        end

        it "detects initial middle states" do
          @p.write("TEST1", 3)
          @p.write("TEST2", 4)
          @p.write("TEST3", 2.0)
          @p.check_limits
          expect(@p.get_item("TEST1").limits.state).to eql :GREEN
          expect(@p.get_item("TEST2").limits.state).to eql :BLUE
          expect(@p.get_item("TEST3").limits.state).to eql :GREEN
        end

        it "clears persistence when initial state is nil" do
          @p.get_item("TEST1").limits.persistence_count = 2
          @p.get_item("TEST2").limits.persistence_count = 3
          @p.get_item("TEST3").limits.persistence_count = 4
          @p.check_limits
          expect(@p.get_item("TEST1").limits.persistence_count).to eql 0
          expect(@p.get_item("TEST2").limits.persistence_count).to eql 0
          expect(@p.get_item("TEST3").limits.persistence_count).to eql 0
        end

        context "when calling the limits_change_callback" do
          it "initiallies call only for out of limits" do
            @p.write("TEST1", 0)
            @p.write("TEST2", 4)
            @p.write("TEST3", 1.25)

            # Check the limits for the first time, TEST1 should be :RED_LOW, TEST2
            # should be :BLUE, TEST3 should be YELLOW_LOW
            expect(@callback).to receive(:call).with(@p, @test1, nil, 0, true)
            expect(@callback).to receive(:call).with(@p, @test2, nil, 4, true)
            expect(@callback).to receive(:call).with(@p, @test3, nil, 1.25, true)
            @p.check_limits
          end

          it "calls when limits change states" do
            @p.write("TEST1", 0)
            @p.write("TEST2", 4)
            @p.write("TEST3", 1.25)
            @p.check_limits

            # Make TEST2 be GREEN_LOW, we were previously :BLUE
            @p.write("TEST2", 3)
            expect(@callback).to receive(:call).once.with(@p, @test2, :BLUE, 3, true)
            @p.check_limits
          end

          it "calls only when persistence is achieved" do
            # First establish the green state when coming from nil
            @p.get_item("TEST1").limits.persistence_setting = 1
            @p.get_item("TEST2").limits.persistence_setting = 1
            @p.get_item("TEST3").limits.persistence_setting = 1
            @p.write("TEST1", 3)
            @p.write("TEST2", 4)
            @p.write("TEST3", 2.0)
            expect(@callback).to receive(:call).with(@p, @test1, nil, 3, true)
            expect(@callback).to receive(:call).with(@p, @test2, nil, 4, true)
            expect(@callback).to receive(:call).with(@p, @test3, nil, 2.0, true)
            @p.check_limits
            expect(@test1.limits.state).to eql :GREEN
            expect(@test2.limits.state).to eql :BLUE
            expect(@test3.limits.state).to eql :GREEN

            # Now test the persistence setting by going out of limits
            @p.get_item("TEST1").limits.persistence_setting = 2
            @p.get_item("TEST2").limits.persistence_setting = 3
            @p.get_item("TEST3").limits.persistence_setting = 4

            @p.write("TEST1", 0)
            @p.write("TEST2", 8)
            @p.write("TEST3", 1.25)
            @p.check_limits
            expect(@test1.limits.state).to eql :GREEN
            expect(@test2.limits.state).to eql :BLUE
            expect(@test3.limits.state).to eql :GREEN

            @p.write("TEST1", 0)
            @p.write("TEST2", 8)
            @p.write("TEST3", 1.25)
            expect(@callback).to receive(:call).with(@p, @test1, :GREEN, 0, true)
            @p.check_limits
            expect(@test1.limits.state).to eql :RED_LOW
            expect(@test2.limits.state).to eql :BLUE
            expect(@test3.limits.state).to eql :GREEN

            @p.write("TEST1", 0)
            @p.write("TEST2", 8)
            @p.write("TEST3", 1.25)
            expect(@callback).to receive(:call).with(@p, @test2, :BLUE, 8, true)
            @p.check_limits
            expect(@test1.limits.state).to eql :RED_LOW
            expect(@test2.limits.state).to eql :RED_HIGH
            expect(@test3.limits.state).to eql :GREEN

            @p.write("TEST1", 0)
            @p.write("TEST2", 8)
            @p.write("TEST3", 1.25)
            expect(@callback).to receive(:call).with(@p, @test3, :GREEN, 1.25, true)
            @p.check_limits
            expect(@test1.limits.state).to eql :RED_LOW
            expect(@test2.limits.state).to eql :RED_HIGH
            expect(@test3.limits.state).to eql :YELLOW_LOW

            # Now go back to good on everything and verify persistence still applies
            @p.write("TEST1", 3)
            @p.write("TEST2", 4)
            @p.write("TEST3", 2.0)
            @p.check_limits
            expect(@test1.limits.state).to eql :RED_LOW
            expect(@test2.limits.state).to eql :RED_HIGH
            expect(@test3.limits.state).to eql :YELLOW_LOW

            @p.write("TEST1", 3)
            @p.write("TEST2", 4)
            @p.write("TEST3", 2.0)
            expect(@callback).to receive(:call).with(@p, @test1, :RED_LOW, 3, true)
            @p.check_limits
            expect(@test1.limits.state).to eql :GREEN
            expect(@test2.limits.state).to eql :RED_HIGH
            expect(@test3.limits.state).to eql :YELLOW_LOW

            @p.write("TEST1", 3)
            @p.write("TEST2", 4)
            @p.write("TEST3", 2.0)
            expect(@callback).to receive(:call).with(@p, @test2, :RED_HIGH, 4, true)
            @p.check_limits
            expect(@test1.limits.state).to eql :GREEN
            expect(@test2.limits.state).to eql :BLUE
            expect(@test3.limits.state).to eql :YELLOW_LOW

            @p.write("TEST1", 3)
            @p.write("TEST2", 4)
            @p.write("TEST3", 2.0)
            expect(@callback).to receive(:call).with(@p, @test3, :YELLOW_LOW, 2.0, true)
            @p.check_limits
            expect(@test1.limits.state).to eql :GREEN
            expect(@test2.limits.state).to eql :BLUE
            expect(@test3.limits.state).to eql :GREEN
          end

          it "does not call when state changes before persistence is achieved" do
            # First establish the green state when coming from nil
            @p.get_item("TEST1").limits.persistence_setting = 1
            @p.get_item("TEST2").limits.persistence_setting = 1
            @p.get_item("TEST3").limits.persistence_setting = 1
            @p.write("TEST1", 3)
            @p.write("TEST2", 4)
            @p.write("TEST3", 2.0)
            expect(@callback).to receive(:call).with(@p, @test1, nil, 3, true)
            expect(@callback).to receive(:call).with(@p, @test2, nil, 4, true)
            expect(@callback).to receive(:call).with(@p, @test3, nil, 2.0, true)
            @p.check_limits
            expect(@test1.limits.state).to eql :GREEN
            expect(@test2.limits.state).to eql :BLUE
            expect(@test3.limits.state).to eql :GREEN

            # Set all persistence the same
            @p.get_item("TEST1").limits.persistence_setting = 3
            @p.get_item("TEST2").limits.persistence_setting = 3
            @p.get_item("TEST3").limits.persistence_setting = 3

            # Write bad values twice
            @p.write("TEST1", 0)
            @p.write("TEST2", 8)
            @p.write("TEST3", 1.25)
            expect(@callback).to_not receive(:call)
            @p.check_limits
            expect(@test1.limits.state).to eql :GREEN
            expect(@test2.limits.state).to eql :BLUE
            expect(@test3.limits.state).to eql :GREEN

            @p.write("TEST1", 0)
            @p.write("TEST2", 8)
            @p.write("TEST3", 1.25)
            expect(@callback).to_not receive(:call)
            @p.check_limits
            expect(@test1.limits.state).to eql :GREEN
            expect(@test2.limits.state).to eql :BLUE
            expect(@test3.limits.state).to eql :GREEN

            # Set the values back to good
            @p.write("TEST1", 3)
            @p.write("TEST2", 4)
            @p.write("TEST3", 2.0)
            @p.check_limits
            expect(@test1.limits.state).to eql :GREEN
            expect(@test2.limits.state).to eql :BLUE
            expect(@test3.limits.state).to eql :GREEN

            # Write bad values twice
            @p.write("TEST1", 0)
            @p.write("TEST2", 8)
            @p.write("TEST3", 1.25)
            expect(@callback).to_not receive(:call)
            @p.check_limits
            expect(@test1.limits.state).to eql :GREEN
            expect(@test2.limits.state).to eql :BLUE
            expect(@test3.limits.state).to eql :GREEN

            @p.write("TEST1", 0)
            @p.write("TEST2", 8)
            @p.write("TEST3", 1.25)
            expect(@callback).to_not receive(:call)
            @p.check_limits
            expect(@test1.limits.state).to eql :GREEN
            expect(@test2.limits.state).to eql :BLUE
            expect(@test3.limits.state).to eql :GREEN

            # Set the values back to good
            @p.write("TEST1", 3)
            @p.write("TEST2", 4)
            @p.write("TEST3", 2.0)
            @p.check_limits
            expect(@test1.limits.state).to eql :GREEN
            expect(@test2.limits.state).to eql :BLUE
            expect(@test3.limits.state).to eql :GREEN
          end
        end
      end

      context "with custom limits" do
        let(:custom_class) do
          Class.new(CustomLimits) do
            attr_accessor :states, :calls, :resets

            def initialize
              super()
              @states = []
              @calls = []
              @resets = 0
            end

            def call(value, packet, item, limits_set)
              @calls << [value, packet, item, limits_set]
              state = @states.shift
              raise state if state.is_a?(String)

              state
            end

            def reset
              @resets += 1
            end
          end
        end

        before(:each) do
          @changes = []
          @p.limits_change_callback = ->(_packet, item, old_state, _value, _log_change) { @changes << [old_state, item.limits.state] }
          @test1 = @p.get_item("TEST1")
          @custom = custom_class.new
        end

        def set_custom_limits(custom, numeric = nil, persistence = 1)
          @test1.limits.custom = custom
          @test1.limits.values = numeric
          @test1.limits.persistence_setting = persistence
          @test1.limits.enabled = true
          @p.update_limits_items_cache(@test1)
        end

        it "uses the custom limits for their limits set" do
          set_custom_limits({ TVAC: @custom }, { DEFAULT: [1, 2, 4, 5] })
          @custom.states = [:RED_HIGH]
          @p.write("TEST1", 3)
          @p.check_limits(:TVAC)
          expect(@test1.limits.state).to eql :RED_HIGH
          expect(@custom.calls.length).to eql 1
          value, packet, item, limits_set = @custom.calls[0]
          expect([value, packet, item, limits_set]).to eql [3, @p, @test1, :TVAC]
        end

        it "uses the numeric limits in other limits sets" do
          set_custom_limits({ TVAC: @custom }, { DEFAULT: [1, 2, 4, 5] })
          @p.write("TEST1", 3)
          @p.check_limits(:DEFAULT)
          expect(@test1.limits.state).to eql :GREEN
          expect(@custom.calls).to be_empty
        end

        it "falls back to DEFAULT custom limits" do
          set_custom_limits({ DEFAULT: @custom })
          @custom.states = [:YELLOW]
          @p.write("TEST1", 3)
          @p.check_limits(:TVAC)
          expect(@test1.limits.state).to eql :YELLOW
          expect(@custom.calls[0][3]).to eql :DEFAULT
        end

        it "applies persistence" do
          set_custom_limits({ DEFAULT: @custom }, nil, 2)
          @custom.states = [:RED, :RED]
          @p.check_limits
          expect(@test1.limits.state).to be_nil
          @p.check_limits
          expect(@test1.limits.state).to eql :RED
          expect(@changes).to eql [[nil, :RED]]
        end

        it "accepts limits states returned as strings or symbols in any case" do
          # custom_class raises Strings so return them from a plain class
          returner = Class.new(CustomLimits) do
            attr_accessor :states

            def call(_value, _packet, _item, _limits_set)
              @states.shift
            end
          end.new
          returner.states = ['red', 'Yellow_Low', :green]
          set_custom_limits({ DEFAULT: returner })
          @p.check_limits
          expect(@test1.limits.state).to eql :RED
          @p.check_limits
          expect(@test1.limits.state).to eql :YELLOW_LOW
          @p.check_limits
          expect(@test1.limits.state).to eql :GREEN
        end

        it "resets the custom limits of limits sets which aren't active after a limits set change" do
          other = custom_class.new
          set_custom_limits({ DEFAULT: @custom, TVAC: other })
          @p.clear_limits_states_without_set(:TVAC)
          expect(@custom.resets).to eql 1
          expect(other.resets).to eql 0
          # Changing to the same set again keeps the active history
          @p.clear_limits_states_without_set('tvac')
          expect(other.resets).to eql 0
          @p.clear_limits_states_without_set(:SAFE)
          expect(@custom.resets).to eql 2 # SAFE falls back to DEFAULT
          expect(other.resets).to eql 1
        end

        it "resets the custom limits based on the set a queued limits set change switched to" do
          other = custom_class.new
          set_custom_limits({ DEFAULT: @custom, TVAC: other })
          # Changes to DEFAULT and then TVAC handled after TVAC is already current
          @p.clear_limits_states_without_set(:TVAC, changed_to: :DEFAULT)
          expect(@custom.resets).to eql 0
          expect(other.resets).to eql 1
          @p.clear_limits_states_without_set(:TVAC, changed_to: 'tvac')
          expect(@custom.resets).to eql 1
          expect(other.resets).to eql 1
        end

        it "resets the custom limits when changing to a limits set with numeric limits" do
          set_custom_limits({ TVAC: @custom }, { DEFAULT: [1, 2, 4, 5] })
          @p.clear_limits_states_without_set(:TVAC)
          expect(@custom.resets).to eql 0
          @p.clear_limits_states_without_set(:DEFAULT)
          expect(@custom.resets).to eql 1
        end

        it "isn't called while limits are disabled" do
          set_custom_limits({ DEFAULT: @custom })
          @test1.limits.enabled = false
          @p.check_limits
          expect(@custom.calls).to be_empty
        end

        it "resets every custom limits object and clears the state when limits are disabled" do
          other = custom_class.new
          set_custom_limits({ DEFAULT: @custom, TVAC: other })
          @custom.states = [:RED]
          @p.check_limits
          @p.disable_limits("TEST1")
          expect(@custom.resets).to eql 1
          expect(other.resets).to eql 1
          expect(@test1.limits.state).to be_nil
        end

        it "skips Python custom limits when disabling limits" do
          set_custom_limits({ DEFAULT: PythonProxy.new('CustomLimits', 'my_limits.py') })
          expect(Logger).not_to receive(:error)
          @p.disable_limits("TEST1")
          expect(@test1.limits.enabled).to be false
        end

        it "logs an error from reset and still disables limits" do
          set_custom_limits({ DEFAULT: @custom })
          allow(@custom).to receive(:reset).and_raise("bad reset")
          expect(Logger).to receive(:error).with(/TGT PKT TEST1 custom limits reset failed: bad reset/)
          @p.disable_limits("TEST1")
          expect(@test1.limits.enabled).to be false
        end

        it "clears the state and logs once a minute for an invalid state" do
          set_custom_limits({ DEFAULT: @custom })
          @custom.states = [:RED, :PURPLE, 'GREEN']
          expect(Logger).to receive(:error).with(/TGT PKT TEST1 custom limits .* returned invalid limits state :PURPLE/).once
          @p.check_limits
          expect(@test1.limits.state).to eql :RED
          @p.check_limits
          expect(@test1.limits.state).to be_nil
          @p.check_limits
          expect(@test1.limits.state).to be_nil
        end

        it "clears the state and logs when the custom limits raise" do
          set_custom_limits({ DEFAULT: @custom })
          @custom.states = [:RED, 'broken', 'broken']
          expect(Logger).to receive(:error).with(/TGT PKT TEST1 custom limits .* failed: broken/).once
          @p.check_limits
          @p.check_limits
          expect(@test1.limits.state).to be_nil
          @p.check_limits
          expect(@test1.limits.state).to be_nil
        end

        it "restarts persistence when the custom limits return nil" do
          set_custom_limits({ DEFAULT: @custom }, nil, 2)
          @custom.states = [:RED, nil, :RED]
          3.times { @p.check_limits }
          expect(@test1.limits.state).to be_nil
        end

        it "gives each structure item its own custom limits" do
          struct = Packet.new("TGT", "STRUCT")
          temp = struct.append_item("TEMP", 8, :UINT)
          temp.limits.set_custom(:TVAC, @custom, 'my_limits.rb', [])
          temp.limits.enabled = true
          a = @p.append_item("A", 8, :BLOCK)
          @p.structurize_item(a, struct)
          b = @p.append_item("B", 8, :BLOCK)
          @p.structurize_item(b, struct)
          a_custom = @p.get_item("A.TEMP").limits.custom[:TVAC]
          b_custom = @p.get_item("B.TEMP").limits.custom[:TVAC]
          expect(a_custom).to be_a custom_class
          expect(b_custom).to be_a custom_class
          expect(a_custom).not_to be @custom
          expect(a_custom).not_to be b_custom
          expect(temp.limits.custom[:TVAC]).to be @custom
          expect(@p.get_item("A.TEMP").limits.custom_filename(:TVAC)).to eql 'my_limits.rb'
        end

        it "doesn't create limits for items without limits" do
          item = @p.append_item("NO_LIMITS", 8, :UINT)
          expect(item.instance_variable_get(:@limits)).to be_nil
        end

        it "clears the state and logs when the custom limits raise a ScriptError" do
          set_custom_limits({ DEFAULT: @custom })
          @test1.limits.state = :RED
          allow(@custom).to receive(:call).and_raise(NotImplementedError, "unfinished")
          expect(Logger).to receive(:error).with(/TGT PKT TEST1 custom limits .* failed: unfinished/)
          @p.check_limits
          expect(@test1.limits.state).to be_nil
        end

        it "logs a ScriptError from reset and still disables limits" do
          set_custom_limits({ DEFAULT: @custom })
          allow(@custom).to receive(:reset).and_raise(NotImplementedError, "no reset")
          expect(Logger).to receive(:error).with(/TGT PKT TEST1 custom limits reset failed: no reset/)
          @p.disable_limits("TEST1")
          expect(@test1.limits.enabled).to be false
        end

        it "logs again after a minute" do
          set_custom_limits({ DEFAULT: @custom })
          @custom.states = ['broken', 'broken']
          expect(Logger).to receive(:error).twice
          now = Time.now
          allow(Time).to receive(:now).and_return(now)
          @p.check_limits
          allow(Time).to receive(:now).and_return(now + 61)
          @p.check_limits
        end

        it "keeps the state of items with custom limits for the new limits set" do
          other = @p.get_item("TEST2")
          other_custom = custom_class.new
          other.limits.custom = { TVAC: other_custom }
          other.limits.enabled = true
          @p.update_limits_items_cache(other)
          set_custom_limits({ DEFAULT: @custom })
          @custom.states = [:RED]
          other_custom.states = [:RED]
          @p.check_limits(:TVAC)
          expect(@test1.limits.state).to eql :RED
          expect(other.limits.state).to eql :RED
          @p.clear_limits_states_without_set(:SAFE)
          expect(@test1.limits.state).to eql :RED
          expect(other.limits.state).to be_nil
        end
      end

      context "with change limits" do
        before(:each) do
          @states = []
          @p.limits_change_callback = ->(_packet, item, _old_state, _value, _log_change) { @states << item.limits.state }
        end

        def check_values(name, values)
          values.each do |value|
            @p.write(name, value)
            @p.check_limits
          end
          @p.get_item(name).limits.state
        end

        def set_change_limits(name, type, color = :RED, persistence = 1, step = 1)
          item = @p.get_item(name)
          item.limits.change_type = type
          item.limits.change_color = color
          item.limits.sequence_step = step
          item.limits.persistence_setting = persistence
          item.limits.enabled = true
          @p.update_limits_items_cache(item)
          item
        end

        it "detects SEQUENCE violations and recovers on the next increment" do
          set_change_limits("TEST2", :SEQUENCE)
          expect(check_values("TEST2", [0, 1, 2])).to eql :GREEN
          expect(check_values("TEST2", [4])).to eql :RED
          expect(check_values("TEST2", [5])).to eql :GREEN
          expect(check_values("TEST2", [5])).to eql :RED
          expect(@states).to eql [:GREEN, :RED, :GREEN, :RED]
        end

        it "rolls over raw UINT and INT SEQUENCE values" do
          set_change_limits("TEST1", :SEQUENCE)
          expect(check_values("TEST1", [254, 255, 0])).to eql :GREEN
          expect(check_values("TEST1", [1])).to eql :GREEN
          @p.append_item("test4", 8, :INT)
          set_change_limits("TEST4", :SEQUENCE)
          expect(check_values("TEST4", [126, 127, -128])).to eql :GREEN
          expect(check_values("TEST4", [-127])).to eql :GREEN
        end

        it "detects SEQUENCE violations with a step" do
          set_change_limits("TEST2", :SEQUENCE, :RED, 1, 2)
          expect(check_values("TEST2", [2, 4, 6, 8])).to eql :GREEN
          expect(check_values("TEST2", [9])).to eql :RED
          expect(check_values("TEST2", [11])).to eql :GREEN
        end

        it "detects SEQUENCE violations with a negative step" do
          set_change_limits("TEST2", :SEQUENCE, :RED, 1, -1)
          expect(check_values("TEST2", [3, 2, 1])).to eql :GREEN
          expect(check_values("TEST2", [2])).to eql :RED
        end

        it "rolls over raw UINT and INT SEQUENCE values with a step" do
          set_change_limits("TEST1", :SEQUENCE, :RED, 1, 3)
          expect(check_values("TEST1", [252, 255, 2])).to eql :GREEN
          @p.append_item("test4", 8, :INT)
          set_change_limits("TEST4", :SEQUENCE, :RED, 1, 3)
          expect(check_values("TEST4", [125, -128])).to eql :GREEN
          expect(check_values("TEST4", [-125])).to eql :GREEN
          set_change_limits("TEST4", :SEQUENCE, :RED, 1, -2)
          expect(check_values("TEST4", [-127, 127])).to eql :GREEN
          set_change_limits("TEST1", :SEQUENCE, :RED, 1, -1)
          expect(check_values("TEST1", [0, 255])).to eql :GREEN
        end

        it "detects SEQUENCE violations on raw FLOAT values" do
          set_change_limits("TEST3", :SEQUENCE)
          expect(check_values("TEST3", [1.5, 2.5])).to eql :GREEN
          expect(check_values("TEST3", [4.5])).to eql :RED
        end

        it "detects SEQUENCE violations on boolean values" do
          item = set_change_limits("TEST1", :SEQUENCE)
          item.read_conversion = GenericConversion.new("value == 1")
          expect(check_values("TEST1", [0])).to eql :GREEN
          expect(check_values("TEST1", [1])).to eql :RED
        end

        it "does not roll over items with a read conversion" do
          item = set_change_limits("TEST1", :SEQUENCE)
          item.read_conversion = GenericConversion.new("value")
          expect(check_values("TEST1", [255, 0])).to eql :RED
        end

        it "detects CHANGE violations with a YELLOW color" do
          set_change_limits("TEST3", :CHANGE, :YELLOW)
          expect(check_values("TEST3", [1.5, 2.5])).to eql :GREEN
          expect(check_values("TEST3", [2.5])).to eql :YELLOW
          expect(check_values("TEST3", [1.5])).to eql :GREEN
        end

        it "detects STATIC violations" do
          set_change_limits("TEST2", :STATIC)
          expect(check_values("TEST2", [10, 10])).to eql :GREEN
          expect(check_values("TEST2", [11])).to eql :RED
          expect(check_values("TEST2", [11])).to eql :GREEN
        end

        it "applies persistence" do
          set_change_limits("TEST2", :CHANGE, :RED, 2)
          expect(check_values("TEST2", [10, 11])).to eql :GREEN
          expect(check_values("TEST2", [11])).to eql :GREEN
          expect(check_values("TEST2", [11])).to eql :RED
        end

        it "compares stored and realtime values separately" do
          set_change_limits("TEST2", :SEQUENCE)
          expect(check_values("TEST2", [0, 1])).to eql :GREEN
          @p.stored = true
          expect(check_values("TEST2", [100, 101])).to eql :GREEN
          @p.stored = false
          expect(check_values("TEST2", [2])).to eql :GREEN
          @p.stored = true
          expect(check_values("TEST2", [102])).to eql :GREEN
          expect(check_values("TEST2", [104])).to eql :RED
          @p.stored = false
          expect(check_values("TEST2", [3])).to eql :GREEN
        end

        it "forgets the previous value when limits are disabled" do
          set_change_limits("TEST2", :SEQUENCE)
          expect(check_values("TEST2", [0, 1])).to eql :GREEN
          @p.stored = true
          expect(check_values("TEST2", [50])).to eql :GREEN
          @p.stored = false
          @p.disable_limits("TEST2")
          @p.enable_limits("TEST2")
          expect(check_values("TEST2", [10])).to eql :GREEN
          expect(check_values("TEST2", [11])).to eql :GREEN
          @p.stored = true
          expect(check_values("TEST2", [70])).to eql :GREEN
        end

        it "reports out of limits items" do
          set_change_limits("TEST2", :STATIC)
          check_values("TEST2", [1, 2])
          expect(@p.out_of_limits).to eql [["TGT", "PKT", "TEST2", :RED]]
        end
      end
    end

    describe "clone" do
      it "duplicates the packet" do
        p = Packet.new("tgt", "pkt")
        p.processors['PROCESSOR'] = Processor.new
        p.processors['PROCESSOR'].name = "TestProcessor"
        p2 = p.clone
        # No comparison operator
        # expect(p).to eql p2
        expect(p).to_not be p2
        expect(p2.target_name).to eql "TGT"
        expect(p2.packet_name).to eql "PKT"
        # No comparison operator
        # expect(p2.processors['PROCESSOR']).to eql p.processors['PROCESSOR']
        expect(p2.processors['PROCESSOR']).to_not be p.processors['PROCESSOR']
        expect(p2.processors['PROCESSOR'].name).to eql p.processors['PROCESSOR'].name
      end
    end

    describe "reset" do
      it "does nothing to the SYSTEM META packet" do
        p = Packet.new("SYSTEM", "META")
        time = Time.now
        p.received_time = time
        p.received_count = 50
        p.reset
        expect(p.received_time).to eql time
        expect(p.received_count).to eql 50
      end

      it "resets the received_time and received_count" do
        p = Packet.new("tgt", "pkt")
        p.processors['processor'] = double("reset", :reset => true)
        p.received_time = Time.now
        p.received_count = 50
        p.reset
        expect(p.received_time).to eql nil
        expect(p.received_count).to eql 0
      end

      it "clears the read conversion cache" do
        p = Packet.new("tgt", "pkt")
        p.append_item("item", 8, :UINT)
        i = p.get_item("ITEM")
        p.buffer = "\x04"
        i.read_conversion = GenericConversion.new("value / 2")
        expect(p.read("ITEM")).to be 2
        cache = p.instance_variable_get(:@read_conversion_cache)
        expect(cache[i]).to be 2
        p.reset
        expect(cache).to be_empty
      end
    end

    describe "as_json" do
      it "creates a hash" do
        packet = Packet.new("tgt", "pkt")
        packet.template = "\x00\x01\x02\x03"
        json = packet.as_json()
        expect(json['target_name']).to eql 'TGT'
        expect(json['packet_name']).to eql 'PKT'
        expect(json['items']).to eql []
        expect(json['accessor']).to eql "OpenC3::BinaryAccessor"
        expect(json['template']).to eql Base64.strict_encode64("\x00\x01\x02\x03")
      end

      it "handles many items" do
        packet = Packet.new("tgt", "pkt")
        (1..2048).each do |idx|
          (1..100).each do |field|
            packet.append_item("field_X#{field}_#{idx}", 64, :UINT)
          end
        end
        expect(packet.sorted_items.length).to eql 204800
        json_hash = {}
        packet.sorted_items.each do |item|
          json_hash[item.name] = nil
        end
        json = json_hash.as_json()
        expect(json.length).to eql 204800
      end

      it "extracts default values from template for accessor-based items" do
        packet = Packet.new("tgt", "pkt")
        packet.accessor = JsonAccessor.new(packet)
        template = '{"id_item":31, "item1":101, "more": { "item2":12, "item3":3.14, "item4":"Example", "item5":[4, 3, 2, 1] } }'
        packet.template = template

        # Add items with keys
        item1 = packet.append_item("ID_ITEM", 32, :INT)
        item1.key = "$.id_item"
        item1.default = 0  # Placeholder default

        item2 = packet.append_item("ITEM1", 16, :UINT)
        item2.key = "$.item1"
        item2.default = 0  # Placeholder default

        item3 = packet.append_item("ITEM5", 8, :UINT, 0)  # Array parameter
        item3.key = "$.more.item5"
        item3.default = 0  # Placeholder default

        json = packet.as_json()

        # Verify that defaults are extracted from the template
        id_item_json = json['items'].find { |i| i['name'] == 'ID_ITEM' }
        expect(id_item_json['default']).to eql 31

        item1_json = json['items'].find { |i| i['name'] == 'ITEM1' }
        expect(item1_json['default']).to eql 101

        item5_json = json['items'].find { |i| i['name'] == 'ITEM5' }
        expect(item5_json['default']).to eql [4, 3, 2, 1]
      end

      it "keeps original default when template read fails" do
        packet = Packet.new("tgt", "pkt")
        packet.accessor = JsonAccessor.new(packet)
        packet.template = '{"item1":101}'

        # Add an item with a key that doesn't exist in the template
        item1 = packet.append_item("ITEM1", 16, :UINT)
        item1.key = "$.nonexistent"
        item1.default = 99

        json = packet.as_json()

        # Should keep the original default since template read fails
        item1_json = json['items'].find { |i| i['name'] == 'ITEM1' }
        expect(item1_json['default']).to eql 99
      end
    end

    describe "decom" do
      it "creates decommutated array data" do
        p = Packet.new("tgt", "pkt")
        i1 = p.append_item("test1", 8, :UINT, 16)
        i1.read_conversion = GenericConversion.new("value * 2")
        i1.format_string = "0x%X"
        i1.units = 'C'

        buffer = "\x01\x02"
        p.buffer = buffer
        vals = p.decom
        expect(vals['TEST1']).to eql [1, 2]
        expect(vals['TEST1__C']).to eql [2, 4]
        expect(vals['TEST1__F']).to eql ['0x2 C', '0x4 C']
      end

      it "creates decommutated block data" do
        p = Packet.new("tgt", "pkt")
        p.append_item("block", 40, :BLOCK)
        buffer = "\x01\x02\x03\x04\05"
        p.buffer = buffer
        vals = p.decom
        expect(vals['BLOCK']).to eql "\x01\x02\x03\x04\x05"
      end

      it "creates decommutated data" do
        p = Packet.new("tgt", "pkt")
        i1 = p.append_item("test1", 8, :UINT, 16)
        i1.format_string = "0x%X"
        i1.units = 'C'
        i2 = p.append_item("test2", 16, :UINT)
        i2.states = { "TRUE" => 0x0304 }
        i3 = p.append_item("test3", 32, :UINT)
        i3.read_conversion = GenericConversion.new("value / 2")
        i3.limits.state = :RED
        i4 = p.define_item("test4", 0, 0, :DERIVED)
        i4.read_conversion = GenericConversion.new("packet.read('TEST1')")

        buffer = "\x01\x02\x03\x04\x04\x06\x08\x0A"
        p.buffer = buffer
        vals = p.decom
        expect(vals['TEST1']).to eql [1, 2]
        expect(vals['TEST2']).to eql 0x0304
        expect(vals['TEST3']).to eql 0x0406080A
        expect(vals['TEST4']).to eql [1, 2]

        expect(vals['TEST1__C']).to eql nil
        expect(vals['TEST2__C']).to eql "TRUE"
        expect(vals['TEST3__C']).to eql 0x02030405
        expect(vals['TEST4__C']).to eql nil

        expect(vals['TEST1__F']).to eql ['0x1 C', '0x2 C']
        expect(vals['TEST2__F']).to eql nil
        expect(vals['TEST3__F']).to eql nil
        expect(vals['TEST4__F']).to eql nil

        expect(vals['TEST3__L']).to eql :RED

        p.accessor = OpenC3::JsonAccessor.new(p)
        p.buffer = '{"test1": [1, 2], "test2": 5, "test3": 104}'
        vals = p.decom
        expect(vals['TEST1']).to eql [1, 2]
        expect(vals['TEST2']).to eql 5
        expect(vals['TEST3']).to eql 104
        expect(vals['TEST4']).to eql [1, 2]

        expect(vals['TEST1__C']).to eql nil
        expect(vals['TEST2__C']).to eql 5
        expect(vals['TEST3__C']).to eql 52
        expect(vals['TEST4__C']).to eql nil

        expect(vals['TEST1__F']).to eql ['0x1 C', '0x2 C']
        expect(vals['TEST2__F']).to eql nil
        expect(vals['TEST3__F']).to eql nil
        expect(vals['TEST4__F']).to eql nil

        expect(vals['TEST3__L']).to eql :RED
      end

      it "omits limits states when include_limits_states is false" do
        p = Packet.new("tgt", "pkt")
        i1 = p.append_item("test1", 8, :UINT)
        i1.limits.state = :GREEN
        i2 = p.append_item("test2", 16, :UINT)
        i2.read_conversion = GenericConversion.new("value * 2")
        i2.limits.state = :RED_HIGH

        buffer = "\x01\x00\x03"
        p.buffer = buffer

        # Default: limits states included
        vals = p.decom
        expect(vals['TEST1__L']).to eql :GREEN
        expect(vals['TEST2__L']).to eql :RED_HIGH

        # With include_limits_states: false, __L keys are omitted
        vals = p.decom(include_limits_states: false)
        expect(vals.key?('TEST1__L')).to be false
        expect(vals.key?('TEST2__L')).to be false
        # Other value types are still present
        expect(vals['TEST1']).to eql 1
        expect(vals['TEST2']).to eql 3
        expect(vals['TEST2__C']).to eql 6
      end

      it "includes limits states by default" do
        p = Packet.new("tgt", "pkt")
        i1 = p.append_item("test1", 8, :UINT)
        i1.limits.state = :YELLOW_LOW

        p.buffer = "\x05"
        vals = p.decom
        expect(vals['TEST1__L']).to eql :YELLOW_LOW
      end
    end

    describe "obfuscate" do
      it "does nothing if no buffer exists" do
        p = Packet.new("tgt", "pkt")
        p.append_item("test1", 8, :UINT)
        p.get_item("TEST1").obfuscate = true
        expect { p.obfuscate }.not_to raise_error
      end

      it "does nothing if no obfuscated items exist" do
        p = Packet.new("tgt", "pkt")
        p.append_item("test1", 8, :UINT)
        p.buffer = "\x01\x02\x03\x04"
        p.obfuscate
        expect(p.buffer).to eql "\x01\x02\x03\x04"
      end

      it "obfuscates a single UINT item" do
        p = Packet.new("tgt", "pkt")
        p.append_item("test1", 8, :UINT)
        i = p.get_item("TEST1")
        i.obfuscate = true
        p.update_obfuscated_items_cache(i)
        p.buffer = "\x01\x02\x03\x04"
        # Given values of obfuscated items are removed regardless of key case
        p.given_values = { 'test1' => 1, 'TEST2' => 2 }
        p.obfuscate
        expect(p.buffer).to eql "\x00\x02\x03\x04"
        expect(p.given_values).to eql({ 'TEST2' => 2 })
      end

      it "obfuscates multiple items" do
        p = Packet.new("tgt", "pkt")
        p.append_item("test1", 8, :UINT)
        p.append_item("test2", 16, :UINT)
        p.append_item("test3", 8, :UINT)
        i1 = p.get_item("TEST1")
        i1.obfuscate = true
        i2 = p.get_item("TEST3")
        i2.obfuscate = true
        p.update_obfuscated_items_cache(i1)
        p.update_obfuscated_items_cache(i2)
        p.buffer = "\x01\x02\x03\x04"
        p.obfuscate
        expect(p.buffer).to eql "\x00\x02\x03\x00"
      end

      it "obfuscates INT items" do
        p = Packet.new("tgt", "pkt")
        p.append_item("test1", 16, :INT)
        i = p.get_item("TEST1")
        i.obfuscate = true
        p.update_obfuscated_items_cache(i)
        p.buffer = "\xFF\xFE\x03\x04"
        p.obfuscate
        expect(p.buffer).to eql "\x00\x00\x03\x04"
      end

      it "obfuscates FLOAT items" do
        p = Packet.new("tgt", "pkt")
        p.append_item("test1", 32, :FLOAT)
        i = p.get_item("TEST1")
        i.obfuscate = true
        p.update_obfuscated_items_cache(i)
        p.buffer = "\x40\x49\x0F\xDB"
        p.obfuscate
        expect(p.buffer).to eql "\x00\x00\x00\x00"
      end

      it "obfuscates STRING items" do
        p = Packet.new("tgt", "pkt")
        p.append_item("test1", 32, :STRING)
        i = p.get_item("TEST1")
        i.obfuscate = true
        p.update_obfuscated_items_cache(i)
        p.buffer = "TEST"
        p.obfuscate
        expect(p.buffer).to eql "\x00\x00\x00\x00"
      end

      it "obfuscates BLOCK items" do
        p = Packet.new("tgt", "pkt")
        p.append_item("test1", 24, :BLOCK)
        i = p.get_item("TEST1")
        i.obfuscate = true
        p.update_obfuscated_items_cache(i)
        p.buffer = "\x01\x02\x03\x04"
        p.obfuscate
        expect(p.buffer).to eql "\x00\x00\x00\x04"
      end

      it "obfuscates array items" do
        p = Packet.new("tgt", "pkt")
        p.append_item("test1", 8, :UINT, 24)
        i = p.get_item("TEST1")
        i.obfuscate = true
        p.update_obfuscated_items_cache(i)
        p.buffer = "\x01\x02\x03\x04"
        p.obfuscate
        expect(p.buffer).to eql "\x00\x00\x00\x04"
      end

      it "obfuscates array STRING items" do
        p = Packet.new("tgt", "pkt")
        p.append_item("test1", 32, :STRING, 96)
        i = p.get_item("TEST1")
        i.obfuscate = true
        p.update_obfuscated_items_cache(i)
        p.buffer = "TESTTESTTEST"
        p.obfuscate
        expect(p.buffer).to eql "\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00"
      end

      it "obfuscates array BLOCK items" do
        p = Packet.new("tgt", "pkt")
        p.append_item("test1", 8, :UINT, 24)
        i = p.get_item("TEST1")
        i.obfuscate = true
        p.update_obfuscated_items_cache(i)
        p.buffer = "\x01\x02\x03\x01\x02\x03\x01\x02\x03"
        p.obfuscate
        expect(p.buffer).to eql "\x00\x00\x00\x01\x02\x03\x01\x02\x03"
      end

      it "skips DERIVED items" do
        p = Packet.new("tgt", "pkt")
        p.append_item("test1", 8, :UINT)
        p.define_item("test2", 0, 0, :DERIVED)
        i1 = p.get_item("TEST1")
        i1.obfuscate = true
        i2 = p.get_item("TEST2")
        i2.obfuscate = true
        p.update_obfuscated_items_cache(i1)
        p.update_obfuscated_items_cache(i2)
        p.buffer = "\x01\x02\x03\x04"
        p.obfuscate
        expect(p.buffer).to eql "\x00\x02\x03\x04"
      end

      it "handles mixed obfuscated and non-obfuscated items" do
        p = Packet.new("tgt", "pkt")
        p.append_item("normal1", 8, :UINT)
        p.append_item("secret1", 16, :UINT)
        p.append_item("normal2", 8, :UINT)
        p.append_item("secret2", 8, :UINT)
        i1 = p.get_item("SECRET1")
        i1.obfuscate = true
        i2 = p.get_item("SECRET2")
        i2.obfuscate = true
        p.update_obfuscated_items_cache(i1)
        p.update_obfuscated_items_cache(i2)
        p.buffer = "\x01\x02\x03\x04\x05"
        p.obfuscate
        expect(p.buffer).to eql "\x01\x00\x00\x04\x00"
      end

      it "handles failed obfuscation items" do
        p = Packet.new("tgt", "pkt")
        p.append_item("normal1", 8, :UINT)
        p.append_item("secret1", 16, :UINT)
        p.append_item("normal2", 8, :UINT)
        p.append_item("secret2", 8, :UINT)
        i1 = p.get_item("SECRET1")
        i1.obfuscate = true
        i2 = p.get_item("SECRET2")
        i2.obfuscate = true
        p.update_obfuscated_items_cache(i1)
        p.update_obfuscated_items_cache(i2)
        p.buffer = "\x01\x02\x03\x04\x05"

        allow(p).to receive(:read).with("SECRET1", :RAW).and_raise(StandardError.new("Obfuscation failed"))
        allow(p).to receive(:read).with("SECRET2", :RAW).and_return(0x05)
        allow(p).to receive(:write).with("SECRET2", 0, :RAW).and_call_original

        expect(Logger.instance).to receive(:error).with(/SECRET1 obfuscation failed/)

        p.obfuscate

        expect(p.buffer).to eql "\x01\x02\x03\x04\x00"
      end
    end

    describe "subpacketize" do
      it "returns array with single packet when no subpacketizer" do
        p = Packet.new("tgt", "pkt")
        p.append_item("item1", 8, :UINT)
        p.buffer = "\x01"
        result = p.subpacketize
        expect(result).to be_a(Array)
        expect(result.length).to eql 1
        expect(result[0]).to eql p
      end

      it "calls subpacketizer when present" do
        p = Packet.new("tgt", "pkt")
        p.append_item("item1", 8, :UINT)
        p.buffer = "\x01"

        subpacketizer = double("subpacketizer")
        expect(subpacketizer).to receive(:call).with(p).and_return([p, p.clone])
        p.subpacketizer = subpacketizer

        result = p.subpacketize
        expect(result).to be_a(Array)
        expect(result.length).to eql 2
      end
    end

    describe "subpacket attribute" do
      it "initializes to false" do
        p = Packet.new("tgt", "pkt")
        expect(p.subpacket).to eql false
      end

      it "can be set to true" do
        p = Packet.new("tgt", "pkt")
        p.subpacket = true
        expect(p.subpacket).to eql true
      end
    end

    describe "subpacketizer attribute" do
      it "initializes to nil" do
        p = Packet.new("tgt", "pkt")
        expect(p.subpacketizer).to eql nil
      end

      it "can be set to a subpacketizer object" do
        p = Packet.new("tgt", "pkt")
        subpacketizer = double("subpacketizer")
        p.subpacketizer = subpacketizer
        expect(p.subpacketizer).to eql subpacketizer
      end
    end

    describe "structurize_item" do
      it "can structurize items" do
        json_struct = Packet.new
        json_struct.accessor = JsonAccessor.new(json_struct)
        json_struct.virtual = true
        json_template = '{"id_item":1,"item1":101,"more":{"item2":12,"item3":3.14,"item4":"Example","item5":[]}}'
        json_struct.template = json_template
        item = json_struct.append_item("ITEM0", 32, :INT)
        item.default = 1
        item.key = "$.id_item"
        item = json_struct.append_item("ITEM1", 16, :UINT)
        item.default = 101
        item.key = "$.item1"
        item = json_struct.append_item("ITEM2", 16, :UINT)
        item.default = 12
        item.key = "$.more.item2"
        item = json_struct.append_item("ITEM3", 64, :FLOAT)
        item.default = 3.14
        item.key = "$.more.item3"
        item = json_struct.append_item("ITEM4", 128, :STRING)
        item.default = "Example"
        item.key = "$.more.item4"
        item = json_struct.append_item("ITEM5", 8, :UINT)
        item.array_size = 0
        item.default = []
        item.key = "$.more.item5"

        cbor_struct = Packet.new
        cbor_struct.accessor = CborAccessor.new(cbor_struct)
        cbor_struct.virtual = true
        cbor_template = {"id_item":2, "item1":101, "more": { "item2":12, "item3":3.14, "item4":"Example", "item5":[] } }.to_cbor
        cbor_struct.template = cbor_template
        item = cbor_struct.append_item("ITEM0", 32, :INT)
        item.default = 2
        item.key = "$.id_item"
        item = cbor_struct.append_item("ITEM1", 16, :UINT)
        item.default = 101
        item.key = "$.item1"
        item = cbor_struct.append_item("ITEM2", 16, :UINT)
        item.default = 12
        item.key = "$.more.item2"
        item = cbor_struct.append_item("ITEM3", 64, :FLOAT)
        item.default = 3.14
        item.key = "$.more.item3"
        item = cbor_struct.append_item("ITEM4", 128, :STRING)
        item.default = "Example"
        item.key = "$.more.item4"
        item = cbor_struct.append_item("ITEM5", 8, :UINT)
        item.array_size = 0
        item.default = []
        item.key = "$.more.item5"

        packet = Packet.new
        item = packet.append_item("JSON_LENGTH", 32, :UINT)
        item = packet.append_item("JSON", 0, :BLOCK)
        item.variable_bit_size = {'length_item_name' => "JSON_LENGTH", 'length_bits_per_count' => 8, 'length_value_bit_offset' => 0}
        packet.structurize_item(item, json_struct)
        item = packet.append_item("CBOR_LENGTH", 32, :UINT)
        item = packet.append_item("CBOR", 0, :BLOCK)
        item.variable_bit_size = {'length_item_name' => "CBOR_LENGTH", 'length_bits_per_count' => 8, 'length_value_bit_offset' => 0}
        packet.structurize_item(item, cbor_struct)

        packet.restore_defaults
        expect(packet.read("JSON_LENGTH")).to eq json_template.length
        expect(packet.read("JSON.ITEM0")).to eql 1
        expect(packet.read("JSON.ITEM1")).to eql 101
        expect(packet.read("JSON.ITEM2")).to eql 12
        expect(packet.read("JSON.ITEM3")).to be_within(0.01).of(3.14)
        expect(packet.read("JSON.ITEM4")).to eql "Example"
        expect(packet.read("JSON.ITEM5")).to eql []
        expect(packet.read("CBOR_LENGTH")).to eq cbor_template.length
        expect(packet.read("CBOR.ITEM0")).to eql 2
        expect(packet.read("CBOR.ITEM1")).to eql 101
        expect(packet.read("CBOR.ITEM2")).to eql 12
        expect(packet.read("CBOR.ITEM3")).to be_within(0.01).of(3.14)
        expect(packet.read("CBOR.ITEM4")).to eql "Example"
        expect(packet.read("CBOR.ITEM5")).to eql []

        packet.write("JSON.ITEM2", 202)
        expect(packet.read("JSON.ITEM2")).to eql 202
        expect(packet.read("JSON_LENGTH")).to eql (json_template.length + 1)
        packet.write("CBOR.ITEM2", 202)
        expect(packet.read("CBOR.ITEM2")).to eql 202
        expect(packet.read("CBOR_LENGTH")).to eq (cbor_template.length + 1)

        packet.restore_defaults
        expect(packet.read("JSON_LENGTH")).to eq json_template.length
        expect(packet.read("JSON.ITEM0")).to eql 1
        expect(packet.read("JSON.ITEM1")).to eql 101
        expect(packet.read("JSON.ITEM2")).to eql 12
        expect(packet.read("JSON.ITEM3")).to be_within(0.01).of(3.14)
        expect(packet.read("JSON.ITEM4")).to eql "Example"
        expect(packet.read("JSON.ITEM5")).to eql []
        expect(packet.read("CBOR_LENGTH")).to eq cbor_template.length
        expect(packet.read("CBOR.ITEM0")).to eql 2
        expect(packet.read("CBOR.ITEM1")).to eql 101
        expect(packet.read("CBOR.ITEM2")).to eql 12
        expect(packet.read("CBOR.ITEM3")).to be_within(0.01).of(3.14)
        expect(packet.read("CBOR.ITEM4")).to eql "Example"
        expect(packet.read("CBOR.ITEM5")).to eql []
      end
    end

    describe "short_buffer_allowed" do
      before(:each) do
        @packet = Packet.new("TGT", "PKT")
        @packet.append_item("ID", 16, :UINT)
        item = @packet.append_item("VAL", 16, :UINT)
        item.read_conversion = GenericConversion.new("value * 2")
        item.states = { "GOOD" => 1 }
        item.units = "V"
        item.format_string = "%0.1f"
        item.limits.values = { :DEFAULT => [1, 2, 4, 5] }
        item.limits.enabled = true
        @packet.short_buffer_allowed = true
        @packet.buffer = "\x00\x01"
      end

      it "returns nil for all value types of an item outside the buffer" do
        expect(@packet.read("ID")).to eq(1)
        # Conversions, states, format strings and units must not be applied to nil
        expect(@packet.read("VAL", :RAW)).to be_nil
        expect(@packet.read("VAL", :CONVERTED)).to be_nil
        expect(@packet.read("VAL", :FORMATTED)).to be_nil
        expect(@packet.read("VAL", :WITH_UNITS)).to be_nil
      end

      it "reads all items with limits states without raising" do
        expect(@packet.read_all(:CONVERTED)).to eq([["ID", 1], ["VAL", nil]])
        expect(@packet.read_all_with_limits_states(:CONVERTED)).to eq([["ID", 1, nil], ["VAL", nil, nil]])
      end

      it "checks limits without raising and leaves the item state nil" do
        @packet.check_limits
        expect(@packet.get_item("VAL").limits.state).to be_nil
      end

      it "does not identify a packet whose id item is outside the buffer" do
        packet = Packet.new("TGT", "PKT")
        packet.append_item("ID1", 16, :UINT)
        item = packet.append_item("ID2", 16, :UINT)
        item.id_value = 5
        packet.update_id_items(item)
        packet.short_buffer_allowed = true

        expect(packet.identify?("\x00\x01")).to be false
        expect(packet.identify?("\x00\x01\x00\x05")).to be true
        expect(packet.identify?("\x00\x01\x00\x06")).to be false
      end
    end
  end
end
