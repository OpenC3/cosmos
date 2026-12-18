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
require 'openc3/packets/structure'

module OpenC3
  describe Structure do
    describe "initialize", no_ext: true do
      it "complains about non string buffers" do
        expect { Structure.new(:BIG_ENDIAN, Array.new) }.to raise_error(TypeError, "wrong argument type Array (expected String)")
      end

      it "complains about unknown data types" do
        expect { Structure.new(:BLAH) }.to raise_error(ArgumentError, "Unknown endianness 'BLAH', must be :BIG_ENDIAN or :LITTLE_ENDIAN")
      end

      it "creates BIG_ENDIAN structures" do
        expect(Structure.new(:BIG_ENDIAN).default_endianness).to eql :BIG_ENDIAN
      end

      it "creates LITTLE_ENDIAN structures" do
        expect(Structure.new(:LITTLE_ENDIAN).default_endianness).to eql :LITTLE_ENDIAN
      end
    end # describe "initialize"

    describe "defined?" do
      it "returns true if any items have been defined" do
        s = Structure.new
        expect(s.defined?).to be false
        s.define_item("test1", 0, 8, :UINT)
        expect(s.defined?).to be true
      end
    end

    describe "length" do
      it "returns the length of the buffer" do
        s = Structure.new(:BIG_ENDIAN)
        s.append_item("test1", 16, :UINT)
        expect(s.length).to eql 2
      end

      it "allocates buffer if needed" do
        s = Structure.new(:BIG_ENDIAN)
        s.append_item("test1", 32, :UINT)
        expect(s.length).to eql 4
      end
    end

    describe "accessor" do
      it "returns the accessor" do
        s = Structure.new(:BIG_ENDIAN)
        expect(s.accessor).to be_a(BinaryAccessor)
      end
    end

    describe "read_items" do
      it "reads multiple items from buffer" do
        s = Structure.new(:BIG_ENDIAN)
        s.append_item("test1", 8, :UINT)
        s.append_item("test2", 16, :UINT)
        items = [s.get_item("test1"), s.get_item("test2")]
        buffer = "\x01\x02\x03"
        result = s.read_items(items, :RAW, buffer)
        expect(result["TEST1"]).to eql 1
        expect(result["TEST2"]).to eql 0x0203
      end

      it "allocates buffer if none provided" do
        s = Structure.new(:BIG_ENDIAN)
        s.append_item("test1", 8, :UINT)
        items = [s.get_item("test1")]
        result = s.read_items(items, :RAW, nil)
        expect(result["TEST1"]).to eql 0
      end
    end

    describe "write_items" do
      it "writes multiple items to buffer" do
        s = Structure.new(:BIG_ENDIAN)
        s.append_item("test1", 8, :UINT)
        s.append_item("test2", 16, :UINT)
        items = [s.get_item("test1"), s.get_item("test2")]
        values = [5, 0x0A0B]
        s.write_items(items, values)
        expect(s.read("test1")).to eql 5
        expect(s.read("test2")).to eql 0x0A0B
      end

      it "allocates buffer if none provided" do
        s = Structure.new(:BIG_ENDIAN)
        s.append_item("test1", 8, :UINT)
        items = [s.get_item("test1")]
        values = [10]
        s.write_items(items, values, :RAW, nil)
        expect(s.read("test1")).to eql 10
      end
    end

    describe "rename_item" do
      it "renames a previously defined item" do
        s = Structure.new
        expect(s.items["test1"]).to be_nil
        expect(s.sorted_items[0]).to be_nil
        s.define_item("test1", 0, 8, :UINT)
        expect(s.items["TEST1"]).not_to be_nil
        expect(s.sorted_items[0]).not_to be_nil
        expect(s.sorted_items[0].name).to eql "TEST1"
        s.rename_item("TEST1", "TEST2")
        expect(s.items["TEST1"]).to be_nil
        expect(s.items["TEST2"]).not_to be_nil
        expect(s.sorted_items[0].name).to eql "TEST2"
      end
    end

    describe "define_item" do
      before(:each) do
        @s = Structure.new
      end

      it "adds item to items and sorted_items" do
        expect(@s.items["test1"]).to be_nil
        expect(@s.sorted_items[0]).to be_nil
        @s.define_item("test1", 0, 8, :UINT)
        expect(@s.items["TEST1"]).not_to be_nil
        expect(@s.sorted_items[0]).not_to be_nil
        expect(@s.sorted_items[0].name).to eql "TEST1"
        expect(@s.defined_length).to eql 1
        expect(@s.fixed_size).to be true
      end

      it "adds items with negative bit offsets" do
        @s.define_item("test1", -8, 8, :UINT)
        expect(@s.defined_length).to eql 1
        @s.define_item("test2", 0, 4, :UINT)
        expect(@s.defined_length).to eql 2
        @s.define_item("test3", 4, 4, :UINT)
        expect(@s.defined_length).to eql 2
        @s.define_item("test4", 16, 0, :BLOCK)
        expect(@s.defined_length).to eql 3
        @s.define_item("test5", -16, 8, :UINT)
        expect(@s.defined_length).to eql 4
        expect(@s.fixed_size).to be false
        @s.buffer = "\x12\x34\x56\x78"
        expect(@s.read("test1")).to eql 0x78
        expect(@s.read("test2")).to eql 0x1
        expect(@s.read("test3")).to eql 0x2
        expect(@s.read("test4")).to eql "\x56\x78"
        expect(@s.read("test5")).to eql 0x56
      end

      it "adds item with negative offset" do
        expect { @s.define_item("test11", -64, 8, :UINT, 128) }.to raise_error(ArgumentError, "TEST11: Can't define an item with array_size 128 greater than negative bit_offset -64")
        expect { @s.define_item("test10", -64, 8, :UINT, -64) }.to raise_error(ArgumentError, "TEST10: Can't define an item with negative array_size -64 and negative bit_offset -64")
        expect { @s.define_item("test9", -64, -64, :BLOCK) }.to raise_error(ArgumentError, "TEST9: Can't define an item with negative bit_size -64 and negative bit_offset -64")
        expect { @s.define_item("test8", 0, -32, :BLOCK, 64) }.to raise_error(ArgumentError, "TEST8: bit_size cannot be negative or zero for array items")
        expect { @s.define_item("test7", 0, 0, :BLOCK, 64) }.to raise_error(ArgumentError, "TEST7: bit_size cannot be negative or zero for array items")
        expect { @s.define_item("test6", -24, 32, :UINT) }.to raise_error(ArgumentError, "TEST6: Can't define an item with bit_size 32 greater than negative bit_offset -24")
        @s.define_item("test5", -16, 8, :UINT)
        expect(@s.defined_length).to eql 2
        @s.define_item("test1", -8, 8, :UINT)
        expect(@s.defined_length).to eql 2
        @s.define_item("test2", 0, 4, :UINT)
        expect(@s.defined_length).to eql 3
        @s.define_item("test3", 4, 4, :UINT)
        expect(@s.defined_length).to eql 3
        @s.define_item("test4", 8, 0, :BLOCK)
        expect(@s.defined_length).to eql 3
        expect(@s.fixed_size).to be false
        @s.buffer = "\x12\x34\x56\x78\x90"
        expect(@s.read("test1")).to eql 0x90
        expect(@s.read("test2")).to eql 0x1
        expect(@s.read("test3")).to eql 0x2
        expect(@s.read("test4")).to eql "\x34\x56\x78\x90"
        expect(@s.read("test5")).to eql 0x78
      end

      it "recalulates sorted_items when adding multiple items" do
        @s.define_item("test1", 8, 32, :UINT)
        expect(@s.sorted_items[0].name).to eql "TEST1"
        expect(@s.defined_length).to eql 5
        @s.define_item("test2", 0, 8, :UINT)
        expect(@s.sorted_items[0].name).to eql "TEST2"
        expect(@s.defined_length).to eql 5
        @s.define_item("test3", 16, 8, :UINT)
        expect(@s.sorted_items[-1].name).to eql "TEST3"
        expect(@s.defined_length).to eql 5
        expect(@s.fixed_size).to be true
      end

      it "overwrites existing items" do
        @s.define_item("test1", 0, 8, :UINT)
        expect(@s.sorted_items[0].name).to eql "TEST1"
        expect(@s.items["TEST1"].bit_size).to eql 8
        expect(@s.items["TEST1"].data_type).to eql :UINT
        expect(@s.defined_length).to eql 1
        @s.define_item("test1", 0, 16, :INT)
        expect(@s.sorted_items[0].name).to eql "TEST1"
        expect(@s.items["TEST1"].bit_size).to eql 16
        expect(@s.items["TEST1"].data_type).to eql :INT
        expect(@s.defined_length).to eql 2
        expect(@s.fixed_size).to be true
      end

      it "recalculates the bit offsets for 0 size" do
        s = Structure.new(:BIG_ENDIAN)
        s.append_item("test1", 40, :BLOCK)
        s.append_item("test2", 0, :BLOCK)
        s.define_item("test3", -32, 16, :UINT)
        s.define_item("test4", -16, 16, :UINT)
        s.buffer = "\x01\x02\x03\x04\x05\x0a\x0b\x0b\x0a\xAA\x55\xBB\x66"
        expect(s.read("test1")).to eql "\x01\x02\x03\x04\x05"
        expect(s.read("test2")).to eql "\x0a\x0b\x0b\x0a\xAA\x55\xBB\x66"
        expect(s.read("test3")).to eql 0xAA55
        expect(s.read("test4")).to eql 0xBB66
      end

      it "correctly recalculates bit offsets" do
        s = Structure.new(:BIG_ENDIAN)
        s.append_item("item1", 8, :UINT)
        s.append_item("item2", 2, :UINT)
        item = s.append_item("item3", 6, :UINT)
        item.variable_bit_size = {'length_item_name' => "item2", 'length_bits_per_count' => 8, 'length_value_bit_offset' => 0}
        s.append_item("item4", 32, :UINT)
        s.append_item("item5", 32, :UINT)
        s.append_item("item6", 8, :UINT)
        item = s.append_item("item7", 0, :STRING)
        item.variable_bit_size = {'length_item_name' => "item6", 'length_bits_per_count' => 8, 'length_value_bit_offset' => 0}
        s.append_item("item8", 16, :UINT)

        bit_offsets = s.sorted_items.map {|si| si.bit_offset}
        expect(bit_offsets).to eql [0, 8, 10, 16, 48, 80, 88, 88]

        s.buffer = "\x00" * s.defined_length

        bit_offsets = s.sorted_items.map {|si| si.bit_offset}
        expect(bit_offsets).to eql [0, 8, 10, 16, 48, 80, 88, 88]

        s.buffer = "\x00\x80\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x02\x00\x00\x00\x00"

        bit_offsets = s.sorted_items.map {|si| si.bit_offset}
        expect(bit_offsets).to eql [0, 8, 10, 40, 72, 104, 112, 128]

        s.buffer = "\x00" * 13

        bit_offsets = s.sorted_items.map {|si| si.bit_offset}
        expect(bit_offsets).to eql [0, 8, 10, 16, 48, 80, 88, 88]
      end

      it "handles blocks" do
        s = Structure.new(:BIG_ENDIAN)
        s.append_item("ccsdsheader", 32, :UINT)
        s.append_item("ccsdslength", 16, :UINT)
        s.append_item("timesec", 32, :UINT)
        s.append_item("timeus", 32, :UINT)
        s.append_item("pktid", 16, :UINT)
        s.append_item("block", 8000, :BLOCK)
        s.append_item("image", 0, :BLOCK)
        s.define_item("bytes", 128, 32, :UINT)
        s.define_item("derived", 0, 0, :DERIVED)
        data = "\xDE\xAD\xBE\xEF\x55\x55\x00\x01\x02\x03\x04\x05\x06\x07\x08\x09"
        data += Array.new(1000) { Array(0..15).sample }.pack("C*")
        data += Array.new(10) { 10 }.pack("C*")

        s.buffer = data
        expect(s.read("ccsdsheader")).to eql 0xDEADBEEF
        expect(s.read("ccsdslength")).to eql 0x5555
        expect(s.read("timesec")).to eql 0x00010203
        expect(s.read("timeus")).to eql 0x04050607
        expect(s.read("pktid")).to eql 0x0809
        expect(s.read("block").length).to eql 1000
        expect(s.read("image")).to eql "\x0A\x0A\x0A\x0A\x0A\x0A\x0A\x0A\x0A\x0A"

        s.enable_method_missing
        s.block = Array.new(1000) { Array(0..15).sample }.pack("C*")
        s.image = Array.new(10) { 5 }.pack("C*")
        expect(s.read("ccsdsheader")).to eql 0xDEADBEEF
        expect(s.read("ccsdslength")).to eql 0x5555
        expect(s.read("timesec")).to eql 0x00010203
        expect(s.read("timeus")).to eql 0x04050607
        expect(s.read("pktid")).to eql 0x0809
        expect(s.read("block").length).to eql 1000
        expect(s.read("image")).to eql ([5]*10).pack("C*")
      end
    end # describe "define_item"

    describe "define" do
      before(:each) do
        @s = Structure.new
      end

      it "adds the item to items and sorted_items" do
        expect(@s.items["test1"]).to be_nil
        expect(@s.sorted_items[0]).to be_nil
        si = StructureItem.new("test1", 0, 8, :UINT, :BIG_ENDIAN)
        @s.define(si)
        expect(@s.items["TEST1"]).not_to be_nil
        expect(@s.sorted_items[0]).not_to be_nil
        expect(@s.sorted_items[0].name).to eql "TEST1"
        expect(@s.defined_length).to eql 1
        expect(@s.fixed_size).to be true
      end

      it "allows items to be defined on top of each other" do
        expect(@s.items["test1"]).to be_nil
        expect(@s.sorted_items[0]).to be_nil
        si = StructureItem.new("test1", 0, 8, :UINT, :BIG_ENDIAN)
        @s.define(si)
        expect(@s.sorted_items[0].name).to eql "TEST1"
        expect(@s.items["TEST1"].bit_offset).to eql 0
        expect(@s.items["TEST1"].bit_size).to eql 8
        expect(@s.items["TEST1"].data_type).to eql :UINT
        expect(@s.defined_length).to eql 1
        si = StructureItem.new("test2", 0, 16, :INT, :BIG_ENDIAN)
        @s.define(si)
        expect(@s.sorted_items[1].name).to eql "TEST2"
        expect(@s.items["TEST2"].bit_offset).to eql 0
        expect(@s.items["TEST2"].bit_size).to eql 16
        expect(@s.items["TEST2"].data_type).to eql :INT
        expect(@s.defined_length).to eql 2
        buffer = "\x01\x02"
        expect(@s.read_item(@s.get_item("test1"), :RAW, buffer)).to eql 1
        expect(@s.read_item(@s.get_item("test2"), :RAW, buffer)).to eql 258
      end

      it "overwrites existing items" do
        si = StructureItem.new("test1", 0, 8, :UINT, :BIG_ENDIAN)
        @s.define(si)
        expect(@s.sorted_items[0].name).to eql "TEST1"
        expect(@s.items["TEST1"].bit_size).to eql 8
        expect(@s.items["TEST1"].data_type).to eql :UINT
        expect(@s.defined_length).to eql 1
        si = StructureItem.new("test1", 0, 16, :INT, :BIG_ENDIAN)
        @s.define(si)
        expect(@s.items.length).to eql 1
        expect(@s.sorted_items.length).to eql 1
        expect(@s.sorted_items[0].name).to eql "TEST1"
        expect(@s.items["TEST1"].bit_size).to eql 16
        expect(@s.items["TEST1"].data_type).to eql :INT
        expect(@s.defined_length).to eql 2
        expect(@s.fixed_size).to be true
      end
    end

    describe "append_item" do
      before(:each) do
        @s = Structure.new
      end

      it "appends an item to items" do
        @s.define_item("test1", 0, 8, :UINT)
        @s.append_item("test2", 16, :UINT)
        expect(@s.items["TEST2"].bit_size).to eql 16
        expect(@s.sorted_items[0].name).to eql "TEST1"
        expect(@s.sorted_items[1].name).to eql "TEST2"
        expect(@s.defined_length).to eql 3
      end

      it "appends an item after an array item " do
        @s.define_item("test1", 0, 8, :UINT, 16)
        expect(@s.items["TEST1"].bit_size).to eql 8
        expect(@s.sorted_items[0].name).to eql "TEST1"
        expect(@s.sorted_items[1]).to be_nil
        expect(@s.defined_length).to eql 2
        @s.append_item("test2", 16, :UINT)
        expect(@s.items["TEST2"].bit_size).to eql 16
        expect(@s.sorted_items[0].name).to eql "TEST1"
        expect(@s.sorted_items[1].name).to eql "TEST2"
        expect(@s.defined_length).to eql 4
      end

      it "appends a DERIVED item at offset zero" do
        @s.append_item("test1", 8, :UINT)
        @s.append_item("derived1", 0, :DERIVED)
        expect(@s.items["DERIVED1"].bit_offset).to eql 0
      end
    end

    describe "append" do
      before(:each) do
        @s = Structure.new
      end

      it "appends an item to the structure" do
        @s.define_item("test1", 0, 8, :UINT)
        item = StructureItem.new("test2", 0, 16, :UINT, :BIG_ENDIAN)
        @s.append(item)
        # Bit offset should change because we appended the item
        expect(@s.items["TEST2"].bit_offset).to eql 8
        expect(@s.sorted_items[0].name).to eql "TEST1"
        expect(@s.sorted_items[1].name).to eql "TEST2"
        expect(@s.defined_length).to eql 3
      end

      it "appends a DERIVED item to the structure" do
        @s.append_item("test1", 8, :UINT)
        item = StructureItem.new("derived1", 0, 0, :DERIVED, :BIG_ENDIAN)
        @s.append(item)
        expect(@s.items["DERIVED1"].bit_offset).to eql 0
      end
    end

    describe "get_item" do
      before(:each) do
        @s = Structure.new
        @s.define_item("test1", 0, 8, :UINT)
      end

      it "returns a defined item" do
        expect(@s.get_item("test1")).not_to be_nil
      end

      it "complains if an item doesn't exist" do
        expect { @s.get_item("test2") }.to raise_error(ArgumentError, "Unknown item: test2 (get_item)")
      end
    end

    describe "set_item" do
      before(:each) do
        @s = Structure.new
        @s.define_item("test1", 0, 8, :UINT)
      end

      it "sets a defined item" do
        item = @s.get_item("test1")
        expect(item.bit_size).to eql 8
        item.bit_size = 16
        @s.set_item(item)
        expect(@s.get_item("test1").bit_size).to eql 16
      end

      it "complains if an item doesn't exist" do
        item = @s.get_item("test1")
        item.name = "TEST2"
        expect { @s.set_item(item) }.to raise_error(ArgumentError, "Unknown item: TEST2 - Ensure item name is uppercase")
      end
    end

    describe "delete_item" do
      before(:each) do
        @s = Structure.new(:BIG_ENDIAN)
        @s.define_item("test1", 0, 8, :UINT)
      end

      it "removes the item and leaves a hole" do
        @s.append_item("test2", 16, :UINT)
        expect(@s.defined_length).to eql 3
        @s.delete_item("test1")
        expect { @s.get_item("test1") }.to raise_error(ArgumentError, "Unknown item: test1 (get_item)")
        expect(@s.defined_length).to eql 3
        expect(@s.items["TEST1"]).to be_nil
        expect(@s.items["TEST2"]).not_to be_nil
        expect(@s.sorted_items.length).to eql 1
        expect(@s.sorted_items[0]).to eql(@s.get_item("test2"))
        buffer = "\x01\x02\x03"
        expect(@s.read("test2", :RAW, buffer)).to eql 0x0203
      end

      it "allows new items to be defined in place" do
        @s.append_item("test2", 16, :UINT)
        @s.append_item("test3", 8, :UINT)
        expect(@s.defined_length).to eql 4
        # Delete the first 2 items, note a 3 byte hole now exists
        @s.delete_item("test1")
        @s.delete_item("test2")
        expect(@s.defined_length).to eql 4
        expect(@s.items.length).to eql 1
        expect(@s.sorted_items.length).to eql 1
        # Fill the hole and overlap the last byte
        @s.define_item("test4", 0, 16, :UINT)
        @s.define_item("test5", 16, 16, :UINT)
        @s.define_item("test6", 32, 32, :UINT)
        buffer = "\x01\x02\x03\x04\x05\x06\x07\x08"
        expect(@s.read("test4", :RAW, buffer)).to eql 0x0102
        expect(@s.read("test5", :RAW, buffer)).to eql 0x0304
        expect(@s.read("test6", :RAW, buffer)).to eql 0x05060708
        # test3 is still defined
        expect(@s.read("test3", :RAW, buffer)).to eql 0x04
        expect(@s.items.length).to eql 4
        expect(@s.sorted_items.length).to eql 4
        # Check that everything is sorted correctly
        expect(@s.sorted_items[0].name).to eql "TEST4"
        expect(@s.sorted_items[1].name).to eql "TEST5"
        expect(@s.sorted_items[2].name).to eql "TEST3"
        expect(@s.sorted_items[3].name).to eql "TEST6"
      end
    end

    describe "read_item", no_ext: true do
      it "works if no buffer given" do
        s = Structure.new
        s.define_item("test1", 0, 8, :UINT)
        expect(s.read_item(s.get_item("test1"), :RAW, nil)).to eql 0
      end

      it "reads data from the buffer" do
        s = Structure.new
        s.define_item("test1", 0, 8, :UINT)
        buffer = "\x01"
        expect(s.read_item(s.get_item("test1"), :RAW, buffer)).to eql 1
      end

      it "reads array data from the buffer" do
        s = Structure.new
        s.define_item("test1", 0, 8, :UINT, 16)
        buffer = "\x01\x02"
        expect(s.read_item(s.get_item("test1"), :RAW, buffer)).to eql [1, 2]
      end
    end

    describe "write_item" do
      it "works if no buffer given" do
        s = Structure.new
        s.define_item("test1", 0, 8, :UINT)
        s.write_item(s.get_item("test1"), 1, :RAW, nil)
        expect(s.read_item(s.get_item("test1"), :RAW, nil)).to eql 1
      end

      it "writes data to the buffer" do
        s = Structure.new
        s.define_item("test1", 0, 8, :UINT)
        buffer = "\x01"
        expect(s.read_item(s.get_item("test1"), :RAW, buffer)).to eql 1
        s.write_item(s.get_item("test1"), 2, :RAW, buffer)
        expect(s.read_item(s.get_item("test1"), :RAW, buffer)).to eql 2
      end

      it "writes array data to the buffer" do
        s = Structure.new
        s.define_item("test1", 0, 8, :UINT, 16)
        buffer = "\x01\x02"
        expect(s.read_item(s.get_item("test1"), :RAW, buffer)).to eql [1, 2]
        s.write_item(s.get_item("test1"), [3, 4], :RAW, buffer)
        expect(s.read_item(s.get_item("test1"), :RAW, buffer)).to eql [3, 4]
      end
    end

    describe "read" do
      it "complains if item doesn't exist" do
        expect { Structure.new.read("BLAH") }.to raise_error(ArgumentError, "Unknown item: BLAH (get_item)")
      end

      it "reads data from the buffer" do
        s = Structure.new
        s.define_item("test1", 0, 8, :UINT)
        buffer = "\x01"
        expect(s.read("test1", :RAW, buffer)).to eql 1
      end

      it "reads until null byte for STRING items" do
        s = Structure.new
        s.define_item("test1", 0, 80, :STRING)
        buffer = "\x4E\x4F\x4F\x50\x00\x4E\x4F\x4F\x50\x0A" # NOOP<NULL>NOOP\n
        expect(s.read("test1", :CONVERTED, buffer)).to eql "NOOP"
      end

      it "reads the entire buffer for BLOCK items" do
        s = Structure.new
        s.define_item("test1", 0, 80, :BLOCK)
        buffer = "\x4E\x4F\x4F\x50\x00\x4E\x4F\x4F\x50\x0A" # NOOP<NULL>NOOP\n
        expect(s.read("test1", :CONVERTED, buffer)).to eql "NOOP\x00NOOP\n"
      end

      it "reads array data from the buffer" do
        s = Structure.new
        s.define_item("test1", 0, 8, :UINT, 16)
        buffer = "\x01\x02"
        expect(s.read("test1", :RAW, buffer)).to eql [1, 2]
      end
    end

    describe "write" do
      it "complains if item doesn't exist" do
        expect { Structure.new.write("BLAH", 0) }.to raise_error(ArgumentError, "Unknown item: BLAH (get_item)")
      end

      it "writes data to the buffer" do
        s = Structure.new
        s.define_item("test1", 0, 8, :UINT)
        buffer = "\x01"
        expect(s.read("test1", :RAW, buffer)).to eql 1
        s.write("test1", 2, :RAW, buffer)
        expect(s.read("test1", :RAW, buffer)).to eql 2
      end

      it "writes array data to the buffer" do
        s = Structure.new
        s.define_item("test1", 0, 8, :UINT, 16)
        buffer = "\x01\x02"
        expect(s.read("test1", :RAW, buffer)).to eql [1, 2]
        s.write("test1", [3, 4], :RAW, buffer)
        expect(s.read("test1", :RAW, buffer)).to eql [3, 4]
      end

      it "writes full size 64 bit integers" do
        s = Structure.new(:BIG_ENDIAN)
        s.define_item("test1", 0, 64, :UINT)
        s.define_item("test2", 64, 64, :INT)
        buffer = "\x00" * 16
        expect(s.read("test1", :RAW, buffer)).to eql 0
        expect(s.read("test2", :RAW, buffer)).to eql 0
        s.write("test1", BinaryAccessor::MAX_UINT64, :RAW, buffer)
        expect(s.read("test1", :RAW, buffer)).to eql BinaryAccessor::MAX_UINT64
        s.write("test2", BinaryAccessor::MIN_INT64, :RAW, buffer)
        expect(s.read("test2", :RAW, buffer)).to eql BinaryAccessor::MIN_INT64
        s.write("test2", BinaryAccessor::MAX_INT64, :RAW, buffer)
        expect(s.read("test2", :RAW, buffer)).to eql BinaryAccessor::MAX_INT64
      end
    end

    describe "read_all" do
      it "reads all defined items" do
        s = Structure.new(:BIG_ENDIAN)
        s.append_item("test1", 8, :UINT, 16)
        s.append_item("test2", 16, :UINT)
        s.append_item("test3", 32, :UINT)

        buffer = "\x01\x02\x03\x04\x05\x06\x07\x08"
        vals = s.read_all(:RAW, buffer)
        expect(vals[0][0]).to eql "TEST1"
        expect(vals[1][0]).to eql "TEST2"
        expect(vals[2][0]).to eql "TEST3"
        expect(vals[0][1]).to eql [1, 2]
        expect(vals[1][1]).to eql 0x0304
        expect(vals[2][1]).to eql 0x05060708
      end

      it "reads all defined items synchronized" do
        s = Structure.new(:BIG_ENDIAN)
        s.append_item("test1", 8, :UINT, 16)
        s.append_item("test2", 16, :UINT)
        s.append_item("test3", 32, :UINT)

        buffer = "\x01\x02\x03\x04\x05\x06\x07\x08"
        vals = s.read_all(:RAW, buffer, false)
        expect(vals[0][0]).to eql "TEST1"
        expect(vals[1][0]).to eql "TEST2"
        expect(vals[2][0]).to eql "TEST3"
        expect(vals[0][1]).to eql [1, 2]
        expect(vals[1][1]).to eql 0x0304
        expect(vals[2][1]).to eql 0x05060708
      end
    end

    describe "formatted" do
      it "prints out all the items and values" do
        s = Structure.new(:BIG_ENDIAN)
        s.append_item("test1", 8, :UINT, 16)
        s.write("test1", [1, 2])
        s.append_item("test2", 16, :UINT)
        s.write("test2", 3456)
        s.append_item("test3", 32, :BLOCK)
        s.write("test3", "\x07\x08\x09\x0A")
        expect(s.formatted).to include("TEST1: [1, 2]")
        expect(s.formatted).to include("TEST2: 3456")
        expect(s.formatted).to include("TEST3")
        expect(s.formatted).to include("00000000: 07 08 09 0A")
      end

      it "alters the indentation of the item" do
        s = Structure.new(:BIG_ENDIAN)
        s.append_item("test1", 8, :UINT, 16)
        s.write("test1", [1, 2])
        s.append_item("test2", 16, :UINT)
        s.write("test2", 3456)
        s.append_item("test3", 32, :BLOCK)
        s.write("test3", "\x07\x08\x09\x0A")
        expect(s.formatted(:CONVERTED, 4)).to include("    TEST1: [1, 2]")
        expect(s.formatted(:CONVERTED, 4)).to include("    TEST2: 3456")
        expect(s.formatted(:CONVERTED, 4)).to include("    TEST3")
        expect(s.formatted(:CONVERTED, 4)).to include("    00000000: 07 08 09 0A")
      end

      it "processes uses a different buffer" do
        s = Structure.new(:BIG_ENDIAN)
        s.append_item("test1", 8, :UINT, 16)
        s.write("test1", [1, 2])
        s.append_item("test2", 16, :UINT)
        s.write("test2", 3456)
        s.append_item("test3", 32, :BLOCK)
        s.write("test3", "\x07\x08\x09\x0A")
        buffer = "\x0A\x0B\x0C\x0D\xDE\xAD\xBE\xEF"
        expect(s.formatted(:CONVERTED, 0, buffer)).to include("TEST1: [10, 11]")
        expect(s.formatted(:CONVERTED, 0, buffer)).to include("TEST2: 3085")
        expect(s.formatted(:CONVERTED, 0, buffer)).to include("TEST3")
        expect(s.formatted(:CONVERTED, 0, buffer)).to include("00000000: DE AD BE EF")
      end

      it "ignores items" do
        s = Structure.new(:BIG_ENDIAN)
        s.append_item("test1", 8, :UINT, 16)
        s.write("test1", [1, 2])
        s.append_item("test2", 16, :UINT)
        s.write("test2", 3456)
        s.append_item("test3", 32, :BLOCK)
        s.write("test3", "\x07\x08\x09\x0A")
        expect(s.formatted(:CONVERTED, 0, s.buffer, %w(TEST1 TEST3))).to eq("TEST2: 3456\n")
        expect(s.formatted(:CONVERTED, 0, s.buffer, %w(TEST1 TEST2 TEST3))).to eq("")
      end

      it "skips hidden items" do
        s = Structure.new(:BIG_ENDIAN)
        s.append_item("test1", 8, :UINT)
        s.write("test1", 5)
        s.append_item("test2", 8, :UINT)
        s.write("test2", 10)
        s.items["TEST2"].hidden = true
        result = s.formatted
        expect(result).to include("TEST1: 5")
        expect(result).not_to include("TEST2")
      end
    end

    describe "buffer" do
      it "returns the buffer" do
        s = Structure.new(:BIG_ENDIAN)
        s.append_item("test1", 8, :UINT, 16)
        s.write("test1", [1, 2])
        s.append_item("test2", 16, :UINT)
        s.write("test2", 0x0304)
        s.append_item("test3", 32, :UINT)
        s.write("test3", 0x05060708)
        expect(s.buffer).to eql "\x01\x02\x03\x04\x05\x06\x07\x08"
        expect(s.buffer).to_not be s.buffer
        expect(s.buffer(false)).to be s.buffer(false)
      end
    end

    describe "buffer=" do
      it "complains if the given buffer is too small" do
        s = Structure.new(:BIG_ENDIAN)
        s.append_item("test1", 16, :UINT)
        expect { s.buffer = "\x00" }.to raise_error(RuntimeError, "Buffer length less than defined length")
      end

      it "complains if the given buffer is too big" do
        s = Structure.new(:BIG_ENDIAN)
        s.append_item("test1", 16, :UINT)
        expect { s.buffer = "\x00\x00\x00" }.to raise_error(RuntimeError, "Buffer length greater than defined length")
      end

      it "does not complain if the given buffer is too big and we're not fixed length" do
        s = Structure.new(:BIG_ENDIAN)
        s.append_item("test1", 8, :UINT)
        s.append_item("test2", 0, :BLOCK)
        s.buffer = "\x01\x02\x03"
        expect(s.read("test1")).to eql 1
        expect(s.read("test2")).to eql "\x02\x03"
      end

      it "sets the buffer" do
        s = Structure.new(:BIG_ENDIAN)
        s.append_item("test1", 8, :UINT, 16)
        s.write("test1", [1, 2])
        s.append_item("test2", 16, :UINT)
        s.write("test2", 0x0304)
        s.append_item("test3", 32, :UINT)
        s.write("test3", 0x05060708)
        expect(s.read("test1")).to eql [1, 2]
        expect(s.read("test2")).to eql 0x0304
        expect(s.read("test3")).to eql 0x05060708
        s.buffer = "\x00\x01\x02\x03\x04\x05\x06\x07"
        expect(s.read("test1")).to eql [0, 1]
        expect(s.read("test2")).to eql 0x0203
        expect(s.read("test3")).to eql 0x04050607
      end

      it "recalculates the bit offsets for 0 size" do
        s = Structure.new(:BIG_ENDIAN)
        s.append_item("test1", 80, :BLOCK)
        s.append_item("test2", 0, :BLOCK)
        s.define_item("test3", -16, 16, :UINT)
        s.buffer = "\x00\x01\x02\x03\x04\x05\x06\x07\x08\x09" +
          "\x0a\x0b\x0c\x0d\x0e\x0f\x0f\x0e\x0d\x0c\x0b\x0a\xAA\x55"
        expect(s.read("test1")).to eql "\x00\x01\x02\x03\x04\x05\x06\x07\x08\x09"
        expect(s.read("test2")).to eql "\x0a\x0b\x0c\x0d\x0e\x0f\x0f\x0e\x0d\x0c\x0b\x0a\xaa\x55"
        expect(s.read("test3")).to eql 0xAA55
      end
    end

    describe "clone" do
      it "duplicates the structure with a new buffer" do
        s = Structure.new(:BIG_ENDIAN)
        s.append_item("test1", 8, :UINT, 16)
        s.write("test1", [1, 2])
        s.append_item("test2", 16, :UINT)
        s.write("test2", 0x0304)
        s.append_item("test3", 32, :UINT)
        s.write("test3", 0x05060708)
        # Get a reference to the original buffer
        old_buffer = s.buffer(false)

        s2 = s.clone
        # Ensure we didn't modify the original buffer object
        expect(s.buffer(false)).to be old_buffer
        # Check that they are equal in value
        expect(s2.buffer(false)).to eql s.buffer(false)
        # But not the same object
        expect(s2.buffer(false)).to_not be s.buffer(false)
        expect(s2.read("test1")).to eql [1, 2]
        expect(s2.read("test2")).to eql 0x0304
        expect(s2.read("test3")).to eql 0x05060708
        s2.write("test1", [0, 0])
        expect(s2.read("test1")).to eql [0, 0]
        # Ensure we didn't change the original
        expect(s.read("test1")).to eql [1, 2]
      end
    end

    describe "deep_copy" do
      it "duplicates the structure and items" do
        s = Structure.new(:BIG_ENDIAN)
        s.append_item("test1", 8, :UINT, 16)
        s.write("test1", [1, 2])
        s.append_item("test2", 16, :UINT)
        s.write("test2", 0x0304)
        s.append_item("test3", 32, :UINT)
        s.write("test3", 0x05060708)

        s2 = s.deep_copy()
        expect(s.items["TEST1"].overflow).to eql :ERROR
        expect(s2.items["TEST1"].overflow).to eql :ERROR
        # Change something about the item in the original
        s.items["TEST1"].overflow = :SATURATE
        expect(s.items["TEST1"].overflow).to eql :SATURATE
        # Verify the deep_copy didn't change
        expect(s2.items["TEST1"].overflow).to eql :ERROR
      end
    end

    describe "enable_method_missing" do
      it "enables reading by name" do
        s = Structure.new(:BIG_ENDIAN)
        s.append_item("test1", 8, :UINT, 16)
        s.write("test1", [1, 2])
        s.enable_method_missing
        expect(s.test1).to eql [1, 2]
      end

      it "enables writing by name" do
        s = Structure.new(:BIG_ENDIAN)
        s.append_item("test1", 8, :UINT, 16)
        s.write("test1", [1, 2])
        s.enable_method_missing
        expect(s.test1).to eql [1, 2]
        s.test1 = [3, 4]
        expect(s.test1).to eql [3, 4]
      end

      it "works if there is no buffer" do
        s = Structure.new(:BIG_ENDIAN, nil)
        s.append_item("test1", 8, :UINT, 16)
        s.enable_method_missing
        s.test1 = [5, 6]
        expect(s.test1).to eql [5, 6]
      end

      it "complains if it can't find an item" do
        s = Structure.new(:BIG_ENDIAN)
        s.enable_method_missing
        expect { s.test1 }.to raise_error(ArgumentError, "Unknown item: test1 (get_item)")
      end
    end

    describe "set_item" do
      it "handles variable_bit_size items" do
        s = Structure.new(:BIG_ENDIAN)
        s.append_item("length", 8, :UINT)
        s.append_item("data", 8, :UINT)
        item = s.get_item("data")
        item.variable_bit_size = {'length_item_name' => 'LENGTH', 'length_value_bit_offset' => 0, 'length_bits_per_count' => 8}
        s.set_item(item)
      end

      it "does not treat arrays with zero size as QUIC integers" do
        # This test ensures arrays with original_array_size=0 are NOT treated as QUIC integers.
        # In Ruby, `not 0` is false (0 is truthy), so this works correctly.
        # This test exists for parity with the Python test which caught a bug where
        # `not item.original_array_size` incorrectly returned True for arrays with original_array_size=0
        # (in Python, `not 0` is True because 0 is falsy).
        s = Structure.new(:BIG_ENDIAN)
        # Define ARRAY1_LENGTH (32 bits)
        s.append_item("ARRAY1_LENGTH", 32, :UINT)
        # Define ARRAY1 as an array with 0 initial size
        item = s.append_item("ARRAY1", 8, :UINT, 0) # array_size=0
        item.variable_bit_size = {'length_item_name' => 'ARRAY1_LENGTH', 'length_bits_per_count' => 8, 'length_value_bit_offset' => 0}
        s.set_item(item)

        # ARRAY1 is at bit_offset 32 (after ARRAY1_LENGTH)
        expect(s.get_item("ARRAY1").bit_offset).to eql 32

        # defined_length_bits should still be 32 (ARRAY1_LENGTH only, since ARRAY1 has 0 size)
        # If arrays were incorrectly treated as QUIC integers, it would be 38 (32 + 6 for QUIC minimum)
        expect(s.defined_length_bits).to eql 32

        # Now append ARRAY2_LENGTH - it should be at bit_offset 32 (same as ARRAY1 since ARRAY1 has 0 size)
        s.append_item("ARRAY2_LENGTH", 32, :UINT)
        expect(s.get_item("ARRAY2_LENGTH").bit_offset).to eql 32

        # Define ARRAY2 as an array with 0 initial size
        item2 = s.append_item("ARRAY2", 8, :UINT, 0) # array_size=0
        item2.variable_bit_size = {'length_item_name' => 'ARRAY2_LENGTH', 'length_bits_per_count' => 8, 'length_value_bit_offset' => 0}
        s.set_item(item2)

        # ARRAY2 should be at bit_offset 64 (after both LENGTH fields)
        expect(s.get_item("ARRAY2").bit_offset).to eql 64

        # Total defined_length should be 8 bytes (64 bits)
        expect(s.defined_length_bits).to eql 64
        expect(s.defined_length).to eql 8
      end

      it "raises if the length item reads nil for a variable_bit_size item" do
        # When short_buffer_allowed is true and the length item falls outside the
        # buffer, reading it returns nil. calculate_total_bit_size must not silently
        # use the nil value - it should raise a descriptive error.
        s = Structure.new(:BIG_ENDIAN)
        s.append_item("LENGTH", 32, :UINT)
        item = s.append_item("DATA", 8, :UINT, 0)
        item.variable_bit_size = {'length_item_name' => 'LENGTH', 'length_bits_per_count' => 8, 'length_value_bit_offset' => 0}
        s.set_item(item)
        s.short_buffer_allowed = true
        # Buffer is too short to contain the 32 bit LENGTH item, so LENGTH reads nil
        expect { s.buffer = "\x00\x01" }.to raise_error(/Length value LENGTH for item DATA is nil/)
      end

      it "rejects a variable size that moves a trailing item outside the packet buffer" do
        s = Structure.new(:BIG_ENDIAN)
        s.append_item("LENGTH", 32, :UINT)
        item = s.append_item("DATA", 8, :UINT, 0)
        item.variable_bit_size = {'length_item_name' => 'LENGTH', 'length_bits_per_count' => 8, 'length_value_bit_offset' => 0}
        s.set_item(item)
        s.append_item("TRAILER", 32, :UINT)

        # This length would move TRAILER to bit offset 0x80000000. Before the
        # native bounds fix, reading it overflowed the ending-byte calculation.
        # Without ALLOW_SHORT the packet must be rejected outright.
        expect { s.buffer = [268_435_452, 0].pack("N2") }.to raise_error(
          ArgumentError,
          /Variable bit size 2147483616 for item DATA exceeds the 32 bits available in the buffer/
        )
      end

      def block_structure
        s = Structure.new(:BIG_ENDIAN)
        s.append_item("LENGTH", 32, :UINT)
        item = s.append_item("DATA", 0, :BLOCK)
        item.variable_bit_size = { 'length_item_name' => 'LENGTH', 'length_bits_per_count' => 8, 'length_value_bit_offset' => 0 }
        s.set_item(item)
        s.append_item("TRAILER", 32, :UINT)
        s
      end

      it "keeps the previous buffer and offsets when a length is larger than the buffer" do
        s = block_structure()
        good_buffer = [2].pack("N") + "\x01\x02" + [0xDEADBEEF].pack("N")
        s.buffer = good_buffer
        expect(s.get_item("TRAILER").bit_offset).to eql 48

        bad_buffer = [65536].pack("N") + "\x03\x04" + [0x11111111].pack("N")
        expect { s.buffer = bad_buffer }.to raise_error(VariableBitSizeError, /Variable bit size 524288 for item DATA exceeds the 48 bits available/)
        expect(s.buffer).to eql good_buffer
        expect(s.read("LENGTH")).to eql 2
        expect(s.read("DATA")).to eql "\x01\x02"
        expect(s.get_item("TRAILER").bit_offset).to eql 48
        expect(s.read("TRAILER")).to eql 0xDEADBEEF

        # The next good buffer is processed normally
        s.buffer = [1].pack("N") + "\x05" + [0xCAFEBABE].pack("N")
        expect(s.read("DATA")).to eql "\x05"
        expect(s.get_item("TRAILER").bit_offset).to eql 40
        expect(s.read("TRAILER")).to eql 0xCAFEBABE
      end

      it "returns to the defined offsets when a length is larger than the first buffer" do
        s = block_structure()
        expect { s.buffer = [65536].pack("N") + "\x03\x04" + [0x11111111].pack("N") }.to raise_error(VariableBitSizeError)
        expect(s.get_item("TRAILER").bit_offset).to eql 32
        expect(s.read("LENGTH")).to eql 0
      end

      it "subclasses ArgumentError so existing rescues still catch it" do
        expect(VariableBitSizeError.ancestors).to include(ArgumentError)
      end

      it "returns nil when a variable size moves a trailing item outside the packet buffer" do
        s = Structure.new(:BIG_ENDIAN)
        s.append_item("LENGTH", 32, :UINT)
        item = s.append_item("DATA", 8, :UINT, 0)
        item.variable_bit_size = {'length_item_name' => 'LENGTH', 'length_bits_per_count' => 8, 'length_value_bit_offset' => 0}
        s.set_item(item)
        s.append_item("TRAILER", 32, :UINT)
        s.short_buffer_allowed = true

        # This length moves TRAILER beyond the native signed-int range. A short
        # packet should still be accepted, and both unavailable items should be
        # reported as nil without reaching the native accessor.
        s.buffer = [268_435_452, 0].pack("N2")

        expect(s.read("DATA")).to be_nil
        expect(s.read("TRAILER")).to be_nil
      end
    end

    describe "short_buffer_allowed" do
      it "returns nil for a truncated variable_bit_size item when short_buffer_allowed is true" do
        s = Structure.new(:BIG_ENDIAN)
        s.append_item("LENGTH", 32, :UINT)
        item = s.append_item("DATA", 8, :UINT, 0)
        item.variable_bit_size = {'length_item_name' => 'LENGTH', 'length_bits_per_count' => 8, 'length_value_bit_offset' => 0}
        s.set_item(item)
        s.short_buffer_allowed = true

        # LENGTH is present and says DATA contains two bytes, but only one byte
        # of DATA was received. ALLOW_SHORT should preserve the short buffer and
        # make the truncated item unreadable rather than reject the packet.
        s.buffer = [2].pack("N") + "\xAA"

        expect(s.read("DATA")).to be_nil
        expect(s.buffer.length).to eq(5)
      end

      it "returns nil for items outside buffer bounds when short_buffer_allowed is true" do
        s = Structure.new(:BIG_ENDIAN)
        s.append_item("item1", 16, :UINT)
        s.append_item("item2", 16, :UINT)
        s.append_item("item3", 16, :UINT)
        s.short_buffer_allowed = true
        # Set a short buffer that only contains data for item1
        s.buffer = "\x00\x01"
        # item1 should read successfully
        expect(s.read("item1")).to eq(1)
        # item2 and item3 should return nil since they're outside the buffer
        expect(s.read("item2")).to be_nil
        expect(s.read("item3")).to be_nil
        # Buffer should remain at its original size (not padded)
        expect(s.buffer.length).to eq(2)
      end

      it "raises error when short_buffer_allowed is false" do
        s = Structure.new(:BIG_ENDIAN)
        s.append_item("item1", 16, :UINT)
        s.append_item("item2", 16, :UINT)
        expect { s.buffer = "\x00\x01" }.to raise_error(RuntimeError, /Buffer length less than defined length/)
      end

      context "with OPENC3_ALLOW_SHORT_ZERO_FILL" do
        before(:each) { @saved_zero_fill = ENV['OPENC3_ALLOW_SHORT_ZERO_FILL'] }
        after(:each) { ENV['OPENC3_ALLOW_SHORT_ZERO_FILL'] = @saved_zero_fill }

        it "zero fills a short buffer to the defined length when enabled" do
          ENV['OPENC3_ALLOW_SHORT_ZERO_FILL'] = 'true'
          s = Structure.new(:BIG_ENDIAN)
          s.append_item("item1", 16, :UINT)
          s.append_item("item2", 16, :UINT)
          s.append_item("item3", 16, :UINT)
          s.short_buffer_allowed = true
          s.buffer = "\x00\x01"
          expect(s.buffer.length).to eq(6)
          expect(s.buffer).to eql("\x00\x01\x00\x00\x00\x00")
          expect(s.read("item1")).to eq(1)
          expect(s.read("item2")).to eq(0)
          expect(s.read("item3")).to eq(0)
        end

        it "keeps the buffer short when disabled" do
          ENV['OPENC3_ALLOW_SHORT_ZERO_FILL'] = 'false'
          s = Structure.new(:BIG_ENDIAN)
          s.append_item("item1", 16, :UINT)
          s.append_item("item2", 16, :UINT)
          s.short_buffer_allowed = true
          s.buffer = "\x00\x01"
          expect(s.buffer.length).to eq(2)
          expect(s.read("item2")).to be_nil
        end

        it "still raises when short_buffer_allowed is false" do
          ENV['OPENC3_ALLOW_SHORT_ZERO_FILL'] = '1'
          s = Structure.new(:BIG_ENDIAN)
          s.append_item("item1", 16, :UINT)
          s.append_item("item2", 16, :UINT)
          expect { s.buffer = "\x00\x01" }.to raise_error(RuntimeError, /Buffer length less than defined length/)
        end
      end

      it "returns nil for STRING and BLOCK items outside buffer bounds" do
        s = Structure.new(:BIG_ENDIAN)
        s.append_item("ID", 16, :UINT)
        s.append_item("STR", 64, :STRING)
        s.append_item("BLK", 32, :BLOCK)
        s.short_buffer_allowed = true
        # Only ID and 2 bytes of the 8 byte STRING were received
        s.buffer = "\x00\x01AB"

        expect(s.read("ID")).to eq(1)
        expect(s.read("STR")).to be_nil
        expect(s.read("BLK")).to be_nil
        expect(s.buffer.length).to eq(4)
      end

      it "returns nil for an array item truncated mid array" do
        s = Structure.new(:BIG_ENDIAN)
        s.append_item("ID", 16, :UINT)
        s.append_item("ARY", 8, :UINT, 32) # 4 element array
        s.short_buffer_allowed = true
        # Only 2 of the 4 array elements were received
        s.buffer = "\x00\x01\xAA\xBB"

        expect(s.read("ID")).to eq(1)
        expect(s.read("ARY")).to be_nil
      end

      it "reads a fill to end item using only the bytes received" do
        s = Structure.new(:BIG_ENDIAN)
        s.append_item("ID", 16, :UINT)
        s.append_item("REST", 0, :BLOCK) # bit size determined by buffer length
        s.short_buffer_allowed = true
        s.buffer = "\x00\x01\xAA"

        expect(s.read("ID")).to eq(1)
        expect(s.read("REST")).to eq("\xAA")
      end

      it "returns nil for a fill to end item that starts past the buffer" do
        s = Structure.new(:BIG_ENDIAN)
        s.append_item("ID", 16, :UINT)
        s.append_item("REST", 0, :BLOCK)
        s.append_item("TRAILER", -16, :UINT) # negative bit size
        s.short_buffer_allowed = true
        # The buffer ends before ID does, so REST calculates a negative bit size
        s.buffer = "\x00"

        expect(s.read("ID")).to be_nil
        expect(s.read("REST")).to be_nil
      end

      it "reads all items and formats without raising" do
        s = Structure.new(:BIG_ENDIAN)
        s.append_item("item1", 16, :UINT)
        s.append_item("item2", 16, :UINT)
        s.short_buffer_allowed = true
        s.buffer = "\x00\x01"

        expect(s.read_all).to eq([["ITEM1", 1], ["ITEM2", nil]])
        expect(s.formatted).to eq("ITEM1: 1\nITEM2: \n")
      end

      it "raises a buffer error when writing an item outside buffer bounds" do
        s = Structure.new(:BIG_ENDIAN)
        s.append_item("item1", 16, :UINT)
        s.append_item("item2", 16, :UINT)
        s.short_buffer_allowed = true
        s.buffer = "\x00\x01"

        # Reads return nil but writes must not silently grow or corrupt the buffer
        expect { s.write("item2", 5) }.to raise_error(
          ArgumentError, /2 byte buffer insufficient to write UINT at bit_offset 16 with bit_size 16/
        )
        expect(s.buffer.length).to eq(2)
      end

      it "raises a buffer error rather than RangeError when writing beyond the native int range" do
        s = Structure.new(:BIG_ENDIAN)
        s.append_item("LENGTH", 32, :UINT)
        item = s.append_item("DATA", 8, :UINT, 0)
        item.variable_bit_size = {'length_item_name' => 'LENGTH', 'length_bits_per_count' => 8, 'length_value_bit_offset' => 0}
        s.set_item(item)
        s.append_item("TRAILER", 32, :UINT)
        s.short_buffer_allowed = true
        # Pushes TRAILER to bit offset 0x80000000 which does not fit in a C int
        s.buffer = [268_435_452, 0].pack("N2")

        expect { s.write("TRAILER", 5) }.to raise_error(
          ArgumentError, /8 byte buffer insufficient to write UINT/
        )
      end
    end
  end # describe Structure
end
