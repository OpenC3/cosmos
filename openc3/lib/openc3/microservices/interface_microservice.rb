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
#
# A portion of this file was funded by Blue Origin Enterprises, L.P.
# See https://github.com/OpenC3/cosmos/pull/1963

require 'openc3/microservices/microservice'
require 'openc3/microservices/interface_decom_common'
require 'openc3/models/interface_model'
require 'openc3/models/router_model'
require 'openc3/models/interface_status_model'
require 'openc3/models/router_status_model'
require 'openc3/models/scope_model'
require 'openc3/topics/telemetry_topic'
require 'openc3/topics/command_topic'
require 'openc3/topics/command_decom_topic'
require 'openc3/topics/interface_topic'
require 'openc3/topics/router_topic'
require 'openc3/interfaces/interface'
require 'openc3/packets/structure'

begin
  require 'openc3-enterprise/models/critical_cmd_model'
rescue LoadError
  # LoadError expected in COSMOS Core
end

module OpenC3
  class InterfaceCmdHandlerThread
    # What an ontology command's record shares with the one of the native command it was sent as.
    # The rest belongs to one of them, such as the keys an accessor adds.
    SHARED_EXTRA_KEYS = %w(metadata username interface_name queue_username approver cmd_success cmd_reason).freeze

    include InterfaceDecomCommon

    def initialize(interface, tlm, logger: nil, metric: nil, lag_monitor: nil, db_shard: 0, scope:)
      @interface = interface
      @tlm = tlm
      @scope = scope
      @db_shard = db_shard.to_i
      scope_model = ScopeModel.get_model(name: @scope)
      if scope_model
        @critical_commanding = scope_model.critical_commanding
      else
        @critical_commanding = 'OFF'
      end
      @logger = logger
      @logger = Logger unless @logger
      @metric = metric
      @lag_monitor = lag_monitor || TopicLagMonitor.new(name: "#{@scope}__INTERFACE__#{@interface.name}", logger: @logger, metric: @metric)
      @count = 0
      @directive_count = 0
      @metric.set(name: 'interface_directive_total', value: @directive_count, type: 'counter') if @metric
      @metric.set(name: 'interface_cmd_total', value: @count, type: 'counter') if @metric
    end

    def start
      @thread = Thread.new do
        run()
      rescue Exception => e
        @logger.error "#{@interface.name}: Command handler thread died: #{e.formatted}"
        raise e
      end
      ThreadManager.instance.register(@thread, stop_object: self)
    end

    def stop()
      OpenC3.kill_thread(self, @thread)
    end

    def graceful_kill
      InterfaceTopic.shutdown(@interface, scope: @scope)
      sleep(0.001) # Allow other threads to run
    end

    def run
      InterfaceTopic.receive_commands(@interface, scope: @scope, db_shard: @db_shard) do |topic, msg_id, msg_hash, _redis|
        OpenC3.with_context(msg_hash) do
          release_critical = false
          critical_model = nil
          @lag_monitor.record(topic, msg_id, metric_name: 'interface_topic_delta_seconds', help: 'Delta time between data written to stream and interface cmd start')

          if topic == "OPENC3__SYSTEM__EVENTS"
            msg = JSON.parse(msg_hash['event'])
            if msg['type'] == 'scope'
              if msg['name'] == @scope
                @critical_commanding = msg['critical_commanding']
              end
            end
            next 'SUCCESS'
          end

          # Check for a raw write to the interface
          if topic =~ /CMD}INTERFACE/
            @directive_count += 1
            @metric.set(name: 'interface_directive_total', value: @directive_count, type: 'counter') if @metric
            if msg_hash['shutdown']
              @logger.info "#{@interface.name}: Shutdown requested"
              InterfaceTopic.clear_topics(InterfaceTopic.topics(@interface, scope: @scope), non_target_db_shard: @db_shard)
              return
            end
            if msg_hash['connect']
              @logger.info "#{@interface.name}: Connect requested"
              params = []
              if msg_hash['params']
                begin
                  params = JSON.parse(msg_hash['params'], allow_nan: true, create_additions: true)
                rescue => e
                  # Reject malformed params rather than killing the handler thread
                  @logger.error "#{@interface.name}: Invalid connect params: #{e.message}"
                  next e.message
                end
              end
              @interface = @tlm.attempting(*params)
              next 'SUCCESS'
            end
            if msg_hash['disconnect']
              @logger.info "#{@interface.name}: Disconnect requested"
              @tlm.disconnect(false)
              next 'SUCCESS'
            end
            if msg_hash['raw']
              if @interface.connected?
                begin
                  @logger.info "#{@interface.name}: Write raw"
                  # A raw interface write results in an UNKNOWN packet
                  command = System.commands.packet('UNKNOWN', 'UNKNOWN')
                  command.received_count = TargetModel.increment_command_count('UNKNOWN', 'UNKNOWN', 1, scope: @scope)
                  command = command.clone
                  command.buffer = msg_hash['raw']
                  command.received_time = Time.now
                  CommandTopic.write_packet(command, scope: @scope)
                  @logger.info("write_raw sent #{msg_hash['raw'].length} bytes to #{@interface.name}", scope: @scope)
                  @interface.write_raw(msg_hash['raw'])
                rescue => e
                  @logger.error "#{@interface.name}: write_raw: #{e.formatted}"
                  next e.message
                end
                next 'SUCCESS'
              else
                next "Interface not connected: #{@interface.name}"
              end
            end
            if msg_hash.key?('log_stream')
              if msg_hash['log_stream'] == 'true'
                @logger.info "#{@interface.name}: Enable stream logging"
                @interface.start_raw_logging
              else
                @logger.info "#{@interface.name}: Disable stream logging"
                @interface.stop_raw_logging
              end
              next 'SUCCESS'
            end
            if msg_hash.key?('interface_cmd')
              begin
                params = JSON.parse(msg_hash['interface_cmd'], allow_nan: true, create_additions: true)
                @logger.info "#{@interface.name}: interface_cmd: #{params['cmd_name']} #{params['cmd_params'].join(' ')}"
                @interface.interface_cmd(params['cmd_name'], *params['cmd_params'])
                InterfaceStatusModel.set(@interface.as_json(), queued: true, scope: @scope)
              rescue => e
                @logger.error "#{@interface.name}: interface_cmd: #{e.formatted}"
                next e.message
              end
              next 'SUCCESS'
            end
            if msg_hash.key?('protocol_cmd')
              begin
                params = JSON.parse(msg_hash['protocol_cmd'], allow_nan: true, create_additions: true)
                @logger.info "#{@interface.name}: protocol_cmd: #{params['cmd_name']} #{params['cmd_params'].join(' ')} read_write: #{params['read_write']} index: #{params['index']}"
                @interface.protocol_cmd(params['cmd_name'], *params['cmd_params'], read_write: params['read_write'], index: params['index'])
                InterfaceStatusModel.set(@interface.as_json(), queued: true, scope: @scope)
              rescue => e
                @logger.error "#{@interface.name}: protocol_cmd: #{e.formatted}"
                next e.message
              end
              next 'SUCCESS'
            end
            if msg_hash.key?('inject_tlm')
              begin
                handle_inject_tlm(msg_hash['inject_tlm'])
              rescue => e
                @logger.error "#{@interface.name}: inject_tlm: #{e.formatted}"
                next e.message
              end
              next 'SUCCESS'
            end
            if msg_hash.key?('release_critical')
              # Note: intentional fall through below this point
              critical_model = CriticalCmdModel.get_model(name: msg_hash['release_critical'], scope: @scope)
              if critical_model
                # Claim the release so the command is sent at most once. Refuses a
                # duplicate release message and one whose approval was undone.
                # Nothing reads the ack for a release so log why it was refused.
                begin
                  claimed = critical_model.claim_release
                rescue => e
                  message = "Critical command '#{msg_hash['release_critical']}' not released: #{e.message}"
                  @logger.error("#{@interface.name}: #{message}", scope: @scope)
                  next message
                end
                unless claimed
                  if critical_model.released
                    # A duplicate release message, the command was already sent
                    message = "Critical command '#{msg_hash['release_critical']}' not released: already released"
                    @logger.warn("#{@interface.name}: #{message}", scope: @scope)
                  else
                    # An approved command that won't be sent, e.g. its approval was undone
                    message = "Critical command '#{msg_hash['release_critical']}' not released: #{critical_model.status}"
                    @logger.error("#{@interface.name}: #{message}", scope: @scope)
                  end
                  next message
                end
                msg_hash = critical_model.cmd_hash
                release_critical = true
              else
                next "Critical command '#{msg_hash['release_critical']}' not found (interface command processing)"
              end
            end
            if msg_hash.key?('target_control')
              begin
                params = JSON.parse(msg_hash['target_control'], allow_nan: true, create_additions: true)
                target_name = params['target_name']
                cmd_only = params['cmd_only']
                tlm_only = params['tlm_only']
                action = params['action']
                if action == 'disable'
                  @interface.cmd_target_enabled[target_name] = false unless tlm_only
                  @interface.tlm_target_enabled[target_name] = false unless cmd_only
                  @logger.info "#{@interface.name}: target_disable: #{target_name} cmd_only:#{cmd_only} tlm_only:#{tlm_only}"
                else # enable
                  @interface.cmd_target_enabled[target_name] = true unless tlm_only
                  @interface.tlm_target_enabled[target_name] = true unless cmd_only
                  @logger.info "#{@interface.name}: target_enable: #{target_name} cmd_only:#{cmd_only} tlm_only:#{tlm_only}"
                end
              rescue => e
                @logger.error "#{@interface.name}: target_control: #{e.formatted}"
                next e.message
              end
              next 'SUCCESS'
            end
            if msg_hash.key?('interface_details')
              begin
                next @interface.details.as_json.to_json(allow_nan: true)
              rescue => e
                @logger.error "#{@interface.name}: interface_details: #{e.formatted}"
                next e.message
              end
            end
          end

          target_name = msg_hash['target_name']
          if target_name and not @interface.cmd_target_enabled[target_name]
            # A released critical command was already acked as pending so it must get a result
            next "Target #{target_name} is disabled" if release_critical
            next nil # Return and don't ack given target_name if disabled
          end

          cmd_name = msg_hash['cmd_name']
          manual = ConfigParser.handle_true_false(msg_hash['manual'], default: false)
          cmd_params = nil
          range_check = true
          raw = false
          cmd_buffer = nil
          hazardous_check = nil
          if msg_hash['cmd_params']
            begin
              cmd_params = JSON.parse(msg_hash['cmd_params'], allow_nan: true, create_additions: true)
            rescue => e
              @logger.error "#{@interface.name}: Invalid cmd_params: #{e.message}"
              next "Invalid cmd_params: #{e.message}"
            end
            range_check = ConfigParser.handle_true_false(msg_hash['range_check'], default: true)
            raw = ConfigParser.handle_true_false(msg_hash['raw'], default: false)
            hazardous_check = ConfigParser.handle_true_false(msg_hash['hazardous_check'], default: true)
          elsif msg_hash['cmd_buffer']
            cmd_buffer = msg_hash['cmd_buffer']
          end

          ontology_command = nil
          begin
            begin
              if cmd_params
                command = System.commands.build_cmd(target_name, cmd_name, cmd_params, range_check, raw)
                native_command = System.commands.native_cmd(command, range_check)
                unless native_command.equal?(command)
                  # Everything below applies to the native command, so an ontology can't be
                  # used to avoid its checks
                  ontology_command = command
                  command = native_command
                end
              elsif cmd_buffer
                if target_name
                  command = System.commands.identify(cmd_buffer, [target_name])
                else
                  command = System.commands.identify(cmd_buffer, @interface.cmd_target_names)
                end
                unless command
                  command = System.commands.packet('UNKNOWN', 'UNKNOWN').clone
                  command.buffer = cmd_buffer
                end
              else
                raise "Invalid command received:\n #{msg_hash}"
              end

              # An unidentified buffer is sent as UNKNOWN on behalf of the target it was sent to
              enabled_target_name = command.target_name
              enabled_target_name = target_name if enabled_target_name == 'UNKNOWN' and target_name
              unless @interface.cmd_target_enabled[enabled_target_name]
                next "Target #{command.target_name} is disabled" if release_critical

                next nil # Don't ack disabled targets
              end
            rescue RangeError, ArgumentError => e
              # A command parameter that is out of range, can't be written, or
              # is required but not given is a user error, not a bug, so only
              # log the message and not the full stack trace
              @logger.error "#{@interface.name}: #{e.message}"
              next e.message
            rescue => e
              @logger.error "#{@interface.name}: #{msg_hash}"
              @logger.error "#{@interface.name}: #{e.formatted}"
              next e.message
            end

            command.extra ||= {}
            if msg_hash['extra']
              # Caller metadata lives under its own key so it can't collide with keys
              # COSMOS sets (cmd_string, username, approver, ...) or that the packet's
              # accessor sets during build_cmd (e.g. HttpAccessor's HTTP_PATH,
              # HTTP_METHOD, HTTP_HEADERS, HTTP_QUERIES which HttpClientInterface
              # uses to build the outgoing request)
              command.extra['metadata'] = JSON.parse(msg_hash['extra'], allow_nan: true, create_additions: true)
            end
            cmd_string = msg_hash['cmd_string']
            command.extra['cmd_string'] = cmd_string
            if ontology_command
              # A command held for approval was stored with both in its cmd_string
              ontology_cmd_string = msg_hash['ontology_cmd_string'] || cmd_string
              native_cmd_string = System.commands.build_cmd_output_string(command.target_name, command.packet_name, command.given_values, false, command)
              cmd_string = "#{ontology_cmd_string} sent as #{native_cmd_string}"
              command.extra['cmd_string'] = native_cmd_string
              command.extra['ontology_cmd'] = ontology_command.packet_name
            end
            command.extra['username'] = msg_hash['username']
            command.extra['interface_name'] = @interface.name
            # Original author of a queued command (set when released from a queue)
            command.extra['queue_username'] = msg_hash['queue_username'] if msg_hash['queue_username']
            # Add approver info if this was a critical command that was approved
            if critical_model
              command.extra['approver'] = critical_model.approver
            end
            hazardous, hazardous_description = System.commands.cmd_pkt_hazardous?(command)
            if ontology_command
              sent_as = "Sent as #{native_cmd_string}"
              hazardous_description = hazardous_description.to_s.empty? ? sent_as : "#{hazardous_description} - #{sent_as}"
            end

            # Initial Are you sure? Hazardous check
            # Return back the error, description, and the formatted command
            # This allows the error handler to simply re-send the command
            next "HazardousError\n#{hazardous_description}\n#{cmd_string}" if hazardous_check and hazardous and not release_critical

            # Check for Critical Command
            if @critical_commanding and @critical_commanding != 'OFF' and not release_critical
              restricted = command.restricted
              # Command Sender treats any command as hazardous when range checks are
              # ignored or parameter conversions are disabled, so require approval
              # for those manual commands too. Scripts that send this way aren't held.
              mode_hazardous = manual && (!range_check || raw)
              if hazardous or mode_hazardous or restricted or (@critical_commanding == 'ALL' and manual)
                cmd_type = 'NORMAL'
                if hazardous or mode_hazardous
                  cmd_type = 'HAZARDOUS'
                elsif restricted
                  cmd_type = 'RESTRICTED'
                end
                # Approvers have to see the command which will be sent
                msg_hash = msg_hash.merge('cmd_string' => cmd_string, 'ontology_cmd_string' => ontology_cmd_string) if ontology_command
                model = CriticalCmdModel.new(name: SecureRandom.uuid, type: cmd_type, interface_name: @interface.name, username: msg_hash['username'], cmd_hash: msg_hash, scope: @scope)
                model.create
                @logger.info("Critical Cmd Pending: #{cmd_string}", user: msg_hash['username'], scope: @scope)
                next ["CriticalCmdError", model.name, (cmd_string if ontology_command)].compact.join("\n")
              end
            end

            # Count the command only once it's going to the interface. A command
            # returned for hazardous confirmation or held for critical approval
            # isn't counted until it's resent or released.
            orig_command = System.commands.packet(command.target_name, command.packet_name)
            orig_command.received_count = TargetModel.increment_command_count(command.target_name, command.packet_name, 1, scope: @scope)
            command.received_count = orig_command.received_count
            command.received_time = Time.now

            validate = ConfigParser.handle_true_false(msg_hash['validate'], default: true)
            begin
              if @interface.connected?
                result = true
                reason = nil
                if command.validator and validate
                  begin
                    result, reason = command.validator.pre_check(command)
                  rescue => e
                    result = false
                    reason = e.message
                  end
                  # Explicitly check for false to allow nil to represent unknown
                  if result == false
                    message = "pre_check returned false for #{cmd_string} due to #{reason}"
                    raise WriteRejectError.new(message)
                  end
                end

                @count += 1
                @metric.set(name: 'interface_cmd_total', value: @count, type: 'counter') if @metric

                log_message = ConfigParser.handle_true_false(msg_hash['log_message'], default: true)
                if log_message
                  @logger.info(cmd_string, user: msg_hash['username'], scope: @scope)
                end

                @interface.write(command)

                command.obfuscate

                if command.validator and validate
                  begin
                    result, reason = command.validator.post_check(command)
                  rescue => e
                    result = false
                    reason = e.message
                  end
                  command.extra['cmd_success'] = result
                  command.extra['cmd_reason'] = reason if reason
                end

                CommandDecomTopic.write_packet(command, scope: @scope)
                CommandTopic.write_packet(command, scope: @scope)
                record_ontology_command(ontology_command, command, ontology_cmd_string) if ontology_command
                InterfaceStatusModel.set(@interface.as_json(), queued: true, scope: @scope)

                # Explicitly check for false to allow nil to represent unknown
                if result == false
                  message = "post_check returned false for #{cmd_string} due to #{reason}"
                  raise WriteRejectError.new(message)
                end
                next 'SUCCESS'
              else
                next "Interface not connected: #{@interface.name}"
              end
            rescue WriteRejectError => e
              next e.message
            rescue => e
              @logger.error "#{@interface.name}: #{e.formatted}"
              next e.message
            end
          rescue => e
            @logger.error "#{@interface.name}: #{e.formatted}"
            next e.message
          end
        end
      end
    end

    # Only written to the decom topic, because this command itself wasn't sent to the target
    def record_ontology_command(ontology_command, command, cmd_string)
      ontology_command.received_count = TargetModel.increment_command_count(ontology_command.target_name, ontology_command.packet_name, 1, scope: @scope)
      ontology_command.received_time = command.received_time
      ontology_command.extra = command.extra.slice(*SHARED_EXTRA_KEYS).merge('cmd_string' => cmd_string, 'native_cmd' => command.packet_name)
      ontology_command.obfuscate
      CommandDecomTopic.write_packet(ontology_command, scope: @scope)
    end
  end

  class RouterTlmHandlerThread
    def initialize(router, tlm, logger: nil, metric: nil, lag_monitor: nil, db_shard: 0, scope:)
      @router = router
      @tlm = tlm
      @scope = scope
      @db_shard = db_shard.to_i
      @logger = logger
      @logger = Logger unless @logger
      @metric = metric
      @lag_monitor = lag_monitor || TopicLagMonitor.new(name: "#{@scope}__ROUTER__#{@router.name}", logger: @logger, metric: @metric)
      @count = 0
      @directive_count = 0
      @metric.set(name: 'router_directive_total', value: @directive_count, type: 'counter') if @metric
      @metric.set(name: 'router_tlm_total', value: @count, type: 'counter') if @metric
    end

    def start
      @thread = Thread.new do
        run()
      rescue Exception => e
        @logger.error "#{@router.name}: Telemetry handler thread died: #{e.formatted}"
        raise e
      end
      ThreadManager.instance.register(@thread, stop_object: self)
    end

    def stop
      OpenC3.kill_thread(self, @thread)
    end

    def graceful_kill
      RouterTopic.shutdown(@router, scope: @scope)
      sleep(0.001) # Allow other threads to run
    end

    def run
      RouterTopic.receive_telemetry(@router, scope: @scope, db_shard: @db_shard) do |topic, msg_id, msg_hash, _redis|
        @lag_monitor.record(topic, msg_id, metric_name: 'router_topic_delta_seconds', help: 'Delta time between data written to stream and router tlm start')

        # Check for commands to the router itself
        if /CMD}ROUTER/.match?(topic)
          @directive_count += 1
          @metric.set(name: 'router_directive_total', value: @directive_count, type: 'counter') if @metric

          if msg_hash['shutdown']
            @logger.info "#{@router.name}: Shutdown requested"
            # Only clear the router's own command topic. Its targets' TELEMETRY
            # topics are still being read by the log and decom microservices.
            RouterTopic.clear_topics([topic], db_shard: @db_shard)
            return
          end
          if msg_hash['connect']
            @logger.info "#{@router.name}: Connect requested"
            params = []
            if msg_hash['params']
              begin
                params = JSON.parse(msg_hash['params'], allow_nan: true, create_additions: true)
              rescue => e
                # Reject malformed params rather than killing the handler thread
                @logger.error "#{@router.name}: Invalid connect params: #{e.message}"
                next e.message
              end
            end
            @router = @tlm.attempting(*params)
            next 'SUCCESS'
          end
          if msg_hash['disconnect']
            @logger.info "#{@router.name}: Disconnect requested"
            @tlm.disconnect(false)
            next 'SUCCESS'
          end
          if msg_hash.key?('log_stream')
            if msg_hash['log_stream'] == 'true'
              @logger.info "#{@router.name}: Enable stream logging"
              @router.start_raw_logging
            else
              @logger.info "#{@router.name}: Disable stream logging"
              @router.stop_raw_logging
            end
            next 'SUCCESS'
          end
          if msg_hash.key?('router_cmd')
            params = JSON.parse(msg_hash['router_cmd'], allow_nan: true, create_additions: true)
            begin
              @logger.info "#{@router.name}: router_cmd: #{params['cmd_name']} #{params['cmd_params'].join(' ')}"
              @router.interface_cmd(params['cmd_name'], *params['cmd_params'])
              RouterStatusModel.set(@router.as_json(), queued: true, scope: @scope)
            rescue => e
              @logger.error "#{@router.name}: router_cmd: #{e.formatted}"
              next e.message
            end
            next 'SUCCESS'
          end
          if msg_hash.key?('protocol_cmd')
            params = JSON.parse(msg_hash['protocol_cmd'], allow_nan: true, create_additions: true)
            begin
              @logger.info "#{@router.name}: protocol_cmd: #{params['cmd_name']} #{params['cmd_params'].join(' ')} read_write: #{params['read_write']} index: #{params['index']}"
              @router.protocol_cmd(params['cmd_name'], *params['cmd_params'], read_write: params['read_write'], index: params['index'])
              RouterStatusModel.set(@router.as_json(), queued: true, scope: @scope)
            rescue => e
              @logger.error "#{@router.name}: protocol_cmd: #{e.formatted}"
              next e.message
            end
            next 'SUCCESS'
          end
          if msg_hash.key?('target_control')
            begin
              params = JSON.parse(msg_hash['target_control'], allow_nan: true, create_additions: true)
              target_name = params['target_name']
              cmd_only = params['cmd_only']
              tlm_only = params['tlm_only']
              action = params['action']
              if action == 'disable'
                @router.cmd_target_enabled[target_name] = false unless tlm_only
                @router.tlm_target_enabled[target_name] = false unless cmd_only
                @logger.info "#{@router.name}: target_disable: #{target_name} cmd_only:#{cmd_only} tlm_only:#{tlm_only}"
              else # enable
                @router.cmd_target_enabled[target_name] = true unless tlm_only
                @router.tlm_target_enabled[target_name] = true unless cmd_only
                @logger.info "#{@router.name}: target_enable: #{target_name} cmd_only:#{cmd_only} tlm_only:#{tlm_only}"
              end
            rescue => e
              @logger.error "#{@router.name}: target_control: #{e.formatted}"
              next e.message
            end
            next 'SUCCESS'
          end
          if msg_hash.key?('router_details')
            begin
              next @router.details.as_json.to_json(allow_nan: true)
            rescue => e
              @logger.error "#{@router.name}: router_details: #{e.formatted}"
              next e.message
            end
          end
          next 'SUCCESS'
        end

        if @router.connected?
          @count += 1
          @metric.set(name: 'router_tlm_total', value: @count, type: 'counter') if @metric

          target_name = msg_hash["target_name"]
          packet_name = msg_hash["packet_name"]

          if @router.tlm_target_enabled[target_name]
            packet = System.telemetry.packet(target_name, packet_name)
            packet.stored = ConfigParser.handle_true_false(msg_hash["stored"])
            packet.received_time = Time.from_nsec_from_epoch(msg_hash["time"].to_i)
            packet.received_count = msg_hash["received_count"].to_i

            begin
              # Setting the buffer raises if the packet definition rejects it
              packet.buffer = msg_hash["buffer"]
              @router.write(packet)
              RouterStatusModel.set(@router.as_json(), queued: true, scope: @scope)
              next 'SUCCESS'
            rescue => e
              @logger.error "#{@router.name}: #{e.formatted}"
              next e.message
            end
          end
        else
          next nil # Don't ack disabled targets
        end
      end
    end
  end

  class InterfaceMicroservice < Microservice
    UNKNOWN_BYTES_TO_PRINT = 16
    DEFAULT_UPDATE_INTERVAL = 0.1 # seconds
    # Most distinct unmapped target / packet names to remember warning about
    UNMAPPED_TLM_WARNED_MAX = 1000

    # Interfaces never use descriptions so don't keep them in memory
    def load_descriptions?
      false
    end

    def initialize(name)
      @mutex = Mutex.new
      super(name)

      @interface_or_router = self.class.name.to_s.split("Microservice")[0].upcase.split("::")[-1]
      if @interface_or_router == 'INTERFACE'
        @metric.set(name: 'interface_tlm_total', value: @count, type: 'counter')
      else
        @metric.set(name: 'router_cmd_total', value: @count, type: 'counter')
      end

      interface_name = name.split("__")[2]
      if @interface_or_router == 'INTERFACE'
        @interface = InterfaceModel.get_model(name: interface_name, scope: @scope).build
      else
        @interface = RouterModel.get_model(name: interface_name, scope: @scope).build
      end
      @interface.name = interface_name
      # Map the interface to the interface's targets
      @interface.target_names.each do |target_name|
        target = System.targets[target_name]
        target.interface = @interface
      end
      TargetModel.init_tlm_packet_counts(@interface.tlm_target_names, scope: @scope)
      if @interface.connect_on_startup
        @interface.state = 'ATTEMPTING'
      else
        @interface.state = 'DISCONNECTED'
      end
      if @interface_or_router == 'INTERFACE'
        InterfaceStatusModel.set(@interface.as_json(), scope: @scope)
      else
        RouterStatusModel.set(@interface.as_json(), scope: @scope)
      end

      # Insertion ordered so the oldest key can be evicted (see handle_packet)
      @unmapped_tlm_warned = {}
      # Queue Redis writes by default and flush them every update_interval seconds
      update_interval = DEFAULT_UPDATE_INTERVAL
      @interface.options.each do |option_name, option_values|
        # OPTIMIZE_THROUGHPUT was changed to UPDATE_INTERVAL to better represent the setting
        if option_name.upcase == 'UPDATE_INTERVAL' or option_name.upcase == 'OPTIMIZE_THROUGHPUT'
          update_interval = option_values[0].to_f
        end
        if option_name.upcase == 'SYNC_PACKET_COUNT_DELAY_SECONDS'
          TargetModel.sync_packet_count_delay_seconds = option_values[0].to_f
        end
      end
      # An UPDATE_INTERVAL of 0 (or less) disables queuing and writes directly to Redis
      @queued = update_interval > 0.0
      if @queued
        # Apply to every db_shard since writes are routed to the shard of each target
        EphemeralStoreQueued.set_update_interval_all_shards(update_interval)
        StoreQueued.set_update_interval_all_shards(update_interval)
      end

      @interface_thread_sleeper = Sleeper.new
      @cancel_thread = false
      @connection_failed_messages = []
      @connection_lost_messages = []
      @packet_error_classes = []
      if @interface_or_router == 'INTERFACE'
        @handler_thread = InterfaceCmdHandlerThread.new(@interface, self, logger: @logger, metric: @metric, lag_monitor: topic_lag_monitor, db_shard: @db_shard, scope: @scope)
      else
        @handler_thread = RouterTlmHandlerThread.new(@interface, self, logger: @logger, metric: @metric, lag_monitor: topic_lag_monitor, db_shard: @db_shard, scope: @scope)
      end
      @handler_thread.start
    end

    # Called to connect the interface/router. It takes optional parameters to
    # rebuilt the interface/router. Once we set the state to 'ATTEMPTING' the
    # run method handles the actual connection.
    # Connecting an interface/router which is already CONNECTED is a no-op.
    # Without this the existing (working) connection would be torn down and
    # rebuilt which can take up to the read_timeout to detect. Callers who want
    # to force a reconnect should disconnect first or pass new parameters.
    def attempting(*params)
      if params.empty? and @interface.state == 'CONNECTED' and @interface.connected?
        @logger.info "#{@interface.name}: Connect ignored, already connected"
        return @interface
      end

      # A user requested (re)connect starts fresh so backtraces are logged again
      clear_connection_messages()
      attempt_connection(*params)
    end

    # Forget which errors have already had their backtrace logged
    def clear_connection_messages
      @connection_failed_messages.clear
      @connection_lost_messages.clear
    end

    # Sets the state to 'ATTEMPTING', first rebuilding the interface/router if
    # parameters are given, so the run method performs the actual connection.
    # Unlike attempting() this always transitions. The reconnect path in
    # disconnect() requires that, since @interface.disconnect may have raised or
    # left connected? true, which would make attempting() ignore the request and
    # leave the interface stuck in 'CONNECTED' with no way back to a connection.
    def attempt_connection(*params)
      unless params.empty?
        @interface.disconnect()
        # Build New Interface, this can fail if passed bad parameters
        new_interface = @interface.class.new(*params)
        @interface.copy_to(new_interface)

        # Replace interface for targets
        @interface.target_names.each do |target_name|
          target = System.targets[target_name]
          target.interface = new_interface
        end
        @interface = new_interface

        # Update the model
        if @interface_or_router == 'INTERFACE'
          interface_model = InterfaceModel.get(name: @interface.name, scope: @scope)
          # config_params[0] is the filename so set the rest
          interface_model['config_params'][1..-1] = *params
          InterfaceModel.set(interface_model, scope: @scope)
        else
          router_model = RouterModel.get(name: @interface.name, scope: @scope)
          # config_params[0] is the filename so set the rest
          router_model['config_params'][1..-1] = *params
          RouterModel.set(router_model, scope: @scope)
        end
      end

      @interface.state = 'ATTEMPTING'
      if @interface_or_router == 'INTERFACE'
        InterfaceStatusModel.set(@interface.as_json(), queued: true, scope: @scope)
      else
        RouterStatusModel.set(@interface.as_json(), queued: true, scope: @scope)
      end
      @interface # Return the interface/router since we may have recreated it
    # Need to rescue Exception so we cover LoadError
    rescue Exception => e
      @logger.error("Attempting connection #{@interface.connection_string} failed due to #{e.message}")
      if SignalException === e
        @logger.info "#{@interface.name}: Closing from signal"
        @cancel_thread = true
      end
      @interface # Return the original interface/router in case of error
    end

    def run
      begin
        if @interface.read_allowed?
          @logger.info "#{@interface.name}: Starting packet reading"
        else
          @logger.info "#{@interface.name}: Starting connection maintenance"
        end
        while true
          break if @cancel_thread

          case @interface.state
          when 'DISCONNECTED'
            # Just wait to see if we should connect later
            @interface_thread_sleeper.sleep(1)
          when 'ATTEMPTING'
            begin
              @mutex.synchronize do
                # We need to make sure connect is not called after stop() has been called
                connect() unless @cancel_thread
              end
            rescue Exception => e
              handle_connection_failed(@interface.connection_string, e)
              break if @cancel_thread
            end
          when 'CONNECTED'
            if @interface.read_allowed?
              begin
                packet = @interface.read
                if packet
                  # A packet that can't be processed is dropped. Only a failed read
                  # means the connection was lost.
                  if process_packet(packet)
                    @count += 1
                    if @interface_or_router == 'INTERFACE'
                      @metric.set(name: 'interface_tlm_total', value: @count, type: 'counter')
                    else
                      @metric.set(name: 'router_cmd_total', value: @count, type: 'counter')
                    end
                  end
                  set_read_queue_bytes_metric()
                else
                  @logger.info "#{@interface.name}: Internal disconnect requested (returned nil)"
                  handle_connection_lost()
                  break if @cancel_thread
                end
              rescue VariableBitSizeError => e
                # The interface set the buffer of a packet whose definition rejects
                # it (MQTT topics and CmdResponseProtocol responses do this while
                # reading). Drop the packet and keep the connection.
                handle_packet_error(nil, e)
              rescue Exception => e
                handle_connection_lost(e)
                break if @cancel_thread
              end
            else
              @interface_thread_sleeper.sleep(1)
              handle_connection_lost() if !@interface.connected?
            end
          end
        end
      rescue Exception => e
        unless SystemExit === e or SignalException === e
          @logger.error "#{@interface.name}: Packet reading thread died: #{e.formatted}"
          OpenC3.handle_fatal_exception(e)
        end
        # Try to do clean disconnect because we're going down
        disconnect(false)
      end
      unless @cancel_thread
        if @interface_or_router == 'INTERFACE'
          InterfaceStatusModel.set(@interface.as_json(), queued: true, scope: @scope)
        else
          RouterStatusModel.set(@interface.as_json(), queued: true, scope: @scope)
        end
      end
      @logger.info "#{@interface.name}: Stopped packet reading"
    end

    # Report the bytes buffered on the read queue. Called after each packet and
    # after a disconnect (which discards the queue) so the gauge doesn't stay
    # stuck at its last value while no packets are flowing.
    def set_read_queue_bytes_metric
      if @interface_or_router == 'INTERFACE'
        @metric.set(name: 'interface_read_queue_bytes', value: @interface.read_queue_bytes, type: 'gauge',
                    unit: 'bytes', help: 'Bytes buffered on the interface read queue waiting to be processed')
      else
        @metric.set(name: 'router_read_queue_bytes', value: @interface.read_queue_bytes, type: 'gauge',
                    unit: 'bytes', help: 'Bytes buffered on the router read queue waiting to be processed')
      end
    end

    # Handle a packet read from the interface, dropping it if it can't be processed
    #
    # @param packet [Packet] The packet read from the interface
    # @return [Boolean] Whether the packet was handled
    def process_packet(packet)
      handle_packet(packet)
      true
    rescue StandardError => e
      handle_packet_error(packet, e)
      false
    end

    # Log a packet that couldn't be processed. The backtrace is logged the
    # first time each error class is seen on a connection so a stream of bad
    # packets doesn't flood the log with them.
    #
    # @param packet [Packet|nil] The packet that couldn't be processed, or nil
    #   if the interface raised the error while reading it
    # @param err [StandardError] The error raised while processing it
    def handle_packet_error(packet, err)
      @error = err
      if packet
        buffer = packet.buffer(false)
        prefix = buffer[0, UNKNOWN_BYTES_TO_PRINT].each_byte.map { |byte| sprintf("%02X", byte) }.join()
        @logger.error "#{@interface.name}: Dropping packet of #{buffer.length} bytes starting with: #{prefix} due to #{err.formatted(false, false)}"
      else
        @logger.error "#{@interface.name}: Dropping packet due to #{err.formatted(false, false)}"
      end
      unless @packet_error_classes.include?(err.class)
        @logger.error "#{@interface.name}: #{err.formatted}"
        @packet_error_classes << err.class
      end
    end

    def handle_packet(packet)
      # Skip status update if stop() has been called to avoid re-creating the status model
      InterfaceStatusModel.set(@interface.as_json(), queued: true, scope: @scope) unless @cancel_thread
      packet.received_time = Time.now.sys unless packet.received_time

      if packet.identified?
        unless @interface.tlm_target_names.include?(packet.target_name)
          # Trust the identity but drop it because the target isn't mapped to this interface
          key = "#{packet.target_name} #{packet.packet_name}"
          unless @unmapped_tlm_warned.key?(key)
            # The names come from the wire so bound how many are remembered.
            # Evict the oldest rather than stop adding so every new name still warns.
            @unmapped_tlm_warned.delete(@unmapped_tlm_warned.first[0]) if @unmapped_tlm_warned.length >= UNMAPPED_TLM_WARNED_MAX
            @unmapped_tlm_warned[key] = true
            @logger.warn "#{@interface.name}: Dropping telemetry for unmapped target: #{key}"
          end
          return
        end
        unless known_tlm_packet?(packet)
          # Packet identified but we don't know about it
          # Clear packet_name and target_name and try to identify
          @logger.warn "#{@interface.name}: Received unknown identified telemetry: #{packet.target_name} #{packet.packet_name}"
          packet.target_name = nil
          packet.packet_name = nil
        end
      end

      if packet.stored
        # Stored telemetry does not update the current value table
        identified_packet = System.telemetry.identify_and_define_packet(packet, @interface.tlm_target_names)
      else
        # Identify and update packet
        if packet.identified?
          # Preidentifed packet - place it into the current value table
          identified_packet = System.telemetry.update!(packet.target_name,
                                                       packet.packet_name,
                                                       packet.buffer)
        else
          # Packet needs to be identified
          identified_packet = System.telemetry.identify!(packet.buffer,
                                                         @interface.tlm_target_names)
        end
      end

      if identified_packet
        identified_packet.received_time = packet.received_time
        identified_packet.stored = packet.stored
        identified_packet.extra = packet.extra
        packet = identified_packet
      else
        if packet.stored
          # Stored telemetry does not update the current value table
          unknown_packet = System.telemetry.packet('UNKNOWN', 'UNKNOWN').clone
          unknown_packet.buffer = packet.buffer
        else
          unknown_packet = System.telemetry.update!('UNKNOWN', 'UNKNOWN', packet.buffer)
        end
        unknown_packet.received_time = packet.received_time
        unknown_packet.stored = packet.stored
        unknown_packet.extra = packet.extra
        packet = unknown_packet
        unless packet.stored
          json_hash = CvtModel.build_json_from_packet(packet)
          CvtModel.set(json_hash, target_name: packet.target_name, packet_name: packet.packet_name, queued: @queued, scope: @scope)
        end
        num_bytes_to_print = [UNKNOWN_BYTES_TO_PRINT, packet.length].min
        data = packet.buffer(false)[0..(num_bytes_to_print - 1)]
        prefix = data.each_byte.map { | byte | sprintf("%02X", byte) }.join()
        @logger.warn "#{@interface.name} #{packet.target_name} packet length: #{packet.length} starting with: #{prefix}"
      end

      # Write to stream
      if @interface.tlm_target_enabled[packet.target_name]
        TargetModel.sync_tlm_packet_counts(packet, @interface.tlm_target_names, scope: @scope)
        TelemetryTopic.write_packet(packet, queued: @queued, scope: @scope)
      end
    end

    # @return [Boolean] Whether a pre-identified packet names a defined packet
    def known_tlm_packet?(packet)
      System.telemetry.packet(packet.target_name, packet.packet_name)
      true
    rescue RuntimeError
      false
    end

    def handle_connection_failed(connection, connect_error)
      @error = connect_error
      @logger.error "#{@interface.name}: Connection #{connection} failed due to #{connect_error.formatted(false, false)}"
      case connect_error
      when SignalException
        @logger.info "#{@interface.name}: Closing from signal"
        @cancel_thread = true
      when Errno::ECONNREFUSED, Errno::ECONNRESET, Errno::ETIMEDOUT, Errno::ENOTSOCK, Errno::EHOSTUNREACH, IOError
        # Do not write an exception file for these extremely common cases
      else
        if RuntimeError === connect_error and (connect_error.message =~ /canceled/ or connect_error.message =~ /timeout/)
          # Do not write an exception file for these extremely common cases
        else
          # Only log the backtrace the first time we see each distinct error
          key = [connect_error.class, connect_error.message]
          unless @connection_failed_messages.include?(key)
            @logger.error "#{@interface.name}: #{connect_error.formatted}"
            @connection_failed_messages << key
          end
        end
      end
      disconnect() # Ensure we do a clean disconnect
    end

    def handle_connection_lost(err = nil, reconnect: true)
      if err
        @error = err
        @logger.info "#{@interface.name}: Connection Lost: #{err.formatted(false, false)}"
        case err
        when SignalException
          @logger.info "#{@interface.name}: Closing from signal"
          @cancel_thread = true
        when Errno::ECONNABORTED, Errno::ECONNRESET, Errno::ETIMEDOUT, Errno::EBADF, Errno::ENOTSOCK, IOError
          # Do not write an exception file for these extremely common cases
        else
          # Only log the backtrace the first time we see each distinct error
          key = [err.class, err.message]
          unless @connection_lost_messages.include?(key)
            @logger.error "#{@interface.name}: #{err.formatted}"
            @connection_lost_messages << key
          end
        end
      else
        @logger.info "#{@interface.name}: Connection Lost"
      end
      disconnect(reconnect) # Ensure we do a clean disconnect
    end

    def connect
      @logger.info "#{@interface.name}: Connect #{@interface.connection_string}"
      # Interface connect implementations typically overwrite their stream / socket
      # so cleanly close any existing connection rather than leaking it
      begin
        @interface.disconnect if @interface.connected?
      rescue => e
        @logger.error "Disconnect: #{@interface.name}: #{e.formatted}"
      end
      begin
        @interface.connect
        @interface.post_connect
      rescue Exception => e
        begin
          @interface.disconnect # Ensure disconnect is called at least once on a partial connect
        rescue Exception
          # We want to report any connect errors, not disconnect in this case
        end
        raise e
      end
      @interface.state = 'CONNECTED'
      # Log the backtrace of the first packet error of each class again on this connection
      @packet_error_classes = []
      if @interface_or_router == 'INTERFACE'
        InterfaceStatusModel.set(@interface.as_json(), queued: true, scope: @scope)
      else
        RouterStatusModel.set(@interface.as_json(), queued: true, scope: @scope)
      end
      @logger.info "#{@interface.name}: Connection Success"
    end

    def disconnect(allow_reconnect = true)
      reconnect = false

      # Two threads reach here for a single connection loss: the cmd handler
      # thread servicing a disconnect directive, and the run thread coming back
      # out of read (or out of the connection maintenance sleep). The redundant
      # check below and the state change that records the disconnect must be in
      # the same critical section, otherwise the second thread reads the state
      # before the first has updated it and disconnects the interface twice.
      @mutex.synchronize do
        # A disconnect has already been performed so there is nothing left to do
        return if @interface.state == 'DISCONNECTED' && !@interface.connected?

        # Call disconnect without consulting connected? so any resources the
        # interface is still holding are cleaned up. It takes an unknown amount
        # of time which is the other reason for the mutex.
        begin
          @interface.disconnect
        rescue => e
          @logger.error "Disconnect: #{@interface.name}: #{e.formatted}"
        end
        set_read_queue_bytes_metric() if @metric

        # If the interface is set to auto_reconnect then delay so the thread
        # can come back around and allow the interface a chance to reconnect.
        # Skip reconnect if stop() has been called to avoid re-creating the status model
        reconnect = allow_reconnect && @interface.auto_reconnect && @interface.state != 'DISCONNECTED' && !@cancel_thread
        if reconnect
          attempt_connection()
        else
          @interface.state = 'DISCONNECTED'
          unless @cancel_thread
            if @interface_or_router == 'INTERFACE'
              InterfaceStatusModel.set(@interface.as_json(), queued: true, scope: @scope)
            else
              RouterStatusModel.set(@interface.as_json(), queued: true, scope: @scope)
            end
          end
        end
      end

      # Sleep outside the mutex so stop() and connect() are not blocked for the
      # whole reconnect delay
      # @logger.debug "reconnect delay: #{@interface.reconnect_delay}"
      @interface_thread_sleeper.sleep(@interface.reconnect_delay) if reconnect && !@cancel_thread
    end

    # Disconnect from the interface and stop the thread
    def stop
      @logger.info "#{@interface ? @interface.name : @name}: stop requested"
      @mutex.synchronize do
        # Need to make sure that @cancel_thread is set and the interface disconnected within
        # mutex to ensure that connect() is not called when we want to stop()
        @cancel_thread = true
        @handler_thread.stop if @handler_thread
        @interface_thread_sleeper.cancel if @interface_thread_sleeper
        if @interface
          begin
            @interface.disconnect
          rescue => e
            # Still clean up the status and stream logs if disconnect fails
            @logger.error "#{@interface.name}: Disconnect failed during stop: #{e.formatted}"
          end
          if @interface_or_router == 'INTERFACE'
            valid_interface = InterfaceStatusModel.get_model(name: @interface.name, scope: @scope)
          else
            valid_interface = RouterStatusModel.get_model(name: @interface.name, scope: @scope)
          end
          valid_interface.destroy if valid_interface
        end
      end
    end

    def shutdown(_sig = nil)
      @logger.info "#{@interface ? @interface.name : @name}: shutdown requested"
      stop()
      if @interface and @interface.stream_log_pair
        threads = @interface.stream_log_pair.shutdown
        # Wait for all the logging threads to move files to buckets
        threads.flatten.compact.each do |thread|
          thread.join
        end
        @interface.stream_log_pair.cleanup
      end
      super()
    end

    def graceful_kill
      # Just to avoid warning
    end
  end
end

if __FILE__ == $0
  OpenC3::InterfaceMicroservice.run
  OpenC3::ThreadManager.instance.shutdown
  OpenC3::ThreadManager.instance.join
end
