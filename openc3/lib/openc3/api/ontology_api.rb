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

module OpenC3
  module Api
    WHITELIST ||= []
    WHITELIST.push('get_ontologies', 'get_ontology')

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
  end
end
