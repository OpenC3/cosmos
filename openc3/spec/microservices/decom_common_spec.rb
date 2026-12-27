# encoding: ascii-8bit

# Copyright 2026 OpenC3, Inc.
# All Rights Reserved.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
# See LICENSE.md for more details.
#
# This file may also be used under the terms of a commercial license
# if purchased from OpenC3, Inc.

require 'spec_helper'
require 'openc3/microservices/decom_common'
require 'openc3/topics/telemetry_decom_topic'
require 'openc3/topics/limits_event_topic'
require 'tempfile'

module OpenC3
  describe DecomCommon do
    before(:each) do
      mock_redis()
      setup_system()
      model = TargetModel.new(folder_name: 'INST', name: 'INST', scope: 'DEFAULT')
      model.create
      model.update_store(System.new(['INST'], File.join(SPEC_DIR, 'install', 'config', 'targets')))
      System.telemetry.limits_change_callback = proc { |*_args| }
    end

    def build_packet
      packet = System.telemetry.packet('INST', 'HEALTH_STATUS')
      packet.extra = nil
      packet.received_time = Time.now.sys
      packet
    end

    describe '.decom_and_publish' do
      it 'publishes to TelemetryDecomTopic and calls Packet#check_limits when check_limits: true' do
        packet = build_packet
        allow(TelemetryDecomTopic).to receive(:write_packet)
        subpackets = packet.subpacketize
        allow(packet).to receive(:subpacketize).and_return(subpackets)
        subpackets.each { |p| expect(p).to receive(:check_limits).with(System.limits_set) }

        published = DecomCommon.decom_and_publish(
          packet,
          scope: 'DEFAULT',
          target_names: ['INST'],
          logger: Logger.new,
          name: 'TEST',
          check_limits: true,
        )

        expect(published).to eq(subpackets.length)
        expect(TelemetryDecomTopic).to have_received(:write_packet).exactly(subpackets.length).times
      end

      it 'skips Packet#check_limits when check_limits: false' do
        packet = build_packet
        allow(TelemetryDecomTopic).to receive(:write_packet)
        subpackets = packet.subpacketize
        allow(packet).to receive(:subpacketize).and_return(subpackets)
        subpackets.each { |p| expect(p).not_to receive(:check_limits) }

        DecomCommon.decom_and_publish(
          packet,
          scope: 'DEFAULT',
          target_names: ['INST'],
          logger: Logger.new,
          name: 'TEST',
          check_limits: false,
        )
      end

      it 'invokes error_callback when Packet#process raises' do
        packet = build_packet
        processor = double(Processor).as_null_object
        expect(processor).to receive(:call).and_raise('bad processor')
        packet.processors['BAD'] = processor
        allow(TelemetryDecomTopic).to receive(:write_packet)

        captured = []
        DecomCommon.decom_and_publish(
          packet,
          scope: 'DEFAULT',
          target_names: ['INST'],
          logger: Logger.new,
          name: 'TEST',
          check_limits: false,
          error_callback: ->(e) { captured << e },
        )

        expect(captured.size).to eq(1)
        expect(captured.first.message).to eql('bad processor')
      end

      it 'routes subpackets through handle_subpacket' do
        parent = build_packet
        subpacket = build_packet
        allow(subpacket).to receive(:subpacket).and_return(true)
        allow(parent).to receive(:subpacketize).and_return([parent, subpacket])
        allow(TelemetryDecomTopic).to receive(:write_packet)

        # handle_subpacket calls TargetModel.sync_tlm_packet_counts as its last
        # step — observing it confirms the subpacket branch was taken.
        allow(System.telemetry).to receive(:identify_and_define_packet).and_return(subpacket)
        expect(TargetModel).to receive(:sync_tlm_packet_counts).at_least(:once)

        subpacket.stored = true
        DecomCommon.decom_and_publish(
          parent,
          scope: 'DEFAULT',
          target_names: ['INST'],
          logger: Logger.new,
          name: 'TEST',
          check_limits: false,
        )
      end

      it 'records decom_duration_seconds on the metric when provided' do
        packet = build_packet
        allow(TelemetryDecomTopic).to receive(:write_packet)
        metric = double('Metric')
        expect(metric).to receive(:set).with(hash_including(name: 'decom_duration_seconds'))

        DecomCommon.decom_and_publish(
          packet,
          scope: 'DEFAULT',
          target_names: ['INST'],
          logger: Logger.new,
          name: 'TEST',
          check_limits: false,
          metric: metric,
        )
      end

      context 'with stored_limits_mode' do
        it 'checks limits normally for stored packets when mode is PROCESS' do
          packet = build_packet
          packet.stored = true
          allow(TelemetryDecomTopic).to receive(:write_packet)
          subpackets = packet.subpacketize
          allow(packet).to receive(:subpacketize).and_return(subpackets)
          subpackets.each { |p| expect(p).to receive(:check_limits).with(System.limits_set) }

          DecomCommon.decom_and_publish(
            packet,
            scope: 'DEFAULT',
            target_names: ['INST'],
            logger: Logger.new,
            name: 'TEST',
            check_limits: true,
            stored_limits_mode: 'PROCESS',
          )
        end

        it 'checks limits for stored packets when mode is LOG' do
          packet = build_packet
          packet.stored = true
          allow(TelemetryDecomTopic).to receive(:write_packet)
          subpackets = packet.subpacketize
          allow(packet).to receive(:subpacketize).and_return(subpackets)
          subpackets.each { |p| expect(p).to receive(:check_limits).with(System.limits_set) }

          DecomCommon.decom_and_publish(
            packet,
            scope: 'DEFAULT',
            target_names: ['INST'],
            logger: Logger.new,
            name: 'TEST',
            check_limits: true,
            stored_limits_mode: 'LOG',
          )
        end

        it 'skips limits check for stored packets when mode is DISABLE' do
          packet = build_packet
          packet.stored = true
          allow(TelemetryDecomTopic).to receive(:write_packet)
          subpackets = packet.subpacketize
          allow(packet).to receive(:subpacketize).and_return(subpackets)
          subpackets.each { |p| expect(p).not_to receive(:check_limits) }

          DecomCommon.decom_and_publish(
            packet,
            scope: 'DEFAULT',
            target_names: ['INST'],
            logger: Logger.new,
            name: 'TEST',
            check_limits: true,
            stored_limits_mode: 'DISABLE',
          )
        end

        it 'still checks limits for non-stored packets when mode is DISABLE' do
          packet = build_packet
          packet.stored = false
          allow(TelemetryDecomTopic).to receive(:write_packet)
          subpackets = packet.subpacketize
          allow(packet).to receive(:subpacketize).and_return(subpackets)
          subpackets.each { |p| expect(p).to receive(:check_limits).with(System.limits_set) }

          DecomCommon.decom_and_publish(
            packet,
            scope: 'DEFAULT',
            target_names: ['INST'],
            logger: Logger.new,
            name: 'TEST',
            check_limits: true,
            stored_limits_mode: 'DISABLE',
          )
        end

        it 'passes include_limits_states: false to write_packet when DISABLE and stored' do
          packet = build_packet
          packet.stored = true
          expect(TelemetryDecomTopic).to receive(:write_packet)
            .with(packet, include_limits_states: false, queued: false, scope: 'DEFAULT')

          DecomCommon.decom_and_publish(
            packet,
            scope: 'DEFAULT',
            target_names: ['INST'],
            logger: Logger.new,
            name: 'TEST',
            check_limits: true,
            stored_limits_mode: 'DISABLE',
          )
        end

        it 'passes include_limits_states: true to write_packet when DISABLE but not stored' do
          packet = build_packet
          packet.stored = false
          expect(TelemetryDecomTopic).to receive(:write_packet)
            .with(packet, include_limits_states: true, queued: false, scope: 'DEFAULT')

          DecomCommon.decom_and_publish(
            packet,
            scope: 'DEFAULT',
            target_names: ['INST'],
            logger: Logger.new,
            name: 'TEST',
            check_limits: true,
            stored_limits_mode: 'DISABLE',
          )
        end

        it 'passes queued through to write_packet' do
          packet = build_packet
          expect(TelemetryDecomTopic).to receive(:write_packet)
            .with(packet, include_limits_states: true, queued: true, scope: 'DEFAULT')

          DecomCommon.decom_and_publish(
            packet,
            scope: 'DEFAULT',
            target_names: ['INST'],
            logger: Logger.new,
            name: 'TEST',
            queued: true,
          )
        end

        it 'passes include_limits_states: true to write_packet when mode is PROCESS' do
          packet = build_packet
          packet.stored = true
          expect(TelemetryDecomTopic).to receive(:write_packet)
            .with(packet, include_limits_states: true, queued: false, scope: 'DEFAULT')

          DecomCommon.decom_and_publish(
            packet,
            scope: 'DEFAULT',
            target_names: ['INST'],
            logger: Logger.new,
            name: 'TEST',
            check_limits: true,
            stored_limits_mode: 'PROCESS',
          )
        end
      end
    end

    describe '.handle_subpacket' do
      let(:logger) { Logger.new }
      let(:parent) do
        p = System.telemetry.packet('INST', 'HEALTH_STATUS')
        p.received_time = Time.now.sys
        p.stored = false
        p.extra = nil
        p
      end
      let(:subpacket) do
        # Build a bare subpacket object. We stub all behavior so we control
        # the branch taken in handle_subpacket.
        sp = System.telemetry.packet('INST', 'HEALTH_STATUS').dup
        sp
      end

      before(:each) do
        allow(TargetModel).to receive(:sync_tlm_packet_counts)
      end

      # NOTE: handle_subpacket copies parent.stored onto subpacket.stored
      # before branching, so the "stored" toggle belongs on the parent.

      it 'follows the stored path (identify_and_define_packet)' do
        parent.stored = true
        expect(System.telemetry).to receive(:identify_and_define_packet).and_return(subpacket)
        expect(TargetModel).to receive(:sync_tlm_packet_counts)
        DecomCommon.handle_subpacket(parent, subpacket,
                                     target_names: ['INST'], scope: 'DEFAULT',
                                     logger: logger, name: 'TEST')
      end

      it 'warns and falls back to identify! when a pre-identified subpacket is unknown' do
        parent.stored = false
        allow(subpacket).to receive(:identified?).and_return(true)
        allow(System.telemetry).to receive(:update!).and_raise(RuntimeError, 'unknown')
        expect(System.telemetry).to receive(:identify!).and_return(subpacket)
        expect(logger).to receive(:warn).with(/Received unknown identified subpacket/)

        DecomCommon.handle_subpacket(parent, subpacket,
                                     target_names: ['INST'], scope: 'DEFAULT',
                                     logger: logger, name: 'TEST')
      end

      it 'takes the unidentified branch when identified? is false' do
        parent.stored = false
        allow(subpacket).to receive(:identified?).and_return(false)
        expect(System.telemetry).to receive(:identify!).and_return(subpacket)

        DecomCommon.handle_subpacket(parent, subpacket,
                                     target_names: ['INST'], scope: 'DEFAULT',
                                     logger: logger, name: 'TEST')
      end

      it 'falls back to UNKNOWN packet and warns when identification returns nil' do
        parent.stored = false
        allow(subpacket).to receive(:identified?).and_return(false)
        allow(System.telemetry).to receive(:identify!).and_return(nil)
        unknown = System.telemetry.packet('INST', 'HEALTH_STATUS').dup
        allow(unknown).to receive(:length).and_return(4)
        allow(unknown).to receive(:target_name).and_return('UNKNOWN')
        expect(System.telemetry).to receive(:update!).and_return(unknown)
        expect(logger).to receive(:warn).with(/packet length:/)

        result = DecomCommon.handle_subpacket(parent, subpacket,
                                              target_names: ['INST'], scope: 'DEFAULT',
                                              logger: logger, name: 'TEST')
        expect(result).to equal(unknown)
      end
    end
    describe 'ontology packets' do
      let(:text) do
        <<~TEXT
          TELEMETRY INST PAD_STATE BIG_ENDIAN "Pad"
            APPEND_ITEM X 32 FLOAT "X"
              UNITS Volts V
            APPEND_ITEM OTHER 32 FLOAT "Other"
            ONTOLOGY PAD 1.0 STATE
            MAP_TLM HEALTH_STATUS
              MAP_ITEM X TEMP1
        TEXT
      end

      before(:each) do
        # The shared System's packets are kept between examples
        @telemetry = System.telemetry.config.telemetry['INST']
        load_ontology(text)
        @errors = []
        @logger = Logger.new
      end

      after(:each) do
        @telemetry.delete('PAD_STATE')
        @telemetry.delete('PAD_CH2_STATE')
        System.telemetry.config.ontology_mappings.clear
      end

      def load_ontology(text)
        Tempfile.create('ontology.txt') do |file|
          file.write(text)
          file.close
          System.telemetry.config.process_file(file.path, 'INST')
        end
      end

      def publish(packet, **options)
        error_callback = ->(error) { @errors << error.message }
        DecomCommon.decom_and_publish(packet, scope: 'DEFAULT', target_names: ['INST'], logger: @logger, name: 'TEST', error_callback: error_callback, **options)
      end

      def topic_json(packet_name)
        messages = Topic.read_topics(["DEFAULT__DECOM__{INST}__#{packet_name}"], ['0'])
        messages.values.flatten(1).map { |_id, hash| [hash, JSON.parse(hash['json_data'])] }
      end

      it 'publishes them after the native packet with their own values' do
        packet = build_packet
        packet.write('TEMP1', 0, :RAW)
        expect(publish(packet)).to eql 2
        native = CvtModel.get(target_name: 'INST', packet_name: 'HEALTH_STATUS', scope: 'DEFAULT')
        pad = CvtModel.get(target_name: 'INST', packet_name: 'PAD_STATE', scope: 'DEFAULT')
        expect(pad['X']).to be_within(0.001).of(native['TEMP1__C'])
        expect(pad['X__F']).to end_with(' V')
        expect(pad).to include('OTHER' => nil, 'RECEIVED_TIMESECONDS' => native['RECEIVED_TIMESECONDS'])
        hash, json = topic_json('PAD_STATE')[-1]
        expect(hash['stored']).to eql 'false'
        expect(json['X']).to eql pad['X']
      end

      it 'combines items from different native packets' do
        mapping = System.telemetry.ontology_mappings('INST', 'HEALTH_STATUS')[0]
        other = OntologyMapping.new(mapping.packet, mapping.values)
        other.add_item(mapping.packet.get_item('OTHER'), 'POSX')
        System.telemetry.config.ontology_mappings['INST']['ADCS'] = [other]
        health = build_packet
        health.write('TEMP1', 0, :RAW)
        publish(health)
        adcs = System.telemetry.packet('INST', 'ADCS')
        adcs.received_time = health.received_time + 1
        adcs.stored = false
        adcs.write('POSX', 1.5)
        expect(publish(adcs)).to eql 2
        pad = CvtModel.get(target_name: 'INST', packet_name: 'PAD_STATE', scope: 'DEFAULT')
        expect(pad['X']).to be_within(0.001).of(health.read('TEMP1'))
        expect(pad['OTHER']).to be_within(0.001).of(1.5)
        expect(pad['RECEIVED_TIMESECONDS']).to be_within(0.001).of(adcs.received_time.to_f)
      end

      it 'fills in several instances from the same native packet' do
        load_ontology(text.sub('PAD_STATE', 'PAD_CH2_STATE').sub("STATE\n", "STATE CH2\n").sub('TEMP1', 'TEMP2'))
        second = System.telemetry.ontology_mappings('INST', 'HEALTH_STATUS')[1]
        packet = build_packet
        packet.write('TEMP1', 0, :RAW)
        packet.write('TEMP2', 60_000, :RAW)
        expect(publish(packet)).to eql 3
        { 'PAD_STATE' => 'TEMP1', 'PAD_CH2_STATE' => 'TEMP2' }.each do |packet_name, item_name|
          pad = CvtModel.get(target_name: 'INST', packet_name: packet_name, scope: 'DEFAULT')
          expect(pad['X']).to be_within(0.001).of(packet.read(item_name))
          expect(topic_json(packet_name)[-1][1]['X']).to eql pad['X']
        end
        # One which can't be mapped doesn't stop the others
        second.add_item(second.packet.get_item('X'), 'TEMP2').read_conversion = double('conversion', call: 'bad')
        expect(publish(packet)).to eql 2
        expect(@errors.length).to eql 1
      end

      it "shows the native item's limits state without another limits change" do
        packet = build_packet
        packet.enable_limits('TEMP1')
        packet.write('TEMP1', 0, :RAW)
        changes = []
        System.telemetry.limits_change_callback = proc { |changed_packet, item, *_args| changes << [changed_packet.packet_name, item.name] }
        publish(packet)
        native = CvtModel.get(target_name: 'INST', packet_name: 'HEALTH_STATUS', scope: 'DEFAULT')
        pad = CvtModel.get(target_name: 'INST', packet_name: 'PAD_STATE', scope: 'DEFAULT')
        expect(native['TEMP1__L']).to eql 'RED_LOW'
        expect(pad['X__L']).to eql 'RED_LOW'
        expect(changes.map(&:first).uniq).to eql ['HEALTH_STATUS']
      end

      it "doesn't put stored packets in the CVT" do
        packet = build_packet
        packet.stored = true
        publish(packet)
        expect(topic_json('PAD_STATE')[-1][0]['stored']).to eql 'true'
        expect { CvtModel.get(target_name: 'INST', packet_name: 'PAD_STATE', scope: 'DEFAULT') }.to raise_error(/has no current values in CVT/)
      ensure
        packet.stored = false
      end

      it 'counts them like native packets' do
        counted = []
        allow(TargetModel).to receive(:sync_tlm_packet_counts) { |counted_packet, *_args| counted << counted_packet.packet_name }
        publish(build_packet)
        expect(counted).to eql ['PAD_STATE']
      end

      it "writes the native packet and logs once when a mapping can't be applied" do
        packet = build_packet
        mapping = System.telemetry.ontology_mappings('INST', 'HEALTH_STATUS')[0]
        conversion = double('conversion')
        allow(conversion).to receive(:call).and_raise('bad conversion')
        mapping.add_item(mapping.packet.get_item('X'), 'TEMP1').read_conversion = conversion
        messages = []
        allow(@logger).to receive(:error) { |message| messages << message }

        3.times { expect(publish(packet)).to eql 1 }
        expect(@errors).to eql ['bad conversion'] * 3
        expect(messages).to eql ['TEST: Could not map INST HEALTH_STATUS to PAD_STATE: bad conversion']
        expect(CvtModel.get(target_name: 'INST', packet_name: 'HEALTH_STATUS', scope: 'DEFAULT')).to include('TEMP1')
        # Works again, then the same error is news
        allow(conversion).to receive(:call).and_return(1.0)
        expect(publish(packet)).to eql 2
        allow(conversion).to receive(:call).and_raise('bad conversion')
        publish(packet)
        expect(messages.length).to eql 2
      end

      it "doesn't mix the values of native packets which arrive in different threads" do
        config = System.telemetry.config
        mapping = System.telemetry.ontology_mappings('INST', 'HEALTH_STATUS')[0]
        other = OntologyMapping.new(mapping.packet, mapping.values)
        other.add_item(mapping.packet.get_item('X'), 'POSX')
        (config.ontology_mappings['INST']['ADCS'] = []) << other
        sources = { 'HEALTH_STATUS' => 'TEMP1', 'ADCS' => 'POSX' }
        expected = sources.to_h { |packet_name, item_name| [packet_name, System.telemetry.packet('INST', packet_name).read(item_name).to_f] }
        written = Queue.new
        allow(TargetModel).to receive(:sync_tlm_packet_counts) { sleep(0.001) }
        # A scope per source tells which one each packet was written for
        allow(TelemetryDecomTopic).to receive(:write_packet) { |packet, scope:, **| written << [scope, packet.read('X')] }
        threads = sources.keys.map do |packet_name|
          Thread.new do
            packet = System.telemetry.packet('INST', packet_name)
            20.times { DecomCommon.publish_ontology_packets(packet, scope: packet_name, target_names: ['INST'], logger: @logger, name: 'TEST', include_limits_states: true, queued: false) }
          end
        end
        threads.each(&:join)
        expect(expected.values.uniq.length).to eql 2
        expect(written.length).to eql 40
        written.length.times do
          packet_name, value = written.pop
          expect(value).to be_within(0.001).of(expected[packet_name])
        end
      end

      it "writes them to the target's db_shard" do
        mock_redis()
        setup_target_db_shards({ 'INST' => 1 })
        publish(build_packet)
        expect(Store.instance(db_shard: 1).hexists('DEFAULT__tlm__INST', 'PAD_STATE')).to be true
        expect(Store.instance(db_shard: 0).hexists('DEFAULT__tlm__INST', 'PAD_STATE')).to be false
        topic = 'DEFAULT__DECOM__{INST}__PAD_STATE'
        expect(EphemeralStore.instance(db_shard: 1).exists?(topic)).to be true
        expect(EphemeralStore.instance(db_shard: 0).exists?(topic)).to be false
      end
    end
  end
end
