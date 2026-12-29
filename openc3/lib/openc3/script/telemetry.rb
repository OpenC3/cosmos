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

require 'openc3/script/extract'
require 'openc3/utilities/ontology_roles'

module OpenC3
  module Script
    private

    # Get packets based on ID returned from subscribe_packet.
    # @param id [String] ID returned from subscribe_packets or last call to get_packets
    # @param block [Float] Time in seconds to wait for packets to be received
    # @param block_delay [Float] Time in seconds to sleep between polls
    # @param count [Integer] Maximum number of packets to return from EACH packet stream
    # @return [Array<String, Array<Hash>] Array of the ID and array of all packets found
    def get_packets(id, block: nil, block_delay: 0.1, count: 1000, scope: $openc3_scope, token: $openc3_token)
      start_time = Time.now
      end_time = start_time + block if block
      while true
        id, packets = $api_server.public_send(:get_packets, id, count: count, scope: scope, token: token)
        if block and Time.now < end_time and packets.empty?
          openc3_script_sleep(block_delay)
        else
          break
        end
      end
      OntologyRoles.add_names(packets, scope: scope) if packets
      return id, packets
    end

    # inject_tlm, set_tlm, override_tlm, and normalize_tlm are implemented here simply to add a puts
    # these methods modify the telemetry so the user should be notified in the Script Runner log messages

    def inject_tlm(target_name, packet_name, item_hash = nil, type: :CONVERTED, stored: false, received_time: nil, scope: $openc3_scope, token: $openc3_token)
      (target_name, packet_name), comment = OntologyRoles.resolve_call(:inject_tlm, [target_name, packet_name], scope: scope)
      message = "inject_tlm(\"#{target_name}\", \"#{packet_name}\", #{item_hash}, type: #{type}, stored: #{stored}"
      kwargs = { type: type, stored: stored, scope: scope, token: token }
      unless received_time.nil?
        message << ", received_time: #{received_time}"
        kwargs[:received_time] = received_time
      end
      puts "#{message})#{comment}"
      $api_server.method_missing(:inject_tlm, target_name, packet_name, item_hash, **kwargs)
    end

    def set_tlm(*args, type: :ALL, scope: $openc3_scope, token: $openc3_token)
      args, comment = OntologyRoles.resolve_call(:set_tlm, args, scope: scope)
      if args.length == 1
        puts "set_tlm(\"#{args.join('')}\", type: #{type})#{comment}"
      else
        puts "set_tlm(\"#{args.join('", "')}\", type: #{type})#{comment}"
      end
      $api_server.method_missing(:set_tlm, *args, type: type, scope: scope, token: token)
    end

    def override_tlm(*args, type: :ALL, scope: $openc3_scope, token: $openc3_token)
      args, comment = OntologyRoles.resolve_call(:override_tlm, args, scope: scope)
      if args.length == 1
        puts "override_tlm(\"#{args.join('')}\", type: #{type})#{comment}"
      else
        puts "override_tlm(\"#{args.join('", "')}\", type: #{type})#{comment}"
      end
      $api_server.method_missing(:override_tlm, *args, type: type, scope: scope, token: token)
    end

    def normalize_tlm(*args, type: :ALL, scope: $openc3_scope, token: $openc3_token)
      args, comment = OntologyRoles.resolve_call(:normalize_tlm, args, scope: scope)
      if args.length == 1
        puts "normalize_tlm(\"#{args.join('')}\", type: #{type})#{comment}"
      else
        puts "normalize_tlm(\"#{args.join('", "')}\", type: #{type})#{comment}"
      end
      $api_server.method_missing(:normalize_tlm, *args, type: type, scope: scope, token: token)
    end
  end
end
