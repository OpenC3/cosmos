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

module OpenC3
  # The roles a script declared with ontology_role(). A role is a virtual target
  # name starting with $, such as $BUS in "$BUS STATUS MEAS_VOLTAGE". It stands for
  # a target which implements an ontology, and for its ontology packets:
  # "PS POWER_SUPPLY_CH2_STATUS MEAS_VOLTAGE". Only clients know about roles, so
  # ServerProxy uses this to give the server real names.
  #
  # Dashboards do the same in openc3-js-common/src/utils/ontologyRoles.js.
  module OntologyRoles
    PREFIX = '$'
    # Names can't have __, which separates the parts of $BUS__STATUS__MEAS_VOLTAGE__RAW
    NAME_REGEX = /\A[A-Z](?:_?[A-Z0-9])*\z/
    # Script Runner sets this to say whether a person started the script
    INTERACTIVE_VARIABLE = 'OPENC3_SCRIPT_INTERACTIVE'

    # API methods which take "TGT PKT ..." as one text, or TGT, PKT, ... as arguments
    COMMAND_METHODS = %i[
      cmd cmd_no_range_check cmd_no_hazardous_check cmd_no_checks
      cmd_raw cmd_raw_no_range_check cmd_raw_no_hazardous_check cmd_raw_no_checks
      build_cmd build_command enable_cmd disable_cmd get_cmd get_command get_param get_parameter
      get_cmd_buffer get_cmd_hazardous get_cmd_value get_cmd_time get_cmd_cnt
    ].freeze
    TELEMETRY_METHODS = %i[
      tlm tlm_raw tlm_formatted tlm_with_units set_tlm inject_tlm override_tlm normalize_tlm
      get_tlm_buffer get_tlm_packet get_tlm get_telemetry get_item get_tlm_cnt get_packet_derived_items
    ].freeze
    # API methods which take [[TGT, PKT], ...]
    COMMAND_LIST_METHODS = %i[get_cmd_cnts].freeze
    TELEMETRY_LIST_METHODS = %i[subscribe_packets get_tlm_cnts].freeze
    # API methods which take ["TGT__PKT__ITEM__TYPE", ...]
    ITEM_LIST_METHODS = %i[get_tlm_values get_tlm_available].freeze
    # API methods which take a target without a packet, and which argument it is
    TARGET_METHODS = {
      get_target: 0, target_implements: 0, get_limits_groups: 0,
      get_all_cmds: 0, get_all_commands: 0, get_all_cmd_names: 0, get_all_command_names: 0,
      get_all_tlm: 0, get_all_telemetry: 0, get_all_tlm_names: 0, get_all_telemetry_names: 0,
      get_all_tlm_item_names: 0,
      map_target_to_interface: 0, unmap_target_from_interface: 0,
      interface_target_enable: 1, interface_target_disable: 1,
      map_target_to_router: 0, unmap_target_from_router: 0,
      router_target_enable: 1, router_target_disable: 1
    }.freeze
    # Alarms come from the target's own items. Limits on an ontology item would
    # report the same fault twice.
    LIMITS_METHODS = %i[
      limits_enabled? limits_enabled enable_limits disable_limits get_limits set_limits set_state_color
      enable_limits_group disable_limits_group get_overall_limits_state
    ].freeze
    # A hash because this is looked up for every API call
    NAMES_KIND = {
      command: COMMAND_METHODS, telemetry: TELEMETRY_METHODS,
      command_list: COMMAND_LIST_METHODS, telemetry_list: TELEMETRY_LIST_METHODS,
      item_list: ITEM_LIST_METHODS, target: TARGET_METHODS.keys, limits: LIMITS_METHODS
    }.flat_map { |kind, methods| methods.map { |method| [method, kind] } }.to_h.freeze
    # The server uses the names in these requests after the script is done
    REFUSED_ENDPOINTS = %r{\A/openc3-api/(?:screen|timeline|autonomic)(?:/|\z)}

    # @!attribute instance
    #   @return [Hash] The chosen entry of get_ontology_instances
    Role = Struct.new(:name, :ontology, :instance, :scope)

    @roles = {}
    @subscriptions = {}

    # Forget all the roles
    def self.clear
      @roles.clear
      @subscriptions.clear
    end

    # @return [Role, nil] The role with this name, which doesn't include the $
    def self.get(name)
      @roles[name]
    end

    # @param name [String] Name without the $
    # @param ontology [String] Ontology name
    # @param instance [Hash] The chosen entry of get_ontology_instances
    def self.set(name, ontology:, instance:, scope:)
      @roles[name] = Role.new(name, ontology, instance, scope)
    end

    # @return [Boolean] Whether a name is a role's instead of a real target's
    def self.role?(target_name)
      target_name.is_a?(String) and target_name.lstrip.start_with?(PREFIX)
    end

    # @param instance [Hash] An entry of get_ontology_instances
    # @return [String] How it's written: 'PS CH2', or 'PS' if it has no name
    def self.instance_id(instance)
      [instance['target_name'], instance['instance']].compact.join(' ')
    end

    # @param instances [Array<Hash>] Entries of get_ontology_instances
    # @return [Hash{String => Hash}] The same entries keyed by the text to choose
    #   them by, such as 'PS CH2 (Payload)'
    def self.choices(instances)
      instances.to_h do |instance|
        text = instance_id(instance)
        text += " (#{instance['label']})" if instance['label']
        [text, instance]
      end
    end

    # @param named [String] 'PS' or 'PS CH2'
    # @param conforming [Array<Hash>] The entries of get_ontology_instances which can fill the role
    # @param needed [String] The ontology with its version, if any
    # @return [Hash] The one which was named. 'PS' alone doesn't stand for its only
    #   channel, because it could get another one.
    def self.find_instance(named, conforming, needed)
      instance = conforming.find { |each| instance_id(each) == named }
      return instance if instance

      target_name = named.split[0]
      others = conforming.select { |each| each['target_name'] == target_name }.map { |each| instance_id(each) }
      raise "#{named} isn't installed or doesn't implement #{needed}" if others.empty?

      last = others.pop
      list = others.empty? ? "#{last} does" : "#{others.join(', ')} and #{last} do"
      raise "#{named} doesn't implement #{needed}, but #{list}"
    end

    # @return [Boolean] Whether there's a person to choose a target
    def self.can_ask?
      interactive = ENV.fetch(INTERACTIVE_VARIABLE, nil)
      interactive ? interactive == 'true' : $stdin.tty?
    end

    # Replace the roles in the arguments of an API method with real names
    #
    # @param method_name [Symbol, String] API method
    # @param params [Array] Its arguments
    # @return [Array] params itself if it has no roles
    def self.resolve(method_name, params, scope:)
      method_name = method_name.to_sym
      case NAMES_KIND[method_name]
      when :command
        resolve_packet_params(params, 'commands', scope)
      when :telemetry
        resolve_packet_params(params, 'telemetry', scope)
      when :command_list
        resolve_list(params) { |packet| resolve_packet_params(packet, 'commands', scope) }
      when :telemetry_list
        resolve_list(params) do |packet|
          resolved = resolve_packet_params(packet, 'telemetry', scope)
          subscribe(packet, resolved, scope) if method_name == :subscribe_packets
          resolved
        end
      when :item_list
        resolve_list(params) { |item| resolve_item(item, scope) }
      when :target
        resolve_target_param(params, TARGET_METHODS[method_name], scope)
      when :limits
        refuse(params) { |role| "#{method_name} doesn't work with #{role}. Limits belong to the target's own items, so use their names." }
        params
      else
        params
      end
    end

    # @return [Array(Array, String)] The arguments with real names, and what to print
    #   after the call: ' # $BUS', or nothing if it has no role
    def self.resolve_call(method_name, params, scope:)
      return params, '' unless role?(params[0])

      return resolve(method_name, params, scope: scope), " # #{params[0].split[0].upcase}"
    end

    # Raises an error if an HTTP request for something the server keeps contains a role
    #
    # @param endpoint [String] Path of the request
    # @param data [Hash] Body of the request
    def self.check_request(endpoint, data)
      return unless endpoint.to_s.match?(REFUSED_ENDPOINTS)

      refuse([endpoint.split('/').map { |part| part.sub(/\A%24/, PREFIX) }, data]) do |role|
        "Screens, timelines, triggers and reactions can't use #{role}, because only this script knows about it. Use the names of its target."
      end
    end

    # Raises an error if the items or packets of a stream contain a role
    #
    # @param names [Array<String>] Such as DECOM__TLM__INST__ADCS__POSX__CONVERTED
    def self.check_stream(names)
      target_names = names.map { |name| name.to_s.split('__')[2] }
      refuse(target_names) { |role| "The streaming API doesn't work with #{role}. Use the names of its target." }
    end

    # @return [String] "TGT PKT ITEM" for output, with the role if there is one:
    #   "PS POWER_SUPPLY_CH2_STATUS MEAS_VOLTAGE ($BUS)"
    def self.describe(target_name, packet_name, *item_name)
      role = role?(target_name) ? @roles[role_name(target_name)] : nil
      target_name, packet_name = resolve_packet(target_name, packet_name, 'telemetry', role.scope) if role
      text = [target_name, packet_name, *item_name].join(' ').upcase
      role ? "#{text} (#{PREFIX}#{role.name})" : text
    end

    # Add role_name and role_packet_name to packets subscribed to by a role
    #
    # @param packets [Array<Hash>] Packets returned by get_packets
    def self.add_names(packets, scope:)
      return if @subscriptions.empty?

      packets.each do |packet|
        role_name, role_packet_name = @subscriptions[[scope, packet['target_name'], packet['packet_name']]]
        packet.merge!('role_name' => role_name, 'role_packet_name' => role_packet_name) if role_name
      end
    end

    # Raises the message the block returns if there's a role anywhere in value
    def self.refuse(value, &block)
      case value
      when String
        raise block.call(value[/\$\w+/]) if value.match?(/\A\s*\$[A-Za-z]/)
      when Array
        value.each { |each| refuse(each, &block) }
      when Hash
        value.each_value { |each| refuse(each, &block) }
      else
        nil # Other values, such as numbers, can't contain a role
      end
    end

    def self.role_name(target_name)
      target_name.strip.delete_prefix(PREFIX).upcase
    end
    private_class_method :role_name

    def self.find_role(target_name, scope)
      name = role_name(target_name)
      role = @roles[name]
      raise "Unknown role #{PREFIX}#{name}. Declare it with ontology_role first." unless role
      raise "#{PREFIX}#{name} is a role in scope #{role.scope}, not #{scope}" unless role.scope == scope

      role
    end
    private_class_method :find_role

    # A role only has the packets of its ontology, because other targets don't
    # have the target's own packets
    def self.resolve_packet(target_name, packet_name, commands_or_telemetry, scope)
      role = find_role(target_name, scope)
      # Without a packet the server says what's missing
      return role.instance['target_name'], packet_name if packet_name.nil?

      packet = role.instance[commands_or_telemetry]&.[](packet_name.to_s.upcase)
      unless packet
        kind = commands_or_telemetry == 'commands' ? 'command' : 'packet'
        raise "#{PREFIX}#{role.name} is #{instance_id(role.instance)}, which has no #{role.ontology} #{packet_name.to_s.upcase} #{kind}"
      end

      return role.instance['target_name'], packet['packet_name']
    end
    private_class_method :resolve_packet

    def self.resolve_packet_params(params, commands_or_telemetry, scope)
      return params unless role?(params[0])

      if params.length == 1
        target_name, packet_name, rest = params[0].strip.split(/\s+/, 3)
        return [[*resolve_packet(target_name, packet_name, commands_or_telemetry, scope), rest].compact.join(' ')]
      end

      target_name, packet_name, *rest = params
      [*resolve_packet(target_name, packet_name, commands_or_telemetry, scope), *rest]
    end
    private_class_method :resolve_packet_params

    def self.resolve_list(params, &)
      return params unless params[0].is_a?(Array)

      [params[0].map(&), *params[1..-1]]
    end
    private_class_method :resolve_list

    def self.resolve_item(item, scope)
      return item unless role?(item)

      target_name, packet_name, rest = item.strip.split('__', 3)
      [*resolve_packet(target_name, packet_name, 'telemetry', scope), rest].compact.join('__')
    end
    private_class_method :resolve_item

    def self.resolve_target_param(params, index, scope)
      names = params[index]
      return params unless Array(names).any? { |name| role?(name) }

      real_names = Array(names).map { |name| role?(name) ? find_role(name, scope).instance['target_name'] : name }
      params = params.dup
      params[index] = names.is_a?(Array) ? real_names : real_names[0]
      params
    end
    private_class_method :resolve_target_param

    def self.subscribe(packet, resolved, scope)
      return unless role?(packet[0])

      @subscriptions[[scope, *resolved]] = ["#{PREFIX}#{role_name(packet[0])}", packet[1].to_s.upcase]
    end
    private_class_method :subscribe
  end
end
