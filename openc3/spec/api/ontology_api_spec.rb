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
require 'openc3/api/ontology_api'
require 'openc3/script/extract'
require 'openc3/utilities/authorization'

module OpenC3
  describe Api do
    class OntologyApiTest
      include Extract
      include Api
      include Authorization
    end

    before(:each) do
      mock_redis()
      telemetry = { 'STATUS' => { 'packet_name' => 'STATUS', 'items' => [{ 'name' => 'LEVEL' }] } }
      versions = %w(1.0 1.2 2.0).to_h { |version| [version, { 'version' => version, 'telemetry' => telemetry }] }
      OntologyModel.new(name: 'BATTERY', versions: versions, plugin: 'PLUGIN', scope: 'DEFAULT').create
      OntologyModel.new(name: 'GAMEPAD', versions: { '2.1' => { 'version' => '2.1' } }, scope: 'DEFAULT').create
      @api = OntologyApiTest.new
    end

    describe "get_ontologies" do
      it "gets every version by name" do
        ontologies = @api.get_ontologies(scope: 'DEFAULT')
        expect(ontologies.keys).to contain_exactly('BATTERY', 'GAMEPAD')
        expect(ontologies['BATTERY'].keys).to eql %w(1.0 1.2 2.0)
        expect(ontologies['BATTERY']['1.2']).to include('version' => '1.2', 'telemetry' => a_hash_including('STATUS'))
        expect(@api.get_ontologies(scope: 'OTHER')).to eql({})
      end
    end

    describe "targets which implement ontologies" do
      before(:each) do
        battery = { 'ontology' => 'BATTERY', 'versions' => ['1.2'], 'instance' => nil, 'label' => nil,
                    'telemetry' => { 'STATUS' => { 'packet_name' => 'BATTERY_STATUS', 'items' => { 'LEVEL' => [['HK', 'BATT']] } } } }
        gamepad = { 'ontology' => 'GAMEPAD', 'versions' => ['1.3', '2.1'], 'instance' => nil, 'label' => nil, 'telemetry' => {} }
        TargetModel.new(name: 'ROVER', ontologies: [battery, gamepad], scope: 'DEFAULT').create
        TargetModel.new(name: 'CAR', ontologies: [battery], scope: 'DEFAULT').create
        TargetModel.new(name: 'INST', scope: 'DEFAULT').create
      end

      it "gets their packets and native items" do
        instances = @api.get_ontology_instances(scope: 'DEFAULT')
        expect(instances.map { |instance| [instance['target_name'], instance['ontology']] }).to eql [['CAR', 'BATTERY'], ['ROVER', 'BATTERY'], ['ROVER', 'GAMEPAD']]
        expect(instances[0].except('telemetry')).to eql({ 'target_name' => 'CAR', 'ontology' => 'BATTERY', 'versions' => ['1.2'], 'instance' => nil, 'label' => nil })
        expect(instances[0]['telemetry']).to eql({ 'STATUS' => { 'packet_name' => 'BATTERY_STATUS', 'items' => { 'LEVEL' => [['HK', 'BATT']] } } })
      end

      it "filters them by name and version" do
        expect(@api.get_ontology_instances('battery', scope: 'DEFAULT').length).to eql 2
        expect(@api.get_ontology_instances('BATTERY', '1.1', scope: 'DEFAULT').length).to eql 2
        expect(@api.get_ontology_instances('BATTERY', 2, scope: 'DEFAULT')).to be_empty
        expect(@api.get_ontology_instances(scope: 'OTHER')).to be_empty
      end

      it "accepts any version a target meets" do
        expect([1, '1.3', 2, '2.1'].map { |version| @api.get_ontology_instances('GAMEPAD', version, scope: 'DEFAULT').length }).to all(eql(1))
        expect(['1.4', '2.2', 3].map { |version| @api.target_implements('ROVER', 'GAMEPAD', version, scope: 'DEFAULT') }).to all(be(false))
      end

      it "gets each instance in the order the target lists them" do
        channels = [['CH2', 'Channel 2'], ['CH1', nil]].map do |instance, label|
          { 'ontology' => 'BATTERY', 'versions' => ['1.2'], 'instance' => instance, 'label' => label, 'commands' => {}, 'telemetry' => {} }
        end
        TargetModel.new(name: 'BANK', ontologies: channels, scope: 'DEFAULT').create
        instances = @api.get_ontology_instances('BATTERY', 1, scope: 'DEFAULT')
        expect(instances.map { |instance| instance.values_at('target_name', 'instance', 'label') }).to eql(
          [['BANK', 'CH2', 'Channel 2'], ['BANK', 'CH1', nil], ['CAR', nil, nil], ['ROVER', nil, nil]]
        )
        expect(@api.target_implements('BANK', 'BATTERY', scope: 'DEFAULT')).to be true
      end

      it "checks one target" do
        expect(@api.target_implements('rover', 'gamepad', scope: 'DEFAULT')).to be true
        expect(@api.target_implements('CAR', 'GAMEPAD', scope: 'DEFAULT')).to be false
        expect(@api.target_implements('CAR', 'BATTERY', '1.2', scope: 'DEFAULT')).to be true
        expect(@api.target_implements('CAR', 'BATTERY', '1.3', scope: 'DEFAULT')).to be false
        expect(@api.target_implements('INST', 'BATTERY', scope: 'DEFAULT')).to be false
        expect { @api.target_implements('NOPE', 'BATTERY', scope: 'DEFAULT') }.to raise_error("Target 'NOPE' does not exist")
      end
    end

    describe "get_ontology" do
      it "gets an ontology whatever the case" do
        ontology = @api.get_ontology('battery', scope: 'DEFAULT')
        expect(ontology).to include('name' => 'BATTERY', 'plugin' => 'PLUGIN')
        expect(ontology['telemetry']['STATUS']['items']).to eql [{ 'name' => 'LEVEL' }]
      end

      it "gets the newest version, or the newest which is compatible" do
        expect([nil, 1, '1.0', '1.2', 2].map { |version| @api.get_ontology('BATTERY', version, scope: 'DEFAULT')['version'] }).to eql %w(2.0 1.2 1.2 1.2 2.0)
        expect(@api.get_ontology('BATTERY', '1.3', scope: 'DEFAULT')).to be_nil
      end

      it "returns nil if the ontology isn't installed" do
        expect(@api.get_ontology('NOPE', scope: 'DEFAULT')).to be_nil
        expect(@api.get_ontology('BATTERY', scope: 'OTHER')).to be_nil
      end
    end
  end
end
