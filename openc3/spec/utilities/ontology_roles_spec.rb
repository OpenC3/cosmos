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
require 'openc3/script'
require 'openc3/utilities/ontology_roles'

module OpenC3
  describe OntologyRoles do
    def instance(target_name, name = nil, label = nil)
      prefix = ['POWER_SUPPLY', name].compact.join('_')
      { 'target_name' => target_name, 'ontology' => 'POWER_SUPPLY', 'versions' => ['1.0'], 'instance' => name, 'label' => label,
        'commands' => { 'OFF' => { 'packet_name' => "#{prefix}_OFF" }, 'SET_VOLTAGE' => { 'packet_name' => "#{prefix}_SET_VOLTAGE" } },
        'telemetry' => { 'STATUS' => { 'packet_name' => "#{prefix}_STATUS" } } }
    end

    def resolve(method_name, *params, scope: 'DEFAULT')
      OntologyRoles.resolve(method_name, params, scope: scope)
    end

    before(:each) do
      OntologyRoles.clear
      OntologyRoles.set('BUS', ontology: 'POWER_SUPPLY', instance: instance('PS', 'CH2', 'Payload'), scope: 'DEFAULT')
    end

    after(:each) do
      OntologyRoles.clear
    end

    describe "the API methods" do
      it "decides what roles do in each one which takes a target" do
        target_params = %i[args target_name target_names target_commands target_packets packets items ignored_items]
        api = Object.new.extend(Api)
        takes_target = Api::WHITELIST.select do |method|
          api.method(method).parameters.any? { |_type, name| target_params.include?(name) }
        end
        expect(takes_target.map(&:to_sym)).to match_array(OntologyRoles::NAMES_KIND.keys)
      end
    end

    describe "resolve" do
      it "leaves calls without a role alone" do
        params = ['INST HEALTH_STATUS TEMP1']
        expect(OntologyRoles.resolve(:tlm, params, scope: 'DEFAULT')).to be params
        params = [[['INST', 'HEALTH_STATUS']]]
        expect(OntologyRoles.resolve(:get_tlm_cnts, params, scope: 'DEFAULT')).to eql params
        expect(resolve(:tlm)).to eql []
        expect(resolve(:get_overall_limits_state)).to eql []
        expect(resolve(:get_tlm_values, nil)).to eql [nil]
      end

      it "leaves other methods alone" do
        expect(resolve(:stash_set, 'choice', '$BUS')).to eql ['choice', '$BUS']
      end

      it "gives commands and telemetry real names in either calling style" do
        expect(resolve(:cmd, '$BUS SET_VOLTAGE with VOLTAGE 5')).to eql ['PS POWER_SUPPLY_CH2_SET_VOLTAGE with VOLTAGE 5']
        expect(resolve('cmd', '$BUS', 'SET_VOLTAGE', { 'VOLTAGE' => 5 })).to eql ['PS', 'POWER_SUPPLY_CH2_SET_VOLTAGE', { 'VOLTAGE' => 5 }]
        expect(resolve(:tlm, '$BUS STATUS MEAS_VOLTAGE')).to eql ['PS POWER_SUPPLY_CH2_STATUS MEAS_VOLTAGE']
        expect(resolve(:tlm, '$BUS', 'STATUS', 'MEAS_VOLTAGE')).to eql ['PS', 'POWER_SUPPLY_CH2_STATUS', 'MEAS_VOLTAGE']
        expect(resolve(:set_tlm, '$BUS STATUS OUTPUT = "$BUS  ON"')).to eql ['PS POWER_SUPPLY_CH2_STATUS OUTPUT = "$BUS  ON"']
      end

      it "ignores case like real names do" do
        expect(resolve(:tlm, ' $bus status meas_voltage')).to eql ['PS POWER_SUPPLY_CH2_STATUS meas_voltage']
      end

      it "only changes the role's names in lists" do
        expect(resolve(:get_tlm_values, ['$BUS__STATUS__MEAS_VOLTAGE__RAW', nil, 'INST__HK__TEMP__RAW__LIMITS'])).to eql(
          [['PS__POWER_SUPPLY_CH2_STATUS__MEAS_VOLTAGE__RAW', nil, 'INST__HK__TEMP__RAW__LIMITS']]
        )
        expect(resolve(:get_tlm_cnts, [['$BUS', 'STATUS'], ['INST', 'HK']])).to eql [[['PS', 'POWER_SUPPLY_CH2_STATUS'], ['INST', 'HK']]]
        expect(resolve(:get_cmd_cnts, [['$BUS', 'OFF']])).to eql [[['PS', 'POWER_SUPPLY_CH2_OFF']]]
      end

      it "gives the real target where no packet is expected" do
        expect(resolve(:get_all_tlm, '$BUS')).to eql ['PS']
        expect(resolve(:interface_target_enable, 'PS_INT', '$BUS')).to eql ['PS_INT', 'PS']
        expect(resolve(:map_target_to_interface, ['INST', '$BUS'], 'PS_INT')).to eql [['INST', 'PS'], 'PS_INT']
        expect(resolve(:get_cmd_time, '$BUS')).to eql ['PS']
        expect(resolve(:get_cmd_time, '$BUS', nil)).to eql ['PS', nil]
      end

      it "only has the packets of the ontology" do
        expect { resolve(:cmd, '$BUS SELF_TEST') }.to raise_error('$BUS is PS CH2, which has no POWER_SUPPLY SELF_TEST command')
        expect { resolve(:tlm, '$BUS LATEST TEMP') }.to raise_error('$BUS is PS CH2, which has no POWER_SUPPLY LATEST packet')
      end

      it "complains about roles which aren't declared" do
        expect { resolve(:cmd, '$LAMP OFF') }.to raise_error('Unknown role $LAMP. Declare it with ontology_role first.')
        expect { resolve(:cmd, '$BUS OFF', scope: 'OTHER') }.to raise_error('$BUS is a role in scope DEFAULT, not OTHER')
      end

      it "refuses limits" do
        expect { resolve(:set_limits, '$BUS', 'STATUS', 'MEAS_VOLTAGE', 0, 1, 2, 3) }.to raise_error(/set_limits doesn't work with \$BUS\. Limits belong/)
        expect { resolve(:disable_limits, '$BUS STATUS MEAS_VOLTAGE') }.to raise_error(/disable_limits doesn't work with \$BUS\./)
        expect { resolve(:get_overall_limits_state, [['$BUS', 'STATUS', nil]]) }.to raise_error(/\$BUS/)
      end
    end

    describe "check_request" do
      it "refuses roles in what the server keeps" do
        [['/openc3-api/timeline/TL/activities', { 'data' => { 'command' => '$BUS OFF' } }],
         ['/openc3-api/autonomic/DEFAULT/trigger', { 'left' => { 'type' => 'item', 'target' => '$BUS' } }],
         ['/openc3-api/autonomic/reaction', { actions: [{ 'type' => 'command', 'value' => '$LAMP OFF' }] }],
         ['/openc3-api/screen/$BUS/STATUS', nil],
         ['/openc3-api/screen/%24BUS/STATUS', nil]].each do |endpoint, data|
          expect { OntologyRoles.check_request(endpoint, data) }.to raise_error(/can't use \$(?:BUS|LAMP), because only this script knows/), endpoint
        end
      end

      it "allows everything else" do
        expect { OntologyRoles.check_request('/openc3-api/timeline/TL/activities', { 'data' => { 'command' => 'INST ABORT', 'notes' => 'cost $5' } }) }.not_to raise_error
        expect { OntologyRoles.check_request('/openc3-api/metadata', { 'metadata' => { 'note' => '$BUS was off' } }) }.not_to raise_error
        expect { OntologyRoles.check_request(nil, nil) }.not_to raise_error
      end
    end

    describe "check_stream" do
      it "refuses roles" do
        expect { OntologyRoles.check_stream(['DECOM__TLM__$BUS__STATUS__MEAS_VOLTAGE__RAW']) }.to raise_error(/streaming API doesn't work with \$BUS\./)
        expect { OntologyRoles.check_stream(['DECOM__TLM__INST__HK__TEMP__RAW', '1']) }.not_to raise_error
      end
    end

    describe "output" do
      it "shows the real names and the role" do
        expect(OntologyRoles.describe('$bus', 'status', 'meas_voltage')).to eql 'PS POWER_SUPPLY_CH2_STATUS MEAS_VOLTAGE ($BUS)'
        expect(OntologyRoles.describe('inst', 'hk')).to eql 'INST HK'
        expect(OntologyRoles.resolve_call(:cmd, ['$bus OFF'], scope: 'DEFAULT')).to eql [['PS POWER_SUPPLY_CH2_OFF'], ' # $BUS']
        expect(OntologyRoles.resolve_call(:cmd, ['INST ABORT'], scope: 'DEFAULT')).to eql [['INST ABORT'], '']
      end
    end

    describe "add_names" do
      it "adds the role to packets subscribed to by it" do
        resolve(:subscribe_packets, [['$BUS', 'STATUS'], ['PS', 'STATUS']])
        packets = [{ 'target_name' => 'PS', 'packet_name' => 'POWER_SUPPLY_CH2_STATUS' }, { 'target_name' => 'PS', 'packet_name' => 'STATUS' }]
        OntologyRoles.add_names(packets, scope: 'DEFAULT')
        expect(packets[0]).to include('role_name' => '$BUS', 'role_packet_name' => 'STATUS')
        expect(packets[1]).to eql({ 'target_name' => 'PS', 'packet_name' => 'STATUS' })
      end
    end

    describe "find_instance" do
      it "never uses another instance than the one named" do
        channels = [instance('PS', 'CH1'), instance('PS', 'CH2')]
        expect(OntologyRoles.find_instance('PS CH2', channels, 'POWER_SUPPLY 1')).to be channels[1]
        expect { OntologyRoles.find_instance('PS', channels, 'POWER_SUPPLY 1') }.to raise_error("PS doesn't implement POWER_SUPPLY 1, but PS CH1 and PS CH2 do")
        expect { OntologyRoles.find_instance('PS', channels[0..0], 'POWER_SUPPLY') }.to raise_error("PS doesn't implement POWER_SUPPLY, but PS CH1 does")
        expect { OntologyRoles.find_instance('INST', channels, 'POWER_SUPPLY') }.to raise_error("INST isn't installed or doesn't implement POWER_SUPPLY")
      end
    end
  end
end
