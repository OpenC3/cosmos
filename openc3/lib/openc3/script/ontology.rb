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

require 'openc3/utilities/ontology_roles'

module OpenC3
  module Script
    private

    # Declares a role, a name which stands for a target that implements an ontology.
    # After ontology_role("SWITCH") the script can use $SWITCH like a target with the
    # packets of the ontology: cmd("$SWITCH OFF")
    #
    # The first of these which names a target decides which one it is:
    # 1. The target given here
    # 2. The environment variable ROLE_<NAME>, such as ROLE_BUS="PS CH2"
    # 3. The target the script already uses for the role
    # 4. The user, who is asked even if there's only one choice. Without a user, because
    #    a timeline or reaction started the script, it's an error.
    #
    # @param ontology_name [String] Ontology name
    # @param version [String] Version the target must be compatible with. nil allows any version.
    # @param name [String] Name of the role. The ontology's name if it isn't given.
    # @param target [String] Target to use. Can include its instance: 'PS CH2'
    # @param instance [String] Instance of the target, if it implements the ontology more than once
    # @return [Hash] What the target implements, its entry from get_ontology_instances
    def ontology_role(ontology_name, version = nil, name: nil, target: nil, instance: nil, scope: $openc3_scope, token: $openc3_token)
      ontology_name = ontology_name.to_s.upcase
      name = (name || ontology_name).to_s.upcase
      unless name.match?(OntologyRoles::NAME_REGEX)
        raise "Invalid role name '#{name}'. Must start with a letter and only contain letters, numbers, and single underscores"
      end
      raise "instance '#{instance}' needs the target it belongs to" if instance and !target

      needed = [ontology_name, version].compact.join(' ')
      conforming = $api_server.method_missing(:get_ontology_instances, ontology_name, version&.to_s, scope: scope, token: token)
      if conforming.empty?
        installed = $api_server.method_missing(:get_ontology, ontology_name, scope: scope, token: token)
        raise installed ? "No installed target implements #{needed}" : "Ontology #{ontology_name} isn't installed"
      end

      chosen, reason = _choose_ontology_instance(name, needed, conforming, [target, instance].compact.join(' '), scope: scope)
      OntologyRoles.set(name, ontology: ontology_name, instance: chosen, scope: scope)
      puts "$#{name} is #{OntologyRoles.choices([chosen]).keys[0]}#{reason}"
      return chosen
    end

    # @return [Array(Hash, String)] The entry of conforming to use, and why it was chosen
    def _choose_ontology_instance(name, needed, conforming, named, scope:)
      return OntologyRoles.find_instance(named.upcase.split.join(' '), conforming, needed), '' unless named.strip.empty?

      variable = "ROLE_#{name}"
      named = ENV[variable].to_s.upcase.split.join(' ')
      return OntologyRoles.find_instance(named, conforming, needed), ", from #{variable}" unless named.empty?

      role = OntologyRoles.get(name)
      if role and role.scope == scope
        used = conforming.find { |each| OntologyRoles.instance_id(each) == OntologyRoles.instance_id(role.instance) }
        return used, ' as before' if used
      end
      return _ask_for_ontology_instance(name, conforming, variable), ', chosen by the user'
    end

    def _ask_for_ontology_instance(name, conforming, variable)
      choices = OntologyRoles.choices(conforming)
      unless OntologyRoles.can_ask?
        ids = conforming.map { |each| OntologyRoles.instance_id(each) }
        raise "No target is chosen for $#{name} and there's no user to ask. Set the environment variable #{variable} to one of: #{ids.join(', ')}"
      end

      while true
        # The command line version returns whatever the user types
        answer = combo_box("Which #{conforming[0]['ontology']} should $#{name} be?", *choices.keys).to_s.strip
        _, chosen = choices.find { |text, each| text.casecmp?(answer) or OntologyRoles.instance_id(each).casecmp?(answer) }
        return chosen if chosen
      end
    end
  end
end
