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

require 'openc3/models/ontology_model'
require 'openc3/models/target_model'

module OpenC3
  module Api
    WHITELIST ||= []
    WHITELIST.push('get_ontologies', 'get_ontology', 'get_ontology_instances', 'target_implements')

    # Get the definitions of all installed ontologies
    #
    # @return [Hash{String => Hash}] Ontology definitions keyed by name
    def get_ontologies(manual: false, scope: $openc3_scope, token: $openc3_token)
      authorize(permission: 'system', manual: manual, scope: scope, token: token)
      OntologyModel.all(scope: scope)
    end

    # Get the definition of an installed ontology
    #
    # @param ontology_name [String] Ontology name
    # @return [Hash|nil] Ontology definition or nil if it isn't installed
    def get_ontology(ontology_name, manual: false, scope: $openc3_scope, token: $openc3_token)
      authorize(permission: 'system', manual: manual, scope: scope, token: token)
      OntologyModel.get(name: ontology_name.upcase, scope: scope)
    end

    # Get the ontologies targets implement
    #
    # @param ontology_name [String] Only return this ontology. nil returns all of them.
    # @param version [String] Only return ontologies compatible with this version
    # @return [Array<Hash>] The target_name, ontology, version, instance, label, commands, and
    #   telemetry of each. A target which implements an ontology more than once has one for
    #   each instance. instance and label are nil if it doesn't name them. commands is keyed
    #   by ontology command name and gives its packet_name in the target and the parameters
    #   the target supports, each with its minimum and maximum (nil without a range).
    #   telemetry is keyed by ontology packet name and gives its packet_name in the target
    #   and its items, each with the [packet name, item name] of the native items it's read
    #   from.
    def get_ontology_instances(ontology_name = nil, version = nil, manual: false, scope: $openc3_scope, token: $openc3_token)
      authorize(permission: 'system', manual: manual, scope: scope, token: token)
      TargetModel.ontology_instances(ontology_name: ontology_name&.upcase, version: version&.to_s, scope: scope)
    end

    # Check whether a target implements an ontology
    #
    # @param target_name [String] Target name
    # @param ontology_name [String] Ontology name
    # @param version [String] Version the ontology must be compatible with. nil allows any version.
    # @return [Boolean] Whether the target implements the ontology
    def target_implements(target_name, ontology_name, version = nil, manual: false, scope: $openc3_scope, token: $openc3_token)
      authorize(permission: 'system', target_name: target_name, manual: manual, scope: scope, token: token)
      target = TargetModel.get(name: target_name.upcase, scope: scope)
      raise "Target '#{target_name.upcase}' does not exist" unless target

      (target['ontologies'] || []).any? { |instance| TargetModel.implements?(instance, ontology_name.upcase, version&.to_s) }
    end
  end
end
