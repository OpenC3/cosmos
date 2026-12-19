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
require 'openc3/api/tlm_api'
require 'openc3/microservices/interface_microservice'
require 'openc3/microservices/decom_microservice'
require 'openc3/script/extract'
require 'openc3/utilities/authorization'
require 'openc3/models/target_model'
require 'openc3/topics/telemetry_decom_topic'

module OpenC3
  describe Api do
    class ApiTest
      include Extract
      include Api
      include Authorization
    end

    before(:each) do
      mock_redis()
      setup_system()
      local_s3()

      %w(INST SYSTEM).each do |target|
        model = TargetModel.new(folder_name: target, name: target, scope: "DEFAULT")
        model.create
        model.update_store(System.new([target], File.join(SPEC_DIR, 'install', 'config', 'targets')))
      end

      packet = System.telemetry.packet('INST', 'HEALTH_STATUS')
      packet.received_time = Time.now.sys
      packet.stored = false
      packet.check_limits
      TelemetryDecomTopic.write_packet(packet, scope: "DEFAULT")
      sleep(0.01) # Allow the write to happen
      @api = ApiTest.new
    end

    after(:each) do
      local_s3_unset()
      Thread.list.each do |t|
        t.join if t != Thread.current
      end
    end

    # Pretend PARAMS also has the given TEMP1 item
    def stub_params_temp1(item)
      params = TargetModel.packet('INST', 'PARAMS', scope: 'DEFAULT')
      allow(TargetModel).to receive(:packet).and_call_original
      allow(TargetModel).to receive(:packet).with('INST', 'PARAMS', scope: 'DEFAULT').and_return(params.merge('items' => params['items'] + [item]))
    end

    def test_tlm_unknown(method)
      expect { @api.send(method, "BLAH HEALTH_STATUS COLLECTS") }.to raise_error(/does not exist/)
      expect { @api.send(method, "INST UNKNOWN COLLECTS") }.to raise_error(/does not exist/)
      expect { @api.send(method, "INST HEALTH_STATUS BLAH") }.to raise_error(/does not exist/)
      expect { @api.send(method, "BLAH", "HEALTH_STATUS", "COLLECTS") }.to raise_error(/does not exist/)
      expect { @api.send(method, "INST", "UNKNOWN", "COLLECTS") }.to raise_error(/does not exist/)
      expect { @api.send(method, "INST", "HEALTH_STATUS", "BLAH") }.to raise_error(/does not exist/)
    end

    describe "tlm" do
      it "complains about unknown targets, commands, and parameters" do
        test_tlm_unknown(:tlm)
      end

      it "processes a string" do
        expect(@api.tlm("INST HEALTH_STATUS TEMP1")).to eql(-100.0)
      end

      it "returns the value using LATEST" do
        time = Time.now.sys
        packet = System.telemetry.packet('INST', 'IMAGE')
        packet.received_time = time
        packet.write('CCSDSVER', 1)
        json_hash = CvtModel.build_json_from_packet(packet)
        CvtModel.set(json_hash, target_name: packet.target_name, packet_name: packet.packet_name, scope: 'DEFAULT')
        packet = System.telemetry.packet('INST', 'ADCS')
        packet.received_time = time + 1
        packet.write('CCSDSVER', 2)
        json_hash = CvtModel.build_json_from_packet(packet)
        CvtModel.set(json_hash, target_name: packet.target_name, packet_name: packet.packet_name, scope: 'DEFAULT')
        sleep(0.1) # Allow the writes to happen
        expect(@api.tlm("INST LATEST CCSDSVER")).to eql 2
        # Ensure case doesn't matter ... it still works
        expect(@api.tlm("inst Latest CcsdsVER")).to eql 2
      end

      it "processes parameters" do
        expect(@api.tlm("INST", "HEALTH_STATUS", "TEMP1")).to eql(-100.0)
      end

      it "complains if too many parameters" do
        expect { @api.tlm("INST", "HEALTH_STATUS", "TEMP1", "TEMP2") }.to raise_error(/Invalid number of arguments/)
      end
    end

    describe "tlm_raw" do
      it "complains about unknown targets, commands, and parameters" do
        test_tlm_unknown(:tlm_raw)
      end

      it "processes a string" do
        expect(@api.tlm_raw("INST HEALTH_STATUS TEMP1")).to eql 0
      end

      it "returns the value using LATEST" do
        expect(@api.tlm_raw("INST LATEST TEMP1")).to eql 0
      end

      it "processes parameters" do
        expect(@api.tlm_raw("INST", "HEALTH_STATUS", "TEMP1")).to eql 0
      end
    end

    describe "tlm_formatted" do
      it "complains about unknown targets, commands, and parameters" do
        test_tlm_unknown(:tlm_formatted)
      end

      it "processes a string" do
        expect(@api.tlm_formatted("INST HEALTH_STATUS TEMP1")).to eql "-100.000 C"
      end

      it "returns the value using LATEST" do
        expect(@api.tlm_formatted("INST LATEST TEMP1")).to eql "-100.000 C"
      end

      it "processes parameters" do
        expect(@api.tlm_formatted("INST", "HEALTH_STATUS", "TEMP1")).to eql "-100.000 C"
      end
    end

    # DEPRECATED
    describe "tlm_with_units" do
      it "complains about unknown targets, commands, and parameters" do
        test_tlm_unknown(:tlm_with_units)
      end

      it "processes a string" do
        expect(@api.tlm_with_units("INST HEALTH_STATUS TEMP1")).to eql "-100.000 C"
      end

      it "returns the value using LATEST" do
        expect(@api.tlm_with_units("INST LATEST TEMP1")).to eql "-100.000 C"
      end

      it "processes parameters" do
        expect(@api.tlm_with_units("INST", "HEALTH_STATUS", "TEMP1")).to eql "-100.000 C"
      end
    end

    describe "set_tlm" do
      it "complains about unknown targets, packets, and parameters" do
        expect { @api.set_tlm("BLAH HEALTH_STATUS COLLECTS = 1") }.to raise_error(/does not exist/)
        expect { @api.set_tlm("INST UNKNOWN COLLECTS = 1") }.to raise_error(/does not exist/)
        expect { @api.set_tlm("INST HEALTH_STATUS BLAH = 1") }.to raise_error(/does not exist/)
        expect { @api.set_tlm("BLAH", "HEALTH_STATUS", "COLLECTS", 1) }.to raise_error(/does not exist/)
        expect { @api.set_tlm("INST", "UNKNOWN", "COLLECTS", 1) }.to raise_error(/does not exist/)
        expect { @api.set_tlm("INST", "HEALTH_STATUS", "BLAH", 1) }.to raise_error(/does not exist/)
      end

      it "complains with too many parameters" do
        expect { @api.set_tlm("INST", "HEALTH_STATUS", "TEMP1", "TEMP2", 0.0) }.to raise_error(/Invalid number of arguments/)
      end

      it "complains with unknown types" do
        expect { @api.set_tlm("INST", "HEALTH_STATUS", "TEMP1", 0.0, type: :BLAH) }.to raise_error(/Unknown type 'BLAH'/)
      end

      it "processes a string" do
        @api.set_tlm("inst Health_Status temp1 = 0.0") # case doesn't matter
        expect(@api.tlm("INST HEALTH_STATUS TEMP1")).to eql(0.0)
        @api.set_tlm("INST HEALTH_STATUS TEMP1 = 100.0")
        expect(@api.tlm("INST HEALTH_STATUS TEMP1")).to eql(100.0)
      end

      it "processes parameters" do
        @api.set_tlm("inst", "Health_Status", "Temp1", 0.0) # case doesn't matter
        expect(@api.tlm("INST HEALTH_STATUS TEMP1")).to eql(0.0)
        @api.set_tlm("INST", "HEALTH_STATUS", "TEMP1", -50.0)
        expect(@api.tlm("INST HEALTH_STATUS TEMP1")).to eql(-50.0)
      end

      it "sets raw telemetry" do
        @api.set_tlm("INST HEALTH_STATUS TEMP1 = 10.0", type: :RAW)
        expect(@api.tlm("INST HEALTH_STATUS TEMP1", type: :RAW)).to eql 10.0
        @api.set_tlm("INST", "HEALTH_STATUS", "TEMP1", 0.0, type: 'RAW')
        expect(@api.tlm("INST HEALTH_STATUS TEMP1", type: :RAW)).to eql 0.0
        @api.set_tlm("INST HEALTH_STATUS ARY = [1,2,3]", type: :RAW)
        expect(@api.tlm("INST HEALTH_STATUS ARY", type: :RAW)).to eql [1,2,3]
      end

      it "sets converted telemetry" do
        @api.set_tlm("INST HEALTH_STATUS TEMP1 = 10.0", type: :CONVERTED)
        expect(@api.tlm("INST HEALTH_STATUS TEMP1")).to eql 10.0
        @api.set_tlm("INST", "HEALTH_STATUS", "TEMP1", 0.0, type: 'CONVERTED')
        expect(@api.tlm("INST HEALTH_STATUS TEMP1")).to eql 0.0
        @api.set_tlm("INST HEALTH_STATUS ARY = [1,2,3]", type: :CONVERTED)
        expect(@api.tlm("INST HEALTH_STATUS ARY")).to eql [1,2,3]
      end

      it "sets formatted telemetry" do
        @api.set_tlm("INST HEALTH_STATUS TEMP1 = '10.000'", type: :FORMATTED)
        expect(@api.tlm("INST HEALTH_STATUS TEMP1", type: :FORMATTED)).to eql "10.000"
        @api.set_tlm("INST", "HEALTH_STATUS", "TEMP1", 0.0, type: 'FORMATTED') # Float
        expect(@api.tlm("INST HEALTH_STATUS TEMP1", type: :FORMATTED)).to eql "0.0" # String
        @api.set_tlm("INST HEALTH_STATUS ARY = '[1,2,3]'", type: :FORMATTED)
        expect(@api.tlm("INST HEALTH_STATUS ARY", type: :FORMATTED)).to eql '[1,2,3]'
      end

      it "sets with_units telemetry" do
        @api.set_tlm("INST HEALTH_STATUS TEMP1 = '10.0 C'", type: :WITH_UNITS)
        expect(@api.tlm("INST HEALTH_STATUS TEMP1", type: :WITH_UNITS)).to eql "10.0 C"
        @api.set_tlm("INST", "HEALTH_STATUS", "TEMP1", 0.0, type: 'WITH_UNITS') # Float
        expect(@api.tlm("INST HEALTH_STATUS TEMP1", type: :WITH_UNITS)).to eql "0.0" # String
        @api.set_tlm("INST HEALTH_STATUS ARY = '[1,2,3]'", type: :WITH_UNITS)
        expect(@api.tlm("INST HEALTH_STATUS ARY", type: :WITH_UNITS)).to eql '[1,2,3]'
      end
    end

    describe "inject_tlm" do
      before(:each) do
        # Mock out some stuff in Microservice initialize()
        dbl = double("AwsS3Client").as_null_object
        allow(Aws::S3::Client).to receive(:new).and_return(dbl)
        allow(Zip::File).to receive(:open).and_return(true)
        model = MicroserviceModel.new(name: "DEFAULT__DECOM__INST_INT", scope: "DEFAULT", topics: ["DEFAULT__TELEMETRY__{INST}__HEALTH_STATUS", "DEFAULT__TELEMETRY__{SYSTEM}__META"], target_names: ['INST'])
        model.create
        @dm = DecomMicroservice.new("DEFAULT__DECOM__INST_INT")
        @dm_thread = Thread.new { @dm.run }
        packet = System.telemetry.packet('INST', 'HEALTH_STATUS')
        TelemetryTopic.write_packet(packet, scope: 'DEFAULT')
        sleep(0.1)
      end

      after(:each) do
        @dm.shutdown
        @dm_thread.join()
      end

      it "complains about non-existent targets" do
        expect { @api.inject_tlm("BLAH", "HEALTH_STATUS") }.to raise_error("Packet definition 'BLAH HEALTH_STATUS' does not exist")
      end

      it "complains about non-existent packets" do
        expect { @api.inject_tlm("INST", "BLAH") }.to raise_error("Packet definition 'INST BLAH' does not exist")
      end

      it "complains about non-existent items" do
        expect { @api.inject_tlm("INST", "HEALTH_STATUS", { 'BLAH' => 0 }) }.to raise_error("Item(s) 'INST HEALTH_STATUS BLAH' does not exist")
      end

      it "injects a packet into target without an interface" do
        # Case doesn't matter
        @api.inject_tlm("inst", "Health_Status", { temp1: 10, "Temp2" => 20 }, type: :CONVERTED)
        sleep 0.1
        expect(@api.tlm("INST HEALTH_STATUS TEMP1")).to be_within(0.1).of(10.0)
        expect(@api.tlm("INST HEALTH_STATUS TEMP2")).to be_within(0.1).of(20.0)

        @api.inject_tlm("INST", "HEALTH_STATUS", { TEMP1: 0, TEMP2: 0 }, type: :RAW)
        sleep 0.1
        expect(@api.tlm("INST HEALTH_STATUS TEMP1")).to eql(-100.0)
        expect(@api.tlm("INST HEALTH_STATUS TEMP2")).to eql(-100.0)
      end

      it "bumps the RECEIVED_COUNT" do
        @api.inject_tlm("INST", "HEALTH_STATUS")
        sleep 0.1
        expect(@api.tlm("INST HEALTH_STATUS RECEIVED_COUNT")).to eql 1
        @api.inject_tlm("INST", "HEALTH_STATUS")
        sleep 0.1
        expect(@api.tlm("INST HEALTH_STATUS RECEIVED_COUNT")).to eql 2
        @api.inject_tlm("INST", "HEALTH_STATUS")
        sleep 0.1
        expect(@api.tlm("INST HEALTH_STATUS RECEIVED_COUNT")).to eql 3
      end

      it "raises an error when writing to a DERIVED item without a write conversion" do
        expect { @api.inject_tlm("INST", "HEALTH_STATUS", { "RECEIVED_TIMESECONDS" => 123.0 }) }.to raise_error(/Cannot write DERIVED item/)
      end

      it "does not update the CVT when stored is true" do
        @api.inject_tlm("INST", "HEALTH_STATUS", { TEMP1: 50 }, type: :CONVERTED)
        sleep 0.1
        expect(@api.tlm("INST HEALTH_STATUS TEMP1")).to be_within(0.1).of(50.0)

        @api.inject_tlm("INST", "HEALTH_STATUS", { TEMP1: 99 }, type: :CONVERTED, stored: true)
        sleep 0.1
        # CVT should still have the old value since stored packets don't update CVT
        expect(@api.tlm("INST HEALTH_STATUS TEMP1")).to be_within(0.1).of(50.0)

        @api.inject_tlm("INST", "HEALTH_STATUS", { TEMP1: 99 }, type: :CONVERTED, stored: false)
        sleep 0.1
        expect(@api.tlm("INST HEALTH_STATUS TEMP1")).to be_within(0.1).of(99.0)
      end
    end

    describe "override_tlm" do
      it "complains about unknown targets, packets, and parameters" do
        expect { @api.override_tlm("BLAH HEALTH_STATUS COLLECTS = 1") }.to raise_error(/does not exist/)
        expect { @api.override_tlm("INST UNKNOWN COLLECTS = 1") }.to raise_error(/does not exist/)
        expect { @api.override_tlm("INST HEALTH_STATUS BLAH = 1") }.to raise_error(/does not exist/)
        expect { @api.override_tlm("BLAH", "HEALTH_STATUS", "COLLECTS", 1) }.to raise_error(/does not exist/)
        expect { @api.override_tlm("INST", "UNKNOWN", "COLLECTS", 1) }.to raise_error(/does not exist/)
        expect { @api.override_tlm("INST", "HEALTH_STATUS", "BLAH", 1) }.to raise_error(/does not exist/)
      end

      it "complains with too many parameters" do
        expect { @api.override_tlm("INST", "HEALTH_STATUS", "TEMP1", "TEMP2", 0.0) }.to raise_error(/Invalid number of arguments/)
      end

      it "overrides all values" do
        expect(@api.tlm("INST", "HEALTH_STATUS", "TEMP1", type: :RAW)).to eql(0)
        expect(@api.tlm("INST", "HEALTH_STATUS", "TEMP1", type: :CONVERTED)).to eql(-100.0)
        expect(@api.tlm("INST", "HEALTH_STATUS", "TEMP1", type: :FORMATTED)).to eql('-100.000 C')
        expect(@api.tlm("INST", "HEALTH_STATUS", "TEMP1", type: :WITH_UNITS)).to eql('-100.000 C')
        # Case doesn't matter
        @api.override_tlm("inst Health_Status Temp1 = 10")
        expect(@api.tlm("INST", "HEALTH_STATUS", "TEMP1", type: :RAW)).to eql(10)
        expect(@api.tlm("INST", "HEALTH_STATUS", "TEMP1", type: :CONVERTED)).to eql(10)
        expect(@api.tlm("INST", "HEALTH_STATUS", "TEMP1", type: :FORMATTED)).to eql('10')
        expect(@api.tlm("INST", "HEALTH_STATUS", "TEMP1", type: :WITH_UNITS)).to eql('10')
        @api.override_tlm("INST", "HEALTH_STATUS", "TEMP1", 5.0) # other syntax
        expect(@api.tlm("INST", "HEALTH_STATUS", "TEMP1", type: :RAW)).to eql(5.0)
        expect(@api.tlm("INST", "HEALTH_STATUS", "TEMP1", type: :CONVERTED)).to eql(5.0)
        expect(@api.tlm("INST", "HEALTH_STATUS", "TEMP1", type: :FORMATTED)).to eql('5.0')
        expect(@api.tlm("INST", "HEALTH_STATUS", "TEMP1", type: :WITH_UNITS)).to eql('5.0')
        # NOTE: As a user you can override with weird values and this is allowed
        @api.override_tlm("INST", "HEALTH_STATUS", "TEMP1", 'what?')
        expect(@api.tlm("INST", "HEALTH_STATUS", "TEMP1", type: :RAW)).to eql('what?')
        expect(@api.tlm("INST", "HEALTH_STATUS", "TEMP1", type: :CONVERTED)).to eql('what?')
        expect(@api.tlm("INST", "HEALTH_STATUS", "TEMP1", type: :FORMATTED)).to eql('what?')
        expect(@api.tlm("INST", "HEALTH_STATUS", "TEMP1", type: :WITH_UNITS)).to eql('what?')
        @api.normalize_tlm("INST HEALTH_STATUS TEMP1")
      end

      it "overrides all array values" do
        expect(@api.tlm("INST", "HEALTH_STATUS", "ARY", type: :RAW)).to eql([0,0,0,0,0,0,0,0,0,0])
        expect(@api.tlm("INST", "HEALTH_STATUS", "ARY", type: :CONVERTED)).to eql([0,0,0,0,0,0,0,0,0,0])
        expect(@api.tlm("INST", "HEALTH_STATUS", "ARY", type: :FORMATTED)).to eql('["0 V", "0 V", "0 V", "0 V", "0 V", "0 V", "0 V", "0 V", "0 V", "0 V"]')
        expect(@api.tlm("INST", "HEALTH_STATUS", "ARY", type: :WITH_UNITS)).to eql('["0 V", "0 V", "0 V", "0 V", "0 V", "0 V", "0 V", "0 V", "0 V", "0 V"]')
        @api.override_tlm("INST HEALTH_STATUS ARY = [1,2,3]")
        expect(@api.tlm("INST", "HEALTH_STATUS", "ARY", type: :RAW)).to eql([1,2,3])
        expect(@api.tlm("INST", "HEALTH_STATUS", "ARY")).to eql([1,2,3])
        expect(@api.tlm("INST", "HEALTH_STATUS", "ARY", type: :FORMATTED)).to eql('[1, 2, 3]')
        expect(@api.tlm("INST", "HEALTH_STATUS", "ARY", type: :WITH_UNITS)).to eql('[1, 2, 3]') # NOTE: 'V' not applied
        @api.normalize_tlm("INST HEALTH_STATUS ARY")
      end

      it "overrides raw values" do
        expect(@api.tlm("INST", "HEALTH_STATUS", "TEMP1", type: :RAW)).to eql(0)
        @api.override_tlm("INST", "HEALTH_STATUS", "TEMP1", 5.0, type: :RAW)
        expect(@api.tlm("INST", "HEALTH_STATUS", "TEMP1", type: :RAW)).to eql(5.0)
        @api.set_tlm("INST", "HEALTH_STATUS", "TEMP1", 10.0, type: :RAW)
        expect(@api.tlm("INST", "HEALTH_STATUS", "TEMP1", type: :RAW)).to eql(5.0)
      end

      it "overrides converted values" do
        expect(@api.tlm("INST HEALTH_STATUS TEMP1")).to eql(-100.0)
        @api.override_tlm("INST HEALTH_STATUS TEMP1 = 60.0", type: :CONVERTED)
        expect(@api.tlm("INST HEALTH_STATUS TEMP1")).to eql(60.0)
        @api.override_tlm("INST HEALTH_STATUS TEMP1 = 50.0", type: :CONVERTED)
        expect(@api.tlm("INST HEALTH_STATUS TEMP1")).to eql(50.0)
        @api.set_tlm("INST HEALTH_STATUS TEMP1 = 10.0")
        expect(@api.tlm("INST HEALTH_STATUS TEMP1")).to eql(50.0)
      end

      it "overrides formatted values" do
        expect(@api.tlm("INST", "HEALTH_STATUS", "TEMP1", type: :FORMATTED)).to eql('-100.000 C')
        @api.override_tlm("INST", "HEALTH_STATUS", "TEMP1", '5.000 C', type: :FORMATTED)
        expect(@api.tlm("INST", "HEALTH_STATUS", "TEMP1", type: :FORMATTED)).to eql('5.000 C')
        @api.set_tlm("INST", "HEALTH_STATUS", "TEMP1", '10.000 C', type: :FORMATTED)
        expect(@api.tlm("INST", "HEALTH_STATUS", "TEMP1", type: :FORMATTED)).to eql('5.000 C')
      end

      it "overrides with_units values" do
        expect(@api.tlm("INST", "HEALTH_STATUS", "TEMP1", type: :WITH_UNITS)).to eql('-100.000 C')
        @api.override_tlm("INST", "HEALTH_STATUS", "TEMP1", '5.00 C', type: :WITH_UNITS)
        expect(@api.tlm("INST", "HEALTH_STATUS", "TEMP1", type: :WITH_UNITS)).to eql('5.00 C')
        @api.set_tlm("INST", "HEALTH_STATUS", "TEMP1", 10.0, type: :WITH_UNITS)
        expect(@api.tlm("INST", "HEALTH_STATUS", "TEMP1", type: :WITH_UNITS)).to eql('5.00 C')
      end
    end

    describe "override_tlm and normalize_tlm with LATEST" do
      it "overrides and normalizes the item in every packet which contains it" do
        packet_names = TargetModel.get_item_to_packet_map('INST', scope: 'DEFAULT')['CCSDSSEQCNT']
        expect(packet_names.length).to be > 1
        @api.override_tlm("INST LATEST CCSDSSEQCNT = 5", type: :RAW)
        expect(@api.get_overrides().map { |o| o['packet_name'] }).to match_array(packet_names)
        packet_names.each do |packet_name|
          expect(@api.tlm("INST", packet_name, "CCSDSSEQCNT", type: :RAW)).to eql(5)
        end
        @api.normalize_tlm("INST LATEST CCSDSSEQCNT")
        expect(@api.get_overrides()).to eql([])
      end
    end

    describe "get_overrides" do
      it "returns empty array with no overrides" do
        expect(@api.get_overrides()).to eql([])
      end

      it "returns all overrides" do
        @api.override_tlm("INST HEALTH_STATUS temp1 = 10")
        @api.override_tlm("INST HEALTH_STATUS ARY = [1,2,3]", type: :RAW)
        overrides = @api.get_overrides()
        expect(overrides.length).to eq(4) # 3 for TEMP1 and 1 for ARY
        expect(overrides[0]).to eql({"target_name"=>"INST", "packet_name"=>"HEALTH_STATUS", "item_name"=>"TEMP1", "value_type"=>"RAW", "value"=>10})
        expect(overrides[1]).to eql({"target_name"=>"INST", "packet_name"=>"HEALTH_STATUS", "item_name"=>"TEMP1", "value_type"=>"CONVERTED", "value"=>10})
        expect(overrides[2]).to eql({"target_name"=>"INST", "packet_name"=>"HEALTH_STATUS", "item_name"=>"TEMP1", "value_type"=>"FORMATTED", "value"=>"10"})
        expect(overrides[3]).to eql({"target_name"=>"INST", "packet_name"=>"HEALTH_STATUS", "item_name"=>"ARY", "value_type"=>"RAW", "value"=>[1,2,3]})
      end
    end

    describe "normalize_tlm" do
      it "complains about unknown targets, commands, and parameters" do
        expect { @api.normalize_tlm("BLAH HEALTH_STATUS COLLECTS") }.to raise_error(/does not exist/)
        expect { @api.normalize_tlm("INST UNKNOWN COLLECTS") }.to raise_error(/does not exist/)
        expect { @api.normalize_tlm("INST HEALTH_STATUS BLAH") }.to raise_error(/does not exist/)
        expect { @api.normalize_tlm("BLAH", "HEALTH_STATUS", "COLLECTS") }.to raise_error(/does not exist/)
        expect { @api.normalize_tlm("INST", "UNKNOWN", "COLLECTS") }.to raise_error(/does not exist/)
        expect { @api.normalize_tlm("INST", "HEALTH_STATUS", "BLAH") }.to raise_error(/does not exist/)
      end

      it "complains with too many parameters" do
        expect { @api.normalize_tlm("INST", "HEALTH_STATUS", "TEMP1", 0.0) }.to raise_error(/Invalid number of arguments/)
      end

      it "clears all overrides" do
        @api.override_tlm("INST", "HEALTH_STATUS", "TEMP1", 5.0, type: 'RAW')
        @api.override_tlm("INST", "HEALTH_STATUS", "TEMP1", 50.0, type: 'CONVERTED')
        @api.override_tlm("INST", "HEALTH_STATUS", "TEMP1", '50.00', type: 'FORMATTED')
        @api.override_tlm("INST", "HEALTH_STATUS", "TEMP1", '50.00 F', type: 'WITH_UNITS')
        expect(@api.tlm("INST", "HEALTH_STATUS", "TEMP1", type: 'RAW')).to eql(5.0)
        expect(@api.tlm("INST", "HEALTH_STATUS", "TEMP1", type: 'CONVERTED')).to eql(50.0)
        expect(@api.tlm("INST", "HEALTH_STATUS", "TEMP1", type: 'FORMATTED')).to eql('50.00 F')
        expect(@api.tlm("INST", "HEALTH_STATUS", "TEMP1", type: 'WITH_UNITS')).to eql('50.00 F')
        @api.normalize_tlm("INST", "HEALTH_STATUS", "temp1")
        expect(@api.tlm("INST", "HEALTH_STATUS", "TEMP1", type: 'RAW')).to eql(0)
        expect(@api.tlm("INST", "HEALTH_STATUS", "TEMP1", type: 'CONVERTED')).to eql(-100.0)
        expect(@api.tlm("INST", "HEALTH_STATUS", "TEMP1", type: 'FORMATTED')).to eql('-100.000 C')
        expect(@api.tlm("INST", "HEALTH_STATUS", "TEMP1", type: 'WITH_UNITS')).to eql('-100.000 C')
      end
    end

    describe "get_tlm_buffer" do
      it "returns a telemetry packet buffer" do
        buffer = "\x01\x02\x03\x04"
        packet = System.telemetry.packet('INST', 'HEALTH_STATUS')
        packet.buffer = buffer
        TelemetryTopic.write_packet(packet, scope: 'DEFAULT')
        output = @api.get_tlm_buffer("INST", "Health_Status")
        expect(output["buffer"][0..3]).to eq buffer
        output = @api.get_tlm_buffer("INST Health_Status")
        expect(output["buffer"][0..3]).to eq buffer
      end
    end

    describe "get_all_tlm" do
      it "raises if the target does not exist" do
        expect { @api.get_all_tlm("BLAH", scope: "DEFAULT") }.to raise_error("Target 'BLAH' does not exist for scope: DEFAULT (TargetModel)")
      end

      it "returns an array of all packet hashes" do
        pkts = @api.get_all_tlm("inst", scope: "DEFAULT")
        expect(pkts).to be_a Array
        names = []
        pkts.each do |pkt|
          expect(pkt).to be_a Hash
          expect(pkt['target_name']).to eql "INST"
          names << pkt['packet_name']
        end
        expect(names).to include("ADCS", "HEALTH_STATUS", "PARAMS", "IMAGE", "MECH")
      end
    end

    describe "get_all_tlm_names" do
      it "returns an empty array if the target does not exist" do
        expect(@api.get_all_tlm_names("BLAH")).to eql []
      end

      it "returns an array of all packet names" do
        names = @api.get_all_tlm_names("inst", scope: "DEFAULT")
        expect(names).to be_a Array
        expect(names).to include("ADCS","HEALTH_STATUS", "PARAMS", "IMAGE", "MECH")
        names = @api.get_all_tlm_names("inst", hidden: true, scope: "DEFAULT")
        expect(names).to be_a Array
        expect(names).to include("ADCS", "HEALTH_STATUS", "PARAMS", "IMAGE", "MECH", "HIDDEN")
      end
    end

    describe "get_all_tlm_item_names" do
      it "returns an empty array if the target does not exist" do
        expect(@api.get_all_tlm_item_names("BLAH")).to eql []
      end

      it "returns an array of all item names from all packets" do
        items = @api.get_all_tlm_item_names("INST", scope: "DEFAULT")
        expect(items).to be_a Array
        expect(items.length).to eql 67
        expect(items).to include("ARY", "ATTPROGRESS", "BLOCKTEST", "CCSDSAPID")
      end
    end

    describe "get_tlm" do
      it "raises if the target or packet do not exist" do
        expect { @api.get_tlm("BLAH", "HEALTH_STATUS", scope: "DEFAULT") }.to raise_error("Packet definition 'BLAH HEALTH_STATUS' does not exist")
        expect { @api.get_tlm("INST BLAH", scope: "DEFAULT") }.to raise_error("Packet definition 'INST BLAH' does not exist")
      end

      it "returns a packet hash" do
        pkt = @api.get_tlm("inst", "Health_Status", scope: "DEFAULT")
        expect(pkt).to be_a Hash
        expect(pkt['target_name']).to eql "INST"
        expect(pkt['packet_name']).to eql "HEALTH_STATUS"
        pkt = @api.get_tlm("inst  Health_Status", scope: "DEFAULT")
        expect(pkt).to be_a Hash
      end
    end

    describe "get_item" do
      it "raises if the target or packet or item do not exist" do
        expect { @api.get_item("BLAH", "HEALTH_STATUS", "CCSDSVER", scope: "DEFAULT") }.to raise_error("Packet definition 'BLAH HEALTH_STATUS' does not exist")
        expect { @api.get_item("INST BLAH CCSDSVER", scope: "DEFAULT") }.to raise_error("Packet definition 'INST BLAH' does not exist")
        expect { @api.get_item("INST", "HEALTH_STATUS", "BLAH", scope: "DEFAULT") }.to raise_error("Item 'INST HEALTH_STATUS BLAH' does not exist (TargetModel)")
        expect { @api.get_item("INST HEALTH_STATUS", scope: "DEFAULT") }.to raise_error(/Target name, packet name and item name are required./)
      end

      it "complains if only target given" do
        expect { @api.get_item("INST", scope: "DEFAULT") }.to raise_error(RuntimeError, /Target name, packet name and item name are required/)
      end

      it "complains if only target packet given" do
        expect { @api.get_item("INST", "HEALTH_STATUS", scope: "DEFAULT") }.to raise_error(RuntimeError, /Invalid number of arguments \(2\) passed to get_item()/)
      end

      it "complains about extra parameters" do
        expect { @api.get_item("INST", "HEALTH_STATUS", "TEMP1", "TEMP2", scope: "DEFAULT") }.to raise_error(RuntimeError, /Invalid number of arguments \(4\) passed to get_item()/)
      end

      it "returns an item hash" do
        item = @api.get_item("inst", "Health_Status", "CcsdsVER", scope: "DEFAULT")
        expect(item).to be_a Hash
        expect(item['name']).to eql "CCSDSVER"
        expect(item['bit_offset']).to eql 0
        item = @api.get_item("inst  Health_Status  CcsdsVER", scope: "DEFAULT")
        expect(item).to be_a Hash
      end
    end

    describe "packet APIs with LATEST" do
      it "complains that LATEST does not identify a packet" do
        %w(get_tlm_buffer get_tlm_packet get_tlm get_tlm_cnt get_packet_derived_items).each do |method_name|
          expect { @api.public_send(method_name, "INST", "LATEST") }.to raise_error(RuntimeError, "ERROR: LATEST is not supported by #{method_name}(), specify a packet name")
          expect { @api.public_send(method_name, "inst latest") }.to raise_error(RuntimeError, /LATEST is not supported/)
        end
      end

      it "complains about LATEST in subscribe_packets and inject_tlm" do
        expect { @api.subscribe_packets([["INST", "latest"]]) }.to raise_error(RuntimeError, "ERROR: LATEST is not supported by subscribe_packets(), specify a packet name")
        expect { @api.inject_tlm("INST", "latest", { TEMP1: 10 }) }.to raise_error(RuntimeError, "ERROR: LATEST is not supported by inject_tlm(), specify a packet name")
      end
    end

    describe "LIMITS_GROUP" do
      it "can't be written for a target which defines limits groups" do
        TargetModel.new(name: "GRP", scope: "DEFAULT", limits_groups: ["TEMPS"]).create
        expect { @api.inject_tlm("grp", "limits_group", { TEMPS: 0 }) }.to raise_error(RuntimeError, "ERROR: GRP LIMITS_GROUP is read-only and is not supported by inject_tlm()")
        expect { @api.set_tlm("GRP LIMITS_GROUP TEMPS = 0") }.to raise_error(RuntimeError, "ERROR: GRP LIMITS_GROUP is read-only and is not supported by set_tlm()")
        expect { @api.override_tlm("GRP LIMITS_GROUP TEMPS = 0") }.to raise_error(RuntimeError, "ERROR: GRP LIMITS_GROUP is read-only and is not supported by override_tlm()")
      end

      it "is never chosen by LATEST" do
        TargetModel.new(name: "GRP", scope: "DEFAULT", limits_groups: ["TEMPS", "TEMP1"]).create
        # The TEMP1 group shares its name with the TEMP1 item in STATUS
        { "STATUS" => ["TEMP1"], "LIMITS_GROUP" => ["TEMPS", "TEMP1"] }.each do |packet_name, items|
          packet = { "target_name" => "GRP", "packet_name" => packet_name, "items" => items.map { |name| { "name" => name } } }
          Store.hset("DEFAULT__openc3tlm__GRP", packet_name, JSON.generate(packet))
        end
        TargetModel.class_variable_get(:@@item_map_cache)["DEFAULT__GRP__item_to_packet_map"] = nil
        # LIMITS_GROUP was received most recently
        CvtModel.set({ "TEMP1" => 1, "PACKET_TIMESECONDS" => 1.0 }, target_name: "GRP", packet_name: "STATUS", scope: "DEFAULT")
        CvtModel.set({ "TEMPS" => 0, "TEMP1" => 0, "PACKET_TIMESECONDS" => 2.0 }, target_name: "GRP", packet_name: "LIMITS_GROUP", scope: "DEFAULT")

        expect { @api.set_tlm("GRP LATEST TEMPS = 2") }.to raise_error(RuntimeError, "Item 'GRP LATEST TEMPS' does not exist for scope: DEFAULT")
        expect { @api.override_tlm("GRP LATEST TEMPS = 2") }.to raise_error(RuntimeError, "Item 'GRP LATEST TEMPS' does not exist for scope: DEFAULT")
        expect(@api.tlm("GRP LATEST TEMP1")).to eql 1
        @api.set_tlm("GRP LATEST TEMP1 = 5")
        @api.override_tlm("GRP LATEST TEMP1 = 6")
        expect(CvtModel.get(target_name: "GRP", packet_name: "STATUS", scope: "DEFAULT")["TEMP1__C"]).to eql 5
        expect(CvtModel.overrides(scope: "DEFAULT").map { |override| override["packet_name"] }.uniq).to eql ["STATUS"]
        expect(CvtModel.get(target_name: "GRP", packet_name: "LIMITS_GROUP", scope: "DEFAULT")).to eql({ "TEMPS" => 0, "TEMP1" => 0, "PACKET_TIMESECONDS" => 2.0 })
      end

      it "is never found by LATEST" do
        # LIMITS_GROUP is a reserved telemetry packet name so any such packet is the generated one
        TargetModel.new(name: "NOGRP", scope: "DEFAULT").create
        packet = { "target_name" => "NOGRP", "packet_name" => "LIMITS_GROUP", "items" => [{ "name" => "VALUE" }] }
        Store.hset("DEFAULT__openc3tlm__NOGRP", "LIMITS_GROUP", JSON.generate(packet))
        TargetModel.class_variable_get(:@@item_map_cache)["DEFAULT__NOGRP__item_to_packet_map"] = nil
        expect { @api.tlm("NOGRP LATEST VALUE") }.to raise_error(RuntimeError, /does not exist/)
        expect { @api.inject_tlm("NOGRP", "LIMITS_GROUP", { VALUE: 0 }) }.to raise_error(RuntimeError, /read-only/)
      end
    end

    describe "get_tlm_packet" do
      it "complains about non-existent targets" do
        expect { @api.get_tlm_packet("BLAH", "HEALTH_STATUS") }.to raise_error(RuntimeError, "Packet definition 'BLAH HEALTH_STATUS' does not exist")
      end

      it "complains about non-existent packets" do
        expect { @api.get_tlm_packet("INST BLAH") }.to raise_error(RuntimeError, "Packet definition 'INST BLAH' does not exist")
      end

      it "complains using LATEST" do
        expect { @api.get_tlm_packet("INST", "LATEST") }.to raise_error(RuntimeError, "ERROR: LATEST is not supported by get_tlm_packet(), specify a packet name")
      end

      it "complains about non-existent value_types" do
        expect { @api.get_tlm_packet("INST   HEALTH_STATUS", type: :MINE) }.to raise_error(/Unknown type 'MINE'/)
      end

      it "reads all telemetry items as CONVERTED with their limits states" do
        vals = @api.get_tlm_packet("inst", "Health_Status")
        # Spot check a few
        expect(vals[11][0]).to eql "TEMP1"
        expect(vals[11][1]).to eql(-100.0)
        expect(vals[11][2]).to eql :RED_LOW
        expect(vals[12][0]).to eql "TEMP2"
        expect(vals[12][1]).to eql(-100.0)
        expect(vals[12][2]).to eql :RED_LOW
        expect(vals[13][0]).to eql "TEMP3"
        expect(vals[13][1]).to eql(-100.0)
        expect(vals[13][2]).to eql :RED_LOW
        expect(vals[14][0]).to eql "TEMP4"
        expect(vals[14][1]).to eql(-100.0)
        expect(vals[14][2]).to eql :RED_LOW
        # Derived items are last
        expect(vals[23][0]).to eql "PACKET_TIMESECONDS"
        expect(vals[23][1]).to be > 0
        expect(vals[23][2]).to be_nil
        expect(vals[24][0]).to eql "PACKET_TIMEFORMATTED"
        expect(vals[24][1].split(' ')[0]).to eql Time.now.formatted.split(' ')[0] # Match the date
        expect(vals[24][2]).to be_nil
        expect(vals[25][0]).to eql "RECEIVED_TIMESECONDS"
        expect(vals[25][1]).to be > 0
        expect(vals[25][2]).to be_nil
        expect(vals[26][0]).to eql "RECEIVED_TIMEFORMATTED"
        expect(vals[26][1].split(' ')[0]).to eql Time.now.formatted.split(' ')[0] # Match the date
        expect(vals[26][2]).to be_nil
        expect(vals[27][0]).to eql "RECEIVED_COUNT"
        expect(vals[27][1]).to eql 0
        expect(vals[27][2]).to be_nil
      end

      it "reads all telemetry items as RAW" do
        vals = @api.get_tlm_packet("INST HEALTH_STATUS", type: :RAW)
        expect(vals[11][0]).to eql "TEMP1"
        expect(vals[11][1]).to eql 0
        expect(vals[11][2]).to eql :RED_LOW
        expect(vals[12][0]).to eql "TEMP2"
        expect(vals[12][1]).to eql 0
        expect(vals[12][2]).to eql :RED_LOW
        expect(vals[13][0]).to eql "TEMP3"
        expect(vals[13][1]).to eql 0
        expect(vals[13][2]).to eql :RED_LOW
        expect(vals[14][0]).to eql "TEMP4"
        expect(vals[14][1]).to eql 0
        expect(vals[14][2]).to eql :RED_LOW
      end

      it "reads all telemetry items as FORMATTED" do
        vals = @api.get_tlm_packet("INST", "HEALTH_STATUS", type: :FORMATTED)
        expect(vals[11][0]).to eql "TEMP1"
        expect(vals[11][1]).to eql "-100.000 C"
        expect(vals[11][2]).to eql :RED_LOW
        expect(vals[12][0]).to eql "TEMP2"
        expect(vals[12][1]).to eql "-100.000 C"
        expect(vals[12][2]).to eql :RED_LOW
        expect(vals[13][0]).to eql "TEMP3"
        expect(vals[13][1]).to eql "-100.000 C"
        expect(vals[13][2]).to eql :RED_LOW
        expect(vals[14][0]).to eql "TEMP4"
        expect(vals[14][1]).to eql "-100.000 C"
        expect(vals[14][2]).to eql :RED_LOW
      end

      it "reads all telemetry items as WITH_UNITS" do
        vals = @api.get_tlm_packet("INST   HEALTH_STATUS", type: :WITH_UNITS)
        expect(vals[11][0]).to eql "TEMP1"
        expect(vals[11][1]).to eql "-100.000 C"
        expect(vals[11][2]).to eql :RED_LOW
        expect(vals[12][0]).to eql "TEMP2"
        expect(vals[12][1]).to eql "-100.000 C"
        expect(vals[12][2]).to eql :RED_LOW
        expect(vals[13][0]).to eql "TEMP3"
        expect(vals[13][1]).to eql "-100.000 C"
        expect(vals[13][2]).to eql :RED_LOW
        expect(vals[14][0]).to eql "TEMP4"
        expect(vals[14][1]).to eql "-100.000 C"
        expect(vals[14][2]).to eql :RED_LOW
      end

      it "marks data as stale" do
        packet = System.telemetry.packet('INST', 'HEALTH_STATUS')
        packet.received_time = Time.now.sys - 100
        packet.stored = false
        packet.check_limits
        TelemetryDecomTopic.write_packet(packet, scope: "DEFAULT")
        sleep(0.01) # Allow the write to happen

        # Use the default stale_time of 30s
        vals = @api.get_tlm_packet("INST", "HEALTH_STATUS")
        # Spot check a few
        expect(vals[11][0]).to eql "TEMP1"
        expect(vals[11][1]).to eql(-100.0)
        expect(vals[11][2]).to eql :STALE
        expect(vals[12][0]).to eql "TEMP2"
        expect(vals[12][1]).to eql(-100.0)
        expect(vals[12][2]).to eql :STALE
        expect(vals[13][0]).to eql "TEMP3"
        expect(vals[13][1]).to eql(-100.0)
        expect(vals[13][2]).to eql :STALE
        expect(vals[14][0]).to eql "TEMP4"
        expect(vals[14][1]).to eql(-100.0)
        expect(vals[14][2]).to eql :STALE

        vals = @api.get_tlm_packet("INST", "HEALTH_STATUS", stale_time: 101)
        # Verify it goes back to the limits setting and not STALE
        expect(vals[11][0]).to eql "TEMP1"
        expect(vals[11][1]).to eql(-100.0)
        expect(vals[11][2]).to eql :RED_LOW
        expect(vals[12][0]).to eql "TEMP2"
        expect(vals[12][1]).to eql(-100.0)
        expect(vals[12][2]).to eql :RED_LOW
        expect(vals[13][0]).to eql "TEMP3"
        expect(vals[13][1]).to eql(-100.0)
        expect(vals[13][2]).to eql :RED_LOW
        expect(vals[14][0]).to eql "TEMP4"
        expect(vals[14][1]).to eql(-100.0)
        expect(vals[14][2]).to eql :RED_LOW
      end
    end

    describe "get_tlm_available" do
      it "treats items with only custom limits as having limits" do
        custom = { 'enabled' => true, 'TVAC' => { 'custom' => 'MyLimits', 'filename' => 'my_limits.rb', 'params' => [] } }
        expect(@api.send(:_tlm_limits_values?, { 'limits' => custom })).to be true
        expect(@api.send(:_tlm_limits_values?, { 'limits' => { 'enabled' => true } })).to be false
      end

      it "returns the best value type and limits of any LATEST packet" do
        allow(TargetModel).to receive(:get_item_to_packet_map).and_return({ 'TEMP1' => ['PARAMS', 'HEALTH_STATUS'] })
        allow(CvtModel).to receive(:determine_latest_packets_for_items).and_return({ 'TEMP1' => 'PARAMS' })
        stub_params_temp1({ 'name' => 'TEMP1', 'data_type' => 'UINT', 'limits' => {} })
        expect(@api.get_tlm_available(['INST__LATEST__TEMP1__FORMATTED'])).to eql(['INST__LATEST__TEMP1__FORMATTED__LIMITS'])
      end

      it "flags limits for items without DEFAULT limits" do
        allow(TargetModel).to receive(:get_item_to_packet_map).and_return({ 'TEMP1' => ['PARAMS'] })
        allow(CvtModel).to receive(:determine_latest_packets_for_items).and_return({ 'TEMP1' => 'PARAMS' })
        tvac = { 'red_low' => -80.0, 'yellow_low' => -70.0, 'yellow_high' => 60.0, 'red_high' => 80.0 }
        stub_params_temp1({ 'name' => 'TEMP1', 'data_type' => 'UINT', 'limits' => { 'enabled' => true, 'TVAC' => tvac } })
        expect(@api.get_tlm_available(['INST__PARAMS__TEMP1__RAW', 'INST__LATEST__TEMP1__RAW'])).to eql(['INST__PARAMS__TEMP1__RAW__LIMITS', 'INST__LATEST__TEMP1__RAW__LIMITS'])
      end

      it "doesn't flag limits for items with only limits settings" do
        allow(TargetModel).to receive(:get_item_to_packet_map).and_return({ 'TEMP1' => ['PARAMS'] })
        stub_params_temp1({ 'name' => 'TEMP1', 'data_type' => 'UINT', 'limits' => { 'enabled' => false, 'persistence_setting' => 1 } })
        expect(@api.get_tlm_available(['INST__PARAMS__TEMP1__RAW'])).to eql(['INST__PARAMS__TEMP1__RAW'])
      end

      it "authorizes every LATEST packet before reading its definition" do
        allow(TargetModel).to receive(:get_item_to_packet_map).and_return({ 'TEMP1' => ['PARAMS', 'HEALTH_STATUS'] })
        allow(CvtModel).to receive(:determine_latest_packets_for_items).and_return({ 'TEMP1' => 'PARAMS' })
        allow(@api).to receive(:authorize) do |packet_name:, **|
          raise ForbiddenError, 'forbidden' if packet_name == 'HEALTH_STATUS'
        end
        expect(TargetModel).not_to receive(:packet)
        expect(TargetModel).not_to receive(:packet_item)
        expect { @api.get_tlm_available(['INST__LATEST__TEMP1__FORMATTED']) }.to raise_error(ForbiddenError)
      end

      it "authorizes and reads each LATEST candidate packet once however many items share it" do
        authorized = []
        allow(@api).to receive(:authorize) { |target_name:, packet_name:, **| authorized << [target_name, packet_name] }
        expect(TargetModel).not_to receive(:packet_item)
        available = @api.get_tlm_available(['INST__LATEST__CCSDSVER__CONVERTED', 'INST__LATEST__CCSDSTYPE__CONVERTED', 'INST__LATEST__CCSDSSHF__CONVERTED'])
        expect(available).to eql(['INST__LATEST__CCSDSVER__RAW', 'INST__LATEST__CCSDSTYPE__CONVERTED', 'INST__LATEST__CCSDSSHF__CONVERTED'])
        # CCSDSVER is in every INST packet
        expect(authorized.length).to be > 1
        expect(authorized).to eql(authorized.uniq)
      end

      it "returns RAW for DERIVED items with a read conversion" do
        # Packet#decom stores a DERIVED item's read conversion as the raw value with no __C
        items = ['INST__HEALTH_STATUS__TEMP1HIGH__CONVERTED', 'INST__HEALTH_STATUS__TEMP1HIGH__FORMATTED']
        expect(@api.get_tlm_available(items)).to eql(['INST__HEALTH_STATUS__TEMP1HIGH__RAW', 'INST__HEALTH_STATUS__TEMP1HIGH__RAW'])
      end

      it "returns a valid list of items based on inputs" do
        items = []
        # Ask for WITH_UNITS for an item which has various formats
        items << 'INST__HEALTH_STATUS__TEMP1__WITH_UNITS'
        items << 'INST__ADCS__Q1__WITH_UNITS'
        items << 'INST__LATEST__CCSDSTYPE__WITH_UNITS'
        items << 'INST__LATEST__CCSDSVER__WITH_UNITS'
        items << 'INST__ADCS__POSX__WITH_UNITS' # No conversion or states but has units
        # Ask for FORMATTED for an item which has various formats
        items << 'INST__ADCS__Q2__FORMATTED'
        items << 'INST__ADCS__CCSDSTYPE__FORMATTED'
        items << 'INST__ADCS__CCSDSVER__FORMATTED'
        items << 'INST__ADCS__POSX__FORMATTED' # No conversion or states but has units
        # Ask for CONVERTED for an item which has various formats
        items << 'INST__HEALTH_STATUS__COLLECT_TYPE__CONVERTED' # states but no conversion
        items << 'INST__ADCS__STAR1ID__CONVERTED' # conversion but no states
        items << 'INST__ADCS__CCSDSVER__CONVERTED'
        # Ask for RAW item
        items << 'INST__HEALTH_STATUS__TEMP2__RAW'
        # Ask for items that do not exist
        items << 'BLAH__HEALTH_STATUS__TEMP1__WITH_UNITS'
        items << 'INST__NOPE__TEMP1__WITH_UNITS'
        items << 'INST__HEALTH_STATUS__NOPE__WITH_UNITS'
        # Ask for the special items
        items << 'INST__ADCS__PACKET_TIMEFORMATTED__WITH_UNITS'
        items << 'INST__ADCS__PACKET_TIMESECONDS__FORMATTED'
        items << 'INST__ADCS__RECEIVED_TIMEFORMATTED__CONVERTED'
        items << 'INST__ADCS__RECEIVED_TIMESECONDS__RAW'
        # Ask for array items
        items << 'INST__HEALTH_STATUS__ARY__WITH_UNITS'
        items << 'INST__HEALTH_STATUS__ARY2__WITH_UNITS'
        vals = @api.get_tlm_available(items)
        expect(vals).to eql([
          'INST__HEALTH_STATUS__TEMP1__FORMATTED__LIMITS',
          'INST__ADCS__Q1__FORMATTED',
          'INST__LATEST__CCSDSTYPE__CONVERTED',
          'INST__LATEST__CCSDSVER__RAW',
          'INST__ADCS__POSX__FORMATTED',
          'INST__ADCS__Q2__FORMATTED',
          'INST__ADCS__CCSDSTYPE__CONVERTED',
          'INST__ADCS__CCSDSVER__RAW',
          'INST__ADCS__POSX__FORMATTED',
          'INST__HEALTH_STATUS__COLLECT_TYPE__CONVERTED',
          'INST__ADCS__STAR1ID__CONVERTED',
          'INST__ADCS__CCSDSVER__RAW',
          'INST__HEALTH_STATUS__TEMP2__RAW__LIMITS',
          nil,
          nil,
          nil,
          'INST__ADCS__PACKET_TIMEFORMATTED__RAW',
          'INST__ADCS__PACKET_TIMESECONDS__RAW',
          'INST__ADCS__RECEIVED_TIMEFORMATTED__RAW',
          'INST__ADCS__RECEIVED_TIMESECONDS__RAW',
          'INST__HEALTH_STATUS__ARY__RAW',
          'INST__HEALTH_STATUS__ARY2__RAW',
        ])
      end
    end

    describe "get_tlm_values" do
      it "complains about non-existent targets" do
        expect { @api.get_tlm_values(["BLAH__HEALTH_STATUS__TEMP1__CONVERTED"]) }.to raise_error(RuntimeError, "Packet 'BLAH HEALTH_STATUS' has no current values in CVT")
      end

      it "complains about non-existent packets" do
        expect { @api.get_tlm_values(["INST__BLAH__TEMP1__CONVERTED"]) }.to raise_error(RuntimeError, "Packet 'INST BLAH' has no current values in CVT")
      end

      it "complains about non-existent value_types" do
        expect { @api.get_tlm_values(["INST__HEALTH_STATUS__TEMP1__MINE"]) }.to raise_error(RuntimeError, "Unknown value type 'MINE'")
      end

      it "complains about bad arguments" do
        expect { @api.get_tlm_values() }.to raise_error(ArgumentError)
        expect { @api.get_tlm_values({}) }.to raise_error(ArgumentError, /items must be array of strings/)
        expect { @api.get_tlm_values(["INST", "HEALTH_STATUS", "TEMP1"]) }.to raise_error(ArgumentError, /items must be formatted/)
        expect { @api.get_tlm_values(["INST__HEALTH_STATUS__TEMP1__CONVERTED__LIMITS__EXTRA"]) }.to raise_error(ArgumentError, /items must be formatted/)
      end

      it "only authorizes the packets of items which exist" do
        expect(@api).to receive(:authorize).once.with(hash_including(target_name: "INST", packet_name: "HEALTH_STATUS"))
        @api.get_tlm_values([nil, "INST__HEALTH_STATUS__TEMP1__CONVERTED", nil])
      end

      it "passes the limits flag and placeholders to the historical lookup" do
        # get_tlm_available tacks on __LIMITS and returns nil for items which don't exist
        expect(CvtModel).to receive(:tsdb_lookup).with(
          [
            ["INST", "HEALTH_STATUS", "TEMP1", "CONVERTED", nil],
            ["INST", "HEALTH_STATUS", "TEMP2", "CONVERTED", "LIMITS"],
            [nil, nil, nil, nil, nil],
          ],
          start_time: "2026-09-13T00:00:00Z", end_time: nil, scope: "DEFAULT"
        ).and_return([[0.0, nil], [-100.0, "RED_LOW"], [nil, nil]])
        vals = @api.get_tlm_values(["INST__HEALTH_STATUS__TEMP1__CONVERTED", "INST__HEALTH_STATUS__TEMP2__CONVERTED__LIMITS", nil], start_time: "2026-09-13T00:00:00Z")
        expect(vals).to eql([[0.0, nil], [-100.0, "RED_LOW"], [nil, nil]])
      end

      context "with a historical LATEST item" do
        before(:each) do
          allow(TargetModel).to receive(:get_item_to_packet_map).and_return({ 'TEMP1' => ['HEALTH_STATUS', 'PARAMS'] })
          # Pretend PARAMS has the same TEMP1 as HEALTH_STATUS
          stub_params_temp1(TargetModel.packet_item('INST', 'HEALTH_STATUS', 'TEMP1', scope: 'DEFAULT'))
          allow(CvtModel).to receive(:tsdb_packets_with_tables) { |packets, **| packets.to_set }
        end

        def item(packet_name, item_name, value_type = "CONVERTED")
          ["INST", packet_name, item_name, value_type, nil]
        end

        let(:items) { ["INST__LATEST__TEMP1__CONVERTED", "INST__HEALTH_STATUS__TEMP2__CONVERTED"] }

        it "queries each candidate packet at a point in time and returns the newest" do
          lookups = {
            [item("HEALTH_STATUS", "TEMP2")] => [[[5.0, nil]]],
            [item("HEALTH_STATUS", "TEMP1"), item("HEALTH_STATUS", "PACKET_TIMESECONDS", "RAW")] => [[[10.0, nil], [100.0, nil]]],
            [item("PARAMS", "TEMP1"), item("PARAMS", "PACKET_TIMESECONDS", "RAW")] => [[[20.0, "RED"], [200.0, nil]]],
          }
          allow(CvtModel).to receive(:tsdb_lookup) do |query, start_time:, scope:, flatten:|
            expect(start_time).to eql("2026-09-13T00:00:00Z")
            expect(flatten).to be false
            lookups.fetch(query)
          end
          expect(@api.get_tlm_values(items, start_time: "2026-09-13T00:00:00Z")).to eql([[20.0, "RED"], [5.0, nil]])
        end

        it "ignores candidate packets without data at a point in time" do
          allow(CvtModel).to receive(:tsdb_lookup) do |query, **|
            query[0][1] == "PARAMS" ? {} : [[[10.0, nil], [100.0, nil]]]
          end
          expect(@api.get_tlm_values(["INST__LATEST__TEMP1__CONVERTED"], start_time: "2026-09-13T00:00:00Z")).to eql([[10.0, nil]])
        end

        it "returns no results when nothing is found at a point in time" do
          allow(CvtModel).to receive(:tsdb_lookup).and_return({})
          expect(@api.get_tlm_values(items, start_time: "2026-09-13T00:00:00Z")).to eql({})
        end

        it "joins the candidates to the rows of the regular items in a range" do
          expect(CvtModel).to receive(:tsdb_lookup).with(
            [
              item("HEALTH_STATUS", "TEMP2"),
              item("HEALTH_STATUS", "TEMP1"),
              item("HEALTH_STATUS", "PACKET_TIMESECONDS", "RAW"),
              item("PARAMS", "TEMP1"),
              item("PARAMS", "PACKET_TIMESECONDS", "RAW"),
            ],
            start_time: "2026-09-13T00:00:00Z", end_time: "2026-09-13T01:00:00Z", scope: "DEFAULT", flatten: false
          ).and_return([
            [[5.0, nil], [10.0, nil], [300.0, nil], [20.0, nil], [200.0, nil]],
            [[6.0, nil], [11.0, nil], [300.0, nil], [21.0, nil], [400.0, nil]],
            [[7.0, nil], [nil, nil], [nil, nil], [nil, nil], [nil, nil]],
          ])
          vals = @api.get_tlm_values(items, start_time: "2026-09-13T00:00:00Z", end_time: "2026-09-13T01:00:00Z")
          expect(vals).to eql([[[10.0, nil], [5.0, nil]], [[21.0, nil], [6.0, nil]], [[nil, nil], [7.0, nil]]])
        end

        it "uses the packet received most recently now for a range of only LATEST items" do
          allow(CvtModel).to receive(:determine_latest_packets_for_items).and_return({ "TEMP1" => "PARAMS" })
          expect(CvtModel).to receive(:tsdb_lookup).with(
            [item("PARAMS", "TEMP1")], start_time: "2026-09-13T00:00:00Z", end_time: "2026-09-13T01:00:00Z", scope: "DEFAULT"
          ).and_return([[[[20.0, nil]]], [[[21.0, nil]]]])
          @api.get_tlm_values(["INST__LATEST__TEMP1__CONVERTED"], start_time: "2026-09-13T00:00:00Z", end_time: "2026-09-13T01:00:00Z")
        end

        it "queries each candidate for the value type and limits it has" do
          stub_params_temp1({ 'name' => 'TEMP1', 'data_type' => 'UINT', 'limits' => {} })
          queries = []
          allow(CvtModel).to receive(:tsdb_lookup) { |query, **| queries << query; {} }
          @api.get_tlm_values(["INST__LATEST__TEMP1__FORMATTED__LIMITS"], start_time: "2026-09-13T00:00:00Z")
          expect(queries).to contain_exactly(
            [["INST", "HEALTH_STATUS", "TEMP1", "FORMATTED", "LIMITS"], item("HEALTH_STATUS", "PACKET_TIMESECONDS", "RAW")],
            [["INST", "PARAMS", "TEMP1", "RAW", nil], item("PARAMS", "PACKET_TIMESECONDS", "RAW")],
          )
        end

        it "queries the current packet for the value type and limits it has in a range of only LATEST items" do
          stub_params_temp1({ 'name' => 'TEMP1', 'data_type' => 'UINT', 'limits' => {} })
          allow(CvtModel).to receive(:determine_latest_packets_for_items).and_return({ "TEMP1" => "PARAMS" })
          expect(CvtModel).to receive(:tsdb_lookup).with(
            [["INST", "PARAMS", "TEMP1", "RAW", nil]], start_time: "2026-09-13T00:00:00Z", end_time: "2026-09-13T01:00:00Z", scope: "DEFAULT"
          ).and_return([])
          @api.get_tlm_values(["INST__LATEST__TEMP1__FORMATTED__LIMITS"], start_time: "2026-09-13T00:00:00Z", end_time: "2026-09-13T01:00:00Z")
        end

        it "skips candidate packets without a table at a point in time" do
          expect(CvtModel).to receive(:tsdb_packets_with_tables).with([["INST", "HEALTH_STATUS"], ["INST", "PARAMS"]], scope: "DEFAULT").and_return(Set[["INST", "HEALTH_STATUS"]])
          queries = []
          allow(CvtModel).to receive(:tsdb_lookup) { |query, **| queries << query; [[[10.0, nil], [100.0, nil]]] }
          expect(@api.get_tlm_values(["INST__LATEST__TEMP1__CONVERTED"], start_time: "2026-09-13T00:00:00Z")).to eql([[10.0, nil]])
          expect(queries).to eql([[item("HEALTH_STATUS", "TEMP1"), item("HEALTH_STATUS", "PACKET_TIMESECONDS", "RAW")]])
        end

        it "skips candidate packets without a table in a range" do
          allow(CvtModel).to receive(:tsdb_packets_with_tables).and_return(Set[["INST", "HEALTH_STATUS"]])
          expect(CvtModel).to receive(:tsdb_lookup).with(
            [item("HEALTH_STATUS", "TEMP2"), item("HEALTH_STATUS", "TEMP1"), item("HEALTH_STATUS", "PACKET_TIMESECONDS", "RAW")],
            start_time: "2026-09-13T00:00:00Z", end_time: "2026-09-13T01:00:00Z", scope: "DEFAULT", flatten: false
          ).and_return([[[5.0, nil], [10.0, nil], [300.0, nil]]])
          vals = @api.get_tlm_values(items, start_time: "2026-09-13T00:00:00Z", end_time: "2026-09-13T01:00:00Z")
          expect(vals).to eql([[10.0, nil], [5.0, nil]])
        end

        it "returns nil for a LATEST item when no candidate has a table" do
          allow(CvtModel).to receive(:tsdb_packets_with_tables).and_return(Set.new)
          expect(CvtModel).to receive(:tsdb_lookup).once.with([item("HEALTH_STATUS", "TEMP2")], any_args).and_return([[[5.0, nil]]])
          expect(@api.get_tlm_values(items, start_time: "2026-09-13T00:00:00Z")).to eql([[nil, nil], [5.0, nil]])
        end

        it "authorizes every candidate packet" do
          allow(CvtModel).to receive(:tsdb_lookup).and_return({})
          expect(@api).to receive(:authorize).with(hash_including(packet_name: "HEALTH_STATUS"))
          expect(@api).to receive(:authorize).with(hash_including(packet_name: "PARAMS"))
          @api.get_tlm_values(["INST__LATEST__TEMP1__CONVERTED"], start_time: "2026-09-13T00:00:00Z")
        end
      end

      it "reads each LATEST candidate packet once however many items share it" do
        expected = [@api.tlm("INST LATEST CCSDSVER", type: :RAW), @api.tlm("INST LATEST CCSDSTYPE", type: :RAW)]
        packet_names = TargetModel.get_item_to_packet_map("INST", scope: "DEFAULT")["CCSDSVER"]
        expect(packet_names.length).to be > 1
        expect(CvtModel).not_to receive(:get)
        expect(Store.instance).not_to receive(:hget).with("DEFAULT__tlm__INST", anything)
        expect(Store.instance).to receive(:hmget).once.with("DEFAULT__tlm__INST", *packet_names).and_call_original
        vals = @api.get_tlm_values(["INST__LATEST__CCSDSVER__RAW", "INST__LATEST__CCSDSTYPE__RAW"])
        expect(vals.map(&:first)).to eql(expected)
      end

      it "accepts the limits suffix from get_tlm_available" do
        vals = @api.get_tlm_values(["INST__HEALTH_STATUS__TEMP1__CONVERTED__LIMITS"])
        expect(vals[0][0]).to eql(-100.0)
        expect(vals[0][1]).to eql(:RED_LOW)
      end

      it "returns nil values for items which do not exist" do
        # get_tlm_available returns nil for items which don't exist and its result
        # is passed directly to get_tlm_values
        vals = @api.get_tlm_values([nil, "INST__HEALTH_STATUS__TEMP1__CONVERTED", nil])
        expect(vals[0]).to eql([nil, nil])
        expect(vals[1][0]).to eql(-100.0)
        expect(vals[1][1]).to eql(:RED_LOW)
        expect(vals[2]).to eql([nil, nil])
      end

      it "returns a row of nils when no item exists in a historical query" do
        # Nothing to query, so this doesn't need (or touch) the time series database
        vals = @api.get_tlm_values([nil, nil], start_time: "2026-09-13T00:00:00Z", end_time: "2026-09-13T01:00:00Z")
        expect(vals).to eql([[nil, nil], [nil, nil]])
      end

      it "reads all the specified items" do
        items = []
        items << 'inst__Health_Status__Temp1__converted' # Case doesn't matter
        items << 'INST__LATEST__TEMP2__CONVERTED'
        items << 'INST__HEALTH_STATUS__TEMP3__CONVERTED'
        items << 'INST__LATEST__TEMP4__CONVERTED'
        items << 'INST__HEALTH_STATUS__DURATION__CONVERTED'
        vals = @api.get_tlm_values(items)
        expect(vals[0][0]).to eql(-100.0)
        expect(vals[1][0]).to eql(-100.0)
        expect(vals[2][0]).to eql(-100.0)
        expect(vals[3][0]).to eql(-100.0)
        expect(vals[4][0]).to eql(0.0)
        expect(vals[0][1]).to eql :RED_LOW
        expect(vals[1][1]).to eql :RED_LOW
        expect(vals[2][1]).to eql :RED_LOW
        expect(vals[3][1]).to eql :RED_LOW
        expect(vals[4][1]).to be_nil
      end

      it "reads all the specified raw items" do
        items = []
        items << 'INST__HEALTH_STATUS__TEMP1__RAW'
        items << 'INST__HEALTH_STATUS__TEMP2__RAW'
        items << 'INST__HEALTH_STATUS__TEMP3__RAW'
        items << 'INST__HEALTH_STATUS__TEMP4__RAW'
        vals = @api.get_tlm_values(items)
        expect(vals[0][0]).to eql 0
        expect(vals[1][0]).to eql 0
        expect(vals[2][0]).to eql 0
        expect(vals[3][0]).to eql 0
        expect(vals[0][1]).to eql :RED_LOW
        expect(vals[1][1]).to eql :RED_LOW
        expect(vals[2][1]).to eql :RED_LOW
        expect(vals[3][1]).to eql :RED_LOW
      end

      it "reads all the specified items with different conversions" do
        items = []
        items << 'INST__HEALTH_STATUS__TEMP1__RAW'
        items << 'INST__HEALTH_STATUS__TEMP2__CONVERTED'
        items << 'INST__HEALTH_STATUS__TEMP3__FORMATTED'
        items << 'INST__HEALTH_STATUS__TEMP4__WITH_UNITS'
        vals = @api.get_tlm_values(items)
        expect(vals[0][0]).to eql 0
        expect(vals[1][0]).to eql(-100.0)
        expect(vals[2][0]).to eql "-100.000 C"
        expect(vals[3][0]).to eql "-100.000 C"
        expect(vals[0][1]).to eql :RED_LOW
        expect(vals[1][1]).to eql :RED_LOW
        expect(vals[2][1]).to eql :RED_LOW
        expect(vals[3][1]).to eql :RED_LOW
      end

      it "returns even when requesting items that do not yet exist in CVT" do
        items = []
        items << 'INST__HEALTH_STATUS__TEMP1__CONVERTED'
        items << 'INST__PARAMS__VALUE1__CONVERTED'
        items << 'INST__MECH__SLRPNL1__CONVERTED'
        items << 'INST__ADCS__POSX__CONVERTED'
        vals = @api.get_tlm_values(items)
        expect(vals[0][0]).to eql(-100.0)
        expect(vals[1][0]).to be_nil
        expect(vals[2][0]).to be_nil
        expect(vals[3][0]).to be_nil
        expect(vals[0][1]).to eql :RED_LOW
        expect(vals[1][1]).to be_nil
        expect(vals[2][1]).to be_nil
        expect(vals[3][1]).to be_nil
      end

      it "handles BLOCK data as binary" do
        items = []
        items << 'INST__HEALTH_STATUS__BLOCKTEST__RAW'
        vals = @api.get_tlm_values(items)
        expect(vals[0][0]).to eql("\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00")
        expect(vals[0][1]).to be_nil
      end

      it "marks data as stale" do
        packet = System.telemetry.packet('INST', 'HEALTH_STATUS')
        packet.received_time = Time.now.sys - 100
        packet.stored = false
        packet.check_limits
        TelemetryDecomTopic.write_packet(packet, scope: "DEFAULT")
        sleep(0.01) # Allow the write to happen

        items = []
        items << 'INST__HEALTH_STATUS__TEMP1__CONVERTED'
        items << 'INST__LATEST__TEMP2__CONVERTED'
        items << 'INST__HEALTH_STATUS__TEMP3__CONVERTED'
        items << 'INST__LATEST__TEMP4__CONVERTED'
        items << 'INST__HEALTH_STATUS__DURATION__CONVERTED'
        # Use the default stale_time of 30s
        vals = @api.get_tlm_values(items)
        expect(vals[0][0]).to eql(-100.0)
        expect(vals[1][0]).to eql(-100.0)
        expect(vals[2][0]).to eql(-100.0)
        expect(vals[3][0]).to eql(-100.0)
        expect(vals[4][0]).to eql(0.0)
        expect(vals[0][1]).to eql :STALE
        expect(vals[1][1]).to eql :STALE
        expect(vals[2][1]).to eql :STALE
        expect(vals[3][1]).to eql :STALE
        expect(vals[4][1]).to eql :STALE

        vals = @api.get_tlm_values(items, stale_time: 101)
        expect(vals[0][0]).to eql(-100.0)
        expect(vals[1][0]).to eql(-100.0)
        expect(vals[2][0]).to eql(-100.0)
        expect(vals[3][0]).to eql(-100.0)
        expect(vals[4][0]).to eql(0.0)
        expect(vals[0][1]).to eql :RED_LOW
        expect(vals[1][1]).to eql :RED_LOW
        expect(vals[2][1]).to eql :RED_LOW
        expect(vals[3][1]).to eql :RED_LOW
        expect(vals[4][1]).to be_nil
      end
    end

    describe "subscribe_packets, get_packets" do
      it "streams packets since the subscription was created" do
        # Write an initial packet that should not be returned
        packet = System.telemetry.packet("INST", "HEALTH_STATUS")
        packet.received_time = Time.now.sys
        packet.write("DURATION", 1.0)
        TelemetryDecomTopic.write_packet(packet, scope: "DEFAULT")
        sleep(0.01)

        id = @api.subscribe_packets([["inst", "Health_Status"], ["INST", "ADCS"]])
        sleep(0.01)

        # Write some packets that should be returned and one that will not
        packet.received_time = Time.now.sys
        packet.write("DURATION", 2.0)
        TelemetryDecomTopic.write_packet(packet, scope: "DEFAULT")
        packet.received_time = Time.now.sys
        packet.write("DURATION", 3.0)
        TelemetryDecomTopic.write_packet(packet, scope: "DEFAULT")
        packet = System.telemetry.packet("INST", "ADCS")
        packet.received_time = Time.now.sys
        TelemetryDecomTopic.write_packet(packet, scope: "DEFAULT")
        packet = System.telemetry.packet("INST", "IMAGE") # Not subscribed
        packet.received_time = Time.now.sys
        TelemetryDecomTopic.write_packet(packet, scope: "DEFAULT")

        id, packets = @api.get_packets(id)
        packets.each_with_index do |packet, index|
          expect(packet['target_name']).to eql "INST"
          case index
          when 0
            expect(packet['packet_name']).to eql "HEALTH_STATUS"
            expect(packet['DURATION']).to eql 2.0
          when 1
            expect(packet['packet_name']).to eql "HEALTH_STATUS"
            expect(packet['DURATION']).to eql 3.0
          when 2
            expect(packet['packet_name']).to eql "ADCS"
          else
            raise "Found too many packets"
          end
        end
      end

      describe "packets trimmed before they were read" do
        let(:topic) { "DEFAULT__DECOM__{INST}__HEALTH_STATUS" }
        # Newer than anything the setup wrote, so the stream accepts the IDs
        let(:base_ms) { Process.clock_gettime(Process::CLOCK_REALTIME, :millisecond) + 60_000 }

        before(:each) do
          allow(Logger).to receive(:warn)
        end

        # Writes the packet with this received count. Its stream ID grows with
        # the count.
        def write_entry(received_count)
          json_data = JSON.generate({ 'COUNT' => received_count })
          Topic.write_topic(topic, { 'target_name' => 'INST', 'packet_name' => 'HEALTH_STATUS', 'received_count' => received_count.to_s, 'json_data' => json_data }, "#{base_ms + received_count}-0")
        end

        def trim_to(length)
          EphemeralStore.instance.xtrim(topic, length)
        end

        def counts(packets)
          packets.map { |packet| packet['COUNT'] }
        end

        it "warns with the number of packets missed" do
          write_entry(1)
          id = @api.subscribe_packets([["INST", "HEALTH_STATUS"]])
          (2..4).each { |count| write_entry(count) }
          # Packets 1-3 are trimmed before get_packets reads them
          trim_to(1)

          _, packets = @api.get_packets(id)
          expect(counts(packets)).to eql [4]
          expect(Logger).to have_received(:warn).with(/get_packets may have missed 2 INST HEALTH_STATUS packets/, scope: 'DEFAULT')
        end

        it "keeps finding missed packets on later calls" do
          write_entry(1)
          id = @api.subscribe_packets([["INST", "HEALTH_STATUS"]])
          write_entry(2)
          # A slow packet: the trim only removed the packet already read
          trim_to(1)
          id, packets = @api.get_packets(id)
          expect(counts(packets)).to eql [2]
          expect(Logger).not_to have_received(:warn).with(/get_packets may have missed/, any_args)

          (3..6).each { |count| write_entry(count) }
          trim_to(1)
          _, packets = @api.get_packets(id)
          expect(counts(packets)).to eql [6]
          expect(Logger).to have_received(:warn).with(/get_packets may have missed 3 INST HEALTH_STATUS packets/, scope: 'DEFAULT')
        end

        it "does not warn when the received count jumps but nothing was trimmed" do
          # Another interface for the same target can advance the count
          write_entry(1)
          id = @api.subscribe_packets([["INST", "HEALTH_STATUS"]])
          write_entry(5)
          _, packets = @api.get_packets(id)
          expect(counts(packets)).to eql [5]
          expect(Logger).not_to have_received(:warn).with(/get_packets may have missed/, any_args)
        end

        it "says packets may have been missed when the count jumps and only the saved packet was trimmed" do
          # The trim only removed the packet already read, so a count jump from
          # another interface looks the same as missed packets
          write_entry(1)
          id = @api.subscribe_packets([["INST", "HEALTH_STATUS"]])
          write_entry(5)
          trim_to(1)
          _, packets = @api.get_packets(id)
          expect(counts(packets)).to eql [5]
          expect(Logger).to have_received(:warn).with(/get_packets may have missed 3 INST HEALTH_STATUS packets/, scope: 'DEFAULT')
        end

        ['', 'abc'].each do |bad_count|
          it "treats the saved count '#{bad_count}' as no count" do
            write_entry(1)
            id = @api.subscribe_packets([["INST", "HEALTH_STATUS"]])
            offset = id.split('____')[1].split('@')[0]
            write_entry(2)
            write_entry(3)
            trim_to(1)
            next_id, packets = @api.get_packets("#{topic}____#{offset}@#{bad_count}")
            expect(counts(packets)).to eql [3]
            expect(next_id).to eql "#{topic}____#{base_ms + 3}-0@3"
            expect(Logger).not_to have_received(:warn).with(/get_packets may have missed/, any_args)
          end
        end

        it "returns the packets when checking for missed packets fails" do
          write_entry(1)
          id = @api.subscribe_packets([["INST", "HEALTH_STATUS"]])
          (2..4).each { |count| write_entry(count) }
          trim_to(1)
          allow(Topic).to receive(:trimmed_past?).and_raise(RuntimeError, 'lookup failed')

          next_id, packets = @api.get_packets(id)
          expect(counts(packets)).to eql [4]
          expect(next_id).to eql "#{topic}____#{base_ms + 4}-0@4"
          expect(Logger).to have_received(:warn).with(/get_packets could not check .* for missed packets: lookup failed/, scope: 'DEFAULT')
        end

        it "accepts an ID saved before received counts were kept in it" do
          write_entry(1)
          write_entry(2)
          trim_to(1)
          id, packets = @api.get_packets("#{topic}____999-0")
          expect(counts(packets)).to eql [2]
          expect(Logger).not_to have_received(:warn).with(/get_packets may have missed/, any_args)

          write_entry(3)
          write_entry(4)
          trim_to(1)
          _, packets = @api.get_packets(id)
          expect(counts(packets)).to eql [4]
          expect(Logger).to have_received(:warn).with(/get_packets may have missed 1 INST HEALTH_STATUS packets/, scope: 'DEFAULT')
        end
      end
    end

    describe "get_tlm_cnt" do
      it "complains about non-existent targets" do
        expect { @api.get_tlm_cnt("BLAH", "ABORT") }.to raise_error("Packet definition 'BLAH ABORT' does not exist")
      end

      it "complains about non-existent packets" do
        expect { @api.get_tlm_cnt("INST BLAH") }.to raise_error("Packet definition 'INST BLAH' does not exist")
      end

      it "returns the receive count" do
        start = @api.get_tlm_cnt("inst", "Health_Status")

        TargetModel.increment_telemetry_count("INST", "HEALTH_STATUS", 1, scope: "DEFAULT")

        count = @api.get_tlm_cnt("INST", "HEALTH_STATUS")
        expect(count).to eql start + 1
        count = @api.get_tlm_cnt("INST   HEALTH_STATUS")
        expect(count).to eql start + 1
      end
    end

    describe "get_tlm_cnts" do
      it "returns receive counts for telemetry packets" do
        result = TargetModel.increment_telemetry_count("INST", "ADCS", 100, scope: "DEFAULT")
        cnts = @api.get_tlm_cnts([['inst','Adcs']])
        expect(cnts).to eql([result])
      end
    end

    describe "get_packet_derived_items" do
      it "complains about non-existent targets" do
        expect { @api.get_packet_derived_items("BLAH", "ABORT") }.to raise_error("Packet definition 'BLAH ABORT' does not exist")
      end

      it "complains about non-existent packets" do
        expect { @api.get_packet_derived_items("INST BLAH") }.to raise_error("Packet definition 'INST BLAH' does not exist")
      end

      it "returns the packet derived items" do
        items = @api.get_packet_derived_items("inst", "Health_Status")
        expect(items).to include("RECEIVED_TIMESECONDS", "RECEIVED_TIMEFORMATTED", "RECEIVED_COUNT")
        items = @api.get_packet_derived_items("inst   Health_Status")
        expect(items).to include("RECEIVED_TIMESECONDS", "RECEIVED_TIMEFORMATTED", "RECEIVED_COUNT")
      end
    end
  end

  describe Api, "multiple db_shards" do
    # INST lives on db_shard 1 while SYSTEM stays on db_shard 0. Stale copies
    # planted on the wrong db_shard prove the reads come from the right one.
    before(:each) do
      mock_redis()
      setup_system()
      local_s3()
      setup_target_db_shards({ 'INST' => 1, 'SYSTEM' => 0 })
      @api = ApiTest.new
    end

    after(:each) do
      local_s3_unset()
    end

    def write_decom(target_name, packet_name, values = {})
      packet = System.telemetry.packet(target_name, packet_name)
      values.each { |item_name, value| packet.write(item_name, value) }
      packet.received_time = Time.now.sys
      TelemetryDecomTopic.write_packet(packet, scope: "DEFAULT")
      packet
    end

    it "reads telemetry values from the target's db_shard" do
      write_decom('INST', 'HEALTH_STATUS', { 'TEMP1' => 10.0 })
      Store.instance(db_shard: 0).hset("DEFAULT__tlm__INST", "HEALTH_STATUS", JSON.generate({ 'TEMP1__C' => 99.0 }))
      expect(@api.tlm("INST HEALTH_STATUS TEMP1")).to be_within(0.1).of(10.0)
      expect(@api.tlm("INST LATEST TEMP1")).to be_within(0.1).of(10.0)
      expect(@api.get_tlm_values(["INST__HEALTH_STATUS__TEMP1__CONVERTED"])[0][0]).to be_within(0.1).of(10.0)
    end

    it "returns the telemetry buffer from the target's db_shard" do
      packet = System.telemetry.packet('INST', 'HEALTH_STATUS')
      packet.received_time = Time.now.sys
      packet.buffer = "\x01\x02\x03\x04"
      TelemetryTopic.write_packet(packet, scope: 'DEFAULT')
      # A newer stale message on the wrong db_shard must not be returned
      EphemeralStore.instance(db_shard: 0).write_topic("DEFAULT__TELEMETRY__{INST}__HEALTH_STATUS", { 'buffer' => "\xFF\xFF\xFF\xFF" })
      expect(@api.get_tlm_buffer("INST", "HEALTH_STATUS")["buffer"][0..3]).to eq "\x01\x02\x03\x04"
    end

    it "streams packets from each target's db_shard" do
      id = @api.subscribe_packets([["INST", "HEALTH_STATUS"], ["SYSTEM", "META"]])
      # Stale messages on the wrong db_shard must not be returned
      json_data = JSON.generate({ 'STALE' => true })
      EphemeralStore.instance(db_shard: 0).write_topic("DEFAULT__DECOM__{INST}__HEALTH_STATUS", { 'target_name' => 'INST', 'packet_name' => 'STALE', 'json_data' => json_data })
      EphemeralStore.instance(db_shard: 1).write_topic("DEFAULT__DECOM__{SYSTEM}__META", { 'target_name' => 'SYSTEM', 'packet_name' => 'STALE', 'json_data' => json_data })
      write_decom('INST', 'HEALTH_STATUS')
      write_decom('SYSTEM', 'META')
      _, packets = @api.get_packets(id)
      expect(packets.map { |packet| [packet['target_name'], packet['packet_name']] }).to contain_exactly(%w(INST HEALTH_STATUS), %w(SYSTEM META))
    end

    it "checks for packets trimmed from the target's db_shard" do
      allow(Logger).to receive(:warn)
      topic = "DEFAULT__DECOM__{INST}__HEALTH_STATUS"
      base_ms = Process.clock_gettime(Process::CLOCK_REALTIME, :millisecond) + 60_000
      write_entry = lambda do |received_count|
        Topic.write_topic(topic, { 'target_name' => 'INST', 'packet_name' => 'HEALTH_STATUS', 'received_count' => received_count.to_s, 'json_data' => '{}' }, "#{base_ms + received_count}-0")
      end
      write_entry.call(1)
      id = @api.subscribe_packets([["INST", "HEALTH_STATUS"]])
      write_entry.call(2)
      write_entry.call(3)
      EphemeralStore.instance(db_shard: 1).xtrim(topic, 1)
      # An untrimmed copy on db_shard 0 would hide the trim if checked there
      EphemeralStore.instance(db_shard: 0).write_topic(topic, { 'json_data' => '{}' }, '1-0')

      @api.get_packets(id)
      expect(Logger).to have_received(:warn).with(/get_packets may have missed 1 INST HEALTH_STATUS packets/, scope: 'DEFAULT')
    end

    it "returns packet counts from each target's db_shard" do
      Store.instance(db_shard: 0).hset("DEFAULT__TELEMETRYCNTS__{INST}", "HEALTH_STATUS", 100)
      Store.instance(db_shard: 1).hset("DEFAULT__TELEMETRYCNTS__{SYSTEM}", "META", 100)
      TargetModel.increment_telemetry_count("INST", "HEALTH_STATUS", 5, scope: "DEFAULT")
      TargetModel.increment_telemetry_count("SYSTEM", "META", 3, scope: "DEFAULT")
      expect(@api.get_tlm_cnt("INST HEALTH_STATUS")).to eql 5
      expect(@api.get_tlm_cnts([%w(INST HEALTH_STATUS), %w(SYSTEM META)])).to eql [5, 3]
    end

    it "returns packet names from the target's db_shard" do
      Store.instance(db_shard: 0).hset("DEFAULT__openc3tlm__INST", "STALE", JSON.generate({ 'packet_name' => 'STALE' }))
      expect(@api.get_all_tlm_names("INST")).to eql %w(ADCS HEALTH_STATUS IMAGE MECH PARAMS)
      expect(@api.get_all_tlm_names("INST", hidden: true)).to eql %w(ADCS HEALTH_STATUS HIDDEN IMAGE MECH PARAMS)
    end
  end
end
