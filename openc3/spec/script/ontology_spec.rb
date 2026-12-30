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
require 'openc3/script/web_socket_api'
load 'openc3/script/script.rb' # load to prevent running_script overrides

module OpenC3
  describe Script do
    # Answers what ontology_role asks the server, and records the other calls
    def answer(method_name, *params, **kwargs)
      case method_name
      when :get_ontology_instances
        @instances.select { |instance| instance['ontology'] == params[0] }
      when :get_ontology
        params[0] == 'LIGHT' ? { 'name' => 'LIGHT' } : nil
      else
        @calls << [method_name, *params]
        kwargs.key?(:log_message) ? { 'target_name' => params[0].split[0], 'cmd_name' => params[0].split[1], 'cmd_params' => {} } : @value
      end
    end

    def instance(target_name, ontology, name = nil, label = nil)
      prefix = [ontology, name].compact.join('_')
      { 'target_name' => target_name, 'ontology' => ontology, 'versions' => ['1.0'], 'instance' => name, 'label' => label,
        'commands' => { 'OFF' => { 'packet_name' => "#{prefix}_OFF" } }, 'telemetry' => { 'STATUS' => { 'packet_name' => "#{prefix}_STATUS" } } }
    end

    before(:each) do
      @calls = []
      @value = 0.1
      @instances = [instance('PS', 'POWER_SUPPLY', 'CH1'), instance('PS', 'POWER_SUPPLY', 'CH2', 'Payload'), instance('RELAY', 'SWITCH')]
      @json = double("JsonDRbObject").as_null_object
      allow(JsonDRbObject).to receive(:new).and_return(@json)
      allow(@json).to receive(:method_missing) { |*args, **kwargs| answer(*args, **kwargs) }
      OntologyRoles.clear
      initialize_script()
      @saved_env = ENV.to_h
      ENV['OPENC3_SCRIPT_INTERACTIVE'] = 'false'
      ENV.delete('ROLE_BUS')
    end

    after(:each) do
      ENV.replace(@saved_env)
      shutdown_script()
      OntologyRoles.clear
    end

    describe "ontology_role" do
      it "returns what the target implements" do
        chosen = nil
        expect { chosen = ontology_role('switch', target: 'relay') }.to output("$SWITCH is RELAY\n").to_stdout
        expect(chosen).to include('target_name' => 'RELAY', 'commands' => { 'OFF' => { 'packet_name' => 'SWITCH_OFF' } })
        expect { cmd('$SWITCH OFF') }.to output("cmd(\"RELAY SWITCH_OFF\") # $SWITCH\n").to_stdout
        expect(@calls).to eql [['cmd', 'RELAY SWITCH_OFF']]
      end

      it "asks the server for compatible versions" do
        expect(@json).to receive(:method_missing).with(:get_ontology_instances, 'SWITCH', '1', any_args).and_return(@instances[2..2])
        expect { ontology_role('SWITCH', 1, target: 'RELAY') }.to output("$SWITCH is RELAY\n").to_stdout
      end

      it "uses the target of the call before the environment" do
        ENV['ROLE_BUS'] = 'PS CH1'
        expect { ontology_role('POWER_SUPPLY', name: 'bus', target: 'ps', instance: 'ch2') }.to output("$BUS is PS CH2 (Payload)\n").to_stdout
        expect { ontology_role('POWER_SUPPLY', name: 'BUS', target: 'PS CH2') }.to output("$BUS is PS CH2 (Payload)\n").to_stdout
        expect { ontology_role('POWER_SUPPLY', name: 'BUS') }.to output("$BUS is PS CH1, from ROLE_BUS\n").to_stdout
      end

      it "never uses another target than the one named" do
        expect { ontology_role('POWER_SUPPLY', 1, target: 'PS') }.to raise_error("PS doesn't implement POWER_SUPPLY 1, but PS CH1 and PS CH2 do")
        ENV['ROLE_SWITCH'] = 'INST'
        expect { ontology_role('SWITCH') }.to raise_error("INST isn't installed or doesn't implement SWITCH")
      end

      it "asks the user" do
        ENV['OPENC3_SCRIPT_INTERACTIVE'] = 'true'
        expect(self).to receive(:combo_box).with('Which POWER_SUPPLY should $BUS be?', 'PS CH1', 'PS CH2 (Payload)').and_return('something else', 'PS CH2 (Payload)')
        expect { ontology_role('POWER_SUPPLY', name: 'BUS') }.to output("$BUS is PS CH2 (Payload), chosen by the user\n").to_stdout
        # Procedures which use the same role don't ask again
        expect { ontology_role('POWER_SUPPLY', name: 'BUS') }.to output("$BUS is PS CH2 (Payload) as before\n").to_stdout
      end

      it "asks even if only one target implements the ontology" do
        expect { ontology_role('SWITCH') }.to raise_error(/no user to ask. Set the environment variable ROLE_SWITCH to one of: RELAY$/)
        ENV['OPENC3_SCRIPT_INTERACTIVE'] = 'true'
        expect(self).to receive(:combo_box).with('Which SWITCH should $SWITCH be?', 'RELAY').and_return('RELAY')
        expect { ontology_role('SWITCH') }.to output("$SWITCH is RELAY, chosen by the user\n").to_stdout
      end

      it "asks again if the target is gone" do
        ENV['OPENC3_SCRIPT_INTERACTIVE'] = 'true'
        capture_io { ontology_role('POWER_SUPPLY', name: 'BUS', target: 'PS CH2') }
        @instances = [@instances[0], instance('PS2', 'POWER_SUPPLY')]
        expect(self).to receive(:combo_box).and_return('ps2')
        expect { ontology_role('POWER_SUPPLY', name: 'BUS') }.to output("$BUS is PS2, chosen by the user\n").to_stdout
      end

      it "fails if there's no user to ask" do
        expect(self).not_to receive(:combo_box)
        expect { ontology_role('POWER_SUPPLY', name: 'BUS') }.to raise_error(
          "No target is chosen for $BUS and there's no user to ask. Set the environment variable ROLE_BUS to one of: PS CH1, PS CH2"
        )
        ENV.delete('OPENC3_SCRIPT_INTERACTIVE')
        allow($stdin).to receive(:tty?).and_return(false)
        expect { ontology_role('POWER_SUPPLY', name: 'BUS') }.to raise_error(/no user to ask/)
      end

      it "says what's missing" do
        expect { ontology_role('LIGHT', '1.2') }.to raise_error('No installed target implements LIGHT 1.2')
        expect { ontology_role('LIHGT') }.to raise_error("Ontology LIHGT isn't installed")
      end

      it "checks its arguments" do
        ['$BUS', 'MY__BUS', '2ND', ''].each do |name|
          expect { ontology_role('SWITCH', name: name) }.to raise_error(/Invalid role name/), name
        end
        expect { ontology_role('POWER_SUPPLY', instance: 'CH2') }.to raise_error("instance 'CH2' needs the target it belongs to")
      end
    end

    describe "a role" do
      before(:each) do
        capture_io { ontology_role('POWER_SUPPLY', name: 'BUS', target: 'PS CH2') }
      end

      it "works in checks and waits" do
        expect { check('$BUS STATUS MEAS_VOLTAGE < 0.5') }.to output("CHECK: PS POWER_SUPPLY_CH2_STATUS MEAS_VOLTAGE ($BUS) < 0.5 success with value == 0.1\n").to_stdout
        expect { wait_check('$BUS', 'STATUS', 'MEAS_VOLTAGE', '< 0.5', 1) }.to output(/^CHECK: PS POWER_SUPPLY_CH2_STATUS MEAS_VOLTAGE \(\$BUS\) < 0.5 success/).to_stdout
        expect { wait_packet('$BUS', 'STATUS', 1, 0.01, 0.01) }.to output(/^WARN: WAIT: PS POWER_SUPPLY_CH2_STATUS \(\$BUS\) expected to be received 1 times/).to_stdout
        expect(@calls).to all(satisfy { |call| call[1] == 'PS' and call[2] == 'POWER_SUPPLY_CH2_STATUS' })
      end

      it "works in methods which print their call" do
        expect { set_tlm('$BUS STATUS MEAS_VOLTAGE = 5') }.to output("set_tlm(\"PS POWER_SUPPLY_CH2_STATUS MEAS_VOLTAGE = 5\", type: ALL) # $BUS\n").to_stdout
        expect { override_tlm('$BUS', 'STATUS', 'MEAS_VOLTAGE', 5) }.to output("override_tlm(\"PS\", \"POWER_SUPPLY_CH2_STATUS\", \"MEAS_VOLTAGE\", \"5\", type: ALL) # $BUS\n").to_stdout
        expect { normalize_tlm('$BUS STATUS MEAS_VOLTAGE') }.to output("normalize_tlm(\"PS POWER_SUPPLY_CH2_STATUS MEAS_VOLTAGE\", type: ALL) # $BUS\n").to_stdout
        expect { inject_tlm('$BUS', 'STATUS', { 'MEAS_VOLTAGE' => 5 }) }.to output(/^inject_tlm\("PS", "POWER_SUPPLY_CH2_STATUS", .* # \$BUS$/).to_stdout
        expect(@calls.map { |call| call[0] }).to eql %i[set_tlm override_tlm normalize_tlm inject_tlm]
        expect(@calls.flatten.grep(/\$/)).to be_empty
      end

      it "works when disconnected" do
        disconnect_script()
        @value = { 'target_name' => 'PS', 'packet_name' => 'POWER_SUPPLY_CH2_OFF', 'items' => [], 'obfuscated_items' => [] }
        allow(TargetModel).to receive(:packet).and_return({})
        expect { cmd('$BUS OFF') }.to output("DISCONNECT: cmd(\"PS POWER_SUPPLY_CH2_OFF\") # $BUS\n").to_stdout
        expect(@calls).to eql [[:get_cmd, 'PS', 'POWER_SUPPLY_CH2_OFF']]
      end

      it "names the packets it subscribed to" do
        @value = 'ID'
        id = subscribe_packets([['$BUS', 'STATUS']])
        @value = ['ID2', [{ 'target_name' => 'PS', 'packet_name' => 'POWER_SUPPLY_CH2_STATUS', 'MEAS_VOLTAGE' => 5 }]]
        id, packets = get_packets(id)
        expect(id).to eql 'ID2'
        expect(packets).to eql [{ 'target_name' => 'PS', 'packet_name' => 'POWER_SUPPLY_CH2_STATUS', 'MEAS_VOLTAGE' => 5,
                                  'role_name' => '$BUS', 'role_packet_name' => 'STATUS' }]
      end

      it "isn't sent to the server by methods which don't support it" do
        expect(@json).not_to receive(:request)
        expect { create_timeline_activity('TL', kind: 'COMMAND', start: Time.now + 60, stop: Time.now + 90, data: { command: '$BUS OFF' }) }.to raise_error(/can't use \$BUS/)
        expect { set_limits('$BUS', 'STATUS', 'MEAS_VOLTAGE', 0, 1, 2, 3) }.to raise_error(/doesn't work with \$BUS/)
        expect(@calls).to be_empty
      end
    end
  end
end
