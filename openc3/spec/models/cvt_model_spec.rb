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
require 'openc3/models/cvt_model'

module OpenC3
  describe CvtModel do
    def update_temp1(time: Time.now)
      json_hash = {}
      json_hash["TEMP1"]    = 1
      json_hash["TEMP1__C"] = 2
      json_hash["TEMP1__F"] = "2.00 C"
      json_hash["TEMP1__L"] = :GREEN
      json_hash["RECEIVED_TIMESECONDS"] = time.to_f
      CvtModel.set(json_hash, target_name: "INST", packet_name: "HEALTH_STATUS", scope: "DEFAULT")
    end

    def check_temp1
      expect(CvtModel.get_item("INST", "HEALTH_STATUS", "TEMP1", type: :RAW, scope: "DEFAULT")).to eql 1
      expect(CvtModel.get_item("INST", "HEALTH_STATUS", "TEMP1", type: :CONVERTED, scope: "DEFAULT")).to eql 2
      expect(CvtModel.get_item("INST", "HEALTH_STATUS", "TEMP1", type: :FORMATTED, scope: "DEFAULT")).to eql "2.00 C"
    end

    before(:each) do
      mock_redis()
      setup_system()
      local_s3()
      # Packets cached by one example would otherwise be read by the next
      CvtModel.class_variable_get(:@@packet_cache).clear
    end

    after(:all) do
      local_s3_unset()
    end

    describe "self.set" do
      it "sets multiple values in the CVT" do
        update_temp1()
        check_temp1()
      end

      it "decoms and sets" do
        packet = Packet.new("TGT", "PKT", :BIG_ENDIAN, 'packet', "\x01\x02\x00\x01\x02\x03\x04")
        packet.append_item("ary", 8, :UINT, 16)
        i = packet.get_item("ARY")
        i.read_conversion = GenericConversion.new("value * 2")
        i.format_string = "0x%x"
        i.units = 'V'
        packet.append_item("block", 40, :BLOCK)

        json_hash = CvtModel.build_json_from_packet(packet)
        CvtModel.set(json_hash, target_name: packet.target_name, packet_name: packet.packet_name, scope: 'DEFAULT')

        expect(CvtModel.get_item("TGT", "PKT", "ARY", type: :RAW, scope: "DEFAULT")).to eql [1, 2]
        expect(CvtModel.get_item("TGT", "PKT", "ARY", type: :CONVERTED, scope: "DEFAULT")).to eql [2, 4]
        expect(CvtModel.get_item("TGT", "PKT", "ARY", type: :FORMATTED, scope: "DEFAULT")).to eql '["0x2 V", "0x4 V"]'
        expect(CvtModel.get_item("TGT", "PKT", "ARY", type: :WITH_UNITS, scope: "DEFAULT")).to eql '["0x2 V", "0x4 V"]'
        expect(CvtModel.get_item("TGT", "PKT", "BLOCK", type: :RAW, scope: "DEFAULT")).to eql "\x00\x01\x02\x03\x04"
      end

      it "passes include_limits_states through to packet.decom" do
        packet = Packet.new("TGT", "PKT", :BIG_ENDIAN, 'packet', "\x01\x02")
        item = packet.append_item("val", 16, :UINT)
        item.limits.state = :RED_HIGH

        json_hash = CvtModel.build_json_from_packet(packet)
        expect(json_hash['VAL__L']).to eql :RED_HIGH

        json_hash = CvtModel.build_json_from_packet(packet, include_limits_states: false)
        expect(json_hash.key?('VAL__L')).to be false
        expect(json_hash['VAL']).to eql 0x0102
      end
    end

    describe "self.del" do
      it "deletes a target / packet from the CVT" do
        update_temp1()
        expect(Store.hkeys("DEFAULT__tlm__INST")).to eql ["HEALTH_STATUS"]
        CvtModel.del(target_name: "INST", packet_name: "HEALTH_STATUS", scope: "DEFAULT")
        expect(Store.hkeys("DEFAULT__tlm__INST")).to eql []
      end
    end

    describe "self.set_item" do
      it "raises for an unknown type" do
        update_temp1()
        expect { CvtModel.set_item("INST", "HEALTH_STATUS", "TEMP1", 0, type: :OTHER, scope: "DEFAULT") }.to raise_error(/Unknown type 'OTHER'/)
      end

      it "temporarily sets a single value in the CVT" do
        update_temp1()

        CvtModel.set_item("INST", "HEALTH_STATUS", "TEMP1", 0, type: :RAW, scope: "DEFAULT")
        # Verify the :RAW value changed
        expect(CvtModel.get_item("INST", "HEALTH_STATUS", "TEMP1", type: :RAW, scope: "DEFAULT")).to eql 0
        # Verify none of the other values change
        expect(CvtModel.get_item("INST", "HEALTH_STATUS", "TEMP1", type: :CONVERTED, scope: "DEFAULT")).to eql 2
        expect(CvtModel.get_item("INST", "HEALTH_STATUS", "TEMP1", type: :FORMATTED, scope: "DEFAULT")).to eql "2.00 C"
        expect(CvtModel.get_item("INST", "HEALTH_STATUS", "TEMP1", type: :WITH_UNITS, scope: "DEFAULT")).to eql "2.00 C"

        CvtModel.set_item("INST", "HEALTH_STATUS", "TEMP1", 0, type: :CONVERTED, scope: "DEFAULT")
        expect(CvtModel.get_item("INST", "HEALTH_STATUS", "TEMP1", type: :CONVERTED, scope: "DEFAULT")).to eql 0
        # Even thought we set 0 (Integer) we should get back a string "0"
        CvtModel.set_item("INST", "HEALTH_STATUS", "TEMP1", 0, type: :FORMATTED, scope: "DEFAULT")
        expect(CvtModel.get_item("INST", "HEALTH_STATUS", "TEMP1", type: :FORMATTED, scope: "DEFAULT")).to eql "0"
        # Even thought we set 0 (Integer) we should get back a string "0"
        CvtModel.set_item("INST", "HEALTH_STATUS", "TEMP1", 0, type: :WITH_UNITS, scope: "DEFAULT")
        expect(CvtModel.get_item("INST", "HEALTH_STATUS", "TEMP1", type: :WITH_UNITS, scope: "DEFAULT")).to eql "0"

        # Simulate TEMP1 being updated by a new packet
        update_temp1()
        # Verify we're all back to normal
        check_temp1()
      end

      it "temporarily sets all values in the CVT" do
        update_temp1()

        CvtModel.set_item("INST", "HEALTH_STATUS", "TEMP1", 0, type: :ALL, scope: "DEFAULT")
        # Verify all values changed
        expect(CvtModel.get_item("INST", "HEALTH_STATUS", "TEMP1", type: :RAW, scope: "DEFAULT")).to eql 0
        expect(CvtModel.get_item("INST", "HEALTH_STATUS", "TEMP1", type: :CONVERTED, scope: "DEFAULT")).to eql 0
        expect(CvtModel.get_item("INST", "HEALTH_STATUS", "TEMP1", type: :FORMATTED, scope: "DEFAULT")).to eql "0"
        expect(CvtModel.get_item("INST", "HEALTH_STATUS", "TEMP1", type: :WITH_UNITS, scope: "DEFAULT")).to eql "0"

        # Simulate TEMP1 being updated by a new packet
        update_temp1()
        # Verify we're all back to normal
        check_temp1()
      end
    end

    describe "self.get_item" do
      it "raises for an unknown type" do
        expect { CvtModel.get_item("INST", "HEALTH_STATUS", "TEMP1", type: :OTHER, scope: "DEFAULT") }.to raise_error(/Unknown type 'OTHER'/)
      end

      it "falls down to the next type value if the requested type doesn't exist" do
        json_hash = {}
        # TEMP2 is RAW, CONVERTED, FORMATTED only
        json_hash["TEMP2"]    = 3 # Values must be JSON encoded
        json_hash["TEMP2__C"] = 4
        json_hash["TEMP2__F"] = "4.00"
        # TEMP3 is RAW, CONVERTED only
        json_hash["TEMP3"]    = 5 # Values must be JSON encoded
        json_hash["TEMP3__C"] = 6
        # TEMP3 is RAW only
        json_hash["TEMP4"]    = 7 # Values must be JSON encoded
        CvtModel.set(json_hash, target_name: "INST", packet_name: "HEALTH_STATUS", scope: "DEFAULT")

        # Verify TEMP2
        expect(CvtModel.get_item("INST", "HEALTH_STATUS", "TEMP2", type: :RAW, scope: "DEFAULT")).to eql 3
        expect(CvtModel.get_item("INST", "HEALTH_STATUS", "TEMP2", type: :CONVERTED, scope: "DEFAULT")).to eql 4
        expect(CvtModel.get_item("INST", "HEALTH_STATUS", "TEMP2", type: :FORMATTED, scope: "DEFAULT")).to eql "4.00"
        expect(CvtModel.get_item("INST", "HEALTH_STATUS", "TEMP2", type: :WITH_UNITS, scope: "DEFAULT")).to eql "4.00" # Same as FORMATTED
        # Verify TEMP3
        expect(CvtModel.get_item("INST", "HEALTH_STATUS", "TEMP3", type: :RAW, scope: "DEFAULT")).to eql 5
        expect(CvtModel.get_item("INST", "HEALTH_STATUS", "TEMP3", type: :CONVERTED, scope: "DEFAULT")).to eql 6
        expect(CvtModel.get_item("INST", "HEALTH_STATUS", "TEMP3", type: :FORMATTED, scope: "DEFAULT")).to eql "6" # Same as CONVERTED but String
        expect(CvtModel.get_item("INST", "HEALTH_STATUS", "TEMP3", type: :WITH_UNITS, scope: "DEFAULT")).to eql "6" # Same as CONVERTED but String
        # Verify TEMP4
        expect(CvtModel.get_item("INST", "HEALTH_STATUS", "TEMP4", type: :RAW, scope: "DEFAULT")).to eql 7
        expect(CvtModel.get_item("INST", "HEALTH_STATUS", "TEMP4", type: :CONVERTED, scope: "DEFAULT")).to eql 7 # Same as RAW
        expect(CvtModel.get_item("INST", "HEALTH_STATUS", "TEMP4", type: :FORMATTED, scope: "DEFAULT")).to eql "7" # Same as RAW but String
        expect(CvtModel.get_item("INST", "HEALTH_STATUS", "TEMP4", type: :WITH_UNITS, scope: "DEFAULT")).to eql "7" # Same as RAW but String
      end
    end

    describe "self.get_tlm_values" do
      it "returns an empty array with no values" do
        expect(CvtModel.get_tlm_values([])).to eql([])
      end

      it "raises on invalid packets" do
        expect { CvtModel.get_tlm_values([["NOPE","BLAH","TEMP1","RAW"]]) }.to raise_error("Packet 'NOPE BLAH' has no current values in CVT")
      end

      it "raises on invalid types" do
        update_temp1()
        expect { CvtModel.get_tlm_values([["INST","HEALTH_STATUS","TEMP1","NOPE"]]) }.to raise_error("Unknown value type 'NOPE'")
      end

      it "returns [nil, nil] from an unset item" do
        json_hash = {}
        json_hash["TEMP2"] = nil
        CvtModel.set(json_hash, target_name: "INST", packet_name: "HEALTH_STATUS", scope: "DEFAULT")
        values = [["INST","HEALTH_STATUS","TEMP2","RAW"]]
        result = CvtModel.get_tlm_values(values)
        expect(result.length).to eql 1
        expect(result[0].length).to eql 2
        expect(result[0][0]).to eql nil
        expect(result[0][1]).to eql nil
      end

      it "gets different value types from the CVT" do
        update_temp1()
        values = [["INST","HEALTH_STATUS","TEMP1","RAW"],["INST","HEALTH_STATUS","TEMP1","CONVERTED"], ["INST","HEALTH_STATUS","TEMP1","FORMATTED"], ["INST","HEALTH_STATUS","TEMP1","WITH_UNITS"]]
        result = CvtModel.get_tlm_values(values)
        expect(result[0][0]).to eql 1
        expect(result[0][1]).to eql :GREEN
        expect(result[1][0]).to eql 2
        expect(result[1][1]).to eql :GREEN
        expect(result[2][0]).to eql "2.00 C"
        expect(result[2][1]).to eql :GREEN
        expect(result[3][0]).to eql "2.00 C"
        expect(result[3][1]).to eql :GREEN
      end

      it "marks values stale" do
        update_temp1(time: Time.now - 10)
        values = [["INST","HEALTH_STATUS","TEMP1","RAW"]]
        result = CvtModel.get_tlm_values(values, stale_time: 9)
        expect(result[0][0]).to eql 1
        expect(result[0][1]).to eql :STALE
        result = CvtModel.get_tlm_values(values, stale_time: 11)
        expect(result[0][0]).to eql 1
        expect(result[0][1]).to eql :GREEN
      end

      it "never marks LIMITS_GROUP values stale" do
        update_temp1(time: Time.now - 10)
        CvtModel.set({ "TEMPS" => 2, "TEMPS__C" => "RED", "TEMPS__L" => :RED, "RECEIVED_TIMESECONDS" => (Time.now - 10).to_f },
          target_name: "GRP", packet_name: "LIMITS_GROUP", scope: "DEFAULT")
        values = [["GRP", "LIMITS_GROUP", "TEMPS", "CONVERTED"], ["INST", "HEALTH_STATUS", "TEMP1", "RAW"]]
        result = CvtModel.get_tlm_values(values, stale_time: 9)
        expect(result[0]).to eql ["RED", :RED]
        expect(result[1][1]).to eql :STALE
      end

      it "returns overridden values" do
        update_temp1()
        json_hash = {}
        json_hash["DATA"] = "\x00\x01\x02"
        json_hash["RECEIVED_TIMESECONDS"] = Time.now.to_f
        CvtModel.set(json_hash, target_name: "INST", packet_name: "DATA", scope: "DEFAULT")
        CvtModel.override("INST", "HEALTH_STATUS", "TEMP1", 0, type: :RAW, scope: "DEFAULT")
        values = [["INST","HEALTH_STATUS","TEMP1","RAW"], ["INST","HEALTH_STATUS","TEMP1","CONVERTED"], ["INST","DATA","DATA","RAW"]]
        result = CvtModel.get_tlm_values(values)
        expect(result[0][0]).to eql 0
        expect(result[0][1]).to be_nil
        expect(result[1][0]).to eql 2
        expect(result[1][1]).to eql :GREEN
        expect(result[2][0]).to eql "\x00\x01\x02"
        expect(result[2][1]).to be_nil
        CvtModel.normalize("INST", "HEALTH_STATUS", "TEMP1", type: :RAW, scope: "DEFAULT")
      end
    end

    describe "override" do
      it "raises for an unknown type" do
        expect { CvtModel.override("INST", "HEALTH_STATUS", "TEMP1", 0, type: :OTHER, scope: "DEFAULT") }.to raise_error(/Unknown type 'OTHER'/)
      end

      it "overrides a value in the CVT" do
        update_temp1()
        expect(CvtModel.get_item("INST", "HEALTH_STATUS", "TEMP1", type: :RAW, scope: "DEFAULT")).to eql 1
        CvtModel.override("INST", "HEALTH_STATUS", "TEMP1", 0, type: :RAW, scope: "DEFAULT")
        expect(CvtModel.get_item("INST", "HEALTH_STATUS", "TEMP1", type: :RAW, scope: "DEFAULT")).to eql 0
        expect(CvtModel.get_item("INST", "HEALTH_STATUS", "TEMP1", type: :CONVERTED, scope: "DEFAULT")).to eql 2
        CvtModel.override("INST", "HEALTH_STATUS", "TEMP1", 0, type: :CONVERTED, scope: "DEFAULT")
        expect(CvtModel.get_item("INST", "HEALTH_STATUS", "TEMP1", type: :CONVERTED, scope: "DEFAULT")).to eql 0
        expect(CvtModel.get_item("INST", "HEALTH_STATUS", "TEMP1", type: :FORMATTED, scope: "DEFAULT")).to eql "2.00 C"
        CvtModel.override("INST", "HEALTH_STATUS", "TEMP1", 0, type: :FORMATTED, scope: "DEFAULT")
        expect(CvtModel.get_item("INST", "HEALTH_STATUS", "TEMP1", type: :FORMATTED, scope: "DEFAULT")).to eql "0"
        expect(CvtModel.get_item("INST", "HEALTH_STATUS", "TEMP1", type: :WITH_UNITS, scope: "DEFAULT")).to eql "0"
        CvtModel.override("INST", "HEALTH_STATUS", "TEMP1", 0, type: :WITH_UNITS, scope: "DEFAULT")
        expect(CvtModel.get_item("INST", "HEALTH_STATUS", "TEMP1", type: :WITH_UNITS, scope: "DEFAULT")).to eql "0"
        # Simulate TEMP1 being updated by a new packet
        update_temp1()
        # Verify we're still over-ridden
        expect(CvtModel.get_item("INST", "HEALTH_STATUS", "TEMP1", type: :RAW, scope: "DEFAULT")).to eql 0
        CvtModel.normalize("INST", "HEALTH_STATUS", "TEMP1", type: :ALL, scope: "DEFAULT")
      end

      it "overrides all value in the CVT" do
        update_temp1()
        CvtModel.override("INST", "HEALTH_STATUS", "TEMP1", 0, scope: "DEFAULT") # default is ALL
        expect(CvtModel.get_item("INST", "HEALTH_STATUS", "TEMP1", type: :RAW, scope: "DEFAULT")).to eql 0
        expect(CvtModel.get_item("INST", "HEALTH_STATUS", "TEMP1", type: :CONVERTED, scope: "DEFAULT")).to eql 0
        expect(CvtModel.get_item("INST", "HEALTH_STATUS", "TEMP1", type: :FORMATTED, scope: "DEFAULT")).to eql '0'
        expect(CvtModel.get_item("INST", "HEALTH_STATUS", "TEMP1", type: :WITH_UNITS, scope: "DEFAULT")).to eql '0'
        CvtModel.normalize("INST", "HEALTH_STATUS", "TEMP1", type: :ALL, scope: "DEFAULT")
      end
    end

    describe "normalize" do
      it "raises for an unknown type" do
        expect { CvtModel.normalize("INST", "HEALTH_STATUS", "TEMP1", type: :OTHER, scope: "DEFAULT") }.to raise_error(/Unknown type 'OTHER'/)
      end

      it "does nothing if no value overridden" do
        update_temp1()
        cache_copy = CvtModel.class_variable_get(:@@override_cache).dup
        CvtModel.normalize("INST", "HEALTH_STATUS", "TEMP1", type: :RAW, scope: "DEFAULT")
        expect(cache_copy).to eql CvtModel.class_variable_get(:@@override_cache)
        check_temp1()
      end

      it "normalizes an override value type in the CVT" do
        update_temp1()
        CvtModel.override("INST", "HEALTH_STATUS", "TEMP1", 0, type: :ALL, scope: "DEFAULT")
        # This is an implementation detail but it matters that we clear it once all overrides are clear
        expect(Store.hget("DEFAULT__override__INST", "HEALTH_STATUS")).not_to be_nil

        CvtModel.normalize("INST", "HEALTH_STATUS", "TEMP1", type: :RAW, scope: "DEFAULT")
        expect(CvtModel.get_item("INST", "HEALTH_STATUS", "TEMP1", type: :RAW, scope: "DEFAULT")).to eql 1
        # The rest are still overridden
        expect(CvtModel.get_item("INST", "HEALTH_STATUS", "TEMP1", type: :CONVERTED, scope: "DEFAULT")).to eql 0
        expect(CvtModel.get_item("INST", "HEALTH_STATUS", "TEMP1", type: :FORMATTED, scope: "DEFAULT")).to eql "0"
        expect(CvtModel.get_item("INST", "HEALTH_STATUS", "TEMP1", type: :WITH_UNITS, scope: "DEFAULT")).to eql "0"

        CvtModel.normalize("INST", "HEALTH_STATUS", "TEMP1", type: :WITH_UNITS, scope: "DEFAULT")
        expect(CvtModel.get_item("INST", "HEALTH_STATUS", "TEMP1", type: :WITH_UNITS, scope: "DEFAULT")).to eql "2.00 C"
        CvtModel.normalize("INST", "HEALTH_STATUS", "TEMP1", type: :CONVERTED, scope: "DEFAULT")
        expect(CvtModel.get_item("INST", "HEALTH_STATUS", "TEMP1", type: :CONVERTED, scope: "DEFAULT")).to eql 2
        CvtModel.normalize("INST", "HEALTH_STATUS", "TEMP1", type: :FORMATTED, scope: "DEFAULT")
        expect(CvtModel.get_item("INST", "HEALTH_STATUS", "TEMP1", type: :FORMATTED, scope: "DEFAULT")).to eql "2.00 C"
        # Once the last override is gone the key should be cleared
        expect(Store.hget("DEFAULT__override__INST", "HEALTH_STATUS")).to be_nil
      end

      it "normalizes every value type in the CVT" do
        update_temp1()
        CvtModel.override("INST", "HEALTH_STATUS", "TEMP1", 10, type: :ALL, scope: "DEFAULT")
        # This is an implementation detail but it matters that we clear it once all overrides are clear
        expect(Store.hget("DEFAULT__override__INST", "HEALTH_STATUS")).not_to be_nil
        expect(CvtModel.get_item("INST", "HEALTH_STATUS", "TEMP1", type: :RAW, scope: "DEFAULT")).to eql 10
        expect(CvtModel.get_item("INST", "HEALTH_STATUS", "TEMP1", type: :CONVERTED, scope: "DEFAULT")).to eql 10
        expect(CvtModel.get_item("INST", "HEALTH_STATUS", "TEMP1", type: :FORMATTED, scope: "DEFAULT")).to eql "10"
        expect(CvtModel.get_item("INST", "HEALTH_STATUS", "TEMP1", type: :WITH_UNITS, scope: "DEFAULT")).to eql "10"
        CvtModel.normalize("INST", "HEALTH_STATUS", "TEMP1", type: :ALL, scope: "DEFAULT")
        # Once the last override is gone the key should be cleared
        expect(Store.hget("DEFAULT__override__INST", "HEALTH_STATUS")).to be_nil
        check_temp1()
      end
    end

    describe "determine latest packet" do
      it "for item" do
        packet_name = ""
        update_temp1()
        CvtModel.override("INST", "HEALTH_STATUS", "TEMP1", 10, type: :ALL, scope: "DEFAULT")
        expect{ packet_name = CvtModel.determine_latest_packet_for_item('INST', 'HEALTH_STATUS', cache_timeout: nil, scope: 'DEFAULT') }
          .to(raise_error do |error|
            expect(error).to be_a(RuntimeError)
            expect(error.message).to match(/.*[Target]|[Item] 'INST[ LATESH_U]?' does not exist for scope: DEFAULT.*/)
          end)
        expect(packet_name).not_to eq('something')
      end

      it "works_if_not_received" do
        model = TargetModel.new(folder_name: "INST", name: "INST", scope: "DEFAULT")
        model.create()
        names = TargetModel.names(scope:"DEFAULT")
        expect(names.include?("INST"))
        # Clear the item_map cache to avoid interference from previous tests
        TargetModel.class_variable_get(:@@item_map_cache)["DEFAULT__INST__item_to_packet_map"] = nil
        Store.set("DEFAULT__INST__item_to_packet_map", JSON.generate({"PACKET_ID" => ["PACKET1"]}))
        Store.hset("DEFAULT__tlm__INST", "PACKET1", JSON.generate({"PACKET_TIMESECONDS" => nil}))
        packet_name = CvtModel.determine_latest_packet_for_item("INST", "PACKET_ID", scope:"DEFAULT")
        expect(packet_name != nil)
      end
    end

    describe "determine_latest_packets_for_items" do
      before(:each) do
        TargetModel.class_variable_get(:@@item_map_cache).clear
        Store.set("DEFAULT__INST__item_to_packet_map", JSON.generate({ "A" => ["P1", "P2", "P3"], "B" => ["P1", "P2", "P3"], "C" => ["P3"] }))
        Store.hset("DEFAULT__tlm__INST", "P1", JSON.generate({ "PACKET_TIMESECONDS" => 20.0 }))
        Store.hset("DEFAULT__tlm__INST", "P2", JSON.generate({ "PACKET_TIMESECONDS" => 30.0 }))
        Store.hset("DEFAULT__tlm__INST", "P3", JSON.generate({ "PACKET_TIMESECONDS" => nil }))
      end

      it "returns the packet received most recently for each item" do
        latest = CvtModel.determine_latest_packets_for_items("INST", ["A", "B", "C"], scope: "DEFAULT")
        # C's only packet was never received so it's returned anyway
        expect(latest).to eql({ "A" => "P2", "B" => "P2", "C" => "P3" })
      end

      it "reads every candidate packet once in a single call however many items share it" do
        packets = {}
        expect(Store.instance).to receive(:hmget).once.with("DEFAULT__tlm__INST", "P1", "P2", "P3").and_call_original
        expect(Store.instance).not_to receive(:hget).with("DEFAULT__tlm__INST", anything)
        CvtModel.determine_latest_packets_for_items("INST", ["A", "B", "C"], scope: "DEFAULT", packets: packets)
        # The hashes read are returned so values can be looked up without reading them again
        expect(packets.keys).to contain_exactly("P1", "P2", "P3")
        expect(packets["P2"]).to eql({ "PACKET_TIMESECONDS" => 30.0 })
      end

      it "uses packets read within the cache timeout" do
        CvtModel.determine_latest_packets_for_items("INST", ["A"], cache_timeout: 10, scope: "DEFAULT")
        expect(Store.instance).not_to receive(:hmget)
        expect(CvtModel.determine_latest_packets_for_items("INST", ["B"], cache_timeout: 10, scope: "DEFAULT")).to eql({ "B" => "P2" })
      end

      it "reads the CVT from the target's db_shard" do
        # The mocks keep a separate Redis per db_shard
        allow(Store).to receive(:db_shard_for_target).and_return(1)
        shard_store = Store.instance(db_shard: 1)
        shard_store.set("DEFAULT__INST__item_to_packet_map", JSON.generate({ "A" => ["P1", "P2"] }))
        shard_store.hset("DEFAULT__tlm__INST", "P1", JSON.generate({ "PACKET_TIMESECONDS" => 50.0 }))
        shard_store.hset("DEFAULT__tlm__INST", "P2", JSON.generate({ "PACKET_TIMESECONDS" => 40.0 }))
        # db_shard 0 says P2
        expect(CvtModel.determine_latest_packets_for_items("INST", ["A"], scope: "DEFAULT")).to eql({ "A" => "P1" })
      end

      it "complains about items which don't exist" do
        expect { CvtModel.determine_latest_packets_for_items("INST", ["A", "NOPE"], scope: "DEFAULT") }.to raise_error(RuntimeError, "Item 'INST LATEST NOPE' does not exist for scope: DEFAULT")
      end

      it "complains about packets with no current values" do
        Store.hdel("DEFAULT__tlm__INST", "P2")
        expect { CvtModel.determine_latest_packets_for_items("INST", ["A"], scope: "DEFAULT") }.to raise_error(RuntimeError, "Packet 'INST P2' has no current values in CVT")
      end
    end

    describe "overrides" do
      it "returns all overrides the CVT" do
        model = TargetModel.new(folder_name: "INST", name: "INST", scope: "DEFAULT")
        model.create
        model = TargetModel.new(folder_name: "SYSTEM", name: "SYSTEM", scope: "DEFAULT")
        model.create
        model = TargetModel.new(folder_name: "EMPTY", name: "EMPTY", scope: "DEFAULT")
        model.create
        CvtModel.override("INST", "HEALTH_STATUS", "TEMP1", 0, type: :RAW, scope: "DEFAULT")
        # Override an individual type
        CvtModel.override("INST", "HEALTH_STATUS", "TEMP2", 1, type: :FORMATTED, scope: "DEFAULT")
        # Since we're overriding all the previous one will also be overridden
        CvtModel.override("INST", "HEALTH_STATUS", "TEMP2", 2, type: :ALL, scope: "DEFAULT")
        CvtModel.override("INST", "ADCS", "POSX", 3, type: :ALL, scope: "DEFAULT")
        CvtModel.override("SYSTEM", "META", "OPERATOR_NAME", "JASON", type: :CONVERTED, scope: "DEFAULT")
        overrides = CvtModel.overrides()
        expect(overrides.length).to eql 8
        expect(overrides[0]).to eql({"target_name"=>"INST", "packet_name"=>"HEALTH_STATUS", "item_name"=>"TEMP1", "value_type"=>"RAW", "value"=>0})
        # FORMATTED is first because we initially did an override to 1
        expect(overrides[1]).to eql({"target_name"=>"INST", "packet_name"=>"HEALTH_STATUS", "item_name"=>"TEMP2", "value_type"=>"FORMATTED", "value"=>"2"})
        expect(overrides[2]).to eql({"target_name"=>"INST", "packet_name"=>"HEALTH_STATUS", "item_name"=>"TEMP2", "value_type"=>"RAW", "value"=>2})
        expect(overrides[3]).to eql({"target_name"=>"INST", "packet_name"=>"HEALTH_STATUS", "item_name"=>"TEMP2", "value_type"=>"CONVERTED", "value"=>2})
        expect(overrides[4]).to eql({"target_name"=>"INST", "packet_name"=>"ADCS", "item_name"=>"POSX", "value_type"=>"RAW", "value"=>3})
        expect(overrides[5]).to eql({"target_name"=>"INST", "packet_name"=>"ADCS", "item_name"=>"POSX", "value_type"=>"CONVERTED", "value"=>3})
        expect(overrides[6]).to eql({"target_name"=>"INST", "packet_name"=>"ADCS", "item_name"=>"POSX", "value_type"=>"FORMATTED", "value"=>"3"})
        expect(overrides[7]).to eql({"target_name"=>"SYSTEM", "packet_name"=>"META", "item_name"=>"OPERATOR_NAME", "value_type"=>"CONVERTED", "value"=>"JASON"})
        CvtModel.normalize("INST", "HEALTH_STATUS", "TEMP1", type: :ALL, scope: "DEFAULT")
        CvtModel.normalize("INST", "HEALTH_STATUS", "TEMP2", type: :ALL, scope: "DEFAULT")
        CvtModel.normalize("INST", "ADCS", "POSX", type: :ALL, scope: "DEFAULT")
        CvtModel.normalize("SYSTEM", "META", "OPERATOR_NAME", type: :ALL, scope: "DEFAULT")
      end
    end

    describe "multiple db_shards" do
      # INST lives on db_shard 1 while SYSTEM stays on db_shard 0. Stale copies
      # planted on the wrong db_shard prove the reads come from the right one.
      before(:each) do
        setup_target_db_shards({ 'INST' => 1, 'SYSTEM' => 0 })
        @db_shard0 = Store.instance(db_shard: 0)
        @db_shard1 = Store.instance(db_shard: 1)
      end

      it "sets and gets the CVT on the target's db_shard" do
        @db_shard0.hset("DEFAULT__tlm__INST", "HEALTH_STATUS", JSON.generate({ "TEMP1" => 99 }))
        update_temp1()
        expect(JSON.parse(@db_shard1.hget("DEFAULT__tlm__INST", "HEALTH_STATUS"))["TEMP1"]).to eql 1
        expect(JSON.parse(@db_shard0.hget("DEFAULT__tlm__INST", "HEALTH_STATUS"))["TEMP1"]).to eql 99
        check_temp1()
        expect(CvtModel.get(target_name: "INST", packet_name: "HEALTH_STATUS", scope: "DEFAULT")["TEMP1"]).to eql 1
      end

      it "sets queued and pre-serialized values on the target's db_shard" do
        CvtModel.set({ "TEMP1" => 1 }, target_name: "INST", packet_name: "HEALTH_STATUS", queued: true, scope: "DEFAULT")
        expect(JSON.parse(@db_shard1.hget("DEFAULT__tlm__INST", "HEALTH_STATUS"))["TEMP1"]).to eql 1
        CvtModel.set_json(JSON.generate({ "TEMP1" => 2 }), { "TEMP1" => 2 }, target_name: "INST", packet_name: "HEALTH_STATUS", scope: "DEFAULT")
        expect(JSON.parse(@db_shard1.hget("DEFAULT__tlm__INST", "HEALTH_STATUS"))["TEMP1"]).to eql 2
        CvtModel.set_json(JSON.generate({ "TEMP1" => 3 }), { "TEMP1" => 3 }, target_name: "INST", packet_name: "HEALTH_STATUS", queued: true, scope: "DEFAULT")
        expect(JSON.parse(@db_shard1.hget("DEFAULT__tlm__INST", "HEALTH_STATUS"))["TEMP1"]).to eql 3
        expect(@db_shard0.exists?("DEFAULT__tlm__INST")).to be false
      end

      it "deletes from the target's db_shard" do
        update_temp1()
        expect(@db_shard1.hexists("DEFAULT__tlm__INST", "HEALTH_STATUS")).to be true
        CvtModel.del(target_name: "INST", packet_name: "HEALTH_STATUS", scope: "DEFAULT")
        expect(@db_shard1.hexists("DEFAULT__tlm__INST", "HEALTH_STATUS")).to be false
      end

      it "gets values across db_shards" do
        update_temp1()
        CvtModel.set({ "OPERATOR_NAME" => "JASON", "RECEIVED_TIMESECONDS" => Time.now.to_f }, target_name: "SYSTEM", packet_name: "META", scope: "DEFAULT")
        @db_shard0.hset("DEFAULT__tlm__INST", "HEALTH_STATUS", JSON.generate({ "TEMP1" => 99, "RECEIVED_TIMESECONDS" => Time.now.to_f }))
        @db_shard1.hset("DEFAULT__tlm__SYSTEM", "META", JSON.generate({ "OPERATOR_NAME" => "STALE", "RECEIVED_TIMESECONDS" => Time.now.to_f }))
        values = CvtModel.get_tlm_values([["INST", "HEALTH_STATUS", "TEMP1", "RAW"], ["SYSTEM", "META", "OPERATOR_NAME", "RAW"]], scope: "DEFAULT")
        expect(values).to eql [[1, :GREEN], ["JASON", nil]]
      end

      it "overrides and normalizes on the target's db_shard" do
        update_temp1()
        @db_shard0.hset("DEFAULT__override__INST", "HEALTH_STATUS", JSON.generate({ "TEMP1" => 99 }))
        CvtModel.override("INST", "HEALTH_STATUS", "TEMP1", 5, type: :RAW, scope: "DEFAULT")
        CvtModel.override("SYSTEM", "META", "OPERATOR_NAME", "JASON", type: :RAW, scope: "DEFAULT")
        expect(JSON.parse(@db_shard1.hget("DEFAULT__override__INST", "HEALTH_STATUS"))).to eql({ "TEMP1" => 5 })
        expect(JSON.parse(@db_shard0.hget("DEFAULT__override__SYSTEM", "META"))).to eql({ "OPERATOR_NAME" => "JASON" })
        expect(CvtModel.get_item("INST", "HEALTH_STATUS", "TEMP1", type: :RAW, scope: "DEFAULT")).to eql 5
        expect(CvtModel.get_tlm_values([["INST", "HEALTH_STATUS", "TEMP1", "RAW"]], scope: "DEFAULT")).to eql [[5]]
        overrides = CvtModel.overrides(scope: "DEFAULT")
        expect(overrides.map { |o| [o['target_name'], o['item_name'], o['value']] }).to contain_exactly(["INST", "TEMP1", 5], ["SYSTEM", "OPERATOR_NAME", "JASON"])

        CvtModel.normalize("INST", "HEALTH_STATUS", "TEMP1", type: :RAW, scope: "DEFAULT")
        expect(@db_shard1.hexists("DEFAULT__override__INST", "HEALTH_STATUS")).to be false
        expect(CvtModel.get_item("INST", "HEALTH_STATUS", "TEMP1", type: :RAW, scope: "DEFAULT")).to eql 1
      end
    end
  end
end
